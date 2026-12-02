-- =============================================================
-- 53_capture_transactionnelle_streams.sql
-- AgriDôme Data Platform | 17/11/2026
-- =============================================================
-- BUT : consommer les streams 52 SANS perdre les lignes en attente
-- de leur traitement métier. Première étape incrémentale : capture.
--
-- CHANGEMENT D'ARCHITECTURE EXPLICITE
-- La capture et le traitement CORE sont découplés par une file durable.
-- Transaction 53 : lignes des streams -> file + bilan + offsets.
-- Futur traitement : file -> typage + audit qualité + CORE + état file.
-- Il ne faut donc pas interpréter un stream vide comme « CORE à jour ».
-- La file conserve les données non encore traitées ; ne pas la purger.
-- Ce script ne transforme pas les lignes et n'écrit pas dans CORE/MART.
-- Aucun appel à la procédure 51, aucun stream/task créé ou remplacé.
--
-- PRÉREQUIS
-- - Les deux streams 52 existent ; leurs lignes sont lisibles.
-- - Mode APPEND_ONLY attendu, tables sources conformes au script 52.
-- - SYSADMIN et WH_LOAD utilisés pour le laboratoire.
-- - Appel hors transaction déjà ouverte.
-- - Un seul consommateur de ces streams ; aucun appel concurrent.
--   Les clés des tables standard ne constituent pas un verrou distribué.
--
-- GARANTIES DE LA CAPTURE
-- - Toutes les colonnes des deux RAW sont copiées dans RAW_RECORD.
-- - Les métadonnées du stream sont conservées séparément.
-- - Aucun filtrage des quatre erreurs ni des alertes : tout est capturé.
-- - RAW métier conservée en texte ; aucune correction pendant la capture.
-- - Anti-rejeu : FLUX + STREAM_ROW_ID, pas la clé métier VENTE_ID/LIGNE_ID.
--   Les réexports avec la même clé métier restent donc visibles pour
--   le dédoublonnage métier du futur traitement.
-- - Pas de DDL dans la transaction consommatrice.
-- - Capture, statut SUCCES du run et offsets validés ensemble au COMMIT.
-- - En erreur : ROLLBACK de la capture et des offsets, puis run ECHEC.
-- - Si le COMMIT réussit mais que le client perd la réponse : consulter
--   le journal et la file ; ne pas recréer les streams pour réessayer.
--
-- STATUTS
-- SUCCES dans le journal = succès de CAPTURE, pas de chargement CORE.
-- A_TRAITER dans la file = traitement métier pas encore effectué.
-- La capture seule n'est PAS un pipeline RAW -> CORE complet.
-- Les tables 51 CLOUD_RUNS / CLOUD_EVENEMENTS ne sont pas modifiées.
-- =============================================================

USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;

-- =============================================================
-- BLOC A : vérifier la configuration, puis créer la file et son journal.
-- Le résultat SHOW permet aussi de vérifier STALE / STALE_AFTER.
-- Si STALE est vrai, arrêter : une reprise doit être planifiée.
-- =============================================================
SHOW STREAMS LIKE 'STR_%VENTES%' IN DATABASE AGRIDOME_RAW;

CREATE SCHEMA IF NOT EXISTS AGRIDOME_RAW.CLOUD_BUFFER;

CREATE TABLE IF NOT EXISTS AGRIDOME_RAW.CLOUD_BUFFER.STREAM_INBOX (
    FLUX VARCHAR,
    STREAM_ROW_ID VARCHAR,
    CAPTURE_RUN_ID VARCHAR,
    CAPTURED_AT TIMESTAMP_LTZ,
    ACTION_STREAM VARCHAR,
    EST_MISE_A_JOUR BOOLEAN,
    SOURCE_FILENAME VARCHAR,
    SOURCE_ROW_NUMBER NUMBER(38,0),
    RAW_LOADED_AT TIMESTAMP_LTZ,
    RAW_RECORD VARIANT,
    ETAT_TRAITEMENT VARCHAR DEFAULT 'A_TRAITER',
    TRAITEMENT_RUN_ID VARCHAR,
    PROCESSED_AT TIMESTAMP_LTZ
);

CREATE TABLE IF NOT EXISTS AGRIDOME_CORE.AUDIT.CLOUD_CAPTURE_RUNS (
    RUN_ID VARCHAR,
    STARTED_AT TIMESTAMP_LTZ,
    FINISHED_AT TIMESTAMP_LTZ,
    STATUT VARCHAR,
    MACHINES_EXPOSEES NUMBER(38,0),
    PIECES_EXPOSEES NUMBER(38,0),
    MACHINES_CAPTUREES NUMBER(38,0),
    PIECES_CAPTUREES NUMBER(38,0),
    BILAN VARIANT,
    ERROR_MESSAGE VARCHAR
);

-- =============================================================
-- BLOC B : sélectionner tout CREATE PROCEDURE jusqu'au $$; final.
-- Le paramètre de test reste FALSE pour l'appel normal.
-- =============================================================
CREATE OR REPLACE PROCEDURE
 AGRIDOME_CORE.CLOUD_PREP.SP_CAPTURER_STREAMS_CLOUD(
    P_TEST_ROLLBACK BOOLEAN DEFAULT FALSE
 )
COPY GRANTS
RETURNS VARIANT
LANGUAGE SQL
EXECUTE AS CALLER
AS
$$
DECLARE
    v_run_id VARCHAR DEFAULT UUID_STRING();
    v_tx BOOLEAN DEFAULT FALSE;
    v_run_enregistre BOOLEAN DEFAULT FALSE;
    v_error VARCHAR;
    v_bad NUMBER DEFAULT 0;
    v_m_exposees NUMBER DEFAULT 0;
    v_p_exposees NUMBER DEFAULT 0;
    v_m_capturees NUMBER DEFAULT 0;
    v_p_capturees NUMBER DEFAULT 0;
    v_report VARIANT;
    e_context EXCEPTION (-20101, 'Appeler hors transaction avec un parametre de test non NULL.');
    e_buffer EXCEPTION (-20102, 'File incoherente : identifiant NULL ou duplique.');
    e_contract EXCEPTION (-20103, 'Le stream ne respecte pas le contrat INSERT append-only.');
    e_capture EXCEPTION (-20104, 'Capture incomplete : des lignes exposees sont absentes de la file.');
    e_test EXCEPTION (-20105, 'TEST VOLONTAIRE : annulation capture + positions des streams.');
BEGIN
    IF (CURRENT_TRANSACTION() IS NOT NULL OR P_TEST_ROLLBACK IS NULL) THEN
        RAISE e_context;
    END IF;

    -- Journal de départ conservé même si la capture est annulée.
    BEGIN TRANSACTION;
    v_tx := TRUE;
    INSERT INTO AGRIDOME_CORE.AUDIT.CLOUD_CAPTURE_RUNS
        (RUN_ID, STARTED_AT, STATUT)
    VALUES (:v_run_id, CURRENT_TIMESTAMP(), 'EN_COURS');
    COMMIT;
    v_tx := FALSE;
    v_run_enregistre := TRUE;

    -- Toutes les lectures/écritures des streams sont dans CETTE transaction.
    BEGIN TRANSACTION;
    v_tx := TRUE;

    SELECT COUNT(*) INTO :v_bad
    FROM (
        SELECT FLUX, STREAM_ROW_ID
        FROM AGRIDOME_RAW.CLOUD_BUFFER.STREAM_INBOX
        GROUP BY FLUX, STREAM_ROW_ID
        HAVING FLUX IS NULL OR STREAM_ROW_ID IS NULL OR COUNT(*) > 1
    );
    IF (v_bad > 0) THEN RAISE e_buffer; END IF;

    -- AZURE_MACHINES : lecture sans filtrer les lignes métier invalides.
    SELECT COUNT(*) INTO :v_m_exposees FROM AGRIDOME_RAW.AZURE_INGESTION.STR_AZURE_VENTES_MACHINES;

    SELECT COUNT(*) INTO :v_bad
    FROM AGRIDOME_RAW.AZURE_INGESTION.STR_AZURE_VENTES_MACHINES
    WHERE METADATA$ROW_ID IS NULL
       OR METADATA$ACTION <> 'INSERT'
       OR METADATA$ISUPDATE;
    IF (v_bad > 0) THEN RAISE e_contract; END IF;

    INSERT INTO AGRIDOME_RAW.CLOUD_BUFFER.STREAM_INBOX (
        FLUX, STREAM_ROW_ID, CAPTURE_RUN_ID, CAPTURED_AT,
        ACTION_STREAM, EST_MISE_A_JOUR, SOURCE_FILENAME,
        SOURCE_ROW_NUMBER, RAW_LOADED_AT, RAW_RECORD, ETAT_TRAITEMENT
    )
    SELECT
        'AZURE_MACHINES', s.METADATA$ROW_ID, :v_run_id, CURRENT_TIMESTAMP(),
        s.METADATA$ACTION, s.METADATA$ISUPDATE,
        s.SOURCE_FICHIER, s.SOURCE_LIGNE, s.DATE_INGESTION,
        OBJECT_CONSTRUCT_KEEP_NULL(
            'VENTE_ID', s.VENTE_ID,
            'DATE_VENTE', s.DATE_VENTE,
            'CONCESSION_ID', s.CONCESSION_ID,
            'CLIENT_ID', s.CLIENT_ID,
            'VENDEUR_ID', s.VENDEUR_ID,
            'MODELE_ID', s.MODELE_ID,
            'NUMERO_SERIE', s.NUMERO_SERIE,
            'ETAT', s.ETAT,
            'ANNEE_FABRICATION', s.ANNEE_FABRICATION,
            'HEURES_COMPTEUR', s.HEURES_COMPTEUR,
            'PRIX_CATALOGUE_HT', s.PRIX_CATALOGUE_HT,
            'REMISE_PCT', s.REMISE_PCT,
            'PRIX_VENTE_HT', s.PRIX_VENTE_HT,
            'MONTANT_REPRISE_HT', s.MONTANT_REPRISE_HT,
            'MODELE_REPRISE', s.MODELE_REPRISE,
            'FINANCEMENT', s.FINANCEMENT,
            'STATUT', s.STATUT,
            'COMMENTAIRE', s.COMMENTAIRE,
            'SOURCE_FICHIER', s.SOURCE_FICHIER,
            'SOURCE_LIGNE', s.SOURCE_LIGNE,
            'DATE_INGESTION', s.DATE_INGESTION,
            'SOURCE_SYSTEME', s.SOURCE_SYSTEME
        ),
        'A_TRAITER'
    FROM AGRIDOME_RAW.AZURE_INGESTION.STR_AZURE_VENTES_MACHINES s
    WHERE NOT EXISTS (
        SELECT 1 FROM AGRIDOME_RAW.CLOUD_BUFFER.STREAM_INBOX b
        WHERE b.FLUX = 'AZURE_MACHINES'
          AND b.STREAM_ROW_ID = s.METADATA$ROW_ID
    );
    v_m_capturees := SQLROWCOUNT;

    -- Chaque ligne du stream doit avoir une copie durable candidate.
    -- Tant que le COMMIT n'a pas eu lieu, la lecture du stream reste
    -- sur la même position et permet ce contrôle dans la transaction.
    SELECT COUNT(*) INTO :v_bad
    FROM AGRIDOME_RAW.AZURE_INGESTION.STR_AZURE_VENTES_MACHINES s
    WHERE NOT EXISTS (
        SELECT 1 FROM AGRIDOME_RAW.CLOUD_BUFFER.STREAM_INBOX b
        WHERE b.FLUX = 'AZURE_MACHINES'
          AND b.STREAM_ROW_ID = s.METADATA$ROW_ID
    );
    IF (v_bad > 0) THEN RAISE e_capture; END IF;

    -- GCP_PIECES : lecture sans filtrer les lignes métier invalides.
    SELECT COUNT(*) INTO :v_p_exposees FROM AGRIDOME_RAW.GCP_INGESTION.STR_GCS_VENTES_PIECES;

    SELECT COUNT(*) INTO :v_bad
    FROM AGRIDOME_RAW.GCP_INGESTION.STR_GCS_VENTES_PIECES
    WHERE METADATA$ROW_ID IS NULL
       OR METADATA$ACTION <> 'INSERT'
       OR METADATA$ISUPDATE;
    IF (v_bad > 0) THEN RAISE e_contract; END IF;

    INSERT INTO AGRIDOME_RAW.CLOUD_BUFFER.STREAM_INBOX (
        FLUX, STREAM_ROW_ID, CAPTURE_RUN_ID, CAPTURED_AT,
        ACTION_STREAM, EST_MISE_A_JOUR, SOURCE_FILENAME,
        SOURCE_ROW_NUMBER, RAW_LOADED_AT, RAW_RECORD, ETAT_TRAITEMENT
    )
    SELECT
        'GCP_PIECES', s.METADATA$ROW_ID, :v_run_id, CURRENT_TIMESTAMP(),
        s.METADATA$ACTION, s.METADATA$ISUPDATE,
        s.SOURCE_FICHIER, s.SOURCE_LIGNE, s.DATE_INGESTION,
        OBJECT_CONSTRUCT_KEEP_NULL(
            'LIGNE_ID', s.LIGNE_ID,
            'TICKET_ID', s.TICKET_ID,
            'DATE_TICKET', s.DATE_TICKET,
            'CONCESSION_ID', s.CONCESSION_ID,
            'CLIENT_ID', s.CLIENT_ID,
            'PIECE_REF', s.PIECE_REF,
            'TYPE_LIGNE', s.TYPE_LIGNE,
            'QUANTITE', s.QUANTITE,
            'PRIX_UNITAIRE_HT', s.PRIX_UNITAIRE_HT,
            'REMISE_PCT', s.REMISE_PCT,
            'CANAL', s.CANAL,
            'SOURCE_FICHIER', s.SOURCE_FICHIER,
            'SOURCE_LIGNE', s.SOURCE_LIGNE,
            'DATE_INGESTION', s.DATE_INGESTION,
            'SOURCE_SYSTEME', s.SOURCE_SYSTEME
        ),
        'A_TRAITER'
    FROM AGRIDOME_RAW.GCP_INGESTION.STR_GCS_VENTES_PIECES s
    WHERE NOT EXISTS (
        SELECT 1 FROM AGRIDOME_RAW.CLOUD_BUFFER.STREAM_INBOX b
        WHERE b.FLUX = 'GCP_PIECES'
          AND b.STREAM_ROW_ID = s.METADATA$ROW_ID
    );
    v_p_capturees := SQLROWCOUNT;

    -- Chaque ligne du stream doit avoir une copie durable candidate.
    -- Tant que le COMMIT n'a pas eu lieu, la lecture du stream reste
    -- sur la même position et permet ce contrôle dans la transaction.
    SELECT COUNT(*) INTO :v_bad
    FROM AGRIDOME_RAW.GCP_INGESTION.STR_GCS_VENTES_PIECES s
    WHERE NOT EXISTS (
        SELECT 1 FROM AGRIDOME_RAW.CLOUD_BUFFER.STREAM_INBOX b
        WHERE b.FLUX = 'GCP_PIECES'
          AND b.STREAM_ROW_ID = s.METADATA$ROW_ID
    );
    IF (v_bad > 0) THEN RAISE e_capture; END IF;

    -- Point d'injection pour un test manuel de ROLLBACK.
    -- En mode normal FALSE, cette branche n'est jamais exécutée.
    IF (P_TEST_ROLLBACK) THEN RAISE e_test; END IF;

    SELECT OBJECT_CONSTRUCT(
        'MACHINES_EXPOSEES', :v_m_exposees,
        'PIECES_EXPOSEES', :v_p_exposees,
        'MACHINES_CAPTUREES', :v_m_capturees,
        'PIECES_CAPTUREES', :v_p_capturees,
        'MACHINES_DEJA_EN_FILE', :v_m_exposees - :v_m_capturees,
        'PIECES_DEJA_EN_FILE', :v_p_exposees - :v_p_capturees,
        'LIGNES_EN_FILE_A_TRAITER', b.NB_A_TRAITER,
        'CORE_MODIFIE_PAR_CET_APPEL', FALSE
    )
    INTO :v_report
    FROM (
        SELECT COALESCE(COUNT_IF(ETAT_TRAITEMENT = 'A_TRAITER'), 0)
            AS NB_A_TRAITER
        FROM AGRIDOME_RAW.CLOUD_BUFFER.STREAM_INBOX
    ) b;

    UPDATE AGRIDOME_CORE.AUDIT.CLOUD_CAPTURE_RUNS
    SET FINISHED_AT = CURRENT_TIMESTAMP(), STATUT = 'SUCCES',
        MACHINES_EXPOSEES = :v_m_exposees,
        PIECES_EXPOSEES = :v_p_exposees,
        MACHINES_CAPTUREES = :v_m_capturees,
        PIECES_CAPTUREES = :v_p_capturees,
        BILAN = :v_report
    WHERE RUN_ID = :v_run_id;

    -- Valide ensemble les INSERT dans la file, le bilan et les offsets.
    COMMIT;
    v_tx := FALSE;

    RETURN OBJECT_CONSTRUCT(
        'RUN_ID', v_run_id, 'STATUT', 'SUCCES',
        'ETAPE', 'CAPTURE_DURABLE_UNIQUEMENT', 'BILAN', v_report
    );
EXCEPTION
    WHEN OTHER THEN
        v_error := SQLERRM;
        IF (v_tx) THEN
            ROLLBACK;
            v_tx := FALSE;
        END IF;
        IF (v_run_enregistre) THEN
            BEGIN TRANSACTION;
            UPDATE AGRIDOME_CORE.AUDIT.CLOUD_CAPTURE_RUNS
            SET FINISHED_AT = CURRENT_TIMESTAMP(), STATUT = 'ECHEC',
                MACHINES_EXPOSEES = :v_m_exposees,
                PIECES_EXPOSEES = :v_p_exposees,
                MACHINES_CAPTUREES = 0, PIECES_CAPTUREES = 0,
                ERROR_MESSAGE = :v_error
            WHERE RUN_ID = :v_run_id;
            COMMIT;
        END IF;
        RAISE;
END;
$$;

-- =============================================================
-- BLOC C : appel NORMAL ; ne pas exécuter dans une transaction externe.
-- Il consomme les streams en conservant leurs lignes dans STREAM_INBOX.
-- =============================================================
CALL AGRIDOME_CORE.CLOUD_PREP.SP_CAPTURER_STREAMS_CLOUD(FALSE);

-- Immédiatement après le CALL, dans la même session :
SET RUN_53 = (
    SELECT $1:RUN_ID::VARCHAR
    FROM TABLE(RESULT_SCAN(LAST_QUERY_ID()))
);

-- =============================================================
-- BLOC D : contrôles à transmettre : D1 + D2 + D3.
-- =============================================================

-- D1 : le run doit être SUCCES.
SELECT *
FROM AGRIDOME_CORE.AUDIT.CLOUD_CAPTURE_RUNS
WHERE RUN_ID = $RUN_53;

-- D2 : les lignes consommées restent durablement disponibles.
SELECT FLUX, ETAT_TRAITEMENT, COUNT(*) AS NB_LIGNES,
    COUNT(DISTINCT STREAM_ROW_ID) AS NB_IDS_STREAM_DISTINCTS,
    MIN(CAPTURED_AT) AS PREMIERE_CAPTURE,
    MAX(CAPTURED_AT) AS DERNIERE_CAPTURE
FROM AGRIDOME_RAW.CLOUD_BUFFER.STREAM_INBOX
GROUP BY FLUX, ETAT_TRAITEMENT
ORDER BY FLUX, ETAT_TRAITEMENT;

-- D3 : première capture, sans autre arrivage entre-temps : 0 / 0 attendu.
-- Avec SHOW_INITIAL_ROWS=TRUE, des changements survenus APRÈS la création
-- des streams peuvent aussi apparaître au passage suivant : ne pas
-- conclure à un échec si le lot suivant est non vide.
SELECT 'AZURE_MACHINES' AS FLUX, COUNT(*) AS NB_LIGNES_RESTANTES
FROM AGRIDOME_RAW.AZURE_INGESTION.STR_AZURE_VENTES_MACHINES
UNION ALL
SELECT 'GCP_PIECES', COUNT(*)
FROM AGRIDOME_RAW.GCP_INGESTION.STR_GCS_VENTES_PIECES;

-- D4 : aperçu facultatif, aucune donnée transformée.
SELECT FLUX, STREAM_ROW_ID, SOURCE_FILENAME, SOURCE_ROW_NUMBER,
    ETAT_TRAITEMENT, RAW_RECORD
FROM AGRIDOME_RAW.CLOUD_BUFFER.STREAM_INBOX
ORDER BY CAPTURED_AT, FLUX, SOURCE_FILENAME, SOURCE_ROW_NUMBER
LIMIT 10;

-- D5 : si l'appel échoue avant le SET, consulter le journal.
SELECT * FROM AGRIDOME_CORE.AUDIT.CLOUD_CAPTURE_RUNS
ORDER BY STARTED_AT DESC LIMIT 10;

-- =============================================================
-- ATTENTES POUR LE PREMIER LOT INITIAL (si aucun changement des sources)
-- - 618 machines + 1335 pièces capturées, soit 1953 lignes A_TRAITER.
-- - Lignes sources intactes, CORE/MART inchangés.
-- - Les 4 rejets potentiels + l'écart + les alertes sont capturés aussi ;
--   leur traitement qualité persistant sera appliqué depuis la file.
-- - L'audit qualité 51 existe déjà et n'est pas réécrit ici.
--
-- RELANCE NORMALE : appeler C puis D une nouvelle fois, si nécessaire.
-- Sans nouvelle donnée : 0 capture, file inchangée, nouveau run SUCCES.
-- Ne pas relancer 51 en croyant qu'il traite/solde cette file : ce n'est
-- pas son rôle et il ne met pas à jour ETAT_TRAITEMENT.
--
-- TEST ROLLBACK FACULTATIF (NE PAS LANCER POUR LE PARCOURS NORMAL)
-- Avec des lignes disponibles dans un stream, relever D2/D3, puis :
-- CALL AGRIDOME_CORE.CLOUD_PREP.SP_CAPTURER_STREAMS_CLOUD(TRUE);
-- L'erreur volontaire -20105 est attendue. Ne pas lancer SET RUN_53.
-- Vérifier : file inchangée, lignes toujours dans les streams,
-- journal ECHEC. Puis appel normal FALSE pour les capturer réellement.
-- Un test sur streams vides ne démontre pas le rollback d'un lot non vide.
--
-- ÉTAPE SUIVANTE : traitement de STREAM_INBOX dans une transaction
-- audit qualité + insertions CORE admissibles + états de la file.
-- Les erreurs et les écarts devront avoir un état explicite et une trace ;
-- les nouvelles clés en mode audit devront rester en attente de CORE.
-- Les tasks viendront après validation de ce traitement manuel.
-- Ne pas supprimer les données du buffer avant une politique de purge
-- définie et une vérification de leur traitement.
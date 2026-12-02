-- ============================================================
-- AgriDôme Data Platform
-- Maintenance : reset_ventes_cloud_complet.sql
-- PÉRIMÈTRE : ventes machines/pièces, RAW cloud, buffer, audits cloud,
--             positions des deux streams dédiés.
-- ============================================================
-- DESTRUCTIF : efface aussi les éventuels fichiers 2021 déjà chargés
-- dans les tables concernées lors du dernier test. Rien n'est sauvegardé.
-- Ne pas exécuter pour un chargement normal ou au début de chaque lot.
-- Les fichiers/cloud eux-mêmes ne sont PAS supprimés par ce script.
--
-- OBJETS CONSERVÉS
-- Tables et structures, référentiels, dimensions, autres domaines,
-- formats, stages, intégrations, procédures, vues, pipes et streams.
-- L'ancien test AWS_INGESTION n'est pas dans le périmètre du reset.
-- Les audits non cloud (DQ_ISSUES, REJETS_VENTES_MACHINES...) sont conservés.
--
-- ORDRE D'EXÉCUTION MANUEL PAR BLOCS
-- A : mettre les pipes en pause, vérifier executionState=PAUSED.
-- B : lancer le nettoyage complet (UNE instruction EXECUTE IMMEDIATE).
-- C : vérifier les compteurs APRÈS validation du nettoyage.
-- D : reprendre les pipes seulement après contrôle (instructions commentées).
-- Ne pas sélectionner tout le fichier pour l'exécuter sans lecture.
--
-- PRÉCAUTIONS
-- - Terminer toute transaction antérieure avec COMMIT ou ROLLBACK.
-- - Aucun dépôt pendant le reset ; arrêter les autres traitements.
-- - Ne pas appeler 51/53/54 pendant l'opération.
-- - Si des tasks ont été ajoutées depuis, les suspendre avant et ne les
--   réactiver qu'après les contrôles. Ce fichier ne les devine pas.
-- - Les tables obligatoires doivent exister ; le script s'arrête/annule
--   si l'une manque. Les quatre tables d'audit cloud sont facultatives.
-- - Aucun CREATE OR REPLACE de table, stage, stream ou pipe.
-- - Aucun DDL dans la transaction de nettoyage.
-- - La pause des pipes n'est PAS annulée par ROLLBACK : en cas d'erreur,
--   ils restent en pause jusqu'à la décision explicite de les reprendre.
--
-- LIMITES DE LA REMISE À ZÉRO
-- - Ne vide pas les files de notifications Azure / PubSub / Snowpipe.
-- - N'efface pas l'historique interne des fichiers déjà chargés.
-- - Ne garantit pas le rechargement des mêmes fichiers au même chemin.
-- - À la reprise des pipes, des fichiers déjà en attente peuvent se charger.
--   Un stockage actuellement vide ne prouve pas que les files sont vides.
-- - Pour les redépôts, prévoir un nouveau chemin compatible avec les
--   filtres du pipe/notifications, ou une stratégie de reprise explicite.
-- - Ne pas recréer les pipes ou forcer un COPY automatiquement ici.
-- ============================================================

USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;

-- ============================================================
-- A. PAUSE DE L'INGESTION
-- Exécuter, puis attendre/vérifier l'état PAUSED pour les deux pipes.
-- ============================================================
ALTER PIPE AGRIDOME_RAW.AZURE_INGESTION.PIPE_AZURE_VENTES_MACHINES
    SET PIPE_EXECUTION_PAUSED = TRUE;

ALTER PIPE AGRIDOME_RAW.GCP_INGESTION.PIPE_GCS_VENTES_PIECES
    SET PIPE_EXECUTION_PAUSED = TRUE;

SELECT 'AZURE_MACHINES' AS FLUX,
    PARSE_JSON(SYSTEM$PIPE_STATUS(
        'AGRIDOME_RAW.AZURE_INGESTION.PIPE_AZURE_VENTES_MACHINES'
    )) AS ETAT_PIPE
UNION ALL
SELECT 'GCP_PIECES',
    PARSE_JSON(SYSTEM$PIPE_STATUS(
        'AGRIDOME_RAW.GCP_INGESTION.PIPE_GCS_VENTES_PIECES'
    ));

-- Table TEMPORAIRE servant uniquement à faire avancer les streams.
-- Sa création se fait avant toute transaction de nettoyage.
CREATE TEMPORARY TABLE IF NOT EXISTS
    AGRIDOME_RAW.CLOUD_BUFFER.TMP_RESET_STREAMS (
        FLUX VARCHAR
    );

-- ============================================================
-- B. NETTOYAGE ATOMIQUE
-- Sélectionner de EXECUTE IMMEDIATE $$ au $$; final et exécuter.
-- En succès : COMMIT automatique du bloc.
-- En échec : ROLLBACK des suppressions et des offsets.
-- Le curseur explicite corrige l'ancienne boucle FOR sur requête directe.
-- ============================================================
EXECUTE IMMEDIATE $$
DECLARE
    v_sql VARCHAR;
    v_nb_audits NUMBER DEFAULT 0;
    v_tx BOOLEAN DEFAULT FALSE;
    v_state_azure VARCHAR;
    v_state_gcp VARCHAR;
    v_restant NUMBER DEFAULT 0;
    e_context EXCEPTION (-20401, 'Terminer la transaction deja ouverte avant le reset.');
    e_pause EXCEPTION (-20402, 'Les deux pipes doivent etre PAUSED avant le reset.');
    e_non_vide EXCEPTION (-20403, 'Une table cible reste non vide : nettoyage annule.');

    c_audits CURSOR FOR
        SELECT TABLE_NAME
        FROM AGRIDOME_CORE.INFORMATION_SCHEMA.TABLES
        WHERE TABLE_SCHEMA = 'AUDIT'
          AND TABLE_TYPE = 'BASE TABLE'
          AND TABLE_NAME IN (
              'CLOUD_INBOX_RESULTATS',
              'CLOUD_EVENEMENTS',
              'CLOUD_CAPTURE_RUNS',
              'CLOUD_RUNS'
          )
        ORDER BY CASE TABLE_NAME
            WHEN 'CLOUD_INBOX_RESULTATS' THEN 1
            WHEN 'CLOUD_EVENEMENTS' THEN 2
            WHEN 'CLOUD_CAPTURE_RUNS' THEN 3
            WHEN 'CLOUD_RUNS' THEN 4
        END;
BEGIN
    IF (CURRENT_TRANSACTION() IS NOT NULL) THEN
        RAISE e_context;
    END IF;

    SELECT PARSE_JSON(SYSTEM$PIPE_STATUS(
        'AGRIDOME_RAW.AZURE_INGESTION.PIPE_AZURE_VENTES_MACHINES'
    )):executionState::VARCHAR
    INTO :v_state_azure
    FROM (SELECT 1 AS N);

    SELECT PARSE_JSON(SYSTEM$PIPE_STATUS(
        'AGRIDOME_RAW.GCP_INGESTION.PIPE_GCS_VENTES_PIECES'
    )):executionState::VARCHAR
    INTO :v_state_gcp
    FROM (SELECT 1 AS N);

    IF (COALESCE(v_state_azure, '') <> 'PAUSED'
        OR COALESCE(v_state_gcp, '') <> 'PAUSED') THEN
        RAISE e_pause;
    END IF;

    BEGIN TRANSACTION;
    v_tx := TRUE;

    -- B1. Neuf tables obligatoires : six historiques + deux RAW cloud + file.
    DELETE FROM AGRIDOME_MART.VENTES.FACT_VENTES_MACHINES;
    DELETE FROM AGRIDOME_MART.VENTES.FACT_VENTES_PIECES;
    DELETE FROM AGRIDOME_CORE.VENTES.VENTES_MACHINES;
    DELETE FROM AGRIDOME_CORE.VENTES.VENTES_PIECES;
    DELETE FROM AGRIDOME_RAW.VENTES.VENTES_MACHINES;
    DELETE FROM AGRIDOME_RAW.VENTES.VENTES_PIECES;
    DELETE FROM AGRIDOME_RAW.AZURE_INGESTION.VENTES_MACHINES_RAW;
    DELETE FROM AGRIDOME_RAW.GCP_INGESTION.VENTES_PIECES_RAW;
    DELETE FROM AGRIDOME_RAW.CLOUD_BUFFER.STREAM_INBOX;

    -- B2. Audits cloud uniquement ; les tables absentes sont ignorées.
    FOR ligne IN c_audits DO
        v_sql := 'DELETE FROM AGRIDOME_CORE.AUDIT.' || ligne.TABLE_NAME;
        EXECUTE IMMEDIATE v_sql;
        v_nb_audits := v_nb_audits + 1;
    END FOR;

    -- B3. Avancer les deux streams sans stocker leurs lignes.
    -- L'avance de position ne sera effective qu'au COMMIT.
    -- Les streams APPEND_ONLY ignorent les DELETE des sources ; les
    -- suppressions ci-dessus ne créent donc pas de lot DELETE à traiter.
    INSERT INTO AGRIDOME_RAW.CLOUD_BUFFER.TMP_RESET_STREAMS (FLUX)
    SELECT 'AZURE_MACHINES'
    FROM AGRIDOME_RAW.AZURE_INGESTION.STR_AZURE_VENTES_MACHINES
    WHERE 0 = 1;

    INSERT INTO AGRIDOME_RAW.CLOUD_BUFFER.TMP_RESET_STREAMS (FLUX)
    SELECT 'GCP_PIECES'
    FROM AGRIDOME_RAW.GCP_INGESTION.STR_GCS_VENTES_PIECES
    WHERE 0 = 1;

    -- B4. Vérifier les neuf tables avant de valider.
    SELECT COALESCE(SUM(NB), 0) INTO :v_restant
    FROM (
        SELECT COUNT(*) AS NB FROM AGRIDOME_MART.VENTES.FACT_VENTES_MACHINES
        UNION ALL
        SELECT COUNT(*) AS NB FROM AGRIDOME_MART.VENTES.FACT_VENTES_PIECES
        UNION ALL
        SELECT COUNT(*) AS NB FROM AGRIDOME_CORE.VENTES.VENTES_MACHINES
        UNION ALL
        SELECT COUNT(*) AS NB FROM AGRIDOME_CORE.VENTES.VENTES_PIECES
        UNION ALL
        SELECT COUNT(*) AS NB FROM AGRIDOME_RAW.VENTES.VENTES_MACHINES
        UNION ALL
        SELECT COUNT(*) AS NB FROM AGRIDOME_RAW.VENTES.VENTES_PIECES
        UNION ALL
        SELECT COUNT(*) AS NB FROM AGRIDOME_RAW.AZURE_INGESTION.VENTES_MACHINES_RAW
        UNION ALL
        SELECT COUNT(*) AS NB FROM AGRIDOME_RAW.GCP_INGESTION.VENTES_PIECES_RAW
        UNION ALL
        SELECT COUNT(*) AS NB FROM AGRIDOME_RAW.CLOUD_BUFFER.STREAM_INBOX
    );
    IF (v_restant <> 0) THEN RAISE e_non_vide; END IF;

    COMMIT;
    v_tx := FALSE;

    RETURN OBJECT_CONSTRUCT(
        'STATUT', 'RESET_TERMINE',
        'TABLES_DONNEES_VIDEES', 9,
        'TABLES_AUDIT_CLOUD_VIDEES', v_nb_audits,
        'STREAMS_PURGES', 2,
        'PIPES', 'LAISSES_EN_PAUSE',
        'HISTORIQUE_SNOWPIPE_REINITIALISE', FALSE
    );
EXCEPTION
    WHEN OTHER THEN
        IF (v_tx) THEN ROLLBACK; END IF;
        RAISE;
END;
$$;

-- ============================================================
-- C. CONTRÔLES APRÈS LE COMMIT
-- ============================================================

-- C1 : neuf lignes, tous les compteurs à zéro.
SELECT 'MART_MACHINES' AS CIBLE, COUNT(*) AS NB_LIGNES
FROM AGRIDOME_MART.VENTES.FACT_VENTES_MACHINES
UNION ALL
SELECT 'MART_PIECES' AS CIBLE, COUNT(*) AS NB_LIGNES
FROM AGRIDOME_MART.VENTES.FACT_VENTES_PIECES
UNION ALL
SELECT 'CORE_MACHINES' AS CIBLE, COUNT(*) AS NB_LIGNES
FROM AGRIDOME_CORE.VENTES.VENTES_MACHINES
UNION ALL
SELECT 'CORE_PIECES' AS CIBLE, COUNT(*) AS NB_LIGNES
FROM AGRIDOME_CORE.VENTES.VENTES_PIECES
UNION ALL
SELECT 'RAW_HISTORIQUE_MACHINES' AS CIBLE, COUNT(*) AS NB_LIGNES
FROM AGRIDOME_RAW.VENTES.VENTES_MACHINES
UNION ALL
SELECT 'RAW_HISTORIQUE_PIECES' AS CIBLE, COUNT(*) AS NB_LIGNES
FROM AGRIDOME_RAW.VENTES.VENTES_PIECES
UNION ALL
SELECT 'RAW_AZURE_MACHINES' AS CIBLE, COUNT(*) AS NB_LIGNES
FROM AGRIDOME_RAW.AZURE_INGESTION.VENTES_MACHINES_RAW
UNION ALL
SELECT 'RAW_GCP_PIECES' AS CIBLE, COUNT(*) AS NB_LIGNES
FROM AGRIDOME_RAW.GCP_INGESTION.VENTES_PIECES_RAW
UNION ALL
SELECT 'FILE_STREAM_INBOX' AS CIBLE, COUNT(*) AS NB_LIGNES
FROM AGRIDOME_RAW.CLOUD_BUFFER.STREAM_INBOX
ORDER BY CIBLE;

-- C2 : zéro ligne dans les deux streams, en l'absence de nouvel arrivage.
-- Si un stream est obsolète (STALE), le reset B échoue : ne pas le
-- recréer machinalement sans examiner la reprise.
SELECT 'AZURE_MACHINES' AS FLUX, COUNT(*) AS NB_LIGNES_STREAM
FROM AGRIDOME_RAW.AZURE_INGESTION.STR_AZURE_VENTES_MACHINES
UNION ALL
SELECT 'GCP_PIECES', COUNT(*)
FROM AGRIDOME_RAW.GCP_INGESTION.STR_GCS_VENTES_PIECES;

-- C3 : résultat de configuration/état des streams.
SHOW STREAMS LIKE 'STR_%VENTES%' IN DATABASE AGRIDOME_RAW;

-- ============================================================
-- D. REPRISE EXPLICITE DES PIPES : NON EXÉCUTÉE PAR DÉFAUT
-- Décommenter seulement après succès de B et compteurs C à zéro.
-- Cela ne rejoue pas automatiquement les chemins déjà chargés.
-- D'éventuels anciens messages en attente peuvent être traités à la reprise.
-- Ne pas laisser les pipes en pause au-delà de leur rétention de file.
-- ============================================================
-- ALTER PIPE AGRIDOME_RAW.AZURE_INGESTION.PIPE_AZURE_VENTES_MACHINES
--     SET PIPE_EXECUTION_PAUSED = FALSE;
-- ALTER PIPE AGRIDOME_RAW.GCP_INGESTION.PIPE_GCS_VENTES_PIECES
--     SET PIPE_EXECUTION_PAUSED = FALSE;

-- Vérifier ensuite executionState=RUNNING, puis seulement déposer les
-- nouveaux fichiers selon la stratégie de chemins retenue.
-- Le dépôt seul n'alimente pas CORE/MART tant que la chaîne aval
-- correspondante n'est pas appelée ou planifiée.


-- ============================================================
-- Projet : AgriDôme Data Platform
-- Objectif : supprimer les pipes et streams Azure / GCP
--
-- Ne supprime aucune table, donnée métier, intégration,
-- aucun stage, format, fichier cloud ou objet de notification.
--
-- Commandes DDL : ne pas encadrer par BEGIN / ROLLBACK
-- en pensant pouvoir annuler l'ensemble.
-- ============================================================

USE ROLE SYSADMIN;


-- ============================================================
-- 1. SUPPRESSION DES PIPES SNOWPIPE
-- ============================================================

DROP PIPE IF EXISTS
    AGRIDOME_RAW.AZURE_INGESTION.PIPE_AZURE_VENTES_MACHINES;

DROP PIPE IF EXISTS
    AGRIDOME_RAW.GCP_INGESTION.PIPE_GCS_VENTES_PIECES;


-- ============================================================
-- 2. SUPPRESSION DES STREAMS
-- Leurs positions et changements encore en attente sont abandonnés.
-- ============================================================

DROP STREAM IF EXISTS
    AGRIDOME_RAW.AZURE_INGESTION.STR_AZURE_VENTES_MACHINES;

DROP STREAM IF EXISTS
    AGRIDOME_RAW.GCP_INGESTION.STR_GCS_VENTES_PIECES;


-- ============================================================
-- 3. CONTRÔLES
-- Chacune des quatre commandes doit retourner zéro objet.
-- ============================================================

SHOW PIPES LIKE 'PIPE_AZURE_VENTES_MACHINES'
    IN SCHEMA AGRIDOME_RAW.AZURE_INGESTION;

SHOW PIPES LIKE 'PIPE_GCS_VENTES_PIECES'
    IN SCHEMA AGRIDOME_RAW.GCP_INGESTION;

SHOW STREAMS LIKE 'STR_AZURE_VENTES_MACHINES'
    IN SCHEMA AGRIDOME_RAW.AZURE_INGESTION;

SHOW STREAMS LIKE 'STR_GCS_VENTES_PIECES'
    IN SCHEMA AGRIDOME_RAW.GCP_INGESTION;

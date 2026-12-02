-- =============================================================
-- 51_audit_raccordement_cloud_core.sql | AgriDôme | 17/11/2026
-- =============================================================
-- PREMIÈRE EXÉCUTION : AUDIT SEUL. Le CALL fourni utilise FALSE.
-- Crée 2 tables d'audit dédiées et 1 procédure ; ne remplace aucune
-- table métier, aucun pipe, aucune vue du script 49.
-- Les objets AUDIT existants DQ_ISSUES / REJETS_VENTES_MACHINES
-- restent intacts. Aucun stream/task créé ou consommé ici.
--
-- MODE FALSE : écrit uniquement dans les deux nouvelles tables d'audit.
-- MODE TRUE : autorise aussi les NOUVELLES clés admissibles dans CORE.
-- AUCUN UPDATE ni DELETE de vente CORE, quel que soit le mode.
-- Ne pas passer TRUE avant examen des candidates et des règles métier.
-- Les règles 49 sont des contrôles partiels : pas une validation
-- exhaustive des référentiels, contrats commerciaux ou arrondis.
-- Ce script ne met pas à jour MART ; les tables FACT ne seront donc
-- pas actualisées par les éventuelles nouvelles insertions CORE.
--
-- STRATÉGIE MANUELLE DE LABORATOIRE
-- 1. Lire et figer les deux vues PREP dans des tables temporaires.
-- 2. Figer CORE pour la comparaison et refuser ses clés nulles/dupliquées.
-- 3. Classer erreurs, conflits RAW, alertes et écarts CORE.
-- 4. Transaction commune : audit + insertions éventuelles + bilan.
--    En erreur : ROLLBACK de cette transaction et run marqué ECHEC.
-- 5. Rejouable SÉQUENTIELLEMENT : les événements déjà connus sont
--    réobservés sans nouvelle ligne ; les ventes présentes restent intactes.
--
-- LIMITES / PRÉCAUTIONS
-- - Relecture complète des RAW : pas encore un traitement incrémental.
-- - Un seul appel et aucun autre écrivain sur les cibles CORE/audit
--   pendant l'appel. Les tables standard ne garantissent pas l'unicité
--   via une simple clé déclarative ; ceci n'est pas un verrou distribué.
-- - Snowpipe peut continuer à alimenter RAW. Les captures des deux flux
--   sont distinctes ; les arrivées après une capture attendront une relance.
-- - CALL hors de toute transaction déjà ouverte. Ne pas changer
--   AUTOCOMMIT à l'intérieur de la procédure.
-- - Les tables temporaires T51_* restent dans la session et sont
--   remplacées à l'appel suivant ; jamais de DDL dans la transaction métier.
-- - Ne pas modifier la structure d'une RAW ayant un futur stream.
--
-- ÉTAT OBSERVÉ AVANT CE SCRIPT
-- Azure : 618 lignes, 4 en erreur, 613 identiques, 1 écart commentaire.
-- GCP : 1335 lignes, 0 erreur, 1335 identiques, 290 lignes avec alerte.
-- VM202200483 : commentaire CORE complet à conserver (aucun UPDATE).
-- Les nombres attendus ci-dessus ne sont pas codés comme contraintes :
-- de nouveaux dépôts peuvent modifier les décomptes.
-- =============================================================

USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;

-- =============================================================
-- BLOC A : stockage persistant du suivi (nouveaux noms dédiés).
-- =============================================================
CREATE SCHEMA IF NOT EXISTS AGRIDOME_CORE.AUDIT;

CREATE TABLE IF NOT EXISTS AGRIDOME_CORE.AUDIT.CLOUD_RUNS (
    RUN_ID VARCHAR,
    STARTED_AT TIMESTAMP_LTZ,
    FINISHED_AT TIMESTAMP_LTZ,
    STATUT VARCHAR,
    MODE_EXECUTION VARCHAR,
    MACHINES_INSEREES NUMBER(38,0),
    PIECES_INSEREES NUMBER(38,0),
    EVENEMENTS_NOUVEAUX NUMBER(38,0),
    BILAN VARIANT,
    ERROR_MESSAGE VARCHAR
);

CREATE TABLE IF NOT EXISTS AGRIDOME_CORE.AUDIT.CLOUD_EVENEMENTS (
    EVENT_ID VARCHAR,
    FLUX VARCHAR,
    CATEGORIE VARCHAR,
    CLE_METIER VARCHAR,
    SOURCE_FILENAME VARCHAR,
    SOURCE_ROW_NUMBER NUMBER(38,0),
    RAW_LOADED_AT TIMESTAMP_LTZ,
    MOTIFS VARIANT,
    RAW_RECORD VARIANT,
    CORE_RECORD VARIANT,
    FIRST_SEEN_AT TIMESTAMP_LTZ,
    LAST_SEEN_AT TIMESTAMP_LTZ,
    FIRST_RUN_ID VARCHAR,
    LAST_RUN_ID VARCHAR,
    NB_OBSERVATIONS NUMBER(38,0)
);

-- =============================================================
-- BLOC B : procédure manuelle, sans écrasement des ventes CORE.
-- =============================================================
CREATE OR REPLACE PROCEDURE
 AGRIDOME_CORE.CLOUD_PREP.SP_RACCORDER_CLOUD_CORE(
    P_AUTORISER_INSERTIONS BOOLEAN DEFAULT FALSE
 )
COPY GRANTS
RETURNS VARIANT
LANGUAGE SQL
EXECUTE AS CALLER
AS
$$
DECLARE
    v_run_id VARCHAR DEFAULT UUID_STRING();
    v_mode VARCHAR;
    v_tx BOOLEAN DEFAULT FALSE;
    v_run_enregistre BOOLEAN DEFAULT FALSE;
    v_error VARCHAR;
    v_bad NUMBER DEFAULT 0;
    v_m_insert NUMBER DEFAULT 0;
    v_p_insert NUMBER DEFAULT 0;
    v_m_expected NUMBER DEFAULT 0;
    v_p_expected NUMBER DEFAULT 0;
    v_events_new NUMBER DEFAULT 0;
    v_report VARIANT;
    e_context EXCEPTION (-20001, 'Appeler hors transaction et avec un parametre non NULL.');
    e_core EXCEPTION (-20002, 'Cle NULL ou dupliquee dans CORE : aucune insertion effectuee.');
    e_counts EXCEPTION (-20003, 'Nombre insere inattendu : concurrence ou source modifiee.');
BEGIN
    IF (CURRENT_TRANSACTION() IS NOT NULL OR P_AUTORISER_INSERTIONS IS NULL) THEN
        RAISE e_context;
    END IF;
    v_mode := IFF(P_AUTORISER_INSERTIONS, 'INSERT_SEULEMENT', 'AUDIT_SEUL');

    BEGIN TRANSACTION;
    v_tx := TRUE;
    INSERT INTO AGRIDOME_CORE.AUDIT.CLOUD_RUNS
        (RUN_ID, STARTED_AT, STATUT, MODE_EXECUTION)
    VALUES (:v_run_id, CURRENT_TIMESTAMP(), 'EN_COURS', :v_mode);
    COMMIT;
    v_tx := FALSE;
    v_run_enregistre := TRUE;

    -- Captures avant la transaction d'écriture (CTAS = DDL).

    CREATE OR REPLACE TEMPORARY TABLE AGRIDOME_CORE.CLOUD_PREP.T51_M_SOURCE AS
    SELECT p.*,
        COUNT(DISTINCT CONTENU_METIER) OVER (
            PARTITION BY VENTE_ID
        ) AS NB_VERSIONS_METIER,
        ROW_NUMBER() OVER (
            PARTITION BY VENTE_ID
            ORDER BY RAW_LOADED_AT DESC NULLS LAST,
                     SOURCE_FILENAME ASC NULLS LAST,
                     SOURCE_ROW_NUMBER ASC NULLS LAST
        ) AS RANG_CLE
    FROM AGRIDOME_CORE.CLOUD_PREP.V_MACHINES_PREP p;

    CREATE OR REPLACE TEMPORARY TABLE AGRIDOME_CORE.CLOUD_PREP.T51_M_CORE AS
    SELECT * FROM AGRIDOME_CORE.VENTES.VENTES_MACHINES;

    SELECT COUNT(*) INTO :v_bad FROM (
        SELECT VENTE_ID
        FROM AGRIDOME_CORE.CLOUD_PREP.T51_M_CORE
        GROUP BY VENTE_ID
        HAVING VENTE_ID IS NULL OR COUNT(*) > 1
    );
    IF (v_bad > 0) THEN RAISE e_core; END IF;

    CREATE OR REPLACE TEMPORARY TABLE AGRIDOME_CORE.CLOUD_PREP.T51_M_DECISIONS AS
    SELECT s.*,
        OBJECT_CONSTRUCT_KEEP_NULL(t.*) AS CORE_RECORD,
        CASE
            WHEN t.VENTE_ID IS NULL THEN 'NOUVELLE_CLE'
            WHEN EQUAL_NULL(s.VENTE_ID, t.VENTE_ID)
                AND EQUAL_NULL(s.DATE_VENTE, t.DATE_VENTE)
                AND EQUAL_NULL(s.CONCESSION_ID, t.CONCESSION_ID)
                AND EQUAL_NULL(s.CLIENT_ID, t.CLIENT_ID)
                AND EQUAL_NULL(s.VENDEUR_ID, t.VENDEUR_ID)
                AND EQUAL_NULL(s.MODELE_ID, t.MODELE_ID)
                AND EQUAL_NULL(s.NUMERO_SERIE, t.NUMERO_SERIE)
                AND EQUAL_NULL(s.ETAT, t.ETAT)
                AND EQUAL_NULL(s.ANNEE_FABRICATION, t.ANNEE_FABRICATION)
                AND EQUAL_NULL(s.HEURES_COMPTEUR, t.HEURES_COMPTEUR)
                AND EQUAL_NULL(s.PRIX_CATALOGUE_HT, t.PRIX_CATALOGUE_HT)
                AND EQUAL_NULL(s.REMISE_PCT, t.REMISE_PCT)
                AND EQUAL_NULL(s.PRIX_VENTE_HT, t.PRIX_VENTE_HT)
                AND EQUAL_NULL(s.MONTANT_REPRISE_HT, t.MONTANT_REPRISE_HT)
                AND EQUAL_NULL(s.MODELE_REPRISE, t.MODELE_REPRISE)
                AND EQUAL_NULL(s.FINANCEMENT, t.FINANCEMENT)
                AND EQUAL_NULL(s.STATUT, t.STATUT)
                AND EQUAL_NULL(s.COMMENTAIRE, t.COMMENTAIRE)
                THEN 'DEJA_PRESENT_IDENTIQUE'
            ELSE 'ECART_CORE_A_ARBITRER'
        END AS DECISION
    FROM AGRIDOME_CORE.CLOUD_PREP.T51_M_SOURCE s
    LEFT JOIN AGRIDOME_CORE.CLOUD_PREP.T51_M_CORE t ON s.VENTE_ID = t.VENTE_ID
    WHERE s.VENTE_ID IS NOT NULL
      AND s.NB_VERSIONS_METIER = 1
      AND s.RANG_CLE = 1
      AND ARRAY_SIZE(s.ERREURS) = 0;

    CREATE OR REPLACE TEMPORARY TABLE AGRIDOME_CORE.CLOUD_PREP.T51_P_SOURCE AS
    SELECT p.*,
        COUNT(DISTINCT CONTENU_METIER) OVER (
            PARTITION BY LIGNE_ID
        ) AS NB_VERSIONS_METIER,
        ROW_NUMBER() OVER (
            PARTITION BY LIGNE_ID
            ORDER BY RAW_LOADED_AT DESC NULLS LAST,
                     SOURCE_FILENAME ASC NULLS LAST,
                     SOURCE_ROW_NUMBER ASC NULLS LAST
        ) AS RANG_CLE
    FROM AGRIDOME_CORE.CLOUD_PREP.V_PIECES_PREP p;

    CREATE OR REPLACE TEMPORARY TABLE AGRIDOME_CORE.CLOUD_PREP.T51_P_CORE AS
    SELECT * FROM AGRIDOME_CORE.VENTES.VENTES_PIECES;

    SELECT COUNT(*) INTO :v_bad FROM (
        SELECT LIGNE_ID
        FROM AGRIDOME_CORE.CLOUD_PREP.T51_P_CORE
        GROUP BY LIGNE_ID
        HAVING LIGNE_ID IS NULL OR COUNT(*) > 1
    );
    IF (v_bad > 0) THEN RAISE e_core; END IF;

    CREATE OR REPLACE TEMPORARY TABLE AGRIDOME_CORE.CLOUD_PREP.T51_P_DECISIONS AS
    SELECT s.*,
        OBJECT_CONSTRUCT_KEEP_NULL(t.*) AS CORE_RECORD,
        CASE
            WHEN t.LIGNE_ID IS NULL THEN 'NOUVELLE_CLE'
            WHEN EQUAL_NULL(s.LIGNE_ID, t.LIGNE_ID)
                AND EQUAL_NULL(s.TICKET_ID, t.TICKET_ID)
                AND EQUAL_NULL(s.DATE_TICKET, t.DATE_TICKET)
                AND EQUAL_NULL(s.CONCESSION_ID, t.CONCESSION_ID)
                AND EQUAL_NULL(s.CLIENT_ID, t.CLIENT_ID)
                AND EQUAL_NULL(s.PIECE_REF, t.PIECE_REF)
                AND EQUAL_NULL(s.TYPE_LIGNE, t.TYPE_LIGNE)
                AND EQUAL_NULL(s.QUANTITE, t.QUANTITE)
                AND EQUAL_NULL(s.PRIX_UNITAIRE_HT, t.PRIX_UNITAIRE_HT)
                AND EQUAL_NULL(s.REMISE_PCT, t.REMISE_PCT)
                AND EQUAL_NULL(s.CANAL, t.CANAL)
                AND EQUAL_NULL(s.MONTANT_NET_HT, t.MONTANT_NET_HT)
                THEN 'DEJA_PRESENT_IDENTIQUE'
            ELSE 'ECART_CORE_A_ARBITRER'
        END AS DECISION
    FROM AGRIDOME_CORE.CLOUD_PREP.T51_P_SOURCE s
    LEFT JOIN AGRIDOME_CORE.CLOUD_PREP.T51_P_CORE t ON s.LIGNE_ID = t.LIGNE_ID
    WHERE s.LIGNE_ID IS NOT NULL
      AND s.NB_VERSIONS_METIER = 1
      AND s.RANG_CLE = 1
      AND ARRAY_SIZE(s.ERREURS) = 0;

    -- Une ligne d'événement par observation RAW et catégorie.
    -- Le libellé client est corrigé dans le journal (tous canaux),
    -- sans remplacer la vue 49. Les alertes restent non bloquantes.
    CREATE OR REPLACE TEMPORARY TABLE
      AGRIDOME_CORE.CLOUD_PREP.T51_EVENEMENTS AS
    WITH observations AS (
        SELECT 'AZURE_MACHINES' AS FLUX, 'REJET_QUALITE' AS CATEGORIE,
            VENTE_ID AS CLE_METIER, SOURCE_FILENAME, SOURCE_ROW_NUMBER,
            RAW_LOADED_AT, CONTENU_METIER,
            TO_VARIANT(ERREURS) AS MOTIFS,
            RAW_RECORD, NULL::VARIANT AS CORE_RECORD
        FROM AGRIDOME_CORE.CLOUD_PREP.T51_M_SOURCE
        WHERE ARRAY_SIZE(ERREURS) > 0
        UNION ALL
        SELECT 'AZURE_MACHINES' AS FLUX, 'CONFLIT_RAW' AS CATEGORIE,
            VENTE_ID AS CLE_METIER, SOURCE_FILENAME, SOURCE_ROW_NUMBER,
            RAW_LOADED_AT, CONTENU_METIER,
            TO_VARIANT(ARRAY_CONSTRUCT('PLUSIEURS_CONTENUS_POUR_LA_MEME_CLE')) AS MOTIFS,
            RAW_RECORD, NULL::VARIANT AS CORE_RECORD
        FROM AGRIDOME_CORE.CLOUD_PREP.T51_M_SOURCE
        WHERE VENTE_ID IS NOT NULL AND NB_VERSIONS_METIER > 1
        UNION ALL
        SELECT 'AZURE_MACHINES' AS FLUX, 'ALERTE_NON_BLOQUANTE' AS CATEGORIE,
            VENTE_ID AS CLE_METIER, SOURCE_FILENAME, SOURCE_ROW_NUMBER,
            RAW_LOADED_AT, CONTENU_METIER,
            PARSE_JSON(REPLACE(TO_JSON(ALERTES), 'VENTE_COMPTOIR_CLIENT_NON_IDENTIFIE', 'CLIENT_NON_IDENTIFIE')) AS MOTIFS,
            RAW_RECORD, NULL::VARIANT AS CORE_RECORD
        FROM AGRIDOME_CORE.CLOUD_PREP.T51_M_SOURCE
        WHERE ARRAY_SIZE(ALERTES) > 0
        UNION ALL
        SELECT 'AZURE_MACHINES' AS FLUX, 'ECART_CORE' AS CATEGORIE,
            VENTE_ID AS CLE_METIER, SOURCE_FILENAME, SOURCE_ROW_NUMBER,
            RAW_LOADED_AT, CONTENU_METIER,
            TO_VARIANT(ARRAY_CONSTRUCT('CORE_CONSERVE_SANS_ECRASEMENT')) AS MOTIFS,
            RAW_RECORD, CORE_RECORD AS CORE_RECORD
        FROM AGRIDOME_CORE.CLOUD_PREP.T51_M_DECISIONS
        WHERE DECISION = 'ECART_CORE_A_ARBITRER'
        UNION ALL
        SELECT 'GCP_PIECES' AS FLUX, 'REJET_QUALITE' AS CATEGORIE,
            LIGNE_ID AS CLE_METIER, SOURCE_FILENAME, SOURCE_ROW_NUMBER,
            RAW_LOADED_AT, CONTENU_METIER,
            TO_VARIANT(ERREURS) AS MOTIFS,
            RAW_RECORD, NULL::VARIANT AS CORE_RECORD
        FROM AGRIDOME_CORE.CLOUD_PREP.T51_P_SOURCE
        WHERE ARRAY_SIZE(ERREURS) > 0
        UNION ALL
        SELECT 'GCP_PIECES' AS FLUX, 'CONFLIT_RAW' AS CATEGORIE,
            LIGNE_ID AS CLE_METIER, SOURCE_FILENAME, SOURCE_ROW_NUMBER,
            RAW_LOADED_AT, CONTENU_METIER,
            TO_VARIANT(ARRAY_CONSTRUCT('PLUSIEURS_CONTENUS_POUR_LA_MEME_CLE')) AS MOTIFS,
            RAW_RECORD, NULL::VARIANT AS CORE_RECORD
        FROM AGRIDOME_CORE.CLOUD_PREP.T51_P_SOURCE
        WHERE LIGNE_ID IS NOT NULL AND NB_VERSIONS_METIER > 1
        UNION ALL
        SELECT 'GCP_PIECES' AS FLUX, 'ALERTE_NON_BLOQUANTE' AS CATEGORIE,
            LIGNE_ID AS CLE_METIER, SOURCE_FILENAME, SOURCE_ROW_NUMBER,
            RAW_LOADED_AT, CONTENU_METIER,
            PARSE_JSON(REPLACE(TO_JSON(ALERTES), 'VENTE_COMPTOIR_CLIENT_NON_IDENTIFIE', 'CLIENT_NON_IDENTIFIE')) AS MOTIFS,
            RAW_RECORD, NULL::VARIANT AS CORE_RECORD
        FROM AGRIDOME_CORE.CLOUD_PREP.T51_P_SOURCE
        WHERE ARRAY_SIZE(ALERTES) > 0
        UNION ALL
        SELECT 'GCP_PIECES' AS FLUX, 'ECART_CORE' AS CATEGORIE,
            LIGNE_ID AS CLE_METIER, SOURCE_FILENAME, SOURCE_ROW_NUMBER,
            RAW_LOADED_AT, CONTENU_METIER,
            TO_VARIANT(ARRAY_CONSTRUCT('CORE_CONSERVE_SANS_ECRASEMENT')) AS MOTIFS,
            RAW_RECORD, CORE_RECORD AS CORE_RECORD
        FROM AGRIDOME_CORE.CLOUD_PREP.T51_P_DECISIONS
        WHERE DECISION = 'ECART_CORE_A_ARBITRER'
    ), identifies AS (
        SELECT o.*,
            SHA2(TO_JSON(ARRAY_CONSTRUCT(
                FLUX, CATEGORIE, CLE_METIER, SOURCE_FILENAME,
                SOURCE_ROW_NUMBER, CONTENU_METIER, TO_JSON(MOTIFS)
            )), 256) AS EVENT_ID
        FROM observations o
    )
    SELECT * FROM identifies
    QUALIFY ROW_NUMBER() OVER (
        PARTITION BY EVENT_ID ORDER BY RAW_LOADED_AT DESC NULLS LAST
    ) = 1;

    SELECT COUNT(*) INTO :v_m_expected
    FROM AGRIDOME_CORE.CLOUD_PREP.T51_M_DECISIONS
    WHERE DECISION = 'NOUVELLE_CLE';
    SELECT COUNT(*) INTO :v_p_expected
    FROM AGRIDOME_CORE.CLOUD_PREP.T51_P_DECISIONS
    WHERE DECISION = 'NOUVELLE_CLE';

    -- Relecture des bilans du lot figé, avant toute écriture métier.
    -- Bilan calculé à partir des captures du lot.
    SELECT OBJECT_CONSTRUCT(
        'MACHINES_RAW',       m.NB_RAW,
        'PIECES_RAW',         p.NB_RAW,
        'MACHINES_NOUVELLES', :v_m_expected,
        'PIECES_NOUVELLES',   :v_p_expected,
        'EVENEMENTS_DU_LOT',  e.NB_EVENEMENTS,
        'REJETS_QUALITE',     e.NB_REJETS,
        'ECARTS_CORE',        e.NB_ECARTS,
        'CONFLITS_RAW',       e.NB_CONFLITS,
        'ALERTES',            e.NB_ALERTES
    )
    INTO :v_report
    FROM (
        SELECT COUNT(*) AS NB_RAW
        FROM AGRIDOME_CORE.CLOUD_PREP.T51_M_SOURCE
    ) m
    CROSS JOIN (
        SELECT COUNT(*) AS NB_RAW
        FROM AGRIDOME_CORE.CLOUD_PREP.T51_P_SOURCE
    ) p
    CROSS JOIN (
        SELECT
            COUNT(*) AS NB_EVENEMENTS,
            COALESCE(COUNT_IF(
                CATEGORIE = 'REJET_QUALITE'
            ), 0) AS NB_REJETS,
            COALESCE(COUNT_IF(
                CATEGORIE = 'ECART_CORE'
            ), 0) AS NB_ECARTS,
            COALESCE(COUNT_IF(
                CATEGORIE = 'CONFLIT_RAW'
            ), 0) AS NB_CONFLITS,
            COALESCE(COUNT_IF(
                CATEGORIE = 'ALERTE_NON_BLOQUANTE'
            ), 0) AS NB_ALERTES
        FROM AGRIDOME_CORE.CLOUD_PREP.T51_EVENEMENTS
    ) e;

    -- Seules les écritures suivantes sont dans cette transaction.
    BEGIN TRANSACTION;
    v_tx := TRUE;

    SELECT COUNT(*) INTO :v_events_new
    FROM AGRIDOME_CORE.CLOUD_PREP.T51_EVENEMENTS s
    WHERE NOT EXISTS (
        SELECT 1 FROM AGRIDOME_CORE.AUDIT.CLOUD_EVENEMENTS t
        WHERE t.EVENT_ID = s.EVENT_ID
    );

    MERGE INTO AGRIDOME_CORE.AUDIT.CLOUD_EVENEMENTS t
    USING AGRIDOME_CORE.CLOUD_PREP.T51_EVENEMENTS s
    ON t.EVENT_ID = s.EVENT_ID
    WHEN MATCHED THEN UPDATE SET
        t.LAST_SEEN_AT = CURRENT_TIMESTAMP(),
        t.LAST_RUN_ID = :v_run_id,
        t.NB_OBSERVATIONS = t.NB_OBSERVATIONS + 1
    WHEN NOT MATCHED THEN INSERT (
        EVENT_ID, FLUX, CATEGORIE, CLE_METIER, SOURCE_FILENAME,
        SOURCE_ROW_NUMBER, RAW_LOADED_AT, MOTIFS, RAW_RECORD,
        CORE_RECORD, FIRST_SEEN_AT, LAST_SEEN_AT, FIRST_RUN_ID,
        LAST_RUN_ID, NB_OBSERVATIONS
    ) VALUES (
        s.EVENT_ID, s.FLUX, s.CATEGORIE, s.CLE_METIER, s.SOURCE_FILENAME,
        s.SOURCE_ROW_NUMBER, s.RAW_LOADED_AT, s.MOTIFS, s.RAW_RECORD,
        s.CORE_RECORD, CURRENT_TIMESTAMP(), CURRENT_TIMESTAMP(),
        :v_run_id, :v_run_id, 1
    );

    IF (P_AUTORISER_INSERTIONS) THEN

        MERGE INTO AGRIDOME_CORE.VENTES.VENTES_MACHINES t
        USING (
            SELECT * FROM AGRIDOME_CORE.CLOUD_PREP.T51_M_DECISIONS
            WHERE DECISION = 'NOUVELLE_CLE'
        ) s
        ON t.VENTE_ID = s.VENTE_ID
        WHEN NOT MATCHED THEN INSERT (
            VENTE_ID, DATE_VENTE, CONCESSION_ID,
            CLIENT_ID, VENDEUR_ID, MODELE_ID,
            NUMERO_SERIE, ETAT, ANNEE_FABRICATION,
            HEURES_COMPTEUR, PRIX_CATALOGUE_HT, REMISE_PCT,
            PRIX_VENTE_HT, MONTANT_REPRISE_HT, MODELE_REPRISE,
            FINANCEMENT, STATUT, COMMENTAIRE,
            SOURCE_FILENAME, SOURCE_ROW_NUMBER, RAW_LOADED_AT,
            TRANSFORMED_AT, RUN_ID
        ) VALUES (
            s.VENTE_ID, s.DATE_VENTE, s.CONCESSION_ID,
            s.CLIENT_ID, s.VENDEUR_ID, s.MODELE_ID,
            s.NUMERO_SERIE, s.ETAT, s.ANNEE_FABRICATION,
            s.HEURES_COMPTEUR, s.PRIX_CATALOGUE_HT, s.REMISE_PCT,
            s.PRIX_VENTE_HT, s.MONTANT_REPRISE_HT, s.MODELE_REPRISE,
            s.FINANCEMENT, s.STATUT, s.COMMENTAIRE,
            s.SOURCE_FILENAME, s.SOURCE_ROW_NUMBER, s.RAW_LOADED_AT,
            CURRENT_TIMESTAMP(), :v_run_id
        );
        v_m_insert := SQLROWCOUNT;
        IF (v_m_insert <> v_m_expected) THEN RAISE e_counts; END IF;

        MERGE INTO AGRIDOME_CORE.VENTES.VENTES_PIECES t
        USING (
            SELECT * FROM AGRIDOME_CORE.CLOUD_PREP.T51_P_DECISIONS
            WHERE DECISION = 'NOUVELLE_CLE'
        ) s
        ON t.LIGNE_ID = s.LIGNE_ID
        WHEN NOT MATCHED THEN INSERT (
            LIGNE_ID, TICKET_ID, DATE_TICKET,
            CONCESSION_ID, CLIENT_ID, PIECE_REF,
            TYPE_LIGNE, QUANTITE, PRIX_UNITAIRE_HT,
            REMISE_PCT, CANAL, MONTANT_NET_HT,
            SOURCE_FILENAME, SOURCE_ROW_NUMBER, RAW_LOADED_AT,
            TRANSFORMED_AT, RUN_ID
        ) VALUES (
            s.LIGNE_ID, s.TICKET_ID, s.DATE_TICKET,
            s.CONCESSION_ID, s.CLIENT_ID, s.PIECE_REF,
            s.TYPE_LIGNE, s.QUANTITE, s.PRIX_UNITAIRE_HT,
            s.REMISE_PCT, s.CANAL, s.MONTANT_NET_HT,
            s.SOURCE_FILENAME, s.SOURCE_ROW_NUMBER, s.RAW_LOADED_AT,
            CURRENT_TIMESTAMP(), :v_run_id
        );
        v_p_insert := SQLROWCOUNT;
        IF (v_p_insert <> v_p_expected) THEN RAISE e_counts; END IF;

        -- Garde-fou après insertion, avant COMMIT.
        SELECT COUNT(*) INTO :v_bad FROM (
            SELECT VENTE_ID FROM AGRIDOME_CORE.VENTES.VENTES_MACHINES
            GROUP BY VENTE_ID HAVING VENTE_ID IS NULL OR COUNT(*) > 1
        );
        IF (v_bad > 0) THEN RAISE e_core; END IF;
        SELECT COUNT(*) INTO :v_bad FROM (
            SELECT LIGNE_ID FROM AGRIDOME_CORE.VENTES.VENTES_PIECES
            GROUP BY LIGNE_ID HAVING LIGNE_ID IS NULL OR COUNT(*) > 1
        );
        IF (v_bad > 0) THEN RAISE e_core; END IF;
    END IF;

    UPDATE AGRIDOME_CORE.AUDIT.CLOUD_RUNS
    SET FINISHED_AT = CURRENT_TIMESTAMP(), STATUT = 'SUCCES',
        MACHINES_INSEREES = :v_m_insert,
        PIECES_INSEREES = :v_p_insert,
        EVENEMENTS_NOUVEAUX = :v_events_new,
        BILAN = :v_report
    WHERE RUN_ID = :v_run_id;

    COMMIT;
    v_tx := FALSE;
    RETURN OBJECT_CONSTRUCT(
        'RUN_ID', v_run_id, 'STATUT', 'SUCCES', 'MODE', v_mode,
        'MACHINES_INSEREES', v_m_insert, 'PIECES_INSEREES', v_p_insert,
        'EVENEMENTS_NOUVEAUX', v_events_new, 'BILAN', v_report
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
            UPDATE AGRIDOME_CORE.AUDIT.CLOUD_RUNS
            SET FINISHED_AT = CURRENT_TIMESTAMP(), STATUT = 'ECHEC',
                MACHINES_INSEREES = 0, PIECES_INSEREES = 0,
                EVENEMENTS_NOUVEAUX = 0, ERROR_MESSAGE = :v_error
            WHERE RUN_ID = :v_run_id;
            COMMIT;
        END IF;
        RAISE;
END;
$$;

-- =============================================================
-- BLOC C : premier appel MANUEL. Garder FALSE pour cette étape.
-- Cette exécution écrit dans l'audit, mais PAS dans les ventes CORE.
-- =============================================================
CALL AGRIDOME_CORE.CLOUD_PREP.SP_RACCORDER_CLOUD_CORE(FALSE);

-- Exécuter immédiatement après le CALL, dans la même session.
SET RUN_51 = (
    SELECT $1:RUN_ID::VARCHAR
    FROM TABLE(RESULT_SCAN(LAST_QUERY_ID()))
);

-- =============================================================
-- BLOC D : contrôles à transmettre (D1, D2 et D3).
-- =============================================================

-- D1 : résultat de CET appel, pas d'une autre session.
SELECT RUN_ID, STARTED_AT, FINISHED_AT, STATUT, MODE_EXECUTION,
    MACHINES_INSEREES, PIECES_INSEREES, EVENEMENTS_NOUVEAUX,
    BILAN, ERROR_MESSAGE
FROM AGRIDOME_CORE.AUDIT.CLOUD_RUNS
WHERE RUN_ID = $RUN_51;

-- D2 : événements observés par cet appel, regroupés par catégorie.
-- Une ligne peut porter plusieurs motifs, ou plusieurs catégories.
SELECT FLUX, CATEGORIE, COUNT(*) AS NB_EVENEMENTS
FROM AGRIDOME_CORE.AUDIT.CLOUD_EVENEMENTS
WHERE LAST_RUN_ID = $RUN_51
GROUP BY FLUX, CATEGORIE
ORDER BY FLUX, CATEGORIE;

-- D3 : prouver que le commentaire CORE est resté intact.
SELECT VENTE_ID, COMMENTAIRE, LENGTH(COMMENTAIRE) AS LONGUEUR_COMMENTAIRE,
    SOURCE_FILENAME, RUN_ID
FROM AGRIDOME_CORE.VENTES.VENTES_MACHINES
WHERE VENTE_ID = 'VM202200483';

-- D4 : lecture du journal technique si l'appel échoue avant le SET.
-- Consulter dans ce cas le run de votre appel, identifiable par son heure.
SELECT * FROM AGRIDOME_CORE.AUDIT.CLOUD_RUNS
ORDER BY STARTED_AT DESC LIMIT 10;

-- =============================================================
-- TEST DE REJEU (facultatif, seulement après le premier bilan)
-- Réexécuter C puis D, avec FALSE et sans nouvel arrivage RAW :
-- - nouveau RUN_ID ;
-- - EVENEMENTS_NOUVEAUX = 0 ;
-- - aucune vente insérée ;
-- - mêmes événements, LAST_RUN_ID et NB_OBSERVATIONS mis à jour.
-- =============================================================

-- Mode insertion disponible MAIS NON APPELÉ par ce fichier :
-- Après examen des candidates et validation des règles seulement :
-- CALL AGRIDOME_CORE.CLOUD_PREP.SP_RACCORDER_CLOUD_CORE(TRUE);
-- Les clés existantes restent inchangées même en mode TRUE.
-- Le prochain script préparera le passage aux streams / incrémental,
-- puis aux tasks. Ne pas brancher une task sur cette reprise complète
-- en prétendant qu'elle consomme déjà un stream.
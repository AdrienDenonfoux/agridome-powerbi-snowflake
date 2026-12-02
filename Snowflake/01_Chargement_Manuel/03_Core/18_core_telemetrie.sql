-- ============================================================
-- 18_core_telemetrie.sql
-- ============================================================
-- SOURCE
--   AGRIDOME_RAW.TELEMETRIE.MESSAGES
--
-- RÉFÉRENTIEL
--   AGRIDOME_CORE.PARC.PARC_MACHINES
--
-- CIBLES
--   AGRIDOME_CORE.TELEMETRIE.MESSAGES
--   AGRIDOME_CORE.AUDIT.DQ_ISSUES
--
-- PÉRIMÈTRE DE CETTE VERSION
--   Identifiants, horodatage UTC, compteur moteur,
--   température liquide, pression hydraulique, position GPS,
--   tableau de codes défaut et message JSON source.
--
-- IMPORTANT
--   RAW reste inchangé.
--   Reconstruction complète de CORE.
--   Même session pour les tables temporaires et $RUN_ID.
--   Ne pas lancer la publication sur un RAW vide/incomplet.
-- ============================================================


-- ============================================================
-- 0. CONTEXTE
-- ============================================================

USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;

USE DATABASE AGRIDOME_CORE;

CREATE SCHEMA IF NOT EXISTS AGRIDOME_CORE.TELEMETRIE;

USE SCHEMA TELEMETRIE;

SET RUN_ID = (SELECT UUID_STRING());

SELECT $RUN_ID AS RUN_ID_EXECUTION;


-- ============================================================
-- 1. PRÉREQUIS
-- ============================================================

SELECT
    'RAW_MESSAGES' AS OBJET,
    COUNT(*) AS NOMBRE_LIGNES
FROM AGRIDOME_RAW.TELEMETRIE.MESSAGES

UNION ALL

SELECT
    'CORE_PARC',
    COUNT(*)
FROM AGRIDOME_CORE.PARC.PARC_MACHINES;


-- Vérifier les fichiers réellement présents dans RAW.

SELECT
    SOURCE_FILENAME,
    COUNT(*) AS NOMBRE_MESSAGES

FROM AGRIDOME_RAW.TELEMETRIE.MESSAGES

GROUP BY SOURCE_FILENAME

ORDER BY SOURCE_FILENAME;


-- ============================================================
-- 2. TABLE CIBLE
-- ============================================================
-- HORODATAGE_UTC :
--   TIMESTAMP_NTZ interprété selon la convention UTC du projet.
--
-- PAYLOAD_SOURCE :
--   JSON d'origine, non corrigé.
--   Les analyses nettoyées doivent utiliser les colonnes typées,
--   et non les valeurs sources éventuellement invalides.
-- ============================================================

CREATE TABLE IF NOT EXISTS
    AGRIDOME_CORE.TELEMETRIE.MESSAGES (
        MSG_ID                  VARCHAR,
        NUMERO_SERIE            VARCHAR,
        HORODATAGE_UTC          TIMESTAMP_NTZ,

        HEURES_MOTEUR           NUMBER(14, 2),
        TEMP_LIQUIDE_C          NUMBER(10, 2),
        PRESSION_HYDRAULIQUE_BAR NUMBER(12, 2),

        LATITUDE                NUMBER(10, 6),
        LONGITUDE               NUMBER(10, 6),

        CODES_DEFAUT            VARIANT,
        PAYLOAD_SOURCE          VARIANT,

        SOURCE_FILENAME         VARCHAR,
        SOURCE_ROW_NUMBER       NUMBER,
        RAW_LOADED_AT           TIMESTAMP_LTZ,
        TRANSFORMED_AT          TIMESTAMP_LTZ,
        RUN_ID                  VARCHAR
    );


-- ============================================================
-- 3. EXTRACTION ET CONVERSIONS
-- ============================================================
-- Les deux formats d'horodatage sont explicitement reconnus :
--   2025-06-14T09:00:00Z
--   14/06/2025 09:00:00
--
-- Ici, la lettre Z est lue comme un suffixe littéral :
-- les valeurs obtenues sont conservées comme heures UTC.
--
-- Le nouveau champ température est prioritaire s'il est
-- convertible ; sinon, repli sur l'ancien champ.
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_TEL_TYPES AS

SELECT
    r.PAYLOAD,

    NULLIF(
        TRIM(r.PAYLOAD:msg_id::VARCHAR),
        ''
    ) AS MSG_ID,

    NULLIF(
        UPPER(TRIM(r.PAYLOAD:numero_serie::VARCHAR)),
        ''
    ) AS NUMERO_SERIE,

    COALESCE(
        TRY_TO_TIMESTAMP_NTZ(
            r.PAYLOAD:horodatage::VARCHAR,
            'YYYY-MM-DD"T"HH24:MI:SS"Z"'
        ),
        TRY_TO_TIMESTAMP_NTZ(
            r.PAYLOAD:horodatage::VARCHAR,
            'DD/MM/YYYY HH24:MI:SS'
        )
    ) AS HORODATAGE_UTC,

    TRY_TO_DECIMAL(
        r.PAYLOAD:moteur:heures_moteur::VARCHAR,
        14, 2
    ) AS HEURES_MOTEUR,

    COALESCE(
        TRY_TO_DECIMAL(
            r.PAYLOAD:moteur:temperature_liquide_c::VARCHAR,
            10, 2
        ),
        TRY_TO_DECIMAL(
            r.PAYLOAD:moteur:temp_liquide_c::VARCHAR,
            10, 2
        )
    ) AS TEMP_LIQUIDE_C,

    TRY_TO_DECIMAL(
        r.PAYLOAD:hydraulique:pression_bar::VARCHAR,
        12, 2
    ) AS PRESSION_HYDRAULIQUE_BAR,

    TRY_TO_DECIMAL(
        r.PAYLOAD:position:lat::VARCHAR,
        10, 6
    ) AS LATITUDE,

    TRY_TO_DECIMAL(
        r.PAYLOAD:position:lon::VARCHAR,
        10, 6
    ) AS LONGITUDE,

    r.PAYLOAD:codes_defaut AS CODES_DEFAUT,

    r.SOURCE_FILENAME,
    r.SOURCE_ROW_NUMBER,
    r.LOADED_AT AS RAW_LOADED_AT,

    OBJECT_CONSTRUCT_KEEP_NULL(
        'PAYLOAD', r.PAYLOAD,
        'SOURCE_FILENAME', r.SOURCE_FILENAME,
        'SOURCE_ROW_NUMBER', r.SOURCE_ROW_NUMBER,
        'LOADED_AT', r.LOADED_AT
    ) AS RAW_RECORD

FROM AGRIDOME_RAW.TELEMETRIE.MESSAGES r;


-- ============================================================
-- 4. COMPARAISON DES COPIES
-- ============================================================
-- Comparaison du JSON complet par MSG_ID.
--
-- Même contenu :
--   une seule copie sera publiée.
--
-- Contenu différent :
--   rejet de toutes les versions.
--
-- On ne choisit pas arbitrairement la "dernière version".
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_TEL_DOUBLONS AS

SELECT
    MSG_ID,
    COUNT(*) AS OCCURRENCES,
    COUNT(DISTINCT PAYLOAD) AS VERSIONS_DISTINCTES

FROM TMP_TEL_TYPES

GROUP BY MSG_ID;


CREATE OR REPLACE TEMPORARY TABLE TMP_TEL_RELATIONS AS

SELECT
    t.*,
    d.OCCURRENCES,
    d.VERSIONS_DISTINCTES,

    EXISTS (
        SELECT 1

        FROM AGRIDOME_CORE.PARC.PARC_MACHINES p

        WHERE p.NUMERO_SERIE = t.NUMERO_SERIE
    ) AS MACHINE_EXISTE,

    EXISTS (
        SELECT 1

        FROM AGRIDOME_CORE.PARC.PARC_MACHINES p

        WHERE p.NUMERO_SERIE = t.NUMERO_SERIE
          AND p.CONNECTE = TRUE
    ) AS MACHINE_DECLAREE_CONNECTEE,

    ROW_NUMBER() OVER (
        PARTITION BY t.MSG_ID

        ORDER BY
            t.SOURCE_FILENAME,
            t.SOURCE_ROW_NUMBER,
            t.RAW_LOADED_AT
    ) AS RANG_COPIE

FROM TMP_TEL_TYPES t

LEFT JOIN TMP_TEL_DOUBLONS d
    ON t.MSG_ID = d.MSG_ID;


-- ============================================================
-- 5. VALIDITÉ DES MESURES
-- ============================================================
-- Les indicateurs ci-dessous servent aussi à publier NULL
-- lorsque la mesure n'est pas exploitable.
--
-- Une position GPS n'est conservée que si les deux coordonnées
-- sont valides et que le couple n'est pas (0,0).
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_TEL_VALIDITE AS

SELECT
    t.*,

    COALESCE(
        HEURES_MOTEUR >= 0,
        FALSE
    ) AS COMPTEUR_VALIDE,

    COALESCE(
        TEMP_LIQUIDE_C BETWEEN -30 AND 130,
        FALSE
    ) AS TEMPERATURE_VALIDE,

    COALESCE(
        PRESSION_HYDRAULIQUE_BAR >= 0,
        FALSE
    ) AS PRESSION_VALIDE,

    COALESCE(
        LATITUDE BETWEEN -90 AND 90
        AND LONGITUDE BETWEEN -180 AND 180
        AND NOT (LATITUDE = 0 AND LONGITUDE = 0),
        FALSE
    ) AS POSITION_VALIDE,

    COALESCE(
        IS_ARRAY(CODES_DEFAUT),
        FALSE
    ) AS CODES_DEFAUT_VALIDES

FROM TMP_TEL_RELATIONS t;


-- ============================================================
-- 6. ERREURS ET AVERTISSEMENTS
-- ============================================================
-- Une mesure invalide ne rejette pas tout le message.
--
-- CONNECTE = FALSE dans le parc :
--   avertissement, pas rejet automatique.
--
-- Les copies identiques écartées sont tracées en WARNING.
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_TEL_CONTROLES AS

SELECT
    t.*,

    ARRAY_CONSTRUCT_COMPACT(
        IFF(
            NOT COALESCE(IS_OBJECT(PAYLOAD), FALSE),
            'PAYLOAD_NON_OBJET',
            NULL
        ),

        IFF(
            MSG_ID IS NULL,
            'MSG_ID_ABSENT',
            NULL
        ),

        IFF(
            VERSIONS_DISTINCTES > 1,
            'MSG_ID_CONTENUS_CONFLICTUELS',
            NULL
        ),

        IFF(
            HORODATAGE_UTC IS NULL,
            'HORODATAGE_ABSENT_OU_INVALIDE',
            NULL
        ),

        IFF(
            NOT MACHINE_EXISTE,
            'MACHINE_ABSENTE_OU_INCONNUE',
            NULL
        )
    ) AS ERREURS,

    ARRAY_CONSTRUCT_COMPACT(
        IFF(
            VERSIONS_DISTINCTES = 1
            AND RANG_COPIE > 1,
            'COPIE_IDENTIQUE_NON_PUBLIEE',
            NULL
        ),

        IFF(
            MACHINE_EXISTE
            AND NOT MACHINE_DECLAREE_CONNECTEE,
            'MACHINE_NON_DECLAREE_CONNECTEE',
            NULL
        ),

        IFF(
            NOT COMPTEUR_VALIDE,
            'COMPTEUR_ABSENT_OU_INVALIDE',
            NULL
        ),

        IFF(
            NOT TEMPERATURE_VALIDE,
            'TEMPERATURE_ABSENTE_OU_INVALIDE',
            NULL
        ),

        IFF(
            NOT PRESSION_VALIDE,
            'PRESSION_ABSENTE_OU_INVALIDE',
            NULL
        ),

        IFF(
            NOT POSITION_VALIDE,
            'POSITION_ABSENTE_OU_INVALIDE',
            NULL
        ),

        IFF(
            NOT CODES_DEFAUT_VALIDES,
            'CODES_DEFAUT_ABSENTS_OU_NON_TABLEAU',
            NULL
        )
    ) AS AVERTISSEMENTS

FROM TMP_TEL_VALIDITE t;


-- ============================================================
-- 7. BILAN AVANT PUBLICATION
-- ============================================================

SELECT
    COUNT(*) AS OCCURRENCES_RAW,

    COUNT_IF(
        ARRAY_SIZE(ERREURS) > 0
    ) AS OCCURRENCES_REJETEES,

    COUNT_IF(
        ARRAY_SIZE(ERREURS) = 0
        AND RANG_COPIE > 1
    ) AS COPIES_IDENTIQUES_ECARTEES,

    COUNT_IF(
        ARRAY_SIZE(ERREURS) = 0
        AND RANG_COPIE = 1
    ) AS MESSAGES_A_PUBLIER

FROM TMP_TEL_CONTROLES;


SELECT
    e.VALUE::VARCHAR AS RULE_CODE,
    COUNT(*) AS NOMBRE_OCCURRENCES

FROM TMP_TEL_CONTROLES t,
LATERAL FLATTEN(INPUT => t.ERREURS) e

GROUP BY e.VALUE::VARCHAR

ORDER BY RULE_CODE;


SELECT
    a.VALUE::VARCHAR AS RULE_CODE,
    COUNT(*) AS NOMBRE_OCCURRENCES

FROM TMP_TEL_CONTROLES t,
LATERAL FLATTEN(INPUT => t.AVERTISSEMENTS) a

GROUP BY a.VALUE::VARCHAR

ORDER BY RULE_CODE;


-- Échantillon de messages rejetés.

SELECT
    MSG_ID,
    NUMERO_SERIE,
    ERREURS,
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER

FROM TMP_TEL_CONTROLES

WHERE ARRAY_SIZE(ERREURS) > 0

ORDER BY SOURCE_FILENAME, SOURCE_ROW_NUMBER

LIMIT 100;


-- ============================================================
-- POINT D'ARRÊT MANUEL
-- ============================================================
-- Vérifier :
--   - RAW et parc CORE non vides ;
--   - tous les fichiers voulus ont été chargés ;
--   - rejets et avertissements compris ;
--   - cohérence du bilan :
--       RAW = rejetés + copies écartées + messages à publier.
--
-- La publication remplace TOUT le contenu CORE.
-- ============================================================


-- ============================================================
-- 8. PUBLICATION TRANSACTIONNELLE
-- ============================================================
-- En cas d'erreur : ROLLBACK;
-- Ne pas exécuter COMMIT après une erreur.
-- ============================================================

BEGIN TRANSACTION;


INSERT INTO AGRIDOME_CORE.AUDIT.DQ_ISSUES (
    RUN_ID,
    DETECTED_AT,
    SOURCE_TABLE,
    BUSINESS_KEY,
    SEVERITY,
    RULE_CODE,
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER,
    RAW_RECORD
)
SELECT
    $RUN_ID,
    CURRENT_TIMESTAMP(),
    'AGRIDOME_RAW.TELEMETRIE.MESSAGES',
    t.MSG_ID,
    'ERROR',
    e.VALUE::VARCHAR,
    t.SOURCE_FILENAME,
    t.SOURCE_ROW_NUMBER,
    t.RAW_RECORD

FROM TMP_TEL_CONTROLES t,
LATERAL FLATTEN(INPUT => t.ERREURS) e;


INSERT INTO AGRIDOME_CORE.AUDIT.DQ_ISSUES (
    RUN_ID,
    DETECTED_AT,
    SOURCE_TABLE,
    BUSINESS_KEY,
    SEVERITY,
    RULE_CODE,
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER,
    RAW_RECORD
)
SELECT
    $RUN_ID,
    CURRENT_TIMESTAMP(),
    'AGRIDOME_RAW.TELEMETRIE.MESSAGES',
    t.MSG_ID,
    'WARNING',
    a.VALUE::VARCHAR,
    t.SOURCE_FILENAME,
    t.SOURCE_ROW_NUMBER,
    t.RAW_RECORD

FROM TMP_TEL_CONTROLES t,
LATERAL FLATTEN(INPUT => t.AVERTISSEMENTS) a;


DELETE FROM AGRIDOME_CORE.TELEMETRIE.MESSAGES;


INSERT INTO AGRIDOME_CORE.TELEMETRIE.MESSAGES (
    MSG_ID,
    NUMERO_SERIE,
    HORODATAGE_UTC,
    HEURES_MOTEUR,
    TEMP_LIQUIDE_C,
    PRESSION_HYDRAULIQUE_BAR,
    LATITUDE,
    LONGITUDE,
    CODES_DEFAUT,
    PAYLOAD_SOURCE,
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER,
    RAW_LOADED_AT,
    TRANSFORMED_AT,
    RUN_ID
)
SELECT
    MSG_ID,
    NUMERO_SERIE,
    HORODATAGE_UTC,

    IFF(
        COMPTEUR_VALIDE,
        HEURES_MOTEUR,
        NULL
    ),

    IFF(
        TEMPERATURE_VALIDE,
        TEMP_LIQUIDE_C,
        NULL
    ),

    IFF(
        PRESSION_VALIDE,
        PRESSION_HYDRAULIQUE_BAR,
        NULL
    ),

    IFF(
        POSITION_VALIDE,
        LATITUDE,
        NULL
    ),

    IFF(
        POSITION_VALIDE,
        LONGITUDE,
        NULL
    ),

    IFF(
        CODES_DEFAUT_VALIDES,
        CODES_DEFAUT,
        NULL
    ),

    PAYLOAD,
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER,
    RAW_LOADED_AT,
    CURRENT_TIMESTAMP(),
    $RUN_ID

FROM TMP_TEL_CONTROLES

WHERE ARRAY_SIZE(ERREURS) = 0
  AND RANG_COPIE = 1;

COMMIT;
-- ============================================================
-- 9. CONTRÔLES DANS LA TRANSACTION
-- ============================================================
-- ECART doit être égal à zéro.
-- ============================================================

SELECT
    (
        SELECT COUNT(*)
        FROM TMP_TEL_CONTROLES
        WHERE ARRAY_SIZE(ERREURS) = 0
          AND RANG_COPIE = 1
    ) AS MESSAGES_ATTENDUS,

    (
        SELECT COUNT(*)
        FROM AGRIDOME_CORE.TELEMETRIE.MESSAGES
    ) AS MESSAGES_CORE,

    MESSAGES_ATTENDUS - MESSAGES_CORE AS ECART;


-- Doit retourner zéro ligne.

SELECT
    MSG_ID,
    COUNT(*) AS OCCURRENCES

FROM AGRIDOME_CORE.TELEMETRIE.MESSAGES

GROUP BY MSG_ID

HAVING COUNT(*) > 1;



-- ============================================================
-- 10. BILAN APRÈS VALIDATION
-- ============================================================

SELECT
    COUNT(*) AS NOMBRE_MESSAGES,

    COUNT(
        DISTINCT NUMERO_SERIE
    ) AS NOMBRE_MACHINES,

    MIN(HORODATAGE_UTC) AS PREMIER_MESSAGE_UTC,
    MAX(HORODATAGE_UTC) AS DERNIER_MESSAGE_UTC,

    COUNT_IF(
        TEMP_LIQUIDE_C IS NULL
    ) AS TEMPERATURES_INDISPONIBLES,

    COUNT_IF(
        LATITUDE IS NULL
    ) AS POSITIONS_INDISPONIBLES

FROM AGRIDOME_CORE.TELEMETRIE.MESSAGES;


SELECT
    DATE_TRUNC(
        'MONTH',
        HORODATAGE_UTC
    )::DATE AS MOIS_UTC,

    COUNT(*) AS NOMBRE_MESSAGES,
    COUNT(DISTINCT NUMERO_SERIE) AS NOMBRE_MACHINES

FROM AGRIDOME_CORE.TELEMETRIE.MESSAGES

GROUP BY 1

ORDER BY 1;


-- ============================================================
-- 11. DIAGNOSTIC DES BAISSES DE COMPTEUR
-- ============================================================
-- Lecture seule : aucune correction et aucune écriture AUDIT.
--
-- On agrège par machine et horodatage pour ne pas inventer
-- un ordre entre plusieurs messages au même instant.
--
-- Le diagnostic compare les relevés à des instants successifs.
-- Une baisse peut indiquer un reset, une saisie ou un autre
-- problème à investiguer.
-- ============================================================

WITH COMPTEURS_INSTANT AS (
    SELECT
        NUMERO_SERIE,
        HORODATAGE_UTC,
        MAX(HEURES_MOTEUR) AS HEURES_MOTEUR

    FROM AGRIDOME_CORE.TELEMETRIE.MESSAGES

    WHERE HEURES_MOTEUR IS NOT NULL

    GROUP BY
        NUMERO_SERIE,
        HORODATAGE_UTC
),

HISTORIQUE AS (
    SELECT
        NUMERO_SERIE,
        HORODATAGE_UTC,
        HEURES_MOTEUR,

        LAG(HEURES_MOTEUR) OVER (
            PARTITION BY NUMERO_SERIE
            ORDER BY HORODATAGE_UTC
        ) AS HEURES_PRECEDENTES

    FROM COMPTEURS_INSTANT
)

SELECT
    NUMERO_SERIE,
    HORODATAGE_UTC,
    HEURES_PRECEDENTES,
    HEURES_MOTEUR,

    HEURES_MOTEUR - HEURES_PRECEDENTES AS VARIATION_HEURES

FROM HISTORIQUE

WHERE HEURES_MOTEUR < HEURES_PRECEDENTES

ORDER BY NUMERO_SERIE, HORODATAGE_UTC;


-- ============================================================
-- 12. BILAN AUDIT
-- ============================================================

SELECT
    SEVERITY,
    RULE_CODE,
    COUNT(*) AS NOMBRE_ANOMALIES,

    COUNT(
        DISTINCT BUSINESS_KEY
    ) AS MSG_ID_CONCERNES

FROM AGRIDOME_CORE.AUDIT.DQ_ISSUES

WHERE RUN_ID = $RUN_ID
  AND SOURCE_TABLE = 'AGRIDOME_RAW.TELEMETRIE.MESSAGES'

GROUP BY SEVERITY, RULE_CODE

ORDER BY SEVERITY, RULE_CODE;


-- ============================================================
-- FIN DU FICHIER
-- ============================================================
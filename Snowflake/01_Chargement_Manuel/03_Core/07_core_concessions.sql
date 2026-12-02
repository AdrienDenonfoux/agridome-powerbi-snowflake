-- ============================================================
-- 07_core_concessions.sql
-- ============================================================
-- Projet : AgriDôme Data Platform
--
-- Source :
--   AGRIDOME_RAW.REFERENTIELS.CONCESSIONS
--
-- Cibles :
--   AGRIDOME_CORE.REFERENTIELS.CONCESSIONS
--   AGRIDOME_CORE.AUDIT.DQ_ISSUES
--
-- Stratégie de formation :
--   Reconstruction complète de la table CORE des concessions.
--   Historique des anomalies conservé par RUN_ID.
--
-- RAW n'est jamais modifié.
-- Exécuter dans une même session.
-- ============================================================


-- ============================================================
-- 0. CONTEXTE
-- ============================================================

USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;

USE DATABASE AGRIDOME_CORE;
USE SCHEMA REFERENTIELS;

SET RUN_ID = (SELECT UUID_STRING());

-- Vérifier que la variable est bien initialisée.
SELECT $RUN_ID AS RUN_ID;


-- ============================================================
-- 1. TABLE PERMANENTE DES CONCESSIONS
-- ============================================================

CREATE TABLE IF NOT EXISTS CONCESSIONS (
        CONCESSION_ID       VARCHAR,
        NOM                 VARCHAR,
        COMMUNE             VARCHAR,
        CODE_POSTAL         VARCHAR(5),
        DEPARTEMENT         VARCHAR(3),
        LATITUDE            NUMBER(9, 6),
        LONGITUDE           NUMBER(9, 6),
        DATE_OUVERTURE      DATE,
        SIEGE               BOOLEAN,

        SOURCE_FILENAME     VARCHAR,
        SOURCE_ROW_NUMBER   NUMBER,
        RAW_LOADED_AT       TIMESTAMP_LTZ,
        TRANSFORMED_AT      TIMESTAMP_LTZ,
        RUN_ID              VARCHAR
    )
    COMMENT = 'Référentiel nettoyé des concessions AgriDôme';


-- ============================================================
-- 2. TABLE COMMUNE DES ANOMALIES
-- ============================================================

CREATE TABLE IF NOT EXISTS AUDIT.DQ_ISSUES (
        RUN_ID              VARCHAR,
        DETECTED_AT         TIMESTAMP_LTZ,
        SOURCE_TABLE        VARCHAR,
        BUSINESS_KEY        VARCHAR,
        SEVERITY            VARCHAR,
        RULE_CODE           VARCHAR,
        SOURCE_FILENAME     VARCHAR,
        SOURCE_ROW_NUMBER   NUMBER,
        RAW_RECORD          VARIANT
    )
    COMMENT = 'Historique des anomalies de qualité par exécution';


-- ============================================================
-- 3. PRÉPARATION DES DONNÉES
-- ============================================================
-- CODE_POSTAL reste en texte.
-- On n'ajoute pas automatiquement de zéro : une valeur
-- incorrecte doit d'abord être identifiée et analysée.
--
-- SIEGE :
--   OUI -> TRUE
--   NON -> FALSE
--   autre valeur -> NULL, puis anomalie
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_CONCESSIONS_TYPEES AS

SELECT
    NULLIF(
        UPPER(TRIM(r.CONCESSION_ID)),
        ''
    ) AS CONCESSION_ID,

    NULLIF(TRIM(r.NOM), '') AS NOM,

    NULLIF(TRIM(r.COMMUNE), '') AS COMMUNE,

    NULLIF(TRIM(r.CODE_POSTAL), '') AS CODE_POSTAL,

    NULLIF(TRIM(r.DEPARTEMENT), '') AS DEPARTEMENT,

    TRY_TO_DECIMAL(
        TRIM(r.LATITUDE),
        9,
        6
    ) AS LATITUDE,

    TRY_TO_DECIMAL(
        TRIM(r.LONGITUDE),
        9,
        6
    ) AS LONGITUDE,

    TRY_TO_DATE(
        TRIM(r.DATE_OUVERTURE),
        'YYYY-MM-DD'
    ) AS DATE_OUVERTURE,

    CASE UPPER(TRIM(r.SIEGE))
        WHEN 'OUI' THEN TRUE
        WHEN 'NON' THEN FALSE
        ELSE NULL
    END AS SIEGE,

    r.SOURCE_FILENAME,
    r.SOURCE_ROW_NUMBER,
    r.LOADED_AT AS RAW_LOADED_AT,

    OBJECT_CONSTRUCT_KEEP_NULL(
        'concession_id', r.CONCESSION_ID,
        'nom', r.NOM,
        'commune', r.COMMUNE,
        'code_postal', r.CODE_POSTAL,
        'departement', r.DEPARTEMENT,
        'latitude', r.LATITUDE,
        'longitude', r.LONGITUDE,
        'date_ouverture', r.DATE_OUVERTURE,
        'siege', r.SIEGE
    ) AS RAW_RECORD

FROM AGRIDOME_RAW.REFERENTIELS.CONCESSIONS r;


-- ============================================================
-- 4. CONTRÔLES QUALITÉ
-- ============================================================
-- Les contrôles portent sur :
--   - Identifiant présent et unique.
--   - Nom et commune présents.
--   - Code postal composé de cinq chiffres.
--   - Département présent et de longueur admissible.
--   - Coordonnées dans leurs bornes géographiques.
--   - Date valide et non future.
--   - Indicateur siège reconnu.
--
-- Politique prudente :
--   toutes les occurrences d'un identifiant répété sont rejetées.
--
-- Le format du code postal ne garantit pas sa cohérence
-- avec la commune : cela demanderait un référentiel géographique.
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_CONCESSIONS_CONTROLES AS

WITH BASE AS (
    SELECT
        t.*,

        COUNT(*) OVER (
            PARTITION BY CONCESSION_ID
        ) AS OCCURRENCES_ID

    FROM TMP_CONCESSIONS_TYPEES t
)

SELECT
    *,

    ARRAY_CONSTRUCT_COMPACT(
        IFF(
            CONCESSION_ID IS NULL,
            'CONCESSION_ID_ABSENT',
            NULL
        ),

        IFF(
            CONCESSION_ID IS NOT NULL
            AND OCCURRENCES_ID > 1,
            'CONCESSION_ID_REPETE',
            NULL
        ),

        IFF(
            NOM IS NULL,
            'NOM_ABSENT',
            NULL
        ),

        IFF(
            COMMUNE IS NULL,
            'COMMUNE_ABSENTE',
            NULL
        ),

        IFF(
            CODE_POSTAL IS NULL
            OR NOT REGEXP_LIKE(CODE_POSTAL, '^[0-9]{5}$'),
            'CODE_POSTAL_INVALIDE',
            NULL
        ),

        IFF(
            DEPARTEMENT IS NULL
            OR LENGTH(DEPARTEMENT) NOT IN (2, 3),
            'DEPARTEMENT_ABSENT_OU_INVALIDE',
            NULL
        ),

        IFF(
            LATITUDE IS NULL
            OR LATITUDE NOT BETWEEN -90 AND 90,
            'LATITUDE_ABSENTE_OU_INVALIDE',
            NULL
        ),

        IFF(
            LONGITUDE IS NULL
            OR LONGITUDE NOT BETWEEN -180 AND 180,
            'LONGITUDE_ABSENTE_OU_INVALIDE',
            NULL
        ),

        IFF(
            DATE_OUVERTURE IS NULL,
            'DATE_OUVERTURE_ABSENTE_OU_INVALIDE',
            NULL
        ),

        IFF(
            DATE_OUVERTURE > CURRENT_DATE(),
            'DATE_OUVERTURE_FUTURE',
            NULL
        ),

        IFF(
            SIEGE IS NULL,
            'SIEGE_ABSENT_OU_INVALIDE',
            NULL
        )
    ) AS ERREURS

FROM BASE;


-- ============================================================
-- 5. BILAN AVANT PUBLICATION
-- ============================================================

SELECT
    COUNT(*) AS LIGNES_RAW,

    COUNT_IF(
        ARRAY_SIZE(ERREURS) = 0
    ) AS LIGNES_ADMISSIBLES,

    COUNT_IF(
        ARRAY_SIZE(ERREURS) > 0
    ) AS LIGNES_REJETEES

FROM TMP_CONCESSIONS_CONTROLES;


-- Afficher les données préparées et leurs éventuelles erreurs.

SELECT
    CONCESSION_ID,
    NOM,
    COMMUNE,
    CODE_POSTAL,
    DEPARTEMENT,
    LATITUDE,
    LONGITUDE,
    DATE_OUVERTURE,
    SIEGE,
    ERREURS

FROM TMP_CONCESSIONS_CONTROLES

ORDER BY CONCESSION_ID;


-- ============================================================
-- POINT D'ARRÊT AVANT ÉCRITURE
-- ============================================================
-- Pour les données sources fournies, chargées une seule fois :
--   4 lignes RAW
--   4 lignes admissibles
--   0 ligne rejetée
--
-- Ne pas continuer si RAW est vide ou si le bilan est inattendu.
-- Le DELETE suivant reconstruit entièrement la table cible.
-- ============================================================


-- ============================================================
-- 6. PUBLICATION TRANSACTIONNELLE
-- ============================================================
-- Exécuter jusqu'au COMMIT uniquement si tout réussit.
--
-- Si une instruction échoue :
--   ROLLBACK;
--
-- Ne pas exécuter COMMIT après une erreur.
-- ============================================================

BEGIN TRANSACTION;


-- Enregistrer chaque anomalie détectée.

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
    'AGRIDOME_RAW.REFERENTIELS.CONCESSIONS',
    c.CONCESSION_ID,
    'ERROR',
    e.VALUE::VARCHAR,
    c.SOURCE_FILENAME,
    c.SOURCE_ROW_NUMBER,
    c.RAW_RECORD

FROM TMP_CONCESSIONS_CONTROLES c,
LATERAL FLATTEN(
    INPUT => c.ERREURS
) e;


-- Reconstruire le référentiel CORE.

DELETE FROM AGRIDOME_CORE.REFERENTIELS.CONCESSIONS;


INSERT INTO AGRIDOME_CORE.REFERENTIELS.CONCESSIONS (
    CONCESSION_ID,
    NOM,
    COMMUNE,
    CODE_POSTAL,
    DEPARTEMENT,
    LATITUDE,
    LONGITUDE,
    DATE_OUVERTURE,
    SIEGE,
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER,
    RAW_LOADED_AT,
    TRANSFORMED_AT,
    RUN_ID
)

SELECT
    CONCESSION_ID,
    NOM,
    COMMUNE,
    CODE_POSTAL,
    DEPARTEMENT,
    LATITUDE,
    LONGITUDE,
    DATE_OUVERTURE,
    SIEGE,
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER,
    RAW_LOADED_AT,
    CURRENT_TIMESTAMP(),
    $RUN_ID

FROM TMP_CONCESSIONS_CONTROLES

WHERE ARRAY_SIZE(ERREURS) = 0;


COMMIT;


-- ============================================================
-- 7. CONTRÔLER LE CONTENU CORE
-- ============================================================

SELECT *
FROM AGRIDOME_CORE.REFERENTIELS.CONCESSIONS
ORDER BY CONCESSION_ID;


-- Bilan du référentiel publié.

SELECT
    COUNT(*) AS NOMBRE_CONCESSIONS,

    COUNT(
        DISTINCT CONCESSION_ID
    ) AS IDENTIFIANTS_DISTINCTS,

    COUNT_IF(SIEGE = TRUE) AS NOMBRE_SIEGES

FROM AGRIDOME_CORE.REFERENTIELS.CONCESSIONS;


-- ============================================================
-- 8. CONTRÔLER LE CODE POSTAL DE VICHY
-- ============================================================

SELECT
    CONCESSION_ID,
    COMMUNE,
    CODE_POSTAL,
    LENGTH(CODE_POSTAL) AS LONGUEUR_CODE_POSTAL

FROM AGRIDOME_CORE.REFERENTIELS.CONCESSIONS

WHERE CONCESSION_ID = 'C03';


-- ============================================================
-- 9. CONSULTER LES ANOMALIES DE CETTE EXÉCUTION
-- ============================================================

SELECT
    BUSINESS_KEY,
    RULE_CODE,
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER,
    RAW_RECORD

FROM AGRIDOME_CORE.AUDIT.DQ_ISSUES

WHERE RUN_ID = $RUN_ID
  AND SOURCE_TABLE = 'AGRIDOME_RAW.REFERENTIELS.CONCESSIONS'

ORDER BY
    BUSINESS_KEY,
    RULE_CODE;
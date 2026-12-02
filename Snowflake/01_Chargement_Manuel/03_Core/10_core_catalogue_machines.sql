-- ============================================================
-- 10_core_catalogue_machines.sql
-- ============================================================
-- Source :
--   AGRIDOME_RAW.CATALOGUE.CATALOGUE_MACHINES
--
-- Cibles :
--   AGRIDOME_CORE.CATALOGUE.MODELES_MACHINES
--   AGRIDOME_CORE.AUDIT.DQ_ISSUES
--
-- RAW reste inchangé.
-- Exécuter dans une même session.
-- ============================================================


-- ============================================================
-- 0. CONTEXTE
-- ============================================================

USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;

USE DATABASE AGRIDOME_CORE;
USE SCHEMA CATALOGUE;

SET RUN_ID = (SELECT UUID_STRING());


-- ============================================================
-- 1. TABLE PERMANENTE DES MODÈLES
-- ============================================================

CREATE TABLE IF NOT EXISTS
    AGRIDOME_CORE.CATALOGUE.MODELES_MACHINES (
        MODELE_ID           VARCHAR,
        MARQUE              VARCHAR,
        MODELE              VARCHAR,
        GAMME               VARCHAR,
        CATEGORIE           VARCHAR,
        SOUS_CATEGORIE      VARCHAR,
        DISTRIBUTION        VARCHAR,
        PRIX_CATALOGUE_HT   NUMBER(18, 2),
        CONNECTE            BOOLEAN,
        PUISSANCE_CH        NUMBER(10, 2),
        TRANSMISSION        VARCHAR,
        POIDS_KG            NUMBER(12, 2),
        NORME_MOTEUR        VARCHAR,
        DATE_MAJ            DATE,

        SPECS_BRUTES        VARIANT,
        OPTIONS_BRUTES      VARIANT,

        SOURCE_FILENAME     VARCHAR,
        SOURCE_ROW_NUMBER   NUMBER,
        RAW_LOADED_AT       TIMESTAMP_LTZ,
        TRANSFORMED_AT      TIMESTAMP_LTZ,
        RUN_ID              VARCHAR
    );


-- ============================================================
-- 2. EXTRACTION ET CONVERSIONS
-- ============================================================
-- Exemple prix :
--   "168 000 €" -> 168000.00
--
-- Exemple puissance :
--   "237ch" -> 237.00
--
-- Les champs non convertibles deviennent NULL.
-- Les propriétés brutes restent disponibles pour diagnostic.
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_MODELES_TYPES AS

SELECT
    NULLIF(
        UPPER(TRIM(r.PAYLOAD:modele_id::VARCHAR)),
        ''
    ) AS MODELE_ID,

    NULLIF(TRIM(r.PAYLOAD:marque::VARCHAR), '') AS MARQUE,
    NULLIF(TRIM(r.PAYLOAD:modele::VARCHAR), '') AS MODELE,
    NULLIF(TRIM(r.PAYLOAD:gamme::VARCHAR), '') AS GAMME,
    NULLIF(TRIM(r.PAYLOAD:categorie::VARCHAR), '') AS CATEGORIE,

    NULLIF(
        TRIM(r.PAYLOAD:sous_categorie::VARCHAR),
        ''
    ) AS SOUS_CATEGORIE,

    NULLIF(
        UPPER(TRIM(r.PAYLOAD:distribution::VARCHAR)),
        ''
    ) AS DISTRIBUTION,

    TRY_TO_DECIMAL(
        REGEXP_REPLACE(
            r.PAYLOAD:prix_catalogue_ht::VARCHAR,
            '[[:space:]€]',
            ''
        ),
        18,
        2
    ) AS PRIX_CATALOGUE_HT,

    TRY_TO_BOOLEAN(
        r.PAYLOAD:connecte::VARCHAR
    ) AS CONNECTE,

    TRY_TO_DECIMAL(
        REGEXP_REPLACE(
            LOWER(TRIM(r.PAYLOAD:specs:puissance_ch::VARCHAR)),
            '[[:space:]]*ch$',
            ''
        ),
        10,
        2
    ) AS PUISSANCE_CH,

    NULLIF(
        TRIM(r.PAYLOAD:specs:transmission::VARCHAR),
        ''
    ) AS TRANSMISSION,

    TRY_TO_DECIMAL(
        r.PAYLOAD:specs:poids_kg::VARCHAR,
        12,
        2
    ) AS POIDS_KG,

    NULLIF(
        TRIM(r.PAYLOAD:specs:norme_moteur::VARCHAR),
        ''
    ) AS NORME_MOTEUR,

    TRY_TO_DATE(
        r.PAYLOAD:date_maj::VARCHAR,
        'YYYY-MM-DD'
    ) AS DATE_MAJ,

    r.PAYLOAD:specs AS SPECS_BRUTES,
    r.PAYLOAD:options AS OPTIONS_BRUTES,

    r.SOURCE_FILENAME,
    r.SOURCE_ROW_NUMBER,
    r.LOADED_AT AS RAW_LOADED_AT,

    r.PAYLOAD AS RAW_RECORD

FROM AGRIDOME_RAW.CATALOGUE.CATALOGUE_MACHINES r;


-- ============================================================
-- 3. CONTRÔLER LES DATES AVANT DÉDOUBLONNAGE
-- ============================================================
-- Doit retourner zéro ligne avant de continuer.
--
-- Une date inconnue empêche de classer correctement les versions.
-- Ne pas l'écarter silencieusement au profit d'une ancienne fiche.
-- ============================================================

SELECT
    MODELE_ID,
    RAW_RECORD:date_maj AS DATE_MAJ_BRUTE,
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER

FROM TMP_MODELES_TYPES

WHERE DATE_MAJ IS NULL;


-- ============================================================
-- 4. SÉLECTIONNER LA VERSION RÉCENTE
-- ============================================================
-- Les métadonnées départagent techniquement les dates égales.
-- Le contrôle suivant permet de vérifier ces égalités.
-- ============================================================

SELECT
    MODELE_ID,
    DATE_MAJ,
    COUNT(*) AS NOMBRE_OCCURRENCES

FROM TMP_MODELES_TYPES

GROUP BY
    MODELE_ID,
    DATE_MAJ

HAVING COUNT(*) > 1

ORDER BY MODELE_ID, DATE_MAJ;


-- Si la requête précédente retourne des lignes :
-- vérifier les fiches avant de continuer.
-- Des versions différentes à la même date doivent être résolues.

CREATE OR REPLACE TEMPORARY TABLE TMP_MODELES_RECENTS AS

SELECT *
FROM TMP_MODELES_TYPES

QUALIFY ROW_NUMBER() OVER (
    PARTITION BY MODELE_ID
    ORDER BY
        DATE_MAJ DESC NULLS LAST,
        SOURCE_FILENAME,
        SOURCE_ROW_NUMBER,
        RAW_LOADED_AT
) = 1;


-- ============================================================
-- 5. CONTRÔLES DES MODÈLES RETENUS
-- ============================================================
-- La marque manquante ne fait pas disparaître le modèle.
-- Les propriétés techniques absentes ne sont pas rejetées :
-- certains modèles sont des outils non motorisés.
--
-- OPTIONS_BRUTES reste explicitement non nettoyée.
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_MODELES_CONTROLES AS

SELECT
    m.*,

    ARRAY_CONSTRUCT_COMPACT(
        IFF(
            MODELE_ID IS NULL,
            'MODELE_ID_ABSENT',
            NULL
        ),

        IFF(
            MODELE IS NULL,
            'LIBELLE_MODELE_ABSENT',
            NULL
        ),

        IFF(
            DATE_MAJ IS NULL,
            'DATE_MAJ_ABSENTE_OU_INVALIDE',
            NULL
        ),

        IFF(
            DISTRIBUTION IS NULL
            OR DISTRIBUTION NOT IN (
                'CONTRAT',
                'OCCASION_UNIQUEMENT'
            ),
            'DISTRIBUTION_INVALIDE',
            NULL
        ),

        IFF(
            PRIX_CATALOGUE_HT IS NULL
            OR PRIX_CATALOGUE_HT <= 0,
            'PRIX_CATALOGUE_ABSENT_OU_INVALIDE',
            NULL
        )
    ) AS ERREURS,

    ARRAY_CONSTRUCT_COMPACT(
        IFF(
            MARQUE IS NULL,
            'MARQUE_ABSENTE',
            NULL
        ),

        IFF(
            CONNECTE IS NULL,
            'CONNECTE_ABSENT_OU_INVALIDE',
            NULL
        ),

        IFF(
            RAW_RECORD:specs:puissance_ch IS NOT NULL
            AND (
                PUISSANCE_CH IS NULL
                OR PUISSANCE_CH <= 0
            ),
            'PUISSANCE_INVALIDE',
            NULL
        ),

        IFF(
            RAW_RECORD:specs:poids_kg IS NOT NULL
            AND (
                POIDS_KG IS NULL
                OR POIDS_KG <= 0
            ),
            'POIDS_INVALIDE',
            NULL
        ),

        IFF(
            NOT COALESCE(IS_ARRAY(OPTIONS_BRUTES), FALSE),
            'OPTIONS_ABSENTES_OU_NON_TABLEAU',
            NULL
        )
    ) AS AVERTISSEMENTS

FROM TMP_MODELES_RECENTS m;


-- ============================================================
-- 6. BILAN AVANT PUBLICATION
-- ============================================================

SELECT
    COUNT(*) AS MODELES_RETENUS,

    COUNT_IF(
        ARRAY_SIZE(ERREURS) = 0
    ) AS MODELES_ADMISSIBLES,

    COUNT_IF(
        ARRAY_SIZE(ERREURS) > 0
    ) AS MODELES_REJETES,

    COUNT_IF(
        ARRAY_SIZE(AVERTISSEMENTS) > 0
    ) AS MODELES_AVEC_AVERTISSEMENT

FROM TMP_MODELES_CONTROLES;


SELECT
    MODELE_ID,
    MARQUE,
    MODELE,
    DATE_MAJ,
    ERREURS,
    AVERTISSEMENTS

FROM TMP_MODELES_CONTROLES

WHERE ARRAY_SIZE(ERREURS) > 0
   OR ARRAY_SIZE(AVERTISSEMENTS) > 0

ORDER BY MODELE_ID;


-- ============================================================
-- POINT D'ARRÊT MANUEL
-- ============================================================
-- Continuer uniquement si :
--   - RAW n'est pas vide ;
--   - les dates ont été vérifiées en section 3 ;
--   - les égalités de version ont été vérifiées en section 4 ;
--   - le bilan de qualité est compris.
--
-- Les anomalies ci-dessous concernent les versions retenues.
-- Les anciennes versions restent dans RAW.
-- ============================================================


-- ============================================================
-- 7. PUBLICATION CORE ET AUDIT
-- ============================================================
-- En cas d'erreur : ROLLBACK;
-- Ne pas poursuivre jusqu'au COMMIT après une erreur.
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
    'AGRIDOME_RAW.CATALOGUE.CATALOGUE_MACHINES',
    m.MODELE_ID,
    'ERROR',
    e.VALUE::VARCHAR,
    m.SOURCE_FILENAME,
    m.SOURCE_ROW_NUMBER,
    m.RAW_RECORD

FROM TMP_MODELES_CONTROLES m,
LATERAL FLATTEN(INPUT => m.ERREURS) e;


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
    'AGRIDOME_RAW.CATALOGUE.CATALOGUE_MACHINES',
    m.MODELE_ID,
    'WARNING',
    a.VALUE::VARCHAR,
    m.SOURCE_FILENAME,
    m.SOURCE_ROW_NUMBER,
    m.RAW_RECORD

FROM TMP_MODELES_CONTROLES m,
LATERAL FLATTEN(INPUT => m.AVERTISSEMENTS) a;


DELETE FROM AGRIDOME_CORE.CATALOGUE.MODELES_MACHINES;


INSERT INTO AGRIDOME_CORE.CATALOGUE.MODELES_MACHINES (
    MODELE_ID,
    MARQUE,
    MODELE,
    GAMME,
    CATEGORIE,
    SOUS_CATEGORIE,
    DISTRIBUTION,
    PRIX_CATALOGUE_HT,
    CONNECTE,
    PUISSANCE_CH,
    TRANSMISSION,
    POIDS_KG,
    NORME_MOTEUR,
    DATE_MAJ,
    SPECS_BRUTES,
    OPTIONS_BRUTES,
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER,
    RAW_LOADED_AT,
    TRANSFORMED_AT,
    RUN_ID
)
SELECT
    MODELE_ID,
    MARQUE,
    MODELE,
    GAMME,
    CATEGORIE,
    SOUS_CATEGORIE,
    DISTRIBUTION,
    PRIX_CATALOGUE_HT,
    CONNECTE,

    IFF(
        PUISSANCE_CH > 0,
        PUISSANCE_CH,
        NULL
    ),

    TRANSMISSION,

    IFF(
        POIDS_KG > 0,
        POIDS_KG,
        NULL
    ),

    NORME_MOTEUR,
    DATE_MAJ,
    SPECS_BRUTES,
    OPTIONS_BRUTES,
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER,
    RAW_LOADED_AT,
    CURRENT_TIMESTAMP(),
    $RUN_ID

FROM TMP_MODELES_CONTROLES

WHERE ARRAY_SIZE(ERREURS) = 0;


COMMIT;


-- ============================================================
-- 8. CONTRÔLER LE RÉSULTAT
-- ============================================================

SELECT
    COUNT(*) AS NOMBRE_MODELES,
    COUNT(DISTINCT MODELE_ID) AS IDENTIFIANTS_DISTINCTS,
    COUNT_IF(MARQUE IS NULL) AS MODELES_SANS_MARQUE

FROM AGRIDOME_CORE.CATALOGUE.MODELES_MACHINES;


SELECT
    MODELE_ID,
    MARQUE,
    MODELE,
    PRIX_CATALOGUE_HT,
    PUISSANCE_CH,
    DISTRIBUTION,
    DATE_MAJ

FROM AGRIDOME_CORE.CATALOGUE.MODELES_MACHINES

ORDER BY MODELE_ID;


-- Doit retourner zéro ligne.

SELECT
    MODELE_ID,
    COUNT(*) AS NOMBRE_OCCURRENCES

FROM AGRIDOME_CORE.CATALOGUE.MODELES_MACHINES

GROUP BY MODELE_ID

HAVING COUNT(*) > 1;


-- ============================================================
-- 9. BILAN AUDIT
-- ============================================================

SELECT
    SEVERITY,
    RULE_CODE,
    COUNT(*) AS NOMBRE_ANOMALIES

FROM AGRIDOME_CORE.AUDIT.DQ_ISSUES

WHERE RUN_ID = $RUN_ID
  AND SOURCE_TABLE =
      'AGRIDOME_RAW.CATALOGUE.CATALOGUE_MACHINES'

GROUP BY
    SEVERITY,
    RULE_CODE

ORDER BY
    SEVERITY,
    RULE_CODE;


-- ============================================================
-- FIN DU FICHIER
-- ============================================================
-- ============================================================
-- 11_core_catalogue_pieces.sql
-- ============================================================
-- Source :
--   AGRIDOME_RAW.CATALOGUE.CATALOGUE_PIECES
--
-- Référentiel utilisé :
--   AGRIDOME_CORE.CATALOGUE.MODELES_MACHINES
--
-- Cibles :
--   AGRIDOME_CORE.CATALOGUE.PIECES
--   AGRIDOME_CORE.CATALOGUE.PIECES_MODELES
--   AGRIDOME_CORE.AUDIT.DQ_ISSUES
--
-- RAW reste inchangé.
-- Exécuter les sections dans une même session.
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
-- 1. TABLES PERMANENTES
-- ============================================================

CREATE TABLE IF NOT EXISTS AGRIDOME_CORE.CATALOGUE.PIECES (
    PIECE_REF           VARCHAR,
    LIBELLE             VARCHAR,
    CATEGORIE           VARCHAR,
    MARQUE_COMPATIBLE   VARCHAR,
    PRIX_ACHAT_HT       NUMBER(18, 2),
    PRIX_VENTE_HT       NUMBER(18, 2),
    FOURNISSEUR         VARCHAR,
    STOCK_MINI          NUMBER(12, 0),
    POIDS_KG            NUMBER(12, 3),
    DATE_MAJ            DATE,

    SOURCE_FILENAME     VARCHAR,
    SOURCE_ROW_NUMBER   NUMBER,
    RAW_LOADED_AT       TIMESTAMP_LTZ,
    TRANSFORMED_AT      TIMESTAMP_LTZ,
    RUN_ID              VARCHAR
);


CREATE TABLE IF NOT EXISTS
    AGRIDOME_CORE.CATALOGUE.PIECES_MODELES (
        PIECE_REF       VARCHAR,
        MODELE_ID       VARCHAR,
        TRANSFORMED_AT  TIMESTAMP_LTZ,
        RUN_ID          VARCHAR
    );


-- ============================================================
-- 2. EXTRACTION ET TYPAGE
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_PIECES_TYPEES AS

SELECT
    NULLIF(
        UPPER(TRIM(r.PAYLOAD:piece_ref::VARCHAR)),
        ''
    ) AS PIECE_REF,

    NULLIF(TRIM(r.PAYLOAD:libelle::VARCHAR), '') AS LIBELLE,

    NULLIF(
        TRIM(r.PAYLOAD:categorie::VARCHAR),
        ''
    ) AS CATEGORIE_BRUTE,

    NULLIF(
        TRIM(r.PAYLOAD:marque_compatible::VARCHAR),
        ''
    ) AS MARQUE_COMPATIBLE,

    TRY_TO_DECIMAL(
        r.PAYLOAD:prix_achat_ht::VARCHAR,
        18,
        2
    ) AS PRIX_ACHAT_HT,

    TRY_TO_DECIMAL(
        r.PAYLOAD:prix_vente_ht::VARCHAR,
        18,
        2
    ) AS PRIX_VENTE_HT,

    NULLIF(
        TRIM(r.PAYLOAD:fournisseur::VARCHAR),
        ''
    ) AS FOURNISSEUR,

    TRY_TO_DECIMAL(
        r.PAYLOAD:stock_mini::VARCHAR,
        12,
        3
    ) AS STOCK_MINI,

    TRY_TO_DECIMAL(
        r.PAYLOAD:poids_kg::VARCHAR,
        12,
        3
    ) AS POIDS_KG,

    TRY_TO_DATE(
        r.PAYLOAD:date_maj::VARCHAR,
        'YYYY-MM-DD'
    ) AS DATE_MAJ,

    r.PAYLOAD:modeles_compatibles AS MODELES_COMPATIBLES,

    r.SOURCE_FILENAME,
    r.SOURCE_ROW_NUMBER,
    r.LOADED_AT AS RAW_LOADED_AT,
    r.PAYLOAD AS RAW_RECORD

FROM AGRIDOME_RAW.CATALOGUE.CATALOGUE_PIECES r;


-- ============================================================
-- 3. CONTRÔLES AVANT SÉLECTION DES VERSIONS
-- ============================================================
-- Les deux requêtes doivent retourner zéro ligne.
--
-- Si une date est invalide ou si plusieurs fiches partagent
-- la même référence et la même date : examiner avant de continuer.
-- ============================================================

SELECT
    PIECE_REF,
    RAW_RECORD:date_maj AS DATE_MAJ_BRUTE,
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER

FROM TMP_PIECES_TYPEES

WHERE DATE_MAJ IS NULL;


SELECT
    PIECE_REF,
    DATE_MAJ,
    COUNT(*) AS NOMBRE_OCCURRENCES

FROM TMP_PIECES_TYPEES

GROUP BY PIECE_REF, DATE_MAJ

HAVING COUNT(*) > 1

ORDER BY PIECE_REF, DATE_MAJ;


-- ============================================================
-- 4. SÉLECTION DU TARIF RÉCENT
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_PIECES_RECENTES AS

SELECT *
FROM TMP_PIECES_TYPEES

QUALIFY ROW_NUMBER() OVER (
    PARTITION BY PIECE_REF
    ORDER BY
        DATE_MAJ DESC NULLS LAST,
        SOURCE_FILENAME,
        SOURCE_ROW_NUMBER,
        RAW_LOADED_AT
) = 1;


-- ============================================================
-- 5. NORMALISATION DES CATÉGORIES ET CONTRÔLES
-- ============================================================
-- Une catégorie non couverte est conservée après TRIM.
-- Ce CASE n'est pas encore un référentiel exhaustif de catégories.
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_PIECES_CONTROLES AS

SELECT
    p.*,

    CASE UPPER(CATEGORIE_BRUTE)
        WHEN 'FILTRES' THEN 'Filtration'
        WHEN 'FILTRATION' THEN 'Filtration'
        WHEN 'MOTEUR' THEN 'Moteur'
        WHEN 'HYDRAU.' THEN 'Hydraulique'
        WHEN 'HYDRAULIQUE' THEN 'Hydraulique'
        WHEN 'ÉLECTRICITÉ' THEN 'Électricité'
        WHEN 'PNEUMATIQUES' THEN 'Pneumatiques'
        WHEN 'USURE COUPE' THEN 'Usure coupe'
        WHEN 'RÉCOLTE' THEN 'Récolte'
        WHEN 'TRAVAIL DU SOL' THEN 'Travail du sol'
        WHEN 'SEMIS-ÉPANDAGE' THEN 'Semis-épandage'
        ELSE CATEGORIE_BRUTE
    END AS CATEGORIE,

    ARRAY_CONSTRUCT_COMPACT(
        IFF(
            PIECE_REF IS NULL,
            'PIECE_REF_ABSENTE',
            NULL
        ),

        IFF(
            LIBELLE IS NULL,
            'LIBELLE_ABSENT',
            NULL
        ),

        IFF(
            DATE_MAJ IS NULL,
            'DATE_MAJ_ABSENTE_OU_INVALIDE',
            NULL
        )
    ) AS ERREURS,

    ARRAY_CONSTRUCT_COMPACT(
        IFF(
            CATEGORIE_BRUTE IS NULL,
            'CATEGORIE_ABSENTE',
            NULL
        ),

        IFF(
            PRIX_ACHAT_HT IS NULL OR PRIX_ACHAT_HT <= 0,
            'PRIX_ACHAT_ABSENT_OU_INVALIDE',
            NULL
        ),

        IFF(
            PRIX_VENTE_HT IS NULL OR PRIX_VENTE_HT <= 0,
            'PRIX_VENTE_ABSENT_OU_INVALIDE',
            NULL
        ),

        IFF(
            PRIX_VENTE_HT < PRIX_ACHAT_HT,
            'MARGE_CATALOGUE_NEGATIVE',
            NULL
        ),

        IFF(
            POIDS_KG IS NULL OR POIDS_KG <= 0,
            'POIDS_ABSENT_OU_INVALIDE',
            NULL
        ),

        IFF(
            STOCK_MINI IS NULL
            OR STOCK_MINI < 0
            OR STOCK_MINI <> TRUNC(STOCK_MINI),
            'STOCK_MINI_ABSENT_OU_INVALIDE',
            NULL
        ),

        IFF(
            NOT COALESCE(IS_ARRAY(MODELES_COMPATIBLES), FALSE),
            'COMPATIBILITES_ABSENTES_OU_NON_TABLEAU',
            NULL
        )
    ) AS AVERTISSEMENTS

FROM TMP_PIECES_RECENTES p;


-- ============================================================
-- 6. DÉPLIER LES COMPATIBILITÉS DES PIÈCES ADMISSIBLES
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_COMPATIBILITES AS

SELECT
    p.PIECE_REF,

    NULLIF(
        UPPER(TRIM(m.VALUE::VARCHAR)),
        ''
    ) AS MODELE_ID,

    p.SOURCE_FILENAME,
    p.SOURCE_ROW_NUMBER,
    p.RAW_RECORD

FROM TMP_PIECES_CONTROLES p,

LATERAL FLATTEN(
    INPUT => CASE
        WHEN IS_ARRAY(p.MODELES_COMPATIBLES)
            THEN p.MODELES_COMPATIBLES
        ELSE PARSE_JSON('[]')
    END
) m

WHERE ARRAY_SIZE(p.ERREURS) = 0;


-- ============================================================
-- 7. IDENTIFIER LES ASSOCIATIONS INCONNUES
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_COMPATIBILITES_INCONNUES AS

SELECT c.*

FROM TMP_COMPATIBILITES c

WHERE NOT EXISTS (
    SELECT 1

    FROM AGRIDOME_CORE.CATALOGUE.MODELES_MACHINES m

    WHERE m.MODELE_ID = c.MODELE_ID
);


-- ============================================================
-- 8. BILAN AVANT ÉCRITURE
-- ============================================================

SELECT
    COUNT(*) AS REFERENCES_RETENUES,

    COUNT_IF(
        ARRAY_SIZE(ERREURS) = 0
    ) AS REFERENCES_ADMISSIBLES,

    COUNT_IF(
        ARRAY_SIZE(ERREURS) > 0
    ) AS REFERENCES_REJETEES,

    COUNT_IF(
        ARRAY_SIZE(AVERTISSEMENTS) > 0
    ) AS REFERENCES_AVEC_AVERTISSEMENT

FROM TMP_PIECES_CONTROLES;


SELECT
    PIECE_REF,
    MODELE_ID,
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER

FROM TMP_COMPATIBILITES_INCONNUES

ORDER BY PIECE_REF, MODELE_ID;


-- ============================================================
-- POINT D'ARRÊT MANUEL
-- ============================================================
-- Continuer uniquement si :
--   - RAW pièces n'est pas vide ;
--   - le référentiel machines CORE a été chargé avec succès ;
--   - la section 3 a été vérifiée ;
--   - les anomalies du bilan sont comprises.
--
-- Une référence inconnue dans CORE peut aussi résulter du rejet
-- de son modèle par le traitement précédent : examiner la cause.
-- ============================================================


-- ============================================================
-- 9. PUBLICATION TRANSACTIONNELLE
-- ============================================================
-- En cas d'erreur : ROLLBACK;
-- Ne pas exécuter COMMIT après une erreur.
-- ============================================================

BEGIN TRANSACTION;


-- Erreurs bloquant la publication de la pièce.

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
    'AGRIDOME_RAW.CATALOGUE.CATALOGUE_PIECES',
    p.PIECE_REF,
    'ERROR',
    e.VALUE::VARCHAR,
    p.SOURCE_FILENAME,
    p.SOURCE_ROW_NUMBER,
    p.RAW_RECORD

FROM TMP_PIECES_CONTROLES p,
LATERAL FLATTEN(INPUT => p.ERREURS) e;


-- Avertissements sur les attributs.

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
    'AGRIDOME_RAW.CATALOGUE.CATALOGUE_PIECES',
    p.PIECE_REF,
    'WARNING',
    a.VALUE::VARCHAR,
    p.SOURCE_FILENAME,
    p.SOURCE_ROW_NUMBER,
    p.RAW_RECORD

FROM TMP_PIECES_CONTROLES p,
LATERAL FLATTEN(INPUT => p.AVERTISSEMENTS) a;


-- Association rejetée, sans rejet de la pièce elle-même.
-- RAW_RECORD contient ici les deux clés et la fiche source.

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
    'AGRIDOME_RAW.CATALOGUE.CATALOGUE_PIECES',
    PIECE_REF,
    'ERROR',
    'COMPATIBILITE_MODELE_INCONNU',
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER,

    OBJECT_CONSTRUCT_KEEP_NULL(
        'piece_ref', PIECE_REF,
        'modele_id', MODELE_ID,
        'fiche_source', RAW_RECORD
    )

FROM TMP_COMPATIBILITES_INCONNUES;


-- Reconstruire les associations puis les pièces.

DELETE FROM AGRIDOME_CORE.CATALOGUE.PIECES_MODELES;

DELETE FROM AGRIDOME_CORE.CATALOGUE.PIECES;


INSERT INTO AGRIDOME_CORE.CATALOGUE.PIECES (
    PIECE_REF,
    LIBELLE,
    CATEGORIE,
    MARQUE_COMPATIBLE,
    PRIX_ACHAT_HT,
    PRIX_VENTE_HT,
    FOURNISSEUR,
    STOCK_MINI,
    POIDS_KG,
    DATE_MAJ,
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER,
    RAW_LOADED_AT,
    TRANSFORMED_AT,
    RUN_ID
)
SELECT
    PIECE_REF,
    LIBELLE,
    CATEGORIE,
    MARQUE_COMPATIBLE,

    IFF(PRIX_ACHAT_HT > 0, PRIX_ACHAT_HT, NULL),

    IFF(PRIX_VENTE_HT > 0, PRIX_VENTE_HT, NULL),

    FOURNISSEUR,

    IFF(
        STOCK_MINI >= 0
        AND STOCK_MINI = TRUNC(STOCK_MINI),
        STOCK_MINI,
        NULL
    ),

    IFF(POIDS_KG > 0, POIDS_KG, NULL),

    DATE_MAJ,
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER,
    RAW_LOADED_AT,
    CURRENT_TIMESTAMP(),
    $RUN_ID

FROM TMP_PIECES_CONTROLES

WHERE ARRAY_SIZE(ERREURS) = 0;


-- DISTINCT évite les associations répétées.
-- La jointure limite les associations aux modèles connus.

INSERT INTO AGRIDOME_CORE.CATALOGUE.PIECES_MODELES (
    PIECE_REF,
    MODELE_ID,
    TRANSFORMED_AT,
    RUN_ID
)
SELECT DISTINCT
    c.PIECE_REF,
    c.MODELE_ID,
    CURRENT_TIMESTAMP(),
    $RUN_ID

FROM TMP_COMPATIBILITES c

INNER JOIN AGRIDOME_CORE.CATALOGUE.MODELES_MACHINES m
    ON c.MODELE_ID = m.MODELE_ID

INNER JOIN AGRIDOME_CORE.CATALOGUE.PIECES p
    ON c.PIECE_REF = p.PIECE_REF;


COMMIT;


-- ============================================================
-- 10. CONTRÔLES APRÈS PUBLICATION
-- ============================================================

SELECT
    COUNT(*) AS NOMBRE_PIECES,
    COUNT(DISTINCT PIECE_REF) AS REFERENCES_DISTINCTES,
    COUNT_IF(PRIX_VENTE_HT IS NULL) AS PRIX_VENTE_ABSENTS,
    COUNT_IF(POIDS_KG IS NULL) AS POIDS_ABSENTS

FROM AGRIDOME_CORE.CATALOGUE.PIECES;


SELECT COUNT(*) AS NOMBRE_ASSOCIATIONS
FROM AGRIDOME_CORE.CATALOGUE.PIECES_MODELES;


-- Doit retourner zéro ligne.

SELECT
    PIECE_REF,
    COUNT(*) AS NOMBRE_OCCURRENCES

FROM AGRIDOME_CORE.CATALOGUE.PIECES

GROUP BY PIECE_REF

HAVING COUNT(*) > 1;


-- Doit retourner zéro ligne.

SELECT
    c.PIECE_REF,
    c.MODELE_ID

FROM AGRIDOME_CORE.CATALOGUE.PIECES_MODELES c

WHERE NOT EXISTS (
    SELECT 1
    FROM AGRIDOME_CORE.CATALOGUE.PIECES p
    WHERE p.PIECE_REF = c.PIECE_REF
)

OR NOT EXISTS (
    SELECT 1
    FROM AGRIDOME_CORE.CATALOGUE.MODELES_MACHINES m
    WHERE m.MODELE_ID = c.MODELE_ID
);


-- ============================================================
-- 11. BILAN AUDIT DE CETTE EXÉCUTION
-- ============================================================

SELECT
    SEVERITY,
    RULE_CODE,
    COUNT(*) AS NOMBRE_ANOMALIES

FROM AGRIDOME_CORE.AUDIT.DQ_ISSUES

WHERE RUN_ID = $RUN_ID
  AND SOURCE_TABLE =
      'AGRIDOME_RAW.CATALOGUE.CATALOGUE_PIECES'

GROUP BY
    SEVERITY,
    RULE_CODE

ORDER BY
    SEVERITY,
    RULE_CODE;


-- ============================================================
-- FIN DU FICHIER
-- ============================================================
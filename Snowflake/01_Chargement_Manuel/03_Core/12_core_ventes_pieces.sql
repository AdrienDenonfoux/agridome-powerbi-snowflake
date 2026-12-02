-- ============================================================
-- 12_core_ventes_pieces.sql
-- ============================================================
-- Source :
--   AGRIDOME_RAW.VENTES.VENTES_PIECES
--
-- Référentiels CORE :
--   REFERENTIELS.CONCESSIONS
--   CLIENTS.CLIENTS
--   CATALOGUE.PIECES
--
-- Cibles :
--   AGRIDOME_CORE.VENTES.VENTES_PIECES
--   AGRIDOME_CORE.AUDIT.DQ_ISSUES
--
-- RAW reste inchangé.
-- Publication par reconstruction complète de la cible.
-- ============================================================


-- ============================================================
-- 0. CONTEXTE
-- ============================================================

USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;

USE DATABASE AGRIDOME_CORE;
USE SCHEMA VENTES;

SET RUN_ID = (SELECT UUID_STRING());


-- ============================================================
-- 1. VÉRIFIER LES PRÉREQUIS
-- ============================================================
-- Ne pas continuer si une source requise est vide.
-- Vérifier aussi que ses contrôles qualité ont été effectués.
-- ============================================================

SELECT
    'RAW_VENTES_PIECES' AS OBJET,
    COUNT(*) AS NOMBRE_LIGNES
FROM AGRIDOME_RAW.VENTES.VENTES_PIECES

UNION ALL

SELECT
    'CORE_CONCESSIONS',
    COUNT(*)
FROM AGRIDOME_CORE.REFERENTIELS.CONCESSIONS

UNION ALL

SELECT
    'CORE_CLIENTS',
    COUNT(*)
FROM AGRIDOME_CORE.CLIENTS.CLIENTS

UNION ALL

SELECT
    'CORE_PIECES',
    COUNT(*)
FROM AGRIDOME_CORE.CATALOGUE.PIECES;


-- ============================================================
-- 2. TABLE PERMANENTE CIBLE
-- ============================================================

CREATE TABLE IF NOT EXISTS
    AGRIDOME_CORE.VENTES.VENTES_PIECES (
        LIGNE_ID            VARCHAR,
        TICKET_ID           VARCHAR,
        DATE_TICKET         DATE,
        CONCESSION_ID       VARCHAR,
        CLIENT_ID           VARCHAR,
        PIECE_REF           VARCHAR,
        TYPE_LIGNE          VARCHAR,
        QUANTITE            NUMBER(18, 3),
        PRIX_UNITAIRE_HT    NUMBER(18, 2),
        REMISE_PCT          NUMBER(10, 2),
        CANAL               VARCHAR,
        MONTANT_NET_HT      NUMBER(28, 2),

        SOURCE_FILENAME     VARCHAR,
        SOURCE_ROW_NUMBER   NUMBER,
        RAW_LOADED_AT       TIMESTAMP_LTZ,
        TRANSFORMED_AT      TIMESTAMP_LTZ,
        RUN_ID              VARCHAR
    );


-- ============================================================
-- 3. NORMALISATION ET TYPAGE
-- ============================================================
-- Aucune remise absente n'est remplacée implicitement par zéro.
-- La virgule décimale des quantités est convertie techniquement.
-- La validité métier est contrôlée ensuite.
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_VP_TYPEES AS

SELECT
    NULLIF(UPPER(TRIM(r.LIGNE_ID)), '') AS LIGNE_ID,

    NULLIF(UPPER(TRIM(r.TICKET_ID)), '') AS TICKET_ID,

    TRY_TO_DATE(
        TRIM(r.DATE_TICKET),
        'YYYY-MM-DD'
    ) AS DATE_TICKET,

    NULLIF(
        UPPER(TRIM(r.CONCESSION_ID)),
        ''
    ) AS CONCESSION_ID,

    NULLIF(
        UPPER(TRIM(r.CLIENT_ID)),
        ''
    ) AS CLIENT_ID,

    NULLIF(
        UPPER(TRIM(r.PIECE_REF)),
        ''
    ) AS PIECE_REF,

    NULLIF(
        UPPER(TRIM(r.TYPE_LIGNE)),
        ''
    ) AS TYPE_LIGNE,

    TRY_TO_DECIMAL(
        REPLACE(TRIM(r.QUANTITE), ',', '.'),
        18,
        3
    ) AS QUANTITE,

    TRY_TO_DECIMAL(
        TRIM(r.PRIX_UNITAIRE_HT),
        18,
        2
    ) AS PRIX_UNITAIRE_HT,

    TRY_TO_DECIMAL(
        TRIM(r.REMISE_PCT),
        10,
        2
    ) AS REMISE_PCT,

    NULLIF(
        UPPER(TRIM(r.CANAL)),
        ''
    ) AS CANAL,

    r.SOURCE_FILENAME,
    r.SOURCE_ROW_NUMBER,
    r.LOADED_AT AS RAW_LOADED_AT,

    OBJECT_CONSTRUCT_KEEP_NULL(r.*) AS RAW_RECORD

FROM AGRIDOME_RAW.VENTES.VENTES_PIECES r;


-- ============================================================
-- 4. RAPPROCHEMENT AVEC LES RÉFÉRENTIELS CORE
-- ============================================================
-- DISTINCT empêche qu'un référentiel accidentellement dupliqué
-- multiplie les lignes de ventes lors de ce contrôle d'existence.
-- Cela ne remplace pas ses propres contrôles d'unicité.
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_VP_RELATIONS AS

WITH CONCESSIONS AS (
    SELECT DISTINCT CONCESSION_ID
    FROM AGRIDOME_CORE.REFERENTIELS.CONCESSIONS
),
CLIENTS AS (
    SELECT DISTINCT CLIENT_ID
    FROM AGRIDOME_CORE.CLIENTS.CLIENTS
),
PIECES AS (
    SELECT DISTINCT PIECE_REF
    FROM AGRIDOME_CORE.CATALOGUE.PIECES
)
SELECT
    v.*,

    c.CONCESSION_ID IS NOT NULL AS CONCESSION_EXISTE,

    cl.CLIENT_ID IS NOT NULL AS CLIENT_EXISTE,

    p.PIECE_REF IS NOT NULL AS PIECE_EXISTE,

    COUNT(*) OVER (
        PARTITION BY v.LIGNE_ID
    ) AS OCCURRENCES_LIGNE_ID

FROM TMP_VP_TYPEES v

LEFT JOIN CONCESSIONS c
    ON v.CONCESSION_ID = c.CONCESSION_ID

LEFT JOIN CLIENTS cl
    ON v.CLIENT_ID = cl.CLIENT_ID

LEFT JOIN PIECES p
    ON v.PIECE_REF = p.PIECE_REF;


-- ============================================================
-- 5. CONTRÔLES QUALITÉ
-- ============================================================
-- Remise : borne de cohérence proposée de 0 à 100.
-- Ce n'est pas une limite commerciale spécifique à AgriDôme.
--
-- Quantités fractionnaires :
-- mises à l'écart pour cette version du traitement.
--
-- CANAL est conservé sans imposer ici de liste fermée.
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_VP_CONTROLES AS

SELECT
    v.*,

    ARRAY_CONSTRUCT_COMPACT(
        IFF(
            LIGNE_ID IS NULL,
            'LIGNE_ID_ABSENT',
            NULL
        ),

        IFF(
            LIGNE_ID IS NOT NULL
            AND OCCURRENCES_LIGNE_ID > 1,
            'LIGNE_ID_REPETE',
            NULL
        ),

        IFF(
            TICKET_ID IS NULL,
            'TICKET_ID_ABSENT',
            NULL
        ),

        IFF(
            DATE_TICKET IS NULL,
            'DATE_ABSENTE_OU_INVALIDE',
            NULL
        ),

        IFF(
            CONCESSION_ID IS NULL,
            'CONCESSION_ABSENTE',
            NULL
        ),

        IFF(
            CONCESSION_ID IS NOT NULL
            AND NOT CONCESSION_EXISTE,
            'CONCESSION_INCONNUE',
            NULL
        ),

        IFF(
            CLIENT_ID IS NOT NULL
            AND NOT CLIENT_EXISTE,
            'CLIENT_INCONNU',
            NULL
        ),

        IFF(
            PIECE_REF IS NULL,
            'PIECE_REF_ABSENTE',
            NULL
        ),

        IFF(
            PIECE_REF IS NOT NULL
            AND NOT PIECE_EXISTE,
            'PIECE_INCONNUE',
            NULL
        ),

        IFF(
            TYPE_LIGNE IS NULL
            OR TYPE_LIGNE NOT IN ('VENTE', 'RETOUR'),
            'TYPE_LIGNE_INVALIDE',
            NULL
        ),

        IFF(
            QUANTITE IS NULL,
            'QUANTITE_ABSENTE_OU_INVALIDE',
            NULL
        ),

        IFF(
            QUANTITE = 0,
            'QUANTITE_NULLE',
            NULL
        ),

        IFF(
            TYPE_LIGNE = 'VENTE'
            AND QUANTITE < 0,
            'QUANTITE_NEGATIVE_SUR_VENTE',
            NULL
        ),

        IFF(
            TYPE_LIGNE = 'RETOUR'
            AND QUANTITE > 0,
            'QUANTITE_POSITIVE_SUR_RETOUR',
            NULL
        ),

        IFF(
            QUANTITE <> TRUNC(QUANTITE),
            'QUANTITE_FRACTIONNAIRE_A_VERIFIER',
            NULL
        ),

        IFF(
            PRIX_UNITAIRE_HT IS NULL
            OR PRIX_UNITAIRE_HT < 0,
            'PRIX_ABSENT_OU_INVALIDE',
            NULL
        ),

        IFF(
            REMISE_PCT IS NULL
            OR REMISE_PCT < 0
            OR REMISE_PCT > 100,
            'REMISE_ABSENTE_OU_INVALIDE',
            NULL
        )
    ) AS ERREURS,

    ARRAY_CONSTRUCT_COMPACT(
        IFF(
            PRIX_UNITAIRE_HT = 0,
            'PRIX_ZERO_A_JUSTIFIER',
            NULL
        ),

        IFF(
            CANAL IS NULL,
            'CANAL_ABSENT',
            NULL
        )
    ) AS AVERTISSEMENTS

FROM TMP_VP_RELATIONS v;


-- ============================================================
-- 6. BILAN AVANT PUBLICATION
-- ============================================================

SELECT
    COUNT(*) AS LIGNES_RAW,

    COUNT_IF(
        ARRAY_SIZE(ERREURS) = 0
    ) AS LIGNES_ADMISSIBLES,

    COUNT_IF(
        ARRAY_SIZE(ERREURS) > 0
    ) AS LIGNES_REJETEES,

    COUNT_IF(
        ARRAY_SIZE(AVERTISSEMENTS) > 0
    ) AS LIGNES_AVEC_AVERTISSEMENT

FROM TMP_VP_CONTROLES;


-- Répartition des erreurs.
-- Une ligne peut contribuer à plusieurs règles.

SELECT
    e.VALUE::VARCHAR AS RULE_CODE,
    COUNT(*) AS NOMBRE_OCCURRENCES

FROM TMP_VP_CONTROLES v,
LATERAL FLATTEN(INPUT => v.ERREURS) e

GROUP BY e.VALUE::VARCHAR

ORDER BY RULE_CODE;


-- Détail des lignes mises à l'écart.

SELECT
    LIGNE_ID,
    CONCESSION_ID,
    CLIENT_ID,
    PIECE_REF,
    TYPE_LIGNE,
    QUANTITE,
    ERREURS,
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER

FROM TMP_VP_CONTROLES

WHERE ARRAY_SIZE(ERREURS) > 0

ORDER BY LIGNE_ID;


-- ============================================================
-- POINT D'ARRÊT MANUEL
-- ============================================================
-- Ne pas continuer si :
--   - RAW est vide ;
--   - un référentiel requis n'a pas été chargé correctement ;
--   - les rejets sont inattendus ou non compris.
--
-- Une clé absente de CORE peut résulter d'un rejet en amont.
-- Vérifier AUDIT avant de conclure à une erreur dans la vente.
--
-- La section suivante reconstruit entièrement la table cible.
-- ============================================================


-- ============================================================
-- 7. PUBLICATION CORE ET AUDIT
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
    'AGRIDOME_RAW.VENTES.VENTES_PIECES',
    v.LIGNE_ID,
    'ERROR',
    e.VALUE::VARCHAR,
    v.SOURCE_FILENAME,
    v.SOURCE_ROW_NUMBER,
    v.RAW_RECORD

FROM TMP_VP_CONTROLES v,
LATERAL FLATTEN(INPUT => v.ERREURS) e;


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
    'AGRIDOME_RAW.VENTES.VENTES_PIECES',
    v.LIGNE_ID,
    'WARNING',
    a.VALUE::VARCHAR,
    v.SOURCE_FILENAME,
    v.SOURCE_ROW_NUMBER,
    v.RAW_RECORD

FROM TMP_VP_CONTROLES v,
LATERAL FLATTEN(INPUT => v.AVERTISSEMENTS) a;


DELETE FROM AGRIDOME_CORE.VENTES.VENTES_PIECES;


INSERT INTO AGRIDOME_CORE.VENTES.VENTES_PIECES (
    LIGNE_ID,
    TICKET_ID,
    DATE_TICKET,
    CONCESSION_ID,
    CLIENT_ID,
    PIECE_REF,
    TYPE_LIGNE,
    QUANTITE,
    PRIX_UNITAIRE_HT,
    REMISE_PCT,
    CANAL,
    MONTANT_NET_HT,
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER,
    RAW_LOADED_AT,
    TRANSFORMED_AT,
    RUN_ID
)
SELECT
    LIGNE_ID,
    TICKET_ID,
    DATE_TICKET,
    CONCESSION_ID,
    CLIENT_ID,
    PIECE_REF,
    TYPE_LIGNE,
    QUANTITE,
    PRIX_UNITAIRE_HT,
    REMISE_PCT,
    CANAL,

    ROUND(
        QUANTITE
        * PRIX_UNITAIRE_HT
        * (1 - REMISE_PCT / 100.0),
        2
    ) AS MONTANT_NET_HT,

    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER,
    RAW_LOADED_AT,
    CURRENT_TIMESTAMP(),
    $RUN_ID

FROM TMP_VP_CONTROLES

WHERE ARRAY_SIZE(ERREURS) = 0;


COMMIT;


-- ============================================================
-- 8. RÉCONCILIER LES VOLUMES
-- ============================================================
-- ECART doit être égal à zéro.
-- Comparaison valable juste après cette publication,
-- sans autre exécution concurrente sur la table cible.
-- ============================================================

SELECT
    (
        SELECT COUNT(*)
        FROM TMP_VP_CONTROLES
        WHERE ARRAY_SIZE(ERREURS) = 0
    ) AS LIGNES_ATTENDUES,

    (
        SELECT COUNT(*)
        FROM AGRIDOME_CORE.VENTES.VENTES_PIECES
    ) AS LIGNES_CORE,

    LIGNES_ATTENDUES - LIGNES_CORE AS ECART;


-- ============================================================
-- 9. VÉRIFIER L'UNICITÉ
-- ============================================================
-- Doit retourner zéro ligne.
-- ============================================================

SELECT
    LIGNE_ID,
    COUNT(*) AS NOMBRE_OCCURRENCES

FROM AGRIDOME_CORE.VENTES.VENTES_PIECES

GROUP BY LIGNE_ID

HAVING COUNT(*) > 1;


-- ============================================================
-- 10. VÉRIFIER LES RELATIONS APRÈS PUBLICATION
-- ============================================================
-- Doit retourner zéro ligne.
-- Un CLIENT_ID NULL reste autorisé.
-- ============================================================

SELECT
    v.LIGNE_ID,
    v.CONCESSION_ID,
    v.CLIENT_ID,
    v.PIECE_REF

FROM AGRIDOME_CORE.VENTES.VENTES_PIECES v

WHERE NOT EXISTS (
    SELECT 1
    FROM AGRIDOME_CORE.REFERENTIELS.CONCESSIONS c
    WHERE c.CONCESSION_ID = v.CONCESSION_ID
)

OR (
    v.CLIENT_ID IS NOT NULL
    AND NOT EXISTS (
        SELECT 1
        FROM AGRIDOME_CORE.CLIENTS.CLIENTS c
        WHERE c.CLIENT_ID = v.CLIENT_ID
    )
)

OR NOT EXISTS (
    SELECT 1
    FROM AGRIDOME_CORE.CATALOGUE.PIECES p
    WHERE p.PIECE_REF = v.PIECE_REF
);


-- ============================================================
-- 11. PREMIER BILAN DES MONTANTS ACCEPTÉS
-- ============================================================
-- Les retours ont déjà une quantité négative.
-- Ne pas inverser leur signe une deuxième fois.
--
-- Ce bilan exclut les lignes rejetées.
-- Ce n'est pas une réconciliation comptable exhaustive.
-- ============================================================

SELECT
    TYPE_LIGNE,
    COUNT(*) AS NOMBRE_LIGNES,
    SUM(QUANTITE) AS QUANTITE_SIGNEE,
    SUM(MONTANT_NET_HT) AS MONTANT_NET_HT

FROM AGRIDOME_CORE.VENTES.VENTES_PIECES

GROUP BY TYPE_LIGNE

ORDER BY TYPE_LIGNE;


SELECT
    YEAR(DATE_TICKET) AS ANNEE,
    CONCESSION_ID,
    COUNT(*) AS NOMBRE_LIGNES,
    SUM(MONTANT_NET_HT) AS MONTANT_NET_HT

FROM AGRIDOME_CORE.VENTES.VENTES_PIECES

GROUP BY
    YEAR(DATE_TICKET),
    CONCESSION_ID

ORDER BY
    ANNEE,
    CONCESSION_ID;


-- ============================================================
-- 12. BILAN AUDIT DE CETTE EXÉCUTION
-- ============================================================

SELECT
    SEVERITY,
    RULE_CODE,
    COUNT(*) AS NOMBRE_ANOMALIES,
    COUNT(DISTINCT BUSINESS_KEY) AS IDENTIFIANTS_CONCERNES

FROM AGRIDOME_CORE.AUDIT.DQ_ISSUES

WHERE RUN_ID = $RUN_ID
  AND SOURCE_TABLE = 'AGRIDOME_RAW.VENTES.VENTES_PIECES'

GROUP BY
    SEVERITY,
    RULE_CODE

ORDER BY
    SEVERITY,
    RULE_CODE;


-- ============================================================
-- FIN DU FICHIER
-- ============================================================
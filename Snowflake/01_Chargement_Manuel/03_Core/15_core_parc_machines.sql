-- ============================================================
-- 15_core_parc_machines.sql
-- ============================================================
-- OBJECTIF
--   Nettoyer, typer et contrôler le parc machines.
--   Reconstruire entièrement la table CORE.
--   Tracer les erreurs et avertissements dans AUDIT.
--
-- SOURCE
--   AGRIDOME_RAW.PARC.PARC_MACHINES
--
-- RÉFÉRENTIELS REQUIS
--   AGRIDOME_CORE.CATALOGUE.MODELES_MACHINES
--   AGRIDOME_CORE.CLIENTS.CLIENTS
--   AGRIDOME_CORE.REFERENTIELS.CONCESSIONS
--
-- CIBLES
--   AGRIDOME_CORE.PARC.PARC_MACHINES
--   AGRIDOME_CORE.AUDIT.DQ_ISSUES
--
-- IMPORTANT
--   RAW reste inchangé.
--   Même session pour les tables temporaires et $RUN_ID.
--   La publication remplace toutes les lignes de la cible.
--   Aucun résultat attendu n'est supposé déjà vérifié.
-- ============================================================


-- ============================================================
-- 0. CONTEXTE
-- ============================================================

USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;

USE DATABASE AGRIDOME_CORE;

CREATE SCHEMA IF NOT EXISTS AGRIDOME_CORE.PARC;

USE SCHEMA PARC;

SET RUN_ID = (SELECT UUID_STRING());

SELECT $RUN_ID AS RUN_ID_EXECUTION;


-- ============================================================
-- 1. VÉRIFIER LES PRÉREQUIS
-- ============================================================

SELECT
    'RAW_PARC' AS OBJET,
    COUNT(*) AS NOMBRE_LIGNES
FROM AGRIDOME_RAW.PARC.PARC_MACHINES

UNION ALL

SELECT
    'CORE_MODELES',
    COUNT(*)
FROM AGRIDOME_CORE.CATALOGUE.MODELES_MACHINES

UNION ALL

SELECT
    'CORE_CLIENTS',
    COUNT(*)
FROM AGRIDOME_CORE.CLIENTS.CLIENTS

UNION ALL

SELECT
    'CORE_CONCESSIONS',
    COUNT(*)
FROM AGRIDOME_CORE.REFERENTIELS.CONCESSIONS;


-- Vérifier les fichiers réellement chargés.

SELECT
    SOURCE_FILENAME,
    COUNT(*) AS NOMBRE_LIGNES

FROM AGRIDOME_RAW.PARC.PARC_MACHINES

GROUP BY SOURCE_FILENAME

ORDER BY SOURCE_FILENAME;


-- Observer les origines avant normalisation.

SELECT
    ORIGINE,
    COUNT(*) AS NOMBRE_LIGNES

FROM AGRIDOME_RAW.PARC.PARC_MACHINES

GROUP BY ORIGINE

ORDER BY ORIGINE;


-- Observer les valeurs de l'indicateur de connectivité.

SELECT
    CONNECTE,
    COUNT(*) AS NOMBRE_LIGNES

FROM AGRIDOME_RAW.PARC.PARC_MACHINES

GROUP BY CONNECTE

ORDER BY CONNECTE;


-- ============================================================
-- 2. TABLE PERMANENTE CIBLE
-- ============================================================
-- CREATE TABLE IF NOT EXISTS ne modifie pas une table
-- déjà existante ayant une structure différente.
-- ============================================================

CREATE TABLE IF NOT EXISTS
    AGRIDOME_CORE.PARC.PARC_MACHINES (
        NUMERO_SERIE            VARCHAR,
        MODELE_ID               VARCHAR,
        CLIENT_ID               VARCHAR,
        CONCESSION_ID           VARCHAR,
        ANNEE_FABRICATION       NUMBER(4, 0),
        DATE_MISE_EN_SERVICE    DATE,
        HEURES_INITIALES        NUMBER(12, 2),
        CONNECTE                BOOLEAN,
        ORIGINE                 VARCHAR,

        SOURCE_FILENAME         VARCHAR,
        SOURCE_ROW_NUMBER       NUMBER,
        RAW_LOADED_AT           TIMESTAMP_LTZ,
        TRANSFORMED_AT          TIMESTAMP_LTZ,
        RUN_ID                  VARCHAR
    );


-- ============================================================
-- 3. NORMALISATION ET TYPAGE
-- ============================================================
-- Identifiants :
--   suppression des espaces externes et passage en majuscules.
--
-- Année :
--   conversion temporaire avec décimales pour contrôler
--   le caractère entier avant insertion en NUMBER(4, 0).
--
-- CONNECTE :
--   conversion en BOOLEAN.
--
-- Heures :
--   aucune valeur manquante n'est remplacée par zéro.
--
-- RAW_RECORD :
--   conservation de la ligne brute pour les diagnostics.
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_PARC_TYPES AS

SELECT
    NULLIF(
        UPPER(TRIM(r.NUMERO_SERIE)),
        ''
    ) AS NUMERO_SERIE,

    NULLIF(
        UPPER(TRIM(r.MODELE_ID)),
        ''
    ) AS MODELE_ID,

    NULLIF(
        UPPER(TRIM(r.CLIENT_ID)),
        ''
    ) AS CLIENT_ID,

    NULLIF(
        UPPER(TRIM(r.CONCESSION_ID)),
        ''
    ) AS CONCESSION_ID,

    TRY_TO_DECIMAL(
        TRIM(r.ANNEE_FABRICATION),
        10,
        2
    ) AS ANNEE_FABRICATION,

    TRY_TO_DATE(
        TRIM(r.DATE_MISE_EN_SERVICE),
        'YYYY-MM-DD'
    ) AS DATE_MISE_EN_SERVICE,

    TRY_TO_DECIMAL(
        TRIM(r.HEURES_INITIALES),
        12,
        2
    ) AS HEURES_INITIALES,

    TRY_TO_BOOLEAN(
        TRIM(r.CONNECTE)
    ) AS CONNECTE,

    NULLIF(
        UPPER(TRIM(r.ORIGINE)),
        ''
    ) AS ORIGINE,

    r.SOURCE_FILENAME,
    r.SOURCE_ROW_NUMBER,
    r.LOADED_AT AS RAW_LOADED_AT,

    OBJECT_CONSTRUCT_KEEP_NULL(r.*) AS RAW_RECORD

FROM AGRIDOME_RAW.PARC.PARC_MACHINES r;


-- ============================================================
-- 4. CONTRÔLES D'EXISTENCE ET D'UNICITÉ
-- ============================================================
-- DISTINCT évite de multiplier les lignes du parc pendant
-- les contrôles d'existence.
--
-- Cela ne remplace pas les contrôles de qualité propres
-- à chaque référentiel.
--
-- Politique retenue pour cette version :
--   toutes les occurrences d'un numéro de série répété
--   sont mises à l'écart, sans sélection arbitraire.
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_PARC_RELATIONS AS

WITH MODELES AS (
    SELECT DISTINCT
        MODELE_ID
    FROM AGRIDOME_CORE.CATALOGUE.MODELES_MACHINES
),

CLIENTS AS (
    SELECT DISTINCT
        CLIENT_ID
    FROM AGRIDOME_CORE.CLIENTS.CLIENTS
),

CONCESSIONS AS (
    SELECT DISTINCT
        CONCESSION_ID
    FROM AGRIDOME_CORE.REFERENTIELS.CONCESSIONS
)

SELECT
    p.*,

    m.MODELE_ID IS NOT NULL AS MODELE_EXISTE,
    c.CLIENT_ID IS NOT NULL AS CLIENT_EXISTE,
    co.CONCESSION_ID IS NOT NULL AS CONCESSION_EXISTE,

    COUNT(*) OVER (
        PARTITION BY p.NUMERO_SERIE
    ) AS OCCURRENCES_NUMERO_SERIE

FROM TMP_PARC_TYPES p

LEFT JOIN MODELES m
    ON p.MODELE_ID = m.MODELE_ID

LEFT JOIN CLIENTS c
    ON p.CLIENT_ID = c.CLIENT_ID

LEFT JOIN CONCESSIONS co
    ON p.CONCESSION_ID = co.CONCESSION_ID;


-- ============================================================
-- 5. RÈGLES QUALITÉ
-- ============================================================
-- ERREURS BLOQUANTES
--   Numéro de série absent ou répété.
--   Modèle, client ou concession absent/inconnu.
--   Année invalide ou fractionnaire.
--   Date de mise en service absente, invalide ou future.
--   Fabrication postérieure à la mise en service.
--   CONNECTE absent ou non convertible.
--   Origine absente ou non autorisée.
--
-- AVERTISSEMENTS
--   Heures initiales absentes, non convertibles ou négatives.
--   La machine reste admissible ; les heures deviennent NULL.
--
-- ORIGINES AUTORISÉES
--   VENDU_AGRIDOME
--   VENDU_AGRIDOME_AVANT_2021
--   EXTERNE
--
-- Une vente correspondante n'est pas obligatoire :
--   - historique antérieur à 2021 ;
--   - achat externe ;
--   - vente éventuellement rejetée en amont.
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_PARC_CONTROLES AS

SELECT
    p.*,

    ARRAY_CONSTRUCT_COMPACT(
        IFF(
            NUMERO_SERIE IS NULL,
            'NUMERO_SERIE_ABSENT',
            NULL
        ),

        IFF(
            NUMERO_SERIE IS NOT NULL
            AND OCCURRENCES_NUMERO_SERIE > 1,
            'NUMERO_SERIE_REPETE',
            NULL
        ),

        IFF(
            NOT MODELE_EXISTE,
            'MODELE_ABSENT_OU_INCONNU',
            NULL
        ),

        IFF(
            NOT CLIENT_EXISTE,
            'CLIENT_ABSENT_OU_INCONNU',
            NULL
        ),

        IFF(
            NOT CONCESSION_EXISTE,
            'CONCESSION_ABSENTE_OU_INCONNUE',
            NULL
        ),

        IFF(
            ANNEE_FABRICATION IS NULL
            OR ANNEE_FABRICATION < 1000
            OR ANNEE_FABRICATION > 9999
            OR ANNEE_FABRICATION <> TRUNC(ANNEE_FABRICATION),
            'ANNEE_FABRICATION_INVALIDE',
            NULL
        ),

        IFF(
            DATE_MISE_EN_SERVICE IS NULL,
            'DATE_MISE_EN_SERVICE_ABSENTE_OU_INVALIDE',
            NULL
        ),

        IFF(
            DATE_MISE_EN_SERVICE > CURRENT_DATE(),
            'DATE_MISE_EN_SERVICE_FUTURE',
            NULL
        ),

        IFF(
            ANNEE_FABRICATION > YEAR(DATE_MISE_EN_SERVICE),
            'FABRICATION_POSTERIEURE_A_MISE_EN_SERVICE',
            NULL
        ),

        IFF(
            CONNECTE IS NULL,
            'CONNECTE_ABSENT_OU_INVALIDE',
            NULL
        ),

        IFF(
            ORIGINE IS NULL
            OR ORIGINE NOT IN (
                'VENDU_AGRIDOME',
                'VENDU_AGRIDOME_AVANT_2021',
                'EXTERNE'
            ),
            'ORIGINE_ABSENTE_OU_INVALIDE',
            NULL
        )
    ) AS ERREURS,

    ARRAY_CONSTRUCT_COMPACT(
        IFF(
            HEURES_INITIALES IS NULL,
            'HEURES_INITIALES_ABSENTES_OU_INVALIDES',
            NULL
        ),

        IFF(
            HEURES_INITIALES < 0,
            'HEURES_INITIALES_NEGATIVES',
            NULL
        )
    ) AS AVERTISSEMENTS

FROM TMP_PARC_RELATIONS p;


-- ============================================================
-- 6. BILAN AVANT PUBLICATION
-- ============================================================

SELECT
    COUNT(*) AS LIGNES_RAW,

    COUNT_IF(
        ARRAY_SIZE(ERREURS) = 0
    ) AS MACHINES_ADMISSIBLES,

    COUNT_IF(
        ARRAY_SIZE(ERREURS) > 0
    ) AS LIGNES_REJETEES,

    COUNT_IF(
        ARRAY_SIZE(AVERTISSEMENTS) > 0
    ) AS LIGNES_AVEC_AVERTISSEMENT

FROM TMP_PARC_CONTROLES;


-- Nombre d'erreurs par règle.
-- Une ligne peut porter plusieurs erreurs.

SELECT
    e.VALUE::VARCHAR AS RULE_CODE,
    COUNT(*) AS NOMBRE_OCCURRENCES

FROM TMP_PARC_CONTROLES p,
LATERAL FLATTEN(INPUT => p.ERREURS) e

GROUP BY e.VALUE::VARCHAR

ORDER BY RULE_CODE;


-- Nombre d'avertissements par règle.

SELECT
    a.VALUE::VARCHAR AS RULE_CODE,
    COUNT(*) AS NOMBRE_OCCURRENCES

FROM TMP_PARC_CONTROLES p,
LATERAL FLATTEN(INPUT => p.AVERTISSEMENTS) a

GROUP BY a.VALUE::VARCHAR

ORDER BY RULE_CODE;


-- Détail des lignes à examiner.

SELECT
    NUMERO_SERIE,
    MODELE_ID,
    CLIENT_ID,
    CONCESSION_ID,
    ANNEE_FABRICATION,
    DATE_MISE_EN_SERVICE,
    HEURES_INITIALES,
    CONNECTE,
    ORIGINE,
    ERREURS,
    AVERTISSEMENTS,
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER

FROM TMP_PARC_CONTROLES

WHERE ARRAY_SIZE(ERREURS) > 0
   OR ARRAY_SIZE(AVERTISSEMENTS) > 0

ORDER BY
    NUMERO_SERIE,
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER;


-- Répartition des lignes admissibles par origine.
-- Vérifier notamment VENDU_AGRIDOME_AVANT_2021.

SELECT
    ORIGINE,
    COUNT(*) AS MACHINES_ADMISSIBLES

FROM TMP_PARC_CONTROLES

WHERE ARRAY_SIZE(ERREURS) = 0

GROUP BY ORIGINE

ORDER BY ORIGINE;


-- ============================================================
-- POINT D'ARRÊT MANUEL
-- ============================================================
-- Ne pas lancer la publication tant que :
--   - RAW est vide ou incomplet ;
--   - un référentiel requis est vide ou incorrect ;
--   - les rejets ne sont pas compris.
--
-- Vérifier que le nombre de lignes de TMP_PARC_CONTROLES
-- correspond au nombre de lignes RAW.
--
-- Les avertissements ne bloquent pas la publication.
--
-- La publication ci-dessous reconstruit entièrement la cible.
-- ============================================================


-- ============================================================
-- 7. PUBLICATION TRANSACTIONNELLE
-- ============================================================
-- Exécuter jusqu'au bilan de transaction, puis choisir :
--   COMMIT   si les contrôles sont satisfaisants ;
--   ROLLBACK sinon.
--
-- En cas d'erreur SQL : ROLLBACK;
-- Ne pas exécuter COMMIT après une erreur.
-- ============================================================

BEGIN TRANSACTION;


-- ------------------------------------------------------------
-- 7.1. Audit des erreurs
-- ------------------------------------------------------------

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
    'AGRIDOME_RAW.PARC.PARC_MACHINES',
    p.NUMERO_SERIE,
    'ERROR',
    e.VALUE::VARCHAR,
    p.SOURCE_FILENAME,
    p.SOURCE_ROW_NUMBER,
    p.RAW_RECORD

FROM TMP_PARC_CONTROLES p,
LATERAL FLATTEN(INPUT => p.ERREURS) e;


-- ------------------------------------------------------------
-- 7.2. Audit des avertissements
-- ------------------------------------------------------------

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
    'AGRIDOME_RAW.PARC.PARC_MACHINES',
    p.NUMERO_SERIE,
    'WARNING',
    a.VALUE::VARCHAR,
    p.SOURCE_FILENAME,
    p.SOURCE_ROW_NUMBER,
    p.RAW_RECORD

FROM TMP_PARC_CONTROLES p,
LATERAL FLATTEN(INPUT => p.AVERTISSEMENTS) a;


-- ------------------------------------------------------------
-- 7.3. Reconstruction de CORE
-- ------------------------------------------------------------

DELETE FROM AGRIDOME_CORE.PARC.PARC_MACHINES;


INSERT INTO AGRIDOME_CORE.PARC.PARC_MACHINES (
    NUMERO_SERIE,
    MODELE_ID,
    CLIENT_ID,
    CONCESSION_ID,
    ANNEE_FABRICATION,
    DATE_MISE_EN_SERVICE,
    HEURES_INITIALES,
    CONNECTE,
    ORIGINE,
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER,
    RAW_LOADED_AT,
    TRANSFORMED_AT,
    RUN_ID
)

SELECT
    NUMERO_SERIE,
    MODELE_ID,
    CLIENT_ID,
    CONCESSION_ID,
    ANNEE_FABRICATION,
    DATE_MISE_EN_SERVICE,

    IFF(
        HEURES_INITIALES >= 0,
        HEURES_INITIALES,
        NULL
    ),

    CONNECTE,
    ORIGINE,
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER,
    RAW_LOADED_AT,
    CURRENT_TIMESTAMP(),
    $RUN_ID

FROM TMP_PARC_CONTROLES

WHERE ARRAY_SIZE(ERREURS) = 0;


COMMIT;
-- ------------------------------------------------------------
-- 7.4. Bilan dans la transaction
-- ------------------------------------------------------------
-- ECART doit être égal à zéro.
-- Les deux volumes doivent être cohérents et non nuls
-- pour ce chargement initial.
-- ------------------------------------------------------------

SELECT
    (
        SELECT COUNT(*)
        FROM TMP_PARC_CONTROLES
        WHERE ARRAY_SIZE(ERREURS) = 0
    ) AS MACHINES_ATTENDUES,

    (
        SELECT COUNT(*)
        FROM AGRIDOME_CORE.PARC.PARC_MACHINES
    ) AS MACHINES_CORE,

    MACHINES_ATTENDUES - MACHINES_CORE AS ECART;


-- Doit retourner zéro ligne.

SELECT
    NUMERO_SERIE,
    COUNT(*) AS NOMBRE_OCCURRENCES

FROM AGRIDOME_CORE.PARC.PARC_MACHINES

GROUP BY NUMERO_SERIE

HAVING COUNT(*) > 1;


-- ============================================================
-- 8. CONTRÔLES APRÈS VALIDATION
-- ============================================================

SELECT
    COUNT(*) AS NOMBRE_MACHINES,
    COUNT(DISTINCT NUMERO_SERIE) AS NUMEROS_SERIE_DISTINCTS,

    COUNT_IF(
        CONNECTE = TRUE
    ) AS MACHINES_CONNECTEES,

    COUNT_IF(
        HEURES_INITIALES IS NULL
    ) AS MACHINES_SANS_HEURES_INITIALES

FROM AGRIDOME_CORE.PARC.PARC_MACHINES;


-- Répartition par concession et origine.

SELECT
    CONCESSION_ID,
    ORIGINE,
    COUNT(*) AS NOMBRE_MACHINES,

    COUNT_IF(
        CONNECTE = TRUE
    ) AS MACHINES_CONNECTEES

FROM AGRIDOME_CORE.PARC.PARC_MACHINES

GROUP BY
    CONCESSION_ID,
    ORIGINE

ORDER BY
    CONCESSION_ID,
    ORIGINE;


-- Répartition par modèle.

SELECT
    MODELE_ID,
    COUNT(*) AS NOMBRE_MACHINES,

    COUNT_IF(
        CONNECTE = TRUE
    ) AS MACHINES_CONNECTEES

FROM AGRIDOME_CORE.PARC.PARC_MACHINES

GROUP BY MODELE_ID

ORDER BY NOMBRE_MACHINES DESC, MODELE_ID;


-- ============================================================
-- 9. RAPPROCHEMENT INDICATIF AVEC LES VENTES CORE
-- ============================================================
-- Prérequis supplémentaire :
--   AGRIDOME_CORE.VENTES.VENTES_MACHINES existe.
--
-- Lecture seule : ce diagnostic n'alimente pas AUDIT.
--
-- Seules les machines VENDU_AGRIDOME sont recherchées :
-- les origines EXTERNE et VENDU_AGRIDOME_AVANT_2021
-- ne nécessitent pas de vente dans les exports 2021-2025.
--
-- Un résultat ne prouve pas que le parc est erroné :
-- une vente peut avoir été rejetée ou ne pas avoir été chargée.
-- ============================================================

SELECT
    p.NUMERO_SERIE,
    p.MODELE_ID,
    p.CLIENT_ID,
    p.CONCESSION_ID,
    p.ORIGINE

FROM AGRIDOME_CORE.PARC.PARC_MACHINES p

WHERE p.ORIGINE = 'VENDU_AGRIDOME'

  AND NOT EXISTS (
      SELECT 1

      FROM AGRIDOME_CORE.VENTES.VENTES_MACHINES v

      WHERE v.NUMERO_SERIE = p.NUMERO_SERIE
  )

ORDER BY p.NUMERO_SERIE;


-- ============================================================
-- 10. BILAN AUDIT DE CETTE EXÉCUTION
-- ============================================================
-- NOMBRE_ANOMALIES compte les occurrences de règles.
-- Une machine peut avoir plusieurs anomalies.
--
-- Si ROLLBACK a été exécuté, les écritures AUDIT
-- de cette transaction ont également été annulées.
-- ============================================================

SELECT
    SEVERITY,
    RULE_CODE,
    COUNT(*) AS NOMBRE_ANOMALIES,

    COUNT(
        DISTINCT BUSINESS_KEY
    ) AS NUMEROS_SERIE_CONCERNES

FROM AGRIDOME_CORE.AUDIT.DQ_ISSUES

WHERE RUN_ID = $RUN_ID
  AND SOURCE_TABLE = 'AGRIDOME_RAW.PARC.PARC_MACHINES'

GROUP BY
    SEVERITY,
    RULE_CODE

ORDER BY
    SEVERITY,
    RULE_CODE;


-- ============================================================
-- FIN DU FICHIER
-- ============================================================
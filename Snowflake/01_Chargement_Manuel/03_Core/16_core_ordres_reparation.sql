-- ============================================================
-- 16_core_ordres_reparation.sql
-- ============================================================
-- Source :
--   AGRIDOME_RAW.ATELIERS.ORDRES_REPARATION
--
-- Cible :
--   AGRIDOME_CORE.ATELIERS.ORDRES_REPARATION
--
-- Même session nécessaire pour toutes les sections.
-- RAW reste inchangé.
-- ============================================================


-- ============================================================
-- 0. CONTEXTE ET PRÉREQUIS
-- ============================================================

USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;

CREATE SCHEMA IF NOT EXISTS AGRIDOME_CORE.ATELIERS;

USE DATABASE AGRIDOME_CORE;
USE SCHEMA ATELIERS;

SET RUN_ID = (SELECT UUID_STRING());


SELECT 'RAW_OR' AS OBJET, COUNT(*) AS NOMBRE_LIGNES
FROM AGRIDOME_RAW.ATELIERS.ORDRES_REPARATION

UNION ALL

SELECT 'CORE_PARC', COUNT(*)
FROM AGRIDOME_CORE.PARC.PARC_MACHINES

UNION ALL

SELECT 'CORE_CLIENTS', COUNT(*)
FROM AGRIDOME_CORE.CLIENTS.CLIENTS

UNION ALL

SELECT 'CORE_CONCESSIONS', COUNT(*)
FROM AGRIDOME_CORE.REFERENTIELS.CONCESSIONS

UNION ALL

SELECT 'CORE_EMPLOYES', COUNT(*)
FROM AGRIDOME_CORE.REFERENTIELS.EMPLOYES;


-- Observer les types avant d'imposer éventuellement
-- une liste métier fermée dans une future version.

SELECT
    TYPE_INTERVENTION,
    COUNT(*) AS NOMBRE_OR
FROM AGRIDOME_RAW.ATELIERS.ORDRES_REPARATION
GROUP BY TYPE_INTERVENTION
ORDER BY TYPE_INTERVENTION;


-- ============================================================
-- 1. TABLE CIBLE
-- ============================================================

CREATE TABLE IF NOT EXISTS
    AGRIDOME_CORE.ATELIERS.ORDRES_REPARATION (
        OR_ID                       VARCHAR,
        NUMERO_SERIE                VARCHAR,
        CLIENT_ID                   VARCHAR,
        CONCESSION_ID               VARCHAR,
        DATE_OUVERTURE              DATE,
        DATE_CLOTURE                DATE,
        TYPE_INTERVENTION           VARCHAR,
        HEURES_COMPTEUR             NUMBER(12, 2),
        TEMPS_MO_H                  NUMBER(12, 2),
        TAUX_HORAIRE_HT             NUMBER(18, 2),
        MONTANT_PIECES_HT           NUMBER(18, 2),
        TECHNICIEN_ID               VARCHAR,
        COMMENTAIRE_TECHNICIEN      VARCHAR,

        SOURCE_FILENAME             VARCHAR,
        SOURCE_ROW_NUMBER           NUMBER,
        RAW_LOADED_AT               TIMESTAMP_LTZ,
        TRANSFORMED_AT              TIMESTAMP_LTZ,
        RUN_ID                      VARCHAR
    );


-- ============================================================
-- 2. NORMALISATION ET TYPAGE
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_OR_TYPES AS

SELECT
    NULLIF(UPPER(TRIM(r.OR_ID)), '') AS OR_ID,
    NULLIF(UPPER(TRIM(r.NUMERO_SERIE)), '') AS NUMERO_SERIE,
    NULLIF(UPPER(TRIM(r.CLIENT_ID)), '') AS CLIENT_ID,
    NULLIF(UPPER(TRIM(r.CONCESSION_ID)), '') AS CONCESSION_ID,

    TRY_TO_DATE(
        TRIM(r.DATE_OUVERTURE), 'YYYY-MM-DD'
    ) AS DATE_OUVERTURE,

    TRY_TO_DATE(
        TRIM(r.DATE_CLOTURE), 'YYYY-MM-DD'
    ) AS DATE_CLOTURE,

    NULLIF(
        UPPER(TRIM(r.TYPE_INTERVENTION)), ''
    ) AS TYPE_INTERVENTION,

    TRY_TO_DECIMAL(
        TRIM(r.HEURES_COMPTEUR), 12, 2
    ) AS HEURES_COMPTEUR,

    TRY_TO_DECIMAL(
        TRIM(r.TEMPS_MO_H), 12, 2
    ) AS TEMPS_MO_H,

    TRY_TO_DECIMAL(
        TRIM(r.TAUX_HORAIRE_HT), 18, 2
    ) AS TAUX_HORAIRE_HT,

    TRY_TO_DECIMAL(
        TRIM(r.MONTANT_PIECES_HT), 18, 2
    ) AS MONTANT_PIECES_HT,

    NULLIF(
        UPPER(TRIM(r.TECHNICIEN_ID)), ''
    ) AS TECHNICIEN_ID,

    NULLIF(
        TRIM(r.COMMENTAIRE_TECHNICIEN), ''
    ) AS COMMENTAIRE_TECHNICIEN,

    NULLIF(
        NULLIF(UPPER(TRIM(r.DATE_CLOTURE)), ''),
        'NULL'
    ) IS NOT NULL AS CLOTURE_RENSEIGNEE,

    NULLIF(
        NULLIF(UPPER(TRIM(r.HEURES_COMPTEUR)), ''),
        'NULL'
    ) IS NOT NULL AS COMPTEUR_RENSEIGNE,

    r.SOURCE_FILENAME,
    r.SOURCE_ROW_NUMBER,
    r.LOADED_AT AS RAW_LOADED_AT,

    OBJECT_CONSTRUCT_KEEP_NULL(r.*) AS RAW_RECORD,

    COUNT(*) OVER (
        PARTITION BY NULLIF(UPPER(TRIM(r.OR_ID)), '')
    ) AS OCCURRENCES_OR_ID

FROM AGRIDOME_RAW.ATELIERS.ORDRES_REPARATION r;


-- ============================================================
-- 3. CONTRÔLES D'EXISTENCE
-- ============================================================
-- EXISTS évite de multiplier les lignes si un référentiel
-- comporte plusieurs versions d'une même clé.
--
-- Les contrôles d'unicité propres aux référentiels
-- doivent néanmoins avoir été validés en amont.
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_OR_RELATIONS AS

SELECT
    o.*,

    EXISTS (
        SELECT 1
        FROM AGRIDOME_CORE.PARC.PARC_MACHINES p
        WHERE p.NUMERO_SERIE = o.NUMERO_SERIE
    ) AS MACHINE_EXISTE,

    EXISTS (
        SELECT 1
        FROM AGRIDOME_CORE.CLIENTS.CLIENTS c
        WHERE c.CLIENT_ID = o.CLIENT_ID
    ) AS CLIENT_EXISTE,

    EXISTS (
        SELECT 1
        FROM AGRIDOME_CORE.REFERENTIELS.CONCESSIONS c
        WHERE c.CONCESSION_ID = o.CONCESSION_ID
    ) AS CONCESSION_EXISTE,

    EXISTS (
        SELECT 1
        FROM AGRIDOME_CORE.REFERENTIELS.EMPLOYES e
        WHERE e.EMPLOYE_ID = o.TECHNICIEN_ID
    ) AS TECHNICIEN_EXISTE,

    EXISTS (
        SELECT 1
        FROM AGRIDOME_CORE.REFERENTIELS.EMPLOYES e
        WHERE e.EMPLOYE_ID = o.TECHNICIEN_ID
          AND UPPER(TRIM(e.POSTE)) = 'TECHNICIEN'
    ) AS POSTE_TECHNICIEN_CONFIRME

FROM TMP_OR_TYPES o;


-- ============================================================
-- 4. ERREURS BLOQUANTES
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_OR_ERREURS AS

SELECT
    o.*,

    ARRAY_CONSTRUCT_COMPACT(
        IFF(
            OR_ID IS NULL,
            'OR_ID_ABSENT', NULL
        ),
        IFF(
            OCCURRENCES_OR_ID > 1,
            'OR_ID_REPETE', NULL
        ),
        IFF(
            NOT MACHINE_EXISTE,
            'MACHINE_ABSENTE_OU_INCONNUE', NULL
        ),
        IFF(
            NOT CLIENT_EXISTE,
            'CLIENT_ABSENT_OU_INCONNU', NULL
        ),
        IFF(
            NOT CONCESSION_EXISTE,
            'CONCESSION_ABSENTE_OU_INCONNUE', NULL
        ),
        IFF(
            NOT TECHNICIEN_EXISTE,
            'TECHNICIEN_ABSENT_OU_INCONNU', NULL
        ),
        IFF(
            DATE_OUVERTURE IS NULL,
            'DATE_OUVERTURE_ABSENTE_OU_INVALIDE', NULL
        ),
        IFF(
            CLOTURE_RENSEIGNEE AND DATE_CLOTURE IS NULL,
            'DATE_CLOTURE_INVALIDE', NULL
        ),
        IFF(
            DATE_CLOTURE < DATE_OUVERTURE,
            'CLOTURE_ANTERIEURE_A_OUVERTURE', NULL
        ),
        IFF(
            TYPE_INTERVENTION IS NULL,
            'TYPE_INTERVENTION_ABSENT', NULL
        ),
        IFF(
            TEMPS_MO_H IS NULL OR TEMPS_MO_H <= 0,
            'TEMPS_MO_ABSENT_OU_INVALIDE', NULL
        ),
        IFF(
            TAUX_HORAIRE_HT IS NULL OR TAUX_HORAIRE_HT < 0,
            'TAUX_HORAIRE_ABSENT_OU_INVALIDE', NULL
        ),
        IFF(
            MONTANT_PIECES_HT IS NULL OR MONTANT_PIECES_HT < 0,
            'MONTANT_PIECES_ABSENT_OU_INVALIDE', NULL
        )
    ) AS ERREURS

FROM TMP_OR_RELATIONS o;


-- ============================================================
-- 5. HISTORIQUE DU COMPTEUR
-- ============================================================
-- Comparaison avec le maximum des relevés des jours précédents.
-- Les OR ayant une erreur bloquante sont exclus du calcul.
--
-- Une date sans heure ne permet pas d'ordonner réellement
-- plusieurs OR le même jour : aucune comparaison intra-journée.
--
-- Diagnostic seulement : aucun recalcul automatique du compteur.
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_OR_COMPTEURS AS

WITH COMPTEURS_JOUR AS (
    SELECT
        NUMERO_SERIE,
        DATE_OUVERTURE,
        MAX(HEURES_COMPTEUR) AS MAX_COMPTEUR_JOUR

    FROM TMP_OR_ERREURS

    WHERE ARRAY_SIZE(ERREURS) = 0
      AND HEURES_COMPTEUR >= 0

    GROUP BY NUMERO_SERIE, DATE_OUVERTURE
)
SELECT
    NUMERO_SERIE,
    DATE_OUVERTURE,

    MAX(MAX_COMPTEUR_JOUR) OVER (
        PARTITION BY NUMERO_SERIE
        ORDER BY DATE_OUVERTURE
        ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING
    ) AS MAX_COMPTEUR_ANTERIEUR

FROM COMPTEURS_JOUR;


-- ============================================================
-- 6. AVERTISSEMENTS
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_OR_CONTROLES AS

SELECT
    o.*,
    h.MAX_COMPTEUR_ANTERIEUR,

    ARRAY_CONSTRUCT_COMPACT(
        IFF(
            o.COMPTEUR_RENSEIGNE
            AND o.HEURES_COMPTEUR IS NULL,
            'COMPTEUR_NON_CONVERTIBLE', NULL
        ),
        IFF(
            o.HEURES_COMPTEUR < 0,
            'COMPTEUR_NEGATIF', NULL
        ),
        IFF(
            ARRAY_SIZE(o.ERREURS) = 0
            AND o.HEURES_COMPTEUR >= 0
            AND o.HEURES_COMPTEUR < h.MAX_COMPTEUR_ANTERIEUR,
            'COMPTEUR_INFERIEUR_A_UN_RELEVE_ANTERIEUR', NULL
        ),
        IFF(
            o.COMMENTAIRE_TECHNICIEN IS NULL,
            'COMMENTAIRE_TECHNICIEN_ABSENT', NULL
        ),
        IFF(
            o.TECHNICIEN_EXISTE
            AND NOT o.POSTE_TECHNICIEN_CONFIRME,
            'POSTE_TECHNICIEN_A_VERIFIER', NULL
        ),
        IFF(
            o.TAUX_HORAIRE_HT = 0,
            'TAUX_HORAIRE_NUL', NULL
        )
    ) AS AVERTISSEMENTS

FROM TMP_OR_ERREURS o

LEFT JOIN TMP_OR_COMPTEURS h
    ON o.NUMERO_SERIE = h.NUMERO_SERIE
   AND o.DATE_OUVERTURE = h.DATE_OUVERTURE;


-- ============================================================
-- 7. BILAN AVANT PUBLICATION
-- ============================================================

SELECT
    COUNT(*) AS LIGNES_RAW,
    COUNT_IF(ARRAY_SIZE(ERREURS) = 0) AS OR_ADMISSIBLES,
    COUNT_IF(ARRAY_SIZE(ERREURS) > 0) AS OR_REJETES,
    COUNT_IF(
        ARRAY_SIZE(AVERTISSEMENTS) > 0
    ) AS OR_AVEC_AVERTISSEMENT

FROM TMP_OR_CONTROLES;


SELECT
    e.VALUE::VARCHAR AS RULE_CODE,
    COUNT(*) AS NOMBRE_OCCURRENCES

FROM TMP_OR_CONTROLES o,
LATERAL FLATTEN(INPUT => o.ERREURS) e

GROUP BY e.VALUE::VARCHAR
ORDER BY RULE_CODE;


SELECT
    OR_ID,
    NUMERO_SERIE,
    DATE_OUVERTURE,
    HEURES_COMPTEUR,
    MAX_COMPTEUR_ANTERIEUR,
    ERREURS,
    AVERTISSEMENTS

FROM TMP_OR_CONTROLES

WHERE ARRAY_SIZE(ERREURS) > 0
   OR ARRAY_SIZE(AVERTISSEMENTS) > 0

ORDER BY NUMERO_SERIE, DATE_OUVERTURE, OR_ID;


-- ============================================================
-- POINT D'ARRÊT MANUEL
-- ============================================================
-- Ne pas publier si RAW ou un référentiel requis est vide.
-- Comprendre les rejets avant de poursuivre.
--
-- Ne pas imposer :
--   - CONNECTE = TRUE : l'atelier entretient aussi
--     des machines non connectées ;
--   - ouverture >= mise en service : une préparation
--     peut précéder la livraison ;
--   - concession OR = concession du parc :
--     une machine peut être entretenue sur un autre site.
-- ============================================================


-- ============================================================
-- 8. PUBLICATION TRANSACTIONNELLE
-- ============================================================
-- En cas d'erreur : ROLLBACK;
-- Ne pas exécuter COMMIT après une erreur.
-- ============================================================

BEGIN TRANSACTION;


INSERT INTO AGRIDOME_CORE.AUDIT.DQ_ISSUES (
    RUN_ID, DETECTED_AT, SOURCE_TABLE, BUSINESS_KEY,
    SEVERITY, RULE_CODE, SOURCE_FILENAME,
    SOURCE_ROW_NUMBER, RAW_RECORD
)
SELECT
    $RUN_ID,
    CURRENT_TIMESTAMP(),
    'AGRIDOME_RAW.ATELIERS.ORDRES_REPARATION',
    o.OR_ID,
    'ERROR',
    e.VALUE::VARCHAR,
    o.SOURCE_FILENAME,
    o.SOURCE_ROW_NUMBER,
    o.RAW_RECORD

FROM TMP_OR_CONTROLES o,
LATERAL FLATTEN(INPUT => o.ERREURS) e;


INSERT INTO AGRIDOME_CORE.AUDIT.DQ_ISSUES (
    RUN_ID, DETECTED_AT, SOURCE_TABLE, BUSINESS_KEY,
    SEVERITY, RULE_CODE, SOURCE_FILENAME,
    SOURCE_ROW_NUMBER, RAW_RECORD
)
SELECT
    $RUN_ID,
    CURRENT_TIMESTAMP(),
    'AGRIDOME_RAW.ATELIERS.ORDRES_REPARATION',
    o.OR_ID,
    'WARNING',
    a.VALUE::VARCHAR,
    o.SOURCE_FILENAME,
    o.SOURCE_ROW_NUMBER,
    o.RAW_RECORD

FROM TMP_OR_CONTROLES o,
LATERAL FLATTEN(INPUT => o.AVERTISSEMENTS) a;


DELETE FROM AGRIDOME_CORE.ATELIERS.ORDRES_REPARATION;


INSERT INTO AGRIDOME_CORE.ATELIERS.ORDRES_REPARATION (
    OR_ID,
    NUMERO_SERIE,
    CLIENT_ID,
    CONCESSION_ID,
    DATE_OUVERTURE,
    DATE_CLOTURE,
    TYPE_INTERVENTION,
    HEURES_COMPTEUR,
    TEMPS_MO_H,
    TAUX_HORAIRE_HT,
    MONTANT_PIECES_HT,
    TECHNICIEN_ID,
    COMMENTAIRE_TECHNICIEN,
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER,
    RAW_LOADED_AT,
    TRANSFORMED_AT,
    RUN_ID
)
SELECT
    OR_ID,
    NUMERO_SERIE,
    CLIENT_ID,
    CONCESSION_ID,
    DATE_OUVERTURE,
    DATE_CLOTURE,
    TYPE_INTERVENTION,

    IFF(
        HEURES_COMPTEUR >= 0,
        HEURES_COMPTEUR,
        NULL
    ),

    TEMPS_MO_H,
    TAUX_HORAIRE_HT,
    MONTANT_PIECES_HT,
    TECHNICIEN_ID,
    COMMENTAIRE_TECHNICIEN,
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER,
    RAW_LOADED_AT,
    CURRENT_TIMESTAMP(),
    $RUN_ID

FROM TMP_OR_CONTROLES

WHERE ARRAY_SIZE(ERREURS) = 0;


COMMIT;


-- ============================================================
-- 9. CONTRÔLES APRÈS PUBLICATION
-- ============================================================

SELECT
    COUNT(*) AS NOMBRE_OR,
    COUNT(DISTINCT OR_ID) AS IDENTIFIANTS_DISTINCTS,
    COUNT_IF(DATE_CLOTURE IS NULL) AS OR_NON_CLOTURES,
    COUNT_IF(
        COMMENTAIRE_TECHNICIEN IS NULL
    ) AS OR_SANS_COMMENTAIRE

FROM AGRIDOME_CORE.ATELIERS.ORDRES_REPARATION;


-- Doit retourner zéro ligne.

SELECT OR_ID, COUNT(*) AS OCCURRENCES
FROM AGRIDOME_CORE.ATELIERS.ORDRES_REPARATION
GROUP BY OR_ID
HAVING COUNT(*) > 1;


-- ECART doit être égal à zéro.

SELECT
    (
        SELECT COUNT(*)
        FROM TMP_OR_CONTROLES
        WHERE ARRAY_SIZE(ERREURS) = 0
    ) AS OR_ATTENDUS,

    (
        SELECT COUNT(*)
        FROM AGRIDOME_CORE.ATELIERS.ORDRES_REPARATION
    ) AS OR_CORE,

    OR_ATTENDUS - OR_CORE AS ECART;


-- ============================================================
-- 10. PREMIÈRE LECTURE DE L'ACTIVITÉ ATELIER
-- ============================================================
-- Valorisation indicative, pas un CA facturé :
-- le fichier ne contient ni facture ni statut de facturation.
-- ============================================================

SELECT
    YEAR(DATE_OUVERTURE) AS ANNEE,
    CONCESSION_ID,
    TYPE_INTERVENTION,
    COUNT(*) AS NOMBRE_OR,
    SUM(TEMPS_MO_H) AS TOTAL_HEURES_MO,

    SUM(
        ROUND(TEMPS_MO_H * TAUX_HORAIRE_HT, 2)
    ) AS VALORISATION_MO_HT,

    SUM(MONTANT_PIECES_HT) AS TOTAL_PIECES_HT

FROM AGRIDOME_CORE.ATELIERS.ORDRES_REPARATION

GROUP BY
    YEAR(DATE_OUVERTURE),
    CONCESSION_ID,
    TYPE_INTERVENTION

ORDER BY ANNEE, CONCESSION_ID, TYPE_INTERVENTION;


-- ============================================================
-- 11. BILAN AUDIT
-- ============================================================

SELECT
    SEVERITY,
    RULE_CODE,
    COUNT(*) AS NOMBRE_ANOMALIES

FROM AGRIDOME_CORE.AUDIT.DQ_ISSUES

WHERE RUN_ID = $RUN_ID
  AND SOURCE_TABLE = 'AGRIDOME_RAW.ATELIERS.ORDRES_REPARATION'

GROUP BY SEVERITY, RULE_CODE
ORDER BY SEVERITY, RULE_CODE;


-- ============================================================
-- FIN DU FICHIER
-- ============================================================
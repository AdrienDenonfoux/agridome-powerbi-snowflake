-- ============================================================
-- 22_mart_interventions.sql
-- ============================================================
-- SOURCE
--   AGRIDOME_CORE.ATELIERS.ORDRES_REPARATION
--
-- CIBLE
--   AGRIDOME_MART.ATELIERS.FACT_INTERVENTIONS
--
-- GRAIN
--   Une ligne par OR_ID.
--
-- PRINCIPES
--   Tous les types d'intervention sont conservés.
--   Dates d'ouverture et de clôture conservées séparément.
--   Pas de nouvelle correction des données CORE.
--   Pas de classification IA dans cette étape.
--   Pas de calcul de marge ou de CA facturé.
--
-- IMPORTANT
--   Reconstruction complète de la cible MART.
--   RAW et CORE restent inchangés.
--   Même session pour les temporaires et $RUN_ID.
-- ============================================================


-- ============================================================
-- 0. CONTEXTE
-- ============================================================

USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;

USE DATABASE AGRIDOME_MART;

CREATE SCHEMA IF NOT EXISTS AGRIDOME_MART.ATELIERS;

USE SCHEMA ATELIERS;

SET RUN_ID = (SELECT UUID_STRING());


-- ============================================================
-- 1. VÉRIFIER LES PRÉREQUIS
-- ============================================================

SELECT
    'CORE_OR' AS OBJET,
    COUNT(*) AS NOMBRE_LIGNES
FROM AGRIDOME_CORE.ATELIERS.ORDRES_REPARATION

UNION ALL

SELECT 'DIM_DATE', COUNT(*)
FROM AGRIDOME_MART.DIMENSIONS.DIM_DATE

UNION ALL

SELECT 'DIM_MACHINE', COUNT(*)
FROM AGRIDOME_MART.DIMENSIONS.DIM_MACHINE

UNION ALL

SELECT 'DIM_MODELE', COUNT(*)
FROM AGRIDOME_MART.DIMENSIONS.DIM_MODELE

UNION ALL

SELECT 'DIM_CONCESSION', COUNT(*)
FROM AGRIDOME_MART.DIMENSIONS.DIM_CONCESSION;


-- ============================================================
-- 2. FIGER LA SOURCE
-- ============================================================
-- Aucune jointure : aucune multiplication des OR.
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_FI_SOURCE AS

SELECT
    OR_ID,
    NUMERO_SERIE,
    CLIENT_ID,
    CONCESSION_ID,
    TECHNICIEN_ID,

    DATE_OUVERTURE,
    DATE_CLOTURE,
    TYPE_INTERVENTION,

    HEURES_COMPTEUR,
    TEMPS_MO_H,
    TAUX_HORAIRE_HT,
    MONTANT_PIECES_HT,
    COMMENTAIRE_TECHNICIEN,

    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER,
    RUN_ID AS CORE_RUN_ID

FROM AGRIDOME_CORE.ATELIERS.ORDRES_REPARATION;


-- ============================================================
-- 3. CONTRÔLER CORE
-- ============================================================
-- Ces requêtes doivent retourner zéro ligne.
-- En cas d'anomalie, arrêter et corriger l'amont.
-- ============================================================

SELECT
    OR_ID,
    COUNT(*) AS OCCURRENCES

FROM TMP_FI_SOURCE

GROUP BY OR_ID

HAVING OR_ID IS NULL
    OR COUNT(*) > 1;


SELECT
    OR_ID,
    DATE_OUVERTURE,
    DATE_CLOTURE,
    TEMPS_MO_H,
    TAUX_HORAIRE_HT,
    MONTANT_PIECES_HT

FROM TMP_FI_SOURCE

WHERE NUMERO_SERIE IS NULL
   OR CLIENT_ID IS NULL
   OR CONCESSION_ID IS NULL
   OR TECHNICIEN_ID IS NULL
   OR DATE_OUVERTURE IS NULL
   OR DATE_CLOTURE < DATE_OUVERTURE
   OR TYPE_INTERVENTION IS NULL
   OR TEMPS_MO_H IS NULL
   OR TEMPS_MO_H <= 0
   OR TAUX_HORAIRE_HT IS NULL
   OR TAUX_HORAIRE_HT < 0
   OR MONTANT_PIECES_HT IS NULL
   OR MONTANT_PIECES_HT < 0;


-- ============================================================
-- 4. CONTRÔLER L'UNICITÉ DES DIMENSIONS
-- ============================================================
-- Chaque requête doit retourner zéro ligne.
-- ============================================================

SELECT DATE_JOUR, COUNT(*) AS OCCURRENCES
FROM AGRIDOME_MART.DIMENSIONS.DIM_DATE
GROUP BY DATE_JOUR
HAVING DATE_JOUR IS NULL OR COUNT(*) > 1;


SELECT NUMERO_SERIE, COUNT(*) AS OCCURRENCES
FROM AGRIDOME_MART.DIMENSIONS.DIM_MACHINE
GROUP BY NUMERO_SERIE
HAVING NUMERO_SERIE IS NULL OR COUNT(*) > 1;


SELECT MODELE_ID, COUNT(*) AS OCCURRENCES
FROM AGRIDOME_MART.DIMENSIONS.DIM_MODELE
GROUP BY MODELE_ID
HAVING MODELE_ID IS NULL OR COUNT(*) > 1;


SELECT CONCESSION_ID, COUNT(*) AS OCCURRENCES
FROM AGRIDOME_MART.DIMENSIONS.DIM_CONCESSION
GROUP BY CONCESSION_ID
HAVING CONCESSION_ID IS NULL OR COUNT(*) > 1;


-- ============================================================
-- 5. CONTRÔLER LES RELATIONS
-- ============================================================
-- Doit retourner zéro ligne.
--
-- Les dates d'ouverture et de clôture doivent être couvertes
-- par DIM_DATE. Une clôture absente reste autorisée.
--
-- La concession utilisée est celle de l'intervention,
-- pas celle du rattachement courant de la machine.
-- ============================================================

SELECT
    o.OR_ID,
    o.NUMERO_SERIE,
    o.CONCESSION_ID,
    o.DATE_OUVERTURE,
    o.DATE_CLOTURE

FROM TMP_FI_SOURCE o

WHERE NOT EXISTS (
    SELECT 1
    FROM AGRIDOME_MART.DIMENSIONS.DIM_MACHINE m
    WHERE m.NUMERO_SERIE = o.NUMERO_SERIE
)

OR NOT EXISTS (
    SELECT 1
    FROM AGRIDOME_MART.DIMENSIONS.DIM_CONCESSION c
    WHERE c.CONCESSION_ID = o.CONCESSION_ID
)

OR NOT EXISTS (
    SELECT 1
    FROM AGRIDOME_MART.DIMENSIONS.DIM_DATE d
    WHERE d.DATE_JOUR = o.DATE_OUVERTURE
)

OR (
    o.DATE_CLOTURE IS NOT NULL

    AND NOT EXISTS (
        SELECT 1
        FROM AGRIDOME_MART.DIMENSIONS.DIM_DATE d
        WHERE d.DATE_JOUR = o.DATE_CLOTURE
    )
);


-- Vérifier le lien machine -> modèle pour l'analyse finale.
-- Doit retourner zéro ligne.

SELECT
    m.NUMERO_SERIE,
    m.MODELE_ID

FROM AGRIDOME_MART.DIMENSIONS.DIM_MACHINE m

WHERE NOT EXISTS (
    SELECT 1
    FROM AGRIDOME_MART.DIMENSIONS.DIM_MODELE mo
    WHERE mo.MODELE_ID = m.MODELE_ID
);


-- ============================================================
-- 6. PRÉPARER LES INDICATEURS
-- ============================================================
-- Délai :
--   NULL pour un OR sans clôture.
--   Zéro si ouverture et clôture le même jour.
--
-- Valorisation MO :
--   arrondie à deux décimales par OR.
--
-- Le commentaire reste dans CORE :
--   on garde ici un indicateur de disponibilité.
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_FI_FINAL AS

WITH CALCULS AS (
    SELECT
        OR_ID,
        NUMERO_SERIE,
        CLIENT_ID,
        CONCESSION_ID,
        TECHNICIEN_ID,

        DATE_OUVERTURE,
        DATE_CLOTURE,
        TYPE_INTERVENTION,

        HEURES_COMPTEUR,
        TEMPS_MO_H,
        TAUX_HORAIRE_HT,
        MONTANT_PIECES_HT,

        1::NUMBER(1, 0) AS NB_INTERVENTIONS,

        IFF(
            DATE_CLOTURE IS NOT NULL, 1, 0
        )::NUMBER(1, 0) AS NB_INTERVENTIONS_CLOTUREES,

        IFF(
            DATE_CLOTURE IS NULL, 1, 0
        )::NUMBER(1, 0) AS NB_INTERVENTIONS_NON_CLOTUREES,

        DATEDIFF(
            'DAY',
            DATE_OUVERTURE,
            DATE_CLOTURE
        ) AS DELAI_CLOTURE_JOURS,

        ROUND(
            TEMPS_MO_H * TAUX_HORAIRE_HT,
            2
        ) AS VALORISATION_MO_HT,

        NULLIF(
            TRIM(COMMENTAIRE_TECHNICIEN),
            ''
        ) IS NOT NULL AS COMMENTAIRE_DISPONIBLE,

        SOURCE_FILENAME,
        SOURCE_ROW_NUMBER,
        CORE_RUN_ID

    FROM TMP_FI_SOURCE
)

SELECT
    c.*,

    VALORISATION_MO_HT
        + MONTANT_PIECES_HT AS VALORISATION_TOTALE_HT,

    CURRENT_TIMESTAMP() AS TRANSFORMED_AT,
    $RUN_ID::VARCHAR AS RUN_ID

FROM CALCULS c;


-- ============================================================
-- 7. BILAN AVANT PUBLICATION
-- ============================================================

SELECT
    TYPE_INTERVENTION,
    COUNT(*) AS NOMBRE_OR,
    SUM(TEMPS_MO_H) AS HEURES_MO,
    SUM(VALORISATION_MO_HT) AS VALORISATION_MO_HT,
    SUM(MONTANT_PIECES_HT) AS MONTANT_PIECES_HT,
    SUM(VALORISATION_TOTALE_HT) AS VALORISATION_TOTALE_HT

FROM TMP_FI_FINAL

GROUP BY TYPE_INTERVENTION

ORDER BY TYPE_INTERVENTION;


-- Les deux écarts doivent être égaux à zéro.

SELECT
    COUNT(*) AS NOMBRE_OR,

    SUM(
        NB_INTERVENTIONS_CLOTUREES
        + NB_INTERVENTIONS_NON_CLOTUREES
    ) AS OR_REPARTIS,

    NOMBRE_OR - OR_REPARTIS AS ECART_REPARTITION,

    SUM(VALORISATION_TOTALE_HT)
        - SUM(VALORISATION_MO_HT)
        - SUM(MONTANT_PIECES_HT) AS ECART_VALORISATION

FROM TMP_FI_FINAL;


-- ============================================================
-- POINT D'ARRÊT MANUEL
-- ============================================================
-- Vérifier :
--   - source et dimensions non vides ;
--   - aucun OR_ID absent ou répété ;
--   - aucun montant ou délai invalide ;
--   - aucune relation manquante ;
--   - écarts du bilan égaux à zéro.
--
-- Aucun nouveau rejet silencieux dans MART.
-- ============================================================


-- ============================================================
-- 8. TABLE PERMANENTE CIBLE
-- ============================================================
-- DDL avant la transaction.
-- ============================================================

CREATE TABLE IF NOT EXISTS
    AGRIDOME_MART.ATELIERS.FACT_INTERVENTIONS
    LIKE TMP_FI_FINAL;


-- ============================================================
-- 9. PUBLICATION TRANSACTIONNELLE
-- ============================================================
-- En cas d'erreur : ROLLBACK;
-- Ne pas exécuter COMMIT après une erreur.
-- ============================================================

BEGIN TRANSACTION;


DELETE FROM AGRIDOME_MART.ATELIERS.FACT_INTERVENTIONS;


INSERT INTO AGRIDOME_MART.ATELIERS.FACT_INTERVENTIONS (
    OR_ID,
    NUMERO_SERIE,
    CLIENT_ID,
    CONCESSION_ID,
    TECHNICIEN_ID,

    DATE_OUVERTURE,
    DATE_CLOTURE,
    TYPE_INTERVENTION,

    HEURES_COMPTEUR,
    TEMPS_MO_H,
    TAUX_HORAIRE_HT,
    MONTANT_PIECES_HT,

    NB_INTERVENTIONS,
    NB_INTERVENTIONS_CLOTUREES,
    NB_INTERVENTIONS_NON_CLOTUREES,

    DELAI_CLOTURE_JOURS,
    VALORISATION_MO_HT,
    COMMENTAIRE_DISPONIBLE,

    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER,
    CORE_RUN_ID,

    VALORISATION_TOTALE_HT,
    TRANSFORMED_AT,
    RUN_ID
)

SELECT
    OR_ID,
    NUMERO_SERIE,
    CLIENT_ID,
    CONCESSION_ID,
    TECHNICIEN_ID,

    DATE_OUVERTURE,
    DATE_CLOTURE,
    TYPE_INTERVENTION,

    HEURES_COMPTEUR,
    TEMPS_MO_H,
    TAUX_HORAIRE_HT,
    MONTANT_PIECES_HT,

    NB_INTERVENTIONS,
    NB_INTERVENTIONS_CLOTUREES,
    NB_INTERVENTIONS_NON_CLOTUREES,

    DELAI_CLOTURE_JOURS,
    VALORISATION_MO_HT,
    COMMENTAIRE_DISPONIBLE,

    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER,
    CORE_RUN_ID,

    VALORISATION_TOTALE_HT,
    TRANSFORMED_AT,
    RUN_ID

FROM TMP_FI_FINAL;


-- ============================================================
-- 10. CONTRÔLES DANS LA TRANSACTION
-- ============================================================
-- Les trois écarts doivent être égaux à zéro.
-- ============================================================

SELECT
    (
        SELECT COUNT(*)
        FROM TMP_FI_FINAL
    ) - (
        SELECT COUNT(*)
        FROM AGRIDOME_MART.ATELIERS.FACT_INTERVENTIONS
    ) AS ECART_LIGNES,

    (
        SELECT COALESCE(SUM(TEMPS_MO_H), 0)
        FROM TMP_FI_FINAL
    ) - (
        SELECT COALESCE(SUM(TEMPS_MO_H), 0)
        FROM AGRIDOME_MART.ATELIERS.FACT_INTERVENTIONS
    ) AS ECART_HEURES_MO,

    (
        SELECT COALESCE(SUM(VALORISATION_TOTALE_HT), 0)
        FROM TMP_FI_FINAL
    ) - (
        SELECT COALESCE(SUM(VALORISATION_TOTALE_HT), 0)
        FROM AGRIDOME_MART.ATELIERS.FACT_INTERVENTIONS
    ) AS ECART_VALORISATION;


-- Doit retourner zéro ligne.

SELECT
    OR_ID,
    COUNT(*) AS OCCURRENCES

FROM AGRIDOME_MART.ATELIERS.FACT_INTERVENTIONS

GROUP BY OR_ID

HAVING COUNT(*) > 1;


-- ============================================================
-- POINT D'ARRÊT : VALIDER OU ANNULER
-- ============================================================
-- Exécuter UNE SEULE commande :
--
-- COMMIT;
--
-- OU :
--
-- ROLLBACK;
--
-- Fermer la transaction avant de poursuivre.
-- ============================================================


-- ============================================================
-- 11. ACTIVITÉ PAR MOIS D'OUVERTURE ET CONCESSION
-- ============================================================
-- Les heures et valorisations sont rattachées ici
-- au mois d'ouverture de l'OR, pas au mois de travail réel
-- ni au mois de facturation.
--
-- Le délai moyen exclut les OR non clôturés car leur délai
-- est NULL.
-- ============================================================

SELECT
    d.ANNEE_MOIS,
    c.NOM_CONCESSION,

    SUM(f.NB_INTERVENTIONS) AS NOMBRE_OR,

    SUM(
        f.NB_INTERVENTIONS_CLOTUREES
    ) AS NOMBRE_OR_CLOTURES,

    SUM(
        f.NB_INTERVENTIONS_NON_CLOTUREES
    ) AS NOMBRE_OR_NON_CLOTURES,

    SUM(f.TEMPS_MO_H) AS HEURES_MO,

    SUM(
        f.VALORISATION_TOTALE_HT
    ) AS VALORISATION_TOTALE_HT,

    ROUND(
        AVG(f.DELAI_CLOTURE_JOURS),
        2
    ) AS DELAI_MOYEN_CLOTURE_JOURS

FROM AGRIDOME_MART.ATELIERS.FACT_INTERVENTIONS f

JOIN AGRIDOME_MART.DIMENSIONS.DIM_DATE d
    ON f.DATE_OUVERTURE = d.DATE_JOUR

JOIN AGRIDOME_MART.DIMENSIONS.DIM_CONCESSION c
    ON f.CONCESSION_ID = c.CONCESSION_ID

GROUP BY
    d.ANNEE_MOIS,
    c.NOM_CONCESSION

ORDER BY
    d.ANNEE_MOIS,
    c.NOM_CONCESSION;


-- ============================================================
-- 12. INTERVENTIONS PAR MARQUE ET TYPE
-- ============================================================
-- Le lien avec le modèle utilise la fiche machine courante.
-- ============================================================

SELECT
    mo.MARQUE,
    f.TYPE_INTERVENTION,

    COUNT(
        DISTINCT f.NUMERO_SERIE
    ) AS MACHINES_CONCERNEES,

    SUM(
        f.NB_INTERVENTIONS
    ) AS NOMBRE_INTERVENTIONS,

    SUM(
        f.TEMPS_MO_H
    ) AS HEURES_MO,

    SUM(
        f.VALORISATION_TOTALE_HT
    ) AS VALORISATION_TOTALE_HT

FROM AGRIDOME_MART.ATELIERS.FACT_INTERVENTIONS f

JOIN AGRIDOME_MART.DIMENSIONS.DIM_MACHINE m
    ON f.NUMERO_SERIE = m.NUMERO_SERIE

JOIN AGRIDOME_MART.DIMENSIONS.DIM_MODELE mo
    ON m.MODELE_ID = mo.MODELE_ID

GROUP BY
    mo.MARQUE,
    f.TYPE_INTERVENTION

ORDER BY
    mo.MARQUE,
    f.TYPE_INTERVENTION;


-- ============================================================
-- FIN DU FICHIER
-- ============================================================
-- ============================================================
-- 20_mart_dimensions.sql
-- ============================================================
-- OBJECTIF
--   Construire les premières dimensions MART.
--
-- CIBLES
--   AGRIDOME_MART.DIMENSIONS.DIM_DATE
--   AGRIDOME_MART.DIMENSIONS.DIM_MACHINE
--   AGRIDOME_MART.DIMENSIONS.DIM_MODELE
--   AGRIDOME_MART.DIMENSIONS.DIM_CONCESSION
--
-- CHOIX DE CETTE VERSION
--   Clés métier conservées.
--   Reconstruction complète.
--   Attributs courants, sans historisation SCD2.
--   Pas de modification de RAW ni de CORE.
--   Pas d'automatisation.
--
-- CALENDRIER
--   Du 01/01/2021 au 31/12/2026.
--   Inclut les jours sans activité.
-- ============================================================


-- ============================================================
-- 0. CONTEXTE
-- ============================================================

USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;

USE DATABASE AGRIDOME_MART;

CREATE SCHEMA IF NOT EXISTS AGRIDOME_MART.DIMENSIONS;

USE SCHEMA DIMENSIONS;

SET RUN_ID = (SELECT UUID_STRING());


-- ============================================================
-- 1. VÉRIFIER LES STRUCTURES SOURCES
-- ============================================================
-- Colonnes utilisées :
--
-- PARC :
--   NUMERO_SERIE, MODELE_ID, CLIENT_ID, CONCESSION_ID,
--   ANNEE_FABRICATION, DATE_MISE_EN_SERVICE,
--   CONNECTE, ORIGINE
--
-- MODELES :
--   MODELE_ID, MARQUE, MODELE, CATEGORIE, DISTRIBUTION
--
-- CONCESSIONS :
--   CONCESSION_ID, NOM, COMMUNE, CODE_POSTAL, DEPARTEMENT
-- ============================================================

DESCRIBE TABLE AGRIDOME_CORE.PARC.PARC_MACHINES;

DESCRIBE TABLE AGRIDOME_CORE.CATALOGUE.MODELES_MACHINES;

DESCRIBE TABLE AGRIDOME_CORE.REFERENTIELS.CONCESSIONS;


SELECT
    'CORE_PARC' AS OBJET,
    COUNT(*) AS NOMBRE_LIGNES
FROM AGRIDOME_CORE.PARC.PARC_MACHINES

UNION ALL

SELECT 'CORE_MODELES', COUNT(*)
FROM AGRIDOME_CORE.CATALOGUE.MODELES_MACHINES

UNION ALL

SELECT 'CORE_CONCESSIONS', COUNT(*)
FROM AGRIDOME_CORE.REFERENTIELS.CONCESSIONS;


-- ============================================================
-- 2. PRÉPARER DIM_DATE
-- ============================================================
-- ROW_NUMBER produit des décalages continus à partir de zéro.
-- 3000 jours couvrent la période choisie.
--
-- DAYOFWEEKISO :
--   lundi = 1
--   dimanche = 7
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_DIM_DATE AS

WITH DATES AS (
    SELECT
        DATEADD(
            'DAY',
            ROW_NUMBER() OVER (ORDER BY SEQ4()) - 1,
            '2021-01-01'::DATE
        )::DATE AS DATE_JOUR

    FROM TABLE(GENERATOR(ROWCOUNT => 3000))
)

SELECT
    DATE_JOUR,

    TO_NUMBER(
        TO_CHAR(DATE_JOUR, 'YYYYMMDD')
    ) AS DATE_ID,

    YEAR(DATE_JOUR) AS ANNEE,
    QUARTER(DATE_JOUR) AS TRIMESTRE,
    MONTH(DATE_JOUR) AS MOIS,

    TO_CHAR(DATE_JOUR, 'YYYY-MM') AS ANNEE_MOIS,

    DAYOFMONTH(DATE_JOUR) AS JOUR_DU_MOIS,
    DAYOFWEEKISO(DATE_JOUR) AS JOUR_SEMAINE_ISO,

    DAYOFWEEKISO(DATE_JOUR) IN (6, 7) AS EST_WEEKEND,

    DATE_TRUNC('MONTH', DATE_JOUR)::DATE AS DEBUT_MOIS,
    LAST_DAY(DATE_JOUR, 'MONTH') AS FIN_MOIS,

    CURRENT_TIMESTAMP() AS TRANSFORMED_AT,
    $RUN_ID::VARCHAR AS RUN_ID

FROM DATES

WHERE DATE_JOUR <= '2026-12-31'::DATE;


-- ============================================================
-- 3. PRÉPARER DIM_MACHINE
-- ============================================================
-- Une ligne par machine.
-- Les rattachements sont ceux du parc CORE actuel.
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_DIM_MACHINE AS

SELECT
    NUMERO_SERIE,
    MODELE_ID,
    CLIENT_ID,
    CONCESSION_ID,
    ANNEE_FABRICATION,
    DATE_MISE_EN_SERVICE,
    CONNECTE,
    ORIGINE,

    CURRENT_TIMESTAMP() AS TRANSFORMED_AT,
    $RUN_ID::VARCHAR AS RUN_ID

FROM AGRIDOME_CORE.PARC.PARC_MACHINES;


-- ============================================================
-- 4. PRÉPARER DIM_MODELE
-- ============================================================
-- Aucun prix actuel n'est utilisé pour recalculer
-- les montants des ventes historiques.
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_DIM_MODELE AS

SELECT
    MODELE_ID,
    MARQUE,
    MODELE,
    CATEGORIE,
    DISTRIBUTION,

    CURRENT_TIMESTAMP() AS TRANSFORMED_AT,
    $RUN_ID::VARCHAR AS RUN_ID

FROM AGRIDOME_CORE.CATALOGUE.MODELES_MACHINES;


-- ============================================================
-- 5. PRÉPARER DIM_CONCESSION
-- ============================================================
-- Le code postal reste une chaîne.
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_DIM_CONCESSION AS

SELECT
    CONCESSION_ID,
    NOM AS NOM_CONCESSION,
    COMMUNE,
    CODE_POSTAL,
    DEPARTEMENT,

    CURRENT_TIMESTAMP() AS TRANSFORMED_AT,
    $RUN_ID::VARCHAR AS RUN_ID

FROM AGRIDOME_CORE.REFERENTIELS.CONCESSIONS;


-- ============================================================
-- 6. CONTRÔLER LES CLÉS
-- ============================================================
-- Chaque requête doit retourner zéro ligne.
-- Ne pas dédoublonner arbitrairement dans MART :
-- une anomalie doit être corrigée dans CORE.
-- ============================================================

SELECT DATE_JOUR, COUNT(*) AS OCCURRENCES
FROM TMP_DIM_DATE
GROUP BY DATE_JOUR
HAVING DATE_JOUR IS NULL OR COUNT(*) > 1;


SELECT NUMERO_SERIE, COUNT(*) AS OCCURRENCES
FROM TMP_DIM_MACHINE
GROUP BY NUMERO_SERIE
HAVING NUMERO_SERIE IS NULL OR COUNT(*) > 1;


SELECT MODELE_ID, COUNT(*) AS OCCURRENCES
FROM TMP_DIM_MODELE
GROUP BY MODELE_ID
HAVING MODELE_ID IS NULL OR COUNT(*) > 1;


SELECT CONCESSION_ID, COUNT(*) AS OCCURRENCES
FROM TMP_DIM_CONCESSION
GROUP BY CONCESSION_ID
HAVING CONCESSION_ID IS NULL OR COUNT(*) > 1;


-- ============================================================
-- 7. CONTRÔLER LES RELATIONS ENTRE DIMENSIONS
-- ============================================================
-- Doit retourner zéro ligne.
-- ============================================================

SELECT
    m.NUMERO_SERIE,
    m.MODELE_ID,
    m.CONCESSION_ID

FROM TMP_DIM_MACHINE m

WHERE NOT EXISTS (
    SELECT 1
    FROM TMP_DIM_MODELE mo
    WHERE mo.MODELE_ID = m.MODELE_ID
)

OR NOT EXISTS (
    SELECT 1
    FROM TMP_DIM_CONCESSION c
    WHERE c.CONCESSION_ID = m.CONCESSION_ID
);


-- ============================================================
-- 8. CONTRÔLER LA COUVERTURE DE LA TABLE DE FAITS
-- ============================================================
-- Prérequis :
--   fichier 19 publié.
--
-- Doit retourner zéro ligne.
-- Une date hors période impose d'étendre DIM_DATE.
-- ============================================================

SELECT
    f.NUMERO_SERIE,
    f.DATE_JOUR_UTC

FROM AGRIDOME_MART.TELEMETRIE.FACT_TELEMETRIE_JOUR f

WHERE NOT EXISTS (
    SELECT 1
    FROM TMP_DIM_MACHINE m
    WHERE m.NUMERO_SERIE = f.NUMERO_SERIE
)

OR NOT EXISTS (
    SELECT 1
    FROM TMP_DIM_DATE d
    WHERE d.DATE_JOUR = f.DATE_JOUR_UTC
);


-- Bilan des dimensions préparées.

SELECT 'DIM_DATE' AS OBJET, COUNT(*) AS NOMBRE_LIGNES
FROM TMP_DIM_DATE

UNION ALL

SELECT 'DIM_MACHINE', COUNT(*)
FROM TMP_DIM_MACHINE

UNION ALL

SELECT 'DIM_MODELE', COUNT(*)
FROM TMP_DIM_MODELE

UNION ALL

SELECT 'DIM_CONCESSION', COUNT(*)
FROM TMP_DIM_CONCESSION;


-- ============================================================
-- POINT D'ARRÊT MANUEL
-- ============================================================
-- Avant publication :
--   - dimensions non vides ;
--   - aucune clé absente ni répétée ;
--   - aucune relation manquante ;
--   - calendrier couvrant toutes les dates de la télémétrie ;
--   - fichier 19 effectivement publié.
-- ============================================================


-- ============================================================
-- 9. CRÉER LES TABLES PERMANENTES
-- ============================================================
-- LIKE reprend les structures, sans copier les lignes.
-- Les cibles sont permanentes :
-- aucun mot-clé TEMPORARY ou TRANSIENT sur ces créations.
--
-- Si une cible existe déjà avec une autre structure,
-- ne pas poursuivre sans vérifier sa compatibilité.
--
-- Toutes les opérations DDL sont placées AVANT la transaction.
-- ============================================================

CREATE TABLE IF NOT EXISTS
    AGRIDOME_MART.DIMENSIONS.DIM_DATE
    LIKE TMP_DIM_DATE;

CREATE TABLE IF NOT EXISTS
    AGRIDOME_MART.DIMENSIONS.DIM_MACHINE
    LIKE TMP_DIM_MACHINE;

CREATE TABLE IF NOT EXISTS
    AGRIDOME_MART.DIMENSIONS.DIM_MODELE
    LIKE TMP_DIM_MODELE;

CREATE TABLE IF NOT EXISTS
    AGRIDOME_MART.DIMENSIONS.DIM_CONCESSION
    LIKE TMP_DIM_CONCESSION;


-- ============================================================
-- 10. PUBLICATION TRANSACTIONNELLE
-- ============================================================
-- Les quatre dimensions sont publiées ensemble.
-- En cas d'erreur : ROLLBACK;
-- ============================================================

BEGIN TRANSACTION;


DELETE FROM AGRIDOME_MART.DIMENSIONS.DIM_DATE;
DELETE FROM AGRIDOME_MART.DIMENSIONS.DIM_MACHINE;
DELETE FROM AGRIDOME_MART.DIMENSIONS.DIM_MODELE;
DELETE FROM AGRIDOME_MART.DIMENSIONS.DIM_CONCESSION;


INSERT INTO AGRIDOME_MART.DIMENSIONS.DIM_DATE (
    DATE_JOUR, DATE_ID, ANNEE, TRIMESTRE, MOIS,
    ANNEE_MOIS, JOUR_DU_MOIS, JOUR_SEMAINE_ISO,
    EST_WEEKEND, DEBUT_MOIS, FIN_MOIS,
    TRANSFORMED_AT, RUN_ID
)
SELECT
    DATE_JOUR, DATE_ID, ANNEE, TRIMESTRE, MOIS,
    ANNEE_MOIS, JOUR_DU_MOIS, JOUR_SEMAINE_ISO,
    EST_WEEKEND, DEBUT_MOIS, FIN_MOIS,
    TRANSFORMED_AT, RUN_ID
FROM TMP_DIM_DATE;


INSERT INTO AGRIDOME_MART.DIMENSIONS.DIM_MACHINE (
    NUMERO_SERIE, MODELE_ID, CLIENT_ID, CONCESSION_ID,
    ANNEE_FABRICATION, DATE_MISE_EN_SERVICE,
    CONNECTE, ORIGINE, TRANSFORMED_AT, RUN_ID
)
SELECT
    NUMERO_SERIE, MODELE_ID, CLIENT_ID, CONCESSION_ID,
    ANNEE_FABRICATION, DATE_MISE_EN_SERVICE,
    CONNECTE, ORIGINE, TRANSFORMED_AT, RUN_ID
FROM TMP_DIM_MACHINE;


INSERT INTO AGRIDOME_MART.DIMENSIONS.DIM_MODELE (
    MODELE_ID, MARQUE, MODELE, CATEGORIE, DISTRIBUTION,
    TRANSFORMED_AT, RUN_ID
)
SELECT
    MODELE_ID, MARQUE, MODELE, CATEGORIE, DISTRIBUTION,
    TRANSFORMED_AT, RUN_ID
FROM TMP_DIM_MODELE;


INSERT INTO AGRIDOME_MART.DIMENSIONS.DIM_CONCESSION (
    CONCESSION_ID, NOM_CONCESSION, COMMUNE,
    CODE_POSTAL, DEPARTEMENT, TRANSFORMED_AT, RUN_ID
)
SELECT
    CONCESSION_ID, NOM_CONCESSION, COMMUNE,
    CODE_POSTAL, DEPARTEMENT, TRANSFORMED_AT, RUN_ID
FROM TMP_DIM_CONCESSION;


-- ============================================================
-- 11. CONTRÔLER LES VOLUMES DANS LA TRANSACTION
-- ============================================================
-- Les quatre écarts doivent être égaux à zéro.
-- ============================================================

SELECT
    'DIM_DATE' AS OBJET,
    (SELECT COUNT(*) FROM TMP_DIM_DATE)
    - (SELECT COUNT(*)
       FROM AGRIDOME_MART.DIMENSIONS.DIM_DATE) AS ECART

UNION ALL

SELECT
    'DIM_MACHINE',
    (SELECT COUNT(*) FROM TMP_DIM_MACHINE)
    - (SELECT COUNT(*)
       FROM AGRIDOME_MART.DIMENSIONS.DIM_MACHINE)

UNION ALL

SELECT
    'DIM_MODELE',
    (SELECT COUNT(*) FROM TMP_DIM_MODELE)
    - (SELECT COUNT(*)
       FROM AGRIDOME_MART.DIMENSIONS.DIM_MODELE)

UNION ALL

SELECT
    'DIM_CONCESSION',
    (SELECT COUNT(*) FROM TMP_DIM_CONCESSION)
    - (SELECT COUNT(*)
       FROM AGRIDOME_MART.DIMENSIONS.DIM_CONCESSION);


-- ============================================================
-- POINT D'ARRÊT : VALIDER OU ANNULER
-- ============================================================
-- Exécuter UNE SEULE commande :
--
-- COMMIT;
--
-- OU, en cas de problème :
--
-- ROLLBACK;
--
-- Fermer la transaction avant de poursuivre.
-- ============================================================


-- ============================================================
-- 12. PREMIÈRE ANALYSE ENRICHIE
-- ============================================================
-- Moyenne de toutes les mesures de température du groupe.
-- Pas une moyenne simple des moyennes journalières.
--
-- Concession = rattachement actuel du parc.
-- ============================================================

SELECT
    d.ANNEE_MOIS,
    c.NOM_CONCESSION,
    mo.MARQUE,

    COUNT(
        DISTINCT f.NUMERO_SERIE
    ) AS MACHINES_AVEC_MESSAGES,

    SUM(
        f.NB_MESSAGES
    ) AS NOMBRE_MESSAGES,

    ROUND(
        SUM(f.SOMME_TEMP_LIQUIDE_C)
        / NULLIF(SUM(f.NB_MESURES_TEMPERATURE), 0),
        2
    ) AS TEMPERATURE_MOYENNE_C,

    MAX(
        f.TEMP_LIQUIDE_MAX_C
    ) AS TEMPERATURE_MAX_C

FROM AGRIDOME_MART.TELEMETRIE.FACT_TELEMETRIE_JOUR f

JOIN AGRIDOME_MART.DIMENSIONS.DIM_DATE d
    ON f.DATE_JOUR_UTC = d.DATE_JOUR

JOIN AGRIDOME_MART.DIMENSIONS.DIM_MACHINE m
    ON f.NUMERO_SERIE = m.NUMERO_SERIE

JOIN AGRIDOME_MART.DIMENSIONS.DIM_MODELE mo
    ON m.MODELE_ID = mo.MODELE_ID

JOIN AGRIDOME_MART.DIMENSIONS.DIM_CONCESSION c
    ON m.CONCESSION_ID = c.CONCESSION_ID

GROUP BY
    d.ANNEE_MOIS,
    c.NOM_CONCESSION,
    mo.MARQUE

ORDER BY
    d.ANNEE_MOIS,
    c.NOM_CONCESSION,
    mo.MARQUE;


-- ============================================================
-- FIN DU FICHIER
-- ============================================================
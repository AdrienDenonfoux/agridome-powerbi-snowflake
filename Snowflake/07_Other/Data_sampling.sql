-- ============================================================
-- sampling.sql
-- Comparer l’échantillonnage par ligne et par bloc.
-- ============================================================
-- PRÉREQUIS
-- - Rôle autorisé à créer une base ; accès à WH_LOAD.
-- - Lecture de SNOWFLAKE_SAMPLE_DATA.TPCDS_SF10TCL.CUSTOMER_ADDRESS.
-- - Nom AGRIDOME_SAMPLING_LAB disponible.
--
-- EXÉCUTER PAR BLOCS : PAS TOUT LE FICHIER EN UNE FOIS.
-- A : préparer le laboratoire et une vue SAMPLE ROW à 1 %.
-- B : figer un tirage pour calculer une répartition stable.
-- C : comparer SAMPLE SYSTEM à 1 % et à 10 % avec SEED.
-- D : exemple facultatif de taille fixe et nettoyage.
-- Aucun changement des données sources ou du pipeline AgriDôme.
-- ATTENTION : SAMPLE ROW peut lire beaucoup de données même à 1 %.
-- Les commandes DDL sont à exécuter hors transaction métier ouverte.
-- ============================================================

-- ============================================================
-- BLOC A : créer le laboratoire et la vue d’échantillonnage.
-- ============================================================
USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;
-- Sans OR REPLACE : arrêter si la base existe déjà.
CREATE TRANSIENT DATABASE AGRIDOME_SAMPLING_LAB;
USE SCHEMA AGRIDOME_SAMPLING_LAB.PUBLIC;

-- ROW (1) : chaque ligne a une probabilité de 1 % d’être incluse.
-- Ce n’est ni une ligne, ni une garantie de taille exactement égale à 1 %.
-- La vue ne conserve pas un tirage : elle définit une requête.
CREATE VIEW ADDRESS_SAMPLE AS
SELECT *
FROM SNOWFLAKE_SAMPLE_DATA.TPCDS_SF100TCL.CUSTOMER_ADDRESS
SAMPLE ROW (1) SEED(27);
-- Ne pas supposer que deux lectures de la vue donnent le même tirage.
-- Une réutilisation de résultat en cache peut toutefois masquer la variation.

-- ============================================================
-- BLOC B : figer un tirage et calculer ses proportions.
-- ============================================================
-- La table conserve le résultat de cette lecture de la vue.
-- Relire la table ne refait pas le tirage ; aucune autre copie n’est requise.
CREATE TRANSIENT TABLE ADDRESS_SAMPLE_SNAPSHOT AS
SELECT * FROM AGRIDOME_SAMPLING_LAB.PUBLIC.ADDRESS_SAMPLE;

SELECT * FROM ADDRESS_SAMPLE_SNAPSHOT LIMIT 100;
SELECT COUNT(*) AS NB_LIGNES_ECHANTILLON FROM ADDRESS_SAMPLE_SNAPSHOT;

-- Dénominateur : total réel des lignes de l’échantillon figé.
-- On ne suppose pas un volume constant de 3 254 250 lignes.
-- Les catégories NULL sont conservées comme un groupe distinct.
WITH EFFECTIFS AS (
    SELECT CA_LOCATION_TYPE, COUNT(*) AS NB_ADRESSES
    FROM AGRIDOME_SAMPLING_LAB.PUBLIC.ADDRESS_SAMPLE_SNAPSHOT
    GROUP BY CA_LOCATION_TYPE
)
SELECT CA_LOCATION_TYPE, NB_ADRESSES,
       ROUND(100.0 * NB_ADRESSES / NULLIF(SUM(NB_ADRESSES) OVER (), 0), 2)
           AS PART_DANS_ECHANTILLON_PCT
FROM EFFECTIFS
ORDER BY NB_ADRESSES DESC;
-- Les parts non arrondies totalisent 100 % si l’échantillon n’est pas vide.
-- Cette répartition décrit le tirage, pas une représentativité certifiée.

-- ============================================================
-- BLOC C : échantillonner par blocs avec une graine.
-- ============================================================
-- SYSTEM / BLOCK choisit des blocs de stockage, pas chaque ligne.
-- Le nombre de lignes peut s’écarter sensiblement du pourcentage attendu.
-- Une même graine permet de répéter un tirage sur une table inchangée.
-- Ne pas traiter cette graine comme un archivage de l’échantillon.
CREATE TRANSIENT TABLE ADDRESS_SYSTEM_1 AS
SELECT *
FROM SNOWFLAKE_SAMPLE_DATA.TPCDS_SF100TCL.CUSTOMER_ADDRESS
SAMPLE SYSTEM (1) SEED (23);

-- ARRÊT : lancer ce deuxième tirage uniquement si souhaité.
-- 10 % peut retourner beaucoup plus de lignes et utiliser plus de stockage.
CREATE TRANSIENT TABLE ADDRESS_SYSTEM_10 AS
SELECT *
FROM SNOWFLAKE_SAMPLE_DATA.TPCDS_SF10TCL.CUSTOMER_ADDRESS
SAMPLE SYSTEM (10) SEED (23);

SELECT 'ROW_1' AS ECHANTILLON, COUNT(*) AS NB_LIGNES FROM ADDRESS_SAMPLE_SNAPSHOT
UNION ALL
SELECT 'SYSTEM_1', COUNT(*) FROM ADDRESS_SYSTEM_1
UNION ALL
SELECT 'SYSTEM_10', COUNT(*) FROM ADDRESS_SYSTEM_10;
-- SYSTEM est souvent plus rapide que ROW, mais peut présenter un biais
-- si les catégories ne sont pas réparties uniformément entre les blocs.

-- ============================================================
-- BLOC D : taille fixe et nettoyage facultatifs.
-- ============================================================
-- ROW (100 ROWS) demande 100 lignes, ou toute la table si elle en a moins.
-- Ne pas confondre avec ROW (100), qui inclut 100 % des lignes.
-- Pas de SEED ni de SYSTEM pour cette forme à taille fixe.
-- SELECT * FROM SNOWFLAKE_SAMPLE_DATA.TPCDS_SF10TCL.CUSTOMER_ADDRESS
-- SAMPLE ROW (100 ROWS);

-- ARRÊT : suppression facultative de la base du labo uniquement.
-- DROP DATABASE AGRIDOME_SAMPLING_LAB;
-- ============================================================
-- FIN DU FICHIER
-- ============================================================
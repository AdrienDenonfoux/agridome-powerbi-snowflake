-- ============================================================
-- zero_copy_cloning.sql
-- Cloner une table, un schéma et une base ; cloner un état historique.
-- ============================================================
-- PRÉREQUIS
-- - Rôle autorisé à créer des bases ; accès à WH_LOAD.
-- - Noms AGRIDOME_CLONE_LAB et AGRIDOME_CLONE_LAB_COPY disponibles.
-- - Garder la même session pour les tables temporaires et les Query IDs.
--
-- EXÉCUTER PAR BLOCS : PAS TOUT LE FICHIER EN UNE FOIS.
-- A : créer une source fictive et modifier seulement son clone.
-- B : cloner une table temporaire vers une cible transitoire.
-- C : cloner deux schémas puis la base de laboratoire.
-- D : cloner un état antérieur et l'état antérieur d'un clone.
-- E : nettoyage facultatif, laissé commenté.
-- Aucun objet RAW, CORE ou MART n'est modifié ou cloné.
-- ============================================================

-- ============================================================
-- BLOC A : créer le laboratoire et tester l'indépendance du clone.
-- ============================================================
USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;
-- ARRÊT si la base existe déjà : ne pas remplacer une base existante.
CREATE TRANSIENT DATABASE AGRIDOME_CLONE_LAB DATA_RETENTION_TIME_IN_DAYS = 1;
USE SCHEMA AGRIDOME_CLONE_LAB.PUBLIC;
CREATE TABLE CUSTOMERS (ID INT, FIRST_NAME STRING, LAST_NAME STRING, JOB STRING);
INSERT INTO CUSTOMERS VALUES (1,'Camille','Test','Technicien'), (2,'Morgan','Test','Commercial');
CREATE TABLE CUSTOMERS_CLONE CLONE CUSTOMERS;
SELECT ID,FIRST_NAME,LAST_NAME,JOB FROM CUSTOMERS_CLONE ORDER BY ID;
-- Au départ, le clone partage les micro-partitions de la source.
-- Les écritures peuvent ensuite créer du stockage propre au clone.
UPDATE CUSTOMERS_CLONE SET LAST_NAME = NULL;
SELECT 'SOURCE' AS OBJET, COUNT(LAST_NAME) AS NOMS_RENSEIGNES FROM CUSTOMERS
UNION ALL
SELECT 'CLONE', COUNT(LAST_NAME) FROM CUSTOMERS_CLONE;
-- Attendu : SOURCE = 2, CLONE = 0.

-- ============================================================
-- BLOC B : cloner une table temporaire dans la même session.
-- ============================================================
CREATE TEMPORARY TABLE TEMP_TABLE (ID INT);
INSERT INTO TEMP_TABLE VALUES (1),(2);
-- Spécifier explicitement le type de la cible : temporaire ou transitoire.
-- Une table temporaire ne se clone pas en table permanente.
CREATE TRANSIENT TABLE TABLE_COPY CLONE TEMP_TABLE;
SELECT ID FROM TABLE_COPY ORDER BY ID;
SHOW TABLES IN SCHEMA AGRIDOME_CLONE_LAB.PUBLIC;
-- Attendu : TABLE_COPY contient 2 lignes et survit à la session.

-- ============================================================
-- BLOC C : cloner des schémas et la base du laboratoire.
-- ============================================================
CREATE TRANSIENT SCHEMA AGRIDOME_CLONE_LAB.COPIED_SCHEMA CLONE AGRIDOME_CLONE_LAB.PUBLIC;
SELECT ID,FIRST_NAME,LAST_NAME,JOB FROM AGRIDOME_CLONE_LAB.COPIED_SCHEMA.CUSTOMERS ORDER BY ID;
CREATE TRANSIENT SCHEMA AGRIDOME_CLONE_LAB.INGESTION;
CREATE FILE FORMAT AGRIDOME_CLONE_LAB.INGESTION.CSV_FILE TYPE=CSV FIELD_DELIMITER=',' SKIP_HEADER=1;
CREATE TRANSIENT SCHEMA AGRIDOME_CLONE_LAB.INGESTION_COPIED CLONE AGRIDOME_CLONE_LAB.INGESTION;
SHOW FILE FORMATS IN SCHEMA AGRIDOME_CLONE_LAB.INGESTION_COPIED;
-- Aucun stage externe ni COPY INTO requis pour cet exercice.
CREATE TRANSIENT DATABASE AGRIDOME_CLONE_LAB_COPY CLONE AGRIDOME_CLONE_LAB;
SHOW SCHEMAS IN DATABASE AGRIDOME_CLONE_LAB_COPY;
SELECT COUNT(*) AS LIGNES FROM AGRIDOME_CLONE_LAB_COPY.PUBLIC.CUSTOMERS;
-- Attendu : 2. Les objets temporaires ne font pas partie du clone de conteneur.

-- ============================================================
-- BLOC D : cloner avec Time Travel.
-- ============================================================
USE SCHEMA AGRIDOME_CLONE_LAB.PUBLIC;
CREATE TABLE TIME_TRAVEL_DEMO CLONE CUSTOMERS;
-- Exécuter UPDATE puis SET sans requête intermédiaire, dans la même session.
UPDATE TIME_TRAVEL_DEMO SET FIRST_NAME='Frank';
SET CLONE_UPDATE_PRENOM_ID = LAST_QUERY_ID();
SELECT ID,FIRST_NAME,JOB FROM TIME_TRAVEL_DEMO
    BEFORE (STATEMENT => $CLONE_UPDATE_PRENOM_ID) ORDER BY ID;
CREATE TABLE TIME_TRAVEL_CLONE CLONE TIME_TRAVEL_DEMO
    BEFORE (STATEMENT => $CLONE_UPDATE_PRENOM_ID);
SELECT ID,FIRST_NAME,JOB FROM TIME_TRAVEL_CLONE ORDER BY ID;
-- Attendu : Camille et Morgan dans le clone, Frank dans la source actuelle.
-- Variante facultative : OFFSET est relatif au moment d'exécution.
-- Ne l'utiliser que si la source existait déjà 90 secondes auparavant.
-- CREATE TABLE TIME_TRAVEL_CLONE_OFFSET CLONE TIME_TRAVEL_DEMO AT (OFFSET => -90);

-- Le deuxième Query ID correspond à une modification du premier clone.
UPDATE TIME_TRAVEL_CLONE SET JOB='Snowflake Analyst';
SET CLONE_UPDATE_JOB_ID = LAST_QUERY_ID();
CREATE TABLE TIME_TRAVEL_CLONE_OF_CLONE CLONE TIME_TRAVEL_CLONE
    BEFORE (STATEMENT => $CLONE_UPDATE_JOB_ID);
SELECT 'CLONE_ACTUEL' AS OBJET, ID,FIRST_NAME,JOB FROM TIME_TRAVEL_CLONE
UNION ALL
SELECT 'CLONE_HISTORIQUE', ID,FIRST_NAME,JOB FROM TIME_TRAVEL_CLONE_OF_CLONE
ORDER BY 1,2;
-- Attendu : les métiers initiaux sont conservés dans le clone historique.

-- ============================================================
-- BLOC E : nettoyage facultatif.
-- ============================================================
-- ARRÊT : vérifier les noms complets. Ces commandes suppriment
-- uniquement les bases jetables du labo et restent commentées.
-- DROP DATABASE AGRIDOME_CLONE_LAB_COPY;
-- DROP DATABASE AGRIDOME_CLONE_LAB;
-- ============================================================
-- FIN DU FICHIER
-- ============================================================
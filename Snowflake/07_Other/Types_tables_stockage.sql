-- ============================================================
-- types_tables_stockage.sql
-- Comparer tables permanentes, transitoires et temporaires.
-- ============================================================
-- PRÉREQUIS
-- - Rôle autorisé à créer une base ; accès à WH_LOAD.
-- - Aucune base active nommée AGRIDOME_STORAGE_LAB.
-- - Bloc F facultatif : accès à SNOWFLAKE.ACCOUNT_USAGE.
--
-- EXÉCUTER PAR BLOCS : PAS TOUT LE FICHIER EN UNE FOIS.
-- A : créer le labo et préparer un jeu de clients fictifs.
-- B : comparer DROP / UNDROP sur deux types de tables.
-- C : tester les règles de rétention des objets transitoires.
-- D : observer le masquage par une table temporaire.
-- F : lire les métriques de stockage après leur publication.
-- Aucun changement des objets RAW, CORE ou MART.
-- ============================================================

-- ============================================================
-- BLOC A : préparer les données du laboratoire.
-- ============================================================
USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;
CREATE DATABASE AGRIDOME_STORAGE_LAB DATA_RETENTION_TIME_IN_DAYS = 1;
-- ARRÊT si la base existe déjà : ne pas remplacer une base existante.
USE SCHEMA AGRIDOME_STORAGE_LAB.PUBLIC;

-- Données intégrées : aucun stage S3 ni fichier externe requis.
CREATE TABLE HELPER (
    ID INT, FIRST_NAME STRING, LAST_NAME STRING, EMAIL STRING,
    GENDER STRING, JOB STRING, PHONE STRING
);
INSERT INTO HELPER VALUES
    (1,'Camille','Test','camille@example.com',NULL,'Technicien',NULL),
    (2,'Morgan','Test','morgan@example.com',NULL,'Commercial',NULL);

-- Dix copies de chaque ligne : 20 lignes, deux identifiants distincts.
-- Un CROSS JOIN multiplie les lignes ; ici le volume est borné.
CREATE TABLE CUSTOMERS DATA_RETENTION_TIME_IN_DAYS = 1 AS
SELECT h.ID,h.FIRST_NAME,h.LAST_NAME,h.EMAIL,h.GENDER,h.JOB,h.PHONE
FROM HELPER h CROSS JOIN TABLE(GENERATOR(ROWCOUNT => 10));
SELECT COUNT(*) AS LIGNES, COUNT(DISTINCT ID) AS IDS FROM CUSTOMERS;
CREATE TRANSIENT TABLE CUSTOMERS_TRANSIENT DATA_RETENTION_TIME_IN_DAYS = 1 AS
SELECT * FROM CUSTOMERS;
SHOW TABLES IN SCHEMA AGRIDOME_STORAGE_LAB.PUBLIC;

-- ============================================================
-- BLOC B : DROP et UNDROP avec une rétention de 1 jour.
-- ============================================================
-- ARRÊT : vérifier que les noms ciblent seulement le laboratoire.
-- Les deux tables sont récupérables dans leur fenêtre Time Travel.
DROP TABLE AGRIDOME_STORAGE_LAB.PUBLIC.CUSTOMERS;
UNDROP TABLE AGRIDOME_STORAGE_LAB.PUBLIC.CUSTOMERS;
DROP TABLE AGRIDOME_STORAGE_LAB.PUBLIC.CUSTOMERS_TRANSIENT;
UNDROP TABLE AGRIDOME_STORAGE_LAB.PUBLIC.CUSTOMERS_TRANSIENT;
SELECT 'PERMANENTE' AS TYPE_TABLE, COUNT(*) AS LIGNES
FROM AGRIDOME_STORAGE_LAB.PUBLIC.CUSTOMERS
UNION ALL
SELECT 'TRANSITOIRE', COUNT(*) FROM AGRIDOME_STORAGE_LAB.PUBLIC.CUSTOMERS_TRANSIENT;

-- ============================================================
-- BLOC C : vérifier les limites de rétention des objets transitoires.
-- ============================================================
CREATE TRANSIENT SCHEMA AGRIDOME_STORAGE_LAB.TRANSIENT_SCHEMA
    DATA_RETENTION_TIME_IN_DAYS = 1;
-- Une table créée dans un schéma transitoire est transitoire,
-- même sans le mot-clé TRANSIENT dans CREATE TABLE.
CREATE TABLE AGRIDOME_STORAGE_LAB.TRANSIENT_SCHEMA.NEW_TABLE (ID INT);
SHOW TABLES IN SCHEMA AGRIDOME_STORAGE_LAB.TRANSIENT_SCHEMA;
-- Exemple invalide, laissé commenté : maximum 1 jour.
-- ALTER TABLE AGRIDOME_STORAGE_LAB.TRANSIENT_SCHEMA.NEW_TABLE
--     SET DATA_RETENTION_TIME_IN_DAYS = 2;

-- Démonstration facultative, sur une copie jetable uniquement.
-- Si la rétention effective est 0, UNDROP ne peut pas restaurer
-- la table. La table transitoire n'a pas non plus de Fail-safe.
-- CREATE TRANSIENT TABLE AGRIDOME_STORAGE_LAB.PUBLIC.DEMO_RETENTION_ZERO AS
-- SELECT * FROM AGRIDOME_STORAGE_LAB.PUBLIC.CUSTOMERS_TRANSIENT;
-- ALTER TABLE AGRIDOME_STORAGE_LAB.PUBLIC.DEMO_RETENTION_ZERO
--     SET DATA_RETENTION_TIME_IN_DAYS = 0;
-- SHOW PARAMETERS LIKE 'DATA_RETENTION_TIME_IN_DAYS'
--     IN TABLE AGRIDOME_STORAGE_LAB.PUBLIC.DEMO_RETENTION_ZERO;
-- ARRÊT : confirmer une valeur effective de 0 avant le DROP.
-- DROP TABLE AGRIDOME_STORAGE_LAB.PUBLIC.DEMO_RETENTION_ZERO;
-- UNDROP TABLE AGRIDOME_STORAGE_LAB.PUBLIC.DEMO_RETENTION_ZERO;

-- ============================================================
-- BLOC D : illustrer le masquage par une table temporaire.
-- ============================================================
-- Exécuter tout D dans la même session. Une fois la table
-- temporaire créée, le nom complet vise aussi la temporaire
-- dans cette session, pas la table permanente du même nom.
SELECT COUNT(*) AS LIGNES_PERMANENTES FROM AGRIDOME_STORAGE_LAB.PUBLIC.CUSTOMERS;
CREATE TEMPORARY TABLE AGRIDOME_STORAGE_LAB.PUBLIC.CUSTOMERS
    LIKE AGRIDOME_STORAGE_LAB.PUBLIC.HELPER;
SELECT COUNT(*) AS LIGNES_TEMPORAIRES FROM AGRIDOME_STORAGE_LAB.PUBLIC.CUSTOMERS;
-- Attendu : 0 ; la table temporaire vient d'être créée vide.
CREATE TEMPORARY TABLE AGRIDOME_STORAGE_LAB.PUBLIC.TEMP_TABLE
    LIKE AGRIDOME_STORAGE_LAB.PUBLIC.HELPER;
INSERT INTO AGRIDOME_STORAGE_LAB.PUBLIC.CUSTOMERS
SELECT * FROM AGRIDOME_STORAGE_LAB.PUBLIC.HELPER;
INSERT INTO AGRIDOME_STORAGE_LAB.PUBLIC.TEMP_TABLE
SELECT * FROM AGRIDOME_STORAGE_LAB.PUBLIC.CUSTOMERS;
SELECT ID,FIRST_NAME,LAST_NAME FROM AGRIDOME_STORAGE_LAB.PUBLIC.TEMP_TABLE ORDER BY ID;
SHOW TABLES IN SCHEMA AGRIDOME_STORAGE_LAB.PUBLIC;
-- Supprimer l'homonyme une seule fois, dans cette même session.
-- APRÈS ce DROP, le même nom désigne à nouveau la permanente.
DROP TABLE AGRIDOME_STORAGE_LAB.PUBLIC.CUSTOMERS;
SELECT COUNT(*) AS LIGNES_PERMANENTES FROM AGRIDOME_STORAGE_LAB.PUBLIC.CUSTOMERS;
-- Attendu : 20. TEMP_TABLE disparaît à la fin de la session.

-- ============================================================
-- BLOC F : consulter les métriques de stockage (facultatif).
-- ============================================================
-- Utiliser un rôle autorisé. La vue ACCOUNT_USAGE n'est pas
-- instantanée. Un résultat vide juste après le test est possible.
-- Les tailles sont en octets et en Gio (1 Gio = 1024³ octets).
-- Un DROP suivi d'un UNDROP immédiat ne démontre pas le Fail-safe.
SELECT ID,TABLE_CATALOG,TABLE_SCHEMA,TABLE_NAME,IS_TRANSIENT,DELETED,
       ACTIVE_BYTES,TIME_TRAVEL_BYTES,FAILSAFE_BYTES,
       ACTIVE_BYTES / POWER(1024,3) AS ACTIF_GIO,
       TIME_TRAVEL_BYTES / POWER(1024,3) AS TIME_TRAVEL_GIO,
       FAILSAFE_BYTES / POWER(1024,3) AS FAILSAFE_GIO,
       TABLE_CREATED,TABLE_DROPPED,TABLE_ENTERED_FAILSAFE
FROM SNOWFLAKE.ACCOUNT_USAGE.TABLE_STORAGE_METRICS
WHERE TABLE_CATALOG = 'AGRIDOME_STORAGE_LAB'
ORDER BY TABLE_CREATED DESC;

-- ============================================================
-- FIN DU FICHIER : le laboratoire reste disponible.
-- ============================================================
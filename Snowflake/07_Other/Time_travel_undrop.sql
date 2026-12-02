-- ============================================================
-- time_travel_undrop.sql
-- Lire un état antérieur, restaurer des données et utiliser UNDROP.
-- ============================================================
-- PRÉREQUIS
-- - Rôle autorisé à créer une base de laboratoire et ses objets.
-- - Accès à WH_LOAD et à SNOWFLAKE_SAMPLE_DATA.TPCH_SF1.PART.
-- - Aucune base active nommée AGRIDOME_TIME_TRAVEL_LAB avant le test.
--
-- EXÉCUTER PAR BLOCS : PAS TOUT LE FICHIER EN UNE FOIS.
-- A : créer le laboratoire et la copie de PART.
-- B : modifier la copie et consulter son état antérieur.
-- C : contrôler la copie historique, puis restaurer les données.
-- D : supprimer et restaurer une table de démonstration.
-- E : supprimer et restaurer son schéma de démonstration.
-- F : supprimer et restaurer la base de laboratoire.
-- G : consulter et ajuster la rétention.
--
-- ARRÊT : ne jamais remplacer les noms du laboratoire par ceux
-- du pipeline AgriDôme. Aucun objet RAW, CORE ou MART n'est ciblé.
-- ============================================================


-- ============================================================
-- BLOC A : créer le laboratoire et la copie de PART.
-- ============================================================

USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;

-- Sans OR REPLACE : si la base existe déjà, arrêter et vérifier
-- son contenu au lieu de risquer de remplacer un ancien labo.
CREATE DATABASE AGRIDOME_TIME_TRAVEL_LAB
    DATA_RETENTION_TIME_IN_DAYS = 1;

CREATE SCHEMA AGRIDOME_TIME_TRAVEL_LAB.TIME_TRAVEL_DEMO
    DATA_RETENTION_TIME_IN_DAYS = 1;

-- La table d'échantillon est seulement lue.
-- L'UPDATE du bloc B ne touchera que la copie dans le laboratoire.
CREATE TABLE AGRIDOME_TIME_TRAVEL_LAB.TIME_TRAVEL_DEMO.PART
    DATA_RETENTION_TIME_IN_DAYS = 1
AS
SELECT *
FROM SNOWFLAKE_SAMPLE_DATA.TPCH_SF1.PART;

-- État initial : relever le nombre de lignes par fabricant.
SELECT P_MFGR, COUNT(*) AS NB_LIGNES
FROM AGRIDOME_TIME_TRAVEL_LAB.TIME_TRAVEL_DEMO.PART
GROUP BY P_MFGR
ORDER BY P_MFGR;


-- ============================================================
-- BLOC B : modifier la copie et consulter son état antérieur.
-- ============================================================
-- Exécuter UPDATE puis SET dans la même session, sans insérer
-- de requête entre les deux. Le bloc C réutilise cette variable.

UPDATE AGRIDOME_TIME_TRAVEL_LAB.TIME_TRAVEL_DEMO.PART
SET P_MFGR = 'Manufacturer#CompanyX'
WHERE P_MFGR = 'Manufacturer#5';

SET TT_UPDATE_QUERY_ID = LAST_QUERY_ID();

SELECT $TT_UPDATE_QUERY_ID AS QUERY_ID_UPDATE;

-- État actuel : la nouvelle valeur doit être visible.
SELECT P_MFGR, COUNT(*) AS NB_LIGNES
FROM AGRIDOME_TIME_TRAVEL_LAB.TIME_TRAVEL_DEMO.PART
WHERE P_MFGR IN ('Manufacturer#5', 'Manufacturer#CompanyX')
GROUP BY P_MFGR
ORDER BY P_MFGR;

-- BEFORE : lit l'état juste avant l'UPDATE identifié.
-- Cette lecture historique ne modifie pas la table actuelle.
SELECT P_MFGR, COUNT(*) AS NB_LIGNES
FROM AGRIDOME_TIME_TRAVEL_LAB.TIME_TRAVEL_DEMO.PART
    BEFORE (STATEMENT => $TT_UPDATE_QUERY_ID)
WHERE P_MFGR IN ('Manufacturer#5', 'Manufacturer#CompanyX')
GROUP BY P_MFGR
ORDER BY P_MFGR;

-- AT OFFSET : lit à une heure relative à l'instant de la requête.
-- Exemple facultatif : -120 signifie « il y a 120 secondes »,
-- pas « 120 secondes avant l'UPDATE ». Ne lancer que si la table
-- existait déjà à cet instant. Selon le moment de l'exécution,
-- le résultat peut être antérieur OU postérieur à l'UPDATE.
--
-- SELECT P_MFGR, COUNT(*) AS NB_LIGNES
-- FROM AGRIDOME_TIME_TRAVEL_LAB.TIME_TRAVEL_DEMO.PART
--     AT (OFFSET => -120)
-- GROUP BY P_MFGR
-- ORDER BY P_MFGR;


-- ============================================================
-- BLOC C1 : créer et contrôler une copie de l'état historique.
-- ============================================================
-- À éviter : CREATE OR REPLACE TABLE sur la table à restaurer.
-- Cette commande remplace l'objet, au lieu de remettre à jour
-- ses lignes. La nouvelle table ne reprend pas l'historique
-- de l'ancienne, même si elle porte le même nom.
--
-- CREATE OR REPLACE TABLE AGRIDOME_TIME_TRAVEL_LAB.TIME_TRAVEL_DEMO.PART AS
-- SELECT *
-- FROM AGRIDOME_TIME_TRAVEL_LAB.TIME_TRAVEL_DEMO.PART
--     BEFORE (STATEMENT => $TT_UPDATE_QUERY_ID);

CREATE TABLE AGRIDOME_TIME_TRAVEL_LAB.TIME_TRAVEL_DEMO.PART_BACKUP
AS
SELECT *
FROM AGRIDOME_TIME_TRAVEL_LAB.TIME_TRAVEL_DEMO.PART
    BEFORE (STATEMENT => $TT_UPDATE_QUERY_ID);

SELECT
    COUNT(*) AS NB_LIGNES,
    COALESCE(COUNT_IF(P_MFGR = 'Manufacturer#5'), 0) AS NB_FABRICANT_INITIAL,
    COALESCE(COUNT_IF(P_MFGR = 'Manufacturer#CompanyX'), 0) AS NB_FABRICANT_TEST
FROM AGRIDOME_TIME_TRAVEL_LAB.TIME_TRAVEL_DEMO.PART_BACKUP;

-- ARRÊT : vérifier que la copie n'est pas vide, qu'elle contient
-- Manufacturer#5 et qu'elle ne contient pas Manufacturer#CompanyX.


-- ============================================================
-- BLOC C2 : restaurer dans la table existante.
-- ============================================================
-- Exercice sur une copie isolée. Un rechargement intégral
-- annulerait aussi d'autres modifications depuis le point choisi.
-- Exécuter jusqu'au SELECT de contrôle, puis choisir COMMIT
-- ou ROLLBACK. Ne pas passer aux blocs DDL avant cette décision.

BEGIN TRANSACTION;

DELETE FROM AGRIDOME_TIME_TRAVEL_LAB.TIME_TRAVEL_DEMO.PART;

INSERT INTO AGRIDOME_TIME_TRAVEL_LAB.TIME_TRAVEL_DEMO.PART
SELECT *
FROM AGRIDOME_TIME_TRAVEL_LAB.TIME_TRAVEL_DEMO.PART_BACKUP;

SELECT
    (SELECT COUNT(*)
     FROM AGRIDOME_TIME_TRAVEL_LAB.TIME_TRAVEL_DEMO.PART) AS NB_RESTAURE,
    (SELECT COUNT(*)
     FROM AGRIDOME_TIME_TRAVEL_LAB.TIME_TRAVEL_DEMO.PART_BACKUP) AS NB_COPIE,
    (SELECT COUNT(*)
     FROM AGRIDOME_TIME_TRAVEL_LAB.TIME_TRAVEL_DEMO.PART
     WHERE P_MFGR = 'Manufacturer#CompanyX') AS NB_FABRICANT_TEST;

-- ARRÊT : si l'INSERT a réussi, NB_RESTAURE = NB_COPIE et
-- NB_FABRICANT_TEST = 0, exécuter COMMIT séparément.
-- En cas d'erreur ou d'écart, exécuter ROLLBACK à la place.
--
-- COMMIT;
-- ROLLBACK;


-- ============================================================
-- BLOC D : supprimer et restaurer une table de démonstration.
-- ============================================================
-- Jeu de données fictif intégré : pas de stage S3, de format CSV
-- ni de COPY INTO nécessaires pour apprendre UNDROP.

CREATE TABLE AGRIDOME_TIME_TRAVEL_LAB.TIME_TRAVEL_DEMO.CUSTOMERS (
    ID          INTEGER,
    FIRST_NAME  VARCHAR,
    LAST_NAME   VARCHAR,
    EMAIL       VARCHAR
)
DATA_RETENTION_TIME_IN_DAYS = 1;

INSERT INTO AGRIDOME_TIME_TRAVEL_LAB.TIME_TRAVEL_DEMO.CUSTOMERS
    (ID, FIRST_NAME, LAST_NAME, EMAIL)
VALUES
    (1, 'Camille', 'Test', 'camille@example.com'),
    (2, 'Morgan', 'Test', 'morgan@example.com');

DROP TABLE AGRIDOME_TIME_TRAVEL_LAB.TIME_TRAVEL_DEMO.CUSTOMERS;

-- Test facultatif à lancer seul : le SELECT doit échouer tant
-- que la table est supprimée. Ce n'est pas une erreur du labo.
-- SELECT * FROM AGRIDOME_TIME_TRAVEL_LAB.TIME_TRAVEL_DEMO.CUSTOMERS;

-- Ne pas recréer une table homonyme avant d'exécuter UNDROP.
UNDROP TABLE AGRIDOME_TIME_TRAVEL_LAB.TIME_TRAVEL_DEMO.CUSTOMERS;

SELECT ID, FIRST_NAME, LAST_NAME, EMAIL
FROM AGRIDOME_TIME_TRAVEL_LAB.TIME_TRAVEL_DEMO.CUSTOMERS
ORDER BY ID;


-- ============================================================
-- BLOC E : supprimer et restaurer le schéma de démonstration.
-- ============================================================
-- Le DROP vise uniquement TIME_TRAVEL_DEMO dans la base du labo.
-- Il affecte tous ses objets, pas seulement CUSTOMERS.
-- ARRÊT : vérifier le nom complet avant d'exécuter le DROP.

DROP SCHEMA AGRIDOME_TIME_TRAVEL_LAB.TIME_TRAVEL_DEMO;

UNDROP SCHEMA AGRIDOME_TIME_TRAVEL_LAB.TIME_TRAVEL_DEMO;

SELECT COUNT(*) AS NB_CLIENTS_APRES_UNDROP_SCHEMA
FROM AGRIDOME_TIME_TRAVEL_LAB.TIME_TRAVEL_DEMO.CUSTOMERS;


-- ============================================================
-- BLOC F : supprimer et restaurer la base de laboratoire.
-- ============================================================
-- ARRÊT : vérifier que cette base ne contient que les objets
-- de l'exercice. Ne jamais remplacer son nom par AGRIDOME_RAW.

SHOW SCHEMAS IN DATABASE AGRIDOME_TIME_TRAVEL_LAB;

-- Exécuter les deux instructions suivantes après vérification.
DROP DATABASE AGRIDOME_TIME_TRAVEL_LAB;

UNDROP DATABASE AGRIDOME_TIME_TRAVEL_LAB;

SELECT COUNT(*) AS NB_CLIENTS_APRES_UNDROP_DATABASE
FROM AGRIDOME_TIME_TRAVEL_LAB.TIME_TRAVEL_DEMO.CUSTOMERS;


-- ============================================================
-- BLOC G : consulter et ajuster la rétention.
-- ============================================================
-- Édition Standard : 0 ou 1 jour.
-- Enterprise ou supérieure : jusqu'à 90 jours pour une table
-- permanente ; maximum 1 jour pour les tables transitoires
-- et temporaires.
--
-- Une rétention effective de 0 désactive Time Travel pour l'objet.
-- Fail-safe est distinct : 7 jours pour les tables permanentes,
-- pas de récupération directe par SELECT ou UNDROP.
-- Les tables transitoires et temporaires n'ont pas de Fail-safe.

SHOW PARAMETERS LIKE 'DATA_RETENTION_TIME_IN_DAYS'
    IN TABLE AGRIDOME_TIME_TRAVEL_LAB.TIME_TRAVEL_DEMO.CUSTOMERS;

-- Facultatif : décommenter seulement si ton édition permet
-- une rétention de 2 jours sur cette table permanente.
--
-- ALTER TABLE AGRIDOME_TIME_TRAVEL_LAB.TIME_TRAVEL_DEMO.CUSTOMERS
--     SET DATA_RETENTION_TIME_IN_DAYS = 2;

-- Revenir à 1 jour sans remplacer la table ni ses données.
ALTER TABLE AGRIDOME_TIME_TRAVEL_LAB.TIME_TRAVEL_DEMO.CUSTOMERS
    SET DATA_RETENTION_TIME_IN_DAYS = 1;

-- ============================================================
-- FIN DU FICHIER
-- Le laboratoire est conservé pour relire les résultats.
-- ============================================================
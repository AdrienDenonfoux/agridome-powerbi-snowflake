-- ======================================================================
-- Dynamic_data_masking.sql
-- Exercice Dynamic Data Masking sur des clients fictifs AgriDôme.
-- ======================================================================
-- PRÉREQUIS
-- - Édition Snowflake autorisant les masking policies (Enterprise ou plus).
--   Si le bloc C échoue pour cette raison, arrêter : ne pas contourner.
-- - ACCOUNTADMIN disponible ; warehouse WH_BI existant.
-- - Aucun accès à AGRIDOME_RAW, AGRIDOME_CORE ni AGRIDOME_MART.
-- ISOLATION
-- - Tout est créé dans la base de labo AGRIDOME_LAB, schéma MASKING.
-- - Les clients sont FICTIFS : ne pas copier de vraies données ici.
-- ORDRE D'EXÉCUTION (par blocs, jamais le fichier entier)
-- A : base, table et données fictives.
-- B : rôles et droits de lecture.
-- C : masking policies et application aux colonnes.
-- D : tests par rôle (arrêt après chaque SELECT).
-- E : vérification des policies appliquées.
-- F : modification d'une policy et variante par hachage.
-- G : nettoyage facultatif, commenté.
-- Les résultats attendus sont indiqués dans chaque bloc.
-- Aucune instruction n'a été exécutée sur votre compte par l'assistant.
-- ======================================================================

-- ======================================================================
-- BLOC A : base de labo, table et données fictives.
-- ======================================================================
USE ROLE SYSADMIN;
CREATE DATABASE IF NOT EXISTS AGRIDOME_LAB;
CREATE SCHEMA IF NOT EXISTS AGRIDOME_LAB.MASKING;
USE SCHEMA AGRIDOME_LAB.MASKING;

CREATE TABLE IF NOT EXISTS CLIENTS_TEST (
  CLIENT_ID      NUMBER,
  NOM_CLIENT     VARCHAR,
  EMAIL          VARCHAR,
  TELEPHONE      VARCHAR,
  CA_ANNUEL_EUR  NUMBER,
  DATE_CREATION  DATE DEFAULT CURRENT_DATE
);

-- Insérer seulement si la table est vide, pour éviter les doublons.
INSERT INTO CLIENTS_TEST (CLIENT_ID,NOM_CLIENT,EMAIL,TELEPHONE,CA_ANNUEL_EUR,DATE_CREATION)
SELECT * FROM VALUES
 (1,'Ferme Test Alpha','contact@alpha.example.org','04-00-00-00-01',140000,'2024-02-10'::DATE),
 (2,'EARL Test Beta','achats@beta.example.org','04-00-00-00-02',254000,'2023-06-15'::DATE),
 (3,'GAEC Test Gamma','info@gamma.example.org','04-00-00-00-03',120000,'2022-11-03'::DATE),
 (4,'SCEA Test Delta','compta@delta.example.org','04-00-00-00-04',1230000,'2021-09-21'::DATE),
 (5,'CUMA Test Epsilon','cuma@epsilon.example.org','04-00-00-00-05',143000,'2024-05-30'::DATE),
 (6,'Ferme Test Zeta','zeta@zeta.example.org','04-00-00-00-06',600000,'2020-01-12'::DATE)
 AS V(A,B,C,D,E,F)
WHERE (SELECT COUNT(*) FROM CLIENTS_TEST)=0;

SELECT COUNT(*) AS NB_LIGNES FROM CLIENTS_TEST;
-- ATTENDU : 6. Si le résultat est différent, arrêter et inspecter la table.

-- ======================================================================
-- BLOC B : rôles et droits. Les rôles ne reçoivent que la lecture.
-- ======================================================================
USE ROLE SECURITYADMIN;
CREATE ROLE IF NOT EXISTS LAB_ANALYSTE_MASQUE;
CREATE ROLE IF NOT EXISTS LAB_ANALYSTE_COMPLET;

USE ROLE ACCOUNTADMIN;
GRANT USAGE ON DATABASE AGRIDOME_LAB TO ROLE LAB_ANALYSTE_MASQUE;
GRANT USAGE ON DATABASE AGRIDOME_LAB TO ROLE LAB_ANALYSTE_COMPLET;
GRANT USAGE ON SCHEMA AGRIDOME_LAB.MASKING TO ROLE LAB_ANALYSTE_MASQUE;
GRANT USAGE ON SCHEMA AGRIDOME_LAB.MASKING TO ROLE LAB_ANALYSTE_COMPLET;
GRANT SELECT ON TABLE AGRIDOME_LAB.MASKING.CLIENTS_TEST TO ROLE LAB_ANALYSTE_MASQUE;
GRANT SELECT ON TABLE AGRIDOME_LAB.MASKING.CLIENTS_TEST TO ROLE LAB_ANALYSTE_COMPLET;
GRANT USAGE ON WAREHOUSE WH_LOAD TO ROLE LAB_ANALYSTE_MASQUE;
GRANT USAGE ON WAREHOUSE WH_LOAD TO ROLE LAB_ANALYSTE_COMPLET;

-- Attribuer les deux rôles à VOTRE utilisateur courant, sans nom en dur.
USE ROLE ACCOUNTADMIN;
GRANT ROLE LAB_ANALYSTE_MASQUE  TO USER "adriendenonfoux1";
GRANT ROLE LAB_ANALYSTE_COMPLET TO USER "adriendenonfoux1";
SHOW GRANTS TO USER "adriendenonfoux1";
-- ATTENDU : les deux rôles LAB_ANALYSTE_* apparaissent.

-- ======================================================================
-- BLOC C : masking policies, puis application aux colonnes.
-- ======================================================================
USE ROLE ACCOUNTADMIN;
USE SCHEMA AGRIDOME_LAB.MASKING;

-- C1 : téléphone, masque fixe.
CREATE MASKING POLICY IF NOT EXISTS MASK_TELEPHONE AS (val VARCHAR) RETURNS VARCHAR ->
  CASE WHEN CURRENT_ROLE() IN ('LAB_ANALYSTE_COMPLET','ACCOUNTADMIN') THEN val
       ELSE '##-##-##-##-##' END;

-- C2 : email, on masque la partie locale et on garde le domaine.
CREATE MASKING POLICY IF NOT EXISTS MASK_EMAIL AS (val VARCHAR) RETURNS VARCHAR ->
  CASE WHEN CURRENT_ROLE() IN ('LAB_ANALYSTE_COMPLET','ACCOUNTADMIN') THEN val
       WHEN CURRENT_ROLE() = 'LAB_ANALYSTE_MASQUE' THEN REGEXP_REPLACE(val,'.+@','*****@')
       ELSE '********' END;

-- C3 : nom client, deux premiers caractères conservés.
CREATE MASKING POLICY IF NOT EXISTS MASK_NOM AS (val VARCHAR) RETURNS VARCHAR ->
  CASE WHEN CURRENT_ROLE() IN ('LAB_ANALYSTE_COMPLET','ACCOUNTADMIN') THEN val
       ELSE CONCAT(LEFT(val,2),'*******') END;

-- C4 : date, une policy doit garder le type DATE de la colonne.
CREATE MASKING POLICY IF NOT EXISTS MASK_DATE AS (val DATE) RETURNS DATE ->
  CASE WHEN CURRENT_ROLE() IN ('LAB_ANALYSTE_COMPLET','ACCOUNTADMIN') THEN val
       ELSE DATE_FROM_PARTS(1900,1,1) END;

-- C5 : montant, le type NUMBER est conservé ; le masqué renvoie NULL.
CREATE MASKING POLICY IF NOT EXISTS MASK_CA AS (val NUMBER) RETURNS NUMBER ->
  CASE WHEN CURRENT_ROLE() IN ('LAB_ANALYSTE_COMPLET','ACCOUNTADMIN') THEN val
       ELSE NULL END;

ALTER TABLE AGRIDOME_LAB.MASKING.CLIENTS_TEST MODIFY COLUMN TELEPHONE     SET MASKING POLICY MASK_TELEPHONE;
ALTER TABLE AGRIDOME_LAB.MASKING.CLIENTS_TEST MODIFY COLUMN EMAIL         SET MASKING POLICY MASK_EMAIL;
ALTER TABLE AGRIDOME_LAB.MASKING.CLIENTS_TEST MODIFY COLUMN NOM_CLIENT    SET MASKING POLICY MASK_NOM;
ALTER TABLE AGRIDOME_LAB.MASKING.CLIENTS_TEST MODIFY COLUMN DATE_CREATION SET MASKING POLICY MASK_DATE;
ALTER TABLE AGRIDOME_LAB.MASKING.CLIENTS_TEST MODIFY COLUMN CA_ANNUEL_EUR SET MASKING POLICY MASK_CA;
-- ARRÊT : en cas d'erreur d'édition ou de privilège, ne pas continuer.

-- ======================================================================
-- BLOC D : tests par rôle. Lancer chaque SELECT séparément.
-- ======================================================================
USE ROLE LAB_ANALYSTE_COMPLET;
USE WAREHOUSE WH_LOAD;
SELECT * FROM AGRIDOME_LAB.MASKING.CLIENTS_TEST ORDER BY CLIENT_ID;
-- ATTENDU : toutes les valeurs sont lisibles.

USE ROLE LAB_ANALYSTE_MASQUE;
SELECT * FROM AGRIDOME_LAB.MASKING.CLIENTS_TEST ORDER BY CLIENT_ID;
-- ATTENDU : noms 'Fe*******', emails '*****@alpha.example.org',
-- téléphones '##-##-##-##-##', CA à NULL, date au 1900-01-01.

-- Les données stockées ne changent pas : seul le résultat de lecture change.
-- Un filtre sur une colonne masquée s'applique après masquage pour ce rôle.
SELECT COUNT(*) FROM AGRIDOME_LAB.MASKING.CLIENTS_TEST WHERE CA_ANNUEL_EUR > 200000;
-- ATTENDU pour le rôle masqué : 0, car la valeur vue est NULL.

-- ======================================================================
-- BLOC E : vérifier les policies et colonnes associées.
-- ======================================================================
USE ROLE ACCOUNTADMIN;
SHOW MASKING POLICIES IN SCHEMA AGRIDOME_LAB.MASKING;
DESC MASKING POLICY AGRIDOME_LAB.MASKING.MASK_TELEPHONE;
SELECT *
FROM TABLE(AGRIDOME_LAB.INFORMATION_SCHEMA.POLICY_REFERENCES(
  REF_ENTITY_NAME   => 'AGRIDOME_LAB.MASKING.CLIENTS_TEST',
  REF_ENTITY_DOMAIN => 'TABLE'));
-- ATTENDU : 5 colonnes associées, chacune à sa policy.

-- ======================================================================
-- BLOC F : modifier une policy, puis tester un hachage.
-- ======================================================================
USE ROLE ACCOUNTADMIN;
-- F1 : changer le corps sans la détacher des colonnes.
ALTER MASKING POLICY AGRIDOME_LAB.MASKING.MASK_TELEPHONE SET BODY ->
  CASE WHEN CURRENT_ROLE() IN ('LAB_ANALYSTE_COMPLET','ACCOUNTADMIN') THEN val
       ELSE '**-**-**-**-**' END;
USE ROLE LAB_ANALYSTE_MASQUE;
SELECT CLIENT_ID,TELEPHONE FROM AGRIDOME_LAB.MASKING.CLIENTS_TEST ORDER BY CLIENT_ID;
-- ATTENDU : '**-**-**-**-**'.

-- F2 : hachage du nom. Détacher l'ancienne policy avant d'en poser une autre.
USE ROLE ACCOUNTADMIN;
CREATE MASKING POLICY IF NOT EXISTS MASK_NOM_HASH AS (val VARCHAR) RETURNS VARCHAR ->
  CASE WHEN CURRENT_ROLE() IN ('LAB_ANALYSTE_COMPLET','ACCOUNTADMIN') THEN val
       ELSE SHA2(val) END;
ALTER TABLE AGRIDOME_LAB.MASKING.CLIENTS_TEST MODIFY COLUMN NOM_CLIENT UNSET MASKING POLICY;
ALTER TABLE AGRIDOME_LAB.MASKING.CLIENTS_TEST MODIFY COLUMN NOM_CLIENT SET MASKING POLICY MASK_NOM_HASH;
USE ROLE LAB_ANALYSTE_MASQUE;
SELECT CLIENT_ID,NOM_CLIENT FROM AGRIDOME_LAB.MASKING.CLIENTS_TEST ORDER BY CLIENT_ID;
-- ATTENDU : empreintes SHA2 de 64 caractères, identiques pour un même nom.
-- Un hachage permet de regrouper ou joindre sans voir la valeur ;
-- ce n'est pas une anonymisation, des valeurs devinables restent testables.

-- ======================================================================
-- BLOC G : NETTOYAGE FACULTATIF. Décommenter seulement pour supprimer le labo.
-- ======================================================================
-- USE ROLE ACCOUNTADMIN;
-- DROP DATABASE IF EXISTS AGRIDOME_LAB;
-- DROP ROLE IF EXISTS LAB_ANALYSTE_MASQUE;
-- DROP ROLE IF EXISTS LAB_ANALYSTE_COMPLET;
-- Supprimer la base supprime ses policies et sa table de test.
-- ======================================================================
-- FIN DU FICHIER
-- ======================================================================
-- ============================================================
-- 40_partage_application_direction.sql
-- ============================================================
-- OBJECTIF
--   Autoriser la consultation de l'application par la direction.
--
-- CIBLE ATTENDUE
--   AGRIDOME_MART.APPLICATIONS.AGRIDOME_APP
--
-- ROLE LECTEUR
--   AGRIDOME_DIRECTION
--
-- Ce script :
--   accorde USAGE sur la base, le schema et l'application ;
--   ne donne pas le role proprietaire aux lecteurs ;
--   ne modifie pas les autorisations des vues ;
--   ne cree aucun utilisateur ;
--   n'attribue aucun role automatiquement aux utilisateurs.
--
-- IMPORTANT
--   Les droits prennent effet directement.
--   Aucun COMMIT metier a choisir.
-- ============================================================


-- ============================================================
-- 0. CONTEXTE ET VERIFICATION DE LA CIBLE
-- ============================================================

USE ROLE SECURITYADMIN;


SHOW STREAMLITS
    IN SCHEMA AGRIDOME_MART.APPLICATIONS;

-- ============================================================
-- POINT D'ARRET MANUEL
--
-- Verifier la ligne correspondant a l'application :
--
-- name          = AGRIDOME_APP
-- database_name = AGRIDOME_MART
-- schema_name   = APPLICATIONS
-- owner         = AGRIDOME_APP_DIRECTION_OWNER
--
-- ATTENTION :
-- Verifier la colonne name, pas seulement la colonne title.
--
-- Si ces valeurs ne correspondent pas, ne pas poursuivre.
-- ============================================================


-- ============================================================
-- 1. EXAMINER LES DROITS EXISTANTS
-- ============================================================

SHOW GRANTS ON STREAMLIT
    AGRIDOME_MART.APPLICATIONS.AGRIDOME_APP;


SHOW GRANTS TO ROLE AGRIDOME_DIRECTION;


-- ============================================================
-- 2. AUTORISER L'UTILISATION DE LA BASE
-- ============================================================
-- Ce droit peut deja etre herite du role de base.
-- Il est explicite ici pour rendre le partage autonome.
-- ============================================================

GRANT USAGE
    ON DATABASE AGRIDOME_MART
    TO ROLE AGRIDOME_DIRECTION;


-- ============================================================
-- 3. AUTORISER L'UTILISATION DU SCHEMA APPLICATIF
-- ============================================================

GRANT USAGE
    ON SCHEMA AGRIDOME_MART.APPLICATIONS
    TO ROLE AGRIDOME_DIRECTION;


-- ============================================================
-- 4. AUTORISER LA CONSULTATION DE L'APPLICATION
-- ============================================================
-- Pas de WITH GRANT OPTION.
-- Aucun changement de proprietaire.
-- ============================================================

GRANT USAGE
    ON STREAMLIT AGRIDOME_MART.APPLICATIONS.AGRIDOME_APP
    TO ROLE AGRIDOME_DIRECTION;


-- ============================================================
-- 5. VERIFIER L'ATTRIBUTION
-- ============================================================

SHOW GRANTS ON STREAMLIT
    AGRIDOME_MART.APPLICATIONS.AGRIDOME_APP;


-- Dans le resultat, reperer :
--
-- privilege     = USAGE
-- grantee_name  = AGRIDOME_DIRECTION
-- grant_option  = false
--
-- Si un droit existant autorisait deja le repartage,
-- cette simple attribution ne constitue pas un nettoyage
-- de toutes les autorisations precedentes.


SHOW GRANTS TO ROLE AGRIDOME_DIRECTION;


-- ============================================================
-- 6. ATTRIBUTION A UN UTILISATEUR : OPTIONNELLE
-- ============================================================
-- Pour un utilisateur metier existant, remplacer le nom
-- ci-dessous par son identifiant Snowflake exact.
--
-- GRANT ROLE AGRIDOME_DIRECTION
--     TO USER UTILISATEUR_DIRECTION_VALIDE;
--
-- Ne pas attribuer AGRIDOME_APP_DIRECTION_OWNER
-- a un utilisateur qui doit seulement consulter l'application.


-- ============================================================
-- 7. OPTION FORMATION : ROLE DIRECTION POUR TON COMPTE
-- ============================================================
-- Executer uniquement si ce role n'est pas deja attribue
-- et si tu souhaites tester avec ton compte de formation.
--
-- Les guillemets preservent la casse exacte du nom utilisateur.
--
-- SET UTILISATEUR_TEST = (
--     SELECT '"' || REPLACE(CURRENT_USER(), '"', '""') || '"'
-- );
--
-- GRANT ROLE AGRIDOME_DIRECTION
--     TO USER IDENTIFIER($UTILISATEUR_TEST);


-- ============================================================
-- 8. TEST DU CONTEXTE SQL : APRES ATTRIBUTION DU ROLE
-- ============================================================
-- Facultatif. Ne remplace pas l'ouverture de l'application.
--
-- USE ROLE AGRIDOME_DIRECTION;
-- USE SECONDARY ROLES NONE;
--
-- SELECT
--     CURRENT_USER() AS UTILISATEUR,
--     CURRENT_ROLE() AS ROLE_ACTIF;
--
-- SHOW STREAMLITS IN SCHEMA AGRIDOME_MART.APPLICATIONS;


-- ============================================================
-- 9. RETOUR AU CONTEXTE DE FORMATION
-- ============================================================

USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;

USE DATABASE AGRIDOME_MART;
USE SCHEMA RESTITUTION;


-- ============================================================
-- FIN DU FICHIER
-- ============================================================


SHOW GRANTS OF ROLE AGRIDOME_APP_DIRECTION_OWNER;

SHOW GRANTS OF ROLE AGRIDOME_DIRECTION;

USE ROLE SECURITYADMIN;

GRANT ROLE AGRIDOME_DIRECTION
    TO USER AGRIDOME_TEST_DIRECTION;

GRANT ROLE AGRIDOME_VENDEUR
    TO USER AGRIDOME_TEST_VENDEUR;*

SHOW GRANTS TO USER AGRIDOME_TEST_DIRECTION;

SHOW GRANTS TO USER AGRIDOME_TEST_VENDEUR;
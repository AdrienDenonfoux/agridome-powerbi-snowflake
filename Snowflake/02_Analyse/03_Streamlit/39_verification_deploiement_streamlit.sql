-- ============================================================
-- 39_verification_deploiement_streamlit.sql
-- ============================================================
-- OBJECTIF
--   Verifier l'application apres son deploiement depuis Workspaces.
--
-- Ce fichier :
--   ne cree pas l'application ;
--   ne change pas son proprietaire ;
--   ne partage pas l'application ;
--   ne cree aucune ressource de calcul.
--
-- CIBLE ATTENDUE
--   AGRIDOME_MART.APPLICATIONS.AGRIDOME_DIRECTION
-- ============================================================


-- ============================================================
-- 0. CONTEXTE
-- ============================================================

USE ROLE SYSADMIN;

USE DATABASE AGRIDOME_MART;
USE SCHEMA APPLICATIONS;


-- ============================================================
-- 1. LISTER LES APPLICATIONS DEPLOYEES
-- ============================================================
-- Verifier :
--   le nom exact ;
--   la base et le schema ;
--   le proprietaire ;
--   les ressources de calcul affichees.
-- ============================================================

SHOW STREAMLITS IN SCHEMA AGRIDOME_MART.APPLICATIONS;


-- ============================================================
-- POINT D'ARRET
-- Continuer uniquement si l'objet suivant existe :
--
-- AGRIDOME_MART.APPLICATIONS.AGRIDOME_DIRECTION
--
-- Si le nom differe, utiliser le nom reel dans les commandes
-- suivantes. Ne pas creer une seconde application par erreur.
-- ============================================================


-- ============================================================
-- 2. DECRIRE L'APPLICATION
-- ============================================================

DESCRIBE STREAMLIT
    AGRIDOME_MART.APPLICATIONS.AGRIDOME_DIRECTION


-- ============================================================
-- 3. EXAMINER SES AUTORISATIONS
-- ============================================================

USE ROLE SECURITYADMIN;

SHOW GRANTS ON STREAMLIT
    AGRIDOME_MART.APPLICATIONS.AGRIDOME_DIRECTION;


-- ============================================================
-- 4. EXAMINER LE ROLE PROPRIETAIRE PREVU
-- ============================================================

SHOW GRANTS TO ROLE AGRIDOME_APP_DIRECTION_OWNER;


-- ============================================================
-- 5. RETOUR AU CONTEXTE DE FORMATION
-- ============================================================

USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;

USE DATABASE AGRIDOME_MART;
USE SCHEMA RESTITUTION;


-- ============================================================
-- FIN DU FICHIER
-- Aucune attribution de droits effectuee.
-- ============================================================
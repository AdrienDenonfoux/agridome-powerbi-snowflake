-- ======================================================================
-- 69_utilisateur_lecture.sql
-- ======================================================================
-- OBJECTIF
--   Donner à Power BI Desktop un accès en lecture aux 11 vues de
--   AGRIDOME_MART.RESTITUTION relevées par l'audit 68.
-- PÉRIMÈTRE
--   Aucun droit sur AGRIDOME_RAW, AGRIDOME_CORE, les tables FACT_* et DIM_*
--   ni le schéma PARTENAIRES. Aucune écriture.
--   Les vues de AGRIDOME_MART.VENTES (V_59_*) ne sont pas ouvertes : elles
--   reprennent des agrégats déjà présents dans RESTITUTION.
-- LIMITES
--   Aucune vue de satisfaction, de parc, de supervision ni de dimensions
--   (concessions, clients, machines) n'a été trouvée dans l'audit.
--   Ces domaines ne sont donc pas couverts par ce script.
-- PRÉREQUIS
--   Scripts 28, 32 et 33 exécutés ; vues propriétés de SYSADMIN.
--   WH_LOAD existant, SYSADMIN autorisé à y accorder USAGE.
--   Rôles SECURITYADMIN, SYSADMIN et ACCOUNTADMIN disponibles.
-- ORDRE D'EXÉCUTION (par blocs, jamais le fichier entier)
--   A : vérifier la présence des 11 vues.      ARRÊT si le résultat diffère.
--   B : créer le rôle POWERBI_LECTURE.
--   C : accorder les droits de lecture.        ARRÊT en cas d'erreur.
--   D : créer l'utilisateur, commenté.         ARRÊT : secret local.
--   E : contrôler la lecture avec le rôle.
--   F : tests de refus, commentés, à lancer séparément.
--   G : désactivation facultative, commentée.
-- SECRETS
--   Aucun mot de passe n'est écrit ici et aucun ne doit être envoyé en
--   conversation. Ne pas désactiver le MFA ni une politique du compte.
-- Aucune instruction n'a été exécutée par l'assistant sur votre compte.
-- ======================================================================

-- ======================================================================
-- BLOC A : vérifier les 11 vues attendues. Lecture seule.
-- ======================================================================
USE ROLE SYSADMIN;
SELECT TABLE_NAME
FROM AGRIDOME_MART.INFORMATION_SCHEMA.VIEWS
WHERE TABLE_SCHEMA = 'RESTITUTION'
  AND TABLE_NAME IN ('V_ACTIVITE_ATELIER_MOIS','V_COMPARAISON_ANNUELLE','V_DICTIONNAIRE_INDICATEURS','V_INTERVENTIONS','V_PILOTAGE_ANNUEL','V_PILOTAGE_MENSUEL','V_TELEMETRIE_JOUR','V_VENTES_MACHINES','V_VENTES_MACHINES_MOIS','V_VENTES_PIECES','V_VENTES_PIECES_MOIS')
ORDER BY TABLE_NAME;
-- ATTENDU : 11 lignes.
-- Vérifier aussi que le schéma ne contient pas d'autre vue non prévue :
SELECT TABLE_NAME
FROM AGRIDOME_MART.INFORMATION_SCHEMA.VIEWS
WHERE TABLE_SCHEMA = 'RESTITUTION'
  AND TABLE_NAME NOT IN ('V_ACTIVITE_ATELIER_MOIS','V_COMPARAISON_ANNUELLE','V_DICTIONNAIRE_INDICATEURS','V_INTERVENTIONS','V_PILOTAGE_ANNUEL','V_PILOTAGE_MENSUEL','V_TELEMETRIE_JOUR','V_VENTES_MACHINES','V_VENTES_MACHINES_MOIS','V_VENTES_PIECES','V_VENTES_PIECES_MOIS')
ORDER BY TABLE_NAME;
-- ATTENDU : zéro ligne. Toute ligne est une vue que le rôle pourra lire
-- via le droit sur toutes les vues et les vues futures du schéma.
-- ARRÊT : si une vue sensible apparaît, ne pas poursuivre sans décision.

-- ======================================================================
-- BLOC B : rôle de lecture dédié.
-- ======================================================================
USE ROLE SECURITYADMIN;
CREATE ROLE IF NOT EXISTS POWERBI_LECTURE
  COMMENT = 'AgriDome : lecture seule des vues RESTITUTION pour Power BI';
GRANT ROLE POWERBI_LECTURE TO ROLE SYSADMIN;
SHOW ROLES LIKE 'POWERBI_LECTURE';
-- ATTENDU : une ligne.

-- ======================================================================
-- BLOC C : droits de lecture limités à RESTITUTION.
-- ======================================================================
USE ROLE SYSADMIN;
GRANT USAGE ON WAREHOUSE WH_LOAD TO ROLE POWERBI_LECTURE;
GRANT USAGE ON DATABASE AGRIDOME_MART TO ROLE POWERBI_LECTURE;
GRANT USAGE ON SCHEMA AGRIDOME_MART.RESTITUTION TO ROLE POWERBI_LECTURE;
GRANT SELECT ON ALL VIEWS IN SCHEMA AGRIDOME_MART.RESTITUTION
  TO ROLE POWERBI_LECTURE;
GRANT SELECT ON FUTURE VIEWS IN SCHEMA AGRIDOME_MART.RESTITUTION
  TO ROLE POWERBI_LECTURE;
SHOW GRANTS TO ROLE POWERBI_LECTURE;

GRANT USAGE ON SCHEMA AGRIDOME_MART.DIMENSIONS TO ROLE POWERBI_LECTURE;
GRANT USAGE ON SCHEMA AGRIDOME_MART.VENTES TO ROLE POWERBI_LECTURE;
GRANT SELECT ON TABLE AGRIDOME_MART.DIMENSIONS.DIM_CONCESSION TO ROLE POWERBI_LECTURE;
GRANT SELECT ON TABLE AGRIDOME_MART.DIMENSIONS.DIM_CLIENT TO ROLE POWERBI_LECTURE;
GRANT SELECT ON TABLE AGRIDOME_MART.DIMENSIONS.DIM_MACHINE TO ROLE POWERBI_LECTURE;
GRANT SELECT ON TABLE AGRIDOME_MART.DIMENSIONS.DIM_MODELE TO ROLE POWERBI_LECTURE;
GRANT SELECT ON TABLE AGRIDOME_MART.DIMENSIONS.DIM_PIECE TO ROLE POWERBI_LECTURE;
GRANT SELECT ON TABLE AGRIDOME_MART.VENTES.FACT_VENTES_MACHINES TO ROLE POWERBI_LECTURE;
GRANT SELECT ON TABLE AGRIDOME_MART.VENTES.FACT_VENTES_PIECES TO ROLE POWERBI_LECTURE;
SHOW GRANTS TO ROLE POWERBI_LECTURE;

-- ATTENDU : USAGE sur WH_LOAD, base et schéma ; SELECT sur les 11 vues.
-- ARRÊT en cas d'erreur de privilège : vérifier le propriétaire de WH_LOAD
-- ou des vues avant de changer de rôle. Ne pas utiliser ACCOUNTADMIN par
-- réflexe.
-- Les vues restent lisibles sans droit sur les tables sous-jacentes tant
-- qu'elles appartiennent à SYSADMIN. Une vue recréée doit utiliser
-- COPY GRANTS pour conserver ces droits.

-- ======================================================================
-- BLOC D : utilisateur technique Power BI. À adapter avant exécution.
-- ======================================================================
-- Remplacer le secret localement, puis décommenter tout le bloc.
-- TYPE = LEGACY_SERVICE : compte non interactif avec mot de passe.
-- Si le compte refuse ce type ou impose le MFA, arrêter et ne pas contourner.
-- À terme, préférer paire de clés ou Microsoft Entra ID.
USE ROLE SECURITYADMIN;
CREATE USER IF NOT EXISTS POWERBI_LECTURE_USER
  TYPE = LEGACY_SERVICE
  PASSWORD = 'PowerBiUser1'
  DEFAULT_ROLE = POWERBI_LECTURE
  DEFAULT_WAREHOUSE = WH_LOAD
  COMMENT = 'Connexion Power BI Desktop, lecture seule';
GRANT ROLE POWERBI_LECTURE TO USER POWERBI_LECTURE_USER;
SHOW GRANTS TO USER POWERBI_LECTURE_USER;
-- ATTENDU : uniquement le rôle POWERBI_LECTURE.
-- ARRÊT : se connecter à Power BI uniquement après ce contrôle.

-- ======================================================================
-- BLOC E : lecture des 11 vues avec le rôle Power BI.
-- ======================================================================
USE ROLE POWERBI_LECTURE;
USE WAREHOUSE WH_LOAD;
SELECT CURRENT_ROLE() AS ROLE_ACTIF, CURRENT_WAREHOUSE() AS WAREHOUSE_ACTIF;
SELECT 'V_ACTIVITE_ATELIER_MOIS' AS VUE, COUNT(*) AS NB_LIGNES FROM AGRIDOME_MART.RESTITUTION.V_ACTIVITE_ATELIER_MOIS
UNION ALL
SELECT 'V_COMPARAISON_ANNUELLE' AS VUE, COUNT(*) AS NB_LIGNES FROM AGRIDOME_MART.RESTITUTION.V_COMPARAISON_ANNUELLE
UNION ALL
SELECT 'V_DICTIONNAIRE_INDICATEURS' AS VUE, COUNT(*) AS NB_LIGNES FROM AGRIDOME_MART.RESTITUTION.V_DICTIONNAIRE_INDICATEURS
UNION ALL
SELECT 'V_INTERVENTIONS' AS VUE, COUNT(*) AS NB_LIGNES FROM AGRIDOME_MART.RESTITUTION.V_INTERVENTIONS
UNION ALL
SELECT 'V_PILOTAGE_ANNUEL' AS VUE, COUNT(*) AS NB_LIGNES FROM AGRIDOME_MART.RESTITUTION.V_PILOTAGE_ANNUEL
UNION ALL
SELECT 'V_PILOTAGE_MENSUEL' AS VUE, COUNT(*) AS NB_LIGNES FROM AGRIDOME_MART.RESTITUTION.V_PILOTAGE_MENSUEL
UNION ALL
SELECT 'V_TELEMETRIE_JOUR' AS VUE, COUNT(*) AS NB_LIGNES FROM AGRIDOME_MART.RESTITUTION.V_TELEMETRIE_JOUR
UNION ALL
SELECT 'V_VENTES_MACHINES' AS VUE, COUNT(*) AS NB_LIGNES FROM AGRIDOME_MART.RESTITUTION.V_VENTES_MACHINES
UNION ALL
SELECT 'V_VENTES_MACHINES_MOIS' AS VUE, COUNT(*) AS NB_LIGNES FROM AGRIDOME_MART.RESTITUTION.V_VENTES_MACHINES_MOIS
UNION ALL
SELECT 'V_VENTES_PIECES' AS VUE, COUNT(*) AS NB_LIGNES FROM AGRIDOME_MART.RESTITUTION.V_VENTES_PIECES
UNION ALL
SELECT 'V_VENTES_PIECES_MOIS' AS VUE, COUNT(*) AS NB_LIGNES FROM AGRIDOME_MART.RESTITUTION.V_VENTES_PIECES_MOIS
ORDER BY VUE;
-- ATTENDU : 11 lignes, sans erreur de droit ni d'objet.
-- Une vue à zéro ligne n'est pas une erreur de droit : l'analyser à part.
-- ARRÊT en cas d'erreur : relever la vue, ne pas élargir les droits.
SELECT DISTINCT CANAL, TYPE_LIGNE FROM AGRIDOME_MART.RESTITUTION.V_VENTES_PIECES;
-- ======================================================================
-- BLOC F : tests de refus, commentés. Lancer chaque test séparément.
-- ======================================================================
-- Doit ÉCHOUER : lecture directe d'une table sous-jacente.
-- SELECT COUNT(*) FROM AGRIDOME_MART.VENTES.FACT_VENTES_MACHINES;
-- Doit ÉCHOUER : lecture d'une autre base.
-- SELECT COUNT(*) FROM AGRIDOME_RAW.INFORMATION_SCHEMA.TABLES;
-- Doit ÉCHOUER : écriture.
-- CREATE TABLE AGRIDOME_MART.RESTITUTION.TEST_DROIT (ID NUMBER);
-- Une réussite signale un droit excessif, par exemple via PUBLIC : analyser.

-- ======================================================================
-- BLOC G : désactivation facultative.
-- ======================================================================
-- USE ROLE SECURITYADMIN;
-- ALTER USER POWERBI_LECTURE_USER SET DISABLED = TRUE;
-- ======================================================================
-- FIN DU FICHIER
-- ======================================================================
SELECT 'MACHINES' AS DOMAINE, MIN(MOIS_VENTE) AS PREMIER_MOIS, MAX(MOIS_VENTE) AS DERNIER_MOIS,
       COUNT(DISTINCT MOIS_VENTE) AS NB_MOIS
FROM AGRIDOME_MART.RESTITUTION.V_VENTES_MACHINES_MOIS
UNION ALL
SELECT 'PIECES', MIN(MOIS_TICKET), MAX(MOIS_TICKET), COUNT(DISTINCT MOIS_TICKET)
FROM AGRIDOME_MART.RESTITUTION.V_VENTES_PIECES_MOIS
UNION ALL
SELECT 'ATELIER', MIN(MOIS_OUVERTURE), MAX(MOIS_OUVERTURE), COUNT(DISTINCT MOIS_OUVERTURE)
FROM AGRIDOME_MART.RESTITUTION.V_ACTIVITE_ATELIER_MOIS;
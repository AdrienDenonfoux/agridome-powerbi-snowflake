-- ============================================================
-- 31_roles_acces_restitution.sql
-- ============================================================
-- OBJECTIF
--   Donner des accès de consultation aux profils métier.
--
-- PÉRIMÈTRE
--   Vues du schéma AGRIDOME_MART.RESTITUTION.
--   Warehouse WH_LOAD existant.
--
-- EXCLUSIONS
--   Aucun accès direct accordé à RAW.
--   Aucun accès direct accordé à CORE ou AUDIT.
--   Aucun SELECT accordé sur les tables de faits/dimensions.
--   Aucun droit d'écriture.
--   Aucun filtrage par concession.
--   Aucune politique de masquage.
--   Aucune attribution automatique à un utilisateur.
--
-- IMPORTANT
--   Ce script ajoute des droits.
--   Il ne certifie pas l'absence de droits antérieurs.
--   Les rôles existants doivent être examinés avant réutilisation.
-- ============================================================


-- ============================================================
-- 0. INSPECTER L'EXISTANT
-- ============================================================

USE ROLE SECURITYADMIN;


SHOW ROLES LIKE 'AGRIDOME_%';

SHOW GRANTS TO ROLE PUBLIC;


-- Vérifier notamment que PUBLIC ne donne pas déjà des accès
-- généraux incompatibles avec la séparation recherchée.
--
-- Ne pas révoquer globalement les droits de PUBLIC sans analyser
-- l'impact sur les autres utilisateurs et projets.


-- ============================================================
-- 1. CRÉER LES RÔLES
-- ============================================================
-- IF NOT EXISTS évite de recréer les rôles.
-- Il ne supprime aucun privilège d'un rôle déjà existant.
-- ============================================================

CREATE ROLE IF NOT EXISTS AGRIDOME_RESTITUTION_BASE
    COMMENT = 'Droits techniques communs de consultation restitution';

CREATE ROLE IF NOT EXISTS AGRIDOME_VENDEUR
    COMMENT = 'Consultation des syntheses commerciales mensuelles';

CREATE ROLE IF NOT EXISTS AGRIDOME_ATELIER
    COMMENT = 'Consultation synthese atelier et telemetrie journaliere';

CREATE ROLE IF NOT EXISTS AGRIDOME_DIRECTION
    COMMENT = 'Consultation des sept vues de restitution validees';


-- Inspecter avant de continuer si ces rôles existaient déjà.

SHOW GRANTS TO ROLE AGRIDOME_RESTITUTION_BASE;

SHOW GRANTS TO ROLE AGRIDOME_VENDEUR;

SHOW GRANTS TO ROLE AGRIDOME_ATELIER;

SHOW GRANTS TO ROLE AGRIDOME_DIRECTION;


-- ============================================================
-- POINT D'ARRÊT
-- Si ces rôles ont déjà des droits ou héritages inattendus,
-- les examiner avant d'ajouter les droits ci-dessous.
-- ============================================================


-- ============================================================
-- 2. DROITS TECHNIQUES COMMUNS
-- ============================================================
-- USAGE seulement :
--   pas de MODIFY ou OPERATE sur le warehouse ;
--   pas de CREATE SCHEMA ;
--   pas de CREATE TABLE ou CREATE VIEW.
-- ============================================================

GRANT USAGE
    ON WAREHOUSE WH_LOAD
    TO ROLE AGRIDOME_RESTITUTION_BASE;

GRANT USAGE
    ON DATABASE AGRIDOME_MART
    TO ROLE AGRIDOME_RESTITUTION_BASE;

GRANT USAGE
    ON SCHEMA AGRIDOME_MART.RESTITUTION
    TO ROLE AGRIDOME_RESTITUTION_BASE;


-- ============================================================
-- 3. HÉRITAGE DES DROITS COMMUNS
-- ============================================================

GRANT ROLE AGRIDOME_RESTITUTION_BASE
    TO ROLE AGRIDOME_VENDEUR;

GRANT ROLE AGRIDOME_RESTITUTION_BASE
    TO ROLE AGRIDOME_ATELIER;

GRANT ROLE AGRIDOME_RESTITUTION_BASE
    TO ROLE AGRIDOME_DIRECTION;


-- ============================================================
-- 4. PROFIL VENDEUR
-- ============================================================
-- Synthèses commerciales uniquement.
-- Pas d'accès aux clients nominatifs dans les vues détaillées.
-- ============================================================

GRANT SELECT
    ON VIEW AGRIDOME_MART.RESTITUTION.V_VENTES_MACHINES_MOIS
    TO ROLE AGRIDOME_VENDEUR;

GRANT SELECT
    ON VIEW AGRIDOME_MART.RESTITUTION.V_VENTES_PIECES_MOIS
    TO ROLE AGRIDOME_VENDEUR;


-- ============================================================
-- 5. PROFIL ATELIER
-- ============================================================
-- Synthèse atelier et télémétrie par machine/jour.
-- Pas d'accès à la vue détaillée des interventions à ce stade.
-- ============================================================

GRANT SELECT
    ON VIEW AGRIDOME_MART.RESTITUTION.V_ACTIVITE_ATELIER_MOIS
    TO ROLE AGRIDOME_ATELIER;

GRANT SELECT
    ON VIEW AGRIDOME_MART.RESTITUTION.V_TELEMETRIE_JOUR
    TO ROLE AGRIDOME_ATELIER;


-- ============================================================
-- 6. PROFIL DIRECTION
-- ============================================================
-- Liste explicite des sept vues.
-- Aucun ALL VIEWS et aucun FUTURE VIEWS.
-- ============================================================

GRANT SELECT
    ON VIEW AGRIDOME_MART.RESTITUTION.V_VENTES_MACHINES
    TO ROLE AGRIDOME_DIRECTION;

GRANT SELECT
    ON VIEW AGRIDOME_MART.RESTITUTION.V_VENTES_PIECES
    TO ROLE AGRIDOME_DIRECTION;

GRANT SELECT
    ON VIEW AGRIDOME_MART.RESTITUTION.V_INTERVENTIONS
    TO ROLE AGRIDOME_DIRECTION;

GRANT SELECT
    ON VIEW AGRIDOME_MART.RESTITUTION.V_TELEMETRIE_JOUR
    TO ROLE AGRIDOME_DIRECTION;

GRANT SELECT
    ON VIEW AGRIDOME_MART.RESTITUTION.V_VENTES_MACHINES_MOIS
    TO ROLE AGRIDOME_DIRECTION;

GRANT SELECT
    ON VIEW AGRIDOME_MART.RESTITUTION.V_VENTES_PIECES_MOIS
    TO ROLE AGRIDOME_DIRECTION;

GRANT SELECT
    ON VIEW AGRIDOME_MART.RESTITUTION.V_ACTIVITE_ATELIER_MOIS
    TO ROLE AGRIDOME_DIRECTION;


-- ============================================================
-- 7. RATTACHER LES PROFILS À SYSADMIN
-- ============================================================
-- SYSADMIN hérite des profils.
-- Les profils n'héritent pas de SYSADMIN.
-- ============================================================

GRANT ROLE AGRIDOME_VENDEUR
    TO ROLE SYSADMIN;

GRANT ROLE AGRIDOME_ATELIER
    TO ROLE SYSADMIN;

GRANT ROLE AGRIDOME_DIRECTION
    TO ROLE SYSADMIN;


-- ============================================================
-- 8. CONTRÔLER LES PRIVILÈGES ET LA HIÉRARCHIE
-- ============================================================
-- TO ROLE : droits et rôles reçus.
-- OF ROLE : destinataires du rôle.
-- ============================================================

SHOW GRANTS TO ROLE AGRIDOME_RESTITUTION_BASE;

SHOW GRANTS TO ROLE AGRIDOME_VENDEUR;

SHOW GRANTS TO ROLE AGRIDOME_ATELIER;

SHOW GRANTS TO ROLE AGRIDOME_DIRECTION;


SHOW GRANTS OF ROLE AGRIDOME_RESTITUTION_BASE;

SHOW GRANTS OF ROLE AGRIDOME_VENDEUR;

SHOW GRANTS OF ROLE AGRIDOME_ATELIER;

SHOW GRANTS OF ROLE AGRIDOME_DIRECTION;


-- ============================================================
-- 9. ATTRIBUTION À DES UTILISATEURS : MANUELLE ET OPTIONNELLE
-- ============================================================
-- Ne pas exécuter avec les identifiants d'exemple.
-- Remplacer par des utilisateurs Snowflake existants et validés.
--
-- GRANT ROLE AGRIDOME_VENDEUR
--     TO USER UTILISATEUR_VENDEUR;
--
-- GRANT ROLE AGRIDOME_ATELIER
--     TO USER UTILISATEUR_ATELIER;
--
-- GRANT ROLE AGRIDOME_DIRECTION
--     TO USER UTILISATEUR_DIRECTION;


-- ============================================================
-- 10. OPTION FORMATION : ATTRIBUER LES PROFILS AU COMPTE COURANT
-- ============================================================
-- Facultatif : utile pour tester depuis ton compte de formation.
-- Tout le bloc reste commenté.
--
-- Attribue les trois rôles à ton compte, pas à un utilisateur
-- fictif. Ne pas utiliser comme attribution métier en production.
--
-- USE ROLE SECURITYADMIN;
--
-- SET UTILISATEUR_TEST = (SELECT CURRENT_USER());
--
-- GRANT ROLE AGRIDOME_VENDEUR
--     TO USER IDENTIFIER($UTILISATEUR_TEST);
--
-- GRANT ROLE AGRIDOME_ATELIER
--     TO USER IDENTIFIER($UTILISATEUR_TEST);
--
-- GRANT ROLE AGRIDOME_DIRECTION
--     TO USER IDENTIFIER($UTILISATEUR_TEST);


-- ============================================================
-- 11. TEST VENDEUR : APRÈS ATTRIBUTION DU RÔLE
-- ============================================================
-- Exécuter manuellement le bloc, requête par requête.
-- Désactiver les rôles secondaires pour isoler le test.
--
-- USE ROLE AGRIDOME_VENDEUR;
-- USE SECONDARY ROLES NONE;
-- USE WAREHOUSE WH_LOAD;
--
-- SELECT
--     CURRENT_ROLE(),
--     CURRENT_SECONDARY_ROLES();
--
-- Cette lecture doit réussir :
--
-- SELECT
--     MOIS_VENTE,
--     NOM_CONCESSION_VENTE,
--     NB_VENTES_LIVREES,
--     MONTANT_VENTES_LIVREES_HT
-- FROM AGRIDOME_MART.RESTITUTION.V_VENTES_MACHINES_MOIS
-- ORDER BY MOIS_VENTE, NOM_CONCESSION_VENTE
-- LIMIT 20;
--
-- Ces lectures doivent échouer si aucun autre accès,
-- notamment via PUBLIC, ne les autorise :
--
-- SELECT *
-- FROM AGRIDOME_MART.RESTITUTION.V_INTERVENTIONS
-- LIMIT 1;
--
-- SELECT *
-- FROM AGRIDOME_MART.VENTES.FACT_VENTES_MACHINES
-- LIMIT 1;
--
-- SELECT *
-- FROM AGRIDOME_CORE.CLIENTS.CLIENTS
-- LIMIT 1;


-- ============================================================
-- 12. TEST ATELIER : APRÈS ATTRIBUTION DU RÔLE
-- ============================================================
--
-- USE ROLE AGRIDOME_ATELIER;
-- USE SECONDARY ROLES NONE;
-- USE WAREHOUSE WH_LOAD;
--
-- Cette lecture doit réussir :
--
-- SELECT
--     MOIS_OUVERTURE,
--     NOM_CONCESSION_INTERVENTION,
--     NB_OR,
--     TOTAL_HEURES_MO
-- FROM AGRIDOME_MART.RESTITUTION.V_ACTIVITE_ATELIER_MOIS
-- ORDER BY MOIS_OUVERTURE, NOM_CONCESSION_INTERVENTION
-- LIMIT 20;
--
-- Cette lecture doit également réussir :
--
-- SELECT
--     NUMERO_SERIE,
--     DATE_JOUR_UTC,
--     NB_MESSAGES,
--     TEMP_LIQUIDE_MOYENNE_C
-- FROM AGRIDOME_MART.RESTITUTION.V_TELEMETRIE_JOUR
-- LIMIT 20;
--
-- Cette lecture doit échouer en l'absence d'autres droits :
--
-- SELECT *
-- FROM AGRIDOME_MART.RESTITUTION.V_VENTES_PIECES
-- LIMIT 1;


-- ============================================================
-- 13. TEST DIRECTION : APRÈS ATTRIBUTION DU RÔLE
-- ============================================================
--
-- USE ROLE AGRIDOME_DIRECTION;
-- USE SECONDARY ROLES NONE;
-- USE WAREHOUSE WH_LOAD;
--
-- Cette lecture doit réussir :
--
-- SELECT
--     VENTE_ID,
--     DATE_VENTE,
--     RAISON_SOCIALE,
--     NOM_CONCESSION_VENTE,
--     MONTANT_VENTES_LIVREES_HT
-- FROM AGRIDOME_MART.RESTITUTION.V_VENTES_MACHINES
-- ORDER BY DATE_VENTE DESC
-- LIMIT 20;
--
-- L'accès direct à CORE doit toujours échouer
-- en l'absence d'autres droits :
--
-- SELECT *
-- FROM AGRIDOME_CORE.CLIENTS.CLIENTS
-- LIMIT 1;


-- ============================================================
-- 14. RETOUR AU CONTEXTE ADMINISTRATIF
-- ============================================================

USE ROLE SYSADMIN;

USE WAREHOUSE WH_LOAD;

USE DATABASE AGRIDOME_MART;

USE SCHEMA RESTITUTION;


-- ============================================================
-- FIN DU FICHIER
-- ============================================================
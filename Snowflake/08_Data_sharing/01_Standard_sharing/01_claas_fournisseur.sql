-- ============================================================
-- 01_claas_fournisseur.sql
-- Créer la vue sécurisée et le SHARE côté AgriDôme.
-- ============================================================
-- PRÉREQUIS
-- - Sources MART existantes : V_INTERVENTIONS, DIM_MACHINE, DIM_MODELE.
-- - Clés uniques : OR_ID, NUMERO_SERIE dans DIM_MACHINE, MODELE_ID dans DIM_MODELE.
-- - SYSADMIN autorisé à lire les sources et créer la vue ; ACCOUNTADMIN disponible.
-- EXÉCUTER PAR BLOCS : PAS TOUT LE FICHIER EN UNE FOIS.
-- A : publier la vue. B : créer le SHARE et attribuer les droits.
-- ARRÊT : obtenir le compte destinataire avant C.
-- C : ajouter le compte consommateur de la même région.
-- Aucun utilisateur partenaire local nécessaire. Aucune modification métier.
-- ============================================================

-- ============================================================
-- BLOC A : vue sécurisée atelier Claas.
-- ============================================================
USE ROLE SYSADMIN;
CREATE SCHEMA IF NOT EXISTS AGRIDOME_MART.PARTENAIRES;

-- IF NOT EXISTS permet de conserver la vue du précédent exercice.
-- Pour cette première installation, sa définition doit être celle ci-dessous.
CREATE SECURE VIEW IF NOT EXISTS AGRIDOME_MART.PARTENAIRES.V_CLAAS_ATELIER_MOIS
AS
SELECT i.MOIS_OUVERTURE,m.MODELE_ID,m.MARQUE,m.MODELE,
       COUNT(*) AS NB_OR,
       COUNT(DISTINCT i.NUMERO_SERIE) AS NB_MACHINES_CONCERNEES,
       SUM(i.TEMPS_MO_H) AS TOTAL_HEURES_MO,
       COUNT(i.TEMPS_MO_H) AS NB_OR_AVEC_TEMPS_MO,
       COUNT_IF(i.ETAT_CLOTURE='CLOTURE') AS NB_OR_ACTUELLEMENT_CLOTURES
FROM AGRIDOME_MART.RESTITUTION.V_INTERVENTIONS i
JOIN AGRIDOME_MART.DIMENSIONS.DIM_MACHINE p ON i.NUMERO_SERIE=p.NUMERO_SERIE
JOIN AGRIDOME_MART.DIMENSIONS.DIM_MODELE m ON p.MODELE_ID=m.MODELE_ID
WHERE UPPER(TRIM(m.MARQUE))='CLAAS' AND i.MOIS_OUVERTURE IS NOT NULL
GROUP BY i.MOIS_OUVERTURE,m.MODELE_ID,m.MARQUE,m.MODELE;
-- Les correspondances manquantes sont exclues, pas attribuées à Claas.
-- Heures et clôtures actuelles d'OR regroupés par mois d'ouverture :
-- ni CA facturé, ni travail réalisé durant le mois, ni taux de panne.
-- Les nombres distincts de machines ne sont pas additifs entre mois.
-- Petits groupes conservés pour ce jeu fictif : pas de garantie d'anonymat.

-- ============================================================
-- BLOC B : créer le SHARE et accorder la seule vue publiée.
-- ============================================================
USE ROLE ACCOUNTADMIN;
-- Sans OR REPLACE pour ne pas effacer une configuration existante.
CREATE SHARE IF NOT EXISTS AGRIDOME_CLAAS_ATELIER_SHARE
    COMMENT='Formation AgriDôme : suivi agrégé atelier Claas';
    
GRANT USAGE ON DATABASE AGRIDOME_MART TO SHARE AGRIDOME_CLAAS_ATELIER_SHARE;
GRANT USAGE ON SCHEMA AGRIDOME_MART.PARTENAIRES TO SHARE AGRIDOME_CLAAS_ATELIER_SHARE;
GRANT SELECT ON VIEW AGRIDOME_MART.PARTENAIRES.V_CLAAS_ATELIER_MOIS
    TO SHARE AGRIDOME_CLAAS_ATELIER_SHARE;
    
-- Toutes les sources de la vue sont dans AGRIDOME_MART.
-- Aucun SELECT accordé au SHARE sur les faits ou dimensions.
SHOW GRANTS TO SHARE AGRIDOME_CLAAS_ATELIER_SHARE;
-- Si le SHARE existait déjà, vérifier qu'il ne publie rien d'autre.
SELECT CURRENT_ORGANIZATION_NAME() AS ORGANISATION_FOURNISSEUR,
       CURRENT_ACCOUNT_NAME() AS COMPTE_FOURNISSEUR,
       CURRENT_REGION() AS REGION_FOURNISSEUR;

-- ============================================================
-- BLOC C : ajouter le compte consommateur.
-- ============================================================
-- ARRÊT : il faut un AUTRE compte Snowflake, pas un utilisateur local.
-- Remplacer les deux identifiants puis décommenter l'instruction.
-- Le compte doit être dans la même région pour ce partage direct.

ALTER SHARE AGRIDOME_CLAAS_ATELIER_SHARE
    ADD ACCOUNTS = ORG_CONSOMMATEUR.COMPTE_CONSOMMATEUR;
    
SHOW GRANTS OF SHARE AGRIDOME_CLAAS_ATELIER_SHARE;

-- Retrait facultatif, à adapter avant exécution :
ALTER SHARE AGRIDOME_CLAAS_ATELIER_SHARE
    REMOVE ACCOUNTS = ORG_CONSOMMATEUR.COMPTE_CONSOMMATEUR;
-- ============================================================
-- FIN DU FICHIER FOURNISSEUR
-- ============================================================

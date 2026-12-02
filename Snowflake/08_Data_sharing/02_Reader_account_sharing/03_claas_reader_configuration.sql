-- =====================================================================
-- 03_claas_reader_configuration.sql
-- COMPTE LECTEUR UNIQUEMENT : import, warehouse, rôle et utilisateur.
-- =====================================================================
-- PRÉREQUIS
-- - Reader provisionné et ajouté au SHARE par le fournisseur.
-- - Connexion au READER avec CLAAS_READER_ADMIN.
-- - Identifiant du fournisseur relevé dans le script 02, bloc A.
-- ORDRE : A, ARRÊT pour adapter B, B, C, D, ARRÊT pour E, E, F.
-- Les commandes contenant des valeurs à remplacer sont commentées.
-- Ne pas exécuter dans le compte AgriDôme fournisseur.

-- =====================================================================
-- BLOC A : vérifier la session et le partage entrant.
-- =====================================================================
USE ROLE ACCOUNTADMIN;
SELECT CURRENT_USER(), CURRENT_ACCOUNT_NAME(), CURRENT_REGION();
SHOW SHARES;
-- Attendu : partage entrant AGRIDOME_CLAAS_ATELIER_SHARE.
-- ARRÊT : relever le fournisseur exact et adapter le bloc B.

-- =====================================================================
-- BLOC B : importer la base partagée, UNE FOIS.
-- =====================================================================
-- Remplacer ORG_FOURNISSEUR.COMPTE_FOURNISSEUR puis décommenter :
DESC SHARE HNAHWAR.PE90415.AGRIDOME_CLAAS_ATELIER_SHARE;
CREATE DATABASE AGRIDOME_CLAAS_RECUE
    FROM SHARE HNAHWAR.PE90415.AGRIDOME_CLAAS_ATELIER_SHARE;
-- Attendu : base importée, en lecture seule. Aucun COPY INTO nécessaire.

-- =====================================================================
-- BLOC C : préparer la limitation des crédits AVANT toute requête métier.
-- =====================================================================
-- Quota pédagogique indicatif : 5 crédits par mois, à ajuster au budget.
-- Ce moniteur n'est pas une garantie de plafond financier exact :
-- la détection et la suspension peuvent autoriser un dépassement.
CREATE RESOURCE MONITOR CLAAS_READER_RM
    WITH CREDIT_QUOTA = 5
         FREQUENCY = MONTHLY
         START_TIMESTAMP = IMMEDIATELY
    TRIGGERS ON 100 PERCENT DO SUSPEND_IMMEDIATE;

CREATE WAREHOUSE READ_WH
    WITH WAREHOUSE_SIZE = 'X-SMALL'
         AUTO_SUSPEND = 60
         AUTO_RESUME = TRUE
         INITIALLY_SUSPENDED = TRUE;
ALTER WAREHOUSE READ_WH SET RESOURCE_MONITOR = CLAAS_READER_RM;
ALTER WAREHOUSE READ_WH SET STATEMENT_TIMEOUT_IN_SECONDS = 300;
-- Arrêter en cas d'erreur : vérifier les objets existants, ne pas les
-- remplacer aveuglément et ne pas interroger sans moniteur associé.

-- =====================================================================
-- BLOC D : accorder les droits à un rôle dédié, pas à PUBLIC.
-- =====================================================================
CREATE ROLE IF NOT EXISTS CLAAS_LECTURE;
GRANT ROLE CLAAS_LECTURE TO ROLE SYSADMIN;
GRANT USAGE ON WAREHOUSE READ_WH TO ROLE CLAAS_LECTURE;
GRANT IMPORTED PRIVILEGES ON DATABASE AGRIDOME_CLAAS_RECUE
    TO ROLE CLAAS_LECTURE;
-- Attendu : accès aux seuls objets publiés dans la base importée.

-- =====================================================================
-- BLOC E : utilisateur MYRIAM, création UNE FOIS après adaptation.
-- =====================================================================
-- Remplacer le secret puis décommenter toutes les lignes du bloc :
CREATE USER MYRIAM
    TYPE = PERSON
    PASSWORD = 'w>cfA*,?6jZsc$='
    MUST_CHANGE_PASSWORD = TRUE
    DEFAULT_ROLE = CLAAS_LECTURE
    DEFAULT_WAREHOUSE = READ_WH;
GRANT ROLE CLAAS_LECTURE TO USER MYRIAM;
-- ARRÊT : ouvrir une autre fenêtre privée sur l'URL du READER.
-- Connexion MYRIAM, changement de mot de passe et MFA si demandé.
-- Ne pas réutiliser le mot de passe de l'administrateur du reader.

-- =====================================================================
-- BLOC F : NOUVELLE SESSION MYRIAM DANS LE READER.
-- =====================================================================
-- Exécuter uniquement après connexion en tant que MYRIAM :
USE ROLE CLAAS_LECTURE;
USE SECONDARY ROLES NONE;
USE WAREHOUSE READ_WH;
SELECT CURRENT_USER(), CURRENT_ROLE(), CURRENT_WAREHOUSE();
SELECT *
FROM AGRIDOME_CLAAS_RECUE.PARTENAIRES.V_CLAAS_ATELIER_MOIS
ORDER BY MOIS_OUVERTURE DESC;
-- Attendu : agrégats atelier Claas, sans clients ni numéros de série.
-- Les heures sont regroupées par mois d'ouverture des OR : pas par mois
-- de réalisation effective du travail. Les machines ne sont pas additives.

-- =====================================================================
-- BLOC G FACULTATIF : session ADMINISTRATEUR DU READER, fin du labo.
-- =====================================================================
USE ROLE ACCOUNTADMIN;
ALTER USER MYRIAM SET DISABLED = TRUE;
ALTER WAREHOUSE READ_WH SET AUTO_RESUME = FALSE;
ALTER WAREHOUSE READ_WH SUSPEND;
-- Ne pas supprimer le compte sans avoir évalué les conséquences.
-- =====================================================================


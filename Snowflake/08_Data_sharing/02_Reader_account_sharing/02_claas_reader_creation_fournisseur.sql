-- =====================================================================
-- 02_claas_reader_creation_fournisseur.sql
-- COMPTE FOURNISSEUR AGRIDÔME : création du compte lecteur et rattachement.
-- =====================================================================
-- PRÉREQUIS
-- 1. Blocs A et B de 01_claas_fournisseur.sql exécutés avec succès.
-- 2. SHARE AGRIDOME_CLAAS_ATELIER_SHARE existant et droits vérifiés.
-- 3. ACCOUNTADMIN disponible ; fonctionnalité autorisée dans le compte.
-- ORDRE : A, puis B après remplacement du secret, ARRÊT, puis C.
-- Ne pas exécuter tout le fichier : identifiants et mot de passe à adapter.
-- Aucune commande n'a été exécutée sur votre compte par l'assistant.

-- =====================================================================
-- BLOC A : vérifier les comptes et noter l'identifiant fournisseur.
-- =====================================================================
USE ROLE ACCOUNTADMIN;
SHOW MANAGED ACCOUNTS;
SHOW GRANTS TO SHARE AGRIDOME_CLAAS_ATELIER_SHARE;
SELECT CURRENT_ORGANIZATION_NAME() AS ORGANISATION_FOURNISSEUR,
       CURRENT_ACCOUNT_NAME() AS COMPTE_FOURNISSEUR;
-- Si AGRIDOME_CLAAS_READER existe déjà : ne pas le recréer, relever ses
-- informations et passer au bloc C.

-- =====================================================================
-- BLOC B : créer le reader account, UNE FOIS seulement.
-- =====================================================================
-- Remplacer le mot de passe par un secret fort, unique, conservé localement.
-- Ne pas envoyer ce secret, ni un code MFA, dans la conversation.
-- Décommenter les lignes ci-dessous après adaptation :
CREATE MANAGED ACCOUNT AGRIDOME_CLAAS_READER
    ADMIN_NAME = CLAAS_READER_ADMIN,
    ADMIN_PASSWORD = 'ClassReaderAdmin1',
    TYPE = READER,
    COMMENT = 'Formation AgriDôme : partenaire atelier Claas';

-- ARRÊT : le provisionnement peut prendre jusqu'à cinq minutes.
-- Conserver l'URL et l'identifiant du compte renvoyés par Snowflake.
SHOW MANAGED ACCOUNTS;


-- =====================================================================
-- BLOC C : autoriser le compte lecteur dans le SHARE.
-- =====================================================================
-- Remplacer READER_ACCOUNT_LOCATOR par le locator du reader créé,
-- visible dans les informations du compte, puis décommenter :
ALTER SHARE AGRIDOME_CLAAS_ATELIER_SHARE
    ADD ACCOUNTS = MV51339; -- READER_ACCOUNT_LOCATOR

-- UNIQUEMENT si une restriction d'édition/conformité bloque ce partage,
-- après validation explicite des implications, utiliser CETTE variante
-- à la place de la précédente (pas les deux systématiquement) :
-- ALTER SHARE AGRIDOME_CLAAS_ATELIER_SHARE
--     ADD ACCOUNTS = READER_ACCOUNT_LOCATOR SHARE_RESTRICTIONS = FALSE;

SHOW GRANTS OF SHARE AGRIDOME_CLAAS_ATELIER_SHARE;
-- Attendu après l'ajout : le compte lecteur figure comme destinataire.
-- ARRÊT : ouvrir l'URL du compte lecteur dans une fenêtre privée,
-- se connecter avec CLAAS_READER_ADMIN et le secret défini au bloc B.
-- Suivre les exigences d'authentification/MFA affichées par Snowflake.
-- Exécuter ensuite 03_claas_reader_configuration.sql DANS LE READER.

-- =====================================================================
-- FIN : les crédits de calcul du reader sont facturés au fournisseur.
-- Le script suivant prévoit un warehouse X-SMALL et un resource monitor.
-- =====================================================================

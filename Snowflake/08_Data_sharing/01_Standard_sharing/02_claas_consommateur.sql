-- ============================================================
-- 02_claas_consommateur.sql
-- Importer et lire le SHARE depuis le compte destinataire.
-- ============================================================
-- PRÉREQUIS
-- - AUTRE compte Snowflake, ajouté au SHARE par le fournisseur.
-- - ACCOUNTADMIN ou privilèges équivalents ; warehouse consommateur disponible.
-- EXÉCUTER PAR BLOCS : PAS TOUT LE FICHIER EN UNE FOIS.
-- A : identifier le SHARE reçu. B : importer après adaptation du fournisseur.
-- C : lire après sélection d'un warehouse autorisé.
-- Ne pas exécuter dans le compte fournisseur AgriDôme.
-- Les commandes à adapter sont volontairement commentées.
-- ============================================================

-- ============================================================
-- BLOC A : identifier le partage reçu.
-- ============================================================
USE ROLE ACCOUNTADMIN;
SHOW SHARES;
-- Relever le fournisseur exact du SHARE AGRIDOME_CLAAS_ATELIER_SHARE.

-- ============================================================
-- BLOC B : créer la base importée.
-- ============================================================
-- Remplacer ORG_FOURNISSEUR.COMPTE_FOURNISSEUR puis décommenter.
CREATE DATABASE AGRIDOME_CLAAS_RECUE
FROM SHARE ORG_FOURNISSEUR.COMPTE_FOURNISSEUR.AGRIDOME_CLAAS_ATELIER_SHARE;
-- Pas de stage, de COPY INTO ni de copie des tables : accès en lecture seule.

-- ============================================================
-- BLOC C : consulter la vue avec le warehouse du consommateur.
-- ============================================================
-- Remplacer le nom du warehouse puis décommenter les commandes.
USE WAREHOUSE WAREHOUSE_CONSOMMATEUR;
SELECT MOIS_OUVERTURE,MODELE_ID,MARQUE,MODELE,NB_OR,NB_MACHINES_CONCERNEES,
       TOTAL_HEURES_MO,NB_OR_AVEC_TEMPS_MO,NB_OR_ACTUELLEMENT_CLOTURES
FROM AGRIDOME_CLAAS_RECUE.PARTENAIRES.V_CLAAS_ATELIER_MOIS
ORDER BY MOIS_OUVERTURE DESC,MODELE_ID;
-- ============================================================
-- FIN DU FICHIER CONSOMMATEUR
-- ============================================================

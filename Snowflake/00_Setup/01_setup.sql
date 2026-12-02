-- ============================================================
-- Projet : AgriDôme Data Platform
-- Script : 01_setup.sql
-- Objectif : créer le socle et les espaces de la plateforme,
--            préparer le calcul et son suivi de consommation.
-- ============================================================
--
-- Relançable : CREATE ... IF NOT EXISTS ne remplace pas l'existant.
-- ALTER WAREHOUSE réassocie seulement WH_LOAD à RM_AGRIDOME.
--
-- Ce fichier crée warehouses / monitor / bases / schémas uniquement.
-- La création des TABLES IF NOT EXISTS doit figurer dans les scripts
-- d'initialisation des flux AVANT les objets qui en dépendent :
-- tables -> formats/stages -> pipes/streams/vues -> procédures/tasks.
--
-- Si le monitor existe déjà, ni ses seuils ni son quota ne sont modifiés.
-- Si WH_LOAD existe déjà, ses taille/autosuspend/autoresume sont conservés.
-- ============================================================

-- ============================================================
-- 1. WAREHOUSE DE CHARGEMENT ET TRAITEMENT
-- ============================================================
USE ROLE SYSADMIN;

CREATE WAREHOUSE IF NOT EXISTS WH_LOAD
    WAREHOUSE_SIZE = 'XSMALL'
    AUTO_SUSPEND = 60
    AUTO_RESUME = TRUE
    INITIALLY_SUSPENDED = TRUE;

-- ============================================================
-- 2. RESOURCE MONITOR
-- Quota de départ formation : 10 crédits / mois.
-- Les notifications exigent l'activation des préférences adéquates
-- et, pour les emails, une adresse vérifiée des destinataires.
-- Les nouvelles notifications ci-dessous ne sont installées que si
-- RM_AGRIDOME n'existe pas encore. Pas de remise à zéro de l'existant.
-- ============================================================
USE ROLE ACCOUNTADMIN;

CREATE RESOURCE MONITOR IF NOT EXISTS RM_AGRIDOME
    WITH CREDIT_QUOTA = 20
    FREQUENCY = MONTHLY
    START_TIMESTAMP = IMMEDIATELY
    TRIGGERS
        ON 80 PERCENT DO NOTIFY
        ON 90 PERCENT DO NOTIFY
        ON 100 PERCENT DO SUSPEND;

-- ============================================================
-- 3. ASSOCIATION AU WAREHOUSE
-- Aucun autre warehouse n'est créé ou réaffecté par ce script.
-- ============================================================
ALTER WAREHOUSE WH_LOAD
    SET RESOURCE_MONITOR = RM_AGRIDOME;

-- ============================================================
-- 4. BASES DE DONNÉES
-- Les commentaires de création ne sont pas modifiés si l'objet existe.
-- ============================================================
USE ROLE SYSADMIN;

CREATE TRANSIENT DATABASE IF NOT EXISTS AGRIDOME_RAW
    COMMENT = 'Donnees brutes, ingestion cloud et file de capture persistante';

CREATE DATABASE IF NOT EXISTS AGRIDOME_CORE
    COMMENT = 'Donnees metier nettoyees et typees, preparation et audit';

CREATE DATABASE IF NOT EXISTS AGRIDOME_MART
    COMMENT = 'Dimensions, faits et vues pour les analyses et restitutions';

-- ============================================================
-- 5. SCHÉMAS RAW :
-- ============================================================
CREATE SCHEMA IF NOT EXISTS AGRIDOME_RAW.INGESTION;
CREATE SCHEMA IF NOT EXISTS AGRIDOME_RAW.REFERENTIELS;
CREATE SCHEMA IF NOT EXISTS AGRIDOME_RAW.CLIENTS;
CREATE SCHEMA IF NOT EXISTS AGRIDOME_RAW.PARC;
CREATE SCHEMA IF NOT EXISTS AGRIDOME_RAW.VENTES;
CREATE SCHEMA IF NOT EXISTS AGRIDOME_RAW.CATALOGUE;
CREATE SCHEMA IF NOT EXISTS AGRIDOME_RAW.ATELIERS;
CREATE SCHEMA IF NOT EXISTS AGRIDOME_RAW.TELEMETRIE;

-- ============================================================
-- 6. SCHÉMAS RAW : INGESTION MULTICLOUD ET BUFFER
-- Ajouts pour les scripts cloud.
-- Un schéma seul ne configure aucun accès à un fournisseur cloud.
-- ============================================================

-- Ancien périmètre de test AWS, conservé sans activer ce flux.
CREATE SCHEMA IF NOT EXISTS AGRIDOME_RAW.AWS_INGESTION;

-- Stage et RAW ventes machines, pipe et stream Azure.
CREATE SCHEMA IF NOT EXISTS AGRIDOME_RAW.AZURE_INGESTION;

-- Stage et RAW ventes pièces, pipe et stream GCP.
CREATE SCHEMA IF NOT EXISTS AGRIDOME_RAW.GCP_INGESTION;

-- File persistante STREAM_INBOX, créée par son script dédié.
CREATE SCHEMA IF NOT EXISTS AGRIDOME_RAW.CLOUD_BUFFER;

-- ============================================================
-- 7. SCHÉMAS CORE
-- ============================================================
CREATE SCHEMA IF NOT EXISTS AGRIDOME_CORE.AUDIT;
CREATE SCHEMA IF NOT EXISTS AGRIDOME_CORE.REFERENTIELS;
CREATE SCHEMA IF NOT EXISTS AGRIDOME_CORE.CLIENTS;
CREATE SCHEMA IF NOT EXISTS AGRIDOME_CORE.CATALOGUE;
CREATE SCHEMA IF NOT EXISTS AGRIDOME_CORE.VENTES;
CREATE SCHEMA IF NOT EXISTS AGRIDOME_CORE.PARC;
CREATE SCHEMA IF NOT EXISTS AGRIDOME_CORE.ATELIERS;
CREATE SCHEMA IF NOT EXISTS AGRIDOME_CORE.TELEMETRIE;

-- Vues et procédures de préparation, capture et traitement cloud.
CREATE SCHEMA IF NOT EXISTS AGRIDOME_CORE.CLOUD_PREP;

-- ============================================================
-- 8. SCHÉMAS MART
-- ============================================================
CREATE SCHEMA IF NOT EXISTS AGRIDOME_MART.TELEMETRIE;
CREATE SCHEMA IF NOT EXISTS AGRIDOME_MART.DIMENSIONS;
CREATE SCHEMA IF NOT EXISTS AGRIDOME_MART.VENTES;
CREATE SCHEMA IF NOT EXISTS AGRIDOME_MART.ATELIERS;

-- Vues de restitution existantes : V_VENTES_*, V_PILOTAGE_*, etc.
CREATE SCHEMA IF NOT EXISTS AGRIDOME_MART.RESTITUTION;

-- ============================================================
-- 9. CONTRÔLES DU SOCLE
-- Ces commandes ne valident pas les tables ni les chargements.
-- ============================================================
USE ROLE ACCOUNTADMIN;
SHOW WAREHOUSES LIKE 'WH_LOAD';
SHOW RESOURCE MONITORS LIKE 'RM_AGRIDOME';

USE ROLE SYSADMIN;
SHOW DATABASES LIKE 'AGRIDOME_%';
SHOW SCHEMAS IN DATABASE AGRIDOME_RAW;
SHOW SCHEMAS IN DATABASE AGRIDOME_CORE;
SHOW SCHEMAS IN DATABASE AGRIDOME_MART;

-- ============================================================
-- 10. CONTEXTE POUR LA SUITE
-- USE WAREHOUSE choisit WH_LOAD pour les requêtes suivantes.
-- Le script ne contient pas de commande explicite de reprise du warehouse.
-- ============================================================
USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;
USE DATABASE AGRIDOME_RAW;
USE SCHEMA INGESTION;
-- ============================================================
-- Projet : AgriDôme Data Platform
-- Script : 02_file_formats_stages.sql
-- Objectif : créer les formats communs et les stages INTERNES.
-- ============================================================
-- PÉRIMÈTRE
-- Les formats dédiés et stages EXTERNES Azure/GCP/AWS restent dans
-- leurs fichiers cloud respectifs.
-- Les stages internes des ventes restent disponibles,
-- sans réactiver les anciens scripts de chargement manuel.
--
-- PRÉREQUIS : exécuter 01_setup.sql (base et schéma INGESTION).
-- Relançable : IF NOT EXISTS ne remplace pas les objets existants
-- et ne modifie pas leurs propriétés.
-- Aucun DROP, ALTER, REMOVE, PUT, COPY, DELETE ou TRUNCATE exécuté.
-- Aucun fichier déposé, chargé ou supprimé.
-- ============================================================

USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;
USE DATABASE AGRIDOME_RAW;
USE SCHEMA INGESTION;

-- ============================================================
-- 1. FORMAT CSV COMMUN DU PROJET
-- Comportement du format historique conservé.
-- Les formats CSV RAW spécifiques restent dans les fichiers cloud.
-- ============================================================
CREATE FILE FORMAT IF NOT EXISTS AGRIDOME_RAW.INGESTION.FF_CSV_AGRIDOME
    TYPE = CSV
    FIELD_DELIMITER = ';'
    SKIP_HEADER = 1
    FIELD_OPTIONALLY_ENCLOSED_BY = '"'
    ENCODING = 'UTF8'
    EMPTY_FIELD_AS_NULL = TRUE
    ERROR_ON_COLUMN_COUNT_MISMATCH = TRUE
    COMMENT = 'CSV AgriDome : point-virgule, entete, UTF-8';

-- ============================================================
-- 2. FORMAT JSON : CATALOGUE MACHINES
-- ============================================================
CREATE FILE FORMAT IF NOT EXISTS AGRIDOME_RAW.INGESTION.FF_JSON_MACHINES
    TYPE = JSON
    STRIP_OUTER_ARRAY = TRUE
    COMMENT = 'Catalogue machines : un objet par ligne chargee';

-- ============================================================
-- 3. FORMAT PARQUET : CATALOGUE PIÈCES
-- ============================================================
CREATE FILE FORMAT IF NOT EXISTS AGRIDOME_RAW.INGESTION.FF_PARQUET_AGRIDOME
    TYPE = PARQUET
    COMMENT = 'Format Parquet pour le catalogue des pieces';

-- ============================================================
-- 4. FORMAT JSON : TÉLÉMÉTRIE
-- Un objet JSON par ligne, pas de tableau englobant.
-- Correction : point-virgule après la définition du format.
-- ============================================================
CREATE FILE FORMAT IF NOT EXISTS AGRIDOME_RAW.INGESTION.FF_JSON_TELEMETRIE
    TYPE = JSON
    COMPRESSION = AUTO
    STRIP_OUTER_ARRAY = FALSE;

-- ============================================================
-- 5. STAGES INTERNES
-- Aucun URL ni STORAGE_INTEGRATION : dépôts internes Snowflake.
-- Tous les noms sont qualifiés pour éviter une création ailleurs.
-- ============================================================

CREATE STAGE IF NOT EXISTS AGRIDOME_RAW.INGESTION.STG_REFERENTIELS
    FILE_FORMAT = (
        FORMAT_NAME = 'AGRIDOME_RAW.INGESTION.FF_CSV_AGRIDOME'
    )
    COMMENT = 'Depot des fichiers concessions.csv et employes.csv';

CREATE STAGE IF NOT EXISTS AGRIDOME_RAW.INGESTION.STG_CLIENTS
    FILE_FORMAT = (
        FORMAT_NAME = 'AGRIDOME_RAW.INGESTION.FF_CSV_AGRIDOME'
    )
    COMMENT = 'Depot du fichier clients.csv';

CREATE STAGE IF NOT EXISTS AGRIDOME_RAW.INGESTION.STG_PARC
    FILE_FORMAT = (
        FORMAT_NAME = 'AGRIDOME_RAW.INGESTION.FF_CSV_AGRIDOME'
    )
    COMMENT = 'Depot du fichier parc_machines.csv';

CREATE STAGE IF NOT EXISTS AGRIDOME_RAW.INGESTION.STG_VENTES_MACHINES
    FILE_FORMAT = (
        FORMAT_NAME = 'AGRIDOME_RAW.INGESTION.FF_CSV_AGRIDOME'
    )
    COMMENT = 'Depot interne historique des ventes annuelles de machines';

CREATE STAGE IF NOT EXISTS AGRIDOME_RAW.INGESTION.STG_CATALOGUE_MACHINES
    FILE_FORMAT = (
        FORMAT_NAME = 'AGRIDOME_RAW.INGESTION.FF_JSON_MACHINES'
    )
    COMMENT = 'Depot du catalogue machines JSON';

CREATE STAGE IF NOT EXISTS AGRIDOME_RAW.INGESTION.STG_CATALOGUE_PIECES
    FILE_FORMAT = (
        FORMAT_NAME = 'AGRIDOME_RAW.INGESTION.FF_PARQUET_AGRIDOME'
    )
    COMMENT = 'Depot du catalogue pieces Parquet';

CREATE STAGE IF NOT EXISTS AGRIDOME_RAW.INGESTION.STG_VENTES_PIECES
    FILE_FORMAT = (
        FORMAT_NAME = 'AGRIDOME_RAW.INGESTION.FF_CSV_AGRIDOME'
    )
    COMMENT = 'Depot interne historique des ventes mensuelles de pieces';

CREATE STAGE IF NOT EXISTS AGRIDOME_RAW.INGESTION.STG_ORDRES_REPARATION
    FILE_FORMAT = (
        FORMAT_NAME = 'AGRIDOME_RAW.INGESTION.FF_CSV_AGRIDOME'
    )
    COMMENT = 'Depot des fichiers ordres de reparation';

CREATE STAGE IF NOT EXISTS AGRIDOME_RAW.INGESTION.STG_TELEMETRIE
    FILE_FORMAT = (
        FORMAT_NAME = 'AGRIDOME_RAW.INGESTION.FF_JSON_TELEMETRIE'
    )
    COMMENT = 'Depot des fichiers de telemetrie JSON et JSON gzip';

-- ============================================================
-- 6. CONTRÔLES LIMITÉS AU PÉRIMÈTRE COMMUN / INTERNE
-- Ces commandes ne valident pas un chargement de données.
-- ============================================================
SHOW SCHEMAS IN DATABASE AGRIDOME_RAW;
SHOW FILE FORMATS IN SCHEMA AGRIDOME_RAW.INGESTION;
SHOW STAGES IN SCHEMA AGRIDOME_RAW.INGESTION;
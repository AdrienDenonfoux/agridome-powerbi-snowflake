-- ============================================================
-- 41_aws_integration_s3.sql
-- ============================================================
-- OBJECTIF
--   Connecter Snowflake au prefixe prive de ventes dans S3.
--
-- Aucun chargement de donnees dans ce fichier.
-- Aucune modification des tables metier.
--
-- Pas de CREATE OR REPLACE :
-- ne pas recreer une integration dont la confiance est configuree.
-- ============================================================


-- ============================================================
-- 1. CREER LA STORAGE INTEGRATION
-- ============================================================

USE ROLE ACCOUNTADMIN;

CREATE STORAGE INTEGRATION INT_AGRIDOME_S3_VENTES
    TYPE = EXTERNAL_STAGE
    STORAGE_PROVIDER = 'S3'
    ENABLED = TRUE

    STORAGE_AWS_ROLE_ARN = 'arn:aws:iam::773870813021:role/AGRIDOME_SNOWFLAKE_S3_READ'

    STORAGE_ALLOWED_LOCATIONS = (
        's3://snowflake-data-agridome/landing/ventes_machines/'
    );


-- ============================================================
-- 2. RECUPERER LES INFORMATIONS DE CONFIANCE
-- ============================================================

DESCRIBE INTEGRATION INT_AGRIDOME_S3_VENTES;


-- ============================================================
-- POINT D'ARRET OBLIGATOIRE
--
-- Relever les valeurs :
--   STORAGE_AWS_IAM_USER_ARN
--   STORAGE_AWS_EXTERNAL_ID
--
-- Configurer ensuite la confiance dans AWS avant de poursuivre.
-- ============================================================

-- ============================================================
-- 3. AUTORISER SYSADMIN A UTILISER L'INTEGRATION
-- ============================================================

USE ROLE ACCOUNTADMIN;

GRANT USAGE
    ON INTEGRATION INT_AGRIDOME_S3_VENTES
    TO ROLE SYSADMIN;


-- ============================================================
-- 4. CREER UN SCHEMA SEPARE POUR L'INGESTION AWS
-- ============================================================

USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;

CREATE SCHEMA IF NOT EXISTS AGRIDOME_RAW.AWS_INGESTION;


-- ============================================================
-- 5. CREER LE STAGE EXTERNE
-- ============================================================
-- Le stage reference S3 : il ne copie pas les fichiers.
-- Pas de remplacement automatique d'un stage existant.
-- ============================================================

CREATE STAGE AGRIDOME_RAW.AWS_INGESTION.STG_S3_VENTES_MACHINES
    URL = 's3://snowflake-data-agridome/landing/ventes_machines/'
    STORAGE_INTEGRATION = INT_AGRIDOME_S3_VENTES;

    
-- ============================================================
-- 6. VERIFIER L'ACCES AUX FICHIERS
-- ============================================================

LIST @AGRIDOME_RAW.AWS_INGESTION.STG_S3_VENTES_MACHINES;

CREATE TRANSIENT TABLE IF NOT EXISTS AGRIDOME_RAW.AWS_INGESTION.VENTES_MACHINES (
    VENTE_ID              VARCHAR,
    DATE_VENTE            VARCHAR,
    CONCESSION_ID         VARCHAR,
    CLIENT_ID             VARCHAR,
    VENDEUR_ID            VARCHAR,
    MODELE_ID             VARCHAR,
    NUMERO_SERIE          VARCHAR,
    ETAT                  VARCHAR,
    ANNEE_FABRICATION     VARCHAR,
    HEURES_COMPTEUR       VARCHAR,
    PRIX_CATALOGUE_HT     VARCHAR,
    REMISE_PCT            VARCHAR,
    PRIX_VENTE_HT         VARCHAR,
    MONTANT_REPRISE_HT    VARCHAR,
    MODELE_REPRISE        VARCHAR,
    FINANCEMENT           VARCHAR,
    STATUT                VARCHAR,
    COMMENTAIRE           VARCHAR,

    SOURCE_FILENAME       VARCHAR,
    SOURCE_ROW_NUMBER     NUMBER,
    LOADED_AT             TIMESTAMP_LTZ
)
COMMENT = 'Ventes brutes de machines AgriDôme, toutes années';

COPY INTO AGRIDOME_RAW.AWS_INGESTION.VENTES_MACHINES
FROM @AGRIDOME_RAW.AWS_INGESTION.STG_S3_VENTES_MACHINES;

-- ============================================================
-- FIN
-- ============================================================

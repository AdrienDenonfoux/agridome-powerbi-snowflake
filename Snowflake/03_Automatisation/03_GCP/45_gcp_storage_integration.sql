-- ============================================================
-- 45_gcp_storage_integration.sql
-- ============================================================
-- OBJECTIF
--   Déclarer l'accès sécurisé au stockage Google Cloud.
--
-- PRÉREQUIS
--   Bucket privé créé et fichier déposé sous :
--   landing/ventes_pieces/ventes_pieces_2021_01.csv
--
-- Aucun chargement de données.
-- Aucun changement des objets Azure.
-- ============================================================

USE ROLE ACCOUNTADMIN;


CREATE STORAGE INTEGRATION INT_AGRIDOME_GCS_PIECES

    TYPE = EXTERNAL_STAGE

    STORAGE_PROVIDER = 'GCS'

    ENABLED = TRUE

    STORAGE_ALLOWED_LOCATIONS = (
        'gcs://agridome-gcp-data/landing/ventes_pieces/'
    )

    COMMENT =
        'Lecture des ventes de pieces AgriDome dans Google Cloud Storage';


-- Autoriser SYSADMIN à créer un stage utilisant l'intégration.

GRANT USAGE
    ON INTEGRATION INT_AGRIDOME_GCS_PIECES
    TO ROLE SYSADMIN;


-- Récupérer le compte de service généré par Snowflake.

DESC STORAGE INTEGRATION INT_AGRIDOME_GCS_PIECES;
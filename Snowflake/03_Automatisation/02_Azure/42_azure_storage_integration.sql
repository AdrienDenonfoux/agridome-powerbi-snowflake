-- ============================================================
-- 41_azure_storage_integration.sql
-- ============================================================
-- Connexion sécurisée à Azure Blob Storage.
-- Aucun chargement de données.
-- ============================================================

USE ROLE ACCOUNTADMIN;

CREATE STORAGE INTEGRATION INT_AGRIDOME_AZURE_VENTES
    TYPE = EXTERNAL_STAGE
    STORAGE_PROVIDER = 'AZURE'
    ENABLED = TRUE

    AZURE_TENANT_ID = 'd54f38fd-06cc-44e4-99ca-c5a29009728f'

    STORAGE_ALLOWED_LOCATIONS = (
        'azure://stagridomeventes.blob.core.windows.net/landing/ventes_machines/'
    )

    COMMENT = 'Lecture des fichiers de ventes AgriDome dans Azure';


DESC STORAGE INTEGRATION INT_AGRIDOME_AZURE_VENTES;
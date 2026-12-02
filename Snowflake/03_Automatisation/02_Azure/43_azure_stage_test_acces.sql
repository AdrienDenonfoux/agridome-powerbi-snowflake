-- ============================================================
-- 43_load_raw_azure.sql
-- AgriDôme : premier chargement des ventes depuis Azure.
-- ============================================================
-- PRÉREQUIS
-- - 42_azure_storage_integration.sql exécuté avec succès.
-- - Consentement Azure et rôle Storage Blob Data Reader attribués.
-- - Fichier 2021 présent dans landing/ventes_machines/.
-- - Base AGRIDOME_RAW et warehouse WH_LOAD existants.
--
-- EXÉCUTER PAR BLOCS, PAS TOUT LE FICHIER EN UNE FOIS.
-- 0 : préparation et accès ; A : validation ; B : chargement ;
-- C : contrôles ; D : test facultatif de relance.
-- RETURN_ERRORS ne bloque pas automatiquement le bloc suivant.
-- Aucun changement des tables CORE/MART ; aucun TRUNCATE/DROP.
-- ============================================================

-- ============================================================
-- BLOC 0 : droits, format unique, stage et table RAW.
-- ============================================================

USE ROLE ACCOUNTADMIN;

GRANT USAGE ON INTEGRATION INT_AGRIDOME_AZURE_VENTES
    TO ROLE SYSADMIN;

USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;
USE DATABASE AGRIDOME_RAW;

CREATE SCHEMA IF NOT EXISTS AGRIDOME_RAW.AZURE_INGESTION;
USE SCHEMA AZURE_INGESTION;

-- Format unique, créé AVANT le stage.
CREATE FILE FORMAT IF NOT EXISTS AGRIDOME_RAW.AZURE_INGESTION.FF_CSV_VENTES_AZURE_RAW
    TYPE = CSV
    FIELD_DELIMITER = ';'
    SKIP_HEADER = 1
    FIELD_OPTIONALLY_ENCLOSED_BY = '"'
    ESCAPE_UNENCLOSED_FIELD = NONE
    ENCODING = 'UTF8'
    TRIM_SPACE = FALSE
    EMPTY_FIELD_AS_NULL = FALSE
    NULL_IF = ()
    ERROR_ON_COLUMN_COUNT_MISMATCH = TRUE;

CREATE STAGE IF NOT EXISTS AGRIDOME_RAW.AZURE_INGESTION.STG_AZURE_VENTES_MACHINES
    URL = 'azure://stagridomeventes.blob.core.windows.net/landing/ventes_machines/'
    
    STORAGE_INTEGRATION = INT_AGRIDOME_AZURE_VENTES
    
    FILE_FORMAT = (
        FORMAT_NAME = 'AGRIDOME_RAW.AZURE_INGESTION.FF_CSV_VENTES_AZURE_RAW'
    )
    
    COMMENT = 'Source Azure des fichiers de ventes machines';



DESC STAGE AGRIDOME_RAW.AZURE_INGESTION.STG_AZURE_VENTES_MACHINES;

LIST @AGRIDOME_RAW.AZURE_INGESTION.STG_AZURE_VENTES_MACHINES;

-- Conserver les 18 colonnes métier en texte.
CREATE TRANSIENT TABLE IF NOT EXISTS AGRIDOME_RAW.AZURE_INGESTION.VENTES_MACHINES_RAW
(
    VENTE_ID               VARCHAR,
    DATE_VENTE             VARCHAR,
    CONCESSION_ID          VARCHAR,
    CLIENT_ID              VARCHAR,
    VENDEUR_ID             VARCHAR,
    MODELE_ID              VARCHAR,
    NUMERO_SERIE           VARCHAR,
    ETAT                   VARCHAR,
    ANNEE_FABRICATION      VARCHAR,
    HEURES_COMPTEUR        VARCHAR,
    PRIX_CATALOGUE_HT      VARCHAR,
    REMISE_PCT             VARCHAR,
    PRIX_VENTE_HT          VARCHAR,
    MONTANT_REPRISE_HT     VARCHAR,
    MODELE_REPRISE         VARCHAR,
    FINANCEMENT            VARCHAR,
    STATUT                 VARCHAR,
    COMMENTAIRE            VARCHAR,
    SOURCE_FICHIER         VARCHAR,
    SOURCE_LIGNE           NUMBER,
    DATE_INGESTION         TIMESTAMP_LTZ,
    SOURCE_SYSTEME         VARCHAR
);

-- ============================================================
-- BLOC A : validation structurelle sans charger de données.
-- Exécuter ce bloc dans la même session que les préparatifs.
-- Les dates et montants ne sont pas encore validés métier.
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE AGRIDOME_RAW.AZURE_INGESTION.TMP_VALIDATION_VENTES_AZURE AS
SELECT
    VENTE_ID, DATE_VENTE, CONCESSION_ID, CLIENT_ID,
    VENDEUR_ID, MODELE_ID, NUMERO_SERIE, ETAT,
    ANNEE_FABRICATION, HEURES_COMPTEUR, PRIX_CATALOGUE_HT, REMISE_PCT,
    PRIX_VENTE_HT, MONTANT_REPRISE_HT, MODELE_REPRISE, FINANCEMENT,
    STATUT, COMMENTAIRE
FROM AGRIDOME_RAW.AZURE_INGESTION.VENTES_MACHINES_RAW
WHERE 1 = 0;

COPY INTO AGRIDOME_RAW.AZURE_INGESTION.TMP_VALIDATION_VENTES_AZURE
FROM @AGRIDOME_RAW.AZURE_INGESTION.STG_AZURE_VENTES_MACHINES
FILES = ('ventes_machines_2021.csv')
FILE_FORMAT = (FORMAT_NAME = 'AGRIDOME_RAW.AZURE_INGESTION.FF_CSV_VENTES_AZURE_RAW')
VALIDATION_MODE = 'RETURN_ERRORS';

-- ARRÊT MANUEL : vérifier le résultat ci-dessus.
-- Aucune ligne d'erreur : poursuivre avec B.
-- Une ou plusieurs erreurs : ne pas exécuter B ; les examiner.

-- ============================================================
-- BLOC B : charger le fichier 2021 avec ses métadonnées.
-- Ne pas exécuter si la validation A a signalé des erreurs.
-- ============================================================

COPY INTO AGRIDOME_RAW.AZURE_INGESTION.VENTES_MACHINES_RAW
(
    VENTE_ID,
    DATE_VENTE,
    CONCESSION_ID,
    CLIENT_ID,
    VENDEUR_ID,
    MODELE_ID,
    NUMERO_SERIE,
    ETAT,
    ANNEE_FABRICATION,
    HEURES_COMPTEUR,
    PRIX_CATALOGUE_HT,
    REMISE_PCT,
    PRIX_VENTE_HT,
    MONTANT_REPRISE_HT,
    MODELE_REPRISE,
    FINANCEMENT,
    STATUT,
    COMMENTAIRE,
    SOURCE_FICHIER,
    SOURCE_LIGNE,
    DATE_INGESTION,
    SOURCE_SYSTEME
)
FROM
(
    SELECT
        t.$1::VARCHAR,
        t.$2::VARCHAR,
        t.$3::VARCHAR,
        t.$4::VARCHAR,
        t.$5::VARCHAR,
        t.$6::VARCHAR,
        t.$7::VARCHAR,
        t.$8::VARCHAR,
        t.$9::VARCHAR,
        t.$10::VARCHAR,
        t.$11::VARCHAR,
        t.$12::VARCHAR,
        t.$13::VARCHAR,
        t.$14::VARCHAR,
        t.$15::VARCHAR,
        t.$16::VARCHAR,
        t.$17::VARCHAR,
        t.$18::VARCHAR,
        METADATA$FILENAME,
        METADATA$FILE_ROW_NUMBER,
        CURRENT_TIMESTAMP(),
        'AZURE_BLOB'
    FROM @AGRIDOME_RAW.AZURE_INGESTION.STG_AZURE_VENTES_MACHINES t
)
FILES = ('ventes_machines_2021.csv')
FILE_FORMAT = (FORMAT_NAME = 'AGRIDOME_RAW.AZURE_INGESTION.FF_CSV_VENTES_AZURE_RAW')
ON_ERROR = 'ABORT_STATEMENT'
FORCE = FALSE
PURGE = FALSE;

-- ============================================================
-- BLOC C : contrôles du premier chargement.
-- ============================================================

SELECT
    COUNT(*) AS NB_LIGNES,
    COUNT(DISTINCT VENTE_ID) AS NB_VENTES_DISTINCTES
FROM AGRIDOME_RAW.AZURE_INGESTION.VENTES_MACHINES_RAW;

SELECT
    SOURCE_SYSTEME,
    SOURCE_FICHIER,
    COUNT(*) AS NB_LIGNES,
    MIN(SOURCE_LIGNE) AS PREMIERE_LIGNE_SOURCE,
    MAX(SOURCE_LIGNE) AS DERNIERE_LIGNE_SOURCE,
    MIN(DATE_INGESTION) AS PREMIERE_INGESTION,
    MAX(DATE_INGESTION) AS DERNIERE_INGESTION
FROM AGRIDOME_RAW.AZURE_INGESTION.VENTES_MACHINES_RAW
GROUP BY SOURCE_SYSTEME, SOURCE_FICHIER
ORDER BY SOURCE_FICHIER;

SELECT
    VENTE_ID,
    DATE_VENTE,
    PRIX_VENTE_HT,
    MONTANT_REPRISE_HT,
    SOURCE_FICHIER,
    SOURCE_LIGNE
FROM AGRIDOME_RAW.AZURE_INGESTION.VENTES_MACHINES_RAW
ORDER BY SOURCE_FICHIER, SOURCE_LIGNE
LIMIT 10;

-- Doublons métier éventuels : repérage uniquement.
SELECT VENTE_ID, COUNT(*) AS NB_OCCURRENCES
FROM AGRIDOME_RAW.AZURE_INGESTION.VENTES_MACHINES_RAW
GROUP BY VENTE_ID
HAVING COUNT(*) > 1
ORDER BY NB_OCCURRENCES DESC, VENTE_ID;


-- ============================================================
-- FIN
-- ============================================================
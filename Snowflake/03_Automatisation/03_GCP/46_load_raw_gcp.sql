-- ============================================================
-- 46_load_raw_gcp.sql
-- AgriDôme : premier chargement GCS des ventes de pièces.
-- ============================================================
-- AVANT EXÉCUTION
-- Remplacer agridome-gcp-data par le nom réel du bucket, sans gs://.
-- L'intégration INT_AGRIDOME_GCS_PIECES doit déjà exister et son
-- compte de service doit disposer des permissions sur le bucket.
-- Fichier attendu : landing/ventes_pieces/ventes_pieces_2021_01.csv
-- Base AGRIDOME_RAW et warehouse WH_LOAD existants.
--
-- EXÉCUTION PAR BLOCS :
-- 0 : préparation et LIST ; arrêter si l'accès échoue.
-- A : validation ; examiner les résultats avant de poursuivre.
-- B : chargement, seulement si la validation ne signale rien.
-- C : contrôles ; D : test facultatif de relance.
-- RETURN_ERRORS ne bloque pas automatiquement le bloc suivant.
-- Un seul format nommé. Aucune modification d'Azure, CORE ou MART.
-- ============================================================

-- ============================================================
-- BLOC 0 : droits, format unique, stage et table RAW dédiée.
-- ============================================================

USE ROLE ACCOUNTADMIN;

GRANT USAGE ON INTEGRATION INT_AGRIDOME_GCS_PIECES
    TO ROLE SYSADMIN;

USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;
USE DATABASE AGRIDOME_RAW;

CREATE SCHEMA IF NOT EXISTS AGRIDOME_RAW.GCP_INGESTION;
USE SCHEMA GCP_INGESTION;

CREATE FILE FORMAT IF NOT EXISTS AGRIDOME_RAW.GCP_INGESTION.FF_CSV_VENTES_PIECES_GCS_RAW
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

CREATE STAGE IF NOT EXISTS AGRIDOME_RAW.GCP_INGESTION.STG_GCS_VENTES_PIECES
    URL = 'gcs://agridome-gcp-data/landing/ventes_pieces/'
    STORAGE_INTEGRATION = INT_AGRIDOME_GCS_PIECES
    FILE_FORMAT = (FORMAT_NAME = 'AGRIDOME_RAW.GCP_INGESTION.FF_CSV_VENTES_PIECES_GCS_RAW')
    COMMENT = 'Source GCS des ventes de pieces AgriDome';


-- Vérifier l'URL réelle, l'intégration et le format enregistrés.
-- IF NOT EXISTS ne met pas à jour l'URL d'un stage existant.
DESC STAGE AGRIDOME_RAW.GCP_INGESTION.STG_GCS_VENTES_PIECES;

LIST @AGRIDOME_RAW.GCP_INGESTION.STG_GCS_VENTES_PIECES;

-- ARRÊT MANUEL : ne pas poursuivre si LIST échoue ou si le fichier
-- ventes_pieces_2021_01.csv n'est pas visible au bon emplacement.

CREATE TRANSIENT TABLE IF NOT EXISTS AGRIDOME_RAW.GCP_INGESTION.VENTES_PIECES_RAW
(
    LIGNE_ID               VARCHAR,
    TICKET_ID              VARCHAR,
    DATE_TICKET            VARCHAR,
    CONCESSION_ID          VARCHAR,
    CLIENT_ID              VARCHAR,
    PIECE_REF              VARCHAR,
    TYPE_LIGNE             VARCHAR,
    QUANTITE               VARCHAR,
    PRIX_UNITAIRE_HT       VARCHAR,
    REMISE_PCT             VARCHAR,
    CANAL                  VARCHAR,
    SOURCE_FICHIER         VARCHAR,
    SOURCE_LIGNE           NUMBER,
    DATE_INGESTION         TIMESTAMP_LTZ,
    SOURCE_SYSTEME         VARCHAR
);

-- ============================================================
-- BLOC A : validation du CSV sans ingestion.
-- Les 11 colonnes métier sont conservées en texte.
-- Validation structurelle uniquement : pas de contrôle métier.
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE AGRIDOME_RAW.GCP_INGESTION.TMP_VALIDATION_VENTES_PIECES_GCS AS
SELECT
    LIGNE_ID, TICKET_ID, DATE_TICKET, CONCESSION_ID,
    CLIENT_ID, PIECE_REF, TYPE_LIGNE, QUANTITE,
    PRIX_UNITAIRE_HT, REMISE_PCT, CANAL
FROM AGRIDOME_RAW.GCP_INGESTION.VENTES_PIECES_RAW
WHERE 1 = 0;

COPY INTO AGRIDOME_RAW.GCP_INGESTION.TMP_VALIDATION_VENTES_PIECES_GCS
FROM @AGRIDOME_RAW.GCP_INGESTION.STG_GCS_VENTES_PIECES
FILES = ('ventes_pieces_2021_01.csv')
FILE_FORMAT = (FORMAT_NAME = 'AGRIDOME_RAW.GCP_INGESTION.FF_CSV_VENTES_PIECES_GCS_RAW')
VALIDATION_MODE = 'RETURN_ERRORS';

-- ARRÊT MANUEL : poursuivre avec B uniquement si aucune ligne
-- d'erreur n'est retournée. Ne pas exécuter tout le fichier d'un coup.

-- ============================================================
-- BLOC B : chargement du fichier de janvier 2021.
-- ============================================================

COPY INTO AGRIDOME_RAW.GCP_INGESTION.VENTES_PIECES_RAW
(
    LIGNE_ID,
    TICKET_ID,
    DATE_TICKET,
    CONCESSION_ID,
    CLIENT_ID,
    PIECE_REF,
    TYPE_LIGNE,
    QUANTITE,
    PRIX_UNITAIRE_HT,
    REMISE_PCT,
    CANAL,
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
        METADATA$FILENAME,
        METADATA$FILE_ROW_NUMBER,
        CURRENT_TIMESTAMP(),
        'GOOGLE_CLOUD_STORAGE'
    FROM @AGRIDOME_RAW.GCP_INGESTION.STG_GCS_VENTES_PIECES t
)
FILES = ('ventes_pieces_2021_01.csv')
FILE_FORMAT = (FORMAT_NAME = 'AGRIDOME_RAW.GCP_INGESTION.FF_CSV_VENTES_PIECES_GCS_RAW')
ON_ERROR = 'ABORT_STATEMENT'
FORCE = FALSE
PURGE = FALSE;

-- ============================================================
-- BLOC C : contrôles après chargement.
-- ============================================================

SELECT
    COUNT(*) AS NB_LIGNES,
    COUNT(DISTINCT LIGNE_ID) AS NB_LIGNES_DISTINCTES,
    COUNT(DISTINCT TICKET_ID) AS NB_TICKETS_DISTINCTS
FROM AGRIDOME_RAW.GCP_INGESTION.VENTES_PIECES_RAW;

SELECT
    SOURCE_SYSTEME,
    SOURCE_FICHIER,
    COUNT(*) AS NB_LIGNES,
    COUNT(DISTINCT LIGNE_ID) AS NB_LIGNES_DISTINCTES,
    MIN(SOURCE_LIGNE) AS PREMIERE_LIGNE_SOURCE,
    MAX(SOURCE_LIGNE) AS DERNIERE_LIGNE_SOURCE,
    MIN(DATE_INGESTION) AS PREMIERE_INGESTION,
    MAX(DATE_INGESTION) AS DERNIERE_INGESTION
FROM AGRIDOME_RAW.GCP_INGESTION.VENTES_PIECES_RAW
GROUP BY SOURCE_SYSTEME, SOURCE_FICHIER
ORDER BY SOURCE_FICHIER;

SELECT
    LIGNE_ID, TICKET_ID, DATE_TICKET,
    PIECE_REF, TYPE_LIGNE, QUANTITE, PRIX_UNITAIRE_HT,
    CLIENT_ID, SOURCE_FICHIER, SOURCE_LIGNE
FROM AGRIDOME_RAW.GCP_INGESTION.VENTES_PIECES_RAW
ORDER BY SOURCE_FICHIER, SOURCE_LIGNE
LIMIT 10;

-- Contrôle indicatif des dates : ne modifie pas RAW.
SELECT
    MIN(TRY_TO_DATE(DATE_TICKET, 'YYYY-MM-DD')) AS DATE_MIN,
    MAX(TRY_TO_DATE(DATE_TICKET, 'YYYY-MM-DD')) AS DATE_MAX,
    COUNT_IF(TRY_TO_DATE(DATE_TICKET, 'YYYY-MM-DD') IS NULL)
        AS NB_DATES_NON_CONVERTIBLES
FROM AGRIDOME_RAW.GCP_INGESTION.VENTES_PIECES_RAW;

-- LIGNE_ID, et non TICKET_ID, identifie la ligne de ticket.
SELECT LIGNE_ID, COUNT(*) AS NB_OCCURRENCES
FROM AGRIDOME_RAW.GCP_INGESTION.VENTES_PIECES_RAW
GROUP BY LIGNE_ID
HAVING COUNT(*) > 1
ORDER BY NB_OCCURRENCES DESC, LIGNE_ID;


-- Fin : les données restent isolées dans la couche RAW GCP.
-- Aucun raccordement automatique à CORE/MART et aucun Snowpipe.
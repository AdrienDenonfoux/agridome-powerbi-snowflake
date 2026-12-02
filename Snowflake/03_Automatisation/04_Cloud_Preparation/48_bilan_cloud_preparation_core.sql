-- ============================================================
-- 49_bilan_cloud_preparation_core.sql
-- AgriDôme : bilan des flux cloud et préparation du raccordement.
-- ============================================================
-- ÉTAT VALIDÉ PAR L'UTILISATEUR
-- - Chargements manuels Azure et GCP fonctionnels.
-- - Snowpipe Azure et Snowpipe GCP fonctionnels.
--
-- OBJECTIF
-- Vérifier les lots RAW et relever la structure CORE/MART existante
-- avant d'écrire les MERGE et leur automatisation.
-- Aucune création, suppression, consommation de stream ou modification
-- de données. Les pipes restent actifs.
-- Les résultats sont des photographies successives, pas un instantané
-- transactionnel commun si de nouveaux fichiers arrivent entre-temps.
-- ============================================================

USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;

-- ============================================================
-- BLOC A : état des deux pipes et historique des dernières 48 h.
-- ============================================================

SELECT 'AZURE' AS FLUX,
    SYSTEM$PIPE_STATUS(
        'AGRIDOME_RAW.AZURE_INGESTION.PIPE_AZURE_VENTES_MACHINES'
    ) AS ETAT_PIPE
UNION ALL
SELECT 'GCP',
    SYSTEM$PIPE_STATUS(
        'AGRIDOME_RAW.GCP_INGESTION.PIPE_GCS_VENTES_PIECES'
    );

SELECT 'AZURE' AS FLUX,
    FILE_NAME, STATUS, ROW_COUNT, ROW_PARSED, ERROR_COUNT,
    FIRST_ERROR_MESSAGE, PIPE_NAME, LAST_LOAD_TIME
FROM TABLE(AGRIDOME_RAW.INFORMATION_SCHEMA.COPY_HISTORY(
    TABLE_NAME => 'AGRIDOME_RAW.AZURE_INGESTION.VENTES_MACHINES_RAW',
    START_TIME => DATEADD('HOUR', -48, CURRENT_TIMESTAMP())
))
UNION ALL
SELECT 'GCP' AS FLUX,
    FILE_NAME, STATUS, ROW_COUNT, ROW_PARSED, ERROR_COUNT,
    FIRST_ERROR_MESSAGE, PIPE_NAME, LAST_LOAD_TIME
FROM TABLE(AGRIDOME_RAW.INFORMATION_SCHEMA.COPY_HISTORY(
    TABLE_NAME => 'AGRIDOME_RAW.GCP_INGESTION.VENTES_PIECES_RAW',
    START_TIME => DATEADD('HOUR', -48, CURRENT_TIMESTAMP())
))
ORDER BY LAST_LOAD_TIME DESC;

-- ============================================================
-- BLOC B : volumes et clés métier, sans modification de RAW.
-- ============================================================

SELECT 'AZURE_MACHINES' AS FLUX, SOURCE_FICHIER,
    COUNT(*) AS NB_LIGNES,
    COUNT(DISTINCT VENTE_ID) AS NB_CLES_DISTINCTES,
    COUNT_IF(NULLIF(TRIM(VENTE_ID), '') IS NULL) AS NB_CLES_VIDES,
    MIN(DATE_INGESTION) AS PREMIERE_INGESTION,
    MAX(DATE_INGESTION) AS DERNIERE_INGESTION
FROM AGRIDOME_RAW.AZURE_INGESTION.VENTES_MACHINES_RAW
GROUP BY SOURCE_FICHIER
UNION ALL
SELECT 'GCP_PIECES' AS FLUX, SOURCE_FICHIER,
    COUNT(*) AS NB_LIGNES,
    COUNT(DISTINCT LIGNE_ID) AS NB_CLES_DISTINCTES,
    COUNT_IF(NULLIF(TRIM(LIGNE_ID), '') IS NULL) AS NB_CLES_VIDES,
    MIN(DATE_INGESTION) AS PREMIERE_INGESTION,
    MAX(DATE_INGESTION) AS DERNIERE_INGESTION
FROM AGRIDOME_RAW.GCP_INGESTION.VENTES_PIECES_RAW
GROUP BY SOURCE_FICHIER
ORDER BY FLUX, SOURCE_FICHIER;

-- Doublons inter/intra-fichiers. Signaler ne signifie pas supprimer.
SELECT 'AZURE_MACHINES' AS FLUX, VENTE_ID AS CLE_METIER,
    COUNT(*) AS NB_OCCURRENCES,
    COUNT(DISTINCT SOURCE_FICHIER) AS NB_FICHIERS
FROM AGRIDOME_RAW.AZURE_INGESTION.VENTES_MACHINES_RAW
GROUP BY VENTE_ID
HAVING COUNT(*) > 1
UNION ALL
SELECT 'GCP_PIECES' AS FLUX, LIGNE_ID AS CLE_METIER,
    COUNT(*) AS NB_OCCURRENCES,
    COUNT(DISTINCT SOURCE_FICHIER) AS NB_FICHIERS
FROM AGRIDOME_RAW.GCP_INGESTION.VENTES_PIECES_RAW
GROUP BY LIGNE_ID
HAVING COUNT(*) > 1
ORDER BY FLUX, NB_OCCURRENCES DESC, CLE_METIER;

-- Indicateurs de convertibilité : pas de règle métier définitive.
-- Machines : ISO + repli JJ/MM/AAAA pour le fichier 2021.
SELECT
    COUNT(*) AS NB_LIGNES,
    COUNT_IF(COALESCE(
        TRY_TO_DATE(NULLIF(TRIM(DATE_VENTE), ''), 'YYYY-MM-DD'),
        TRY_TO_DATE(NULLIF(TRIM(DATE_VENTE), ''), 'DD/MM/YYYY')
    ) IS NULL) AS NB_DATES_NON_CONVERTIBLES,
    COUNT_IF(TRY_TO_DECIMAL(
        NULLIF(TRIM(PRIX_VENTE_HT), ''), 38, 2
    ) IS NULL) AS NB_PRIX_NON_CONVERTIBLES
FROM AGRIDOME_RAW.AZURE_INGESTION.VENTES_MACHINES_RAW;

-- Pièces : dates ISO ; quantité en décimal pour repérer la conversion.
-- Les règles VENTE/RETOUR et quantité entière seront étudiées ensuite.
SELECT
    COUNT(*) AS NB_LIGNES,
    COUNT_IF(TRY_TO_DATE(
        NULLIF(TRIM(DATE_TICKET), ''), 'YYYY-MM-DD'
    ) IS NULL) AS NB_DATES_NON_CONVERTIBLES,
    COUNT_IF(TRY_TO_DECIMAL(
        NULLIF(TRIM(QUANTITE), ''), 38, 6
    ) IS NULL) AS NB_QUANTITES_NON_CONVERTIBLES,
    COUNT_IF(TRY_TO_DECIMAL(
        NULLIF(TRIM(PRIX_UNITAIRE_HT), ''), 38, 2
    ) IS NULL) AS NB_PRIX_NON_CONVERTIBLES
FROM AGRIDOME_RAW.GCP_INGESTION.VENTES_PIECES_RAW;

-- ============================================================
-- BLOC C : inventaire des objets CORE/MART déjà existants.
-- Conserver ce résultat pour préparer le script de raccordement.
-- Les métadonnées reflètent les objets visibles par SYSADMIN.
-- ============================================================

SELECT TABLE_CATALOG, TABLE_SCHEMA, TABLE_NAME, TABLE_TYPE
FROM AGRIDOME_CORE.INFORMATION_SCHEMA.TABLES
WHERE TABLE_SCHEMA <> 'INFORMATION_SCHEMA'
UNION ALL
SELECT TABLE_CATALOG, TABLE_SCHEMA, TABLE_NAME, TABLE_TYPE
FROM AGRIDOME_MART.INFORMATION_SCHEMA.TABLES
WHERE TABLE_SCHEMA <> 'INFORMATION_SCHEMA'
ORDER BY TABLE_CATALOG, TABLE_SCHEMA, TABLE_NAME;

-- ============================================================
-- BLOC D : colonnes des objets ventes/pièces dans RAW, CORE et MART.
-- Exporter ce résultat en CSV si la grille est longue.
-- ============================================================

SELECT TABLE_CATALOG, TABLE_SCHEMA, TABLE_NAME,
    ORDINAL_POSITION, COLUMN_NAME, DATA_TYPE,
    CHARACTER_MAXIMUM_LENGTH, NUMERIC_PRECISION, NUMERIC_SCALE,
    IS_NULLABLE, COLUMN_DEFAULT
FROM AGRIDOME_RAW.INFORMATION_SCHEMA.COLUMNS
WHERE TABLE_SCHEMA <> 'INFORMATION_SCHEMA'
  AND (TABLE_NAME ILIKE '%VENTE%' OR TABLE_NAME ILIKE '%PIECE%')
UNION ALL
SELECT TABLE_CATALOG, TABLE_SCHEMA, TABLE_NAME,
    ORDINAL_POSITION, COLUMN_NAME, DATA_TYPE,
    CHARACTER_MAXIMUM_LENGTH, NUMERIC_PRECISION, NUMERIC_SCALE,
    IS_NULLABLE, COLUMN_DEFAULT
FROM AGRIDOME_CORE.INFORMATION_SCHEMA.COLUMNS
WHERE TABLE_SCHEMA <> 'INFORMATION_SCHEMA'
  AND (TABLE_NAME ILIKE '%VENTE%' OR TABLE_NAME ILIKE '%PIECE%')
UNION ALL
SELECT TABLE_CATALOG, TABLE_SCHEMA, TABLE_NAME,
    ORDINAL_POSITION, COLUMN_NAME, DATA_TYPE,
    CHARACTER_MAXIMUM_LENGTH, NUMERIC_PRECISION, NUMERIC_SCALE,
    IS_NULLABLE, COLUMN_DEFAULT
FROM AGRIDOME_MART.INFORMATION_SCHEMA.COLUMNS
WHERE TABLE_SCHEMA <> 'INFORMATION_SCHEMA'
  AND (TABLE_NAME ILIKE '%VENTE%' OR TABLE_NAME ILIKE '%PIECE%')
ORDER BY TABLE_CATALOG, TABLE_SCHEMA, TABLE_NAME, ORDINAL_POSITION;

-- ============================================================
-- BLOC E : repérer les streams/tasks existants avant d'en ajouter.
-- Ces commandes n'exécutent ni ne reprennent aucune tâche.
-- ============================================================

SHOW STREAMS IN DATABASE AGRIDOME_RAW;
SHOW STREAMS IN DATABASE AGRIDOME_CORE;
SHOW TASKS IN DATABASE AGRIDOME_RAW;
SHOW TASKS IN DATABASE AGRIDOME_CORE;
SHOW TASKS IN DATABASE AGRIDOME_MART;

-- ============================================================
-- SUITE : adapter la préparation typée, le dédoublonnage et les MERGE
-- aux objets réels ; définir une reprise initiale maîtrisée puis les
-- traitements incrémentaux, sans réinsérer l'historique déjà présent.
-- FIN : aucune donnée modifiée par ce script.
-- ============================================================
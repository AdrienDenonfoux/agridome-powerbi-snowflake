-- ============================================================
-- Projet : AgriDôme Data Platform
-- Script : 04_copy_options.sql
-- Objectif : détecter les erreurs des fichiers ventes
-- ============================================================

USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;

USE DATABASE AGRIDOME_RAW;
USE SCHEMA VENTES;


-- ============================================================
-- 1. VÉRIFIER LES FICHIERS DISPONIBLES
-- ============================================================

LIST @AGRIDOME_RAW.INGESTION.STG_VENTES_MACHINES;
LIST @AGRIDOME_RAW.INGESTION.STG_VENTES_PIECES;

PATTERN = '.*ventes_pieces_202[1-5]_(0[1-9]|1[0-2])[.]csv$';


-- ============================================================
-- 2. TABLE TEMPORAIRE DE CONTRÔLE STRUCTUREL
-- Exactement 18 colonnes, comme le fichier source.
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE CHECK_VENTES_MACHINES (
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
    COMMENTAIRE           VARCHAR
);

-- ============================================================
-- 3. VALIDER LA STRUCTURE SANS CHARGER DE DONNÉES
-- ============================================================

-- Diagnostic uniquement : aucune donnée chargée.
COPY INTO CHECK_VENTES_MACHINES
FROM @AGRIDOME_RAW.INGESTION.STG_VENTES_MACHINES
PATTERN = '.*ventes_machines.*'
FILE_FORMAT = (
    FORMAT_NAME = 'AGRIDOME_RAW.INGESTION.FF_CSV_AGRIDOME'
)
VALIDATION_MODE = 'RETURN_ERRORS';

-- ============================================================
-- 4. CHARGER LES LIGNES ACCEPTÉES DANS LA TABLE DE CONTRÔLE
-- Les lignes en erreur de structure ne sont pas chargées.
-- ============================================================

COPY INTO CHECK_VENTES_MACHINES
FROM @AGRIDOME_RAW.INGESTION.STG_VENTES_MACHINES
PATTERN = '.*ventes_machines.*'
FILE_FORMAT = (
    FORMAT_NAME = 'AGRIDOME_RAW.INGESTION.FF_CSV_AGRIDOME'
)
ON_ERROR = 'CONTINUE';

-- ============================================================
-- 5. CORRECTION CIBLEE ';' NON ECHAPE DANS LE COMMENTAIRE
-- ============================================================

-- Récupérer les erreurs du chargement avec VALIDATE().
CREATE OR REPLACE TEMPORARY TABLE
    AGRIDOME_CORE.AUDIT.TEMP_REJETS_VENTES_MACHINES
AS
SELECT
     CURRENT_TIMESTAMP() AS DETECTED_AT,
    r.FILE AS SOURCE_FILENAME,
    r.ROW_NUMBER AS SOURCE_ROW_NUMBER,
    r.ERROR,
    r.REJECTED_RECORD
FROM TABLE(VALIDATE(AGRIDOME_RAW.VENTES.CHECK_VENTES_MACHINES, JOB_ID => '_last')) r;

CREATE TABLE IF NOT EXISTS
    AGRIDOME_CORE.AUDIT.REJETS_VENTES_MACHINES
AS
SELECT 
    DETECTED_AT,
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER,
    ERROR,
    REJECTED_RECORD,
    SPLIT_PART(REJECTED_RECORD, ';',1) AS VENTE_ID,
    SPLIT_PART(REJECTED_RECORD, ';',2) AS DATE_VENTE,
    SPLIT_PART(REJECTED_RECORD, ';',3) AS CONCESSION_ID,
    SPLIT_PART(REJECTED_RECORD, ';',4) AS CLIENT_ID,
    SPLIT_PART(REJECTED_RECORD, ';',5) AS VENDEUR_ID,
    SPLIT_PART(REJECTED_RECORD, ';',6) AS MODELE_ID,
    SPLIT_PART(REJECTED_RECORD, ';',7) AS NUMERO_SERIE,
    SPLIT_PART(REJECTED_RECORD, ';',8) AS ETAT,
    SPLIT_PART(REJECTED_RECORD, ';',9) AS ANNEE_FABRICATION,
    SPLIT_PART(REJECTED_RECORD, ';',10) AS HEURES_COMPTEUR,
    SPLIT_PART(REJECTED_RECORD, ';',11) AS PRIX_CATALOGUE_HT,
    SPLIT_PART(REJECTED_RECORD, ';',12) AS REMISE_PCT,
    SPLIT_PART(REJECTED_RECORD, ';',13) AS PRIX_VENTE_HT,
    SPLIT_PART(REJECTED_RECORD, ';',14) AS MONTANT_REPRISE_HT,
    SPLIT_PART(REJECTED_RECORD, ';',15) AS MODELE_REPRISE,
    SPLIT_PART(REJECTED_RECORD, ';',16) AS FINANCEMENT,
    SPLIT_PART(REJECTED_RECORD, ';',17) AS STATUT,
    CONCAT(
        SPLIT_PART(REJECTED_RECORD, ';', 18),
        ';',
        SPLIT_PART(REJECTED_RECORD, ';', 19)
    ) AS COMMENTAIRE
FROM AGRIDOME_CORE.AUDIT.TEMP_REJETS_VENTES_MACHINES;

SELECT * FROM AGRIDOME_CORE.AUDIT.REJETS_VENTES_MACHINES;

INSERT INTO AGRIDOME_RAW.VENTES.CHECK_VENTES_MACHINES (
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
    COMMENTAIRE
)
SELECT
    r.VENTE_ID,
    r.DATE_VENTE,
    r.CONCESSION_ID,
    r.CLIENT_ID,
    r.VENDEUR_ID,
    r.MODELE_ID,
    r.NUMERO_SERIE,
    r.ETAT,
    r.ANNEE_FABRICATION,
    r.HEURES_COMPTEUR,
    r.PRIX_CATALOGUE_HT,
    r.REMISE_PCT,
    r.PRIX_VENTE_HT,
    r.MONTANT_REPRISE_HT,
    r.MODELE_REPRISE,
    r.FINANCEMENT,
    r.STATUT,
    r.COMMENTAIRE
FROM AGRIDOME_CORE.AUDIT.REJETS_VENTES_MACHINES r
WHERE NOT EXISTS (
    SELECT 1
    FROM AGRIDOME_RAW.VENTES.CHECK_VENTES_MACHINES c
    WHERE c.VENTE_ID = r.VENTE_ID
);


-- ============================================================
-- 6. RETROUVER L'ORIGINE DES VENTES 2022
-- On lit uniquement le premier champ et les métadonnées.
-- Les valeurs métier corrigées viendront de CHECK.
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE META_VENTES_MACHINES AS
SELECT
    t.$1::VARCHAR AS VENTE_ID,
    METADATA$FILENAME AS SOURCE_FILENAME,
    METADATA$FILE_ROW_NUMBER AS SOURCE_ROW_NUMBER
FROM @AGRIDOME_RAW.INGESTION.STG_VENTES_MACHINES t
WHERE METADATA$FILENAME IN (
    'ventes_machines_2025.csv',
    'ventes_machines_2024.csv',
    'ventes_machines_2023.csv',
    'ventes_machines_2022.csv',
    'ventes_machines_2021.csv'
);

-- Aucun identifiant ne doit être répété dans CHECK.
SELECT
    VENTE_ID,
    COUNT(*) AS NOMBRE_OCCURRENCES
FROM CHECK_VENTES_MACHINES
GROUP BY VENTE_ID
HAVING COUNT(*) > 1;


-- Aucun identifiant ne doit être répété dans le fichier source.
SELECT
    VENTE_ID,
    COUNT(*) AS NOMBRE_OCCURRENCES
FROM META_VENTES_MACHINES
GROUP BY VENTE_ID
HAVING COUNT(*) > 1;


-- Chaque vente de CHECK doit avoir une origine.
SELECT
    c.VENTE_ID
FROM CHECK_VENTES_MACHINES c
LEFT JOIN META_VENTES_MACHINES m
    ON c.VENTE_ID = m.VENTE_ID
WHERE m.VENTE_ID IS NULL;


-- Chaque ligne source doit avoir été récupérée dans CHECK.
SELECT
    m.VENTE_ID,
    m.SOURCE_ROW_NUMBER
FROM META_VENTES_MACHINES m
LEFT JOIN CHECK_VENTES_MACHINES c
    ON m.VENTE_ID = c.VENTE_ID
WHERE c.VENTE_ID IS NULL;

-- ============================================================
-- 7. TRANSFERT DE CHECK VERS RAW
-- ============================================================

INSERT INTO AGRIDOME_RAW.VENTES.VENTES_MACHINES (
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
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER,
    LOADED_AT
)
SELECT
    c.VENTE_ID,
    c.DATE_VENTE,
    c.CONCESSION_ID,
    c.CLIENT_ID,
    c.VENDEUR_ID,
    c.MODELE_ID,
    c.NUMERO_SERIE,
    c.ETAT,
    c.ANNEE_FABRICATION,
    c.HEURES_COMPTEUR,
    c.PRIX_CATALOGUE_HT,
    c.REMISE_PCT,
    c.PRIX_VENTE_HT,
    c.MONTANT_REPRISE_HT,
    c.MODELE_REPRISE,
    c.FINANCEMENT,
    c.STATUT,
    c.COMMENTAIRE,
    m.SOURCE_FILENAME,
    m.SOURCE_ROW_NUMBER,
    CURRENT_TIMESTAMP()
FROM CHECK_VENTES_MACHINES c
INNER JOIN META_VENTES_MACHINES m
    ON c.VENTE_ID = m.VENTE_ID
WHERE NOT EXISTS (
    SELECT 1
    FROM AGRIDOME_RAW.VENTES.VENTES_MACHINES r
    WHERE r.SOURCE_FILENAME = m.SOURCE_FILENAME
      AND r.SOURCE_ROW_NUMBER = m.SOURCE_ROW_NUMBER
);

-- ============================================================
-- 8. CONTRÔLER LE NOMBRE DE LIGNES
-- Résultat attendu : ventes machines 2021 300
-- Résultat attendu : ventes machines 2022 318
-- Résultat attendu : ventes machines 2023 336
-- ============================================================
SELECT
    SOURCE_FILENAME,
    COUNT(*) AS NOMBRE_LIGNES,
    COUNT(DISTINCT VENTE_ID) AS VENTES_DISTINCTES
FROM AGRIDOME_RAW.VENTES.VENTES_MACHINES
GROUP BY SOURCE_FILENAME
ORDER BY SOURCE_FILENAME;

SELECT *
FROM AGRIDOME_RAW.VENTES.VENTES_MACHINES
WHERE SOURCE_FILENAME IN (
    'ventes_machines_2025.csv',
    'ventes_machines_2024.csv',
    'ventes_machines_2023.csv',
    'ventes_machines_2022.csv',
    'ventes_machines_2021.csv'
)
ORDER BY SOURCE_ROW_NUMBER
LIMIT 20;

-- ============================================================
-- 9. TABLE TEMPORAIRE DE CONTRÔLE
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE CHECK_VENTES_PIECES AS
SELECT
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
    CANAL
FROM AGRIDOME_RAW.VENTES.VENTES_PIECES
WHERE 1 = 0;


-- ============================================================
-- 10. VALIDATION STRUCTURELLE DES FICHIERS SÉLECTIONNÉS
-- ============================================================

COPY INTO CHECK_VENTES_PIECES
FROM @AGRIDOME_RAW.INGESTION.STG_VENTES_PIECES
PATTERN = '.*ventes_pieces_202[1-5]_(0[1-9]|1[0-2])[.]csv$'
FILE_FORMAT = (
    FORMAT_NAME = 'AGRIDOME_RAW.INGESTION.FF_CSV_AGRIDOME'
)
VALIDATION_MODE = 'RETURN_ERRORS';
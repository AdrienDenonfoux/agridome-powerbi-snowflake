-- ============================================================
-- 44_azure_snowpipe.sql
-- Notification integration, préparation Event Grid, pipe et contrôles.
-- ============================================================
-- PRÉREQUIS
-- - Script 43 exécuté : table RAW, stage Azure et format RAW existants.
-- - File queue-snowpipe-ventes créée dans stagridomeventes.
-- - Droits Azure nécessaires au consentement et aux attributions.
--
-- EXÉCUTER PAR BLOCS : PAS TOUT LE FICHIER EN UNE FOIS.
-- A : vérifier si la notification integration existe.
-- B : la créer uniquement si elle est absente.
-- C : droits Snowflake et propriétés de consentement.
-- ARRÊT 1 : consentement et rôle Azure sur la file.
-- ARRÊT 2 : abonnement Event Grid vers cette file.
-- D : créer le pipe et consulter son état.
-- ARRÊT 3 : déposer le nouveau fichier de test.
-- E : contrôler le chargement automatique.
-- F : pause/reprise facultatives, laissées commentées.
-- Aucun changement des tables GCP, CORE ou MART.
-- ============================================================

-- ============================================================
-- BLOC A : vérifier si la notification integration existe.
-- ============================================================

USE ROLE ACCOUNTADMIN;

SHOW NOTIFICATION INTEGRATIONS
    LIKE 'INT_AGRIDOME_AZURE_NOTIF_VENTES';

-- ============================================================
-- BLOC B : création UNIQUEMENT si l'objet n'existe pas.
-- Pas de OR REPLACE : ne pas remplacer une intégration utilisée.
-- ============================================================

CREATE NOTIFICATION INTEGRATION INT_AGRIDOME_AZURE_NOTIF_VENTES
    ENABLED = TRUE
    TYPE = QUEUE
    NOTIFICATION_PROVIDER = AZURE_STORAGE_QUEUE
    AZURE_STORAGE_QUEUE_PRIMARY_URI =
        'https://stagridomeventes.queue.core.windows.net/queue-snowpipe-ventes'
    AZURE_TENANT_ID =
        'd54f38fd-06cc-44e4-99ca-c5a29009728f';

-- ============================================================
-- BLOC C : droits et propriétés de consentement.
-- ============================================================

GRANT USAGE
    ON INTEGRATION INT_AGRIDOME_AZURE_NOTIF_VENTES
    TO ROLE SYSADMIN;

DESC NOTIFICATION INTEGRATION
    INT_AGRIDOME_AZURE_NOTIF_VENTES;

-- ============================================================
-- ARRÊT MANUEL 1 : CONSENTEMENT ET AUTORISATIONS AZURE
-- ============================================================

-- 1. Relever AZURE_CONSENT_URL et AZURE_MULTI_TENANT_APP_NAME.
-- 2. Ouvrir AZURE_CONSENT_URL dans le bon locataire Microsoft et
--    accepter avec une identité habilitée.
-- 3. Dans Microsoft Entra ID > Applications d'entreprise, rechercher
--    la partie avant _ de AZURE_MULTI_TENANT_APP_NAME.
-- 4. Vérifier son ID d'application avec le client_id du lien.
-- 5. Ouvrir stagridomeventes > Files d'attente > queue-snowpipe-ventes
--    > Contrôle d'accès (IAM).
-- 6. Attribuer à CETTE application, sur la file :
--        Storage Queue Data Contributor
-- 7. Laisser les permissions se propager avant la création du pipe.
--
-- L'application de notification est distincte de celle de lecture
-- des CSV : ne pas réutiliser automatiquement cette dernière.
-- Si l'URI enregistrée diffère, ne pas remplacer l'objet à l'aveugle.

-- ============================================================
-- ARRÊT MANUEL 2 : CRÉER L'ABONNEMENT EVENT GRID
-- ============================================================
-- Dans le compte de stockage stagridomeventes :
-- Événements > Ajouter un abonnement aux événements.
--
-- Nom : egsub-agridome-ventes.
-- Schéma : Schéma Event Grid.
-- Type d'événement : Microsoft.Storage.BlobCreated uniquement.
-- Nom de rubrique système si demandé : egtopic-agridome-stockage.
--
-- Destination : Storage Queue / File d'attente de stockage.
-- Compte : stagridomeventes.
-- File : queue-snowpipe-ventes.
--
-- Filtre du sujet commençant par :
-- /blobServices/default/containers/landing/blobs/ventes_machines/auto/
-- Filtre du sujet se terminant par : .csv
-- Filtre avancé :
--   Clé : data.api
--   Opérateur : String in / Chaîne dans
--   Valeurs : PutBlob, PutBlockList, CopyBlob
--
-- Créer l'abonnement AVANT de déposer le fichier de test.
-- Préparer le sous-préfixe landing/ventes_machines/auto/.
-- Ne pas redéposer ventes_machines_2021.csv déjà chargé manuellement.
-- Ne pas déposer de CSV dans auto/ avant la création du pipe.
-- Ne pas utiliser un autre consommateur sur la même file Azure.

-- ============================================================
-- BLOC D : création et état du pipe.
-- Sans OR REPLACE : si le pipe existe, sauter le CREATE et examiner
-- DESC PIPE / SYSTEM$PIPE_STATUS, sans effacer son historique.
-- ============================================================

USE ROLE SYSADMIN;
USE DATABASE AGRIDOME_RAW;
USE SCHEMA AZURE_INGESTION;

CREATE PIPE AGRIDOME_RAW.AZURE_INGESTION.PIPE_AZURE_VENTES_MACHINES
    AUTO_INGEST = TRUE
    INTEGRATION = 'INT_AGRIDOME_AZURE_NOTIF_VENTES'
AS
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
        METADATA$START_SCAN_TIME,
        'AZURE_BLOB'
    FROM @AGRIDOME_RAW.AZURE_INGESTION.STG_AZURE_VENTES_MACHINES/auto/ t
)
FILE_FORMAT = (
    FORMAT_NAME = 'AGRIDOME_RAW.AZURE_INGESTION.FF_CSV_VENTES_AZURE_RAW'
)
PATTERN = '.*ventes_machines_[0-9]{4}[.]csv'
ON_ERROR = 'SKIP_FILE';

-- START_SCAN_TIME : début de lecture du fichier.
-- SKIP_FILE : pas de chargement partiel d'un fichier en erreur.
-- Aucun FILES, FORCE, PURGE ou VALIDATION_MODE dans ce COPY de pipe.

DESC PIPE AGRIDOME_RAW.AZURE_INGESTION.PIPE_AZURE_VENTES_MACHINES;

SELECT SYSTEM$PIPE_STATUS('AGRIDOME_RAW.AZURE_INGESTION.PIPE_AZURE_VENTES_MACHINES') AS ETAT_PIPE;

-- ============================================================
-- ARRÊT MANUEL 3 : DÉPÔT DU FICHIER DE TEST
-- ============================================================
-- Seulement une fois le pipe créé, déposer :
--   ventes_machines_2023.csv
-- sous :
--   landing/ventes_machines/auto/
-- dans stagridomeventes.
--
-- Le fichier 2022 contient une anomalie structurelle volontaire :
-- il sera étudié séparément après le premier test automatique.
-- Ne pas lancer de COPY INTO manuel pour le fichier de test.
-- Ne pas lancer ALTER PIPE ... REFRESH pour ce premier essai.
-- Attendre quelques instants, puis exécuter E.

-- ============================================================
-- BLOC E : contrôles après dépôt.
-- WH_LOAD sert aux requêtes, pas au calcul serverless de Snowpipe.
-- Réexécuter ces contrôles si l'historique n'est pas encore à jour.
-- ============================================================

USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;

SELECT SYSTEM$PIPE_STATUS('AGRIDOME_RAW.AZURE_INGESTION.PIPE_AZURE_VENTES_MACHINES') AS ETAT_PIPE;

SELECT
    FILE_NAME,
    STATUS,
    ROW_COUNT,
    ROW_PARSED,
    ERROR_COUNT,
    FIRST_ERROR_MESSAGE,
    PIPE_NAME,
    LAST_LOAD_TIME
FROM TABLE(AGRIDOME_RAW.INFORMATION_SCHEMA.COPY_HISTORY(
    TABLE_NAME => 'AGRIDOME_RAW.AZURE_INGESTION.VENTES_MACHINES_RAW',
    START_TIME => DATEADD('HOUR', -24, CURRENT_TIMESTAMP())
))
ORDER BY LAST_LOAD_TIME DESC;

SELECT
    SOURCE_FICHIER,
    COUNT(*) AS NB_LIGNES,
    COUNT(DISTINCT VENTE_ID) AS NB_VENTES_DISTINCTES,
    MIN(DATE_INGESTION) AS PREMIERE_INGESTION,
    MAX(DATE_INGESTION) AS DERNIERE_INGESTION
FROM AGRIDOME_RAW.AZURE_INGESTION.VENTES_MACHINES_RAW
GROUP BY SOURCE_FICHIER
ORDER BY SOURCE_FICHIER;

-- ============================================================
-- BLOC F : pause / reprise FACULTATIVES.
-- Commandes commentées pour ne pas interrompre le test.
-- À exécuter séparément si nécessaire.
-- ============================================================

-- ALTER PIPE AGRIDOME_RAW.AZURE_INGESTION.PIPE_AZURE_VENTES_MACHINES
--     SET PIPE_EXECUTION_PAUSED = TRUE;

-- ALTER PIPE AGRIDOME_RAW.AZURE_INGESTION.PIPE_AZURE_VENTES_MACHINES
--     SET PIPE_EXECUTION_PAUSED = FALSE;

-- ============================================================
-- FIN DU SCRIPT FUSIONNÉ
-- ============================================================
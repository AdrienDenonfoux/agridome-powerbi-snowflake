-- ============================================================
-- 47_gcp_snowpipe_complet.sql
-- AgriDôme : notifications Pub/Sub, pipe GCP et contrôles.
-- ============================================================
-- PRÉREQUIS
-- - Chargement manuel GCP validé (scripts 45 et 46).
-- - Stage, table RAW et format GCS existants.
-- - Droits Google Cloud pour créer les ressources Pub/Sub,
--   configurer les notifications du bucket et attribuer les rôles.
--
-- PARAMÈTRES À REMPLACER
-- <ID_PROJET_GCP> : ID réel du projet, pas son nom d'affichage.
-- <NOM_BUCKET_GCP> : nom réel du bucket, sans gs://.
-- <COMPTE_SERVICE_NOTIFICATION> : valeur récupérée au BLOC B.
--
-- EXÉCUTION PAR BLOCS UNIQUEMENT.
-- Les commandes Google Cloud Shell sont commentées : les copier
-- sans le préfixe SQL '-- ' dans Google Cloud Shell, pas dans Snowsight.
-- Aucune modification d'Azure, CORE ou MART.
-- ============================================================

-- ============================================================
-- ÉTAPE A : GOOGLE CLOUD SHELL (PAS DU SQL)
-- ============================================================
-- Préfixe réservé aux nouveaux fichiers automatisés :
-- gs://agridome-gcp-data/landing/ventes_pieces/auto/
-- Ne déposer aucun fichier de test avant la création du pipe.
-- Les préfixes GCS n'ont pas besoin d'être créés à l'avance.
--
-- Exécuter une commande à la fois et examiner les résultats.
-- Si un topic/abonnement existe déjà, l'inspecter au lieu de le recréer.
-- Ne pas dupliquer une notification de bucket déjà configurée.
--
-- PROJET='project-99b9c1b1-695b-4cb4-b91'
-- BUCKET='agridome-gcp-data'
--
-- gcloud services enable pubsub.googleapis.com --project="$PROJET"
--
-- gcloud pubsub topics create topic-agridome-pieces --project="$PROJET"
--
-- gcloud pubsub subscriptions create sub-agridome-pieces --topic="projects/$PROJET/topics/topic-agridome-pieces" --expiration-period=never --project="$PROJET"
--
-- La livraison par défaut est PULL : ne pas configurer PUSH.
-- Réserver cet abonnement à Snowflake ; ne pas tirer/acquitter ses
-- messages manuellement ni l'utiliser dans une autre application.
--
-- Vérifier les notifications existantes avant de créer la suivante :
-- gcloud storage buckets notifications list "gs://$BUCKET" --project="$PROJET"
--
-- gcloud storage buckets notifications create "gs://$BUCKET" --topic="projects/$PROJET/topics/topic-agridome-pieces" --event-types=OBJECT_FINALIZE --object-prefix=landing/ventes_pieces/auto/ --payload-format=json --project="$PROJET"
--
-- Cette commande configure la publication par Cloud Storage.
-- Vérifier son succès : le service Cloud Storage doit pouvoir
-- publier sur le topic (rôle Pub/Sub Publisher pour son agent de service).
-- Ne pas poursuivre si la commande signale une erreur de permissions.
--
-- Relever le nom complet de l'abonnement :
-- gcloud pubsub subscriptions describe sub-agridome-pieces --format="value(name)" --project="$PROJET"
-- Résultat attendu : projects/project-99b9c1b1-695b-4cb4-b91/subscriptions/sub-agridome-pieces

-- ============================================================
-- BLOC B : SNOWFLAKE, notification integration.
-- ============================================================

USE ROLE ACCOUNTADMIN;

SHOW NOTIFICATION INTEGRATIONS LIKE 'INT_AGRIDOME_GCS_NOTIF_PIECES';

-- Exécuter ce CREATE uniquement si l'objet exact n'existe pas.
-- Remplacer <ID_PROJET_GCP> AVANT l'exécution.
CREATE NOTIFICATION INTEGRATION INT_AGRIDOME_GCS_NOTIF_PIECES
    TYPE = QUEUE
    NOTIFICATION_PROVIDER = GCP_PUBSUB
    ENABLED = TRUE
    GCP_PUBSUB_SUBSCRIPTION_NAME =
        'projects/project-99b9c1b1-695b-4cb4-b91/subscriptions/sub-agridome-pieces';

GRANT USAGE ON INTEGRATION INT_AGRIDOME_GCS_NOTIF_PIECES
    TO ROLE SYSADMIN;

DESC NOTIFICATION INTEGRATION INT_AGRIDOME_GCS_NOTIF_PIECES;

-- ============================================================
-- ARRÊT MANUEL C : AUTORISATIONS GOOGLE CLOUD
-- ============================================================
-- Relever GCP_PUBSUB_SERVICE_ACCOUNT dans le DESC ci-dessus.
-- Cette identité est DISTINCTE du compte de service de la storage
-- integration : ne pas recopier STORAGE_GCP_SERVICE_ACCOUNT.
--
-- Dans Google Cloud Shell, définir les variables (les redéfinir si
-- une nouvelle session a été ouverte), puis attribuer les DEUX rôles :
--
-- PROJET='project-99b9c1b1-695b-4cb4-b91'
-- SA='rlaeyhpqqs@awseuwest3-ba98.iam.gserviceaccount.com'
--
-- gcloud pubsub subscriptions add-iam-policy-binding sub-agridome-pieces --member="serviceAccount:$SA" --role="roles/pubsub.subscriber" --project="$PROJET"
--
-- gcloud projects add-iam-policy-binding "$PROJET"  --member="serviceAccount:$SA" --role="roles/monitoring.viewer"
--
-- Pub/Sub Subscriber : sur l'abonnement, lire et acquitter les messages.
-- Monitoring Viewer : sur le projet de l'abonnement, lire ses métriques.
-- Attendre la propagation des deux attributions avant CREATE PIPE.
-- Alternative console : Permissions de l'abonnement, puis IAM du projet.
-- Si une politique d'organisation refuse l'identité externe, conserver
-- le message et faire examiner la restriction par l'administrateur.

-- ============================================================
-- BLOC D : CRÉER LE PIPE, APRÈS LES AUTORISATIONS.
-- ============================================================

USE ROLE SYSADMIN;
USE DATABASE AGRIDOME_RAW;
USE SCHEMA GCP_INGESTION;

-- Pas de OR REPLACE : préserver l'historique d'un pipe existant.
-- Si le pipe existe déjà, ne pas le recréer : examiner son état.
CREATE PIPE AGRIDOME_RAW.GCP_INGESTION.PIPE_GCS_VENTES_PIECES
    AUTO_INGEST = TRUE
    INTEGRATION = 'INT_AGRIDOME_GCS_NOTIF_PIECES'
AS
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
        METADATA$START_SCAN_TIME,
        'GOOGLE_CLOUD_STORAGE'
    FROM @AGRIDOME_RAW.GCP_INGESTION.STG_GCS_VENTES_PIECES/auto/ t
)
FILE_FORMAT = (
    FORMAT_NAME = 'AGRIDOME_RAW.GCP_INGESTION.FF_CSV_VENTES_PIECES_GCS_RAW'
)
PATTERN = '.*ventes_pieces_[0-9]{4}_[0-9]{2}[.]csv'
ON_ERROR = 'SKIP_FILE';

-- Le PATTERN sélectionne les noms mensuels standards, pas les _v2.
-- Cela ne remplace pas un futur dédoublonnage métier par LIGNE_ID.

DESC PIPE AGRIDOME_RAW.GCP_INGESTION.PIPE_GCS_VENTES_PIECES;

SELECT SYSTEM$PIPE_STATUS('AGRIDOME_RAW.GCP_INGESTION.PIPE_GCS_VENTES_PIECES') AS ETAT_PIPE;

-- ============================================================
-- ARRÊT MANUEL E : DÉPOSER LE NOUVEAU FICHIER DE TEST.
-- ============================================================
-- Après la création du pipe, téléverser ventes_pieces_2021_02.csv :
-- gs://agridome-gcp-data/landing/ventes_pieces/auto/ventes_pieces_2021_02.csv
--
-- Ne pas redéposer janvier, déjà chargé manuellement.
-- Si février a déjà été chargé dans cette table, choisir un autre
-- fichier mensuel encore absent pour éviter de dupliquer les données.
-- Ne pas lancer de COPY INTO manuel pour ce fichier.
-- Ne pas lancer ALTER PIPE ... REFRESH pour ce premier test.
-- Les événements doivent avoir payload-format=json.
-- Attendre environ une minute, puis exécuter les contrôles F.

-- ============================================================
-- BLOC F : CONTRÔLES APRÈS DÉPÔT.
-- WH_LOAD sert aux requêtes, pas au calcul serverless de Snowpipe.
-- ============================================================

USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;

SELECT SYSTEM$PIPE_STATUS('AGRIDOME_RAW.GCP_INGESTION.PIPE_GCS_VENTES_PIECES') AS ETAT_PIPE;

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
    TABLE_NAME => 'AGRIDOME_RAW.GCP_INGESTION.VENTES_PIECES_RAW',
    START_TIME => DATEADD('HOUR', -24, CURRENT_TIMESTAMP())
))
ORDER BY LAST_LOAD_TIME DESC;

SELECT

    SOURCE_FICHIER,
    COUNT(*) AS NB_LIGNES,
    COUNT(DISTINCT LIGNE_ID) AS NB_LIGNES_DISTINCTES,
    COUNT(DISTINCT TICKET_ID) AS NB_TICKETS_DISTINCTS,
    MIN(DATE_INGESTION) AS PREMIERE_INGESTION,
    MAX(DATE_INGESTION) AS DERNIERE_INGESTION
FROM AGRIDOME_RAW.GCP_INGESTION.VENTES_PIECES_RAW
GROUP BY SOURCE_FICHIER
ORDER BY SOURCE_FICHIER;

SELECT LIGNE_ID, COUNT(*) AS NB_OCCURRENCES
FROM AGRIDOME_RAW.GCP_INGESTION.VENTES_PIECES_RAW
GROUP BY LIGNE_ID
HAVING COUNT(*) > 1
ORDER BY NB_OCCURRENCES DESC, LIGNE_ID;

-- ============================================================
-- BLOC G : PAUSE / REPRISE FACULTATIVES, COMMENTÉES.
-- ============================================================

-- ALTER PIPE AGRIDOME_RAW.GCP_INGESTION.PIPE_GCS_VENTES_PIECES
--     SET PIPE_EXECUTION_PAUSED = TRUE;

-- ALTER PIPE AGRIDOME_RAW.GCP_INGESTION.PIPE_GCS_VENTES_PIECES
--     SET PIPE_EXECUTION_PAUSED = FALSE;

-- ============================================================
-- FIN DU SCRIPT
-- ============================================================
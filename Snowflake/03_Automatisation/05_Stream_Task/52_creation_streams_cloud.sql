-- =============================================================
-- 52_creation_streams_cloud.sql
-- AgriDôme Data Platform | 17/11/2026
-- =============================================================
-- OBJECTIF
-- Créer les deux streams dédiés au futur raccordement RAW -> CORE.
-- Contrôler leur configuration et lire les lignes sans les consommer.
--
-- PRÉREQUIS DÉJÀ VALIDÉS
-- - RAW Azure et GCP alimentées par Snowpipe.
-- - Vues de préparation 49 et audit manuel 51 fonctionnels.
-- - Rejeu du mode AUDIT_SEUL : 0 nouvel événement, 0 vente insérée.
-- - SYSADMIN gère les objets du laboratoire ; WH_LOAD existe.
--
-- PORTÉE
-- Ce fichier crée uniquement deux streams (et active au besoin le
-- change tracking des tables lors de leur première création).
-- Il ne fait aucun INSERT/UPDATE/DELETE/MERGE de données métier.
-- Il ne modifie pas les pipes, les vues 49, la procédure 51 ou MART.
-- Il ne crée ni procédure consommatrice ni task.
--
-- CHOIX 1 : APPEND_ONLY = TRUE
-- Le contrat des RAW de ce laboratoire est : ajouts par COPY/Snowpipe.
-- Un append-only suit les insertions, PAS les UPDATE/DELETE/TRUNCATE.
-- Ne pas corriger les RAW en place ; garder la trace de la source.
-- Si le besoin devient une réplication des mises à jour/suppressions,
-- il faudra redéfinir le contrat et utiliser un stream adapté.
--
-- CHOIX 2 : SHOW_INITIAL_ROWS = TRUE
-- Le premier lot consommé expose les lignes présentes à la création.
-- Les changements survenus après cette création seront disponibles
-- lors des consommations suivantes.
-- Cela évite d'abandonner des arrivages survenus après l'audit 51
-- mais avant la création des streams.
-- L'historique est donc volontairement réexposé à la future procédure.
-- Celle-ci devra reconnaître les événements déjà audités et les clés
-- déjà présentes dans CORE, sans les réinsérer ni les écraser.
-- Ce script NE réalise PAS cette consommation/reprise.
--
-- REJOUER LE FICHIER
-- IF NOT EXISTS conserve le stream et sa position s'il existe déjà.
-- Cela ne vérifie ni ne corrige sa configuration : contrôler le bloc B.
-- Ne pas utiliser CREATE OR REPLACE STREAM pour une simple relance.
-- Ne pas remplacer/recréer les tables RAW sous-jacentes.
--
-- LECTURE / CONSOMMATION
-- SELECT, COUNT(*) et aperçu : ne déplacent pas la position du stream.
-- Un DML lisant le stream peut la déplacer au COMMIT, même avec filtre.
-- CTAS (CREATE TABLE AS SELECT ... FROM stream) peut aussi le consommer :
-- ne pas faire de capture CTAS d'un stream pour un simple diagnostic.
-- Un ROLLBACK de la transaction consommatrice conserve sa position.
-- Une requête sur les vues 49 ou un CALL de la procédure 51 ne lit PAS
-- ces streams et ne remplace donc pas leur consommation.
--
-- EXPIRATION
-- Un stream est un suivi de changements, pas une sauvegarde permanente.
-- Consommer avant STALE_AFTER ; surveiller STALE via SHOW STREAMS.
-- Ne pas laisser les streams non consommés pendant une longue pause.
-- SYSTEM$STREAM_HAS_DATA ne maintient pas un stream rempli indéfiniment.
-- En cas de stream obsolète : planifier une reprise, ne pas le recréer
-- machinalement en abandonnant les changements non traités.
-- =============================================================

USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;

-- =============================================================
-- BLOC A : créer les streams. Exécuter les deux CREATE séparément.
-- Ces commandes supposent les droits CREATE STREAM sur le schéma
-- et les droits requis sur la table ; la première activation du change
-- tracking peut nécessiter le propriétaire de la table.
-- =============================================================

CREATE STREAM IF NOT EXISTS
    AGRIDOME_RAW.AZURE_INGESTION.STR_AZURE_VENTES_MACHINES
ON TABLE
    AGRIDOME_RAW.AZURE_INGESTION.VENTES_MACHINES_RAW
APPEND_ONLY = TRUE
SHOW_INITIAL_ROWS = TRUE
COMMENT = 'AgriDome Azure machines : ajouts RAW, reprise initiale, consommateur CORE dedie';

CREATE STREAM IF NOT EXISTS
    AGRIDOME_RAW.GCP_INGESTION.STR_GCS_VENTES_PIECES
ON TABLE
    AGRIDOME_RAW.GCP_INGESTION.VENTES_PIECES_RAW
APPEND_ONLY = TRUE
SHOW_INITIAL_ROWS = TRUE
COMMENT = 'AgriDome GCP pieces : ajouts RAW, reprise initiale, consommateur CORE dedie';

-- =============================================================
-- BLOC B : configuration et rétention. Résultat B1 à transmettre.
-- =============================================================

-- B1 : deux streams attendus avec ces noms.
-- Contrôler table source, mode APPEND_ONLY, STALE = false,
-- et l'échéance STALE_AFTER. Le résultat peut montrer d'autres streams
-- si d'autres objets portant un nom similaire ont été créés entre-temps.
SHOW STREAMS LIKE 'STR_%VENTES%' IN DATABASE AGRIDOME_RAW;

-- B2/B3 : propriétés détaillées, utiles en complément si nécessaire.
DESCRIBE STREAM
    AGRIDOME_RAW.AZURE_INGESTION.STR_AZURE_VENTES_MACHINES;

DESCRIBE STREAM
    AGRIDOME_RAW.GCP_INGESTION.STR_GCS_VENTES_PIECES;

-- =============================================================
-- BLOC C : contrôles de lecture uniquement.
-- Ne pas entourer ces SELECT d'un INSERT ou d'un CTAS.
-- Les requêtes suivantes ne consomment PAS les streams.
-- =============================================================

-- C1 : nombre exact de lignes exposées à cet instant.
-- Première création, sources inchangées depuis le bilan précédent :
--   AZURE_MACHINES : 618 lignes / 618 clés distinctes ;
--   GCP_PIECES     : 1335 lignes / 1335 clés distinctes.
-- Ce sont des attentes conditionnelles, pas des assertions codées.
-- Après consommation future du lot initial, ces nombres changeront.
SELECT
    'AZURE_MACHINES' AS FLUX,
    COUNT(*) AS NB_LIGNES_STREAM,
    COUNT(DISTINCT VENTE_ID) AS NB_CLES_DISTINCTES,
    COALESCE(COUNT_IF(METADATA$ACTION <> 'INSERT'), 0)
        AS NB_ACTIONS_AUTRES_QUE_INSERT,
    COALESCE(COUNT_IF(METADATA$ISUPDATE), 0)
        AS NB_MARQUEES_UPDATE
FROM AGRIDOME_RAW.AZURE_INGESTION.STR_AZURE_VENTES_MACHINES
UNION ALL
SELECT
    'GCP_PIECES',
    COUNT(*),
    COUNT(DISTINCT LIGNE_ID),
    COALESCE(COUNT_IF(METADATA$ACTION <> 'INSERT'), 0),
    COALESCE(COUNT_IF(METADATA$ISUPDATE), 0)
FROM AGRIDOME_RAW.GCP_INGESTION.STR_GCS_VENTES_PIECES
ORDER BY FLUX;

-- C2 : signal de présence pour la future condition de déclenchement.
-- TRUE est attendu pour le lot initial non vide.
-- TRUE ne garantit pas toujours la présence effective de lignes :
-- confirmer avec C1 ; la future procédure doit gérer un lot vide.
-- FALSE ne prouve pas que CORE est à jour : lire aussi le bilan métier.
SELECT
    'AZURE_MACHINES' AS FLUX,
    SYSTEM$STREAM_HAS_DATA(
        'AGRIDOME_RAW.AZURE_INGESTION.STR_AZURE_VENTES_MACHINES'
    ) AS A_DES_CHANGEMENTS
UNION ALL
SELECT
    'GCP_PIECES',
    SYSTEM$STREAM_HAS_DATA(
        'AGRIDOME_RAW.GCP_INGESTION.STR_GCS_VENTES_PIECES'
    );

-- C3 : aperçu machines. METADATA$ROW_ID est un identifiant technique,
-- pas la clé métier VENTE_ID utilisée pour le dédoublonnage.
SELECT
    VENTE_ID,
    SOURCE_FICHIER,
    SOURCE_LIGNE,
    DATE_INGESTION,
    METADATA$ACTION AS ACTION_STREAM,
    METADATA$ISUPDATE AS EST_MISE_A_JOUR,
    METADATA$ROW_ID AS ID_TECHNIQUE_STREAM
FROM AGRIDOME_RAW.AZURE_INGESTION.STR_AZURE_VENTES_MACHINES
ORDER BY SOURCE_FICHIER, SOURCE_LIGNE
LIMIT 10;

-- C4 : aperçu pièces.
SELECT
    LIGNE_ID,
    TICKET_ID,
    SOURCE_FICHIER,
    SOURCE_LIGNE,
    DATE_INGESTION,
    METADATA$ACTION AS ACTION_STREAM,
    METADATA$ISUPDATE AS EST_MISE_A_JOUR,
    METADATA$ROW_ID AS ID_TECHNIQUE_STREAM
FROM AGRIDOME_RAW.GCP_INGESTION.STR_GCS_VENTES_PIECES
ORDER BY SOURCE_FICHIER, SOURCE_LIGNE
LIMIT 10;

-- =============================================================
-- ARRÊT VOLONTAIRE : aucun stream consommé.
-- À transmettre : B1 + C1 + C2 (pas besoin des aperçus sauf anomalie).
-- =============================================================
-- ÉTAPE SUIVANTE : traitement incrémental manuel, avant les tasks.
-- Il devra notamment :
-- 1. Précréer ses tables de travail hors de la transaction consommatrice.
-- 2. Capturer l'intégralité de chaque stream par DML dans la transaction.
-- 3. Appliquer les règles de typage, de qualité et de dédoublonnage,
--    y compris les conflits avec les données déjà présentes.
-- 4. Tracer les rejets/écarts ; ne pas simplement les filtrer et les perdre.
-- 5. Insérer les seules nouvelles clés admissibles, sans UPDATE historique.
-- 6. Valider audit + écritures + positions des streams ensemble.
--    En cas d'erreur, annuler cet ensemble pour permettre le rejeu.
-- Le mode audit consommateur devra conserver durablement le lot en attente
-- si les écritures CORE sont désactivées : consommer puis oublier les
-- nouvelles ventes en mode audit ne serait pas une reprise fiable.
-- Ne PAS brancher une task appelant seulement la procédure 51 sur
-- SYSTEM$STREAM_HAS_DATA : 51 ne consomme pas ces streams.
-- Un stream dédié par consommateur indépendant ; ne pas partager la
-- même position avec un autre traitement concurrent.
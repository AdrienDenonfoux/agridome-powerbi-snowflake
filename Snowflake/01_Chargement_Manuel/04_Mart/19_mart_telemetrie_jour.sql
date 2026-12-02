-- ============================================================
-- 19_mart_telemetrie_jour.sql
-- ============================================================
-- OBJECTIF
--   Construire les agrégats journaliers de télémétrie.
--
-- SOURCE
--   AGRIDOME_CORE.TELEMETRIE.MESSAGES
--
-- CIBLE
--   AGRIDOME_MART.TELEMETRIE.FACT_TELEMETRIE_JOUR
--
-- GRAIN
--   Une ligne par NUMERO_SERIE et DATE_JOUR_UTC.
--
-- IMPORTANT
--   Pas d'automatisation dans ce fichier.
--   Pas de modification RAW ou CORE.
--   Reconstruction complète de la cible.
--   Même session pour les temporaires et $RUN_ID.
--
-- LIMITES
--   Journée en UTC, pas en heure locale française.
--   Pas de ligne pour une journée sans message.
--   Pas de calcul d'heures d'utilisation.
--   Moyennes par message, non pondérées par le temps.
-- ============================================================


-- ============================================================
-- 0. CONTEXTE
-- ============================================================

USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;

CREATE DATABASE IF NOT EXISTS AGRIDOME_MART;

CREATE SCHEMA IF NOT EXISTS AGRIDOME_MART.TELEMETRIE;

USE DATABASE AGRIDOME_MART;
USE SCHEMA TELEMETRIE;

SET RUN_ID = (SELECT UUID_STRING());

SELECT $RUN_ID AS RUN_ID_EXECUTION;


-- ============================================================
-- 1. VÉRIFIER LA SOURCE
-- ============================================================

SELECT
    COUNT(*) AS NOMBRE_MESSAGES,
    COUNT(DISTINCT MSG_ID) AS MSG_ID_DISTINCTS,
    COUNT(DISTINCT NUMERO_SERIE) AS NOMBRE_MACHINES,
    MIN(HORODATAGE_UTC) AS PREMIER_MESSAGE_UTC,
    MAX(HORODATAGE_UTC) AS DERNIER_MESSAGE_UTC

FROM AGRIDOME_CORE.TELEMETRIE.MESSAGES;


-- Doit retourner zéro ligne.
-- Si ce contrôle échoue, corriger CORE avant de poursuivre.

SELECT
    MSG_ID,
    COUNT(*) AS OCCURRENCES

FROM AGRIDOME_CORE.TELEMETRIE.MESSAGES

GROUP BY MSG_ID

HAVING MSG_ID IS NULL
    OR COUNT(*) > 1;


-- Doit retourner zéro.

SELECT
    COUNT(*) AS MESSAGES_SANS_CLE_OU_DATE

FROM AGRIDOME_CORE.TELEMETRIE.MESSAGES

WHERE NUMERO_SERIE IS NULL
   OR HORODATAGE_UTC IS NULL;


-- ============================================================
-- 2. TABLE CIBLE
-- ============================================================

CREATE TABLE IF NOT EXISTS
    AGRIDOME_MART.TELEMETRIE.FACT_TELEMETRIE_JOUR (
        NUMERO_SERIE                    VARCHAR,
        DATE_JOUR_UTC                   DATE,

        NB_MESSAGES                     NUMBER(18, 0),
        PREMIER_MESSAGE_UTC             TIMESTAMP_NTZ,
        DERNIER_MESSAGE_UTC              TIMESTAMP_NTZ,

        NB_MESURES_TEMPERATURE           NUMBER(18, 0),
        SOMME_TEMP_LIQUIDE_C             NUMBER(24, 2),
        TEMP_LIQUIDE_MOY_C               NUMBER(12, 4),
        TEMP_LIQUIDE_MAX_C               NUMBER(10, 2),

        NB_MESURES_PRESSION              NUMBER(18, 0),
        SOMME_PRESSION_HYDRAULIQUE_BAR   NUMBER(24, 2),
        PRESSION_HYDRAULIQUE_MOY_BAR     NUMBER(14, 4),
        PRESSION_HYDRAULIQUE_MIN_BAR     NUMBER(12, 2),

        NB_MESURES_COMPTEUR              NUMBER(18, 0),
        HEURES_MOTEUR_MIN                NUMBER(14, 2),
        HEURES_MOTEUR_MAX                NUMBER(14, 2),

        NB_POSITIONS_VALIDES             NUMBER(18, 0),

        NB_MESSAGES_CODES_EXPLOITABLES   NUMBER(18, 0),
        NB_MESSAGES_AVEC_CODE_DEFAUT     NUMBER(18, 0),

        TAUX_TEMPERATURE_DISPONIBLE_PCT  NUMBER(7, 2),
        TAUX_PRESSION_DISPONIBLE_PCT     NUMBER(7, 2),
        TAUX_POSITION_DISPONIBLE_PCT     NUMBER(7, 2),

        TRANSFORMED_AT                  TIMESTAMP_LTZ,
        RUN_ID                          VARCHAR
    );


-- ============================================================
-- 3. FIGER LA SOURCE DE CETTE EXÉCUTION
-- ============================================================
-- Les agrégats et les contrôles utiliseront ce même instantané.
--
-- Pas de jointure avec le parc à ce stade :
-- on évite de multiplier les mesures et de recopier
-- des attributs de rattachement non historisés.
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_TEL_JOUR_SOURCE AS

SELECT
    MSG_ID,
    NUMERO_SERIE,
    HORODATAGE_UTC,
    HORODATAGE_UTC::DATE AS DATE_JOUR_UTC,

    HEURES_MOTEUR,
    TEMP_LIQUIDE_C,
    PRESSION_HYDRAULIQUE_BAR,
    LATITUDE,
    LONGITUDE,
    CODES_DEFAUT

FROM AGRIDOME_CORE.TELEMETRIE.MESSAGES;


-- ============================================================
-- 4. AGRÉGATS PAR MACHINE ET JOUR
-- ============================================================
-- COUNT(colonne) compte seulement les valeurs non NULL.
--
-- SUM et AVG restent NULL si aucune mesure n'est disponible.
-- On ne remplace pas une température absente par zéro.
--
-- Les sommes sont conservées pour permettre ensuite
-- des moyennes pondérées par le nombre de mesures.
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_TEL_JOUR_AGREGATS AS

SELECT
    NUMERO_SERIE,
    DATE_JOUR_UTC,

    COUNT(*) AS NB_MESSAGES,

    MIN(HORODATAGE_UTC) AS PREMIER_MESSAGE_UTC,
    MAX(HORODATAGE_UTC) AS DERNIER_MESSAGE_UTC,

    COUNT(TEMP_LIQUIDE_C) AS NB_MESURES_TEMPERATURE,
    SUM(TEMP_LIQUIDE_C) AS SOMME_TEMP_LIQUIDE_C,
    AVG(TEMP_LIQUIDE_C) AS TEMP_LIQUIDE_MOY_C,
    MAX(TEMP_LIQUIDE_C) AS TEMP_LIQUIDE_MAX_C,

    COUNT(
        PRESSION_HYDRAULIQUE_BAR
    ) AS NB_MESURES_PRESSION,

    SUM(
        PRESSION_HYDRAULIQUE_BAR
    ) AS SOMME_PRESSION_HYDRAULIQUE_BAR,

    AVG(
        PRESSION_HYDRAULIQUE_BAR
    ) AS PRESSION_HYDRAULIQUE_MOY_BAR,

    MIN(
        PRESSION_HYDRAULIQUE_BAR
    ) AS PRESSION_HYDRAULIQUE_MIN_BAR,

    COUNT(HEURES_MOTEUR) AS NB_MESURES_COMPTEUR,
    MIN(HEURES_MOTEUR) AS HEURES_MOTEUR_MIN,
    MAX(HEURES_MOTEUR) AS HEURES_MOTEUR_MAX,

    SUM(
        IFF(
            LATITUDE IS NOT NULL
            AND LONGITUDE IS NOT NULL,
            1,
            0
        )
    ) AS NB_POSITIONS_VALIDES,

    SUM(
        IFF(
            IS_ARRAY(CODES_DEFAUT),
            1,
            0
        )
    ) AS NB_MESSAGES_CODES_EXPLOITABLES,

    SUM(
        IFF(
            IS_ARRAY(CODES_DEFAUT)
            AND ARRAY_SIZE(CODES_DEFAUT) > 0,
            1,
            0
        )
    ) AS NB_MESSAGES_AVEC_CODE_DEFAUT

FROM TMP_TEL_JOUR_SOURCE

GROUP BY
    NUMERO_SERIE,
    DATE_JOUR_UTC;


-- ============================================================
-- 5. TAUX DE DISPONIBILITÉ
-- ============================================================
-- Dénominateur : messages effectivement présents dans CORE.
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_TEL_JOUR_FINAL AS

SELECT
    a.*,

    ROUND(
        100.0 * NB_MESURES_TEMPERATURE
        / NULLIF(NB_MESSAGES, 0),
        2
    ) AS TAUX_TEMPERATURE_DISPONIBLE_PCT,

    ROUND(
        100.0 * NB_MESURES_PRESSION
        / NULLIF(NB_MESSAGES, 0),
        2
    ) AS TAUX_PRESSION_DISPONIBLE_PCT,

    ROUND(
        100.0 * NB_POSITIONS_VALIDES
        / NULLIF(NB_MESSAGES, 0),
        2
    ) AS TAUX_POSITION_DISPONIBLE_PCT

FROM TMP_TEL_JOUR_AGREGATS a;


-- ============================================================
-- 6. BILAN AVANT PUBLICATION
-- ============================================================

SELECT
    COUNT(*) AS LIGNES_MACHINE_JOUR,
    COUNT(DISTINCT NUMERO_SERIE) AS NOMBRE_MACHINES,
    MIN(DATE_JOUR_UTC) AS PREMIER_JOUR_UTC,
    MAX(DATE_JOUR_UTC) AS DERNIER_JOUR_UTC,
    SUM(NB_MESSAGES) AS TOTAL_MESSAGES_REPRESENTES

FROM TMP_TEL_JOUR_FINAL;


-- ECART doit être égal à zéro.

SELECT
    (
        SELECT COUNT(*)
        FROM TMP_TEL_JOUR_SOURCE
    ) AS MESSAGES_SOURCE,

    (
        SELECT COALESCE(SUM(NB_MESSAGES), 0)
        FROM TMP_TEL_JOUR_FINAL
    ) AS MESSAGES_AGREGES,

    MESSAGES_SOURCE - MESSAGES_AGREGES AS ECART;


-- Doit retourner zéro ligne.

SELECT
    NUMERO_SERIE,
    DATE_JOUR_UTC,
    COUNT(*) AS OCCURRENCES

FROM TMP_TEL_JOUR_FINAL

GROUP BY NUMERO_SERIE, DATE_JOUR_UTC

HAVING COUNT(*) > 1;


-- Doit retourner zéro ligne.

SELECT
    NUMERO_SERIE,
    DATE_JOUR_UTC,
    NB_MESSAGES,
    NB_MESURES_TEMPERATURE,
    NB_MESURES_PRESSION,
    NB_MESURES_COMPTEUR,
    NB_POSITIONS_VALIDES,
    NB_MESSAGES_CODES_EXPLOITABLES,
    NB_MESSAGES_AVEC_CODE_DEFAUT

FROM TMP_TEL_JOUR_FINAL

WHERE NB_MESSAGES <= 0

   OR NB_MESURES_TEMPERATURE > NB_MESSAGES

   OR NB_MESURES_PRESSION > NB_MESSAGES

   OR NB_MESURES_COMPTEUR > NB_MESSAGES

   OR NB_POSITIONS_VALIDES > NB_MESSAGES

   OR NB_MESSAGES_CODES_EXPLOITABLES > NB_MESSAGES

   OR NB_MESSAGES_AVEC_CODE_DEFAUT
        > NB_MESSAGES_CODES_EXPLOITABLES;


-- Aperçu du résultat.

SELECT *
FROM TMP_TEL_JOUR_FINAL
ORDER BY NUMERO_SERIE, DATE_JOUR_UTC
LIMIT 30;


-- ============================================================
-- POINT D'ARRÊT MANUEL
-- ============================================================
-- Vérifier :
--   - source non vide et correspondant au périmètre voulu ;
--   - aucune clé ni date absente ;
--   - aucun MSG_ID répété dans CORE ;
--   - aucun doublon machine/jour ;
--   - ECART = 0 ;
--   - contrôles de compteurs sans anomalie.
--
-- Ne pas publier un instantané vide.
-- ============================================================


-- ============================================================
-- 7. PUBLICATION TRANSACTIONNELLE
-- ============================================================
-- En cas d'erreur : ROLLBACK;
-- Ne pas exécuter COMMIT après une erreur.
-- ============================================================

BEGIN TRANSACTION;


DELETE FROM
    AGRIDOME_MART.TELEMETRIE.FACT_TELEMETRIE_JOUR;


INSERT INTO AGRIDOME_MART.TELEMETRIE.FACT_TELEMETRIE_JOUR (
    NUMERO_SERIE,
    DATE_JOUR_UTC,
    NB_MESSAGES,
    PREMIER_MESSAGE_UTC,
    DERNIER_MESSAGE_UTC,

    NB_MESURES_TEMPERATURE,
    SOMME_TEMP_LIQUIDE_C,
    TEMP_LIQUIDE_MOY_C,
    TEMP_LIQUIDE_MAX_C,

    NB_MESURES_PRESSION,
    SOMME_PRESSION_HYDRAULIQUE_BAR,
    PRESSION_HYDRAULIQUE_MOY_BAR,
    PRESSION_HYDRAULIQUE_MIN_BAR,

    NB_MESURES_COMPTEUR,
    HEURES_MOTEUR_MIN,
    HEURES_MOTEUR_MAX,

    NB_POSITIONS_VALIDES,
    NB_MESSAGES_CODES_EXPLOITABLES,
    NB_MESSAGES_AVEC_CODE_DEFAUT,

    TAUX_TEMPERATURE_DISPONIBLE_PCT,
    TAUX_PRESSION_DISPONIBLE_PCT,
    TAUX_POSITION_DISPONIBLE_PCT,

    TRANSFORMED_AT,
    RUN_ID
)

SELECT
    NUMERO_SERIE,
    DATE_JOUR_UTC,
    NB_MESSAGES,
    PREMIER_MESSAGE_UTC,
    DERNIER_MESSAGE_UTC,

    NB_MESURES_TEMPERATURE,
    SOMME_TEMP_LIQUIDE_C,
    TEMP_LIQUIDE_MOY_C,
    TEMP_LIQUIDE_MAX_C,

    NB_MESURES_PRESSION,
    SOMME_PRESSION_HYDRAULIQUE_BAR,
    PRESSION_HYDRAULIQUE_MOY_BAR,
    PRESSION_HYDRAULIQUE_MIN_BAR,

    NB_MESURES_COMPTEUR,
    HEURES_MOTEUR_MIN,
    HEURES_MOTEUR_MAX,

    NB_POSITIONS_VALIDES,
    NB_MESSAGES_CODES_EXPLOITABLES,
    NB_MESSAGES_AVEC_CODE_DEFAUT,

    TAUX_TEMPERATURE_DISPONIBLE_PCT,
    TAUX_PRESSION_DISPONIBLE_PCT,
    TAUX_POSITION_DISPONIBLE_PCT,

    CURRENT_TIMESTAMP(),
    $RUN_ID

FROM TMP_TEL_JOUR_FINAL;


-- ============================================================
-- 8. CONTRÔLES DANS LA TRANSACTION
-- ============================================================
-- ECART_LIGNES et ECART_MESSAGES doivent être égaux à zéro.
-- ============================================================

SELECT
    (
        SELECT COUNT(*)
        FROM TMP_TEL_JOUR_FINAL
    ) AS LIGNES_ATTENDUES,

    (
        SELECT COUNT(*)
        FROM AGRIDOME_MART.TELEMETRIE.FACT_TELEMETRIE_JOUR
    ) AS LIGNES_MART,

    LIGNES_ATTENDUES - LIGNES_MART AS ECART_LIGNES,

    (
        SELECT COUNT(*)
        FROM TMP_TEL_JOUR_SOURCE
    ) AS MESSAGES_SOURCE,

    (
        SELECT COALESCE(SUM(NB_MESSAGES), 0)
        FROM AGRIDOME_MART.TELEMETRIE.FACT_TELEMETRIE_JOUR
    ) AS MESSAGES_MART,

    MESSAGES_SOURCE - MESSAGES_MART AS ECART_MESSAGES;


-- Doit retourner zéro ligne.

SELECT
    NUMERO_SERIE,
    DATE_JOUR_UTC,
    COUNT(*) AS OCCURRENCES

FROM AGRIDOME_MART.TELEMETRIE.FACT_TELEMETRIE_JOUR

GROUP BY NUMERO_SERIE, DATE_JOUR_UTC

HAVING COUNT(*) > 1;


-- ============================================================
-- POINT D'ARRÊT : VALIDER OU ANNULER
-- ============================================================
-- Exécuter UNE SEULE commande après vérification :
--
-- COMMIT;
--
-- OU :
--
-- ROLLBACK;
--
-- Fermer la transaction avant de poursuivre.
-- ============================================================


-- ============================================================
-- 9. PREMIÈRE ANALYSE : VOLUMES PAR MOIS
-- ============================================================

SELECT
    DATE_TRUNC('MONTH', DATE_JOUR_UTC)::DATE AS MOIS_UTC,

    COUNT(*) AS NOMBRE_MACHINE_JOURS,

    COUNT(
        DISTINCT NUMERO_SERIE
    ) AS MACHINES_AVEC_MESSAGES,

    SUM(NB_MESSAGES) AS NOMBRE_MESSAGES,

    SUM(
        NB_MESSAGES_AVEC_CODE_DEFAUT
    ) AS MESSAGES_AVEC_CODE_DEFAUT

FROM AGRIDOME_MART.TELEMETRIE.FACT_TELEMETRIE_JOUR

GROUP BY 1

ORDER BY 1;


-- ============================================================
-- 10. MOYENNES MENSUELLES CORRECTEMENT PONDÉRÉES
-- ============================================================
-- Ne pas calculer simplement AVG(TEMP_LIQUIDE_MOY_C) :
-- chaque journée n'a pas le même nombre de mesures.
--
-- On utilise les sommes et les nombres de mesures disponibles.
-- ============================================================

SELECT
    NUMERO_SERIE,

    DATE_TRUNC(
        'MONTH', DATE_JOUR_UTC
    )::DATE AS MOIS_UTC,

    ROUND(
        SUM(SOMME_TEMP_LIQUIDE_C)
        / NULLIF(SUM(NB_MESURES_TEMPERATURE), 0),
        2
    ) AS TEMP_MOYENNE_MENSUELLE_C,

    MAX(
        TEMP_LIQUIDE_MAX_C
    ) AS TEMP_MAX_MENSUELLE_C,

    ROUND(
        SUM(SOMME_PRESSION_HYDRAULIQUE_BAR)
        / NULLIF(SUM(NB_MESURES_PRESSION), 0),
        2
    ) AS PRESSION_MOYENNE_MENSUELLE_BAR

FROM AGRIDOME_MART.TELEMETRIE.FACT_TELEMETRIE_JOUR

GROUP BY
    NUMERO_SERIE,
    DATE_TRUNC('MONTH', DATE_JOUR_UTC)::DATE

ORDER BY NUMERO_SERIE, MOIS_UTC;


-- ============================================================
-- 11. JOURNÉES AVEC MESURES PARTIELLES
-- ============================================================

SELECT
    NUMERO_SERIE,
    DATE_JOUR_UTC,
    NB_MESSAGES,
    TAUX_TEMPERATURE_DISPONIBLE_PCT,
    TAUX_PRESSION_DISPONIBLE_PCT,
    TAUX_POSITION_DISPONIBLE_PCT

FROM AGRIDOME_MART.TELEMETRIE.FACT_TELEMETRIE_JOUR

WHERE TAUX_TEMPERATURE_DISPONIBLE_PCT < 100
   OR TAUX_PRESSION_DISPONIBLE_PCT < 100
   OR TAUX_POSITION_DISPONIBLE_PCT < 100

ORDER BY
    DATE_JOUR_UTC,
    NUMERO_SERIE;


-- ============================================================
-- FIN DU FICHIER
-- ============================================================
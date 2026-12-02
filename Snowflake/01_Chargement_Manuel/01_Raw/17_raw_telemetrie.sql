-- ============================================================
-- 17_raw_telemetrie.sql
-- ============================================================
-- OBJECTIF
--   Charger les fichiers JSON gzip de télémétrie dans RAW.
--   Conserver les messages sans transformation métier.
--   Explorer leur structure et les premières anomalies.
--
-- SOURCE LOCALE
--   data/telemetrie/2025/MM/telemetrie_YYYYMMDD.json.gz
--
-- STAGE
--   AGRIDOME_RAW.INGESTION.STG_TELEMETRIE
--
-- CIBLE
--   AGRIDOME_RAW.TELEMETRIE.MESSAGES
--
-- IMPORTANT
--   Aucun nettoyage métier dans ce fichier.
--   Aucun dédoublonnage sur MSG_ID.
--   Aucune écriture dans CORE ou AUDIT.
--   Aucun FORCE = TRUE.
--   Aucun remplacement de la table RAW.
-- ============================================================


-- ============================================================
-- 0. CONTEXTE
-- ============================================================

USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;

USE DATABASE AGRIDOME_RAW;

-- ============================================================
-- POINT D'ARRÊT : DÉPOSER LES FICHIERS
-- ============================================================
-- Déposer les fichiers .json.gz dans le stage.
--
-- Deux organisations acceptées par le PATTERN ci-dessous :
--
--   Racine du stage :
--     telemetrie_20250101.json.gz
--
--   Sous-dossiers conservés :
--     2025/01/telemetrie_20250101.json.gz
--
--
-- Ne pas déposer l'archive ZIP complète.
-- ============================================================


-- ============================================================
-- 1. INVENTAIRE DU STAGE
-- ============================================================

LIST @AGRIDOME_RAW.INGESTION.STG_TELEMETRIE
    PATTERN = '.*telemetrie_2025[0-9]{4}[.]json[.]gz$';


-- ============================================================
-- 2. TABLE RAW
-- ============================================================
-- PAYLOAD contient le message JSON.
--
-- Les métadonnées permettent de retrouver sa provenance.
--
-- CREATE TABLE IF NOT EXISTS conserve une table existante.
-- ============================================================

CREATE TRANSIENT TABLE IF NOT EXISTS
    AGRIDOME_RAW.TELEMETRIE.MESSAGES (
        PAYLOAD             VARIANT,
        SOURCE_FILENAME     VARCHAR,
        SOURCE_ROW_NUMBER   NUMBER,
        LOADED_AT           TIMESTAMP_LTZ
    );


-- ============================================================
-- 3. APERÇU DIRECT DU STAGE
-- ============================================================
-- Vérifier que $1 contient bien un objet JSON.
-- Cette lecture n'insère rien dans RAW.
-- ============================================================

SELECT
    t.$1 AS PAYLOAD,
    METADATA$FILENAME AS SOURCE_FILENAME,
    METADATA$FILE_ROW_NUMBER AS SOURCE_ROW_NUMBER

FROM @AGRIDOME_RAW.INGESTION.STG_TELEMETRIE (
    FILE_FORMAT =>
        'AGRIDOME_RAW.INGESTION.FF_JSON_TELEMETRIE',

    PATTERN =>
        '.*telemetrie_2025[0-9]{4}[.]json[.]gz$'
) t

LIMIT 10;


-- ============================================================
-- 4. CHARGEMENT RAW
-- ============================================================
-- Les anomalies métier restent dans PAYLOAD.
--
-- ON_ERROR = ABORT_STATEMENT :
--   une erreur de lecture JSON bloque cette commande COPY.
--
-- Les messages portant le même MSG_ID ne sont pas supprimés.
-- ============================================================

COPY INTO AGRIDOME_RAW.TELEMETRIE.MESSAGES (
    PAYLOAD,
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER,
    LOADED_AT
)
FROM (
    SELECT
        t.$1,
        METADATA$FILENAME,
        METADATA$FILE_ROW_NUMBER,
        CURRENT_TIMESTAMP()

    FROM @AGRIDOME_RAW.INGESTION.STG_TELEMETRIE t
)
PATTERN = '.*telemetrie_2025[0-9]{4}[.]json[.]gz$'
ON_ERROR = 'ABORT_STATEMENT';


-- ============================================================
-- 5. CONTRÔLES DE CHARGEMENT
-- ============================================================

SELECT
    COUNT(*) AS NOMBRE_MESSAGES_RAW,
    COUNT(DISTINCT SOURCE_FILENAME) AS NOMBRE_FICHIERS_CHARGES,
    MIN(LOADED_AT) AS PREMIER_CHARGEMENT,
    MAX(LOADED_AT) AS DERNIER_CHARGEMENT

FROM AGRIDOME_RAW.TELEMETRIE.MESSAGES;


SELECT
    SOURCE_FILENAME,
    COUNT(*) AS NOMBRE_MESSAGES

FROM AGRIDOME_RAW.TELEMETRIE.MESSAGES

GROUP BY SOURCE_FILENAME

ORDER BY SOURCE_FILENAME;


-- Les messages attendus sont des objets JSON.

SELECT
    TYPEOF(PAYLOAD) AS TYPE_PAYLOAD,
    COUNT(*) AS NOMBRE_MESSAGES

FROM AGRIDOME_RAW.TELEMETRIE.MESSAGES

GROUP BY TYPEOF(PAYLOAD)

ORDER BY TYPE_PAYLOAD;


-- ============================================================
-- 6. LIRE LES CHAMPS SIMPLES ET IMBRIQUÉS
-- ============================================================
-- Les clés JSON sont sensibles à la casse.
-- Les chemins ci-dessous suivent les noms de la source.
--
-- Aucun remplacement des valeurs sources.
-- ============================================================

SELECT
    PAYLOAD:msg_id::VARCHAR AS MSG_ID,
    PAYLOAD:numero_serie::VARCHAR AS NUMERO_SERIE,
    PAYLOAD:horodatage::VARCHAR AS HORODATAGE_BRUT,

    PAYLOAD:moteur:heures_moteur AS HEURES_MOTEUR_BRUTES,
    PAYLOAD:moteur:regime_tr_min AS REGIME_MOTEUR_BRUT,
    PAYLOAD:moteur:charge_pct AS CHARGE_MOTEUR_BRUTE,

    PAYLOAD:moteur:temp_liquide_c AS TEMP_ANCIEN_CHAMP,
    PAYLOAD:moteur:temperature_liquide_c AS TEMP_NOUVEAU_CHAMP,

    PAYLOAD:hydraulique:pression_bar AS PRESSION_HYDRAULIQUE,
    PAYLOAD:hydraulique:temp_huile_c AS TEMPERATURE_HUILE,

    PAYLOAD:position:lat AS LATITUDE,
    PAYLOAD:position:lon AS LONGITUDE,

    PAYLOAD:codes_defaut AS CODES_DEFAUT,

    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER

FROM AGRIDOME_RAW.TELEMETRIE.MESSAGES

LIMIT 30;


-- ============================================================
-- 7. PREMIER INVENTAIRE DES MACHINES ET IDENTIFIANTS
-- ============================================================

SELECT
    COUNT(*) AS MESSAGES_RAW,

    COUNT(
        DISTINCT PAYLOAD:msg_id::VARCHAR
    ) AS MSG_ID_DISTINCTS,

    COUNT(
        DISTINCT PAYLOAD:numero_serie::VARCHAR
    ) AS NUMEROS_SERIE_DISTINCTS,

    COUNT_IF(
        NULLIF(TRIM(PAYLOAD:msg_id::VARCHAR), '') IS NULL
    ) AS MSG_ID_ABSENTS

FROM AGRIDOME_RAW.TELEMETRIE.MESSAGES;


-- ============================================================
-- 8. REPÉRER LES MSG_ID RÉPÉTÉS
-- ============================================================
-- Un identifiant répété est un candidat au dédoublonnage.
-- La comparaison du contenu sera faite dans CORE.
--
-- Rien n'est supprimé ici.
-- ============================================================

SELECT
    PAYLOAD:msg_id::VARCHAR AS MSG_ID,
    COUNT(*) AS NOMBRE_OCCURRENCES

FROM AGRIDOME_RAW.TELEMETRIE.MESSAGES

WHERE NULLIF(
    TRIM(PAYLOAD:msg_id::VARCHAR),
    ''
) IS NOT NULL

GROUP BY PAYLOAD:msg_id::VARCHAR

HAVING COUNT(*) > 1

ORDER BY
    NOMBRE_OCCURRENCES DESC,
    MSG_ID;


-- ============================================================
-- 9. OBSERVER L'ÉVOLUTION DU CHAMP TEMPÉRATURE
-- ============================================================
-- Les deux noms de champ restent présents dans RAW.
-- La future transformation CORE les harmonisera.
-- ============================================================

SELECT
    COUNT_IF(
        PAYLOAD:moteur:temp_liquide_c IS NOT NULL
    ) AS MESSAGES_AVEC_ANCIEN_CHAMP,

    COUNT_IF(
        PAYLOAD:moteur:temperature_liquide_c IS NOT NULL
    ) AS MESSAGES_AVEC_NOUVEAU_CHAMP

FROM AGRIDOME_RAW.TELEMETRIE.MESSAGES;


-- ============================================================
-- 10. OBSERVER LES FORMATS D'HORODATAGE
-- ============================================================
-- Diagnostic textuel seulement.
-- La conversion et la convention de fuseau seront définies
-- explicitement dans le traitement CORE.
-- ============================================================

SELECT
    CASE
        WHEN REGEXP_LIKE(
            PAYLOAD:horodatage::VARCHAR,
            '^[0-9]{2}/[0-9]{2}/[0-9]{4} .*'
        )
            THEN 'FORMAT_FRANCAIS'

        WHEN REGEXP_LIKE(
            PAYLOAD:horodatage::VARCHAR,
            '^[0-9]{4}-[0-9]{2}-[0-9]{2}T.*'
        )
            THEN 'FORMAT_ISO'

        ELSE 'AUTRE_OU_ABSENT'
    END AS FORMAT_HORODATAGE,

    COUNT(*) AS NOMBRE_MESSAGES

FROM AGRIDOME_RAW.TELEMETRIE.MESSAGES

GROUP BY 1

ORDER BY 1;


-- ============================================================
-- 11. EXPLORER LES CODES DÉFAUT
-- ============================================================
-- FLATTEN reçoit un tableau vide si la valeur n'est pas
-- un tableau, pour éviter d'explorer un objet inattendu.
--
-- Les messages sans code ne produisent aucune ligne ici.
-- ============================================================

SELECT
    r.PAYLOAD:numero_serie::VARCHAR AS NUMERO_SERIE,
    r.PAYLOAD:horodatage::VARCHAR AS HORODATAGE_BRUT,
    f.INDEX AS POSITION_DANS_TABLEAU,
    f.VALUE AS CODE_DEFAUT,
    r.SOURCE_FILENAME

FROM AGRIDOME_RAW.TELEMETRIE.MESSAGES r,
LATERAL FLATTEN(
    INPUT => IFF(
        IS_ARRAY(r.PAYLOAD:codes_defaut),
        r.PAYLOAD:codes_defaut,
        ARRAY_CONSTRUCT()
    )
) f

LIMIT 50;


-- ============================================================
-- FIN DU FICHIER
-- ============================================================
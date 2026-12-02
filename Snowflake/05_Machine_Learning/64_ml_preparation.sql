-- ============================================================
-- 64_ml_preparation.sql
-- Installer le labo et contrôler les séries chronologiques.
-- ============================================================
-- PRÉREQUIS
-- - Accès à WH_LOAD, ou remplacer son nom dans les quatre scripts.
-- - Droits CREATE SCHEMA dans AGRIDOME_CORE et droits de création dans ML_LAB.
--
-- EXÉCUTER PAR BLOCS : PAS TOUT LE FICHIER EN UNE FOIS.
-- A : créer le schéma, le stage et le format.
-- ARRÊT : déposer les fichiers normalisés nécessaires à chaque exercice.
-- B : créer et contrôler la série de ventes.
-- C : créer et contrôler les séries de télémétrie. B et C sont indépendants.
-- Aucune écriture dans RAW, CORE métier ou MART ; aucune tâche.
-- ============================================================

-- ============================================================
-- BLOC A : installer le labo.
-- ============================================================
USE WAREHOUSE WH_LOAD;

CREATE SCHEMA IF NOT EXISTS AGRIDOME_CORE.ML_LAB;

USE SCHEMA AGRIDOME_CORE.ML_LAB;

CREATE STAGE IF NOT EXISTS ST_ML;

CREATE FILE FORMAT IF NOT EXISTS FF_ML TYPE=CSV FIELD_DELIMITER=';' SKIP_HEADER=1
 FIELD_OPTIONALLY_ENCLOSED_BY='"' DATE_FORMAT='YYYY-MM-DD';

-- ============================================================
-- ARRÊT : préparer les exports UTF-8 avec point-virgule et en-tête.
-- ============================================================
-- ventes_jour.csv : JOUR;QUANTITE, exactement une ligne par jour civil.
-- Agréger les quantités de pièces vendues depuis MART, sur une période chargée.
-- Mettre 0 seulement si l’absence de vente est confirmée ; ne pas inventer les jours non chargés.
-- telemetrie_jour.csv : MACHINE;JOUR;VALEUR, une ligne par machine et jour.
-- Choisir une seule mesure homogène, p. ex. température moteur maximale du jour.
-- anomalies_jour.csv : MACHINE;JOUR, une ligne par machine/jour annoté anormal.
-- Transformer les dates/heures du corrigé en jours avec le même fuseau que l’agrégat.
-- Si le corrigé indique une plage, étendre à ses jours couverts, puis dédupliquer.
-- Ne pas utiliser ce corrigé pour construire les valeurs de télémétrie.
LIST @ST_ML;

-- ============================================================
-- BLOC B : série de ventes.
-- ============================================================
CREATE OR REPLACE VIEW V_VENTES AS
SELECT $1::DATE::TIMESTAMP_NTZ AS JOUR, $2::FLOAT AS QTE
FROM @ST_ML/ventes_jour.csv (FILE_FORMAT => 'AGRIDOME_CORE.ML_LAB.FF_ML');

SELECT MIN(JOUR) AS DEBUT, MAX(JOUR) AS FIN, COUNT(*) AS LIGNES,
 COUNT(DISTINCT JOUR) AS JOURS, DATEDIFF(day, MIN(JOUR), MAX(JOUR))+1 AS JOURS_ATTENDUS,
 COALESCE(COUNT_IF(JOUR IS NULL OR QTE IS NULL),0) AS INVALIDES FROM V_VENTES;
-- Pour le 65 : au moins 84 jours, aucun invalide ; LIGNES = JOURS = JOURS_ATTENDUS.

-- ============================================================
-- BLOC C : séries de télémétrie.
-- ============================================================
CREATE OR REPLACE VIEW V_TELEMETRIE AS
SELECT NULLIF(TRIM($1::VARCHAR),'') AS MACHINE, $2::DATE::TIMESTAMP_NTZ AS JOUR, $3::FLOAT AS MESURE
FROM @ST_ML/telemetrie_jour.csv (FILE_FORMAT => 'AGRIDOME_CORE.ML_LAB.FF_ML');

SELECT MACHINE, MIN(JOUR), MAX(JOUR), COUNT(*) AS LIGNES, COUNT(DISTINCT JOUR) AS JOURS,
 DATEDIFF(day,MIN(JOUR),MAX(JOUR))+1 AS JOURS_ATTENDUS,
 COALESCE(COUNT_IF(MACHINE IS NULL OR JOUR IS NULL OR MESURE IS NULL),0) AS INVALIDES
FROM V_TELEMETRIE GROUP BY MACHINE ORDER BY MACHINE;
-- Pour le 67 : choisir une machine avec au moins 84 jours continus et valides.

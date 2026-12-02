-- ============================================================
-- 67_ml_anomalies_telemetrie.sql
-- Détecter et évaluer les anomalies d’une machine.
-- ============================================================
-- PRÉREQUIS
-- - Script 64, bloc C contrôlé ; choisir une machine valide.
-- - Droits de créer un modèle SNOWFLAKE.ML.ANOMALY_DETECTION dans ML_LAB.
-- - Pour le bloc D : fichier anomalies_jour.csv normalisé à partir du corrigé.
--
-- EXÉCUTER PAR BLOCS : PAS TOUT LE FICHIER EN UNE FOIS.
-- A : choisir une machine et préparer une fenêtre chronologique.
-- B : entraîner sans étiquettes.
-- C : détecter les écarts sur les 28 derniers jours.
-- D : comparer au corrigé sur ces seuls jours.
-- Aucune écriture dans RAW, CORE métier ou MART ; aucune tâche.
-- ============================================================

-- ============================================================
-- BLOC A : choisir et découper la série.
-- ============================================================
USE WAREHOUSE WH_LOAD;

USE SCHEMA AGRIDOME_CORE.ML_LAB;

SET MACHINE_ML = (SELECT MIN(MACHINE) FROM V_TELEMETRIE WHERE MACHINE IS NOT NULL);

-- Si nécessaire, remplacer la sélection par SET MACHINE_ML = 'identifiant';
CREATE OR REPLACE TABLE TELEMETRIE_SNAPSHOT AS
SELECT MACHINE,JOUR,MESURE FROM V_TELEMETRIE WHERE MACHINE=$MACHINE_ML;

CREATE OR REPLACE VIEW V_TEL_TRAIN AS SELECT JOUR,MESURE FROM TELEMETRIE_SNAPSHOT
WHERE JOUR<=DATEADD(day,-28,(SELECT MAX(JOUR) FROM TELEMETRIE_SNAPSHOT));

CREATE OR REPLACE VIEW V_TEL_TEST AS SELECT JOUR,MESURE FROM TELEMETRIE_SNAPSHOT
WHERE JOUR>DATEADD(day,-28,(SELECT MAX(JOUR) FROM TELEMETRIE_SNAPSHOT));

SELECT $MACHINE_ML AS MACHINE, (SELECT COUNT(*) FROM V_TEL_TRAIN) AS NB_TRAIN,
 (SELECT COUNT(*) FROM V_TEL_TEST) AS NB_TEST;
-- Arrêt si la machine n’a pas passé les contrôles du 64 ou si NB_TRAIN < 56 / NB_TEST <> 28.

-- ============================================================
-- BLOC B : entraîner sans corrigé.
-- ============================================================
CREATE OR REPLACE SNOWFLAKE.ML.ANOMALY_DETECTION ML_TEL(
 INPUT_DATA => TABLE(V_TEL_TRAIN), TIMESTAMP_COLNAME => 'JOUR', TARGET_COLNAME => 'MESURE', LABEL_COLNAME => '',
 CONFIG_OBJECT => {'evaluate':false});

-- ============================================================
-- BLOC C : scorer les jours réservés.
-- ============================================================
CREATE OR REPLACE TABLE TEL_ALERTES AS
SELECT TS::DATE AS JOUR,Y AS MESURE,FORECAST,LOWER_BOUND,UPPER_BOUND,IS_ANOMALY
FROM TABLE(ML_TEL!DETECT_ANOMALIES(INPUT_DATA => TABLE(V_TEL_TEST),
 TIMESTAMP_COLNAME => 'JOUR', TARGET_COLNAME => 'MESURE', CONFIG_OBJECT => {'prediction_interval':0.99}));

SELECT * FROM TEL_ALERTES ORDER BY JOUR;
-- Vérifier 28 jours scorés et aucun IS_ANOMALY à NULL avant D.

-- ============================================================
-- BLOC D : mesurer les écarts avec le corrigé.
-- ============================================================
LIST @ST_ML PATTERN='.*anomalies_jour[.]csv';

-- Arrêt si le fichier est absent. Les jours absents du corrigé sont supposés négatifs.
WITH ref AS (
 SELECT DISTINCT $2::DATE AS JOUR FROM @ST_ML/anomalies_jour.csv
 (FILE_FORMAT => 'AGRIDOME_CORE.ML_LAB.FF_ML')
 WHERE TRIM($1::VARCHAR)=(SELECT MIN(MACHINE) FROM TELEMETRIE_SNAPSHOT)
), c AS (
 SELECT COALESCE(COUNT_IF(IS_ANOMALY AND r.JOUR IS NOT NULL),0) AS VP,
  COALESCE(COUNT_IF(IS_ANOMALY AND r.JOUR IS NULL),0) AS FP,
  COALESCE(COUNT_IF(NOT IS_ANOMALY AND r.JOUR IS NOT NULL),0) AS FN,
  COALESCE(COUNT_IF(NOT IS_ANOMALY AND r.JOUR IS NULL),0) AS VN
 FROM TEL_ALERTES a LEFT JOIN ref r ON r.JOUR=a.JOUR
)
SELECT *, VP/NULLIF(VP+FP,0) AS PRECISION, VP/NULLIF(VP+FN,0) AS RAPPEL FROM c;
-- Sans anomalie annotée sur la fenêtre, le rappel est indéfini.
-- Une anomalie statistique n’est pas un diagnostic de panne.

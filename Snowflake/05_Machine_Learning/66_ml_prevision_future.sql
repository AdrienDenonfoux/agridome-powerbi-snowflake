-- ============================================================
-- 66_ml_prevision_future.sql
-- Prévoir les 28 jours après la dernière date chargée.
-- ============================================================
-- PRÉREQUIS
-- - Script 65 terminé et résultats examinés.
-- - Pour changer d’historique, revalider le 64 puis recréer le snapshot au 65.
--
-- EXÉCUTER PAR BLOCS : PAS TOUT LE FICHIER EN UNE FOIS.
-- A : vérifier la date de fin.
-- B : réentraîner sur tout le snapshot.
-- C : enregistrer la prévision et ses bornes.
-- Aucune écriture dans RAW, CORE métier ou MART ; aucune tâche.
-- ============================================================

-- ============================================================
-- BLOC A : vérifier la période.
-- ============================================================
USE WAREHOUSE WH_LOAD;

USE SCHEMA AGRIDOME_CORE.ML_LAB;

SELECT MIN(JOUR), MAX(JOUR), COUNT(*) FROM VENTES_SNAPSHOT;
-- Si le snapshot est ancien, la sortie ne couvre pas les prochains jours calendaires.

-- ============================================================
-- BLOC B : entraîner le modèle final.
-- ============================================================
CREATE OR REPLACE SNOWFLAKE.ML.FORECAST ML_PIECES_FINAL(
 INPUT_DATA => TABLE(VENTES_SNAPSHOT), TIMESTAMP_COLNAME => 'JOUR', TARGET_COLNAME => 'QTE',
 CONFIG_OBJECT => {'frequency':'1 day','evaluate':false});

-- ============================================================
-- BLOC C : matérialiser les prévisions du labo.
-- ============================================================
CREATE OR REPLACE TABLE PIECES_PREVISION_28J AS
SELECT TS::DATE AS JOUR, FORECAST AS QTE_PREVUE, LOWER_BOUND, UPPER_BOUND
FROM TABLE(ML_PIECES_FINAL!FORECAST(FORECASTING_PERIODS => 28,
 CONFIG_OBJECT => {'prediction_interval':0.95}));
 
SELECT * FROM PIECES_PREVISION_28J ORDER BY JOUR;
-- Attendu : 28 lignes à compter du lendemain du dernier réel.
-- Les bornes sont des intervalles de prédiction, pas des garanties.

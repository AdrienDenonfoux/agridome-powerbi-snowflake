-- ============================================================
-- 65_ml_prevision_evaluation.sql
-- Tester une prévision des pièces sur les 28 derniers jours connus.
-- ============================================================
-- PRÉREQUIS
-- - Script 64, bloc B contrôlé ; au moins 84 jours continus.
-- - Droits de créer un modèle SNOWFLAKE.ML.FORECAST dans ML_LAB.
--
-- EXÉCUTER PAR BLOCS : PAS TOUT LE FICHIER EN UNE FOIS.
-- A : figer l’historique et séparer apprentissage et test.
-- B : entraîner sans lire les 28 jours de test.
-- C : prévoir 28 jours et comparer à la référence J−28.
-- Aucune écriture dans RAW, CORE métier ou MART ; aucune tâche.
-- ============================================================

-- ============================================================
-- BLOC A : figer et découper.
-- ============================================================
USE WAREHOUSE WH_LOAD;

USE SCHEMA AGRIDOME_CORE.ML_LAB;

CREATE OR REPLACE TABLE VENTES_SNAPSHOT AS SELECT * FROM V_VENTES;

CREATE OR REPLACE VIEW V_VENTES_TRAIN AS SELECT JOUR,QTE FROM VENTES_SNAPSHOT
WHERE JOUR <= DATEADD(day,-28,(SELECT MAX(JOUR) FROM VENTES_SNAPSHOT));

SELECT COUNT(*) AS NB_TRAIN, MIN(JOUR), MAX(JOUR) FROM V_VENTES_TRAIN;
-- Attendu : au moins 56 jours d’apprentissage ; vérifier avant B.

-- ============================================================
-- BLOC B : entraîner le modèle de test.
-- ============================================================
CREATE OR REPLACE SNOWFLAKE.ML.FORECAST ML_PIECES_TEST(
 INPUT_DATA => TABLE(V_VENTES_TRAIN), TIMESTAMP_COLNAME => 'JOUR', TARGET_COLNAME => 'QTE',
 CONFIG_OBJECT => {'frequency':'1 day','evaluate':false});

-- ============================================================
-- BLOC C : conserver les prévisions et mesurer les erreurs.
-- ============================================================
CREATE OR REPLACE TABLE PIECES_TEST AS
SELECT f.TS AS JOUR, a.QTE AS REEL, f.FORECAST AS PREVU, b.QTE AS NAIF_J28,
 f.LOWER_BOUND AS BORNE_BASSE, f.UPPER_BOUND AS BORNE_HAUTE
FROM TABLE(ML_PIECES_TEST!FORECAST(FORECASTING_PERIODS => 28)) f
LEFT JOIN VENTES_SNAPSHOT a ON a.JOUR=f.TS
LEFT JOIN V_VENTES_TRAIN b ON b.JOUR=DATEADD(day,-28,f.TS);

SELECT * FROM PIECES_TEST ORDER BY JOUR;
SELECT COUNT(*) AS JOURS, COUNT(REEL) AS JOURS_REELS, COUNT(NAIF_J28) AS JOURS_NAIFS,
 AVG(ABS(REEL-PREVU)) AS MAE_MODELE, AVG(ABS(REEL-NAIF_J28)) AS MAE_NAIF
FROM PIECES_TEST WHERE PREVU IS NOT NULL;
-- MAE : erreur absolue moyenne, en pièces. Plus petite = meilleure sur ce lot.
-- Ne comparer les MAE que si les trois comptages valent 28.
-- J−28 garde le même jour de semaine et n’utilise aucun réel du test.

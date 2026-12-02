-- =============================================================
-- AgriDôme | 57 — planification du traitement 53 → 54 → 55
-- =============================================================
-- A crée la tâche suspendue. B, C et D sont à lancer séparément.
-- À faire seulement si le privilège manque, par un rôle habilité :
-- GRANT EXECUTE TASK ON ACCOUNT TO ROLE SYSADMIN;
-- =============================================================

-- =============================================================
-- A. Installation (ne remplace pas une tâche préexistante).
-- =============================================================
USE ROLE ACCOUNTADMIN;
GRANT EXECUTE TASK ON ACCOUNT TO ROLE SYSADMIN;

-- CRON : SCHEDULE = 'USING CRON 0 7,10 * * 5L UTC'
-- # __________ minute (0-59)
-- # | ________ hour (0-23)
-- # | | ______ day of month (1-31, or L)
-- # | | | ____ month (1-12, JAN-DEC)
-- # | | | | __ day of week (0-6, SUN-SAT, or L)
-- # | | | | |
-- # | | | | |
-- # * * * * *
-- Every hour starting at 9 AM and ending at 5 PM on Sundays 
--SCHEDULE = 'USING CRON 0 9-17 * * SUN UTC'

  
USE ROLE SYSADMIN;
CREATE TASK IF NOT EXISTS AGRIDOME_CORE.CLOUD_PREP.TASK_VENTES_CLOUD
    WAREHOUSE = WH_LOAD
    SCHEDULE = '15 MINUTES'
    -- SCHEDULE = 'USING CRON 15 * * * * UTC'
    SUSPEND_TASK_AFTER_NUM_FAILURES = 3
    COMMENT = 'AgriDome : capture streams, traitement CORE, alimentation MART'
AS
DECLARE
    v_capture VARIANT;
    v_core VARIANT;
    v_mart VARIANT;
    e53 EXCEPTION (-20653, 'Capture 53 : statut SUCCES non retourne.');
    e54 EXCEPTION (-20654, 'CORE 54 : statut SUCCES non retourne.');
    e55 EXCEPTION (-20655, 'MART 55 : statut SUCCES non retourne.');
BEGIN
    CALL AGRIDOME_CORE.CLOUD_PREP.SP_CAPTURER_STREAMS_CLOUD(FALSE) INTO :v_capture;
    IF (COALESCE(v_capture:STATUT::VARCHAR, '') <> 'SUCCES') THEN
        RAISE e53;
    END IF;
    CALL AGRIDOME_CORE.CLOUD_PREP.SP_TRAITER_INBOX_CLOUD(TRUE, FALSE) INTO :v_core;
    IF (COALESCE(v_core:STATUT::VARCHAR, '') <> 'SUCCES') THEN
        RAISE e54;
    END IF;
    CALL AGRIDOME_CORE.CLOUD_PREP.SP_ALIMENTER_MART_VENTES(FALSE) INTO :v_mart;
    IF (COALESCE(v_mart:STATUT::VARCHAR, '') <> 'SUCCES') THEN
        RAISE e55;
    END IF;
    RETURN OBJECT_CONSTRUCT('STATUT', 'SUCCES', 'CAPTURE_53', v_capture,
        'CORE_54', v_core, 'MART_55', v_mart);
END;

SHOW TASKS LIKE 'TASK_VENTES_CLOUD' IN SCHEMA AGRIDOME_CORE.CLOUD_PREP;

-- =============================================================
-- B. Test asynchrone à lancer séparément, tâche encore suspendue.
-- EXECUTE TASK AGRIDOME_CORE.CLOUD_PREP.TASK_VENTES_CLOUD;
-- =============================================================

-- C. Suivi : exécuter après le test, actualiser jusqu'au résultat final.
SELECT NAME, STATE, SCHEDULED_TIME, COMPLETED_TIME, QUERY_ID, ERROR_CODE, ERROR_MESSAGE
FROM TABLE(AGRIDOME_CORE.INFORMATION_SCHEMA.TASK_HISTORY(
    TASK_NAME => 'TASK_VENTES_CLOUD', RESULT_LIMIT => 25))
WHERE DATABASE_NAME = 'AGRIDOME_CORE' AND SCHEMA_NAME = 'CLOUD_PREP'
ORDER BY SCHEDULED_TIME DESC;

SELECT * FROM AGRIDOME_CORE.AUDIT.CLOUD_MART_RUNS
ORDER BY STARTED_AT DESC LIMIT 5;


// Use the table function "TASK_HISTORY()"
USE ROLE SYSADMIN;
USE DATABASE AGRIDOME_CORE;

SELECT *
FROM TABLE(INFORMATION_SCHEMA.TASK_HISTORY())
ORDER BY SCHEDULED_TIME DESC;

SELECT NAME, STATE, SCHEDULED_TIME, COMPLETED_TIME, ERROR_CODE, ERROR_MESSAGE
FROM TABLE(AGRIDOME_CORE.INFORMATION_SCHEMA.TASK_HISTORY(
    SCHEDULED_TIME_RANGE_START => DATEADD('hour', -4, CURRENT_TIMESTAMP()),
    RESULT_LIMIT => 5,
    TASK_NAME => 'TASK_VENTES_CLOUD'))
ORDER BY SCHEDULED_TIME DESC;

-- =============================================================
-- D. Activer seulement après un test SUCCEEDED et vérification de l'audit.
ALTER TASK AGRIDOME_CORE.CLOUD_PREP.TASK_VENTES_CLOUD RESUME;

-- Pause des prochains passages (ne pas lancer 56 tant qu'un passage tourne).
ALTER TASK AGRIDOME_CORE.CLOUD_PREP.TASK_VENTES_CLOUD SUSPEND;

-- Pas de condition WHEN sur les streams : une exécution doit pouvoir
-- reprendre une file existante ou resynchroniser MART après un échec.
-- Les passages à vide sollicitent aussi WH_LOAD. Suspendre hors essais
-- ou adapter la cadence si le besoin métier ne justifie pas 15 minutes.
-- =============================================================

SHOW TASKS LIKE 'TASK_VENTES_CLOUD' IN SCHEMA AGRIDOME_CORE.CLOUD_PREP;
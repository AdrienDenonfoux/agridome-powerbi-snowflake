-- ============================================================
-- 56_orchestration_ventes_cloud.sql | AgriDôme Data Platform
-- ============================================================
-- Exécution manuelle réelle : prévoir une session sans transaction ouverte.
-- Ne pas exécuter en parallèle des scripts 53, 54 ou 55.
-- Ne crée ni tâche ni stream ; ne remet aucune table à zéro.
-- Chaque procédure gère ses propres transactions.
-- ============================================================


USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;

-- A. Exécuter le bloc entier, de EXECUTE IMMEDIATE au $$; final.
EXECUTE IMMEDIATE $$
DECLARE
    v_capture VARIANT;
    v_core VARIANT;
    v_mart VARIANT;
    e_tx EXCEPTION (-20650, 'Executer le 56 hors transaction ouverte.');
    e_capture EXCEPTION (-20653, 'Etape 53 : statut SUCCES non retourne.');
    e_core EXCEPTION (-20654, 'Etape 54 : statut SUCCES non retourne.');
    e_mart EXCEPTION (-20655, 'Etape 55 : statut SUCCES non retourne.');
BEGIN
    IF (CURRENT_TRANSACTION() IS NOT NULL) THEN
        RAISE e_tx;
    END IF;

    -- FALSE : capture réelle, sans test d’annulation.
    CALL AGRIDOME_CORE.CLOUD_PREP.SP_CAPTURER_STREAMS_CLOUD(FALSE)
        INTO :v_capture;
    IF (COALESCE(v_capture:STATUT::VARCHAR, '') <> 'SUCCES') THEN
        RAISE e_capture;
    END IF;

    -- TRUE : insertion CORE autorisée. FALSE : pas de test d’échec.
    -- Ne pas sauter cette étape si la capture est vide : la file peut contenir un reliquat.
    CALL AGRIDOME_CORE.CLOUD_PREP.SP_TRAITER_INBOX_CLOUD(TRUE, FALSE)
        INTO :v_core;
    IF (COALESCE(v_core:STATUT::VARCHAR, '') <> 'SUCCES') THEN
        RAISE e_core;
    END IF;

    -- FALSE : alimentation MART réelle, sans test d’annulation.
    -- Rejouer même si CORE n’a rien inséré : MART peut être en retard.
    CALL AGRIDOME_CORE.CLOUD_PREP.SP_ALIMENTER_MART_VENTES(FALSE)
        INTO :v_mart;
    IF (COALESCE(v_mart:STATUT::VARCHAR, '') <> 'SUCCES') THEN
        RAISE e_mart;
    END IF;

    RETURN OBJECT_CONSTRUCT('STATUT', 'SUCCES',
        'CAPTURE_53', v_capture, 'CORE_54', v_core, 'MART_55', v_mart);
END;
$$;

-- B. Contrôles en lecture seule, à lancer après le bloc A.
SELECT FLUX, ETAT_TRAITEMENT, COUNT(*) AS NB_LIGNES
FROM AGRIDOME_RAW.CLOUD_BUFFER.STREAM_INBOX
GROUP BY FLUX, ETAT_TRAITEMENT
ORDER BY FLUX, ETAT_TRAITEMENT;

SELECT 'MACHINES' AS FLUX, COUNT(*) AS NB_LIGNES_MART,
       COUNT(DISTINCT VENTE_ID) AS NB_CLES_DISTINCTES
FROM AGRIDOME_MART.VENTES.FACT_VENTES_MACHINES
UNION ALL
SELECT 'PIECES', COUNT(*), COUNT(DISTINCT LIGNE_ID)
FROM AGRIDOME_MART.VENTES.FACT_VENTES_PIECES;

-- C. Plan de validation (pas d’action automatique).
-- 1. Sans nouveau dépôt : si tout est à jour, aucun nouvel ajout.
-- 2. Un fichier inédit sous auto/ : attendre Snowpipe, puis relancer A et B.
--    Comparer les bilans du 53, du 54 et du 55 ; examiner rejets et doublons.
-- 3. Sans autre dépôt : rejouer A et B, attendre zéro nouvelle écriture métier.
-- En cas d’erreur, l’étape suivante n’est pas appelée. Les validations
-- des étapes précédentes restent acquises. Corriger, puis relancer sans reset.
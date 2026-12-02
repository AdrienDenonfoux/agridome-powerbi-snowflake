-- ============================================================
-- 60_cortex_ai_atelier.sql
-- Tester AI_CLASSIFY sur trois commentaires AgriDôme.
-- ============================================================
-- PRÉREQUIS
-- - Compte, région et rôle autorisés pour la fonction Cortex utilisée.
-- - Accès à WH_LOAD ; sinon choisir un warehouse autorisé.
--
-- EXÉCUTER PAR BLOCS : PAS TOUT LE FICHIER EN UNE FOIS.
-- A : vérifier le contexte.
-- B : lancer trois classifications et comparer les résultats.
-- ARRÊT : vérifier les droits ou les résultats avant le 61.
-- Aucun changement des tables ou tâches du pipeline ventes.
-- ============================================================

-- ============================================================
-- BLOC A : contexte.
-- ============================================================
USE WAREHOUSE WH_LOAD;
SELECT CURRENT_ROLE() AS ROLE_ACTIF, CURRENT_REGION() AS REGION, CURRENT_WAREHOUSE() AS WAREHOUSE_ACTIF;

-- ============================================================
-- BLOC B : classification.
-- ============================================================
WITH exemples(id, texte, attendu) AS (
  SELECT * FROM VALUES
  ('OR2021008744', 'Relevage AR ne monte plus en charge. Pompe hydraulique usée, remplacée. Essai OK.', 'HYDRAULIQUE'),
  ('OR2021006746', 'Entretien constructeur 1750 h effectué selon carnet, contrôle courroies et durites. Rien à signaler.', 'ENTRETIEN'),
  ('OR2021008812', 'Surchauffe moteur signalée par le client. Pompe à eau HS (fuite au joint), remplacée + liquide de refroidissement.', 'MOTEUR')
)
SELECT id, texte, attendu,
  AI_CLASSIFY(texte, ['HYDRAULIQUE','ENTRETIEN','MOTEUR','AUTRE'],
     {'task_description':'Classer le motif principal de l’intervention agricole.', 'output_mode':'single'}):labels[0]::VARCHAR AS predit
FROM exemples ORDER BY id;
-- Attendu : trois lignes. Les étiquettes attendues restent hors de l’appel IA.

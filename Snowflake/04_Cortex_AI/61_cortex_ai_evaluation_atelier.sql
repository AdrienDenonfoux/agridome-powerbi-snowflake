-- ============================================================
-- 61_cortex_ai_evaluation_atelier.sql
-- Évaluer les catégories atelier sur un petit échantillon du corrigé.
-- ============================================================
-- PRÉREQUIS
-- - Compte, région et rôle autorisés pour la fonction Cortex utilisée.
-- - Accès à WH_LOAD ; sinon choisir un warehouse autorisé.
-- - Droit CREATE SCHEMA dans AGRIDOME_CORE et création de stage et tables dans le schéma de labo.
-- - Préparer une copie du corrigé appelée atelier_reference.csv : deux colonnes dans cet ordre, OR_ID et catégorie réelle ; séparateur point-virgule, en-tête, UTF-8. Ne pas modifier le fichier source.
--
-- EXÉCUTER PAR BLOCS : PAS TOUT LE FICHIER EN UNE FOIS.
-- A : créer le stage de labo et le format CSV.
-- ARRÊT 1 : téléverser ordres_reparation.csv et atelier_reference.csv à la racine du stage.
-- B : construire un lot fixe, au plus 5 textes par catégorie, 60 au total. Vérifier les catégories.
-- C : appeler Cortex et conserver les prédictions dans une table temporaire.
-- D : mesurer exactitude, couverture et confusions.
-- Aucun changement des tables ou tâches du pipeline ventes.
-- ============================================================

-- ============================================================
-- BLOC A : installer le labo.
-- ============================================================
USE WAREHOUSE WH_LOAD;
SELECT CURRENT_ROLE() AS ROLE_ACTIF, 
    CURRENT_REGION() AS REGION, 
    CURRENT_WAREHOUSE() AS WAREHOUSE_ACTIF;
    
CREATE SCHEMA IF NOT EXISTS AGRIDOME_CORE.CORTEX_LAB;

CREATE FILE FORMAT IF NOT EXISTS AGRIDOME_CORE.CORTEX_LAB.FF_CORTEX_CSV
  TYPE = CSV FIELD_DELIMITER = ';' SKIP_HEADER = 1 FIELD_OPTIONALLY_ENCLOSED_BY = '"';
  
CREATE STAGE IF NOT EXISTS AGRIDOME_CORE.CORTEX_LAB.ST_CORTEX_LAB;

LIST @AGRIDOME_CORE.CORTEX_LAB.ST_CORTEX_LAB;

-- ============================================================
-- ARRÊT 1 : téléverser les deux CSV puis exécuter B dans la même session que C et D.
-- ============================================================
-- Vérifier les noms exacts avec LIST.

-- ============================================================
-- BLOC B : préparer l’échantillon sans appel IA.
-- ============================================================
CREATE OR REPLACE TEMP TABLE AGRIDOME_CORE.CORTEX_LAB.ATELIER_61_LOT AS
WITH atelier AS (
  SELECT TRIM($1::VARCHAR) AS or_id, NULLIF(TRIM($13::VARCHAR),'') AS texte
  FROM @AGRIDOME_CORE.CORTEX_LAB.ST_CORTEX_LAB/ordres_reparation.csv
  (FILE_FORMAT => 'AGRIDOME_CORE.CORTEX_LAB.FF_CORTEX_CSV')
), ref AS (
  SELECT TRIM($1::VARCHAR) AS or_id, NULLIF(TRIM($2::VARCHAR),'') AS attendu
  FROM @AGRIDOME_CORE.CORTEX_LAB.ST_CORTEX_LAB/atelier_reference.csv
  (FILE_FORMAT => 'AGRIDOME_CORE.CORTEX_LAB.FF_CORTEX_CSV')
  QUALIFY COUNT(*) OVER (PARTITION BY TRIM($1::VARCHAR)) = 1
), textes AS (
  SELECT a.or_id, a.texte, r.attendu FROM atelier a JOIN ref r USING (or_id)
  WHERE a.texte IS NOT NULL AND r.attendu IS NOT NULL
  QUALIFY COUNT(DISTINCT r.attendu) OVER (PARTITION BY a.texte) = 1
      AND ROW_NUMBER() OVER (PARTITION BY a.texte ORDER BY a.or_id) = 1
)
SELECT * FROM textes
QUALIFY ROW_NUMBER() OVER (PARTITION BY attendu ORDER BY HASH(or_id), or_id) <= 5
ORDER BY HASH(or_id), or_id LIMIT 60;

SELECT attendu, COUNT(*) AS nb FROM AGRIDOME_CORE.CORTEX_LAB.ATELIER_61_LOT GROUP BY attendu ORDER BY attendu;
-- Ne pas lancer C si le lot est vide ou si une catégorie utile manque.

-- ============================================================
-- BLOC C : classifier (au plus 60 textes).
-- ============================================================
CREATE OR REPLACE TEMP TABLE AGRIDOME_CORE.CORTEX_LAB.ATELIER_61_PRED AS
WITH labels AS (
  SELECT ARRAY_AGG(DISTINCT attendu) WITHIN GROUP (ORDER BY attendu) AS etiquettes
  FROM AGRIDOME_CORE.CORTEX_LAB.ATELIER_61_LOT
)
SELECT t.*, AI_CLASSIFY(t.texte, l.etiquettes,
  {'task_description':'Identifier la catégorie principale de cet ordre de réparation agricole.', 'output_mode':'single'}):labels[0]::VARCHAR AS predit
FROM AGRIDOME_CORE.CORTEX_LAB.ATELIER_61_LOT t CROSS JOIN labels l;

-- ============================================================
-- BLOC D : évaluer sans rappeler Cortex.
-- ============================================================
SELECT COUNT(*) AS nb_test, COUNT(predit) AS nb_predits,
       COUNT_IF(predit = attendu) AS nb_corrects,
       COUNT_IF(predit = attendu) / NULLIF(COUNT(*),0) AS exactitude_sur_lot
FROM AGRIDOME_CORE.CORTEX_LAB.ATELIER_61_PRED;
SELECT attendu, COALESCE(predit,'SANS_PREDICTION') AS prediction, COUNT(*) AS nb
FROM AGRIDOME_CORE.CORTEX_LAB.ATELIER_61_PRED GROUP BY 1,2 ORDER BY 1,2;
-- Lot plafonné et dédupliqué par texte exact : ce score n’est pas une mesure
-- représentative de la fréquence réelle des catégories. Garder d’autres textes
-- à part si les consignes sont retouchées après lecture des erreurs.

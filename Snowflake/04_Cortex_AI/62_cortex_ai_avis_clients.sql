-- ============================================================
-- 62_cortex_ai_avis_clients.sql
-- Traduire un avis puis analyser son sentiment global et par aspect.
-- ============================================================
-- PRÉREQUIS
-- - Compte, région et rôle autorisés pour la fonction Cortex utilisée.
-- - Accès à WH_LOAD ; sinon choisir un warehouse autorisé.
--
-- EXÉCUTER PAR BLOCS : PAS TOUT LE FICHIER EN UNE FOIS.
-- A : vérifier le contexte.
-- B : traduire un exemple anglais.
-- C : scorer trois exemples synthétiques sans données personnelles.
-- Aucun changement des tables ou tâches du pipeline ventes.
-- ============================================================

-- ============================================================
-- BLOC A : contexte.
-- ============================================================
USE WAREHOUSE WH_LOAD;

SELECT CURRENT_ROLE() AS ROLE_ACTIF, 
    CURRENT_REGION() AS REGION, 
    CURRENT_WAREHOUSE() AS WAREHOUSE_ACTIF;

-- ============================================================
-- BLOC B : traduction EN → FR.
-- ============================================================
SELECT AI_TRANSLATE('The workshop repair was good, but the spare part arrived late.', 'en', 'fr') AS avis_fr;

-- ============================================================
-- BLOC C : sentiment par aspect.
-- ============================================================
WITH avis (id, texte) AS (
 SELECT * FROM VALUES
 (1,'Très bon accueil et réparation impeccable.'),
 (2,'Pièce livrée avec deux semaines de retard.'),
 (3,'Réparation efficace mais délai de livraison trop long.')
), analyses AS (
 SELECT id, AI_SENTIMENT(texte, ['atelier','accueil','délai de livraison']) AS resultat FROM avis
)
SELECT id, f.value:name::VARCHAR AS aspect, f.value:sentiment::VARCHAR AS sentiment
FROM analyses, LATERAL FLATTEN(INPUT => resultat:categories) f
ORDER BY id, aspect;
-- overall est le sentiment global ; unknown signifie aspect non mentionné.
-- Une évaluation sur les vrais avis AgriDôme nécessitera les labels du corrigé.

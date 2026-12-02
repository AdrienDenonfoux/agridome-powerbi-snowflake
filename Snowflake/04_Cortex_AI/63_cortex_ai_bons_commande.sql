-- ============================================================
-- 63_cortex_ai_bons_commande.sql
-- Extraire les champs d’un PDF et contrôler les montants.
-- ============================================================
-- PRÉREQUIS
-- - Compte, région et rôle autorisés pour la fonction Cortex utilisée.
-- - Accès à WH_LOAD ; sinon choisir un warehouse autorisé.
-- - Stage ST_CORTEX_LAB du bloc A du script 61 créé.
-- - Téléverser BC_VM202401657.pdf à la racine du stage.
--
-- EXÉCUTER PAR BLOCS : PAS TOUT LE FICHIER EN UNE FOIS.
-- A : vérifier que le PDF est présent.
-- ARRÊT : ne pas appeler Cortex si le PDF est absent.
-- B : extraire un seul PDF.
-- C : contrôler les valeurs sans refaire l’extraction.
-- Aucun changement des tables ou tâches du pipeline ventes.
-- ============================================================

-- ============================================================
-- BLOC A : vérifier le fichier.
-- ============================================================
USE WAREHOUSE WH_LOAD;

SELECT CURRENT_ROLE() AS ROLE_ACTIF, 
    CURRENT_REGION() AS REGION, 
    CURRENT_WAREHOUSE() AS WAREHOUSE_ACTIF;
    
LIST @AGRIDOME_CORE.CORTEX_LAB.ST_CORTEX_LAB PATTERN = '.*BC_VM202401657[.]pdf';

-- ============================================================
-- BLOC B : extraire (un appel IA).
-- ============================================================
CREATE OR REPLACE TEMP TABLE AGRIDOME_CORE.CORTEX_LAB.BC_63_RESULTAT AS
SELECT AI_EXTRACT(
  file => TO_FILE('@AGRIDOME_CORE.CORTEX_LAB.ST_CORTEX_LAB', 'BC_VM202401657.pdf'),
  responseFormat => {
    'numero_serie':'Numéro de série de la machine. Ne rien inventer si absent.',
    'ht':'Total HT. Nombre seul avec point décimal, sans devise ni séparateur de milliers.',
    'tva':'Montant total de TVA, pas le taux. Nombre seul avec point décimal.',
    'ttc':'Total TTC imprimé, sans le recalculer. Nombre seul avec point décimal.'
  }
) AS resultat;

-- ============================================================
-- BLOC C : vérifier le JSON et la cohérence arithmétique.
-- ============================================================
SELECT resultat FROM AGRIDOME_CORE.CORTEX_LAB.BC_63_RESULTAT;
WITH montants AS (
 SELECT resultat:response:numero_serie::VARCHAR AS numero_serie,
        TRY_TO_DECIMAL(resultat:response:ht::VARCHAR,18,2) AS ht,
        TRY_TO_DECIMAL(resultat:response:tva::VARCHAR,18,2) AS tva,
        TRY_TO_DECIMAL(resultat:response:ttc::VARCHAR,18,2) AS ttc
 FROM AGRIDOME_CORE.CORTEX_LAB.BC_63_RESULTAT
)
SELECT *, ttc - ht - tva AS ecart,
 CASE WHEN ht IS NULL OR tva IS NULL OR ttc IS NULL THEN 'A_VERIFIER_EXTRACTION'
      WHEN ABS(ttc - ht - tva) > 0.01 THEN 'TTC_INCOHERENT'
      ELSE 'COHERENT' END AS controle
FROM montants;
-- Un montant manquant ou illisible ne doit pas être remplacé par zéro.
-- Une extraction fidèle peut révéler une erreur dans le document lui-même.

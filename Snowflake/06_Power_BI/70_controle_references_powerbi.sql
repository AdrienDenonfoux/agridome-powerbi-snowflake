-- ======================================================================
-- 70_controle_references_powerbi.sql (version 2)
-- Totaux de référence Snowflake à retrouver dans Power BI (mode Import).
-- ======================================================================
-- OBJECTIF
--   Figer les totaux par année des ventes machines et pièces, les
--   rapprocher des vues de pilotage et diagnostiquer le signe des retours.
-- PRÉREQUIS
--   powerbi_lecteur_complet.sql exécuté ; rôle POWERBI_LECTURE opérationnel.
--   Ventes machines et pièces chargées de 2021-01 à 2023-12.
-- ORDRE D'EXÉCUTION (lecture seule, aucun objet créé)
--   A : totaux machines par année.
--   B : totaux pièces par année et identité net = ventes - |retours|.
--   B2 : diagnostic du signe des retours par type de ligne.
--   C : rapprochement détail / pilotage annuel.   Attendu : tout OK.
--   D : clés manquantes dans les vues de détail.  Attendu : zéro ligne.
--   E : mois sans données par domaine.            Informatif.
-- ARRÊT : ne pas bâtir de mesure Power BI sur un écart non expliqué.
-- Aucune instruction n'a été exécutée par l'assistant sur votre compte.
-- ======================================================================

USE ROLE POWERBI_LECTURE;
USE WAREHOUSE WH_BI;

-- ======================================================================
-- BLOC A : machines par année (vue de détail).
-- ======================================================================
SELECT YEAR(DATE_VENTE) AS ANNEE,
       COUNT(*) AS NB_LIGNES,
       SUM(NB_VENTES_LIVREES) AS NB_MACHINES_LIVREES,
       SUM(MONTANT_VENTES_LIVREES_HT) AS VENTES_MACHINES_LIVREES_HT
FROM AGRIDOME_MART.RESTITUTION.V_VENTES_MACHINES
GROUP BY YEAR(DATE_VENTE)
ORDER BY ANNEE;
-- ATTENDU : 3 années (2021 à 2023) ; total des lignes = 948.
-- Le nombre de lignes dépasse le nombre de machines livrées : certaines
-- lignes ne sont pas des livraisons. Ne pas confondre les deux mesures.

-- ======================================================================
-- BLOC B : pièces par année et identité comptable.
-- ======================================================================
-- Le net doit égaler les ventes moins la valeur ABSOLUE des retours,
-- que ces retours soient stockés en positif ou en négatif.
SELECT YEAR(DATE_TICKET) AS ANNEE,
       COUNT(*) AS NB_LIGNES,
       SUM(MONTANT_VENTES_HT) AS VENTES_AVANT_RETOURS_HT,
       SUM(MONTANT_RETOURS_HT) AS RETOURS_HT_TEL_QUE_STOCKE,
       SUM(ABS(MONTANT_RETOURS_HT)) AS RETOURS_ABS_HT,
       SUM(MONTANT_NET_HT) AS NET_HT,
       SUM(MONTANT_NET_HT)
         - (SUM(MONTANT_VENTES_HT) - SUM(ABS(MONTANT_RETOURS_HT))) AS ECART_IDENTITE
FROM AGRIDOME_MART.RESTITUTION.V_VENTES_PIECES
GROUP BY YEAR(DATE_TICKET)
ORDER BY ANNEE;
-- ATTENDU : ECART_IDENTITE = 0 ; total des lignes = 35769.
-- Premier passage : les retours stockés sont POSITIFS, alors que les
-- commentaires des vues annoncent des retours négatifs. À expliquer au B2.

-- ======================================================================
-- BLOC B2 : diagnostic du signe des retours par type de ligne.
-- ======================================================================
SELECT TYPE_LIGNE,
       COUNT(*) AS NB_LIGNES,
       MIN(QUANTITE) AS QUANTITE_MIN, MAX(QUANTITE) AS QUANTITE_MAX,
       MIN(MONTANT_VENTES_HT) AS VENTES_MIN, MAX(MONTANT_VENTES_HT) AS VENTES_MAX,
       MIN(MONTANT_RETOURS_HT) AS RETOURS_MIN, MAX(MONTANT_RETOURS_HT) AS RETOURS_MAX,
       MIN(MONTANT_NET_HT) AS NET_MIN, MAX(MONTANT_NET_HT) AS NET_MAX
FROM AGRIDOME_MART.RESTITUTION.V_VENTES_PIECES
GROUP BY TYPE_LIGNE
ORDER BY TYPE_LIGNE;
-- Lecture : pour TYPE_LIGNE = RETOUR, relever le signe de MONTANT_NET_HT
-- et de MONTANT_RETOURS_HT. Ne pas fixer la règle sans ce résultat.

-- ======================================================================
-- BLOC C : détail contre pilotage annuel.
-- ======================================================================
WITH M AS (
  SELECT YEAR(DATE_VENTE) AS ANNEE,
         SUM(NB_VENTES_LIVREES) AS NB_MACH,
         SUM(MONTANT_VENTES_LIVREES_HT) AS MONTANT_MACH
  FROM AGRIDOME_MART.RESTITUTION.V_VENTES_MACHINES GROUP BY 1),
P AS (
  SELECT YEAR(DATE_TICKET) AS ANNEE, SUM(MONTANT_NET_HT) AS NET_PIECES
  FROM AGRIDOME_MART.RESTITUTION.V_VENTES_PIECES GROUP BY 1),
A AS (
  SELECT ANNEE,
         SUM(NB_MACHINES_LIVREES) AS NB_MACH,
         SUM(VENTES_MACHINES_LIVREES_HT) AS MONTANT_MACH,
         SUM(VENTES_PIECES_NETTES_HT) AS NET_PIECES
  FROM AGRIDOME_MART.RESTITUTION.V_PILOTAGE_ANNUEL GROUP BY ANNEE)
SELECT A.ANNEE,
       M.NB_MACH AS NB_MACH_DETAIL, A.NB_MACH AS NB_MACH_PILOTAGE,
       M.MONTANT_MACH AS MONTANT_DETAIL, A.MONTANT_MACH AS MONTANT_PILOTAGE,
       P.NET_PIECES AS NET_PIECES_DETAIL, A.NET_PIECES AS NET_PIECES_PILOTAGE,
       IFF(M.NB_MACH IS NOT DISTINCT FROM A.NB_MACH
       AND M.MONTANT_MACH IS NOT DISTINCT FROM A.MONTANT_MACH
       AND P.NET_PIECES IS NOT DISTINCT FROM A.NET_PIECES,
           'OK','ECART_A_EXAMINER') AS STATUT
FROM A
LEFT JOIN M ON M.ANNEE = A.ANNEE
LEFT JOIN P ON P.ANNEE = A.ANNEE
ORDER BY A.ANNEE;
-- ATTENDU : OK pour 2021 à 2023. 2024 et 2025 n'ont que de l'atelier :
-- NULL des deux côtés, donc OK, sans ventes à afficher.

-- ======================================================================
-- BLOC D : dates ou concessions manquantes dans les vues de détail.
-- ======================================================================
SELECT 'VENTES_MACHINES' AS DOMAINE, VENTE_ID AS CLE_METIER
FROM AGRIDOME_MART.RESTITUTION.V_VENTES_MACHINES
WHERE DATE_VENTE IS NULL OR NULLIF(TRIM(CONCESSION_VENTE_ID),'') IS NULL
UNION ALL
SELECT 'VENTES_PIECES', LIGNE_ID
FROM AGRIDOME_MART.RESTITUTION.V_VENTES_PIECES
WHERE DATE_TICKET IS NULL OR NULLIF(TRIM(CONCESSION_VENTE_ID),'') IS NULL
UNION ALL
SELECT 'INTERVENTIONS', OR_ID
FROM AGRIDOME_MART.RESTITUTION.V_INTERVENTIONS
WHERE DATE_OUVERTURE IS NULL
   OR NULLIF(TRIM(CONCESSION_INTERVENTION_ID),'') IS NULL;
-- ATTENDU : zéro ligne.

-- ======================================================================
-- BLOC E : mois sans données, période chargée 2021-01 à 2023-12.
-- ======================================================================
SELECT MOIS, CONCESSION_ID, NOM_CONCESSION,
       DONNEES_MACHINES_PRESENTES, DONNEES_PIECES_PRESENTES,
       DONNEES_ATELIER_PRESENTES
FROM AGRIDOME_MART.RESTITUTION.V_PILOTAGE_MENSUEL
WHERE MOIS BETWEEN '2021-01-01' AND '2023-12-01'
  AND (NOT DONNEES_MACHINES_PRESENTES OR NOT DONNEES_PIECES_PRESENTES)
ORDER BY MOIS, CONCESSION_ID;
-- Informatif : une absence peut être légitime ; elle reste à confirmer.
-- ======================================================================
-- FIN DU FICHIER
-- ======================================================================
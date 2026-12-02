-- ============================================================
-- 30_controles_restitution.sql
-- ============================================================
-- OBJECTIF
--   Contrôler les vues de détail et les synthèses mensuelles.
--
-- PRÉREQUIS
--   Fichiers 27 et 28 exécutés sans anomalie bloquante.
--
-- Aucun changement métier.
-- Aucune écriture dans AUDIT.
-- Tables temporaires uniquement.
--
-- Les noms V1 à V5 sont des emplacements de mesures :
--
-- MACHINES / DETAIL
--   V1 : nombre de ventes livrées
--   V2 : montant des ventes livrées HT
--
-- MACHINES / MENSUEL
--   V1 : nombre de ventes livrées
--   V2 : montant des ventes livrées HT
--   V3 : nombre de lignes de ventes
--
-- PIECES / DETAIL et MENSUEL
--   V1 : quantité signée
--   V2 : montant net HT
--   V3 : montant des ventes HT
--   V4 : montant des retours HT
--   V5 : nombre de lignes
--
-- ATELIER / DETAIL
--   V1 : heures de main-d'œuvre
--   V2 : valorisation totale HT
--
-- ATELIER / MENSUEL
--   V1 : heures de main-d'œuvre
--   V2 : valorisation totale HT
--   V3 : nombre d'OR
--   V4 : nombre d'OR clôturés
--   V5 : nombre d'OR non clôturés
--
-- TELEMETRIE / DETAIL
--   V1 : nombre de messages
--   V2 : nombre de mesures de température
--   V3 : somme des températures
-- ============================================================


-- ============================================================
-- 0. CONTEXTE
-- ============================================================

USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;

USE DATABASE AGRIDOME_MART;
USE SCHEMA RESTITUTION;


-- ============================================================
-- 1. PRÉPARER LES VALEURS ATTENDUES ET OBSERVÉES
-- ============================================================
-- ATTENDU :
--   faits MART, ou agrégations recalculées depuis ces faits.
--
-- OBSERVE :
--   vues de restitution.
--
-- Aucun DISTINCT : ne pas masquer les doublons.
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_DONNEES AS

-- ------------------------------------------------------------
-- MACHINES : DÉTAIL
-- ------------------------------------------------------------

SELECT
    'MACHINES'::VARCHAR AS DOMAINE,
    'DETAIL'::VARCHAR AS NIVEAU,
    'ATTENDU'::VARCHAR AS COTE,

    VENTE_ID::VARCHAR AS CLE_1,
    ''::VARCHAR AS CLE_2,

    NB_VENTES_LIVREES::NUMBER(38, 6) AS V1,
    MONTANT_VENTES_LIVREES_HT::NUMBER(38, 6) AS V2,
    NULL::NUMBER(38, 6) AS V3,
    NULL::NUMBER(38, 6) AS V4,
    NULL::NUMBER(38, 6) AS V5

FROM AGRIDOME_MART.VENTES.FACT_VENTES_MACHINES

UNION ALL

SELECT
    'MACHINES', 'DETAIL', 'OBSERVE',
    VENTE_ID, '',
    NB_VENTES_LIVREES,
    MONTANT_VENTES_LIVREES_HT,
    NULL, NULL, NULL

FROM AGRIDOME_MART.RESTITUTION.V_VENTES_MACHINES


-- ------------------------------------------------------------
-- PIÈCES : DÉTAIL
-- ------------------------------------------------------------

UNION ALL

SELECT
    'PIECES', 'DETAIL', 'ATTENDU',
    LIGNE_ID, '',
    QUANTITE,
    MONTANT_NET_HT,
    MONTANT_VENTES_HT,
    MONTANT_RETOURS_HT,
    NB_LIGNES

FROM AGRIDOME_MART.VENTES.FACT_VENTES_PIECES

UNION ALL

SELECT
    'PIECES', 'DETAIL', 'OBSERVE',
    LIGNE_ID, '',
    QUANTITE,
    MONTANT_NET_HT,
    MONTANT_VENTES_HT,
    MONTANT_RETOURS_HT,
    NB_LIGNES

FROM AGRIDOME_MART.RESTITUTION.V_VENTES_PIECES


-- ------------------------------------------------------------
-- ATELIER : DÉTAIL
-- ------------------------------------------------------------

UNION ALL

SELECT
    'ATELIER', 'DETAIL', 'ATTENDU',
    OR_ID, '',
    TEMPS_MO_H,
    VALORISATION_TOTALE_HT,
    NULL, NULL, NULL

FROM AGRIDOME_MART.ATELIERS.FACT_INTERVENTIONS

UNION ALL

SELECT
    'ATELIER', 'DETAIL', 'OBSERVE',
    OR_ID, '',
    TEMPS_MO_H,
    VALORISATION_TOTALE_HT,
    NULL, NULL, NULL

FROM AGRIDOME_MART.RESTITUTION.V_INTERVENTIONS


-- ------------------------------------------------------------
-- TÉLÉMÉTRIE : DÉTAIL JOURNALIER
-- ------------------------------------------------------------

UNION ALL

SELECT
    'TELEMETRIE', 'DETAIL', 'ATTENDU',
    NUMERO_SERIE,
    TO_CHAR(DATE_JOUR_UTC, 'YYYY-MM-DD'),
    NB_MESSAGES,
    NB_MESURES_TEMPERATURE,
    SOMME_TEMP_LIQUIDE_C,
    NULL, NULL

FROM AGRIDOME_MART.TELEMETRIE.FACT_TELEMETRIE_JOUR

UNION ALL

SELECT
    'TELEMETRIE', 'DETAIL', 'OBSERVE',
    NUMERO_SERIE,
    TO_CHAR(DATE_JOUR_UTC, 'YYYY-MM-DD'),
    NB_MESSAGES,
    NB_MESURES_TEMPERATURE,
    SOMME_TEMP_LIQUIDE_C,
    NULL, NULL

FROM AGRIDOME_MART.RESTITUTION.V_TELEMETRIE_JOUR


-- ------------------------------------------------------------
-- MACHINES : SYNTHÈSE MENSUELLE
-- ------------------------------------------------------------

UNION ALL

SELECT
    'MACHINES', 'MENSUEL', 'ATTENDU',

    TO_CHAR(
        DATE_TRUNC('MONTH', DATE_VENTE)::DATE,
        'YYYY-MM-DD'
    ),

    CONCESSION_ID,

    SUM(NB_VENTES_LIVREES),
    SUM(MONTANT_VENTES_LIVREES_HT),
    COUNT(*),
    NULL, NULL

FROM AGRIDOME_MART.VENTES.FACT_VENTES_MACHINES

GROUP BY
    DATE_TRUNC('MONTH', DATE_VENTE)::DATE,
    CONCESSION_ID

UNION ALL

SELECT
    'MACHINES', 'MENSUEL', 'OBSERVE',
    TO_CHAR(MOIS_VENTE, 'YYYY-MM-DD'),
    CONCESSION_VENTE_ID,
    NB_VENTES_LIVREES,
    MONTANT_VENTES_LIVREES_HT,
    NB_LIGNES_VENTES,
    NULL, NULL

FROM AGRIDOME_MART.RESTITUTION.V_VENTES_MACHINES_MOIS


-- ------------------------------------------------------------
-- PIÈCES : SYNTHÈSE MENSUELLE
-- ------------------------------------------------------------

UNION ALL

SELECT
    'PIECES', 'MENSUEL', 'ATTENDU',

    TO_CHAR(
        DATE_TRUNC('MONTH', DATE_TICKET)::DATE,
        'YYYY-MM-DD'
    ),

    CONCESSION_ID,

    SUM(QUANTITE),
    SUM(MONTANT_NET_HT),
    SUM(MONTANT_VENTES_HT),
    SUM(MONTANT_RETOURS_HT),
    SUM(NB_LIGNES)

FROM AGRIDOME_MART.VENTES.FACT_VENTES_PIECES

GROUP BY
    DATE_TRUNC('MONTH', DATE_TICKET)::DATE,
    CONCESSION_ID

UNION ALL

SELECT
    'PIECES', 'MENSUEL', 'OBSERVE',
    TO_CHAR(MOIS_TICKET, 'YYYY-MM-DD'),
    CONCESSION_VENTE_ID,

    QUANTITE_VENDUE - QUANTITE_RETOUR_ABS,

    MONTANT_NET_HT,
    MONTANT_VENTES_HT,
    MONTANT_RETOURS_HT,
    NB_LIGNES

FROM AGRIDOME_MART.RESTITUTION.V_VENTES_PIECES_MOIS


-- ------------------------------------------------------------
-- ATELIER : SYNTHÈSE MENSUELLE
-- ------------------------------------------------------------

UNION ALL

SELECT
    'ATELIER', 'MENSUEL', 'ATTENDU',

    TO_CHAR(
        DATE_TRUNC('MONTH', DATE_OUVERTURE)::DATE,
        'YYYY-MM-DD'
    ),

    CONCESSION_ID,

    SUM(TEMPS_MO_H),
    SUM(VALORISATION_TOTALE_HT),
    COUNT(*),

    SUM(IFF(DATE_CLOTURE IS NOT NULL, 1, 0)),
    SUM(IFF(DATE_CLOTURE IS NULL, 1, 0))

FROM AGRIDOME_MART.ATELIERS.FACT_INTERVENTIONS

GROUP BY
    DATE_TRUNC('MONTH', DATE_OUVERTURE)::DATE,
    CONCESSION_ID

UNION ALL

SELECT
    'ATELIER', 'MENSUEL', 'OBSERVE',
    TO_CHAR(MOIS_OUVERTURE, 'YYYY-MM-DD'),
    CONCESSION_INTERVENTION_ID,

    TOTAL_HEURES_MO,
    VALORISATION_TOTALE_HT,
    NB_OR,
    NB_OR_CLOTURES,
    NB_OR_NON_CLOTURES

FROM AGRIDOME_MART.RESTITUTION.V_ACTIVITE_ATELIER_MOIS;


-- ============================================================
-- 2. VÉRIFIER LES OBJETS VIDES
-- ============================================================
-- Les sept périmètres doivent être présents des deux côtés.
-- Le jeu complet ne doit pas produire de périmètre vide.
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_VOLUMES AS

WITH PERIMETRES AS (

    SELECT
        COLUMN1::VARCHAR AS DOMAINE,
        COLUMN2::VARCHAR AS NIVEAU

    FROM VALUES
        ('MACHINES', 'DETAIL'),
        ('PIECES', 'DETAIL'),
        ('ATELIER', 'DETAIL'),
        ('TELEMETRIE', 'DETAIL'),
        ('MACHINES', 'MENSUEL'),
        ('PIECES', 'MENSUEL'),
        ('ATELIER', 'MENSUEL')
),

COTES AS (

    SELECT COLUMN1::VARCHAR AS COTE

    FROM VALUES
        ('ATTENDU'),
        ('OBSERVE')
)

SELECT
    p.DOMAINE,
    p.NIVEAU,
    c.COTE,
    COUNT(d.COTE) AS NB_LIGNES

FROM PERIMETRES p

CROSS JOIN COTES c

LEFT JOIN TMP_DONNEES d
    ON d.DOMAINE = p.DOMAINE
   AND d.NIVEAU = p.NIVEAU
   AND d.COTE = c.COTE

GROUP BY
    p.DOMAINE,
    p.NIVEAU,
    c.COTE;


SELECT
    *,
    IFF(NB_LIGNES > 0, 'OK', 'PERIMETRE_VIDE') AS STATUT

FROM TMP_VOLUMES

ORDER BY DOMAINE, NIVEAU, COTE;


-- ============================================================
-- 3. CONTRÔLER LES CLÉS
-- ============================================================
-- Doit retourner zéro ligne.
--
-- Clés de détail :
--   machines : VENTE_ID
--   pièces   : LIGNE_ID
--   atelier  : OR_ID
--   télémétrie : NUMERO_SERIE + DATE_JOUR_UTC
--
-- Clés mensuelles :
--   mois + concession
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_ANOMALIES_CLES AS

SELECT
    DOMAINE,
    NIVEAU,
    COTE,
    CLE_1,
    CLE_2,
    COUNT(*) AS OCCURRENCES

FROM TMP_DONNEES

GROUP BY
    DOMAINE,
    NIVEAU,
    COTE,
    CLE_1,
    CLE_2

HAVING
       NULLIF(TRIM(CLE_1), '') IS NULL

    OR CLE_2 IS NULL

    OR (
        (
            NIVEAU = 'MENSUEL'
            OR DOMAINE = 'TELEMETRIE'
        )
        AND NULLIF(TRIM(CLE_2), '') IS NULL
    )

    OR COUNT(*) > 1;


SELECT *
FROM TMP_ANOMALIES_CLES

ORDER BY
    DOMAINE,
    NIVEAU,
    COTE,
    CLE_1,
    CLE_2;


-- ============================================================
-- POINT D'ARRÊT
-- Si des clés sont absentes ou répétées, corriger puis relancer.
--
-- Sinon, les jointures de comparaison suivantes sont 1 pour 1.
-- ============================================================


-- ============================================================
-- 4. COMPARER LES LIGNES ET LEURS MESURES
-- ============================================================
-- FULL OUTER JOIN détecte :
--   les lignes absentes de la restitution ;
--   les lignes supplémentaires ;
--   les écarts de mesures sur une même clé.
--
-- Les NULL sont comparés explicitement.
-- Aucune tolérance et aucun arrondi supplémentaire.
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_ECARTS AS

WITH ATTENDU AS (

    SELECT *
    FROM TMP_DONNEES
    WHERE COTE = 'ATTENDU'
),

OBSERVE AS (

    SELECT *
    FROM TMP_DONNEES
    WHERE COTE = 'OBSERVE'
)

SELECT
    COALESCE(a.DOMAINE, o.DOMAINE) AS DOMAINE,
    COALESCE(a.NIVEAU, o.NIVEAU) AS NIVEAU,

    COALESCE(a.CLE_1, o.CLE_1) AS CLE_1,
    COALESCE(a.CLE_2, o.CLE_2) AS CLE_2,

    CASE
        WHEN a.COTE IS NULL
            THEN 'LIGNE_SUPPLEMENTAIRE'

        WHEN o.COTE IS NULL
            THEN 'LIGNE_MANQUANTE'

        ELSE 'MESURE_DIFFERENTE'
    END AS TYPE_ECART,

    a.V1 AS V1_ATTENDU,
    o.V1 AS V1_OBSERVE,

    a.V2 AS V2_ATTENDU,
    o.V2 AS V2_OBSERVE,

    a.V3 AS V3_ATTENDU,
    o.V3 AS V3_OBSERVE,

    a.V4 AS V4_ATTENDU,
    o.V4 AS V4_OBSERVE,

    a.V5 AS V5_ATTENDU,
    o.V5 AS V5_OBSERVE

FROM ATTENDU a

FULL OUTER JOIN OBSERVE o
    ON a.DOMAINE = o.DOMAINE
   AND a.NIVEAU = o.NIVEAU
   AND a.CLE_1 IS NOT DISTINCT FROM o.CLE_1
   AND a.CLE_2 IS NOT DISTINCT FROM o.CLE_2

WHERE a.COTE IS NULL
   OR o.COTE IS NULL
   OR a.V1 IS DISTINCT FROM o.V1
   OR a.V2 IS DISTINCT FROM o.V2
   OR a.V3 IS DISTINCT FROM o.V3
   OR a.V4 IS DISTINCT FROM o.V4
   OR a.V5 IS DISTINCT FROM o.V5;


-- Doit retourner zéro ligne.

SELECT *
FROM TMP_ECARTS

ORDER BY
    DOMAINE,
    NIVEAU,
    TYPE_ECART,
    CLE_1,
    CLE_2;


-- ============================================================
-- 5. BILAN GLOBAL
-- ============================================================
-- Les trois compteurs doivent être égaux à zéro.
-- ============================================================

WITH BILAN AS (

    SELECT
        (
            SELECT COUNT(*)
            FROM TMP_VOLUMES
            WHERE NB_LIGNES = 0
        ) AS NB_PERIMETRES_VIDES,

        (
            SELECT COUNT(*)
            FROM TMP_ANOMALIES_CLES
        ) AS NB_GROUPES_CLES_EN_ANOMALIE,

        (
            SELECT COUNT(*)
            FROM TMP_ECARTS
        ) AS NB_ECARTS
)

SELECT
    *,

    IFF(
        NB_PERIMETRES_VIDES = 0
        AND NB_GROUPES_CLES_EN_ANOMALIE = 0
        AND NB_ECARTS = 0,

        'OK_CONTROLES_RESTITUTION',
        'ANOMALIES_A_EXAMINER'
    ) AS STATUT_GLOBAL

FROM BILAN;


-- ============================================================
-- 6. RÉSUMÉ DES ÉCARTS, SI NÉCESSAIRE
-- ============================================================
-- Zéro ligne lorsque les comparaisons sont satisfaisantes.
-- ============================================================

SELECT
    DOMAINE,
    NIVEAU,
    TYPE_ECART,
    COUNT(*) AS NB_ECARTS

FROM TMP_ECARTS

GROUP BY
    DOMAINE,
    NIVEAU,
    TYPE_ECART

ORDER BY
    DOMAINE,
    NIVEAU,
    TYPE_ECART;


-- ============================================================
-- FIN DU FICHIER
-- Aucune transaction métier à valider.
-- ============================================================
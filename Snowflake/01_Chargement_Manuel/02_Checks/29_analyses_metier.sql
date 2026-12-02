-- ============================================================
-- 29_analyses_metier.sql
-- ============================================================
-- OBJECTIF
--   Exploiter les vues du schéma RESTITUTION.
--
-- PRÉREQUIS
--   Fichier 28 exécuté et contrôles satisfaisants.
--
-- PRINCIPES
--   Lecture seule.
--   Aucun cumul de valorisation atelier avec les ventes.
--   Pas de jointure directe entre les tables de faits.
--   Aucune hypothèse sur la complétude d'un mois absent.
-- ============================================================


-- ============================================================
-- 0. CONTEXTE
-- ============================================================

USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;

USE DATABASE AGRIDOME_MART;
USE SCHEMA RESTITUTION;


-- ============================================================
-- 1. SYNTHÈSE MENSUELLE DES VENTES
-- ============================================================
-- Chaque domaine est agrégé avant la jointure.
--
-- Les mois où un domaine n'a aucune ligne restent NULL
-- pour ce domaine : absence de ligne != zéro validé.
--
-- Les valeurs ci-dessous sont les indicateurs commerciaux
-- définis dans MART, pas une preuve de comptabilisation.
-- ============================================================

WITH MACHINES AS (

    SELECT
        MOIS_VENTE AS MOIS,

        SUM(NB_VENTES_LIVREES)
            AS NB_MACHINES_LIVREES,

        SUM(MONTANT_VENTES_LIVREES_HT)
            AS VENTES_MACHINES_LIVREES_HT

    FROM AGRIDOME_MART.RESTITUTION.V_VENTES_MACHINES_MOIS

    GROUP BY MOIS_VENTE
),

PIECES AS (

    SELECT
        MOIS_TICKET AS MOIS,

        SUM(NB_LIGNES)
            AS NB_LIGNES_PIECES,

        SUM(MONTANT_VENTES_HT)
            AS VENTES_PIECES_AVANT_RETOURS_HT,

        SUM(MONTANT_RETOURS_HT)
            AS RETOURS_PIECES_HT,

        SUM(MONTANT_NET_HT)
            AS VENTES_PIECES_NETTES_HT

    FROM AGRIDOME_MART.RESTITUTION.V_VENTES_PIECES_MOIS

    GROUP BY MOIS_TICKET
)

SELECT
    COALESCE(m.MOIS, p.MOIS) AS MOIS,

    m.NB_MACHINES_LIVREES,
    m.VENTES_MACHINES_LIVREES_HT,

    p.NB_LIGNES_PIECES,
    p.VENTES_PIECES_AVANT_RETOURS_HT,
    p.RETOURS_PIECES_HT,
    p.VENTES_PIECES_NETTES_HT,

    CASE
        WHEN m.MOIS IS NULL
            THEN 'SANS_LIGNE_MACHINE'
        WHEN p.MOIS IS NULL
            THEN 'SANS_LIGNE_PIECE'
        ELSE 'DEUX_DOMAINES_PRESENTS'
    END AS PRESENCE_DOMAINES

FROM MACHINES m

FULL OUTER JOIN PIECES p
    ON m.MOIS = p.MOIS

ORDER BY MOIS;


-- ============================================================
-- 2. MACHINES : COMPARAISON AU MÊME MOIS DE N-1
-- ============================================================
-- Jointure explicite sur le mois de l'année précédente.
--
-- Un simple LAG(..., 12) serait trompeur si des mois manquent.
--
-- Si le mois N-1 est absent ou son montant nul,
-- le taux d'évolution reste NULL.
-- ============================================================

WITH MENSUEL AS (

    SELECT
        MOIS_VENTE AS MOIS,

        SUM(NB_VENTES_LIVREES)
            AS NB_MACHINES_LIVREES,

        SUM(MONTANT_VENTES_LIVREES_HT)
            AS MONTANT_LIVRE_HT

    FROM AGRIDOME_MART.RESTITUTION.V_VENTES_MACHINES_MOIS

    GROUP BY MOIS_VENTE
)

SELECT
    a.MOIS,

    a.NB_MACHINES_LIVREES,
    b.NB_MACHINES_LIVREES AS NB_MACHINES_LIVREES_N_1,

    a.MONTANT_LIVRE_HT,
    b.MONTANT_LIVRE_HT AS MONTANT_LIVRE_HT_N_1,

    a.MONTANT_LIVRE_HT - b.MONTANT_LIVRE_HT
        AS ECART_MONTANT_HT,

    ROUND(
        100.0
        * (a.MONTANT_LIVRE_HT - b.MONTANT_LIVRE_HT)
        / NULLIF(b.MONTANT_LIVRE_HT, 0),
        2
    ) AS EVOLUTION_N_1_PCT

FROM MENSUEL a

LEFT JOIN MENSUEL b
    ON b.MOIS = DATEADD('YEAR', -1, a.MOIS)::DATE

ORDER BY a.MOIS;


-- ============================================================
-- 3. PIÈCES : ÉVOLUTION PAR RAPPORT AU MOIS PRÉCÉDENT
-- ============================================================
-- LAG récupère la ligne précédente disponible.
-- On vérifie qu'elle correspond au mois calendaire précédent.
--
-- La variation est laissée NULL si la base est <= 0 :
-- un pourcentage standard serait difficile à interpréter.
-- ============================================================

WITH MENSUEL AS (

    SELECT
        MOIS_TICKET AS MOIS,

        SUM(MONTANT_NET_HT) AS MONTANT_NET_HT

    FROM AGRIDOME_MART.RESTITUTION.V_VENTES_PIECES_MOIS

    GROUP BY MOIS_TICKET
),

AVEC_PRECEDENT AS (

    SELECT
        MOIS,
        MONTANT_NET_HT,

        LAG(MOIS) OVER (
            ORDER BY MOIS
        ) AS MOIS_PRECEDENT_DISPONIBLE,

        LAG(MONTANT_NET_HT) OVER (
            ORDER BY MOIS
        ) AS MONTANT_PRECEDENT_DISPONIBLE_HT

    FROM MENSUEL
)

SELECT
    MOIS,
    MONTANT_NET_HT,

    CASE
        WHEN DATEDIFF(
            'MONTH',
            MOIS_PRECEDENT_DISPONIBLE,
            MOIS
        ) = 1
        THEN MONTANT_PRECEDENT_DISPONIBLE_HT
    END AS MONTANT_MOIS_PRECEDENT_HT,

    CASE
        WHEN DATEDIFF(
            'MONTH',
            MOIS_PRECEDENT_DISPONIBLE,
            MOIS
        ) = 1
        AND MONTANT_PRECEDENT_DISPONIBLE_HT > 0

        THEN ROUND(
            100.0
            * (
                MONTANT_NET_HT
                - MONTANT_PRECEDENT_DISPONIBLE_HT
            )
            / NULLIF(MONTANT_PRECEDENT_DISPONIBLE_HT, 0),
            2
        )
    END AS EVOLUTION_MENSUELLE_PCT,

    CASE
        WHEN MOIS_PRECEDENT_DISPONIBLE IS NULL
            THEN 'PREMIER_MOIS_DISPONIBLE'

        WHEN DATEDIFF(
            'MONTH',
            MOIS_PRECEDENT_DISPONIBLE,
            MOIS
        ) <> 1
            THEN 'MOIS_PRECEDENT_ABSENT'

        WHEN MONTANT_PRECEDENT_DISPONIBLE_HT <= 0
            THEN 'BASE_PRECEDENTE_NON_POSITIVE'

        ELSE 'COMPARAISON_DISPONIBLE'
    END AS QUALITE_COMPARAISON

FROM AVEC_PRECEDENT

ORDER BY MOIS;


-- ============================================================
-- 4. CLASSEMENT ANNUEL DES CONCESSIONS : MACHINES
-- ============================================================
-- Classement selon le montant des ventes livrées.
-- Les ex aequo partagent le même rang.
--
-- La part est calculée dans le total annuel observé.
-- Aucun arrondi avant le calcul de cette part.
-- ============================================================

WITH ANNUEL AS (

    SELECT
        YEAR(MOIS_VENTE) AS ANNEE,
        CONCESSION_VENTE_ID,
        NOM_CONCESSION_VENTE,

        SUM(NB_VENTES_LIVREES)
            AS NB_MACHINES_LIVREES,

        SUM(MONTANT_VENTES_LIVREES_HT)
            AS MONTANT_LIVRE_HT

    FROM AGRIDOME_MART.RESTITUTION.V_VENTES_MACHINES_MOIS

    GROUP BY
        YEAR(MOIS_VENTE),
        CONCESSION_VENTE_ID,
        NOM_CONCESSION_VENTE
)

SELECT
    ANNEE,

    DENSE_RANK() OVER (
        PARTITION BY ANNEE
        ORDER BY MONTANT_LIVRE_HT DESC
    ) AS RANG_CONCESSION,

    CONCESSION_VENTE_ID,
    NOM_CONCESSION_VENTE,

    NB_MACHINES_LIVREES,
    MONTANT_LIVRE_HT,

    ROUND(
        MONTANT_LIVRE_HT
        / NULLIF(NB_MACHINES_LIVREES, 0),
        2
    ) AS PRIX_MOYEN_MACHINE_LIVREE_HT,

    ROUND(
        100.0
        * MONTANT_LIVRE_HT
        / NULLIF(
            SUM(MONTANT_LIVRE_HT) OVER (
                PARTITION BY ANNEE
            ),
            0
        ),
        2
    ) AS PART_MONTANT_ANNUEL_PCT

FROM ANNUEL

ORDER BY
    ANNEE,
    RANG_CONCESSION,
    CONCESSION_VENTE_ID;


-- ============================================================
-- 5. PIÈCES : POIDS MONÉTAIRE DES RETOURS
-- ============================================================
-- Ce ratio compare les retours du mois aux ventes du mois.
--
-- Ce n'est pas le taux de retour d'une cohorte de ventes :
-- les pièces retournées ont pu être vendues un mois antérieur.
--
-- Le ratio peut dépasser 100 %.
-- ============================================================

SELECT
    MOIS_TICKET,
    CONCESSION_VENTE_ID,
    NOM_CONCESSION_VENTE,

    MONTANT_VENTES_HT,
    MONTANT_RETOURS_HT,
    MONTANT_NET_HT,

    ROUND(
        100.0
        * ABS(MONTANT_RETOURS_HT)
        / NULLIF(MONTANT_VENTES_HT, 0),
        2
    ) AS POIDS_RETOURS_SUR_VENTES_PCT,

    NB_LIGNES,
    NB_LIGNES_SANS_CLIENT,

    ROUND(
        100.0
        * NB_LIGNES_SANS_CLIENT
        / NULLIF(NB_LIGNES, 0),
        2
    ) AS PART_LIGNES_SANS_CLIENT_PCT

FROM AGRIDOME_MART.RESTITUTION.V_VENTES_PIECES_MOIS

ORDER BY
    MOIS_TICKET,
    CONCESSION_VENTE_ID;


-- ============================================================
-- 6. ATELIER : COHORTES D'ORDRES PAR MOIS D'OUVERTURE
-- ============================================================
-- Lecture actuelle des OR ouverts au cours de chaque mois.
--
-- Ce n'est PAS :
--   - le stock d'OR ouverts à la fin de ce mois ;
--   - le volume d'OR clôturés pendant ce mois ;
--   - les heures réellement travaillées pendant ce mois ;
--   - du CA facturé.
-- ============================================================

SELECT
    MOIS_OUVERTURE,
    CONCESSION_INTERVENTION_ID,
    NOM_CONCESSION_INTERVENTION,

    NB_OR,
    NB_OR_CLOTURES,
    NB_OR_NON_CLOTURES,

    ROUND(
        100.0
        * NB_OR_CLOTURES
        / NULLIF(NB_OR, 0),
        2
    ) AS PART_OR_ACTUELLEMENT_CLOTURES_PCT,

    TOTAL_HEURES_MO,
    VALORISATION_TOTALE_HT,

    ROUND(
        TOTAL_HEURES_MO
        / NULLIF(NB_OR, 0),
        2
    ) AS HEURES_MO_MOYENNES_PAR_OR,

    ROUND(
        VALORISATION_TOTALE_HT
        / NULLIF(NB_OR, 0),
        2
    ) AS VALORISATION_MOYENNE_PAR_OR_HT

FROM AGRIDOME_MART.RESTITUTION.V_ACTIVITE_ATELIER_MOIS

ORDER BY
    MOIS_OUVERTURE,
    CONCESSION_INTERVENTION_ID;


-- ============================================================
-- 7. TÉLÉMÉTRIE : MOYENNE MENSUELLE PAR MACHINE
-- ============================================================
-- Moyenne pondérée par le nombre de mesures disponibles.
--
-- Les nombres de jours sont des nombres de jours représentés,
-- pas des taux de disponibilité attendue du boîtier.
--
-- Une température moyenne élevée ne suffit pas, à elle seule,
-- à établir l'existence d'une panne.
-- ============================================================

SELECT
    MOIS_UTC,
    NUMERO_SERIE,

    COUNT(*) AS NB_JOURS_AVEC_MESSAGES,

    SUM(
        IFF(NB_MESURES_TEMPERATURE > 0, 1, 0)
    ) AS NB_JOURS_AVEC_TEMPERATURE,

    SUM(NB_MESSAGES) AS NB_MESSAGES,

    SUM(NB_MESURES_TEMPERATURE)
        AS NB_MESURES_TEMPERATURE,

    ROUND(
        SUM(SOMME_TEMP_LIQUIDE_C)
        / NULLIF(SUM(NB_MESURES_TEMPERATURE), 0),
        2
    ) AS TEMP_LIQUIDE_MOYENNE_C

FROM AGRIDOME_MART.RESTITUTION.V_TELEMETRIE_JOUR

GROUP BY
    MOIS_UTC,
    NUMERO_SERIE

ORDER BY
    MOIS_UTC,
    NUMERO_SERIE;


-- ============================================================
-- FIN DU FICHIER
-- Lecture seule : aucun COMMIT / ROLLBACK nécessaire.
-- ============================================================
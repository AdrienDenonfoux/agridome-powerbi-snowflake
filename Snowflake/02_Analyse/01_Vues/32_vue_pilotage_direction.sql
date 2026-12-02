-- ============================================================
-- 32_vue_pilotage_direction.sql
-- ============================================================
-- OBJECTIF
--   Regrouper les indicateurs mensuels par concession.
--
-- GRAIN
--   Une ligne par MOIS + CONCESSION_ID.
--
-- SOURCES
--   V_VENTES_MACHINES_MOIS
--   V_VENTES_PIECES_MOIS
--   V_ACTIVITE_ATELIER_MOIS
--
-- PRINCIPES
--   Aucune jointure entre faits detailles.
--   Aucun total melangeant ventes et valorisation atelier.
--   Les domaines absents restent NULL.
--   Aucun mois totalement absent des trois sources n'est cree.
--   COPY GRANTS sur le remplacement de la vue.
--
-- PREREQUIS
--   Fichier 28 disponible.
--   Controles de restitution du fichier 30 satisfaisants.
--   Role AGRIDOME_DIRECTION cree par le fichier 31.
--
-- Executer hors transaction metier ouverte.
-- Ne pas reconstruire les sources pendant les controles.
-- ============================================================


-- ============================================================
-- 0. CONTEXTE
-- ============================================================

USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;

USE DATABASE AGRIDOME_MART;
USE SCHEMA RESTITUTION;


-- ============================================================
-- 1. VERIFIER LE GRAIN DES TROIS SOURCES
-- ============================================================
-- Doit retourner zero ligne.
-- Toute cle absente ou repetee est bloquante.
-- ============================================================

WITH CLES AS (

    SELECT
        'MACHINES' AS DOMAINE,
        MOIS_VENTE AS MOIS,
        CONCESSION_VENTE_ID AS CONCESSION_ID

    FROM AGRIDOME_MART.RESTITUTION.V_VENTES_MACHINES_MOIS

    UNION ALL

    SELECT
        'PIECES',
        MOIS_TICKET,
        CONCESSION_VENTE_ID

    FROM AGRIDOME_MART.RESTITUTION.V_VENTES_PIECES_MOIS

    UNION ALL

    SELECT
        'ATELIER',
        MOIS_OUVERTURE,
        CONCESSION_INTERVENTION_ID

    FROM AGRIDOME_MART.RESTITUTION.V_ACTIVITE_ATELIER_MOIS
)

SELECT
    DOMAINE,
    MOIS,
    CONCESSION_ID,
    COUNT(*) AS OCCURRENCES

FROM CLES

GROUP BY
    DOMAINE,
    MOIS,
    CONCESSION_ID

HAVING MOIS IS NULL
    OR NULLIF(TRIM(CONCESSION_ID), '') IS NULL
    OR COUNT(*) > 1;


-- ============================================================
-- POINT D'ARRET MANUEL
-- Ne pas poursuivre si la requete precedente retourne des lignes.
-- ============================================================


-- ============================================================
-- 2. CREER LA VUE DE PILOTAGE
-- ============================================================
-- L'union construit toutes les cles presentes dans au moins
-- un domaine.
--
-- UNION est intentionnel ici :
-- on constitue un ensemble de cles, pas un total de mesures.
--
-- Le nom de concession vient de DIM_CONCESSION.
-- ============================================================

CREATE OR REPLACE VIEW
    AGRIDOME_MART.RESTITUTION.V_PILOTAGE_MENSUEL

COPY GRANTS

AS

WITH PERIMETRE AS (

    SELECT
        MOIS_VENTE AS MOIS,
        CONCESSION_VENTE_ID AS CONCESSION_ID

    FROM AGRIDOME_MART.RESTITUTION.V_VENTES_MACHINES_MOIS

    UNION

    SELECT
        MOIS_TICKET,
        CONCESSION_VENTE_ID

    FROM AGRIDOME_MART.RESTITUTION.V_VENTES_PIECES_MOIS

    UNION

    SELECT
        MOIS_OUVERTURE,
        CONCESSION_INTERVENTION_ID

    FROM AGRIDOME_MART.RESTITUTION.V_ACTIVITE_ATELIER_MOIS
)

SELECT
    p.MOIS,
    YEAR(p.MOIS) AS ANNEE,
    MONTH(p.MOIS) AS NUMERO_MOIS,

    p.CONCESSION_ID,
    co.NOM_CONCESSION,

    -- Presence des domaines.
    m.MOIS_VENTE IS NOT NULL AS DONNEES_MACHINES_PRESENTES,
    pi.MOIS_TICKET IS NOT NULL AS DONNEES_PIECES_PRESENTES,
    a.MOIS_OUVERTURE IS NOT NULL AS DONNEES_ATELIER_PRESENTES,

    -- Machines.
    m.NB_LIGNES_VENTES AS NB_LIGNES_VENTES_MACHINES,
    m.NB_VENTES_LIVREES AS NB_MACHINES_LIVREES,

    m.MONTANT_VENTES_LIVREES_HT
        AS VENTES_MACHINES_LIVREES_HT,

    m.PRIX_MOYEN_VENTE_LIVREE_HT
        AS PRIX_MOYEN_MACHINE_LIVREE_HT,

    -- Pieces.
    pi.NB_LIGNES AS NB_LIGNES_PIECES,
    pi.NB_LIGNES_VENTE AS NB_LIGNES_VENTE_PIECES,
    pi.NB_LIGNES_RETOUR AS NB_LIGNES_RETOUR_PIECES,

    pi.QUANTITE_VENDUE AS QUANTITE_PIECES_VENDUE,
    pi.QUANTITE_RETOUR_ABS AS QUANTITE_PIECES_RETOUR_ABS,

    pi.MONTANT_VENTES_HT AS VENTES_PIECES_AVANT_RETOURS_HT,
    pi.MONTANT_RETOURS_HT AS RETOURS_PIECES_HT,
    pi.MONTANT_NET_HT AS VENTES_PIECES_NETTES_HT,

    pi.NB_LIGNES_SANS_CLIENT AS NB_LIGNES_PIECES_SANS_CLIENT,

    -- Atelier : mesures rattachees au mois d'ouverture des OR.
    a.NB_OR AS NB_OR_OUVERTS_DANS_LE_MOIS,

    a.NB_OR_CLOTURES
        AS NB_OR_DU_MOIS_ACTUELLEMENT_CLOTURES,

    a.NB_OR_NON_CLOTURES
        AS NB_OR_DU_MOIS_ACTUELLEMENT_NON_CLOTURES,

    a.TOTAL_HEURES_MO
        AS HEURES_MO_OR_OUVERTS_DANS_LE_MOIS,

    a.VALORISATION_TOTALE_HT
        AS VALORISATION_OR_OUVERTS_DANS_LE_MOIS_HT

FROM PERIMETRE p

LEFT JOIN AGRIDOME_MART.DIMENSIONS.DIM_CONCESSION co
    ON p.CONCESSION_ID = co.CONCESSION_ID

LEFT JOIN AGRIDOME_MART.RESTITUTION.V_VENTES_MACHINES_MOIS m
    ON p.MOIS = m.MOIS_VENTE
   AND p.CONCESSION_ID = m.CONCESSION_VENTE_ID

LEFT JOIN AGRIDOME_MART.RESTITUTION.V_VENTES_PIECES_MOIS pi
    ON p.MOIS = pi.MOIS_TICKET
   AND p.CONCESSION_ID = pi.CONCESSION_VENTE_ID

LEFT JOIN AGRIDOME_MART.RESTITUTION.V_ACTIVITE_ATELIER_MOIS a
    ON p.MOIS = a.MOIS_OUVERTURE
   AND p.CONCESSION_ID = a.CONCESSION_INTERVENTION_ID;


-- ============================================================
-- 3. CONTROLER LE GRAIN DE LA NOUVELLE VUE
-- ============================================================
-- Doit retourner zero ligne.
-- ============================================================

SELECT
    MOIS,
    CONCESSION_ID,
    COUNT(*) AS OCCURRENCES

FROM AGRIDOME_MART.RESTITUTION.V_PILOTAGE_MENSUEL

GROUP BY
    MOIS,
    CONCESSION_ID

HAVING MOIS IS NULL
    OR NULLIF(TRIM(CONCESSION_ID), '') IS NULL
    OR COUNT(*) > 1;


-- ============================================================
-- 4. CONTROLER LA COUVERTURE DES CONCESSIONS
-- ============================================================
-- Doit retourner zero ligne.
-- ============================================================

SELECT
    v.MOIS,
    v.CONCESSION_ID

FROM AGRIDOME_MART.RESTITUTION.V_PILOTAGE_MENSUEL v

WHERE NOT EXISTS (

    SELECT 1

    FROM AGRIDOME_MART.DIMENSIONS.DIM_CONCESSION co

    WHERE co.CONCESSION_ID = v.CONCESSION_ID
);


-- ============================================================
-- 5. CONTROLER LES PRINCIPAUX TOTAUX
-- ============================================================
-- Les valeurs ne sont pas arrondies pendant le controle.
-- NULL est compare explicitement.
--
-- Ce controle complete celui du grain :
-- il ne remplace pas une comparaison exhaustive des attributs.
-- ============================================================

WITH TOTAUX AS (

    SELECT
        'NB_MACHINES_LIVREES' AS INDICATEUR,

        (
            SELECT SUM(NB_VENTES_LIVREES)
            FROM AGRIDOME_MART.RESTITUTION.V_VENTES_MACHINES_MOIS
        ) AS SOURCE,

        (
            SELECT SUM(NB_MACHINES_LIVREES)
            FROM AGRIDOME_MART.RESTITUTION.V_PILOTAGE_MENSUEL
        ) AS PILOTAGE

    UNION ALL

    SELECT
        'VENTES_MACHINES_LIVREES_HT',

        (
            SELECT SUM(MONTANT_VENTES_LIVREES_HT)
            FROM AGRIDOME_MART.RESTITUTION.V_VENTES_MACHINES_MOIS
        ),

        (
            SELECT SUM(VENTES_MACHINES_LIVREES_HT)
            FROM AGRIDOME_MART.RESTITUTION.V_PILOTAGE_MENSUEL
        )

    UNION ALL

    SELECT
        'NB_LIGNES_PIECES',

        (
            SELECT SUM(NB_LIGNES)
            FROM AGRIDOME_MART.RESTITUTION.V_VENTES_PIECES_MOIS
        ),

        (
            SELECT SUM(NB_LIGNES_PIECES)
            FROM AGRIDOME_MART.RESTITUTION.V_PILOTAGE_MENSUEL
        )

    UNION ALL

    SELECT
        'VENTES_PIECES_NETTES_HT',

        (
            SELECT SUM(MONTANT_NET_HT)
            FROM AGRIDOME_MART.RESTITUTION.V_VENTES_PIECES_MOIS
        ),

        (
            SELECT SUM(VENTES_PIECES_NETTES_HT)
            FROM AGRIDOME_MART.RESTITUTION.V_PILOTAGE_MENSUEL
        )

    UNION ALL

    SELECT
        'NB_OR',

        (
            SELECT SUM(NB_OR)
            FROM AGRIDOME_MART.RESTITUTION.V_ACTIVITE_ATELIER_MOIS
        ),

        (
            SELECT SUM(NB_OR_OUVERTS_DANS_LE_MOIS)
            FROM AGRIDOME_MART.RESTITUTION.V_PILOTAGE_MENSUEL
        )

    UNION ALL

    SELECT
        'VALORISATION_ATELIER_HT',

        (
            SELECT SUM(VALORISATION_TOTALE_HT)
            FROM AGRIDOME_MART.RESTITUTION.V_ACTIVITE_ATELIER_MOIS
        ),

        (
            SELECT SUM(VALORISATION_OR_OUVERTS_DANS_LE_MOIS_HT)
            FROM AGRIDOME_MART.RESTITUTION.V_PILOTAGE_MENSUEL
        )
)

SELECT
    INDICATEUR,
    SOURCE,
    PILOTAGE,
    PILOTAGE - SOURCE AS ECART,

    CASE
        WHEN SOURCE IS NULL OR PILOTAGE IS NULL
            THEN 'ABSENCE_DE_TOTAL_A_EXAMINER'

        WHEN SOURCE IS DISTINCT FROM PILOTAGE
            THEN 'ECART_A_EXAMINER'

        ELSE 'OK'
    END AS STATUT

FROM TOTAUX

ORDER BY INDICATEUR;


-- ============================================================
-- POINT D'ARRET MANUEL
-- Accorder l'acces seulement si les controles sont satisfaisants.
-- ============================================================


-- ============================================================
-- 6. AUTORISER LA DIRECTION
-- ============================================================
-- Nouvelle vue : attribution explicite necessaire.
-- Pas de modification des acces vendeur ou atelier.
-- ============================================================

USE ROLE SECURITYADMIN;

GRANT SELECT
    ON VIEW AGRIDOME_MART.RESTITUTION.V_PILOTAGE_MENSUEL
    TO ROLE AGRIDOME_DIRECTION;


-- ============================================================
-- 7. PREMIERE CONSULTATION
-- ============================================================

USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;

SELECT
    MOIS,
    NOM_CONCESSION,

    NB_MACHINES_LIVREES,
    VENTES_MACHINES_LIVREES_HT,

    VENTES_PIECES_AVANT_RETOURS_HT,
    RETOURS_PIECES_HT,
    VENTES_PIECES_NETTES_HT,

    NB_OR_OUVERTS_DANS_LE_MOIS,
    VALORISATION_OR_OUVERTS_DANS_LE_MOIS_HT

FROM AGRIDOME_MART.RESTITUTION.V_PILOTAGE_MENSUEL

ORDER BY
    MOIS,
    NOM_CONCESSION;


-- ============================================================
-- 8. EXAMINER LES DOMAINES ABSENTS
-- ============================================================
-- Requete informative : des lignes ne signifient pas
-- automatiquement qu'un chargement est incomplet.
-- Une absence d'activite peut etre legitime.
-- ============================================================

SELECT
    MOIS,
    CONCESSION_ID,
    NOM_CONCESSION,

    DONNEES_MACHINES_PRESENTES,
    DONNEES_PIECES_PRESENTES,
    DONNEES_ATELIER_PRESENTES

FROM AGRIDOME_MART.RESTITUTION.V_PILOTAGE_MENSUEL

WHERE NOT DONNEES_MACHINES_PRESENTES
   OR NOT DONNEES_PIECES_PRESENTES
   OR NOT DONNEES_ATELIER_PRESENTES

ORDER BY
    MOIS,
    CONCESSION_ID;


-- ============================================================
-- FIN DU FICHIER
-- ============================================================
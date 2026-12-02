-- ============================================================
-- 33_vue_pilotage_annuel.sql
-- ============================================================
-- OBJECTIF
--   Exposer une synthese annuelle par concession.
--
-- SOURCE
--   AGRIDOME_MART.RESTITUTION.V_PILOTAGE_MENSUEL
--
-- GRAIN
--   ANNEE + CONCESSION_ID.
--
-- PRINCIPES
--   Ratios recalcules sur les totaux.
--   Aucune moyenne des moyennes mensuelles.
--   Aucun total melangeant ventes et valorisation atelier.
--   Mois absents non remplaces par zero.
--   Mois representes visibles pour chaque domaine.
--
-- ATTENTION
--   12 mois representes ne prouvent pas que les fichiers
--   de ces mois ont ete integralement charges.
--
-- PREREQUIS
--   Fichier 33 execute avec controles satisfaisants.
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
-- 1. VERIFIER LE GRAIN ET LES DATES DE LA SOURCE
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
    OR MOIS <> DATE_TRUNC('MONTH', MOIS)::DATE
    OR NULLIF(TRIM(CONCESSION_ID), '') IS NULL
    OR COUNT(*) > 1;


-- ============================================================
-- POINT D'ARRET
-- Corriger les anomalies avant de poursuivre.
-- ============================================================


-- ============================================================
-- 2. CREER LA VUE ANNUELLE
-- ============================================================

CREATE OR REPLACE VIEW
    AGRIDOME_MART.RESTITUTION.V_PILOTAGE_ANNUEL

COPY GRANTS

AS

WITH ANNUEL AS (

    SELECT
        YEAR(MOIS) AS ANNEE,
        CONCESSION_ID,
        NOM_CONCESSION,

        -- Perimetre general observe.
        COUNT(*) AS NB_MOIS_REPRESENTES,
        MIN(MOIS) AS PREMIER_MOIS_REPRESENTE,
        MAX(MOIS) AS DERNIER_MOIS_REPRESENTE,

        -- Presence des domaines.
        SUM(
            IFF(DONNEES_MACHINES_PRESENTES, 1, 0)
        ) AS NB_MOIS_MACHINES,

        SUM(
            IFF(DONNEES_PIECES_PRESENTES, 1, 0)
        ) AS NB_MOIS_PIECES,

        SUM(
            IFF(DONNEES_ATELIER_PRESENTES, 1, 0)
        ) AS NB_MOIS_ATELIER,

        -- Listes ordonnees des mois presents.
        LISTAGG(
            IFF(
                DONNEES_MACHINES_PRESENTES,
                TO_CHAR(MOIS, 'MM'),
                NULL
            ),
            ','
        ) WITHIN GROUP (
            ORDER BY MOIS
        ) AS MOIS_MACHINES_REPRESENTES,

        LISTAGG(
            IFF(
                DONNEES_PIECES_PRESENTES,
                TO_CHAR(MOIS, 'MM'),
                NULL
            ),
            ','
        ) WITHIN GROUP (
            ORDER BY MOIS
        ) AS MOIS_PIECES_REPRESENTES,

        LISTAGG(
            IFF(
                DONNEES_ATELIER_PRESENTES,
                TO_CHAR(MOIS, 'MM'),
                NULL
            ),
            ','
        ) WITHIN GROUP (
            ORDER BY MOIS
        ) AS MOIS_ATELIER_REPRESENTES,

        -- Machines.
        SUM(NB_MACHINES_LIVREES)
            AS NB_MACHINES_LIVREES,

        SUM(VENTES_MACHINES_LIVREES_HT)
            AS VENTES_MACHINES_LIVREES_HT,

        -- Pieces.
        SUM(NB_LIGNES_PIECES)
            AS NB_LIGNES_PIECES,

        SUM(VENTES_PIECES_AVANT_RETOURS_HT)
            AS VENTES_PIECES_AVANT_RETOURS_HT,

        SUM(RETOURS_PIECES_HT)
            AS RETOURS_PIECES_HT,

        SUM(VENTES_PIECES_NETTES_HT)
            AS VENTES_PIECES_NETTES_HT,

        SUM(NB_LIGNES_PIECES_SANS_CLIENT)
            AS NB_LIGNES_PIECES_SANS_CLIENT,

        -- Atelier : cohortes d'OR par annee d'ouverture.
        SUM(NB_OR_OUVERTS_DANS_LE_MOIS)
            AS NB_OR_OUVERTS_DANS_ANNEE,

        SUM(NB_OR_DU_MOIS_ACTUELLEMENT_CLOTURES)
            AS NB_OR_ANNEE_ACTUELLEMENT_CLOTURES,

        SUM(NB_OR_DU_MOIS_ACTUELLEMENT_NON_CLOTURES)
            AS NB_OR_ANNEE_ACTUELLEMENT_NON_CLOTURES,

        SUM(HEURES_MO_OR_OUVERTS_DANS_LE_MOIS)
            AS HEURES_MO_OR_OUVERTS_DANS_ANNEE,

        SUM(VALORISATION_OR_OUVERTS_DANS_LE_MOIS_HT)
            AS VALORISATION_OR_OUVERTS_DANS_ANNEE_HT

    FROM AGRIDOME_MART.RESTITUTION.V_PILOTAGE_MENSUEL

    GROUP BY
        YEAR(MOIS),
        CONCESSION_ID,
        NOM_CONCESSION
)

SELECT
    ANNEE,
    CONCESSION_ID,
    NOM_CONCESSION,

    NB_MOIS_REPRESENTES,
    PREMIER_MOIS_REPRESENTE,
    DERNIER_MOIS_REPRESENTE,

    NB_MOIS_MACHINES,
    NB_MOIS_PIECES,
    NB_MOIS_ATELIER,

    MOIS_MACHINES_REPRESENTES,
    MOIS_PIECES_REPRESENTES,
    MOIS_ATELIER_REPRESENTES,

    NB_MOIS_MACHINES = 12
        AS DOUZE_MOIS_MACHINES_REPRESENTES,

    NB_MOIS_PIECES = 12
        AS DOUZE_MOIS_PIECES_REPRESENTES,

    NB_MOIS_ATELIER = 12
        AS DOUZE_MOIS_ATELIER_REPRESENTES,

    -- Machines.
    NB_MACHINES_LIVREES,
    VENTES_MACHINES_LIVREES_HT,

    VENTES_MACHINES_LIVREES_HT
        / NULLIF(NB_MACHINES_LIVREES, 0)
        AS PRIX_MOYEN_MACHINE_LIVREE_HT,

    -- Pieces.
    NB_LIGNES_PIECES,
    VENTES_PIECES_AVANT_RETOURS_HT,
    RETOURS_PIECES_HT,
    VENTES_PIECES_NETTES_HT,
    NB_LIGNES_PIECES_SANS_CLIENT,

    100.0 * ABS(RETOURS_PIECES_HT)
        / NULLIF(VENTES_PIECES_AVANT_RETOURS_HT, 0)
        AS POIDS_RETOURS_SUR_VENTES_PIECES_PCT,

    100.0 * NB_LIGNES_PIECES_SANS_CLIENT
        / NULLIF(NB_LIGNES_PIECES, 0)
        AS PART_LIGNES_PIECES_SANS_CLIENT_PCT,

    -- Atelier.
    NB_OR_OUVERTS_DANS_ANNEE,
    NB_OR_ANNEE_ACTUELLEMENT_CLOTURES,
    NB_OR_ANNEE_ACTUELLEMENT_NON_CLOTURES,

    HEURES_MO_OR_OUVERTS_DANS_ANNEE,
    VALORISATION_OR_OUVERTS_DANS_ANNEE_HT,

    HEURES_MO_OR_OUVERTS_DANS_ANNEE
        / NULLIF(NB_OR_OUVERTS_DANS_ANNEE, 0)
        AS HEURES_MO_MOYENNES_PAR_OR,

    VALORISATION_OR_OUVERTS_DANS_ANNEE_HT
        / NULLIF(NB_OR_OUVERTS_DANS_ANNEE, 0)
        AS VALORISATION_MOYENNE_PAR_OR_HT

FROM ANNUEL;


-- ============================================================
-- 3. CONTROLER LE GRAIN ANNUEL
-- ============================================================
-- Doit retourner zero ligne.
-- ============================================================

SELECT
    ANNEE,
    CONCESSION_ID,
    COUNT(*) AS OCCURRENCES

FROM AGRIDOME_MART.RESTITUTION.V_PILOTAGE_ANNUEL

GROUP BY
    ANNEE,
    CONCESSION_ID

HAVING ANNEE IS NULL
    OR NULLIF(TRIM(CONCESSION_ID), '') IS NULL
    OR COUNT(*) > 1;


-- ============================================================
-- 4. CONTROLER LES NOMBRES DE MOIS
-- ============================================================
-- Doit retourner zero ligne.
-- ============================================================

SELECT
    ANNEE,
    CONCESSION_ID,
    NB_MOIS_REPRESENTES,
    NB_MOIS_MACHINES,
    NB_MOIS_PIECES,
    NB_MOIS_ATELIER

FROM AGRIDOME_MART.RESTITUTION.V_PILOTAGE_ANNUEL

WHERE NB_MOIS_REPRESENTES NOT BETWEEN 1 AND 12

   OR NB_MOIS_MACHINES NOT BETWEEN 0 AND NB_MOIS_REPRESENTES

   OR NB_MOIS_PIECES NOT BETWEEN 0 AND NB_MOIS_REPRESENTES

   OR NB_MOIS_ATELIER NOT BETWEEN 0 AND NB_MOIS_REPRESENTES;


-- ============================================================
-- 5. CONTROLER LES IDENTITES METIER
-- ============================================================
-- Doit retourner zero ligne.
--
-- Si un domaine est represente, ses mesures obligatoires
-- ne doivent pas etre NULL.
-- ============================================================

SELECT
    ANNEE,
    CONCESSION_ID,
    'IDENTITE_PIECES' AS CONTROLE

FROM AGRIDOME_MART.RESTITUTION.V_PILOTAGE_ANNUEL

WHERE NB_MOIS_PIECES > 0

  AND (
         VENTES_PIECES_NETTES_HT IS NULL
      OR VENTES_PIECES_AVANT_RETOURS_HT IS NULL
      OR RETOURS_PIECES_HT IS NULL

      OR VENTES_PIECES_NETTES_HT IS DISTINCT FROM
         VENTES_PIECES_AVANT_RETOURS_HT + RETOURS_PIECES_HT
  )

UNION ALL

SELECT
    ANNEE,
    CONCESSION_ID,
    'IDENTITE_NOMBRE_OR'

FROM AGRIDOME_MART.RESTITUTION.V_PILOTAGE_ANNUEL

WHERE NB_MOIS_ATELIER > 0

  AND (
         NB_OR_OUVERTS_DANS_ANNEE IS NULL
      OR NB_OR_ANNEE_ACTUELLEMENT_CLOTURES IS NULL
      OR NB_OR_ANNEE_ACTUELLEMENT_NON_CLOTURES IS NULL

      OR NB_OR_OUVERTS_DANS_ANNEE IS DISTINCT FROM
         NB_OR_ANNEE_ACTUELLEMENT_CLOTURES
         + NB_OR_ANNEE_ACTUELLEMENT_NON_CLOTURES
  );


-- ============================================================
-- 6. CONTROLER LA CONSERVATION DES PRINCIPAUX TOTAUX
-- ============================================================
-- Tous les statuts doivent etre OK.
-- ============================================================

WITH TOTAUX AS (

    SELECT
        'VENTES_MACHINES_LIVREES_HT' AS INDICATEUR,

        (
            SELECT SUM(VENTES_MACHINES_LIVREES_HT)
            FROM AGRIDOME_MART.RESTITUTION.V_PILOTAGE_MENSUEL
        ) AS TOTAL_MENSUEL,

        (
            SELECT SUM(VENTES_MACHINES_LIVREES_HT)
            FROM AGRIDOME_MART.RESTITUTION.V_PILOTAGE_ANNUEL
        ) AS TOTAL_ANNUEL

    UNION ALL

    SELECT
        'VENTES_PIECES_NETTES_HT',

        (
            SELECT SUM(VENTES_PIECES_NETTES_HT)
            FROM AGRIDOME_MART.RESTITUTION.V_PILOTAGE_MENSUEL
        ),

        (
            SELECT SUM(VENTES_PIECES_NETTES_HT)
            FROM AGRIDOME_MART.RESTITUTION.V_PILOTAGE_ANNUEL
        )

    UNION ALL

    SELECT
        'VALORISATION_ATELIER_HT',

        (
            SELECT SUM(VALORISATION_OR_OUVERTS_DANS_LE_MOIS_HT)
            FROM AGRIDOME_MART.RESTITUTION.V_PILOTAGE_MENSUEL
        ),

        (
            SELECT SUM(VALORISATION_OR_OUVERTS_DANS_ANNEE_HT)
            FROM AGRIDOME_MART.RESTITUTION.V_PILOTAGE_ANNUEL
        )
)

SELECT
    INDICATEUR,
    TOTAL_MENSUEL,
    TOTAL_ANNUEL,
    TOTAL_ANNUEL - TOTAL_MENSUEL AS ECART,

    CASE
        WHEN TOTAL_MENSUEL IS NULL OR TOTAL_ANNUEL IS NULL
            THEN 'ABSENCE_DE_TOTAL_A_EXAMINER'

        WHEN TOTAL_MENSUEL IS DISTINCT FROM TOTAL_ANNUEL
            THEN 'ECART_A_EXAMINER'

        ELSE 'OK'
    END AS STATUT

FROM TOTAUX

ORDER BY INDICATEUR;


-- ============================================================
-- POINT D'ARRET
-- Accorder l'acces apres verification des controles.
-- ============================================================


-- ============================================================
-- 7. AUTORISER LA DIRECTION
-- ============================================================

USE ROLE SECURITYADMIN;

GRANT SELECT
    ON VIEW AGRIDOME_MART.RESTITUTION.V_PILOTAGE_ANNUEL
    TO ROLE AGRIDOME_DIRECTION;


-- ============================================================
-- 8. CONSULTATION ANNUELLE
-- ============================================================

USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;

SELECT
    ANNEE,
    NOM_CONCESSION,

    NB_MOIS_MACHINES,
    NB_MACHINES_LIVREES,
    VENTES_MACHINES_LIVREES_HT,

    ROUND(PRIX_MOYEN_MACHINE_LIVREE_HT, 2)
        AS PRIX_MOYEN_MACHINE_LIVREE_HT,

    NB_MOIS_PIECES,
    VENTES_PIECES_NETTES_HT,

    NB_MOIS_ATELIER,
    NB_OR_OUVERTS_DANS_ANNEE,
    VALORISATION_OR_OUVERTS_DANS_ANNEE_HT

FROM AGRIDOME_MART.RESTITUTION.V_PILOTAGE_ANNUEL

ORDER BY
    ANNEE,
    CONCESSION_ID;


-- ============================================================
-- 9. EXAMINER LA COUVERTURE EN MOIS
-- ============================================================
-- Requete informative.
-- Moins de 12 mois n'est pas automatiquement une anomalie :
-- debut d'activite, absence d'activite, periode partielle, etc.
-- ============================================================

SELECT
    ANNEE,
    NOM_CONCESSION,

    NB_MOIS_MACHINES,
    MOIS_MACHINES_REPRESENTES,

    NB_MOIS_PIECES,
    MOIS_PIECES_REPRESENTES,

    NB_MOIS_ATELIER,
    MOIS_ATELIER_REPRESENTES

FROM AGRIDOME_MART.RESTITUTION.V_PILOTAGE_ANNUEL

WHERE NB_MOIS_MACHINES < 12
   OR NB_MOIS_PIECES < 12
   OR NB_MOIS_ATELIER < 12

ORDER BY
    ANNEE,
    CONCESSION_ID;


-- ============================================================
-- FIN DU FICHIER
-- ============================================================
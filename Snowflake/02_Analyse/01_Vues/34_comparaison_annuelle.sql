-- ============================================================
-- 34_comparaison_annuelle.sql
-- ============================================================
-- OBJECTIF
--   Comparer les indicateurs annuels avec N-1.
--
-- SOURCE
--   AGRIDOME_MART.RESTITUTION.V_PILOTAGE_ANNUEL
--
-- GRAIN
--   ANNEE + CONCESSION_ID + INDICATEUR.
--
-- REGLES
--   Comparaison uniquement si les memes mois sont representes.
--   Au moins un mois represente dans chaque annee.
--   Aucune comparaison avec une annee autre que N-1.
--   Aucune reduction automatique a une intersection de mois.
--   Pourcentage calcule uniquement si la base N-1 est positive.
--   Aucun arrondi dans les mesures de la vue.
--
-- LIMITES
--   Memes mois representes != completude des fichiers certifiee.
--   La valorisation atelier n'est pas du CA facture.
--
-- PREREQUIS
--   Fichier 34 execute avec controles satisfaisants.
--
-- Executer hors transaction metier ouverte.
-- ============================================================


-- ============================================================
-- 0. CONTEXTE
-- ============================================================

USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;

USE DATABASE AGRIDOME_MART;
USE SCHEMA RESTITUTION;


-- ============================================================
-- 1. VERIFIER LE GRAIN ANNUEL SOURCE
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
-- POINT D'ARRET
-- Ne pas poursuivre si des anomalies sont presentes.
-- ============================================================


-- ============================================================
-- 2. CREER LA VUE DE COMPARAISON
-- ============================================================

CREATE OR REPLACE VIEW
    AGRIDOME_MART.RESTITUTION.V_COMPARAISON_ANNUELLE

COPY GRANTS

AS

WITH INDICATEURS AS (

    -- Machines : quantites livrees.

    SELECT
        ANNEE,
        CONCESSION_ID,
        NOM_CONCESSION,

        'MACHINES' AS DOMAINE,
        'NB_MACHINES_LIVREES' AS INDICATEUR,
        'NOMBRE' AS UNITE,

        NB_MOIS_MACHINES AS NB_MOIS,
        MOIS_MACHINES_REPRESENTES AS MOIS_REPRESENTES,

        NB_MACHINES_LIVREES AS VALEUR

    FROM AGRIDOME_MART.RESTITUTION.V_PILOTAGE_ANNUEL

    UNION ALL

    -- Machines : montants livres.

    SELECT
        ANNEE,
        CONCESSION_ID,
        NOM_CONCESSION,

        'MACHINES',
        'VENTES_MACHINES_LIVREES_HT',
        'EUR_HT',

        NB_MOIS_MACHINES,
        MOIS_MACHINES_REPRESENTES,

        VENTES_MACHINES_LIVREES_HT

    FROM AGRIDOME_MART.RESTITUTION.V_PILOTAGE_ANNUEL

    UNION ALL

    -- Pieces : montant net, retours inclus.

    SELECT
        ANNEE,
        CONCESSION_ID,
        NOM_CONCESSION,

        'PIECES',
        'VENTES_PIECES_NETTES_HT',
        'EUR_HT',

        NB_MOIS_PIECES,
        MOIS_PIECES_REPRESENTES,

        VENTES_PIECES_NETTES_HT

    FROM AGRIDOME_MART.RESTITUTION.V_PILOTAGE_ANNUEL

    UNION ALL

    -- Atelier : cohortes d'OR par annee d'ouverture.

    SELECT
        ANNEE,
        CONCESSION_ID,
        NOM_CONCESSION,

        'ATELIER',
        'VALORISATION_OR_OUVERTS_DANS_ANNEE_HT',
        'EUR_HT',

        NB_MOIS_ATELIER,
        MOIS_ATELIER_REPRESENTES,

        VALORISATION_OR_OUVERTS_DANS_ANNEE_HT

    FROM AGRIDOME_MART.RESTITUTION.V_PILOTAGE_ANNUEL
),

RAPPROCHEMENT AS (

    SELECT
        a.ANNEE,
        a.ANNEE - 1 AS ANNEE_PRECEDENTE_ATTENDUE,

        a.CONCESSION_ID,
        a.NOM_CONCESSION,

        a.DOMAINE,
        a.INDICATEUR,
        a.UNITE,

        a.NB_MOIS AS NB_MOIS_N,
        b.NB_MOIS AS NB_MOIS_N_1,

        a.MOIS_REPRESENTES AS MOIS_REPRESENTES_N,
        b.MOIS_REPRESENTES AS MOIS_REPRESENTES_N_1,

        a.VALEUR AS VALEUR_N,
        b.VALEUR AS VALEUR_N_1,

        CASE
            WHEN b.ANNEE IS NULL
                THEN 'ANNEE_PRECEDENTE_ABSENTE'

            WHEN a.NB_MOIS IS NULL
              OR b.NB_MOIS IS NULL
              OR a.MOIS_REPRESENTES IS NULL
              OR b.MOIS_REPRESENTES IS NULL
                THEN 'METADONNEES_PERIODE_ABSENTES'

            WHEN a.NB_MOIS = 0
                THEN 'DOMAINE_ABSENT_EN_N'

            WHEN b.NB_MOIS = 0
                THEN 'DOMAINE_ABSENT_EN_N_1'

            WHEN a.NB_MOIS <> b.NB_MOIS
              OR a.MOIS_REPRESENTES <> b.MOIS_REPRESENTES
                THEN 'MOIS_REPRESENTES_DIFFERENTS'

            WHEN a.VALEUR IS NULL
              OR b.VALEUR IS NULL
                THEN 'MESURE_ABSENTE'

            WHEN a.NB_MOIS = 12
                THEN 'MEMES_12_MOIS_REPRESENTES'

            ELSE 'MEMES_MOIS_PERIODE_PARTIELLE'
        END AS STATUT_COMPARAISON

    FROM INDICATEURS a

    LEFT JOIN INDICATEURS b
        ON b.ANNEE = a.ANNEE - 1
       AND b.CONCESSION_ID = a.CONCESSION_ID
       AND b.DOMAINE = a.DOMAINE
       AND b.INDICATEUR = a.INDICATEUR
),

ELIGIBILITE AS (

    SELECT
        *,

        STATUT_COMPARAISON IN (
            'MEMES_12_MOIS_REPRESENTES',
            'MEMES_MOIS_PERIODE_PARTIELLE'
        ) AS COMPARAISON_DISPONIBLE

    FROM RAPPROCHEMENT
)

SELECT
    ANNEE,
    ANNEE_PRECEDENTE_ATTENDUE,

    CONCESSION_ID,
    NOM_CONCESSION,

    DOMAINE,
    INDICATEUR,
    UNITE,

    NB_MOIS_N,
    NB_MOIS_N_1,

    MOIS_REPRESENTES_N,
    MOIS_REPRESENTES_N_1,

    VALEUR_N,
    VALEUR_N_1,

    COMPARAISON_DISPONIBLE,
    STATUT_COMPARAISON,

    CASE
        WHEN COMPARAISON_DISPONIBLE
        THEN VALEUR_N - VALEUR_N_1
    END AS ECART_VALEUR,

    CASE
        WHEN COMPARAISON_DISPONIBLE
         AND VALEUR_N_1 > 0

        THEN
            100.0 * (VALEUR_N - VALEUR_N_1)
            / NULLIF(VALEUR_N_1, 0)
    END AS EVOLUTION_PCT,

    CASE
        WHEN NOT COMPARAISON_DISPONIBLE
            THEN 'COMPARAISON_INDISPONIBLE'

        WHEN VALEUR_N_1 = 0
            THEN 'BASE_N_1_NULLE'

        WHEN VALEUR_N_1 < 0
            THEN 'BASE_N_1_NEGATIVE'

        ELSE 'POURCENTAGE_DISPONIBLE'
    END AS STATUT_POURCENTAGE

FROM ELIGIBILITE;


-- ============================================================
-- 3. CONTROLER LE GRAIN
-- ============================================================
-- Doit retourner zero ligne.
-- ============================================================

SELECT
    ANNEE,
    CONCESSION_ID,
    INDICATEUR,
    COUNT(*) AS OCCURRENCES

FROM AGRIDOME_MART.RESTITUTION.V_COMPARAISON_ANNUELLE

GROUP BY
    ANNEE,
    CONCESSION_ID,
    INDICATEUR

HAVING COUNT(*) > 1
    OR ANNEE IS NULL
    OR NULLIF(TRIM(CONCESSION_ID), '') IS NULL
    OR INDICATEUR IS NULL;


-- ============================================================
-- 4. CONTROLER LE NOMBRE DE LIGNES
-- ============================================================
-- Chaque ligne annuelle doit produire quatre indicateurs.
-- Une source vide n'est pas consideree comme un succes.
-- ============================================================

WITH VOLUMES AS (

    SELECT
        (
            SELECT COUNT(*)
            FROM AGRIDOME_MART.RESTITUTION.V_PILOTAGE_ANNUEL
        ) AS NB_LIGNES_ANNUELLES,

        (
            SELECT COUNT(*)
            FROM AGRIDOME_MART.RESTITUTION.V_COMPARAISON_ANNUELLE
        ) AS NB_LIGNES_COMPARAISON
)

SELECT
    NB_LIGNES_ANNUELLES,
    NB_LIGNES_ANNUELLES * 4 AS NB_LIGNES_ATTENDUES,
    NB_LIGNES_COMPARAISON,

    CASE
        WHEN NB_LIGNES_ANNUELLES = 0
            THEN 'SOURCE_VIDE'

        WHEN NB_LIGNES_COMPARAISON
             <> NB_LIGNES_ANNUELLES * 4
            THEN 'ECART_DE_VOLUME'

        ELSE 'OK'
    END AS STATUT

FROM VOLUMES;


-- ============================================================
-- 5. CONTROLER LES COMPARAISONS AUTORISEES
-- ============================================================
-- Doit retourner zero ligne.
-- ============================================================

SELECT
    ANNEE,
    CONCESSION_ID,
    INDICATEUR,
    STATUT_COMPARAISON,
    NB_MOIS_N,
    NB_MOIS_N_1,
    MOIS_REPRESENTES_N,
    MOIS_REPRESENTES_N_1

FROM AGRIDOME_MART.RESTITUTION.V_COMPARAISON_ANNUELLE

WHERE COMPARAISON_DISPONIBLE

  AND (
         NB_MOIS_N IS NULL
      OR NB_MOIS_N_1 IS NULL
      OR NB_MOIS_N <= 0
      OR NB_MOIS_N_1 <= 0
      OR NB_MOIS_N IS DISTINCT FROM NB_MOIS_N_1

      OR MOIS_REPRESENTES_N IS NULL
      OR MOIS_REPRESENTES_N_1 IS NULL

      OR MOIS_REPRESENTES_N
         IS DISTINCT FROM MOIS_REPRESENTES_N_1

      OR VALEUR_N IS NULL
      OR VALEUR_N_1 IS NULL
  );


-- ============================================================
-- 6. CONTROLER L'ABSENCE DE CALCUL NON AUTORISE
-- ============================================================
-- Doit retourner zero ligne.
-- ============================================================

SELECT
    ANNEE,
    CONCESSION_ID,
    INDICATEUR,
    STATUT_COMPARAISON,
    STATUT_POURCENTAGE,
    ECART_VALEUR,
    EVOLUTION_PCT

FROM AGRIDOME_MART.RESTITUTION.V_COMPARAISON_ANNUELLE

WHERE (
        NOT COMPARAISON_DISPONIBLE

        AND (
               ECART_VALEUR IS NOT NULL
            OR EVOLUTION_PCT IS NOT NULL
        )
      )

   OR (
        STATUT_POURCENTAGE <> 'POURCENTAGE_DISPONIBLE'
        AND EVOLUTION_PCT IS NOT NULL
      );


-- ============================================================
-- POINT D'ARRET
-- Verifier les controles avant d'accorder l'acces.
-- ============================================================


-- ============================================================
-- 7. AUTORISER LA DIRECTION
-- ============================================================

USE ROLE SECURITYADMIN;

GRANT SELECT
    ON VIEW AGRIDOME_MART.RESTITUTION.V_COMPARAISON_ANNUELLE
    TO ROLE AGRIDOME_DIRECTION;


-- ============================================================
-- 8. CONSULTER LES EVOLUTIONS DISPONIBLES
-- ============================================================

USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;

SELECT
    ANNEE,
    NOM_CONCESSION,
    DOMAINE,
    INDICATEUR,
    UNITE,

    MOIS_REPRESENTES_N,

    VALEUR_N,
    VALEUR_N_1,

    ROUND(ECART_VALEUR, 2) AS ECART_VALEUR,
    ROUND(EVOLUTION_PCT, 2) AS EVOLUTION_PCT,

    STATUT_COMPARAISON,
    STATUT_POURCENTAGE

FROM AGRIDOME_MART.RESTITUTION.V_COMPARAISON_ANNUELLE

WHERE COMPARAISON_DISPONIBLE

ORDER BY
    ANNEE,
    CONCESSION_ID,
    DOMAINE,
    INDICATEUR;


-- ============================================================
-- 9. EXAMINER LES COMPARAISONS INDISPONIBLES
-- ============================================================
-- Requete informative.
-- La premiere annee disponible n'a normalement pas de N-1.
-- ============================================================

SELECT
    ANNEE,
    ANNEE_PRECEDENTE_ATTENDUE,

    NOM_CONCESSION,
    INDICATEUR,

    NB_MOIS_N,
    NB_MOIS_N_1,

    MOIS_REPRESENTES_N,
    MOIS_REPRESENTES_N_1,

    VALEUR_N,
    VALEUR_N_1,

    STATUT_COMPARAISON

FROM AGRIDOME_MART.RESTITUTION.V_COMPARAISON_ANNUELLE

WHERE NOT COMPARAISON_DISPONIBLE

ORDER BY
    ANNEE,
    CONCESSION_ID,
    INDICATEUR;


-- ============================================================
-- FIN DU FICHIER
-- ============================================================
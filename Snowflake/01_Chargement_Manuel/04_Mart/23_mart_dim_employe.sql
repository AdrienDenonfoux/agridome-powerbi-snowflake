-- ============================================================
-- 23_mart_dim_employe.sql
-- ============================================================
-- OBJECTIF
--   Construire une dimension employé commune aux ventes
--   et aux interventions atelier.
--
-- SOURCE
--   AGRIDOME_CORE.REFERENTIELS.EMPLOYES
--
-- CIBLE
--   AGRIDOME_MART.DIMENSIONS.DIM_EMPLOYE
--
-- GRAIN
--   Une ligne par EMPLOYE_ID.
--
-- DONNÉES EXCLUES
--   Salaire, IBAN, email, téléphone.
--
-- LIMITES
--   Attributs courants, sans historisation.
--   Aucun indicateur d'emploi actif n'est déduit.
--   Aucun filtrage des faits selon le poste actuel.
--
-- IMPORTANT
--   Reconstruction complète de la cible.
--   RAW et CORE restent inchangés.
--   Même session pour les temporaires et $RUN_ID.
-- ============================================================


-- ============================================================
-- 0. CONTEXTE
-- ============================================================

USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;

USE DATABASE AGRIDOME_MART;
USE SCHEMA DIMENSIONS;

SET RUN_ID = (SELECT UUID_STRING());

SELECT $RUN_ID AS RUN_ID_EXECUTION;


-- ============================================================
-- 1. VÉRIFIER LES PRÉREQUIS
-- ============================================================

SELECT
    'CORE_EMPLOYES' AS OBJET,
    COUNT(*) AS NOMBRE_LIGNES
FROM AGRIDOME_CORE.REFERENTIELS.EMPLOYES

UNION ALL

SELECT 'DIM_CONCESSION', COUNT(*)
FROM AGRIDOME_MART.DIMENSIONS.DIM_CONCESSION

UNION ALL

SELECT 'FACT_VENTES_MACHINES', COUNT(*)
FROM AGRIDOME_MART.VENTES.FACT_VENTES_MACHINES

UNION ALL

SELECT 'FACT_INTERVENTIONS', COUNT(*)
FROM AGRIDOME_MART.ATELIERS.FACT_INTERVENTIONS;


-- ============================================================
-- 2. PRÉPARER LA DIMENSION
-- ============================================================
-- Toutes les fonctions sont conservées :
-- commerciaux, techniciens, encadrement, etc.
--
-- Le poste et la concession sont ceux du référentiel courant.
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_DIM_EMPLOYE AS

SELECT
    EMPLOYE_ID,
    NOM,
    PRENOM,

    TRIM(
        CONCAT(
            COALESCE(PRENOM, ''),
            ' ',
            COALESCE(NOM, '')
        )
    ) AS NOM_COMPLET,

    POSTE,
    CONCESSION_ID,

    CURRENT_TIMESTAMP() AS TRANSFORMED_AT,
    $RUN_ID::VARCHAR AS RUN_ID

FROM AGRIDOME_CORE.REFERENTIELS.EMPLOYES;


-- ============================================================
-- 3. CONTRÔLER LES CLÉS ET ATTRIBUTS
-- ============================================================
-- Chaque requête doit retourner zéro ligne.
-- En cas d'anomalie, corriger CORE avant de poursuivre.
-- ============================================================

SELECT
    EMPLOYE_ID,
    COUNT(*) AS OCCURRENCES

FROM TMP_DIM_EMPLOYE

GROUP BY EMPLOYE_ID

HAVING EMPLOYE_ID IS NULL
    OR COUNT(*) > 1;


SELECT
    EMPLOYE_ID,
    NOM,
    PRENOM,
    POSTE,
    CONCESSION_ID

FROM TMP_DIM_EMPLOYE

WHERE NULLIF(TRIM(NOM), '') IS NULL
   OR NULLIF(TRIM(PRENOM), '') IS NULL
   OR NULLIF(TRIM(POSTE), '') IS NULL
   OR CONCESSION_ID IS NULL;


-- Contrôler la clé de DIM_CONCESSION.
-- Doit retourner zéro ligne.

SELECT
    CONCESSION_ID,
    COUNT(*) AS OCCURRENCES

FROM AGRIDOME_MART.DIMENSIONS.DIM_CONCESSION

GROUP BY CONCESSION_ID

HAVING CONCESSION_ID IS NULL
    OR COUNT(*) > 1;


-- Vérifier les rattachements.
-- Doit retourner zéro ligne.

SELECT
    e.EMPLOYE_ID,
    e.CONCESSION_ID

FROM TMP_DIM_EMPLOYE e

WHERE NOT EXISTS (
    SELECT 1

    FROM AGRIDOME_MART.DIMENSIONS.DIM_CONCESSION c

    WHERE c.CONCESSION_ID = e.CONCESSION_ID
);


-- ============================================================
-- 4. CONTRÔLER LA COUVERTURE DES FAITS
-- ============================================================
-- Ces requêtes doivent retourner zéro ligne.
--
-- Aucun contrôle bloquant sur le poste courant :
-- un changement de fonction ne doit pas faire disparaître
-- les anciennes ventes ou interventions.
-- ============================================================

SELECT
    v.VENTE_ID,
    v.VENDEUR_ID

FROM AGRIDOME_MART.VENTES.FACT_VENTES_MACHINES v

WHERE NOT EXISTS (
    SELECT 1
    FROM TMP_DIM_EMPLOYE e
    WHERE e.EMPLOYE_ID = v.VENDEUR_ID
);


SELECT
    f.OR_ID,
    f.TECHNICIEN_ID

FROM AGRIDOME_MART.ATELIERS.FACT_INTERVENTIONS f

WHERE NOT EXISTS (
    SELECT 1
    FROM TMP_DIM_EMPLOYE e
    WHERE e.EMPLOYE_ID = f.TECHNICIEN_ID
);


-- ============================================================
-- 5. BILAN AVANT PUBLICATION
-- ============================================================

SELECT
    CONCESSION_ID,
    POSTE,
    COUNT(*) AS NOMBRE_EMPLOYES

FROM TMP_DIM_EMPLOYE

GROUP BY CONCESSION_ID, POSTE

ORDER BY CONCESSION_ID, POSTE;


SELECT
    EMPLOYE_ID,
    NOM_COMPLET,
    POSTE,
    CONCESSION_ID

FROM TMP_DIM_EMPLOYE

ORDER BY CONCESSION_ID, POSTE, NOM_COMPLET;


-- ============================================================
-- POINT D'ARRÊT MANUEL
-- ============================================================
-- Vérifier :
--   - source non vide ;
--   - clés uniques et non nulles ;
--   - attributs requis renseignés ;
--   - concessions présentes ;
--   - vendeurs et techniciens des faits tous retrouvés.
--
-- Ne pas supprimer de faits pour contourner une relation
-- manquante : corriger l'amont.
-- ============================================================


-- ============================================================
-- 6. TABLE PERMANENTE CIBLE
-- ============================================================

CREATE TABLE IF NOT EXISTS
    AGRIDOME_MART.DIMENSIONS.DIM_EMPLOYE (
        EMPLOYE_ID      VARCHAR,
        NOM             VARCHAR,
        PRENOM          VARCHAR,
        NOM_COMPLET     VARCHAR,
        POSTE           VARCHAR,
        CONCESSION_ID   VARCHAR,
        TRANSFORMED_AT  TIMESTAMP_LTZ,
        RUN_ID          VARCHAR
    );


-- Vérifier la structure réelle avant insertion.
-- IF NOT EXISTS ne retire pas d'éventuelles colonnes
-- ajoutées antérieurement dans une table existante.

DESCRIBE TABLE AGRIDOME_MART.DIMENSIONS.DIM_EMPLOYE;


-- ============================================================
-- 7. PUBLICATION TRANSACTIONNELLE
-- ============================================================
-- En cas d'erreur : ROLLBACK;
-- Ne pas exécuter COMMIT après une erreur.
-- ============================================================

BEGIN TRANSACTION;


DELETE FROM AGRIDOME_MART.DIMENSIONS.DIM_EMPLOYE;


INSERT INTO AGRIDOME_MART.DIMENSIONS.DIM_EMPLOYE (
    EMPLOYE_ID,
    NOM,
    PRENOM,
    NOM_COMPLET,
    POSTE,
    CONCESSION_ID,
    TRANSFORMED_AT,
    RUN_ID
)

SELECT
    EMPLOYE_ID,
    NOM,
    PRENOM,
    NOM_COMPLET,
    POSTE,
    CONCESSION_ID,
    TRANSFORMED_AT,
    RUN_ID

FROM TMP_DIM_EMPLOYE;


-- ============================================================
-- 8. CONTRÔLER DANS LA TRANSACTION
-- ============================================================
-- ECART doit être égal à zéro.
-- ============================================================

SELECT
    (
        SELECT COUNT(*)
        FROM TMP_DIM_EMPLOYE
    ) AS EMPLOYES_ATTENDUS,

    (
        SELECT COUNT(*)
        FROM AGRIDOME_MART.DIMENSIONS.DIM_EMPLOYE
    ) AS EMPLOYES_MART,

    EMPLOYES_ATTENDUS - EMPLOYES_MART AS ECART;


-- Doit retourner zéro ligne.

SELECT
    EMPLOYE_ID,
    COUNT(*) AS OCCURRENCES

FROM AGRIDOME_MART.DIMENSIONS.DIM_EMPLOYE

GROUP BY EMPLOYE_ID

HAVING EMPLOYE_ID IS NULL
    OR COUNT(*) > 1;


-- ============================================================
-- POINT D'ARRÊT : VALIDER OU ANNULER
-- ============================================================
-- Exécuter UNE SEULE commande :
--
-- COMMIT;
--
-- OU :
--
-- ROLLBACK;
--
-- Fermer la transaction avant de poursuivre.
-- ============================================================


-- ============================================================
-- 9. VENTES PAR VENDEUR ET ANNÉE
-- ============================================================
-- La concession vient de la vente,
-- pas du rattachement actuel de l'employé.
--
-- Pas de filtre POSTE = 'Commercial' :
-- le rôle vendeur est porté par VENDEUR_ID dans le fait.
-- ============================================================

SELECT
    d.ANNEE,
    c.NOM_CONCESSION,
    e.EMPLOYE_ID,
    e.NOM_COMPLET,

    SUM(
        f.NB_VENTES_LIVREES
    ) AS NOMBRE_VENTES_LIVREES,

    SUM(
        f.MONTANT_VENTES_LIVREES_HT
    ) AS MONTANT_VENTES_LIVREES_HT,

    SUM(
        f.NB_VENTES_COMMANDEES
    ) AS NOMBRE_VENTES_COMMANDEES

FROM AGRIDOME_MART.VENTES.FACT_VENTES_MACHINES f

JOIN AGRIDOME_MART.DIMENSIONS.DIM_EMPLOYE e
    ON f.VENDEUR_ID = e.EMPLOYE_ID

JOIN AGRIDOME_MART.DIMENSIONS.DIM_CONCESSION c
    ON f.CONCESSION_ID = c.CONCESSION_ID

JOIN AGRIDOME_MART.DIMENSIONS.DIM_DATE d
    ON f.DATE_VENTE = d.DATE_JOUR

GROUP BY
    d.ANNEE,
    c.NOM_CONCESSION,
    e.EMPLOYE_ID,
    e.NOM_COMPLET

ORDER BY
    d.ANNEE,
    c.NOM_CONCESSION,
    MONTANT_VENTES_LIVREES_HT DESC;


-- ============================================================
-- 10. ACTIVITÉ PAR TECHNICIEN ET ANNÉE D'OUVERTURE
-- ============================================================
-- La concession vient de l'intervention.
--
-- Les heures ne constituent pas un taux d'occupation :
-- aucune capacité de travail disponible n'est fournie ici.
-- ============================================================

SELECT
    d.ANNEE,
    c.NOM_CONCESSION,
    e.EMPLOYE_ID,
    e.NOM_COMPLET,

    SUM(
        f.NB_INTERVENTIONS
    ) AS NOMBRE_INTERVENTIONS,

    SUM(
        f.TEMPS_MO_H
    ) AS HEURES_MO,

    SUM(
        f.VALORISATION_MO_HT
    ) AS VALORISATION_MO_HT,

    ROUND(
        SUM(f.TEMPS_MO_H)
        / NULLIF(SUM(f.NB_INTERVENTIONS), 0),
        2
    ) AS HEURES_MOYENNES_PAR_INTERVENTION

FROM AGRIDOME_MART.ATELIERS.FACT_INTERVENTIONS f

JOIN AGRIDOME_MART.DIMENSIONS.DIM_EMPLOYE e
    ON f.TECHNICIEN_ID = e.EMPLOYE_ID

JOIN AGRIDOME_MART.DIMENSIONS.DIM_CONCESSION c
    ON f.CONCESSION_ID = c.CONCESSION_ID

JOIN AGRIDOME_MART.DIMENSIONS.DIM_DATE d
    ON f.DATE_OUVERTURE = d.DATE_JOUR

GROUP BY
    d.ANNEE,
    c.NOM_CONCESSION,
    e.EMPLOYE_ID,
    e.NOM_COMPLET

ORDER BY
    d.ANNEE,
    c.NOM_CONCESSION,
    HEURES_MO DESC;


-- ============================================================
-- FIN DU FICHIER
-- ============================================================
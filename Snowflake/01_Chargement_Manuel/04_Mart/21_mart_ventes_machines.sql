-- ============================================================
-- 21_mart_ventes_machines.sql
-- ============================================================
-- OBJECTIF
--   Construire la table de faits des ventes de machines.
--
-- SOURCE
--   AGRIDOME_CORE.VENTES.VENTES_MACHINES
--
-- CIBLE
--   AGRIDOME_MART.VENTES.FACT_VENTES_MACHINES
--
-- GRAIN
--   Une ligne par VENTE_ID.
--
-- DIMENSIONS UTILISÉES
--   AGRIDOME_MART.DIMENSIONS.DIM_DATE
--   AGRIDOME_MART.DIMENSIONS.DIM_MODELE
--   AGRIDOME_MART.DIMENSIONS.DIM_CONCESSION
--
-- CHOIX
--   Clés métier conservées.
--   Tous les statuts sont conservés.
--   Pas de calcul de marge.
--   Pas de recalcul du prix à partir du catalogue actuel.
--   Pas de déduction automatique de la reprise.
--
-- IMPORTANT
--   Pas de modification RAW ou CORE.
--   Reconstruction complète de MART.
--   Même session pour les temporaires et $RUN_ID.
-- ============================================================


-- ============================================================
-- 0. CONTEXTE
-- ============================================================

USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;

USE DATABASE AGRIDOME_MART;

CREATE SCHEMA IF NOT EXISTS AGRIDOME_MART.VENTES;

USE SCHEMA VENTES;

SET RUN_ID = (SELECT UUID_STRING());

SELECT $RUN_ID AS RUN_ID_EXECUTION;


-- ============================================================
-- 1. VÉRIFIER LES PRÉREQUIS
-- ============================================================

SELECT
    'CORE_VENTES_MACHINES' AS OBJET,
    COUNT(*) AS NOMBRE_LIGNES
FROM AGRIDOME_CORE.VENTES.VENTES_MACHINES

UNION ALL

SELECT 'DIM_DATE', COUNT(*)
FROM AGRIDOME_MART.DIMENSIONS.DIM_DATE

UNION ALL

SELECT 'DIM_MODELE', COUNT(*)
FROM AGRIDOME_MART.DIMENSIONS.DIM_MODELE

UNION ALL

SELECT 'DIM_CONCESSION', COUNT(*)
FROM AGRIDOME_MART.DIMENSIONS.DIM_CONCESSION;


-- ============================================================
-- 2. FIGER LA SOURCE DE CETTE EXÉCUTION
-- ============================================================
-- Aucune jointure ici :
-- le nombre de ventes doit rester identique à celui de CORE
-- au moment de la création de cet instantané.
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_FVM_SOURCE AS

SELECT
    VENTE_ID,
    DATE_VENTE,
    CONCESSION_ID,
    CLIENT_ID,
    VENDEUR_ID,
    MODELE_ID,
    NUMERO_SERIE,

    ETAT,
    FINANCEMENT,
    STATUT,

    PRIX_CATALOGUE_HT,
    REMISE_PCT,
    PRIX_VENTE_HT,
    MONTANT_REPRISE_HT,

    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER,
    RUN_ID AS CORE_RUN_ID

FROM AGRIDOME_CORE.VENTES.VENTES_MACHINES;


-- ============================================================
-- 3. CONTRÔLER LES DONNÉES SOURCES
-- ============================================================
-- Chaque requête doit retourner zéro ligne.
-- Si une anomalie apparaît, arrêter avant publication.
-- ============================================================

SELECT
    VENTE_ID,
    COUNT(*) AS OCCURRENCES

FROM TMP_FVM_SOURCE

GROUP BY VENTE_ID

HAVING VENTE_ID IS NULL
    OR COUNT(*) > 1;


SELECT
    VENTE_ID,
    DATE_VENTE,
    CONCESSION_ID,
    MODELE_ID,
    ETAT,
    STATUT,
    PRIX_VENTE_HT

FROM TMP_FVM_SOURCE

WHERE DATE_VENTE IS NULL
   OR CONCESSION_ID IS NULL
   OR CLIENT_ID IS NULL
   OR VENDEUR_ID IS NULL
   OR MODELE_ID IS NULL

   OR ETAT IS NULL
   OR ETAT NOT IN ('NEUF', 'OCCASION')

   OR STATUT IS NULL
   OR STATUT NOT IN ('LIVREE', 'COMMANDE', 'ANNULEE')

   OR PRIX_VENTE_HT IS NULL
   OR PRIX_VENTE_HT <= 0;


-- ============================================================
-- 4. CONTRÔLER LES CLÉS DES DIMENSIONS
-- ============================================================
-- Doit retourner zéro ligne pour chaque dimension.
-- Une dimension non unique multiplierait les montants
-- lors des jointures des rapports.
-- ============================================================

SELECT DATE_JOUR, COUNT(*) AS OCCURRENCES
FROM AGRIDOME_MART.DIMENSIONS.DIM_DATE
GROUP BY DATE_JOUR
HAVING DATE_JOUR IS NULL OR COUNT(*) > 1;


SELECT MODELE_ID, COUNT(*) AS OCCURRENCES
FROM AGRIDOME_MART.DIMENSIONS.DIM_MODELE
GROUP BY MODELE_ID
HAVING MODELE_ID IS NULL OR COUNT(*) > 1;


SELECT CONCESSION_ID, COUNT(*) AS OCCURRENCES
FROM AGRIDOME_MART.DIMENSIONS.DIM_CONCESSION
GROUP BY CONCESSION_ID
HAVING CONCESSION_ID IS NULL OR COUNT(*) > 1;


-- ============================================================
-- 5. CONTRÔLER LA COUVERTURE DES DIMENSIONS
-- ============================================================
-- Doit retourner zéro ligne.
--
-- DIM_MACHINE n'est pas obligatoire ici :
-- une commande ou une annulation n'a pas nécessairement
-- de correspondance dans le parc.
--
-- CLIENT_ID et VENDEUR_ID restent disponibles.
-- Leurs dimensions seront ajoutées séparément.
-- ============================================================

SELECT
    v.VENTE_ID,
    v.DATE_VENTE,
    v.MODELE_ID,
    v.CONCESSION_ID

FROM TMP_FVM_SOURCE v

WHERE NOT EXISTS (
    SELECT 1
    FROM AGRIDOME_MART.DIMENSIONS.DIM_DATE d
    WHERE d.DATE_JOUR = v.DATE_VENTE
)

OR NOT EXISTS (
    SELECT 1
    FROM AGRIDOME_MART.DIMENSIONS.DIM_MODELE m
    WHERE m.MODELE_ID = v.MODELE_ID
)

OR NOT EXISTS (
    SELECT 1
    FROM AGRIDOME_MART.DIMENSIONS.DIM_CONCESSION c
    WHERE c.CONCESSION_ID = v.CONCESSION_ID
);


-- ============================================================
-- 6. PRÉPARER LA TABLE DE FAITS
-- ============================================================
-- Les montants conditionnels valent zéro pour les autres
-- statuts, car la vente n'appartient pas à ce sous-ensemble.
--
-- MONTANT_REPRISE_HT conserve ses NULL.
-- Une valeur absente n'est pas transformée en montant connu.
--
-- Les indicateurs sont basés sur le statut actuellement
-- présent dans CORE, sans historique des changements.
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_FVM_FINAL AS

SELECT
    v.*,

    1::NUMBER(1, 0) AS NB_VENTES_ENREGISTREES,

    IFF(
        STATUT = 'LIVREE', 1, 0
    )::NUMBER(1, 0) AS NB_VENTES_LIVREES,

    IFF(
        STATUT = 'COMMANDE', 1, 0
    )::NUMBER(1, 0) AS NB_VENTES_COMMANDEES,

    IFF(
        STATUT = 'ANNULEE', 1, 0
    )::NUMBER(1, 0) AS NB_VENTES_ANNULEES,

    IFF(
        STATUT = 'LIVREE',
        PRIX_VENTE_HT,
        0
    ) AS MONTANT_VENTES_LIVREES_HT,

    IFF(
        STATUT = 'COMMANDE',
        PRIX_VENTE_HT,
        0
    ) AS MONTANT_VENTES_COMMANDEES_HT,

    IFF(
        STATUT = 'ANNULEE',
        PRIX_VENTE_HT,
        0
    ) AS MONTANT_VENTES_ANNULEES_HT,

    CURRENT_TIMESTAMP() AS TRANSFORMED_AT,

    $RUN_ID::VARCHAR AS RUN_ID

FROM TMP_FVM_SOURCE v;


-- ============================================================
-- 7. BILAN AVANT PUBLICATION
-- ============================================================

SELECT
    STATUT,
    COUNT(*) AS NOMBRE_VENTES,
    SUM(PRIX_VENTE_HT) AS MONTANT_HT

FROM TMP_FVM_FINAL

GROUP BY STATUT

ORDER BY STATUT;


-- ECART_STATUTS doit être égal à zéro.
-- ECART_MONTANTS doit être égal à zéro.

SELECT
    SUM(NB_VENTES_ENREGISTREES) AS VENTES_ENREGISTREES,

    SUM(
        NB_VENTES_LIVREES
        + NB_VENTES_COMMANDEES
        + NB_VENTES_ANNULEES
    ) AS VENTES_REPARTIES,

    VENTES_ENREGISTREES
        - VENTES_REPARTIES AS ECART_STATUTS,

    SUM(PRIX_VENTE_HT) AS MONTANT_SOURCE,

    SUM(
        MONTANT_VENTES_LIVREES_HT
        + MONTANT_VENTES_COMMANDEES_HT
        + MONTANT_VENTES_ANNULEES_HT
    ) AS MONTANT_REPARTI,

    MONTANT_SOURCE
        - MONTANT_REPARTI AS ECART_MONTANTS

FROM TMP_FVM_FINAL;


-- ============================================================
-- POINT D'ARRÊT MANUEL
-- ============================================================
-- Vérifier :
--   - source et dimensions non vides ;
--   - aucune clé absente ou répétée ;
--   - aucune relation manquante ;
--   - statuts conformes ;
--   - écarts égaux à zéro.
--
-- Ne pas continuer si les contrôles échouent.
-- ============================================================


-- ============================================================
-- 8. CRÉER LA TABLE PERMANENTE
-- ============================================================
-- DDL avant la transaction.
-- LIKE reprend la structure sans copier les données.
-- ============================================================

CREATE TABLE IF NOT EXISTS
    AGRIDOME_MART.VENTES.FACT_VENTES_MACHINES
    LIKE TMP_FVM_FINAL;


-- ============================================================
-- 9. PUBLICATION TRANSACTIONNELLE
-- ============================================================
-- En cas d'erreur : ROLLBACK;
-- Ne pas exécuter COMMIT après une erreur.
-- ============================================================

BEGIN TRANSACTION;


DELETE FROM AGRIDOME_MART.VENTES.FACT_VENTES_MACHINES;


INSERT INTO AGRIDOME_MART.VENTES.FACT_VENTES_MACHINES (
    VENTE_ID,
    DATE_VENTE,
    CONCESSION_ID,
    CLIENT_ID,
    VENDEUR_ID,
    MODELE_ID,
    NUMERO_SERIE,

    ETAT,
    FINANCEMENT,
    STATUT,

    PRIX_CATALOGUE_HT,
    REMISE_PCT,
    PRIX_VENTE_HT,
    MONTANT_REPRISE_HT,

    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER,
    CORE_RUN_ID,

    NB_VENTES_ENREGISTREES,
    NB_VENTES_LIVREES,
    NB_VENTES_COMMANDEES,
    NB_VENTES_ANNULEES,

    MONTANT_VENTES_LIVREES_HT,
    MONTANT_VENTES_COMMANDEES_HT,
    MONTANT_VENTES_ANNULEES_HT,

    TRANSFORMED_AT,
    RUN_ID
)

SELECT
    VENTE_ID,
    DATE_VENTE,
    CONCESSION_ID,
    CLIENT_ID,
    VENDEUR_ID,
    MODELE_ID,
    NUMERO_SERIE,

    ETAT,
    FINANCEMENT,
    STATUT,

    PRIX_CATALOGUE_HT,
    REMISE_PCT,
    PRIX_VENTE_HT,
    MONTANT_REPRISE_HT,

    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER,
    CORE_RUN_ID,

    NB_VENTES_ENREGISTREES,
    NB_VENTES_LIVREES,
    NB_VENTES_COMMANDEES,
    NB_VENTES_ANNULEES,

    MONTANT_VENTES_LIVREES_HT,
    MONTANT_VENTES_COMMANDEES_HT,
    MONTANT_VENTES_ANNULEES_HT,

    TRANSFORMED_AT,
    RUN_ID

FROM TMP_FVM_FINAL;


-- ============================================================
-- 10. CONTRÔLER DANS LA TRANSACTION
-- ============================================================
-- ECART_LIGNES et ECART_MONTANTS doivent être égaux à zéro.
-- ============================================================

SELECT
    (
        SELECT COUNT(*)
        FROM TMP_FVM_FINAL
    ) AS LIGNES_ATTENDUES,

    (
        SELECT COUNT(*)
        FROM AGRIDOME_MART.VENTES.FACT_VENTES_MACHINES
    ) AS LIGNES_MART,

    LIGNES_ATTENDUES - LIGNES_MART AS ECART_LIGNES,

    (
        SELECT COALESCE(SUM(PRIX_VENTE_HT), 0)
        FROM TMP_FVM_FINAL
    ) AS MONTANT_ATTENDU,

    (
        SELECT COALESCE(SUM(PRIX_VENTE_HT), 0)
        FROM AGRIDOME_MART.VENTES.FACT_VENTES_MACHINES
    ) AS MONTANT_MART,

    MONTANT_ATTENDU - MONTANT_MART AS ECART_MONTANTS;


-- Doit retourner zéro ligne.

SELECT
    VENTE_ID,
    COUNT(*) AS OCCURRENCES

FROM AGRIDOME_MART.VENTES.FACT_VENTES_MACHINES

GROUP BY VENTE_ID

HAVING COUNT(*) > 1;


-- ============================================================
-- POINT D'ARRÊT : VALIDER OU ANNULER
-- ============================================================
-- Exécuter UNE SEULE commande après vérification :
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
-- 11. ANALYSE MENSUELLE PAR CONCESSION
-- ============================================================
-- DATE_VENTE = date portée par la vente.
-- Ce n'est pas une date de livraison réelle.
-- ============================================================

SELECT
    d.ANNEE_MOIS,
    c.NOM_CONCESSION,

    SUM(
        f.NB_VENTES_LIVREES
    ) AS NOMBRE_VENTES_LIVREES,

    SUM(
        f.MONTANT_VENTES_LIVREES_HT
    ) AS MONTANT_VENTES_LIVREES_HT,

    SUM(
        f.NB_VENTES_COMMANDEES
    ) AS NOMBRE_VENTES_COMMANDEES,

    SUM(
        f.MONTANT_VENTES_COMMANDEES_HT
    ) AS MONTANT_VENTES_COMMANDEES_HT,

    SUM(
        f.NB_VENTES_ANNULEES
    ) AS NOMBRE_VENTES_ANNULEES

FROM AGRIDOME_MART.VENTES.FACT_VENTES_MACHINES f

JOIN AGRIDOME_MART.DIMENSIONS.DIM_DATE d
    ON f.DATE_VENTE = d.DATE_JOUR

JOIN AGRIDOME_MART.DIMENSIONS.DIM_CONCESSION c
    ON f.CONCESSION_ID = c.CONCESSION_ID

GROUP BY
    d.ANNEE_MOIS,
    c.NOM_CONCESSION

ORDER BY
    d.ANNEE_MOIS,
    c.NOM_CONCESSION;


-- ============================================================
-- 12. VENTES LIVRÉES PAR MARQUE ET ÉTAT
-- ============================================================

SELECT
    d.ANNEE,
    m.MARQUE,
    f.ETAT,

    SUM(
        f.NB_VENTES_LIVREES
    ) AS NOMBRE_VENTES_LIVREES,

    SUM(
        f.MONTANT_VENTES_LIVREES_HT
    ) AS MONTANT_VENTES_LIVREES_HT,

    ROUND(
        SUM(f.MONTANT_VENTES_LIVREES_HT)
        / NULLIF(SUM(f.NB_VENTES_LIVREES), 0),
        2
    ) AS PRIX_MOYEN_VENTE_LIVREE_HT

FROM AGRIDOME_MART.VENTES.FACT_VENTES_MACHINES f

JOIN AGRIDOME_MART.DIMENSIONS.DIM_DATE d
    ON f.DATE_VENTE = d.DATE_JOUR

JOIN AGRIDOME_MART.DIMENSIONS.DIM_MODELE m
    ON f.MODELE_ID = m.MODELE_ID

GROUP BY
    d.ANNEE,
    m.MARQUE,
    f.ETAT

ORDER BY
    d.ANNEE,
    m.MARQUE,
    f.ETAT;


-- ============================================================
-- FIN DU FICHIER
-- ============================================================
-- ============================================================
-- 25_mart_ventes_pieces.sql
-- ============================================================
-- OBJECTIF
--   Construire la table de faits des ventes et retours de pièces.
--
-- SOURCE ATTENDUE
--   AGRIDOME_CORE.VENTES.VENTES_PIECES
--
-- CIBLE
--   AGRIDOME_MART.VENTES.FACT_VENTES_PIECES
--
-- GRAIN
--   Une ligne par LIGNE_ID.
--   Un ticket peut comporter plusieurs lignes.
--
-- DIMENSIONS REQUISES
--   AGRIDOME_MART.DIMENSIONS.DIM_DATE
--   AGRIDOME_MART.DIMENSIONS.DIM_CONCESSION
--   AGRIDOME_MART.DIMENSIONS.DIM_PIECE
--
-- PRINCIPES
--   Quantités de retour déjà négatives : signe conservé.
--   Client NULL autorisé.
--   Prix unitaire à zéro autorisé.
--   Pas de calcul de marge historique dans cette version.
--   Pas de jointure au catalogue pour recalculer le prix vendu.
--
-- IMPORTANT
--   RAW et CORE restent inchangés.
--   Reconstruction complète de la cible.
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


-- ============================================================
-- 1. VÉRIFIER LA SOURCE
-- ============================================================
-- Si aucune table n'est retournée : arrêter ici.
-- ============================================================

SELECT
    TABLE_CATALOG,
    TABLE_SCHEMA,
    TABLE_NAME,
    TABLE_TYPE

FROM AGRIDOME_CORE.INFORMATION_SCHEMA.TABLES

WHERE TABLE_SCHEMA = 'VENTES'
  AND TABLE_NAME = 'VENTES_PIECES';


-- Colonnes métier attendues :
--   LIGNE_ID, TICKET_ID, DATE_TICKET, CONCESSION_ID,
--   CLIENT_ID, PIECE_REF, TYPE_LIGNE, QUANTITE,
--   PRIX_UNITAIRE_HT, REMISE_PCT, CANAL
--
-- DATE_TICKET doit être une date.
-- Quantité, prix et remise doivent être numériques.

DESCRIBE TABLE AGRIDOME_CORE.VENTES.VENTES_PIECES;


SELECT
    'CORE_VENTES_PIECES' AS OBJET,
    COUNT(*) AS NOMBRE_LIGNES
FROM AGRIDOME_CORE.VENTES.VENTES_PIECES

UNION ALL

SELECT 'DIM_DATE', COUNT(*)
FROM AGRIDOME_MART.DIMENSIONS.DIM_DATE

UNION ALL

SELECT 'DIM_CONCESSION', COUNT(*)
FROM AGRIDOME_MART.DIMENSIONS.DIM_CONCESSION

UNION ALL

SELECT 'DIM_PIECE', COUNT(*)
FROM AGRIDOME_MART.DIMENSIONS.DIM_PIECE;


-- ============================================================
-- 2. FIGER LA SOURCE
-- ============================================================
-- Aucune jointure : aucune multiplication des lignes.
-- Les métadonnées CORE ne sont pas supposées identiques
-- à celles des autres domaines.
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_FVP_SOURCE AS

SELECT
    LIGNE_ID,
    TICKET_ID,
    DATE_TICKET,
    CONCESSION_ID,
    CLIENT_ID,
    PIECE_REF,
    TYPE_LIGNE,
    QUANTITE,
    PRIX_UNITAIRE_HT,
    REMISE_PCT,
    CANAL

FROM AGRIDOME_CORE.VENTES.VENTES_PIECES;


-- ============================================================
-- 3. CONTRÔLER LES CLÉS ET LES VALEURS
-- ============================================================
-- Ces requêtes doivent retourner zéro ligne.
-- En cas d'anomalie, corriger CORE avant de poursuivre.
-- ============================================================

SELECT
    LIGNE_ID,
    COUNT(*) AS OCCURRENCES

FROM TMP_FVP_SOURCE

GROUP BY LIGNE_ID

HAVING NULLIF(TRIM(LIGNE_ID), '') IS NULL
    OR COUNT(*) > 1;


SELECT
    LIGNE_ID,
    TICKET_ID,
    DATE_TICKET,
    CONCESSION_ID,
    PIECE_REF,
    TYPE_LIGNE,
    QUANTITE,
    PRIX_UNITAIRE_HT,
    REMISE_PCT

FROM TMP_FVP_SOURCE

WHERE NULLIF(TRIM(TICKET_ID), '') IS NULL
   OR DATE_TICKET IS NULL
   OR CONCESSION_ID IS NULL
   OR PIECE_REF IS NULL

   OR TYPE_LIGNE IS NULL
   OR TYPE_LIGNE NOT IN ('VENTE', 'RETOUR')

   OR QUANTITE IS NULL
   OR QUANTITE = 0
   OR QUANTITE <> TRUNC(QUANTITE)

   OR (TYPE_LIGNE = 'VENTE' AND QUANTITE < 0)
   OR (TYPE_LIGNE = 'RETOUR' AND QUANTITE > 0)

   OR PRIX_UNITAIRE_HT IS NULL
   OR PRIX_UNITAIRE_HT < 0

   OR REMISE_PCT IS NULL
   OR REMISE_PCT < 0
   OR REMISE_PCT > 100;


-- ============================================================
-- 4. CONTRÔLER LES DIMENSIONS
-- ============================================================
-- Chaque requête doit retourner zéro ligne.
-- ============================================================

SELECT DATE_JOUR, COUNT(*) AS OCCURRENCES
FROM AGRIDOME_MART.DIMENSIONS.DIM_DATE
GROUP BY DATE_JOUR
HAVING DATE_JOUR IS NULL OR COUNT(*) > 1;


SELECT CONCESSION_ID, COUNT(*) AS OCCURRENCES
FROM AGRIDOME_MART.DIMENSIONS.DIM_CONCESSION
GROUP BY CONCESSION_ID
HAVING CONCESSION_ID IS NULL OR COUNT(*) > 1;


SELECT PIECE_REF, COUNT(*) AS OCCURRENCES
FROM AGRIDOME_MART.DIMENSIONS.DIM_PIECE
GROUP BY PIECE_REF
HAVING PIECE_REF IS NULL OR COUNT(*) > 1;


-- Vérifier la couverture des lignes de vente.
-- Doit retourner zéro ligne.
-- CLIENT_ID n'est pas obligatoire.

SELECT
    v.LIGNE_ID,
    v.DATE_TICKET,
    v.CONCESSION_ID,
    v.PIECE_REF

FROM TMP_FVP_SOURCE v

WHERE NOT EXISTS (
    SELECT 1
    FROM AGRIDOME_MART.DIMENSIONS.DIM_DATE d
    WHERE d.DATE_JOUR = v.DATE_TICKET
)

OR NOT EXISTS (
    SELECT 1
    FROM AGRIDOME_MART.DIMENSIONS.DIM_CONCESSION c
    WHERE c.CONCESSION_ID = v.CONCESSION_ID
)

OR NOT EXISTS (
    SELECT 1
    FROM AGRIDOME_MART.DIMENSIONS.DIM_PIECE p
    WHERE p.PIECE_REF = v.PIECE_REF
);


-- ============================================================
-- 5. CALCULER LE MONTANT NET SIGNÉ
-- ============================================================
-- Le signe de QUANTITE est conservé.
--
-- Exemple :
--   vente  :  2 x 50 x (1 - 10/100) =  90
--   retour : -2 x 50 x (1 - 10/100) = -90
--
-- Arrondi à la ligne avant agrégation.
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_FVP_MONTANTS AS

SELECT
    v.*,

    ROUND(
        QUANTITE
        * PRIX_UNITAIRE_HT
        * (1 - REMISE_PCT / 100.0),
        2
    ) AS MONTANT_NET_HT

FROM TMP_FVP_SOURCE v;


-- ============================================================
-- 6. PRÉPARER LES INDICATEURS
-- ============================================================
-- QUANTITE : signée.
-- QUANTITE_RETOUR_ABS : positive pour faciliter la lecture.
-- MONTANT_RETOURS_HT : négatif ou nul.
--
-- Identité attendue :
--   MONTANT_NET_HT = MONTANT_VENTES_HT + MONTANT_RETOURS_HT
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_FVP_FINAL AS

SELECT
    m.*,

    1::NUMBER(1, 0) AS NB_LIGNES,

    IFF(
        TYPE_LIGNE = 'VENTE', 1, 0
    )::NUMBER(1, 0) AS NB_LIGNES_VENTE,

    IFF(
        TYPE_LIGNE = 'RETOUR', 1, 0
    )::NUMBER(1, 0) AS NB_LIGNES_RETOUR,

    IFF(
        TYPE_LIGNE = 'VENTE',
        QUANTITE,
        0
    ) AS QUANTITE_VENDUE,

    IFF(
        TYPE_LIGNE = 'RETOUR',
        ABS(QUANTITE),
        0
    ) AS QUANTITE_RETOUR_ABS,

    IFF(
        TYPE_LIGNE = 'VENTE',
        MONTANT_NET_HT,
        0
    ) AS MONTANT_VENTES_HT,

    IFF(
        TYPE_LIGNE = 'RETOUR',
        MONTANT_NET_HT,
        0
    ) AS MONTANT_RETOURS_HT,

    CLIENT_ID IS NULL AS CLIENT_NON_IDENTIFIE,

    CURRENT_TIMESTAMP() AS TRANSFORMED_AT,
    $RUN_ID::VARCHAR AS RUN_ID

FROM TMP_FVP_MONTANTS m;


-- ============================================================
-- 7. BILAN AVANT PUBLICATION
-- ============================================================

SELECT
    TYPE_LIGNE,
    COUNT(*) AS NOMBRE_LIGNES,
    SUM(QUANTITE) AS QUANTITE_SIGNEE,
    SUM(MONTANT_NET_HT) AS MONTANT_NET_HT

FROM TMP_FVP_FINAL

GROUP BY TYPE_LIGNE

ORDER BY TYPE_LIGNE;


-- Les trois écarts doivent être égaux à zéro.

SELECT
    SUM(NB_LIGNES)
        - SUM(NB_LIGNES_VENTE + NB_LIGNES_RETOUR)
        AS ECART_LIGNES,

    SUM(QUANTITE)
        - SUM(QUANTITE_VENDUE - QUANTITE_RETOUR_ABS)
        AS ECART_QUANTITES,

    SUM(MONTANT_NET_HT)
        - SUM(MONTANT_VENTES_HT + MONTANT_RETOURS_HT)
        AS ECART_MONTANTS

FROM TMP_FVP_FINAL;


-- ============================================================
-- POINT D'ARRÊT MANUEL
-- ============================================================
-- Vérifier :
--   - CORE et dimensions non vides ;
--   - types de colonnes conformes ;
--   - une ligne par LIGNE_ID ;
--   - signes des quantités conformes ;
--   - aucun lien dimensionnel manquant ;
--   - écarts égaux à zéro.
--
-- Les clients NULL et les prix à zéro ne sont pas rejetés.
-- Aucun nouveau rejet silencieux dans MART.
-- ============================================================


-- ============================================================
-- 8. TABLE PERMANENTE CIBLE
-- ============================================================
-- DDL avant la transaction.
-- ============================================================

CREATE TABLE IF NOT EXISTS
    AGRIDOME_MART.VENTES.FACT_VENTES_PIECES
    LIKE TMP_FVP_FINAL;


-- ============================================================
-- 9. PUBLICATION TRANSACTIONNELLE
-- ============================================================
-- En cas d'erreur : ROLLBACK;
-- Ne pas exécuter COMMIT après une erreur.
-- ============================================================

BEGIN TRANSACTION;


DELETE FROM AGRIDOME_MART.VENTES.FACT_VENTES_PIECES;


INSERT INTO AGRIDOME_MART.VENTES.FACT_VENTES_PIECES (
    LIGNE_ID,
    TICKET_ID,
    DATE_TICKET,
    CONCESSION_ID,
    CLIENT_ID,
    PIECE_REF,
    TYPE_LIGNE,
    QUANTITE,
    PRIX_UNITAIRE_HT,
    REMISE_PCT,
    CANAL,

    MONTANT_NET_HT,
    NB_LIGNES,
    NB_LIGNES_VENTE,
    NB_LIGNES_RETOUR,

    QUANTITE_VENDUE,
    QUANTITE_RETOUR_ABS,
    MONTANT_VENTES_HT,
    MONTANT_RETOURS_HT,

    CLIENT_NON_IDENTIFIE,
    TRANSFORMED_AT,
    RUN_ID
)

SELECT
    LIGNE_ID,
    TICKET_ID,
    DATE_TICKET,
    CONCESSION_ID,
    CLIENT_ID,
    PIECE_REF,
    TYPE_LIGNE,
    QUANTITE,
    PRIX_UNITAIRE_HT,
    REMISE_PCT,
    CANAL,

    MONTANT_NET_HT,
    NB_LIGNES,
    NB_LIGNES_VENTE,
    NB_LIGNES_RETOUR,

    QUANTITE_VENDUE,
    QUANTITE_RETOUR_ABS,
    MONTANT_VENTES_HT,
    MONTANT_RETOURS_HT,

    CLIENT_NON_IDENTIFIE,
    TRANSFORMED_AT,
    RUN_ID

FROM TMP_FVP_FINAL;


-- ============================================================
-- 10. CONTRÔLES DANS LA TRANSACTION
-- ============================================================
-- Les trois écarts doivent être égaux à zéro.
-- ============================================================

SELECT
    (
        SELECT COUNT(*)
        FROM TMP_FVP_FINAL
    ) - (
        SELECT COUNT(*)
        FROM AGRIDOME_MART.VENTES.FACT_VENTES_PIECES
    ) AS ECART_LIGNES,

    (
        SELECT COALESCE(SUM(QUANTITE), 0)
        FROM TMP_FVP_FINAL
    ) - (
        SELECT COALESCE(SUM(QUANTITE), 0)
        FROM AGRIDOME_MART.VENTES.FACT_VENTES_PIECES
    ) AS ECART_QUANTITES,

    (
        SELECT COALESCE(SUM(MONTANT_NET_HT), 0)
        FROM TMP_FVP_FINAL
    ) - (
        SELECT COALESCE(SUM(MONTANT_NET_HT), 0)
        FROM AGRIDOME_MART.VENTES.FACT_VENTES_PIECES
    ) AS ECART_MONTANTS;


-- Doit retourner zéro ligne.

SELECT
    LIGNE_ID,
    COUNT(*) AS OCCURRENCES

FROM AGRIDOME_MART.VENTES.FACT_VENTES_PIECES

GROUP BY LIGNE_ID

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

SELECT
    d.ANNEE_MOIS,
    c.NOM_CONCESSION,

    SUM(f.NB_LIGNES_VENTE) AS LIGNES_VENTE,
    SUM(f.NB_LIGNES_RETOUR) AS LIGNES_RETOUR,

    SUM(f.MONTANT_VENTES_HT) AS MONTANT_VENTES_HT,
    SUM(f.MONTANT_RETOURS_HT) AS MONTANT_RETOURS_HT,
    SUM(f.MONTANT_NET_HT) AS MONTANT_NET_HT

FROM AGRIDOME_MART.VENTES.FACT_VENTES_PIECES f

JOIN AGRIDOME_MART.DIMENSIONS.DIM_DATE d
    ON f.DATE_TICKET = d.DATE_JOUR

JOIN AGRIDOME_MART.DIMENSIONS.DIM_CONCESSION c
    ON f.CONCESSION_ID = c.CONCESSION_ID

GROUP BY
    d.ANNEE_MOIS,
    c.NOM_CONCESSION

ORDER BY
    d.ANNEE_MOIS,
    c.NOM_CONCESSION;


-- ============================================================
-- 12. ANALYSE PAR MOIS ET CATÉGORIE DE PIÈCES
-- ============================================================
-- Les quantités mélangent potentiellement des articles
-- de natures différentes : ce n'est pas une mesure physique
-- homogène comme des litres ou des kilogrammes.
-- ============================================================

SELECT
    d.ANNEE_MOIS,
    p.CATEGORIE,

    SUM(f.QUANTITE_VENDUE) AS QUANTITE_VENDUE,

    SUM(
        f.QUANTITE_RETOUR_ABS
    ) AS QUANTITE_RETOURNEE,

    SUM(f.MONTANT_NET_HT) AS MONTANT_NET_HT

FROM AGRIDOME_MART.VENTES.FACT_VENTES_PIECES f

JOIN AGRIDOME_MART.DIMENSIONS.DIM_DATE d
    ON f.DATE_TICKET = d.DATE_JOUR

JOIN AGRIDOME_MART.DIMENSIONS.DIM_PIECE p
    ON f.PIECE_REF = p.PIECE_REF

GROUP BY
    d.ANNEE_MOIS,
    p.CATEGORIE

ORDER BY
    d.ANNEE_MOIS,
    p.CATEGORIE;


-- ============================================================
-- FIN DU FICHIER
-- ============================================================
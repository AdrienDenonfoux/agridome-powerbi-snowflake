-- ============================================================
-- 24_mart_dim_piece.sql
-- ============================================================
-- OBJECTIF
--   Construire la dimension descriptive des pièces détachées.
--
-- SOURCE ATTENDUE
--   AGRIDOME_CORE.CATALOGUE.PIECES
--
-- CIBLE
--   AGRIDOME_MART.DIMENSIONS.DIM_PIECE
--
-- GRAIN
--   Une ligne par PIECE_REF.
--
-- CHOIX
--   Clé métier conservée.
--   Attributs courants, sans historisation.
--   Pas de prix dans cette première version.
--   Pas de FLATTEN des compatibilités modèles.
--
-- IMPORTANT
--   Vérifier que la source CORE existe avant de poursuivre.
--   Reconstruction complète de la cible MART.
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


-- ============================================================
-- 1. VÉRIFIER L'EXISTENCE DE LA SOURCE
-- ============================================================
-- Doit retourner la table attendue.
-- Si aucun résultat : arrêter ici.
-- ============================================================

SELECT
    TABLE_CATALOG,
    TABLE_SCHEMA,
    TABLE_NAME,
    TABLE_TYPE

FROM AGRIDOME_CORE.INFORMATION_SCHEMA.TABLES

WHERE TABLE_SCHEMA = 'CATALOGUE'
  AND TABLE_NAME = 'PIECES';


-- Vérifier les noms et les types des colonnes.
-- Si les colonnes attendues sont absentes : arrêter ici.

DESCRIBE TABLE AGRIDOME_CORE.CATALOGUE.PIECES;


SELECT
    COUNT(*) AS NOMBRE_PIECES_CORE

FROM AGRIDOME_CORE.CATALOGUE.PIECES;


-- ============================================================
-- 2. PRÉPARER LA DIMENSION
-- ============================================================
-- Les données sont déjà censées être nettoyées dans CORE.
-- On ne fait pas de nouvelle normalisation silencieuse ici.
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_DIM_PIECE AS

SELECT
    PIECE_REF,
    LIBELLE,
    CATEGORIE,
    MARQUE_COMPATIBLE,
    FOURNISSEUR,
    STOCK_MINI,
    POIDS_KG,

    CURRENT_TIMESTAMP() AS TRANSFORMED_AT,
    $RUN_ID::VARCHAR AS RUN_ID

FROM AGRIDOME_CORE.CATALOGUE.PIECES;


-- ============================================================
-- 3. CONTRÔLER L'UNICITÉ DE LA RÉFÉRENCE
-- ============================================================
-- Doit retourner zéro ligne.
--
-- Une référence répétée dans CORE doit être traitée en amont,
-- pas masquée avec DISTINCT dans la dimension.
-- ============================================================

SELECT
    PIECE_REF,
    COUNT(*) AS OCCURRENCES

FROM TMP_DIM_PIECE

GROUP BY PIECE_REF

HAVING NULLIF(TRIM(PIECE_REF), '') IS NULL
    OR COUNT(*) > 1;


-- ============================================================
-- 4. CONTRÔLER LES ATTRIBUTS REQUIS
-- ============================================================
-- LIBELLE et CATEGORIE requis dans cette version.
-- Doit retourner zéro ligne.
-- ============================================================

SELECT
    PIECE_REF,
    LIBELLE,
    CATEGORIE

FROM TMP_DIM_PIECE

WHERE NULLIF(TRIM(LIBELLE), '') IS NULL
   OR NULLIF(TRIM(CATEGORIE), '') IS NULL;


-- Les valeurs absentes restent autorisées pour STOCK_MINI
-- et POIDS_KG, mais les valeurs négatives sont à corriger
-- dans CORE avant publication.
--
-- Doit retourner zéro ligne.

SELECT
    PIECE_REF,
    STOCK_MINI,
    POIDS_KG

FROM TMP_DIM_PIECE

WHERE STOCK_MINI < 0
   OR STOCK_MINI <> TRUNC(STOCK_MINI)
   OR POIDS_KG < 0;


-- ============================================================
-- 5. BILAN AVANT PUBLICATION
-- ============================================================

SELECT
    COUNT(*) AS NOMBRE_PIECES,
    COUNT(DISTINCT PIECE_REF) AS REFERENCES_DISTINCTES,
    COUNT(POIDS_KG) AS POIDS_RENSEIGNES,
    COUNT(STOCK_MINI) AS STOCKS_MINI_RENSEIGNES

FROM TMP_DIM_PIECE;


SELECT
    CATEGORIE,
    COUNT(*) AS NOMBRE_REFERENCES

FROM TMP_DIM_PIECE

GROUP BY CATEGORIE

ORDER BY CATEGORIE;


SELECT
    PIECE_REF,
    LIBELLE,
    CATEGORIE,
    MARQUE_COMPATIBLE,
    FOURNISSEUR,
    STOCK_MINI,
    POIDS_KG

FROM TMP_DIM_PIECE

ORDER BY PIECE_REF

LIMIT 30;


-- ============================================================
-- POINT D'ARRÊT MANUEL
-- ============================================================
-- Vérifier :
--   - source CORE existante et non vide ;
--   - colonnes et types conformes ;
--   - aucune référence absente ou répétée ;
--   - libellés et catégories renseignés ;
--   - aucune valeur négative non traitée.
--
-- Si un contrôle échoue, corriger CORE avant de continuer.
-- Aucun rejet silencieux dans MART.
-- ============================================================


-- ============================================================
-- 6. TABLE PERMANENTE CIBLE
-- ============================================================
-- DDL avant la transaction.
-- LIKE reprend la structure sans copier les données.
-- ============================================================

CREATE TABLE IF NOT EXISTS
    AGRIDOME_MART.DIMENSIONS.DIM_PIECE
    LIKE TMP_DIM_PIECE;


-- ============================================================
-- 7. PUBLICATION TRANSACTIONNELLE
-- ============================================================
-- En cas d'erreur : ROLLBACK;
-- Ne pas exécuter COMMIT après une erreur.
-- ============================================================

BEGIN TRANSACTION;


DELETE FROM AGRIDOME_MART.DIMENSIONS.DIM_PIECE;


INSERT INTO AGRIDOME_MART.DIMENSIONS.DIM_PIECE (
    PIECE_REF,
    LIBELLE,
    CATEGORIE,
    MARQUE_COMPATIBLE,
    FOURNISSEUR,
    STOCK_MINI,
    POIDS_KG,
    TRANSFORMED_AT,
    RUN_ID
)

SELECT
    PIECE_REF,
    LIBELLE,
    CATEGORIE,
    MARQUE_COMPATIBLE,
    FOURNISSEUR,
    STOCK_MINI,
    POIDS_KG,
    TRANSFORMED_AT,
    RUN_ID

FROM TMP_DIM_PIECE;


-- ============================================================
-- 8. CONTRÔLES DANS LA TRANSACTION
-- ============================================================
-- ECART doit être égal à zéro.
-- ============================================================

SELECT
    (
        SELECT COUNT(*)
        FROM TMP_DIM_PIECE
    ) AS PIECES_ATTENDUES,

    (
        SELECT COUNT(*)
        FROM AGRIDOME_MART.DIMENSIONS.DIM_PIECE
    ) AS PIECES_MART,

    PIECES_ATTENDUES - PIECES_MART AS ECART;


-- Doit retourner zéro ligne.

SELECT
    PIECE_REF,
    COUNT(*) AS OCCURRENCES

FROM AGRIDOME_MART.DIMENSIONS.DIM_PIECE

GROUP BY PIECE_REF

HAVING PIECE_REF IS NULL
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
-- 9. EXPLORATION DU CATALOGUE
-- ============================================================
-- NOMBRE_REFERENCES n'est pas un stock physique.
-- STOCK_MINI n'est pas une quantité réellement disponible.
-- ============================================================

SELECT
    CATEGORIE,
    MARQUE_COMPATIBLE,
    COUNT(*) AS NOMBRE_REFERENCES

FROM AGRIDOME_MART.DIMENSIONS.DIM_PIECE

GROUP BY
    CATEGORIE,
    MARQUE_COMPATIBLE

ORDER BY
    CATEGORIE,
    MARQUE_COMPATIBLE;


SELECT
    FOURNISSEUR,
    COUNT(*) AS NOMBRE_REFERENCES

FROM AGRIDOME_MART.DIMENSIONS.DIM_PIECE

GROUP BY FOURNISSEUR

ORDER BY
    NOMBRE_REFERENCES DESC,
    FOURNISSEUR;


-- ============================================================
-- FIN DU FICHIER
-- ============================================================
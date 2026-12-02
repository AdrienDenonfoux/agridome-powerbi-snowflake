-- ============================================================
-- 26_mart_dim_client.sql
-- ============================================================
-- OBJECTIF
--   Construire la dimension descriptive courante des clients.
--
-- SOURCE ATTENDUE
--   AGRIDOME_CORE.CLIENTS.CLIENTS
--
-- CIBLE
--   AGRIDOME_MART.DIMENSIONS.DIM_CLIENT
--
-- GRAIN
--   Une ligne par CLIENT_ID.
--
-- DONNÉES EXCLUES
--   SIRET, email, téléphone, adresse précise,
--   nom et prénom du contact.
--
-- LIMITES
--   Pas d'historisation dans cette version.
--   Pas de ligne fictive ajoutée pour le client de passage.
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
USE SCHEMA DIMENSIONS;

SET RUN_ID = (SELECT UUID_STRING());


-- ============================================================
-- 1. VÉRIFIER LA STRUCTURE SOURCE
-- ============================================================
-- Colonnes attendues :
--   CLIENT_ID
--   RAISON_SOCIALE
--   FORME_JURIDIQUE
--   COMMUNE
--   CODE_POSTAL
--   DEPARTEMENT
--   ORIENTATION
--   CONCESSION_RATTACHEMENT
--
-- Vérifier également si CORE contient plusieurs versions
-- historiques par client.
-- ============================================================

DESCRIBE TABLE AGRIDOME_CORE.CLIENTS.CLIENTS;


SELECT
    COUNT(*) AS NOMBRE_LIGNES,
    COUNT(DISTINCT CLIENT_ID) AS CLIENTS_DISTINCTS

FROM AGRIDOME_CORE.CLIENTS.CLIENTS;


-- ============================================================
-- POINT D'ARRÊT STRUCTURE
-- ============================================================
-- Si les colonnes attendues n'existent pas :
--   adapter les références selon la structure réelle.
--
-- Si CORE est déjà historisé :
--   ne pas appliquer DISTINCT ou ROW_NUMBER arbitrairement ;
--   identifier d'abord la règle de sélection des versions
--   courantes.
-- ============================================================


-- ============================================================
-- 2. PRÉPARER LA DIMENSION
-- ============================================================
-- Pas de nouvelle correction métier dans MART.
-- Le code postal doit déjà être une chaîne dans CORE.
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_DIM_CLIENT AS

SELECT
    CLIENT_ID,
    RAISON_SOCIALE,
    FORME_JURIDIQUE,
    COMMUNE,
    CODE_POSTAL,
    DEPARTEMENT,
    ORIENTATION,

    CONCESSION_RATTACHEMENT
        AS CONCESSION_RATTACHEMENT_ID,

    CURRENT_TIMESTAMP() AS TRANSFORMED_AT,
    $RUN_ID::VARCHAR AS RUN_ID

FROM AGRIDOME_CORE.CLIENTS.CLIENTS;


-- ============================================================
-- 3. CONTRÔLER LA CLÉ ET LA RAISON SOCIALE
-- ============================================================
-- Chaque requête doit retourner zéro ligne.
-- Aucun dédoublonnage silencieux dans MART.
-- ============================================================

SELECT
    CLIENT_ID,
    COUNT(*) AS OCCURRENCES

FROM TMP_DIM_CLIENT

GROUP BY CLIENT_ID

HAVING NULLIF(TRIM(CLIENT_ID), '') IS NULL
    OR COUNT(*) > 1;


SELECT
    CLIENT_ID,
    RAISON_SOCIALE

FROM TMP_DIM_CLIENT

WHERE NULLIF(TRIM(RAISON_SOCIALE), '') IS NULL;


-- ============================================================
-- 4. CONTRÔLER LE RATTACHEMENT AUX CONCESSIONS
-- ============================================================
-- Dans cette version, le rattachement doit être renseigné
-- et présent dans DIM_CONCESSION.
--
-- Doit retourner zéro ligne.
-- ============================================================

SELECT
    c.CLIENT_ID,
    c.CONCESSION_RATTACHEMENT_ID

FROM TMP_DIM_CLIENT c

WHERE c.CONCESSION_RATTACHEMENT_ID IS NULL

   OR NOT EXISTS (
       SELECT 1

       FROM AGRIDOME_MART.DIMENSIONS.DIM_CONCESSION d

       WHERE d.CONCESSION_ID
           = c.CONCESSION_RATTACHEMENT_ID
   );


-- ============================================================
-- 5. CONTRÔLER LA COUVERTURE DES FAITS
-- ============================================================
-- Prérequis : fichiers 21, 22 et 25 publiés.
--
-- Doit retourner zéro ligne.
-- CLIENT_ID absent reste autorisé uniquement dans
-- le contrôle des ventes de pièces.
-- ============================================================

SELECT
    'VENTE_MACHINE' AS DOMAINE,
    f.VENTE_ID AS CLE_FAIT,
    f.CLIENT_ID

FROM AGRIDOME_MART.VENTES.FACT_VENTES_MACHINES f

WHERE NOT EXISTS (
    SELECT 1
    FROM TMP_DIM_CLIENT c
    WHERE c.CLIENT_ID = f.CLIENT_ID
)

UNION ALL

SELECT
    'INTERVENTION',
    f.OR_ID,
    f.CLIENT_ID

FROM AGRIDOME_MART.ATELIERS.FACT_INTERVENTIONS f

WHERE NOT EXISTS (
    SELECT 1
    FROM TMP_DIM_CLIENT c
    WHERE c.CLIENT_ID = f.CLIENT_ID
)

UNION ALL

SELECT
    'VENTE_PIECE',
    f.LIGNE_ID,
    f.CLIENT_ID

FROM AGRIDOME_MART.VENTES.FACT_VENTES_PIECES f

WHERE f.CLIENT_ID IS NOT NULL

  AND NOT EXISTS (
      SELECT 1
      FROM TMP_DIM_CLIENT c
      WHERE c.CLIENT_ID = f.CLIENT_ID
  );


-- ============================================================
-- 6. BILAN AVANT PUBLICATION
-- ============================================================

SELECT
    COUNT(*) AS NOMBRE_CLIENTS,
    COUNT(DISTINCT CLIENT_ID) AS IDENTIFIANTS_DISTINCTS

FROM TMP_DIM_CLIENT;


SELECT
    FORME_JURIDIQUE,
    ORIENTATION,
    COUNT(*) AS NOMBRE_CLIENTS

FROM TMP_DIM_CLIENT

GROUP BY FORME_JURIDIQUE, ORIENTATION

ORDER BY FORME_JURIDIQUE, ORIENTATION;


-- ============================================================
-- POINT D'ARRÊT MANUEL
-- ============================================================
-- Vérifier :
--   - source non vide ;
--   - une seule ligne par CLIENT_ID ;
--   - raisons sociales renseignées ;
--   - concessions retrouvées ;
--   - clients des faits couverts.
--
-- Si un contrôle échoue :
--   corriger l'amont ou définir la sélection courante
--   avant de poursuivre.
-- ============================================================


-- ============================================================
-- 7. TABLE PERMANENTE CIBLE
-- ============================================================
-- DDL avant la transaction.
-- ============================================================

CREATE TABLE IF NOT EXISTS
    AGRIDOME_MART.DIMENSIONS.DIM_CLIENT
    LIKE TMP_DIM_CLIENT;


-- ============================================================
-- 8. PUBLICATION TRANSACTIONNELLE
-- ============================================================
-- En cas d'erreur : ROLLBACK;
-- Ne pas exécuter COMMIT après une erreur.
-- ============================================================

BEGIN TRANSACTION;


DELETE FROM AGRIDOME_MART.DIMENSIONS.DIM_CLIENT;


INSERT INTO AGRIDOME_MART.DIMENSIONS.DIM_CLIENT (
    CLIENT_ID,
    RAISON_SOCIALE,
    FORME_JURIDIQUE,
    COMMUNE,
    CODE_POSTAL,
    DEPARTEMENT,
    ORIENTATION,
    CONCESSION_RATTACHEMENT_ID,
    TRANSFORMED_AT,
    RUN_ID
)

SELECT
    CLIENT_ID,
    RAISON_SOCIALE,
    FORME_JURIDIQUE,
    COMMUNE,
    CODE_POSTAL,
    DEPARTEMENT,
    ORIENTATION,
    CONCESSION_RATTACHEMENT_ID,
    TRANSFORMED_AT,
    RUN_ID

FROM TMP_DIM_CLIENT;


-- ============================================================
-- 9. CONTRÔLES DANS LA TRANSACTION
-- ============================================================
-- ECART doit être égal à zéro.
-- ============================================================

SELECT
    (
        SELECT COUNT(*)
        FROM TMP_DIM_CLIENT
    ) AS CLIENTS_ATTENDUS,

    (
        SELECT COUNT(*)
        FROM AGRIDOME_MART.DIMENSIONS.DIM_CLIENT
    ) AS CLIENTS_MART,

    CLIENTS_ATTENDUS - CLIENTS_MART AS ECART;


-- Doit retourner zéro ligne.

SELECT
    CLIENT_ID,
    COUNT(*) AS OCCURRENCES

FROM AGRIDOME_MART.DIMENSIONS.DIM_CLIENT

GROUP BY CLIENT_ID

HAVING CLIENT_ID IS NULL
    OR COUNT(*) > 1;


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
-- 10. VENTES DE MACHINES PAR SEGMENT CLIENT
-- ============================================================
-- Segmentation selon les attributs courants du client.
-- La période utilise DATE_VENTE.
-- ============================================================

SELECT
    d.ANNEE,
    c.FORME_JURIDIQUE,
    c.ORIENTATION,

    COUNT(
        DISTINCT CASE
            WHEN f.NB_VENTES_LIVREES = 1
                THEN f.CLIENT_ID
        END
    ) AS CLIENTS_AVEC_VENTE_LIVREE,

    SUM(
        f.NB_VENTES_LIVREES
    ) AS NOMBRE_VENTES_LIVREES,

    SUM(
        f.MONTANT_VENTES_LIVREES_HT
    ) AS MONTANT_VENTES_LIVREES_HT

FROM AGRIDOME_MART.VENTES.FACT_VENTES_MACHINES f

JOIN AGRIDOME_MART.DIMENSIONS.DIM_CLIENT c
    ON f.CLIENT_ID = c.CLIENT_ID

JOIN AGRIDOME_MART.DIMENSIONS.DIM_DATE d
    ON f.DATE_VENTE = d.DATE_JOUR

GROUP BY
    d.ANNEE,
    c.FORME_JURIDIQUE,
    c.ORIENTATION

ORDER BY
    d.ANNEE,
    c.FORME_JURIDIQUE,
    c.ORIENTATION;


-- ============================================================
-- 11. PIÈCES : CLIENTS IDENTIFIÉS ET CLIENTS DE PASSAGE
-- ============================================================
-- LEFT JOIN conserve les ventes sans CLIENT_ID.
--
-- Après validation de la couverture :
--   - CLIENT_ID NULL = client non identifié ;
--   - CLIENT_ID renseigné = client présent dans la dimension.
--
-- Un éventuel client non retrouvé reste distingué,
-- plutôt que présenté comme un client de passage.
-- ============================================================

SELECT
    d.ANNEE_MOIS,

    CASE
        WHEN f.CLIENT_ID IS NULL
            THEN 'CLIENT_NON_IDENTIFIE'

        WHEN c.CLIENT_ID IS NULL
            THEN 'CLIENT_NON_RETROUVE'

        ELSE 'CLIENT_IDENTIFIE'
    END AS TYPE_IDENTIFICATION,

    SUM(
        f.NB_LIGNES
    ) AS NOMBRE_LIGNES,

    SUM(
        f.MONTANT_NET_HT
    ) AS MONTANT_NET_HT

FROM AGRIDOME_MART.VENTES.FACT_VENTES_PIECES f

LEFT JOIN AGRIDOME_MART.DIMENSIONS.DIM_CLIENT c
    ON f.CLIENT_ID = c.CLIENT_ID

JOIN AGRIDOME_MART.DIMENSIONS.DIM_DATE d
    ON f.DATE_TICKET = d.DATE_JOUR

GROUP BY
    d.ANNEE_MOIS,
    TYPE_IDENTIFICATION

ORDER BY
    d.ANNEE_MOIS,
    TYPE_IDENTIFICATION;


-- ============================================================
-- FIN DU FICHIER
-- ============================================================
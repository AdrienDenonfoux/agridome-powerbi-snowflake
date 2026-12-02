-- ============================================================
-- 08_core_clients.sql
-- ============================================================
-- Projet : AgriDôme Data Platform
--
-- Étape actuelle :
--   Diagnostic avant transformation RAW -> CORE.
--
-- Objectifs :
--   1. Vérifier les données sources.
--   2. Identifier les clients répétés.
--   3. Distinguer doublons exacts et versions différentes.
--   4. Vérifier les concessions de rattachement dans CORE.
--
-- Prérequis :
--   AGRIDOME_RAW.CLIENTS.CLIENTS
--   AGRIDOME_CORE.REFERENTIELS.CONCESSIONS
--
-- Lecture seule :
--   Aucun INSERT, UPDATE, DELETE ou CREATE.
--
-- La publication dans CORE sera ajoutée après définition
-- des règles de nettoyage et de gestion des versions.
-- ============================================================


-- ============================================================
-- 0. CONTEXTE
-- ============================================================

USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;

USE DATABASE AGRIDOME_RAW;
USE SCHEMA CLIENTS;


-- ============================================================
-- 1. VÉRIFIER LE RÉFÉRENTIEL DES CONCESSIONS
-- ============================================================

SELECT
    CONCESSION_ID,
    NOM,
    COMMUNE,
    CODE_POSTAL,
    SIEGE

FROM AGRIDOME_CORE.REFERENTIELS.CONCESSIONS

ORDER BY CONCESSION_ID;


-- ============================================================
-- 2. APERÇU DES CLIENTS BRUTS
-- ============================================================

SELECT
    CLIENT_ID,
    RAISON_SOCIALE,
    FORME_JURIDIQUE,
    SIRET,
    NOM_CONTACT,
    PRENOM_CONTACT,
    EMAIL,
    TELEPHONE,
    ADRESSE,
    CODE_POSTAL,
    COMMUNE,
    DEPARTEMENT,
    SAU_HA,
    ORIENTATION,
    DATE_CREATION_COMPTE,
    CONCESSION_RATTACHEMENT,
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER,
    LOADED_AT

FROM AGRIDOME_RAW.CLIENTS.CLIENTS

ORDER BY
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER

LIMIT 20;


-- ============================================================
-- 3. CONTRÔLER LES VOLUMES
-- ============================================================

SELECT
    COUNT(*) AS NOMBRE_LIGNES,
    COUNT(DISTINCT CLIENT_ID) AS CLIENTS_DISTINCTS,
    COUNT(DISTINCT SOURCE_FILENAME) AS NOMBRE_FICHIERS,

    COUNT_IF(
        NULLIF(TRIM(CLIENT_ID), '') IS NULL
    ) AS IDENTIFIANTS_ABSENTS

FROM AGRIDOME_RAW.CLIENTS.CLIENTS;


-- ============================================================
-- 4. IDENTIFIANTS PRÉSENTS PLUSIEURS FOIS
-- ============================================================

SELECT
    CLIENT_ID,
    COUNT(*) AS NOMBRE_OCCURRENCES

FROM AGRIDOME_RAW.CLIENTS.CLIENTS

GROUP BY CLIENT_ID

HAVING COUNT(*) > 1

ORDER BY CLIENT_ID;


-- ============================================================
-- 5. COMPARER LES COORDONNÉES DES CLIENTS RÉPÉTÉS
-- ============================================================

WITH CLIENTS_REPETES AS (
    SELECT
        CLIENT_ID

    FROM AGRIDOME_RAW.CLIENTS.CLIENTS

    GROUP BY CLIENT_ID

    HAVING COUNT(*) > 1
)
SELECT
    c.CLIENT_ID,
    c.RAISON_SOCIALE,
    c.EMAIL,
    c.TELEPHONE,
    c.DATE_CREATION_COMPTE,
    c.CONCESSION_RATTACHEMENT,
    c.SOURCE_FILENAME,
    c.SOURCE_ROW_NUMBER,
    c.LOADED_AT

FROM AGRIDOME_RAW.CLIENTS.CLIENTS c

INNER JOIN CLIENTS_REPETES d
    ON c.CLIENT_ID = d.CLIENT_ID

ORDER BY
    c.CLIENT_ID,
    c.SOURCE_FILENAME,
    c.SOURCE_ROW_NUMBER;


-- ============================================================
-- 6. REPÉRER LES DOUBLONS MÉTIER EXACTS
-- ============================================================
-- Toutes les colonnes métier sont comparées.
--
-- Les métadonnées ne participent pas à la comparaison :
-- deux copies identiques peuvent avoir des numéros de ligne
-- ou des dates de chargement différents.
-- ============================================================

SELECT
    CLIENT_ID,
    RAISON_SOCIALE,
    FORME_JURIDIQUE,
    SIRET,
    NOM_CONTACT,
    PRENOM_CONTACT,
    EMAIL,
    TELEPHONE,
    ADRESSE,
    CODE_POSTAL,
    COMMUNE,
    DEPARTEMENT,
    SAU_HA,
    ORIENTATION,
    DATE_CREATION_COMPTE,
    CONCESSION_RATTACHEMENT,

    COUNT(*) AS NOMBRE_COPIES

FROM AGRIDOME_RAW.CLIENTS.CLIENTS

GROUP BY
    CLIENT_ID,
    RAISON_SOCIALE,
    FORME_JURIDIQUE,
    SIRET,
    NOM_CONTACT,
    PRENOM_CONTACT,
    EMAIL,
    TELEPHONE,
    ADRESSE,
    CODE_POSTAL,
    COMMUNE,
    DEPARTEMENT,
    SAU_HA,
    ORIENTATION,
    DATE_CREATION_COMPTE,
    CONCESSION_RATTACHEMENT

HAVING COUNT(*) > 1

ORDER BY CLIENT_ID;


-- ============================================================
-- 7. IDENTIFIER LES CLIENTS AYANT PLUSIEURS VERSIONS MÉTIER
-- ============================================================
-- DISTINCT retire les copies métier exactes.
-- On compte ensuite les versions restantes par CLIENT_ID.
-- ============================================================

WITH VERSIONS_DISTINCTES AS (
    SELECT DISTINCT
        CLIENT_ID,
        RAISON_SOCIALE,
        FORME_JURIDIQUE,
        SIRET,
        NOM_CONTACT,
        PRENOM_CONTACT,
        EMAIL,
        TELEPHONE,
        ADRESSE,
        CODE_POSTAL,
        COMMUNE,
        DEPARTEMENT,
        SAU_HA,
        ORIENTATION,
        DATE_CREATION_COMPTE,
        CONCESSION_RATTACHEMENT

    FROM AGRIDOME_RAW.CLIENTS.CLIENTS
)
SELECT
    CLIENT_ID,
    COUNT(*) AS NOMBRE_VERSIONS_METIER

FROM VERSIONS_DISTINCTES

GROUP BY CLIENT_ID

HAVING COUNT(*) > 1

ORDER BY CLIENT_ID;


-- ============================================================
-- 8. AFFICHER LES VERSIONS MÉTIER DIFFÉRENTES
-- ============================================================
-- Les copies exactes sont retirées de cet affichage.
-- Aucun choix de version n'est effectué.
-- ============================================================

WITH VERSIONS_DISTINCTES AS (
    SELECT DISTINCT
        CLIENT_ID,
        RAISON_SOCIALE,
        FORME_JURIDIQUE,
        SIRET,
        NOM_CONTACT,
        PRENOM_CONTACT,
        EMAIL,
        TELEPHONE,
        ADRESSE,
        CODE_POSTAL,
        COMMUNE,
        DEPARTEMENT,
        SAU_HA,
        ORIENTATION,
        DATE_CREATION_COMPTE,
        CONCESSION_RATTACHEMENT

    FROM AGRIDOME_RAW.CLIENTS.CLIENTS
),
CLIENTS_MULTIVERSIONS AS (
    SELECT
        CLIENT_ID

    FROM VERSIONS_DISTINCTES

    GROUP BY CLIENT_ID

    HAVING COUNT(*) > 1
)
SELECT
    v.*

FROM VERSIONS_DISTINCTES v

INNER JOIN CLIENTS_MULTIVERSIONS m
    ON v.CLIENT_ID = m.CLIENT_ID

ORDER BY
    v.CLIENT_ID,
    v.EMAIL,
    v.TELEPHONE;


-- ============================================================
-- 9. CONCESSIONS DE RATTACHEMENT MANQUANTES
-- ============================================================

SELECT
    CLIENT_ID,
    RAISON_SOCIALE,
    COMMUNE,
    DEPARTEMENT,
    CONCESSION_RATTACHEMENT,
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER

FROM AGRIDOME_RAW.CLIENTS.CLIENTS

WHERE NULLIF(
    TRIM(CONCESSION_RATTACHEMENT),
    ''
) IS NULL

ORDER BY CLIENT_ID;


-- ============================================================
-- 10. CONCESSIONS RENSEIGNÉES MAIS INCONNUES DANS CORE
-- ============================================================
-- Les concessions manquantes sont traitées séparément.
-- ============================================================

SELECT
    c.CLIENT_ID,
    c.RAISON_SOCIALE,
    c.CONCESSION_RATTACHEMENT,
    c.SOURCE_FILENAME,
    c.SOURCE_ROW_NUMBER

FROM AGRIDOME_RAW.CLIENTS.CLIENTS c

WHERE NULLIF(
    TRIM(c.CONCESSION_RATTACHEMENT),
    ''
) IS NOT NULL

  AND NOT EXISTS (
      SELECT 1

      FROM AGRIDOME_CORE.REFERENTIELS.CONCESSIONS r

      WHERE r.CONCESSION_ID
          = UPPER(TRIM(c.CONCESSION_RATTACHEMENT))
  )

ORDER BY c.CLIENT_ID;


-- ============================================================
-- 11. RÉPARTITION DES LIGNES CLIENTS PAR CONCESSION
-- ============================================================
-- Il s'agit de lignes RAW, pas encore de clients dédoublonnés.
-- ============================================================

SELECT
    NULLIF(
        UPPER(TRIM(c.CONCESSION_RATTACHEMENT)),
        ''
    ) AS CONCESSION_RATTACHEMENT_NORMALISEE,

    r.NOM AS NOM_CONCESSION,

    COUNT(*) AS NOMBRE_LIGNES_RAW,

    COUNT(
        DISTINCT c.CLIENT_ID
    ) AS CLIENTS_DISTINCTS

FROM AGRIDOME_RAW.CLIENTS.CLIENTS c

LEFT JOIN AGRIDOME_CORE.REFERENTIELS.CONCESSIONS r
    ON UPPER(TRIM(c.CONCESSION_RATTACHEMENT))
        = r.CONCESSION_ID

GROUP BY
    NULLIF(
        UPPER(TRIM(c.CONCESSION_RATTACHEMENT)),
        ''
    ),
    r.NOM

ORDER BY CONCESSION_RATTACHEMENT_NORMALISEE;


-- ============================================================
-- FIN DU DIAGNOSTIC
-- ============================================================
-- Aucune donnée n'a été modifiée.
--
-- Avant publication dans CORE :
--   - Définir les règles de nettoyage des attributs.
--   - Retirer les doublons exacts.
--   - Définir une politique explicite pour les versions
--     différentes d'un même client.
--   - Tracer les anomalies dans AUDIT.
--
-- Ne pas utiliser DATE_CREATION_COMPTE comme date de mise à jour.
-- Ne pas considérer SOURCE_ROW_NUMBER comme une date métier.
-- ============================================================
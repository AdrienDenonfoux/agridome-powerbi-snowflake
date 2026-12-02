-- ============================================================
-- 06_qualite_ventes_pieces.sql
-- ============================================================
-- Projet : AgriDôme Data Platform
--
-- Objectifs :
--   1. Contrôler les volumes et les doublons.
--   2. Normaliser les références de pièces.
--   3. Vérifier leur présence dans le catalogue.
--   4. Contrôler les quantités et les prix.
--   5. Préparer le calcul des montants nets HT.
--
-- Prérequis :
--   AGRIDOME_RAW.VENTES.VENTES_PIECES
--   AGRIDOME_RAW.CATALOGUE.CATALOGUE_PIECES
--
-- Ce fichier contient uniquement des requêtes de lecture.
-- Aucun UPDATE, DELETE, INSERT ou CREATE.
-- Les anomalies ne sont pas encore enregistrées dans AUDIT.
-- ============================================================


-- ============================================================
-- 0. CONTEXTE D'EXÉCUTION
-- ============================================================

USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;

USE DATABASE AGRIDOME_RAW;
USE SCHEMA VENTES;


-- ============================================================
-- 1. APERÇU DES DONNÉES BRUTES
-- ============================================================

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
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER,
    LOADED_AT

FROM AGRIDOME_RAW.VENTES.VENTES_PIECES

ORDER BY
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER

LIMIT 20;


-- ============================================================
-- 2. VOLUMES GLOBAUX
-- ============================================================

SELECT
    COUNT(*) AS NOMBRE_LIGNES,
    COUNT(DISTINCT LIGNE_ID) AS IDENTIFIANTS_LIGNES_DISTINCTS,
    COUNT(DISTINCT TICKET_ID) AS NOMBRE_TICKETS,
    COUNT(DISTINCT SOURCE_FILENAME) AS NOMBRE_FICHIERS,
    COUNT_IF(
        NULLIF(TRIM(CLIENT_ID), '') IS NULL
    ) AS LIGNES_SANS_CLIENT_IDENTIFIE

FROM AGRIDOME_RAW.VENTES.VENTES_PIECES;


-- ============================================================
-- 3. VOLUMES PAR FICHIER
-- ============================================================

SELECT
    SOURCE_FILENAME,
    COUNT(*) AS NOMBRE_LIGNES,
    COUNT(DISTINCT LIGNE_ID) AS IDENTIFIANTS_LIGNES_DISTINCTS

FROM AGRIDOME_RAW.VENTES.VENTES_PIECES

GROUP BY SOURCE_FILENAME

ORDER BY SOURCE_FILENAME;


-- ============================================================
-- 4. REPÉRER LES IDENTIFIANTS DE LIGNES RÉPÉTÉS
-- ============================================================
-- Ne pas dédoublonner sur TICKET_ID :
-- un ticket peut contenir plusieurs lignes de pièces.
-- ============================================================

SELECT
    LIGNE_ID,
    COUNT(*) AS NOMBRE_OCCURRENCES,
    COUNT(DISTINCT SOURCE_FILENAME) AS NOMBRE_FICHIERS

FROM AGRIDOME_RAW.VENTES.VENTES_PIECES

GROUP BY LIGNE_ID

HAVING COUNT(*) > 1

ORDER BY LIGNE_ID;


-- ============================================================
-- 5. VÉRIFIER L'EXCLUSION DU RÉ-EXPORT V2
-- ============================================================
-- Résultat attendu si le PATTERN strict a été utilisé :
-- aucune ligne.
-- ============================================================

SELECT
    SOURCE_FILENAME,
    COUNT(*) AS NOMBRE_LIGNES

FROM AGRIDOME_RAW.VENTES.VENTES_PIECES

WHERE SOURCE_FILENAME ILIKE '%_v2.csv'

GROUP BY SOURCE_FILENAME

ORDER BY SOURCE_FILENAME;


-- ============================================================
-- 6. RÉFÉRENCES NÉCESSITANT UNE NORMALISATION
-- ============================================================

SELECT
    LIGNE_ID,
    PIECE_REF AS PIECE_REF_BRUTE,
    UPPER(TRIM(PIECE_REF)) AS PIECE_REF_NORMALISEE,
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER

FROM AGRIDOME_RAW.VENTES.VENTES_PIECES

WHERE PIECE_REF <> UPPER(TRIM(PIECE_REF))

ORDER BY LIGNE_ID;


-- ============================================================
-- 7. RÉFÉRENCES INCONNUES APRÈS NORMALISATION
-- ============================================================
-- NOT EXISTS évite de multiplier les ventes lorsque
-- plusieurs versions d'une pièce existent dans le catalogue.
-- ============================================================

SELECT
    v.LIGNE_ID,
    v.PIECE_REF AS PIECE_REF_BRUTE,
    UPPER(TRIM(v.PIECE_REF)) AS PIECE_REF_NORMALISEE,
    v.SOURCE_FILENAME,
    v.SOURCE_ROW_NUMBER

FROM AGRIDOME_RAW.VENTES.VENTES_PIECES v

WHERE NOT EXISTS (
    SELECT 1
    FROM AGRIDOME_RAW.CATALOGUE.CATALOGUE_PIECES p
    WHERE UPPER(TRIM(p.PAYLOAD:piece_ref::VARCHAR))
        = UPPER(TRIM(v.PIECE_REF))
)

ORDER BY v.LIGNE_ID;


-- ============================================================
-- 8. OBSERVER LES TYPES DE LIGNES
-- ============================================================

SELECT
    TYPE_LIGNE AS TYPE_LIGNE_BRUT,
    UPPER(TRIM(TYPE_LIGNE)) AS TYPE_LIGNE_NORMALISE,
    COUNT(*) AS NOMBRE_LIGNES

FROM AGRIDOME_RAW.VENTES.VENTES_PIECES

GROUP BY
    TYPE_LIGNE,
    UPPER(TRIM(TYPE_LIGNE))

ORDER BY TYPE_LIGNE_NORMALISE;


-- ============================================================
-- 9. QUANTITÉS NÉGATIVES SUR DES VENTES
-- ============================================================

SELECT
    LIGNE_ID,
    TYPE_LIGNE,
    QUANTITE,
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER

FROM AGRIDOME_RAW.VENTES.VENTES_PIECES

WHERE UPPER(TRIM(TYPE_LIGNE)) = 'VENTE'
  AND TRY_TO_DECIMAL(
      REPLACE(TRIM(QUANTITE), ',', '.'),
      18,
      3
  ) < 0

ORDER BY LIGNE_ID;


-- ============================================================
-- 10. QUANTITÉS POSITIVES SUR DES RETOURS
-- ============================================================

SELECT
    LIGNE_ID,
    TYPE_LIGNE,
    QUANTITE,
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER

FROM AGRIDOME_RAW.VENTES.VENTES_PIECES

WHERE UPPER(TRIM(TYPE_LIGNE)) = 'RETOUR'
  AND TRY_TO_DECIMAL(
      REPLACE(TRIM(QUANTITE), ',', '.'),
      18,
      3
  ) > 0

ORDER BY LIGNE_ID;


-- ============================================================
-- 11. QUANTITÉS AVEC VIRGULE
-- ============================================================
-- Une conversion réussie ne valide pas la quantité métier.
-- Ne pas arrondir arbitrairement une quantité fractionnaire.
-- ============================================================

SELECT
    LIGNE_ID,
    PIECE_REF,
    QUANTITE AS QUANTITE_BRUTE,

    TRY_TO_DECIMAL(
        REPLACE(TRIM(QUANTITE), ',', '.'),
        18,
        3
    ) AS QUANTITE_CONVERTIE,

    'QUANTITE_AVEC_VIRGULE_A_VERIFIER' AS ANOMALIE,

    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER

FROM AGRIDOME_RAW.VENTES.VENTES_PIECES

WHERE QUANTITE LIKE '%,%'

ORDER BY LIGNE_ID;


-- ============================================================
-- 12. QUANTITÉS ABSENTES OU NON CONVERTIBLES
-- ============================================================

SELECT
    LIGNE_ID,
    QUANTITE AS QUANTITE_BRUTE,
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER

FROM AGRIDOME_RAW.VENTES.VENTES_PIECES

WHERE TRY_TO_DECIMAL(
    REPLACE(TRIM(QUANTITE), ',', '.'),
    18,
    3
) IS NULL

ORDER BY LIGNE_ID;


-- ============================================================
-- 13. PRIX UNITAIRES À ZÉRO
-- ============================================================
-- Avertissement : signaler sans rejeter automatiquement.
-- ============================================================

SELECT
    LIGNE_ID,
    TICKET_ID,
    DATE_TICKET,
    PIECE_REF,
    TYPE_LIGNE,
    QUANTITE,
    PRIX_UNITAIRE_HT,
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER

FROM AGRIDOME_RAW.VENTES.VENTES_PIECES

WHERE TRY_TO_DECIMAL(
    TRIM(PRIX_UNITAIRE_HT),
    18,
    2
) = 0

ORDER BY LIGNE_ID;


-- ============================================================
-- 14. PRIX ABSENTS, NON CONVERTIBLES OU NÉGATIFS
-- ============================================================

WITH PRIX_TYPES AS (
    SELECT
        LIGNE_ID,
        PRIX_UNITAIRE_HT AS PRIX_BRUT,

        TRY_TO_DECIMAL(
            TRIM(PRIX_UNITAIRE_HT),
            18,
            2
        ) AS PRIX_TYPE,

        SOURCE_FILENAME,
        SOURCE_ROW_NUMBER

    FROM AGRIDOME_RAW.VENTES.VENTES_PIECES
)
SELECT *
FROM PRIX_TYPES

WHERE PRIX_TYPE IS NULL
   OR PRIX_TYPE < 0

ORDER BY LIGNE_ID;


-- ============================================================
-- 15. DATES ABSENTES OU INVALIDES
-- ============================================================

SELECT
    LIGNE_ID,
    DATE_TICKET AS DATE_TICKET_BRUTE,
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER

FROM AGRIDOME_RAW.VENTES.VENTES_PIECES

WHERE TRY_TO_DATE(
    TRIM(DATE_TICKET),
    'YYYY-MM-DD'
) IS NULL

ORDER BY LIGNE_ID;


-- ============================================================
-- 16. REMISES ABSENTES, INVALIDES OU HORS BORNES
-- ============================================================
-- Contrôle de cohérence proposé : 0 <= remise <= 100.
-- Ce n'est pas une limite commerciale spécifique à AgriDôme.
-- Une remise absente n'est pas remplacée implicitement par 0.
-- ============================================================

WITH REMISES_TYPEES AS (
    SELECT
        LIGNE_ID,
        REMISE_PCT AS REMISE_BRUTE,

        TRY_TO_DECIMAL(
            TRIM(REMISE_PCT),
            10,
            2
        ) AS REMISE_TYPEE,

        SOURCE_FILENAME,
        SOURCE_ROW_NUMBER

    FROM AGRIDOME_RAW.VENTES.VENTES_PIECES
)
SELECT *
FROM REMISES_TYPEES

WHERE REMISE_TYPEE IS NULL
   OR REMISE_TYPEE < 0
   OR REMISE_TYPEE > 100

ORDER BY LIGNE_ID;


-- ============================================================
-- 17. PRÉPARER LES MONTANTS NETS HT ET LES CONTRÔLES
-- ============================================================
-- Montant net HT :
--   quantité signée × prix unitaire × (1 - remise / 100)
--
-- Les RETOUR ont déjà une quantité négative.
-- Ne pas appliquer une deuxième inversion de signe.
--
-- PREMIERE_ANOMALIE :
--   une seule anomalie affichée par ligne, selon l'ordre du CASE.
--
-- MONTANT_NET_HT_APRES_CONTROLES :
--   NULL si une anomalie bloquante est détectée ici.
--
-- Ce résultat ne constitue pas encore une table de faits validée :
-- les doublons et les autres relations métier ne sont pas
-- résolus par cette requête.
-- ============================================================

WITH VENTES_TYPEES AS (
    SELECT
        LIGNE_ID,
        TICKET_ID,

        DATE_TICKET AS DATE_TICKET_BRUTE,

        TRY_TO_DATE(
            TRIM(DATE_TICKET),
            'YYYY-MM-DD'
        ) AS DATE_TICKET_TYPEE,

        CONCESSION_ID,
        CLIENT_ID,

        PIECE_REF AS PIECE_REF_BRUTE,
        UPPER(TRIM(PIECE_REF)) AS PIECE_REF,

        TYPE_LIGNE AS TYPE_LIGNE_BRUT,
        UPPER(TRIM(TYPE_LIGNE)) AS TYPE_LIGNE,

        QUANTITE AS QUANTITE_BRUTE,

        TRY_TO_DECIMAL(
            REPLACE(TRIM(QUANTITE), ',', '.'),
            18,
            3
        ) AS QUANTITE_TYPEE,

        PRIX_UNITAIRE_HT AS PRIX_UNITAIRE_HT_BRUT,

        TRY_TO_DECIMAL(
            TRIM(PRIX_UNITAIRE_HT),
            18,
            2
        ) AS PRIX_UNITAIRE_HT_TYPE,

        REMISE_PCT AS REMISE_PCT_BRUTE,

        TRY_TO_DECIMAL(
            TRIM(REMISE_PCT),
            10,
            2
        ) AS REMISE_PCT_TYPEE,

        CANAL,
        SOURCE_FILENAME,
        SOURCE_ROW_NUMBER,
        LOADED_AT

    FROM AGRIDOME_RAW.VENTES.VENTES_PIECES
),
CONTROLES AS (
    SELECT
        v.*,

        CASE
            WHEN DATE_TICKET_TYPEE IS NULL
                THEN 'DATE_ABSENTE_OU_INVALIDE'

            WHEN TYPE_LIGNE IS NULL
              OR TYPE_LIGNE NOT IN ('VENTE', 'RETOUR')
                THEN 'TYPE_LIGNE_INVALIDE'

            WHEN QUANTITE_TYPEE IS NULL
                THEN 'QUANTITE_ABSENTE_OU_INVALIDE'

            WHEN QUANTITE_TYPEE = 0
                THEN 'QUANTITE_NULLE'

            WHEN TYPE_LIGNE = 'VENTE'
             AND QUANTITE_TYPEE < 0
                THEN 'QUANTITE_NEGATIVE_SUR_VENTE'

            WHEN TYPE_LIGNE = 'RETOUR'
             AND QUANTITE_TYPEE > 0
                THEN 'QUANTITE_POSITIVE_SUR_RETOUR'

            WHEN QUANTITE_TYPEE <> TRUNC(QUANTITE_TYPEE)
                THEN 'QUANTITE_FRACTIONNAIRE_A_VERIFIER'

            WHEN PRIX_UNITAIRE_HT_TYPE IS NULL
              OR PRIX_UNITAIRE_HT_TYPE < 0
                THEN 'PRIX_ABSENT_OU_INVALIDE'

            WHEN REMISE_PCT_TYPEE IS NULL
              OR REMISE_PCT_TYPEE < 0
              OR REMISE_PCT_TYPEE > 100
                THEN 'REMISE_ABSENTE_OU_INVALIDE'

            WHEN NOT EXISTS (
                SELECT 1
                FROM AGRIDOME_RAW.CATALOGUE.CATALOGUE_PIECES p
                WHERE UPPER(TRIM(p.PAYLOAD:piece_ref::VARCHAR))
                    = v.PIECE_REF
            )
                THEN 'PIECE_INCONNUE'

            ELSE NULL
        END AS PREMIERE_ANOMALIE,

        CASE
            WHEN PRIX_UNITAIRE_HT_TYPE = 0
                THEN 'PRIX_ZERO_A_JUSTIFIER'
            ELSE NULL
        END AS AVERTISSEMENT

    FROM VENTES_TYPEES v
)
SELECT
    *,

    ROUND(
        QUANTITE_TYPEE
        * PRIX_UNITAIRE_HT_TYPE
        * (1 - REMISE_PCT_TYPEE / 100.0),
        2
    ) AS MONTANT_NET_HT_CALCULE,

    CASE
        WHEN PREMIERE_ANOMALIE IS NULL THEN
            ROUND(
                QUANTITE_TYPEE
                * PRIX_UNITAIRE_HT_TYPE
                * (1 - REMISE_PCT_TYPEE / 100.0),
                2
            )
        ELSE NULL
    END AS MONTANT_NET_HT_APRES_CONTROLES

FROM CONTROLES

ORDER BY
    DATE_TICKET_TYPEE,
    LIGNE_ID;
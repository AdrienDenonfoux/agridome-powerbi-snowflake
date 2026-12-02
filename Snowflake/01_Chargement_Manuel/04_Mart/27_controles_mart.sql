-- ============================================================
-- 27_controles_mart.sql
-- ============================================================
-- OBJECTIF
--   Contrôler transversalement le modèle MART.
--
-- PÉRIMÈTRE
--   7 dimensions
--   4 tables de faits
--
-- CONTRÔLES
--   Volumes non nuls.
--   Clés absentes ou répétées.
--   Relations vers les dimensions.
--   Rapprochement des volumes et principaux totaux avec CORE.
--
-- IMPORTANT
--   Aucune modification des tables métier.
--   Aucune écriture dans AUDIT.
--   Tables temporaires de diagnostic uniquement.
--   Même session pour toutes les sections.
--
-- Exécuter après COMMIT des publications précédentes.
-- Ne pas reconstruire CORE ou MART pendant le contrôle.
-- ============================================================


-- ============================================================
-- 0. CONTEXTE
-- ============================================================

USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;

USE DATABASE AGRIDOME_MART;
USE SCHEMA DIMENSIONS;


-- ============================================================
-- 1. INVENTORIER LES CLÉS DU MODÈLE
-- ============================================================
-- CLE_2 sert uniquement à la clé composée de la télémétrie.
-- Pour les autres tables, elle vaut une chaîne vide.
--
-- Les dates sont représentées au format ISO pour permettre
-- leur comparaison avec les relations préparées ensuite.
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_MART_CLES AS

SELECT
    'DIM_DATE' AS OBJET,
    TO_CHAR(DATE_JOUR, 'YYYY-MM-DD') AS CLE_1,
    ''::VARCHAR AS CLE_2
FROM AGRIDOME_MART.DIMENSIONS.DIM_DATE

UNION ALL

SELECT 'DIM_CLIENT', CLIENT_ID, ''
FROM AGRIDOME_MART.DIMENSIONS.DIM_CLIENT

UNION ALL

SELECT 'DIM_EMPLOYE', EMPLOYE_ID, ''
FROM AGRIDOME_MART.DIMENSIONS.DIM_EMPLOYE

UNION ALL

SELECT 'DIM_CONCESSION', CONCESSION_ID, ''
FROM AGRIDOME_MART.DIMENSIONS.DIM_CONCESSION

UNION ALL

SELECT 'DIM_MACHINE', NUMERO_SERIE, ''
FROM AGRIDOME_MART.DIMENSIONS.DIM_MACHINE

UNION ALL

SELECT 'DIM_MODELE', MODELE_ID, ''
FROM AGRIDOME_MART.DIMENSIONS.DIM_MODELE

UNION ALL

SELECT 'DIM_PIECE', PIECE_REF, ''
FROM AGRIDOME_MART.DIMENSIONS.DIM_PIECE

UNION ALL

SELECT 'FACT_VENTES_MACHINES', VENTE_ID, ''
FROM AGRIDOME_MART.VENTES.FACT_VENTES_MACHINES

UNION ALL

SELECT 'FACT_VENTES_PIECES', LIGNE_ID, ''
FROM AGRIDOME_MART.VENTES.FACT_VENTES_PIECES

UNION ALL

SELECT 'FACT_INTERVENTIONS', OR_ID, ''
FROM AGRIDOME_MART.ATELIERS.FACT_INTERVENTIONS

UNION ALL

SELECT
    'FACT_TELEMETRIE_JOUR',
    NUMERO_SERIE,
    TO_CHAR(DATE_JOUR_UTC, 'YYYY-MM-DD')
FROM AGRIDOME_MART.TELEMETRIE.FACT_TELEMETRIE_JOUR;


-- ============================================================
-- 2. VOLUMES
-- ============================================================
-- Pour le jeu complet, aucune table ne doit être vide.
-- La liste explicite permet aussi de détecter les tables vides.
-- ============================================================

WITH OBJETS AS (
    SELECT COLUMN1::VARCHAR AS OBJET

    FROM VALUES
        ('DIM_DATE'),
        ('DIM_CLIENT'),
        ('DIM_EMPLOYE'),
        ('DIM_CONCESSION'),
        ('DIM_MACHINE'),
        ('DIM_MODELE'),
        ('DIM_PIECE'),
        ('FACT_VENTES_MACHINES'),
        ('FACT_VENTES_PIECES'),
        ('FACT_INTERVENTIONS'),
        ('FACT_TELEMETRIE_JOUR')
)

SELECT
    o.OBJET,
    COUNT(c.OBJET) AS NOMBRE_LIGNES,

    IFF(
        COUNT(c.OBJET) > 0,
        'OK',
        'TABLE_VIDE'
    ) AS STATUT

FROM OBJETS o

LEFT JOIN TMP_MART_CLES c
    ON o.OBJET = c.OBJET

GROUP BY o.OBJET

ORDER BY o.OBJET;


-- ============================================================
-- 3. CLÉS ABSENTES OU RÉPÉTÉES
-- ============================================================
-- Doit retourner zéro ligne.
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_MART_ANOMALIES_CLES AS

SELECT
    OBJET,
    CLE_1,
    CLE_2,
    COUNT(*) AS OCCURRENCES

FROM TMP_MART_CLES

GROUP BY OBJET, CLE_1, CLE_2

HAVING NULLIF(TRIM(CLE_1), '') IS NULL
    OR CLE_2 IS NULL
    OR (
        OBJET = 'FACT_TELEMETRIE_JOUR'
        AND NULLIF(TRIM(CLE_2), '') IS NULL
    )
    OR COUNT(*) > 1;


SELECT *
FROM TMP_MART_ANOMALIES_CLES
ORDER BY OBJET, CLE_1, CLE_2;


-- ============================================================
-- 4. INVENTORIER LES RELATIONS
-- ============================================================
-- Les lignes sont conservées individuellement :
-- une référence absente peut concerner plusieurs faits.
--
-- CLIENT_ID NULL est autorisé pour les ventes de pièces.
-- DATE_CLOTURE NULL est autorisée pour les interventions.
--
-- Pas de lien obligatoire vente machine -> DIM_MACHINE :
-- les commandes et annulations peuvent ne pas être au parc.
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_MART_RELATIONS AS

-- Ventes machines

SELECT
    'VENTE_MACHINE_DATE' AS RELATION,
    VENTE_ID AS CLE_SOURCE,
    'DIM_DATE' AS OBJET_PARENT,
    TO_CHAR(DATE_VENTE, 'YYYY-MM-DD') AS CLE_PARENT
FROM AGRIDOME_MART.VENTES.FACT_VENTES_MACHINES

UNION ALL

SELECT 'VENTE_MACHINE_CONCESSION', VENTE_ID,
       'DIM_CONCESSION', CONCESSION_ID
FROM AGRIDOME_MART.VENTES.FACT_VENTES_MACHINES

UNION ALL

SELECT 'VENTE_MACHINE_MODELE', VENTE_ID,
       'DIM_MODELE', MODELE_ID
FROM AGRIDOME_MART.VENTES.FACT_VENTES_MACHINES

UNION ALL

SELECT 'VENTE_MACHINE_CLIENT', VENTE_ID,
       'DIM_CLIENT', CLIENT_ID
FROM AGRIDOME_MART.VENTES.FACT_VENTES_MACHINES

UNION ALL

SELECT 'VENTE_MACHINE_VENDEUR', VENTE_ID,
       'DIM_EMPLOYE', VENDEUR_ID
FROM AGRIDOME_MART.VENTES.FACT_VENTES_MACHINES

-- Ventes pièces

UNION ALL

SELECT 'VENTE_PIECE_DATE', LIGNE_ID,
       'DIM_DATE', TO_CHAR(DATE_TICKET, 'YYYY-MM-DD')
FROM AGRIDOME_MART.VENTES.FACT_VENTES_PIECES

UNION ALL

SELECT 'VENTE_PIECE_CONCESSION', LIGNE_ID,
       'DIM_CONCESSION', CONCESSION_ID
FROM AGRIDOME_MART.VENTES.FACT_VENTES_PIECES

UNION ALL

SELECT 'VENTE_PIECE_REFERENCE', LIGNE_ID,
       'DIM_PIECE', PIECE_REF
FROM AGRIDOME_MART.VENTES.FACT_VENTES_PIECES

UNION ALL

SELECT 'VENTE_PIECE_CLIENT', LIGNE_ID,
       'DIM_CLIENT', CLIENT_ID
FROM AGRIDOME_MART.VENTES.FACT_VENTES_PIECES
WHERE CLIENT_ID IS NOT NULL

-- Interventions

UNION ALL

SELECT 'INTERVENTION_OUVERTURE', OR_ID,
       'DIM_DATE', TO_CHAR(DATE_OUVERTURE, 'YYYY-MM-DD')
FROM AGRIDOME_MART.ATELIERS.FACT_INTERVENTIONS

UNION ALL

SELECT 'INTERVENTION_CLOTURE', OR_ID,
       'DIM_DATE', TO_CHAR(DATE_CLOTURE, 'YYYY-MM-DD')
FROM AGRIDOME_MART.ATELIERS.FACT_INTERVENTIONS
WHERE DATE_CLOTURE IS NOT NULL

UNION ALL

SELECT 'INTERVENTION_MACHINE', OR_ID,
       'DIM_MACHINE', NUMERO_SERIE
FROM AGRIDOME_MART.ATELIERS.FACT_INTERVENTIONS

UNION ALL

SELECT 'INTERVENTION_CONCESSION', OR_ID,
       'DIM_CONCESSION', CONCESSION_ID
FROM AGRIDOME_MART.ATELIERS.FACT_INTERVENTIONS

UNION ALL

SELECT 'INTERVENTION_CLIENT', OR_ID,
       'DIM_CLIENT', CLIENT_ID
FROM AGRIDOME_MART.ATELIERS.FACT_INTERVENTIONS

UNION ALL

SELECT 'INTERVENTION_TECHNICIEN', OR_ID,
       'DIM_EMPLOYE', TECHNICIEN_ID
FROM AGRIDOME_MART.ATELIERS.FACT_INTERVENTIONS

-- Télémétrie

UNION ALL

SELECT
    'TELEMETRIE_DATE',
    CONCAT(
        NUMERO_SERIE, ' / ',
        TO_CHAR(DATE_JOUR_UTC, 'YYYY-MM-DD')
    ),
    'DIM_DATE',
    TO_CHAR(DATE_JOUR_UTC, 'YYYY-MM-DD')
FROM AGRIDOME_MART.TELEMETRIE.FACT_TELEMETRIE_JOUR

UNION ALL

SELECT
    'TELEMETRIE_MACHINE',
    CONCAT(
        NUMERO_SERIE, ' / ',
        TO_CHAR(DATE_JOUR_UTC, 'YYYY-MM-DD')
    ),
    'DIM_MACHINE',
    NUMERO_SERIE
FROM AGRIDOME_MART.TELEMETRIE.FACT_TELEMETRIE_JOUR

-- Relations entre dimensions

UNION ALL

SELECT 'MACHINE_MODELE', NUMERO_SERIE,
       'DIM_MODELE', MODELE_ID
FROM AGRIDOME_MART.DIMENSIONS.DIM_MACHINE

UNION ALL

SELECT 'MACHINE_CONCESSION', NUMERO_SERIE,
       'DIM_CONCESSION', CONCESSION_ID
FROM AGRIDOME_MART.DIMENSIONS.DIM_MACHINE

UNION ALL

SELECT 'MACHINE_CLIENT', NUMERO_SERIE,
       'DIM_CLIENT', CLIENT_ID
FROM AGRIDOME_MART.DIMENSIONS.DIM_MACHINE

UNION ALL

SELECT 'EMPLOYE_CONCESSION', EMPLOYE_ID,
       'DIM_CONCESSION', CONCESSION_ID
FROM AGRIDOME_MART.DIMENSIONS.DIM_EMPLOYE

UNION ALL

SELECT 'CLIENT_CONCESSION', CLIENT_ID,
       'DIM_CONCESSION', CONCESSION_RATTACHEMENT_ID
FROM AGRIDOME_MART.DIMENSIONS.DIM_CLIENT;


-- ============================================================
-- 5. RECHERCHER LES RELATIONS MANQUANTES
-- ============================================================
-- Doit retourner zéro ligne.
-- EXISTS évite de multiplier les résultats si une dimension
-- contient des doublons, déjà détectés à la section 3.
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_MART_ORPHELINS AS

SELECT
    r.RELATION,
    r.CLE_SOURCE,
    r.OBJET_PARENT,
    r.CLE_PARENT

FROM TMP_MART_RELATIONS r

WHERE NOT EXISTS (
    SELECT 1

    FROM TMP_MART_CLES c

    WHERE c.OBJET = r.OBJET_PARENT
      AND c.CLE_1 = r.CLE_PARENT
      AND c.CLE_2 = ''
);


SELECT *
FROM TMP_MART_ORPHELINS
ORDER BY RELATION, CLE_SOURCE;


-- ============================================================
-- 6. RAPPROCHER CORE ET MART
-- ============================================================
-- Comparaison des volumes et principaux totaux.
--
-- Les deux côtés utilisent les mêmes conventions :
--   - prix de vente machines conservé, tous statuts ;
--   - net pièces arrondi à la ligne ;
--   - valorisation MO arrondie par OR ;
--   - télémétrie comparée au nombre de messages représentés.
--
-- Ces contrôles globaux ne remplacent pas un contrôle exhaustif
-- de chaque attribut de chaque ligne.
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_MART_RAPPROCHEMENTS AS

SELECT
    'VENTES_MACHINES' AS DOMAINE,
    'NOMBRE_LIGNES' AS INDICATEUR,

    (SELECT COUNT(*)
     FROM AGRIDOME_CORE.VENTES.VENTES_MACHINES)
        AS VALEUR_CORE,

    (SELECT COUNT(*)
     FROM AGRIDOME_MART.VENTES.FACT_VENTES_MACHINES)
        AS VALEUR_MART

UNION ALL

SELECT
    'VENTES_MACHINES',
    'TOTAL_PRIX_VENTE_HT',

    (SELECT COALESCE(SUM(PRIX_VENTE_HT), 0)
     FROM AGRIDOME_CORE.VENTES.VENTES_MACHINES),

    (SELECT COALESCE(SUM(PRIX_VENTE_HT), 0)
     FROM AGRIDOME_MART.VENTES.FACT_VENTES_MACHINES)

UNION ALL

SELECT
    'VENTES_PIECES',
    'NOMBRE_LIGNES',

    (SELECT COUNT(*)
     FROM AGRIDOME_CORE.VENTES.VENTES_PIECES),

    (SELECT COUNT(*)
     FROM AGRIDOME_MART.VENTES.FACT_VENTES_PIECES)

UNION ALL

SELECT
    'VENTES_PIECES',
    'TOTAL_QUANTITE_SIGNEE',

    (SELECT COALESCE(SUM(QUANTITE), 0)
     FROM AGRIDOME_CORE.VENTES.VENTES_PIECES),

    (SELECT COALESCE(SUM(QUANTITE), 0)
     FROM AGRIDOME_MART.VENTES.FACT_VENTES_PIECES)

UNION ALL

SELECT
    'VENTES_PIECES',
    'TOTAL_NET_HT',

    (
        SELECT COALESCE(
            SUM(
                ROUND(
                    QUANTITE * PRIX_UNITAIRE_HT
                    * (1 - REMISE_PCT / 100.0),
                    2
                )
            ),
            0
        )
        FROM AGRIDOME_CORE.VENTES.VENTES_PIECES
    ),

    (SELECT COALESCE(SUM(MONTANT_NET_HT), 0)
     FROM AGRIDOME_MART.VENTES.FACT_VENTES_PIECES)

UNION ALL

SELECT
    'INTERVENTIONS',
    'NOMBRE_LIGNES',

    (SELECT COUNT(*)
     FROM AGRIDOME_CORE.ATELIERS.ORDRES_REPARATION),

    (SELECT COUNT(*)
     FROM AGRIDOME_MART.ATELIERS.FACT_INTERVENTIONS)

UNION ALL

SELECT
    'INTERVENTIONS',
    'TOTAL_HEURES_MO',

    (SELECT COALESCE(SUM(TEMPS_MO_H), 0)
     FROM AGRIDOME_CORE.ATELIERS.ORDRES_REPARATION),

    (SELECT COALESCE(SUM(TEMPS_MO_H), 0)
     FROM AGRIDOME_MART.ATELIERS.FACT_INTERVENTIONS)

UNION ALL

SELECT
    'INTERVENTIONS',
    'TOTAL_VALORISATION_HT',

    (
        SELECT COALESCE(
            SUM(
                ROUND(TEMPS_MO_H * TAUX_HORAIRE_HT, 2)
                + MONTANT_PIECES_HT
            ),
            0
        )
        FROM AGRIDOME_CORE.ATELIERS.ORDRES_REPARATION
    ),

    (SELECT COALESCE(SUM(VALORISATION_TOTALE_HT), 0)
     FROM AGRIDOME_MART.ATELIERS.FACT_INTERVENTIONS)

UNION ALL

SELECT
    'TELEMETRIE',
    'NOMBRE_MESSAGES_REPRESENTES',

    (SELECT COUNT(*)
     FROM AGRIDOME_CORE.TELEMETRIE.MESSAGES),

    (SELECT COALESCE(SUM(NB_MESSAGES), 0)
     FROM AGRIDOME_MART.TELEMETRIE.FACT_TELEMETRIE_JOUR)

UNION ALL

SELECT
    'TELEMETRIE',
    'NOMBRE_TEMPERATURES_DISPONIBLES',

    (SELECT COUNT(TEMP_LIQUIDE_C)
     FROM AGRIDOME_CORE.TELEMETRIE.MESSAGES),

    (SELECT COALESCE(SUM(NB_MESURES_TEMPERATURE), 0)
     FROM AGRIDOME_MART.TELEMETRIE.FACT_TELEMETRIE_JOUR)

UNION ALL

SELECT
    'TELEMETRIE',
    'SOMME_TEMPERATURES',

    (SELECT COALESCE(SUM(TEMP_LIQUIDE_C), 0)
     FROM AGRIDOME_CORE.TELEMETRIE.MESSAGES),

    (SELECT COALESCE(SUM(SOMME_TEMP_LIQUIDE_C), 0)
     FROM AGRIDOME_MART.TELEMETRIE.FACT_TELEMETRIE_JOUR);


-- Tous les écarts doivent être égaux à zéro.

SELECT
    DOMAINE,
    INDICATEUR,
    VALEUR_CORE,
    VALEUR_MART,
    VALEUR_CORE - VALEUR_MART AS ECART,

    IFF(
        VALEUR_CORE = VALEUR_MART,
        'OK',
        'ECART_A_EXAMINER'
    ) AS STATUT

FROM TMP_MART_RAPPROCHEMENTS

ORDER BY DOMAINE, INDICATEUR;


-- ============================================================
-- 7. BILAN SYNTHÉTIQUE
-- ============================================================
-- Les trois nombres doivent être égaux à zéro.
--
-- Ce bilan ne remplace pas la vérification des volumes
-- non nuls de la section 2.
-- ============================================================

SELECT
    (
        SELECT COUNT(*)
        FROM TMP_MART_ANOMALIES_CLES
    ) AS GROUPES_DE_CLES_EN_ANOMALIE,

    (
        SELECT COUNT(*)
        FROM TMP_MART_ORPHELINS
    ) AS RELATIONS_MANQUANTES,

    (
        SELECT COUNT(*)
        FROM TMP_MART_RAPPROCHEMENTS
        WHERE VALEUR_CORE <> VALEUR_MART
           OR VALEUR_CORE IS NULL
           OR VALEUR_MART IS NULL
    ) AS RAPPROCHEMENTS_EN_ECART;


-- ============================================================
-- 8. DIAGNOSTIC DES DEUX CLIENTS CORRIGÉS
-- ============================================================
-- Vérifier la propagation du correctif :
--   CLI00233 -> C04
--   CLI00311 -> C01
-- ============================================================

SELECT
    c.CLIENT_ID,
    c.RAISON_SOCIALE,
    c.COMMUNE,
    c.CONCESSION_RATTACHEMENT AS CONCESSION_CORE,
    d.CONCESSION_RATTACHEMENT_ID AS CONCESSION_MART

FROM AGRIDOME_CORE.CLIENTS.CLIENTS c

LEFT JOIN AGRIDOME_MART.DIMENSIONS.DIM_CLIENT d
    ON c.CLIENT_ID = d.CLIENT_ID

WHERE c.CLIENT_ID IN ('CLI00233', 'CLI00311')

ORDER BY c.CLIENT_ID;


-- ============================================================
-- FIN DU FICHIER
-- ============================================================
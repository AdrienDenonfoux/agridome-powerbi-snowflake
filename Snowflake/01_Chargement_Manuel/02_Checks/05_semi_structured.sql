-- ============================================================
-- Projet : AgriDôme Data Platform
-- Script : 05_semi_structured.sql
--
-- Objectifs :
--   - Lire les propriétés d'un objet JSON et PARQUET.
--   - Explorer les objets imbriqués.
--   - Déplier les tableaux avec LATERAL FLATTEN.
--   - Détecter les anomalies de types et de valeurs.
--   - Tester les conversions sans modifier RAW.
--   - Sélectionner la version récente d'un modèle.
--   - Rapprocher le catalogue des ventes.
--
-- Prérequis :
--   - Catalogue JSON et PARQUET chargé dans :
--     AGRIDOME_RAW.CATALOGUE.CATALOGUE_MACHINES
--     AGRIDOME_RAW.CATALOGUE.CATALOGUE_PIECES
--   - Colonne JSON, PARQUET : PAYLOAD, de type VARIANT.
--   - Ventes chargées dans :
--     AGRIDOME_RAW.VENTES.VENTES_MACHINES
--
-- Ce script ne crée, ne modifie et ne supprime aucune donnée.
-- ============================================================


-- ============================================================
-- 0. CONTEXTE DE TRAVAIL
-- ============================================================

USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;

USE DATABASE AGRIDOME_RAW;
USE SCHEMA CATALOGUE;


-- ============================================================
-- 1. CONSULTER LES OBJETS JSON, PARQUET BRUTS
-- ============================================================

SELECT
    PAYLOAD,
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER,
    LOADED_AT
FROM AGRIDOME_RAW.CATALOGUE.CATALOGUE_MACHINES
ORDER BY SOURCE_FILENAME, SOURCE_ROW_NUMBER
LIMIT 5;


-- ============================================================
-- 2. CONTRÔLER LE VOLUME
-- Distinguer le nombre d'objets du nombre de modèles distincts.
-- ============================================================

SELECT
    COUNT(*) AS NOMBRE_OBJETS,
    COUNT(DISTINCT PAYLOAD:modele_id::VARCHAR)
        AS NOMBRE_MODELES_DISTINCTS
FROM AGRIDOME_RAW.CATALOGUE.CATALOGUE_MACHINES;


-- ============================================================
-- 3. LIRE LES PROPRIÉTÉS PRINCIPALES
-- Les noms des propriétés JSON sont sensibles à la casse.
-- ============================================================

SELECT
    PAYLOAD:modele_id::VARCHAR AS MODELE_ID,
    PAYLOAD:marque::VARCHAR AS MARQUE,
    PAYLOAD:modele::VARCHAR AS MODELE,
    PAYLOAD:gamme::VARCHAR AS GAMME,
    PAYLOAD:categorie::VARCHAR AS CATEGORIE,
    PAYLOAD:sous_categorie::VARCHAR AS SOUS_CATEGORIE,
    PAYLOAD:distribution::VARCHAR AS DISTRIBUTION,
    PAYLOAD:prix_catalogue_ht AS PRIX_CATALOGUE_BRUT,
    PAYLOAD:connecte AS CONNECTE_BRUT,
    PAYLOAD:date_maj::VARCHAR AS DATE_MAJ_BRUTE
FROM AGRIDOME_RAW.CATALOGUE.CATALOGUE_MACHINES
ORDER BY MODELE_ID;


-- ============================================================
-- 4. LIRE L'OBJET IMBRIQUÉ SPECS
-- ============================================================

SELECT
    PAYLOAD:modele_id::VARCHAR AS MODELE_ID,
    PAYLOAD:specs AS SPECS_COMPLETES,
    PAYLOAD:specs:puissance_ch AS PUISSANCE_BRUTE,
    PAYLOAD:specs:transmission::VARCHAR AS TRANSMISSION,
    PAYLOAD:specs:poids_kg AS POIDS_BRUT,
    PAYLOAD:specs:norme_moteur::VARCHAR AS NORME_MOTEUR
FROM AGRIDOME_RAW.CATALOGUE.CATALOGUE_MACHINES
ORDER BY MODELE_ID;


-- ============================================================
-- 5. DÉPLIER LE TABLEAU OPTIONS
-- Une ligne de résultat par option.
-- Les modèles sans tableau valide ne sont pas dépliés ici.
-- ============================================================

SELECT
    c.PAYLOAD:modele_id::VARCHAR AS MODELE_ID,
    o.INDEX AS POSITION_OPTION,
    o.VALUE:code::VARCHAR AS CODE_OPTION,
    o.VALUE:libelle::VARCHAR AS LIBELLE_OPTION,
    o.VALUE:prix_ht AS PRIX_OPTION_BRUT
FROM AGRIDOME_RAW.CATALOGUE.CATALOGUE_MACHINES c,
LATERAL FLATTEN(
    INPUT => CASE
        WHEN IS_ARRAY(c.PAYLOAD:options)
            THEN c.PAYLOAD:options
        ELSE PARSE_JSON('[]')
    END
) o
ORDER BY MODELE_ID, POSITION_OPTION;


-- ============================================================
-- 6. EXAMINER LES TYPES JSON
-- ============================================================

SELECT
    PAYLOAD:modele_id::VARCHAR AS MODELE_ID,

    PAYLOAD:prix_catalogue_ht AS PRIX_BRUT,
    TYPEOF(PAYLOAD:prix_catalogue_ht) AS TYPE_PRIX,

    PAYLOAD:specs:puissance_ch AS PUISSANCE_BRUTE,
    TYPEOF(PAYLOAD:specs:puissance_ch) AS TYPE_PUISSANCE,

    TYPEOF(PAYLOAD:options) AS TYPE_OPTIONS

FROM AGRIDOME_RAW.CATALOGUE.CATALOGUE_MACHINES
ORDER BY MODELE_ID;


-- ============================================================
-- 7. TESTER LE NETTOYAGE DES PRIX ET DES PUISSANCES
--
-- Règles ciblées pour ce catalogue :
--   - Prix : retirer les espaces et le symbole euro.
--   - Puissance : retirer le suffixe "ch".
--
-- Une conversion impossible retourne NULL.
-- Aucun changement n'est enregistré dans RAW.
-- ============================================================

SELECT
    PAYLOAD:modele_id::VARCHAR AS MODELE_ID,

    PAYLOAD:prix_catalogue_ht::VARCHAR AS PRIX_BRUT,

    TRY_TO_DECIMAL(
        REGEXP_REPLACE(
            PAYLOAD:prix_catalogue_ht::VARCHAR,
            '[[:space:]€]',
            ''
        ),
        18,
        2
    ) AS PRIX_CATALOGUE_HT,

    PAYLOAD:specs:puissance_ch::VARCHAR AS PUISSANCE_BRUTE,

    TRY_TO_DECIMAL(
        REGEXP_REPLACE(
            LOWER(PAYLOAD:specs:puissance_ch::VARCHAR),
            '[[:space:]]*ch$',
            ''
        ),
        10,
        2
    ) AS PUISSANCE_CH

FROM AGRIDOME_RAW.CATALOGUE.CATALOGUE_MACHINES
ORDER BY MODELE_ID;


-- ============================================================
-- 8. REPÉRER LES MARQUES MANQUANTES
-- Distinguer :
--   - propriété absente ;
--   - null JSON ;
--   - chaîne vide.
-- ============================================================

SELECT
    PAYLOAD:modele_id::VARCHAR AS MODELE_ID,
    PAYLOAD:marque AS MARQUE_BRUTE,

    CASE
        WHEN PAYLOAD:marque IS NULL
            THEN 'PROPRIETE_ABSENTE'
        WHEN IS_NULL_VALUE(PAYLOAD:marque)
            THEN 'NULL_JSON'
        WHEN TRIM(PAYLOAD:marque::VARCHAR) = ''
            THEN 'CHAINE_VIDE'
    END AS TYPE_ANOMALIE,

    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER

FROM AGRIDOME_RAW.CATALOGUE.CATALOGUE_MACHINES

WHERE PAYLOAD:marque IS NULL
   OR IS_NULL_VALUE(PAYLOAD:marque)
   OR TRIM(PAYLOAD:marque::VARCHAR) = '';


-- ============================================================
-- 9. REPÉRER LES OPTIONS QUI NE SONT PAS UN TABLEAU
-- ============================================================

SELECT
    PAYLOAD:modele_id::VARCHAR AS MODELE_ID,
    TYPEOF(PAYLOAD:options) AS TYPE_OPTIONS,
    PAYLOAD:options AS OPTIONS_BRUTES,
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER
FROM AGRIDOME_RAW.CATALOGUE.CATALOGUE_MACHINES
WHERE NOT COALESCE(IS_ARRAY(PAYLOAD:options), FALSE)
ORDER BY MODELE_ID;


-- ============================================================
-- 10. REPÉRER LES IDENTIFIANTS DE MODÈLES RÉPÉTÉS
-- ============================================================

SELECT
    PAYLOAD:modele_id::VARCHAR AS MODELE_ID,
    COUNT(*) AS NOMBRE_OCCURRENCES
FROM AGRIDOME_RAW.CATALOGUE.CATALOGUE_MACHINES
GROUP BY 1
HAVING COUNT(*) > 1
ORDER BY MODELE_ID;


-- ============================================================
-- 11. AFFICHER LES VERSIONS DES MODÈLES RÉPÉTÉS
-- ============================================================

WITH MODELES_REPETES AS (
    SELECT
        PAYLOAD:modele_id::VARCHAR AS MODELE_ID
    FROM AGRIDOME_RAW.CATALOGUE.CATALOGUE_MACHINES
    GROUP BY 1
    HAVING COUNT(*) > 1
)
SELECT
    c.PAYLOAD:modele_id::VARCHAR AS MODELE_ID,
    c.PAYLOAD:prix_catalogue_ht AS PRIX_BRUT,
    c.PAYLOAD:date_maj::VARCHAR AS DATE_MAJ_BRUTE,
    c.SOURCE_FILENAME,
    c.SOURCE_ROW_NUMBER
FROM AGRIDOME_RAW.CATALOGUE.CATALOGUE_MACHINES c
INNER JOIN MODELES_REPETES d
    ON c.PAYLOAD:modele_id::VARCHAR = d.MODELE_ID
ORDER BY
    MODELE_ID,
    DATE_MAJ_BRUTE;


-- ============================================================
-- 12. SÉLECTIONNER LA VERSION RÉCENTE DE CHAQUE MODÈLE
--
-- Le tri métier repose sur DATE_MAJ.
-- Les métadonnées départagent les égalités.
-- Rien n'est supprimé de RAW.
-- ============================================================

SELECT
    PAYLOAD:modele_id::VARCHAR AS MODELE_ID,
    PAYLOAD:marque::VARCHAR AS MARQUE,
    PAYLOAD:modele::VARCHAR AS MODELE,
    PAYLOAD:prix_catalogue_ht AS PRIX_BRUT,

    TRY_TO_DATE(
        PAYLOAD:date_maj::VARCHAR,
        'YYYY-MM-DD'
    ) AS DATE_MAJ,

    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER

FROM AGRIDOME_RAW.CATALOGUE.CATALOGUE_MACHINES

QUALIFY ROW_NUMBER() OVER (
    PARTITION BY PAYLOAD:modele_id::VARCHAR
    ORDER BY
        TRY_TO_DATE(
            PAYLOAD:date_maj::VARCHAR,
            'YYYY-MM-DD'
        ) DESC NULLS LAST,
        SOURCE_FILENAME,
        SOURCE_ROW_NUMBER
) = 1;


-- ============================================================
-- 13. CONTRÔLER LES PRIX DES OPTIONS
-- Signaler les prix absents, non convertibles ou non positifs.
-- ============================================================

WITH OPTIONS_TYPEES AS (
    SELECT
        c.PAYLOAD:modele_id::VARCHAR AS MODELE_ID,
        o.VALUE:code::VARCHAR AS CODE_OPTION,
        o.VALUE:libelle::VARCHAR AS LIBELLE_OPTION,
        o.VALUE:prix_ht AS PRIX_BRUT,

        TRY_TO_DECIMAL(
            o.VALUE:prix_ht::VARCHAR,
            18,
            2
        ) AS PRIX_HT,

        c.SOURCE_FILENAME,
        c.SOURCE_ROW_NUMBER

    FROM AGRIDOME_RAW.CATALOGUE.CATALOGUE_MACHINES c,
    LATERAL FLATTEN(
        INPUT => CASE
            WHEN IS_ARRAY(c.PAYLOAD:options)
                THEN c.PAYLOAD:options
            ELSE PARSE_JSON('[]')
        END
    ) o
)
SELECT *
FROM OPTIONS_TYPEES
WHERE PRIX_HT IS NULL
   OR PRIX_HT <= 0
ORDER BY MODELE_ID, CODE_OPTION;


-- ============================================================
-- 14. REPÉRER LES VENTES AVEC UN MODÈLE INCONNU
-- Exclure l'en-tête parasite présent dans les ventes 2025.
-- ============================================================

WITH MODELES_CONNUS AS (
    SELECT DISTINCT
        PAYLOAD:modele_id::VARCHAR AS MODELE_ID
    FROM AGRIDOME_RAW.CATALOGUE.CATALOGUE_MACHINES
)
SELECT
    v.VENTE_ID,
    v.MODELE_ID,
    v.SOURCE_FILENAME,
    v.SOURCE_ROW_NUMBER
FROM AGRIDOME_RAW.VENTES.VENTES_MACHINES v
WHERE LOWER(TRIM(v.VENTE_ID)) <> 'vente_id'
  AND NOT EXISTS (
      SELECT 1
      FROM MODELES_CONNUS c
      WHERE c.MODELE_ID = v.MODELE_ID
  )
ORDER BY
    v.VENTE_ID,
    v.SOURCE_FILENAME;


-- ============================================================
-- 15. CONTRÔLER LES MODÈLES VENDUS NEUFS
--
-- Règle :
--   ETAT = 'NEUF' implique DISTRIBUTION = 'CONTRAT'.
--
-- Les modèles inconnus sont traités par le contrôle précédent.
-- Le catalogue est ramené à une version par modèle avant jointure.
-- ============================================================

WITH CATALOGUE_RECENT AS (
    SELECT
        PAYLOAD:modele_id::VARCHAR AS MODELE_ID,
        PAYLOAD:marque::VARCHAR AS MARQUE,
        PAYLOAD:distribution::VARCHAR AS DISTRIBUTION

    FROM AGRIDOME_RAW.CATALOGUE.CATALOGUE_MACHINES

    QUALIFY ROW_NUMBER() OVER (
        PARTITION BY PAYLOAD:modele_id::VARCHAR
        ORDER BY
            TRY_TO_DATE(
                PAYLOAD:date_maj::VARCHAR,
                'YYYY-MM-DD'
            ) DESC NULLS LAST,
            SOURCE_FILENAME,
            SOURCE_ROW_NUMBER
    ) = 1
)
SELECT
    v.VENTE_ID,
    v.MODELE_ID,
    c.MARQUE,
    v.ETAT,
    c.DISTRIBUTION,
    v.SOURCE_FILENAME,
    v.SOURCE_ROW_NUMBER

FROM AGRIDOME_RAW.VENTES.VENTES_MACHINES v
INNER JOIN CATALOGUE_RECENT c
    ON v.MODELE_ID = c.MODELE_ID

WHERE UPPER(TRIM(v.ETAT)) = 'NEUF'
  AND (
      c.DISTRIBUTION IS NULL
      OR c.DISTRIBUTION <> 'CONTRAT'
  )

ORDER BY
    v.VENTE_ID,
    v.SOURCE_FILENAME;

-- ============================================================
-- 16. OBSERVER Schéma avec INFER_SCHEMA
-- ============================================================

SELECT *
FROM TABLE(
    INFER_SCHEMA(
        LOCATION =>
            '@AGRIDOME_RAW.INGESTION.STG_CATALOGUE_PIECES',
        FILE_FORMAT =>
            'AGRIDOME_RAW.INGESTION.FF_PARQUET_AGRIDOME',
        FILES =>
            'catalogue_pieces.parquet'
    )
);

-- ============================================================
-- 17. LIRE LE CATALOGUE PIÈCES
-- ============================================================

SELECT
    PAYLOAD:piece_ref::VARCHAR AS PIECE_REF,
    PAYLOAD:libelle::VARCHAR AS LIBELLE,
    PAYLOAD:categorie::VARCHAR AS CATEGORIE,
    PAYLOAD:marque_compatible::VARCHAR AS MARQUE_COMPATIBLE,
    PAYLOAD:modeles_compatibles AS MODELES_COMPATIBLES,

    TRY_TO_DECIMAL(
        PAYLOAD:prix_achat_ht::VARCHAR,
        18,
        2
    ) AS PRIX_ACHAT_HT,

    TRY_TO_DECIMAL(
        PAYLOAD:prix_vente_ht::VARCHAR,
        18,
        2
    ) AS PRIX_VENTE_HT,

    PAYLOAD:fournisseur::VARCHAR AS FOURNISSEUR,
    PAYLOAD:stock_mini AS STOCK_MINI,
    PAYLOAD:poids_kg AS POIDS_KG,
    PAYLOAD:date_maj AS DATE_MAJ_BRUTE

FROM AGRIDOME_RAW.CATALOGUE.CATALOGUE_PIECES
ORDER BY PIECE_REF;

-- ============================================================
-- 18. CONTRÔLER LES VOLUMES
-- ============================================================

SELECT
    COUNT(*) AS NOMBRE_ENREGISTREMENTS,
    COUNT(DISTINCT PAYLOAD:piece_ref::VARCHAR)
        AS REFERENCES_DISTINCTES
FROM AGRIDOME_RAW.CATALOGUE.CATALOGUE_PIECES;


-- ============================================================
-- 19. REPÉRER LES RÉFÉRENCES RÉPÉTÉES
-- ============================================================

SELECT
    PAYLOAD:piece_ref::VARCHAR AS PIECE_REF,
    COUNT(*) AS NOMBRE_OCCURRENCES
FROM AGRIDOME_RAW.CATALOGUE.CATALOGUE_PIECES
GROUP BY 1
HAVING COUNT(*) > 1
ORDER BY PIECE_REF;

-- ============================================================
-- 20. DÉPLIER LES MODÈLES COMPATIBLES
-- ============================================================

SELECT
    p.PAYLOAD:piece_ref::VARCHAR AS PIECE_REF,
    p.PAYLOAD:libelle::VARCHAR AS LIBELLE,
    m.VALUE::VARCHAR AS MODELE_ID,
    p.SOURCE_ROW_NUMBER
FROM AGRIDOME_RAW.CATALOGUE.CATALOGUE_PIECES p,
LATERAL FLATTEN(
    INPUT => p.PAYLOAD:modeles_compatibles
) m
ORDER BY PIECE_REF, MODELE_ID;

-- ============================================================
-- 21. CONTRÔLER LES PRIX ET LES MARGES
-- ============================================================

WITH PRIX_TYPES AS (
    SELECT
        PAYLOAD:piece_ref::VARCHAR AS PIECE_REF,

        TRY_TO_DECIMAL(
            PAYLOAD:prix_achat_ht::VARCHAR,
            18,
            2
        ) AS PRIX_ACHAT_HT,

        TRY_TO_DECIMAL(
            PAYLOAD:prix_vente_ht::VARCHAR,
            18,
            2
        ) AS PRIX_VENTE_HT,

        SOURCE_FILENAME,
        SOURCE_ROW_NUMBER

    FROM AGRIDOME_RAW.CATALOGUE.CATALOGUE_PIECES
)
SELECT
    *,
    PRIX_VENTE_HT - PRIX_ACHAT_HT AS MARGE_UNITAIRE_HT,

    CASE
        WHEN PRIX_ACHAT_HT IS NULL
            THEN 'PRIX_ACHAT_ABSENT_OU_INVALIDE'
        WHEN PRIX_VENTE_HT IS NULL
            THEN 'PRIX_VENTE_ABSENT_OU_INVALIDE'
        WHEN PRIX_VENTE_HT < PRIX_ACHAT_HT
            THEN 'MARGE_NEGATIVE'
    END AS ANOMALIE

FROM PRIX_TYPES

WHERE PRIX_ACHAT_HT IS NULL
   OR PRIX_VENTE_HT IS NULL
   OR PRIX_VENTE_HT < PRIX_ACHAT_HT

ORDER BY PIECE_REF;

-- ============================================================
-- 22. REPÉRER LES MODÈLES COMPATIBLES INCONNUS
-- ============================================================

WITH COMPATIBILITES AS (
    SELECT
        p.PAYLOAD:piece_ref::VARCHAR AS PIECE_REF,
        m.VALUE::VARCHAR AS MODELE_ID,
        p.SOURCE_FILENAME,
        p.SOURCE_ROW_NUMBER

    FROM AGRIDOME_RAW.CATALOGUE.CATALOGUE_PIECES p,
    LATERAL FLATTEN(
        INPUT => CASE
            WHEN IS_ARRAY(p.PAYLOAD:modeles_compatibles)
                THEN p.PAYLOAD:modeles_compatibles
            ELSE PARSE_JSON('[]')
        END
    ) m
),
MODELES_CONNUS AS (
    SELECT DISTINCT
        PAYLOAD:modele_id::VARCHAR AS MODELE_ID
    FROM AGRIDOME_RAW.CATALOGUE.CATALOGUE_MACHINES
)
SELECT
    c.PIECE_REF,
    c.MODELE_ID,
    c.SOURCE_FILENAME,
    c.SOURCE_ROW_NUMBER

FROM COMPATIBILITES c

WHERE NOT EXISTS (
    SELECT 1
    FROM MODELES_CONNUS m
    WHERE m.MODELE_ID = c.MODELE_ID
)

ORDER BY c.PIECE_REF, c.MODELE_ID;

-- ============================================================
-- 23. REPÉRER LES POIDS INVALIDES
-- ============================================================

WITH POIDS_TYPES AS (
    SELECT
        PAYLOAD:piece_ref::VARCHAR AS PIECE_REF,
        PAYLOAD:libelle::VARCHAR AS LIBELLE,
        PAYLOAD:poids_kg AS POIDS_BRUT,

        TRY_TO_DECIMAL(
            PAYLOAD:poids_kg::VARCHAR,
            12,
            3
        ) AS POIDS_KG,

        SOURCE_FILENAME,
        SOURCE_ROW_NUMBER

    FROM AGRIDOME_RAW.CATALOGUE.CATALOGUE_PIECES
)
SELECT
    *,
    CASE
        WHEN POIDS_KG IS NULL
            THEN 'POIDS_ABSENT_OU_NON_CONVERTIBLE'
        WHEN POIDS_KG <= 0
            THEN 'POIDS_NON_POSITIF'
    END AS ANOMALIE

FROM POIDS_TYPES

WHERE POIDS_KG IS NULL
   OR POIDS_KG <= 0

ORDER BY PIECE_REF;

-- ============================================================
-- 24. OBSERVER LES CATÉGORIES BRUTES
-- ============================================================

SELECT
    PAYLOAD:categorie::VARCHAR AS CATEGORIE_BRUTE,
    COUNT(*) AS NOMBRE_ENREGISTREMENTS
FROM AGRIDOME_RAW.CATALOGUE.CATALOGUE_PIECES
GROUP BY 1
ORDER BY CATEGORIE_BRUTE;

-- ============================================================
-- 25. TESTER LA NORMALISATION DES CATÉGORIES
-- Les catégories non couvertes sont conservées après TRIM.
-- ============================================================

WITH CATEGORIES AS (
    SELECT
        PAYLOAD:piece_ref::VARCHAR AS PIECE_REF,
        PAYLOAD:categorie::VARCHAR AS CATEGORIE_BRUTE
    FROM AGRIDOME_RAW.CATALOGUE.CATALOGUE_PIECES
)
SELECT
    PIECE_REF,
    CATEGORIE_BRUTE,

    CASE
        WHEN UPPER(TRIM(CATEGORIE_BRUTE))
                IN ('FILTRES', 'FILTRATION')
            THEN 'Filtration'

        WHEN UPPER(TRIM(CATEGORIE_BRUTE)) = 'MOTEUR'
            THEN 'Moteur'

        WHEN UPPER(TRIM(CATEGORIE_BRUTE))
                IN ('HYDRAU.', 'HYDRAULIQUE')
            THEN 'Hydraulique'

        ELSE TRIM(CATEGORIE_BRUTE)
    END AS CATEGORIE_NORMALISEE

FROM CATEGORIES
ORDER BY PIECE_REF;

-- ============================================================
-- 26. AFFICHER LES VERSIONS DES PIÈCES RÉPÉTÉES
-- ============================================================

WITH REFERENCES_REPETEES AS (
    SELECT
        PAYLOAD:piece_ref::VARCHAR AS PIECE_REF
    FROM AGRIDOME_RAW.CATALOGUE.CATALOGUE_PIECES
    GROUP BY 1
    HAVING COUNT(*) > 1
)
SELECT
    p.PAYLOAD:piece_ref::VARCHAR AS PIECE_REF,
    p.PAYLOAD:prix_achat_ht AS PRIX_ACHAT_BRUT,
    p.PAYLOAD:prix_vente_ht AS PRIX_VENTE_BRUT,
    p.PAYLOAD:date_maj AS DATE_MAJ_BRUTE,
    TYPEOF(p.PAYLOAD:date_maj) AS TYPE_DATE_MAJ,
    p.SOURCE_FILENAME,
    p.SOURCE_ROW_NUMBER

FROM AGRIDOME_RAW.CATALOGUE.CATALOGUE_PIECES p

INNER JOIN REFERENCES_REPETEES r
    ON p.PAYLOAD:piece_ref::VARCHAR = r.PIECE_REF

ORDER BY
    PIECE_REF,
    DATE_MAJ_BRUTE;

-- ============================================================
-- 27. SÉLECTIONNER LA VERSION RÉCENTE DE CHAQUE PIÈCE
-- ============================================================

WITH PIECES_TYPEES AS (
    SELECT
        PAYLOAD:piece_ref::VARCHAR AS PIECE_REF,
        PAYLOAD:libelle::VARCHAR AS LIBELLE,
        PAYLOAD:categorie::VARCHAR AS CATEGORIE_BRUTE,

        TRY_TO_DECIMAL(
            PAYLOAD:prix_achat_ht::VARCHAR,
            18,
            2
        ) AS PRIX_ACHAT_HT,

        TRY_TO_DECIMAL(
            PAYLOAD:prix_vente_ht::VARCHAR,
            18,
            2
        ) AS PRIX_VENTE_HT,

        TRY_TO_DATE(
            PAYLOAD:date_maj::VARCHAR,
            'YYYY-MM-DD'
        ) AS DATE_MAJ,

        SOURCE_FILENAME,
        SOURCE_ROW_NUMBER

    FROM AGRIDOME_RAW.CATALOGUE.CATALOGUE_PIECES
)
SELECT *
FROM PIECES_TYPEES

QUALIFY ROW_NUMBER() OVER (
    PARTITION BY PIECE_REF
    ORDER BY
        DATE_MAJ DESC NULLS LAST,
        SOURCE_FILENAME,
        SOURCE_ROW_NUMBER
) = 1

ORDER BY PIECE_REF; 
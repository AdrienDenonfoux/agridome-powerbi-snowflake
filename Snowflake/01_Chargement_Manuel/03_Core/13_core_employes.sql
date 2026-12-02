-- ============================================================
-- 13_core_employes.sql
-- ============================================================
-- Source :
--   AGRIDOME_RAW.REFERENTIELS.EMPLOYES
--
-- Référentiel utilisé :
--   AGRIDOME_CORE.REFERENTIELS.CONCESSIONS
--
-- Cibles :
--   AGRIDOME_CORE.REFERENTIELS.EMPLOYES
--   AGRIDOME_CORE.AUDIT.DQ_ISSUES
--
-- RAW reste inchangé.
-- Reconstruction complète de la table cible.
--
-- Attention :
--   Aucune politique de masquage n'est appliquée ici.
--   L'IBAN est normalisé, mais pas validé.
-- ============================================================


-- ============================================================
-- 0. CONTEXTE
-- ============================================================

USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;

USE DATABASE AGRIDOME_CORE;
USE SCHEMA REFERENTIELS;

SET RUN_ID = (SELECT UUID_STRING());


-- ============================================================
-- 1. VÉRIFIER LES PRÉREQUIS
-- ============================================================
-- Ne pas continuer si une table requise est vide.
-- ============================================================

SELECT
    'RAW_EMPLOYES' AS OBJET,
    COUNT(*) AS NOMBRE_LIGNES

FROM AGRIDOME_RAW.REFERENTIELS.EMPLOYES

UNION ALL

SELECT
    'CORE_CONCESSIONS',
    COUNT(*)

FROM AGRIDOME_CORE.REFERENTIELS.CONCESSIONS;


-- ============================================================
-- 2. TABLE PERMANENTE CIBLE
-- ============================================================

CREATE TABLE IF NOT EXISTS
    AGRIDOME_CORE.REFERENTIELS.EMPLOYES (
        EMPLOYE_ID              VARCHAR,
        NOM                     VARCHAR,
        PRENOM                  VARCHAR,
        POSTE                   VARCHAR,
        CONCESSION_ID           VARCHAR,
        EMAIL                   VARCHAR,
        TELEPHONE               VARCHAR,
        DATE_EMBAUCHE           DATE,
        SALAIRE_BRUT_ANNUEL      NUMBER(18, 2),
        IBAN                    VARCHAR,

        SOURCE_FILENAME         VARCHAR,
        SOURCE_ROW_NUMBER       NUMBER,
        RAW_LOADED_AT           TIMESTAMP_LTZ,
        TRANSFORMED_AT          TIMESTAMP_LTZ,
        RUN_ID                  VARCHAR
    );


-- ============================================================
-- 3. NORMALISATION ET CONVERSIONS
-- ============================================================
-- DATE_EMBAUCHE :
--   1. Essai YYYY-MM-DD
--   2. Repli DD/MM/YYYY
--
-- Téléphone :
--   Suppression des séparateurs.
--   Conversion de 33XXXXXXXXX vers 0XXXXXXXXX.
--
-- IBAN :
--   Suppression des espaces et mise en majuscules.
--   Pas de contrôle de longueur ou de clé bancaire ici.
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_EMPLOYES_TYPES AS

WITH NORMALISES AS (
    SELECT
        NULLIF(
            UPPER(TRIM(r.EMPLOYE_ID)),
            ''
        ) AS EMPLOYE_ID,

        NULLIF(TRIM(r.NOM), '') AS NOM,

        NULLIF(TRIM(r.PRENOM), '') AS PRENOM,

        NULLIF(TRIM(r.POSTE), '') AS POSTE,

        NULLIF(
            UPPER(TRIM(r.CONCESSION_ID)),
            ''
        ) AS CONCESSION_ID,

        NULLIF(
            LOWER(TRIM(r.EMAIL)),
            ''
        ) AS EMAIL,

        REGEXP_REPLACE(
            TRIM(r.TELEPHONE),
            '[^0-9]',
            ''
        ) AS TELEPHONE_CHIFFRES,

        COALESCE(
            TRY_TO_DATE(
                TRIM(r.DATE_EMBAUCHE),
                'YYYY-MM-DD'
            ),
            TRY_TO_DATE(
                TRIM(r.DATE_EMBAUCHE),
                'DD/MM/YYYY'
            )
        ) AS DATE_EMBAUCHE,

        NULLIF(
            TRIM(r.SALAIRE_BRUT_ANNUEL),
            ''
        ) AS SALAIRE_BRUT_ANNUEL_BRUT,

        TRY_TO_DECIMAL(
            TRIM(r.SALAIRE_BRUT_ANNUEL),
            18,
            2
        ) AS SALAIRE_BRUT_ANNUEL,

        NULLIF(
            UPPER(
                REGEXP_REPLACE(
                    TRIM(r.IBAN),
                    '[[:space:]]',
                    ''
                )
            ),
            ''
        ) AS IBAN,

        r.SOURCE_FILENAME,
        r.SOURCE_ROW_NUMBER,
        r.LOADED_AT AS RAW_LOADED_AT,

        OBJECT_CONSTRUCT_KEEP_NULL(r.*) AS RAW_RECORD

    FROM AGRIDOME_RAW.REFERENTIELS.EMPLOYES r
)
SELECT
    n.* EXCLUDE TELEPHONE_CHIFFRES,

    NULLIF(
        CASE
            WHEN LEFT(TELEPHONE_CHIFFRES, 2) = '33'
             AND LENGTH(TELEPHONE_CHIFFRES) = 11
                THEN '0' || SUBSTR(TELEPHONE_CHIFFRES, 3)

            ELSE TELEPHONE_CHIFFRES
        END,
        ''
    ) AS TELEPHONE

FROM NORMALISES n;


-- ============================================================
-- 4. CONTRÔLES D'UNICITÉ ET DE RATTACHEMENT
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_EMPLOYES_RELATIONS AS

WITH CONCESSIONS AS (
    SELECT DISTINCT
        CONCESSION_ID

    FROM AGRIDOME_CORE.REFERENTIELS.CONCESSIONS
)
SELECT
    e.*,

    c.CONCESSION_ID IS NOT NULL AS CONCESSION_EXISTE,

    COUNT(*) OVER (
        PARTITION BY e.EMPLOYE_ID
    ) AS OCCURRENCES_EMPLOYE_ID

FROM TMP_EMPLOYES_TYPES e

LEFT JOIN CONCESSIONS c
    ON e.CONCESSION_ID = c.CONCESSION_ID;


-- ============================================================
-- 5. ERREURS ET AVERTISSEMENTS
-- ============================================================
-- Un problème de salaire ou de coordonnées ne fait pas
-- disparaître l'employé du référentiel.
--
-- Une concession inconnue bloque ici sa publication.
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_EMPLOYES_CONTROLES AS

SELECT
    e.*,

    ARRAY_CONSTRUCT_COMPACT(
        IFF(
            EMPLOYE_ID IS NULL,
            'EMPLOYE_ID_ABSENT',
            NULL
        ),

        IFF(
            EMPLOYE_ID IS NOT NULL
            AND OCCURRENCES_EMPLOYE_ID > 1,
            'EMPLOYE_ID_REPETE',
            NULL
        ),

        IFF(
            NOM IS NULL,
            'NOM_ABSENT',
            NULL
        ),

        IFF(
            PRENOM IS NULL,
            'PRENOM_ABSENT',
            NULL
        ),

        IFF(
            POSTE IS NULL,
            'POSTE_ABSENT',
            NULL
        ),

        IFF(
            CONCESSION_ID IS NULL,
            'CONCESSION_ABSENTE',
            NULL
        ),

        IFF(
            CONCESSION_ID IS NOT NULL
            AND NOT CONCESSION_EXISTE,
            'CONCESSION_INCONNUE',
            NULL
        ),

        IFF(
            DATE_EMBAUCHE IS NULL,
            'DATE_EMBAUCHE_ABSENTE_OU_INVALIDE',
            NULL
        ),

        IFF(
            DATE_EMBAUCHE > CURRENT_DATE(),
            'DATE_EMBAUCHE_FUTURE',
            NULL
        )
    ) AS ERREURS,

    ARRAY_CONSTRUCT_COMPACT(
        IFF(
            SALAIRE_BRUT_ANNUEL_BRUT IS NULL,
            'SALAIRE_ABSENT',
            NULL
        ),

        IFF(
            SALAIRE_BRUT_ANNUEL_BRUT IS NOT NULL
            AND (
                SALAIRE_BRUT_ANNUEL IS NULL
                OR SALAIRE_BRUT_ANNUEL <= 0
            ),
            'SALAIRE_INVALIDE',
            NULL
        ),

        IFF(
            EMAIL IS NULL,
            'EMAIL_ABSENT',
            NULL
        ),

        IFF(
            EMAIL IS NOT NULL
            AND NOT REGEXP_LIKE(
                EMAIL,
                '^[^@[:space:]]+@[^@[:space:].]+[.][^@[:space:]]+$'
            ),
            'EMAIL_FORMAT_INVALIDE',
            NULL
        ),

        IFF(
            TELEPHONE IS NULL,
            'TELEPHONE_ABSENT',
            NULL
        ),

        IFF(
            TELEPHONE IS NOT NULL
            AND NOT REGEXP_LIKE(
                TELEPHONE,
                '^0[1-9][0-9]{8}$'
            ),
            'TELEPHONE_FORMAT_INVALIDE',
            NULL
        ),

        IFF(
            IBAN IS NULL,
            'IBAN_ABSENT',
            NULL
        )
    ) AS AVERTISSEMENTS

FROM TMP_EMPLOYES_RELATIONS e;


-- ============================================================
-- 6. BILAN AVANT PUBLICATION
-- ============================================================

SELECT
    COUNT(*) AS LIGNES_RAW,

    COUNT_IF(
        ARRAY_SIZE(ERREURS) = 0
    ) AS EMPLOYES_ADMISSIBLES,

    COUNT_IF(
        ARRAY_SIZE(ERREURS) > 0
    ) AS LIGNES_REJETEES,

    COUNT_IF(
        ARRAY_SIZE(AVERTISSEMENTS) > 0
    ) AS LIGNES_AVEC_AVERTISSEMENT

FROM TMP_EMPLOYES_CONTROLES;


-- Afficher les problèmes sans exposer salaire ni IBAN.

SELECT
    EMPLOYE_ID,
    NOM,
    PRENOM,
    POSTE,
    CONCESSION_ID,
    ERREURS,
    AVERTISSEMENTS

FROM TMP_EMPLOYES_CONTROLES

WHERE ARRAY_SIZE(ERREURS) > 0
   OR ARRAY_SIZE(AVERTISSEMENTS) > 0

ORDER BY EMPLOYE_ID;


-- Vérifier la conversion de la date au format français.

SELECT
    EMPLOYE_ID,
    RAW_RECORD:DATE_EMBAUCHE::VARCHAR AS DATE_EMBAUCHE_BRUTE,
    DATE_EMBAUCHE AS DATE_EMBAUCHE_TYPEE

FROM TMP_EMPLOYES_CONTROLES

WHERE EMPLOYE_ID = 'EMP004';


-- ============================================================
-- POINT D'ARRÊT MANUEL
-- ============================================================
-- Continuer seulement si :
--   - RAW employés n'est pas vide ;
--   - les concessions CORE ont été chargées correctement ;
--   - le bilan est compris ;
--   - les éventuels rejets ont été examinés.
--
-- La publication suivante reconstruit entièrement
-- AGRIDOME_CORE.REFERENTIELS.EMPLOYES.
-- ============================================================


-- ============================================================
-- 7. PUBLICATION CORE ET AUDIT
-- ============================================================
-- En cas d'erreur : ROLLBACK;
-- Ne pas exécuter COMMIT après une erreur.
-- ============================================================

BEGIN TRANSACTION;


INSERT INTO AGRIDOME_CORE.AUDIT.DQ_ISSUES (
    RUN_ID,
    DETECTED_AT,
    SOURCE_TABLE,
    BUSINESS_KEY,
    SEVERITY,
    RULE_CODE,
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER,
    RAW_RECORD
)
SELECT
    $RUN_ID,
    CURRENT_TIMESTAMP(),
    'AGRIDOME_RAW.REFERENTIELS.EMPLOYES',
    e.EMPLOYE_ID,
    'ERROR',
    r.VALUE::VARCHAR,
    e.SOURCE_FILENAME,
    e.SOURCE_ROW_NUMBER,
    e.RAW_RECORD

FROM TMP_EMPLOYES_CONTROLES e,
LATERAL FLATTEN(INPUT => e.ERREURS) r;


INSERT INTO AGRIDOME_CORE.AUDIT.DQ_ISSUES (
    RUN_ID,
    DETECTED_AT,
    SOURCE_TABLE,
    BUSINESS_KEY,
    SEVERITY,
    RULE_CODE,
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER,
    RAW_RECORD
)
SELECT
    $RUN_ID,
    CURRENT_TIMESTAMP(),
    'AGRIDOME_RAW.REFERENTIELS.EMPLOYES',
    e.EMPLOYE_ID,
    'WARNING',
    a.VALUE::VARCHAR,
    e.SOURCE_FILENAME,
    e.SOURCE_ROW_NUMBER,
    e.RAW_RECORD

FROM TMP_EMPLOYES_CONTROLES e,
LATERAL FLATTEN(INPUT => e.AVERTISSEMENTS) a;


DELETE FROM AGRIDOME_CORE.REFERENTIELS.EMPLOYES;


INSERT INTO AGRIDOME_CORE.REFERENTIELS.EMPLOYES (
    EMPLOYE_ID,
    NOM,
    PRENOM,
    POSTE,
    CONCESSION_ID,
    EMAIL,
    TELEPHONE,
    DATE_EMBAUCHE,
    SALAIRE_BRUT_ANNUEL,
    IBAN,
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER,
    RAW_LOADED_AT,
    TRANSFORMED_AT,
    RUN_ID
)
SELECT
    EMPLOYE_ID,
    NOM,
    PRENOM,
    POSTE,
    CONCESSION_ID,

    IFF(
        REGEXP_LIKE(
            EMAIL,
            '^[^@[:space:]]+@[^@[:space:].]+[.][^@[:space:]]+$'
        ),
        EMAIL,
        NULL
    ),

    IFF(
        REGEXP_LIKE(
            TELEPHONE,
            '^0[1-9][0-9]{8}$'
        ),
        TELEPHONE,
        NULL
    ),

    DATE_EMBAUCHE,

    IFF(
        SALAIRE_BRUT_ANNUEL > 0,
        SALAIRE_BRUT_ANNUEL,
        NULL
    ),

    IBAN,
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER,
    RAW_LOADED_AT,
    CURRENT_TIMESTAMP(),
    $RUN_ID

FROM TMP_EMPLOYES_CONTROLES

WHERE ARRAY_SIZE(ERREURS) = 0;


COMMIT;


-- ============================================================
-- 8. CONTRÔLER LES VOLUMES
-- ============================================================

SELECT
    COUNT(*) AS NOMBRE_EMPLOYES,
    COUNT(DISTINCT EMPLOYE_ID) AS IDENTIFIANTS_DISTINCTS,

    COUNT_IF(
        SALAIRE_BRUT_ANNUEL IS NULL
    ) AS SALAIRES_ABSENTS

FROM AGRIDOME_CORE.REFERENTIELS.EMPLOYES;


-- Doit retourner zéro ligne.

SELECT
    EMPLOYE_ID,
    COUNT(*) AS NOMBRE_OCCURRENCES

FROM AGRIDOME_CORE.REFERENTIELS.EMPLOYES

GROUP BY EMPLOYE_ID

HAVING COUNT(*) > 1;


-- ============================================================
-- 9. VÉRIFIER LES CONCESSIONS
-- ============================================================
-- Doit retourner zéro ligne.
-- ============================================================

SELECT
    e.EMPLOYE_ID,
    e.CONCESSION_ID

FROM AGRIDOME_CORE.REFERENTIELS.EMPLOYES e

WHERE NOT EXISTS (
    SELECT 1

    FROM AGRIDOME_CORE.REFERENTIELS.CONCESSIONS c

    WHERE c.CONCESSION_ID = e.CONCESSION_ID
);


-- ============================================================
-- 10. RÉPARTITION PAR CONCESSION ET POSTE
-- ============================================================

SELECT
    CONCESSION_ID,
    POSTE,
    COUNT(*) AS NOMBRE_EMPLOYES

FROM AGRIDOME_CORE.REFERENTIELS.EMPLOYES

GROUP BY
    CONCESSION_ID,
    POSTE

ORDER BY
    CONCESSION_ID,
    POSTE;


-- ============================================================
-- 11. VENDEURS DISPONIBLES POUR LE PROCHAIN TRAITEMENT
-- ============================================================

SELECT
    EMPLOYE_ID,
    NOM,
    PRENOM,
    POSTE,
    CONCESSION_ID

FROM AGRIDOME_CORE.REFERENTIELS.EMPLOYES

WHERE UPPER(TRIM(POSTE)) = 'COMMERCIAL'

ORDER BY
    CONCESSION_ID,
    EMPLOYE_ID;


-- ============================================================
-- 12. BILAN AUDIT DE CETTE EXÉCUTION
-- ============================================================

SELECT
    SEVERITY,
    RULE_CODE,
    COUNT(*) AS NOMBRE_ANOMALIES

FROM AGRIDOME_CORE.AUDIT.DQ_ISSUES

WHERE RUN_ID = $RUN_ID
  AND SOURCE_TABLE = 'AGRIDOME_RAW.REFERENTIELS.EMPLOYES'

GROUP BY
    SEVERITY,
    RULE_CODE

ORDER BY
    SEVERITY,
    RULE_CODE;


-- ============================================================
-- FIN DU FICHIER
-- ============================================================
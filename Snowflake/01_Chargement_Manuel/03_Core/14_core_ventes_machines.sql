-- ============================================================
-- 14_core_ventes_machines.sql
-- ============================================================
-- Source :
--   AGRIDOME_RAW.VENTES.VENTES_MACHINES
--
-- Référentiels CORE :
--   REFERENTIELS.CONCESSIONS
--   REFERENTIELS.EMPLOYES
--   CLIENTS.CLIENTS
--   CATALOGUE.MODELES_MACHINES
--
-- Cibles :
--   AGRIDOME_CORE.VENTES.VENTES_MACHINES
--   AGRIDOME_CORE.AUDIT.DQ_ISSUES
--
-- RAW reste inchangé.
-- Reconstruction complète de la table cible.
-- ============================================================


-- ============================================================
-- 0. CONTEXTE
-- ============================================================

USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;

USE DATABASE AGRIDOME_CORE;
USE SCHEMA VENTES;

SET RUN_ID = (SELECT UUID_STRING());


-- ============================================================
-- 1. VÉRIFIER LES PRÉREQUIS
-- ============================================================

SELECT
    'RAW_VENTES_MACHINES' AS OBJET,
    COUNT(*) AS NOMBRE_LIGNES
FROM AGRIDOME_RAW.VENTES.VENTES_MACHINES

UNION ALL

SELECT 'CORE_CONCESSIONS', COUNT(*)
FROM AGRIDOME_CORE.REFERENTIELS.CONCESSIONS

UNION ALL

SELECT 'CORE_EMPLOYES', COUNT(*)
FROM AGRIDOME_CORE.REFERENTIELS.EMPLOYES

UNION ALL

SELECT 'CORE_CLIENTS', COUNT(*)
FROM AGRIDOME_CORE.CLIENTS.CLIENTS

UNION ALL

SELECT 'CORE_MODELES', COUNT(*)
FROM AGRIDOME_CORE.CATALOGUE.MODELES_MACHINES;


-- Vérifier également les fichiers réellement présents dans RAW.

SELECT
    SOURCE_FILENAME,
    COUNT(*) AS NOMBRE_LIGNES
FROM AGRIDOME_RAW.VENTES.VENTES_MACHINES
GROUP BY SOURCE_FILENAME
ORDER BY SOURCE_FILENAME;


-- ============================================================
-- 2. TABLE PERMANENTE CIBLE
-- ============================================================

CREATE TABLE IF NOT EXISTS
    AGRIDOME_CORE.VENTES.VENTES_MACHINES (
        VENTE_ID                VARCHAR,
        DATE_VENTE              DATE,
        CONCESSION_ID           VARCHAR,
        CLIENT_ID               VARCHAR,
        VENDEUR_ID              VARCHAR,
        MODELE_ID               VARCHAR,
        NUMERO_SERIE            VARCHAR,
        ETAT                    VARCHAR,
        ANNEE_FABRICATION       NUMBER(4, 0),
        HEURES_COMPTEUR         NUMBER(12, 2),
        PRIX_CATALOGUE_HT       NUMBER(18, 2),
        REMISE_PCT              NUMBER(10, 2),
        PRIX_VENTE_HT           NUMBER(18, 2),
        MONTANT_REPRISE_HT      NUMBER(18, 2),
        MODELE_REPRISE          VARCHAR,
        FINANCEMENT             VARCHAR,
        STATUT                  VARCHAR,
        COMMENTAIRE             VARCHAR,

        SOURCE_FILENAME         VARCHAR,
        SOURCE_ROW_NUMBER       NUMBER,
        RAW_LOADED_AT           TIMESTAMP_LTZ,
        TRANSFORMED_AT          TIMESTAMP_LTZ,
        RUN_ID                  VARCHAR
    );


-- ============================================================
-- 3. NORMALISATION ET CONVERSIONS
-- ============================================================
-- L'année est d'abord convertie avec des décimales pour
-- détecter une éventuelle valeur fractionnaire avant publication.
--
-- Une reprise vide ou égale au texte NULL reste absente.
-- Elle n'est pas remplacée par zéro.
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_VM_TYPEES AS

SELECT
    NULLIF(UPPER(TRIM(r.VENTE_ID)), '') AS VENTE_ID,

    COALESCE(
        TRY_TO_DATE(TRIM(r.DATE_VENTE), 'YYYY-MM-DD'),
        TRY_TO_DATE(TRIM(r.DATE_VENTE), 'DD/MM/YYYY')
    ) AS DATE_VENTE,

    NULLIF(UPPER(TRIM(r.CONCESSION_ID)), '') AS CONCESSION_ID,
    NULLIF(UPPER(TRIM(r.CLIENT_ID)), '') AS CLIENT_ID,
    NULLIF(UPPER(TRIM(r.VENDEUR_ID)), '') AS VENDEUR_ID,
    NULLIF(UPPER(TRIM(r.MODELE_ID)), '') AS MODELE_ID,
    NULLIF(UPPER(TRIM(r.NUMERO_SERIE)), '') AS NUMERO_SERIE,
    NULLIF(UPPER(TRIM(r.ETAT)), '') AS ETAT,

    TRY_TO_DECIMAL(
        TRIM(r.ANNEE_FABRICATION), 10, 2
    ) AS ANNEE_FABRICATION,

    TRY_TO_DECIMAL(
        TRIM(r.HEURES_COMPTEUR), 12, 2
    ) AS HEURES_COMPTEUR,

    TRY_TO_DECIMAL(
        TRIM(r.PRIX_CATALOGUE_HT), 18, 2
    ) AS PRIX_CATALOGUE_HT,

    TRY_TO_DECIMAL(
        TRIM(r.REMISE_PCT), 10, 2
    ) AS REMISE_PCT,

    TRY_TO_DECIMAL(
        TRIM(r.PRIX_VENTE_HT), 18, 2
    ) AS PRIX_VENTE_HT,

    TRY_TO_DECIMAL(
        NULLIF(
            NULLIF(UPPER(TRIM(r.MONTANT_REPRISE_HT)), ''),
            'NULL'
        ),
        18,
        2
    ) AS MONTANT_REPRISE_HT,

    NULLIF(TRIM(r.MODELE_REPRISE), '') AS MODELE_REPRISE,

    NULLIF(UPPER(TRIM(r.FINANCEMENT)), '') AS FINANCEMENT,

    CASE UPPER(TRIM(r.STATUT))
        WHEN 'LIVRÉE' THEN 'LIVREE'
        WHEN 'LIVRE' THEN 'LIVREE'
        ELSE NULLIF(UPPER(TRIM(r.STATUT)), '')
    END AS STATUT,

    NULLIF(TRIM(r.COMMENTAIRE), '') AS COMMENTAIRE,

    r.SOURCE_FILENAME,
    r.SOURCE_ROW_NUMBER,
    r.LOADED_AT AS RAW_LOADED_AT,

    OBJECT_CONSTRUCT_KEEP_NULL(r.*) AS RAW_RECORD

FROM AGRIDOME_RAW.VENTES.VENTES_MACHINES r;


-- ============================================================
-- 4. COMPARER LES VERSIONS NORMALISÉES
-- ============================================================
-- On compare toutes les colonnes métier normalisées,
-- sans inclure les métadonnées ni l'objet source.
--
-- Une conversion invalide reste détectée par les contrôles
-- suivants et ne peut pas devenir admissible par dédoublonnage.
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_VM_VERSIONS AS

SELECT
    t.*,

    OBJECT_CONSTRUCT_KEEP_NULL(
        t.* EXCLUDE (
            SOURCE_FILENAME,
            SOURCE_ROW_NUMBER,
            RAW_LOADED_AT,
            RAW_RECORD
        )
    ) AS FICHE_NORMALISEE

FROM TMP_VM_TYPEES t;


CREATE OR REPLACE TEMPORARY TABLE TMP_VM_DOUBLONS AS

SELECT
    VENTE_ID,
    COUNT(*) AS OCCURRENCES,
    COUNT(DISTINCT FICHE_NORMALISEE) AS VERSIONS_DISTINCTES

FROM TMP_VM_VERSIONS

GROUP BY VENTE_ID;


-- ============================================================
-- 5. RAPPROCHER LES RÉFÉRENTIELS
-- ============================================================
-- Les tables CORE doivent avoir passé leurs contrôles d'unicité.
-- En cas de doublons dans ces référentiels, arrêter et corriger
-- l'amont avant de poursuivre.
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_VM_RELATIONS AS

SELECT
    v.*,

    d.OCCURRENCES,
    d.VERSIONS_DISTINCTES,

    c.CONCESSION_ID IS NOT NULL AS CONCESSION_EXISTE,
    cl.CLIENT_ID IS NOT NULL AS CLIENT_EXISTE,
    e.EMPLOYE_ID IS NOT NULL AS VENDEUR_EXISTE,
    m.MODELE_ID IS NOT NULL AS MODELE_EXISTE,

    e.POSTE AS POSTE_VENDEUR,
    e.CONCESSION_ID AS CONCESSION_VENDEUR,

    m.DISTRIBUTION,
    m.CATEGORIE AS CATEGORIE_MODELE,

    ROW_NUMBER() OVER (
        PARTITION BY v.VENTE_ID
        ORDER BY
            v.SOURCE_FILENAME,
            v.SOURCE_ROW_NUMBER,
            v.RAW_LOADED_AT
    ) AS RANG_COPIE

FROM TMP_VM_VERSIONS v

LEFT JOIN TMP_VM_DOUBLONS d
    ON v.VENTE_ID = d.VENTE_ID

LEFT JOIN AGRIDOME_CORE.REFERENTIELS.CONCESSIONS c
    ON v.CONCESSION_ID = c.CONCESSION_ID

LEFT JOIN AGRIDOME_CORE.CLIENTS.CLIENTS cl
    ON v.CLIENT_ID = cl.CLIENT_ID

LEFT JOIN AGRIDOME_CORE.REFERENTIELS.EMPLOYES e
    ON v.VENDEUR_ID = e.EMPLOYE_ID

LEFT JOIN AGRIDOME_CORE.CATALOGUE.MODELES_MACHINES m
    ON v.MODELE_ID = m.MODELE_ID;


-- ============================================================
-- 6. CONTRÔLES QUALITÉ
-- ============================================================
-- Les contrôles vendeur/poste/concession reposent sur
-- le référentiel disponible, non historisé.
-- Leur incohérence est donc signalée comme avertissement.
--
-- On n'impose pas DATE_EMBAUCHE <= DATE_VENTE ici :
-- le référentiel RH actuel ne suffit pas à garantir l'historique.
-- ============================================================

CREATE OR REPLACE TEMPORARY TABLE TMP_VM_CONTROLES AS

SELECT
    v.*,

    ARRAY_CONSTRUCT_COMPACT(
        IFF(
            VENTE_ID = 'VENTE_ID',
            'ENTETE_REPETE',
            NULL
        ),
        IFF(
            VENTE_ID IS NULL,
            'VENTE_ID_ABSENT',
            NULL
        ),
        IFF(
            VERSIONS_DISTINCTES > 1,
            'VENTE_ID_VERSIONS_CONFLICTUELLES',
            NULL
        ),
        IFF(
            DATE_VENTE IS NULL,
            'DATE_VENTE_ABSENTE_OU_INVALIDE',
            NULL
        ),
        IFF(
            NOT CONCESSION_EXISTE,
            'CONCESSION_ABSENTE_OU_INCONNUE',
            NULL
        ),
        IFF(
            NOT CLIENT_EXISTE,
            'CLIENT_ABSENT_OU_INCONNU',
            NULL
        ),
        IFF(
            NOT VENDEUR_EXISTE,
            'VENDEUR_ABSENT_OU_INCONNU',
            NULL
        ),
        IFF(
            NOT MODELE_EXISTE,
            'MODELE_ABSENT_OU_INCONNU',
            NULL
        ),
        IFF(
            NUMERO_SERIE IS NULL,
            'NUMERO_SERIE_ABSENT',
            NULL
        ),
        IFF(
            ETAT IS NULL OR ETAT NOT IN ('NEUF', 'OCCASION'),
            'ETAT_INVALIDE',
            NULL
        ),
        IFF(
            ANNEE_FABRICATION IS NULL
            OR ANNEE_FABRICATION < 1000
            OR ANNEE_FABRICATION > 9999
            OR ANNEE_FABRICATION <> TRUNC(ANNEE_FABRICATION),
            'ANNEE_FABRICATION_INVALIDE',
            NULL
        ),
        IFF(
            ANNEE_FABRICATION > YEAR(DATE_VENTE),
            'FABRICATION_POSTERIEURE_A_VENTE',
            NULL
        ),
        IFF(
            HEURES_COMPTEUR < 0,
            'HEURES_COMPTEUR_NEGATIVES',
            NULL
        ),
        IFF(
            ETAT = 'NEUF' AND HEURES_COMPTEUR >= 50,
            'COMPTEUR_ELEVE_SUR_NEUF',
            NULL
        ),
        IFF(
            ETAT = 'NEUF'
            AND MODELE_EXISTE
            AND (
                DISTRIBUTION IS NULL
                OR DISTRIBUTION <> 'CONTRAT'
            ),
            'NEUF_HORS_CONTRAT',
            NULL
        ),
        IFF(
            PRIX_CATALOGUE_HT IS NULL OR PRIX_CATALOGUE_HT <= 0,
            'PRIX_CATALOGUE_ABSENT_OU_INVALIDE',
            NULL
        ),
        IFF(
            REMISE_PCT IS NULL OR REMISE_PCT < 0 OR REMISE_PCT > 40,
            'REMISE_ABSENTE_OU_HORS_BORNES',
            NULL
        ),
        IFF(
            PRIX_VENTE_HT IS NULL OR PRIX_VENTE_HT <= 0,
            'PRIX_VENTE_ABSENT_OU_INVALIDE',
            NULL
        ),
        IFF(
            ABS(
                PRIX_VENTE_HT
                - PRIX_CATALOGUE_HT * (1 - REMISE_PCT / 100.0)
            ) > 0.50,
            'PRIX_VENTE_INCOHERENT',
            NULL
        ),
        IFF(
            STATUT IS NULL
            OR STATUT NOT IN ('LIVREE', 'COMMANDE', 'ANNULEE'),
            'STATUT_INVALIDE',
            NULL
        ),
        IFF(
            FINANCEMENT IS NULL
            OR FINANCEMENT NOT IN (
                'COMPTANT', 'CREDIT', 'CREDIT_BAIL', 'LOA'
            ),
            'FINANCEMENT_INVALIDE',
            NULL
        )
    ) AS ERREURS,

    ARRAY_CONSTRUCT_COMPACT(
        IFF(
            OCCURRENCES > 1 AND VERSIONS_DISTINCTES = 1,
            'COPIES_METIER_IDENTIQUES',
            NULL
        ),
        IFF(
            VENDEUR_EXISTE
            AND UPPER(TRIM(POSTE_VENDEUR)) <> 'COMMERCIAL',
            'POSTE_VENDEUR_A_VERIFIER',
            NULL
        ),
        IFF(
            VENDEUR_EXISTE
            AND CONCESSION_VENDEUR <> CONCESSION_ID,
            'CONCESSION_VENDEUR_A_VERIFIER',
            NULL
        ),
        IFF(
            MODELE_EXISTE
            AND CATEGORIE_MODELE IN (
                'Tracteur',
                'Moissonneuse-batteuse',
                'Ensileuse',
                'Chargeur télescopique'
            )
            AND HEURES_COMPTEUR IS NULL,
            'COMPTEUR_MOTORISE_ABSENT_OU_INVALIDE',
            NULL
        ),
        IFF(
            NULLIF(
                NULLIF(
                    UPPER(TRIM(
                        RAW_RECORD:HEURES_COMPTEUR::VARCHAR
                    )),
                    ''
                ),
                'NULL'
            ) IS NOT NULL
            AND HEURES_COMPTEUR IS NULL,
            'HEURES_COMPTEUR_NON_CONVERTIBLES',
            NULL
        ),
        IFF(
            NULLIF(
                NULLIF(
                    UPPER(TRIM(
                        RAW_RECORD:MONTANT_REPRISE_HT::VARCHAR
                    )),
                    ''
                ),
                'NULL'
            ) IS NOT NULL
            AND MONTANT_REPRISE_HT IS NULL,
            'REPRISE_NON_CONVERTIBLE',
            NULL
        ),
        IFF(
            MONTANT_REPRISE_HT < 0,
            'REPRISE_NEGATIVE',
            NULL
        ),
        IFF(
            LENGTH(COMMENTAIRE) > 255,
            'COMMENTAIRE_LONG_CONSERVE',
            NULL
        )
    ) AS AVERTISSEMENTS

FROM TMP_VM_RELATIONS v;


-- ============================================================
-- 7. BILAN AVANT PUBLICATION
-- ============================================================

SELECT
    COUNT(*) AS OCCURRENCES_RAW,

    COUNT_IF(
        ARRAY_SIZE(ERREURS) > 0
    ) AS OCCURRENCES_AVEC_ERREUR,

    COUNT_IF(
        ARRAY_SIZE(ERREURS) = 0
        AND RANG_COPIE = 1
    ) AS VENTES_A_PUBLIER,

    COUNT_IF(
        ARRAY_SIZE(ERREURS) = 0
        AND RANG_COPIE > 1
    ) AS COPIES_IDENTIQUES_NON_PUBLIEES

FROM TMP_VM_CONTROLES;


SELECT
    e.VALUE::VARCHAR AS RULE_CODE,
    COUNT(*) AS NOMBRE_OCCURRENCES

FROM TMP_VM_CONTROLES v,
LATERAL FLATTEN(INPUT => v.ERREURS) e

GROUP BY e.VALUE::VARCHAR

ORDER BY RULE_CODE;


SELECT
    VENTE_ID,
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER,
    ERREURS,
    AVERTISSEMENTS

FROM TMP_VM_CONTROLES

WHERE ARRAY_SIZE(ERREURS) > 0
   OR ARRAY_SIZE(AVERTISSEMENTS) > 0

ORDER BY VENTE_ID, SOURCE_FILENAME;


-- ============================================================
-- POINT D'ARRÊT MANUEL
-- ============================================================
-- Vérifier avant toute publication :
--   - fichiers RAW attendus présents ;
--   - référentiels CORE chargés et sans doublons de clés ;
--   - aucun dédoublement dû aux jointures :
--     OCCURRENCES_RAW doit correspondre au nombre de lignes RAW ;
--   - rejets et avertissements compris.
--
-- Aucun contrôle de cohérence avec le parc machines ici :
-- le parc CORE n'est pas encore construit.
-- ============================================================


-- ============================================================
-- 8. PUBLICATION TRANSACTIONNELLE
-- ============================================================
-- En cas d'erreur : ROLLBACK;
-- Ne pas exécuter COMMIT après une erreur.
-- ============================================================

BEGIN TRANSACTION;


INSERT INTO AGRIDOME_CORE.AUDIT.DQ_ISSUES (
    RUN_ID, DETECTED_AT, SOURCE_TABLE, BUSINESS_KEY,
    SEVERITY, RULE_CODE, SOURCE_FILENAME,
    SOURCE_ROW_NUMBER, RAW_RECORD
)
SELECT
    $RUN_ID,
    CURRENT_TIMESTAMP(),
    'AGRIDOME_RAW.VENTES.VENTES_MACHINES',
    v.VENTE_ID,
    'ERROR',
    e.VALUE::VARCHAR,
    v.SOURCE_FILENAME,
    v.SOURCE_ROW_NUMBER,
    v.RAW_RECORD

FROM TMP_VM_CONTROLES v,
LATERAL FLATTEN(INPUT => v.ERREURS) e;


INSERT INTO AGRIDOME_CORE.AUDIT.DQ_ISSUES (
    RUN_ID, DETECTED_AT, SOURCE_TABLE, BUSINESS_KEY,
    SEVERITY, RULE_CODE, SOURCE_FILENAME,
    SOURCE_ROW_NUMBER, RAW_RECORD
)
SELECT
    $RUN_ID,
    CURRENT_TIMESTAMP(),
    'AGRIDOME_RAW.VENTES.VENTES_MACHINES',
    v.VENTE_ID,
    'WARNING',
    a.VALUE::VARCHAR,
    v.SOURCE_FILENAME,
    v.SOURCE_ROW_NUMBER,
    v.RAW_RECORD

FROM TMP_VM_CONTROLES v,
LATERAL FLATTEN(INPUT => v.AVERTISSEMENTS) a;


DELETE FROM AGRIDOME_CORE.VENTES.VENTES_MACHINES;


INSERT INTO AGRIDOME_CORE.VENTES.VENTES_MACHINES (
    VENTE_ID,
    DATE_VENTE,
    CONCESSION_ID,
    CLIENT_ID,
    VENDEUR_ID,
    MODELE_ID,
    NUMERO_SERIE,
    ETAT,
    ANNEE_FABRICATION,
    HEURES_COMPTEUR,
    PRIX_CATALOGUE_HT,
    REMISE_PCT,
    PRIX_VENTE_HT,
    MONTANT_REPRISE_HT,
    MODELE_REPRISE,
    FINANCEMENT,
    STATUT,
    COMMENTAIRE,
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER,
    RAW_LOADED_AT,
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
    ANNEE_FABRICATION,

    IFF(
        HEURES_COMPTEUR >= 0,
        HEURES_COMPTEUR,
        NULL
    ),

    PRIX_CATALOGUE_HT,
    REMISE_PCT,
    PRIX_VENTE_HT,

    IFF(
        MONTANT_REPRISE_HT >= 0,
        MONTANT_REPRISE_HT,
        NULL
    ),

    MODELE_REPRISE,
    FINANCEMENT,
    STATUT,
    COMMENTAIRE,
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER,
    RAW_LOADED_AT,
    CURRENT_TIMESTAMP(),
    $RUN_ID

FROM TMP_VM_CONTROLES

WHERE ARRAY_SIZE(ERREURS) = 0
  AND RANG_COPIE = 1;


COMMIT;


-- ============================================================
-- 9. CONTRÔLES APRÈS PUBLICATION
-- ============================================================

SELECT
    COUNT(*) AS NOMBRE_VENTES,
    COUNT(DISTINCT VENTE_ID) AS IDENTIFIANTS_DISTINCTS,
    MIN(DATE_VENTE) AS PREMIERE_DATE,
    MAX(DATE_VENTE) AS DERNIERE_DATE

FROM AGRIDOME_CORE.VENTES.VENTES_MACHINES;


-- Doit retourner zéro ligne.

SELECT
    VENTE_ID,
    COUNT(*) AS NOMBRE_OCCURRENCES

FROM AGRIDOME_CORE.VENTES.VENTES_MACHINES

GROUP BY VENTE_ID

HAVING COUNT(*) > 1;


-- ECART doit être égal à zéro.

SELECT
    (
        SELECT COUNT(*)
        FROM TMP_VM_CONTROLES
        WHERE ARRAY_SIZE(ERREURS) = 0
          AND RANG_COPIE = 1
    ) AS VENTES_ATTENDUES,

    (
        SELECT COUNT(*)
        FROM AGRIDOME_CORE.VENTES.VENTES_MACHINES
    ) AS VENTES_CORE,

    VENTES_ATTENDUES - VENTES_CORE AS ECART;


-- Ne pas confondre toutes les ventes enregistrées
-- avec les seules ventes livrées.

SELECT
    YEAR(DATE_VENTE) AS ANNEE,
    STATUT,
    COUNT(*) AS NOMBRE_VENTES,
    SUM(PRIX_VENTE_HT) AS TOTAL_PRIX_VENTE_HT

FROM AGRIDOME_CORE.VENTES.VENTES_MACHINES

GROUP BY
    YEAR(DATE_VENTE),
    STATUT

ORDER BY
    ANNEE,
    STATUT;


-- ============================================================
-- 10. BILAN AUDIT
-- ============================================================

SELECT
    SEVERITY,
    RULE_CODE,
    COUNT(*) AS NOMBRE_ANOMALIES,
    COUNT(DISTINCT BUSINESS_KEY) AS IDENTIFIANTS_CONCERNES

FROM AGRIDOME_CORE.AUDIT.DQ_ISSUES

WHERE RUN_ID = $RUN_ID
  AND SOURCE_TABLE = 'AGRIDOME_RAW.VENTES.VENTES_MACHINES'

GROUP BY
    SEVERITY,
    RULE_CODE

ORDER BY
    SEVERITY,
    RULE_CODE;


-- ============================================================
-- FIN DU FICHIER
-- ============================================================
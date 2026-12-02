-- ============================================================
-- CORRECTIF : RATTACHEMENT DES DEUX CLIENTS
-- ============================================================
-- RAW reste inchangé.
-- Seuls les rattachements CORE manquants sont complétés.
-- ============================================================

USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;

USE DATABASE AGRIDOME_CORE;

SET CORRECTION_RUN_ID = (SELECT UUID_STRING());


-- Préparer les corrections attendues.
-- Code postal et département servent de garde-fous.

CREATE OR REPLACE TEMPORARY TABLE TMP_CORRECTIONS_CLIENTS AS

SELECT
    c.CLIENT_ID,
    c.COMMUNE,
    c.CODE_POSTAL,
    c.DEPARTEMENT,

    c.CONCESSION_RATTACHEMENT AS ANCIENNE_CONCESSION,
    r.CONCESSION_ID AS NOUVELLE_CONCESSION

FROM AGRIDOME_CORE.CLIENTS.CLIENTS c

JOIN (
    SELECT
        COLUMN1::VARCHAR AS CLIENT_ID,
        COLUMN2::VARCHAR AS CODE_POSTAL,
        COLUMN3::VARCHAR AS DEPARTEMENT,
        COLUMN4::VARCHAR AS CONCESSION_ID

    FROM VALUES
        ('CLI00233', '15400', '15', 'C04'),
        ('CLI00311', '63720', '63', 'C01')
) r
    ON c.CLIENT_ID = r.CLIENT_ID
   AND c.CODE_POSTAL = r.CODE_POSTAL
   AND c.DEPARTEMENT = r.DEPARTEMENT

WHERE c.CONCESSION_RATTACHEMENT IS NULL

  AND EXISTS (
      SELECT 1

      FROM AGRIDOME_CORE.REFERENTIELS.CONCESSIONS co

      WHERE co.CONCESSION_ID = r.CONCESSION_ID
  );


-- Vérifier les corrections AVANT de poursuivre.
-- Première exécution attendue : les deux clients, une fois chacun.

SELECT *
FROM TMP_CORRECTIONS_CLIENTS
ORDER BY CLIENT_ID;


-- Doit retourner zéro ligne.

SELECT
    CLIENT_ID,
    COUNT(*) AS OCCURRENCES

FROM TMP_CORRECTIONS_CLIENTS

GROUP BY CLIENT_ID

HAVING COUNT(*) > 1;


-- ============================================================
-- POINT D'ARRÊT
-- Continuer seulement si les deux corrections sont conformes.
-- ============================================================

BEGIN TRANSACTION;


-- Tracer la valeur précédente et la correction appliquée.
-- L'objet d'audit ne recopie pas les coordonnées du client.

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
    $CORRECTION_RUN_ID,
    CURRENT_TIMESTAMP(),
    'AGRIDOME_CORE.CLIENTS.CLIENTS',
    CLIENT_ID,
    'WARNING',
    'RATTACHEMENT_COMPLETE_PAR_REFERENTIEL_COMMUNE',
    NULL,
    NULL,

    OBJECT_CONSTRUCT_KEEP_NULL(
        'CLIENT_ID', CLIENT_ID,
        'COMMUNE', COMMUNE,
        'CODE_POSTAL', CODE_POSTAL,
        'DEPARTEMENT', DEPARTEMENT,
        'ANCIENNE_CONCESSION', ANCIENNE_CONCESSION,
        'NOUVELLE_CONCESSION', NOUVELLE_CONCESSION,
        'BASE_CORRECTION', 'Referentiel COMMUNES du projet'
    )

FROM TMP_CORRECTIONS_CLIENTS;


UPDATE AGRIDOME_CORE.CLIENTS.CLIENTS AS c

SET CONCESSION_RATTACHEMENT = r.NOUVELLE_CONCESSION

FROM TMP_CORRECTIONS_CLIENTS r

WHERE c.CLIENT_ID = r.CLIENT_ID
  AND c.CODE_POSTAL = r.CODE_POSTAL
  AND c.DEPARTEMENT = r.DEPARTEMENT
  AND c.CONCESSION_RATTACHEMENT IS NULL;


-- Vérifier dans la transaction :
-- CLI00233 -> C04
-- CLI00311 -> C01

SELECT
    CLIENT_ID,
    COMMUNE,
    CONCESSION_RATTACHEMENT

FROM AGRIDOME_CORE.CLIENTS.CLIENTS

WHERE CLIENT_ID IN ('CLI00233', 'CLI00311')

ORDER BY CLIENT_ID;


-- Exécuter UNE SEULE commande après vérification :

-- COMMIT;

-- OU, si le résultat n'est pas conforme :

-- ROLLBACK;
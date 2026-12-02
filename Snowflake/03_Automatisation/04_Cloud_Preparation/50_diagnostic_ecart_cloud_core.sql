-- =============================================================
-- 50_diagnostic_ecart_cloud_core.sql
-- Lecture seule : aucun changement de données ni création d'objet.
-- Exécuter les deux requêtes séparément dans la même worksheet.
-- =============================================================
-- Constat des exports du 17/11/2026 :
-- Machines : 618 RAW = 4 lignes en erreur + 613 identiques + 1 écart.
-- Pièces : 1335 RAW, 0 erreur, 1335 identiques à CORE, 290 alertes.
-- Aucune NOUVELLE_CLE dans l'export de comparaison transmis.
-- L'écart concerne VM202200483. Ne pas écraser CORE pour ce motif.
-- L'export RAW montre COMMENTAIRE = 'Reprise ' ; le contenu CORE
-- n'est pas présent dans cet export. Le champ exact doit être comparé.
-- Les 18 colonnes métier sont comparées, sans les métadonnées de source.
-- Les vues du script 49 doivent déjà exister.
-- =============================================================

USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;

-- A. Détail exact des colonnes différentes.
-- Comparaison après normalisation (vues du script 49), comme C4.
-- VARIANT conserve les valeurs NULL via OBJECT_CONSTRUCT_KEEP_NULL.
WITH cloud AS (
    SELECT s.VENTE_ID, f.KEY::VARCHAR AS COLONNE,
        f.VALUE AS VALEUR_CLOUD
    FROM AGRIDOME_CORE.CLOUD_PREP.V_MACHINES_UNIQUES s,
    LATERAL FLATTEN(INPUT => OBJECT_CONSTRUCT_KEEP_NULL(
            'VENTE_ID', s.VENTE_ID,
            'DATE_VENTE', s.DATE_VENTE,
            'CONCESSION_ID', s.CONCESSION_ID,
            'CLIENT_ID', s.CLIENT_ID,
            'VENDEUR_ID', s.VENDEUR_ID,
            'MODELE_ID', s.MODELE_ID,
            'NUMERO_SERIE', s.NUMERO_SERIE,
            'ETAT', s.ETAT,
            'ANNEE_FABRICATION', s.ANNEE_FABRICATION,
            'HEURES_COMPTEUR', s.HEURES_COMPTEUR,
            'PRIX_CATALOGUE_HT', s.PRIX_CATALOGUE_HT,
            'REMISE_PCT', s.REMISE_PCT,
            'PRIX_VENTE_HT', s.PRIX_VENTE_HT,
            'MONTANT_REPRISE_HT', s.MONTANT_REPRISE_HT,
            'MODELE_REPRISE', s.MODELE_REPRISE,
            'FINANCEMENT', s.FINANCEMENT,
            'STATUT', s.STATUT,
            'COMMENTAIRE', s.COMMENTAIRE
        )) f
    WHERE s.VENTE_ID = 'VM202200483'
), core AS (
    SELECT t.VENTE_ID, f.KEY::VARCHAR AS COLONNE,
        f.VALUE AS VALEUR_CORE
    FROM AGRIDOME_CORE.VENTES.VENTES_MACHINES t,
    LATERAL FLATTEN(INPUT => OBJECT_CONSTRUCT_KEEP_NULL(
            'VENTE_ID', t.VENTE_ID,
            'DATE_VENTE', t.DATE_VENTE,
            'CONCESSION_ID', t.CONCESSION_ID,
            'CLIENT_ID', t.CLIENT_ID,
            'VENDEUR_ID', t.VENDEUR_ID,
            'MODELE_ID', t.MODELE_ID,
            'NUMERO_SERIE', t.NUMERO_SERIE,
            'ETAT', t.ETAT,
            'ANNEE_FABRICATION', t.ANNEE_FABRICATION,
            'HEURES_COMPTEUR', t.HEURES_COMPTEUR,
            'PRIX_CATALOGUE_HT', t.PRIX_CATALOGUE_HT,
            'REMISE_PCT', t.REMISE_PCT,
            'PRIX_VENTE_HT', t.PRIX_VENTE_HT,
            'MONTANT_REPRISE_HT', t.MONTANT_REPRISE_HT,
            'MODELE_REPRISE', t.MODELE_REPRISE,
            'FINANCEMENT', t.FINANCEMENT,
            'STATUT', t.STATUT,
            'COMMENTAIRE', t.COMMENTAIRE
        )) f
    WHERE t.VENTE_ID = 'VM202200483'
)
SELECT s.VENTE_ID, s.COLONNE, s.VALEUR_CLOUD, t.VALEUR_CORE
FROM cloud s
JOIN core t ON s.VENTE_ID = t.VENTE_ID AND s.COLONNE = t.COLONNE
WHERE s.VALEUR_CLOUD IS DISTINCT FROM t.VALEUR_CORE
ORDER BY s.COLONNE;

-- B. Contexte du commentaire : longueur, contenu entre crochets,
-- et provenance. Le commentaire RAW est également montré avant TRIM.
SELECT 'RAW_AZURE_ORIGINAL' AS ORIGINE, VENTE_ID,
    '[' || COALESCE(COMMENTAIRE, '<NULL>') || ']' AS COMMENTAIRE_VISIBLE,
    LENGTH(COMMENTAIRE) AS LONGUEUR,
    SOURCE_FICHIER AS SOURCE_FILENAME,
    SOURCE_LIGNE AS SOURCE_ROW_NUMBER
FROM AGRIDOME_RAW.AZURE_INGESTION.VENTES_MACHINES_RAW
WHERE VENTE_ID = 'VM202200483'
UNION ALL
SELECT 'CLOUD_PREP_NORMALISE', VENTE_ID,
    '[' || COALESCE(COMMENTAIRE, '<NULL>') || ']',
    LENGTH(COMMENTAIRE), SOURCE_FILENAME, SOURCE_ROW_NUMBER
FROM AGRIDOME_CORE.CLOUD_PREP.V_MACHINES_UNIQUES
WHERE VENTE_ID = 'VM202200483'
UNION ALL
SELECT 'CORE_EXISTANT', VENTE_ID,
    '[' || COALESCE(COMMENTAIRE, '<NULL>') || ']',
    LENGTH(COMMENTAIRE), SOURCE_FILENAME, SOURCE_ROW_NUMBER
FROM AGRIDOME_CORE.VENTES.VENTES_MACHINES
WHERE VENTE_ID = 'VM202200483'
ORDER BY ORIGINE;

-- À transmettre : les résultats A et B, même si A est vide.
-- Aucun UPDATE/MERGE avant arbitrage de la bonne valeur.
-- Les 4 lignes en erreur restent conservées dans RAW ; aucune correction
-- des dates/prix n'est inventée. Le suivi persistant des rejets sera
-- prévu avec le traitement incrémental, pas par suppression en RAW.
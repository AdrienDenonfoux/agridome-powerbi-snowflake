-- ============================================================
-- 28_vues_restitution.sql
-- ============================================================
-- OBJECTIF
--   Exposer des vues de consultation et des synthèses mensuelles.
--
-- PRINCIPES
--   Aucun changement des données métier.
--   Pas de jointure directe entre tables de faits.
--   Colonnes explicites : pas de SELECT *.
--   LEFT JOIN pour ne pas masquer une référence manquante.
--
-- PRÉREQUIS
--   Publications MART validées.
--   Contrôles du fichier 27 satisfaisants.
--
-- ATTENTION
--   Les CREATE VIEW sont des opérations DDL.
--   Ne pas exécuter au milieu d'une transaction métier ouverte.
--   Les créations ne forment pas une publication atomique.
-- ============================================================


-- ============================================================
-- 0. CONTEXTE
-- ============================================================

USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;

USE DATABASE AGRIDOME_MART;


-- ============================================================
-- 1. VÉRIFIER LES STRUCTURES
-- ============================================================
-- Exécuter cette section d'abord.
-- Vérifier les colonnes utilisées dans les vues ci-dessous.
-- ============================================================

DESCRIBE TABLE AGRIDOME_MART.VENTES.FACT_VENTES_MACHINES;

DESCRIBE TABLE AGRIDOME_MART.VENTES.FACT_VENTES_PIECES;

DESCRIBE TABLE AGRIDOME_MART.ATELIERS.FACT_INTERVENTIONS;

DESCRIBE TABLE AGRIDOME_MART.TELEMETRIE.FACT_TELEMETRIE_JOUR;

DESCRIBE TABLE AGRIDOME_MART.DIMENSIONS.DIM_CLIENT;

DESCRIBE TABLE AGRIDOME_MART.DIMENSIONS.DIM_CONCESSION;


-- ============================================================
-- POINT D'ARRÊT
-- Continuer seulement si les noms correspondent.
-- ============================================================


-- ============================================================
-- 2. SCHÉMA DE RESTITUTION
-- ============================================================

CREATE SCHEMA IF NOT EXISTS AGRIDOME_MART.RESTITUTION;

USE SCHEMA RESTITUTION;


-- ============================================================
-- 3. VENTES DE MACHINES : DÉTAIL
-- ============================================================
-- Grain : une ligne par VENTE_ID.
--
-- La concession affichée est celle de la vente.
-- Le rattachement client actuel reste une colonne distincte.
-- ============================================================

CREATE OR REPLACE VIEW V_VENTES_MACHINES
COPY GRANTS
AS

SELECT
    f.VENTE_ID,
    f.DATE_VENTE,
    DATE_TRUNC('MONTH', f.DATE_VENTE)::DATE AS MOIS_VENTE,

    f.CONCESSION_ID AS CONCESSION_VENTE_ID,
    co.NOM_CONCESSION AS NOM_CONCESSION_VENTE,

    f.CLIENT_ID,
    cl.RAISON_SOCIALE,
    cl.COMMUNE AS COMMUNE_CLIENT,
    cl.DEPARTEMENT AS DEPARTEMENT_CLIENT,
    cl.ORIENTATION AS ORIENTATION_CLIENT,

    cl.CONCESSION_RATTACHEMENT_ID
        AS CONCESSION_CLIENT_ACTUELLE_ID,

    f.NB_VENTES_LIVREES,
    f.MONTANT_VENTES_LIVREES_HT,

    CASE
        WHEN f.CLIENT_ID IS NULL
            THEN 'CLIENT_NON_RENSEIGNE'
        WHEN cl.CLIENT_ID IS NULL
            THEN 'CLIENT_NON_RETROUVE'
        ELSE 'CLIENT_IDENTIFIE'
    END AS QUALITE_LIEN_CLIENT

FROM AGRIDOME_MART.VENTES.FACT_VENTES_MACHINES f

LEFT JOIN AGRIDOME_MART.DIMENSIONS.DIM_CONCESSION co
    ON f.CONCESSION_ID = co.CONCESSION_ID

LEFT JOIN AGRIDOME_MART.DIMENSIONS.DIM_CLIENT cl
    ON f.CLIENT_ID = cl.CLIENT_ID;


-- ============================================================
-- 4. VENTES DE PIÈCES : DÉTAIL
-- ============================================================
-- Grain : une ligne par LIGNE_ID.
--
-- CLIENT_ID NULL est autorisé pour les ventes comptoir.
-- Les quantités de retour restent négatives.
-- ============================================================

CREATE OR REPLACE VIEW V_VENTES_PIECES
COPY GRANTS
AS

SELECT
    f.LIGNE_ID,
    f.TICKET_ID,
    f.DATE_TICKET,

    DATE_TRUNC('MONTH', f.DATE_TICKET)::DATE AS MOIS_TICKET,

    f.CONCESSION_ID AS CONCESSION_VENTE_ID,
    co.NOM_CONCESSION AS NOM_CONCESSION_VENTE,

    f.CLIENT_ID,
    cl.RAISON_SOCIALE,
    cl.COMMUNE AS COMMUNE_CLIENT,
    cl.DEPARTEMENT AS DEPARTEMENT_CLIENT,
    cl.ORIENTATION AS ORIENTATION_CLIENT,

    cl.CONCESSION_RATTACHEMENT_ID
        AS CONCESSION_CLIENT_ACTUELLE_ID,

    f.PIECE_REF,
    f.TYPE_LIGNE,
    f.CANAL,

    f.QUANTITE,
    f.PRIX_UNITAIRE_HT,
    f.REMISE_PCT,
    f.MONTANT_NET_HT,

    f.NB_LIGNES,
    f.NB_LIGNES_VENTE,
    f.NB_LIGNES_RETOUR,

    f.QUANTITE_VENDUE,
    f.QUANTITE_RETOUR_ABS,

    f.MONTANT_VENTES_HT,
    f.MONTANT_RETOURS_HT,

    CASE
        WHEN f.CLIENT_ID IS NULL
            THEN 'CLIENT_NON_IDENTIFIE'
        WHEN cl.CLIENT_ID IS NULL
            THEN 'CLIENT_NON_RETROUVE'
        ELSE 'CLIENT_IDENTIFIE'
    END AS QUALITE_LIEN_CLIENT

FROM AGRIDOME_MART.VENTES.FACT_VENTES_PIECES f

LEFT JOIN AGRIDOME_MART.DIMENSIONS.DIM_CONCESSION co
    ON f.CONCESSION_ID = co.CONCESSION_ID

LEFT JOIN AGRIDOME_MART.DIMENSIONS.DIM_CLIENT cl
    ON f.CLIENT_ID = cl.CLIENT_ID;


-- ============================================================
-- 5. INTERVENTIONS : DÉTAIL
-- ============================================================
-- Grain : une ligne par OR_ID.
--
-- La valorisation n'est pas présentée comme du CA facturé.
-- Aucun filtre implicite sur les interventions ouvertes.
-- ============================================================

CREATE OR REPLACE VIEW V_INTERVENTIONS
COPY GRANTS
AS

SELECT
    f.OR_ID,
    f.DATE_OUVERTURE,
    f.DATE_CLOTURE,

    DATE_TRUNC('MONTH', f.DATE_OUVERTURE)::DATE
        AS MOIS_OUVERTURE,

    f.CONCESSION_ID AS CONCESSION_INTERVENTION_ID,
    co.NOM_CONCESSION AS NOM_CONCESSION_INTERVENTION,

    f.CLIENT_ID,
    cl.RAISON_SOCIALE,
    cl.COMMUNE AS COMMUNE_CLIENT,
    cl.DEPARTEMENT AS DEPARTEMENT_CLIENT,

    f.NUMERO_SERIE,
    f.TECHNICIEN_ID,

    f.TEMPS_MO_H,
    f.VALORISATION_TOTALE_HT,

    CASE
        WHEN f.DATE_CLOTURE IS NULL
            THEN 'NON_CLOTURE'
        ELSE 'CLOTURE'
    END AS ETAT_CLOTURE,

    CASE
        WHEN f.CLIENT_ID IS NULL
            THEN 'CLIENT_NON_RENSEIGNE'
        WHEN cl.CLIENT_ID IS NULL
            THEN 'CLIENT_NON_RETROUVE'
        ELSE 'CLIENT_IDENTIFIE'
    END AS QUALITE_LIEN_CLIENT

FROM AGRIDOME_MART.ATELIERS.FACT_INTERVENTIONS f

LEFT JOIN AGRIDOME_MART.DIMENSIONS.DIM_CONCESSION co
    ON f.CONCESSION_ID = co.CONCESSION_ID

LEFT JOIN AGRIDOME_MART.DIMENSIONS.DIM_CLIENT cl
    ON f.CLIENT_ID = cl.CLIENT_ID;


-- ============================================================
-- 6. TÉLÉMÉTRIE JOURNALIÈRE
-- ============================================================
-- Grain : NUMERO_SERIE + DATE_JOUR_UTC.
--
-- Exposer somme et nombre de mesures permet de recalculer
-- une moyenne pondérée à n'importe quel niveau.
-- Aucune température absente n'est remplacée par zéro.
-- ============================================================

CREATE OR REPLACE VIEW V_TELEMETRIE_JOUR
COPY GRANTS
AS

SELECT
    f.NUMERO_SERIE,
    f.DATE_JOUR_UTC,

    DATE_TRUNC('MONTH', f.DATE_JOUR_UTC)::DATE AS MOIS_UTC,

    f.NB_MESSAGES,
    f.NB_MESURES_TEMPERATURE,
    f.SOMME_TEMP_LIQUIDE_C,

    f.SOMME_TEMP_LIQUIDE_C
        / NULLIF(f.NB_MESURES_TEMPERATURE, 0)
        AS TEMP_LIQUIDE_MOYENNE_C

FROM AGRIDOME_MART.TELEMETRIE.FACT_TELEMETRIE_JOUR f;


-- ============================================================
-- 7. SYNTHÈSE MENSUELLE : MACHINES
-- ============================================================
-- Grain : mois + concession de vente.
--
-- NB_LIGNES_VENTES contient toutes les lignes du fait.
-- NB_VENTES_LIVREES ne compte que les ventes livrées.
-- ============================================================

CREATE OR REPLACE VIEW V_VENTES_MACHINES_MOIS
COPY GRANTS
AS

SELECT
    MOIS_VENTE,
    CONCESSION_VENTE_ID,
    NOM_CONCESSION_VENTE,

    COUNT(*) AS NB_LIGNES_VENTES,
    SUM(NB_VENTES_LIVREES) AS NB_VENTES_LIVREES,

    SUM(MONTANT_VENTES_LIVREES_HT)
        AS MONTANT_VENTES_LIVREES_HT,

    SUM(MONTANT_VENTES_LIVREES_HT)
        / NULLIF(SUM(NB_VENTES_LIVREES), 0)
        AS PRIX_MOYEN_VENTE_LIVREE_HT

FROM AGRIDOME_MART.RESTITUTION.V_VENTES_MACHINES

GROUP BY
    MOIS_VENTE,
    CONCESSION_VENTE_ID,
    NOM_CONCESSION_VENTE;


-- ============================================================
-- 8. SYNTHÈSE MENSUELLE : PIÈCES
-- ============================================================
-- Grain : mois + concession de vente.
--
-- MONTANT_RETOURS_HT reste négatif.
-- Net = ventes + retours.
--
-- Ne pas assimiler le nombre de lignes au nombre de tickets.
-- Aucun nombre de tickets distincts n'est exposé ici.
-- ============================================================

CREATE OR REPLACE VIEW V_VENTES_PIECES_MOIS
COPY GRANTS
AS

SELECT
    MOIS_TICKET,
    CONCESSION_VENTE_ID,
    NOM_CONCESSION_VENTE,

    SUM(NB_LIGNES) AS NB_LIGNES,
    SUM(NB_LIGNES_VENTE) AS NB_LIGNES_VENTE,
    SUM(NB_LIGNES_RETOUR) AS NB_LIGNES_RETOUR,

    SUM(QUANTITE_VENDUE) AS QUANTITE_VENDUE,
    SUM(QUANTITE_RETOUR_ABS) AS QUANTITE_RETOUR_ABS,

    SUM(MONTANT_VENTES_HT) AS MONTANT_VENTES_HT,
    SUM(MONTANT_RETOURS_HT) AS MONTANT_RETOURS_HT,
    SUM(MONTANT_NET_HT) AS MONTANT_NET_HT,

    SUM(
        IFF(QUALITE_LIEN_CLIENT = 'CLIENT_NON_IDENTIFIE', 1, 0)
    ) AS NB_LIGNES_SANS_CLIENT

FROM AGRIDOME_MART.RESTITUTION.V_VENTES_PIECES

GROUP BY
    MOIS_TICKET,
    CONCESSION_VENTE_ID,
    NOM_CONCESSION_VENTE;


-- ============================================================
-- 9. SYNTHÈSE MENSUELLE : ATELIER
-- ============================================================
-- Grain : mois d'ouverture + concession d'intervention.
--
-- Les mesures sont rattachées au mois d'ouverture de l'OR,
-- pas au mois de réalisation ou de facturation.
--
-- Les nombres ouverts/clôturés reflètent la situation présente,
-- pas un état historique de fin de mois.
-- ============================================================

CREATE OR REPLACE VIEW V_ACTIVITE_ATELIER_MOIS
COPY GRANTS
AS

SELECT
    MOIS_OUVERTURE,
    CONCESSION_INTERVENTION_ID,
    NOM_CONCESSION_INTERVENTION,

    COUNT(*) AS NB_OR,

    SUM(IFF(ETAT_CLOTURE = 'CLOTURE', 1, 0))
        AS NB_OR_CLOTURES,

    SUM(IFF(ETAT_CLOTURE = 'NON_CLOTURE', 1, 0))
        AS NB_OR_NON_CLOTURES,

    SUM(TEMPS_MO_H) AS TOTAL_HEURES_MO,

    SUM(VALORISATION_TOTALE_HT)
        AS VALORISATION_TOTALE_HT

FROM AGRIDOME_MART.RESTITUTION.V_INTERVENTIONS

GROUP BY
    MOIS_OUVERTURE,
    CONCESSION_INTERVENTION_ID,
    NOM_CONCESSION_INTERVENTION;


-- ============================================================
-- 10. CONTRÔLER LES VOLUMES DES VUES DE DÉTAIL
-- ============================================================
-- Les quatre écarts doivent être égaux à zéro.
-- Un écart positif peut indiquer une dimension dupliquée.
-- ============================================================

WITH VOLUMES AS (

    SELECT
        'VENTES_MACHINES' AS DOMAINE,

        (SELECT COUNT(*)
         FROM AGRIDOME_MART.VENTES.FACT_VENTES_MACHINES)
            AS NB_FAIT,

        (SELECT COUNT(*)
         FROM AGRIDOME_MART.RESTITUTION.V_VENTES_MACHINES)
            AS NB_VUE

    UNION ALL

    SELECT
        'VENTES_PIECES',

        (SELECT COUNT(*)
         FROM AGRIDOME_MART.VENTES.FACT_VENTES_PIECES),

        (SELECT COUNT(*)
         FROM AGRIDOME_MART.RESTITUTION.V_VENTES_PIECES)

    UNION ALL

    SELECT
        'INTERVENTIONS',

        (SELECT COUNT(*)
         FROM AGRIDOME_MART.ATELIERS.FACT_INTERVENTIONS),

        (SELECT COUNT(*)
         FROM AGRIDOME_MART.RESTITUTION.V_INTERVENTIONS)

    UNION ALL

    SELECT
        'TELEMETRIE_JOUR',

        (SELECT COUNT(*)
         FROM AGRIDOME_MART.TELEMETRIE.FACT_TELEMETRIE_JOUR),

        (SELECT COUNT(*)
         FROM AGRIDOME_MART.RESTITUTION.V_TELEMETRIE_JOUR)
)

SELECT
    DOMAINE,
    NB_FAIT,
    NB_VUE,
    NB_VUE - NB_FAIT AS ECART,
    IFF(NB_FAIT = NB_VUE, 'OK', 'ANOMALIE') AS STATUT

FROM VOLUMES

ORDER BY DOMAINE;


-- ============================================================
-- 11. CONTRÔLER LES LIENS CLIENTS
-- ============================================================
-- Doit retourner zéro ligne.
--
-- Les clients non identifiés des ventes comptoir sont exclus :
-- leur absence est autorisée.
-- ============================================================

SELECT
    'VENTES_MACHINES' AS DOMAINE,
    VENTE_ID AS CLE_METIER,
    QUALITE_LIEN_CLIENT

FROM AGRIDOME_MART.RESTITUTION.V_VENTES_MACHINES

WHERE QUALITE_LIEN_CLIENT <> 'CLIENT_IDENTIFIE'

UNION ALL

SELECT
    'VENTES_PIECES',
    LIGNE_ID,
    QUALITE_LIEN_CLIENT

FROM AGRIDOME_MART.RESTITUTION.V_VENTES_PIECES

WHERE QUALITE_LIEN_CLIENT = 'CLIENT_NON_RETROUVE'

UNION ALL

SELECT
    'INTERVENTIONS',
    OR_ID,
    QUALITE_LIEN_CLIENT

FROM AGRIDOME_MART.RESTITUTION.V_INTERVENTIONS

WHERE QUALITE_LIEN_CLIENT <> 'CLIENT_IDENTIFIE';


-- ============================================================
-- 12. CONTRÔLER L'IDENTITÉ COMPTABLE DES PIÈCES
-- ============================================================
-- Doit retourner zéro ligne.
-- Ce contrôle inclut les montants NULL comme anomalies.
-- ============================================================

SELECT
    MOIS_TICKET,
    CONCESSION_VENTE_ID,
    MONTANT_VENTES_HT,
    MONTANT_RETOURS_HT,
    MONTANT_NET_HT

FROM AGRIDOME_MART.RESTITUTION.V_VENTES_PIECES_MOIS

WHERE MONTANT_NET_HT IS NULL
   OR MONTANT_VENTES_HT IS NULL
   OR MONTANT_RETOURS_HT IS NULL
   OR MONTANT_NET_HT
        <> MONTANT_VENTES_HT + MONTANT_RETOURS_HT;


-- ============================================================
-- 13. PREMIÈRES CONSULTATIONS
-- ============================================================

-- Machines : ventes livrées par mois et concession.

SELECT
    MOIS_VENTE,
    NOM_CONCESSION_VENTE,
    NB_VENTES_LIVREES,
    MONTANT_VENTES_LIVREES_HT,
    ROUND(PRIX_MOYEN_VENTE_LIVREE_HT, 2)
        AS PRIX_MOYEN_VENTE_LIVREE_HT

FROM AGRIDOME_MART.RESTITUTION.V_VENTES_MACHINES_MOIS

ORDER BY MOIS_VENTE, NOM_CONCESSION_VENTE;


-- Pièces : ventes, retours et montant net.

SELECT
    MOIS_TICKET,
    NOM_CONCESSION_VENTE,
    NB_LIGNES,
    MONTANT_VENTES_HT,
    MONTANT_RETOURS_HT,
    MONTANT_NET_HT

FROM AGRIDOME_MART.RESTITUTION.V_VENTES_PIECES_MOIS

ORDER BY MOIS_TICKET, NOM_CONCESSION_VENTE;


-- Atelier : activité regroupée par mois d'ouverture.

SELECT
    MOIS_OUVERTURE,
    NOM_CONCESSION_INTERVENTION,
    NB_OR,
    NB_OR_CLOTURES,
    NB_OR_NON_CLOTURES,
    TOTAL_HEURES_MO,
    VALORISATION_TOTALE_HT

FROM AGRIDOME_MART.RESTITUTION.V_ACTIVITE_ATELIER_MOIS

ORDER BY MOIS_OUVERTURE, NOM_CONCESSION_INTERVENTION;


-- Télémétrie : moyenne mensuelle pondérée par les mesures.
-- Ne pas utiliser AVG(TEMP_LIQUIDE_MOYENNE_C) :
-- les journées peuvent contenir des nombres de mesures différents.

SELECT
    MOIS_UTC,
    NUMERO_SERIE,

    SUM(NB_MESSAGES) AS NB_MESSAGES,

    SUM(NB_MESURES_TEMPERATURE)
        AS NB_MESURES_TEMPERATURE,

    ROUND(
        SUM(SOMME_TEMP_LIQUIDE_C)
            / NULLIF(SUM(NB_MESURES_TEMPERATURE), 0),
        2
    ) AS TEMP_LIQUIDE_MOYENNE_C

FROM AGRIDOME_MART.RESTITUTION.V_TELEMETRIE_JOUR

GROUP BY
    MOIS_UTC,
    NUMERO_SERIE

ORDER BY
    MOIS_UTC,
    NUMERO_SERIE;


-- ============================================================
-- FIN DU FICHIER
-- ============================================================
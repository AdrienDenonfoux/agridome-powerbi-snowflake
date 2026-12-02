-- ============================================================
-- 35_documentation_restitution.sql
-- ============================================================
-- OBJECTIF
--   Documenter les vues et les principaux indicateurs.
--
-- PREREQUIS
--   Vues des fichiers 28, 32, 33 et 34 disponibles.
--
-- OPERATIONS
--   Commentaires sur les vues existantes.
--   Creation d'une vue statique de documentation.
--   Verification des colonnes documentees.
--   Lecture du dictionnaire accordee a la direction.
--
-- Aucune modification des donnees metier.
-- Aucun masquage ou filtrage ajoute.
--
-- Les commentaires de vues existantes sont remplaces.
-- Executer hors transaction metier ouverte.
-- ============================================================


-- ============================================================
-- 0. CONTEXTE
-- ============================================================

USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;

USE DATABASE AGRIDOME_MART;
USE SCHEMA RESTITUTION;


-- ============================================================
-- 1. VERIFIER LA PRESENCE DES VUES
-- ============================================================
-- Doit retourner zero ligne.
-- ============================================================

WITH ATTENDUES AS (

    SELECT COLUMN1::VARCHAR AS NOM_VUE

    FROM VALUES
        ('V_VENTES_MACHINES'),
        ('V_VENTES_PIECES'),
        ('V_INTERVENTIONS'),
        ('V_TELEMETRIE_JOUR'),
        ('V_VENTES_MACHINES_MOIS'),
        ('V_VENTES_PIECES_MOIS'),
        ('V_ACTIVITE_ATELIER_MOIS'),
        ('V_PILOTAGE_MENSUEL'),
        ('V_PILOTAGE_ANNUEL'),
        ('V_COMPARAISON_ANNUELLE')
)

SELECT
    a.NOM_VUE AS VUE_ABSENTE

FROM ATTENDUES a

LEFT JOIN AGRIDOME_MART.INFORMATION_SCHEMA.TABLES t
    ON t.TABLE_SCHEMA = 'RESTITUTION'
   AND t.TABLE_NAME = a.NOM_VUE
   AND t.TABLE_TYPE = 'VIEW'

WHERE t.TABLE_NAME IS NULL;


-- ============================================================
-- POINT D'ARRET
-- Ne pas poursuivre si une vue attendue est absente.
-- ============================================================


-- ============================================================
-- 2. DOCUMENTER LES VUES DE DETAIL
-- ============================================================

COMMENT ON VIEW
    AGRIDOME_MART.RESTITUTION.V_VENTES_MACHINES

IS
    'Grain : une vente par VENTE_ID. Indicateurs de ventes livrees. Concession de vente distincte du rattachement actuel du client. Descriptions clients courantes, non historisees.';


COMMENT ON VIEW
    AGRIDOME_MART.RESTITUTION.V_VENTES_PIECES

IS
    'Grain : une ligne de ticket par LIGNE_ID. Retours conserves avec quantites et montants signes. Client absent autorise pour les ventes comptoir. Nombre de lignes different du nombre de tickets.';


COMMENT ON VIEW
    AGRIDOME_MART.RESTITUTION.V_INTERVENTIONS

IS
    'Grain : un ordre de reparation par OR_ID. Valorisation distincte du chiffre affaires facture. Etat de cloture actuel. Les informations clients proviennent de la dimension courante.';


COMMENT ON VIEW
    AGRIDOME_MART.RESTITUTION.V_TELEMETRIE_JOUR

IS
    'Grain : une machine et un jour UTC. Temperature moyenne issue de la somme des temperatures divisee par le nombre de mesures disponibles. Pour agreger plusieurs jours, recalculer ce ratio sur les sommes.';


-- ============================================================
-- 3. DOCUMENTER LES SYNTHESES MENSUELLES
-- ============================================================

COMMENT ON VIEW
    AGRIDOME_MART.RESTITUTION.V_VENTES_MACHINES_MOIS

IS
    'Grain : mois et concession de vente. Quantites et montants des machines livrees. Prix moyen a recalculer depuis les montants et quantites lors de toute agregation supplementaire.';


COMMENT ON VIEW
    AGRIDOME_MART.RESTITUTION.V_VENTES_PIECES_MOIS

IS
    'Grain : mois et concession de vente. Montant net egal aux ventes plus les retours deja negatifs. Aucune marge historique calculee. Les nombres de lignes ne representent pas des nombres de tickets.';


COMMENT ON VIEW
    AGRIDOME_MART.RESTITUTION.V_ACTIVITE_ATELIER_MOIS

IS
    'Grain : mois ouverture des OR et concession intervention. Mesures rattachees aux cohortes ouverture. Les nombres ouverts et clotures refletent leur situation actuelle, pas un stock historique de fin de mois. Valorisation non assimilee au CA facture.';


-- ============================================================
-- 4. DOCUMENTER LES VUES DE PILOTAGE
-- ============================================================

COMMENT ON VIEW
    AGRIDOME_MART.RESTITUTION.V_PILOTAGE_MENSUEL

IS
    'Grain : mois et concession. Rapprochement des syntheses machines, pieces et atelier sans jointure entre faits detailles. Domaine absent conserve avec mesures NULL. Aucun total global melangeant ventes et valorisation atelier.';


COMMENT ON VIEW
    AGRIDOME_MART.RESTITUTION.V_PILOTAGE_ANNUEL

IS
    'Grain : annee et concession. Totaux annuels et ratios recalcules sur ces totaux. Nombre et liste des mois representes par domaine. Douze mois representes ne certifient pas la completude des chargements.';


COMMENT ON VIEW
    AGRIDOME_MART.RESTITUTION.V_COMPARAISON_ANNUELLE

IS
    'Grain : annee, concession et indicateur. Comparaison avec N-1 uniquement sur les memes mois representes. Pourcentage disponible seulement avec une base N-1 positive. Ne pas additionner les valeurs entre indicateurs ou unites.';


-- ============================================================
-- 5. CREER LE DICTIONNAIRE DES PRINCIPAUX INDICATEURS
-- ============================================================
-- Documentation statique, sans copie de donnees clients.
--
-- Ce dictionnaire documente une selection d'indicateurs :
-- ce n'est pas un inventaire exhaustif de toutes les colonnes.
-- ============================================================

CREATE OR REPLACE VIEW
    AGRIDOME_MART.RESTITUTION.V_DICTIONNAIRE_INDICATEURS

COPY GRANTS

AS

SELECT
    COLUMN1::VARCHAR AS NOM_VUE,
    COLUMN2::VARCHAR AS NOM_COLONNE,
    COLUMN3::VARCHAR AS DEFINITION_METIER,
    COLUMN4::VARCHAR AS GRAIN,
    COLUMN5::VARCHAR AS UNITE,
    COLUMN6::VARCHAR AS REGLE_AGREGATION,
    COLUMN7::VARCHAR AS LIMITE_INTERPRETATION

FROM VALUES

(
    'V_PILOTAGE_MENSUEL',
    'NB_MACHINES_LIVREES',
    'Nombre de machines livrees selon les indicateurs du fait MART.',
    'Mois et concession',
    'Nombre',
    'Somme des valeurs sur des periodes et concessions disjointes.',
    'Ne compte pas toutes les lignes de commandes et annulations.'
),

(
    'V_PILOTAGE_MENSUEL',
    'VENTES_MACHINES_LIVREES_HT',
    'Montant HT des ventes de machines livrees.',
    'Mois et concession',
    'EUR HT',
    'Somme des valeurs.',
    'Ne constitue pas une preuve de comptabilisation.'
),

(
    'V_PILOTAGE_MENSUEL',
    'VENTES_PIECES_NETTES_HT',
    'Montant des ventes de pieces apres prise en compte des retours signes.',
    'Mois et concession',
    'EUR HT',
    'Somme des valeurs.',
    'Ne represente pas une marge.'
),

(
    'V_PILOTAGE_MENSUEL',
    'RETOURS_PIECES_HT',
    'Montant signe des retours de pieces, normalement negatif ou nul.',
    'Mois et concession',
    'EUR HT',
    'Somme des valeurs en conservant leur signe.',
    'Ne pas soustraire a nouveau ce montant du net.'
),

(
    'V_PILOTAGE_MENSUEL',
    'VALORISATION_OR_OUVERTS_DANS_LE_MOIS_HT',
    'Valorisation des OR regroupes selon leur mois ouverture.',
    'Mois ouverture et concession',
    'EUR HT',
    'Somme des valeurs sur des cohortes disjointes.',
    'Ni CA facture du mois ni mesure du travail realise pendant le mois.'
),

(
    'V_PILOTAGE_ANNUEL',
    'PRIX_MOYEN_MACHINE_LIVREE_HT',
    'Montant des machines livrees divise par leur nombre.',
    'Annee et concession',
    'EUR HT par machine',
    'Recalculer somme des montants divisee par somme des quantites.',
    'Ne pas sommer ni moyenner directement les prix moyens.'
),

(
    'V_PILOTAGE_ANNUEL',
    'NB_MOIS_PIECES',
    'Nombre de mois possedant une ligne de synthese pieces.',
    'Annee et concession',
    'Nombre de mois',
    'Ne pas sommer entre concessions pour mesurer une couverture calendaire.',
    'Presence de donnees ne signifie pas chargement complet.'
),

(
    'V_TELEMETRIE_JOUR',
    'TEMP_LIQUIDE_MOYENNE_C',
    'Somme des temperatures disponibles divisee par leur nombre.',
    'Machine et jour UTC',
    'Degres Celsius',
    'Recalculer somme des temperatures divisee par somme des nombres de mesures.',
    'Ne pas utiliser une moyenne simple des moyennes journalieres.'
),

(
    'V_COMPARAISON_ANNUELLE',
    'ECART_VALEUR',
    'Valeur N moins valeur N-1 lorsque les periodes sont comparables.',
    'Annee, concession et indicateur',
    'Unite indiquee dans la colonne UNITE',
    'Ne pas sommer entre indicateurs. Pour un indicateur additif, verifier les perimetres avant toute somme.',
    'NULL lorsque la comparaison est indisponible.'
),

(
    'V_COMPARAISON_ANNUELLE',
    'EVOLUTION_PCT',
    'Cent fois ecart de valeur divise par une base N-1 strictement positive.',
    'Annee, concession et indicateur',
    'Pourcentage',
    'Recalculer depuis les totaux comparables N et N-1.',
    'NULL pour des periodes non comparables ou une base N-1 nulle ou negative.'
);


COMMENT ON VIEW
    AGRIDOME_MART.RESTITUTION.V_DICTIONNAIRE_INDICATEURS

IS
    'Dictionnaire statique des principaux indicateurs de restitution. Grain : nom de vue et nom de colonne. Definitions, unites, regles agregation et limites interpretation.';


-- ============================================================
-- 6. VERIFIER LES REFERENCES DU DICTIONNAIRE
-- ============================================================
-- Doit retourner zero ligne.
--
-- Une ligne signifie que le nom de vue ou de colonne
-- documente ne correspond pas a la structure disponible.
-- ============================================================

SELECT
    d.NOM_VUE,
    d.NOM_COLONNE

FROM AGRIDOME_MART.RESTITUTION.V_DICTIONNAIRE_INDICATEURS d

LEFT JOIN AGRIDOME_MART.INFORMATION_SCHEMA.COLUMNS c
    ON c.TABLE_SCHEMA = 'RESTITUTION'
   AND c.TABLE_NAME = d.NOM_VUE
   AND c.COLUMN_NAME = d.NOM_COLONNE

WHERE c.COLUMN_NAME IS NULL;


-- ============================================================
-- 7. VERIFIER LE GRAIN DU DICTIONNAIRE
-- ============================================================
-- Doit retourner zero ligne.
-- ============================================================

SELECT
    NOM_VUE,
    NOM_COLONNE,
    COUNT(*) AS OCCURRENCES

FROM AGRIDOME_MART.RESTITUTION.V_DICTIONNAIRE_INDICATEURS

GROUP BY
    NOM_VUE,
    NOM_COLONNE

HAVING COUNT(*) > 1
    OR NOM_VUE IS NULL
    OR NOM_COLONNE IS NULL;


-- ============================================================
-- POINT D'ARRET
-- Corriger les references ou doublons avant de poursuivre.
-- ============================================================


-- ============================================================
-- 8. AUTORISER LA DIRECTION
-- ============================================================

USE ROLE SECURITYADMIN;

GRANT SELECT
    ON VIEW AGRIDOME_MART.RESTITUTION.V_DICTIONNAIRE_INDICATEURS
    TO ROLE AGRIDOME_DIRECTION;


-- ============================================================
-- 9. CONSULTER LES DESCRIPTIONS DES VUES
-- ============================================================

USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;

SELECT
    TABLE_NAME AS NOM_VUE,
    COMMENT AS DESCRIPTION

FROM AGRIDOME_MART.INFORMATION_SCHEMA.TABLES

WHERE TABLE_SCHEMA = 'RESTITUTION'
  AND TABLE_TYPE = 'VIEW'

ORDER BY TABLE_NAME;


-- ============================================================
-- 10. CONSULTER LE DICTIONNAIRE
-- ============================================================

SELECT
    NOM_VUE,
    NOM_COLONNE,
    DEFINITION_METIER,
    GRAIN,
    UNITE,
    REGLE_AGREGATION,
    LIMITE_INTERPRETATION

FROM AGRIDOME_MART.RESTITUTION.V_DICTIONNAIRE_INDICATEURS

ORDER BY
    NOM_VUE,
    NOM_COLONNE;


-- ============================================================
-- FIN DU FICHIER
-- ============================================================
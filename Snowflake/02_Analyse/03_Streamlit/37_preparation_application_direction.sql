-- ============================================================
-- 37_preparation_application_direction.sql
-- ============================================================
-- OBJECTIF
--   Preparer le schema et le role proprietaire du tableau de bord.
--
-- Cette etape :
--   cree un schema applicatif ;
--   cree un role proprietaire dedie ;
--   accorde les droits techniques necessaires ;
--   accorde SELECT sur quatre vues de restitution.
--
-- Cette etape NE :
--   cree PAS encore l'application Streamlit ;
--   lance PAS l'application ;
--   cree PAS de warehouse ;
--   cree PAS de compute pool ;
--   modifie PAS les roles metier existants ;
--   donne PAS acces aux tables RAW, CORE ou AUDIT.
--
-- RUNTIME PREVU
--   Warehouse runtime, utilisant WH_LOAD.
--
-- IMPORTANT
--   Le role proprietaire pourra creer des objets applicatifs
--   dans le schema APPLICATIONS.
--
--   Ne pas attribuer ce role aux simples lecteurs.
--   Il est destine au developpeur/proprietaire de l'application.
--
--   IF NOT EXISTS ne retire aucun droit preexistant.
--   Examiner le role et le schema s'ils existent deja.
--
-- Executer hors transaction metier ouverte.
-- ============================================================


-- ============================================================
-- 0. VERIFIER LES QUATRE VUES SOURCES
-- ============================================================

USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;

USE DATABASE AGRIDOME_MART;
USE SCHEMA RESTITUTION;


-- Doit retourner zero ligne.

WITH ATTENDUES AS (

    SELECT COLUMN1::VARCHAR AS NOM_VUE

    FROM VALUES
        ('V_PILOTAGE_MENSUEL'),
        ('V_PILOTAGE_ANNUEL'),
        ('V_COMPARAISON_ANNUELLE'),
        ('V_DICTIONNAIRE_INDICATEURS')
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
-- Ne pas poursuivre si une vue source est absente.
-- ============================================================


-- ============================================================
-- 1. CREER LE SCHEMA APPLICATIF
-- ============================================================
-- Separer les applications des vues de restitution.
-- ============================================================

CREATE SCHEMA IF NOT EXISTS AGRIDOME_MART.APPLICATIONS;


-- Verifier les autorisations existantes sur le schema.

SHOW GRANTS ON SCHEMA AGRIDOME_MART.APPLICATIONS;


-- ============================================================
-- 2. CREER LE ROLE PROPRIETAIRE DEDIE
-- ============================================================

USE ROLE SECURITYADMIN;

CREATE ROLE IF NOT EXISTS AGRIDOME_APP_DIRECTION_OWNER

COMMENT =
    'Developpement et propriete du tableau de bord direction ; acces limite aux vues de pilotage.';


-- Si le role existait deja, examiner ses droits avant de continuer.

SHOW GRANTS TO ROLE AGRIDOME_APP_DIRECTION_OWNER;


-- ============================================================
-- POINT D'ARRET
-- Examiner tout droit ou heritage inattendu.
-- Le script ci-dessous ajoute des autorisations,
-- il ne nettoie pas un role deja utilise.
-- ============================================================


-- ============================================================
-- 3. AUTORISER L'UTILISATION DU WAREHOUSE ET DE LA BASE
-- ============================================================

GRANT USAGE
    ON WAREHOUSE WH_LOAD
    TO ROLE AGRIDOME_APP_DIRECTION_OWNER;

GRANT USAGE
    ON DATABASE AGRIDOME_MART
    TO ROLE AGRIDOME_APP_DIRECTION_OWNER;


-- ============================================================
-- 4. AUTORISER LE DEVELOPPEMENT DANS LE SCHEMA APPLICATIF
-- ============================================================
-- CREATE STAGE permet de creer les stages internes de support
-- des fichiers applicatifs lorsque le deploiement les utilise.
--
-- Aucun droit de creation dans RESTITUTION.
-- ============================================================

GRANT USAGE
    ON SCHEMA AGRIDOME_MART.APPLICATIONS
    TO ROLE AGRIDOME_APP_DIRECTION_OWNER;

GRANT CREATE STREAMLIT
    ON SCHEMA AGRIDOME_MART.APPLICATIONS
    TO ROLE AGRIDOME_APP_DIRECTION_OWNER;

GRANT CREATE STAGE
    ON SCHEMA AGRIDOME_MART.APPLICATIONS
    TO ROLE AGRIDOME_APP_DIRECTION_OWNER;


-- ============================================================
-- 5. AUTORISER LA LECTURE DES VUES NECESSAIRES
-- ============================================================

GRANT USAGE
    ON SCHEMA AGRIDOME_MART.RESTITUTION
    TO ROLE AGRIDOME_APP_DIRECTION_OWNER;


GRANT SELECT
    ON VIEW AGRIDOME_MART.RESTITUTION.V_PILOTAGE_MENSUEL
    TO ROLE AGRIDOME_APP_DIRECTION_OWNER;


GRANT SELECT
    ON VIEW AGRIDOME_MART.RESTITUTION.V_PILOTAGE_ANNUEL
    TO ROLE AGRIDOME_APP_DIRECTION_OWNER;


GRANT SELECT
    ON VIEW AGRIDOME_MART.RESTITUTION.V_COMPARAISON_ANNUELLE
    TO ROLE AGRIDOME_APP_DIRECTION_OWNER;


GRANT SELECT
    ON VIEW AGRIDOME_MART.RESTITUTION.V_DICTIONNAIRE_INDICATEURS
    TO ROLE AGRIDOME_APP_DIRECTION_OWNER;


-- ============================================================
-- 6. RATTACHER LE ROLE A SYSADMIN
-- ============================================================
-- SYSADMIN herite du role applicatif.
-- Le role applicatif n'herite pas de SYSADMIN.
-- ============================================================

GRANT ROLE AGRIDOME_APP_DIRECTION_OWNER
    TO ROLE SYSADMIN;


-- ============================================================
-- 7. INSPECTER LE RESULTAT
-- ============================================================

SHOW GRANTS TO ROLE AGRIDOME_APP_DIRECTION_OWNER;

SHOW GRANTS OF ROLE AGRIDOME_APP_DIRECTION_OWNER;


-- ============================================================
-- 8. ATTRIBUTION AU DEVELOPPEUR : OPTIONNELLE
-- ============================================================
-- Le role doit etre utilisable par le developpeur qui
-- creera l'application.
--
-- Pour la formation, tu peux attribuer explicitement le role
-- a ton utilisateur courant en executant le bloc ci-dessous.
--
-- Ce bloc reste commente : aucun utilisateur n'est modifie
-- automatiquement par ce fichier.
--
-- USE ROLE SECURITYADMIN;

-- SET UTILISATEUR_DEVELOPPEUR = (SELECT CURRENT_USER());

-- GRANT ROLE AGRIDOME_APP_DIRECTION_OWNER
--     TO USER IDENTIFIER($UTILISATEUR_DEVELOPPEUR);


-- ============================================================
-- 9. VERIFICATION FONCTIONNELLE : APRES ATTRIBUTION DU ROLE
-- ============================================================
-- Facultatif : executer manuellement, apres attribution.
--
-- USE ROLE AGRIDOME_APP_DIRECTION_OWNER;
-- USE SECONDARY ROLES NONE;
-- USE WAREHOUSE WH_LOAD;
-- --
-- SELECT
--     CURRENT_USER(),
--     CURRENT_ROLE(),
--     CURRENT_WAREHOUSE();
-- --
-- SELECT
--     ANNEE,
--     NOM_CONCESSION,
--     NB_MACHINES_LIVREES,
--     VENTES_MACHINES_LIVREES_HT,
--     VENTES_PIECES_NETTES_HT

-- FROM AGRIDOME_MART.RESTITUTION.V_PILOTAGE_ANNUEL

-- ORDER BY ANNEE DESC, CONCESSION_ID

-- LIMIT 20;


-- ============================================================
-- 10. RETOUR AU CONTEXTE DE FORMATION
-- ============================================================

USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;

USE DATABASE AGRIDOME_MART;
USE SCHEMA RESTITUTION;


-- ============================================================
-- FIN DU FICHIER
--
-- Application non creee a ce stade.
-- Aucun droit de lecture de l'application encore distribue.
-- ============================================================

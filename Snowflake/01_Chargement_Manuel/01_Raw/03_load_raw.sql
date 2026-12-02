-- ============================================================
-- Projet : AgriDôme Data Platform
-- Script : 03_load_raw.sql
-- Objectif : charger concessions.csv, employes.csv, ... dans la couche RAW
--
-- Prérequis :
--   - WH_LOAD existe.
--   - Le script 02_file_formats_stages.sql a été exécuté.
--   - concessions.csv, emplyes.scv, ... a été déposé à la racine du stage
--     AGRIDOME_RAW.INGESTION.STG_REFERENTIELS, ...
-- ============================================================


-- ============================================================
-- 1. CONTEXTE DE TRAVAIL
-- ============================================================

USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;


-- ============================================================
-- 2. VÉRIFIER LA PRÉSENCE DES FICHIERS
-- ============================================================

LIST @AGRIDOME_RAW.INGESTION.STG_REFERENTIELS;
LIST @AGRIDOME_RAW.INGESTION.STG_CLIENTS;
LIST @AGRIDOME_RAW.INGESTION.STG_PARC;
LIST @AGRIDOME_RAW.INGESTION.STG_CATALOGUE_MACHINES;
LIST @AGRIDOME_RAW.INGESTION.STG_CATALOGUE_PIECES;


-- ============================================================
-- 3. CRÉER LES TABLES BRUTES
-- Toutes les colonnes métier restent en texte.
-- ============================================================

USE DATABASE AGRIDOME_RAW;
USE SCHEMA REFERENTIELS;

CREATE TRANSIENT TABLE IF NOT EXISTS EMPLOYES(
EMPLOYE_ID            VARCHAR,
    NOM                   VARCHAR,
    PRENOM                VARCHAR,
    POSTE                 VARCHAR,
    CONCESSION_ID         VARCHAR,
    EMAIL                 VARCHAR,
    TELEPHONE             VARCHAR,
    DATE_EMBAUCHE         VARCHAR,
    SALAIRE_BRUT_ANNUEL    VARCHAR,
    IBAN                  VARCHAR,

    SOURCE_FILENAME       VARCHAR,
    SOURCE_ROW_NUMBER     NUMBER,
    LOADED_AT             TIMESTAMP_LTZ
)
COMMENT = 'Référentiel brut des employés AgriDôme';

CREATE TRANSIENT TABLE IF NOT EXISTS CONCESSIONS (
    CONCESSION_ID       VARCHAR,
    NOM                 VARCHAR,
    COMMUNE             VARCHAR,
    CODE_POSTAL         VARCHAR,
    DEPARTEMENT         VARCHAR,
    LATITUDE            VARCHAR,
    LONGITUDE           VARCHAR,
    DATE_OUVERTURE      VARCHAR,
    SIEGE               VARCHAR,

    SOURCE_FILENAME     VARCHAR,
    SOURCE_ROW_NUMBER   NUMBER,
    LOADED_AT           TIMESTAMP_LTZ
)
COMMENT = 'Référentiel brut des concessions AgriDôme';

USE SCHEMA CLIENTS;


CREATE TRANSIENT TABLE IF NOT EXISTS CLIENTS (
    CLIENT_ID                  VARCHAR,
    RAISON_SOCIALE             VARCHAR,
    FORME_JURIDIQUE            VARCHAR,
    SIRET                      VARCHAR,
    NOM_CONTACT                VARCHAR,
    PRENOM_CONTACT             VARCHAR,
    EMAIL                      VARCHAR,
    TELEPHONE                  VARCHAR,
    ADRESSE                    VARCHAR,
    CODE_POSTAL                VARCHAR,
    COMMUNE                    VARCHAR,
    DEPARTEMENT                VARCHAR,
    SAU_HA                     VARCHAR,
    ORIENTATION                VARCHAR,
    DATE_CREATION_COMPTE       VARCHAR,
    CONCESSION_RATTACHEMENT     VARCHAR,

    SOURCE_FILENAME            VARCHAR,
    SOURCE_ROW_NUMBER          NUMBER,
    LOADED_AT                  TIMESTAMP_LTZ
)
COMMENT = 'Référentiel brut des clients AgriDôme';

USE SCHEMA PARC;

CREATE TRANSIENT TABLE IF NOT EXISTS PARC_MACHINES (
    NUMERO_SERIE           VARCHAR,
    MODELE_ID              VARCHAR,
    CLIENT_ID              VARCHAR,
    CONCESSION_ID          VARCHAR,
    ANNEE_FABRICATION      VARCHAR,
    DATE_MISE_EN_SERVICE   VARCHAR,
    HEURES_INITIALES       VARCHAR,
    CONNECTE               VARCHAR,
    ORIGINE                VARCHAR,

    SOURCE_FILENAME        VARCHAR,
    SOURCE_ROW_NUMBER      NUMBER,
    LOADED_AT              TIMESTAMP_LTZ
)
COMMENT = 'Parc brut des machines suivies par AgriDôme';

USE SCHEMA CATALOGUE;

CREATE TRANSIENT TABLE IF NOT EXISTS CATALOGUE_MACHINES (
        PAYLOAD             VARIANT,
        SOURCE_FILENAME     VARCHAR,
        SOURCE_ROW_NUMBER   NUMBER,
        LOADED_AT           TIMESTAMP_LTZ
    )
    COMMENT = 'Objets JSON bruts du catalogue machines';

CREATE TRANSIENT TABLE IF NOT EXISTS CATALOGUE_PIECES (
        PAYLOAD             VARIANT,
        SOURCE_FILENAME     VARCHAR,
        SOURCE_ROW_NUMBER   NUMBER,
        LOADED_AT           TIMESTAMP_LTZ
    )
    COMMENT = 'Enregistrements bruts du catalogue pièces';

USE SCHEMA VENTES;

CREATE TRANSIENT TABLE IF NOT EXISTS VENTES_MACHINES (
    VENTE_ID              VARCHAR,
    DATE_VENTE            VARCHAR,
    CONCESSION_ID         VARCHAR,
    CLIENT_ID             VARCHAR,
    VENDEUR_ID            VARCHAR,
    MODELE_ID             VARCHAR,
    NUMERO_SERIE          VARCHAR,
    ETAT                  VARCHAR,
    ANNEE_FABRICATION     VARCHAR,
    HEURES_COMPTEUR       VARCHAR,
    PRIX_CATALOGUE_HT     VARCHAR,
    REMISE_PCT            VARCHAR,
    PRIX_VENTE_HT         VARCHAR,
    MONTANT_REPRISE_HT    VARCHAR,
    MODELE_REPRISE        VARCHAR,
    FINANCEMENT           VARCHAR,
    STATUT                VARCHAR,
    COMMENTAIRE           VARCHAR,

    SOURCE_FILENAME       VARCHAR,
    SOURCE_ROW_NUMBER     NUMBER,
    LOADED_AT             TIMESTAMP_LTZ
)
COMMENT = 'Ventes brutes de machines AgriDôme, toutes années';

CREATE TRANSIENT TABLE IF NOT EXISTS VENTES_PIECES (
        LIGNE_ID            VARCHAR,
        TICKET_ID           VARCHAR,
        DATE_TICKET         VARCHAR,
        CONCESSION_ID       VARCHAR,
        CLIENT_ID           VARCHAR,
        PIECE_REF           VARCHAR,
        TYPE_LIGNE          VARCHAR,
        QUANTITE            VARCHAR,
        PRIX_UNITAIRE_HT    VARCHAR,
        REMISE_PCT          VARCHAR,
        CANAL               VARCHAR,

        SOURCE_FILENAME     VARCHAR,
        SOURCE_ROW_NUMBER   NUMBER,
        LOADED_AT           TIMESTAMP_LTZ
    )
    COMMENT = 'Ventes brutes de pièces, toutes années';

USE SCHEMA ATELIERS;

CREATE TRANSIENT TABLE IF NOT EXISTS ORDRES_REPARATION (
        OR_ID                       VARCHAR,
        NUMERO_SERIE                VARCHAR,
        CLIENT_ID                   VARCHAR,
        CONCESSION_ID               VARCHAR,
        DATE_OUVERTURE              VARCHAR,
        DATE_CLOTURE                VARCHAR,
        TYPE_INTERVENTION           VARCHAR,
        HEURES_COMPTEUR             VARCHAR,
        TEMPS_MO_H                  VARCHAR,
        TAUX_HORAIRE_HT             VARCHAR,
        MONTANT_PIECES_HT           VARCHAR,
        TECHNICIEN_ID               VARCHAR,
        COMMENTAIRE_TECHNICIEN      VARCHAR,

        SOURCE_FILENAME             VARCHAR,
        SOURCE_ROW_NUMBER           NUMBER,
        LOADED_AT                   TIMESTAMP_LTZ
    );

-- ============================================================
-- 4. CHARGER LES FICHIERS
-- Le format CSV est hérité du stage.
-- ============================================================

USE SCHEMA REFERENTIELS;

COPY INTO CONCESSIONS (
    CONCESSION_ID,
    NOM,
    COMMUNE,
    CODE_POSTAL,
    DEPARTEMENT,
    LATITUDE,
    LONGITUDE,
    DATE_OUVERTURE,
    SIEGE,
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER,
    LOADED_AT
)
FROM (
    SELECT
        t.$1,
        t.$2,
        t.$3,
        t.$4,
        t.$5,
        t.$6,
        t.$7,
        t.$8,
        t.$9,
        METADATA$FILENAME,
        METADATA$FILE_ROW_NUMBER,
        CURRENT_TIMESTAMP()
    FROM @AGRIDOME_RAW.INGESTION.STG_REFERENTIELS t
)
FILES = ('concessions.csv')
ON_ERROR = 'ABORT_STATEMENT';

COPY INTO EMPLOYES (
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
    LOADED_AT
)
FROM (
    SELECT
        t.$1,
        t.$2,
        t.$3,
        t.$4,
        t.$5,
        t.$6,
        t.$7,
        t.$8,
        t.$9,
        t.$10,
        METADATA$FILENAME,
        METADATA$FILE_ROW_NUMBER,
        CURRENT_TIMESTAMP()
    FROM @AGRIDOME_RAW.INGESTION.STG_REFERENTIELS t
)
FILES = ('employes.csv')
ON_ERROR = 'ABORT_STATEMENT';



USE SCHEMA CLIENTS;

COPY INTO CLIENTS (
    CLIENT_ID,
    RAISON_SOCIALE,
    FORME_JURIDIQUE,
    SIRET,
    NOM_CONTACT,
    PRENOM_CONTACT,
    EMAIL,
    TELEPHONE,
    ADRESSE,
    CODE_POSTAL,
    COMMUNE,
    DEPARTEMENT,
    SAU_HA,
    ORIENTATION,
    DATE_CREATION_COMPTE,
    CONCESSION_RATTACHEMENT,
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER,
    LOADED_AT
)
FROM (
    SELECT
        t.$1,
        t.$2,
        t.$3,
        t.$4,
        t.$5,
        t.$6,
        t.$7,
        t.$8,
        t.$9,
        t.$10,
        t.$11,
        t.$12,
        t.$13,
        t.$14,
        t.$15,
        t.$16,
        METADATA$FILENAME,
        METADATA$FILE_ROW_NUMBER,
        CURRENT_TIMESTAMP()
    FROM @AGRIDOME_RAW.INGESTION.STG_CLIENTS t
)
FILES = ('clients.csv')
ON_ERROR = 'ABORT_STATEMENT';

USE SCHEMA PARC;

COPY INTO PARC_MACHINES (
    NUMERO_SERIE,
    MODELE_ID,
    CLIENT_ID,
    CONCESSION_ID,
    ANNEE_FABRICATION,
    DATE_MISE_EN_SERVICE,
    HEURES_INITIALES,
    CONNECTE,
    ORIGINE,
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER,
    LOADED_AT
)
FROM (
    SELECT
        t.$1,
        t.$2,
        t.$3,
        t.$4,
        t.$5,
        t.$6,
        t.$7,
        t.$8,
        t.$9,
        METADATA$FILENAME,
        METADATA$FILE_ROW_NUMBER,
        CURRENT_TIMESTAMP()
    FROM @AGRIDOME_RAW.INGESTION.STG_PARC t
)
FILES = ('parc_machines.csv')
ON_ERROR = 'ABORT_STATEMENT';

USE SCHEMA CATALOGUE;

-- Charger les objets JSON et leurs métadonnées.
COPY INTO CATALOGUE_MACHINES (
    PAYLOAD,
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER,
    LOADED_AT
)
FROM (
    SELECT
        t.$1,
        METADATA$FILENAME,
        METADATA$FILE_ROW_NUMBER,
        CURRENT_TIMESTAMP()
    FROM @AGRIDOME_RAW.INGESTION.STG_CATALOGUE_MACHINES t
)
FILES = ('catalogue_machines.json')
ON_ERROR = 'ABORT_STATEMENT';

COPY INTO CATALOGUE_PIECES (
    PAYLOAD,
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER,
    LOADED_AT
)
FROM (
    SELECT
        t.$1,
        METADATA$FILENAME,
        METADATA$FILE_ROW_NUMBER,
        CURRENT_TIMESTAMP()
    FROM @AGRIDOME_RAW.INGESTION.STG_CATALOGUE_PIECES t
)
FILES = ('catalogue_pieces.parquet')
ON_ERROR = 'ABORT_STATEMENT';

USE SCHEMA VENTES;

COPY INTO VENTES_PIECES (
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
)
FROM (
    SELECT
        t.$1,
        t.$2,
        t.$3,
        t.$4,
        t.$5,
        t.$6,
        t.$7,
        t.$8,
        t.$9,
        t.$10,
        t.$11,
        METADATA$FILENAME,
        METADATA$FILE_ROW_NUMBER,
        CURRENT_TIMESTAMP()
    FROM @AGRIDOME_RAW.INGESTION.STG_VENTES_PIECES t
)
PATTERN = '.*ventes_pieces_202[1-5]_(0[1-9]|1[0-2])[.]csv$'
ON_ERROR = 'ABORT_STATEMENT';

USE SCHEMA ATELIERS;

COPY INTO ORDRES_REPARATION (
    OR_ID,
    NUMERO_SERIE,
    CLIENT_ID,
    CONCESSION_ID,
    DATE_OUVERTURE,
    DATE_CLOTURE,
    TYPE_INTERVENTION,
    HEURES_COMPTEUR,
    TEMPS_MO_H,
    TAUX_HORAIRE_HT,
    MONTANT_PIECES_HT,
    TECHNICIEN_ID,
    COMMENTAIRE_TECHNICIEN,
    SOURCE_FILENAME,
    SOURCE_ROW_NUMBER,
    LOADED_AT
)
FROM (
    SELECT
        t.$1, 
        t.$2, 
        t.$3, 
        t.$4, 
        t.$5,
        t.$6, 
        t.$7, 
        t.$8, 
        t.$9, 
        t.$10,
        t.$11, 
        t.$12, 
        t.$13,
        METADATA$FILENAME,
        METADATA$FILE_ROW_NUMBER,
        CURRENT_TIMESTAMP()
    FROM @AGRIDOME_RAW.INGESTION.STG_ORDRES_REPARATION t
)
FILES = ('ordres_reparation.csv')
ON_ERROR = 'ABORT_STATEMENT';

-- ============================================================
-- 5. CONTRÔLER LE NOMBRE DE LIGNES
-- Résultat attendu : concessions 4
-- Résultat attendu : employes 4
-- Résultat attendu: clients 457 lignes et 450 identifiants distincts
-- Résultat attendu : parc machine 2 250
-- ============================================================

SELECT
    COUNT(*) AS NOMBRE_CONCESSIONS
FROM AGRIDOME_RAW.REFERENTIELS.CONCESSIONS;

SELECT 
    COUNT(*) AS NOMBRE_EMPLOYES
FROM AGRIDOME_RAW.REFERENTIELS.EMPLOYES;

SELECT
    COUNT(*) AS NOMBRE_LIGNES,
    COUNT(DISTINCT CLIENT_ID) AS NOMBRE_CLIENTS_DISTINCTS
FROM AGRIDOME_RAW.CLIENTS.CLIENTS;

SELECT
    COUNT(*) AS NOMBRE_LIGNES,
    COUNT(DISTINCT NUMERO_SERIE) AS NUMEROS_SERIE_DISTINCTS,
    COUNT_IF(NUMERO_SERIE IS NULL) AS NUMEROS_SERIE_MANQUANTS
FROM AGRIDOME_RAW.PARC.PARC_MACHINES;

SELECT
    SOURCE_FILENAME,
    COUNT(*) AS NOMBRE_LIGNES,
    COUNT(DISTINCT LIGNE_ID) AS LIGNES_DISTINCTES
FROM AGRIDOME_RAW.VENTES.VENTES_PIECES
GROUP BY SOURCE_FILENAME
ORDER BY SOURCE_FILENAME;
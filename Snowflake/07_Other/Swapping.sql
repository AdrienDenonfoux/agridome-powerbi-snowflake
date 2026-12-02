-- ============================================================
-- swap_tables.sql
-- ============================================================
-- Préparer une version de développement puis échanger deux tables.
-- PRÉREQUIS
-- - Rôle autorisé à créer le labo et propriétaire des deux tables pour SWAP.
-- - Accès à WH_LOAD. Nom AGRIDOME_SWAP_LAB disponible.
--
-- EXÉCUTER PAR BLOCS : PAS TOUT LE FICHIER EN UNE FOIS.
-- A : créer la source fictive et cloner son schéma.
-- B : modifier le clone uniquement et contrôler les deux versions.
-- ARRÊT : vérifier les résultats et les noms avant l’échange.
-- C : échanger les tables une seule fois et vérifier le résultat.
-- D : retour arrière et nettoyage facultatifs, laissés commentés.
-- Aucun changement dans AGRIDOME_RAW, CORE ou MART.

-- ============================================================
-- BLOC A : créer la source et son clone.
-- ============================================================
USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;

-- Sans OR REPLACE : si la base existe déjà, arrêter.
CREATE TRANSIENT DATABASE AGRIDOME_SWAP_LAB;
CREATE TABLE AGRIDOME_SWAP_LAB.PUBLIC.CUSTOMERS (ID INT NOT NULL, NOM STRING);
INSERT INTO AGRIDOME_SWAP_LAB.PUBLIC.CUSTOMERS (ID, NOM) VALUES
    (101, 'Client A'), (499, 'Client B'), (500, 'Client C'), (750, 'Client D');

-- Le clone du schéma contient une table CUSTOMERS indépendante.
CREATE TRANSIENT SCHEMA AGRIDOME_SWAP_LAB.COPIED_SCHEMA CLONE AGRIDOME_SWAP_LAB.PUBLIC;

-- Attendu : 4 lignes de chaque côté, IDs 101, 499, 500 et 750.
SELECT 'PUBLIC' AS SCHEMA_CIBLE, COUNT(*) AS NB_CLIENTS,
       LISTAGG(TO_VARCHAR(ID), ', ') WITHIN GROUP (ORDER BY ID) AS IDS
FROM AGRIDOME_SWAP_LAB.PUBLIC.CUSTOMERS
UNION ALL
SELECT 'COPIED_SCHEMA', COUNT(*),
       LISTAGG(TO_VARCHAR(ID), ', ') WITHIN GROUP (ORDER BY ID)
FROM AGRIDOME_SWAP_LAB.COPIED_SCHEMA.CUSTOMERS
ORDER BY 1;

-- ============================================================
-- BLOC B : modifier uniquement la version de développement.
-- ============================================================
DELETE FROM AGRIDOME_SWAP_LAB.COPIED_SCHEMA.CUSTOMERS WHERE ID < 500;

-- Attendu : PUBLIC = 4 lignes ; COPIED_SCHEMA = 2 lignes (500, 750).
-- ID = 500 reste présent : le filtre est strictement inférieur à 500.
SELECT 'PUBLIC' AS SCHEMA_CIBLE, COUNT(*) AS NB_CLIENTS,
       LISTAGG(TO_VARCHAR(ID), ', ') WITHIN GROUP (ORDER BY ID) AS IDS
FROM AGRIDOME_SWAP_LAB.PUBLIC.CUSTOMERS
UNION ALL
SELECT 'COPIED_SCHEMA', COUNT(*),
       LISTAGG(TO_VARCHAR(ID), ', ') WITHIN GROUP (ORDER BY ID)
FROM AGRIDOME_SWAP_LAB.COPIED_SCHEMA.CUSTOMERS
ORDER BY 1;

-- ARRÊT : ne pas exécuter le bloc C si le résultat diffère.

-- ============================================================
-- BLOC C : échanger les deux tables et vérifier la publication.
-- ============================================================
-- SWAP échange les noms des deux tables en une seule transaction.
-- Il ne fusionne pas les lignes : l’ancienne version reste accessible
-- sous le nom COPIED_SCHEMA.CUSTOMERS.
-- Exécuter hors transaction métier ouverte. Ne pas rejouer ce bloc
-- par réflexe : un second SWAP réinverse les deux versions.
ALTER TABLE AGRIDOME_SWAP_LAB.COPIED_SCHEMA.CUSTOMERS
    SWAP WITH AGRIDOME_SWAP_LAB.PUBLIC.CUSTOMERS;

-- Attendu : PUBLIC = 2 lignes (500, 750) ; COPIED_SCHEMA = 4 lignes.
SELECT 'PUBLIC' AS SCHEMA_CIBLE, COUNT(*) AS NB_CLIENTS,
       LISTAGG(TO_VARCHAR(ID), ', ') WITHIN GROUP (ORDER BY ID) AS IDS
FROM AGRIDOME_SWAP_LAB.PUBLIC.CUSTOMERS
UNION ALL
SELECT 'COPIED_SCHEMA', COUNT(*),
       LISTAGG(TO_VARCHAR(ID), ', ') WITHIN GROUP (ORDER BY ID)
FROM AGRIDOME_SWAP_LAB.COPIED_SCHEMA.CUSTOMERS
ORDER BY 1;

-- ============================================================
-- BLOC D : retour arrière et nettoyage facultatifs.
-- ============================================================
-- Retour arrière du labo uniquement : si les deux tables n’ont pas
-- été modifiées depuis l’échange, rejouer le SWAP une fois remet
-- PUBLIC à 4 lignes et COPIED_SCHEMA à 2 lignes.
-- ALTER TABLE AGRIDOME_SWAP_LAB.COPIED_SCHEMA.CUSTOMERS
--     SWAP WITH AGRIDOME_SWAP_LAB.PUBLIC.CUSTOMERS;
-- Après un retour arrière, relancer le SELECT de contrôle du bloc C,
-- pas son ALTER TABLE.
-- Nettoyage facultatif : vérifier le nom avant de décommenter.
-- DROP DATABASE AGRIDOME_SWAP_LAB;

-- ============================================================
-- FIN DU FICHIER
-- ============================================================
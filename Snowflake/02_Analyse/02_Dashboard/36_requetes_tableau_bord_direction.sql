-- ============================================================
-- 36_requetes_tableau_bord_direction.sql
-- ============================================================
-- OBJECTIF
--   Preparer les jeux de resultats du tableau de bord direction.
--
-- Aucune creation de vue.
-- Aucun changement de donnees ou de droits.
-- Aucune automatisation.
--
-- PREREQUIS
--   Vues des fichiers 32, 33 et 34 disponibles.
--
-- PARAMETRES
--   ANNEE_ANALYSE
--   CONCESSION_FILTRE : TOUTES, C01, C02, C03 ou C04.
--
-- Executer les parametres et requetes dans la meme session.
-- Chaque requete produit un resultat independant.
--
-- IMPORTANT
--   Derniere annee disponible != derniere annee complete.
--   Aucun total melangeant ventes et valorisation atelier.
-- ============================================================


-- ============================================================
-- 0. CONTEXTE
-- ============================================================
-- SYSADMIN pour preparer les requetes dans la formation.
--
-- Pour une consultation metier, utiliser AGRIDOME_DIRECTION
-- si ce role est attribue a ton utilisateur.
-- ============================================================

USE ROLE SYSADMIN;
USE WAREHOUSE WH_LOAD;

USE DATABASE AGRIDOME_MART;
USE SCHEMA RESTITUTION;


-- ============================================================
-- 1. INITIALISER LES PARAMETRES
-- ============================================================

SET ANNEE_ANALYSE = (

    SELECT MAX(ANNEE)

    FROM AGRIDOME_MART.RESTITUTION.V_PILOTAGE_ANNUEL
);

SET CONCESSION_FILTRE = 'TOUTES';


-- Pour modifier la selection, executer par exemple :
--
-- SET CONCESSION_FILTRE = 'C01';
--
-- Pour changer l'annee, choisir une valeur retournee ci-dessous.


SELECT DISTINCT
    ANNEE

FROM AGRIDOME_MART.RESTITUTION.V_PILOTAGE_ANNUEL

ORDER BY ANNEE DESC;


-- ============================================================
-- 2. VERIFIER LA SELECTION
-- ============================================================
-- Le statut doit etre OK.
-- Si aucune ligne n'est trouvee, ne pas interpreter
-- les indicateurs suivants comme une absence d'activite.
-- ============================================================

SELECT
    $ANNEE_ANALYSE AS ANNEE_SELECTIONNEE,
    $CONCESSION_FILTRE AS CONCESSION_SELECTIONNEE,

    COUNT(*) AS NB_CONCESSIONS_REPRESENTEES,

    IFF(
        COUNT(*) > 0,
        'OK',
        'SELECTION_SANS_DONNEES'
    ) AS STATUT

FROM AGRIDOME_MART.RESTITUTION.V_PILOTAGE_ANNUEL

WHERE ANNEE = $ANNEE_ANALYSE

  AND (
        $CONCESSION_FILTRE = 'TOUTES'
        OR CONCESSION_ID = $CONCESSION_FILTRE
  );


-- ============================================================
-- 3. BLOC PERIMETRE : MOIS REPRESENTES
-- ============================================================
-- A afficher avant les indicateurs financiers.
--
-- Les mois sont presentes par concession et par domaine.
-- Ne pas additionner ces nombres de mois entre concessions.
-- ============================================================

SELECT
    ANNEE,
    CONCESSION_ID,
    NOM_CONCESSION,

    NB_MOIS_MACHINES,
    MOIS_MACHINES_REPRESENTES,

    NB_MOIS_PIECES,
    MOIS_PIECES_REPRESENTES,

    NB_MOIS_ATELIER,
    MOIS_ATELIER_REPRESENTES

FROM AGRIDOME_MART.RESTITUTION.V_PILOTAGE_ANNUEL

WHERE ANNEE = $ANNEE_ANALYSE

  AND (
        $CONCESSION_FILTRE = 'TOUTES'
        OR CONCESSION_ID = $CONCESSION_FILTRE
  )

ORDER BY CONCESSION_ID;


-- ============================================================
-- 4. CARTES : PRINCIPAUX INDICATEURS COMMERCIAUX
-- ============================================================
-- Prix moyen recalcule sur les totaux selectionnes.
-- Aucun arrondi avant la division.
--
-- Les nombres de concessions avec donnees servent a rendre
-- visible une eventuelle couverture differente selon le domaine.
-- ============================================================

SELECT
    $ANNEE_ANALYSE AS ANNEE,

    COUNT(*) AS NB_CONCESSIONS_REPRESENTEES,

    SUM(IFF(NB_MOIS_MACHINES > 0, 1, 0))
        AS NB_CONCESSIONS_AVEC_DONNEES_MACHINES,

    SUM(IFF(NB_MOIS_PIECES > 0, 1, 0))
        AS NB_CONCESSIONS_AVEC_DONNEES_PIECES,

    SUM(NB_MACHINES_LIVREES)
        AS NB_MACHINES_LIVREES,

    SUM(VENTES_MACHINES_LIVREES_HT)
        AS VENTES_MACHINES_LIVREES_HT,

    ROUND(
        SUM(VENTES_MACHINES_LIVREES_HT)
        / NULLIF(SUM(NB_MACHINES_LIVREES), 0),
        2
    ) AS PRIX_MOYEN_MACHINE_LIVREE_HT,

    SUM(VENTES_PIECES_AVANT_RETOURS_HT)
        AS VENTES_PIECES_AVANT_RETOURS_HT,

    SUM(RETOURS_PIECES_HT)
        AS RETOURS_PIECES_HT,

    SUM(VENTES_PIECES_NETTES_HT)
        AS VENTES_PIECES_NETTES_HT

FROM AGRIDOME_MART.RESTITUTION.V_PILOTAGE_ANNUEL

WHERE ANNEE = $ANNEE_ANALYSE

  AND (
        $CONCESSION_FILTRE = 'TOUTES'
        OR CONCESSION_ID = $CONCESSION_FILTRE
  );


-- ============================================================
-- 5. TENDANCE MENSUELLE : MACHINES ET PIECES
-- ============================================================
-- Le nombre de concessions avec donnees est expose par mois.
--
-- Une variation de total peut venir :
--   d'une variation d'activite ;
--   d'une variation du perimetre represente ;
--   ou des deux.
--
-- Les deux montants sont affiches separement.
-- ============================================================

SELECT
    MOIS,

    COUNT(*) AS NB_CONCESSIONS_REPRESENTEES,

    SUM(IFF(DONNEES_MACHINES_PRESENTES, 1, 0))
        AS NB_CONCESSIONS_AVEC_DONNEES_MACHINES,

    SUM(IFF(DONNEES_PIECES_PRESENTES, 1, 0))
        AS NB_CONCESSIONS_AVEC_DONNEES_PIECES,

    SUM(NB_MACHINES_LIVREES)
        AS NB_MACHINES_LIVREES,

    SUM(VENTES_MACHINES_LIVREES_HT)
        AS VENTES_MACHINES_LIVREES_HT,

    SUM(VENTES_PIECES_NETTES_HT)
        AS VENTES_PIECES_NETTES_HT

FROM AGRIDOME_MART.RESTITUTION.V_PILOTAGE_MENSUEL

WHERE ANNEE = $ANNEE_ANALYSE

  AND (
        $CONCESSION_FILTRE = 'TOUTES'
        OR CONCESSION_ID = $CONCESSION_FILTRE
  )

GROUP BY MOIS

ORDER BY MOIS;


-- ============================================================
-- 6. COMPARAISON DES CONCESSIONS : MACHINES
-- ============================================================
-- La part est calculee dans la selection active.
--
-- Si une seule concession est selectionnee, sa part vaut
-- normalement 100 % lorsque le montant total est positif.
--
-- Le nombre de mois reste visible pour interpreter le classement.
-- ============================================================

WITH SELECTION AS (

    SELECT
        ANNEE,
        CONCESSION_ID,
        NOM_CONCESSION,

        NB_MOIS_MACHINES,
        NB_MACHINES_LIVREES,
        VENTES_MACHINES_LIVREES_HT

    FROM AGRIDOME_MART.RESTITUTION.V_PILOTAGE_ANNUEL

    WHERE ANNEE = $ANNEE_ANALYSE

      AND NB_MOIS_MACHINES > 0

      AND (
            $CONCESSION_FILTRE = 'TOUTES'
            OR CONCESSION_ID = $CONCESSION_FILTRE
      )
)

SELECT
    ANNEE,
    CONCESSION_ID,
    NOM_CONCESSION,

    NB_MOIS_MACHINES,
    NB_MACHINES_LIVREES,
    VENTES_MACHINES_LIVREES_HT,

    ROUND(
        VENTES_MACHINES_LIVREES_HT
        / NULLIF(NB_MACHINES_LIVREES, 0),
        2
    ) AS PRIX_MOYEN_MACHINE_LIVREE_HT,

    ROUND(
        100.0 * VENTES_MACHINES_LIVREES_HT
        / NULLIF(
            SUM(VENTES_MACHINES_LIVREES_HT) OVER (),
            0
        ),
        2
    ) AS PART_MONTANT_DANS_SELECTION_PCT

FROM SELECTION

ORDER BY
    VENTES_MACHINES_LIVREES_HT DESC NULLS LAST,
    CONCESSION_ID;


-- ============================================================
-- 7. PIECES : VENTES ET RETOURS PAR CONCESSION
-- ============================================================
-- Le ratio ne suit pas une cohorte de ventes :
-- les retours peuvent concerner des ventes anterieures.
-- ============================================================

SELECT
    ANNEE,
    CONCESSION_ID,
    NOM_CONCESSION,

    NB_MOIS_PIECES,

    VENTES_PIECES_AVANT_RETOURS_HT,
    RETOURS_PIECES_HT,
    VENTES_PIECES_NETTES_HT,

    ROUND(
        POIDS_RETOURS_SUR_VENTES_PIECES_PCT,
        2
    ) AS POIDS_RETOURS_SUR_VENTES_PIECES_PCT,

    ROUND(
        PART_LIGNES_PIECES_SANS_CLIENT_PCT,
        2
    ) AS PART_LIGNES_PIECES_SANS_CLIENT_PCT

FROM AGRIDOME_MART.RESTITUTION.V_PILOTAGE_ANNUEL

WHERE ANNEE = $ANNEE_ANALYSE

  AND NB_MOIS_PIECES > 0

  AND (
        $CONCESSION_FILTRE = 'TOUTES'
        OR CONCESSION_ID = $CONCESSION_FILTRE
  )

ORDER BY
    VENTES_PIECES_NETTES_HT DESC NULLS LAST,
    CONCESSION_ID;


-- ============================================================
-- 8. ATELIER : COHORTES D'OR OUVERTS DANS L'ANNEE
-- ============================================================
-- Ne pas intituler ce resultat "CA atelier".
-- Ne pas assimiler les heures aux heures travaillees
-- durant l'annee selectionnee.
-- ============================================================

SELECT
    ANNEE,
    CONCESSION_ID,
    NOM_CONCESSION,

    NB_MOIS_ATELIER,

    NB_OR_OUVERTS_DANS_ANNEE,

    NB_OR_ANNEE_ACTUELLEMENT_CLOTURES,

    NB_OR_ANNEE_ACTUELLEMENT_NON_CLOTURES,

    HEURES_MO_OR_OUVERTS_DANS_ANNEE,

    VALORISATION_OR_OUVERTS_DANS_ANNEE_HT,

    ROUND(
        VALORISATION_MOYENNE_PAR_OR_HT,
        2
    ) AS VALORISATION_MOYENNE_PAR_OR_HT

FROM AGRIDOME_MART.RESTITUTION.V_PILOTAGE_ANNUEL

WHERE ANNEE = $ANNEE_ANALYSE

  AND NB_MOIS_ATELIER > 0

  AND (
        $CONCESSION_FILTRE = 'TOUTES'
        OR CONCESSION_ID = $CONCESSION_FILTRE
  )

ORDER BY CONCESSION_ID;


-- ============================================================
-- 9. COMPARAISON N-1 : DISPONIBILITE ET RESULTATS
-- ============================================================
-- Ne pas filtrer uniquement les comparaisons disponibles :
-- les motifs d'indisponibilite doivent rester visibles.
--
-- Ne pas sommer VALEUR_N entre indicateurs.
-- Ne pas moyenner EVOLUTION_PCT entre concessions.
-- ============================================================

SELECT
    ANNEE,
    ANNEE_PRECEDENTE_ATTENDUE,

    NOM_CONCESSION,
    DOMAINE,
    INDICATEUR,
    UNITE,

    MOIS_REPRESENTES_N,
    MOIS_REPRESENTES_N_1,

    VALEUR_N,
    VALEUR_N_1,

    ROUND(ECART_VALEUR, 2) AS ECART_VALEUR,

    ROUND(EVOLUTION_PCT, 2) AS EVOLUTION_PCT,

    COMPARAISON_DISPONIBLE,
    STATUT_COMPARAISON,
    STATUT_POURCENTAGE

FROM AGRIDOME_MART.RESTITUTION.V_COMPARAISON_ANNUELLE

WHERE ANNEE = $ANNEE_ANALYSE

  AND (
        $CONCESSION_FILTRE = 'TOUTES'
        OR CONCESSION_ID = $CONCESSION_FILTRE
  )

ORDER BY
    CONCESSION_ID,
    DOMAINE,
    INDICATEUR;


-- ============================================================
-- FIN DU FICHIER
-- Aucun COMMIT / ROLLBACK necessaire.
-- ============================================================
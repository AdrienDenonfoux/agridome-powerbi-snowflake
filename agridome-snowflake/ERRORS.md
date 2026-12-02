# ERRORS.md - Catalogue des erreurs volontaires

Ce fichier liste **toutes** les anomalies injectées volontairement dans les jeux de données AgriDôme. Il sert de « corrigé » : essaie d'abord de les trouver toi-même avec Snowflake (COPY avec `VALIDATION_MODE`, `VALIDATE()`, requêtes de contrôle, Data Metric Functions), puis compare.

**135 anomalies** au total. Version machine : `_solutions/errors.csv`.

La colonne « Section » renvoie à la section de ta formation où l'on apprend l'outil qui permet de traiter l'anomalie.

## Synthèse

| Domaine | Nb |
|---|---|
| Référentiels (employés) | 2 |
| Catalogues (JSON machines, Parquet pièces) | 18 |
| Clients | 37 |
| Ventes de machines | 27 |
| Ventes de pièces | 13 |
| Télémétrie (JSON gzip) | 7 |
| Ordres de réparation (atelier) | 12 |
| Avis clients | 11 |
| Météo | 6 |
| Bons de commande (PDF) | 2 |

## Référentiels (employés)

| ID | Fichier | Clé | Colonne | Problème | Valeur | Traitement attendu | Section |
|---|---|---|---|---|---|---|---|
| E001 | `referentiels/employes.csv` | EMP011 | `salaire_brut_annuel` | Salaire manquant | (vide) | NULL accepté mais signalé ; colonne à masquer (masking policy) | S23 Masking |
| E002 | `referentiels/employes.csv` | EMP004 | `date_embauche` | Date au format JJ/MM/AAAA au lieu d'ISO | 20/03/2016 | TRY_TO_DATE(col, 'DD/MM/YYYY') en repli | S5 Copy options |

## Catalogues (JSON machines, Parquet pièces)

| ID | Fichier | Clé | Colonne | Problème | Valeur | Traitement attendu | Section |
|---|---|---|---|---|---|---|---|
| E003 | `catalogue/catalogue_machines.json` | JD-6R150 | `prix_catalogue_ht` | Prix stocké en texte avec espace et symbole € | 168 000 € | TRY_TO_NUMBER(REGEXP_REPLACE(...)) lors du passage RAW -> CLEAN | S6 Données semi-structurées |
| E004 | `catalogue/catalogue_machines.json` | FE-724V | `specs.puissance_ch` | Puissance en texte avec unité | 237ch | Cast ::NUMBER impossible -> TRY_CAST + nettoyage | S6 Données semi-structurées |
| E005 | `catalogue/catalogue_machines.json` | KU-M6142 | `marque` | Marque nulle | null | Déduire du préfixe modele_id ou rejeter vers AUDIT | S6 Données semi-structurées |
| E006 | `catalogue/catalogue_machines.json` | CL-ARION660 | `options` | options est un OBJET au lieu d'un TABLEAU | {...} | LATERAL FLATTEN renvoie les clés de l'objet : tester IS_ARRAY() avant FLATTEN | S6 Données semi-structurées |
| E007 | `catalogue/catalogue_machines.json` | CL-AXION870 | `options[0].prix_ht` | Prix d'option négatif | -9800 | Règle qualité : prix > 0 | S6 Données semi-structurées |
| E008 | `catalogue/catalogue_machines.json` | KU-M7173 | `modele_id` | Modèle en double avec un prix différent (ancienne version du tarif) | 152000 / 149500 | Garder la version la plus récente (date_maj) via QUALIFY ROW_NUMBER() | S6 Données semi-structurées |
| E009 | `catalogue/catalogue_pieces.parquet` | P-100906 | `prix_vente_ht` | Prix de vente inférieur au prix d'achat (marge négative) | 49.23 < 61.54 | Contrôle de marge, isoler dans AUDIT | S6 Parquet |
| E010 | `catalogue/catalogue_pieces.parquet` | P-100528 | `prix_vente_ht` | Prix de vente inférieur au prix d'achat (marge négative) | 34.15 < 42.69 | Contrôle de marge, isoler dans AUDIT | S6 Parquet |
| E011 | `catalogue/catalogue_pieces.parquet` | P-100462 | `prix_vente_ht` | Prix de vente inférieur au prix d'achat (marge négative) | 2051.44 < 2564.3 | Contrôle de marge, isoler dans AUDIT | S6 Parquet |
| E012 | `catalogue/catalogue_pieces.parquet` | P-100322 | `prix_vente_ht` | Prix de vente manquant | NULL | Rejet ou prix = achat * coef par défaut | S6 Parquet |
| E013 | `catalogue/catalogue_pieces.parquet` | P-100109 | `prix_vente_ht` | Prix de vente manquant | NULL | Rejet ou prix = achat * coef par défaut | S6 Parquet |
| E014 | `catalogue/catalogue_pieces.parquet` | P-100781 | `categorie` | Catégorie mal orthographiée / casse différente | moteur (attendu : Moteur) | Table de correspondance + UPPER/TRIM | S6 Parquet |
| E015 | `catalogue/catalogue_pieces.parquet` | P-100689 | `categorie` | Catégorie mal orthographiée / casse différente | moteur (attendu : Moteur) | Table de correspondance + UPPER/TRIM | S6 Parquet |
| E016 | `catalogue/catalogue_pieces.parquet` | P-100013 | `categorie` | Catégorie mal orthographiée / casse différente | FILTRES (attendu : Filtration) | Table de correspondance + UPPER/TRIM | S6 Parquet |
| E017 | `catalogue/catalogue_pieces.parquet` | P-100095 | `piece_ref` | Référence en double (ancien tarif 2023) | P-100095 | Dédoublonner sur date_maj la plus récente | S6 Parquet |
| E018 | `catalogue/catalogue_pieces.parquet` | P-100419 | `piece_ref` | Référence en double (ancien tarif 2023) | P-100419 | Dédoublonner sur date_maj la plus récente | S6 Parquet |
| E019 | `catalogue/catalogue_pieces.parquet` | P-100423 | `modeles_compatibles` | Modèle compatible inexistant dans le catalogue machines | XX-INCONNU | Contrôle d'intégrité après FLATTEN du tableau | S6 Parquet |
| E020 | `catalogue/catalogue_pieces.parquet` | P-100034 | `poids_kg` | Poids négatif (valeur sentinelle) | -1 | Remplacer par NULL | S6 Parquet |

## Clients

| ID | Fichier | Clé | Colonne | Problème | Valeur | Traitement attendu | Section |
|---|---|---|---|---|---|---|---|
| E021 | `clients/clients.csv` | CLI00013 | `email` | Email invalide | margaux.rodriguezrodriguez-margaux.fr | Contrôle REGEXP_LIKE, mettre à NULL et tracer | S5 Copy options / qualité |
| E022 | `clients/clients.csv` | CLI00015 | `email` | Email invalide | audrey.seguinseguin-audrey.fr | Contrôle REGEXP_LIKE, mettre à NULL et tracer | S5 Copy options / qualité |
| E023 | `clients/clients.csv` | CLI00334 | `email` | Email invalide | michelle.toussaint@@earl-du-bois-noir-ii.fr | Contrôle REGEXP_LIKE, mettre à NULL et tracer | S5 Copy options / qualité |
| E024 | `clients/clients.csv` | CLI00330 | `email` | Email invalide | yves.aubry@ | Contrôle REGEXP_LIKE, mettre à NULL et tracer | S5 Copy options / qualité |
| E025 | `clients/clients.csv` | CLI00391 | `email` | Email invalide | gregoire.tanguyearl-des-chaumes-freres.fr | Contrôle REGEXP_LIKE, mettre à NULL et tracer | S5 Copy options / qualité |
| E026 | `clients/clients.csv` | CLI00216 | `telephone` | Téléphone non normalisé | +33 4 73 94 30 11 | Normaliser au format 0X XX XX XX XX (REGEXP_REPLACE) | S5 Copy options / qualité |
| E027 | `clients/clients.csv` | CLI00041 | `telephone` | Téléphone non normalisé | 06-54-71-79-39 | Normaliser au format 0X XX XX XX XX (REGEXP_REPLACE) | S5 Copy options / qualité |
| E028 | `clients/clients.csv` | CLI00189 | `telephone` | Téléphone non normalisé | 04-71-47-57-11 | Normaliser au format 0X XX XX XX XX (REGEXP_REPLACE) | S5 Copy options / qualité |
| E029 | `clients/clients.csv` | CLI00239 | `telephone` | Téléphone non normalisé | +33 6 77 97 87 15 | Normaliser au format 0X XX XX XX XX (REGEXP_REPLACE) | S5 Copy options / qualité |
| E030 | `clients/clients.csv` | CLI00398 | `telephone` | Téléphone non normalisé | 04-73-48-52-69 | Normaliser au format 0X XX XX XX XX (REGEXP_REPLACE) | S5 Copy options / qualité |
| E031 | `clients/clients.csv` | CLI00076 | `telephone` | Téléphone non normalisé | 06-76-48-82-96 | Normaliser au format 0X XX XX XX XX (REGEXP_REPLACE) | S5 Copy options / qualité |
| E032 | `clients/clients.csv` | CLI00229 | `telephone` | Téléphone tronqué (7 chiffres) | 0473329 | Mettre à NULL et tracer | S5 Copy options / qualité |
| E033 | `clients/clients.csv` | CLI00321 | `telephone` | Téléphone tronqué (7 chiffres) | 0614884 | Mettre à NULL et tracer | S5 Copy options / qualité |
| E034 | `clients/clients.csv` | CLI00196 | `siret` | SIRET invalide (court) | 602734151488 | Contrôle longueur 14 + clé de Luhn (UDF SQL ou Python) | S5 Copy options / qualité |
| E035 | `clients/clients.csv` | CLI00285 | `siret` | SIRET invalide (lettre) | 05379O38164933 | Contrôle longueur 14 + clé de Luhn (UDF SQL ou Python) | S5 Copy options / qualité |
| E036 | `clients/clients.csv` | CLI00081 | `siret` | SIRET invalide (luhn) | 54538179217174 | Contrôle longueur 14 + clé de Luhn (UDF SQL ou Python) | S5 Copy options / qualité |
| E037 | `clients/clients.csv` | CLI00305 | `code_postal` | Code postal incohérent avec la commune/département | 43300 pour Thuret (63) | Jointure référentiel communes, corriger depuis la commune | S5 Copy options / qualité |
| E038 | `clients/clients.csv` | CLI00228 | `code_postal` | Code postal incohérent avec la commune/département | 15400 pour Lezoux (63) | Jointure référentiel communes, corriger depuis la commune | S5 Copy options / qualité |
| E039 | `clients/clients.csv` | CLI00389 | `code_postal` | Code postal incohérent avec la commune/département | 03150 pour Ambert (63) | Jointure référentiel communes, corriger depuis la commune | S5 Copy options / qualité |
| E040 | `clients/clients.csv` | CLI00084 | `code_postal` | Zéro initial perdu (export Excel) | 3500 | LPAD(code_postal, 5, '0') ; colonne typée VARCHAR | S5 Copy options / qualité |
| E041 | `clients/clients.csv` | CLI00009 | `code_postal` | Zéro initial perdu (export Excel) | 3150 | LPAD(code_postal, 5, '0') ; colonne typée VARCHAR | S5 Copy options / qualité |
| E042 | `clients/clients.csv` | CLI00161 | `sau_ha` | SAU négative ou aberrante | 99999.0 | Règle qualité 0 < SAU < 2000 ha | S5 Copy options / qualité |
| E043 | `clients/clients.csv` | CLI00056 | `sau_ha` | SAU négative ou aberrante | 99999.0 | Règle qualité 0 < SAU < 2000 ha | S5 Copy options / qualité |
| E044 | `clients/clients.csv` | CLI00141 | `sau_ha` | SAU négative ou aberrante | -156.0 | Règle qualité 0 < SAU < 2000 ha | S5 Copy options / qualité |
| E045 | `clients/clients.csv` | CLI00234 | `raison_sociale` | Espaces parasites et casse | '  samson édith ' | TRIM + INITCAP/UPPER (ou TRIM_SPACE dans le FILE FORMAT) | S5 Copy options / qualité |
| E046 | `clients/clients.csv` | CLI00142 | `raison_sociale` | Espaces parasites et casse | '  gaec du plateau ii ' | TRIM + INITCAP/UPPER (ou TRIM_SPACE dans le FILE FORMAT) | S5 Copy options / qualité |
| E047 | `clients/clients.csv` | CLI00102 | `date_creation_compte` | Date dans le futur | 2027-05-12 | Règle date <= CURRENT_DATE | S5 Copy options / qualité |
| E048 | `clients/clients.csv` | CLI00362 | `date_creation_compte` | Format de date différent | 12/05/2019 | TRY_TO_DATE avec plusieurs formats / COALESCE | S5 Copy options / qualité |
| E049 | `clients/clients.csv` | CLI00311 | `concession_rattachement` | Concession manquante | (vide) | Déduire du département (03->C03, 15->C04...) | S5 Copy options / qualité |
| E050 | `clients/clients.csv` | CLI00233 | `concession_rattachement` | Concession manquante | (vide) | Déduire du département (03->C03, 15->C04...) | S5 Copy options / qualité |
| E051 | `clients/clients.csv` | CLI00146 | `(ligne entière)` | Doublon exact | CLI00146 | SELECT DISTINCT / QUALIFY ROW_NUMBER() = 1 | S5 Copy options / qualité |
| E052 | `clients/clients.csv` | CLI00084 | `(ligne entière)` | Doublon exact | CLI00084 | SELECT DISTINCT / QUALIFY ROW_NUMBER() = 1 | S5 Copy options / qualité |
| E053 | `clients/clients.csv` | CLI00299 | `(ligne entière)` | Doublon exact | CLI00299 | SELECT DISTINCT / QUALIFY ROW_NUMBER() = 1 | S5 Copy options / qualité |
| E054 | `clients/clients.csv` | CLI00066 | `(ligne entière)` | Doublon exact | CLI00066 | SELECT DISTINCT / QUALIFY ROW_NUMBER() = 1 | S5 Copy options / qualité |
| E055 | `clients/clients.csv` | CLI00165 | `client_id` | Même client_id avec email/téléphone différents (mise à jour) | CLI00165 | Candidat SCD type 2 : MERGE + historisation | S21 Streams / MERGE |
| E056 | `clients/clients.csv` | CLI00009 | `client_id` | Même client_id avec email/téléphone différents (mise à jour) | CLI00009 | Candidat SCD type 2 : MERGE + historisation | S21 Streams / MERGE |
| E057 | `clients/clients.csv` | CLI00063 | `client_id` | Même client_id avec email/téléphone différents (mise à jour) | CLI00063 | Candidat SCD type 2 : MERGE + historisation | S21 Streams / MERGE |

## Ventes de machines

| ID | Fichier | Clé | Colonne | Problème | Valeur | Traitement attendu | Section |
|---|---|---|---|---|---|---|---|
| E058 | `ventes_machines/*.csv` | (tous fichiers) | `montant_reprise_ht` | Absence de reprise codée tantôt vide, tantôt 'NULL' en texte | '' / 'NULL' | FILE FORMAT ... NULL_IF = ('NULL', '') + EMPTY_FIELD_AS_NULL = TRUE | S5 Copy options |
| E059 | `ventes_machines/ventes_machines_2021.csv` | (fichier entier) | `date_vente` | Fichier exporté par l'ancien logiciel : dates JJ/MM/AAAA | 15/03/2021 | FILE FORMAT dédié avec DATE_FORMAT = 'DD/MM/YYYY' | S5 Copy options |
| E060 | `ventes_machines/ventes_machines_2022.csv` | VM202200367 | `date_vente` | Date invalide | 2022-02-30 | ON_ERROR = CONTINUE puis VALIDATE() / rejet AUDIT | S5 Copy options |
| E061 | `ventes_machines/ventes_machines_2022.csv` | VM202200445 | `date_vente` | Date invalide | N/C | ON_ERROR = CONTINUE puis VALIDATE() / rejet AUDIT | S5 Copy options |
| E062 | `ventes_machines/ventes_machines_2022.csv` | VM202200611 | `prix_vente_ht` | Montant non numérique (N/A ou format français) | N/A | VALIDATION_MODE = RETURN_ERRORS pour repérer, puis TRY_TO_NUMBER | S5 Copy options |
| E063 | `ventes_machines/ventes_machines_2022.csv` | VM202200315 | `prix_vente_ht` | Montant non numérique (N/A ou format français) | N/A | VALIDATION_MODE = RETURN_ERRORS pour repérer, puis TRY_TO_NUMBER | S5 Copy options |
| E064 | `ventes_machines/ventes_machines_2022.csv` | VM202200483 | `commentaire` | Point-virgule non échappé dans le commentaire -> 19 colonnes au lieu de 18 | Reprise ; reliquat... | ERROR_ON_COLUMN_COUNT_MISMATCH / ON_ERROR = SKIP_FILE vs CONTINUE (comparer) | S5 Copy options |
| E065 | `ventes_machines/ventes_machines_2023.csv` | VM202300709 | `commentaire` | Commentaire de 369 caractères (> VARCHAR(255) prévu) | Client très exigeant sur les d... | TRUNCATECOLUMNS = TRUE (ou ENFORCE_LENGTH = FALSE) | S5 Copy options |
| E066 | `ventes_machines/ventes_machines_2023.csv` | VM202300639 | `commentaire` | Commentaire de 369 caractères (> VARCHAR(255) prévu) | Client très exigeant sur les d... | TRUNCATECOLUMNS = TRUE (ou ENFORCE_LENGTH = FALSE) | S5 Copy options |
| E067 | `ventes_machines/ventes_machines_2023.csv` | VM202300784 | `client_id` | Client inexistant (orphelin) | CLI09999 | Contrôle d'intégrité, client 'INCONNU' (-1) dans la dimension | Qualité |
| E068 | `ventes_machines/ventes_machines_2023.csv` | VM202300866 | `modele_id` | Modèle inexistant (faute de frappe 6R 195) | JD-6R195 | Rejet AUDIT ou correspondance JD-6R185 | Qualité |
| E069 | `ventes_machines/ventes_machines_2023.csv` | VM202300809 | `remise_pct` | Remise hors bornes | -5.0 | Règle 0 <= remise <= 40 | Qualité |
| E070 | `ventes_machines/ventes_machines_2023.csv` | VM202300857 | `remise_pct` | Remise hors bornes | -5.0 | Règle 0 <= remise <= 40 | Qualité |
| E071 | `ventes_machines/ventes_machines_2024.csv` | VM202401030 | `prix_vente_ht` | Prix x10 (zéro en trop), incohérent avec prix catalogue et remise | 68600.0 | Contrôle prix_vente ≈ prix_catalogue × (1 - remise) | Qualité |
| E072 | `ventes_machines/ventes_machines_2024.csv` | VM202401065 | `prix_vente_ht` | Prix x10 (zéro en trop), incohérent avec prix catalogue et remise | 97860.0 | Contrôle prix_vente ≈ prix_catalogue × (1 - remise) | Qualité |
| E073 | `ventes_machines/ventes_machines_2024.csv` | VM202401170 | `heures_compteur` | Machine NEUVE avec un compteur élevé | 3106 | Règle métier NEUF -> heures < 50 | Qualité |
| E074 | `ventes_machines/ventes_machines_2024.csv` | VM202400964 | `heures_compteur` | Machine NEUVE avec un compteur élevé | 2212 | Règle métier NEUF -> heures < 50 | Qualité |
| E075 | `ventes_machines/ventes_machines_2024.csv` | VM202401059 | `annee_fabrication` | Année de fabrication postérieure à la vente | 2026 | Règle annee_fabrication <= YEAR(date_vente) | Qualité |
| E076 | `ventes_machines/ventes_machines_2024.csv` | VM202401228 | `annee_fabrication` | Année de fabrication postérieure à la vente | 2026 | Règle annee_fabrication <= YEAR(date_vente) | Qualité |
| E077 | `ventes_machines/ventes_machines_2024.csv` | VM202401031 | `statut` | Statut hors liste de valeurs | Livrée | Normaliser vers LIVREE | Qualité |
| E078 | `ventes_machines/ventes_machines_2024.csv` | VM202401229 | `statut` | Statut hors liste de valeurs | LIVRE | Normaliser vers LIVREE | Qualité |
| E079 | `ventes_machines/ventes_machines_2024.csv` | VM202401227 | `etat` | Vente NEUVE d'une marque non distribuée (règle de contrat) | Case IH | Jointure catalogue.distribution = 'CONTRAT' | Qualité |
| E080 | `ventes_machines/ventes_machines_2024.csv` | VM202401166 | `etat` | Vente NEUVE d'une marque non distribuée (règle de contrat) | Krone | Jointure catalogue.distribution = 'CONTRAT' | Qualité |
| E081 | `ventes_machines/ventes_machines_2025.csv` | VM202401027 | `(ligne entière)` | Vente 2024 réexportée dans le fichier 2025 (doublon inter-fichiers) | VM202401027 | Dédoublonner sur vente_id (QUALIFY) ; METADATA$FILENAME pour tracer la source | S5 Copy options |
| E082 | `ventes_machines/ventes_machines_2025.csv` | VM202401210 | `(ligne entière)` | Vente 2024 réexportée dans le fichier 2025 (doublon inter-fichiers) | VM202401210 | Dédoublonner sur vente_id (QUALIFY) ; METADATA$FILENAME pour tracer la source | S5 Copy options |
| E083 | `ventes_machines/ventes_machines_2025.csv` | VM202401259 | `(ligne entière)` | Vente 2024 réexportée dans le fichier 2025 (doublon inter-fichiers) | VM202401259 | Dédoublonner sur vente_id (QUALIFY) ; METADATA$FILENAME pour tracer la source | S5 Copy options |
| E084 | `ventes_machines/ventes_machines_2025.csv` | ligne ~189 | `(ligne entière)` | En-tête répété au milieu du fichier (concaténation de 2 exports) | vente_id;date_vente;... | ON_ERROR = CONTINUE + filtre ; SKIP_HEADER ne traite que la 1re ligne | S5 Copy options |

## Ventes de pièces

| ID | Fichier | Clé | Colonne | Problème | Valeur | Traitement attendu | Section |
|---|---|---|---|---|---|---|---|
| E085 | `ventes_pieces/ventes_pieces_2023_06.csv` | LP0028437 | `quantite` | Quantité négative sur une ligne de type VENTE | -4 | Règle : quantite < 0 seulement si type_ligne = 'RETOUR' | Qualité |
| E086 | `ventes_pieces/ventes_pieces_2023_12.csv` | LP0035261 | `quantite` | Quantité négative sur une ligne de type VENTE | -3 | Règle : quantite < 0 seulement si type_ligne = 'RETOUR' | Qualité |
| E087 | `ventes_pieces/ventes_pieces_2024_12.csv` | LP0047983 | `quantite` | Quantité négative sur une ligne de type VENTE | -5 | Règle : quantite < 0 seulement si type_ligne = 'RETOUR' | Qualité |
| E088 | `ventes_pieces/ventes_pieces_2023_06.csv` | LP0028741 | `quantite` | Quantité négative sur une ligne de type VENTE | -1 | Règle : quantite < 0 seulement si type_ligne = 'RETOUR' | Qualité |
| E089 | `ventes_pieces/ventes_pieces_2022_11.csv` | LP0022086 | `piece_ref` | Référence pièce inconnue / mal saisie | 'P-000000' | UPPER(TRIM()) puis jointure catalogue ; sinon AUDIT | Qualité |
| E090 | `ventes_pieces/ventes_pieces_2025_09.csv` | LP0059456 | `piece_ref` | Référence pièce inconnue / mal saisie | 'P-99999X' | UPPER(TRIM()) puis jointure catalogue ; sinon AUDIT | Qualité |
| E091 | `ventes_pieces/ventes_pieces_2022_02.csv` | LP0012104 | `piece_ref` | Référence pièce inconnue / mal saisie | 'p-100001 ' | UPPER(TRIM()) puis jointure catalogue ; sinon AUDIT | Qualité |
| E092 | `ventes_pieces/ventes_pieces_2025_08.csv` | LP0058382 | `prix_unitaire_ht` | Prix unitaire à 0 (geste commercial non tracé ?) | 0 | Signaler, ne pas rejeter | Qualité |
| E093 | `ventes_pieces/ventes_pieces_2023_03.csv` | LP0025405 | `prix_unitaire_ht` | Prix unitaire à 0 (geste commercial non tracé ?) | 0 | Signaler, ne pas rejeter | Qualité |
| E094 | `ventes_pieces/ventes_pieces_2024_05.csv` | LP0040101 | `prix_unitaire_ht` | Prix unitaire à 0 (geste commercial non tracé ?) | 0 | Signaler, ne pas rejeter | Qualité |
| E095 | `ventes_pieces/ventes_pieces_2024_09.csv` | LP0045327 | `quantite` | Quantité décimale avec virgule sur un article unitaire | 2,5 | Colonne NUMBER -> erreur de COPY ; ON_ERROR = CONTINUE puis analyse | S5 Copy options |
| E096 | `ventes_pieces/ventes_pieces_2024_12.csv` | LP0048274 | `quantite` | Quantité décimale avec virgule sur un article unitaire | 2,5 | Colonne NUMBER -> erreur de COPY ; ON_ERROR = CONTINUE puis analyse | S5 Copy options |
| E097 | `ventes_pieces/ventes_pieces_2024_06_v2.csv` | (fichier entier) | `(toutes)` | Ré-export identique de juin 2024 sous un autre nom | 1614 lignes en double | Les métadonnées de COPY ne protègent pas d'un fichier renommé : PATTERN strict ou dédoublonnage sur ligne_id | S5 Copy options |

## Télémétrie (JSON gzip)

| ID | Fichier | Clé | Colonne | Problème | Valeur | Traitement attendu | Section |
|---|---|---|---|---|---|---|---|
| E098 | `telemetrie/2025/*` | SDF20210326 | `horodatage` | Horodatage au format 'JJ/MM/AAAA HH:MI:SS' pour ce boîtier | 14/06/2025 09:00:00 | TRY_TO_TIMESTAMP(v:horodatage::string, 'DD/MM/YYYY HH24:MI:SS') en repli | S6 Données semi-structurées |
| E099 | `telemetrie/2025/*` | NHH22594455 | `moteur.heures_moteur` | Compteur moteur remis à zéro le 2025-06-02 (boîtier remplacé) | chute à ~0 | Détection via LAG() ; corriger par offset | Qualité |
| E100 | `telemetrie/2025/09..12/*` | machines John Deere | `moteur.temp_liquide_c` | Évolution de schéma : champ renommé 'temperature_liquide_c' après mise à jour firmware (01/09/2025) | temperature_liquide_c | COALESCE(v:moteur:temp_liquide_c, v:moteur:temperature_liquide_c) ; montre l'intérêt de VARIANT | S6 / S11 Snowpipe |
| E101 | `telemetrie/2025/03/*` | 1RW99000000 | `numero_serie` | Machine de démonstration absente du parc | 1RW99000000 | Jointure parc ; isoler | Qualité |
| E102 | `telemetrie/2025/*` | (aléatoire) | `msg_id` | Messages dupliqués (renvoi réseau du boîtier) | 498 doublons | QUALIFY ROW_NUMBER() OVER (PARTITION BY msg_id ...) = 1 | S11 Snowpipe |
| E103 | `telemetrie/2025/*` | (aléatoire) | `moteur.temp_liquide_c` | Valeurs sentinelles de capteur (999 / -40) | 252 mesures | Remplacer par NULL hors plage [-30 ; 130] | Qualité |
| E104 | `telemetrie/2025/*` | (aléatoire) | `position` | Position GPS nulle ou (0,0) | 353 mesures | Filtrer avant calculs géographiques | Qualité |

## Ordres de réparation (atelier)

| ID | Fichier | Clé | Colonne | Problème | Valeur | Traitement attendu | Section |
|---|---|---|---|---|---|---|---|
| E105 | `ateliers/ordres_reparation.csv` | OR2023006057 | `date_cloture` | Date de clôture antérieure à l'ouverture | 2023-04-04 -> 2023-03-10 | Règle date_cloture >= date_ouverture | Qualité |
| E106 | `ateliers/ordres_reparation.csv` | OR2021001002 | `date_cloture` | Date de clôture antérieure à l'ouverture | 2021-08-20 -> 2021-08-04 | Règle date_cloture >= date_ouverture | Qualité |
| E107 | `ateliers/ordres_reparation.csv` | OR2024003808 | `date_cloture` | Date de clôture antérieure à l'ouverture | 2024-10-01 -> 2024-09-19 | Règle date_cloture >= date_ouverture | Qualité |
| E108 | `ateliers/ordres_reparation.csv` | OR2022005819 | `heures_compteur` | Compteur horaire en baisse par rapport aux OR précédents (saisie /10) | 192.9 | LAG() OVER (PARTITION BY numero_serie ORDER BY date) pour détecter | Qualité |
| E109 | `ateliers/ordres_reparation.csv` | OR2021006765 | `heures_compteur` | Compteur horaire en baisse par rapport aux OR précédents (saisie /10) | 446.8 | LAG() OVER (PARTITION BY numero_serie ORDER BY date) pour détecter | Qualité |
| E110 | `ateliers/ordres_reparation.csv` | OR2024003906 | `numero_serie` | Numéro de série absent du parc | KBT219256XX | Jointure parc_machines ; AUDIT | Qualité |
| E111 | `ateliers/ordres_reparation.csv` | OR2024003585 | `numero_serie` | Numéro de série absent du parc | MER176332XX | Jointure parc_machines ; AUDIT | Qualité |
| E112 | `ateliers/ordres_reparation.csv` | OR2022005323 | `temps_mo_h` | Temps de main-d'œuvre négatif | -2.3 | Règle temps_mo_h > 0 | Qualité |
| E113 | `ateliers/ordres_reparation.csv` | OR2024001852 | `temps_mo_h` | Temps de main-d'œuvre négatif | -10.7 | Règle temps_mo_h > 0 | Qualité |
| E114 | `ateliers/ordres_reparation.csv` | OR2025008055 | `commentaire_technicien` | Commentaire vide (impossible à classer par l'IA) | (vide) | Exclure de AI_CLASSIFY, catégorie 'Non renseigné' | S12 Cortex AI |
| E115 | `ateliers/ordres_reparation.csv` | OR2021001632 | `commentaire_technicien` | Commentaire vide (impossible à classer par l'IA) | (vide) | Exclure de AI_CLASSIFY, catégorie 'Non renseigné' | S12 Cortex AI |
| E116 | `ateliers/ordres_reparation.csv` | OR2024000950 | `commentaire_technicien` | Commentaire vide (impossible à classer par l'IA) | (vide) | Exclure de AI_CLASSIFY, catégorie 'Non renseigné' | S12 Cortex AI |

## Avis clients

| ID | Fichier | Clé | Colonne | Problème | Valeur | Traitement attendu | Section |
|---|---|---|---|---|---|---|---|
| E117 | `avis/avis_clients.csv` | AV00070 | `note` | Note hors échelle 1-5 | 0 | TRY_TO_NUMBER + règle BETWEEN 1 AND 5 | Qualité |
| E118 | `avis/avis_clients.csv` | AV00602 | `note` | Note hors échelle 1-5 | 6 | TRY_TO_NUMBER + règle BETWEEN 1 AND 5 | Qualité |
| E119 | `avis/avis_clients.csv` | AV00103 | `note` | Note hors échelle 1-5 | 4/5 | TRY_TO_NUMBER + règle BETWEEN 1 AND 5 | Qualité |
| E120 | `avis/avis_clients.csv` | AV00697 | `texte` | Avis sans texte | (vide) | Exclure de AI_SENTIMENT | S12 Cortex AI |
| E121 | `avis/avis_clients.csv` | AV00336 | `texte` | Avis sans texte | (vide) | Exclure de AI_SENTIMENT | S12 Cortex AI |
| E122 | `avis/avis_clients.csv` | AV00530 | `texte` | Avis sans texte | (vide) | Exclure de AI_SENTIMENT | S12 Cortex AI |
| E123 | `avis/avis_clients.csv` | AV00383 | `texte` | Avis rédigé en anglais | Great service, the techni... | AI_TRANSLATE(texte, '', 'fr') avant analyse | S12 Cortex AI |
| E124 | `avis/avis_clients.csv` | AV00882 | `texte` | Avis rédigé en anglais | Parts were delayed for tw... | AI_TRANSLATE(texte, '', 'fr') avant analyse | S12 Cortex AI |
| E125 | `avis/avis_clients.csv` | AV00059 | `texte` | Donnée personnelle (téléphone) dans le texte libre | 06 12 34 56 78 | Masquage par REGEXP_REPLACE dans une masking policy | S23 Masking |
| E126 | `avis/avis_clients.csv` | AV00764 | `(ligne entière)` | Avis en double (double import) | AV00764 | Dédoublonnage | Qualité |
| E127 | `avis/avis_clients.csv` | AV00690 | `(ligne entière)` | Avis en double (double import) | AV00690 | Dédoublonnage | Qualité |

## Météo

| ID | Fichier | Clé | Colonne | Problème | Valeur | Traitement attendu | Section |
|---|---|---|---|---|---|---|---|
| E128 | `meteo/meteo_journaliere.csv` | ISSOIRE 2021-05-15 | `(ligne entière)` | Jour manquant | 2021-05-15 | Calendrier complet + LEFT JOIN, interpolation éventuelle | Qualité |
| E129 | `meteo/meteo_journaliere.csv` | CLERMONT-AULNAT 2024-12-14 | `(ligne entière)` | Jour manquant | 2024-12-14 | Calendrier complet + LEFT JOIN, interpolation éventuelle | Qualité |
| E130 | `meteo/meteo_journaliere.csv` | VICHY-CHARMEIL 2025-09-11 | `(ligne entière)` | Jour manquant | 2025-09-11 | Calendrier complet + LEFT JOIN, interpolation éventuelle | Qualité |
| E131 | `meteo/meteo_journaliere.csv` | CLERMONT-AULNAT 2024-10-19 | `temp_min_c / temp_max_c` | Températures min/max inversées | 14.7 / 4.7 | LEAST()/GREATEST() | Qualité |
| E132 | `meteo/meteo_journaliere.csv` | CLERMONT-AULNAT 2022-03-04 | `temp_min_c / temp_max_c` | Températures min/max inversées | 11.8 / -2.9 | LEAST()/GREATEST() | Qualité |
| E133 | `meteo/meteo_journaliere.csv` | ISSOIRE 2024-08-09 | `precipitations_mm` | Précipitations négatives | -2.0 | Mettre à NULL | Qualité |

## Bons de commande (PDF)

| ID | Fichier | Clé | Colonne | Problème | Valeur | Traitement attendu | Section |
|---|---|---|---|---|---|---|---|
| E134 | `documents/bons_commande/BC_VM202501657.pdf` | VM202501657 | `Total TTC` | Total TTC faux (HT + TVA ≠ TTC) | 115642.0 au lieu de 114642.0 | Contrôle arithmétique après AI_EXTRACT | S12 Cortex AI |
| E135 | `documents/bons_commande/BC_VM202501375.pdf` | VM202501375 | `N° de série` | Numéro de série non renseigné sur le bon | (vide) | AI_EXTRACT renvoie null -> rapprochement avec ventes_machines | S12 Cortex AI |

## Ce qui n'est PAS une erreur

Ces cas sont normaux et doivent être conservés :

- `ventes_pieces.client_id` vide : vente comptoir à un client de passage (environ 22 % des lignes).
- `ventes_pieces.quantite` négative avec `type_ligne = 'RETOUR'` : retour de pièce.
- `clients.sau_ha` vide pour les CUMA et ETA : elles n'exploitent pas de surface en propre.
- `parc_machines.origine = 'EXTERNE'` : machine achetée ailleurs mais entretenue par AgriDôme.
- `ventes_machines.heures_compteur` vide : outils non motorisés (charrue, presse...).
- Ventes `OCCASION` de marques non distribuées (John Deere, Fendt...) : normal, seul le NEUF est soumis au contrat.
- Dérives de température / pression dans la télémétrie : ce sont les **signaux de panne** à détecter avec l'ML (vérité dans `_solutions/anomalies_telemetrie.csv`), pas des erreurs de saisie.
- Environ 3 % d'avis dont la note contredit le texte : c'est l'intérêt de comparer `note` et `AI_SENTIMENT` (vérité dans `_solutions/avis_sentiment_reel.csv`).

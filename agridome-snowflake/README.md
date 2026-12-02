# AgriDôme Data Platform - projet Snowflake

Plateforme data d'un **concessionnaire fictif d'engins agricoles**, AgriDôme Équipement, implanté sur 4 sites en Auvergne (Riom - siège, Issoire, Vichy, Aurillac).
L'entreprise vend des machines neuves et d'occasion, des pièces détachées, entretient les machines à l'atelier et reçoit la télémétrie des machines connectées.

> Marques et modèles **réels** (Claas, John Deere, Fendt, Kubota, Kuhn, Lemken, Manitou, Michelin…). Prix, numéros de série, clients, salariés, SIRET, IBAN et transactions sont **entièrement fictifs**.

Règle métier importante : AgriDôme est sous contrat avec **Claas, Kubota, Kuhn, Lemken, Amazone, Manitou, Joskin et Pöttinger**. Seules ces marques peuvent être vendues **neuves** ; les autres marques (John Deere, Fendt, New Holland…) ne passent qu'en **occasion**.

## Contenu

```
agridome-snowflake/
├── README.md                  ce fichier
├── ERRORS.md                  135 anomalies volontaires (le « corrigé »)
├── generate_data.py           générateur déterministe (python generate_data.py [--scale 3])
├── data/
│   ├── referentiels/          concessions.csv (4), employes.csv (51) - salaires + IBAN à masquer
│   ├── clients/               clients.csv (450 clients, 457 lignes avec doublons)
│   ├── catalogue/             catalogue_machines.json (62 modèles, JSON imbriqué)
│   │                          catalogue_pieces.parquet (240 références, colonne tableau)
│   ├── ventes_machines/       1 CSV par an 2021-2025 (~1 680 ventes, 18 colonnes)
│   ├── ventes_pieces/         1 CSV par mois 2021-2025 (~62 000 lignes) + un ré-export piège
│   ├── parc/                  parc_machines.csv (2 250 machines suivies)
│   ├── ateliers/              ordres_reparation.csv (~9 260 OR avec commentaire technicien)
│   ├── telemetrie/2025/MM/    365 fichiers NDJSON gzip/jour (~174 000 messages, 150 machines)
│   ├── avis/                  avis_clients.csv (~900 avis en texte libre)
│   ├── meteo/                 meteo_journaliere.csv (4 stations, repli si pas de Marketplace)
│   └── documents/bons_commande/  20 bons de commande PDF
└── _solutions/                vérités terrain pour évaluer ton travail
    ├── errors.csv             version machine d'ERRORS.md
    ├── ordres_reparation_categories.csv   catégorie réelle de chaque OR (évaluer AI_CLASSIFY)
    ├── avis_sentiment_reel.csv            sentiment réel (évaluer AI_SENTIMENT)
    ├── anomalies_telemetrie.csv           18 pannes cachées dans la télémétrie
    └── bons_commande_attendus.csv         valeurs attendues (évaluer AI_EXTRACT)
```

Format commun des CSV : séparateur `;`, UTF-8, en-tête sur la 1re ligne, décimales avec un point (sauf erreurs volontaires).

## Modèle de données cible

| Couche | Base / schéma | Contenu | Type de table |
|---|---|---|---|
| Brut | `AGRIDOME_RAW` | Copie fidèle des fichiers, colonnes texte ou `VARIANT` + `METADATA$FILENAME` | Transient |
| Nettoyé | `AGRIDOME_CORE` | Données typées, dédoublonnées, SCD2 clients | Permanente |
| Qualité | `AGRIDOME_CORE.AUDIT` | Rejets et anomalies tracées (`dq_issues`) | Permanente |
| Restitution | `AGRIDOME_MART` | Étoile : `fact_ventes_machines`, `fact_ventes_pieces`, `fact_interventions`, `fact_telemetrie_jour` + `dim_client`, `dim_modele`, `dim_piece`, `dim_machine`, `dim_concession`, `dim_employe`, `dim_date` | Permanente + vues matérialisées |

Clés de jointure : `client_id`, `modele_id`, `piece_ref`, `numero_serie` (parc ↔ ventes ↔ OR ↔ télémétrie), `concession_id`, `vendeur_id`/`technicien_id` → `employe_id`.

## Correspondance avec ta formation

| Section | Ce que tu fais sur AgriDôme |
|---|---|
| 1-2 Introduction, Getting started | Compte d'essai **édition Enterprise** (vues matérialisées et masquage), Snowsight, worksheets |
| 3 Architecture | 3 warehouses XS (`WH_LOAD`, `WH_TRANSFORM`, `WH_BI`), auto-suspend 60 s, resource monitor ; expliquer la séparation stockage / calcul |
| 4 Loading data | Stages internes, `PUT` / upload Snowsight, `COPY INTO` des référentiels, clients et parc |
| 5 Copy options | `ventes_machines` : `ON_ERROR`, `VALIDATION_MODE`, `VALIDATE()`, `TRUNCATECOLUMNS`, `NULL_IF`, `DATE_FORMAT` (fichier 2021), `FORCE`, `PATTERN` ; le ré-export `ventes_pieces_2024_06_v2.csv` |
| 6 Données semi-structurées | `catalogue_machines.json` (`STRIP_OUTER_ARRAY`, `LATERAL FLATTEN` des options), Parquet (`INFER_SCHEMA`, `MATCH_BY_COLUMN_NAME`), télémétrie `VARIANT` |
| 7 Performance | Comparer XS / S / M sur la télémétrie, cache de résultats, clé de clustering `(date, numero_serie)`, Query Profile |
| 8-10 AWS / Azure / GCP | Simuler 3 systèmes sources : ERP ventes → S3, boîtiers IoT → Azure Blob, pièces et météo → GCS (storage integrations) |
| 11 et 13 Snowpipe | Déposer la télémétrie jour par jour dans le bucket → auto-ingest ; doublons de `msg_id` |
| 12 Cortex AI & ML | `AI_CLASSIFY` sur les OR, `AI_SENTIMENT` / `AI_TRANSLATE` sur les avis, `AI_EXTRACT` sur les PDF, `FORECAST` des ventes de pièces (pic moisson), `ANOMALY_DETECTION` sur la télémétrie → comparer avec `_solutions/` |
| 14 Time Travel | Scénario « un stagiaire supprime les ventes 2023 » : `AT(OFFSET => ...)`, `UNDROP` |
| 15 Fail-safe | Expliquer pourquoi RAW est en transient (pas de Fail-safe = moins de stockage) |
| 16 Types de tables | RAW transient, tables temporaires de calcul, CORE / MART permanentes |
| 17 Zero-copy cloning | `CREATE DATABASE AGRIDOME_DEV CLONE AGRIDOME_CORE` pour tester une nouvelle règle qualité |
| 18 Data sharing | Partager avec « Claas » une vue sécurisée des pannes par modèle (reader account) |
| 19 Data sampling | `SAMPLE` / `TABLESAMPLE` sur la télémétrie pour développer à moindre coût |
| 20 Tasks | Arbre de tâches nocturne : RAW → CORE → MART |
| 21 Streams | Stream sur `RAW.clients` + `MERGE` SCD type 2 dans `dim_client` ; stream sur les ventes |
| 22 Materialized views | Agrégats journaliers de télémétrie par machine |
| 23 Dynamic Data Masking | Email, téléphone, SIRET clients ; salaire et IBAN employés ; téléphone dans le texte d'un avis |
| 24 Access management | Rôles `VENDEUR`, `ATELIER`, `DIRECTION`, `DATA_ENGINEER`, hiérarchie et privilèges |
| 25 Power BI & Tableau | Rapport Power BI sur `AGRIDOME_MART` (CA par concession, marge pièces, taux de panne) |
| 26 Partner Connect | Brancher un outil partenaire (par exemple dbt) pour versionner les transformations |

Bonus hors programme si tu as le temps : Dynamic Tables à la place des Streams + Tasks, Streamlit in Snowflake (estimateur de reprise d'occasion), Data Metric Functions pour la qualité.

## Questions métier pour le dashboard

1. Quel CA et quelle marge par concession, par marque et par catégorie (neuf / occasion) ?
2. Les ventes de pièces d'usure (lames, courroies) culminent-elles en juin-juillet ? Corrélation avec la météo ?
3. Quels modèles ont le plus de pannes moteur ou hydrauliques par 1 000 heures ?
4. La télémétrie permet-elle de prévoir une panne avant l'ouverture de l'OR ?
5. Les avis négatifs sont-ils liés aux délais de pièces ou à l'atelier ?

## Conseils budget (essai 30 jours / 400 $)

- Warehouses XS par défaut, auto-suspend 60 s, un resource monitor dès le jour 1.
- Teste les fonctions Cortex sur un `SAMPLE` ou un `LIMIT` avant de les lancer sur toute une table.
- Garde les scripts SQL dans un dépôt Git : si l'essai expire, tu recrées tout en quelques minutes.


AZURE_CONSENT_URL	String	https://login.microsoftonline.com/d54f38fd-06cc-44e4-99ca-c5a29009728f/oauth2/authorize?client_id=4ff65aeb-5f88-4902-9fb2-1bacccc68584&response_type=code	

AZURE_TENANT_ID	String	d54f38fd-06cc-44e4-99ca-c5a29009728f	

AZURE_MULTI_TENANT_APP_NAME	String	d69tuasnowflakepacint_1794814091073	
import pandas as pd
import streamlit as st
from snowflake.snowpark.context import get_active_session

st.set_page_config(page_title="AgriDôme — Direction", layout="wide")
st.title("AgriDôme — Tableau de bord direction")
st.caption("Ventes machines, pièces et cohortes atelier. Application de consultation uniquement.")

REQUETES = {
    "annuel": """
        SELECT ANNEE, CONCESSION_ID, NOM_CONCESSION,
               NB_MOIS_MACHINES, MOIS_MACHINES_REPRESENTES,
               NB_MOIS_PIECES, MOIS_PIECES_REPRESENTES,
               NB_MOIS_ATELIER, MOIS_ATELIER_REPRESENTES,
               NB_MACHINES_LIVREES, VENTES_MACHINES_LIVREES_HT,
               VENTES_PIECES_AVANT_RETOURS_HT, RETOURS_PIECES_HT,
               VENTES_PIECES_NETTES_HT, NB_OR_OUVERTS_DANS_ANNEE,
               NB_OR_ANNEE_ACTUELLEMENT_CLOTURES,
               NB_OR_ANNEE_ACTUELLEMENT_NON_CLOTURES,
               HEURES_MO_OR_OUVERTS_DANS_ANNEE,
               VALORISATION_OR_OUVERTS_DANS_ANNEE_HT
        FROM AGRIDOME_MART.RESTITUTION.V_PILOTAGE_ANNUEL
    """,
    "mensuel": """
        SELECT MOIS, ANNEE, CONCESSION_ID, NOM_CONCESSION,
               DONNEES_MACHINES_PRESENTES, DONNEES_PIECES_PRESENTES,
               DONNEES_ATELIER_PRESENTES,
               NB_MACHINES_LIVREES, VENTES_MACHINES_LIVREES_HT,
               VENTES_PIECES_NETTES_HT
        FROM AGRIDOME_MART.RESTITUTION.V_PILOTAGE_MENSUEL
    """,
    "comparaison": """
        SELECT ANNEE, CONCESSION_ID, NOM_CONCESSION,
               DOMAINE, INDICATEUR, UNITE,
               MOIS_REPRESENTES_N, MOIS_REPRESENTES_N_1,
               VALEUR_N, VALEUR_N_1, ECART_VALEUR, EVOLUTION_PCT,
               COMPARAISON_DISPONIBLE, STATUT_COMPARAISON,
               STATUT_POURCENTAGE
        FROM AGRIDOME_MART.RESTITUTION.V_COMPARAISON_ANNUELLE
    """,
    "dictionnaire": """
        SELECT NOM_VUE, NOM_COLONNE, DEFINITION_METIER,
               GRAIN, UNITE, REGLE_AGREGATION, LIMITE_INTERPRETATION
        FROM AGRIDOME_MART.RESTITUTION.V_DICTIONNAIRE_INDICATEURS
        ORDER BY NOM_VUE, NOM_COLONNE
    """
}

MESURES = {
    "annuel": [
        "NB_MACHINES_LIVREES", "VENTES_MACHINES_LIVREES_HT",
        "VENTES_PIECES_AVANT_RETOURS_HT", "RETOURS_PIECES_HT",
        "VENTES_PIECES_NETTES_HT", "NB_OR_OUVERTS_DANS_ANNEE",
        "NB_OR_ANNEE_ACTUELLEMENT_CLOTURES",
        "NB_OR_ANNEE_ACTUELLEMENT_NON_CLOTURES",
        "HEURES_MO_OR_OUVERTS_DANS_ANNEE",
        "VALORISATION_OR_OUVERTS_DANS_ANNEE_HT"
    ],
    "mensuel": ["NB_MACHINES_LIVREES", "VENTES_MACHINES_LIVREES_HT",
                "VENTES_PIECES_NETTES_HT"],
    "comparaison": ["VALEUR_N", "VALEUR_N_1", "ECART_VALEUR", "EVOLUTION_PCT"]
}

refresh = st.sidebar.button("Actualiser les données")
if refresh or "agridome_donnees" not in st.session_state:
    try:
        session = get_active_session()
        nouvelles = {}
        for nom, requete in REQUETES.items():
            df = session.sql(requete).to_pandas()
            for colonne in MESURES.get(nom, []):
                df[colonne] = pd.to_numeric(df[colonne], errors="raise").astype(float)
            if "ANNEE" in df.columns:
                df["ANNEE"] = pd.to_numeric(df["ANNEE"], errors="raise").astype("Int64")
            nouvelles[nom] = df
        nouvelles["mensuel"]["MOIS"] = pd.to_datetime(nouvelles["mensuel"]["MOIS"])
        st.session_state["agridome_donnees"] = nouvelles
        st.session_state["agridome_actualisation"] = pd.Timestamp.now(tz="UTC").strftime("%Y-%m-%d %H:%M:%S UTC")
    except Exception as exc:
        st.error("Chargement impossible. Vérifier les vues, leurs colonnes et les droits du rôle propriétaire.")
        with st.expander("Détail technique — développement"):
            st.code(str(exc))
        st.stop()

donnees = st.session_state["agridome_donnees"]
annuel = donnees["annuel"]
if annuel.empty:
    st.warning("La vue annuelle ne contient aucune donnée.")
    st.stop()

cles_annuelles = ["ANNEE", "CONCESSION_ID"]
if annuel[cles_annuelles].isna().any().any() or annuel.duplicated(cles_annuelles).any():
    st.error("Clé annuelle absente ou répétée. Corriger la restitution avant de consulter les indicateurs.")
    st.stop()

annees = sorted([int(a) for a in annuel["ANNEE"].dropna().unique()], reverse=True)
if not annees:
    st.warning("Aucune année exploitable.")
    st.stop()

annee = st.sidebar.selectbox("Année d'analyse", annees)
perimetre = annuel.loc[annuel["ANNEE"] == annee].copy()
libelles = {
    row.CONCESSION_ID: f"{row.CONCESSION_ID} — {row.NOM_CONCESSION}"
    for row in perimetre.itertuples()
}
concession = st.sidebar.selectbox(
    "Concession", ["TOUTES"] + sorted(libelles),
    format_func=lambda valeur: "Toutes les concessions" if valeur == "TOUTES" else libelles[valeur]
)


def filtrer(df):
    resultat = df.loc[df["ANNEE"] == annee].copy()
    if concession != "TOUTES":
        resultat = resultat.loc[resultat["CONCESSION_ID"] == concession].copy()
    return resultat


def somme(df, colonne):
    return df[colonne].sum(min_count=1)


def afficher_nombre(valeur, decimales=0, suffixe=""):
    if pd.isna(valeur):
        return "Non disponible"
    texte = f"{float(valeur):,.{decimales}f}".replace(",", " ").replace(".", ",")
    return f"{texte}{suffixe}"


selection = filtrer(annuel)
mensuel = filtrer(donnees["mensuel"])
comparaison = filtrer(donnees["comparaison"])
if selection.empty:
    st.warning("Aucune donnée pour cette sélection.")
    st.stop()

st.sidebar.caption("Dernier chargement : " + st.session_state["agridome_actualisation"])
st.sidebar.caption("Données conservées dans cette session jusqu'à actualisation. Le filtre de concession n'est pas une règle de sécurité.")
st.info("La dernière année disponible n'est pas nécessairement complète. Les montants portent sur les données représentées ; vérifier la couverture ci-dessous.")

st.subheader("1. Périmètre observé")
couverture = [
    "NOM_CONCESSION", "NB_MOIS_MACHINES", "MOIS_MACHINES_REPRESENTES",
    "NB_MOIS_PIECES", "MOIS_PIECES_REPRESENTES",
    "NB_MOIS_ATELIER", "MOIS_ATELIER_REPRESENTES"
]
st.dataframe(selection[couverture], width="stretch")
st.caption("Douze mois représentés ne certifient pas l'exhaustivité des fichiers chargés. Une absence d'activité n'est pas automatiquement un défaut de chargement.")

st.subheader("2. Indicateurs commerciaux observés")
nb = somme(selection, "NB_MACHINES_LIVREES")
montant = somme(selection, "VENTES_MACHINES_LIVREES_HT")
prix = montant / nb if pd.notna(nb) and nb > 0 and pd.notna(montant) else float("nan")
c1, c2, c3, c4 = st.columns(4)
c1.metric("Machines livrées", afficher_nombre(nb))
c2.metric("Ventes machines livrées HT", afficher_nombre(montant, 2, " €"))
c3.metric("Prix moyen machine HT", afficher_nombre(prix, 2, " €"))
c4.metric("Ventes pièces nettes HT", afficher_nombre(somme(selection, "VENTES_PIECES_NETTES_HT"), 2, " €"))
st.caption("Les sommes ignorent les domaines absents dans certaines concessions : consulter le périmètre avant de comparer les totaux.")

st.subheader("3. Tendances mensuelles")
if mensuel.duplicated(["MOIS", "CONCESSION_ID"]).any():
    st.error("Clés mensuelles répétées : graphiques non affichés.")
else:
    calendrier = pd.date_range(start=f"{annee}-01-01", periods=12, freq="MS")
    tendance = mensuel.groupby("MOIS")[[
        "VENTES_MACHINES_LIVREES_HT", "VENTES_PIECES_NETTES_HT"
    ]].sum(min_count=1).reindex(calendrier)
    tendance.index.name = "Mois"
    g1, g2 = st.columns(2)
    with g1:
        st.write("Ventes machines livrées HT")
        st.line_chart(tendance[["VENTES_MACHINES_LIVREES_HT"]])
    with g2:
        st.write("Ventes pièces nettes HT")
        st.line_chart(tendance[["VENTES_PIECES_NETTES_HT"]])
    st.caption("Mois sans données conservés comme manquants, jamais remplacés par zéro. Consulter aussi les valeurs du tableau.")
    st.dataframe(tendance, width="stretch")

st.subheader("4. Comparaison des concessions")
st.dataframe(selection[[
    "NOM_CONCESSION", "NB_MOIS_MACHINES", "NB_MACHINES_LIVREES",
    "VENTES_MACHINES_LIVREES_HT", "NB_MOIS_PIECES",
    "VENTES_PIECES_NETTES_HT", "RETOURS_PIECES_HT"
]].sort_values("VENTES_MACHINES_LIVREES_HT", ascending=False), width="stretch")

st.subheader("5. Atelier — OR regroupés par année d'ouverture")
st.dataframe(selection[[
    "NOM_CONCESSION", "NB_MOIS_ATELIER", "NB_OR_OUVERTS_DANS_ANNEE",
    "NB_OR_ANNEE_ACTUELLEMENT_CLOTURES",
    "NB_OR_ANNEE_ACTUELLEMENT_NON_CLOTURES",
    "HEURES_MO_OR_OUVERTS_DANS_ANNEE",
    "VALORISATION_OR_OUVERTS_DANS_ANNEE_HT"
]], width="stretch")
st.caption("Valorisation différente du CA facturé. Les heures sont rattachées aux OR ouverts dans l'année, pas aux dates de réalisation du travail. La clôture reflète l'état actuel.")

st.subheader("6. Comparaison avec N−1")
st.caption("Valeurs de différentes unités : ne pas les additionner. Les taux ne sont ni sommés ni moyennés entre concessions.")
if comparaison.empty:
    st.info("Aucune ligne de comparaison disponible.")
else:
    st.dataframe(comparaison[[
        "NOM_CONCESSION", "INDICATEUR", "UNITE",
        "MOIS_REPRESENTES_N", "MOIS_REPRESENTES_N_1",
        "VALEUR_N", "VALEUR_N_1", "ECART_VALEUR", "EVOLUTION_PCT",
        "STATUT_COMPARAISON", "STATUT_POURCENTAGE"
    ]].sort_values(["NOM_CONCESSION", "INDICATEUR"]), width="stretch")

with st.expander("7. Dictionnaire des indicateurs"):
    st.dataframe(donnees["dictionnaire"], width="stretch")

st.caption("Consultation seule : aucune écriture métier. Actualiser après une publication terminée ; les quatre lectures ne constituent pas un instantané transactionnel unique.")
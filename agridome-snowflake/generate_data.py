#!/usr/bin/env python3
"""
AgriDôme Data Platform - générateur de jeux de données fictifs.

Concessionnaire fictif d'engins agricoles (4 concessions en Auvergne).
Les noms de marques et de modèles sont réels ; les prix, numéros de série,
clients, personnes, SIRET, IBAN et toutes les transactions sont FICTIFS.

Usage :
    pip install faker pyarrow reportlab
    python generate_data.py              # volumes par défaut
    python generate_data.py --scale 3    # x3 sur les faits (ventes, pièces, ateliers, télémétrie)

Le script est déterministe (graine fixe) : il régénère toujours les mêmes données
et le même catalogue d'erreurs (ERRORS.md + _solutions/errors.csv).
"""
import argparse
import csv
import datetime as dt
import gzip
import json
import math
import os
import random
import shutil
import uuid

from faker import Faker
import pyarrow as pa
import pyarrow.parquet as pq

SEED = 42
R = random.Random(SEED)
fake = Faker("fr_FR")
Faker.seed(SEED)

BASE = os.path.dirname(os.path.abspath(__file__))
DATA = os.path.join(BASE, "data")
SOL = os.path.join(BASE, "_solutions")

START = dt.date(2021, 1, 1)
END = dt.date(2025, 12, 31)

# --------------------------------------------------------------------------
# Journal des erreurs injectées
# --------------------------------------------------------------------------
ERRORS = []


def err(fichier, cle, colonne, probleme, valeur, traitement, section):
    ERRORS.append(
        dict(
            id=f"E{len(ERRORS) + 1:03d}",
            fichier=fichier,
            cle=str(cle),
            colonne=colonne,
            probleme=probleme,
            valeur=str(valeur),
            traitement=traitement,
            section=section,
        )
    )


class Raw(str):
    """Ligne CSV écrite telle quelle (pour simuler une ligne mal formée)."""


def fmt(v):
    if v is None:
        return ""
    if isinstance(v, float):
        return f"{v:.2f}"
    return str(v)


def write_csv(path, header, rows, sep=";"):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8", newline="") as f:
        f.write(sep.join(header) + "\n")
        for r in rows:
            if isinstance(r, Raw):
                f.write(str(r) + "\n")
                continue
            out = []
            for v in r:
                s = fmt(v)
                if sep in s or '"' in s or "\n" in s:
                    s = '"' + s.replace('"', '""') + '"'
                out.append(s)
            f.write(sep.join(out) + "\n")


def rel(path):
    return os.path.relpath(path, BASE)


def daterange(d0, d1):
    d = d0
    while d <= d1:
        yield d
        d += dt.timedelta(days=1)


def rand_date(y0=2021, y1=2025, month_weights=None):
    if month_weights is None:
        month_weights = [1] * 12
    y = R.randint(y0, y1)
    m = R.choices(range(1, 13), weights=month_weights)[0]
    last = (dt.date(y + (m == 12), (m % 12) + 1, 1) - dt.timedelta(days=1)).day
    return dt.date(y, m, R.randint(1, last))


def luhn_ok(num):
    s = 0
    for i, c in enumerate(reversed(num)):
        d = int(c)
        if i % 2 == 1:
            d *= 2
            if d > 9:
                d -= 9
        s += d
    return s % 10 == 0


def make_siret():
    while True:
        base = "".join(str(R.randint(0, 9)) for _ in range(13))
        for last in range(10):
            cand = base + str(last)
            if luhn_ok(cand):
                return cand


def slug(s):
    rep = {"é": "e", "è": "e", "ê": "e", "ë": "e", "à": "a", "â": "a", "ô": "o", "î": "i",
           "ï": "i", "ù": "u", "û": "u", "ç": "c", "'": "", " ": "-", "’": ""}
    s = s.lower()
    for k, v in rep.items():
        s = s.replace(k, v)
    return "".join(c for c in s if c.isalnum() or c == "-").strip("-")


# --------------------------------------------------------------------------
# Référentiels
# --------------------------------------------------------------------------
CONCESSIONS = [
    # id, nom, commune, cp, dept, lat, lon, ouverture, siege
    ("C01", "AgriDôme Riom", "Riom", "63200", "63", 45.894, 3.113, "1998-03-02", True),
    ("C02", "AgriDôme Issoire", "Issoire", "63500", "63", 45.544, 3.249, "2004-09-01", False),
    ("C03", "AgriDôme Vichy", "Vichy", "03200", "03", 46.127, 3.426, "2011-01-17", False),
    ("C04", "AgriDôme Aurillac", "Aurillac", "15000", "15", 44.926, 2.444, "2016-05-02", False),
]

# commune, cp, dept, lat, lon, concession, orientation dominante
COMMUNES = [
    ("Riom", "63200", "63", 45.894, 3.113, "C01", "GC"),
    ("Ennezat", "63720", "63", 45.898, 3.222, "C01", "GC"),
    ("Aigueperse", "63260", "63", 46.024, 3.203, "C01", "GC"),
    ("Thuret", "63260", "63", 45.998, 3.257, "C01", "GC"),
    ("Maringues", "63350", "63", 45.921, 3.331, "C01", "GC"),
    ("Pont-du-Château", "63430", "63", 45.798, 3.248, "C01", "GC"),
    ("Lezoux", "63190", "63", 45.827, 3.379, "C01", "PE"),
    ("Thiers", "63300", "63", 45.856, 3.548, "C01", "EL"),
    ("Billom", "63160", "63", 45.722, 3.339, "C02", "GC"),
    ("Issoire", "63500", "63", 45.544, 3.249, "C02", "GC"),
    ("Saint-Germain-Lembron", "63340", "63", 45.458, 3.239, "C02", "PE"),
    ("Brassac-les-Mines", "63570", "63", 45.414, 3.329, "C02", "PE"),
    ("Ambert", "63600", "63", 45.550, 3.742, "C02", "EL"),
    ("Besse-et-Saint-Anastaise", "63610", "63", 45.509, 2.935, "C02", "EL"),
    ("Brioude", "43100", "43", 45.294, 3.384, "C02", "PE"),
    ("Langeac", "43300", "43", 45.100, 3.494, "C02", "EL"),
    ("Vichy", "03200", "03", 46.127, 3.426, "C03", "PE"),
    ("Gannat", "03800", "03", 46.100, 3.198, "C03", "GC"),
    ("Saint-Pourçain-sur-Sioule", "03500", "03", 46.307, 3.289, "C03", "VI"),
    ("Varennes-sur-Allier", "03150", "03", 46.313, 3.401, "C03", "GC"),
    ("Lapalisse", "03120", "03", 46.249, 3.637, "C03", "EL"),
    ("Moulins", "03000", "03", 46.566, 3.333, "C03", "PE"),
    ("Montluçon", "03100", "03", 46.340, 2.603, "C03", "PE"),
    ("Aurillac", "15000", "15", 44.926, 2.444, "C04", "EL"),
    ("Saint-Flour", "15100", "15", 45.034, 3.093, "C04", "EL"),
    ("Mauriac", "15200", "15", 45.218, 2.334, "C04", "EL"),
    ("Riom-ès-Montagnes", "15400", "15", 45.282, 2.660, "C04", "EL"),
    ("Murat", "15300", "15", 45.110, 2.869, "C04", "EL"),
    ("Maurs", "15600", "15", 44.711, 2.199, "C04", "PE"),
]
ORIENT = {
    "GC": "Grandes cultures",
    "EL": "Élevage bovin",
    "PE": "Polyculture-élevage",
    "VI": "Viticulture",
}

# --------------------------------------------------------------------------
# Catalogue machines (marques et modèles réels, prix FICTIFS)
# --------------------------------------------------------------------------
# Marques sous contrat de distribution (vendues neuves par AgriDôme).
CONTRAT = {"Claas", "Kubota", "Kuhn", "Lemken", "Amazone", "Manitou", "Joskin", "Pöttinger"}

T, M, E, TL, O = "Tracteur", "Moissonneuse-batteuse", "Ensileuse", "Chargeur télescopique", "Outil"
# (modele_id, marque, modele, gamme, categorie, sous_categorie, puissance_ch, transmission, prix, connecte, cible)
MODELES = [
    ("JD-5075E", "John Deere", "5075E", "5E", T, "Tracteur compact", 75, "PowrReverser", 56000, False, "PE"),
    ("JD-5100M", "John Deere", "5100M", "5M", T, "Tracteur polyvalent", 100, "PowrQuad Plus", 86000, True, "EL"),
    ("JD-6R150", "John Deere", "6R 150", "6R", T, "Tracteur standard", 150, "AutoPowr", 168000, True, "GC"),
    ("JD-6R185", "John Deere", "6R 185", "6R", T, "Tracteur standard", 185, "AutoPowr", 198000, True, "GC"),
    ("JD-6R250", "John Deere", "6R 250", "6R", T, "Tracteur standard", 250, "AutoPowr", 272000, True, "GC"),
    ("JD-7R330", "John Deere", "7R 330", "7R", T, "Tracteur forte puissance", 330, "e23", 365000, True, "GC"),
    ("JD-8R410", "John Deere", "8R 410", "8R", T, "Tracteur forte puissance", 410, "AutoPowr", 475000, True, "GC"),
    ("FE-211V", "Fendt", "211 Vario", "200 Vario", T, "Tracteur compact", 110, "Vario", 118000, True, "EL"),
    ("FE-314V", "Fendt", "314 Vario", "300 Vario", T, "Tracteur polyvalent", 142, "Vario", 152000, True, "EL"),
    ("FE-516V", "Fendt", "516 Vario", "500 Vario", T, "Tracteur standard", 165, "Vario", 192000, True, "PE"),
    ("FE-724V", "Fendt", "724 Vario", "700 Vario", T, "Tracteur standard", 237, "Vario", 248000, True, "GC"),
    ("FE-942V", "Fendt", "942 Vario", "900 Vario", T, "Tracteur forte puissance", 415, "VarioDrive", 425000, True, "GC"),
    ("FE-1050V", "Fendt", "1050 Vario", "1000 Vario", T, "Tracteur forte puissance", 517, "VarioDrive", 525000, True, "GC"),
    ("CL-ELIOS210", "Claas", "Elios 210", "Elios", T, "Tracteur compact", 75, "Mécanique", 62000, False, "VI"),
    ("CL-ARION660", "Claas", "Arion 660 CMATIC", "Arion 600", T, "Tracteur standard", 185, "CMATIC", 176000, True, "PE"),
    ("CL-ARION550", "Claas", "Arion 550 CMATIC", "Arion 500", T, "Tracteur polyvalent", 165, "CMATIC", 158000, True, "EL"),
    ("CL-AXION870", "Claas", "Axion 870 CMATIC", "Axion 800", T, "Tracteur forte puissance", 295, "CMATIC", 302000, True, "GC"),
    ("CL-AXION960", "Claas", "Axion 960 CMATIC", "Axion 900", T, "Tracteur forte puissance", 445, "CMATIC", 405000, True, "GC"),
    ("NH-T5120", "New Holland", "T5.120 Dynamic Command", "T5", T, "Tracteur polyvalent", 117, "Dynamic Command", 96000, True, "EL"),
    ("NH-T6180", "New Holland", "T6.180 Dynamic Command", "T6", T, "Tracteur standard", 175, "Dynamic Command", 156000, True, "PE"),
    ("NH-T7270", "New Holland", "T7.270 Auto Command", "T7", T, "Tracteur standard", 270, "Auto Command", 232000, True, "GC"),
    ("MF-5S125", "Massey Ferguson", "5S.125", "5S", T, "Tracteur polyvalent", 125, "Dyna-6", 106000, True, "EL"),
    ("MF-6S180", "Massey Ferguson", "6S.180", "6S", T, "Tracteur standard", 180, "Dyna-VT", 162000, True, "PE"),
    ("MF-8S265", "Massey Ferguson", "8S.265", "8S", T, "Tracteur standard", 265, "Dyna-VT", 252000, True, "GC"),
    ("CI-FARMALL75C", "Case IH", "Farmall 75C", "Farmall C", T, "Tracteur compact", 75, "Mécanique", 52000, False, "VI"),
    ("CI-MAXXUM145", "Case IH", "Maxxum 145 ActiveDrive 8", "Maxxum", T, "Tracteur polyvalent", 145, "ActiveDrive 8", 142000, True, "EL"),
    ("CI-PUMA185", "Case IH", "Puma 185 CVXDrive", "Puma", T, "Tracteur standard", 185, "CVXDrive", 192000, True, "PE"),
    ("CI-OPTUM300", "Case IH", "Optum 300 CVXDrive", "Optum", T, "Tracteur forte puissance", 300, "CVXDrive", 305000, True, "GC"),
    ("KU-M5111", "Kubota", "M5-111", "M5", T, "Tracteur polyvalent", 113, "Power Shuttle", 82000, True, "EL"),
    ("KU-M6142", "Kubota", "M6-142", "M6", T, "Tracteur polyvalent", 143, "Intelli-Shift", 116000, True, "PE"),
    ("KU-M7173", "Kubota", "M7-173 KVT", "M7", T, "Tracteur standard", 175, "KVT", 152000, True, "GC"),
    ("DF-6215TTV", "Deutz-Fahr", "6215 TTV", "6 Series", T, "Tracteur standard", 226, "TTV", 194000, True, "GC"),
    ("VA-T235D", "Valtra", "T235 Direct", "T Series", T, "Tracteur standard", 250, "Direct", 236000, True, "GC"),
    ("CL-LEX6800", "Claas", "Lexion 6800", "Lexion 6000", M, "Moissonneuse hybride", 435, "Hydrostatique", 525000, True, "GC"),
    ("CL-LEX8700", "Claas", "Lexion 8700", "Lexion 8000", M, "Moissonneuse hybride", 653, "Hydrostatique", 785000, True, "GC"),
    ("CL-TRION660", "Claas", "Trion 660", "Trion", M, "Moissonneuse hybride", 435, "Hydrostatique", 455000, True, "GC"),
    ("JD-S790", "John Deere", "S790", "S", M, "Moissonneuse rotative", 543, "ProDrive", 655000, True, "GC"),
    ("NH-CX790", "New Holland", "CX7.90", "CX7", M, "Moissonneuse conventionnelle", 408, "Hydrostatique", 385000, True, "GC"),
    ("CI-AF8250", "Case IH", "Axial-Flow 8250", "Axial-Flow 250", M, "Moissonneuse rotative", 551, "Hydrostatique", 650000, True, "GC"),
    ("CL-JAG960", "Claas", "Jaguar 960", "Jaguar 900", E, "Ensileuse automotrice", 653, "Hydrostatique", 545000, True, "EL"),
    ("MA-MLT737", "Manitou", "MLT 737-130 PS+", "MLT", TL, "Télescopique agricole", 136, "M-Vario Plus", 108000, True, "EL"),
    ("MA-MLT635", "Manitou", "MLT 635-130 PS+", "MLT", TL, "Télescopique agricole", 136, "M-Vario Plus", 99000, True, "EL"),
    ("ME-TF3810", "Merlo", "TF38.10", "TurboFarmer", TL, "Télescopique agricole", 136, "EPD", 97000, True, "EL"),
    ("CL-SCORP741", "Claas", "Scorpion 741", "Scorpion", TL, "Télescopique agricole", 156, "Varipower", 112000, True, "PE"),
    ("JCB-54270", "JCB", "542-70 Agri Xtra", "Loadall", TL, "Télescopique agricole", 145, "DualTech VT", 118000, True, "PE"),
    ("KH-AXIS402", "Kuhn", "Axis 40.2", "Axis", O, "Épandeur d'engrais", None, None, 19500, False, "GC"),
    ("KH-VB3190", "Kuhn", "VB 3190", "VB", O, "Presse à balles rondes", None, None, 46000, False, "EL"),
    ("KH-GMD3125F", "Kuhn", "GMD 3125 F", "GMD", O, "Faucheuse frontale", None, None, 16500, False, "EL"),
    ("KH-ESPRO6000R", "Kuhn", "Espro 6000 R", "Espro", O, "Semoir rapide", None, None, 118000, False, "GC"),
    ("LE-JUWEL8", "Lemken", "Juwel 8", "Juwel", O, "Charrue réversible", None, None, 36000, False, "GC"),
    ("LE-RUBIN10", "Lemken", "Rubin 10", "Rubin", O, "Déchaumeur à disques", None, None, 46000, False, "GC"),
    ("AM-ZATS4200", "Amazone", "ZA-TS 4200", "ZA-TS", O, "Épandeur d'engrais", None, None, 31000, False, "GC"),
    ("AM-UX5201", "Amazone", "UX 5201 Super", "UX", O, "Pulvérisateur traîné", None, None, 96000, False, "GC"),
    ("HO-PRONTO6DC", "Horsch", "Pronto 6 DC", "Pronto", O, "Semoir combiné", None, None, 112000, False, "GC"),
    ("HO-JOKER6RT", "Horsch", "Joker 6 RT", "Joker", O, "Déchaumeur à disques", None, None, 56000, False, "GC"),
    ("KR-BP1290", "Krone", "BiG Pack 1290 HDP", "BiG Pack", O, "Presse à balles cubiques", None, None, 165000, False, "GC"),
    ("KR-EC320F", "Krone", "EasyCut F 320", "EasyCut", O, "Faucheuse frontale", None, None, 18500, False, "EL"),
    ("PO-NOVACAT302", "Pöttinger", "NovaCat 302", "NovaCat", O, "Faucheuse arrière", None, None, 15500, False, "EL"),
    ("CL-ROLL455", "Claas", "Rollant 455 Uniwrap", "Rollant", O, "Presse enrubanneuse", None, None, 76000, False, "EL"),
    ("CL-LINER2900", "Claas", "Liner 2900", "Liner", O, "Andaineur", None, None, 41000, False, "EL"),
    ("JO-MODULO2", "Joskin", "Modulo2 10000 ME", "Modulo2", O, "Tonne à lisier", None, None, 46000, False, "EL"),
]
MOD = {m[0]: m for m in MODELES}
MOTORISE = {T, M, E, TL}
OPTIONS = [
    ("GPS-RTK", "Guidage GPS RTK", 9800),
    ("REL-AV", "Relevage avant", 5200),
    ("PDF-AV", "Prise de force avant", 4300),
    ("CAB-SUSP", "Cabine suspendue", 3900),
    ("PNEU-MICH", "Monte pneumatique Michelin AxioBib 2", 7600),
    ("ISOBUS", "Préparation ISOBUS", 2100),
    ("CHARG", "Chargeur frontal", 12500),
    ("ECLAIR-LED", "Pack éclairage LED", 1800),
]
SERIE_PREFIX = {"John Deere": "1RW", "Fendt": "FEN", "Claas": "CLA", "New Holland": "NHH", "Massey Ferguson": "AGC",
                "Case IH": "CIH", "Kubota": "KBT", "Deutz-Fahr": "SDF", "Valtra": "VAL", "Manitou": "MAN",
                "Merlo": "MER", "JCB": "JCB", "Kuhn": "KHN", "Lemken": "LEM", "Amazone": "AMZ", "Horsch": "HOR",
                "Krone": "KRO", "Pöttinger": "POT", "Joskin": "JOS"}


def gen_catalogue_machines():
    out = []
    for (mid, marque, modele, gamme, cat, scat, ch, trans, prix, conn, _c) in MODELES:
        o = {
            "modele_id": mid,
            "marque": marque,
            "modele": modele,
            "gamme": gamme,
            "categorie": cat,
            "sous_categorie": scat,
            "distribution": "CONTRAT" if marque in CONTRAT else "OCCASION_UNIQUEMENT",
            "prix_catalogue_ht": prix,
            "connecte": conn,
            "specs": {},
            "options": [],
            "date_maj": "2025-01-15",
        }
        if cat in MOTORISE:
            o["specs"] = {"puissance_ch": ch, "transmission": trans,
                          "poids_kg": int(ch * R.uniform(38, 48)) if cat == T else int(ch * R.uniform(28, 34)),
                          "norme_moteur": "Stage V"}
            if cat == M:
                o["specs"]["largeur_coupe_m"] = R.choice([7.5, 9.0, 10.5, 12.0])
                o["specs"]["tremie_l"] = R.choice([11000, 12500, 13500, 14000])
            for code, lib, p in R.sample(OPTIONS, R.randint(2, 5)):
                o["options"].append({"code": code, "libelle": lib, "prix_ht": p})
        else:
            o["specs"] = {"largeur_travail_m": R.choice([3.0, 3.2, 4.0, 6.0, 8.0, 12.0, 24.0])}
            if R.random() < 0.6:
                o["options"].append({"code": "ISOBUS", "libelle": "Préparation ISOBUS", "prix_ht": 2100})
        out.append(o)

    f = "data/catalogue/catalogue_machines.json"
    # Erreurs volontaires
    o = next(x for x in out if x["modele_id"] == "JD-6R150")
    o["prix_catalogue_ht"] = "168 000 €"
    err(f, "JD-6R150", "prix_catalogue_ht", "Prix stocké en texte avec espace et symbole €", "168 000 €",
        "TRY_TO_NUMBER(REGEXP_REPLACE(...)) lors du passage RAW -> CLEAN", "S6 Données semi-structurées")
    o = next(x for x in out if x["modele_id"] == "FE-724V")
    o["specs"]["puissance_ch"] = "237ch"
    err(f, "FE-724V", "specs.puissance_ch", "Puissance en texte avec unité", "237ch",
        "Cast ::NUMBER impossible -> TRY_CAST + nettoyage", "S6 Données semi-structurées")
    o = next(x for x in out if x["modele_id"] == "KU-M6142")
    o["marque"] = None
    err(f, "KU-M6142", "marque", "Marque nulle", "null", "Déduire du préfixe modele_id ou rejeter vers AUDIT", "S6 Données semi-structurées")
    o = next(x for x in out if x["modele_id"] == "CL-ARION660")
    o["options"] = {"code": "GPS-RTK", "libelle": "Guidage GPS RTK", "prix_ht": 9800}
    err(f, "CL-ARION660", "options", "options est un OBJET au lieu d'un TABLEAU", "{...}",
        "LATERAL FLATTEN renvoie les clés de l'objet : tester IS_ARRAY() avant FLATTEN", "S6 Données semi-structurées")
    o = next(x for x in out if x["modele_id"] == "CL-AXION870")
    o["options"][0]["prix_ht"] = -9800
    err(f, "CL-AXION870", "options[0].prix_ht", "Prix d'option négatif", -9800, "Règle qualité : prix > 0", "S6 Données semi-structurées")
    dup = json.loads(json.dumps(next(x for x in out if x["modele_id"] == "KU-M7173")))
    dup["prix_catalogue_ht"] = 149500
    dup["date_maj"] = "2024-06-01"
    out.append(dup)
    err(f, "KU-M7173", "modele_id", "Modèle en double avec un prix différent (ancienne version du tarif)", "152000 / 149500",
        "Garder la version la plus récente (date_maj) via QUALIFY ROW_NUMBER()", "S6 Données semi-structurées")
    os.makedirs(os.path.join(DATA, "catalogue"), exist_ok=True)
    with open(os.path.join(BASE, f), "w", encoding="utf-8") as fh:
        json.dump(out, fh, ensure_ascii=False, indent=2)
    return out


# --------------------------------------------------------------------------
# Catalogue pièces (Parquet)
# --------------------------------------------------------------------------
TRACTOR_BRANDS = ["John Deere", "Fendt", "Claas", "New Holland", "Massey Ferguson", "Case IH", "Kubota",
                  "Deutz-Fahr", "Valtra", "Manitou"]
PIECES_MARQUE = [
    ("Filtration", "Filtre à huile moteur", 18, 45),
    ("Filtration", "Filtre à gazole", 22, 60),
    ("Filtration", "Filtre à air primaire", 45, 130),
    ("Filtration", "Filtre à air secondaire", 30, 85),
    ("Filtration", "Filtre hydraulique", 40, 120),
    ("Filtration", "Filtre de cabine", 25, 70),
    ("Moteur", "Pompe à eau", 180, 520),
    ("Moteur", "Thermostat", 35, 90),
    ("Moteur", "Courroie d'alternateur", 25, 70),
    ("Moteur", "Radiateur de refroidissement", 650, 1900),
    ("Moteur", "Injecteur", 280, 650),
    ("Hydraulique", "Kit joints de vérin", 40, 140),
    ("Hydraulique", "Flexible hydraulique", 30, 110),
    ("Hydraulique", "Coupleur rapide", 25, 80),
    ("Hydraulique", "Pompe hydraulique", 900, 2600),
    ("Électricité", "Capteur de température", 45, 160),
    ("Électricité", "Phare de travail LED", 60, 180),
    ("Transmission", "Disque d'embrayage", 220, 650),
    ("Climatisation", "Compresseur de climatisation", 450, 1200),
    ("Climatisation", "Filtre déshydrateur", 35, 95),
]
PIECES_GENERIQUES = [
    ("Lubrifiants", "Huile moteur 15W40 - bidon 20 L", "Toutes marques", 70, 3),
    ("Lubrifiants", "Huile transmission UTTO - bidon 20 L", "Toutes marques", 75, 3),
    ("Lubrifiants", "Graisse lithium - cartouche 400 g", "Toutes marques", 4, 3),
    ("Lubrifiants", "Liquide de refroidissement - bidon 20 L", "Toutes marques", 45, 3),
    ("Lubrifiants", "AdBlue - bidon 10 L", "Toutes marques", 9, 3),
    ("Pneumatiques", "Pneu Michelin AxioBib 2 IF 710/70R42", "Michelin", 2900, 1.25),
    ("Pneumatiques", "Pneu Michelin AxioBib 2 IF 650/85R38", "Michelin", 2600, 1.25),
    ("Pneumatiques", "Pneu Michelin EvoBib 710/70R42", "Michelin", 3100, 1.25),
    ("Pneumatiques", "Pneu Michelin CerexBib 2 IF 900/60R32", "Michelin", 3800, 1.25),
    ("Pneumatiques", "Pneu Michelin YieldBib VF 380/90R46", "Michelin", 1700, 1.25),
    ("Pneumatiques", "Pneu Michelin MachXBib 540/65R28", "Michelin", 1200, 1.25),
    ("Électricité", "Batterie 12 V 180 Ah", "Toutes marques", 190, 1.5),
    ("Usure coupe", "Section de lame de coupe (lot de 25)", "Claas", 55, 2.2),
    ("Usure coupe", "Doigt de coupe double", "Claas", 9, 2.5),
    ("Usure coupe", "Couteau d'ensileuse", "Claas", 38, 2.2),
    ("Usure coupe", "Couteau de faucheuse (boîte de 25)", "Kuhn", 42, 2.2),
    ("Usure coupe", "Couteau de faucheuse (boîte de 25)", "Pöttinger", 44, 2.2),
    ("Usure coupe", "Couteau de faucheuse (boîte de 25)", "Krone", 45, 2.2),
    ("Usure coupe", "Section de lame de coupe (lot de 25)", "John Deere", 58, 2.2),
    ("Usure coupe", "Section de lame de coupe (lot de 25)", "New Holland", 56, 2.2),
    ("Usure coupe", "Section de lame de coupe (lot de 25)", "Case IH", 57, 2.2),
    ("Récolte", "Courroie de batteur", "Claas", 140, 2.0),
    ("Récolte", "Courroie de variateur d'avancement", "Claas", 160, 2.0),
    ("Récolte", "Chaîne d'élévateur à grain", "Claas", 320, 1.9),
    ("Récolte", "Ficelle presse 130 m/kg (bobine)", "Toutes marques", 18, 1.6),
    ("Récolte", "Film d'enrubannage 750 mm", "Toutes marques", 70, 1.4),
    ("Récolte", "Filet balles rondes 1,23 m x 3000 m", "Toutes marques", 140, 1.4),
    ("Travail du sol", "Soc de charrue", "Lemken", 32, 2.3),
    ("Travail du sol", "Versoir de charrue", "Lemken", 160, 2.0),
    ("Travail du sol", "Disque crénelé 510 mm", "Lemken", 75, 2.0),
    ("Travail du sol", "Disque crénelé 520 mm", "Horsch", 78, 2.0),
    ("Travail du sol", "Pointe de déchaumeur", "Horsch", 14, 2.5),
    ("Travail du sol", "Dent de herse rotative", "Kuhn", 28, 2.3),
    ("Semis-épandage", "Palette d'épandeur", "Kuhn", 65, 2.0),
    ("Semis-épandage", "Palette d'épandeur", "Amazone", 68, 2.0),
    ("Semis-épandage", "Buse de pulvérisation (lot de 10)", "Amazone", 45, 2.2),
    ("Semis-épandage", "Soc semeur", "Kuhn", 22, 2.4),
    ("Semis-épandage", "Soc semeur", "Horsch", 24, 2.4),
]


def gen_catalogue_pieces(modeles_by_brand):
    rows = []
    n = 100001
    for brand in TRACTOR_BRANDS:
        for cat, lib, pmin, pmax in PIECES_MARQUE:
            achat = round(R.uniform(pmin, pmax), 2)
            mods = modeles_by_brand.get(brand, [])
            rows.append(dict(piece_ref=f"P-{n}", libelle=f"{lib} - {brand}", categorie=cat, marque_compatible=brand,
                             modeles_compatibles=R.sample(mods, min(len(mods), R.randint(1, 4))) if mods else [],
                             prix_achat_ht=achat, prix_vente_ht=round(achat * R.uniform(1.35, 1.8), 2),
                             fournisseur=f"{brand} Parts" if R.random() < .7 else "Distrib. Agri Pièces",
                             stock_mini=R.choice([1, 2, 4, 5, 10]), poids_kg=round(R.uniform(0.1, 25), 2),
                             date_maj=dt.date(2025, R.randint(1, 6), R.randint(1, 28))))
            n += R.randint(1, 7)
    for cat, lib, brand, achat, coef in PIECES_GENERIQUES:
        achat = round(achat * R.uniform(0.9, 1.1), 2)
        mods = modeles_by_brand.get(brand, [])
        rows.append(dict(piece_ref=f"P-{n}", libelle=lib if brand in ("Toutes marques", "Michelin") else f"{lib} - {brand}",
                         categorie=cat, marque_compatible=brand,
                         modeles_compatibles=R.sample(mods, min(len(mods), R.randint(1, 3))) if mods else [],
                         prix_achat_ht=achat, prix_vente_ht=round(achat * coef * R.uniform(0.95, 1.05), 2),
                         fournisseur="Michelin" if brand == "Michelin" else ("Distrib. Agri Pièces" if brand == "Toutes marques" else f"{brand} Parts"),
                         stock_mini=R.choice([2, 5, 10, 20]), poids_kg=round(R.uniform(0.3, 400 if cat == "Pneumatiques" else 30), 2),
                         date_maj=dt.date(2025, R.randint(1, 6), R.randint(1, 28))))
        n += R.randint(1, 7)

    f = "data/catalogue/catalogue_pieces.parquet"
    picks = R.sample(range(len(rows)), 12)
    for i in picks[:3]:
        r = rows[i]
        r["prix_vente_ht"] = round(r["prix_achat_ht"] * 0.8, 2)
        err(f, r["piece_ref"], "prix_vente_ht", "Prix de vente inférieur au prix d'achat (marge négative)",
            f"{r['prix_vente_ht']} < {r['prix_achat_ht']}", "Contrôle de marge, isoler dans AUDIT", "S6 Parquet")
    for i in picks[3:5]:
        r = rows[i]
        r["prix_vente_ht"] = None
        err(f, r["piece_ref"], "prix_vente_ht", "Prix de vente manquant", "NULL", "Rejet ou prix = achat * coef par défaut", "S6 Parquet")
    for i in picks[5:8]:
        r = rows[i]
        old = r["categorie"]
        r["categorie"] = {"Filtration": "FILTRES", "Moteur": "moteur", "Hydraulique": "Hydrau."}.get(old, old.upper())
        err(f, r["piece_ref"], "categorie", "Catégorie mal orthographiée / casse différente", f"{r['categorie']} (attendu : {old})",
            "Table de correspondance + UPPER/TRIM", "S6 Parquet")
    for i in picks[8:10]:
        d = dict(rows[i])
        d["date_maj"] = dt.date(2023, 3, 1)
        d["prix_vente_ht"] = round(d["prix_vente_ht"] * 0.92, 2) if d["prix_vente_ht"] else None
        rows.append(d)
        err(f, d["piece_ref"], "piece_ref", "Référence en double (ancien tarif 2023)", d["piece_ref"],
            "Dédoublonner sur date_maj la plus récente", "S6 Parquet")
    r = rows[picks[10]]
    r["modeles_compatibles"] = r["modeles_compatibles"] + ["XX-INCONNU"]
    err(f, r["piece_ref"], "modeles_compatibles", "Modèle compatible inexistant dans le catalogue machines", "XX-INCONNU",
        "Contrôle d'intégrité après FLATTEN du tableau", "S6 Parquet")
    r = rows[picks[11]]
    r["poids_kg"] = -1.0
    err(f, r["piece_ref"], "poids_kg", "Poids négatif (valeur sentinelle)", -1, "Remplacer par NULL", "S6 Parquet")

    table = pa.Table.from_pylist(rows, schema=pa.schema([
        ("piece_ref", pa.string()), ("libelle", pa.string()), ("categorie", pa.string()),
        ("marque_compatible", pa.string()), ("modeles_compatibles", pa.list_(pa.string())),
        ("prix_achat_ht", pa.float64()), ("prix_vente_ht", pa.float64()), ("fournisseur", pa.string()),
        ("stock_mini", pa.int32()), ("poids_kg", pa.float64()), ("date_maj", pa.date32()),
    ]))
    pq.write_table(table, os.path.join(BASE, f))
    return rows


# --------------------------------------------------------------------------
# Concessions & employés
# --------------------------------------------------------------------------
def gen_concessions_employes():
    write_csv(os.path.join(DATA, "referentiels", "concessions.csv"),
              ["concession_id", "nom", "commune", "code_postal", "departement", "latitude", "longitude", "date_ouverture", "siege"],
              [[c[0], c[1], c[2], c[3], c[4], c[5], c[6], c[7], "OUI" if c[8] else "NON"] for c in CONCESSIONS])
    emps = []
    n = 1
    plan = {"C01": [("Directeur de site", 1), ("Commercial", 4), ("Magasinier", 2), ("Chef d'atelier", 1), ("Technicien", 6)],
            "C02": [("Directeur de site", 1), ("Commercial", 3), ("Magasinier", 2), ("Chef d'atelier", 1), ("Technicien", 5)],
            "C03": [("Directeur de site", 1), ("Commercial", 3), ("Magasinier", 1), ("Chef d'atelier", 1), ("Technicien", 5)],
            "C04": [("Directeur de site", 1), ("Commercial", 2), ("Magasinier", 1), ("Chef d'atelier", 1), ("Technicien", 4)]}
    plan["C01"] += [("Directeur général", 1), ("Responsable administratif et financier", 1), ("Comptable", 2), ("Data engineer", 1)]
    sal = {"Directeur de site": (52000, 65000), "Commercial": (34000, 48000), "Magasinier": (25000, 31000),
           "Chef d'atelier": (38000, 46000), "Technicien": (27000, 36000), "Directeur général": (85000, 95000),
           "Responsable administratif et financier": (55000, 65000), "Comptable": (30000, 38000), "Data engineer": (42000, 50000)}
    for cid, postes in plan.items():
        for poste, k in postes:
            for _ in range(k):
                prenom, nom = fake.first_name(), fake.last_name()
                eid = f"EMP{n:03d}"
                emps.append([eid, nom, prenom, poste, cid,
                             f"{slug(prenom)}.{slug(nom)}@agridome-exemple.fr",
                             f"06 {R.randint(10,99)} {R.randint(10,99)} {R.randint(10,99)} {R.randint(10,99)}",
                             fake.date_between(dt.date(2005, 1, 1), dt.date(2023, 12, 31)).isoformat(),
                             R.randint(*sal[poste]) // 100 * 100,
                             "FR76 " + " ".join("".join(str(R.randint(0, 9)) for _ in range(4)) for _ in range(5)) + " " + "".join(str(R.randint(0, 9)) for _ in range(3))])
                n += 1
    f = "data/referentiels/employes.csv"
    e = R.choice([x for x in emps if x[3] == "Technicien"])
    e[8] = ""
    err(f, e[0], "salaire_brut_annuel", "Salaire manquant", "(vide)", "NULL accepté mais signalé ; colonne à masquer (masking policy)", "S23 Masking")
    e = R.choice([x for x in emps if x[3] == "Commercial"])
    old = e[7]
    e[7] = dt.date.fromisoformat(old).strftime("%d/%m/%Y")
    err(f, e[0], "date_embauche", "Date au format JJ/MM/AAAA au lieu d'ISO", e[7], "TRY_TO_DATE(col, 'DD/MM/YYYY') en repli", "S5 Copy options")
    write_csv(os.path.join(BASE, f),
              ["employe_id", "nom", "prenom", "poste", "concession_id", "email", "telephone", "date_embauche", "salaire_brut_annuel", "iban"], emps)
    return emps


# --------------------------------------------------------------------------
# Clients
# --------------------------------------------------------------------------
LIEUX = ["des Puys", "du Moulin", "de la Limagne", "des Volcans", "du Sancy", "de la Sioule", "du Lembron", "des Combrailles",
         "de la Planèze", "du Cézallier", "des Chaumes", "de la Fontaine", "du Bois Noir", "des Gravières", "de l'Allier",
         "du Bourbonnais", "de la Margeride", "des Granges", "du Pré Haut", "de la Croix Blanche", "des Monts Dore",
         "du Plateau", "de Chassagne", "des Tilleuls", "du Lac", "de la Forêt", "des Sources", "du Val d'Allier"]


def gen_clients(n_clients=450):
    rows = []
    used_names = set()
    for i in range(1, n_clients + 1):
        com = R.choice(COMMUNES)
        orient_code = com[6] if R.random() < 0.75 else R.choice(list(ORIENT.keys()))
        forme = R.choices(["EARL", "GAEC", "SCEA", "Exploitant individuel", "SAS", "ETA", "CUMA"],
                          weights=[28, 26, 10, 22, 4, 6, 4])[0]
        nom, prenom = fake.last_name(), fake.first_name()
        if forme == "Exploitant individuel":
            rs = f"{nom} {prenom}"
        elif forme == "ETA":
            rs = f"ETA {nom}"
        elif forme == "CUMA":
            rs = f"CUMA {R.choice(LIEUX)}"
        else:
            rs = f"{forme} {R.choice(LIEUX)}"
        while rs in used_names:
            rs = f"{rs} {R.choice(['II', 'Frères', nom])}"
        used_names.add(rs)
        if forme in ("CUMA", "ETA"):
            sau = None
            orient = "Prestations / matériel partagé"
        else:
            lo, hi = {"GC": (80, 380), "EL": (45, 190), "PE": (60, 220), "VI": (6, 40)}[orient_code]
            sau = round(R.uniform(lo, hi), 1)
            orient = ORIENT[orient_code]
        dom = slug(rs)[:30] + ".fr"
        tel = (f"04 {R.choice(['70','71','73'])} {R.randint(10,99)} {R.randint(10,99)} {R.randint(10,99)}" if R.random() < .5
               else f"06 {R.randint(10,99)} {R.randint(10,99)} {R.randint(10,99)} {R.randint(10,99)}")
        rows.append([f"CLI{i:05d}", rs, forme, make_siret(), nom, prenom, f"{slug(prenom)}.{slug(nom)}@{dom}", tel,
                     f"{R.randint(1, 60)} {R.choice(['route', 'chemin', 'lieu-dit', 'rue'])} {R.choice(['des Champs', 'du Moulin', 'de la Gare', 'Les Granges', 'du Stade', 'des Prés'])}",
                     com[1], com[0], com[2], sau, orient,
                     fake.date_between(dt.date(2008, 1, 1), dt.date(2024, 12, 31)).isoformat(), com[5]])
    f = "data/clients/clients.csv"
    S = "S5 Copy options / qualité"
    pool = R.sample(range(len(rows)), 60)
    k = iter(pool)
    for _ in range(5):
        r = rows[next(k)]
        old = r[6]
        r[6] = R.choice([old.replace("@", ""), old.replace("@", "@@"), old.replace(".", " ", 1), old.split("@")[0] + "@"])
        err(f, r[0], "email", "Email invalide", r[6], "Contrôle REGEXP_LIKE, mettre à NULL et tracer", S)
    for _ in range(6):
        r = rows[next(k)]
        d = r[7].replace(" ", "")
        r[7] = R.choice([f"+33 {d[1]} {d[2:4]} {d[4:6]} {d[6:8]} {d[8:]}", f"{d[:2]}-{d[2:4]}-{d[4:6]}-{d[6:8]}-{d[8:]}", d, f"{d[:2]}.{d[2:4]}.{d[4:6]}.{d[6:8]}.{d[8:]}"])
        err(f, r[0], "telephone", "Téléphone non normalisé", r[7], "Normaliser au format 0X XX XX XX XX (REGEXP_REPLACE)", S)
    for _ in range(2):
        r = rows[next(k)]
        r[7] = r[7].replace(" ", "")[:7]
        err(f, r[0], "telephone", "Téléphone tronqué (7 chiffres)", r[7], "Mettre à NULL et tracer", S)
    for kind in ("court", "lettre", "luhn"):
        r = rows[next(k)]
        if kind == "court":
            r[3] = r[3][:12]
        elif kind == "lettre":
            r[3] = r[3][:5] + "O" + r[3][6:]
        else:
            s = r[3]
            r[3] = s[:-1] + str((int(s[-1]) + 1) % 10)
        err(f, r[0], "siret", f"SIRET invalide ({kind})", r[3], "Contrôle longueur 14 + clé de Luhn (UDF SQL ou Python)", S)
    for _ in range(3):
        r = rows[next(k)]
        other = R.choice([c for c in COMMUNES if c[2] != r[11]])
        r[9] = other[1]
        err(f, r[0], "code_postal", "Code postal incohérent avec la commune/département", f"{r[9]} pour {r[10]} ({r[11]})",
            "Jointure référentiel communes, corriger depuis la commune", S)
    allier = [i for i in pool[24:] if rows[i][11] == "03"][:2] or [next(k)]
    for i in allier:
        r = rows[i]
        r[9] = r[9].lstrip("0")
        err(f, r[0], "code_postal", "Zéro initial perdu (export Excel)", r[9], "LPAD(code_postal, 5, '0') ; colonne typée VARCHAR", S)
    for _ in range(3):
        r = rows[next(k)]
        if r[12] is None:
            continue
        r[12] = R.choice([-r[12], 99999.0])
        err(f, r[0], "sau_ha", "SAU négative ou aberrante", r[12], "Règle qualité 0 < SAU < 2000 ha", S)
    for _ in range(2):
        r = rows[next(k)]
        r[1] = "  " + r[1].lower() + " "
        err(f, r[0], "raison_sociale", "Espaces parasites et casse", repr(r[1]), "TRIM + INITCAP/UPPER (ou TRIM_SPACE dans le FILE FORMAT)", S)
    r = rows[next(k)]
    r[14] = "2027-05-12"
    err(f, r[0], "date_creation_compte", "Date dans le futur", r[14], "Règle date <= CURRENT_DATE", S)
    r = rows[next(k)]
    r[14] = "12/05/2019"
    err(f, r[0], "date_creation_compte", "Format de date différent", r[14], "TRY_TO_DATE avec plusieurs formats / COALESCE", S)
    for _ in range(2):
        r = rows[next(k)]
        r[15] = ""
        err(f, r[0], "concession_rattachement", "Concession manquante", "(vide)", "Déduire du département (03->C03, 15->C04...)", S)
    # doublons exacts
    for _ in range(4):
        src = rows[next(k)]
        rows.insert(R.randint(0, len(rows)), list(src))
        err(f, src[0], "(ligne entière)", "Doublon exact", src[0], "SELECT DISTINCT / QUALIFY ROW_NUMBER() = 1", S)
    # même ID, données différentes
    for _ in range(3):
        src = rows[next(k)]
        c = list(src)
        c[6] = f"contact@{slug(c[1])[:25]}.fr"
        c[7] = f"06 {R.randint(10,99)} {R.randint(10,99)} {R.randint(10,99)} {R.randint(10,99)}"
        rows.append(c)
        err(f, src[0], "client_id", "Même client_id avec email/téléphone différents (mise à jour)", src[0],
            "Candidat SCD type 2 : MERGE + historisation", "S21 Streams / MERGE")
    clean_clients = {}
    for r in rows:
        clean_clients.setdefault(r[0], r)
    write_csv(os.path.join(BASE, f),
              ["client_id", "raison_sociale", "forme_juridique", "siret", "nom_contact", "prenom_contact", "email", "telephone",
               "adresse", "code_postal", "commune", "departement", "sau_ha", "orientation", "date_creation_compte",
               "concession_rattachement"], rows)
    return clean_clients


# --------------------------------------------------------------------------
# Ventes machines
# --------------------------------------------------------------------------
MONTH_W_MACH = [0.7, 0.9, 1.2, 1.1, 1.0, 1.1, 0.8, 0.5, 1.0, 1.0, 1.1, 1.5]


def pick_model(orient_label, etat_pref=None):
    code = {v: k for k, v in ORIENT.items()}.get(orient_label, "PE")
    cat = R.choices([T, O, TL, M, E], weights=[40, 42, 9, 6 if code == "GC" else 1, 2 if code == "EL" else 0.3])[0]
    cands = [m for m in MODELES if m[4] == cat]
    w = [3 if m[10] == code else 1 for m in cands]
    return R.choices(cands, weights=w)[0]


def serial(brand, year):
    return f"{SERIE_PREFIX[brand]}{year % 100:02d}{R.randint(100000, 999999)}"


def gen_ventes_machines(clients, emps, scale):
    by_conc_clients = {}
    for c in clients.values():
        by_conc_clients.setdefault(c[15] or "C01", []).append(c)
    vendeurs = {}
    for e in emps:
        if e[3] == "Commercial":
            vendeurs.setdefault(e[4], []).append(e[0])
    sales = []
    n = 1
    for year in range(2021, 2026):
        nb = int((300 + (year - 2021) * 18) * scale)
        for _ in range(nb):
            d = rand_date(year, year, MONTH_W_MACH)
            conc = R.choices(["C01", "C02", "C03", "C04"], weights=[35, 25, 25, 15])[0]
            cli = R.choice(by_conc_clients[conc]) if R.random() < .93 else R.choice(list(clients.values()))
            m = pick_model(cli[13])
            mid, brand, cat, prix = m[0], m[1], m[4], m[8]
            neuf = brand in CONTRAT and R.random() < .72
            infl = (1.03 ** (year - 2021))
            if neuf:
                af = year if R.random() < .8 else year - 1
                heures = R.randint(0, 12) if cat in MOTORISE else None
                pcat = round(prix / (1.03 ** (2025 - year)), -2)
                remise = round(R.uniform(3, 15), 1)
                pv = round(pcat * (1 - remise / 100), 0)
            else:
                age = R.randint(1, 12)
                af = year - age
                heures = int(age * R.uniform(350, 650)) if cat in MOTORISE else None
                pcat = round(prix * (0.87 ** age) * R.uniform(0.9, 1.1) / (1.03 ** (2025 - year)), -2)
                remise = round(R.choice([0, 0, 2, 3, 5]) + R.random(), 1)
                pv = round(pcat * (1 - remise / 100), 0)
            reprise, mod_rep = None, None
            if cat in (T, M, E, TL) and neuf and R.random() < .38:
                rm = R.choice([x for x in MODELES if x[4] == cat])
                reprise = round(pv * R.uniform(0.15, 0.4), -2)
                mod_rep = f"{rm[1]} {rm[2]} ({year - R.randint(6, 14)})"
            if d > dt.date(2025, 10, 15):
                statut = R.choice(["COMMANDE", "COMMANDE", "LIVREE"])
            else:
                statut = "ANNULEE" if R.random() < .04 else "LIVREE"
            fin = R.choices(["COMPTANT", "CREDIT", "CREDIT_BAIL", "LOA"], weights=[18, 45, 25, 12])[0]
            com = R.choice(["", "", "", "", "Livraison avant moisson", "Client fidèle - remise fidélité",
                            "Reprise expertisée par l'atelier", "Démonstration effectuée", "Mise en route sur l'exploitation",
                            "Financement validé par la banque"])
            sales.append(dict(vente_id=f"VM{year}{n:05d}", date_vente=d, concession_id=conc, client_id=cli[0],
                              vendeur_id=R.choice(vendeurs[conc]), modele_id=mid, numero_serie=serial(brand, af),
                              etat="NEUF" if neuf else "OCCASION", annee_fabrication=af, heures_compteur=heures,
                              prix_catalogue_ht=pcat, remise_pct=remise, prix_vente_ht=pv, montant_reprise_ht=reprise,
                              modele_reprise=mod_rep, financement=fin, statut=statut, commentaire=com))
            n += 1
    sales.sort(key=lambda s: s["date_vente"])
    return sales


def write_ventes_machines(sales):
    header = ["vente_id", "date_vente", "concession_id", "client_id", "vendeur_id", "modele_id", "numero_serie", "etat",
              "annee_fabrication", "heures_compteur", "prix_catalogue_ht", "remise_pct", "prix_vente_ht", "montant_reprise_ht",
              "modele_reprise", "financement", "statut", "commentaire"]
    by_year = {}
    for s in sales:
        by_year.setdefault(s["date_vente"].year, []).append(s)
    S5 = "S5 Copy options"

    def as_row(s, date_fmt="%Y-%m-%d"):
        rep = s["montant_reprise_ht"]
        rep_s = rep if rep is not None else R.choice(["", "NULL"])
        return [s["vente_id"], s["date_vente"].strftime(date_fmt), s["concession_id"], s["client_id"], s["vendeur_id"],
                s["modele_id"], s["numero_serie"], s["etat"], s["annee_fabrication"], s["heures_compteur"],
                s["prix_catalogue_ht"], s["remise_pct"], s["prix_vente_ht"], rep_s, s["modele_reprise"], s["financement"],
                s["statut"], s["commentaire"]]

    err("data/ventes_machines/*.csv", "(tous fichiers)", "montant_reprise_ht",
        "Absence de reprise codée tantôt vide, tantôt 'NULL' en texte", "'' / 'NULL'",
        "FILE FORMAT ... NULL_IF = ('NULL', '') + EMPTY_FIELD_AS_NULL = TRUE", S5)

    for year, lst in by_year.items():
        f = f"data/ventes_machines/ventes_machines_{year}.csv"
        date_fmt = "%d/%m/%Y" if year == 2021 else "%Y-%m-%d"
        rows = [as_row(s, date_fmt) for s in lst]
        idx = R.sample(range(len(rows)), 30)
        it = iter(idx)
        if year == 2021:
            err(f, "(fichier entier)", "date_vente", "Fichier exporté par l'ancien logiciel : dates JJ/MM/AAAA",
                "15/03/2021", "FILE FORMAT dédié avec DATE_FORMAT = 'DD/MM/YYYY'", S5)
        if year == 2022:
            for bad in ("2022-02-30", "N/C"):
                i = next(it)
                rows[i][1] = bad
                err(f, rows[i][0], "date_vente", "Date invalide", bad, "ON_ERROR = CONTINUE puis VALIDATE() / rejet AUDIT", S5)
            for _ in range(2):
                i = next(it)
                rows[i][12] = R.choice(["N/A", f"{int(lst[i]['prix_vente_ht']):,}".replace(",", " ") + ",00"])
                err(f, rows[i][0], "prix_vente_ht", "Montant non numérique (N/A ou format français)", rows[i][12],
                    "VALIDATION_MODE = RETURN_ERRORS pour repérer, puis TRY_TO_NUMBER", S5)
            i = next(it)
            s = lst[i]
            rows[i] = Raw(";".join(fmt(v) for v in as_row(s)[:-1]) + ";Reprise ; reliquat payé en 2 fois")
            err(f, s["vente_id"], "commentaire", "Point-virgule non échappé dans le commentaire -> 19 colonnes au lieu de 18",
                "Reprise ; reliquat...", "ERROR_ON_COLUMN_COUNT_MISMATCH / ON_ERROR = SKIP_FILE vs CONTINUE (comparer)", S5)
        if year == 2023:
            for _ in range(2):
                i = next(it)
                rows[i][17] = ("Client très exigeant sur les délais : la machine doit impérativement être livrée et mise en route "
                               "avant le début de la moisson, avec formation du chauffeur à la console, réglages de coupe validés "
                               "sur parcelle, contrôle du GPS RTK, vérification complète des niveaux, et rappel de l'atelier sous "
                               "huit jours pour un premier point de fonctionnement avec le chef de culture.")
                err(f, rows[i][0], "commentaire", f"Commentaire de {len(rows[i][17])} caractères (> VARCHAR(255) prévu)",
                    rows[i][17][:30] + "...", "TRUNCATECOLUMNS = TRUE (ou ENFORCE_LENGTH = FALSE)", S5)
            i = next(it)
            rows[i][3] = "CLI09999"
            err(f, rows[i][0], "client_id", "Client inexistant (orphelin)", "CLI09999", "Contrôle d'intégrité, client 'INCONNU' (-1) dans la dimension", "Qualité")
            i = next(it)
            rows[i][5] = "JD-6R195"
            err(f, rows[i][0], "modele_id", "Modèle inexistant (faute de frappe 6R 195)", "JD-6R195", "Rejet AUDIT ou correspondance JD-6R185", "Qualité")
            for _ in range(2):
                i = next(it)
                rows[i][11] = R.choice([150.0, -5.0])
                err(f, rows[i][0], "remise_pct", "Remise hors bornes", rows[i][11], "Règle 0 <= remise <= 40", "Qualité")
        if year == 2024:
            for _ in range(2):
                i = next(it)
                rows[i][12] = round(float(rows[i][12]) * 10, 0)
                err(f, rows[i][0], "prix_vente_ht", "Prix x10 (zéro en trop), incohérent avec prix catalogue et remise",
                    rows[i][12], "Contrôle prix_vente ≈ prix_catalogue × (1 - remise)", "Qualité")
            cand = [i for i in idx[10:] if lst[i]["etat"] == "NEUF" and lst[i]["heures_compteur"] is not None][:2]
            for i in cand:
                rows[i][9] = R.randint(1800, 3200)
                err(f, rows[i][0], "heures_compteur", "Machine NEUVE avec un compteur élevé", rows[i][9], "Règle métier NEUF -> heures < 50", "Qualité")
            cand = [i for i in idx[12:] if lst[i]["etat"] == "OCCASION"][:2]
            for i in cand:
                rows[i][8] = 2026
                err(f, rows[i][0], "annee_fabrication", "Année de fabrication postérieure à la vente", 2026, "Règle annee_fabrication <= YEAR(date_vente)", "Qualité")
            for val in ("Livrée", "LIVRE"):
                i = next(it)
                rows[i][16] = val
                err(f, rows[i][0], "statut", "Statut hors liste de valeurs", val, "Normaliser vers LIVREE", "Qualité")
            cand = [i for i in idx[20:] if MOD[lst[i]["modele_id"]][1] not in CONTRAT][:2]
            for i in cand:
                rows[i][7] = "NEUF"
                err(f, rows[i][0], "etat", "Vente NEUVE d'une marque non distribuée (règle de contrat)",
                    MOD[lst[i]["modele_id"]][1], "Jointure catalogue.distribution = 'CONTRAT'", "Qualité")
        if year == 2025:
            # doublons inter-fichiers : les 3 dernières ventes 2024 réexportées dans 2025
            tail = by_year[2024][-3:]
            for s in tail:
                rows.insert(0, as_row(s))
                err(f, s["vente_id"], "(ligne entière)", "Vente 2024 réexportée dans le fichier 2025 (doublon inter-fichiers)",
                    s["vente_id"], "Dédoublonner sur vente_id (QUALIFY) ; METADATA$FILENAME pour tracer la source", S5)
            pos = len(rows) // 2
            rows.insert(pos, Raw(";".join(header)))
            err(f, f"ligne ~{pos + 2}", "(ligne entière)", "En-tête répété au milieu du fichier (concaténation de 2 exports)",
                "vente_id;date_vente;...", "ON_ERROR = CONTINUE + filtre ; SKIP_HEADER ne traite que la 1re ligne", S5)
        write_csv(os.path.join(BASE, f), header, rows)


# --------------------------------------------------------------------------
# Parc machines
# --------------------------------------------------------------------------
def gen_parc(sales, clients):
    parc = []
    for s in sales:
        if s["statut"] != "LIVREE":
            continue
        parc.append(dict(numero_serie=s["numero_serie"], modele_id=s["modele_id"], client_id=s["client_id"],
                         concession_id=s["concession_id"], annee_fabrication=s["annee_fabrication"],
                         date_mise_en_service=s["date_vente"] + dt.timedelta(days=R.randint(0, 20)),
                         heures_initiales=s["heures_compteur"] or 0, origine="VENDU_AGRIDOME", date_vente=s["date_vente"]))
    cl = list(clients.values())
    for origine, k in (("VENDU_AGRIDOME_AVANT_2021", 520), ("EXTERNE", 160)):
        for _ in range(k):
            m = R.choice(MODELES)
            c = R.choice(cl)
            af = R.randint(2010, 2020)
            mes = dt.date(af, R.randint(1, 12), R.randint(1, 28))
            parc.append(dict(numero_serie=serial(m[1], af), modele_id=m[0], client_id=c[0], concession_id=c[15] or "C01",
                             annee_fabrication=af, date_mise_en_service=mes,
                             heures_initiales=0, origine=origine))
    for p in parc:
        m = MOD[p["modele_id"]]
        p["categorie"] = m[4]
        p["connecte"] = bool(m[9] and p["annee_fabrication"] >= 2018)
        p["usage_h_an"] = {T: R.randint(350, 750), M: R.randint(150, 320), E: R.randint(400, 700), TL: R.randint(450, 900)}.get(m[4], 0)
    write_csv(os.path.join(DATA, "parc", "parc_machines.csv"),
              ["numero_serie", "modele_id", "client_id", "concession_id", "annee_fabrication", "date_mise_en_service",
               "heures_initiales", "connecte", "origine"],
              [[p["numero_serie"], p["modele_id"], p["client_id"], p["concession_id"], p["annee_fabrication"],
                p["date_mise_en_service"].isoformat(), p["heures_initiales"], "TRUE" if p["connecte"] else "FALSE", p["origine"]]
               for p in parc])
    return parc


def heures_at(p, d):
    years = max(0, (d - p["date_mise_en_service"]).days / 365.25)
    return round(p["heures_initiales"] + years * p["usage_h_an"], 1)


# --------------------------------------------------------------------------
# Ventes pièces
# --------------------------------------------------------------------------
SEASON_CAT = {
    "Usure coupe": [0.3, 0.3, 0.5, 0.9, 1.6, 2.4, 2.6, 1.4, 0.8, 0.6, 0.4, 0.3],
    "Récolte": [0.3, 0.3, 0.4, 0.6, 1.4, 2.4, 2.8, 1.6, 1.0, 0.7, 0.4, 0.3],
    "Travail du sol": [0.6, 0.9, 1.4, 1.2, 0.6, 0.4, 0.7, 1.6, 2.0, 1.8, 1.0, 0.6],
    "Semis-épandage": [0.7, 1.4, 1.8, 1.4, 0.8, 0.4, 0.4, 0.8, 1.6, 1.6, 0.8, 0.5],
}
MONTH_W_PIECES = [0.7, 0.8, 1.1, 1.2, 1.2, 1.5, 1.6, 1.1, 1.1, 1.0, 0.8, 0.7]


def gen_ventes_pieces(pieces, clients, scale):
    header = ["ligne_id", "ticket_id", "date_ticket", "concession_id", "client_id", "piece_ref", "type_ligne", "quantite",
              "prix_unitaire_ht", "remise_pct", "canal"]
    cl = list(clients.values())
    good_pieces = [p for p in pieces if p["prix_vente_ht"]]
    seen = set()
    uniq = []
    for p in good_pieces:
        if p["piece_ref"] not in seen:
            seen.add(p["piece_ref"])
            uniq.append(p)
    base_monthly = 900 * scale
    lid, tid = 1, 1
    files = {}
    for year in range(2021, 2026):
        for month in range(1, 13):
            w = [SEASON_CAT.get(p["categorie"], [1] * 12)[month - 1] for p in uniq]
            nlines = int(base_monthly * MONTH_W_PIECES[month - 1] * (1.04 ** (year - 2021)) * R.uniform(0.92, 1.08))
            rows = []
            last = (dt.date(year + (month == 12), month % 12 + 1, 1) - dt.timedelta(days=1)).day
            while len(rows) < nlines:
                d = dt.date(year, month, R.randint(1, last))
                if d.weekday() == 6:
                    continue
                conc = R.choices(["C01", "C02", "C03", "C04"], weights=[35, 25, 25, 15])[0]
                cli = R.choice(cl)[0] if R.random() < .78 else ""
                canal = R.choices(["COMPTOIR", "ATELIER", "WEB"], weights=[58, 36, 6])[0]
                for _ in range(R.choices([1, 2, 3, 4, 5], weights=[40, 25, 17, 10, 8])[0]):
                    p = R.choices(uniq, weights=w)[0]
                    retour = R.random() < 0.012
                    q = R.choices([1, 2, 3, 4, 5, 10, 20], weights=[45, 20, 10, 8, 7, 6, 4])[0]
                    if p["categorie"] == "Pneumatiques":
                        q = R.choice([1, 2, 2, 4])
                    rem = R.choice([0, 0, 0, 5, 10]) if cli else 0
                    rows.append([f"LP{lid:07d}", f"T{tid:07d}", d.isoformat(), conc, cli, p["piece_ref"],
                                 "RETOUR" if retour else "VENTE", -q if retour else q,
                                 round(p["prix_vente_ht"] * (1.03 ** (year - 2025)), 2), rem, canal])
                    lid += 1
                tid += 1
            rows.sort(key=lambda r: r[2])
            files[(year, month)] = rows

    S = "Qualité"
    keys = list(files.keys())
    for _ in range(4):
        y, m = R.choice(keys)
        r = R.choice([r for r in files[(y, m)] if r[6] == "VENTE"])
        r[7] = -abs(r[7])
        err(f"data/ventes_pieces/ventes_pieces_{y}_{m:02d}.csv", r[0], "quantite", "Quantité négative sur une ligne de type VENTE", r[7],
            "Règle : quantite < 0 seulement si type_ligne = 'RETOUR'", S)
    for bad in ("P-000000", "P-99999X", "p-100001 "):
        y, m = R.choice(keys)
        r = R.choice(files[(y, m)])
        r[5] = bad
        err(f"data/ventes_pieces/ventes_pieces_{y}_{m:02d}.csv", r[0], "piece_ref", "Référence pièce inconnue / mal saisie", repr(bad),
            "UPPER(TRIM()) puis jointure catalogue ; sinon AUDIT", S)
    for _ in range(3):
        y, m = R.choice(keys)
        r = R.choice(files[(y, m)])
        r[8] = 0.0
        err(f"data/ventes_pieces/ventes_pieces_{y}_{m:02d}.csv", r[0], "prix_unitaire_ht", "Prix unitaire à 0 (geste commercial non tracé ?)", 0,
            "Signaler, ne pas rejeter", S)
    for _ in range(2):
        y, m = R.choice(keys)
        r = R.choice(files[(y, m)])
        r[7] = "2,5"
        err(f"data/ventes_pieces/ventes_pieces_{y}_{m:02d}.csv", r[0], "quantite", "Quantité décimale avec virgule sur un article unitaire", "2,5",
            "Colonne NUMBER -> erreur de COPY ; ON_ERROR = CONTINUE puis analyse", "S5 Copy options")
    for y, m in keys:
        write_csv(os.path.join(DATA, "ventes_pieces", f"ventes_pieces_{y}_{m:02d}.csv"), header, files[(y, m)])
    shutil.copy(os.path.join(DATA, "ventes_pieces", "ventes_pieces_2024_06.csv"),
                os.path.join(DATA, "ventes_pieces", "ventes_pieces_2024_06_v2.csv"))
    err("data/ventes_pieces/ventes_pieces_2024_06_v2.csv", "(fichier entier)", "(toutes)",
        "Ré-export identique de juin 2024 sous un autre nom", f"{len(files[(2024, 6)])} lignes en double",
        "Les métadonnées de COPY ne protègent pas d'un fichier renommé : PATTERN strict ou dédoublonnage sur ligne_id", "S5 Copy options")
    return sum(len(v) for v in files.values())


# --------------------------------------------------------------------------
# Ordres de réparation (atelier)
# --------------------------------------------------------------------------
COMMENTS = {
    "Entretien périodique": [
        "Entretien {h} h : vidange moteur, rempl. filtres huile/gazole/air, graissage complet. RAS.",
        "Révision annuelle. Vidange pont AR + boîte, filtre hydr. remplacé. Niveaux OK.",
        "Entretien constructeur {h} h effectué selon carnet, contrôle courroies et durites. Rien à signaler.",
        "Visite d'entretien avant saison, filtres + huile, contrôle éclairage et freins.",
    ],
    "Moteur": [
        "Surchauffe moteur signalée par le client. Pompe à eau HS (fuite au joint), remplacée + liquide de refroidissement.",
        "Perte de puissance, injecteur cyl. 3 défectueux. Remplacement injecteur et purge circuit gazole.",
        "Voyant température allumé en charge, radiateur colmaté par les poussières. Nettoyage + thermostat remplacé.",
        "Fumée noire à l'accélération, filtre à air colmaté et turbo à surveiller. Nettoyage FAP lancé.",
        "Moteur cale à chaud. Capteur pression rampe remplacé, mise à jour calculateur moteur.",
    ],
    "Hydraulique": [
        "Relevage AR ne monte plus en charge. Pompe hydraulique usée, remplacée. Essai OK.",
        "Fuite sur vérin de direction, kit joints changé. Contrôle pression OK à 200 bar.",
        "Distributeur AR n°2 fuit, coupleur rapide remplacé + flexible éclaté sur chargeur.",
        "Baisse de pression hydraulique et huile chaude, filtre hydr. colmaté + capteur de pression HS.",
    ],
    "Transmission": [
        "Patinage embrayage en côte, disque d'embrayage usé remplacé.",
        "Bruit au pont avant, roulement de réducteur changé. Vidange pont AV.",
        "À-coups au passage des gammes, calibration transmission refaite au diag.",
    ],
    "Électronique": [
        "Écran console noir au démarrage, faisceau oxydé derrière la cabine refait. Mise à jour logicielle.",
        "Code défaut capteur de vitesse de roue, capteur remplacé et effacement des défauts.",
        "Guidage GPS perd le signal RTK, antenne remplacée et paramétrage refait avec le client.",
        "Batterie se décharge la nuit, consommation parasite sur module télématique, module remplacé.",
    ],
    "Pneumatique": [
        "Crevaison pneu AR droit, réparation à chaud impossible : rempl. pneu Michelin AxioBib 2.",
        "Usure irrégulière des pneus AV, parallélisme refait et pression ajustée.",
        "Changement des 4 pneus avant saison, géométrie OK.",
    ],
    "Climatisation / cabine": [
        "Clim ne refroidit plus, recharge gaz + filtre déshydrateur. Compresseur OK.",
        "Compresseur de clim bruyant puis bloqué, remplacé. Recharge et test d'étanchéité.",
        "Vitre de porte cassée par un caillou, remplacée. Joints contrôlés.",
    ],
    "Organes de récolte / coupe": [
        "Barre de coupe : 25 sections de lame et 6 doigts remplacés avant moisson.",
        "Courroie de batteur déchirée en pleine récolte, remplacée sur l'exploitation (intervention dépannage).",
        "Chaîne d'élévateur à grain détendue et usée, remplacée. Réglage des contre-batteurs.",
        "Couteaux d'ensileuse affûtés et 8 remplacés, contre-couteau réglé.",
        "Pick-up de la presse : dents cassées remplacées, liage filet réglé.",
    ],
    "Préparation livraison": [
        "Préparation avant livraison : contrôle des niveaux, montage des options, essai routier, mise en main client.",
        "PDI machine neuve, paramétrage console et guidage, formation chauffeur 2 h.",
    ],
}


def gen_ordres(parc, emps, scale):
    techs = {}
    for e in emps:
        if e[3] == "Technicien":
            techs.setdefault(e[4], []).append(e[0])
    ors = []
    truth = []
    n = 1
    for p in parc:
        cat = p["categorie"]
        start = max(p["date_mise_en_service"], START)
        if start > END:
            continue
        # entretiens
        nb_ent = int(((END - start).days / 365.25) * (1.2 if cat in MOTORISE else 0.35) * scale)
        events = []
        for _ in range(nb_ent):
            events.append(("ENTRETIEN", "Entretien périodique", start + dt.timedelta(days=R.randint(0, (END - start).days))))
        nb_rep = int(((END - start).days / 365.25) * R.uniform(0.2, 0.9) * scale)
        for _ in range(nb_rep):
            if cat in MOTORISE:
                c = R.choices(["Moteur", "Hydraulique", "Transmission", "Électronique", "Pneumatique", "Climatisation / cabine",
                               "Organes de récolte / coupe"],
                              weights=[18, 20, 10, 18, 14, 10, 30 if cat in (M, E) else 0])[0]
            else:
                c = R.choices(["Hydraulique", "Organes de récolte / coupe", "Pneumatique", "Électronique"], weights=[30, 50, 12, 8])[0]
            d = start + dt.timedelta(days=R.randint(0, (END - start).days))
            typ = "GARANTIE" if (d - p["date_mise_en_service"]).days < 730 and p["origine"] == "VENDU_AGRIDOME" and R.random() < .6 else "REPARATION"
            events.append((typ, c, d))
        if p["origine"] == "VENDU_AGRIDOME" and p["date_mise_en_service"] >= START and R.random() < .8:
            gap = (p["date_mise_en_service"] - p["date_vente"]).days
            events.append(("PREPARATION", "Préparation livraison", p["date_mise_en_service"] - dt.timedelta(days=R.randint(0, max(gap, 0)))))
        for typ, c, d in events:
            if d.weekday() == 6 and typ != "PREPARATION":
                d += dt.timedelta(days=1)
            dur = R.choice([0, 0, 1, 1, 2, 3, 5, 8]) if typ != "ENTRETIEN" else R.choice([0, 0, 1])
            mo = round(R.uniform(1.5, 4) if typ == "ENTRETIEN" else R.uniform(1, 14), 1)
            taux = 78 + (d.year - 2021) * 3.5
            pieces = round(R.uniform(120, 650) if typ == "ENTRETIEN" else R.uniform(40, 3800), 2)
            h = heures_at(p, d) if cat in MOTORISE else None
            txt = R.choice(COMMENTS[c]).format(h=int(round((h or 500) / 250.0) * 250) or 250)
            orid = f"OR{d.year}{n:06d}"
            ors.append([orid, p["numero_serie"], p["client_id"], p["concession_id"], d.isoformat(),
                        (d + dt.timedelta(days=dur)).isoformat(), typ, h, mo, taux, pieces,
                        R.choice(techs[p["concession_id"]]), txt])
            truth.append([orid, c])
            n += 1
    return ors, truth


def finalize_ordres(ors, truth, anomaly_ors):
    for a in anomaly_ors:
        ors.append(a["row"])
        truth.append([a["row"][0], a["categorie"]])
    ors.sort(key=lambda r: r[4])
    f = "data/ateliers/ordres_reparation.csv"
    S = "Qualité"
    idx = R.sample(range(len(ors)), 30)
    it = iter(idx)
    for _ in range(3):
        r = ors[next(it)]
        d0 = dt.date.fromisoformat(r[4])
        r[5] = (d0 - dt.timedelta(days=R.randint(2, 30))).isoformat()
        err(f, r[0], "date_cloture", "Date de clôture antérieure à l'ouverture", f"{r[4]} -> {r[5]}", "Règle date_cloture >= date_ouverture", S)
    for _ in range(2):
        r = ors[next(it)]
        if r[7] is None:
            continue
        r[7] = round(r[7] / 10, 1)
        err(f, r[0], "heures_compteur", "Compteur horaire en baisse par rapport aux OR précédents (saisie /10)", r[7],
            "LAG() OVER (PARTITION BY numero_serie ORDER BY date) pour détecter", S)
    for _ in range(2):
        r = ors[next(it)]
        r[1] = r[1][:-2] + "XX"
        err(f, r[0], "numero_serie", "Numéro de série absent du parc", r[1], "Jointure parc_machines ; AUDIT", S)
    for _ in range(2):
        r = ors[next(it)]
        r[8] = -r[8]
        err(f, r[0], "temps_mo_h", "Temps de main-d'œuvre négatif", r[8], "Règle temps_mo_h > 0", S)
    for _ in range(3):
        r = ors[next(it)]
        r[12] = ""
        err(f, r[0], "commentaire_technicien", "Commentaire vide (impossible à classer par l'IA)", "(vide)",
            "Exclure de AI_CLASSIFY, catégorie 'Non renseigné'", "S12 Cortex AI")
    write_csv(os.path.join(BASE, f),
              ["or_id", "numero_serie", "client_id", "concession_id", "date_ouverture", "date_cloture", "type_intervention",
               "heures_compteur", "temps_mo_h", "taux_horaire_ht", "montant_pieces_ht", "technicien_id", "commentaire_technicien"], ors)
    write_csv(os.path.join(SOL, "ordres_reparation_categories.csv"), ["or_id", "categorie_reelle"], truth)
    return len(ors)


# --------------------------------------------------------------------------
# Télémétrie (NDJSON gzip, un fichier par jour) -> Snowpipe
# --------------------------------------------------------------------------
MONTH_ACTIVE = [0.15, 0.2, 0.45, 0.6, 0.6, 0.7, 0.8, 0.6, 0.55, 0.55, 0.3, 0.15]


def gen_telemetrie(parc, clients, emps, scale):
    year = 2025
    connected = [p for p in parc if p["connecte"] and p["categorie"] in MOTORISE and p["date_mise_en_service"] <= dt.date(2025, 9, 1)]
    R.shuffle(connected)
    fleet = connected[: int(150 * min(scale, 3))]
    coords = {c[0]: c for c in COMMUNES}
    techs = {}
    for e in emps:
        if e[3] == "Technicien":
            techs.setdefault(e[4], []).append(e[0])
    # anomalies
    anomalies = []
    anomaly_ors = []
    eligible = [p for p in fleet if p["date_mise_en_service"] < dt.date(2025, 1, 1)]
    for kind, k in (("SURCHAUFFE_MOTEUR", 12), ("PERTE_PRESSION_HYDRAULIQUE", 6)):
        for p in R.sample(eligible, k):
            eligible.remove(p)
            fail = dt.date(2025, R.choice([4, 5, 6, 7, 7, 8, 9, 10]), R.randint(1, 28))
            anomalies.append(dict(numero_serie=p["numero_serie"], type=kind, debut_derive=fail - dt.timedelta(days=12), date_panne=fail))
            txt = (R.choice(COMMENTS["Moteur"][:3]) if kind == "SURCHAUFFE_MOTEUR"
                   else R.choice([COMMENTS["Hydraulique"][0], COMMENTS["Hydraulique"][3]]))
            anomaly_ors.append(dict(categorie="Moteur" if kind == "SURCHAUFFE_MOTEUR" else "Hydraulique", row=[
                f"OR2025A{len(anomaly_ors) + 1:05d}", p["numero_serie"], p["client_id"], p["concession_id"], fail.isoformat(),
                (fail + dt.timedelta(days=R.randint(1, 4))).isoformat(), "REPARATION", heures_at(p, fail), round(R.uniform(4, 12), 1),
                92.0, round(R.uniform(600, 3500), 2), R.choice(techs[p["concession_id"]]), txt]))
    anom_by = {a["numero_serie"]: a for a in anomalies}
    write_csv(os.path.join(SOL, "anomalies_telemetrie.csv"), ["numero_serie", "type_anomalie", "debut_derive", "date_panne"],
              [[a["numero_serie"], a["type"], a["debut_derive"].isoformat(), a["date_panne"].isoformat()] for a in anomalies])

    fdir = "data/telemetrie"
    # machines aux particularités volontaires
    p_fmt = fleet[0]          # format d'horodatage différent
    p_reset = fleet[1]        # compteur moteur remis à zéro
    reset_date = dt.date(2025, 6, 2)
    reset_base = [None]
    drift_brands = {"John Deere"}  # schéma modifié à partir du 1er septembre
    err(f"{fdir}/2025/*", p_fmt["numero_serie"], "horodatage", "Horodatage au format 'JJ/MM/AAAA HH:MI:SS' pour ce boîtier",
        "14/06/2025 09:00:00", "TRY_TO_TIMESTAMP(v:horodatage::string, 'DD/MM/YYYY HH24:MI:SS') en repli", "S6 Données semi-structurées")
    err(f"{fdir}/2025/*", p_reset["numero_serie"], "moteur.heures_moteur", "Compteur moteur remis à zéro le 2025-06-02 (boîtier remplacé)",
        "chute à ~0", "Détection via LAG() ; corriger par offset", "Qualité")
    err(f"{fdir}/2025/09..12/*", "machines John Deere", "moteur.temp_liquide_c",
        "Évolution de schéma : champ renommé 'temperature_liquide_c' après mise à jour firmware (01/09/2025)", "temperature_liquide_c",
        "COALESCE(v:moteur:temp_liquide_c, v:moteur:temperature_liquide_c) ; montre l'intérêt de VARIANT", "S6 / S11 Snowpipe")
    ghost = "1RW99000000"
    err(f"{fdir}/2025/03/*", ghost, "numero_serie", "Machine de démonstration absente du parc", ghost, "Jointure parc ; isoler", "Qualité")

    total, dups, sentinels, badpos = 0, 0, 0, 0
    hours = {p["numero_serie"]: heures_at(p, dt.date(2025, 1, 1)) for p in fleet}
    for d in daterange(dt.date(2025, 1, 1), dt.date(2025, 12, 31)):
        recs = []
        act = MONTH_ACTIVE[d.month - 1] * (0.35 if d.weekday() == 6 else 1)
        for p in fleet:
            if p["date_mise_en_service"] > d:
                continue
            cat = p["categorie"]
            a = act if cat != M else (0.85 if d.month in (7, 8) else (0.25 if d.month in (6, 9) else 0.01))
            if R.random() > a:
                continue
            cli = clients.get(p["client_id"])
            com = coords.get(cli[10]) if cli else None
            lat0, lon0 = (com[3], com[4]) if com else (45.8, 3.1)
            nread = R.randint(5, 11)
            h0 = R.randint(6, 9)
            an = anom_by.get(p["numero_serie"])
            for k in range(nread):
                ts = dt.datetime(d.year, d.month, d.day, min(h0 + k, 22), R.randint(0, 59), R.randint(0, 59))
                hours[p["numero_serie"]] += 1.0
                hm = hours[p["numero_serie"]]
                if p is p_reset and d >= reset_date:
                    if reset_base[0] is None:
                        reset_base[0] = hm - 2.0
                    hm = hm - reset_base[0]
                charge = R.randint(35, 95)
                temp = round(R.gauss(86 + charge * 0.05, 1.8), 1)
                pres = round(R.gauss(195, 6), 1)
                th = round(R.gauss(58 + charge * 0.08, 2.5), 1)
                codes = []
                if an and an["debut_derive"] <= d <= an["date_panne"]:
                    prog = (d - an["debut_derive"]).days / 12
                    if an["type"] == "SURCHAUFFE_MOTEUR":
                        temp = round(temp + prog * R.uniform(14, 22), 1)
                        if temp > 104:
                            codes.append({"code": "SPN 110 FMI 0", "libelle": "Température liquide de refroidissement élevée", "gravite": "HAUTE"})
                    else:
                        pres = round(pres - prog * R.uniform(45, 70), 1)
                        th = round(th + prog * 18, 1)
                        if pres < 150:
                            codes.append({"code": "SPN 127 FMI 1", "libelle": "Pression hydraulique basse", "gravite": "MOYENNE"})
                elif R.random() < 0.004:
                    codes.append(R.choice([
                        {"code": "SPN 3251 FMI 0", "libelle": "Pression différentielle FAP élevée", "gravite": "MOYENNE"},
                        {"code": "SPN 1761 FMI 1", "libelle": "Niveau AdBlue bas", "gravite": "FAIBLE"},
                        {"code": "SPN 168 FMI 1", "libelle": "Tension batterie basse", "gravite": "FAIBLE"}]))
                if R.random() < 0.0015:
                    temp = R.choice([999.0, -40.0])
                    sentinels += 1
                pos = {"lat": round(lat0 + R.uniform(-0.04, 0.04), 5), "lon": round(lon0 + R.uniform(-0.05, 0.05), 5)}
                if R.random() < 0.002:
                    pos = R.choice([None, {"lat": 0.0, "lon": 0.0}])
                    badpos += 1
                moteur = {"regime_tr_min": int(R.gauss(1400 + charge * 7, 80)), "charge_pct": charge, "heures_moteur": round(hm, 1)}
                brand = MOD[p["modele_id"]][1]
                if brand in drift_brands and d >= dt.date(2025, 9, 1):
                    moteur["temperature_liquide_c"] = temp
                else:
                    moteur["temp_liquide_c"] = temp
                rec = {
                    "msg_id": str(uuid.UUID(int=R.getrandbits(128))),
                    "numero_serie": p["numero_serie"],
                    "horodatage": ts.strftime("%d/%m/%Y %H:%M:%S") if p is p_fmt else ts.isoformat() + "Z",
                    "position": pos,
                    "moteur": moteur,
                    "hydraulique": {"pression_bar": pres, "temp_huile_c": th},
                    "carburant": {"niveau_pct": R.randint(8, 100), "conso_l_h": round(MOD[p["modele_id"]][6] * charge / 100 * 0.19, 1),
                                  "adblue_pct": R.randint(5, 100)},
                    "vitesse_kmh": round(R.uniform(0, 14) if R.random() < .85 else R.uniform(20, 40), 1),
                    "codes_defaut": codes,
                }
                recs.append(rec)
                if R.random() < 0.003:
                    recs.append(dict(rec))
                    dups += 1
        if d.month == 3 and d.day in (10, 11, 12):
            for k in range(6):
                recs.append({"msg_id": str(uuid.UUID(int=R.getrandbits(128))), "numero_serie": ghost,
                             "horodatage": dt.datetime(d.year, d.month, d.day, 9 + k).isoformat() + "Z",
                             "position": {"lat": 45.894, "lon": 3.113},
                             "moteur": {"regime_tr_min": 1700, "charge_pct": 50, "temp_liquide_c": 85.0, "heures_moteur": 12.0 + k},
                             "hydraulique": {"pression_bar": 196.0, "temp_huile_c": 55.0},
                             "carburant": {"niveau_pct": 80, "conso_l_h": 15.0, "adblue_pct": 90}, "vitesse_kmh": 5.0, "codes_defaut": []})
        if not recs:
            continue
        R.shuffle(recs)
        path = os.path.join(BASE, fdir, f"{d.year}", f"{d.month:02d}", f"telemetrie_{d.strftime('%Y%m%d')}.json.gz")
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with gzip.open(path, "wt", encoding="utf-8") as fh:
            for r in recs:
                fh.write(json.dumps(r, ensure_ascii=False) + "\n")
        total += len(recs)
    err(f"{fdir}/2025/*", "(aléatoire)", "msg_id", "Messages dupliqués (renvoi réseau du boîtier)", f"{dups} doublons",
        "QUALIFY ROW_NUMBER() OVER (PARTITION BY msg_id ...) = 1", "S11 Snowpipe")
    err(f"{fdir}/2025/*", "(aléatoire)", "moteur.temp_liquide_c", "Valeurs sentinelles de capteur (999 / -40)", f"{sentinels} mesures",
        "Remplacer par NULL hors plage [-30 ; 130]", "Qualité")
    err(f"{fdir}/2025/*", "(aléatoire)", "position", "Position GPS nulle ou (0,0)", f"{badpos} mesures", "Filtrer avant calculs géographiques", "Qualité")
    return total, len(fleet), anomaly_ors


# --------------------------------------------------------------------------
# Avis clients (texte libre -> Cortex AI)
# --------------------------------------------------------------------------
AVIS = {
    "POSITIF": [
        "Très bon accueil à la concession, le vendeur a pris le temps de comparer plusieurs tracteurs avec moi.",
        "Livraison dans les délais et mise en route impeccable sur l'exploitation, rien à redire.",
        "L'atelier est intervenu en pleine moisson en moins de deux heures, ils nous ont sauvé la récolte.",
        "Pièces disponibles tout de suite au comptoir, conseils précis du magasinier.",
        "Démonstration très utile sur nos parcelles, on a pu essayer la machine en conditions réelles.",
        "Technicien compétent et pédagogue, il a expliqué le réglage de la console au chauffeur.",
        "Reprise de notre ancien tracteur estimée correctement, négociation honnête.",
        "Suivi après-vente sérieux, ils nous ont rappelés après le premier entretien.",
    ],
    "NEUTRE": [
        "Prestation correcte, sans plus. Le délai de commande des pièces reste un peu long.",
        "Entretien réalisé comme prévu, la facture correspond au devis.",
        "Accueil cordial, mais il a fallu relancer pour obtenir le devis.",
        "Machine livrée avec une semaine de retard, prévenus à l'avance donc ça va.",
        "Rien de particulier à signaler, intervention standard.",
    ],
    "NEGATIF": [
        "Trois semaines pour recevoir une pompe hydraulique en pleine saison, c'est inacceptable.",
        "Facture d'atelier bien plus élevée que le devis, sans explication.",
        "Le tracteur est revenu de réparation avec la même panne, il a fallu y retourner.",
        "Personne ne répond au téléphone le samedi pendant les foins, on est seuls en cas de panne.",
        "Vendeur pressé, aucune démonstration proposée avant l'achat.",
        "La clim ne fonctionne toujours pas après deux passages à l'atelier.",
    ],
}
AVIS_EN = ["Great service, the technician came quickly during harvest.", "Parts were delayed for two weeks, not happy at all."]


def gen_avis(clients, n=900):
    cl = list(clients.values())
    rows, truth = [], []
    for i in range(1, n + 1):
        s = R.choices(["POSITIF", "NEUTRE", "NEGATIF"], weights=[58, 22, 20])[0]
        txt = R.choice(AVIS[s])
        if R.random() < .35:
            txt += " " + R.choice(AVIS[s])
        note = {"POSITIF": R.choice([4, 5, 5]), "NEUTRE": 3, "NEGATIF": R.choice([1, 1, 2])}[s]
        incoherent = R.random() < .03
        if incoherent:
            note = 5 if s == "NEGATIF" else 1
        c = R.choice(cl)
        d = rand_date(2022, 2025)
        aid = f"AV{i:05d}"
        rows.append([aid, d.isoformat(), c[0], c[15] or "C01", R.choice(["Google", "Enquête satisfaction", "Email", "Salon"]), note, txt])
        truth.append([aid, s, "OUI" if incoherent else "NON"])
    f = "data/avis/avis_clients.csv"
    it = iter(R.sample(range(len(rows)), 20))
    for val in (0, 6, "4/5"):
        r = rows[next(it)]
        r[5] = val
        err(f, r[0], "note", "Note hors échelle 1-5", val, "TRY_TO_NUMBER + règle BETWEEN 1 AND 5", "Qualité")
    for _ in range(3):
        r = rows[next(it)]
        r[6] = ""
        err(f, r[0], "texte", "Avis sans texte", "(vide)", "Exclure de AI_SENTIMENT", "S12 Cortex AI")
    for t in AVIS_EN:
        r = rows[next(it)]
        r[6] = t
        err(f, r[0], "texte", "Avis rédigé en anglais", t[:25] + "...", "AI_TRANSLATE(texte, '', 'fr') avant analyse", "S12 Cortex AI")
    r = rows[next(it)]
    r[6] += " Rappelez-moi au 06 12 34 56 78, demandez Jean-Marc."
    err(f, r[0], "texte", "Donnée personnelle (téléphone) dans le texte libre", "06 12 34 56 78",
        "Masquage par REGEXP_REPLACE dans une masking policy", "S23 Masking")
    for _ in range(2):
        src = rows[next(it)]
        rows.append(list(src))
        err(f, src[0], "(ligne entière)", "Avis en double (double import)", src[0], "Dédoublonnage", "Qualité")
    write_csv(os.path.join(BASE, f), ["avis_id", "date_avis", "client_id", "concession_id", "source", "note", "texte"], rows)
    write_csv(os.path.join(SOL, "avis_sentiment_reel.csv"), ["avis_id", "sentiment_reel", "note_incoherente_avec_texte"], truth)
    return len(rows)


# --------------------------------------------------------------------------
# Météo (repli si le Marketplace n'est pas utilisé)
# --------------------------------------------------------------------------
STATIONS = [("CLERMONT-AULNAT", 0.0), ("VICHY-CHARMEIL", -0.3), ("ISSOIRE", 0.4), ("AURILLAC", -1.6)]


def gen_meteo():
    rows = []
    for st, off in STATIONS:
        for d in daterange(START, END):
            doy = d.timetuple().tm_yday
            base = 11.5 + off + 9.5 * math.sin(2 * math.pi * (doy - 110) / 365)
            tmax = round(base + 5.5 + R.gauss(0, 3), 1)
            tmin = round(base - 5 + R.gauss(0, 2.5), 1)
            rain = 0.0 if R.random() < 0.62 else round(R.expovariate(1 / (6 if st == "AURILLAC" else 4.2)), 1)
            rows.append([d.isoformat(), st, tmin, tmax, rain])
    f = "data/meteo/meteo_journaliere.csv"
    for _ in range(3):
        i = R.randrange(len(rows))
        r = rows.pop(i)
        err(f, f"{r[1]} {r[0]}", "(ligne entière)", "Jour manquant", r[0], "Calendrier complet + LEFT JOIN, interpolation éventuelle", "Qualité")
    for _ in range(2):
        r = R.choice(rows)
        r[2], r[3] = r[3], r[2]
        err(f, f"{r[1]} {r[0]}", "temp_min_c / temp_max_c", "Températures min/max inversées", f"{r[2]} / {r[3]}", "LEAST()/GREATEST()", "Qualité")
    r = R.choice(rows)
    r[4] = -2.0
    err(f, f"{r[1]} {r[0]}", "precipitations_mm", "Précipitations négatives", -2.0, "Mettre à NULL", "Qualité")
    write_csv(os.path.join(BASE, f), ["date", "station", "temp_min_c", "temp_max_c", "precipitations_mm"], rows)


# --------------------------------------------------------------------------
# Bons de commande PDF (non structuré -> AI_EXTRACT / AI_PARSE_DOCUMENT)
# --------------------------------------------------------------------------
def gen_pdfs(sales, clients, k=20):
    from reportlab.lib.pagesizes import A4
    from reportlab.pdfgen import canvas
    from reportlab.lib.units import cm

    cands = [s for s in sales if s["date_vente"].year == 2025 and s["etat"] == "NEUF" and s["statut"] == "LIVREE"]
    picks = R.sample(cands, k)
    truth = []
    out = os.path.join(DATA, "documents", "bons_commande")
    os.makedirs(out, exist_ok=True)
    for j, s in enumerate(picks):
        c = clients[s["client_id"]]
        m = MOD[s["modele_id"]]
        conc = next(x for x in CONCESSIONS if x[0] == s["concession_id"])
        ht = s["prix_vente_ht"]
        tva = round(ht * 0.2, 2)
        ttc = round(ht + tva, 2)
        serie = s["numero_serie"]
        fname = f"BC_{s['vente_id']}.pdf"
        if j == 3:
            ttc_aff = round(ttc + 1000, 2)
            err(f"data/documents/bons_commande/{fname}", s["vente_id"], "Total TTC", "Total TTC faux (HT + TVA ≠ TTC)",
                f"{ttc_aff} au lieu de {ttc}", "Contrôle arithmétique après AI_EXTRACT", "S12 Cortex AI")
        else:
            ttc_aff = ttc
        if j == 7:
            serie = ""
            err(f"data/documents/bons_commande/{fname}", s["vente_id"], "N° de série", "Numéro de série non renseigné sur le bon",
                "(vide)", "AI_EXTRACT renvoie null -> rapprochement avec ventes_machines", "S12 Cortex AI")
        pdf = canvas.Canvas(os.path.join(out, fname), pagesize=A4)
        W, H = A4
        pdf.setFillColorRGB(0.13, 0.33, 0.18)
        pdf.rect(0, H - 3 * cm, W, 3 * cm, fill=1, stroke=0)
        pdf.setFillColorRGB(1, 1, 1)
        pdf.setFont("Helvetica-Bold", 18)
        pdf.drawString(2 * cm, H - 1.6 * cm, "AgriDôme Équipement")
        pdf.setFont("Helvetica", 10)
        pdf.drawString(2 * cm, H - 2.3 * cm, f"{conc[1]} - {conc[3]} {conc[2]}  |  Société fictive - document de formation")
        pdf.setFillColorRGB(0, 0, 0)
        pdf.setFont("Helvetica-Bold", 15)
        pdf.drawString(2 * cm, H - 4.2 * cm, f"BON DE COMMANDE N° BC-{s['vente_id']}")
        pdf.setFont("Helvetica", 10)
        pdf.drawString(2 * cm, H - 4.9 * cm, f"Date : {s['date_vente'].strftime('%d/%m/%Y')}")
        y = H - 6.2 * cm
        pdf.setFont("Helvetica-Bold", 11)
        pdf.drawString(2 * cm, y, "Client")
        pdf.setFont("Helvetica", 10)
        for line in [c[1].strip(), f"SIRET : {c[3]}", f"{c[8]}", f"{c[9]} {c[10]}", f"Contact : {c[5]} {c[4]}"]:
            y -= 0.5 * cm
            pdf.drawString(2 * cm, y, line)
        y -= 1.0 * cm
        pdf.setFont("Helvetica-Bold", 11)
        pdf.drawString(2 * cm, y, "Matériel commandé")
        pdf.setFont("Helvetica", 10)
        for line in [f"Marque : {m[1]}", f"Modèle : {m[2]}", f"Catégorie : {m[5]}", f"État : {s['etat']}",
                     f"Année : {s['annee_fabrication']}", f"N° de série : {serie}"]:
            y -= 0.5 * cm
            pdf.drawString(2 * cm, y, line)
        y -= 1.0 * cm
        pdf.setFont("Helvetica-Bold", 11)
        pdf.drawString(2 * cm, y, "Conditions financières")
        pdf.setFont("Helvetica", 10)
        rep = s["montant_reprise_ht"]
        lines = [f"Prix catalogue HT : {s['prix_catalogue_ht']:,.2f} €".replace(",", " "),
                 f"Remise : {s['remise_pct']} %",
                 f"Prix net HT : {ht:,.2f} €".replace(",", " "),
                 f"TVA 20 % : {tva:,.2f} €".replace(",", " "),
                 f"Total TTC : {ttc_aff:,.2f} €".replace(",", " "),
                 f"Reprise : {s['modele_reprise']} pour {rep:,.2f} € HT".replace(",", " ") if rep else "Reprise : aucune",
                 f"Mode de financement : {s['financement']}",
                 f"Vendeur : {s['vendeur_id']}"]
        for line in lines:
            y -= 0.5 * cm
            pdf.drawString(2 * cm, y, line)
        y -= 1.5 * cm
        pdf.drawString(2 * cm, y, "Signature client :")
        pdf.drawString(11 * cm, y, "Signature concession :")
        pdf.setFont("Helvetica-Oblique", 8)
        pdf.drawString(2 * cm, 1.5 * cm, "Document entièrement fictif généré pour un projet de formation Snowflake. Marques citées à titre illustratif.")
        pdf.save()
        truth.append([fname, s["vente_id"], s["date_vente"].isoformat(), s["client_id"], c[3], m[1], m[2], serie, ht, tva, ttc,
                      rep or "", s["financement"]])
    write_csv(os.path.join(SOL, "bons_commande_attendus.csv"),
              ["fichier", "vente_id", "date", "client_id", "siret", "marque", "modele", "numero_serie", "prix_net_ht", "tva", "total_ttc_correct",
               "reprise_ht", "financement"], truth)


# --------------------------------------------------------------------------
# ERRORS.md
# --------------------------------------------------------------------------
def write_errors_md(stats):
    write_csv(os.path.join(SOL, "errors.csv"), ["id", "fichier", "cle", "colonne", "probleme", "valeur", "traitement", "section"],
              [[e[k] for k in ("id", "fichier", "cle", "colonne", "probleme", "valeur", "traitement", "section")] for e in ERRORS])
    groups = {}
    for e in ERRORS:
        key = e["fichier"].split("/")[1] if "/" in e["fichier"] else e["fichier"]
        groups.setdefault(key, []).append(e)
    titles = {"catalogue": "Catalogues (JSON machines, Parquet pièces)", "referentiels": "Référentiels (employés)",
              "clients": "Clients", "ventes_machines": "Ventes de machines", "ventes_pieces": "Ventes de pièces",
              "ateliers": "Ordres de réparation (atelier)", "telemetrie": "Télémétrie (JSON gzip)", "avis": "Avis clients",
              "meteo": "Météo", "documents": "Bons de commande (PDF)"}
    L = []
    L.append("# ERRORS.md - Catalogue des erreurs volontaires\n")
    L.append("Ce fichier liste **toutes** les anomalies injectées volontairement dans les jeux de données AgriDôme. "
             "Il sert de « corrigé » : essaie d'abord de les trouver toi-même avec Snowflake (COPY avec `VALIDATION_MODE`, "
             "`VALIDATE()`, requêtes de contrôle, Data Metric Functions), puis compare.\n")
    L.append(f"**{len(ERRORS)} anomalies** au total. Version machine : `_solutions/errors.csv`.\n")
    L.append("La colonne « Section » renvoie à la section de ta formation où l'on apprend l'outil qui permet de traiter l'anomalie.\n")
    L.append("## Synthèse\n")
    L.append("| Domaine | Nb |\n|---|---|")
    for k, v in groups.items():
        L.append(f"| {titles.get(k, k)} | {len(v)} |")
    L.append("")
    for k, v in groups.items():
        L.append(f"## {titles.get(k, k)}\n")
        L.append("| ID | Fichier | Clé | Colonne | Problème | Valeur | Traitement attendu | Section |")
        L.append("|---|---|---|---|---|---|---|---|")
        for e in v:
            vals = [e["id"], f"`{e['fichier'].replace('data/', '')}`", e["cle"], f"`{e['colonne']}`", e["probleme"],
                    e["valeur"].replace("|", "/"), e["traitement"].replace("|", "/"), e["section"]]
            L.append("| " + " | ".join(x.replace("\n", " ") for x in vals) + " |")
        L.append("")
    L.append("## Ce qui n'est PAS une erreur\n")
    L.append("Ces cas sont normaux et doivent être conservés :\n")
    L.append("- `ventes_pieces.client_id` vide : vente comptoir à un client de passage (environ 22 % des lignes).")
    L.append("- `ventes_pieces.quantite` négative avec `type_ligne = 'RETOUR'` : retour de pièce.")
    L.append("- `clients.sau_ha` vide pour les CUMA et ETA : elles n'exploitent pas de surface en propre.")
    L.append("- `parc_machines.origine = 'EXTERNE'` : machine achetée ailleurs mais entretenue par AgriDôme.")
    L.append("- `ventes_machines.heures_compteur` vide : outils non motorisés (charrue, presse...).")
    L.append("- Ventes `OCCASION` de marques non distribuées (John Deere, Fendt...) : normal, seul le NEUF est soumis au contrat.")
    L.append("- Dérives de température / pression dans la télémétrie : ce sont les **signaux de panne** à détecter "
             "avec l'ML (vérité dans `_solutions/anomalies_telemetrie.csv`), pas des erreurs de saisie.")
    L.append("- Environ 3 % d'avis dont la note contredit le texte : c'est l'intérêt de comparer `note` et `AI_SENTIMENT` "
             "(vérité dans `_solutions/avis_sentiment_reel.csv`).")
    L.append("")
    with open(os.path.join(BASE, "ERRORS.md"), "w", encoding="utf-8") as fh:
        fh.write("\n".join(L))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--scale", type=float, default=1.0)
    a = ap.parse_args()
    for d in (DATA, SOL):
        if os.path.exists(d):
            shutil.rmtree(d)
        os.makedirs(d)

    gen_concessions_employes_out = gen_concessions_employes()
    emps = gen_concessions_employes_out
    cat_m = gen_catalogue_machines()
    by_brand = {}
    for m in MODELES:
        by_brand.setdefault(m[1], []).append(m[0])
    pieces = gen_catalogue_pieces(by_brand)
    clients = gen_clients()
    sales = gen_ventes_machines(clients, emps, a.scale)
    write_ventes_machines(sales)
    parc = gen_parc(sales, clients)
    nb_lp = gen_ventes_pieces(pieces, clients, a.scale)
    ors, truth = gen_ordres(parc, emps, a.scale)
    nb_tel, nb_fleet, anomaly_ors = gen_telemetrie(parc, clients, emps, a.scale)
    nb_or = finalize_ordres(ors, truth, anomaly_ors)
    nb_av = gen_avis(clients)
    gen_meteo()
    gen_pdfs(sales, clients)
    stats = dict(clients=len(clients), employes=len(emps), modeles=len(cat_m), pieces=len(pieces), ventes_machines=len(sales),
                 parc=len(parc), lignes_pieces=nb_lp, ordres=nb_or, telemetrie=nb_tel, machines_connectees=nb_fleet,
                 avis=nb_av, erreurs=len(ERRORS))
    write_errors_md(stats)
    with open(os.path.join(SOL, "volumes.json"), "w") as fh:
        json.dump(stats, fh, indent=2)
    print(json.dumps(stats, indent=2))


if __name__ == "__main__":
    main()

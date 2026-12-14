"""Liste des radars fixes de vitesse, pour les « zones de danger » de l'app (src/lib/radars.js, Radars.swift).

Source : « Liste des radars fixes en France », Ministère de l'Intérieur (data.gouv.fr, Licence Ouverte,
mise à jour annuelle). Seuls les radars de vitesse sont gardés : les radars de feux rouges (ETFR) et de passages
à niveau (ETPN) ne contrôlent pas la vitesse et feraient sonner l'app à presque chaque carrefour en ville.

Route de chaque radar : la route OpenStreetMap la plus proche (service Overpass), réduite à ses numéros et à son nom
en « clés » (majuscules sans accents ni espaces : « D 607 » → « D607 ») ; l'app n'affiche la zone que si la voiture
roule sur une route de mêmes clés (src/lib/radars.js).

Résultat : [[latitude, longitude, vitesse maximale autorisée en km/h, clés de la route séparées par « | »], …],
écrit dans data/radars.json (app web)
et ios/TableauDeBordCore/…/Ressources/radars.json (app iPhone). L'app n'affiche jamais la position ni le type d'un radar :
seulement « Zone de danger » sur une longue portion de route (règle légale des avertisseurs).

Usage (une fois par an environ, quand l'État publie une nouvelle liste) :  python3 outils/radars.py
"""
import csv
import io
import json
import math
import os
import re
import subprocess
import tempfile
import time
import unicodedata

JEU = '6712583387af110196942793'  # « Liste des radars fixes en France »
TYPES_EXCLUS = {'ETFR', 'ETPN'}  # feux rouges, passages à niveau
RACINE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SORTIES = [os.path.join(RACINE, 'data', 'radars.json'), os.path.join(RACINE, 'ios', 'TableauDeBordCore', 'Sources', 'TableauDeBordCore', 'Ressources', 'radars.json')]


# overpass-api.de refuse ce Mac (« banni ») : miroir mail.ru d'abord
OVERPASS = ['https://maps.mail.ru/osm/tools/overpass/api/interpreter', 'https://overpass.kumi.systems/api/interpreter',
            'https://overpass-api.de/api/interpreter']
# routes déjà trouvées : une coupure ne fait pas tout recommencer (fichier temporaire, effacé à la fin)
REPRISE = os.path.join(tempfile.gettempdir(), 'radars-routes-reprise.json')
ROUTES = 'motorway|trunk|primary|secondary|tertiary|unclassified|residential|living_street|road|motorway_link|trunk_link|primary_link|secondary_link|tertiary_link'
RAYON_M = 60  # certaines positions n'ont que 3 décimales (± 50 m)
PAQUET = 20  # radars par requête Overpass


def cle_route(texte):
    """« D 607 » → « D607 », « Avenue de Fontainebleau » → « AVENUEDEFONTAINEBLEAU » (comme cleRoute de l'app)."""
    sans_accents = ''.join(c for c in unicodedata.normalize('NFD', texte) if not unicodedata.combining(c))
    return re.sub(r'[^A-Z0-9]', '', sans_accents.upper())


def cles_route(tags):
    """Clés d'une route OSM : numéros (ref, ancien numéro) et nom."""
    morceaux = []
    for champ in ('ref', 'old_ref', 'name'):
        morceaux += (tags.get(champ) or '').split(';')
    return sorted({c for c in map(cle_route, morceaux) if c})


def distance_segment_m(p, a, b):
    """Distance approchée (m) du point p au segment ab, en projection locale (suffisant à moins de 100 m)."""
    k = math.cos(math.radians(p[0]))
    ax, ay = (a[1] - p[1]) * k * 111320, (a[0] - p[0]) * 111320
    bx, by = (b[1] - p[1]) * k * 111320, (b[0] - p[0]) * 111320
    dx, dy = bx - ax, by - ay
    t = 0 if dx == dy == 0 else max(0, min(1, -(ax * dx + ay * dy) / (dx * dx + dy * dy)))
    return math.hypot(ax + t * dx, ay + t * dy)


def overpass(requete):
    """Réponse d'Overpass ; les serveurs publics renvoient souvent « 504 » : on réessaie en patientant."""
    for essai in range(40):
        for url in OVERPASS:
            r = subprocess.run(['curl', '-s', '--max-time', '180', '-X', 'POST', '--data-urlencode', f'data={requete}', url],
                               capture_output=True)
            try:
                return json.loads(r.stdout)['elements']
            except (ValueError, KeyError):
                continue
        time.sleep(3)
    raise RuntimeError('aucun serveur Overpass ne répond')


def ajouter_routes(radars):
    """Ajoute à chaque radar les clés de la route OSM la plus proche (vide si aucune à moins de RAYON_M)."""
    deja = json.load(open(REPRISE)) if os.path.exists(REPRISE) else {}
    for i in range(0, len(radars), PAQUET):
        paquet = radars[i:i + PAQUET]
        if all(f'{r[0]},{r[1]}' in deja for r in paquet):
            for r in paquet:
                r.append(deja[f'{r[0]},{r[1]}'])
            continue
        autour = ''.join(f'way(around:{RAYON_M},{r[0]},{r[1]})[highway];' for r in paquet)
        voies = [v for v in overpass(f'[out:json][timeout:170];({autour});out tags geom;')
                 if re.fullmatch(ROUTES, v.get('tags', {}).get('highway', ''))]
        for r in paquet:
            meilleure, cles = RAYON_M, []
            for v in voies:
                g = [(n['lat'], n['lon']) for n in v.get('geometry', [])]
                d = min((distance_segment_m((r[0], r[1]), a, b) for a, b in zip(g, g[1:])), default=math.inf)
                if d < meilleure and cles_route(v.get('tags', {})):
                    meilleure, cles = d, cles_route(v['tags'])
            r.append('|'.join(cles) or None)
            deja[f'{r[0]},{r[1]}'] = r[-1]
        with open(REPRISE, 'w') as f:
            json.dump(deja, f)
        print(f'  routes : {min(i + PAQUET, len(radars))}/{len(radars)}', flush=True)
        time.sleep(1)  # serveurs publics gratuits : on reste raisonnable


def telecharger(url):
    # curl plutôt qu'urllib : le Python installé sur le Mac n'a pas toujours les certificats web
    return subprocess.run(['curl', '-sfL', '--max-time', '120', url], check=True, capture_output=True).stdout


def dernier_csv():
    """Adresse du fichier CSV le plus récent du jeu de données."""
    jeu = json.loads(telecharger(f'https://www.data.gouv.fr/api/1/datasets/{JEU}/'))
    csvs = [r for r in jeu['resources'] if r['format'].lower() == 'csv']
    return max(csvs, key=lambda r: r['last_modified'])['url']


def main():
    url = dernier_csv()
    texte = telecharger(url).decode('latin-1')  # fichier publié en ISO-8859-1
    lignes = list(csv.reader(io.StringIO(texte), delimiter=';'))[1:]
    radars = []
    for numero, type_radar, _mise_en_service, vma, lat, lon in (l[:6] for l in lignes if len(l) >= 6):
        if type_radar.strip() in TYPES_EXCLUS or not lat.strip() or not lon.strip():
            continue
        radars.append([round(float(lat), 5), round(float(lon), 5), int(vma) if vma.strip().isdigit() else None])
    radars.sort()
    ajouter_routes(radars)
    sans_route = sum(1 for r in radars if r[3] is None)
    os.remove(REPRISE)
    for sortie in SORTIES:
        with open(sortie, 'w') as f:
            json.dump(radars, f, separators=(',', ':'))
    print(f'{len(radars)} radars de vitesse ({url.rsplit("/", 1)[-1]}), {sans_route} sans route reconnue')


if __name__ == '__main__':
    main()

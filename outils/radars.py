"""Liste des radars fixes de vitesse, pour les « zones de danger » de l'app (src/lib/radars.js, Radars.swift).

Source : « Liste des radars fixes en France », Ministère de l'Intérieur (data.gouv.fr, Licence Ouverte,
mise à jour annuelle). Seuls les radars de vitesse sont gardés : les radars de feux rouges (ETFR) et de passages
à niveau (ETPN) ne contrôlent pas la vitesse et feraient sonner l'app à presque chaque carrefour en ville.

Résultat : [[latitude, longitude, vitesse maximale autorisée en km/h], …], écrit dans data/radars.json (app web)
et ios/TableauDeBordCore/…/Ressources/radars.json (app iPhone). L'app n'affiche jamais la position ni le type d'un radar :
seulement « Zone de danger » sur une longue portion de route (règle légale des avertisseurs).

Usage (une fois par an environ, quand l'État publie une nouvelle liste) :  python3 outils/radars.py
"""
import csv
import io
import json
import os
import subprocess

JEU = '6712583387af110196942793'  # « Liste des radars fixes en France »
TYPES_EXCLUS = {'ETFR', 'ETPN'}  # feux rouges, passages à niveau
RACINE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SORTIES = [os.path.join(RACINE, 'data', 'radars.json'), os.path.join(RACINE, 'ios', 'TableauDeBordCore', 'Sources', 'TableauDeBordCore', 'Ressources', 'radars.json')]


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
    for sortie in SORTIES:
        with open(sortie, 'w') as f:
            json.dump(radars, f, separators=(',', ':'))
    print(f'{len(radars)} radars de vitesse ({url.rsplit("/", 1)[-1]})')


if __name__ == '__main__':
    main()

"""Builds assets/places.tsv from GeoNames (CC BY 4.0) for offline place names.

Usage: python3 tool/make_places.py cities5000.txt countryInfo.txt assets/places.tsv
Get both from https://download.geonames.org/export/dump/ (unzip cities5000.zip).
Districts are left out. Output: "=CC<TAB>Country" lines, then "Name<TAB>CC<TAB>lat<TAB>lon" (2 decimals, ~1 km).
"""
import sys

cities, countries, out = sys.argv[1:4]
names = {}
with open(countries, encoding='utf-8') as f:
    for line in f:
        if line.startswith('#'):
            continue
        cols = line.rstrip('\n').split('\t')
        if len(cols) > 4:
            names[cols[0]] = cols[4]
rows = []
with open(cities, encoding='utf-8') as f:
    for line in f:
        c = line.rstrip('\n').split('\t')
        if c[7] == 'PPLX':  # a district: name the city it belongs to instead
            continue
        rows.append(f'{c[1]}\t{c[8]}\t{float(c[4]):.2f}\t{float(c[5]):.2f}')
used = sorted({r.split('\t')[1] for r in rows})
with open(out, 'w', encoding='utf-8') as f:
    for cc in used:
        f.write(f'={cc}\t{names.get(cc, cc)}\n')
    f.write('\n'.join(rows) + '\n')

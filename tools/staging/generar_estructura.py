#!/usr/bin/env python3
"""Arma tools/staging/estructura.json: la estructura de la base (sin datos) lista para cargar en STAGING.

Une la foto de la estructura (tools/tests/estructura/estructura.csv) con todos los cambios
posteriores de sql/ (menos la etapa 0), igual que hacen las pruebas de tools/tests.
Cada elemento del JSON es una orden SQL; staging las ejecuta una por una y anota las que fallan.
NO lleva datos de clientes ni ventas.
"""
import csv, json, glob, os, sys
AQUI = os.path.dirname(os.path.abspath(__file__))
RAIZ = os.path.abspath(os.path.join(AQUI, '..', '..'))
csv.field_size_limit(10**9)
filas = list(csv.DictReader(open(os.path.join(RAIZ, 'tools/tests/estructura/estructura.csv'), encoding='utf-8-sig')))
ordenes = []
for f in sorted(filas, key=lambda r: (int(r['orden']), r['nombre'])):
    if f['tipo'] == 'filas_aprox': continue
    if f['tipo'] == 'schema' and f['nombre'] in ('auth', 'extensions', 'storage', 'public'): continue
    ddl = f['ddl'].strip()
    ordenes.append({'n': f['tipo'] + ' ' + f['nombre'], 'sql': ddl if ddl.endswith(';') else ddl + ';'})
for m in sorted(glob.glob(os.path.join(RAIZ, 'sql', '*.sql'))):
    if 'etapa0' in m: continue
    ordenes.append({'n': 'archivo ' + os.path.basename(m), 'sql': open(m, encoding='utf-8').read()})
dst = os.path.join(AQUI, 'estructura.json')
json.dump(ordenes, open(dst, 'w', encoding='utf-8'), ensure_ascii=False)
print(len(ordenes), 'órdenes ->', dst, os.path.getsize(dst), 'bytes')

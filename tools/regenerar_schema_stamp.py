#!/usr/bin/env python3
# Regenera engine/peanuts/peanuts/profile/schema_stamp.h, el header que
# profile_rt.c incluye con #include "schema_stamp.h" (DM_PROFILE_SCHEMA_VERSION
# y DM_PROFILE_LAYOUT_SIZE).
#
# En el original esto lo genera, una vez por build genérico (no por título):
#   python3 engine/peanuts/profile/gen_runtime_profile.py schema-stamp <GEN>/schema_stamp.h
# (upstream/peanuts-native/app/host/CMakeLists.txt, nxhost_add_generic; también
# scripts/check-runtime-profile.sh). Esa copia no puede ejecutarse tal cual
# desde engine/: gen_runtime_profile.py importa games/game.py al arrancar
# (sys.path -> HERE.parent.parent.parent / 'games') y en engine/ no hay
# games/, así que muere con ModuleNotFoundError: No module named 'game'
# incluso para `schema`, que no necesita ningún perfil.
#
# Por eso esta herramienta replica la salida exacta sin importar game.py:
# lee las tablas SCALAR / PRESENCE / ARRAY_NAMES / LAYOUT de la copia de
# gen_runtime_profile.py que vive en engine/ (parseo con ast, sin ejecutar
# ese archivo) y aplica las mismas dos fórmulas del original:
#   schema_version() = crc32(','.join(sorted(KNOWN)) + '|' +
#                            '|'.join(f'{n}:{t}' for n, t in LAYOUT))
#   layout_size()    = tamaño total de dm_game_profile_t con alineación C
#                      natural (el original lo mide construyendo un
#                      profile.bin con su Packer; aquí se calcula desde
#                      LAYOUT con las mismas reglas de alineación del
#                      Packer: cada campo se alinea a su tamaño, una fila
#                      se redondea a su mayor alineación y el struct final
#                      también). Es independiente del título: todos los
#                      campos son de capacidad fija.
# El texto emitido es byte a byte el de schema_stamp_h() del original.
# Verificado contra el generador de upstream (diff sin diferencias) y con
# el _Static_assert(sizeof(dm_game_profile_t) == DM_PROFILE_LAYOUT_SIZE)
# de profile_rt.c al compilar en sintaxis. Ver engine/peanuts/SCHEMA_STAMP.md.
#
# Uso:
#   python3 tools/regenerar_schema_stamp.py            # (re)genera el header
#   python3 tools/regenerar_schema_stamp.py --check    # no escribe; sale 1 si
#                                                      # falta o está caducado
#   python3 tools/regenerar_schema_stamp.py --fuente <gen_runtime_profile.py> \
#                                           --salida <schema_stamp.h>
import argparse
import ast
import re
import sys
import zlib
from pathlib import Path

RAIZ = Path(__file__).resolve().parent.parent
FUENTE_DEFECTO = RAIZ / 'engine' / 'peanuts' / 'peanuts' / 'profile' / 'gen_runtime_profile.py'
SALIDA_DEFECTO = RAIZ / 'engine' / 'peanuts' / 'peanuts' / 'profile' / 'schema_stamp.h'


def evaluar(nodo):
    """Evalúa solo literales (str/int/tuplas/listas/dicts/sets y f-strings de
    constantes, como el f"char[{8}][32]" de LAYOUT). Nada más: si el original
    cambia de forma, esto falla en voz alta en vez de adivinar."""
    if isinstance(nodo, ast.Constant):
        return nodo.value
    if isinstance(nodo, ast.JoinedStr):
        return ''.join(str(evaluar(v)) for v in nodo.values)
    if isinstance(nodo, ast.FormattedValue):
        return evaluar(nodo.value)
    if isinstance(nodo, (ast.List, ast.Tuple)):
        valores = [evaluar(e) for e in nodo.elts]
        return valores if isinstance(nodo, ast.List) else tuple(valores)
    if isinstance(nodo, ast.Set):
        return {evaluar(e) for e in nodo.elts}
    if isinstance(nodo, ast.Dict):
        return {evaluar(k): evaluar(v) for k, v in zip(nodo.keys, nodo.values)}
    raise SystemExit(f'regenerar_schema_stamp: literal no soportado en la fuente: {ast.dump(nodo)[:200]}')


def leer_tablas(fuente):
    arbol = ast.parse(fuente.read_text(encoding='utf-8'), filename=str(fuente))
    tablas = {}
    for nodo in arbol.body:
        if isinstance(nodo, ast.Assign) and len(nodo.targets) == 1 \
                and isinstance(nodo.targets[0], ast.Name) \
                and nodo.targets[0].id in tablas:
            raise SystemExit(f'regenerar_schema_stamp: tabla repetida '
                             f'{nodo.targets[0].id} en {fuente}')
        if isinstance(nodo, ast.Assign) and len(nodo.targets) == 1 and isinstance(nodo.targets[0], ast.Name):
            nombre = nodo.targets[0].id
            if nombre in ('SCALAR', 'PRESENCE', 'ARRAY_NAMES', 'LAYOUT'):
                tablas[nombre] = evaluar(nodo.value)
    faltan = {'SCALAR', 'PRESENCE', 'ARRAY_NAMES', 'LAYOUT'} - set(tablas)
    if faltan:
        raise SystemExit(f'regenerar_schema_stamp: faltan tablas en {fuente}: {sorted(faltan)}')
    return tablas


def schema_version(tablas):
    conocidos = set(tablas['SCALAR']) | set(tablas['PRESENCE']) | set(tablas['ARRAY_NAMES'])
    texto = ','.join(sorted(conocidos)) + '|' + '|'.join(f'{n}:{t}' for n, t in tablas['LAYOUT'])
    return zlib.crc32(texto.encode()) & 0xffffffff


def alinear(offset, alineacion):
    return offset + ((-offset) % alineacion)


def tamano_alineacion(tipo):
    """(tamaño, alineación) de un tipo de LAYOUT, con las reglas del Packer
    del original / alineación C natural. Tipos vistos en LAYOUT:
    u32, u64, char[N], char[A][B], u64[N], row[N]:comp+comp+... donde cada
    comp es char[N], u32, u64, u64[N] o u64xK. Otro tipo = error, no un 0."""
    tipo = tipo.strip()
    m = re.fullmatch(r'row\[(\d+)\]:(.+)', tipo)
    if m:
        fila_tam, fila_ali = tamano_alineacion_struct(m[2].split('+'))
        return alinear(fila_tam, fila_ali) * int(m[1]), fila_ali
    m = re.fullmatch(r'(u32|u64|char)((?:\[\d+\])*)', tipo)
    if m:
        base_tam, base_ali = {'u32': (4, 4), 'u64': (8, 8), 'char': (1, 1)}[m[1]]
        if m[1] == 'char' and not m[2]:
            raise SystemExit(f'regenerar_schema_stamp: char sin longitud en LAYOUT: {tipo!r}')
        cantidad = 1
        for dim in re.findall(r'\[(\d+)\]', m[2]):
            cantidad *= int(dim)
        return base_tam * cantidad, base_ali
    m = re.fullmatch(r'u64x(\d+)', tipo)
    if m:
        return 8 * int(m[1]), 8
    raise SystemExit(f'regenerar_schema_stamp: tipo de LAYOUT no soportado: {tipo!r} '
                     '(amplía tamano_alineacion() siguiendo el Packer del original)')


def tamano_alineacion_struct(tipos):
    offset, alineacion = 0, 1
    for tipo in tipos:
        tam, ali = tamano_alineacion(tipo)
        offset = alinear(offset, ali) + tam
        alineacion = max(alineacion, ali)
    return alinear(offset, alineacion), alineacion


def layout_size(tablas):
    return tamano_alineacion_struct([t for _, t in tablas['LAYOUT']])[0]


def texto_header(tablas):
    # Byte a byte el schema_stamp_h() del original, cabecera incluida.
    return (f'// generated by engine/peanuts/profile/gen_runtime_profile.py schema-stamp. One per generic host build, not per title. Do not edit.\n'
            f'#pragma once\n#define DM_PROFILE_SCHEMA_VERSION {schema_version(tablas)}u\n'
            f'#define DM_PROFILE_LAYOUT_SIZE {layout_size(tablas)}\n')


def main():
    ap = argparse.ArgumentParser(description='Regenera schema_stamp.h (ver engine/peanuts/SCHEMA_STAMP.md)')
    ap.add_argument('--fuente', type=Path, default=FUENTE_DEFECTO,
                    help='gen_runtime_profile.py del que leer SCALAR/PRESENCE/ARRAY_NAMES/LAYOUT')
    ap.add_argument('--salida', type=Path, default=SALIDA_DEFECTO, help='schema_stamp.h a escribir')
    ap.add_argument('--check', action='store_true', help='no escribe; sale 1 si la salida falta o difiere')
    args = ap.parse_args()

    if not args.fuente.is_file():
        raise SystemExit(f'regenerar_schema_stamp: no existe la fuente {args.fuente}')
    tablas = leer_tablas(args.fuente)
    texto = texto_header(tablas)

    if args.check:
        actual = args.salida.read_text(encoding='utf-8') if args.salida.is_file() else None
        if actual != texto:
            print(f'schema_stamp.h caducado o ausente: {args.salida}\n'
                  f'  esperado: DM_PROFILE_SCHEMA_VERSION {schema_version(tablas)}u, '
                  f'DM_PROFILE_LAYOUT_SIZE {layout_size(tablas)}\n'
                  f'  regenera con: python3 tools/regenerar_schema_stamp.py', file=sys.stderr)
            return 1
        print(f'schema_stamp.h al día: DM_PROFILE_SCHEMA_VERSION {schema_version(tablas)}u, '
              f'DM_PROFILE_LAYOUT_SIZE {layout_size(tablas)} ({args.salida})')
        return 0

    args.salida.parent.mkdir(parents=True, exist_ok=True)
    if args.salida.is_file() and args.salida.read_text(encoding='utf-8') == texto:
        print(f'schema_stamp.h sin cambios: DM_PROFILE_SCHEMA_VERSION {schema_version(tablas)}u, '
              f'DM_PROFILE_LAYOUT_SIZE {layout_size(tablas)} ({args.salida})')
    else:
        parcial = args.salida.with_name(args.salida.name + '.parcial')
        parcial.write_text(texto, encoding='utf-8', newline='\n')
        parcial.replace(args.salida)
        print(f'schema_stamp.h generado: DM_PROFILE_SCHEMA_VERSION {schema_version(tablas)}u, '
              f'DM_PROFILE_LAYOUT_SIZE {layout_size(tablas)} ({args.salida})')
    return 0


if __name__ == '__main__':
    sys.exit(main())

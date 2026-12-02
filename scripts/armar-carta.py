#!/usr/bin/env python3
"""Pega las comidas (supabase/carta/comidas.sql) y los tragos y cervezas (supabase/carta/bebidas.sql)
al final de 3-carta.sql, y arma las actualizaciones 11 y 12."""
from pathlib import Path
R = Path(__file__).resolve().parent.parent
com = (R / 'supabase/carta/comidas.sql').read_text()
beb = (R / 'supabase/carta/bebidas.sql').read_text()
M_COM = '-- >>> COMIDAS (se arma con scripts/armar-carta.py desde supabase/carta/comidas.sql)'
M_BEB = '-- >>> TRAGOS Y CERVEZAS (se arma con scripts/armar-carta.py desde supabase/carta/bebidas.sql)'
c = R / 'puesta-en-marcha/3-carta.sql'
base = c.read_text().split(M_COM)[0].split(M_BEB)[0].rstrip()
c.write_text(base + '\n\n' + M_COM + '\n' + com + '\n' + M_BEB + '\n' + beb)
act = R / 'puesta-en-marcha/actualizaciones'
mig = (R / 'supabase/migrations/20261201000016_carta_bebidas.sql').read_text()
(act / '11-tragos-y-cervezas.sql').write_text(
    mig.replace('-- Última Vuelta · Fotos, graduación e IBU en la carta', '-- Última Vuelta · Tragos y cervezas artesanales, con fotos, graduación e IBU', 1)
    + '\n' + beb)
(act / '12-carta-de-comidas.sql').write_text(
    '-- =====================================================================\n'
    '-- Última Vuelta · La carta de comidas final (los nombres de carrera)\n'
    '--   Si la base ya está andando, este archivo se pega solo en el SQL Editor.\n'
    '--   Se puede pegar más de una vez. Va después de la 11.\n'
    '-- =====================================================================\n\n' + com)
print('listo')

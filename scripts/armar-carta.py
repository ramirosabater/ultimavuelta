#!/usr/bin/env python3
"""Pega los tragos y cervezas (supabase/carta/bebidas.sql) al final de 3-carta.sql y arma la actualización 11."""
from pathlib import Path
R = Path(__file__).resolve().parent.parent
beb = (R / 'supabase/carta/bebidas.sql').read_text()
MARCA = '-- >>> TRAGOS Y CERVEZAS (se arma con scripts/armar-carta.py desde supabase/carta/bebidas.sql)'
c = R / 'puesta-en-marcha/3-carta.sql'
t = c.read_text().split(MARCA)[0].rstrip() + '\n\n' + MARCA + '\n' + beb
c.write_text(t)
mig = (R / 'supabase/migrations/20261201000016_carta_bebidas.sql').read_text()
(R / 'puesta-en-marcha/actualizaciones/11-tragos-y-cervezas.sql').write_text(
    mig.replace('-- Última Vuelta · Fotos, graduación e IBU en la carta', '-- Última Vuelta · Tragos y cervezas artesanales, con fotos, graduación e IBU', 1)
    + '\n' + beb)
print('listo')

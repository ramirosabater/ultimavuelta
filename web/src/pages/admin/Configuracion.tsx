import { useState } from 'react'
import { tabla, useConsulta } from '../../lib/datos'
import { supabase } from '../../lib/supabase'
import { DIAS_LARGO } from '../../lib/formato'
import { SubNavAdmin } from './nav'
import { Cabeza, useAccion } from '../../components/ui'

interface Param { clave: string; valor: string; descripcion: string | null }
const GRUPOS: [string, string[]][] = [
  ['El local', ['nombre_local', 'bajada_local']],
  ['Jornada', ['corte_jornada', 'zona_horaria', 'dias_cerrado']],
  ['Compras y costos', ['cobertura_dias', 'colchon_pct', 'costo_objetivo']],
  ['Alertas de comandas', ['alerta_cocina', 'alerta_barra']],
  ['Reservas', ['reservas_activas', 'reservas_horarios', 'reservas_cupo', 'reservas_max', 'reservas_dias', 'reservas_min_minutos', 'reservas_telefono']],
]
const ETIQUETA: Record<string, string> = {
  nombre_local: 'Nombre', bajada_local: 'Segunda línea', corte_jornada: 'Hora de corte', zona_horaria: 'Zona horaria', dias_cerrado: 'Días cerrado',
  cobertura_dias: 'Comprar para (días)', colchon_pct: 'Colchón (%)', costo_objetivo: 'Costo objetivo (%)', alerta_cocina: 'Cocina (min amarillo, rojo)', alerta_barra: 'Bebidas (min amarillo, rojo)',
  reservas_activas: 'Página de reservas', reservas_horarios: 'Horarios', reservas_cupo: 'Lugares por horario (personas)', reservas_max: 'Máximo de personas por reserva',
  reservas_dias: 'Días de anticipación', reservas_min_minutos: 'Hasta cuántos minutos antes (ej.: 30)', reservas_telefono: 'WhatsApp del local',
}

export default function Configuracion() {
  const d = useConsulta(() => tabla<Param[]>(supabase.from('parametros').select('*')))
  const [cambios, setCambios] = useState<Record<string, string>>({})
  const { correr, ocupado } = useAccion()
  if (d.error) return <div className="aviso bad">{d.error}</div>
  if (!d.datos) return <><SubNavAdmin /><p className="cargando">Cargando…</p></>
  const val = (k: string) => cambios[k] ?? d.datos!.find((p) => p.clave === k)?.valor ?? ''
  const desc = (k: string) => d.datos!.find((p) => p.clave === k)?.descripcion
  const set = (k: string, v: string) => setCambios({ ...cambios, [k]: v })
  const cerrados = val('dias_cerrado').split(',').map((s) => s.trim()).filter(Boolean)
  async function guardar() {
    if (await correr(async () => {
      for (const [clave, v] of Object.entries(cambios)) {
        let valor = v.trim()
        if (clave === 'alerta_cocina' || clave === 'alerta_barra') {   // "amarillo, rojo" en minutos
          const n = valor.match(/\d+/g)?.map(Number) ?? []
          const que = clave === 'alerta_cocina' ? 'cocina' : 'bebidas'
          if (n.length !== 2 || !(n[0] > 0) || n[1] <= n[0]) throw new Error(`Alertas de ${que}: poné dos números separados por coma, primero el amarillo y después el rojo (por ejemplo 15, 25).`)
          valor = `${n[0]},${n[1]}`
        }
        const { error } = await supabase.from('parametros').update({ valor }).eq('clave', clave)
        if (error) throw new Error(error.message)
      }
    }, 'Configuración guardada')) { setCambios({}); d.recargar() }
  }
  return <>
    <Cabeza etiqueta="Administración" titulo="Configuración"><button className="btn pri" disabled={ocupado || !Object.keys(cambios).length} onClick={guardar}>Guardar cambios</button></Cabeza>
    <SubNavAdmin />
    {GRUPOS.map(([t, claves]) => <section className="panel" key={t} style={{ marginBottom: 16 }}>
      <h3 style={{ marginBottom: 10 }}>{t}</h3>
      {claves.map((k) => k === 'reservas_activas'
        ? <div className="campo" key={k}>{ETIQUETA[k]}<div className="chips" style={{ marginTop: 6 }}>{[['si', 'Prendida'], ['no', 'Apagada']].map(([v, t]) => <button key={v} type="button" className="chip" aria-pressed={(val(k) || 'si') === v} onClick={() => set(k, v)}>{t}</button>)}</div>
            <small>{desc(k)}. Link para clientes: <a href="/reservar" target="_blank" rel="noreferrer">{window.location.origin}/reservar</a></small></div>
        : k === 'dias_cerrado'
        ? <div className="campo" key={k}>{ETIQUETA[k]}<div className="chips" style={{ marginTop: 6 }}>{[1, 2, 3, 4, 5, 6, 0].map((x) => { const on = cerrados.includes(String(x)); return <button key={x} type="button" className="chip" aria-pressed={on}
            onClick={() => set(k, (on ? cerrados.filter((c) => c !== String(x)) : [...cerrados, String(x)]).join(','))}>{DIAS_LARGO[x]}</button> })}</div><small>{desc(k)}</small></div>
        : <label className="campo" key={k}>{ETIQUETA[k] ?? k}<input id={`cfg-${k}`} value={val(k)} onChange={(e) => set(k, e.target.value)} />{desc(k) && <small>{desc(k)}</small>}</label>)}
    </section>)}
  </>
}

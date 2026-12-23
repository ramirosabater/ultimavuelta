import { useEffect, useRef, useState } from 'react'
import { leerParametros, rpc, tabla, useConsulta, useEnVivo } from '../lib/datos'
import { supabase } from '../lib/supabase'
import { duracion, hhmm, minutosDesde } from '../lib/formato'
import { etiquetaMesa } from '../lib/mesas'
import type { EstadoComanda, Estacion, Mesa, Pedido } from '../lib/tipos'
import { Items } from '../components/salon'
import { AutoVacio } from '../components/Autos'
import { Cabeza, Pill, useAccion } from '../components/ui'
import { avisarChichito } from '../lib/chichito'
import { audio, sonidoListo, timbre } from '../lib/sonido'

/** "2 Hamburguesa La Fundida, 1 Papas Tanque Lleno" */
const resumen = (p: Pedido, est: Estacion) => (p.pedido_items ?? []).filter((i) => i.estacion === est).map((i) => `${i.cantidad} ${i.nombre}`).join(', ')

const COLUMNAS: { estado: EstadoComanda; titulo: string; boton: string; sigue: EstadoComanda }[] = [
  { estado: 'pendiente', titulo: 'Pendientes', boton: 'Empezar', sigue: 'preparando' },
  { estado: 'preparando', titulo: 'En preparación', boton: 'Listo para servir', sigue: 'listo' },
  { estado: 'listo', titulo: 'Listos', boton: 'Entregado a la mesa', sigue: 'entregado' },
]

/** Pantalla de cocina o de bebidas: las comandas de esa estación, en vivo */
export default function Comandas({ estacion }: { estacion: Estacion }) {
  const campo = estacion === 'cocina' ? 'est_cocina' : 'est_barra'
  const { datos, recargar, error } = useConsulta(async () => {
    const [pedidos, mesas, par, prods] = await Promise.all([
      tabla<Pedido[]>(supabase.from('pedidos').select('*, pedido_items(*)').is('ticket_id', null).eq('confirmado', true)
        .in(campo, ['pendiente', 'preparando', 'listo']).order('creado')),
      tabla<Mesa[]>(supabase.from('mesas').select('id, numero, tipo, nombre')),
      leerParametros(),
      // Qué es cada producto (la descripción de la carta), para mostrarlo debajo del nombre
      tabla<{ id: number; descripcion: string | null; categorias: { nombre: string } | null }[]>(supabase.from('productos').select('id, descripcion, categorias(nombre)')),
    ])
    // "amarillo, rojo" en minutos; si hay un solo número, es el rojo y el amarillo es dos tercios
    const def = estacion === 'cocina' ? [15, 25] : [5, 10]
    const nums = (par[estacion === 'cocina' ? 'alerta_cocina' : 'alerta_barra'] ?? '').match(/\d+/g)?.map(Number) ?? []
    const lim = nums.length >= 2 ? nums.slice(0, 2) : nums.length === 1 ? [Math.round(nums[0] * 2 / 3), nums[0]] : def
    return { pedidos, mesas: new Map(mesas.map((m) => [m.id, etiquetaMesa(m)])), lim, desc: new Map(prods.filter((p) => p.descripcion).map((p) => [p.id, p.descripcion!])),
      // Las entradas van primero: se marcan para priorizarlas
      entradas: new Set(prods.filter((p) => /^entrada/i.test(p.categorias?.nombre ?? '')).map((p) => p.id)) }
  }, [estacion])
  useEnVivo(['pedidos', 'pedido_items'], recargar, 8)

  // Pedido nuevo: timbre, Chichito avisa (con voz) y la comanda queda resaltada un rato
  const vistos = useRef<Set<number> | null>(null)
  const [nuevos, setNuevos] = useState<Set<number>>(new Set())
  useEffect(() => {
    if (!datos) return
    const pend = datos.pedidos.filter((p) => p[campo] === 'pendiente')
    if (vistos.current) {
      const llegaron = pend.filter((p) => !vistos.current!.has(p.id))
      if (llegaron.length) {
        timbre(estacion === 'cocina' ? [988, 1319, 988, 1319] : [880, 1175, 880])
        navigator.vibrate?.([300, 120, 300])
        const mesas = [...new Set(llegaron.map((p) => datos.mesas.get(p.mesa_id) ?? 'Mesa'))]
        const donde = estacion === 'cocina' ? 'la cocina' : 'bebidas'
        avisarChichito({
          titulo: llegaron.length === 1 ? `🔔 Pedido nuevo · ${mesas[0]}` : `🔔 ${llegaron.length} pedidos nuevos`,
          texto: llegaron.map((p) => `${datos.mesas.get(p.mesa_id) ?? 'Mesa'}: ${resumen(p, estacion)}`).join('\n'),
          dice: `¡Pedido nuevo para ${donde}! ${mesas.join(', ')}.`,
          grabada: estacion === 'cocina' ? '¡Pedido nuevo para la cocina!' : '¡Pedido nuevo para bebidas!',
          forzarVoz: true, segundos: 25,
        })
        setNuevos((n) => new Set([...n, ...llegaron.map((p) => p.id)]))
        const ids = llegaron.map((p) => p.id)
        window.setTimeout(() => setNuevos((n) => new Set([...n].filter((x) => !ids.includes(x)))), 90000)
      }
    }
    vistos.current = new Set(datos.pedidos.map((p) => p.id))
    // Cuántos esperan, en la pestaña
    const base = estacion === 'cocina' ? 'Cocina' : 'Bebidas'
    document.title = pend.length ? `(${pend.length}) ${base} · Última Vuelta` : `${base} · Última Vuelta`
  }, [datos, campo, estacion])
  useEffect(() => () => { document.title = 'Última Vuelta' }, [])

  // El navegador no deja sonar hasta que se toca la pantalla: un toque en cualquier lado lo habilita
  const [conSonido, setConSonido] = useState(sonidoListo)
  useEffect(() => {
    const habilitar = () => { const a = audio(); if (!a) return; a.resume().then(() => setConSonido(a.state === 'running'), () => {}) }
    window.addEventListener('pointerdown', habilitar); window.addEventListener('keydown', habilitar)
    return () => { window.removeEventListener('pointerdown', habilitar); window.removeEventListener('keydown', habilitar) }
  }, [])
  // La pantalla de la cocina no se apaga sola
  useEffect(() => {
    if (!('wakeLock' in navigator)) return
    let lock: WakeLockSentinel | null = null, vivo = true
    const pedir = () => { if (document.visibilityState === 'visible') navigator.wakeLock.request('screen').then((l) => { if (vivo) lock = l; else l.release() }, () => {}) }
    pedir(); document.addEventListener('visibilitychange', pedir)
    return () => { vivo = false; document.removeEventListener('visibilitychange', pedir); lock?.release().catch(() => {}) }
  }, [])
  // El reloj de cada comanda se actualiza solo
  const [, setTic] = useState(0)
  useEffect(() => { const t = window.setInterval(() => setTic((x) => x + 1), 30000); return () => window.clearInterval(t) }, [])
  const { correr, ocupado } = useAccion()

  if (error) return <div className="aviso bad">{error}</div>
  if (!datos) return <p className="cargando">Cargando comandas…</p>
  const [amarillo, rojo] = datos.lim

  return <>
    <Cabeza etiqueta="Comandas" titulo={estacion === 'cocina' ? 'Cocina' : 'Bebidas'}>
      <span className="muted" style={{ fontSize: 13 }}>Alerta a los {amarillo} min, urgente a los {rojo}</span>
    </Cabeza>
    {!conSonido && <button className="aviso warn kds-sonido" id="kds-sonido" onClick={() => { timbre([880, 1175]); avisarChichito({ titulo: '🔔 Sonido activado', texto: 'Cuando entre un pedido te aviso con un timbre y te digo de qué mesa es.', dice: 'Listo, cuando entre un pedido te aviso.', forzarVoz: true, segundos: 6 }) }}>
      🔔 <b>Tocá acá para activar el sonido.</b> Así Chichito te avisa cuando entra un pedido (la pantalla se actualiza sola, no hace falta recargar).</button>}
    <div className="kds" data-ayuda="comandas">{COLUMNAS.map((c) => {
      const lista = datos.pedidos.filter((p) => p[campo] === c.estado)
      return <section key={c.estado} className="kcol">
        <h3>{c.titulo} <Pill>{lista.length}</Pill></h3>
        {!lista.length ? <AutoVacio texto="Boxes libres: nada por acá" cat={estacion === 'barra' ? 'gol' : 'tc'} /> : lista.map((p) => {
          const mm = minutosDesde(p.creado)
          const nivel = c.estado === 'listo' ? '' : mm >= rojo ? 'crit' : mm >= amarillo ? 'warn' : ''
          const esEntrada = (i: { producto_id?: number | null }) => !!i.producto_id && datos.entradas.has(i.producto_id)
          const its = (p.pedido_items ?? []).filter((i) => i.estacion === estacion).sort((a, b) => Number(esEntrada(b)) - Number(esEntrada(a)))
          const conEntradas = estacion === 'cocina' && c.estado !== 'listo' && its.some(esEntrada)
          return <article key={p.id} className={`ticket${nivel ? ` t-${nivel}` : ''}${nuevos.has(p.id) ? ' t-nuevo' : ''}${conEntradas ? ' t-entradas' : ''}`}>
            <div className="th"><b>{nuevos.has(p.id) && <span className="t-nuevo-chip">NUEVO</span>}{datos.mesas.get(p.mesa_id) ?? 'Mesa'}</b><Pill tono={nivel as '' | 'warn' | 'crit'}>{hhmm(p.creado)} · {duracion(mm)}</Pill></div>
            {conEntradas && <div className="t-entradas-aviso">🥟 Trae entradas: sacalas primero</div>}
            <Items items={its} precios={false} marca={(i) => estacion === 'cocina' && esEntrada(i) ? <span className="chip-entrada">ENTRADA</span> : null}
              detalle={(i) => estacion === 'cocina' && i.producto_id ? datos.desc.get(i.producto_id) : null} />{/* en la barra solo el nombre (y la nota: «con limón») */}
            <button className={`btn${c.estado === 'listo' ? '' : ' pri'}`} disabled={ocupado}
              onClick={async () => { if (await correr(() => rpc('avanzar_comanda', { p_pedido: p.id, p_estacion: estacion, p_estado: c.sigue }))) recargar() }}>{c.boton}</button>
          </article>
        })}
      </section>
    })}</div>
  </>
}

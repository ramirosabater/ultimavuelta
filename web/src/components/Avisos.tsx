import { useCallback, useEffect, useRef, useState } from 'react'
import { useLocation, useNavigate } from 'react-router-dom'
import { supabase, mensajeError } from '../lib/supabase'
import { useEnVivo } from '../lib/datos'
import { etiquetaMesa } from '../lib/mesas'
import { hhmm, jornada } from '../lib/formato'
import type { Mesa } from '../lib/tipos'

/**
 * Avisos en vivo, en cualquier pantalla: una mesa llama al mozo o pide la cuenta, llega un pedido
 * por QR, algo está listo para llevar o entra una reserva por la web. Suenan y quedan a la vista
 * hasta que se resuelven (desaparecen solos) o se descartan.
 */
type Tipo = 'cuenta' | 'mozo' | 'qr' | 'listo' | 'reserva'
interface Aviso { clave: string; tipo: Tipo; titulo: string; detalle: string; desde: string; mesa?: number; pedido?: number }

const ETIQUETA: Record<Tipo, string> = { cuenta: 'Pide la cuenta', mozo: 'Llama al mozo', qr: 'Pedido por QR', listo: 'Listo para llevar', reserva: 'Reserva nueva' }
const ORDEN: Tipo[] = ['cuenta', 'mozo', 'qr', 'listo', 'reserva']

// ------------------------------------------------------------------ sonido
let ctx: AudioContext | null = null
function audio() {
  const AC = window.AudioContext ?? (window as unknown as { webkitAudioContext?: typeof AudioContext }).webkitAudioContext
  if (!AC) return null
  ctx ??= new AC()
  if (ctx.state === 'suspended') ctx.resume().catch(() => {})
  return ctx
}
/** Unas notas cortas, tipo timbre. La cuenta suena distinto (tres notas) para reconocerla sin mirar. */
function sonar(tipo: Tipo) {
  const a = audio(); if (!a || a.state !== 'running') return
  const notas = tipo === 'cuenta' ? [784, 988, 1319] : tipo === 'reserva' ? [660, 880] : [880, 1175]
  notas.forEach((f, i) => {
    const t = a.currentTime + i * 0.16, o = a.createOscillator(), g = a.createGain()
    o.type = 'sine'; o.frequency.value = f
    g.gain.setValueAtTime(0.0001, t); g.gain.exponentialRampToValueAtTime(0.35, t + 0.02); g.gain.exponentialRampToValueAtTime(0.0001, t + 0.45)
    o.connect(g).connect(a.destination); o.start(t); o.stop(t + 0.5)
  })
}

const LS = 'uv-avisos-activos'
const leerLS = () => { try { return localStorage.getItem(LS) === '1' } catch { return false } }
const guardarLS = (v: boolean) => { try { localStorage.setItem(LS, v ? '1' : '0') } catch { /* sin guardar */ } }

export default function Avisos({ gestion }: { gestion: boolean }) {
  const [avisos, setAvisos] = useState<Aviso[]>([])
  const [descartados, setDescartados] = useState<Set<string>>(() => new Set())
  // Achicados a una pastilla para que no tapen la pantalla; un aviso nuevo los vuelve a abrir
  const [plegado, setPlegado] = useState(false)
  const [activos, setActivos] = useState(leerLS)
  const [ocupado, setOcupado] = useState('')
  const [error, setError] = useState('')
  const vistos = useRef<Set<string> | null>(null)   // null: todavía no se cargó la primera vez
  const tituloBase = useRef(document.title)
  const { pathname } = useLocation()
  const ir = useNavigate()

  const cargar = useCallback(async () => {
    const [ll, ped, res] = await Promise.all([
      supabase.from('llamados').select('mesa_id, motivo, creado').order('creado'),
      supabase.from('pedidos').select('id, mesa_id, confirmado, creado, est_cocina, est_barra, t_cocina_listo, t_barra_listo, pedido_items(nombre, cantidad)').is('ticket_id', null)
        .or('confirmado.eq.false,est_cocina.eq.listo,est_barra.eq.listo').order('creado'),
      gestion ? supabase.from('reservas').select('id, nombre, personas, fecha, hora, creado').eq('estado', 'pendiente').eq('origen', 'web').gte('fecha', jornada()).order('creado')
        : Promise.resolve({ data: [], error: null }),
    ])
    if (ll.error || ped.error) return
    type Ll = { mesa_id: number; motivo?: string; creado: string }
    type Pe = { id: number; mesa_id: number; confirmado: boolean; creado: string; est_cocina: string | null; est_barra: string | null; t_cocina_listo: string | null; t_barra_listo: string | null; pedido_items: { nombre: string; cantidad: number }[] }
    type Re = { id: number; nombre: string; personas: number; fecha: string; hora: string; creado: string }
    const lls = (ll.data ?? []) as Ll[], peds = (ped.data ?? []) as Pe[], ress = (res.data ?? []) as Re[]
    const ids = [...new Set([...lls.map((l) => l.mesa_id), ...peds.map((p) => p.mesa_id)])]
    const mesas = new Map<number, Mesa>()
    if (ids.length) {
      const { data } = await supabase.from('mesas').select('id, numero, tipo, nombre').in('id', ids)
      for (const m of (data ?? []) as Mesa[]) mesas.set(m.id, m)
    }
    const nom = (id: number) => etiquetaMesa(mesas.get(id))
    const out: Aviso[] = []
    for (const l of lls) {
      const cuenta = l.motivo === 'cuenta'
      out.push({ clave: `l${l.mesa_id}-${cuenta ? 'c' : 'm'}`, tipo: cuenta ? 'cuenta' : 'mozo', titulo: nom(l.mesa_id), detalle: cuenta ? 'Pide la cuenta' : 'Llama al mozo', desde: l.creado, mesa: l.mesa_id })
    }
    for (const p of peds) {
      const items = (p.pedido_items ?? []).map((i) => `${i.cantidad}× ${i.nombre}`).join(', ')
      if (!p.confirmado) out.push({ clave: `q${p.id}`, tipo: 'qr', titulo: nom(p.mesa_id), detalle: items || 'Pedido desde el QR', desde: p.creado, mesa: p.mesa_id, pedido: p.id })
      else {
        const donde = [p.est_cocina === 'listo' && 'cocina', p.est_barra === 'listo' && 'bebidas'].filter(Boolean) as string[]
        if (donde.length) out.push({ clave: `r${p.id}-${donde.join('')}`, tipo: 'listo', titulo: nom(p.mesa_id), detalle: `Retirar de ${donde.join(' y ')}`, desde: (p.est_cocina === 'listo' ? p.t_cocina_listo : p.t_barra_listo) ?? p.creado, mesa: p.mesa_id, pedido: p.id })
      }
    }
    for (const r of ress) out.push({ clave: `v${r.id}`, tipo: 'reserva', titulo: r.nombre, detalle: `${r.personas} personas · ${r.fecha === jornada() ? 'hoy' : r.fecha.split('-').reverse().slice(0, 2).join('/')} a las ${r.hora.slice(0, 5)}`, desde: r.creado })
    out.sort((a, b) => ORDEN.indexOf(a.tipo) - ORDEN.indexOf(b.tipo) || a.desde.localeCompare(b.desde))

    // Lo que no estaba la vez anterior es nuevo: suena (la primera carga no suena)
    if (vistos.current) {
      const nuevos = out.filter((a) => !vistos.current!.has(a.clave))
      if (nuevos.length) {
        setPlegado(false)
        const peor = nuevos.reduce((x, y) => (ORDEN.indexOf(y.tipo) < ORDEN.indexOf(x.tipo) ? y : x))
        sonar(peor.tipo)
        navigator.vibrate?.(peor.tipo === 'cuenta' ? [200, 100, 200, 100, 200] : [200, 100, 200])
        if (document.visibilityState !== 'visible' && 'Notification' in window && Notification.permission === 'granted') {
          try { new Notification(`${peor.titulo}: ${ETIQUETA[peor.tipo]}`, { body: nuevos.length > 1 ? `y ${nuevos.length - 1} aviso${nuevos.length > 2 ? 's' : ''} más` : peor.detalle, tag: peor.clave, icon: '/icono-192.png' }) } catch { /* algunos celulares no dejan */ }
        }
      }
    }
    vistos.current = new Set(out.map((a) => a.clave))
    setAvisos(out)
    // Lo descartado que ya se resolvió no hace falta recordarlo
    setDescartados((d) => { const v = new Set([...d].filter((k) => vistos.current!.has(k))); return v.size === d.size ? d : v })
  }, [gestion])

  useEffect(() => { cargar() }, [cargar])
  useEnVivo(['llamados', 'pedidos', 'reservas'], cargar, 15)

  // El navegador no deja sonar hasta que se toca la pantalla: el primer toque lo habilita
  useEffect(() => {
    const desbloquear = () => { const a = audio(); if (a && a.state !== 'running') a.resume().catch(() => {}) }
    window.addEventListener('pointerdown', desbloquear)
    window.addEventListener('keydown', desbloquear)
    return () => { window.removeEventListener('pointerdown', desbloquear); window.removeEventListener('keydown', desbloquear) }
  }, [])

  // Con los avisos activados, la pantalla no se apaga sola (la compu o la tablet de la caja)
  useEffect(() => {
    if (!activos || !('wakeLock' in navigator)) return
    let lock: WakeLockSentinel | null = null, vivo = true
    const pedir = () => { if (document.visibilityState === 'visible') navigator.wakeLock.request('screen').then((l) => { if (vivo) lock = l; else l.release() }, () => {}) }
    pedir(); document.addEventListener('visibilitychange', pedir)
    return () => { vivo = false; document.removeEventListener('visibilitychange', pedir); lock?.release().catch(() => {}) }
  }, [activos])

  // Los avisos van justo debajo del encabezado (que cambia de alto según la pantalla)
  const [arriba, setArriba] = useState(0)
  useEffect(() => {
    const h = document.querySelector('header'); if (!h) return
    const medir = () => setArriba(Math.round(h.getBoundingClientRect().bottom))
    const ro = new ResizeObserver(medir); ro.observe(h); medir()
    window.addEventListener('scroll', medir, { passive: true })
    return () => { ro.disconnect(); window.removeEventListener('scroll', medir) }
  }, [])

  const visibles = avisos.filter((a) => !descartados.has(a.clave))
  // En la pestaña del navegador: "(3) Última Vuelta"
  useEffect(() => { document.title = visibles.length ? `(${visibles.length}) ${tituloBase.current}` : tituloBase.current }, [visibles.length])
  useEffect(() => () => { document.title = tituloBase.current }, [])

  async function activar() {
    audio(); sonar('mozo')
    if ('Notification' in window && Notification.permission === 'default') { try { await Notification.requestPermission() } catch { /* no pasa nada */ } }
    setActivos(true); guardarLS(true)
  }
  async function hacer(a: Aviso, fn: () => PromiseLike<{ error: unknown }>) {
    setOcupado(a.clave); setError('')
    const { error: e } = await fn()
    setOcupado('')
    if (e) setError(mensajeError(e)); else cargar()
  }
  const abrirMesa = (a: Aviso) => { setDescartados((d) => new Set(d).add(a.clave)); ir(a.tipo === 'reserva' ? '/reservas' : '/mesas', { state: a.mesa ? { mesa: a.mesa } : undefined }) }
  const descartar = (a: Aviso) => setDescartados((d) => new Set(d).add(a.clave))

  // En Mesas los avisos ya están en la pantalla: acá solo suenan
  const enMesas = pathname.startsWith('/mesas')
  const mostrar = enMesas ? [] : visibles.slice(0, 4)
  const falta = !enMesas && visibles.length > 4 ? visibles.length - 4 : 0
  const pedirActivar = !activos   // si ya estaban activados, el primer toque en cualquier lado habilita el sonido

  const boton = pedirActivar && <button className="aviso-activar no-imprimir" onClick={activar}>🔔 Activar avisos con sonido</button>
  if (!mostrar.length) return boton || null
  const estilo = arriba ? { top: arriba + 10 } : undefined
  if (plegado) return <>{boton}<div className="avisos no-imprimir" style={estilo}>
    <button className="aviso-pastilla" onClick={() => setPlegado(false)} aria-label={`Mostrar ${visibles.length} avisos`}>🔔 {visibles.length} aviso{visibles.length > 1 ? 's' : ''}
      {visibles.some((a) => a.tipo === 'cuenta') && <span className="aviso-pastilla-c">cuenta</span>}</button></div></>
  return <>{boton}<div className="avisos no-imprimir" aria-live="polite" style={estilo}>
    {mostrar.map((a) => <div key={a.clave} className={`aviso-card t-${a.tipo}`} role="status">
      <div className="aviso-cab"><span className="aviso-tipo">{ETIQUETA[a.tipo]}</span><span className="aviso-hora mono">{hhmm(a.desde)}</span>
        <button className="aviso-x" aria-label="Descartar aviso" onClick={() => descartar(a)}>×</button></div>
      <b className="aviso-titulo">{a.titulo}</b>
      <div className="aviso-det">{a.detalle}</div>
      <div className="aviso-acc">
        {(a.tipo === 'mozo' || a.tipo === 'cuenta') && <button className="btn sm" disabled={ocupado === a.clave} onClick={() => hacer(a, () => supabase.rpc('atender_llamado', { p_mesa: a.mesa }))}>Atendido</button>}
        {a.tipo === 'listo' && <button className="btn sm" disabled={ocupado === a.clave} onClick={() => hacer(a, () => supabase.rpc('entregar_pedido', { p_pedido: a.pedido }))}>Entregado</button>}
        <button className={`btn sm${a.tipo === 'cuenta' || a.tipo === 'qr' ? ' pri' : ' ghost'}`} onClick={() => abrirMesa(a)}>
          {a.tipo === 'cuenta' ? 'Ir a cobrar' : a.tipo === 'qr' ? 'Ver y confirmar' : a.tipo === 'reserva' ? 'Ver reservas' : 'Ver mesa'}</button>
      </div>
    </div>)}
    <div className="aviso-pie">{falta > 0 && <button className="aviso-mas" onClick={() => ir('/mesas')}>y {falta} más · ver en Mesas</button>}
      <button className="aviso-mas" onClick={() => setPlegado(true)} title="Achicar los avisos (vuelven a abrirse si llega uno nuevo)">▲ Achicar</button></div>
    {error && <div className="aviso-card t-cuenta" role="alert"><div className="aviso-det">{error}</div></div>}
  </div></>
}

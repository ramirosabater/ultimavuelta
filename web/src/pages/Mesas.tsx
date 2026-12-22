import { useCallback, useEffect, useState } from 'react'
import { Link, useLocation } from 'react-router-dom'
import { useAuth } from '../auth/AuthProvider'
import { rpc, tabla, useConsulta, useEnVivo } from '../lib/datos'
import { supabase } from '../lib/supabase'
import { duracion, hhmm, jornada, minutosDesde, plata } from '../lib/formato'
import type { Llamado, Mesa, Pedido, PedidoItem, Reserva } from '../lib/tipos'
import { chapaMesa, etiquetaMesa, sectorDe } from '../lib/mesas'
import { hora } from '../lib/reservas'
import { Sentar, momentoReserva } from '../components/reservas'
import { AbrirCuenta, AbrirMesa, CargarPedido, Cobrar, CorregirItem, Items, MoverMesa, PasarItems } from '../components/salon'
import { Cabeza, Modal, Pill, useAccion, useToast } from '../components/ui'
import { imprimirCuenta } from '../lib/ticket'
import { NOMBRE } from '../lib/marca'
import { faltaPagar, pagadoPct, tonoEvento, usoPct, useEventos } from '../lib/eventos'
import { PlanoSalon, lugarDe, type Forma, type InfoMesa } from '../components/plano'

type Vista = 'plano' | 'tarjetas'
const leerVista = (s: string): Vista => { try { return localStorage.getItem(`uv-vista-${s}`) === 'tarjetas' ? 'tarjetas' : 'plano' } catch { return 'plano' } }
const plataCorta = (n: number) => n >= 1000 ? `$${Math.round(n / 1000)}k` : `$${Math.round(n)}`

const ESTADO = { pendiente: 'Pendiente', preparando: 'En preparación', listo: 'Listo', entregado: 'Entregado' } as const
const TONO = { pendiente: 'warn', preparando: 'acc', listo: 'ok', entregado: '' } as const

// El circuito de una mesa, en el orden en que pasa
const CIRCUITO = ['Sentados', 'Pedido en cola', 'Preparando', 'Listo para llevar', 'Comiendo', 'Pidió la cuenta'] as const
/** En qué paso del circuito está la mesa (1 a 6) y qué decir. Si hay varios pedidos, manda lo que pide acción del mozo. */
function etapa(m: Mesa, ps: Pedido[]): { n: number; txt: string; donde?: string } | null {
  if (m.estado === 'libre' && !ps.length) return null
  if (m.estado === 'cuenta') return { n: 6, txt: 'Pidió la cuenta' }
  const conf = ps.filter((p) => p.confirmado)
  const donde = (est: string) => [conf.some((p) => p.est_cocina === est) && 'cocina', conf.some((p) => p.est_barra === est) && 'bebidas'].filter(Boolean).join(' y ')
  if (donde('listo')) return { n: 4, txt: 'Listo para llevar', donde: `retirar de ${donde('listo')}` }
  if (ps.some((p) => !p.confirmado)) return { n: 2, txt: 'Pedido QR por confirmar' }
  if (donde('preparando')) return { n: 3, txt: 'Preparando', donde: `en ${donde('preparando')}` }
  if (donde('pendiente')) return { n: 2, txt: 'Pedido en cola', donde: `esperando en ${donde('pendiente')}` }
  if (conf.length) return { n: 5, txt: 'Comiendo', donde: 'todo entregado' }
  return { n: 1, txt: 'Sentados', donde: 'sin pedido todavía' }
}

type Ventana = null | 'cuenta' | { tipo: 'abrir' | 'pedido' | 'cobrar' | 'mover' | 'separar' | 'juntar' | 'comensales'; mesa: Mesa; parte?: boolean } | { tipo: 'item'; mesa: Mesa; item: PedidoItem; prep: boolean }

export default function Mesas() {
  const { gestion } = useAuth()
  const eventos = useEventos(true)
  const abiertosEv = (eventos.lista ?? []).filter((e) => e.estado === 'abierto')
  const eventoDe = (m: Mesa) => m.evento_id ? abiertosEv.find((e) => e.id === m.evento_id) : undefined
  const { datos, recargar, error } = useConsulta(async () => {
    const [mesas, pedidos, llamados, reservas] = await Promise.all([
      // Las activas y, para gestión, las flexibles guardadas (para habilitarlas desde acá). Sin la actualización 16, solo las activas.
      supabase.from('mesas').select('*').or(gestion ? 'activa.eq.true,and(flexible.eq.true,temporal.eq.false)' : 'activa.eq.true').order('numero')
        .then(async (r) => (r.error ? tabla<Mesa[]>(supabase.from('mesas').select('*').eq('activa', true).order('numero')) : (r.data ?? []) as Mesa[])),
      tabla<Pedido[]>(supabase.from('pedidos').select('*, pedido_items(*)').is('ticket_id', null).order('creado')),
      tabla<Llamado[]>(supabase.from('llamados').select('*').order('creado')),
      tabla<Reserva[]>(supabase.from('reservas').select('*').eq('fecha', jornada()).in('estado', ['pendiente', 'confirmada']).order('hora')),
    ])
    const nombres = new Map<string, string>()
    if (gestion) for (const p of await tabla<{ id: string; nombre: string }[]>(supabase.from('perfiles').select('id, nombre'))) nombres.set(p.id, p.nombre)
    return { mesas, pedidos, llamados, nombres, reservas }
  })
  useEnVivo(['mesas', 'pedidos', 'pedido_items', 'llamados', 'reservas'], recargar, 15)
  const [sel, setSel] = useState<number | null>(null)
  // Desde un aviso: abre esa mesa
  const { state } = useLocation() as { state: { mesa?: number } | null }
  useEffect(() => { if (state?.mesa) setSel(state.mesa) }, [state])
  const [ventana, setVentana] = useState<Ventana>(null)
  const [sentar, setSentar] = useState<Reserva | null>(null)
  const [lugares, setLugares] = useState<Record<number, { x: number; y: number; f: Forma }>>({})
  const [vistas, setVistas] = useState<Record<string, Vista>>(() => ({ adentro: leerVista('adentro'), afuera: leerVista('afuera') }))
  const [acomodar, setAcomodar] = useState<string | null>(null)
  const avisar = useToast()
  const { correr, ocupado } = useAccion()
  const accion = useCallback(async (fn: () => Promise<unknown>, ok: string) => { if (await correr(fn, ok)) recargar() }, [correr, recargar])

  if (error) return <div className="aviso bad">{error}</div>
  if (!datos) return <p className="cargando">Cargando el salón…</p>
  const { pedidos, llamados, nombres, reservas } = datos
  const mesas = datos.mesas.filter((m) => m.activa), guardadas = datos.mesas.filter((m) => !m.activa && m.flexible)
  const habilitar = (m: Mesa, si: boolean) => accion(async () => { const { error: e } = await supabase.from('mesas').update({ activa: si }).eq('id', m.id); if (e) throw new Error(e.message) },
    si ? `Mesa ${m.numero} habilitada` : `Mesa ${m.numero} guardada`)
  // Reservas de esta noche que todavía no llegaron (las muy atrasadas, más de 1 h, no se muestran acá)
  const porLlegar = reservas.filter((r) => momentoReserva(r).getTime() > Date.now() - 60 * 60000)
  const proxima = porLlegar[0]
  // Una mesa asignada a una reserva se ve "reservada" desde 2 horas antes
  const reservaDe = (m: Mesa) => porLlegar.find((r) => r.mesa_id === m.id && momentoReserva(r).getTime() < Date.now() + 120 * 60000)
  const mesaDe = (id: number) => mesas.find((m) => m.id === id)
  const deMesa = (id: number) => pedidos.filter((p) => p.mesa_id === id)
  const totalMesa = (id: number) => deMesa(id).filter((p) => p.confirmado).flatMap((p) => p.pedido_items ?? []).reduce((s, i) => s + i.cantidad * i.precio, 0)
  const qr = pedidos.filter((p) => !p.confirmado)
  const listos = pedidos.filter((p) => p.confirmado && (p.est_cocina === 'listo' || p.est_barra === 'listo'))
  const cambiarVista = (s: string, v: Vista) => { setVistas((x) => ({ ...x, [s]: v })); setAcomodar(null); try { localStorage.setItem(`uv-vista-${s}`, v) } catch { /* sin almacenamiento */ } }
  const conLugar = (m: Mesa): Mesa => lugares[m.id] ? { ...m, plano_x: lugares[m.id].x, plano_y: lugares[m.id].y, forma: lugares[m.id].f } : m
  const fijas = mesas.filter((m) => !m.temporal).map(conLugar), sueltas = mesas.filter((m) => m.temporal)
  const ocupadas = fijas.filter((m) => m.estado !== 'libre').length
  // Adónde se pueden pasar productos de una mesa: las otras mesas del salón y las cuentas sin mesa abiertas
  const destinos = (m: Mesa) => mesas.filter((x) => x.id !== m.id)
  const mesa = sel ? mesas.find((m) => m.id === sel) ?? null : null
  const listo = () => { setVentana(null); recargar(); eventos.recargar() }

  const juntasDe = (id: number) => mesas.filter((x) => x.junta_con === id)
  // Plano: lo que se ve de cada mesa, y guardar dónde está
  const PASO: Record<number, [string, InfoMesa['tono']]> = { 1: ['Sentados', undefined], 2: ['En cola', 'warn'], 3: ['Preparando', 'acc'], 4: ['¡Listo!', 'ok'], 5: ['Comiendo', undefined], 6: ['Cuenta', 'crit'] }
  const infoPlano = (m: Mesa): InfoMesa => {
    if (m.junta_con) return { estado: 'ocupada junta', junta: String(mesaDe(m.junta_con)?.numero ?? ''), detalle: `Mesa ${m.numero}: junta con la ${mesaDe(m.junta_con)?.numero}` }
    const ps = deMesa(m.id), tot = totalMesa(m.id) - (Number(m.pagado) || 0), e = etapa(m, ps), r = reservaDe(m)
    const llama = llamados.some((l) => l.mesa_id === m.id)
    if (m.estado === 'libre' && !ps.length) return { estado: 'libre', reserva: r ? `${hora(r.hora)} ${r.nombre}` : undefined,
      detalle: r ? `Mesa ${m.numero}: libre, reservada ${hora(r.hora)} · ${r.nombre} (${r.personas})` : `Mesa ${m.numero}: libre` }
    const [paso, tono] = e ? (e.txt === 'Pedido QR por confirmar' ? ['Pedido QR', 'warn' as const] : PASO[e.n]) : ['Abierta', undefined]
    const min = m.abierta ? minutosDesde(m.abierta) : null
    const tiempo = min == null ? undefined : min < 60 ? `${min}'` : `${Math.floor(min / 60)}h${String(min % 60).padStart(2, '0')}`
    const mozo = m.mozo_id ? nombres.get(m.mozo_id) : null
    return { estado: m.estado, paso, tono, tiempo, gente: m.comensales, total: plataCorta(tot), llama: llama || m.estado === 'cuenta',
      detalle: [`Mesa ${m.numero}`, m.comensales ? `${m.comensales} personas` : null, mozo ? `Mozo: ${mozo}` : null, e ? `${e.txt}${e.donde ? ` (${e.donde})` : ''}` : null,
        min != null ? `hace ${duracion(min)}` : null, plata(tot), llama ? 'LLAMA AL MOZO' : null].filter(Boolean).join(' · ') }
  }
  async function mover(m: Mesa, x: number, y: number, f: Forma) {
    setLugares((l) => ({ ...l, [m.id]: { x, y, f } }))
    const { error: e } = await supabase.from('mesas').update({ plano_x: x, plano_y: y, forma: f }).eq('id', m.id)
    if (e) avisar(e.message)
  }
  async function pasarDeLado(m: Mesa) {
    const afuera = sectorDe(m) === 'afuera'
    await accion(async () => {
      const { error: e } = await supabase.from('mesas').update({ zona: afuera ? 'Adentro' : 'Afuera', plano_x: 50, plano_y: 30 }).eq('id', m.id)
      if (e) throw new Error(e.message)
      setLugares((l) => { const x = { ...l }; delete x[m.id]; return x })
    }, `Mesa ${m.numero}: ${afuera ? 'adentro' : 'afuera'} (quedó en el medio del plano: acomodala)`)
  }
  async function empezarAcomodar(s: 'adentro' | 'afuera', ms: Mesa[]) {
    setAcomodar(s)
    // Las que todavía no tienen lugar guardado quedan donde arrancan, así no se mueven solas después
    const orden = [...ms].sort((a, b) => a.numero - b.numero)
    for (const m of orden.filter((x) => x.plano_x == null)) { const l = lugarDe(m, orden.indexOf(m), s); await mover(m, l.x, l.y, l.f) }
  }
  const tarjeta = (m: Mesa) => {
    if (m.junta_con) {
      const pr = mesaDe(m.junta_con)
      return <button key={m.id} className={`mesa ocupada junta${sel === m.junta_con ? ' sel' : ''}`} onClick={() => setSel(m.junta_con!)} aria-label={`Mesa ${m.numero}, junta con la ${pr?.numero}`}>
        <span className="n">{chapaMesa(m)}</span>
        <span className="etapa"><b>🔗 Junta con la {pr?.numero}</b><small>todo se carga en la {pr?.numero}</small></span>
      </button>
    }
    const ps = deMesa(m.id), tot = totalMesa(m.id), juntas = juntasDe(m.id)
    const llama = llamados.some((l) => l.mesa_id === m.id)
    const e = etapa(m, ps)
    return <button key={m.id} className={`mesa ${m.estado}${m.temporal ? ' suelta' : ''}${sel === m.id ? ' sel' : ''}${e ? ` etapa-${e.n}` : ''}`} onClick={() => setSel(sel === m.id ? null : m.id)} aria-label={etiquetaMesa(m)}>
      <span className="n">{chapaMesa(m)}</span>
      {juntas.length > 0 && <span className="juntas">+ {juntas.map((x) => x.numero).join(' + ')}</span>}
      {m.temporal && <span className="quien">{m.nombre}</span>}
      {e ? <span className="etapa" title={e.donde}>
          <span className="etapa-bar" aria-hidden="true">{CIRCUITO.map((_, i) => <i key={i} className={i + 1 < e.n ? 'h' : i + 1 === e.n ? 'a' : ''} />)}</span>
          <b>{e.txt}</b>{e.donde && <small>{e.donde}</small>}
        </span>
        : <span className="s">{reservaDe(m) ? 'Reservada' : 'Libre'}</span>}
      {m.estado !== 'libre' && <span className="s">{duracion(minutosDesde(m.abierta!))}</span>}
      {m.estado === 'libre' && reservaDe(m) && <span className="res">{hora(reservaDe(m)!.hora)} · {reservaDe(m)!.nombre} ({reservaDe(m)!.personas})</span>}
      {(m.estado !== 'libre' || ps.length > 0) && <span className="t">{plata(tot)}</span>}
      <span className="badges">{llama && <Pill tono="crit">Llama</Pill>}</span>
    </button>
  }

  return <>
    <Cabeza etiqueta="Salón" titulo="Mesas"><Pill tono="acc">{ocupadas} de {fijas.length} mesas ocupadas</Pill>
      <PedidosQR /><a className="btn" id="m-carta-cliente" href="/ver-carta" target="_blank" rel="noreferrer" style={{ marginLeft: 8 }} title="Abre la carta tal cual la ve el cliente al escanear el QR">👁️ Carta del cliente</a></Cabeza>
    {abiertosEv.length > 0 && <div className="ev-banda" id="m-eventos">{abiertosEv.map((e) => { const t = tonoEvento(e)
      return <Link key={e.id} to="/eventos" className={t}><span><b>🎉 {e.nombre}</b> · {e.mesas.map((m) => m.nombre).join(', ') || 'sin mesas'}</span>
        {faltaPagar(e)
          ? <span className="mono">Pagaron {plata(Number(e.depositado))} · falta cobrar {plata(-Number(e.saldo))} · {pagadoPct(e)} % pagado</span>
          : <span className="mono">{Number(e.saldo) >= 0 ? `Queda ${plata(Number(e.saldo))}` : `Se pasaron ${plata(-Number(e.saldo))}`} de {plata(Number(e.depositado))} · {usoPct(e)} %</span>}
        <span className="ev-barra"><span className={t} style={{ width: `${Math.min(100, faltaPagar(e) ? pagadoPct(e) : usoPct(e))}%` }} /></span></Link> })}</div>}

    {(llamados.length > 0 || qr.length > 0 || listos.length > 0) && <div className="alerts" data-ayuda="avisos">
      {llamados.map((l) => <div key={`l${l.mesa_id}`} className="alert call">
        <Pill tono="crit">{l.motivo === 'cuenta' ? 'Cuenta' : 'Llamado'}</Pill><span className="grow"><b>{etiquetaMesa(mesaDe(l.mesa_id))}</b> {l.motivo === 'cuenta' ? 'pide la cuenta' : 'llama al mozo'} · hace {duracion(minutosDesde(l.creado))}</span>
        <button className="btn sm" disabled={ocupado} onClick={() => accion(() => rpc('atender_llamado', { p_mesa: l.mesa_id }), 'Atendido')}>Atendido</button>
      </div>)}
      {qr.map((p) => <div key={`q${p.id}`} className="alert">
        <Pill tono="warn">Pedido QR</Pill>
        <span className="grow"><b>{etiquetaMesa(mesaDe(p.mesa_id))}</b> pidió {(p.pedido_items ?? []).map((i) => `${i.cantidad}× ${i.nombre}`).join(', ')}</span>
        <button className="btn sm ghost danger" disabled={ocupado} onClick={() => accion(() => rpc('anular_pedido', { p_pedido: p.id }), 'Pedido rechazado')}>Rechazar</button>
        <button className="btn sm pri" disabled={ocupado} onClick={() => accion(() => rpc('confirmar_pedido', { p_pedido: p.id }), 'Pedido enviado a preparar')}>Confirmar y enviar</button>
      </div>)}
      {listos.map((p) => <div key={`r${p.id}`} className="alert" style={{ background: 'var(--ok-soft)' }}>
        <Pill tono="ok">Listo</Pill>
        <span className="grow"><b>{etiquetaMesa(mesaDe(p.mesa_id))}</b> · retirar de {[p.est_cocina === 'listo' && 'cocina', p.est_barra === 'listo' && 'bebidas'].filter(Boolean).join(' y ')}</span>
        <button className="btn sm" disabled={ocupado} onClick={() => accion(() => rpc('entregar_pedido', { p_pedido: p.id }), 'Entregado')}>Entregado</button>
      </div>)}
    </div>}

    {porLlegar.length > 0 && <div className="res-hoy" data-ayuda="reservas-hoy">
      <span className="grow"><b>Reservas de hoy:</b> {porLlegar.length} · {porLlegar.reduce((s, r) => s + r.personas, 0)} personas.
        {proxima && <> Próxima: <b>{proxima.nombre}</b> ({proxima.personas}) a las <b className="mono">{hora(proxima.hora)}</b>{proxima.estado === 'pendiente' && ' · sin confirmar'}</>}</span>
      {proxima && <button className="btn sm pri" onClick={() => setSentar(proxima)}>Llegaron: sentar</button>}
      <Link className="btn sm ghost" to="/reservas">Ver todas</Link>
    </div>}

    {!fijas.length && <div className="notice"><b>No hay mesas cargadas.</b><br />Un dueño o el encargado las crea en Carta y QR → Mesas y QR.</div>}

    <div className={`mesas-layout${mesa ? ' has-sel' : ''}`}>
      <div>
        <section className="sector sector-barra" aria-label="Barra">
          <div className="sector-cab"><span className="sector-ico" aria-hidden="true">🍺</span><h2>Barra</h2>
            <span className="sector-n">{sueltas.length ? `${sueltas.length} ${sueltas.length === 1 ? 'cuenta' : 'cuentas'}` : 'nadie todavía'}</span>
            <span className="grow" /><button className="btn sm" onClick={() => setVentana('cuenta')} data-ayuda="sin-mesa">＋ Cuenta en la barra</button></div>
          {sueltas.length ? <div className="grid-mesas sueltas">{sueltas.map((m) => tarjeta(m))}</div>
            : <p className="sector-vacio">Los que están en la barra (parados o sentados), para llevar y delivery. Se abren con “＋ Cuenta en la barra”.</p>}
        </section>
        {(['adentro', 'afuera'] as const).map((s) => { const ms = fijas.filter((m) => sectorDe(m) === s), gs = guardadas.filter((m) => sectorDe(m) === s); if (!ms.length && !gs.length) return null
          const oc = ms.filter((m) => m.estado !== 'libre').length
          return <section key={s} className={`sector sector-${s}`} aria-label={s === 'adentro' ? 'Mesas de adentro' : 'Mesas de afuera'}>
            <div className="sector-cab"><span className="sector-ico" aria-hidden="true">{s === 'adentro' ? '🏠' : '☀️'}</span><h2>{s === 'adentro' ? 'Adentro' : 'Afuera'}</h2>
              <span className="sector-n">{oc} de {ms.length} ocupadas</span></div>
            {ms.length > 0 && <div className="plano-barra">
              <div className="chips"><button className="chip" aria-pressed={vistas[s] === 'plano'} onClick={() => cambiarVista(s, 'plano')}>🗺️ Plano</button><button className="chip" aria-pressed={vistas[s] === 'tarjetas'} onClick={() => cambiarVista(s, 'tarjetas')}>▦ Tarjetas</button></div>
              {gestion && vistas[s] === 'plano' && (acomodar === s ? <button className="btn sm pri" id={`pl-listo-${s}`} onClick={() => setAcomodar(null)}>Listo, quedó así</button>
                : <button className="btn sm ghost" id={`pl-acomodar-${s}`} onClick={() => empezarAcomodar(s, ms)}>✋ Acomodar mesas</button>)}
            </div>}
            {acomodar === s && vistas[s] === 'plano' && <p className="plano-ayuda">Arrastrá cada mesa a su lugar. Tocala para cambiarle la forma o pasarla {s === 'afuera' ? 'adentro' : 'afuera'}. Se guarda solo.</p>}
            {ms.length > 0 ? (vistas[s] === 'plano'
                ? <PlanoSalon sector={s} mesas={ms} sel={sel} onSel={(id) => { const m = ms.find((x) => x.id === id); setSel(m?.junta_con ?? (sel === id ? null : id)) }} info={infoPlano} acomodar={acomodar === s} onMover={mover} onPasar={pasarDeLado} />
                : <div className="grid-mesas" data-ayuda={s === 'adentro' ? 'mesas' : undefined}>{ms.map((m) => tarjeta(m))}</div>)
              : <p className="sector-vacio">Hoy no hay mesas habilitadas acá.</p>}
            {gs.length > 0 && <div className="guardadas"><span className="muted">Guardadas:</span>{gs.map((m) => <button key={m.id} className="chip" disabled={ocupado} title={`Habilitar la mesa ${m.numero} para hoy`} onClick={() => habilitar(m, true)}>＋ Mesa {m.numero}</button>)}
              <small className="muted">Tocá una para habilitarla hoy.</small></div>}
          </section> })}
        {gestion && fijas.length > 0 && !fijas.some((m) => sectorDe(m) === 'afuera') && <p className="muted" style={{ fontSize: 13, margin: '-4px 0 10px' }}>¿Hay mesas afuera? Marcalas en <Link to="/carta/mesas">Carta y QR → Mesas y QR</Link> y aparecen en su propio bloque.</p>}
        <div className="circuito" aria-label="El circuito de la mesa">{CIRCUITO.map((c, i) => <span key={c} className={`etapa-${i + 1}`}><b>{i + 1}</b>{c}</span>)}</div>
      </div>

      {mesa && <div className="side-fondo" aria-hidden="true" onClick={() => setSel(null)} />}
      {mesa && <aside className="panel side" data-ayuda="panel-mesa">
        <div className="fila"><div className="grow"><div className="label">{mesa.temporal ? ({ llevar: 'Para llevar', delivery: 'Delivery', barra: 'Barra', aparte: 'Cuenta aparte', mesa: 'Mesa' } as const)[mesa.tipo] : 'Mesa'}</div><h2>{mesa.temporal ? mesa.nombre : mesa.numero}{juntasDe(mesa.id).length > 0 && <span className="juntas-h"> + {juntasDe(mesa.id).map((x) => x.numero).join(' + ')}</span>}</h2></div><button className="btn sm ghost" onClick={() => setSel(null)}>Cerrar</button></div>
        {mesa.estado !== 'libre' ? <dl className="kv">
          <dt>Estado</dt><dd>{(() => { const e = etapa(mesa, deMesa(mesa.id)); return e ? <><Pill tono={e.n === 4 ? 'ok' : e.n === 6 ? 'acc' : e.n === 2 || e.n === 3 ? 'warn' : ''}>{e.n} · {e.txt}</Pill>{e.donde && <small className="muted"> {e.donde}</small>}</> : <Pill>Ocupada</Pill> })()}</dd>
          <dt>Abierta</dt><dd className="mono">{hhmm(mesa.abierta!)} · {duracion(minutosDesde(mesa.abierta!))}</dd>
          {mesa.telefono ? <><dt>Teléfono</dt><dd><a href={`https://wa.me/549${mesa.telefono.replace(/^0/, '')}`} target="_blank" rel="noreferrer">{mesa.telefono}</a></dd></> : null}
          {mesa.direccion ? <><dt>Dirección</dt><dd>{mesa.direccion}</dd></> : null}
          {(!mesa.temporal || mesa.comensales) ? <><dt>Comensales</dt><dd><span className="mono">{mesa.comensales ?? '—'}</span> <button className="btn sm ghost" id="m-comensales" onClick={() => setVentana({ tipo: 'comensales', mesa })}>Cambiar</button></dd></> : null}
          {mesa.mozo_id && nombres.get(mesa.mozo_id) ? <><dt>Mozo</dt><dd>{nombres.get(mesa.mozo_id)}</dd></> : null}
        </dl> : <p className="muted" style={{ margin: '8px 0 12px' }}>Mesa libre.</p>}
        {juntasDe(mesa.id).length > 0 && <div className="juntas-panel"><span className="grow">🔗 Juntas con esta: {juntasDe(mesa.id).map((x) => <button key={x.id} className="chip" title={`Separar la mesa ${x.numero}`} disabled={ocupado} onClick={() => accion(() => rpc('separar_mesa', { p_mesa: x.id }), `Mesa ${x.numero} separada`)}>Mesa {x.numero} ✕</button>)}</span>
          <small className="muted">Tocá una para separarla. Al cobrar, se liberan todas.</small></div>}

        {deMesa(mesa.id).map((p) => <div key={p.id} className="comanda">
          <div className="comanda-h">
            <span className="mono muted">{hhmm(p.creado)}</span>
            {p.origen === 'qr' && <Pill>QR</Pill>}
            {!p.confirmado ? <Pill tono="warn">Sin confirmar</Pill> : <>
              {p.est_cocina && <Pill tono={TONO[p.est_cocina]}>Cocina: {ESTADO[p.est_cocina]}</Pill>}
              {p.est_barra && <Pill tono={TONO[p.est_barra]}>Bebidas: {ESTADO[p.est_barra]}</Pill>}
            </>}
          </div>
          <Items items={p.pedido_items ?? []} onItem={p.confirmado ? (i) => setVentana({ tipo: 'item', mesa, item: i as PedidoItem, prep: ((i as PedidoItem).estacion === 'cocina' ? p.est_cocina : p.est_barra) !== 'pendiente' }) : undefined} />
          <div className="fila">
            {!p.confirmado && <button className="btn sm pri" disabled={ocupado} onClick={() => accion(() => rpc('confirmar_pedido', { p_pedido: p.id }), 'Pedido enviado a preparar')}>Confirmar</button>}
            {/* Entregado: aunque cocina o bebidas no lo hayan marcado listo (ej.: la bebida la sirvió el mozo) */}
            {p.confirmado && ([['cocina', p.est_cocina, '🍳 Cocina'], ['barra', p.est_barra, '🍹 Bebidas']] as const).filter(([, e]) => e && e !== 'entregado').map(([est, e, nom]) =>
              <button key={est} className={`btn sm${e === 'listo' ? ' pri' : ''}`} disabled={ocupado} onClick={() => accion(async () => {
                if (e !== 'listo') await rpc('avanzar_comanda', { p_pedido: p.id, p_estacion: est, p_estado: 'listo' })
                await rpc('avanzar_comanda', { p_pedido: p.id, p_estacion: est, p_estado: 'entregado' })
              }, `${nom.slice(3)}: entregado`)}>✓ {nom} entregado</button>)}
            {(!p.confirmado || gestion || ((p.est_cocina ?? 'pendiente') === 'pendiente' && (p.est_barra ?? 'pendiente') === 'pendiente')) &&
              <button className="btn sm ghost danger" disabled={ocupado} onClick={() => accion(() => rpc('anular_pedido', { p_pedido: p.id }), p.confirmado ? 'Pedido anulado' : 'Pedido rechazado')}>{p.confirmado ? 'Anular' : 'Rechazar'}</button>}
          </div>
        </div>)}
        {deMesa(mesa.id).length > 0 && <div className="total-row"><span className="label">Total mesa</span><span className="num">{plata(totalMesa(mesa.id))}</span></div>}
        {eventoDe(mesa) && <div id="m-evento" className="aviso" style={{ marginTop: 6 }}>🎉 Mesa del evento <b>{eventoDe(mesa)!.nombre}</b>: lo que consume sale del saldo (queda <b>{plata(Math.max(0, Number(eventoDe(mesa)!.saldo)))}</b>).</div>}
        {Number(mesa.pagado) > 0 && <div id="m-pagado" className="aviso" style={{ marginTop: 6 }}>Ya pagaron a cuenta <b>{plata(Number(mesa.pagado))}</b> · falta <b>{plata(totalMesa(mesa.id) - Number(mesa.pagado))}</b></div>}

        <div className="actions">
          {mesa.estado === 'libre' ? <><button className="btn pri" onClick={() => setVentana({ tipo: 'abrir', mesa })}>Abrir mesa</button>
            <button className="btn" data-ayuda="juntar" onClick={() => setVentana({ tipo: 'juntar', mesa })}>Juntar con otras mesas</button>
            {gestion && mesa.flexible && !mesa.junta_con && <button className="btn ghost" disabled={ocupado} title="No se usa hoy: deja de aparecer y su QR no anda hasta que la habilites" onClick={async () => { await habilitar(mesa, false); setSel(null) }}>Guardar mesa (no se usa hoy)</button>}</> : <>
            <button className="btn pri" onClick={() => setVentana({ tipo: 'pedido', mesa })}>Agregar pedido</button>
            {mesa.estado !== 'cuenta' && <button className="btn" disabled={ocupado} onClick={() => accion(() => rpc('pedir_cuenta', { p_mesa: mesa.id }), `${etiquetaMesa(mesa)} pidió la cuenta`)}>Pidió la cuenta</button>}
            {deMesa(mesa.id).some((p) => p.confirmado) && <button className="btn" onClick={() => setVentana({ tipo: 'cobrar', mesa })}>Cobrar</button>}
            {deMesa(mesa.id).some((p) => p.confirmado) && <button className="btn" id="m-parte" title="Alguien se va antes y deja una plata: la mesa sigue abierta con lo que falta" onClick={() => setVentana({ tipo: 'cobrar', mesa, parte: true })}>Paga una parte</button>}
            {deMesa(mesa.id).some((p) => p.confirmado) && <button className="btn" id="m-cuenta" title="La cuenta para llevar a la mesa (no es factura)" onClick={() => { try { imprimirCuenta({ local: NOMBRE, mesa: etiquetaMesa(mesa), comensales: mesa.comensales, items: deMesa(mesa.id).filter((p) => p.confirmado).flatMap((p) => p.pedido_items ?? []), pagado: Number(mesa.pagado) || 0 }) } catch (e) { avisar(e instanceof Error ? e.message : String(e)) } }}>🧾 Imprimir cuenta</button>}
            {deMesa(mesa.id).some((p) => p.confirmado) && <button className="btn ghost" onClick={() => setVentana({ tipo: 'separar', mesa })} data-ayuda="separar">Separar o pasar productos</button>}
            {!mesa.temporal && <button className="btn ghost" data-ayuda="juntar" onClick={() => setVentana({ tipo: 'juntar', mesa })}>Juntar con otras mesas</button>}
            {!mesa.temporal && <button className="btn ghost" onClick={() => setVentana({ tipo: 'mover', mesa })}>Pasar a otra mesa</button>}
            {!deMesa(mesa.id).some((p) => p.confirmado) && <button className="btn ghost danger" disabled={ocupado} onClick={async () => { await accion(() => rpc('liberar_mesa', { p_mesa: mesa.id }), 'Mesa liberada'); setSel(null) }}>Liberar mesa</button>}
          </>}
        </div>
      </aside>}
    </div>

    {ventana === 'cuenta' && <AbrirCuenta onCerrar={() => setVentana(null)} onListo={(m) => { recargar(); setSel(m.id); setVentana({ tipo: 'pedido', mesa: m }) }} />}
    {ventana && typeof ventana === 'object' && ventana.tipo === 'item' && <CorregirItem item={ventana.item} enPreparacion={ventana.prep} mesa={ventana.mesa} destinos={destinos(ventana.mesa)} gestion={gestion}
      onCerrar={() => setVentana(null)} onListo={listo} />}
    {ventana && typeof ventana === 'object' && ventana.tipo === 'separar' && <PasarItems mesa={ventana.mesa} destinos={destinos(ventana.mesa)}
      items={deMesa(ventana.mesa.id).filter((p) => p.confirmado).flatMap((p) => p.pedido_items ?? [])} onCerrar={() => setVentana(null)} onListo={listo} />}
    {ventana && typeof ventana === 'object' && ventana.tipo === 'abrir' && <AbrirMesa mesa={ventana.mesa} onCerrar={() => setVentana(null)} onListo={() => { recargar(); setVentana({ tipo: 'pedido', mesa: ventana.mesa }) }} />}
    {ventana && typeof ventana === 'object' && ventana.tipo === 'pedido' && <CargarPedido mesa={ventana.mesa} onCerrar={() => setVentana(null)} onListo={listo} />}
    {ventana && typeof ventana === 'object' && ventana.tipo === 'cobrar' && <Cobrar mesa={ventana.mesa} items={deMesa(ventana.mesa.id).filter((p) => p.confirmado).flatMap((p) => p.pedido_items ?? [])}
      parte={ventana.parte} evento={(() => { const e = eventoDe(ventana.mesa); return e ? { nombre: e.nombre, disponible: Number(e.disponible) } : undefined })()}
      onCerrar={() => setVentana(null)} onListo={() => { setSel(null); listo() }} onParcial={listo} />}
    {ventana && typeof ventana === 'object' && ventana.tipo === 'juntar' && <JuntarMesas mesa={ventana.mesa} mesas={fijas} onCerrar={() => setVentana(null)} onListo={() => { setSel(ventana.mesa.id); listo() }} />}
    {ventana && typeof ventana === 'object' && ventana.tipo === 'comensales' && <CambiarComensales mesa={ventana.mesa} onCerrar={() => setVentana(null)} onListo={listo} />}
    {sentar && <Sentar r={sentar} mesas={fijas} onCerrar={() => setSentar(null)} onListo={() => { setSentar(null); recargar() }} />}
    {ventana && typeof ventana === 'object' && ventana.tipo === 'mover' && <MoverMesa mesa={ventana.mesa} mesas={mesas} onCerrar={() => setVentana(null)} onListo={() => { setSel(null); listo() }} />}
  </>
}

/** Juntar mesas para un grupo grande: todo se carga y se cobra en la principal */
function JuntarMesas({ mesa, mesas, onCerrar, onListo }: { mesa: Mesa; mesas: Mesa[]; onCerrar: () => void; onListo: () => void }) {
  const ya = mesas.filter((m) => m.junta_con === mesa.id).map((m) => m.id)
  const candidatas = mesas.filter((m) => m.id !== mesa.id && m.activa && !mesas.some((x) => x.junta_con === m.id) && (m.junta_con == null || m.junta_con === mesa.id))
  const [elegidas, setElegidas] = useState<number[]>([])
  const { correr, ocupado } = useAccion()
  const nums = elegidas.map((id) => mesas.find((m) => m.id === id)?.numero).sort((a, b) => (a ?? 0) - (b ?? 0))
  const conCosas = elegidas.filter((id) => mesas.find((m) => m.id === id)?.estado !== 'libre').length
  // Comensales: se propone la suma de lo que ya tenían las mesas; se puede cambiar
  const sugerido = [mesa.id, ...elegidas].reduce((s, id) => s + (mesas.find((m) => m.id === id)?.comensales ?? 0), 0)
  const [com, setCom] = useState<string | null>(null)
  const comVal = com ?? (sugerido ? String(sugerido) : '')
  const nCom = Math.floor(Number(comVal) || 0)
  return <Modal titulo={`Juntar con la mesa ${mesa.numero}`} onCerrar={onCerrar}
    pie={<><span className="grow muted" style={{ fontSize: 13 }}>{elegidas.length ? `Mesa ${mesa.numero} + ${nums.join(' + ')}` : 'Elegí las mesas'}</span>
      <button className="btn pri" id="jm-ok" disabled={ocupado || !elegidas.length || nCom < 1} onClick={async () => {
        if (await correr(async () => {
          await rpc('juntar_mesas', { p_principal: mesa.id, p_otras: elegidas })
          try { await rpc('cambiar_comensales', { p_mesa: mesa.id, p_comensales: nCom }) }
          catch { throw new Error('Las mesas quedaron juntas, pero no se pudieron guardar los comensales: falta pegar en Supabase la actualización 14-comensales.sql.') }
        }, `Mesas juntas: ${mesa.numero} + ${nums.join(' + ')} · ${nCom} comensales`)) onListo()
      }}>Juntar</button></>}>
    <p style={{ margin: 0 }}>Para un grupo grande. Todo se carga y se cobra en la <b>mesa {mesa.numero}</b>{mesa.estado === 'libre' ? ', que queda abierta' : ''}. El QR de cualquiera de las mesas pide en la {mesa.numero}. Al cobrar, se liberan todas.</p>
    {candidatas.length ? <div className="opts" id="jm-mesas">{candidatas.map((m) => {
      const ok = elegidas.includes(m.id) || ya.includes(m.id)
      return <button key={m.id} className="opt" aria-pressed={ok} disabled={ya.includes(m.id)} onClick={() => setElegidas(ok ? elegidas.filter((x) => x !== m.id) : [...elegidas, m.id])}>
        Mesa {m.numero}{ya.includes(m.id) ? ' · ya junta' : m.estado !== 'libre' ? ' · ocupada' : ''}</button>
    })}</div> : <div className="kempty">No hay otras mesas para juntar.</div>}
    <label className="campo">¿Cuántos son en total?<input id="jm-comensales" type="number" min={1} inputMode="numeric" placeholder="Comensales" value={comVal} onChange={(e) => setCom(e.target.value)} />
      {sugerido > 0 && <small className="muted">Las mesas ya tenían {sugerido}. Si se sumó gente, cambialo.</small>}</label>
    {conCosas > 0 && <div className="notice" style={{ fontSize: 13 }}>Lo que ya está cargado en {conCosas === 1 ? 'la mesa ocupada' : 'las mesas ocupadas'} pasa a la mesa {mesa.numero}.</div>}
  </Modal>
}

/** Corregir cuántos comensales tiene una mesa abierta */
function CambiarComensales({ mesa, onCerrar, onListo }: { mesa: Mesa; onCerrar: () => void; onListo: () => void }) {
  const [com, setCom] = useState(String(mesa.comensales ?? ''))
  const { correr, ocupado } = useAccion()
  const n = Math.floor(Number(com) || 0)
  return <Modal titulo={`Comensales · ${etiquetaMesa(mesa)}`} onCerrar={onCerrar}
    pie={<><span className="grow" /><button className="btn pri" id="cc-ok" disabled={ocupado || n < 1} onClick={async () => {
      if (await correr(() => rpc('cambiar_comensales', { p_mesa: mesa.id, p_comensales: n }), `${etiquetaMesa(mesa)}: ${n} comensales`)) onListo()
    }}>Guardar</button></>}>
    <label className="campo">¿Cuántos son?<input id="cc-comensales" type="number" min={1} inputMode="numeric" value={com} onChange={(e) => setCom(e.target.value)} autoFocus /></label>
  </Modal>
}

/** Prende o pausa los pedidos por QR (con el local lleno los toma la moza en la mesa; la carta y "llamar a la moza" siguen andando) */
function PedidosQR() {
  const q = useConsulta(async () => (await tabla<{ valor: string }[]>(supabase.from('parametros').select('valor').eq('clave', 'qr_pedidos')))[0]?.valor !== 'no')
  useEnVivo(['parametros'], q.recargar, 30)
  const { correr, ocupado } = useAccion()
  if (q.datos == null) return null
  const activo = q.datos
  return <button className={`btn qr-pedidos ${activo ? '' : 'pausado'}`} id="m-qr-pedidos" disabled={ocupado}
    title={activo ? 'Los clientes pueden pedir desde el QR. Tocá para pausarlo (siguen viendo la carta y pueden llamar a la moza).' : 'Los pedidos por QR están en pausa. Tocá para volver a habilitarlos.'}
    onClick={async () => {
      if (activo && !window.confirm('¿Pausar los pedidos por QR?\n\nLos clientes siguen viendo la carta con precios y pueden llamar a la moza y pedir la cuenta, pero no pueden mandar pedidos.')) return
      if (await correr(() => rpc('cambiar_qr_pedidos', { p_activo: !activo }), activo ? 'Pedidos por QR en pausa: se toman en la mesa' : 'Pedidos por QR habilitados')) q.recargar()
    }}>{activo ? '📱 Pedidos por QR: SÍ' : '⏸️ Pedidos por QR: EN PAUSA'}</button>
}

import { useMemo, useState } from 'react'
import { useAuth } from '../auth/AuthProvider'
import { costoPorcion } from '../components/stock'
import { leerParametros, rpc, tabla, useConsulta } from '../lib/datos'
import { supabase } from '../lib/supabase'
import { fecha, hhmm, plata } from '../lib/formato'
import type { Insumo, MedioPago, Mesa, Producto, RecetaItem } from '../lib/tipos'
import { type EstadoFacturacion } from '../lib/factura'
import { Cabeza, Modal, Pill, Vacio, useAccion } from '../components/ui'
import { FacturarTicket } from '../components/facturas'
import { cantItem, etapa, faltaPagar, pagadoPct, tonoEvento, usoPct, useEventos, type Evento, type EventoItem, type TipoConcepto } from '../lib/eventos'

/** Salón → Eventos: el organizador deja una plata, se le asignan mesas y lo que consumen sale de ese saldo. */
export default function Eventos() {
  const { lista, recargar } = useEventos(true)
  const [ventana, setVentana] = useState<null | { t: 'nuevo' } | { t: 'editar' | 'saldo' | 'mesas' | 'paquete'; e: Evento; nuevo?: boolean; monto?: number }>(null)
  const { gestion } = useAuth()
  const [facturar, setFacturar] = useState<{ id: number; total: number } | null>(null)
  const fac = useConsulta(() => rpc<EstadoFacturacion | null>('facturacion_estado').catch(() => null))
  const { correr, ocupado } = useAccion()
  const abiertos = (lista ?? []).filter((e) => e.estado === 'abierto'), cerrados = (lista ?? []).filter((e) => e.estado === 'cerrado')

  async function cerrar(e: Evento) {
    const sobra = Number(e.disponible)
    if (!window.confirm(`¿Cerrar «${e.nombre}»?${sobra > 0 ? `\n\nSobran ${plata(sobra)} del saldo: quedan para el bar.` : ''}\n\nLas mesas tienen que estar cobradas.`)) return
    if (await correr(() => rpc('cerrar_evento', { p_evento: e.id }), 'Evento cerrado')) recargar()
  }

  return <>
    <Cabeza etiqueta="Salón" titulo="Eventos"><button className="btn pri" id="ev-nuevo" onClick={() => setVentana({ t: 'nuevo' })}>＋ Nuevo evento</button></Cabeza>
    <p className="muted" style={{ fontSize: 13, margin: '0 0 12px', maxWidth: '78ch' }}>El organizador deja una plata (se cobra y se factura como cualquier venta). Le asignás las mesas del evento y todo lo que consumen sale de ese saldo cuando las cobrás. Avisa al 80 % y cuando se termina; lo que pase se cobra aparte. Al cerrar, lo que sobra queda para el bar.</p>
    {lista == null ? <p className="cargando">Cargando eventos…</p> : !abiertos.length ? <Vacio>No hay eventos abiertos. Tocá «Nuevo evento» para armar uno.</Vacio>
      : <div className="ev-lista">{abiertos.map((e) => <TarjetaEvento key={e.id} e={e} ocupado={ocupado} gestion={gestion} onPaquete={() => setVentana({ t: 'paquete', e })}
        onSaldo={() => setVentana({ t: 'saldo', e, monto: Number(e.depositado) <= 0 && Number(e.paquete) > 0 ? Math.round(Number(e.paquete) * Number(e.sena_pct) / 100) : Number(e.saldo) < 0 ? -Number(e.saldo) : undefined })} onMesas={() => setVentana({ t: 'mesas', e })} onEditar={() => setVentana({ t: 'editar', e })} onCerrar={() => cerrar(e)} />)}</div>}
    {cerrados.length > 0 && <><h3 style={{ margin: '22px 0 8px' }}>Cerrados (últimos 30 días)</h3>
      <div className="tabla-wrap"><table className="tabla"><thead><tr><th>Evento</th><th>Fecha</th><th className="num">Cargado</th><th className="num">Consumido</th><th className="num">Sobró</th></tr></thead>
        <tbody>{cerrados.map((e) => <tr key={e.id}><td><b>{e.nombre}</b>{e.organizador && <small className="muted"> · {e.organizador}</small>}</td><td>{fecha(e.fecha)}</td>
          <td className="num">{plata(Number(e.depositado))}</td><td className="num">{plata(Number(e.cobrado))}</td><td className="num">{plata(Number(e.sobrante ?? 0))}</td></tr>)}</tbody></table></div></>}
    {ventana?.t === 'nuevo' && <FormEvento onCerrar={() => setVentana(null)} onListo={(id, nombre) => { recargar(); setVentana(null); if (gestion) setTimeout(() => setVentana({ t: 'paquete', e: { id, nombre, items: [] } as unknown as Evento, nuevo: true }), 50) }} />}
    {ventana?.t === 'paquete' && <Paquete e={ventana.e} invitados={(lista ?? []).find((x) => x.id === ventana.e.id)?.invitados ?? ventana.e.invitados ?? null}
      onCerrar={() => setVentana(null)} onListo={() => { recargar(); setVentana(null) }} />}
    {ventana?.t === 'editar' && <FormEvento e={ventana.e} onCerrar={() => setVentana(null)} onListo={() => { recargar(); setVentana(null) }} />}
    {ventana?.t === 'saldo' && <CargarSaldo e={ventana.e} monto={ventana.monto} fac={fac.datos ?? null} onCerrar={() => setVentana(null)}
      onListo={(t, conFactura) => { recargar(); setVentana(null); if (conFactura) setFacturar(t) }} />}
    {ventana?.t === 'mesas' && <MesasEvento e={ventana.e} onCerrar={() => setVentana(null)} onListo={() => { recargar(); setVentana(null) }} />}
    {facturar && <FacturarTicket ticket={facturar.id} total={facturar.total} tope={fac.datos?.tope ?? 10000000} onCerrar={() => setFacturar(null)} onListo={() => recargar()} />}
  </>
}

function TarjetaEvento({ e, ocupado, gestion, onPaquete, onSaldo, onMesas, onEditar, onCerrar }: { e: Evento; ocupado: boolean; gestion: boolean; onPaquete: () => void; onSaldo: () => void; onMesas: () => void; onEditar: () => void; onCerrar: () => void }) {
  const p = usoPct(e), tono = tonoEvento(e), consumido = Number(e.cobrado) + Number(e.abierto) + Number(e.paquete ?? 0)
  return <section className={`panel ev-card ${tono}`} id={`ev-${e.id}`}>
    <div className="fila" style={{ alignItems: 'flex-start' }}>
      <div className="grow">
        <b style={{ fontSize: 19 }}>🎉 {e.nombre}</b> <Pill tono={etapa(e).tono}>{etapa(e).t}</Pill>
        <div className="muted" style={{ fontSize: 13 }}>{[fecha(e.fecha), e.horario, e.invitados ? `${e.invitados} invitados` : null, e.sector].filter(Boolean).join(' · ')}</div>
        {(e.organizador || e.telefono) && <div className="muted" style={{ fontSize: 13 }}>{[e.organizador, e.telefono].filter(Boolean).join(' · ')}</div>}
        {e.nota && <div style={{ fontSize: 13, marginTop: 2 }}>{e.nota}</div>}
      </div>
      <a className="btn sm" href={`/presupuesto-evento/${e.id}`} target="_blank" rel="noreferrer" id={`ev-pdf-${e.id}`}>📄 Presupuesto</a>
      <button className="btn sm ghost" onClick={onEditar}>Ficha</button>
    </div>
    <div className="ev-numeros">
      <div><small>{faltaPagar(e) ? 'Pagaron' : 'Cargado'}</small><b className="mono">{plata(Number(e.depositado))}</b></div>
      <div><small>{faltaPagar(e) ? 'Total del evento' : 'Consumido'}</small><b className="mono">{plata(consumido)}</b></div>
      <div className={tono}><small>{Number(e.saldo) >= 0 ? 'Queda' : 'Falta cobrar'}</small><b className="mono">{plata(Math.abs(Number(e.saldo)))}</b></div>
    </div>
    <div className="ev-barra" role="progressbar" aria-valuenow={p} aria-valuemin={0} aria-valuemax={100} aria-label={faltaPagar(e) ? 'Pagado' : 'Saldo usado'}><span className={tono} style={{ width: `${Math.min(100, faltaPagar(e) ? pagadoPct(e) : p)}%` }} /></div>
    <small className="muted">{faltaPagar(e) ? `${pagadoPct(e)} % pagado · el resto (${plata(-Number(e.saldo))}) se les cobra con «Cargar saldo» antes o el día del evento.` : Number(e.depositado) > 0 ? `${p} % usado${Number(e.abierto) > 0 ? ` · ${plata(Number(e.abierto))} en mesas todavía sin cobrar` : ''}` : 'Todavía no cargaron saldo.'}
      {!faltaPagar(e) && Number(e.saldo) < 0 && Number(e.cobrado) + Number(e.abierto) > 0 && <b style={{ color: 'var(--crit, #b00)' }}> · Lo que pasa del saldo se cobra aparte.</b>}</small>
    <div className="fila" style={{ flexWrap: 'wrap', gap: 6, marginTop: 8 }}>
      <span className="muted" style={{ fontSize: 13 }}>Mesas:</span>
      {e.mesas.length ? e.mesas.map((m) => <Pill key={m.id} tono={m.estado === 'libre' ? '' : 'acc'}>{m.nombre}</Pill>) : <span className="muted" style={{ fontSize: 13 }}>ninguna todavía</span>}
    </div>
    {e.items.length > 0 && <div className="ev-paquete" id={`ev-paq-${e.id}`}>
      <div className="fila"><b className="grow">📦 Presupuesto</b><span className="mono">{plata(Number(e.paquete))}</span></div>
      <small className="muted">{e.items.filter((i) => i.tipo !== 'consumo').map((i) => `${cantItem(i).toLocaleString('es-AR')}${i.tipo === 'persona' ? ' pers.' : i.unidad === 'u.' ? '' : ` ${i.unidad}`} × ${i.nombre}`).join(' · ')}</small>
      {e.items.filter((i) => i.tipo === 'consumo').map((i) => <Consumo key={i.id} i={i} />)}
      {gestion && <small style={{ display: 'block', marginTop: 2 }}>Costo {plata(Number(e.paquete_costo))} · <b>ganancia {plata(Number(e.paquete) - Number(e.paquete_costo))}</b></small>}
    </div>}
    {e.depositos.length > 0 && <small className="muted" style={{ display: 'block', marginTop: 6 }}>Cargas: {e.depositos.map((d) => `${plata(Number(d.total))} (${d.medio}, ${hhmm(d.hora)})`).join(' · ')}</small>}
    <div className="fila" style={{ flexWrap: 'wrap', gap: 8, marginTop: 10 }}>
      <button className="btn pri" onClick={onSaldo}>{Number(e.depositado) <= 0 && Number(e.paquete) > 0 ? `Cobrar seña (${Number(e.sena_pct)} %)` : '＋ Cargar saldo'}</button>
      <button className="btn" onClick={onMesas}>Asignar mesas</button>
      {gestion && <button className="btn" onClick={onPaquete}>{e.items.length ? 'Conceptos' : '📦 Armar presupuesto'}</button>}
      <span className="grow" />
      <button className="btn ghost" disabled={ocupado} onClick={onCerrar}>Cerrar evento</button>
    </div>
  </section>
}

function FormEvento({ e, onCerrar, onListo }: { e?: Evento; onCerrar: () => void; onListo: (id: number, nombre: string) => void }) {
  const par = useConsulta(leerParametros)
  const [f, setF] = useState({ nombre: e?.nombre ?? '', organizador: e?.organizador ?? '', telefono: e?.telefono ?? '', fecha: e?.fecha ?? '', horario: e?.horario ?? '',
    sector: e?.sector ?? 'Salón principal', invitados: e?.invitados ? String(e.invitados) : '', celiacos: e?.celiacos ?? '', vegetarianos: e?.vegetarianos ?? '', show: e?.show ?? '',
    sena_pct: String(e?.sena_pct ?? 30), menu: e?.menu ?? '', condiciones: e?.condiciones ?? '', nota: e?.nota ?? '' })
  const condBase = par.datos?.eventos_condiciones ?? ''
  const { correr, ocupado } = useAccion()
  const set = (k: keyof typeof f) => (ev: React.ChangeEvent<HTMLInputElement | HTMLTextAreaElement>) => setF({ ...f, [k]: ev.target.value })
  async function guardar() {
    let id = e?.id ?? 0
    if (await correr(async () => { id = await rpc<number>('guardar_ficha_evento', { p_evento: e?.id ?? null, p_datos: { ...f, condiciones: f.condiciones || condBase } }) },
      e ? 'Evento guardado' : 'Evento creado')) onListo(id, f.nombre.trim())
  }
  return <Modal titulo={e ? 'Ficha del evento' : 'Nuevo evento'} onCerrar={onCerrar} ancho={760}
    pie={<><span className="grow" /><button className="btn pri" id="ev-guardar" disabled={ocupado || f.nombre.trim().length < 2} onClick={guardar}>{e ? 'Guardar' : 'Crear y armar el presupuesto'}</button></>}>
    <div className="two">
      <label className="campo">Evento / agasajado<input id="ev-nombre" maxLength={60} value={f.nombre} onChange={set('nombre')} placeholder="Ej.: OPSUR - QUIMIGUAY, Cumple de Juan" autoFocus /></label>
      <label className="campo">Invitados<input id="ev-invitados" type="number" min={1} inputMode="numeric" value={f.invitados} onChange={set('invitados')} placeholder="37" /></label>
    </div>
    <div className="two">
      <label className="campo">Fecha del evento<input id="ev-fecha" type="date" value={f.fecha} onChange={set('fecha')} /></label>
      <label className="campo">Horario<input id="ev-horario" maxLength={60} value={f.horario} onChange={set('horario')} placeholder="21 a 3 hs / A confirmar" /></label>
    </div>
    <div className="two">
      <label className="campo">Sector / salón<input id="ev-sector" maxLength={60} value={f.sector} onChange={set('sector')} /></label>
      <label className="campo">Show / música en vivo<input id="ev-show" maxLength={120} value={f.show} onChange={set('show')} placeholder="Opcional" /></label>
    </div>
    <div className="two">
      <label className="campo">Menú celíacos<input id="ev-celiacos" maxLength={60} value={f.celiacos} onChange={set('celiacos')} placeholder="A confirmar / 2" /></label>
      <label className="campo">Menú vegetarianos<input id="ev-vege" maxLength={60} value={f.vegetarianos} onChange={set('vegetarianos')} placeholder="A confirmar / 3" /></label>
    </div>
    <div className="two">
      <label className="campo">Contacto (opcional)<input id="ev-org" maxLength={80} value={f.organizador} onChange={set('organizador')} placeholder="Quién organiza" /></label>
      <label className="campo">Teléfono (opcional)<input id="ev-tel" maxLength={30} inputMode="tel" value={f.telefono} onChange={set('telefono')} /></label>
    </div>
    <label className="campo" style={{ maxWidth: 200 }}>Seña (%)<input id="ev-sena" type="number" min={0} max={100} value={f.sena_pct} onChange={set('sena_pct')} /></label>
    <label className="campo">Propuesta gastronómica (menú)
      <textarea id="ev-menu" rows={8} maxLength={6000} value={f.menu} onChange={set('menu')} placeholder={'RECEPCIÓN DE BIENVENIDA\nEmpanadas de carne\nPapas cheddar\n\nPLATO PRINCIPAL\nCordero patagónico, costillar y vacío'} />
      <small className="muted">Un renglón por plato. Los títulos van en MAYÚSCULAS (o terminan con «:»).</small></label>
    <label className="campo">Condiciones (van al pie del presupuesto)
      <textarea id="ev-cond" rows={5} maxLength={4000} value={f.condiciones || condBase} onChange={set('condiciones')} /></label>
    <label className="campo">Nota interna (no sale en el presupuesto)<input id="ev-nota" maxLength={300} value={f.nota} onChange={set('nota')} /></label>
  </Modal>
}

function CargarSaldo({ e, fac, monto: montoInicial, onCerrar, onListo }: { e: Evento; fac: EstadoFacturacion | null; monto?: number; onCerrar: () => void; onListo: (t: { id: number; total: number }, conFactura: boolean) => void }) {
  const medios = useConsulta(() => tabla<MedioPago[]>(supabase.from('medios_pago').select('*').eq('activo', true).order('orden')))
  const lista = (medios.datos ?? []).filter((m) => m.nombre !== 'Cuenta corriente')
  const [monto, setMonto] = useState(montoInicial ? String(Math.round(montoInicial)) : '')
  const [medio, setMedio] = useState('')
  const [conFactura, setConFactura] = useState<boolean | null>(null)
  const { correr, ocupado } = useAccion()
  const elegido = medio || lista[0]?.nombre || ''
  // En eventos la factura se puede dejar para después (al final se decide cuánto se factura); queda en «Facturas pendientes»
  const electronico = !!lista.find((m) => m.nombre === elegido)?.exige_factura
  const facturar = !!fac?.activa && (conFactura ?? false)
  const n = Math.round(Number(monto) || 0)
  async function cargar() {
    let t: { id: number; total: number } | null = null
    if (await correr(async () => { t = await rpc<{ id: number; total: number }>('cargar_saldo_evento', { p_evento: e.id, p_monto: n, p_medio: elegido }) }, `Saldo cargado: ${plata(n)}`) && t) onListo(t, facturar)
  }
  return <Modal titulo={`Cargar saldo · ${e.nombre}`} onCerrar={onCerrar}
    pie={<><div className="grow"><div className="label">A cobrar</div><div className="mono" style={{ fontWeight: 600, fontSize: 18 }}>{plata(n)}</div></div>
      <button className="btn pri" id="ev-cargar" disabled={ocupado || n <= 0 || !elegido} onClick={cargar}>{facturar ? 'Cobrar y facturar' : 'Cobrar'}</button></>}>
    <label className="campo">¿Cuánto deja el organizador?<input id="ev-monto" type="number" min={1} inputMode="numeric" value={monto} onChange={(x) => setMonto(x.target.value)} placeholder="$" autoFocus /></label>
    <div className="campo">Medio de pago<div className="opts" id="ev-medios">{lista.map((m) => <button key={m.nombre} type="button" className="opt" aria-pressed={elegido === m.nombre} onClick={() => setMedio(m.nombre)}>{m.nombre}</button>)}</div></div>
    {fac?.activa && <div className="campo">Factura ARCA
      <div className="opts" id="ev-factura"><button type="button" className="opt" aria-pressed={!facturar} onClick={() => setConFactura(false)}>Facturar después</button>
        <button type="button" className="opt" aria-pressed={facturar} onClick={() => setConFactura(true)}>Facturar ahora</button></div>
      <small className="muted">{facturar ? 'Después de cobrar te pide los datos de la factura.' : electronico
        ? `Con ${elegido} tiene que llevar factura: queda en «Facturas pendientes» (en Caja) y la hacés cuando termine el evento.`
        : 'Si después hace falta, la hacés desde Caja.'}</small></div>}
    <p className="muted" style={{ fontSize: 13, margin: '8px 0 0' }}>Entra a la caja como una venta. Lo que consuman las mesas del evento sale de este saldo y no se vuelve a cobrar.</p>
  </Modal>
}

function MesasEvento({ e, onCerrar, onListo }: { e: Evento; onCerrar: () => void; onListo: () => void }) {
  const mesas = useConsulta(() => tabla<Mesa[]>(supabase.from('mesas').select('*').eq('activa', true).is('junta_con', null).order('numero')))
  const [sel, setSel] = useState<Set<number>>(() => new Set(e.mesas.map((m) => m.id)))
  const { correr, ocupado } = useAccion()
  const ms = (mesas.datos ?? []).filter((m) => !m.evento_id || m.evento_id === e.id)
  async function guardar() {
    const antes = new Set(e.mesas.map((m) => m.id))
    if (await correr(async () => {
      for (const m of ms) {
        if (sel.has(m.id) && !antes.has(m.id)) await rpc('mesa_evento', { p_mesa: m.id, p_evento: e.id })
        if (!sel.has(m.id) && antes.has(m.id)) await rpc('mesa_evento', { p_mesa: m.id, p_evento: null })
      }
    }, 'Mesas del evento guardadas')) onListo()
  }
  return <Modal titulo={`Mesas de ${e.nombre}`} onCerrar={onCerrar}
    pie={<><span className="grow" /><button className="btn pri" id="ev-mesas-guardar" disabled={ocupado} onClick={guardar}>Guardar</button></>}>
    <p className="muted" style={{ marginTop: 0 }}>Tocá las mesas del evento. Lo que consuman sale del saldo al cobrarlas. Las que están en otro evento no aparecen.</p>
    {!mesas.datos ? <p className="cargando">Cargando…</p> : <div className="chips" id="ev-mesas">{ms.map((m) => <button key={m.id} type="button" className="chip" aria-pressed={sel.has(m.id)}
      onClick={() => setSel((s) => { const n = new Set(s); if (n.has(m.id)) n.delete(m.id); else n.add(m.id); return n })}>
      {m.tipo === 'mesa' ? `Mesa ${m.numero}` : m.nombre}{m.estado !== 'libre' ? ' ·' : ''}</button>)}</div>}
  </Modal>
}

/** El paquete del evento: productos de la carta, artículos del stock o cosas nuevas, con lo que le sale al bar y lo que se les cobra */
interface FilaPaq { key: string; id?: number; producto_id: number | null; insumo_id: number | null; nombre: string; unidad: string; nuevo: boolean; concepto?: boolean; tipo: TipoConcepto; cantidad: string; costo: string; precio: string; gasto: boolean }
const UNIDADES = ['u.', 'persona', 'kg', 'L', 'ml', 'g', 'docena', 'hora', 'servicio']
let claves = 0

function Paquete({ e, invitados, onCerrar, onListo }: { e: Evento; invitados: number | null; onCerrar: () => void; onListo: (precio: number) => void }) {
  const base = useConsulta(async () => {
    const [prods, ins, rec] = await Promise.all([
      tabla<Producto[]>(supabase.from('productos').select('*').eq('activo', true).order('nombre')),
      tabla<Insumo[]>(supabase.from('insumos').select('*').eq('activo', true).order('nombre')),
      tabla<RecetaItem[]>(supabase.from('receta_items').select('*')),
    ])
    return { prods, ins, rec }
  })
  const [filas, setFilas] = useState<FilaPaq[]>(() => (e.items ?? []).map((i: EventoItem) => ({ key: `k${claves++}`, id: i.id, producto_id: i.producto_id, insumo_id: i.insumo_id, nombre: i.nombre, unidad: i.unidad,
    nuevo: false, concepto: !i.producto_id && !i.insumo_id, tipo: i.tipo ?? 'fijo', cantidad: String(Number(i.cantidad)), costo: String(Number(i.costo_unit)), precio: String(Number(i.precio_unit)), gasto: i.gasto })))
  const { correr, ocupado } = useAccion()
  const costoProd = useMemo(() => (id: number) => { const r = (base.datos?.rec ?? []).filter((x) => x.producto_id === id); return r.length ? Math.round(costoPorcion(r, base.datos!.ins)) : 0 }, [base.datos])
  const set = (k: string, c: Partial<FilaPaq>) => setFilas((fs) => fs.map((f) => f.key === k ? { ...f, ...c } : f))
  function agregar(v: string) {
    if (!v || !base.datos) return
    if (v === 'concepto') { setFilas((fs) => [...fs, { key: `k${claves++}`, producto_id: null, insumo_id: null, nombre: '', unidad: 'persona', nuevo: false, concepto: true, tipo: invitados ? 'persona' : 'fijo', cantidad: String(invitados ?? 1), costo: '', precio: '', gasto: false }]); return }
    if (v === 'nuevo') { setFilas((fs) => [...fs, { key: `k${claves++}`, producto_id: null, insumo_id: null, nombre: '', unidad: 'u.', nuevo: true, tipo: 'fijo', cantidad: '1', costo: '', precio: '', gasto: true }]); return }
    const id = Number(v.slice(1))
    if (v[0] === 'p') { const p = base.datos.prods.find((x) => x.id === id)!; setFilas((fs) => [...fs, { key: `k${claves++}`, producto_id: id, insumo_id: null, nombre: p.nombre, unidad: 'u.', nuevo: false, tipo: 'fijo', cantidad: '1', costo: String(costoProd(id)), precio: String(Number(p.precio)), gasto: false }]) }
    else { const i = base.datos.ins.find((x) => x.id === id)!; setFilas((fs) => [...fs, { key: `k${claves++}`, producto_id: null, insumo_id: id, nombre: i.nombre, unidad: i.unidad, nuevo: false, tipo: 'fijo', cantidad: '1', costo: String(Math.round(Number(i.costo) * 100) / 100), precio: '', gasto: false }]) }
  }
  const n = (x: string) => Number(String(x).replace(',', '.')) || 0
  const cant = (f: FilaPaq) => f.tipo === 'persona' && invitados ? invitados : n(f.cantidad)
  const totC = filas.reduce((s, f) => s + cant(f) * n(f.costo), 0), totP = filas.reduce((s, f) => s + cant(f) * n(f.precio), 0)
  const mal = filas.some((f) => !(cant(f) > 0) || ((f.nuevo || f.concepto) && f.nombre.trim().length < 2))
  async function guardar() {
    const items = filas.map((f, k) => ({ id: f.id ?? null, tipo: f.tipo, orden: k, producto_id: f.producto_id, insumo_id: f.insumo_id, nuevo: f.nuevo ? { nombre: f.nombre.trim(), unidad: f.unidad } : null, concepto: !!f.concepto, nombre: f.nombre.trim(), unidad: f.unidad,
      cantidad: cant(f), costo_unit: n(f.costo), precio_unit: n(f.precio), gasto: f.gasto }))
    if (await correr(() => rpc('guardar_paquete_evento', { p_evento: e.id, p_items: items }), 'Paquete guardado')) onListo(totP)
  }
  return <Modal titulo={`Paquete · ${e.nombre}`} onCerrar={onCerrar} ancho={880}
    pie={<><div className="grow ev-paq-tot"><span>Les sale <b className="mono">{plata(totP)}</b></span><span className="muted">Me sale <b className="mono">{plata(totC)}</b></span>
      <span className={totP - totC >= 0 ? '' : 'crit'}>Gano <b className="mono">{plata(totP - totC)}</b></span></div>
      <button className="btn pri" id="paq-guardar" disabled={ocupado || mal} onClick={guardar}>Guardar</button></>}>
    <p className="muted" style={{ marginTop: 0, fontSize: 13 }}>Los conceptos del presupuesto. <b>Por persona</b> se multiplica por los invitados ({invitados ?? 'cargalos en la ficha'}); <b>a consumo</b> se cobra lo que se consuma de verdad (se cuenta durante el evento con + y −). El total sale del saldo; lo que pidan aparte en las mesas se cobra aparte. Marcá <b>Gasto</b> en lo que compraste para el evento: queda en Gastos → Por pagar. Los artículos nuevos quedan guardados en Stock. Al cerrar el evento se descuenta el stock.</p>
    {!base.datos ? <p className="cargando">Cargando…</p> : <>
      <select id="paq-agregar" value="" onChange={(x) => agregar(x.target.value)} style={{ marginBottom: 10, maxWidth: 420 }}>
        <option value="">＋ Agregar…</option>
        <option value="concepto">📝 Concepto del presupuesto (sin stock): recepción, plato principal…</option>
        <option value="nuevo">✏️ Artículo nuevo (queda en Stock)</option>
        <optgroup label="Productos de la carta">{base.datos.prods.map((p) => <option key={p.id} value={`p${p.id}`}>{p.nombre} · {plata(p.precio)}</option>)}</optgroup>
        <optgroup label="Artículos del stock">{base.datos.ins.map((i) => <option key={i.id} value={`i${i.id}`}>{i.nombre} ({i.unidad})</option>)}</optgroup>
      </select>
      {!filas.length ? <Vacio>Todavía no hay nada en el paquete.</Vacio> : <div className="tabla-wrap"><table className="tabla ev-paq">
        <thead><tr><th>Qué</th><th>Cómo se cobra</th><th className="num">Cantidad</th><th className="num">Me sale c/u</th><th className="num">Les sale c/u</th><th className="num">Total</th><th>Gasto</th><th /></tr></thead>
        <tbody>{filas.map((f) => <tr key={f.key}>
          <td>{f.nuevo || f.concepto ? <div className="fila" style={{ gap: 4 }}><input aria-label={f.concepto ? 'Concepto' : 'Nombre del artículo nuevo'} placeholder={f.concepto ? 'Ej.: Recepción de bienvenida' : 'Ej.: Torta, DJ, globos'} maxLength={80} value={f.nombre} onChange={(x) => set(f.key, { nombre: x.target.value })} style={{ minWidth: 140 }} />
              <select aria-label="Unidad" value={f.unidad} onChange={(x) => set(f.key, { unidad: x.target.value })}>{UNIDADES.map((u) => <option key={u}>{u}</option>)}</select></div>
            : <><b>{f.nombre}</b><small className="muted"> {f.producto_id ? '· carta' : `· stock (${f.unidad})`}</small></>}</td>
          <td><select aria-label={`Cómo se cobra ${f.nombre}`} value={f.tipo} onChange={(x) => set(f.key, { tipo: x.target.value as TipoConcepto })}>
            <option value="persona" disabled={!invitados}>Por persona</option><option value="fijo">Cantidad fija</option><option value="consumo">A consumo</option></select></td>
          <td className="num">{f.tipo === 'persona' && invitados ? <span className="mono" title="Los invitados (se cambia en la ficha)">{invitados} pers.</span>
            : <input type="number" min={0} step="any" inputMode="decimal" aria-label={`Cantidad de ${f.nombre}`} value={f.cantidad} onChange={(x) => set(f.key, { cantidad: x.target.value })} style={{ width: 80 }} placeholder={f.tipo === 'consumo' ? 'estimado' : ''} />}</td>
          <td className="num"><input type="number" min={0} step="any" inputMode="decimal" aria-label={`Costo de ${f.nombre}`} value={f.costo} onChange={(x) => set(f.key, { costo: x.target.value })} style={{ width: 100 }} placeholder="$" /></td>
          <td className="num"><input type="number" min={0} step="any" inputMode="decimal" aria-label={`Precio de ${f.nombre}`} value={f.precio} onChange={(x) => set(f.key, { precio: x.target.value })} style={{ width: 100 }} placeholder="$" /></td>
          <td className="num mono">{plata(cant(f) * n(f.precio))}<br /><small className="muted">costo {plata(cant(f) * n(f.costo))}</small></td>
          <td><label className="check" title="Cargar el costo como gasto (Gastos → Por pagar)"><input type="checkbox" checked={f.gasto} onChange={(x) => set(f.key, { gasto: x.target.checked })} /> Gasto</label></td>
          <td><button type="button" className="btn sm ghost" aria-label={`Sacar ${f.nombre}`} onClick={() => setFilas((fs) => fs.filter((y) => y.key !== f.key))}>✕</button></td>
        </tr>)}</tbody></table></div>}
    </>}
  </Modal>
}

/** A consumo: lo que se va consumiendo durante el evento (vino, cerveza tirada…) */
function Consumo({ i }: { i: EventoItem }) {
  const [n, setN] = useState<number | null>(i.consumido != null ? Number(i.consumido) : null)
  const { correr, ocupado } = useAccion()
  const sumar = async (d: number) => { let v = 0; if (await correr(async () => { v = await rpc<number>('contar_consumo_evento', { p_item: i.id, p_delta: d }) }, '')) setN(Number(v)) }
  return <div className="fila ev-consumo" style={{ gap: 8, marginTop: 4 }}>
    <span className="grow" style={{ fontSize: 14 }}>🍷 <b>{i.nombre}</b> <small className="muted">a consumo · presupuestado {Number(i.cantidad)}</small></span>
    <span className="stepper"><button type="button" disabled={ocupado || !n} aria-label={`Uno menos de ${i.nombre}`} onClick={() => sumar(-1)}>−</button>
      <span className="num" style={{ minWidth: 34, textAlign: 'center' }}>{n ?? 0}</span>
      <button type="button" disabled={ocupado} aria-label={`Uno más de ${i.nombre}`} onClick={() => sumar(1)}>+</button></span>
  </div>
}

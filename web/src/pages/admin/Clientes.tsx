import { useMemo, useState } from 'react'
import { rpc, tabla, useConsulta } from '../../lib/datos'
import { supabase, mensajeError } from '../../lib/supabase'
import { fechaCorta, hhmm, plata } from '../../lib/formato'
import type { MedioPago } from '../../lib/tipos'
import { SubNavAdmin } from './nav'
import { Cabeza, Modal, Pill, useAccion } from '../../components/ui'
import { CC } from '../../components/clienteCC'

interface Cliente { id: number; nombre: string; telefono: string | null; documento: string | null; notas: string | null; limite: number | null; activo: boolean; saldo: number; ultimo: string | null; prepago?: boolean; aviso?: number | null }
// Prepago con poco saldo: le queda menos del aviso
const pocoSaldo = (c: Cliente) => !!c.prepago && c.activo && -Number(c.saldo) <= Number(c.aviso ?? 0) + 0.5
interface Mov { id: number; tipo: 'consumo' | 'pago' | 'ajuste'; monto: number; ticket_id: number | null; medio: string | null; jornada: string; fecha: string; nota: string | null }

const deuda = (s: number) => (s > 0.5 ? <b className="mono" style={{ color: 'var(--crit)' }}>{plata(s)}</b> : s < -0.5 ? <span className="mono" style={{ color: 'var(--ok)' }}>{plata(-s)} a favor</span> : <span className="muted">al día</span>)

/** Administración → Clientes: los que tienen cuenta corriente, cuánto deben, sus consumos y pagos */
export default function Clientes() {
  const d = useConsulta(async () => {
    const [clientes, medios] = await Promise.all([
      tabla<Cliente[]>(supabase.from('clientes_saldo').select('*').order('nombre')),
      tabla<MedioPago[]>(supabase.from('medios_pago').select('*').eq('activo', true).order('orden')),
    ])
    return { clientes, medios: medios.filter((m) => m.nombre !== CC) }
  })
  const [buscar, setBuscar] = useState('')
  const [soloDeben, setSoloDeben] = useState(false)
  const [verPausados, setVerPausados] = useState(false)
  const [ver, setVer] = useState<number | null>(null)
  const [editar, setEditar] = useState<Cliente | 'nuevo' | null>(null)

  const lista = useMemo(() => (d.datos?.clientes ?? []).filter((c) => (verPausados || c.activo) && (!soloDeben || Number(c.saldo) > 0.5)
    && (!buscar || `${c.nombre} ${c.telefono ?? ''} ${c.documento ?? ''}`.toLowerCase().includes(buscar.toLowerCase()))), [d.datos, buscar, soloDeben, verPausados])

  if (d.error) return <><Cabeza etiqueta="Administración" titulo="Clientes" /><SubNavAdmin />
    <div className="notice"><b>Falta un paso en la base.</b><br />Para las cuentas corrientes hay que pegar en Supabase la actualización <b>19-cuenta-corriente.sql</b>.<br /><small className="muted">{d.error}</small></div></>
  if (!d.datos) return <><SubNavAdmin /><p className="cargando">Cargando clientes…</p></>
  const { clientes, medios } = d.datos
  const totalDeuda = clientes.reduce((s, c) => s + Math.max(0, Number(c.saldo)), 0)
  const deudores = clientes.filter((c) => Number(c.saldo) > 0.5).length
  const sel = clientes.find((c) => c.id === ver)

  return <>
    <Cabeza etiqueta="Administración" titulo="Clientes"><Pill tono={totalDeuda > 0 ? 'warn' : 'ok'}>Te deben {plata(totalDeuda)}{deudores ? ` · ${deudores} cliente${deudores > 1 ? 's' : ''}` : ''}</Pill>
      {clientes.filter(pocoSaldo).length > 0 && <Pill tono="crit">💳 {clientes.filter(pocoSaldo).length} prepago sin saldo o con poco</Pill>}
      <button className="btn pri" id="cl-nuevo" onClick={() => setEditar('nuevo')}>＋ Nuevo cliente</button></Cabeza>
    <SubNavAdmin />
    <p className="muted" style={{ marginTop: 0, fontSize: 14 }}>Los clientes con cuenta corriente. Al cobrar una mesa, elegí el medio <b>Cuenta corriente</b> y el cliente: queda anotado acá. Cuando paga, tocá <b>Anotar pago</b>: la plata entra en la caja o en la cuenta de ese medio.</p>
    <div className="fila" style={{ marginBottom: 10 }}>
      <input id="cl-buscar" placeholder="Buscar por nombre, teléfono o DNI" value={buscar} onChange={(e) => setBuscar(e.target.value)} style={{ maxWidth: 320 }} />
      <label className="check"><input type="checkbox" checked={soloDeben} onChange={(e) => setSoloDeben(e.target.checked)} /> Solo los que deben</label>
      <label className="check"><input type="checkbox" checked={verPausados} onChange={(e) => setVerPausados(e.target.checked)} /> Ver pausados</label>
    </div>
    {!clientes.length ? <div className="panel vacio" style={{ padding: 20 }}>Todavía no hay clientes. Tocá <b>＋ Nuevo cliente</b> para dar de alta el primero.</div>
      : <div className="tbl-wrap"><table id="cl-tabla"><thead><tr><th>Cliente</th><th>Teléfono</th><th className="r">Saldo</th><th className="r">Límite</th><th>Último movimiento</th></tr></thead><tbody>
        {lista.map((c) => <tr key={c.id} className={`clic${c.activo ? '' : ' muted'}`} onClick={() => setVer(c.id)}>
          <td><b>{c.nombre}</b>{!c.activo && <> <Pill>Pausado</Pill></>}{c.prepago && <> <Pill tono={pocoSaldo(c) ? 'crit' : 'acc'}>{pocoSaldo(c) ? (-Number(c.saldo) <= 0.5 ? 'Prepago · sin saldo' : 'Prepago · le queda poco') : 'Prepago'}</Pill></>}{c.documento && <small className="muted"> · {c.documento}</small>}</td>
          <td>{c.telefono || <span className="muted">—</span>}</td>
          <td className="r">{deuda(Number(c.saldo))}</td>
          <td className="r mono">{c.prepago ? <span className="muted">avisa a {plata(Number(c.aviso ?? 0))}</span> : c.limite != null ? plata(Number(c.limite)) : <span className="muted">sin límite</span>}</td>
          <td className="muted">{c.ultimo ? fechaCorta(c.ultimo.slice(0, 10)) : '—'}</td>
        </tr>)}
        {!lista.length && <tr><td colSpan={5} className="muted">Nadie con esos filtros.</td></tr>}
      </tbody></table></div>}
    {sel && <DetalleCliente c={sel} medios={medios} onCerrar={() => setVer(null)} onEditar={() => setEditar(sel)} onCambio={d.recargar} />}
    {editar && <EditarCliente c={editar === 'nuevo' ? null : editar} onCerrar={() => setEditar(null)} onListo={(id) => { setEditar(null); d.recargar(); if (id) setVer(id) }} />}
  </>
}

function DetalleCliente({ c, medios, onCerrar, onEditar, onCambio }: { c: Cliente; medios: MedioPago[]; onCerrar: () => void; onEditar: () => void; onCambio: () => void }) {
  const movs = useConsulta(() => tabla<Mov[]>(supabase.from('cc_movimientos').select('*').eq('cliente_id', c.id).order('fecha', { ascending: false }).limit(200)), [c.id, c.saldo])
  // Qué consumió en cada ticket (y en qué mesa), para que se vea en la lista de movimientos
  const ids = (movs.datos ?? []).map((m) => m.ticket_id).filter(Boolean) as number[]
  const det = useConsulta(async () => {
    if (!ids.length) return new Map<number, { mesa: string; items: string }>()
    const [its, tks] = await Promise.all([
      tabla<{ ticket_id: number; nombre: string; cantidad: number }[]>(supabase.from('ticket_items').select('ticket_id, nombre, cantidad').in('ticket_id', ids).order('id')),
      tabla<{ id: number; mesa_numero: number | null; mesa_nombre: string | null }[]>(supabase.from('tickets').select('id, mesa_numero, mesa_nombre').in('id', ids))])
    const r = new Map<number, { mesa: string; items: string }>()
    for (const t of tks) r.set(t.id, { mesa: t.mesa_nombre || (t.mesa_numero != null ? `Mesa ${t.mesa_numero}` : ''), items: '' })
    for (const i of its) { const x = r.get(i.ticket_id) ?? { mesa: '', items: '' }; x.items += `${x.items ? ', ' : ''}${Number(i.cantidad)}× ${i.nombre}`; r.set(i.ticket_id, x) }
    return r
  }, [ids.join(',')])
  const [accion, setAccion] = useState<null | 'pago' | 'ajuste'>(null)
  const saldo = Number(c.saldo)
  // Saldo después de cada movimiento (la lista viene de lo más nuevo a lo más viejo)
  const filas = useMemo(() => { let s = saldo; return (movs.datos ?? []).map((m) => { const r = { ...m, despues: s }; s -= Number(m.monto); return r }) }, [movs.datos, saldo])
  return <Modal titulo={c.nombre} onCerrar={onCerrar} ancho={640}
    pie={<><button className="btn ghost" onClick={onEditar}>Editar datos</button><button className="btn ghost" onClick={() => setAccion('ajuste')}>Ajuste</button>
      <span className="grow" /><button className="btn pri" id="cl-pago" onClick={() => setAccion('pago')}>Anotar pago</button></>}>
    <div className="cl-cab">
      <div><div className="label">Saldo</div><div style={{ fontSize: 24 }}>{deuda(saldo)}</div></div>
      <div className="muted" style={{ fontSize: 13 }}>{c.telefono && <div>📞 {c.telefono}</div>}{c.documento && <div>DNI/CUIT {c.documento}</div>}
        <div>{c.prepago ? `Prepago · avisa cuando le quedan menos de ${plata(Number(c.aviso ?? 0))}` : c.limite != null ? `Límite ${plata(Number(c.limite))}` : 'Sin límite'}</div></div>
    </div>
    {c.notas && <div className="notice" style={{ fontSize: 13 }}>{c.notas}</div>}
    {accion === 'pago' && <AnotarPago c={c} medios={medios} onCerrar={() => setAccion(null)} onListo={() => { setAccion(null); onCambio() }} />}
    {accion === 'ajuste' && <Ajuste c={c} onCerrar={() => setAccion(null)} onListo={() => { setAccion(null); onCambio() }} />}
    <div className="label" style={{ marginTop: 6 }}>Movimientos</div>
    {movs.error ? <div className="aviso bad">{movs.error}</div> : !movs.datos ? <p className="muted">Cargando…</p>
      : !filas.length ? <p className="muted">Todavía no tiene movimientos.</p>
      : <div className="tbl-wrap"><table id="cl-movs"><thead><tr><th>Fecha</th><th>Qué</th><th className="r">Monto</th><th className="r">Saldo</th></tr></thead><tbody>
        {filas.map((m) => <tr key={m.id}>
          <td className="muted" style={{ whiteSpace: 'nowrap' }}>{fechaCorta(m.jornada)} {hhmm(m.fecha)}</td>
          <td>{m.tipo === 'consumo' ? <>Consumo{m.ticket_id ? <small className="muted"> · {det.datos?.get(m.ticket_id)?.mesa ? `${det.datos.get(m.ticket_id)!.mesa} · ` : ''}ticket N° {m.ticket_id}</small> : null}{m.ticket_id && det.datos?.get(m.ticket_id)?.items ? <div className="cl-items">{det.datos.get(m.ticket_id)!.items}</div> : null}</>
            : m.tipo === 'pago' ? <>Pagó <small className="muted">· {m.medio}</small></> : <>Ajuste</>}{m.nota && <small className="muted"> · {m.nota}</small>}</td>
          <td className="r mono" style={{ color: Number(m.monto) < 0 ? 'var(--ok)' : undefined }}>{Number(m.monto) > 0 ? '+' : '−'}{plata(Math.abs(Number(m.monto)))}</td>
          <td className="r mono muted">{plata(m.despues)}</td>
        </tr>)}
      </tbody></table></div>}
  </Modal>
}

function AnotarPago({ c, medios, onCerrar, onListo }: { c: Cliente; medios: MedioPago[]; onCerrar: () => void; onListo: () => void }) {
  const saldo = Number(c.saldo)
  const [monto, setMonto] = useState(saldo > 0 ? String(Math.round(saldo * 100) / 100) : '')
  const [medio, setMedio] = useState(medios[0]?.nombre ?? '')
  const [nota, setNota] = useState('')
  const { correr, ocupado } = useAccion()
  const n = Number(monto) || 0
  return <Modal titulo={`Pago de ${c.nombre}`} onCerrar={onCerrar}
    pie={<><span className="grow" /><button className="btn pri" id="cp-ok" disabled={ocupado || n <= 0 || !medio} onClick={async () => {
      if (await correr(() => rpc('cc_pago', { p_cliente: c.id, p_monto: n, p_medio: medio, p_nota: nota }), `Pago de ${c.nombre}: ${plata(n)} (${medio})`)) onListo()
    }}>Anotar pago</button></>}>
    <label className="campo">¿Cuánto pagó?<input id="cp-monto" type="number" min={0} inputMode="decimal" value={monto} onChange={(e) => setMonto(e.target.value)} autoFocus />
      {saldo > 0 && <small className="muted">Debe {plata(saldo)}. {n > 0 && (n < saldo - 0.5 ? `Va a quedar debiendo ${plata(saldo - n)}.` : n > saldo + 0.5 ? `Le van a quedar ${plata(n - saldo)} a favor.` : 'Queda al día.')}</small>}</label>
    <div className="campo">¿Con qué pagó?<div className="opts" id="cp-medio">{medios.map((m) => <button key={m.nombre} type="button" className="opt" aria-pressed={medio === m.nombre} onClick={() => setMedio(m.nombre)}>{m.nombre}</button>)}</div>
      <small className="muted">La plata entra en la cuenta de ese medio. El efectivo suma en la caja de hoy.</small>
      {medios.find((m) => m.nombre === medio)?.exige_factura && <div className="notice" id="cp-factura" style={{ marginTop: 6 }}>Con {medio} tiene que haber factura: los consumos de {c.nombre} que no la tengan van a aparecer en la <b>Caja → Facturas pendientes</b> para hacerla a su nombre.</div>}</div>
    <label className="campo">Nota (opcional)<input id="cp-nota" maxLength={200} value={nota} onChange={(e) => setNota(e.target.value)} placeholder="Ej.: pagó la mitad" /></label>
  </Modal>
}

function Ajuste({ c, onCerrar, onListo }: { c: Cliente; onCerrar: () => void; onListo: () => void }) {
  const [signo, setSigno] = useState<1 | -1>(-1)
  const [monto, setMonto] = useState('')
  const [nota, setNota] = useState('')
  const { correr, ocupado } = useAccion()
  const n = Number(monto) || 0
  return <Modal titulo={`Ajuste · ${c.nombre}`} onCerrar={onCerrar}
    pie={<><span className="grow" /><button className="btn pri" id="ca-ok" disabled={ocupado || n <= 0 || nota.trim().length < 3} onClick={async () => {
      if (await correr(() => rpc('cc_ajuste', { p_cliente: c.id, p_monto: signo * n, p_nota: nota }), 'Ajuste anotado')) onListo()
    }}>Guardar ajuste</button></>}>
    <p className="muted" style={{ marginTop: 0, fontSize: 13 }}>Para corregir el saldo sin que entre plata (un error, una deuda vieja, un descuento). Queda en el registro.</p>
    <div className="opts" id="ca-signo">
      <button type="button" className="opt" aria-pressed={signo === -1} onClick={() => setSigno(-1)}>Bajar la deuda</button>
      <button type="button" className="opt" aria-pressed={signo === 1} onClick={() => setSigno(1)}>Sumar a la deuda</button></div>
    <label className="campo">Monto<input id="ca-monto" type="number" min={0} inputMode="decimal" value={monto} onChange={(e) => setMonto(e.target.value)} /></label>
    <label className="campo">Motivo<input id="ca-nota" maxLength={200} value={nota} onChange={(e) => setNota(e.target.value)} placeholder="Ej.: deuda de antes de la app" /></label>
  </Modal>
}

function EditarCliente({ c, onCerrar, onListo }: { c: Cliente | null; onCerrar: () => void; onListo: (id?: number) => void }) {
  const [f, setF] = useState({ nombre: c?.nombre ?? '', telefono: c?.telefono ?? '', documento: c?.documento ?? '', notas: c?.notas ?? '', limite: c?.limite != null ? String(c.limite) : '',
    prepago: !!c?.prepago, aviso: c?.aviso != null ? String(Number(c.aviso)) : '10000' })
  const { correr, ocupado } = useAccion()
  const set = (k: 'nombre' | 'telefono' | 'documento' | 'notas' | 'limite' | 'aviso') => (e: { target: { value: string } }) => setF({ ...f, [k]: e.target.value })
  async function guardar() {
    const fila = { nombre: f.nombre.trim(), telefono: f.telefono.trim() || null, documento: f.documento.trim() || null, notas: f.notas.trim() || null,
      limite: f.prepago ? 0 : f.limite.trim() === '' ? null : Number(f.limite), prepago: f.prepago, aviso: f.prepago ? Math.max(0, Number(f.aviso) || 0) : null }
    let id: number | undefined
    if (await correr(async () => {
      const r = c ? await supabase.from('clientes').update(fila).eq('id', c.id).select('id').single() : await supabase.from('clientes').insert(fila).select('id').single()
      if (r.error) throw new Error(r.error.code === '23505' ? 'Ya hay un cliente con ese nombre.' : mensajeError(r.error))
      id = (r.data as { id: number }).id
    }, c ? 'Cliente guardado' : `Cliente ${fila.nombre} creado`)) onListo(c ? undefined : id)
  }
  async function pausar() {
    if (await correr(async () => { const { error } = await supabase.from('clientes').update({ activo: !c!.activo }).eq('id', c!.id); if (error) throw new Error(mensajeError(error)) }, c!.activo ? 'Cliente pausado' : 'Cliente activo')) onListo()
  }
  return <Modal titulo={c ? `Editar · ${c.nombre}` : 'Nuevo cliente'} onCerrar={onCerrar}
    pie={<>{c && <button className="btn ghost" disabled={ocupado} title={c.activo ? 'No aparece para elegir al cobrar; sus movimientos quedan' : ''} onClick={pausar}>{c.activo ? 'Pausar' : 'Activar'}</button>}
      <span className="grow" /><button className="btn pri" id="ce-ok" disabled={ocupado || f.nombre.trim().length < 2} onClick={guardar}>{c ? 'Guardar' : 'Crear cliente'}</button></>}>
    <label className="campo">Nombre y apellido<input id="ce-nombre" maxLength={80} value={f.nombre} onChange={set('nombre')} autoFocus /></label>
    <div className="two">
      <label className="campo">Teléfono<input id="ce-tel" maxLength={30} inputMode="tel" value={f.telefono} onChange={set('telefono')} /></label>
      <label className="campo">DNI o CUIT (opcional)<input id="ce-doc" maxLength={20} value={f.documento} onChange={set('documento')} /></label>
    </div>
    <label className="check" style={{ alignItems: 'flex-start', gap: 8, margin: '4px 0 10px' }}><input type="checkbox" id="ce-prepago" checked={f.prepago} onChange={(e) => setF({ ...f, prepago: e.target.checked })} />
      <span><b>Paga por adelantado (prepago)</b><br /><small className="muted">Deja plata (con «Anotar pago») y consume de ahí. No puede quedar debiendo: si no le alcanza, el resto se cobra con otro medio.</small></span></label>
    {f.prepago ? <label className="campo">Avisar cuando le queden menos de<input id="ce-aviso" type="number" min={0} inputMode="decimal" value={f.aviso} onChange={set('aviso')} placeholder="$" />
        <small className="muted">Al cobrarle, si le queda menos de esto (o se queda en 0), la app avisa para que le pidan que cargue más.</small></label>
      : <label className="campo">Límite de deuda (opcional)<input id="ce-limite" type="number" min={0} inputMode="decimal" value={f.limite} onChange={set('limite')} placeholder="Sin límite" />
      <small className="muted">Si lo pasaría, la app no deja cargarle más a la cuenta.</small></label>}
    <label className="campo">Notas (opcional)<textarea id="ce-notas" maxLength={300} rows={2} value={f.notas} onChange={set('notas')} placeholder="Ej.: paga a fin de mes" /></label>
  </Modal>
}

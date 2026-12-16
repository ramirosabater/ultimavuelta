import { useEffect, useState } from 'react'
import { COND_IVA, DOC, TIPO_FACTURA, facturarTicket, linkFactura, numeroFactura, type Receptor } from '../lib/factura'
import { invocar, supabase } from '../lib/supabase'
import { plata } from '../lib/formato'
import type { Factura, MedioPago } from '../lib/tipos'
import { rpc, tabla, useConsulta } from '../lib/datos'
import { Modal, Pill, useAccion } from './ui'

/** DNI o CUIT del cliente (opcional, obligatorio desde el tope) */
export function CamposReceptor({ r, set, total, tope }: { r: Receptor; set: (r: Receptor) => void; total: number; tope: number }) {
  const nro = (r.doc_nro ?? '').replace(/\D/g, '')
  const obligatorio = total >= tope
  const [abierto, setAbierto] = useState(obligatorio || !!nro)
  if (!abierto && !obligatorio && !nro && !(r.receptor ?? '').trim()) return <div className="stack" style={{ gap: 4 }}>
    <button type="button" className="btn sm" id="fc-abrir" style={{ alignSelf: 'flex-start' }} onClick={() => setAbierto(true)}>👤 ¿La necesita a su nombre? Cargar nombre y DNI o CUIT</button>
    <small className="muted">Si no se carga nada, sale a <b>Consumidor final</b>.</small></div>
  return <div className="stack" style={{ gap: 8 }}>
    {obligatorio && <div className="aviso warn">Desde {plata(tope)} ARCA pide identificar al cliente: cargá su DNI o CUIT.</div>}
    <div className="two">
      <label className="campo">Nombre o razón social<input id="fc-nombre" maxLength={80} placeholder="Como lo quiere en la factura" value={r.receptor ?? ''} onChange={(e) => set({ ...r, receptor: e.target.value })} autoFocus={!obligatorio} /></label>
      <label className="campo">DNI o CUIT<input id="fc-doc" inputMode="numeric" placeholder={obligatorio ? 'Obligatorio' : 'Opcional'} value={r.doc_nro ?? ''} onChange={(e) => set({ ...r, doc_nro: e.target.value })} /></label>
    </div>
    {!nro && (r.receptor ?? '').trim() && <small className="muted">Con solo el nombre, para ARCA sale a Consumidor final (el nombre se imprime igual). Para una empresa o para presentarla en algún lado, cargá el CUIT.</small>}
    {nro.length === 11 && <label className="campo">Condición frente al IVA del cliente<select id="fc-cond" value={r.cond_iva ?? 5} onChange={(e) => set({ ...r, cond_iva: Number(e.target.value) })}>
      {[5, 6, 1, 4].map((c) => <option key={c} value={c}>{COND_IVA[c]}</option>)}</select>
      <small>Igual sale Factura C (son monotributistas), pero ARCA pide la condición del cliente.</small></label>}
  </div>
}

/** Lo que se ve cuando la factura salió (o no) */
export function ResultadoFactura({ f, error, onReintentar, ocupado }: { f: Factura | null; error: string; onReintentar?: () => void; ocupado?: boolean }) {
  if (f) {
    const link = linkFactura(f.codigo)
    return <div className="stack" style={{ alignItems: 'center', textAlign: 'center' }}>
      <div className="res-estado confirmada" style={{ width: '100%', boxSizing: 'border-box' }}>
        <b>{TIPO_FACTURA[f.tipo]} {numeroFactura(f.punto_venta, f.numero)}</b><span>CAE {f.cae} · {plata(f.total)}{f.ambiente === 'homologacion' ? ' · de prueba, no vale' : ''}</span>
      </div>
      {f.observaciones && <small className="muted">ARCA avisa: {f.observaciones}</small>}
      <div className="fila" style={{ justifyContent: 'center' }}>
        <a className="btn pri" href={`${link}?imprimir=1`} target="_blank" rel="noreferrer">Imprimir</a>
        <a className="btn" href={`https://wa.me/?text=${encodeURIComponent(`Tu factura: ${link}`)}`} target="_blank" rel="noreferrer">Mandar por WhatsApp</a>
        <a className="btn ghost" href={link} target="_blank" rel="noreferrer">Ver</a>
      </div>
    </div>
  }
  return <div className="stack">
    <div className="aviso bad" role="alert">{error}</div>
    <p className="muted" style={{ margin: 0, fontSize: 14 }}>La mesa quedó cobrada igual. La factura queda pendiente en la Caja para hacerla más tarde.</p>
    {onReintentar && <button className="btn pri" disabled={ocupado} onClick={onReintentar}>{ocupado ? 'Probando…' : 'Reintentar la factura'}</button>}
  </div>
}

/** Facturar un ticket ya cobrado (desde la Caja) */
export function FacturarTicket({ ticket, total, tope, inicial, onCerrar, onListo }: { ticket: number; total: number; tope: number; inicial?: Receptor; onCerrar: () => void; onListo: () => void }) {
  const [r, setR] = useState<Receptor>(inicial ?? {})
  const [f, setF] = useState<Factura | null>(null)
  const [error, setError] = useState('')
  const [ocupado, setOcupado] = useState(false)
  async function hacer() {
    setOcupado(true); setError('')
    try { setF(await facturarTicket(ticket, r)); onListo() } catch (e) { setError(e instanceof Error ? e.message : String(e)) } finally { setOcupado(false) }
  }
  return <Modal titulo={f ? 'Factura lista' : `Facturar ${plata(total)}`} onCerrar={onCerrar}
    pie={f ? <><span className="grow" /><button className="btn" onClick={onCerrar}>Listo</button></>
      : <><span className="grow" /><button className="btn pri" disabled={ocupado} onClick={hacer}>{ocupado ? 'Pidiendo a ARCA…' : 'Hacer la factura'}</button></>}>
    {f ? <ResultadoFactura f={f} error="" /> : <>
      <CamposReceptor r={r} set={setR} total={total} tope={tope} />
      {error && <div className="aviso bad" role="alert">{error}</div>}
    </>}
  </Modal>
}

/** Etiqueta de la factura de un ticket para las listas */
export function EstadoFacturaTicket({ fs, sinFactura, onFacturar, onAnular, onSinFactura }: {
  fs: Factura[]; sinFactura?: boolean; onFacturar?: () => void; onAnular?: (f: Factura) => void; onSinFactura?: () => void
}) {
  const viva = fs.find((f) => f.tipo === 11 && f.estado === 'autorizada' && !f.anulada)
  const pendiente = fs.find((f) => f.tipo === 11 && f.estado === 'pendiente')
  if (viva) return <span className="fila" style={{ gap: 4, flexWrap: 'nowrap' }}>
    <a className="mono" href={linkFactura(viva.codigo)} target="_blank" rel="noreferrer" style={{ fontSize: 13 }}>C {numeroFactura(viva.punto_venta, viva.numero)}</a>
    {viva.ambiente === 'homologacion' && <Pill>prueba</Pill>}
    {onAnular && <button className="btn sm ghost danger" title="Hacer nota de crédito" onClick={() => onAnular(viva)}>Anular</button>}
  </span>
  if (sinFactura && !pendiente) return <span className="fila" style={{ gap: 4, flexWrap: 'nowrap' }}>
    <Pill>Sin factura</Pill>{onFacturar && <button className="btn sm ghost" onClick={onFacturar}>Facturar</button>}
  </span>
  return <span className="fila" style={{ gap: 4, flexWrap: 'nowrap' }}>
    {pendiente ? <Pill tono="warn">Pendiente</Pill> : fs.some((f) => f.anulada) ? <Pill>Anulada</Pill> : <Pill tono="crit">Falta factura</Pill>}
    {onFacturar && <button className="btn sm" onClick={onFacturar}>{pendiente ? 'Reintentar' : 'Facturar'}</button>}
    {onSinFactura && !pendiente && <button className="btn sm ghost" title="Marcarla como venta sin factura" onClick={onSinFactura}>No facturar</button>}
  </span>
}

const MOTIVOS_NC = ['Error en los datos del cliente', 'Se cobró de más', 'Devolución', 'Se facturó por error']

/** Nota de crédito de una factura: por todo lo que queda o por una parte, con motivo */
export function NotaCredito({ f, hechas: dadas, onCerrar, onListo }: { f: Factura; hechas?: number; onCerrar: () => void; onListo: () => void }) {
  // Lo que ya tiene en notas de crédito (si no vino, se busca)
  const [cargadas, setCargadas] = useState<number | null>(null)
  useEffect(() => {
    if (dadas != null) return
    supabase.from('facturas').select('total').eq('asociada_id', f.id).eq('tipo', 13).eq('estado', 'autorizada')
      .then(({ data }) => setCargadas(((data ?? []) as { total: number }[]).reduce((t, x) => t + Number(x.total), 0)))
  }, [dadas, f.id])
  const hechas = dadas ?? cargadas ?? 0
  const resto = Math.round((Number(f.total) - hechas) * 100) / 100
  const [parte, setParte] = useState(false)
  const [monto, setMonto] = useState('')
  const [motivo, setMotivo] = useState('')
  const [hecha, setHecha] = useState<Factura | null>(null)
  const [error, setError] = useState('')
  const [ocupado, setOcupado] = useState(false)
  const m = parte ? Number(monto) || 0 : resto
  const valido = m > 0 && m <= resto + 0.001 && motivo.trim().length >= 3
  async function hacer() {
    setOcupado(true); setError('')
    const r = await invocar<{ factura: Factura }>('arca', { accion: 'anular', factura_id: f.id, monto: parte ? m : undefined, motivo: motivo.trim() })
    setOcupado(false)
    if (r.error) setError(r.error); else { setHecha(r.data!.factura); onListo() }
  }
  const num = `C ${numeroFactura(f.punto_venta, f.numero)}`
  if (hecha || error) return <Modal titulo={`Nota de crédito · ${num}`} onCerrar={onCerrar}>
    {hecha ? <ResultadoFactura f={hecha} error="" /> : <div className="stack">
      <div className="aviso bad" role="alert">{error}</div>
      <p className="muted" style={{ margin: 0, fontSize: 14 }}>{/conexión|caído|lento/i.test(error) ? 'Queda en la Caja, en “Facturas pendientes de ARCA”, para reintentarla cuando ARCA vuelva.' : 'Revisá el motivo del error y probá de nuevo.'}</p>
      <button className="btn pri" disabled={ocupado} onClick={() => { setError(''); hacer() }}>{ocupado ? 'Probando…' : 'Reintentar'}</button></div>}
  </Modal>
  return <Modal titulo={`Nota de crédito · ${num}`} onCerrar={onCerrar}
    pie={<><span className="grow" /><button className="btn pri danger" id="nc-ok" disabled={ocupado || !valido} onClick={hacer}>{ocupado ? 'Pidiendo a ARCA…' : `Hacer nota de crédito por ${plata(m)}`}</button></>}>
    <dl className="kv"><dt>Factura</dt><dd className="mono">{num}{f.ambiente === 'homologacion' && <> <Pill>prueba</Pill></>}</dd>
      <dt>Importe</dt><dd className="mono">{plata(Number(f.total))}</dd>
      {hechas > 0 && <><dt>Ya tiene notas de crédito</dt><dd className="mono">−{plata(hechas)}</dd></>}
      {(f.receptor || f.doc_tipo !== 99) && <><dt>Cliente</dt><dd>{f.receptor || '—'}{f.doc_tipo !== 99 && <small className="muted"> · {DOC[f.doc_tipo]} {f.doc_nro}</small>}</dd></>}</dl>
    <div className="campo">¿Por cuánto?
      <div className="opts" id="nc-tipo">
        <button type="button" className="opt" aria-pressed={!parte} onClick={() => setParte(false)}>Por {hechas > 0 ? 'lo que queda' : 'el total'}<small className="muted" style={{ display: 'block', fontWeight: 400 }}>{plata(resto)} · anula la factura</small></button>
        <button type="button" className="opt" aria-pressed={parte} onClick={() => setParte(true)}>Por una parte<small className="muted" style={{ display: 'block', fontWeight: 400 }}>un plato devuelto, un precio mal cobrado</small></button>
      </div>
      {parte && <input id="nc-monto" type="number" min={0} max={resto} inputMode="decimal" placeholder={`Hasta ${plata(resto)}`} value={monto} onChange={(e) => setMonto(e.target.value)} autoFocus />}
      {parte && m > resto + 0.001 && <small style={{ color: 'var(--crit)' }}>Puede ser de hasta {plata(resto)}.</small>}
    </div>
    <div className="campo">Motivo
      <div className="chips">{MOTIVOS_NC.map((x) => <button key={x} type="button" className="chip" aria-pressed={motivo === x} onClick={() => setMotivo(x)}>{x}</button>)}</div>
      <input id="nc-motivo" maxLength={200} placeholder="O escribilo" value={motivo} onChange={(e) => setMotivo(e.target.value)} />
    </div>
    <small className="muted">{!parte ? 'La factura queda anulada. Si era un error de datos, después se vuelve a facturar el cobro con los datos correctos.' : 'La factura sigue valiendo por el resto.'} La nota de crédito sale impresa con el motivo. No mueve plata: si devolviste dinero, anotalo como gasto de caja.</small>
  </Modal>
}

/** Corregir el medio de pago de un cobro (ej.: el débito no pasó y pagaron en efectivo) */
export function CambiarMedio({ ticket, total, actual, onCerrar, onListo }: { ticket: number; total: number; actual?: string | null; onCerrar: () => void; onListo: () => void }) {
  const medios = useConsulta(() => tabla<MedioPago[]>(supabase.from('medios_pago').select('*').eq('activo', true).order('orden')))
  const [medio, setMedio] = useState('')
  const { correr, ocupado } = useAccion()
  const lista = (medios.datos ?? []).filter((m) => m.nombre !== 'Cuenta corriente')
  return <Modal titulo={`Cambiar medio de pago · Ticket N° ${ticket}`} onCerrar={onCerrar}
    pie={<><span className="grow" /><button className="btn pri" id="cm-guardar" disabled={ocupado || !medio || medio === actual}
      onClick={async () => { if (await correr(() => rpc('cambiar_medio_ticket', { p_ticket: ticket, p_medio: medio }), `Ahora figura como ${medio}`)) onListo() }}>Cambiar</button></>}>
    <p style={{ marginTop: 0 }}>{plata(total)}{actual ? <> cobrado con <b>{actual}</b></> : null}. ¿Con qué pagaron en realidad?</p>
    <div className="opts" id="cm-medios">{lista.map((m) => <button key={m.nombre} type="button" className="opt" aria-pressed={medio === m.nombre} disabled={m.nombre === actual} onClick={() => setMedio(m.nombre)}>{m.nombre}</button>)}</div>
    <p className="muted" style={{ fontSize: 13 }}>La caja se recalcula sola. Si el medio nuevo no lleva factura (por ejemplo, efectivo), sale de «Facturas pendientes».</p>
  </Modal>
}

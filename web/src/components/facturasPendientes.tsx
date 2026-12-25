// Las facturas que no se pudieron hacer (ARCA caído o lento, o rechazadas): para reintentarlas desde la Caja
import { useState } from 'react'
import { rpc, useConsulta } from '../lib/datos'
import { facturarTicket, numeroFactura } from '../lib/factura'
import { invocar } from '../lib/supabase'
import { fechaCorta, hhmm, plata } from '../lib/formato'
import { CambiarMedio, FacturarTicket } from './facturas'
import { Pill, useAccion } from './ui'

interface Pend { medios?: string | null; cliente?: string | null; cliente_doc?: string | null; id: number; tipo?: number; asociada_id?: number; asociada_numero?: number; asociada_pv?: number; motivo?: string | null; ticket_id: number; jornada: string; hora: string; total: number; mesa: string | null; estado: 'pendiente' | 'rechazada' | 'falta' | 'cuenta'; error: string | null }

export function FacturasPendientes({ tope, onCambio }: { tope: number; onCambio: () => void }) {
  const d = useConsulta(() => rpc<Pend[]>('facturas_pendientes').catch(() => [] as Pend[]))
  const [rehacer, setRehacer] = useState<Pend | null>(null)
  const [medio, setMedio] = useState<Pend | null>(null)   // cambiar el medio de pago
  const [progreso, setProgreso] = useState('')
  const [res, setRes] = useState<{ ok: number; mal: string } | null>(null)
  const { correr, ocupado } = useAccion()
  const lista = d.datos ?? []
  if (!lista.length) return null
  const pendientes = lista.filter((p) => p.estado === 'pendiente')
  const faltan = lista.filter((p) => p.estado === 'falta' || p.estado === 'cuenta')
  const listo = () => { d.recargar(); onCambio() }

  // Una factura se vuelve a pedir; una nota de crédito, también (sobre su factura)
  const reintentar = async (p: Pend) => {
    if (p.tipo === 13) { const r = await invocar('arca', { accion: 'anular', factura_id: p.asociada_id }); if (r.error) throw new Error(r.error) }
    else await facturarTicket(p.ticket_id)
  }
  // De a una, en orden; si ARCA sigue sin contestar, se corta (no tiene sentido seguir)
  async function todas() {
    setRes(null); let ok = 0, mal = ''
    for (const [i, p] of pendientes.entries()) {
      setProgreso(`Haciendo ${i + 1} de ${pendientes.length}…`)
      try { await reintentar(p); ok++ } catch (e) { mal = e instanceof Error ? e.message : String(e); if (/conexión|caído|lento|respondió con error/i.test(mal)) break }
    }
    setProgreso(''); setRes({ ok, mal }); listo()
  }

  return <section className="panel fac-pend" id="fac-pend" style={{ marginBottom: 16 }}>
    <div className="fila" style={{ marginBottom: 6 }}>
      <h3 style={{ margin: 0 }}>Facturas pendientes de ARCA</h3><Pill tono="warn">{lista.length}</Pill><span className="grow" />
      {pendientes.length > 1 && <button className="btn sm pri" id="fp-todas" disabled={!!progreso || ocupado} onClick={todas}>{progreso || `Reintentar las ${pendientes.length}`}</button>}
    </div>
    <p className="muted" style={{ margin: '0 0 8px', fontSize: 13 }}>Cobros que tienen que llevar factura y todavía no la tienen{faltan.length ? <> (<b>{faltan.length}</b> {faltan.length === 1 ? 'cobrado' : 'cobrados'} con tarjeta, débito, QR o transferencia sin factura)</> : null}. Las mesas quedaron cobradas; se puede seguir cobrando y facturando mientras tanto.</p>
    {res && <div className={`aviso ${res.mal ? 'warn' : 'ok'}`} style={{ marginBottom: 8 }}>{res.ok ? `Se hicieron ${res.ok}. ` : ''}{res.mal ? `Faltan: ${res.mal}` : 'Listo, no quedan pendientes.'}</div>}
    <div className="rows">{lista.map((p) => <div key={p.id} className="row" style={{ flexWrap: 'wrap' }}>
      <span className="muted mono" style={{ fontSize: 13 }}>{fechaCorta(p.jornada)} {hhmm(p.hora)}</span>
      <span className="grow">{p.tipo === 13 ? <><b>Nota de crédito</b><small className="muted"> de la C {numeroFactura(p.asociada_pv ?? 0, p.asociada_numero ?? 0)}{p.motivo ? ` · ${p.motivo}` : ''}</small></> : <b>Ticket N° {p.ticket_id}</b>}{p.mesa && <small className="muted"> · {p.mesa}</small>}
        {p.estado === 'rechazada' ? <><br /><small style={{ color: 'var(--crit)' }}>ARCA la rechazó: {p.error}</small></>
          : p.estado === 'falta' ? <><br /><small>Cobrado con <b>{p.medios}</b> y sin factura</small></>
          : p.estado === 'cuenta' ? <><br /><small>A cuenta de <b>{p.cliente}</b>, que pagó con {p.medios}: facturalo a su nombre</small></>
          : <> <Pill tono="warn">sin respuesta de ARCA</Pill></>}</span>
      <span className="num mono">{plata(Number(p.total))}</span>
      {p.estado === 'falta' && <button className="btn sm" title="Si se cargó mal (ej.: el débito no pasó y pagaron en efectivo)" onClick={() => setMedio(p)}>Cambiar medio</button>}
      {p.tipo === 11 && p.estado !== 'pendiente' && <button className="btn sm ghost" disabled={ocupado} title="Si la hiciste directo en la página de ARCA (por ejemplo, con otro punto de venta)"
        onClick={() => { const d = window.prompt(`Ticket N° ${p.ticket_id} (${plata(Number(p.total))}): ¿qué comprobante hiciste en ARCA?\nEj.: C 00001-00000012 (lo podés dejar vacío)`, ''); if (d !== null) correr(async () => { await rpc('facturado_por_fuera', { p_ticket: p.ticket_id, p_detalle: d }); listo() }, 'Marcado como facturado por fuera') }}>Ya lo facturé por fuera</button>}
      {p.estado === 'falta' || p.estado === 'cuenta' ? <button className="btn sm pri" onClick={() => setRehacer(p)}>Facturar</button>
        : p.estado === 'pendiente'
        ? <button className="btn sm" disabled={ocupado || !!progreso} onClick={() => correr(async () => { await reintentar(p); listo() }, p.tipo === 13 ? 'Nota de crédito hecha' : `Factura del ticket ${p.ticket_id} hecha`)}>Reintentar</button>
        : <><button className="btn sm" onClick={() => setRehacer(p)}>Corregir y facturar</button>
          <button className="btn sm ghost" disabled={ocupado} title="Marcarla como venta sin factura" onClick={() => correr(async () => { await rpc('ticket_sin_factura', { p_ticket: p.ticket_id, p_valor: true }); listo() }, 'Marcada sin factura')}>No facturar</button></>}
    </div>)}</div>
    {medio && <CambiarMedio ticket={medio.ticket_id} total={Number(medio.total)} actual={medio.medios?.includes(' ') ? null : medio.medios} onCerrar={() => setMedio(null)} onListo={() => { setMedio(null); listo() }} />}
    {rehacer && <FacturarTicket ticket={rehacer.ticket_id} total={Number(rehacer.total)} tope={tope}
      inicial={rehacer.cliente ? { receptor: rehacer.cliente, doc_nro: rehacer.cliente_doc ?? '' } : undefined} onCerrar={() => setRehacer(null)} onListo={() => { setRehacer(null); listo() }} />}
  </section>
}

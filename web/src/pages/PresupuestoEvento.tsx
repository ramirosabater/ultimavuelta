import { useEffect, useState } from 'react'
import { useParams } from 'react-router-dom'
import { leerParametros, rpc } from '../lib/datos'
import { fecha, plata } from '../lib/formato'
import { LOGO, NOMBRE } from '../lib/marca'
import type { Evento } from '../lib/eventos'

/** El presupuesto del evento, listo para imprimir o guardar en PDF (A4) y mandarlo */
export default function PresupuestoEvento() {
  const { id } = useParams()
  const [e, setE] = useState<Evento | null | undefined>(undefined)
  const [par, setPar] = useState<Record<string, string>>({})
  const [err, setErr] = useState('')
  useEffect(() => {
    Promise.all([rpc<Evento[]>('eventos_estado', { p_todos: true }), leerParametros()])
      .then(([l, p]) => { setE(l.find((x) => String(x.id) === id) ?? null); setPar(p) })
      .catch((x) => setErr(x instanceof Error ? x.message : String(x)))
  }, [id])
  useEffect(() => { if (e) document.title = `Presupuesto ${e.nombre}` }, [e])
  if (err) return <p style={{ padding: 20 }}>{err}</p>
  if (e === undefined) return <p style={{ padding: 20 }}>Cargando…</p>
  if (!e) return <p style={{ padding: 20 }}>No encontré ese evento.</p>

  const local = par.nombre_local || NOMBRE
  // El presupuesto muestra lo presupuestado (a consumo: lo estimado, no lo que se lleva consumido)
  const cant = (i: Evento['items'][number]) => Number(i.cantidad)
  const total = e.items.reduce((s, i) => s + cant(i) * Number(i.precio_unit), 0)
  const sena = Math.round(total * (Number(e.sena_pct) || 0) / 100)
  const nv = (x: string | null | undefined) => x?.trim() ? x : 'A confirmar'
  const etiquetaTipo = (t: string) => t === 'persona' ? '' : t === 'consumo' ? ' (a consumo)' : ''
  // El menú: títulos en MAYÚSCULAS o que terminan con ":"; el resto, renglones con viñeta
  const bloques: { titulo: string | null; items: string[] }[] = []
  for (const l0 of (e.menu ?? '').split('\n')) {
    const l = l0.trim().replace(/^[▸•●\-*]\s*/, '')
    if (!l) continue
    const esTitulo = /:$/.test(l) || (l === l.toUpperCase() && /[A-ZÁÉÍÓÚÑ]/.test(l))
    if (esTitulo) bloques.push({ titulo: l.replace(/:$/, ''), items: [] })
    else { if (!bloques.length) bloques.push({ titulo: null, items: [] }); bloques[bloques.length - 1].items.push(l) }
  }
  const condiciones = (e.condiciones || par.eventos_condiciones || '').split('\n').map((l) => l.trim().replace(/^[•\-*]\s*/, '')).filter(Boolean)
  const contacto = [par.reservas_telefono && `${par.reservas_telefono} WhatsApp`, par.direccion && `Dirección: ${par.direccion}`].filter(Boolean).join(' | ')

  return <div className="presu">
    <style>{CSS}</style>
    <div className="presu-barra no-imprimir">
      <button onClick={() => window.print()}>🖨️ Imprimir / Guardar PDF</button>
      <span>En la ventana de impresión elegí <b>«Guardar como PDF»</b> para mandarlo por WhatsApp o mail.</span>
    </div>
    <article className="presu-hoja">
      <div className="presu-cab">
        <img src={LOGO} alt="" />
        <div><div className="presu-marca">{local.toUpperCase()}</div><div className="presu-sub">Resto-bar & Eventos — Clásicos sobre Ruedas</div></div>
      </div>
      <div className="presu-cuadros" aria-hidden="true" />
      <h1>Propuesta de evento</h1>
      <p className="presu-intro">Bienvenidos a {local}, un espacio pensado para la gastronomía artesanal, ambientación vintage de garage & ruta, y atención personalizada para su celebración.</p>

      <h2>1. Ficha del evento</h2>
      <dl className="presu-ficha">
        <div><dt>Evento / Agasajado</dt><dd>{e.nombre}</dd></div><div><dt>Fecha del evento</dt><dd>{fecha(e.fecha)}</dd></div>
        <div><dt>Sector / Salón</dt><dd>{nv(e.sector)}</dd></div><div><dt>Horario</dt><dd>{nv(e.horario)}</dd></div>
        <div><dt>Cantidad de invitados</dt><dd>{e.invitados ? `${e.invitados} personas` : 'A confirmar'}</dd></div><div><dt>Fecha de emisión</dt><dd>{fecha(e.emision ?? e.creado.slice(0, 10))}</dd></div>
        <div><dt>Menú celíacos</dt><dd>{nv(e.celiacos)}</dd></div><div><dt>Menú vegetarianos</dt><dd>{nv(e.vegetarianos)}</dd></div>
        {e.show && <div className="ancho"><dt>Show / Música en vivo</dt><dd>{e.show}</dd></div>}
      </dl>

      <h2>2. Detalle de presupuesto</h2>
      <table className="presu-tabla">
        <thead><tr><th>Concepto</th><th className="r">Valor unit.</th><th className="r">Cant.</th><th className="r">Subtotal</th></tr></thead>
        <tbody>{e.items.map((i) => <tr key={i.id}><td>{i.nombre}{etiquetaTipo(i.tipo)}</td><td className="r">{plata(Number(i.precio_unit))}</td>
          <td className="r">{cant(i).toLocaleString('es-AR')}</td><td className="r">{plata(cant(i) * Number(i.precio_unit))}</td></tr>)}</tbody>
        <tfoot><tr><td colSpan={3}>Total estimado del evento</td><td className="r">{plata(total)}</td></tr>
          {Number(e.sena_pct) > 0 && <tr className="presu-sena"><td colSpan={3}>Seña para reservar la fecha ({Number(e.sena_pct)} %)</td><td className="r">{plata(sena)}</td></tr>}</tfoot>
      </table>

      {bloques.length > 0 && <section className="presu-menu"><h2>3. Propuesta gastronómica — Menú completo</h2>
        {bloques.map((b, k) => <div key={k}>{b.titulo && <h3>▸ {b.titulo}</h3>}<ul>{b.items.map((x, j) => <li key={j}>{x}</li>)}</ul></div>)}</section>}

      {condiciones.length > 0 && <section className="presu-cond"><h2>{bloques.length ? 4 : 3}. Políticas y condiciones — Términos comerciales</h2>
        <ul>{condiciones.map((c, k) => <li key={k}>{c}</li>)}</ul></section>}

      <div className="presu-pie">{local} — Resto-bar & Eventos{contacto ? <><br />Contacto: {contacto}</> : null}</div>
    </article>
  </div>
}

const CSS = `
.presu { background: #e9e3d8; min-height: 100vh; padding: 16px; font-family: system-ui, -apple-system, Segoe UI, Roboto, sans-serif; color: #1d1410; }
.presu-barra { max-width: 210mm; margin: 0 auto 12px; display: flex; flex-wrap: wrap; gap: 10px; align-items: center; font-size: 14px; }
.presu-barra button { font: 700 15px system-ui; padding: 10px 16px; border-radius: 10px; border: 2px solid #1d1410; background: #c62828; color: #fff; cursor: pointer; }
.presu-hoja { max-width: 210mm; margin: 0 auto; background: #fffdf8; padding: 14mm 16mm; box-shadow: 0 4px 24px rgba(0,0,0,.15); }
.presu-cab { display: flex; gap: 14px; align-items: center; background: #1d1410; color: #f6ead2; margin: -14mm -16mm 0; padding: 10mm 16mm 8mm; }
.presu-cab img { width: 70px; height: 70px; border-radius: 50%; }
.presu-marca { font: 900 30px/1 Georgia, serif; letter-spacing: .04em; color: #f6c343; }
.presu-sub { font-size: 13px; letter-spacing: .08em; text-transform: uppercase; opacity: .85; margin-top: 4px; }
.presu-cuadros { height: 10px; margin: 0 -16mm 8mm; background: repeating-conic-gradient(#1d1410 0 25%, #fff 0 50%) 0 0 / 10px 10px; }
.presu h1 { font: 900 22px/1.2 Georgia, serif; text-transform: uppercase; letter-spacing: .06em; color: #c62828; margin: 0 0 6px; }
.presu-intro { margin: 0 0 6mm; font-size: 14px; line-height: 1.5; }
.presu h2 { font: 800 15px/1.2 system-ui; text-transform: uppercase; letter-spacing: .06em; border-bottom: 2px solid #c62828; padding-bottom: 4px; margin: 7mm 0 3mm; }
.presu-ficha { display: grid; grid-template-columns: 1fr 1fr; gap: 6px 18px; margin: 0; }
.presu-ficha div { display: flex; flex-direction: column; border-bottom: 1px dashed #d8cbb4; padding-bottom: 4px; }
.presu-ficha .ancho { grid-column: 1 / -1; }
.presu-ficha dt { font-size: 11px; text-transform: uppercase; letter-spacing: .06em; color: #7a6450; }
.presu-ficha dd { margin: 0; font-weight: 700; font-size: 14px; }
.presu-tabla { width: 100%; border-collapse: collapse; font-size: 13.5px; }
.presu-tabla th { text-align: left; background: #1d1410; color: #f6ead2; padding: 6px 8px; font-size: 11.5px; text-transform: uppercase; letter-spacing: .05em; }
.presu-tabla td { padding: 6px 8px; border-bottom: 1px solid #ece2d0; }
.presu-tabla .r { text-align: right; white-space: nowrap; }
.presu-tabla tfoot td { font-weight: 900; font-size: 16px; border-top: 2px solid #1d1410; border-bottom: 0; padding-top: 8px; }
.presu-tabla tfoot .presu-sena td { font-size: 13.5px; font-weight: 700; color: #c62828; padding-top: 2px; }
.presu-menu h3 { font-size: 13px; margin: 8px 0 2px; text-transform: uppercase; letter-spacing: .05em; color: #c62828; }
.presu-menu ul, .presu-cond ul { margin: 0 0 4px; padding-left: 18px; font-size: 13.5px; line-height: 1.5; }
.presu-cond li { margin: 2px 0; }
.presu-pie { margin-top: 9mm; padding-top: 4mm; border-top: 2px solid #1d1410; text-align: center; font-size: 12.5px; color: #5d4a3a; }
@page { size: A4; margin: 12mm 14mm; }
@media print {
  .presu { background: #fff; padding: 0; }
  .no-imprimir { display: none !important; }
  .presu-hoja { box-shadow: none; max-width: none; padding: 0; }
  .presu-cab { margin: 0; border-radius: 6px; }
  .presu-cuadros { margin: 0 0 6mm; }
  .presu-cab, .presu-tabla th, .presu-cuadros { -webkit-print-color-adjust: exact; print-color-adjust: exact; }
  .presu-tabla tr, .presu-menu div, .presu-cond li { break-inside: avoid; }
  .presu h2, .presu h3 { break-after: avoid; }
}
`

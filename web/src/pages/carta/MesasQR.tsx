import { useEffect, useState } from 'react'
import { Link } from 'react-router-dom'
import { ElegirImpresora, EstiloTiquetera, useImpresora } from '../../lib/impresion'
import QRCode from 'qrcode'
import { leerParametros, rpc, tabla, useConsulta } from '../../lib/datos'
import { supabase } from '../../lib/supabase'
import type { Mesa } from '../../lib/tipos'
import { SubNavCarta } from './Carta'
import { Cabeza, Modal, Pill, useAccion } from '../../components/ui'
import { SECTORES, sectorDe } from '../../lib/mesas'
import { LOGO, NOMBRE } from '../../lib/marca'

export const linkMesa = (token: string) => `${window.location.origin}/m/${token}`

function QR({ texto, tam = 180 }: { texto: string; tam?: number }) {
  const [src, setSrc] = useState('')
  useEffect(() => { QRCode.toDataURL(texto, { width: Math.max(tam * 2, 600), margin: 2, errorCorrectionLevel: 'M' }).then(setSrc).catch(() => setSrc('')) }, [texto, tam])
  return src ? <img src={src} width={tam} height={tam} alt={`QR ${texto}`} /> : <div style={{ width: tam, height: tam }} />
}

export default function MesasQR() {
  const d = useConsulta(async () => {
    const [mesas, p] = await Promise.all([tabla<Mesa[]>(supabase.from('mesas').select('*').eq('temporal', false).order('numero')), leerParametros()])
    return { mesas, local: p.nombre_local || NOMBRE }
  })
  const [ventana, setVentana] = useState<Mesa | null | 'nueva'>(null)
  const [impresora, setImpresora] = useImpresora()
  const [elegidas, setElegidas] = useState<number[]>([])
  const { correr } = useAccion()
  if (d.error) return <div className="aviso bad">{d.error}</div>
  if (!d.datos) return <><SubNavCarta /><p className="cargando">Cargando mesas…</p></>
  const { mesas, local } = d.datos
  const activas = mesas.filter((m) => m.activa || m.flexible)   // las flexibles guardadas conservan su QR
  const cambiar = (m: Mesa, fila: Partial<Mesa>, ok: string) => correr(async () => { const { error } = await supabase.from('mesas').update(fila).eq('id', m.id); if (error) throw new Error(/flexible/.test(error.message) ? 'Falta pegar en Supabase la actualización 16-mesas-flexibles.sql.' : error.message); d.recargar() }, ok)
  const imprimir = elegidas.length ? activas.filter((m) => elegidas.includes(m.id)) : activas

  return <>
    <div className="no-imprimir">
      <Cabeza etiqueta="Carta y QR" titulo="Mesas y QR">
        <ElegirImpresora modo={impresora} onCambio={setImpresora} />
        <button className="btn" onClick={() => window.print()} data-ayuda="imprimir-qr">Imprimir {elegidas.length ? `${elegidas.length} QR` : 'todos los QR'}</button>
        <Link className="btn" to="/carta/qr?tipo=carta">📖 QR de la carta (sin mesa)</Link>
        <Link className="btn" to="/carta/qr">＋ Otros QR</Link>
        <button className="btn pri" onClick={() => setVentana('nueva')}>Nueva mesa</button></Cabeza>
      <SubNavCarta />
      <p className="muted" style={{ fontSize: 13, margin: '0 0 12px', maxWidth: '72ch' }}>Cada mesa tiene su QR: el cliente lo escanea, ve la carta, pide y llama al mozo. Los pedidos del QR esperan que el mozo los confirme. Si un QR se filtra (alguien le sacó foto), generá uno nuevo y el viejo deja de andar. Marcá en cada una si está adentro o afuera (en Mesas se ven en bloques separados) y si es <b>fija</b> (está siempre) o <b>flexible</b> (se habilita las noches que se usa; guardada no aparece en Mesas y su QR no anda, pero lo conserva).</p>
      <div className="qr-grid">
        {mesas.map((m) => { const vive = m.activa || m.flexible; return <div className="panel qr-card" key={m.id} style={m.activa ? undefined : { opacity: m.flexible ? 0.8 : 0.55 }}>
          <label className="check" style={{ justifyContent: 'space-between', width: '100%' }}><b style={{ fontFamily: 'var(--f-display)', fontSize: 22 }}>Mesa {m.numero}</b>
            {vive && <input type="checkbox" aria-label={`Elegir mesa ${m.numero}`} checked={elegidas.includes(m.id)} onChange={(e) => setElegidas(e.target.checked ? [...elegidas, m.id] : elegidas.filter((x) => x !== m.id))} />}</label>
          <div className="chips" role="group" aria-label={`Dónde está la mesa ${m.numero}`}>{SECTORES.map((x) => <button key={x.s} className="chip" aria-pressed={sectorDe(m) === x.s}
            onClick={() => { if (sectorDe(m) !== x.s) cambiar(m, { zona: x.zona }, `Mesa ${m.numero}: ${x.nombre.toLowerCase()}`) }}>{x.s === 'adentro' ? '🏠' : '☀️'} {x.nombre}</button>)}</div>
          <div className="chips" role="group" aria-label={`Tipo de la mesa ${m.numero}`}>
            <button className="chip" aria-pressed={!m.flexible} title="Está siempre" onClick={() => { if (m.flexible) cambiar(m, { flexible: false, activa: true }, `Mesa ${m.numero}: fija`) }}>📌 Fija</button>
            <button className="chip" aria-pressed={!!m.flexible} title="Se habilita las noches que se usa" onClick={() => { if (!m.flexible) cambiar(m, { flexible: true }, `Mesa ${m.numero}: flexible`) }}>🔄 Flexible</button></div>
          {m.flexible && <div className="fila" style={{ justifyContent: 'center', gap: 6 }}>{m.activa ? <><Pill tono="ok">Habilitada hoy</Pill>
              <button className="btn sm ghost" disabled={m.estado !== 'libre'} title={m.estado !== 'libre' ? 'Está ocupada' : 'No se usa hoy'} onClick={() => cambiar(m, { activa: false }, `Mesa ${m.numero} guardada`)}>Guardar</button></>
            : <><Pill>Guardada</Pill><button className="btn sm" onClick={() => cambiar(m, { activa: true }, `Mesa ${m.numero} habilitada`)}>Habilitar hoy</button></>}</div>}
          <div className="muted" style={{ fontSize: 12 }}>{!m.activa && !m.flexible && <Pill>Dada de baja</Pill>} {m.estado !== 'libre' && <Pill tono="acc">{m.estado === 'cuenta' ? 'Pidió la cuenta' : 'Ocupada'}</Pill>}</div>
          {vive && <QR texto={linkMesa(m.token)} tam={140} />}
          <div className="fila" style={{ justifyContent: 'center' }}>
            {m.activa && <a className="btn sm ghost" href={linkMesa(m.token)} target="_blank" rel="noreferrer">Probar</a>}
            <button className="btn sm ghost" onClick={() => setVentana(m)}>Editar</button>
            {vive && <button className="btn sm ghost" onClick={() => { if (window.confirm(`¿Generar un QR nuevo para la mesa ${m.numero}? El impreso deja de andar.`)) correr(async () => { await rpc('nuevo_qr', { p_mesa: m.id }); d.recargar() }, 'QR nuevo generado: imprimilo') }}>QR nuevo</button>}
          </div>
        </div> })}
      </div>
    </div>
    {impresora === 'tiquetera' && <EstiloTiquetera />}
    <div className={`solo-imprimir qr-hojas${impresora === 'tiquetera' ? ' tiquetera' : ''}`}>
      {imprimir.map((m) => <div className="qr-hoja" key={m.id}>
        <img className="qr-logo" src={LOGO} alt="" width={120} height={120} />
        <div className="qr-local">{local}</div>
        <QR texto={linkMesa(m.token)} tam={210} />
        <div className="qr-mesa">Mesa {m.numero}</div>
        <div className="qr-txt">Escaneá para ver la carta, pedir y llamar al mozo</div>
      </div>)}
    </div>
    {ventana && <MesaForm mesa={ventana === 'nueva' ? null : ventana} siguiente={Math.max(0, ...mesas.map((m) => m.numero)) + 1} onCerrar={() => setVentana(null)} onListo={() => { setVentana(null); d.recargar() }} />}
  </>
}

function MesaForm({ mesa, siguiente, onCerrar, onListo }: { mesa: Mesa | null; siguiente: number; onCerrar: () => void; onListo: () => void }) {
  const [numero, setNumero] = useState(String(mesa?.numero ?? siguiente)), [zona, setZona] = useState(SECTORES.find((x) => x.s === sectorDe({ zona: mesa?.zona ?? null }))!.zona)
  const [flexible, setFlexible] = useState(!!mesa?.flexible)
  const { correr, ocupado } = useAccion()
  return <Modal titulo={mesa ? `Mesa ${mesa.numero}` : 'Nueva mesa'} onCerrar={onCerrar}
    pie={<>{mesa && <button className="btn ghost" disabled={ocupado || (mesa.activa && mesa.estado !== 'libre')} onClick={async () => { if (await correr(async () => { const { error } = await supabase.from('mesas').update({ activa: !mesa.activa }).eq('id', mesa.id); if (error) throw new Error(error.message) }, 'Listo')) onListo() }}>{mesa.activa ? (mesa.flexible ? 'Guardar (no se usa hoy)' : 'Dar de baja') : (mesa.flexible ? 'Habilitar hoy' : 'Activar')}</button>}
      <span className="grow" /><button className="btn pri" disabled={ocupado} onClick={async () => {
        const fila: { numero: number; zona: string; flexible?: boolean } = { numero: Math.round(Number(numero)), zona }
        if (flexible || mesa?.flexible) fila.flexible = flexible
        // Cambiarle el número a una mesa que ya existe: su QR impreso pasa a decir el número nuevo
        if (mesa && fila.numero !== mesa.numero && !window.confirm(`¿Cambiar la mesa ${mesa.numero} por ${fila.numero}?\n\nEl QR que está pegado en la mesa ${mesa.numero} va a pasar a decir «Mesa ${fila.numero}» (los clientes que lo escaneen van a pedir para la ${fila.numero}).\n\nSi lo que querés es una mesa nueva, cancelá y tocá «＋ Nueva mesa».`)) return
        if (await correr(async () => { if (!(fila.numero > 0)) throw new Error('Número inválido.'); const { error } = mesa ? await supabase.from('mesas').update(fila).eq('id', mesa.id) : await supabase.from('mesas').insert(fila); if (error) throw new Error(error.code === '23505' ? 'Ya hay una mesa con ese número.' : /flexible/.test(error.message) ? 'Falta pegar en Supabase la actualización 16-mesas-flexibles.sql.' : error.message) }, 'Mesa guardada')) onListo()
      }}>Guardar</button></>}>
    {mesa && <div className="aviso" style={{ marginTop: 0 }}>Estás editando la <b>mesa {mesa.numero}</b>. Si le cambiás el número, su QR impreso pasa a llevar a la mesa nueva. Para agregar otra mesa usá «＋ Nueva mesa».</div>}
    <div className="two"><label className="campo">Número<input id="ms-num" type="number" min={1} inputMode="numeric" value={numero} onChange={(e) => setNumero(e.target.value)} autoFocus={!mesa} /></label>
      <div className="campo">Dónde está<div className="opts" id="ms-zona">{SECTORES.map((x) => <button key={x.s} type="button" className="opt" aria-pressed={zona === x.zona} onClick={() => setZona(x.zona)}>{x.s === 'adentro' ? '🏠' : '☀️'} {x.nombre}</button>)}</div></div></div>
    <div className="campo">Tipo<div className="opts" id="ms-tipo">
      <button type="button" className="opt" aria-pressed={!flexible} onClick={() => setFlexible(false)}>📌 Fija<small className="muted" style={{ display: 'block', fontWeight: 400 }}>está siempre</small></button>
      <button type="button" className="opt" aria-pressed={flexible} onClick={() => setFlexible(true)}>🔄 Flexible<small className="muted" style={{ display: 'block', fontWeight: 400 }}>se habilita las noches que se usa</small></button></div></div>
  </Modal>
}

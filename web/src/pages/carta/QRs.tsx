import { useEffect, useState } from 'react'
import QRCode from 'qrcode'
import { leerParametros, useConsulta } from '../../lib/datos'
import { SubNavCarta } from './Carta'
import { Cabeza } from '../../components/ui'
import { LOGO, NOMBRE } from '../../lib/marca'
import { ElegirImpresora, EstiloTiquetera, useImpresora } from '../../lib/impresion'

/** Carta y QR → Otros QR: un QR para lo que sea (WiFi, reservas, Instagram, WhatsApp, un link o un texto), listo para imprimir */

type Tipo = 'carta' | 'redes' | 'wifi' | 'reservas' | 'instagram' | 'whatsapp' | 'link' | 'texto'
const TIPOS: { v: Tipo; t: string }[] = [
  { v: 'carta', t: '📖 La carta' }, { v: 'redes', t: '📱 Carta para Instagram' }, { v: 'wifi', t: '📶 WiFi' }, { v: 'reservas', t: '📅 Reservas' }, { v: 'instagram', t: '📷 Instagram' },
  { v: 'whatsapp', t: '💬 WhatsApp' }, { v: 'link', t: '🔗 Un link' }, { v: 'texto', t: '✍️ Un texto' },
]
const TAMANOS = [
  { v: 1, t: 'Grande', d: '1 por hoja' }, { v: 2, t: 'Mediano', d: '2 por hoja' },
  { v: 4, t: 'Chico', d: '4 por hoja' }, { v: 8, t: 'Calco', d: '8 por hoja' },
] as const
const TITULO: Record<Tipo, string> = { carta: 'Nuestra carta', redes: 'Mirá nuestra carta', wifi: 'WiFi', reservas: 'Reservá tu mesa', instagram: 'Seguinos', whatsapp: 'Escribinos', link: '', texto: '' }
// En los QR de WiFi hay que escapar \ ; , : "
const escWifi = (s: string) => s.replace(/([\\;,:"])/g, '\\$1')
const soloNumeros = (s: string) => s.replace(/\D/g, '')

function contenido(t: Tipo, f: Record<string, string>) {
  switch (t) {
    case 'wifi': return f.red ? `WIFI:T:${f.clave ? 'WPA' : 'nopass'};S:${escWifi(f.red)};${f.clave ? `P:${escWifi(f.clave)};` : ''};` : ''
    case 'carta': return `${window.location.origin}/ver-carta`
    case 'redes': return `${window.location.origin}/nuestra-carta`
    case 'reservas': return `${window.location.origin}/reservar`
    case 'instagram': { const u = f.usuario.trim().replace(/^@/, '').replace(/^https?:\/\/(www\.)?instagram\.com\//, '').replace(/\/$/, ''); return u ? `https://instagram.com/${u}` : '' }
    case 'whatsapp': { let n = soloNumeros(f.numero); if (!n) return ''; if (!n.startsWith('54')) n = '549' + n.replace(/^0/, ''); return `https://wa.me/${n}${f.mensaje.trim() ? `?text=${encodeURIComponent(f.mensaje.trim())}` : ''}` }
    case 'link': { const u = f.link.trim(); return !u ? '' : /^[a-z]+:/i.test(u) ? u : `https://${u}` }
    case 'texto': return f.texto.trim()
  }
}
function textoDebajo(t: Tipo, f: Record<string, string>) {
  if (t === 'wifi') return f.red ? `Red: ${f.red}${f.clave ? ` · Clave: ${f.clave}` : ''}` : ''
  if (t === 'instagram') return f.usuario ? `@${f.usuario.trim().replace(/^@/, '').replace(/^https?:\/\/(www\.)?instagram\.com\//, '').replace(/\/$/, '')}` : ''
  if (t === 'reservas') return 'Escaneá y elegí día y hora'
  if (t === 'carta') return 'Escaneá, mirá la carta y pedí'
  if (t === 'redes') return 'Escaneá y mirá qué hay y los precios'
  return ''
}

function QRImg({ texto, tam, id }: { texto: string; tam: number; id?: string }) {
  const [src, setSrc] = useState('')
  useEffect(() => {
    if (!texto) { setSrc(''); return }
    QRCode.toDataURL(texto, { width: 1024, margin: 2, errorCorrectionLevel: 'M' }).then(setSrc).catch(() => setSrc(''))
  }, [texto])
  return src ? <img id={id} src={src} width={tam} height={tam} alt="Código QR" style={{ width: tam, height: tam }} /> : <div className="qrx-vacio" style={{ width: tam, height: tam }}>Completá los datos</div>
}

export default function QRs() {
  const p = useConsulta(leerParametros)
  const local = p.datos?.nombre_local || NOMBRE
  const [tipo, setTipo] = useState<Tipo>(() => new URLSearchParams(window.location.search).get('tipo') === 'carta' ? 'carta' : 'wifi')
  const [f, setF] = useState<Record<string, string>>({ red: '', clave: '', usuario: '', numero: '', mensaje: '', link: '', texto: '' })
  const [titulo, setTitulo] = useState<string | null>(null)   // null: el de cada tipo
  const [debajo, setDebajo] = useState<string | null>(null)
  const [tam, setTam] = useState<1 | 2 | 4 | 8>(4)
  const [hojas, setHojas] = useState(1)
  const [impresora, setImpresora] = useImpresora()
  // El WhatsApp del local, si está cargado en Configuración
  useEffect(() => { const w = p.datos?.reservas_telefono; if (w) setF((x) => x.numero ? x : { ...x, numero: w }) }, [p.datos])

  const txt = contenido(tipo, f)
  const tit = titulo ?? TITULO[tipo]
  const deb = debajo ?? textoDebajo(tipo, f)
  const campo = (k: string, etiqueta: string, ph = '', extra: Partial<React.InputHTMLAttributes<HTMLInputElement>> = {}) =>
    <label className="campo">{etiqueta}<input id={`qrx-${k}`} value={f[k]} placeholder={ph} onChange={(e) => setF({ ...f, [k]: e.target.value })} {...extra} /></label>
  const cambiarTipo = (t: Tipo) => { setTipo(t); setTitulo(null); setDebajo(null) }
  const copias = Array.from({ length: (impresora === 'tiquetera' ? 1 : tam) * Math.max(1, Math.min(20, hojas)) })

  function descargar() {
    const img = document.getElementById('qrx-img') as HTMLImageElement | null
    if (!img) return
    const a = document.createElement('a'); a.href = img.src; a.download = `QR ${tit || tipo}.png`; a.click()
  }

  return <>
    <div className="no-imprimir">
      <Cabeza etiqueta="Carta y QR" titulo="Otros QR">
        <button className="btn" id="qrx-descargar" disabled={!txt} onClick={descargar}>Descargar imagen</button>
        <button className="btn pri" id="qrx-imprimir" disabled={!txt} onClick={() => window.print()}>🖨️ Imprimir</button>
      </Cabeza>
      <SubNavCarta />
      <p className="muted" style={{ fontSize: 13, margin: '0 0 12px', maxWidth: '72ch' }}>Un QR para lo que necesites: la clave del WiFi, reservas, Instagram, WhatsApp, un link o un texto. Elegí qué es, completá, mirá cómo queda e imprimí. Los QR de cada mesa están en «Mesas y QR».</p>
      <div className="qrx">
        <section className="panel">
          <div className="chips" id="qrx-tipo" style={{ marginBottom: 12 }}>{TIPOS.map((t) => <button key={t.v} className="chip" aria-pressed={tipo === t.v} onClick={() => cambiarTipo(t.v)}>{t.t}</button>)}</div>
          {tipo === 'wifi' && <div className="two">{campo('red', 'Nombre de la red', 'Ej.: UltimaVuelta')}{campo('clave', 'Clave (vacío si no tiene)', '', { autoComplete: 'off' })}</div>}
          {tipo === 'carta' && <p className="muted" style={{ margin: 0 }}>La carta completa con precios. Se puede pedir: al mandar el pedido eligen su mesa o la barra. Va a: <b>{txt}</b> · <a href="/ver-carta" target="_blank" rel="noreferrer">verla</a></p>}
          {tipo === 'redes' && <p className="muted" style={{ margin: 0 }}>Para Instagram, WhatsApp o la puerta: la carta con precios, <b>sin poder pedir</b> (ni llamar a la moza). Va a: <b>{txt}</b> · <a href="/nuestra-carta" target="_blank" rel="noreferrer">verla</a>. En la historia también podés poner este link con el sticker «Enlace».</p>}
          {tipo === 'reservas' && <p className="muted" style={{ margin: 0 }}>Lleva a la página para reservar mesa: <b>{txt}</b></p>}
          {tipo === 'instagram' && campo('usuario', 'Usuario de Instagram', '@ultimavuelta')}
          {tipo === 'whatsapp' && <>{campo('numero', 'Número (con característica)', '297 4123456', { inputMode: 'tel' })}{campo('mensaje', 'Mensaje que ya aparece escrito (opcional)', 'Hola! Quiero hacer un pedido')}</>}
          {tipo === 'link' && campo('link', 'Dirección', 'ultimavuelta.netlify.app/…', { inputMode: 'url' })}
          {tipo === 'texto' && <label className="campo">Texto<textarea id="qrx-texto" rows={3} value={f.texto} onChange={(e) => setF({ ...f, texto: e.target.value })} /></label>}
          <hr style={{ margin: '14px 0', border: 0, borderTop: '1px dashed var(--line)' }} />
          <div className="two">
            <label className="campo">Título (grande)<input id="qrx-titulo" value={tit} onChange={(e) => setTitulo(e.target.value)} placeholder="Ej.: WiFi" /></label>
            <label className="campo">Texto de abajo<input id="qrx-debajo" value={deb} onChange={(e) => setDebajo(e.target.value)} placeholder="Opcional" /></label>
          </div>
          <div className="campo">Dónde lo imprimís<ElegirImpresora modo={impresora} onCambio={setImpresora} /></div>
          {impresora === 'a4' && <div className="campo">Tamaño
            <div className="opts" id="qrx-tam">{TAMANOS.map((t) => <button key={t.v} type="button" className="opt" aria-pressed={tam === t.v} onClick={() => setTam(t.v)}>{t.t}<small className="muted" style={{ display: 'block', fontWeight: 400 }}>{t.d}</small></button>)}</div>
          </div>}
          <label className="campo" style={{ maxWidth: 200 }}>{impresora === 'tiquetera' ? 'Cuántos' : 'Cuántas hojas'}<input id="qrx-hojas" type="number" min={1} max={20} value={hojas} onChange={(e) => setHojas(Math.max(1, Math.min(20, Number(e.target.value) || 1)))} /></label>
          <p className="muted" style={{ margin: 0, fontSize: 13 }}>Salen {copias.length} {copias.length === 1 ? 'QR' : 'QR iguales'}. Antes de imprimir, probalo con el celu en la vista previa.</p>
        </section>
        <section className="qrx-previa">
          <div className="qr-hoja qrx-tarjeta">
            <img src={LOGO} alt="" width={44} height={44} />
            <div className="qr-local">{local}</div>
            {tit && <div className="qr-mesa">{tit}</div>}
            <QRImg texto={txt} tam={210} id="qrx-img" />
            {deb && <div className="qr-txt">{deb}</div>}
          </div>
        </section>
      </div>
    </div>
    {txt && impresora === 'tiquetera' && <EstiloTiquetera />}
    {txt && <div className={`solo-imprimir qrx-hojas ${impresora === 'tiquetera' ? 'tiquetera' : `t${tam}`}`}>
      {copias.map((_, k) => <div className="qr-hoja" key={k}>
        {(tam <= 4 || impresora === 'tiquetera') && <img src={LOGO} alt="" className="qrx-logo" />}
        <div className="qr-local">{local}</div>
        {tit && <div className="qr-mesa">{tit}</div>}
        <QRImg texto={txt} tam={tam === 1 ? 420 : tam === 2 ? 300 : tam === 4 ? 210 : 130} />
        {deb && <div className="qr-txt">{deb}</div>}
      </div>)}
    </div>}
  </>
}

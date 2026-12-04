// Función "reporte": arma la imagen del resumen de la semana y la manda por mail.
//   La llama la base los lunes a las 9 (pg_cron, con la clave de reporte_token) o un dueño desde la app:
//     { tipo: 'semanal' }  → el de la semana pasada a los destinatarios
//     { tipo: 'prueba' }   → igual, con el asunto "PRUEBA de reporte semanal" y el sello PRUEBA
//     { tipo: 'vista' }    → no manda nada: devuelve la imagen para verla en la app
//   El mail sale de la casilla de Gmail del bar (secretos GMAIL_USUARIO y GMAIL_CLAVE_APP: clave de aplicación de Google).
import { initWasm, Resvg } from 'npm:@resvg/resvg-wasm@2.6.2'
import nodemailer from 'npm:nodemailer@6.9.16'
import { admin, cors, env, json, quienLlama } from '../_compartido/comun.ts'
import { armarSvg, plata, rango, type Reporte } from './imagen.ts'

let listo: Promise<Uint8Array[]> | null = null
/** El conversor a PNG y la letra (Inter): se bajan una vez por arranque */
function preparar() {
  listo ??= (async () => {
    // (REPORTE_WASM y REPORTE_FUENTES solo para las pruebas locales)
    await initWasm(fetch(env('REPORTE_WASM', 'https://cdn.jsdelivr.net/npm/@resvg/resvg-wasm@2.6.2/index_bg.wasm')))
    const fuentes = env('REPORTE_FUENTES') ? env('REPORTE_FUENTES').split(',') : [400, 600, 700, 800].map((w) => `https://cdn.jsdelivr.net/fontsource/fonts/inter@latest/latin-${w}-normal.ttf`)
    return Promise.all(fuentes.map(async (u) => new Uint8Array(await (await fetch(u)).arrayBuffer())))
  })()
  return listo
}
async function aPng(svg: string) {
  const fuentes = await preparar()
  return new Resvg(svg, { font: { fontBuffers: fuentes, defaultFontFamily: 'Inter' }, fitTo: { mode: 'width', value: 1200 } }).render().asPng()
}
const base64 = (b: Uint8Array) => { let s = ''; for (let i = 0; i < b.length; i += 0x8000) s += String.fromCharCode(...b.subarray(i, i + 0x8000)); return btoa(s) }

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors })
  const db = admin()
  // ¿Quién llama? La base (lunes) con su clave, o un dueño
  const clave = req.headers.get('x-reporte')
  if (clave) {
    const { data } = await db.from('reporte_token').select('token').eq('id', 1).maybeSingle()
    if (!data || data.token !== clave) return json({ error: 'Clave incorrecta.' }, 403)
  } else {
    const quien = await quienLlama(req)
    if (!quien || quien.rol !== 'admin') return json({ error: 'Solo un dueño puede mandar el reporte.' }, 403)
  }
  const p = await req.json().catch(() => ({})) as { tipo?: string }
  const tipo = p.tipo === 'prueba' || p.tipo === 'vista' ? p.tipo : 'semanal'

  const { data: r, error } = await db.rpc('reporte_semanal')
  if (error || !r) return json({ error: `No se pudo armar el reporte: ${error?.message}` }, 500)
  const rep = r as Reporte
  let png: Uint8Array
  try { png = await aPng(armarSvg(rep, tipo !== 'semanal')) } catch (e) { return json({ error: `No se pudo dibujar la imagen: ${(e as Error).message}` }, 500) }
  if (tipo === 'vista') return json({ png: base64(png) })

  const { data: cfg } = await db.from('reporte_config').select('destinatarios, activo').eq('id', 1).maybeSingle()
  const para = (cfg?.destinatarios ?? []).filter((x: string) => /\S+@\S+\.\S+/.test(x))
  const anotar = (campos: Record<string, unknown>) => db.from('reporte_config').update(campos).eq('id', 1)
  if (!para.length) return json({ error: 'No hay a quién mandarlo: cargá los mails.' }, 400)
  if (tipo === 'semanal' && !cfg?.activo) return json({ mensaje: 'El reporte semanal está apagado.' })
  const usuario = env('GMAIL_USUARIO'), claveApp = env('GMAIL_CLAVE_APP').replace(/\s/g, '')
  if (!usuario || !claveApp) { await anotar({ ultimo_error: 'Faltan los secretos GMAIL_USUARIO y GMAIL_CLAVE_APP en Supabase.' }); return json({ error: 'Falta configurar la casilla que manda los mails (secretos GMAIL_USUARIO y GMAIL_CLAVE_APP en Supabase).' }, 400) }

  // La imagen queda guardada (para mostrarla adentro del mail)
  const nombre = `${tipo}-${rep.desde}-${Date.now()}.png`
  let url = ''
  const sub = await db.storage.from('reportes').upload(nombre, png, { contentType: 'image/png', upsert: true })
  if (!sub.error) url = db.storage.from('reportes').getPublicUrl(nombre).data.publicUrl

  const semana = rango(rep.desde, rep.hasta)
  const asunto = tipo === 'prueba' ? 'PRUEBA de reporte semanal' : `Reporte semanal ${rep.local} · ${semana}`
  const html = `<div style="font-family:Arial,Helvetica,sans-serif;color:#2a1c0e;max-width:640px">
    ${tipo === 'prueba' ? '<p style="background:#c0392b;color:#fff;padding:8px 12px;border-radius:8px;font-weight:bold">PRUEBA de reporte semanal: así va a llegar todos los lunes a las 9.</p>' : ''}
    <h2 style="margin:0 0 4px">${rep.local} · semana del ${semana}</h2>
    <p style="margin:0 0 12px;color:#7a6650">Vendido: <b>${plata(Number(rep.ventas))}</b> en ${rep.tickets} mesas · Te deben (cuentas corrientes): <b>${plata(Number(rep.cc?.deben ?? 0))}</b></p>
    ${url ? `<img src="${url}" alt="Reporte semanal" width="600" style="width:100%;max-width:600px;border-radius:12px">` : ''}
    <p style="color:#7a6650;font-size:12px">La imagen va también adjunta. Lo manda solo la app de ${rep.local}.</p></div>`
  try {
    const smtp = nodemailer.createTransport({ host: env('SMTP_HOST', 'smtp.gmail.com'), port: Number(env('SMTP_PORT', '465')), secure: env('SMTP_PORT', '465') === '465',
      auth: { user: usuario, pass: claveApp }, tls: env('SMTP_INSEGURO') ? { rejectUnauthorized: false } : undefined })
    await smtp.sendMail({ from: `"${rep.local}" <${usuario}>`, to: para.join(', '), subject: asunto, html,
      attachments: [{ filename: `Reporte ${semana}.png`, content: png, contentType: 'image/png' }] })
  } catch (e) {
    const m = (e as Error).message
    await anotar({ ultimo_error: m })
    return json({ error: /auth|535|534|password|credentials/i.test(m) ? 'Gmail no aceptó la clave: revisá GMAIL_USUARIO y que GMAIL_CLAVE_APP sea una clave de aplicación de Google.' : `No se pudo mandar: ${m}` }, 500)
  }
  await anotar({ ultimo_envio: new Date().toISOString(), ultimo_error: null })
  return json({ mensaje: `Mandado a ${para.join(', ')}.` })
})

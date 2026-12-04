// Versión en un solo archivo para pegar en Supabase → Edge Functions → Deploy a new function → Via Editor (nombre: reporte).
// Se genera con scripts/empaquetar-funciones.py desde supabase/functions/reporte/: si cambia aquello, regenerar este.
// Función "reporte": arma la imagen del resumen de la semana y la manda por mail.
//   La llama la base los lunes a las 9 (pg_cron, con la clave de reporte_token) o un dueño desde la app:
//     { tipo: 'semanal' }  → el de la semana pasada a los destinatarios
//     { tipo: 'prueba' }   → igual, con el asunto "PRUEBA de reporte semanal" y el sello PRUEBA
//     { tipo: 'vista' }    → no manda nada: devuelve la imagen para verla en la app
//   El mail sale de la casilla de Gmail del bar (secretos GMAIL_USUARIO y GMAIL_CLAVE_APP: clave de aplicación de Google).
import { createClient, type SupabaseClient } from 'npm:@supabase/supabase-js@2'
import { initWasm, Resvg } from 'npm:@resvg/resvg-wasm@2.6.2'
import nodemailer from 'npm:nodemailer@6.9.16'

// ---- supabase/functions/_compartido/comun.ts ----
// Utilidades compartidas por las funciones de Supabase de Última Vuelta

const env = (k: string, def = '') => Deno.env.get(k) ?? def

const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
}
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, 'Content-Type': 'application/json' } })

/** Cliente con permisos completos (service role): solo dentro de las funciones, nunca en el navegador */
const admin = (): SupabaseClient =>
  createClient(env('SUPABASE_URL'), env('SUPABASE_SERVICE_ROLE_KEY'), { auth: { persistSession: false } })

/** Cliente que actúa como el usuario que llama: la base aplica sus permisos */
const comoUsuario = (req: Request): SupabaseClient =>
  createClient(env('SUPABASE_URL'), env('SUPABASE_ANON_KEY'), {
    auth: { persistSession: false },
    global: { headers: { Authorization: req.headers.get('Authorization') ?? '' } },
  })

type Rol = 'admin' | 'encargado' | 'mozo' | 'cocina' | 'barra'

/** Quién llama: su perfil activo, o null si no está autorizado */
async function quienLlama(req: Request): Promise<{ id: string; rol: Rol; nombre: string } | null> {
  const token = (req.headers.get('Authorization') ?? '').replace(/^Bearer\s+/i, '')
  if (!token) return null
  const db = admin()
  const { data, error } = await db.auth.getUser(token)
  if (error || !data.user) return null
  const { data: p } = await db.from('perfiles').select('rol, activo, nombre').eq('id', data.user.id).maybeSingle()
  if (!p || !p.activo) return null
  return { id: data.user.id, rol: p.rol as Rol, nombre: p.nombre }
}

const esGestion = (rol: Rol) => rol === 'admin' || rol === 'encargado'
// ---- supabase/functions/reporte/imagen.ts ----
// Arma la imagen del reporte semanal como SVG (después se pasa a PNG). Sin emojis: el conversor no los dibuja.

interface Reporte {
  local: string; desde: string; hasta: string
  ventas: number; ventas_ant: number; tickets: number; cubiertos: number; ticket_prom: number | null; con_factura: number
  dias: { fecha: string; v: number }[]
  medios: { medio: string; v: number }[]
  top: { nombre: string; cant: number; v: number }[]
  gastos: number; costo: number
  cuentas: { nombre: string; saldo: number }[]
  a_pagar: number; vencido: number
  cc: { deben: number; a_favor: number; con_deuda: number; clientes: number; excedidos: number; cargado_semana: number; cobrado_semana: number
        lista: { nombre: string; saldo: number; limite: number | null; ultimo_pago: string | null; dias: number | null }[] }
}

const ANCHO = 1200
const C = { fondo: '#f7efe2', tinta: '#2a1c0e', suave: '#7a6650', linea: '#e3d4bd', papel: '#fffaf1', naranja: '#e8641c', rojo: '#c0392b', verde: '#1d7a3a', amarillo: '#f0b400', azul: '#2e5f8a' }
const PALETA = ['#e8641c', '#2e5f8a', '#1d7a3a', '#a855f7', '#f0b400', '#c0392b', '#0f766e']
const DIAS = ['Dom', 'Lun', 'Mar', 'Mié', 'Jue', 'Vie', 'Sáb']
const MESES = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'sep', 'oct', 'nov', 'dic']

const esc = (s: string) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;')
const n = (v: unknown) => Number(v) || 0
const plata = (v: number) => '$ ' + Math.round(v).toLocaleString('es-AR').replace(/,/g, '.')
const corto = (v: number) => Math.abs(v) >= 1e6 ? `$ ${(v / 1e6).toFixed(1).replace('.', ',')} M` : Math.abs(v) >= 1e3 ? `$ ${Math.round(v / 1e3)} mil` : plata(v)
const pct = (a: number, b: number) => b ? `${Math.round(100 * a / b)} %` : '—'
const fechaD = (s: string) => { const d = new Date(s + 'T12:00:00'); return { dia: DIAS[d.getDay()], n: d.getDate(), mes: MESES[d.getMonth()] } }
const rango = (desde: string, hasta: string) => { const a = fechaD(desde), b = fechaD(hasta); return a.mes === b.mes ? `${a.n} al ${b.n} de ${b.mes}` : `${a.n} de ${a.mes} al ${b.n} de ${b.mes}` }
const cortar = (s: string, max: number) => s.length > max ? s.slice(0, max - 1) + '…' : s

function texto(x: number, y: number, t: string, o: { tam?: number; peso?: number; color?: string; ancla?: 'start' | 'middle' | 'end' } = {}) {
  return `<text x="${x}" y="${y}" font-family="Inter" font-size="${o.tam ?? 18}" font-weight="${o.peso ?? 400}" fill="${o.color ?? C.tinta}" text-anchor="${o.ancla ?? 'start'}">${esc(t)}</text>`
}
const tarjeta = (x: number, y: number, w: number, h: number, borde = C.linea) =>
  `<rect x="${x}" y="${y}" width="${w}" height="${h}" rx="18" fill="${C.papel}" stroke="${borde}" stroke-width="2"/>`
const titulo = (x: number, y: number, t: string) => texto(x, y, t.toUpperCase(), { tam: 15, peso: 800, color: C.suave })

function armarSvg(r: Reporte, prueba = false): string {
  const p: string[] = []
  let y = 0
  // Cabecera
  p.push(`<rect x="0" y="0" width="${ANCHO}" height="150" fill="${C.tinta}"/>`)
  for (let i = 0; i < 40; i++) p.push(`<rect x="${i * 30}" y="${i % 2 ? 150 : 158}" width="15" height="8" fill="#fff"/><rect x="${i * 30 + 15}" y="${i % 2 ? 158 : 150}" width="15" height="8" fill="#fff"/>`)
  p.push(texto(50, 70, r.local.toUpperCase(), { tam: 44, peso: 800, color: '#fff5e1' }))
  p.push(texto(50, 112, `Reporte semanal · ${rango(r.desde, r.hasta)}`, { tam: 24, color: C.amarillo, peso: 600 }))
  if (prueba) p.push(`<g transform="translate(${ANCHO - 60} 75)"><rect x="-230" y="-34" width="230" height="56" rx="12" fill="${C.rojo}"/>${texto(-115, 4, 'PRUEBA', { tam: 32, peso: 800, color: '#fff', ancla: 'middle' })}</g>`)
  y = 196

  // KPIs
  const ventas = n(r.ventas), ant = n(r.ventas_ant), dif = ant ? (ventas - ant) / ant : null
  const kpis: [string, string, string, string][] = [
    ['Ventas de la semana', corto(ventas), dif == null ? 'sin dato de la semana anterior' : `${dif >= 0 ? '+' : ''}${Math.round(dif * 100)} % vs. semana anterior`, dif == null ? C.suave : dif >= 0 ? C.verde : C.rojo],
    ['Mesas cobradas', String(n(r.tickets)), `${n(r.cubiertos)} cubiertos`, C.suave],
    ['Ticket promedio', r.ticket_prom ? plata(n(r.ticket_prom)) : '—', n(r.cubiertos) ? `${plata(ventas / n(r.cubiertos))} por persona` : '', C.suave],
    ['Con factura', pct(n(r.con_factura), ventas), `${corto(n(r.con_factura))} facturado`, C.suave],
  ]
  const kw = (ANCHO - 100 - 3 * 20) / 4
  kpis.forEach(([t, v, s, c], i) => {
    const x = 50 + i * (kw + 20)
    p.push(tarjeta(x, y, kw, 140), `<rect x="${x}" y="${y}" width="8" height="140" rx="4" fill="${PALETA[i]}"/>`)
    p.push(texto(x + 26, y + 38, t, { tam: 17, peso: 600, color: C.suave }), texto(x + 26, y + 88, v, { tam: 38, peso: 800 }), texto(x + 26, y + 120, s, { tam: 15, color: c, peso: 600 }))
  })
  y += 170

  // Ventas por día
  const dias = r.dias ?? [], mx = Math.max(1, ...dias.map((d) => n(d.v)))
  p.push(tarjeta(50, y, ANCHO - 100, 300), titulo(80, y + 40, 'Ventas por día'))
  const bw = (ANCHO - 160) / Math.max(1, dias.length)
  dias.forEach((d, i) => {
    const h = 170 * n(d.v) / mx, x = 80 + i * bw, f = fechaD(d.fecha)
    p.push(`<rect x="${x + bw * 0.18}" y="${y + 240 - h}" width="${bw * 0.64}" height="${Math.max(h, 2)}" rx="8" fill="${n(d.v) === mx && mx > 1 ? C.naranja : '#f2a774'}"/>`)
    if (n(d.v)) p.push(texto(x + bw / 2, y + 230 - h, corto(n(d.v)), { tam: 15, peso: 700, ancla: 'middle' }))
    p.push(texto(x + bw / 2, y + 270, `${f.dia} ${f.n}`, { tam: 16, color: C.suave, ancla: 'middle', peso: 600 }))
  })
  y += 330

  // Productos más vendidos | Cómo se cobró
  const cw = (ANCHO - 100 - 20) / 2, alto = 60 + Math.max(r.top.length, r.medios.length, 1) * 52 + 20
  p.push(tarjeta(50, y, cw, alto), titulo(80, y + 40, 'Lo más vendido'))
  const mt = Math.max(1, ...r.top.map((t) => n(t.v)))
  r.top.forEach((t, i) => {
    const yy = y + 70 + i * 52
    p.push(texto(80, yy + 4, cortar(`${t.cant}× ${t.nombre}`, 30), { tam: 17, peso: 600 }), texto(50 + cw - 30, yy + 4, corto(n(t.v)), { tam: 17, peso: 700, ancla: 'end' }))
    p.push(`<rect x="80" y="${yy + 14}" width="${cw - 110}" height="10" rx="5" fill="${C.linea}"/><rect x="80" y="${yy + 14}" width="${(cw - 110) * n(t.v) / mt}" height="10" rx="5" fill="${PALETA[i % PALETA.length]}"/>`)
  })
  if (!r.top.length) p.push(texto(80, y + 80, 'Sin ventas en la semana', { color: C.suave }))
  const x2 = 50 + cw + 20, tm = r.medios.reduce((s, m) => s + n(m.v), 0) || 1
  p.push(tarjeta(x2, y, cw, alto), titulo(x2 + 30, y + 40, 'Cómo se cobró'))
  r.medios.forEach((m, i) => {
    const yy = y + 70 + i * 52
    p.push(texto(x2 + 30, yy + 4, m.medio, { tam: 17, peso: 600 }), texto(x2 + cw - 30, yy + 4, `${corto(n(m.v))} · ${pct(n(m.v), tm)}`, { tam: 17, peso: 700, ancla: 'end' }))
    p.push(`<rect x="${x2 + 30}" y="${yy + 14}" width="${cw - 60}" height="10" rx="5" fill="${C.linea}"/><rect x="${x2 + 30}" y="${yy + 14}" width="${(cw - 60) * n(m.v) / tm}" height="10" rx="5" fill="${PALETA[(i + 1) % PALETA.length]}"/>`)
  })
  y += alto + 30

  // La plata
  const disp = r.cuentas.reduce((s, c) => s + n(c.saldo), 0), resultado = ventas - n(r.gastos)
  const altoP = 70 + Math.max(r.cuentas.length + 1, 5) * 44 + 20
  p.push(tarjeta(50, y, cw, altoP), titulo(80, y + 40, 'La plata hoy'))
  r.cuentas.forEach((c, i) => p.push(texto(80, y + 84 + i * 44, c.nombre, { tam: 18 }), texto(50 + cw - 30, y + 84 + i * 44, plata(n(c.saldo)), { tam: 18, peso: 700, ancla: 'end', color: n(c.saldo) < 0 ? C.rojo : C.tinta })))
  const yd = y + 84 + r.cuentas.length * 44
  p.push(`<line x1="80" x2="${50 + cw - 30}" y1="${yd - 26}" y2="${yd - 26}" stroke="${C.linea}" stroke-width="2"/>`, texto(80, yd + 4, 'Disponible', { tam: 18, peso: 800 }), texto(50 + cw - 30, yd + 4, plata(disp), { tam: 20, peso: 800, ancla: 'end' }))
  p.push(tarjeta(x2, y, cw, altoP), titulo(x2 + 30, y + 40, 'La semana en números'))
  const filas: [string, string, string?][] = [
    ['Gastos de la semana', plata(n(r.gastos))],
    ['Resultado (ventas − gastos)', plata(resultado), resultado < 0 ? C.rojo : C.verde],
    ['Costo de mercadería', ventas ? pct(n(r.costo), ventas) : '—'],
    ['A pagar (pendiente)', plata(n(r.a_pagar))],
    ['Vencido', plata(n(r.vencido)), n(r.vencido) ? C.rojo : undefined],
  ]
  filas.forEach(([t, v, c], i) => p.push(texto(x2 + 30, y + 84 + i * 44, t, { tam: 18 }), texto(x2 + cw - 30, y + 84 + i * 44, v, { tam: 18, peso: 700, ancla: 'end', color: c ?? C.tinta })))
  y += altoP + 30

  // Cuentas corrientes
  const cc = r.cc, lista = (cc?.lista ?? []).slice(0, 8)
  const altoC = 150 + Math.max(lista.length, 1) * 44 + 50
  p.push(tarjeta(50, y, ANCHO - 100, altoC), titulo(80, y + 40, 'Cuentas corrientes'))
  const cck: [string, string, string?][] = [
    ['Te deben', plata(n(cc?.deben)), n(cc?.deben) ? C.rojo : undefined],
    ['Clientes con deuda', `${n(cc?.con_deuda)} de ${n(cc?.clientes)}`],
    ['Cargado (últimos 7 días)', plata(n(cc?.cargado_semana))],
    ['Cobrado (últimos 7 días)', plata(n(cc?.cobrado_semana)), C.verde],
  ]
  const ccw = (ANCHO - 160) / 4
  cck.forEach(([t, v, c], i) => p.push(texto(80 + i * ccw, y + 82, t, { tam: 16, color: C.suave, peso: 600 }), texto(80 + i * ccw, y + 116, v, { tam: 26, peso: 800, color: c ?? C.tinta })))
  if (lista.length) {
    p.push(texto(80, y + 160, 'Cliente', { tam: 15, peso: 800, color: C.suave }), texto(700, y + 160, 'Debe', { tam: 15, peso: 800, color: C.suave, ancla: 'end' }), texto(ANCHO - 80, y + 160, 'Último pago', { tam: 15, peso: 800, color: C.suave, ancla: 'end' }))
    lista.forEach((c, i) => {
      const yy = y + 200 + i * 44, excedido = c.limite && n(c.saldo) > n(c.limite)
      p.push(texto(80, yy, cortar(c.nombre, 40) + (excedido ? '  (pasó el límite)' : ''), { tam: 18, peso: 600, color: excedido ? C.rojo : C.tinta }))
      p.push(texto(700, yy, plata(n(c.saldo)), { tam: 18, peso: 700, ancla: 'end' }))
      p.push(texto(ANCHO - 80, yy, c.ultimo_pago ? `hace ${c.dias} días` : 'nunca pagó', { tam: 17, color: c.dias != null && c.dias > 30 || !c.ultimo_pago ? C.rojo : C.suave, ancla: 'end' }))
    })
  } else p.push(texto(80, y + 170, 'Nadie debe nada.', { tam: 18, color: C.suave }))
  y += altoC + 30

  p.push(texto(ANCHO / 2, y + 10, 'Generado automáticamente por la app de Última Vuelta', { tam: 15, color: C.suave, ancla: 'middle' }))
  const altoTotal = y + 40
  return `<svg xmlns="http://www.w3.org/2000/svg" width="${ANCHO}" height="${altoTotal}" viewBox="0 0 ${ANCHO} ${altoTotal}"><rect width="100%" height="100%" fill="${C.fondo}"/>${p.join('')}</svg>`
}

// ---- la función ----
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

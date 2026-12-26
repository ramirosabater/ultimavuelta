import { memo, useCallback, useEffect, useMemo, useRef, useState } from 'react'
import { useParams } from 'react-router-dom'
import { supabase, mensajeError } from '../lib/supabase'
import { hhmm, plata } from '../lib/formato'
import { NOMBRE } from '../lib/marca'
import { Grilla } from '../components/Autos'
import '../carta-qr.css'
import { temporada } from '../lib/temporada'
import { esCombo, estimarTotal, etiquetaPromo, idCombo, usePromos, type RegaloMesa } from '../lib/promos'

interface Prod { id: number; nombre: string; descripcion: string | null; precio: number; agotado: boolean; foto?: string | null; graduacion?: number | null; ibu?: number | null
  lista?: number; promo?: string; nxm?: string }   // promo: precio de carta tachado y el cartel
interface CartaQR {
  local: string; bajada: string; mesa: number | null; solo_ver?: boolean; nombre_cuenta?: string | null
  pedidos_qr?: boolean   // false: pedidos por QR en pausa (se toman en la mesa)
  categorias: { nombre: string; productos: Prod[] }[]
  pedidos: { id: number; hora: string; confirmado: boolean; estado: 'esperando' | 'recibido' | 'preparando' | 'listo' | 'entregado'; items: { nombre: string; cantidad: number; precio?: number; promo?: string | null }[] }[]
  llamado: boolean; cuenta?: boolean
  regalos?: RegaloMesa[]   // 2x1 a medias: la de regalo la piden cuando quieran
  gastado?: number; pagado?: number   // lo que llevan pedido (confirmado) y lo que ya pagaron a cuenta
}
const FIRMA: Record<string, string> = { Cervezas: 'artesanales', Tragos: 'para dar vueltas' }

/** Productos seguidos con la misma foto (las versiones del gin tonic) van juntos, como en la carta impresa. */
type Fila = { p: Prod } | { titulo: string; foto: string; items: { p: Prod; sub: string }[] }
function agrupar(ps: Prod[]): Fila[] {
  const out: Fila[] = []
  for (let i = 0; i < ps.length; i++) {
    let j = i
    while (ps[i].foto && j + 1 < ps.length && ps[j + 1].foto === ps[i].foto) j++
    const grupo = ps.slice(i, j + 1)
    const pal = grupo.map((p) => p.nombre.split(' '))
    let k = 0
    while (grupo.length > 1 && pal.every((w) => w.length > k + 1 && w[k].toLowerCase() === pal[0][k].toLowerCase())) k++
    if (k === 0) { out.push({ p: ps[i] }); continue }
    out.push({ titulo: pal[0].slice(0, k).join(' '), foto: ps[i].foto!, items: grupo.map((p, n) => { const r = pal[n].slice(k).join(' '); return { p, sub: r.charAt(0).toUpperCase() + r.slice(1) } }) })
    i = j
  }
  return out
}
const grad = (n: number) => `${String(Number(n)).replace('.', ',')}% ABV`

// En Navidad, las lamparitas de colores
const COLORES_NAVIDAD = ['#ff3b3b', '#3ddc5a', '#ffd23f', '#4aa8ff']
function Luces({ navidad = false }: { navidad?: boolean }) {
  const xs = [30, 110, 190, 270, 350, 430, 510, 590]
  const y = (x: number) => 8 + 22 * Math.sin((Math.PI * x) / 620)
  return <svg className="mv-luces" viewBox="0 0 620 46" preserveAspectRatio="none" aria-hidden="true">
    <defs><radialGradient id="mv-halo"><stop offset="0" stopColor="rgb(255 196 92)" stopOpacity=".9" /><stop offset=".45" stopColor="rgb(255 170 60)" stopOpacity=".35" /><stop offset="1" stopColor="rgb(255 170 60)" stopOpacity="0" /></radialGradient>
      {navidad && COLORES_NAVIDAD.map((c, i) => <radialGradient key={c} id={`mv-halo-${i}`}><stop offset="0" stopColor={c} stopOpacity=".9" /><stop offset=".45" stopColor={c} stopOpacity=".35" /><stop offset="1" stopColor={c} stopOpacity="0" /></radialGradient>)}</defs>
    <path className="cable" d="M0 6 Q310 52 620 6" />
    {xs.map((x, i) => <g key={x}><ellipse className="halo" cx={x} cy={y(x) + 12} rx="20" ry="22" style={navidad ? { fill: `url(#mv-halo-${i % 4})` } : undefined} /><rect className="rosca" x={x - 3} y={y(x) + 2} width="6" height="5" rx="1" /><ellipse className="foco" cx={x} cy={y(x) + 12} rx="5.5" ry="7" style={navidad ? { fill: COLORES_NAVIDAD[i % 4] } : undefined} /></g>)}
  </svg>
}

/** Nieve que cae despacio (solo decorativa; no tapa los toques y se apaga si el celu pide menos movimiento) */
const COPOS = Array.from({ length: 26 }, (_, i) => ({ left: (i * 37) % 100, tam: 3 + ((i * 7) % 5), dur: 9 + ((i * 13) % 9), retraso: -((i * 17) % 18), deriva: ((i % 3) - 1) * 18 }))
const Nieve = memo(function Nieve() {
  return <div className="nav-nieve" aria-hidden="true">{COPOS.map((c, i) => <span key={i} style={{ left: `${c.left}%`, width: c.tam, height: c.tam, animationDuration: `${c.dur}s`, animationDelay: `${c.retraso}s`, ['--deriva' as string]: `${c.deriva}px` }} />)}</div>
})

/** Gorro de Papá Noel para el título */
const Gorro = () => <svg className="nav-gorro" viewBox="0 0 64 56" aria-hidden="true">
  <path d="M8 44 C14 20 30 6 50 10 C44 16 46 26 52 34 L56 44 Z" fill="#d7262b" stroke="#2a0d08" strokeWidth="2" strokeLinejoin="round" />
  <path d="M50 10 C58 12 60 22 58 30" fill="none" stroke="#2a0d08" strokeWidth="2" />
  <circle cx="58" cy="32" r="5.5" fill="#fffaf0" stroke="#2a0d08" strokeWidth="2" />
  <rect x="3" y="40" width="58" height="12" rx="6" fill="#fffaf0" stroke="#2a0d08" strokeWidth="2" />
</svg>

/** Las solapas de categorías. Tienen su propio estado para que, al desplazarse, se redibujen solo ellas y no toda la carta. */
function Solapas({ nombres }: { nombres: string[] }) {
  const [cat, setCat] = useState(0)
  const navRef = useRef<HTMLElement>(null)
  const n = nombres.length
  useEffect(() => {   // la solapa marcada sigue a la sección que se está mirando
    if (!n) return
    const io = new IntersectionObserver((es) => { for (const e of es) if (e.isIntersecting) setCat(Number(e.target.id.slice(4))) }, { rootMargin: '-90px 0px -65% 0px' })
    document.querySelectorAll('.pub-sec').forEach((s) => io.observe(s))
    return () => io.disconnect()
  }, [n])
  useEffect(() => {
    const nav = navRef.current, b = nav?.children[cat] as HTMLElement | undefined
    if (nav && b) nav.scrollTo({ left: b.offsetLeft - nav.clientWidth / 2 + b.clientWidth / 2, behavior: 'smooth' })
  }, [cat])
  return <nav className="pub-cats" ref={navRef}>{nombres.map((k, i) => <button key={k} aria-pressed={cat === i} onClick={() => { setCat(i); document.getElementById(`cat-${i}`)?.scrollIntoView({ behavior: 'smooth', block: 'start' }) }}>{k}</button>)}</nav>
}
const LucesM = memo(Luces)
const NAVIDAD = temporada() === 'navidad'

/** Si la descripción ofrece elegir ("fritas u horneadas", "de carne o de pollo"), las opciones para tocar */
function opcionesDe(desc?: string | null): string[] {
  const cap = (t: string) => t.charAt(0).toUpperCase() + t.slice(1).toLowerCase()
  const t = (desc ?? '').trim().replace(/[.!]+$/, '')
  // Lista al final: "Con frutos rojos, pomelo, limón o pepino" / "Elegí: A, B o C"
  const cola = t.includes(':') ? t.slice(t.lastIndexOf(':') + 1) : t.replace(/^.*\bcon\s+/i, '')
  const l = cola.match(/^\s*((?:[a-záéíóúñ]+(?: [a-záéíóúñ]+){0,2},\s*)+[a-záéíóúñ]+(?: [a-záéíóúñ]+){0,2})\s+(?:u|o)\s+([a-záéíóúñ]+(?: [a-záéíóúñ]+){0,2})\s*$/i)
  if (l) return [...l[1].split(/,\s*/), l[2]].map((x) => cap(x.trim())).filter(Boolean)
  // Dos opciones: "fritas u horneadas"
  const m = t.match(/([a-záéíóúñ]+)\s+(?:u|o)\s+([a-záéíóúñ]+)\s*$/i)
  return m ? [cap(m[1]), cap(m[2])] : []
}

const ESTADO = { esperando: 'Esperando al mozo', recibido: 'Recibido', preparando: 'Preparándose', listo: '¡Listo! Ya te lo llevan', entregado: 'Entregado' }

/** La carta que ve el cliente al escanear el QR de la mesa. No necesita usuario. */
export default function Publico({ soloVer = false, vitrina = false }: { soloVer?: boolean; vitrina?: boolean }) {
  const params = useParams()
  const token = soloVer ? 'ver' : params.token ?? ''
  const [c, setC] = useState<CartaQR | null>(null)
  const vivas = usePromos()
  const [error, setError] = useState('')
  const [carrito, setCarrito] = useState<Record<number, { n: number; nota: string }>>({})
  const [verCarrito, setVerCarrito] = useState(false)
  const [msj, setMsj] = useState('')
  const [ocupado, setOcupado] = useState(false)
  // Carta general (sin mesa): dónde está el cliente
  const [donde, setDonde] = useState<number | 'barra' | null>(null)
  const [nombreBarra, setNombreBarra] = useState('')
  const [mesasLibres, setMesasLibres] = useState<{ numero: number; zona: string | null }[] | null>(null)

  const ultimo = useRef('')
  const cargar = useCallback(async () => {
    const { data, error: e } = await supabase.rpc('carta_publica', { p_token: token })
    if (e) { setError('No pudimos cargar la carta. Probá de nuevo en un rato.'); return }
    if (!data) { setError(soloVer ? 'La carta no está disponible ahora.' : 'Esta mesa no está habilitada ahora. Pedile la carta al mozo.'); return }
    const txt = JSON.stringify(data)   // cada 15 s: si no cambió nada, no se redibuja
    if (txt !== ultimo.current) { ultimo.current = txt; setC(data as CartaQR) }
    setError('')
  }, [token, soloVer])
  useEffect(() => { cargar(); const iv = window.setInterval(cargar, soloVer ? 120000 : 15000); return () => window.clearInterval(iv) }, [cargar])
  useEffect(() => { document.body.classList.add('body-madera'); return () => document.body.classList.remove('body-madera') }, [])
  useEffect(() => { if (!msj) return; const t = window.setTimeout(() => setMsj(''), 3500); return () => window.clearTimeout(t) }, [msj])

  // La carta con las promos que valen ahora: precio de promo (con el de carta tachado), cartel de 2x1 y los combos arriba
  const categorias = useMemo(() => {
    const ks = (c?.categorias ?? []).map((k) => ({ ...k, productos: k.productos.map((p) => {
      const pr = vivas.precios[String(p.id)], nx = vivas.nxm[String(p.id)]
      return pr ? { ...p, precio: Number(pr.precio), lista: Number(p.precio), promo: pr.promo } : nx ? { ...p, nxm: `${nx.n}x${nx.m}`, promo: nx.promo } : p
    }) }))
    const combos: Prod[] = vivas.combos.map((cb) => ({ id: idCombo(cb), nombre: cb.nombre, descripcion: cb.descripcion, precio: Number(cb.precio), agotado: cb.agotado,
      lista: Number(cb.lista) > Number(cb.precio) ? Number(cb.lista) : undefined, promo: cb.hasta ? `hasta las ${cb.hasta}` : 'Combo' }))
    return combos.length ? [{ nombre: 'Combos y promos', productos: combos }, ...ks] : ks
  }, [c, vivas])
  const nombresCat = useMemo(() => categorias.map((k) => k.nombre), [categorias])
  const productos = useMemo(() => Object.fromEntries(categorias.flatMap((k) => k.productos).map((p) => [p.id, p])), [categorias])
  const items = Object.entries(carrito).filter(([, v]) => v.n > 0).map(([id, v]) => ({ p: productos[Number(id)], ...v })).filter((x) => x.p)
  // En el QR, el 2x1 se cuenta con lo que la mesa ya pidió: piden de a una y la segunda sale $0 (ahora o más tarde)
  const { total, regalo } = estimarTotal(items.map((x) => ({ id: x.p.id, n: x.n, precio: Number(x.p.precio) })), vivas, c?.regalos ?? [])
  const itemPedido = (x: (typeof items)[number]) => esCombo(x.p.id) ? { combo_id: -x.p.id, cantidad: x.n, nota: x.nota.trim() || null } : { producto_id: x.p.id, cantidad: x.n, nota: x.nota.trim() || null }
  const precioVista = (p: Prod) => p.agotado ? 'Agotado' : <>{p.lista ? <s>{plata(p.lista)}</s> : null}{plata(p.precio)}{p.nxm && <> <span className="pub-promo-tag">{p.nxm}</span></>}</>
  const cuantos = items.reduce((s, x) => s + x.n, 0)
  const sumar = (id: number, d: number) => setCarrito((k) => ({ ...k, [id]: { n: Math.max(0, Math.min(20, (k[id]?.n ?? 0) + d)), nota: k[id]?.nota ?? '' } }))

  async function pedir() {
    // Si un plato pide elegir (fritas u horneadas…) y no eligieron, se avisa antes de mandar
    const falta = items.find((x) => opcionesDe(x.p.descripcion).length && !x.nota.trim())
    if (falta) { setMsj(`Elegí cómo querés ${falta.p.nombre}: ${opcionesDe(falta.p.descripcion).join(' o ').toLowerCase()}`); document.getElementById(`nota-${falta.p.id}`)?.scrollIntoView({ behavior: 'smooth', block: 'center' }); return }
    if (soloVer) {
      if (donde == null) { setMsj('Elegí en qué mesa estás (o la barra).'); document.getElementById('pub-donde')?.scrollIntoView({ behavior: 'smooth', block: 'center' }); return }
      if (donde === 'barra' && nombreBarra.trim().length < 2) { setMsj('Poné tu nombre para que te encuentren en la barra.'); return }
      setOcupado(true)
      const { data, error: e } = await supabase.rpc('pedir_desde_carta', { p_mesa: donde === 'barra' ? null : donde, p_nombre: donde === 'barra' ? nombreBarra.trim() : null,
        p_items: items.map(itemPedido) })
      setOcupado(false)
      if (e) { setMsj(mensajeError(e)); return }
      // Sigue en la carta de su mesa: ve cómo va el pedido, llama al mozo, pide la cuenta
      window.location.href = `/m/${(data as { token: string }).token}`
      return
    }
    setOcupado(true)
    const { error: e } = await supabase.rpc('pedir_desde_mesa', { p_token: token, p_items: items.map(itemPedido) })
    setOcupado(false)
    if (e) { setMsj(mensajeError(e)); return }
    setCarrito({}); setVerCarrito(false); setMsj('¡Listo! El mozo confirma tu pedido en un momento.'); cargar()
  }
  async function llamar(motivo: 'mozo' | 'cuenta' = 'mozo') {
    let { error: e } = await supabase.rpc('llamar_mozo', { p_token: token, p_motivo: motivo })
    if (e && motivo === 'mozo') ({ error: e } = await supabase.rpc('llamar_mozo', { p_token: token }))   // base sin la actualización 13
    setMsj(e ? mensajeError(e) : motivo === 'cuenta' ? 'Avisamos que querés la cuenta. Ya te la llevan.' : 'Avisamos al mozo. Ya viene.'); cargar()
  }

  const cabeza = (mesa?: number | null, bajada?: string) => <>
    <span className="mv-bandera izq" aria-hidden="true" /><span className="mv-bandera der" aria-hidden="true" />
    <LucesM navidad={NAVIDAD} />
    <div className="pub-cab">
      <h1 className="mv-titulo">{NAVIDAD ? <span className="nav-con-gorro"><Gorro />{c?.local || NOMBRE}</span> : c?.local || NOMBRE}</h1>
      <span className="mv-firma">La carta</span>
      {bajada && <small className="mv-bajada">{bajada}</small>}
      {c?.nombre_cuenta ? <span className="pub-mesa mv-tag mv-mesa"><span>Barra · {c.nombre_cuenta}</span></span>
        : mesa != null && <span className="pub-mesa mv-tag mv-mesa"><span>Mesa {mesa}</span></span>}
    </div>
  </>
  if (error) return <div className="madera"><div className="pub">{cabeza()}<p className="pub-error">{error}</p></div></div>
  if (!c) return <div className="madera"><div className="pub">{cabeza()}<p className="cargando" style={{ textAlign: 'center', marginTop: 40 }}>Cargando la carta…</p></div></div>
  const activos = c.pedidos.filter((p) => p.estado !== 'entregado')

  const ver = soloVer || !!c.solo_ver
  const pedible = c.pedidos_qr !== false && !vitrina   // la de Instagram es solo para mirar
  const boton = (p: Prod, chico = false) => { const n = carrito[p.id]?.n ?? 0; if (p.agotado || !pedible) return null
    return n ? <div className="pub-cant"><button aria-label={`Sacar ${p.nombre}`} onClick={() => sumar(p.id, -1)}>−</button><b>{n}</b><button aria-label={`Agregar otro ${p.nombre}`} onClick={() => sumar(p.id, 1)}>+</button></div>
      : <button className={`pub-add${chico ? ' chico' : ''}`} aria-label={`Agregar ${p.nombre}`} onClick={() => sumar(p.id, 1)}>+</button> }

  return <div className={`madera${NAVIDAD ? ' navidad' : ''}`}>{NAVIDAD && <Nieve />}<div className="pub">
    {cabeza(c.mesa, c.bajada)}
    {NAVIDAD && <div className="nav-cartel" id="nav-cartel"><span aria-hidden="true">🎄</span> ¡Felices fiestas! <span aria-hidden="true">🥂</span></div>}
    {!ver && <TuCuenta c={c} />}
    {activos.length > 0 && <section className="pub-pedidos">{activos.map((p) => <div key={p.id} className={`pub-ped ${p.estado}`}>
      <b>{ESTADO[p.estado]}</b><span className="muted"> · {hhmm(p.hora)}</span>
      <div style={{ fontSize: 13 }}>{p.items.map((i) => `${i.cantidad}× ${i.nombre}`).join(', ')}</div></div>)}</section>}
    {vitrina && <div className="pub-pausa pub-vitrina" id="pub-vitrina"><b>📍 Te esperamos en Última Vuelta</b><span>Esta es nuestra carta con los precios de hoy. Vení y pedí en tu mesa. <a href="/reservar">Reservá tu mesa →</a></span></div>}
    {!pedible && !vitrina && <div className="pub-pausa" id="pub-pausa"><b>🙋 Ahora los pedidos se toman en la mesa</b><span>{ver ? 'Mirá la carta tranquilo y cuando estés listo llamá a la moza.' : 'Mirá la carta y tocá «Llamar a la moza»: te atiende enseguida.'}</span></div>}
    {vivas.promos.length > 0 && <section className="pub-promos" id="pub-promos"><h3>🎉 Promos de ahora</h3><ul>{vivas.promos.map((pr) => { const e = etiquetaPromo(pr)
      return <li key={pr.id}><b>{pr.nombre}</b>{e.tipo && pr.tipo !== 'precio' && !pr.nombre.includes(e.tipo) ? ` · ${e.tipo}` : ''}{e.hasta ? ` · ${e.hasta}` : ''}</li> })}</ul></section>}
    <Solapas nombres={nombresCat} />
    {categorias.map((k, i) => <section key={k.nombre} id={`cat-${i}`} className="pub-sec"><h2>{k.nombre}</h2>
      {FIRMA[k.nombre] && <span className="mv-sec-firma">{FIRMA[k.nombre]}</span>}
      {agrupar(k.productos).map((f) => 'p' in f ? <div key={f.p.id} className={`pub-prod ${f.p.foto ? 'con-foto' : ''} ${f.p.agotado ? 'agotado' : ''}`}>
        {f.p.foto && <img className="mv-foto" src={f.p.foto} alt="" loading="lazy" width={84} height={112} />}
        <div className="grow"><b className="mv-nombre">{f.p.nombre}</b>
          {(f.p.graduacion != null || f.p.ibu != null) && <div className="mv-datos">{f.p.graduacion != null && <span className="mv-tag"><span>{grad(f.p.graduacion)}</span></span>}{f.p.ibu != null && <span className="mv-tag"><span>IBU {f.p.ibu}</span></span>}</div>}
          {f.p.descripcion && <div className="muted">{f.p.descripcion}</div>}
          {f.p.promo && !f.p.agotado && <span className="pub-promo-tag">{f.p.promo}</span>}
          <div className="pub-precio">{precioVista(f.p)}</div></div>
        {boton(f.p)}
      </div> : <div key={f.titulo + f.items[0].p.id} className="pub-prod con-foto grupo">
        <img className="mv-foto" src={f.foto} alt="" loading="lazy" width={84} height={112} />
        <div className="grow"><b className="mv-nombre">{f.titulo}</b><span className="mv-sec-firma" style={{ fontSize: 18, margin: '2px 0 0' }}>y sus versiones</span>
          <ul className="mv-versiones">{f.items.map(({ p, sub }) => <li key={p.id} className={p.agotado ? 'agotado' : ''}>
            <span className="v">{sub}</span><span className="pub-precio">{precioVista(p)}</span>{boton(p, true)}</li>)}</ul></div>
      </div>)}
    </section>)}
    <p className="mv-lema">Que la noche nos encuentre dando vueltas…</p>
    <footer className="pub-fin"><div className="label">En pista</div><Grilla />
      <a className="pub-credito" id="pub-credito" href="https://floweritt.netlify.app/" target="_blank" rel="noopener"><span className="pc-de">Carta y sistema desarrollados por</span><span className="pc-marca">FloWer</span><span className="pc-bajada">Consultoría de tecnología para pymes →</span></a></footer>
    {ver ? <><div style={{ height: 110 }} />{cuantos > 0 && pedible && <div className="pub-pie"><button className="btn pri grow" id="pub-ver-pedido" onClick={() => setVerCarrito(true)}>Ver pedido · {cuantos} · {plata(total)}</button></div>}</> : <><div style={{ height: 110 }} />
    <div className="pub-pie">
      <button className="btn" onClick={() => llamar()} disabled={c.llamado}>{c.llamado ? (pedible ? 'El mozo ya viene' : 'La moza ya viene') : (pedible ? 'Llamar al mozo' : 'Llamar a la moza')}</button>
      {cuantos > 0 && pedible ? <button className="btn pri grow" onClick={() => setVerCarrito(true)}>Ver pedido · {cuantos} · {plata(total)}</button>
        : c.pedidos.some((p) => p.confirmado) && <button className="btn grow" onClick={() => llamar('cuenta')} disabled={c.cuenta}>{c.cuenta ? 'Ya te traen la cuenta' : 'Pedir la cuenta'}</button>}
    </div></>}
    {msj && <div className="toast" role="status">{msj}</div>}
    {verCarrito && <div className="scrim" onMouseDown={(e) => { if (e.target === e.currentTarget) setVerCarrito(false) }}><div className="modal" role="dialog" aria-label="Tu pedido">
      <div className="m-h"><h2>Tu pedido</h2><button className="btn sm ghost" onClick={() => setVerCarrito(false)}>Seguir mirando</button></div>
      <div className="m-b">{items.map((x) => <div key={x.p.id} style={{ marginBottom: 12 }}>
        <div className="fila"><b className="grow">{x.n}× {x.p.nombre}{x.p.nxm && <> <span className="pub-promo-tag">{x.p.nxm}</span></>}</b><span className="mono">{plata(x.n * Number(x.p.precio))}</span></div>
        {x.p.nxm && regalo === 0 && <div className="pub-ped-desc">🎁 {x.p.nxm}: la de regalo la pueden pedir ahora o más tarde, cuando terminen esta.</div>}
        {x.p.descripcion && <div className="pub-ped-desc">{x.p.descripcion}</div>}
        {(() => {
          const ops = opcionesDe(x.p.descripcion), poner = (nota: string) => setCarrito((k) => ({ ...k, [x.p.id]: { ...k[x.p.id], nota } }))
          return <div className={`pub-nota${ops.length && !x.nota ? ' falta' : ''}`}>
            <label htmlFor={`nota-${x.p.id}`}>{ops.length ? '👉 Elegí cómo lo querés' : '✍️ ¿Alguna aclaración? (opcional)'}</label>
            {ops.length > 0 && <div className="pub-nota-ops">{ops.map((o) => <button key={o} type="button" aria-pressed={x.nota.toLowerCase().includes(o.toLowerCase())}
              onClick={() => poner(x.nota.toLowerCase().includes(o.toLowerCase()) ? '' : x.n > 1 && x.nota ? `${x.nota}, ${o}` : o)}>{o}</button>)}</div>}
            <input id={`nota-${x.p.id}`} placeholder={ops.length ? `Ej.: ${x.n > 1 ? `1 ${ops[0].toLowerCase()} y ${x.n - 1} ${ops[1]?.toLowerCase() ?? ''}` : ops[0]}` : 'Ej.: sin cebolla, bien cocida, sin hielo'} maxLength={140} value={x.nota} onChange={(e) => poner(e.target.value)} />
          </div>
        })()}
      </div>)}{regalo > 0 && <div className="fila muted" id="pub-regalo"><span className="grow">🎉 De regalo por la promo</span><span className="mono">{plata(regalo)}</span></div>}
        <div className="total-row"><span className="label">Total</span><span className="num">{plata(total)}</span></div>
        {ver && <DondeEstas mesas={mesasLibres} cargar={() => { if (!mesasLibres) supabase.rpc('mesas_para_pedir').then(({ data }) => setMesasLibres((data as { numero: number; zona: string | null }[]) ?? [])) }}
          donde={donde} setDonde={setDonde} nombre={nombreBarra} setNombre={setNombreBarra} />}
        <p className="muted" style={{ fontSize: 13 }}>El mozo confirma el pedido antes de que salga. Se paga al final, en la mesa.</p></div>
      <div className="m-f"><span className="grow" /><button className="btn pri" disabled={ocupado} onClick={pedir}>{ocupado ? 'Enviando…' : 'Pedir'}</button></div>
    </div></div>}
  </div></div>
}

/** Carta general: "¿Dónde estás?" — el número de mesa o la barra (con el nombre) */
function DondeEstas({ mesas, cargar, donde, setDonde, nombre, setNombre }: {
  mesas: { numero: number; zona: string | null }[] | null; cargar: () => void
  donde: number | 'barra' | null; setDonde: (d: number | 'barra') => void; nombre: string; setNombre: (n: string) => void
}) {
  useEffect(() => { cargar() }, [])   // eslint-disable-line react-hooks/exhaustive-deps
  const afuera = (z: string | null) => /afuera|patio|vereda|terraza|exterior|jard/i.test(z ?? '')
  const grupos = mesas ? [['Adentro', mesas.filter((m) => !afuera(m.zona))], ['Afuera', mesas.filter((m) => afuera(m.zona))]] as const : []
  return <div className={`pub-nota pub-donde${donde == null ? ' falta' : ''}`} id="pub-donde">
    <label>📍 ¿Dónde estás?</label>
    {!mesas ? <p className="muted" style={{ margin: 0 }}>Cargando mesas…</p> : <>
      {grupos.filter(([, l]) => l.length).map(([t, l]) => <div key={t} style={{ marginBottom: 8 }}><small className="pub-donde-t">{t}</small>
        <div className="pub-nota-ops">{l.map((m) => <button key={m.numero} type="button" aria-pressed={donde === m.numero} onClick={() => setDonde(m.numero)}>Mesa {m.numero}</button>)}</div></div>)}
      <div className="pub-nota-ops"><button type="button" aria-pressed={donde === 'barra'} onClick={() => setDonde('barra')}>🍺 En la barra</button></div>
      {donde === 'barra' && <input id="pub-nombre" placeholder="Tu nombre (para encontrarte)" maxLength={40} value={nombre} onChange={(e) => setNombre(e.target.value)} autoFocus />}
      <small className="pub-donde-t" style={{ display: 'block', marginTop: 6 }}>El número está en la mesa. Si no lo encontrás, llamá al mozo.</small>
    </>}
  </div>
}

/** Lo que lleva pedido la mesa, con precios, y cuánto van gastando (se puede seguir pidiendo) */
function TuCuenta({ c }: { c: CartaQR }) {
  const conf = c.pedidos.filter((p) => p.confirmado)
  const regalos = (c.regalos ?? []).filter((r) => r.llevan >= r.m)
  if ((!conf.length && !regalos.length) || c.gastado == null) return null
  const nombres = (r: RegaloMesa) => (r.productos ?? []).map((id) => c.categorias.flatMap((k) => k.productos).find((p) => p.id === id)?.nombre).filter(Boolean) as string[]
  const g = new Map<string, { nombre: string; cantidad: number; precio: number; promo?: string | null }>()
  for (const p of conf) for (const i of p.items) {
    const k = `${i.nombre}|${i.precio ?? 0}|${i.promo ?? ''}`; const x = g.get(k)
    if (x) x.cantidad += i.cantidad; else g.set(k, { nombre: i.nombre, cantidad: i.cantidad, precio: Number(i.precio ?? 0), promo: i.promo })
  }
  const pagado = Number(c.pagado ?? 0), gastado = Number(c.gastado)
  const esperando = c.pedidos.filter((p) => !p.confirmado).length
  return <details className="pub-cuenta" id="pub-cuenta" open>
    <summary><span>🧾 Lo que llevan pedido</span><b className="mono">{plata(gastado - pagado)}</b></summary>
    <div className="pub-cuenta-lista">{[...g.values()].map((i) => <div key={`${i.nombre}${i.precio}${i.promo}`} className="fila">
      <span className="grow">{i.cantidad}× {i.nombre}{i.promo && <small className="muted"> · {i.promo}</small>}</span>
      <span className="mono">{i.precio ? plata(i.cantidad * i.precio) : i.promo ? 'promo' : 'sin cargo'}</span></div>)}</div>
    {regalos.map((r) => { const ns = nombres(r); return <div key={r.id} className="pub-cuenta-regalo" id="pub-regalo-pend">🎁 <b>Les {r.quedan === 1 ? 'queda 1' : `quedan ${r.quedan}`} de regalo</b> ({r.promo} {r.n}x{r.m}). {r.quedan === 1 ? 'Pedila' : 'Pedilas'} cuando quieran{ns.length ? <>: {ns.length > 4 ? `${ns.slice(0, 4).join(', ')}…` : ns.join(', ')}</> : ''} y sale $0 (mientras dure la promo).</div> })}
    {pagado > 0 && <div className="fila muted"><span className="grow">Ya pagaron</span><span className="mono">−{plata(pagado)}</span></div>}
    <div className="fila pub-cuenta-tot"><span className="grow">Total hasta ahora</span><b className="mono">{plata(gastado - pagado)}</b></div>
    {esperando > 0 && <small className="muted">No incluye {esperando === 1 ? 'el pedido que' : `los ${esperando} pedidos que`} todavía tiene que confirmar la moza.</small>}
    <small className="muted" style={{ display: 'block', marginTop: 4 }}>Podés seguir pidiendo: se suma a esta cuenta. Cuando quieran irse, tocá «Pedir la cuenta».</small>
  </details>
}

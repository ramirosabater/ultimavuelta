// Dividir la cuenta al cobrar: en partes iguales, o que cada uno pague lo suyo (tocando quién comió qué).
// Las dos formas terminan en una lista de pagos (uno por persona, cada uno con su medio) para un solo ticket.
import { useEffect, useMemo, useState } from 'react'
import { plata } from '../lib/formato'
import type { MedioPago } from '../lib/tipos'
import { Pill } from './ui'

export interface Parte { nombre: string; monto: number; medio: string; consumo?: { nombre: string; cant: number; importe: number }[] }
interface ItemCobro { nombre: string; precio: number; cantidad: number; cortesia?: boolean }

/** Reparte `total` (en pesos, con centavos) en proporción a `pesos`, sin perder ni sobrar un centavo. */
export function repartir(total: number, pesos: number[]): number[] {
  // Si el total es en pesos justos, se reparte en pesos (nadie paga centavos); si no, en centavos
  const u = Math.abs(total - Math.round(total)) < 0.005 ? 1 : 100
  const cents = Math.round(total * u), suma = pesos.reduce((s, p) => s + p, 0)
  const w = suma > 0 ? pesos : pesos.map(() => 1), sw = suma > 0 ? suma : pesos.length
  const exactos = w.map((p) => (cents * p) / sw), base = exactos.map(Math.floor)
  let resto = cents - base.reduce((s, x) => s + x, 0)
  const orden = exactos.map((x, i) => [x - Math.floor(x), i] as const).sort((a, b) => b[0] - a[0])
  for (const [, i] of orden) { if (resto <= 0) break; base[i]++; resto-- }
  return base.map((c) => c / u)
}

const nombreDe = (nombres: string[], i: number) => nombres[i]?.trim() || `Persona ${i + 1}`
const corto = (nombres: string[], i: number) => { const n = nombres[i]?.trim(); return n ? n.slice(0, 8) : String(i + 1) }

function MedioSel({ id, value, lista, onChange }: { id: string; value: string; lista: MedioPago[]; onChange: (v: string) => void }) {
  return <select id={id} aria-label="Medio de pago" value={value} onChange={(e) => onChange(e.target.value)} className="div-medio">
    {lista.map((m) => <option key={m.nombre} value={m.nombre}>{m.nombre}</option>)}</select>
}

/** Partes iguales: cuántos son y con qué paga cada uno */
export function PartesIguales({ aCobrar, inicial, medios, onCambio }: { aCobrar: number; inicial: number; medios: MedioPago[]; onCambio: (p: Parte[]) => void }) {
  const [n, setN] = useState(inicial)
  const [mp, setMp] = useState<string[]>([])
  const def = medios[0]?.nombre ?? ''
  const montos = useMemo(() => repartir(aCobrar, Array(n).fill(1)), [aCobrar, n])
  const partes = useMemo(() => montos.map((m, i) => ({ nombre: `Persona ${i + 1}`, monto: m, medio: mp[i] || def })), [montos, mp, def])
  useEffect(() => { onCambio(partes) }, [partes]) // eslint-disable-line react-hooks/exhaustive-deps
  return <div className="campo">
    <div className="fila" style={{ flexWrap: 'nowrap' }}><span className="grow">Son</span>
      <span className="stepper"><button type="button" aria-label="Una persona menos" onClick={() => setN(Math.max(2, n - 1))}>−</button><span className="num" id="div-n">{n}</span>
        <button type="button" aria-label="Una persona más" onClick={() => setN(Math.min(30, n + 1))}>+</button></span></div>
    <div className="div-partes">{partes.map((p, i) => <div key={i} className="div-parte">
      <span className="grow">{p.nombre}</span><b className="mono">{plata(p.monto)}</b>
      <MedioSel id={`div-medio-${i}`} value={p.medio} lista={medios} onChange={(v) => setMp((x) => { const y = [...x]; y[i] = v; return y })} />
    </div>)}</div>
    <small className="muted">Si no da justo, los pesos que sobran van en los primeros.</small>
  </div>
}

/** Cada uno lo suyo: se toca quién comió cada cosa. Si se tocan varios, se divide entre ellos. */
export function CadaUno({ items, aCobrar, inicial, medios, onCambio }: {
  items: ItemCobro[]; aCobrar: number; inicial: number; medios: MedioPago[]; onCambio: (p: Parte[] | null) => void
}) {
  const [nombres, setNombres] = useState<string[]>(() => Array(inicial).fill(''))
  const [asig, setAsig] = useState<Record<string, number[]>>({})
  const [mp, setMp] = useState<string[]>([])
  const def = medios[0]?.nombre ?? ''
  const n = nombres.length
  // Una fila por unidad (3 fernets = 3 filas), sin lo que invita la casa
  const unidades = useMemo(() => items.filter((i) => Number(i.precio) > 0 && !i.cortesia)
    .flatMap((i) => Array.from({ length: i.cantidad }, (_, k) => ({ clave: `${i.nombre}|${i.precio}#${k}`, nombre: i.nombre, precio: Number(i.precio), k, de: i.cantidad }))), [items])
  const quien = (c: string) => (asig[c] ?? []).filter((p) => p < n)
  const tocar = (c: string, p: number) => setAsig((a) => { const s = quien(c); return { ...a, [c]: s.includes(p) ? s.filter((x) => x !== p) : [...s, p].sort((x, y) => x - y) } })
  const faltan = unidades.filter((u) => !quien(u.clave).length)
  const todosLoQueFalta = () => setAsig((a) => { const b = { ...a }; for (const u of faltan) b[u.clave] = [...Array(n).keys()]; return b })
  const quitar = (i: number) => {
    setNombres((x) => x.filter((_, k) => k !== i)); setMp((x) => x.filter((_, k) => k !== i))
    setAsig((a) => Object.fromEntries(Object.entries(a).map(([c, s]) => [c, s.filter((p) => p !== i).map((p) => (p > i ? p - 1 : p))])))
  }

  // Lo que consumió cada uno (lo compartido, dividido) y lo que paga: con el descuento y la propina repartidos igual
  const res = useMemo(() => {
    const sub = Array(n).fill(0) as number[]
    const det: Map<string, { nombre: string; cant: number; importe: number }>[] = Array.from({ length: n }, () => new Map())
    for (const u of unidades) {
      const s = quien(u.clave); if (!s.length) continue
      for (const p of s) {
        sub[p] += u.precio / s.length
        const x = det[p].get(u.nombre) ?? { nombre: u.nombre, cant: 0, importe: 0 }
        x.cant += 1 / s.length; x.importe += u.precio / s.length; det[p].set(u.nombre, x)
      }
    }
    const paga = repartir(aCobrar, sub)
    return sub.map((s, i) => ({ sub: s, paga: paga[i], consumo: [...det[i].values()] }))
  }, [unidades, asig, n, aCobrar]) // eslint-disable-line react-hooks/exhaustive-deps

  useEffect(() => {
    onCambio(faltan.length ? null : res.map((r, i) => ({ nombre: nombreDe(nombres, i), monto: r.paga, medio: mp[i] || def, consumo: r.consumo })).filter((p) => p.monto > 0))
  }, [res, faltan.length, nombres, mp, def]) // eslint-disable-line react-hooks/exhaustive-deps

  return <div className="campo div-cada">
    <span>Quiénes son <small className="muted">(los nombres son opcionales)</small></span>
    <div className="div-nombres">{nombres.map((x, i) => <span key={i} className="div-nombre">
      <span className="div-num">{i + 1}</span>
      <input id={`div-nom-${i}`} maxLength={16} placeholder={`Persona ${i + 1}`} value={x} onChange={(e) => setNombres((ns) => ns.map((v, k) => (k === i ? e.target.value : v)))} />
      {n > 2 && <button type="button" className="btn sm ghost" aria-label={`Sacar a ${nombreDe(nombres, i)}`} onClick={() => quitar(i)}>✕</button>}
    </span>)}
      {n < 12 && <button type="button" className="btn sm ghost" onClick={() => setNombres([...nombres, ''])}>＋ Persona</button>}</div>

    <span style={{ marginTop: 6 }}>¿Quién comió qué? <small className="muted">Tocá a la persona. Si lo compartieron, tocá a todos los que comieron y se divide.</small></span>
    <div className="div-units">{unidades.map((u) => { const s = quien(u.clave); return <div key={u.clave} className={`div-unit${s.length ? '' : ' falta'}`}>
      <div className="div-unit-t"><span className="grow">{u.nombre}{u.de > 1 && <small className="muted"> · {u.k + 1} de {u.de}</small>}</span>
        <span className="mono">{plata(u.precio)}</span></div>
      <div className="div-chips">{nombres.map((_, p) => <button key={p} type="button" className="div-chip" aria-pressed={s.includes(p)}
        aria-label={`${u.nombre} ${u.k + 1}: ${nombreDe(nombres, p)}`} onClick={() => tocar(u.clave, p)}>{corto(nombres, p)}</button>)}
        {s.length > 1 && <small className="muted">÷ {s.length}</small>}</div>
    </div> })}</div>
    {faltan.length > 0 && <div className="fila"><Pill tono="warn">Falta elegir de quién son {faltan.length} {faltan.length === 1 ? 'producto' : 'productos'}</Pill>
      <button type="button" className="btn sm" onClick={todosLoQueFalta}>Lo que falta, entre todos</button></div>}

    <div className="div-partes">{res.map((r, i) => <div key={i} className="div-parte">
      <span className="grow"><b>{nombreDe(nombres, i)}</b><small className="muted"> · consumió {plata(r.sub)}</small></span>
      <b className="mono">{plata(r.paga)}</b>
      <MedioSel id={`div-medio-${i}`} value={mp[i] || def} lista={medios} onChange={(v) => setMp((x) => { const y = [...x]; y[i] = v; return y })} />
    </div>)}</div>
    {Math.abs(aCobrar - res.reduce((s, r) => s + r.sub, 0)) >= 1 && <small className="muted">El descuento y la propina se reparten según lo que consumió cada uno.</small>}
  </div>
}

/** Una hoja por persona con lo suyo, para darle a cada uno (no es factura) */
export function imprimirPartes(partes: Parte[], { local, mesa, ticket }: { local: string; mesa: string; ticket: number }) {
  const w = window.open('', '_blank', 'width=420,height=640')
  if (!w) throw new Error('El navegador bloqueó la ventana. Permití las ventanas emergentes para este sitio.')
  const esc = (s: string) => s.replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c]!)
  const cant = (x: number) => (Math.abs(x - Math.round(x)) < 0.01 ? String(Math.round(x)) : x.toFixed(2).replace('.', ',').replace(/0$/, ''))
  const hojas = partes.map((p) => `<section><h1>${esc(local)}</h1><div class="c m">${esc(mesa)} · Ticket N° ${ticket}</div><hr>
<div class="nom">${esc(p.nombre)}</div>
${p.consumo?.length ? `<table>${p.consumo.map((c) => `<tr><td>${cant(c.cant)}× ${esc(c.nombre)}</td><td class="r">${plata(c.importe)}</td></tr>`).join('')}</table><hr>` : ''}
${(() => { const c = (p.consumo ?? []).reduce((x, y) => x + y.importe, 0), dif = p.monto - c
  return p.consumo?.length && Math.abs(dif) >= 1 ? `<table><tr><td>Consumo</td><td class="r">${plata(c)}</td></tr><tr><td>${dif > 0 ? 'Propina' : 'Descuento'}</td><td class="r">${dif > 0 ? '' : '−'}${plata(Math.abs(dif))}</td></tr></table>` : '' })()}
<table><tr class="tot"><td>PAGA</td><td class="r">${plata(p.monto)}</td></tr><tr><td>Medio</td><td class="r">${esc(p.medio)}</td></tr></table>
<hr><div class="c m">Su parte de la cuenta · no válido como factura</div></section>`).join('')
  w.document.write(`<!doctype html><html lang="es"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>La parte de cada uno</title><style>
  @page { size: 80mm auto; margin: 4mm }
  body { font: 13px/1.35 ui-monospace, Menlo, Consolas, monospace; color: #000; background: #fff; margin: 0 auto; padding: 8px; max-width: 72mm }
  h1 { font-size: 16px; text-align: center; margin: 0 } .c { text-align: center } .m { color: #444; font-size: 12px } .r { text-align: right; white-space: nowrap }
  .nom { font-size: 16px; font-weight: 700 } table { width: 100%; border-collapse: collapse } td { padding: 1px 0; vertical-align: top }
  hr { border: 0; border-top: 1px dashed #000; margin: 6px 0 } .tot td { font-size: 16px; font-weight: 700 }
  section { break-after: page; padding-bottom: 18px } section:last-child { break-after: auto }
  .acc { display: flex; gap: 8px; justify-content: center; margin: 0 0 12px } .acc button { font: 600 14px system-ui; padding: 8px 14px; border-radius: 8px; border: 1px solid #000; background: #fff; cursor: pointer }
  @media print { .acc { display: none } }
</style></head><body><div class="acc"><button onclick="print()">Imprimir</button><button onclick="close()">Cerrar</button></div>${hojas}</body></html>`)
  w.document.close()
  w.setTimeout(() => w.print(), 350)
}

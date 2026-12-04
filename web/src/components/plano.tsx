import { useRef, useState, type PointerEvent as PE } from 'react'
import type { Mesa } from '../lib/tipos'

/** Plano del salón de adentro: el dibujo del local (barra con banquetas, columna, ventanales, pared azul)
 *  con las mesas encima, en su lugar y con su estado. Se toca una mesa para abrirla.
 *  Modo "acomodar" (gestión): se arrastran a su lugar y, con un toque, se cambia la forma. */

export type Forma = 'cuadrada' | 'larga' | 'redonda' | 'box'
const FORMAS: Forma[] = ['cuadrada', 'larga', 'redonda', 'box']
export const NOMBRE_FORMA: Record<Forma, string> = { cuadrada: 'cuadrada', larga: 'larga', redonda: 'redonda', box: 'box contra la pared' }
const ANCHO = 100, ALTO = 64

/** Dónde arranca cada mesa si nadie la acomodó todavía (sacado de las fotos del local, en orden de número) */
export type SectorPlano = 'adentro' | 'afuera'
const ARRANQUE_ADENTRO: { x: number; y: number; f: Forma }[] = [
  { x: 16, y: 41, f: 'cuadrada' }, { x: 28, y: 41, f: 'cuadrada' }, { x: 40, y: 43, f: 'cuadrada' }, { x: 60, y: 42, f: 'cuadrada' },
  { x: 11, y: 10, f: 'larga' }, { x: 27, y: 10, f: 'cuadrada' }, { x: 40, y: 10, f: 'cuadrada' }, { x: 57, y: 9, f: 'larga' }, { x: 74, y: 11, f: 'cuadrada' },
  { x: 12, y: 25, f: 'larga' }, { x: 30, y: 25, f: 'cuadrada' }, { x: 46, y: 23, f: 'cuadrada' }, { x: 64, y: 25, f: 'cuadrada' },
  { x: 90, y: 42, f: 'box' }, { x: 90, y: 54, f: 'box' }, { x: 77, y: 50, f: 'redonda' },
]
/** Afuera, sacado de las fotos del patio: acapulco, carreteles, el living, los bistró del deck y junto a la pared */
const ARRANQUE_AFUERA: { x: number; y: number; f: Forma }[] = [
  { x: 30, y: 45, f: 'cuadrada' }, { x: 56, y: 46, f: 'redonda' }, { x: 70, y: 55, f: 'larga' }, { x: 81, y: 43, f: 'redonda' },
  { x: 47, y: 57, f: 'redonda' }, { x: 47, y: 28.5, f: 'redonda' }, { x: 47, y: 17, f: 'redonda' }, { x: 57, y: 5.5, f: 'redonda' },
  { x: 57, y: 20, f: 'larga' }, { x: 12, y: 45, f: 'redonda' },
]
export function lugarDe(m: Pick<Mesa, 'plano_x' | 'plano_y' | 'forma'>, i: number, sector: SectorPlano = 'adentro') {
  if (m.plano_x != null && m.plano_y != null) return { x: Number(m.plano_x), y: Number(m.plano_y), f: (m.forma ?? 'cuadrada') as Forma }
  const ARR = sector === 'afuera' ? ARRANQUE_AFUERA : ARRANQUE_ADENTRO
  const a = ARR[i] ?? { x: 8 + ((i - ARR.length) % 8) * 10, y: sector === 'afuera' ? 28 : 34, f: 'cuadrada' as Forma }
  return { x: a.x, y: a.y, f: (m.forma && m.forma !== 'cuadrada' ? m.forma : a.f) as Forma }
}
const medida = (f: Forma) => f === 'larga' ? { w: 14, h: 8 } : f === 'redonda' ? { w: 9.5, h: 9.5 } : f === 'box' ? { w: 7.5, h: 8.5 } : { w: 9, h: 9 }
const limitar = (v: number, min: number, max: number) => Math.min(max, Math.max(min, v))
/** Dónde van las sillas de cada forma de mesa */
function sillas(f: Forma, w: number, h: number) {
  const g = 0.9, cw = 3.2, ch = 1.7
  if (f === 'larga') return [-w / 3, 0, w / 3].flatMap((x) => [{ x, y: -h / 2 - g, w: cw, h: ch }, { x, y: h / 2 + g, w: cw, h: ch }])
  if (f === 'box') return [{ x: -w / 2 - g, y: -h / 4, w: ch, h: cw }, { x: -w / 2 - g, y: h / 4, w: ch, h: cw }]
  if (f === 'redonda') { const r = w / 2 + g; return [0, 90, 180, 270].map((a) => ({ x: r * Math.cos((a + 45) * Math.PI / 180), y: r * Math.sin((a + 45) * Math.PI / 180), w: 2.4, h: 2.4 })) }
  return [{ x: 0, y: -h / 2 - g, w: cw, h: ch }, { x: 0, y: h / 2 + g, w: cw, h: ch }, { x: -w / 2 - g, y: 0, w: ch, h: cw }, { x: w / 2 + g, y: 0, w: ch, h: cw }]
}
/** Si el texto no entra en el ancho de la mesa, se achica para que entre */
const ajustar = (t: string, ancho1: number, max: number) => t.length * ancho1 > max ? { textLength: max, lengthAdjust: 'spacingAndGlyphs' as const } : {}

/** Lo que se ve de cada mesa en el plano */
export interface InfoMesa {
  estado: string; texto?: string; total?: string; llama?: boolean; junta?: string
  paso?: string          // en qué anda: En cola, Preparando, ¡Listo!, Comiendo, Cuenta…
  tono?: 'ok' | 'warn' | 'acc' | 'crit'
  tiempo?: string        // hace cuánto está sentada
  gente?: number | null  // comensales
  reserva?: string       // libre con reserva: "21:00 Pérez"
  detalle?: string       // todo junto, para el cartelito al pasar el mouse
}

export function PlanoSalon({ sector = 'adentro', mesas, sel, onSel, info, acomodar, onMover, onPasar }: {
  sector?: SectorPlano; mesas: Mesa[]; sel: number | null; onSel: (id: number) => void; info: (m: Mesa) => InfoMesa
  acomodar: boolean; onMover: (m: Mesa, x: number, y: number, forma: Forma) => void
  onPasar?: (m: Mesa) => void   // pasarla al otro plano (adentro ↔ afuera)
}) {
  const svg = useRef<SVGSVGElement>(null)
  const [elegida, setElegida] = useState<number | null>(null)
  const [arrastre, setArrastre] = useState<{ id: number; dx: number; dy: number; x: number; y: number; movio: boolean } | null>(null)
  const punto = (e: PE) => {
    const s = svg.current!, p = s.createSVGPoint(); p.x = e.clientX; p.y = e.clientY
    const q = p.matrixTransform(s.getScreenCTM()!.inverse()); return { x: q.x, y: q.y }
  }
  const ordenadas = [...mesas].sort((a, b) => a.numero - b.numero)

  return <div className="plano-wrap">
    <svg ref={svg} className={`plano${acomodar ? ' acomodando' : ''}`} viewBox={`0 0 ${ANCHO} ${ALTO}`} role="group" aria-label={sector === 'afuera' ? 'Plano del patio' : 'Plano del salón'}
      onPointerMove={(e) => { if (!arrastre) return; const p = punto(e); const x = p.x - arrastre.dx, y = p.y - arrastre.dy
        setArrastre({ ...arrastre, x, y, movio: arrastre.movio || Math.hypot(x - arrastre.x, y - arrastre.y) > 0.8 }) }}
      onPointerUp={() => {
        if (!arrastre) return
        const m = mesas.find((x) => x.id === arrastre.id)!, i = ordenadas.indexOf(m), l = lugarDe(m, i, sector)
        if (arrastre.movio) onMover(m, Math.round(limitar(arrastre.x, 4, ANCHO - 4) * 10) / 10, Math.round(limitar(arrastre.y, 4, ALTO - 4) * 10) / 10, l.f)
        setElegida(m.id)
        setArrastre(null)
      }}>
      <defs>
        <linearGradient id="pl-madera" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stopColor="#f0d3a4" /><stop offset="1" stopColor="#d4a46b" /></linearGradient>
      </defs>
      {sector === 'afuera' ? <DecoPatio /> : <DecoSalon />}
      {ordenadas.map((m, i) => {
        const l = lugarDe(m, i, sector), d = medida(l.f), arr = arrastre?.id === m.id ? arrastre : null
        const x = arr ? arr.x : l.x, y = arr ? arr.y : l.y, inf = info(m)
        return <g key={m.id} className={`pl-mesa ${inf.estado}${sel === m.id ? ' sel' : ''}${arr ? ' arrastrando' : ''}`} transform={`translate(${x} ${y})`}
          role="button" tabIndex={0} aria-label={`Mesa ${m.numero}${inf.texto ? `, ${inf.texto}` : ''}`}
          onKeyDown={(e) => { if (!acomodar && (e.key === 'Enter' || e.key === ' ')) { e.preventDefault(); onSel(m.id) } }}
          onPointerDown={(e) => {
            if (!acomodar) return
            e.preventDefault(); (e.currentTarget.ownerSVGElement as SVGSVGElement).setPointerCapture(e.pointerId)
            const p = punto(e); setArrastre({ id: m.id, dx: p.x - l.x, dy: p.y - l.y, x: l.x, y: l.y, movio: false })
          }}
          onClick={() => { if (!acomodar) onSel(m.id) }}>
          {inf.detalle && <title>{inf.detalle}</title>}
          {/* Sillas alrededor (las ocupadas, con color) */}
          {sillas(l.f, d.w, d.h).map((c, k) => <rect key={k} className={`pl-silla${inf.gente && k < inf.gente ? ' ocupada' : ''}`} x={c.x - c.w / 2} y={c.y - c.h / 2} width={c.w} height={c.h} rx=".5" />)}
          {l.f === 'box' && <rect className="pl-banco" x={d.w / 2 + 0.5} y={-d.h / 2 - 0.3} width="1.8" height={d.h + 0.6} rx="0.4" />}
          {/* Sombra, aro del estado y tapa de madera */}
          {l.f === 'redonda' ? <>
              <circle className="pl-sombra" cx=".45" cy=".6" r={d.w / 2} />
              <circle className="pl-aro" r={d.w / 2 + 0.7} />
              <circle className="pl-tabla" r={d.w / 2} /><circle className="pl-veta" r={d.w / 2 - 1.2} /></>
            : <>
              <rect className="pl-sombra" x={-d.w / 2 + 0.45} y={-d.h / 2 + 0.6} width={d.w} height={d.h} rx="1" />
              <rect className="pl-aro" x={-d.w / 2 - 0.7} y={-d.h / 2 - 0.7} width={d.w + 1.4} height={d.h + 1.4} rx="1.6" />
              <rect className="pl-tabla" x={-d.w / 2} y={-d.h / 2} width={d.w} height={d.h} rx="1" />
              {[-0.25, 0.25].map((t) => <line key={t} className="pl-veta" x1={-d.w / 2 + 0.6} x2={d.w / 2 - 0.6} y1={t * d.h} y2={t * d.h} />)}</>}
          {elegida === m.id && acomodar && <rect className="pl-elegida" x={-d.w / 2 - 1} y={-d.h / 2 - 1} width={d.w + 2} height={d.h + 2} rx="1.2" />}
          {(() => {
            const ocupada = !!(inf.paso || inf.total), top = -d.h / 2
            if (inf.junta) return <><text className="pl-num" y="-0.3" textAnchor="middle">{m.numero}</text><text className="pl-dato" y="2.4" textAnchor="middle">🔗 con la {inf.junta}</text></>
            if (!ocupada) return <><text className="pl-num" y={inf.reserva ? 0 : 1.1} textAnchor="middle">{m.numero}</text>
              {inf.reserva ? <text className="pl-dato" y="2.6" textAnchor="middle">📅 {inf.reserva}</text> : <text className="pl-libre" y="3.2" textAnchor="middle">libre</text>}</>
            return <>
              <text className="pl-num chico" x={-d.w / 2 + 0.9} y={top + 3} textAnchor="start">{m.numero}</text>
              {inf.gente ? <text className="pl-dato" x={d.w / 2 - 0.8} y={top + 2.4} textAnchor="end">👥{inf.gente}</text> : null}
              {inf.paso && <text className={`pl-paso ${inf.tono ?? ''}`} y={0.9} textAnchor="middle" {...ajustar(inf.paso, 1.05, d.w - 1.2)}>{inf.paso}</text>}
              {inf.total && <text className="pl-dato abajo" x={-d.w / 2 + 0.7} y={d.h / 2 - 1} textAnchor="start">{inf.total}</text>}
              {inf.tiempo && <text className="pl-dato abajo" x={d.w / 2 - 0.7} y={d.h / 2 - 1} textAnchor="end">{inf.tiempo}</text>}
            </>
          })()}
          {inf.llama && <circle className="pl-llama" cx={d.w / 2 - 0.4} cy={-d.h / 2 + 0.4} r="1.3" />}
        </g>
      })}
    </svg>
    {acomodar && (() => {
      const m = mesas.find((x) => x.id === elegida); if (!m) return <p className="plano-elegi">Tocá una mesa para cambiarle la forma o pasarla {sector === 'afuera' ? 'adentro' : 'afuera'}.</p>
      const l = lugarDe(m, ordenadas.indexOf(m), sector)
      return <div className="plano-elegi" id="pl-elegida">
        <b>Mesa {m.numero}</b>
        <div className="chips">{FORMAS.map((f) => <button key={f} className="chip" aria-pressed={l.f === f} onClick={() => onMover(m, l.x, l.y, f)}>{NOMBRE_FORMA[f]}</button>)}</div>
        {onPasar && <button className="btn sm" id="pl-pasar" onClick={() => { setElegida(null); onPasar(m) }}>{sector === 'afuera' ? '🏠 Pasarla adentro' : '☀️ Pasarla afuera'}</button>}
      </div>
    })()}
  </div>
}

/** El salón de adentro: pisos, ventanales, barra con banquetas, columna, heladera, pared azul de los boxes */
function DecoSalon() {
  return <>
      {/* Pisos: el fondo (madera pintada, con los ventanales) y el frente (cerámico, junto a la barra) */}
    <rect className="pl-piso-fondo" x="0" y="0" width={ANCHO} height="33" />
    <rect className="pl-piso-frente" x="0" y="33" width={ANCHO} height={ALTO - 33} />
    <pattern id="pl-ceramico" width="5" height="5" patternUnits="userSpaceOnUse"><path d="M5 0H0V5" className="pl-junta" /></pattern>
    <rect x="0" y="33" width="84" height={ALTO - 33} fill="url(#pl-ceramico)" />
    {/* Ventanales de colores en la pared del fondo */}
    {Array.from({ length: 14 }, (_, k) => <rect key={k} x={6 + k * 5.4} y="0.6" width="5" height="2.6" className={k % 2 ? 'pl-vidrio' : 'pl-vidrio ambar'} />)}
    {/* Entrada al patio */}
    <rect className="pl-puerta" x="82" y="0" width="9" height="1.6" /><text className="pl-rotulo" x="86.5" y="4.4" textAnchor="middle">al patio</text>
    {/* Pared azul con los boxes */}
    <rect className="pl-pared-azul" x="96.5" y="30" width="3.5" height={ALTO - 30} />
    <text className="pl-rotulo" x="94.5" y="33" textAnchor="end">boxes</text>
    {/* Columna */}
    <rect className="pl-columna" x="47" y="31" width="3" height="3" />
    {/* Barra con las banquetas y la caja */}
    <rect className="pl-barra" x="9" y="56.5" width="44" height="6.5" rx="0.8" />
    <text className="pl-rotulo claro" x="27" y="61" textAnchor="middle">BARRA</text>
    {/* La caja, en la punta derecha de la barra */}
    <rect className="pl-caja" x="46" y="57.3" width="6.2" height="4.8" rx="0.5" /><text className="pl-rotulo claro" x="49.1" y="60.6" textAnchor="middle">caja</text>
    {[21, 28, 35, 42, 49].map((x, k) => <g key={x} className="pl-banqueta"><rect x={x - 1.8} y="51.2" width="3.6" height="3.6" rx="0.6" /><text x={x} y="53.8" textAnchor="middle">{k + 1}</text></g>)}
    {/* Heladera: contra la pared de la izquierda, más arriba que la barra */}
    <rect className="pl-heladera" x="1.5" y="40" width="6.5" height="8" rx="0.5" /><text className="pl-rotulo" x="1.5" y="50.2" textAnchor="start">heladera</text>

  </>
}

/** El patio, en L: el pasillo junto a la pared de vitrales del salón (termina en el deck) y el patio grande de ripio,
 *  con el domo al fondo y el pasto a la derecha. Lo que queda fuera de la L son plantas. */
function DecoPatio() {
  return <>
    <pattern id="pl-ripio" width="3" height="3" patternUnits="userSpaceOnUse"><circle cx=".8" cy=".9" r=".35" className="pl-piedra" /><circle cx="2.2" cy="2.1" r=".3" className="pl-piedra" /></pattern>
    {/* Fuera de la L: pinos y plantas */}
    <rect className="pl-cerco" x="0" y="0" width={ANCHO} height={ALTO} />
    {Array.from({ length: 6 }, (_, k) => <circle key={k} className="pl-planta" cx={68 + (k % 3) * 11} cy={7 + Math.floor(k / 3) * 13} r="5.5" />)}
    {/* La L de ripio */}
    <path className="pl-ripio-fondo" d="M42 0H66V34H100V64H0V34H42Z" />
    <path d="M42 0H66V34H100V64H0V34H42Z" fill="url(#pl-ripio)" />
    {/* El salón, con los vitrales en la pared del pasillo y del patio */}
    <rect className="pl-pared-salon" x="0" y="0" width="42" height="34" />
    <text className="pl-rotulo claro grande" x="20" y="18" textAnchor="middle">SALÓN</text>
    {Array.from({ length: 6 }, (_, k) => <rect key={`v${k}`} x="40.3" y={2 + k * 5} width="1.7" height="4.4" className={k % 2 ? 'pl-vidrio' : 'pl-vidrio ambar'} />)}
    {Array.from({ length: 5 }, (_, k) => <rect key={`h${k}`} x={2 + k * 5} y="32.3" width="4.4" height="1.7" className={k % 2 ? 'pl-vidrio' : 'pl-vidrio ambar'} />)}
    <rect className="pl-puerta" x="29" y="32" width="9" height="2" /><text className="pl-rotulo claro" x="33.5" y="30.6" textAnchor="middle">puerta</text>
    {/* Deck al final del pasillo */}
    <rect className="pl-deck" x="43" y="0.8" width="22" height="9" rx=".5" />
    {Array.from({ length: 3 }, (_, k) => <line key={k} className="pl-deck-tabla" x1="43" x2="65" y1={3.2 + k * 2.4} y2={3.2 + k * 2.4} />)}
    <text className="pl-rotulo" x="62" y="12" textAnchor="end">deck</text>
    {/* Pasto con los troncos de borde */}
    <rect className="pl-pasto" x="88" y="35" width="12" height="29" />
    <rect className="pl-tronco" x="87" y="36" width="1.2" height="27" rx=".6" />
    <text className="pl-rotulo" x="94" y="50" textAnchor="middle">pasto</text>
    {/* El domo, al fondo del patio */}
    <circle className="pl-domo" cx="22" cy="57" r="6.5" />
    <path className="pl-domo-lineas" d="M15.5 57h13M22 50.5v13M17.4 52.4l9.2 9.2M26.6 52.4l-9.2 9.2" />
    <text className="pl-rotulo claro" x="22" y="58" textAnchor="middle">domo</text>
    {/* Guirnaldas de luces */}
    <path className="pl-luces" d="M44 2 Q54 18 64 30 M2 37 Q40 44 86 37" />
    {[[48, 9], [55, 20], [61, 27], [14, 39.6], [36, 41.3], [58, 41], [78, 38.6]].map(([x, y], k) => <circle key={k} className="pl-foco" cx={x} cy={y} r=".6" />)}
  </>
}

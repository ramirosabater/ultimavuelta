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
const ARRANQUE: { x: number; y: number; f: Forma }[] = [
  { x: 12, y: 41, f: 'cuadrada' }, { x: 24, y: 41, f: 'cuadrada' }, { x: 36, y: 43, f: 'cuadrada' }, { x: 60, y: 42, f: 'cuadrada' },
  { x: 11, y: 10, f: 'larga' }, { x: 27, y: 10, f: 'cuadrada' }, { x: 40, y: 10, f: 'cuadrada' }, { x: 57, y: 9, f: 'larga' }, { x: 74, y: 11, f: 'cuadrada' },
  { x: 12, y: 25, f: 'larga' }, { x: 30, y: 25, f: 'cuadrada' }, { x: 46, y: 23, f: 'cuadrada' }, { x: 64, y: 25, f: 'cuadrada' },
  { x: 90, y: 42, f: 'box' }, { x: 90, y: 54, f: 'box' }, { x: 77, y: 50, f: 'redonda' },
]
export function lugarDe(m: Pick<Mesa, 'plano_x' | 'plano_y' | 'forma'>, i: number) {
  if (m.plano_x != null && m.plano_y != null) return { x: Number(m.plano_x), y: Number(m.plano_y), f: (m.forma ?? 'cuadrada') as Forma }
  const a = ARRANQUE[i] ?? { x: 8 + ((i - ARRANQUE.length) % 8) * 10, y: 34, f: 'cuadrada' as Forma }
  return { x: a.x, y: a.y, f: (m.forma && m.forma !== 'cuadrada' ? m.forma : a.f) as Forma }
}
const medida = (f: Forma) => f === 'larga' ? { w: 13, h: 6.5 } : f === 'redonda' ? { w: 8, h: 8 } : f === 'box' ? { w: 6, h: 7 } : { w: 7.5, h: 7.5 }
const limitar = (v: number, min: number, max: number) => Math.min(max, Math.max(min, v))

export interface InfoMesa { estado: string; texto?: string; total?: string; llama?: boolean; junta?: string }

export function PlanoSalon({ mesas, sel, onSel, info, acomodar, onMover }: {
  mesas: Mesa[]; sel: number | null; onSel: (id: number) => void; info: (m: Mesa) => InfoMesa
  acomodar: boolean; onMover: (m: Mesa, x: number, y: number, forma: Forma) => void
}) {
  const svg = useRef<SVGSVGElement>(null)
  const [arrastre, setArrastre] = useState<{ id: number; dx: number; dy: number; x: number; y: number; movio: boolean } | null>(null)
  const punto = (e: PE) => {
    const s = svg.current!, p = s.createSVGPoint(); p.x = e.clientX; p.y = e.clientY
    const q = p.matrixTransform(s.getScreenCTM()!.inverse()); return { x: q.x, y: q.y }
  }
  const ordenadas = [...mesas].sort((a, b) => a.numero - b.numero)

  return <div className="plano-wrap">
    <svg ref={svg} className={`plano${acomodar ? ' acomodando' : ''}`} viewBox={`0 0 ${ANCHO} ${ALTO}`} role="group" aria-label="Plano del salón"
      onPointerMove={(e) => { if (!arrastre) return; const p = punto(e); const x = p.x - arrastre.dx, y = p.y - arrastre.dy
        setArrastre({ ...arrastre, x, y, movio: arrastre.movio || Math.hypot(x - arrastre.x, y - arrastre.y) > 0.8 }) }}
      onPointerUp={() => {
        if (!arrastre) return
        const m = mesas.find((x) => x.id === arrastre.id)!, i = ordenadas.indexOf(m), l = lugarDe(m, i)
        if (arrastre.movio) onMover(m, Math.round(limitar(arrastre.x, 4, ANCHO - 4) * 10) / 10, Math.round(limitar(arrastre.y, 4, ALTO - 4) * 10) / 10, l.f)
        else onMover(m, l.x, l.y, FORMAS[(FORMAS.indexOf(l.f) + 1) % FORMAS.length])
        setArrastre(null)
      }}>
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
      <rect className="pl-barra" x="1" y="56.5" width="44" height="6.5" rx="0.8" />
      <text className="pl-rotulo claro" x="23" y="61" textAnchor="middle">BARRA</text>
      <rect className="pl-caja" x="2" y="57.3" width="6" height="4.8" rx="0.5" /><text className="pl-rotulo claro" x="5" y="60.6" textAnchor="middle">caja</text>
      {[13, 20, 27, 34, 41].map((x, k) => <g key={x} className="pl-banqueta"><rect x={x - 1.8} y="51.2" width="3.6" height="3.6" rx="0.6" /><text x={x} y="53.8" textAnchor="middle">{k + 1}</text></g>)}
      <rect className="pl-heladera" x="47" y="56.5" width="5" height="6.5" rx="0.5" /><text className="pl-rotulo" x="49.5" y="55.3" textAnchor="middle">heladera</text>

      {ordenadas.map((m, i) => {
        const l = lugarDe(m, i), d = medida(l.f), arr = arrastre?.id === m.id ? arrastre : null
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
          {l.f === 'redonda' ? <circle className="pl-tabla" r={d.w / 2} /> : <rect className="pl-tabla" x={-d.w / 2} y={-d.h / 2} width={d.w} height={d.h} rx={l.f === 'box' ? 0.4 : 0.9} />}
          {l.f === 'box' && <rect className="pl-banco" x={d.w / 2 + 0.4} y={-d.h / 2} width="1.4" height={d.h} rx="0.3" />}
          <text className="pl-num" y={inf.total ? -0.2 : 1.4} textAnchor="middle">{m.numero}</text>
          {inf.total && <text className="pl-total" y="2.6" textAnchor="middle">{inf.total}</text>}
          {inf.junta && <text className="pl-total" y="2.6" textAnchor="middle">🔗 {inf.junta}</text>}
          {inf.llama && <circle className="pl-llama" cx={d.w / 2 - 0.6} cy={-d.h / 2 + 0.6} r="1.3" />}
        </g>
      })}
    </svg>
  </div>
}

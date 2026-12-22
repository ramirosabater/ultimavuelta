import { useCallback, useEffect, useMemo, useState } from 'react'
import { supabase } from './supabase'
import { plata } from './formato'

/** Promos: happy hour (precio), descuento %, lleva N paga M y combos. Las aplica la base al cargar el pedido;
 *  acá solo se muestran y se estima el total para el cliente y el mozo. */

export type TipoPromo = 'precio' | 'porcentaje' | 'nxm' | 'combo'
export interface PromoViva { id: number; nombre: string; tipo: TipoPromo; descripcion: string | null; hasta: string | null; n: number | null; m: number | null; valor: number | null }
export interface ComboVivo { id: number; nombre: string; descripcion: string | null; precio: number; lista: number; hasta: string | null; agotado: boolean }
export interface PromosVivas {
  promos: PromoViva[]
  precios: Record<string, { precio: number; promo: string }>
  nxm: Record<string, { id: number; n: number; m: number; promo: string }>
  combos: ComboVivo[]
}
const VACIO: PromosVivas = { promos: [], precios: {}, nxm: {}, combos: [] }

/** Las promos que valen ahora. Se refresca sola cada minuto (empiezan y terminan con la hora). */
export function usePromos() {
  const [vivas, setVivas] = useState<PromosVivas>(VACIO)
  const cargar = useCallback(async () => {
    const { data, error } = await supabase.rpc('promos_activas')
    if (!error && data) setVivas({ ...VACIO, ...(data as PromosVivas) })   // base sin la actualización: sin promos
  }, [])
  useEffect(() => { cargar(); const iv = window.setInterval(cargar, 60000); return () => window.clearInterval(iv) }, [cargar])
  return useMemo(() => ({ ...vivas, recargar: cargar }), [vivas, cargar])
}

/** Los combos se cargan en el carrito con id negativo, para no chocar con los productos */
export const idCombo = (c: { id: number }) => -c.id
export const esCombo = (id: number) => id < 0

/** Cartel corto de cada promo: "2x1", "Happy hour hasta 21:00"… */
export function etiquetaPromo(p: PromoViva) {
  const tipo = p.tipo === 'nxm' ? `${p.n}x${p.m}` : p.tipo === 'porcentaje' ? `−${Number(p.valor)} %` : p.tipo === 'combo' ? `Combo ${plata(Number(p.valor))}` : ''
  return { tipo, hasta: p.hasta ? `hasta las ${p.hasta}` : '' }
}

/** Total estimado de un carrito con los 2x1 / 3x2 aplicados (de cada N, se regalan los más baratos). */
export interface RegaloMesa { id: number; promo: string; n: number; m: number; llevan: number; quedan: number; productos: number[] | null }
/** Total estimado de un carrito con los 2x1 / 3x2 aplicados. Con «previas» (QR de la mesa) se cuenta lo que la mesa ya pidió:
 *  si pidieron 1 Honey en 2x1, la próxima sale de regalo. */
export function estimarTotal(lineas: { id: number; n: number; precio: number }[], vivas: PromosVivas, previas?: RegaloMesa[]) {
  if (previas) {
    let total = 0, regalo = 0
    const grupos = new Map<number, number[]>()
    for (const l of lineas) {
      total += l.n * l.precio
      const x = !esCombo(l.id) ? vivas.nxm[String(l.id)] : undefined
      if (!x) continue
      const g = grupos.get(x.id) ?? []; for (let i = 0; i < l.n; i++) g.push(l.precio); grupos.set(x.id, g)
    }
    for (const [id, ps] of grupos) {
      const x = Object.values(vivas.nxm).find((v) => v.id === id)!, antes = previas.find((r) => r.id === id)?.llevan ?? 0
      const libres = Math.floor((antes + ps.length) / x.n) * (x.n - x.m)
      ps.sort((a, b) => a - b).slice(0, libres).forEach((v) => { regalo += v })
    }
    return { total: total - regalo, regalo }
  }
  let total = 0
  const grupos = new Map<number, { n: number; m: number; precios: number[] }>()
  for (const l of lineas) {
    total += l.n * l.precio
    const x = !esCombo(l.id) ? vivas.nxm[String(l.id)] : undefined
    if (!x) continue
    const g = grupos.get(x.id) ?? { n: x.n, m: x.m, precios: [] }
    for (let i = 0; i < l.n; i++) g.precios.push(l.precio)
    grupos.set(x.id, g)
  }
  let regalo = 0
  for (const g of grupos.values()) {
    const ps = g.precios.sort((a, b) => b - a), completos = Math.floor(ps.length / g.n) * g.n
    for (let k = 0; k < completos; k++) if (k % g.n >= g.m) regalo += ps[k]
  }
  return { total: total - regalo, regalo }
}

/** 2x1 / 3x2: lo que se carga es lo que se PAGA; los de regalo se suman solos.
 *  2x1: piden 1 → salen 2. 3x2: piden 2 → salen 3. Devuelve cuántos salen en total. */
export function conRegalo(id: number, pagan: number, vivas: PromosVivas) {
  const x = !esCombo(id) ? vivas.nxm[String(id)] : undefined
  return x ? pagan + Math.floor(pagan / x.m) * (x.n - x.m) : pagan
}

export const DIAS_CORTOS = ['Dom', 'Lun', 'Mar', 'Mié', 'Jue', 'Vie', 'Sáb']

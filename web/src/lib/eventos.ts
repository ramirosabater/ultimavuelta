import { useCallback, useEffect, useRef, useState } from 'react'
import { rpc, useEnVivo } from './datos'
import { avisarChichito } from './chichito'
import { plata } from './formato'

/** Eventos con saldo cargado: el organizador deja una plata y las mesas del evento consumen de ahí. */
export interface EventoMesa { id: number; nombre: string; estado: string }
export type TipoConcepto = 'persona' | 'fijo' | 'consumo'
export interface EventoItem { id: number; producto_id: number | null; insumo_id: number | null; nombre: string; unidad: string; cantidad: number; tipo: TipoConcepto; consumido: number | null; costo_unit: number; precio_unit: number; gasto: boolean; gasto_id: number | null }
export interface Evento {
  id: number; nombre: string; organizador: string | null; telefono: string | null; nota: string | null; fecha: string
  estado: 'abierto' | 'cerrado'; creado: string; sobrante: number | null
  depositado: number; cobrado: number; abierto: number; disponible: number; saldo: number
  paquete: number; paquete_costo: number; items: EventoItem[]
  invitados: number | null; sector: string | null; horario: string | null; celiacos: string | null; vegetarianos: string | null; show: string | null
  menu: string | null; condiciones: string | null; emision: string | null; sena_pct: number
  mesas: EventoMesa[]; depositos: { id: number; total: number; medio: string; hora: string }[]
}

/** Cuánto se usó del saldo, en %, para la barrita (más de 100: se pasaron) */
export const usoPct = (e: Evento) => Number(e.depositado) > 0 ? Math.round((Number(e.cobrado) + Number(e.abierto) + Number(e.paquete ?? 0)) / Number(e.depositado) * 100) : 0
/** Evento con presupuesto que todavía no se pagó entero (ej.: solo la seña): no es que «se pasaron», es que falta cobrarles */
export const faltaPagar = (e: Evento) => Number(e.paquete ?? 0) > 0 && Number(e.depositado) < Number(e.paquete)
export const tonoEvento = (e: Evento) => faltaPagar(e) ? 'acc' : usoPct(e) >= 100 ? 'crit' : usoPct(e) >= 80 ? 'warn' : 'ok'
/** Cuánto pagaron del total (presupuesto + lo de las mesas), en % */
export const pagadoPct = (e: Evento) => { const t = Number(e.paquete ?? 0) + Number(e.cobrado) + Number(e.abierto); return t > 0 ? Math.round(Number(e.depositado) / t * 100) : 0 }

/** Los eventos (abiertos y los cerrados de los últimos 30 días), al día. Avisa (Chichito) al 80 % y al terminarse el saldo. */
export function useEventos(avisar = false) {
  const [lista, setLista] = useState<Evento[] | null>(null)
  const cargar = useCallback(async () => { try { setLista(await rpc<Evento[]>('eventos_estado')) } catch { setLista((x) => x ?? []) } }, [])
  useEffect(() => { cargar() }, [cargar])
  useEnVivo(['pedidos', 'tickets', 'mesas'], cargar, 15)
  const vistos = useRef<Record<string, true>>({})
  useEffect(() => {
    if (!avisar || !lista) return
    for (const e of lista) {
      if (e.estado !== 'abierto' || !(Number(e.depositado) > 0) || faltaPagar(e)) continue   // con el presupuesto sin pagar entero no hay saldo que avisar
      const p = usoPct(e), clave = (n: number) => `uv-evento-${e.id}-${n}`
      for (const tope of [100, 80]) {
        if (p < tope) continue
        let ya = false; try { ya = !!localStorage.getItem(clave(tope)) } catch { ya = !!vistos.current[clave(tope)] }
        if (!ya) {
          try { localStorage.setItem(clave(tope), '1') } catch { vistos.current[clave(tope)] = true }
          avisarChichito(tope === 100
            ? { titulo: `🎉 ${e.nombre}: se terminó el saldo`, texto: `Ya consumieron ${plata(Number(e.cobrado) + Number(e.abierto))} de ${plata(Number(e.depositado))}. Lo que sigan pidiendo se cobra aparte (o cargá más saldo).`, dice: `Atención: el evento ${e.nombre} se quedó sin saldo` }
            : { titulo: `🎉 ${e.nombre}: van por el ${p} %`, texto: `Quedan ${plata(Number(e.saldo))} de saldo. Avisale al organizador.`, dice: `El evento ${e.nombre} ya usó el ${p} por ciento del saldo` })
        }
        break
      }
    }
  }, [lista, avisar])
  return { lista, recargar: cargar }
}

/** Cuánto vale un concepto (a consumo: lo consumido si ya se empezó a contar) */
export const cantItem = (i: EventoItem) => i.tipo === 'consumo' && i.consumido != null ? Number(i.consumido) : Number(i.cantidad)

/** En qué está el evento: presupuesto, señado, pagado o cerrado */
export function etapa(e: Evento): { t: string; tono: 'ok' | 'warn' | 'crit' | 'acc' | '' } {
  if (e.estado === 'cerrado') return { t: 'Cerrado', tono: '' }
  const total = Number(e.paquete) || 0, dep = Number(e.depositado) || 0
  if (dep <= 0) return { t: 'Presupuesto', tono: 'warn' }
  if (total > 0 && dep >= total) return { t: 'Pagado', tono: 'ok' }
  return { t: total > 0 && dep >= total * (Number(e.sena_pct) || 30) / 100 ? 'Señado' : 'Seña parcial', tono: 'acc' }
}

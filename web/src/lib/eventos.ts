import { useCallback, useEffect, useRef, useState } from 'react'
import { rpc, useEnVivo } from './datos'
import { avisarChichito } from './chichito'
import { plata } from './formato'

/** Eventos con saldo cargado: el organizador deja una plata y las mesas del evento consumen de ahí. */
export interface EventoMesa { id: number; nombre: string; estado: string }
export interface EventoItem { id: number; producto_id: number | null; insumo_id: number | null; nombre: string; unidad: string; cantidad: number; costo_unit: number; precio_unit: number; gasto: boolean; gasto_id: number | null }
export interface Evento {
  id: number; nombre: string; organizador: string | null; telefono: string | null; nota: string | null; fecha: string
  estado: 'abierto' | 'cerrado'; creado: string; sobrante: number | null
  depositado: number; cobrado: number; abierto: number; disponible: number; saldo: number
  paquete: number; paquete_costo: number; items: EventoItem[]
  mesas: EventoMesa[]; depositos: { id: number; total: number; medio: string; hora: string }[]
}

/** Cuánto se usó del saldo, en %, para la barrita (más de 100: se pasaron) */
export const usoPct = (e: Evento) => Number(e.depositado) > 0 ? Math.round((Number(e.cobrado) + Number(e.abierto) + Number(e.paquete ?? 0)) / Number(e.depositado) * 100) : 0
export const tonoEvento = (e: Evento) => usoPct(e) >= 100 ? 'crit' : usoPct(e) >= 80 ? 'warn' : 'ok'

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
      if (e.estado !== 'abierto' || !(Number(e.depositado) > 0)) continue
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

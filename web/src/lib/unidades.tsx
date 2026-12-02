// Las unidades de medida (Stock → Unidades). Si la base todavía no tiene la tabla, se usan las de siempre.
import { useEffect, useState, type CSSProperties } from 'react'
import { supabase } from './supabase'
import { UNIDADES } from './tipos'

export interface Unidad { nombre: string; descripcion: string | null; tipo: 'peso' | 'volumen' | 'cantidad' | 'otro'; activa: boolean; orden: number }

let cache: Promise<string[]> | null = null
/** Se llama después de cambiar unidades, para que los selectores se enteren */
export function olvidarUnidades() { cache = null }
function traer() {
  cache ??= Promise.resolve(supabase.from('unidades').select('nombre').eq('activa', true).order('orden').order('nombre'))
    .then(({ data, error }) => (error || !data?.length ? UNIDADES : (data as { nombre: string }[]).map((u) => u.nombre)))
    .catch(() => UNIDADES)
  return cache
}

export function useUnidades() {
  const [lista, setLista] = useState<string[]>(UNIDADES)
  useEffect(() => { let vivo = true; traer().then((l) => { if (vivo) setLista(l) }); return () => { vivo = false } }, [])
  return lista
}

/** Selector de unidad: las activas, y la que ya tenía el artículo aunque esté pausada */
export function SelUnidad({ id, value, onChange, style }: { id?: string; value: string; onChange: (v: string) => void; style?: CSSProperties }) {
  const lista = useUnidades()
  const opciones = value && !lista.includes(value) ? [value, ...lista] : lista
  return <select id={id} aria-label="Unidad" value={value} onChange={(e) => onChange(e.target.value)} style={style}>
    {opciones.map((u) => <option key={u} value={u}>{u}</option>)}</select>
}

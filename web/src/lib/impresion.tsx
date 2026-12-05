import { useState } from 'react'

/** Dónde se imprimen los QR: en la tiquetera de 80 mm (lo normal en el bar) o en hoja A4. Cada equipo se acuerda. */
export type Impresora = 'tiquetera' | 'a4'
const CLAVE = 'uv-impresora-qr'
const leer = (): Impresora => { try { return localStorage.getItem(CLAVE) === 'a4' ? 'a4' : 'tiquetera' } catch { return 'tiquetera' } }
export function useImpresora() {
  const [modo, setModo] = useState<Impresora>(leer)
  const cambiar = (m: Impresora) => { setModo(m); try { localStorage.setItem(CLAVE, m) } catch { /* sin almacenamiento */ } }
  return [modo, cambiar] as const
}
export function ElegirImpresora({ modo, onCambio }: { modo: Impresora; onCambio: (m: Impresora) => void }) {
  return <div className="chips" role="group" aria-label="Dónde se imprime" id="impresora">
    <button className="chip" aria-pressed={modo === 'tiquetera'} onClick={() => onCambio('tiquetera')}>🧾 Tiquetera 80 mm</button>
    <button className="chip" aria-pressed={modo === 'a4'} onClick={() => onCambio('a4')}>📄 Hoja A4</button>
  </div>
}
/** En la tiquetera: márgenes chicos (la regla de página vale solo mientras está esta pantalla) */
export const EstiloTiquetera = () => <style>{'@page { margin: 2mm 3mm; }'}</style>

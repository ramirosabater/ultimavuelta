/** Diseño de temporada de la carta del QR. Navidad: del 1 de diciembre al 6 de enero (Reyes).
 *  Para probar: ?tema=navidad o ?tema=normal en la dirección. */
export type Temporada = 'navidad' | null

export function temporada(hoy = new Date()): Temporada {
  try {
    const t = new URLSearchParams(window.location.search).get('tema')
    if (t === 'navidad') return 'navidad'
    if (t === 'normal') return null
  } catch { /* sin ventana */ }
  const m = hoy.getMonth(), d = hoy.getDate()
  return (m === 11) || (m === 0 && d <= 6) ? 'navidad' : null
}

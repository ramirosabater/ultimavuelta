// Timbres cortos con el audio del navegador (sin archivos). El navegador no deja sonar hasta que se toca la pantalla.

let ctx: AudioContext | null = null
export function audio() {
  const AC = window.AudioContext ?? (window as unknown as { webkitAudioContext?: typeof AudioContext }).webkitAudioContext
  if (!AC) return null
  ctx ??= new AC()
  if (ctx.state === 'suspended') ctx.resume().catch(() => {})
  return ctx
}
/** ¿Ya se puede sonar? (se tocó la pantalla al menos una vez) */
export const sonidoListo = () => audio()?.state === 'running'

/** Unas notas cortas, tipo timbre */
export function timbre(notas: number[], volumen = 0.35) {
  const a = audio(); if (!a || a.state !== 'running') return
  notas.forEach((f, i) => {
    const t = a.currentTime + i * 0.16, o = a.createOscillator(), g = a.createGain()
    o.type = 'sine'; o.frequency.value = f
    g.gain.setValueAtTime(0.0001, t); g.gain.exponentialRampToValueAtTime(volumen, t + 0.02); g.gain.exponentialRampToValueAtTime(0.0001, t + 0.45)
    o.connect(g).connect(a.destination); o.start(t); o.stop(t + 0.5)
  })
}

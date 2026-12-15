// "No soy un robot" con Cloudflare Turnstile. Supabase lo verifica al entrar y al pedir una contraseña nueva.
// Se activa poniendo VITE_TURNSTILE_SITE_KEY (la clave del sitio) en Netlify; sin esa clave no aparece.
import { forwardRef, useEffect, useImperativeHandle, useRef } from 'react'

declare global {
  interface Window {
    turnstile?: {
      render: (el: HTMLElement, o: Record<string, unknown>) => string
      reset: (id?: string) => void
      remove: (id: string) => void
    }
  }
}

export const CLAVE_CAPTCHA = (import.meta.env.VITE_TURNSTILE_SITE_KEY as string | undefined)?.trim() || ''
const SCRIPT = 'https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit'
let cargando: Promise<void> | null = null
function cargar() {
  cargando ??= new Promise((ok, mal) => {
    if (window.turnstile) { ok(); return }
    const s = document.createElement('script')
    s.src = SCRIPT; s.async = true; s.defer = true
    s.onload = () => ok(); s.onerror = () => { cargando = null; mal(new Error('No se pudo cargar la verificación. Revisá la conexión.')) }
    document.head.appendChild(s)
  })
  return cargando
}

export interface CaptchaRef { reiniciar: () => void }

/** Qué quiere decir el código de error de Turnstile. config: es un problema de configuración (no del que entra). */
export function explicarError(codigo: string): { msg: string; config: boolean } {
  const c = String(codigo || '')
  const h = window.location.hostname
  if (/^1101(00|10)/.test(c) || /^4000(20|70)/.test(c)) return { config: true, msg: `La clave del sitio de Cloudflare no es válida (código ${c}). En Netlify, revisá que VITE_TURNSTILE_SITE_KEY tenga la "Site Key" (no la Secret) y volvé a publicar.` }
  if (/^1102/.test(c)) return { config: true, msg: `Cloudflare no tiene autorizado este sitio (código ${c}). En Cloudflare → Turnstile → el widget → Hostname Management, agregá ${h}.` }
  if (/^1105/.test(c)) return { config: false, msg: `Este navegador es muy viejo para la verificación (código ${c}). Actualizalo o probá con otro.` }
  if (/^2005/.test(c)) return { config: false, msg: `No se pudo cargar el cuadrito de verificación (código ${c}). Si hay un bloqueador de anuncios o un antivirus que filtra páginas, probá desactivarlo para este sitio.` }
  if (/^(3|6)\d{5}/.test(c)) return { config: false, msg: `Cloudflare no pudo verificar este navegador (código ${c}). Tocá "Reintentar". Si sigue: revisá que la fecha y hora de la compu estén bien, recargá la página (Ctrl + F5), desactivá extensiones o bloqueadores para este sitio, o probá en incógnito u otro navegador.` }
  return { config: false, msg: `La verificación falló${c ? ` (código ${c})` : ''}. Tocá "Reintentar".` }
}

/** El cuadrito de verificación. onToken recibe el código (o '' si venció o falló). */
export const Captcha = forwardRef<CaptchaRef, { onToken: (t: string) => void; onError?: (m: string, config: boolean) => void }>(function Captcha({ onToken, onError }, ref) {
  const caja = useRef<HTMLDivElement>(null)
  const id = useRef<string | null>(null)
  const cb = useRef({ onToken, onError })
  const intentos = useRef(0)   // reintentos solos ante fallas pasajeras (300xxx / 600xxx)
  cb.current = { onToken, onError }
  useImperativeHandle(ref, () => ({ reiniciar: () => { intentos.current = 0; cb.current.onToken(''); if (id.current && window.turnstile) window.turnstile.reset(id.current) } }), [])
  useEffect(() => {
    if (!CLAVE_CAPTCHA) return
    let vivo = true
    cargar().then(() => {
      if (!vivo || !caja.current || !window.turnstile) return
      id.current = window.turnstile.render(caja.current, {
        sitekey: CLAVE_CAPTCHA, language: 'es', theme: 'auto', size: 'flexible',
        callback: (t: string) => { intentos.current = 0; cb.current.onToken(t) },
        'expired-callback': () => cb.current.onToken(''),
        'timeout-callback': () => cb.current.onToken(''),
        'error-callback': (codigo: string) => {
          cb.current.onToken('')
          // Las fallas "genéricas" del navegador suelen pasar solas: se reintenta hasta 3 veces antes de mostrar el aviso
          if (/^(3|6)\d{5}/.test(String(codigo)) && intentos.current < 3) {
            intentos.current++
            window.setTimeout(() => { if (vivo && id.current && window.turnstile) window.turnstile.reset(id.current) }, 1200 * intentos.current)
            return true
          }
          const e = explicarError(codigo); cb.current.onError?.(e.msg, e.config); return true
        },
        'retry': 'never',
      })
    }).catch((e: Error) => cb.current.onError?.(e.message, false))
    return () => { vivo = false; if (id.current && window.turnstile) window.turnstile.remove(id.current); id.current = null }
  }, [])
  if (!CLAVE_CAPTCHA) return null
  return <div className="captcha" ref={caja} aria-label="Verificación: no soy un robot" />
})

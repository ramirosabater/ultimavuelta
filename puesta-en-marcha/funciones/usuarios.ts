// Versión en un solo archivo para pegar en Supabase → Edge Functions → Deploy a new function → Via Editor (nombre: usuarios).
// Se genera con scripts/empaquetar-funciones.py desde supabase/functions/usuarios/: si cambia aquello, regenerar este.
// Función "usuarios": un dueño da de alta a alguien en el sistema o le cambia la contraseña.
//   accion 'invitar' (o sin accion): por mail; le llega un mail para elegir su contraseña.
//   accion 'crear': con usuario y contraseña, sin mail (mozos, cocina, la tablet de la barra).
//     Por dentro el usuario es un mail que no existe (usuario@usuarios.ultimavuelta.app): no se manda nada.
//   accion 'clave': el dueño le pone una contraseña nueva a alguien (los que no tienen mail no pueden recuperarla solos).
// Crear usuarios necesita la clave de servicio, por eso se hace acá y no desde el navegador.
// Rol, nombre y alta/baja de un usuario existente se cambian directo desde la app (lo permiten los permisos de admin).
import { createClient, type SupabaseClient } from 'npm:@supabase/supabase-js@2'

// ---- supabase/functions/_compartido/comun.ts ----
// Utilidades compartidas por las funciones de Supabase de Última Vuelta

const env = (k: string, def = '') => Deno.env.get(k) ?? def

const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
}
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, 'Content-Type': 'application/json' } })

/** Cliente con permisos completos (service role): solo dentro de las funciones, nunca en el navegador */
const admin = (): SupabaseClient =>
  createClient(env('SUPABASE_URL'), env('SUPABASE_SERVICE_ROLE_KEY'), { auth: { persistSession: false } })

/** Cliente que actúa como el usuario que llama: la base aplica sus permisos */
const comoUsuario = (req: Request): SupabaseClient =>
  createClient(env('SUPABASE_URL'), env('SUPABASE_ANON_KEY'), {
    auth: { persistSession: false },
    global: { headers: { Authorization: req.headers.get('Authorization') ?? '' } },
  })

type Rol = 'admin' | 'encargado' | 'mozo' | 'cocina' | 'barra'

/** Quién llama: su perfil activo, o null si no está autorizado */
async function quienLlama(req: Request): Promise<{ id: string; rol: Rol; nombre: string } | null> {
  const token = (req.headers.get('Authorization') ?? '').replace(/^Bearer\s+/i, '')
  if (!token) return null
  const db = admin()
  const { data, error } = await db.auth.getUser(token)
  if (error || !data.user) return null
  const { data: p } = await db.from('perfiles').select('rol, activo, nombre').eq('id', data.user.id).maybeSingle()
  if (!p || !p.activo) return null
  return { id: data.user.id, rol: p.rol as Rol, nombre: p.nombre }
}

const esGestion = (rol: Rol) => rol === 'admin' || rol === 'encargado'

// ---- la función ----
interface Pedido { accion?: string; email?: string; nombre?: string; rol?: string; usuario?: string; clave?: string; id?: string }
const ROLES = ['admin', 'encargado', 'mozo', 'cocina', 'barra']
/** Igual que en web/src/lib/usuarios.ts */
const DOMINIO = 'usuarios.ultimavuelta.app'

const errClave = (m: string) => /password|weak|characters/i.test(m)
  ? 'La contraseña es muy corta o muy simple: usá al menos 6 caracteres.' : m

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors })
  const quien = await quienLlama(req)
  if (!quien || quien.rol !== 'admin') return json({ error: 'Solo un dueño puede dar de alta usuarios o cambiar contraseñas.' }, 403)

  const p = await req.json().catch(() => ({})) as Pedido
  const accion = p.accion ?? 'invitar'
  const db = admin()

  if (accion === 'clave') {
    const clave = p.clave ?? ''
    if (!p.id) return json({ error: 'Falta a quién.' }, 400)
    if (clave.length < 6) return json({ error: 'La contraseña tiene que tener al menos 6 caracteres.' }, 400)
    const { error } = await db.auth.admin.updateUserById(p.id, { password: clave })
    if (error) return json({ error: `No se pudo cambiar: ${errClave(error.message)}` }, 400)
    return json({ mensaje: 'Contraseña cambiada.' })
  }

  const nombre = (p.nombre ?? '').trim()
  if (!nombre) return json({ error: 'Falta el nombre.' }, 400)
  if (!ROLES.includes(p.rol ?? '')) return json({ error: 'Rol desconocido.' }, 400)

  if (accion === 'crear') {
    const usuario = (p.usuario ?? '').trim().toLowerCase()
    const clave = p.clave ?? ''
    if (!/^[a-z0-9._-]{2,30}$/.test(usuario)) return json({ error: 'El usuario va sin espacios ni tildes: letras, números, punto o guion (ej.: juan, mozo1, cocina).' }, 400)
    if (clave.length < 6) return json({ error: 'La contraseña tiene que tener al menos 6 caracteres.' }, 400)
    const email = `${usuario}@${DOMINIO}`
    const { data, error } = await db.auth.admin.createUser({ email, password: clave, email_confirm: true, user_metadata: { nombre } })
    if (error || !data.user) {
      const yaExiste = /already|registered|exists/i.test(error?.message ?? '')
      return json({ error: yaExiste ? `Ya hay un usuario "${usuario}". Elegí otro.` : `No se pudo crear: ${errClave(error?.message ?? '')}` }, 400)
    }
    const { error: e1 } = await db.from('perfiles').upsert({ id: data.user.id, nombre, email, rol: p.rol, activo: true })
    if (e1) return json({ error: `Se creó pero no se pudo crear el perfil: ${e1.message}` }, 500)
    return json({ id: data.user.id, mensaje: `Listo: ${nombre} entra con el usuario "${usuario}" y la contraseña que pusiste.` })
  }

  const email = (p.email ?? '').trim().toLowerCase()
  if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email)) return json({ error: 'El mail no es válido.' }, 400)
  const { data, error } = await db.auth.admin.inviteUserByEmail(email, {
    redirectTo: env('APP_URL', 'https://ultimavuelta.netlify.app') + '/elegir-clave',
    data: { nombre },
  })
  if (error || !data.user) {
    const yaExiste = /already|registered|exists/i.test(error?.message ?? '')
    return json({ error: yaExiste ? 'Ya existe un usuario con ese mail.' : `No se pudo invitar: ${error?.message}` }, 400)
  }
  const { error: e1 } = await db.from('perfiles').upsert({ id: data.user.id, nombre, email, rol: p.rol, activo: true })
  if (e1) return json({ error: `Se invitó pero no se pudo crear el perfil: ${e1.message}` }, 500)
  return json({ id: data.user.id, email, mensaje: `Le mandamos a ${email} un mail para que elija su contraseña.` })
})

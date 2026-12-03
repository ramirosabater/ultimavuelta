// Lo mínimo de Supabase que necesitan las funciones con Deno en la PC:
//   /auth/v1/user → el usuario del JWT de prueba · /rest/v1/* → el PostgREST local
import { createServer, request } from 'node:http'
import { createHmac } from 'node:crypto'
import { SECRETO } from './jwt.mjs'
const PGRST = { host: 'localhost', port: 54330 }
function leerJwt(t) {
  const [a, b, f] = (t || '').split('.')
  if (!f || createHmac('sha256', SECRETO).update(`${a}.${b}`).digest('base64url') !== f) return null
  return JSON.parse(Buffer.from(b, 'base64url').toString())
}
const usuariosAdmin = []
createServer((req, res) => {
  if (req.url.startsWith('/auth/v1/user')) {
    const c = leerJwt((req.headers.authorization || '').replace(/^Bearer\s+/i, ''))
    res.writeHead(c?.sub ? 200 : 401, { 'Content-Type': 'application/json' })
    res.end(JSON.stringify(c?.sub ? { id: c.sub, aud: 'authenticated', role: c.role, email: `${c.sub}@prueba.local` } : { msg: 'invalid JWT' })); return
  }
  // Alta y cambio de contraseña de usuarios (función "usuarios"): devuelve un usuario que ya existe en auth.users de prueba
  if (req.url.startsWith('/auth/v1/admin/users')) {
    let cuerpo = ''; req.on('data', (c) => { cuerpo += c }); req.on('end', () => {
      const b = JSON.parse(cuerpo || '{}'); usuariosAdmin.push({ metodo: req.method, url: req.url, ...b })
      if (usuariosAdmin.filter((u) => u.metodo === 'POST' && u.email === b.email).length > 1) { res.writeHead(422, { 'Content-Type': 'application/json' }); res.end(JSON.stringify({ code: 422, msg: 'A user with this email address has already been registered' })); return }
      res.writeHead(200, { 'Content-Type': 'application/json' })
      res.end(JSON.stringify({ id: process.env.USUARIO_NUEVO || '00000000-0000-0000-0000-000000000009', aud: 'authenticated', email: b.email, user_metadata: b.user_metadata ?? {} }))
    }); return
  }
  if (req.url.startsWith('/__usuarios')) { res.writeHead(200, { 'Content-Type': 'application/json' }); res.end(JSON.stringify(usuariosAdmin)); return }
  if (req.url.startsWith('/rest/v1')) {
    const p = request({ ...PGRST, path: req.url.replace(/^\/rest\/v1/, '') || '/', method: req.method, headers: { ...req.headers, host: 'localhost' } }, (r) => { res.writeHead(r.statusCode, r.headers); r.pipe(res) })
    req.pipe(p); return
  }
  res.writeHead(404); res.end()
}).listen(Number(process.env.PORT || 54332), () => console.log('mock supabase listo'))

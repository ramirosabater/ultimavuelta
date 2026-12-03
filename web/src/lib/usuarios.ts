/** Los usuarios sin mail (mozos, cocina…) son por dentro un mail que no existe: usuario@este dominio.
 *  Igual que en supabase/functions/usuarios/index.ts */
export const DOMINIO_USUARIOS = 'usuarios.ultimavuelta.app'

/** Lo que se escribe al entrar: un mail, o un usuario sin mail */
export const mailDeIngreso = (s: string) => { const t = s.trim().toLowerCase(); return t.includes('@') ? t : `${t}@${DOMINIO_USUARIOS}` }

/** El usuario (sin el dominio) si es un usuario sin mail; si no, null */
export const usuarioSinMail = (email: string | null | undefined) =>
  email && email.toLowerCase().endsWith('@' + DOMINIO_USUARIOS) ? email.slice(0, -DOMINIO_USUARIOS.length - 1) : null

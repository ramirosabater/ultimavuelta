import { useState } from 'react'
import { tabla, useConsulta } from '../../lib/datos'
import { invocar, supabase } from '../../lib/supabase'
import { ROLES, type Perfil, type Rol } from '../../lib/tipos'
import { usuarioSinMail } from '../../lib/usuarios'
import { useAuth } from '../../auth/AuthProvider'
import { SubNavAdmin } from './nav'
import { Cabeza, Modal, Pill, useAccion } from '../../components/ui'

export default function Usuarios() {
  const { perfil: yo } = useAuth()
  const d = useConsulta(() => tabla<Perfil[]>(supabase.from('perfiles').select('*').order('activo', { ascending: false }).order('nombre')))
  const [nuevo, setNuevo] = useState(false)
  const [clave, setClave] = useState<Perfil | null>(null)
  const { correr } = useAccion()
  if (d.error) return <div className="aviso bad">{d.error}</div>
  async function cambiar(p: Perfil, cambio: Partial<Perfil>, ok: string) {
    await correr(async () => { const { error } = await supabase.from('perfiles').update(cambio).eq('id', p.id); if (error) throw new Error(error.message); d.recargar() }, ok)
  }
  return <>
    <Cabeza etiqueta="Administración" titulo="Usuarios"><button className="btn pri" id="u-nuevo" data-ayuda="invitar" onClick={() => setNuevo(true)}>＋ Nuevo usuario</button></Cabeza>
    <SubNavAdmin />
    <section className="panel" style={{ marginBottom: 16 }}>
      <p className="muted" style={{ fontSize: 13, margin: '0 0 10px', maxWidth: '72ch' }}>Cada uno entra con su mail o su usuario y su contraseña, y ve solo lo suyo. Los que no tienen mail (mozos, cocina, la tablet de la barra) entran con un usuario que les creás acá; si se olvidan la contraseña, se la cambiás vos. Si alguien deja de trabajar, desactivalo: no puede entrar más pero queda su historia (mesas, ventas).</p>
      {!d.datos ? <p className="cargando">Cargando…</p> : <div className="tbl-wrap"><table id="u-tabla"><thead><tr><th>Nombre</th><th>Mail o usuario</th><th>Rol</th><th>Estado</th><th /></tr></thead><tbody>
        {d.datos.map((p) => { const u = usuarioSinMail(p.email); return <tr key={p.id} style={p.activo ? undefined : { opacity: 0.55 }}>
          <td><b>{p.nombre}</b>{p.id === yo?.id && <span className="muted"> (vos)</span>}</td>
          <td className="muted">{u ? <>👤 <b className="mono">{u}</b> <small>(sin mail)</small></> : p.email}</td>
          <td><select aria-label={`Rol de ${p.nombre}`} value={p.rol} disabled={p.id === yo?.id} style={{ width: 'auto' }} onChange={(e) => cambiar(p, { rol: e.target.value as Rol }, 'Rol cambiado')}>
            {Object.entries(ROLES).map(([k, r]) => <option key={k} value={k}>{r.nombre}</option>)}</select></td>
          <td>{p.activo ? <Pill tono="ok">Activo</Pill> : <Pill>Inactivo</Pill>}</td>
          <td className="r" style={{ whiteSpace: 'nowrap' }}>{p.id !== yo?.id && <>
            <button className="btn sm ghost" onClick={() => setClave(p)}>Cambiar contraseña</button>
            <button className="btn sm ghost" onClick={() => cambiar(p, { activo: !p.activo }, p.activo ? 'Usuario desactivado' : 'Usuario activado')}>{p.activo ? 'Desactivar' : 'Activar'}</button></>}</td></tr> })}
      </tbody></table></div>}
    </section>
    <section className="panel"><h3 style={{ marginBottom: 8 }}>Qué ve cada rol</h3><div className="rows">
      {Object.entries(ROLES).map(([k, r]) => <div className="row" key={k}><b style={{ minWidth: 110 }}>{r.nombre}</b><span className="grow muted">{r.texto}</span></div>)}</div></section>
    {nuevo && <Nuevo onCerrar={() => { setNuevo(false); d.recargar() }} />}
    {clave && <CambiarClave p={clave} onCerrar={() => setClave(null)} />}
  </>
}

/** Usuario sugerido a partir del nombre: "Juan Pérez" → "juan" */
const sugerir = (nombre: string) => nombre.trim().split(/\s+/)[0]?.normalize('NFD').replace(/[̀-ͯ]/g, '').toLowerCase().replace(/[^a-z0-9._-]/g, '') ?? ''

function Nuevo({ onCerrar }: { onCerrar: () => void }) {
  const [modo, setModo] = useState<'usuario' | 'mail'>('usuario')
  const [f, setF] = useState({ nombre: '', email: '', usuario: '', clave: '', rol: 'mozo' as Rol })
  const [tocoUsuario, setTocoUsuario] = useState(false)
  const [err, setErr] = useState('')
  const [hecho, setHecho] = useState<string | null>(null)
  const { correr, ocupado } = useAccion()
  const usuario = tocoUsuario ? f.usuario : sugerir(f.nombre)
  const usuarioOk = /^[a-z0-9._-]{2,30}$/.test(usuario)
  const listo = !!f.nombre.trim() && (modo === 'mail' ? /^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(f.email.trim()) : usuarioOk && f.clave.length >= 6)

  async function guardar() {
    setErr('')
    let msj = ''
    await correr(async () => {
      const cuerpo = modo === 'mail' ? { accion: 'invitar', nombre: f.nombre, email: f.email, rol: f.rol } : { accion: 'crear', nombre: f.nombre, usuario, clave: f.clave, rol: f.rol }
      const { data, error } = await invocar<{ mensaje: string }>('usuarios', cuerpo)
      if (error) { setErr(error); throw new Error(error) }
      msj = data?.mensaje ?? 'Listo.'
    }) && setHecho(msj)
  }

  if (hecho) return <Modal titulo="Usuario creado" onCerrar={onCerrar} pie={<><span className="grow" /><button className="btn pri" onClick={onCerrar}>Listo</button></>}>
    <div className="aviso ok" id="u-hecho">{hecho}</div>
    {modo === 'usuario' && <div className="panel" style={{ fontSize: 17 }}>
      <div>Usuario: <b className="mono">{usuario}</b></div><div>Contraseña: <b className="mono">{f.clave}</b></div>
      <p className="muted" style={{ fontSize: 13, margin: '8px 0 0' }}>Pasáselos a {f.nombre.trim()}. Entra en la app escribiendo el usuario donde dice "Mail o usuario". Si se la olvida, se la cambiás desde acá.</p></div>}
  </Modal>

  return <Modal titulo="Nuevo usuario" onCerrar={onCerrar} pie={<><span className="grow" />
    <button className="btn pri" id="u-ok" disabled={ocupado || !listo} onClick={guardar}>{modo === 'mail' ? 'Mandar invitación' : 'Crear usuario'}</button></>}>
    <div className="opts" id="u-modo" style={{ marginBottom: 10 }}>
      <button type="button" className="opt" aria-pressed={modo === 'usuario'} onClick={() => setModo('usuario')}>👤 Usuario y contraseña<small className="muted" style={{ display: 'block', fontWeight: 400 }}>Sin mail: mozos, cocina, tablet</small></button>
      <button type="button" className="opt" aria-pressed={modo === 'mail'} onClick={() => setModo('mail')}>✉️ Por mail<small className="muted" style={{ display: 'block', fontWeight: 400 }}>Le llega un link para elegir su contraseña</small></button>
    </div>
    <label className="campo">Nombre<input id="u-nom" value={f.nombre} onChange={(e) => setF({ ...f, nombre: e.target.value })} placeholder="Ej.: Juan, Cocina, Tablet barra" autoFocus /></label>
    {modo === 'mail'
      ? <label className="campo">Mail<input id="u-mail" type="email" value={f.email} onChange={(e) => setF({ ...f, email: e.target.value })} /></label>
      : <div className="two">
        <label className="campo">Usuario (para entrar)<input id="u-usuario" autoCapitalize="none" autoCorrect="off" spellCheck={false} value={usuario}
          onChange={(e) => { setTocoUsuario(true); setF({ ...f, usuario: e.target.value.toLowerCase().replace(/\s/g, '') }) }} placeholder="Ej.: juan, mozo1, cocina" />
          {usuario && !usuarioOk && <small className="err">Sin espacios ni tildes: letras, números, punto o guion.</small>}</label>
        <label className="campo">Contraseña<input id="u-clave" type="text" autoComplete="off" value={f.clave} onChange={(e) => setF({ ...f, clave: e.target.value })} placeholder="Al menos 6 caracteres" />
          {f.clave && f.clave.length < 6 && <small className="err">Faltan {6 - f.clave.length} caracteres.</small>}</label>
      </div>}
    <label className="campo">Rol<select id="u-rol" value={f.rol} onChange={(e) => setF({ ...f, rol: e.target.value as Rol })}>{Object.entries(ROLES).map(([k, r]) => <option key={k} value={k}>{r.nombre} — {r.texto}</option>)}</select></label>
    {modo === 'mail' && <p className="muted" style={{ fontSize: 13 }}>Le llega un mail para elegir su contraseña. Si no lo ve, que revise el spam.</p>}
    {err && <div className="err">{err}</div>}
  </Modal>
}

function CambiarClave({ p, onCerrar }: { p: Perfil; onCerrar: () => void }) {
  const [clave, setClave] = useState('')
  const { correr, ocupado } = useAccion()
  async function guardar() {
    if (await correr(async () => {
      const { error } = await invocar('usuarios', { accion: 'clave', id: p.id, clave })
      if (error) throw new Error(error)
    }, `Contraseña de ${p.nombre} cambiada`)) onCerrar()
  }
  const u = usuarioSinMail(p.email)
  return <Modal titulo={`Contraseña nueva · ${p.nombre}`} onCerrar={onCerrar} pie={<><span className="grow" /><button className="btn pri" id="uc-ok" disabled={ocupado || clave.length < 6} onClick={guardar}>Cambiar</button></>}>
    <label className="campo">Contraseña nueva<input id="uc-clave" type="text" autoComplete="off" value={clave} onChange={(e) => setClave(e.target.value)} placeholder="Al menos 6 caracteres" autoFocus /></label>
    <p className="muted" style={{ fontSize: 13 }}>Entra con {u ? <>el usuario <b className="mono">{u}</b></> : <>el mail <b>{p.email}</b></>} y esta contraseña. La anterior deja de servir.</p>
  </Modal>
}

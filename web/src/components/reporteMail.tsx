import { useState } from 'react'
import { tabla, useConsulta } from '../lib/datos'
import { invocar, supabase } from '../lib/supabase'
import { fecha, hhmm } from '../lib/formato'
import { Modal, useAccion } from './ui'

interface Config { destinatarios: string[]; activo: boolean; ultimo_envio: string | null; ultimo_error: string | null }

/** El reporte semanal por mail: a quién, si está prendido, ver cómo llega y mandar una prueba */
export function ReporteMail({ onCerrar }: { onCerrar: () => void }) {
  const d = useConsulta(() => tabla<Config>(supabase.from('reporte_config').select('destinatarios, activo, ultimo_envio, ultimo_error').eq('id', 1).single()))
  const [texto, setTexto] = useState<string | null>(null)
  const [activo, setActivo] = useState<boolean | null>(null)
  const [vista, setVista] = useState('')
  const [msj, setMsj] = useState<{ ok: boolean; t: string } | null>(null)
  const { correr, ocupado } = useAccion()
  if (d.error) return <Modal titulo="Reporte semanal por mail" onCerrar={onCerrar}>
    <div className="notice"><b>Falta un paso en la base.</b> Para el reporte por mail hay que pegar en Supabase la actualización <b>26-reporte-semanal.sql</b>.<br /><small className="muted">{d.error}</small></div></Modal>
  if (!d.datos) return <Modal titulo="Reporte semanal por mail" onCerrar={onCerrar}><p className="cargando">Cargando…</p></Modal>
  const txt = texto ?? d.datos.destinatarios.join('\n'), on = activo ?? d.datos.activo
  const mails = txt.split(/[\s,;]+/).map((x) => x.trim()).filter(Boolean)
  const malos = mails.filter((m) => !/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(m))
  const guardar = async () => {
    const { error } = await supabase.from('reporte_config').update({ destinatarios: mails, activo: on, url: import.meta.env.VITE_SUPABASE_URL }).eq('id', 1)
    if (error) throw new Error(error.message)
  }
  async function enviar(tipo: 'prueba' | 'vista') {
    setMsj(null)
    await correr(async () => {
      await guardar()
      const { data, error } = await invocar<{ mensaje?: string; png?: string }>('reporte', { tipo })
      if (error) { setMsj({ ok: false, t: error }); throw new Error(error) }
      if (tipo === 'vista' && data?.png) setVista(`data:image/png;base64,${data.png}`)
      else setMsj({ ok: true, t: data?.mensaje ?? 'Listo.' })
      d.recargar()
    })
  }
  return <Modal titulo="Reporte semanal por mail" onCerrar={onCerrar} ancho={vista ? 760 : undefined}
    pie={<>
      <button className="btn" id="rm-vista" disabled={ocupado} onClick={() => enviar('vista')}>Ver cómo llega</button>
      <button className="btn" id="rm-prueba" disabled={ocupado || !mails.length || malos.length > 0} onClick={() => enviar('prueba')}>Mandar PRUEBA ahora</button>
      <span className="grow" />
      <button className="btn pri" id="rm-guardar" disabled={ocupado || malos.length > 0} onClick={async () => { if (await correr(guardar, 'Reporte guardado')) onCerrar() }}>Guardar</button></>}>
    <p className="muted" style={{ marginTop: 0, fontSize: 14 }}>Todos los <b>lunes a las 9</b> les llega a estas personas una imagen con el resumen de la semana anterior (lunes a domingo): ventas, lo más vendido, cómo se cobró, la plata y las cuentas corrientes. Sale de la casilla de Gmail del bar.</p>
    <label className="campo">A quiénes (un mail por renglón)<textarea id="rm-mails" rows={4} value={txt} onChange={(e) => setTexto(e.target.value)} /></label>
    {malos.length > 0 && <div className="err">Revisá: {malos.join(', ')}</div>}
    <label className="fila" style={{ gap: 8, margin: '6px 0' }}><input type="checkbox" id="rm-activo" checked={on} onChange={(e) => setActivo(e.target.checked)} style={{ width: 'auto' }} /> Mandarlo todos los lunes</label>
    <p className="muted" style={{ fontSize: 13, margin: '4px 0' }}>
      {d.datos.ultimo_envio ? <>Último envío: {fecha(d.datos.ultimo_envio)} a las {hhmm(d.datos.ultimo_envio)}.</> : 'Todavía no se mandó ninguno.'}
      {d.datos.ultimo_error && <span style={{ color: 'var(--crit)' }}> Último error: {d.datos.ultimo_error}</span>}</p>
    {msj && <div className={`aviso ${msj.ok ? 'ok' : 'bad'}`} id="rm-msj">{msj.t}</div>}
    {vista && <img src={vista} alt="Así llega el reporte" style={{ width: '100%', borderRadius: 12, marginTop: 8, border: '1px solid var(--line)' }} />}
  </Modal>
}

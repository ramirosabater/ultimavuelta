import { useState } from 'react'
import { tabla, useConsulta } from '../../lib/datos'
import { supabase, mensajeError } from '../../lib/supabase'
import { olvidarUnidades, type Unidad } from '../../lib/unidades'
import { SubNavStock } from './nav'
import { Cabeza, Modal, Pill, useAccion } from '../../components/ui'

const TIPOS: { v: Unidad['tipo']; t: string; ej: string }[] = [
  { v: 'peso', t: 'Peso', ej: 'kg, g' }, { v: 'volumen', t: 'Volumen', ej: 'L, ml' },
  { v: 'cantidad', t: 'Cantidad', ej: 'u., docena, atado' }, { v: 'otro', t: 'Otra', ej: 'bolsa, frasco, caja' },
]
type Uso = { nombre: string; articulos: number; referencias: number }

/** Stock → Unidades: las unidades de medida de los artículos */
export default function Unidades() {
  const { datos, error, recargar } = useConsulta(async () => {
    const [unidades, uso] = await Promise.all([
      tabla<Unidad[]>(supabase.from('unidades').select('*').order('orden').order('nombre')),
      tabla<Uso[]>(supabase.from('unidades_uso').select('*')),
    ])
    return { unidades, uso: new Map(uso.map((u) => [u.nombre, u])) }
  })
  const [editar, setEditar] = useState<Unidad | 'nueva' | null>(null)
  const { correr, ocupado } = useAccion()
  const listo = () => { olvidarUnidades(); setEditar(null); recargar() }

  if (error) return <><Cabeza etiqueta="Stock" titulo="Unidades de medida" /><SubNavStock />
    <div className="notice"><b>Falta un paso en la base.</b><br />Para administrar las unidades hay que pegar en Supabase la actualización <b>15-unidades.sql</b>.<br /><small className="muted">{error}</small></div></>
  if (!datos) return <><SubNavStock /><p className="cargando">Cargando…</p></>
  const { unidades, uso } = datos
  const usos = (n: string) => { const u = uso.get(n); return Number(u?.articulos ?? 0) + Number(u?.referencias ?? 0) }

  async function pausar(u: Unidad) {
    if (await correr(async () => { const { error: e } = await supabase.from('unidades').update({ activa: !u.activa }).eq('nombre', u.nombre); if (e) throw new Error(mensajeError(e)) },
      u.activa ? `${u.nombre} pausada` : `${u.nombre} activa`)) listo()
  }
  async function borrar(u: Unidad) {
    if (await correr(async () => { const { error: e } = await supabase.from('unidades').delete().eq('nombre', u.nombre); if (e) throw new Error(mensajeError(e)) }, `${u.nombre} borrada`)) listo()
  }

  return <>
    <Cabeza etiqueta="Stock" titulo="Unidades de medida"><button className="btn pri" id="un-nueva" onClick={() => setEditar('nueva')}>＋ Nueva unidad</button></Cabeza>
    <SubNavStock />
    <p className="muted" style={{ marginTop: 0, fontSize: 14 }}>Las unidades con las que se compran y se usan los artículos. Las pausadas no aparecen para elegir, pero los artículos que ya las tienen las conservan. Solo se puede borrar una unidad que no usa nadie.</p>
    <div className="tbl-wrap"><table id="un-tabla"><thead><tr><th>Unidad</th><th>Nombre completo</th><th>Tipo</th><th className="r">Artículos</th><th>Estado</th><th className="r" /></tr></thead><tbody>
      {unidades.map((u) => { const n = usos(u.nombre); return <tr key={u.nombre} className={u.activa ? '' : 'muted'}>
        <td><b className="mono">{u.nombre}</b></td>
        <td>{u.descripcion || <span className="muted">—</span>}</td>
        <td>{TIPOS.find((t) => t.v === u.tipo)?.t ?? u.tipo}</td>
        <td className="r mono">{Number(uso.get(u.nombre)?.articulos ?? 0) || <span className="muted">0</span>}</td>
        <td>{u.activa ? <Pill tono="ok">Activa</Pill> : <Pill>Pausada</Pill>}</td>
        <td className="r" style={{ whiteSpace: 'nowrap' }}>
          <button className="btn sm ghost" onClick={() => setEditar(u)}>Editar</button>
          <button className="btn sm ghost" disabled={ocupado} onClick={() => pausar(u)}>{u.activa ? 'Pausar' : 'Activar'}</button>
          <button className="btn sm ghost danger" disabled={ocupado || n > 0} title={n > 0 ? 'La usan artículos: se puede pausar, no borrar' : 'Borrar'} onClick={() => borrar(u)}>Borrar</button>
        </td>
      </tr> })}
    </tbody></table></div>
    {editar && <EditarUnidad u={editar === 'nueva' ? null : editar} usada={editar === 'nueva' ? 0 : Number(uso.get(editar.nombre)?.articulos ?? 0)}
      existentes={unidades.map((u) => u.nombre)} onCerrar={() => setEditar(null)} onListo={listo} />}
  </>
}

function EditarUnidad({ u, usada, existentes, onCerrar, onListo }: { u: Unidad | null; usada: number; existentes: string[]; onCerrar: () => void; onListo: () => void }) {
  const [nombre, setNombre] = useState(u?.nombre ?? '')
  const [desc, setDesc] = useState(u?.descripcion ?? '')
  const [tipo, setTipo] = useState<Unidad['tipo']>(u?.tipo ?? 'cantidad')
  const { correr, ocupado } = useAccion()
  const n = nombre.trim()
  const repetida = existentes.some((x) => x.toLowerCase() === n.toLowerCase() && x !== u?.nombre)
  const renombra = !!u && n !== u.nombre
  async function guardar() {
    const fila = { nombre: n, descripcion: desc.trim() || null, tipo }
    if (await correr(async () => {
      const { error } = u ? await supabase.from('unidades').update(fila).eq('nombre', u.nombre) : await supabase.from('unidades').insert(fila)
      if (error) throw new Error(mensajeError(error))
    }, u ? `Unidad ${n} guardada` : `Unidad ${n} creada`)) onListo()
  }
  return <Modal titulo={u ? `Editar unidad · ${u.nombre}` : 'Nueva unidad'} onCerrar={onCerrar}
    pie={<><span className="grow" /><button className="btn pri" id="un-ok" disabled={ocupado || !n || n.length > 15 || repetida} onClick={guardar}>{u ? 'Guardar' : 'Crear'}</button></>}>
    <div className="two">
      <label className="campo">Unidad (como se escribe)<input id="un-nombre" maxLength={15} value={nombre} onChange={(e) => setNombre(e.target.value)} placeholder="Ej.: frasco, caja, lata" autoFocus /></label>
      <label className="campo">Nombre completo (opcional)<input id="un-desc" maxLength={40} value={desc} onChange={(e) => setDesc(e.target.value)} placeholder="Ej.: Frasco de 500 g" /></label>
    </div>
    {repetida && <div className="aviso warn">Ya hay una unidad <b>{n}</b>.</div>}
    {renombra && usada > 0 && <div className="notice">Se cambia de <b>{u!.nombre}</b> a <b>{n || '…'}</b> en {usada === 1 ? 'el artículo que la usa' : `los ${usada} artículos que la usan`}. Las cantidades y los costos no cambian.</div>}
    <div className="campo">Tipo
      <div className="opts" id="un-tipo">{TIPOS.map((t) => <button key={t.v} type="button" className="opt" aria-pressed={tipo === t.v} onClick={() => setTipo(t.v)}>{t.t}<small className="muted" style={{ display: 'block', fontWeight: 400 }}>{t.ej}</small></button>)}</div>
    </div>
  </Modal>
}

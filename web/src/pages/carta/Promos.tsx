import { useState } from 'react'
import { rpc, tabla, useConsulta } from '../../lib/datos'
import { supabase } from '../../lib/supabase'
import { plata } from '../../lib/formato'
import type { Categoria, Producto } from '../../lib/tipos'
import { Cabeza, Modal, Pill, useAccion } from '../../components/ui'
import { SubNavCarta } from './Carta'
import { DIAS_CORTOS, usePromos, type TipoPromo } from '../../lib/promos'

/** Carta y QR → Promos: happy hour, descuentos, 2x1 y combos, con días y horario. Se aplican solas al cargar el pedido. */

interface PromoItem { id?: number; producto_id: number | null; categoria_id: number | null; precio: number | null; cantidad: number }
interface Promo {
  id: number; nombre: string; tipo: TipoPromo; activo: boolean; dias: number[]; desde: string | null; hasta: string | null
  valor: number | null; n: number | null; m: number | null; descripcion: string | null; promo_items: PromoItem[]
}

const TIPOS: { v: TipoPromo; t: string; d: string }[] = [
  { v: 'precio', t: '🍻 Happy hour', d: 'Precio especial por producto' },
  { v: 'porcentaje', t: '％ Descuento', d: 'Un % menos en productos o categorías' },
  { v: 'nxm', t: '2x1 / 3x2', d: 'Llevan N, pagan M' },
  { v: 'combo', t: '🍔 Combo', d: 'Varios productos a un precio' },
]
const hm = (t: string | null) => t ? t.slice(0, 5) : ''

function resumenDias(d: number[]) {
  if (d.length === 7) return 'Todos los días'
  const s = [...d].sort()
  if (s.join() === '1,2,3,4,5') return 'Lunes a viernes'
  if (s.join() === '0,5,6') return 'Viernes a domingo'
  return [1, 2, 3, 4, 5, 6, 0].filter((x) => s.includes(x)).map((x) => DIAS_CORTOS[x]).join(', ')
}
const horario = (p: Pick<Promo, 'desde' | 'hasta'>) => p.desde && p.hasta && p.desde !== p.hasta ? `de ${hm(p.desde)} a ${hm(p.hasta)}` : 'todo el día'

export default function Promos() {
  const d = useConsulta(async () => {
    const [promos, cats, prods] = await Promise.all([
      tabla<Promo[]>(supabase.from('promos').select('*, promo_items(*)').order('orden').order('id')),
      tabla<Categoria[]>(supabase.from('categorias').select('*').order('orden')),
      tabla<Producto[]>(supabase.from('productos').select('*').eq('activo', true).order('orden').order('nombre')),
    ])
    return { promos, cats, prods }
  })
  const vivas = usePromos()
  const [editar, setEditar] = useState<Promo | null | 'nueva'>(null)
  const { correr } = useAccion()
  if (!d.datos) return <><SubNavCarta /><p className="cargando">Cargando promos…</p></>
  const { promos, cats, prods } = d.datos
  const nombreProd = (id: number | null) => prods.find((p) => p.id === id)?.nombre ?? '(ya no está)'
  const nombreCat = (id: number | null) => cats.find((c) => c.id === id)?.nombre ?? '(categoría)'
  const vigentes = new Set(vivas.promos.map((p) => p.id))

  function queLleva(p: Promo) {
    const it = p.promo_items
    if (p.tipo === 'precio') return it.map((i) => `${nombreProd(i.producto_id)} a ${plata(Number(i.precio))}`).join(' · ')
    if (p.tipo === 'combo') return `${it.map((i) => `${i.cantidad > 1 ? `${i.cantidad} ` : ''}${nombreProd(i.producto_id)}`).join(' + ')} → ${plata(Number(p.valor))}`
    const a = it.map((i) => i.categoria_id ? `todo ${nombreCat(i.categoria_id)}` : nombreProd(i.producto_id)).join(', ')
    return p.tipo === 'nxm' ? `${p.n}x${p.m} en ${a}` : `${Number(p.valor)} % menos en ${a}`
  }

  return <>
    <Cabeza etiqueta="Carta y QR" titulo="Promos">
      <button className="btn pri" id="pr-nueva" onClick={() => setEditar('nueva')}>＋ Nueva promo</button>
    </Cabeza>
    <SubNavCarta />
    <p className="muted" style={{ fontSize: 13, margin: '0 0 12px', maxWidth: '76ch' }}>Las promos se aplican solas: si el pedido se carga (por el mozo o por QR) dentro del día y horario, sale con el precio de promo. En la carta del QR se ven destacadas mientras valen. El 2x1 vale dentro del mismo pedido: si piden 2 juntos.</p>
    {!promos.length ? <div className="kempty">Todavía no hay promos. Tocá «Nueva promo» para armar un happy hour, un 2x1 o un combo.</div>
      : <div className="pr-lista">{promos.map((p) => <section key={p.id} className={`panel pr-card ${p.activo ? '' : 'pausada'}`}>
        <div className="fila" style={{ alignItems: 'flex-start' }}>
          <div className="grow">
            <b style={{ fontSize: 17 }}>{p.nombre}</b> <Pill>{TIPOS.find((t) => t.v === p.tipo)?.t}</Pill>{' '}
            {!p.activo ? <Pill tono="warn">Pausada</Pill> : vigentes.has(p.id) ? <Pill tono="ok">Vale ahora</Pill> : null}
            <div className="muted" style={{ fontSize: 13, marginTop: 2 }}>{resumenDias(p.dias)} · {horario(p)}</div>
            <div style={{ fontSize: 14, marginTop: 6 }}>{queLleva(p)}</div>
          </div>
          <div className="fila" style={{ gap: 6 }}>
            <button className="btn sm" onClick={async () => { if (await correr(async () => { const { error } = await supabase.from('promos').update({ activo: !p.activo }).eq('id', p.id); if (error) throw new Error(error.message) }, p.activo ? 'Promo pausada' : 'Promo activa')) { d.recargar(); vivas.recargar() } }}>{p.activo ? 'Pausar' : 'Activar'}</button>
            <button className="btn sm" onClick={() => setEditar(p)}>Editar</button>
          </div>
        </div>
      </section>)}</div>}
    {editar && <PromoForm promo={editar === 'nueva' ? null : editar} cats={cats} prods={prods} onCerrar={() => setEditar(null)} onListo={() => { setEditar(null); d.recargar(); vivas.recargar() }} />}
  </>
}

function PromoForm({ promo, cats, prods, onCerrar, onListo }: { promo: Promo | null; cats: Categoria[]; prods: Producto[]; onCerrar: () => void; onListo: () => void }) {
  const [tipo, setTipo] = useState<TipoPromo>(promo?.tipo ?? 'precio')
  const [nombre, setNombre] = useState(promo?.nombre ?? '')
  const [dias, setDias] = useState<number[]>(promo?.dias ?? [0, 1, 2, 3, 4, 5, 6])
  const [todoDia, setTodoDia] = useState(!(promo?.desde && promo?.hasta && promo.desde !== promo.hasta))
  const [desde, setDesde] = useState(hm(promo?.desde ?? '19:00') || '19:00')
  const [hasta, setHasta] = useState(hm(promo?.hasta ?? '21:00') || '21:00')
  const [valor, setValor] = useState(promo?.valor != null ? String(Number(promo.valor)) : '')
  const [nm, setNm] = useState<[number, number]>([promo?.n ?? 2, promo?.m ?? 1])
  const [desc, setDesc] = useState(promo?.descripcion ?? '')
  const [activo, setActivo] = useState(promo?.activo ?? true)
  const [items, setItems] = useState<PromoItem[]>(promo?.promo_items.map((i) => ({ ...i, precio: i.precio != null ? Number(i.precio) : null })) ?? [])
  const [err, setErr] = useState('')
  const { correr, ocupado } = useAccion()
  const prod = (id: number | null) => prods.find((p) => p.id === id)
  const conCategorias = tipo === 'porcentaje' || tipo === 'nxm'

  const agregarProd = (id: number) => {
    if (!id || items.some((i) => i.producto_id === id)) return
    const p = prod(id); setItems([...items, { producto_id: id, categoria_id: null, precio: tipo === 'precio' && p ? Math.round(Number(p.precio) * 0.8 / 100) * 100 : null, cantidad: 1 }])
  }
  const toggleCat = (id: number) => setItems(items.some((i) => i.categoria_id === id) ? items.filter((i) => i.categoria_id !== id) : [...items, { producto_id: null, categoria_id: id, precio: null, cantidad: 1 }])
  const cambiarTipo = (t: TipoPromo) => { setTipo(t); setErr(''); if (t !== 'porcentaje' && t !== 'nxm') setItems((x) => x.filter((i) => i.producto_id)) }
  const lista = items.reduce((s, i) => s + (Number(prod(i.producto_id)?.precio) || 0) * i.cantidad, 0)

  async function guardar() {
    setErr('')
    if (nombre.trim().length < 2) { setErr('Poné un nombre (ej.: Happy hour, 2x1 en tragos).'); return }
    if (!dias.length) { setErr('Elegí al menos un día.'); return }
    if (!items.length) { setErr(tipo === 'combo' ? 'Elegí qué trae el combo.' : 'Elegí a qué productos se aplica.'); return }
    if (tipo === 'precio' && items.some((i) => !(Number(i.precio) >= 0) || i.precio == null)) { setErr('Poné el precio de promo de cada producto.'); return }
    // Happy hour con un precio más caro que la carta: casi siempre es «2 por $X», que va como combo
    const caro = tipo === 'precio' ? items.find((i) => { const p = i.producto_id ? prod(i.producto_id) : null; return p && Number(i.precio) >= Number(p.precio) }) : undefined
    if (caro) { const p = prod(caro.producto_id!)!; setErr(`${p.nombre} sale ${plata(Number(p.precio))} en la carta y le pusiste ${plata(Number(caro.precio))}: así no cambia nada. Si es «2 ${p.nombre} por ${plata(Number(caro.precio))}», elegí arriba 🍔 Combo, agregá ${p.nombre}, poné 2 con el ＋ y el precio del combo.`); return }
    if (tipo === 'porcentaje' && !(Number(valor) > 0 && Number(valor) < 100)) { setErr('Poné el % de descuento (entre 1 y 99).'); return }
    if (tipo === 'combo' && !(Number(valor) > 0)) { setErr('Poné el precio del combo.'); return }
    if (tipo === 'nxm' && !(nm[1] < nm[0])) { setErr('Tienen que pagar menos de los que llevan.'); return }
    const datos = { nombre: nombre.trim(), tipo, activo, dias, desde: todoDia ? '' : desde, hasta: todoDia ? '' : hasta,
      valor: tipo === 'porcentaje' || tipo === 'combo' ? valor : '', n: tipo === 'nxm' ? nm[0] : '', m: tipo === 'nxm' ? nm[1] : '', descripcion: desc }
    const its = items.map((i) => ({ producto_id: i.producto_id, categoria_id: i.categoria_id, precio: tipo === 'precio' ? i.precio : null, cantidad: tipo === 'combo' ? i.cantidad : 1 }))
    if (await correr(() => rpc('guardar_promo', { p_id: promo?.id ?? null, p_datos: datos, p_items: its }), 'Promo guardada')) onListo()
  }
  async function borrar() {
    if (!promo || !window.confirm(`¿Borrar la promo «${promo.nombre}»? Lo que ya se vendió con la promo no cambia.`)) return
    if (await correr(async () => { const { error } = await supabase.from('promos').delete().eq('id', promo.id); if (error) throw new Error(error.message) }, 'Promo borrada')) onListo()
  }

  return <Modal titulo={promo ? 'Editar promo' : 'Nueva promo'} onCerrar={onCerrar} ancho={640}
    pie={<>{promo && <button className="btn ghost danger" onClick={borrar}>Borrar</button>}<span className="grow" />
      <button className="btn pri" id="pr-guardar" disabled={ocupado} onClick={guardar}>Guardar</button></>}>
    <div className="opts" id="pr-tipo" style={{ gridTemplateColumns: 'repeat(auto-fit, minmax(130px, 1fr))' }}>{TIPOS.map((t) => <button key={t.v} type="button" className="opt" aria-pressed={tipo === t.v} onClick={() => cambiarTipo(t.v)}>
      {t.t}<small className="muted" style={{ display: 'block', fontWeight: 400 }}>{t.d}</small></button>)}</div>
    <label className="campo">Nombre (lo ve el cliente)<input id="pr-nombre" maxLength={60} value={nombre} onChange={(e) => setNombre(e.target.value)}
      placeholder={tipo === 'precio' ? 'Happy hour' : tipo === 'nxm' ? '2x1 en tragos' : tipo === 'combo' ? 'Combo Campeón' : 'Martes de pizza'} /></label>

    <div className="campo">Qué días
      <div className="chips" id="pr-dias">{[1, 2, 3, 4, 5, 6, 0].map((x) => <button key={x} type="button" className="chip" aria-pressed={dias.includes(x)} onClick={() => setDias(dias.includes(x) ? dias.filter((y) => y !== x) : [...dias, x])}>{DIAS_CORTOS[x]}</button>)}
        <button type="button" className="chip" onClick={() => setDias(dias.length === 7 ? [] : [0, 1, 2, 3, 4, 5, 6])}>{dias.length === 7 ? 'Ninguno' : 'Todos'}</button></div></div>
    <label className="check" style={{ margin: '4px 0' }}><input type="checkbox" id="pr-tododia" checked={todoDia} onChange={(e) => setTodoDia(e.target.checked)} /> Todo el día (mientras está abierto)</label>
    {!todoDia && <div className="two">
      <label className="campo">Desde<input id="pr-desde" type="time" value={desde} onChange={(e) => setDesde(e.target.value)} /></label>
      <label className="campo">Hasta<input id="pr-hasta" type="time" value={hasta} onChange={(e) => setHasta(e.target.value)} /></label>
    </div>}
    {!todoDia && hasta < desde && <small className="muted">Cruza la medianoche: lo de después de las 12 cuenta para la noche del día elegido.</small>}

    <hr style={{ margin: '12px 0', border: 0, borderTop: '1px dashed var(--line)' }} />
    {tipo === 'porcentaje' && <label className="campo" style={{ maxWidth: 200 }}>Descuento (%)<input id="pr-valor" type="number" min={1} max={99} inputMode="numeric" value={valor} onChange={(e) => setValor(e.target.value)} placeholder="20" /></label>}
    {tipo === 'nxm' && <div className="campo">Cuántos llevan y cuántos pagan
      <div className="opts" id="pr-nm">{([[2, 1], [3, 2], [4, 3]] as [number, number][]).map(([n, m]) => <button key={n} type="button" className="opt" aria-pressed={nm[0] === n && nm[1] === m} onClick={() => setNm([n, m])}>{n}x{m}</button>)}</div>
      <small className="muted">En el mismo pedido, de cada {nm[0]} se cobran {nm[1]} (se regala{nm[0] - nm[1] > 1 ? 'n los más baratos' : ' el más barato'}). Se pueden mezclar productos de la promo.</small></div>}
    {tipo === 'combo' && <label className="campo" style={{ maxWidth: 240 }}>Precio del combo<input id="pr-valor" type="number" min={1} inputMode="numeric" value={valor} onChange={(e) => setValor(e.target.value)} placeholder="$" /></label>}

    {conCategorias && <div className="campo">Categorías enteras
      <div className="chips" id="pr-cats">{cats.filter((c) => prods.some((p) => p.categoria_id === c.id)).map((c) => <button key={c.id} type="button" className="chip" aria-pressed={items.some((i) => i.categoria_id === c.id)} onClick={() => toggleCat(c.id)}>{c.nombre}</button>)}</div></div>}

    <label className="campo">{tipo === 'combo' ? 'Qué trae' : conCategorias ? 'O productos sueltos' : 'Productos'}
      <select id="pr-agregar" value="" onChange={(e) => agregarProd(Number(e.target.value))}>
        <option value="">＋ Agregar producto…</option>
        {cats.map((c) => { const ps = prods.filter((p) => p.categoria_id === c.id && !items.some((i) => i.producto_id === p.id)); return ps.length ? <optgroup key={c.id} label={c.nombre}>{ps.map((p) => <option key={p.id} value={p.id}>{p.nombre} · {plata(p.precio)}</option>)}</optgroup> : null })}
      </select></label>
    {items.some((i) => i.producto_id) && <div className="pr-items">{items.filter((i) => i.producto_id).map((i) => { const p = prod(i.producto_id); return <div key={i.producto_id} className="fila">
      {tipo === 'combo' && <span className="stepper">
        <button type="button" onClick={() => setItems(items.map((x) => x === i ? { ...x, cantidad: Math.max(1, x.cantidad - 1) } : x))}>−</button>
        <span className="num">{i.cantidad}</span>
        <button type="button" onClick={() => setItems(items.map((x) => x === i ? { ...x, cantidad: Math.min(20, x.cantidad + 1) } : x))}>+</button></span>}
      <span className="grow"><b>{p?.nombre ?? '(ya no está)'}</b> <small className="muted">carta {plata(Number(p?.precio ?? 0))}</small></span>
      {tipo === 'precio' && <label className="fila" style={{ gap: 6 }}><small>Promo $</small><input type="number" min={0} inputMode="numeric" style={{ width: 110 }} value={i.precio ?? ''} aria-label={`Precio de promo de ${p?.nombre}`}
        onChange={(e) => setItems(items.map((x) => x === i ? { ...x, precio: e.target.value === '' ? null : Number(e.target.value) } : x))} /></label>}
      <button type="button" className="btn sm ghost" aria-label={`Sacar ${p?.nombre}`} onClick={() => setItems(items.filter((x) => x !== i))}>✕</button>
    </div> })}</div>}
    {tipo === 'combo' && items.length > 0 && <p className="muted" style={{ margin: '6px 0' }}>Por separado sale {plata(lista)}{Number(valor) > 0 && Number(valor) < lista ? <> · el combo ahorra <b>{plata(lista - Number(valor))}</b></> : ''}. En la comanda salen sus productos, cada uno a su lugar (cocina o barra).</p>}
    {tipo === 'combo' && <label className="campo">Descripción para la carta (opcional)<input id="pr-desc" maxLength={200} value={desc} onChange={(e) => setDesc(e.target.value)} placeholder="Si lo dejás vacío, se arma con lo que trae" /></label>}
    <label className="check" style={{ marginTop: 8 }}><input type="checkbox" id="pr-activo" checked={activo} onChange={(e) => setActivo(e.target.checked)} /> Activa</label>
    {err && <div className="err">{err}</div>}
  </Modal>
}

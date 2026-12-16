import { type ReactNode, useEffect, useMemo, useState } from 'react'
import { rpc, tabla, useConsulta } from '../lib/datos'
import { supabase } from '../lib/supabase'
import { fecha, jornada, plata } from '../lib/formato'
import type { Categoria, Factura, MedioPago, Mesa, PedidoItem, Producto, TipoCuenta } from '../lib/tipos'
import { Modal, Pill, useAccion, useToast } from './ui'
import { TIPOS_CUENTA, etiquetaMesa } from '../lib/mesas'
import { facturarTicket, type EstadoFacturacion, type Receptor } from '../lib/factura'
import { CamposReceptor, ResultadoFactura } from './facturas'
import { imprimirCuenta, imprimirTicket } from '../lib/ticket'
import { useAuth } from '../auth/AuthProvider'
import { CadaUno, PartesIguales, imprimirPartes, type Parte } from './dividir'
import { CC, ElegirCliente } from './clienteCC'
import { NOMBRE } from '../lib/marca'
import { avisarChichito } from '../lib/chichito'
import { conRegalo, esCombo, estimarTotal, idCombo, usePromos } from '../lib/promos'

/** La carta para cargar pedidos (solo lo activo) */
export function useCarta() {
  return useConsulta(async () => {
    const [cats, prods] = await Promise.all([
      tabla<Categoria[]>(supabase.from('categorias').select('*').eq('activa', true).order('orden').order('nombre')),
      tabla<Producto[]>(supabase.from('productos').select('*').eq('activo', true).order('orden').order('nombre')),
    ])
    return { cats, prods }
  })
}

/** Lista de ítems con cantidad, nombre, nota y precio */
type ItemVista = Pick<PedidoItem, 'cantidad' | 'nombre' | 'nota' | 'precio'> & { cortesia?: boolean; id?: number; producto_id?: number | null; promo?: string | null }
export function Items({ items, precios = true, onItem, detalle, marca }: { items: ItemVista[]; precios?: boolean; onItem?: (i: ItemVista) => void; detalle?: (i: ItemVista) => string | null | undefined; marca?: (i: ItemVista) => ReactNode }) {
  return <ul className="items">{items.map((i, k) => <li key={i.id ?? k} style={{ flexDirection: 'column', gap: 0 }}>
    <span style={{ display: 'flex', gap: 8, alignItems: 'center' }}><span className="q">{i.cantidad}×</span><span>{marca?.(i)}{i.nombre}{i.cortesia && <> <Pill tono="ok">invita la casa</Pill></>}{i.promo && !i.cortesia && <> <span className="pill-promo">{i.promo}</span></>}</span>
      {precios && <span className="p">{plata(i.cantidad * i.precio)}</span>}
      {onItem && <button className="btn sm ghost item-mas" aria-label={`Corregir ${i.nombre}`} title="Sacar, invitar o pasar" onClick={() => onItem(i)}>⋯</button>}</span>
    {detalle?.(i) && <span className="item-detalle">{detalle(i)}</span>}
    {i.nota && <span className="nota">{i.nota}</span>}
  </li>)}</ul>
}

export function AbrirMesa({ mesa, onCerrar, onListo }: { mesa: Mesa; onCerrar: () => void; onListo: () => void }) {
  const [com, setCom] = useState('2')
  const { correr, ocupado } = useAccion()
  return <Modal titulo={`Abrir ${etiquetaMesa(mesa).toLowerCase()}`} onCerrar={onCerrar}
    pie={<><span className="grow" /><button className="btn pri" disabled={ocupado} onClick={async () => {
      if (await correr(() => rpc('abrir_mesa', { p_mesa: mesa.id, p_comensales: Number(com) || null }), `${etiquetaMesa(mesa)} abierta`)) onListo()
    }}>Abrir y cargar pedido</button></>}>
    <label className="campo">Comensales<input id="am-comensales" type="number" min={1} inputMode="numeric" value={com} onChange={(e) => setCom(e.target.value)} autoFocus /></label>
  </Modal>
}

interface Linea { producto: Producto; cantidad: number; nota: string }

export function CargarPedido({ mesa, onCerrar, onListo }: { mesa: Mesa; onCerrar: () => void; onListo: () => void }) {
  const { datos } = useCarta()
  const vivas = usePromos()
  const [cat, setCat] = useState<number | null>(null)
  const [lineas, setLineas] = useState<Linea[]>([])
  const [buscar, setBuscar] = useState('')
  const { correr, ocupado } = useAccion()
  // Los combos que valen ahora van como una categoría más (al principio), con id negativo
  const combos = useMemo(() => vivas.combos.map((cb) => ({ id: idCombo(cb), nombre: cb.nombre, precio: Number(cb.precio), categoria_id: -1, activo: true,
    controla_stock: false, stock: 0, sin_insumo: cb.agotado, descripcion: cb.descripcion } as unknown as Producto)), [vivas.combos])
  const todos = useMemo(() => [...combos, ...(datos?.prods ?? [])], [combos, datos])
  const cats = [...(combos.length ? [{ id: -1, nombre: '🎉 Combos' } as Categoria] : []), ...(datos?.cats.filter((c) => datos.prods.some((p) => p.categoria_id === c.id)) ?? [])]
  const catSel = cat ?? cats[0]?.id
  const visibles = todos.filter((p) => buscar.trim() ? p.nombre.toLowerCase().includes(buscar.trim().toLowerCase()) : p.categoria_id === catSel)
  const precioDe = (p: Producto) => esCombo(p.id) ? Number(p.precio) : Number(vivas.precios[String(p.id)]?.precio ?? p.precio)
  const { total, regalo } = estimarTotal(lineas.map((l) => ({ id: l.producto.id, n: conRegalo(l.producto.id, l.cantidad, vivas), precio: precioDe(l.producto) })), vivas)
  const sumar = (p: Producto, d: number) => setLineas((ls) => {
    const i = ls.findIndex((l) => l.producto.id === p.id)
    if (i < 0) return d > 0 ? [...ls, { producto: p, cantidad: d, nota: '' }] : ls
    const n = [...ls]; n[i] = { ...n[i], cantidad: n[i].cantidad + d }
    return n.filter((l) => l.cantidad > 0)
  })
  const enCarrito = (id: number) => lineas.find((l) => l.producto.id === id)?.cantidad ?? 0

  return <Modal titulo={`Pedido · ${etiquetaMesa(mesa)}`} onCerrar={onCerrar} ancho={720}
    pie={<><div className="grow"><div className="label">Total</div><div className="mono" style={{ fontWeight: 600, fontSize: 18 }}>{plata(total)}</div>
      {regalo > 0 && <small className="muted">de regalo por la promo: {plata(regalo)}</small>}</div>
      <button className="btn pri" disabled={!lineas.length || ocupado} onClick={async () => {
        const items = lineas.map((l) => esCombo(l.producto.id) ? { combo_id: -l.producto.id, cantidad: l.cantidad, nota: l.nota } : { producto_id: l.producto.id, cantidad: conRegalo(l.producto.id, l.cantidad, vivas), nota: l.nota })
        if (await correr(() => rpc('cargar_pedido', { p_mesa: mesa.id, p_items: items }), 'Comanda enviada')) onListo()
      }}>Enviar comanda</button></>}>
    <input id="ped-buscar" type="search" placeholder="Buscar en la carta…" value={buscar} onChange={(e) => setBuscar(e.target.value)} />
    {!buscar && <div className="chips">{cats.map((c) => {
      const n = lineas.filter((l) => l.producto.categoria_id === c.id).reduce((s, l) => s + l.cantidad, 0)
      return <button key={c.id} className="chip" aria-pressed={c.id === catSel} onClick={() => setCat(c.id)}>{c.nombre}{n ? ` · ${n}` : ''}</button>
    })}</div>}
    {!datos ? <p className="cargando">Cargando la carta…</p> : !datos.prods.length ? <div className="kempty">La carta está vacía. Cargá productos en Carta y QR.</div> :
      <div className="prod-grid">{visibles.map((p) => {
        const ago = (p.controla_stock && p.stock <= 0) || !!p.sin_insumo, q = enCarrito(p.id)
        const pr = vivas.precios[String(p.id)], nx = vivas.nxm[String(p.id)]
        return <button key={p.id} className="prod-btn" disabled={ago} onClick={() => sumar(p, 1)} aria-label={`Agregar ${p.nombre}`}>
          {!ago && (pr || nx) && <span className="promo">{pr ? pr.promo : `${nx.n}x${nx.m}`}</span>}
          <b>{p.nombre}</b>{esCombo(p.id) && p.descripcion && <small className="muted" style={{ fontSize: 11 }}>{p.descripcion}</small>}
          <span className="mono">{ago ? 'Agotado' : pr ? <><s>{plata(p.precio)}</s>{plata(pr.precio)}</> : plata(p.precio)}{p.controla_stock && !ago ? ` · quedan ${p.stock}` : ''}</span>
          {q > 0 && <span className="q">{q}</span>}
        </button>
      })}</div>}
    {lineas.length > 0 && <div className="carrito">
      <div className="label">En la comanda</div>
      {lineas.map((l) => <div key={l.producto.id} className="fila">
        <span className="stepper">
          <button onClick={() => sumar(l.producto, -1)} aria-label={`Quitar un ${l.producto.nombre}`}>−</button>
          <span className="num">{l.cantidad}</span>
          <button onClick={() => sumar(l.producto, 1)} aria-label={`Sumar un ${l.producto.nombre}`}>+</button>
        </span>
        <span className="grow"><b>{l.producto.nombre}</b>{conRegalo(l.producto.id, l.cantidad, vivas) > l.cantidad && <> <span className="pill-promo">{vivas.nxm[String(l.producto.id)].n}x{vivas.nxm[String(l.producto.id)].m}: salen {conRegalo(l.producto.id, l.cantidad, vivas)}</span></>}</span>
        <input id={`nota-${l.producto.id}`} placeholder="Nota: punto, sin hielo…" value={l.nota} maxLength={140} style={{ flex: '1 1 180px', padding: '6px 10px', fontSize: 13 }}
          onChange={(e) => setLineas((ls) => ls.map((x) => x.producto.id === l.producto.id ? { ...x, nota: e.target.value } : x))} />
      </div>)}
    </div>}
  </Modal>
}

interface Pago { medio: string; monto: string }

/** Cobrar una mesa: medio (o medios) de pago, descuento, propina y cuánto paga cada uno */
export function Cobrar({ mesa, items, onCerrar, onListo, onParcial, parte: parteInicial, evento }: { mesa: Mesa; items: ItemVista[]; onCerrar: () => void; onListo: () => void; onParcial?: () => void; parte?: boolean; evento?: { nombre: string; disponible: number } }) {
  const medios = useConsulta(() => tabla<MedioPago[]>(supabase.from('medios_pago').select('*').eq('activo', true).order('orden')))
  const destino = useConsulta(() => rpc<string>('jornada_caja'))
  const fac = useConsulta(() => rpc<EstadoFacturacion | null>('facturacion_estado').catch(() => null))
  const { perfil } = useAuth()
  const avisar = useToast()
  const [conFactura, setConFactura] = useState<boolean | null>(null)
  const [receptor, setReceptor] = useState<Receptor>({})
  // Después de cobrar: el ticket y cómo salió la factura
  const [cobrado, setCobrado] = useState<{ id: number; total: number; falta?: number } | null>(null)
  const [factura, setFactura] = useState<Factura | null>(null)
  const [errFactura, setErrFactura] = useState('')
  const [facturando, setFacturando] = useState(false)
  const [medio, setMedio] = useState('')
  const [desc, setDesc] = useState('0')
  const [modo, setModo] = useState<'junto' | 'iguales' | 'cada' | 'parte'>(parteInicial ? 'parte' : 'junto')
  const [montoParte, setMontoParte] = useState('')
  const [quien, setQuien] = useState('')
  const [partesDiv, setPartesDiv] = useState<Parte[] | null>(null)
  const [partesCobradas, setPartesCobradas] = useState<Parte[] | null>(null)
  const [errPartes, setErrPartes] = useState('')
  const [propina, setPropina] = useState('')
  const [pagos, setPagos] = useState<Pago[] | null>(null)   // null: un solo medio
  const [cliente, setCliente] = useState<number | null>(null)   // con "Cuenta corriente"
  // Al elegir el cliente de cuenta corriente, la factura (si se hace) sale a su nombre
  useEffect(() => {
    if (!cliente) return
    supabase.from('clientes').select('nombre, documento').eq('id', cliente).single().then(({ data }) => {
      const c = data as { nombre: string; documento: string | null } | null
      if (c) setReceptor((r) => (r.receptor || r.doc_nro ? r : { ...r, receptor: c.nombre, doc_nro: c.documento ?? '' }))
    })
  }, [cliente])
  const [aCuenta, setACuenta] = useState<{ cliente: string; saldo: number; a_cuenta: number; prepago?: boolean; aviso?: number | null } | null>(null)
  const { correr, ocupado } = useAccion()
  const agrupados = useMemo(() => {
    const m = new Map<string, ItemVista>()
    for (const i of items) { const k = `${i.nombre}|${i.precio}|${i.cortesia ? 1 : 0}|${i.promo ?? ''}`; const x = m.get(k); if (x) x.cantidad += i.cantidad; else m.set(k, { cantidad: i.cantidad, nombre: i.nombre, precio: i.precio, nota: null, cortesia: i.cortesia, promo: i.promo }) }
    return [...m.values()]
  }, [items])
  const sub = agrupados.reduce((s, i) => s + i.cantidad * i.precio, 0)
  const d = Math.min(100, Math.max(0, Number(desc) || 0))
  const genteInicial = Math.min(12, Math.max(2, mesa.comensales ?? 2))
  // Lo que ya pagaron a cuenta (pagos parciales) se descuenta; en "Paga una parte" se cobra solo el monto que deja
  const pagado = Number(mesa.pagado) || 0
  const parte = modo === 'parte'
  const faltaMesa = Math.round((sub - pagado) * 100) / 100
  const nParte = Math.round((Number(montoParte) || 0) * 100) / 100
  const parteOk = nParte > 0 && nParte < faltaMesa
  // Mesa de un evento: lo consumido sale del saldo del evento (lo que pase se cobra normal)
  const base = Math.round(sub * (1 - d / 100) * 100) / 100 - pagado
  const usadoEvento = evento && !parte ? Math.min(Math.max(0, base), Math.max(0, evento.disponible)) : 0
  const total = parte ? Math.max(0, nParte) : base - usadoEvento
  const prop = Math.max(0, Math.round(Number(propina) || 0))
  const aCobrar = total + prop
  const lista = (medios.datos ?? []).filter((m) => !parte || m.nombre !== CC)
  const elegido = medio || lista[0]?.nombre || ''
  const sumaPagos = (pagos ?? []).reduce((s, p) => s + (Number(p.monto) || 0), 0)
  const falta = pagos ? Math.round((aCobrar - sumaPagos) * 100) / 100 : 0
  const dividida = modo === 'iguales' || modo === 'cada'
  const pagosOk = dividida ? !!partesDiv?.length : !pagos || (Math.abs(falta) < 1 && pagos.every((p) => p.medio && Number(p.monto) >= 0))
  // Lo que va a cuenta corriente (hay que elegir el cliente)
  const montoCC = Math.round((dividida ? (partesDiv ?? []).filter((p) => p.medio === CC).reduce((x, p) => x + p.monto, 0)
    : pagos ? pagos.filter((p) => p.medio === CC).reduce((x, p) => x + (Number(p.monto) || 0), 0) : elegido === CC ? aCobrar : 0) * 100) / 100
  const facturable = !!fac.datos?.activa
  // Con tarjeta, débito, QR o transferencia va siempre con factura
  const usados = dividida ? (partesDiv ?? []).map((p) => p.medio) : pagos ? pagos.filter((p) => Number(p.monto) > 0).map((p) => p.medio) : [elegido]
  const exigen = [...new Set(usados.filter((n) => lista.find((m) => m.nombre === n)?.exige_factura))]
  const obligada = exigen.length > 0
  const facturar = facturable && total > 0 && (obligada || (conFactura ?? fac.datos!.facturar_siempre))
  const faltaDoc = facturar && total >= (fac.datos?.tope ?? Infinity) && !(receptor.doc_nro ?? '').replace(/\D/g, '')
  const cambiarPago = (k: number, c: Partial<Pago>) => setPagos((ps) => (ps ?? []).map((p, i) => (i === k ? { ...p, ...c } : p)))
  function dosMedios() {
    const otro = lista.find((m) => m.nombre !== elegido)?.nombre ?? elegido
    setPagos([{ medio: elegido, monto: '' }, { medio: otro, monto: '' }])
  }
  async function pedirFactura(t: { id: number; total: number }) {
    setFacturando(true); setErrFactura('')
    try { setFactura(await facturarTicket(t.id, receptor)) } catch (e) { setErrFactura(e instanceof Error ? e.message : String(e)) } finally { setFacturando(false) }
  }
  const cerrarCobrado = cobrado?.falta != null ? (onParcial ?? onListo) : onListo
  if (cobrado) return <Modal titulo={cobrado.falta != null ? `Pago parcial · ${plata(cobrado.total)}` : `${etiquetaMesa(mesa)} cobrada · ${plata(cobrado.total)}`} onCerrar={cerrarCobrado}
    pie={<><span className="grow" /><button className="btn" id="c-listo" onClick={cerrarCobrado}>Listo</button></>}>
    <div className="cobro-ok"><span className="cobro-tilde">✓</span><b>{cobrado.falta != null ? 'Pago parcial registrado' : 'Cobro registrado'}</b><span className="muted">Ticket N° {cobrado.id}</span></div>
    {cobrado.falta != null && <div className="aviso" id="c-falta">{etiquetaMesa(mesa)} sigue abierta: falta pagar <b>{plata(cobrado.falta)}</b>.</div>}
    <div className="cobro-bloque">
      <div className="label">Ticket</div>
      <button className="btn pri" id="c-ticket" onClick={() => imprimirTicket(cobrado.id).catch((e) => setErrFactura(e instanceof Error ? e.message : String(e)))}>🧾 Imprimir ticket</button>
      <small className="muted">Comprobante para el cliente (no es factura).</small>
      {aCuenta && (aCuenta.prepago
        ? <div className={`aviso ${-Number(aCuenta.saldo) <= Number(aCuenta.aviso ?? 0) + 0.5 ? 'warn' : 'ok'}`} id="c-acuenta">Se descontaron <b>{plata(Number(aCuenta.a_cuenta))}</b> del saldo de <b>{aCuenta.cliente}</b>. Le quedan <b>{plata(Math.max(0, -Number(aCuenta.saldo)))}</b> a favor.
            {-Number(aCuenta.saldo) <= Number(aCuenta.aviso ?? 0) + 0.5 && <b> {-Number(aCuenta.saldo) <= 0.5 ? 'Se quedó sin saldo' : 'Le queda poco'}: avisale que cargue más.</b>}</div>
        : <div className="aviso ok" id="c-acuenta">Se cargaron <b>{plata(Number(aCuenta.a_cuenta))}</b> a la cuenta corriente de <b>{aCuenta.cliente}</b>. Ahora debe <b>{plata(Number(aCuenta.saldo))}</b>.</div>)}
      {partesCobradas && <>
        <button className="btn" id="c-partes" onClick={() => { setErrPartes(''); try { imprimirPartes(partesCobradas, { local: NOMBRE, mesa: etiquetaMesa(mesa), ticket: cobrado.id }) } catch (e) { setErrPartes(e instanceof Error ? e.message : String(e)) } }}>🧾 Imprimir la parte de cada uno</button>
        <ul className="div-resumen">{partesCobradas.map((p, i) => <li key={i}><span className="grow">{p.nombre}</span><span className="muted">{p.medio}</span><b className="mono">{plata(p.monto)}</b></li>)}</ul>
        {errPartes && <div className="aviso bad">{errPartes}</div>}
      </>}
    </div>
    <div className="cobro-bloque">
      <div className="label">Factura ARCA</div>
      {!facturar ? <span className="muted">{facturable ? 'Sin factura. Si después hace falta, se factura desde la Caja.' : 'No se hizo: la facturación con ARCA todavía no está activada.'}</span>
        : facturando && !factura && !errFactura ? <p className="muted" style={{ margin: 0 }}>Pidiendo la factura a ARCA…</p>
        : <ResultadoFactura f={factura} error={errFactura} ocupado={facturando} onReintentar={() => pedirFactura(cobrado)} />}
    </div>
  </Modal>
  return <Modal titulo={`Cobrar · ${etiquetaMesa(mesa)}`} onCerrar={onCerrar} ancho={modo === 'cada' ? 660 : undefined}
    pie={<><div className="grow"><div className="label">{parte ? 'Paga ahora' : 'Total a cobrar'}</div><div className="mono" style={{ fontWeight: 600, fontSize: 22 }}>{plata(aCobrar)}</div>
      {prop > 0 && <small className="muted">{plata(total)} + {plata(prop)} de propina</small>}</div>
      <button className="btn" id="c-cuenta" title="La cuenta para llevar a la mesa (no es factura)" onClick={() => { try { imprimirCuenta({ local: NOMBRE, mesa: etiquetaMesa(mesa), comensales: mesa.comensales, items: agrupados, descuentoPct: d, pagado }) } catch (e) { avisar(e instanceof Error ? e.message : String(e)) } }}>🧾 Imprimir cuenta</button>
      <button className="btn pri" id="c-confirmar" disabled={ocupado || !elegido || faltaDoc || !pagosOk || (montoCC > 0 && !cliente) || (parte && !parteOk)} onClick={async () => {
        let t: { id: number; total: number; falta?: number } | null = null
        const lp = dividida ? (partesDiv ?? []).map((p) => ({ medio: p.medio, monto: p.monto })) : pagos ? pagos.filter((p) => Number(p.monto) > 0).map((p) => ({ medio: p.medio, monto: Number(p.monto) })) : null
        const args = { p_mesa: mesa.id, p_medio: lp?.[0]?.medio ?? elegido, p_descuento: d, p_propina: prop, p_pagos: lp }
        const como = dividida ? `dividida entre ${partesDiv!.length}` : lp ? [...new Set(lp.map((p) => p.medio))].join(' + ') : elegido
        if (parte) {
          if (!(await correr(async () => {
            t = await rpc<{ id: number; total: number; falta: number }>('pago_parcial', { p_mesa: mesa.id, p_monto: nParte, p_medio: lp?.[0]?.medio ?? elegido, p_pagos: lp, p_propina: prop, p_quien: quien.trim() || null })
          }, `Pago parcial de ${plata(nParte)}${quien.trim() ? ` (${quien.trim()})` : ''} · ${como}`))) return
          if (facturable && !facturar && t) await rpc('ticket_sin_factura', { p_ticket: (t as { id: number }).id, p_valor: true }).catch(() => {})
          if (!t) return
          setCobrado(t)
          if (facturar) pedirFactura(t)
          return
        }
        if (!(await correr(async () => {
          if (montoCC > 0) { const r = await rpc<{ id: number; total: number; cliente: string; saldo: number; a_cuenta: number; prepago?: boolean; aviso?: number | null }>('cobrar_a_cuenta', { p_mesa: args.p_mesa, p_cliente: cliente, p_descuento: args.p_descuento, p_propina: args.p_propina, p_pagos: args.p_pagos }); t = r; setACuenta(r)
            if (r.prepago && -Number(r.saldo) <= Number(r.aviso ?? 0) + 0.5) avisarChichito({ titulo: `💳 ${r.cliente}: ${-Number(r.saldo) <= 0.5 ? 'se quedó sin saldo' : 'le queda poco saldo'}`, texto: `Le quedan ${plata(Math.max(0, -Number(r.saldo)))} a favor. Avisale que cargue más.`, dice: `${r.cliente} ${-Number(r.saldo) <= 0.5 ? 'se quedó sin saldo' : 'se está quedando sin saldo'}` }) }
          else t = await rpc<{ id: number; total: number }>('cobrar_mesa', args)
        }, `Cobrado ${plata(aCobrar)} · ${como}`))) return
        if (facturable && !facturar && t) await rpc('ticket_sin_factura', { p_ticket: (t as { id: number }).id, p_valor: true }).catch(() => {})
        if (!t) return
        if (dividida) setPartesCobradas(partesDiv)
        setCobrado(t)
        if (facturar && Number((t as { total: number }).total) > 0) pedirFactura(t)
      }}>{parte ? (facturar ? 'Cobrar parte y facturar' : 'Cobrar esta parte') : facturar ? 'Cobrar y facturar' : 'Confirmar cobro'}</button></>}>
    {destino.datos && destino.datos !== jornada() && <div className="notice">La caja de hoy ya está cerrada: este cobro va a la jornada del <b>{fecha(destino.datos)}</b>.</div>}
    <Items items={agrupados} />
    <div className="total-row" style={{ borderTopWidth: 1 }}><span className="label">Subtotal</span><span className="num" style={{ fontSize: 16 }}>{plata(sub)}</span></div>
    {usadoEvento > 0 && <div className="pago-lineas" id="c-evento"><div><span>🎉 Del saldo de {evento!.nombre}</span><b className="mono">−{plata(usadoEvento)}</b></div>
      {total > 0 && <div><span>Pasa del saldo: se cobra aparte</span><b className="mono">{plata(total)}</b></div>}</div>}
    {pagado > 0 && <div className="pago-lineas" id="c-pagado"><div><span>Ya pagaron a cuenta</span><b className="mono">−{plata(pagado)}</b></div>
      <div><span>Falta pagar</span><b className="mono">{plata(faltaMesa)}</b></div></div>}
    {!parte && <label className="campo">Descuento %<input id="c-desc" type="number" min={0} max={100} inputMode="numeric" value={desc} onChange={(e) => setDesc(e.target.value)} /></label>}
    <div className="campo">Propina (opcional)
      <div className="fila" style={{ flexWrap: 'nowrap' }}>
        <input id="c-propina" type="number" min={0} inputMode="numeric" placeholder="$ 0" value={propina} onChange={(e) => setPropina(e.target.value)} />
        {[10, 15].map((p) => <button key={p} type="button" className="btn sm" onClick={() => setPropina(String(Math.round(total * p / 100 / 100) * 100))}>{p} %</button>)}
      </div>
      <small>Se suma al cobro y queda separada de la venta, para repartir entre el personal.</small>
    </div>
    <div className="campo">¿Cómo pagan?
      <div className="opts" id="c-modo">
        <button className="opt" aria-pressed={modo === 'junto'} onClick={() => setModo('junto')}>Todo junto</button>
        <button className="opt" aria-pressed={modo === 'iguales'} onClick={() => { setModo('iguales'); setPagos(null) }}>Partes iguales</button>
        {pagado <= 0 && <button className="opt" aria-pressed={modo === 'cada'} onClick={() => { setModo('cada'); setPagos(null) }}>Cada uno lo suyo</button>}
        <button className="opt" id="c-modo-parte" aria-pressed={parte} onClick={() => { setModo('parte'); setPagos(null); setDesc('0'); if (medio === CC) setMedio('') }}>Paga una parte</button>
      </div></div>
    {parte && <div className="parte-box" id="c-parte-box">
      <small className="muted">Poné el monto que deja el que se va. Se cobra eso (con su ticket y su factura si corresponde) y la mesa sigue abierta con lo que falta: <b>{plata(faltaMesa)}</b>.</small>
      <div className="two">
        <label className="campo">¿Cuánto paga?<input id="c-parte" type="number" min={0} inputMode="numeric" placeholder="$" value={montoParte} onChange={(e) => setMontoParte(e.target.value)} autoFocus /></label>
        <label className="campo">¿Quién? (opcional)<input id="c-quien" maxLength={30} placeholder="Ej.: Pedro" value={quien} onChange={(e) => setQuien(e.target.value)} /></label>
      </div>
      {nParte > 0 && !parteOk && <small style={{ color: 'var(--crit, #b00)' }}>Tiene que ser menos de {plata(faltaMesa)} (lo que falta). Si pagan todo, elegí «Todo junto».</small>}
      {parteOk && <small id="c-parte-queda">Después de esto falta pagar <b>{plata(faltaMesa - nParte)}</b>.</small>}
    </div>}
    {modo === 'iguales' ? <PartesIguales aCobrar={aCobrar} inicial={genteInicial} medios={lista} onCambio={setPartesDiv} />
    : modo === 'cada' ? <CadaUno items={agrupados} aCobrar={aCobrar} inicial={genteInicial} medios={lista} onCambio={setPartesDiv} />
    : !pagos ? <div className="campo">Medio de pago<div className="opts" id="c-medios">{lista.map((m) =>
        <button key={m.nombre} className="opt" aria-pressed={m.nombre === elegido} onClick={() => setMedio(m.nombre)}>{m.nombre}</button>)}</div>
        {lista.length > 1 && <button type="button" className="btn sm ghost" style={{ alignSelf: 'flex-start' }} onClick={dosMedios}>Paga con más de un medio</button>}</div>
      : <div className="campo">Pagos
        {pagos.map((p, k) => <div key={k} className="fila" style={{ flexWrap: 'nowrap' }}>
          <select id={`c-pm-${k}`} aria-label="Medio" value={p.medio} onChange={(e) => cambiarPago(k, { medio: e.target.value })} style={{ flex: '1 1 50%' }}>
            {lista.map((m) => <option key={m.nombre} value={m.nombre}>{m.nombre}</option>)}</select>
          <input id={`c-pmonto-${k}`} type="number" min={0} inputMode="numeric" placeholder="$" value={p.monto} onChange={(e) => cambiarPago(k, { monto: e.target.value })} style={{ flex: '1 1 40%' }} />
          <button type="button" className="btn sm ghost" title="Completar con lo que falta" aria-label="Completar con lo que falta" disabled={falta <= 0}
            onClick={() => cambiarPago(k, { monto: String(Math.round(((Number(p.monto) || 0) + falta) * 100) / 100) })}>＝</button>
          {pagos.length > 2 && <button type="button" className="btn sm ghost danger" aria-label="Sacar este pago" onClick={() => setPagos(pagos.filter((_, i) => i !== k))}>✕</button>}
        </div>)}
        <div className="fila">
          <button type="button" className="btn sm ghost" onClick={() => setPagos([...pagos, { medio: elegido, monto: '' }])}>＋ Otro pago</button>
          <button type="button" className="btn sm ghost" onClick={() => setPagos(null)}>Un solo medio</button>
          <span className="grow" />
          {Math.abs(falta) < 1 ? <Pill tono="ok">Completo</Pill> : falta > 0 ? <Pill tono="warn">Falta {plata(falta)}</Pill> : <Pill tono="crit">Sobra {plata(-falta)}</Pill>}
        </div>
      </div>}
    {montoCC > 0 && <ElegirCliente valor={cliente} onCambio={setCliente} aCargar={montoCC}
      onRepartir={dividida ? undefined : (aFavor) => { const otro = lista.find((m) => m.nombre !== CC)?.nombre ?? CC; setPagos([{ medio: CC, monto: String(aFavor) }, { medio: otro, monto: String(Math.round((aCobrar - aFavor) * 100) / 100) }]) }} />}
    {d > 0 && !parte && <div className="muted">Descuento: −{plata(sub - total - pagado)}</div>}
    <div className="campo" style={{ borderTop: '1px solid var(--line)', paddingTop: 10 }}>
      <span>Factura ARCA {facturable && fac.datos!.ambiente === 'homologacion' && <span className="pill">modo prueba</span>}</span>
      <div className="opts" id="c-factura">
        <button className="opt" aria-pressed={!facturar} disabled={obligada && facturable} onClick={() => setConFactura(false)}>Sin factura</button>
        <button className="opt" aria-pressed={facturar} disabled={!facturable} onClick={() => setConFactura(true)}>Con factura C</button>
      </div>
      {obligada && facturable && <small id="c-obligada" style={{ color: 'var(--acc-ink, inherit)', fontWeight: 600 }}>Se cobra con {exigen.join(' y ')}: va siempre con factura.</small>}
      {!facturable ? <small className="muted">La facturación con ARCA todavía no está activada{perfil?.rol === 'admin' ? <> (se activa en <b>Administración → Facturación</b>)</> : ' (la activa un dueño)'}. Igual se imprime el ticket.</small>
        : facturar ? <CamposReceptor r={receptor} set={setReceptor} total={total} tope={fac.datos!.tope} />
        : <small className="muted">Esta venta se cobra sin factura. Si después hace falta, se factura desde la Caja.</small>}
    </div>
  </Modal>
}

export function MoverMesa({ mesa, mesas, onCerrar, onListo }: { mesa: Mesa; mesas: Mesa[]; onCerrar: () => void; onListo: () => void }) {
  const libres = mesas.filter((m) => m.estado === 'libre' && m.activa && !m.temporal && m.id !== mesa.id)
  const [hacia, setHacia] = useState<number | ''>('')
  const { correr, ocupado } = useAccion()
  return <Modal titulo={`Pasar ${etiquetaMesa(mesa).toLowerCase()} a otra mesa`} onCerrar={onCerrar}
    pie={<><span className="grow" /><button className="btn pri" disabled={!hacia || ocupado} onClick={async () => {
      const destino = mesas.find((m) => m.id === hacia)
      if (await correr(() => rpc('mover_mesa', { p_desde: mesa.id, p_hacia: hacia }), `Pasada a la mesa ${destino?.numero}`)) onListo()
    }}>Pasar</button></>}>
    <p style={{ margin: 0 }}>Todo lo que está cargado pasa a la mesa que elijas. Tiene que estar libre. Para pasar solo algunos productos, usá Separar o pasar productos.</p>
    {libres.length ? <div className="opts">{libres.map((m) => <button key={m.id} className="opt" aria-pressed={hacia === m.id} onClick={() => setHacia(m.id)}>Mesa {m.numero}</button>)}</div>
      : <div className="kempty">No hay mesas libres.</div>}
  </Modal>
}

// ------------------------------------------------------------------ pedidos sin mesa
/** Para llevar, delivery o barra: una cuenta con el nombre del cliente. Devuelve la cuenta para cargarle el pedido. */
export function AbrirCuenta({ onCerrar, onListo }: { onCerrar: () => void; onListo: (m: Mesa) => void }) {
  const [tipo, setTipo] = useState<Exclude<TipoCuenta, 'mesa' | 'aparte'>>('barra')
  const [nombre, setNombre] = useState(''), [tel, setTel] = useState(''), [dir, setDir] = useState('')
  const { correr, ocupado } = useAccion()
  return <Modal titulo="Barra o sin mesa" onCerrar={onCerrar} pie={<><span className="grow" /><button className="btn pri" disabled={ocupado || !nombre.trim() || (tipo === 'delivery' && dir.trim().length < 3)} onClick={async () => {
    let id = 0
    if (await correr(async () => { id = await rpc<number>('abrir_cuenta', { p_tipo: tipo, p_nombre: nombre, p_telefono: tel || null, p_direccion: dir || null }) }, 'Cuenta abierta'))
      onListo({ id, numero: 0, zona: null, activa: true, token: '', estado: 'ocupada', abierta: new Date().toISOString(), comensales: null, mozo_id: null,
        tipo, nombre: nombre.trim(), telefono: tel || null, direccion: dir || null, temporal: true })
  }}>Abrir y cargar pedido</button></>}>
    <div className="opts" id="ac-tipo">{TIPOS_CUENTA.map((t) => <button key={t.tipo} className="opt" aria-pressed={tipo === t.tipo} onClick={() => setTipo(t.tipo)}>{t.nombre}</button>)}</div>
    <label className="campo">Nombre<input id="ac-nombre" maxLength={40} placeholder={tipo === 'barra' ? 'Ej.: Juan, el de la gorra' : 'Ej.: Juan Pérez'} value={nombre} onChange={(e) => setNombre(e.target.value)} autoFocus /></label>
    {tipo !== 'barra' && <label className="campo">Teléfono {tipo === 'llevar' && <small>(opcional, para avisarle)</small>}<input id="ac-tel" inputMode="tel" placeholder="297 4…" value={tel} onChange={(e) => setTel(e.target.value)} /></label>}
    {tipo === 'delivery' && <label className="campo">Dirección<input id="ac-dir" maxLength={120} placeholder="Calle, número, barrio" value={dir} onChange={(e) => setDir(e.target.value)} /></label>}
    <p className="muted" style={{ margin: 0, fontSize: 13 }}>Va a cocina y bebidas como cualquier mesa. Al cobrarla, desaparece de la pantalla.</p>
  </Modal>
}

// ------------------------------------------------------------------ corregir un producto ya enviado
type Accion = 'sacar' | 'invitar' | 'pasar'
export function CorregirItem({ item, enPreparacion, mesa, destinos, gestion, onCerrar, onListo }: {
  item: ItemVista & { id: number }; enPreparacion: boolean; mesa: Mesa; destinos: Mesa[]; gestion: boolean; onCerrar: () => void; onListo: () => void
}) {
  const [accion, setAccion] = useState<Accion>('sacar')
  const [q, setQ] = useState(1), [motivo, setMotivo] = useState(''), [hacia, setHacia] = useState<number | ''>('')
  const { correr, ocupado } = useAccion()
  const bloqueado = accion === 'sacar' && enPreparacion && !gestion
  const puede = !bloqueado && (accion === 'pasar' ? !!hacia : accion === 'invitar' ? gestion : motivo.trim().length >= 3)
  async function hacer() {
    const ok = await correr(async () => {
      if (accion === 'sacar') await rpc('sacar_item', { p_item: item.id, p_cantidad: q, p_motivo: motivo })
      else if (accion === 'invitar') await rpc('invitar_item', { p_item: item.id, p_cantidad: q, p_motivo: motivo || null })
      else await rpc('pasar_items', { p_items: [{ id: item.id, cantidad: q }], p_mesa: hacia })
    }, accion === 'sacar' ? 'Sacado del pedido' : accion === 'invitar' ? 'Invita la casa' : 'Pasado')
    if (ok) onListo()
  }
  return <Modal titulo={`${item.cantidad}× ${item.nombre} · ${etiquetaMesa(mesa)}`} onCerrar={onCerrar}
    pie={<><span className="grow" /><button className="btn pri" disabled={ocupado || !puede} onClick={hacer}>
      {accion === 'sacar' ? 'Sacar' : accion === 'invitar' ? 'Invitar' : 'Pasar'}</button></>}>
    <div className="opts" id="ci-accion">
      <button className="opt" aria-pressed={accion === 'sacar'} onClick={() => setAccion('sacar')}>Sacar</button>
      {!item.cortesia && gestion && <button className="opt" aria-pressed={accion === 'invitar'} onClick={() => setAccion('invitar')}>Invita la casa</button>}
      <button className="opt" aria-pressed={accion === 'pasar'} onClick={() => setAccion('pasar')}>Pasar a otra mesa</button>
    </div>
    {item.cantidad > 1 && <div className="campo">Cuántos<span className="stepper">
      <button onClick={() => setQ(Math.max(1, q - 1))} aria-label="Uno menos">−</button><span className="num">{q}</span>
      <button onClick={() => setQ(Math.min(item.cantidad, q + 1))} aria-label="Uno más">+</button></span></div>}
    {accion === 'pasar' ? (destinos.length ? <div className="opts" id="ci-destino">{destinos.map((m) => <button key={m.id} className="opt" aria-pressed={hacia === m.id} onClick={() => setHacia(m.id)}>
        {etiquetaMesa(m)}{m.estado === 'libre' ? ' (libre)' : ''}</button>)}</div> : <div className="kempty">No hay otras mesas.</div>)
      : <label className="campo">{accion === 'sacar' ? 'Por qué se saca' : 'Por qué invita la casa (opcional)'}
        <input id="ci-motivo" maxLength={100} placeholder={accion === 'sacar' ? 'Ej.: se equivocó al pedir, no había' : 'Ej.: cliente de siempre, demora'} value={motivo} onChange={(e) => setMotivo(e.target.value)} /></label>}
    {bloqueado && <div className="aviso warn">Ya lo están preparando: lo puede sacar un encargado o un dueño.</div>}
    {accion === 'sacar' && enPreparacion && gestion && <small className="muted">Ya estaba en preparación: si se tira, cargalo también como merma en Stock.</small>}
    {accion === 'invitar' && <small className="muted">Queda en el ticket a $ 0 y se cuenta su costo. Los dueños lo ven en la Caja.</small>}
  </Modal>
}

// ------------------------------------------------------------------ separar la cuenta o pasar varios productos
export function PasarItems({ mesa, items, destinos, onCerrar, onListo }: {
  mesa: Mesa; items: (ItemVista & { id: number })[]; destinos: Mesa[]; onCerrar: () => void; onListo: () => void
}) {
  const [qs, setQs] = useState<Record<number, number>>({})
  const [hacia, setHacia] = useState<number | 'aparte' | ''>('aparte')
  const [nombre, setNombre] = useState('')
  const { correr, ocupado } = useAccion()
  const elegidos = items.filter((i) => (qs[i.id] ?? 0) > 0)
  const monto = elegidos.reduce((s, i) => s + (qs[i.id] ?? 0) * i.precio, 0)
  const poner = (i: ItemVista & { id: number }, d: number) => setQs({ ...qs, [i.id]: Math.max(0, Math.min(i.cantidad, (qs[i.id] ?? 0) + d)) })
  async function hacer() {
    const ok = await correr(async () => {
      let dest = hacia
      if (dest === 'aparte') dest = await rpc<number>('abrir_cuenta', { p_tipo: 'aparte', p_nombre: `${etiquetaMesa(mesa)} · ${nombre.trim() || 'aparte'}`.slice(0, 40) })
      await rpc('pasar_items', { p_items: elegidos.map((i) => ({ id: i.id, cantidad: qs[i.id] })), p_mesa: dest })
    }, hacia === 'aparte' ? 'Cuenta separada' : 'Productos pasados')
    if (ok) onListo()
  }
  return <Modal titulo={`Separar o pasar · ${etiquetaMesa(mesa)}`} onCerrar={onCerrar} ancho={620}
    pie={<><div className="grow"><div className="label">Se pasa</div><div className="mono" style={{ fontWeight: 600, fontSize: 18 }}>{plata(monto)}</div></div>
      <button className="btn pri" disabled={ocupado || !elegidos.length || !hacia} onClick={hacer}>{hacia === 'aparte' ? 'Separar cuenta' : 'Pasar'}</button></>}>
    <p className="muted" style={{ margin: 0, fontSize: 14 }}>Elegí qué productos y cuántos. Si pagan todos al final, no hace falta separar: al cobrar elegí <b>Cada uno lo suyo</b>. Separar sirve cuando alguien se va antes y paga solo lo suyo.</p>
    <div className="rows">{items.map((i) => <div key={i.id} className="row">
      <span className="grow">{i.nombre}{i.cortesia && <> <Pill tono="ok">invita la casa</Pill></>}<div className="muted" style={{ fontSize: 12 }}>{i.cantidad} en la mesa · {plata(i.precio)} c/u</div></span>
      <span className="stepper"><button onClick={() => poner(i, -1)} aria-label={`Uno menos de ${i.nombre}`}>−</button><span className="num">{qs[i.id] ?? 0}</span>
        <button onClick={() => poner(i, 1)} aria-label={`Uno más de ${i.nombre}`}>+</button></span>
    </div>)}</div>
    <div className="campo">Adónde
      <div className="opts" id="pi-destino">
        <button className="opt" aria-pressed={hacia === 'aparte'} onClick={() => setHacia('aparte')}>Cuenta aparte</button>
        {destinos.map((m) => <button key={m.id} className="opt" aria-pressed={hacia === m.id} onClick={() => setHacia(m.id)}>{etiquetaMesa(m)}{m.estado === 'libre' ? ' (libre)' : ''}</button>)}
      </div></div>
    {hacia === 'aparte' && <label className="campo">¿De quién? (opcional)<input id="pi-nombre" maxLength={20} placeholder="Ej.: Pedro" value={nombre} onChange={(e) => setNombre(e.target.value)} /></label>}
  </Modal>
}

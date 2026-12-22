import { useMemo, useState } from 'react'
import { tabla, useConsulta } from '../../lib/datos'
import { supabase } from '../../lib/supabase'
import { fechaCorta, hoy, plata, sumarDias } from '../../lib/formato'
import { DOC, linkFactura, numeroFactura } from '../../lib/factura'
import type { Factura } from '../../lib/tipos'
import { SubNavAdmin } from './nav'
import { NotaCredito } from '../../components/facturas'
import { Cabeza, Pill } from '../../components/ui'

const comp = (f: Pick<Factura, 'tipo' | 'punto_venta' | 'numero'>) => `${f.tipo === 13 ? 'NC' : 'C'} ${numeroFactura(f.punto_venta, f.numero)}`

/** Administración → Facturas: las facturas y notas de crédito emitidas, para verlas, reimprimirlas o hacer una nota de crédito */
export default function Facturas() {
  const [desde, setDesde] = useState(sumarDias(hoy(), -30))
  const [hasta, setHasta] = useState(hoy())
  const [tipo, setTipo] = useState<'todas' | 'fc' | 'nc'>('todas')
  const [buscar, setBuscar] = useState('')
  const [nc, setNc] = useState<{ f: Factura; hechas: number } | null>(null)
  const d = useConsulta(async () => {
    const lista = await tabla<Factura[]>(supabase.from('facturas').select('*').gte('fecha', desde).lte('fecha', hasta).order('fecha', { ascending: false }).order('id', { ascending: false }).limit(500))
    // Las notas de crédito de esas facturas (aunque sean de otra fecha) y las facturas que corrigen esas notas
    const idsFc = lista.filter((f) => f.tipo === 11).map((f) => f.id), idsAsoc = lista.filter((f) => f.tipo === 13 && f.asociada_id).map((f) => f.asociada_id!)
    const [ncs, asoc] = await Promise.all([
      idsFc.length ? tabla<Factura[]>(supabase.from('facturas').select('*').eq('tipo', 13).in('asociada_id', idsFc)) : Promise.resolve([] as Factura[]),
      idsAsoc.length ? tabla<Factura[]>(supabase.from('facturas').select('id, tipo, punto_venta, numero').in('id', idsAsoc)) : Promise.resolve([] as Factura[]),
    ])
    return { lista, ncs, asoc: new Map(asoc.map((a) => [a.id, a])) }
  }, [desde, hasta])

  const filas = useMemo(() => {
    const t = buscar.trim().toLowerCase()
    return (d.datos?.lista ?? []).filter((f) => (tipo === 'todas' || (tipo === 'fc' ? f.tipo === 11 : f.tipo === 13))
      && (!t || `${comp(f)} ${f.numero ?? ''} ${f.receptor ?? ''} ${f.doc_nro || ''} ${f.motivo ?? ''}`.toLowerCase().includes(t)))
  }, [d.datos, tipo, buscar])
  const ncDe = (id: number) => (d.datos?.ncs ?? []).filter((x) => x.asociada_id === id && x.estado === 'autorizada')

  // Las de prueba (homologación) no son plata de verdad: se ven en la lista pero no suman al total
  const autorizadas = filas.filter((f) => f.estado === 'autorizada' && f.ambiente !== 'homologacion')
  const pruebas = filas.filter((f) => f.estado === 'autorizada' && f.ambiente === 'homologacion' && f.tipo === 11)
  const totFc = autorizadas.filter((f) => f.tipo === 11).reduce((s, f) => s + Number(f.total), 0)
  const totNc = autorizadas.filter((f) => f.tipo === 13).reduce((s, f) => s + Number(f.total), 0)

  return <>
    <Cabeza etiqueta="Administración" titulo="Facturas"><Pill tono="acc">Facturado {plata(totFc - totNc)}</Pill></Cabeza>
    <SubNavAdmin />
    <div className="fila" style={{ marginBottom: 10, alignItems: 'flex-end' }}>
      <label className="campo" style={{ maxWidth: 170 }}>Desde<input type="date" id="fa-desde" value={desde} max={hasta} onChange={(e) => e.target.value && setDesde(e.target.value)} /></label>
      <label className="campo" style={{ maxWidth: 170 }}>Hasta<input type="date" id="fa-hasta" value={hasta} min={desde} max={hoy()} onChange={(e) => e.target.value && setHasta(e.target.value)} /></label>
      <div className="chips">{([['todas', 'Todas'], ['fc', 'Facturas'], ['nc', 'Notas de crédito']] as const).map(([k, l]) => <button key={k} className="chip" aria-pressed={tipo === k} onClick={() => setTipo(k)}>{l}</button>)}</div>
      <input id="fa-buscar" placeholder="Número, nombre o DNI/CUIT" value={buscar} onChange={(e) => setBuscar(e.target.value)} style={{ maxWidth: 260 }} />
    </div>
    {d.error ? <div className="aviso bad">{d.error}</div> : !d.datos ? <p className="cargando">Cargando…</p>
      : !filas.length ? <div className="panel vacio" style={{ padding: 20 }}>No hay facturas en esas fechas.</div>
      : <>
        <p className="muted" style={{ fontSize: 13, margin: '0 0 8px' }}>{autorizadas.filter((f) => f.tipo === 11).length} facturas por {plata(totFc)}{totNc > 0 && <> · notas de crédito por −{plata(totNc)}</>}{pruebas.length > 0 && <> · <b id="fa-pruebas">{pruebas.length} de prueba por {plata(pruebas.reduce((x, f) => x + Number(f.total), 0))} (no cuentan)</b></>}</p>
        <div className="tbl-wrap"><table id="fa-tabla"><thead><tr><th>Fecha</th><th>Comprobante</th><th>Cliente</th><th className="r">Importe</th><th>Estado</th><th className="r" /></tr></thead><tbody>
          {filas.map((f) => {
            const n = f.tipo === 11 ? ncDe(f.id) : [], hechas = n.reduce((s, x) => s + Number(x.total), 0), resto = Number(f.total) - hechas
            const asoc = f.asociada_id ? d.datos!.asoc.get(f.asociada_id) : null
            return <tr key={f.id}>
              <td className="muted">{fechaCorta(f.fecha)}</td>
              <td>{f.estado === 'autorizada' ? <a className="mono" href={linkFactura(f.codigo)} target="_blank" rel="noreferrer">{comp(f)}</a> : <span className="mono muted">{f.tipo === 13 ? 'NC' : 'C'} (sin número)</span>}
                {f.ambiente === 'homologacion' && <> <Pill>prueba</Pill></>}
                {f.tipo === 13 && asoc && <small className="muted"><br />corrige {comp(asoc)}{f.motivo ? ` · ${f.motivo}` : ''}</small>}</td>
              <td>{f.receptor || (f.doc_tipo === 99 ? <span className="muted">Consumidor final</span> : '')}{f.doc_tipo !== 99 && <small className="muted"> · {DOC[f.doc_tipo]} {f.doc_nro}</small>}</td>
              <td className="r mono">{f.tipo === 13 ? '−' : ''}{plata(Number(f.total))}</td>
              <td>{f.estado === 'pendiente' ? <Pill tono="warn">Pendiente</Pill> : f.estado === 'rechazada' ? <Pill tono="crit">Rechazada</Pill>
                : f.anulada ? <Pill>Anulada</Pill> : hechas > 0 ? <Pill tono="warn">NC −{plata(hechas)}</Pill> : <Pill tono="ok">Autorizada</Pill>}</td>
              <td className="r" style={{ whiteSpace: 'nowrap' }}>
                {f.estado === 'autorizada' && <a className="btn sm ghost" href={`${linkFactura(f.codigo)}?imprimir=1`} target="_blank" rel="noreferrer">Imprimir</a>}
                {f.tipo === 11 && f.estado === 'autorizada' && !f.anulada && resto > 0.009 && <button className="btn sm ghost danger" onClick={() => setNc({ f, hechas })}>Nota de crédito</button>}
              </td>
            </tr>
          })}
        </tbody></table></div></>}
    {nc && <NotaCredito f={nc.f} hechas={nc.hechas} onCerrar={() => setNc(null)} onListo={d.recargar} />}
  </>
}

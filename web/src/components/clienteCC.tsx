// Elegir el cliente al cobrar con "Cuenta corriente"
import { useMemo, useState } from 'react'
import { rpc, useConsulta } from '../lib/datos'
import { plata } from '../lib/formato'
import { Pill } from './ui'

export const CC = 'Cuenta corriente'
export interface ClienteCC { id: number; nombre: string; telefono: string | null; saldo: number; limite: number | null; prepago?: boolean; aviso?: number | null }

export function ElegirCliente({ valor, onCambio, aCargar, onRepartir }: { valor: number | null; onCambio: (id: number | null) => void; aCargar: number; onRepartir?: (aFavor: number) => void }) {
  const { datos, error } = useConsulta(() => rpc<ClienteCC[]>('clientes_cc'))
  const [q, setQ] = useState('')
  const lista = useMemo(() => {
    const t = q.trim().toLowerCase()
    return (datos ?? []).filter((c) => !t || c.nombre.toLowerCase().includes(t) || (c.telefono ?? '').includes(t)).slice(0, 8)
  }, [datos, q])
  const sel = (datos ?? []).find((c) => c.id === valor)
  if (error) return <div className="aviso bad">No se pudieron traer los clientes. ¿Falta pegar la actualización 19-cuenta-corriente.sql?</div>
  const pasa = sel && !sel.prepago && sel.limite != null && Number(sel.saldo) + aCargar > Number(sel.limite) + 0.5
  // Prepago: consume de la plata que dejó
  const aFavor = sel ? Math.max(0, -Number(sel.saldo)) : 0, queda = aFavor - aCargar
  return <div className="campo cc-elegir" id="c-cliente">
    <span>¿A cuenta de quién?</span>
    {sel ? <div className="cc-sel">
        <span className="grow"><b>{sel.nombre}</b><small className="muted"> · {Number(sel.saldo) > 0 ? `debe ${plata(Number(sel.saldo))}` : Number(sel.saldo) < 0 ? `${plata(-Number(sel.saldo))} a favor` : 'al día'}{sel.limite != null ? ` · límite ${plata(Number(sel.limite))}` : ''}</small></span>
        <button type="button" className="btn sm ghost" onClick={() => onCambio(null)}>Cambiar</button>
      </div>
      : <>
        <input id="c-cliente-buscar" placeholder="Buscar por nombre o teléfono" value={q} onChange={(e) => setQ(e.target.value)} autoFocus />
        {!datos ? <small className="muted">Cargando clientes…</small>
          : !datos.length ? <small className="muted">No hay clientes con cuenta corriente. Se dan de alta en <b>Administración → Clientes</b>.</small>
          : <div className="cc-lista">{lista.map((c) => <button key={c.id} type="button" className="cc-op" onClick={() => onCambio(c.id)}>
              <span className="grow">{c.nombre}{c.prepago && <small className="muted"> · prepago</small>}</span><span className="muted mono">{Number(c.saldo) > 0 ? `debe ${plata(Number(c.saldo))}` : Number(c.saldo) < 0 ? `${plata(-Number(c.saldo))} a favor` : 'al día'}</span></button>)}
            {!lista.length && <small className="muted">Nadie con ese nombre.</small>}</div>}
      </>}
    {sel && sel.prepago ? (queda < -0.5
      ? <div className="aviso bad" id="c-prepago-falta">A {sel.nombre} <b>no le alcanza</b>: tiene {plata(aFavor)} a favor y la cuenta es {plata(aCargar)}. Faltan <b>{plata(-queda)}</b>.
          {onRepartir && aFavor > 0 && <div style={{ marginTop: 6 }}><button type="button" className="btn sm pri" id="c-prepago-repartir" onClick={() => onRepartir(aFavor)}>Usar sus {plata(aFavor)} y cobrar el resto con otro medio</button></div>}</div>
      : <small id="c-prepago-queda">Se descuentan <b>{plata(aCargar)}</b> de su saldo y le quedan <b>{plata(queda)}</b> a favor.
          {queda <= Number(sel.aviso ?? 0) + 0.5 && <> <Pill tono="warn">{queda <= 0.5 ? 'Se queda sin saldo' : 'Le queda poco'}: avisale que cargue</Pill></>}</small>)
      : sel && <small>{pasa ? <Pill tono="crit">Pasaría su límite: quedaría debiendo {plata(Number(sel.saldo) + aCargar)}</Pill>
      : <>Se le cargan <b>{plata(aCargar)}</b> y queda debiendo <b>{plata(Number(sel.saldo) + aCargar)}</b>.</>}</small>}
  </div>
}

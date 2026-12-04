-- =====================================================================
-- Última Vuelta · Cobros con tarjeta, débito, QR o transferencia: siempre con factura
--   medios_pago.exige_factura: los medios electrónicos van siempre con Factura C (se elige en Administración → Cuentas).
--   Un ticket cobrado (aunque sea en parte) con uno de esos medios no se puede marcar "sin factura".
--   facturas_pendientes() suma lo que quedó para facturar:
--     · estado 'falta': cobros con esos medios que no tienen factura (de los últimos 60 días)
--     · estado 'cuenta': consumos a cuenta corriente sin factura de clientes que pagaron su cuenta con esos medios
--   (aparecen en la Caja, en "Facturas pendientes de ARCA", y en el número del menú).
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor (una vez; se puede volver a pegar).
-- =====================================================================

alter table medios_pago add column if not exists exige_factura boolean not null default false;
-- Los electrónicos, de entrada (después se cambia en Administración → Cuentas)
update medios_pago set exige_factura = true
 where nombre ~* '(d[eé]bito|cr[eé]dito|tarjeta|transfer|qr|mercado|posnet|link|modo)' and nombre <> 'Cuenta corriente'
   and not exige_factura
   and not exists (select 1 from parametros where clave = 'exige_factura_inicial');
insert into parametros (clave, valor) values ('exige_factura_inicial', 'hecho') on conflict (clave) do nothing;

-- ¿Este ticket se cobró (en todo o en parte) con un medio que exige factura?
create or replace function ticket_exige_factura(p_ticket bigint) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from pagos_ticket pt join medios_pago mp on mp.nombre = pt.medio
                 where pt.ticket_id = p_ticket and mp.exige_factura and pt.monto > 0)
$$;
grant execute on function ticket_exige_factura(bigint) to authenticated, service_role;

create or replace function ticket_sin_factura(p_ticket bigint, p_valor boolean default true) returns void
language plpgsql security definer set search_path = public as $$
declare v_medios text;
begin
  perform exigir(es_salon(), 'Tu usuario no puede cambiar esto.');
  perform exigir(not coalesce(p_valor, true) or not exists (select 1 from facturas f where f.ticket_id = p_ticket and f.tipo = 11 and f.estado = 'autorizada' and not f.anulada),
                 'Esa mesa ya tiene factura. Para sacársela, anulala con nota de crédito.');
  if coalesce(p_valor, true) and ticket_exige_factura(p_ticket) then
    select string_agg(distinct pt.medio, ', ') into v_medios from pagos_ticket pt join medios_pago mp on mp.nombre = pt.medio
     where pt.ticket_id = p_ticket and mp.exige_factura;
    raise exception 'Se cobró con %: tiene que llevar factura.', v_medios using errcode = 'P0001';
  end if;
  update tickets set sin_factura = coalesce(p_valor, true) where id = p_ticket;
  perform exigir(found, 'No encontramos ese cobro.');
end $$;
revoke execute on function ticket_sin_factura(bigint, boolean) from public, anon;
grant execute on function ticket_sin_factura(bigint, boolean) to authenticated, service_role;

-- Los que estaban marcados "sin factura" pero se cobraron con un medio que la exige vuelven a contar como pendientes
update tickets t set sin_factura = false where t.sin_factura and ticket_exige_factura(t.id);

create or replace function facturas_pendientes() returns jsonb
language sql stable security definer set search_path = public as $$
  with e as (select activa, ambiente from facturacion where id = 1)
  select coalesce(jsonb_agg(x order by x->>'creado'), '[]') from (
    select jsonb_build_object('id', f.id, 'tipo', f.tipo, 'ticket_id', t.id, 'jornada', t.jornada, 'hora', t.hora, 'total', t.total,
             'mesa', coalesce(t.mesa_nombre, 'Mesa ' || t.mesa_numero), 'estado', f.estado, 'error', f.error, 'creado', f.creado) x
    from facturas f join tickets t on t.id = f.ticket_id
    where es_gestion() and f.tipo = 11 and f.ambiente = (select ambiente from e)
      and (f.estado = 'pendiente'
           or (f.estado = 'rechazada' and not t.sin_factura and f.creado > now() - interval '60 days'
               and not exists (select 1 from facturas g where g.ticket_id = t.id and g.tipo = 11 and g.ambiente = f.ambiente and g.estado <> 'rechazada' and not g.anulada)
               and f.id = (select max(h.id) from facturas h where h.ticket_id = t.id and h.tipo = 11 and h.ambiente = f.ambiente)))
    union all
    -- Notas de crédito que ARCA no contestó
    select jsonb_build_object('id', nc.id, 'tipo', 13, 'asociada_id', a.id, 'asociada_numero', a.numero, 'asociada_pv', a.punto_venta, 'ticket_id', a.ticket_id,
             'jornada', nc.fecha, 'hora', nc.creado, 'total', nc.total, 'mesa', null, 'estado', nc.estado, 'error', nc.error, 'creado', nc.creado, 'motivo', nc.motivo)
    from facturas nc join facturas a on a.id = nc.asociada_id
    where es_gestion() and nc.tipo = 13 and nc.estado = 'pendiente' and nc.ambiente = (select ambiente from e)
    union all
    -- Cobros con tarjeta, débito, QR o transferencia que quedaron sin factura (nunca se pidió)
    select jsonb_build_object('id', -t.id, 'tipo', 11, 'ticket_id', t.id, 'jornada', t.jornada, 'hora', t.hora, 'total', t.total,
             'mesa', coalesce(t.mesa_nombre, 'Mesa ' || t.mesa_numero), 'estado', 'falta', 'error', null, 'creado', t.hora,
             'medios', (select string_agg(distinct pt.medio, ', ') from pagos_ticket pt join medios_pago mp on mp.nombre = pt.medio where pt.ticket_id = t.id and mp.exige_factura))
    from tickets t
    where es_gestion() and (select activa from e) and t.total > 0 and t.jornada >= jornada_actual() - 60
      and ticket_exige_factura(t.id)
      and not exists (select 1 from facturas f where f.ticket_id = t.id and f.tipo = 11 and f.ambiente = (select ambiente from e)
                      and (f.estado in ('pendiente', 'rechazada') or (f.estado = 'autorizada' and not f.anulada)))
    union all
    -- Consumos a cuenta corriente sin factura de clientes que pagaron su cuenta con esos medios
    select jsonb_build_object('id', -t.id, 'tipo', 11, 'ticket_id', t.id, 'jornada', t.jornada, 'hora', t.hora, 'total', t.total,
             'mesa', coalesce(t.mesa_nombre, 'Mesa ' || t.mesa_numero), 'estado', 'cuenta', 'error', null, 'creado', t.hora,
             'cliente', c.nombre, 'cliente_doc', c.documento,
             'medios', (select string_agg(distinct m.medio, ', ') from cc_movimientos m join medios_pago mp on mp.nombre = m.medio
                        where m.cliente_id = c.id and m.tipo = 'pago' and mp.exige_factura))
    from tickets t join clientes c on c.id = t.cliente_id
    where es_gestion() and (select activa from e) and t.total > 0 and t.jornada >= jornada_actual() - 90
      and not ticket_exige_factura(t.id)
      and exists (select 1 from cc_movimientos m join medios_pago mp on mp.nombre = m.medio
                  where m.cliente_id = c.id and m.tipo = 'pago' and mp.exige_factura and m.jornada >= t.jornada)
      and not exists (select 1 from facturas f where f.ticket_id = t.id and f.tipo = 11 and f.ambiente = (select ambiente from e)
                      and (f.estado in ('pendiente', 'rechazada') or (f.estado = 'autorizada' and not f.anulada)))
  ) s
$$;
grant execute on function facturas_pendientes() to authenticated;

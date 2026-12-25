-- =====================================================================
-- Última Vuelta · «Ya lo facturé por fuera»
--   Un cobro que se facturó directo en la página de ARCA (con otro punto de venta) se marca como facturado:
--   deja de figurar en «Facturas pendientes» y en los tableros cuenta como «con factura».
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor (una vez; se puede volver a pegar).
-- =====================================================================

alter table tickets add column if not exists factura_externa text;

create or replace function ticket_facturado(p_ticket bigint) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from tickets t where t.id = p_ticket and t.factura_externa is not null)
      or exists (select 1 from facturas f where f.ticket_id = p_ticket and f.tipo = 11 and f.estado = 'autorizada' and not f.anulada
                 and f.ambiente = coalesce((select ambiente from facturacion where id = 1), 'produccion'))
$$;

-- p_detalle: el comprobante que se hizo por fuera (ej.: «C 00001-00000012»); null lo desmarca
create or replace function facturado_por_fuera(p_ticket bigint, p_detalle text) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform exigir(es_gestion(), 'Solo dueños y encargados.');
  update tickets set factura_externa = case when p_detalle is null then null else coalesce(nullif(trim(p_detalle), ''), 'Facturado por fuera del sistema') end
  where id = p_ticket;
  if not found then raise exception 'No existe el ticket %', p_ticket; end if;
end $$;
revoke execute on function facturado_por_fuera(bigint, text) from public, anon;
grant execute on function facturado_por_fuera(bigint, text) to authenticated;

create or replace function facturas_pendientes() returns jsonb
language sql stable security definer set search_path = public as $$
  with e as (select activa, ambiente from facturacion where id = 1)
  select coalesce(jsonb_agg(x order by x->>'creado'), '[]') from (
    select jsonb_build_object('id', f.id, 'tipo', f.tipo, 'ticket_id', t.id, 'jornada', t.jornada, 'hora', t.hora, 'total', t.total,
             'mesa', coalesce(t.mesa_nombre, 'Mesa ' || t.mesa_numero), 'estado', f.estado, 'error', f.error, 'creado', f.creado) x
    from facturas f join tickets t on t.id = f.ticket_id
    where es_gestion() and f.tipo = 11 and f.ambiente = (select ambiente from e)
      and t.factura_externa is null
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
      and ticket_exige_factura(t.id) and t.factura_externa is null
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
      and not ticket_exige_factura(t.id) and t.factura_externa is null
      and exists (select 1 from cc_movimientos m join medios_pago mp on mp.nombre = m.medio
                  where m.cliente_id = c.id and m.tipo = 'pago' and mp.exige_factura and m.jornada >= t.jornada)
      and not exists (select 1 from facturas f where f.ticket_id = t.id and f.tipo = 11 and f.ambiente = (select ambiente from e)
                      and (f.estado in ('pendiente', 'rechazada') or (f.estado = 'autorizada' and not f.anulada)))
  ) s
$$;
grant execute on function facturas_pendientes() to authenticated;

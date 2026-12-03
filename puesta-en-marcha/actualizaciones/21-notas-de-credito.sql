-- =====================================================================
-- Última Vuelta · Notas de crédito: por el total o por una parte, con motivo
--   · Una factura se puede anular entera o en parte (varias notas de crédito, hasta su total).
--   · La nota de crédito guarda el motivo y lo muestra impreso.
--   · Si ARCA no contesta, la nota de crédito queda en "Facturas pendientes de ARCA" (Caja).
--   Después de pegarla, volvé a publicar la función arca (funciones/arca.ts).
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor.
--   Se puede pegar más de una vez.
-- =====================================================================

alter table facturas add column if not exists motivo text check (length(motivo) <= 200);

create or replace function factura_publica(p_codigo text) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'tipo', f.tipo, 'punto_venta', f.punto_venta, 'numero', f.numero, 'fecha', f.fecha, 'total', f.total,
    'doc_tipo', f.doc_tipo, 'doc_nro', f.doc_nro, 'receptor', f.receptor, 'cond_iva_receptor', f.cond_iva_receptor,
    'estado', f.estado, 'cae', f.cae, 'cae_vence', f.cae_vence, 'ambiente', f.ambiente, 'anulada', f.anulada,
    'emisor', jsonb_build_object('cuit', e.cuit, 'razon_social', e.razon_social, 'nombre_fantasia', e.nombre_fantasia,
                                 'domicilio', e.domicilio, 'iibb', e.iibb, 'inicio_actividades', e.inicio_actividades),
    'asociada', (select jsonb_build_object('tipo', a.tipo, 'punto_venta', a.punto_venta, 'numero', a.numero, 'fecha', a.fecha, 'total', a.total) from facturas a where a.id = f.asociada_id),
    'motivo', f.motivo,
    'mesa', t.mesa_numero, 'subtotal', t.subtotal, 'descuento_pct', t.descuento_pct,
    'items', (select coalesce(jsonb_agg(jsonb_build_object('nombre', i.nombre, 'cantidad', i.cantidad, 'precio', i.precio) order by i.id), '[]')
              from ticket_items i where i.ticket_id = coalesce(f.ticket_id, (select a.ticket_id from facturas a where a.id = f.asociada_id))))
  from facturas f cross join facturacion e
  left join tickets t on t.id = coalesce(f.ticket_id, (select a.ticket_id from facturas a where a.id = f.asociada_id))
  where f.codigo = p_codigo and length(p_codigo) >= 12 and f.estado = 'autorizada'
$$;

create or replace function facturas_pendientes() returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(x order by x->>'creado'), '[]') from (
    select jsonb_build_object('id', f.id, 'tipo', f.tipo, 'ticket_id', t.id, 'jornada', t.jornada, 'hora', t.hora, 'total', t.total,
             'mesa', coalesce(t.mesa_nombre, 'Mesa ' || t.mesa_numero), 'estado', f.estado, 'error', f.error, 'creado', f.creado) x
    from facturas f join tickets t on t.id = f.ticket_id
    where es_gestion() and f.tipo = 11 and f.ambiente = (select ambiente from facturacion where id = 1)
      and (f.estado = 'pendiente'
           or (f.estado = 'rechazada' and not t.sin_factura and f.creado > now() - interval '60 days'
               and not exists (select 1 from facturas g where g.ticket_id = t.id and g.tipo = 11 and g.ambiente = f.ambiente and g.estado <> 'rechazada' and not g.anulada)
               and f.id = (select max(h.id) from facturas h where h.ticket_id = t.id and h.tipo = 11 and h.ambiente = f.ambiente)))
    union all
    -- Notas de crédito que ARCA no contestó
    select jsonb_build_object('id', nc.id, 'tipo', 13, 'asociada_id', a.id, 'asociada_numero', a.numero, 'asociada_pv', a.punto_venta, 'ticket_id', a.ticket_id,
             'jornada', nc.fecha, 'hora', nc.creado, 'total', nc.total, 'mesa', null, 'estado', nc.estado, 'error', nc.error, 'creado', nc.creado, 'motivo', nc.motivo)
    from facturas nc join facturas a on a.id = nc.asociada_id
    where es_gestion() and nc.tipo = 13 and nc.estado = 'pendiente' and nc.ambiente = (select ambiente from facturacion where id = 1)
  ) s
$$;
grant execute on function facturas_pendientes() to authenticated;

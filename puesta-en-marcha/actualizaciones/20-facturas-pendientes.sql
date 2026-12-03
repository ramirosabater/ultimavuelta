-- =====================================================================
-- Última Vuelta · Cobro "Sin factura" por defecto y facturas pendientes de ARCA
--   · Al cobrar, viene elegido "Sin factura" (se cambia en cada cobro, o en
--     Administración → Facturación si algún día se quiere al revés).
--   · Las facturas que no se pudieron hacer (ARCA caído o lento) quedan en la Caja, en
--     "Facturas pendientes de ARCA", para reintentarlas cuando vuelva. Se pueden seguir cobrando
--     y facturando otras mesas mientras tanto.
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor.
--   Se puede pegar más de una vez.
-- =====================================================================

alter table facturacion alter column facturar_siempre set default false;
update facturacion set facturar_siempre = false where facturar_siempre;

-- Las facturas que faltan: las pendientes (ARCA no contestó) y las rechazadas que todavía no se rehicieron
-- (de cobros que no se marcaron "sin factura"), en el ambiente con que se factura hoy
create or replace function facturas_pendientes() returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(x order by x->>'creado'), '[]') from (
    select jsonb_build_object('id', f.id, 'ticket_id', t.id, 'jornada', t.jornada, 'hora', t.hora, 'total', t.total,
             'mesa', coalesce(t.mesa_nombre, 'Mesa ' || t.mesa_numero), 'estado', f.estado, 'error', f.error, 'creado', f.creado) x
    from facturas f join tickets t on t.id = f.ticket_id
    where es_gestion() and f.tipo = 11 and f.ambiente = (select ambiente from facturacion where id = 1)
      and (f.estado = 'pendiente'
           or (f.estado = 'rechazada' and not t.sin_factura and f.creado > now() - interval '60 days'
               and not exists (select 1 from facturas g where g.ticket_id = t.id and g.tipo = 11 and g.ambiente = f.ambiente and g.estado <> 'rechazada' and not g.anulada)
               and f.id = (select max(h.id) from facturas h where h.ticket_id = t.id and h.tipo = 11 and h.ambiente = f.ambiente)))
  ) s
$$;
grant execute on function facturas_pendientes() to authenticated;

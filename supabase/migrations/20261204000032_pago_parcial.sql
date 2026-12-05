-- =====================================================================
-- Última Vuelta · Pago parcial de una mesa
--   Cuando alguien se va antes y deja una plata (sin elegir productos): se cobra ese monto
--   (con su medio de pago, su ticket y su factura si corresponde) y la mesa sigue abierta con lo que falta.
--   Al cobrar la mesa, lo pagado a cuenta se descuenta del total.
--   El pago parcial es un ticket sin productos (para no contar dos veces la venta de cada producto):
--   los productos van en el ticket final, que lleva "a_cuenta" con lo ya pagado.
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor (una vez; se puede volver a pegar).
-- =====================================================================

alter table tickets add column if not exists a_cuenta numeric(14,2) not null default 0;        -- lo pagado antes en pagos parciales
alter table tickets add column if not exists es_parcial boolean not null default false;      -- es un pago parcial
alter table tickets add column if not exists parcial_quien text;                             -- quién pagó (opcional)
alter table tickets add column if not exists parcial_mesa bigint references mesas(id) on delete set null;  -- la mesa, mientras sigue abierta
alter table tickets add column if not exists parcial_de bigint references tickets(id) on delete set null;  -- el ticket final de la mesa
create index if not exists tickets_parcial_mesa_idx on tickets (parcial_mesa) where parcial_mesa is not null;
alter table mesas add column if not exists pagado numeric(14,2) not null default 0;          -- pagado a cuenta (para mostrar)

-- ------------------------------------------------ cobrar una parte
create or replace function pago_parcial(p_mesa bigint, p_monto numeric, p_medio text, p_pagos jsonb default null, p_propina numeric default 0, p_quien text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  m mesas; v_t bigint; v_sub numeric; v_pagado numeric; v_falta numeric; v_j date := jornada_caja(); x jsonb; v_suma numeric := 0; v_medio text;
  v_monto numeric := round(coalesce(p_monto, 0), 2); v_prop numeric := round(coalesce(p_propina, 0), 2);
begin
  perform exigir(es_salon(), 'Tu usuario no puede cobrar.');
  select * into m from mesas where id = mesa_principal(p_mesa) for update;
  perform exigir(found, 'La mesa no existe.');
  perform exigir(v_monto > 0, 'Poné cuánto paga.');
  perform exigir(v_prop >= 0, 'La propina no puede ser negativa.');
  select sum(i.cantidad * i.precio) into v_sub from pedido_items i join pedidos p on p.id = i.pedido_id
   where p.mesa_id = m.id and p.ticket_id is null and p.confirmado;
  perform exigir(v_sub is not null, format('%s no tiene nada para cobrar.', nombre_mesa(m)));
  select coalesce(sum(total), 0) into v_pagado from tickets where parcial_mesa = m.id and parcial_de is null;
  v_falta := v_sub - v_pagado;
  perform exigir(v_monto < v_falta, format('Falta pagar %s: si paga todo eso, usá «Todo junto».', plata_txt(v_falta)));

  if p_pagos is null or jsonb_typeof(p_pagos) <> 'array' or jsonb_array_length(p_pagos) = 0 then
    p_pagos := jsonb_build_array(jsonb_build_object('medio', p_medio, 'monto', v_monto + v_prop));
  end if;
  for x in select * from jsonb_array_elements(p_pagos) loop
    perform exigir(exists (select 1 from medios_pago where nombre = x->>'medio' and activo), 'Elegí un medio de pago.');
    perform exigir(x->>'medio' <> 'Cuenta corriente', 'Un pago parcial no se puede cargar a cuenta corriente: cargalo al cobrar la mesa.');
    perform exigir(coalesce((x->>'monto')::numeric, 0) >= 0, 'Revisá los montos de los pagos.');
    v_suma := v_suma + coalesce((x->>'monto')::numeric, 0);
  end loop;
  perform exigir(abs(v_suma - (v_monto + v_prop)) < 1, format('Los pagos suman %s y hay que cobrar %s.', plata_txt(v_suma), plata_txt(v_monto + v_prop)));
  select e->>'medio' into v_medio from jsonb_array_elements(p_pagos) e order by (e->>'monto')::numeric desc limit 1;

  insert into tickets (jornada, mesa_numero, mesa_nombre, mesa_abierta, comensales, mozo_id, mozo_nombre, subtotal, descuento_pct, total, propina, medio, cobrado_por,
                       costo, es_parcial, parcial_quien, parcial_mesa)
  values (v_j, case when m.tipo = 'mesa' then m.numero end, case when m.tipo <> 'mesa' then nombre_mesa(m) end, m.abierta, null, m.mozo_id,
          (select nombre from perfiles where id = m.mozo_id), v_monto, 0, v_monto, v_prop, v_medio, auth.uid(),
          0, true, nullif(left(trim(coalesce(p_quien, '')), 30), ''), m.id)
  returning id into v_t;
  insert into ticket_pagos (ticket_id, medio, monto)
  select v_t, e->>'medio', sum((e->>'monto')::numeric) from jsonb_array_elements(p_pagos) e where (e->>'monto')::numeric > 0 group by 2;

  update mesas set pagado = v_pagado + v_monto where id = m.id;
  perform anotar('Caja', 'evento', 'tickets', v_t::text, format('Pago parcial en %s: %s%s (%s). Falta %s', nombre_mesa(m), plata_txt(v_monto),
    coalesce(' de ' || nullif(trim(coalesce(p_quien, '')), ''), ''), v_medio, plata_txt(v_falta - v_monto)));
  return jsonb_build_object('id', v_t, 'total', v_monto, 'propina', v_prop, 'medio', v_medio, 'mesa', nombre_mesa(m), 'pagado', v_pagado + v_monto, 'falta', v_falta - v_monto);
end $$;
revoke execute on function pago_parcial(bigint, numeric, text, jsonb, numeric, text) from public, anon;
grant execute on function pago_parcial(bigint, numeric, text, jsonb, numeric, text) to authenticated;

-- ------------------------------------------------ cobrar la mesa: descuenta lo pagado a cuenta
create or replace function cobrar_mesa(p_mesa bigint, p_medio text, p_descuento numeric default 0, p_pagos jsonb default null, p_propina numeric default 0)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  m mesas; v_t bigint; v_sub numeric; v_tot numeric; v_j date := jornada_caja(); r record; x jsonb; v_suma numeric := 0; v_medio text; v_prop numeric := round(coalesce(p_propina, 0), 2); v_pagado numeric;
begin
  perform exigir(es_salon(), 'Tu usuario no puede cobrar.');
  select * into m from mesas where id = p_mesa for update;
  perform exigir(found, 'La mesa no existe.');
  p_descuento := coalesce(p_descuento, 0);
  perform exigir(p_descuento between 0 and 100, 'El descuento tiene que estar entre 0 y 100 %.');
  perform exigir(v_prop >= 0, 'La propina no puede ser negativa.');

  select sum(i.cantidad * i.precio) into v_sub
  from pedido_items i join pedidos p on p.id = i.pedido_id
  where p.mesa_id = p_mesa and p.ticket_id is null and p.confirmado;
  perform exigir(v_sub is not null, format('%s no tiene nada para cobrar.', nombre_mesa(m)));
  -- Lo que ya pagaron a cuenta (pagos parciales) se descuenta
  select coalesce(sum(total), 0) into v_pagado from tickets where parcial_mesa = p_mesa and parcial_de is null;
  v_tot := round(v_sub * (1 - p_descuento / 100), 2) - v_pagado;
  perform exigir(v_tot >= 0, format('Ya pagaron a cuenta %s y lo consumido es %s: revisá los pedidos.', plata_txt(v_pagado), plata_txt(v_tot + v_pagado)));

  -- Los pagos
  if p_pagos is null or jsonb_typeof(p_pagos) <> 'array' or jsonb_array_length(p_pagos) = 0 then
    p_pagos := jsonb_build_array(jsonb_build_object('medio', p_medio, 'monto', v_tot + v_prop));
  end if;
  for x in select * from jsonb_array_elements(p_pagos) loop
    perform exigir(exists (select 1 from medios_pago where nombre = x->>'medio' and activo), 'Elegí un medio de pago.');
    perform exigir(coalesce((x->>'monto')::numeric, 0) >= 0, 'Revisá los montos de los pagos.');
    v_suma := v_suma + coalesce((x->>'monto')::numeric, 0);
  end loop;
  perform exigir(abs(v_suma - (v_tot + v_prop)) < 1, format('Los pagos suman $ %s y hay que cobrar $ %s.', replace(to_char(v_suma, 'FM999,999,990'), ',', '.'), replace(to_char(v_tot + v_prop, 'FM999,999,990'), ',', '.')));
  select e->>'medio' into v_medio from jsonb_array_elements(p_pagos) e order by (e->>'monto')::numeric desc limit 1;

  insert into tickets (jornada, mesa_numero, mesa_nombre, mesa_abierta, comensales, mozo_id, mozo_nombre, subtotal, descuento_pct, total, a_cuenta, propina, medio, cobrado_por,
                       min_cocina, min_barra)
  select v_j, case when m.tipo = 'mesa' then m.numero end, case when m.tipo <> 'mesa' then nombre_mesa(m) end, m.abierta, m.comensales, m.mozo_id,
         (select nombre from perfiles where id = m.mozo_id), v_sub, p_descuento, v_tot, v_pagado, v_prop, v_medio, auth.uid(),
         coalesce(array_agg(round(extract(epoch from p.t_cocina_listo - p.creado) / 60)::int) filter (where p.t_cocina_listo is not null), '{}'),
         coalesce(array_agg(round(extract(epoch from p.t_barra_listo  - p.creado) / 60)::int) filter (where p.t_barra_listo  is not null), '{}')
  from pedidos p where p.mesa_id = p_mesa and p.ticket_id is null and p.confirmado
  returning id into v_t;

  insert into ticket_pagos (ticket_id, medio, monto)
  select v_t, e->>'medio', sum((e->>'monto')::numeric) from jsonb_array_elements(p_pagos) e where (e->>'monto')::numeric > 0 group by 2;

  insert into ticket_items (ticket_id, producto_id, nombre, categoria, cantidad, precio, costo_unit, cortesia)
  select v_t, i.producto_id, i.nombre, c.nombre, sum(i.cantidad), i.precio, coalesce(costo_receta(i.producto_id), 0), i.cortesia
  from pedido_items i join pedidos p on p.id = i.pedido_id
  left join productos pr on pr.id = i.producto_id left join categorias c on c.id = pr.categoria_id
  where p.mesa_id = p_mesa and p.ticket_id is null and p.confirmado
  group by i.producto_id, i.nombre, c.nombre, i.precio, i.cortesia;

  update tickets set costo = (select coalesce(sum(cantidad * costo_unit), 0) from ticket_items where ticket_id = v_t) where id = v_t;

  -- Bebidas que se cuentan por unidad
  for r in select ti.producto_id, sum(ti.cantidad) q from ticket_items ti join productos p on p.id = ti.producto_id
           where ti.ticket_id = v_t and p.controla_stock group by ti.producto_id loop
    update productos set stock = greatest(0, stock - r.q) where id = r.producto_id;
    insert into movimientos_stock (producto_id, tipo, cantidad, jornada, ticket_id, usuario_id) values (r.producto_id, 'venta', -r.q, v_j, v_t, auth.uid());
  end loop;

  -- Artículos de las recetas (con la merma de limpieza)
  for r in select ri.insumo_id, sum(ti.cantidad * crudo(ri.cantidad, ri.cocido, i.merma_pct, i.rinde_coccion)) q, max(i.costo) c
           from ticket_items ti join receta_items ri on ri.producto_id = ti.producto_id join insumos i on i.id = ri.insumo_id
           where ti.ticket_id = v_t group by ri.insumo_id loop
    insert into movimientos_stock (insumo_id, tipo, cantidad, costo_unit, jornada, ticket_id, usuario_id)
    values (r.insumo_id, 'venta', -round(r.q, 3), r.c, v_j, v_t, auth.uid());
    update insumos set cantidad = greatest(0, cantidad - round(r.q, 3)) where id = r.insumo_id;
  end loop;

  -- Los pedidos quedan como historia del ticket; los del QR sin confirmar se descartan
  update pedidos set ticket_id = v_t,
    est_cocina = case when est_cocina is null then null else 'entregado'::estado_comanda end,
    est_barra  = case when est_barra  is null then null else 'entregado'::estado_comanda end
  where mesa_id = p_mesa and ticket_id is null and confirmado;
  delete from pedidos where mesa_id = p_mesa and ticket_id is null;
  -- Los pagos parciales quedan atados a este ticket
  update tickets set parcial_de = v_t, parcial_mesa = null where parcial_mesa = p_mesa and parcial_de is null;
  delete from llamados where mesa_id = p_mesa;
  update mesas set estado = 'libre', abierta = null, comensales = null, mozo_id = null, pagado = 0, activa = activa and not temporal where id = p_mesa;

  return jsonb_build_object('id', v_t, 'total', v_tot, 'subtotal', v_sub, 'propina', v_prop, 'a_cuenta', v_pagado, 'medio', v_medio, 'mesa', nombre_mesa(m));
end $$;

-- ------------------------------------------------ lo pagado a cuenta sigue a la mesa
-- Pasar a otra mesa
create or replace function mover_mesa(p_desde bigint, p_hacia bigint) returns void
language plpgsql security definer set search_path = public as $$
declare a mesas; b mesas;
begin
  perform exigir(es_salon(), 'Tu usuario no puede cambiar mesas.');
  select * into a from mesas where id = p_desde for update;
  select * into b from mesas where id = p_hacia for update;
  perform exigir(a.id is not null and b.id is not null and b.activa and not b.temporal, 'La mesa no existe.');
  perform exigir(b.estado = 'libre' and not exists (select 1 from pedidos where mesa_id = p_hacia and ticket_id is null),
                 format('La mesa %s no está libre.', b.numero));
  update pedidos set mesa_id = p_hacia where mesa_id = p_desde and ticket_id is null;
  update tickets set parcial_mesa = p_hacia where parcial_mesa = p_desde and parcial_de is null;
  update mesas set estado = case when a.estado = 'libre' then 'ocupada' else a.estado end, abierta = coalesce(a.abierta, now()),
                   comensales = a.comensales, mozo_id = coalesce(a.mozo_id, auth.uid()), pagado = a.pagado where id = p_hacia;
  update mesas set estado = 'libre', abierta = null, comensales = null, mozo_id = null, pagado = 0, activa = activa and not temporal where id = p_desde;
  delete from llamados where mesa_id = p_desde;
end $$;

-- Juntar mesas: lo pagado en las otras pasa a la principal
create or replace function juntar_mesas(p_principal bigint, p_otras bigint[]) returns void
language plpgsql security definer set search_path = public as $$
declare pr mesas; o mesas; v_id bigint; v_com int := 0;
begin
  perform exigir(es_salon(), 'Tu usuario no puede juntar mesas.');
  select * into pr from mesas where id = p_principal for update;
  perform exigir(found and pr.activa and not pr.temporal, 'Elegí una mesa del salón.');
  perform exigir(pr.junta_con is null, format('La mesa %s ya está junta con otra: elegí la principal.', pr.numero));
  perform exigir(coalesce(array_length(p_otras, 1), 0) between 1 and 12, 'Elegí con qué mesas se junta.');
  if pr.estado = 'libre' then
    update mesas set estado = 'ocupada', abierta = now(), mozo_id = auth.uid() where id = pr.id returning * into pr;
  end if;
  foreach v_id in array p_otras loop
    continue when v_id = pr.id;
    select * into o from mesas where id = v_id for update;
    perform exigir(found and o.activa and not o.temporal, 'Una de las mesas no es del salón.');
    perform exigir(o.junta_con is null or o.junta_con = pr.id, format('La mesa %s ya está junta con otra.', o.numero));
    perform exigir(not exists (select 1 from mesas where junta_con = o.id), format('La mesa %s tiene otras juntas: juntá todo en esa.', o.numero));
    v_com := v_com + coalesce(o.comensales, 0);
    update mesas set junta_con = pr.id, estado = 'ocupada', abierta = coalesce(o.abierta, pr.abierta), comensales = null,
                     mozo_id = coalesce(o.mozo_id, pr.mozo_id), pagado = 0 where id = o.id;
    -- Lo que tenía cargado (y lo que ya pagaron a cuenta) pasa a la principal
    update pedidos set mesa_id = pr.id where mesa_id = o.id and ticket_id is null;
    update tickets set parcial_mesa = pr.id where parcial_mesa = o.id and parcial_de is null;
    if exists (select 1 from llamados where mesa_id = o.id) then
      insert into llamados (mesa_id) values (pr.id) on conflict (mesa_id) do nothing;
      delete from llamados where mesa_id = o.id;
    end if;
  end loop;
  if v_com > 0 then update mesas set comensales = coalesce(comensales, 0) + v_com where id = pr.id; end if;
  update mesas set pagado = (select coalesce(sum(total), 0) from tickets where parcial_mesa = pr.id and parcial_de is null) where id = pr.id;
end $$;

-- Con plata pagada a cuenta, la mesa no se libera ni se cierra sola: hay que cobrarla
create or replace function liberar_mesa(p_mesa bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform exigir(es_salon(), 'Tu usuario no puede cambiar mesas.');
  perform exigir(not exists (select 1 from pedidos where mesa_id = p_mesa and ticket_id is null and confirmado),
                 'La mesa tiene pedidos: cobrala o anulá los pedidos primero.');
  perform exigir(not exists (select 1 from tickets where parcial_mesa = p_mesa and parcial_de is null),
                 'En esta mesa ya pagaron una parte: hay que cobrarla (o pasarle productos) antes de liberarla.');
  delete from pedidos where mesa_id = p_mesa and ticket_id is null;
  delete from llamados where mesa_id = p_mesa;
  update mesas set estado = 'libre', abierta = null, comensales = null, mozo_id = null, activa = activa and not temporal where id = p_mesa;
end $$;

create or replace function cerrar_si_vacia(p_mesa bigint) returns void
language sql security definer set search_path = public as $$
  update mesas set estado = 'libre', abierta = null, comensales = null, mozo_id = null, activa = false
  where id = p_mesa and temporal and activa and not exists (select 1 from pedidos where mesa_id = p_mesa and ticket_id is null)
    and not exists (select 1 from tickets where parcial_mesa = p_mesa and parcial_de is null)
$$;

-- =====================================================================
-- Última Vuelta · Eventos con saldo cargado
--   El organizador deja una plata (se cobra y se factura como una venta: "Saldo del evento").
--   Se le asignan una o varias mesas; lo que consumen esas mesas sale de ese saldo al cobrarlas.
--   Lo que pase del saldo se cobra normal. Al cerrar el evento, lo que sobra queda para el bar.
--   La venta se cuenta una sola vez: el depósito es la venta; al cobrar las mesas, lo que sale del saldo
--   no vuelve a sumar (queda en "evento_usado"), pero los productos sí cuentan para stock y ranking.
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor (una vez; se puede volver a pegar).
-- =====================================================================

create table if not exists eventos (
  id          bigint generated always as identity primary key,
  nombre      text not null check (length(trim(nombre)) between 2 and 60),
  organizador text check (length(organizador) <= 80),
  telefono    text check (length(telefono) <= 30),
  nota        text check (length(nota) <= 300),
  fecha       date not null default jornada_actual(),
  estado      text not null default 'abierto' check (estado in ('abierto', 'cerrado')),
  creado      timestamptz not null default now(),
  cerrado_en  timestamptz,
  sobrante    numeric(14,2)
);
alter table eventos enable row level security;
drop policy if exists eventos_leer on eventos;
create policy eventos_leer on eventos for select to authenticated using ((select es_salon()) or (select es_gestion()));
grant select on eventos to authenticated;

alter table mesas add column if not exists evento_id bigint references eventos(id) on delete set null;
alter table tickets add column if not exists evento_id bigint references eventos(id) on delete set null;
alter table tickets add column if not exists evento_usado numeric(14,2) not null default 0;   -- lo que salió del saldo del evento
alter table tickets add column if not exists es_deposito boolean not null default false;      -- plata que dejó el organizador
create index if not exists tickets_evento_idx on tickets (evento_id) where evento_id is not null;

-- Lo que queda del saldo, sin contar lo que todavía no se cobró
create or replace function evento_disponible(p_evento bigint) returns numeric
language sql stable security definer set search_path = public as $$
  select coalesce((select sum(total) from tickets where evento_id = p_evento and es_deposito), 0)
       - coalesce((select sum(evento_usado) from tickets where evento_id = p_evento and not es_deposito), 0)
$$;

-- Cómo va cada evento: lo depositado, lo consumido (cobrado + lo que están tomando ahora) y lo que queda
create or replace function eventos_estado(p_todos boolean default false) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform exigir(es_salon() or es_gestion(), 'No tenés acceso a los eventos.');
  return coalesce((select jsonb_agg(x order by (x->>'estado') = 'cerrado', (x->>'creado') desc) from (
    select jsonb_build_object('id', e.id, 'nombre', e.nombre, 'organizador', e.organizador, 'telefono', e.telefono, 'nota', e.nota,
      'fecha', e.fecha, 'estado', e.estado, 'creado', e.creado, 'sobrante', e.sobrante,
      'depositado', dep.v, 'cobrado', usado.v, 'abierto', abierto.v, 'disponible', dep.v - usado.v,
      'saldo', dep.v - usado.v - abierto.v,
      'mesas', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'nombre', nombre_mesa(m), 'estado', m.estado) order by m.numero) from mesas m where m.evento_id = e.id), '[]'),
      'depositos', coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'total', t.total, 'medio', t.medio, 'hora', t.hora) order by t.hora) from tickets t where t.evento_id = e.id and t.es_deposito), '[]')) x
    from eventos e
    cross join lateral (select coalesce(sum(total), 0) v from tickets where evento_id = e.id and es_deposito) dep
    cross join lateral (select coalesce(sum(evento_usado), 0) v from tickets where evento_id = e.id and not es_deposito) usado
    cross join lateral (select coalesce(sum(i.cantidad * i.precio), 0) - coalesce((select sum(t.total) from tickets t join mesas m2 on m2.id = t.parcial_mesa where m2.evento_id = e.id and t.parcial_de is null), 0) v
                        from pedido_items i join pedidos p on p.id = i.pedido_id join mesas m on m.id = p.mesa_id
                        where m.evento_id = e.id and p.ticket_id is null and p.confirmado) abierto
    where p_todos or e.estado = 'abierto' or e.cerrado_en > now() - interval '30 days') z), '[]');
end $$;
revoke execute on function eventos_estado(boolean) from public, anon;
grant execute on function eventos_estado(boolean) to authenticated;

create or replace function crear_evento(p_nombre text, p_organizador text default null, p_telefono text default null, p_nota text default null) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_id bigint;
begin
  perform exigir(es_salon() or es_gestion(), 'Tu usuario no puede armar eventos.');
  insert into eventos (nombre, organizador, telefono, nota)
  values (trim(p_nombre), nullif(trim(coalesce(p_organizador, '')), ''), nullif(trim(coalesce(p_telefono, '')), ''), nullif(trim(coalesce(p_nota, '')), ''))
  returning id into v_id;
  perform anotar('Salón', 'evento', 'eventos', v_id::text, format('Armó el evento «%s»', trim(p_nombre)));
  return v_id;
end $$;

create or replace function editar_evento(p_evento bigint, p_nombre text, p_organizador text default null, p_telefono text default null, p_nota text default null) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform exigir(es_salon() or es_gestion(), 'Tu usuario no puede cambiar eventos.');
  update eventos set nombre = trim(p_nombre), organizador = nullif(trim(coalesce(p_organizador, '')), ''), telefono = nullif(trim(coalesce(p_telefono, '')), ''),
         nota = nullif(trim(coalesce(p_nota, '')), '') where id = p_evento;
  perform exigir(found, 'Ese evento ya no existe.');
end $$;

-- Cargar plata al saldo del evento: es una venta (va a la caja con su medio y se factura si corresponde)
create or replace function cargar_saldo_evento(p_evento bigint, p_monto numeric, p_medio text, p_pagos jsonb default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare e eventos; v_t bigint; v_m numeric := round(coalesce(p_monto, 0), 2); x jsonb; v_suma numeric := 0; v_medio text;
begin
  perform exigir(es_salon() or es_gestion(), 'Tu usuario no puede cobrar.');
  select * into e from eventos where id = p_evento for update;
  perform exigir(found, 'Ese evento ya no existe.');
  perform exigir(e.estado = 'abierto', 'El evento está cerrado.');
  perform exigir(v_m > 0, 'Poné cuánto deja.');
  if p_pagos is null or jsonb_typeof(p_pagos) <> 'array' or jsonb_array_length(p_pagos) = 0 then
    p_pagos := jsonb_build_array(jsonb_build_object('medio', p_medio, 'monto', v_m));
  end if;
  for x in select * from jsonb_array_elements(p_pagos) loop
    perform exigir(exists (select 1 from medios_pago where nombre = x->>'medio' and activo), 'Elegí un medio de pago.');
    perform exigir(x->>'medio' <> 'Cuenta corriente', 'El saldo de un evento no se puede cargar a cuenta corriente.');
    perform exigir(coalesce((x->>'monto')::numeric, 0) >= 0, 'Revisá los montos.');
    v_suma := v_suma + coalesce((x->>'monto')::numeric, 0);
  end loop;
  perform exigir(abs(v_suma - v_m) < 1, format('Los pagos suman %s y el saldo a cargar es %s.', plata_txt(v_suma), plata_txt(v_m)));
  select el->>'medio' into v_medio from jsonb_array_elements(p_pagos) el order by (el->>'monto')::numeric desc limit 1;
  insert into tickets (jornada, mesa_nombre, subtotal, descuento_pct, total, propina, medio, cobrado_por, costo, es_deposito, evento_id)
  values (jornada_caja(), left('Evento: ' || e.nombre, 60), v_m, 0, v_m, 0, v_medio, auth.uid(), 0, true, e.id)
  returning id into v_t;
  insert into ticket_pagos (ticket_id, medio, monto)
  select v_t, el->>'medio', sum((el->>'monto')::numeric) from jsonb_array_elements(p_pagos) el where (el->>'monto')::numeric > 0 group by 2;
  perform anotar('Caja', 'evento', 'tickets', v_t::text, format('Cargó %s al saldo del evento «%s» (%s)', plata_txt(v_m), e.nombre, v_medio));
  return jsonb_build_object('id', v_t, 'total', v_m, 'medio', v_medio, 'disponible', evento_disponible(e.id));
end $$;

-- Asignar (o sacar) una mesa al evento
create or replace function mesa_evento(p_mesa bigint, p_evento bigint) returns void
language plpgsql security definer set search_path = public as $$
declare m mesas;
begin
  perform exigir(es_salon() or es_gestion(), 'Tu usuario no puede cambiar mesas.');
  select * into m from mesas where id = mesa_principal(p_mesa) for update;
  perform exigir(found, 'La mesa no existe.');
  if p_evento is not null then
    perform exigir(exists (select 1 from eventos where id = p_evento and estado = 'abierto'), 'Ese evento está cerrado.');
  end if;
  update mesas set evento_id = p_evento where id = m.id or junta_con = m.id;
end $$;

-- Cerrar el evento: tiene que tener todas sus mesas cobradas. Lo que sobra queda para el bar.
create or replace function cerrar_evento(p_evento bigint) returns jsonb
language plpgsql security definer set search_path = public as $$
declare e eventos; v_sobra numeric;
begin
  perform exigir(es_salon() or es_gestion(), 'Tu usuario no puede cerrar eventos.');
  select * into e from eventos where id = p_evento for update;
  perform exigir(found, 'Ese evento ya no existe.');
  perform exigir(e.estado = 'abierto', 'El evento ya está cerrado.');
  perform exigir(not exists (select 1 from mesas m where m.evento_id = e.id and exists (select 1 from pedidos p where p.mesa_id = m.id and p.ticket_id is null and p.confirmado)),
                 'Todavía hay mesas del evento sin cobrar: cobralas primero.');
  v_sobra := greatest(0, evento_disponible(e.id));
  update mesas set evento_id = null where evento_id = e.id;
  update eventos set estado = 'cerrado', cerrado_en = now(), sobrante = v_sobra where id = e.id;
  perform anotar('Salón', 'evento', 'eventos', e.id::text, format('Cerró el evento «%s»%s', e.nombre,
    case when v_sobra > 0 then format('; sobraron %s (quedan para el bar)', plata_txt(v_sobra)) else '' end));
  return jsonb_build_object('sobrante', v_sobra);
end $$;

revoke execute on function crear_evento(text, text, text, text), editar_evento(bigint, text, text, text, text), cargar_saldo_evento(bigint, numeric, text, jsonb),
  mesa_evento(bigint, bigint), cerrar_evento(bigint), evento_disponible(bigint) from public, anon;
grant execute on function crear_evento(text, text, text, text), editar_evento(bigint, text, text, text, text), cargar_saldo_evento(bigint, numeric, text, jsonb),
  mesa_evento(bigint, bigint), cerrar_evento(bigint), evento_disponible(bigint) to authenticated;

-- ------------------------------------------------ cobrar una mesa del evento: usa el saldo
create or replace function cobrar_mesa(p_mesa bigint, p_medio text, p_descuento numeric default 0, p_pagos jsonb default null, p_propina numeric default 0)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  m mesas; v_t bigint; v_sub numeric; v_tot numeric; v_j date := jornada_caja(); r record; x jsonb; v_suma numeric := 0; v_medio text; v_prop numeric := round(coalesce(p_propina, 0), 2); v_pagado numeric; v_ev eventos; v_usado numeric := 0;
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
  -- Mesa de un evento: lo consumido sale del saldo que dejó el organizador (lo que pase de eso se cobra normal)
  if m.evento_id is not null then
    select * into v_ev from eventos where id = m.evento_id;
    if found and v_ev.estado = 'abierto' then
      v_usado := least(v_tot, greatest(0, evento_disponible(v_ev.id)));
      v_tot := v_tot - v_usado;
    end if;
  end if;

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

  insert into tickets (jornada, mesa_numero, mesa_nombre, mesa_abierta, comensales, mozo_id, mozo_nombre, subtotal, descuento_pct, total, a_cuenta, propina, medio, cobrado_por, evento_id, evento_usado,
                       min_cocina, min_barra)
  select v_j, case when m.tipo = 'mesa' then m.numero end, case when m.tipo <> 'mesa' then nombre_mesa(m) end, m.abierta, m.comensales, m.mozo_id,
         (select nombre from perfiles where id = m.mozo_id), v_sub, p_descuento, v_tot, v_pagado, v_prop, v_medio, auth.uid(), case when v_usado > 0 or v_ev.id is not null then v_ev.id end, v_usado,
         coalesce(array_agg(round(extract(epoch from p.t_cocina_listo - p.creado) / 60)::int) filter (where p.t_cocina_listo is not null), '{}'),
         coalesce(array_agg(round(extract(epoch from p.t_barra_listo  - p.creado) / 60)::int) filter (where p.t_barra_listo  is not null), '{}')
  from pedidos p where p.mesa_id = p_mesa and p.ticket_id is null and p.confirmado
  returning id into v_t;

  insert into ticket_pagos (ticket_id, medio, monto)
  select v_t, e->>'medio', sum((e->>'monto')::numeric) from jsonb_array_elements(p_pagos) e where (e->>'monto')::numeric > 0 group by 2;

  insert into ticket_items (ticket_id, producto_id, nombre, categoria, cantidad, precio, costo_unit, cortesia, promo)
  select v_t, i.producto_id, i.nombre, c.nombre, sum(i.cantidad), i.precio, coalesce(costo_receta(i.producto_id), 0), i.cortesia, i.promo
  from pedido_items i join pedidos p on p.id = i.pedido_id
  left join productos pr on pr.id = i.producto_id left join categorias c on c.id = pr.categoria_id
  where p.mesa_id = p_mesa and p.ticket_id is null and p.confirmado
  group by i.producto_id, i.nombre, c.nombre, i.precio, i.cortesia, i.promo;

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
  update mesas set estado = 'libre', abierta = null, comensales = null, mozo_id = null, pagado = 0, evento_id = null, activa = activa and not temporal where id = p_mesa;

  return jsonb_build_object('id', v_t, 'total', v_tot, 'subtotal', v_sub, 'propina', v_prop, 'a_cuenta', v_pagado, 'evento_usado', v_usado, 'evento', v_ev.nombre, 'medio', v_medio, 'mesa', nombre_mesa(m));
end $$;

-- ------------------------------------------------ al pasar o liberar una mesa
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
                   comensales = a.comensales, mozo_id = coalesce(a.mozo_id, auth.uid()), pagado = a.pagado, evento_id = a.evento_id where id = p_hacia;
  update mesas set estado = 'libre', abierta = null, comensales = null, mozo_id = null, pagado = 0, evento_id = null, activa = activa and not temporal where id = p_desde;
  delete from llamados where mesa_id = p_desde;
end $$;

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
  update mesas set estado = 'libre', abierta = null, comensales = null, mozo_id = null, evento_id = null, activa = activa and not temporal where id = p_mesa;
end $$;

create or replace function cerrar_si_vacia(p_mesa bigint) returns void
language sql security definer set search_path = public as $$
  update mesas set estado = 'libre', abierta = null, comensales = null, mozo_id = null, evento_id = null, activa = false
  where id = p_mesa and temporal and activa and not exists (select 1 from pedidos where mesa_id = p_mesa and ticket_id is null)
    and not exists (select 1 from tickets where parcial_mesa = p_mesa and parcial_de is null)
$$;

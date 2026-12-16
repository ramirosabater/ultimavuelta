-- =====================================================================
-- Última Vuelta · Paquete del evento (presupuesto)
--   Al armar el evento se cargan sus artículos: productos de la carta, artículos del stock o cosas nuevas
--   (que quedan como artículo del stock). Cada uno con cuánto le salió al bar y cuánto se les cobra.
--   · Lo que se les cobra (el paquete) sale del saldo del evento, igual que lo que consumen las mesas.
--   · El costo, si se marca, se carga como gasto del evento (queda en Gastos → Por pagar para elegir con qué se pagó).
--   · Al cerrar el evento, el paquete descuenta su stock.
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor (una vez; se puede volver a pegar).
-- =====================================================================

create table if not exists evento_items (
  id          bigint generated always as identity primary key,
  evento_id   bigint not null references eventos(id) on delete cascade,
  producto_id bigint references productos(id) on delete set null,
  insumo_id   bigint references insumos(id) on delete set null,
  nombre      text not null check (length(trim(nombre)) between 1 and 80),
  unidad      text not null default 'u.',
  cantidad    numeric(12,3) not null check (cantidad > 0),
  costo_unit  numeric(14,2) not null default 0 check (costo_unit >= 0),
  precio_unit numeric(14,2) not null default 0 check (precio_unit >= 0),
  gasto_id    bigint references gastos(id) on delete set null,
  creado      timestamptz not null default now()
);
create index if not exists evento_items_evento_idx on evento_items (evento_id);
alter table evento_items enable row level security;
drop policy if exists evento_items_leer on evento_items;
create policy evento_items_leer on evento_items for select to authenticated using ((select es_salon()) or (select es_gestion()));
grant select on evento_items to authenticated;
alter table gastos add column if not exists evento_id bigint references eventos(id) on delete set null;

-- Lo que queda del saldo: depositado − lo cobrado de las mesas − el paquete
create or replace function evento_disponible(p_evento bigint) returns numeric
language sql stable security definer set search_path = public as $$
  select coalesce((select sum(total) from tickets where evento_id = p_evento and es_deposito), 0)
       - coalesce((select sum(evento_usado) from tickets where evento_id = p_evento and not es_deposito), 0)
       - coalesce((select sum(cantidad * precio_unit) from evento_items where evento_id = p_evento), 0)
$$;

-- Guardar el paquete entero (lo que viene reemplaza lo que había). Ítem:
--   {id?, producto_id? | insumo_id? | nuevo: {nombre, unidad} | concepto: true + nombre + unidad, cantidad, costo_unit, precio_unit, gasto: bool}
create or replace function guardar_paquete_evento(p_evento bigint, p_items jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare e eventos; x jsonb; v_id bigint; v_ins bigint; v_prod bigint; v_nombre text; v_unidad text; v_q numeric; v_c numeric; v_p numeric;
        v_gasto bigint; ant evento_items; v_vivos bigint[] := '{}';
begin
  perform exigir(es_gestion(), 'El paquete del evento lo arman los dueños o el encargado.');
  select * into e from eventos where id = p_evento for update;
  perform exigir(found, 'Ese evento ya no existe.');
  perform exigir(e.estado = 'abierto', 'El evento está cerrado.');
  perform exigir(jsonb_typeof(p_items) = 'array' and jsonb_array_length(p_items) <= 100, 'Revisá la lista.');
  for x in select * from jsonb_array_elements(p_items) loop
    v_q := round(coalesce(nullif(x->>'cantidad', '')::numeric, 0), 3);
    v_c := round(coalesce(nullif(x->>'costo_unit', '')::numeric, 0), 2);
    v_p := round(coalesce(nullif(x->>'precio_unit', '')::numeric, 0), 2);
    perform exigir(v_q > 0, 'Cada artículo necesita una cantidad.');
    perform exigir(v_c >= 0 and v_p >= 0, 'Los montos no pueden ser negativos.');
    v_prod := nullif(x->>'producto_id', '')::bigint; v_ins := nullif(x->>'insumo_id', '')::bigint;
    if v_prod is not null then
      select nombre, 'u.' into v_nombre, v_unidad from productos where id = v_prod;
      perform exigir(v_nombre is not null, 'Uno de los productos ya no existe.');
    elsif v_ins is not null then
      select nombre, unidad into v_nombre, v_unidad from insumos where id = v_ins;
      perform exigir(v_nombre is not null, 'Uno de los artículos ya no existe.');
    elsif coalesce((x->>'concepto')::boolean, false) then
      -- Concepto del presupuesto (ej.: "Recepción de bienvenida", "Plato principal"): solo en el evento, sin stock
      v_nombre := trim(coalesce(x->>'nombre', ''));
      v_unidad := coalesce(nullif(trim(coalesce(x->>'unidad', '')), ''), 'u.');
      perform exigir(length(v_nombre) between 2 and 80, 'Poné el nombre del concepto.');
    else
      -- Nuevo: queda como artículo del stock (o se usa el que ya existe con ese nombre)
      v_nombre := trim(coalesce(x->'nuevo'->>'nombre', x->>'nombre', ''));
      v_unidad := coalesce(nullif(trim(coalesce(x->'nuevo'->>'unidad', x->>'unidad', '')), ''), 'u.');
      perform exigir(length(v_nombre) between 2 and 80, 'Poné el nombre del artículo nuevo.');
      select id into v_ins from insumos where lower(nombre) = lower(v_nombre);
      if v_ins is null then
        insert into insumos (nombre, unidad, cantidad, minimo, costo) values (v_nombre, v_unidad, 0, 0, v_c) returning id into v_ins;
      end if;
    end if;
    -- El ítem (si venía con id, se actualiza)
    v_id := nullif(x->>'id', '')::bigint;
    select * into ant from evento_items where id = v_id and evento_id = e.id;
    if ant.id is null then
      insert into evento_items (evento_id, producto_id, insumo_id, nombre, unidad, cantidad, costo_unit, precio_unit)
      values (e.id, v_prod, v_ins, v_nombre, v_unidad, v_q, v_c, v_p) returning id into v_id;
    else
      update evento_items set producto_id = v_prod, insumo_id = v_ins, nombre = v_nombre, unidad = v_unidad, cantidad = v_q, costo_unit = v_c, precio_unit = v_p where id = v_id;
    end if;
    v_vivos := v_vivos || v_id;
    -- El gasto: se crea o se actualiza (por pagar); si se desmarca, se borra el que estaba pendiente
    select gasto_id into v_gasto from evento_items where id = v_id;
    if coalesce((x->>'gasto')::boolean, false) and round(v_q * v_c, 2) > 0 then
      if v_gasto is null or not exists (select 1 from gastos where id = v_gasto) then
        insert into gastos (fecha, concepto, categoria, monto, estado, vence, origen, usuario_id, evento_id, nota)
        values (hoy_local(), left(format('Evento %s: %s', e.nombre, v_nombre), 120), 'Eventos', round(v_q * v_c, 2), 'pendiente', hoy_local(), 'manual', auth.uid(), e.id,
                format('%s %s × %s', v_q, v_unidad, plata_txt(v_c)))
        returning id into v_gasto;
        update evento_items set gasto_id = v_gasto where id = v_id;
      else
        update gastos set monto = round(v_q * v_c, 2), concepto = left(format('Evento %s: %s', e.nombre, v_nombre), 120),
               nota = format('%s %s × %s', v_q, v_unidad, plata_txt(v_c)) where id = v_gasto and estado = 'pendiente';
      end if;
    elsif v_gasto is not null then
      delete from gastos where id = v_gasto and estado = 'pendiente';
      update evento_items set gasto_id = null where id = v_id;
    end if;
  end loop;
  -- Los que sacaron de la lista (y su gasto, si todavía estaba por pagar)
  delete from gastos where id in (select gasto_id from evento_items where evento_id = e.id and not (id = any (v_vivos))) and estado = 'pendiente';
  delete from evento_items where evento_id = e.id and not (id = any (v_vivos));
  perform anotar('Salón', 'evento', 'eventos', e.id::text, format('Armó el paquete del evento «%s»: %s', e.nombre,
    plata_txt(coalesce((select sum(cantidad * precio_unit) from evento_items where evento_id = e.id), 0))));
  return jsonb_build_object('precio', (select coalesce(sum(cantidad * precio_unit), 0) from evento_items where evento_id = e.id),
                            'costo', (select coalesce(sum(cantidad * costo_unit), 0) from evento_items where evento_id = e.id));
end $$;
revoke execute on function guardar_paquete_evento(bigint, jsonb) from public, anon;
grant execute on function guardar_paquete_evento(bigint, jsonb) to authenticated;

-- El estado de los eventos, con el paquete
create or replace function eventos_estado(p_todos boolean default false) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform exigir(es_salon() or es_gestion(), 'No tenés acceso a los eventos.');
  return coalesce((select jsonb_agg(x order by (x->>'estado') = 'cerrado', (x->>'creado') desc) from (
    select jsonb_build_object('id', e.id, 'nombre', e.nombre, 'organizador', e.organizador, 'telefono', e.telefono, 'nota', e.nota,
      'fecha', e.fecha, 'estado', e.estado, 'creado', e.creado, 'sobrante', e.sobrante,
      'depositado', dep.v, 'cobrado', usado.v, 'abierto', abierto.v, 'disponible', dep.v - usado.v - paq.precio,
      'saldo', dep.v - usado.v - abierto.v - paq.precio,
      'paquete', paq.precio, 'paquete_costo', paq.costo,
      'items', coalesce((select jsonb_agg(jsonb_build_object('id', it.id, 'producto_id', it.producto_id, 'insumo_id', it.insumo_id, 'nombre', it.nombre, 'unidad', it.unidad,
                 'cantidad', it.cantidad, 'costo_unit', it.costo_unit, 'precio_unit', it.precio_unit, 'gasto', it.gasto_id is not null, 'gasto_id', it.gasto_id) order by it.id)
               from evento_items it where it.evento_id = e.id), '[]'),
      'mesas', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'nombre', nombre_mesa(m), 'estado', m.estado) order by m.numero) from mesas m where m.evento_id = e.id), '[]'),
      'depositos', coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'total', t.total, 'medio', t.medio, 'hora', t.hora) order by t.hora) from tickets t where t.evento_id = e.id and t.es_deposito), '[]')) x
    from eventos e
    cross join lateral (select coalesce(sum(total), 0) v from tickets where evento_id = e.id and es_deposito) dep
    cross join lateral (select coalesce(sum(evento_usado), 0) v from tickets where evento_id = e.id and not es_deposito) usado
    cross join lateral (select coalesce(sum(cantidad * precio_unit), 0) precio, coalesce(sum(cantidad * costo_unit), 0) costo from evento_items where evento_id = e.id) paq
    cross join lateral (select coalesce(sum(i.cantidad * i.precio), 0) - coalesce((select sum(t.total) from tickets t join mesas m2 on m2.id = t.parcial_mesa where m2.evento_id = e.id and t.parcial_de is null), 0) v
                        from pedido_items i join pedidos p on p.id = i.pedido_id join mesas m on m.id = p.mesa_id
                        where m.evento_id = e.id and p.ticket_id is null and p.confirmado) abierto
    where p_todos or e.estado = 'abierto' or e.cerrado_en > now() - interval '30 days') z), '[]');
end $$;

-- Cerrar: además descuenta el stock del paquete y no deja cerrar si falta cobrar
create or replace function cerrar_evento(p_evento bigint) returns jsonb
language plpgsql security definer set search_path = public as $$
declare e eventos; v_sobra numeric; it record; r record; v_j date := jornada_caja();
begin
  perform exigir(es_salon() or es_gestion(), 'Tu usuario no puede cerrar eventos.');
  select * into e from eventos where id = p_evento for update;
  perform exigir(found, 'Ese evento ya no existe.');
  perform exigir(e.estado = 'abierto', 'El evento ya está cerrado.');
  perform exigir(not exists (select 1 from mesas m where m.evento_id = e.id and exists (select 1 from pedidos p where p.mesa_id = m.id and p.ticket_id is null and p.confirmado)),
                 'Todavía hay mesas del evento sin cobrar: cobralas primero.');
  perform exigir(evento_disponible(e.id) > -1, format('Falta cobrar %s del evento (el paquete pasa lo cargado): cargalo con «Cargar saldo» y después cerrá.', plata_txt(-evento_disponible(e.id))));
  v_sobra := greatest(0, evento_disponible(e.id));
  -- El paquete descuenta su stock: los productos por su receta (o su unidad), los artículos directo
  for it in select * from evento_items where evento_id = e.id loop
    if it.producto_id is not null then
      update productos set stock = greatest(0, stock - it.cantidad) where id = it.producto_id and controla_stock;
      if found then insert into movimientos_stock (producto_id, tipo, cantidad, jornada, usuario_id, nota) values (it.producto_id, 'venta', -it.cantidad, v_j, auth.uid(), left('Evento: ' || e.nombre, 120)); end if;
      for r in select ri.insumo_id, it.cantidad * crudo(ri.cantidad, ri.cocido, i.merma_pct, i.rinde_coccion) q, i.costo c
               from receta_items ri join insumos i on i.id = ri.insumo_id where ri.producto_id = it.producto_id loop
        insert into movimientos_stock (insumo_id, tipo, cantidad, costo_unit, jornada, usuario_id, nota) values (r.insumo_id, 'venta', -round(r.q, 3), r.c, v_j, auth.uid(), left('Evento: ' || e.nombre, 120));
        update insumos set cantidad = greatest(0, cantidad - round(r.q, 3)) where id = r.insumo_id;
      end loop;
    elsif it.insumo_id is not null then
      insert into movimientos_stock (insumo_id, tipo, cantidad, costo_unit, jornada, usuario_id, nota) values (it.insumo_id, 'venta', -it.cantidad, it.costo_unit, v_j, auth.uid(), left('Evento: ' || e.nombre, 120));
      update insumos set cantidad = greatest(0, cantidad - it.cantidad) where id = it.insumo_id;
    end if;
  end loop;
  update mesas set evento_id = null where evento_id = e.id;
  update eventos set estado = 'cerrado', cerrado_en = now(), sobrante = v_sobra where id = e.id;
  perform anotar('Salón', 'evento', 'eventos', e.id::text, format('Cerró el evento «%s»%s', e.nombre,
    case when v_sobra > 0 then format('; sobraron %s (quedan para el bar)', plata_txt(v_sobra)) else '' end));
  return jsonb_build_object('sobrante', v_sobra);
end $$;

-- =====================================================================
-- Última Vuelta · Eventos a partir del presupuesto
--   El evento es el presupuesto: ficha (agasajado, fecha, salón, horario, invitados, celíacos, vegetarianos, show),
--   conceptos por persona (se multiplican por los invitados), fijos y a consumo (se cuenta lo que se consume de verdad),
--   el menú y las condiciones. Desde la app se imprime / guarda el presupuesto en PDF.
--   Etapas: Presupuesto → Señado (seña cobrada) → Pagado → Cerrado.
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor (una vez; se puede volver a pegar).
-- =====================================================================

alter table eventos add column if not exists invitados int check (invitados between 1 and 2000);
alter table eventos add column if not exists sector text check (length(sector) <= 60);
alter table eventos add column if not exists horario text check (length(horario) <= 60);
alter table eventos add column if not exists celiacos text check (length(celiacos) <= 60);
alter table eventos add column if not exists vegetarianos text check (length(vegetarianos) <= 60);
alter table eventos add column if not exists show text check (length(show) <= 120);
alter table eventos add column if not exists menu text check (length(menu) <= 6000);
alter table eventos add column if not exists condiciones text check (length(condiciones) <= 4000);
alter table eventos add column if not exists emision date;
alter table eventos add column if not exists sena_pct numeric(5,2) not null default 30 check (sena_pct between 0 and 100);
alter table evento_items add column if not exists tipo text not null default 'fijo' check (tipo in ('persona', 'fijo', 'consumo'));
alter table evento_items add column if not exists consumido numeric(12,3) check (consumido >= 0);   -- a consumo: lo que se consumió de verdad
alter table evento_items add column if not exists orden int not null default 0;

-- Las condiciones de siempre (se pueden cambiar en cada evento)
insert into parametros (clave, valor, descripcion) values ('eventos_condiciones',
'• Validez del presupuesto: 15 días corridos a partir de la fecha de emisión.
• Impuestos: los valores expresados no incluyen IVA.
• Reserva de fecha: se requiere una seña del 30% al momento de aprobar el presupuesto.
• Actualización: los valores pueden sufrir variaciones de acuerdo al índice de costos de insumos hasta la congelación del saldo.
• Cancelación total: el saldo restante del evento deberá estar abonado 72 hs hábiles antes de la realización del mismo.',
 'Condiciones que van al pie de los presupuestos de eventos') on conflict (clave) do nothing;

-- La ficha del evento (todo junto). Al cambiar los invitados, los conceptos "por persona" se recalculan.
create or replace function guardar_ficha_evento(p_evento bigint, p_datos jsonb) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_id bigint := p_evento; d jsonb := p_datos; v_inv int := nullif(d->>'invitados', '')::int;
begin
  perform exigir(es_salon() or es_gestion(), 'Tu usuario no puede armar eventos.');
  perform exigir(length(trim(coalesce(d->>'nombre', ''))) between 2 and 60, 'Poné el nombre del evento (el agasajado o la empresa).');
  if v_id is null then
    insert into eventos (nombre) values (trim(d->>'nombre')) returning id into v_id;
    perform anotar('Salón', 'evento', 'eventos', v_id::text, format('Armó el evento «%s»', trim(d->>'nombre')));
  end if;
  update eventos set nombre = trim(d->>'nombre'),
    organizador = nullif(trim(coalesce(d->>'organizador', '')), ''), telefono = nullif(trim(coalesce(d->>'telefono', '')), ''),
    nota = nullif(trim(coalesce(d->>'nota', '')), ''), fecha = coalesce(nullif(d->>'fecha', '')::date, fecha),
    invitados = v_inv, sector = nullif(trim(coalesce(d->>'sector', '')), ''), horario = nullif(trim(coalesce(d->>'horario', '')), ''),
    celiacos = nullif(trim(coalesce(d->>'celiacos', '')), ''), vegetarianos = nullif(trim(coalesce(d->>'vegetarianos', '')), ''),
    show = nullif(trim(coalesce(d->>'show', '')), ''), menu = nullif(trim(coalesce(d->>'menu', '')), ''),
    condiciones = case when d ? 'condiciones' then nullif(trim(coalesce(d->>'condiciones', '')), '') else condiciones end,
    emision = coalesce(nullif(d->>'emision', '')::date, emision, hoy_local()),
    sena_pct = coalesce(nullif(d->>'sena_pct', '')::numeric, sena_pct)
  where id = v_id and estado = 'abierto';
  perform exigir(found, 'Ese evento no existe o ya está cerrado.');
  if v_inv is not null then update evento_items set cantidad = v_inv where evento_id = v_id and tipo = 'persona'; end if;
  return v_id;
end $$;
revoke execute on function guardar_ficha_evento(bigint, jsonb) from public, anon;
grant execute on function guardar_ficha_evento(bigint, jsonb) to authenticated;

-- A consumo: sumar o restar lo que se va consumiendo (la barra o la moza, durante el evento)
create or replace function contar_consumo_evento(p_item bigint, p_delta numeric) returns numeric
language plpgsql security definer set search_path = public as $$
declare v numeric;
begin
  perform exigir(es_salon() or es_gestion(), 'Tu usuario no puede cargar consumos del evento.');
  update evento_items it set consumido = greatest(0, coalesce(consumido, 0) + p_delta)
   where it.id = p_item and it.tipo = 'consumo' and exists (select 1 from eventos e where e.id = it.evento_id and e.estado = 'abierto')
  returning consumido into v;
  perform exigir(v is not null, 'Ese concepto no es a consumo o el evento está cerrado.');
  return v;
end $$;
revoke execute on function contar_consumo_evento(bigint, numeric) from public, anon;
grant execute on function contar_consumo_evento(bigint, numeric) to authenticated;

create or replace function evento_disponible(p_evento bigint) returns numeric
language sql stable security definer set search_path = public as $$
  select coalesce((select sum(total) from tickets where evento_id = p_evento and es_deposito), 0)
       - coalesce((select sum(evento_usado) from tickets where evento_id = p_evento and not es_deposito), 0)
       - coalesce((select sum((case when tipo = 'consumo' then coalesce(consumido, cantidad) else cantidad end) * precio_unit) from evento_items where evento_id = p_evento), 0)
$$;


create or replace function guardar_paquete_evento(p_evento bigint, p_items jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare e eventos; x jsonb; v_tipo text; v_id bigint; v_ins bigint; v_prod bigint; v_nombre text; v_unidad text; v_q numeric; v_c numeric; v_p numeric;
        v_gasto bigint; ant evento_items; v_vivos bigint[] := '{}';
begin
  perform exigir(es_gestion(), 'El paquete del evento lo arman los dueños o el encargado.');
  select * into e from eventos where id = p_evento for update;
  perform exigir(found, 'Ese evento ya no existe.');
  perform exigir(e.estado = 'abierto', 'El evento está cerrado.');
  perform exigir(jsonb_typeof(p_items) = 'array' and jsonb_array_length(p_items) <= 100, 'Revisá la lista.');
  for x in select * from jsonb_array_elements(p_items) loop
    v_tipo := coalesce(nullif(x->>'tipo', ''), 'fijo');
    perform exigir(v_tipo in ('persona', 'fijo', 'consumo'), 'Tipo de concepto no válido.');
    -- Por persona: la cantidad son los invitados
    v_q := case when v_tipo = 'persona' and coalesce(e.invitados, 0) > 0 then e.invitados else round(coalesce(nullif(x->>'cantidad', '')::numeric, 0), 3) end;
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
      insert into evento_items (evento_id, producto_id, insumo_id, nombre, unidad, cantidad, costo_unit, precio_unit, tipo, orden)
      values (e.id, v_prod, v_ins, v_nombre, v_unidad, v_q, v_c, v_p, v_tipo, coalesce(nullif(x->>'orden', '')::int, 0)) returning id into v_id;
    else
      update evento_items set producto_id = v_prod, insumo_id = v_ins, nombre = v_nombre, unidad = v_unidad, cantidad = v_q, costo_unit = v_c, precio_unit = v_p, tipo = v_tipo,
             orden = coalesce(nullif(x->>'orden', '')::int, orden), consumido = case when v_tipo = 'consumo' then consumido end where id = v_id;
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
    plata_txt(coalesce((select sum((case when tipo = 'consumo' then coalesce(consumido, cantidad) else cantidad end) * precio_unit) from evento_items where evento_id = e.id), 0))));
  return jsonb_build_object('precio', (select coalesce(sum((case when tipo = 'consumo' then coalesce(consumido, cantidad) else cantidad end) * precio_unit), 0) from evento_items where evento_id = e.id),
                            'costo', (select coalesce(sum((case when tipo = 'consumo' then coalesce(consumido, cantidad) else cantidad end) * costo_unit), 0) from evento_items where evento_id = e.id));
end $$;

create or replace function eventos_estado(p_todos boolean default false) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform exigir(es_salon() or es_gestion(), 'No tenés acceso a los eventos.');
  return coalesce((select jsonb_agg(x order by (x->>'estado') = 'cerrado', (x->>'creado') desc) from (
    select jsonb_build_object('id', e.id, 'nombre', e.nombre, 'invitados', e.invitados, 'sector', e.sector, 'horario', e.horario,
      'celiacos', e.celiacos, 'vegetarianos', e.vegetarianos, 'show', e.show, 'menu', e.menu, 'condiciones', e.condiciones, 'emision', e.emision, 'sena_pct', e.sena_pct, 'organizador', e.organizador, 'telefono', e.telefono, 'nota', e.nota,
      'fecha', e.fecha, 'estado', e.estado, 'creado', e.creado, 'sobrante', e.sobrante,
      'depositado', dep.v, 'cobrado', usado.v, 'abierto', abierto.v, 'disponible', dep.v - usado.v - paq.precio,
      'saldo', dep.v - usado.v - abierto.v - paq.precio,
      'paquete', paq.precio, 'paquete_costo', paq.costo,
      'items', coalesce((select jsonb_agg(jsonb_build_object('id', it.id, 'producto_id', it.producto_id, 'insumo_id', it.insumo_id, 'nombre', it.nombre, 'unidad', it.unidad,
                 'cantidad', it.cantidad, 'tipo', it.tipo, 'consumido', it.consumido, 'costo_unit', it.costo_unit, 'precio_unit', it.precio_unit, 'gasto', it.gasto_id is not null, 'gasto_id', it.gasto_id) order by it.orden, it.id)
               from evento_items it where it.evento_id = e.id), '[]'),
      'mesas', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'nombre', nombre_mesa(m), 'estado', m.estado) order by m.numero) from mesas m where m.evento_id = e.id), '[]'),
      'depositos', coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'total', t.total, 'medio', t.medio, 'hora', t.hora) order by t.hora) from tickets t where t.evento_id = e.id and t.es_deposito), '[]')) x
    from eventos e
    cross join lateral (select coalesce(sum(total), 0) v from tickets where evento_id = e.id and es_deposito) dep
    cross join lateral (select coalesce(sum(evento_usado), 0) v from tickets where evento_id = e.id and not es_deposito) usado
    cross join lateral (select coalesce(sum((case when tipo = 'consumo' then coalesce(consumido, cantidad) else cantidad end) * precio_unit), 0) precio, coalesce(sum((case when tipo = 'consumo' then coalesce(consumido, cantidad) else cantidad end) * costo_unit), 0) costo from evento_items where evento_id = e.id) paq
    cross join lateral (select coalesce(sum(i.cantidad * i.precio), 0) - coalesce((select sum(t.total) from tickets t join mesas m2 on m2.id = t.parcial_mesa where m2.evento_id = e.id and t.parcial_de is null), 0) v
                        from pedido_items i join pedidos p on p.id = i.pedido_id join mesas m on m.id = p.mesa_id
                        where m.evento_id = e.id and p.ticket_id is null and p.confirmado) abierto
    where p_todos or e.estado = 'abierto' or e.cerrado_en > now() - interval '30 days') z), '[]');
end $$;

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
  for it in select id, producto_id, insumo_id, costo_unit, (case when tipo = 'consumo' then coalesce(consumido, cantidad) else cantidad end) cantidad from evento_items where evento_id = e.id loop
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

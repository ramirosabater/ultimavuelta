-- =====================================================================
-- Última Vuelta · Pausa sola en la carta cuando se termina una bebida
--   Las bebidas por unidad (latas) ya salían "Agotado" al llegar a 0.
--   Ahora también las que salen de un artículo (el barril de cada cerveza, las botellas): cuando no alcanza
--   para servir una más, el producto sale "Agotado" en la carta y en la comanda, y no se puede pedir.
--   Vuelve solo cuando entra stock (compra, ajuste o inventario).
--   Cada artículo tiene "Si se acaba, pausar en la carta" (Stock → Artículos). Arranca prendido en
--   los barriles de cerveza y las botellas de la barra; los que están en 0 se prenden con la primera carga.
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor (una vez; se puede volver a pegar).
-- =====================================================================

alter table insumos add column if not exists pausa_carta boolean not null default false;
alter table productos add column if not exists sin_insumo boolean not null default false;

-- Si está pendiente, se prende sola con la primera carga de stock (para no pausar lo que todavía no se cargó)
alter table insumos add column if not exists pausa_pendiente boolean not null default false;

-- Los de entrada (una sola vez): barriles de cerveza y botellas de la barra.
--   Con stock cargado: prendido ya. En 0 (todavía no se cargó la compra): se prende solo cuando entra stock.
do $$ begin
  if not exists (select 1 from parametros where clave = 'pausa_carta_inicial') then
    update insumos i set pausa_carta = i.cantidad > 0, pausa_pendiente = i.cantidad <= 0
     where (i.unidad = 'L' and i.nombre ilike 'cerveza %')
        or (coalesce(i.pack_nombre, '') ilike 'botella%'
            and exists (select 1 from receta_items r join productos p on p.id = r.producto_id where r.insumo_id = i.id and p.estacion = 'barra'));
    insert into parametros (clave, valor) values ('pausa_carta_inicial', 'hecho') on conflict (clave) do nothing;
  end if;
end $$;

create or replace function tg_insumo_pausa_pendiente() returns trigger
language plpgsql as $$
begin
  if new.pausa_carta is distinct from old.pausa_carta then new.pausa_pendiente := false;   -- lo eligieron a mano
  elsif new.pausa_pendiente and new.cantidad > 0 then new.pausa_carta := true; new.pausa_pendiente := false;
  end if;
  return new;
end $$;
drop trigger if exists insumos_pausa_pendiente on insumos;
create trigger insumos_pausa_pendiente before update on insumos for each row execute function tg_insumo_pausa_pendiente();

-- ¿Alcanza para servir uno más?
create or replace function recalcular_sin_insumo(p_producto bigint) returns void
language plpgsql security definer set search_path = public as $$
declare v_falta boolean; v_antes text := current_setting('uv.sin_registro', true);
begin
  select exists (select 1 from receta_items r join insumos i on i.id = r.insumo_id
                 where r.producto_id = p_producto and i.pausa_carta and i.activo
                   and i.cantidad < crudo(r.cantidad, r.cocido, i.merma_pct, i.rinde_coccion) - 0.0005) into v_falta;
  if exists (select 1 from productos where id = p_producto and sin_insumo is distinct from v_falta) then
    perform set_config('uv.sin_registro', 'on', true);   -- es automático: no va al registro de cambios
    update productos set sin_insumo = v_falta where id = p_producto;
    perform set_config('uv.sin_registro', coalesce(v_antes, ''), true);
  end if;
end $$;

create or replace function tg_insumo_sin_stock() returns trigger
language plpgsql security definer set search_path = public as $$
declare r record;
begin
  for r in select distinct producto_id from receta_items where insumo_id = new.id loop
    perform recalcular_sin_insumo(r.producto_id);
  end loop;
  return null;
end $$;
drop trigger if exists insumos_sin_stock on insumos;
create trigger insumos_sin_stock after update of cantidad, pausa_carta, merma_pct, rinde_coccion, activo on insumos
  for each row execute function tg_insumo_sin_stock();

create or replace function tg_receta_sin_stock() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op <> 'INSERT' then perform recalcular_sin_insumo(old.producto_id); end if;
  if tg_op <> 'DELETE' then perform recalcular_sin_insumo(new.producto_id); end if;
  return null;
end $$;
drop trigger if exists receta_sin_stock on receta_items;
create trigger receta_sin_stock after insert or update or delete on receta_items
  for each row execute function tg_receta_sin_stock();

-- Calcularlo ahora para todos
do $$ declare r record; begin
  for r in select id from productos loop perform recalcular_sin_insumo(r.id); end loop;
end $$;

-- No se puede pedir lo que no alcanza
create or replace function items_validos(p_items jsonb)
returns table (producto_id bigint, nombre text, cantidad int, precio numeric, estacion estacion, nota text)
language plpgsql stable security definer set search_path = public as $$
declare x jsonb; p productos; n int := 0;
begin
  perform exigir(jsonb_typeof(p_items) = 'array' and jsonb_array_length(p_items) between 1 and 40, 'El pedido está vacío o es demasiado largo.');
  for x in select * from jsonb_array_elements(p_items) loop
    select * into p from productos where id = (x->>'producto_id')::bigint;
    perform exigir(found and p.activo, 'Uno de los productos ya no está en la carta. Actualizá la página.');
    perform exigir(not p.controla_stock or p.stock > 0, format('%s está agotado.', p.nombre));
    perform exigir(not p.sin_insumo, format('%s está agotado (se terminó lo que lleva).', p.nombre));
    perform exigir((x->>'cantidad')::int between 1 and 30, 'Cantidad no válida.');
    n := n + (x->>'cantidad')::int;
    producto_id := p.id; nombre := p.nombre; cantidad := (x->>'cantidad')::int; precio := p.precio; estacion := p.estacion;
    nota := nullif(left(trim(coalesce(x->>'nota', '')), 140), '');
    return next;
  end loop;
  perform exigir(n <= 60, 'El pedido tiene demasiadas unidades.');
end $$;

-- La carta lo muestra "Agotado"
create or replace function carta_publica(p_token text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare m mesas; v_cats jsonb;
begin
  v_cats := (select coalesce(jsonb_agg(jsonb_build_object('nombre', c.nombre, 'estacion', c.estacion, 'productos', ps) order by c.orden, c.nombre), '[]') from categorias c,
       lateral (select jsonb_agg(jsonb_build_object('id', p.id, 'nombre', p.nombre, 'descripcion', p.descripcion, 'precio', p.precio,
                  'agotado', (p.controla_stock and p.stock <= 0) or p.sin_insumo, 'foto', p.foto, 'graduacion', p.graduacion, 'ibu', p.ibu) order by p.orden, p.nombre) ps
                from productos p where p.categoria_id = c.id and p.activo) z
       where c.activa and ps is not null);
  -- La carta sola, para mirar (QR general)
  if p_token = 'ver' then
    return jsonb_build_object('local', param('nombre_local', ''), 'bajada', param('bajada_local', ''), 'mesa', null, 'solo_ver', true, 'pedidos_qr', qr_pedidos_activos(),
      'categorias', v_cats, 'pedidos', '[]'::jsonb, 'llamado', false, 'cuenta', false);
  end if;
  select * into m from mesas where token = p_token and activa;
  if not found then return null; end if;
  return jsonb_build_object(
    'local', param('nombre_local', ''), 'bajada', param('bajada_local', ''), 'mesa', m.numero,
    'nombre_cuenta', case when m.temporal then m.nombre end,
    'pedidos_qr', qr_pedidos_activos(),
    'categorias', v_cats,
    'pedidos', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'hora', p.creado, 'confirmado', p.confirmado,
                  'estado', case when not p.confirmado then 'esperando'
                                 when coalesce(p.est_cocina, 'entregado') = 'entregado' and coalesce(p.est_barra, 'entregado') = 'entregado' then 'entregado'
                                 when coalesce(p.est_cocina, 'listo') in ('listo', 'entregado') and coalesce(p.est_barra, 'listo') in ('listo', 'entregado') then 'listo'
                                 when 'preparando' in (p.est_cocina, p.est_barra) then 'preparando' else 'recibido' end,
                  'items', (select jsonb_agg(jsonb_build_object('nombre', i.nombre, 'cantidad', i.cantidad)) from pedido_items i where i.pedido_id = p.id))
                  order by p.creado), '[]')
                from pedidos p where p.mesa_id = m.id and p.ticket_id is null and p.creado > now() - interval '8 hours'),
    'llamado', exists (select 1 from llamados where mesa_id = coalesce(m.junta_con, m.id)),
    'cuenta', exists (select 1 from llamados where mesa_id = coalesce(m.junta_con, m.id) and motivo = 'cuenta'));
end $$;

grant execute on function carta_publica(text) to anon, authenticated;

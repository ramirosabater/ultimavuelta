-- =====================================================================
-- Última Vuelta · Pausar los pedidos por QR
--   Con el local lleno: el QR sigue mostrando la carta y los precios, y se puede llamar a la moza
--   y pedir la cuenta, pero no se puede mandar pedidos (los toma la moza en la mesa).
--   Se prende y apaga desde Mesas (botón "Pedidos por QR"), cualquier usuario del salón.
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor (una vez; se puede volver a pegar).
-- =====================================================================

insert into parametros (clave, valor) values ('qr_pedidos', 'si') on conflict (clave) do nothing;

create or replace function qr_pedidos_activos() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce(param('qr_pedidos', 'si'), 'si') <> 'no'
$$;
grant execute on function qr_pedidos_activos() to anon, authenticated;

create or replace function qr_pausa_msj() returns text language sql immutable as $$
  select 'Ahora los pedidos se toman en la mesa: llamá a la moza y te atiende enseguida.'::text
$$;

create or replace function cambiar_qr_pedidos(p_activo boolean) returns boolean
language plpgsql security definer set search_path = public as $$
begin
  perform exigir(es_salon(), 'Tu usuario no puede cambiar esto.');
  insert into parametros (clave, valor) values ('qr_pedidos', case when p_activo then 'si' else 'no' end)
  on conflict (clave) do update set valor = excluded.valor;
  perform anotar('Salón', 'evento', 'parametros', 'qr_pedidos',
    case when p_activo then 'Volvió a habilitar los pedidos por QR' else 'Pausó los pedidos por QR (se toman en la mesa)' end);
  return p_activo;
end $$;
revoke execute on function cambiar_qr_pedidos(boolean) from public, anon;
grant execute on function cambiar_qr_pedidos(boolean) to authenticated;

-- Pedir desde el QR de la mesa: frena si están pausados
create or replace function pedir_desde_mesa(p_token text, p_items jsonb) returns bigint
language plpgsql security definer set search_path = public as $$
declare m mesas;
begin
  select * into m from mesas where token = p_token and activa;
  perform exigir(found, 'Este QR ya no es válido. Pedile al mozo.');
  perform exigir(qr_pedidos_activos(), qr_pausa_msj());
  select * into m from mesas where id = coalesce(m.junta_con, m.id) for update;
  perform exigir((select count(*) from pedidos where mesa_id = m.id and ticket_id is null and not confirmado) < 3,
                 'Ya hay pedidos esperando que el mozo los confirme. En un momento te atienden.');
  return crear_pedido(m.id, p_items, 'qr', false);
end $$;
grant execute on function pedir_desde_mesa(text, jsonb) to anon, authenticated;

-- Pedir desde la carta general: igual
create or replace function pedir_desde_carta(p_mesa int, p_nombre text, p_items jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare m mesas; v_id bigint; v_num int;
begin
  perform exigir(qr_pedidos_activos(), qr_pausa_msj());
  -- Freno contra abusos: no más de 30 pedidos sin confirmar por QR en 10 minutos en todo el local
  perform exigir((select count(*) from pedidos where origen = 'qr' and not confirmado and creado > now() - interval '10 minutes') < 30,
                 'Hay muchos pedidos esperando. Llamá al mozo, por favor.');
  if p_mesa is not null then
    select * into m from mesas where numero = p_mesa and activa and not temporal;
    perform exigir(found, 'Esa mesa no está habilitada ahora. Revisá el número o llamá al mozo.');
    select * into m from mesas where id = coalesce(m.junta_con, m.id) for update;
  else
    -- En la barra: una cuenta nueva con su nombre
    perform exigir(length(trim(coalesce(p_nombre, ''))) between 2 and 40, 'Poné tu nombre para que te encuentren en la barra.');
    perform pg_advisory_xact_lock(hashtext('abrir_cuenta'));
    select greatest(1000, coalesce(max(numero), 0) + 1) into v_num from mesas;
    insert into mesas (numero, zona, tipo, nombre, temporal, activa, estado, abierta)
    values (v_num, null, 'barra', trim(p_nombre), true, true, 'ocupada', now()) returning id into v_id;
    select * into m from mesas where id = v_id;
  end if;
  perform exigir((select count(*) from pedidos where mesa_id = m.id and ticket_id is null and not confirmado) < 3,
                 'Ya hay pedidos esperando que el mozo los confirme. En un momento te atienden.');
  perform crear_pedido(m.id, p_items, 'qr', false);
  return jsonb_build_object('token', m.token, 'mesa', m.numero, 'barra', p_mesa is null);
end $$;
grant execute on function pedir_desde_carta(int, text, jsonb) to anon, authenticated;

-- La carta avisa si se puede pedir
create or replace function carta_publica(p_token text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare m mesas; v_cats jsonb;
begin
  v_cats := (select coalesce(jsonb_agg(jsonb_build_object('nombre', c.nombre, 'estacion', c.estacion, 'productos', ps) order by c.orden, c.nombre), '[]') from categorias c,
       lateral (select jsonb_agg(jsonb_build_object('id', p.id, 'nombre', p.nombre, 'descripcion', p.descripcion, 'precio', p.precio,
                  'agotado', p.controla_stock and p.stock <= 0, 'foto', p.foto, 'graduacion', p.graduacion, 'ibu', p.ibu) order by p.orden, p.nombre) ps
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

-- =====================================================================
-- Última Vuelta · 2x1 / 3x2: la de regalo se puede pedir después
--   Los 2x1 se cuentan por mesa, no por pedido: si piden 1 Honey y más tarde otra, la segunda sale $0.
--   En el QR de la mesa se ve «Te queda 1 de regalo» y el cliente la pide cuando termina la primera.
--   (Vale mientras dure la promo.)
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor (una vez; se puede volver a pegar).
-- =====================================================================

-- Las unidades de una promo NxM en lo que la mesa tiene sin cobrar (de las últimas 8 horas)
create or replace function nxm_mesa(p_mesa bigint, p_promo bigint, out total int, out libres int)
language sql stable security definer set search_path = public as $$
  select coalesce(sum(i.cantidad), 0)::int, coalesce(sum(i.cantidad) filter (where i.precio = 0), 0)::int
  from pedido_items i join pedidos pe on pe.id = i.pedido_id
  join promos pr on pr.id = p_promo
  where pe.mesa_id in (select id from mesas where id = mesa_principal(p_mesa) or junta_con = mesa_principal(p_mesa))
    and pe.ticket_id is null and pe.creado > now() - interval '8 hours' and not i.cortesia
    and ((i.precio > 0 and i.promo is null) or (i.precio = 0 and i.promo = pr.nombre))
    and (promo_nxm(i.producto_id, pe.creado)).id = p_promo
$$;
revoke execute on function nxm_mesa(bigint, bigint) from public, anon;

-- Después de cargar un pedido: si con lo que ya pidió la mesa completan un 2x1, los que faltan de regalo salen de este pedido
create or replace function aplicar_nxm_mesa(p_pedido bigint) returns void
language plpgsql security definer set search_path = public as $$
declare pe pedidos; nx promos; t record; v_falta int; i record; v_q int;
begin
  select * into pe from pedidos where id = p_pedido;
  for nx in select distinct on (pr.id) pr.* from pedido_items it cross join lateral promo_nxm(it.producto_id) pr
            where it.pedido_id = p_pedido and pr.id is not null and it.precio > 0 and it.promo is null and not it.cortesia loop
    t := nxm_mesa(pe.mesa_id, nx.id);
    v_falta := (t.total / nx.n) * (nx.n - nx.m) - t.libres;
    for i in select it.* from pedido_items it where it.pedido_id = p_pedido and it.precio > 0 and it.promo is null and not it.cortesia
             and (promo_nxm(it.producto_id)).id = nx.id order by it.precio, it.id loop
      exit when v_falta <= 0;
      v_q := least(v_falta, i.cantidad);
      if v_q = i.cantidad then
        update pedido_items set precio = 0, promo = nx.nombre, precio_lista = i.precio where id = i.id;
      else
        update pedido_items set cantidad = cantidad - v_q where id = i.id;
        insert into pedido_items (pedido_id, producto_id, nombre, cantidad, precio, estacion, nota, promo, precio_lista)
        values (p_pedido, i.producto_id, i.nombre, v_q, 0, i.estacion, i.nota, nx.nombre, i.precio);
      end if;
      v_falta := v_falta - v_q;
    end loop;
  end loop;
end $$;
revoke execute on function aplicar_nxm_mesa(bigint) from public, anon, authenticated;

-- Los 2x1 a medias de una mesa: [{id, promo, n, m, llevan, quedan, productos: [ids]}]
--   llevan = unidades del grupo incompleto; si llevan >= m, las próximas «quedan» salen de regalo
create or replace function regalos_mesa(p_mesa bigint) returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', pr.id, 'promo', pr.nombre, 'n', pr.n, 'm', pr.m, 'llevan', t.total % pr.n, 'quedan', pr.n - t.total % pr.n,
           'productos', (select jsonb_agg(p.id) from productos p where p.activo and (promo_nxm(p.id)).id = pr.id))), '[]')
  from promos pr cross join lateral nxm_mesa(p_mesa, pr.id) t
  where pr.tipo = 'nxm' and promo_vigente(pr) and t.total % pr.n > 0
$$;
revoke execute on function regalos_mesa(bigint) from public, anon;

create or replace function crear_pedido(p_mesa bigint, p_items jsonb, p_origen text, p_confirmado boolean) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_id bigint;
begin
  insert into pedidos (mesa_id, origen, confirmado, confirmado_en, mozo_id)
  values (p_mesa, p_origen, p_confirmado, case when p_confirmado then now() end, case when p_confirmado then auth.uid() end)
  returning id into v_id;
  insert into pedido_items (pedido_id, producto_id, nombre, cantidad, precio, estacion, nota, promo, precio_lista)
  select v_id, v.producto_id, v.nombre, v.cantidad, v.precio, v.estacion, v.nota, v.promo, v.precio_lista from items_validos(p_items) v;
  perform aplicar_nxm_mesa(v_id);
  update pedidos set
    est_cocina = case when exists (select 1 from pedido_items where pedido_id = v_id and estacion = 'cocina') then 'pendiente'::estado_comanda end,
    est_barra  = case when exists (select 1 from pedido_items where pedido_id = v_id and estacion = 'barra')  then 'pendiente'::estado_comanda end
  where id = v_id;
  return v_id;
end $$;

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
                  'items', (select jsonb_agg(jsonb_build_object('nombre', i.nombre, 'cantidad', i.cantidad, 'precio', case when i.cortesia then 0 else i.precio end, 'promo', i.promo)) from pedido_items i where i.pedido_id = p.id))
                  order by p.creado), '[]')
                from pedidos p where p.mesa_id = m.id and p.ticket_id is null and p.creado > now() - interval '8 hours'),
    -- Lo que llevan gastado: lo confirmado y todavía sin cobrar (menos lo que ya pagaron a cuenta)
    'gastado', (select coalesce(sum(i.cantidad * i.precio), 0) from pedido_items i join pedidos p on p.id = i.pedido_id
                where p.mesa_id = coalesce(m.junta_con, m.id) and p.ticket_id is null and p.confirmado),
    'pagado', (select coalesce(pagado, 0) from mesas where id = coalesce(m.junta_con, m.id)),
    -- 2x1 / 3x2 a medias: lo que les queda de regalo para pedir cuando quieran (mientras dure la promo)
    'regalos', regalos_mesa(m.id),
    'llamado', exists (select 1 from llamados where mesa_id = coalesce(m.junta_con, m.id)),
    'cuenta', exists (select 1 from llamados where mesa_id = coalesce(m.junta_con, m.id) and motivo = 'cuenta'));
end $$;
grant execute on function carta_publica(text) to anon, authenticated;

-- =====================================================================
-- Última Vuelta · En el QR de la mesa: lo que llevan pedido y cuánto llevan gastado
--   La carta de la mesa muestra todo lo pedido (con precios) y el total hasta ahora, y se puede seguir pidiendo.
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor (una vez; se puede volver a pegar).
-- =====================================================================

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
    'llamado', exists (select 1 from llamados where mesa_id = coalesce(m.junta_con, m.id)),
    'cuenta', exists (select 1 from llamados where mesa_id = coalesce(m.junta_con, m.id) and motivo = 'cuenta'));
end $$;
grant execute on function carta_publica(text) to anon, authenticated;

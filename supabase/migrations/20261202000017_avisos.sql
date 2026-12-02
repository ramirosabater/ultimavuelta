-- =====================================================================
-- Última Vuelta · Avisos en vivo y "Pedir la cuenta" desde el QR
--   · Desde la carta del QR el cliente puede llamar al mozo o pedir la cuenta.
--   · El llamado guarda el motivo, así la caja y los mozos ven "pide la cuenta".
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor.
--   Se puede pegar más de una vez.
-- =====================================================================

alter table llamados add column if not exists motivo text not null default 'mozo';
do $$ begin
  alter table llamados add constraint llamados_motivo_check check (motivo in ('mozo', 'cuenta'));
exception when duplicate_object then null; end $$;

-- Llamar al mozo o pedir la cuenta. Si ya había un llamado y ahora pide la cuenta, queda "cuenta".
drop function if exists llamar_mozo(text);
create or replace function llamar_mozo(p_token text, p_motivo text default 'mozo') returns void
language plpgsql security definer set search_path = public as $$
declare m mesas;
begin
  select * into m from mesas where token = p_token and activa;
  perform exigir(found, 'Este QR ya no es válido.');
  perform exigir(p_motivo in ('mozo', 'cuenta'), 'Pedido no válido.');
  insert into llamados (mesa_id, motivo) values (coalesce(m.junta_con, m.id), p_motivo)
  on conflict (mesa_id) do update set motivo = 'cuenta', creado = now()
    where excluded.motivo = 'cuenta' and llamados.motivo <> 'cuenta';
end $$;
grant execute on function llamar_mozo(text, text) to anon, authenticated;

-- La carta del QR también dice si la mesa ya pidió la cuenta
create or replace function carta_publica(p_token text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare m mesas;
begin
  select * into m from mesas where token = p_token and activa;
  if not found then return null; end if;
  return jsonb_build_object(
    'local', param('nombre_local', ''), 'bajada', param('bajada_local', ''), 'mesa', m.numero,
    'categorias', (select coalesce(jsonb_agg(jsonb_build_object('nombre', c.nombre, 'estacion', c.estacion, 'productos', ps) order by c.orden, c.nombre), '[]') from categorias c,
       lateral (select jsonb_agg(jsonb_build_object('id', p.id, 'nombre', p.nombre, 'descripcion', p.descripcion, 'precio', p.precio,
                  'agotado', p.controla_stock and p.stock <= 0, 'foto', p.foto, 'graduacion', p.graduacion, 'ibu', p.ibu) order by p.orden, p.nombre) ps
                from productos p where p.categoria_id = c.id and p.activo) z
       where c.activa and ps is not null),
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

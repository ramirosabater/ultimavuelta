-- =====================================================================
-- Última Vuelta · Cuentas corrientes en el tablero y reporte semanal por mail
--   tablero_cc(): quién debe y cuánto (Tableros → Resumen).
--   reporte_semanal(): el resumen de la semana pasada (lunes a domingo) para el mail de los lunes.
--   reporte_config: a quién se manda y si está activo (lo maneja el dueño desde Tableros → Resumen → Reporte por mail).
--   Los lunes a las 9 (hora de Argentina) la base llama sola a la función "reporte" (pg_cron + pg_net).
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor (una vez; se puede volver a pegar).
-- =====================================================================

-- ¿Lo pide un dueño/encargado o la función del reporte (clave de servicio)?
create or replace function puede_reporte() returns boolean
language sql stable security definer set search_path = public as $$
  select es_gestion() or coalesce(current_setting('request.jwt.claims', true)::jsonb->>'role', '') = 'service_role'
$$;

-- ------------------------------------------------ cuentas corrientes
create or replace function tablero_cc() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_j date := jornada_actual();
begin
  perform exigir(puede_reporte(), 'El resumen es para dueños y encargados.');
  return (with s as (
      select c.id, c.nombre, c.limite, c.activo,
             coalesce(sum(m.monto), 0) saldo,
             max(m.jornada) filter (where m.tipo = 'pago') ultimo_pago,
             max(m.jornada) filter (where m.tipo = 'consumo') ultimo_consumo
      from clientes c left join cc_movimientos m on m.cliente_id = c.id group by c.id)
    select jsonb_build_object(
      'deben', coalesce((select sum(saldo) from s where saldo > 0), 0),
      'a_favor', coalesce((select -sum(saldo) from s where saldo < 0), 0),
      'con_deuda', (select count(*) from s where saldo > 0),
      'clientes', (select count(*) from s where activo),
      'excedidos', (select count(*) from s where limite > 0 and saldo > limite),
      'cargado_semana', coalesce((select sum(monto) from cc_movimientos where tipo = 'consumo' and jornada >= v_j - 6), 0),
      'cobrado_semana', coalesce((select -sum(monto) from cc_movimientos where tipo = 'pago' and jornada >= v_j - 6), 0),
      'lista', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'nombre', nombre, 'saldo', saldo, 'limite', limite,
                         'ultimo_pago', ultimo_pago, 'ultimo_consumo', ultimo_consumo,
                         'dias', case when ultimo_pago is null then null else v_j - ultimo_pago end) order by saldo desc)
                         from (select * from s where saldo > 0 order by saldo desc limit 10) z), '[]')));
end $$;
revoke execute on function tablero_cc() from public, anon;
grant execute on function tablero_cc() to authenticated, service_role;

-- ------------------------------------------------ el resumen de la semana (para el mail)
create or replace function reporte_semanal(p_hasta date default null) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  -- La semana pasada completa: de lunes a domingo
  v_hasta date := coalesce(p_hasta, (date_trunc('week', hoy_local())::date - 1));
  v_desde date := v_hasta - 6;
begin
  perform exigir(puede_reporte(), 'El reporte es para dueños y encargados.');
  return (with t as (select * from tickets where jornada between v_desde and v_hasta),
               ant as (select * from tickets where jornada between v_desde - 7 and v_hasta - 7)
    select jsonb_build_object(
      'local', param('nombre_local', 'Última Vuelta'),
      'desde', v_desde, 'hasta', v_hasta,
      'ventas', (select coalesce(sum(total), 0) from t), 'ventas_ant', (select coalesce(sum(total), 0) from ant),
      'tickets', (select count(*) from t), 'cubiertos', (select coalesce(sum(comensales), 0) from t),
      'ticket_prom', (select round(avg(total)) from t),
      'con_factura', (select coalesce(sum(total), 0) from t where ticket_facturado(id)),
      'dias', (select jsonb_agg(jsonb_build_object('fecha', g::date, 'v', coalesce(v, 0)) order by g)
               from generate_series(v_desde, v_hasta, interval '1 day') g
               left join (select jornada, sum(total) v from t group by 1) z on z.jornada = g::date),
      'medios', (select coalesce(jsonb_agg(jsonb_build_object('medio', medio, 'v', v) order by v desc), '[]')
                 from (select pt.medio, sum(pt.monto) v from pagos_ticket pt join t on t.id = pt.ticket_id group by 1) z),
      'top', (select coalesce(jsonb_agg(jsonb_build_object('nombre', nombre, 'cant', cant, 'v', v) order by v desc), '[]')
              from (select i.nombre, sum(i.cantidad) cant, sum(i.cantidad * i.precio) v from ticket_items i join t on t.id = i.ticket_id
                    group by 1 order by 3 desc limit 6) z),
      'gastos', (select coalesce(sum(monto), 0) from gastos where fecha between v_desde and v_hasta),
      'costo', (select coalesce(sum(costo), 0) from t),
      'cuentas', (select coalesce(jsonb_agg(jsonb_build_object('nombre', nombre, 'saldo', saldo_cuenta(id)) order by orden, nombre), '[]') from cuentas where activa),
      'a_pagar', (select coalesce(sum(monto), 0) from gastos where estado = 'pendiente'),
      'vencido', (select coalesce(sum(monto), 0) from gastos where estado = 'pendiente' and vence < hoy_local()),
      'cc', tablero_cc()));
end $$;
revoke execute on function reporte_semanal(date) from public, anon;
grant execute on function reporte_semanal(date) to authenticated, service_role;

-- ------------------------------------------------ a quién se manda
create table if not exists reporte_config (
  id int primary key default 1 check (id = 1),
  destinatarios text[] not null default '{}',
  activo boolean not null default false,
  url text,                       -- dirección del proyecto de Supabase (la guarda la app)
  ultimo_envio timestamptz,
  ultimo_error text
);
insert into reporte_config (id) values (1) on conflict do nothing;
alter table reporte_config enable row level security;
drop policy if exists reporte_config_admin on reporte_config;
create policy reporte_config_admin on reporte_config for all to authenticated using (es_admin()) with check (es_admin());
grant select, update on reporte_config to authenticated;

-- La clave con la que la base se presenta ante la función (nadie la ve desde la app)
create table if not exists reporte_token (id int primary key default 1 check (id = 1), token text not null default replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', ''));
insert into reporte_token (id) values (1) on conflict do nothing;
alter table reporte_token enable row level security;
revoke all on reporte_token from anon, authenticated;

-- Los destinatarios de entrada
update reporte_config set destinatarios = array['sebastianfernandez@anafer.com.ar', 'sacosta@quimiguay.com.ar', 'Rss29@hotmail.com'], activo = true
 where id = 1 and destinatarios = '{}';

-- La dirección del proyecto (para que la base llame a la función los lunes)
update reporte_config set url = 'https://nltkkhofirgagdqofydr.supabase.co' where id = 1 and url is null;

-- Para la imagen del reporte (se ve en el mail)
do $$ begin
  insert into storage.buckets (id, name, public) values ('reportes', 'reportes', true) on conflict (id) do nothing;
exception when others then raise notice 'Sin storage (base de prueba): %', sqlerrm; end $$;

-- ------------------------------------------------ los lunes a las 9 (12:00 UTC = 9:00 en Argentina)
do $$ begin
  create extension if not exists pg_cron;
  create extension if not exists pg_net with schema extensions;
  perform cron.unschedule(jobid) from cron.job where jobname = 'uv-reporte-semanal';
  perform cron.schedule('uv-reporte-semanal', '0 12 * * 1', $job$
    select net.http_post(
      url := (select url from public.reporte_config where id = 1) || '/functions/v1/reporte',
      headers := jsonb_build_object('Content-Type', 'application/json', 'x-reporte', (select token from public.reporte_token where id = 1)),
      body := '{"tipo":"semanal"}'::jsonb, timeout_milliseconds := 60000)
    where (select activo and url is not null from public.reporte_config where id = 1)
  $job$);
exception when others then raise notice 'No se pudo programar el envío (¿base de prueba sin pg_cron?): %', sqlerrm; end $$;

-- =====================================================================
-- Última Vuelta · Borrar gastos
--   borrar_gasto(): borra un gasto y avisa claro si no se puede (antes, si el usuario no tenía permiso, no pasaba nada y no decía por qué).
--   Los gastos fijos del mes que se borran no vuelven a aparecer solos (antes se volvían a generar al entrar a Gastos).
--   Los gastos de caja se pueden borrar desde Caja mientras la caja de ese día está abierta.
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor (una vez; se puede volver a pegar).
-- =====================================================================

-- Meses de un gasto fijo que se borraron a propósito: no se vuelven a generar
create table if not exists gastos_fijos_salteados (
  fijo_id bigint not null references gastos_fijos(id) on delete cascade,
  periodo date not null,
  primary key (fijo_id, periodo)
);
alter table gastos_fijos_salteados enable row level security;
drop policy if exists gastos_fijos_salteados_gestion on gastos_fijos_salteados;
create policy gastos_fijos_salteados_gestion on gastos_fijos_salteados for all to authenticated using ((select es_gestion())) with check ((select es_gestion()));
grant select, insert, delete on gastos_fijos_salteados to authenticated;

-- Al borrar un gasto fijo del mes (por donde sea), queda anotado para no regenerarlo
create or replace function anotar_fijo_salteado() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if old.fijo_id is not null and old.periodo is not null then
    insert into gastos_fijos_salteados (fijo_id, periodo) values (old.fijo_id, old.periodo) on conflict do nothing;
  end if;
  return old;
end $$;
drop trigger if exists gastos_fijo_salteado on gastos;
create trigger gastos_fijo_salteado after delete on gastos for each row execute function anotar_fijo_salteado();

create or replace function generar_gastos_fijos() returns int
language plpgsql security definer set search_path = public as $$
declare v_mes date := date_trunc('month', hoy_local())::date; n int;
begin
  if not es_gestion() then return 0; end if;
  insert into gastos (fecha, concepto, categoria, monto, proveedor_id, estado, vence, origen, fijo_id, periodo, usuario_id)
  select v_mes + (f.dia - 1), f.concepto || ' · ' || to_char(v_mes, 'MM/YYYY'), f.categoria, coalesce(f.monto, 0), f.proveedor_id,
         'pendiente', v_mes + (f.dia - 1), 'manual', f.id, v_mes, auth.uid()
  from gastos_fijos f
  where f.activo and f.desde <= v_mes
    and not exists (select 1 from gastos g where g.fijo_id = f.id and g.periodo = v_mes)
    and not exists (select 1 from gastos_fijos_salteados s where s.fijo_id = f.id and s.periodo = v_mes)
  on conflict do nothing;
  get diagnostics n = row_count;
  return n;
end $$;

-- Borrar un gasto, con mensajes claros
create or replace function borrar_gasto(p_gasto bigint) returns jsonb
language plpgsql security definer set search_path = public as $$
declare g gastos; v_cerrada boolean;
begin
  select * into g from gastos where id = p_gasto for update;
  perform exigir(found, 'Ese gasto ya no existe (quizás ya lo borraron).');
  if g.origen = 'caja' then
    -- Los de caja: la caja de ese día tiene que seguir abierta (si no, se descuadra un cierre ya hecho)
    select cerrada_en is not null into v_cerrada from jornadas where fecha = g.jornada;
    perform exigir(es_gestion(), 'Solo dueños y encargados pueden borrar gastos de caja.');
    perform exigir(es_admin() or not coalesce(v_cerrada, false),
      'La caja de ese día ya está cerrada: solo el dueño puede borrar ese gasto (y cambia lo que debía haber en el cierre).');
  else
    perform exigir(es_gestion(), 'Solo dueños y encargados pueden borrar gastos.');
  end if;
  perform exigir(g.origen <> 'compra' or g.compra_id is null or not exists (select 1 from compras where id = g.compra_id),
    'Este gasto es de una compra: para sacarlo anulá la compra en Stock → Compras (así también se descuenta el stock que entró).');
  delete from gastos where id = p_gasto;
  perform anotar('Gastos', 'evento', 'gastos', p_gasto::text, format('Borró el gasto «%s» de %s', g.concepto, plata_txt(g.monto)));
  return jsonb_build_object('id', p_gasto, 'concepto', g.concepto, 'fijo', g.fijo_id is not null);
end $$;
revoke execute on function borrar_gasto(bigint) from public, anon;
grant execute on function borrar_gasto(bigint) to authenticated;

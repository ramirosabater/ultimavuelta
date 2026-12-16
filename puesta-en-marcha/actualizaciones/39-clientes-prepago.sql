-- =====================================================================
-- Última Vuelta · Clientes con saldo a favor (prepago)
--   Algunos clientes de cuenta corriente dejan plata por adelantado y van consumiendo de ahí.
--   Con "Paga por adelantado": no pueden quedar debiendo (si no alcanza, se cobra la diferencia con otro medio),
--   y la app avisa cuando les queda menos del monto elegido y cuando se quedan sin saldo.
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor (una vez; se puede volver a pegar).
-- =====================================================================

alter table clientes add column if not exists prepago boolean not null default false;
alter table clientes add column if not exists aviso numeric(14,2) check (aviso is null or aviso >= 0);   -- avisar cuando le quede menos de esto

-- La vista con el saldo (se rehace para que traiga las columnas nuevas)
drop view if exists clientes_saldo;
create view clientes_saldo with (security_invoker = true) as
select c.*, coalesce(s.saldo, 0) saldo, s.ultimo
from clientes c left join (select cliente_id, sum(monto) saldo, max(fecha) ultimo from cc_movimientos group by 1) s on s.cliente_id = c.id;
revoke all on clientes_saldo from anon;
grant select on clientes_saldo to authenticated;

drop function if exists clientes_cc();
create function clientes_cc() returns table (id bigint, nombre text, telefono text, saldo numeric, limite numeric, prepago boolean, aviso numeric)
language sql stable security definer set search_path = public as $$
  select c.id, c.nombre, c.telefono, coalesce((select sum(monto) from cc_movimientos m where m.cliente_id = c.id), 0), c.limite, c.prepago, c.aviso
  from clientes c where c.activo and es_salon() order by lower(c.nombre)
$$;
revoke execute on function clientes_cc() from public, anon;
grant execute on function clientes_cc() to authenticated;

-- Los de prepago que se están quedando sin saldo (para el aviso de la app)
create or replace function clientes_poco_saldo() returns table (id bigint, nombre text, a_favor numeric, aviso numeric)
language sql stable security definer set search_path = public as $$
  select c.id, c.nombre, -coalesce(s.v, 0), c.aviso
  from clientes c left join (select cliente_id, sum(monto) v from cc_movimientos group by 1) s on s.cliente_id = c.id
  where c.activo and c.prepago and (es_salon() or es_gestion()) and -coalesce(s.v, 0) <= coalesce(c.aviso, 0)
  order by -coalesce(s.v, 0)
$$;
revoke execute on function clientes_poco_saldo() from public, anon;
grant execute on function clientes_poco_saldo() to authenticated;

-- Cobrar a cuenta: a los de prepago no los deja quedar debiendo
create or replace function cobrar_a_cuenta(p_mesa bigint, p_cliente bigint, p_descuento numeric default 0, p_pagos jsonb default null, p_propina numeric default 0)
returns jsonb language plpgsql security definer set search_path = public as $$
declare c clientes; r jsonb; v_cc numeric; v_saldo numeric;
begin
  perform exigir(es_salon(), 'Tu usuario no puede cobrar.');
  select * into c from clientes where id = p_cliente;
  perform exigir(found and c.activo, 'Elegí un cliente de la lista.');
  perform set_config('uv.cc_cliente', p_cliente::text, true);
  r := cobrar_mesa(p_mesa, 'Cuenta corriente', p_descuento, p_pagos, p_propina);
  perform set_config('uv.cc_cliente', '', true);
  select coalesce(sum(monto), 0) into v_cc from ticket_pagos where ticket_id = (r->>'id')::bigint and medio = 'Cuenta corriente';
  perform exigir(v_cc > 0, 'Ningún pago es con Cuenta corriente.');
  select coalesce(sum(monto), 0) into v_saldo from cc_movimientos where cliente_id = c.id;
  -- Prepago: consume de la plata que dejó; no puede quedar debiendo
  perform exigir(not c.prepago or v_saldo + v_cc <= 0.5,
    format('A %s no le alcanza: tiene %s a favor y se le cargarían %s (faltan %s). Cobrá la diferencia con otro medio («Paga con más de un medio») o anotale un pago antes.',
           c.nombre, plata_txt(greatest(0, -v_saldo)), plata_txt(v_cc), plata_txt(v_saldo + v_cc)));
  perform exigir(c.prepago or c.limite is null or v_saldo + v_cc <= c.limite + 0.5,
    format('%s pasaría su límite: debe %s, se le cargarían %s y el límite es %s.', c.nombre, plata_txt(v_saldo), plata_txt(v_cc), plata_txt(c.limite)));
  insert into cc_movimientos (cliente_id, tipo, monto, ticket_id, jornada, usuario_id)
  values (c.id, 'consumo', v_cc, (r->>'id')::bigint, jornada_caja(), auth.uid());
  update tickets set cliente_id = c.id where id = (r->>'id')::bigint;
  perform anotar('Caja', 'evento', 'cc_movimientos', c.id::text, format('Cargó %s a la cuenta corriente de %s (%s)', plata_txt(v_cc), c.nombre, r->>'mesa'));
  return r || jsonb_build_object('cliente', c.nombre, 'a_cuenta', v_cc, 'saldo', v_saldo + v_cc, 'prepago', c.prepago, 'aviso', c.aviso);
end $$;

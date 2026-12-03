-- =====================================================================
-- Última Vuelta · Clientes con cuenta corriente
--   · Clientes (nombre, teléfono, DNI/CUIT, notas y un límite opcional) con su saldo.
--   · Al cobrar se puede elegir el medio "Cuenta corriente": queda anotado a cuenta del cliente.
--     Si tiene límite y lo pasaría, no deja.
--   · Cuando el cliente paga, se anota el pago con su medio: la plata entra en la cuenta de ese
--     medio (el efectivo, en la caja del día).
--   · Los dueños y el encargado pueden hacer ajustes (con motivo).
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor.
--   Se puede pegar más de una vez.
-- =====================================================================

create table if not exists clientes (
  id         bigint generated always as identity primary key,
  nombre     text not null check (length(trim(nombre)) between 2 and 80),
  telefono   text check (length(telefono) <= 30),
  documento  text check (length(documento) <= 20),        -- DNI o CUIT
  notas      text check (length(notas) <= 300),
  limite     numeric(14,2) check (limite is null or limite >= 0),   -- lo máximo que puede deber (vacío: sin límite)
  activo     boolean not null default true,
  creado     timestamptz not null default now()
);
create unique index if not exists clientes_nombre_ci on clientes (lower(trim(nombre)));

create table if not exists cc_movimientos (
  id         bigint generated always as identity primary key,
  cliente_id bigint not null references clientes(id) on delete restrict,
  tipo       text not null check (tipo in ('consumo', 'pago', 'ajuste')),
  monto      numeric(14,2) not null check (monto <> 0),   -- lo que debe: consumo suma (+), pago resta (−), ajuste con signo
  ticket_id  bigint references tickets(id) on delete set null,
  medio      text references medios_pago(nombre) on update cascade,   -- con qué pagó
  jornada    date not null,
  fecha      timestamptz not null default now(),
  nota       text check (length(nota) <= 200),
  usuario_id uuid references perfiles(id) on delete set null,
  check ((tipo = 'consumo' and monto > 0 and ticket_id is not null) or (tipo = 'pago' and monto < 0 and medio is not null) or tipo = 'ajuste')
);
create index if not exists cc_mov_cliente_idx on cc_movimientos (cliente_id, fecha desc);
create index if not exists cc_mov_jornada_idx on cc_movimientos (jornada) where tipo = 'pago';

alter table tickets add column if not exists cliente_id bigint references clientes(id) on delete set null;

-- Quién ve qué: el salón ve los clientes (para elegirlos al cobrar); los movimientos, gestión.
-- Todo lo que mueve plata se hace con las funciones de abajo.
alter table clientes enable row level security;
alter table cc_movimientos enable row level security;
drop policy if exists clientes_leer on clientes;
drop policy if exists clientes_gestion on clientes;
drop policy if exists cc_mov_leer on cc_movimientos;
create policy clientes_leer on clientes for select using ((select es_salon()));
create policy clientes_gestion on clientes for all using ((select es_gestion())) with check ((select es_gestion()));
create policy cc_mov_leer on cc_movimientos for select using ((select es_gestion()));
revoke all on clientes, cc_movimientos from anon;
grant select, insert, update on clientes to authenticated;
grant select on cc_movimientos to authenticated;

-- El saldo de cada cliente
create or replace view clientes_saldo with (security_invoker = true) as
select c.*, coalesce(s.saldo, 0) saldo, s.ultimo
from clientes c left join (select cliente_id, sum(monto) saldo, max(fecha) ultimo from cc_movimientos group by 1) s on s.cliente_id = c.id;
revoke all on clientes_saldo from anon;
grant select on clientes_saldo to authenticated;

-- Para elegir al cliente al cobrar (también los mozos): nombre, saldo y límite
create or replace function clientes_cc() returns table (id bigint, nombre text, telefono text, saldo numeric, limite numeric)
language sql stable security definer set search_path = public as $$
  select c.id, c.nombre, c.telefono, coalesce((select sum(monto) from cc_movimientos m where m.cliente_id = c.id), 0), c.limite
  from clientes c where c.activo and es_salon() order by lower(c.nombre)
$$;
grant execute on function clientes_cc() to authenticated;

-- El medio de pago (no entra plata en ninguna cuenta: queda como deuda del cliente)
insert into medios_pago (nombre, cuenta_id, orden) values ('Cuenta corriente', null, 90) on conflict (nombre) do nothing;

-- Un pago con "Cuenta corriente" solo se puede hacer eligiendo al cliente (con cobrar_a_cuenta)
create or replace function cc_exigir_cliente() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.medio = 'Cuenta corriente' and coalesce(current_setting('uv.cc_cliente', true), '') = '' then
    raise exception 'Para cobrar a cuenta corriente hay que elegir el cliente.' using errcode = 'P0001';
  end if;
  return new;
end $$;
drop trigger if exists ticket_pagos_cc on ticket_pagos;
create trigger ticket_pagos_cc before insert on ticket_pagos for each row execute function cc_exigir_cliente();

-- Cobrar una mesa con todo o una parte a cuenta corriente de un cliente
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
  perform exigir(c.limite is null or v_saldo + v_cc <= c.limite + 0.5,
    format('%s pasaría su límite: debe %s, se le cargarían %s y el límite es %s.', c.nombre, plata_txt(v_saldo), plata_txt(v_cc), plata_txt(c.limite)));
  insert into cc_movimientos (cliente_id, tipo, monto, ticket_id, jornada, usuario_id)
  values (c.id, 'consumo', v_cc, (r->>'id')::bigint, jornada_caja(), auth.uid());
  update tickets set cliente_id = c.id where id = (r->>'id')::bigint;
  perform anotar('Caja', 'evento', 'cc_movimientos', c.id::text, format('Cargó %s a la cuenta corriente de %s (%s)', plata_txt(v_cc), c.nombre, r->>'mesa'));
  return r || jsonb_build_object('cliente', c.nombre, 'a_cuenta', v_cc, 'saldo', v_saldo + v_cc);
end $$;
grant execute on function cobrar_a_cuenta(bigint, bigint, numeric, jsonb, numeric) to authenticated;

-- El cliente paga (todo o una parte) con un medio: la plata entra en la cuenta de ese medio
create or replace function cc_pago(p_cliente bigint, p_monto numeric, p_medio text, p_nota text default null) returns numeric
language plpgsql security definer set search_path = public as $$
declare c clientes; v_saldo numeric;
begin
  perform exigir(es_gestion(), 'Solo los dueños y el encargado anotan pagos de cuenta corriente.');
  select * into c from clientes where id = p_cliente;
  perform exigir(found, 'El cliente no existe.');
  perform exigir(coalesce(p_monto, 0) > 0, 'Poné cuánto pagó.');
  perform exigir(p_medio <> 'Cuenta corriente' and exists (select 1 from medios_pago where nombre = p_medio and activo), 'Elegí con qué pagó.');
  insert into cc_movimientos (cliente_id, tipo, monto, medio, jornada, nota, usuario_id)
  values (c.id, 'pago', -round(p_monto, 2), p_medio, jornada_caja(), nullif(trim(p_nota), ''), auth.uid());
  select sum(monto) into v_saldo from cc_movimientos where cliente_id = c.id;
  perform anotar('Caja', 'evento', 'cc_movimientos', c.id::text, format('%s pagó %s de su cuenta corriente (%s). %s', c.nombre, plata_txt(p_monto), p_medio, case when v_saldo > 0 then 'Queda debiendo ' || plata_txt(v_saldo) when v_saldo < 0 then 'Le quedan ' || plata_txt(-v_saldo) || ' a favor' else 'Quedó al día' end));
  return v_saldo;
end $$;
grant execute on function cc_pago(bigint, numeric, text, text) to authenticated;

-- Ajuste a mano (con motivo): positivo suma deuda, negativo la baja (no mueve plata)
create or replace function cc_ajuste(p_cliente bigint, p_monto numeric, p_nota text) returns numeric
language plpgsql security definer set search_path = public as $$
declare c clientes; v_saldo numeric;
begin
  perform exigir(es_gestion(), 'Solo los dueños y el encargado hacen ajustes.');
  select * into c from clientes where id = p_cliente;
  perform exigir(found, 'El cliente no existe.');
  perform exigir(coalesce(p_monto, 0) <> 0, 'Poné el monto del ajuste.');
  perform exigir(length(trim(coalesce(p_nota, ''))) >= 3, 'Escribí el motivo del ajuste.');
  insert into cc_movimientos (cliente_id, tipo, monto, jornada, nota, usuario_id)
  values (c.id, 'ajuste', round(p_monto, 2), jornada_caja(), trim(p_nota), auth.uid());
  select sum(monto) into v_saldo from cc_movimientos where cliente_id = c.id;
  perform anotar('Caja', 'evento', 'cc_movimientos', c.id::text, format('Ajuste en la cuenta corriente de %s: %s%s (%s). %s', c.nombre,
    case when p_monto > 0 then '+' else '−' end, plata_txt(abs(p_monto)), trim(p_nota), case when v_saldo > 0 then 'Debe ' || plata_txt(v_saldo) when v_saldo < 0 then plata_txt(-v_saldo) || ' a favor' else 'Al día' end), null, true);
  return v_saldo;
end $$;
grant execute on function cc_ajuste(bigint, numeric, text) to authenticated;

-- Los pagos de cuenta corriente entran en la plata de las cuentas y en el efectivo de la caja
create or replace function saldo_cuenta(p_cuenta bigint, p_hasta date default null) returns numeric
language sql stable security definer set search_path = public as $$
  with c as (select * from cuentas where id = p_cuenta), h as (select coalesce(p_hasta, '9999-12-31'::date) d)
  select (select saldo_inicial from c)
    + coalesce((select sum(t.monto) from pagos_ticket t join medios_pago mp on mp.nombre = t.medio
                where mp.cuenta_id = p_cuenta and t.jornada >= (select desde from c) and t.jornada <= (select d from h)), 0)
    - coalesce((select sum(monto) from gastos where cuenta_id = p_cuenta and estado = 'pagado'
                and pagado_el >= (select desde from c) and pagado_el <= (select d from h)), 0)
    + coalesce((select -sum(x.monto) from cc_movimientos x join medios_pago mp on mp.nombre = x.medio
                where x.tipo = 'pago' and mp.cuenta_id = p_cuenta and x.jornada >= (select desde from c) and x.jornada <= (select d from h)), 0)
    + coalesce((select sum(case when a_cuenta = p_cuenta then monto else -monto end) from movimientos_cuenta
                where (a_cuenta = p_cuenta or (tipo = 'transferencia' and de_cuenta = p_cuenta))
                and fecha >= (select desde from c) and fecha <= (select d from h)), 0)
$$;

create or replace function efectivo_esperado(p_jornada date) returns numeric
language sql stable security definer set search_path = public as $$
  select coalesce((select apertura from jornadas where fecha = p_jornada), 0)
       + coalesce((select sum(t.monto) from pagos_ticket t join medios_pago mp on mp.nombre = t.medio
                   join cuentas c on c.id = mp.cuenta_id where t.jornada = p_jornada and c.tipo = 'Efectivo'), 0)
       + coalesce((select -sum(x.monto) from cc_movimientos x join medios_pago mp on mp.nombre = x.medio
                   join cuentas c on c.id = mp.cuenta_id where x.tipo = 'pago' and x.jornada = p_jornada and c.tipo = 'Efectivo'), 0)
       - coalesce((select sum(monto) from gastos where jornada = p_jornada and origen = 'caja'), 0)
$$;

-- Registro: alta y cambios de clientes
drop trigger if exists clientes_registro on clientes;
create trigger clientes_registro after insert or update or delete on clientes for each row execute function registrar_fila();

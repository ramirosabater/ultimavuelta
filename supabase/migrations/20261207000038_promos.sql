-- =====================================================================
-- Última Vuelta · Promos: happy hour, descuentos, 2x1 / 3x2 y combos
--   Se arman en Carta y QR → Promos, con días y horario. Se aplican solas al cargar el pedido
--   (mozo o QR) si entra dentro del horario.
--     · Precio especial (happy hour): un precio por producto. Ej.: pintas a $ 4.500 de 19 a 21.
--     · Descuento %: a productos o categorías enteras. Ej.: 20 % en picadas los martes.
--     · Lleva N paga M (2x1, 3x2): en el mismo pedido, de cada N se cobran M (se regalan los más baratos).
--     · Combo: varios productos a un precio. En la comanda salen sus productos (cada uno a su estación
--       y descontando su stock), con el precio del combo repartido entre ellos.
--   El precio de lista queda guardado al lado (para ver cuánto se descontó).
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor (una vez; se puede volver a pegar).
-- =====================================================================

create table if not exists promos (
  id          bigint generated always as identity primary key,
  nombre      text not null check (length(trim(nombre)) between 2 and 60),
  tipo        text not null check (tipo in ('precio', 'porcentaje', 'nxm', 'combo')),
  activo      boolean not null default true,
  dias        int[] not null default '{0,1,2,3,4,5,6}',   -- 0 domingo … 6 sábado (la noche: lo de después de las 12 cuenta para el día anterior)
  desde       time,                                       -- vacío: todo el día
  hasta       time,
  valor       numeric(14,2),                              -- % de descuento, o el precio del combo
  n           int check (n between 2 and 10),             -- lleva n
  m           int check (m between 1 and 9),              -- paga m
  descripcion text check (length(descripcion) <= 200),
  orden       int not null default 0,
  creado      timestamptz not null default now(),
  check (tipo <> 'nxm' or (n is not null and m is not null and m < n)),
  check (tipo not in ('porcentaje', 'combo') or valor > 0),
  check (tipo <> 'porcentaje' or valor < 100)
);
create table if not exists promo_items (
  id           bigint generated always as identity primary key,
  promo_id     bigint not null references promos(id) on delete cascade,
  producto_id  bigint references productos(id) on delete cascade,
  categoria_id bigint references categorias(id) on delete cascade,
  precio       numeric(14,2) check (precio >= 0),          -- happy hour: el precio especial
  cantidad     int not null default 1 check (cantidad between 1 and 20),   -- combo: cuántos de este producto
  check (producto_id is not null or categoria_id is not null)
);
create index if not exists promo_items_promo_idx on promo_items (promo_id);

alter table promos enable row level security;
alter table promo_items enable row level security;
drop policy if exists promos_leer on promos;
drop policy if exists promos_gestion on promos;
drop policy if exists promo_items_leer on promo_items;
drop policy if exists promo_items_gestion on promo_items;
create policy promos_leer on promos for select to authenticated using (true);
create policy promos_gestion on promos for all to authenticated using ((select es_gestion())) with check ((select es_gestion()));
create policy promo_items_leer on promo_items for select to authenticated using (true);
create policy promo_items_gestion on promo_items for all to authenticated using ((select es_gestion())) with check ((select es_gestion()));
grant select, insert, update, delete on promos, promo_items to authenticated;

-- Lo que llevaba la promo en cada línea (para mostrarlo) y el precio de carta
alter table pedido_items add column if not exists promo text;
alter table pedido_items add column if not exists precio_lista numeric(14,2);
alter table ticket_items add column if not exists promo text;

-- ------------------------------------------------ ¿está vigente ahora?
create or replace function promo_vigente(p promos, p_cuando timestamptz default now()) returns boolean
language plpgsql stable set search_path = public as $$
declare l timestamp := p_cuando at time zone zona(); t time := l::time; d int := extract(dow from l)::int;
begin
  if not p.activo then return false; end if;
  if p.desde is null or p.hasta is null or p.desde = p.hasta then
    -- todo el día: la noche sigue siendo del día que empezó hasta la hora de corte
    if t < make_time(coalesce(nullif(param('corte_jornada'), '')::int, 6), 0, 0) then d := (d + 6) % 7; end if;
    return d = any (p.dias);
  end if;
  if p.desde < p.hasta then return d = any (p.dias) and t >= p.desde and t < p.hasta; end if;
  -- cruza la medianoche (ej.: 23:00 a 01:00): lo de después de las 12 es del día anterior
  return (d = any (p.dias) and t >= p.desde) or (((d + 6) % 7) = any (p.dias) and t < p.hasta);
end $$;

-- Precio con promo (happy hour o %) de un producto ahora: el más barato que aplique
create or replace function promo_precio(p_producto bigint, p_cuando timestamptz default now(), out precio numeric, out promo text)
language sql stable security definer set search_path = public as $$
  select x.precio, x.nombre from (
    select case when pr.tipo = 'precio' then pi.precio else round(p.precio * (1 - pr.valor / 100)) end precio, pr.nombre
    from productos p
    join promo_items pi on pi.producto_id = p.id or (pi.producto_id is null and pi.categoria_id = p.categoria_id)
    join promos pr on pr.id = pi.promo_id
    where p.id = p_producto and pr.tipo in ('precio', 'porcentaje') and promo_vigente(pr, p_cuando)
      and (pr.tipo = 'porcentaje' or (pi.precio is not null and pi.producto_id is not null))
  ) x join productos p on p.id = p_producto
  where x.precio < p.precio order by x.precio limit 1
$$;

-- La promo NxM que le toca a un producto ahora (si tiene)
create or replace function promo_nxm(p_producto bigint, p_cuando timestamptz default now()) returns promos
language sql stable security definer set search_path = public as $$
  select pr.* from productos p
  join promo_items pi on pi.producto_id = p.id or (pi.producto_id is null and pi.categoria_id = p.categoria_id)
  join promos pr on pr.id = pi.promo_id
  where p.id = p_producto and pr.tipo = 'nxm' and promo_vigente(pr, p_cuando)
  order by pr.n::numeric / pr.m desc, pr.id limit 1
$$;

-- ------------------------------------------------ lo que hay ahora (carta del QR y pantalla del mozo)
create or replace function promos_activas() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  return jsonb_build_object(
    'promos', coalesce((select jsonb_agg(jsonb_build_object('id', pr.id, 'nombre', pr.nombre, 'tipo', pr.tipo, 'descripcion', pr.descripcion,
                 'hasta', case when pr.desde is not null and pr.hasta is not null and pr.desde <> pr.hasta then to_char(pr.hasta, 'HH24:MI') end,
                 'n', pr.n, 'm', pr.m, 'valor', pr.valor) order by pr.orden, pr.id)
               from promos pr where promo_vigente(pr)), '[]'),
    'precios', coalesce((select jsonb_object_agg(p.id::text, jsonb_build_object('precio', pp.precio, 'promo', pp.promo))
               from productos p cross join lateral promo_precio(p.id) pp where p.activo and pp.precio is not null), '{}'),
    'nxm', coalesce((select jsonb_object_agg(p.id::text, jsonb_build_object('id', x.id, 'n', x.n, 'm', x.m, 'promo', x.nombre))
               from productos p cross join lateral promo_nxm(p.id) x where p.activo and x.id is not null
                 and (select pp.precio from promo_precio(p.id) pp) is null), '{}'),
    'combos', coalesce((select jsonb_agg(jsonb_build_object('id', pr.id, 'nombre', pr.nombre, 'descripcion', coalesce(pr.descripcion,
                   (select string_agg(case when pi.cantidad > 1 then pi.cantidad || ' ' else '' end || p.nombre, ' + ' order by pi.id)
                      from promo_items pi join productos p on p.id = pi.producto_id where pi.promo_id = pr.id)),
                 'precio', pr.valor,
                 'lista', (select sum(p.precio * pi.cantidad) from promo_items pi join productos p on p.id = pi.producto_id where pi.promo_id = pr.id),
                 'hasta', case when pr.desde is not null and pr.hasta is not null and pr.desde <> pr.hasta then to_char(pr.hasta, 'HH24:MI') end,
                 'agotado', exists (select 1 from promo_items pi join productos p on p.id = pi.producto_id where pi.promo_id = pr.id
                                    and (not p.activo or (p.controla_stock and p.stock < pi.cantidad) or p.sin_insumo))) order by pr.orden, pr.id)
               from promos pr where pr.tipo = 'combo' and promo_vigente(pr)
                 and exists (select 1 from promo_items pi where pi.promo_id = pr.id and pi.producto_id is not null)), '[]'));
end $$;
grant execute on function promos_activas() to anon, authenticated;
revoke execute on function promo_precio(bigint, timestamptz), promo_nxm(bigint, timestamptz) from public, anon;

-- ------------------------------------------------ guardar una promo (con sus productos) de una vez
create or replace function guardar_promo(p_id bigint, p_datos jsonb, p_items jsonb) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_id bigint; v_tipo text := p_datos->>'tipo'; x jsonb;
begin
  perform exigir(es_gestion(), 'Las promos las arman los dueños o el encargado.');
  perform exigir(jsonb_typeof(p_items) = 'array' and jsonb_array_length(p_items) between 1 and 80, 'Elegí a qué productos se aplica.');
  if v_tipo = 'combo' then
    perform exigir((select count(*) from jsonb_array_elements(p_items) e where e->>'producto_id' is not null) >= 1, 'Elegí qué trae el combo.');
  end if;
  if v_tipo = 'precio' then
    perform exigir(not exists (select 1 from jsonb_array_elements(p_items) e where e->>'producto_id' is null or nullif(e->>'precio', '') is null),
                   'Poné el precio de promo de cada producto.');
  end if;
  if p_id is null then
    insert into promos (nombre, tipo, activo, dias, desde, hasta, valor, n, m, descripcion)
    values (trim(p_datos->>'nombre'), v_tipo, coalesce((p_datos->>'activo')::boolean, true),
            coalesce((select array_agg(d::int) from jsonb_array_elements_text(p_datos->'dias') d), '{0,1,2,3,4,5,6}'),
            nullif(p_datos->>'desde', '')::time, nullif(p_datos->>'hasta', '')::time, nullif(p_datos->>'valor', '')::numeric,
            nullif(p_datos->>'n', '')::int, nullif(p_datos->>'m', '')::int, nullif(trim(coalesce(p_datos->>'descripcion', '')), ''))
    returning id into v_id;
  else
    update promos set nombre = trim(p_datos->>'nombre'), tipo = v_tipo, activo = coalesce((p_datos->>'activo')::boolean, true),
           dias = coalesce((select array_agg(d::int) from jsonb_array_elements_text(p_datos->'dias') d), '{0,1,2,3,4,5,6}'),
           desde = nullif(p_datos->>'desde', '')::time, hasta = nullif(p_datos->>'hasta', '')::time, valor = nullif(p_datos->>'valor', '')::numeric,
           n = nullif(p_datos->>'n', '')::int, m = nullif(p_datos->>'m', '')::int, descripcion = nullif(trim(coalesce(p_datos->>'descripcion', '')), '')
     where id = p_id returning id into v_id;
    perform exigir(v_id is not null, 'Esa promo ya no existe.');
    delete from promo_items where promo_id = v_id;
  end if;
  for x in select * from jsonb_array_elements(p_items) loop
    insert into promo_items (promo_id, producto_id, categoria_id, precio, cantidad)
    values (v_id, nullif(x->>'producto_id', '')::bigint, nullif(x->>'categoria_id', '')::bigint, nullif(x->>'precio', '')::numeric,
            coalesce(nullif(x->>'cantidad', '')::int, 1));
  end loop;
  perform anotar('Carta', 'evento', 'promos', v_id::text, format('%s la promo «%s»', case when p_id is null then 'Creó' else 'Cambió' end, trim(p_datos->>'nombre')));
  return v_id;
end $$;
revoke execute on function guardar_promo(bigint, jsonb, jsonb) from public, anon;
grant execute on function guardar_promo(bigint, jsonb, jsonb) to authenticated;

-- ------------------------------------------------ los ítems de un pedido, con las promos aplicadas
drop function if exists items_validos(jsonb);
create function items_validos(p_items jsonb)
returns table (producto_id bigint, nombre text, cantidad int, precio numeric, estacion estacion, nota text, promo text, precio_lista numeric)
language plpgsql stable security definer set search_path = public as $$
declare
  x jsonb; p productos; cb promos; ci record; n int := 0; q int; v_nota text; pp record; nx promos;
  filas jsonb := '[]';   -- [{producto_id, nombre, cantidad, precio, estacion, nota, promo, precio_lista, nxm}]
  v_lista numeric; v_resto numeric; v_unit numeric; k int; v_n int;
  r record; g record; libres jsonb := '{}';
begin
  perform exigir(jsonb_typeof(p_items) = 'array' and jsonb_array_length(p_items) between 1 and 40, 'El pedido está vacío o es demasiado largo.');
  for x in select * from jsonb_array_elements(p_items) loop
    q := (x->>'cantidad')::int;
    perform exigir(q between 1 and 30, 'Cantidad no válida.');
    v_nota := nullif(left(trim(coalesce(x->>'nota', '')), 140), '');
    if x ? 'combo_id' and x->>'combo_id' is not null then
      -- Combo: sus productos, con el precio del combo repartido según el precio de carta de cada uno
      select * into cb from promos where id = (x->>'combo_id')::bigint and tipo = 'combo';
      perform exigir(found and promo_vigente(cb), 'Ese combo ya no está disponible. Actualizá la página.');
      select sum(pr.precio * pi.cantidad), count(*) into v_lista, k from promo_items pi join productos pr on pr.id = pi.producto_id where pi.promo_id = cb.id;
      perform exigir(k > 0, 'Ese combo no tiene productos.');
      v_resto := cb.valor; v_n := 0;
      for ci in select pi.cantidad cq, pr.* from promo_items pi join productos pr on pr.id = pi.producto_id where pi.promo_id = cb.id order by pi.cantidad, pi.id loop
        v_n := v_n + 1;
        perform exigir(ci.activo, format('El combo «%s» trae %s, que ya no está en la carta.', cb.nombre, ci.nombre));
        perform exigir(not ci.controla_stock or ci.stock >= ci.cq * q, format('%s está agotado (va en el combo «%s»).', ci.nombre, cb.nombre));
        perform exigir(not ci.sin_insumo, format('%s está agotado (va en el combo «%s»).', ci.nombre, cb.nombre));
        -- el último se lleva lo que sobra del redondeo
        -- en pesos redondos; el último se lleva la diferencia
        v_unit := case when v_n = k then round(v_resto / ci.cq, 2)
                       when v_lista > 0 then round(ci.precio * cb.valor / v_lista) else round(cb.valor / k / ci.cq) end;
        v_resto := v_resto - v_unit * ci.cq;
        n := n + ci.cq * q;
        filas := filas || jsonb_build_object('producto_id', ci.id, 'nombre', ci.nombre, 'cantidad', ci.cq * q, 'precio', v_unit, 'estacion', ci.estacion,
                                             'nota', v_nota, 'promo', cb.nombre, 'precio_lista', ci.precio);
      end loop;
      continue;
    end if;
    select * into p from productos where id = (x->>'producto_id')::bigint;
    perform exigir(found and p.activo, 'Uno de los productos ya no está en la carta. Actualizá la página.');
    perform exigir(not p.controla_stock or p.stock > 0, format('%s está agotado.', p.nombre));
    perform exigir(not p.sin_insumo, format('%s está agotado (se terminó lo que lleva).', p.nombre));
    n := n + q;
    select * into pp from promo_precio(p.id);
    if pp.precio is not null then
      filas := filas || jsonb_build_object('producto_id', p.id, 'nombre', p.nombre, 'cantidad', q, 'precio', pp.precio, 'estacion', p.estacion,
                                           'nota', v_nota, 'promo', pp.promo, 'precio_lista', p.precio);
    else
      nx := promo_nxm(p.id);
      filas := filas || jsonb_build_object('producto_id', p.id, 'nombre', p.nombre, 'cantidad', q, 'precio', p.precio, 'estacion', p.estacion,
                                           'nota', v_nota, 'nxm', nx.id);
    end if;
  end loop;
  perform exigir(n <= 60, 'El pedido tiene demasiadas unidades.');

  -- Lleva N paga M: por cada promo, todas las unidades del pedido juntas, de la más cara a la más barata;
  -- en cada grupo completo de N, las últimas (N-M) van de regalo
  for g in select (f->>'nxm')::bigint id from jsonb_array_elements(filas) f where f->>'nxm' is not null group by 1 loop
    select * into nx from promos where id = g.id;
    for r in
      with u as (
        select f.o - 1 fila, (f.v->>'precio')::numeric pr from jsonb_array_elements(filas) with ordinality f(v, o)
        cross join generate_series(1, (f.v->>'cantidad')::int)
        where (f.v->>'nxm')::bigint = g.id),
      orden as (select fila, row_number() over (order by pr desc, fila) pos, count(*) over () tot from u)
      select o.fila, count(*) cuantos from orden o
      where (o.pos - 1) / nx.n < o.tot / nx.n and (o.pos - 1) % nx.n >= nx.m
      group by o.fila
    loop
      libres := libres || jsonb_build_object(r.fila::text, jsonb_build_object('q', r.cuantos, 'promo', nx.nombre));
    end loop;
  end loop;

  for r in select f.o - 1 i, f.v from jsonb_array_elements(filas) with ordinality f(v, o) loop
    producto_id := (r.v->>'producto_id')::bigint; nombre := r.v->>'nombre'; estacion := (r.v->>'estacion')::estacion; nota := r.v->>'nota';
    k := coalesce((libres->(r.i::text)->>'q')::int, 0);
    if (r.v->>'cantidad')::int - k > 0 then
      cantidad := (r.v->>'cantidad')::int - k; precio := (r.v->>'precio')::numeric;
      promo := r.v->>'promo'; precio_lista := (r.v->>'precio_lista')::numeric;
      return next;
    end if;
    if k > 0 then
      cantidad := k; precio := 0; promo := libres->(r.i::text)->>'promo'; precio_lista := (r.v->>'precio')::numeric;
      return next;
    end if;
  end loop;
end $$;
revoke execute on function items_validos(jsonb) from public, anon, authenticated;

-- ------------------------------------------------ las funciones que copian ítems: ahora llevan la promo
create or replace function ticket_para_imprimir(p_ticket bigint) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare t tickets; r jsonb;
begin
  perform exigir(es_salon() or es_gestion(), 'Tu usuario no puede ver tickets.');
  select * into t from tickets where id = p_ticket;
  perform exigir(found, 'No se encontró el ticket.');
  perform exigir(es_gestion() or t.hora > now() - interval '18 hours', 'Los tickets viejos los reimprime un encargado.');
  select jsonb_build_object(
    't', to_jsonb(t) || jsonb_build_object('ticket_items', coalesce((select jsonb_agg(jsonb_build_object('nombre', nombre, 'cantidad', cantidad, 'precio', precio, 'promo', promo) order by nombre)
                                                                    from ticket_items where ticket_id = t.id), '[]'::jsonb)),
    'pagos', coalesce((select jsonb_agg(jsonb_build_object('medio', medio, 'monto', monto)) from pagos_ticket where ticket_id = t.id), '[]'::jsonb),
    'local', coalesce((select valor from parametros where clave = 'nombre_local'), 'Última Vuelta'),
    'bajada', coalesce((select valor from parametros where clave = 'bajada_local'), ''))
  into r;
  return r;
end $$;

create or replace function cobrar_mesa(p_mesa bigint, p_medio text, p_descuento numeric default 0, p_pagos jsonb default null, p_propina numeric default 0)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  m mesas; v_t bigint; v_sub numeric; v_tot numeric; v_j date := jornada_caja(); r record; x jsonb; v_suma numeric := 0; v_medio text; v_prop numeric := round(coalesce(p_propina, 0), 2); v_pagado numeric;
begin
  perform exigir(es_salon(), 'Tu usuario no puede cobrar.');
  select * into m from mesas where id = p_mesa for update;
  perform exigir(found, 'La mesa no existe.');
  p_descuento := coalesce(p_descuento, 0);
  perform exigir(p_descuento between 0 and 100, 'El descuento tiene que estar entre 0 y 100 %.');
  perform exigir(v_prop >= 0, 'La propina no puede ser negativa.');

  select sum(i.cantidad * i.precio) into v_sub
  from pedido_items i join pedidos p on p.id = i.pedido_id
  where p.mesa_id = p_mesa and p.ticket_id is null and p.confirmado;
  perform exigir(v_sub is not null, format('%s no tiene nada para cobrar.', nombre_mesa(m)));
  -- Lo que ya pagaron a cuenta (pagos parciales) se descuenta
  select coalesce(sum(total), 0) into v_pagado from tickets where parcial_mesa = p_mesa and parcial_de is null;
  v_tot := round(v_sub * (1 - p_descuento / 100), 2) - v_pagado;
  perform exigir(v_tot >= 0, format('Ya pagaron a cuenta %s y lo consumido es %s: revisá los pedidos.', plata_txt(v_pagado), plata_txt(v_tot + v_pagado)));

  -- Los pagos
  if p_pagos is null or jsonb_typeof(p_pagos) <> 'array' or jsonb_array_length(p_pagos) = 0 then
    p_pagos := jsonb_build_array(jsonb_build_object('medio', p_medio, 'monto', v_tot + v_prop));
  end if;
  for x in select * from jsonb_array_elements(p_pagos) loop
    perform exigir(exists (select 1 from medios_pago where nombre = x->>'medio' and activo), 'Elegí un medio de pago.');
    perform exigir(coalesce((x->>'monto')::numeric, 0) >= 0, 'Revisá los montos de los pagos.');
    v_suma := v_suma + coalesce((x->>'monto')::numeric, 0);
  end loop;
  perform exigir(abs(v_suma - (v_tot + v_prop)) < 1, format('Los pagos suman $ %s y hay que cobrar $ %s.', replace(to_char(v_suma, 'FM999,999,990'), ',', '.'), replace(to_char(v_tot + v_prop, 'FM999,999,990'), ',', '.')));
  select e->>'medio' into v_medio from jsonb_array_elements(p_pagos) e order by (e->>'monto')::numeric desc limit 1;

  insert into tickets (jornada, mesa_numero, mesa_nombre, mesa_abierta, comensales, mozo_id, mozo_nombre, subtotal, descuento_pct, total, a_cuenta, propina, medio, cobrado_por,
                       min_cocina, min_barra)
  select v_j, case when m.tipo = 'mesa' then m.numero end, case when m.tipo <> 'mesa' then nombre_mesa(m) end, m.abierta, m.comensales, m.mozo_id,
         (select nombre from perfiles where id = m.mozo_id), v_sub, p_descuento, v_tot, v_pagado, v_prop, v_medio, auth.uid(),
         coalesce(array_agg(round(extract(epoch from p.t_cocina_listo - p.creado) / 60)::int) filter (where p.t_cocina_listo is not null), '{}'),
         coalesce(array_agg(round(extract(epoch from p.t_barra_listo  - p.creado) / 60)::int) filter (where p.t_barra_listo  is not null), '{}')
  from pedidos p where p.mesa_id = p_mesa and p.ticket_id is null and p.confirmado
  returning id into v_t;

  insert into ticket_pagos (ticket_id, medio, monto)
  select v_t, e->>'medio', sum((e->>'monto')::numeric) from jsonb_array_elements(p_pagos) e where (e->>'monto')::numeric > 0 group by 2;

  insert into ticket_items (ticket_id, producto_id, nombre, categoria, cantidad, precio, costo_unit, cortesia, promo)
  select v_t, i.producto_id, i.nombre, c.nombre, sum(i.cantidad), i.precio, coalesce(costo_receta(i.producto_id), 0), i.cortesia, i.promo
  from pedido_items i join pedidos p on p.id = i.pedido_id
  left join productos pr on pr.id = i.producto_id left join categorias c on c.id = pr.categoria_id
  where p.mesa_id = p_mesa and p.ticket_id is null and p.confirmado
  group by i.producto_id, i.nombre, c.nombre, i.precio, i.cortesia, i.promo;

  update tickets set costo = (select coalesce(sum(cantidad * costo_unit), 0) from ticket_items where ticket_id = v_t) where id = v_t;

  -- Bebidas que se cuentan por unidad
  for r in select ti.producto_id, sum(ti.cantidad) q from ticket_items ti join productos p on p.id = ti.producto_id
           where ti.ticket_id = v_t and p.controla_stock group by ti.producto_id loop
    update productos set stock = greatest(0, stock - r.q) where id = r.producto_id;
    insert into movimientos_stock (producto_id, tipo, cantidad, jornada, ticket_id, usuario_id) values (r.producto_id, 'venta', -r.q, v_j, v_t, auth.uid());
  end loop;

  -- Artículos de las recetas (con la merma de limpieza)
  for r in select ri.insumo_id, sum(ti.cantidad * crudo(ri.cantidad, ri.cocido, i.merma_pct, i.rinde_coccion)) q, max(i.costo) c
           from ticket_items ti join receta_items ri on ri.producto_id = ti.producto_id join insumos i on i.id = ri.insumo_id
           where ti.ticket_id = v_t group by ri.insumo_id loop
    insert into movimientos_stock (insumo_id, tipo, cantidad, costo_unit, jornada, ticket_id, usuario_id)
    values (r.insumo_id, 'venta', -round(r.q, 3), r.c, v_j, v_t, auth.uid());
    update insumos set cantidad = greatest(0, cantidad - round(r.q, 3)) where id = r.insumo_id;
  end loop;

  -- Los pedidos quedan como historia del ticket; los del QR sin confirmar se descartan
  update pedidos set ticket_id = v_t,
    est_cocina = case when est_cocina is null then null else 'entregado'::estado_comanda end,
    est_barra  = case when est_barra  is null then null else 'entregado'::estado_comanda end
  where mesa_id = p_mesa and ticket_id is null and confirmado;
  delete from pedidos where mesa_id = p_mesa and ticket_id is null;
  -- Los pagos parciales quedan atados a este ticket
  update tickets set parcial_de = v_t, parcial_mesa = null where parcial_mesa = p_mesa and parcial_de is null;
  delete from llamados where mesa_id = p_mesa;
  update mesas set estado = 'libre', abierta = null, comensales = null, mozo_id = null, pagado = 0, activa = activa and not temporal where id = p_mesa;

  return jsonb_build_object('id', v_t, 'total', v_tot, 'subtotal', v_sub, 'propina', v_prop, 'a_cuenta', v_pagado, 'medio', v_medio, 'mesa', nombre_mesa(m));
end $$;

create or replace function invitar_item(p_item bigint, p_cantidad int default null, p_motivo text default null) returns void
language plpgsql security definer set search_path = public as $$
declare i pedido_items; p pedidos; m mesas; v_q int;
begin
  perform exigir(es_gestion(), 'Las invitaciones las hacen los dueños o el encargado.');
  select * into i from pedido_items where id = p_item for update;
  perform exigir(found, 'Ese producto ya no está en el pedido.');
  perform exigir(not i.cortesia, 'Ese producto ya está invitado.');
  select * into p from pedidos where id = i.pedido_id for update;
  perform exigir(p.ticket_id is null and p.confirmado, 'Ese pedido ya no se puede cambiar.');
  select * into m from mesas where id = p.mesa_id;
  v_q := least(coalesce(p_cantidad, i.cantidad), i.cantidad);
  perform exigir(v_q >= 1, 'Elegí cuántos invitar.');
  if v_q < i.cantidad then
    update pedido_items set cantidad = cantidad - v_q where id = p_item;
    insert into pedido_items (pedido_id, producto_id, nombre, cantidad, precio, estacion, nota, cortesia, precio_lista)
    values (i.pedido_id, i.producto_id, i.nombre, v_q, 0, i.estacion, i.nota, true, i.precio_lista);
  else
    update pedido_items set precio = 0, cortesia = true where id = p_item;
  end if;
  perform anotar_cambio(m, 'invitado', i.nombre, v_q, v_q * i.precio, p_motivo);
end $$;

create or replace function pasar_items(p_items jsonb, p_mesa bigint) returns void
language plpgsql security definer set search_path = public as $$
declare d mesas; x jsonb; i pedido_items; p pedidos; m mesas; v_q int; v_nuevo bigint; v_mapa jsonb := '{}'; v_tocados bigint[] := '{}'; v_id bigint;
begin
  perform exigir(es_salon(), 'Tu usuario no puede cambiar pedidos.');
  perform exigir(jsonb_typeof(p_items) = 'array' and jsonb_array_length(p_items) > 0, 'Elegí qué productos pasar.');
  select * into d from mesas where id = p_mesa for update;
  perform exigir(found and d.activa, 'La mesa de destino no existe.');
  if d.estado = 'libre' then update mesas set estado = 'ocupada', abierta = now(), mozo_id = coalesce(mozo_id, auth.uid()) where id = p_mesa; end if;
  for x in select * from jsonb_array_elements(p_items) loop
    select * into i from pedido_items where id = (x->>'id')::bigint for update;
    perform exigir(found, 'Uno de los productos ya no está.');
    select * into p from pedidos where id = i.pedido_id for update;
    perform exigir(p.ticket_id is null and p.confirmado, 'Solo se pueden pasar productos ya confirmados y sin cobrar.');
    perform exigir(p.mesa_id <> p_mesa, 'Ese producto ya está en esa mesa.');
    select * into m from mesas where id = p.mesa_id;
    v_q := least(coalesce((x->>'cantidad')::int, i.cantidad), i.cantidad);
    continue when v_q < 1;
    -- un pedido nuevo en el destino por cada pedido de origen (mantiene la hora y el estado de la comanda)
    v_nuevo := (v_mapa->>p.id::text)::bigint;
    if v_nuevo is null then
      insert into pedidos (mesa_id, origen, confirmado, creado, confirmado_en, mozo_id, est_cocina, est_barra, t_cocina_listo, t_barra_listo)
      values (p_mesa, p.origen, true, p.creado, p.confirmado_en, p.mozo_id, p.est_cocina, p.est_barra, p.t_cocina_listo, p.t_barra_listo)
      returning id into v_nuevo;
      v_mapa := v_mapa || jsonb_build_object(p.id::text, v_nuevo);
      v_tocados := v_tocados || p.id || v_nuevo;
    end if;
    if v_q = i.cantidad then update pedido_items set pedido_id = v_nuevo where id = i.id;
    else
      update pedido_items set cantidad = cantidad - v_q where id = i.id;
      insert into pedido_items (pedido_id, producto_id, nombre, cantidad, precio, estacion, nota, cortesia, promo, precio_lista)
      values (v_nuevo, i.producto_id, i.nombre, v_q, i.precio, i.estacion, i.nota, i.cortesia, i.promo, i.precio_lista);
    end if;
    perform anotar_cambio(m, 'pasado', i.nombre, v_q, v_q * i.precio, 'A ' || nombre_mesa(d));
  end loop;
  foreach v_id in array v_tocados loop perform ajustar_pedido(v_id); end loop;
  for v_id in select id from mesas where temporal and activa and id <> p_mesa loop perform cerrar_si_vacia(v_id); end loop;
end $$;

create or replace function crear_pedido(p_mesa bigint, p_items jsonb, p_origen text, p_confirmado boolean) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_id bigint;
begin
  insert into pedidos (mesa_id, origen, confirmado, confirmado_en, mozo_id)
  values (p_mesa, p_origen, p_confirmado, case when p_confirmado then now() end, case when p_confirmado then auth.uid() end)
  returning id into v_id;
  insert into pedido_items (pedido_id, producto_id, nombre, cantidad, precio, estacion, nota, promo, precio_lista)
  select v_id, v.producto_id, v.nombre, v.cantidad, v.precio, v.estacion, v.nota, v.promo, v.precio_lista from items_validos(p_items) v;
  update pedidos set
    est_cocina = case when exists (select 1 from pedido_items where pedido_id = v_id and estacion = 'cocina') then 'pendiente'::estado_comanda end,
    est_barra  = case when exists (select 1 from pedido_items where pedido_id = v_id and estacion = 'barra')  then 'pendiente'::estado_comanda end
  where id = v_id;
  return v_id;
end $$;
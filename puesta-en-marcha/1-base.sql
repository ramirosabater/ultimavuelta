-- =====================================================================
-- Última Vuelta · base completa (= las migraciones de supabase/migrations, en orden)
-- Se corre UNA vez, en un proyecto Supabase nuevo, desde el SQL Editor.
-- Generado con: cat supabase/migrations/*.sql
-- =====================================================================

-- >>> 20261029000001_esquema.sql
-- =====================================================================
-- Última Vuelta · El bar de los Seba's · Esquema inicial
-- FloWerITT · Ramiro Sabater · 29/10/2026
--
-- Tablas, permisos por rol (RLS) y datos de base.
-- Las funciones de la app (cobrar, compras, tableros, QR) están en 0002.
-- =====================================================================

-- ---------------------------------------------------------------------
-- Tipos
-- ---------------------------------------------------------------------
create type rol_usuario    as enum ('admin', 'encargado', 'mozo', 'cocina', 'barra');
create type estacion       as enum ('cocina', 'barra');
create type estado_comanda as enum ('pendiente', 'preparando', 'listo', 'entregado');
create type estado_mesa    as enum ('libre', 'ocupada', 'cuenta');

-- ---------------------------------------------------------------------
-- Usuarios
--   admin: los dueños, todo. encargado: todo menos usuarios y configuración.
--   mozo: mesas, pedidos y cobrar. cocina / barra: su pantalla de comandas.
-- ---------------------------------------------------------------------
create table perfiles (
  id      uuid primary key references auth.users(id) on delete cascade,
  nombre  text not null,
  email   text,
  rol     rol_usuario not null default 'mozo',
  activo  boolean not null default true,
  creado  timestamptz not null default now()
);

create table parametros (
  clave       text primary key,
  valor       text not null,
  descripcion text
);

-- ---------------------------------------------------------------------
-- Carta
-- ---------------------------------------------------------------------
create table categorias (
  id        bigint generated always as identity primary key,
  nombre    text not null unique,
  estacion  estacion not null default 'cocina',   -- dónde se prepara por defecto
  orden     int not null default 0,
  activa    boolean not null default true
);

create table productos (
  id             bigint generated always as identity primary key,
  nombre         text not null,
  descripcion    text,
  categoria_id   bigint not null references categorias(id),
  precio         numeric(14,2) not null check (precio >= 0),
  estacion       estacion not null default 'cocina',
  activo         boolean not null default true,     -- pausado: no se puede pedir
  controla_stock boolean not null default false,    -- botellas, latas, porrones: se cuentan por unidad
  stock          numeric(14,3) not null default 0,
  stock_min      numeric(14,3) not null default 0,
  orden          int not null default 0,
  creado         timestamptz not null default now()
);
create index productos_categoria_idx on productos (categoria_id);

-- ---------------------------------------------------------------------
-- Proveedores, artículos (insumos) y recetas
-- ---------------------------------------------------------------------
create table proveedores (
  id         bigint generated always as identity primary key,
  nombre     text not null unique,
  rubro      text,
  cuit       text,
  contacto   text,
  telefono   text,
  email      text,
  plazo_dias int not null default 0 check (plazo_dias >= 0),   -- 0 = contado
  notas      text,
  activo     boolean not null default true
);

-- Tabla de referencia: cuánto se pierde al limpiar y cuánto queda al cocinar cada tipo de artículo.
-- Valores aproximados de tablas generales para arrancar; las pruebas de rendimiento propias mandan.
create table referencias (
  id             bigint generated always as identity primary key,
  nombre         text not null unique,
  grupo          text not null,
  unidad         text not null default 'kg',
  limpieza_pct   numeric(5,2) not null default 0 check (limpieza_pct between 0 and 90),
  rinde_coccion  numeric(6,3) not null default 1 check (rinde_coccion > 0 and rinde_coccion <= 6),  -- cocido / limpio
  coccion        text,                              -- cómo se cocina en ese rinde (parrilla, frito, hervido…)
  porcion        numeric(10,3),                     -- porción típica por plato
  porcion_es     text not null default 'cocido' check (porcion_es in ('cocido', 'limpio')),
  nota           text
);

create table insumos (
  id           bigint generated always as identity primary key,
  nombre       text not null unique,
  unidad       text not null default 'kg',
  cantidad     numeric(14,3) not null default 0,    -- lo que hay
  minimo       numeric(14,3) not null default 0,
  costo        numeric(14,4) not null default 0,    -- por unidad, el de la última compra
  merma_pct    numeric(5,2)  not null default 0 check (merma_pct between 0 and 90),  -- limpieza / porcionado
  pack         numeric(14,3),                       -- se compra de a (10 kg, 750 ml, 12 u.)
  pack_nombre  text,                                -- bolsa, botella, docena
  proveedor_id bigint references proveedores(id) on delete set null,
  vence        date,
  rinde_coccion numeric(6,3) not null default 1 check (rinde_coccion > 0 and rinde_coccion <= 6),  -- cocido / limpio: 0,70 la carne, 2,6 el arroz
  referencia_id bigint references referencias(id) on delete set null,
  activo       boolean not null default true
);
create index insumos_proveedor_idx on insumos (proveedor_id);

create table receta_items (
  producto_id bigint not null references productos(id) on delete cascade,
  insumo_id   bigint not null references insumos(id) on delete restrict,
  cantidad    numeric(14,4) not null check (cantidad > 0),   -- por porción, en la unidad del insumo
  cocido      boolean not null default false,                 -- true: la cantidad es como sale al plato (ya cocido)
  primary key (producto_id, insumo_id)
);
create index receta_insumo_idx on receta_items (insumo_id);

-- ---------------------------------------------------------------------
-- Salón: mesas, pedidos (comandas) y llamados
-- ---------------------------------------------------------------------
create table mesas (
  id          bigint generated always as identity primary key,
  numero      int not null unique check (numero > 0),
  zona        text,                                 -- Salón, Patio, Barra
  activa      boolean not null default true,
  -- El QR de la mesa lleva este código: es lo único que necesita el cliente para pedir
  token       text not null unique default substr(replace(gen_random_uuid()::text, '-', ''), 1, 20),
  estado      estado_mesa not null default 'libre',
  abierta     timestamptz,
  comensales  int check (comensales > 0),
  mozo_id     uuid references perfiles(id) on delete set null
);

create table pedidos (
  id             bigint generated always as identity primary key,
  mesa_id        bigint not null references mesas(id),
  origen         text not null default 'mozo' check (origen in ('mozo', 'qr')),
  confirmado     boolean not null default true,     -- los del QR esperan que el mozo los confirme
  creado         timestamptz not null default now(),
  confirmado_en  timestamptz,
  mozo_id        uuid references perfiles(id) on delete set null,
  est_cocina     estado_comanda,                    -- null: no tiene nada de cocina
  est_barra      estado_comanda,
  t_cocina_listo timestamptz,
  t_barra_listo  timestamptz,
  ticket_id      bigint                              -- se completa al cobrar la mesa (queda como historia)
);
create index pedidos_abiertos_idx on pedidos (mesa_id) where ticket_id is null;

create table pedido_items (
  id          bigint generated always as identity primary key,
  pedido_id   bigint not null references pedidos(id) on delete cascade,
  producto_id bigint references productos(id) on delete set null,
  nombre      text not null,
  cantidad    int not null check (cantidad between 1 and 99),
  precio      numeric(14,2) not null,
  estacion    estacion not null,
  nota        text check (length(nota) <= 140)
);
create index pedido_items_pedido_idx on pedido_items (pedido_id);

create table llamados (
  mesa_id bigint primary key references mesas(id) on delete cascade,
  creado  timestamptz not null default now()
);

-- ---------------------------------------------------------------------
-- Plata: cuentas, medios de pago, jornadas (caja), tickets, gastos
-- ---------------------------------------------------------------------
create table cuentas (
  id            bigint generated always as identity primary key,
  nombre        text not null unique,
  tipo          text not null default 'Banco' check (tipo in ('Efectivo', 'Banco', 'Billetera virtual')),
  saldo_inicial numeric(14,2) not null default 0,
  desde         date not null default current_date,   -- el saldo inicial es a esta fecha
  orden         int not null default 0,
  activa        boolean not null default true
);

create table medios_pago (
  nombre    text primary key,
  cuenta_id bigint references cuentas(id) on delete set null,   -- adónde entra lo cobrado así
  orden     int not null default 0,
  activo    boolean not null default true
);

-- La jornada corta a la hora de "corte_jornada" (6 AM): lo vendido a las 2 AM es de la noche anterior
create table jornadas (
  fecha           date primary key,
  apertura        numeric(14,2),                      -- efectivo inicial en caja
  abierta_en      timestamptz,
  abierta_por     uuid references perfiles(id) on delete set null,
  cierre_contado  numeric(14,2),
  cierre_esperado numeric(14,2),
  cerrada_en      timestamptz,
  cerrada_por     uuid references perfiles(id) on delete set null
);

create table tickets (
  id            bigint generated always as identity primary key,
  jornada       date not null,
  hora          timestamptz not null default now(),
  mesa_numero   int,
  mesa_abierta  timestamptz,
  comensales    int,
  mozo_id       uuid references perfiles(id) on delete set null,
  mozo_nombre   text,
  subtotal      numeric(14,2) not null,
  descuento_pct numeric(5,2) not null default 0 check (descuento_pct between 0 and 100),
  total         numeric(14,2) not null,
  medio         text not null references medios_pago(nombre) on update cascade,
  costo         numeric(14,2) not null default 0,     -- mercadería según recetas al momento de cobrar
  min_cocina    int[] not null default '{}',          -- minutos de cada comanda hasta "listo"
  min_barra     int[] not null default '{}',
  cobrado_por   uuid references perfiles(id) on delete set null
);
create index tickets_jornada_idx on tickets (jornada);
alter table pedidos add constraint pedidos_ticket_fk foreign key (ticket_id) references tickets(id);

create table ticket_items (
  id          bigint generated always as identity primary key,
  ticket_id   bigint not null references tickets(id) on delete cascade,
  producto_id bigint references productos(id) on delete set null,
  nombre      text not null,
  categoria   text,
  cantidad    int not null,
  precio      numeric(14,2) not null,
  costo_unit  numeric(14,4) not null default 0
);
create index ticket_items_ticket_idx on ticket_items (ticket_id);
create index ticket_items_producto_idx on ticket_items (producto_id);

create table compras (
  id           bigint generated always as identity primary key,
  proveedor_id bigint references proveedores(id) on delete set null,
  numero       text,
  fecha        date not null default current_date,
  total        numeric(14,2) not null default 0,
  creado       timestamptz not null default now(),
  usuario_id   uuid references perfiles(id) on delete set null
);

create table gastos (
  id           bigint generated always as identity primary key,
  fecha        date not null default current_date,
  concepto     text not null,
  categoria    text not null default 'Otros',
  monto        numeric(14,2) not null check (monto >= 0),
  proveedor_id bigint references proveedores(id) on delete set null,
  estado       text not null default 'pagado' check (estado in ('pagado', 'pendiente')),
  cuenta_id    bigint references cuentas(id) on delete restrict,   -- de dónde salió la plata (si está pagado)
  pagado_el    date,
  vence        date,
  origen       text not null default 'manual' check (origen in ('manual', 'compra', 'caja')),
  compra_id    bigint references compras(id) on delete set null,
  jornada      date,                                  -- los gastos pagados con la caja del día
  nota         text,
  creado       timestamptz not null default now(),
  usuario_id   uuid references perfiles(id) on delete set null,
  check (estado = 'pendiente' or cuenta_id is not null)
);
create index gastos_fecha_idx on gastos (fecha);
create index gastos_pendientes_idx on gastos (vence) where estado = 'pendiente';

create table movimientos_cuenta (
  id         bigint generated always as identity primary key,
  tipo       text not null check (tipo in ('transferencia', 'ajuste')),
  de_cuenta  bigint references cuentas(id) on delete restrict,   -- transferencia: sale de acá
  a_cuenta   bigint references cuentas(id) on delete restrict,   -- transferencia: entra acá · ajuste: la cuenta
  monto      numeric(14,2) not null,                             -- ajuste: con signo
  fecha      date not null default current_date,
  nota       text,
  usuario_id uuid references perfiles(id) on delete set null,
  check ((tipo = 'transferencia' and de_cuenta is not null and a_cuenta is not null and de_cuenta <> a_cuenta and monto > 0)
      or (tipo = 'ajuste' and a_cuenta is not null))
);

-- ---------------------------------------------------------------------
-- Stock: todo lo que entra y sale queda como movimiento
--   venta: lo que usaron los platos cobrados (receta + merma de limpieza)
--   compra / ingreso: lo que entra · merma: lo que se tira · conteo: diferencia al contar
-- ---------------------------------------------------------------------
create table movimientos_stock (
  id          bigint generated always as identity primary key,
  insumo_id   bigint references insumos(id) on delete cascade,
  producto_id bigint references productos(id) on delete cascade,   -- bebidas que se cuentan por unidad
  tipo        text not null check (tipo in ('venta', 'compra', 'ingreso', 'merma', 'conteo')),
  cantidad    numeric(14,3) not null,      -- con signo: + entra, − sale
  costo_unit  numeric(14,4) not null default 0,
  motivo      text,
  nota        text,
  jornada     date not null,
  hora        timestamptz not null default now(),
  ticket_id   bigint references tickets(id) on delete set null,
  compra_id   bigint references compras(id) on delete set null,
  usuario_id  uuid references perfiles(id) on delete set null,
  check ((insumo_id is null) <> (producto_id is null))
);
create index mov_stock_insumo_idx on movimientos_stock (insumo_id, hora);
create index mov_stock_jornada_idx on movimientos_stock (jornada, tipo);

create table inventarios (
  id         bigint generated always as identity primary key,
  fecha      timestamptz not null default now(),
  completo   boolean not null default true,   -- false: un conteo suelto de un artículo
  usuario_id uuid references perfiles(id) on delete set null,
  nota       text
);
create table inventario_items (
  inventario_id bigint not null references inventarios(id) on delete cascade,
  insumo_id     bigint not null references insumos(id) on delete cascade,
  cantidad      numeric(14,3) not null check (cantidad >= 0),
  sistema       numeric(14,3) not null,          -- lo que decía la app al contar
  primary key (inventario_id, insumo_id)
);

create table rendimientos (
  id         bigint generated always as identity primary key,
  insumo_id  bigint not null references insumos(id) on delete cascade,
  proveedor  text,
  crudo      numeric(14,3) not null check (crudo > 0),
  limpio     numeric(14,3) not null check (limpio > 0 and limpio <= crudo),
  cocido     numeric(14,3) check (cocido is null or (cocido > 0 and cocido <= limpio)),
  nota       text,
  fecha      timestamptz not null default now(),
  usuario_id uuid references perfiles(id) on delete set null
);

-- Memoria de Chichito: qué sugerencias pospuso o no quiere ver cada usuario
create table ayudante_memoria (
  usuario    uuid not null default auth.uid() references perfiles(id) on delete cascade,
  tema       text not null,
  estado     text not null check (estado in ('nunca', 'pospuesta', 'aceptada')),
  hasta      timestamptz,
  actualizado timestamptz not null default now(),
  primary key (usuario, tema)
);

-- ---------------------------------------------------------------------
-- Permisos por filas (RLS)
--   Las funciones van entre paréntesis con select para que se evalúen una vez por consulta.
-- ---------------------------------------------------------------------
create or replace function mi_rol() returns rol_usuario
language sql stable security definer set search_path = public as $$
  select rol from perfiles where id = auth.uid() and activo
$$;
create or replace function es_personal() returns boolean
language sql stable set search_path = public as $$ select mi_rol() is not null $$;
create or replace function es_gestion() returns boolean
language sql stable set search_path = public as $$ select coalesce(mi_rol() in ('admin', 'encargado'), false) $$;
create or replace function es_salon() returns boolean
language sql stable set search_path = public as $$ select coalesce(mi_rol() in ('admin', 'encargado', 'mozo'), false) $$;
create or replace function es_admin() returns boolean
language sql stable set search_path = public as $$ select coalesce(mi_rol() = 'admin', false) $$;

-- Gestión (dueños y encargado): leen y editan todo lo del negocio
do $$
declare t text;
begin
  foreach t in array array['proveedores','insumos','receta_items','cuentas','jornadas','tickets','ticket_items',
                           'compras','gastos','movimientos_cuenta','movimientos_stock','inventarios',
                           'inventario_items','rendimientos']
  loop
    execute format('alter table %I enable row level security', t);
    execute format('create policy %I on %I for all using ((select es_gestion())) with check ((select es_gestion()))', t||'_gestion', t);
  end loop;
end $$;

-- Lo que ve todo el personal (los nombres de la carta y las mesas aparecen en todas las pantallas)
do $$
declare t text;
begin
  foreach t in array array['categorias','productos','mesas','pedidos','pedido_items','llamados','medios_pago']
  loop
    execute format('alter table %I enable row level security', t);
    execute format('create policy %I on %I for select using ((select es_personal()))', t||'_leer', t);
  end loop;
end $$;
-- La carta y los medios de pago los cambia gestión
create policy categorias_gestion  on categorias  for all using ((select es_gestion())) with check ((select es_gestion()));
create policy productos_gestion   on productos   for all using ((select es_gestion())) with check ((select es_gestion()));
create policy medios_gestion      on medios_pago for all using ((select es_gestion())) with check ((select es_gestion()));
create policy mesas_gestion       on mesas       for all using ((select es_gestion())) with check ((select es_gestion()));
-- Abrir mesas, cargar y confirmar pedidos, avanzar comandas, atender llamados y cobrar se hace con las
-- funciones de 0002: así los precios salen siempre de la carta y cada rol hace solo lo suyo.

alter table referencias enable row level security;
create policy referencias_leer    on referencias for select using ((select es_personal()));
create policy referencias_gestion on referencias for all using ((select es_gestion())) with check ((select es_gestion()));

alter table perfiles enable row level security;
create policy perfiles_leer  on perfiles for select using (id = (select auth.uid()) or (select es_gestion()));
create policy perfiles_admin on perfiles for all using ((select es_admin())) with check ((select es_admin()));

alter table parametros enable row level security;
create policy parametros_leer  on parametros for select using ((select es_personal()));
create policy parametros_admin on parametros for all using ((select es_admin())) with check ((select es_admin()));

alter table ayudante_memoria enable row level security;
create policy ayudante_propia on ayudante_memoria for all
  using (usuario = (select auth.uid())) with check (usuario = (select auth.uid()));

-- ---------------------------------------------------------------------
-- Nada es público: lo único que puede usar alguien sin usuario son las tres
-- funciones de la carta por QR (0002). Supabase habilita todo para "anon" por defecto.
-- ---------------------------------------------------------------------
revoke all on all tables in schema public from anon;
revoke all on all sequences in schema public from anon;
alter default privileges in schema public revoke all on tables from anon;
alter default privileges in schema public revoke all on sequences from anon;
alter default privileges in schema public revoke execute on functions from public, anon;

-- Pantallas en vivo (mesas, comandas y llamados se actualizan solos)
alter publication supabase_realtime add table mesas, pedidos, pedido_items, llamados;

-- ---------------------------------------------------------------------
-- Datos de base
-- ---------------------------------------------------------------------
insert into parametros (clave, valor, descripcion) values
  ('nombre_local',    'Última Vuelta', 'Nombre que se ve en la app, la carta y los QR'),
  ('bajada_local',    'El bar de los Seba''s', 'Segunda línea del nombre'),
  ('zona_horaria',    'America/Argentina/Buenos_Aires', 'Para saber a qué jornada corresponde cada venta'),
  ('corte_jornada',   '6', 'Hora en que termina la jornada: lo vendido antes de esta hora cuenta para la noche anterior'),
  ('cobertura_dias',  '3', 'Compras: para cuántos días se compra'),
  ('colchon_pct',     '15', 'Compras: margen extra sobre lo que se espera usar'),
  ('dias_cerrado',    '', 'Días que el local no abre (0 = domingo … 6 = sábado), separados por coma'),
  ('alerta_cocina',   '15,25', 'Minutos para marcar una comanda de cocina en amarillo y en rojo'),
  ('alerta_barra',    '5,10', 'Minutos para marcar una comanda de barra en amarillo y en rojo'),
  ('costo_objetivo',  '35', 'Porcentaje de costo de mercadería sobre el precio a partir del cual un plato se marca caro');

insert into categorias (nombre, estacion, orden) values
  ('Entradas', 'cocina', 1), ('Parrilla', 'cocina', 2), ('Guarniciones', 'cocina', 3), ('Postres', 'cocina', 4),
  ('Tragos', 'barra', 5), ('Cervezas', 'barra', 6), ('Vinos', 'barra', 7), ('Sin alcohol', 'barra', 8);

insert into cuentas (nombre, tipo, orden) values ('Caja', 'Efectivo', 1), ('Banco', 'Banco', 2), ('Mercado Pago', 'Billetera virtual', 3);
insert into medios_pago (nombre, cuenta_id, orden) values
  ('Efectivo',           (select id from cuentas where nombre = 'Caja'), 1),
  ('Débito',             (select id from cuentas where nombre = 'Banco'), 2),
  ('Crédito',            (select id from cuentas where nombre = 'Banco'), 3),
  ('Transferencia / QR', (select id from cuentas where nombre = 'Mercado Pago'), 4);

insert into mesas (numero, zona) select n, 'Salón' from generate_series(1, 12) n;

-- >>> 20261029000002_operacion.sql
-- =====================================================================
-- Última Vuelta · Funciones de la operación
--   Salón: abrir mesa, cargar y confirmar pedidos, comandas, llamados, cobrar.
--   Caja: abrir, gastos con la plata de la caja, cerrar.
--   Stock: compras, mermas, conteos e inventarios, recetas.
--   Plata: pagar deudas, saldos de las cuentas.
-- Cada función revisa el rol de quien la llama. Los precios y costos salen
-- siempre de la base, nunca de lo que manda el navegador.
-- =====================================================================

-- ---------------------------------------------------------------------
-- Utilidades
-- ---------------------------------------------------------------------
create or replace function param(p_clave text, p_defecto text default null) returns text
language sql stable security definer set search_path = public as $$
  select coalesce((select valor from parametros where clave = p_clave), p_defecto)
$$;

create or replace function zona() returns text
language sql stable set search_path = public as $$ select param('zona_horaria', 'America/Argentina/Buenos_Aires') $$;

-- La jornada de un momento: lo vendido antes de la hora de corte cuenta para la noche anterior
create or replace function jornada_de(p_ts timestamptz) returns date
language sql stable set search_path = public as $$
  select ((p_ts at time zone zona()) - make_interval(hours => coalesce(nullif(param('corte_jornada'), '')::int, 6)))::date
$$;
create or replace function jornada_actual() returns date
language sql stable set search_path = public as $$ select jornada_de(now()) $$;
create or replace function hoy_local() returns date
language sql stable set search_path = public as $$ select (now() at time zone zona())::date $$;

-- La jornada a la que va lo que se cobra ahora: la actual, salvo que su caja ya esté cerrada.
-- Entonces pasa a la siguiente (y así, si esa también se abrió y cerró antes de tiempo).
create or replace function jornada_caja() returns date
language plpgsql stable security definer set search_path = public as $$
declare v_j date := jornada_actual();
begin
  for i in 1..7 loop
    exit when not exists (select 1 from jornadas where fecha = v_j and cerrada_en is not null);
    v_j := v_j + 1;
  end loop;
  return v_j;
end $$;

-- Cantidad a comprar para tener p_limpio después de limpiar (merma de limpieza)
create or replace function bruto(p_limpio numeric, p_merma numeric) returns numeric
language sql immutable as $$ select p_limpio / (1 - least(coalesce(p_merma, 0), 90) / 100.0) $$;

-- Cantidad a comprar para una porción: si la receta está en cocido, primero se pasa a limpio (÷ rinde de cocción)
-- y después se suma la merma de limpieza
create or replace function crudo(p_cant numeric, p_cocido boolean, p_merma numeric, p_rinde numeric) returns numeric
language sql immutable as $$
  select bruto(case when p_cocido then p_cant / greatest(coalesce(p_rinde, 1), 0.01) else p_cant end, p_merma)
$$;

-- Costo de una porción según la receta y el último precio de cada artículo
create or replace function costo_receta(p_producto bigint) returns numeric
language sql stable set search_path = public as $$
  select coalesce(sum(crudo(r.cantidad, r.cocido, i.merma_pct, i.rinde_coccion) * i.costo), 0)
  from receta_items r join insumos i on i.id = r.insumo_id where r.producto_id = p_producto
$$;

create or replace function exigir(p_ok boolean, p_mensaje text) returns void
language plpgsql as $$ begin if not coalesce(p_ok, false) then raise exception '%', p_mensaje using errcode = 'P0001'; end if; end $$;

-- ---------------------------------------------------------------------
-- Salón
-- ---------------------------------------------------------------------
create or replace function abrir_mesa(p_mesa bigint, p_comensales int default null) returns void
language plpgsql security definer set search_path = public as $$
declare m mesas;
begin
  perform exigir(es_salon(), 'Tu usuario no puede abrir mesas.');
  select * into m from mesas where id = p_mesa for update;
  perform exigir(found, 'La mesa no existe.');
  perform exigir(m.estado = 'libre', format('La mesa %s ya está abierta.', m.numero));
  update mesas set estado = 'ocupada', abierta = now(), comensales = nullif(p_comensales, 0), mozo_id = auth.uid() where id = p_mesa;
end $$;

-- Valida los ítems que manda el navegador y devuelve los que se pueden cargar, con precio y estación de la carta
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
    perform exigir((x->>'cantidad')::int between 1 and 30, 'Cantidad no válida.');
    n := n + (x->>'cantidad')::int;
    producto_id := p.id; nombre := p.nombre; cantidad := (x->>'cantidad')::int; precio := p.precio; estacion := p.estacion;
    nota := nullif(left(trim(coalesce(x->>'nota', '')), 140), '');
    return next;
  end loop;
  perform exigir(n <= 60, 'El pedido tiene demasiadas unidades.');
end $$;

create or replace function crear_pedido(p_mesa bigint, p_items jsonb, p_origen text, p_confirmado boolean) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_id bigint;
begin
  insert into pedidos (mesa_id, origen, confirmado, confirmado_en, mozo_id)
  values (p_mesa, p_origen, p_confirmado, case when p_confirmado then now() end, case when p_confirmado then auth.uid() end)
  returning id into v_id;
  insert into pedido_items (pedido_id, producto_id, nombre, cantidad, precio, estacion, nota)
  select v_id, v.producto_id, v.nombre, v.cantidad, v.precio, v.estacion, v.nota from items_validos(p_items) v;
  update pedidos set
    est_cocina = case when exists (select 1 from pedido_items where pedido_id = v_id and estacion = 'cocina') then 'pendiente'::estado_comanda end,
    est_barra  = case when exists (select 1 from pedido_items where pedido_id = v_id and estacion = 'barra')  then 'pendiente'::estado_comanda end
  where id = v_id;
  return v_id;
end $$;

-- El mozo carga una comanda. Si la mesa estaba libre, la abre.
create or replace function cargar_pedido(p_mesa bigint, p_items jsonb) returns bigint
language plpgsql security definer set search_path = public as $$
declare m mesas;
begin
  perform exigir(es_salon(), 'Tu usuario no puede cargar pedidos.');
  select * into m from mesas where id = p_mesa for update;
  perform exigir(found and m.activa, 'La mesa no existe.');
  if m.estado = 'libre' then
    update mesas set estado = 'ocupada', abierta = now(), mozo_id = auth.uid() where id = p_mesa;
  end if;
  return crear_pedido(p_mesa, p_items, 'mozo', true);
end $$;

-- Un pedido que hizo el cliente por QR: el mozo lo confirma y recién ahí va a parrilla y barra
create or replace function confirmar_pedido(p_pedido bigint) returns void
language plpgsql security definer set search_path = public as $$
declare p pedidos;
begin
  perform exigir(es_salon(), 'Tu usuario no puede confirmar pedidos.');
  select * into p from pedidos where id = p_pedido for update;
  perform exigir(found and p.ticket_id is null, 'El pedido ya no existe.');
  perform exigir(not p.confirmado, 'El pedido ya estaba confirmado.');
  update pedidos set confirmado = true, confirmado_en = now(), creado = now(), mozo_id = auth.uid() where id = p_pedido;
  update mesas set estado = 'ocupada', abierta = coalesce(abierta, now()), mozo_id = coalesce(mozo_id, auth.uid())
  where id = p.mesa_id and estado = 'libre';
end $$;

-- Rechazar un pedido del QR o anular uno que todavía no empezaron a preparar
create or replace function anular_pedido(p_pedido bigint) returns void
language plpgsql security definer set search_path = public as $$
declare p pedidos;
begin
  perform exigir(es_salon(), 'Tu usuario no puede anular pedidos.');
  select * into p from pedidos where id = p_pedido for update;
  perform exigir(found and p.ticket_id is null, 'El pedido ya no existe.');
  perform exigir(not p.confirmado or es_gestion()
                 or (coalesce(p.est_cocina, 'pendiente') = 'pendiente' and coalesce(p.est_barra, 'pendiente') = 'pendiente'),
                 'Ya lo están preparando: pedile a un encargado que lo anule.');
  delete from pedidos where id = p_pedido;
end $$;

-- Parrilla y barra avanzan sus comandas; el mozo marca lo entregado
create or replace function avanzar_comanda(p_pedido bigint, p_estacion estacion, p_estado estado_comanda) returns void
language plpgsql security definer set search_path = public as $$
declare v_rol rol_usuario := mi_rol();
begin
  perform exigir(v_rol in ('admin', 'encargado', 'mozo') or v_rol::text = p_estacion::text, 'Esta comanda es de otra estación.');
  if p_estacion = 'cocina' then
    update pedidos set est_cocina = p_estado, t_cocina_listo = case when p_estado = 'listo' then now() else t_cocina_listo end
    where id = p_pedido and confirmado and ticket_id is null and est_cocina is not null;
  else
    update pedidos set est_barra = p_estado, t_barra_listo = case when p_estado = 'listo' then now() else t_barra_listo end
    where id = p_pedido and confirmado and ticket_id is null and est_barra is not null;
  end if;
  perform exigir(found, 'La comanda ya no existe.');
end $$;

-- El mozo retiró lo que estaba listo (de parrilla, de barra o de las dos)
create or replace function entregar_pedido(p_pedido bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform exigir(es_salon(), 'Tu usuario no puede marcar entregas.');
  update pedidos set
    est_cocina = case when est_cocina = 'listo' then 'entregado' else est_cocina end,
    est_barra  = case when est_barra  = 'listo' then 'entregado' else est_barra  end
  where id = p_pedido and ticket_id is null;
end $$;

create or replace function pedir_cuenta(p_mesa bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform exigir(es_salon(), 'Tu usuario no puede cambiar mesas.');
  update mesas set estado = 'cuenta' where id = p_mesa and estado <> 'libre';
  delete from llamados where mesa_id = p_mesa;
end $$;

create or replace function atender_llamado(p_mesa bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform exigir(es_salon(), 'Tu usuario no puede atender mesas.');
  delete from llamados where mesa_id = p_mesa;
end $$;

-- Cerrar una mesa sin cobrar (se abrió por error o se fueron sin consumir)
create or replace function liberar_mesa(p_mesa bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform exigir(es_salon(), 'Tu usuario no puede cambiar mesas.');
  perform exigir(not exists (select 1 from pedidos where mesa_id = p_mesa and ticket_id is null and confirmado),
                 'La mesa tiene pedidos: cobrala o anulá los pedidos primero.');
  delete from pedidos where mesa_id = p_mesa and ticket_id is null;
  delete from llamados where mesa_id = p_mesa;
  update mesas set estado = 'libre', abierta = null, comensales = null, mozo_id = null where id = p_mesa;
end $$;

-- Pasar todo de una mesa a otra que esté libre
create or replace function mover_mesa(p_desde bigint, p_hacia bigint) returns void
language plpgsql security definer set search_path = public as $$
declare a mesas; b mesas;
begin
  perform exigir(es_salon(), 'Tu usuario no puede cambiar mesas.');
  select * into a from mesas where id = p_desde for update;
  select * into b from mesas where id = p_hacia for update;
  perform exigir(a.id is not null and b.id is not null and b.activa, 'La mesa no existe.');
  perform exigir(b.estado = 'libre' and not exists (select 1 from pedidos where mesa_id = p_hacia and ticket_id is null),
                 format('La mesa %s no está libre.', b.numero));
  update pedidos set mesa_id = p_hacia where mesa_id = p_desde and ticket_id is null;
  update mesas set estado = a.estado, abierta = a.abierta, comensales = a.comensales, mozo_id = a.mozo_id where id = p_hacia;
  update mesas set estado = 'libre', abierta = null, comensales = null, mozo_id = null where id = p_desde;
  delete from llamados where mesa_id = p_desde;
end $$;

-- ---------------------------------------------------------------------
-- Cobrar: ticket, costo de mercadería, descuento de stock y mesa libre, todo junto
-- ---------------------------------------------------------------------
create or replace function cobrar_mesa(p_mesa bigint, p_medio text, p_descuento numeric default 0) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  m mesas; v_t bigint; v_sub numeric; v_tot numeric; v_j date := jornada_caja(); r record;
begin
  perform exigir(es_salon(), 'Tu usuario no puede cobrar.');
  select * into m from mesas where id = p_mesa for update;
  perform exigir(found, 'La mesa no existe.');
  perform exigir(exists (select 1 from medios_pago where nombre = p_medio and activo), 'Elegí un medio de pago.');
  p_descuento := coalesce(p_descuento, 0);
  perform exigir(p_descuento between 0 and 100, 'El descuento tiene que estar entre 0 y 100 %.');

  select sum(i.cantidad * i.precio) into v_sub
  from pedido_items i join pedidos p on p.id = i.pedido_id
  where p.mesa_id = p_mesa and p.ticket_id is null and p.confirmado;
  perform exigir(v_sub is not null, format('La mesa %s no tiene nada para cobrar.', m.numero));
  v_tot := round(v_sub * (1 - p_descuento / 100), 2);

  insert into tickets (jornada, mesa_numero, mesa_abierta, comensales, mozo_id, mozo_nombre, subtotal, descuento_pct, total, medio, cobrado_por,
                       min_cocina, min_barra)
  select v_j, m.numero, m.abierta, m.comensales, m.mozo_id, (select nombre from perfiles where id = m.mozo_id), v_sub, p_descuento, v_tot, p_medio, auth.uid(),
         coalesce(array_agg(round(extract(epoch from p.t_cocina_listo - p.creado) / 60)::int) filter (where p.t_cocina_listo is not null), '{}'),
         coalesce(array_agg(round(extract(epoch from p.t_barra_listo  - p.creado) / 60)::int) filter (where p.t_barra_listo  is not null), '{}')
  from pedidos p where p.mesa_id = p_mesa and p.ticket_id is null and p.confirmado
  returning id into v_t;

  insert into ticket_items (ticket_id, producto_id, nombre, categoria, cantidad, precio, costo_unit)
  select v_t, i.producto_id, i.nombre, c.nombre, sum(i.cantidad), i.precio, coalesce(costo_receta(i.producto_id), 0)
  from pedido_items i join pedidos p on p.id = i.pedido_id
  left join productos pr on pr.id = i.producto_id left join categorias c on c.id = pr.categoria_id
  where p.mesa_id = p_mesa and p.ticket_id is null and p.confirmado
  group by i.producto_id, i.nombre, c.nombre, i.precio;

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
  delete from llamados where mesa_id = p_mesa;
  update mesas set estado = 'libre', abierta = null, comensales = null, mozo_id = null where id = p_mesa;

  return jsonb_build_object('id', v_t, 'total', v_tot, 'subtotal', v_sub, 'medio', p_medio, 'mesa', m.numero);
end $$;

-- ---------------------------------------------------------------------
-- Caja del día
-- ---------------------------------------------------------------------
create or replace function cuenta_efectivo() returns bigint
language sql stable set search_path = public as $$
  select coalesce((select cuenta_id from medios_pago where nombre = 'Efectivo'),
                  (select id from cuentas where tipo = 'Efectivo' and activa order by orden limit 1))
$$;

create or replace function abrir_caja(p_monto numeric) returns void
language plpgsql security definer set search_path = public as $$
declare v_j date := jornada_caja();
begin
  perform exigir(es_gestion(), 'Solo dueños y encargados abren la caja.');
  perform exigir(coalesce(p_monto, -1) >= 0, 'Cargá el efectivo inicial (puede ser 0).');
  perform exigir(not exists (select 1 from jornadas where fecha = v_j and apertura is not null), 'La caja de hoy ya está abierta.');
  insert into jornadas (fecha, apertura, abierta_en, abierta_por) values (v_j, p_monto, now(), auth.uid())
  on conflict (fecha) do update set apertura = excluded.apertura, abierta_en = excluded.abierta_en, abierta_por = excluded.abierta_por;
end $$;

create or replace function registrar_gasto_caja(p_concepto text, p_monto numeric) returns void
language plpgsql security definer set search_path = public as $$
declare v_j date := jornada_caja(); v_c bigint := cuenta_efectivo();
begin
  perform exigir(es_gestion(), 'Solo dueños y encargados sacan plata de la caja.');
  perform exigir(length(trim(coalesce(p_concepto, ''))) > 0 and coalesce(p_monto, 0) > 0, 'Completá concepto y monto.');
  perform exigir(v_c is not null, 'Falta una cuenta de efectivo (Administración → Cuentas).');
  insert into gastos (fecha, concepto, categoria, monto, estado, cuenta_id, pagado_el, origen, jornada, usuario_id)
  values (hoy_local(), trim(p_concepto), 'Caja chica', p_monto, 'pagado', v_c, hoy_local(), 'caja', v_j, auth.uid());
end $$;

-- Lo que debería haber en la caja: inicial + ventas en efectivo − gastos pagados con la caja
create or replace function efectivo_esperado(p_jornada date) returns numeric
language sql stable security definer set search_path = public as $$
  select coalesce((select apertura from jornadas where fecha = p_jornada), 0)
       + coalesce((select sum(t.total) from tickets t join medios_pago mp on mp.nombre = t.medio
                   join cuentas c on c.id = mp.cuenta_id where t.jornada = p_jornada and c.tipo = 'Efectivo'), 0)
       - coalesce((select sum(monto) from gastos where jornada = p_jornada and origen = 'caja'), 0)
$$;

create or replace function cerrar_caja(p_contado numeric) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_j date := jornada_caja(); v_e numeric;
begin
  perform exigir(es_gestion(), 'Solo dueños y encargados cierran la caja.');
  perform exigir(coalesce(p_contado, -1) >= 0, 'Cargá el efectivo contado.');
  perform exigir(exists (select 1 from jornadas where fecha = v_j and apertura is not null), 'La caja de hoy no está abierta.');
  v_e := efectivo_esperado(v_j);
  update jornadas set cierre_contado = p_contado, cierre_esperado = v_e, cerrada_en = now(), cerrada_por = auth.uid() where fecha = v_j;
  return jsonb_build_object('contado', p_contado, 'esperado', v_e, 'diferencia', p_contado - v_e);
end $$;

-- ---------------------------------------------------------------------
-- Stock
-- ---------------------------------------------------------------------
-- Una compra (una factura o lo que llegó de un artículo): suma stock, actualiza el costo y deja el gasto
-- p_items: [{insumo_id, cantidad, total, vence}] · p_pago: 'pendiente' o el id de la cuenta con que se pagó
create or replace function registrar_compra(p_items jsonb, p_proveedor bigint default null, p_numero text default null,
                                            p_fecha date default null, p_pago text default 'pendiente',
                                            p_proveedor_nuevo text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_prov bigint := p_proveedor; v_fecha date := coalesce(p_fecha, hoy_local()); v_c bigint; v_tot numeric := 0;
  x jsonb; i insumos; v_cant numeric; v_monto numeric; v_cu numeric; v_plazo int; v_nombre text; v_n int := 0; v_cuenta bigint;
begin
  perform exigir(es_gestion(), 'Solo dueños y encargados cargan compras.');
  perform exigir(jsonb_typeof(p_items) = 'array' and jsonb_array_length(p_items) between 1 and 80, 'La compra no tiene artículos.');
  if v_prov is null and length(trim(coalesce(p_proveedor_nuevo, ''))) > 0 then
    insert into proveedores (nombre) values (trim(p_proveedor_nuevo))
    on conflict (nombre) do update set nombre = excluded.nombre returning id into v_prov;
  end if;
  if p_pago is not null and p_pago <> 'pendiente' then
    v_cuenta := p_pago::bigint;
    perform exigir(exists (select 1 from cuentas where id = v_cuenta), 'La cuenta no existe.');
  end if;

  insert into compras (proveedor_id, numero, fecha, usuario_id) values (v_prov, nullif(trim(p_numero), ''), v_fecha, auth.uid()) returning id into v_c;
  for x in select * from jsonb_array_elements(p_items) loop
    select * into i from insumos where id = (x->>'insumo_id')::bigint for update;
    perform exigir(found, 'Uno de los artículos no existe.');
    v_cant := (x->>'cantidad')::numeric; v_monto := coalesce(nullif(x->>'total', '')::numeric, 0);
    perform exigir(v_cant > 0 and v_monto >= 0, format('Revisá cantidad y precio de %s.', i.nombre));
    v_cu := case when v_monto > 0 then v_monto / v_cant else i.costo end;
    insert into movimientos_stock (insumo_id, tipo, cantidad, costo_unit, jornada, compra_id, usuario_id)
    values (i.id, 'compra', v_cant, round(v_cu, 4), jornada_actual(), v_c, auth.uid());
    update insumos set cantidad = cantidad + v_cant, costo = round(v_cu, 4),
      vence = coalesce(nullif(x->>'vence', '')::date, case when cantidad <= 0 then null else vence end),
      proveedor_id = coalesce(proveedor_id, v_prov)
    where id = i.id;
    v_tot := v_tot + case when v_monto > 0 then v_monto else v_cant * i.costo end;
    v_n := v_n + 1; v_nombre := i.nombre;
  end loop;
  update compras set total = round(v_tot, 2) where id = v_c;

  if v_tot > 0 then
    select plazo_dias into v_plazo from proveedores where id = v_prov;
    insert into gastos (fecha, concepto, categoria, monto, proveedor_id, estado, cuenta_id, pagado_el, vence, origen, compra_id, usuario_id)
    values (v_fecha,
            case when nullif(trim(p_numero), '') is not null then 'Factura ' || trim(p_numero)
                 when v_n = 1 then 'Compra: ' || v_nombre else format('Compra de %s artículos', v_n) end,
            'Mercadería', round(v_tot, 2), v_prov,
            case when v_cuenta is null then 'pendiente' else 'pagado' end, v_cuenta,
            case when v_cuenta is null then null else v_fecha end,
            case when v_cuenta is null then v_fecha + coalesce(v_plazo, 0) end, 'compra', v_c, auth.uid());
  end if;
  return jsonb_build_object('compra', v_c, 'total', round(v_tot, 2), 'articulos', v_n, 'proveedor', v_prov);
end $$;

create or replace function registrar_merma(p_insumo bigint, p_cantidad numeric, p_motivo text, p_nota text default null) returns void
language plpgsql security definer set search_path = public as $$
declare i insumos;
begin
  perform exigir(es_gestion(), 'Solo dueños y encargados registran mermas.');
  perform exigir(coalesce(p_cantidad, 0) > 0, 'Cargá la cantidad que se tiró.');
  select * into i from insumos where id = p_insumo for update;
  perform exigir(found, 'El artículo no existe.');
  insert into movimientos_stock (insumo_id, tipo, cantidad, costo_unit, motivo, nota, jornada, usuario_id)
  values (p_insumo, 'merma', -p_cantidad, i.costo, coalesce(nullif(trim(p_motivo), ''), 'Otro'), nullif(trim(p_nota), ''), jornada_actual(), auth.uid());
  update insumos set cantidad = greatest(0, cantidad - p_cantidad) where id = p_insumo;
end $$;

-- Inventario: lo contado pasa a ser lo que hay; las diferencias quedan como movimiento de conteo
-- p_items: [{insumo_id, cantidad}] · p_completo = false para un conteo suelto de un artículo
create or replace function guardar_inventario(p_items jsonb, p_completo boolean default true, p_nota text default null) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_id bigint; x jsonb; i insumos; v_c numeric;
begin
  perform exigir(es_gestion(), 'Solo dueños y encargados cargan inventarios.');
  perform exigir(jsonb_typeof(p_items) = 'array' and jsonb_array_length(p_items) > 0, 'Cargá al menos un artículo contado.');
  insert into inventarios (completo, usuario_id, nota) values (coalesce(p_completo, true), auth.uid(), nullif(trim(p_nota), '')) returning id into v_id;
  for x in select * from jsonb_array_elements(p_items) loop
    select * into i from insumos where id = (x->>'insumo_id')::bigint for update;
    perform exigir(found, 'Uno de los artículos no existe.');
    v_c := (x->>'cantidad')::numeric;
    perform exigir(v_c >= 0, format('La cantidad de %s no puede ser negativa.', i.nombre));
    insert into inventario_items (inventario_id, insumo_id, cantidad, sistema) values (v_id, i.id, v_c, i.cantidad);
    if v_c <> i.cantidad then
      insert into movimientos_stock (insumo_id, tipo, cantidad, costo_unit, motivo, jornada, usuario_id)
      values (i.id, 'conteo', v_c - i.cantidad, i.costo, 'Diferencia de conteo', jornada_actual(), auth.uid());
      update insumos set cantidad = v_c where id = i.id;
    end if;
  end loop;
  return v_id;
end $$;

-- Bebidas por unidad: lo que entra y los ajustes a mano
create or replace function mover_stock_producto(p_producto bigint, p_cantidad numeric, p_tipo text default 'ingreso') returns void
language plpgsql security definer set search_path = public as $$
begin
  perform exigir(es_gestion(), 'Solo dueños y encargados ajustan el stock.');
  perform exigir(p_tipo in ('ingreso', 'conteo') and coalesce(p_cantidad, 0) <> 0, 'Movimiento no válido.');
  update productos set stock = greatest(0, stock + p_cantidad) where id = p_producto and controla_stock;
  perform exigir(found, 'Ese producto no controla stock por unidad.');
  insert into movimientos_stock (producto_id, tipo, cantidad, jornada, usuario_id) values (p_producto, p_tipo, p_cantidad, jornada_actual(), auth.uid());
end $$;

-- Reemplaza la receta completa de un plato. p_items: [{insumo_id, cantidad}]
create or replace function guardar_receta(p_producto bigint, p_items jsonb) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform exigir(es_gestion(), 'Solo dueños y encargados cambian recetas.');
  perform exigir(exists (select 1 from productos where id = p_producto), 'El plato no existe.');
  delete from receta_items where producto_id = p_producto;
  insert into receta_items (producto_id, insumo_id, cantidad, cocido)
  select p_producto, (x->>'insumo_id')::bigint, sum((x->>'cantidad')::numeric), bool_or(coalesce((x->>'cocido')::boolean, false))
  from jsonb_array_elements(coalesce(p_items, '[]'::jsonb)) x
  where (x->>'cantidad')::numeric > 0 group by 2;
end $$;

-- ---------------------------------------------------------------------
-- Plata
-- ---------------------------------------------------------------------
create or replace function pagar_gasto(p_gasto bigint, p_cuenta bigint, p_fecha date default null) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform exigir(es_gestion(), 'Solo dueños y encargados registran pagos.');
  perform exigir(exists (select 1 from cuentas where id = p_cuenta), 'Elegí de qué cuenta sale la plata.');
  update gastos set estado = 'pagado', cuenta_id = p_cuenta, pagado_el = coalesce(p_fecha, hoy_local())
  where id = p_gasto and estado = 'pendiente';
  perform exigir(found, 'Ese gasto ya estaba pagado.');
end $$;

-- Saldo de una cuenta: inicial + ventas cobradas con sus medios − gastos pagados desde ella ± transferencias y ajustes
create or replace function saldo_cuenta(p_cuenta bigint, p_hasta date default null) returns numeric
language sql stable security definer set search_path = public as $$
  with c as (select * from cuentas where id = p_cuenta), h as (select coalesce(p_hasta, '9999-12-31'::date) d)
  select (select saldo_inicial from c)
    + coalesce((select sum(t.total) from tickets t join medios_pago mp on mp.nombre = t.medio
                where mp.cuenta_id = p_cuenta and t.jornada >= (select desde from c) and t.jornada <= (select d from h)), 0)
    - coalesce((select sum(monto) from gastos where cuenta_id = p_cuenta and estado = 'pagado'
                and pagado_el >= (select desde from c) and pagado_el <= (select d from h)), 0)
    + coalesce((select sum(case when a_cuenta = p_cuenta then monto else -monto end) from movimientos_cuenta
                where (a_cuenta = p_cuenta or (tipo = 'transferencia' and de_cuenta = p_cuenta))
                and fecha >= (select desde from c) and fecha <= (select d from h)), 0)
$$;

create or replace function saldos_cuentas() returns table (id bigint, nombre text, tipo text, saldo numeric)
language sql stable security definer set search_path = public as $$
  select c.id, c.nombre, c.tipo, saldo_cuenta(c.id) from cuentas c where es_gestion() and c.activa order by c.orden, c.nombre
$$;

-- >>> 20261029000003_tableros.sql
-- =====================================================================
-- Última Vuelta · Tableros, previsión de compras y control de stock
-- Todas devuelven jsonb listo para la pantalla y son solo para gestión.
-- Filtros (p_f): categoria, producto, mozo, medio, dow (0 = domingo), insumo, proveedor, gcat, cuenta.
-- =====================================================================

-- Tickets del período con los filtros de la pantalla. Si se filtra por plato, categoría, artículo
-- o proveedor, el total de cada ticket pasa a ser solo lo de esos ítems (con su descuento).
create or replace function tickets_filtrados(p_desde date, p_hasta date, p_f jsonb default '{}')
returns table (id bigint, jornada date, hora timestamptz, total numeric, comensales int, mozo_id uuid, mozo_nombre text,
               medio text, mesa_abierta timestamptz, min_cocina int[], min_barra int[], unidades bigint, costo numeric)
language sql stable security definer set search_path = public as $$
  with t as (
    select * from tickets t
    where t.jornada between p_desde and p_hasta
      and (p_f->>'mozo' is null or coalesce(t.mozo_id::text, 'sin') = p_f->>'mozo')
      and (p_f->>'medio' is null or t.medio = p_f->>'medio')
      and (p_f->>'dow' is null or extract(dow from t.jornada)::int = (p_f->>'dow')::int)
  ), it as (
    select ti.* from ticket_items ti join t on t.id = ti.ticket_id
    where (p_f->>'categoria' is null or ti.categoria = p_f->>'categoria')
      and (p_f->>'producto' is null or ti.producto_id = (p_f->>'producto')::bigint)
      and (p_f->>'insumo' is null or exists (select 1 from receta_items r where r.producto_id = ti.producto_id and r.insumo_id = (p_f->>'insumo')::bigint))
      and (p_f->>'proveedor' is null or exists (select 1 from receta_items r join insumos i on i.id = r.insumo_id
                                                where r.producto_id = ti.producto_id and i.proveedor_id = (p_f->>'proveedor')::bigint))
  ), filtra_items as (
    select (p_f ?| array['categoria', 'producto', 'insumo', 'proveedor']) si
  )
  select t.id, t.jornada, t.hora,
         case when (select si from filtra_items) then round(sum(it.cantidad * it.precio) * (1 - t.descuento_pct / 100), 2) else t.total end,
         t.comensales, t.mozo_id, t.mozo_nombre, t.medio, t.mesa_abierta, t.min_cocina, t.min_barra,
         sum(it.cantidad), sum(it.cantidad * it.costo_unit)
  from t join it on it.ticket_id = t.id
  group by t.id, t.jornada, t.hora, t.total, t.descuento_pct, t.comensales, t.mozo_id, t.mozo_nombre, t.medio, t.mesa_abierta, t.min_cocina, t.min_barra
$$;

create or replace function hora_local(p_ts timestamptz) returns int
language sql stable set search_path = public as $$ select extract(hour from p_ts at time zone zona())::int $$;

-- Serie de ventas: por hora (un día), por día (hasta 62), por semana (hasta 200) o por mes
create or replace function serie_ventas(p_desde date, p_hasta date, p_f jsonb) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare n int := p_hasta - p_desde + 1; v_corte int := coalesce(nullif(param('corte_jornada'), '')::int, 6);
begin
  if n = 1 then
    return jsonb_build_object('titulo', 'Ventas por hora', 'puntos', coalesce((
      with h as (select hora_local(hora) hh, sum(total) v from tickets_filtrados(p_desde, p_hasta, p_f) group by 1),
           r as (select min((hh - v_corte + 24) % 24) a, max((hh - v_corte + 24) % 24) b from h)
      select jsonb_agg(jsonb_build_object('l', lpad(((x + v_corte) % 24)::text, 2, '0') || 'h', 'v', coalesce(h.v, 0)) order by x)
      from r, generate_series(r.a, r.b) x left join h on (h.hh - v_corte + 24) % 24 = x), '[]'));
  elsif n <= 62 then
    return jsonb_build_object('titulo', 'Ventas por día', 'puntos', coalesce((
      with d as (select jornada, sum(total) v from tickets_filtrados(p_desde, p_hasta, p_f) group by 1)
      select jsonb_agg(jsonb_build_object('l', to_char(g, 'DD/MM'), 'v', coalesce(d.v, 0)) order by g)
      from generate_series(p_desde, p_hasta, interval '1 day') g left join d on d.jornada = g::date), '[]'));
  elsif n <= 200 then
    return jsonb_build_object('titulo', 'Ventas por semana', 'puntos', coalesce((
      with d as (select (jornada - p_desde) / 7 k, sum(total) v from tickets_filtrados(p_desde, p_hasta, p_f) group by 1)
      select jsonb_agg(jsonb_build_object('l', to_char(p_desde + k * 7, 'DD/MM'), 'v', coalesce(d.v, 0)) order by k)
      from generate_series(0, (n - 1) / 7) k left join d using (k)), '[]'));
  else
    return jsonb_build_object('titulo', 'Ventas por mes', 'puntos', coalesce((
      with d as (select date_trunc('month', jornada) m, sum(total) v from tickets_filtrados(p_desde, p_hasta, p_f) group by 1)
      select jsonb_agg(jsonb_build_object('l', to_char(g, 'MM/YY'), 'v', coalesce(d.v, 0)) order by g)
      from generate_series(date_trunc('month', p_desde), date_trunc('month', p_hasta), interval '1 month') g left join d on d.m = g), '[]'));
  end if;
end $$;

-- ---------------------------------------------------------------------
-- Ventas y servicio
-- ---------------------------------------------------------------------
create or replace function tablero_ventas(p_desde date, p_hasta date, p_f jsonb default '{}', p_comparar boolean default true) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare n int := p_hasta - p_desde + 1; pd date := p_desde - n; ph date := p_desde - 1; r jsonb;
begin
  perform exigir(es_gestion(), 'Los tableros son para dueños y encargados.');
  p_f := jsonb_strip_nulls(coalesce(p_f, '{}'));
  with t as (select * from tickets_filtrados(p_desde, p_hasta, p_f)),
       tp as (select * from tickets_filtrados(pd, ph, p_f) where p_comparar),
       it as (select ti.*, t.jornada, t.hora from ticket_items ti join t on t.id = ti.ticket_id
              where (p_f->>'categoria' is null or ti.categoria = p_f->>'categoria')
                and (p_f->>'producto' is null or ti.producto_id = (p_f->>'producto')::bigint)
                and (p_f->>'insumo' is null or exists (select 1 from receta_items x where x.producto_id = ti.producto_id and x.insumo_id = (p_f->>'insumo')::bigint))
                and (p_f->>'proveedor' is null or exists (select 1 from receta_items x join insumos i on i.id = x.insumo_id where x.producto_id = ti.producto_id and i.proveedor_id = (p_f->>'proveedor')::bigint))),
       itp as (select ti.nombre, sum(ti.cantidad) q from ticket_items ti join tp on tp.id = ti.ticket_id
              where (p_f->>'categoria' is null or ti.categoria = p_f->>'categoria')
                and (p_f->>'producto' is null or ti.producto_id = (p_f->>'producto')::bigint) group by 1),
       mc as (select unnest(min_cocina) x from t), mb as (select unnest(min_barra) x from t)
  select jsonb_build_object(
    'kpi', (select jsonb_build_object(
        'ventas', coalesce(sum(total), 0), 'unidades', coalesce(sum(unidades), 0), 'mesas', count(*),
        'ticket_prom', case when count(*) > 0 then round(sum(total) / count(*)) end,
        'cubiertos', coalesce(sum(comensales), 0),
        'por_cubierto', case when sum(comensales) > 0 then round(sum(total) filter (where comensales > 0) / sum(comensales)) end,
        'permanencia', round(avg(extract(epoch from hora - mesa_abierta) / 60) filter (where mesa_abierta is not null and hora - mesa_abierta < interval '10 hours')),
        'cocina_prom', (select round(avg(x)) from mc), 'cocina_tarde', (select round(100.0 * count(*) filter (where x > split_part(param('alerta_cocina', '15,25'), ',', 2)::int) / nullif(count(*), 0)) from mc),
        'barra_prom',  (select round(avg(x)) from mb), 'barra_tarde',  (select round(100.0 * count(*) filter (where x > split_part(param('alerta_barra', '5,10'), ',', 2)::int) / nullif(count(*), 0)) from mb))
      from t),
    'prev', case when p_comparar then (select jsonb_build_object(
        'ventas', coalesce(sum(total), 0), 'unidades', coalesce(sum(unidades), 0), 'mesas', count(*),
        'ticket_prom', case when count(*) > 0 then round(sum(total) / count(*)) end,
        'por_cubierto', case when sum(comensales) > 0 then round(sum(total) filter (where comensales > 0) / sum(comensales)) end) from tp) end,
    'serie', serie_ventas(p_desde, p_hasta, p_f),
    'calor', (select coalesce(jsonb_agg(jsonb_build_object('dow', d, 'h', h, 'v', v)), '[]') from
               (select extract(dow from jornada)::int d, hora_local(hora) h, sum(total) v from t group by 1, 2) z),
    'por_dia', (select coalesce(jsonb_agg(jsonb_build_object('dow', d, 'v', round(v / dias))), '[]') from
               (select extract(dow from jornada)::int d, sum(total) v, count(distinct jornada) dias from t group by 1) z),
    'mozos', (select coalesce(jsonb_agg(jsonb_build_object('id', mozo_id, 'nombre', coalesce(nombre, 'Sin mozo'), 'mesas', nm, 'vendido', v, 'cubiertos', c) order by v desc), '[]') from
               (select mozo_id, max(mozo_nombre) nombre, count(*) nm, sum(total) v, sum(comensales) c from t group by mozo_id) z),
    'productos', (select coalesce(jsonb_agg(jsonb_build_object('nombre', nombre, 'categoria', categoria, 'unidades', q, 'vendido', v,
                   'antes', (select q from itp where itp.nombre = z.nombre)) order by v desc), '[]') from
               (select nombre, max(categoria) categoria, sum(cantidad) q, sum(cantidad * precio) v from it group by nombre limit 60) z),
    'categorias', (select coalesce(jsonb_agg(jsonb_build_object('nombre', c, 'v', v) order by v desc), '[]') from
               (select coalesce(categoria, 'Otros') c, sum(cantidad * precio) v from it group by 1) z),
    'medios', (select coalesce(jsonb_agg(jsonb_build_object('nombre', medio, 'v', v) order by v desc), '[]') from
               (select medio, sum(total) v from t group by 1) z)
  ) into r;
  return r;
end $$;

-- ---------------------------------------------------------------------
-- Costos y desperdicio
-- ---------------------------------------------------------------------
create or replace function insumo_pasa(p_insumo bigint, p_f jsonb) returns boolean
language sql stable set search_path = public as $$
  select (p_f->>'insumo' is null or p_insumo = (p_f->>'insumo')::bigint)
     and (p_f->>'proveedor' is null or exists (select 1 from insumos where id = p_insumo and proveedor_id = (p_f->>'proveedor')::bigint))
$$;

create or replace function tablero_costos(p_desde date, p_hasta date, p_f jsonb default '{}', p_comparar boolean default true) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare n int := p_hasta - p_desde + 1; pd date := p_desde - n; ph date := p_desde - 1; r jsonb; v_ins boolean;
begin
  perform exigir(es_gestion(), 'Los tableros son para dueños y encargados.');
  p_f := jsonb_strip_nulls(coalesce(p_f, '{}'));
  v_ins := p_f ?| array['insumo', 'proveedor'];
  with t as (select * from tickets_filtrados(p_desde, p_hasta, p_f)),
       tp as (select * from tickets_filtrados(pd, ph, p_f) where p_comparar),
       -- con filtro de artículo o proveedor, el costo es solo el de esos artículos (lo que salió por las ventas)
       ci as (select m.ticket_id, sum(-m.cantidad * m.costo_unit) c from movimientos_stock m
              where v_ins and m.tipo = 'venta' and m.insumo_id is not null and insumo_pasa(m.insumo_id, p_f)
                and m.jornada between pd and p_hasta group by 1),
       ms as (select m.*, i.nombre, i.unidad from movimientos_stock m join insumos i on i.id = m.insumo_id
              where m.tipo = 'merma' and m.jornada between p_desde and p_hasta and insumo_pasa(m.insumo_id, p_f)),
       msp as (select m.* from movimientos_stock m where p_comparar and m.tipo = 'merma' and m.insumo_id is not null
               and m.jornada between pd and ph and insumo_pasa(m.insumo_id, p_f)),
       co as (select m.*, i.nombre from movimientos_stock m join insumos i on i.id = m.insumo_id
              where m.tipo = 'compra' and m.jornada between p_desde and p_hasta and insumo_pasa(m.insumo_id, p_f)),
       it as (select ti.* from ticket_items ti join t on t.id = ti.ticket_id
              where (p_f->>'categoria' is null or ti.categoria = p_f->>'categoria')
                and (p_f->>'producto' is null or ti.producto_id = (p_f->>'producto')::bigint)
                and (not v_ins or exists (select 1 from receta_items x where x.producto_id = ti.producto_id and insumo_pasa(x.insumo_id, p_f)))),
       cambios as (select distinct on (insumo_id) nombre, costo_unit, ant from
                     (select m.insumo_id, i.nombre, m.costo_unit, m.jornada, m.hora,
                             lag(m.costo_unit) over (partition by m.insumo_id order by m.hora) ant
                      from movimientos_stock m join insumos i on i.id = m.insumo_id
                      where m.tipo = 'compra' and m.costo_unit > 0 and insumo_pasa(m.insumo_id, p_f)) z
                   where jornada between p_desde and p_hasta and ant > 0 order by insumo_id, hora desc)
  select jsonb_build_object(
    'kpi', jsonb_build_object(
      'ventas', (select coalesce(sum(total), 0) from t),
      'costo', round(case when v_ins then (select coalesce(sum(c), 0) from ci where ticket_id in (select id from t)) else (select coalesce(sum(costo), 0) from t) end, 2),
      'tirado', round((select coalesce(sum(-cantidad * costo_unit), 0) from ms), 2),
      'compras', round((select coalesce(sum(cantidad * costo_unit), 0) from co), 2),
      'n_compras', (select count(distinct compra_id) from co),
      'solo_articulos', v_ins),
    'prev', case when p_comparar then jsonb_build_object(
      'ventas', (select coalesce(sum(total), 0) from tp),
      'costo', round(case when v_ins then (select coalesce(sum(c), 0) from ci where ticket_id in (select id from tp)) else (select coalesce(sum(costo), 0) from tp) end, 2),
      'tirado', round((select coalesce(sum(-cantidad * costo_unit), 0) from msp), 2)) end,
    'platos', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'nombre', z.nombre, 'cantidad', z.q, 'vendido', z.v, 'costo_hist', round(z.c, 2),
                 'precio', p.precio, 'costo_unit', round(costo_receta(p.id), 2), 'con_receta', exists (select 1 from receta_items where producto_id = p.id))
                 order by z.v - z.c desc), '[]') from
               (select producto_id, max(nombre) nombre, sum(cantidad) q, sum(cantidad * precio) v, sum(cantidad * costo_unit) c from it group by producto_id) z
               join productos p on p.id = z.producto_id),
    'mermas_motivo', (select coalesce(jsonb_agg(jsonb_build_object('nombre', motivo, 'v', v) order by v desc), '[]') from
               (select coalesce(motivo, 'Otro') motivo, round(sum(-cantidad * costo_unit), 2) v from ms group by 1) z),
    'mermas_articulo', (select coalesce(jsonb_agg(jsonb_build_object('nombre', nombre, 'v', v, 'cantidad', q, 'unidad', unidad) order by v desc), '[]') from
               (select nombre, unidad, round(sum(-cantidad * costo_unit), 2) v, sum(-cantidad) q from ms group by 1, 2) z),
    'cambios_precio', (select coalesce(jsonb_agg(jsonb_build_object('nombre', nombre, 'cambio', round(costo_unit / ant - 1, 4)) order by costo_unit / ant desc), '[]')
               from cambios where abs(costo_unit / ant - 1) > 0.02),
    'plato', case when p_f->>'producto' is not null then (select jsonb_build_object('id', p.id, 'nombre', p.nombre, 'precio', p.precio, 'costo', costo_receta(p.id),
               'receta', (select coalesce(jsonb_agg(jsonb_build_object('nombre', i.nombre, 'unidad', i.unidad, 'cantidad', x.cantidad, 'cocido', x.cocido,
                            'bruto', crudo(x.cantidad, x.cocido, i.merma_pct, i.rinde_coccion), 'costo', crudo(x.cantidad, x.cocido, i.merma_pct, i.rinde_coccion) * i.costo)
                            order by crudo(x.cantidad, x.cocido, i.merma_pct, i.rinde_coccion) * i.costo desc), '[]')
                          from receta_items x join insumos i on i.id = x.insumo_id where x.producto_id = p.id))
               from productos p where p.id = (p_f->>'producto')::bigint) end,
    'articulo', case when p_f->>'insumo' is not null then (select jsonb_build_object('id', i.id, 'nombre', i.nombre, 'unidad', i.unidad, 'costo', i.costo, 'hay', i.cantidad,
               'usado', (select coalesce(sum(-cantidad), 0) from movimientos_stock where insumo_id = i.id and tipo = 'venta' and jornada between p_desde and p_hasta),
               'comprado', (select coalesce(sum(cantidad), 0) from co where insumo_id = i.id),
               'tirado', (select coalesce(sum(-cantidad), 0) from ms where insumo_id = i.id),
               'precios', (select coalesce(jsonb_agg(jsonb_build_object('l', to_char(jornada, 'DD/MM'), 'v', round(costo_unit)) order by hora), '[]') from
                            (select jornada, hora, costo_unit from movimientos_stock where insumo_id = i.id and tipo = 'compra' and costo_unit > 0 order by hora desc limit 24) z),
               'platos', (select coalesce(jsonb_agg(p.nombre order by p.nombre), '[]') from receta_items x join productos p on p.id = x.producto_id where x.insumo_id = i.id))
               from insumos i where i.id = (p_f->>'insumo')::bigint) end
  ) into r;
  return r;
end $$;

-- ---------------------------------------------------------------------
-- Finanzas
-- ---------------------------------------------------------------------
create or replace function tablero_finanzas(p_desde date, p_hasta date, p_f jsonb default '{}', p_comparar boolean default true) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare n int := p_hasta - p_desde + 1; pd date := p_desde - n; ph date := p_desde - 1; r jsonb; v_hoy date := hoy_local();
begin
  perform exigir(es_gestion(), 'Los tableros son para dueños y encargados.');
  p_f := jsonb_strip_nulls(coalesce(p_f, '{}'));
  with v as (select t.jornada f, t.medio, t.total from tickets t join medios_pago mp on mp.nombre = t.medio
             where t.jornada between pd and p_hasta and (p_f->>'cuenta' is null or mp.cuenta_id = (p_f->>'cuenta')::bigint)),
       g as (select g.*, p.nombre prov from gastos g left join proveedores p on p.id = g.proveedor_id
             where g.fecha between pd and p_hasta
               and (p_f->>'gcat' is null or g.categoria = p_f->>'gcat')
               and (p_f->>'proveedor' is null or g.proveedor_id = (p_f->>'proveedor')::bigint)
               and (p_f->>'cuenta' is null or g.cuenta_id = (p_f->>'cuenta')::bigint)),
       pend as (select g.*, p.nombre prov from gastos g left join proveedores p on p.id = g.proveedor_id where g.estado = 'pendiente'
               and (p_f->>'gcat' is null or g.categoria = p_f->>'gcat') and (p_f->>'proveedor' is null or g.proveedor_id = (p_f->>'proveedor')::bigint)),
       serie as (
         select case when n <= 45 then to_char(x, 'DD') else to_char(x, 'MM/YY') end l, x d, case when n <= 45 then x else (x + interval '1 month' - interval '1 day')::date end h
         from generate_series(case when n <= 45 then p_desde else date_trunc('month', p_desde)::date end, p_hasta,
                              case when n <= 45 then interval '1 day' else interval '1 month' end) x)
  select jsonb_build_object(
    'solo_gastos', p_f ?| array['gcat', 'proveedor'],
    'kpi', jsonb_build_object('ventas', (select coalesce(sum(total), 0) from v where f between p_desde and p_hasta),
                              'gastos', (select coalesce(sum(monto), 0) from g where fecha between p_desde and p_hasta)),
    'prev', case when p_comparar then jsonb_build_object('ventas', (select coalesce(sum(total), 0) from v where f between pd and ph),
                              'gastos', (select coalesce(sum(monto), 0) from g where fecha between pd and ph)) end,
    'serie', (select jsonb_build_object('por', case when n <= 45 then 'dia' else 'mes' end,
               'puntos', coalesce(jsonb_agg(jsonb_build_object('l', s.l,
                 'ventas', (select coalesce(sum(total), 0) from v where f between greatest(s.d, p_desde) and least(s.h, p_hasta)),
                 'gastos', (select coalesce(sum(monto), 0) from g where fecha between greatest(s.d, p_desde) and least(s.h, p_hasta))) order by s.d), '[]'))
              from serie s),
    'categorias', (select coalesce(jsonb_agg(jsonb_build_object('nombre', c, 'periodo', a, 'anterior', b) order by a desc, b desc), '[]') from
               (select categoria c, sum(monto) filter (where fecha >= p_desde) a, coalesce(sum(monto) filter (where fecha <= ph), 0) b
                from g group by 1) z where coalesce(a, 0) > 0 or (p_comparar and b > 0)),
    'detalle', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'fecha', fecha, 'concepto', concepto, 'categoria', categoria, 'proveedor', prov,
                 'estado', estado, 'vence', vence, 'cuenta', (select nombre from cuentas where id = z.cuenta_id), 'monto', monto) order by fecha desc, id desc), '[]')
               from (select * from g where fecha between p_desde and p_hasta order by fecha desc, id desc limit 150) z),
    'medios', (select coalesce(jsonb_agg(jsonb_build_object('nombre', medio, 'cuenta', (select c.nombre from medios_pago mp join cuentas c on c.id = mp.cuenta_id where mp.nombre = z.medio), 'v', s) order by s desc), '[]')
               from (select medio, sum(total) s from v where f between p_desde and p_hasta group by 1) z),
    'proximos', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'concepto', concepto, 'proveedor', prov, 'categoria', categoria, 'vence', vence, 'monto', monto) order by vence nulls first), '[]')
               from (select * from pend order by vence nulls first limit 15) z),
    'disponible', case when p_f->>'cuenta' is not null then saldo_cuenta((p_f->>'cuenta')::bigint) else (select coalesce(sum(saldo_cuenta(id)), 0) from cuentas where activa) end,
    'a_pagar', (select coalesce(sum(monto), 0) from pend),
    'vencidos', (select count(*) from pend where vence < v_hoy),
    'a_pagar_30', (select coalesce(sum(monto), 0) from pend where vence is null or vence <= v_hoy + 30)
  ) into r;
  return r;
end $$;

-- ---------------------------------------------------------------------
-- Control semanal: lo que se tendría que haber usado contra lo que salió entre dos inventarios
-- ---------------------------------------------------------------------
create or replace function control_inventario(p_desde bigint, p_hasta bigint)
returns table (insumo_id bigint, nombre text, unidad text, inicial numeric, final numeric, entro numeric,
               teorico numeric, mermas numeric, usado numeric, sin_explicar numeric, plata numeric, costo numeric)
language sql stable security definer set search_path = public as $$
  with a as (select * from inventarios where id = p_desde), b as (select * from inventarios where id = p_hasta),
  ia as (select * from inventario_items where inventario_id = p_desde), ib as (select * from inventario_items where inventario_id = p_hasta),
  mv as (select m.insumo_id,
           sum(m.cantidad) filter (where m.tipo in ('compra', 'ingreso')) entro,
           sum(-m.cantidad) filter (where m.tipo = 'venta') teorico,
           sum(-m.cantidad) filter (where m.tipo = 'merma') mermas
         from movimientos_stock m where m.insumo_id is not null
           and m.hora > (select fecha from a) and m.hora <= (select fecha from b) group by 1)
  select i.id, i.nombre, i.unidad, ia.cantidad, ib.cantidad, coalesce(mv.entro, 0), coalesce(mv.teorico, 0), coalesce(mv.mermas, 0),
         ia.cantidad + coalesce(mv.entro, 0) - ib.cantidad,
         ia.cantidad + coalesce(mv.entro, 0) - ib.cantidad - coalesce(mv.teorico, 0) - coalesce(mv.mermas, 0),
         round((ia.cantidad + coalesce(mv.entro, 0) - ib.cantidad - coalesce(mv.teorico, 0) - coalesce(mv.mermas, 0)) * i.costo, 2), i.costo
  from ia join ib using (insumo_id) join insumos i on i.id = ia.insumo_id left join mv on mv.insumo_id = i.id
  where es_gestion() and (select fecha from a) < (select fecha from b)
  order by abs((ia.cantidad + coalesce(mv.entro, 0) - ib.cantidad - coalesce(mv.teorico, 0) - coalesce(mv.mermas, 0)) * i.costo) desc
$$;

-- ---------------------------------------------------------------------
-- Previsión: lo que se suele vender cada día de la semana (últimas 4 iguales) y lo que eso usa de cada artículo
-- ---------------------------------------------------------------------
create or replace function porciones_esperadas(p_fecha date) returns table (producto_id bigint, cantidad numeric)
language plpgsql stable security definer set search_path = public as $$
declare v_dias date[]; v_dow int := extract(dow from p_fecha)::int;
begin
  if v_dow::text = any (string_to_array(replace(param('dias_cerrado', ''), ' ', ''), ',')) then return; end if;
  select array_agg(jornada order by jornada desc) into v_dias from
    (select distinct jornada from tickets where jornada < jornada_actual() and jornada >= jornada_actual() - 70
     and extract(dow from jornada)::int = v_dow order by jornada desc limit 4) z;
  if v_dias is null then
    select array_agg(jornada) into v_dias from
      (select distinct jornada from tickets where jornada < jornada_actual() order by jornada desc limit 14) z;
  end if;
  if v_dias is null then return; end if;
  return query
    select ti.producto_id, sum(ti.cantidad)::numeric / array_length(v_dias, 1)
    from ticket_items ti join tickets t on t.id = ti.ticket_id
    where t.jornada = any (v_dias) and ti.producto_id is not null group by ti.producto_id;
end $$;

create or replace function prevision() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_hoy date := jornada_actual(); v_n int := greatest(1, coalesce(nullif(param('cobertura_dias'), '')::int, 3)); r jsonb;
begin
  perform exigir(es_gestion(), 'La previsión es para dueños y encargados.');
  with hoy as (select * from porciones_esperadas(v_hoy)),
       prox as (select pe.* from generate_series(0, v_n - 1) k, lateral porciones_esperadas(v_hoy + k) pe),
       uso_hoy as (select x.insumo_id, sum(h.cantidad * crudo(x.cantidad, x.cocido, i.merma_pct, i.rinde_coccion)) u from hoy h
                   join receta_items x on x.producto_id = h.producto_id join insumos i on i.id = x.insumo_id group by 1),
       uso as (select x.insumo_id, sum(p.cantidad * crudo(x.cantidad, x.cocido, i.merma_pct, i.rinde_coccion)) u from prox p
               join receta_items x on x.producto_id = p.producto_id join insumos i on i.id = x.insumo_id group by 1)
  select jsonb_build_object(
    'historial', exists (select 1 from tickets where jornada < v_hoy),
    'dias', v_n,
    'cerrado_hoy', extract(dow from v_hoy)::int::text = any (string_to_array(replace(param('dias_cerrado', ''), ' ', ''), ',')),
    'dow', extract(dow from v_hoy)::int,
    'platos_hoy', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'nombre', p.nombre, 'estacion', p.estacion, 'cantidad', round(h.cantidad, 1)) order by h.cantidad desc), '[]')
                   from hoy h join productos p on p.id = h.producto_id),
    'insumos_hoy', (select coalesce(jsonb_agg(jsonb_build_object('id', insumo_id, 'uso', round(u, 3)) order by u desc), '[]') from uso_hoy),
    'insumos', (select coalesce(jsonb_object_agg(insumo_id::text, round(u, 3)), '{}') from uso)
  ) into r;
  return r;
end $$;

-- ---------------------------------------------------------------------
-- Resumen del dueño
-- ---------------------------------------------------------------------
create or replace function tablero_resumen() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_j date := jornada_actual(); v_hoy date := hoy_local(); v_mes date := date_trunc('month', v_j)::date; r jsonb;
        v_inv bigint[]; v_obj numeric := coalesce(nullif(param('costo_objetivo'), '')::numeric, 35);
begin
  perform exigir(es_gestion(), 'El resumen es para dueños y encargados.');
  select array_agg(id order by fecha desc) into v_inv from (select id, fecha from inventarios where completo order by fecha desc limit 2) z;
  with hoy as (select * from tickets where jornada = v_j),
       pasado as (select * from tickets where jornada = v_j - 7 and hora <= now() - interval '7 days'),
       abiertas as (select m.*, (select coalesce(sum(i.cantidad * i.precio), 0) from pedido_items i join pedidos p on p.id = i.pedido_id
                                 where p.mesa_id = m.id and p.ticket_id is null and p.confirmado) consumo from mesas m where m.estado <> 'libre'),
       mes as (select * from tickets where jornada >= v_mes and jornada <= v_j),
       mes_ant as (select * from tickets where jornada >= (v_mes - interval '1 month')::date and jornada <= (v_j - interval '1 month')::date),
       alertas as (
         select 0 o, 'crit' nivel, 'Vencido' etiqueta, format('Pagar %s · %s', concepto, to_char(monto, 'FM999G999G999')) texto, '/admin/gastos' ir from gastos where estado = 'pendiente' and vence < v_hoy
         union all select 1, case when vence <= v_hoy then 'crit' else 'warn' end, case when vence < v_hoy then 'Vencido' when vence = v_hoy then 'Vence hoy' else 'Por vencer' end,
                          format('%s: usalo primero o registralo como merma', nombre), '/stock/articulos' from insumos where activo and vence is not null and vence <= v_hoy + 2 and cantidad > 0
         union all select 2, 'warn', 'Reponer', format('%s: quedan %s %s', nombre, trim(to_char(cantidad, 'FM999G990D99')), unidad), '/stock/compras' from insumos where activo and minimo > 0 and cantidad <= minimo
         union all select 2, 'warn', 'Reponer', format('%s: quedan %s', nombre, trim(to_char(stock, 'FM999G990'))), '/stock/articulos' from productos where activo and controla_stock and stock <= stock_min
         union all select 3, 'warn', 'Costo alto', format('%s: %s %% del precio', nombre, round(100 * costo_receta(id) / precio)), '/stock/recetas'
                   from productos where activo and precio > 0 and costo_receta(id) / precio * 100 > v_obj
         union all select 4, 'warn', 'Suba', format('%s subió %s %%', nombre, round(100 * (costo_unit / ant - 1))), '/tableros/costos' from
                   (select distinct on (m.insumo_id) i.nombre, m.costo_unit, lag(m.costo_unit) over (partition by m.insumo_id order by m.hora) ant, m.jornada, m.hora
                    from movimientos_stock m join insumos i on i.id = m.insumo_id where m.tipo = 'compra' and m.costo_unit > 0
                    order by m.insumo_id, m.hora desc) z where jornada >= v_j - 30 and ant > 0 and costo_unit / ant > 1.05
         union all select 5, case when s > 50000 then 'crit' else 'warn' end, 'Control', format('%s sin explicar en el último control', to_char(s, 'FM$999G999G999')), '/stock/control'
                   from (select sum(plata) filter (where plata > 0) s from control_inventario(v_inv[2], v_inv[1]) where v_inv[2] is not null) z where s > 0
         union all select 6, 'warn', 'Caja', 'La caja de anoche quedó sin cerrar', '/caja'
                   from jornadas where fecha = v_j - 1 and apertura is not null and cerrada_en is null)
  select jsonb_build_object(
    'jornada', v_j,
    'hoy', jsonb_build_object(
      'vendido', (select coalesce(sum(total), 0) from hoy), 'mesas', (select count(*) from hoy),
      'pasado', (select coalesce(sum(total), 0) from pasado), 'hay_pasado', exists (select 1 from tickets where jornada = v_j - 7),
      'abiertas', (select count(*) from abiertas), 'en_mesas', (select coalesce(sum(consumo), 0) from abiertas),
      'cubiertos', (select coalesce(sum(comensales), 0) from hoy) + (select coalesce(sum(comensales), 0) from abiertas),
      'ticket_prom', (select round(avg(total)) from hoy)),
    'mes', jsonb_build_object(
      'ventas', (select coalesce(sum(total), 0) from mes), 'ventas_ant', (select coalesce(sum(total), 0) from mes_ant),
      'gastos', (select coalesce(sum(monto), 0) from gastos where fecha >= v_mes and fecha <= v_hoy),
      'costo', (select coalesce(sum(costo), 0) from mes)),
    'plata', jsonb_build_object(
      'cuentas', (select coalesce(jsonb_agg(jsonb_build_object('nombre', nombre, 'saldo', saldo)), '[]') from saldos_cuentas()),
      'deudas', (select coalesce(sum(monto), 0) from gastos where estado = 'pendiente'),
      'vencido', (select coalesce(sum(monto), 0) from gastos where estado = 'pendiente' and vence < v_hoy)),
    'alertas', (select coalesce(jsonb_agg(jsonb_build_object('nivel', nivel, 'etiqueta', etiqueta, 'texto', texto, 'ir', ir) order by o), '[]') from alertas),
    'ultimas', (select coalesce(jsonb_agg(jsonb_build_object('l', to_char(g, 'TMDy DD'), 'v', coalesce(v, 0)) order by g), '[]')
                from generate_series(v_j - 13, v_j, interval '1 day') g
                left join (select jornada, sum(total) v from tickets where jornada >= v_j - 13 group by 1) z on z.jornada = g::date)
  ) into r;
  return r;
end $$;

-- >>> 20261029000004_qr_y_ayudante.sql
-- =====================================================================
-- Última Vuelta · Carta por QR (pública), sugerencias de Chichito y permisos de las funciones
-- =====================================================================

-- ---------------------------------------------------------------------
-- Carta por QR: lo único que puede usar alguien sin usuario.
-- El QR de cada mesa lleva su código (mesas.token): sin el código no se ve ni se pide nada.
-- ---------------------------------------------------------------------
create or replace function carta_publica(p_token text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare m mesas;
begin
  select * into m from mesas where token = p_token and activa;
  if not found then return null; end if;
  return jsonb_build_object(
    'local', param('nombre_local', ''), 'bajada', param('bajada_local', ''), 'mesa', m.numero,
    'categorias', (select coalesce(jsonb_agg(jsonb_build_object('nombre', c.nombre, 'productos', ps) order by c.orden, c.nombre), '[]') from categorias c,
       lateral (select jsonb_agg(jsonb_build_object('id', p.id, 'nombre', p.nombre, 'descripcion', p.descripcion, 'precio', p.precio,
                  'agotado', p.controla_stock and p.stock <= 0) order by p.orden, p.nombre) ps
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
    'llamado', exists (select 1 from llamados where mesa_id = m.id));
end $$;

create or replace function pedir_desde_mesa(p_token text, p_items jsonb) returns bigint
language plpgsql security definer set search_path = public as $$
declare m mesas;
begin
  select * into m from mesas where token = p_token and activa for update;
  perform exigir(found, 'Este QR ya no es válido. Pedile al mozo.');
  perform exigir((select count(*) from pedidos where mesa_id = m.id and ticket_id is null and not confirmado) < 3,
                 'Ya hay pedidos esperando que el mozo los confirme. En un momento te atienden.');
  return crear_pedido(m.id, p_items, 'qr', false);
end $$;

create or replace function llamar_mozo(p_token text) returns void
language plpgsql security definer set search_path = public as $$
declare m mesas;
begin
  select * into m from mesas where token = p_token and activa;
  perform exigir(found, 'Este QR ya no es válido.');
  insert into llamados (mesa_id) values (m.id) on conflict (mesa_id) do nothing;
end $$;

-- Gestión puede generar un QR nuevo para una mesa (el anterior deja de andar)
create or replace function nuevo_qr(p_mesa bigint) returns text
language plpgsql security definer set search_path = public as $$
declare v text := substr(replace(gen_random_uuid()::text, '-', ''), 1, 20);
begin
  perform exigir(es_gestion(), 'Solo dueños y encargados cambian los QR.');
  update mesas set token = v where id = p_mesa;
  return v;
end $$;

-- ---------------------------------------------------------------------
-- Sugerencias de Chichito según lo que pasa en el local (cada usuario ve las de su rol)
-- ---------------------------------------------------------------------
create or replace function sugerencias_ayudante(p_area text default null) returns setof jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_rol rol_usuario := mi_rol(); v_j date := jornada_actual(); v_hoy date := hoy_local(); n int; t text; v_h int := hora_local(now());
begin
  if v_rol is null then return; end if;
  -- Salón: lo urgente primero
  if v_rol in ('admin', 'encargado', 'mozo') then
    for t, n in select string_agg(m.numero::text, ', ' order by l.creado), count(*) from llamados l join mesas m on m.id = l.mesa_id loop
      if n > 0 then return next jsonb_build_object('tema', 'llamado', 'clave', 'llamado-' || t, 'prioridad', 0, 'posponer', 'nada',
        'titulo', case when n = 1 then 'Te llaman' else 'Te llaman de varias mesas' end,
        'texto', format(case when n = 1 then 'La mesa %s está llamando al mozo.' else 'Las mesas %s están llamando al mozo.' end, t),
        'boton', 'Ir a mesas', 'ir', '/mesas'); end if;
    end loop;
    select count(*) into n from pedidos where ticket_id is null and not confirmado;
    if n > 0 then return next jsonb_build_object('tema', 'qr', 'clave', 'qr-' || n, 'prioridad', 0, 'posponer', 'nada', 'titulo', 'Pedidos por QR',
      'texto', format(case when n = 1 then 'Hay un pedido por QR esperando que lo confirmes.' else 'Hay %s pedidos por QR esperando que los confirmes.' end, n),
      'boton', 'Ver pedidos', 'ir', '/mesas'); end if;
    select count(*) into n from pedidos where ticket_id is null and confirmado and 'listo' in (est_cocina, est_barra);
    if n > 0 and coalesce(p_area, '') <> 'mesas' then return next jsonb_build_object('tema', 'listos', 'clave', 'listos-' || n, 'prioridad', 1, 'posponer', 'nada',
      'titulo', 'Para retirar', 'texto', format(case when n = 1 then 'Hay un pedido listo para llevar a la mesa.' else 'Hay %s pedidos listos para llevar a las mesas.' end, n),
      'boton', 'Ir a mesas', 'ir', '/mesas'); end if;
  end if;
  if v_rol not in ('admin', 'encargado') then return; end if;

  select count(*) into n from gastos where estado = 'pendiente' and vence < v_hoy;
  if n > 0 then return next jsonb_build_object('tema', 'vencidos', 'clave', 'vencidos-' || v_hoy, 'prioridad', 1, 'titulo', 'Pagos vencidos',
    'texto', format('Tenés %s pago%s vencido%s por %s.', n, case when n > 1 then 's' else '' end, case when n > 1 then 's' else '' end,
                    to_char((select sum(monto) from gastos where estado = 'pendiente' and vence < v_hoy), 'FM$999G999G999')),
    'boton', 'Ver pagos', 'ir', '/admin/gastos'); end if;

  select string_agg(nombre, ', '), count(*) into t, n from (select nombre from insumos where activo and cantidad > 0 and vence is not null and vence <= v_hoy + 2 order by vence limit 3) z;
  if n > 0 then return next jsonb_build_object('tema', 'por-vencer', 'clave', 'vence-' || v_hoy, 'prioridad', 1, 'titulo', 'Por vencer',
    'texto', format('%s %s por vencer. Usalo primero o registralo como merma.', t, case when n > 1 then 'están' else 'está' end),
    'boton', 'Ver artículos', 'ir', '/stock/articulos'); end if;

  select count(*) into n from insumos where activo and minimo > 0 and cantidad <= minimo;
  if n > 0 then return next jsonb_build_object('tema', 'reponer', 'clave', 'reponer-' || v_hoy, 'prioridad', 2, 'titulo', 'Para reponer',
    'texto', format('%s artículo%s en el mínimo. Te armé la lista de compras.', n, case when n > 1 then 's están' else ' está' end),
    'boton', 'Ver la lista', 'ir', '/stock/compras'); end if;

  if v_h >= 17 and not exists (select 1 from jornadas where fecha = v_j and apertura is not null) then
    return next jsonb_build_object('tema', 'abrir-caja', 'clave', 'caja-' || v_j, 'prioridad', 2, 'titulo', 'La caja',
      'texto', 'Todavía no abriste la caja de hoy. Cargá el efectivo inicial así el cierre da justo.', 'boton', 'Abrir caja', 'ir', '/caja');
  end if;

  select string_agg(nombre, ', '), count(*) into t, n from (select p.nombre from productos p join categorias c on c.id = p.categoria_id
    where p.activo and not p.controla_stock and not exists (select 1 from receta_items where producto_id = p.id) order by c.orden, p.nombre) z;
  if n > 0 then return next jsonb_build_object('tema', 'sin-receta', 'clave', 'sin-receta', 'prioridad', 4, 'titulo', 'Platos sin receta',
    'texto', format('%s plato%s receta, así que no sé cuánto cuesta%s: %s.', n, case when n > 1 then 's no tienen' else ' no tiene' end,
                    case when n > 1 then 'n' else '' end, (select string_agg(x, ', ') from (select unnest(string_to_array(t, ', ')) x limit 3) y)),
    'boton', 'Cargar recetas', 'ir', '/stock/recetas'); end if;

  select string_agg(nombre, ', '), count(*) into t, n from (select nombre from productos where activo and precio > 0
    and costo_receta(id) / precio * 100 > coalesce(nullif(param('costo_objetivo'), '')::numeric, 35) limit 3) z;
  if n > 0 then return next jsonb_build_object('tema', 'caros', 'clave', 'caros-' || t, 'prioridad', 3, 'titulo', 'Platos caros de hacer',
    'texto', format('%s cuesta%s más del %s %% del precio. Revisá el precio o la porción.', t, case when n > 1 then 'n' else '' end, param('costo_objetivo', '35')),
    'boton', 'Ver platos', 'ir', '/stock/recetas'); end if;

  if exists (select 1 from insumos where activo)
     and not exists (select 1 from inventarios where completo and fecha > now() - interval '7 days') then
    return next jsonb_build_object('tema', 'inventario', 'clave', 'inventario-' || v_hoy, 'prioridad', 4, 'titulo', 'Inventario',
      'texto', case when exists (select 1 from inventarios where completo)
                    then 'Pasó más de una semana del último inventario. Contá hoy al cierre así vemos si se pierde algo.'
                    else 'Hacé el primer inventario completo al cierre. Con el segundo te muestro dónde se pierde plata.' end,
      'boton', 'Hacer inventario', 'ir', '/stock/control');
  end if;

  if not exists (select 1 from rendimientos) and exists (select 1 from insumos where activo and unidad = 'kg') then
    return next jsonb_build_object('tema', 'primer-rendimiento', 'clave', 'primer-rendimiento', 'prioridad', 5, 'titulo', 'Rendimientos',
      'texto', 'Con la próxima pieza de carne que llegue, hacé una prueba de rendimiento: pesala cruda y limpia.',
      'boton', 'Cómo se hace', 'circuito', 'rendimiento');
  end if;

  -- Con 3 o más pruebas, si lo medido se aleja de lo cargado en el artículo
  select string_agg(nombre, ', '), count(*) into t, n from (
    select i.nombre from insumos i, lateral (select avg(1 - limpio / crudo) * 100 m, count(*) c
      from (select * from rendimientos r where r.insumo_id = i.id order by fecha desc limit 5) u) z
    where i.activo and z.c >= 3 and abs(z.m - i.merma_pct) >= 2 order by i.nombre limit 3) y;
  if n > 0 then return next jsonb_build_object('tema', 'rendimiento-medido', 'clave', 'medido-' || t, 'prioridad', 3, 'titulo', 'Rendimiento medido',
    'texto', format('Las pruebas de %s dan una merma distinta a la cargada. Usá lo medido así los costos y las compras son reales.', t),
    'boton', 'Ver rendimientos', 'ir', '/stock/rendimientos'); end if;
end $$;

-- ---------------------------------------------------------------------
-- Lo que Chichito sabe del local para responder preguntas (según el rol de quien pregunta)
-- ---------------------------------------------------------------------
create or replace function contexto_ayudante() returns text
language plpgsql stable security definer set search_path = public as $$
declare v_rol rol_usuario := mi_rol(); v_j date := jornada_actual(); s text;
begin
  if v_rol is null then return null; end if;
  s := format('Local: %s (%s), bar y parrilla en Rada Tilly. Hoy es %s, jornada %s. Quien pregunta: %s (rol %s).',
              param('nombre_local'), param('bajada_local'), to_char(now() at time zone zona(), 'TMDay DD/MM/YYYY HH24:MI'), v_j,
              (select nombre from perfiles where id = auth.uid()), v_rol);
  s := s || E'\nCarta: ' || coalesce((select string_agg(format('%s (%s, %s)', p.nombre, c.nombre, to_char(p.precio, 'FM$999G999')), '; ' order by c.orden, p.nombre)
                                      from productos p join categorias c on c.id = p.categoria_id where p.activo), 'vacía');
  s := s || E'\nMesas abiertas ahora: ' || (select count(*) from mesas where estado <> 'libre')
          || '. Pedidos por QR sin confirmar: ' || (select count(*) from pedidos where ticket_id is null and not confirmado) || '.';
  if v_rol not in ('admin', 'encargado') then return s; end if;
  s := s || E'\nVentas de hoy: ' || to_char(coalesce((select sum(total) from tickets where jornada = v_j), 0), 'FM$999G999G999')
          || ' en ' || (select count(*) from tickets where jornada = v_j) || ' mesas.';
  s := s || E'\nÚltimas jornadas: ' || coalesce((select string_agg(format('%s %s (%s mesas)', to_char(jornada, 'TMDy DD/MM'), to_char(v, 'FM$999G999G999'), n), '; ' order by jornada desc)
            from (select jornada, sum(total) v, count(*) n from tickets where jornada >= v_j - 14 and jornada < v_j group by 1) z), 'sin ventas');
  s := s || E'\nMás vendidos (30 días): ' || coalesce((select string_agg(format('%s ×%s', nombre, q), ', ' order by q desc)
            from (select ti.nombre, sum(ti.cantidad) q from ticket_items ti join tickets t on t.id = ti.ticket_id where t.jornada >= v_j - 30 group by 1 order by 2 desc limit 10) z), 'sin datos');
  s := s || E'\nCosto por plato: ' || coalesce((select string_agg(format('%s precio %s costo %s', nombre, to_char(precio, 'FM$999G999'), to_char(costo_receta(id), 'FM$999G999')), '; ')
            from productos where activo and exists (select 1 from receta_items where producto_id = productos.id)), 'sin recetas');
  s := s || E'\nMes: ventas ' || to_char(coalesce((select sum(total) from tickets where jornada >= date_trunc('month', v_j)), 0), 'FM$999G999G999')
          || ', gastos ' || to_char(coalesce((select sum(monto) from gastos where fecha >= date_trunc('month', v_j)), 0), 'FM$999G999G999')
          || '. Deudas a pagar: ' || to_char(coalesce((select sum(monto) from gastos where estado = 'pendiente'), 0), 'FM$999G999G999')
          || '. Plata en cuentas: ' || coalesce((select string_agg(format('%s %s', nombre, to_char(saldo, 'FM$999G999G999')), ', ') from saldos_cuentas()), '—') || '.';
  s := s || E'\nStock en el mínimo: ' || coalesce((select string_agg(nombre, ', ') from insumos where activo and minimo > 0 and cantidad <= minimo), 'nada')
          || '. Por vencer: ' || coalesce((select string_agg(nombre, ', ') from insumos where activo and vence <= hoy_local() + 2 and cantidad > 0), 'nada') || '.';
  s := s || E'\nMermas (30 días): ' || coalesce((select string_agg(format('%s %s', motivo, to_char(v, 'FM$999G999')), ', ')
            from (select motivo, sum(-cantidad * costo_unit) v from movimientos_stock where tipo = 'merma' and jornada >= v_j - 30 group by 1) z), 'ninguna') || '.';
  return s;
end $$;

-- ---------------------------------------------------------------------
-- Permisos de las funciones: solo usuarios con sesión, salvo la carta por QR
-- ---------------------------------------------------------------------
revoke execute on all functions in schema public from public, anon;
grant execute on all functions in schema public to authenticated, service_role;
grant execute on function carta_publica(text), pedir_desde_mesa(text, jsonb), llamar_mozo(text) to anon;
-- Piezas internas que la app no llama directo
revoke execute on function crear_pedido(bigint, jsonb, text, boolean) from authenticated;
revoke execute on function items_validos(jsonb) from authenticated;

-- >>> 20261112000005_referencias.sql
-- =====================================================================
-- Última Vuelta · Tabla de referencia de rendimientos
-- Cuánto se pierde al limpiar (limpieza_pct), cuánto queda al cocinar (rinde_coccion = cocido / limpio)
-- y la porción típica por plato. Cubre parrilla y también lo que puede entrar en la carta:
-- pescados y mariscos, pollo, cerdo, cordero, verduras, guarniciones, pastas, arroz, legumbres, postres y barra.
--
-- Son valores APROXIMADOS para arrancar, armados con tablas generales (USDA: rendimientos de cocción
-- y de preparación) y práctica de cocina profesional. Varían con el proveedor, la pieza, el corte y el punto.
-- Las pruebas de Stock → Rendimientos dan el número real del local y reemplazan a estos.
-- Los artículos toman estos valores al crearlos; cambiar esta tabla no toca los artículos ya cargados.
-- =====================================================================

insert into referencias (grupo, nombre, unidad, limpieza_pct, rinde_coccion, coccion, porcion, porcion_es, nota) values
  -- Vacuna a la parrilla (porción: lo que llega al plato, cocido)
  ('Carne vacuna', 'Vacío',               'kg', 12, 0.70, 'parrilla, a punto', 0.300, 'cocido', 'Sacar la telita y el exceso de grasa'),
  ('Carne vacuna', 'Asado de tira',       'kg',  5, 0.65, 'parrilla, lento',   0.350, 'cocido', 'Con hueso: la porción incluye el hueso'),
  ('Carne vacuna', 'Entraña',             'kg', 15, 0.70, 'parrilla, fuego fuerte', 0.250, 'cocido', 'Pelar la membrana'),
  ('Carne vacuna', 'Matambre',            'kg', 10, 0.65, 'parrilla o al horno', 0.250, 'cocido', null),
  ('Carne vacuna', 'Bife de chorizo',     'kg', 10, 0.75, 'parrilla, a punto', 0.300, 'cocido', 'Rinde baja con más cocción'),
  ('Carne vacuna', 'Ojo de bife',         'kg', 10, 0.75, 'parrilla, a punto', 0.300, 'cocido', null),
  ('Carne vacuna', 'Bife ancho',          'kg', 12, 0.73, 'parrilla, a punto', 0.300, 'cocido', null),
  ('Carne vacuna', 'Lomo',                'kg', 15, 0.78, 'parrilla o plancha', 0.250, 'cocido', 'Sacar cordón y grasa'),
  ('Carne vacuna', 'Colita de cuadril',   'kg',  8, 0.72, 'parrilla',          0.250, 'cocido', null),
  ('Carne vacuna', 'Tapa de asado',       'kg', 10, 0.68, 'parrilla, lento',   0.300, 'cocido', null),
  ('Carne vacuna', 'Picaña',              'kg',  8, 0.72, 'parrilla',          0.250, 'cocido', 'Dejar la grasa de cobertura'),
  ('Carne vacuna', 'Falda',               'kg', 10, 0.60, 'parrilla lenta o guiso', 0.300, 'cocido', null),
  ('Carne vacuna', 'Carne picada',        'kg',  0, 0.75, 'plancha (hamburguesa)', 0.150, 'cocido', 'Una hamburguesa de 200 g cruda queda en unos 150 g'),
  ('Carne vacuna', 'Nalga o peceto para milanesa', 'kg', 10, 0.80, 'frita o al horno, rebozada', 0.200, 'cocido', 'El pan rallado y el huevo van aparte en la receta'),
  ('Carne vacuna', 'Carne para guiso o estofado', 'kg', 10, 0.65, 'guisada', 0.250, 'cocido', null),
  ('Carne vacuna', 'Carne para empanadas', 'kg', 5, 0.75, 'salteada', 0.040, 'cocido', 'Por empanada'),
  -- Achuras
  ('Achuras', 'Chorizo',                  'u.', 0, 1, 'parrilla', 1, 'cocido', 'Por unidad'),
  ('Achuras', 'Morcilla',                 'u.', 0, 1, 'parrilla', 1, 'cocido', 'Por unidad'),
  ('Achuras', 'Mollejas',                 'kg', 25, 0.65, 'parrilla', 0.200, 'cocido', 'Blanquear y pelar'),
  ('Achuras', 'Chinchulines',             'kg', 30, 0.55, 'parrilla, bien hechos', 0.200, 'cocido', 'Limpiar bien; pierden mucho'),
  ('Achuras', 'Riñón',                    'kg', 20, 0.70, 'parrilla', 0.200, 'cocido', null),
  ('Achuras', 'Provoleta',                'kg',  0, 0.90, 'parrilla o plancha', 0.150, 'limpio', 'Queso provolone en rodaja'),
  -- Cerdo
  ('Cerdo', 'Bondiola',                   'kg',  5, 0.70, 'parrilla o al horno', 0.300, 'cocido', null),
  ('Cerdo', 'Matambre de cerdo',          'kg',  8, 0.68, 'parrilla',          0.300, 'cocido', null),
  ('Cerdo', 'Pechito o costillas de cerdo', 'kg', 5, 0.65, 'parrilla o al horno', 0.400, 'cocido', 'Con hueso'),
  ('Cerdo', 'Solomillo de cerdo',         'kg',  8, 0.75, 'parrilla o plancha', 0.250, 'cocido', null),
  ('Cerdo', 'Carré de cerdo',             'kg',  8, 0.75, 'parrilla o al horno', 0.280, 'cocido', null),
  -- Pollo
  ('Pollo', 'Pollo entero',               'kg',  5, 0.70, 'parrilla o al horno', 0.400, 'cocido', 'Con hueso: medio pollo ronda 0,5 kg cocido'),
  ('Pollo', 'Pechuga de pollo',           'kg', 10, 0.75, 'plancha o parrilla', 0.200, 'cocido', 'Sin piel ni hueso'),
  ('Pollo', 'Pata y muslo',               'kg',  5, 0.70, 'parrilla o al horno', 0.300, 'cocido', 'Con hueso'),
  ('Pollo', 'Suprema para milanesa',      'kg', 10, 0.82, 'frita o al horno, rebozada', 0.200, 'cocido', 'El rebozado va aparte'),
  -- Cordero y chivito
  ('Cordero', 'Cordero patagónico',       'kg',  5, 0.65, 'asador o parrilla, lento', 0.400, 'cocido', 'Con hueso'),
  ('Cordero', 'Chivito',                  'kg',  5, 0.65, 'asador o parrilla, lento', 0.400, 'cocido', 'Con hueso'),
  ('Cordero', 'Carré de cordero',         'kg', 10, 0.75, 'parrilla o plancha', 0.250, 'cocido', null),
  -- Pescados y mariscos
  ('Pescados y mariscos', 'Filet de merluza',   'kg',  5, 0.80, 'plancha o frito', 0.200, 'cocido', null),
  ('Pescados y mariscos', 'Filet de abadejo',   'kg',  5, 0.80, 'plancha o parrilla', 0.200, 'cocido', null),
  ('Pescados y mariscos', 'Filet de salmón',    'kg',  5, 0.80, 'plancha o parrilla', 0.200, 'cocido', null),
  ('Pescados y mariscos', 'Pescado entero para filetear', 'kg', 55, 0.80, 'plancha o parrilla', 0.200, 'cocido', 'De la pieza entera sale menos de la mitad en filet'),
  ('Pescados y mariscos', 'Langostinos con cáscara', 'kg', 45, 0.85, 'plancha o hervidos', 0.150, 'cocido', 'Pelados y sin cabeza'),
  ('Pescados y mariscos', 'Calamar',            'kg', 30, 0.75, 'rabas fritas o plancha', 0.180, 'cocido', 'Limpio, en aros'),
  ('Pescados y mariscos', 'Mejillones con valva', 'kg', 70, 0.85, 'al vapor o a la provenzal', 0.150, 'cocido', 'Se aprovecha alrededor de un tercio'),
  ('Pescados y mariscos', 'Pulpo',              'kg', 15, 0.55, 'hervido y a la parrilla', 0.150, 'cocido', 'Pierde casi la mitad al hervir'),
  ('Pescados y mariscos', 'Cornalitos',         'kg',  5, 0.80, 'fritos', 0.200, 'cocido', null),
  -- Verduras y guarniciones
  ('Verduras', 'Papas para fritas',       'kg', 20, 0.55, 'fritas',     0.200, 'cocido', 'Peladas; al freír pierden casi la mitad del agua'),
  ('Verduras', 'Papas al horno o puré',   'kg', 15, 0.90, 'horno o hervidas', 0.200, 'cocido', null),
  ('Verduras', 'Batata',                  'kg', 20, 0.85, 'horno o frita', 0.200, 'cocido', null),
  ('Verduras', 'Cebolla',                 'kg', 10, 1,    'cruda', 0.050, 'limpio', 'Caramelizada rinde menos de la mitad'),
  ('Verduras', 'Tomate',                  'kg',  8, 1,    'crudo', 0.100, 'limpio', null),
  ('Verduras', 'Lechuga',                 'kg', 25, 1,    'cruda', 0.060, 'limpio', 'Hojas feas y tronco'),
  ('Verduras', 'Rúcula',                  'kg', 15, 1,    'cruda', 0.040, 'limpio', null),
  ('Verduras', 'Zanahoria',               'kg', 15, 1,    'cruda o hervida', 0.060, 'limpio', null),
  ('Verduras', 'Morrón',                  'kg', 18, 0.65, 'asado a la parrilla', 0.080, 'cocido', 'Sin semillas ni cabo'),
  ('Verduras', 'Berenjena',               'kg', 10, 0.70, 'parrilla o escabeche', 0.100, 'cocido', null),
  ('Verduras', 'Zapallito',               'kg',  8, 0.80, 'parrilla o salteado', 0.100, 'cocido', null),
  ('Verduras', 'Calabaza o zapallo',      'kg', 30, 0.85, 'horno o puré', 0.150, 'cocido', 'Cáscara y semillas'),
  ('Verduras', 'Choclo',                  'kg', 60, 1,    'desgranado', 0.080, 'limpio', 'De la mazorca se aprovechan los granos'),
  ('Verduras', 'Champiñones',             'kg',  5, 0.65, 'salteados', 0.080, 'cocido', null),
  ('Verduras', 'Ajo',                     'kg', 12, 1,    'crudo', 0.005, 'limpio', null),
  ('Verduras', 'Perejil y verdes',        'kg', 30, 1,    'crudo', 0.005, 'limpio', 'Tallos'),
  ('Verduras', 'Limón para jugo',         'kg', 60, 1,    'exprimido', 0.030, 'limpio', 'De un kilo salen unos 400 ml de jugo'),
  -- Huevos y lácteos
  ('Huevos y lácteos', 'Huevos',          'u.', 0, 1,    null, 1, 'limpio', 'Por unidad'),
  ('Huevos y lácteos', 'Muzzarella',      'kg', 0, 0.90, 'gratinada', 0.100, 'limpio', null),
  ('Huevos y lácteos', 'Queso rallado',   'kg', 0, 1,    null, 0.020, 'limpio', null),
  ('Huevos y lácteos', 'Crema',           'L',  0, 1,    null, 0.050, 'limpio', null),
  ('Huevos y lácteos', 'Manteca',         'kg', 0, 1,    null, 0.020, 'limpio', null),
  -- Secos: crecen al cocinar (rinde mayor a 1)
  ('Secos', 'Arroz',                      'kg', 0, 2.60, 'hervido', 0.200, 'cocido', '80 g crudos dan unos 200 g cocidos'),
  ('Secos', 'Fideos secos',               'kg', 0, 2.30, 'hervidos', 0.250, 'cocido', '110 g secos dan unos 250 g cocidos'),
  ('Secos', 'Pasta fresca',               'kg', 0, 1.40, 'hervida', 0.250, 'cocido', null),
  ('Secos', 'Polenta',                    'kg', 0, 4.00, 'hervida', 0.250, 'cocido', null),
  ('Secos', 'Lentejas o porotos secos',   'kg', 3, 2.40, 'hervidos', 0.200, 'cocido', 'Remojar; sacar piedritas'),
  ('Secos', 'Garbanzos secos',            'kg', 2, 2.20, 'hervidos', 0.200, 'cocido', null),
  ('Secos', 'Pan rallado',                'kg', 0, 1,    null, 0.030, 'limpio', 'Por milanesa'),
  -- Panificados y postres
  ('Panificados y postres', 'Pan',        'u.', 0, 1, null, 1, 'limpio', 'Por unidad'),
  ('Panificados y postres', 'Tapas de empanada', 'u.', 0, 1, null, 1, 'limpio', 'Por unidad'),
  ('Panificados y postres', 'Dulce de leche', 'kg', 0, 1, null, 0.050, 'limpio', null),
  ('Panificados y postres', 'Helado',     'kg', 5, 1, 'servido', 0.120, 'limpio', 'Lo que queda en el balde'),
  ('Panificados y postres', 'Frutas para postre o tragos', 'kg', 20, 1, 'pelada', 0.100, 'limpio', null),
  -- Barra (porción: lo que se sirve)
  ('Barra', 'Cerveza en barril',          'L', 7, 1, 'tirada', 0.500, 'limpio', 'Espuma, purga y cambio de barril. Pinta 0,5 L'),
  ('Barra', 'Cerveza en botella o lata',  'u.', 0, 1, null, 1, 'limpio', 'Por unidad'),
  ('Barra', 'Vino por copa',              'L', 2, 1, 'servido', 0.150, 'limpio', 'Una botella de 750 ml da 5 copas'),
  ('Barra', 'Bebidas blancas y aperitivos', 'L', 3, 1, 'servido', 0.060, 'limpio', 'Gin, fernet, aperitivos: medida de 60 ml'),
  ('Barra', 'Gaseosa o agua tónica',      'L', 3, 1, 'servida', 0.200, 'limpio', null),
  ('Barra', 'Hielo',                      'kg', 10, 1, null, 0.150, 'limpio', 'Lo que se derrite antes de usarse')
on conflict (nombre) do nothing;

-- >>> 20261112000006_reservas.sql
-- =====================================================================
-- Última Vuelta · Reservas
--   El cliente reserva desde una página pública (/reservar): elige día, horario y cuántos son.
--   La reserva entra "pendiente" y el encargado la confirma (con un WhatsApp armado desde la app).
--   Las reservas por teléfono o en el local las carga el encargado directo.
--   Al llegar, el mozo la sienta en una mesa: se abre la mesa con esos comensales.
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor (una vez).
-- =====================================================================

create type estado_reserva as enum ('pendiente', 'confirmada', 'sentada', 'cancelada', 'no_vino');

create table reservas (
  id          bigint generated always as identity primary key,
  -- Con este código el cliente ve y cancela su reserva (/reserva/<código>)
  codigo      text not null unique default substr(replace(gen_random_uuid()::text, '-', ''), 1, 12),
  nombre      text not null check (length(trim(nombre)) between 2 and 60),
  telefono    text not null check (telefono ~ '^[0-9]{8,15}$'),
  personas    int not null check (personas between 1 and 60),
  fecha       date not null,                 -- la noche (jornada) de la reserva
  hora        time not null,                 -- después de medianoche = madrugada de esa misma noche
  nota        text check (length(nota) <= 200),
  estado      estado_reserva not null default 'pendiente',
  origen      text not null default 'web' check (origen in ('web', 'telefono', 'local')),
  mesa_id     bigint references mesas(id) on delete set null,
  creado      timestamptz not null default now(),
  creado_por  uuid references perfiles(id) on delete set null,
  atendido    timestamptz,                   -- cuándo se confirmó, sentó o canceló
  cancelada_por text check (cancelada_por in ('cliente', 'local'))
);
create index reservas_fecha on reservas (fecha, hora);
create index reservas_telefono on reservas (telefono, fecha);

alter table reservas enable row level security;
-- Los mozos ven las reservas (para sentarlas); gestión las carga y las cambia
create policy reservas_leer    on reservas for select using ((select es_salon()));
create policy reservas_gestion on reservas for all using ((select es_gestion())) with check ((select es_gestion()));
revoke all on reservas from anon;
grant select, insert, update, delete on reservas to authenticated;

alter publication supabase_realtime add table reservas;

insert into parametros (clave, valor, descripcion) values
  ('reservas_activas',   'si', 'Reservas por la página pública: si o no'),
  ('reservas_horarios',  '20:30,21:00,21:30,22:00,22:30,23:00', 'Horarios que se pueden reservar, separados por coma'),
  ('reservas_cupo',      '30', 'Personas que se pueden reservar por horario (el resto queda para los que llegan sin reserva)'),
  ('reservas_max',       '10', 'Más personas que esto, la página pide que llamen'),
  ('reservas_dias',      '30', 'Con cuántos días de anticipación se puede reservar'),
  ('reservas_min_horas', '2', 'Hasta cuántas horas antes se puede reservar por la página'),
  ('reservas_telefono',  '', 'Teléfono o WhatsApp del local para grupos grandes y consultas (con código de área, sin 0 ni 15)')
on conflict (clave) do nothing;

-- ---------------------------------------------------------------------
-- Utilidades
-- ---------------------------------------------------------------------
-- El momento real de una reserva: las de madrugada (antes de la hora de corte) son del día siguiente
create or replace function reserva_momento(p_fecha date, p_hora time) returns timestamptz
language sql stable set search_path = public as $$
  select ((p_fecha + p_hora + case when extract(hour from p_hora) < coalesce(nullif(param('corte_jornada'), '')::int, 6)
                                   then interval '1 day' else interval '0' end) at time zone zona())
$$;

create or replace function horarios_reserva() returns time[]
language sql stable set search_path = public as $$
  -- ordenados como pasa la noche: 20:30 … 23:30, 00:00, 00:30
  select coalesce(array_agg(t order by extract(hour from t) < coalesce(nullif(param('corte_jornada'), '')::int, 6), t), '{}')
  from (select distinct trim(h)::time t from unnest(string_to_array(param('reservas_horarios', ''), ',')) h
        where trim(h) ~ '^([01]?[0-9]|2[0-3]):[0-5][0-9]$') z
$$;

-- Personas ya reservadas en un horario (lo cancelado y los que no vinieron no cuentan)
create or replace function reservados(p_fecha date, p_hora time) returns int
language sql stable security definer set search_path = public as $$
  select coalesce(sum(personas), 0)::int from reservas where fecha = p_fecha and hora = p_hora and estado in ('pendiente', 'confirmada', 'sentada')
$$;

create or replace function dia_cerrado(p_fecha date) returns boolean
language sql stable set search_path = public as $$
  select extract(dow from p_fecha)::text = any (string_to_array(replace(param('dias_cerrado', ''), ' ', ''), ','))
$$;

-- ---------------------------------------------------------------------
-- Página pública: lo que puede usar alguien sin usuario
-- ---------------------------------------------------------------------
create or replace function reservas_info() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'activas', param('reservas_activas', 'si') = 'si',
    'local', param('nombre_local', ''), 'bajada', param('bajada_local', ''),
    'telefono', param('reservas_telefono', ''),
    'max', coalesce(nullif(param('reservas_max'), '')::int, 10),
    'dias', coalesce(nullif(param('reservas_dias'), '')::int, 30),
    'hoy', jornada_actual(),
    'cerrado', (select coalesce(jsonb_agg(d::int), '[]') from unnest(string_to_array(replace(param('dias_cerrado', ''), ' ', ''), ',')) d where d ~ '^[0-6]$'))
$$;

-- Los horarios de una noche y cuántos lugares quedan en cada uno
create or replace function reservas_disponibles(p_fecha date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_cupo int := coalesce(nullif(param('reservas_cupo'), '')::int, 30);
        v_min interval := make_interval(hours => coalesce(nullif(param('reservas_min_horas'), '')::int, 2));
begin
  if p_fecha is null or p_fecha < jornada_actual() or p_fecha > jornada_actual() + coalesce(nullif(param('reservas_dias'), '')::int, 30)
     or dia_cerrado(p_fecha) then return '[]'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('hora', to_char(h, 'HH24:MI'),
            'libres', case when reserva_momento(p_fecha, h) < now() + v_min then 0 else greatest(v_cupo - reservados(p_fecha, h), 0) end) order by o), '[]')
          from unnest(horarios_reserva()) with ordinality as x(h, o));
end $$;

create or replace function pedir_reserva(p_nombre text, p_telefono text, p_personas int, p_fecha date, p_hora text, p_nota text default null)
returns text language plpgsql security definer set search_path = public as $$
declare v_tel text := regexp_replace(coalesce(p_telefono, ''), '[^0-9]', '', 'g');
        v_hora time; v_max int := coalesce(nullif(param('reservas_max'), '')::int, 10);
        v_cupo int := coalesce(nullif(param('reservas_cupo'), '')::int, 30); v_cod text;
        v_llamar text := case when param('reservas_telefono', '') <> '' then ' Escribinos al ' || param('reservas_telefono') || '.' else '' end;
begin
  perform exigir(param('reservas_activas', 'si') = 'si', 'Por ahora no tomamos reservas por acá.' || v_llamar);
  perform exigir(length(trim(coalesce(p_nombre, ''))) between 2 and 60, 'Poné tu nombre.');
  perform exigir(length(v_tel) between 8 and 15, 'Revisá el teléfono: con código de área, sin el 0 ni el 15 (por ejemplo 2974123456).');
  perform exigir(p_personas between 1 and v_max, format('Para más de %s personas, escribinos y lo armamos.%s', v_max, v_llamar));
  perform exigir(length(coalesce(p_nota, '')) <= 200, 'La aclaración es muy larga.');
  perform exigir(p_fecha between jornada_actual() and jornada_actual() + coalesce(nullif(param('reservas_dias'), '')::int, 30), 'Elegí otra fecha.');
  perform exigir(not dia_cerrado(p_fecha), 'Ese día no abrimos.');
  begin v_hora := p_hora::time; exception when others then v_hora := null; end;
  perform exigir(v_hora = any (horarios_reserva()), 'Elegí uno de los horarios.');
  perform exigir(reserva_momento(p_fecha, v_hora) >= now() + make_interval(hours => coalesce(nullif(param('reservas_min_horas'), '')::int, 2)),
                 'Ese horario ya no se puede reservar por acá.' || v_llamar);
  -- Una reserva por teléfono y por noche, y freno a pedidos en masa
  perform exigir(not exists (select 1 from reservas where telefono = v_tel and fecha = p_fecha and estado in ('pendiente', 'confirmada')),
                 'Ya tenés una reserva para esa noche. Si querés cambiarla, cancelala desde su link y hacé otra.');
  perform exigir((select count(*) from reservas where telefono = v_tel and estado in ('pendiente', 'confirmada') and fecha >= jornada_actual()) < 3,
                 'Ya tenés varias reservas hechas.' || v_llamar);
  perform exigir((select count(*) from reservas where origen = 'web' and creado > now() - interval '10 minutes') < 20,
                 'Estamos recibiendo muchas reservas. Probá de nuevo en unos minutos.');
  -- Que dos personas no se queden con el último lugar a la vez
  perform pg_advisory_xact_lock(hashtext('reserva ' || p_fecha || ' ' || v_hora));
  perform exigir(reservados(p_fecha, v_hora) + p_personas <= v_cupo,
                 'No quedan lugares para ese horario. Probá con otro.' || v_llamar);
  insert into reservas (nombre, telefono, personas, fecha, hora, nota, origen)
  values (trim(p_nombre), v_tel, p_personas, p_fecha, v_hora, nullif(trim(coalesce(p_nota, '')), ''), 'web')
  returning codigo into v_cod;
  return v_cod;
end $$;

create or replace function ver_reserva(p_codigo text) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('nombre', nombre, 'personas', personas, 'fecha', fecha, 'hora', to_char(hora, 'HH24:MI'), 'nota', nota,
           'estado', estado, 'pasada', reserva_momento(fecha, hora) < now(),
           'local', param('nombre_local', ''), 'bajada', param('bajada_local', ''), 'telefono', param('reservas_telefono', ''))
  from reservas where codigo = p_codigo and length(p_codigo) >= 10
$$;

create or replace function cancelar_reserva(p_codigo text) returns void
language plpgsql security definer set search_path = public as $$
declare r reservas;
begin
  select * into r from reservas where codigo = p_codigo and length(p_codigo) >= 10 for update;
  perform exigir(found, 'No encontramos la reserva.');
  perform exigir(r.estado in ('pendiente', 'confirmada'), 'Esta reserva ya no se puede cancelar.');
  perform exigir(reserva_momento(r.fecha, r.hora) > now(), 'La reserva ya pasó.');
  update reservas set estado = 'cancelada', cancelada_por = 'cliente', atendido = now() where id = r.id;
end $$;

-- ---------------------------------------------------------------------
-- En el local
-- ---------------------------------------------------------------------
-- Llegó el cliente: se abre la mesa con esos comensales y la reserva queda sentada
create or replace function sentar_reserva(p_reserva bigint, p_mesa bigint) returns void
language plpgsql security definer set search_path = public as $$
declare r reservas;
begin
  perform exigir(es_salon(), 'Tu usuario no puede sentar reservas.');
  select * into r from reservas where id = p_reserva for update;
  perform exigir(found, 'La reserva no existe.');
  perform exigir(r.estado in ('pendiente', 'confirmada'), 'Esta reserva ya fue sentada o cancelada.');
  perform abrir_mesa(p_mesa, r.personas);
  update reservas set estado = 'sentada', mesa_id = p_mesa, atendido = now() where id = r.id;
end $$;

-- ---------------------------------------------------------------------
-- Chichito: reservas por confirmar (gestión) y las que llegan pronto (salón)
-- Se agregan a las sugerencias de 0004 sin tocarlas.
-- ---------------------------------------------------------------------
create or replace function sugerencias_reservas() returns setof jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_rol rol_usuario := mi_rol(); n int; t text; k text;
begin
  if v_rol is null or v_rol not in ('admin', 'encargado', 'mozo') then return; end if;
  select string_agg(format('%s (%s) %s', nombre, personas, to_char(hora, 'HH24:MI')), ', ' order by hora), string_agg(id::text, '-'), count(*)
    into t, k, n from reservas
    where estado in ('pendiente', 'confirmada') and reserva_momento(fecha, hora) between now() - interval '30 minutes' and now() + interval '45 minutes';
  if n > 0 then return next jsonb_build_object('tema', 'reserva-llega', 'clave', 'llega-' || k, 'prioridad', 1, 'posponer', 'nada',
    'titulo', case when n = 1 then 'Llega una reserva' else 'Llegan reservas' end,
    'texto', format('Está por llegar: %s. Cuando lleguen, sentalos desde Reservas así la mesa se abre sola.', t),
    'boton', 'Ver reservas', 'ir', '/reservas'); end if;
  if v_rol = 'mozo' then return; end if;
  select count(*) into n from reservas where estado = 'pendiente' and reserva_momento(fecha, hora) > now();
  if n > 0 then return next jsonb_build_object('tema', 'reservas-pendientes', 'clave', 'reservas-' || n, 'prioridad', 1,
    'titulo', 'Reservas por confirmar',
    'texto', format(case when n = 1 then 'Entró una reserva por la página. Confirmala así el cliente sabe que lo esperamos.'
                         else 'Entraron %s reservas por la página. Confirmalas así los clientes saben que los esperamos.' end, n),
    'boton', 'Ver reservas', 'ir', '/reservas'); end if;
end $$;

-- Las sugerencias que ya existían más las de reservas
alter function sugerencias_ayudante(text) rename to sugerencias_base;
create or replace function sugerencias_ayudante(p_area text default null) returns setof jsonb
language sql stable security definer set search_path = public as $$
  select * from sugerencias_reservas() union all select * from sugerencias_base(p_area)
$$;

-- Lo que Chichito sabe para responder: se suman las reservas de hoy y de los próximos días
alter function contexto_ayudante() rename to contexto_base;
create or replace function contexto_ayudante() returns text
language plpgsql stable security definer set search_path = public as $$
declare s text := contexto_base(); v_j date := jornada_actual();
begin
  if s is null then return null; end if;
  return s || E'\nReservas de hoy: ' || coalesce((select string_agg(format('%s %s (%s personas, %s)', to_char(hora, 'HH24:MI'), nombre, personas, estado), '; ' order by hora)
              from reservas where fecha = v_j and estado <> 'cancelada'), 'ninguna')
           || E'\nReservas próximos 7 días: ' || coalesce((select string_agg(format('%s: %s reservas, %s personas', to_char(fecha, 'TMDy DD/MM'), n, p), '; ' order by fecha)
              from (select fecha, count(*) n, sum(personas) p from reservas where fecha > v_j and fecha <= v_j + 7 and estado in ('pendiente', 'confirmada') group by 1) z), 'ninguna') || '.';
end $$;

-- ---------------------------------------------------------------------
-- Permisos de las funciones nuevas
-- ---------------------------------------------------------------------
revoke execute on function reserva_momento(date, time), horarios_reserva(), reservados(date, time), dia_cerrado(date),
  reservas_info(), reservas_disponibles(date), pedir_reserva(text, text, int, date, text, text), ver_reserva(text), cancelar_reserva(text),
  sentar_reserva(bigint, bigint), sugerencias_reservas(), sugerencias_base(text), sugerencias_ayudante(text), contexto_base(), contexto_ayudante()
  from public, anon;
grant execute on function reserva_momento(date, time), horarios_reserva(), reservados(date, time), dia_cerrado(date),
  reservas_info(), reservas_disponibles(date), ver_reserva(text), sentar_reserva(bigint, bigint),
  sugerencias_ayudante(text), contexto_ayudante() to authenticated, service_role;
grant execute on function sugerencias_reservas(), sugerencias_base(text), contexto_base() to service_role;
-- La página pública de reservas (sin usuario)
grant execute on function reservas_info(), reservas_disponibles(date), pedir_reserva(text, text, int, date, text, text),
  ver_reserva(text), cancelar_reserva(text) to anon, authenticated;

-- >>> 20261112000007_facturacion.sql
-- =====================================================================
-- Última Vuelta · Facturación electrónica con ARCA (monotributo: Factura C)
--   La app se conecta directo a los web services de ARCA (WSAA para entrar, WSFE para facturar)
--   desde la función "arca" de Supabase. Acá están los datos del emisor, las facturas y
--   lo que necesita la función (clave privada y ticket de acceso), que nadie más puede leer.
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor (una vez).
-- =====================================================================

-- Datos del emisor y estado de la conexión (una sola fila)
create table facturacion (
  id                 int primary key default 1 check (id = 1),
  cuit               text check (cuit ~ '^[0-9]{11}$'),
  razon_social       text,                    -- el titular del monotributo, como figura en ARCA
  nombre_fantasia    text,
  domicilio          text,                    -- domicilio comercial
  iibb               text,                    -- ingresos brutos (número o "Exento" / "Convenio Multilateral")
  inicio_actividades date,
  punto_venta        int check (punto_venta between 1 and 99998),  -- el creado en ARCA para "Web Services"
  ambiente           text not null default 'homologacion' check (ambiente in ('homologacion', 'produccion')),
  activa             boolean not null default false,   -- se factura desde la app
  facturar_siempre   boolean not null default true,    -- al cobrar, la factura viene tildada
  tope_identificar   numeric(14,2) not null default 10000000,  -- desde este monto hay que identificar al consumidor final
  csr                text,                    -- pedido de certificado (se sube a ARCA)
  cert_homologacion  text,                    -- certificados que devuelve ARCA (PEM)
  cert_produccion    text,
  vence_homologacion timestamptz,
  vence_produccion   timestamptz,
  ultima_prueba      timestamptz,
  ultima_prueba_ok   boolean,
  ultima_prueba_msg  text
);
insert into facturacion (id) values (1);

-- Lo que solo usa la función "arca" (con la clave de servicio): nadie lo lee desde la app
create table facturacion_secreto (
  id           int primary key default 1 check (id = 1),
  clave_privada text,
  ta           jsonb not null default '{}'   -- ticket de acceso de WSAA por ambiente: {token, sign, vence}
);
insert into facturacion_secreto (id) values (1);

create table facturas (
  id             bigint generated always as identity primary key,
  -- Con este código se ve la factura sin usuario (/factura/<código>): para imprimirla o mandarla por WhatsApp
  codigo         text not null unique default substr(replace(gen_random_uuid()::text, '-', ''), 1, 16),
  ticket_id      bigint references tickets(id) on delete restrict,
  tipo           int not null check (tipo in (11, 13)),   -- 11 Factura C · 13 Nota de crédito C
  punto_venta    int not null,
  numero         bigint,                     -- se conoce al pedirlo; queda firme con el CAE
  fecha          date not null,
  total          numeric(14,2) not null check (total > 0),
  doc_tipo       int not null default 99,    -- 99 sin identificar · 96 DNI · 80 CUIT
  doc_nro        bigint not null default 0,
  receptor       text,                       -- nombre (solo para la factura impresa)
  cond_iva_receptor int not null default 5,  -- 5 consumidor final · 6 monotributo · 1 responsable inscripto · 4 exento
  estado         text not null default 'pendiente' check (estado in ('pendiente', 'autorizada', 'rechazada')),
  cae            text,
  cae_vence      date,
  error          text,                       -- por qué ARCA la rechazó o qué falló
  observaciones  text,                       -- avisos de ARCA aunque la autorice
  ambiente       text not null check (ambiente in ('homologacion', 'produccion')),
  asociada_id    bigint references facturas(id),  -- la factura que anula una nota de crédito
  anulada        boolean not null default false,  -- tiene una nota de crédito autorizada
  creado         timestamptz not null default now(),
  creado_por     uuid references perfiles(id) on delete set null
);
-- Una factura viva por ticket y ambiente (una rechazada o anulada deja volver a facturar)
create unique index facturas_ticket_vivo on facturas (ticket_id, ambiente) where tipo = 11 and estado <> 'rechazada' and not anulada;
create unique index facturas_numero on facturas (ambiente, punto_venta, tipo, numero) where estado = 'autorizada';
create index facturas_fecha on facturas (fecha);

alter table facturacion enable row level security;
create policy facturacion_leer  on facturacion for select using ((select es_gestion()));
create policy facturacion_admin on facturacion for update using ((select es_admin())) with check ((select es_admin()));
alter table facturacion_secreto enable row level security;   -- sin políticas: solo la clave de servicio
alter table facturas enable row level security;
create policy facturas_leer on facturas for select using ((select es_salon()));
-- Las facturas las escribe solo la función "arca"

revoke all on facturacion, facturacion_secreto, facturas from anon;
revoke all on facturacion_secreto from authenticated;
revoke insert, update, delete on facturas from authenticated;
grant select, update on facturacion to authenticated;
grant select on facturas to authenticated;
grant all on facturacion, facturacion_secreto, facturas to service_role;

alter publication supabase_realtime add table facturas;

-- ---------------------------------------------------------------------
-- La factura para ver e imprimir (sin usuario, con su código)
-- ---------------------------------------------------------------------
create or replace function factura_publica(p_codigo text) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'tipo', f.tipo, 'punto_venta', f.punto_venta, 'numero', f.numero, 'fecha', f.fecha, 'total', f.total,
    'doc_tipo', f.doc_tipo, 'doc_nro', f.doc_nro, 'receptor', f.receptor, 'cond_iva_receptor', f.cond_iva_receptor,
    'estado', f.estado, 'cae', f.cae, 'cae_vence', f.cae_vence, 'ambiente', f.ambiente, 'anulada', f.anulada,
    'emisor', jsonb_build_object('cuit', e.cuit, 'razon_social', e.razon_social, 'nombre_fantasia', e.nombre_fantasia,
                                 'domicilio', e.domicilio, 'iibb', e.iibb, 'inicio_actividades', e.inicio_actividades),
    'asociada', (select jsonb_build_object('tipo', a.tipo, 'punto_venta', a.punto_venta, 'numero', a.numero, 'fecha', a.fecha) from facturas a where a.id = f.asociada_id),
    'mesa', t.mesa_numero, 'subtotal', t.subtotal, 'descuento_pct', t.descuento_pct,
    'items', (select coalesce(jsonb_agg(jsonb_build_object('nombre', i.nombre, 'cantidad', i.cantidad, 'precio', i.precio) order by i.id), '[]')
              from ticket_items i where i.ticket_id = coalesce(f.ticket_id, (select a.ticket_id from facturas a where a.id = f.asociada_id))))
  from facturas f cross join facturacion e
  left join tickets t on t.id = coalesce(f.ticket_id, (select a.ticket_id from facturas a where a.id = f.asociada_id))
  where f.codigo = p_codigo and length(p_codigo) >= 12 and f.estado = 'autorizada'
$$;

-- Lo que necesita saber quien cobra (también el mozo, que no ve la configuración)
create or replace function facturacion_estado() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('activa', activa and cuit is not null and punto_venta is not null, 'facturar_siempre', facturar_siempre,
                            'tope', tope_identificar, 'ambiente', ambiente)
  from facturacion where id = 1 and es_salon()
$$;

-- ---------------------------------------------------------------------
-- Chichito: ventas sin factura, certificado por vencer y modo prueba
-- ---------------------------------------------------------------------
create or replace function sugerencias_facturacion() returns setof jsonb
language plpgsql stable security definer set search_path = public as $$
declare e facturacion; n int; v_vence timestamptz;
begin
  if not es_gestion() then return; end if;
  select * into e from facturacion where id = 1;
  if not e.activa then return; end if;
  select count(*) into n from tickets t where t.jornada >= jornada_actual() - 3 and t.total > 0
    and not exists (select 1 from facturas f where f.ticket_id = t.id and f.tipo = 11 and f.estado = 'autorizada' and not f.anulada and f.ambiente = e.ambiente);
  if n > 0 then return next jsonb_build_object('tema', 'sin-factura', 'clave', 'sin-factura-' || n, 'prioridad', 1,
    'titulo', 'Ventas sin factura',
    'texto', format(case when n = 1 then 'Hay una mesa cobrada sin factura en los últimos días. Hacela desde la Caja.'
                         else 'Hay %s mesas cobradas sin factura en los últimos días. Hacelas desde la Caja.' end, n),
    'boton', 'Ir a la caja', 'ir', '/caja'); end if;
  v_vence := case when e.ambiente = 'produccion' then e.vence_produccion else e.vence_homologacion end;
  if v_vence is not null and v_vence < now() + interval '30 days' then return next jsonb_build_object('tema', 'certificado', 'clave', 'cert-' || v_vence::date, 'prioridad', 1,
    'titulo', 'Certificado de ARCA',
    'texto', format('El certificado para facturar vence el %s. Pedile al contador uno nuevo con el mismo pedido (CSR) y cargalo en Facturación.', to_char(v_vence at time zone zona(), 'DD/MM/YYYY')),
    'boton', 'Ir a Facturación', 'ir', '/admin/facturacion'); end if;
  if e.ambiente = 'homologacion' then return next jsonb_build_object('tema', 'factura-prueba', 'clave', 'factura-prueba', 'prioridad', 3,
    'titulo', 'Facturando en modo prueba',
    'texto', 'Las facturas salen contra el ambiente de prueba de ARCA: no valen. Cuando esté todo bien, pasá a producción en Facturación.',
    'boton', 'Ir a Facturación', 'ir', '/admin/facturacion'); end if;
end $$;

create or replace function sugerencias_ayudante(p_area text default null) returns setof jsonb
language sql stable security definer set search_path = public as $$
  select * from sugerencias_reservas() union all select * from sugerencias_facturacion() union all select * from sugerencias_base(p_area)
$$;

revoke execute on function factura_publica(text), facturacion_estado(), sugerencias_facturacion(), sugerencias_ayudante(text) from public, anon;
grant execute on function facturacion_estado() to authenticated, service_role;
grant execute on function factura_publica(text) to anon, authenticated, service_role;
grant execute on function sugerencias_ayudante(text) to authenticated, service_role;
grant execute on function sugerencias_facturacion() to service_role;

-- >>> 20261112000008_sin_factura.sql
-- =====================================================================
-- Última Vuelta · Ventas que no se facturan
--   Al cobrar se puede elegir no hacer factura: el ticket queda marcado "sin factura" a propósito
--   y no aparece como pendiente ni en los avisos de Chichito. Se puede facturar después igual.
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor (una vez).
-- =====================================================================

alter table tickets add column sin_factura boolean not null default false;

-- Marcar o desmarcar un ticket (quien puede cobrar)
create or replace function ticket_sin_factura(p_ticket bigint, p_valor boolean default true) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform exigir(es_salon(), 'Tu usuario no puede cambiar esto.');
  perform exigir(not coalesce(p_valor, true) or not exists (select 1 from facturas f where f.ticket_id = p_ticket and f.tipo = 11 and f.estado = 'autorizada' and not f.anulada),
                 'Esa mesa ya tiene factura. Para sacársela, anulala con nota de crédito.');
  update tickets set sin_factura = coalesce(p_valor, true) where id = p_ticket;
  perform exigir(found, 'No encontramos ese cobro.');
end $$;

-- Chichito: solo cuenta las que quedaron sin factura sin querer
create or replace function sugerencias_facturacion() returns setof jsonb
language plpgsql stable security definer set search_path = public as $$
declare e facturacion; n int; v_vence timestamptz;
begin
  if not es_gestion() then return; end if;
  select * into e from facturacion where id = 1;
  if not e.activa then return; end if;
  select count(*) into n from tickets t where t.jornada >= jornada_actual() - 3 and t.total > 0 and not t.sin_factura
    and not exists (select 1 from facturas f where f.ticket_id = t.id and f.tipo = 11 and f.estado = 'autorizada' and not f.anulada and f.ambiente = e.ambiente);
  if n > 0 then return next jsonb_build_object('tema', 'sin-factura', 'clave', 'sin-factura-' || n, 'prioridad', 1,
    'titulo', 'Facturas pendientes',
    'texto', format(case when n = 1 then 'Hay una mesa cobrada a la que no le salió la factura. Hacela desde la Caja (o marcala sin factura).'
                         else 'Hay %s mesas cobradas a las que no les salió la factura. Hacelas desde la Caja (o marcalas sin factura).' end, n),
    'boton', 'Ir a la caja', 'ir', '/caja'); end if;
  v_vence := case when e.ambiente = 'produccion' then e.vence_produccion else e.vence_homologacion end;
  if v_vence is not null and v_vence < now() + interval '30 days' then return next jsonb_build_object('tema', 'certificado', 'clave', 'cert-' || v_vence::date, 'prioridad', 1,
    'titulo', 'Certificado de ARCA',
    'texto', format('El certificado para facturar vence el %s. Pedile al contador uno nuevo con el mismo pedido (CSR) y cargalo en Facturación.', to_char(v_vence at time zone zona(), 'DD/MM/YYYY')),
    'boton', 'Ir a Facturación', 'ir', '/admin/facturacion'); end if;
  if e.ambiente = 'homologacion' then return next jsonb_build_object('tema', 'factura-prueba', 'clave', 'factura-prueba', 'prioridad', 3,
    'titulo', 'Facturando en modo prueba',
    'texto', 'Las facturas salen contra el ambiente de prueba de ARCA: no valen. Cuando esté todo bien, pasá a producción en Facturación.',
    'boton', 'Ir a Facturación', 'ir', '/admin/facturacion'); end if;
end $$;

revoke execute on function ticket_sin_factura(bigint, boolean), sugerencias_facturacion() from public, anon;
grant execute on function ticket_sin_factura(bigint, boolean) to authenticated, service_role;
grant execute on function sugerencias_facturacion() to service_role;

-- >>> 20261112000009_anular_compra.sql
-- =====================================================================
-- Última Vuelta · Anular una compra mal cargada
--   Saca del stock lo que había sumado, vuelve el costo del artículo al de la compra anterior
--   (si nadie lo cambió después) y borra el gasto que había dejado.
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor (una vez).
-- =====================================================================

create or replace function anular_compra(p_compra bigint) returns jsonb
language plpgsql security definer set search_path = public as $$
declare m record; v_prev numeric; v_n int := 0; v_total numeric;
begin
  perform exigir(es_gestion(), 'Solo dueños y encargados anulan compras.');
  select total into v_total from compras where id = p_compra for update;
  perform exigir(found, 'No encontramos esa compra.');
  for m in select ms.id, ms.insumo_id, ms.cantidad, ms.costo_unit, ms.hora, i.costo
           from movimientos_stock ms join insumos i on i.id = ms.insumo_id
           where ms.compra_id = p_compra and ms.tipo = 'compra' for update of i loop
    -- El costo que tenía antes de esta compra (la compra anterior de ese artículo)
    select costo_unit into v_prev from movimientos_stock
     where insumo_id = m.insumo_id and tipo = 'compra' and costo_unit > 0 and id <> m.id
       and (compra_id is distinct from p_compra) and (hora, id) < (m.hora, m.id)
     order by hora desc, id desc limit 1;
    update insumos set cantidad = cantidad - m.cantidad,
                       costo = case when v_prev is not null and costo = m.costo_unit then v_prev else costo end
     where id = m.insumo_id;
    v_n := v_n + 1;
  end loop;
  delete from movimientos_stock where compra_id = p_compra;
  delete from gastos where compra_id = p_compra and origen = 'compra';
  delete from compras where id = p_compra;
  return jsonb_build_object('articulos', v_n, 'total', v_total);
end $$;

revoke execute on function anular_compra(bigint) from public, anon;
grant execute on function anular_compra(bigint) to authenticated, service_role;

-- >>> 20261112000010_pedidos.sql
-- =====================================================================
-- Última Vuelta · Circuito de pedidos y cobro, afinado
--   Cobro: pagar con varios medios, propina, "invita la casa".
--   Corregir: sacar un producto ya enviado (con motivo), pasar productos a otra mesa, separar la cuenta.
--   Sin mesa: para llevar, delivery y barra, con el nombre del cliente.
--   Todo lo que se saca, se invita o se pasa queda registrado para los dueños.
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor (una vez).
-- =====================================================================

-- ---------------------------------------------------------------------
-- Tablas
-- ---------------------------------------------------------------------
alter table tickets add column if not exists propina numeric(14,2) not null default 0 check (propina >= 0);
alter table tickets add column if not exists mesa_nombre text;          -- "Para llevar · Juan", "Delivery · Ana"…

-- Cómo se pagó cada ticket (puede ser con más de un medio). La propina va incluida en los pagos.
create table if not exists ticket_pagos (
  id        bigint generated always as identity primary key,
  ticket_id bigint not null references tickets(id) on delete cascade,
  medio     text not null references medios_pago(nombre) on update cascade,
  monto     numeric(14,2) not null check (monto > 0)
);
create index if not exists ticket_pagos_ticket_idx on ticket_pagos (ticket_id);
alter table ticket_pagos enable row level security;
drop policy if exists ticket_pagos_gestion on ticket_pagos;
create policy ticket_pagos_gestion on ticket_pagos for all using ((select es_gestion())) with check ((select es_gestion()));

-- Los pagos de cada ticket. Los tickets viejos (de antes de esto) tienen un solo medio: el del ticket.
-- monto: la plata que entró (con la propina) · venta: la parte que es venta (sin la propina)
create or replace view pagos_ticket with (security_invoker = true) as
select t.id ticket_id, t.jornada, coalesce(p.medio, t.medio) medio, coalesce(p.monto, t.total + t.propina) monto,
       round(coalesce(p.monto, t.total + t.propina) * case when t.total + t.propina > 0 then t.total / (t.total + t.propina) else 1 end, 2) venta
from tickets t left join ticket_pagos p on p.ticket_id = t.id;
revoke all on pagos_ticket from anon;
grant select on pagos_ticket to authenticated, service_role;

alter table pedido_items add column if not exists cortesia boolean not null default false;
alter table ticket_items add column if not exists cortesia boolean not null default false;

-- Lo que se sacó, se invitó o se pasó de mesa (para control)
create table if not exists pedido_cambios (
  id         bigint generated always as identity primary key,
  hora       timestamptz not null default now(),
  jornada    date not null,
  mesa       text not null,
  tipo       text not null check (tipo in ('sacado', 'invitado', 'pasado')),
  nombre     text not null,
  cantidad   int not null,
  importe    numeric(14,2) not null default 0,
  motivo     text,
  usuario_id uuid references perfiles(id) on delete set null,
  usuario    text
);
create index if not exists pedido_cambios_jornada_idx on pedido_cambios (jornada);
alter table pedido_cambios enable row level security;
drop policy if exists pedido_cambios_gestion on pedido_cambios;
create policy pedido_cambios_gestion on pedido_cambios for select using ((select es_gestion()));

-- Cuentas sin mesa: se crean al abrirlas y se apagan al cobrarlas
alter table mesas add column if not exists tipo text not null default 'mesa';
alter table mesas add column if not exists nombre text;
alter table mesas add column if not exists telefono text;
alter table mesas add column if not exists direccion text;
alter table mesas add column if not exists temporal boolean not null default false;
do $$ begin
  alter table mesas add constraint mesas_tipo_check check (tipo in ('mesa', 'llevar', 'delivery', 'barra', 'aparte'));
exception when duplicate_object then null; end $$;

do $$ begin alter publication supabase_realtime add table pedido_cambios; exception when duplicate_object then null; end $$;

-- ---------------------------------------------------------------------
-- Ayudas
-- ---------------------------------------------------------------------
-- Cómo se llama la mesa o la cuenta en pantalla y en el ticket
create or replace function nombre_mesa(m mesas) returns text
language sql stable set search_path = public as $$
  select case m.tipo when 'mesa' then 'Mesa ' || m.numero when 'llevar' then 'Para llevar · ' || coalesce(m.nombre, '')
                     when 'delivery' then 'Delivery · ' || coalesce(m.nombre, '') when 'barra' then 'Barra · ' || coalesce(m.nombre, '')
                     else coalesce(m.nombre, 'Cuenta aparte') end
$$;

-- Después de sacar o pasar ítems: si el pedido quedó vacío se borra; si no, cada estación queda solo si tiene ítems
create or replace function ajustar_pedido(p_pedido bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from pedido_items where pedido_id = p_pedido) then
    delete from pedidos where id = p_pedido and ticket_id is null; return;
  end if;
  update pedidos set
    est_cocina = case when exists (select 1 from pedido_items where pedido_id = p_pedido and estacion = 'cocina') then coalesce(est_cocina, 'pendiente'::estado_comanda) end,
    est_barra  = case when exists (select 1 from pedido_items where pedido_id = p_pedido and estacion = 'barra')  then coalesce(est_barra,  'pendiente'::estado_comanda) end
  where id = p_pedido;
end $$;

-- Una cuenta sin mesa que se quedó sin nada (se sacó o se pasó todo) se cierra sola
create or replace function cerrar_si_vacia(p_mesa bigint) returns void
language sql security definer set search_path = public as $$
  update mesas set estado = 'libre', abierta = null, comensales = null, mozo_id = null, activa = false
  where id = p_mesa and temporal and activa and not exists (select 1 from pedidos where mesa_id = p_mesa and ticket_id is null)
$$;

create or replace function anotar_cambio(m mesas, p_tipo text, p_nombre text, p_cantidad int, p_importe numeric, p_motivo text) returns void
language sql security definer set search_path = public as $$
  insert into pedido_cambios (jornada, mesa, tipo, nombre, cantidad, importe, motivo, usuario_id, usuario)
  values (jornada_actual(), nombre_mesa(m), p_tipo, p_nombre, p_cantidad, coalesce(p_importe, 0), nullif(trim(coalesce(p_motivo, '')), ''),
          auth.uid(), (select nombre from perfiles where id = auth.uid()))
$$;

-- ---------------------------------------------------------------------
-- Sin mesa: para llevar, delivery, barra (y "cuenta aparte" al separar)
-- ---------------------------------------------------------------------
create or replace function abrir_cuenta(p_tipo text, p_nombre text, p_telefono text default null, p_direccion text default null, p_comensales int default null)
returns bigint language plpgsql security definer set search_path = public as $$
declare v_id bigint; v_num int;
begin
  perform exigir(es_salon(), 'Tu usuario no puede abrir cuentas.');
  perform exigir(p_tipo in ('llevar', 'delivery', 'barra', 'aparte'), 'Elegí para llevar, delivery o barra.');
  perform exigir(length(trim(coalesce(p_nombre, ''))) between 1 and 40, 'Poné un nombre para reconocer el pedido.');
  perform exigir(p_tipo <> 'delivery' or length(trim(coalesce(p_direccion, ''))) >= 3, 'Para delivery poné la dirección.');
  perform pg_advisory_xact_lock(hashtext('abrir_cuenta'));
  select greatest(1000, coalesce(max(numero), 0) + 1) into v_num from mesas;
  insert into mesas (numero, zona, tipo, nombre, telefono, direccion, temporal, activa, estado, abierta, comensales, mozo_id)
  values (v_num, null, p_tipo, trim(p_nombre), nullif(regexp_replace(coalesce(p_telefono, ''), '\D', '', 'g'), ''), nullif(trim(coalesce(p_direccion, '')), ''),
          true, true, 'ocupada', now(), case when p_comensales > 0 then p_comensales end, auth.uid())
  returning id into v_id;
  return v_id;
end $$;

-- Una cuenta sin mesa que se cobra o se cierra desaparece de la pantalla
create or replace function liberar_mesa(p_mesa bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform exigir(es_salon(), 'Tu usuario no puede cambiar mesas.');
  perform exigir(not exists (select 1 from pedidos where mesa_id = p_mesa and ticket_id is null and confirmado),
                 'La mesa tiene pedidos: cobrala o anulá los pedidos primero.');
  delete from pedidos where mesa_id = p_mesa and ticket_id is null;
  delete from llamados where mesa_id = p_mesa;
  update mesas set estado = 'libre', abierta = null, comensales = null, mozo_id = null, activa = activa and not temporal where id = p_mesa;
end $$;

create or replace function mover_mesa(p_desde bigint, p_hacia bigint) returns void
language plpgsql security definer set search_path = public as $$
declare a mesas; b mesas;
begin
  perform exigir(es_salon(), 'Tu usuario no puede cambiar mesas.');
  select * into a from mesas where id = p_desde for update;
  select * into b from mesas where id = p_hacia for update;
  perform exigir(a.id is not null and b.id is not null and b.activa and not b.temporal, 'La mesa no existe.');
  perform exigir(b.estado = 'libre' and not exists (select 1 from pedidos where mesa_id = p_hacia and ticket_id is null),
                 format('La mesa %s no está libre.', b.numero));
  update pedidos set mesa_id = p_hacia where mesa_id = p_desde and ticket_id is null;
  update mesas set estado = case when a.estado = 'libre' then 'ocupada' else a.estado end, abierta = coalesce(a.abierta, now()),
                   comensales = a.comensales, mozo_id = coalesce(a.mozo_id, auth.uid()) where id = p_hacia;
  update mesas set estado = 'libre', abierta = null, comensales = null, mozo_id = null, activa = activa and not temporal where id = p_desde;
  delete from llamados where mesa_id = p_desde;
end $$;

-- ---------------------------------------------------------------------
-- Corregir pedidos ya enviados
-- ---------------------------------------------------------------------
-- Sacar un producto (o parte). Si ya lo están preparando, solo dueños o encargado. Con motivo.
create or replace function sacar_item(p_item bigint, p_cantidad int default null, p_motivo text default null) returns void
language plpgsql security definer set search_path = public as $$
declare i pedido_items; p pedidos; m mesas; v_q int; v_est estado_comanda;
begin
  perform exigir(es_salon(), 'Tu usuario no puede cambiar pedidos.');
  select * into i from pedido_items where id = p_item for update;
  perform exigir(found, 'Ese producto ya no está en el pedido.');
  select * into p from pedidos where id = i.pedido_id for update;
  perform exigir(p.ticket_id is null, 'Esa mesa ya se cobró.');
  select * into m from mesas where id = p.mesa_id;
  v_est := case when i.estacion = 'cocina' then p.est_cocina else p.est_barra end;
  perform exigir(not p.confirmado or es_gestion() or coalesce(v_est, 'pendiente') = 'pendiente',
                 'Ya lo están preparando: pedile a un encargado que lo saque.');
  perform exigir(not p.confirmado or length(trim(coalesce(p_motivo, ''))) >= 3, 'Contá por qué se saca (por ejemplo: se equivocó al pedir).');
  v_q := least(coalesce(p_cantidad, i.cantidad), i.cantidad);
  perform exigir(v_q >= 1, 'Elegí cuántos sacar.');
  if v_q = i.cantidad then delete from pedido_items where id = p_item; else update pedido_items set cantidad = cantidad - v_q where id = p_item; end if;
  if p.confirmado then perform anotar_cambio(m, 'sacado', i.nombre, v_q, v_q * i.precio,
                                            p_motivo || case when coalesce(v_est, 'pendiente') <> 'pendiente' then ' (ya en preparación)' else '' end); end if;
  perform ajustar_pedido(p.id);
  perform cerrar_si_vacia(p.mesa_id);
end $$;

-- Invita la casa: el producto queda en el ticket a $ 0 (se cuenta el costo). Solo dueños o encargado.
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
    insert into pedido_items (pedido_id, producto_id, nombre, cantidad, precio, estacion, nota, cortesia)
    values (i.pedido_id, i.producto_id, i.nombre, v_q, 0, i.estacion, i.nota, true);
  else
    update pedido_items set precio = 0, cortesia = true where id = p_item;
  end if;
  perform anotar_cambio(m, 'invitado', i.nombre, v_q, v_q * i.precio, p_motivo);
end $$;

-- Pasar productos a otra mesa o cuenta (para separar la cuenta o corregir una mesa equivocada).
-- p_items: [{id, cantidad}]. Si la mesa de destino está libre, se abre.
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
      insert into pedido_items (pedido_id, producto_id, nombre, cantidad, precio, estacion, nota, cortesia)
      values (v_nuevo, i.producto_id, i.nombre, v_q, i.precio, i.estacion, i.nota, i.cortesia);
    end if;
    perform anotar_cambio(m, 'pasado', i.nombre, v_q, v_q * i.precio, 'A ' || nombre_mesa(d));
  end loop;
  foreach v_id in array v_tocados loop perform ajustar_pedido(v_id); end loop;
  for v_id in select id from mesas where temporal and activa and id <> p_mesa loop perform cerrar_si_vacia(v_id); end loop;
end $$;

-- ---------------------------------------------------------------------
-- Cobrar con varios medios y propina
-- p_pagos: [{medio, monto}] (si no viene, todo con p_medio). Los pagos suman el total más la propina.
-- ---------------------------------------------------------------------
drop function if exists cobrar_mesa(bigint, text, numeric);
create or replace function cobrar_mesa(p_mesa bigint, p_medio text, p_descuento numeric default 0, p_pagos jsonb default null, p_propina numeric default 0)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  m mesas; v_t bigint; v_sub numeric; v_tot numeric; v_j date := jornada_caja(); r record; x jsonb; v_suma numeric := 0; v_medio text; v_prop numeric := round(coalesce(p_propina, 0), 2);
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
  v_tot := round(v_sub * (1 - p_descuento / 100), 2);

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

  insert into tickets (jornada, mesa_numero, mesa_nombre, mesa_abierta, comensales, mozo_id, mozo_nombre, subtotal, descuento_pct, total, propina, medio, cobrado_por,
                       min_cocina, min_barra)
  select v_j, case when m.tipo = 'mesa' then m.numero end, case when m.tipo <> 'mesa' then nombre_mesa(m) end, m.abierta, m.comensales, m.mozo_id,
         (select nombre from perfiles where id = m.mozo_id), v_sub, p_descuento, v_tot, v_prop, v_medio, auth.uid(),
         coalesce(array_agg(round(extract(epoch from p.t_cocina_listo - p.creado) / 60)::int) filter (where p.t_cocina_listo is not null), '{}'),
         coalesce(array_agg(round(extract(epoch from p.t_barra_listo  - p.creado) / 60)::int) filter (where p.t_barra_listo  is not null), '{}')
  from pedidos p where p.mesa_id = p_mesa and p.ticket_id is null and p.confirmado
  returning id into v_t;

  insert into ticket_pagos (ticket_id, medio, monto)
  select v_t, e->>'medio', sum((e->>'monto')::numeric) from jsonb_array_elements(p_pagos) e where (e->>'monto')::numeric > 0 group by 2;

  insert into ticket_items (ticket_id, producto_id, nombre, categoria, cantidad, precio, costo_unit, cortesia)
  select v_t, i.producto_id, i.nombre, c.nombre, sum(i.cantidad), i.precio, coalesce(costo_receta(i.producto_id), 0), i.cortesia
  from pedido_items i join pedidos p on p.id = i.pedido_id
  left join productos pr on pr.id = i.producto_id left join categorias c on c.id = pr.categoria_id
  where p.mesa_id = p_mesa and p.ticket_id is null and p.confirmado
  group by i.producto_id, i.nombre, c.nombre, i.precio, i.cortesia;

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
  delete from llamados where mesa_id = p_mesa;
  update mesas set estado = 'libre', abierta = null, comensales = null, mozo_id = null, activa = activa and not temporal where id = p_mesa;

  return jsonb_build_object('id', v_t, 'total', v_tot, 'subtotal', v_sub, 'propina', v_prop, 'medio', v_medio, 'mesa', nombre_mesa(m));
end $$;

-- La plata: ahora sale de los pagos (con propina incluida)
create or replace function saldo_cuenta(p_cuenta bigint, p_hasta date default null) returns numeric
language sql stable security definer set search_path = public as $$
  with c as (select * from cuentas where id = p_cuenta), h as (select coalesce(p_hasta, '9999-12-31'::date) d)
  select (select saldo_inicial from c)
    + coalesce((select sum(t.monto) from pagos_ticket t join medios_pago mp on mp.nombre = t.medio
                where mp.cuenta_id = p_cuenta and t.jornada >= (select desde from c) and t.jornada <= (select d from h)), 0)
    - coalesce((select sum(monto) from gastos where cuenta_id = p_cuenta and estado = 'pagado'
                and pagado_el >= (select desde from c) and pagado_el <= (select d from h)), 0)
    + coalesce((select sum(case when a_cuenta = p_cuenta then monto else -monto end) from movimientos_cuenta
                where (a_cuenta = p_cuenta or (tipo = 'transferencia' and de_cuenta = p_cuenta))
                and fecha >= (select desde from c) and fecha <= (select d from h)), 0)
$$;

create or replace function efectivo_esperado(p_jornada date) returns numeric
language sql stable security definer set search_path = public as $$
  select coalesce((select apertura from jornadas where fecha = p_jornada), 0)
       + coalesce((select sum(t.monto) from pagos_ticket t join medios_pago mp on mp.nombre = t.medio
                   join cuentas c on c.id = mp.cuenta_id where t.jornada = p_jornada and c.tipo = 'Efectivo'), 0)
       - coalesce((select sum(monto) from gastos where jornada = p_jornada and origen = 'caja'), 0)
$$;

-- ---------------------------------------------------------------------
-- Tableros: los medios de pago salen de los pagos
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.tickets_filtrados(p_desde date, p_hasta date, p_f jsonb DEFAULT '{}'::jsonb)
 RETURNS TABLE(id bigint, jornada date, hora timestamp with time zone, total numeric, comensales integer, mozo_id uuid, mozo_nombre text, medio text, mesa_abierta timestamp with time zone, min_cocina integer[], min_barra integer[], unidades bigint, costo numeric)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  with t as (
    select * from tickets t
    where t.jornada between p_desde and p_hasta
      and (p_f->>'mozo' is null or coalesce(t.mozo_id::text, 'sin') = p_f->>'mozo')
      and (p_f->>'medio' is null or exists (select 1 from pagos_ticket pt where pt.ticket_id = t.id and pt.medio = p_f->>'medio'))
      and (p_f->>'dow' is null or extract(dow from t.jornada)::int = (p_f->>'dow')::int)
  ), it as (
    select ti.* from ticket_items ti join t on t.id = ti.ticket_id
    where (p_f->>'categoria' is null or ti.categoria = p_f->>'categoria')
      and (p_f->>'producto' is null or ti.producto_id = (p_f->>'producto')::bigint)
      and (p_f->>'insumo' is null or exists (select 1 from receta_items r where r.producto_id = ti.producto_id and r.insumo_id = (p_f->>'insumo')::bigint))
      and (p_f->>'proveedor' is null or exists (select 1 from receta_items r join insumos i on i.id = r.insumo_id
                                                where r.producto_id = ti.producto_id and i.proveedor_id = (p_f->>'proveedor')::bigint))
  ), filtra_items as (
    select (p_f ?| array['categoria', 'producto', 'insumo', 'proveedor']) si
  )
  select t.id, t.jornada, t.hora,
         case when (select si from filtra_items) then round(sum(it.cantidad * it.precio) * (1 - t.descuento_pct / 100), 2) else t.total end,
         t.comensales, t.mozo_id, t.mozo_nombre, t.medio, t.mesa_abierta, t.min_cocina, t.min_barra,
         sum(it.cantidad), sum(it.cantidad * it.costo_unit)
  from t join it on it.ticket_id = t.id
  group by t.id, t.jornada, t.hora, t.total, t.descuento_pct, t.comensales, t.mozo_id, t.mozo_nombre, t.medio, t.mesa_abierta, t.min_cocina, t.min_barra
$function$;

CREATE OR REPLACE FUNCTION public.tablero_ventas(p_desde date, p_hasta date, p_f jsonb DEFAULT '{}'::jsonb, p_comparar boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare n int := p_hasta - p_desde + 1; pd date := p_desde - n; ph date := p_desde - 1; r jsonb;
begin
  perform exigir(es_gestion(), 'Los tableros son para dueños y encargados.');
  p_f := jsonb_strip_nulls(coalesce(p_f, '{}'));
  with t as (select * from tickets_filtrados(p_desde, p_hasta, p_f)),
       tp as (select * from tickets_filtrados(pd, ph, p_f) where p_comparar),
       it as (select ti.*, t.jornada, t.hora from ticket_items ti join t on t.id = ti.ticket_id
              where (p_f->>'categoria' is null or ti.categoria = p_f->>'categoria')
                and (p_f->>'producto' is null or ti.producto_id = (p_f->>'producto')::bigint)
                and (p_f->>'insumo' is null or exists (select 1 from receta_items x where x.producto_id = ti.producto_id and x.insumo_id = (p_f->>'insumo')::bigint))
                and (p_f->>'proveedor' is null or exists (select 1 from receta_items x join insumos i on i.id = x.insumo_id where x.producto_id = ti.producto_id and i.proveedor_id = (p_f->>'proveedor')::bigint))),
       itp as (select ti.nombre, sum(ti.cantidad) q from ticket_items ti join tp on tp.id = ti.ticket_id
              where (p_f->>'categoria' is null or ti.categoria = p_f->>'categoria')
                and (p_f->>'producto' is null or ti.producto_id = (p_f->>'producto')::bigint) group by 1),
       mc as (select unnest(min_cocina) x from t), mb as (select unnest(min_barra) x from t)
  select jsonb_build_object(
    'kpi', (select jsonb_build_object(
        'ventas', coalesce(sum(total), 0), 'unidades', coalesce(sum(unidades), 0), 'mesas', count(*),
        'ticket_prom', case when count(*) > 0 then round(sum(total) / count(*)) end,
        'cubiertos', coalesce(sum(comensales), 0),
        'por_cubierto', case when sum(comensales) > 0 then round(sum(total) filter (where comensales > 0) / sum(comensales)) end,
        'permanencia', round(avg(extract(epoch from hora - mesa_abierta) / 60) filter (where mesa_abierta is not null and hora - mesa_abierta < interval '10 hours')),
        'cocina_prom', (select round(avg(x)) from mc), 'cocina_tarde', (select round(100.0 * count(*) filter (where x > split_part(param('alerta_cocina', '15,25'), ',', 2)::int) / nullif(count(*), 0)) from mc),
        'barra_prom',  (select round(avg(x)) from mb), 'barra_tarde',  (select round(100.0 * count(*) filter (where x > split_part(param('alerta_barra', '5,10'), ',', 2)::int) / nullif(count(*), 0)) from mb))
      from t),
    'prev', case when p_comparar then (select jsonb_build_object(
        'ventas', coalesce(sum(total), 0), 'unidades', coalesce(sum(unidades), 0), 'mesas', count(*),
        'ticket_prom', case when count(*) > 0 then round(sum(total) / count(*)) end,
        'por_cubierto', case when sum(comensales) > 0 then round(sum(total) filter (where comensales > 0) / sum(comensales)) end) from tp) end,
    'serie', serie_ventas(p_desde, p_hasta, p_f),
    'calor', (select coalesce(jsonb_agg(jsonb_build_object('dow', d, 'h', h, 'v', v)), '[]') from
               (select extract(dow from jornada)::int d, hora_local(hora) h, sum(total) v from t group by 1, 2) z),
    'por_dia', (select coalesce(jsonb_agg(jsonb_build_object('dow', d, 'v', round(v / dias))), '[]') from
               (select extract(dow from jornada)::int d, sum(total) v, count(distinct jornada) dias from t group by 1) z),
    'mozos', (select coalesce(jsonb_agg(jsonb_build_object('id', mozo_id, 'nombre', coalesce(nombre, 'Sin mozo'), 'mesas', nm, 'vendido', v, 'cubiertos', c) order by v desc), '[]') from
               (select mozo_id, max(mozo_nombre) nombre, count(*) nm, sum(total) v, sum(comensales) c from t group by mozo_id) z),
    'productos', (select coalesce(jsonb_agg(jsonb_build_object('nombre', nombre, 'categoria', categoria, 'unidades', q, 'vendido', v,
                   'antes', (select q from itp where itp.nombre = z.nombre)) order by v desc), '[]') from
               (select nombre, max(categoria) categoria, sum(cantidad) q, sum(cantidad * precio) v from it group by nombre limit 60) z),
    'categorias', (select coalesce(jsonb_agg(jsonb_build_object('nombre', c, 'v', v) order by v desc), '[]') from
               (select coalesce(categoria, 'Otros') c, sum(cantidad * precio) v from it group by 1) z),
    'medios', (select coalesce(jsonb_agg(jsonb_build_object('nombre', medio, 'v', v) order by v desc), '[]') from
               (select pt.medio, round(sum(pt.venta * case when tt.total > 0 then t.total / tt.total else 1 end)) v
                from t join tickets tt on tt.id = t.id join pagos_ticket pt on pt.ticket_id = t.id group by 1) z)
  ) into r;
  return r;
end $function$;

CREATE OR REPLACE FUNCTION public.tablero_finanzas(p_desde date, p_hasta date, p_f jsonb DEFAULT '{}'::jsonb, p_comparar boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare n int := p_hasta - p_desde + 1; pd date := p_desde - n; ph date := p_desde - 1; r jsonb; v_hoy date := hoy_local();
begin
  perform exigir(es_gestion(), 'Los tableros son para dueños y encargados.');
  p_f := jsonb_strip_nulls(coalesce(p_f, '{}'));
  with v as (select t.jornada f, t.medio, t.venta total from pagos_ticket t join medios_pago mp on mp.nombre = t.medio
             where t.jornada between pd and p_hasta and (p_f->>'cuenta' is null or mp.cuenta_id = (p_f->>'cuenta')::bigint)),
       g as (select g.*, p.nombre prov from gastos g left join proveedores p on p.id = g.proveedor_id
             where g.fecha between pd and p_hasta
               and (p_f->>'gcat' is null or g.categoria = p_f->>'gcat')
               and (p_f->>'proveedor' is null or g.proveedor_id = (p_f->>'proveedor')::bigint)
               and (p_f->>'cuenta' is null or g.cuenta_id = (p_f->>'cuenta')::bigint)),
       pend as (select g.*, p.nombre prov from gastos g left join proveedores p on p.id = g.proveedor_id where g.estado = 'pendiente'
               and (p_f->>'gcat' is null or g.categoria = p_f->>'gcat') and (p_f->>'proveedor' is null or g.proveedor_id = (p_f->>'proveedor')::bigint)),
       serie as (
         select case when n <= 45 then to_char(x, 'DD') else to_char(x, 'MM/YY') end l, x d, case when n <= 45 then x else (x + interval '1 month' - interval '1 day')::date end h
         from generate_series(case when n <= 45 then p_desde else date_trunc('month', p_desde)::date end, p_hasta,
                              case when n <= 45 then interval '1 day' else interval '1 month' end) x)
  select jsonb_build_object(
    'solo_gastos', p_f ?| array['gcat', 'proveedor'],
    'kpi', jsonb_build_object('ventas', (select coalesce(sum(total), 0) from v where f between p_desde and p_hasta),
                              'gastos', (select coalesce(sum(monto), 0) from g where fecha between p_desde and p_hasta)),
    'prev', case when p_comparar then jsonb_build_object('ventas', (select coalesce(sum(total), 0) from v where f between pd and ph),
                              'gastos', (select coalesce(sum(monto), 0) from g where fecha between pd and ph)) end,
    'serie', (select jsonb_build_object('por', case when n <= 45 then 'dia' else 'mes' end,
               'puntos', coalesce(jsonb_agg(jsonb_build_object('l', s.l,
                 'ventas', (select coalesce(sum(total), 0) from v where f between greatest(s.d, p_desde) and least(s.h, p_hasta)),
                 'gastos', (select coalesce(sum(monto), 0) from g where fecha between greatest(s.d, p_desde) and least(s.h, p_hasta))) order by s.d), '[]'))
              from serie s),
    'categorias', (select coalesce(jsonb_agg(jsonb_build_object('nombre', c, 'periodo', a, 'anterior', b) order by a desc, b desc), '[]') from
               (select categoria c, sum(monto) filter (where fecha >= p_desde) a, coalesce(sum(monto) filter (where fecha <= ph), 0) b
                from g group by 1) z where coalesce(a, 0) > 0 or (p_comparar and b > 0)),
    'detalle', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'fecha', fecha, 'concepto', concepto, 'categoria', categoria, 'proveedor', prov,
                 'estado', estado, 'vence', vence, 'cuenta', (select nombre from cuentas where id = z.cuenta_id), 'monto', monto) order by fecha desc, id desc), '[]')
               from (select * from g where fecha between p_desde and p_hasta order by fecha desc, id desc limit 150) z),
    'medios', (select coalesce(jsonb_agg(jsonb_build_object('nombre', medio, 'cuenta', (select c.nombre from medios_pago mp join cuentas c on c.id = mp.cuenta_id where mp.nombre = z.medio), 'v', s) order by s desc), '[]')
               from (select medio, sum(total) s from v where f between p_desde and p_hasta group by 1) z),
    'proximos', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'concepto', concepto, 'proveedor', prov, 'categoria', categoria, 'vence', vence, 'monto', monto) order by vence nulls first), '[]')
               from (select * from pend order by vence nulls first limit 15) z),
    'disponible', case when p_f->>'cuenta' is not null then saldo_cuenta((p_f->>'cuenta')::bigint) else (select coalesce(sum(saldo_cuenta(id)), 0) from cuentas where activa) end,
    'a_pagar', (select coalesce(sum(monto), 0) from pend),
    'vencidos', (select count(*) from pend where vence < v_hoy),
    'a_pagar_30', (select coalesce(sum(monto), 0) from pend where vence is null or vence <= v_hoy + 30)
  ) into r;
  return r;
end $function$;


-- ---------------------------------------------------------------------
-- Permisos
-- ---------------------------------------------------------------------
revoke execute on function ajustar_pedido(bigint), cerrar_si_vacia(bigint), anotar_cambio(mesas, text, text, int, numeric, text) from public, anon, authenticated;
grant execute on function nombre_mesa(mesas), abrir_cuenta(text, text, text, text, int), sacar_item(bigint, int, text), invitar_item(bigint, int, text),
  pasar_items(jsonb, bigint), cobrar_mesa(bigint, text, numeric, jsonb, numeric), liberar_mesa(bigint), mover_mesa(bigint, bigint) to authenticated, service_role;
revoke execute on function abrir_cuenta(text, text, text, text, int), sacar_item(bigint, int, text), invitar_item(bigint, int, text),
  pasar_items(jsonb, bigint), cobrar_mesa(bigint, text, numeric, jsonb, numeric) from public, anon;

-- >>> 20261122000011_plato_del_dia.sql
-- =====================================================================
-- Última Vuelta · Plato del día
--   Cargar el plato del día en un paso: nombre, qué lleva y precio; la receta la estima Chichito
--   (o se carga a mano) y los artículos que falten se crean solos. El del día anterior se pausa
--   y queda guardado con su receta para volver a ponerlo otro día.
--   Las recetas de cualquier plato también aceptan artículos nuevos.
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor (una vez).
-- =====================================================================

-- Receta: cada ingrediente es un artículo que ya existe {insumo_id, cantidad, cocido}
-- o uno nuevo {nuevo: {nombre, unidad, costo, merma_pct}, cantidad, cocido}, que se crea con stock en cero.
create or replace function guardar_receta(p_producto bigint, p_items jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare
  x jsonb; v_id bigint; v_nombre text;
  v_items jsonb := '[]'::jsonb;
begin
  perform exigir(es_gestion(), 'Solo dueños y encargados cambian recetas.');
  perform exigir(exists (select 1 from productos where id = p_producto), 'El plato no existe.');
  for x in select * from jsonb_array_elements(coalesce(p_items, '[]'::jsonb)) loop
    continue when coalesce((x->>'cantidad')::numeric, 0) <= 0;
    v_id := (x->>'insumo_id')::bigint;
    if v_id is null and jsonb_typeof(x->'nuevo') = 'object' then
      v_nombre := btrim(regexp_replace(x->'nuevo'->>'nombre', '\s+', ' ', 'g'));
      perform exigir(coalesce(length(v_nombre), 0) between 2 and 80, 'Poné el nombre de cada artículo nuevo.');
      select id into v_id from insumos where lower(nombre) = lower(v_nombre);
      if v_id is null then
        insert into insumos (nombre, unidad, costo, merma_pct)
        values (upper(left(v_nombre, 1)) || substr(v_nombre, 2), coalesce(nullif(btrim(x->'nuevo'->>'unidad'), ''), 'kg'),
                greatest(coalesce((x->'nuevo'->>'costo')::numeric, 0), 0), least(greatest(coalesce((x->'nuevo'->>'merma_pct')::numeric, 0), 0), 90))
        returning id into v_id;
      else
        update insumos set activo = true where id = v_id and not activo;
      end if;
    end if;
    perform exigir(v_id is not null and exists (select 1 from insumos where id = v_id), 'Hay un ingrediente sin artículo.');
    v_items := v_items || jsonb_build_object('insumo_id', v_id, 'cantidad', (x->>'cantidad')::numeric, 'cocido', coalesce((x->>'cocido')::boolean, false));
  end loop;
  delete from receta_items where producto_id = p_producto;
  insert into receta_items (producto_id, insumo_id, cantidad, cocido)
  select p_producto, (e->>'insumo_id')::bigint, sum((e->>'cantidad')::numeric), bool_or((e->>'cocido')::boolean)
  from jsonb_array_elements(v_items) e group by 2;
end $$;

-- La categoría del plato del día (va primera en la carta). La crea si no está.
create or replace function categoria_plato_del_dia() returns bigint
language plpgsql security definer set search_path = public as $$
declare v bigint;
begin
  select id into v from categorias where nombre = 'Plato del día';
  if v is null then
    insert into categorias (nombre, estacion, orden) values ('Plato del día', 'cocina', 0) returning id into v;
  end if;
  return v;
end $$;

-- Cargar (o volver a poner) el plato del día. p_producto: uno que ya se hizo antes, para reusarlo.
-- p_items null: deja la receta que tenía. Devuelve el id del plato.
create or replace function guardar_plato_del_dia(p_nombre text, p_descripcion text, p_precio numeric, p_items jsonb default null,
                                                 p_sacar_anterior boolean default true, p_producto bigint default null) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_cat bigint; v_id bigint; v_nombre text := btrim(regexp_replace(coalesce(p_nombre, ''), '\s+', ' ', 'g'));
begin
  perform exigir(es_gestion(), 'Solo dueños y encargados cargan el plato del día.');
  perform exigir(length(v_nombre) between 2 and 80, 'Poné el nombre del plato.');
  perform exigir(coalesce(p_precio, -1) >= 0, 'Poné el precio.');
  v_cat := categoria_plato_del_dia();
  update categorias set activa = true where id = v_cat and not activa;
  v_id := p_producto;
  if v_id is null then   -- si ya se hizo uno con el mismo nombre, se reusa
    select id into v_id from productos where categoria_id = v_cat and lower(nombre) = lower(v_nombre) order by id desc limit 1;
  end if;
  if v_id is null then
    insert into productos (nombre, descripcion, categoria_id, precio, estacion)
    values (v_nombre, nullif(btrim(p_descripcion), ''), v_cat, p_precio, 'cocina') returning id into v_id;
  else
    update productos set nombre = v_nombre, descripcion = nullif(btrim(p_descripcion), ''), precio = p_precio, categoria_id = v_cat, activo = true
    where id = v_id;
    perform exigir(found, 'Ese plato ya no existe.');
  end if;
  if p_items is not null then perform guardar_receta(v_id, p_items); end if;
  if p_sacar_anterior then
    update productos set activo = false where categoria_id = v_cat and activo and id <> v_id;
  end if;
  return v_id;
end $$;

revoke execute on function categoria_plato_del_dia() from public, anon, authenticated;
grant execute on function guardar_receta(bigint, jsonb), guardar_plato_del_dia(text, text, numeric, jsonb, boolean, bigint) to authenticated, service_role;
revoke execute on function guardar_receta(bigint, jsonb), guardar_plato_del_dia(text, text, numeric, jsonb, boolean, bigint) from public, anon;

-- >>> 20261122000012_semana_platos.sql
-- =====================================================================
-- Última Vuelta · La semana de platos del día
--   Se planifica qué plato del día va cada día y cuántas porciones (la app sugiere según lo vendido).
--   Con eso: el plato se pone solo en la carta el día que toca, la lista de compras suma lo que lleva,
--   y se ve lo que hay que comprar para toda la semana.
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor (una vez), después del 06.
-- =====================================================================

create table if not exists platos_semana (
  fecha       date primary key,                                   -- la jornada
  producto_id bigint not null references productos(id) on delete cascade,
  porciones   int not null check (porciones between 1 and 500),
  aplicado    boolean not null default false,                     -- ya se puso en la carta ese día
  usuario_id  uuid references perfiles(id) on delete set null,
  creado      timestamptz not null default now()
);
alter table platos_semana enable row level security;
drop policy if exists platos_semana_leer on platos_semana;
drop policy if exists platos_semana_gestion on platos_semana;
create policy platos_semana_leer    on platos_semana for select using ((select es_salon()));
create policy platos_semana_gestion on platos_semana for all using ((select es_gestion())) with check ((select es_gestion()));
revoke all on platos_semana from anon;
grant select, insert, update, delete on platos_semana to authenticated;

-- ¿Ese día está cerrado? (Configuración → días que no abren)
create or replace function dia_cerrado(p_fecha date) returns boolean
language sql stable security definer set search_path = public as $$
  select extract(dow from p_fecha)::int::text = any (string_to_array(replace(param('dias_cerrado', ''), ' ', ''), ','))
$$;

-- Porciones de plato del día que se suelen vender ese día de la semana (últimas 4 iguales; si no, últimas 14 noches; si no, 15)
create or replace function porciones_plato_sugeridas(p_fecha date) returns int
language plpgsql stable security definer set search_path = public as $$
declare v_cat bigint := (select id from categorias where nombre = 'Plato del día'); v numeric;
begin
  with noches as (
    select t.jornada, coalesce(sum(ti.cantidad) filter (where p.categoria_id = v_cat), 0) n
    from tickets t join ticket_items ti on ti.ticket_id = t.id left join productos p on p.id = ti.producto_id
    where t.jornada < jornada_actual() and t.jornada >= jornada_actual() - 70 group by t.jornada)
  select coalesce(
    (select avg(n) from (select n from noches where extract(dow from jornada) = extract(dow from p_fecha) and n > 0 order by jornada desc limit 4) z),
    (select avg(n) from (select n from noches where n > 0 order by jornada desc limit 14) z)) into v;
  return greatest(1, ceil(coalesce(v, 15)))::int;
end $$;

-- Pone en la carta el plato planificado para hoy (una sola vez por día: si después lo pausan porque se acabó, queda pausado)
create or replace function aplicar_plato_del_dia() returns text
language plpgsql security definer set search_path = public as $$
declare v_plan platos_semana; v_cat bigint := (select id from categorias where nombre = 'Plato del día'); v_nombre text;
begin
  if auth.uid() is null then return null; end if;
  select * into v_plan from platos_semana where fecha = jornada_actual() and not aplicado for update skip locked;
  if not found then return null; end if;
  update productos set activo = (id = v_plan.producto_id) where categoria_id = v_cat and (activo or id = v_plan.producto_id);
  update categorias set activa = true where id = v_cat and not activa;
  update platos_semana set aplicado = true where fecha = v_plan.fecha;
  select nombre into v_nombre from productos where id = v_plan.producto_id;
  return v_nombre;
end $$;

-- Planificar un día: elegir el plato y las porciones. p_producto null: saca el plan de ese día.
create or replace function planificar_plato(p_fecha date, p_producto bigint, p_porciones int default null) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform exigir(es_gestion(), 'Solo dueños y encargados planifican los platos del día.');
  perform exigir(p_fecha >= jornada_actual(), 'Ese día ya pasó.');
  if p_producto is null then delete from platos_semana where fecha = p_fecha; return; end if;
  perform exigir(exists (select 1 from productos p join categorias c on c.id = p.categoria_id where p.id = p_producto and c.nombre = 'Plato del día'),
                 'Elegí un plato del día.');
  perform exigir(coalesce(p_porciones, 1) between 1 and 500, 'Las porciones van de 1 a 500.');
  insert into platos_semana (fecha, producto_id, porciones, usuario_id)
  values (p_fecha, p_producto, coalesce(p_porciones, porciones_plato_sugeridas(p_fecha)), auth.uid())
  on conflict (fecha) do update set
    porciones = coalesce(p_porciones, case when platos_semana.producto_id = excluded.producto_id then platos_semana.porciones else excluded.porciones end),
    aplicado = platos_semana.aplicado and platos_semana.producto_id = excluded.producto_id,
    producto_id = excluded.producto_id, usuario_id = excluded.usuario_id;
  if p_fecha = jornada_actual() then perform aplicar_plato_del_dia(); end if;
end $$;

-- Plato del día: ahora también se puede guardar sin ponerlo en la carta (p_activar false, para planificar)
-- y el que se pone hoy a mano queda como el plan de hoy.
drop function if exists guardar_plato_del_dia(text, text, numeric, jsonb, boolean, bigint);
create or replace function guardar_plato_del_dia(p_nombre text, p_descripcion text, p_precio numeric, p_items jsonb default null,
                                                 p_sacar_anterior boolean default true, p_producto bigint default null,
                                                 p_activar boolean default true) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_cat bigint; v_id bigint; v_nombre text := btrim(regexp_replace(coalesce(p_nombre, ''), '\s+', ' ', 'g'));
begin
  perform exigir(es_gestion(), 'Solo dueños y encargados cargan el plato del día.');
  perform exigir(length(v_nombre) between 2 and 80, 'Poné el nombre del plato.');
  perform exigir(coalesce(p_precio, -1) >= 0, 'Poné el precio.');
  v_cat := categoria_plato_del_dia();
  update categorias set activa = true where id = v_cat and not activa;
  v_id := p_producto;
  if v_id is null then   -- si ya se hizo uno con el mismo nombre, se reusa
    select id into v_id from productos where categoria_id = v_cat and lower(nombre) = lower(v_nombre) order by id desc limit 1;
  end if;
  if v_id is null then
    insert into productos (nombre, descripcion, categoria_id, precio, estacion, activo)
    values (v_nombre, nullif(btrim(p_descripcion), ''), v_cat, p_precio, 'cocina', p_activar) returning id into v_id;
  else
    update productos set nombre = v_nombre, descripcion = nullif(btrim(p_descripcion), ''), precio = p_precio, categoria_id = v_cat,
                         activo = activo or p_activar
    where id = v_id;
    perform exigir(found, 'Ese plato ya no existe.');
  end if;
  if p_items is not null then perform guardar_receta(v_id, p_items); end if;
  if p_activar then
    if p_sacar_anterior then
      update productos set activo = false where categoria_id = v_cat and activo and id <> v_id;
    end if;
    insert into platos_semana (fecha, producto_id, porciones, aplicado, usuario_id)
    values (jornada_actual(), v_id, porciones_plato_sugeridas(jornada_actual()), true, auth.uid())
    on conflict (fecha) do update set aplicado = true,
      porciones = case when platos_semana.producto_id = excluded.producto_id then platos_semana.porciones else excluded.porciones end,
      producto_id = excluded.producto_id;
  end if;
  return v_id;
end $$;

-- La semana: 7 días desde p_desde, con el plan, lo vendido y lo que hay que comprar para lo que falta
create or replace function semana_platos(p_desde date default null) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_desde date := coalesce(p_desde, jornada_actual()); v_hoy date := jornada_actual();
        v_cat bigint := (select id from categorias where nombre = 'Plato del día'); r jsonb;
begin
  perform exigir(es_gestion(), 'La semana de platos es para dueños y encargados.');
  with dias as (select (v_desde + k)::date fecha from generate_series(0, 6) k),
       necesita as (
         select x.insumo_id, sum(ps.porciones * crudo(x.cantidad, x.cocido, i.merma_pct, i.rinde_coccion)) q
         from platos_semana ps join receta_items x on x.producto_id = ps.producto_id join insumos i on i.id = x.insumo_id
         where ps.fecha between greatest(v_desde, v_hoy) and v_desde + 6 group by 1)
  select jsonb_build_object(
    'desde', v_desde, 'hoy', v_hoy,
    'dias', (select jsonb_agg(jsonb_build_object(
        'fecha', d.fecha, 'cerrado', dia_cerrado(d.fecha), 'pasado', d.fecha < v_hoy,
        'producto_id', ps.producto_id, 'porciones', ps.porciones, 'aplicado', ps.aplicado,
        'sugerido', case when d.fecha >= v_hoy and not dia_cerrado(d.fecha) then porciones_plato_sugeridas(d.fecha) end,
        'vendidos', case when d.fecha <= v_hoy and ps.producto_id is not null then
                      (select coalesce(sum(ti.cantidad), 0) from ticket_items ti join tickets t on t.id = ti.ticket_id
                       where t.jornada = d.fecha and ti.producto_id = ps.producto_id) end
      ) order by d.fecha) from dias d left join platos_semana ps on ps.fecha = d.fecha),
    'platos', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'nombre', p.nombre, 'descripcion', p.descripcion, 'precio', p.precio, 'activo', p.activo,
                       'costo', round(costo_receta(p.id), 2), 'con_receta', exists (select 1 from receta_items where producto_id = p.id),
                       'veces', (select count(*) from platos_semana where producto_id = p.id)) order by p.nombre), '[]')
               from productos p where p.categoria_id = v_cat),
    'compras', (select coalesce(jsonb_agg(jsonb_build_object('id', i.id, 'nombre', i.nombre, 'unidad', i.unidad, 'necesita', round(n.q, 3),
                       'hay', i.cantidad, 'pack', i.pack, 'pack_nombre', i.pack_nombre, 'costo', i.costo, 'proveedor', pr.nombre) order by pr.nombre nulls last, i.nombre), '[]')
                from necesita n join insumos i on i.id = n.insumo_id left join proveedores pr on pr.id = i.proveedor_id)
  ) into r;
  return r;
end $$;

-- Previsión de compras: el plato del día ya no se estima por lo vendido (cambia cada día) sino por lo planificado
create or replace function porciones_esperadas(p_fecha date) returns table (producto_id bigint, cantidad numeric)
language plpgsql stable security definer set search_path = public as $$
declare v_dias date[]; v_dow int := extract(dow from p_fecha)::int; v_cat bigint := (select id from categorias where nombre = 'Plato del día');
begin
  if dia_cerrado(p_fecha) then return; end if;
  select array_agg(jornada order by jornada desc) into v_dias from
    (select distinct jornada from tickets where jornada < jornada_actual() and jornada >= jornada_actual() - 70
     and extract(dow from jornada)::int = v_dow order by jornada desc limit 4) z;
  if v_dias is null then
    select array_agg(jornada) into v_dias from
      (select distinct jornada from tickets where jornada < jornada_actual() order by jornada desc limit 14) z;
  end if;
  if v_dias is not null then
    return query
      select ti.producto_id, sum(ti.cantidad)::numeric / array_length(v_dias, 1)
      from ticket_items ti join tickets t on t.id = ti.ticket_id join productos p on p.id = ti.producto_id
      where t.jornada = any (v_dias) and p.categoria_id is distinct from v_cat group by ti.producto_id;
  end if;
  return query select ps.producto_id, ps.porciones::numeric from platos_semana ps where ps.fecha = p_fecha;
end $$;

create or replace function prevision() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_hoy date := jornada_actual(); v_n int := greatest(1, coalesce(nullif(param('cobertura_dias'), '')::int, 3)); r jsonb;
begin
  perform exigir(es_gestion(), 'La previsión es para dueños y encargados.');
  with hoy as (select * from porciones_esperadas(v_hoy)),
       prox as (select pe.* from generate_series(0, v_n - 1) k, lateral porciones_esperadas(v_hoy + k) pe),
       uso_hoy as (select x.insumo_id, sum(h.cantidad * crudo(x.cantidad, x.cocido, i.merma_pct, i.rinde_coccion)) u from hoy h
                   join receta_items x on x.producto_id = h.producto_id join insumos i on i.id = x.insumo_id group by 1),
       uso as (select x.insumo_id, sum(p.cantidad * crudo(x.cantidad, x.cocido, i.merma_pct, i.rinde_coccion)) u from prox p
               join receta_items x on x.producto_id = p.producto_id join insumos i on i.id = x.insumo_id group by 1)
  select jsonb_build_object(
    'historial', exists (select 1 from tickets where jornada < v_hoy) or exists (select 1 from platos_semana where fecha between v_hoy and v_hoy + v_n - 1),
    'dias', v_n,
    'cerrado_hoy', dia_cerrado(v_hoy),
    'dow', extract(dow from v_hoy)::int,
    'platos_hoy', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'nombre', p.nombre, 'estacion', p.estacion, 'cantidad', round(h.cantidad, 1)) order by h.cantidad desc), '[]')
                   from hoy h join productos p on p.id = h.producto_id),
    'insumos_hoy', (select coalesce(jsonb_agg(jsonb_build_object('id', insumo_id, 'uso', round(u, 3)) order by u desc), '[]') from uso_hoy),
    'insumos', (select coalesce(jsonb_object_agg(insumo_id::text, round(u, 3)), '{}') from uso)
  ) into r;
  return r;
end $$;

revoke execute on function dia_cerrado(date), porciones_plato_sugeridas(date), aplicar_plato_del_dia(), planificar_plato(date, bigint, int),
  guardar_plato_del_dia(text, text, numeric, jsonb, boolean, bigint, boolean), semana_platos(date) from public, anon;
grant execute on function dia_cerrado(date), porciones_plato_sugeridas(date), aplicar_plato_del_dia(), planificar_plato(date, bigint, int),
  guardar_plato_del_dia(text, text, numeric, jsonb, boolean, bigint, boolean), semana_platos(date) to authenticated, service_role;

-- >>> 20261126000013_ticket_gastos_fijos.sql
-- =====================================================================
-- Última Vuelta · Ticket, gastos fijos y artículos del local
--   · El ticket de cada cobro se puede imprimir (también el mozo, los de hoy).
--   · Gastos fijos: luz, gas, alquiler, internet… se cargan una vez y cada mes aparece solo el gasto
--     pendiente; al pagarlo se pone el monto de ese mes y de qué caja sale.
--   · Tabla de referencia: artículos de limpieza y descartables, y se pueden agregar propios.
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor (una vez).
-- =====================================================================

-- ---------------------------------------------------------------- ticket
create or replace function ticket_para_imprimir(p_ticket bigint) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare t tickets; r jsonb;
begin
  perform exigir(es_salon() or es_gestion(), 'Tu usuario no puede ver tickets.');
  select * into t from tickets where id = p_ticket;
  perform exigir(found, 'No se encontró el ticket.');
  perform exigir(es_gestion() or t.hora > now() - interval '18 hours', 'Los tickets viejos los reimprime un encargado.');
  select jsonb_build_object(
    't', to_jsonb(t) || jsonb_build_object('ticket_items', coalesce((select jsonb_agg(jsonb_build_object('nombre', nombre, 'cantidad', cantidad, 'precio', precio) order by nombre)
                                                                    from ticket_items where ticket_id = t.id), '[]'::jsonb)),
    'pagos', coalesce((select jsonb_agg(jsonb_build_object('medio', medio, 'monto', monto)) from pagos_ticket where ticket_id = t.id), '[]'::jsonb),
    'local', coalesce((select valor from parametros where clave = 'nombre_local'), 'Última Vuelta'),
    'bajada', coalesce((select valor from parametros where clave = 'bajada_local'), ''))
  into r;
  return r;
end $$;

-- ---------------------------------------------------------------- gastos fijos
create table if not exists gastos_fijos (
  id           bigint generated always as identity primary key,
  concepto     text not null check (length(btrim(concepto)) between 2 and 80),
  categoria    text not null default 'Otros',
  proveedor_id bigint references proveedores(id) on delete set null,
  dia          int not null default 10 check (dia between 1 and 28),   -- día del mes en que vence
  monto        numeric(14,2) check (monto is null or monto >= 0),      -- null: cambia cada mes (luz, gas)
  cuenta_id    bigint references cuentas(id) on delete set null,      -- de dónde se paga normalmente
  activo       boolean not null default true,
  desde        date not null default date_trunc('month', current_date)::date,
  nota         text,
  creado       timestamptz not null default now()
);
alter table gastos_fijos enable row level security;
drop policy if exists gastos_fijos_gestion on gastos_fijos;
create policy gastos_fijos_gestion on gastos_fijos for all using ((select es_gestion())) with check ((select es_gestion()));
grant select, insert, update, delete on gastos_fijos to authenticated;

alter table gastos add column if not exists fijo_id bigint references gastos_fijos(id) on delete set null;
alter table gastos add column if not exists periodo date;   -- el mes (primer día) del gasto fijo
create unique index if not exists gastos_fijo_periodo on gastos (fijo_id, periodo) where fijo_id is not null;

-- Genera los gastos fijos del mes que todavía no están (quedan pendientes, con el vencimiento del mes).
-- Se llama sola al entrar; se puede llamar las veces que sea. Devuelve cuántos creó.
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
  on conflict do nothing;
  get diagnostics n = row_count;
  return n;
end $$;

-- Pagar un gasto: ahora se puede poner el monto (para los que cambian cada mes, como la luz)
drop function if exists pagar_gasto(bigint, bigint, date);
create or replace function pagar_gasto(p_gasto bigint, p_cuenta bigint, p_fecha date default null, p_monto numeric default null) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform exigir(es_gestion(), 'Solo dueños y encargados registran pagos.');
  perform exigir(exists (select 1 from cuentas where id = p_cuenta), 'Elegí de qué cuenta sale la plata.');
  perform exigir(p_monto is null or p_monto > 0, 'Poné el monto que se pagó.');
  update gastos set estado = 'pagado', cuenta_id = p_cuenta, pagado_el = coalesce(p_fecha, hoy_local()), monto = coalesce(p_monto, monto)
  where id = p_gasto and estado = 'pendiente';
  perform exigir(found, 'Ese gasto ya estaba pagado.');
  perform exigir((select monto from gastos where id = p_gasto) > 0, 'Poné el monto que se pagó.');
end $$;

-- ---------------------------------------------------------------- tabla de referencia: limpieza y descartables
-- propia: la agregó el local (se puede editar y borrar)
alter table referencias add column if not exists propia boolean not null default false;

insert into referencias (nombre, grupo, unidad, limpieza_pct, rinde_coccion, porcion, porcion_es, nota) values
  ('Lavandina', 'Limpieza del local', 'L', 0, 1, null, 'limpio', 'Bidón de 5 L'),
  ('Detergente', 'Limpieza del local', 'L', 0, 1, null, 'limpio', 'Bidón de 5 L'),
  ('Desengrasante', 'Limpieza del local', 'L', 0, 1, null, 'limpio', 'Para plancha, campana y parrilla'),
  ('Limpiador de pisos', 'Limpieza del local', 'L', 0, 1, null, 'limpio', null),
  ('Alcohol al 70 %', 'Limpieza del local', 'L', 0, 1, null, 'limpio', null),
  ('Limpiavidrios', 'Limpieza del local', 'L', 0, 1, null, 'limpio', null),
  ('Esponjas', 'Limpieza del local', 'u.', 0, 1, null, 'limpio', null),
  ('Virulana', 'Limpieza del local', 'u.', 0, 1, null, 'limpio', null),
  ('Trapos de piso', 'Limpieza del local', 'u.', 0, 1, null, 'limpio', null),
  ('Rejillas', 'Limpieza del local', 'u.', 0, 1, null, 'limpio', null),
  ('Guantes descartables', 'Limpieza del local', 'u.', 0, 1, null, 'limpio', 'Caja de 100'),
  ('Bolsas de residuo', 'Limpieza del local', 'u.', 0, 1, null, 'limpio', 'Rollo de 10 o 30'),
  ('Papel higiénico', 'Limpieza del local', 'u.', 0, 1, null, 'limpio', 'Rollos'),
  ('Jabón líquido de manos', 'Limpieza del local', 'L', 0, 1, null, 'limpio', null),
  ('Toallas de papel', 'Limpieza del local', 'u.', 0, 1, null, 'limpio', 'Rollos o paquetes'),
  ('Servilletas', 'Descartables y mesa', 'u.', 0, 1, null, 'limpio', 'Paquetes'),
  ('Rollo de cocina', 'Descartables y mesa', 'u.', 0, 1, null, 'limpio', null),
  ('Film', 'Descartables y mesa', 'u.', 0, 1, null, 'limpio', 'Rollo'),
  ('Papel aluminio', 'Descartables y mesa', 'u.', 0, 1, null, 'limpio', 'Rollo'),
  ('Envases para llevar', 'Descartables y mesa', 'u.', 0, 1, null, 'limpio', null),
  ('Cajas de pizza', 'Descartables y mesa', 'u.', 0, 1, null, 'limpio', null),
  ('Bolsas para llevar', 'Descartables y mesa', 'u.', 0, 1, null, 'limpio', null),
  ('Sorbetes', 'Descartables y mesa', 'u.', 0, 1, null, 'limpio', null),
  ('Vasos descartables', 'Descartables y mesa', 'u.', 0, 1, null, 'limpio', null),
  ('Escarbadientes', 'Descartables y mesa', 'u.', 0, 1, null, 'limpio', null),
  ('Velas', 'Descartables y mesa', 'u.', 0, 1, null, 'limpio', null),
  ('Gas envasado', 'Local', 'u.', 0, 1, null, 'limpio', 'Garrafa o tubo'),
  ('Carbón', 'Local', 'kg', 0, 1, null, 'limpio', 'Bolsa de 4 o 10 kg'),
  ('Leña', 'Local', 'kg', 0, 1, null, 'limpio', null)
on conflict (nombre) do nothing;

revoke execute on function ticket_para_imprimir(bigint), generar_gastos_fijos(), pagar_gasto(bigint, bigint, date, numeric) from public, anon;
grant execute on function ticket_para_imprimir(bigint), generar_gastos_fijos(), pagar_gasto(bigint, bigint, date, numeric) to authenticated, service_role;

-- >>> 20261126000014_juntar_mesas_tableros.sql
-- =====================================================================
-- Última Vuelta · Juntar mesas y tableros nuevos
--   · Juntar mesas: cuando viene un grupo grande se juntan varias mesas en una (la principal).
--     Todo se carga y se cobra en la principal; al cobrarla o liberarla, las otras quedan libres solas.
--     El QR de cualquiera de las mesas juntas pide y llama en la principal.
--   · Mesas que más rinden: lo vendido por mesa, por cubierto y por hora ocupada.
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor (una vez).
-- =====================================================================

alter table mesas add column if not exists junta_con bigint references mesas(id) on delete set null;
alter table tickets add column if not exists mesas_juntas int[];   -- las otras mesas que estaban juntas con la cobrada

-- La mesa donde va todo: la principal si está junta, si no la misma
create or replace function mesa_principal(p_mesa bigint) returns bigint
language sql stable security definer set search_path = public as $$
  select coalesce((select junta_con from mesas where id = p_mesa), p_mesa)
$$;

create or replace function juntar_mesas(p_principal bigint, p_otras bigint[]) returns void
language plpgsql security definer set search_path = public as $$
declare pr mesas; o mesas; v_id bigint; v_com int := 0;
begin
  perform exigir(es_salon(), 'Tu usuario no puede juntar mesas.');
  select * into pr from mesas where id = p_principal for update;
  perform exigir(found and pr.activa and not pr.temporal, 'Elegí una mesa del salón.');
  perform exigir(pr.junta_con is null, format('La mesa %s ya está junta con otra: elegí la principal.', pr.numero));
  perform exigir(coalesce(array_length(p_otras, 1), 0) between 1 and 12, 'Elegí con qué mesas se junta.');
  if pr.estado = 'libre' then
    update mesas set estado = 'ocupada', abierta = now(), mozo_id = auth.uid() where id = pr.id returning * into pr;
  end if;
  foreach v_id in array p_otras loop
    continue when v_id = pr.id;
    select * into o from mesas where id = v_id for update;
    perform exigir(found and o.activa and not o.temporal, 'Una de las mesas no es del salón.');
    perform exigir(o.junta_con is null or o.junta_con = pr.id, format('La mesa %s ya está junta con otra.', o.numero));
    perform exigir(not exists (select 1 from mesas where junta_con = o.id), format('La mesa %s tiene otras juntas: juntá todo en esa.', o.numero));
    v_com := v_com + coalesce(o.comensales, 0);
    update mesas set junta_con = pr.id, estado = 'ocupada', abierta = coalesce(o.abierta, pr.abierta), comensales = null,
                     mozo_id = coalesce(o.mozo_id, pr.mozo_id) where id = o.id;
    -- Lo que tenía cargado pasa a la principal
    update pedidos set mesa_id = pr.id where mesa_id = o.id and ticket_id is null;
    if exists (select 1 from llamados where mesa_id = o.id) then
      insert into llamados (mesa_id) values (pr.id) on conflict (mesa_id) do nothing;
      delete from llamados where mesa_id = o.id;
    end if;
  end loop;
  if v_com > 0 then update mesas set comensales = coalesce(comensales, 0) + v_com where id = pr.id; end if;
end $$;

-- Sacar una mesa del grupo (queda libre; lo cargado queda en la principal)
create or replace function separar_mesa(p_mesa bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform exigir(es_salon(), 'Tu usuario no puede separar mesas.');
  update mesas set junta_con = null, estado = 'libre', abierta = null, comensales = null, mozo_id = null
  where id = p_mesa and junta_con is not null;
  perform exigir(found, 'Esa mesa no está junta con otra.');
end $$;

-- Cuando la principal queda libre (se cobró, se liberó o se pasó a otra), las juntas se liberan solas
create or replace function soltar_juntas() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.estado = 'libre' and old.estado <> 'libre' then
    update mesas set junta_con = null, estado = 'libre', abierta = null, comensales = null, mozo_id = null where junta_con = new.id;
  end if;
  return new;
end $$;
drop trigger if exists mesas_soltar_juntas on mesas;
create trigger mesas_soltar_juntas after update of estado on mesas for each row execute function soltar_juntas();

-- Un pedido cargado en una mesa junta va a la principal
create or replace function pedido_a_principal() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  new.mesa_id := mesa_principal(new.mesa_id);
  return new;
end $$;
drop trigger if exists pedidos_a_principal on pedidos;
create trigger pedidos_a_principal before insert or update of mesa_id on pedidos for each row execute function pedido_a_principal();

-- El ticket guarda qué mesas estaban juntas
create or replace function ticket_juntas() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.mesa_numero is not null then
    new.mesas_juntas := (select array_agg(o.numero order by o.numero) from mesas o join mesas p on p.id = o.junta_con
                         where p.numero = new.mesa_numero and p.tipo = 'mesa' and not p.temporal);
  end if;
  return new;
end $$;
drop trigger if exists tickets_juntas on tickets;
create trigger tickets_juntas before insert on tickets for each row execute function ticket_juntas();

-- El QR de una mesa junta pide y llama en la principal
create or replace function pedir_desde_mesa(p_token text, p_items jsonb) returns bigint
language plpgsql security definer set search_path = public as $$
declare m mesas;
begin
  select * into m from mesas where token = p_token and activa;
  perform exigir(found, 'Este QR ya no es válido. Pedile al mozo.');
  select * into m from mesas where id = coalesce(m.junta_con, m.id) for update;
  perform exigir((select count(*) from pedidos where mesa_id = m.id and ticket_id is null and not confirmado) < 3,
                 'Ya hay pedidos esperando que el mozo los confirme. En un momento te atienden.');
  return crear_pedido(m.id, p_items, 'qr', false);
end $$;

create or replace function llamar_mozo(p_token text) returns void
language plpgsql security definer set search_path = public as $$
declare m mesas;
begin
  select * into m from mesas where token = p_token and activa;
  perform exigir(found, 'Este QR ya no es válido.');
  insert into llamados (mesa_id) values (coalesce(m.junta_con, m.id)) on conflict (mesa_id) do nothing;
end $$;

-- ---------------------------------------------------------------- tableros: mesas que más rinden
-- Por mesa del salón: lo vendido, las veces que se ocupó, cubiertos, ticket y por cubierto, el tiempo promedio
-- y la plata por hora ocupada (lo que mejor dice qué mesa rinde). Aparte, lo vendido sin mesa.
create or replace function tablero_mesas(p_desde date, p_hasta date, p_f jsonb default '{}') returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare r jsonb;
begin
  perform exigir(es_gestion(), 'Los tableros son para dueños y encargados.');
  with tf as (select f.*, t.mesa_numero, t.mesa_nombre, t.mesas_juntas from tickets_filtrados(p_desde, p_hasta, coalesce(p_f, '{}')) f join tickets t on t.id = f.id),
  m as (
    select mesa_numero n, count(*) veces, sum(total) vendido, sum(comensales) cubiertos,
           sum(greatest(extract(epoch from hora - mesa_abierta) / 3600, 0.25)) filter (where mesa_abierta is not null) horas,
           avg(extract(epoch from hora - mesa_abierta) / 60) filter (where mesa_abierta is not null) minutos,
           count(*) filter (where mesas_juntas is not null) juntadas
    from tf where mesa_numero is not null group by 1
  ),
  s as (
    select split_part(coalesce(mesa_nombre, 'Cuenta aparte'), ' · ', 1) tipo, count(*) veces, sum(total) vendido from tf where mesa_numero is null group by 1
  )
  select jsonb_build_object(
    'mesas', coalesce((select jsonb_agg(jsonb_build_object('numero', n, 'veces', veces, 'vendido', vendido, 'cubiertos', cubiertos,
                          'ticket', round(vendido / veces), 'por_cubierto', case when cubiertos > 0 then round(vendido / cubiertos) end,
                          'minutos', round(minutos), 'por_hora', case when horas > 0 then round(vendido / horas) end, 'juntadas', juntadas)
                        order by vendido desc) from m), '[]'),
    'sin_mesa', coalesce((select jsonb_agg(jsonb_build_object('tipo', tipo, 'veces', veces, 'vendido', vendido) order by vendido desc) from s), '[]'),
    'total', coalesce((select sum(total) from tf), 0))
  into r;
  return r;
end $$;

revoke execute on function juntar_mesas(bigint, bigint[]), separar_mesa(bigint), tablero_mesas(date, date, jsonb), mesa_principal(bigint) from public, anon;
grant execute on function juntar_mesas(bigint, bigint[]), separar_mesa(bigint), tablero_mesas(date, date, jsonb), mesa_principal(bigint) to authenticated, service_role;
grant execute on function pedir_desde_mesa(text, jsonb), llamar_mozo(text) to anon, authenticated;

-- >>> 20261126000015_registro.sql
-- =====================================================================
-- Última Vuelta · Registro de todo lo que pasa
--   Cada acción queda anotada con quién, cuándo, en qué parte de la app y qué cambió:
--   mesas, pedidos, comandas, cobros, facturas, caja, compras, stock, carta, recetas, gastos,
--   usuarios, configuración, reservas e ingresos a la app.
--   Lo sensible (anulaciones, invitaciones, borrados, cambios de precio, sin factura,
--   ajustes de stock, cambios de usuarios y configuración) queda marcado como importante.
--   Solo lo ven los dueños (admin). Se guarda un año.
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor (una vez).
-- =====================================================================

create table if not exists registro (
  id          bigint generated always as identity primary key,
  hora        timestamptz not null default now(),
  jornada     date not null default jornada_actual(),
  usuario_id  uuid,
  usuario     text not null,
  rol         text,
  area        text not null,
  accion      text not null check (accion in ('alta', 'cambio', 'baja', 'evento')),
  tabla       text,
  fila        text,
  texto       text not null,
  cambios     jsonb,
  importante  boolean not null default false
);
create index if not exists registro_hora_idx on registro (hora desc);
create index if not exists registro_jornada_idx on registro (jornada, area);
create index if not exists registro_usuario_idx on registro (usuario_id, hora desc);
alter table registro enable row level security;
drop policy if exists registro_admin on registro;
create policy registro_admin on registro for select using ((select es_admin()));
revoke insert, update, delete on registro from anon, authenticated;
grant select on registro to authenticated;

-- ---------------------------------------------------------------- ayudantes
create or replace function plata_txt(n numeric) returns text
language sql immutable as $$ select '$ ' || replace(to_char(round(coalesce(n, 0)), 'FM999,999,999,990'), ',', '.') $$;

-- Lo que cambió entre dos filas: {campo: [antes, después]} (sin campos internos ni secretos)
create or replace function diferencias(a jsonb, b jsonb) returns jsonb
language sql immutable as $$
  select nullif(coalesce(jsonb_object_agg(k, jsonb_build_array(a->k, b->k)), '{}'::jsonb), '{}'::jsonb)
  from (select jsonb_object_keys(coalesce(b, a)) k) x
  where (a->k) is distinct from (b->k)
    and k not in ('id', 'creado', 'token', 'codigo', 'email', 'clave', 'certificado', 'cert', 'csr', 'clave_privada', 'ta', 'ta_vence', 'actualizado')
$$;

create or replace function anotar(p_area text, p_accion text, p_tabla text, p_fila text, p_texto text,
                                  p_cambios jsonb default null, p_importante boolean default false) returns void
language plpgsql security definer set search_path = public as $$
declare v_uid uuid := auth.uid(); v_nom text; v_rol text;
begin
  if current_setting('uv.sin_registro', true) = 'on' then return; end if;   -- los datos de prueba no se anotan
  if v_uid is not null then
    select nombre, rol::text into v_nom, v_rol from perfiles where id = v_uid;
  end if;
  insert into registro (usuario_id, usuario, rol, area, accion, tabla, fila, texto, cambios, importante)
  values (v_uid,
          coalesce(v_nom, case when v_uid is not null then 'Usuario sin perfil'
                               when coalesce(current_setting('request.jwt.claim.role', true), (nullif(current_setting('request.jwt.claims', true), '')::jsonb)->>'role') = 'anon' then 'Cliente (QR o web)'
                               else 'Sistema' end),
          v_rol, p_area, p_accion, p_tabla, p_fila, left(p_texto, 600), p_cambios, coalesce(p_importante, false));
exception when others then
  null;   -- el registro nunca frena una operación
end $$;
revoke execute on function anotar(text, text, text, text, text, jsonb, boolean) from public, anon, authenticated;

-- Para anotar desde la app (por ahora: entrar a la app)
create or replace function registrar_ingreso() returns void
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then return; end if;
  -- uno cada 6 horas por usuario
  if exists (select 1 from registro where usuario_id = auth.uid() and tabla = 'ingreso' and hora > now() - interval '6 hours') then return; end if;
  perform anotar('Ingresos', 'evento', 'ingreso', auth.uid()::text, 'Entró a la app');
end $$;

-- ---------------------------------------------------------------- registro por fila
create or replace function registrar_fila() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  o jsonb := case when tg_op in ('UPDATE', 'DELETE') then to_jsonb(old) end;
  n jsonb := case when tg_op in ('INSERT', 'UPDATE') then to_jsonb(new) end;
  r jsonb := coalesce(n, o);
  d jsonb := case when tg_op = 'UPDATE' then diferencias(o, n) end;
  acc text := case tg_op when 'INSERT' then 'alta' when 'UPDATE' then 'cambio' else 'baja' end;
  m mesas; t text; area text; imp boolean := tg_op = 'DELETE'; nom text := coalesce(r->>'nombre', r->>'concepto', r->>'clave', r->>'id');
  k text;
begin
  if tg_op = 'UPDATE' and d is null then return null; end if;

  case tg_table_name
  -- ------------------------------------------------ salón
  when 'mesas' then
    area := 'Salón'; m := coalesce(new, old);
    if tg_op = 'INSERT' then
      t := case when m.temporal then 'Abrió la cuenta ' || nombre_mesa(m) else 'Creó la mesa ' || m.numero end; imp := false;
    elsif tg_op = 'DELETE' then t := 'Borró ' || nombre_mesa(old);
    else
      d := d - 'abierta' - 'mozo_id';
      if d ? 'junta_con' and new.junta_con is not null then
        t := format('Juntó la mesa %s con la %s', new.numero, (select numero from mesas where id = new.junta_con));
      elsif d ? 'junta_con' then
        if new.estado = 'libre' and exists (select 1 from mesas p where p.id = old.junta_con and p.estado = 'libre') then return null; end if;
        t := format('Separó la mesa %s', new.numero);
      elsif d ? 'estado' then
        if new.estado = 'ocupada' and old.estado = 'libre' then
          if new.junta_con is not null then return null; end if;
          t := 'Abrió ' || nombre_mesa(new) || case when new.comensales > 0 then format(' (%s personas)', new.comensales) else '' end;
        elsif new.estado = 'cuenta' then t := nombre_mesa(new) || ' pidió la cuenta';
        elsif new.estado = 'libre' then
          if exists (select 1 from tickets x where x.hora = now() and (x.mesa_numero = new.numero and new.tipo = 'mesa' or x.mesa_nombre = nombre_mesa(new))) then return null; end if;
          if old.junta_con is not null then return null; end if;
          t := 'Liberó ' || nombre_mesa(new) || ' sin cobrar';
        else t := nombre_mesa(new) || ': ' || old.estado || ' → ' || new.estado; end if;
      elsif d ? 'comensales' and d - 'comensales' = '{}'::jsonb then
        t := format('%s: %s personas', nombre_mesa(new), new.comensales);
      elsif d is null or d = '{}'::jsonb then return null;
      else t := 'Cambió ' || nombre_mesa(new); area := 'Carta'; end if;
    end if;

  when 'pedidos' then
    area := 'Salón';
    select * into m from mesas where id = coalesce(new.mesa_id, old.mesa_id);
    if tg_op = 'INSERT' then return null;   -- se anota con los productos (registrar_items)
    elsif tg_op = 'DELETE' then
      if old.ticket_id is not null then return null; end if;
      t := case when old.confirmado then 'Anuló un pedido de ' else 'Rechazó un pedido por QR de ' end || nombre_mesa(m)
           || coalesce(': ' || (select string_agg(i.cantidad || '× ' || i.nombre, ', ') from pedido_items i where i.pedido_id = old.id), '');
    else
      if new.ticket_id is not null and old.ticket_id is null then return null; end if;   -- el cobro
      if d ? 'confirmado' and new.confirmado then t := 'Confirmó el pedido por QR de ' || nombre_mesa(m); imp := false;
      elsif d ? 'mesa_id' then
        if (select junta_con from mesas where id = old.mesa_id) = new.mesa_id or exists (select 1 from mesas where id = old.mesa_id and junta_con is not null) then return null; end if;
        t := format('Pasó un pedido de %s a %s', (select nombre_mesa(x) from mesas x where id = old.mesa_id), nombre_mesa(m));
      elsif d ? 'est_cocina' or d ? 'est_barra' then
        if (d ? 'est_cocina' and old.est_cocina is null) or (d ? 'est_barra' and old.est_barra is null) then return null; end if;   -- el pedido recién cargado
        area := case when d ? 'est_cocina' then 'Cocina' else 'Bebidas' end;
        k := case when d ? 'est_cocina' then new.est_cocina::text else new.est_barra::text end;
        t := case k when 'preparando' then 'Empezó el pedido de ' when 'listo' then 'Marcó listo el pedido de ' when 'entregado' then 'Entregó el pedido de ' else 'Cambió el pedido de ' end || nombre_mesa(m);
        if k = 'entregado' then area := 'Salón'; end if;
      else return null; end if;
    end if;

  when 'llamados' then
    if tg_op <> 'INSERT' then return null; end if;
    area := 'Salón'; select * into m from mesas where id = new.mesa_id;
    t := nombre_mesa(m) || ' llamó al mozo'; acc := 'evento';

  when 'pedido_cambios' then
    area := 'Salón'; imp := true; acc := 'evento';
    t := format('%s %s× %s en %s', initcap(new.tipo), new.cantidad, new.nombre, new.mesa)
         || case when new.importe > 0 then ' (' || plata_txt(new.importe) || ')' else '' end || coalesce(' · motivo: ' || new.motivo, '');

  -- ------------------------------------------------ caja
  when 'tickets' then
    area := 'Caja';
    if tg_op = 'INSERT' then
      t := format('Cobró %s: %s', coalesce(new.mesa_nombre, 'Mesa ' || new.mesa_numero), plata_txt(new.total))
           || case when new.descuento_pct > 0 then format(' con %s %% de descuento', new.descuento_pct::float8) else '' end
           || case when new.propina > 0 then ' + ' || plata_txt(new.propina) || ' de propina' else '' end
           || ' · ' || new.medio || case when new.mesas_juntas is not null then ' · mesas juntas: ' || array_to_string(new.mesas_juntas, ', ') else '' end;
      imp := new.descuento_pct > 0;
    elsif tg_op = 'UPDATE' then
      if not d ? 'sin_factura' then return null; end if;
      t := format('Marcó el ticket N° %s (%s) %s', new.id, plata_txt(new.total), case when new.sin_factura then 'sin factura' else 'para facturar' end); imp := true;
    else t := format('Borró el ticket N° %s (%s)', old.id, plata_txt(old.total)); end if;

  when 'facturas' then
    area := 'Caja';
    if tg_op = 'INSERT' then return null; end if;
    if tg_op = 'UPDATE' then
      if d ? 'anulada' and new.anulada then t := format('Anuló la factura C %s-%s (%s)', new.punto_venta, new.numero, plata_txt(new.total)); imp := true;
      elsif d ? 'estado' and new.estado = 'autorizada' then
        t := format('%s %s-%s autorizada por ARCA: %s', case new.tipo when 13 then 'Nota de crédito C' else 'Factura C' end, new.punto_venta, new.numero, plata_txt(new.total))
             || case when new.ambiente = 'homologacion' then ' (de prueba)' else '' end;
      elsif d ? 'estado' and new.estado = 'rechazada' then t := format('ARCA rechazó una factura de %s', plata_txt(new.total)); imp := true;
      else return null; end if;
    else return null; end if;

  when 'jornadas' then
    area := 'Caja';
    if d ? 'cerrada_en' and new.cerrada_en is not null then
      t := format('Cerró la caja del %s: contado %s, esperado %s', to_char(new.fecha, 'DD/MM'), plata_txt(new.cierre_contado), plata_txt(new.cierre_esperado))
           || case when abs(coalesce(new.cierre_contado, 0) - coalesce(new.cierre_esperado, 0)) >= 1 then ' · diferencia ' || plata_txt(new.cierre_contado - new.cierre_esperado) else '' end;
      imp := abs(coalesce(new.cierre_contado, 0) - coalesce(new.cierre_esperado, 0)) >= 1;
    elsif (tg_op = 'INSERT' or d ? 'abierta_en') and new.abierta_en is not null then
      t := format('Abrió la caja del %s con %s', to_char(new.fecha, 'DD/MM'), plata_txt(new.apertura));
    elsif d ? 'cerrada_en' then t := format('Reabrió la caja del %s', to_char(new.fecha, 'DD/MM')); imp := true;
    else return null; end if;

  -- ------------------------------------------------ stock y compras
  when 'compras' then
    area := 'Stock';
    if tg_op <> 'DELETE' then return null; end if;
    t := format('Anuló la compra de %s', plata_txt(old.total)) || coalesce(' a ' || (select nombre from proveedores where id = old.proveedor_id), '');

  when 'insumos' then
    area := 'Stock';
    if tg_op = 'UPDATE' then
      d := d - 'cantidad';
      if d = '{}'::jsonb or d is null then return null; end if;
      if d ? 'costo' and d - 'costo' = '{}'::jsonb then
        t := format('Costo de %s: %s → %s', new.nombre, plata_txt((d->'costo'->>0)::numeric), plata_txt(new.costo));
      elsif d ? 'activo' then t := case when new.activo then 'Activó el artículo ' else 'Desactivó el artículo ' end || new.nombre;
      else t := 'Editó el artículo ' || new.nombre; end if;
    else t := case when tg_op = 'INSERT' then 'Creó el artículo ' else 'Borró el artículo ' end || nom; end if;

  when 'inventarios' then
    if tg_op <> 'INSERT' then return null; end if;
    area := 'Stock'; acc := 'evento'; t := case when new.completo then 'Hizo el control semanal de stock' else 'Contó un artículo' end;

  when 'rendimientos' then
    area := 'Stock';
    t := case when tg_op = 'DELETE' then 'Borró una prueba de rendimiento de ' else 'Prueba de rendimiento de ' end
         || coalesce((select nombre from insumos where id = coalesce(new.insumo_id, old.insumo_id)), '?');

  when 'referencias' then area := 'Stock'; t := case acc when 'alta' then 'Agregó a la tabla de referencia: ' when 'baja' then 'Sacó de la tabla de referencia: ' else 'Editó en la tabla de referencia: ' end || nom;

  -- ------------------------------------------------ carta
  when 'productos' then
    area := 'Carta';
    if tg_op = 'UPDATE' then
      d := d - 'stock';
      if d = '{}'::jsonb or d is null then return null; end if;
      if d ? 'precio' then t := format('Precio de %s: %s → %s', new.nombre, plata_txt((d->'precio'->>0)::numeric), plata_txt(new.precio)); imp := true;
      elsif d ? 'activo' and d - 'activo' = '{}'::jsonb then t := case when new.activo then 'Puso en la carta ' else 'Pausó ' end || new.nombre;
      else t := 'Editó ' || new.nombre; end if;
    else t := case when tg_op = 'INSERT' then 'Agregó a la carta ' else 'Borró de la carta ' end || nom || coalesce(' (' || plata_txt((r->>'precio')::numeric) || ')', ''); end if;

  when 'categorias' then area := 'Carta'; t := case acc when 'alta' then 'Creó la categoría ' when 'baja' then 'Borró la categoría ' else 'Editó la categoría ' end || nom;

  when 'platos_semana' then
    area := 'Carta';
    if tg_op = 'UPDATE' and d - 'aplicado' = '{}'::jsonb then return null; end if;
    t := case when tg_op = 'DELETE' then format('Sacó el plato del día del %s', to_char(old.fecha, 'DD/MM'))
              else format('Plato del día del %s: %s (%s porciones)', to_char(new.fecha, 'DD/MM'), (select nombre from productos where id = new.producto_id), new.porciones) end;

  -- ------------------------------------------------ administración
  when 'gastos' then
    area := 'Administración';
    if tg_op = 'INSERT' then
      if new.origen = 'compra' then return null; end if;
      t := case when new.origen = 'caja' then 'Pagó con la caja: ' when new.fijo_id is not null then 'Gasto fijo del mes: ' else 'Cargó el gasto ' end
           || new.concepto || case when new.monto > 0 then ' · ' || plata_txt(new.monto) else '' end
           || case when new.estado = 'pendiente' and new.origen <> 'caja' then ' (pendiente)' else '' end;
    elsif tg_op = 'UPDATE' then
      if d ? 'estado' and new.estado = 'pagado' then
        t := format('Pagó %s: %s con %s', new.concepto, plata_txt(new.monto), coalesce((select nombre from cuentas where id = new.cuenta_id), '?'));
      elsif new.origen = 'compra' and d - 'monto' - 'estado' - 'cuenta_id' - 'pagado_el' - 'vence' = '{}'::jsonb and old.monto = 0 then return null;
      else t := 'Editó el gasto ' || new.concepto || case when d ? 'monto' then format(' (%s → %s)', plata_txt((d->'monto'->>0)::numeric), plata_txt(new.monto)) else '' end;
        imp := d ? 'monto'; end if;
    else t := format('Borró el gasto %s (%s)', old.concepto, plata_txt(old.monto));
      if old.compra_id is not null then return null; end if;
    end if;

  when 'gastos_fijos' then area := 'Administración'; t := case acc when 'alta' then 'Creó el gasto fijo ' when 'baja' then 'Borró el gasto fijo ' else 'Editó el gasto fijo ' end || nom;
  when 'proveedores' then area := 'Administración'; t := case acc when 'alta' then 'Agregó el proveedor ' when 'baja' then 'Borró el proveedor ' else 'Editó el proveedor ' end || nom;
  when 'cuentas' then area := 'Administración'; t := case acc when 'alta' then 'Creó la cuenta ' when 'baja' then 'Borró la cuenta ' else 'Editó la cuenta ' end || nom; imp := true;
  when 'medios_pago' then area := 'Administración'; t := case acc when 'alta' then 'Agregó el medio de pago ' when 'baja' then 'Borró el medio de pago ' else 'Editó el medio de pago ' end || nom;
  when 'movimientos_cuenta' then
    area := 'Administración'; imp := true;
    t := case when coalesce(new.tipo, old.tipo) = 'transferencia'
              then format('Pasó %s de %s a %s', plata_txt(coalesce(new.monto, old.monto)), (select nombre from cuentas where id = coalesce(new.de_cuenta, old.de_cuenta)), (select nombre from cuentas where id = coalesce(new.a_cuenta, old.a_cuenta)))
              else format('Ajustó el saldo de %s: %s', (select nombre from cuentas where id = coalesce(new.a_cuenta, old.a_cuenta)), plata_txt(coalesce(new.monto, old.monto))) end
         || case when tg_op = 'DELETE' then ' (borrado)' else '' end;

  when 'perfiles' then
    area := 'Usuarios'; imp := true;
    if tg_op = 'UPDATE' then
      if d ? 'rol' then t := format('Cambió el rol de %s: %s → %s', new.nombre, d->'rol'->>0, new.rol);
      elsif d ? 'activo' then t := case when new.activo then 'Activó al usuario ' else 'Desactivó al usuario ' end || new.nombre;
      else t := 'Editó al usuario ' || new.nombre; end if;
    else t := case when tg_op = 'INSERT' then format('Dio de alta al usuario %s (%s)', new.nombre, new.rol) else 'Borró al usuario ' || old.nombre end; end if;

  when 'parametros' then
    area := 'Configuración'; imp := true;
    t := format('Configuración · %s: %s → %s', case coalesce(new.clave, old.clave)
           when 'nombre_local' then 'nombre' when 'bajada_local' then 'segunda línea' when 'corte_jornada' then 'hora de corte' when 'zona_horaria' then 'zona horaria'
           when 'dias_cerrado' then 'días cerrado' when 'cobertura_dias' then 'comprar para (días)' when 'colchon_pct' then 'colchón de compras (%)'
           when 'costo_objetivo' then 'costo objetivo (%)' when 'alerta_cocina' then 'alertas de cocina' when 'alerta_barra' then 'alertas de bebidas'
           when 'reservas_activas' then 'página de reservas' when 'reservas_horarios' then 'horarios de reserva' when 'reservas_cupo' then 'lugares por horario'
           when 'reservas_max' then 'máximo por reserva' when 'reservas_dias' then 'días de anticipación' when 'reservas_min_horas' then 'horas antes para reservar'
           when 'reservas_telefono' then 'WhatsApp del local' else coalesce(new.clave, old.clave) end, coalesce(old.valor, '—'), coalesce(new.valor, '—'));

  when 'facturacion' then
    area := 'Configuración'; imp := true; d := (select jsonb_object_agg(x, '"(cambió)"'::jsonb) from jsonb_object_keys(coalesce(d, '{}')) x);
    if d is null then return null; end if;
    t := 'Cambió la facturación (' || (select string_agg(x, ', ') from jsonb_object_keys(d) x) || ')';

  when 'reservas' then
    area := 'Reservas';
    if tg_op = 'INSERT' then t := format('Reserva de %s para el %s a las %s (%s personas) · %s', new.nombre, to_char(new.fecha, 'DD/MM'), to_char(new.hora, 'HH24:MI'), new.personas, new.origen);
    elsif tg_op = 'UPDATE' then
      if d ? 'estado' then t := format('Reserva de %s: %s', new.nombre, new.estado) || case when new.cancelada_por is not null then ' por el ' || new.cancelada_por else '' end;
      elsif d - 'atendido' = '{}'::jsonb then return null;
      else t := 'Editó la reserva de ' || new.nombre; end if;
    else t := 'Borró la reserva de ' || old.nombre; end if;

  else
    area := 'Otros'; t := initcap(acc) || ' en ' || tg_table_name || ': ' || coalesce(nom, '');
  end case;

  perform anotar(area, acc, tg_table_name, coalesce(r->>'id', r->>'clave', r->>'fecha'), t, case when tg_op = 'UPDATE' then d end, imp);
  return null;
end $$;

-- ---------------------------------------------------------------- registro por tanda (productos de un pedido, recetas, movimientos de stock)
create or replace function registrar_items() returns trigger
language plpgsql security definer set search_path = public as $$
declare x record;
begin
  if tg_table_name = 'pedido_items' then
    for x in select p.id, p.origen, p.confirmado, m as mesa, string_agg(n.cantidad || '× ' || n.nombre || coalesce(' (' || n.nota || ')', ''), ', ' order by n.id) items
             from nuevos n join pedidos p on p.id = n.pedido_id join mesas m on m.id = p.mesa_id
             where p.ticket_id is null group by p.id, p.origen, p.confirmado, m loop
      perform anotar('Salón', 'alta', 'pedidos', x.id::text,
        case when x.origen = 'qr' and not x.confirmado then 'Pidió por QR en ' else 'Cargó en ' end || nombre_mesa(x.mesa) || ': ' || x.items);
    end loop;
  elsif tg_table_name = 'receta_items' then
    for x in select distinct p.id, p.nombre from nuevos n join productos p on p.id = n.producto_id loop
      perform anotar('Stock', 'cambio', 'receta_items', x.id::text, 'Guardó la receta de ' || x.nombre);
    end loop;
  elsif tg_table_name = 'movimientos_stock' then
    for x in select n.compra_id, count(*) c, sum(n.cantidad * n.costo_unit) total from nuevos n where n.tipo = 'compra' group by 1 loop
      perform anotar('Stock', 'alta', 'compras', x.compra_id::text,
        format('Cargó una compra%s: %s artículo%s, %s', coalesce(' a ' || (select pr.nombre from compras c join proveedores pr on pr.id = c.proveedor_id where c.id = x.compra_id), ''),
               x.c, case when x.c = 1 then '' else 's' end, plata_txt(x.total)));
    end loop;
    for x in select n.*, coalesce(i.nombre, p.nombre) art, coalesce(i.unidad, 'u.') un from nuevos n left join insumos i on i.id = n.insumo_id left join productos p on p.id = n.producto_id
             where n.tipo in ('merma', 'ingreso') loop
      perform anotar('Stock', 'evento', 'movimientos_stock', x.id::text,
        case x.tipo when 'merma' then format('Tiró %s %s de %s', round(abs(x.cantidad), 3)::float8, x.un, x.art) || coalesce(' · ' || x.motivo, '') || ' (' || plata_txt(abs(x.cantidad) * x.costo_unit) || ')'
                    else format('Ingresó %s %s de %s', round(x.cantidad, 3)::float8, x.un, x.art) end, null, x.tipo = 'merma');
    end loop;
    for x in select count(*) c, string_agg(coalesce(i.nombre, p.nombre) || ' ' || case when n.cantidad > 0 then '+' else '' end || round(n.cantidad, 3)::float8, ', ') det, sum(n.cantidad * n.costo_unit) v
             from nuevos n left join insumos i on i.id = n.insumo_id left join productos p on p.id = n.producto_id where n.tipo = 'conteo' having count(*) > 0 loop
      perform anotar('Stock', 'evento', 'movimientos_stock', null, format('Ajuste por conteo en %s artículo%s (%s): %s', x.c, case when x.c = 1 then '' else 's' end, plata_txt(x.v), x.det), null, true);
    end loop;
  end if;
  return null;
end $$;

-- ---------------------------------------------------------------- los triggers
do $$
declare t text;
begin
  foreach t in array array['mesas', 'pedidos', 'llamados', 'pedido_cambios', 'tickets', 'facturas', 'jornadas', 'compras', 'insumos', 'inventarios',
                           'rendimientos', 'referencias', 'productos', 'categorias', 'platos_semana', 'gastos', 'gastos_fijos', 'proveedores', 'cuentas',
                           'medios_pago', 'movimientos_cuenta', 'perfiles', 'parametros', 'facturacion', 'reservas'] loop
    if to_regclass('public.' || t) is not null then
      execute format('drop trigger if exists %I on %I', t || '_registro', t);
      execute format('create trigger %I after insert or update or delete on %I for each row execute function registrar_fila()', t || '_registro', t);
    end if;
  end loop;
  foreach t in array array['pedido_items', 'receta_items', 'movimientos_stock'] loop
    execute format('drop trigger if exists %I on %I', t || '_registro', t);
    execute format('create trigger %I after insert on %I referencing new table as nuevos for each statement execute function registrar_items()', t || '_registro', t);
  end loop;
end $$;

-- Se guarda un año: lo más viejo se borra solo al mirar el registro
create or replace function limpiar_registro() returns void
language sql security definer set search_path = public as $$
  delete from registro where hora < now() - interval '1 year' and (select es_admin())
$$;

revoke execute on function registrar_fila(), registrar_items(), plata_txt(numeric), diferencias(jsonb, jsonb) from public, anon;
revoke execute on function registrar_ingreso(), limpiar_registro() from public, anon;
grant execute on function registrar_ingreso(), limpiar_registro() to authenticated, service_role;

-- >>> 20261201000016_carta_bebidas.sql
-- =====================================================================
-- Última Vuelta · Fotos, graduación e IBU en la carta
--   · Cada producto puede tener foto (la ven los clientes en la carta del QR),
--     graduación alcohólica (% ABV) e IBU (amargor de la cerveza).
--   · La carta del QR los manda junto con el resto.
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor (una vez).
-- =====================================================================

alter table productos add column if not exists foto text;
alter table productos add column if not exists graduacion numeric(4,1) check (graduacion is null or graduacion between 0 and 80);
alter table productos add column if not exists ibu int check (ibu is null or ibu between 0 and 150);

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
    'llamado', exists (select 1 from llamados where mesa_id = m.id));
end $$;

grant execute on function carta_publica(text) to anon, authenticated;

-- >>> 20261202000017_avisos.sql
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

-- >>> 20261202000018_comensales.sql
-- =====================================================================
-- Última Vuelta · Cambiar los comensales de una mesa abierta
--   · Al juntar mesas se carga cuántos son en total.
--   · En cualquier mesa abierta se pueden corregir los comensales.
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor.
--   Se puede pegar más de una vez.
-- =====================================================================

create or replace function cambiar_comensales(p_mesa bigint, p_comensales int) returns void
language plpgsql security definer set search_path = public as $$
declare m mesas;
begin
  perform exigir(es_salon(), 'Tu usuario no puede cambiar mesas.');
  perform exigir(p_comensales is null or p_comensales between 0 and 200, 'Revisá la cantidad de comensales.');
  select * into m from mesas where id = mesa_principal(p_mesa) for update;
  perform exigir(found, 'La mesa no existe.');
  perform exigir(m.estado <> 'libre', format('La mesa %s no está abierta.', m.numero));
  update mesas set comensales = nullif(p_comensales, 0) where id = m.id;
end $$;
grant execute on function cambiar_comensales(bigint, int) to authenticated;

-- >>> 20261202000019_unidades.sql
-- =====================================================================
-- Última Vuelta · Unidades de medida
--   · Un listado propio de unidades (kg, g, L, ml, u., atado, bolsa…) que se administra en
--     Stock → Unidades: se crean, se cambian de nombre, se pausan y se borran si nadie las usa.
--   · Los artículos y la tabla de referencia usan esas unidades. Si se le cambia el nombre a una,
--     se cambia sola en todos los artículos que la usan.
--   · Si algo trae una unidad que no está (una factura leída por foto, una receta de Chichito),
--     se toma la que ya existe aunque esté escrita distinto (Kg, lt, unidad…) o se da de alta sola.
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor.
--   Se puede pegar más de una vez.
-- =====================================================================

create table if not exists unidades (
  nombre      text primary key check (length(trim(nombre)) between 1 and 15 and nombre = trim(nombre)),
  descripcion text check (length(descripcion) <= 40),
  tipo        text not null default 'otro' check (tipo in ('peso', 'volumen', 'cantidad', 'otro')),
  activa      boolean not null default true,
  orden       int not null default 100
);
create unique index if not exists unidades_nombre_ci on unidades (lower(nombre));

alter table unidades enable row level security;
drop policy if exists unidades_leer on unidades;
drop policy if exists unidades_gestion on unidades;
create policy unidades_leer    on unidades for select using ((select es_personal()));
create policy unidades_gestion on unidades for all using ((select es_gestion())) with check ((select es_gestion()));
revoke all on unidades from anon;
grant select, insert, update, delete on unidades to authenticated;

-- Las de siempre
insert into unidades (nombre, descripcion, tipo, orden) values
  ('kg', 'Kilogramo', 'peso', 1), ('g', 'Gramo', 'peso', 2),
  ('L', 'Litro', 'volumen', 3), ('ml', 'Mililitro', 'volumen', 4),
  ('u.', 'Unidad', 'cantidad', 5), ('docena', 'Docena', 'cantidad', 6),
  ('atados', 'Atado', 'cantidad', 7), ('bolsas', 'Bolsa', 'cantidad', 8)
on conflict do nothing;

-- Busca la unidad aunque venga escrita distinto; si no está, la da de alta
create or replace function unidad_valida(p text) returns text
language plpgsql security definer set search_path = public as $$
declare v text := trim(coalesce(p, '')); k text; r text;
begin
  if v = '' then return 'u.'; end if;
  k := lower(rtrim(v, '.'));
  k := case
    when k in ('kilo', 'kilos', 'kgs', 'kilogramo', 'kilogramos') then 'kg'
    when k in ('gr', 'grs', 'gramo', 'gramos') then 'g'
    when k in ('l', 'lt', 'lts', 'litro', 'litros') then 'l'
    when k in ('cc', 'cm3', 'mililitro', 'mililitros') then 'ml'
    when k in ('u', 'un', 'und', 'unid', 'unidad', 'unidades') then 'u.'
    else k end;
  select nombre into r from unidades where lower(nombre) = k or lower(rtrim(nombre, '.')) = k order by activa desc limit 1;
  if r is not null then return r; end if;
  insert into unidades (nombre, tipo) values (left(v, 15), 'otro') on conflict do nothing returning nombre into r;
  return coalesce(r, (select nombre from unidades where lower(nombre) = lower(left(v, 15))));
end $$;

create or replace function poner_unidad_valida() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' or new.unidad is distinct from old.unidad then new.unidad := unidad_valida(new.unidad); end if;
  return new;
end $$;

-- Lo que ya está cargado: cada unidad usada pasa al listado (con su forma conocida si la hay)
do $$ declare t text; begin
  foreach t in array array['insumos', 'referencias'] loop
    execute format('update %I set unidad = unidad_valida(unidad) where unidad is distinct from unidad_valida(unidad)', t);
  end loop;
end $$;

drop trigger if exists insumos_unidad on insumos;
create trigger insumos_unidad before insert or update of unidad on insumos for each row execute function poner_unidad_valida();
drop trigger if exists referencias_unidad on referencias;
create trigger referencias_unidad before insert or update of unidad on referencias for each row execute function poner_unidad_valida();

do $$ begin
  alter table insumos add constraint insumos_unidad_fk foreign key (unidad) references unidades (nombre) on update cascade;
exception when duplicate_object then null; end $$;
do $$ begin
  alter table referencias add constraint referencias_unidad_fk foreign key (unidad) references unidades (nombre) on update cascade;
exception when duplicate_object then null; end $$;

-- Cuántos artículos usan cada unidad (para la pantalla)
create or replace view unidades_uso with (security_invoker = true) as
select u.nombre, (select count(*) from insumos i where i.unidad = u.nombre) articulos,
       (select count(*) from referencias r where r.unidad = u.nombre) referencias
from unidades u;
revoke all on unidades_uso from anon;
grant select on unidades_uso to authenticated;

-- >>> 20261202000020_mesas_flexibles.sql
-- =====================================================================
-- Última Vuelta · Mesas fijas y flexibles
--   · Fija: está siempre. Flexible: se habilita las noches que se usa (las de afuera en verano,
--     las de un evento) y se guarda cuando no. Guardada no aparece en Mesas y su QR no anda,
--     pero conserva el número y el QR: al habilitarla, el QR impreso vuelve a andar.
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor.
--   Se puede pegar más de una vez.
-- =====================================================================

alter table mesas add column if not exists flexible boolean not null default false;

-- >>> 20261202000021_tablero_ventas.sql
-- =====================================================================
-- Última Vuelta · Tablero de Ventas: alertas de comandas y ventas con y sin factura
--   · No se cae más ("invalid input syntax for type integer") si en Configuración → Alertas de
--     comandas queda un solo número o el campo vacío: toma el número que haya (con dos, el rojo).
--   · Dice contra cuántos minutos se mide "llegó tarde".
--   · Ventas con factura, sin factura y pendientes de facturar, y un filtro por factura.
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor.
--   Se puede pegar más de una vez.
-- =====================================================================

-- Los minutos para el rojo: el segundo número de "amarillo, rojo"; si hay uno solo, ese; si no hay, el de siempre
create or replace function minutos_alerta(p_clave text, p_defecto int) returns int
language sql stable security definer set search_path = public as $$
  select coalesce((select (regexp_matches(param(p_clave, ''), '\d+', 'g'))[1]::int
                   from (select 1) x offset case when (select count(*) from regexp_matches(param(p_clave, ''), '\d+', 'g')) >= 2 then 1 else 0 end limit 1),
                  p_defecto)
$$;

-- Un ticket tiene factura si tiene una Factura C autorizada y sin anular (en el ambiente con que se factura)
create or replace function ticket_facturado(p_ticket bigint) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from facturas f where f.ticket_id = p_ticket and f.tipo = 11 and f.estado = 'autorizada' and not f.anulada
                 and f.ambiente = coalesce((select ambiente from facturacion where id = 1), 'produccion'))
$$;

CREATE OR REPLACE FUNCTION public.tickets_filtrados(p_desde date, p_hasta date, p_f jsonb DEFAULT '{}'::jsonb)
 RETURNS TABLE(id bigint, jornada date, hora timestamp with time zone, total numeric, comensales integer, mozo_id uuid, mozo_nombre text, medio text, mesa_abierta timestamp with time zone, min_cocina integer[], min_barra integer[], unidades bigint, costo numeric)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  with t as (
    select * from tickets t
    where t.jornada between p_desde and p_hasta
      and (p_f->>'mozo' is null or coalesce(t.mozo_id::text, 'sin') = p_f->>'mozo')
      and (p_f->>'medio' is null or exists (select 1 from pagos_ticket pt where pt.ticket_id = t.id and pt.medio = p_f->>'medio'))
      and (p_f->>'dow' is null or extract(dow from t.jornada)::int = (p_f->>'dow')::int)
      and (p_f->>'factura' is null or (p_f->>'factura' = 'con') = ticket_facturado(t.id))
  ), it as (
    select ti.* from ticket_items ti join t on t.id = ti.ticket_id
    where (p_f->>'categoria' is null or ti.categoria = p_f->>'categoria')
      and (p_f->>'producto' is null or ti.producto_id = (p_f->>'producto')::bigint)
      and (p_f->>'insumo' is null or exists (select 1 from receta_items r where r.producto_id = ti.producto_id and r.insumo_id = (p_f->>'insumo')::bigint))
      and (p_f->>'proveedor' is null or exists (select 1 from receta_items r join insumos i on i.id = r.insumo_id
                                                where r.producto_id = ti.producto_id and i.proveedor_id = (p_f->>'proveedor')::bigint))
  ), filtra_items as (
    select (p_f ?| array['categoria', 'producto', 'insumo', 'proveedor']) si
  )
  select t.id, t.jornada, t.hora,
         case when (select si from filtra_items) then round(sum(it.cantidad * it.precio) * (1 - t.descuento_pct / 100), 2) else t.total end,
         t.comensales, t.mozo_id, t.mozo_nombre, t.medio, t.mesa_abierta, t.min_cocina, t.min_barra,
         sum(it.cantidad), sum(it.cantidad * it.costo_unit)
  from t join it on it.ticket_id = t.id
  group by t.id, t.jornada, t.hora, t.total, t.descuento_pct, t.comensales, t.mozo_id, t.mozo_nombre, t.medio, t.mesa_abierta, t.min_cocina, t.min_barra
$function$;

CREATE OR REPLACE FUNCTION public.tablero_ventas(p_desde date, p_hasta date, p_f jsonb DEFAULT '{}'::jsonb, p_comparar boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare n int := p_hasta - p_desde + 1; pd date := p_desde - n; ph date := p_desde - 1; r jsonb;
begin
  perform exigir(es_gestion(), 'Los tableros son para dueños y encargados.');
  p_f := jsonb_strip_nulls(coalesce(p_f, '{}'));
  with t as (select * from tickets_filtrados(p_desde, p_hasta, p_f)),
       tp as (select * from tickets_filtrados(pd, ph, p_f) where p_comparar),
       it as (select ti.*, t.jornada, t.hora from ticket_items ti join t on t.id = ti.ticket_id
              where (p_f->>'categoria' is null or ti.categoria = p_f->>'categoria')
                and (p_f->>'producto' is null or ti.producto_id = (p_f->>'producto')::bigint)
                and (p_f->>'insumo' is null or exists (select 1 from receta_items x where x.producto_id = ti.producto_id and x.insumo_id = (p_f->>'insumo')::bigint))
                and (p_f->>'proveedor' is null or exists (select 1 from receta_items x join insumos i on i.id = x.insumo_id where x.producto_id = ti.producto_id and i.proveedor_id = (p_f->>'proveedor')::bigint))),
       itp as (select ti.nombre, sum(ti.cantidad) q from ticket_items ti join tp on tp.id = ti.ticket_id
              where (p_f->>'categoria' is null or ti.categoria = p_f->>'categoria')
                and (p_f->>'producto' is null or ti.producto_id = (p_f->>'producto')::bigint) group by 1),
       mc as (select unnest(min_cocina) x from t), mb as (select unnest(min_barra) x from t)
  select jsonb_build_object(
    'kpi', (select jsonb_build_object(
        'ventas', coalesce(sum(total), 0), 'unidades', coalesce(sum(unidades), 0), 'mesas', count(*),
        'ticket_prom', case when count(*) > 0 then round(sum(total) / count(*)) end,
        'cubiertos', coalesce(sum(comensales), 0),
        'por_cubierto', case when sum(comensales) > 0 then round(sum(total) filter (where comensales > 0) / sum(comensales)) end,
        'permanencia', round(avg(extract(epoch from hora - mesa_abierta) / 60) filter (where mesa_abierta is not null and hora - mesa_abierta < interval '10 hours')),
        'cocina_prom', (select round(avg(x)) from mc), 'cocina_tarde', (select round(100.0 * count(*) filter (where x > minutos_alerta('alerta_cocina', 25)) / nullif(count(*), 0)) from mc),
        'barra_prom',  (select round(avg(x)) from mb), 'barra_tarde',  (select round(100.0 * count(*) filter (where x > minutos_alerta('alerta_barra', 10)) / nullif(count(*), 0)) from mb),
        'cocina_limite', minutos_alerta('alerta_cocina', 25), 'barra_limite', minutos_alerta('alerta_barra', 10))
      from t),
    'factura', (select jsonb_build_object(
        'con', coalesce(sum(t.total) filter (where ticket_facturado(t.id)), 0), 'n_con', count(*) filter (where ticket_facturado(t.id)),
        'sin', coalesce(sum(t.total) filter (where not ticket_facturado(t.id) and tk.sin_factura), 0), 'n_sin', count(*) filter (where not ticket_facturado(t.id) and tk.sin_factura),
        'pendiente', coalesce(sum(t.total) filter (where not ticket_facturado(t.id) and not tk.sin_factura and t.total > 0), 0),
        'n_pendiente', count(*) filter (where not ticket_facturado(t.id) and not tk.sin_factura and t.total > 0),
        'activa', coalesce((select activa from facturacion where id = 1), false),
        'ambiente', (select ambiente from facturacion where id = 1))
      from t join tickets tk on tk.id = t.id),
    'prev', case when p_comparar then (select jsonb_build_object(
        'ventas', coalesce(sum(total), 0), 'unidades', coalesce(sum(unidades), 0), 'mesas', count(*),
        'ticket_prom', case when count(*) > 0 then round(sum(total) / count(*)) end,
        'por_cubierto', case when sum(comensales) > 0 then round(sum(total) filter (where comensales > 0) / sum(comensales)) end) from tp) end,
    'serie', serie_ventas(p_desde, p_hasta, p_f),
    'calor', (select coalesce(jsonb_agg(jsonb_build_object('dow', d, 'h', h, 'v', v)), '[]') from
               (select extract(dow from jornada)::int d, hora_local(hora) h, sum(total) v from t group by 1, 2) z),
    'por_dia', (select coalesce(jsonb_agg(jsonb_build_object('dow', d, 'v', round(v / dias))), '[]') from
               (select extract(dow from jornada)::int d, sum(total) v, count(distinct jornada) dias from t group by 1) z),
    'mozos', (select coalesce(jsonb_agg(jsonb_build_object('id', mozo_id, 'nombre', coalesce(nombre, 'Sin mozo'), 'mesas', nm, 'vendido', v, 'cubiertos', c) order by v desc), '[]') from
               (select mozo_id, max(mozo_nombre) nombre, count(*) nm, sum(total) v, sum(comensales) c from t group by mozo_id) z),
    'productos', (select coalesce(jsonb_agg(jsonb_build_object('nombre', nombre, 'categoria', categoria, 'unidades', q, 'vendido', v,
                   'antes', (select q from itp where itp.nombre = z.nombre)) order by v desc), '[]') from
               (select nombre, max(categoria) categoria, sum(cantidad) q, sum(cantidad * precio) v from it group by nombre limit 60) z),
    'categorias', (select coalesce(jsonb_agg(jsonb_build_object('nombre', c, 'v', v) order by v desc), '[]') from
               (select coalesce(categoria, 'Otros') c, sum(cantidad * precio) v from it group by 1) z),
    'medios', (select coalesce(jsonb_agg(jsonb_build_object('nombre', medio, 'v', v) order by v desc), '[]') from
               (select pt.medio, round(sum(pt.venta * case when tt.total > 0 then t.total / tt.total else 1 end)) v
                from t join tickets tt on tt.id = t.id join pagos_ticket pt on pt.ticket_id = t.id group by 1) z)
  ) into r;
  return r;
end $function$;

-- >>> 20261202000022_otras_bebidas.sql
-- =====================================================================
-- Última Vuelta · "Vinos" pasa a llamarse "Otras bebidas con alcohol"
--   (ahí van los vinos, el whisky y cualquier otra bebida con alcohol que no sea trago ni cerveza)
--   Lo vendido antes también pasa al nombre nuevo, para que los tableros lo muestren junto.
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor.
--   Se puede pegar más de una vez.
-- =====================================================================

update categorias set nombre = 'Otras bebidas con alcohol'
where nombre = 'Vinos' and not exists (select 1 from categorias where nombre = 'Otras bebidas con alcohol');
update ticket_items set categoria = 'Otras bebidas con alcohol' where categoria = 'Vinos';

-- >>> 20261203000023_cuenta_corriente.sql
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

-- >>> 20261203000024_facturas_pendientes.sql
-- =====================================================================
-- Última Vuelta · Cobro "Sin factura" por defecto y facturas pendientes de ARCA
--   · Al cobrar, viene elegido "Sin factura" (se cambia en cada cobro, o en
--     Administración → Facturación si algún día se quiere al revés).
--   · Las facturas que no se pudieron hacer (ARCA caído o lento) quedan en la Caja, en
--     "Facturas pendientes de ARCA", para reintentarlas cuando vuelva. Se pueden seguir cobrando
--     y facturando otras mesas mientras tanto.
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor.
--   Se puede pegar más de una vez.
-- =====================================================================

alter table facturacion alter column facturar_siempre set default false;
update facturacion set facturar_siempre = false where facturar_siempre;

-- Las facturas que faltan: las pendientes (ARCA no contestó) y las rechazadas que todavía no se rehicieron
-- (de cobros que no se marcaron "sin factura"), en el ambiente con que se factura hoy
create or replace function facturas_pendientes() returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(x order by x->>'creado'), '[]') from (
    select jsonb_build_object('id', f.id, 'ticket_id', t.id, 'jornada', t.jornada, 'hora', t.hora, 'total', t.total,
             'mesa', coalesce(t.mesa_nombre, 'Mesa ' || t.mesa_numero), 'estado', f.estado, 'error', f.error, 'creado', f.creado) x
    from facturas f join tickets t on t.id = f.ticket_id
    where es_gestion() and f.tipo = 11 and f.ambiente = (select ambiente from facturacion where id = 1)
      and (f.estado = 'pendiente'
           or (f.estado = 'rechazada' and not t.sin_factura and f.creado > now() - interval '60 days'
               and not exists (select 1 from facturas g where g.ticket_id = t.id and g.tipo = 11 and g.ambiente = f.ambiente and g.estado <> 'rechazada' and not g.anulada)
               and f.id = (select max(h.id) from facturas h where h.ticket_id = t.id and h.tipo = 11 and h.ambiente = f.ambiente)))
  ) s
$$;
grant execute on function facturas_pendientes() to authenticated;

-- >>> 20261203000025_notas_credito.sql
-- =====================================================================
-- Última Vuelta · Notas de crédito: por el total o por una parte, con motivo
--   · Una factura se puede anular entera o en parte (varias notas de crédito, hasta su total).
--   · La nota de crédito guarda el motivo y lo muestra impreso.
--   · Si ARCA no contesta, la nota de crédito queda en "Facturas pendientes de ARCA" (Caja).
--   Después de pegarla, volvé a publicar la función arca (funciones/arca.ts).
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor.
--   Se puede pegar más de una vez.
-- =====================================================================

alter table facturas add column if not exists motivo text check (length(motivo) <= 200);

create or replace function factura_publica(p_codigo text) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'tipo', f.tipo, 'punto_venta', f.punto_venta, 'numero', f.numero, 'fecha', f.fecha, 'total', f.total,
    'doc_tipo', f.doc_tipo, 'doc_nro', f.doc_nro, 'receptor', f.receptor, 'cond_iva_receptor', f.cond_iva_receptor,
    'estado', f.estado, 'cae', f.cae, 'cae_vence', f.cae_vence, 'ambiente', f.ambiente, 'anulada', f.anulada,
    'emisor', jsonb_build_object('cuit', e.cuit, 'razon_social', e.razon_social, 'nombre_fantasia', e.nombre_fantasia,
                                 'domicilio', e.domicilio, 'iibb', e.iibb, 'inicio_actividades', e.inicio_actividades),
    'asociada', (select jsonb_build_object('tipo', a.tipo, 'punto_venta', a.punto_venta, 'numero', a.numero, 'fecha', a.fecha, 'total', a.total) from facturas a where a.id = f.asociada_id),
    'motivo', f.motivo,
    'mesa', t.mesa_numero, 'subtotal', t.subtotal, 'descuento_pct', t.descuento_pct,
    'items', (select coalesce(jsonb_agg(jsonb_build_object('nombre', i.nombre, 'cantidad', i.cantidad, 'precio', i.precio) order by i.id), '[]')
              from ticket_items i where i.ticket_id = coalesce(f.ticket_id, (select a.ticket_id from facturas a where a.id = f.asociada_id))))
  from facturas f cross join facturacion e
  left join tickets t on t.id = coalesce(f.ticket_id, (select a.ticket_id from facturas a where a.id = f.asociada_id))
  where f.codigo = p_codigo and length(p_codigo) >= 12 and f.estado = 'autorizada'
$$;

create or replace function facturas_pendientes() returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(x order by x->>'creado'), '[]') from (
    select jsonb_build_object('id', f.id, 'tipo', f.tipo, 'ticket_id', t.id, 'jornada', t.jornada, 'hora', t.hora, 'total', t.total,
             'mesa', coalesce(t.mesa_nombre, 'Mesa ' || t.mesa_numero), 'estado', f.estado, 'error', f.error, 'creado', f.creado) x
    from facturas f join tickets t on t.id = f.ticket_id
    where es_gestion() and f.tipo = 11 and f.ambiente = (select ambiente from facturacion where id = 1)
      and (f.estado = 'pendiente'
           or (f.estado = 'rechazada' and not t.sin_factura and f.creado > now() - interval '60 days'
               and not exists (select 1 from facturas g where g.ticket_id = t.id and g.tipo = 11 and g.ambiente = f.ambiente and g.estado <> 'rechazada' and not g.anulada)
               and f.id = (select max(h.id) from facturas h where h.ticket_id = t.id and h.tipo = 11 and h.ambiente = f.ambiente)))
    union all
    -- Notas de crédito que ARCA no contestó
    select jsonb_build_object('id', nc.id, 'tipo', 13, 'asociada_id', a.id, 'asociada_numero', a.numero, 'asociada_pv', a.punto_venta, 'ticket_id', a.ticket_id,
             'jornada', nc.fecha, 'hora', nc.creado, 'total', nc.total, 'mesa', null, 'estado', nc.estado, 'error', nc.error, 'creado', nc.creado, 'motivo', nc.motivo)
    from facturas nc join facturas a on a.id = nc.asociada_id
    where es_gestion() and nc.tipo = 13 and nc.estado = 'pendiente' and nc.ambiente = (select ambiente from facturacion where id = 1)
  ) s
$$;
grant execute on function facturas_pendientes() to authenticated;

-- >>> 20261203000026_compra_bebidas.sql
-- =====================================================================
-- Última Vuelta · Compras de bebidas que se venden por unidad
--   En una compra, además de artículos, se pueden cargar bebidas de la carta (latas, botellas, porrones):
--   suman directo a lo que se vende (productos.stock). Si la bebida no se contaba por unidad, empieza a contarse.
--   Anular la compra también las descuenta.
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor (una vez; se puede volver a pegar).
-- =====================================================================

create or replace function registrar_compra(p_items jsonb, p_proveedor bigint default null, p_numero text default null,
                                            p_fecha date default null, p_pago text default 'pendiente',
                                            p_proveedor_nuevo text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_prov bigint := p_proveedor; v_fecha date := coalesce(p_fecha, hoy_local()); v_c bigint; v_tot numeric := 0;
  x jsonb; i insumos; pr productos; v_cant numeric; v_monto numeric; v_cu numeric; v_plazo int; v_nombre text; v_n int := 0; v_cuenta bigint;
begin
  perform exigir(es_gestion(), 'Solo dueños y encargados cargan compras.');
  perform exigir(jsonb_typeof(p_items) = 'array' and jsonb_array_length(p_items) between 1 and 80, 'La compra no tiene artículos.');
  if v_prov is null and length(trim(coalesce(p_proveedor_nuevo, ''))) > 0 then
    insert into proveedores (nombre) values (trim(p_proveedor_nuevo))
    on conflict (nombre) do update set nombre = excluded.nombre returning id into v_prov;
  end if;
  if p_pago is not null and p_pago <> 'pendiente' then
    v_cuenta := p_pago::bigint;
    perform exigir(exists (select 1 from cuentas where id = v_cuenta), 'La cuenta no existe.');
  end if;

  insert into compras (proveedor_id, numero, fecha, usuario_id) values (v_prov, nullif(trim(p_numero), ''), v_fecha, auth.uid()) returning id into v_c;
  for x in select * from jsonb_array_elements(p_items) loop
    v_cant := (x->>'cantidad')::numeric; v_monto := coalesce(nullif(x->>'total', '')::numeric, 0);
    if nullif(x->>'producto_id', '') is not null then
      -- Bebida de la carta que se vende por unidad: suma a lo que se vende
      select * into pr from productos where id = (x->>'producto_id')::bigint for update;
      perform exigir(found, 'Una de las bebidas no existe.');
      perform exigir(v_cant > 0 and v_cant = trunc(v_cant) and v_monto >= 0, format('Revisá cantidad (en unidades enteras) y precio de %s.', pr.nombre));
      v_cu := case when v_monto > 0 then v_monto / v_cant else 0 end;
      insert into movimientos_stock (producto_id, tipo, cantidad, costo_unit, jornada, compra_id, usuario_id, nota)
      values (pr.id, 'compra', v_cant, round(v_cu, 4), jornada_actual(), v_c, auth.uid(),
              case when not pr.controla_stock then 'Empieza a contarse por unidad' end);
      update productos set stock = case when controla_stock then stock else 0 end + v_cant, controla_stock = true where id = pr.id;
      v_tot := v_tot + v_monto;
      v_n := v_n + 1; v_nombre := pr.nombre;
      continue;
    end if;
    select * into i from insumos where id = (x->>'insumo_id')::bigint for update;
    perform exigir(found, 'Uno de los artículos no existe.');
    perform exigir(v_cant > 0 and v_monto >= 0, format('Revisá cantidad y precio de %s.', i.nombre));
    v_cu := case when v_monto > 0 then v_monto / v_cant else i.costo end;
    insert into movimientos_stock (insumo_id, tipo, cantidad, costo_unit, jornada, compra_id, usuario_id)
    values (i.id, 'compra', v_cant, round(v_cu, 4), jornada_actual(), v_c, auth.uid());
    update insumos set cantidad = cantidad + v_cant, costo = round(v_cu, 4),
      vence = coalesce(nullif(x->>'vence', '')::date, case when cantidad <= 0 then null else vence end),
      proveedor_id = coalesce(proveedor_id, v_prov)
    where id = i.id;
    v_tot := v_tot + case when v_monto > 0 then v_monto else v_cant * i.costo end;
    v_n := v_n + 1; v_nombre := i.nombre;
  end loop;
  update compras set total = round(v_tot, 2) where id = v_c;

  if v_tot > 0 then
    select plazo_dias into v_plazo from proveedores where id = v_prov;
    insert into gastos (fecha, concepto, categoria, monto, proveedor_id, estado, cuenta_id, pagado_el, vence, origen, compra_id, usuario_id)
    values (v_fecha,
            case when nullif(trim(p_numero), '') is not null then 'Factura ' || trim(p_numero)
                 when v_n = 1 then 'Compra: ' || v_nombre else format('Compra de %s artículos', v_n) end,
            'Mercadería', round(v_tot, 2), v_prov,
            case when v_cuenta is null then 'pendiente' else 'pagado' end, v_cuenta,
            case when v_cuenta is null then null else v_fecha end,
            case when v_cuenta is null then v_fecha + coalesce(v_plazo, 0) end, 'compra', v_c, auth.uid());
  end if;
  return jsonb_build_object('compra', v_c, 'total', round(v_tot, 2), 'articulos', v_n, 'proveedor', v_prov);
end $$;

create or replace function anular_compra(p_compra bigint) returns jsonb
language plpgsql security definer set search_path = public as $$
declare m record; v_prev numeric; v_n int := 0; v_total numeric;
begin
  perform exigir(es_gestion(), 'Solo dueños y encargados anulan compras.');
  select total into v_total from compras where id = p_compra for update;
  perform exigir(found, 'No encontramos esa compra.');
  for m in select ms.id, ms.insumo_id, ms.cantidad, ms.costo_unit, ms.hora, i.costo
           from movimientos_stock ms join insumos i on i.id = ms.insumo_id
           where ms.compra_id = p_compra and ms.tipo = 'compra' for update of i loop
    -- El costo que tenía antes de esta compra (la compra anterior de ese artículo)
    select costo_unit into v_prev from movimientos_stock
     where insumo_id = m.insumo_id and tipo = 'compra' and costo_unit > 0 and id <> m.id
       and (compra_id is distinct from p_compra) and (hora, id) < (m.hora, m.id)
     order by hora desc, id desc limit 1;
    update insumos set cantidad = cantidad - m.cantidad,
                       costo = case when v_prev is not null and costo = m.costo_unit then v_prev else costo end
     where id = m.insumo_id;
    v_n := v_n + 1;
  end loop;
  -- Las bebidas por unidad que había sumado
  for m in select producto_id, sum(cantidad) as cantidad, coalesce(bool_or(nota = 'Empieza a contarse por unidad'), false) as activo_control
           from movimientos_stock
           where compra_id = p_compra and tipo = 'compra' and producto_id is not null group by producto_id loop
    -- Si esta compra fue la que hizo que se cuente por unidad y no queda nada, vuelve a como estaba (si no, quedaría "Agotado")
    update productos set stock = stock - m.cantidad,
                         controla_stock = not (m.activo_control and stock - m.cantidad <= 0) and controla_stock
     where id = m.producto_id;
    v_n := v_n + 1;
  end loop;
  delete from movimientos_stock where compra_id = p_compra;
  delete from gastos where compra_id = p_compra and origen = 'compra';
  delete from compras where id = p_compra;
  return jsonb_build_object('articulos', v_n, 'total', v_total);
end $$;

revoke execute on function anular_compra(bigint) from public, anon;
grant execute on function anular_compra(bigint) to authenticated, service_role;

-- >>> 20261204000027_factura_obligatoria.sql
-- =====================================================================
-- Última Vuelta · Cobros con tarjeta, débito, QR o transferencia: siempre con factura
--   medios_pago.exige_factura: los medios electrónicos van siempre con Factura C (se elige en Administración → Cuentas).
--   Un ticket cobrado (aunque sea en parte) con uno de esos medios no se puede marcar "sin factura".
--   facturas_pendientes() suma lo que quedó para facturar:
--     · estado 'falta': cobros con esos medios que no tienen factura (de los últimos 60 días)
--     · estado 'cuenta': consumos a cuenta corriente sin factura de clientes que pagaron su cuenta con esos medios
--   (aparecen en la Caja, en "Facturas pendientes de ARCA", y en el número del menú).
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor (una vez; se puede volver a pegar).
-- =====================================================================

alter table medios_pago add column if not exists exige_factura boolean not null default false;
-- Los electrónicos, de entrada (después se cambia en Administración → Cuentas)
update medios_pago set exige_factura = true
 where nombre ~* '(d[eé]bito|cr[eé]dito|tarjeta|transfer|qr|mercado|posnet|link|modo)' and nombre <> 'Cuenta corriente'
   and not exige_factura
   and not exists (select 1 from parametros where clave = 'exige_factura_inicial');
insert into parametros (clave, valor) values ('exige_factura_inicial', 'hecho') on conflict (clave) do nothing;

-- ¿Este ticket se cobró (en todo o en parte) con un medio que exige factura?
create or replace function ticket_exige_factura(p_ticket bigint) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from pagos_ticket pt join medios_pago mp on mp.nombre = pt.medio
                 where pt.ticket_id = p_ticket and mp.exige_factura and pt.monto > 0)
$$;
grant execute on function ticket_exige_factura(bigint) to authenticated, service_role;

create or replace function ticket_sin_factura(p_ticket bigint, p_valor boolean default true) returns void
language plpgsql security definer set search_path = public as $$
declare v_medios text;
begin
  perform exigir(es_salon(), 'Tu usuario no puede cambiar esto.');
  perform exigir(not coalesce(p_valor, true) or not exists (select 1 from facturas f where f.ticket_id = p_ticket and f.tipo = 11 and f.estado = 'autorizada' and not f.anulada),
                 'Esa mesa ya tiene factura. Para sacársela, anulala con nota de crédito.');
  if coalesce(p_valor, true) and ticket_exige_factura(p_ticket) then
    select string_agg(distinct pt.medio, ', ') into v_medios from pagos_ticket pt join medios_pago mp on mp.nombre = pt.medio
     where pt.ticket_id = p_ticket and mp.exige_factura;
    raise exception 'Se cobró con %: tiene que llevar factura.', v_medios using errcode = 'P0001';
  end if;
  update tickets set sin_factura = coalesce(p_valor, true) where id = p_ticket;
  perform exigir(found, 'No encontramos ese cobro.');
end $$;
revoke execute on function ticket_sin_factura(bigint, boolean) from public, anon;
grant execute on function ticket_sin_factura(bigint, boolean) to authenticated, service_role;

-- Los que estaban marcados "sin factura" pero se cobraron con un medio que la exige vuelven a contar como pendientes
update tickets t set sin_factura = false where t.sin_factura and ticket_exige_factura(t.id);

create or replace function facturas_pendientes() returns jsonb
language sql stable security definer set search_path = public as $$
  with e as (select activa, ambiente from facturacion where id = 1)
  select coalesce(jsonb_agg(x order by x->>'creado'), '[]') from (
    select jsonb_build_object('id', f.id, 'tipo', f.tipo, 'ticket_id', t.id, 'jornada', t.jornada, 'hora', t.hora, 'total', t.total,
             'mesa', coalesce(t.mesa_nombre, 'Mesa ' || t.mesa_numero), 'estado', f.estado, 'error', f.error, 'creado', f.creado) x
    from facturas f join tickets t on t.id = f.ticket_id
    where es_gestion() and f.tipo = 11 and f.ambiente = (select ambiente from e)
      and (f.estado = 'pendiente'
           or (f.estado = 'rechazada' and not t.sin_factura and f.creado > now() - interval '60 days'
               and not exists (select 1 from facturas g where g.ticket_id = t.id and g.tipo = 11 and g.ambiente = f.ambiente and g.estado <> 'rechazada' and not g.anulada)
               and f.id = (select max(h.id) from facturas h where h.ticket_id = t.id and h.tipo = 11 and h.ambiente = f.ambiente)))
    union all
    -- Notas de crédito que ARCA no contestó
    select jsonb_build_object('id', nc.id, 'tipo', 13, 'asociada_id', a.id, 'asociada_numero', a.numero, 'asociada_pv', a.punto_venta, 'ticket_id', a.ticket_id,
             'jornada', nc.fecha, 'hora', nc.creado, 'total', nc.total, 'mesa', null, 'estado', nc.estado, 'error', nc.error, 'creado', nc.creado, 'motivo', nc.motivo)
    from facturas nc join facturas a on a.id = nc.asociada_id
    where es_gestion() and nc.tipo = 13 and nc.estado = 'pendiente' and nc.ambiente = (select ambiente from e)
    union all
    -- Cobros con tarjeta, débito, QR o transferencia que quedaron sin factura (nunca se pidió)
    select jsonb_build_object('id', -t.id, 'tipo', 11, 'ticket_id', t.id, 'jornada', t.jornada, 'hora', t.hora, 'total', t.total,
             'mesa', coalesce(t.mesa_nombre, 'Mesa ' || t.mesa_numero), 'estado', 'falta', 'error', null, 'creado', t.hora,
             'medios', (select string_agg(distinct pt.medio, ', ') from pagos_ticket pt join medios_pago mp on mp.nombre = pt.medio where pt.ticket_id = t.id and mp.exige_factura))
    from tickets t
    where es_gestion() and (select activa from e) and t.total > 0 and t.jornada >= jornada_actual() - 60
      and ticket_exige_factura(t.id)
      and not exists (select 1 from facturas f where f.ticket_id = t.id and f.tipo = 11 and f.ambiente = (select ambiente from e)
                      and (f.estado in ('pendiente', 'rechazada') or (f.estado = 'autorizada' and not f.anulada)))
    union all
    -- Consumos a cuenta corriente sin factura de clientes que pagaron su cuenta con esos medios
    select jsonb_build_object('id', -t.id, 'tipo', 11, 'ticket_id', t.id, 'jornada', t.jornada, 'hora', t.hora, 'total', t.total,
             'mesa', coalesce(t.mesa_nombre, 'Mesa ' || t.mesa_numero), 'estado', 'cuenta', 'error', null, 'creado', t.hora,
             'cliente', c.nombre, 'cliente_doc', c.documento,
             'medios', (select string_agg(distinct m.medio, ', ') from cc_movimientos m join medios_pago mp on mp.nombre = m.medio
                        where m.cliente_id = c.id and m.tipo = 'pago' and mp.exige_factura))
    from tickets t join clientes c on c.id = t.cliente_id
    where es_gestion() and (select activa from e) and t.total > 0 and t.jornada >= jornada_actual() - 90
      and not ticket_exige_factura(t.id)
      and exists (select 1 from cc_movimientos m join medios_pago mp on mp.nombre = m.medio
                  where m.cliente_id = c.id and m.tipo = 'pago' and mp.exige_factura and m.jornada >= t.jornada)
      and not exists (select 1 from facturas f where f.ticket_id = t.id and f.tipo = 11 and f.ambiente = (select ambiente from e)
                      and (f.estado in ('pendiente', 'rechazada') or (f.estado = 'autorizada' and not f.anulada)))
  ) s
$$;
grant execute on function facturas_pendientes() to authenticated;

-- >>> 20261204000028_plano_salon.sql
-- =====================================================================
-- Última Vuelta · Plano del salón
--   Dónde está cada mesa en el dibujo del local (pantalla Mesas → Plano) y su forma.
--   plano_x / plano_y: posición en el dibujo (0 a 100 de ancho, 0 a 64 de alto). Sin posición, la app
--   la ubica sola en un lugar de arranque hasta que alguien la acomoda.
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor (una vez; se puede volver a pegar).
-- =====================================================================

alter table mesas add column if not exists plano_x numeric(5,2);
alter table mesas add column if not exists plano_y numeric(5,2);
alter table mesas add column if not exists forma text not null default 'cuadrada';
do $$ begin
  alter table mesas add constraint mesas_forma check (forma in ('cuadrada', 'larga', 'redonda', 'box'));
exception when duplicate_object then null; end $$;

-- >>> 20261204000029_carta_solo_ver.sql
-- =====================================================================
-- Última Vuelta · Carta "solo para ver" (sin mesa)
--   carta_publica('ver') devuelve la carta sin mesa: para un QR general (en la puerta, en Instagram).
--   Desde ahí no se puede pedir ni llamar al mozo (eso sigue siendo con el QR de cada mesa).
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor (una vez; se puede volver a pegar).
-- =====================================================================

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
    return jsonb_build_object('local', param('nombre_local', ''), 'bajada', param('bajada_local', ''), 'mesa', null, 'solo_ver', true,
      'categorias', v_cats, 'pedidos', '[]'::jsonb, 'llamado', false, 'cuenta', false);
  end if;
  select * into m from mesas where token = p_token and activa;
  if not found then return null; end if;
  return jsonb_build_object(
    'local', param('nombre_local', ''), 'bajada', param('bajada_local', ''), 'mesa', m.numero,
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

-- >>> 20261204000030_reporte_semanal.sql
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

-- >>> 20261204000031_pedir_desde_carta.sql
-- =====================================================================
-- Última Vuelta · Pedir desde la carta general (el QR sin mesa)
--   mesas_para_pedir(): las mesas habilitadas (número y zona; sin sus QR) para elegir "¿dónde estás?".
--   pedir_desde_carta(): manda el pedido a esa mesa, o a una cuenta nueva en la barra con el nombre.
--   Igual que con el QR de la mesa, el pedido espera que el mozo lo confirme. Devuelve el QR de esa mesa
--   para que el cliente siga ahí (ver cómo va, llamar al mozo, pedir la cuenta).
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor (una vez; se puede volver a pegar).
-- =====================================================================

create or replace function mesas_para_pedir() returns table (numero int, zona text)
language sql stable security definer set search_path = public as $$
  select numero, zona from mesas where activa and not temporal order by numero
$$;
grant execute on function mesas_para_pedir() to anon, authenticated;

create or replace function pedir_desde_carta(p_mesa int, p_nombre text, p_items jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare m mesas; v_id bigint; v_num int;
begin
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
revoke execute on function pedir_desde_carta(int, text, jsonb) from public;
grant execute on function pedir_desde_carta(int, text, jsonb) to anon, authenticated;

-- La carta de una cuenta de la barra muestra el nombre (no el número interno)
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
    return jsonb_build_object('local', param('nombre_local', ''), 'bajada', param('bajada_local', ''), 'mesa', null, 'solo_ver', true,
      'categorias', v_cats, 'pedidos', '[]'::jsonb, 'llamado', false, 'cuenta', false);
  end if;
  select * into m from mesas where token = p_token and activa;
  if not found then return null; end if;
  return jsonb_build_object(
    'local', param('nombre_local', ''), 'bajada', param('bajada_local', ''), 'mesa', m.numero,
    'nombre_cuenta', case when m.temporal then m.nombre end,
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

-- >>> 20261204000032_pago_parcial.sql
-- =====================================================================
-- Última Vuelta · Pago parcial de una mesa
--   Cuando alguien se va antes y deja una plata (sin elegir productos): se cobra ese monto
--   (con su medio de pago, su ticket y su factura si corresponde) y la mesa sigue abierta con lo que falta.
--   Al cobrar la mesa, lo pagado a cuenta se descuenta del total.
--   El pago parcial es un ticket sin productos (para no contar dos veces la venta de cada producto):
--   los productos van en el ticket final, que lleva "a_cuenta" con lo ya pagado.
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor (una vez; se puede volver a pegar).
-- =====================================================================

alter table tickets add column if not exists a_cuenta numeric(14,2) not null default 0;        -- lo pagado antes en pagos parciales
alter table tickets add column if not exists es_parcial boolean not null default false;      -- es un pago parcial
alter table tickets add column if not exists parcial_quien text;                             -- quién pagó (opcional)
alter table tickets add column if not exists parcial_mesa bigint references mesas(id) on delete set null;  -- la mesa, mientras sigue abierta
alter table tickets add column if not exists parcial_de bigint references tickets(id) on delete set null;  -- el ticket final de la mesa
create index if not exists tickets_parcial_mesa_idx on tickets (parcial_mesa) where parcial_mesa is not null;
alter table mesas add column if not exists pagado numeric(14,2) not null default 0;          -- pagado a cuenta (para mostrar)

-- ------------------------------------------------ cobrar una parte
create or replace function pago_parcial(p_mesa bigint, p_monto numeric, p_medio text, p_pagos jsonb default null, p_propina numeric default 0, p_quien text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  m mesas; v_t bigint; v_sub numeric; v_pagado numeric; v_falta numeric; v_j date := jornada_caja(); x jsonb; v_suma numeric := 0; v_medio text;
  v_monto numeric := round(coalesce(p_monto, 0), 2); v_prop numeric := round(coalesce(p_propina, 0), 2);
begin
  perform exigir(es_salon(), 'Tu usuario no puede cobrar.');
  select * into m from mesas where id = mesa_principal(p_mesa) for update;
  perform exigir(found, 'La mesa no existe.');
  perform exigir(v_monto > 0, 'Poné cuánto paga.');
  perform exigir(v_prop >= 0, 'La propina no puede ser negativa.');
  select sum(i.cantidad * i.precio) into v_sub from pedido_items i join pedidos p on p.id = i.pedido_id
   where p.mesa_id = m.id and p.ticket_id is null and p.confirmado;
  perform exigir(v_sub is not null, format('%s no tiene nada para cobrar.', nombre_mesa(m)));
  select coalesce(sum(total), 0) into v_pagado from tickets where parcial_mesa = m.id and parcial_de is null;
  v_falta := v_sub - v_pagado;
  perform exigir(v_monto < v_falta, format('Falta pagar %s: si paga todo eso, usá «Todo junto».', plata_txt(v_falta)));

  if p_pagos is null or jsonb_typeof(p_pagos) <> 'array' or jsonb_array_length(p_pagos) = 0 then
    p_pagos := jsonb_build_array(jsonb_build_object('medio', p_medio, 'monto', v_monto + v_prop));
  end if;
  for x in select * from jsonb_array_elements(p_pagos) loop
    perform exigir(exists (select 1 from medios_pago where nombre = x->>'medio' and activo), 'Elegí un medio de pago.');
    perform exigir(x->>'medio' <> 'Cuenta corriente', 'Un pago parcial no se puede cargar a cuenta corriente: cargalo al cobrar la mesa.');
    perform exigir(coalesce((x->>'monto')::numeric, 0) >= 0, 'Revisá los montos de los pagos.');
    v_suma := v_suma + coalesce((x->>'monto')::numeric, 0);
  end loop;
  perform exigir(abs(v_suma - (v_monto + v_prop)) < 1, format('Los pagos suman %s y hay que cobrar %s.', plata_txt(v_suma), plata_txt(v_monto + v_prop)));
  select e->>'medio' into v_medio from jsonb_array_elements(p_pagos) e order by (e->>'monto')::numeric desc limit 1;

  insert into tickets (jornada, mesa_numero, mesa_nombre, mesa_abierta, comensales, mozo_id, mozo_nombre, subtotal, descuento_pct, total, propina, medio, cobrado_por,
                       costo, es_parcial, parcial_quien, parcial_mesa)
  values (v_j, case when m.tipo = 'mesa' then m.numero end, case when m.tipo <> 'mesa' then nombre_mesa(m) end, m.abierta, null, m.mozo_id,
          (select nombre from perfiles where id = m.mozo_id), v_monto, 0, v_monto, v_prop, v_medio, auth.uid(),
          0, true, nullif(left(trim(coalesce(p_quien, '')), 30), ''), m.id)
  returning id into v_t;
  insert into ticket_pagos (ticket_id, medio, monto)
  select v_t, e->>'medio', sum((e->>'monto')::numeric) from jsonb_array_elements(p_pagos) e where (e->>'monto')::numeric > 0 group by 2;

  update mesas set pagado = v_pagado + v_monto where id = m.id;
  perform anotar('Caja', 'evento', 'tickets', v_t::text, format('Pago parcial en %s: %s%s (%s). Falta %s', nombre_mesa(m), plata_txt(v_monto),
    coalesce(' de ' || nullif(trim(coalesce(p_quien, '')), ''), ''), v_medio, plata_txt(v_falta - v_monto)));
  return jsonb_build_object('id', v_t, 'total', v_monto, 'propina', v_prop, 'medio', v_medio, 'mesa', nombre_mesa(m), 'pagado', v_pagado + v_monto, 'falta', v_falta - v_monto);
end $$;
revoke execute on function pago_parcial(bigint, numeric, text, jsonb, numeric, text) from public, anon;
grant execute on function pago_parcial(bigint, numeric, text, jsonb, numeric, text) to authenticated;

-- ------------------------------------------------ cobrar la mesa: descuenta lo pagado a cuenta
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

  insert into ticket_items (ticket_id, producto_id, nombre, categoria, cantidad, precio, costo_unit, cortesia)
  select v_t, i.producto_id, i.nombre, c.nombre, sum(i.cantidad), i.precio, coalesce(costo_receta(i.producto_id), 0), i.cortesia
  from pedido_items i join pedidos p on p.id = i.pedido_id
  left join productos pr on pr.id = i.producto_id left join categorias c on c.id = pr.categoria_id
  where p.mesa_id = p_mesa and p.ticket_id is null and p.confirmado
  group by i.producto_id, i.nombre, c.nombre, i.precio, i.cortesia;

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

-- ------------------------------------------------ lo pagado a cuenta sigue a la mesa
-- Pasar a otra mesa
create or replace function mover_mesa(p_desde bigint, p_hacia bigint) returns void
language plpgsql security definer set search_path = public as $$
declare a mesas; b mesas;
begin
  perform exigir(es_salon(), 'Tu usuario no puede cambiar mesas.');
  select * into a from mesas where id = p_desde for update;
  select * into b from mesas where id = p_hacia for update;
  perform exigir(a.id is not null and b.id is not null and b.activa and not b.temporal, 'La mesa no existe.');
  perform exigir(b.estado = 'libre' and not exists (select 1 from pedidos where mesa_id = p_hacia and ticket_id is null),
                 format('La mesa %s no está libre.', b.numero));
  update pedidos set mesa_id = p_hacia where mesa_id = p_desde and ticket_id is null;
  update tickets set parcial_mesa = p_hacia where parcial_mesa = p_desde and parcial_de is null;
  update mesas set estado = case when a.estado = 'libre' then 'ocupada' else a.estado end, abierta = coalesce(a.abierta, now()),
                   comensales = a.comensales, mozo_id = coalesce(a.mozo_id, auth.uid()), pagado = a.pagado where id = p_hacia;
  update mesas set estado = 'libre', abierta = null, comensales = null, mozo_id = null, pagado = 0, activa = activa and not temporal where id = p_desde;
  delete from llamados where mesa_id = p_desde;
end $$;

-- Juntar mesas: lo pagado en las otras pasa a la principal
create or replace function juntar_mesas(p_principal bigint, p_otras bigint[]) returns void
language plpgsql security definer set search_path = public as $$
declare pr mesas; o mesas; v_id bigint; v_com int := 0;
begin
  perform exigir(es_salon(), 'Tu usuario no puede juntar mesas.');
  select * into pr from mesas where id = p_principal for update;
  perform exigir(found and pr.activa and not pr.temporal, 'Elegí una mesa del salón.');
  perform exigir(pr.junta_con is null, format('La mesa %s ya está junta con otra: elegí la principal.', pr.numero));
  perform exigir(coalesce(array_length(p_otras, 1), 0) between 1 and 12, 'Elegí con qué mesas se junta.');
  if pr.estado = 'libre' then
    update mesas set estado = 'ocupada', abierta = now(), mozo_id = auth.uid() where id = pr.id returning * into pr;
  end if;
  foreach v_id in array p_otras loop
    continue when v_id = pr.id;
    select * into o from mesas where id = v_id for update;
    perform exigir(found and o.activa and not o.temporal, 'Una de las mesas no es del salón.');
    perform exigir(o.junta_con is null or o.junta_con = pr.id, format('La mesa %s ya está junta con otra.', o.numero));
    perform exigir(not exists (select 1 from mesas where junta_con = o.id), format('La mesa %s tiene otras juntas: juntá todo en esa.', o.numero));
    v_com := v_com + coalesce(o.comensales, 0);
    update mesas set junta_con = pr.id, estado = 'ocupada', abierta = coalesce(o.abierta, pr.abierta), comensales = null,
                     mozo_id = coalesce(o.mozo_id, pr.mozo_id), pagado = 0 where id = o.id;
    -- Lo que tenía cargado (y lo que ya pagaron a cuenta) pasa a la principal
    update pedidos set mesa_id = pr.id where mesa_id = o.id and ticket_id is null;
    update tickets set parcial_mesa = pr.id where parcial_mesa = o.id and parcial_de is null;
    if exists (select 1 from llamados where mesa_id = o.id) then
      insert into llamados (mesa_id) values (pr.id) on conflict (mesa_id) do nothing;
      delete from llamados where mesa_id = o.id;
    end if;
  end loop;
  if v_com > 0 then update mesas set comensales = coalesce(comensales, 0) + v_com where id = pr.id; end if;
  update mesas set pagado = (select coalesce(sum(total), 0) from tickets where parcial_mesa = pr.id and parcial_de is null) where id = pr.id;
end $$;

-- Con plata pagada a cuenta, la mesa no se libera ni se cierra sola: hay que cobrarla
create or replace function liberar_mesa(p_mesa bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform exigir(es_salon(), 'Tu usuario no puede cambiar mesas.');
  perform exigir(not exists (select 1 from pedidos where mesa_id = p_mesa and ticket_id is null and confirmado),
                 'La mesa tiene pedidos: cobrala o anulá los pedidos primero.');
  perform exigir(not exists (select 1 from tickets where parcial_mesa = p_mesa and parcial_de is null),
                 'En esta mesa ya pagaron una parte: hay que cobrarla (o pasarle productos) antes de liberarla.');
  delete from pedidos where mesa_id = p_mesa and ticket_id is null;
  delete from llamados where mesa_id = p_mesa;
  update mesas set estado = 'libre', abierta = null, comensales = null, mozo_id = null, activa = activa and not temporal where id = p_mesa;
end $$;

create or replace function cerrar_si_vacia(p_mesa bigint) returns void
language sql security definer set search_path = public as $$
  update mesas set estado = 'libre', abierta = null, comensales = null, mozo_id = null, activa = false
  where id = p_mesa and temporal and activa and not exists (select 1 from pedidos where mesa_id = p_mesa and ticket_id is null)
    and not exists (select 1 from tickets where parcial_mesa = p_mesa and parcial_de is null)
$$;

-- >>> 20261205000033_borrar_gastos.sql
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

-- >>> 20261205000034_pausar_qr.sql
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

-- >>> 20261205000035_pausa_sin_stock.sql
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

-- >>> 20261205000036_reservas_tarde.sql
-- =====================================================================
-- Última Vuelta · Reservas: "Completo" solo cuando de verdad está lleno
--   Los horarios que ya no se pueden reservar por la página (faltan menos de las horas mínimas)
--   salían "Completo" aunque no hubiera nadie anotado. Ahora vienen marcados "tarde" y la página
--   dice "Ya no por acá" e invita a escribir por WhatsApp.
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor (una vez; se puede volver a pegar).
-- =====================================================================

create or replace function reservas_disponibles(p_fecha date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_cupo int := coalesce(nullif(param('reservas_cupo'), '')::int, 30);
        v_min interval := make_interval(hours => coalesce(nullif(param('reservas_min_horas'), '')::int, 2));
begin
  if p_fecha is null or p_fecha < jornada_actual() or p_fecha > jornada_actual() + coalesce(nullif(param('reservas_dias'), '')::int, 30)
     or dia_cerrado(p_fecha) then return '[]'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('hora', to_char(h, 'HH24:MI'),
            'tarde', reserva_momento(p_fecha, h) < now() + v_min,
            'libres', case when reserva_momento(p_fecha, h) < now() + v_min then 0 else greatest(v_cupo - reservados(p_fecha, h), 0) end) order by o), '[]')
          from unnest(horarios_reserva()) with ordinality as x(h, o));
end $$;

-- >>> 20261205000037_reservas_minutos.sql
-- =====================================================================
-- Última Vuelta · Reservas: anticipación en minutos
--   Antes había que reservar por la página con 2 horas de anticipación (a las 21:30 no se podía para las 23).
--   Ahora se cuenta en minutos y arranca en 30: a las 21:30 se puede reservar para las 22:00 en adelante.
--   Se cambia en Configuración → Reservas → "Hasta cuántos minutos antes".
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor (una vez; se puede volver a pegar).
-- =====================================================================

insert into parametros (clave, valor, descripcion)
values ('reservas_min_minutos', '30', 'Hasta cuántos minutos antes del horario se puede reservar por la página')
on conflict (clave) do nothing;

create or replace function reserva_anticipacion() returns interval
language sql stable set search_path = public as $$
  select make_interval(mins => greatest(0, coalesce(nullif(regexp_replace(param('reservas_min_minutos', ''), '[^0-9]', '', 'g'), '')::int, 30)))
$$;

create or replace function reservas_disponibles(p_fecha date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_cupo int := coalesce(nullif(param('reservas_cupo'), '')::int, 30);
        v_min interval := reserva_anticipacion();
begin
  if p_fecha is null or p_fecha < jornada_actual() or p_fecha > jornada_actual() + coalesce(nullif(param('reservas_dias'), '')::int, 30)
     or dia_cerrado(p_fecha) then return '[]'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('hora', to_char(h, 'HH24:MI'),
            'tarde', reserva_momento(p_fecha, h) < now() + v_min,
            'libres', case when reserva_momento(p_fecha, h) < now() + v_min then 0 else greatest(v_cupo - reservados(p_fecha, h), 0) end) order by o), '[]')
          from unnest(horarios_reserva()) with ordinality as x(h, o));
end $$;


create or replace function pedir_reserva(p_nombre text, p_telefono text, p_personas int, p_fecha date, p_hora text, p_nota text default null)
returns text language plpgsql security definer set search_path = public as $$
declare v_tel text := regexp_replace(coalesce(p_telefono, ''), '[^0-9]', '', 'g');
        v_hora time; v_max int := coalesce(nullif(param('reservas_max'), '')::int, 10);
        v_cupo int := coalesce(nullif(param('reservas_cupo'), '')::int, 30); v_cod text;
        v_llamar text := case when param('reservas_telefono', '') <> '' then ' Escribinos al ' || param('reservas_telefono') || '.' else '' end;
begin
  perform exigir(param('reservas_activas', 'si') = 'si', 'Por ahora no tomamos reservas por acá.' || v_llamar);
  perform exigir(length(trim(coalesce(p_nombre, ''))) between 2 and 60, 'Poné tu nombre.');
  perform exigir(length(v_tel) between 8 and 15, 'Revisá el teléfono: con código de área, sin el 0 ni el 15 (por ejemplo 2974123456).');
  perform exigir(p_personas between 1 and v_max, format('Para más de %s personas, escribinos y lo armamos.%s', v_max, v_llamar));
  perform exigir(length(coalesce(p_nota, '')) <= 200, 'La aclaración es muy larga.');
  perform exigir(p_fecha between jornada_actual() and jornada_actual() + coalesce(nullif(param('reservas_dias'), '')::int, 30), 'Elegí otra fecha.');
  perform exigir(not dia_cerrado(p_fecha), 'Ese día no abrimos.');
  begin v_hora := p_hora::time; exception when others then v_hora := null; end;
  perform exigir(v_hora = any (horarios_reserva()), 'Elegí uno de los horarios.');
  perform exigir(reserva_momento(p_fecha, v_hora) >= now() + reserva_anticipacion(),
                 'Ese horario ya no se puede reservar por acá.' || v_llamar);
  -- Una reserva por teléfono y por noche, y freno a pedidos en masa
  perform exigir(not exists (select 1 from reservas where telefono = v_tel and fecha = p_fecha and estado in ('pendiente', 'confirmada')),
                 'Ya tenés una reserva para esa noche. Si querés cambiarla, cancelala desde su link y hacé otra.');
  perform exigir((select count(*) from reservas where telefono = v_tel and estado in ('pendiente', 'confirmada') and fecha >= jornada_actual()) < 3,
                 'Ya tenés varias reservas hechas.' || v_llamar);
  perform exigir((select count(*) from reservas where origen = 'web' and creado > now() - interval '10 minutes') < 20,
                 'Estamos recibiendo muchas reservas. Probá de nuevo en unos minutos.');
  -- Que dos personas no se queden con el último lugar a la vez
  perform pg_advisory_xact_lock(hashtext('reserva ' || p_fecha || ' ' || v_hora));
  perform exigir(reservados(p_fecha, v_hora) + p_personas <= v_cupo,
                 'No quedan lugares para ese horario. Probá con otro.' || v_llamar);
  insert into reservas (nombre, telefono, personas, fecha, hora, nota, origen)
  values (trim(p_nombre), v_tel, p_personas, p_fecha, v_hora, nullif(trim(coalesce(p_nota, '')), ''), 'web')
  returning codigo into v_cod;
  return v_cod;
end $$;

-- >>> 20261207000038_promos.sql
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
-- >>> 20261215000039_eventos.sql
-- =====================================================================
-- Última Vuelta · Eventos con saldo cargado
--   El organizador deja una plata (se cobra y se factura como una venta: "Saldo del evento").
--   Se le asignan una o varias mesas; lo que consumen esas mesas sale de ese saldo al cobrarlas.
--   Lo que pase del saldo se cobra normal. Al cerrar el evento, lo que sobra queda para el bar.
--   La venta se cuenta una sola vez: el depósito es la venta; al cobrar las mesas, lo que sale del saldo
--   no vuelve a sumar (queda en "evento_usado"), pero los productos sí cuentan para stock y ranking.
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor (una vez; se puede volver a pegar).
-- =====================================================================

create table if not exists eventos (
  id          bigint generated always as identity primary key,
  nombre      text not null check (length(trim(nombre)) between 2 and 60),
  organizador text check (length(organizador) <= 80),
  telefono    text check (length(telefono) <= 30),
  nota        text check (length(nota) <= 300),
  fecha       date not null default jornada_actual(),
  estado      text not null default 'abierto' check (estado in ('abierto', 'cerrado')),
  creado      timestamptz not null default now(),
  cerrado_en  timestamptz,
  sobrante    numeric(14,2)
);
alter table eventos enable row level security;
drop policy if exists eventos_leer on eventos;
create policy eventos_leer on eventos for select to authenticated using ((select es_salon()) or (select es_gestion()));
grant select on eventos to authenticated;

alter table mesas add column if not exists evento_id bigint references eventos(id) on delete set null;
alter table tickets add column if not exists evento_id bigint references eventos(id) on delete set null;
alter table tickets add column if not exists evento_usado numeric(14,2) not null default 0;   -- lo que salió del saldo del evento
alter table tickets add column if not exists es_deposito boolean not null default false;      -- plata que dejó el organizador
create index if not exists tickets_evento_idx on tickets (evento_id) where evento_id is not null;

-- Lo que queda del saldo, sin contar lo que todavía no se cobró
create or replace function evento_disponible(p_evento bigint) returns numeric
language sql stable security definer set search_path = public as $$
  select coalesce((select sum(total) from tickets where evento_id = p_evento and es_deposito), 0)
       - coalesce((select sum(evento_usado) from tickets where evento_id = p_evento and not es_deposito), 0)
$$;

-- Cómo va cada evento: lo depositado, lo consumido (cobrado + lo que están tomando ahora) y lo que queda
create or replace function eventos_estado(p_todos boolean default false) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform exigir(es_salon() or es_gestion(), 'No tenés acceso a los eventos.');
  return coalesce((select jsonb_agg(x order by (x->>'estado') = 'cerrado', (x->>'creado') desc) from (
    select jsonb_build_object('id', e.id, 'nombre', e.nombre, 'organizador', e.organizador, 'telefono', e.telefono, 'nota', e.nota,
      'fecha', e.fecha, 'estado', e.estado, 'creado', e.creado, 'sobrante', e.sobrante,
      'depositado', dep.v, 'cobrado', usado.v, 'abierto', abierto.v, 'disponible', dep.v - usado.v,
      'saldo', dep.v - usado.v - abierto.v,
      'mesas', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'nombre', nombre_mesa(m), 'estado', m.estado) order by m.numero) from mesas m where m.evento_id = e.id), '[]'),
      'depositos', coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'total', t.total, 'medio', t.medio, 'hora', t.hora) order by t.hora) from tickets t where t.evento_id = e.id and t.es_deposito), '[]')) x
    from eventos e
    cross join lateral (select coalesce(sum(total), 0) v from tickets where evento_id = e.id and es_deposito) dep
    cross join lateral (select coalesce(sum(evento_usado), 0) v from tickets where evento_id = e.id and not es_deposito) usado
    cross join lateral (select coalesce(sum(i.cantidad * i.precio), 0) - coalesce((select sum(t.total) from tickets t join mesas m2 on m2.id = t.parcial_mesa where m2.evento_id = e.id and t.parcial_de is null), 0) v
                        from pedido_items i join pedidos p on p.id = i.pedido_id join mesas m on m.id = p.mesa_id
                        where m.evento_id = e.id and p.ticket_id is null and p.confirmado) abierto
    where p_todos or e.estado = 'abierto' or e.cerrado_en > now() - interval '30 days') z), '[]');
end $$;
revoke execute on function eventos_estado(boolean) from public, anon;
grant execute on function eventos_estado(boolean) to authenticated;

create or replace function crear_evento(p_nombre text, p_organizador text default null, p_telefono text default null, p_nota text default null) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_id bigint;
begin
  perform exigir(es_salon() or es_gestion(), 'Tu usuario no puede armar eventos.');
  insert into eventos (nombre, organizador, telefono, nota)
  values (trim(p_nombre), nullif(trim(coalesce(p_organizador, '')), ''), nullif(trim(coalesce(p_telefono, '')), ''), nullif(trim(coalesce(p_nota, '')), ''))
  returning id into v_id;
  perform anotar('Salón', 'evento', 'eventos', v_id::text, format('Armó el evento «%s»', trim(p_nombre)));
  return v_id;
end $$;

create or replace function editar_evento(p_evento bigint, p_nombre text, p_organizador text default null, p_telefono text default null, p_nota text default null) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform exigir(es_salon() or es_gestion(), 'Tu usuario no puede cambiar eventos.');
  update eventos set nombre = trim(p_nombre), organizador = nullif(trim(coalesce(p_organizador, '')), ''), telefono = nullif(trim(coalesce(p_telefono, '')), ''),
         nota = nullif(trim(coalesce(p_nota, '')), '') where id = p_evento;
  perform exigir(found, 'Ese evento ya no existe.');
end $$;

-- Cargar plata al saldo del evento: es una venta (va a la caja con su medio y se factura si corresponde)
create or replace function cargar_saldo_evento(p_evento bigint, p_monto numeric, p_medio text, p_pagos jsonb default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare e eventos; v_t bigint; v_m numeric := round(coalesce(p_monto, 0), 2); x jsonb; v_suma numeric := 0; v_medio text;
begin
  perform exigir(es_salon() or es_gestion(), 'Tu usuario no puede cobrar.');
  select * into e from eventos where id = p_evento for update;
  perform exigir(found, 'Ese evento ya no existe.');
  perform exigir(e.estado = 'abierto', 'El evento está cerrado.');
  perform exigir(v_m > 0, 'Poné cuánto deja.');
  if p_pagos is null or jsonb_typeof(p_pagos) <> 'array' or jsonb_array_length(p_pagos) = 0 then
    p_pagos := jsonb_build_array(jsonb_build_object('medio', p_medio, 'monto', v_m));
  end if;
  for x in select * from jsonb_array_elements(p_pagos) loop
    perform exigir(exists (select 1 from medios_pago where nombre = x->>'medio' and activo), 'Elegí un medio de pago.');
    perform exigir(x->>'medio' <> 'Cuenta corriente', 'El saldo de un evento no se puede cargar a cuenta corriente.');
    perform exigir(coalesce((x->>'monto')::numeric, 0) >= 0, 'Revisá los montos.');
    v_suma := v_suma + coalesce((x->>'monto')::numeric, 0);
  end loop;
  perform exigir(abs(v_suma - v_m) < 1, format('Los pagos suman %s y el saldo a cargar es %s.', plata_txt(v_suma), plata_txt(v_m)));
  select el->>'medio' into v_medio from jsonb_array_elements(p_pagos) el order by (el->>'monto')::numeric desc limit 1;
  insert into tickets (jornada, mesa_nombre, subtotal, descuento_pct, total, propina, medio, cobrado_por, costo, es_deposito, evento_id)
  values (jornada_caja(), left('Evento: ' || e.nombre, 60), v_m, 0, v_m, 0, v_medio, auth.uid(), 0, true, e.id)
  returning id into v_t;
  insert into ticket_pagos (ticket_id, medio, monto)
  select v_t, el->>'medio', sum((el->>'monto')::numeric) from jsonb_array_elements(p_pagos) el where (el->>'monto')::numeric > 0 group by 2;
  perform anotar('Caja', 'evento', 'tickets', v_t::text, format('Cargó %s al saldo del evento «%s» (%s)', plata_txt(v_m), e.nombre, v_medio));
  return jsonb_build_object('id', v_t, 'total', v_m, 'medio', v_medio, 'disponible', evento_disponible(e.id));
end $$;

-- Asignar (o sacar) una mesa al evento
create or replace function mesa_evento(p_mesa bigint, p_evento bigint) returns void
language plpgsql security definer set search_path = public as $$
declare m mesas;
begin
  perform exigir(es_salon() or es_gestion(), 'Tu usuario no puede cambiar mesas.');
  select * into m from mesas where id = mesa_principal(p_mesa) for update;
  perform exigir(found, 'La mesa no existe.');
  if p_evento is not null then
    perform exigir(exists (select 1 from eventos where id = p_evento and estado = 'abierto'), 'Ese evento está cerrado.');
  end if;
  update mesas set evento_id = p_evento where id = m.id or junta_con = m.id;
end $$;

-- Cerrar el evento: tiene que tener todas sus mesas cobradas. Lo que sobra queda para el bar.
create or replace function cerrar_evento(p_evento bigint) returns jsonb
language plpgsql security definer set search_path = public as $$
declare e eventos; v_sobra numeric;
begin
  perform exigir(es_salon() or es_gestion(), 'Tu usuario no puede cerrar eventos.');
  select * into e from eventos where id = p_evento for update;
  perform exigir(found, 'Ese evento ya no existe.');
  perform exigir(e.estado = 'abierto', 'El evento ya está cerrado.');
  perform exigir(not exists (select 1 from mesas m where m.evento_id = e.id and exists (select 1 from pedidos p where p.mesa_id = m.id and p.ticket_id is null and p.confirmado)),
                 'Todavía hay mesas del evento sin cobrar: cobralas primero.');
  v_sobra := greatest(0, evento_disponible(e.id));
  update mesas set evento_id = null where evento_id = e.id;
  update eventos set estado = 'cerrado', cerrado_en = now(), sobrante = v_sobra where id = e.id;
  perform anotar('Salón', 'evento', 'eventos', e.id::text, format('Cerró el evento «%s»%s', e.nombre,
    case when v_sobra > 0 then format('; sobraron %s (quedan para el bar)', plata_txt(v_sobra)) else '' end));
  return jsonb_build_object('sobrante', v_sobra);
end $$;

revoke execute on function crear_evento(text, text, text, text), editar_evento(bigint, text, text, text, text), cargar_saldo_evento(bigint, numeric, text, jsonb),
  mesa_evento(bigint, bigint), cerrar_evento(bigint), evento_disponible(bigint) from public, anon;
grant execute on function crear_evento(text, text, text, text), editar_evento(bigint, text, text, text, text), cargar_saldo_evento(bigint, numeric, text, jsonb),
  mesa_evento(bigint, bigint), cerrar_evento(bigint), evento_disponible(bigint) to authenticated;

-- ------------------------------------------------ cobrar una mesa del evento: usa el saldo
create or replace function cobrar_mesa(p_mesa bigint, p_medio text, p_descuento numeric default 0, p_pagos jsonb default null, p_propina numeric default 0)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  m mesas; v_t bigint; v_sub numeric; v_tot numeric; v_j date := jornada_caja(); r record; x jsonb; v_suma numeric := 0; v_medio text; v_prop numeric := round(coalesce(p_propina, 0), 2); v_pagado numeric; v_ev eventos; v_usado numeric := 0;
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
  -- Mesa de un evento: lo consumido sale del saldo que dejó el organizador (lo que pase de eso se cobra normal)
  if m.evento_id is not null then
    select * into v_ev from eventos where id = m.evento_id;
    if found and v_ev.estado = 'abierto' then
      v_usado := least(v_tot, greatest(0, evento_disponible(v_ev.id)));
      v_tot := v_tot - v_usado;
    end if;
  end if;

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

  insert into tickets (jornada, mesa_numero, mesa_nombre, mesa_abierta, comensales, mozo_id, mozo_nombre, subtotal, descuento_pct, total, a_cuenta, propina, medio, cobrado_por, evento_id, evento_usado,
                       min_cocina, min_barra)
  select v_j, case when m.tipo = 'mesa' then m.numero end, case when m.tipo <> 'mesa' then nombre_mesa(m) end, m.abierta, m.comensales, m.mozo_id,
         (select nombre from perfiles where id = m.mozo_id), v_sub, p_descuento, v_tot, v_pagado, v_prop, v_medio, auth.uid(), case when v_usado > 0 or v_ev.id is not null then v_ev.id end, v_usado,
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
  update mesas set estado = 'libre', abierta = null, comensales = null, mozo_id = null, pagado = 0, evento_id = null, activa = activa and not temporal where id = p_mesa;

  return jsonb_build_object('id', v_t, 'total', v_tot, 'subtotal', v_sub, 'propina', v_prop, 'a_cuenta', v_pagado, 'evento_usado', v_usado, 'evento', v_ev.nombre, 'medio', v_medio, 'mesa', nombre_mesa(m));
end $$;

-- ------------------------------------------------ al pasar o liberar una mesa
create or replace function mover_mesa(p_desde bigint, p_hacia bigint) returns void
language plpgsql security definer set search_path = public as $$
declare a mesas; b mesas;
begin
  perform exigir(es_salon(), 'Tu usuario no puede cambiar mesas.');
  select * into a from mesas where id = p_desde for update;
  select * into b from mesas where id = p_hacia for update;
  perform exigir(a.id is not null and b.id is not null and b.activa and not b.temporal, 'La mesa no existe.');
  perform exigir(b.estado = 'libre' and not exists (select 1 from pedidos where mesa_id = p_hacia and ticket_id is null),
                 format('La mesa %s no está libre.', b.numero));
  update pedidos set mesa_id = p_hacia where mesa_id = p_desde and ticket_id is null;
  update tickets set parcial_mesa = p_hacia where parcial_mesa = p_desde and parcial_de is null;
  update mesas set estado = case when a.estado = 'libre' then 'ocupada' else a.estado end, abierta = coalesce(a.abierta, now()),
                   comensales = a.comensales, mozo_id = coalesce(a.mozo_id, auth.uid()), pagado = a.pagado, evento_id = a.evento_id where id = p_hacia;
  update mesas set estado = 'libre', abierta = null, comensales = null, mozo_id = null, pagado = 0, evento_id = null, activa = activa and not temporal where id = p_desde;
  delete from llamados where mesa_id = p_desde;
end $$;

create or replace function liberar_mesa(p_mesa bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform exigir(es_salon(), 'Tu usuario no puede cambiar mesas.');
  perform exigir(not exists (select 1 from pedidos where mesa_id = p_mesa and ticket_id is null and confirmado),
                 'La mesa tiene pedidos: cobrala o anulá los pedidos primero.');
  perform exigir(not exists (select 1 from tickets where parcial_mesa = p_mesa and parcial_de is null),
                 'En esta mesa ya pagaron una parte: hay que cobrarla (o pasarle productos) antes de liberarla.');
  delete from pedidos where mesa_id = p_mesa and ticket_id is null;
  delete from llamados where mesa_id = p_mesa;
  update mesas set estado = 'libre', abierta = null, comensales = null, mozo_id = null, evento_id = null, activa = activa and not temporal where id = p_mesa;
end $$;

create or replace function cerrar_si_vacia(p_mesa bigint) returns void
language sql security definer set search_path = public as $$
  update mesas set estado = 'libre', abierta = null, comensales = null, mozo_id = null, evento_id = null, activa = false
  where id = p_mesa and temporal and activa and not exists (select 1 from pedidos where mesa_id = p_mesa and ticket_id is null)
    and not exists (select 1 from tickets where parcial_mesa = p_mesa and parcial_de is null)
$$;

-- >>> 20261215000040_cambiar_medio.sql
-- =====================================================================
-- Última Vuelta · Cambiar el medio de pago de un cobro
--   Si se cargó mal (ej.: puso Débito y el débito no pasó, pagaron en efectivo), se corrige desde Caja.
--   Cambia el medio de todo el ticket (cobro + propina). La caja y "Facturas pendientes" se actualizan solas.
--   No se puede pasar de/a Cuenta corriente (eso mueve la cuenta del cliente).
--   Con la caja de ese día ya cerrada, solo el dueño (cambia lo que debía haber en el cierre).
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor (una vez; se puede volver a pegar).
-- =====================================================================

create or replace function cambiar_medio_ticket(p_ticket bigint, p_medio text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare t tickets; v_antes text; v_monto numeric;
begin
  perform exigir(es_gestion(), 'El medio de pago lo cambian los dueños o el encargado.');
  select * into t from tickets where id = p_ticket for update;
  perform exigir(found, 'Ese ticket no existe.');
  perform exigir(exists (select 1 from medios_pago where nombre = p_medio and activo), 'Elegí un medio de pago.');
  perform exigir(p_medio <> 'Cuenta corriente', 'Para pasarlo a cuenta corriente, anulalo y volvé a cobrar la mesa a cuenta.');
  perform exigir(not exists (select 1 from ticket_pagos where ticket_id = t.id and medio = 'Cuenta corriente'),
                 'Este cobro tiene una parte a cuenta corriente: no se puede cambiar desde acá.');
  perform exigir(es_admin() or not exists (select 1 from jornadas where fecha = t.jornada and cerrada_en is not null),
                 'La caja de ese día ya está cerrada: solo el dueño puede cambiar el medio de pago.');
  select string_agg(medio || ' ' || plata_txt(monto), ' + ' order by monto desc), sum(monto) into v_antes, v_monto from ticket_pagos where ticket_id = t.id;
  v_monto := coalesce(v_monto, t.total + coalesce(t.propina, 0));
  delete from ticket_pagos where ticket_id = t.id;
  if v_monto > 0 then insert into ticket_pagos (ticket_id, medio, monto) values (t.id, p_medio, v_monto); end if;
  update tickets set medio = p_medio where id = t.id;
  perform anotar('Caja', 'evento', 'tickets', t.id::text, format('Cambió el medio de pago del ticket %s: %s → %s', t.id, coalesce(v_antes, t.medio), p_medio));
  return jsonb_build_object('id', t.id, 'antes', v_antes, 'medio', p_medio, 'monto', v_monto);
end $$;
revoke execute on function cambiar_medio_ticket(bigint, text) from public, anon;
grant execute on function cambiar_medio_ticket(bigint, text) to authenticated;

-- >>> 20261215000041_paquete_evento.sql
-- =====================================================================
-- Última Vuelta · Paquete del evento (presupuesto)
--   Al armar el evento se cargan sus artículos: productos de la carta, artículos del stock o cosas nuevas
--   (que quedan como artículo del stock). Cada uno con cuánto le salió al bar y cuánto se les cobra.
--   · Lo que se les cobra (el paquete) sale del saldo del evento, igual que lo que consumen las mesas.
--   · El costo, si se marca, se carga como gasto del evento (queda en Gastos → Por pagar para elegir con qué se pagó).
--   · Al cerrar el evento, el paquete descuenta su stock.
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor (una vez; se puede volver a pegar).
-- =====================================================================

create table if not exists evento_items (
  id          bigint generated always as identity primary key,
  evento_id   bigint not null references eventos(id) on delete cascade,
  producto_id bigint references productos(id) on delete set null,
  insumo_id   bigint references insumos(id) on delete set null,
  nombre      text not null check (length(trim(nombre)) between 1 and 80),
  unidad      text not null default 'u.',
  cantidad    numeric(12,3) not null check (cantidad > 0),
  costo_unit  numeric(14,2) not null default 0 check (costo_unit >= 0),
  precio_unit numeric(14,2) not null default 0 check (precio_unit >= 0),
  gasto_id    bigint references gastos(id) on delete set null,
  creado      timestamptz not null default now()
);
create index if not exists evento_items_evento_idx on evento_items (evento_id);
alter table evento_items enable row level security;
drop policy if exists evento_items_leer on evento_items;
create policy evento_items_leer on evento_items for select to authenticated using ((select es_salon()) or (select es_gestion()));
grant select on evento_items to authenticated;
alter table gastos add column if not exists evento_id bigint references eventos(id) on delete set null;

-- Lo que queda del saldo: depositado − lo cobrado de las mesas − el paquete
create or replace function evento_disponible(p_evento bigint) returns numeric
language sql stable security definer set search_path = public as $$
  select coalesce((select sum(total) from tickets where evento_id = p_evento and es_deposito), 0)
       - coalesce((select sum(evento_usado) from tickets where evento_id = p_evento and not es_deposito), 0)
       - coalesce((select sum(cantidad * precio_unit) from evento_items where evento_id = p_evento), 0)
$$;

-- Guardar el paquete entero (lo que viene reemplaza lo que había). Ítem:
--   {id?, producto_id? | insumo_id? | nuevo: {nombre, unidad} | concepto: true + nombre + unidad, cantidad, costo_unit, precio_unit, gasto: bool}
create or replace function guardar_paquete_evento(p_evento bigint, p_items jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare e eventos; x jsonb; v_id bigint; v_ins bigint; v_prod bigint; v_nombre text; v_unidad text; v_q numeric; v_c numeric; v_p numeric;
        v_gasto bigint; ant evento_items; v_vivos bigint[] := '{}';
begin
  perform exigir(es_gestion(), 'El paquete del evento lo arman los dueños o el encargado.');
  select * into e from eventos where id = p_evento for update;
  perform exigir(found, 'Ese evento ya no existe.');
  perform exigir(e.estado = 'abierto', 'El evento está cerrado.');
  perform exigir(jsonb_typeof(p_items) = 'array' and jsonb_array_length(p_items) <= 100, 'Revisá la lista.');
  for x in select * from jsonb_array_elements(p_items) loop
    v_q := round(coalesce(nullif(x->>'cantidad', '')::numeric, 0), 3);
    v_c := round(coalesce(nullif(x->>'costo_unit', '')::numeric, 0), 2);
    v_p := round(coalesce(nullif(x->>'precio_unit', '')::numeric, 0), 2);
    perform exigir(v_q > 0, 'Cada artículo necesita una cantidad.');
    perform exigir(v_c >= 0 and v_p >= 0, 'Los montos no pueden ser negativos.');
    v_prod := nullif(x->>'producto_id', '')::bigint; v_ins := nullif(x->>'insumo_id', '')::bigint;
    if v_prod is not null then
      select nombre, 'u.' into v_nombre, v_unidad from productos where id = v_prod;
      perform exigir(v_nombre is not null, 'Uno de los productos ya no existe.');
    elsif v_ins is not null then
      select nombre, unidad into v_nombre, v_unidad from insumos where id = v_ins;
      perform exigir(v_nombre is not null, 'Uno de los artículos ya no existe.');
    elsif coalesce((x->>'concepto')::boolean, false) then
      -- Concepto del presupuesto (ej.: "Recepción de bienvenida", "Plato principal"): solo en el evento, sin stock
      v_nombre := trim(coalesce(x->>'nombre', ''));
      v_unidad := coalesce(nullif(trim(coalesce(x->>'unidad', '')), ''), 'u.');
      perform exigir(length(v_nombre) between 2 and 80, 'Poné el nombre del concepto.');
    else
      -- Nuevo: queda como artículo del stock (o se usa el que ya existe con ese nombre)
      v_nombre := trim(coalesce(x->'nuevo'->>'nombre', x->>'nombre', ''));
      v_unidad := coalesce(nullif(trim(coalesce(x->'nuevo'->>'unidad', x->>'unidad', '')), ''), 'u.');
      perform exigir(length(v_nombre) between 2 and 80, 'Poné el nombre del artículo nuevo.');
      select id into v_ins from insumos where lower(nombre) = lower(v_nombre);
      if v_ins is null then
        insert into insumos (nombre, unidad, cantidad, minimo, costo) values (v_nombre, v_unidad, 0, 0, v_c) returning id into v_ins;
      end if;
    end if;
    -- El ítem (si venía con id, se actualiza)
    v_id := nullif(x->>'id', '')::bigint;
    select * into ant from evento_items where id = v_id and evento_id = e.id;
    if ant.id is null then
      insert into evento_items (evento_id, producto_id, insumo_id, nombre, unidad, cantidad, costo_unit, precio_unit)
      values (e.id, v_prod, v_ins, v_nombre, v_unidad, v_q, v_c, v_p) returning id into v_id;
    else
      update evento_items set producto_id = v_prod, insumo_id = v_ins, nombre = v_nombre, unidad = v_unidad, cantidad = v_q, costo_unit = v_c, precio_unit = v_p where id = v_id;
    end if;
    v_vivos := v_vivos || v_id;
    -- El gasto: se crea o se actualiza (por pagar); si se desmarca, se borra el que estaba pendiente
    select gasto_id into v_gasto from evento_items where id = v_id;
    if coalesce((x->>'gasto')::boolean, false) and round(v_q * v_c, 2) > 0 then
      if v_gasto is null or not exists (select 1 from gastos where id = v_gasto) then
        insert into gastos (fecha, concepto, categoria, monto, estado, vence, origen, usuario_id, evento_id, nota)
        values (hoy_local(), left(format('Evento %s: %s', e.nombre, v_nombre), 120), 'Eventos', round(v_q * v_c, 2), 'pendiente', hoy_local(), 'manual', auth.uid(), e.id,
                format('%s %s × %s', v_q, v_unidad, plata_txt(v_c)))
        returning id into v_gasto;
        update evento_items set gasto_id = v_gasto where id = v_id;
      else
        update gastos set monto = round(v_q * v_c, 2), concepto = left(format('Evento %s: %s', e.nombre, v_nombre), 120),
               nota = format('%s %s × %s', v_q, v_unidad, plata_txt(v_c)) where id = v_gasto and estado = 'pendiente';
      end if;
    elsif v_gasto is not null then
      delete from gastos where id = v_gasto and estado = 'pendiente';
      update evento_items set gasto_id = null where id = v_id;
    end if;
  end loop;
  -- Los que sacaron de la lista (y su gasto, si todavía estaba por pagar)
  delete from gastos where id in (select gasto_id from evento_items where evento_id = e.id and not (id = any (v_vivos))) and estado = 'pendiente';
  delete from evento_items where evento_id = e.id and not (id = any (v_vivos));
  perform anotar('Salón', 'evento', 'eventos', e.id::text, format('Armó el paquete del evento «%s»: %s', e.nombre,
    plata_txt(coalesce((select sum(cantidad * precio_unit) from evento_items where evento_id = e.id), 0))));
  return jsonb_build_object('precio', (select coalesce(sum(cantidad * precio_unit), 0) from evento_items where evento_id = e.id),
                            'costo', (select coalesce(sum(cantidad * costo_unit), 0) from evento_items where evento_id = e.id));
end $$;
revoke execute on function guardar_paquete_evento(bigint, jsonb) from public, anon;
grant execute on function guardar_paquete_evento(bigint, jsonb) to authenticated;

-- El estado de los eventos, con el paquete
create or replace function eventos_estado(p_todos boolean default false) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform exigir(es_salon() or es_gestion(), 'No tenés acceso a los eventos.');
  return coalesce((select jsonb_agg(x order by (x->>'estado') = 'cerrado', (x->>'creado') desc) from (
    select jsonb_build_object('id', e.id, 'nombre', e.nombre, 'organizador', e.organizador, 'telefono', e.telefono, 'nota', e.nota,
      'fecha', e.fecha, 'estado', e.estado, 'creado', e.creado, 'sobrante', e.sobrante,
      'depositado', dep.v, 'cobrado', usado.v, 'abierto', abierto.v, 'disponible', dep.v - usado.v - paq.precio,
      'saldo', dep.v - usado.v - abierto.v - paq.precio,
      'paquete', paq.precio, 'paquete_costo', paq.costo,
      'items', coalesce((select jsonb_agg(jsonb_build_object('id', it.id, 'producto_id', it.producto_id, 'insumo_id', it.insumo_id, 'nombre', it.nombre, 'unidad', it.unidad,
                 'cantidad', it.cantidad, 'costo_unit', it.costo_unit, 'precio_unit', it.precio_unit, 'gasto', it.gasto_id is not null, 'gasto_id', it.gasto_id) order by it.id)
               from evento_items it where it.evento_id = e.id), '[]'),
      'mesas', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'nombre', nombre_mesa(m), 'estado', m.estado) order by m.numero) from mesas m where m.evento_id = e.id), '[]'),
      'depositos', coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'total', t.total, 'medio', t.medio, 'hora', t.hora) order by t.hora) from tickets t where t.evento_id = e.id and t.es_deposito), '[]')) x
    from eventos e
    cross join lateral (select coalesce(sum(total), 0) v from tickets where evento_id = e.id and es_deposito) dep
    cross join lateral (select coalesce(sum(evento_usado), 0) v from tickets where evento_id = e.id and not es_deposito) usado
    cross join lateral (select coalesce(sum(cantidad * precio_unit), 0) precio, coalesce(sum(cantidad * costo_unit), 0) costo from evento_items where evento_id = e.id) paq
    cross join lateral (select coalesce(sum(i.cantidad * i.precio), 0) - coalesce((select sum(t.total) from tickets t join mesas m2 on m2.id = t.parcial_mesa where m2.evento_id = e.id and t.parcial_de is null), 0) v
                        from pedido_items i join pedidos p on p.id = i.pedido_id join mesas m on m.id = p.mesa_id
                        where m.evento_id = e.id and p.ticket_id is null and p.confirmado) abierto
    where p_todos or e.estado = 'abierto' or e.cerrado_en > now() - interval '30 days') z), '[]');
end $$;

-- Cerrar: además descuenta el stock del paquete y no deja cerrar si falta cobrar
create or replace function cerrar_evento(p_evento bigint) returns jsonb
language plpgsql security definer set search_path = public as $$
declare e eventos; v_sobra numeric; it record; r record; v_j date := jornada_caja();
begin
  perform exigir(es_salon() or es_gestion(), 'Tu usuario no puede cerrar eventos.');
  select * into e from eventos where id = p_evento for update;
  perform exigir(found, 'Ese evento ya no existe.');
  perform exigir(e.estado = 'abierto', 'El evento ya está cerrado.');
  perform exigir(not exists (select 1 from mesas m where m.evento_id = e.id and exists (select 1 from pedidos p where p.mesa_id = m.id and p.ticket_id is null and p.confirmado)),
                 'Todavía hay mesas del evento sin cobrar: cobralas primero.');
  perform exigir(evento_disponible(e.id) > -1, format('Falta cobrar %s del evento (el paquete pasa lo cargado): cargalo con «Cargar saldo» y después cerrá.', plata_txt(-evento_disponible(e.id))));
  v_sobra := greatest(0, evento_disponible(e.id));
  -- El paquete descuenta su stock: los productos por su receta (o su unidad), los artículos directo
  for it in select * from evento_items where evento_id = e.id loop
    if it.producto_id is not null then
      update productos set stock = greatest(0, stock - it.cantidad) where id = it.producto_id and controla_stock;
      if found then insert into movimientos_stock (producto_id, tipo, cantidad, jornada, usuario_id, nota) values (it.producto_id, 'venta', -it.cantidad, v_j, auth.uid(), left('Evento: ' || e.nombre, 120)); end if;
      for r in select ri.insumo_id, it.cantidad * crudo(ri.cantidad, ri.cocido, i.merma_pct, i.rinde_coccion) q, i.costo c
               from receta_items ri join insumos i on i.id = ri.insumo_id where ri.producto_id = it.producto_id loop
        insert into movimientos_stock (insumo_id, tipo, cantidad, costo_unit, jornada, usuario_id, nota) values (r.insumo_id, 'venta', -round(r.q, 3), r.c, v_j, auth.uid(), left('Evento: ' || e.nombre, 120));
        update insumos set cantidad = greatest(0, cantidad - round(r.q, 3)) where id = r.insumo_id;
      end loop;
    elsif it.insumo_id is not null then
      insert into movimientos_stock (insumo_id, tipo, cantidad, costo_unit, jornada, usuario_id, nota) values (it.insumo_id, 'venta', -it.cantidad, it.costo_unit, v_j, auth.uid(), left('Evento: ' || e.nombre, 120));
      update insumos set cantidad = greatest(0, cantidad - it.cantidad) where id = it.insumo_id;
    end if;
  end loop;
  update mesas set evento_id = null where evento_id = e.id;
  update eventos set estado = 'cerrado', cerrado_en = now(), sobrante = v_sobra where id = e.id;
  perform anotar('Salón', 'evento', 'eventos', e.id::text, format('Cerró el evento «%s»%s', e.nombre,
    case when v_sobra > 0 then format('; sobraron %s (quedan para el bar)', plata_txt(v_sobra)) else '' end));
  return jsonb_build_object('sobrante', v_sobra);
end $$;

-- >>> 20261215000042_eventos_presupuesto.sql
-- =====================================================================
-- Última Vuelta · Eventos a partir del presupuesto
--   El evento es el presupuesto: ficha (agasajado, fecha, salón, horario, invitados, celíacos, vegetarianos, show),
--   conceptos por persona (se multiplican por los invitados), fijos y a consumo (se cuenta lo que se consume de verdad),
--   el menú y las condiciones. Desde la app se imprime / guarda el presupuesto en PDF.
--   Etapas: Presupuesto → Señado (seña cobrada) → Pagado → Cerrado.
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor (una vez; se puede volver a pegar).
-- =====================================================================

alter table eventos add column if not exists invitados int check (invitados between 1 and 2000);
alter table eventos add column if not exists sector text check (length(sector) <= 60);
alter table eventos add column if not exists horario text check (length(horario) <= 60);
alter table eventos add column if not exists celiacos text check (length(celiacos) <= 60);
alter table eventos add column if not exists vegetarianos text check (length(vegetarianos) <= 60);
alter table eventos add column if not exists show text check (length(show) <= 120);
alter table eventos add column if not exists menu text check (length(menu) <= 6000);
alter table eventos add column if not exists condiciones text check (length(condiciones) <= 4000);
alter table eventos add column if not exists emision date;
alter table eventos add column if not exists sena_pct numeric(5,2) not null default 30 check (sena_pct between 0 and 100);
alter table evento_items add column if not exists tipo text not null default 'fijo' check (tipo in ('persona', 'fijo', 'consumo'));
alter table evento_items add column if not exists consumido numeric(12,3) check (consumido >= 0);   -- a consumo: lo que se consumió de verdad
alter table evento_items add column if not exists orden int not null default 0;

-- Las condiciones de siempre (se pueden cambiar en cada evento)
insert into parametros (clave, valor, descripcion) values ('eventos_condiciones',
'• Validez del presupuesto: 15 días corridos a partir de la fecha de emisión.
• Impuestos: los valores expresados no incluyen IVA.
• Reserva de fecha: se requiere una seña del 30% al momento de aprobar el presupuesto.
• Actualización: los valores pueden sufrir variaciones de acuerdo al índice de costos de insumos hasta la congelación del saldo.
• Cancelación total: el saldo restante del evento deberá estar abonado 72 hs hábiles antes de la realización del mismo.',
 'Condiciones que van al pie de los presupuestos de eventos') on conflict (clave) do nothing;

-- La ficha del evento (todo junto). Al cambiar los invitados, los conceptos "por persona" se recalculan.
create or replace function guardar_ficha_evento(p_evento bigint, p_datos jsonb) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_id bigint := p_evento; d jsonb := p_datos; v_inv int := nullif(d->>'invitados', '')::int;
begin
  perform exigir(es_salon() or es_gestion(), 'Tu usuario no puede armar eventos.');
  perform exigir(length(trim(coalesce(d->>'nombre', ''))) between 2 and 60, 'Poné el nombre del evento (el agasajado o la empresa).');
  if v_id is null then
    insert into eventos (nombre) values (trim(d->>'nombre')) returning id into v_id;
    perform anotar('Salón', 'evento', 'eventos', v_id::text, format('Armó el evento «%s»', trim(d->>'nombre')));
  end if;
  update eventos set nombre = trim(d->>'nombre'),
    organizador = nullif(trim(coalesce(d->>'organizador', '')), ''), telefono = nullif(trim(coalesce(d->>'telefono', '')), ''),
    nota = nullif(trim(coalesce(d->>'nota', '')), ''), fecha = coalesce(nullif(d->>'fecha', '')::date, fecha),
    invitados = v_inv, sector = nullif(trim(coalesce(d->>'sector', '')), ''), horario = nullif(trim(coalesce(d->>'horario', '')), ''),
    celiacos = nullif(trim(coalesce(d->>'celiacos', '')), ''), vegetarianos = nullif(trim(coalesce(d->>'vegetarianos', '')), ''),
    show = nullif(trim(coalesce(d->>'show', '')), ''), menu = nullif(trim(coalesce(d->>'menu', '')), ''),
    condiciones = case when d ? 'condiciones' then nullif(trim(coalesce(d->>'condiciones', '')), '') else condiciones end,
    emision = coalesce(nullif(d->>'emision', '')::date, emision, hoy_local()),
    sena_pct = coalesce(nullif(d->>'sena_pct', '')::numeric, sena_pct)
  where id = v_id and estado = 'abierto';
  perform exigir(found, 'Ese evento no existe o ya está cerrado.');
  if v_inv is not null then update evento_items set cantidad = v_inv where evento_id = v_id and tipo = 'persona'; end if;
  return v_id;
end $$;
revoke execute on function guardar_ficha_evento(bigint, jsonb) from public, anon;
grant execute on function guardar_ficha_evento(bigint, jsonb) to authenticated;

-- A consumo: sumar o restar lo que se va consumiendo (la barra o la moza, durante el evento)
create or replace function contar_consumo_evento(p_item bigint, p_delta numeric) returns numeric
language plpgsql security definer set search_path = public as $$
declare v numeric;
begin
  perform exigir(es_salon() or es_gestion(), 'Tu usuario no puede cargar consumos del evento.');
  update evento_items it set consumido = greatest(0, coalesce(consumido, 0) + p_delta)
   where it.id = p_item and it.tipo = 'consumo' and exists (select 1 from eventos e where e.id = it.evento_id and e.estado = 'abierto')
  returning consumido into v;
  perform exigir(v is not null, 'Ese concepto no es a consumo o el evento está cerrado.');
  return v;
end $$;
revoke execute on function contar_consumo_evento(bigint, numeric) from public, anon;
grant execute on function contar_consumo_evento(bigint, numeric) to authenticated;

create or replace function evento_disponible(p_evento bigint) returns numeric
language sql stable security definer set search_path = public as $$
  select coalesce((select sum(total) from tickets where evento_id = p_evento and es_deposito), 0)
       - coalesce((select sum(evento_usado) from tickets where evento_id = p_evento and not es_deposito), 0)
       - coalesce((select sum((case when tipo = 'consumo' then coalesce(consumido, cantidad) else cantidad end) * precio_unit) from evento_items where evento_id = p_evento), 0)
$$;


create or replace function guardar_paquete_evento(p_evento bigint, p_items jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare e eventos; x jsonb; v_tipo text; v_id bigint; v_ins bigint; v_prod bigint; v_nombre text; v_unidad text; v_q numeric; v_c numeric; v_p numeric;
        v_gasto bigint; ant evento_items; v_vivos bigint[] := '{}';
begin
  perform exigir(es_gestion(), 'El paquete del evento lo arman los dueños o el encargado.');
  select * into e from eventos where id = p_evento for update;
  perform exigir(found, 'Ese evento ya no existe.');
  perform exigir(e.estado = 'abierto', 'El evento está cerrado.');
  perform exigir(jsonb_typeof(p_items) = 'array' and jsonb_array_length(p_items) <= 100, 'Revisá la lista.');
  for x in select * from jsonb_array_elements(p_items) loop
    v_tipo := coalesce(nullif(x->>'tipo', ''), 'fijo');
    perform exigir(v_tipo in ('persona', 'fijo', 'consumo'), 'Tipo de concepto no válido.');
    -- Por persona: la cantidad son los invitados
    v_q := case when v_tipo = 'persona' and coalesce(e.invitados, 0) > 0 then e.invitados else round(coalesce(nullif(x->>'cantidad', '')::numeric, 0), 3) end;
    v_c := round(coalesce(nullif(x->>'costo_unit', '')::numeric, 0), 2);
    v_p := round(coalesce(nullif(x->>'precio_unit', '')::numeric, 0), 2);
    perform exigir(v_q > 0, 'Cada artículo necesita una cantidad.');
    perform exigir(v_c >= 0 and v_p >= 0, 'Los montos no pueden ser negativos.');
    v_prod := nullif(x->>'producto_id', '')::bigint; v_ins := nullif(x->>'insumo_id', '')::bigint;
    if v_prod is not null then
      select nombre, 'u.' into v_nombre, v_unidad from productos where id = v_prod;
      perform exigir(v_nombre is not null, 'Uno de los productos ya no existe.');
    elsif v_ins is not null then
      select nombre, unidad into v_nombre, v_unidad from insumos where id = v_ins;
      perform exigir(v_nombre is not null, 'Uno de los artículos ya no existe.');
    elsif coalesce((x->>'concepto')::boolean, false) then
      -- Concepto del presupuesto (ej.: "Recepción de bienvenida", "Plato principal"): solo en el evento, sin stock
      v_nombre := trim(coalesce(x->>'nombre', ''));
      v_unidad := coalesce(nullif(trim(coalesce(x->>'unidad', '')), ''), 'u.');
      perform exigir(length(v_nombre) between 2 and 80, 'Poné el nombre del concepto.');
    else
      -- Nuevo: queda como artículo del stock (o se usa el que ya existe con ese nombre)
      v_nombre := trim(coalesce(x->'nuevo'->>'nombre', x->>'nombre', ''));
      v_unidad := coalesce(nullif(trim(coalesce(x->'nuevo'->>'unidad', x->>'unidad', '')), ''), 'u.');
      perform exigir(length(v_nombre) between 2 and 80, 'Poné el nombre del artículo nuevo.');
      select id into v_ins from insumos where lower(nombre) = lower(v_nombre);
      if v_ins is null then
        insert into insumos (nombre, unidad, cantidad, minimo, costo) values (v_nombre, v_unidad, 0, 0, v_c) returning id into v_ins;
      end if;
    end if;
    -- El ítem (si venía con id, se actualiza)
    v_id := nullif(x->>'id', '')::bigint;
    select * into ant from evento_items where id = v_id and evento_id = e.id;
    if ant.id is null then
      insert into evento_items (evento_id, producto_id, insumo_id, nombre, unidad, cantidad, costo_unit, precio_unit, tipo, orden)
      values (e.id, v_prod, v_ins, v_nombre, v_unidad, v_q, v_c, v_p, v_tipo, coalesce(nullif(x->>'orden', '')::int, 0)) returning id into v_id;
    else
      update evento_items set producto_id = v_prod, insumo_id = v_ins, nombre = v_nombre, unidad = v_unidad, cantidad = v_q, costo_unit = v_c, precio_unit = v_p, tipo = v_tipo,
             orden = coalesce(nullif(x->>'orden', '')::int, orden), consumido = case when v_tipo = 'consumo' then consumido end where id = v_id;
    end if;
    v_vivos := v_vivos || v_id;
    -- El gasto: se crea o se actualiza (por pagar); si se desmarca, se borra el que estaba pendiente
    select gasto_id into v_gasto from evento_items where id = v_id;
    if coalesce((x->>'gasto')::boolean, false) and round(v_q * v_c, 2) > 0 then
      if v_gasto is null or not exists (select 1 from gastos where id = v_gasto) then
        insert into gastos (fecha, concepto, categoria, monto, estado, vence, origen, usuario_id, evento_id, nota)
        values (hoy_local(), left(format('Evento %s: %s', e.nombre, v_nombre), 120), 'Eventos', round(v_q * v_c, 2), 'pendiente', hoy_local(), 'manual', auth.uid(), e.id,
                format('%s %s × %s', v_q, v_unidad, plata_txt(v_c)))
        returning id into v_gasto;
        update evento_items set gasto_id = v_gasto where id = v_id;
      else
        update gastos set monto = round(v_q * v_c, 2), concepto = left(format('Evento %s: %s', e.nombre, v_nombre), 120),
               nota = format('%s %s × %s', v_q, v_unidad, plata_txt(v_c)) where id = v_gasto and estado = 'pendiente';
      end if;
    elsif v_gasto is not null then
      delete from gastos where id = v_gasto and estado = 'pendiente';
      update evento_items set gasto_id = null where id = v_id;
    end if;
  end loop;
  -- Los que sacaron de la lista (y su gasto, si todavía estaba por pagar)
  delete from gastos where id in (select gasto_id from evento_items where evento_id = e.id and not (id = any (v_vivos))) and estado = 'pendiente';
  delete from evento_items where evento_id = e.id and not (id = any (v_vivos));
  perform anotar('Salón', 'evento', 'eventos', e.id::text, format('Armó el paquete del evento «%s»: %s', e.nombre,
    plata_txt(coalesce((select sum((case when tipo = 'consumo' then coalesce(consumido, cantidad) else cantidad end) * precio_unit) from evento_items where evento_id = e.id), 0))));
  return jsonb_build_object('precio', (select coalesce(sum((case when tipo = 'consumo' then coalesce(consumido, cantidad) else cantidad end) * precio_unit), 0) from evento_items where evento_id = e.id),
                            'costo', (select coalesce(sum((case when tipo = 'consumo' then coalesce(consumido, cantidad) else cantidad end) * costo_unit), 0) from evento_items where evento_id = e.id));
end $$;

create or replace function eventos_estado(p_todos boolean default false) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform exigir(es_salon() or es_gestion(), 'No tenés acceso a los eventos.');
  return coalesce((select jsonb_agg(x order by (x->>'estado') = 'cerrado', (x->>'creado') desc) from (
    select jsonb_build_object('id', e.id, 'nombre', e.nombre, 'invitados', e.invitados, 'sector', e.sector, 'horario', e.horario,
      'celiacos', e.celiacos, 'vegetarianos', e.vegetarianos, 'show', e.show, 'menu', e.menu, 'condiciones', e.condiciones, 'emision', e.emision, 'sena_pct', e.sena_pct, 'organizador', e.organizador, 'telefono', e.telefono, 'nota', e.nota,
      'fecha', e.fecha, 'estado', e.estado, 'creado', e.creado, 'sobrante', e.sobrante,
      'depositado', dep.v, 'cobrado', usado.v, 'abierto', abierto.v, 'disponible', dep.v - usado.v - paq.precio,
      'saldo', dep.v - usado.v - abierto.v - paq.precio,
      'paquete', paq.precio, 'paquete_costo', paq.costo,
      'items', coalesce((select jsonb_agg(jsonb_build_object('id', it.id, 'producto_id', it.producto_id, 'insumo_id', it.insumo_id, 'nombre', it.nombre, 'unidad', it.unidad,
                 'cantidad', it.cantidad, 'tipo', it.tipo, 'consumido', it.consumido, 'costo_unit', it.costo_unit, 'precio_unit', it.precio_unit, 'gasto', it.gasto_id is not null, 'gasto_id', it.gasto_id) order by it.orden, it.id)
               from evento_items it where it.evento_id = e.id), '[]'),
      'mesas', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'nombre', nombre_mesa(m), 'estado', m.estado) order by m.numero) from mesas m where m.evento_id = e.id), '[]'),
      'depositos', coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'total', t.total, 'medio', t.medio, 'hora', t.hora) order by t.hora) from tickets t where t.evento_id = e.id and t.es_deposito), '[]')) x
    from eventos e
    cross join lateral (select coalesce(sum(total), 0) v from tickets where evento_id = e.id and es_deposito) dep
    cross join lateral (select coalesce(sum(evento_usado), 0) v from tickets where evento_id = e.id and not es_deposito) usado
    cross join lateral (select coalesce(sum((case when tipo = 'consumo' then coalesce(consumido, cantidad) else cantidad end) * precio_unit), 0) precio, coalesce(sum((case when tipo = 'consumo' then coalesce(consumido, cantidad) else cantidad end) * costo_unit), 0) costo from evento_items where evento_id = e.id) paq
    cross join lateral (select coalesce(sum(i.cantidad * i.precio), 0) - coalesce((select sum(t.total) from tickets t join mesas m2 on m2.id = t.parcial_mesa where m2.evento_id = e.id and t.parcial_de is null), 0) v
                        from pedido_items i join pedidos p on p.id = i.pedido_id join mesas m on m.id = p.mesa_id
                        where m.evento_id = e.id and p.ticket_id is null and p.confirmado) abierto
    where p_todos or e.estado = 'abierto' or e.cerrado_en > now() - interval '30 days') z), '[]');
end $$;

create or replace function cerrar_evento(p_evento bigint) returns jsonb
language plpgsql security definer set search_path = public as $$
declare e eventos; v_sobra numeric; it record; r record; v_j date := jornada_caja();
begin
  perform exigir(es_salon() or es_gestion(), 'Tu usuario no puede cerrar eventos.');
  select * into e from eventos where id = p_evento for update;
  perform exigir(found, 'Ese evento ya no existe.');
  perform exigir(e.estado = 'abierto', 'El evento ya está cerrado.');
  perform exigir(not exists (select 1 from mesas m where m.evento_id = e.id and exists (select 1 from pedidos p where p.mesa_id = m.id and p.ticket_id is null and p.confirmado)),
                 'Todavía hay mesas del evento sin cobrar: cobralas primero.');
  perform exigir(evento_disponible(e.id) > -1, format('Falta cobrar %s del evento (el paquete pasa lo cargado): cargalo con «Cargar saldo» y después cerrá.', plata_txt(-evento_disponible(e.id))));
  v_sobra := greatest(0, evento_disponible(e.id));
  -- El paquete descuenta su stock: los productos por su receta (o su unidad), los artículos directo
  for it in select id, producto_id, insumo_id, costo_unit, (case when tipo = 'consumo' then coalesce(consumido, cantidad) else cantidad end) cantidad from evento_items where evento_id = e.id loop
    if it.producto_id is not null then
      update productos set stock = greatest(0, stock - it.cantidad) where id = it.producto_id and controla_stock;
      if found then insert into movimientos_stock (producto_id, tipo, cantidad, jornada, usuario_id, nota) values (it.producto_id, 'venta', -it.cantidad, v_j, auth.uid(), left('Evento: ' || e.nombre, 120)); end if;
      for r in select ri.insumo_id, it.cantidad * crudo(ri.cantidad, ri.cocido, i.merma_pct, i.rinde_coccion) q, i.costo c
               from receta_items ri join insumos i on i.id = ri.insumo_id where ri.producto_id = it.producto_id loop
        insert into movimientos_stock (insumo_id, tipo, cantidad, costo_unit, jornada, usuario_id, nota) values (r.insumo_id, 'venta', -round(r.q, 3), r.c, v_j, auth.uid(), left('Evento: ' || e.nombre, 120));
        update insumos set cantidad = greatest(0, cantidad - round(r.q, 3)) where id = r.insumo_id;
      end loop;
    elsif it.insumo_id is not null then
      insert into movimientos_stock (insumo_id, tipo, cantidad, costo_unit, jornada, usuario_id, nota) values (it.insumo_id, 'venta', -it.cantidad, it.costo_unit, v_j, auth.uid(), left('Evento: ' || e.nombre, 120));
      update insumos set cantidad = greatest(0, cantidad - it.cantidad) where id = it.insumo_id;
    end if;
  end loop;
  update mesas set evento_id = null where evento_id = e.id;
  update eventos set estado = 'cerrado', cerrado_en = now(), sobrante = v_sobra where id = e.id;
  perform anotar('Salón', 'evento', 'eventos', e.id::text, format('Cerró el evento «%s»%s', e.nombre,
    case when v_sobra > 0 then format('; sobraron %s (quedan para el bar)', plata_txt(v_sobra)) else '' end));
  return jsonb_build_object('sobrante', v_sobra);
end $$;

-- >>> 20261216000043_clientes_prepago.sql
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

-- >>> 20261218000044_qr_gastado.sql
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

-- >>> 20261221000045_regalo_despues.sql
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

-- >>> 20261221000046_tablero_eventos.sql
-- =====================================================================
-- Última Vuelta · Tablero de Ventas: suma lo que entró por eventos
--   Las señas y saldos que dejan los organizadores de eventos ahora suman a Ventas (y a Medios de pago).
--   No cuentan como mesa cobrada ni para el ticket promedio. El tablero dice cuánto fue de eventos.
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor (una vez; se puede volver a pegar).
-- =====================================================================

CREATE OR REPLACE FUNCTION public.tablero_ventas(p_desde date, p_hasta date, p_f jsonb DEFAULT '{}'::jsonb, p_comparar boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare n int := p_hasta - p_desde + 1; pd date := p_desde - n; ph date := p_desde - 1; r jsonb;
begin
  perform exigir(es_gestion(), 'Los tableros son para dueños y encargados.');
  p_f := jsonb_strip_nulls(coalesce(p_f, '{}'));
  with t as (select * from tickets_filtrados(p_desde, p_hasta, p_f)),
       tp as (select * from tickets_filtrados(pd, ph, p_f) where p_comparar),
       it as (select ti.*, t.jornada, t.hora from ticket_items ti join t on t.id = ti.ticket_id
              where (p_f->>'categoria' is null or ti.categoria = p_f->>'categoria')
                and (p_f->>'producto' is null or ti.producto_id = (p_f->>'producto')::bigint)
                and (p_f->>'insumo' is null or exists (select 1 from receta_items x where x.producto_id = ti.producto_id and x.insumo_id = (p_f->>'insumo')::bigint))
                and (p_f->>'proveedor' is null or exists (select 1 from receta_items x join insumos i on i.id = x.insumo_id where x.producto_id = ti.producto_id and i.proveedor_id = (p_f->>'proveedor')::bigint))),
       itp as (select ti.nombre, sum(ti.cantidad) q from ticket_items ti join tp on tp.id = ti.ticket_id
              where (p_f->>'categoria' is null or ti.categoria = p_f->>'categoria')
                and (p_f->>'producto' is null or ti.producto_id = (p_f->>'producto')::bigint) group by 1),
       mc as (select unnest(min_cocina) x from t), mb as (select unnest(min_barra) x from t),
       -- Lo que entró por eventos (señas y saldos que dejan los organizadores): no tiene productos ni mesa,
       -- así que suma a Ventas pero no a mesas cobradas ni al ticket promedio. Con filtro por producto no va.
       dep as (select * from tickets d where d.es_deposito and d.jornada between p_desde and p_hasta
                 and not (p_f ?| array['categoria', 'producto', 'insumo', 'proveedor', 'mozo'])
                 and (p_f->>'medio' is null or exists (select 1 from pagos_ticket pt where pt.ticket_id = d.id and pt.medio = p_f->>'medio'))
                 and (p_f->>'dow' is null or extract(dow from d.jornada)::int = (p_f->>'dow')::int)
                 and (p_f->>'factura' is null or (p_f->>'factura' = 'con') = ticket_facturado(d.id))),
       depp as (select * from tickets d where p_comparar and d.es_deposito and d.jornada between pd and ph
                 and not (p_f ?| array['categoria', 'producto', 'insumo', 'proveedor', 'mozo'])
                 and (p_f->>'medio' is null or exists (select 1 from pagos_ticket pt where pt.ticket_id = d.id and pt.medio = p_f->>'medio'))
                 and (p_f->>'dow' is null or extract(dow from d.jornada)::int = (p_f->>'dow')::int)
                 and (p_f->>'factura' is null or (p_f->>'factura' = 'con') = ticket_facturado(d.id)))
  select jsonb_build_object(
    'kpi', (select jsonb_build_object(
        'ventas', coalesce(sum(total), 0) + (select coalesce(sum(total), 0) from dep),
        'eventos', (select coalesce(sum(total), 0) from dep), 'n_eventos', (select count(*) from dep), 'unidades', coalesce(sum(unidades), 0), 'mesas', count(*),
        'ticket_prom', case when count(*) > 0 then round(sum(total) / count(*)) end,
        'cubiertos', coalesce(sum(comensales), 0),
        'por_cubierto', case when sum(comensales) > 0 then round(sum(total) filter (where comensales > 0) / sum(comensales)) end,
        'permanencia', round(avg(extract(epoch from hora - mesa_abierta) / 60) filter (where mesa_abierta is not null and hora - mesa_abierta < interval '10 hours')),
        'cocina_prom', (select round(avg(x)) from mc), 'cocina_tarde', (select round(100.0 * count(*) filter (where x > minutos_alerta('alerta_cocina', 25)) / nullif(count(*), 0)) from mc),
        'barra_prom',  (select round(avg(x)) from mb), 'barra_tarde',  (select round(100.0 * count(*) filter (where x > minutos_alerta('alerta_barra', 10)) / nullif(count(*), 0)) from mb),
        'cocina_limite', minutos_alerta('alerta_cocina', 25), 'barra_limite', minutos_alerta('alerta_barra', 10))
      from t),
    'factura', (select jsonb_build_object(
        'con', coalesce(sum(t.total) filter (where ticket_facturado(t.id)), 0), 'n_con', count(*) filter (where ticket_facturado(t.id)),
        'sin', coalesce(sum(t.total) filter (where not ticket_facturado(t.id) and tk.sin_factura), 0), 'n_sin', count(*) filter (where not ticket_facturado(t.id) and tk.sin_factura),
        'pendiente', coalesce(sum(t.total) filter (where not ticket_facturado(t.id) and not tk.sin_factura and t.total > 0), 0),
        'n_pendiente', count(*) filter (where not ticket_facturado(t.id) and not tk.sin_factura and t.total > 0),
        'activa', coalesce((select activa from facturacion where id = 1), false),
        'ambiente', (select ambiente from facturacion where id = 1))
      from t join tickets tk on tk.id = t.id),
    'prev', case when p_comparar then (select jsonb_build_object(
        'ventas', coalesce(sum(total), 0) + (select coalesce(sum(total), 0) from depp), 'unidades', coalesce(sum(unidades), 0), 'mesas', count(*),
        'ticket_prom', case when count(*) > 0 then round(sum(total) / count(*)) end,
        'por_cubierto', case when sum(comensales) > 0 then round(sum(total) filter (where comensales > 0) / sum(comensales)) end) from tp) end,
    'serie', serie_ventas(p_desde, p_hasta, p_f),
    'calor', (select coalesce(jsonb_agg(jsonb_build_object('dow', d, 'h', h, 'v', v)), '[]') from
               (select extract(dow from jornada)::int d, hora_local(hora) h, sum(total) v from t group by 1, 2) z),
    'por_dia', (select coalesce(jsonb_agg(jsonb_build_object('dow', d, 'v', round(v / dias))), '[]') from
               (select extract(dow from jornada)::int d, sum(total) v, count(distinct jornada) dias from t group by 1) z),
    'mozos', (select coalesce(jsonb_agg(jsonb_build_object('id', mozo_id, 'nombre', coalesce(nombre, 'Sin mozo'), 'mesas', nm, 'vendido', v, 'cubiertos', c) order by v desc), '[]') from
               (select mozo_id, max(mozo_nombre) nombre, count(*) nm, sum(total) v, sum(comensales) c from t group by mozo_id) z),
    'productos', (select coalesce(jsonb_agg(jsonb_build_object('nombre', nombre, 'categoria', categoria, 'unidades', q, 'vendido', v,
                   'antes', (select q from itp where itp.nombre = z.nombre)) order by v desc), '[]') from
               (select nombre, max(categoria) categoria, sum(cantidad) q, sum(cantidad * precio) v from it group by nombre limit 60) z),
    'categorias', (select coalesce(jsonb_agg(jsonb_build_object('nombre', c, 'v', v) order by v desc), '[]') from
               (select coalesce(categoria, 'Otros') c, sum(cantidad * precio) v from it group by 1) z),
    'medios', (select coalesce(jsonb_agg(jsonb_build_object('nombre', medio, 'v', v) order by v desc), '[]') from
               (select pt.medio, round(sum(pt.venta * case when tt.total > 0 then t.total / tt.total else 1 end)) v
                from (select t.id, t.total from t union all select dep.id, dep.total from dep) t
                join tickets tt on tt.id = t.id join pagos_ticket pt on pt.ticket_id = t.id group by 1) z)
  ) into r;
  return r;
end $function$;

-- >>> 20261222000047_tablero_parciales.sql
-- =====================================================================
-- Última Vuelta · Tablero de Ventas: suma los pagos parciales
--   Las ventas de «Paga una parte» no tienen productos (los productos van en el cobro final de la mesa)
--   y el tablero las dejaba afuera. Ahora suman a Ventas, a los gráficos y a los mozos;
--   no cuentan como una mesa más.
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor (una vez; se puede volver a pegar).
-- =====================================================================

CREATE OR REPLACE FUNCTION public.tickets_filtrados(p_desde date, p_hasta date, p_f jsonb DEFAULT '{}'::jsonb)
 RETURNS TABLE(id bigint, jornada date, hora timestamp with time zone, total numeric, comensales integer, mozo_id uuid, mozo_nombre text, medio text, mesa_abierta timestamp with time zone, min_cocina integer[], min_barra integer[], unidades bigint, costo numeric)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  with t as (
    select * from tickets t
    where t.jornada between p_desde and p_hasta
      and (p_f->>'mozo' is null or coalesce(t.mozo_id::text, 'sin') = p_f->>'mozo')
      and (p_f->>'medio' is null or exists (select 1 from pagos_ticket pt where pt.ticket_id = t.id and pt.medio = p_f->>'medio'))
      and (p_f->>'dow' is null or extract(dow from t.jornada)::int = (p_f->>'dow')::int)
      and (p_f->>'factura' is null or (p_f->>'factura' = 'con') = ticket_facturado(t.id))
      and not t.es_deposito   -- lo de eventos se suma aparte en el tablero
  ), it as (
    select ti.* from ticket_items ti join t on t.id = ti.ticket_id
    where (p_f->>'categoria' is null or ti.categoria = p_f->>'categoria')
      and (p_f->>'producto' is null or ti.producto_id = (p_f->>'producto')::bigint)
      and (p_f->>'insumo' is null or exists (select 1 from receta_items r where r.producto_id = ti.producto_id and r.insumo_id = (p_f->>'insumo')::bigint))
      and (p_f->>'proveedor' is null or exists (select 1 from receta_items r join insumos i on i.id = r.insumo_id
                                                where r.producto_id = ti.producto_id and i.proveedor_id = (p_f->>'proveedor')::bigint))
  ), filtra_items as (
    select (p_f ?| array['categoria', 'producto', 'insumo', 'proveedor']) si
  )
  select t.id, t.jornada, t.hora,
         case when (select si from filtra_items) then round(sum(it.cantidad * it.precio) * (1 - t.descuento_pct / 100), 2) else t.total end,
         t.comensales, t.mozo_id, t.mozo_nombre, t.medio, t.mesa_abierta, t.min_cocina, t.min_barra,
         sum(it.cantidad), sum(it.cantidad * it.costo_unit)
  -- Sin filtro de productos entran también las ventas sin productos (pagos parciales: «paga una parte»)
  from t left join it on it.ticket_id = t.id
  where it.ticket_id is not null or not (select si from filtra_items)
  group by t.id, t.jornada, t.hora, t.total, t.descuento_pct, t.comensales, t.mozo_id, t.mozo_nombre, t.medio, t.mesa_abierta, t.min_cocina, t.min_barra
$function$;

CREATE OR REPLACE FUNCTION public.tablero_ventas(p_desde date, p_hasta date, p_f jsonb DEFAULT '{}'::jsonb, p_comparar boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare n int := p_hasta - p_desde + 1; pd date := p_desde - n; ph date := p_desde - 1; r jsonb;
begin
  perform exigir(es_gestion(), 'Los tableros son para dueños y encargados.');
  p_f := jsonb_strip_nulls(coalesce(p_f, '{}'));
  with t as (select * from tickets_filtrados(p_desde, p_hasta, p_f)),
       tp as (select * from tickets_filtrados(pd, ph, p_f) where p_comparar),
       it as (select ti.*, t.jornada, t.hora from ticket_items ti join t on t.id = ti.ticket_id
              where (p_f->>'categoria' is null or ti.categoria = p_f->>'categoria')
                and (p_f->>'producto' is null or ti.producto_id = (p_f->>'producto')::bigint)
                and (p_f->>'insumo' is null or exists (select 1 from receta_items x where x.producto_id = ti.producto_id and x.insumo_id = (p_f->>'insumo')::bigint))
                and (p_f->>'proveedor' is null or exists (select 1 from receta_items x join insumos i on i.id = x.insumo_id where x.producto_id = ti.producto_id and i.proveedor_id = (p_f->>'proveedor')::bigint))),
       itp as (select ti.nombre, sum(ti.cantidad) q from ticket_items ti join tp on tp.id = ti.ticket_id
              where (p_f->>'categoria' is null or ti.categoria = p_f->>'categoria')
                and (p_f->>'producto' is null or ti.producto_id = (p_f->>'producto')::bigint) group by 1),
       mc as (select unnest(min_cocina) x from t), mb as (select unnest(min_barra) x from t),
       -- Lo que entró por eventos (señas y saldos que dejan los organizadores): no tiene productos ni mesa,
       -- así que suma a Ventas pero no a mesas cobradas ni al ticket promedio. Con filtro por producto no va.
       dep as (select * from tickets d where d.es_deposito and d.jornada between p_desde and p_hasta
                 and not (p_f ?| array['categoria', 'producto', 'insumo', 'proveedor', 'mozo'])
                 and (p_f->>'medio' is null or exists (select 1 from pagos_ticket pt where pt.ticket_id = d.id and pt.medio = p_f->>'medio'))
                 and (p_f->>'dow' is null or extract(dow from d.jornada)::int = (p_f->>'dow')::int)
                 and (p_f->>'factura' is null or (p_f->>'factura' = 'con') = ticket_facturado(d.id))),
       depp as (select * from tickets d where p_comparar and d.es_deposito and d.jornada between pd and ph
                 and not (p_f ?| array['categoria', 'producto', 'insumo', 'proveedor', 'mozo'])
                 and (p_f->>'medio' is null or exists (select 1 from pagos_ticket pt where pt.ticket_id = d.id and pt.medio = p_f->>'medio'))
                 and (p_f->>'dow' is null or extract(dow from d.jornada)::int = (p_f->>'dow')::int)
                 and (p_f->>'factura' is null or (p_f->>'factura' = 'con') = ticket_facturado(d.id)))
  select jsonb_build_object(
    'kpi', (select jsonb_build_object(
        'ventas', coalesce(sum(total), 0) + (select coalesce(sum(total), 0) from dep),
        'eventos', (select coalesce(sum(total), 0) from dep), 'n_eventos', (select count(*) from dep), 'unidades', coalesce(sum(unidades), 0), 'mesas', count(*) filter (where unidades is not null),
        'parciales', coalesce(sum(total) filter (where unidades is null), 0),
        'ticket_prom', case when count(*) filter (where unidades is not null) > 0 then round(sum(total) / count(*) filter (where unidades is not null)) end,
        'cubiertos', coalesce(sum(comensales) filter (where unidades is not null), 0),
        'por_cubierto', case when sum(comensales) filter (where unidades is not null) > 0 then round(sum(total) / sum(comensales) filter (where unidades is not null)) end,
        'permanencia', round(avg(extract(epoch from hora - mesa_abierta) / 60) filter (where mesa_abierta is not null and hora - mesa_abierta < interval '10 hours')),
        'cocina_prom', (select round(avg(x)) from mc), 'cocina_tarde', (select round(100.0 * count(*) filter (where x > minutos_alerta('alerta_cocina', 25)) / nullif(count(*), 0)) from mc),
        'barra_prom',  (select round(avg(x)) from mb), 'barra_tarde',  (select round(100.0 * count(*) filter (where x > minutos_alerta('alerta_barra', 10)) / nullif(count(*), 0)) from mb),
        'cocina_limite', minutos_alerta('alerta_cocina', 25), 'barra_limite', minutos_alerta('alerta_barra', 10))
      from t),
    'factura', (select jsonb_build_object(
        'con', coalesce(sum(t.total) filter (where ticket_facturado(t.id)), 0), 'n_con', count(*) filter (where ticket_facturado(t.id)),
        'sin', coalesce(sum(t.total) filter (where not ticket_facturado(t.id) and tk.sin_factura), 0), 'n_sin', count(*) filter (where not ticket_facturado(t.id) and tk.sin_factura),
        'pendiente', coalesce(sum(t.total) filter (where not ticket_facturado(t.id) and not tk.sin_factura and t.total > 0), 0),
        'n_pendiente', count(*) filter (where not ticket_facturado(t.id) and not tk.sin_factura and t.total > 0),
        'activa', coalesce((select activa from facturacion where id = 1), false),
        'ambiente', (select ambiente from facturacion where id = 1))
      from t join tickets tk on tk.id = t.id),
    'prev', case when p_comparar then (select jsonb_build_object(
        'ventas', coalesce(sum(total), 0) + (select coalesce(sum(total), 0) from depp), 'unidades', coalesce(sum(unidades), 0), 'mesas', count(*) filter (where unidades is not null),
        'ticket_prom', case when count(*) filter (where unidades is not null) > 0 then round(sum(total) / count(*) filter (where unidades is not null)) end,
        'por_cubierto', case when sum(comensales) filter (where unidades is not null) > 0 then round(sum(total) / sum(comensales) filter (where unidades is not null)) end) from tp) end,
    'serie', serie_ventas(p_desde, p_hasta, p_f),
    'calor', (select coalesce(jsonb_agg(jsonb_build_object('dow', d, 'h', h, 'v', v)), '[]') from
               (select extract(dow from jornada)::int d, hora_local(hora) h, sum(total) v from t group by 1, 2) z),
    'por_dia', (select coalesce(jsonb_agg(jsonb_build_object('dow', d, 'v', round(v / dias))), '[]') from
               (select extract(dow from jornada)::int d, sum(total) v, count(distinct jornada) dias from t group by 1) z),
    'mozos', (select coalesce(jsonb_agg(jsonb_build_object('id', mozo_id, 'nombre', coalesce(nombre, 'Sin mozo'), 'mesas', nm, 'vendido', v, 'cubiertos', c) order by v desc), '[]') from
               (select mozo_id, max(mozo_nombre) nombre, count(*) filter (where unidades is not null) nm, sum(total) v, sum(comensales) filter (where unidades is not null) c from t group by mozo_id) z),
    'productos', (select coalesce(jsonb_agg(jsonb_build_object('nombre', nombre, 'categoria', categoria, 'unidades', q, 'vendido', v,
                   'antes', (select q from itp where itp.nombre = z.nombre)) order by v desc), '[]') from
               (select nombre, max(categoria) categoria, sum(cantidad) q, sum(cantidad * precio) v from it group by nombre limit 60) z),
    'categorias', (select coalesce(jsonb_agg(jsonb_build_object('nombre', c, 'v', v) order by v desc), '[]') from
               (select coalesce(categoria, 'Otros') c, sum(cantidad * precio) v from it group by 1) z),
    'medios', (select coalesce(jsonb_agg(jsonb_build_object('nombre', medio, 'v', v) order by v desc), '[]') from
               (select pt.medio, round(sum(pt.venta * case when tt.total > 0 then t.total / tt.total else 1 end)) v
                from (select t.id, t.total from t union all select dep.id, dep.total from dep) t
                join tickets tt on tt.id = t.id join pagos_ticket pt on pt.ticket_id = t.id group by 1) z)
  ) into r;
  return r;
end $function$;

-- >>> 20261222000048_tablero_factura_eventos.sql
-- =====================================================================
-- Última Vuelta · Tablero de Ventas: «Con factura» cuenta también lo de eventos
--   Las señas y saldos de eventos facturados ahora suman en la tarjeta «Con factura» (antes solo las mesas).
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor (una vez; se puede volver a pegar).
-- =====================================================================

CREATE OR REPLACE FUNCTION public.tablero_ventas(p_desde date, p_hasta date, p_f jsonb DEFAULT '{}'::jsonb, p_comparar boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare n int := p_hasta - p_desde + 1; pd date := p_desde - n; ph date := p_desde - 1; r jsonb;
begin
  perform exigir(es_gestion(), 'Los tableros son para dueños y encargados.');
  p_f := jsonb_strip_nulls(coalesce(p_f, '{}'));
  with t as (select * from tickets_filtrados(p_desde, p_hasta, p_f)),
       tp as (select * from tickets_filtrados(pd, ph, p_f) where p_comparar),
       it as (select ti.*, t.jornada, t.hora from ticket_items ti join t on t.id = ti.ticket_id
              where (p_f->>'categoria' is null or ti.categoria = p_f->>'categoria')
                and (p_f->>'producto' is null or ti.producto_id = (p_f->>'producto')::bigint)
                and (p_f->>'insumo' is null or exists (select 1 from receta_items x where x.producto_id = ti.producto_id and x.insumo_id = (p_f->>'insumo')::bigint))
                and (p_f->>'proveedor' is null or exists (select 1 from receta_items x join insumos i on i.id = x.insumo_id where x.producto_id = ti.producto_id and i.proveedor_id = (p_f->>'proveedor')::bigint))),
       itp as (select ti.nombre, sum(ti.cantidad) q from ticket_items ti join tp on tp.id = ti.ticket_id
              where (p_f->>'categoria' is null or ti.categoria = p_f->>'categoria')
                and (p_f->>'producto' is null or ti.producto_id = (p_f->>'producto')::bigint) group by 1),
       mc as (select unnest(min_cocina) x from t), mb as (select unnest(min_barra) x from t),
       -- Lo que entró por eventos (señas y saldos que dejan los organizadores): no tiene productos ni mesa,
       -- así que suma a Ventas pero no a mesas cobradas ni al ticket promedio. Con filtro por producto no va.
       dep as (select * from tickets d where d.es_deposito and d.jornada between p_desde and p_hasta
                 and not (p_f ?| array['categoria', 'producto', 'insumo', 'proveedor', 'mozo'])
                 and (p_f->>'medio' is null or exists (select 1 from pagos_ticket pt where pt.ticket_id = d.id and pt.medio = p_f->>'medio'))
                 and (p_f->>'dow' is null or extract(dow from d.jornada)::int = (p_f->>'dow')::int)
                 and (p_f->>'factura' is null or (p_f->>'factura' = 'con') = ticket_facturado(d.id))),
       depp as (select * from tickets d where p_comparar and d.es_deposito and d.jornada between pd and ph
                 and not (p_f ?| array['categoria', 'producto', 'insumo', 'proveedor', 'mozo'])
                 and (p_f->>'medio' is null or exists (select 1 from pagos_ticket pt where pt.ticket_id = d.id and pt.medio = p_f->>'medio'))
                 and (p_f->>'dow' is null or extract(dow from d.jornada)::int = (p_f->>'dow')::int)
                 and (p_f->>'factura' is null or (p_f->>'factura' = 'con') = ticket_facturado(d.id)))
  select jsonb_build_object(
    'kpi', (select jsonb_build_object(
        'ventas', coalesce(sum(total), 0) + (select coalesce(sum(total), 0) from dep),
        'eventos', (select coalesce(sum(total), 0) from dep), 'n_eventos', (select count(*) from dep), 'unidades', coalesce(sum(unidades), 0), 'mesas', count(*) filter (where unidades is not null),
        'parciales', coalesce(sum(total) filter (where unidades is null), 0),
        'ticket_prom', case when count(*) filter (where unidades is not null) > 0 then round(sum(total) / count(*) filter (where unidades is not null)) end,
        'cubiertos', coalesce(sum(comensales) filter (where unidades is not null), 0),
        'por_cubierto', case when sum(comensales) filter (where unidades is not null) > 0 then round(sum(total) / sum(comensales) filter (where unidades is not null)) end,
        'permanencia', round(avg(extract(epoch from hora - mesa_abierta) / 60) filter (where mesa_abierta is not null and hora - mesa_abierta < interval '10 hours')),
        'cocina_prom', (select round(avg(x)) from mc), 'cocina_tarde', (select round(100.0 * count(*) filter (where x > minutos_alerta('alerta_cocina', 25)) / nullif(count(*), 0)) from mc),
        'barra_prom',  (select round(avg(x)) from mb), 'barra_tarde',  (select round(100.0 * count(*) filter (where x > minutos_alerta('alerta_barra', 10)) / nullif(count(*), 0)) from mb),
        'cocina_limite', minutos_alerta('alerta_cocina', 25), 'barra_limite', minutos_alerta('alerta_barra', 10))
      from t),
    'factura', (select jsonb_build_object(
        'con', coalesce(sum(t.total) filter (where ticket_facturado(t.id)), 0), 'n_con', count(*) filter (where ticket_facturado(t.id)),
        'sin', coalesce(sum(t.total) filter (where not ticket_facturado(t.id) and tk.sin_factura), 0), 'n_sin', count(*) filter (where not ticket_facturado(t.id) and tk.sin_factura),
        'pendiente', coalesce(sum(t.total) filter (where not ticket_facturado(t.id) and not tk.sin_factura and t.total > 0), 0),
        'n_pendiente', count(*) filter (where not ticket_facturado(t.id) and not tk.sin_factura and t.total > 0),
        'activa', coalesce((select activa from facturacion where id = 1), false),
        'ambiente', (select ambiente from facturacion where id = 1))
      from (select t.id, t.total from t union all select dep.id, dep.total from dep) t join tickets tk on tk.id = t.id),
    'prev', case when p_comparar then (select jsonb_build_object(
        'ventas', coalesce(sum(total), 0) + (select coalesce(sum(total), 0) from depp), 'unidades', coalesce(sum(unidades), 0), 'mesas', count(*) filter (where unidades is not null),
        'ticket_prom', case when count(*) filter (where unidades is not null) > 0 then round(sum(total) / count(*) filter (where unidades is not null)) end,
        'por_cubierto', case when sum(comensales) filter (where unidades is not null) > 0 then round(sum(total) / sum(comensales) filter (where unidades is not null)) end) from tp) end,
    'serie', serie_ventas(p_desde, p_hasta, p_f),
    'calor', (select coalesce(jsonb_agg(jsonb_build_object('dow', d, 'h', h, 'v', v)), '[]') from
               (select extract(dow from jornada)::int d, hora_local(hora) h, sum(total) v from t group by 1, 2) z),
    'por_dia', (select coalesce(jsonb_agg(jsonb_build_object('dow', d, 'v', round(v / dias))), '[]') from
               (select extract(dow from jornada)::int d, sum(total) v, count(distinct jornada) dias from t group by 1) z),
    'mozos', (select coalesce(jsonb_agg(jsonb_build_object('id', mozo_id, 'nombre', coalesce(nombre, 'Sin mozo'), 'mesas', nm, 'vendido', v, 'cubiertos', c) order by v desc), '[]') from
               (select mozo_id, max(mozo_nombre) nombre, count(*) filter (where unidades is not null) nm, sum(total) v, sum(comensales) filter (where unidades is not null) c from t group by mozo_id) z),
    'productos', (select coalesce(jsonb_agg(jsonb_build_object('nombre', nombre, 'categoria', categoria, 'unidades', q, 'vendido', v,
                   'antes', (select q from itp where itp.nombre = z.nombre)) order by v desc), '[]') from
               (select nombre, max(categoria) categoria, sum(cantidad) q, sum(cantidad * precio) v from it group by nombre limit 60) z),
    'categorias', (select coalesce(jsonb_agg(jsonb_build_object('nombre', c, 'v', v) order by v desc), '[]') from
               (select coalesce(categoria, 'Otros') c, sum(cantidad * precio) v from it group by 1) z),
    'medios', (select coalesce(jsonb_agg(jsonb_build_object('nombre', medio, 'v', v) order by v desc), '[]') from
               (select pt.medio, round(sum(pt.venta * case when tt.total > 0 then t.total / tt.total else 1 end)) v
                from (select t.id, t.total from t union all select dep.id, dep.total from dep) t
                join tickets tt on tt.id = t.id join pagos_ticket pt on pt.ticket_id = t.id group by 1) z)
  ) into r;
  return r;
end $function$;

-- >>> 20261225000049_facturado_por_fuera.sql
-- =====================================================================
-- Última Vuelta · «Ya lo facturé por fuera»
--   Un cobro que se facturó directo en la página de ARCA (con otro punto de venta) se marca como facturado:
--   deja de figurar en «Facturas pendientes» y en los tableros cuenta como «con factura».
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor (una vez; se puede volver a pegar).
-- =====================================================================

alter table tickets add column if not exists factura_externa text;

create or replace function ticket_facturado(p_ticket bigint) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from tickets t where t.id = p_ticket and t.factura_externa is not null)
      or exists (select 1 from facturas f where f.ticket_id = p_ticket and f.tipo = 11 and f.estado = 'autorizada' and not f.anulada
                 and f.ambiente = coalesce((select ambiente from facturacion where id = 1), 'produccion'))
$$;

-- p_detalle: el comprobante que se hizo por fuera (ej.: «C 00001-00000012»); null lo desmarca
create or replace function facturado_por_fuera(p_ticket bigint, p_detalle text) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform exigir(es_gestion(), 'Solo dueños y encargados.');
  update tickets set factura_externa = case when p_detalle is null then null else coalesce(nullif(trim(p_detalle), ''), 'Facturado por fuera del sistema') end
  where id = p_ticket;
  if not found then raise exception 'No existe el ticket %', p_ticket; end if;
end $$;
revoke execute on function facturado_por_fuera(bigint, text) from public, anon;
grant execute on function facturado_por_fuera(bigint, text) to authenticated;

create or replace function facturas_pendientes() returns jsonb
language sql stable security definer set search_path = public as $$
  with e as (select activa, ambiente from facturacion where id = 1)
  select coalesce(jsonb_agg(x order by x->>'creado'), '[]') from (
    select jsonb_build_object('id', f.id, 'tipo', f.tipo, 'ticket_id', t.id, 'jornada', t.jornada, 'hora', t.hora, 'total', t.total,
             'mesa', coalesce(t.mesa_nombre, 'Mesa ' || t.mesa_numero), 'estado', f.estado, 'error', f.error, 'creado', f.creado) x
    from facturas f join tickets t on t.id = f.ticket_id
    where es_gestion() and f.tipo = 11 and f.ambiente = (select ambiente from e)
      and t.factura_externa is null
      and (f.estado = 'pendiente'
           or (f.estado = 'rechazada' and not t.sin_factura and f.creado > now() - interval '60 days'
               and not exists (select 1 from facturas g where g.ticket_id = t.id and g.tipo = 11 and g.ambiente = f.ambiente and g.estado <> 'rechazada' and not g.anulada)
               and f.id = (select max(h.id) from facturas h where h.ticket_id = t.id and h.tipo = 11 and h.ambiente = f.ambiente)))
    union all
    -- Notas de crédito que ARCA no contestó
    select jsonb_build_object('id', nc.id, 'tipo', 13, 'asociada_id', a.id, 'asociada_numero', a.numero, 'asociada_pv', a.punto_venta, 'ticket_id', a.ticket_id,
             'jornada', nc.fecha, 'hora', nc.creado, 'total', nc.total, 'mesa', null, 'estado', nc.estado, 'error', nc.error, 'creado', nc.creado, 'motivo', nc.motivo)
    from facturas nc join facturas a on a.id = nc.asociada_id
    where es_gestion() and nc.tipo = 13 and nc.estado = 'pendiente' and nc.ambiente = (select ambiente from e)
    union all
    -- Cobros con tarjeta, débito, QR o transferencia que quedaron sin factura (nunca se pidió)
    select jsonb_build_object('id', -t.id, 'tipo', 11, 'ticket_id', t.id, 'jornada', t.jornada, 'hora', t.hora, 'total', t.total,
             'mesa', coalesce(t.mesa_nombre, 'Mesa ' || t.mesa_numero), 'estado', 'falta', 'error', null, 'creado', t.hora,
             'medios', (select string_agg(distinct pt.medio, ', ') from pagos_ticket pt join medios_pago mp on mp.nombre = pt.medio where pt.ticket_id = t.id and mp.exige_factura))
    from tickets t
    where es_gestion() and (select activa from e) and t.total > 0 and t.jornada >= jornada_actual() - 60
      and ticket_exige_factura(t.id) and t.factura_externa is null
      and not exists (select 1 from facturas f where f.ticket_id = t.id and f.tipo = 11 and f.ambiente = (select ambiente from e)
                      and (f.estado in ('pendiente', 'rechazada') or (f.estado = 'autorizada' and not f.anulada)))
    union all
    -- Consumos a cuenta corriente sin factura de clientes que pagaron su cuenta con esos medios
    select jsonb_build_object('id', -t.id, 'tipo', 11, 'ticket_id', t.id, 'jornada', t.jornada, 'hora', t.hora, 'total', t.total,
             'mesa', coalesce(t.mesa_nombre, 'Mesa ' || t.mesa_numero), 'estado', 'cuenta', 'error', null, 'creado', t.hora,
             'cliente', c.nombre, 'cliente_doc', c.documento,
             'medios', (select string_agg(distinct m.medio, ', ') from cc_movimientos m join medios_pago mp on mp.nombre = m.medio
                        where m.cliente_id = c.id and m.tipo = 'pago' and mp.exige_factura))
    from tickets t join clientes c on c.id = t.cliente_id
    where es_gestion() and (select activa from e) and t.total > 0 and t.jornada >= jornada_actual() - 90
      and not ticket_exige_factura(t.id) and t.factura_externa is null
      and exists (select 1 from cc_movimientos m join medios_pago mp on mp.nombre = m.medio
                  where m.cliente_id = c.id and m.tipo = 'pago' and mp.exige_factura and m.jornada >= t.jornada)
      and not exists (select 1 from facturas f where f.ticket_id = t.id and f.tipo = 11 and f.ambiente = (select ambiente from e)
                      and (f.estado in ('pendiente', 'rechazada') or (f.estado = 'autorizada' and not f.anulada)))
  ) s
$$;
grant execute on function facturas_pendientes() to authenticated;


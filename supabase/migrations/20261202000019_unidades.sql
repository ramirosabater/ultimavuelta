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

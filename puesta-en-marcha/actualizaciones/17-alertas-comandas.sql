-- =====================================================================
-- Última Vuelta · Alertas de comandas a prueba de errores
--   · El tablero de Ventas se caía ("invalid input syntax for type integer") si en
--     Configuración → Alertas de comandas quedaba un solo número o el campo vacío.
--     Ahora toma el número que haya (con dos, el segundo es el rojo).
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
        'barra_prom',  (select round(avg(x)) from mb), 'barra_tarde',  (select round(100.0 * count(*) filter (where x > minutos_alerta('alerta_barra', 10)) / nullif(count(*), 0)) from mb))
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

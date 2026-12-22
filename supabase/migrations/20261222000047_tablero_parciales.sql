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

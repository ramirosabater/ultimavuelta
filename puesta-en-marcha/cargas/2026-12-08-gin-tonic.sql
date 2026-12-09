-- =====================================================================
-- Última Vuelta · Un solo Gin tonic (08/12/2026)
--   Los gin tonic por sabor (pepino, naranja, lima, frutos rojos, pomelo…) pasan a ser uno solo: "Gin tonic",
--   y el cliente elige con qué lo quiere (frutos rojos, pomelo, limón, pepino, naranja o lima).
--   Se queda el de pepino (renombrado, conserva sus ventas); los otros quedan pausados (no se borran: tienen historia).
--   Receta: 60 ml de gin + 200 ml de tónica + hielo (la fruta va según lo que elijan).
--   Se pega en Supabase → SQL Editor → Run. Se puede pegar más de una vez.
-- =====================================================================

do $$
declare v_id bigint; v_precio numeric;
begin
  select id into v_id from productos where nombre = 'Gin tonic' limit 1;
  if v_id is null then
    select id into v_id from productos where nombre in ('Gin tonic pepino', 'Gin tonic naranja', 'Gin tonic lima', 'Gin tonic frutos rojos')
     order by (nombre = 'Gin tonic pepino') desc, id limit 1;
  end if;
  if v_id is null then raise exception 'No encontré ningún Gin tonic en la carta.'; end if;
  -- el precio: el que tenía (si alguno era distinto, se queda con el más alto)
  select max(precio) into v_precio from productos where nombre in ('Gin tonic', 'Gin tonic pepino', 'Gin tonic naranja', 'Gin tonic lima', 'Gin tonic frutos rojos') and activo;

  update productos set nombre = 'Gin tonic', activo = true, precio = coalesce(v_precio, precio),
         descripcion = 'Gin con tónica, bien frío. Elegilo con frutos rojos, pomelo, limón, pepino, naranja o lima.'
   where id = v_id;
  -- Todos los otros gin tonic (pepino, naranja, lima, frutos rojos, pomelo… los que haya) quedan pausados
  update productos set activo = false
   where id <> v_id and nombre ilike 'gin tonic %';

  -- Receta base (la fruta cambia según lo que elijan)
  delete from receta_items where producto_id = v_id;
  insert into receta_items (producto_id, insumo_id, cantidad)
  select v_id, i.id, x.c from (values ('Gin', 60), ('Tónica', 200), ('Hielo', 0.2)) x(n, c) join insumos i on i.nombre = x.n;

  raise notice 'Listo: queda un solo "Gin tonic" (id %).', v_id;
end $$;

select nombre, precio, activo, descripcion from productos where nombre ilike 'gin tonic%' order by activo desc, nombre;

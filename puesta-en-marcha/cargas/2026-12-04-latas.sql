-- =====================================================================
-- Última Vuelta · Carga de latas (04/12/2026)
--   Crea en la carta (Sin alcohol) las latas, a $ 5.200 cada una, contadas por unidad, y les suma lo que entró:
--     Coca-Cola 54 · Sprite 54 · Coca-Cola Zero 42 · Fanta 18 · Schweppes Tónica 18 · Schweppes Pomelo 18
--   Si alguna ya existe con ese nombre: le pone el precio y, si ya tiene stock, NO le suma nada (solo se carga a las que están en 0).
--   "Gaseosa (línea Coca)" queda pausada (ahora se elige cada sabor), salvo que tenga stock: ahí queda como está.
--   Se pega una vez en Supabase → SQL Editor → Run. Si se pega dos veces, no vuelve a sumar.
-- =====================================================================

do $$
declare
  cat bigint; est estacion; x record; pid bigint;
begin
  if exists (select 1 from parametros where clave = 'carga_latas_20261204') then
    raise notice 'Esta carga ya se hizo: no se suma de nuevo.'; return;
  end if;
  select id, estacion into cat, est from categorias where nombre = 'Sin alcohol';
  if cat is null then raise exception 'No encontré la categoría "Sin alcohol" en la carta.'; end if;

  for x in select * from (values
      ('Coca-Cola', 54, 3, 12), ('Coca-Cola Zero', 42, 4, 12), ('Sprite', 54, 5, 12),
      ('Fanta', 18, 6, 6), ('Schweppes Tónica', 18, 7, 6), ('Schweppes Pomelo', 18, 8, 6)
    ) v(nombre, cant, orden, minimo) loop
    select id into pid from productos where lower(nombre) = lower(x.nombre) limit 1;
    if pid is null then
      insert into productos (nombre, descripcion, categoria_id, precio, estacion, activo, controla_stock, stock, stock_min, orden)
      values (x.nombre, 'Lata', cat, 5200, est, true, true, x.cant, x.minimo, x.orden) returning id into pid;
    else
      if exists (select 1 from productos where id = pid and controla_stock and stock > 0) then
        -- Ya tiene stock: solo el precio
        update productos set precio = 5200, activo = true where id = pid;
        raise notice '% ya tenía stock: solo se actualizó el precio.', x.nombre;
        continue;
      end if;
      update productos set precio = 5200, activo = true, categoria_id = cat, estacion = est,
             stock = x.cant, controla_stock = true, stock_min = greatest(stock_min, x.minimo)
       where id = pid;
    end if;
    insert into movimientos_stock (producto_id, tipo, cantidad, jornada, nota)
    values (pid, 'ingreso', x.cant, jornada_actual(), 'Carga de latas 04/12');
  end loop;

  -- La gaseosa genérica se pausa (no se borra: queda su historia de ventas)
  update productos set activo = false where categoria_id = cat and nombre = 'Gaseosa' and not (controla_stock and stock > 0);
  -- Agua saborizada, después de las latas
  update productos set orden = 9 where categoria_id = cat and nombre = 'Agua saborizada';

  insert into parametros (clave, valor) values ('carga_latas_20261204', 'hecho') on conflict (clave) do nothing;
end $$;

select nombre, precio, stock as hay, activo from productos
 where categoria_id = (select id from categorias where nombre = 'Sin alcohol') order by orden, nombre;

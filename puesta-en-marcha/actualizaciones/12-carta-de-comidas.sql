-- =====================================================================
-- Última Vuelta · La carta de comidas final (los nombres de carrera)
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor.
--   Se puede pegar más de una vez. Va después de la 11.
-- =====================================================================

-- ---------------------------------------------------------------------
-- La carta de comidas del local (la final, 02/12): entradas, pizzas, sándwiches, ensaladas,
-- hamburguesas, papas, bebidas sin alcohol y postres, con los nombres de carrera.
--   Los platos que ya estaban pasan a llamarse como en la carta nueva (así no se pierden las ventas
--   ni el precio que hayan puesto). Los que no están en esta carta se borran; si ya tuvieron ventas
--   quedan pausados (no se ven en la carta ni en la toma de pedidos) para no perder la historia.
--   Los precios de los platos nuevos y las recetas son ESTIMADOS: se corrigen en Carta y QR → Carta y en Stock → Recetas.
--   No toca el plato del día, los tragos, las cervezas ni los vinos.
--   Se puede correr más de una vez.
-- ---------------------------------------------------------------------

-- Lo que ya estaba pasa a llamarse como en la carta nueva
do $$
declare r record;
begin
  for r in select * from (values
    ('Empanada de carne', 'El Calentamiento'), ('Tiras de pollo crocantes', 'Los Turbo'), ('Aros de cebolla', 'Porción de Cubiertas'),
    ('Pizza rúcula y crudo', 'El Podio'), ('Napolitana', 'Ferrari'), ('Pizza especial', 'La Campeona del 88'),
    ('Pizza muzzarella', 'La Primera Vuelta'), ('Fugazzeta', 'Humo Blanco'),
    ('Sándwich de milanesa de carne', 'La Chevy de carne'), ('Sándwich de milanesa de pollo', 'La Chevy de pollo'),
    ('Sándwich vegetariano', 'Sin Motor'), ('Ensalada César', 'Vuelta Rápida'),
    ('Cheeseburger', 'La Fundida'), ('Hamburguesa cheddar y panceta', 'La Campeona'), ('Hamburguesa clásica', 'Primera Marcha'),
    ('Hamburguesa azul', 'Colapinto'),
    ('Papas cheddar, panceta y verdeo', 'Tanque Lleno'), ('Papas 4 quesos', '4x4'), ('Papas bravas', 'Bandera Roja'),
    ('Agua mineral', 'Agua sin gas'),
    ('Flan', 'La Meta'), ('Helado', 'La Vuelta de Enfriamiento'), ('Especial de la casa', 'La Última Vuelta')
  ) x(viejo, nuevo) loop
    update productos set nombre = r.nuevo where nombre = r.viejo and not exists (select 1 from productos where nombre = r.nuevo);
  end loop;
end $$;

insert into proveedores (nombre, rubro, plazo_dias) values
  ('Carnicería', 'Carnes y pollo', 7), ('Fiambrería', 'Quesos y fiambres', 0), ('Panadería', 'Panificados', 0),
  ('Verdulería', 'Frutas y verduras', 0), ('Mayorista', 'Almacén', 15), ('Heladería', 'Helado', 0), ('Distribuidora', 'Bebidas', 30)
on conflict (nombre) do nothing;
insert into categorias (nombre, estacion, orden) values
  ('Entradas', 'cocina', 1), ('Pizzas', 'cocina', 2), ('Hamburguesas', 'cocina', 3), ('Sándwiches', 'cocina', 4),
  ('Papas', 'cocina', 5), ('Ensaladas', 'cocina', 6), ('Postres', 'cocina', 7), ('Sin alcohol', 'barra', 11)
on conflict (nombre) do nothing;
update categorias set activa = true
where nombre in ('Entradas', 'Pizzas', 'Hamburguesas', 'Sándwiches', 'Papas', 'Ensaladas', 'Postres', 'Sin alcohol');

-- Artículos (unidad · mínimo para la lista de compras · costo estimado · % de merma al limpiar · pack de compra · proveedor)
insert into insumos (nombre, unidad, cantidad, minimo, costo, merma_pct, pack, pack_nombre, proveedor_id)
select x.nombre, x.unidad, 0, x.minimo, x.costo, x.merma, x.pack, x.pack_nombre, (select id from proveedores where nombre = x.prov)
from (values
  -- Quesos y fiambres
  ('Muzzarella', 'kg', 6, 9500, 0, null, null, 'Fiambrería'),
  ('Queso roquefort', 'kg', 1, 18000, 0, null, null, 'Fiambrería'),
  ('Queso azul', 'kg', 0.5, 20000, 0, null, null, 'Fiambrería'),
  ('Queso parmesano', 'kg', 0.5, 22000, 0, null, null, 'Fiambrería'),
  ('Queso cheddar en fetas', 'kg', 1, 15000, 0, null, null, 'Fiambrería'),
  ('Queso cheddar para salsa', 'kg', 1, 9000, 0, null, null, 'Fiambrería'),
  ('Jamón crudo', 'kg', 1, 30000, 0, null, null, 'Fiambrería'),
  ('Jamón cocido', 'kg', 1, 12000, 0, null, null, 'Fiambrería'),
  ('Panceta', 'kg', 1, 16000, 0, null, null, 'Fiambrería'),
  ('Salchichas', 'u.', 12, 450, 0, 6, 'paquete', 'Fiambrería'),
  -- Carnes
  ('Carne picada', 'kg', 4, 8500, 0, null, null, 'Carnicería'),
  ('Carne para milanesa', 'kg', 3, 11000, 8, null, null, 'Carnicería'),
  ('Pechuga de pollo', 'kg', 4, 6500, 10, null, null, 'Carnicería'),
  ('Carne cortada para empanadas', 'kg', 1, 9000, 0, null, null, 'Carnicería'),
  -- Panificados
  ('Pan de hamburguesa', 'u.', 24, 450, 0, 12, 'docena', 'Panadería'),
  ('Pan de sándwich', 'u.', 12, 600, 0, 12, 'docena', 'Panadería'),
  ('Tapas de empanada', 'u.', 24, 120, 0, 12, 'docena', 'Panadería'),
  -- Verdulería
  ('Papas', 'kg', 15, 900, 20, 10, 'bolsa', 'Verdulería'),
  ('Cebolla', 'kg', 4, 1200, 10, null, null, 'Verdulería'),
  ('Tomate', 'kg', 3, 2200, 10, null, null, 'Verdulería'),
  ('Lechuga', 'kg', 1, 2800, 25, null, null, 'Verdulería'),
  ('Rúcula', 'kg', 0.5, 6000, 20, null, null, 'Verdulería'),
  ('Acelga', 'kg', 1, 2500, 30, null, null, 'Verdulería'),
  ('Morrón', 'kg', 1, 4000, 15, null, null, 'Verdulería'),
  ('Ajo', 'kg', 0.2, 6000, 10, null, null, 'Verdulería'),
  ('Cebolla de verdeo', 'kg', 0.3, 5000, 20, null, null, 'Verdulería'),
  ('Berenjena', 'kg', 1, 3500, 10, null, null, 'Verdulería'),
  ('Limones', 'u.', 15, 150, 0, null, null, 'Verdulería'),
  -- Almacén
  ('Harina', 'kg', 10, 900, 0, 1, 'paquete', 'Mayorista'),
  ('Levadura', 'kg', 0.2, 8000, 0, 0.5, 'paquete', 'Mayorista'),
  ('Tomate triturado', 'kg', 4, 2500, 0, 1, 'caja', 'Mayorista'),
  ('Aceite', 'L', 5, 3200, 0, 5, 'bidón', 'Mayorista'),
  ('Aceitunas', 'kg', 0.5, 9000, 0, 1, 'frasco', 'Mayorista'),
  ('Pepinillos', 'kg', 0.5, 7000, 0, 0.5, 'frasco', 'Mayorista'),
  ('Orégano', 'kg', 0.1, 15000, 0, null, null, 'Mayorista'),
  ('Pimentón', 'kg', 0.1, 14000, 0, null, null, 'Mayorista'),
  ('Pan rallado', 'kg', 2, 2500, 0, 1, 'paquete', 'Mayorista'),
  ('Mayonesa', 'kg', 2, 5000, 0, 3, 'balde', 'Mayorista'),
  ('Salsa barbacoa', 'kg', 1, 7000, 0, 1, 'frasco', 'Mayorista'),
  ('Azúcar', 'kg', 1, 1300, 0, 1, 'paquete', 'Mayorista'),
  ('Leche', 'L', 3, 1500, 0, 1, 'sachet', 'Mayorista'),
  ('Huevos', 'u.', 30, 260, 0, 30, 'maple', 'Mayorista'),
  ('Dulce de leche', 'kg', 1, 6500, 0, 1, 'pote', 'Mayorista'),
  ('Crema', 'L', 1, 5200, 0, 0.5, 'pote', 'Mayorista'),
  ('Manteca', 'kg', 0.5, 11000, 0, 0.2, 'pan', 'Mayorista'),
  ('Chocolate semiamargo', 'kg', 0.5, 14000, 0, 1, 'barra', 'Mayorista'),
  ('Helado', 'kg', 2, 8000, 0, null, null, 'Heladería')
) as x(nombre, unidad, minimo, costo, merma, pack, pack_nombre, prov)
on conflict (nombre) do nothing;

-- Los platos de la carta: nombre, lo que dice la carta, categoría, precio estimado, orden, si se cuenta por unidad (bebidas), mínimo
drop table if exists comidas_carta;
create temp table comidas_carta (nombre text, descr text, cat text, precio numeric, orden int, ctrl boolean, smin int);
insert into comidas_carta values
  ('El Calentamiento', 'Empanadas de carne fritas u horneadas', 'Entradas', 2800, 1, false, 0),
  ('Los Turbo', 'Tiras de pollo crocantes', 'Entradas', 10500, 2, false, 0),
  ('Porción de Cubiertas', 'Aros de cebolla', 'Entradas', 8500, 3, false, 0),
  ('El Trompo', 'Buñuelos de acelga', 'Entradas', 8500, 4, false, 0),
  ('El Derrape', 'Bastones de queso', 'Entradas', 9500, 5, false, 0),

  ('El Podio', 'Rúcula y crudo', 'Pizzas', 21000, 1, false, 0),
  ('Ferrari', 'Napolitana con o sin ajo', 'Pizzas', 17000, 2, false, 0),
  ('La Campeona del 88', 'Especial con morrón', 'Pizzas', 18500, 3, false, 0),
  ('La Primera Vuelta', 'Muzza', 'Pizzas', 15000, 4, false, 0),
  ('Humo Blanco', 'Fugazzeta', 'Pizzas', 16000, 5, false, 0),

  ('La Chevy de carne', 'Sándwich de milanesa de carne', 'Sándwiches', 16500, 1, false, 0),
  ('La Chevy de pollo', 'Sándwich de milanesa de pollo', 'Sándwiches', 15500, 2, false, 0),
  ('Sin Motor', 'Berenjena, rúcula y queso', 'Sándwiches', 14000, 3, false, 0),

  ('Vuelta Rápida', 'Ensalada Caesar', 'Ensaladas', 12000, 1, false, 0),

  ('La Fundida', 'Cheeseburger', 'Hamburguesas', 15000, 1, false, 0),
  ('La Campeona', 'Cheddar, panceta, cebolla caramelizada, BBQ y pepinillos', 'Hamburguesas', 17500, 2, false, 0),
  ('Primera Marcha', 'Hamburguesa clásica', 'Hamburguesas', 14500, 3, false, 0),
  ('Colapinto', 'Queso azul, rúcula, roquefort y cebolla caramelizada', 'Hamburguesas', 17500, 4, false, 0),

  ('Tanque Lleno', 'Cheddar, panceta y verdeo', 'Papas', 11000, 1, false, 0),
  ('4x4', 'Cuatro quesos', 'Papas', 11500, 2, false, 0),
  ('Bandera Roja', 'Papas bravas', 'Papas', 9500, 3, false, 0),
  ('Sin Frenos', 'Pichanga', 'Papas', 14000, 4, false, 0),

  ('Agua sin gas', null, 'Sin alcohol', 3000, 1, true, 12),
  ('Agua con gas', null, 'Sin alcohol', 3000, 2, true, 12),
  ('Gaseosa', 'Línea Coca', 'Sin alcohol', 3500, 3, true, 12),
  ('Agua saborizada', null, 'Sin alcohol', 3500, 4, true, 12),

  ('La Meta', 'Flan', 'Postres', 6000, 1, false, 0),
  ('La Vuelta de Enfriamiento', 'Helado', 'Postres', 5500, 2, false, 0),
  ('La Última Vuelta', 'Brownie', 'Postres', 7500, 3, false, 0);

insert into productos (nombre, descripcion, categoria_id, precio, estacion, activo, controla_stock, stock, stock_min, orden)
select x.nombre, x.descr, c.id, x.precio, c.estacion, true, x.ctrl, 0, x.smin, x.orden
from comidas_carta x join categorias c on c.nombre = x.cat
where not exists (select 1 from productos p where p.nombre = x.nombre);

-- A los que ya estaban les pone lo que dice la carta y el orden. El precio no se toca: si ya lo cambiaron, queda el de ustedes.
update productos p set descripcion = x.descr, orden = x.orden, activo = true, categoria_id = c.id, estacion = c.estacion
from comidas_carta x join categorias c on c.nombre = x.cat
where p.nombre = x.nombre;

-- Lo que no está en esta carta: se borra; si ya tuvo ventas, queda pausado (no se ve, pero la historia queda)
update productos p set activo = false
from categorias c
where c.id = p.categoria_id
  and c.nombre in ('Entradas', 'Pizzas', 'Hamburguesas', 'Sándwiches', 'Papas', 'Ensaladas', 'Postres', 'Sin alcohol', 'Parrilla', 'Guarniciones')
  and p.nombre not in (select nombre from comidas_carta);
delete from productos p
where not p.activo
  and p.categoria_id in (select id from categorias where nombre in ('Entradas', 'Pizzas', 'Hamburguesas', 'Sándwiches', 'Papas', 'Ensaladas', 'Postres', 'Sin alcohol', 'Parrilla', 'Guarniciones'))
  and p.nombre not in (select nombre from comidas_carta)
  and not exists (select 1 from pedido_items i where i.producto_id = p.id)
  and not exists (select 1 from ticket_items i where i.producto_id = p.id);
-- Parrilla y Guarniciones (de la carta de ejemplo) se borran si quedaron vacías; si no, se esconden
delete from categorias c where c.nombre in ('Parrilla', 'Guarniciones') and not exists (select 1 from productos p where p.categoria_id = c.id);
update categorias c set activa = false
where c.nombre in ('Parrilla', 'Guarniciones') and not exists (select 1 from productos p where p.categoria_id = c.id and p.activo);

-- El postre especial ahora es el brownie: si todavía tiene la receta vieja (con leche y dulce de leche), sale entera
delete from receta_items r using productos p
where p.id = r.producto_id and p.nombre = 'La Última Vuelta'
  and exists (select 1 from receta_items v join insumos i on i.id = v.insumo_id
              where v.producto_id = p.id and i.nombre in ('Leche', 'Dulce de leche', 'Crema'));

-- Recetas: cuánto lleva cada plato, en la unidad del artículo (kg, L, u.)
insert into receta_items (producto_id, insumo_id, cantidad)
select p.id, i.id, x.cant
from (values
  ('El Calentamiento', 'Tapas de empanada', 1), ('El Calentamiento', 'Carne cortada para empanadas', 0.06), ('El Calentamiento', 'Cebolla', 0.02),
  ('El Calentamiento', 'Aceite', 0.02),
  ('Los Turbo', 'Pechuga de pollo', 0.2), ('Los Turbo', 'Pan rallado', 0.05), ('Los Turbo', 'Harina', 0.02), ('Los Turbo', 'Huevos', 0.5), ('Los Turbo', 'Aceite', 0.06),
  ('Porción de Cubiertas', 'Cebolla', 0.25), ('Porción de Cubiertas', 'Harina', 0.06), ('Porción de Cubiertas', 'Leche', 0.05),
  ('Porción de Cubiertas', 'Pan rallado', 0.03), ('Porción de Cubiertas', 'Aceite', 0.08),
  ('El Trompo', 'Acelga', 0.2), ('El Trompo', 'Harina', 0.08), ('El Trompo', 'Huevos', 1), ('El Trompo', 'Leche', 0.03),
  ('El Trompo', 'Cebolla', 0.03), ('El Trompo', 'Ajo', 0.003), ('El Trompo', 'Aceite', 0.08),
  ('El Derrape', 'Muzzarella', 0.2), ('El Derrape', 'Pan rallado', 0.05), ('El Derrape', 'Harina', 0.02), ('El Derrape', 'Huevos', 0.5), ('El Derrape', 'Aceite', 0.06),

  -- Pizzas: la masa (harina, levadura, aceite) más lo de arriba
  ('El Podio', 'Harina', 0.3), ('El Podio', 'Levadura', 0.006), ('El Podio', 'Aceite', 0.02), ('El Podio', 'Tomate triturado', 0.15),
  ('El Podio', 'Muzzarella', 0.35), ('El Podio', 'Jamón crudo', 0.1), ('El Podio', 'Rúcula', 0.06), ('El Podio', 'Queso parmesano', 0.02),
  ('Ferrari', 'Harina', 0.3), ('Ferrari', 'Levadura', 0.006), ('Ferrari', 'Aceite', 0.02), ('Ferrari', 'Tomate triturado', 0.15),
  ('Ferrari', 'Muzzarella', 0.35), ('Ferrari', 'Tomate', 0.25), ('Ferrari', 'Ajo', 0.01), ('Ferrari', 'Orégano', 0.002),
  ('La Campeona del 88', 'Harina', 0.3), ('La Campeona del 88', 'Levadura', 0.006), ('La Campeona del 88', 'Aceite', 0.02),
  ('La Campeona del 88', 'Tomate triturado', 0.15), ('La Campeona del 88', 'Muzzarella', 0.35), ('La Campeona del 88', 'Jamón cocido', 0.12),
  ('La Campeona del 88', 'Morrón', 0.12), ('La Campeona del 88', 'Aceitunas', 0.03),
  ('La Primera Vuelta', 'Harina', 0.3), ('La Primera Vuelta', 'Levadura', 0.006), ('La Primera Vuelta', 'Aceite', 0.02),
  ('La Primera Vuelta', 'Tomate triturado', 0.15), ('La Primera Vuelta', 'Muzzarella', 0.4), ('La Primera Vuelta', 'Aceitunas', 0.03),
  ('La Primera Vuelta', 'Orégano', 0.002),
  ('Humo Blanco', 'Harina', 0.3), ('Humo Blanco', 'Levadura', 0.006), ('Humo Blanco', 'Aceite', 0.03), ('Humo Blanco', 'Muzzarella', 0.4),
  ('Humo Blanco', 'Cebolla', 0.3), ('Humo Blanco', 'Orégano', 0.002),

  -- Sándwiches, con papas fritas (el aceite incluye el de las papas)
  ('La Chevy de carne', 'Pan de sándwich', 1), ('La Chevy de carne', 'Papas', 0.25), ('La Chevy de carne', 'Carne para milanesa', 0.18),
  ('La Chevy de carne', 'Pan rallado', 0.04), ('La Chevy de carne', 'Huevos', 0.5), ('La Chevy de carne', 'Aceite', 0.09),
  ('La Chevy de carne', 'Lechuga', 0.03), ('La Chevy de carne', 'Tomate', 0.05), ('La Chevy de carne', 'Mayonesa', 0.02),
  ('La Chevy de pollo', 'Pan de sándwich', 1), ('La Chevy de pollo', 'Papas', 0.25), ('La Chevy de pollo', 'Pechuga de pollo', 0.18),
  ('La Chevy de pollo', 'Pan rallado', 0.04), ('La Chevy de pollo', 'Huevos', 0.5), ('La Chevy de pollo', 'Aceite', 0.09),
  ('La Chevy de pollo', 'Lechuga', 0.03), ('La Chevy de pollo', 'Tomate', 0.05), ('La Chevy de pollo', 'Mayonesa', 0.02),
  ('Sin Motor', 'Pan de sándwich', 1), ('Sin Motor', 'Papas', 0.25), ('Sin Motor', 'Berenjena', 0.15), ('Sin Motor', 'Rúcula', 0.03),
  ('Sin Motor', 'Muzzarella', 0.06), ('Sin Motor', 'Aceite', 0.06),

  ('Vuelta Rápida', 'Lechuga', 0.15), ('Vuelta Rápida', 'Pechuga de pollo', 0.12), ('Vuelta Rápida', 'Pan de sándwich', 0.5),
  ('Vuelta Rápida', 'Queso parmesano', 0.02), ('Vuelta Rápida', 'Mayonesa', 0.03), ('Vuelta Rápida', 'Limones', 0.25), ('Vuelta Rápida', 'Ajo', 0.003),

  -- Hamburguesas: medallón de 180 g, con papas fritas
  ('La Fundida', 'Pan de hamburguesa', 1), ('La Fundida', 'Carne picada', 0.18), ('La Fundida', 'Queso cheddar en fetas', 0.04),
  ('La Fundida', 'Papas', 0.25), ('La Fundida', 'Aceite', 0.04),
  ('La Campeona', 'Pan de hamburguesa', 1), ('La Campeona', 'Carne picada', 0.18), ('La Campeona', 'Queso cheddar en fetas', 0.04),
  ('La Campeona', 'Panceta', 0.04), ('La Campeona', 'Cebolla', 0.08), ('La Campeona', 'Azúcar', 0.01), ('La Campeona', 'Salsa barbacoa', 0.03),
  ('La Campeona', 'Pepinillos', 0.02), ('La Campeona', 'Papas', 0.25), ('La Campeona', 'Aceite', 0.04),
  ('Primera Marcha', 'Pan de hamburguesa', 1), ('Primera Marcha', 'Carne picada', 0.18), ('Primera Marcha', 'Queso cheddar en fetas', 0.02),
  ('Primera Marcha', 'Lechuga', 0.03), ('Primera Marcha', 'Tomate', 0.05), ('Primera Marcha', 'Mayonesa', 0.02),
  ('Primera Marcha', 'Papas', 0.25), ('Primera Marcha', 'Aceite', 0.04),
  ('Colapinto', 'Pan de hamburguesa', 1), ('Colapinto', 'Carne picada', 0.18), ('Colapinto', 'Queso azul', 0.03), ('Colapinto', 'Queso roquefort', 0.03),
  ('Colapinto', 'Rúcula', 0.03), ('Colapinto', 'Cebolla', 0.08), ('Colapinto', 'Azúcar', 0.01),
  ('Colapinto', 'Papas', 0.25), ('Colapinto', 'Aceite', 0.04),

  ('Tanque Lleno', 'Papas', 0.4), ('Tanque Lleno', 'Aceite', 0.06), ('Tanque Lleno', 'Queso cheddar para salsa', 0.08),
  ('Tanque Lleno', 'Panceta', 0.05), ('Tanque Lleno', 'Cebolla de verdeo', 0.02),
  ('4x4', 'Papas', 0.4), ('4x4', 'Aceite', 0.06), ('4x4', 'Muzzarella', 0.05), ('4x4', 'Queso roquefort', 0.03),
  ('4x4', 'Queso parmesano', 0.02), ('4x4', 'Queso cheddar para salsa', 0.05), ('4x4', 'Crema', 0.05),
  ('Bandera Roja', 'Papas', 0.4), ('Bandera Roja', 'Aceite', 0.06), ('Bandera Roja', 'Tomate triturado', 0.06), ('Bandera Roja', 'Pimentón', 0.003),
  ('Bandera Roja', 'Ajo', 0.005), ('Bandera Roja', 'Mayonesa', 0.03),
  -- Pichanga: para compartir, papas con salchicha, jamón, queso, huevo y aceitunas
  ('Sin Frenos', 'Papas', 0.5), ('Sin Frenos', 'Aceite', 0.08), ('Sin Frenos', 'Salchichas', 2), ('Sin Frenos', 'Jamón cocido', 0.06),
  ('Sin Frenos', 'Muzzarella', 0.08), ('Sin Frenos', 'Huevos', 1), ('Sin Frenos', 'Aceitunas', 0.02), ('Sin Frenos', 'Cebolla', 0.05),

  ('La Meta', 'Leche', 0.1), ('La Meta', 'Huevos', 1), ('La Meta', 'Azúcar', 0.03), ('La Meta', 'Dulce de leche', 0.04), ('La Meta', 'Crema', 0.03),
  ('La Vuelta de Enfriamiento', 'Helado', 0.2),
  ('La Última Vuelta', 'Chocolate semiamargo', 0.04), ('La Última Vuelta', 'Manteca', 0.03), ('La Última Vuelta', 'Azúcar', 0.03),
  ('La Última Vuelta', 'Huevos', 0.5), ('La Última Vuelta', 'Harina', 0.015)
) as x(prod, ins, cant)
join productos p on p.nombre = x.prod join insumos i on i.nombre = x.ins
on conflict do nothing;

-- Colapinto: ahora lleva queso azul y más cebolla (caramelizada), si su receta no la cambiaron
update receta_items set cantidad = 0.08
where producto_id = (select id from productos where nombre = 'Colapinto') and cantidad = 0.05
  and insumo_id = (select id from insumos where nombre = 'Cebolla');
update receta_items set cantidad = 0.03
where producto_id = (select id from productos where nombre = 'Colapinto') and cantidad = 0.04
  and insumo_id = (select id from insumos where nombre = 'Queso roquefort');

-- Los artículos que ya no usa ningún plato salen de la lista de compras (quedan pausados en Stock → Artículos)
update insumos i set activo = false
where i.activo and i.nombre in ('Peras', 'Manzana verde', 'Apio', 'Nueces', 'Vacío', 'Entraña', 'Bife de chorizo', 'Asado de tira', 'Chorizo', 'Morcilla', 'Mollejas', 'Provoleta')
  and not exists (select 1 from receta_items r join productos p on p.id = r.producto_id where r.insumo_id = i.id and p.activo);

-- Los artículos toman el rinde de cocción de la tabla de referencia (cuando el nombre coincide)
update insumos i set referencia_id = r.id, rinde_coccion = r.rinde_coccion
from referencias r where lower(r.nombre) = lower(i.nombre) and i.referencia_id is null;

drop table comidas_carta;

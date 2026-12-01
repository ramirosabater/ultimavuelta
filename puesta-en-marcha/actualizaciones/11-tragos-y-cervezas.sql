-- =====================================================================
-- Última Vuelta · Tragos y cervezas artesanales, con fotos, graduación e IBU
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

-- ---------------------------------------------------------------------
-- Tragos y cervezas artesanales (la carta de bebidas del local, 01/12)
--   Los precios son ESTIMADOS hasta que pasen los reales (Carta y QR → Carta).
--   Las recetas son estimadas. Cervezas: pinta de 0,5 L; el barril de cada una se ajusta en Stock → Artículos ("Se compra de a").
--   Se puede correr más de una vez: lo que ya está lo respeta.
-- ---------------------------------------------------------------------

-- Lo que ya estaba pasa a llamarse como en la carta nueva (así no se pierden las ventas)
update productos set nombre = 'Fernet' where nombre = 'Fernet con cola' and not exists (select 1 from productos where nombre = 'Fernet');
update productos set nombre = 'Gin tonic pepino' where nombre = 'Gin tonic' and not exists (select 1 from productos where nombre = 'Gin tonic pepino');
update productos set nombre = 'Pilsen Lager' where nombre = 'Pinta rubia tirada' and not exists (select 1 from productos where nombre = 'Pilsen Lager');
update productos set nombre = 'IPA Americana' where nombre = 'Pinta IPA tirada' and not exists (select 1 from productos where nombre = 'IPA Americana');
update productos set activo = false where nombre = 'Porrón 1 L';
update productos set nombre = 'Gancia batido' where nombre = 'García batido' and not exists (select 1 from productos where nombre = 'Gancia batido');
update productos set nombre = 'Cynar' where nombre = 'Cinar' and not exists (select 1 from productos where nombre = 'Cynar');
update insumos set nombre = 'Cerveza Pilsen Lager' where nombre = 'Cerveza rubia' and not exists (select 1 from insumos where nombre = 'Cerveza Pilsen Lager');
update insumos set nombre = 'Cerveza IPA Americana' where nombre = 'Cerveza IPA' and not exists (select 1 from insumos where nombre = 'Cerveza IPA Americana');

insert into proveedores (nombre, rubro, plazo_dias) values
  ('Distribuidora', 'Bebidas', 30), ('Cervecería', 'Cerveza en barril', 15), ('Verdulería', 'Frutas y verduras', 0), ('Mayorista', 'Almacén', 15)
on conflict (nombre) do nothing;
insert into categorias (nombre, estacion, orden) values ('Tragos', 'barra', 8), ('Cervezas', 'barra', 9)
on conflict (nombre) do nothing;

-- Artículos (unidad · mínimo · costo estimado · % de merma · pack de compra · proveedor)
insert into insumos (nombre, unidad, cantidad, minimo, costo, merma_pct, pack, pack_nombre, proveedor_id)
select x.nombre, x.unidad, 0, x.minimo, x.costo, x.merma, x.pack, x.pack_nombre, (select id from proveedores where nombre = x.prov)
from (values
  ('Cerveza Doble NEIPA', 'L', 20, 3800, 5, 20, 'barril', 'Cervecería'),
  ('Cerveza Session IPA', 'L', 20, 2900, 5, 20, 'barril', 'Cervecería'),
  ('Cerveza Pilsen Lager', 'L', 30, 2400, 5, 20, 'barril', 'Cervecería'),
  ('Cerveza IPA Americana', 'L', 20, 3100, 5, 20, 'barril', 'Cervecería'),
  ('Cerveza NEIPA Canábica', 'L', 20, 3500, 5, 20, 'barril', 'Cervecería'),
  ('Cerveza Raw NEIPA', 'L', 20, 3500, 5, 20, 'barril', 'Cervecería'),
  ('Cerveza Pastry Stout', 'L', 20, 4000, 5, 20, 'barril', 'Cervecería'),
  ('Cerveza Honey', 'L', 20, 3000, 5, 20, 'barril', 'Cervecería'),
  ('Hielo', 'kg', 10, 500, 0, 15, 'bolsa', 'Distribuidora'),
  ('Fernet', 'ml', 1500, 20, 0, 750, 'botella', 'Distribuidora'),
  ('Cola', 'ml', 4000, 2.2, 0, 2250, 'botella 2,25 L', 'Distribuidora'),
  ('Gin', 'ml', 700, 26, 0, 700, 'botella', 'Distribuidora'),
  ('Tónica', 'ml', 3000, 4, 0, 1500, 'botella 1,5 L', 'Distribuidora'),
  ('Aperol', 'ml', 750, 22, 0, 750, 'botella', 'Distribuidora'),
  ('Espumante', 'ml', 1500, 10, 0, 750, 'botella', 'Distribuidora'),
  ('Ron blanco', 'ml', 750, 16, 0, 750, 'botella', 'Distribuidora'),
  ('Campari', 'ml', 750, 18, 0, 750, 'botella', 'Distribuidora'),
  ('Gancia', 'ml', 950, 8, 0, 950, 'botella', 'Distribuidora'),
  ('Vermut rojo', 'ml', 1000, 9, 0, 1000, 'botella', 'Distribuidora'),
  ('Cynar', 'ml', 750, 12, 0, 750, 'botella', 'Distribuidora'),
  ('Gaseosa de pomelo', 'ml', 4500, 2, 0, 2250, 'botella 2,25 L', 'Distribuidora'),
  ('Soda', 'ml', 3000, 0.8, 0, 1500, 'botella 1,5 L', 'Distribuidora'),
  ('Jugo de naranja', 'ml', 2000, 3, 0, 1000, 'botella 1 L', 'Mayorista'),
  ('Azúcar', 'kg', 1, 1300, 0, 1, 'paquete', 'Mayorista'),
  ('Frutos rojos congelados', 'kg', 1, 9000, 0, 1, 'bolsa', 'Mayorista'),
  ('Limones', 'u.', 15, 150, 0, null, null, 'Verdulería'),
  ('Limas', 'u.', 10, 300, 0, null, null, 'Verdulería'),
  ('Naranjas', 'u.', 10, 250, 0, null, null, 'Verdulería'),
  ('Pepino', 'u.', 3, 600, 10, null, null, 'Verdulería'),
  ('Frutillas', 'kg', 1, 7000, 10, null, null, 'Verdulería'),
  ('Menta', 'atados', 2, 900, 0, null, null, 'Verdulería')
) as x(nombre, unidad, minimo, costo, merma, pack, pack_nombre, prov)
on conflict (nombre) do nothing;

-- Las bebidas: nombre, descripción, categoría, precio estimado, orden, foto, graduación, IBU
drop table if exists bebidas_carta;
create temp table bebidas_carta (nombre text, descr text, cat text, precio numeric, orden int, foto text, grad numeric, ibu int);
insert into bebidas_carta values
  ('Negroni', 'Equilibrio perfecto entre gin, campari y vermut.', 'Tragos', 9500, 1, '/carta/negroni.webp', null, null),
  ('Gancia batido', 'Suave, dulce y cremoso. El infaltable de la casa.', 'Tragos', 8000, 2, '/carta/gancia-batido.webp', null, null),
  ('Gin tonic pepino', 'El clásico con rodajas de pepino.', 'Tragos', 9000, 3, '/carta/gin-tonic.webp', null, null),
  ('Gin tonic naranja', 'Con rodajas de naranja.', 'Tragos', 9000, 4, '/carta/gin-tonic.webp', null, null),
  ('Gin tonic lima', 'Con lima, bien cítrico.', 'Tragos', 9000, 5, '/carta/gin-tonic.webp', null, null),
  ('Gin tonic frutos rojos', 'Con frutos rojos.', 'Tragos', 9000, 6, '/carta/gin-tonic.webp', null, null),
  ('Aperol spritz', 'Aperitivo, liviano y perfecto para compartir.', 'Tragos', 9000, 7, '/carta/aperol-spritz.webp', null, null),
  ('Campari', 'Intenso, amargo y con carácter.', 'Tragos', 7500, 8, '/carta/campari.webp', null, null),
  ('Daiquiri', 'Clásico y refrescante, con el sabor intenso de la frutilla.', 'Tragos', 9000, 9, '/carta/daiquiri.webp', null, null),
  ('Mojito', 'Ron, menta, lima y mucha frescura.', 'Tragos', 8500, 10, '/carta/mojito.webp', null, null),
  ('Cynar', 'Con pomelo. Refrescante, herbal y bien distinto.', 'Tragos', 7500, 11, '/carta/cinar.webp', null, null),
  ('Fernet', 'El clásico de siempre, como tiene que ser.', 'Tragos', 7500, 12, '/carta/fernet.webp', null, null),

  ('Doble NEIPA', 'Intensa y jugosa, de cuerpo sedoso y apariencia turbia. Aromas a frutas tropicales, cítricos y algo de resina. Más potencia alcohólica y de lúpulo que una NEIPA clásica, manteniendo su carácter suave y cremoso.', 'Cervezas', 7500, 1, '/carta/doble-neipa.webp', 7, null),
  ('Session IPA', 'Una IPA suave, rubia, ligera y de bajo amargor. Los lúpulos frutales están bien marcados. La favorita de muchos por su sabor y altísima tomabilidad.', 'Cervezas', 6000, 2, '/carta/session-ipa.webp', 5, 22),
  ('Pilsen Lager', 'Cerveza rubia, ligera, de alta tomabilidad. Refrescante, con bajo alcohol y un final maltoso y seco.', 'Cervezas', 5500, 3, '/carta/pilsen-lager.webp', 4.9, 17),
  ('IPA Americana', 'Cerveza rubia con notas cítricas y frutales provenientes del lúpulo, alto amargor, de alcohol medio.', 'Cervezas', 6500, 4, '/carta/ipa-americana.webp', 5.8, 35),
  ('NEIPA Canábica', 'NEIPA turbia y sedosa, fuertemente lupulada con notas a flores de cannabis. No contiene THC ni CBD.', 'Cervezas', 7000, 5, '/carta/neipa-canabica.webp', 6, null),
  ('Raw NEIPA', 'Una NEIPA sin cocción o cruda, con un cuerpo pleno y un sabor a umami dado por su alta carga proteica. Gran intensidad de lúpulos frutados y muy bajo amargor que invita otra copa.', 'Cervezas', 7000, 6, '/carta/raw-neipa.webp', 6, 20),
  ('Pastry Stout del Bosque', 'Intensa y golosa, con notas a chocolate, vainilla, coco y café. Equilibrada por la acidez natural de frambuesas, moras y arándanos. Cuerpo sedoso, amargor bajo y final cálido y prolongado, como un postre líquido.', 'Cervezas', 7500, 7, '/carta/pastry-stout.webp', 8.5, 22),
  ('Honey', 'Cerveza de color dorado profundo con el aporte justo de miel, que se luce junto a un complejo blend de maltas. Final seco con retrogusto dulce y aromático.', 'Cervezas', 6500, 8, '/carta/honey.webp', 7, 20);

insert into productos (nombre, descripcion, categoria_id, precio, estacion, activo, controla_stock, stock, stock_min, orden, foto, graduacion, ibu)
select b.nombre, b.descr, c.id, b.precio, c.estacion, true, false, 0, 0, b.orden, b.foto, b.grad, b.ibu
from bebidas_carta b join categorias c on c.nombre = b.cat
where not exists (select 1 from productos p where p.nombre = b.nombre);

-- A los que ya estaban (o se renombraron) les pone la descripción, la foto, la graduación y el orden de la carta nueva.
-- El precio no se toca: si ya lo cambiaron, queda el de ustedes.
update productos p set descripcion = b.descr, orden = b.orden, foto = b.foto, graduacion = b.grad, ibu = b.ibu, activo = true,
                       categoria_id = c.id, estacion = c.estacion
from bebidas_carta b join categorias c on c.nombre = b.cat
where p.nombre = b.nombre;

-- La receta vieja del mojito y del gin tonic llevaba limón: ahora va lima y pepino
delete from receta_items where insumo_id = (select id from insumos where nombre = 'Limones')
  and producto_id in (select id from productos where nombre in ('Mojito', 'Gin tonic pepino'));

-- Recetas estimadas (ml para las botellas, L para las cervezas, kg o u. para lo demás)
insert into receta_items (producto_id, insumo_id, cantidad)
select p.id, i.id, x.cant
from (values
  ('Negroni', 'Gin', 30), ('Negroni', 'Campari', 30), ('Negroni', 'Vermut rojo', 30), ('Negroni', 'Naranjas', 0.15), ('Negroni', 'Hielo', 0.2),
  ('Gin tonic pepino', 'Gin', 60), ('Gin tonic pepino', 'Tónica', 200), ('Gin tonic pepino', 'Pepino', 0.15), ('Gin tonic pepino', 'Hielo', 0.2),
  ('Gin tonic naranja', 'Gin', 60), ('Gin tonic naranja', 'Tónica', 200), ('Gin tonic naranja', 'Naranjas', 0.25), ('Gin tonic naranja', 'Hielo', 0.2),
  ('Gin tonic lima', 'Gin', 60), ('Gin tonic lima', 'Tónica', 200), ('Gin tonic lima', 'Limas', 0.5), ('Gin tonic lima', 'Hielo', 0.2),
  ('Gin tonic frutos rojos', 'Gin', 60), ('Gin tonic frutos rojos', 'Tónica', 200), ('Gin tonic frutos rojos', 'Frutos rojos congelados', 0.03), ('Gin tonic frutos rojos', 'Hielo', 0.2),
  ('Aperol spritz', 'Aperol', 90), ('Aperol spritz', 'Espumante', 90), ('Aperol spritz', 'Soda', 30), ('Aperol spritz', 'Naranjas', 0.15), ('Aperol spritz', 'Hielo', 0.2),
  ('Campari', 'Campari', 60), ('Campari', 'Jugo de naranja', 150), ('Campari', 'Naranjas', 0.15), ('Campari', 'Hielo', 0.2),
  ('Daiquiri', 'Ron blanco', 60), ('Daiquiri', 'Frutillas', 0.12), ('Daiquiri', 'Limones', 0.5), ('Daiquiri', 'Azúcar', 0.02), ('Daiquiri', 'Hielo', 0.2),
  ('Mojito', 'Ron blanco', 60), ('Mojito', 'Menta', 0.15), ('Mojito', 'Limas', 0.5), ('Mojito', 'Azúcar', 0.02), ('Mojito', 'Soda', 60), ('Mojito', 'Hielo', 0.25),
  ('Cynar', 'Cynar', 60), ('Cynar', 'Gaseosa de pomelo', 200), ('Cynar', 'Naranjas', 0.15), ('Cynar', 'Hielo', 0.2),
  ('Gancia batido', 'Gancia', 90), ('Gancia batido', 'Limones', 1), ('Gancia batido', 'Azúcar', 0.02), ('Gancia batido', 'Hielo', 0.25),
  ('Fernet', 'Fernet', 70), ('Fernet', 'Cola', 230), ('Fernet', 'Hielo', 0.2),
  ('Doble NEIPA', 'Cerveza Doble NEIPA', 0.5), ('Session IPA', 'Cerveza Session IPA', 0.5), ('Pilsen Lager', 'Cerveza Pilsen Lager', 0.5),
  ('IPA Americana', 'Cerveza IPA Americana', 0.5), ('NEIPA Canábica', 'Cerveza NEIPA Canábica', 0.5), ('Raw NEIPA', 'Cerveza Raw NEIPA', 0.5),
  ('Pastry Stout del Bosque', 'Cerveza Pastry Stout', 0.5), ('Honey', 'Cerveza Honey', 0.5)
) as x(prod, ins, cant)
join productos p on p.nombre = x.prod join insumos i on i.nombre = x.ins
on conflict do nothing;

-- Barril: arranca en 20 L para todas (cada cerveza tiene el suyo: se cambia en Stock → Artículos → "Se compra de a")
update insumos set pack = 20 where nombre like 'Cerveza %' and unidad = 'L' and pack = 50;

-- Las cervezas toman el rinde de la tabla de referencia (espuma, purga y cambio de barril)
update insumos i set referencia_id = r.id
from referencias r where r.nombre = 'Cerveza en barril' and i.nombre like 'Cerveza %' and i.unidad = 'L' and i.referencia_id is null;

drop table bebidas_carta;

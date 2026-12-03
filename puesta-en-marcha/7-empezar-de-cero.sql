-- =====================================================================
-- Última Vuelta · EMPEZAR DE CERO
--   Borra todo el movimiento de las pruebas para arrancar a usar la app de verdad.
--
--   SE BORRA:
--     ventas (tickets), pedidos y llamados, cajas/jornadas, compras, gastos (los pagos hechos),
--     movimientos entre cuentas, mermas y movimientos de stock, controles semanales,
--     rendimientos, reservas, clientes de cuenta corriente con sus movimientos,
--     cuentas en la barra que hayan quedado abiertas y el Registro.
--     El stock de todos los artículos (y de las bebidas que controlan stock) queda en CERO.
--     Las facturas de prueba (homologación) y las rechazadas.
--
--   NO SE TOCA:
--     las facturas reales que ya fueron a ARCA (y la venta de cada una, para poder reimprimirlas),
--     la carta (categorías, productos, precios, recetas), los artículos con sus costos,
--     proveedores, unidades, mesas y QR, usuarios, cuentas y medios de pago, gastos fijos,
--     platos de la semana, configuración y facturación.
--
--   Se pega una vez en Supabase → SQL Editor → Run. NO SE PUEDE DESHACER.
-- =====================================================================

-- Lo que hace este archivo no se anota en el registro
set uv.sin_registro = 'on';

do $$
declare
  n_fact int;
  n_tk int;
  sig bigint;
begin
  -- Si quedó una factura real a medio hacer, primero hay que resolverla en la Caja
  if exists (select 1 from facturas where ambiente = 'produccion' and estado = 'pendiente') then
    raise exception 'Hay facturas pendientes de ARCA. Resolvelas en Caja → Facturas pendientes de ARCA (Reintentar o No facturar) y volvé a correr este archivo.';
  end if;

  -- Facturas que se quedan: las reales autorizadas (con sus notas de crédito)
  create temp table _fact_ok on commit drop as
    select id, ticket_id from facturas where ambiente = 'produccion' and estado = 'autorizada';
  -- Ventas que se quedan: las de esas facturas (las notas de crédito apuntan a la venta de su factura)
  create temp table _tk_ok on commit drop as
    select distinct ticket_id as id from _fact_ok where ticket_id is not null
    union
    select a.ticket_id from facturas f join facturas a on a.id = f.asociada_id
     where f.id in (select id from _fact_ok) and a.ticket_id is not null;

  -- Facturas de prueba y rechazadas (primero las notas de crédito, que apuntan a su factura)
  delete from facturas where id not in (select id from _fact_ok) and tipo = 13;
  delete from facturas where id not in (select id from _fact_ok);

  -- Datos de prueba (5-datos-de-prueba.sql) si quedaron cargados: el personal de prueba
  if to_regclass('public.datos_prueba') is not null then
    execute $q$delete from auth.users u using datos_prueba d where d.tabla = 'usuarios' and d.id = u.id::text$q$;
    drop table if exists datos_prueba, datos_prueba_antes;
  end if;

  -- El salón ahora
  delete from llamados;
  delete from pedidos;            -- con sus ítems
  delete from pedido_cambios;
  update reservas set mesa_id = null where mesa_id is not null;
  delete from reservas;
  update mesas set junta_con = null where junta_con is not null;
  delete from mesas where temporal;   -- cuentas en la barra / sueltas que quedaron
  update mesas set estado = 'libre', abierta = null, comensales = null, mozo_id = null;

  -- Cuenta corriente
  delete from cc_movimientos;
  update tickets set cliente_id = null where cliente_id is not null;
  delete from clientes;

  -- Ventas (menos las facturadas en ARCA) y stock
  delete from movimientos_stock;
  delete from tickets where id not in (select id from _tk_ok);   -- con sus ítems y pagos
  update insumos set cantidad = 0, vence = null;
  update productos set stock = 0 where stock <> 0;

  -- Compras, gastos, caja y cuentas
  delete from gastos;
  delete from compras;
  delete from movimientos_cuenta;
  delete from jornadas;

  -- Control semanal, rendimientos y registro
  delete from inventarios;        -- con sus ítems
  delete from rendimientos;
  delete from registro;

  -- Los números arrancan de nuevo (los tickets siguen después de la última venta facturada)
  select coalesce(max(id), 0) + 1 into sig from tickets;
  execute format('alter table tickets alter column id restart with %s', sig);
  alter table pedidos alter column id restart with 1;
  alter table pedido_items alter column id restart with 1;
  alter table compras alter column id restart with 1;
  alter table gastos alter column id restart with 1;
  alter table movimientos_cuenta alter column id restart with 1;
  alter table movimientos_stock alter column id restart with 1;
  alter table inventarios alter column id restart with 1;
  alter table rendimientos alter column id restart with 1;
  alter table reservas alter column id restart with 1;
  alter table clientes alter column id restart with 1;
  alter table cc_movimientos alter column id restart with 1;

  select count(*) into n_fact from facturas;
  select count(*) into n_tk from tickets;
  raise notice 'Quedaron % factura(s) de ARCA y % venta(s).', n_fact, n_tk;
end $$;

select format('Listo: la base quedó en cero. Se conservaron %s comprobante(s) de ARCA y %s venta(s) facturada(s). La carta y la configuración no se tocaron.',
              (select count(*) from facturas), (select count(*) from tickets)) as resultado;

reset uv.sin_registro;

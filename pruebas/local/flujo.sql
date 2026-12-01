-- Recorre una noche completa contra la base local, con cada rol. Corta en el primer error.
\set ON_ERROR_STOP 1
\set QUIET 1
\pset format unaligned
\pset tuples_only on

create or replace function pg_temp.como(p_uid text) returns void language plpgsql as $$
begin
  if p_uid = 'anon' then
    perform set_config('request.jwt.claims', '', false); execute 'set role anon';
  else
    perform set_config('request.jwt.claims', json_build_object('sub', p_uid, 'role', 'authenticated')::text, false);
    execute 'set role authenticated';
  end if;
end $$;
create or replace function pg_temp.debe_fallar(p_sql text, p_texto text) returns text language plpgsql as $$
begin
  execute p_sql;
  raise exception 'Tenía que fallar: %', p_sql;
exception when others then
  if sqlerrm not ilike '%' || p_texto || '%' then raise exception 'Falló con otro mensaje: % (esperaba %)', sqlerrm, p_texto; end if;
  return 'ok: ' || sqlerrm;
end $$;
\set ADMIN '00000000-0000-0000-0000-000000000001'
\set MOZO  '00000000-0000-0000-0000-000000000003'
\set PARR  '00000000-0000-0000-0000-000000000004'
\set BARRA '00000000-0000-0000-0000-000000000005'

\echo '1. El mozo abre la mesa 1 y carga una comanda'
select pg_temp.como(:'MOZO');
select abrir_mesa((select id from mesas where numero = 1), 3);
select cargar_pedido((select id from mesas where numero = 1), jsonb_build_array(
  jsonb_build_object('producto_id', (select id from productos where nombre = 'Vacío'), 'cantidad', 2, 'nota', 'jugoso'),
  jsonb_build_object('producto_id', (select id from productos where nombre = 'Papas fritas'), 'cantidad', 1),
  jsonb_build_object('producto_id', (select id from productos where nombre = 'Fernet con cola'), 'cantidad', 3),
  jsonb_build_object('producto_id', (select id from productos where nombre = 'Agua mineral'), 'cantidad', 2))) as pedido \gset
select format('   pedido %s · cocina %s · barra %s', id, est_cocina, est_barra) from pedidos where id = :pedido;
\echo '   el mozo no puede ver ventas ni artículos:'
select '   tickets visibles: ' || count(*) from tickets;
select '   artículos visibles: ' || count(*) from insumos;
select '   ' || pg_temp.debe_fallar('select tablero_resumen()', 'dueños y encargados');
update productos set precio = 1;
select '   precios tocados por el mozo: ' || count(*) from productos where precio = 1;

\echo '2. Parrilla y barra avanzan su parte; parrilla no puede tocar la barra'
select pg_temp.como(:'PARR');
select avanzar_comanda(:pedido, 'cocina', 'preparando');
select avanzar_comanda(:pedido, 'cocina', 'listo');
select '   ' || pg_temp.debe_fallar(format('select avanzar_comanda(%s, %L, %L)', :pedido, 'barra', 'listo'), 'otra estación');
select '   ' || pg_temp.debe_fallar(format('select cobrar_mesa(%s, %L)', (select id from mesas where numero = 1), 'Efectivo'), 'no puede cobrar');
select pg_temp.como(:'BARRA');
select avanzar_comanda(:pedido, 'barra', 'listo');
select pg_temp.como(:'MOZO');
select entregar_pedido(:pedido);
select format('   cocina %s · barra %s', est_cocina, est_barra) from pedidos where id = :pedido;

\echo '3. Un cliente pide por QR en la mesa 4 (sin usuario) y llama al mozo'
reset role;
select token as t4, (select id from productos where nombre = 'Gin tonic') as gin from mesas where numero = 4 \gset
select pg_temp.como('anon');
select pedir_desde_mesa(:'t4', jsonb_build_array(jsonb_build_object('producto_id', :gin, 'cantidad', 2))) as qr \gset
select llamar_mozo(:'t4');
select '   carta pública: ' || jsonb_array_length(carta_publica(:'t4')->'categorias') || ' categorías, pedido ' ||
       (carta_publica(:'t4')->'pedidos'->0->>'estado');
select '   ' || pg_temp.debe_fallar('select count(*) from productos', 'permission denied');
select '   ' || pg_temp.debe_fallar('select abrir_mesa(1, 2)', 'permission denied');
select '   ' || pg_temp.debe_fallar($q$select pedir_desde_mesa('cualquiera', '[]')$q$, 'QR ya no es válido');
select pg_temp.como(:'MOZO');
select '   sugerencias del mozo: ' || string_agg(s->>'tema', ', ') from sugerencias_ayudante('mesas') s;
select confirmar_pedido(:qr);
select atender_llamado((select id from mesas where numero = 4));
select format('   mesa 4: %s', estado) from mesas where numero = 4;

\echo '4. Se cobra la mesa 1 con 10 % de descuento'
select cobrar_mesa((select id from mesas where numero = 1), 'Efectivo', 10) as ticket \gset
select '   ' || :'ticket';
select pg_temp.como(:'ADMIN');
select format('   ticket %s: subtotal %s, total %s, costo %s, min cocina %s', id, subtotal, total, costo, min_cocina) from tickets order by id desc limit 1;
select format('   stock agua: %s · vacío: %s kg', (select stock from productos where nombre = 'Agua mineral'), (select cantidad from insumos where nombre = 'Vacío'));
select format('   movimientos de venta: %s', count(*)) from movimientos_stock where tipo = 'venta';
select format('   mesa 1: %s', estado) from mesas where numero = 1;

\echo '5. Caja: abrir, gasto, cerrar'
select abrir_caja(20000);
select registrar_gasto_caja('Hielo', 3000);
select '   cierre: ' || cerrar_caja(60000)::text;

\echo '6. Compras, merma, inventario, receta'
select '   compra: ' || registrar_compra(jsonb_build_array(
  jsonb_build_object('insumo_id', (select id from insumos where nombre = 'Vacío'), 'cantidad', 10, 'total', 110000),
  jsonb_build_object('insumo_id', (select id from insumos where nombre = 'Entraña'), 'cantidad', 5, 'total', 80000)),
  null, 'A-0001-123', null, 'pendiente', 'Frigorífico del Sur')::text;
select format('   vacío ahora %s kg a %s · gasto %s %s vence %s', (select cantidad from insumos where nombre = 'Vacío'), (select costo from insumos where nombre = 'Vacío'),
              concepto, estado, vence) from gastos where origen = 'compra';
select registrar_merma((select id from insumos where nombre = 'Lechuga'), 0.5, 'Vencido o en mal estado');
select '   inventario ' || guardar_inventario((select jsonb_agg(jsonb_build_object('insumo_id', id, 'cantidad', cantidad)) from insumos));
select pg_sleep(0.01);
select guardar_receta((select id from productos where nombre = 'Choripán'), jsonb_build_array(
  jsonb_build_object('insumo_id', (select id from insumos where nombre = 'Chorizo'), 'cantidad', 1),
  jsonb_build_object('insumo_id', (select id from insumos where nombre = 'Pan de chorizo'), 'cantidad', 1)));
select pagar_gasto((select id from gastos where origen = 'compra'), (select id from cuentas where nombre = 'Banco'));

\echo '7. Segunda noche: más ventas e inventario con faltante'
select pg_temp.como(:'MOZO');
select cargar_pedido((select id from mesas where numero = 2), jsonb_build_array(
  jsonb_build_object('producto_id', (select id from productos where nombre = 'Parrillada para 2'), 'cantidad', 1),
  jsonb_build_object('producto_id', (select id from productos where nombre = 'Pinta IPA tirada'), 'cantidad', 4)));
select cobrar_mesa((select id from mesas where numero = 2), 'Débito')->>'total';
select cobrar_mesa((select id from mesas where numero = 4), 'Transferencia / QR')->>'total';
select pg_temp.como(:'ADMIN');
-- La caja de hoy ya se cerró: estos dos cobros tienen que ir a la jornada siguiente y el cierre no se toca
do $$ begin
  if (select count(*) from tickets where mesa_numero in (2, 4) and jornada = jornada_actual() + 1) <> 2
     or exists (select 1 from tickets where mesa_numero in (2, 4) and jornada = jornada_actual())
     or jornada_caja() <> jornada_actual() + 1 then
    raise exception 'Los cobros con la caja cerrada no pasaron a la jornada siguiente';
  end if;
end $$;
select format('   cobros con la caja cerrada → jornada %s (la de hoy %s quedó cerrada con %s)', jornada_caja(), jornada_actual(),
              (select count(*) from tickets where jornada = jornada_actual()));
select '   inventario ' || guardar_inventario((select jsonb_agg(jsonb_build_object('insumo_id', id,
          'cantidad', case when nombre = 'Vacío' then cantidad - 1.2 else cantidad end)) from insumos));
select format('   control: %s %s sin explicar (%s)', nombre, sin_explicar, plata)
from control_inventario((select id from inventarios order by fecha limit 1), (select id from inventarios order by fecha desc limit 1)) where plata <> 0;

\echo '8. Tableros'
select '   resumen hoy: ' || (tablero_resumen()->'hoy')::text;
select '   alertas: ' || jsonb_array_length(tablero_resumen()->'alertas');
select '   ventas kpi: ' || (tablero_ventas(jornada_actual() - 6, jornada_actual())->'kpi')::text;
select '   productos: ' || jsonb_array_length(tablero_ventas(jornada_actual() - 6, jornada_actual())->'productos');
select '   filtro vacío: ' || (tablero_ventas(jornada_actual(), jornada_actual(), jsonb_build_object('producto', (select id from productos where nombre = 'Vacío')))->'kpi')::text;
select '   costos: ' || (tablero_costos(jornada_actual() - 29, jornada_actual())->'kpi')::text;
select '   costos artículo: ' || (tablero_costos(jornada_actual() - 29, jornada_actual(), jsonb_build_object('insumo', (select id from insumos where nombre = 'Vacío')))->'articulo')::text;
select '   finanzas: ' || (tablero_finanzas(jornada_actual() - 29, jornada_actual())->'kpi')::text || ' disponible ' || (tablero_finanzas(jornada_actual() - 29, jornada_actual())->>'disponible');
select '   finanzas año (por mes): ' || jsonb_array_length(tablero_finanzas(date_trunc('year', jornada_actual())::date, jornada_actual())->'serie'->'puntos');
select '   saldos: ' || string_agg(nombre || ' ' || saldo, ', ') from saldos_cuentas();
select '   previsión: ' || (prevision() - 'insumos')::text;
select '   sugerencias del dueño: ' || string_agg(s->>'tema', ', ') from sugerencias_ayudante('tablero') s;
select '   contexto: ' || length(contexto_ayudante()) || ' caracteres';

\echo '9. Rendimientos: receta al plato y lo medido'
-- 0,30 kg de vacío cocido: ÷ 0,70 (cocción) y ÷ 0,88 (limpieza) = 0,487 kg a comprar
select guardar_receta((select id from productos where nombre = 'Vacío'), jsonb_build_array(
  jsonb_build_object('insumo_id', (select id from insumos where nombre = 'Vacío'), 'cantidad', 0.30, 'cocido', true)));
do $$ declare c numeric := costo_receta((select id from productos where nombre = 'Vacío'));
          e numeric := round(0.30 / 0.70 / 0.88 * (select costo from insumos where nombre = 'Vacío'), 2);
begin
  if abs(c - e) > 0.05 then raise exception 'Costo de receta al plato mal: % en vez de %', c, e; end if;
  if (select count(*) from referencias) < 60 then raise exception 'Falta la tabla de referencia'; end if;
end $$;
select format('   vacío 0,30 kg al plato: compra %s kg, cuesta %s', round(crudo(0.30, true, 12, 0.70), 3), round(costo_receta((select id from productos where nombre = 'Vacío')), 0));
insert into rendimientos (insumo_id, proveedor, crudo, limpio, cocido)
select id, 'Carnicería', 2, 1.6, 1.1 from insumos, generate_series(1, 3) where nombre = 'Entraña';
select '   sugerencia de lo medido: ' || coalesce((select s->>'texto' from sugerencias_ayudante('stock') s where s->>'tema' = 'rendimiento-medido'), 'NO APARECIÓ');
do $$ begin
  if not exists (select 1 from sugerencias_ayudante('stock') s where s->>'tema' = 'rendimiento-medido') then raise exception 'Chichito no avisó del rendimiento medido'; end if;
end $$;
\echo '10. Reservas: la página pública, el cupo y sentar'
select jornada_actual() + 2 as f, jornada_actual() + 90 as lejos \gset
select set_config('prueba.f', :'f', false) is not null as listo \gset
select pg_temp.como('anon');
select '   info: ' || (reservas_info() - 'cerrado' - 'hoy')::text;
select '   horarios: ' || (select string_agg((x->>'hora') || '=' || (x->>'libres'), ' ') from jsonb_array_elements(reservas_disponibles((:'f')::date)) x);
select pedir_reserva('Martina', '297 412-3456', 4, (:'f')::date, '21:00', 'Cumpleaños') as cod1 \gset
select '   reserva hecha, código ' || :'cod1' || ': ' || (ver_reserva(:'cod1') ->> 'estado');
select pg_temp.debe_fallar($q$select count(*) from reservas$q$, 'permission denied');
select pg_temp.debe_fallar(format('select pedir_reserva(''Martina'', ''2974123456'', 2, %L, ''22:00'')', :'f'), 'Ya tenés una reserva');
select pg_temp.debe_fallar(format('select pedir_reserva(''Pedro'', ''123'', 2, %L, ''22:00'')', :'f'), 'Revisá el teléfono');
select pg_temp.debe_fallar(format('select pedir_reserva(''Pedro'', ''2974000001'', 2, %L, ''21:15'')', :'f'), 'Elegí uno de los horarios');
select pg_temp.debe_fallar(format('select pedir_reserva(''Pedro'', ''2974000001'', 14, %L, ''21:00'')', :'f'), 'Para más de 10');
select pg_temp.debe_fallar(format('select pedir_reserva(''Pedro'', ''2974000001'', 2, %L, ''21:00'')', :'lejos'), 'Elegí otra fecha');
select pedir_reserva('Grupo A', '2974000002', 10, (:'f')::date, '21:00');
select pedir_reserva('Grupo B', '2974000003', 10, (:'f')::date, '21:00');
select pg_temp.debe_fallar(format('select pedir_reserva(''Grupo C'', ''2974000004'', 10, %L, ''21:00'')', :'f'), 'No quedan lugares');
select pedir_reserva('Grupo C', '2974000004', 6, (:'f')::date, '21:00') as cod2 \gset
do $$ begin
  if (select (x->>'libres')::int from jsonb_array_elements(reservas_disponibles(current_setting('prueba.f')::date)) x where x->>'hora' = '21:00') <> 0 then raise exception 'El cupo de las 21 tenía que estar lleno'; end if;
end $$;
select cancelar_reserva(:'cod2');
select '   el cliente canceló: ' || (ver_reserva(:'cod2') ->> 'estado') || ', quedan ' ||
  (select x->>'libres' from jsonb_array_elements(reservas_disponibles((:'f')::date)) x where x->>'hora' = '21:00') || ' lugares a las 21';
select pg_temp.debe_fallar(format('select cancelar_reserva(%L)', :'cod2'), 'ya no se puede cancelar');
select pg_temp.como(:'ADMIN');
select '   sugerencias del dueño: ' || string_agg(s->>'tema', ', ') from sugerencias_ayudante('tablero') s;
do $$ begin
  if not exists (select 1 from sugerencias_ayudante() s where s->>'tema' = 'reservas-pendientes') then raise exception 'Chichito no avisó de las reservas por confirmar'; end if;
end $$;
update reservas set estado = 'confirmada', atendido = now() where codigo = :'cod1';
-- Una reserva por teléfono que llega en 20 minutos
insert into reservas (nombre, telefono, personas, fecha, hora, origen, estado, creado_por)
values ('Rodríguez', '2974555555', 3, jornada_actual(), ((now() + interval '20 minutes') at time zone zona())::time(0), 'telefono', 'confirmada', :'ADMIN') returning id as res \gset
select pg_temp.como(:'MOZO');
select '   el mozo ve ' || count(*) || ' reservas' from reservas;
select '   aviso al mozo: ' || coalesce((select s->>'texto' from sugerencias_ayudante('mesas') s where s->>'tema' = 'reserva-llega'), 'NO APARECIÓ');
do $$ begin
  if not exists (select 1 from sugerencias_ayudante('mesas') s where s->>'tema' = 'reserva-llega') then raise exception 'Chichito no avisó al mozo de la reserva'; end if;
end $$;
update reservas set estado = 'cancelada' where id = :res;   -- el mozo no puede cambiarlas: no pasa nada
select (select id from mesas where estado = 'libre' order by numero limit 1) as mesa_libre \gset
select sentar_reserva(:res, :mesa_libre);
select format('   sentada en la mesa %s: %s comensales, reserva %s', m.numero, m.comensales, r.estado) from reservas r join mesas m on m.id = r.mesa_id where r.id = :res;
select pg_temp.debe_fallar(format('select sentar_reserva(%s, %s)', :res, :mesa_libre), 'ya fue sentada');
select pg_temp.como(:'ADMIN');
select '   contexto con reservas: ' || (contexto_ayudante() like '%Reservas de hoy: %Rodríguez%');

\echo '11. Compra a mano y anular una compra mal cargada'
select pg_temp.como(:'ADMIN');
select cantidad as vac0, costo as vacc0 from insumos where nombre = 'Vacío' \gset
select (select coalesce(sum(saldo_cuenta(id)), 0) from cuentas where activa) as saldo0 \gset
select (registrar_compra(jsonb_build_array(
  jsonb_build_object('insumo_id', (select id from insumos where nombre = 'Vacío'), 'cantidad', 4, 'total', 60000)),
  null, null, null, (select id from cuentas order by orden limit 1)::text)->>'compra')::bigint as cmal \gset
select format('   compra mal cargada: vacío %s kg a %s', cantidad, costo) from insumos where nombre = 'Vacío';
select pg_temp.como(:'MOZO');
select pg_temp.debe_fallar(format('select anular_compra(%s)', :cmal), 'anulan compras');
select pg_temp.como(:'ADMIN');
select '   anulada: ' || anular_compra(:cmal)::text;
select set_config('prueba.vac0', :'vac0', false), set_config('prueba.vacc0', :'vacc0', false) \gset
do $$ declare v insumos; begin
  select * into v from insumos where nombre = 'Vacío';
  if v.cantidad <> current_setting('prueba.vac0')::numeric then raise exception 'El stock no volvió: % (era %)', v.cantidad, current_setting('prueba.vac0'); end if;
  if v.costo <> current_setting('prueba.vacc0')::numeric then raise exception 'El costo no volvió: % (era %)', v.costo, current_setting('prueba.vacc0'); end if;
end $$ ;
select format('   vacío de vuelta: %s kg a %s', cantidad, costo) from insumos where nombre = 'Vacío';
do $$ begin if exists (select 1 from gastos where concepto = 'Compra: Vacío' and monto = 60000) then raise exception 'Quedó el gasto de la compra anulada'; end if; end $$;
do $$ begin if exists (select 1 from compras c where not exists (select 1 from movimientos_stock m where m.compra_id = c.id)) then raise exception 'Quedó una compra vacía'; end if; end $$;
select case when (select coalesce(sum(saldo_cuenta(id)), 0) from cuentas where activa) = :saldo0 then '   la plata de la cuenta volvió' else 'ERROR: el saldo no volvió' end;
select pg_temp.debe_fallar(format('select anular_compra(%s)', :cmal), 'No encontramos');

\echo '12. Pedidos: sin mesa, sacar, invitar, pasar, cobrar con dos medios y propina'
select pg_temp.como(:'MOZO');
select abrir_cuenta('llevar', 'Juan', '297 455-1234') as llevar \gset
select pg_temp.debe_fallar($$select abrir_cuenta('delivery', 'Ana')$$, 'dirección');
select cargar_pedido(:llevar, jsonb_build_array(
  jsonb_build_object('producto_id', (select id from productos where nombre = 'Vacío'), 'cantidad', 2),
  jsonb_build_object('producto_id', (select id from productos where nombre = 'Fernet con cola'), 'cantidad', 3))) as ped \gset
select (select id from pedido_items where pedido_id = :ped and nombre = 'Fernet con cola') as fernet, (select id from pedido_items where pedido_id = :ped and nombre = 'Vacío') as vacio \gset
select pg_temp.debe_fallar(format('select sacar_item(%s, 1, null)', :fernet), 'por qué');
select sacar_item(:fernet, 1, 'Pidió uno de más');
select avanzar_comanda(:ped, 'cocina', 'preparando');
select pg_temp.debe_fallar(format('select sacar_item(%s, 1, %L)', :vacio, 'Se arrepintió'), 'encargado');
select pg_temp.debe_fallar(format('select invitar_item(%s, 1, %L)', :fernet, 'Cumpleaños'), 'dueños o el encargado');
select pg_temp.como(:'ADMIN');
select invitar_item(:fernet, 1, 'Cliente de siempre');
select format('   %s: %s', nombre_mesa(m), (select string_agg(i.cantidad || '× ' || i.nombre || ' $' || i.precio::int, ', ' order by i.id) from pedido_items i join pedidos p on p.id = i.pedido_id where p.mesa_id = m.id and p.ticket_id is null))
from mesas m where id = :llevar;
-- separar: un vacío a una cuenta aparte
select pg_temp.como(:'MOZO');
select abrir_cuenta('aparte', 'Juan · Pedro') as aparte \gset
select pasar_items(jsonb_build_array(jsonb_build_object('id', :vacio, 'cantidad', 1)), :aparte);
select format('   pasado: quedan %s vacío en Juan y %s en Pedro', (select sum(i.cantidad) from pedido_items i join pedidos p on p.id = i.pedido_id where p.mesa_id = :llevar and i.nombre = 'Vacío'),
              (select sum(i.cantidad) from pedido_items i join pedidos p on p.id = i.pedido_id where p.mesa_id = :aparte and i.nombre = 'Vacío'));
select (select est_cocina from pedidos where mesa_id = :aparte and ticket_id is null) = 'preparando' as conserva_estado \gset
\if :conserva_estado
\else
  select 1/0 as la_comanda_pasada_perdio_su_estado;
\endif
select coalesce(sum(i.cantidad * i.precio), 0) as tot_llevar from pedido_items i join pedidos p on p.id = i.pedido_id where p.mesa_id = :llevar and p.ticket_id is null \gset
select pg_temp.debe_fallar(format($$select cobrar_mesa(%s, 'Efectivo', 0, '[{"medio":"Efectivo","monto":1000},{"medio":"Débito","monto":1000}]', 0)$$, :llevar), 'Los pagos suman');
select efectivo_esperado(jornada_caja()) as caja_antes \gset
select '   cobro: ' || cobrar_mesa(:llevar, 'Efectivo', 0, jsonb_build_array(jsonb_build_object('medio', 'Efectivo', 'monto', 10000), jsonb_build_object('medio', 'Débito', 'monto', :tot_llevar + 2000 - 10000)), 2000)::text;
select pg_temp.como(:'ADMIN');
select format('   ticket %s · total %s + propina %s · pagos: %s', t.mesa_nombre, t.total, t.propina, (select string_agg(medio || ' ' || monto, ', ' order by medio) from ticket_pagos where ticket_id = t.id))
from tickets t where t.mesa_nombre like 'Para llevar%' order by id desc limit 1;
select case when efectivo_esperado(jornada_caja()) = :caja_antes + 10000 then '   la caja suma el efectivo del pago mixto' else 'ERROR caja' end;
select (select activa from mesas where id = :llevar) as sigue_activa \gset
\if :sigue_activa
  select 1/0 as la_cuenta_para_llevar_no_se_apago;
\endif
select '   cambios anotados: ' || string_agg(tipo || ' ' || cantidad || '× ' || nombre || coalesce(' (' || motivo || ')', ''), ' · ' order by id) from pedido_cambios;
select '   ventas por medio: ' || (tablero_ventas(jornada_actual() - 30, jornada_actual() + 1)->'medios')::text;
select sacar_item((select i.id from pedido_items i join pedidos p on p.id = i.pedido_id where p.mesa_id = :aparte and p.ticket_id is null limit 1), null, 'Se fue sin comer');
select case when (select activa from mesas where id = :aparte) then 'ERROR: la cuenta aparte vacía sigue abierta' else '   la cuenta aparte vacía se cerró sola' end;
reset role;

\echo '13. Plato del día y recetas con artículos nuevos'
select pg_temp.como(:'MOZO');
select pg_temp.debe_fallar($$select guardar_plato_del_dia('Guiso', null, 9000, '[]')$$, 'Solo dueños y encargados');
select pg_temp.como(:'ADMIN');
select pg_temp.debe_fallar($$select guardar_plato_del_dia('Guiso', null, null, '[]')$$, 'Poné el precio');
select pg_temp.debe_fallar($$select guardar_plato_del_dia('Guiso', null, 9000, '[{"nuevo": {"nombre": " "}, "cantidad": 1}]')$$, 'Poné el nombre de cada artículo nuevo');
select guardar_plato_del_dia('Bondiola braseada', 'Con puré', 16000,
  jsonb_build_array(jsonb_build_object('nuevo', jsonb_build_object('nombre', 'bondiola de cerdo', 'unidad', 'kg', 'costo', 9000, 'merma_pct', 5), 'cantidad', 0.25),
                    jsonb_build_object('nuevo', jsonb_build_object('nombre', 'PAPAS', 'unidad', 'kg', 'costo', 1), 'cantidad', 0.3),
                    jsonb_build_object('insumo_id', (select id from insumos where nombre = 'Aceite'), 'cantidad', 0.02))) as pd1 \gset
select format('   plato del día %s: receta %s · costo %s', p.nombre, (select string_agg(i.nombre || ' ' || r.cantidad, ', ' order by i.nombre) from receta_items r join insumos i on i.id = r.insumo_id where r.producto_id = p.id), round(costo_receta(p.id)))
from productos p where id = :pd1;
select (select count(*) from insumos where lower(nombre) = 'papas') = 1 and (select nombre from insumos where lower(nombre) = 'bondiola de cerdo') = 'Bondiola de cerdo'
       and (select costo from insumos where nombre = 'Papas') <> 1 as reuso_bien \gset
\if :reuso_bien
\else
  select 1/0 as el_articulo_nuevo_duplico_o_piso_uno_existente;
\endif
select guardar_plato_del_dia('Lasaña', null, 15000, '[{"nuevo": {"nombre": "Lasaña armada", "unidad": "u.", "costo": 4000}, "cantidad": 1}]') as pd2 \gset
select (select activo from productos where id = :pd1) as sigue_la_bondiola \gset
\if :sigue_la_bondiola
  select 1/0 as no_se_pauso_el_plato_anterior;
\endif
-- Volver a poner la bondiola otro día, con su receta (sin mandar receta)
select guardar_plato_del_dia('Bondiola braseada', 'Con puré', 17000, null, true, :pd1) = :pd1 as mismo \gset
select format('   vuelve la bondiola: activa %s, precio %s, %s ingredientes · lasaña activa %s', p.activo, p.precio, (select count(*) from receta_items where producto_id = p.id),
              (select activo from productos where id = :pd2)) from productos p where id = :pd1;
select format('   la categoría: %s (orden %s) con %s platos guardados', c.nombre, c.orden, (select count(*) from productos where categoria_id = c.id)) from categorias c where nombre = 'Plato del día';
reset role;

\echo '14. Semana de platos del día'
select pg_temp.como(:'ADMIN');
select guardar_plato_del_dia('Guiso de lentejas', 'Con chorizo', 12000,
  '[{"nuevo": {"nombre": "Lentejas", "unidad": "kg", "costo": 3000}, "cantidad": 0.12}, {"nuevo": {"nombre": "Papas"}, "cantidad": 0.1}]', false, null, false) as guiso \gset
select (select activo from productos where id = :guiso) as guiso_activo, (select producto_id from platos_semana where fecha = jornada_actual()) = :pd1 as plan_hoy_bondiola \gset
\if :guiso_activo
  select 1/0 as guardar_sin_activar_lo_activo;
\endif
\if :plan_hoy_bondiola
\else
  select 1/0 as el_plato_puesto_a_mano_no_quedo_como_plan_de_hoy;
\endif
select pg_temp.debe_fallar('select planificar_plato(jornada_actual() - 1, ' || :guiso || ', 10)', 'Ese día ya pasó');
select pg_temp.debe_fallar('select planificar_plato(jornada_actual() + 1, (select id from productos where nombre = ''Vacío''), 10)', 'Elegí un plato del día');
select planificar_plato(jornada_actual() + 1, :guiso, null);
select planificar_plato(jornada_actual() + 2, :pd1, 20);
select format('   semana: %s días · mañana %s porciones (sugeridas) · compras: %s', jsonb_array_length(s->'dias'), s->'dias'->1->>'porciones',
              (select string_agg(c->>'nombre' || ' ' || (c->>'necesita'), ', ') from jsonb_array_elements(s->'compras') c))
from semana_platos() s;
select (prevision()->'insumos'->>(select id::text from insumos where nombre = 'Lentejas'))::numeric = 1.8 as prevision_suma \gset
\if :prevision_suma
\else
  select 1/0 as la_lista_de_compras_no_suma_el_plato_planificado;
\endif
-- Planificar hoy otro plato lo pone en la carta al toque
select planificar_plato(jornada_actual(), :guiso, 12);
select (select activo from productos where id = :guiso) and not (select activo from productos where id = :pd1) as cambio_hoy \gset
\if :cambio_hoy
\else
  select 1/0 as planificar_hoy_no_cambio_la_carta;
\endif
-- Si se acabó y lo pausan, no vuelve solo
update productos set activo = false where id = :guiso;
select coalesce(aplicar_plato_del_dia(), 'nada') as reaplica \gset
select case when :'reaplica' = 'nada' and not (select activo from productos where id = :guiso) then '   pausado a mano: queda pausado' else 'ERROR: volvió solo' end;
select pg_temp.como(:'MOZO');
select pg_temp.debe_fallar('select planificar_plato(jornada_actual() + 3, ' || :guiso || ', 10)', 'Solo dueños y encargados');
select pg_temp.debe_fallar('select semana_platos()', 'para dueños y encargados');
\echo '15. Ticket para imprimir y gastos fijos'
reset role;
select max(id) as tk_nuevo, min(id) as tk_viejo from tickets \gset
update tickets set hora = now() - interval '2 days' where id = :tk_viejo;
select pg_temp.como(:'MOZO');
select (ticket_para_imprimir(:tk_nuevo)->'t'->>'id') is not null as ticket_ok \gset
\if :ticket_ok
\else
  select 1/0 as el_mozo_no_pudo_imprimir_el_ticket;
\endif
select pg_temp.debe_fallar('select ticket_para_imprimir(' || :tk_viejo || ')', 'los reimprime un encargado');
select pg_temp.debe_fallar('select pagar_gasto(1, 1)', 'Solo dueños');
select pg_temp.como(:'ADMIN');
insert into gastos_fijos (concepto, categoria, dia, monto, cuenta_id) values ('Luz', 'Luz, gas y agua', 15, null, (select min(id) from cuentas)), ('Alquiler', 'Alquiler', 5, 900000, null);
select generar_gastos_fijos() as creados, generar_gastos_fijos() as otra_vez \gset
select format('   gastos fijos: %s creados, la segunda vez %s', :creados, :otra_vez);
\if :otra_vez
  select 1/0 as genero_dos_veces;
\endif
select id as luz from gastos where fijo_id = (select id from gastos_fijos where concepto = 'Luz') \gset
select pg_temp.debe_fallar('select pagar_gasto(' || :luz || ', (select min(id) from cuentas))', 'Poné el monto');
select pagar_gasto(:luz, (select min(id) from cuentas), null, 85432.5);
select (select monto from gastos where id = :luz) = 85432.5 and (select estado from gastos where id = :luz) = 'pagado' as luz_ok,
       (select monto from gastos where fijo_id = (select id from gastos_fijos where concepto = 'Alquiler')) = 900000 as alq_ok \gset
\if :luz_ok
\else
  select 1/0 as el_pago_no_guardo_el_monto;
\endif
\if :alq_ok
\else
  select 1/0 as el_alquiler_no_tomo_el_monto_fijo;
\endif
select count(*) > 25 as hay_limpieza from referencias where grupo in ('Limpieza del local', 'Descartables y mesa', 'Local') \gset
\if :hay_limpieza
\else
  select 1/0 as faltan_los_articulos_de_limpieza;
\endif
insert into referencias (nombre, grupo, unidad, propia) values ('Cloro para pileta', 'Limpieza del local', 'L', true);
reset role;
\echo '16. Juntar mesas y mesas que más rinden'
reset role;
select id as m8, token as t9 from mesas where numero = 8 \gset
select id as m9 from mesas where numero = 9 \gset
select id as m10 from mesas where numero = 10 \gset
select id as gin2 from productos where nombre = 'Gin tonic' \gset
update mesas set estado = 'libre', abierta = null, junta_con = null where id in (:m8, :m9, :m10);
delete from pedidos where mesa_id in (:m8, :m9, :m10) and ticket_id is null;
select pg_temp.como(:'MOZO');
select abrir_mesa(:m9, 2);
select cargar_pedido(:m9, jsonb_build_array(jsonb_build_object('producto_id', :gin2, 'cantidad', 1)));
select juntar_mesas(:m8, array[:m9, :m10]);
select pg_temp.debe_fallar('select juntar_mesas(' || :m9 || ', array[' || :m10 || '])', 'ya está junta con otra');
select cargar_pedido(:m10, jsonb_build_array(jsonb_build_object('producto_id', :gin2, 'cantidad', 2)));
select pg_temp.como('anon');
select llamar_mozo(:'t9');
select pg_temp.como(:'MOZO');
select (select count(*) from pedidos where mesa_id = :m8 and ticket_id is null) = 2 and (select comensales from mesas where id = :m8) = 2
       and exists (select 1 from llamados where mesa_id = :m8) as junto_ok \gset
\if :junto_ok
\else
  select 1/0 as lo_cargado_no_paso_a_la_principal;
\endif
select confirmar_pedido(id) from pedidos where mesa_id = :m8 and not confirmado;
select atender_llamado(:m8);
select (cobrar_mesa(:m8, 'Efectivo')->>'total')::numeric > 0 as cobrado \gset
reset role;
select (select count(*) from mesas where id in (:m8, :m9, :m10) and estado = 'libre' and junta_con is null) = 3 as sueltas,
       (select mesas_juntas from tickets order by id desc limit 1) = array[9, 10] as en_ticket \gset
\if :sueltas
\else
  select 1/0 as al_cobrar_no_se_soltaron_las_juntas;
\endif
\if :en_ticket
\else
  select 1/0 as el_ticket_no_guardo_las_mesas_juntas;
\endif
select pg_temp.como(:'MOZO');
select juntar_mesas(:m8, array[:m9]);
select separar_mesa(:m9);
select liberar_mesa(:m8);
select pg_temp.debe_fallar('select tablero_mesas(current_date - 30, current_date)', 'para dueños y encargados');
select pg_temp.como(:'ADMIN');
select format('   mejor mesa: %s · %s mesas con ventas', t->'mesas'->0->>'numero', jsonb_array_length(t->'mesas')) from tablero_mesas(jornada_actual() - 30, jornada_actual()) t;
reset role;
\echo '17. Registro'
select pg_temp.como(:'MOZO');
select count(*) = 0 as mozo_no_ve from registro \gset
\if :mozo_no_ve
\else
  select 1/0 as el_mozo_ve_el_registro;
\endif
select registrar_ingreso();
select pg_temp.como(:'ADMIN');
select count(*) filter (where importante) > 5 and count(*) filter (where usuario = 'Juan' and texto like 'Cobró Mesa 1%') = 1
       and count(*) filter (where texto like 'Sacado%' or texto like 'Invitado%') >= 2 and count(*) filter (where texto = 'Entró a la app' and usuario = 'Juan') = 1
       and count(*) filter (where texto like 'Juntó la mesa%') >= 2 and count(*) filter (where texto like 'Precio de%') >= 1 as registro_ok from registro \gset
\if :registro_ok
\else
  select 1/0 as al_registro_le_falta_algo;
\endif
reset role;
set uv.sin_registro = 'on';
select count(*) as antes from registro \gset
update productos set precio = precio + 1 where id = (select min(id) from productos);
select count(*) = :antes as sin_anotar from registro \gset
reset uv.sin_registro;
\if :sin_anotar
\else
  select 1/0 as los_datos_de_prueba_se_anotan;
\endif
select format('   registro: %s movimientos, %s importantes', count(*), count(*) filter (where importante)) from registro;
\echo '18. Fotos, graduación e IBU en la carta del QR'
update productos set foto = '/carta/ipa-americana.webp', graduacion = 5.8, ibu = 35 where nombre = 'Pinta IPA tirada';
select token as t18 from mesas where numero = 2 \gset
set role anon;
select (select x->>'foto' = '/carta/ipa-americana.webp' and (x->>'graduacion')::numeric = 5.8 and (x->>'ibu')::int = 35
        from jsonb_array_elements(carta_publica(:'t18')->'categorias') c, jsonb_array_elements(c->'productos') x where x->>'nombre' = 'Pinta IPA tirada') as qr_ok \gset
reset role;
\if :qr_ok
\else
  select 1/0 as la_carta_del_qr_no_manda_la_foto;
\endif
do $$ begin
  begin update productos set ibu = 400 where nombre = 'Pinta IPA tirada'; raise exception 'dejó un IBU de 400';
  exception when check_violation then null; end;
end $$;
\echo 'TODO BIEN'

-- =====================================================================
-- Última Vuelta · Presupuesto OPSUR - QUIMIGUAY (16/12/2026) en el evento
--   Completa la ficha del evento "OPSUR" (que ya está creado) y le carga los conceptos y el menú del presupuesto
--   ($ 5.949.500). Requiere las actualizaciones 37 y 38. Se puede pegar más de una vez (rehace los conceptos).
--   Los costos van en 0: si querés ver la ganancia, completalos en Eventos → Conceptos.
-- =====================================================================
do $$
declare e eventos;
begin
  select * into e from eventos where nombre ilike '%opsur%' and estado = 'abierto' order by id desc limit 1;
  if not found then raise exception 'No encontré un evento abierto con "OPSUR" en el nombre. Crealo en Eventos y volvé a pegar esto.'; end if;

  update eventos set nombre = 'OPSUR - QUIMIGUAY', fecha = '2026-12-16', emision = '2026-12-11', invitados = 37, sector = 'Salón principal',
    horario = null, celiacos = null, vegetarianos = null, sena_pct = 30,
    menu = 'RECEPCIÓN DE BIENVENIDA
Empanadas de carne
Empanadas de jamón y queso
Papas cheddar, panceta y verdeo
Papas 4 quesos
Buñuelos de acelga
Tiras de pollo crocante con salsa tártara

PLATO PRINCIPAL (A LAS BRASAS)
Achuras y entradas de parrilla: chorizo, morcilla, chinchulines, molleja y matambre de cerdo
Cortes principales: cordero patagónico, costillar de vaca y vacío
Guarniciones: ensalada mixta (lechuga, tomate y cebolla), ensalada de zanahoria y huevo, y papas rústicas al horno

POSTRES
Copa helada artesanal (dulce de leche granizado, crema americana, salsa de chocolate y frutos rojos)
Flan casero mixto con dulce de leche y crema
Brownie con helado

BEBIDAS INCLUIDAS & A CONSUMO
Sin alcohol libre: agua con y sin gas, línea Coca-Cola (Coca-Cola, Coca-Cola Zero, Sprite, Fanta y agua saborizada de pomelo)
Brindis: copa de espumante de la casa
Carta de bebidas a consumo (opcional): cerveza rubia en lata, Fernet con Coca, vino tinto Malbec Reserva y vino blanco Chardonnay',
    condiciones = coalesce(condiciones, param('eventos_condiciones'))
  where id = e.id;

  delete from evento_items where evento_id = e.id and gasto_id is null;
  insert into evento_items (evento_id, nombre, unidad, tipo, cantidad, costo_unit, precio_unit, orden) values
    (e.id, 'Recepción clásica de bienvenida', 'persona', 'persona', 37, 0, 22000, 1),
    (e.id, 'Plato principal (fuegos & parrilla criolla)', 'persona', 'persona', 37, 0, 65000, 2),
    (e.id, 'Servicio de bebidas sin alcohol + brindis', 'persona', 'persona', 37, 0, 30000, 3),
    (e.id, 'Postre artesanal', 'persona', 'persona', 37, 0, 10500, 4),
    (e.id, 'Cerveza artesanal tirada', 'u.', 'fijo', 74, 0, 10000, 5),
    (e.id, 'Vino tinto Malbec Reserva', 'u.', 'consumo', 24, 0, 20500, 6);
  raise notice 'Listo: presupuesto de $ 5.949.500 cargado en «OPSUR - QUIMIGUAY».';
end $$;

select e.nombre, e.fecha, e.invitados, sum(i.cantidad * i.precio_unit) as presupuesto
from eventos e join evento_items i on i.evento_id = e.id where e.nombre ilike '%opsur%' group by e.id;

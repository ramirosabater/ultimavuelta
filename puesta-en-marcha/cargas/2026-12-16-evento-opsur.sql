-- =====================================================================
-- Última Vuelta · Presupuesto OPSUR - QUIMIGUAY (16/12/2026) en el evento
--   Carga los conceptos del presupuesto ($ 5.949.500) como paquete del evento "OPSUR" que ya está creado.
--   Así el saldo cargado queda cubierto por el presupuesto, y lo que pidan de más en las mesas del evento
--   (latas, vino blanco, fernet, etc.) sale "se cobra aparte" al cobrar la mesa.
--   Los costos van en 0: si querés ver la ganancia, completalos en Eventos → Editar paquete.
--   Requiere la actualización 37 (paquete del evento). Se puede pegar más de una vez (no duplica).
-- =====================================================================
do $$
declare e eventos;
begin
  select * into e from eventos where nombre ilike '%opsur%' and estado = 'abierto' order by id desc limit 1;
  if not found then raise exception 'No encontré un evento abierto con "OPSUR" en el nombre. Crealo en Eventos y volvé a pegar esto.'; end if;
  if exists (select 1 from evento_items where evento_id = e.id) then
    raise notice 'El evento «%» ya tiene paquete cargado: no se toca.', e.nombre; return;
  end if;
  insert into evento_items (evento_id, nombre, unidad, cantidad, costo_unit, precio_unit) values
    (e.id, 'Recepción clásica de bienvenida', 'persona', 37, 0, 22000),
    (e.id, 'Plato principal (fuegos & parrilla criolla)', 'persona', 37, 0, 65000),
    (e.id, 'Bebidas sin alcohol + brindis', 'persona', 37, 0, 30000),
    (e.id, 'Postre artesanal', 'persona', 37, 0, 10500),
    (e.id, 'Cerveza artesanal tirada', 'u.', 74, 0, 10000),
    (e.id, 'Vino tinto Malbec Reserva', 'u.', 24, 0, 20500);
  update eventos set fecha = '2026-12-16',
         nota = coalesce(nullif(nota, ''), '37 invitados · Salón principal · horario a confirmar · celíacos y vegetarianos a confirmar')
   where id = e.id;
  raise notice 'Listo: presupuesto de $ 5.949.500 cargado en «%».', e.nombre;
end $$;

select e.nombre, e.fecha, sum(i.cantidad * i.precio_unit) as paquete
from eventos e join evento_items i on i.evento_id = e.id where e.nombre ilike '%opsur%' group by e.id;

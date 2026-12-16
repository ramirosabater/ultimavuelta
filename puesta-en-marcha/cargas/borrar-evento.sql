-- =====================================================================
-- Última Vuelta · Borrar un evento cargado por error o de prueba
--   Borra el evento, la plata cargada a su saldo (los tickets "Evento: …") y saca sus mesas.
--   No toca nada si alguna carga ya se facturó en ARCA (eso se anula con nota de crédito desde Caja),
--   ni si alguna mesa ya se cobró usando ese saldo (ahí avisa, para no dejar ventas mal).
--   Cambiá 'Cumple de prueba' por el nombre exacto del evento (como figura en Eventos) y tocá Run.
-- =====================================================================
do $$
declare v_nombre text := 'Cumple de prueba';   -- <<< el nombre del evento
        e eventos; n int;
begin
  select * into e from eventos where lower(trim(nombre)) = lower(trim(v_nombre));
  if not found then raise exception 'No encontré ningún evento llamado «%». Fijate el nombre en Eventos.', v_nombre; end if;
  if exists (select 1 from facturas f join tickets t on t.id = f.ticket_id where t.evento_id = e.id) then
    raise exception 'Alguna carga de «%» ya tiene factura: anulala con nota de crédito desde Caja.', e.nombre;
  end if;
  if exists (select 1 from tickets where evento_id = e.id and not es_deposito and evento_usado > 0) then
    raise exception 'Ya se cobraron mesas usando el saldo de «%»: avisame antes de borrarlo.', e.nombre;
  end if;
  update mesas set evento_id = null where evento_id = e.id;
  delete from tickets where evento_id = e.id and es_deposito;
  get diagnostics n = row_count;
  delete from eventos where id = e.id;
  raise notice 'Listo: borrado «%» y % carga(s) de saldo.', e.nombre, n;
end $$;

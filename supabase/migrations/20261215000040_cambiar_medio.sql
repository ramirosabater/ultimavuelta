-- =====================================================================
-- Última Vuelta · Cambiar el medio de pago de un cobro
--   Si se cargó mal (ej.: puso Débito y el débito no pasó, pagaron en efectivo), se corrige desde Caja.
--   Cambia el medio de todo el ticket (cobro + propina). La caja y "Facturas pendientes" se actualizan solas.
--   No se puede pasar de/a Cuenta corriente (eso mueve la cuenta del cliente).
--   Con la caja de ese día ya cerrada, solo el dueño (cambia lo que debía haber en el cierre).
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor (una vez; se puede volver a pegar).
-- =====================================================================

create or replace function cambiar_medio_ticket(p_ticket bigint, p_medio text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare t tickets; v_antes text; v_monto numeric;
begin
  perform exigir(es_gestion(), 'El medio de pago lo cambian los dueños o el encargado.');
  select * into t from tickets where id = p_ticket for update;
  perform exigir(found, 'Ese ticket no existe.');
  perform exigir(exists (select 1 from medios_pago where nombre = p_medio and activo), 'Elegí un medio de pago.');
  perform exigir(p_medio <> 'Cuenta corriente', 'Para pasarlo a cuenta corriente, anulalo y volvé a cobrar la mesa a cuenta.');
  perform exigir(not exists (select 1 from ticket_pagos where ticket_id = t.id and medio = 'Cuenta corriente'),
                 'Este cobro tiene una parte a cuenta corriente: no se puede cambiar desde acá.');
  perform exigir(es_admin() or not exists (select 1 from jornadas where fecha = t.jornada and cerrada_en is not null),
                 'La caja de ese día ya está cerrada: solo el dueño puede cambiar el medio de pago.');
  select string_agg(medio || ' ' || plata_txt(monto), ' + ' order by monto desc), sum(monto) into v_antes, v_monto from ticket_pagos where ticket_id = t.id;
  v_monto := coalesce(v_monto, t.total + coalesce(t.propina, 0));
  delete from ticket_pagos where ticket_id = t.id;
  if v_monto > 0 then insert into ticket_pagos (ticket_id, medio, monto) values (t.id, p_medio, v_monto); end if;
  update tickets set medio = p_medio where id = t.id;
  perform anotar('Caja', 'evento', 'tickets', t.id::text, format('Cambió el medio de pago del ticket %s: %s → %s', t.id, coalesce(v_antes, t.medio), p_medio));
  return jsonb_build_object('id', t.id, 'antes', v_antes, 'medio', p_medio, 'monto', v_monto);
end $$;
revoke execute on function cambiar_medio_ticket(bigint, text) from public, anon;
grant execute on function cambiar_medio_ticket(bigint, text) to authenticated;

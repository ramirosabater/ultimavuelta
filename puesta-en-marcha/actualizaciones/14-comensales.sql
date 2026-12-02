-- =====================================================================
-- Última Vuelta · Cambiar los comensales de una mesa abierta
--   · Al juntar mesas se carga cuántos son en total.
--   · En cualquier mesa abierta se pueden corregir los comensales.
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor.
--   Se puede pegar más de una vez.
-- =====================================================================

create or replace function cambiar_comensales(p_mesa bigint, p_comensales int) returns void
language plpgsql security definer set search_path = public as $$
declare m mesas;
begin
  perform exigir(es_salon(), 'Tu usuario no puede cambiar mesas.');
  perform exigir(p_comensales is null or p_comensales between 0 and 200, 'Revisá la cantidad de comensales.');
  select * into m from mesas where id = mesa_principal(p_mesa) for update;
  perform exigir(found, 'La mesa no existe.');
  perform exigir(m.estado <> 'libre', format('La mesa %s no está abierta.', m.numero));
  update mesas set comensales = nullif(p_comensales, 0) where id = m.id;
end $$;
grant execute on function cambiar_comensales(bigint, int) to authenticated;

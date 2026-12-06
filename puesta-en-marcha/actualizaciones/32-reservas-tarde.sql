-- =====================================================================
-- Última Vuelta · Reservas: "Completo" solo cuando de verdad está lleno
--   Los horarios que ya no se pueden reservar por la página (faltan menos de las horas mínimas)
--   salían "Completo" aunque no hubiera nadie anotado. Ahora vienen marcados "tarde" y la página
--   dice "Ya no por acá" e invita a escribir por WhatsApp.
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor (una vez; se puede volver a pegar).
-- =====================================================================

create or replace function reservas_disponibles(p_fecha date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_cupo int := coalesce(nullif(param('reservas_cupo'), '')::int, 30);
        v_min interval := make_interval(hours => coalesce(nullif(param('reservas_min_horas'), '')::int, 2));
begin
  if p_fecha is null or p_fecha < jornada_actual() or p_fecha > jornada_actual() + coalesce(nullif(param('reservas_dias'), '')::int, 30)
     or dia_cerrado(p_fecha) then return '[]'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('hora', to_char(h, 'HH24:MI'),
            'tarde', reserva_momento(p_fecha, h) < now() + v_min,
            'libres', case when reserva_momento(p_fecha, h) < now() + v_min then 0 else greatest(v_cupo - reservados(p_fecha, h), 0) end) order by o), '[]')
          from unnest(horarios_reserva()) with ordinality as x(h, o));
end $$;

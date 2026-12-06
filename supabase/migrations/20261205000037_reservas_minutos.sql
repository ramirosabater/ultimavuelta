-- =====================================================================
-- Última Vuelta · Reservas: anticipación en minutos
--   Antes había que reservar por la página con 2 horas de anticipación (a las 21:30 no se podía para las 23).
--   Ahora se cuenta en minutos y arranca en 30: a las 21:30 se puede reservar para las 22:00 en adelante.
--   Se cambia en Configuración → Reservas → "Hasta cuántos minutos antes".
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor (una vez; se puede volver a pegar).
-- =====================================================================

insert into parametros (clave, valor, descripcion)
values ('reservas_min_minutos', '30', 'Hasta cuántos minutos antes del horario se puede reservar por la página')
on conflict (clave) do nothing;

create or replace function reserva_anticipacion() returns interval
language sql stable set search_path = public as $$
  select make_interval(mins => greatest(0, coalesce(nullif(regexp_replace(param('reservas_min_minutos', ''), '[^0-9]', '', 'g'), '')::int, 30)))
$$;

create or replace function reservas_disponibles(p_fecha date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_cupo int := coalesce(nullif(param('reservas_cupo'), '')::int, 30);
        v_min interval := reserva_anticipacion();
begin
  if p_fecha is null or p_fecha < jornada_actual() or p_fecha > jornada_actual() + coalesce(nullif(param('reservas_dias'), '')::int, 30)
     or dia_cerrado(p_fecha) then return '[]'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('hora', to_char(h, 'HH24:MI'),
            'tarde', reserva_momento(p_fecha, h) < now() + v_min,
            'libres', case when reserva_momento(p_fecha, h) < now() + v_min then 0 else greatest(v_cupo - reservados(p_fecha, h), 0) end) order by o), '[]')
          from unnest(horarios_reserva()) with ordinality as x(h, o));
end $$;


create or replace function pedir_reserva(p_nombre text, p_telefono text, p_personas int, p_fecha date, p_hora text, p_nota text default null)
returns text language plpgsql security definer set search_path = public as $$
declare v_tel text := regexp_replace(coalesce(p_telefono, ''), '[^0-9]', '', 'g');
        v_hora time; v_max int := coalesce(nullif(param('reservas_max'), '')::int, 10);
        v_cupo int := coalesce(nullif(param('reservas_cupo'), '')::int, 30); v_cod text;
        v_llamar text := case when param('reservas_telefono', '') <> '' then ' Escribinos al ' || param('reservas_telefono') || '.' else '' end;
begin
  perform exigir(param('reservas_activas', 'si') = 'si', 'Por ahora no tomamos reservas por acá.' || v_llamar);
  perform exigir(length(trim(coalesce(p_nombre, ''))) between 2 and 60, 'Poné tu nombre.');
  perform exigir(length(v_tel) between 8 and 15, 'Revisá el teléfono: con código de área, sin el 0 ni el 15 (por ejemplo 2974123456).');
  perform exigir(p_personas between 1 and v_max, format('Para más de %s personas, escribinos y lo armamos.%s', v_max, v_llamar));
  perform exigir(length(coalesce(p_nota, '')) <= 200, 'La aclaración es muy larga.');
  perform exigir(p_fecha between jornada_actual() and jornada_actual() + coalesce(nullif(param('reservas_dias'), '')::int, 30), 'Elegí otra fecha.');
  perform exigir(not dia_cerrado(p_fecha), 'Ese día no abrimos.');
  begin v_hora := p_hora::time; exception when others then v_hora := null; end;
  perform exigir(v_hora = any (horarios_reserva()), 'Elegí uno de los horarios.');
  perform exigir(reserva_momento(p_fecha, v_hora) >= now() + reserva_anticipacion(),
                 'Ese horario ya no se puede reservar por acá.' || v_llamar);
  -- Una reserva por teléfono y por noche, y freno a pedidos en masa
  perform exigir(not exists (select 1 from reservas where telefono = v_tel and fecha = p_fecha and estado in ('pendiente', 'confirmada')),
                 'Ya tenés una reserva para esa noche. Si querés cambiarla, cancelala desde su link y hacé otra.');
  perform exigir((select count(*) from reservas where telefono = v_tel and estado in ('pendiente', 'confirmada') and fecha >= jornada_actual()) < 3,
                 'Ya tenés varias reservas hechas.' || v_llamar);
  perform exigir((select count(*) from reservas where origen = 'web' and creado > now() - interval '10 minutes') < 20,
                 'Estamos recibiendo muchas reservas. Probá de nuevo en unos minutos.');
  -- Que dos personas no se queden con el último lugar a la vez
  perform pg_advisory_xact_lock(hashtext('reserva ' || p_fecha || ' ' || v_hora));
  perform exigir(reservados(p_fecha, v_hora) + p_personas <= v_cupo,
                 'No quedan lugares para ese horario. Probá con otro.' || v_llamar);
  insert into reservas (nombre, telefono, personas, fecha, hora, nota, origen)
  values (trim(p_nombre), v_tel, p_personas, p_fecha, v_hora, nullif(trim(coalesce(p_nota, '')), ''), 'web')
  returning codigo into v_cod;
  return v_cod;
end $$;

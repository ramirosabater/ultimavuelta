-- =====================================================================
-- Última Vuelta · Compras de bebidas que se venden por unidad
--   En una compra, además de artículos, se pueden cargar bebidas de la carta (latas, botellas, porrones):
--   suman directo a lo que se vende (productos.stock). Si la bebida no se contaba por unidad, empieza a contarse.
--   Anular la compra también las descuenta.
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor (una vez; se puede volver a pegar).
-- =====================================================================

create or replace function registrar_compra(p_items jsonb, p_proveedor bigint default null, p_numero text default null,
                                            p_fecha date default null, p_pago text default 'pendiente',
                                            p_proveedor_nuevo text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_prov bigint := p_proveedor; v_fecha date := coalesce(p_fecha, hoy_local()); v_c bigint; v_tot numeric := 0;
  x jsonb; i insumos; pr productos; v_cant numeric; v_monto numeric; v_cu numeric; v_plazo int; v_nombre text; v_n int := 0; v_cuenta bigint;
begin
  perform exigir(es_gestion(), 'Solo dueños y encargados cargan compras.');
  perform exigir(jsonb_typeof(p_items) = 'array' and jsonb_array_length(p_items) between 1 and 80, 'La compra no tiene artículos.');
  if v_prov is null and length(trim(coalesce(p_proveedor_nuevo, ''))) > 0 then
    insert into proveedores (nombre) values (trim(p_proveedor_nuevo))
    on conflict (nombre) do update set nombre = excluded.nombre returning id into v_prov;
  end if;
  if p_pago is not null and p_pago <> 'pendiente' then
    v_cuenta := p_pago::bigint;
    perform exigir(exists (select 1 from cuentas where id = v_cuenta), 'La cuenta no existe.');
  end if;

  insert into compras (proveedor_id, numero, fecha, usuario_id) values (v_prov, nullif(trim(p_numero), ''), v_fecha, auth.uid()) returning id into v_c;
  for x in select * from jsonb_array_elements(p_items) loop
    v_cant := (x->>'cantidad')::numeric; v_monto := coalesce(nullif(x->>'total', '')::numeric, 0);
    if nullif(x->>'producto_id', '') is not null then
      -- Bebida de la carta que se vende por unidad: suma a lo que se vende
      select * into pr from productos where id = (x->>'producto_id')::bigint for update;
      perform exigir(found, 'Una de las bebidas no existe.');
      perform exigir(v_cant > 0 and v_cant = trunc(v_cant) and v_monto >= 0, format('Revisá cantidad (en unidades enteras) y precio de %s.', pr.nombre));
      v_cu := case when v_monto > 0 then v_monto / v_cant else 0 end;
      insert into movimientos_stock (producto_id, tipo, cantidad, costo_unit, jornada, compra_id, usuario_id, nota)
      values (pr.id, 'compra', v_cant, round(v_cu, 4), jornada_actual(), v_c, auth.uid(),
              case when not pr.controla_stock then 'Empieza a contarse por unidad' end);
      update productos set stock = case when controla_stock then stock else 0 end + v_cant, controla_stock = true where id = pr.id;
      v_tot := v_tot + v_monto;
      v_n := v_n + 1; v_nombre := pr.nombre;
      continue;
    end if;
    select * into i from insumos where id = (x->>'insumo_id')::bigint for update;
    perform exigir(found, 'Uno de los artículos no existe.');
    perform exigir(v_cant > 0 and v_monto >= 0, format('Revisá cantidad y precio de %s.', i.nombre));
    v_cu := case when v_monto > 0 then v_monto / v_cant else i.costo end;
    insert into movimientos_stock (insumo_id, tipo, cantidad, costo_unit, jornada, compra_id, usuario_id)
    values (i.id, 'compra', v_cant, round(v_cu, 4), jornada_actual(), v_c, auth.uid());
    update insumos set cantidad = cantidad + v_cant, costo = round(v_cu, 4),
      vence = coalesce(nullif(x->>'vence', '')::date, case when cantidad <= 0 then null else vence end),
      proveedor_id = coalesce(proveedor_id, v_prov)
    where id = i.id;
    v_tot := v_tot + case when v_monto > 0 then v_monto else v_cant * i.costo end;
    v_n := v_n + 1; v_nombre := i.nombre;
  end loop;
  update compras set total = round(v_tot, 2) where id = v_c;

  if v_tot > 0 then
    select plazo_dias into v_plazo from proveedores where id = v_prov;
    insert into gastos (fecha, concepto, categoria, monto, proveedor_id, estado, cuenta_id, pagado_el, vence, origen, compra_id, usuario_id)
    values (v_fecha,
            case when nullif(trim(p_numero), '') is not null then 'Factura ' || trim(p_numero)
                 when v_n = 1 then 'Compra: ' || v_nombre else format('Compra de %s artículos', v_n) end,
            'Mercadería', round(v_tot, 2), v_prov,
            case when v_cuenta is null then 'pendiente' else 'pagado' end, v_cuenta,
            case when v_cuenta is null then null else v_fecha end,
            case when v_cuenta is null then v_fecha + coalesce(v_plazo, 0) end, 'compra', v_c, auth.uid());
  end if;
  return jsonb_build_object('compra', v_c, 'total', round(v_tot, 2), 'articulos', v_n, 'proveedor', v_prov);
end $$;

create or replace function anular_compra(p_compra bigint) returns jsonb
language plpgsql security definer set search_path = public as $$
declare m record; v_prev numeric; v_n int := 0; v_total numeric;
begin
  perform exigir(es_gestion(), 'Solo dueños y encargados anulan compras.');
  select total into v_total from compras where id = p_compra for update;
  perform exigir(found, 'No encontramos esa compra.');
  for m in select ms.id, ms.insumo_id, ms.cantidad, ms.costo_unit, ms.hora, i.costo
           from movimientos_stock ms join insumos i on i.id = ms.insumo_id
           where ms.compra_id = p_compra and ms.tipo = 'compra' for update of i loop
    -- El costo que tenía antes de esta compra (la compra anterior de ese artículo)
    select costo_unit into v_prev from movimientos_stock
     where insumo_id = m.insumo_id and tipo = 'compra' and costo_unit > 0 and id <> m.id
       and (compra_id is distinct from p_compra) and (hora, id) < (m.hora, m.id)
     order by hora desc, id desc limit 1;
    update insumos set cantidad = cantidad - m.cantidad,
                       costo = case when v_prev is not null and costo = m.costo_unit then v_prev else costo end
     where id = m.insumo_id;
    v_n := v_n + 1;
  end loop;
  -- Las bebidas por unidad que había sumado
  for m in select producto_id, sum(cantidad) as cantidad, coalesce(bool_or(nota = 'Empieza a contarse por unidad'), false) as activo_control
           from movimientos_stock
           where compra_id = p_compra and tipo = 'compra' and producto_id is not null group by producto_id loop
    -- Si esta compra fue la que hizo que se cuente por unidad y no queda nada, vuelve a como estaba (si no, quedaría "Agotado")
    update productos set stock = stock - m.cantidad,
                         controla_stock = not (m.activo_control and stock - m.cantidad <= 0) and controla_stock
     where id = m.producto_id;
    v_n := v_n + 1;
  end loop;
  delete from movimientos_stock where compra_id = p_compra;
  delete from gastos where compra_id = p_compra and origen = 'compra';
  delete from compras where id = p_compra;
  return jsonb_build_object('articulos', v_n, 'total', v_total);
end $$;

revoke execute on function anular_compra(bigint) from public, anon;
grant execute on function anular_compra(bigint) to authenticated, service_role;

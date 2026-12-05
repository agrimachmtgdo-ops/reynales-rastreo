-- Reversión de 20270515000100_castigos_santa_cruz.sql (castigos con la tabla local de Santa Cruz).
-- Vuelve a la tabla de rangos por humedad e impurezas. Las recepciones rechazadas no tienen
-- lote ni tocaron el inventario: se borran, porque el esquema anterior no conoce ese estado.
-- Los productos con castigos quedan sin tabla (descuento por la fórmula de siempre) hasta
-- que se carguen rangos. Las versiones guardadas se conservan.

drop function if exists public.problemas_recepcion(uuid);
drop function if exists public.autoriza_recepcion(uuid);
drop function if exists public.autorizan_recepcion();
drop function if exists public.grado_recepcion(uuid, jsonb);
drop function if exists public.valores_recepcion(public.recepciones_planta);
drop function if exists public.castigo_rubro(jsonb, numeric);

delete from public.recepciones_planta where estado = 'rechazada';

alter table public.recepciones_planta drop constraint if exists recepciones_planta_rechazada_datos;
alter table public.recepciones_planta drop constraint if exists recepciones_planta_decision_datos;
alter table public.recepciones_planta drop constraint if exists recepciones_planta_estado_check;
alter table public.recepciones_planta add constraint recepciones_planta_estado_check check (estado in ('en_planta', 'cerrada'));
alter table public.recepciones_planta
  drop column inmaduro_pct,
  drop column partido_pct,
  drop column calor_pct,
  drop column otros_colores_pct,
  drop column enfermedades_pct,
  drop column olor,
  drop column insectos_vivos,
  drop column grado,
  drop column castigos,
  drop column problemas,
  drop column decision,
  drop column decision_autoriza,
  drop column decision_motivo;

drop table if exists public.castigos_recepcion;

-- foto_descuentos de 20270407000100.
create or replace function public.foto_descuentos(p_producto uuid)
returns jsonb language sql stable security definer
set search_path = public as $$
  select jsonb_build_object(
    'humedad_tope', p.recepcion_humedad_tope,
    'impurezas_tope', p.recepcion_impurezas_tope,
    'humedad', coalesce((select jsonb_agg(jsonb_build_object('desde', d.desde, 'pct', d.descuento_pct) order by d.desde)
                           from public.descuentos_recepcion d where d.producto_id = p.id and d.factor = 'humedad'), '[]'),
    'impurezas', coalesce((select jsonb_agg(jsonb_build_object('desde', d.desde, 'pct', d.descuento_pct) order by d.desde)
                             from public.descuentos_recepcion d where d.producto_id = p.id and d.factor = 'impurezas'), '[]'),
    'lineas', coalesce((select jsonb_agg(l.linea_id order by l.linea_id) from public.lineas_materia_prima l where l.producto_id = p.id), '[]'))
  from public.productos p where p.id = p_producto
$$;
revoke execute on function public.foto_descuentos(uuid) from public, anon, authenticated;

-- guardar_descuentos_recepcion de 20270407000100.
create or replace function public.guardar_descuentos_recepcion(p_producto uuid, p_datos jsonb)
returns void language plpgsql security definer
set search_path = public as $$
declare
  p record;
  f text;
  r jsonb;
  v_desde numeric;
  v_pct numeric;
  v_ant numeric;
  v_ht numeric := nullif(p_datos ->> 'humedad_tope', '')::numeric;
  v_it numeric := nullif(p_datos ->> 'impurezas_tope', '')::numeric;
begin
  if not public.puede_editar_planta() then
    raise exception 'Solo el administrador, gerencia o producción editan los catálogos de planta.' using errcode = '42501';
  end if;
  select * into p from public.productos where id = p_producto for update;
  if not found or p.tipo_material not in ('materia_prima', 'aditivo') then
    raise exception 'Ese producto no es materia prima ni aditivo.';
  end if;
  if p_datos is null or jsonb_typeof(p_datos) <> 'object' then
    raise exception 'Faltan los datos.';
  end if;
  if v_ht is not null and (v_ht < 5 or v_ht > 30) then
    raise exception 'El tope de humedad debe estar entre 5 y 30 %%.';
  end if;
  if v_it is not null and (v_it < 0 or v_it > 20) then
    raise exception 'El tope de impurezas debe estar entre 0 y 20 %%.';
  end if;

  delete from public.descuentos_recepcion where producto_id = p_producto;
  foreach f in array array['humedad', 'impurezas'] loop
    if jsonb_typeof(coalesce(p_datos -> f, '[]')) <> 'array' then
      raise exception 'Rangos de % no válidos.', f;
    end if;
    if jsonb_array_length(coalesce(p_datos -> f, '[]')) > 20 then
      raise exception 'Máximo 20 rangos de %.', f;
    end if;
    v_ant := null;
    for r in select value from jsonb_array_elements(coalesce(p_datos -> f, '[]')) loop
      v_desde := nullif(r ->> 'desde', '')::numeric;
      v_pct := nullif(r ->> 'pct', '')::numeric;
      if v_desde is null or v_pct is null then
        raise exception 'Cada rango de % necesita «desde» y «descuento».', f;
      end if;
      if v_desde < 0 or v_desde > (case f when 'humedad' then 30 else 20 end) then
        raise exception 'El «desde» de % debe estar entre 0 y % %%.', f, case f when 'humedad' then 30 else 20 end;
      end if;
      if v_pct < 0 or v_pct > 100 then
        raise exception 'El descuento debe estar entre 0 y 100 %%.';
      end if;
      if v_ant is not null and v_desde <= v_ant then
        raise exception 'Los rangos de % deben ir de menor a mayor y sin repetirse.', f;
      end if;
      v_ant := v_desde;
      insert into public.descuentos_recepcion (producto_id, factor, desde, descuento_pct)
      values (p_producto, f, round(v_desde, 1), round(v_pct, 2));
    end loop;
  end loop;

  update public.productos set recepcion_humedad_tope = v_ht, recepcion_impurezas_tope = v_it where id = p_producto;

  delete from public.lineas_materia_prima where producto_id = p_producto;
  insert into public.lineas_materia_prima (linea_id, producto_id)
  select distinct l.id, p_producto
    from jsonb_array_elements_text(coalesce(p_datos -> 'lineas', '[]')) x
    join public.lineas_planta l on l.id = x::uuid;

  -- Nueva versión (el producto está bloqueado: no hay dos con el mismo número).
  insert into public.descuentos_recepcion_versiones (producto_id, version, datos)
  values (p_producto,
          coalesce((select max(version) from public.descuentos_recepcion_versiones where producto_id = p_producto), 0) + 1,
          public.foto_descuentos(p_producto));
end $$;
revoke execute on function public.guardar_descuentos_recepcion(uuid, jsonb) from public, anon;
grant execute on function public.guardar_descuentos_recepcion(uuid, jsonb) to authenticated;

-- registrar_entrada_recepcion de 20270408000100.
create or replace function public.registrar_entrada_recepcion(p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_uid uuid := nullif(p_datos ->> 'uid', '')::uuid;
  v_tipo text := coalesce(nullif(p_datos ->> 'tipo', ''), 'soya');
  v_proveedor uuid := nullif(p_datos ->> 'proveedor_id', '')::uuid;
  v_producto uuid := nullif(p_datos ->> 'producto_id', '')::uuid;
  v_silo uuid := nullif(p_datos ->> 'silo_id', '')::uuid;
  v_placa text := upper(btrim(coalesce(p_datos ->> 'placa', '')));
  v_guia text := nullif(btrim(p_datos ->> 'guia'), '');
  v_ticket text := nullif(btrim(p_datos ->> 'ticket'), '');
  v_bruto numeric := round((p_datos ->> 'bruto_kg')::numeric, 1);
  v_humedad numeric := round((p_datos ->> 'humedad_pct')::numeric, 1);
  v_impurezas numeric := round(nullif(p_datos ->> 'impurezas_pct', '')::numeric, 1);
  v_hb numeric := coalesce((select valor::text::numeric from public.configuracion where clave = 'recepcion_humedad_base'), 13);
  v_ib numeric := coalesce((select valor::text::numeric from public.configuracion where clave = 'recepcion_impurezas_base'), 1);
  v_bruto_min numeric := case v_tipo when 'soya' then 1000 else 100 end;
  v_hum_min numeric := case v_tipo when 'soya' then 5 else 2 end;
  v_motivo text;
  v_previa uuid;
  p public.productos;
  s public.silos;
  v_id uuid;
begin
  if not public.puede_registrar_recepcion() then
    raise exception 'Solo producción, almacén o el administrador registran recepciones.' using errcode = '42501';
  end if;
  if v_uid is not null then
    perform pg_advisory_xact_lock(hashtext('recepcion:' || v_uid::text));
    select id into v_previa from public.recepciones_planta where uid = v_uid;
    if v_previa is not null then return v_previa; end if;
  end if;
  if v_tipo not in ('soya', 'aditivo') then
    raise exception 'Tipo de recepción no válido.';
  end if;
  if not exists (select 1 from public.proveedores pr
                   join public.proveedores_tipos pt on pt.proveedor_id = pr.id
                   join public.tipos_proveedor tp on tp.id = pt.tipo_id
                  where pr.id = v_proveedor and pr.activo and tp.activo and tp.recepcion = v_tipo) then
    raise exception '%', case v_tipo when 'soya' then 'Elija un proveedor activo de soya en grano.'
                                     else 'Elija un proveedor activo de aditivos.' end;
  end if;
  select * into p from public.productos where id = v_producto;
  if p.id is null or not p.activo or p.tipo_material <> (case v_tipo when 'soya' then 'materia_prima' else 'aditivo' end) then
    raise exception '%', case v_tipo when 'soya' then 'Elija el tipo de soya.' else 'Elija el tipo de aditivo.' end;
  end if;
  if length(v_placa) < 3 or length(v_placa) > 15 then
    raise exception 'Escriba la placa del camión.';
  end if;
  if v_guia is null or length(v_guia) > 30 then
    raise exception 'Escriba el número de guía (hasta 30 caracteres).';
  end if;
  if v_ticket is null or length(v_ticket) > 30 then
    raise exception 'Escriba el número de ticket de la balanza (hasta 30 caracteres).';
  end if;
  perform pg_advisory_xact_lock(hashtext('placa_en_planta:' || v_placa));
  if exists (select 1 from public.recepciones_planta where placa = v_placa and estado = 'en_planta' and anulada_en is null) then
    raise exception 'El camión % ya está en planta esperando la tara. Registre su salida antes de otra entrada.', v_placa;
  end if;
  select * into s from public.silos where id = v_silo for update;
  if s.id is null or not s.activo then
    raise exception 'Elija un silo activo.';
  end if;
  v_motivo := public.silo_rechaza_producto(s, p, v_tipo = 'aditivo');
  if v_motivo is not null then raise exception '%', v_motivo; end if;
  -- Un aditivo en cuarentena tampoco comparte silo granel con otro camión que todavía está en planta.
  if v_tipo = 'aditivo' and s.tipo <> 'almacen'
     and exists (select 1 from public.recepciones_planta where silo_id = s.id and estado = 'en_planta' and anulada_en is null) then
    raise exception 'El silo % ya espera la descarga de otro camión: un aditivo en cuarentena va a un silo vacío o a un almacén de sacos.', s.codigo;
  end if;
  if v_bruto is null or v_bruto < v_bruto_min or v_bruto > 60000 then
    raise exception 'El peso bruto debe estar entre % y 60.000 kg.', case v_tipo when 'soya' then '1.000' else '100' end;
  end if;
  if v_humedad is null or v_humedad < v_hum_min or v_humedad > 30 then
    raise exception 'La humedad debe estar entre % y 30 %%.', v_hum_min;
  end if;
  if v_tipo = 'soya' and v_impurezas is null then
    raise exception 'Escriba las impurezas.';
  end if;
  if v_impurezas is not null and (v_impurezas < 0 or v_impurezas > 20) then
    raise exception 'Las impurezas deben estar entre 0 y 20 %%.';
  end if;

  insert into public.recepciones_planta (uid, tipo, estado, fecha, entrada_en, proveedor_id, producto_id, guia, placa, chofer,
         ticket_entrada, bruto_kg, tara_kg, humedad_pct, impurezas_pct, danado_pct, humedad_base, impurezas_base,
         descuento_kg, silo_id, lote_id, observaciones)
  values (v_uid, v_tipo, 'en_planta', now(), now(), v_proveedor, v_producto, v_guia, v_placa, nullif(btrim(p_datos ->> 'chofer'), ''),
          v_ticket, v_bruto, null, v_humedad, v_impurezas, round(nullif(p_datos ->> 'danado_pct', '')::numeric, 1), v_hb, v_ib,
          0, v_silo, null, nullif(btrim(p_datos ->> 'observaciones'), ''))
  returning id into v_id;
  return v_id;
end $$;
revoke execute on function public.registrar_entrada_recepcion(jsonb) from public, anon;
grant execute on function public.registrar_entrada_recepcion(jsonb) to authenticated;

-- registrar_salida_recepcion de 20270408000100.
create or replace function public.registrar_salida_recepcion(p_id uuid, p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  r public.recepciones_planta;
  p public.productos;
  s public.silos;
  v_tara numeric := round(nullif(p_datos ->> 'tara_kg', '')::numeric, 1);
  v_ticket text := nullif(btrim(p_datos ->> 'ticket'), '');
  v_confirmar boolean := coalesce((p_datos ->> 'confirmar_alertas')::boolean, false);
  v_dia date := (now() at time zone 'America/La_Paz')::date;
  v_alertas jsonb;
  v_motivo text;
  v_codigo text;
  v_version uuid;
  v_lote uuid;
  v_neto numeric;
  v_dh numeric;
  v_di numeric;
  v_kg_h numeric;
  v_kg_i numeric;
begin
  if not public.puede_registrar_recepcion() then
    raise exception 'Solo producción, almacén o el administrador registran recepciones.' using errcode = '42501';
  end if;
  select * into r from public.recepciones_planta where id = p_id for update;
  if r.id is null then raise exception 'La recepción ya no existe.'; end if;
  if r.anulada_en is not null then raise exception 'La recepción está anulada.'; end if;
  -- Envío repetido: ya está cerrada, se devuelve tal cual.
  if r.estado = 'cerrada' then return r.id; end if;
  if v_tara is null or v_tara <= 0 or v_tara >= r.bruto_kg then
    raise exception 'La tara debe ser mayor que cero y menor que el bruto (% kg).', replace(to_char(r.bruto_kg, 'FM999G999G990'), ',', '.');
  end if;
  if v_ticket is null or length(v_ticket) > 30 then
    raise exception 'Escriba el número de ticket de la balanza (hasta 30 caracteres).';
  end if;
  select * into p from public.productos where id = r.producto_id;
  select * into s from public.silos where id = r.silo_id for update;
  if s.id is null or not s.activo then
    raise exception 'El silo de la entrada ya no está activo. Anule la entrada y regístrela con otro silo.';
  end if;
  v_motivo := public.silo_rechaza_producto(s, p, r.tipo = 'aditivo');
  if v_motivo is not null then raise exception '%', v_motivo; end if;

  v_alertas := public.alertas_salida_recepcion(r.id, v_tara);
  if jsonb_array_length(v_alertas) > 0 and not v_confirmar then
    raise exception 'Revise y confirme las alertas antes de cerrar: %',
      (select string_agg(a ->> 'texto', ' ') from jsonb_array_elements(v_alertas) a);
  end if;

  v_neto := r.bruto_kg - v_tara;
  v_dh := public.descuento_tabla(r.producto_id, 'humedad', r.humedad_pct);
  v_di := public.descuento_tabla(r.producto_id, 'impurezas', r.impurezas_pct);
  v_kg_h := case when v_dh is not null then v_neto * v_dh / 100
                 when r.tipo = 'soya' and r.humedad_pct > r.humedad_base then v_neto * (r.humedad_pct - r.humedad_base) / (100 - r.humedad_base)
                 else 0 end;
  v_kg_i := case when v_di is not null then v_neto * v_di / 100
                 when r.tipo = 'soya' and r.impurezas_pct > r.impurezas_base then v_neto * (r.impurezas_pct - r.impurezas_base) / 100
                 else 0 end;
  select id into v_version from public.descuentos_recepcion_versiones
   where producto_id = r.producto_id order by version desc limit 1;

  perform pg_advisory_xact_lock(hashtext('lote_recepcion:' || v_dia::text));
  v_codigo := public.sugerir_codigo_recepcion(r.producto_id, v_dia);
  insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen,
                                       kg_producidos, clase, silo_id, observaciones)
  values (r.producto_id, v_codigo, v_dia, 'granel', case r.tipo when 'soya' then 'liberado' else 'en_analisis' end, 'recepcion',
          v_neto, case r.tipo when 'soya' then 'materia_prima' else 'aditivo' end, r.silo_id, r.observaciones)
  returning id into v_lote;
  insert into public.movimientos_lote (lote_id, tipo, kg) values (v_lote, 'recepcion', v_neto);

  update public.recepciones_planta
     set estado = 'cerrada', tara_kg = v_tara, ticket_salida = v_ticket, salida_en = now(), salida_por = auth.uid(),
         alertas_salida = v_alertas, lote_id = v_lote,
         descuento_kg = least(round(v_kg_h + v_kg_i, 1), v_neto), descuento_humedad_pct = v_dh, descuento_impurezas_pct = v_di,
         descuentos_version_id = v_version
   where id = r.id;
  return r.id;
end $$;
revoke execute on function public.registrar_salida_recepcion(uuid, jsonb) from public, anon;
grant execute on function public.registrar_salida_recepcion(uuid, jsonb) to authenticated;

-- anular_recepcion de 20270408000100.
create or replace function public.anular_recepcion(p_id uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  r record;
  l record;
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('gerencia')) then
    raise exception 'Solo el administrador o gerencia anulan recepciones.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_motivo)), 0) < 3 then
    raise exception 'Escriba el motivo de la anulación.';
  end if;
  select * into r from public.recepciones_planta where id = p_id for update;
  if not found then raise exception 'La recepción ya no existe.'; end if;
  if r.anulada_en is not null then raise exception 'La recepción ya está anulada.'; end if;
  if r.estado = 'en_planta' then
    update public.recepciones_planta
       set anulada_en = now(), anulada_por = auth.uid(), motivo_anulacion = btrim(p_motivo)
     where id = p_id;
    return;
  end if;
  select * into l from public.lotes_producidos where id = r.lote_id for update;
  if l.estado = 'rechazado' then
    raise exception 'El aditivo % ya está rechazado: su saldo quedó en 0 y no hace falta anular.', l.codigo;
  end if;
  if l.saldo_kg <> r.neto_kg
     or exists (select 1 from public.movimientos_lote where lote_id = r.lote_id and tipo <> 'recepcion') then
    raise exception 'El lote % ya tuvo movimientos (consumo o ajuste): corríjalo con un ajuste en lugar de anular.', l.codigo;
  end if;
  insert into public.movimientos_lote (lote_id, tipo, kg, motivo)
  values (r.lote_id, 'anulacion', -r.neto_kg, 'Recepción anulada: ' || btrim(p_motivo));
  update public.recepciones_planta
     set anulada_en = now(), anulada_por = auth.uid(), motivo_anulacion = btrim(p_motivo)
   where id = p_id;
end $$;

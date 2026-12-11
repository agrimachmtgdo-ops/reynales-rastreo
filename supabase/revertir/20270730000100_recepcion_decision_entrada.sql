-- Revierte 20270730000100_recepcion_decision_entrada: la decisión vuelve a tomarse en la 2ª pesada.
-- Se detiene si hay camiones rechazados en la entrada (sin silo), porque el silo vuelve a ser obligatorio.
-- Los camiones en planta que ya tenían decisión de la entrada la conservan en sus columnas; la salida
-- anterior la vuelve a pedir. Se borra el historial de decisiones (tabla recepciones_decisiones).
do $$ begin
  if exists (select 1 from public.recepciones_planta where silo_id is null) then
    raise exception 'Hay camiones rechazados en la entrada sin silo: la reversión se detiene (el silo vuelve a ser obligatorio).';
  end if;
end $$;

drop function if exists public.cambiar_decision_recepcion(uuid, text, text);

CREATE OR REPLACE FUNCTION public.registrar_entrada_recepcion(p_datos jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
  v_olor text := coalesce(nullif(p_datos ->> 'olor', ''), case when coalesce(nullif(p_datos ->> 'tipo', ''), 'soya') = 'soya' then 'normal' end);
  v_insectos boolean := coalesce(nullif(p_datos ->> 'insectos_vivos', '')::boolean,
                                 case when coalesce(nullif(p_datos ->> 'tipo', ''), 'soya') = 'soya' then false end);
  v_hb numeric := coalesce((select valor::text::numeric from public.configuracion where clave = 'recepcion_humedad_base'), 13);
  v_ib numeric := coalesce((select valor::text::numeric from public.configuracion where clave = 'recepcion_impurezas_base'), 1);
  v_bruto_min numeric := case v_tipo when 'soya' then 1000 else 100 end;
  v_hum_min numeric := case v_tipo when 'soya' then 5 else 2 end;
  v_extra text;
  v_valor numeric;
  v_motivo text;
  v_previa uuid;
  c record;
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
  if v_tipo = 'aditivo' and s.tipo <> 'almacen'
     and exists (select 1 from public.recepciones_planta where silo_id = s.id and estado = 'en_planta' and anulada_en is null) then
    raise exception 'El silo % ya espera la descarga de otro camión: un aditivo en cuarentena va a un silo vacío o a un almacén de sacos.', s.codigo;
  end if;
  if v_bruto is null or v_bruto < v_bruto_min or v_bruto > 75000 then
    raise exception 'El peso bruto debe estar entre % y 75.000 kg.', case v_tipo when 'soya' then '1.000' else '100' end;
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
  foreach v_extra in array array['danado', 'inmaduro', 'partido', 'calor', 'otros_colores', 'enfermedades'] loop
    v_valor := nullif(p_datos ->> (v_extra || '_pct'), '')::numeric;
    if v_valor is not null and (v_valor < 0 or v_valor > 100) then
      raise exception 'El % va de 0 a 100 %%.', replace(replace(v_extra, '_', ' '), 'danado', 'grano dañado');
    end if;
  end loop;
  -- Rubros obligatorios de la tabla de castigos del producto.
  for c in select rubro from public.castigos_recepcion where producto_id = v_producto and obligatorio
                                                          and rubro not in ('humedad', 'impurezas') loop
    if nullif(p_datos ->> (c.rubro || '_pct'), '') is null then
      raise exception 'Escriba el % de la muestra: es obligatorio para este tipo de soya.',
        case c.rubro when 'danado' then 'grano dañado' when 'calor' then 'dañado por calor' else replace(c.rubro, '_', ' ') end;
    end if;
  end loop;
  if v_olor is not null and v_olor not in ('normal', 'moho', 'otro') then
    raise exception 'Olor no válido.';
  end if;

  insert into public.recepciones_planta (uid, tipo, estado, fecha, entrada_en, proveedor_id, producto_id, guia, placa, chofer,
         ticket_entrada, bruto_kg, tara_kg, humedad_pct, impurezas_pct, danado_pct, inmaduro_pct, partido_pct, calor_pct,
         otros_colores_pct, enfermedades_pct, olor, insectos_vivos, humedad_base, impurezas_base,
         descuento_kg, silo_id, lote_id, observaciones)
  values (v_uid, v_tipo, 'en_planta', now(), now(), v_proveedor, v_producto, v_guia, v_placa, nullif(btrim(p_datos ->> 'chofer'), ''),
          v_ticket, v_bruto, null, v_humedad, v_impurezas,
          round(nullif(p_datos ->> 'danado_pct', '')::numeric, 1), round(nullif(p_datos ->> 'inmaduro_pct', '')::numeric, 1),
          round(nullif(p_datos ->> 'partido_pct', '')::numeric, 1), round(nullif(p_datos ->> 'calor_pct', '')::numeric, 1),
          round(nullif(p_datos ->> 'otros_colores_pct', '')::numeric, 1), round(nullif(p_datos ->> 'enfermedades_pct', '')::numeric, 1),
          v_olor, v_insectos, v_hb, v_ib,
          0, v_silo, null, nullif(btrim(p_datos ->> 'observaciones'), ''))
  returning id into v_id;
  return v_id;
end $function$
;

CREATE OR REPLACE FUNCTION public.registrar_salida_recepcion(p_id uuid, p_datos jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  r public.recepciones_planta;
  p public.productos;
  s public.silos;
  v_tara numeric := round(nullif(p_datos ->> 'tara_kg', '')::numeric, 1);
  v_ticket text := nullif(btrim(p_datos ->> 'ticket'), '');
  v_confirmar boolean := coalesce((p_datos ->> 'confirmar_alertas')::boolean, false);
  v_decision text := coalesce(nullif(p_datos ->> 'decision', ''), 'aceptar');
  v_autoriza uuid := nullif(p_datos ->> 'autoriza', '')::uuid;
  v_motivo_dec text := nullif(btrim(p_datos ->> 'motivo'), '');
  v_dia date := (now() at time zone 'America/La_Paz')::date;
  v_problemas jsonb;
  v_grado jsonb;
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
  v_desc numeric;
begin
  if not public.puede_registrar_recepcion() then
    raise exception 'Solo producción, almacén o el administrador registran recepciones.' using errcode = '42501';
  end if;
  select * into r from public.recepciones_planta where id = p_id for update;
  if r.id is null then raise exception 'La recepción ya no existe.'; end if;
  if r.anulada_en is not null then raise exception 'La recepción está anulada.'; end if;
  -- Envío repetido: ya está cerrada o rechazada, se devuelve tal cual.
  if r.estado in ('cerrada', 'rechazada') then return r.id; end if;
  if v_decision not in ('aceptar', 'condicion', 'rechazar') then
    raise exception 'Decisión no válida.';
  end if;
  if r.tipo = 'aditivo' and v_decision <> 'aceptar' then
    raise exception 'Un aditivo se rechaza desde su lote en cuarentena, después de analizarlo.';
  end if;
  v_problemas := public.problemas_recepcion(r.id);
  if v_decision = 'aceptar' and jsonb_array_length(v_problemas) > 0 then
    raise exception 'No se puede aceptar sin condición: %. Elija «Aceptar con condición» o «Rechazar».',
      (select string_agg(case x ->> 'tipo'
                           when 'maximo' then (case x ->> 'rubro' when 'danado' then 'dañado' when 'calor' then 'dañado por calor'
                                                 else replace(x ->> 'rubro', '_', ' ') end) || ' sobre su máximo'
                           when 'insectos' then 'insectos vivos'
                           else 'olor ' || (x ->> 'olor') end, ', ')
         from jsonb_array_elements(v_problemas) x);
  end if;
  if v_decision <> 'aceptar' then
    if v_autoriza is null or not public.autoriza_recepcion(v_autoriza) then
      raise exception 'Elija quién autoriza (administrador, gerencia o producción).';
    end if;
    if v_motivo_dec is null or length(v_motivo_dec) < 5 or length(v_motivo_dec) > 500 then
      raise exception 'Escriba el motivo o el acuerdo con el proveedor (5 a 500 caracteres).';
    end if;
  end if;

  if v_decision = 'rechazar' then
    if v_tara is not null and (v_tara <= 0 or v_tara > r.bruto_kg) then
      raise exception 'La tara debe ser mayor que cero y no pasar el bruto (% kg).', replace(to_char(r.bruto_kg, 'FM999G999G990'), ',', '.');
    end if;
    if v_ticket is not null and length(v_ticket) > 30 then
      raise exception 'El ticket va hasta 30 caracteres.';
    end if;
    update public.recepciones_planta
       set estado = 'rechazada', tara_kg = v_tara, ticket_salida = v_ticket, salida_en = now(), salida_por = auth.uid(),
           decision = 'rechazada', decision_autoriza = v_autoriza, decision_motivo = v_motivo_dec, problemas = v_problemas,
           descuento_kg = 0
     where id = r.id;
    return r.id;
  end if;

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
  v_grado := case when r.tipo = 'soya' then public.grado_recepcion(r.producto_id, public.valores_recepcion(r)) end;
  if v_grado is not null then
    -- Tabla local: peso líquido = neto × grado / 100 a kg entero; el castigo es la diferencia.
    v_dh := (v_grado -> 'castigos' ->> 'humedad')::numeric;
    v_di := (v_grado -> 'castigos' ->> 'impurezas')::numeric;
    v_desc := v_neto - round(v_neto * greatest((v_grado ->> 'grado')::numeric, 0) / 100);
  else
    v_dh := public.descuento_tabla(r.producto_id, 'humedad', r.humedad_pct);
    v_di := public.descuento_tabla(r.producto_id, 'impurezas', r.impurezas_pct);
    v_kg_h := case when v_dh is not null then v_neto * v_dh / 100
                   when r.tipo = 'soya' and r.humedad_pct > r.humedad_base then v_neto * (r.humedad_pct - r.humedad_base) / (100 - r.humedad_base)
                   else 0 end;
    v_kg_i := case when v_di is not null then v_neto * v_di / 100
                   when r.tipo = 'soya' and r.impurezas_pct > r.impurezas_base then v_neto * (r.impurezas_pct - r.impurezas_base) / 100
                   else 0 end;
    v_desc := round(v_kg_h + v_kg_i, 1);
  end if;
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
         descuento_kg = least(greatest(v_desc, 0), v_neto), descuento_humedad_pct = v_dh, descuento_impurezas_pct = v_di,
         descuentos_version_id = v_version,
         grado = case when v_grado is not null then greatest((v_grado ->> 'grado')::numeric, 0) end,
         castigos = v_grado -> 'castigos', problemas = v_problemas,
         decision = case when r.tipo = 'soya' then case v_decision when 'condicion' then 'condicion' else 'aceptada' end end,
         decision_autoriza = case when v_decision = 'condicion' then v_autoriza end,
         decision_motivo = case when v_decision = 'condicion' then v_motivo_dec end
   where id = r.id;
  return r.id;
end $function$
;


drop table if exists public.recepciones_decisiones;
alter table public.recepciones_planta drop constraint if exists recepciones_planta_silo_o_rechazo;
alter table public.recepciones_planta alter column silo_id set not null;
alter table public.recepciones_planta drop column if exists decision_momento, drop column if exists decision_en;

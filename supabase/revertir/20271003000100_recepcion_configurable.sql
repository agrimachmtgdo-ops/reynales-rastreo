-- Revierte 20271003000100_recepcion_configurable (Fase 0 · Parte D: recepción configurable por producto).
-- Vuelve todo a como estaba: la materia prima vuelve a llamarse 'soya' en recepciones_planta.tipo y
-- tipos_proveedor.recepcion, y se restauran las funciones anteriores.
-- Se detiene sin cambiar nada si ya hay recepciones que solo existen con la versión nueva (en sacos o báscula
-- de plataforma, con clase o calibre, con rubros nuevos, sin humedad o sin impurezas): revertir perdería esos datos.
-- Los rubros y clases configurados se pierden (los topes de humedad e impurezas quedan en el producto, como antes).
-- Todo en una transacción, con las tablas bloqueadas contra escrituras: nadie registra una recepción (o cambia
-- la tabla de castigos) entre la revisión y el cambio; si algo falla, no queda nada a medias.
begin;
lock table public.recepciones_planta, public.castigos_recepcion, public.tipos_proveedor in share row exclusive mode;

do $$
declare
  n integer;
begin
  select count(*) into n from public.recepciones_planta
   where pesaje <> 'camion' or sacos is not null or clase_id is not null or calidad <> '{}'::jsonb
      or placa is null or humedad_pct is null or (tipo = 'materia_prima' and impurezas_pct is null)
      or tipo not in ('materia_prima', 'aditivo') or bruto_kg < 100 or tara_kg = 0;
  if n > 0 then
    raise exception 'No se revierte: hay % recepciones registradas con la recepción configurable (sacos, báscula de plataforma, calibre o rubros nuevos). Revertir perdería esos datos.', n;
  end if;
  if exists (select 1 from public.tipos_proveedor where recepcion not in ('materia_prima', 'aditivo', 'otro')) then
    raise exception 'No se revierte: hay tipos de proveedor con un tipo de recepción nuevo.';
  end if;
  -- La tabla de castigos vuelve a admitir solo los 8 rubros de siempre, con el máximo de 0 a 100 y un decimal.
  select count(*) into n from public.castigos_recepcion
   where rubro not in ('humedad', 'impurezas', 'danado', 'inmaduro', 'partido', 'calor', 'otros_colores', 'enfermedades')
      or maximo > 100 or maximo <> round(maximo, 1);
  if n > 0 then
    raise exception 'No se revierte: hay % castigos con rubros propios de un producto (por ejemplo, aflatoxina). Revertir perdería esa tabla.', n;
  end if;
end $$;

-- Funciones anteriores (copia de la versión vigente antes de la migración).
CREATE OR REPLACE FUNCTION public.tara_habitual_placa(p_placa text, p_excluir uuid DEFAULT NULL::uuid)
 RETURNS TABLE(mediana numeric, viajes integer)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select public.exigir_permiso(public.lee_planta(), 'Solo el personal de planta consulta la tara habitual.');
  select round(percentile_cont(0.5) within group (order by t.tara_kg)::numeric, 1), count(*)::integer
    from (select r.tara_kg from public.recepciones_planta r
           where r.placa = upper(btrim(p_placa)) and r.estado = 'cerrada' and r.anulada_en is null
             and (p_excluir is null or r.id <> p_excluir)
           order by r.fecha desc limit 10) t
$function$
;

CREATE OR REPLACE FUNCTION public.valores_recepcion(r recepciones_planta)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public'
AS $function$
  select jsonb_strip_nulls(jsonb_build_object(
    'humedad', r.humedad_pct, 'impurezas', r.impurezas_pct, 'danado', r.danado_pct, 'inmaduro', r.inmaduro_pct,
    'partido', r.partido_pct, 'calor', r.calor_pct, 'otros_colores', r.otros_colores_pct, 'enfermedades', r.enfermedades_pct))
$function$

;

CREATE OR REPLACE FUNCTION public.registrar_recepcion(p_datos jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_uid uuid := nullif(p_datos ->> 'uid', '')::uuid;
  v_tipo text := coalesce(nullif(p_datos ->> 'tipo', ''), 'soya');
  v_fecha timestamptz := coalesce((p_datos ->> 'fecha')::timestamptz, now());
  v_dia date := (v_fecha at time zone 'America/La_Paz')::date;
  v_proveedor uuid := coalesce(nullif(p_datos ->> 'proveedor_id', ''), nullif(p_datos ->> 'productor_id', ''))::uuid;
  v_producto uuid := (p_datos ->> 'producto_id')::uuid;
  v_silo uuid := (p_datos ->> 'silo_id')::uuid;
  v_bruto numeric := round((p_datos ->> 'bruto_kg')::numeric, 1);
  v_tara numeric := round((p_datos ->> 'tara_kg')::numeric, 1);
  v_humedad numeric := round((p_datos ->> 'humedad_pct')::numeric, 1);
  v_impurezas numeric := round(nullif(p_datos ->> 'impurezas_pct', '')::numeric, 1);
  v_hb numeric := coalesce((select valor::text::numeric from public.configuracion where clave = 'recepcion_humedad_base'), 13);
  v_ib numeric := coalesce((select valor::text::numeric from public.configuracion where clave = 'recepcion_impurezas_base'), 1);
  v_codigo text := nullif(upper(btrim(p_datos ->> 'codigo')), '');
  v_bruto_min numeric;
  v_hum_min numeric;
  v_motivo text;
  v_previa uuid;
  v_version uuid;
  p public.productos;
  s public.silos;
  v_lote uuid;
  v_id uuid;
  v_neto numeric;
  v_dh numeric;
  v_di numeric;
  v_kg_h numeric;
  v_kg_i numeric;
begin
  if not public.puede_registrar_recepcion() then
    raise exception 'Solo producción, almacén o el administrador registran recepciones.' using errcode = '42501';
  end if;

  -- 3. El mismo envío repetido (corte de señal, doble clic) devuelve la recepción ya registrada.
  if v_uid is not null then
    perform pg_advisory_xact_lock(hashtext('recepcion:' || v_uid::text));
    select id into v_previa from public.recepciones_planta where uid = v_uid;
    if v_previa is not null then return v_previa; end if;
  end if;

  if v_tipo not in ('soya', 'aditivo') then
    raise exception 'Tipo de recepción no válido.';
  end if;
  if v_fecha > now() + interval '10 minutes' then
    raise exception 'La fecha de la recepción no puede ser futura.';
  end if;
  if v_fecha < now() - interval '7 days' then
    raise exception 'La recepción no puede ser de hace más de 7 días.';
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
  -- El silo se bloquea: dos recepciones al mismo silo no se cruzan.
  select * into s from public.silos where id = v_silo for update;
  if s.id is null or not s.activo then
    raise exception 'Elija un silo activo.';
  end if;
  v_motivo := public.silo_rechaza_producto(s, p, v_tipo = 'aditivo');
  if v_motivo is not null then raise exception '%', v_motivo; end if;

  -- 9. Límites por tipo.
  v_bruto_min := case v_tipo when 'soya' then 1000 else 100 end;
  v_hum_min := case v_tipo when 'soya' then 5 else 2 end;
  if v_bruto is null or v_bruto < v_bruto_min or v_bruto > 75000 then
    raise exception 'El peso bruto debe estar entre % y 75.000 kg.', case v_tipo when 'soya' then '1.000' else '100' end;
  end if;
  if v_tara is null or v_tara <= 0 or v_tara >= v_bruto then
    raise exception 'La tara debe ser mayor que cero y menor que el bruto.';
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

  -- 2 y 6. Neto con los pesos ya redondeados; el descuento nunca pasa del neto.
  v_neto := v_bruto - v_tara;
  v_dh := public.descuento_tabla(v_producto, 'humedad', v_humedad);
  v_di := public.descuento_tabla(v_producto, 'impurezas', v_impurezas);
  v_kg_h := case when v_dh is not null then v_neto * v_dh / 100
                 when v_tipo = 'soya' and v_humedad > v_hb then v_neto * (v_humedad - v_hb) / (100 - v_hb)
                 else 0 end;
  v_kg_i := case when v_di is not null then v_neto * v_di / 100
                 when v_tipo = 'soya' and v_impurezas > v_ib then v_neto * (v_impurezas - v_ib) / 100
                 else 0 end;
  select id into v_version from public.descuentos_recepcion_versiones
   where producto_id = v_producto order by version desc limit 1;

  -- 8. Código con año, sin choques: un solo número a la vez por día.
  perform pg_advisory_xact_lock(hashtext('lote_recepcion:' || v_dia::text));
  v_codigo := coalesce(v_codigo, public.sugerir_codigo_recepcion(v_producto, v_dia));
  if v_codigo !~ '^[A-Z0-9][A-Z0-9./-]{0,39}$' then
    raise exception 'El número de lote solo admite letras, números, punto, guion y barra (hasta 40).';
  end if;
  if exists (select 1 from public.lotes_producidos where codigo = v_codigo) then
    raise exception 'Ya existe el lote %. Deje el número vacío para que el sistema lo asigne.', v_codigo using errcode = '23505';
  end if;

  insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen,
                                       kg_producidos, clase, silo_id, observaciones)
  values (v_producto, v_codigo, v_dia, 'granel', case v_tipo when 'soya' then 'liberado' else 'en_analisis' end, 'recepcion',
          v_neto, case v_tipo when 'soya' then 'materia_prima' else 'aditivo' end, v_silo,
          nullif(btrim(p_datos ->> 'observaciones'), ''))
  returning id into v_lote;
  insert into public.movimientos_lote (lote_id, tipo, kg) values (v_lote, 'recepcion', v_neto);

  insert into public.recepciones_planta (uid, tipo, fecha, proveedor_id, producto_id, guia, placa, chofer,
         bruto_kg, tara_kg, humedad_pct, impurezas_pct, danado_pct, humedad_base, impurezas_base,
         descuento_kg, descuento_humedad_pct, descuento_impurezas_pct, descuentos_version_id, silo_id, lote_id, observaciones)
  values (v_uid, v_tipo, v_fecha, v_proveedor, v_producto,
          nullif(btrim(p_datos ->> 'guia'), ''), upper(btrim(p_datos ->> 'placa')), nullif(btrim(p_datos ->> 'chofer'), ''),
          v_bruto, v_tara, v_humedad, v_impurezas, round(nullif(p_datos ->> 'danado_pct', '')::numeric, 1), v_hb, v_ib,
          least(round(v_kg_h + v_kg_i, 1), v_neto), v_dh, v_di, v_version,
          v_silo, v_lote, nullif(btrim(p_datos ->> 'observaciones'), ''))
  returning id into v_id;
  return v_id;
end $function$

;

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
  -- C2 · Decisión antes de descargar (soya): aceptar, condicion o rechazar.
  v_decision text := nullif(p_datos ->> 'decision', '');
  v_autoriza uuid := nullif(p_datos ->> 'autoriza', '')::uuid;
  v_motivo_dec text := nullif(btrim(p_datos ->> 'motivo'), '');
  v_rechaza boolean;
  v_problemas jsonb;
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
  -- C2 · En soya la decisión se toma ahora, después de la muestra y antes de descargar.
  if v_tipo = 'aditivo' then
    v_decision := null;  -- un aditivo se rechaza desde su lote en cuarentena, después de analizarlo
  elsif v_decision is null then
    raise exception 'Elija qué hacer con el camión antes de descargar: aceptar, aceptar con condición o rechazar.';
  elsif v_decision not in ('aceptar', 'condicion', 'rechazar') then
    raise exception 'Decisión no válida.';
  end if;
  v_rechaza := v_decision = 'rechazar';
  if v_decision in ('condicion', 'rechazar') then
    if v_autoriza is null or not public.autoriza_recepcion(v_autoriza) then
      raise exception 'Elija quién autoriza (administrador, gerencia o producción).';
    end if;
    if v_motivo_dec is null or length(v_motivo_dec) < 5 or length(v_motivo_dec) > 500 then
      raise exception 'Escriba el motivo o el acuerdo con el proveedor (5 a 500 caracteres).';
    end if;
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
  -- Rechazado en la entrada: no se elige silo ni se descarga.
  if v_rechaza then
    v_silo := null;
  else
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
         descuento_kg, silo_id, lote_id, observaciones,
         decision, decision_autoriza, decision_motivo, decision_en, decision_momento, salida_en, salida_por)
  values (v_uid, v_tipo, case when v_rechaza then 'rechazada' else 'en_planta' end, now(), now(), v_proveedor, v_producto, v_guia, v_placa, nullif(btrim(p_datos ->> 'chofer'), ''),
          v_ticket, v_bruto, null, v_humedad, v_impurezas,
          round(nullif(p_datos ->> 'danado_pct', '')::numeric, 1), round(nullif(p_datos ->> 'inmaduro_pct', '')::numeric, 1),
          round(nullif(p_datos ->> 'partido_pct', '')::numeric, 1), round(nullif(p_datos ->> 'calor_pct', '')::numeric, 1),
          round(nullif(p_datos ->> 'otros_colores_pct', '')::numeric, 1), round(nullif(p_datos ->> 'enfermedades_pct', '')::numeric, 1),
          v_olor, v_insectos, v_hb, v_ib,
          0, v_silo, null, nullif(btrim(p_datos ->> 'observaciones'), ''),
          case v_decision when 'aceptar' then 'aceptada' when 'condicion' then 'condicion' when 'rechazar' then 'rechazada' end,
          case when v_decision in ('condicion', 'rechazar') then v_autoriza end,
          case when v_decision in ('condicion', 'rechazar') then v_motivo_dec end,
          case when v_decision is not null then now() end, case when v_decision is not null then 'entrada' end,
          case when v_rechaza then now() end, case when v_rechaza then auth.uid() end)
  returning id into v_id;
  if v_decision is not null then
    -- La regla de siempre: «Aceptar» no se puede con rubros sobre su máximo, insectos vivos u olor anormal.
    v_problemas := public.problemas_recepcion(v_id);
    if v_decision = 'aceptar' and jsonb_array_length(v_problemas) > 0 then
      raise exception 'No se puede aceptar sin condición: %. Elija «Aceptar con condición» o «Rechazar».',
        (select string_agg(case x ->> 'tipo'
                             when 'maximo' then (case x ->> 'rubro' when 'danado' then 'dañado' when 'calor' then 'dañado por calor'
                                                   else replace(x ->> 'rubro', '_', ' ') end) || ' sobre su máximo'
                             when 'insectos' then 'insectos vivos'
                             else 'olor ' || (x ->> 'olor') end, ', ')
           from jsonb_array_elements(v_problemas) x);
    end if;
    update public.recepciones_planta set problemas = v_problemas where id = v_id;
    insert into public.recepciones_decisiones (recepcion_id, decision, momento, autoriza, motivo)
    select id, decision, 'entrada', decision_autoriza, decision_motivo from public.recepciones_planta where id = v_id;
  end if;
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
  -- C2 · Decisión tomada en la entrada (antes de descargar): la salida la usa tal cual y no la cambia aquí.
  if r.decision is not null then
    if nullif(p_datos ->> 'decision', '') is not null
       and p_datos ->> 'decision' <> (case r.decision when 'aceptada' then 'aceptar' else r.decision end) then
      raise exception 'La decisión sobre el camión ya se tomó en la entrada. Para cambiarla use «Cambiar la decisión» (administración, gerencia o producción, con motivo).';
    end if;
    v_decision := case r.decision when 'aceptada' then 'aceptar' else r.decision end;
    v_autoriza := r.decision_autoriza;
    v_motivo_dec := r.decision_motivo;
  end if;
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
  if v_decision <> 'aceptar' and r.decision is null then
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
           descuento_kg = 0, decision_en = now(), decision_momento = 'salida'
     where id = r.id;
    insert into public.recepciones_decisiones (recepcion_id, decision, momento, autoriza, motivo)
    values (r.id, 'rechazada', 'salida', v_autoriza, v_motivo_dec);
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
         decision_motivo = case when v_decision = 'condicion' then v_motivo_dec end,
         decision_en = coalesce(r.decision_en, case when r.tipo = 'soya' then now() end),
         decision_momento = coalesce(r.decision_momento, case when r.tipo = 'soya' then 'salida' end)
   where id = r.id;
  -- Camión antiguo que entró sin decisión: la decisión de la salida también queda en el historial.
  if r.tipo = 'soya' and r.decision is null then
    insert into public.recepciones_decisiones (recepcion_id, decision, momento, autoriza, motivo)
    values (r.id, case v_decision when 'condicion' then 'condicion' else 'aceptada' end, 'salida',
            case when v_decision = 'condicion' then v_autoriza end, case when v_decision = 'condicion' then v_motivo_dec end);
  end if;
  return r.id;
end $function$

;

CREATE OR REPLACE FUNCTION public.alertas_salida_recepcion(p_id uuid, p_tara numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  r public.recepciones_planta;
  s public.silos;
  v_tol numeric := coalesce((select valor::text::numeric from public.configuracion where clave = 'recepcion_tara_tolerancia_pct'), 10);
  v_med numeric;
  v_viajes integer;
  v_neto numeric;
  v_saldo numeric;
  v_alertas jsonb := '[]';
  fmt text := 'FM999G999G990';
begin
  if not public.es_personal() then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  select * into r from public.recepciones_planta where id = p_id;
  if r.id is null or p_tara is null then return v_alertas; end if;
  p_tara := round(p_tara, 1);
  v_neto := r.bruto_kg - p_tara;
  select h.mediana, h.viajes into v_med, v_viajes from public.tara_habitual_placa(r.placa, r.id) h;
  if v_viajes >= 2 and v_med > 0 and abs(p_tara - v_med) > v_med * v_tol / 100 then
    v_alertas := v_alertas || jsonb_build_object('tipo', 'tara_habitual', 'texto',
      format('La tara (%s kg) se aleja más de %s %% de la habitual de %s (%s kg en %s viajes).',
             replace(to_char(p_tara, fmt), ',', '.'), v_tol, r.placa, replace(to_char(v_med, fmt), ',', '.'), v_viajes));
  end if;
  if r.tipo = 'soya' and p_tara < 3000 then
    v_alertas := v_alertas || jsonb_build_object('tipo', 'tara_baja', 'texto',
      format('Una tara de %s kg es muy baja para un camión. ¿Escribió el punto de miles?', replace(to_char(p_tara, 'FM999G999G990D0'), ',', '.')));
  end if;
  if r.tipo = 'soya' and (v_neto < 5000 or v_neto > 45000) then
    v_alertas := v_alertas || jsonb_build_object('tipo', 'neto_fuera', 'texto',
      format('El neto (%s kg) está fuera de lo normal para un camión de soya (5 a 45 t).', replace(to_char(v_neto, fmt), ',', '.')));
  end if;
  select * into s from public.silos where id = r.silo_id;
  if s.capacidad_kg is not null then
    select coalesce(sum(saldo_kg), 0) into v_saldo from public.lotes_producidos where silo_id = s.id and saldo_kg > 0;
    if v_saldo + v_neto > s.capacidad_kg then
      v_alertas := v_alertas || jsonb_build_object('tipo', 'silo_lleno', 'texto',
        format('El neto no cabe en %s: tiene %s de %s kg y caben %s kg.', s.codigo, replace(to_char(v_saldo, fmt), ',', '.'),
               replace(to_char(s.capacidad_kg, fmt), ',', '.'), replace(to_char(greatest(s.capacidad_kg - v_saldo, 0), fmt), ',', '.')));
    end if;
  end if;
  return v_alertas;
end $function$

;

CREATE OR REPLACE FUNCTION public.problemas_recepcion(p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  r public.recepciones_planta;
  g jsonb;
  v_out jsonb := '[]';
begin
  if not public.es_personal() then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  select * into r from public.recepciones_planta where id = p_id;
  if r.id is null or r.tipo <> 'soya' then return v_out; end if;
  g := public.grado_recepcion(r.producto_id, public.valores_recepcion(r));
  if g is not null then
    v_out := v_out || (select coalesce(jsonb_agg(jsonb_build_object('tipo', 'maximo', 'rubro', x)), '[]')
                         from jsonb_array_elements_text(g -> 'sobre_maximo') x);
  end if;
  if r.insectos_vivos then v_out := v_out || jsonb_build_object('tipo', 'insectos'); end if;
  if coalesce(r.olor, 'normal') <> 'normal' then v_out := v_out || jsonb_build_object('tipo', 'olor', 'olor', r.olor); end if;
  return v_out;
end $function$

;

CREATE OR REPLACE FUNCTION public.cambiar_decision_recepcion(p_id uuid, p_decision text, p_motivo text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  r public.recepciones_planta;
  v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
  v_nueva text;
  v_problemas jsonb;
begin
  if not public.autoriza_recepcion(auth.uid()) then
    raise exception 'Solo administración, gerencia o producción cambian la decisión sobre un camión.' using errcode = '42501';
  end if;
  select * into r from public.recepciones_planta where id = p_id for update;
  if r.id is null then raise exception 'La recepción ya no existe.'; end if;
  if r.anulada_en is not null then raise exception 'La recepción está anulada.'; end if;
  if r.tipo <> 'soya' then raise exception 'Un aditivo se rechaza desde su lote en cuarentena.'; end if;
  if r.estado <> 'en_planta' then
    raise exception 'Solo se cambia la decisión de un camión que sigue en planta. Una recepción cerrada se corrige anulándola.';
  end if;
  if r.decision is null then
    raise exception 'Este camión entró sin decisión: se decide al pesar la salida.';
  end if;
  v_nueva := case p_decision when 'aceptar' then 'aceptada' when 'condicion' then 'condicion' when 'rechazar' then 'rechazada' end;
  if v_nueva is null then raise exception 'Decisión no válida.'; end if;
  if v_nueva = r.decision then raise exception 'Es la misma decisión que ya tiene el camión.'; end if;
  if v_motivo is null or length(v_motivo) < 5 or length(v_motivo) > 500 then
    raise exception 'Escriba por qué cambia la decisión (5 a 500 caracteres).';
  end if;
  v_problemas := public.problemas_recepcion(r.id);
  if v_nueva = 'aceptada' and jsonb_array_length(v_problemas) > 0 then
    raise exception 'No se puede aceptar sin condición: la muestra tiene problemas. Elija «Aceptar con condición» o «Rechazar».';
  end if;
  update public.recepciones_planta
     set decision = v_nueva,
         decision_autoriza = case when v_nueva <> 'aceptada' then auth.uid() end,
         decision_motivo = case when v_nueva <> 'aceptada' then v_motivo end,
         decision_en = now(), decision_momento = 'cambio', problemas = v_problemas,
         estado = case when v_nueva = 'rechazada' then 'rechazada' else estado end,
         salida_en = case when v_nueva = 'rechazada' then now() else salida_en end,
         salida_por = case when v_nueva = 'rechazada' then auth.uid() else salida_por end
   where id = r.id;
  insert into public.recepciones_decisiones (recepcion_id, decision, momento, autoriza, motivo, cambio_motivo)
  values (r.id, v_nueva, 'cambio', case when v_nueva <> 'aceptada' then auth.uid() end,
          case when v_nueva <> 'aceptada' then v_motivo end, v_motivo);
  return v_nueva;
end $function$

;

CREATE OR REPLACE FUNCTION public.alarmas_fuentes_base(p_todas boolean DEFAULT false)
 RETURNS TABLE(tipo text, ref_id text, titulo text, detalle text, quien text, enlace text, desde timestamp with time zone, datos jsonb)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  -- Emergencia del chofer (activa hasta que despacho la marca atendida).
  select 'emergencia_chofer', a.id::text,
         'Emergencia marcada por el chofer · ' || coalesce(v.placa, 'camión'),
         concat_ws(' · ', c.nombre, m.codigo, cl.razon_social, coalesce(a.emergencia_motivo, 'sin motivo')),
         null::text, '/misiones/' || m.id, a.emergencia_en,
         jsonb_build_object('motivo', a.emergencia_motivo)
    from public.asignaciones a
    join public.misiones m on m.id = a.mision_id
    left join public.vehiculos v on v.id = a.vehiculo_id
    left join public.conductores c on c.id = a.conductor_id
    left join public.clientes cl on cl.id = m.cliente_id
   where a.emergencia_en is not null and a.etapa not in ('entregado', 'cancelado')
  union all
  -- Camión en viaje sin contacto del teléfono (mismo umbral que la alerta roja del tablero).
  select 'sin_contacto', a.id::text,
         'Camión ' || coalesce(v.placa, '') || ' sin contacto hace ' ||
           case when x.min >= 120 then floor(x.min / 60)::int || ' h ' || lpad((x.min % 60)::int::text, 2, '0') || ' min'
                else x.min::int || ' min' end,
         concat_ws(' · ', c.nombre, m.codigo, cl.razon_social),
         null, '/misiones/' || m.id, x.contacto,
         jsonb_build_object('minutos', x.min::int)
    from public.asignaciones a
    cross join lateral (select greatest(a.ultima_senal, a.tel_estado_en) as contacto,
                               floor(extract(epoch from now() - greatest(a.ultima_senal, a.tel_estado_en)) / 60) as min) x
    join public.misiones m on m.id = a.mision_id
    left join public.vehiculos v on v.id = a.vehiculo_id
    left join public.conductores c on c.id = a.conductor_id
    left join public.clientes cl on cl.id = m.cliente_id
   where a.etapa in ('cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera')
     and x.contacto is not null
     and x.contacto < now() - make_interval(mins => public.config_entero('sin_contacto_alerta_min', 240))
  union all
  -- Recepción rechazada en las últimas 24 h (se marca vista a mano).
  select 'recepcion_rechazada', r.id::text,
         'Recepción rechazada · ' || r.placa,
         concat_ws(' · ', pv.nombre, nullif(r.decision_motivo, '')),
         (select 'Autorizó ' || u.nombre from public.usuarios u where u.id = r.decision_autoriza),
         '/produccion/recepciones/' || r.id, coalesce(r.salida_en, r.entrada_en), '{}'::jsonb
    from public.recepciones_planta r
    left join public.proveedores pv on pv.id = r.proveedor_id
   where r.estado = 'rechazada' and r.anulada_en is null
     and coalesce(r.salida_en, r.entrada_en) > now() - interval '24 hours'
  union all
  -- Cotización que espera autorización por precio bajo el piso.
  select 'cotizacion_bajo_piso', q.id::text,
         'Cotización bajo el precio piso · ' || cl.razon_social,
         concat_ws(' · ',
           (select string_agg(distinct p.nombre, ', ') from public.cotizacion_lineas l join public.productos p on p.id = l.producto_id where l.cotizacion_id = q.id),
           q.incoterm || ' ' || coalesce(u.nombre, ''),
           replace(to_char(q.toneladas, 'FM999,990.##'), ',', '.') || ' t'),
         (select 'Pidió ' || us.nombre from public.usuarios us where us.id = q.comercial_id),
         '/pedidos/cotizaciones/' || q.id, q.actualizado_en, '{}'::jsonb
    from public.cotizaciones q
    join public.clientes cl on cl.id = q.cliente_id
    left join public.ubicaciones u on u.id = q.lugar_id
   where q.estado = 'pendiente_aprobacion'
  union all
  -- Precio de lista o piso propuesto por el comercial.
  select 'precio_propuesta', pp.id::text,
         'Propuesta de precio · ' || p.nombre,
         concat_ws(' · ', pp.incoterm || ' ' || coalesce(u.nombre, ''),
           case when pp.precio_lista is not null then 'lista ' || pp.precio_lista end,
           case when pp.precio_piso is not null then 'piso ' || pp.precio_piso end,
           'desde ' || to_char(pp.vigente_desde, 'DD/MM/YYYY')),
         (select 'Propuso ' || us.nombre from public.usuarios us where us.id = pp.propuesto_por),
         '/precios', pp.propuesto_en, '{}'::jsonb
    from public.precios_propuestas pp
    join public.productos p on p.id = pp.producto_id
    left join public.ubicaciones u on u.id = pp.lugar_id
   where pp.estado = 'pendiente'
  union all
  -- Semana de estiba cerrada que nadie aprobó (una alarma por semana).
  select 'estiba_por_aprobar', le.semana::text,
         'Liquidación de estiba · semana del ' || to_char(le.semana, 'DD/MM'),
         count(*) || case when count(*) = 1 then ' cuadrilla · ' else ' cuadrillas · ' end
           || sum(le.camiones) || ' camiones · Bs ' || replace(to_char(sum(le.total_bs), 'FM999,999,990'), ',', '.'),
         'Quien cerró no puede aprobarla',
         '/almacen/estiba', min(le.cerrada_en), '{}'::jsonb
    from public.liquidaciones_estiba le
   where le.estado = 'cerrada'
   group by le.semana
  union all
  -- Camión con soya en planta que no se puede aceptar sin condición.
  select 'recepcion_fuera_norma', r.id::text,
         'Recepción de soya fuera de norma · ' || r.placa,
         concat_ws(' · ', pv.nombre,
           nullif(concat_ws(', ',
             (select string_agg(replace(x, '_', ' '), ', ') from jsonb_array_elements_text(g.v -> 'sobre_maximo') x)
               || case when jsonb_array_length(coalesce(g.v -> 'sobre_maximo', '[]')) > 0 then ' sobre el máximo' end,
             case when r.insectos_vivos then 'insectos vivos' end,
             case when coalesce(r.olor, 'normal') <> 'normal' then 'olor ' || r.olor end), '')),
         'Camión en planta',
         '/produccion/recepciones/' || r.id, r.entrada_en, '{}'::jsonb
    from public.recepciones_planta r
    left join public.proveedores pv on pv.id = r.proveedor_id
    cross join lateral (select public.grado_recepcion(r.producto_id, public.valores_recepcion(r)) as v) g
   where r.tipo = 'soya' and r.estado = 'en_planta' and r.anulada_en is null
     and (jsonb_array_length(coalesce(g.v -> 'sobre_maximo', '[]')) > 0
          or r.insectos_vivos or coalesce(r.olor, 'normal') <> 'normal')
  union all
  -- WhatsApp sin respuesta: sube a los N minutos laborales (alarma_tipos.plazo_min, 30).
  select 'whatsapp_escalada', w.conversacion_id::text,
         'WhatsApp sin respuesta · ' || coalesce(cl.razon_social, cv.nombre_perfil, '+' || cv.telefono),
         'Espera desde las ' || to_char(w.pendiente_desde at time zone 'America/La_Paz', 'HH24:MI'),
         (select 'Atiende ' || us.nombre from public.usuarios us where us.id = cv.asignado_a),
         '/comercial/whatsapp?c=' || cv.id, w.pendiente_desde, '{}'::jsonb
    from (select distinct on (conversacion_id) conversacion_id, pendiente_desde from public.wa_alertas
           where resuelta_en is null order by conversacion_id, pendiente_desde) w
    join public.wa_conversaciones cv on cv.id = w.conversacion_id
    left join public.clientes cl on cl.id = cv.cliente_id
   where cv.tipo_contacto is not null  -- P1 · 1.3: sin clasificar no escala
     and public.minutos_laborales(w.pendiente_desde, now())
         >= coalesce((select t.plazo_min from public.alarma_tipos t where t.tipo = 'whatsapp_escalada'), 30)
  union all
  -- ── Resumen (E2), rápidas ──
  -- Camión sin contacto entre el aviso ámbar (2 h) y la alerta roja (4 h, que es urgente).
  select 'sin_contacto_aviso', a.id::text,
         'Camión ' || coalesce(v.placa, '') || ' sin contacto hace ' || floor(x.min / 60)::int || ' h ' || lpad((x.min % 60)::int::text, 2, '0') || ' min',
         concat_ws(' · ', c.nombre, m.codigo, cl.razon_social),
         null, '/misiones/' || m.id, x.contacto, jsonb_build_object('minutos', x.min::int)
    from public.asignaciones a
    cross join lateral (select greatest(a.ultima_senal, a.tel_estado_en) as contacto,
                               floor(extract(epoch from now() - greatest(a.ultima_senal, a.tel_estado_en)) / 60) as min) x
    join public.misiones m on m.id = a.mision_id
    left join public.vehiculos v on v.id = a.vehiculo_id
    left join public.conductores c on c.id = a.conductor_id
    left join public.clientes cl on cl.id = m.cliente_id
   where a.etapa in ('cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera')
     and x.contacto is not null
     and x.contacto <  now() - make_interval(mins => public.config_entero('sin_contacto_aviso_min', 120))
     and x.contacto >= now() - make_interval(mins => public.config_entero('sin_contacto_alerta_min', 240))
  union all
  -- Camión fuera del corredor de su ruta aprobada.
  select 'desvio_ruta', a.id::text,
         'Camión ' || coalesce(v.placa, '') || ' fuera de su ruta',
         concat_ws(' · ', c.nombre, m.codigo, cl.razon_social),
         null, '/misiones/' || m.id, a.desvio_desde, '{}'::jsonb
    from public.asignaciones a
    join public.misiones m on m.id = a.mision_id
    left join public.vehiculos v on v.id = a.vehiculo_id
    left join public.conductores c on c.id = a.conductor_id
    left join public.clientes cl on cl.id = m.cliente_id
   where a.desvio_desde is not null and a.etapa in ('cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera')
  union all
  -- Aviso de despacho que el chofer no marcó «Entendido» en 15 minutos (últimas 24 h).
  select 'aviso_sin_entendido', ac.id::text,
         'Aviso sin «Entendido» · ' || coalesce(v.placa, 'camión'),
         concat_ws(' · ', c.nombre, m.codigo, '«' || left(ac.texto, 80) || '»'),
         case when ac.recibido_en is null then 'No llegó al teléfono' else 'Llegó, sin confirmar' end,
         '/misiones/' || m.id, ac.creado_en, '{}'::jsonb
    from public.avisos_chofer ac
    join public.asignaciones a on a.id = ac.asignacion_id
    join public.misiones m on m.id = a.mision_id
    left join public.vehiculos v on v.id = a.vehiculo_id
    left join public.conductores c on c.id = a.conductor_id
   where ac.entendido_en is null
     and ac.creado_en < now() - interval '15 minutes' and ac.creado_en > now() - interval '24 hours'
     and a.etapa not in ('entregado', 'cancelado')
  union all
  -- Camión que salió por excepción, sin inspección aprobada o sin carga cerrada (últimas 24 h).
  select 'liberado_sin_inspeccion', a.id::text,
         'Camión liberado a mano · ' || coalesce(v.placa, 'camión'),
         concat_ws(' · ', m.codigo, a.liberado_motivo),
         (select 'Liberó ' || u.nombre from public.usuarios u where u.id = a.liberado_por),
         '/misiones/' || m.id, a.liberado_en, '{}'::jsonb
    from public.asignaciones a
    join public.misiones m on m.id = a.mision_id
    left join public.vehiculos v on v.id = a.vehiculo_id
   where a.liberado_en > now() - interval '24 hours'
  union all
  -- ── Resumen (E2), lentas: cada 5 minutos ──
  -- Tarifa respondida en los últimos 7 días que supera el tarifario en más del % fijado.
  select 'tarifa_sobre_tarifario', s.id::text,
         'Tarifa sobre el tarifario · ' || t.razon_social,
         'Bs ' || replace(to_char(s.tarifa, 'FM999,999,990'), ',', '.') || ' por ' || replace(s.tarifa_tipo, '_', ' ')
           || ' · tarifario Bs ' || replace(to_char(r.tarifa, 'FM999,999,990'), ',', '.')
           || ' (+' || round((s.tarifa / r.tarifa - 1) * 100) || ' %)',
         null, '/programa/' || s.envio_id, coalesce(s.respondido_en, s.creado_en), '{}'::jsonb
    from public.solicitudes_camiones s
    join public.programa_envios e on e.id = s.envio_id
    join public.pedidos p on p.id = e.pedido_id
    join public.transportistas t on t.id = s.transportista_id
    cross join lateral (
      select r.tarifa from public.tarifas_ruta r
       where r.hasta_id = coalesce(s.hasta_id, p.destino_id) and r.tarifa_tipo = s.tarifa_tipo and r.moneda = s.moneda
         and (r.transportista_id = s.transportista_id or r.transportista_id is null)
         and r.vigente_desde <= (coalesce(s.respondido_en, s.creado_en) at time zone 'America/La_Paz')::date
         and (r.vigente_hasta is null or r.vigente_hasta >= (coalesce(s.respondido_en, s.creado_en) at time zone 'America/La_Paz')::date)
       order by (r.transportista_id is null), r.vigente_desde desc limit 1) r
   where p_todas and s.tarifa is not null and s.estado in ('pedido', 'confirmado')
     and coalesce(s.respondido_en, s.creado_en) > now() - interval '7 days'
     and s.tarifa > r.tarifa * (1 + public.config_entero('tarifa_alerta_pct', 10) / 100.0)
  union all
  -- Pedido con envíos atrasados o reprogramados después de la fecha comprometida.
  select 'pedido_en_riesgo', p.id::text,
         'Pedido en riesgo · ' || cl.razon_social,
         concat_ws(' · ', p.codigo, p.producto,
           case when count(*) filter (where e.entrega_vigente < x.hoy) > 0
                then count(*) filter (where e.entrega_vigente < x.hoy)
                     || case when count(*) filter (where e.entrega_vigente < x.hoy) = 1 then ' envío atrasado' else ' envíos atrasados' end end,
           case when count(*) filter (where e.entrega_vigente > e.entrega_comprometida) > 0
                then count(*) filter (where e.entrega_vigente > e.entrega_comprometida)
                     || case when count(*) filter (where e.entrega_vigente > e.entrega_comprometida) = 1 then ' envío' else ' envíos' end
                     || ' después de la fecha comprometida' end),
         (select 'Comercial ' || u.nombre from public.usuarios u where u.id = p.comercial_id),
         '/pedidos/' || p.id,
         (min(least(e.entrega_vigente, coalesce(e.entrega_comprometida, e.entrega_vigente))) + time '00:00') at time zone 'America/La_Paz',
         '{}'::jsonb
    from public.pedidos p
    cross join (select (now() at time zone 'America/La_Paz')::date as hoy) x
    join public.clientes cl on cl.id = p.cliente_id
    join public.programa_envios e on e.pedido_id = p.id
   where p_todas and p.estado in ('confirmado', 'en_ejecucion') and e.estado in ('pendiente', 'en_curso')
     and (e.entrega_vigente < x.hoy or e.entrega_vigente > e.entrega_comprometida)
   group by p.id, p.codigo, p.producto, p.comercial_id, cl.razon_social
  union all
  -- Cotización aprobada a la que le falta el contrato firmado o el anticipo exigido.
  select 'requisito_pedido', q.id::text,
         'Falta ' || case when not d.contrato and d.falta_anticipo then 'contrato y anticipo'
                          when not d.contrato then 'contrato firmado' else 'anticipo' end || ' · ' || cl.razon_social,
         concat_ws(' · ', 'Proforma ' || public.codigo_cotizacion(q.anio, q.numero),
           case when q.pedido_id is null then 'pedido sin generar' else 'pedido ya generado' end),
         (select 'Comercial ' || u.nombre from public.usuarios u where u.id = q.comercial_id),
         '/pedidos/cotizaciones/' || q.id, coalesce(q.aprobada_registrada_en, q.actualizado_en), '{}'::jsonb
    from public.cotizaciones q
    join public.clientes cl on cl.id = q.cliente_id
    left join public.pedidos p on p.id = q.pedido_id
    cross join lateral (select
      exists (select 1 from public.documentos_comerciales dc where dc.cotizacion_id = q.id and dc.anulado_en is null and dc.tipo = 'contrato')
        or exists (select 1 from public.contratos k where k.cotizacion_id = q.id and k.estado = 'firmado') as contrato,
      q.terminos_pago in ('anticipado', 'anticipo_y_saldo')
        and not exists (select 1 from public.documentos_comerciales dc where dc.cotizacion_id = q.id and dc.anulado_en is null and dc.tipo = 'anticipo') as falta_anticipo) d
   where p_todas and q.estado = 'aprobada' and (p.id is null or p.estado not in ('cumplido', 'cancelado'))
     and (not d.contrato or d.falta_anticipo)
  union all
  -- Copia final del contrato que no se pudo enviar por WhatsApp.
  select 'contrato_copia_fallida', e.id::text,
         'Copia del contrato no enviada · ' || cl.razon_social,
         concat_ws(' · ', 'Contrato ' || k.numero, e.contacto_nombre, left(e.copia_error, 120)),
         null, '/pedidos/cotizaciones/' || k.cotizacion_id, coalesce(e.copia_intento_en, e.firmado_en), '{}'::jsonb
    from public.contrato_enlaces e
    join public.contratos k on k.id = e.contrato_id
    join public.cotizaciones q on q.id = k.cotizacion_id
    join public.clientes cl on cl.id = q.cliente_id
   where p_todas and e.copia_estado = 'fallida' and e.anulado_en is null
  union all
  -- Análisis semanal del mercado que nadie revisó (últimas 2 semanas).
  select 'mercado_por_revisar', ma.id::text,
         'Análisis de mercado por revisar · semana al ' || to_char(ma.semana_hasta, 'DD/MM'),
         left(ma.resumen, 160), null, '/precios/mercado', ma.creado_en, '{}'::jsonb
    from public.mercado_analisis ma
   where p_todas and ma.estado = 'borrador' and ma.creado_en > now() - interval '14 days'
  union all
  -- Valor del BCB con variación fuera de lo normal que espera confirmación.
  select 'tipo_cambio_revision', tr.fecha::text,
         'Tipo de cambio por confirmar · ' || to_char(tr.fecha, 'DD/MM'),
         concat_ws(' · ', 'BCB Bs ' || replace(tr.bs_por_usd::text, '.', ','),
           case when tr.variacion_pct is not null then 'variación ' || replace(tr.variacion_pct::text, '.', ',') || ' %' end),
         null, '/tipo-cambio', tr.detectado_en, '{}'::jsonb
    from public.tipos_cambio_revision tr
   where p_todas
  union all
  -- Conteo de silo fuera de tolerancia que espera la aprobación del ajuste.
  select 'ajuste_silo', cs.id::text,
         'Ajuste de silo por aprobar · ' || coalesce(si.nombre, si.codigo),
         'Diferencia ' || replace(to_char(cs.diferencia_kg, 'FM999,999,990'), ',', '.') || ' kg'
           || coalesce(' (' || replace(cs.diferencia_pct::text, '.', ',') || ' %)', ''),
         null, '/produccion/silos', cs.contado_en, '{}'::jsonb
    from public.conteos_silo cs
    join public.silos si on si.id = cs.silo_id
   where p_todas and cs.estado = 'por_aprobar'
  union all
  -- Día con turnos cerrados que producción no aprobó (últimas 2 semanas).
  select 'parte_sin_aprobar', t.fecha::text,
         'Parte diario sin aprobar · ' || to_char(t.fecha, 'DD/MM'),
         count(*) || case when count(*) = 1 then ' turno cerrado sin aprobar' else ' turnos cerrados sin aprobar' end,
         null, '/produccion/parte?fecha=' || t.fecha, ((t.fecha + 1) + time '00:00') at time zone 'America/La_Paz', '{}'::jsonb
    from public.turnos_planta t
   where p_todas and t.estado = 'cerrado'
     and t.fecha < (now() at time zone 'America/La_Paz')::date
     and t.fecha >= (now() at time zone 'America/La_Paz')::date - 14
   group by t.fecha
  union all
  -- Lote terminado en análisis o retenido por más de 24 h (últimos 30 días).
  select 'lote_sin_liberar', l.id::text,
         'Lote ' || l.codigo || case when l.estado = 'retenido' then ' retenido' else ' sin liberar' end,
         pr.nombre, null, '/lotes/' || l.id, l.creado_en, '{}'::jsonb
    from public.lotes_producidos l
    join public.productos pr on pr.id = l.producto_id
   where p_todas and l.clase = 'terminado' and l.estado in ('en_analisis', 'retenido')
     and l.creado_en < now() - interval '24 hours' and l.creado_en > now() - interval '30 days'
  union all
  -- Mantenimiento preventivo vencido (por horas de marcha o por días).
  select 'mantenimiento_vencido', ta.id::text,
         'Mantenimiento vencido · ' || eq.nombre,
         ta.nombre || ' · ' || (x.e ->> 'pct') || ' % del plazo',
         null, '/produccion/mantenimiento', (x.e ->> 'desde')::timestamptz, '{}'::jsonb
    from public.tareas_mantenimiento ta
    join public.equipos_planta eq on eq.id = ta.equipo_id
    cross join lateral (select public.estado_tarea_mantenimiento(ta.id) as e) x
   where p_todas and ta.activo and x.e ->> 'estado' = 'vencida'
  union all
  -- Camiones de una semana de estiba ya cerrada que cambiaron después (posible diferencia).
  select 'estiba_diferencias', le.cuadrilla_id || ':' || le.semana,
         'Diferencia de estiba · ' || c.nombre,
         'Semana del ' || to_char(le.semana, 'DD/MM') || ' · ' || count(*)
           || case when count(*) = 1 then ' camión por revisar' else ' camiones por revisar' end,
         null, '/almacen/estiba', (le.semana + time '00:00') at time zone 'America/La_Paz', '{}'::jsonb
    from public.lineas_estiba le
    join public.cuadrillas c on c.id = le.cuadrilla_id
   where p_todas and le.revisar
   group by le.cuadrilla_id, le.semana, c.nombre
  union all
  -- L1 · Lotes: ajuste o corrección sobre el límite del lote, esperando a gerencia o al administrador.
  select 'ajuste_lote_por_aprobar', s.id::text,
         case s.clase when 'ajuste' then 'Ajuste de lote por aprobar · ' else 'Corrección de lote por aprobar · ' end || lp.codigo,
         concat_ws(' · ', pr.nombre,
           case when s.kg > 0 then '+' else '-' end || replace(to_char(abs(s.kg), 'FM999,999,990'), ',', '.') || ' kg',
           left(s.motivo, 120)),
         u.nombre, '/lotes/ajustes', s.solicitado_en, jsonb_build_object('lote', lp.codigo, 'kg', s.kg)
    from public.ajustes_lote_solicitudes s
    join public.lotes_producidos lp on lp.id = s.lote_id
    left join public.productos pr on pr.id = lp.producto_id
    left join public.usuarios u on u.id = s.solicitado_por
   where s.estado = 'pendiente'
$function$

;

drop function if exists public.guardar_rubros_recepcion(uuid, jsonb);
drop function if exists public.muestra_recepcion(uuid, jsonb);
drop function if exists public.rubros_de_recepcion(uuid[]);
drop function if exists public.rubros_por_omision(text, numeric, numeric);
drop trigger if exists productos_tope_rubros on public.productos;
drop function if exists public.trg_productos_tope_rubros();
drop function if exists public.tipo_recepcion_normal(text);
drop function if exists public.sobre_maximo_recepcion(public.recepciones_planta);
drop function if exists public.numero_recepcion(text, text);
drop function if exists public.entero_recepcion(text, text);

-- Tabla de castigos: solo los 8 rubros de siempre y su función de guardar anterior (20270515000100).
alter table public.castigos_recepcion drop constraint castigos_recepcion_maximo_check;
alter table public.castigos_recepcion alter column maximo type numeric(4,1);
alter table public.castigos_recepcion add constraint castigos_recepcion_maximo_check check (maximo is null or maximo between 0 and 100);
alter table public.castigos_recepcion drop constraint castigos_recepcion_rubro_check;
alter table public.castigos_recepcion add constraint castigos_recepcion_rubro_check
  check (rubro in ('humedad', 'impurezas', 'danado', 'inmaduro', 'partido', 'calor', 'otros_colores', 'enfermedades'));
create or replace function public.guardar_descuentos_recepcion(p_producto uuid, p_datos jsonb)
returns void language plpgsql security definer
set search_path = public as $$
declare
  p record;
  f text;
  r jsonb;
  t jsonb;
  v_desde numeric;
  v_pct numeric;
  v_rel numeric;
  v_ant numeric;
  v_max numeric;
  v_rubro text;
  v_rubros text[] := '{}';
  v_nombre text;
  v_castigos jsonb := coalesce(p_datos -> 'castigos', '[]');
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
  if jsonb_typeof(v_castigos) <> 'array' then
    raise exception 'Castigos no válidos.';
  end if;
  if jsonb_array_length(v_castigos) > 0 and p.tipo_material <> 'materia_prima' then
    raise exception 'La tabla de castigos por rubro es para la soya (materia prima).';
  end if;

  delete from public.descuentos_recepcion where producto_id = p_producto;
  delete from public.castigos_recepcion where producto_id = p_producto;

  if jsonb_array_length(v_castigos) > 0 then
    -- Castigos por rubro (tabla local de Santa Cruz).
    for r in select value from jsonb_array_elements(v_castigos) loop
      v_rubro := r ->> 'rubro';
      v_nombre := case v_rubro when 'humedad' then 'humedad' when 'impurezas' then 'impurezas' when 'danado' then 'dañado'
                    when 'inmaduro' then 'inmaduro' when 'partido' then 'partido' when 'calor' then 'dañado por calor'
                    when 'otros_colores' then 'otros colores' when 'enfermedades' then 'enfermedades' end;
      if v_nombre is null then raise exception 'Rubro no válido: %.', coalesce(v_rubro, '—'); end if;
      if v_rubro = any (v_rubros) then raise exception 'El rubro % está repetido.', v_nombre; end if;
      v_rubros := v_rubros || v_rubro;
      if jsonb_typeof(r -> 'tramos') is distinct from 'array' or jsonb_array_length(r -> 'tramos') not between 1 and 5 then
        raise exception 'El rubro % necesita de 1 a 5 tramos.', v_nombre;
      end if;
      v_ant := null;
      for t in select value from jsonb_array_elements(r -> 'tramos') loop
        v_desde := nullif(t ->> 'desde', '')::numeric;
        v_rel := nullif(t ->> 'relacion', '')::numeric;
        if v_desde is null or v_rel is null then
          raise exception 'Cada tramo de % necesita «desde» y «relación».', v_nombre;
        end if;
        if v_desde < 0 or v_desde > 100 then raise exception 'La tolerancia o tramo de % va de 0 a 100 %%.', v_nombre; end if;
        if v_rel < 0 or v_rel > 10 then raise exception 'La relación de % va de 0 a 10 por punto.', v_nombre; end if;
        if v_ant is not null and v_desde <= v_ant then
          raise exception 'Los tramos de % deben ir de menor a mayor.', v_nombre;
        end if;
        v_ant := v_desde;
      end loop;
      v_max := nullif(r ->> 'maximo', '')::numeric;
      if v_max is not null and (v_max > 100 or v_max <= ((r -> 'tramos' -> 0) ->> 'desde')::numeric) then
        raise exception 'El máximo de % debe ser mayor que su tolerancia y hasta 100 %%.', v_nombre;
      end if;
      insert into public.castigos_recepcion (producto_id, rubro, tramos, maximo, obligatorio)
      values (p_producto, v_rubro,
              (select jsonb_agg(jsonb_build_object('desde', round((x ->> 'desde')::numeric, 1), 'relacion', round((x ->> 'relacion')::numeric, 3))
                                order by (x ->> 'desde')::numeric)
                 from jsonb_array_elements(r -> 'tramos') x),
              round(v_max, 1), coalesce((r ->> 'obligatorio')::boolean, false));
    end loop;
    if not (array['humedad', 'impurezas'] <@ v_rubros) then
      raise exception 'La tabla de castigos debe tener humedad e impurezas.';
    end if;
    v_ht := null;
    v_it := null;
  else
    -- Rangos «desde → %» por humedad e impurezas (como antes).
    if v_ht is not null and (v_ht < 5 or v_ht > 30) then
      raise exception 'El tope de humedad debe estar entre 5 y 30 %%.';
    end if;
    if v_it is not null and (v_it < 0 or v_it > 20) then
      raise exception 'El tope de impurezas debe estar entre 0 y 20 %%.';
    end if;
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
  end if;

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

-- Recepciones: pesadas, sacos, clase y calidad.
drop table if exists public.pesadas_recepcion;
alter table public.recepciones_planta drop constraint recepciones_planta_bruto_kg_check;
alter table public.recepciones_planta add constraint recepciones_planta_bruto_kg_check check (bruto_kg >= 100 and bruto_kg <= 75000);
alter table public.recepciones_planta drop constraint recepciones_planta_tara_kg_check;
alter table public.recepciones_planta add constraint recepciones_planta_tara_kg_check check (tara_kg > 0);
alter table public.recepciones_planta drop constraint recepciones_planta_placa_pesaje;
alter table public.recepciones_planta alter column placa set not null;
alter table public.recepciones_planta alter column humedad_pct set not null;
drop index if exists public.recepciones_planta_clase_idx;
alter table public.recepciones_planta drop column clase_id, drop column calidad, drop column sacos, drop column pesaje;
alter table public.productos drop column recepcion_plataforma;
drop table if exists public.clases_producto;
drop table if exists public.rubros_recepcion;

-- Tipo de recepción: 'materia_prima' → 'soya'.
alter table public.recepciones_planta drop constraint recepciones_planta_tipo_fkey;
update public.recepciones_planta set tipo = 'soya' where tipo = 'materia_prima';
alter table public.recepciones_planta alter column tipo set default 'soya';
alter table public.recepciones_planta add constraint recepciones_planta_tipo_check check (tipo in ('soya', 'aditivo'));
alter table public.recepciones_planta add constraint recepciones_planta_impurezas check (tipo = 'aditivo' or impurezas_pct is not null);
comment on column public.recepciones_planta.tipo is null;
alter table public.tipos_proveedor drop constraint tipos_proveedor_recepcion_fkey;
update public.tipos_proveedor set recepcion = 'soya' where recepcion = 'materia_prima';
alter table public.tipos_proveedor add constraint tipos_proveedor_recepcion_check check (recepcion in ('soya', 'aditivo', 'otro'));
drop table if exists public.tipos_recepcion;

commit;

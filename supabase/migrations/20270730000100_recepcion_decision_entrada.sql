-- =============================================================================
-- C2 · Recepción de grano: decidir antes de descargar (revisión de pantallas 11-dic-2026, pedido de Ronald).
-- Diseño Subframe «Recepción - decisión antes de descargar (tableta)».
--
-- Hasta ahora, aceptar / aceptar con condición / rechazar se elegía en la 2ª pesada, cuando el grano ya
-- estaba en el silo. Ahora, en soya:
--  * La decisión se toma en la ENTRADA, después de la muestra y antes de elegir el silo
--    (registrar_entrada_recepcion recibe decision, autoriza y motivo). Es obligatoria en soya.
--  * «Aceptar» sigue sin poderse si la muestra tiene problemas (rubro sobre su máximo, insectos, olor).
--  * Rechazado en la entrada: no se pide silo ni se descarga; queda «rechazada» sin lote ni inventario.
--    Por eso silo_id deja de ser obligatorio, solo para los rechazados.
--  * La salida usa la decisión ya tomada (solo pesa tara y calcula el neto). El lote se sigue creando ahí.
--  * Cambiar la decisión de un camión en planta: cambiar_decision_recepcion, solo quien puede autorizar
--    (administración, gerencia o producción), con motivo, y queda en el historial.
--  * Historial: tabla recepciones_decisiones (entrada, salida o cambio; quién, cuándo y por qué).
--  * Camiones que ya están en patio sin decisión: se cierran como hoy (la decisión se pide en la salida).
-- Los aditivos no cambian (se rechazan desde su lote en cuarentena).
-- Datos existentes: solo se completa decision_momento = 'salida' y decision_en = salida_en en las recepciones ya decididas.
-- Orden sugerido al publicar: primero el panel y enseguida esta migración (con el panel anterior, la entrada
-- de soya pediría la decisión y no podría guardarse).
-- Reversión: supabase/revertir/20270730000100_recepcion_decision_entrada.sql
-- =============================================================================

-- 1 · Columnas: cuándo y dónde se decidió; silo opcional solo si se rechazó.
-- (Con «if not exists» / «if exists»: la reversión conserva columnas e historial, y esta migración se puede volver a aplicar.)
alter table public.recepciones_planta
  add column if not exists decision_en timestamptz,
  add column if not exists decision_momento text;
alter table public.recepciones_planta drop constraint if exists recepciones_planta_decision_momento_check;
alter table public.recepciones_planta add constraint recepciones_planta_decision_momento_check
  check (decision_momento is null or decision_momento in ('entrada', 'salida', 'cambio'));
comment on column public.recepciones_planta.decision_momento is
  'entrada = decidido antes de descargar; salida = camión antiguo decidido en la 2ª pesada; cambio = decisión cambiada con motivo.';
alter table public.recepciones_planta alter column silo_id drop not null;
alter table public.recepciones_planta drop constraint if exists recepciones_planta_silo_o_rechazo;
alter table public.recepciones_planta add constraint recepciones_planta_silo_o_rechazo
  check (silo_id is not null or estado = 'rechazada');

-- Datos históricos: las recepciones ya decididas se decidieron en la 2ª pesada (salida).
update public.recepciones_planta
   set decision_momento = 'salida', decision_en = salida_en
 where decision is not null and decision_momento is null;

-- 2 · Historial de la decisión.
create table if not exists public.recepciones_decisiones (
  id             uuid primary key default gen_random_uuid(),
  recepcion_id   uuid not null references public.recepciones_planta (id) on delete cascade,
  decision       text not null check (decision in ('aceptada', 'condicion', 'rechazada')),
  momento        text not null check (momento in ('entrada', 'salida', 'cambio')),
  autoriza       uuid references public.usuarios (id) on delete set null,
  motivo         text check (motivo is null or length(btrim(motivo)) between 5 and 500),
  cambio_motivo  text check (cambio_motivo is null or length(btrim(cambio_motivo)) between 5 and 500),
  registrado_por uuid references public.usuarios (id) on delete set null default auth.uid(),
  registrado_en  timestamptz not null default now()
);
create index if not exists recepciones_decisiones_recepcion_idx on public.recepciones_decisiones (recepcion_id, registrado_en);
comment on table public.recepciones_decisiones is 'C2 · Historial de la decisión sobre cada camión de soya (entrada, salida o cambio con motivo).';
alter table public.recepciones_decisiones enable row level security;
drop policy if exists recepciones_decisiones_leer on public.recepciones_decisiones;
create policy recepciones_decisiones_leer on public.recepciones_decisiones for select to authenticated using (public.es_personal());
revoke all on public.recepciones_decisiones from anon;
revoke insert, update, delete, truncate on public.recepciones_decisiones from authenticated;

-- 3 · 1ª pesada con la decisión.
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

-- 4 · 2ª pesada: usa la decisión de la entrada; los camiones antiguos deciden aquí, como antes.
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

-- 5 · Cambiar la decisión de un camión en planta (solo quien puede autorizar, con motivo).
create or replace function public.cambiar_decision_recepcion(p_id uuid, p_decision text, p_motivo text)
returns text language plpgsql security definer
set search_path = public as $$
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
end $$;

-- Permisos (los de siempre en las dos funciones que cambian; la nueva solo para usuarios con sesión).
revoke execute on function public.registrar_entrada_recepcion(jsonb), public.registrar_salida_recepcion(uuid, jsonb),
  public.cambiar_decision_recepcion(uuid, text, text) from public, anon;
grant execute on function public.registrar_entrada_recepcion(jsonb), public.registrar_salida_recepcion(uuid, jsonb),
  public.cambiar_decision_recepcion(uuid, text, text) to authenticated;

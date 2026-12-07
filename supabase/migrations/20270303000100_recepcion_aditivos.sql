-- =============================================================================
-- Control de producción · Fase 1c: aditivos en cuarentena y lotes de apertura
--   * Recepción de aditivos (expeller de maní, sésamo, poroto…): de un proveedor,
--     sin descuento comercial; su lote RA-DDMM-NN nace «en análisis» (cuarentena).
--     Se libera con el flujo de calidad de Lotes (plantilla de análisis del producto)
--     o se rechaza con motivo (estado nuevo «rechazado», solo para aditivos).
--   * registrar_lote_apertura(): inventario físico de materia prima y aditivos el día
--     de arranque (administrador o producción).
-- Requiere 20270302000100_recepcion_soya.
-- Reversión: supabase/revertir/20270303000100_recepcion_aditivos.sql
-- =============================================================================

-- ---------------------------------------------------------------------------
-- Estado «rechazado» (solo aditivos; un lote rechazado no vuelve a otro estado)
-- ---------------------------------------------------------------------------
alter table public.lotes_producidos drop constraint lotes_producidos_estado_check;
alter table public.lotes_producidos add constraint lotes_producidos_estado_check
  check (estado in ('en_produccion', 'en_analisis', 'liberado', 'retenido', 'rechazado'));
alter table public.lotes_producidos add constraint lotes_producidos_rechazo_aditivo
  check (estado <> 'rechazado' or clase = 'aditivo');

create or replace function public.trg_lote_rechazado_fijo()
returns trigger language plpgsql
set search_path = public as $$
begin
  if old.estado = 'rechazado' and new.estado is distinct from old.estado then
    raise exception 'El lote % está rechazado: no cambia de estado.', old.codigo;
  end if;
  return new;
end $$;
create trigger lotes_producidos_rechazado_fijo before update of estado on public.lotes_producidos
  for each row execute function public.trg_lote_rechazado_fijo();

-- ---------------------------------------------------------------------------
-- Recepción de aditivos: proveedor en vez de productor; impurezas opcionales
-- ---------------------------------------------------------------------------
alter table public.recepciones_planta alter column impurezas_pct drop not null;
alter table public.recepciones_planta add constraint recepciones_planta_impurezas
  check (tipo = 'aditivo' or impurezas_pct is not null);
alter table public.recepciones_planta add constraint recepciones_planta_proveedor
  check (tipo = 'soya' or proveedor is not null);

-- ---------------------------------------------------------------------------
-- Registrar una recepción (soya o aditivo)
-- p_datos: {tipo, productor_id (soya) | proveedor (aditivo), producto_id, fecha?, guia?, placa,
--           chofer?, bruto_kg, tara_kg, humedad_pct, impurezas_pct (soya), danado_pct?,
--           silo_id, codigo?, observaciones?}
-- ---------------------------------------------------------------------------
create or replace function public.registrar_recepcion(p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_tipo text := coalesce(nullif(p_datos ->> 'tipo', ''), 'soya');
  v_fecha timestamptz := coalesce((p_datos ->> 'fecha')::timestamptz, now());
  v_dia date := (v_fecha at time zone 'America/La_Paz')::date;
  v_productor uuid := (p_datos ->> 'productor_id')::uuid;
  v_proveedor text := nullif(btrim(p_datos ->> 'proveedor'), '');
  v_producto uuid := (p_datos ->> 'producto_id')::uuid;
  v_silo uuid := (p_datos ->> 'silo_id')::uuid;
  v_bruto numeric := (p_datos ->> 'bruto_kg')::numeric;
  v_tara numeric := (p_datos ->> 'tara_kg')::numeric;
  v_humedad numeric := (p_datos ->> 'humedad_pct')::numeric;
  v_impurezas numeric := nullif(p_datos ->> 'impurezas_pct', '')::numeric;
  v_hb numeric := coalesce((select valor::text::numeric from public.configuracion where clave = 'recepcion_humedad_base'), 13);
  v_ib numeric := coalesce((select valor::text::numeric from public.configuracion where clave = 'recepcion_impurezas_base'), 1);
  v_codigo text := nullif(upper(btrim(p_datos ->> 'codigo')), '');
  v_base text;
  n integer := 1;
  p record;
  s record;
  v_lote uuid;
  v_id uuid;
begin
  if not public.puede_registrar_recepcion() then
    raise exception 'Solo producción, almacén o el administrador registran recepciones.' using errcode = '42501';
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
  if v_tipo = 'soya' then
    if not exists (select 1 from public.productores where id = v_productor and activo) then
      raise exception 'Elija un productor activo.';
    end if;
  else
    v_productor := null;
    if v_proveedor is null or length(v_proveedor) < 2 then
      raise exception 'Escriba el proveedor del aditivo.';
    end if;
  end if;
  select * into p from public.productos where id = v_producto;
  if not found or not p.activo or p.tipo_material <> (case v_tipo when 'soya' then 'materia_prima' else 'aditivo' end) then
    raise exception '%', case v_tipo when 'soya' then 'Elija un producto de materia prima activo.' else 'Elija un aditivo activo.' end;
  end if;
  select * into s from public.silos where id = v_silo;
  if not found or not s.activo then
    raise exception 'Elija un silo activo.';
  end if;
  if s.producto_id is not null and s.producto_id <> v_producto then
    raise exception 'El silo % es para otro producto.', s.codigo;
  end if;
  if p.alergeno <> 'ninguno' and not s.admite_alergeno then
    raise exception 'El silo % no admite productos con alérgeno.', s.codigo;
  end if;
  if v_bruto is null or v_bruto < 1000 or v_bruto > 60000 then
    raise exception 'El peso bruto debe estar entre 1.000 y 60.000 kg.';
  end if;
  if v_tara is null or v_tara <= 0 or v_tara >= v_bruto then
    raise exception 'La tara debe ser mayor que cero y menor que el bruto.';
  end if;
  if v_humedad is null or v_humedad < 5 or v_humedad > 30 then
    raise exception 'La humedad debe estar entre 5 y 30 %%.';
  end if;
  if v_tipo = 'soya' and v_impurezas is null then
    raise exception 'Escriba las impurezas.';
  end if;
  if v_impurezas is not null and (v_impurezas < 0 or v_impurezas > 20) then
    raise exception 'Las impurezas deben estar entre 0 y 20 %%.';
  end if;

  -- Número: soya con el prefijo del producto (RS-DDMM-NN); aditivos RA-DDMM-NN entre todos los aditivos.
  if v_codigo is null and v_tipo = 'aditivo' then
    v_base := 'RA-' || to_char(v_dia, 'DDMM') || '-';
    while exists (select 1 from public.lotes_producidos where clase = 'aditivo' and codigo = v_base || lpad(n::text, 2, '0')) loop
      n := n + 1;
    end loop;
    v_codigo := v_base || lpad(n::text, 2, '0');
  end if;
  v_codigo := coalesce(v_codigo, public.sugerir_codigo_lote(v_producto, v_dia));
  if exists (select 1 from public.lotes_producidos where producto_id = v_producto and codigo = v_codigo) then
    raise exception 'Ya existe el lote %.', v_codigo using errcode = '23505';
  end if;

  insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen,
                                       kg_producidos, clase, silo_id, observaciones)
  values (v_producto, v_codigo, v_dia, 'granel', case v_tipo when 'soya' then 'liberado' else 'en_analisis' end, 'recepcion',
          v_bruto - v_tara, case v_tipo when 'soya' then 'materia_prima' else 'aditivo' end, v_silo,
          nullif(btrim(p_datos ->> 'observaciones'), ''))
  returning id into v_lote;
  insert into public.movimientos_lote (lote_id, tipo, kg) values (v_lote, 'recepcion', v_bruto - v_tara);

  insert into public.recepciones_planta (tipo, fecha, productor_id, proveedor, producto_id, guia, placa, chofer,
         bruto_kg, tara_kg, humedad_pct, impurezas_pct, danado_pct, humedad_base, impurezas_base,
         descuento_kg, silo_id, lote_id, observaciones)
  values (v_tipo, v_fecha, v_productor, case v_tipo when 'aditivo' then v_proveedor end, v_producto,
          nullif(btrim(p_datos ->> 'guia'), ''), upper(btrim(p_datos ->> 'placa')), nullif(btrim(p_datos ->> 'chofer'), ''),
          v_bruto, v_tara, v_humedad, v_impurezas, nullif(p_datos ->> 'danado_pct', '')::numeric, v_hb, v_ib,
          case v_tipo when 'soya' then public.descuento_recepcion(v_bruto - v_tara, v_humedad, v_impurezas, v_hb, v_ib) else 0 end,
          v_silo, v_lote, nullif(btrim(p_datos ->> 'observaciones'), ''))
  returning id into v_id;
  return v_id;
end $$;

-- ---------------------------------------------------------------------------
-- Rechazar un aditivo con motivo (administrador o producción; si no se consumió).
-- ---------------------------------------------------------------------------
create or replace function public.rechazar_aditivo(p_lote uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  l public.lotes_producidos;
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('produccion')) then
    raise exception 'Solo producción o el administrador rechazan aditivos.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_motivo)), 0) < 5 then
    raise exception 'Escriba por qué se rechaza el aditivo.';
  end if;
  select * into l from public.lotes_producidos where id = p_lote for update;
  if l.id is null or l.clase <> 'aditivo' then raise exception 'Ese lote no es un aditivo.'; end if;
  if l.estado = 'rechazado' then raise exception 'El aditivo ya está rechazado.'; end if;
  if l.saldo_kg <> l.kg_producidos then
    raise exception 'El aditivo % ya se usó: no se puede rechazar.', l.codigo;
  end if;
  perform public.cambiar_estado_lote(p_lote, 'rechazado', btrim(p_motivo), false);
end $$;

-- ---------------------------------------------------------------------------
-- Lote de apertura: inventario físico de materia prima o aditivo al arrancar.
-- p_datos: {producto_id, silo_id, kg, fecha?, codigo?, observaciones?}
-- ---------------------------------------------------------------------------
create or replace function public.registrar_lote_apertura(p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_producto uuid := (p_datos ->> 'producto_id')::uuid;
  v_silo uuid := (p_datos ->> 'silo_id')::uuid;
  v_kg numeric := (p_datos ->> 'kg')::numeric;
  v_dia date := coalesce(nullif(p_datos ->> 'fecha', '')::date, (now() at time zone 'America/La_Paz')::date);
  v_codigo text := nullif(upper(btrim(p_datos ->> 'codigo')), '');
  p record;
  s record;
  n integer := 1;
  v_lote uuid;
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('produccion')) then
    raise exception 'Solo producción o el administrador cargan lotes de apertura.' using errcode = '42501';
  end if;
  select * into p from public.productos where id = v_producto;
  if not found or not p.activo or p.tipo_material not in ('materia_prima', 'aditivo') then
    raise exception 'Elija una materia prima o un aditivo activo.';
  end if;
  select * into s from public.silos where id = v_silo;
  if not found or not s.activo then raise exception 'Elija un silo activo.'; end if;
  if s.producto_id is not null and s.producto_id <> v_producto then
    raise exception 'El silo % es para otro producto.', s.codigo;
  end if;
  if p.alergeno <> 'ninguno' and not s.admite_alergeno then
    raise exception 'El silo % no admite productos con alérgeno.', s.codigo;
  end if;
  if v_kg is null or v_kg <= 0 or v_kg > 5000000 then
    raise exception 'Escriba los kg (mayor que cero).';
  end if;
  if v_dia > (now() at time zone 'America/La_Paz')::date then
    raise exception 'La fecha de apertura no puede ser futura.';
  end if;
  if v_codigo is null then
    while exists (select 1 from public.lotes_producidos
                   where producto_id = v_producto and codigo = 'AP-' || to_char(v_dia, 'DDMM') || '-' || lpad(n::text, 2, '0')) loop
      n := n + 1;
    end loop;
    v_codigo := 'AP-' || to_char(v_dia, 'DDMM') || '-' || lpad(n::text, 2, '0');
  end if;
  if exists (select 1 from public.lotes_producidos where producto_id = v_producto and codigo = v_codigo) then
    raise exception 'Ya existe el lote %.', v_codigo using errcode = '23505';
  end if;
  insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen,
                                       kg_producidos, clase, silo_id, observaciones)
  values (v_producto, v_codigo, v_dia, 'granel', 'liberado', 'inventario_inicial', v_kg,
          case p.tipo_material when 'aditivo' then 'aditivo' else 'materia_prima' end, v_silo,
          coalesce(nullif(btrim(p_datos ->> 'observaciones'), ''), 'Lote de apertura (inventario físico)'))
  returning id into v_lote;
  insert into public.movimientos_lote (lote_id, tipo, kg) values (v_lote, 'inventario_inicial', v_kg);
  return v_lote;
end $$;

revoke execute on function public.rechazar_aditivo(uuid, text), public.registrar_lote_apertura(jsonb) from public, anon;
grant execute on function public.rechazar_aditivo(uuid, text), public.registrar_lote_apertura(jsonb) to authenticated;

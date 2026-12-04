-- Reversión de 20270303000100_recepcion_aditivos.sql (aditivos y lotes de apertura).
-- Se detiene si ya hay aditivos o lotes de apertura de planta, para no perder datos reales.
do $$ begin
  if exists (select 1 from public.lotes_producidos where clase = 'aditivo')
     or exists (select 1 from public.lotes_producidos where clase <> 'terminado' and origen = 'inventario_inicial') then
    raise exception 'Hay aditivos o lotes de apertura registrados: respáldelos antes de revertir.';
  end if;
end $$;
drop function if exists public.registrar_lote_apertura(jsonb);
drop function if exists public.rechazar_aditivo(uuid, text);
alter table public.recepciones_planta drop constraint if exists recepciones_planta_proveedor;
alter table public.recepciones_planta drop constraint if exists recepciones_planta_impurezas;
alter table public.recepciones_planta alter column impurezas_pct set not null;
drop trigger if exists lotes_producidos_rechazado_fijo on public.lotes_producidos;
drop function if exists public.trg_lote_rechazado_fijo();
alter table public.lotes_producidos drop constraint if exists lotes_producidos_rechazo_aditivo;
alter table public.lotes_producidos drop constraint lotes_producidos_estado_check;
alter table public.lotes_producidos add constraint lotes_producidos_estado_check
  check (estado in ('en_produccion', 'en_analisis', 'liberado', 'retenido'));
-- registrar_recepcion vuelve a la versión de 20270302000100 (solo soya).
create or replace function public.registrar_recepcion(p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_fecha timestamptz := coalesce((p_datos ->> 'fecha')::timestamptz, now());
  v_dia date := (v_fecha at time zone 'America/La_Paz')::date;
  v_productor uuid := (p_datos ->> 'productor_id')::uuid;
  v_producto uuid := (p_datos ->> 'producto_id')::uuid;
  v_silo uuid := (p_datos ->> 'silo_id')::uuid;
  v_bruto numeric := (p_datos ->> 'bruto_kg')::numeric;
  v_tara numeric := (p_datos ->> 'tara_kg')::numeric;
  v_humedad numeric := (p_datos ->> 'humedad_pct')::numeric;
  v_impurezas numeric := (p_datos ->> 'impurezas_pct')::numeric;
  v_hb numeric := coalesce((select valor::text::numeric from public.configuracion where clave = 'recepcion_humedad_base'), 13);
  v_ib numeric := coalesce((select valor::text::numeric from public.configuracion where clave = 'recepcion_impurezas_base'), 1);
  v_codigo text := nullif(upper(btrim(p_datos ->> 'codigo')), '');
  p record;
  s record;
  v_lote uuid;
  v_id uuid;
begin
  if not public.puede_registrar_recepcion() then
    raise exception 'Solo producción, almacén o el administrador registran recepciones.' using errcode = '42501';
  end if;
  if coalesce(p_datos ->> 'tipo', 'soya') <> 'soya' then
    raise exception 'Por ahora solo se registran recepciones de soya.';
  end if;
  if v_fecha > now() + interval '10 minutes' then
    raise exception 'La fecha de la recepción no puede ser futura.';
  end if;
  if v_fecha < now() - interval '7 days' then
    raise exception 'La recepción no puede ser de hace más de 7 días.';
  end if;
  if not exists (select 1 from public.productores where id = v_productor and activo) then
    raise exception 'Elija un productor activo.';
  end if;
  select * into p from public.productos where id = v_producto;
  if not found or not p.activo or p.tipo_material <> 'materia_prima' then
    raise exception 'Elija un producto de materia prima activo.';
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
  if v_impurezas is null or v_impurezas < 0 or v_impurezas > 20 then
    raise exception 'Las impurezas deben estar entre 0 y 20 %%.';
  end if;

  v_codigo := coalesce(v_codigo, public.sugerir_codigo_lote(v_producto, v_dia));
  if exists (select 1 from public.lotes_producidos where producto_id = v_producto and codigo = v_codigo) then
    raise exception 'Ya existe el lote %.', v_codigo using errcode = '23505';
  end if;

  insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen,
                                       kg_producidos, clase, silo_id, observaciones)
  values (v_producto, v_codigo, v_dia, 'granel', 'liberado', 'recepcion',
          v_bruto - v_tara, 'materia_prima', v_silo, nullif(btrim(p_datos ->> 'observaciones'), ''))
  returning id into v_lote;
  insert into public.movimientos_lote (lote_id, tipo, kg) values (v_lote, 'recepcion', v_bruto - v_tara);

  insert into public.recepciones_planta (tipo, fecha, productor_id, producto_id, guia, placa, chofer,
         bruto_kg, tara_kg, humedad_pct, impurezas_pct, danado_pct, humedad_base, impurezas_base,
         descuento_kg, silo_id, lote_id, observaciones)
  values ('soya', v_fecha, v_productor, v_producto, nullif(btrim(p_datos ->> 'guia'), ''),
          upper(btrim(p_datos ->> 'placa')), nullif(btrim(p_datos ->> 'chofer'), ''),
          v_bruto, v_tara, v_humedad, v_impurezas, nullif(p_datos ->> 'danado_pct', '')::numeric, v_hb, v_ib,
          public.descuento_recepcion(v_bruto - v_tara, v_humedad, v_impurezas, v_hb, v_ib),
          v_silo, v_lote, nullif(btrim(p_datos ->> 'observaciones'), ''))
  returning id into v_id;
  return v_id;
end $$;

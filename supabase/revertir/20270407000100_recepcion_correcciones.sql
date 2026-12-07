-- Reversión de 20270407000100_recepcion_correcciones.sql (RC0).
-- Vuelve a las funciones de R1 y quita versiones, uid, índices y reglas de silo.
-- Los movimientos «rechazo» pasan a «ajuste» (el saldo del aditivo rechazado sigue en 0).

drop trigger if exists silos_con_saldo on public.silos;
drop function if exists public.trg_silo_con_saldo();

update public.movimientos_lote set tipo = 'ajuste', motivo_tipo = 'otro' where tipo = 'rechazo';
alter table public.movimientos_lote drop constraint movimientos_lote_tipo_check;
alter table public.movimientos_lote add constraint movimientos_lote_tipo_check
  check (tipo in ('produccion', 'inventario_inicial', 'ajuste', 'carga', 'devolucion', 'recepcion', 'anulacion',
                  'consumo', 'anulacion_consumo', 'anulacion_envasado'));

create or replace function public.registrar_recepcion(p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_tipo text := coalesce(nullif(p_datos ->> 'tipo', ''), 'soya');
  v_fecha timestamptz := coalesce((p_datos ->> 'fecha')::timestamptz, now());
  v_dia date := (v_fecha at time zone 'America/La_Paz')::date;
  v_proveedor uuid := coalesce(nullif(p_datos ->> 'proveedor_id', ''), nullif(p_datos ->> 'productor_id', ''))::uuid;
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
  v_neto numeric;
  v_dh numeric;
  v_di numeric;
  v_kg_h numeric;
  v_kg_i numeric;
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
  if not exists (select 1 from public.proveedores pr
                   join public.proveedores_tipos pt on pt.proveedor_id = pr.id
                   join public.tipos_proveedor tp on tp.id = pt.tipo_id
                  where pr.id = v_proveedor and pr.activo and tp.activo and tp.recepcion = v_tipo) then
    raise exception '%', case v_tipo when 'soya' then 'Elija un proveedor activo de soya en grano.'
                                     else 'Elija un proveedor activo de aditivos.' end;
  end if;
  select * into p from public.productos where id = v_producto;
  if not found or not p.activo or p.tipo_material <> (case v_tipo when 'soya' then 'materia_prima' else 'aditivo' end) then
    raise exception '%', case v_tipo when 'soya' then 'Elija el tipo de soya.' else 'Elija el tipo de aditivo.' end;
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

  -- Descuento: tabla del producto; sin tabla, la fórmula de siempre (solo soya).
  v_neto := v_bruto - v_tara;
  v_dh := public.descuento_tabla(v_producto, 'humedad', v_humedad);
  v_di := public.descuento_tabla(v_producto, 'impurezas', v_impurezas);
  v_kg_h := case when v_dh is not null then v_neto * v_dh / 100
                 when v_tipo = 'soya' and v_humedad > v_hb then v_neto * (v_humedad - v_hb) / (100 - v_hb)
                 else 0 end;
  v_kg_i := case when v_di is not null then v_neto * v_di / 100
                 when v_tipo = 'soya' and v_impurezas > v_ib then v_neto * (v_impurezas - v_ib) / 100
                 else 0 end;

  -- Número: con el prefijo del producto (XX-DDMM-NN); aditivos sin prefijo propio RA-DDMM-NN.
  if v_codigo is null and v_tipo = 'aditivo' and p.prefijo_lote is null then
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
          v_neto, case v_tipo when 'soya' then 'materia_prima' else 'aditivo' end, v_silo,
          nullif(btrim(p_datos ->> 'observaciones'), ''))
  returning id into v_lote;
  insert into public.movimientos_lote (lote_id, tipo, kg) values (v_lote, 'recepcion', v_neto);

  insert into public.recepciones_planta (tipo, fecha, proveedor_id, producto_id, guia, placa, chofer,
         bruto_kg, tara_kg, humedad_pct, impurezas_pct, danado_pct, humedad_base, impurezas_base,
         descuento_kg, descuento_humedad_pct, descuento_impurezas_pct, silo_id, lote_id, observaciones)
  values (v_tipo, v_fecha, v_proveedor, v_producto,
          nullif(btrim(p_datos ->> 'guia'), ''), upper(btrim(p_datos ->> 'placa')), nullif(btrim(p_datos ->> 'chofer'), ''),
          v_bruto, v_tara, v_humedad, v_impurezas, nullif(p_datos ->> 'danado_pct', '')::numeric, v_hb, v_ib,
          round(v_kg_h + v_kg_i, 1), v_dh, v_di,
          v_silo, v_lote, nullif(btrim(p_datos ->> 'observaciones'), ''))
  returning id into v_id;
  return v_id;
end $$;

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
  select * into l from public.lotes_producidos where id = r.lote_id for update;
  if l.saldo_kg <> r.neto_kg then
    raise exception 'El lote % ya se usó: corríjalo con un ajuste en lugar de anular.', l.codigo;
  end if;
  insert into public.movimientos_lote (lote_id, tipo, kg, motivo)
  values (r.lote_id, 'anulacion', -r.neto_kg, 'Recepción anulada: ' || btrim(p_motivo));
  update public.recepciones_planta
     set anulada_en = now(), anulada_por = auth.uid(), motivo_anulacion = btrim(p_motivo)
   where id = p_id;
end $$;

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
  select * into p from public.productos where id = p_producto;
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
end $$;

drop function if exists public.silo_rechaza_producto(public.silos, public.productos, boolean);
drop function if exists public.sugerir_codigo_recepcion(uuid, date);

alter table public.recepciones_planta drop column descuentos_version_id;
drop function if exists public.foto_descuentos(uuid);
drop table public.descuentos_recepcion_versiones;

drop index if exists public.recepciones_planta_silo_idx;
drop index if exists public.recepciones_planta_tipo_idx;
drop index if exists public.recepciones_planta_placa_idx;
drop index if exists public.recepciones_planta_guia_idx;
drop index if exists public.lotes_producidos_silo_idx;

alter table public.recepciones_planta drop column uid;
alter table public.recepciones_planta drop constraint recepciones_planta_descuento_neto;
-- Límites de antes; NOT VALID para no fallar si ya hay aditivos de menos de 1.000 kg o humedad bajo 5 %.
alter table public.recepciones_planta drop constraint recepciones_planta_humedad_pct_check;
alter table public.recepciones_planta add constraint recepciones_planta_humedad_pct_check check (humedad_pct between 5 and 30) not valid;
alter table public.recepciones_planta drop constraint recepciones_planta_bruto_kg_check;
alter table public.recepciones_planta add constraint recepciones_planta_bruto_kg_check check (bruto_kg between 1000 and 60000) not valid;

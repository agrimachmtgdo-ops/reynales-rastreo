-- =============================================================================
-- Control de producción · RC0 Correcciones de la recepción de planta
-- Plan «Recepción de planta: revisión y plan de mejoras», aprobado por Ronald el
-- 2026-12-04 («Sí, con mis recomendaciones»). No cambia la forma de trabajar.
--
--  1. Un aditivo en cuarentena solo entra a un silo o tolva vacío (en un almacén
--     de sacos puede compartir lugar con otros lotes del mismo tipo).
--  2. Bruto y tara se redondean a 0,1 kg antes de calcular: el lote y la recepción
--     tienen el mismo neto (antes la anulación quedaba bloqueada).
--  3. Doble envío: la recepción lleva un identificador del formulario (uid); el
--     mismo envío repetido devuelve la recepción ya registrada.
--  4. Un aditivo rechazado deja su saldo en 0 (movimiento «rechazo»).
--  5. Un silo guarda un solo tipo mientras tenga saldo, aunque esté «libre»; no
--     se cambia de tipo ni deja de admitir alérgenos con grano de otro tipo dentro.
--  6. El descuento nunca pasa del neto.
--  7. Solo se anula una recepción cuyo lote no tuvo ningún otro movimiento.
--  8. Código de lote con año (RS-DDMMAA-NN) y sin choques entre dos recepciones
--     al mismo tiempo.
--  9. Límites por tipo: soya bruto desde 1.000 kg y humedad desde 5 %; aditivo
--     bruto desde 100 kg y humedad desde 2 %.
-- 10. Historial de la tabla de descuentos: cada guardado crea una versión y la
--     recepción guarda la versión que aplicó.
-- Además: índices de búsqueda (silo, tipo, placa, guía).
--
-- Al 2026-12-04 hay 0 recepciones y 0 lotes de planta: no se migran datos.
-- Reversión: supabase/revertir/20270407000100_recepcion_correcciones.sql
-- =============================================================================

-- ---------------------------------------------------------------------------
-- Columnas y límites
-- ---------------------------------------------------------------------------
alter table public.recepciones_planta drop constraint recepciones_planta_bruto_kg_check;
alter table public.recepciones_planta add constraint recepciones_planta_bruto_kg_check check (bruto_kg between 100 and 60000);
alter table public.recepciones_planta drop constraint recepciones_planta_humedad_pct_check;
alter table public.recepciones_planta add constraint recepciones_planta_humedad_pct_check check (humedad_pct between 2 and 30);
alter table public.recepciones_planta add constraint recepciones_planta_descuento_neto check (descuento_kg <= bruto_kg - tara_kg);
alter table public.recepciones_planta add column uid uuid unique;
comment on column public.recepciones_planta.uid is 'Identificador del formulario: el mismo envío repetido no crea otra recepción.';

alter table public.movimientos_lote drop constraint movimientos_lote_tipo_check;
alter table public.movimientos_lote add constraint movimientos_lote_tipo_check
  check (tipo in ('produccion', 'inventario_inicial', 'ajuste', 'carga', 'devolucion', 'recepcion', 'anulacion',
                  'consumo', 'anulacion_consumo', 'anulacion_envasado', 'rechazo'));

create index recepciones_planta_silo_idx on public.recepciones_planta (silo_id, fecha desc);
create index recepciones_planta_tipo_idx on public.recepciones_planta (tipo, fecha desc);
create index recepciones_planta_placa_idx on public.recepciones_planta (placa, fecha desc);
create index recepciones_planta_guia_idx on public.recepciones_planta (guia) where guia is not null;
create index lotes_producidos_silo_idx on public.lotes_producidos (silo_id) where saldo_kg > 0;

-- ---------------------------------------------------------------------------
-- 10. Versiones de la tabla de descuentos
-- ---------------------------------------------------------------------------
create table public.descuentos_recepcion_versiones (
  id           uuid primary key default gen_random_uuid(),
  producto_id  uuid not null references public.productos (id) on delete cascade,
  version      integer not null check (version > 0),
  datos        jsonb not null,
  guardado_por uuid references public.usuarios (id) on delete set null default auth.uid(),
  guardado_en  timestamptz not null default now(),
  unique (producto_id, version)
);
comment on table public.descuentos_recepcion_versiones is
  'Cada guardado de la tabla de descuentos de un producto: rangos, topes y líneas tal como quedaron.';
alter table public.descuentos_recepcion_versiones enable row level security;
create policy descuentos_recepcion_versiones_leer on public.descuentos_recepcion_versiones
  for select to authenticated using (public.es_personal());
revoke all on public.descuentos_recepcion_versiones from anon;
revoke insert, update, delete on public.descuentos_recepcion_versiones from authenticated;

alter table public.recepciones_planta
  add column descuentos_version_id uuid references public.descuentos_recepcion_versiones (id) on delete restrict;
comment on column public.recepciones_planta.descuentos_version_id is 'Versión de la tabla de descuentos que aplicó (null = sin tabla guardada).';

-- Foto de la tabla actual de un producto.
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

-- Versión 1 de los productos que ya tienen tabla, topes o líneas.
insert into public.descuentos_recepcion_versiones (producto_id, version, datos, guardado_por)
select p.id, 1, public.foto_descuentos(p.id), null
  from public.productos p
 where p.tipo_material in ('materia_prima', 'aditivo')
   and (p.recepcion_humedad_tope is not null or p.recepcion_impurezas_tope is not null
        or exists (select 1 from public.descuentos_recepcion d where d.producto_id = p.id)
        or exists (select 1 from public.lineas_materia_prima l where l.producto_id = p.id));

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

-- ---------------------------------------------------------------------------
-- 8. Código de lote de recepción con año: PREFIJO-DDMMAA-NN, sin repetir en
--    ningún lote. Aditivo sin prefijo propio: RA. Sugerencia para la pantalla.
-- ---------------------------------------------------------------------------
create or replace function public.sugerir_codigo_recepcion(p_producto uuid, p_fecha date)
returns text language plpgsql stable security definer
set search_path = public as $$
declare
  p record;
  v_prefijo text;
  v_base text;
  n integer := 1;
begin
  if not public.es_personal() then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  select * into p from public.productos where id = p_producto;
  if not found then return null; end if;
  v_prefijo := coalesce(p.prefijo_lote,
                        case when p.tipo_material = 'aditivo' then 'RA' end,
                        (select nullif(upper(left(string_agg(left(w, 1), '' order by o), 6)), '')
                           from unnest(regexp_split_to_array(translate(p.nombre, 'áéíóúÁÉÍÓÚñÑ', 'aeiouAEIOUnN'), '[^A-Za-z]+'))
                                with ordinality as t(w, o) where length(w) > 2),
                        'L');
  v_base := v_prefijo || '-' || to_char(coalesce(p_fecha, (now() at time zone 'America/La_Paz')::date), 'DDMMYY') || '-';
  while exists (select 1 from public.lotes_producidos where codigo = v_base || lpad(n::text, 2, '0')) loop
    n := n + 1;
  end loop;
  return v_base || lpad(n::text, 2, '0');
end $$;
revoke execute on function public.sugerir_codigo_recepcion(uuid, date) from public, anon;
grant execute on function public.sugerir_codigo_recepcion(uuid, date) to authenticated;

-- ---------------------------------------------------------------------------
-- 1 y 5. ¿El silo puede recibir este producto? Devuelve el motivo si no puede.
-- ---------------------------------------------------------------------------
create or replace function public.silo_rechaza_producto(s public.silos, p public.productos, p_cuarentena boolean)
returns text language plpgsql stable security definer
set search_path = public as $$
declare
  v_otro text;
begin
  if s.producto_id is not null and s.producto_id <> p.id then
    return format('El silo %s es para otro tipo de producto.', s.codigo);
  end if;
  if p.alergeno <> 'ninguno' and not s.admite_alergeno then
    return format('El silo %s no admite productos con alérgeno.', s.codigo);
  end if;
  select pr.nombre into v_otro
    from public.lotes_producidos l join public.productos pr on pr.id = l.producto_id
   where l.silo_id = s.id and l.saldo_kg > 0 and l.producto_id <> p.id
   limit 1;
  if v_otro is not null then
    return format('El silo %s todavía tiene %s: cada silo guarda un solo tipo mientras tenga saldo.', s.codigo, v_otro);
  end if;
  if p_cuarentena and s.tipo <> 'almacen'
     and exists (select 1 from public.lotes_producidos where silo_id = s.id and saldo_kg > 0) then
    return format('El silo %s ya tiene producto: un aditivo en cuarentena va a un silo vacío o a un almacén de sacos, para no mezclarlo antes de liberarlo.', s.codigo);
  end if;
  return null;
end $$;
revoke execute on function public.silo_rechaza_producto(public.silos, public.productos, boolean) from public, anon, authenticated;

-- 5. Un silo con saldo no cambia de tipo ni deja de admitir alérgenos con alérgeno dentro.
create or replace function public.trg_silo_con_saldo()
returns trigger language plpgsql
set search_path = public as $$
declare
  v_otro text;
begin
  if new.producto_id is not null and new.producto_id is distinct from old.producto_id then
    select p.nombre into v_otro
      from public.lotes_producidos l join public.productos p on p.id = l.producto_id
     where l.silo_id = new.id and l.saldo_kg > 0 and l.producto_id <> new.producto_id
     limit 1;
    if v_otro is not null then
      raise exception 'El silo % todavía tiene %: vacíelo antes de asignarle otro tipo.', new.codigo, v_otro;
    end if;
  end if;
  if old.admite_alergeno and not new.admite_alergeno then
    select p.nombre into v_otro
      from public.lotes_producidos l join public.productos p on p.id = l.producto_id
     where l.silo_id = new.id and l.saldo_kg > 0 and p.alergeno <> 'ninguno'
     limit 1;
    if v_otro is not null then
      raise exception 'El silo % todavía tiene % (con alérgeno): vacíelo antes de quitarle «Admite alérgeno».', new.codigo, v_otro;
    end if;
  end if;
  return new;
end $$;
create trigger silos_con_saldo before update of producto_id, admite_alergeno on public.silos
  for each row execute function public.trg_silo_con_saldo();

-- ---------------------------------------------------------------------------
-- Registrar recepción (1, 2, 3, 5, 6, 8, 9, 10)
-- p_datos: {uid?, tipo, proveedor_id, producto_id, fecha?, guia?, placa, chofer?, bruto_kg, tara_kg,
--           humedad_pct, impurezas_pct (soya), danado_pct?, silo_id, codigo?, observaciones?}
-- ---------------------------------------------------------------------------
create or replace function public.registrar_recepcion(p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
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
  if v_bruto is null or v_bruto < v_bruto_min or v_bruto > 60000 then
    raise exception 'El peso bruto debe estar entre % y 60.000 kg.', case v_tipo when 'soya' then '1.000' else '100' end;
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
end $$;

-- ---------------------------------------------------------------------------
-- 7. Anular: solo si el lote no tuvo ningún movimiento aparte de la recepción.
-- ---------------------------------------------------------------------------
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

-- ---------------------------------------------------------------------------
-- 4. Rechazar un aditivo: estado «rechazado» y saldo en 0.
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
  if l.saldo_kg <> l.kg_producidos
     or exists (select 1 from public.movimientos_lote where lote_id = p_lote and tipo not in ('recepcion', 'inventario_inicial')) then
    raise exception 'El aditivo % ya se usó: no se puede rechazar.', l.codigo;
  end if;
  insert into public.movimientos_lote (lote_id, tipo, kg, motivo)
  values (p_lote, 'rechazo', -l.saldo_kg, 'Aditivo rechazado: ' || btrim(p_motivo));
  perform public.cambiar_estado_lote(p_lote, 'rechazado', btrim(p_motivo), false);
end $$;

-- ---------------------------------------------------------------------------
-- Lote de apertura: mismas reglas de silo (5).
-- ---------------------------------------------------------------------------
create or replace function public.registrar_lote_apertura(p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_producto uuid := (p_datos ->> 'producto_id')::uuid;
  v_silo uuid := (p_datos ->> 'silo_id')::uuid;
  v_kg numeric := round((p_datos ->> 'kg')::numeric, 1);
  v_dia date := coalesce(nullif(p_datos ->> 'fecha', '')::date, (now() at time zone 'America/La_Paz')::date);
  v_codigo text := nullif(upper(btrim(p_datos ->> 'codigo')), '');
  v_motivo text;
  p public.productos;
  s public.silos;
  n integer := 1;
  v_lote uuid;
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('produccion')) then
    raise exception 'Solo producción o el administrador cargan lotes de apertura.' using errcode = '42501';
  end if;
  select * into p from public.productos where id = v_producto;
  if p.id is null or not p.activo or p.tipo_material not in ('materia_prima', 'aditivo') then
    raise exception 'Elija una materia prima o un aditivo activo.';
  end if;
  select * into s from public.silos where id = v_silo for update;
  if s.id is null or not s.activo then raise exception 'Elija un silo activo.'; end if;
  v_motivo := public.silo_rechaza_producto(s, p, false);
  if v_motivo is not null then raise exception '%', v_motivo; end if;
  if v_kg is null or v_kg <= 0 or v_kg > 5000000 then
    raise exception 'Escriba los kg (mayor que cero).';
  end if;
  if v_dia > (now() at time zone 'America/La_Paz')::date then
    raise exception 'La fecha de apertura no puede ser futura.';
  end if;
  perform pg_advisory_xact_lock(hashtext('lote_recepcion:' || v_dia::text));
  if v_codigo is null then
    while exists (select 1 from public.lotes_producidos
                   where codigo = 'AP-' || to_char(v_dia, 'DDMMYY') || '-' || lpad(n::text, 2, '0')) loop
      n := n + 1;
    end loop;
    v_codigo := 'AP-' || to_char(v_dia, 'DDMMYY') || '-' || lpad(n::text, 2, '0');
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

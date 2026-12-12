-- =============================================================================
-- Fase 0 · Parte D: recepción configurable por producto (plan aprobado por Ronald el 12-dic-2026).
--
-- La planta de Monteagudo recibirá maní descascarado, sésamo, poroto y mungo, muchas veces en entregas
-- chicas de productores (sacos, báscula de plataforma). Hasta ahora la recepción tenía la soya escrita
-- en el código. Con esta migración:
--
--  1 · Tipo de recepción: sale del producto (tipo de material) y de un catálogo nuevo, tipos_recepcion
--      (materia_prima, aditivo, otro). recepciones_planta.tipo y tipos_proveedor.recepcion dejan de
--      admitir 'soya': los datos existentes pasan de 'soya' a 'materia_prima' (mismo significado). Las
--      funciones siguen aceptando 'soya' como nombre antiguo de 'materia_prima'.
--  2 · Rubros de calidad por producto (rubros_recepcion): qué se mide, unidad, mínimo y máximo válidos,
--      si es obligatorio, su tope de alerta (solo avisa) y su máximo para aceptar (maximo_aceptar: sobre él la
--      recepción no se puede «aceptar» sin condición, como el máximo de la tabla de castigos). La tabla de castigos
--      también admite los rubros propios del producto. En materia prima la humedad es siempre obligatoria. Cada producto de materia prima existente queda con los rubros
--      de hoy (humedad, impurezas, dañado, inmaduro, partido, dañado por calor, otros colores y
--      enfermedades); cada aditivo, con humedad e impurezas. Un producto sin rubros usa esos mismos por
--      omisión. Los rubros nuevos (por ejemplo aflatoxina) se guardan en recepciones_planta.calidad.
--  3 · Clases o calibres por producto (clases_producto). La soya conserva C-1, C-2, C-3 y sus mezclas,
--      con la regla de siempre escrita en el catálogo (clases_tamano() no cambia). La recepción puede
--      guardar la clase o calibre declarado (clase_id), si el producto tiene clases.
--  4 · Entregas pequeñas: número de sacos (también en camión) y recepción en báscula de plataforma con una
--      o varias pesadas (pesadas_recepcion). Solo para productos marcados «se recibe en sacos»
--      (productos.recepcion_plataforma). La recepción de camión en dos pesadas no cambia.
--
-- La soya en Yacuiba funciona igual: mismos pesos, descuentos (descuentos_recepcion, castigos o fórmula
-- sobre la base), grado, decisión, alertas y estado. Las pruebas 420 y 421 lo comparan.
-- Lo fijo de la soya en producción (mermas, presentaciones, envasado, clase_tamano de los productos) no se toca.
-- Orden de publicación: primero el panel (funciona con la base de antes y con la de después), después esta
-- migración. El panel anterior no funciona con la base nueva (busca tipo 'soya').
-- No borra datos. Reversión: supabase/revertir/20271003000100_recepcion_configurable.sql
-- =============================================================================

-- ---------------------------------------------------------------------------
-- 1 · Catálogo de tipos de recepción
-- ---------------------------------------------------------------------------
create table public.tipos_recepcion (
  codigo text primary key check (codigo ~ '^[a-z][a-z_]{1,29}$'),
  nombre text not null check (length(btrim(nombre)) between 2 and 40),
  orden  integer not null default 0
);
comment on table public.tipos_recepcion is
  'Tipos de recepción en planta: materia_prima (grano que se procesa), aditivo (entra en cuarentena) y otro.';
insert into public.tipos_recepcion (codigo, nombre, orden) values
  ('materia_prima', 'Materia prima', 1), ('aditivo', 'Aditivo', 2), ('otro', 'Otro material', 3);
alter table public.tipos_recepcion enable row level security;
create policy tipos_recepcion_leer on public.tipos_recepcion for select to authenticated using (public.es_personal());
revoke all on public.tipos_recepcion from anon;
revoke insert, update, delete, truncate on public.tipos_recepcion from authenticated;

-- Recepciones: 'soya' → 'materia_prima'.
alter table public.recepciones_planta drop constraint recepciones_planta_tipo_check;
update public.recepciones_planta set tipo = 'materia_prima' where tipo = 'soya';
alter table public.recepciones_planta alter column tipo set default 'materia_prima';
alter table public.recepciones_planta add constraint recepciones_planta_tipo_fkey
  foreign key (tipo) references public.tipos_recepcion (codigo);
comment on column public.recepciones_planta.tipo is 'Tipo de recepción (tipos_recepcion): materia_prima o aditivo. Antes de 2026-12 la materia prima se llamaba «soya».';

-- Tipos de proveedor: 'soya' → 'materia_prima'.
alter table public.tipos_proveedor drop constraint tipos_proveedor_recepcion_check;
update public.tipos_proveedor set recepcion = 'materia_prima' where recepcion = 'soya';
alter table public.tipos_proveedor add constraint tipos_proveedor_recepcion_fkey
  foreign key (recepcion) references public.tipos_recepcion (codigo);

-- 'soya' (nombre antiguo) → 'materia_prima'; vacío → null.
create or replace function public.tipo_recepcion_normal(p text)
returns text language sql immutable
set search_path = public as $$
  select case when btrim(p) = 'soya' then 'materia_prima' else nullif(btrim(p), '') end
$$;

-- Texto → número para los datos de la recepción: vacío → null; lo que no es un número (letras, «12,5», NaN,
-- infinito) → el mensaje en español que se pasa, en vez del error crudo de Postgres.
create or replace function public.numero_recepcion(p_texto text, p_mensaje text)
returns numeric language plpgsql immutable
set search_path = public as $$
declare
  v numeric;
begin
  if nullif(btrim(p_texto), '') is null then return null; end if;
  begin
    v := btrim(p_texto)::numeric;
  exception when invalid_text_representation or numeric_value_out_of_range then
    raise exception '%', p_mensaje;
  end;
  if v = 'NaN'::numeric or v = 'Infinity'::numeric or v = '-Infinity'::numeric then
    raise exception '%', p_mensaje;
  end if;
  return v;
end $$;

-- Lo mismo para un número entero (sacos): con decimales también da el mensaje.
create or replace function public.entero_recepcion(p_texto text, p_mensaje text)
returns integer language plpgsql immutable
set search_path = public as $$
declare
  v numeric := public.numero_recepcion(p_texto, p_mensaje);
begin
  if v is null then return null; end if;
  if v <> trunc(v) or abs(v) > 2147483647 then
    raise exception '%', p_mensaje;
  end if;
  return v::integer;
end $$;

-- ---------------------------------------------------------------------------
-- 2 · Rubros de calidad por producto
-- ---------------------------------------------------------------------------
create table public.rubros_recepcion (
  id          uuid primary key default gen_random_uuid(),
  producto_id uuid not null references public.productos (id) on delete cascade,
  rubro       text not null check (rubro ~ '^[a-z][a-z0-9_]{1,29}$'),
  nombre      text not null check (length(btrim(nombre)) between 2 and 40),
  unidad      text not null default '%' check (length(btrim(unidad)) between 1 and 10),
  minimo      numeric(10, 3) not null default 0,
  maximo      numeric(10, 3) not null default 100,
  obligatorio boolean not null default false,
  tope_alerta numeric(10, 3),
  maximo_aceptar numeric(10, 3),
  orden       integer not null default 0,
  activo      boolean not null default true,
  unique (producto_id, rubro),
  constraint rubros_recepcion_rango check (minimo < maximo),
  constraint rubros_recepcion_tope check (tope_alerta is null or tope_alerta between minimo and maximo),
  constraint rubros_recepcion_maximo_aceptar check (maximo_aceptar is null or maximo_aceptar between minimo and maximo)
);
comment on table public.rubros_recepcion is
  'Qué se mide en la muestra de cada producto de recepción: unidad, rango válido, si es obligatorio, tope de alerta (solo avisa) y máximo para aceptar (sobre él: aceptar con condición o rechazar).';
comment on column public.rubros_recepcion.maximo_aceptar is
  'Sobre este valor la recepción no se puede «Aceptar» sin condición (igual que el máximo de la tabla de castigos). Vacío = el rubro no decide.';
comment on column public.rubros_recepcion.rubro is
  'Código. humedad, impurezas, danado, inmaduro, partido, calor, otros_colores y enfermedades se guardan en sus columnas *_pct; los demás en recepciones_planta.calidad.';
alter table public.rubros_recepcion enable row level security;
create policy rubros_recepcion_leer on public.rubros_recepcion for select to authenticated using (public.es_personal());
revoke all on public.rubros_recepcion from anon;
revoke insert, update, delete, truncate on public.rubros_recepcion from authenticated;

-- Rubros por omisión (los de hoy): materia prima = los 8 de la soya; aditivo = humedad e impurezas.
create or replace function public.rubros_por_omision(p_tipo text, p_humedad_tope numeric, p_impurezas_tope numeric)
returns table (rubro text, nombre text, unidad text, minimo numeric, maximo numeric, obligatorio boolean, tope_alerta numeric, orden integer)
language sql immutable
set search_path = public as $$
  select * from (values
    ('humedad', 'Humedad', '%', 5::numeric, 30::numeric, true, p_humedad_tope, 1),
    ('impurezas', 'Impurezas', '%', 0::numeric, 20::numeric, true, p_impurezas_tope, 2),
    ('danado', 'Dañado', '%', 0::numeric, 100::numeric, false, null::numeric, 3),
    ('inmaduro', 'Inmaduro', '%', 0::numeric, 100::numeric, false, null::numeric, 4),
    ('partido', 'Partido', '%', 0::numeric, 100::numeric, false, null::numeric, 5),
    ('calor', 'Dañado por calor', '%', 0::numeric, 100::numeric, false, null::numeric, 6),
    ('otros_colores', 'Otros colores', '%', 0::numeric, 100::numeric, false, null::numeric, 7),
    ('enfermedades', 'Enfermedades', '%', 0::numeric, 100::numeric, false, null::numeric, 8)
  ) v (rubro, nombre, unidad, minimo, maximo, obligatorio, tope_alerta, orden)
   where coalesce(p_tipo, 'materia_prima') = 'materia_prima'
  union all
  select * from (values
    ('humedad', 'Humedad', '%', 2::numeric, 30::numeric, true, p_humedad_tope, 1),
    ('impurezas', 'Impurezas', '%', 0::numeric, 20::numeric, false, p_impurezas_tope, 2)
  ) v (rubro, nombre, unidad, minimo, maximo, obligatorio, tope_alerta, orden)
   where p_tipo = 'aditivo'
$$;

-- Productos de hoy: sus rubros de siempre (el tope de alerta sale de recepcion_humedad_tope / impurezas_tope).
insert into public.rubros_recepcion (producto_id, rubro, nombre, unidad, minimo, maximo, obligatorio, tope_alerta, orden)
select p.id, d.rubro, d.nombre, d.unidad, d.minimo, d.maximo, d.obligatorio, d.tope_alerta, d.orden
  from public.productos p
  cross join lateral public.rubros_por_omision(p.tipo_material, p.recepcion_humedad_tope, p.recepcion_impurezas_tope) d
 where p.tipo_material in ('materia_prima', 'aditivo');

-- Rubros vigentes de cada producto: los suyos (activos) o, si no tiene ninguno, los de omisión de su tipo.
create or replace function public.rubros_de_recepcion(p_productos uuid[])
returns table (producto_id uuid, rubro text, nombre text, unidad text, minimo numeric, maximo numeric,
               obligatorio boolean, tope_alerta numeric, orden integer, maximo_aceptar numeric)
language sql stable security definer
set search_path = public as $$
  select r.producto_id, r.rubro, r.nombre, r.unidad, r.minimo, r.maximo, r.obligatorio, r.tope_alerta, r.orden, r.maximo_aceptar
    from public.rubros_recepcion r
   where r.producto_id = any (p_productos) and r.activo and public.es_personal()
  union all
  select p.id, d.rubro, d.nombre, d.unidad, d.minimo, d.maximo, d.obligatorio, d.tope_alerta, d.orden, null::numeric
    from public.productos p
    cross join lateral public.rubros_por_omision(case p.tipo_material when 'aditivo' then 'aditivo' else 'materia_prima' end,
                                                 p.recepcion_humedad_tope, p.recepcion_impurezas_tope) d
   where p.id = any (p_productos) and p.tipo_material in ('materia_prima', 'aditivo') and public.es_personal()
     and not exists (select 1 from public.rubros_recepcion r where r.producto_id = p.id)
$$;

-- El tope de humedad e impurezas que se edita en la tabla de descuentos queda igual en los rubros.
create or replace function public.trg_productos_tope_rubros()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  rb record;
  v_tope numeric;
begin
  -- Un tope fuera del rango de la muestra del producto: mensaje claro (no el error del CHECK de rubros_recepcion).
  for rb in select rubro, minimo, maximo, unidad from public.rubros_recepcion
             where producto_id = new.id and rubro in ('humedad', 'impurezas') loop
    v_tope := case rb.rubro when 'humedad' then new.recepcion_humedad_tope else new.recepcion_impurezas_tope end;
    if v_tope is not null and (v_tope < rb.minimo or v_tope > rb.maximo) then
      raise exception 'El tope de alerta de % (% %%) queda fuera del rango de la muestra de % (% a % %%). Elija un tope dentro de ese rango o cambie el rango en Materias primas → «Editar muestra».',
        case rb.rubro when 'humedad' then 'la humedad' else 'las impurezas' end,
        replace(trim_scale(v_tope)::text, '.', ','), new.nombre,
        replace(trim_scale(rb.minimo)::text, '.', ','), replace(trim_scale(rb.maximo)::text, '.', ',');
    end if;
  end loop;
  update public.rubros_recepcion
     set tope_alerta = case rubro when 'humedad' then new.recepcion_humedad_tope else new.recepcion_impurezas_tope end
   where producto_id = new.id and rubro in ('humedad', 'impurezas')
     and tope_alerta is distinct from (case rubro when 'humedad' then new.recepcion_humedad_tope else new.recepcion_impurezas_tope end);
  return new;
end $$;
create trigger productos_tope_rubros after update of recepcion_humedad_tope, recepcion_impurezas_tope on public.productos
  for each row execute function public.trg_productos_tope_rubros();

-- La tabla de castigos puede usar los rubros propios del producto (por ejemplo, aflatoxina en ppb, con su máximo).
-- guardar_descuentos_recepcion revisa que el rubro esté en la muestra del producto y dentro de su rango.
-- Los castigos de la soya no cambian: mismos rubros, valores y redondeo (maximo pasa a numeric sin escala fija:
-- los valores guardados conservan su escala, 25.0 sigue siendo 25.0).
alter table public.castigos_recepcion drop constraint castigos_recepcion_rubro_check;
alter table public.castigos_recepcion add constraint castigos_recepcion_rubro_check check (rubro ~ '^[a-z][a-z0-9_]{1,29}$');
alter table public.castigos_recepcion drop constraint castigos_recepcion_maximo_check;
alter table public.castigos_recepcion alter column maximo type numeric;
alter table public.castigos_recepcion add constraint castigos_recepcion_maximo_check check (maximo is null or maximo >= 0);

-- Guardar tabla de descuentos: igual que antes (20270515000100) para los 8 rubros de siempre (mismos rangos,
-- redondeo y mensajes: la soya no cambia). Ahora también acepta los rubros propios de la muestra del producto
-- (por ejemplo, aflatoxina en ppb): sus tramos y su máximo van dentro del rango del rubro y se redondean a 3 decimales.
-- p_datos: {humedad_tope?, impurezas_tope?, humedad: [{desde, pct}], impurezas: [{desde, pct}],
--           castigos?: [{rubro, tramos: [{desde, relacion}], maximo?, obligatorio?}], lineas: [uuid]}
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
  v_fijo boolean;
  v_rnombre text;
  v_rmin numeric;
  v_rmax numeric;
  v_runi text;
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
    raise exception 'La tabla de castigos por rubro es para la materia prima.';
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
      v_fijo := v_nombre is not null;
      if not v_fijo then
        -- Rubro propio del producto (por ejemplo, aflatoxina): debe estar en su muestra; usa su rango y unidad.
        v_rnombre := null;
        select x.nombre, x.unidad, x.minimo, x.maximo into v_rnombre, v_runi, v_rmin, v_rmax
          from public.rubros_de_recepcion(array[p_producto]) x where x.rubro = v_rubro;
        if v_rubro is null or v_rubro !~ '^[a-z][a-z0-9_]{1,29}$' then
          raise exception 'Rubro no válido: %.', coalesce(v_rubro, '—');
        end if;
        if v_rnombre is null then
          raise exception 'El rubro «%» no está en la muestra del producto: agréguelo primero en «Editar muestra».', v_rubro;
        end if;
        v_nombre := v_rnombre;
      end if;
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
        if v_fijo then
          if v_desde < 0 or v_desde > 100 then raise exception 'La tolerancia o tramo de % va de 0 a 100 %%.', v_nombre; end if;
        elsif v_desde < v_rmin or v_desde > v_rmax then
          raise exception 'La tolerancia o tramo de % va de % a % %.', v_nombre,
            replace(trim_scale(v_rmin)::text, '.', ','), replace(trim_scale(v_rmax)::text, '.', ','), v_runi;
        end if;
        if v_rel < 0 or v_rel > 10 then raise exception 'La relación de % va de 0 a 10 por punto.', v_nombre; end if;
        if v_ant is not null and v_desde <= v_ant then
          raise exception 'Los tramos de % deben ir de menor a mayor.', v_nombre;
        end if;
        v_ant := v_desde;
      end loop;
      v_max := nullif(r ->> 'maximo', '')::numeric;
      if v_fijo and v_max is not null and (v_max > 100 or v_max <= ((r -> 'tramos' -> 0) ->> 'desde')::numeric) then
        raise exception 'El máximo de % debe ser mayor que su tolerancia y hasta 100 %%.', v_nombre;
      end if;
      if not v_fijo and v_max is not null and (v_max > v_rmax or v_max <= ((r -> 'tramos' -> 0) ->> 'desde')::numeric) then
        raise exception 'El máximo de % debe ser mayor que su tolerancia y hasta % %.', v_nombre,
          replace(trim_scale(v_rmax)::text, '.', ','), v_runi;
      end if;
      insert into public.castigos_recepcion (producto_id, rubro, tramos, maximo, obligatorio)
      values (p_producto, v_rubro,
              (select jsonb_agg(jsonb_build_object('desde', round((x ->> 'desde')::numeric, case when v_fijo then 1 else 3 end),
                                                   'relacion', round((x ->> 'relacion')::numeric, 3))
                                order by (x ->> 'desde')::numeric)
                 from jsonb_array_elements(r -> 'tramos') x),
              round(v_max, case when v_fijo then 1 else 3 end), coalesce((r ->> 'obligatorio')::boolean, false));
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
revoke execute on function public.guardar_descuentos_recepcion(uuid, jsonb) from public, anon;
grant execute on function public.guardar_descuentos_recepcion(uuid, jsonb) to authenticated;

-- ---------------------------------------------------------------------------
-- 3 · Clases o calibres por producto
-- ---------------------------------------------------------------------------
create table public.clases_producto (
  id          uuid primary key default gen_random_uuid(),
  producto_id uuid not null references public.productos (id) on delete cascade,
  codigo      text not null check (length(btrim(codigo)) between 1 and 20),
  nombre      text check (nombre is null or length(btrim(nombre)) between 1 and 60),
  regla       text check (regla is null or length(btrim(regla)) between 1 and 300),
  orden       integer not null default 0,
  activo      boolean not null default true,
  unique (producto_id, codigo)
);
comment on table public.clases_producto is
  'Clases o calibres de cada producto (ej. soya C-1, C-2, C-3; maní 38/42). La recepción guarda la clase declarada.';
alter table public.clases_producto enable row level security;
create policy clases_producto_leer on public.clases_producto for select to authenticated using (public.es_personal());
revoke all on public.clases_producto from anon;
revoke insert, update, delete, truncate on public.clases_producto from authenticated;

-- La soya: cada familia (producto base) que ya usa clases de tamaño recibe las seis de la ficha IR-FT-001,
-- con su regla escrita (la misma de clases_tamano(), que no cambia). Esas familias son productos terminados
-- (las variantes de soya que se venden): quedan como el catálogo escrito de sus clases, pero la recepción no las
-- ofrece ni las acepta, porque solo usa clases de productos de materia prima o aditivo (el suyo o su base).
insert into public.clases_producto (producto_id, codigo, regla, orden)
select f.familia, c.codigo, c.regla, c.orden
  from (select distinct coalesce(p.producto_base_id, p.id) as familia
          from public.productos p where p.clase_tamano is not null) f
  cross join (values
    ('C-1', 'Más de 80 % de grano C-1', 1),
    ('C-2', 'Más de 80 % de grano C-2', 2),
    ('C-3', 'Más de 80 % de grano C-3', 3),
    ('C-1:C-2', 'C-1 + C-2 de 70 % o más, con C-1 mayor o igual que C-2', 4),
    ('C-2:C-1', 'C-1 + C-2 de 70 % o más, con C-2 mayor que C-1', 5),
    ('C-2:C-3', 'C-2 + C-3 de 80 % o más, con C-3 de 30 % o menos', 6)
  ) c (codigo, regla, orden);

-- ---------------------------------------------------------------------------
-- 4 · Recepciones: sacos, báscula de plataforma, clase y rubros nuevos
-- ---------------------------------------------------------------------------
alter table public.productos add column recepcion_plataforma boolean not null default false;
comment on column public.productos.recepcion_plataforma is
  'Se recibe en sacos: la recepción ofrece la báscula de plataforma (una o varias pesadas) y el número de sacos.';

alter table public.recepciones_planta
  add column pesaje   text not null default 'camion' check (pesaje in ('camion', 'plataforma')),
  add column sacos    integer check (sacos is null or sacos between 1 and 100000),
  add column clase_id uuid references public.clases_producto (id) on delete restrict,
  add column calidad  jsonb not null default '{}' check (jsonb_typeof(calidad) = 'object');
comment on column public.recepciones_planta.pesaje is
  'camion = dos pesadas en la báscula de camiones (entrada y salida); plataforma = sacos en báscula de plataforma (pesadas_recepcion).';
comment on column public.recepciones_planta.calidad is 'Valores de los rubros que no tienen columna propia (ej. {"aflatoxina": 4.2}).';
create index recepciones_planta_clase_idx on public.recepciones_planta (clase_id) where clase_id is not null;

-- En plataforma: el bruto puede ser chico, la tara puede ser 0 (sin envase) y la placa es opcional.
alter table public.recepciones_planta drop constraint recepciones_planta_bruto_kg_check;
alter table public.recepciones_planta add constraint recepciones_planta_bruto_kg_check
  check (bruto_kg between 100 and 75000 or (pesaje = 'plataforma' and bruto_kg > 0 and bruto_kg <= 75000));
alter table public.recepciones_planta drop constraint recepciones_planta_tara_kg_check;
alter table public.recepciones_planta add constraint recepciones_planta_tara_kg_check
  check (tara_kg > 0 or (pesaje = 'plataforma' and tara_kg >= 0));
alter table public.recepciones_planta alter column placa drop not null;
alter table public.recepciones_planta add constraint recepciones_planta_placa_pesaje
  check (placa is not null or pesaje = 'plataforma');
-- Humedad e impurezas: obligatorias según los rubros del producto (lo controla la función, no la tabla).
alter table public.recepciones_planta alter column humedad_pct drop not null;
alter table public.recepciones_planta drop constraint recepciones_planta_impurezas;

create table public.pesadas_recepcion (
  id           uuid primary key default gen_random_uuid(),
  recepcion_id uuid not null references public.recepciones_planta (id) on delete cascade,
  numero       smallint not null check (numero between 1 and 200),
  bruto_kg     numeric(10, 1) not null check (bruto_kg > 0 and bruto_kg <= 75000),
  tara_kg      numeric(10, 1) not null default 0 check (tara_kg >= 0),
  neto_kg      numeric(10, 1) generated always as (bruto_kg - tara_kg) stored,
  sacos        integer check (sacos is null or sacos between 1 and 10000),
  creado_en    timestamptz not null default now(),
  constraint pesadas_recepcion_tara check (tara_kg < bruto_kg),
  unique (recepcion_id, numero)
);
comment on table public.pesadas_recepcion is
  'Pesadas en báscula de plataforma de una recepción en sacos. La recepción guarda la suma (bruto, tara y neto).';
alter table public.pesadas_recepcion enable row level security;
create policy pesadas_recepcion_leer on public.pesadas_recepcion for select to authenticated using (public.es_personal());
revoke all on public.pesadas_recepcion from anon;
revoke insert, update, delete, truncate on public.pesadas_recepcion from authenticated;

-- Valores medidos de una recepción: los rubros con columna propia y los de calidad.
create or replace function public.valores_recepcion(r public.recepciones_planta)
returns jsonb language sql immutable
set search_path = public as $$
  select jsonb_strip_nulls(coalesce(r.calidad, '{}') || jsonb_build_object(
    'humedad', r.humedad_pct, 'impurezas', r.impurezas_pct, 'danado', r.danado_pct, 'inmaduro', r.inmaduro_pct,
    'partido', r.partido_pct, 'calor', r.calor_pct, 'otros_colores', r.otros_colores_pct, 'enfermedades', r.enfermedades_pct))
$$;

-- Rubros sobre su máximo (impiden «Aceptar» sin condición): los de la tabla de castigos (como siempre) y, después,
-- los rubros de la muestra con «máximo para aceptar» (maximo_aceptar) que no estén ya en la tabla de castigos.
-- Sin maximo_aceptar (la soya de hoy) el resultado es el mismo de antes.
create or replace function public.sobre_maximo_recepcion(r public.recepciones_planta)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  v_valores jsonb := public.valores_recepcion(r);
  v_out jsonb := coalesce(public.grado_recepcion(r.producto_id, v_valores) -> 'sobre_maximo', '[]');
begin
  return v_out || coalesce((select jsonb_agg(rr.rubro order by rr.orden, rr.rubro)
                              from public.rubros_recepcion rr
                             where rr.producto_id = r.producto_id and rr.activo and rr.maximo_aceptar is not null
                               and (v_valores ->> rr.rubro)::numeric > rr.maximo_aceptar
                               and not (v_out ? rr.rubro)), '[]');
end $$;

-- ---------------------------------------------------------------------------
-- Muestra: valida los rubros del producto y devuelve los valores
-- {humedad, impurezas, danado, …, calidad: {rubros nuevos}}. Mensajes iguales a los de siempre
-- para los rubros de la soya.
-- p_datos: los *_pct de siempre y/o calidad: {rubro: valor}.
-- ---------------------------------------------------------------------------
create or replace function public.muestra_recepcion(p_producto uuid, p_datos jsonb)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  v_fijos constant text[] := array['humedad', 'impurezas', 'danado', 'inmaduro', 'partido', 'calor', 'otros_colores', 'enfermedades'];
  v_entrada jsonb := coalesce(p_datos -> 'calidad', '{}');
  v_out jsonb := '{}';
  v_calidad jsonb := '{}';
  v_vistos text[] := '{}';
  v_valor numeric;
  v_fijo boolean;
  v_nombre text;
  k text;
  rb record;
  n text;
begin
  if jsonb_typeof(v_entrada) <> 'object' then
    raise exception 'Los valores de la muestra no son válidos.';
  end if;
  for rb in select * from public.rubros_de_recepcion(array[p_producto]) order by orden, rubro loop
    v_vistos := v_vistos || rb.rubro;
    v_fijo := rb.rubro = any (v_fijos);
    v_valor := public.numero_recepcion(coalesce(nullif(v_entrada ->> rb.rubro, ''),
                                                case when v_fijo then nullif(p_datos ->> (rb.rubro || '_pct'), '') end),
                                       format('«%s» de la muestra debe ser un número.', rb.nombre));
    -- Humedad e impurezas se redondean antes de revisar el rango (como siempre: 30,04 % vale como 30,0 %);
    -- los demás rubros se revisan con el valor escrito (100,04 no se acepta) y se redondean después.
    if rb.rubro in ('humedad', 'impurezas') then
      v_valor := round(v_valor, 1);
    end if;
    if v_valor is null and rb.obligatorio and rb.rubro = 'impurezas' then
      raise exception 'Escriba las impurezas.';
    elsif v_valor is null and rb.obligatorio and rb.rubro <> 'humedad' then
      raise exception 'Escriba «%» de la muestra: es obligatorio para este producto.', rb.nombre;
    elsif (v_valor is null and rb.obligatorio) or v_valor < rb.minimo or v_valor > rb.maximo then
      n := replace(trim_scale(rb.minimo)::text, '.', ',');
      raise exception '%', case
        when rb.rubro = 'humedad' then format('La humedad debe estar entre %s y %s %%.', n, replace(trim_scale(rb.maximo)::text, '.', ','))
        when rb.rubro = 'impurezas' then format('Las impurezas deben estar entre %s y %s %%.', n, replace(trim_scale(rb.maximo)::text, '.', ','))
        when v_fijo and rb.minimo = 0 and rb.maximo = 100 then
          format('El %s va de 0 a 100 %%.', replace(replace(rb.rubro, '_', ' '), 'danado', 'grano dañado'))
        else format('«%s» debe estar entre %s y %s %s.', rb.nombre, n, replace(trim_scale(rb.maximo)::text, '.', ','), rb.unidad) end;
    end if;
    continue when v_valor is null;
    v_valor := round(v_valor, case when v_fijo then 1 else 3 end);
    if v_fijo then
      v_out := v_out || jsonb_build_object(rb.rubro, v_valor);
    else
      v_calidad := v_calidad || jsonb_build_object(rb.rubro, v_valor);
    end if;
  end loop;
  -- Rubros con columna propia que el producto no define: se guardan como siempre, dentro del rango de su columna.
  foreach k in array v_fijos loop
    continue when k = any (v_vistos);
    v_valor := public.numero_recepcion(p_datos ->> (k || '_pct'),
                 format('«%s» de la muestra debe ser un número.', replace(replace(k, '_', ' '), 'danado', 'grano dañado')));
    continue when v_valor is null;
    if k in ('humedad', 'impurezas') then v_valor := round(v_valor, 1); end if;
    if k = 'humedad' and (v_valor < 2 or v_valor > 30) then
      raise exception 'La humedad debe estar entre 2 y 30 %%.';
    elsif k = 'impurezas' and (v_valor < 0 or v_valor > 20) then
      raise exception 'Las impurezas deben estar entre 0 y 20 %%.';
    elsif v_valor < 0 or v_valor > 100 then
      raise exception 'El % va de 0 a 100 %%.', replace(replace(k, '_', ' '), 'danado', 'grano dañado');
    end if;
    v_out := v_out || jsonb_build_object(k, round(v_valor, 1));
  end loop;
  -- Un valor de calidad que el producto no mide es un error de la pantalla: no se guarda en silencio.
  select min(x) into v_nombre from jsonb_object_keys(v_entrada) x where not (x = any (v_vistos)) and nullif(v_entrada ->> x, '') is not null;
  if v_nombre is not null then
    raise exception 'El rubro «%» no está en la lista de este producto.', v_nombre;
  end if;
  return v_out || jsonb_build_object('calidad', v_calidad);
end $$;

-- ---------------------------------------------------------------------------
-- Entrada (1ª pesada) — copia de 20270730000100 con:
--   * tipo desde el producto ('soya' sigue valiendo como materia prima),
--   * rubros del producto (muestra_recepcion), clase o calibre, sacos,
--   * báscula de plataforma: una o varias pesadas; se registra y se cierra en un solo paso.
-- p_datos (además de lo de siempre): pesaje ('camion' | 'plataforma'), pesadas [{bruto_kg, tara_kg?, sacos?}],
--   sacos?, clase_id?, calidad?: {rubro: valor}, confirmar_alertas? (plataforma).
-- ---------------------------------------------------------------------------
create or replace function public.registrar_entrada_recepcion(p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_uid uuid := nullif(p_datos ->> 'uid', '')::uuid;
  v_tipo text := public.tipo_recepcion_normal(p_datos ->> 'tipo');
  v_pesaje text := coalesce(nullif(btrim(p_datos ->> 'pesaje'), ''), 'camion');
  v_proveedor uuid := nullif(p_datos ->> 'proveedor_id', '')::uuid;
  v_producto uuid := nullif(p_datos ->> 'producto_id', '')::uuid;
  v_silo uuid := nullif(p_datos ->> 'silo_id', '')::uuid;
  v_placa text := upper(btrim(coalesce(p_datos ->> 'placa', '')));
  v_guia text := nullif(btrim(p_datos ->> 'guia'), '');
  v_ticket text := nullif(btrim(p_datos ->> 'ticket'), '');
  v_sacos integer;
  v_clase uuid := nullif(p_datos ->> 'clase_id', '')::uuid;
  v_pesadas_ok jsonb := '[]';
  v_pb numeric;
  v_pt numeric;
  v_ps integer;
  v_pesadas jsonb := coalesce(p_datos -> 'pesadas', '[]');
  v_bruto numeric;
  v_tara numeric;
  v_sacos_pesadas integer;
  v_muestra jsonb;
  v_olor text;
  v_insectos boolean;
  v_hb numeric := coalesce((select valor::text::numeric from public.configuracion where clave = 'recepcion_humedad_base'), 13);
  v_ib numeric := coalesce((select valor::text::numeric from public.configuracion where clave = 'recepcion_impurezas_base'), 1);
  v_bruto_min numeric;
  v_motivo text;
  v_previa uuid;
  c record;
  v_pes jsonb;
  v_n integer := 0;
  p public.productos;
  s public.silos;
  v_id uuid;
  -- C2 · Decisión antes de descargar (materia prima): aceptar, condicion o rechazar.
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
  select * into p from public.productos where id = v_producto;
  -- El tipo sale del producto si la pantalla no lo manda.
  v_tipo := coalesce(v_tipo, case p.tipo_material when 'aditivo' then 'aditivo' else 'materia_prima' end);
  if v_tipo not in ('materia_prima', 'aditivo') then
    raise exception 'Tipo de recepción no válido.';
  end if;
  if v_pesaje not in ('camion', 'plataforma') then
    raise exception 'Elija cómo se pesa: báscula de camiones o báscula de plataforma.';
  end if;
  v_olor := coalesce(nullif(p_datos ->> 'olor', ''), case when v_tipo = 'materia_prima' then 'normal' end);
  v_insectos := coalesce(nullif(p_datos ->> 'insectos_vivos', '')::boolean, case when v_tipo = 'materia_prima' then false end);
  -- C2 · En materia prima la decisión se toma ahora, después de la muestra y antes de descargar.
  if v_tipo = 'aditivo' then
    v_decision := null;  -- un aditivo se rechaza desde su lote en cuarentena, después de analizarlo
  elsif v_decision is null then
    raise exception 'Elija qué hacer con el camión antes de descargar: aceptar, aceptar con condición o rechazar.';
  elsif v_decision not in ('aceptar', 'condicion', 'rechazar') then
    raise exception 'Decisión no válida.';
  end if;
  v_rechaza := coalesce(v_decision = 'rechazar', false);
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
    raise exception '%', case v_tipo when 'materia_prima' then 'Elija un proveedor activo de materia prima.'
                                     else 'Elija un proveedor activo de aditivos.' end;
  end if;
  if p.id is null or not p.activo or p.tipo_material <> v_tipo then
    raise exception '%', case v_tipo when 'materia_prima' then 'Elija el tipo de materia prima.' else 'Elija el tipo de aditivo.' end;
  end if;
  if v_pesaje = 'plataforma' and not p.recepcion_plataforma then
    raise exception '% no se recibe en báscula de plataforma. Márquelo «se recibe en sacos» en Catálogos → Planta → Materias primas.', p.nombre;
  end if;

  if v_pesaje = 'camion' then
    if length(v_placa) < 3 or length(v_placa) > 15 then
      raise exception 'Escriba la placa del camión.';
    end if;
    if v_guia is null or length(v_guia) > 30 then
      raise exception 'Escriba el número de guía (hasta 30 caracteres).';
    end if;
    if v_ticket is null or length(v_ticket) > 30 then
      raise exception 'Escriba el número de ticket de la balanza (hasta 30 caracteres).';
    end if;
  else
    -- Entrega chica: placa, guía y ticket son opcionales.
    v_placa := nullif(v_placa, '');
    if v_placa is not null and (length(v_placa) < 3 or length(v_placa) > 15) then
      raise exception 'La placa va de 3 a 15 caracteres (o déjela vacía).';
    end if;
    if v_guia is not null and length(v_guia) > 30 then
      raise exception 'El número de guía va hasta 30 caracteres.';
    end if;
    if v_ticket is not null and length(v_ticket) > 30 then
      raise exception 'El número de ticket va hasta 30 caracteres.';
    end if;
  end if;
  if v_placa is not null then
    perform pg_advisory_xact_lock(hashtext('placa_en_planta:' || v_placa));
    if exists (select 1 from public.recepciones_planta where placa = v_placa and estado = 'en_planta' and anulada_en is null) then
      raise exception 'El camión % ya está en planta esperando la tara. Registre su salida antes de otra entrada.', v_placa;
    end if;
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

  -- Pesos.
  v_sacos := public.entero_recepcion(p_datos ->> 'sacos', 'El número de sacos se cuenta entero (sin decimales), de 1 a 100.000.');
  if v_pesaje = 'camion' then
    v_bruto := round(public.numero_recepcion(p_datos ->> 'bruto_kg',
                       format('El peso bruto debe estar entre %s y 75.000 kg.', case v_tipo when 'materia_prima' then '1.000' else '100' end)), 1);
    v_bruto_min := case v_tipo when 'materia_prima' then 1000 else 100 end;
    if v_bruto is null or v_bruto < v_bruto_min or v_bruto > 75000 then
      raise exception 'El peso bruto debe estar entre % y 75.000 kg.', case v_tipo when 'materia_prima' then '1.000' else '100' end;
    end if;
  else
    if jsonb_typeof(v_pesadas) <> 'array' or jsonb_array_length(v_pesadas) = 0 then
      raise exception 'Escriba al menos una pesada de la báscula de plataforma.';
    end if;
    if jsonb_array_length(v_pesadas) > 200 then
      raise exception 'Son demasiadas pesadas (hasta 200).';
    end if;
    v_bruto := 0;
    v_tara := 0;
    for v_pes in select value from jsonb_array_elements(v_pesadas) loop
      v_n := v_n + 1;
      if jsonb_typeof(v_pes) <> 'object' then
        raise exception 'Pesada %: escriba el peso (mayor que 0 y hasta 75.000 kg).', v_n;
      end if;
      v_pb := round(public.numero_recepcion(v_pes ->> 'bruto_kg', format('Pesada %s: el peso debe ser un número en kg.', v_n)), 1);
      v_pt := coalesce(round(public.numero_recepcion(v_pes ->> 'tara_kg', format('Pesada %s: la tara debe ser un número en kg.', v_n)), 1), 0);
      v_ps := public.entero_recepcion(v_pes ->> 'sacos', format('Pesada %s: los sacos se cuentan enteros (sin decimales), de 1 a 10.000.', v_n));
      if v_pb is null or v_pb <= 0 or v_pb > 75000 then
        raise exception 'Pesada %: escriba el peso (mayor que 0 y hasta 75.000 kg).', v_n;
      end if;
      if v_pt < 0 or v_pt >= v_pb then
        raise exception 'Pesada %: la tara (envase o tarima) no puede ser negativa ni igual o mayor que el peso.', v_n;
      end if;
      if v_ps is not null and (v_ps < 1 or v_ps > 10000) then
        raise exception 'Pesada %: los sacos van de 1 a 10.000.', v_n;
      end if;
      v_bruto := v_bruto + v_pb;
      v_tara := v_tara + v_pt;
      if v_ps is not null then
        v_sacos_pesadas := coalesce(v_sacos_pesadas, 0) + v_ps;
      end if;
      v_pesadas_ok := v_pesadas_ok || jsonb_build_object('numero', v_n, 'bruto_kg', v_pb, 'tara_kg', v_pt, 'sacos', v_ps);
    end loop;
    if v_bruto > 75000 then
      raise exception 'La suma de las pesadas pasa de 75.000 kg: registre otra recepción.';
    end if;
    v_sacos := coalesce(v_sacos, v_sacos_pesadas);
  end if;
  if v_sacos is not null and (v_sacos < 1 or v_sacos > 100000) then
    raise exception 'El número de sacos va de 1 a 100.000.';
  end if;
  -- Clase o calibre: solo del producto o de su producto base, y solo si ese catálogo es de materia prima o aditivo
  -- (las clases C-1, C-2 y C-3 de los productos terminados de soya no son de recepción).
  if v_clase is not null and not exists (select 1 from public.clases_producto cp
                                           join public.productos o on o.id = cp.producto_id
                                          where cp.id = v_clase and cp.activo and cp.producto_id in (p.id, p.producto_base_id)
                                            and o.tipo_material in ('materia_prima', 'aditivo')) then
    raise exception 'Elija una clase o calibre de %.', p.nombre;
  end if;

  -- Muestra con los rubros del producto.
  v_muestra := public.muestra_recepcion(v_producto, p_datos);
  -- Rubros obligatorios de la tabla de castigos del producto.
  for c in select cr.rubro, rr.nombre from public.castigos_recepcion cr
             left join public.rubros_recepcion rr on rr.producto_id = cr.producto_id and rr.rubro = cr.rubro
            where cr.producto_id = v_producto and cr.obligatorio and cr.rubro not in ('humedad', 'impurezas') loop
    if coalesce(v_muestra ->> c.rubro, v_muestra -> 'calidad' ->> c.rubro) is null then
      if c.rubro = any (array['danado', 'inmaduro', 'partido', 'calor', 'otros_colores', 'enfermedades']) then
        raise exception 'Escriba el % de la muestra: es obligatorio para este producto.',
          case c.rubro when 'danado' then 'grano dañado' when 'calor' then 'dañado por calor' else replace(c.rubro, '_', ' ') end;
      end if;
      raise exception 'Escriba «%» de la muestra: es obligatorio para este producto.', coalesce(c.nombre, c.rubro);
    end if;
  end loop;
  if v_olor is not null and v_olor not in ('normal', 'moho', 'otro') then
    raise exception 'Olor no válido.';
  end if;

  insert into public.recepciones_planta (uid, tipo, estado, pesaje, fecha, entrada_en, proveedor_id, producto_id, clase_id, guia, placa, chofer,
         ticket_entrada, bruto_kg, tara_kg, sacos, humedad_pct, impurezas_pct, danado_pct, inmaduro_pct, partido_pct, calor_pct,
         otros_colores_pct, enfermedades_pct, calidad, olor, insectos_vivos, humedad_base, impurezas_base,
         descuento_kg, silo_id, lote_id, observaciones,
         decision, decision_autoriza, decision_motivo, decision_en, decision_momento, salida_en, salida_por)
  values (v_uid, v_tipo, case when v_rechaza then 'rechazada' else 'en_planta' end, v_pesaje, now(), now(), v_proveedor, v_producto, v_clase,
          v_guia, v_placa, nullif(btrim(p_datos ->> 'chofer'), ''),
          v_ticket, v_bruto, null, v_sacos,
          (v_muestra ->> 'humedad')::numeric, (v_muestra ->> 'impurezas')::numeric,
          (v_muestra ->> 'danado')::numeric, (v_muestra ->> 'inmaduro')::numeric,
          (v_muestra ->> 'partido')::numeric, (v_muestra ->> 'calor')::numeric,
          (v_muestra ->> 'otros_colores')::numeric, (v_muestra ->> 'enfermedades')::numeric, v_muestra -> 'calidad',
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
  -- Báscula de plataforma: se guardan las pesadas y, si no se rechazó, se cierra en el mismo paso (crea el lote).
  if v_pesaje = 'plataforma' then
    insert into public.pesadas_recepcion (recepcion_id, numero, bruto_kg, tara_kg, sacos)
    select v_id, (e ->> 'numero')::smallint, (e ->> 'bruto_kg')::numeric, (e ->> 'tara_kg')::numeric, (e ->> 'sacos')::integer
      from jsonb_array_elements(v_pesadas_ok) e;
    if not v_rechaza then
      perform public.registrar_salida_recepcion(v_id, jsonb_build_object('ticket', v_ticket,
        'confirmar_alertas', coalesce(nullif(p_datos ->> 'confirmar_alertas', '')::boolean, false)));
    end if;
  end if;
  return v_id;
end $$;

-- ---------------------------------------------------------------------------
-- Salida (2ª pesada) — copia de 20270730000100 con tipo materia_prima y la báscula de plataforma
-- (la tara es la suma de las pesadas y el ticket es opcional).
-- ---------------------------------------------------------------------------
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
  -- Báscula de plataforma: la tara es la suma de las pesadas (no se escribe aparte).
  if r.pesaje = 'plataforma' then
    select coalesce(sum(tara_kg), 0) into v_tara from public.pesadas_recepcion where recepcion_id = r.id;
  end if;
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

  if r.pesaje = 'plataforma' then
    if v_tara < 0 or v_tara >= r.bruto_kg then
      raise exception 'La tara de las pesadas debe ser menor que el peso (% kg).', replace(to_char(r.bruto_kg, 'FM999G999G990'), ',', '.');
    end if;
    if v_ticket is not null and length(v_ticket) > 30 then
      raise exception 'El ticket va hasta 30 caracteres.';
    end if;
  else
    if v_tara is null or v_tara <= 0 or v_tara >= r.bruto_kg then
      raise exception 'La tara debe ser mayor que cero y menor que el bruto (% kg).', replace(to_char(r.bruto_kg, 'FM999G999G990'), ',', '.');
    end if;
    if v_ticket is null or length(v_ticket) > 30 then
      raise exception 'Escriba el número de ticket de la balanza (hasta 30 caracteres).';
    end if;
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
  v_grado := case when r.tipo = 'materia_prima' then public.grado_recepcion(r.producto_id, public.valores_recepcion(r)) end;
  if v_grado is not null then
    -- Tabla local: peso líquido = neto × grado / 100 a kg entero; el castigo es la diferencia.
    v_dh := (v_grado -> 'castigos' ->> 'humedad')::numeric;
    v_di := (v_grado -> 'castigos' ->> 'impurezas')::numeric;
    v_desc := v_neto - round(v_neto * greatest((v_grado ->> 'grado')::numeric, 0) / 100);
  else
    v_dh := public.descuento_tabla(r.producto_id, 'humedad', r.humedad_pct);
    v_di := public.descuento_tabla(r.producto_id, 'impurezas', r.impurezas_pct);
    v_kg_h := case when v_dh is not null then v_neto * v_dh / 100
                   when r.tipo = 'materia_prima' and r.humedad_pct > r.humedad_base then v_neto * (r.humedad_pct - r.humedad_base) / (100 - r.humedad_base)
                   else 0 end;
    v_kg_i := case when v_di is not null then v_neto * v_di / 100
                   when r.tipo = 'materia_prima' and r.impurezas_pct > r.impurezas_base then v_neto * (r.impurezas_pct - r.impurezas_base) / 100
                   else 0 end;
    v_desc := round(v_kg_h + v_kg_i, 1);
  end if;
  select id into v_version from public.descuentos_recepcion_versiones
   where producto_id = r.producto_id order by version desc limit 1;

  perform pg_advisory_xact_lock(hashtext('lote_recepcion:' || v_dia::text));
  v_codigo := public.sugerir_codigo_recepcion(r.producto_id, v_dia);
  insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen,
                                       kg_producidos, clase, silo_id, observaciones)
  values (r.producto_id, v_codigo, v_dia, 'granel', case r.tipo when 'materia_prima' then 'liberado' else 'en_analisis' end, 'recepcion',
          v_neto, case r.tipo when 'materia_prima' then 'materia_prima' else 'aditivo' end, r.silo_id, r.observaciones)
  returning id into v_lote;
  insert into public.movimientos_lote (lote_id, tipo, kg) values (v_lote, 'recepcion', v_neto);

  update public.recepciones_planta
     set estado = 'cerrada', tara_kg = v_tara, ticket_salida = v_ticket, salida_en = now(), salida_por = auth.uid(),
         alertas_salida = v_alertas, lote_id = v_lote,
         descuento_kg = least(greatest(v_desc, 0), v_neto), descuento_humedad_pct = v_dh, descuento_impurezas_pct = v_di,
         descuentos_version_id = v_version,
         grado = case when v_grado is not null then greatest((v_grado ->> 'grado')::numeric, 0) end,
         castigos = v_grado -> 'castigos', problemas = v_problemas,
         decision = case when r.tipo = 'materia_prima' then case v_decision when 'condicion' then 'condicion' else 'aceptada' end end,
         decision_autoriza = case when v_decision = 'condicion' then v_autoriza end,
         decision_motivo = case when v_decision = 'condicion' then v_motivo_dec end,
         decision_en = coalesce(r.decision_en, case when r.tipo = 'materia_prima' then now() end),
         decision_momento = coalesce(r.decision_momento, case when r.tipo = 'materia_prima' then 'salida' end)
   where id = r.id;
  -- Camión antiguo que entró sin decisión: la decisión de la salida también queda en el historial.
  if r.tipo = 'materia_prima' and r.decision is null then
    insert into public.recepciones_decisiones (recepcion_id, decision, momento, autoriza, motivo)
    values (r.id, case v_decision when 'condicion' then 'condicion' else 'aceptada' end, 'salida',
            case when v_decision = 'condicion' then v_autoriza end, case when v_decision = 'condicion' then v_motivo_dec end);
  end if;
  return r.id;
end $$;

-- ---------------------------------------------------------------------------
-- Alertas de la salida: las de camión (tara habitual, tara baja, neto raro) solo en la báscula de camiones.
-- ---------------------------------------------------------------------------
create or replace function public.alertas_salida_recepcion(p_id uuid, p_tara numeric)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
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
  if r.pesaje = 'camion' then
    select h.mediana, h.viajes into v_med, v_viajes from public.tara_habitual_placa(r.placa, r.id) h;
    if v_viajes >= 2 and v_med > 0 and abs(p_tara - v_med) > v_med * v_tol / 100 then
      v_alertas := v_alertas || jsonb_build_object('tipo', 'tara_habitual', 'texto',
        format('La tara (%s kg) se aleja más de %s %% de la habitual de %s (%s kg en %s viajes).',
               replace(to_char(p_tara, fmt), ',', '.'), v_tol, r.placa, replace(to_char(v_med, fmt), ',', '.'), v_viajes));
    end if;
    if r.tipo = 'materia_prima' and p_tara < 3000 then
      v_alertas := v_alertas || jsonb_build_object('tipo', 'tara_baja', 'texto',
        format('Una tara de %s kg es muy baja para un camión. ¿Escribió el punto de miles?', replace(to_char(p_tara, 'FM999G999G990D0'), ',', '.')));
    end if;
    if r.tipo = 'materia_prima' and (v_neto < 5000 or v_neto > 45000) then
      v_alertas := v_alertas || jsonb_build_object('tipo', 'neto_fuera', 'texto',
        format('El neto (%s kg) está fuera de lo normal para un camión de materia prima (5 a 45 t).', replace(to_char(v_neto, fmt), ',', '.')));
    end if;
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
end $$;

-- Problemas de la muestra (impiden «Aceptar»): igual que antes, para la materia prima, más los rubros del producto
-- sobre su «máximo para aceptar» (ej. aflatoxina del maní).
create or replace function public.problemas_recepcion(p_id uuid)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  r public.recepciones_planta;
  g jsonb;
  v_out jsonb := '[]';
begin
  if not public.es_personal() then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  select * into r from public.recepciones_planta where id = p_id;
  if r.id is null or r.tipo <> 'materia_prima' then return v_out; end if;
  -- Rubros sobre su máximo: los de la tabla de castigos (como siempre) y los de «máximo para aceptar» del producto.
  g := public.sobre_maximo_recepcion(r);
  v_out := v_out || (select coalesce(jsonb_agg(jsonb_build_object('tipo', 'maximo', 'rubro', x) order by o), '[]')
                       from jsonb_array_elements_text(g) with ordinality e (x, o));
  if r.insectos_vivos then v_out := v_out || jsonb_build_object('tipo', 'insectos'); end if;
  if coalesce(r.olor, 'normal') <> 'normal' then v_out := v_out || jsonb_build_object('tipo', 'olor', 'olor', r.olor); end if;
  return v_out;
end $$;

-- Cambiar la decisión de un camión en planta (copia de 20270730000100 con tipo materia_prima).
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
  if r.tipo <> 'materia_prima' then raise exception 'Un aditivo se rechaza desde su lote en cuarentena.'; end if;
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

-- Alarmas (copia de la versión vigente) con: «Recepción fuera de norma» (antes decía soya) que también cuenta los rubros
-- sobre su «máximo para aceptar», y la placa vacía de una entrega en sacos, que ya no deja el título nulo (un título
-- nulo hacía fallar alarmas_sincronizar entera).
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
         'Recepción rechazada · ' || coalesce(r.placa, 'entrega en sacos'),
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
  -- Camión de materia prima en planta que no se puede aceptar sin condición.
  select 'recepcion_fuera_norma', r.id::text,
         'Recepción fuera de norma · ' || coalesce(r.placa, 'entrega en sacos'),
         concat_ws(' · ', pv.nombre,
           nullif(concat_ws(', ',
             (select string_agg(replace(x, '_', ' '), ', ') from jsonb_array_elements_text(g.v) x)
               || case when jsonb_array_length(g.v) > 0 then ' sobre el máximo' end,
             case when r.insectos_vivos then 'insectos vivos' end,
             case when coalesce(r.olor, 'normal') <> 'normal' then 'olor ' || r.olor end), '')),
         'Camión en planta',
         '/produccion/recepciones/' || r.id, r.entrada_en, '{}'::jsonb
    from public.recepciones_planta r
    left join public.proveedores pv on pv.id = r.proveedor_id
    cross join lateral (select public.sobre_maximo_recepcion(r) as v) g
   where r.tipo = 'materia_prima' and r.estado = 'en_planta' and r.anulada_en is null
     and (jsonb_array_length(g.v) > 0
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

-- Recepción en un solo paso (versión anterior a las dos pesadas, sin uso en el panel): tipo materia_prima.
CREATE OR REPLACE FUNCTION public.registrar_recepcion(p_datos jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_uid uuid := nullif(p_datos ->> 'uid', '')::uuid;
  v_tipo text := coalesce(public.tipo_recepcion_normal(p_datos ->> 'tipo'), 'materia_prima');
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

  if v_tipo not in ('materia_prima', 'aditivo') then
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
    raise exception '%', case v_tipo when 'materia_prima' then 'Elija un proveedor activo de materia prima.'
                                     else 'Elija un proveedor activo de aditivos.' end;
  end if;
  select * into p from public.productos where id = v_producto;
  if p.id is null or not p.activo or p.tipo_material <> (case v_tipo when 'materia_prima' then 'materia_prima' else 'aditivo' end) then
    raise exception '%', case v_tipo when 'materia_prima' then 'Elija el tipo de materia prima.' else 'Elija el tipo de aditivo.' end;
  end if;
  -- El silo se bloquea: dos recepciones al mismo silo no se cruzan.
  select * into s from public.silos where id = v_silo for update;
  if s.id is null or not s.activo then
    raise exception 'Elija un silo activo.';
  end if;
  v_motivo := public.silo_rechaza_producto(s, p, v_tipo = 'aditivo');
  if v_motivo is not null then raise exception '%', v_motivo; end if;

  -- 9. Límites por tipo.
  v_bruto_min := case v_tipo when 'materia_prima' then 1000 else 100 end;
  v_hum_min := case v_tipo when 'materia_prima' then 5 else 2 end;
  if v_bruto is null or v_bruto < v_bruto_min or v_bruto > 75000 then
    raise exception 'El peso bruto debe estar entre % y 75.000 kg.', case v_tipo when 'materia_prima' then '1.000' else '100' end;
  end if;
  if v_tara is null or v_tara <= 0 or v_tara >= v_bruto then
    raise exception 'La tara debe ser mayor que cero y menor que el bruto.';
  end if;
  if v_humedad is null or v_humedad < v_hum_min or v_humedad > 30 then
    raise exception 'La humedad debe estar entre % y 30 %%.', v_hum_min;
  end if;
  if v_tipo = 'materia_prima' and v_impurezas is null then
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
                 when v_tipo = 'materia_prima' and v_humedad > v_hb then v_neto * (v_humedad - v_hb) / (100 - v_hb)
                 else 0 end;
  v_kg_i := case when v_di is not null then v_neto * v_di / 100
                 when v_tipo = 'materia_prima' and v_impurezas > v_ib then v_neto * (v_impurezas - v_ib) / 100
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
  values (v_producto, v_codigo, v_dia, 'granel', case v_tipo when 'materia_prima' then 'liberado' else 'en_analisis' end, 'recepcion',
          v_neto, case v_tipo when 'materia_prima' then 'materia_prima' else 'aditivo' end, v_silo,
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

-- ---------------------------------------------------------------------------
-- Guardar rubros, clases y «se recibe en sacos» de un producto de recepción.
-- p_datos: {rubros: [{rubro, nombre, unidad?, minimo, maximo, obligatorio?, tope_alerta?, maximo_aceptar?}],
--           clases: [{codigo, nombre?, regla?}], plataforma?: boolean}
-- Los rubros que no vienen se quitan (los valores ya guardados en las recepciones no cambian).
-- Las clases que no vienen se desactivan (las recepciones que las usan las conservan).
-- El tope de humedad e impurezas queda también en el producto (lo usa la tabla de descuentos).
-- En materia prima la humedad es obligatoria (no se quita ni queda opcional): la usa el balance de planta
-- (calcular_balance_planta) para la materia seca. Un rubro con castigos en la tabla del producto no se quita.
-- ---------------------------------------------------------------------------
create or replace function public.guardar_rubros_recepcion(p_producto uuid, p_datos jsonb)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_fijos constant text[] := array['humedad', 'impurezas', 'danado', 'inmaduro', 'partido', 'calor', 'otros_colores', 'enfermedades'];
  v_rubros jsonb := coalesce(p_datos -> 'rubros', '[]');
  v_clases jsonb := coalesce(p_datos -> 'clases', '[]');
  v_vistos text[] := '{}';
  v_codigos text[] := '{}';
  p public.productos;
  x jsonb;
  n integer := 0;
  v_rubro text;
  v_nombre text;
  v_unidad text;
  v_min numeric;
  v_max numeric;
  v_tope numeric;
  v_maxac numeric;
  v_hum_oblig boolean;
  v_ht numeric;
  v_it numeric;
  v_codigo text;
begin
  if not public.puede_editar_planta() then
    raise exception 'Solo el administrador, gerencia o producción editan los catálogos de planta.' using errcode = '42501';
  end if;
  select * into p from public.productos where id = p_producto for update;
  if p.id is null or p.tipo_material not in ('materia_prima', 'aditivo') then
    raise exception 'Ese producto no es materia prima ni aditivo.';
  end if;
  if p_datos is null or jsonb_typeof(p_datos) <> 'object' or jsonb_typeof(v_rubros) <> 'array' or jsonb_typeof(v_clases) <> 'array' then
    raise exception 'Faltan los datos.';
  end if;
  if jsonb_array_length(v_rubros) = 0 then
    raise exception 'Defina al menos un rubro de la muestra (por ejemplo, humedad).';
  end if;
  if jsonb_array_length(v_rubros) > 30 then
    raise exception 'Son demasiados rubros (hasta 30).';
  end if;
  if jsonb_array_length(v_clases) > 50 then
    raise exception 'Son demasiadas clases o calibres (hasta 50).';
  end if;

  for x in select value from jsonb_array_elements(v_rubros) loop
    n := n + 1;
    v_rubro := lower(btrim(coalesce(x ->> 'rubro', '')));
    v_nombre := btrim(coalesce(x ->> 'nombre', ''));
    v_unidad := coalesce(nullif(btrim(x ->> 'unidad'), ''), '%');
    v_min := nullif(x ->> 'minimo', '')::numeric;
    v_max := nullif(x ->> 'maximo', '')::numeric;
    v_tope := nullif(x ->> 'tope_alerta', '')::numeric;
    v_maxac := nullif(x ->> 'maximo_aceptar', '')::numeric;
    if v_rubro !~ '^[a-z][a-z0-9_]{1,29}$' then
      raise exception 'Rubro %: el código solo admite letras minúsculas sin tilde, números y guion bajo.', n;
    end if;
    if v_rubro = any (v_vistos) then
      raise exception 'El rubro «%» está dos veces.', v_rubro;
    end if;
    v_vistos := v_vistos || v_rubro;
    if length(v_nombre) < 2 or length(v_nombre) > 40 then
      raise exception 'Rubro %: escriba el nombre (2 a 40 caracteres).', n;
    end if;
    if length(v_unidad) > 10 then
      raise exception '«%»: la unidad va hasta 10 caracteres.', v_nombre;
    end if;
    if v_min is null or v_max is null or v_min >= v_max then
      raise exception '«%»: el mínimo debe ser menor que el máximo.', v_nombre;
    end if;
    if abs(v_min) >= 10000000 or abs(v_max) >= 10000000 then
      raise exception '«%»: el rango es demasiado grande.', v_nombre;
    end if;
    -- Los rubros de siempre se guardan en sus columnas: % y dentro del rango de la columna.
    if v_rubro = any (v_fijos) then
      if v_unidad <> '%' then
        raise exception '«%» se mide en %%.', v_nombre;
      end if;
      if v_rubro = 'humedad' and (v_min < 2 or v_max > 30) then
        raise exception 'La humedad va de 2 a 30 %%.';
      elsif v_rubro = 'impurezas' and (v_min < 0 or v_max > 20) then
        raise exception 'Las impurezas van de 0 a 20 %%.';
      elsif v_min < 0 or v_max > 100 then
        raise exception '«%» va de 0 a 100 %%.', v_nombre;
      end if;
    end if;
    if v_tope is not null and (v_tope < v_min or v_tope > v_max) then
      raise exception '«%»: el tope de alerta debe estar entre el mínimo y el máximo.', v_nombre;
    end if;
    if v_rubro = 'humedad' and v_tope is not null and v_tope < 5 then
      raise exception 'El tope de alerta de la humedad va de 5 a 30 %%.';
    end if;
    if v_maxac is not null and (v_maxac < v_min or v_maxac > v_max) then
      raise exception '«%»: el máximo para aceptar debe estar entre el mínimo y el máximo.', v_nombre;
    end if;
    if v_rubro = 'humedad' then v_hum_oblig := coalesce((x ->> 'obligatorio')::boolean, false); end if;
    if v_rubro = 'humedad' then v_ht := v_tope; elsif v_rubro = 'impurezas' then v_it := v_tope; end if;
    insert into public.rubros_recepcion (producto_id, rubro, nombre, unidad, minimo, maximo, obligatorio, tope_alerta, maximo_aceptar, orden, activo)
    values (p_producto, v_rubro, v_nombre, v_unidad, v_min, v_max, coalesce((x ->> 'obligatorio')::boolean, false), v_tope, v_maxac, n, true)
    on conflict (producto_id, rubro) do update set
      nombre = excluded.nombre, unidad = excluded.unidad, minimo = excluded.minimo, maximo = excluded.maximo,
      obligatorio = excluded.obligatorio, tope_alerta = excluded.tope_alerta, maximo_aceptar = excluded.maximo_aceptar,
      orden = excluded.orden, activo = true;
  end loop;
  -- Un rubro que tiene castigos en la tabla del producto no se puede quitar de la muestra.
  select min(c.rubro) into v_rubro from public.castigos_recepcion c
   where c.producto_id = p_producto and not (c.rubro = any (v_vistos));
  if v_rubro is not null then
    raise exception 'El rubro «%» tiene castigos en la tabla del producto: quítelo primero de la tabla de castigos (Editar castigos).', v_rubro;
  end if;
  -- Un castigo de un rubro propio debe quedar dentro del rango nuevo del rubro.
  select min(r.nombre) into v_nombre from public.castigos_recepcion c
    join public.rubros_recepcion r on r.producto_id = c.producto_id and r.rubro = c.rubro
   where c.producto_id = p_producto and not (c.rubro = any (v_fijos))
     and (c.maximo > r.maximo or exists (select 1 from jsonb_array_elements(c.tramos) t
                                         where (t ->> 'desde')::numeric < r.minimo or (t ->> 'desde')::numeric > r.maximo));
  if v_nombre is not null then
    raise exception '«%»: la tabla de castigos usa valores fuera del rango nuevo. Corrija primero la tabla de castigos.', v_nombre;
  end if;
  delete from public.rubros_recepcion where producto_id = p_producto and not (rubro = any (v_vistos));

  n := 0;
  for x in select value from jsonb_array_elements(v_clases) loop
    n := n + 1;
    v_codigo := upper(btrim(coalesce(x ->> 'codigo', '')));
    if length(v_codigo) < 1 or length(v_codigo) > 20 then
      raise exception 'Clase %: escriba el código (hasta 20 caracteres, ej. C-1 o 38/42).', n;
    end if;
    if v_codigo = any (v_codigos) then
      raise exception 'La clase «%» está dos veces.', v_codigo;
    end if;
    v_codigos := v_codigos || v_codigo;
    if length(btrim(coalesce(x ->> 'nombre', ''))) > 60 then
      raise exception 'Clase %: el nombre va hasta 60 caracteres.', v_codigo;
    end if;
    if length(btrim(coalesce(x ->> 'regla', ''))) > 300 then
      raise exception 'Clase %: la regla va hasta 300 caracteres.', v_codigo;
    end if;
    insert into public.clases_producto (producto_id, codigo, nombre, regla, orden, activo)
    values (p_producto, v_codigo, nullif(btrim(x ->> 'nombre'), ''), nullif(btrim(x ->> 'regla'), ''), n, true)
    on conflict (producto_id, codigo) do update set
      nombre = excluded.nombre, regla = excluded.regla, orden = excluded.orden, activo = true;
  end loop;
  update public.clases_producto set activo = false
   where producto_id = p_producto and activo and not (codigo = any (v_codigos));

  -- En materia prima la humedad no se quita ni queda opcional: la usa el balance de planta (materia seca).
  if p.tipo_material = 'materia_prima' and v_hum_oblig is null then
    raise exception 'La humedad es obligatoria en la materia prima: no se puede quitar de la muestra (la usa el balance de planta).';
  end if;
  if p.tipo_material = 'materia_prima' and not v_hum_oblig then
    raise exception 'La humedad es obligatoria en la materia prima: no se puede dejar opcional (la usa el balance de planta).';
  end if;

  update public.productos
     set recepcion_humedad_tope = v_ht, recepcion_impurezas_tope = v_it,
         recepcion_plataforma = coalesce((p_datos ->> 'plataforma')::boolean, recepcion_plataforma)
   where id = p_producto;
end $$;

-- ---------------------------------------------------------------------------
-- Tara habitual de la placa: solo con viajes pesados en la báscula de camiones (una entrega en sacos que trae
-- placa no tiene tara de camión). Copia de 20270727000100 con ese filtro.
-- ---------------------------------------------------------------------------
create or replace function public.tara_habitual_placa(p_placa text, p_excluir uuid default null)
returns table (mediana numeric, viajes integer)
language sql stable security definer
set search_path = public as $$
  select public.exigir_permiso(public.lee_planta(), 'Solo el personal de planta consulta la tara habitual.');
  select round(percentile_cont(0.5) within group (order by t.tara_kg)::numeric, 1), count(*)::integer
    from (select r.tara_kg from public.recepciones_planta r
           where r.placa = upper(btrim(p_placa)) and r.estado = 'cerrada' and r.anulada_en is null and r.pesaje = 'camion'
             and (p_excluir is null or r.id <> p_excluir)
           order by r.fecha desc limit 10) t
$$;

-- ---------------------------------------------------------------------------
-- Permisos
-- ---------------------------------------------------------------------------
revoke execute on function public.tipo_recepcion_normal(text), public.rubros_por_omision(text, numeric, numeric),
  public.rubros_de_recepcion(uuid[]), public.muestra_recepcion(uuid, jsonb), public.trg_productos_tope_rubros(),
  public.guardar_rubros_recepcion(uuid, jsonb) from public, anon;
grant execute on function public.tipo_recepcion_normal(text), public.rubros_por_omision(text, numeric, numeric),
  public.rubros_de_recepcion(uuid[]), public.guardar_rubros_recepcion(uuid, jsonb) to authenticated;
revoke execute on function public.muestra_recepcion(uuid, jsonb), public.trg_productos_tope_rubros() from authenticated;
-- Ayudas internas (las usan las funciones de recepción y alarmas; no se llaman desde el panel).
revoke execute on function public.numero_recepcion(text, text), public.entero_recepcion(text, text),
  public.sobre_maximo_recepcion(public.recepciones_planta) from public, anon, authenticated;

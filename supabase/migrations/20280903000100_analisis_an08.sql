-- Análisis de Yacuiba (AN-08): muestras y envíos a laboratorio, informes compartidos y versionados, fracciones segregadas,
-- dictamen con su evidencia, certificado de emisión expresa, notas de seguimiento y fichas técnicas con validación y aprobación.
-- Se apoya en lo que ya rige (analisis_lote, desviaciones, cambios_estado_lote, coa_versiones): no crea otra fuente de resultados.
-- No mueve existencias, no recalcula saldos y no toca análisis, dictámenes ni certificados anteriores.
-- Reversión: revertir/20280903000100_analisis_an08.sql
begin;
set local lock_timeout = '15s';

-- ═════ Tablas ═════
create table public.ana_instalacion (unica boolean primary key default true check (unica), instalado_en timestamptz not null default now(), evaluacion_anterior text not null);
-- La reversión repone la función tal como estaba en esta base, con sus mismos finales de línea.
insert into public.ana_instalacion (evaluacion_anterior) values (pg_get_functiondef('public.calidad__evaluacion(uuid)'::regprocedure));
comment on table public.ana_instalacion is 'Desde cuándo rige la emisión expresa del certificado: lo liberado antes conserva el suyo.';

create table public.ana_fichas (
  id uuid primary key default gen_random_uuid(),
  producto_id uuid not null references public.productos (id) on delete cascade,
  version integer not null check (version > 0),
  estado text not null check (estado in ('borrador', 'en_revision', 'vigente', 'historica')),
  origen text not null default 'revision' check (origen in ('inicial', 'revision', 'directo')),
  definicion jsonb not null check (jsonb_typeof(definicion -> 'parametros') = 'array' and jsonb_typeof(definicion -> 'condiciones') = 'array'),
  base_id uuid references public.ana_fichas (id) on delete set null,
  revision integer not null default 1,
  simulacion jsonb, simulada_revision integer,
  fuente text check (length(btrim(fuente)) between 3 and 200),
  motivo text check (length(btrim(motivo)) between 5 and 300),
  validada_por uuid references public.usuarios (id) on delete set null, validada_en timestamptz,
  aprobada_por uuid references public.usuarios (id) on delete set null, aprobada_en timestamptz,
  vigente_desde timestamptz, vigente_hasta timestamptz,
  creada_por uuid default auth.uid() references public.usuarios (id) on delete set null,
  creada_en timestamptz not null default now(),
  unique (producto_id, version),
  check (estado <> 'en_revision' or (validada_en is not null and fuente is not null and motivo is not null))
);
create unique index ana_fichas_una_vigente on public.ana_fichas (producto_id) where estado = 'vigente';
create unique index ana_fichas_un_borrador on public.ana_fichas (producto_id) where estado in ('borrador', 'en_revision');
comment on table public.ana_fichas is 'Fichas técnicas de Calidad por producto, con sus versiones. Al aprobarse gobiernan los registros nuevos; lo registrado conserva la suya.';

create table public.ana_fichas_eventos (
  id bigint generated always as identity primary key,
  ficha_id uuid not null references public.ana_fichas (id) on delete cascade,
  accion text not null, detalle text,
  usuario_id uuid default auth.uid() references public.usuarios (id) on delete set null,
  creado_en timestamptz not null default clock_timestamp()
);
create index ana_fichas_eventos_ficha on public.ana_fichas_eventos (ficha_id, creado_en);

create table public.ana_fracciones (
  id uuid primary key default gen_random_uuid(),
  uid uuid not null unique,
  lote_id uuid not null references public.lotes_producidos (id) on delete cascade,
  nombre text not null check (length(btrim(nombre)) between 1 and 20),
  kg numeric(12,1) not null check (kg > 0),
  ubicacion text not null check (length(btrim(ubicacion)) between 2 and 80),
  acta text not null check (length(btrim(acta)) between 2 and 60),
  archivos text[] not null check (cardinality(archivos) between 1 and 10),
  motivo text not null check (length(btrim(motivo)) between 5 and 300),
  version_lote text not null,
  estado text not null default 'por_dictaminar' check (estado in ('por_dictaminar', 'liberada', 'restringida', 'retenida')),
  retirada_en timestamptz, retirada_por uuid references public.usuarios (id) on delete set null, retirada_motivo text,
  registrado_por uuid default auth.uid() references public.usuarios (id) on delete set null,
  creado_en timestamptz not null default now(),
  check ((retirada_en is null) = (retirada_motivo is null))
);
create unique index ana_fracciones_nombre on public.ana_fracciones (lote_id, lower(btrim(nombre))) where retirada_en is null;
comment on table public.ana_fracciones is 'Partes de un lote separadas físicamente, con su acta. Es un registro de Calidad: no mueve existencias.';

create table public.ana_muestras (
  id uuid primary key default gen_random_uuid(),
  uid uuid not null unique,
  numero integer generated always as identity,
  codigo text generated always as ('M-' || lpad(numero::text, greatest(4, length(numero::text)), '0')) stored unique,
  lote_id uuid not null references public.lotes_producidos (id) on delete cascade,
  fraccion_id uuid references public.ana_fracciones (id) on delete cascade,
  etapa text check (etapa in ('inicio', 'medio', 'final')),
  referencia text not null check (length(btrim(referencia)) between 1 and 80),
  tomada_en timestamptz not null, tardio_motivo text,
  cubre_lote boolean not null, cobertura_nota text check (length(btrim(cobertura_nota)) between 5 and 300),
  version_lote text not null, kg_cubiertos numeric(12,1) not null check (kg_cubiertos > 0),
  contramuestra_de uuid references public.ana_muestras (id) on delete restrict,
  motivo text check (length(btrim(motivo)) between 5 and 300),
  archivada_en timestamptz, archivada_motivo text,
  registrado_por uuid default auth.uid() references public.usuarios (id) on delete set null,
  creado_en timestamptz not null default clock_timestamp(),
  check (cubre_lote or cobertura_nota is not null or fraccion_id is not null),
  check (fraccion_id is null or not cubre_lote),
  check (contramuestra_de is null or motivo is not null),
  check ((archivada_en is null) = (archivada_motivo is null))
);
create index ana_muestras_lote on public.ana_muestras (lote_id, creado_en);
create unique index ana_muestras_una_contramuestra on public.ana_muestras (contramuestra_de) where archivada_en is null;

create table public.ana_envios (
  muestra_id uuid primary key references public.ana_muestras (id) on delete cascade,
  uid uuid not null unique,
  laboratorio text not null check (length(btrim(laboratorio)) between 2 and 80),
  enviado_en date not null, entrega_prevista date not null,
  registrado_por uuid default auth.uid() references public.usuarios (id) on delete set null,
  creado_en timestamptz not null default now(),
  check (entrega_prevista >= enviado_en)
);

create table public.ana_informes (
  id uuid primary key default gen_random_uuid(),
  uid uuid not null unique,
  laboratorio text not null check (length(btrim(laboratorio)) between 2 and 80),
  numero text not null check (length(btrim(numero)) between 1 and 40),
  laboratorio_norma text generated always as (lower(regexp_replace(laboratorio, '\s', '', 'g'))) stored,
  numero_norma text generated always as (upper(regexp_replace(numero, '[^[:alnum:]]', '', 'g'))) stored,
  version integer not null default 1 check (version > 0),
  fecha date not null,
  archivos text[] not null check (cardinality(archivos) between 1 and 10),
  corrige_id uuid unique references public.ana_informes (id) on delete restrict,
  correccion_motivo text check (length(btrim(correccion_motivo)) between 5 and 300),
  validado_por uuid references public.usuarios (id) on delete set null, validado_en timestamptz,
  registrado_por uuid default auth.uid() references public.usuarios (id) on delete set null,
  creado_en timestamptz not null default clock_timestamp(),
  unique (laboratorio_norma, numero_norma, version),
  check ((corrige_id is null) = (correccion_motivo is null))
);
comment on table public.ana_informes is 'Informe externo: un documento puede respaldar varias muestras. Corregir crea otra versión y conserva la anterior.';

create table public.ana_resultados (
  informe_id uuid not null references public.ana_informes (id) on delete cascade,
  muestra_id uuid not null references public.ana_muestras (id) on delete restrict,
  valores jsonb not null check (jsonb_typeof(valores) = 'object' and valores <> '{}'::jsonb),
  limites jsonb not null, fuera_limite text[] not null default '{}', fuera_rechazo text[] not null default '{}',
  ficha_id uuid references public.ana_fichas (id) on delete set null,
  analisis_id uuid unique references public.analisis_lote (id) on delete set null,
  primary key (informe_id, muestra_id)
);
create index ana_resultados_muestra on public.ana_resultados (muestra_id);

create table public.ana_mediciones (
  id uuid primary key default gen_random_uuid(),
  analisis_id uuid unique references public.analisis_lote (id) on delete cascade,
  seleccion_id uuid unique references public.calidad_seleccion (id) on delete cascade,
  referencia text check (length(btrim(referencia)) between 1 and 80),
  temperatura_c numeric(6,2), pesos jsonb, clase_declarada text, clase_calculada text,
  fundamento text check (length(btrim(fundamento)) between 5 and 300),
  check ((analisis_id is null) <> (seleccion_id is null))
);
comment on table public.ana_mediciones is 'Lo que acompaña a una medición de planta y no cabía en su registro: referencia de la muestra y pesos en gramos.';

create table public.ana_dictamenes (
  id uuid primary key default gen_random_uuid(),
  uid uuid not null unique,
  lote_id uuid not null references public.lotes_producidos (id) on delete cascade,
  fraccion_id uuid references public.ana_fracciones (id) on delete cascade,
  decision text not null check (decision in ('liberado', 'restringido', 'contramuestra', 'reproceso', 'rechazado', 'retenido', 'evaluacion')),
  motivo text not null check (length(btrim(motivo)) between 5 and 300),
  version_lote text not null, kg numeric(12,1) not null, saldo_kg numeric(12,1) not null,
  evidencia jsonb not null,
  cambio_id uuid references public.cambios_estado_lote (id) on delete set null,
  registrado_por uuid default auth.uid() references public.usuarios (id) on delete set null,
  creado_en timestamptz not null default clock_timestamp()
);
create index ana_dictamenes_lote on public.ana_dictamenes (lote_id, creado_en);

create table public.ana_certificados (
  id uuid primary key default gen_random_uuid(),
  uid uuid not null unique,
  lote_id uuid not null references public.lotes_producidos (id) on delete cascade,
  coa_version_id uuid not null references public.coa_versiones (id) on delete cascade,
  numero text not null, version integer not null check (version > 0),
  contenido jsonb not null,
  emitido_por uuid default auth.uid() references public.usuarios (id) on delete set null,
  emitido_en timestamptz not null default clock_timestamp(),
  anulado_por uuid references public.usuarios (id) on delete set null, anulado_en timestamptz,
  anulado_motivo text check (length(btrim(anulado_motivo)) between 5 and 300),
  unique (lote_id, version),
  check ((anulado_en is null) = (anulado_motivo is null))
);
create unique index ana_certificados_uno on public.ana_certificados (coa_version_id) where anulado_en is null;
comment on table public.ana_certificados is 'Emisión expresa del certificado sobre la versión respaldada por el dictamen. El original se conserva al anular o sustituir.';

create table public.ana_recepciones (
  id uuid primary key default gen_random_uuid(),
  uid uuid not null unique,
  recepcion_id uuid not null references public.recepciones_planta (id) on delete cascade,
  referencia text not null check (length(btrim(referencia)) between 1 and 80),
  tomada_en timestamptz not null, tardio_motivo text,
  inspeccion text check (inspeccion in ('sin_observaciones', 'con_observaciones')),
  certificado text check (certificado in ('pendiente', 'revisado', 'observado')),
  certificado_numero text check (length(btrim(certificado_numero)) between 1 and 40),
  archivos text[] not null default '{}' check (cardinality(archivos) <= 10),
  valores jsonb not null default '{}',
  decision text not null check (decision in ('aceptado', 'condicion', 'retenido', 'rechazado')),
  motivo text check (length(btrim(motivo)) between 5 and 300),
  evaluacion_id uuid references public.calidad_recepciones (id) on delete set null,
  analisis_id uuid references public.analisis_lote (id) on delete set null,
  ficha_id uuid references public.ana_fichas (id) on delete set null,
  registrado_por uuid default auth.uid() references public.usuarios (id) on delete set null,
  creado_en timestamptz not null default clock_timestamp(),
  check (decision = 'aceptado' or motivo is not null),
  check (certificado is null or certificado = 'pendiente' or (certificado_numero is not null and cardinality(archivos) > 0))
);
create index ana_recepciones_recepcion on public.ana_recepciones (recepcion_id, creado_en);

create table public.ana_notas (
  id uuid primary key default gen_random_uuid(),
  uid uuid not null unique,
  objeto text not null check (objeto in ('lote', 'recepcion', 'desviacion', 'informe', 'certificado', 'muestra', 'caso')),
  objeto_id uuid not null,
  lote_id uuid references public.lotes_producidos (id) on delete cascade,
  tipo text not null default 'seguimiento' check (tipo in ('seguimiento', 'historica')),
  texto text not null check (length(btrim(texto)) between 5 and 500),
  registrado_por uuid default auth.uid() references public.usuarios (id) on delete set null,
  creado_en timestamptz not null default clock_timestamp()
);
create index ana_notas_objeto on public.ana_notas (objeto, objeto_id);
create index ana_notas_lote on public.ana_notas (lote_id) where lote_id is not null;
comment on table public.ana_notas is 'Seguimiento documental. Una nota no cambia resultados, dictámenes ni el registro de origen.';

-- Cada registro guarda la versión de la ficha con que se hizo.
alter table public.analisis_lote add column ana_ficha_id uuid references public.ana_fichas (id) on delete set null;
alter table public.pruebas_rojo_fenol add column ana_ficha_id uuid references public.ana_fichas (id) on delete set null;
alter table public.calidad_seleccion add column ana_ficha_id uuid references public.ana_fichas (id) on delete set null;

do $rls$
declare t text;
begin
  foreach t in array array['ana_instalacion', 'ana_fichas', 'ana_fichas_eventos', 'ana_fracciones', 'ana_muestras', 'ana_envios', 'ana_informes', 'ana_resultados', 'ana_mediciones', 'ana_dictamenes', 'ana_certificados', 'ana_recepciones', 'ana_notas'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from public, anon, authenticated', t);
    execute format('grant select on public.%I to authenticated', t);
    execute format('create policy %I on public.%I for select to authenticated using (public.es_personal())', t || '_leer', t);
  end loop;
end $rls$;

-- ═════ Fichas técnicas ═════
-- La ficha vigente se arma con lo que hoy gobierna (plantilla de análisis, intervalo de rojo fenol y rubros de recepción).
create function public.ana__ficha_definicion(p_producto uuid) returns jsonb language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  with previa as (
    select e.value as x from public.ana_fichas f cross join lateral jsonb_array_elements(f.definicion -> 'parametros') e where f.producto_id = p_producto and f.estado = 'vigente'
  ), p as (
    select 1 as g, 0 as o, 'Rojo fenol' as n, jsonb_build_object('clave', 'rojo_fenol', 'etapa', 'proceso', 'nombre', 'Rojo fenol', 'unidad', 'Escala', 'tipo', 'proceso', 'exigencia', 'obligatorio', 'accion', 'evaluar', 'intervalo', r.intervalo_rojo_fenol_min, 'frecuencia', 'Por equipo') as j
      from public.productos r where r.id = p_producto and r.control_rojo_fenol
    union all
    select 1, 1, 'Selección', jsonb_build_object('clave', 'seleccion', 'etapa', 'proceso', 'nombre', 'Selección', 'unidad', 'Control', 'tipo', 'proceso', 'exigencia', 'obligatorio', 'accion', 'evaluar', 'intervalo', null, 'frecuencia', 'Por equipo')
      from public.productos r where r.id = p_producto and r.control_fisico
    union all
    select case a.momento when 'planta' then 2 else 3 end, a.orden, a.nombre, jsonb_build_object('clave', a.id::text, 'etapa', a.momento, 'nombre', a.nombre, 'unidad', coalesce(a.unidad, ''), 'tipo', a.tipo, 'minimo', a.minimo, 'maximo', a.maximo, 'aceptado', a.aceptado,
             'exigencia', case when a.obligatorio then 'obligatorio' else 'opcional' end,
             'accion', case when a.clase_tamano is null and a.minimo is null and a.maximo is null and a.aceptado is null then 'informativo' when a.retiene then 'retener' else 'evaluar' end,
             'fuente', a.referencia, 'clase_tamano', a.clase_tamano)
      from public.parametros_analisis a where a.producto_id = p_producto and a.activo
    union all
    select 0, b.orden, b.nombre, jsonb_build_object('clave', b.rubro, 'etapa', 'recepcion', 'nombre', b.nombre, 'unidad', b.unidad, 'tipo', 'numero', 'minimo', null, 'maximo', null,
             'exigencia', case when b.obligatorio then 'obligatorio' else 'opcional' end, 'accion', 'informativo', 'frecuencia', 'Por recepción')
      from public.productos r cross join lateral public.rubros_de_recepcion(array[r.id]) b where r.id = p_producto and r.tipo_material = 'materia_prima'
    union all -- Lo que se definió para la recepción en una ficha aprobada.
    select 0, 900, x ->> 'nombre', x from previa where x ->> 'etapa' = 'recepcion'
  ), u as (
    select distinct on (j ->> 'etapa', j ->> 'clave') g, o, n, j from p order by j ->> 'etapa', j ->> 'clave', o desc
  )
  select jsonb_build_object('parametros', coalesce(jsonb_agg(
           jsonb_build_object('frecuencia', 'Por lote', 'en_certificado', u.j ->> 'etapa' in ('planta', 'laboratorio') and u.j ->> 'exigencia' = 'obligatorio', 'metodo', null, 'base', 'Sin especificar', 'muestra', null, 'decimales', null)
           || coalesce((select jsonb_object_agg(k.key, k.value) from previa v cross join lateral jsonb_each(v.x) k where v.x ->> 'etapa' = u.j ->> 'etapa' and v.x ->> 'clave' = u.j ->> 'clave' and k.key in ('frecuencia', 'en_certificado', 'metodo', 'base', 'muestra', 'decimales', 'exigencia_ficha')), '{}')
           || u.j order by u.g, u.o, u.n), '[]'),
         'condiciones', coalesce((select f.definicion -> 'condiciones' from public.ana_fichas f where f.producto_id = p_producto and f.estado = 'vigente'), '[]')) from u
$$;

-- Lo que decide: si esto no cambió, no hay versión nueva.
create function public.ana__ficha_esencia(p jsonb) returns jsonb language sql immutable set search_path to 'public', 'pg_temp' as $$
  select coalesce(jsonb_agg(q.x order by q.x ->> 'etapa', q.x ->> 'clave'), '[]') from (
    select jsonb_build_object('etapa', e ->> 'etapa', 'clave', e ->> 'clave', 'nombre', e ->> 'nombre', 'minimo', trim_scale((e ->> 'minimo')::numeric), 'maximo', trim_scale((e ->> 'maximo')::numeric), 'aceptado', e -> 'aceptado',
             'exigencia', e ->> 'exigencia' = 'obligatorio', 'retiene', e ->> 'accion' = 'retener', 'intervalo', e -> 'intervalo') as x
      from jsonb_array_elements(p -> 'parametros') e where e ->> 'etapa' <> 'recepcion') q
$$;

create function public.ana__ficha_sincronizar(p_producto uuid, p_origen text default 'directo') returns uuid language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare v public.ana_fichas; d jsonb; v_id uuid;
begin
  if not exists (select 1 from public.productos where id = p_producto) then return null; end if;
  perform pg_advisory_xact_lock(hashtext('ana_ficha:' || p_producto));
  select * into v from public.ana_fichas where producto_id = p_producto and estado = 'vigente';
  d := public.ana__ficha_definicion(p_producto);
  if v.id is not null and public.ana__ficha_esencia(v.definicion) = public.ana__ficha_esencia(d) then return v.id; end if;
  if v.id is null and jsonb_array_length(d -> 'parametros') = 0 then return null; end if;
  update public.ana_fichas set estado = 'historica', vigente_hasta = now() where id = v.id;
  insert into public.ana_fichas (producto_id, version, estado, origen, definicion, base_id, vigente_desde, motivo)
    values (p_producto, (select coalesce(max(version), 0) + 1 from public.ana_fichas where producto_id = p_producto), 'vigente', case when v.id is null then 'inicial' else p_origen end, d, v.id, now(),
      case when v.id is null then 'Lo que regía al crear la ficha: sin revisión nueva de sus límites' else 'Cambio hecho fuera de Fichas técnicas: sin validación ni aprobación registradas' end) returning id into v_id;
  insert into public.ana_fichas_eventos (ficha_id, accion) values (v_id, case when v.id is null then 'Tomada de la plantilla vigente' else 'Cambio directo de la plantilla' end);
  return v_id;
end $$;

create function public.ana__trg_parametro_versionado() returns trigger language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
begin
  perform public.ana__ficha_sincronizar(case when tg_table_name = 'productos' then (to_jsonb(coalesce(new, old)) ->> 'id')::uuid else (to_jsonb(coalesce(new, old)) ->> 'producto_id')::uuid end);
  return null;
end $$;
create constraint trigger ana_parametro_versionado after insert or update or delete on public.parametros_analisis deferrable initially deferred for each row execute function public.ana__trg_parametro_versionado();
create constraint trigger ana_intervalo_versionado after update of intervalo_rojo_fenol_min, control_rojo_fenol, control_fisico on public.productos deferrable initially deferred for each row
  when (old.intervalo_rojo_fenol_min is distinct from new.intervalo_rojo_fenol_min or old.control_rojo_fenol is distinct from new.control_rojo_fenol or old.control_fisico is distinct from new.control_fisico) execute function public.ana__trg_parametro_versionado();

-- Los límites se cambian con validación de Calidad y aprobación de Gerencia: no por la vía directa de la tabla.
create function public.ana__trg_parametro_por_ficha() returns trigger language plpgsql set search_path to 'public', 'pg_temp' as $$
begin
  if current_user = 'authenticated' then
    raise exception 'Los parámetros se cambian en Análisis › Fichas técnicas: Calidad valida y Gerencia aprueba la nueva versión.' using errcode = '42501';
  end if;
  return new;
end $$;
create trigger ana_parametro_por_ficha before insert or update on public.parametros_analisis for each row execute function public.ana__trg_parametro_por_ficha();

create function public.ana__ficha_vigente(p_producto uuid) returns uuid language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select id from public.ana_fichas where producto_id = p_producto and estado = 'vigente'
$$;

create function public.ana__trg_ficha_aplicada() returns trigger language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
begin
  if new.ana_ficha_id is null and new.lote_id is not null then
    new.ana_ficha_id := public.ana__ficha_vigente((select public.producto_plantilla(producto_id) from public.lotes_producidos where id = new.lote_id));
  end if;
  return new;
end $$;
create trigger ana_ficha_aplicada before insert on public.analisis_lote for each row execute function public.ana__trg_ficha_aplicada();
create trigger ana_ficha_aplicada before insert on public.pruebas_rojo_fenol for each row execute function public.ana__trg_ficha_aplicada();
create trigger ana_ficha_aplicada before insert on public.calidad_seleccion for each row execute function public.ana__trg_ficha_aplicada();

-- Primera versión de cada producto con plantilla: copia de lo que rige, sin adoptar cifras nuevas.
select public.ana__ficha_sincronizar(p.id, 'inicial') from public.productos p where exists (select 1 from public.parametros_analisis a where a.producto_id = p.id and a.activo);

create function public.ana__ficha_problemas(d jsonb, p_recepcion boolean) returns text[] language sql immutable set search_path to 'public', 'pg_temp' as $$
  with p as (select e as x from jsonb_array_elements(d -> 'parametros') e)
  select array_remove(array[
    (select 'Falta definir el límite de ' || string_agg(x ->> 'nombre', ', ') from p where x ->> 'exigencia' = 'obligatorio' and x ->> 'tipo' <> 'proceso' and x ->> 'clase_tamano' is null and x ->> 'minimo' is null and x ->> 'maximo' is null and x ->> 'aceptado' is null),
    (select 'Indique la referencia o la condición de aplicación de ' || string_agg(x ->> 'nombre', ', ') from p where x ->> 'exigencia' = 'condicional' and nullif(btrim(coalesce(x ->> 'fuente', '')), '') is null
       and not exists (select 1 from jsonb_array_elements(d -> 'condiciones') c where c ->> 'clave' = x ->> 'clave' and c ->> 'etapa' = x ->> 'etapa')),
    (select 'Falta definir el intervalo de ' || string_agg(x ->> 'nombre', ', ') from p where x ->> 'tipo' = 'proceso' and x ->> 'intervalo' is null),
    (select 'Defina los controles de aceptación de la recepción' where p_recepcion and not exists (select 1 from p where x ->> 'exigencia' = 'obligatorio')),
    (select 'Hay una condición incompatible con la ficha: ' || string_agg(c ->> 'quien', ', ') from jsonb_array_elements(d -> 'condiciones') c left join p on x ->> 'clave' = c ->> 'clave' and x ->> 'etapa' = c ->> 'etapa'
      where x is null or greatest(coalesce((x ->> 'minimo')::numeric, '-infinity'), coalesce((c ->> 'minimo')::numeric, '-infinity')) > least(coalesce((x ->> 'maximo')::numeric, 'infinity'), coalesce((c ->> 'maximo')::numeric, 'infinity')))], null)
$$;

create function public.ana__exigir_ficha_borrador() returns void language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
begin
  if not (public.puede_registrar_lotes() or public.autoriza_calidad()) then raise exception 'Las fichas las prepara el personal autorizado para registrar Calidad.' using errcode = '42501'; end if;
end $$;

create function public.ana_ficha_borrador(p_producto uuid) returns uuid language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare v public.ana_fichas; v_id uuid;
begin
  perform public.ana__exigir_ficha_borrador();
  perform pg_advisory_xact_lock(hashtext('ana_ficha:' || p_producto));
  if not exists (select 1 from public.productos where id = p_producto and activo and producto_base_id is null) then raise exception 'Elija el producto.'; end if;
  select id into v_id from public.ana_fichas where producto_id = p_producto and estado in ('borrador', 'en_revision');
  if v_id is not null then return v_id; end if;
  perform public.ana__ficha_sincronizar(p_producto);
  select * into v from public.ana_fichas where producto_id = p_producto and estado = 'vigente';
  insert into public.ana_fichas (producto_id, version, estado, definicion, base_id)
    values (p_producto, (select coalesce(max(version), 0) + 1 from public.ana_fichas where producto_id = p_producto), 'borrador', coalesce(v.definicion, public.ana__ficha_definicion(p_producto)), v.id) returning id into v_id;
  insert into public.ana_fichas_eventos (ficha_id, accion) values (v_id, 'Versión iniciada');
  return v_id;
end $$;

-- Guarda el borrador completo. «p_revision» es la que vio quien edita: si otra persona guardó antes, no se pisa.
create function public.ana_ficha_guardar(p_ficha uuid, p_revision integer, p_definicion jsonb, p_detalle text) returns integer language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare f public.ana_fichas; e jsonb; b jsonb; v_pars jsonb := '[]'; v_cond jsonb := '[]'; v_etapa text; v_tipo text; v_exi text; v_acc text; v_min numeric; v_max numeric; v_nom text; v_uni text; v_sin boolean; v_int integer; v_dec integer; v_materia boolean; q record;
begin
  perform public.ana__exigir_ficha_borrador();
  select * into f from public.ana_fichas where id = p_ficha for update;
  if f.id is null then raise exception 'Esa versión ya no existe.'; end if;
  if f.estado <> 'borrador' then raise exception 'La versión % ya no es un borrador.', f.version; end if;
  if p_revision is distinct from f.revision then raise exception 'Otra persona cambió este borrador. Vuelva a abrirlo antes de guardar.'; end if;
  if jsonb_typeof(p_definicion -> 'parametros') is distinct from 'array' or jsonb_typeof(p_definicion -> 'condiciones') is distinct from 'array' then raise exception 'El borrador no es válido.'; end if;
  if jsonb_array_length(p_definicion -> 'parametros') > 80 or jsonb_array_length(p_definicion -> 'condiciones') > 80 then raise exception 'Máximo 80 parámetros y 80 condiciones por ficha.'; end if;
  select tipo_material <> 'terminado' into v_materia from public.productos where id = f.producto_id;
  for e in select x from jsonb_array_elements(p_definicion -> 'parametros') x loop
    v_etapa := e ->> 'etapa'; v_nom := btrim(coalesce(e ->> 'nombre', '')); v_uni := btrim(coalesce(e ->> 'unidad', ''));
    select x into b from jsonb_array_elements(f.definicion -> 'parametros') x where x ->> 'etapa' = v_etapa and x ->> 'clave' = e ->> 'clave';
    -- La identidad de un parámetro que ya existía (nombre, unidad, tipo, clase) no se reescribe: otro nombre es otro parámetro.
    if b is not null then v_nom := b ->> 'nombre'; v_uni := coalesce(b ->> 'unidad', ''); v_tipo := b ->> 'tipo';
    else
      v_tipo := coalesce(e ->> 'tipo', 'numero');
      if v_etapa not in ('recepcion', 'planta', 'laboratorio') or v_tipo not in ('numero', 'si_no') then raise exception 'Revise la etapa y el tipo de «%».', v_nom; end if;
      if (v_etapa = 'recepcion') <> v_materia then raise exception 'Esa etapa no corresponde a este producto.'; end if;
      if length(v_nom) not between 2 and 80 or (v_tipo = 'numero' and length(v_uni) not between 1 and 20) then raise exception 'Revise el nombre y la unidad del parámetro.'; end if;
      e := e || jsonb_build_object('clave', gen_random_uuid());
    end if;
    if exists (select 1 from jsonb_array_elements(v_pars) x where x ->> 'etapa' = v_etapa and lower(x ->> 'nombre') = lower(v_nom)) then raise exception '«%» está repetido en la misma etapa.', v_nom; end if;
    v_exi := e ->> 'exigencia'; v_acc := e ->> 'accion';
    if v_exi is null or v_exi not in ('obligatorio', 'opcional', 'condicional') or v_acc is null or v_acc not in ('retener', 'evaluar', 'informativo') then raise exception 'Elija la exigencia y qué pasa si «%» no cumple.', v_nom; end if;
    if coalesce(e ->> 'frecuencia', '') not in ('Por equipo', 'Por lote', 'Por recepción', 'Por contrato', 'Mensual', 'Anual') then raise exception 'Elija la frecuencia de «%».', v_nom; end if;
    if coalesce(e ->> 'base', 'Sin especificar') not in ('Sin especificar', 'Húmeda', 'Seca', 'No aplica') then raise exception 'Elija la base analítica de «%».', v_nom; end if;
    begin
      v_min := (e ->> 'minimo')::numeric; v_max := (e ->> 'maximo')::numeric; v_int := (e ->> 'intervalo')::integer; v_dec := (e ->> 'decimales')::integer;
    exception when others then raise exception 'Revise los números de «%».', v_nom; end;
    if v_tipo = 'proceso' then
      if v_int is not null and v_int not between 15 and 1440 then raise exception 'El intervalo de «%» va de 15 a 1.440 minutos enteros.', v_nom; end if;
      v_min := null; v_max := null;
    else
      v_int := null;
      if v_min > v_max then raise exception 'En «%» el mínimo supera al máximo.', v_nom; end if;
      if v_min < 0 or v_max < 0 or (v_uni = '%' and (v_min > 100 or v_max > 100)) then raise exception 'El límite de «%» está fuera del rango de la unidad.', v_nom; end if;
      if v_tipo = 'si_no' then v_min := null; v_max := null; end if;
      v_sin := case when v_tipo = 'si_no' then e ->> 'aceptado' is null else v_min is null and v_max is null end;
      if b ->> 'clase_tamano' is null and v_sin and v_acc <> 'informativo' then raise exception 'Indique el límite de «%» para aplicar la acción.', v_nom; end if;
      if not v_sin and v_acc = 'informativo' then raise exception 'Defina qué pasa si «%» no cumple su límite.', v_nom; end if;
    end if;
    if v_dec is not null and v_dec not between 0 and 6 then raise exception 'Los decimales de «%» van de 0 a 6.', v_nom; end if;
    v_pars := v_pars || jsonb_build_object('clave', e ->> 'clave', 'etapa', v_etapa, 'nombre', v_nom, 'unidad', v_uni, 'tipo', v_tipo, 'minimo', v_min, 'maximo', v_max,
      'aceptado', case when v_tipo = 'si_no' then e -> 'aceptado' end, 'exigencia', v_exi, 'accion', v_acc, 'frecuencia', e ->> 'frecuencia', 'intervalo', v_int, 'en_certificado', coalesce((e ->> 'en_certificado')::boolean, false),
      'metodo', nullif(left(btrim(coalesce(e ->> 'metodo', '')), 120), ''), 'base', coalesce(e ->> 'base', 'Sin especificar'), 'muestra', nullif(left(btrim(coalesce(e ->> 'muestra', '')), 80), ''), 'decimales', v_dec,
      'fuente', nullif(left(btrim(coalesce(e ->> 'fuente', '')), 120), ''), 'clase_tamano', b ->> 'clase_tamano');
  end loop;
  for e in select x from jsonb_array_elements(p_definicion -> 'condiciones') x loop
    begin v_min := (e ->> 'minimo')::numeric; v_max := (e ->> 'maximo')::numeric; exception when others then raise exception 'Revise los números de la condición.'; end;
    if coalesce(e ->> 'tipo', '') not in ('Cliente', 'Contrato', 'Destino') or length(btrim(coalesce(e ->> 'quien', ''))) not between 2 and 80 or length(btrim(coalesce(e ->> 'respaldo', ''))) not between 2 and 120 or (v_min is null and v_max is null)
      then raise exception 'Complete la condición y su respaldo.'; end if;
    select * into q from public.ana__condicion_ref(e ->> 'tipo', e ->> 'quien', nullif(e ->> 'ref_id', '')::uuid);
    if exists (select 1 from jsonb_array_elements(v_cond) x where x ->> 'ref_id' = q.ref_id::text and x ->> 'clave' = e ->> 'clave' and x ->> 'etapa' = e ->> 'etapa') then raise exception 'Ya existe esa condición para %.', q.quien; end if;
    select x into b from jsonb_array_elements(v_pars) x where x ->> 'clave' = e ->> 'clave' and x ->> 'etapa' = e ->> 'etapa' and x ->> 'tipo' = 'numero';
    if b is null then raise exception 'La condición de % pide un parámetro que no está en la ficha.', q.quien; end if;
    if v_min < 0 or v_max < 0 or (b ->> 'unidad' = '%' and (v_min > 100 or v_max > 100)) or greatest(coalesce(v_min, '-infinity'), coalesce((b ->> 'minimo')::numeric, '-infinity')) > least(coalesce(v_max, 'infinity'), coalesce((b ->> 'maximo')::numeric, 'infinity'))
      then raise exception 'La condición de % es incompatible con la ficha.', q.quien; end if;
    v_cond := v_cond || jsonb_build_object('tipo', e ->> 'tipo', 'quien', q.quien, 'ref_tipo', q.ref_tipo, 'ref_id', q.ref_id, 'clave', e ->> 'clave', 'etapa', e ->> 'etapa', 'nombre', b ->> 'nombre', 'unidad', b ->> 'unidad', 'minimo', v_min, 'maximo', v_max, 'respaldo', btrim(e ->> 'respaldo'));
  end loop;
  update public.ana_fichas set definicion = jsonb_build_object('parametros', v_pars, 'condiciones', v_cond), revision = revision + 1 where id = p_ficha returning revision into v_int;
  insert into public.ana_fichas_eventos (ficha_id, accion, detalle) values (p_ficha, 'Modificación', left(nullif(btrim(coalesce(p_detalle, '')), ''), 200));
  return v_int;
end $$;

-- Qué daría la ficha con unos valores de prueba. No guarda análisis, no cambia lotes y no emite nada.
create function public.ana__simular(p_definicion jsonb, p_valores jsonb) returns jsonb language sql immutable set search_path to 'public', 'pg_temp' as $$
  select coalesce(jsonb_agg(jsonb_build_object('etapa', x ->> 'etapa', 'clave', x ->> 'clave', 'nombre', x ->> 'nombre', 'valor', v, 'resultado',
           case when v is null then case when x ->> 'exigencia' = 'obligatorio' then 'Falta resultado' else 'No exigido' end
                when x ->> 'minimo' is null and x ->> 'maximo' is null and x ->> 'aceptado' is null then case when x ->> 'exigencia' = 'obligatorio' then 'Falta límite' else 'Informativo' end
                when (x ->> 'tipo' = 'si_no' and v = x ->> 'aceptado') or (x ->> 'tipo' = 'numero' and v::numeric between coalesce((x ->> 'minimo')::numeric, '-infinity') and coalesce((x ->> 'maximo')::numeric, 'infinity')) then 'Conforme'
                when x ->> 'accion' = 'retener' then 'Retener' else 'Evaluar' end) order by o), '[]')
    from jsonb_array_elements(p_definicion -> 'parametros') with ordinality e (x, o) cross join lateral (select nullif(btrim(p_valores ->> (x ->> 'etapa' || ':' || (x ->> 'clave'))), '') as v) q
   where x ->> 'tipo' <> 'proceso' and x ->> 'clase_tamano' is null
$$;

create function public.ana_ficha_simular(p_ficha uuid, p_revision integer, p_valores jsonb) returns jsonb language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare f public.ana_fichas; r jsonb;
begin
  if not public.es_personal() then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  select * into f from public.ana_fichas where id = p_ficha for update;
  if f.id is null then raise exception 'Esa versión ya no existe.'; end if;
  begin r := public.ana__simular(f.definicion, coalesce(p_valores, '{}')); exception when invalid_text_representation then raise exception 'Hay un valor que no es un número.'; end;
  if f.estado = 'borrador' and (public.puede_registrar_lotes() or public.autoriza_calidad()) then
    if p_revision is distinct from f.revision then raise exception 'El borrador cambió mientras simulaba. Vuelva a simular.'; end if;
    update public.ana_fichas set simulada_revision = f.revision, simulacion = jsonb_build_object('en', now(), 'valores', p_valores, 'resultado', r) where id = p_ficha;
    insert into public.ana_fichas_eventos (ficha_id, accion) values (p_ficha, 'Simulación realizada');
  end if;
  return r;
end $$;

create function public.ana_ficha_validar(p_ficha uuid, p_revision integer, p_fuente text, p_motivo text) returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare f public.ana_fichas; b public.ana_fichas; v text[];
begin
  if not public.autoriza_calidad() then raise exception 'La validación técnica la da una persona autorizada para Calidad.' using errcode = '42501'; end if;
  select * into f from public.ana_fichas where id = p_ficha for update;
  if f.id is null or f.estado <> 'borrador' then raise exception 'Solo se valida un borrador.'; end if;
  if p_revision is distinct from f.revision then raise exception 'El borrador cambió después de abrirlo. Revíselo otra vez.'; end if;
  select * into b from public.ana_fichas where producto_id = f.producto_id and estado = 'vigente';
  if b.id is distinct from f.base_id then raise exception 'La ficha vigente cambió después de iniciar este borrador. Compárela y vuelva a guardar el borrador.'; end if;
  if f.definicion = coalesce(b.definicion, '{}') then raise exception 'Primero modifique un parámetro o una condición.'; end if;
  v := public.ana__ficha_problemas(f.definicion, (select tipo_material <> 'terminado' from public.productos where id = f.producto_id));
  if cardinality(v) > 0 then raise exception '%.', array_to_string(v, '. '); end if;
  if f.simulada_revision is distinct from f.revision then raise exception 'Simule el impacto de la última modificación.'; end if;
  if length(btrim(coalesce(p_fuente, ''))) < 3 or length(btrim(coalesce(p_motivo, ''))) < 5 then raise exception 'Escriba la fuente documental y el motivo del cambio.'; end if;
  update public.ana_fichas set estado = 'en_revision', fuente = left(btrim(p_fuente), 200), motivo = left(btrim(p_motivo), 300), validada_por = auth.uid(), validada_en = now() where id = p_ficha;
  insert into public.ana_fichas_eventos (ficha_id, accion, detalle) values (p_ficha, 'Validación técnica', left(btrim(p_motivo), 300));
end $$;

create function public.ana_ficha_decidir(p_ficha uuid, p_revision integer, p_decision text, p_motivo text) returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare f public.ana_fichas; b public.ana_fichas; e jsonb; v_orden integer := 0; v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
begin
  if not public.puede_fijar_precios() then raise exception 'Las fichas técnicas las aprueba o devuelve Gerencia.' using errcode = '42501'; end if;
  select * into f from public.ana_fichas where id = p_ficha for update;
  if f.id is null or f.estado <> 'en_revision' then raise exception 'Esa versión no está en revisión.'; end if;
  if p_revision is distinct from f.revision then raise exception 'La versión cambió después de abrirla. Revísela otra vez.'; end if;
  if p_decision = 'devolver' then
    if v_motivo is null or length(v_motivo) < 5 then raise exception 'Escriba por qué se devuelve.'; end if;
    update public.ana_fichas set estado = 'borrador', validada_por = null, validada_en = null, revision = revision + 1 where id = p_ficha;
    insert into public.ana_fichas_eventos (ficha_id, accion, detalle) values (p_ficha, 'Devuelta por Gerencia', left(v_motivo, 300)); return;
  elsif p_decision is distinct from 'aprobar' then raise exception 'Elija aprobar o devolver.'; end if;
  if f.validada_por = auth.uid() then raise exception 'Usted hizo la validación técnica: la aprueba otra persona de Gerencia.' using errcode = '42501'; end if;
  perform pg_advisory_xact_lock(hashtext('ana_ficha:' || f.producto_id));
  select * into b from public.ana_fichas where producto_id = f.producto_id and estado = 'vigente' for update;
  if b.id is distinct from f.base_id then raise exception 'La ficha vigente cambió después de validar esta versión. Devuélvala a Calidad.'; end if;
  -- Primero la versión y después la plantilla: así el registro automático ve lo mismo y no crea otra.
  update public.ana_fichas set estado = 'historica', vigente_hasta = now() where id = b.id;
  update public.ana_fichas set estado = 'vigente', aprobada_por = auth.uid(), aprobada_en = now(), vigente_desde = now() where id = p_ficha;
  for e in select x from jsonb_array_elements(f.definicion -> 'parametros') x where x ->> 'etapa' in ('planta', 'laboratorio') loop
    v_orden := v_orden + 1;
    insert into public.parametros_analisis as p (id, producto_id, momento, nombre, unidad, tipo, minimo, maximo, aceptado, referencia, obligatorio, retiene, orden, activo)
      values ((e ->> 'clave')::uuid, f.producto_id, e ->> 'etapa', e ->> 'nombre', nullif(e ->> 'unidad', ''), e ->> 'tipo', (e ->> 'minimo')::numeric, (e ->> 'maximo')::numeric, (e ->> 'aceptado')::boolean, e ->> 'fuente',
        e ->> 'exigencia' = 'obligatorio', e ->> 'accion' = 'retener', 100 + v_orden, true)
      on conflict (id) do update set minimo = excluded.minimo, maximo = excluded.maximo, aceptado = excluded.aceptado, referencia = excluded.referencia, obligatorio = excluded.obligatorio, retiene = excluded.retiene, activo = true;
  end loop;
  update public.parametros_analisis p set activo = false where p.producto_id = f.producto_id and p.activo
    and not exists (select 1 from jsonb_array_elements(f.definicion -> 'parametros') x where x ->> 'clave' = p.id::text);
  update public.productos r set intervalo_rojo_fenol_min = (x ->> 'intervalo')::integer from jsonb_array_elements(f.definicion -> 'parametros') x
   where r.id = f.producto_id and x ->> 'clave' = 'rojo_fenol' and (x ->> 'intervalo')::integer <> r.intervalo_rojo_fenol_min;
  insert into public.ana_fichas_eventos (ficha_id, accion, detalle) values (p_ficha, 'Aprobada por Gerencia', left(v_motivo, 300));
end $$;

-- Un borrador que ya no hace falta se deja constancia y se archiva como histórico sin haber regido.
create function public.ana_ficha_descartar(p_ficha uuid, p_motivo text) returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
begin
  perform public.ana__exigir_ficha_borrador();
  if length(btrim(coalesce(p_motivo, ''))) < 5 then raise exception 'Escriba por qué se descarta.'; end if;
  update public.ana_fichas set estado = 'historica' where id = p_ficha and estado = 'borrador';
  if not found then raise exception 'Solo se descarta un borrador.'; end if;
  insert into public.ana_fichas_eventos (ficha_id, accion, detalle) values (p_ficha, 'Borrador descartado', left(btrim(p_motivo), 300));
end $$;

-- ═════ Muestras, envíos e informes ═════
create function public.ana__evaluar(p_lote uuid, p_momento text, p_valores jsonb, out valores jsonb, out limites jsonb, out fuera text[], out rechazo text[]) language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare p record; v_txt text; v_num numeric; v_fuera boolean;
begin
  valores := '{}'; limites := '[]'; fuera := '{}'; rechazo := '{}';
  for p in select a.* from public.parametros_analisis a join public.lotes_producidos l on public.producto_plantilla(l.producto_id) = a.producto_id where l.id = p_lote and a.momento = p_momento and a.activo order by a.orden, a.nombre loop
    limites := limites || jsonb_build_object('id', p.id, 'nombre', p.nombre, 'unidad', p.unidad, 'minimo', p.minimo, 'maximo', p.maximo, 'aceptado', p.aceptado, 'obligatorio', p.obligatorio, 'retiene', p.retiene, 'referencia', p.referencia);
    v_txt := nullif(btrim(p_valores ->> p.id::text), ''); continue when v_txt is null;
    if p.tipo = 'numero' then
      begin v_num := replace(v_txt, ',', '.')::numeric; exception when others then raise exception 'El valor de «%» no es un número.', p.nombre; end;
      if v_num < 0 or v_num = 'NaN' or v_num > 1e9 or (p.unidad = '%' and v_num > 100) then raise exception 'El valor de «%» no es posible.', p.nombre; end if;
      valores := valores || jsonb_build_object(p.id::text, v_num); v_fuera := v_num < p.minimo or v_num > p.maximo;
    else
      if v_txt not in ('true', 'false') then raise exception 'Responda Sí o No en «%».', p.nombre; end if;
      valores := valores || jsonb_build_object(p.id::text, v_txt::boolean); v_fuera := v_txt::boolean <> p.aceptado;
    end if;
    if v_fuera then fuera := fuera || p.nombre; if p.retiene then rechazo := rechazo || p.nombre; end if; end if;
  end loop;
end $$;

create function public.ana__exigir_registro() returns void language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
begin
  if not public.puede_registrar_lotes() then raise exception 'Solo producción, almacén, logística o el administrador registran en Análisis.' using errcode = '42501'; end if;
end $$;

create function public.ana__archivos(p jsonb, p_lote uuid) returns text[] language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare v text[];
begin
  select coalesce(array_agg(x), '{}') into v from jsonb_array_elements_text(coalesce(p, '[]')) x;
  if cardinality(v) > 10 then raise exception 'Máximo 10 archivos.'; end if;
  if cardinality(v) > 0 and not public.rutas_calidad_validas(p_lote, v) then raise exception 'Los archivos no corresponden a este registro.'; end if;
  return v;
end $$;

create function public.ana_muestra_registrar(p_lote uuid, p_datos jsonb) returns uuid language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare
  l public.lotes_producidos; o public.ana_muestras; f public.ana_fracciones; v_id uuid; v_uid uuid := nullif(p_datos ->> 'uid', '')::uuid; v_etapa text := nullif(p_datos ->> 'etapa', ''); v_en timestamptz := nullif(p_datos ->> 'tomada_en', '')::timestamptz;
  v_tarde text; v_contra uuid := nullif(p_datos ->> 'contramuestra_de', '')::uuid; v_motivo text := nullif(btrim(p_datos ->> 'motivo'), ''); v_cubre boolean := coalesce(nullif(p_datos ->> 'cubre_lote', '')::boolean, true);
  v_nota text := nullif(btrim(p_datos ->> 'cobertura_nota'), ''); v_ref text := nullif(btrim(p_datos ->> 'referencia'), ''); v_version text; v_kg numeric;
begin
  perform public.ana__exigir_registro();
  if v_uid is null then raise exception 'Vuelva a abrir el formulario: falta su identificador.'; end if;
  select * into l from public.lotes_producidos where id = p_lote for update;
  if l.id is null or l.clase <> 'terminado' then raise exception 'Elija un lote de producto terminado.'; end if;
  select id into v_id from public.ana_muestras where uid = v_uid; if v_id is not null then return v_id; end if;
  if l.estado in ('rechazado', 'en_reproceso') then raise exception 'El lote está %: no lleva muestras nuevas.', case l.estado when 'rechazado' then 'rechazado' else 'en reproceso' end; end if;
  v_version := public.calidad__version_lote(p_lote);
  if p_datos ->> 'version_lote' is distinct from v_version then raise exception 'El lote recibió producción después de abrir esta pantalla. Vuelva a abrirlo y confirme el alcance.'; end if;
  if v_ref is null then raise exception 'Escriba la referencia de la muestra.'; end if;
  v_tarde := public.calidad__tardio(v_en, p_datos ->> 'tardio_motivo');
  if (select p.muestreo_tres_etapas from public.productos p where p.id = public.producto_plantilla(l.producto_id)) then
    if v_etapa is null then raise exception 'Elija la etapa de la muestra: inicio, medio o final.'; end if;
  else v_etapa := null; end if;
  if v_contra is not null then
    select * into o from public.ana_muestras where id = v_contra for update;
    if o.id is null or o.lote_id <> p_lote then raise exception 'La contramuestra debe ser del mismo lote que la muestra observada.'; end if;
    if o.archivada_en is not null or o.contramuestra_de is not null then raise exception 'Esa muestra ya no admite contramuestra.'; end if;
    if exists (select 1 from public.ana_muestras where contramuestra_de = v_contra and archivada_en is null) then raise exception 'Esa muestra ya tiene su contramuestra.'; end if;
    if v_en <= o.tomada_en then raise exception 'La contramuestra se toma después de la muestra observada.'; end if;
    if v_motivo is null or length(v_motivo) < 5 then raise exception 'Escriba el motivo de la contramuestra.'; end if;
    v_etapa := o.etapa; v_cubre := o.cubre_lote; v_nota := coalesce(v_nota, o.cobertura_nota);
  end if;
  if coalesce(o.fraccion_id, nullif(p_datos ->> 'fraccion_id', '')::uuid) is not null then
    select * into f from public.ana_fracciones where id = coalesce(o.fraccion_id, nullif(p_datos ->> 'fraccion_id', '')::uuid);
    if f.id is null or f.lote_id <> p_lote or f.retirada_en is not null or f.version_lote <> v_version then raise exception 'Esa fracción ya no está vigente.'; end if;
    v_cubre := false; v_nota := coalesce(v_nota, 'Fracción ' || f.nombre || ' · ' || f.acta); v_kg := f.kg;
  end if;
  if not v_cubre and v_kg is null then
    if v_nota is null or length(v_nota) < 5 then raise exception 'Escriba qué parte del lote cubre la muestra.'; end if;
    v_kg := nullif(p_datos ->> 'kg', '')::numeric;
    if v_kg is null or v_kg <= 0 or v_kg > l.kg_producidos then raise exception 'Escriba cuántos kilos cubre la muestra, hasta % kg.', l.kg_producidos; end if;
  end if;
  v_kg := coalesce(v_kg, l.kg_producidos);
  if v_kg <= 0 then raise exception 'El lote todavía no tiene producción que muestrear.'; end if;
  if v_contra is null then
    update public.ana_muestras set archivada_en = now(), archivada_motivo = 'La reemplaza una muestra nueva'
     where lote_id = p_lote and archivada_en is null and etapa is not distinct from v_etapa and fraccion_id is not distinct from f.id and (cubre_lote = v_cubre or v_cubre);
  end if;
  insert into public.ana_muestras (uid, lote_id, fraccion_id, etapa, referencia, tomada_en, tardio_motivo, cubre_lote, cobertura_nota, version_lote, kg_cubiertos, contramuestra_de, motivo)
    values (v_uid, p_lote, f.id, v_etapa, left(v_ref, 80), v_en, v_tarde, v_cubre, v_nota, v_version, v_kg, v_contra, left(v_motivo, 300)) returning id into v_id;
  -- Pedir una contramuestra o muestrear otra vez el conjunto deja sin vigencia el dictamen anterior.
  if v_contra is not null then
    if l.estado <> 'retenido' then perform public.cambiar_estado_lote(p_lote, 'retenido', left('Contramuestra solicitada: ' || v_motivo, 300), false); end if;
  elsif l.estado = 'liberado' then perform public.cambiar_estado_lote(p_lote, 'en_analisis', left('Muestra nueva ' || v_ref || ': se evalúa otra vez el conjunto', 300), true);
  end if;
  return v_id;
end $$;

create function public.ana_envio_registrar(p_muestra uuid, p_datos jsonb) returns uuid language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare m public.ana_muestras; v_uid uuid := nullif(p_datos ->> 'uid', '')::uuid; v_en date := nullif(p_datos ->> 'enviado_en', '')::date; v_plazo date := nullif(p_datos ->> 'entrega_prevista', '')::date; v_lab text := nullif(btrim(p_datos ->> 'laboratorio'), '');
begin
  perform public.ana__exigir_registro();
  if v_uid is null then raise exception 'Vuelva a abrir el formulario: falta su identificador.'; end if;
  select * into m from public.ana_muestras where id = p_muestra for update;
  if m.id is null then raise exception 'Esa muestra ya no existe.'; end if;
  if exists (select 1 from public.ana_envios where uid = v_uid) then return p_muestra; end if;
  if m.archivada_en is not null then raise exception 'La muestra está archivada: la reemplazó otra.'; end if;
  if m.version_lote <> public.calidad__version_lote(m.lote_id) then raise exception 'El lote recibió producción: la muestra ya no lo cubre. Registre una nueva.'; end if;
  if exists (select 1 from public.ana_envios where muestra_id = p_muestra) then raise exception 'El envío de esa muestra ya está registrado.'; end if;
  if v_lab is null or length(v_lab) < 2 then raise exception 'Escriba el laboratorio.'; end if;
  if v_en is null or v_plazo is null then raise exception 'Escriba la fecha de envío y la de entrega prevista.'; end if;
  if v_en < (m.tomada_en at time zone 'America/La_Paz')::date or v_en > public.erp__hoy() then raise exception 'El envío va entre la toma de la muestra y hoy.'; end if;
  if v_plazo < v_en then raise exception 'Revise la fecha de entrega: es anterior al envío.'; end if;
  insert into public.ana_envios (muestra_id, uid, laboratorio, enviado_en, entrega_prevista) values (p_muestra, v_uid, left(v_lab, 80), v_en, v_plazo);
  return p_muestra;
end $$;

-- Un documento, varias muestras. Corregir guarda otra versión completa; la anterior queda a la vista.
create function public.ana_informe_registrar(p_datos jsonb) returns uuid language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare
  v_uid uuid := nullif(p_datos ->> 'uid', '')::uuid; v_id uuid; o public.ana_informes; m record; e jsonb; ev record; v_num text := nullif(btrim(p_datos ->> 'numero'), ''); v_fecha date := nullif(p_datos ->> 'fecha', '')::date; v_lab text;
  v_corrige uuid := nullif(p_datos ->> 'corrige_id', '')::uuid; v_por_que text := nullif(btrim(p_datos ->> 'motivo'), ''); v_archivos text[]; v_ids uuid[]; r record; v_ruta_lotes uuid[];
begin
  perform public.ana__exigir_registro();
  if v_uid is null then raise exception 'Vuelva a abrir el formulario: falta su identificador.'; end if;
  if jsonb_typeof(p_datos -> 'muestras') is distinct from 'array' or jsonb_array_length(p_datos -> 'muestras') = 0 then raise exception 'Elija al menos una muestra.'; end if;
  if coalesce(p_datos ->> 'alcance', '') <> 'true' then raise exception 'Confirme que el documento identifica cada muestra y su cantidad.'; end if;
  select array_agg((x ->> 'muestra_id')::uuid order by x ->> 'muestra_id') into v_ids from jsonb_array_elements(p_datos -> 'muestras') x;
  if (select count(distinct x) from unnest(v_ids) x) <> cardinality(v_ids) then raise exception 'Hay una muestra repetida en el informe.'; end if;
  -- Siempre en el mismo orden: dos informes a la vez no se traban.
  perform 1 from public.lotes_producidos where id in (select lote_id from public.ana_muestras where id = any (v_ids)) order by id for update;
  select id into v_id from public.ana_informes where uid = v_uid; if v_id is not null then return v_id; end if;
  if v_corrige is not null then
    select * into o from public.ana_informes where id = v_corrige for update;
    if o.id is null then raise exception 'El informe que corrige ya no existe.'; end if;
    if exists (select 1 from public.ana_informes where corrige_id = v_corrige) then raise exception 'Otra persona ya corrigió ese informe. Abra la versión más reciente.'; end if;
    if v_por_que is null or length(v_por_que) < 5 then raise exception 'Escriba el motivo de la corrección.'; end if;
    if exists (select 1 from public.ana_resultados where informe_id = v_corrige and muestra_id <> all (v_ids)) or cardinality(v_ids) <> (select count(*) from public.ana_resultados where informe_id = v_corrige) then raise exception 'La corrección lleva las mismas muestras que el informe original.'; end if;
    v_num := o.numero; v_lab := o.laboratorio;
  end if;
  if v_num is null then raise exception 'Escriba el número del informe.'; end if;
  if v_fecha is null or v_fecha > public.erp__hoy() then raise exception 'Revise la fecha del informe.'; end if;
  for m in select x.*, e2.laboratorio, e2.enviado_en from public.ana_muestras x left join public.ana_envios e2 on e2.muestra_id = x.id where x.id = any (v_ids) order by x.numero loop
    if m.laboratorio is null then raise exception 'La muestra % todavía no se envió a un laboratorio.', m.codigo; end if;
    v_lab := coalesce(v_lab, m.laboratorio);
    if lower(regexp_replace(m.laboratorio, '\s', '', 'g')) <> lower(regexp_replace(v_lab, '\s', '', 'g')) then raise exception 'La muestra % se envió a otro laboratorio.', m.codigo; end if;
    if v_fecha < m.enviado_en then raise exception 'El informe es anterior al envío de %.', m.codigo; end if;
    if v_corrige is null then
      if m.archivada_en is not null then raise exception 'La muestra % está archivada.', m.codigo; end if;
      if exists (select 1 from public.ana_resultados z join public.ana_informes i on i.id = z.informe_id where z.muestra_id = m.id and not exists (select 1 from public.ana_informes c where c.corrige_id = i.id)) then raise exception 'La muestra % ya tiene informe. Corrija esa versión.', m.codigo; end if;
    end if;
    v_ruta_lotes := v_ruta_lotes || m.lote_id;
  end loop;
  if cardinality(v_ruta_lotes) is distinct from cardinality(v_ids) then raise exception 'Una de las muestras ya no existe.'; end if;
  select coalesce(array_agg(x), '{}') into v_archivos from jsonb_array_elements_text(coalesce(p_datos -> 'archivos', '[]')) x;
  if cardinality(v_archivos) = 0 then raise exception 'Adjunte el respaldo original, en PDF o imagen.'; end if;
  if exists (select 1 from unnest(v_archivos) a where not exists (select 1 from unnest(v_ruta_lotes) q where public.rutas_calidad_validas(q, array[a]))) then raise exception 'El respaldo no corresponde a las muestras del informe.'; end if;
  if v_corrige is null and exists (select 1 from public.ana_informes where laboratorio_norma = lower(regexp_replace(v_lab, '\s', '', 'g')) and numero_norma = upper(regexp_replace(v_num, '[^[:alnum:]]', '', 'g')))
    then raise exception 'Informe ya registrado. Consulte la versión existente.'; end if;
  begin
    insert into public.ana_informes (uid, laboratorio, numero, version, fecha, archivos, corrige_id, correccion_motivo) values (v_uid, v_lab, v_num, coalesce(o.version, 0) + 1, v_fecha, v_archivos, v_corrige, case when v_corrige is not null then left(v_por_que, 300) end) returning id into v_id;
  exception when unique_violation then raise exception 'Informe ya registrado. Consulte la versión existente.'; end;
  for e in select x from jsonb_array_elements(p_datos -> 'muestras') x loop
    select x.* into m from public.ana_muestras x where x.id = (e ->> 'muestra_id')::uuid;
    select * into ev from public.ana__evaluar(m.lote_id, 'laboratorio', coalesce(e -> 'valores', '{}'));
    if ev.valores = '{}' then raise exception 'Faltan resultados de %. El respaldo solo no constituye un análisis.', m.codigo; end if;
    insert into public.ana_resultados (informe_id, muestra_id, valores, limites, fuera_limite, fuera_rechazo, ficha_id)
      select v_id, m.id, ev.valores, ev.limites, ev.fuera, ev.rechazo, public.ana__ficha_vigente(public.producto_plantilla(l.producto_id)) from public.lotes_producidos l where l.id = m.lote_id;
  end loop;
  -- Solo los lotes que ese informe respalda vuelven a revisión.
  if v_corrige is not null then
    for r in select distinct l.id from public.ana_resultados z join public.ana_muestras x on x.id = z.muestra_id join public.lotes_producidos l on l.id = x.lote_id where z.informe_id = v_corrige and z.analisis_id is not null and l.estado = 'liberado' loop
      perform public.cambiar_estado_lote(r.id, 'en_analisis', left('Corrección del informe ' || v_num || ': ' || v_por_que, 300), true);
    end loop;
    update public.ana_fracciones f set estado = 'por_dictaminar' where f.estado in ('liberada', 'restringida') and f.id in (select x.fraccion_id from public.ana_resultados z join public.ana_muestras x on x.id = z.muestra_id where z.informe_id = v_corrige);
  end if;
  return v_id;
end $$;

-- Validar confirma la transcripción: recién entonces los resultados respaldan la evaluación. No libera.
create function public.ana_informe_validar(p_informe uuid, p_confirma boolean) returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare i public.ana_informes; r record; v_id uuid; v_corrige uuid; v_estado text;
begin
  if not public.autoriza_calidad() then raise exception 'La transcripción la valida una persona autorizada para Calidad.' using errcode = '42501'; end if;
  perform 1 from public.lotes_producidos where id in (select m.lote_id from public.ana_resultados z join public.ana_muestras m on m.id = z.muestra_id where z.informe_id = p_informe) order by id for update;
  select * into i from public.ana_informes where id = p_informe for update;
  if i.id is null then raise exception 'Ese informe ya no existe.'; end if;
  if i.validado_en is not null then return; end if;
  if exists (select 1 from public.ana_informes where corrige_id = p_informe) then raise exception 'Ese informe tiene una versión más reciente: valide esa.'; end if;
  if not coalesce(p_confirma, false) then raise exception 'Confirme que contrastó todos los resultados con el respaldo original.'; end if;
  for r in select z.*, m.lote_id, m.codigo, m.etapa, m.tomada_en, m.tardio_motivo, m.cubre_lote, m.cobertura_nota, m.version_lote, m.kg_cubiertos, m.fraccion_id, f.nombre as fraccion from public.ana_resultados z join public.ana_muestras m on m.id = z.muestra_id
             left join public.ana_fracciones f on f.id = m.fraccion_id where z.informe_id = p_informe order by m.numero loop
    select estado into v_estado from public.lotes_producidos where id = r.lote_id;
    select analisis_id into v_corrige from public.ana_resultados where informe_id = i.corrige_id and muestra_id = r.muestra_id;
    insert into public.analisis_lote (uid, lote_id, tipo, etapa, laboratorio, numero_informe, fecha_muestra, tomada_en, tardio_motivo, parcial, cubre_lote, cobertura_nota, version_lote, kg_cubiertos, valores, limites, fuera_limite, fuera_rechazo, archivos, nota,
        corrige_id, correccion_motivo, ana_ficha_id, creado_en)
      values (gen_random_uuid(), r.lote_id, 'laboratorio', r.etapa, i.laboratorio, i.numero, (r.tomada_en at time zone 'America/La_Paz')::date, r.tomada_en, r.tardio_motivo, false, r.cubre_lote,
        case when not r.cubre_lote then coalesce(r.cobertura_nota, 'Fracción ' || r.fraccion) end, case when r.cubre_lote then r.version_lote end, r.kg_cubiertos, r.valores, r.limites, r.fuera_limite, r.fuera_rechazo, i.archivos, 'Muestra ' || r.codigo || ' · informe v' || i.version,
        v_corrige, case when v_corrige is not null then i.correccion_motivo end, r.ficha_id, clock_timestamp()) returning id into v_id;
    update public.ana_resultados set analisis_id = v_id where informe_id = p_informe and muestra_id = r.muestra_id;
    if cardinality(r.fuera_rechazo) > 0 then perform public.cambiar_estado_lote(r.lote_id, 'retenido', left('Fuera de límite (rechazo): ' || array_to_string(r.fuera_rechazo, ', '), 300), true);
    elsif v_estado = 'liberado' and (v_corrige is not null or cardinality(r.fuera_limite) > 0 or not r.cubre_lote) then perform public.cambiar_estado_lote(r.lote_id, 'en_analisis', left('Su evaluación cambió: informe ' || i.numero, 300), true);
    elsif v_estado = 'en_produccion' then perform public.cambiar_estado_lote(r.lote_id, 'en_analisis', 'Informe de laboratorio validado', true); end if;
  end loop;
  update public.ana_informes set validado_por = auth.uid(), validado_en = now() where id = p_informe;
end $$;

-- ═════ Mediciones de planta ═════
-- Pesos en gramos: la suma manda y los porcentajes salen de ella.
create function public.ana__pesos(p jsonb, p_claves text[], p_exacta boolean) returns jsonb language plpgsql immutable set search_path to 'public', 'pg_temp' as $$
declare k text; v numeric; t numeric; s numeric := 0; o jsonb := '{}';
begin
  if jsonb_typeof(p) is distinct from 'object' then raise exception 'Escriba los pesos de la muestra.'; end if;
  foreach k in array array['total'] || p_claves loop
    begin v := replace(nullif(btrim(p ->> k), ''), ',', '.')::numeric; exception when others then raise exception 'Hay un peso que no es un número.'; end;
    if v < 0 or v = 'NaN' or v > 100000 then raise exception 'Hay un peso que no es posible.'; end if;
    if k = 'total' then t := v; if t is null or t <= 0 then raise exception 'El peso de la muestra debe ser mayor que cero.'; end if;
    elsif v is null then if p_exacta then raise exception 'Escriba todos los pesos. Use 0 solo si lo comprobó.'; end if; continue;
    else s := s + v; end if;
    o := o || jsonb_build_object(k, v);
  end loop;
  if s > t or (p_exacta and s <> t) then raise exception 'Los pesos deben sumar el total de la muestra: van % de % g.', trim_scale(s), trim_scale(t); end if;
  return o;
end $$;

create function public.ana__clase(c1 numeric, c2 numeric, c3 numeric) returns text language sql immutable set search_path to 'public', 'pg_temp' as $$
  select case when c1 > 80 then 'C-1' when c2 > 80 then 'C-2' when c3 > 80 then 'C-3' else (
    select case count(*) when 0 then 'Sin clase' when 1 then max(x) else 'Revisión por coincidencia' end from unnest(array_remove(array[
      case when c1 + c2 >= 70 and c1 > c2 then 'C-1:C-2' when c1 + c2 >= 70 and c2 > c1 then 'C-2:C-1' end, case when c2 + c3 >= 80 and c3 <= 30 then 'C-2:C-3' end], null)) x) end
$$;

create function public.ana_analisis_planta(p_lote uuid, p_datos jsonb) returns uuid language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare v_id uuid; v_uid uuid := nullif(p_datos ->> 'uid', '')::uuid; l public.lotes_producidos; v_ref text := nullif(btrim(p_datos ->> 'referencia'), ''); v_pesos jsonb; v_clase text; v_calc text; v_fund text := nullif(btrim(p_datos ->> 'fundamento'), ''); d jsonb := p_datos; c record; t numeric;
begin
  perform public.ana__exigir_registro();
  if v_uid is null then raise exception 'Vuelva a abrir el formulario: falta su identificador.'; end if;
  select * into l from public.lotes_producidos where id = p_lote for update;
  if l.id is null then raise exception 'No existe ese lote.'; end if;
  select id into v_id from public.analisis_lote where uid = v_uid; if v_id is not null then return v_id; end if;
  if v_ref is null then raise exception 'Escriba la referencia de la muestra.'; end if;
  select max(id::text) filter (where clase_tamano = 'C-1') as c1, max(id::text) filter (where clase_tamano = 'C-2') as c2, max(id::text) filter (where clase_tamano = 'C-3') as c3 into c
    from public.parametros_analisis where producto_id = public.producto_plantilla(l.producto_id) and activo;
  if c.c1 is not null and c.c2 is not null and c.c3 is not null then
    v_pesos := public.ana__pesos(p_datos -> 'pesos', array['c1', 'c2', 'c3', 'fuera'], true); t := (v_pesos ->> 'total')::numeric;
    select clase_tamano into v_clase from public.productos where id = l.producto_id;
    v_calc := public.ana__clase(100 * (v_pesos ->> 'c1')::numeric / t, 100 * (v_pesos ->> 'c2')::numeric / t, 100 * (v_pesos ->> 'c3')::numeric / t);
    if v_clase is distinct from v_calc and (v_fund is null or length(v_fund) < 5) then raise exception 'La composición da % y el lote es %: escriba el fundamento.', v_calc, coalesce(v_clase, 'sin clase'); end if;
    d := jsonb_set(d, '{valores}', coalesce(d -> 'valores', '{}') || jsonb_build_object(c.c1, round(100 * (v_pesos ->> 'c1')::numeric / t, 4), c.c2, round(100 * (v_pesos ->> 'c2')::numeric / t, 4), c.c3, round(100 * (v_pesos ->> 'c3')::numeric / t, 4)));
  end if;
  v_id := public.calidad_evaluar_lote(p_lote, d || jsonb_build_object('tipo', 'planta', 'parcial', false, 'laboratorio', null, 'numero_informe', null, 'etapa', null));
  insert into public.ana_mediciones (analisis_id, referencia, temperatura_c, pesos, clase_declarada, clase_calculada, fundamento)
    values (v_id, left(v_ref, 80), replace(nullif(btrim(p_datos ->> 'temperatura_c'), ''), ',', '.')::numeric, v_pesos, v_clase, v_calc, case when v_clase is distinct from v_calc then left(v_fund, 300) end);
  return v_id;
exception when invalid_text_representation then raise exception 'La temperatura no es un número.';
end $$;

-- La muestra observada nace con lo que se hizo: abre la desviación y anota la acción en un solo paso.
create function public.ana_proceso_registrar(p_datos jsonb) returns uuid language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare v_id uuid; v_antes boolean; v_acc text := nullif(btrim(p_datos ->> 'accion'), ''); v_pesos jsonb; v_claves text[]; v_desv uuid; d jsonb := p_datos; v_uid uuid := nullif(p_datos ->> 'uid', '')::uuid; v_avisa text := nullif(btrim(p_datos ->> 'avisado_a'), '');
begin
  if v_uid is null then raise exception 'Vuelva a abrir el formulario: falta su identificador.'; end if;
  perform pg_advisory_xact_lock(hashtext('ana_proceso:' || v_uid));
  v_antes := exists (select 1 from public.pruebas_rojo_fenol where uid = v_uid union all select 1 from public.calidad_seleccion where uid = v_uid);
  if p_datos ->> 'tipo' = 'seleccion' and jsonb_typeof(p_datos -> 'pesos') = 'object' and not v_antes then
    select array_agg(k) into v_claves from jsonb_object_keys(p_datos -> 'pesos') k where k <> 'total' and nullif(btrim(p_datos -> 'pesos' ->> k), '') is not null;
    if v_claves is null then raise exception 'Registre al menos una medición. Use 0 solo si lo comprobó.'; end if;
    v_pesos := public.ana__pesos(p_datos -> 'pesos', v_claves, false);
    -- Las claves son parámetros de la plantilla en %: el valor que se compara con el límite sale del peso.
    d := jsonb_set(d, '{valores}', coalesce(d -> 'valores', '{}') || (select jsonb_object_agg(k, round(100 * (v_pesos ->> k)::numeric / (v_pesos ->> 'total')::numeric, 4)) from unnest(v_claves) k));
  end if;
  if not v_antes and (p_datos ->> 'resultado' in ('crudo', 'revisar') or p_datos ->> 'evaluacion' = 'desviado') and public.puede_registrar_lotes() and (v_acc is null or length(v_acc) < 5) then raise exception 'Escriba la acción correctiva realizada.'; end if;
  v_id := public.calidad_registrar_proceso(d);
  if v_antes then return v_id; end if;
  if v_pesos is not null then insert into public.ana_mediciones (seleccion_id, pesos) values (v_id, v_pesos); end if;
  if v_acc is not null and public.puede_registrar_lotes() then
    select id into v_desv from public.calidad_desviaciones where (prueba_id = v_id or seleccion_id = v_id) and cerrada_en is null;
    if v_desv is not null then insert into public.calidad_seguimientos (desviacion_id, avisado_a, accion, sin_evidencia) values (v_desv, coalesce(v_avisa, 'Turno en curso'), left(v_acc, 300), 'Anotada al registrar la muestra'); end if;
  end if;
  return v_id;
end $$;

-- ═════ Requisitos que agrega Análisis ═════
create function public.ana__requisitos(p_lote uuid) returns table (requisito text, cumple boolean, exige_motivo boolean) language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare l public.lotes_producidos; v text; r public.ana_recepciones;
begin
  select * into l from public.lotes_producidos where id = p_lote; exige_motivo := false; cumple := false;
  if l.clase = 'aditivo' then
    select a.* into r from public.ana_recepciones a join public.recepciones_planta q on q.id = a.recepcion_id where q.lote_id = p_lote order by a.creado_en desc limit 1;
    if r.decision in ('retenido', 'rechazado') then requisito := 'Recepción sin retención: la última revisión lo ' || case r.decision when 'retenido' then 'retuvo' else 'rechazó' end; return next; end if;
    if r.certificado = 'observado' then requisito := 'Certificado del proveedor sin observaciones'; return next; end if;
    if r.inspeccion = 'con_observaciones' then requisito := 'Inspección física sin observaciones'; return next; end if;
    return;
  end if;
  if l.clase <> 'terminado' then return; end if;
  select string_agg(distinct i.numero || ' v' || i.version, ', ') into v from public.ana_informes i join public.ana_resultados z on z.informe_id = i.id join public.ana_muestras m on m.id = z.muestra_id
   where m.lote_id = p_lote and m.archivada_en is null and i.validado_en is null and not exists (select 1 from public.ana_informes c where c.corrige_id = i.id);
  if v is not null then requisito := 'Informe por validar en Laboratorio: ' || v; return next; end if;
  select string_agg(m.codigo, ', ') into v from public.ana_muestras m where m.lote_id = p_lote and m.contramuestra_de is not null and m.archivada_en is null
     and not exists (select 1 from public.ana_resultados z join public.ana_informes i on i.id = z.informe_id where z.muestra_id = m.id and i.validado_en is not null);
  if v is not null then requisito := 'Contramuestra pendiente de resultado: ' || v; return next; end if;
  select string_agg(f.nombre, ', ' order by f.nombre) into v from public.ana_fracciones f where f.lote_id = p_lote and f.retirada_en is null;
  if v is not null then requisito := 'El lote está separado en fracciones (' || v || '): cada una lleva su dictamen y el conjunto no se libera'; return next; end if;
  select string_agg(o.codigo, ', ' order by o.codigo) into v from public.lotes_entrada_lote(p_lote) x join public.lotes_producidos o on o.id = x.lote_id where o.clase in ('materia_prima', 'aditivo') and o.estado in ('retenido', 'rechazado');
  if v is not null then requisito := 'Recepción de origen sin retención: ' || v; return next; end if;
end $$;

do $parche$
declare r record; d text; v text;
begin
  for r in select * from (values
    ('calidad__requisitos(uuid)', 'return query select * from public.calidad__requisitos_integridad(p_lote);', 'return query select * from public.calidad__requisitos_integridad(p_lote); return query select * from public.ana__requisitos(p_lote);'),
    ('calidad__requisitos(uuid)', 'requisito := ''Análisis del aditivo (laboratorio o planta)'';', 'return query select * from public.ana__requisitos(p_lote); requisito := ''Análisis del aditivo (laboratorio o planta)'';'),
    ('decidir_lote(uuid, text, text, text)', 'if l.estado = ''liberado'' then raise exception ''El lote ya está liberado.''; end if;', 'if l.estado = ''liberado'' then raise exception ''El lote ya está liberado.''; end if; if l.clase = ''terminado'' and l.estado = ''retenido'' then if not public.autoriza_calidad() then raise exception ''La retención la levanta una persona autorizada para Calidad.'' using errcode = ''42501''; end if; if v_motivo is null or length(v_motivo) < 5 then raise exception ''El lote está retenido: un resultado favorable no lo levanta solo. Escriba el fundamento.''; end if; end if;'),
    ('exi_reservar(jsonb)', 'where e.disponible_kg > 0 order by', 'where e.disponible_kg > 0 and (v_lote is not null or public.ana__pedido_falta(null, v_pedido, li.nota_id, e.lote_id) is null) order by'),
    ('alm__libres(uuid)', 'if libre > 0 or propio > 0 then return next; end if;', 'if (libre > 0 or propio > 0) and public.ana__pedido_falta(p.asignacion_id, null, p.nota_id, l.id) is not null then situacion := ''No apto para este pedido: '' || public.ana__pedido_falta(p.asignacion_id, null, p.nota_id, l.id); libre := 0; lote_libre := 0; return next; elsif libre > 0 or propio > 0 then return next; end if;'),
    ('seguimiento_documentos_publico(text, text)', 'where lp.estado = ''liberado''', 'where lp.estado = ''liberado'' and public.ana__coa_entregable(lp.id)')
  ) x (f, antes, despues) loop
    d := pg_get_functiondef(('public.' || r.f)::regprocedure);
    if (length(d) - length(replace(d, r.antes, ''))) / length(r.antes) <> 1 then raise exception 'AN-08: la función % no es la esperada.', r.f; end if;
    execute replace(d, r.antes, r.despues);
  end loop;
end $parche$;

-- Un resultado se compara con el límite con que se registró: una ficha nueva no lo recalcula.
create or replace function public.calidad__evaluacion(p_lote uuid)
 returns table(parametro_id uuid, nombre text, momento text, etapa text, unidad text, minimo numeric, maximo numeric, aceptado boolean, referencia text, obligatorio boolean, retiene boolean, valor jsonb, dictamen text, analisis_id uuid, tomada_en timestamp with time zone)
 language sql stable security definer set search_path to 'public', 'pg_temp' as $function$
  with l as (
    select x.id, public.producto_plantilla(x.producto_id) as plantilla from public.lotes_producidos x where x.id = p_lote
  ), a as (
    select a.* from public.analisis_lote a where a.lote_id = p_lote and not exists (select 1 from public.analisis_lote c where c.corrige_id = a.id)
  ), p as (
    select p.*, e.etapa from l join public.parametros_analisis p on p.producto_id = l.plantilla and p.activo
      join public.productos pr on pr.id = l.plantilla
      cross join lateral unnest(case when pr.muestreo_tres_etapas and p.momento = 'laboratorio' and p.nombre ~* 'aflatoxina' then array['inicio', 'medio', 'final'] else array[null::text] end) e (etapa)
  ), v as (
    select p.id, p.nombre, p.momento, p.etapa, p.unidad, p.tipo, p.clase_tamano, p.orden, r.valor, r.id as analisis_id, r.en,
           case when k.x is null then p.minimo else (k.x ->> 'minimo')::numeric end as minimo, case when k.x is null then p.maximo else (k.x ->> 'maximo')::numeric end as maximo,
           case when k.x is null then p.aceptado else (k.x ->> 'aceptado')::boolean end as aceptado, case when k.x is null then p.referencia else k.x ->> 'referencia' end as referencia,
           case when k.x is null then p.obligatorio else (k.x ->> 'obligatorio')::boolean end as obligatorio, case when k.x is null then p.retiene else (k.x ->> 'retiene')::boolean end as retiene
      from p left join lateral (
        select a.id, a.limites, coalesce(a.valores -> p.id::text, a.valores -> p.nombre) as valor, coalesce(a.tomada_en, a.fecha_muestra::timestamp at time zone 'America/La_Paz', a.creado_en) as en
          from a where (a.tipo = p.momento or a.valores ? p.id::text) and (p.etapa is null or a.etapa = p.etapa) and coalesce(a.valores -> p.id::text, a.valores -> p.nombre) is not null
         order by a.creado_en desc limit 1) r on true
        left join lateral (select x from jsonb_array_elements(r.limites) x where x ->> 'id' = p.id::text limit 1) k on true
  )
  select v.id, v.nombre, v.momento, v.etapa, v.unidad, v.minimo, v.maximo, v.aceptado, v.referencia, v.obligatorio, v.retiene, v.valor,
         case when v.valor is null then 'sin_dato'
              when (v.tipo = 'numero' and v.minimo is null and v.maximo is null) or (v.tipo = 'si_no' and v.aceptado is null) then case when v.obligatorio and v.clase_tamano is null then 'sin_limite' else 'informativo' end
              when (v.tipo = 'numero' and (v.valor #>> '{}')::numeric between coalesce(v.minimo, '-infinity') and coalesce(v.maximo, 'infinity'))
                or (v.tipo = 'si_no' and (v.valor #>> '{}')::boolean = v.aceptado) then 'conforme'
              when v.retiene then 'rechazo' else 'evaluacion' end,
         v.analisis_id, v.en
    from v order by v.momento desc, v.orden, v.nombre, v.etapa
$function$;

-- ═════ Dictamen ═════
create function public.ana__evidencia(p_lote uuid) returns jsonb language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select jsonb_build_object('ficha', (select 'v' || f.version from public.lotes_producidos l join public.ana_fichas f on f.producto_id = public.producto_plantilla(l.producto_id) and f.estado = 'vigente' where l.id = p_lote),
    'resultados', (select coalesce(jsonb_agg(jsonb_build_object('nombre', e.nombre, 'etapa', e.etapa, 'momento', e.momento, 'unidad', e.unidad, 'minimo', e.minimo, 'maximo', e.maximo, 'aceptado', e.aceptado, 'valor', e.valor, 'dictamen', e.dictamen, 'analisis_id', e.analisis_id)), '[]') from public.calidad__evaluacion(p_lote) e where e.valor is not null),
    'informes', (select coalesce(jsonb_agg(distinct a.laboratorio || ' · ' || a.numero_informe), '[]') from public.analisis_lote a where a.lote_id = p_lote and a.tipo = 'laboratorio' and a.numero_informe is not null and not exists (select 1 from public.analisis_lote c where c.corrige_id = a.id)),
    'pendientes', (select coalesce(jsonb_agg(q.requisito), '[]') from public.calidad__requisitos(p_lote) q where not q.cumple))
$$;

create function public.ana_dictaminar(p_lote uuid, p_datos jsonb) returns uuid language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare l public.lotes_producidos; v_dec text := p_datos ->> 'decision'; v_motivo text := nullif(btrim(p_datos ->> 'motivo'), ''); v_uid uuid := nullif(p_datos ->> 'uid', '')::uuid; v_id uuid; v_falta text; v_ev jsonb; v_cambio uuid; v_resuelve boolean := coalesce((p_datos ->> 'resuelve')::boolean, false); v_muestra uuid;
begin
  if v_dec is null or v_dec not in ('liberado', 'restringido', 'contramuestra', 'reproceso', 'rechazado', 'retenido', 'evaluacion') then raise exception 'Elija la decisión.'; end if;
  perform public.ana__exigir_registro();
  if v_uid is null then raise exception 'Vuelva a abrir el formulario: falta su identificador.'; end if;
  select * into l from public.lotes_producidos where id = p_lote for update;
  if l.id is null or l.clase <> 'terminado' then raise exception 'Elija un lote de producto terminado.'; end if;
  select id into v_id from public.ana_dictamenes where uid = v_uid; if v_id is not null then return v_id; end if;
  if v_motivo is null or length(v_motivo) < 5 then raise exception 'Escriba el fundamento.'; end if;
  v_motivo := left(v_motivo, 280);
  if p_datos ->> 'version_lote' is distinct from public.calidad__version_lote(p_lote) or p_datos ->> 'estado' is distinct from l.estado or p_datos ->> 'evidencia' is distinct from md5(public.ana__evidencia(p_lote)::text)
    then raise exception 'Cambió la evidencia del lote después de abrir esta pantalla. Revíselo otra vez.'; end if;
  if v_dec <> 'retenido' then
    -- Retener lo puede cualquiera que registra; lo demás es dictamen: persona ajena a la producción del lote.
    perform public.calidad__exigir_ajeno(p_lote, 'dictaminar');
    if (l.estado = 'retenido' or v_dec in ('evaluacion', 'restringido', 'contramuestra')) and not public.autoriza_calidad() then raise exception 'Lo decide una persona autorizada para Calidad.' using errcode = '42501'; end if;
  end if;
  v_ev := public.ana__evidencia(p_lote);
  if v_dec in ('liberado', 'restringido') then
    if l.estado = 'retenido' then raise exception 'El lote está retenido: primero se resuelve la retención.'; end if;
    select string_agg(requisito, '; ') into v_falta from public.calidad__requisitos(p_lote) where not cumple and not exige_motivo;
    if v_falta is not null then raise exception 'Para dictaminar falta: %.', v_falta; end if;
  end if;
  if v_dec = 'liberado' then perform public.calidad_dictaminar(p_lote, 'liberar', v_motivo, p_datos ->> 'version_lote');
  elsif v_dec = 'restringido' then
    if length(v_motivo) < 8 then raise exception 'Detalle el destino autorizado.'; end if;
    -- El despacho solo reconoce lotes liberados: con restricción queda detenido y sale únicamente con su excepción autorizada.
    perform public.cambiar_estado_lote(p_lote, 'retenido', 'Restringido: ' || v_motivo, false);
  elsif v_dec = 'evaluacion' then
    if l.estado <> 'retenido' then raise exception 'El lote no está retenido.'; end if;
    if public.calidad__retencion_confirmada(p_lote) then raise exception 'Calidad confirmó la retención de una desviación: corresponde reproceso o rechazo.'; end if;
    if public.calidad__desviaciones_abiertas(p_lote) > 0 then raise exception 'Hay una desviación de proceso sin cerrar: ciérrela primero en Control en proceso.'; end if;
    select string_agg(m.codigo, ', ') into v_falta from public.ana_muestras m where m.lote_id = p_lote and m.contramuestra_de is not null and m.archivada_en is null and not exists (select 1 from public.ana_resultados z join public.ana_informes i on i.id = z.informe_id where z.muestra_id = m.id and i.validado_en is not null);
    if v_falta is not null then raise exception 'La contramuestra % sigue sin resultado validado.', v_falta; end if;
    select string_agg(e.nombre, ', ') into v_falta from public.calidad__evaluacion(p_lote) e where e.dictamen = 'rechazo';
    if v_falta is not null then raise exception 'El resultado vigente sigue en rechazo: %. Pida contramuestra, reproceso o rechazo.', v_falta; end if;
    perform public.cambiar_estado_lote(p_lote, 'en_analisis', 'Retención resuelta: ' || v_motivo, false);
  elsif v_dec in ('contramuestra', 'retenido') then
    if l.estado = 'retenido' and v_dec = 'retenido' then raise exception 'El lote ya está retenido.'; end if;
    if l.estado in ('rechazado', 'en_reproceso') then raise exception 'El lote está %.', case l.estado when 'rechazado' then 'rechazado' else 'en reproceso' end; end if;
    if l.estado <> 'retenido' then perform public.cambiar_estado_lote(p_lote, 'retenido', case v_dec when 'contramuestra' then 'Contramuestra solicitada: ' else '' end || v_motivo, false); end if;
  else
    perform public.calidad_decidir_no_conforme(p_lote, jsonb_build_object('decision', case v_dec when 'reproceso' then 'reprocesar' else 'rechazar' end, 'motivo', v_motivo, 'ubicacion', p_datos ->> 'ubicacion', 'evidencias', coalesce(p_datos -> 'archivos', '[]')));
  end if;
  select id into v_cambio from public.cambios_estado_lote where lote_id = p_lote and creado_en >= now() order by creado_en desc limit 1;
  insert into public.ana_dictamenes (uid, lote_id, decision, motivo, version_lote, kg, saldo_kg, evidencia, cambio_id) values (v_uid, p_lote, v_dec, v_motivo, public.calidad__version_lote(p_lote), l.kg_producidos, l.saldo_kg, v_ev, v_cambio) returning id into v_id;
  return v_id;
end $$;

create function public.ana__huella(p_lote uuid) returns text language sql stable security definer set search_path to 'public', 'pg_temp' as $$ select md5(public.ana__evidencia(p_lote)::text) $$;

-- Producción nueva en un lote liberado: el dictamen y el certificado cubrían otra cantidad. El silo ya lo hacía con su llenado;
-- esto cubre las demás vías. Los sacos que heredan de su silo siguen la regla de sus lotes de origen.
create function public.ana__trg_produccion_nueva() returns trigger language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare v_antes text;
begin
  if not exists (select 1 from public.lotes_producidos l where l.id = new.lote_id and l.clase = 'terminado' and l.estado = 'liberado' and (l.presentacion = 'granel' or cardinality(public.origenes_silo_ids(l.id)) = 0)) then return null; end if;
  select respaldo ->> 'produccion' into v_antes from public.coa_versiones where lote_id = new.lote_id and sustituida_en is null;
  if v_antes is not null and v_antes <> public.calidad__version_lote(new.lote_id) then
    perform public.cambiar_estado_lote(new.lote_id, 'en_analisis', 'Cambió la producción del lote después de liberado: requiere cobertura nueva del conjunto', true);
  end if;
  return null;
end $$;
create constraint trigger ana_produccion_nueva after insert on public.movimientos_lote deferrable initially deferred for each row when (new.tipo in ('produccion', 'correccion')) execute function public.ana__trg_produccion_nueva();

-- ═════ Fracciones segregadas ═════
create function public.ana_fracciones_registrar(p_lote uuid, p_datos jsonb) returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare l public.lotes_producidos; e jsonb; v_suma numeric := 0; v_n integer := 0; v_arch text[]; v_uid uuid; v_version text;
begin
  perform public.ana__exigir_registro();
  if not public.autoriza_calidad() then raise exception 'La segregación la registra una persona autorizada para Calidad.' using errcode = '42501'; end if;
  select * into l from public.lotes_producidos where id = p_lote for update;
  if l.id is null or l.clase <> 'terminado' then raise exception 'Elija un lote de producto terminado.'; end if;
  if jsonb_typeof(p_datos -> 'fracciones') is distinct from 'array' or jsonb_array_length(p_datos -> 'fracciones') not between 2 and 8 then raise exception 'Escriba de 2 a 8 fracciones.'; end if;
  v_uid := nullif(p_datos -> 'fracciones' -> 0 ->> 'uid', '')::uuid;
  if exists (select 1 from public.ana_fracciones where uid = v_uid) then return; end if;
  if l.estado not in ('en_analisis', 'en_produccion', 'retenido') then raise exception 'Solo se separa un lote que espera dictamen o está retenido.'; end if;
  if exists (select 1 from public.ana_fracciones where lote_id = p_lote and retirada_en is null) then raise exception 'El lote ya tiene fracciones vigentes.'; end if;
  v_version := public.calidad__version_lote(p_lote);
  if p_datos ->> 'version_lote' is distinct from v_version then raise exception 'El lote recibió producción después de abrir esta pantalla. Vuelva a abrirlo.'; end if;
  v_arch := public.ana__archivos(p_datos -> 'archivos', p_lote);
  if cardinality(v_arch) = 0 then raise exception 'Adjunte el acta de la segregación física.'; end if;
  for e in select x from jsonb_array_elements(p_datos -> 'fracciones') x loop
    v_suma := v_suma + coalesce((e ->> 'kg')::numeric, 0); v_n := v_n + 1;
    insert into public.ana_fracciones (uid, lote_id, nombre, kg, ubicacion, acta, archivos, motivo, version_lote)
      values ((e ->> 'uid')::uuid, p_lote, chr(64 + v_n), (e ->> 'kg')::numeric, btrim(e ->> 'ubicacion'), btrim(p_datos ->> 'acta'), v_arch, btrim(p_datos ->> 'motivo'), v_version);
  end loop;
  if v_suma <> l.saldo_kg then raise exception 'Las fracciones deben sumar el saldo en planta: van % de % kg.', trim_scale(v_suma), trim_scale(l.saldo_kg); end if;
exception when check_violation or not_null_violation then raise exception 'Complete los kilos y la ubicación de cada fracción, el acta y el motivo.';
end $$;

create function public.ana__fraccion_falta(p_fraccion uuid) returns text[] language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare f public.ana_fracciones; v text[] := '{}'; v_l text; v_ext boolean;
begin
  select * into f from public.ana_fracciones where id = p_fraccion;
  if f.retirada_en is not null then return array['La fracción ya no está vigente']; end if;
  if f.version_lote <> public.calidad__version_lote(f.lote_id) then v := v || 'El lote recibió producción después de separarla'::text; end if;
  if public.calidad__desviaciones_abiertas(f.lote_id) > 0 then v := v || 'Hay desviaciones de proceso sin cerrar'::text; end if;
  v_ext := public.calidad__exige_externo(f.lote_id);
  -- Cada fracción responde con su propia muestra: lo medido en otra o en el conjunto no la cubre.
  with propias as (
    select z.valores, z.limites from public.ana_resultados z join public.ana_muestras m on m.id = z.muestra_id join public.ana_informes i on i.id = z.informe_id
     where m.fraccion_id = p_fraccion and m.archivada_en is null and i.validado_en is not null and not exists (select 1 from public.ana_informes c where c.corrige_id = i.id) order by i.creado_en desc limit 1)
  select case when not exists (select 1 from propias) then case when v_ext then 'Falta una muestra independiente con su informe validado' end
              else (select 'Laboratorio sin conformidad en ' || string_agg(x ->> 'nombre', ', ') from propias p cross join lateral jsonb_array_elements(p.limites) x
                     where ((x ->> 'obligatorio')::boolean and (not p.valores ? (x ->> 'id') or (x ->> 'minimo' is null and x ->> 'maximo' is null and x ->> 'aceptado' is null)))
                        or case when jsonb_typeof(p.valores -> (x ->> 'id')) = 'number' then (p.valores ->> (x ->> 'id'))::numeric not between coalesce((x ->> 'minimo')::numeric, '-infinity') and coalesce((x ->> 'maximo')::numeric, 'infinity')
                                when jsonb_typeof(p.valores -> (x ->> 'id')) = 'boolean' then p.valores ->> (x ->> 'id') <> x ->> 'aceptado' else false end) end into v_l;
  if v_l is not null then v := v || v_l; end if;
  if public.calidad__exige_planta(f.lote_id) then
    select 'Control de planta sin conformidad en ' || string_agg(e.nombre, ', ') into v_l from public.calidad__evaluacion(f.lote_id) e where e.momento = 'planta' and e.obligatorio and e.dictamen <> 'conforme';
    if v_l is not null then v := v || v_l; end if;
  end if;
  return v;
end $$;

create function public.ana_fraccion_dictaminar(p_fraccion uuid, p_datos jsonb) returns uuid language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare f public.ana_fracciones; l public.lotes_producidos; v_dec text := p_datos ->> 'decision'; v_motivo text := nullif(btrim(p_datos ->> 'motivo'), ''); v_uid uuid := nullif(p_datos ->> 'uid', '')::uuid; v_id uuid; v_falta text[];
begin
  if not public.autoriza_calidad() then raise exception 'El dictamen parcial lo da una persona autorizada para Calidad.' using errcode = '42501'; end if;
  select * into f from public.ana_fracciones where id = p_fraccion for update;
  if f.id is null or v_uid is null then raise exception 'Vuelva a abrir el lote.'; end if;
  select * into l from public.lotes_producidos where id = f.lote_id for update;
  select id into v_id from public.ana_dictamenes where uid = v_uid; if v_id is not null then return v_id; end if;
  perform public.calidad__exigir_ajeno(f.lote_id, 'dictaminar');
  if v_dec is null or v_dec not in ('liberado', 'restringido', 'retenido') then raise exception 'Elija la decisión.'; end if;
  if v_motivo is null or length(v_motivo) < 5 then raise exception 'Escriba el fundamento.'; end if;
  if p_datos ->> 'evidencia' is distinct from public.ana__huella(f.lote_id) then raise exception 'Cambió la evidencia del lote después de abrir esta pantalla. Revíselo otra vez.'; end if;
  if v_dec <> 'retenido' then
    v_falta := public.ana__fraccion_falta(p_fraccion);
    if cardinality(v_falta) > 0 then raise exception 'La fracción % no se dictamina: %.', f.nombre, array_to_string(v_falta, '; '); end if;
  end if;
  update public.ana_fracciones set estado = case v_dec when 'liberado' then 'liberada' when 'restringido' then 'restringida' else 'retenida' end where id = p_fraccion;
  insert into public.ana_dictamenes (uid, lote_id, fraccion_id, decision, motivo, version_lote, kg, saldo_kg, evidencia) values (v_uid, f.lote_id, f.id, v_dec, left(v_motivo, 300), f.version_lote, f.kg, l.saldo_kg, public.ana__evidencia(f.lote_id)) returning id into v_id;
  return v_id;
end $$;

create function public.ana_fracciones_retirar(p_lote uuid, p_motivo text) returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
begin
  if not public.autoriza_calidad() then raise exception 'Lo registra una persona autorizada para Calidad.' using errcode = '42501'; end if;
  if length(btrim(coalesce(p_motivo, ''))) < 5 then raise exception 'Escriba por qué dejan de estar separadas.'; end if;
  perform 1 from public.lotes_producidos where id = p_lote for update;
  update public.ana_fracciones set retirada_en = now(), retirada_por = auth.uid(), retirada_motivo = left(btrim(p_motivo), 300) where lote_id = p_lote and retirada_en is null;
  update public.ana_muestras set archivada_en = now(), archivada_motivo = 'La fracción dejó de estar separada' where lote_id = p_lote and fraccion_id is not null and archivada_en is null;
end $$;

-- ═════ Certificado ═════
create function public.ana__certificado_vigente(p_lote uuid) returns uuid language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select c.id from public.ana_certificados c join public.coa_versiones v on v.id = c.coa_version_id join public.lotes_producidos l on l.id = c.lote_id where c.lote_id = p_lote and c.anulado_en is null and v.sustituida_en is null and l.estado = 'liberado' limit 1
$$;

-- Lo liberado antes de instalar el módulo conserva su certificado; lo nuevo se entrega solo si se emitió y no se anuló.
create function public.ana__coa_entregable(p_lote uuid) returns boolean language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select public.ana__certificado_vigente(p_lote) is not null
      or (not exists (select 1 from public.ana_certificados where lote_id = p_lote)
          and coalesce((select max(c.creado_en) from public.cambios_estado_lote c where c.lote_id = p_lote and c.estado_nuevo = 'liberado' and coalesce(c.tipo, 'estado') = 'estado') < (select instalado_en from public.ana_instalacion), false))
$$;

create function public.ana_coa_estado(p_lote uuid) returns text language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
begin
  if not public.es_personal() then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  return case when (select estado from public.lotes_producidos where id = p_lote) is distinct from 'liberado' then 'sin_liberar' when public.ana__certificado_vigente(p_lote) is not null then 'emitido'
    when public.ana__coa_entregable(p_lote) then 'historico' when exists (select 1 from public.ana_certificados c join public.coa_versiones v on v.id = c.coa_version_id where c.lote_id = p_lote and v.sustituida_en is null) then 'anulado' else 'sin_emitir' end;
end $$;

create function public.ana__certificado_falta(p_lote uuid) returns text[] language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare l public.lotes_producidos; v text[] := '{}'; v_l text; v_ids uuid[]; c public.coa_versiones;
begin
  select * into l from public.lotes_producidos where id = p_lote;
  select * into c from public.coa_versiones where lote_id = p_lote and sustituida_en is null;
  if l.estado is distinct from 'liberado' then v := v || 'Falta el dictamen de liberación en Producto terminado'::text;
  elsif c.id is null or c.respaldo ->> 'produccion' is distinct from public.calidad__version_lote(p_lote) then v := v || 'El dictamen no cubre la versión vigente del lote'::text; end if;
  v := v || coalesce((select array_agg(q.requisito) from public.calidad__requisitos(p_lote) q where not q.cumple and not q.exige_motivo), '{}');
  v_ids := public.origenes_silo_ids(p_lote);
  if l.presentacion = 'granel' or cardinality(v_ids) = 0 then v_ids := array[p_lote]; end if;
  select 'Sin límite aprobado: ' || string_agg(distinct e.nombre, ', ') into v_l from unnest(v_ids) o cross join lateral public.calidad__evaluacion(o) e where e.dictamen = 'sin_limite';
  if v_l is not null then v := v || v_l; end if;
  select 'Falta resultado: ' || string_agg(distinct e.nombre, ', ') into v_l from unnest(v_ids) o cross join lateral public.calidad__evaluacion(o) e where e.dictamen = 'sin_dato' and e.obligatorio;
  if v_l is not null then v := v || v_l; end if;
  if not exists (select 1 from unnest(v_ids) o cross join lateral public.calidad__evaluacion(o) e where e.dictamen = 'conforme') then v := v || 'No hay ningún resultado conforme que certificar'::text; end if;
  return array(select distinct x from unnest(v) x);
end $$;

create function public.ana_certificado_emitir(p_lote uuid, p_datos jsonb) returns uuid language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare l public.lotes_producidos; v_uid uuid := nullif(p_datos ->> 'uid', '')::uuid; v_id uuid; v text[]; c public.coa_versiones;
begin
  perform public.ana__exigir_registro();
  if not public.autoriza_calidad() then raise exception 'El certificado lo emite una persona autorizada para Calidad.' using errcode = '42501'; end if;
  if v_uid is null then raise exception 'Vuelva a abrir el certificado.'; end if;
  select * into l from public.lotes_producidos where id = p_lote for update;
  if l.id is null then raise exception 'No existe ese lote.'; end if;
  select id into v_id from public.ana_certificados where uid = v_uid; if v_id is not null then return v_id; end if;
  if coalesce(p_datos ->> 'confirma', '') <> 'true' then raise exception 'Confirme que verificó el lote, el alcance, el dictamen y los resultados.'; end if;
  if public.ana__certificado_vigente(p_lote) is not null then raise exception 'El lote ya tiene un certificado vigente.'; end if;
  if p_datos ->> 'evidencia' is distinct from public.ana__huella(p_lote) then raise exception 'Cambió la evidencia del lote después de abrir el certificado. Revíselo otra vez.'; end if;
  v := public.ana__certificado_falta(p_lote);
  if cardinality(v) > 0 then raise exception 'El certificado no se emite: %.', array_to_string(v, '; '); end if;
  select * into c from public.coa_versiones where lote_id = p_lote and sustituida_en is null for update;
  if exists (select 1 from public.ana_certificados where coa_version_id = c.id) then raise exception 'El certificado de este dictamen se anuló: revise el dictamen antes de emitir otro.'; end if;
  insert into public.ana_certificados (uid, lote_id, coa_version_id, numero, version, contenido)
    values (v_uid, p_lote, c.id, c.numero, (select coalesce(max(version), 0) + 1 from public.ana_certificados where lote_id = p_lote),
      jsonb_build_object('lote', l.codigo, 'producto', (select nombre from public.productos where id = l.producto_id), 'kg', l.kg_producidos, 'fecha_produccion', l.fecha_produccion, 'presentacion', l.presentacion, 'respaldo', c.respaldo)) returning id into v_id;
  insert into public.coa_consultas (lote_id, version, accion) values (p_lote, c.version, 'emision');
  return v_id;
end $$;

-- Anular conserva el original y obliga a revisar el dictamen antes de emitir otro.
create function public.ana_certificado_anular(p_certificado uuid, p_motivo text) returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare c public.ana_certificados; v_lote uuid := (select lote_id from public.ana_certificados where id = p_certificado);
begin
  if not public.autoriza_calidad() then raise exception 'El certificado lo anula una persona autorizada para Calidad.' using errcode = '42501'; end if;
  if length(btrim(coalesce(p_motivo, ''))) < 5 then raise exception 'Escriba el motivo de la anulación.'; end if;
  perform 1 from public.lotes_producidos where id = v_lote for update;
  select * into c from public.ana_certificados where id = p_certificado for update;
  if c.id is null then raise exception 'Ese certificado no existe.'; end if;
  if c.id is distinct from public.ana__certificado_vigente(c.lote_id) then raise exception 'Ese certificado ya no está vigente.'; end if;
  update public.ana_certificados set anulado_en = now(), anulado_por = auth.uid(), anulado_motivo = left(btrim(p_motivo), 300) where id = p_certificado;
  perform public.cambiar_estado_lote(c.lote_id, 'en_analisis', left('Certificado ' || c.numero || ' anulado: ' || btrim(p_motivo), 300), false);
end $$;

-- ═════ Recepción ═════
create function public.ana_recepcion_evaluar(p_recepcion uuid, p_datos jsonb) returns uuid language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare
  r public.recepciones_planta; l public.lotes_producidos; v_uid uuid := nullif(p_datos ->> 'uid', '')::uuid; v_id uuid; v_dec text := p_datos ->> 'decision'; v_motivo text := nullif(btrim(p_datos ->> 'motivo'), ''); v_ref text := nullif(btrim(p_datos ->> 'referencia'), '');
  v_en timestamptz := nullif(p_datos ->> 'tomada_en', '')::timestamptz; v_tarde text; v_insp text := nullif(p_datos ->> 'inspeccion', ''); v_cert text := nullif(p_datos ->> 'certificado', ''); v_num text := nullif(btrim(p_datos ->> 'certificado_numero'), '');
  v_arch text[] := '{}'; v_eval uuid; v_ana uuid; v_ficha uuid; v_malo text; v_valores jsonb := '{}';
begin
  if not public.puede_registrar_recepcion() then raise exception 'Solo producción, almacén o el administrador evalúan recepciones.' using errcode = '42501'; end if;
  if v_uid is null then raise exception 'Vuelva a abrir el formulario: falta su identificador.'; end if;
  if v_dec is null or v_dec not in ('aceptado', 'condicion', 'retenido', 'rechazado') then raise exception 'Elija la decisión de Calidad.'; end if;
  select * into r from public.recepciones_planta where id = p_recepcion for update;
  if r.id is null or r.anulada_en is not null then raise exception 'La recepción ya no existe.'; end if;
  select id into v_id from public.ana_recepciones where uid = v_uid; if v_id is not null then return v_id; end if;
  if v_ref is null then raise exception 'Escriba la referencia de la muestra.'; end if;
  if v_dec <> 'aceptado' and (v_motivo is null or length(v_motivo) < 5) then raise exception 'Escriba el fundamento o la condición.'; end if;
  if v_en < coalesce(r.entrada_en, r.fecha) - interval '1 minute' then raise exception 'La muestra es anterior a la entrada del camión.'; end if;
  v_tarde := public.calidad__tardio(v_en, p_datos ->> 'tardio_motivo');
  v_ficha := public.ana__ficha_vigente(r.producto_id);
  select * into l from public.lotes_producidos where id = r.lote_id for update;
  if r.tipo = 'materia_prima' then
    if r.decision is not null then raise exception 'La recepción ya fue evaluada en Báscula o en Calidad.'; end if;
    if r.estado <> 'en_planta' or not r.evalua_calidad then raise exception 'Esta entrada se decide en Báscula al pesar la salida.'; end if;
    v_valores := public.muestra_recepcion(r.producto_id, p_datos);
    -- Límites de aceptación de la ficha aprobada, si los hay. La tabla de descuentos es de Compras y sigue su regla.
    select string_agg(x ->> 'nombre', ', ') into v_malo from public.ana_fichas f cross join lateral jsonb_array_elements(f.definicion -> 'parametros') x
      cross join lateral (select coalesce(v_valores ->> (x ->> 'clave'), v_valores -> 'calidad' ->> (x ->> 'clave'))::numeric as n) q
     where f.id = v_ficha and x ->> 'etapa' = 'recepcion' and x ->> 'accion' = 'retener' and (q.n < (x ->> 'minimo')::numeric or q.n > (x ->> 'maximo')::numeric);
    if v_malo is not null and v_dec in ('aceptado', 'condicion') then raise exception 'La ficha vigente retiene este resultado: %.', v_malo; end if;
    if v_dec <> 'retenido' then
      v_eval := public.calidad_evaluar_recepcion(p_recepcion, p_datos || jsonb_build_object('decision', case v_dec when 'aceptado' then 'aceptar' when 'condicion' then 'condicion' else 'rechazar' end));
    end if;
  else
    if l.id is null or l.clase <> 'aditivo' then raise exception 'Este ingreso todavía no tiene lote: complete la Báscula.'; end if;
    if l.estado not in ('en_analisis', 'retenido') then raise exception 'El lote % ya fue decidido.', l.codigo; end if;
    if v_insp is null then raise exception 'Complete la inspección física.'; end if;
    if v_cert is null then raise exception 'Indique la situación del certificado del proveedor.'; end if;
    v_arch := public.ana__archivos(p_datos -> 'archivos', l.id);
    if v_cert <> 'pendiente' and (v_num is null or cardinality(v_arch) = 0) then raise exception 'Identifique el certificado del proveedor y su respaldo.'; end if;
    if v_dec in ('aceptado', 'condicion') then
      if v_insp <> 'sin_observaciones' or v_cert <> 'revisado' then raise exception 'La aceptación está bloqueada: %.', concat_ws(' y ', case when v_cert <> 'revisado' then 'el certificado está ' || v_cert end, case when v_insp <> 'sin_observaciones' then 'la inspección tiene observaciones' end); end if;
      if l.estado = 'retenido' then raise exception 'El lote está retenido: un certificado no levanta la retención. La resuelve quien la autoriza, en la ficha del lote.'; end if;
      -- El certificado es del proveedor, no un informe de laboratorio: queda como revisión de planta con su respaldo.
      insert into public.analisis_lote (uid, lote_id, tipo, fecha_muestra, tomada_en, tardio_motivo, parcial, archivos, nota)
        values (gen_random_uuid(), l.id, 'planta', (v_en at time zone 'America/La_Paz')::date, v_en, v_tarde, false, v_arch, left('Muestra ' || v_ref || ' · inspección sin observaciones · certificado del proveedor ' || v_num, 500)) returning id into v_ana;
      insert into public.ana_recepciones (uid, recepcion_id, referencia, tomada_en, tardio_motivo, inspeccion, certificado, certificado_numero, archivos, decision, motivo, analisis_id, ficha_id)
        values (v_uid, p_recepcion, left(v_ref, 80), v_en, v_tarde, v_insp, v_cert, left(v_num, 40), v_arch, v_dec, left(v_motivo, 300), v_ana, v_ficha) returning id into v_id;
      perform public.decidir_lote(l.id, 'liberar', left(coalesce(v_motivo, 'Aceptado en Recepción con certificado ' || v_num), 280));
      return v_id;
    end if;
    -- Rechazar un ingrediente saca su saldo: aquí queda retenido con la decisión y el retiro lo registra Almacenes.
    if l.estado <> 'retenido' then perform public.decidir_lote(l.id, 'retener', left(case v_dec when 'rechazado' then 'Rechazado en Recepción: ' else '' end || v_motivo, 300)); end if;
  end if;
  insert into public.ana_recepciones (uid, recepcion_id, referencia, tomada_en, tardio_motivo, inspeccion, certificado, certificado_numero, archivos, valores, decision, motivo, evaluacion_id, ficha_id)
    values (v_uid, p_recepcion, left(v_ref, 80), v_en, v_tarde, v_insp, v_cert, left(v_num, 40), v_arch, v_valores, v_dec, left(v_motivo, 300), v_eval, v_ficha) returning id into v_id;
  return v_id;
end $$;

-- ═════ Notas ═════
create function public.ana_nota_agregar(p_datos jsonb) returns uuid language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare v_uid uuid := nullif(p_datos ->> 'uid', '')::uuid; v_id uuid; v_obj text := p_datos ->> 'objeto'; v_oid uuid := nullif(p_datos ->> 'objeto_id', '')::uuid; v_lote uuid; v_hay boolean;
begin
  perform public.ana__exigir_registro();
  if v_uid is null or v_oid is null then raise exception 'Vuelva a abrir el formulario.'; end if;
  perform pg_advisory_xact_lock(hashtext('ana_nota:' || v_uid));
  select id into v_id from public.ana_notas where uid = v_uid; if v_id is not null then return v_id; end if;
  if length(btrim(coalesce(p_datos ->> 'texto', ''))) not between 5 and 500 then raise exception 'Escriba la nota, de 5 a 500 letras.'; end if;
  select true, q.lote into v_hay, v_lote from (
    select id as lote from public.lotes_producidos where v_obj = 'lote' and id = v_oid
    union all select lote_id from public.recepciones_planta where v_obj = 'recepcion' and id = v_oid
    union all select coalesce(p.lote_id, s.lote_id) from public.calidad_desviaciones d left join public.pruebas_rojo_fenol p on p.id = d.prueba_id left join public.calidad_seleccion s on s.id = d.seleccion_id where v_obj = 'desviacion' and d.id = v_oid
    union all select null from public.ana_informes where v_obj = 'informe' and id = v_oid
    union all select lote_id from public.ana_certificados where v_obj = 'certificado' and id = v_oid
    union all select lote_id from public.coa_versiones where v_obj = 'certificado' and id = v_oid
    union all select lote_id from public.ana_muestras where v_obj = 'muestra' and id = v_oid
    union all select lote_id from public.calidad_casos where v_obj = 'caso' and id = v_oid) q limit 1;
  if v_hay is null then raise exception 'No se encontró el registro de esa nota.'; end if;
  insert into public.ana_notas (uid, objeto, objeto_id, lote_id, tipo, texto) values (v_uid, v_obj, v_oid, v_lote, coalesce(nullif(p_datos ->> 'tipo', ''), 'seguimiento'), btrim(p_datos ->> 'texto')) returning id into v_id;
  return v_id;
end $$;

-- ═════ Lecturas ═════
create function public.ana__llano(p text) returns text language sql immutable set search_path to 'public', 'pg_temp' as $$ select translate(lower(p), 'áéíóúüñ', 'aeiouun') $$;

create function public.ana_permisos() returns jsonb language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select jsonb_build_object('lee', public.es_personal(), 'registra', public.puede_registrar_lotes(), 'recepcion', public.puede_registrar_recepcion(), 'autoriza', public.autoriza_calidad(), 'gerencia', public.puede_fijar_precios(),
    'tolerancia', (select valor from public.controles_produccion where clave = 'calidad_operativa'))
$$;

create function public.ana_responsables() returns table (id uuid, nombre text) language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select r.id, r.nombre from public.calidad_responsables() r
  union select u.id, u.nombre from public.usuarios u where public.es_personal() and u.id in (
    select registrado_por from public.ana_muestras union select registrado_por from public.ana_envios union select registrado_por from public.ana_informes union select validado_por from public.ana_informes union select registrado_por from public.ana_dictamenes
    union select emitido_por from public.ana_certificados union select anulado_por from public.ana_certificados union select registrado_por from public.ana_recepciones union select registrado_por from public.ana_notas union select registrado_por from public.ana_fracciones
    union select usuario_id from public.ana_fichas_eventos union select validada_por from public.ana_fichas union select aprobada_por from public.ana_fichas union select registrado_por from public.movimientos_lote where creado_en > now() - interval '2 years')
$$;

-- Situación de un lote para la lista: la misma regla que aplica el dictamen.
create function public.ana__situacion(p_lote uuid) returns table (situacion text, faltan text[]) language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare l public.lotes_producidos; v_dec text; v_medido boolean;
begin
  select * into l from public.lotes_producidos where id = p_lote; faltan := '{}';
  if l.estado = 'liberado' then situacion := 'Liberado'; return next; return; end if;
  if l.estado = 'rechazado' then situacion := 'Rechazado'; return next; return; end if;
  if l.estado = 'en_reproceso' then situacion := 'Reproceso'; return next; return; end if;
  faltan := coalesce((select array_agg(q.requisito) from public.calidad__requisitos(p_lote) q where not q.cumple), '{}');
  if l.estado = 'retenido' then
    select decision into v_dec from public.ana_dictamenes where lote_id = p_lote and fraccion_id is null order by creado_en desc limit 1;
    situacion := case when exists (select 1 from public.ana_muestras m where m.lote_id = p_lote and m.contramuestra_de is not null and m.archivada_en is null
                        and not exists (select 1 from public.ana_resultados z join public.ana_informes i on i.id = z.informe_id where z.muestra_id = m.id and i.validado_en is not null)) then 'Contramuestra'
                      when v_dec = 'contramuestra' and not exists (select 1 from public.ana_muestras m where m.lote_id = p_lote and m.contramuestra_de is not null and m.archivada_en is null) then 'Contramuestra'
                      when v_dec = 'restringido' then 'Restringido' else 'Retenido' end;
    return next; return;
  end if;
  if exists (select 1 from public.ana_fracciones where lote_id = p_lote and retirada_en is null) then situacion := 'Parcial'; return next; return; end if;
  v_medido := exists (select 1 from public.analisis_lote where lote_id = p_lote) or exists (select 1 from public.ana_muestras m where m.lote_id = p_lote and m.archivada_en is null);
  situacion := case when cardinality(faltan) = 0 or not exists (select 1 from public.calidad__requisitos(p_lote) q where not q.cumple and not q.exige_motivo) then 'Por dictaminar' when v_medido then 'Por revisar' else 'Por analizar' end;
  return next;
end $$;

create function public.ana_lotes_terminado() returns jsonb language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
begin
  if not public.es_personal() then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(to_jsonb(q) order by q.orden, q.fecha, q.creado_en) from (
    select l.id, l.codigo, l.estado, p.nombre as producto, p.clase_tamano as clase, b.id as plantilla_id, b.nombre as base, case when b.control_rojo_fenol then 'harina' else 'leche' end as linea, l.fecha_produccion as fecha, l.creado_en,
           l.kg_producidos as kg, l.saldo_kg as saldo, coalesce(s.codigo, l.nave) as ubicacion, e.situacion, e.faltan, public.calidad__desviaciones_abiertas(l.id) as abiertas,
           case when l.estado in ('retenido', 'rechazado') then 0 when l.estado in ('liberado', 'en_reproceso') then 2 else 1 end as orden
      from public.lotes_producidos l join public.productos p on p.id = l.producto_id join public.productos b on b.id = public.producto_plantilla(l.producto_id) left join public.silos s on s.id = l.silo_id cross join lateral public.ana__situacion(l.id) e
     where l.clase = 'terminado' and (l.estado in ('en_produccion', 'en_analisis', 'retenido') or (l.estado in ('liberado', 'en_reproceso', 'rechazado') and l.saldo_kg > 0))
     order by l.fecha_produccion desc, l.creado_en desc limit 400) q), '[]');
end $$;

create function public.ana_lote(p_lote uuid) returns jsonb language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare b jsonb; l public.lotes_producidos;
begin
  b := public.calidad_lote_ficha(p_lote); if b is null then return null; end if;
  select * into l from public.lotes_producidos where id = p_lote;
  return b || jsonb_build_object('huella', public.ana__huella(p_lote), 'estado', l.estado, 'saldo_kg', l.saldo_kg,
    'situacion', (select situacion from public.ana__situacion(p_lote)),
    'requisitos', (select coalesce(jsonb_agg(to_jsonb(q)), '[]') from public.requisitos_liberar(p_lote) q),
    'aptitud', (select coalesce(jsonb_agg(c || jsonb_build_object('falta', public.ana__condicion_falta(p_lote, c)) order by c ->> 'quien', c ->> 'nombre'), '[]') from public.ana_fichas f cross join lateral jsonb_array_elements(f.definicion -> 'condiciones') c where f.producto_id = public.producto_plantilla(l.producto_id) and f.estado = 'vigente'),
    'retencion', case when l.estado = 'retenido' then (select jsonb_build_object('motivo', c.motivo, 'en', c.creado_en, 'usuario', c.registrado_por, 'automatico', c.automatico) from public.cambios_estado_lote c where c.lote_id = p_lote and c.estado_nuevo = 'retenido' order by c.creado_en desc limit 1) end,
    'muestras', (select coalesce(jsonb_agg(public.ana__muestra(m.id) order by m.creado_en desc), '[]') from public.ana_muestras m where m.lote_id = p_lote),
    'fracciones', (select coalesce(jsonb_agg(to_jsonb(f) || jsonb_build_object('falta', public.ana__fraccion_falta(f.id), 'dictamen', (select jsonb_build_object('decision', d.decision, 'motivo', d.motivo, 'usuario', d.registrado_por, 'en', d.creado_en) from public.ana_dictamenes d where d.fraccion_id = f.id order by d.creado_en desc limit 1)) order by f.nombre), '[]')
                     from public.ana_fracciones f where f.lote_id = p_lote and f.retirada_en is null),
    'dictamenes', (select coalesce(jsonb_agg(jsonb_build_object('id', d.id, 'decision', d.decision, 'motivo', d.motivo, 'version', d.version_lote, 'kg', d.kg, 'saldo_kg', d.saldo_kg, 'usuario', d.registrado_por, 'en', d.creado_en, 'fraccion', f.nombre, 'evidencia', d.evidencia) order by d.creado_en desc), '[]')
                     from public.ana_dictamenes d left join public.ana_fracciones f on f.id = d.fraccion_id where d.lote_id = p_lote),
    'mediciones', (select coalesce(jsonb_agg(to_jsonb(x)), '[]') from public.ana_mediciones x left join public.analisis_lote a on a.id = x.analisis_id left join public.calidad_seleccion s on s.id = x.seleccion_id where coalesce(a.lote_id, s.lote_id) = p_lote),
    'certificado', jsonb_build_object('estado', public.ana_coa_estado(p_lote), 'falta', public.ana__certificado_falta(p_lote), 'numero', (select numero from public.coa_lotes where lote_id = p_lote), 'vigente', public.ana__certificado_vigente(p_lote)));
end $$;

create function public.ana__muestra(p_muestra uuid) returns jsonb language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select jsonb_build_object('id', m.id, 'codigo', m.codigo, 'referencia', m.referencia, 'lote_id', m.lote_id, 'fraccion_id', m.fraccion_id, 'etapa', m.etapa, 'tomada_en', m.tomada_en, 'tardio_motivo', m.tardio_motivo, 'cubre_lote', m.cubre_lote, 'cobertura_nota', m.cobertura_nota,
    'kg', m.kg_cubiertos, 'vigente', m.version_lote = public.calidad__version_lote(m.lote_id), 'contramuestra_de', m.contramuestra_de, 'motivo', m.motivo, 'archivada_en', m.archivada_en, 'archivada_motivo', m.archivada_motivo, 'usuario', m.registrado_por, 'creado_en', m.creado_en,
    'envio', (select jsonb_build_object('laboratorio', e.laboratorio, 'enviado_en', e.enviado_en, 'entrega_prevista', e.entrega_prevista, 'usuario', e.registrado_por) from public.ana_envios e where e.muestra_id = m.id),
    'informe', (select jsonb_build_object('id', i.id, 'numero', i.numero, 'version', i.version, 'fecha', i.fecha, 'validado_en', i.validado_en, 'fuera_limite', z.fuera_limite, 'fuera_rechazo', z.fuera_rechazo, 'valores', z.valores, 'limites', z.limites)
                  from public.ana_resultados z join public.ana_informes i on i.id = z.informe_id where z.muestra_id = m.id order by i.version desc limit 1))
    from public.ana_muestras m where m.id = p_muestra
$$;

create function public.ana_laboratorio() returns jsonb language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
begin
  if not public.es_personal() then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  return jsonb_build_object(
    'muestras', (select coalesce(jsonb_agg(public.ana__muestra(m.id) order by m.tomada_en desc), '[]') from (select id, tomada_en from public.ana_muestras order by tomada_en desc limit 400) m),
    -- Lotes que la ficha obliga a respaldar con laboratorio y todavía no tienen una muestra que cubra lo producido.
    'por_enviar', (select coalesce(jsonb_agg(l.id), '[]') from public.lotes_producidos l where l.clase = 'terminado' and l.estado in ('en_produccion', 'en_analisis', 'retenido') and l.kg_producidos > 0 and public.calidad__exige_externo(l.id)
                     and (l.presentacion = 'granel' or cardinality(public.origenes_silo_ids(l.id)) = 0)
                     and not exists (select 1 from public.ana_muestras m where m.lote_id = l.id and m.archivada_en is null and m.version_lote = public.calidad__version_lote(l.id))
                     and not coalesce((select a.cubre_lote and a.version_lote = public.calidad__version_lote(l.id) from public.analisis_lote a where a.lote_id = l.id and a.tipo = 'laboratorio' and not exists (select 1 from public.analisis_lote c where c.corrige_id = a.id) order by a.creado_en desc limit 1), false)),
    'informes', (select coalesce(jsonb_agg(jsonb_build_object('id', i.id, 'laboratorio', i.laboratorio, 'numero', i.numero, 'version', i.version, 'fecha', i.fecha, 'archivos', i.archivos, 'corrige_id', i.corrige_id, 'correccion_motivo', i.correccion_motivo, 'validado_en', i.validado_en, 'validado_por', i.validado_por,
                     'usuario', i.registrado_por, 'creado_en', i.creado_en, 'sustituido', exists (select 1 from public.ana_informes c where c.corrige_id = i.id),
                     'resultados', (select jsonb_agg(jsonb_build_object('muestra_id', z.muestra_id, 'valores', z.valores, 'limites', z.limites, 'fuera_limite', z.fuera_limite, 'fuera_rechazo', z.fuera_rechazo, 'ficha', (select version from public.ana_fichas f where f.id = z.ficha_id))) from public.ana_resultados z where z.informe_id = i.id)) order by i.creado_en desc), '[]')
                   from (select * from public.ana_informes order by creado_en desc limit 400) i),
    -- Informes registrados antes de este módulo, en la ficha del lote.
    'anteriores', (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'lote_id', a.lote_id, 'laboratorio', a.laboratorio, 'numero', a.numero_informe, 'fecha', a.fecha_muestra, 'archivos', a.archivos, 'valores', a.valores, 'limites', a.limites, 'fuera_limite', a.fuera_limite, 'etapa', a.etapa, 'nota', a.nota, 'usuario', a.registrado_por, 'creado_en', a.creado_en,
                     'sustituido', exists (select 1 from public.analisis_lote c where c.corrige_id = a.id)) order by a.creado_en desc), '[]')
                   from (select * from public.analisis_lote x where x.tipo = 'laboratorio' and not exists (select 1 from public.ana_resultados z where z.analisis_id = x.id) order by x.creado_en desc limit 400) a),
    'certificados', (select coalesce(jsonb_agg(to_jsonb(q) order by q.emitido_en desc), '[]') from (
                     select c.id, c.lote_id, c.numero, c.version, c.emitido_en, c.emitido_por, c.anulado_en, c.anulado_por, c.anulado_motivo, v.sustituida_en, v.sustituida_motivo, c.contenido, false as historico from public.ana_certificados c join public.coa_versiones v on v.id = c.coa_version_id
                     union all
                     select v.id, v.lote_id, v.numero, v.version, v.emitido_en, v.emitido_por, null, null, null, v.sustituida_en, v.sustituida_motivo, jsonb_build_object('respaldo', v.respaldo), true from public.coa_versiones v
                      where v.emitido_en < (select instalado_en from public.ana_instalacion) and not exists (select 1 from public.ana_certificados c where c.coa_version_id = v.id)
                     union all
                     select n.lote_id, n.lote_id, n.numero, 1, n.emitido_en, n.emitido_por, null, null, null, null, null, null, true from public.coa_lotes n
                      where n.emitido_en < (select instalado_en from public.ana_instalacion) and not exists (select 1 from public.coa_versiones v where v.lote_id = n.lote_id)
                     order by 5 desc limit 400) q),
    'por_certificar', (select coalesce(jsonb_agg(l.id order by l.fecha_produccion desc), '[]') from (select id, fecha_produccion from public.lotes_producidos l where l.clase = 'terminado' and ((l.estado = 'liberado' and public.ana_coa_estado(l.id) in ('sin_emitir', 'anulado')) or l.estado in ('en_analisis', 'retenido')) order by fecha_produccion desc limit 200) l));
end $$;

-- Marcha declarada por Producción de cada extrusora de los turnos en curso y recientes: tramos sin paradas y minutos desde la última muestra. No usa horómetros.
create function public.ana_marcha() returns jsonb language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
begin
  if not public.lee_planta() then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('turno_id', t.id, 'equipo_id', x.equipo_id, 'sin_hora', m.sin_hora, 'hasta', m.hasta,
      'tramos', (select coalesce(jsonb_agg(jsonb_build_object('desde', lower(r), 'hasta', upper(r)) order by lower(r)), '[]') from unnest(m.marcha) r),
      'minutos', case when m.arranque is not null then floor(public.calidad__minutos_marcha(m.marcha, m.arranque, m.hasta)) end,
      'silo', (select s.codigo from public.turno_silos_destino d join public.silos s on s.id = d.silo_id where d.turno_id = t.id order by d.hasta nulls first, d.desde desc limit 1)))
    from public.turnos_planta t cross join lateral public.calidad__extrusoras(t.id) x cross join lateral public.calidad__marcha(t.id, x.equipo_id) m
   where t.estado = 'abierto' or (t.estado in ('cerrado', 'aprobado') and t.fecha >= public.erp__hoy() - 2)), '[]');
end $$;

-- Qué hay detrás de una muestra: el certificado se revisa con su propia lista de faltantes.
create function public.ana_certificado_ver(p_lote uuid) returns jsonb language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
begin
  if not public.es_personal() then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  return jsonb_build_object('estado', public.ana_coa_estado(p_lote), 'falta', public.ana__certificado_falta(p_lote), 'huella', public.ana__huella(p_lote), 'numero', (select numero from public.coa_lotes where lote_id = p_lote), 'vigente', public.ana__certificado_vigente(p_lote),
    'evaluacion', (select coalesce(jsonb_agg(to_jsonb(e)), '[]') from public.calidad__evaluacion(p_lote) e),
    'dictamen', (select jsonb_build_object('en', c.creado_en, 'usuario', c.registrado_por, 'motivo', c.motivo) from public.cambios_estado_lote c where c.lote_id = p_lote and c.estado_nuevo = 'liberado' order by c.creado_en desc limit 1));
end $$;

create function public.ana_buscar_lotes(p jsonb) returns jsonb language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare v_q text := (public.ana__llano(btrim(coalesce(p ->> 'q', '')))); v_lim integer := 60;
begin
  if not public.es_personal() then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  return (with x as (
    select l.id, l.codigo, l.estado, pr.nombre as producto, l.fecha_produccion as fecha, l.kg_producidos as kg, l.saldo_kg as saldo, coalesce(s.codigo, l.nave) as ubicacion
      from public.lotes_producidos l join public.productos pr on pr.id = l.producto_id left join public.silos s on s.id = l.silo_id
     where l.clase = 'terminado'
       and (nullif(p ->> 'producto', '') is null or public.producto_plantilla(l.producto_id) = (p ->> 'producto')::uuid)
       and (nullif(p ->> 'desde', '') is null or l.fecha_produccion >= (p ->> 'desde')::date) and (nullif(p ->> 'hasta', '') is null or l.fecha_produccion <= (p ->> 'hasta')::date)
       and case p ->> 'saldo' when 'con' then l.saldo_kg > 0 when 'agotado' then l.saldo_kg <= 0 else true end
       and case p ->> 'calidad' when 'liberado' then l.estado = 'liberado' when 'pendiente' then l.estado in ('en_produccion', 'en_analisis') when 'retenido' then l.estado in ('retenido', 'rechazado', 'en_reproceso')
             when 'salida' then exists (select 1 from public.ana__destinos(l.id) d where d.estado_al_salir is distinct from 'liberado') else true end
       and (v_q = '' or position(v_q in (public.ana__llano(l.codigo || ' ' || pr.nombre || ' ' || coalesce(s.codigo, '') || ' ' || coalesce(l.nave, '')))) > 0
         or exists (select 1 from public.coa_lotes c where c.lote_id = l.id and position(v_q in lower(c.numero)) > 0)
         or exists (select 1 from public.ana_muestras m where m.lote_id = l.id and position(v_q in lower(m.codigo || ' ' || m.referencia)) > 0)
         or exists (select 1 from public.analisis_lote a where a.lote_id = l.id and position(v_q in lower(coalesce(a.numero_informe, ''))) > 0)
         or exists (select 1 from public.ana__destinos(l.id) d where position(v_q in (public.ana__llano(concat_ws(' ', d.cliente, d.placa, replace(d.placa, ' ', ''), d.documento)))) > 0)
         or exists (select 1 from public.lotes_entrada_lote(l.id) e join public.lotes_producidos o on o.id = e.lote_id left join public.recepciones_planta r on r.lote_id = o.id and r.anulada_en is null left join public.proveedores v on v.id = r.proveedor_id
                     where position(v_q in (public.ana__llano(concat_ws(' ', o.codigo, v.nombre, r.placa, r.guia, r.ticket_entrada, r.ticket_salida)))) > 0))
     order by l.fecha_produccion desc, l.creado_en desc limit v_lim + 1)
    select jsonb_build_object('mas', count(*) > v_lim, 'lotes', coalesce(jsonb_agg(to_jsonb(x) || jsonb_build_object('observaciones', jsonb_array_length(public.ana__incidencias(x.id))) order by x.fecha desc, x.codigo desc), '[]')) from (select * from x limit v_lim) x);
end $$;

-- Destinos netos del lote según sus movimientos: carga menos devolución, por camión o nota de venta.
create function public.ana__destinos(p_lote uuid) returns table (cliente text, placa text, documento text, kg numeric, unidades integer, primera timestamptz, salida timestamptz, viaje boolean, estado_al_salir text) language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  with m as (
    select asignacion_id, nota_venta_id, -sum(kg) as kg, -sum(unidades) as unidades, min(creado_en) as primera from public.movimientos_lote where lote_id = p_lote and (asignacion_id is not null or nota_venta_id is not null) group by 1, 2 having sum(kg) <> 0
  ), d as (
    select case when public.solo_clientes_propios() then null else coalesce(c.razon_social, t.nombre, case when n.id is not null then 'Venta ocasional' end) end as cliente, coalesce(v.placa, n.placa) as placa, coalesce(mi.codigo, n.codigo) as documento, m.kg, m.unidades::integer as unidades, m.primera,
           coalesce(a.salida_porteria, n.salida_en) as salida, a.etapa in ('en_ruta', 'en_frontera', 'cruzo_frontera', 'entregado') as viaje
      from m left join public.asignaciones a on a.id = m.asignacion_id left join public.misiones mi on mi.id = a.mision_id left join public.clientes c on c.id = mi.cliente_id left join public.vehiculos v on v.id = a.vehiculo_id
      left join public.vl_notas n on n.id = m.nota_venta_id left join public.terceros t on t.id = n.tercero_id
  )
  select d.*, case when d.salida is not null then coalesce((select c.estado_nuevo from public.cambios_estado_lote c where c.lote_id = p_lote and c.creado_en <= d.salida and coalesce(c.tipo, 'estado') = 'estado' order by c.creado_en desc limit 1), 'en_analisis')
                   else (select estado from public.lotes_producidos where id = p_lote) end from d order by d.primera
$$;

-- Lo que queda por resolver, calculado desde los registros de origen. No desaparece porque el saldo llegue a cero.
create function public.ana__incidencias(p_lote uuid) returns jsonb language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare l public.lotes_producidos; r jsonb := '[]'; x record;
begin
  select * into l from public.lotes_producidos where id = p_lote;
  for x in select * from public.ana__destinos(p_lote) loop
    if x.salida is not null and x.estado_al_salir <> 'liberado' then
      r := r || jsonb_build_object('clave', 'salida:' || x.documento, 'titulo', 'Salida anterior al dictamen', 'area', 'Calidad y Gerencia', 'bloque', 3, 'placa', x.placa, 'kg', x.kg, 'en', x.salida, 'tipo', 'salida', 'accion', 'Revisar autorización, evidencia y destino. Se conserva el estado que tenía al salir.');
    elsif x.salida is null and x.viaje then
      r := r || jsonb_build_object('clave', 'puerta:' || x.documento, 'titulo', 'Viaje con puerta sin marcar', 'area', 'Portería', 'bloque', 3, 'placa', x.placa, 'kg', x.kg, 'en', x.primera, 'tipo', 'puerta', 'accion', 'Contrastar el registro físico y documentar la hora real en Portería.');
    end if;
  end loop;
  for x in select d.id, d.descripcion, d.abierta_en from public.calidad_desviaciones d left join public.pruebas_rojo_fenol p on p.id = d.prueba_id left join public.calidad_seleccion s on s.id = d.seleccion_id where coalesce(p.lote_id, s.lote_id) = p_lote and d.cerrada_en is null order by d.abierta_en loop
    r := r || jsonb_build_object('clave', 'desviacion:' || x.id, 'titulo', 'Desviación de proceso sin cerrar', 'area', 'Calidad', 'bloque', 2, 'detalle', x.descripcion, 'en', x.abierta_en, 'tipo', 'desviacion', 'id', x.id, 'accion', 'Resolverla en Control en proceso.');
  end loop;
  select count(*) as n into x from public.calidad__faltantes_lote(p_lote) f where f.revisado_en is null;
  if x.n > 0 then r := r || jsonb_build_object('clave', 'faltantes', 'titulo', 'Controles de proceso sin comprobar', 'area', 'Producción y Calidad', 'bloque', 2, 'detalle', x.n || case x.n when 1 then ' tramo sin rojo fenol o sin arranque declarado.' else ' tramos sin rojo fenol o sin arranque declarado.' end, 'tipo', 'faltantes', 'accion', 'Declarar la marcha en el turno y revisar los faltantes en Producto terminado.'); end if;
  select count(*) as n, string_agg(distinct coalesce(a.numero_informe, 'sin número'), ', ') as lista, count(*) filter (where a.valores = '{}'::jsonb) as vacios into x from public.analisis_lote a
   where a.lote_id = p_lote and a.tipo = 'laboratorio' and not a.parcial and a.etapa is null and not exists (select 1 from public.analisis_lote c where c.corrige_id = a.id);
  if x.n > 1 and not exists (select 1 from public.ana_resultados z join public.analisis_lote a on a.id = z.analisis_id where a.lote_id = p_lote) then r := r || jsonb_build_object('clave', 'informes', 'titulo', case x.n when 2 then 'Dos informes propios vigentes' else x.n || ' informes propios vigentes' end, 'area', 'Calidad', 'bloque', 2, 'detalle', 'Informes: ' || x.lista || '.', 'tipo', 'informes', 'accion', 'Identificar muestra, alcance y evidencia que sustentó el dictamen.'); end if;
  if x.vacios > 0 then r := r || jsonb_build_object('clave', 'documental', 'titulo', 'Respaldo externo sin resultados', 'area', 'Calidad', 'bloque', 2, 'detalle', 'El informe figura registrado y no contiene resultados.', 'tipo', 'documental', 'accion', 'Vale como respaldo documental, no como análisis.'); end if;
  if l.estado = 'liberado' and public.ana_coa_estado(p_lote) in ('sin_emitir', 'anulado') then r := r || jsonb_build_object('clave', 'certificado', 'titulo', 'Certificado sin emitir', 'area', 'Calidad', 'bloque', 2, 'detalle', 'El lote está liberado y su certificado no está emitido.', 'tipo', 'certificado', 'accion', 'Revisarlo en Laboratorio y certificados.'); end if;
  if l.estado in ('en_produccion', 'en_analisis', 'retenido') and l.kg_producidos > 0 then r := r || jsonb_build_object('clave', 'dictamen', 'titulo', case when l.estado = 'retenido' then 'Lote retenido' else 'Dictamen pendiente' end, 'area', 'Calidad', 'bloque', 2, 'detalle', case when l.saldo_kg <= 0 then 'El saldo es cero y el pendiente documental sigue abierto.' else 'El lote todavía no tiene un dictamen vigente que lo libere.' end, 'tipo', 'dictamen', 'accion', 'Resolverlo en Producto terminado.'); end if;
  return r;
end $$;

create function public.ana_expediente(p_lote uuid) returns jsonb language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare v jsonb;
begin
  if not public.es_personal() then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  if not exists (select 1 from public.lotes_producidos where id = p_lote) then return null; end if;
  select jsonb_build_object(
    'origen', (select coalesce(jsonb_agg(jsonb_build_object('id', o.id, 'codigo', o.codigo, 'clase', o.clase, 'estado', o.estado, 'producto', p.nombre, 'kg', e.kg, 'recepcion_id', r.id, 'fecha', r.fecha, 'guia', r.guia, 'placa', r.placa, 'ticket', coalesce(r.ticket_salida, r.ticket_entrada), 'proveedor', v2.nombre, 'decision', r.decision) order by o.clase desc, o.codigo), '[]')
                 from public.lotes_entrada_lote(p_lote) e join public.lotes_producidos o on o.id = e.lote_id join public.productos p on p.id = o.producto_id left join lateral (select * from public.recepciones_planta x where x.lote_id = o.id and x.anulada_en is null order by x.fecha limit 1) r on true left join public.proveedores v2 on v2.id = r.proveedor_id),
    'silo', (select coalesce(jsonb_agg(jsonb_build_object('id', o.id, 'codigo', o.codigo, 'estado', o.estado, 'kg', o.kg_producidos, 'saldo', o.saldo_kg) order by o.codigo), '[]') from public.lotes_producidos o where o.id = any (public.origenes_silo_ids(p_lote))),
    'hermanos', (select coalesce(jsonb_agg(jsonb_build_object('id', o.id, 'codigo', o.codigo, 'producto', p.nombre, 'kg', o.kg_producidos) order by o.codigo), '[]') from public.lotes_producidos o join public.productos p on p.id = o.producto_id
                   where o.id <> p_lote and o.clase = 'terminado' and o.fecha_produccion between (select fecha_produccion - 3 from public.lotes_producidos where id = p_lote) and (select fecha_produccion + 3 from public.lotes_producidos where id = p_lote)
                     and exists (select 1 from public.calidad__turnos_lote(o.id) a join public.calidad__turnos_lote(p_lote) b on b.turno_id = a.turno_id)),
    'movimientos', (select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'tipo', m.tipo, 'motivo_tipo', m.motivo_tipo, 'kg', m.kg, 'unidades', m.unidades, 'motivo', m.motivo, 'usuario', m.registrado_por, 'en', m.creado_en) order by m.creado_en), '[]') from public.movimientos_lote m where m.lote_id = p_lote),
    'destinos', (select coalesce(jsonb_agg(to_jsonb(d)), '[]') from public.ana__destinos(p_lote) d),
    'incidencias', public.ana__incidencias(p_lote),
    'notas', (select coalesce(jsonb_agg(jsonb_build_object('id', n.id, 'objeto', n.objeto, 'objeto_id', n.objeto_id, 'texto', n.texto, 'usuario', n.registrado_por, 'en', n.creado_en) order by n.creado_en), '[]') from public.ana_notas n where n.lote_id = p_lote),
    'eventos', public.ana_actividad(p_lote, 400)) into v;
  return v;
end $$;

create function public.ana_actividad(p_lote uuid default null, p_limite integer default 200) returns jsonb language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
begin
  if not public.es_personal() then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('en', q.en, 'usuario', q.usuario, 'que', q.que, 'detalle', q.detalle, 'lote_id', q.lote_id, 'referencia', coalesce(l.codigo, q.referencia), 'bloque', q.bloque, 'kg', q.kg) order by q.en desc) from (
    select * from (
      select c.creado_en as en, c.registrado_por as usuario, case c.estado_nuevo when 'liberado' then 'Liberación' when 'retenido' then 'Retención' when 'rechazado' then 'Rechazo' when 'en_reproceso' then 'Reproceso' when 'en_analisis' then 'Vuelve a análisis' else 'Cambio de estado' end || case when c.automatico then ' (automática)' else '' end as que, c.motivo as detalle, c.lote_id, null::text as referencia, 2 as bloque, null::numeric as kg
        from public.cambios_estado_lote c where coalesce(c.tipo, 'estado') = 'estado' and (p_lote is null or c.lote_id = p_lote)
      union all select a.creado_en, a.registrado_por, case a.tipo when 'planta' then 'Análisis de planta' else 'Informe externo ' || coalesce(a.numero_informe, 'sin número') end, case when cardinality(a.fuera_limite) > 0 then 'Fuera de límite: ' || array_to_string(a.fuera_limite, ', ') when a.valores = '{}'::jsonb then 'Sin resultados' else 'Sin valores fuera de límite' end, a.lote_id, null, 2, null
        from public.analisis_lote a where p_lote is null or a.lote_id = p_lote
      union all select coalesce(r.tomada_en, r.creado_en), r.registrado_por, 'Rojo fenol' || coalesce(' · ' || q.nombre, ''), initcap(r.resultado), r.lote_id, 'Sin lote', 2, null from public.pruebas_rojo_fenol r left join public.equipos_planta q on q.id = r.equipo_id where p_lote is null or r.lote_id = p_lote
      union all select s.tomada_en, s.registrado_por, 'Selección · ' || s.punto, case s.evaluacion when 'conforme' then 'Sin observaciones' else 'Observada' end, s.lote_id, 'Sin lote', 2, null from public.calidad_seleccion s where p_lote is null or s.lote_id = p_lote
      union all select m.creado_en, m.registrado_por, case when m.contramuestra_de is null then 'Muestra ' else 'Contramuestra ' end || m.codigo, m.referencia, m.lote_id, null, 2, null from public.ana_muestras m where p_lote is null or m.lote_id = p_lote
      union all select e.creado_en, e.registrado_por, 'Envío a laboratorio', m.codigo || ' · ' || e.laboratorio, m.lote_id, null, 2, null from public.ana_envios e join public.ana_muestras m on m.id = e.muestra_id where p_lote is null or m.lote_id = p_lote
      union all select i.creado_en, i.registrado_por, 'Informe ' || i.numero || ' v' || i.version || case when i.corrige_id is null then ' registrado' else ' corregido' end, coalesce(i.correccion_motivo, i.laboratorio), m.lote_id, null, 2, null from public.ana_informes i join public.ana_resultados z on z.informe_id = i.id join public.ana_muestras m on m.id = z.muestra_id where p_lote is null or m.lote_id = p_lote
      union all select c.emitido_en, c.emitido_por, 'Certificado ' || c.numero || ' emitido', 'Versión ' || c.version, c.lote_id, null, 2, null from public.ana_certificados c where p_lote is null or c.lote_id = p_lote
      union all select c.anulado_en, c.anulado_por, 'Certificado ' || c.numero || ' anulado', c.anulado_motivo, c.lote_id, null, 2, null from public.ana_certificados c where c.anulado_en is not null and (p_lote is null or c.lote_id = p_lote)
      union all select d.creado_en, d.registrado_por, 'Dictamen de la fracción ' || f.nombre, initcap(d.decision) || ' · ' || d.motivo, d.lote_id, null, 2, null from public.ana_dictamenes d join public.ana_fracciones f on f.id = d.fraccion_id where p_lote is null or d.lote_id = p_lote
      union all select r.creado_en, r.registrado_por, 'Revisión de recepción', initcap(r.decision) || coalesce(' · ' || r.motivo, ''), q.lote_id, 'Ticket ' || q.ticket_entrada, 0, null from public.ana_recepciones r join public.recepciones_planta q on q.id = r.recepcion_id where p_lote is null or q.lote_id = p_lote
      union all select n.creado_en, n.registrado_por, 'Nota de seguimiento', n.texto, n.lote_id, null, 4, null from public.ana_notas n where p_lote is null or n.lote_id = p_lote
      union all select e.creado_en, e.usuario_id, 'Ficha de ' || p.nombre || ' v' || f.version || ' · ' || e.accion, e.detalle, null, 'Fichas técnicas', 5, null from public.ana_fichas_eventos e join public.ana_fichas f on f.id = e.ficha_id join public.productos p on p.id = f.producto_id where p_lote is null
      union all select m.creado_en, m.registrado_por, case m.tipo when 'produccion' then 'Producción' when 'inventario_inicial' then 'Inventario inicial' when 'ajuste' then 'Ajuste de almacén' when 'carga' then 'Carga' when 'devolucion' then 'Devolución' when 'consumo' then 'Consumo' when 'traslado' then 'Traslado' when 'separacion' then 'Separación' when 'rechazo' then 'Rechazo' when 'correccion' then 'Corrección' when 'recepcion' then 'Recepción' else 'Anulación' end, m.motivo, m.lote_id, null, case when m.tipo in ('carga', 'devolucion') then 3 else 1 end, m.kg
        from public.movimientos_lote m where p_lote is not null and m.lote_id = p_lote
      union all select d.salida, null, 'Salida de ' || coalesce(d.placa, d.documento), d.documento || case when d.estado_al_salir <> 'liberado' then ' · salió sin liberar' else '' end, p_lote, null, 3, -d.kg from public.ana__destinos(p_lote) d where p_lote is not null and d.salida is not null
    ) t order by t.en desc limit least(greatest(coalesce(p_limite, 200), 1), 500)) q left join public.lotes_producidos l on l.id = q.lote_id), '[]');
end $$;

-- ═════ Aptitud para un pedido ═════
-- El dictamen libera el lote en general. Aparte, un cliente, contrato, pedido o destino puede pedir más que la ficha: eso se mide contra el pedido
-- al reservar, preparar, cargar, cerrar y salir. El lote sigue disponible para los demás.
-- La condición se guarda con el identificador del registro comercial, nunca solo con su nombre.
create function public.ana__condicion_ref(p_tipo text, p_quien text, p_ref uuid, out ref_tipo text, out ref_id uuid, out quien text) language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare v_q text := public.ana__llano(btrim(coalesce(p_quien, ''))); v_n integer; v_otros text;
begin
  with c as (
    select 'cliente' as t, x.id, x.razon_social as n, array[x.razon_social, x.nit_ruc] as k from public.clientes x where p_tipo = 'Cliente'
    union all select 'destino', x.id, x.nombre, array[x.nombre] from public.ubicaciones x where p_tipo = 'Destino' and (x.activo or x.id = p_ref)
    union all select 'pedido', x.id, x.codigo, array[x.codigo] from public.pedidos x where p_tipo = 'Contrato'
    union all select 'cotizacion', x.cotizacion_id, x.numero, array[x.numero, x.codigo] from public.contratos x where p_tipo = 'Contrato' and x.anulado_en is null
  ), s as (select c.* from c where case when p_ref is not null then c.id = p_ref else exists (select 1 from unnest(c.k) y where public.ana__llano(btrim(y)) = v_q) end)
  select count(*), min(s.t), min(s.id::text)::uuid, min(s.n), string_agg(s.n, ', ' order by s.n) into v_n, ref_tipo, ref_id, quien, v_otros from s;
  if v_n = 1 then return; end if;
  if v_n > 1 then raise exception 'Hay % registros con «%». Escriba %.', v_n, btrim(p_quien), case p_tipo when 'Cliente' then 'su NIT o RUC' when 'Contrato' then 'el código del pedido' else 'el nombre completo del destino' end; end if;
  raise exception 'No existe %. Escriba %.', case p_tipo when 'Cliente' then 'el cliente' when 'Contrato' then 'el contrato o pedido' else 'el destino' end || ' «' || btrim(coalesce(p_quien, '')) || '» en el ERP',
    case p_tipo when 'Cliente' then 'la razón social o el NIT tal como figura en Clientes' when 'Contrato' then 'el número del contrato o el código del pedido' else 'el nombre tal como figura en Ubicaciones' end;
end $$;

-- Las condiciones de la ficha vigente que rigen para ese viaje, pedido o nota.
create function public.ana__condiciones_de(p_asignacion uuid, p_pedido uuid, p_nota uuid, p_producto uuid) returns setof jsonb language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  with v as (
    select m.cliente_id, m.destino_id, coalesce(p_pedido, e.pedido_id) as pedido_id from (select 1) u
      left join public.asignaciones a on a.id = p_asignacion left join public.misiones m on m.id = a.mision_id left join public.programa_envios e on e.id = m.envio_id
  ), d as (
    select array[v.cliente_id, p.cliente_id] || array(select c.id from public.vl_notas n join public.clientes c on c.tercero_id = n.tercero_id where n.id = p_nota) as clientes, array[v.destino_id, p.destino_id] as destinos, v.pedido_id,
           array[p.cotizacion_id] || array(select q.id from public.cotizaciones q where q.pedido_id = v.pedido_id) || array(select q.cotizacion_id from public.cotizacion_lineas q where q.pedido_id = v.pedido_id) as cotizaciones
      from v left join public.pedidos p on p.id = v.pedido_id)
  select x from d, public.ana_fichas f cross join lateral jsonb_array_elements(f.definicion -> 'condiciones') x
   where f.producto_id = public.producto_plantilla(p_producto) and f.estado = 'vigente'
     and case x ->> 'ref_tipo' when 'cliente' then (x ->> 'ref_id')::uuid = any (d.clientes) when 'destino' then (x ->> 'ref_id')::uuid = any (d.destinos)
           when 'pedido' then (x ->> 'ref_id')::uuid = d.pedido_id when 'cotizacion' then (x ->> 'ref_id')::uuid = any (d.cotizaciones) else false end
$$;

-- Qué le falta al lote para una condición. Nulo: la cumple con resultado vigente y respaldado. Los sacos de silo se miden por sus lotes de origen.
create function public.ana__condicion_falta(p_lote uuid, c jsonb) returns text language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare l public.lotes_producidos; v_ids uuid[]; v_id uuid; e record; a public.analisis_lote; v_hay boolean; v_val numeric; v_min numeric := (c ->> 'minimo')::numeric; v_max numeric := (c ->> 'maximo')::numeric; v_sin text := (c ->> 'nombre') || ' sin resultado';
begin
  select * into l from public.lotes_producidos where id = p_lote; v_ids := array[p_lote];
  if l.presentacion <> 'granel' and cardinality(public.origenes_silo_ids(p_lote)) > 0
     and not exists (select 1 from public.calidad__evaluacion(p_lote) x where x.parametro_id::text = c ->> 'clave' and x.valor is not null) then v_ids := public.origenes_silo_ids(p_lote); end if;
  foreach v_id in array v_ids loop
    v_hay := false;
    for e in select x.* from public.calidad__evaluacion(v_id) x where x.parametro_id::text = c ->> 'clave' loop
      v_hay := true; if e.valor is null then return v_sin; end if;
      v_val := (e.valor #>> '{}')::numeric;
      if v_val < v_min or v_val > v_max then
        return format('%s %s, se pide %s', c ->> 'nombre', public.ana__cifra(v_val, c ->> 'unidad'), concat_ws(' y ', 'mínimo ' || public.ana__cifra(v_min, c ->> 'unidad'), 'máximo ' || public.ana__cifra(v_max, c ->> 'unidad'))); end if;
      select * into a from public.analisis_lote where id = e.analisis_id;
      if e.momento = 'laboratorio' and (a.numero_informe is null or a.laboratorio is null or cardinality(a.archivos) = 0) then return (c ->> 'nombre') || ' sin informe de laboratorio completo'; end if;
      if a.version_lote is distinct from public.calidad__version_lote(v_id) or not coalesce((select z.cubre_lote from public.analisis_lote z where z.lote_id = v_id and z.tipo = a.tipo
           and not exists (select 1 from public.analisis_lote k where k.corrige_id = z.id) order by z.creado_en desc limit 1), false) then return (c ->> 'nombre') || ': la muestra no cubre la producción vigente'; end if;
    end loop;
    if not v_hay then return v_sin; end if;
  end loop;
  return null;
end $$;
create function public.ana__cifra(p numeric, p_unidad text) returns text language sql immutable set search_path to 'public', 'pg_temp' as $$ select replace(trim_scale(p)::text, '.', ',') || coalesce(' ' || nullif(p_unidad, ''), '') $$;

create function public.ana__pedido_falta(p_asignacion uuid, p_pedido uuid, p_nota uuid, p_lote uuid) returns text language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select string_agg(distinct f || ' (' || lower(c ->> 'tipo') || ' ' || (c ->> 'quien') || ')', '; ') from public.lotes_producidos l cross join lateral public.ana__condiciones_de(p_asignacion, p_pedido, p_nota, l.producto_id) c
    cross join lateral public.ana__condicion_falta(l.id, c) f where l.id = p_lote and f is not null
$$;

-- Un solo control para todas las vías: reserva, preparación, carga, cierre y salida. El transbordo no vuelve a autorizar lo que ya salió de planta.
create function public.ana__trg_pedido_apto() returns trigger language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare j jsonb := to_jsonb(new); v_a uuid; v_n uuid; v_p uuid; v_lotes uuid[]; v_libres text; v_falta text; v_doc text;
begin
  case tg_table_name
    when 'exi_reservas' then v_p := (j ->> 'pedido_id')::uuid; v_n := (j ->> 'nota_id')::uuid; v_lotes := array[(j ->> 'lote_id')::uuid];
    when 'alm_apartados' then select x.asignacion_id, x.nota_id into v_a, v_n from public.alm_preparaciones x where x.id = (j ->> 'preparacion_id')::uuid; v_lotes := array[(j ->> 'lote_id')::uuid];
    when 'movimientos_lote' then v_a := (j ->> 'asignacion_id')::uuid; v_n := (j ->> 'nota_venta_id')::uuid; v_lotes := array[(j ->> 'lote_id')::uuid];
    when 'cargas_lote' then v_a := (j ->> 'asignacion_id')::uuid; v_lotes := array_remove(array[(j ->> 'lote_producido_id')::uuid], null);
      if v_lotes = '{}' and exists (select 1 from public.ana__condiciones_de(v_a, null, null, (j ->> 'producto_id')::uuid)) then v_libres := j ->> 'lote'; end if;
    when 'asignaciones' then v_a := new.id; select array_agg(distinct x.lote_producido_id) filter (where x.lote_producido_id is not null),
        string_agg(distinct x.lote, ', ') filter (where x.lote_producido_id is null and exists (select 1 from public.ana__condiciones_de(v_a, null, null, x.producto_id))) into v_lotes, v_libres from public.cargas_lote x where x.asignacion_id = new.id;
    when 'vl_notas' then v_n := new.id; select array_agg(distinct x.lote_id) into v_lotes from public.vl_cargas x where x.nota_id = new.id and not x.devuelta;
      -- Una salida que ya ocurrió se registra como irregular: no se autoriza ni se esconde.
      if exists (select 1 from public.salidas_irregulares where nota_id = new.id) then return new; end if;
  end case;
  if v_a is not null and exists (select 1 from public.asignaciones x where x.id = v_a and x.tramo > 1) then return new; end if;
  select string_agg('el lote ' || l.codigo || ': ' || q.f, '; ' order by l.codigo) into v_falta from unnest(v_lotes) i join public.lotes_producidos l on l.id = i cross join lateral (select public.ana__pedido_falta(v_a, v_p, v_n, i) as f) q where q.f is not null;
  v_falta := concat_ws('; ', v_falta, 'el lote ' || v_libres || ' no está en inventario y no se puede comprobar');
  if v_falta = '' then return new; end if;
  select coalesce((select 'el pedido ' || codigo from public.pedidos where id = coalesce(v_p, public.exi__pedido_de_asignacion(v_a))), (select 'la nota ' || codigo from public.vl_notas where id = v_n), 'este viaje') into v_doc;
  raise exception 'No apto para %: %. Elija otro lote o pida a Calidad el respaldo; el lote sigue disponible para otros pedidos.', v_doc, v_falta;
end $$;
create trigger ana_pedido_apto before insert on public.exi_reservas for each row execute function public.ana__trg_pedido_apto();
create trigger ana_pedido_apto before insert on public.alm_apartados for each row execute function public.ana__trg_pedido_apto();
create trigger ana_pedido_apto before insert or update of lote_producido_id, asignacion_id, producto_id, lote on public.cargas_lote for each row execute function public.ana__trg_pedido_apto();
-- Después de «movimientos_lote_exi_antes», que bloquea el lote: así se mide con lo último registrado.
create trigger movimientos_lote_pedido_apto before insert on public.movimientos_lote for each row when (new.tipo = 'carga' and new.kg < 0) execute function public.ana__trg_pedido_apto();
create trigger ana_pedido_apto before update of fin_carga, salida_porteria on public.asignaciones for each row
  when ((old.fin_carga is null and new.fin_carga is not null) or (old.salida_porteria is null and new.salida_porteria is not null and new.salida_porteria_autorizada is not false)) execute function public.ana__trg_pedido_apto();
create trigger ana_pedido_apto before update of estado on public.vl_notas for each row when (new.estado = 'salio' and old.estado is distinct from 'salio') execute function public.ana__trg_pedido_apto();

-- ═════ Permisos ═════
do $permisos$
declare r record;
begin
  for r in select p.oid::regprocedure as f, p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname like 'ana\_%' loop
    execute format('revoke all on function %s from public, anon, authenticated', r.f);
    if r.proname not like 'ana\_\_%' then execute format('grant execute on function %s to authenticated', r.f); end if;
  end loop;
end $permisos$;
notify pgrst, 'reload schema';
commit;

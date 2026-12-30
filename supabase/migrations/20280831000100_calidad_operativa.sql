-- Módulo operativo de Calidad (Yacuiba): recepción, control en proceso, producto terminado, historial y certificados.
-- 1. El rojo fenol guarda extrusora, turno y hora real de toma, puede registrarse antes de que exista el lote y se corrige sin borrar.
-- 2. La selección de soya para leche tiene su propio control por hora y punto de muestreo.
-- 3. Una prueba observada abre una desviación: la cierra Calidad, nunca una prueba posterior.
-- 4. El análisis del lote guarda hora real, qué producción cubre, límites vigentes, avances parciales y correcciones con motivo.
-- 5. Cada liberación deja una versión del certificado con su respaldo; se anota quién la consultó o emitió.
-- 6. La integridad del dictamen rige siempre, por cualquier vía: sin respaldo suficiente o con una desviación sin resolver, un lote no se libera.
-- 7. Una prueba adecuada ya no levanta una retención por «Crudo»: la resuelve Calidad.
-- 8. Los controles de rojo fenol omitidos durante la marcha declarada quedan anotados y se revisan antes del dictamen.
-- 9. La recepción tiene una sola evaluación: la toma Báscula en la entrada o la deja pendiente para Calidad.
-- 10. Lo progresivo nace APAGADO en el control «calidad_operativa»: solo Gerencia lo enciende.
-- No cambia lotes, análisis, pruebas, dictámenes, saldos ni permisos existentes. La humedad de los productos con rojo fenol pasa de «laboratorio» a «planta» en la plantilla.
-- Reversión: supabase/revertir/20280831000100_calidad_operativa.sql

insert into public.controles_produccion (clave, nombre, descripcion, fase, hallazgos, activo, valor, unidad) values
  ('calidad_operativa', 'Reglas del módulo de Calidad',
   'Encendido, solo una persona autorizada para Calidad libera, cada extrusora debe tener su rojo fenol en cada turno, las muestras deben estar vinculadas a su lote y los controles omitidos deben estar revisados por Calidad. El respaldo del dictamen se exige siempre, también apagado. El valor es el atraso, en minutos, desde el que un registro se considera tardío y pide justificación.',
   3, null, false, 30, 'min');

-- ── Rojo fenol por extrusora ────────────────────────────────────────────────────────────────────────────────────────
alter table public.pruebas_rojo_fenol
  alter column lote_id drop not null,
  add column uid uuid unique,
  add column turno_id uuid references public.turnos_planta (id) on delete restrict,
  add column equipo_id uuid references public.equipos_planta (id) on delete restrict,
  add column tomada_en timestamptz,
  add column tardio_motivo text check (length(btrim(tardio_motivo)) between 5 and 300),
  add column temperatura_c numeric(5, 1) check (temperatura_c between 0 and 400),
  add column humedad_pct numeric check (humedad_pct between 0 and 100),
  add column aspecto text check (length(btrim(aspecto)) between 2 and 200),
  add column corrige_id uuid unique references public.pruebas_rojo_fenol (id) on delete restrict,
  add column correccion_motivo text check (length(btrim(correccion_motivo)) between 5 and 300),
  add constraint pruebas_rojo_fenol_vinculo check (lote_id is not null or turno_id is not null),
  add constraint pruebas_rojo_fenol_correccion check ((corrige_id is null) = (correccion_motivo is null));
create index pruebas_rojo_fenol_turno_idx on public.pruebas_rojo_fenol (turno_id, equipo_id, tomada_en desc) where turno_id is not null;
create index pruebas_rojo_fenol_equipo_idx on public.pruebas_rojo_fenol (equipo_id) where equipo_id is not null;

-- ── Selección de soya para leche ────────────────────────────────────────────────────────────────────────────────────
create table public.calidad_seleccion (
  id uuid primary key default gen_random_uuid(),
  uid uuid unique,
  turno_id uuid not null references public.turnos_planta (id) on delete restrict,
  lote_id uuid references public.lotes_producidos (id) on delete cascade,
  tomada_en timestamptz not null,
  tardio_motivo text check (length(btrim(tardio_motivo)) between 5 and 300),
  punto text not null check (length(btrim(punto)) between 2 and 80),
  valores jsonb not null default '{}' check (jsonb_typeof(valores) = 'object'),
  limites jsonb not null default '[]',
  fuera_limite text[] not null default '{}',
  evaluacion text not null check (evaluacion in ('conforme', 'desviado')),
  nota text check (length(btrim(nota)) between 1 and 300),
  corrige_id uuid unique references public.calidad_seleccion (id) on delete restrict,
  correccion_motivo text check (length(btrim(correccion_motivo)) between 5 and 300),
  registrado_por uuid default auth.uid() references public.usuarios (id) on delete set null,
  creado_en timestamptz not null default now(),
  check ((corrige_id is null) = (correccion_motivo is null))
);
create index calidad_seleccion_turno_idx on public.calidad_seleccion (turno_id, tomada_en desc);
create index calidad_seleccion_lote_idx on public.calidad_seleccion (lote_id) where lote_id is not null;
create index calidad_seleccion_por_idx on public.calidad_seleccion (registrado_por);

-- ── Desviaciones, seguimiento y contramuestras ──────────────────────────────────────────────────────────────────────
create table public.calidad_desviaciones (
  id uuid primary key default gen_random_uuid(),
  prueba_id uuid unique references public.pruebas_rojo_fenol (id) on delete cascade,
  seleccion_id uuid unique references public.calidad_seleccion (id) on delete cascade,
  descripcion text not null,
  abierta_por uuid default auth.uid() references public.usuarios (id) on delete set null,
  abierta_en timestamptz not null default now(),
  resolucion text check (resolucion in ('corregida', 'retenida', 'descartada')),
  resolucion_motivo text check (length(btrim(resolucion_motivo)) between 5 and 300),
  cerrada_por uuid references public.usuarios (id) on delete set null,
  cerrada_en timestamptz,
  check (num_nonnulls(prueba_id, seleccion_id) = 1),
  check ((cerrada_en is null) = (resolucion is null) and (resolucion is null) = (resolucion_motivo is null))
);
create index calidad_desviaciones_abiertas on public.calidad_desviaciones (abierta_en) where cerrada_en is null;
create index calidad_desviaciones_abrio on public.calidad_desviaciones (abierta_por);
create index calidad_desviaciones_cerro on public.calidad_desviaciones (cerrada_por) where cerrada_por is not null;

create table public.calidad_seguimientos (
  id uuid primary key default gen_random_uuid(),
  desviacion_id uuid not null references public.calidad_desviaciones (id) on delete cascade,
  avisado_a text check (length(btrim(avisado_a)) between 2 and 80),
  accion text check (length(btrim(accion)) between 5 and 300),
  evidencias text[] not null default '{}' check (cardinality(evidencias) <= 4),
  sin_evidencia text check (length(btrim(sin_evidencia)) between 5 and 200),
  contramuestra_prueba_id uuid unique references public.pruebas_rojo_fenol (id) on delete cascade,
  contramuestra_seleccion_id uuid unique references public.calidad_seleccion (id) on delete cascade,
  registrado_por uuid default auth.uid() references public.usuarios (id) on delete set null,
  creado_en timestamptz not null default now(),
  check (num_nonnulls(contramuestra_prueba_id, contramuestra_seleccion_id) = 1
         or (avisado_a is not null and accion is not null and (cardinality(evidencias) > 0 or sin_evidencia is not null)))
);
create index calidad_seguimientos_desviacion on public.calidad_seguimientos (desviacion_id, creado_en);
create index calidad_seguimientos_por on public.calidad_seguimientos (registrado_por);

-- Controles de rojo fenol que faltaron mientras la extrusora trabajaba. No se borran si después se cubren.
create table public.calidad_faltantes (
  id uuid primary key default gen_random_uuid(),
  turno_id uuid not null references public.turnos_planta (id) on delete restrict,
  equipo_id uuid not null references public.equipos_planta (id) on delete restrict,
  tipo text not null check (tipo in ('omitido', 'sin_horario')),
  desde timestamptz not null,
  hasta timestamptz not null,
  minutos integer,
  intervalo integer not null,
  omitidos integer,
  paradas_sin_hora integer not null default 0,
  detectado_en timestamptz not null default now(),
  cubierto_en timestamptz,
  revisado_por uuid references public.usuarios (id) on delete set null,
  revisado_en timestamptz,
  nota text check (length(btrim(nota)) between 5 and 300),
  check ((tipo = 'omitido') = (minutos is not null and omitidos is not null)),
  check ((revisado_en is null) = (nota is null))
);
create index calidad_faltantes_turno on public.calidad_faltantes (turno_id, equipo_id, desde);
create index calidad_faltantes_equipo on public.calidad_faltantes (equipo_id);
create index calidad_faltantes_reviso on public.calidad_faltantes (revisado_por) where revisado_por is not null;

-- ── Análisis del lote ───────────────────────────────────────────────────────────────────────────────────────────────
alter table public.analisis_lote
  add column uid uuid unique,
  add column tomada_en timestamptz,
  add column tardio_motivo text check (length(btrim(tardio_motivo)) between 5 and 300),
  add column parcial boolean not null default false,
  add column cubre_lote boolean,
  add column cobertura_nota text check (length(btrim(cobertura_nota)) between 5 and 300),
  add column version_lote text,
  add column kg_cubiertos numeric(12, 1),
  add column limites jsonb,
  add column corrige_id uuid unique references public.analisis_lote (id) on delete restrict,
  add column correccion_motivo text check (length(btrim(correccion_motivo)) between 5 and 300),
  add constraint analisis_lote_correccion check (correccion_motivo is null or corrige_id is not null);

-- ── Evaluación de la recepción ──────────────────────────────────────────────────────────────────────────────────────
alter table public.recepciones_planta add column evalua_calidad boolean not null default false;
create table public.calidad_recepciones (
  id uuid primary key default gen_random_uuid(),
  uid uuid unique,
  recepcion_id uuid not null references public.recepciones_planta (id) on delete cascade,
  tomada_en timestamptz not null,
  tardio_motivo text check (length(btrim(tardio_motivo)) between 5 and 300),
  antes jsonb not null,
  despues jsonb not null,
  cambio_motivo text check (length(btrim(cambio_motivo)) between 5 and 300),
  decision text not null check (decision in ('aceptada', 'condicion', 'rechazada')),
  medida text check (length(btrim(medida)) between 5 and 300),
  responsable text check (length(btrim(responsable)) between 2 and 80),
  seguimiento text check (length(btrim(seguimiento)) between 5 and 300),
  registrado_por uuid default auth.uid() references public.usuarios (id) on delete set null,
  creado_en timestamptz not null default now(),
  check (decision <> 'condicion' or (medida is not null and responsable is not null and seguimiento is not null))
);
create index calidad_recepciones_recepcion on public.calidad_recepciones (recepcion_id, creado_en desc);
create index calidad_recepciones_por on public.calidad_recepciones (registrado_por);

-- ── Versiones del certificado ───────────────────────────────────────────────────────────────────────────────────────
create table public.coa_versiones (
  id uuid primary key default gen_random_uuid(),
  lote_id uuid not null references public.lotes_producidos (id) on delete cascade,
  version integer not null check (version > 0),
  numero text not null,
  cambio_id uuid unique references public.cambios_estado_lote (id) on delete cascade,
  conforme boolean not null,
  respaldo jsonb not null,
  emitido_por uuid references public.usuarios (id) on delete set null,
  emitido_en timestamptz not null default now(),
  sustituida_en timestamptz,
  sustituida_motivo text,
  unique (lote_id, version),
  check ((sustituida_en is null) = (sustituida_motivo is null))
);
create unique index coa_versiones_una_vigente on public.coa_versiones (lote_id) where sustituida_en is null;
create index coa_versiones_por on public.coa_versiones (emitido_por);
create table public.coa_consultas (
  id bigint generated always as identity primary key,
  lote_id uuid not null references public.lotes_producidos (id) on delete cascade,
  version integer,
  accion text not null check (accion in ('consulta', 'emision')),
  usuario_id uuid default auth.uid() references public.usuarios (id) on delete set null,
  creado_en timestamptz not null default now()
);
create index coa_consultas_lote on public.coa_consultas (lote_id, creado_en desc);
create index coa_consultas_usuario on public.coa_consultas (usuario_id);

alter table public.calidad_seleccion enable row level security;
alter table public.calidad_desviaciones enable row level security;
alter table public.calidad_seguimientos enable row level security;
alter table public.calidad_faltantes enable row level security;
alter table public.calidad_recepciones enable row level security;
alter table public.coa_versiones enable row level security;
alter table public.coa_consultas enable row level security;
create policy calidad_seleccion_leer on public.calidad_seleccion for select to authenticated using (public.es_personal());
create policy calidad_desviaciones_leer on public.calidad_desviaciones for select to authenticated using (public.es_personal());
create policy calidad_seguimientos_leer on public.calidad_seguimientos for select to authenticated using (public.es_personal());
create policy calidad_faltantes_leer on public.calidad_faltantes for select to authenticated using (public.es_personal());
create policy calidad_recepciones_leer on public.calidad_recepciones for select to authenticated using (public.es_personal());
create policy coa_versiones_leer on public.coa_versiones for select to authenticated using (public.es_personal());
create policy coa_consultas_leer on public.coa_consultas for select to authenticated using (public.es_personal());
-- Se escribe solo por las funciones de abajo.
revoke all on public.calidad_seleccion, public.calidad_desviaciones, public.calidad_seguimientos, public.calidad_faltantes, public.calidad_recepciones, public.coa_versiones, public.coa_consultas from anon, authenticated;
grant select on public.calidad_seleccion, public.calidad_desviaciones, public.calidad_seguimientos, public.calidad_faltantes, public.calidad_recepciones, public.coa_versiones, public.coa_consultas to authenticated;

-- ── Piezas comunes ──────────────────────────────────────────────────────────────────────────────────────────────────
-- Hora real de toma: nunca futura. Devuelve la justificación si el registro es tardío (y la exige).
create function public.calidad__tardio(p_tomada timestamptz, p_motivo text) returns text
language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare v_motivo text := nullif(btrim(coalesce(p_motivo, '')), ''); v_min numeric := coalesce((select valor from public.controles_produccion where clave = 'calidad_operativa'), 30);
begin
  if p_tomada is null then raise exception 'Escriba la fecha y la hora en que se tomó la muestra.'; end if;
  if p_tomada > now() + interval '1 minute' then raise exception 'La hora de la muestra no puede ser futura.'; end if;
  if p_tomada >= now() - make_interval(mins => v_min::int) then return null; end if;
  if v_motivo is null or length(v_motivo) < 5 then raise exception 'El registro es tardío: escriba por qué no se anotó en su momento.'; end if;
  return left(v_motivo, 300);
end $$;

-- Horario del turno en hora real, también si cruza la medianoche.
create function public.calidad__horario_turno(p_turno uuid, out desde timestamptz, out hasta timestamptz)
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select least((t.fecha + t.hora_inicio) at time zone 'America/La_Paz', t.marcha_desde, t.abierto_en),
         greatest((t.fecha + t.hora_fin + case when t.hora_fin <= t.hora_inicio then interval '1 day' else interval '0' end) at time zone 'America/La_Paz',
                  coalesce(t.cerrado_en, now()))
    from public.turnos_planta t where t.id = p_turno
$$;

-- Turnos que aportaron producción a un lote.
create function public.calidad__turnos_lote(p_lote uuid) returns table (turno_id uuid)
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select l.turno_id from public.lotes_producidos l where l.id = p_lote and l.turno_id is not null
  union
  select e.turno_id from public.eventos_turno e where e.lote_id = p_lote and e.tipo in ('llenado', 'envasado') and e.anulado_en is null
$$;

-- Qué producción tiene hoy el lote. Cambia si entra o se corrige producción; el envasado y las cargas no la cambian.
create function public.calidad__version_lote(p_lote uuid) returns text
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select md5(coalesce(string_agg(m.id::text || ':' || m.kg::text, ',' order by m.id), '') || '|' || (select trim_scale(kg_producidos)::text from public.lotes_producidos where id = p_lote))
    from public.movimientos_lote m
    left join public.movimientos_lote o on o.id = m.corrige_id
   where m.lote_id = p_lote and (m.tipo in ('produccion', 'inventario_inicial') or o.tipo = 'produccion')
$$;

-- Resultado vigente de cada parámetro de la plantilla: el último que lo trae, sin contar lo que se corrigió.
-- Un parámetro que pasó de laboratorio a planta conserva lo que se midió antes, porque se busca por su identificador.
create function public.calidad__evaluacion(p_lote uuid) returns table (parametro_id uuid, nombre text, momento text, etapa text, unidad text, minimo numeric, maximo numeric,
  aceptado boolean, referencia text, obligatorio boolean, retiene boolean, valor jsonb, dictamen text, analisis_id uuid, tomada_en timestamptz)
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  with l as (
    select x.id, public.producto_plantilla(x.producto_id) as plantilla from public.lotes_producidos x where x.id = p_lote
  ), a as (
    select a.* from public.analisis_lote a where a.lote_id = p_lote and not exists (select 1 from public.analisis_lote c where c.corrige_id = a.id)
  ), p as (
    select p.*, e.etapa from l join public.parametros_analisis p on p.producto_id = l.plantilla and p.activo
      join public.productos pr on pr.id = l.plantilla
      cross join lateral unnest(case when pr.muestreo_tres_etapas and p.momento = 'laboratorio' and p.nombre ~* 'aflatoxina' then array['inicio', 'medio', 'final'] else array[null::text] end) e (etapa)
  )
  select p.id, p.nombre, p.momento, p.etapa, p.unidad, p.minimo, p.maximo, p.aceptado, p.referencia, p.obligatorio, p.retiene, v.valor,
         case when v.valor is null then 'sin_dato'
              when (p.tipo = 'numero' and p.minimo is null and p.maximo is null) or (p.tipo = 'si_no' and p.aceptado is null) then case when p.obligatorio and p.clase_tamano is null then 'sin_limite' else 'informativo' end
              when (p.tipo = 'numero' and (v.valor #>> '{}')::numeric between coalesce(p.minimo, '-infinity') and coalesce(p.maximo, 'infinity'))
                or (p.tipo = 'si_no' and (v.valor #>> '{}')::boolean = p.aceptado) then 'conforme'
              when p.retiene then 'rechazo' else 'evaluacion' end,
         v.id, v.en
    from p left join lateral (
      select a.id, coalesce(a.valores -> p.id::text, a.valores -> p.nombre) as valor, coalesce(a.tomada_en, a.fecha_muestra::timestamp at time zone 'America/La_Paz', a.creado_en) as en
        from a where (a.tipo = p.momento or a.valores ? p.id::text) and (p.etapa is null or a.etapa = p.etapa) and coalesce(a.valores -> p.id::text, a.valores -> p.nombre) is not null
       order by a.creado_en desc limit 1) v on true
   order by p.momento desc, p.orden, p.nombre, p.etapa
$$;

create function public.calidad__exige_planta(p_lote uuid) returns boolean
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select exists (select 1 from public.lotes_producidos l join public.productos p on p.id = public.producto_plantilla(l.producto_id)
                  where l.id = p_lote and (p.control_fisico or exists (select 1 from public.parametros_analisis x where x.producto_id = p.id and x.activo and x.obligatorio and x.momento = 'planta')))
$$;

-- El informe externo se pide si la plantilla lo exige. También si la plantilla no pide nada: sin ningún respaldo no hay conformidad.
create function public.calidad__exige_externo(p_lote uuid) returns boolean
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select not public.calidad__exige_planta(p_lote) or exists (select 1 from public.lotes_producidos l join public.productos p on p.id = public.producto_plantilla(l.producto_id)
                  where l.id = p_lote and (p.muestreo_tres_etapas or exists (select 1 from public.parametros_analisis x where x.producto_id = p.id and x.activo and x.obligatorio and x.momento = 'laboratorio')))
$$;

-- Desviaciones sin cerrar de un lote y de los lotes de silo de los que salió, también las de muestras de sus turnos que todavía no tienen lote.
create function public.calidad__desviaciones_abiertas(p_lote uuid) returns integer
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  with l as (select unnest(array[p_lote] || public.origenes_silo_ids(p_lote)) as id)
  select count(*)::int from public.calidad_desviaciones d
    left join public.pruebas_rojo_fenol p on p.id = d.prueba_id left join public.calidad_seleccion s on s.id = d.seleccion_id
   where d.cerrada_en is null
     and (coalesce(p.lote_id, s.lote_id) in (select id from l)
          or (coalesce(p.lote_id, s.lote_id) is null and coalesce(p.turno_id, s.turno_id) in (select x.turno_id from l cross join lateral public.calidad__turnos_lote(l.id) x)))
$$;

-- Calidad confirmó la retención: solo un reproceso recuperado después de ese cierre vuelve a abrir el camino.
create function public.calidad__retencion_confirmada(p_lote uuid) returns boolean
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select exists (select 1 from public.calidad_desviaciones d left join public.pruebas_rojo_fenol p on p.id = d.prueba_id left join public.calidad_seleccion s on s.id = d.seleccion_id
                  where coalesce(p.lote_id, s.lote_id) = p_lote and d.resolucion = 'retenida'
                    and not exists (select 1 from public.calidad_casos c where c.lote_id = p_lote and c.tipo = 'reproceso' and c.resultado = 'recuperado' and c.cerrado_en > d.cerrada_en))
$$;

-- ── Controles omitidos ──────────────────────────────────────────────────────────────────────────────────────────────
create function public.calidad__extrusoras(p_turno uuid) returns table (equipo_id uuid, nombre text)
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select e.id, e.nombre from public.turnos_planta t join public.lineas_planta l on l.id = t.linea_id and l.codigo <> 'leche'
    join public.equipos_planta e on e.linea_id = t.linea_id and e.activo and (t.equipo_id is null or t.equipo_id = e.id) join public.etapas_planta ep on ep.id = e.etapa_id and ep.nombre ~* 'extru'
   where t.id = p_turno
$$;

-- ── Arranque y parada de cada extrusora ─────────────────────────────────────────────────────────────────────────────
-- Los declara Producción a mano, en el turno, con la hora real: todavía no hay horómetros. Calidad solo los lee.
-- No cambia horas, producción ni existencias: al cerrar, el turno propone estas horas y el jefe las confirma. Exigirlos es el control de siempre, «exigir_arranque_parada».
-- Corregir agrega un registro con su motivo; el anterior queda.
create table public.turno_extrusoras (
  id bigint generated always as identity primary key,
  uid uuid not null unique,
  turno_id uuid not null references public.turnos_planta (id) on delete cascade,
  equipo_id uuid not null references public.equipos_planta (id),
  accion text not null check (accion in ('arranque', 'parada', 'sin_trabajo')),
  ocurrido_en timestamptz check ((ocurrido_en is null) = (accion = 'sin_trabajo')),
  motivo text check (length(motivo) between 5 and 300),
  registrado_en timestamptz not null default now(),
  registrado_por uuid default auth.uid() references public.usuarios (id) on delete set null,
  check (accion <> 'sin_trabajo' or motivo is not null)
);
create index turno_extrusoras_turno on public.turno_extrusoras (turno_id, equipo_id, id);
alter table public.turno_extrusoras enable row level security;
revoke all on public.turno_extrusoras from anon, authenticated;

-- Lo vigente de una extrusora: el último arranque, su parada final o que no trabajó.
create function public.turno__extrusora(p_turno uuid, p_equipo uuid, out arranque timestamptz, out parada timestamptz, out sin_trabajo text)
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  with r as (select * from public.turno_extrusoras where turno_id = p_turno and equipo_id = p_equipo),
       n as (select r.id, r.motivo from r where r.accion = 'sin_trabajo' order by r.id desc limit 1),
       a as (select r.* from r where r.accion = 'arranque' and r.id > coalesce((select id from n), 0) order by r.id desc limit 1)
  select (select ocurrido_en from a),
         (select r.ocurrido_en from r where r.accion = 'parada' and r.id > coalesce((select id from n), 0) order by r.id desc limit 1),
         case when not exists (select 1 from a) then (select motivo from n) end
$$;

create function public.turno_extrusora_registrar(p_turno uuid, p_datos jsonb) returns void
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare
  t public.turnos_planta; e record; v record; v_en timestamptz; v_uid uuid := nullif(p_datos ->> 'uid', '')::uuid; v_accion text := p_datos ->> 'accion';
  v_motivo text := left(nullif(btrim(coalesce(p_datos ->> 'motivo', '')), ''), 300);
begin
  if not public.opera_planta() then raise exception 'El arranque y la parada los registra Producción.' using errcode = '42501'; end if;
  if v_uid is null then raise exception 'Recargue la página e inténtelo de nuevo.'; end if;
  if v_accion is null or v_accion not in ('arranque', 'parada', 'sin_trabajo') then raise exception 'Elija arranque, parada o «No trabajó».'; end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if exists (select 1 from public.turno_extrusoras where uid = v_uid) then return; end if;
  if not public.turno_editable_datos(t) then raise exception 'El turno ya está cerrado: el arranque y la parada se cambian solo en corrección.'; end if;
  if public.control_activo('operacion_turno_v2') then raise exception 'Con la operación de turno encendida, la marcha se anota en «Máquinas».'; end if;
  select x.equipo_id, x.nombre into e from public.calidad__extrusoras(p_turno) x where x.equipo_id = nullif(p_datos ->> 'equipo_id', '')::uuid;
  if e.equipo_id is null then raise exception 'Elija una extrusora de este turno.'; end if;
  select * into v from public.turno__extrusora(p_turno, e.equipo_id);
  if v_accion = 'sin_trabajo' then
    if v_motivo is null or length(v_motivo) < 5 then raise exception 'Escriba por qué no trabajó %.', e.nombre; end if;
    if exists (select 1 from public.pruebas_rojo_fenol p where p.turno_id = p_turno and p.equipo_id = e.equipo_id) then raise exception '% tiene pruebas de rojo fenol en este turno: sí trabajó.', e.nombre; end if;
  else
    v_en := public.op_turno__hora(t, p_datos ->> 'hora', null);
    -- La primera anotación no pide motivo; cambiarla, sí.
    if v_motivo is null and (v.sin_trabajo is not null or (v_accion = 'arranque' and v.arranque is not null) or (v_accion = 'parada' and v.parada is not null)) then
      raise exception 'Escriba el motivo de la corrección: el registro anterior se conserva.';
    end if;
    if length(v_motivo) < 5 then raise exception 'El motivo debe tener al menos 5 letras.'; end if;
    if v_accion = 'parada' and v.arranque is null then raise exception 'Anote primero el arranque de %.', e.nombre; end if;
    if (v_accion = 'parada' and v_en <= v.arranque) or (v_accion = 'arranque' and v_en >= v.parada) then raise exception 'La parada de % debe ser posterior a su arranque.', e.nombre; end if;
  end if;
  insert into public.turno_extrusoras (uid, turno_id, equipo_id, accion, ocurrido_en, motivo) values (v_uid, p_turno, e.equipo_id, v_accion, v_en, v_motivo);
end $$;

-- Lo que ve el turno: cada extrusora con lo vigente y cuántas veces se corrigió.
create function public.turno_extrusoras_ver(p_turno uuid) returns jsonb
language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
begin
  if not public.lee_planta() then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  return jsonb_build_object('obligatorio', public.control_activo('exigir_arranque_parada'), 'equipos', (
    select coalesce(jsonb_agg(jsonb_build_object('id', x.equipo_id, 'nombre', x.nombre, 'arranque', v.arranque, 'parada', v.parada, 'sin_trabajo', v.sin_trabajo, 'rojo_fenol', exists (select 1 from public.pruebas_rojo_fenol p where p.turno_id = p_turno and p.equipo_id = x.equipo_id),
      'registros', (select coalesce(jsonb_agg(jsonb_build_object('accion', r.accion, 'ocurrido_en', r.ocurrido_en, 'motivo', r.motivo, 'registrado_en', r.registrado_en, 'por', u.nombre) order by r.id), '[]')
                      from public.turno_extrusoras r left join public.usuarios u on u.id = r.registrado_por where r.turno_id = p_turno and r.equipo_id = x.equipo_id)) order by x.nombre), '[]')
      from public.calidad__extrusoras(p_turno) x cross join lateral public.turno__extrusora(p_turno, x.equipo_id) v));
end $$;

-- ── Permiso exclusivo de rojo fenol ─────────────────────────────────────────────────────────────────────────────────
-- Para quien solo opera la tableta: anotar rojo fenol de SU turno, mientras dura. Nace sin nadie autorizado. No libera, no corrige, no adjunta, no cierra desviaciones ni da otro acceso.
create table public.calidad_rojo_fenol_autorizados (
  id uuid primary key default gen_random_uuid(),
  usuario_id uuid not null references public.usuarios (id) on delete cascade,
  motivo text not null check (length(btrim(motivo)) between 5 and 300),
  autorizado_por uuid default auth.uid() references public.usuarios (id) on delete set null,
  autorizado_en timestamptz not null default now(),
  retirado_por uuid references public.usuarios (id) on delete set null,
  retirado_en timestamptz,
  motivo_retiro text
);
create unique index calidad_rojo_fenol_autorizados_vigente on public.calidad_rojo_fenol_autorizados (usuario_id) where retirado_en is null;
alter table public.calidad_rojo_fenol_autorizados enable row level security;
revoke all on public.calidad_rojo_fenol_autorizados from anon, authenticated;

create function public.calidad_autorizar_rojo_fenol(p_usuario uuid, p_autoriza boolean, p_motivo text) returns jsonb
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare v_motivo text := left(btrim(coalesce(p_motivo, '')), 300);
begin
  if not public.es_administrador() then raise exception 'Solo el administrador autoriza a quien registra rojo fenol.' using errcode = '42501'; end if;
  if p_autoriza is null then raise exception 'Indique si la autoriza o la retira.'; end if;
  if length(v_motivo) < 5 then raise exception 'Escriba el motivo (al menos 5 letras).'; end if;
  if p_autoriza then
    if not exists (select 1 from public.usuarios where id = p_usuario and activo and 'planta' = any (perfiles)) then raise exception 'Elija una persona activa con el perfil de la tableta de planta.'; end if;
    insert into public.calidad_rojo_fenol_autorizados (usuario_id, motivo) values (p_usuario, v_motivo) on conflict (usuario_id) where retirado_en is null do nothing;
  else
    update public.calidad_rojo_fenol_autorizados set retirado_por = auth.uid(), retirado_en = now(), motivo_retiro = v_motivo where usuario_id = p_usuario and retirado_en is null;
  end if;
  return jsonb_build_object('estado', case when found then 'ok' else 'sin_cambio' end);
end $$;

-- Quienes pueden recibirlo: la tableta de planta sin otro perfil que ya registre. «ficha» dice si hay cómo saber cuál es su turno.
create function public.calidad_rojo_fenol_autorizados_lista() returns jsonb
language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
begin
  if not public.es_administrador() then return '[]'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id', u.id, 'nombre', u.nombre, 'desde', a.autorizado_en, 'motivo', a.motivo, 'ficha', exists (select 1 from public.trabajadores w where w.usuario_id = u.id and w.activo)) order by a.autorizado_en is null, u.nombre), '[]')
            from public.usuarios u left join public.calidad_rojo_fenol_autorizados a on a.usuario_id = u.id and a.retirado_en is null
           where u.activo and (a.id is not null or ('planta' = any (u.perfiles) and not u.perfiles && array['administrador', 'produccion', 'logistica', 'almacen'])));
end $$;

-- ¿Puede anotar rojo fenol en este turno por el permiso exclusivo? El turno está abierto y en su horario, y la persona es su jefe o figura en su personal.
create function public.calidad__rojo_en_turno(p_turno uuid) returns boolean
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select exists (
    select 1 from public.turnos_planta t cross join lateral public.calidad__horario_turno(t.id) h
      join public.trabajadores w on w.usuario_id = auth.uid() and w.activo
     where t.id = p_turno and t.estado = 'abierto' and public.tiene_perfil('planta')
       and exists (select 1 from public.calidad_rojo_fenol_autorizados a where a.usuario_id = auth.uid() and a.retirado_en is null)
       and now() >= h.desde
       and now() <= (t.fecha + t.hora_fin + case when t.hora_fin <= t.hora_inicio then interval '1 day' else interval '0' end) at time zone 'America/La_Paz'
                    + make_interval(mins => coalesce((select valor from public.controles_produccion where clave = 'calidad_operativa'), 30)::int)
       and (w.jefe_turno_id = t.jefe_apertura_id or exists (select 1 from public.turno_personal p where p.turno_id = t.id and p.trabajador_id = w.id and p.asistencia <> 'falto')))
$$;

create function public.calidad__intervalo() returns integer
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select coalesce(min(intervalo_rojo_fenol_min), 120)::int from public.productos where activo and control_rojo_fenol
$$;

-- Tiempo en que la extrusora trabajó según lo declarado: desde su arranque hasta su fin, menos las paradas suyas y las de toda la línea.
-- Sin fin declarado se cuenta hasta el cierre del turno o el fin de su horario, lo que ocurra primero. No usa horómetros.
create function public.calidad__marcha(p_turno uuid, p_equipo uuid, out arranque timestamptz, out hasta timestamptz, out marcha tstzmultirange, out sin_hora integer, out sin_trabajo boolean)
language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare t public.turnos_planta; h record; x record; r record; g public.horas_efectivas_turno; v_parada timestamptz;
begin
  select * into t from public.turnos_planta where id = p_turno;
  select * into h from public.calidad__horario_turno(p_turno);
  -- Manda la marcha de la operación de turno; sin ella, lo declarado en el turno y, si no, lo anotado al cerrar.
  select * into r from public.turno__extrusora(p_turno, p_equipo);
  select * into g from public.horas_efectivas_turno where turno_id = p_turno and equipo_id = p_equipo;
  arranque := coalesce((select min(m.ocurrido_en) from public.turno_marcha m where m.turno_id = p_turno and m.equipo_id = p_equipo and m.anulado_en is null and m.accion in ('inicio', 'continua')), r.arranque, g.arranque);
  sin_trabajo := arranque is null and (r.sin_trabajo is not null or coalesce(g.horas = 0, false)) and not exists (select 1 from public.pruebas_rojo_fenol p where p.turno_id = p_turno and p.equipo_id = p_equipo);
  if sin_trabajo then sin_hora := 0; return; end if;
  if not exists (select 1 from public.turno_marcha m where m.turno_id = p_turno and m.equipo_id = p_equipo and m.anulado_en is null) then v_parada := case when r.arranque is not null then coalesce(r.parada, g.parada) else g.parada end; end if;
  arranque := coalesce(arranque, t.marcha_desde);
  sin_hora := coalesce((select sum(v.minutos) from public.eventos_turno v where v.turno_id = p_turno and v.tipo = 'parada' and v.anulado_en is null and v.parada_inicio is null and (v.equipo_id is null or v.equipo_id = p_equipo)), 0);
  if arranque is null then return; end if;
  hasta := least(coalesce(t.cerrado_en, now()), (t.fecha + t.hora_fin + case when t.hora_fin <= t.hora_inicio then interval '1 day' else interval '0' end) at time zone 'America/La_Paz');
  hasta := greatest(arranque, hasta, (select max(p.tomada_en) from public.pruebas_rojo_fenol p where p.turno_id = p_turno and p.equipo_id = p_equipo and p.tomada_en <= h.hasta));
  marcha := tstzmultirange(tstzrange(arranque, hasta));
  for x in
    select m.ocurrido_en as ini, (select min(s.ocurrido_en) from public.turno_marcha s where s.turno_id = p_turno and s.equipo_id = p_equipo and s.anulado_en is null and s.accion in ('inicio', 'continua', 'reanudacion') and s.ocurrido_en > m.ocurrido_en) as fin
      from public.turno_marcha m where m.turno_id = p_turno and m.equipo_id = p_equipo and m.anulado_en is null and m.accion in ('parada', 'fin', 'entrega')
    union all select v_parada, null where v_parada is not null
    union all
    select v.parada_inicio, v.parada_fin from public.eventos_turno v where v.turno_id = p_turno and v.tipo = 'parada' and v.anulado_en is null and v.parada_inicio is not null and (v.equipo_id is null or v.equipo_id = p_equipo)
  loop
    if x.fin is null or x.fin > x.ini then marcha := marcha - tstzmultirange(tstzrange(x.ini, x.fin)); end if;
  end loop;
end $$;

create function public.calidad__minutos_marcha(p_marcha tstzmultirange, p_desde timestamptz, p_hasta timestamptz) returns numeric
language sql immutable set search_path to 'public', 'pg_temp' as $$
  select coalesce(sum(extract(epoch from upper(r) - lower(r))) / 60, 0) from unnest(p_marcha * tstzmultirange(tstzrange(p_desde, greatest(p_desde, p_hasta)))) r
$$;

-- Lo que falta hoy en un turno: tramos de marcha más largos que el intervalo sin una prueba de ESA extrusora, o una extrusora sin arranque declarado.
create function public.calidad__faltantes_turno(p_turno uuid) returns table (equipo_id uuid, tipo text, desde timestamptz, hasta timestamptz, minutos integer, intervalo integer, omitidos integer, paradas_sin_hora integer)
language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare e record; m record; h record; q record; v_min numeric; v_desde timestamptz;
begin
  select * into h from public.calidad__horario_turno(p_turno);
  intervalo := public.calidad__intervalo();
  for e in select * from public.calidad__extrusoras(p_turno) x loop
    select * into m from public.calidad__marcha(p_turno, e.equipo_id);
    equipo_id := e.equipo_id; paradas_sin_hora := m.sin_hora;
    continue when m.sin_trabajo;
    if m.arranque is null then
      tipo := 'sin_horario'; desde := h.desde; hasta := h.hasta; minutos := null; omitidos := null; return next; continue;
    end if;
    v_desde := m.arranque;
    for q in select p.tomada_en as en from public.pruebas_rojo_fenol p where p.turno_id = p_turno and p.equipo_id = e.equipo_id and p.tomada_en > m.arranque and p.tomada_en < m.hasta
                and not exists (select 1 from public.pruebas_rojo_fenol c where c.corrige_id = p.id) union all select m.hasta order by 1 loop
      v_min := floor(public.calidad__minutos_marcha(m.marcha, v_desde, q.en));
      if v_min > intervalo then
        tipo := 'omitido'; desde := v_desde; hasta := q.en; minutos := v_min; omitidos := ceil(v_min / intervalo) - 1; return next;
      end if;
      v_desde := q.en;
    end loop;
  end loop;
end $$;

-- Deja anotado lo que falta. Lo ya anotado no se borra: si después se cubrió, se dice cuándo.
create function public.calidad__anotar_faltantes(p_turno uuid, p_sin_horario boolean) returns void
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare f record;
begin
  perform pg_advisory_xact_lock(hashtext('calidad_faltantes:' || p_turno::text));
  for f in select * from public.calidad__faltantes_turno(p_turno) x where x.tipo = 'omitido' or p_sin_horario loop
    continue when exists (select 1 from public.calidad_faltantes g where g.turno_id = p_turno and g.equipo_id = f.equipo_id and g.tipo = f.tipo and (f.tipo = 'sin_horario' or (g.desde <= f.desde and g.hasta >= f.hasta)));
    update public.calidad_faltantes g set hasta = f.hasta, minutos = f.minutos, omitidos = f.omitidos, paradas_sin_hora = f.paradas_sin_hora
     where g.turno_id = p_turno and g.equipo_id = f.equipo_id and g.tipo = 'omitido' and g.desde = f.desde and g.revisado_en is null and g.cubierto_en is null;
    if not found then
      insert into public.calidad_faltantes (turno_id, equipo_id, tipo, desde, hasta, minutos, intervalo, omitidos, paradas_sin_hora)
        values (p_turno, f.equipo_id, f.tipo, f.desde, f.hasta, f.minutos, f.intervalo, f.omitidos, f.paradas_sin_hora);
    end if;
  end loop;
  update public.calidad_faltantes g set cubierto_en = now() where g.turno_id = p_turno and g.cubierto_en is null
     and not exists (select 1 from public.calidad__faltantes_turno(p_turno) y where y.equipo_id = g.equipo_id and y.tipo = g.tipo and (y.tipo = 'sin_horario' or (y.desde < g.hasta and y.hasta > g.desde)));
end $$;

-- Faltantes de los turnos de un lote: lo anotado y lo que todavía no se anotó.
create function public.calidad__faltantes_lote(p_lote uuid) returns table (id uuid, turno_id uuid, fecha date, equipo text, tipo text, desde timestamptz, hasta timestamptz, minutos integer, intervalo integer, omitidos integer,
  paradas_sin_hora integer, cubierto_en timestamptz, revisado_por uuid, revisado_en timestamptz, nota text)
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  with t as (select x.turno_id, tp.fecha from public.calidad__turnos_lote(p_lote) x join public.turnos_planta tp on tp.id = x.turno_id
              where exists (select 1 from public.lotes_producidos l join public.productos p on p.id = public.producto_plantilla(l.producto_id) where l.id = p_lote and p.control_rojo_fenol)),
  g as (select f.*, t.fecha from t join public.calidad_faltantes f on f.turno_id = t.turno_id)
  select g.id, g.turno_id, g.fecha, e.nombre, g.tipo, g.desde, g.hasta, g.minutos, g.intervalo, g.omitidos, g.paradas_sin_hora, g.cubierto_en, g.revisado_por, g.revisado_en, g.nota from g join public.equipos_planta e on e.id = g.equipo_id
  union all
  select null, t.turno_id, t.fecha, e.nombre, f.tipo, f.desde, f.hasta, f.minutos, f.intervalo, f.omitidos, f.paradas_sin_hora, null, null, null, null
    from t cross join lateral public.calidad__faltantes_turno(t.turno_id) f join public.equipos_planta e on e.id = f.equipo_id
   where not exists (select 1 from g where g.turno_id = t.turno_id and g.equipo_id = f.equipo_id and g.tipo = f.tipo and (f.tipo = 'sin_horario' or (g.desde <= f.desde and g.hasta >= f.hasta)))
$$;

create function public.calidad__turno_cerrado() returns trigger
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
begin
  perform public.calidad__anotar_faltantes(new.id, false);
  return null;
end $$;
create trigger turnos_planta_faltantes after update of estado on public.turnos_planta for each row when (old.estado = 'abierto' and new.estado = 'cerrado') execute function public.calidad__turno_cerrado();

-- ── Requisitos para liberar ─────────────────────────────────────────────────────────────────────────────────────────
-- Integridad: rige siempre, con el control encendido o apagado y por cualquier vía. Sin respaldo suficiente no hay conformidad.
create function public.calidad__requisitos_integridad(p_lote uuid) returns table (requisito text, cumple boolean, exige_motivo boolean)
language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare l public.lotes_producidos; v_lista text; v_n integer; v_externo boolean; v_planta boolean; v_activo boolean := public.control_activo('calidad_operativa');
begin
  select * into l from public.lotes_producidos where id = p_lote;
  if l.clase <> 'terminado' then return; end if;
  exige_motivo := false;
  if exists (select 1 from public.analisis_lote a where a.lote_id = p_lote and a.parcial and not exists (select 1 from public.analisis_lote c where c.corrige_id = a.id)) then
    requisito := 'Evaluación completa: hay un avance parcial sin terminar'; cumple := false; return next;
  end if;
  -- Los sacos que salen de silo heredan la calidad de sus lotes de origen: esos lotes son los que llevan el respaldo.
  if l.presentacion = 'granel' or cardinality(public.origenes_silo_ids(p_lote)) = 0 then
    v_externo := public.calidad__exige_externo(p_lote); v_planta := public.calidad__exige_planta(p_lote);
    if v_externo then
      select string_agg(e.nombre || coalesce(' (' || e.etapa || ')', ''), ', ' order by e.nombre, e.etapa) into v_lista from public.calidad__evaluacion(p_lote) e left join public.analisis_lote a on a.id = e.analisis_id
       where e.momento = 'laboratorio' and (e.obligatorio or e.etapa is not null)
         and (e.valor is null or a.numero_informe is null or a.laboratorio is null or cardinality(a.archivos) = 0);
      -- Plantilla sin nada obligatorio: al menos un resultado con su informe. Sin parámetros que anotar, basta el informe completo.
      if v_lista is null and not exists (select 1 from public.analisis_lote a where a.lote_id = p_lote and a.tipo = 'laboratorio' and not exists (select 1 from public.analisis_lote c where c.corrige_id = a.id)
           and a.numero_informe is not null and a.laboratorio is not null and cardinality(a.archivos) > 0
           and (exists (select 1 from public.calidad__evaluacion(p_lote) e where e.analisis_id = a.id) or not exists (select 1 from public.calidad__evaluacion(p_lote) e where e.momento = 'laboratorio')))
      then v_lista := 'un informe con su número, su archivo y sus resultados'; end if;
      requisito := 'Informe externo con resultados y respaldo' || coalesce(': falta ' || v_lista, ''); cumple := v_lista is null; return next;
    end if;
    if v_planta then
      select string_agg(e.nombre, ', ' order by e.nombre) into v_lista from public.calidad__evaluacion(p_lote) e where e.momento = 'planta' and e.obligatorio and e.valor is null;
      if v_lista is null and not exists (select 1 from public.calidad__evaluacion(p_lote) e where e.momento = 'planta' and e.valor is not null) then v_lista := 'al menos un valor medido'; end if;
      requisito := 'Control de planta completo' || coalesce(': falta ' || v_lista, ''); cumple := v_lista is null; return next;
    end if;
    -- La muestra cubre todo lo producido hasta hoy en el lote.
    cumple := not exists (
      select 1 from (select 'laboratorio' as tipo where v_externo union all select 'planta' where v_planta) t
       where not coalesce((select a.cubre_lote and a.version_lote = public.calidad__version_lote(p_lote) from public.analisis_lote a
                            where a.lote_id = p_lote and a.tipo = t.tipo and not exists (select 1 from public.analisis_lote c where c.corrige_id = a.id)
                            order by a.creado_en desc limit 1), false));
    requisito := 'La muestra cubre la producción vigente del lote'; return next;
    -- Un registro posterior que no trae el parámetro no tapa un resultado malo.
    select string_agg(e.nombre, ', ' order by e.nombre) into v_lista from public.calidad__evaluacion(p_lote) e where e.dictamen = 'rechazo';
    if v_lista is not null then requisito := 'Resultado vigente en rechazo: ' || v_lista; cumple := false; return next; end if;
    select string_agg(e.nombre, ', ' order by e.nombre) into v_lista from public.calidad__evaluacion(p_lote) e where e.dictamen = 'evaluacion';
    if v_lista is not null then requisito := 'Resultado vigente fuera de límite: ' || v_lista; cumple := false; exige_motivo := true; return next; exige_motivo := false; end if;
    -- Un parámetro obligatorio sin límite aprobado no da conformidad automática: se decide y queda escrito.
    select string_agg(e.nombre, ', ' order by e.nombre) into v_lista from public.calidad__evaluacion(p_lote) e where e.dictamen = 'sin_limite';
    if v_lista is not null then requisito := 'Revisión pendiente: sin límite aprobado en ' || v_lista; cumple := false; exige_motivo := true; return next; exige_motivo := false; end if;
    -- Controles omitidos durante la marcha: siempre se revisan; con el control encendido, los revisa Calidad antes.
    select string_agg(q.texto, '; ' order by q.fecha, q.texto) into v_lista from (
      select f.fecha, f.equipo || ' del ' || to_char(f.fecha, 'DD/MM/YYYY') || case when bool_or(f.tipo = 'sin_horario') then ' sin marcha declarada' else ' (' || sum(f.omitidos) || case when sum(f.omitidos) = 1 then ' omitido)' else ' omitidos)' end end as texto
        from (select x.* from public.calidad__faltantes_lote(p_lote) x where x.revisado_en is null) f
       -- Una muestra anotada tarde parte el mismo tramo: se conservan los dos registros y se cuenta el mayor.
       where f.tipo = 'sin_horario' or not exists (select 1 from public.calidad__faltantes_lote(p_lote) y where y.revisado_en is null and y.tipo = 'omitido' and y.turno_id = f.turno_id and y.equipo = f.equipo
               and y.desde < f.hasta and y.hasta > f.desde and (y.omitidos, y.minutos) > (f.omitidos, f.minutos))
       group by f.fecha, f.turno_id, f.equipo) q;
    if v_lista is not null then requisito := 'Controles de rojo fenol por revisar: ' || v_lista; cumple := false; exige_motivo := not v_activo; return next; exige_motivo := false; end if;
  end if;
  v_n := public.calidad__desviaciones_abiertas(p_lote);
  requisito := 'Desviaciones de proceso cerradas por Calidad' || case when v_n > 0 then format(' (%s sin cerrar)', v_n) else '' end; cumple := v_n = 0; return next;
  if public.calidad__retencion_confirmada(p_lote) then
    requisito := 'Calidad confirmó la retención: corresponde reproceso o rechazo'; cumple := false; return next;
  end if;
end $$;

-- Lo progresivo: se usa solo con el control encendido.
create function public.calidad__requisitos_operativa(p_lote uuid) returns table (requisito text, cumple boolean, exige_motivo boolean)
language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare l public.lotes_producidos; v_lista text; v_n integer;
begin
  select * into l from public.lotes_producidos where id = p_lote;
  if l.clase <> 'terminado' or (l.presentacion <> 'granel' and cardinality(public.origenes_silo_ids(p_lote)) > 0) then return; end if;
  if (select control_rojo_fenol from public.productos where id = public.producto_plantilla(l.producto_id)) then
    select string_agg(e.nombre || ' del ' || to_char(t.fecha, 'DD/MM/YYYY'), ', ' order by t.fecha, e.nombre) into v_lista
      from public.calidad__turnos_lote(p_lote) x join public.turnos_planta t on t.id = x.turno_id cross join lateral public.calidad__extrusoras(t.id) e
     where not exists (select 1 from public.pruebas_rojo_fenol p where p.turno_id = t.id and p.equipo_id = e.equipo_id and p.lote_id = p_lote)
       and not coalesce((select m.sin_trabajo from public.calidad__marcha(t.id, e.equipo_id) m), false);
    requisito := 'Rojo fenol de cada extrusora en cada turno' || coalesce(': falta ' || v_lista, ''); cumple := v_lista is null; exige_motivo := true; return next;
  end if;
  select count(*) into v_n from (
    select 1 from public.pruebas_rojo_fenol p where p.lote_id is null and p.turno_id in (select turno_id from public.calidad__turnos_lote(p_lote))
       and not exists (select 1 from public.pruebas_rojo_fenol c where c.corrige_id = p.id)
    union all
    select 1 from public.calidad_seleccion s where s.lote_id is null and s.turno_id in (select turno_id from public.calidad__turnos_lote(p_lote))
       and not exists (select 1 from public.calidad_seleccion c where c.corrige_id = s.id)) q;
  requisito := 'Muestras de sus turnos vinculadas a un lote' || case when v_n > 0 then format(' (%s sin vincular)', v_n) else '' end; cumple := v_n = 0; exige_motivo := false; return next;
end $$;

-- ── Cambios puntuales en las funciones que ya existían ──────────────────────────────────────────────────────────────
do $parche$
declare r record; v text;
begin
  for r in select * from (values
    -- 1. Una prueba «Adecuado» ya no deshace una retención: la resuelve Calidad.
    (1, 'public.registrar_rojo_fenol(uuid, text, text[], text)', $a$    perform public.cambiar_estado_lote(p_lote, 'retenido', 'Rojo fenol «Crudo»', true);
  elsif p_resultado = 'adecuado' and l.estado = 'retenido' then
    -- Solo deshace una retención automática por rojo fenol, y si no queda otro «Crudo».
    select * into v_ultimo from public.cambios_estado_lote
     where lote_id = p_lote and estado_nuevo = 'retenido' order by creado_en desc limit 1;
    if v_ultimo.automatico and v_ultimo.motivo = 'Rojo fenol «Crudo»' and not public.rojo_fenol_pendiente(p_lote) then
      perform public.cambiar_estado_lote(p_lote,
        case when v_ultimo.estado_anterior = 'liberado' and ((select kg > 0 from public.lote_agregado_tras_liberar(p_lote)) or public.calidad__impedido(p_lote, auth.uid()) is not null) then 'en_analisis'
             else v_ultimo.estado_anterior end, 'Rojo fenol «Adecuado» resuelve el «Crudo»', true);
    end if;
  end if;$a$, $a$    perform public.cambiar_estado_lote(p_lote, 'retenido', 'Rojo fenol «Crudo»', true);
  end if;$a$),
    (2, 'public.registrar_rojo_fenol(uuid, text, text[], text)', $a$  v_id uuid;
  v_ultimo record;$a$, $a$  v_id uuid;$a$),
    -- 3. Un «Crudo» con desviación sigue pendiente hasta que Calidad la cierre. Los anteriores al módulo conservan su regla.
    (3, 'public.rojo_fenol_pendiente(uuid)', $a$     where c.lote_id = p_lote and c.resultado = 'crudo'
       and not exists (select 1 from public.pruebas_rojo_fenol a
                        where a.lote_id = p_lote and a.resultado = 'adecuado' and a.creado_en > c.creado_en))$a$,
        $a$     where c.lote_id = p_lote and c.resultado = 'crudo'
       and case when exists (select 1 from public.calidad_desviaciones d where d.prueba_id = c.id)
                then exists (select 1 from public.calidad_desviaciones d where d.prueba_id = c.id and d.cerrada_en is null) or public.calidad__retencion_confirmada(p_lote)
                else not exists (select 1 from public.pruebas_rojo_fenol a
                        where a.lote_id = p_lote and a.resultado = 'adecuado' and a.creado_en > c.creado_en) end)$a$),
    (4, 'public.calidad__requisitos(uuid)', $a$    return query select * from public.calidad__requisitos_base(p_lote);
$a$, $a$    -- «Informe del laboratorio» queda dentro de «Informe externo con resultados y respaldo», que pide más.
    return query select * from public.calidad__requisitos_base(p_lote) b where b.requisito <> 'Informe del laboratorio';
    return query select * from public.calidad__requisitos_integridad(p_lote);
    if public.control_activo('calidad_operativa') then return query select * from public.calidad__requisitos_operativa(p_lote); end if;
$a$),
    -- 5. El informe externo se pide solo si la plantilla autorizada lo exige.
    (5, 'public.calidad__requisitos_base(uuid)', $a$  requisito := 'Informe del laboratorio';
  cumple := exists (select 1 from public.analisis_lote where lote_id = p_lote and tipo = 'laboratorio');$a$,
        $a$  requisito := case when public.calidad__exige_externo(p_lote) then 'Informe del laboratorio' else 'Informe externo: la plantilla autorizada no lo exige' end;
  cumple := not public.calidad__exige_externo(p_lote) or exists (select 1 from public.analisis_lote where lote_id = p_lote and tipo = 'laboratorio');$a$),
    (6, 'public.lote_controles_por_repetir(uuid)', $a$  if (select count(distinct coalesce(a.etapa, ''))$a$,
        $a$  if public.calidad__exige_externo(p_lote) and (select count(distinct coalesce(a.etapa, ''))$a$),
    -- 7. Una retención con desviaciones registradas la levanta una persona de Calidad, también con el control apagado.
    (7, 'public.decidir_lote(uuid, text, text, text)', $a$    if public.lote__es_his_ext(l.id) and not public.autoriza_calidad()$a$,
        $a$    if l.clase = 'terminado' and not public.autoriza_calidad() and (public.control_activo('calidad_operativa') or (l.estado = 'retenido' and exists (
         select 1 from public.calidad_desviaciones d left join public.pruebas_rojo_fenol p on p.id = d.prueba_id left join public.calidad_seleccion s on s.id = d.seleccion_id where coalesce(p.lote_id, s.lote_id) = l.id))) then
      raise exception 'La liberación la da una persona autorizada para Calidad. Retener sí puede.' using errcode = '42501';
    end if;
    if public.lote__es_his_ext(l.id) and not public.autoriza_calidad()$a$),
    -- 8. La nave la registra Almacenes: el dictamen la comprueba, no la escribe.
    (8, 'public.decidir_lote(uuid, text, text, text)', $a$
      v_nave := coalesce(v_nave, nullif(btrim(coalesce(l.nave, '')), ''));
      if v_nave is null then
        raise exception 'Indique en qué nave queda el lote: sin nave no se puede liberar.';
      end if;
      if length(v_nave) > 40 then raise exception 'El nombre de la nave admite hasta 40 caracteres.'; end if;
      if v_nave is distinct from l.nave then
        update public.lotes_producidos set nave = v_nave where id = p_lote;
      end if;$a$, $a$
      v_nave := nullif(btrim(coalesce(l.nave, '')), '');
      if v_nave is null then raise exception 'Falta la nave del lote: la registra Almacenes. El lote sigue sin liberar.'; end if;$a$),
    (9, 'public.sacos_sin_reparos(uuid)', $a$     and not public.rojo_fenol_pendiente(p_lote)$a$,
        $a$     and not public.rojo_fenol_pendiente(p_lote)
     and not exists (select 1 from public.calidad__requisitos(p_lote) where not cumple)$a$),
    -- 10. Último candado: ninguna vía deja un producto terminado en «liberado» si falta un requisito que bloquea.
    (10, 'public.cambiar_estado_lote(uuid, text, text, boolean)', $a$  insert into public.cambios_estado_lote (lote_id, estado_anterior, estado_nuevo, motivo, automatico)$a$,
        $a$  if p_nuevo = 'liberado' and exists (select 1 from public.lotes_producidos where id = p_lote and clase = 'terminado')
     and exists (select 1 from public.calidad__requisitos(p_lote) where not cumple and not exige_motivo) then
    raise exception 'El lote no se libera: falta %.', (select string_agg(requisito, '; ') from public.calidad__requisitos(p_lote) where not cumple and not exige_motivo);
  end if;
  insert into public.cambios_estado_lote (lote_id, estado_anterior, estado_nuevo, motivo, automatico)$a$),
    -- 11 y 12. La vía anterior tampoco guarda un certificado vacío, y un resultado malo sobre un lote liberado lo devuelve a análisis.
    (11, 'public.registrar_analisis(uuid, text, jsonb)', $a$    raise exception 'Faltan valores obligatorios: %.', array_to_string(v_faltan, ', ');
  end if;$a$, $a$    raise exception 'Faltan valores obligatorios: %.', array_to_string(v_faltan, ', ');
  end if;
  if l.clase = 'terminado' and v_limpios = '{}' then raise exception 'No hay resultados que guardar: escriba al menos uno.'; end if;$a$),
    (12, 'public.registrar_analisis(uuid, text, jsonb)', $a$  elsif l.estado = 'en_produccion' then$a$, $a$  elsif l.estado = 'liberado' and cardinality(v_fuera) > 0 then
    perform public.cambiar_estado_lote(p_lote, 'en_analisis', left('Su evaluación cambió, fuera de límite: ' || array_to_string(v_fuera, ', '), 300), true);
  elsif l.estado = 'en_produccion' then$a$),
    -- 13. El certificado que ve el cliente no usa análisis que ya se corrigieron ni avances sin terminar.
    (13, 'public.seguimiento_documentos_publico(text, text)', $a$from public.analisis_lote al where al.lote_id = lp.id), '[]'::jsonb),$a$,
        $a$from public.analisis_lote al where al.lote_id = lp.id and not al.parcial and not exists (select 1 from public.analisis_lote co where co.corrige_id = al.id)), '[]'::jsonb),$a$),
    -- 14 a 17. Una sola evaluación de recepción: Báscula la toma en la entrada o la deja pendiente para Calidad. Sin ella el camión no sale como descargado.
    (14, 'public.registrar_entrada_recepcion_base(jsonb)', $a$  v_problemas jsonb;
begin$a$, $a$  v_problemas jsonb;
  v_pendiente boolean := coalesce(nullif(p_datos ->> 'evalua_calidad', '')::boolean, false);
begin$a$),
    (15, 'public.registrar_entrada_recepcion_base(jsonb)', $a$    v_decision := null;  -- un aditivo se rechaza desde su lote en cuarentena, después de analizarlo
  elsif v_decision is null then$a$, $a$    v_decision := null;  -- un aditivo se rechaza desde su lote en cuarentena, después de analizarlo
    if v_pendiente then raise exception 'Un aditivo no espera la evaluación de Calidad en la entrada: entra en cuarentena.'; end if;
  elsif v_pendiente then
    if v_pesaje <> 'camion' then raise exception 'En báscula de plataforma la muestra y la decisión se registran en la misma entrega.'; end if;
    v_decision := null; v_olor := null; v_insectos := null;
  elsif v_decision is null then$a$),
    (16, 'public.registrar_entrada_recepcion_base(jsonb)', $a$  v_muestra := public.muestra_recepcion(v_producto, p_datos);$a$,
        $a$  v_muestra := case when v_pendiente then '{"calidad": {}}'::jsonb else public.muestra_recepcion(v_producto, p_datos) end;$a$),
    (17, 'public.registrar_entrada_recepcion_base(jsonb)', $a$            where cr.producto_id = v_producto and cr.obligatorio and cr.rubro not in ('humedad', 'impurezas') loop$a$,
        $a$            where cr.producto_id = v_producto and cr.obligatorio and cr.rubro not in ('humedad', 'impurezas') and not v_pendiente loop$a$),
    (18, 'public.registrar_entrada_recepcion_base(jsonb)', $a$  returning id into v_id;
  if v_decision is not null then$a$, $a$  returning id into v_id;
  if v_pendiente then update public.recepciones_planta set evalua_calidad = true where id = v_id; end if;
  if v_decision is not null then$a$),
    (19, 'public.registrar_salida_recepcion_base(uuid, jsonb)', $a$  if r.estado in ('cerrada', 'rechazada') then return r.id; end if;$a$,
        $a$  if r.estado in ('cerrada', 'rechazada') then return r.id; end if;
  if r.evalua_calidad and r.decision is null then raise exception 'Falta la evaluación de Calidad: este camión todavía no puede descargar ni salir.'; end if;$a$)
  ) x (n, funcion, antes, despues) order by n loop
    v := replace(pg_get_functiondef(r.funcion::regprocedure), chr(13), ''); r.antes := replace(r.antes, chr(13), ''); r.despues := replace(r.despues, chr(13), '');
    if (length(v) - length(replace(v, r.antes, ''))) / length(r.antes) <> 1 then raise exception 'Calidad operativa: no se encontró una sola vez el texto % por cambiar en %. No se cambió nada.', r.n, r.funcion; end if;
    execute replace(v, r.antes, r.despues);
  end loop;
end $parche$;

-- La humedad de los productos con rojo fenol se mide en planta. Conserva su identificador: los lotes ya analizados mantienen su resultado.
create schema if not exists respaldos;
revoke all on schema respaldos from public, anon, authenticated;
create table if not exists respaldos.calidad_humedad_en_planta (parametro_id uuid primary key, movido_en timestamptz not null default now());
alter table respaldos.calidad_humedad_en_planta enable row level security;
revoke all on respaldos.calidad_humedad_en_planta from public, anon, authenticated;
with m as (
  update public.parametros_analisis p set momento = 'planta' from public.productos pr
   where pr.id = p.producto_id and pr.control_rojo_fenol and p.momento = 'laboratorio' and lower(btrim(p.nombre)) = 'humedad'
     and not exists (select 1 from public.parametros_analisis o where o.producto_id = p.producto_id and o.momento = 'planta' and lower(btrim(o.nombre)) = 'humedad')
  returning p.id)
insert into respaldos.calidad_humedad_en_planta (parametro_id) select id from m on conflict do nothing;

-- ── Control en proceso ──────────────────────────────────────────────────────────────────────────────────────────────
create function public.calidad__abrir_desviacion() returns trigger
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
begin
  if tg_table_name = 'pruebas_rojo_fenol' then
    if new.resultado in ('revisar', 'crudo') then
      insert into public.calidad_desviaciones (prueba_id, descripcion, abierta_por)
        values (new.id, 'Rojo fenol «' || case new.resultado when 'crudo' then 'Crudo' else 'Revisar' end || '»' || coalesce(' en ' || (select nombre from public.equipos_planta where id = new.equipo_id), ''), new.registrado_por);
    end if;
  elsif new.evaluacion = 'desviado' then
    insert into public.calidad_desviaciones (seleccion_id, descripcion, abierta_por)
      values (new.id, left('Selección desviada en ' || new.punto || case when cardinality(new.fuera_limite) > 0 then ': ' || array_to_string(new.fuera_limite, ', ') || ' fuera de límite' else '' end, 300), new.registrado_por);
  end if;
  -- Una muestra observada sobre un lote liberado lo devuelve a análisis («Crudo» además lo retiene).
  if new.lote_id is not null and coalesce(to_jsonb(new) ->> 'resultado', to_jsonb(new) ->> 'evaluacion') in ('revisar', 'desviado') and exists (select 1 from public.lotes_producidos where id = new.lote_id and estado = 'liberado') then
    perform public.cambiar_estado_lote(new.lote_id, 'en_analisis', 'Muestra de proceso observada después de liberado', true);
  end if;
  return null;
end $$;
create trigger pruebas_rojo_fenol_desviacion after insert on public.pruebas_rojo_fenol for each row execute function public.calidad__abrir_desviacion();
create trigger calidad_seleccion_desviacion after insert on public.calidad_seleccion for each row execute function public.calidad__abrir_desviacion();

-- Registra una prueba de proceso con su hora real. El lote es opcional: se puede vincular después.
-- Una contramuestra toma de su desviación el control, la extrusora o el punto, el turno y el lote: quien la registra no los elige.
create function public.calidad_registrar_proceso(p_datos jsonb) returns uuid
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare
  v_uid uuid := nullif(p_datos ->> 'uid', '')::uuid; v_tipo text := p_datos ->> 'tipo'; v_id uuid; t public.turnos_planta; v_linea text;
  v_equipo uuid := nullif(p_datos ->> 'equipo_id', '')::uuid; v_lote uuid := nullif(p_datos ->> 'lote_id', '')::uuid; l public.lotes_producidos;
  v_en timestamptz := nullif(p_datos ->> 'tomada_en', '')::timestamptz; v_tarde text; h record; v_corrige uuid := nullif(p_datos ->> 'corrige_id', '')::uuid;
  v_por_que text := nullif(btrim(p_datos ->> 'correccion_motivo'), ''); v_desv uuid := nullif(p_datos ->> 'desviacion_id', '')::uuid;
  v_res text := nullif(p_datos ->> 'resultado', ''); v_fotos text[]; v_valores jsonb := '{}'; v_limites jsonb := '[]'; v_fuera text[] := '{}'; p record; v_txt text; v_num numeric;
  v_plantilla uuid; o record; d record; v_eval text := nullif(p_datos ->> 'evaluacion', ''); v_turno uuid := nullif(p_datos ->> 'turno_id', '')::uuid; v_punto text := btrim(coalesce(p_datos ->> 'punto', ''));
begin
  -- El permiso exclusivo solo anota rojo fenol nuevo, en su turno y mientras dura: ni selección, ni correcciones, ni archivos.
  if not public.puede_registrar_lotes() then
    if not exists (select 1 from public.calidad_rojo_fenol_autorizados where usuario_id = auth.uid() and retirado_en is null) then raise exception 'Solo producción, almacén, logística o el administrador registran pruebas.' using errcode = '42501'; end if;
    if v_tipo is distinct from 'rojo_fenol' or v_corrige is not null or jsonb_array_length(coalesce(nullif(p_datos -> 'fotos', 'null'), '[]')) > 0 then raise exception 'Su permiso es solo para anotar pruebas de rojo fenol. Lo demás lo registra producción.' using errcode = '42501'; end if;
    if not public.calidad__rojo_en_turno(v_turno) then raise exception 'Su permiso de rojo fenol rige solo en su turno y mientras está en curso.' using errcode = '42501'; end if;
  end if;
  if v_uid is null then raise exception 'Vuelva a abrir el formulario: falta su identificador.'; end if;
  if v_tipo is null or v_tipo not in ('rojo_fenol', 'seleccion') then raise exception 'Tipo de control no válido.'; end if;
  perform pg_advisory_xact_lock(hashtext('calidad_proceso:' || v_uid::text));
  select id into v_id from public.pruebas_rojo_fenol where uid = v_uid union all select id from public.calidad_seleccion where uid = v_uid limit 1;
  if v_id is not null then return v_id; end if;
  -- Corregir una contramuestra conserva su vínculo con la desviación.
  if v_corrige is not null then
    v_desv := (select g.desviacion_id from public.calidad_seguimientos g join public.calidad_desviaciones x on x.id = g.desviacion_id where x.cerrada_en is null and v_corrige in (g.contramuestra_prueba_id, g.contramuestra_seleccion_id));
  end if;
  if v_desv is not null then
    select x.id, x.prueba_id, x.seleccion_id, x.cerrada_en, q.equipo_id, z.punto, z.limites, z.fuera_limite, coalesce(q.lote_id, z.lote_id) as lote_id, coalesce(q.turno_id, z.turno_id) as turno_id, coalesce(q.tomada_en, q.creado_en, z.tomada_en) as en into d
      from public.calidad_desviaciones x left join public.pruebas_rojo_fenol q on q.id = x.prueba_id left join public.calidad_seleccion z on z.id = x.seleccion_id where x.id = v_desv for update of x;
    if d.id is null or d.cerrada_en is not null then raise exception 'Esa desviación ya no está abierta.'; end if;
    if (d.prueba_id is not null) <> (v_tipo = 'rojo_fenol') then raise exception 'La contramuestra debe ser del mismo control que la prueba observada.'; end if;
    if d.equipo_id is not null and coalesce(v_equipo, d.equipo_id) <> d.equipo_id then raise exception 'La contramuestra debe ser de la misma extrusora que la prueba observada.'; end if;
    if d.punto is not null and v_punto <> '' and lower(v_punto) <> lower(btrim(d.punto)) then raise exception 'La contramuestra se toma en el mismo punto: %.', d.punto; end if;
    if d.turno_id is not null and coalesce(v_turno, d.turno_id) <> d.turno_id then raise exception 'La contramuestra se anota en el turno de la prueba observada, con la hora real en que se tomó.'; end if;
    if v_lote is not null and d.lote_id is null then raise exception 'La prueba observada todavía no tiene lote: registre la contramuestra sin lote y vincúlelas juntas.'; end if;
    if coalesce(v_lote, d.lote_id) is distinct from d.lote_id then raise exception 'La contramuestra debe ser del mismo lote que la prueba observada.'; end if;
    if v_en <= d.en then raise exception 'La contramuestra se toma después de la prueba observada.'; end if;
    v_equipo := coalesce(d.equipo_id, v_equipo); v_punto := coalesce(nullif(btrim(d.punto), ''), v_punto); v_turno := coalesce(d.turno_id, v_turno); v_lote := d.lote_id;
  end if;
  select * into t from public.turnos_planta where id = v_turno;
  if t.id is null or t.estado = 'cancelado' then raise exception 'Elija el turno de la muestra.'; end if;
  select codigo into v_linea from public.lineas_planta where id = t.linea_id;
  v_tarde := public.calidad__tardio(v_en, p_datos ->> 'tardio_motivo');
  select * into h from public.calidad__horario_turno(t.id);
  -- La contramuestra puede tomarse cuando el turno de la observada ya terminó.
  if v_en < h.desde or (v_en > h.hasta and v_desv is null) then raise exception 'Esa hora no corresponde al turno del %. Revise la fecha y la hora.', to_char(t.fecha, 'DD/MM/YYYY'); end if;
  if v_lote is not null then
    select * into l from public.lotes_producidos where id = v_lote for update;
    if l.id is null or not exists (select 1 from public.calidad__turnos_lote(v_lote) x where x.turno_id = t.id) then raise exception 'Ese lote no recibió producción de este turno. Déjela sin lote y vincúlela después.'; end if;
  end if;
  if v_corrige is not null and (v_por_que is null or length(v_por_que) < 5) then raise exception 'Escriba el motivo de la corrección.'; end if;

  if v_tipo = 'rojo_fenol' then
    if v_equipo is null or not exists (select 1 from public.equipos_planta e join public.etapas_planta ep on ep.id = e.etapa_id where e.id = v_equipo and e.activo and e.linea_id = t.linea_id and ep.nombre ~* 'extru') then
      raise exception 'Elija la extrusora de la que salió la muestra.';
    end if;
    if v_res is null or v_res not in ('adecuado', 'revisar', 'crudo') then raise exception 'Elija el resultado: Adecuado, Revisar o Crudo.'; end if;
    select coalesce(array_agg(x), '{}') into v_fotos from jsonb_array_elements_text(coalesce(p_datos -> 'fotos', '[]')) x;
    if cardinality(v_fotos) > 4 then raise exception 'Máximo 4 fotos por prueba.'; end if;
    if cardinality(v_fotos) > 0 and (v_lote is null or not public.rutas_calidad_validas(v_lote, v_fotos)) then raise exception 'Las fotos se adjuntan cuando la muestra ya tiene lote.'; end if;
    if v_corrige is not null then
      select * into o from public.pruebas_rojo_fenol where id = v_corrige for update;
      if o.id is null or o.turno_id is distinct from t.id or o.equipo_id is distinct from v_equipo then raise exception 'La corrección debe ser del mismo turno y de la misma extrusora.'; end if;
      if exists (select 1 from public.pruebas_rojo_fenol where corrige_id = v_corrige) then raise exception 'Esa prueba ya se corrigió: corrija la versión más reciente.'; end if;
      if v_lote is not null and v_lote is distinct from o.lote_id then raise exception 'La corrección queda en el lote de la muestra original. Si no tiene lote, vincúlela después.'; end if;
      v_lote := o.lote_id;
    end if;
    -- Una muestra anotada tarde no borra que el control faltó: primero queda escrito lo que faltaba.
    if v_tarde is not null then perform public.calidad__anotar_faltantes(t.id, false); end if;
    insert into public.pruebas_rojo_fenol (uid, lote_id, turno_id, equipo_id, tomada_en, tardio_motivo, resultado, temperatura_c, humedad_pct, aspecto, fotos, nota, corrige_id, correccion_motivo)
      values (v_uid, v_lote, t.id, v_equipo, v_en, v_tarde, v_res, nullif(p_datos ->> 'temperatura_c', '')::numeric, nullif(p_datos ->> 'humedad_pct', '')::numeric,
              nullif(btrim(p_datos ->> 'aspecto'), ''), v_fotos, nullif(btrim(p_datos ->> 'nota'), ''), v_corrige, case when v_corrige is not null then v_por_que end)
      returning id into v_id;
    if v_tarde is not null then perform public.calidad__anotar_faltantes(t.id, false); end if;
    if v_res = 'crudo' and v_lote is not null then perform public.cambiar_estado_lote(v_lote, 'retenido', 'Rojo fenol «Crudo»', true); end if;
  else
    if length(v_punto) < 2 then raise exception 'Escriba el punto de muestreo.'; end if;
    if v_eval is null or v_eval not in ('conforme', 'desviado') then raise exception 'Indique si la selección está conforme o desviada.'; end if;
    v_plantilla := public.producto_plantilla(coalesce(l.producto_id, nullif(p_datos ->> 'producto_id', '')::uuid));
    if v_plantilla is null or not exists (select 1 from public.productos where id = v_plantilla and control_fisico) then raise exception 'Elija el producto: su plantilla debe llevar control físico.'; end if;
    for p in select * from public.parametros_analisis where producto_id = v_plantilla and activo and momento = 'planta' and tipo = 'numero' and clase_tamano is null order by orden, nombre loop
      v_txt := nullif(btrim(p_datos -> 'valores' ->> p.id::text), ''); continue when v_txt is null;
      begin v_num := replace(v_txt, ',', '.')::numeric; exception when others then raise exception 'El valor de «%» no es un número.', p.nombre; end;
      if v_num < 0 or (p.unidad = '%' and v_num > 100) then raise exception 'El valor de «%» no es posible.', p.nombre; end if;
      v_valores := v_valores || jsonb_build_object(p.id::text, v_num);
      v_limites := v_limites || jsonb_build_object('id', p.id, 'nombre', p.nombre, 'unidad', p.unidad, 'minimo', p.minimo, 'maximo', p.maximo);
      if v_num < p.minimo or v_num > p.maximo then v_fuera := v_fuera || p.nombre; end if;
    end loop;
    if v_valores = '{}' then raise exception 'Escriba al menos un valor medido.'; end if;
    -- La contramuestra vuelve a medir lo que salió observado.
    if v_desv is not null then
      select string_agg(x ->> 'nombre', ', ') into v_txt from jsonb_array_elements(d.limites) x where (cardinality(d.fuera_limite) = 0 or x ->> 'nombre' = any (d.fuera_limite)) and not v_valores ? (x ->> 'id');
      if v_txt is not null then raise exception 'La contramuestra debe volver a medir: %.', v_txt; end if;
    end if;
    if cardinality(v_fuera) > 0 and v_eval = 'conforme' then raise exception 'Está fuera de límite: %. Márquela como desviada.', array_to_string(v_fuera, ', '); end if;
    if v_corrige is not null then
      select * into o from public.calidad_seleccion where id = v_corrige for update;
      if o.id is null or o.turno_id <> t.id then raise exception 'La corrección debe ser del mismo turno.'; end if;
      if exists (select 1 from public.calidad_seleccion where corrige_id = v_corrige) then raise exception 'Ese control ya se corrigió: corrija la versión más reciente.'; end if;
      if v_lote is not null and v_lote is distinct from o.lote_id then raise exception 'La corrección queda en el lote de la muestra original. Si no tiene lote, vincúlela después.'; end if;
      v_lote := o.lote_id;
    end if;
    insert into public.calidad_seleccion (uid, turno_id, lote_id, tomada_en, tardio_motivo, punto, valores, limites, fuera_limite, evaluacion, nota, corrige_id, correccion_motivo)
      values (v_uid, t.id, v_lote, v_en, v_tarde, v_punto, v_valores, v_limites, v_fuera, v_eval, nullif(btrim(p_datos ->> 'nota'), ''), v_corrige, case when v_corrige is not null then v_por_que end)
      returning id into v_id;
  end if;

  -- Contramuestra: queda unida a la desviación, que sigue abierta hasta que Calidad la cierre.
  if v_desv is not null then
    insert into public.calidad_seguimientos (desviacion_id, contramuestra_prueba_id, contramuestra_seleccion_id)
      values (v_desv, case when v_tipo = 'rojo_fenol' then v_id end, case when v_tipo = 'seleccion' then v_id end);
  end if;
  return v_id;
end $$;

-- Vincula al lote las muestras de sus turnos que se registraron antes de que existiera.
-- Una muestra va siempre con sus correcciones y con su prueba observada o sus contramuestras: no se reparten en lotes distintos.
create function public.calidad_vincular_muestras(p_lote uuid, p_muestras uuid[]) returns integer
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare v_n integer; v_m integer; v_crudo boolean; v_observada boolean; v_todas uuid[] := p_muestras; v_antes integer; v_estado text;
begin
  if not public.puede_registrar_lotes() then raise exception 'Solo producción, almacén, logística o el administrador vinculan muestras.' using errcode = '42501'; end if;
  select estado into v_estado from public.lotes_producidos where id = p_lote for update;
  if not found then raise exception 'No existe ese lote.'; end if;
  loop
    v_antes := cardinality(v_todas);
    select array_agg(distinct x) into v_todas from (
      select unnest(v_todas) union select id from public.pruebas_rojo_fenol where corrige_id = any (v_todas) union select corrige_id from public.pruebas_rojo_fenol where id = any (v_todas)
      union select id from public.calidad_seleccion where corrige_id = any (v_todas) union select corrige_id from public.calidad_seleccion where id = any (v_todas)
      union select unnest(array[d.prueba_id, d.seleccion_id, g.contramuestra_prueba_id, g.contramuestra_seleccion_id]) from public.calidad_desviaciones d join public.calidad_seguimientos g on g.desviacion_id = d.id
             where d.prueba_id = any (v_todas) or d.seleccion_id = any (v_todas) or g.contramuestra_prueba_id = any (v_todas) or g.contramuestra_seleccion_id = any (v_todas)) q (x) where x is not null;
    exit when cardinality(v_todas) = v_antes;
  end loop;
  if exists (select 1 from public.pruebas_rojo_fenol where id = any (v_todas) and lote_id <> p_lote) or exists (select 1 from public.calidad_seleccion where id = any (v_todas) and lote_id <> p_lote) then
    raise exception 'Esa muestra, su observada o su contramuestra ya están en otro lote.';
  end if;
  with x as (update public.pruebas_rojo_fenol set lote_id = p_lote where id = any (v_todas) and lote_id is null and turno_id in (select turno_id from public.calidad__turnos_lote(p_lote)) returning id, resultado)
    select count(*), coalesce(bool_or(resultado = 'crudo'), false), coalesce(bool_or(resultado = 'revisar'), false) into v_n, v_crudo, v_observada from x;
  with x as (update public.calidad_seleccion set lote_id = p_lote where id = any (v_todas) and lote_id is null and turno_id in (select turno_id from public.calidad__turnos_lote(p_lote)) returning evaluacion)
    select count(*), v_observada or coalesce(bool_or(evaluacion = 'desviado'), false) into v_m, v_observada from x;
  if v_n + v_m = 0 then raise exception 'Ninguna de esas muestras es de un turno de este lote.'; end if;
  if v_crudo and public.rojo_fenol_pendiente(p_lote) then perform public.cambiar_estado_lote(p_lote, 'retenido', 'Rojo fenol «Crudo»', true);
  elsif v_observada and v_estado = 'liberado' then perform public.cambiar_estado_lote(p_lote, 'en_analisis', 'Se vinculó una muestra de proceso observada', true); end if;
  return v_n + v_m;
end $$;

create function public.calidad_seguir_desviacion(p_id uuid, p_datos jsonb) returns uuid
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare d record; v_id uuid; v_ev text[]; v_sin text := nullif(btrim(p_datos ->> 'sin_evidencia'), '');
begin
  if not public.puede_registrar_lotes() then raise exception 'Solo producción, almacén, logística o el administrador registran el seguimiento.' using errcode = '42501'; end if;
  select x.*, coalesce(p.lote_id, s.lote_id) as lote_id into d from public.calidad_desviaciones x left join public.pruebas_rojo_fenol p on p.id = x.prueba_id left join public.calidad_seleccion s on s.id = x.seleccion_id where x.id = p_id for update of x;
  if d.id is null then raise exception 'No existe esa desviación.'; end if;
  if d.cerrada_en is not null then raise exception 'Calidad ya cerró esa desviación.'; end if;
  if length(btrim(coalesce(p_datos ->> 'avisado_a', ''))) < 2 then raise exception 'Escriba a quién se avisó.'; end if;
  if length(btrim(coalesce(p_datos ->> 'accion', ''))) < 5 then raise exception 'Escriba la acción tomada.'; end if;
  select coalesce(array_agg(x), '{}') into v_ev from jsonb_array_elements_text(coalesce(p_datos -> 'evidencias', '[]')) x;
  if cardinality(v_ev) > 0 and (d.lote_id is null or not public.rutas_calidad_validas(d.lote_id, v_ev)) then raise exception 'La evidencia no corresponde al lote de la muestra.'; end if;
  if cardinality(v_ev) = 0 and (v_sin is null or length(v_sin) < 5) then raise exception 'Adjunte la evidencia o escriba por qué no la hay.'; end if;
  insert into public.calidad_seguimientos (desviacion_id, avisado_a, accion, evidencias, sin_evidencia)
    values (p_id, btrim(p_datos ->> 'avisado_a'), btrim(p_datos ->> 'accion'), v_ev, case when cardinality(v_ev) = 0 then v_sin end) returning id into v_id;
  return v_id;
end $$;

-- Contramuestras que faltan para dar por corregida una desviación: la última de cada extrusora afectada debe ser conforme y del mismo lote.
create function public.calidad__falta_contramuestra(p_id uuid) returns text
language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare d record; v_falta text;
begin
  select x.id, x.prueba_id, coalesce(p.lote_id, s.lote_id) as lote_id, p.equipo_id, coalesce(p.tomada_en, p.creado_en, s.tomada_en) as en into d
    from public.calidad_desviaciones x left join public.pruebas_rojo_fenol p on p.id = x.prueba_id left join public.calidad_seleccion s on s.id = x.seleccion_id where x.id = p_id;
  if d.prueba_id is null then
    if coalesce((select s.evaluacion = 'conforme' from public.calidad_seguimientos g join public.calidad_seleccion s on s.id = g.contramuestra_seleccion_id
         where g.desviacion_id = p_id and s.lote_id = d.lote_id and s.tomada_en > d.en and not exists (select 1 from public.calidad_seleccion c where c.corrige_id = s.id) order by s.tomada_en desc, s.creado_en desc limit 1), false) then return null; end if;
    return 'del mismo punto y lote';
  end if;
  -- Una prueba de la vía anterior no dice de qué extrusora salió: se comprueba cada una de las que trabajaron para el lote.
  select string_agg(e.nombre, ', ' order by e.nombre) into v_falta from (
    select q.id, q.nombre from public.equipos_planta q where q.id = d.equipo_id
    union select y.equipo_id, y.nombre from public.calidad__turnos_lote(d.lote_id) x cross join lateral public.calidad__extrusoras(x.turno_id) y where d.equipo_id is null) e
   where not coalesce((select p.resultado = 'adecuado' from public.calidad_seguimientos g join public.pruebas_rojo_fenol p on p.id = g.contramuestra_prueba_id
          where g.desviacion_id = p_id and p.equipo_id = e.id and p.lote_id = d.lote_id and p.tomada_en > d.en and not exists (select 1 from public.pruebas_rojo_fenol c where c.corrige_id = p.id) order by p.tomada_en desc, p.creado_en desc limit 1), false);
  if v_falta is null and not exists (select 1 from public.calidad_seguimientos g join public.pruebas_rojo_fenol p on p.id = g.contramuestra_prueba_id where g.desviacion_id = p_id and p.resultado = 'adecuado' and p.lote_id = d.lote_id) then v_falta := 'la extrusora afectada'; end if;
  return v_falta;
end $$;

-- Cierra la desviación una persona autorizada para Calidad que no haya tomado la muestra ni trabajado en el lote.
create function public.calidad_cerrar_desviacion(p_id uuid, p_resolucion text, p_motivo text) returns void
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare d record; v_motivo text := nullif(btrim(coalesce(p_motivo, '')), ''); v_txt text;
begin
  if not public.autoriza_calidad() then raise exception 'La desviación la cierra una persona autorizada para Calidad.' using errcode = '42501'; end if;
  select x.*, coalesce(p.lote_id, s.lote_id) as lote_id, coalesce(p.turno_id, s.turno_id) as turno_id, coalesce(p.registrado_por, s.registrado_por) as tomo into d
    from public.calidad_desviaciones x left join public.pruebas_rojo_fenol p on p.id = x.prueba_id left join public.calidad_seleccion s on s.id = x.seleccion_id where x.id = p_id for update of x;
  if d.id is null then raise exception 'No existe esa desviación.'; end if;
  if d.cerrada_en is not null then raise exception 'Esa desviación ya está cerrada.'; end if;
  if d.tomo = auth.uid() then raise exception 'Usted registró esa muestra: la cierra otra persona autorizada para Calidad.' using errcode = '42501'; end if;
  if p_resolucion is null or p_resolucion not in ('corregida', 'retenida', 'descartada') then raise exception 'Elija cómo se cierra la desviación.'; end if;
  if v_motivo is null or length(v_motivo) < 5 then raise exception 'Escriba el fundamento del cierre.'; end if;
  if d.lote_id is null then
    -- Sin lote no se sabe qué producto quedó afectado: si el turno ya tiene lotes, primero se vincula.
    select string_agg(l.codigo, ', ' order by l.codigo) into v_txt from public.lotes_producidos l where l.clase = 'terminado' and l.creado_en >= (select abierto_en from public.turnos_planta where id = d.turno_id) - interval '3 days'
       and exists (select 1 from public.calidad__turnos_lote(l.id) x where x.turno_id = d.turno_id);
    if v_txt is not null then raise exception 'Vincule primero la muestra observada a su lote (%).', v_txt; end if;
    if p_resolucion <> 'descartada' then raise exception 'La muestra todavía no tiene lote: se cierra así cuando se vincule al lote afectado.'; end if;
  else
    perform public.calidad__exigir_ajeno(d.lote_id, 'dictaminar');
  end if;
  if p_resolucion = 'corregida' then
    if not exists (select 1 from public.calidad_seguimientos where desviacion_id = p_id and accion is not null) then raise exception 'Falta anotar a quién se avisó y qué se hizo.'; end if;
    v_txt := public.calidad__falta_contramuestra(p_id);
    if v_txt is not null then raise exception 'Falta una contramuestra conforme vinculada a esta desviación: %.', v_txt; end if;
  elsif p_resolucion = 'retenida' and not exists (select 1 from public.lotes_producidos where id = d.lote_id and estado in ('retenido', 'rechazado', 'en_reproceso')) then
    raise exception 'El lote no está retenido: reténgalo antes de cerrar así la desviación.';
  end if;
  update public.calidad_desviaciones set resolucion = p_resolucion, resolucion_motivo = left(v_motivo, 300), cerrada_por = auth.uid(), cerrada_en = now() where id = p_id;
end $$;

-- Calidad revisa, con una sola nota, los controles que faltaron en los turnos de un lote. Lo que faltó queda escrito.
create function public.calidad_revisar_faltantes(p_lote uuid, p_nota text) returns integer
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare v_nota text := nullif(btrim(coalesce(p_nota, '')), ''); v_n integer; t record;
begin
  if not public.autoriza_calidad() then raise exception 'Los controles omitidos los revisa una persona autorizada para Calidad.' using errcode = '42501'; end if;
  perform 1 from public.lotes_producidos where id = p_lote for update;
  if not found then raise exception 'No existe ese lote.'; end if;
  perform public.calidad__exigir_ajeno(p_lote, 'dictaminar');
  if v_nota is null or length(v_nota) < 5 then raise exception 'Escriba qué se verificó de los controles que faltaron.'; end if;
  for t in select turno_id from public.calidad__turnos_lote(p_lote) order by 1 loop perform public.calidad__anotar_faltantes(t.turno_id, true); end loop;
  update public.calidad_faltantes set revisado_por = auth.uid(), revisado_en = now(), nota = left(v_nota, 300)
   where revisado_en is null and id in (select f.id from public.calidad__faltantes_lote(p_lote) f);
  get diagnostics v_n = row_count;
  if v_n = 0 then raise exception 'No hay controles omitidos por revisar en este lote.'; end if;
  return v_n;
end $$;

-- Estado del control de cada equipo en los turnos en curso y en los recientes que piden revisión.
create function public.calidad_proceso_estado() returns jsonb
language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
begin
  if not public.lee_planta() then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  return jsonb_build_object('autorizado', public.autoriza_calidad(), 'tolerancia', (select valor from public.controles_produccion where clave = 'calidad_operativa'), 'turnos', coalesce((
    with t as (
      select t.*, l.codigo as linea, l.nombre as linea_nombre, tp.nombre as turno, j.nombre as jefe from public.turnos_planta t join public.lineas_planta l on l.id = t.linea_id
        join public.turnos_plantilla tp on tp.id = t.turno_id left join public.jefes_turno j on j.id = t.jefe_apertura_id
       where t.estado = 'abierto' or (t.estado in ('cerrado', 'aprobado') and t.fecha >= public.erp__hoy() - 2)
    ), inter as (
      select public.calidad__intervalo() as min
    ), e as (
      select t.id as turno_id, x.equipo_id as id, x.nombre, m.arranque, m.sin_trabajo, u.tomada_en as ultima, u.resultado,
             (select jsonb_build_object('id', d.id, 'lote', case when l.id is not null then jsonb_build_object('id', l.id, 'codigo', l.codigo) end) from public.calidad_desviaciones d join public.pruebas_rojo_fenol p on p.id = d.prueba_id left join public.lotes_producidos l on l.id = p.lote_id where p.turno_id = t.id and p.equipo_id = x.equipo_id and d.cerrada_en is null order by d.abierta_en desc limit 1) as desviacion,
             m.arranque is not null and not m.marcha @> (m.hasta - interval '1 microsecond') and m.hasta > m.arranque as parado,
             -- Minutos de marcha desde la última prueba (o el arranque), sin contar paradas.
             m.hasta - make_interval(secs => 60 * public.calidad__minutos_marcha(m.marcha, greatest(m.arranque, u.tomada_en), m.hasta)::float8) as cuenta_desde,
             (select coalesce(sum(f.omitidos), 0) from public.calidad__faltantes_turno(t.id) f where f.equipo_id = x.equipo_id and f.tipo = 'omitido') as omitidos
        from t cross join lateral public.calidad__extrusoras(t.id) x cross join lateral public.calidad__marcha(t.id, x.equipo_id) m
        left join lateral (select p.tomada_en, p.resultado from public.pruebas_rojo_fenol p where p.turno_id = t.id and p.equipo_id = x.equipo_id
                            and not exists (select 1 from public.pruebas_rojo_fenol c where c.corrige_id = p.id) order by p.tomada_en desc limit 1) u on true
    )
    select jsonb_agg(jsonb_build_object('id', t.id, 'fecha', t.fecha, 'turno', t.turno, 'linea', t.linea, 'linea_nombre', t.linea_nombre, 'estado', t.estado, 'jefe', t.jefe,
      'desde', h.desde, 'hasta', h.hasta, 'intervalo', inter.min, 'registra_rojo', public.puede_registrar_lotes() or public.calidad__rojo_en_turno(t.id),
      'lotes', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'codigo', l.codigo, 'estado', l.estado, 'producto_id', l.producto_id) order by l.codigo), '[]') from public.lotes_producidos l
                 where l.clase = 'terminado' and exists (select 1 from public.calidad__turnos_lote(l.id) x where x.turno_id = t.id) and l.fecha_produccion >= t.fecha - 3),
      'equipos', (select coalesce(jsonb_agg(jsonb_build_object('id', e.id, 'nombre', e.nombre, 'arranque', e.arranque, 'parado', coalesce(e.parado, false), 'ultima', e.ultima, 'resultado', e.resultado,
                   'cuenta_desde', e.cuenta_desde, 'omitidos', e.omitidos, 'sin_trabajo', e.sin_trabajo, 'desviacion', e.desviacion) order by e.nombre), '[]') from e where e.turno_id = t.id)) order by (t.estado = 'abierto') desc, t.fecha desc, t.hora_inicio desc)
      from t cross join inter cross join lateral public.calidad__horario_turno(t.id) h), '[]'));
end $$;

-- ── Producto terminado ──────────────────────────────────────────────────────────────────────────────────────────────
-- Evaluación del lote: se puede guardar por partes; cada guardado es una versión con todos los valores conocidos.
create function public.calidad_evaluar_lote(p_lote uuid, p_datos jsonb) returns uuid
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare
  l public.lotes_producidos; pr public.productos; o public.analisis_lote; p record; v_id uuid; v_uid uuid := nullif(p_datos ->> 'uid', '')::uuid;
  v_tipo text := p_datos ->> 'tipo'; v_etapa text := nullif(p_datos ->> 'etapa', ''); v_en timestamptz := nullif(p_datos ->> 'tomada_en', '')::timestamptz; v_tarde text;
  v_parcial boolean := coalesce((p_datos ->> 'parcial')::boolean, false); v_corrige uuid := nullif(p_datos ->> 'corrige_id', '')::uuid; v_por_que text := nullif(btrim(p_datos ->> 'correccion_motivo'), '');
  v_archivos text[]; v_valores jsonb := '{}'; v_limites jsonb := '[]'; v_fuera text[] := '{}'; v_rechazo text[] := '{}'; v_faltan text[] := '{}'; v_txt text; v_num numeric; v_bool boolean;
  v_cubre boolean := nullif(p_datos ->> 'cubre_lote', '')::boolean; v_nota text := nullif(btrim(p_datos ->> 'cobertura_nota'), '');
  v_lab text := nullif(btrim(p_datos ->> 'laboratorio'), ''); v_informe text := nullif(btrim(p_datos ->> 'numero_informe'), '');
begin
  if not public.puede_registrar_lotes() then raise exception 'Solo producción, almacén, logística o el administrador registran análisis.' using errcode = '42501'; end if;
  if v_uid is null then raise exception 'Vuelva a abrir el formulario: falta su identificador.'; end if;
  select * into l from public.lotes_producidos where id = p_lote for update;
  if l.id is null or l.clase <> 'terminado' then raise exception 'Elija un lote de producto terminado.'; end if;
  select id into v_id from public.analisis_lote where uid = v_uid;
  if v_id is not null then return v_id; end if;
  if l.estado in ('rechazado', 'en_reproceso') then raise exception 'El lote está %: ábralo desde su ficha.', case l.estado when 'rechazado' then 'rechazado' else 'en reproceso' end; end if;
  if v_tipo is null or v_tipo not in ('planta', 'laboratorio') then raise exception 'Tipo de análisis no válido.'; end if;
  select * into pr from public.productos where id = public.producto_plantilla(l.producto_id);
  if v_tipo = 'laboratorio' and pr.muestreo_tres_etapas then
    if v_etapa is null or v_etapa not in ('inicio', 'medio', 'final') then raise exception 'Elija la etapa de la muestra: inicio, medio o final.'; end if;
  else v_etapa := null; end if;
  v_tarde := public.calidad__tardio(v_en, p_datos ->> 'tardio_motivo');
  -- Dos personas a la vez: quien guarda debe haber visto la última versión.
  select * into o from public.analisis_lote a where a.lote_id = p_lote and a.tipo = v_tipo and a.etapa is not distinct from v_etapa and not exists (select 1 from public.analisis_lote c where c.corrige_id = a.id) order by a.creado_en desc limit 1;
  if v_corrige is not null and v_corrige is distinct from o.id then raise exception 'Otra persona guardó una versión más reciente. Vuelva a abrir el lote antes de guardar.'; end if;
  if v_corrige is null and o.parcial then raise exception 'Otra persona dejó un avance de esta evaluación. Vuelva a abrir el lote para continuarlo.'; end if;
  if v_corrige is not null and not o.parcial and (v_por_que is null or length(v_por_que) < 5) then raise exception 'Escriba el motivo de la corrección.'; end if;
  if v_cubre is distinct from true and not v_parcial and v_cubre is null then raise exception 'Indique si la muestra representa todo el lote.'; end if;
  if v_cubre is false and (v_nota is null or length(v_nota) < 5) then raise exception 'Escriba qué parte del lote cubre la muestra.'; end if;
  if v_cubre and p_datos ->> 'version_lote' is distinct from public.calidad__version_lote(p_lote) then raise exception 'El lote recibió producción mientras llenaba la evaluación. Vuelva a abrirlo y confirme la muestra.'; end if;
  select coalesce(array_agg(x), '{}') into v_archivos from jsonb_array_elements_text(coalesce(p_datos -> 'archivos', '[]')) x;
  if cardinality(v_archivos) > 10 then raise exception 'Máximo 10 archivos.'; end if;
  if cardinality(v_archivos) > 0 and not public.rutas_calidad_validas(p_lote, v_archivos) then raise exception 'Los archivos no corresponden a este lote.'; end if;

  for p in select * from public.parametros_analisis where producto_id = pr.id and momento = v_tipo and activo order by orden, nombre loop
    v_limites := v_limites || jsonb_build_object('id', p.id, 'nombre', p.nombre, 'unidad', p.unidad, 'minimo', p.minimo, 'maximo', p.maximo, 'aceptado', p.aceptado, 'obligatorio', p.obligatorio, 'retiene', p.retiene, 'referencia', p.referencia);
    v_txt := nullif(btrim(p_datos -> 'valores' ->> p.id::text), '');
    -- En tres etapas, cada informe trae las aflatoxinas de la suya; lo demás se exige al liberar, venga en el que venga.
    if v_txt is null then if p.obligatorio and (v_etapa is null or p.nombre ~* 'aflatoxina') then v_faltan := v_faltan || p.nombre; end if; continue; end if;
    if p.tipo = 'numero' then
      begin v_num := replace(v_txt, ',', '.')::numeric; exception when others then raise exception 'El valor de «%» no es un número.', p.nombre; end;
      if v_num < 0 or (p.unidad = '%' and v_num > 100) then raise exception 'El valor de «%» no es posible.', p.nombre; end if;
      v_valores := v_valores || jsonb_build_object(p.id::text, v_num);
      v_bool := v_num < p.minimo or v_num > p.maximo;
    else
      if v_txt not in ('true', 'false') then raise exception 'Responda Sí o No en «%».', p.nombre; end if;
      v_valores := v_valores || jsonb_build_object(p.id::text, v_txt::boolean);
      v_bool := v_txt::boolean <> p.aceptado;
    end if;
    if v_bool then v_fuera := v_fuera || p.nombre; if p.retiene then v_rechazo := v_rechazo || p.nombre; end if; end if;
  end loop;
  if v_valores = '{}' then raise exception 'No hay resultados que guardar: escriba al menos uno.'; end if;
  if not v_parcial then
    if cardinality(v_faltan) > 0 then raise exception 'Faltan valores obligatorios: %. Puede guardar un avance.', array_to_string(v_faltan, ', '); end if;
    if v_tipo = 'laboratorio' and (v_lab is null or v_informe is null or cardinality(v_archivos) = 0) then raise exception 'El informe externo necesita laboratorio, número y archivo de respaldo. Puede guardar un avance.'; end if;
  end if;
  insert into public.analisis_lote (uid, lote_id, tipo, etapa, laboratorio, numero_informe, fecha_muestra, tomada_en, tardio_motivo, parcial, cubre_lote, cobertura_nota, version_lote, kg_cubiertos,
      valores, limites, fuera_limite, fuera_rechazo, archivos, nota, corrige_id, correccion_motivo, creado_en)
    values (v_uid, p_lote, v_tipo, v_etapa, v_lab, v_informe, (v_en at time zone 'America/La_Paz')::date, v_en, v_tarde, v_parcial, v_cubre, v_nota,
      case when v_cubre then public.calidad__version_lote(p_lote) end, case when v_cubre then l.kg_producidos end,
      v_valores, v_limites, v_fuera, v_rechazo, v_archivos, nullif(btrim(p_datos ->> 'nota'), ''), v_corrige, case when v_corrige is not null and not o.parcial then v_por_que end, clock_timestamp())
    returning id into v_id;
  -- Un valor de rechazo retiene. Corregir o empeorar lo que respaldaba una liberación obliga a dictaminar otra vez.
  if cardinality(v_rechazo) > 0 then
    perform public.cambiar_estado_lote(p_lote, 'retenido', left('Fuera de límite (rechazo): ' || array_to_string(v_rechazo, ', '), 300), true);
  elsif l.estado = 'liberado' and (v_corrige is not null or cardinality(v_fuera) > 0 or v_cubre is false) then
    perform public.cambiar_estado_lote(p_lote, 'en_analisis', left('Su evaluación cambió: ' || coalesce(v_por_que, 'nuevo resultado'), 300), true);
  elsif l.estado = 'en_produccion' then
    perform public.cambiar_estado_lote(p_lote, 'en_analisis', case v_tipo when 'laboratorio' then 'Informe de laboratorio cargado' else 'Control en planta cargado' end, true);
  end if;
  return v_id;
end $$;

-- Libera o retiene desde el módulo: la persona decide sobre la versión del lote que tiene a la vista.
create function public.calidad_dictaminar(p_lote uuid, p_decision text, p_motivo text, p_version text) returns void
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare l public.lotes_producidos;
begin
  if not public.puede_registrar_lotes() then raise exception 'Solo producción, almacén, logística o el administrador liberan o retienen lotes.' using errcode = '42501'; end if;
  select * into l from public.lotes_producidos where id = p_lote for update;
  if l.id is null then raise exception 'No existe ese lote.'; end if;
  if p_decision = 'liberar' then
    if p_version is distinct from public.calidad__version_lote(p_lote) then raise exception 'El lote recibió producción después de abrir esta pantalla: la muestra ya no lo cubre. Vuelva a abrirlo.'; end if;
    if l.presentacion <> 'granel' and nullif(btrim(coalesce(l.nave, '')), '') is null then raise exception 'Falta la ubicación del lote: la registra Almacenes. El lote sigue sin liberar.'; end if;
  end if;
  perform public.decidir_lote(p_lote, p_decision, p_motivo, null);
end $$;

-- Todo lo que el analista necesita de un lote, en una sola lectura.
create function public.calidad_lote_ficha(p_lote uuid) returns jsonb
language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare l public.lotes_producidos;
begin
  if not public.es_personal() then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  select * into l from public.lotes_producidos where id = p_lote;
  if l.id is null then return null; end if;
  return jsonb_build_object('version', public.calidad__version_lote(p_lote), 'externo', public.calidad__exige_externo(p_lote),
    'impedido', public.calidad__impedido(p_lote, auth.uid()), 'activo', public.control_activo('calidad_operativa'), 'autorizado', public.autoriza_calidad(),
    'hay_autorizados', exists (select 1 from public.calidad_autorizados a join public.usuarios u on u.id = a.usuario_id and u.activo where a.retirado_en is null),
    'abiertas', public.calidad__desviaciones_abiertas(p_lote), 'planta', public.calidad__exige_planta(p_lote),
    'faltantes', (select coalesce(jsonb_agg(to_jsonb(f) order by f.fecha, f.equipo, f.desde), '[]') from public.calidad__faltantes_lote(p_lote) f),
    'evaluacion', (select coalesce(jsonb_agg(to_jsonb(e)), '[]') from public.calidad__evaluacion(p_lote) e),
    'origenes', (select coalesce(jsonb_agg(jsonb_build_object('id', o.id, 'codigo', o.codigo, 'estado', o.estado) order by o.codigo), '[]') from public.lotes_producidos o where o.id = any (public.origenes_silo_ids(p_lote))),
    'turnos', (select coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'fecha', t.fecha, 'turno', tp.nombre, 'linea', li.nombre,
                 'silos', (select coalesce(jsonb_agg(distinct s.codigo), '[]') from public.eventos_turno e join public.silos s on s.id = e.silo_id where e.turno_id = t.id and e.lote_id = p_lote and e.tipo = 'llenado' and e.anulado_en is null)) order by t.fecha, t.hora_inicio), '[]')
                 from public.calidad__turnos_lote(p_lote) x join public.turnos_planta t on t.id = x.turno_id join public.turnos_plantilla tp on tp.id = t.turno_id join public.lineas_planta li on li.id = t.linea_id));
end $$;

-- ── Recepción ───────────────────────────────────────────────────────────────────────────────────────────────────────
-- Calidad evalúa el camión que ya pesó la entrada, sobre el mismo registro de Báscula: ni pesos ni silo se tocan.
create function public.calidad_evaluar_recepcion(p_id uuid, p_datos jsonb) returns uuid
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare
  r public.recepciones_planta; n public.recepciones_planta; m jsonb; v_id uuid; v_uid uuid := nullif(p_datos ->> 'uid', '')::uuid; v_antes jsonb; v_despues jsonb;
  v_en timestamptz := nullif(p_datos ->> 'tomada_en', '')::timestamptz; v_tarde text; v_cambio text := nullif(btrim(p_datos ->> 'cambio_motivo'), ''); v_motivo text := nullif(btrim(p_datos ->> 'motivo'), '');
  v_dec text := case p_datos ->> 'decision' when 'aceptar' then 'aceptada' when 'condicion' then 'condicion' when 'rechazar' then 'rechazada' end; v_problemas jsonb; c text;
  v_columnas constant text[] := array['humedad_pct', 'impurezas_pct', 'danado_pct', 'inmaduro_pct', 'partido_pct', 'calor_pct', 'otros_colores_pct', 'enfermedades_pct', 'calidad', 'olor', 'insectos_vivos'];
begin
  if not public.puede_registrar_recepcion() then raise exception 'Solo producción, almacén o el administrador evalúan recepciones.' using errcode = '42501'; end if;
  if v_uid is null then raise exception 'Vuelva a abrir el formulario: falta su identificador.'; end if;
  select * into r from public.recepciones_planta where id = p_id for update;
  if r.id is null then raise exception 'La recepción ya no existe.'; end if;
  select id into v_id from public.calidad_recepciones where uid = v_uid;
  if v_id is not null then return v_id; end if;
  if r.anulada_en is not null or r.estado <> 'en_planta' or r.tipo <> 'materia_prima' then raise exception 'Solo se evalúa materia prima de un camión que sigue en planta.'; end if;
  if r.decision is null and not r.evalua_calidad then raise exception 'Este camión entró sin decisión: se decide al pesar la salida.'; end if;
  if coalesce(p_datos ->> 'olor', '') not in ('normal', 'moho', 'otro') then raise exception 'Responda cómo es el olor de la muestra.'; end if;
  if coalesce(p_datos ->> 'insectos_vivos', '') not in ('true', 'false') then raise exception 'Responda si hay insectos vivos.'; end if;
  if v_dec is null then raise exception 'Elija qué hacer con el camión: aceptar, aceptar con condición o rechazar.'; end if;
  if v_dec <> 'aceptada' and (v_motivo is null or length(v_motivo) < 5) then raise exception 'Escriba el motivo de la decisión.'; end if;
  v_tarde := public.calidad__tardio(v_en, p_datos ->> 'tardio_motivo');
  m := public.muestra_recepcion(r.producto_id, p_datos);
  select jsonb_object_agg(k, to_jsonb(r) -> k) into v_antes from unnest(v_columnas) k;
  v_antes := v_antes || jsonb_build_object('decision', r.decision);
  update public.recepciones_planta set humedad_pct = (m ->> 'humedad')::numeric, impurezas_pct = (m ->> 'impurezas')::numeric, danado_pct = (m ->> 'danado')::numeric, inmaduro_pct = (m ->> 'inmaduro')::numeric,
    partido_pct = (m ->> 'partido')::numeric, calor_pct = (m ->> 'calor')::numeric, otros_colores_pct = (m ->> 'otros_colores')::numeric, enfermedades_pct = (m ->> 'enfermedades')::numeric,
    calidad = m -> 'calidad', olor = p_datos ->> 'olor', insectos_vivos = (p_datos ->> 'insectos_vivos')::boolean where id = p_id returning * into n;
  select jsonb_object_agg(k, to_jsonb(n) -> k) into v_despues from unnest(v_columnas) k;
  v_despues := v_despues || jsonb_build_object('decision', v_dec);
  if r.decision is not null and v_antes <> v_despues and (v_cambio is null or length(v_cambio) < 5) then raise exception 'Cambió lo que se había registrado en la entrada: escriba por qué.'; end if;
  v_problemas := public.problemas_recepcion(p_id);
  if v_dec = 'aceptada' and jsonb_array_length(v_problemas) > 0 then raise exception 'No se puede aceptar sin condición: la muestra tiene desviaciones. Elija «Aceptar con condición» o «Rechazar».'; end if;
  update public.recepciones_planta set problemas = v_problemas where id = p_id;
  if r.decision is null then
    -- Báscula dejó la muestra y la decisión para Calidad: esta es la única, y vale como la de la entrada.
    if v_dec <> 'aceptada' and not public.autoriza_recepcion(auth.uid()) then raise exception 'Aceptar con condición o rechazar lo autoriza administración, gerencia o producción.' using errcode = '42501'; end if;
    update public.recepciones_planta set decision = v_dec, decision_autoriza = case when v_dec <> 'aceptada' then auth.uid() end, decision_motivo = case when v_dec <> 'aceptada' then v_motivo end, decision_en = now(), decision_momento = 'entrada',
      estado = case when v_dec = 'rechazada' then 'rechazada' else estado end, salida_en = case when v_dec = 'rechazada' then now() end, salida_por = case when v_dec = 'rechazada' then auth.uid() end where id = p_id;
    insert into public.recepciones_decisiones (recepcion_id, decision, momento, autoriza, motivo) values (p_id, v_dec, 'entrada', case when v_dec <> 'aceptada' then auth.uid() end, case when v_dec <> 'aceptada' then v_motivo end);
  elsif v_dec <> r.decision then
    -- Las reglas y permisos de siempre para cambiar la decisión sobre un camión.
    perform public.cambiar_decision_recepcion(p_id, p_datos ->> 'decision', coalesce(v_motivo, v_cambio));
  end if;
  insert into public.calidad_recepciones (uid, recepcion_id, tomada_en, tardio_motivo, antes, despues, cambio_motivo, decision, medida, responsable, seguimiento)
    values (v_uid, p_id, v_en, v_tarde, v_antes, v_despues, case when r.decision is not null and v_antes <> v_despues then v_cambio end, v_dec,
      case when v_dec = 'condicion' then nullif(btrim(p_datos ->> 'medida'), '') end, case when v_dec = 'condicion' then nullif(btrim(p_datos ->> 'responsable'), '') end, case when v_dec = 'condicion' then nullif(btrim(p_datos ->> 'seguimiento'), '') end)
    returning id into v_id;
  return v_id;
exception when check_violation then
  get stacked diagnostics c = constraint_name;
  if v_dec = 'condicion' and c like 'calidad_recepciones%' then raise exception 'Con condición, escriba la medida, quién responde y cómo se hará el seguimiento.'; end if;
  raise;
end $$;

-- ── Certificado ─────────────────────────────────────────────────────────────────────────────────────────────────────
create function public.calidad__coa_version() returns trigger
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare v_numero text; v_resp jsonb; v_ids uuid[]; l public.lotes_producidos; v_ficha text;
begin
  if coalesce(new.tipo, 'estado') <> 'estado' then return null; end if;
  if new.estado_anterior = 'liberado' or new.estado_nuevo = 'liberado' then
    update public.coa_versiones set sustituida_en = now(), sustituida_motivo = left(coalesce(new.motivo, 'El lote dejó de estar liberado'), 300) where lote_id = new.lote_id and sustituida_en is null;
  end if;
  if new.estado_nuevo <> 'liberado' then return null; end if;
  select * into l from public.lotes_producidos where id = new.lote_id;
  if l.clase <> 'terminado' then return null; end if;
  -- Lo que faltó en sus turnos queda anotado, se haya liberado por la vía que se haya liberado.
  if (select control_rojo_fenol from public.productos where id = public.producto_plantilla(l.producto_id)) then
    perform public.calidad__anotar_faltantes(x.turno_id, true) from public.calidad__turnos_lote(new.lote_id) x;
  end if;
  select numero into v_numero from public.coa_lotes where lote_id = new.lote_id;
  if v_numero is null then return null; end if;
  v_ids := public.origenes_silo_ids(new.lote_id);
  if l.presentacion = 'granel' or cardinality(v_ids) = 0 or exists (select 1 from public.analisis_lote where lote_id = new.lote_id) then v_ids := array[new.lote_id]; end if;
  select coalesce(jsonb_agg(to_jsonb(e) || jsonb_build_object('lote', o.codigo, 'informe', a.numero_informe, 'laboratorio', a.laboratorio) order by o.codigo), '[]') into v_resp
    from public.lotes_producidos o cross join lateral public.calidad__evaluacion(o.id) e left join public.analisis_lote a on a.id = e.analisis_id where o.id = any (v_ids) and (e.valor is not null or e.obligatorio);
  select codigo || ' v' || version into v_ficha from public.fichas_especificacion where producto_id in (l.producto_id, public.producto_plantilla(l.producto_id)) and vigente order by (producto_id = l.producto_id) desc limit 1;
  insert into public.coa_versiones (lote_id, version, numero, cambio_id, conforme, respaldo, emitido_por, emitido_en)
    values (new.lote_id, (select count(*) from public.cambios_estado_lote where lote_id = new.lote_id and estado_nuevo = 'liberado' and coalesce(tipo, 'estado') = 'estado')::int, v_numero, new.id,
      exists (select 1 from jsonb_array_elements(v_resp) x where x ->> 'dictamen' = 'conforme') and not exists (select 1 from jsonb_array_elements(v_resp) x where x ->> 'dictamen' in ('sin_limite', 'rechazo') or (x ->> 'dictamen' = 'sin_dato' and (x ->> 'obligatorio')::boolean)),
      jsonb_build_object('ficha', v_ficha, 'motivo', new.motivo, 'kg', l.kg_producidos, 'produccion', public.calidad__version_lote(new.lote_id), 'resultados', v_resp), new.registrado_por, new.creado_en);
  return null;
end $$;
create trigger cambios_estado_lote_coa_version after insert on public.cambios_estado_lote for each row execute function public.calidad__coa_version();

create function public.coa_registrar_consulta(p_lote uuid, p_accion text) returns void
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
begin
  if not public.es_personal() then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  if p_accion = 'emision' and not exists (select 1 from public.lotes_producidos l join public.coa_lotes c on c.lote_id = l.id where l.id = p_lote and l.estado = 'liberado') then
    raise exception 'El certificado no está vigente: el lote no está liberado.';
  end if;
  insert into public.coa_consultas (lote_id, version, accion) select p_lote, (select version from public.coa_versiones where lote_id = p_lote and sustituida_en is null), p_accion where exists (select 1 from public.lotes_producidos where id = p_lote);
end $$;

-- Nombres de quienes figuran en registros de Calidad: el historial dice quién respondió. No abre la lista de usuarios ni da otro dato.
create function public.calidad_responsables() returns table (id uuid, nombre text)
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select u.id, u.nombre from public.usuarios u
   where public.es_personal() and u.id in (
     select registrado_por from public.analisis_lote union select registrado_por from public.pruebas_rojo_fenol union select registrado_por from public.cambios_estado_lote
     union select registrado_por from public.calidad_seleccion union select registrado_por from public.calidad_seguimientos union select registrado_por from public.calidad_recepciones union select revisado_por from public.calidad_faltantes
     union select abierta_por from public.calidad_desviaciones union select cerrada_por from public.calidad_desviaciones union select emitido_por from public.coa_versiones union select usuario_id from public.coa_consultas)
$$;

do $permisos$
declare f text;
begin
  for f in select p.oid::regprocedure::text from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname in ('calidad__tardio', 'calidad__horario_turno', 'calidad__turnos_lote', 'calidad__version_lote', 'calidad__evaluacion',
      'calidad__exige_externo', 'calidad__desviaciones_abiertas', 'calidad__requisitos_operativa', 'calidad__requisitos_integridad', 'calidad__exige_planta', 'calidad__retencion_confirmada', 'calidad__extrusoras', 'calidad__intervalo', 'calidad__marcha', 'calidad__minutos_marcha',
      'calidad__faltantes_turno', 'calidad__anotar_faltantes', 'calidad__faltantes_lote', 'calidad__turno_cerrado', 'calidad__falta_contramuestra', 'calidad_revisar_faltantes', 'calidad__abrir_desviacion', 'calidad__coa_version', 'calidad_registrar_proceso', 'calidad_vincular_muestras', 'calidad_seguir_desviacion',
      'calidad_cerrar_desviacion', 'calidad_proceso_estado', 'calidad_evaluar_lote', 'calidad_dictaminar', 'calidad_lote_ficha', 'calidad_evaluar_recepcion', 'coa_registrar_consulta', 'calidad_responsables',
      'turno__extrusora', 'turno_extrusora_registrar', 'turno_extrusoras_ver', 'calidad_autorizar_rojo_fenol', 'calidad_rojo_fenol_autorizados_lista', 'calidad__rojo_en_turno') loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    if f !~ '(calidad|turno)__' then execute format('grant execute on function %s to authenticated', f); end if;
  end loop;
end $permisos$;
notify pgrst, 'reload schema';

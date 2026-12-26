-- Operación de turno · Etapa 02 del Plan Maestro (Yacuiba): lo que el turno todavía no podía anotar.
--   1. Marcha de cada extrusora: inicio, parada, reanudación y fin con su hora real. Dos máquinas pueden parar a la vez.
--   2. Producto en proceso con su método: sin medir, medido, estimado con fundamento o vacío confirmado.
--   3. Controles técnicos configurables: parámetro, unidad, instrumento, frecuencia y rango con vigencia. Nace vacío.
--   4. Revisión de apertura: limpieza, seguridad, EPP, equipos e insumos.
--   5. Fotografías vinculadas a un registro del turno.
--   6. Relevo con dos firmas de personas distintas, o «Continuidad del mismo responsable» con ratificación posterior.
--   7. Controles en tres niveles: A advierte, B impide el cierre definitivo, C impide la aprobación.
--   8. HIS-EXT con cuatro estados, paradas clasificadas sin superposición y factor con su procedencia.
--   9. Equipo de origen de cada registro, permiso para recuperar el turno sin señal y retención de lo anterior a un corte de inventario.
-- NADA cambia al aplicar esta migración: todo depende de tres controles que nacen apagados. «operacion_turno_v2» muestra
-- y registra; «op_impide_cierre» y «op_impide_aprobacion» recién hacen valer los niveles B y C, y solo para turnos
-- abiertos después de encenderlos. No mueve existencias ni cambia fórmulas, tolerancias u horas oficiales.
-- Reversión: supabase/revertir/20280810000100_operacion_turno.sql

insert into public.controles_produccion (clave, nombre, descripcion, fase, hallazgos, activo) values
  ('operacion_turno_v2', 'Operación de turno con marcha, controles y relevo',
   'Encendido: el turno muestra la marcha de cada extrusora, el método del producto en proceso, los controles técnicos, la revisión de apertura, las fotografías y el relevo con dos firmas. Apagado: el turno trabaja como antes. No cambia existencias ni condiciones de cierre.',
   3, 'Etapa 02', false),
  ('op_impide_cierre', 'Impedir el cierre definitivo (nivel B)',
   'Encendido: no se cierra un turno con horas imposibles, firmas inválidas o registros sin enviar en una tableta. El borrador y la entrega operativa siguen permitidos. Necesita «operacion_turno_v2».',
   3, 'Etapa 02', false),
  ('op_impide_aprobacion', 'Impedir la aprobación (nivel C)',
   'Encendido: no se aprueba un turno con HIS-EXT pendiente, silo de alimentación sin confirmar, consumos sin respaldo, diferencias sin justificación o balance incompleto. Necesita «operacion_turno_v2».',
   3, 'Etapa 02', false);

-- 1. Tablas. Se leen y se escriben solo con las funciones de abajo (RLS activada, sin políticas).
create table public.turno_marcha (
  id uuid primary key default gen_random_uuid(),
  uid uuid not null unique,
  turno_id uuid not null references public.turnos_planta(id),
  equipo_id uuid not null references public.equipos_planta(id),
  accion text not null check (accion in ('inicio', 'continua', 'parada', 'reanudacion', 'fin', 'entrega')),
  ocurrido_en timestamptz not null,
  motivo_id uuid references public.motivos_planta(id),
  parada_tipo text check (parada_tipo in ('planificada', 'no_planificada', 'externa')),
  nota text check (length(nota) between 2 and 300),
  corrige_id uuid references public.turno_marcha(id),
  anotado_en timestamptz,
  registrado_en timestamptz not null default now(),
  registrado_por uuid default auth.uid() references public.usuarios(id),
  anulado_en timestamptz,
  anulado_por uuid references public.usuarios(id),
  motivo_anulacion text,
  check ((accion = 'parada') = (motivo_id is not null)),
  check ((accion = 'parada') = (parada_tipo is not null)),
  check ((anulado_en is null) = (motivo_anulacion is null))
);
create unique index turno_marcha_hora on public.turno_marcha (turno_id, equipo_id, ocurrido_en) where anulado_en is null;
create index turno_marcha_equipo on public.turno_marcha (equipo_id, ocurrido_en);
create index turno_marcha_motivo on public.turno_marcha (motivo_id) where motivo_id is not null;
create index turno_marcha_corrige on public.turno_marcha (corrige_id) where corrige_id is not null;
create index turno_marcha_por on public.turno_marcha (registrado_por);
create index turno_marcha_anula on public.turno_marcha (anulado_por) where anulado_por is not null;

create table public.turno_en_proceso (
  id uuid primary key default gen_random_uuid(),
  uid uuid not null unique,
  turno_id uuid not null references public.turnos_planta(id),
  etapa_id uuid not null references public.etapas_planta(id),
  momento text not null check (momento in ('apertura', 'cierre')),
  metodo text not null check (metodo in ('sin_medir', 'medido', 'estimado', 'vacio')),
  kg numeric(10,1) check (kg between 0 and 100000),
  fundamento text check (length(fundamento) between 3 and 300),
  ocurrido_en timestamptz not null,
  anotado_en timestamptz,
  registrado_en timestamptz not null default now(),
  registrado_por uuid default auth.uid() references public.usuarios(id),
  anulado_en timestamptz,
  anulado_por uuid references public.usuarios(id),
  motivo_anulacion text,
  -- Sin medir no lleva kilos (la ausencia no es cero) y vacío confirmado es cero.
  check (case metodo when 'sin_medir' then kg is null when 'vacio' then kg = 0 else kg > 0 end),
  check (metodo not in ('estimado', 'vacio') or fundamento is not null),
  check ((anulado_en is null) = (motivo_anulacion is null))
);
create unique index turno_en_proceso_vigente on public.turno_en_proceso (turno_id, momento, etapa_id) where anulado_en is null;
create index turno_en_proceso_etapa on public.turno_en_proceso (etapa_id);
create index turno_en_proceso_por on public.turno_en_proceso (registrado_por);
create index turno_en_proceso_anula on public.turno_en_proceso (anulado_por) where anulado_por is not null;

create table public.controles_tecnicos (
  id uuid primary key default gen_random_uuid(),
  linea_id uuid not null references public.lineas_planta(id),
  equipo_id uuid references public.equipos_planta(id),
  producto_id uuid references public.productos(id),
  nombre text not null check (length(btrim(nombre)) between 2 and 80),
  unidad text not null check (length(btrim(unidad)) between 1 and 20),
  instrumento text not null check (length(btrim(instrumento)) between 2 and 120),
  procedimiento text not null check (length(btrim(procedimiento)) between 3 and 200),
  frecuencia_min integer check (frecuencia_min between 5 and 1440),
  minimo numeric,
  maximo numeric,
  energia boolean not null default false,
  vigente_desde timestamptz not null default now(),
  vigente_hasta timestamptz,
  reemplaza_id uuid references public.controles_tecnicos(id),
  creado_por uuid default auth.uid() references public.usuarios(id),
  retirado_por uuid references public.usuarios(id),
  motivo_retiro text,
  check (minimo is null or maximo is null or minimo < maximo),
  check (not energia or equipo_id is not null)
);
create index controles_tecnicos_linea on public.controles_tecnicos (linea_id) where vigente_hasta is null;
create index controles_tecnicos_equipo on public.controles_tecnicos (equipo_id) where equipo_id is not null;
create index controles_tecnicos_producto on public.controles_tecnicos (producto_id) where producto_id is not null;
create index controles_tecnicos_reemplaza on public.controles_tecnicos (reemplaza_id) where reemplaza_id is not null;
create index controles_tecnicos_por on public.controles_tecnicos (creado_por);
create index controles_tecnicos_retira on public.controles_tecnicos (retirado_por) where retirado_por is not null;

create table public.turno_controles (
  id uuid primary key default gen_random_uuid(),
  uid uuid not null unique,
  turno_id uuid not null references public.turnos_planta(id),
  control_id uuid not null references public.controles_tecnicos(id),
  valor numeric not null,
  -- El rango que regía al medir: un cambio posterior del catálogo no reescribe la lectura.
  minimo numeric,
  maximo numeric,
  fuera boolean not null default false,
  nota text check (length(nota) between 2 and 300),
  ocurrido_en timestamptz not null,
  anotado_en timestamptz,
  registrado_en timestamptz not null default now(),
  registrado_por uuid default auth.uid() references public.usuarios(id),
  anulado_en timestamptz,
  anulado_por uuid references public.usuarios(id),
  motivo_anulacion text,
  check ((anulado_en is null) = (motivo_anulacion is null))
);
create index turno_controles_turno on public.turno_controles (turno_id, control_id, ocurrido_en desc);
create index turno_controles_control on public.turno_controles (control_id);
create index turno_controles_por on public.turno_controles (registrado_por);
create index turno_controles_anula on public.turno_controles (anulado_por) where anulado_por is not null;

create table public.turno_lista_apertura (
  id uuid primary key default gen_random_uuid(),
  uid uuid not null unique,
  turno_id uuid not null references public.turnos_planta(id),
  puntos jsonb not null,
  observaciones text check (length(observaciones) between 2 and 500),
  ocurrido_en timestamptz not null,
  anotado_en timestamptz,
  registrado_en timestamptz not null default now(),
  registrado_por uuid default auth.uid() references public.usuarios(id),
  anulado_en timestamptz,
  anulado_por uuid references public.usuarios(id),
  motivo_anulacion text,
  check ((anulado_en is null) = (motivo_anulacion is null))
);
create unique index turno_lista_apertura_vigente on public.turno_lista_apertura (turno_id) where anulado_en is null;
create index turno_lista_apertura_por on public.turno_lista_apertura (registrado_por);
create index turno_lista_apertura_anula on public.turno_lista_apertura (anulado_por) where anulado_por is not null;

create table public.turno_evidencias (
  id uuid primary key default gen_random_uuid(),
  uid uuid not null unique,
  turno_id uuid not null references public.turnos_planta(id),
  -- A qué registro acompaña: el uid del evento, de la marcha, de la lectura o de la revisión de apertura. Vacío: al turno.
  referencia_uid uuid,
  asunto text not null check (asunto in ('pesaje', 'diferencia', 'mantenimiento', 'incidencia', 'calidad', 'novedad', 'relevo')),
  nota text check (length(nota) between 2 and 300),
  ruta text not null unique,
  tipo_archivo text not null check (tipo_archivo in ('image/jpeg', 'image/png', 'image/webp')),
  bytes integer not null check (bytes between 1 and 5242880),
  tomado_en timestamptz not null,
  registrado_en timestamptz not null default now(),
  registrado_por uuid not null default auth.uid() references public.usuarios(id),
  confirmado_en timestamptz
);
create index turno_evidencias_turno on public.turno_evidencias (turno_id, tomado_en);
create index turno_evidencias_por on public.turno_evidencias (registrado_por);

create table public.turno_relevos (
  id uuid primary key default gen_random_uuid(),
  uid uuid not null unique,
  turno_id uuid not null references public.turnos_planta(id),
  estado_linea jsonb not null,
  tareas jsonb not null default '[]',
  entrego_id uuid not null references public.jefes_turno(id),
  hora_entrega timestamptz not null,
  entregado_en timestamptz not null default now(),
  entregado_por uuid default auth.uid() references public.usuarios(id),
  recibio_id uuid references public.jefes_turno(id),
  recibido_en timestamptz,
  recibido_por uuid references public.usuarios(id),
  conforme boolean,
  observacion text check (length(observacion) between 3 and 500),
  -- Continuidad del mismo responsable: no es una recepción. Hay una sola firma y la ratifica después un supervisor.
  continua_turno_id uuid references public.turnos_planta(id),
  continua_motivo text check (length(continua_motivo) between 10 and 300),
  continua_desde timestamptz,
  continua_en timestamptz,
  continua_por uuid references public.usuarios(id),
  ratificado_en timestamptz,
  ratificado_por uuid references public.usuarios(id),
  ratificado_conforme boolean,
  ratificado_nota text check (length(ratificado_nota) between 3 and 300),
  anulado_en timestamptz,
  motivo_anulacion text,
  -- Quien recibe es otra persona. La base lo impide aunque la pantalla falle.
  check (recibio_id is distinct from entrego_id),
  check ((continua_en is null) = (continua_turno_id is null) and (continua_en is null) = (continua_motivo is null) and (continua_en is null) = (continua_desde is null)),
  check (continua_en is null or (recibio_id is null and continua_turno_id <> turno_id)),
  check ((ratificado_en is null) = (ratificado_por is null) and (ratificado_en is null) = (ratificado_conforme is null) and (ratificado_en is null or continua_en is not null)),
  check (ratificado_conforme is distinct from false or ratificado_nota is not null),
  check (ratificado_por is null or ratificado_por is distinct from continua_por),
  check ((recibido_en is null) = (recibio_id is null) and (recibido_en is null) = (conforme is null)),
  check (conforme is distinct from false or observacion is not null),
  check ((anulado_en is null) = (motivo_anulacion is null))
);
create unique index turno_relevos_vigente on public.turno_relevos (turno_id) where anulado_en is null;
create index turno_relevos_entrego on public.turno_relevos (entrego_id);
create index turno_relevos_recibio on public.turno_relevos (recibio_id) where recibio_id is not null;
create index turno_relevos_entregado_por on public.turno_relevos (entregado_por);
create index turno_relevos_recibido_por on public.turno_relevos (recibido_por) where recibido_por is not null;
create unique index turno_relevos_continua on public.turno_relevos (continua_turno_id) where continua_turno_id is not null and anulado_en is null;
create index turno_relevos_continua_por on public.turno_relevos (continua_por) where continua_por is not null;
create index turno_relevos_ratificado_por on public.turno_relevos (ratificado_por) where ratificado_por is not null;

-- Justificación escrita de una diferencia o de un balance incompleto. Vale para lo que decía el control: si cambia, se pide otra.
create table public.turno_justificaciones (
  id uuid primary key default gen_random_uuid(),
  turno_id uuid not null references public.turnos_planta(id),
  clave text not null,
  texto_control text not null,
  motivo text not null check (length(motivo) between 10 and 500),
  registrado_en timestamptz not null default now(),
  registrado_por uuid not null default auth.uid() references public.usuarios(id)
);
create index turno_justificaciones_turno on public.turno_justificaciones (turno_id, clave, registrado_en desc);
create index turno_justificaciones_por on public.turno_justificaciones (registrado_por);

-- Lo que cada tableta dice tener sin enviar. La base no puede saberlo por sí sola: una tableta que nunca volvió a conectarse no aparece.
create table public.turno_colas (
  turno_id uuid not null references public.turnos_planta(id),
  dispositivo uuid not null,
  pendientes integer not null check (pendientes between 0 and 10000),
  informado_en timestamptz not null default now(),
  informado_por uuid not null default auth.uid() references public.usuarios(id),
  descartado_en timestamptz,
  descartado_por uuid references public.usuarios(id),
  descartado_motivo text check (length(descartado_motivo) between 10 and 300),
  primary key (turno_id, dispositivo),
  check ((descartado_en is null) = (descartado_motivo is null))
);
create index turno_colas_por on public.turno_colas (informado_por);
create index turno_colas_descarta on public.turno_colas (descartado_por) where descartado_por is not null;

-- De qué equipo salió cada registro y cuándo se anotó en él. Con la hora real y la de registro, permite seguir lo que llegó tarde.
create table public.turno_origen_registros (
  uid uuid primary key,
  turno_id uuid not null references public.turnos_planta(id),
  dispositivo uuid not null,
  anotado_en timestamptz,
  recuperado boolean not null default false,
  recibido_en timestamptz not null default now(),
  recibido_por uuid not null default auth.uid() references public.usuarios(id)
);
create index turno_origen_registros_turno on public.turno_origen_registros (turno_id);
create index turno_origen_registros_por on public.turno_origen_registros (recibido_por);

-- Permiso con vencimiento para seguir anotando un turno en un equipo que se reinició sin señal. Lo da la base con la sesión
-- abierta y en línea: nunca guarda PIN ni saldos, y solo vale para esa cuenta, ese equipo y ese turno.
create table public.turno_recuperaciones (
  turno_id uuid not null references public.turnos_planta(id),
  dispositivo uuid not null,
  usuario_id uuid not null default auth.uid() references public.usuarios(id),
  autorizado_en timestamptz not null default now(),
  vence_en timestamptz not null,
  primary key (turno_id, dispositivo, usuario_id),
  check (vence_en > autorizado_en)
);
create index turno_recuperaciones_usuario on public.turno_recuperaciones (usuario_id);

-- Consumos o mermas anteriores a un corte de inventario que llegan después: se reciben, pero no mueven existencias hasta que
-- una persona autorizada los compara con el conteo.
create table public.turno_por_regularizar (
  id uuid primary key default gen_random_uuid(),
  uid uuid not null unique,
  turno_id uuid not null references public.turnos_planta(id),
  conteo_id uuid not null references public.conteos_corte(id),
  evento jsonb not null,
  metodo jsonb,
  ocurrido_en timestamptz not null,
  anotado_en timestamptz,
  dispositivo uuid,
  registrado_en timestamptz not null default now(),
  registrado_por uuid not null default auth.uid() references public.usuarios(id),
  decision text check (decision in ('aplicar', 'incluido', 'descartar')),
  decidido_en timestamptz,
  decidido_por uuid references public.usuarios(id),
  motivo text check (length(motivo) between 10 and 500),
  evento_id uuid references public.eventos_turno(id),
  check ((decision is null) = (decidido_en is null) and (decision is null) = (decidido_por is null) and (decision is null) = (motivo is null)),
  check (decidido_por is distinct from registrado_por or decidido_por is null),
  check ((decision is not distinct from 'aplicar') = (evento_id is not null))
);
create index turno_por_regularizar_turno on public.turno_por_regularizar (turno_id);
create index turno_por_regularizar_conteo on public.turno_por_regularizar (conteo_id);
create index turno_por_regularizar_por on public.turno_por_regularizar (registrado_por);
create index turno_por_regularizar_decide on public.turno_por_regularizar (decidido_por) where decidido_por is not null;
create index turno_por_regularizar_evento on public.turno_por_regularizar (evento_id) where evento_id is not null;

do $$
declare x text;
begin
  foreach x in array array['turno_marcha', 'turno_en_proceso', 'controles_tecnicos', 'turno_controles', 'turno_lista_apertura', 'turno_evidencias', 'turno_relevos', 'turno_justificaciones', 'turno_colas', 'turno_origen_registros', 'turno_recuperaciones', 'turno_por_regularizar'] loop
    execute format('alter table public.%I enable row level security', x);
    execute format('revoke all on public.%I from public, anon, authenticated', x);
  end loop;
end $$;

-- 2. Permisos: registra quien opera la planta; además la ven gerencia y el administrador.
create function public.op_turno_ve() returns boolean
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select public.opera_planta() or public.tiene_perfil('gerencia') or public.erp_es_gg()
$$;
create function public.op_turno_configura() returns boolean
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('gerencia') or public.tiene_perfil('produccion') or public.erp_es_gg()
$$;

-- 3. Hora real: «HH:MM» se entiende respecto del momento en que se anotó, no de cuando llegó. Así un registro guardado sin
-- señal antes de medianoche no cambia de día.
create function public.op_turno__hora(t public.turnos_planta, p_hora text, p_anotado timestamptz) returns timestamptz
language plpgsql stable set search_path to 'public', 'pg_temp' as $$
declare
  v timestamptz; v_ref timestamptz := least(coalesce(p_anotado, now()), now());
  v_tope timestamptz := coalesce(case when t.estado <> 'abierto' then t.cerrado_en end, now());
  v_ini timestamptz;
begin
  if coalesce(btrim(p_hora), '') = '' then v := date_trunc('minute', least(v_ref, v_tope));
  elsif btrim(p_hora) !~ '^([01]?[0-9]|2[0-3]):[0-5][0-9]$' then raise exception 'Escriba la hora real como 09:15.';
  else
    v := ((v_ref at time zone 'America/La_Paz')::date + btrim(p_hora)::time) at time zone 'America/La_Paz';
    if v > v_ref + interval '5 minutes' then
      -- Una hora apenas por delante es un error de escritura, no «ayer».
      if v <= v_ref + interval '2 hours' then raise exception 'La hora % es posterior al momento del registro: revísela.', btrim(p_hora); end if;
      v := v - interval '1 day';
    end if;
  end if;
  select least(w.inicio, t.abierto_en) - interval '30 minutes' into v_ini from public.ventana_turno(t.id) w;
  if v < v_ini then raise exception 'La hora % es anterior al inicio del turno.', to_char(v at time zone 'America/La_Paz', 'HH24:MI'); end if;
  if v > v_tope + interval '1 minute' then raise exception 'La hora % es posterior al cierre del turno.', to_char(v at time zone 'America/La_Paz', 'HH24:MI'); end if;
  return v;
end $$;

-- Tramos de cada máquina en el turno: en marcha o parada, desde y hasta (vacío = sigue así).
create function public.op_turno__tramos(p_turno uuid)
returns table (equipo_id uuid, en_marcha boolean, desde timestamptz, hasta timestamptz, motivo_id uuid, parada_tipo text)
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select x.equipo_id, x.accion in ('inicio', 'continua', 'reanudacion'), x.ocurrido_en, x.sigue, x.motivo_id, x.parada_tipo
    from (select m.*, lead(m.ocurrido_en) over (partition by m.equipo_id order by m.ocurrido_en) as sigue
            from public.turno_marcha m where m.turno_id = p_turno and m.anulado_en is null) x
   where x.accion not in ('fin', 'entrega')
$$;

-- Un turno cancelado (PR 585) no ocupa tiempo de máquina ni cuenta como turno anterior.
-- La historia completa de la máquina tiene que tener sentido: se revisa entera después de cada registro o corrección.
create function public.op_turno__validar_marcha(p_turno uuid, p_equipo uuid) returns void
language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare
  r record; v_antes text; v_nombre text; v_linea uuid;
  v_texto constant jsonb := '{"inicio":"el inicio","continua":"la continuación","parada":"la parada","reanudacion":"la reanudación","fin":"el fin","entrega":"la entrega en marcha"}';
begin
  select nombre, linea_id into v_nombre, v_linea from public.equipos_planta where id = p_equipo;
  for r in select accion, to_char(ocurrido_en at time zone 'America/La_Paz', 'HH24:MI') as hora from public.turno_marcha
            where turno_id = p_turno and equipo_id = p_equipo and anulado_en is null order by ocurrido_en loop
    if not (case coalesce(v_antes, 'nada')
              when 'nada' then r.accion in ('inicio', 'continua')
              when 'fin' then r.accion = 'inicio'
              when 'parada' then r.accion in ('reanudacion', 'fin')
              when 'entrega' then false
              else r.accion in ('parada', 'fin', 'entrega') end) then
      raise exception '%: no corresponde % de las % %.', v_nombre, v_texto ->> r.accion, r.hora,
        case coalesce(v_antes, 'nada') when 'nada' then 'porque la máquina no tiene un inicio anterior' when 'parada' then 'porque la máquina ya estaba parada'
          when 'fin' then 'porque la máquina ya había terminado' when 'entrega' then 'porque la máquina ya se entregó al turno siguiente' else 'porque la máquina ya estaba en marcha' end;
    end if;
    v_antes := r.accion;
  end loop;
  -- El límite entre turnos divide el tiempo: la misma máquina no puede estar en marcha en dos turnos a la vez.
  if exists (select 1 from public.op_turno__tramos(p_turno) a
               join public.turnos_planta o on o.linea_id = v_linea and o.id <> p_turno and o.estado <> 'cancelado' and o.abierto_en > now() - interval '15 days'
              cross join lateral public.op_turno__tramos(o.id) b
              where a.equipo_id = p_equipo and b.equipo_id = p_equipo and a.en_marcha and b.en_marcha
                and tstzrange(a.desde, a.hasta) && tstzrange(b.desde, b.hasta)) then
    raise exception '%: ese tiempo ya está anotado en otro turno. Revise la hora de entrega o de inicio.', v_nombre;
  end if;
end $$;

-- 3b. Equipo de origen. Un registro hecho tras un reinicio sin señal vale solo con el permiso que la base dio antes a esa cuenta,
-- en ese equipo y para ese turno, y si se anotó antes de que venciera.
create function public.op_turno__origen(p_turno uuid, p_uid uuid, p_evento jsonb) returns void
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare v_disp uuid; v_anotado timestamptz; v_rec boolean := coalesce(p_evento ->> 'recuperado', '') = 'true';
begin
  begin v_disp := nullif(p_evento ->> 'dispositivo', '')::uuid; v_anotado := nullif(p_evento ->> 'anotado_en', '')::timestamptz;
  exception when data_exception then raise exception 'El registro trae un equipo o una hora no válidos.'; end;
  if v_rec and not exists (select 1 from public.turno_recuperaciones r where r.turno_id = p_turno and r.dispositivo = v_disp and r.usuario_id = auth.uid() and v_anotado between r.autorizado_en - interval '5 minutes' and r.vence_en) then
    raise exception 'Este registro se anotó sin señal fuera del permiso de recuperación de este equipo: avise al supervisor para revisarlo.' using errcode = '42501';
  end if;
  if v_disp is not null then
    insert into public.turno_origen_registros (uid, turno_id, dispositivo, anotado_en, recuperado) values (p_uid, p_turno, v_disp, least(v_anotado, now()), v_rec) on conflict (uid) do nothing;
  end if;
end $$;

-- 4. Registrar. Un solo punto de entrada para la cola de la tableta: el mismo uid nunca se guarda dos veces.
create function public.op_turno_registrar(p_turno uuid, p_evento jsonb) returns jsonb
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare
  t public.turnos_planta; c public.controles_tecnicos; q public.equipos_planta;
  v_uid uuid; v_tipo text := p_evento ->> 'tipo'; v_equipo uuid; v_motivo uuid; v_etapa uuid; v_control uuid; v_corrige uuid;
  v_nota text := nullif(btrim(coalesce(p_evento ->> 'nota', '')), ''); v_justifica text := nullif(btrim(coalesce(p_evento ->> 'justificacion', '')), '');
  v_accion text := p_evento ->> 'accion'; v_ptipo text := nullif(p_evento ->> 'parada_tipo', '');
  v_momento text := p_evento ->> 'momento'; v_metodo text := p_evento ->> 'metodo'; v_kg numeric; v_valor numeric;
  v_anotado timestamptz; v_hora timestamptz; v_id uuid; v_fuera boolean; v_completo boolean; k text; m public.turno_marcha;
begin
  if not public.opera_planta() then raise exception 'Solo la cuenta de planta, producción o el administrador registran en el turno.' using errcode = '42501'; end if;
  if not public.control_activo('operacion_turno_v2') then raise exception 'Esta función todavía no está habilitada.'; end if;
  begin
    v_uid := nullif(p_evento ->> 'uid', '')::uuid; v_equipo := nullif(p_evento ->> 'equipo_id', '')::uuid; v_motivo := nullif(p_evento ->> 'motivo_id', '')::uuid;
    v_etapa := nullif(p_evento ->> 'etapa_id', '')::uuid; v_control := nullif(p_evento ->> 'control_id', '')::uuid; v_corrige := nullif(p_evento ->> 'corrige_uid', '')::uuid;
    v_kg := round(nullif(p_evento ->> 'kg', '')::numeric, 1); v_valor := nullif(p_evento ->> 'valor', '')::numeric;
    v_anotado := nullif(p_evento ->> 'anotado_en', '')::timestamptz;
    -- Equipo compartido: lo que anotó una cuenta no lo envía otra.
    if nullif(p_evento ->> 'usuario', '')::uuid is distinct from auth.uid() and nullif(p_evento ->> 'usuario', '') is not null then
      raise exception 'Este registro lo anotó otra cuenta: ingrese con ella para enviarlo.' using errcode = '42501';
    end if;
  exception when data_exception then raise exception 'Hay un dato mal escrito (número o código): revíselo e inténtelo de nuevo.';
  end;
  if v_uid is null then raise exception 'Falta el identificador del registro.'; end if;
  if length(v_nota) > 300 then raise exception 'La nota va hasta 300 letras.'; end if;
  perform pg_advisory_xact_lock(hashtextextended('evento_turno:' || v_uid::text, 0));
  if exists (select 1 from public.turno_marcha where uid = v_uid union all select 1 from public.turno_en_proceso where uid = v_uid
             union all select 1 from public.turno_controles where uid = v_uid union all select 1 from public.turno_lista_apertura where uid = v_uid) then
    return jsonb_build_object('estado', 'repetido', 'uid', v_uid);
  end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if t.estado = 'cancelado' then raise exception 'El turno está cancelado: no admite registros.'; end if;
  if public.turno_rechaza_eventos(t) is not null then raise exception '%', public.turno_rechaza_eventos(t); end if;
  if v_anotado > now() + interval '5 minutes' then v_anotado := now(); end if;
  v_hora := public.op_turno__hora(t, p_evento ->> 'hora_real', v_anotado);

  if v_tipo = 'op_marcha' then
    select * into q from public.equipos_planta where id = v_equipo and linea_id = t.linea_id and activo;
    if q.id is null then raise exception 'Elija una máquina de esta línea.'; end if;
    if v_accion is null or v_accion not in ('inicio', 'continua', 'parada', 'reanudacion', 'fin') then raise exception 'Elija qué registra: inicio, parada, reanudación o fin.'; end if;
    if v_accion = 'parada' then
      if not exists (select 1 from public.motivos_planta where id = v_motivo and tipo = 'parada' and activo) then raise exception 'Elija la causa de la parada.'; end if;
      if v_ptipo is null or v_ptipo not in ('planificada', 'no_planificada', 'externa') then raise exception 'Elija el tipo de parada.'; end if;
    else v_motivo := null; v_ptipo := null;
    end if;
    if v_corrige is not null then
      if coalesce(length(v_justifica), 0) < 5 then raise exception 'Escriba por qué corrige el registro (al menos 5 letras).'; end if;
      select * into m from public.turno_marcha where uid = v_corrige and turno_id = t.id and equipo_id = q.id for update;
      if m.id is null then raise exception 'El registro que corrige no es de esta máquina y turno.'; end if;
      if m.anulado_en is not null then raise exception 'Ese registro ya fue corregido: actualice la pantalla.'; end if;
      if m.accion = 'entrega' then raise exception 'La entrega en marcha se corrige en el relevo.'; end if;
      update public.turno_marcha set anulado_en = now(), anulado_por = auth.uid(), motivo_anulacion = left(v_justifica, 300) where id = m.id;
    end if;
    -- Quien recibe una máquina en marcha empieza justo donde terminó el turno anterior.
    if v_accion = 'continua' and coalesce(btrim(p_evento ->> 'hora_real'), '') = '' then
      select e.ocurrido_en into v_hora from public.turno_marcha e join public.turnos_planta o on o.id = e.turno_id
       where e.equipo_id = q.id and e.accion = 'entrega' and e.anulado_en is null and o.linea_id = t.linea_id and o.estado <> 'cancelado' and o.abierto_en < t.abierto_en order by e.ocurrido_en desc limit 1;
      if v_hora is null then raise exception 'El turno anterior no entregó % en marcha: escriba desde qué hora la recibió.', q.nombre; end if;
    end if;
    if exists (select 1 from public.turno_marcha where turno_id = t.id and equipo_id = q.id and ocurrido_en = v_hora and anulado_en is null) then
      raise exception '% ya tiene un registro a las %.', q.nombre, to_char(v_hora at time zone 'America/La_Paz', 'HH24:MI');
    end if;
    insert into public.turno_marcha (uid, turno_id, equipo_id, accion, ocurrido_en, motivo_id, parada_tipo, nota, corrige_id, anotado_en)
    values (v_uid, t.id, q.id, v_accion, v_hora, v_motivo, v_ptipo, v_nota, m.id, v_anotado) returning id into v_id;
    perform public.op_turno__validar_marcha(t.id, q.id);

  elsif v_tipo = 'op_proceso' then
    if v_momento is null or v_momento not in ('apertura', 'cierre') then raise exception 'Indique si es al recibir o al entregar.'; end if;
    if not exists (select 1 from public.etapas_planta where id = v_etapa and linea_id = t.linea_id and activo and coalesce(en_proceso, true)) then raise exception 'Esa etapa no es de esta línea.'; end if;
    if v_metodo is null or v_metodo not in ('sin_medir', 'medido', 'estimado', 'vacio') then raise exception 'Elija cómo se conoce la cantidad.'; end if;
    v_kg := case v_metodo when 'sin_medir' then null when 'vacio' then 0 else v_kg end;
    if v_metodo in ('medido', 'estimado') and coalesce(v_kg, 0) <= 0 then raise exception 'Escriba los kilos. Si no queda nada, elija «Vacío confirmado».'; end if;
    if v_kg > 100000 then raise exception 'El producto en proceso de una etapa va hasta 100.000 kg.'; end if;
    if v_metodo in ('estimado', 'vacio') and coalesce(length(v_nota), 0) < 3 then
      raise exception '%', case v_metodo when 'vacio' then 'Escriba cómo comprobó que está vacío.' else 'Escriba en qué se basa la estimación.' end;
    end if;
    v_completo := public.op_turno__proceso_completo(t.id, v_momento);
    update public.turno_en_proceso set anulado_en = now(), anulado_por = auth.uid(), motivo_anulacion = 'Reemplazado por una declaración nueva'
     where turno_id = t.id and momento = v_momento and etapa_id = v_etapa and anulado_en is null;
    insert into public.turno_en_proceso (uid, turno_id, etapa_id, momento, metodo, kg, fundamento, ocurrido_en, anotado_en)
    values (v_uid, t.id, v_etapa, v_momento, v_metodo, v_kg, v_nota, v_hora, v_anotado) returning id into v_id;
    -- El balance usa los kilos solo cuando todas las etapas tienen una cantidad: una etapa sin medir no cuenta como cero.
    if public.op_turno__proceso_completo(t.id, v_momento) then
      delete from public.en_proceso_turno where turno_id = t.id and momento = v_momento;
      insert into public.en_proceso_turno (turno_id, etapa_id, momento, kg)
      select turno_id, etapa_id, momento, kg from public.turno_en_proceso where turno_id = t.id and momento = v_momento and anulado_en is null;
    elsif v_completo then delete from public.en_proceso_turno where turno_id = t.id and momento = v_momento;
    end if;

  elsif v_tipo = 'op_control' then
    select * into c from public.controles_tecnicos where id = v_control and linea_id = t.linea_id;
    if c.id is null then raise exception 'Ese control no es de esta línea.'; end if;
    if v_hora < c.vigente_desde - interval '1 minute' or (c.vigente_hasta is not null and v_hora > c.vigente_hasta) then raise exception 'El control «%» cambió: actualice la pantalla y regístrelo de nuevo.', c.nombre; end if;
    if v_valor is null then raise exception 'Escriba la lectura.'; end if;
    if c.energia and v_valor <= 0 then raise exception 'La lectura del medidor de energía no puede ser cero.'; end if;
    v_fuera := coalesce(v_valor < c.minimo, false) or coalesce(v_valor > c.maximo, false);
    if v_fuera and coalesce(length(v_nota), 0) < 5 then raise exception 'La lectura está fuera del rango autorizado: escriba qué se hizo.'; end if;
    insert into public.turno_controles (uid, turno_id, control_id, valor, minimo, maximo, fuera, nota, ocurrido_en, anotado_en)
    values (v_uid, t.id, c.id, v_valor, c.minimo, c.maximo, v_fuera, v_nota, v_hora, v_anotado) returning id into v_id;

  elsif v_tipo = 'op_lista' then
    foreach k in array array['limpieza', 'seguridad', 'epp', 'equipos', 'insumos'] loop
      if coalesce(p_evento -> 'puntos' -> k ->> 'estado', '') not in ('conforme', 'observado') then raise exception 'Marque los cinco puntos de la revisión.'; end if;
      if p_evento -> 'puntos' -> k ->> 'estado' = 'observado' and length(btrim(coalesce(p_evento -> 'puntos' -> k ->> 'nota', ''))) < 3 then raise exception 'Escriba qué se observó en cada punto observado.'; end if;
    end loop;
    update public.turno_lista_apertura set anulado_en = now(), anulado_por = auth.uid(), motivo_anulacion = 'Reemplazada por una revisión nueva' where turno_id = t.id and anulado_en is null;
    insert into public.turno_lista_apertura (uid, turno_id, puntos, observaciones, ocurrido_en, anotado_en)
    values (v_uid, t.id, (select jsonb_object_agg(x, jsonb_build_object('estado', p_evento -> 'puntos' -> x ->> 'estado', 'nota', left(nullif(btrim(coalesce(p_evento -> 'puntos' -> x ->> 'nota', '')), ''), 300)))
                            from unnest(array['limpieza', 'seguridad', 'epp', 'equipos', 'insumos']) x), v_nota, v_hora, v_anotado) returning id into v_id;
  else raise exception 'Tipo de registro no válido.';
  end if;
  perform public.op_turno__origen(t.id, v_uid, p_evento);
  return jsonb_build_object('estado', 'ok', 'uid', v_uid, 'id', v_id, 'ocurrido_en', v_hora);
end $$;

create function public.op_turno__proceso_completo(p_turno uuid, p_momento text) returns boolean
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select count(*) > 0 and bool_and(d.kg is not null)
    from public.turnos_planta t join public.etapas_planta e on e.linea_id = t.linea_id and e.activo and coalesce(e.en_proceso, true)
    left join public.turno_en_proceso d on d.turno_id = t.id and d.etapa_id = e.id and d.momento = p_momento and d.anulado_en is null
   where t.id = p_turno
$$;

-- Anular un registro con su motivo (marcha o lectura). El anterior queda a la vista, con autor y hora.
create function public.op_turno_anular(p_turno uuid, p_uid uuid, p_motivo text) returns jsonb
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare t public.turnos_planta; m public.turno_marcha; v_motivo text := left(btrim(coalesce(p_motivo, '')), 300);
begin
  if not public.opera_planta() then raise exception 'Solo la cuenta de planta, producción o el administrador anulan registros.' using errcode = '42501'; end if;
  if not public.control_activo('operacion_turno_v2') then raise exception 'Esta función todavía no está habilitada.'; end if;
  if length(v_motivo) < 5 then raise exception 'Escriba por qué lo anula (al menos 5 letras).'; end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if public.turno_rechaza_eventos(t, true) is not null then raise exception '%', public.turno_rechaza_eventos(t, true); end if;
  update public.turno_marcha set anulado_en = now(), anulado_por = auth.uid(), motivo_anulacion = v_motivo
   where uid = p_uid and turno_id = t.id and anulado_en is null and accion <> 'entrega' returning * into m;
  if m.id is not null then perform public.op_turno__validar_marcha(t.id, m.equipo_id); return jsonb_build_object('estado', 'ok'); end if;
  update public.turno_controles set anulado_en = now(), anulado_por = auth.uid(), motivo_anulacion = v_motivo where uid = p_uid and turno_id = t.id and anulado_en is null;
  if not found then raise exception 'Ese registro ya fue anulado o no se puede anular aquí.'; end if;
  return jsonb_build_object('estado', 'ok');
end $$;

-- 5. Relevo. Entrega: firma el saliente. Recepción: firma otra persona. Recibir no aprueba el turno ni cambia sus datos.
create function public.op_relevo_entregar(p_turno uuid, p_datos jsonb, p_jefe uuid, p_pin text) returns jsonb
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare t public.turnos_planta; r public.turno_relevos; v_uid uuid; v_pin jsonb; k text; e record; v_hora timestamptz; v_id uuid;
begin
  if not public.opera_planta() then raise exception 'Solo la cuenta de planta, producción o el administrador entregan el turno.' using errcode = '42501'; end if;
  if not public.control_activo('operacion_turno_v2') then raise exception 'Esta función todavía no está habilitada.'; end if;
  begin v_uid := (p_datos ->> 'uid')::uuid; exception when data_exception then v_uid := null; end;
  if v_uid is null then raise exception 'Falta el identificador de la entrega.'; end if;
  perform pg_advisory_xact_lock(hashtextextended('evento_turno:' || v_uid::text, 0));
  if exists (select 1 from public.turno_relevos where uid = v_uid) then return jsonb_build_object('estado', 'ok', 'repetido', true); end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if public.turno_rechaza_eventos(t) is not null then raise exception '%', public.turno_rechaza_eventos(t); end if;
  foreach k in array array['equipos', 'materiales', 'silos', 'transito', 'calidad', 'mantenimiento'] loop
    if length(btrim(coalesce(p_datos -> 'estado_linea' ->> k, ''))) not between 2 and 500 then raise exception 'Complete los seis puntos de la entrega. Si no hay nada que informar, marque «Sin novedad».'; end if;
  end loop;
  if jsonb_typeof(coalesce(p_datos -> 'tareas', '[]')) <> 'array' or jsonb_array_length(coalesce(p_datos -> 'tareas', '[]')) > 20
     or exists (select 1 from jsonb_array_elements(coalesce(p_datos -> 'tareas', '[]')) x where length(btrim(coalesce(x ->> 'texto', ''))) not between 3 and 200 or length(btrim(coalesce(x ->> 'responsable', ''))) not between 2 and 80) then
    raise exception 'Cada tarea pendiente lleva su descripción y su responsable.';
  end if;
  select * into r from public.turno_relevos where turno_id = t.id and anulado_en is null for update;
  if r.recibido_en is not null or r.continua_en is not null then raise exception 'El turno ya fue recibido: la entrega no se cambia.'; end if;
  v_pin := public.verificar_pin_jefe(p_jefe, p_pin);
  if v_pin ->> 'estado' <> 'ok' then return v_pin; end if;
  if r.id is not null then
    update public.turno_relevos set anulado_en = now(), motivo_anulacion = 'Reemplazada por una entrega nueva' where id = r.id;
    update public.turno_marcha set anulado_en = now(), anulado_por = auth.uid(), motivo_anulacion = 'Reemplazada por una entrega nueva' where turno_id = t.id and accion = 'entrega' and anulado_en is null;
  end if;
  v_hora := public.op_turno__hora(t, p_datos ->> 'hora_entrega', now());
  -- El relevo no obliga a parar las máquinas: la que sigue en marcha se divide en la hora de entrega.
  for e in select x.equipo_id, q.nombre from public.op_turno__tramos(t.id) x join public.equipos_planta q on q.id = x.equipo_id where x.en_marcha and x.hasta is null order by q.nombre loop
    if not coalesce(p_datos -> 'en_marcha', '[]') ? e.equipo_id::text then raise exception '% figura en marcha: confirme que continúa, o registre antes su parada o su fin.', e.nombre; end if;
    insert into public.turno_marcha (uid, turno_id, equipo_id, accion, ocurrido_en, nota) values (gen_random_uuid(), t.id, e.equipo_id, 'entrega', v_hora, 'Continúa en marcha al entregar el turno');
    perform public.op_turno__validar_marcha(t.id, e.equipo_id);
  end loop;
  insert into public.turno_relevos (uid, turno_id, hora_entrega, estado_linea, tareas, entrego_id)
  values (v_uid, t.id, v_hora, (select jsonb_object_agg(x, btrim(p_datos -> 'estado_linea' ->> x)) from unnest(array['equipos', 'materiales', 'silos', 'transito', 'calidad', 'mantenimiento']) x),
          (select coalesce(jsonb_agg(jsonb_build_object('texto', btrim(x ->> 'texto'), 'responsable', btrim(x ->> 'responsable'))), '[]') from jsonb_array_elements(coalesce(p_datos -> 'tareas', '[]')) x), p_jefe) returning id into v_id;
  return jsonb_build_object('estado', 'ok', 'id', v_id);
end $$;

create function public.op_relevo_recibir(p_relevo uuid, p_jefe uuid, p_pin text, p_conforme boolean, p_observacion text) returns jsonb
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare r public.turno_relevos; v_pin jsonb; v_obs text := nullif(btrim(coalesce(p_observacion, '')), '');
begin
  if not public.opera_planta() then raise exception 'Solo la cuenta de planta, producción o el administrador reciben el turno.' using errcode = '42501'; end if;
  if not public.control_activo('operacion_turno_v2') then raise exception 'Esta función todavía no está habilitada.'; end if;
  select * into r from public.turno_relevos where id = p_relevo for update;
  if r.id is null or r.anulado_en is not null then raise exception 'Esa entrega ya no está vigente: actualice la pantalla.'; end if;
  if r.recibido_en is not null then
    if r.recibio_id = p_jefe then return jsonb_build_object('estado', 'ok', 'repetido', true); end if;
    raise exception 'El turno ya fue recibido.';
  end if;
  if r.continua_en is not null then raise exception 'El mismo jefe ya continuó con el turno siguiente: no corresponde una recepción.'; end if;
  if p_conforme is null then raise exception 'Indique si recibe conforme o con observaciones.'; end if;
  if not p_conforme and coalesce(length(v_obs), 0) < 3 then raise exception 'Escriba las observaciones de la recepción.'; end if;
  if length(v_obs) > 500 then raise exception 'La observación va hasta 500 letras.'; end if;
  if p_jefe = r.entrego_id then raise exception 'Quien entregó no puede recibir su propio turno: firma el jefe entrante. Si usted sigue a cargo, use «Continuidad del mismo responsable».'; end if;
  v_pin := public.verificar_pin_jefe(p_jefe, p_pin);
  if v_pin ->> 'estado' <> 'ok' then return v_pin; end if;
  update public.turno_relevos set recibio_id = p_jefe, recibido_en = now(), recibido_por = auth.uid(), conforme = p_conforme, observacion = v_obs where id = r.id;
  return jsonb_build_object('estado', 'ok');
end $$;

-- Continuidad del mismo responsable: una sola persona, una sola firma, dos turnos independientes. Las máquinas que venían en
-- marcha siguen en el turno nuevo desde el mismo minuto: no se anota ninguna parada.
create function public.op_relevo_continuar(p_relevo uuid, p_turno uuid, p_jefe uuid, p_pin text, p_motivo text, p_hora text) returns jsonb
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare r public.turno_relevos; a public.turnos_planta; t public.turnos_planta; v_pin jsonb; v_hora timestamptz; e record; v_n integer := 0; v_motivo text := left(btrim(coalesce(p_motivo, '')), 300);
begin
  if not public.opera_planta() then raise exception 'Solo la cuenta de planta, producción o el administrador registran la continuidad.' using errcode = '42501'; end if;
  if not public.control_activo('operacion_turno_v2') then raise exception 'Esta función todavía no está habilitada.'; end if;
  select * into r from public.turno_relevos where id = p_relevo for update;
  if r.id is null or r.anulado_en is not null then raise exception 'Esa entrega ya no está vigente: actualice la pantalla.'; end if;
  if r.continua_en is not null then
    if r.continua_turno_id = p_turno and r.entrego_id = p_jefe then return jsonb_build_object('estado', 'ok', 'repetido', true); end if;
    raise exception 'La continuidad de esa entrega ya está registrada.';
  end if;
  if r.recibido_en is not null then raise exception 'El turno ya fue recibido por otro jefe.'; end if;
  if p_jefe is distinct from r.entrego_id then raise exception 'La continuidad la registra el mismo jefe que entregó. Otro jefe usa la recepción normal.'; end if;
  select * into a from public.turnos_planta where id = r.turno_id;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null or t.linea_id <> a.linea_id or t.abierto_en <= a.abierto_en
     or exists (select 1 from public.turnos_planta x where x.linea_id = a.linea_id and x.estado <> 'cancelado' and x.abierto_en > a.abierto_en and x.abierto_en < t.abierto_en) then
    raise exception 'La continuidad se registra en el turno siguiente de la misma línea: ábralo primero.';
  end if;
  if t.jefe_apertura_id is distinct from p_jefe then raise exception 'El turno siguiente lo abrió otro jefe: corresponde la recepción normal.'; end if;
  if public.turno_rechaza_eventos(t) is not null then raise exception '%', public.turno_rechaza_eventos(t); end if;
  if length(v_motivo) < 10 then raise exception 'Escriba por qué continúa el mismo responsable (al menos 10 letras).'; end if;
  if coalesce(btrim(p_hora), '') = '' then raise exception 'Escriba la hora real desde la que continúa.'; end if;
  v_hora := public.op_turno__hora(t, p_hora, now());
  v_pin := public.verificar_pin_jefe(p_jefe, p_pin);
  if v_pin ->> 'estado' <> 'ok' then return v_pin; end if;
  for e in select m.equipo_id, m.ocurrido_en from public.turno_marcha m where m.turno_id = a.id and m.accion = 'entrega' and m.anulado_en is null
             and not exists (select 1 from public.turno_marcha n where n.turno_id = t.id and n.equipo_id = m.equipo_id and n.anulado_en is null) loop
    insert into public.turno_marcha (uid, turno_id, equipo_id, accion, ocurrido_en, nota) values (gen_random_uuid(), t.id, e.equipo_id, 'continua', e.ocurrido_en, 'Continuidad del mismo responsable');
    perform public.op_turno__validar_marcha(t.id, e.equipo_id);
    v_n := v_n + 1;
  end loop;
  update public.turno_relevos set continua_turno_id = t.id, continua_motivo = v_motivo, continua_desde = v_hora, continua_en = now(), continua_por = auth.uid() where id = r.id;
  return jsonb_build_object('estado', 'ok', 'maquinas', v_n);
end $$;

-- La ratifica producción, gerencia o el administrador, con su propia cuenta: nunca la que registró la continuidad.
create function public.op_relevo_ratificar(p_relevo uuid, p_conforme boolean, p_nota text) returns jsonb
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare r public.turno_relevos; v_nota text := left(nullif(btrim(coalesce(p_nota, '')), ''), 300);
begin
  if not public.op_turno_configura() then raise exception 'La continuidad la ratifica producción, gerencia o el administrador.' using errcode = '42501'; end if;
  if not public.control_activo('operacion_turno_v2') then raise exception 'Esta función todavía no está habilitada.'; end if;
  select * into r from public.turno_relevos where id = p_relevo for update;
  if r.id is null or r.anulado_en is not null or r.continua_en is null then raise exception 'Esa continuidad no existe o ya no está vigente.'; end if;
  if r.ratificado_en is not null then raise exception 'La continuidad ya fue revisada.'; end if;
  if r.continua_por = auth.uid() then raise exception 'Usted registró esta continuidad: la ratifica otra persona autorizada.' using errcode = '42501'; end if;
  if p_conforme is null then raise exception 'Indique si ratifica o si observa la continuidad.'; end if;
  if not p_conforme and coalesce(length(v_nota), 0) < 3 then raise exception 'Escriba qué observa.'; end if;
  update public.turno_relevos set ratificado_en = now(), ratificado_por = auth.uid(), ratificado_conforme = p_conforme, ratificado_nota = v_nota where id = r.id;
  return jsonb_build_object('estado', 'ok');
end $$;

-- 6. Fotografías: primero se reserva el lugar, después sube el archivo y al final se confirma que llegó.
create function public.op_evidencia_reservar(p_turno uuid, p_datos jsonb) returns jsonb
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare t public.turnos_planta; e public.turno_evidencias; v_uid uuid; v_ref uuid; v_tomado timestamptz; v_bytes integer; v_tipo text := p_datos ->> 'tipo_archivo';
begin
  if not public.opera_planta() then raise exception 'Solo la cuenta de planta, producción o el administrador agregan fotografías.' using errcode = '42501'; end if;
  if not public.control_activo('operacion_turno_v2') then raise exception 'Esta función todavía no está habilitada.'; end if;
  begin
    v_uid := (p_datos ->> 'uid')::uuid; v_ref := nullif(p_datos ->> 'referencia_uid', '')::uuid; v_bytes := (p_datos ->> 'bytes')::integer; v_tomado := (p_datos ->> 'tomado_en')::timestamptz;
  exception when data_exception then raise exception 'La fotografía no se pudo preparar: vuelva a tomarla.'; end;
  if v_uid is null then raise exception 'Falta el identificador de la fotografía.'; end if;
  if coalesce(v_tipo, '') not in ('image/jpeg', 'image/png', 'image/webp') then raise exception 'La fotografía debe ser JPG, PNG o WebP.'; end if;
  if coalesce(v_bytes, 0) not between 1 and 5242880 then raise exception 'La fotografía pesa más de 5 MB.'; end if;
  if coalesce(p_datos ->> 'asunto', '') not in ('pesaje', 'diferencia', 'mantenimiento', 'incidencia', 'calidad', 'novedad', 'relevo') then raise exception 'Elija de qué es la fotografía.'; end if;
  perform pg_advisory_xact_lock(hashtextextended('evento_turno:' || v_uid::text, 0));
  select * into e from public.turno_evidencias where uid = v_uid;
  if e.id is not null then
    if e.registrado_por is distinct from auth.uid() then raise exception 'Esa fotografía la tomó otra cuenta: ingrese con ella para enviarla.' using errcode = '42501'; end if;
    return jsonb_build_object('estado', case when e.confirmado_en is null then 'pendiente' else 'confirmada' end, 'ruta', e.ruta);
  end if;
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if public.turno_rechaza_eventos(t) is not null then raise exception '%', public.turno_rechaza_eventos(t); end if;
  if v_ref is not null and not exists (select 1 from public.eventos_turno where uid = v_ref and turno_id = t.id union all select 1 from public.turno_marcha where uid = v_ref and turno_id = t.id
      union all select 1 from public.turno_controles where uid = v_ref and turno_id = t.id union all select 1 from public.turno_lista_apertura where uid = v_ref and turno_id = t.id) then
    raise exception 'El registro de esta fotografía todavía no llegó a la base: se enviará después de él.';
  end if;
  if (select count(*) from public.turno_evidencias where turno_id = t.id) >= 60 then raise exception 'El turno ya tiene 60 fotografías.'; end if;
  insert into public.turno_evidencias (uid, turno_id, referencia_uid, asunto, nota, ruta, tipo_archivo, bytes, tomado_en)
  values (v_uid, t.id, v_ref, p_datos ->> 'asunto', left(nullif(btrim(coalesce(p_datos ->> 'nota', '')), ''), 300),
          'evidencias-turno/' || t.id || '/' || v_uid || case v_tipo when 'image/png' then '.png' when 'image/webp' then '.webp' else '.jpg' end, v_tipo, v_bytes, least(coalesce(v_tomado, now()), now()))
  returning * into e;
  return jsonb_build_object('estado', 'pendiente', 'ruta', e.ruta);
end $$;

create function public.op_evidencia_confirmar(p_uid uuid) returns jsonb
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare e public.turno_evidencias;
begin
  if not public.opera_planta() then raise exception 'Sin permiso para confirmar la fotografía.' using errcode = '42501'; end if;
  select * into e from public.turno_evidencias where uid = p_uid and registrado_por = auth.uid() for update;
  if e.id is null then raise exception 'La fotografía no existe.'; end if;
  if not exists (select 1 from storage.objects o where o.bucket_id = 'erp' and o.name = e.ruta) then raise exception 'La fotografía todavía no llegó completa: se volverá a enviar.'; end if;
  update public.turno_evidencias set confirmado_en = coalesce(confirmado_en, now()) where id = e.id;
  return jsonb_build_object('estado', 'confirmada');
end $$;

create function public.op_evidencia_puede_subir(p_ruta text) returns boolean
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select public.opera_planta() and exists (select 1 from public.turno_evidencias e where e.ruta = p_ruta and e.registrado_por = auth.uid() and e.confirmado_en is null)
$$;
create policy evidencia_turno_subir on storage.objects for insert to authenticated
  with check (bucket_id = 'erp' and split_part(name, '/', 1) = 'evidencias-turno' and public.op_evidencia_puede_subir(name));
create policy evidencia_turno_leer on storage.objects for select to authenticated
  using (bucket_id = 'erp' and split_part(name, '/', 1) = 'evidencias-turno' and public.op_turno_ve());

-- 7. Catálogo de controles técnicos. Cambiar un rango cierra la versión anterior: las lecturas viejas conservan el suyo.
create function public.op_control_guardar(p_datos jsonb) returns jsonb
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare a public.controles_tecnicos; v_id uuid; v_reemplaza uuid; v_linea uuid; v_equipo uuid; v_min numeric; v_max numeric; v_frec integer; v_energia boolean;
begin
  if not public.op_turno_configura() then raise exception 'Los controles técnicos los configuran producción, gerencia o el administrador.' using errcode = '42501'; end if;
  begin
    v_reemplaza := nullif(p_datos ->> 'reemplaza_id', '')::uuid; v_linea := nullif(p_datos ->> 'linea_id', '')::uuid; v_equipo := nullif(p_datos ->> 'equipo_id', '')::uuid;
    v_min := nullif(p_datos ->> 'minimo', '')::numeric; v_max := nullif(p_datos ->> 'maximo', '')::numeric; v_frec := nullif(p_datos ->> 'frecuencia_min', '')::integer; v_energia := coalesce((p_datos ->> 'energia')::boolean, false);
  exception when data_exception then raise exception 'Hay un número mal escrito: revíselo.'; end;
  if not exists (select 1 from public.lineas_planta where id = v_linea and activo) then raise exception 'Elija la línea.'; end if;
  if v_equipo is not null and not exists (select 1 from public.equipos_planta where id = v_equipo and linea_id = v_linea and activo) then raise exception 'Esa máquina no es de la línea.'; end if;
  if v_energia and not exists (select 1 from public.equipos_planta where id = v_equipo and medidor_energia) then raise exception 'Esa máquina no tiene medidor de energía instalado.'; end if;
  if length(btrim(coalesce(p_datos ->> 'nombre', ''))) not between 2 and 80 then raise exception 'Escriba el parámetro (de 2 a 80 letras).'; end if;
  if length(btrim(coalesce(p_datos ->> 'unidad', ''))) not between 1 and 20 then raise exception 'Escriba la unidad.'; end if;
  if length(btrim(coalesce(p_datos ->> 'instrumento', ''))) not between 2 and 120 then raise exception 'Escriba el instrumento con que se mide.'; end if;
  if length(btrim(coalesce(p_datos ->> 'procedimiento', ''))) not between 3 and 200 then raise exception 'Escriba el procedimiento o documento que autoriza el control.'; end if;
  if v_frec is not null and v_frec not between 5 and 1440 then raise exception 'La frecuencia va de 5 a 1.440 minutos.'; end if;
  if v_min >= v_max then raise exception 'El mínimo debe ser menor que el máximo.'; end if;
  if v_reemplaza is not null then
    select * into a from public.controles_tecnicos where id = v_reemplaza for update;
    if a.id is null or a.vigente_hasta is not null then raise exception 'Ese control ya cambió: actualice la pantalla.'; end if;
    update public.controles_tecnicos set vigente_hasta = now(), retirado_por = auth.uid(), motivo_retiro = 'Reemplazado por una versión nueva' where id = a.id;
  end if;
  insert into public.controles_tecnicos (linea_id, equipo_id, producto_id, nombre, unidad, instrumento, procedimiento, frecuencia_min, minimo, maximo, energia, reemplaza_id)
  values (v_linea, v_equipo, nullif(p_datos ->> 'producto_id', '')::uuid, btrim(p_datos ->> 'nombre'), btrim(p_datos ->> 'unidad'), btrim(p_datos ->> 'instrumento'), btrim(p_datos ->> 'procedimiento'), v_frec, v_min, v_max, v_energia, a.id) returning id into v_id;
  return jsonb_build_object('estado', 'ok', 'id', v_id);
end $$;
create function public.op_control_retirar(p_id uuid, p_motivo text) returns jsonb
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
begin
  if not public.op_turno_configura() then raise exception 'Los controles técnicos los configuran producción, gerencia o el administrador.' using errcode = '42501'; end if;
  if length(btrim(coalesce(p_motivo, ''))) < 5 then raise exception 'Escriba por qué se retira (al menos 5 letras).'; end if;
  update public.controles_tecnicos set vigente_hasta = now(), retirado_por = auth.uid(), motivo_retiro = left(btrim(p_motivo), 300) where id = p_id and vigente_hasta is null;
  if not found then raise exception 'Ese control ya no está vigente.'; end if;
  return jsonb_build_object('estado', 'ok');
end $$;
create function public.op_controles_lista() returns jsonb
language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
begin
  if not public.op_turno_ve() then raise exception 'Sin permiso para ver los controles técnicos.' using errcode = '42501'; end if;
  return (select coalesce(jsonb_agg(to_jsonb(c) - 'creado_por' - 'retirado_por' || jsonb_build_object('linea', l.nombre, 'equipo', q.nombre, 'creado_por', u.nombre) order by l.orden, c.vigente_hasta is not null, c.nombre, c.vigente_desde desc), '[]')
            from public.controles_tecnicos c join public.lineas_planta l on l.id = c.linea_id left join public.equipos_planta q on q.id = c.equipo_id left join public.usuarios u on u.id = c.creado_por);
end $$;

-- 7b. Factor operativo del turno y de dónde salió. El turno conserva el que regía al abrirlo, aunque después cambie el de la línea.
create function public.op_turno__factor(t public.turnos_planta) returns jsonb
language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare l public.lineas_planta; v numeric; c record;
begin
  select * into l from public.lineas_planta where id = t.linea_id;
  if l.registro_produccion <> 'estimado' then return null; end if;
  v := coalesce(t.factor_capacidad, l.factor_capacidad);
  select * into c from (
    select 'corte_quincenal' as origen, q.aprobado_en as desde, q.factor_aprobado as valor from public.cortes_quincena q where q.linea_id = l.id and q.aprobado_en is not null and q.factor_aprobado is not null and q.aprobado_en <= t.abierto_en
    union all
    select 'cierre_de_lote', h.resuelto_en, round(h.real / nullif(coalesce((h.detalle ->> 'capacidad_kg_h')::numeric, l.capacidad_kg_h), 0), 2) from public.historial_factores h where h.linea_id = l.id and h.factor = 'kg_h' and h.estado = 'aplicado' and h.resuelto_en <= t.abierto_en) x
   order by x.desde desc limit 1;
  return jsonb_build_object('valor', v, 'fijado', t.factor_capacidad is not null, 'linea', l.factor_capacidad,
    'origen', case when c.origen is not null and round(c.valor, 2) = round(v, 2) then c.origen else 'configuracion' end, 'desde', case when c.origen is not null and round(c.valor, 2) = round(v, 2) then c.desde end);
end $$;

-- 8. Lectura de un turno, en una sola consulta.
create function public.op_turno_ver(p_turno uuid) returns jsonb
language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare t public.turnos_planta; v_prev uuid; w record;
begin
  if not public.op_turno_ve() then raise exception 'Sin permiso para ver la operación del turno.' using errcode = '42501'; end if;
  if not public.control_activo('operacion_turno_v2') then return jsonb_build_object('activo', false); end if;
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  select * into w from public.ventana_turno(t.id);
  select o.id into v_prev from public.turnos_planta o where o.linea_id = t.linea_id and o.id <> t.id and o.estado <> 'cancelado' and o.abierto_en < t.abierto_en order by o.abierto_en desc limit 1;
  return jsonb_build_object('activo', true, 'ahora', now(), 'inicio', w.inicio, 'fin', w.fin,
    'puede', public.opera_planta() and public.turno_rechaza_eventos(t) is null,
    'conteo_abierto', public.opera_planta() and exists (select 1 from public.conteos_corte where estado = 'abierto'),
    'factor', public.op_turno__factor(t),
    'equipos', (select coalesce(jsonb_agg(jsonb_build_object('id', q.id, 'nombre', q.nombre, 'capacidad_kg_h', q.capacidad_kg_h, 'medidor_energia', q.medidor_energia,
        'horas_cierre', (select jsonb_build_object('horas', h.horas, 'origen', h.origen) from public.horas_efectivas_turno h where h.turno_id = t.id and h.equipo_id = q.id),
        'recibida_en', (select e.ocurrido_en from public.turno_marcha e where e.turno_id = v_prev and e.equipo_id = q.id and e.accion = 'entrega' and e.anulado_en is null)) order by q.nombre), '[]')
        from public.equipos_planta q join public.lineas_planta l on l.id = q.linea_id where q.linea_id = t.linea_id and q.activo and (l.registro_produccion <> 'estimado' or coalesce(q.capacidad_kg_h, 0) > 0)),
    'marcha', (select coalesce(jsonb_agg(jsonb_build_object('uid', m.uid, 'equipo_id', m.equipo_id, 'equipo', q.nombre, 'accion', m.accion, 'ocurrido_en', m.ocurrido_en, 'motivo', v.nombre, 'motivo_id', m.motivo_id, 'parada_tipo', m.parada_tipo, 'nota', m.nota,
        'corrige_uid', c.uid, 'antes_en', c.ocurrido_en, 'antes_accion', c.accion, 'justificacion', c.motivo_anulacion, 'registrado_en', m.registrado_en, 'por', u.nombre, 'anulado_en', m.anulado_en, 'anulado_por', x.nombre, 'motivo_anulacion', m.motivo_anulacion) order by m.ocurrido_en, m.registrado_en), '[]')
        from public.turno_marcha m join public.equipos_planta q on q.id = m.equipo_id left join public.motivos_planta v on v.id = m.motivo_id left join public.turno_marcha c on c.id = m.corrige_id
        left join public.usuarios u on u.id = m.registrado_por left join public.usuarios x on x.id = m.anulado_por where m.turno_id = t.id),
    'etapas', (select coalesce(jsonb_agg(jsonb_build_object('id', e.id, 'nombre', e.nombre,
        'heredado', (select jsonb_build_object('kg', coalesce(d.kg, z.kg), 'metodo', d.metodo, 'fundamento', d.fundamento, 'ocurrido_en', d.ocurrido_en, 'turno_id', v_prev,
              'turno', (select coalesce(p.nombre || ' · ', '') || to_char(o.fecha, 'DD/MM/YYYY') from public.turnos_planta o left join public.turnos_plantilla p on p.id = o.turno_id where o.id = v_prev),
              'jefe', (select j.nombre from public.turnos_planta o join public.jefes_turno j on j.id = coalesce(o.jefe_cierre_id, o.jefe_apertura_id) where o.id = v_prev)) from (select 1) uno
            left join public.en_proceso_turno z on z.turno_id = v_prev and z.etapa_id = e.id and z.momento = 'cierre'
            left join public.turno_en_proceso d on d.turno_id = v_prev and d.etapa_id = e.id and d.momento = 'cierre' and d.anulado_en is null where z.kg is not null or d.id is not null),
        'declarado', (select coalesce(jsonb_object_agg(d.momento, jsonb_build_object('uid', d.uid, 'metodo', d.metodo, 'kg', d.kg, 'fundamento', d.fundamento, 'ocurrido_en', d.ocurrido_en, 'registrado_en', d.registrado_en, 'por', u.nombre)), '{}')
            from public.turno_en_proceso d left join public.usuarios u on u.id = d.registrado_por where d.turno_id = t.id and d.etapa_id = e.id and d.anulado_en is null)) order by e.orden), '[]')
        from public.etapas_planta e where e.linea_id = t.linea_id and e.activo and coalesce(e.en_proceso, true)),
    'controles', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'nombre', c.nombre, 'equipo', q.nombre, 'unidad', c.unidad, 'instrumento', c.instrumento, 'procedimiento', c.procedimiento, 'frecuencia_min', c.frecuencia_min,
        'minimo', c.minimo, 'maximo', c.maximo, 'energia', c.energia, 'vigente_desde', c.vigente_desde) order by c.nombre, q.nombre), '[]')
        from public.controles_tecnicos c left join public.equipos_planta q on q.id = c.equipo_id where c.linea_id = t.linea_id and c.vigente_desde <= coalesce(t.cerrado_en, now()) and (c.vigente_hasta is null or c.vigente_hasta > coalesce(t.cerrado_en, now()))),
    'lecturas', (select coalesce(jsonb_agg(jsonb_build_object('uid', d.uid, 'control_id', d.control_id, 'nombre', c.nombre, 'equipo', q.nombre, 'unidad', c.unidad, 'instrumento', c.instrumento, 'valor', d.valor, 'minimo', d.minimo, 'maximo', d.maximo, 'fuera', d.fuera, 'nota', d.nota,
        'ocurrido_en', d.ocurrido_en, 'registrado_en', d.registrado_en, 'por', u.nombre, 'anulado_en', d.anulado_en, 'motivo_anulacion', d.motivo_anulacion) order by d.ocurrido_en), '[]')
        from public.turno_controles d join public.controles_tecnicos c on c.id = d.control_id left join public.equipos_planta q on q.id = c.equipo_id left join public.usuarios u on u.id = d.registrado_por where d.turno_id = t.id),
    'lista', (select jsonb_build_object('uid', a.uid, 'puntos', a.puntos, 'observaciones', a.observaciones, 'ocurrido_en', a.ocurrido_en, 'registrado_en', a.registrado_en, 'por', u.nombre)
        from public.turno_lista_apertura a left join public.usuarios u on u.id = a.registrado_por where a.turno_id = t.id and a.anulado_en is null),
    'evidencias', (select coalesce(jsonb_agg(jsonb_build_object('uid', e.uid, 'referencia_uid', e.referencia_uid, 'asunto', e.asunto, 'nota', e.nota, 'tomado_en', e.tomado_en, 'por', u.nombre, 'confirmada', e.confirmado_en is not null) order by e.tomado_en), '[]')
        from public.turno_evidencias e left join public.usuarios u on u.id = e.registrado_por where e.turno_id = t.id),
    'relevo', public.op_turno__relevo(t.id), 'relevo_anterior', public.op_turno__relevo(v_prev));
end $$;

create function public.op_turno__relevo(p_turno uuid) returns jsonb
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select jsonb_build_object('id', r.id, 'turno_id', r.turno_id, 'estado_linea', r.estado_linea, 'tareas', r.tareas, 'entrego_id', r.entrego_id, 'entrego', a.nombre, 'hora_entrega', r.hora_entrega, 'entregado_en', r.entregado_en,
                            'recibio', b.nombre, 'recibido_en', r.recibido_en, 'conforme', r.conforme, 'observacion', r.observacion,
                            'continuidad', case when r.continua_en is not null then jsonb_build_object('turno_id', r.continua_turno_id, 'motivo', r.continua_motivo, 'desde', r.continua_desde, 'registrado_en', r.continua_en, 'por', c.nombre,
                                'ratificado_en', r.ratificado_en, 'ratifico', d.nombre, 'ratificado_conforme', r.ratificado_conforme, 'ratificado_nota', r.ratificado_nota,
                                'puede_ratificar', public.op_turno_configura() and r.ratificado_en is null and r.continua_por is distinct from auth.uid()) end)
    from public.turno_relevos r join public.jefes_turno a on a.id = r.entrego_id left join public.jefes_turno b on b.id = r.recibio_id
    left join public.usuarios c on c.id = r.continua_por left join public.usuarios d on d.id = r.ratificado_por where r.turno_id = p_turno and r.anulado_en is null
$$;

-- 9. Efecto en cada lote y silo. Solo producción, gerencia y el administrador; con un conteo físico abierto, quien puede contar no ve saldos.
create function public.op_turno_movimientos(p_turno uuid) returns jsonb
language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
begin
  if not public.op_turno_ve() then raise exception 'Sin permiso para ver la operación del turno.' using errcode = '42501'; end if;
  if not public.op_turno_configura() then return jsonb_build_object('visible', false, 'motivo', 'permiso'); end if;
  if public.opera_planta() and exists (select 1 from public.conteos_corte where estado = 'abierto') then return jsonb_build_object('visible', false, 'motivo', 'conteo'); end if;
  -- Conciliación: lo que dice cada registro frente a lo que movió en los lotes. Un consumo tiene un solo movimiento neto.
  return jsonb_build_object('visible', true,
    'conciliacion', (select coalesce(jsonb_agg(jsonb_build_object('tipo', x.tipo, 'clase', x.clase, 'calculado', x.calculado, 'registros', x.n, 'registrado_kg', x.kg, 'movido_kg', x.movido, 'diferencia_kg', x.kg - x.movido) order by x.tipo, x.clase, x.calculado), '[]')
        from (select e.tipo, e.clase, coalesce(e.asiento_estimado, false) as calculado, count(*) as n, sum(e.kg) as kg,
                     sum(coalesce((select case when e.tipo = 'consumo' then -sum(m.kg) else sum(m.kg) end from public.movimientos_lote m where m.evento_turno_id = e.id), 0)) as movido
                from public.eventos_turno e where e.turno_id = p_turno and e.anulado_en is null and e.tipo in ('consumo', 'llenado') group by 1, 2, 3) x),
    'anulados_sin_devolver', (select count(*) from public.eventos_turno e where e.turno_id = p_turno and e.anulado_en is not null and coalesce((select sum(m.kg) from public.movimientos_lote m where m.evento_turno_id = e.id), 0) <> 0),
    'lotes', (select coalesce(jsonb_agg(jsonb_build_object('lote', l.codigo, 'silo', s.codigo, 'producto', p.nombre, 'estado', l.estado, 'antes_kg', l.saldo_kg - x.kg, 'aplicado_kg', x.kg, 'saldo_kg', l.saldo_kg) order by s.codigo nulls last, l.codigo), '[]')
      from (select m.lote_id, sum(m.kg) as kg from public.movimientos_lote m join public.eventos_turno e on e.id = m.evento_turno_id where e.turno_id = p_turno group by m.lote_id) x
      join public.lotes_producidos l on l.id = x.lote_id join public.productos p on p.id = l.producto_id left join public.silos s on s.id = l.silo_id where abs(x.kg) > 0));
end $$;

-- 10. Las dos líneas, para la entrada y para la supervisión de solo lectura.
create function public.op_lineas_ahora() returns jsonb
language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
begin
  if not public.op_turno_ve() then raise exception 'Sin permiso para ver la operación del turno.' using errcode = '42501'; end if;
  if not public.control_activo('operacion_turno_v2') then return jsonb_build_object('activo', false); end if;
  return jsonb_build_object('activo', true, 'ahora', now(), 'lineas', (select coalesce(jsonb_agg(jsonb_build_object('linea_id', l.id, 'linea', l.nombre, 'estimada', l.registro_produccion = 'estimado', 'turno_id', t.id, 'turno', p.nombre, 'jefe', j.nombre,
      'inicio', (select w.inicio from public.ventana_turno(t.id) w), 'fin', (select w.fin from public.ventana_turno(t.id) w), 'abierto_en', t.abierto_en,
      'maquinas', (select coalesce(jsonb_agg(jsonb_build_object('nombre', q.nombre, 'estado', case when u.accion is null then 'desconocido' when u.accion = 'parada' then 'parada' when u.accion in ('fin', 'entrega') then 'terminada' else 'marcha' end, 'desde', u.ocurrido_en, 'motivo', v.nombre) order by q.nombre), '[]')
          from public.equipos_planta q left join lateral (select m.accion, m.ocurrido_en, m.motivo_id from public.turno_marcha m where m.turno_id = t.id and m.equipo_id = q.id and m.anulado_en is null order by m.ocurrido_en desc limit 1) u on true
          left join public.motivos_planta v on v.id = u.motivo_id where t.id is not null and q.linea_id = l.id and q.activo and (l.registro_produccion <> 'estimado' or coalesce(q.capacidad_kg_h, 0) > 0)),
      'parada_linea', (select jsonb_build_object('desde', e.parada_inicio, 'motivo', v.nombre) from public.eventos_turno e left join public.motivos_planta v on v.id = e.motivo_id where e.turno_id = t.id and e.tipo = 'parada' and e.parada_inicio is not null and e.parada_fin is null and e.anulado_en is null order by e.parada_inicio desc limit 1),
      'ultimo_registro', greatest(t.abierto_en, (select max(e.registrado_en) from public.eventos_turno e where e.turno_id = t.id), (select max(m.registrado_en) from public.turno_marcha m where m.turno_id = t.id), (select max(d.registrado_en) from public.turno_controles d where d.turno_id = t.id)),
      'sin_ratificar', (select count(*) from public.turno_relevos r join public.turnos_planta o on o.id = r.turno_id where o.linea_id = l.id and r.anulado_en is null and r.continua_en is not null and r.ratificado_en is null),
      'por_ratificar', (select coalesce(jsonb_agg(jsonb_build_object('relevo_id', r.id, 'turno_id', r.continua_turno_id, 'jefe', a.nombre, 'motivo', r.continua_motivo, 'desde', r.continua_desde, 'registrado_en', r.continua_en, 'por', c.nombre, 'puede', public.op_turno_configura() and r.continua_por is distinct from auth.uid()) order by r.continua_en), '[]')
          from public.turno_relevos r join public.turnos_planta o on o.id = r.turno_id join public.jefes_turno a on a.id = r.entrego_id left join public.usuarios c on c.id = r.continua_por where o.linea_id = l.id and r.anulado_en is null and r.continua_en is not null and r.ratificado_en is null),
      'recepcion_pendiente', (select jsonb_build_object('turno_id', r.turno_id, 'entrego', a.nombre, 'hora_entrega', r.hora_entrega, 'entregado_en', r.entregado_en) from public.turno_relevos r join public.turnos_planta o on o.id = r.turno_id join public.jefes_turno a on a.id = r.entrego_id
          where o.linea_id = l.id and r.anulado_en is null and r.recibido_en is null and r.continua_en is null order by r.entregado_en desc limit 1)) order by l.orden), '[]')
      from public.lineas_planta l left join public.turnos_planta t on t.linea_id = l.id and t.estado = 'abierto' left join public.turnos_plantilla p on p.id = t.turno_id left join public.jefes_turno j on j.id = t.jefe_apertura_id where l.activo));
end $$;

-- 10b. Incorporar un ingrediente: el consumo de siempre y su método, en una sola operación. No hay otro descuento.
create function public.op_ingrediente_registrar(p_turno uuid, p_evento jsonb, p_metodo jsonb) returns jsonb
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare v jsonb; v_id uuid; v_kg numeric;
begin
  if not public.opera_planta() then raise exception 'Solo la cuenta de planta, producción o el administrador registran en el turno.' using errcode = '42501'; end if;
  if not public.control_activo('operacion_turno_v2') then raise exception 'Esta función todavía no está habilitada.'; end if;
  if nullif(p_evento ->> 'usuario', '') is not null and p_evento ->> 'usuario' is distinct from auth.uid()::text then
    raise exception 'Este registro lo anotó otra cuenta: ingrese con ella para enviarlo.' using errcode = '42501';
  end if;
  if coalesce(p_evento ->> 'tipo', '') <> 'consumo' then raise exception 'Ese registro no es un consumo.'; end if;
  v := public.op_corte_retener(p_turno, p_evento, p_metodo);
  if (v ->> 'retenido')::boolean then return v || jsonb_build_object('estado', case when v ->> 'estado' = 'repetido' then 'repetido' else 'ok' end); end if;
  v := public.registrar_evento_turno(p_turno, p_evento - 'usuario' - 'dispositivo' - 'anotado_en' - 'recuperado');
  v_id := (v ->> 'evento_id')::uuid;
  select kg into v_kg from public.eventos_turno where id = v_id and turno_id = p_turno and tipo = 'consumo' and anulado_en is null;
  -- Un envío repetido de algo ya anulado no lo revive ni le cambia el método.
  if v_kg is not null then
    perform public.consumo__guardar_metodo(v_id, v_kg, p_metodo);
    perform public.op_turno__origen(p_turno, (p_evento ->> 'uid')::uuid, p_evento);
  end if;
  return v;
end $$;

-- 10c. HIS-EXT del turno. Cuatro estados que no se confunden: sin declaración nunca es «cero». El saldo del silo va aparte del
-- consumo del turno, y no se informa a quien opera la planta mientras hay un conteo físico abierto.
create function public.op_turno__his_ext(p_turno uuid, p_estimado jsonb default null) returns jsonb
language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare t public.turnos_planta; e jsonb := p_estimado; v_kg numeric; v_sin numeric; v_n integer; v_pend numeric; c record; v_estado text;
begin
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null or not public.his_ext_por_registro(t.linea_id, t.abierto_en) then return jsonb_build_object('estado', 'no_aplica'); end if;
  if e is null then e := public.calcular_estimado_turno(t.id); end if;
  select coalesce(sum(x.kg), 0), count(*), coalesce(sum(x.kg) filter (where coalesce(public.consumo__metodo(x.id), 'sin_respaldo') = 'sin_respaldo'), 0) into v_kg, v_n, v_sin
    from public.eventos_turno x where x.turno_id = t.id and x.tipo = 'consumo' and x.clase = 'subproducto' and x.anulado_en is null and not coalesce(x.asiento_estimado, false);
  v_pend := coalesce((e -> 'his_ext_registro' ->> 'pendiente_kg')::numeric, 0);
  select k.nota, k.registrado_en, u.nombre as por into c from public.turno_his_ext_confirmaciones k left join public.usuarios u on u.id = k.registrado_por where k.turno_id = t.id and k.anulado_en is null;
  v_estado := case when v_sin > 0 then 'sin_respaldo'
                   when v_n = 0 and c.registrado_en is not null then 'no_utilizado'
                   when v_n > 0 and (c.registrado_en is not null or v_pend = 0) then 'confirmado'
                   else 'pendiente' end;
  return jsonb_build_object('estado', v_estado, 'parcial', v_n > 0 and v_estado = 'pendiente', 'consumo_kg', case when v_n > 0 then v_kg end, 'registros', v_n, 'sin_respaldo_kg', nullif(v_sin, 0),
    'confirmado_por', c.por, 'confirmado_en', c.registrado_en, 'nota', c.nota)
    || case when public.opera_planta() and exists (select 1 from public.conteos_corte where estado = 'abierto') then jsonb_build_object('saldo_kg', null, 'saldo_oculto', true)
            else jsonb_build_object('saldo_kg', round(public.his_ext__saldo_turno(t.id), 1), 'saldo_oculto', false) end;
end $$;

-- 10d. Paradas y desempeño. El reloj del turno se corta en cada cambio y cada minuto cae en una sola clase: los tiempos
-- superpuestos no se suman dos veces. No calcula un OEE: dice qué mediciones faltan. Lectura prevista para los indicadores industriales.
create function public.op_turno__clases(p_turno uuid)
returns table (desde timestamptz, hasta timestamptz, minutos numeric, clase text, en_marcha integer, paradas integer, sin_registro integer, equivalente_min numeric)
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  with t as (select x.id, x.linea_id, coalesce(x.cerrado_en, now()) as fin from public.turnos_planta x where x.id = p_turno),
  eq as (select q.id, coalesce(q.capacidad_kg_h, 0)::numeric as cap from public.equipos_planta q join t on q.linea_id = t.linea_id join public.lineas_planta l on l.id = q.linea_id where q.activo and (l.registro_produccion <> 'estimado' or coalesce(q.capacidad_kg_h, 0) > 0)),
  tr as (select m.equipo_id, m.en_marcha, m.desde, least(coalesce(m.hasta, t.fin), t.fin) as hasta from public.op_turno__tramos(p_turno) m cross join t),
  -- Paradas registradas en la bitácora: de toda la línea (sin equipo) o de una máquina.
  ev as (select e.equipo_id, e.parada_inicio as desde, least(coalesce(e.parada_fin, t.fin), t.fin) as hasta from public.eventos_turno e join t on e.turno_id = t.id where e.tipo = 'parada' and e.parada_inicio is not null and e.anulado_en is null),
  c as (select x.en, lead(x.en) over (order by x.en) as sigue from (select tr.desde as en from tr union select tr.hasta from tr union select ev.desde from ev union select ev.hasta from ev) x),
  s as (select c.en, c.sigue, exists (select 1 from ev where ev.equipo_id is null and ev.desde < c.sigue and ev.hasta > c.en) as linea,
               count(*) filter (where g.estado = 'parada')::integer as paradas, count(*) filter (where g.estado = 'marcha')::integer as marcha, count(*) filter (where g.estado is null)::integer as nada, count(*)::integer as todas,
               sum(eq.cap) as cap, coalesce(sum(eq.cap) filter (where g.estado = 'parada'), 0) as cap_parada
          from c cross join eq
          left join lateral (select case when exists (select 1 from ev where ev.equipo_id = eq.id and ev.desde < c.sigue and ev.hasta > c.en) then 'parada'
                                         else (select case when tr.en_marcha then 'marcha' else 'parada' end from tr where tr.equipo_id = eq.id and tr.desde < c.sigue and tr.hasta > c.en limit 1) end as estado) g on true
         where c.sigue > c.en group by 1, 2)
  select s.en, s.sigue, extract(epoch from s.sigue - s.en) / 60, k.clase, case when s.linea then 0 else s.marcha end, case when s.linea then s.todas else s.paradas end, case when s.linea then 0 else s.nada end,
         extract(epoch from s.sigue - s.en) / 60 * case when k.clase = 'total' then 1 when s.cap > 0 then s.cap_parada / s.cap else s.paradas::numeric / s.todas end
    from s cross join lateral (select case when s.linea or (s.todas = 1 and s.paradas = 1) then 'total' when s.paradas >= 2 then 'simultanea' when s.paradas = 1 then 'individual' when s.nada > 0 then 'sin_registro' else 'marcha' end as clase) k
$$;
create function public.op_turno_desempeno(p_turno uuid) returns jsonb
language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare t public.turnos_planta; l public.lineas_planta; v jsonb; v_falta jsonb := '[]'; v_eq integer; v_mudas text; v_abiertas integer;
begin
  if not public.op_turno_ve() then raise exception 'Sin permiso para ver la operación del turno.' using errcode = '42501'; end if;
  if not public.control_activo('operacion_turno_v2') then return jsonb_build_object('activo', false); end if;
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  select * into l from public.lineas_planta where id = t.linea_id;
  select count(*), string_agg(q.nombre, ', ' order by q.nombre) filter (where not exists (select 1 from public.turno_marcha m where m.turno_id = t.id and m.equipo_id = q.id and m.anulado_en is null)) into v_eq, v_mudas
    from public.equipos_planta q where q.linea_id = t.linea_id and q.activo and (l.registro_produccion <> 'estimado' or coalesce(q.capacidad_kg_h, 0) > 0);
  select jsonb_build_object('desde', min(c.desde), 'hasta', max(c.hasta), 'observado_min', round(coalesce(sum(c.minutos), 0), 1),
      'marcha_completa_min', round(coalesce(sum(c.minutos) filter (where c.clase = 'marcha'), 0), 1), 'parada_individual_min', round(coalesce(sum(c.minutos) filter (where c.clase = 'individual'), 0), 1),
      'parada_simultanea_min', round(coalesce(sum(c.minutos) filter (where c.clase = 'simultanea'), 0), 1), 'parada_total_min', round(coalesce(sum(c.minutos) filter (where c.clase = 'total'), 0), 1),
      'sin_registro_min', round(coalesce(sum(c.minutos) filter (where c.clase = 'sin_registro'), 0), 1),
      -- Sin ninguna máquina en marcha, venga de una parada de la línea o de paradas individuales a la vez.
      'linea_detenida_min', round(coalesce(sum(c.minutos) filter (where c.en_marcha = 0 and c.paradas = v_eq), 0), 1),
      -- Minutos con parte de la capacidad detenida y su equivalente en minutos de línea completa.
      'capacidad_reducida_min', round(coalesce(sum(c.minutos) filter (where c.en_marcha > 0 and c.paradas > 0), 0), 1), 'capacidad_reducida_equivalente_min', round(coalesce(sum(c.equivalente_min) filter (where c.en_marcha > 0 and c.paradas > 0), 0), 1),
      'intervalos', coalesce(jsonb_agg(jsonb_build_object('desde', c.desde, 'hasta', c.hasta, 'minutos', round(c.minutos, 1), 'clase', c.clase, 'en_marcha', c.en_marcha, 'paradas', c.paradas, 'sin_registro', c.sin_registro) order by c.desde), '[]'))
    into v from public.op_turno__clases(t.id) c;
  select count(*) into v_abiertas from public.eventos_turno e where e.turno_id = t.id and e.tipo = 'parada' and e.anulado_en is null and e.parada_inicio is null;
  if v_eq = 0 then v_falta := v_falta || to_jsonb('la línea no tiene máquinas configuradas'::text); end if;
  if v_mudas is not null then v_falta := v_falta || to_jsonb('falta anotar la marcha de ' || v_mudas); end if;
  if v_abiertas > 0 then v_falta := v_falta || to_jsonb(v_abiertas || ' paradas sin hora de inicio: no se pueden ubicar en el reloj'); end if;
  if l.registro_produccion = 'estimado' then
    v_falta := v_falta || to_jsonb(array['las horas son declaradas: los horómetros siguen en pruebas', 'la producción es estimada: falta una medición por extrusora', 'faltan la velocidad real y la producción conforme del turno']);
  else v_falta := v_falta || to_jsonb(array['las horas de marcha son declaradas, sin horómetro', 'falta la velocidad de referencia aprobada de cada máquina', 'el producto no conforme se cierra por día, no por turno']);
  end if;
  return jsonb_build_object('activo', true, 'version', 1, 'turno_id', t.id, 'linea_id', t.linea_id, 'maquinas', v_eq, 'abierto', t.estado = 'abierto', 'paradas_sin_hora', v_abiertas) || v
    || jsonb_build_object('oee', jsonb_build_object('definitivo', false, 'valor', null, 'faltan', v_falta));
end $$;

-- 10e. Corte de inventario. Un consumo o una merma que ocurrió antes del corte y llega después queda recibido con todos sus
-- datos, sin tocar existencias: el conteo ya conciliado no cambia solo.
create function public.op_corte__de(p_ocurrido timestamptz) returns uuid
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select c.id from public.conteos_corte c where c.estado in ('abierto', 'cerrado') and p_ocurrido <= c.corte and now() > c.corte order by c.corte desc limit 1
$$;
create function public.op_corte_retener(p_turno uuid, p_evento jsonb, p_metodo jsonb default null) returns jsonb
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare t public.turnos_planta; v_uid uuid; v_disp uuid; v_anotado timestamptz; v_hora timestamptz; v_conteo uuid; v_kg numeric;
begin
  if not public.opera_planta() then raise exception 'Solo la cuenta de planta, producción o el administrador registran en el turno.' using errcode = '42501'; end if;
  if not public.control_activo('operacion_turno_v2') or coalesce(p_evento ->> 'tipo', '') not in ('consumo', 'merma') then return jsonb_build_object('retenido', false); end if;
  if nullif(p_evento ->> 'usuario', '') is not null and p_evento ->> 'usuario' is distinct from auth.uid()::text then raise exception 'Este registro lo anotó otra cuenta: ingrese con ella para enviarlo.' using errcode = '42501'; end if;
  begin
    v_uid := (p_evento ->> 'uid')::uuid; v_disp := nullif(p_evento ->> 'dispositivo', '')::uuid; v_anotado := least(nullif(p_evento ->> 'anotado_en', '')::timestamptz, now()); v_kg := (p_evento ->> 'kg')::numeric;
  exception when data_exception then return jsonb_build_object('retenido', false); end;   -- el registro normal explica el dato mal escrito
  if v_uid is null or coalesce(v_kg, 0) <= 0 then return jsonb_build_object('retenido', false); end if;
  perform pg_advisory_xact_lock(hashtextextended('evento_turno:' || v_uid::text, 0));
  if exists (select 1 from public.turno_por_regularizar where uid = v_uid) then return jsonb_build_object('retenido', true, 'estado', 'repetido'); end if;
  if exists (select 1 from public.eventos_turno where uid = v_uid) then return jsonb_build_object('retenido', false); end if;
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null or public.turno_rechaza_eventos(t) is not null then return jsonb_build_object('retenido', false); end if;
  v_hora := public.op_turno__hora(t, p_evento ->> 'hora_real', v_anotado);
  v_conteo := public.op_corte__de(v_hora);
  if v_conteo is null then return jsonb_build_object('retenido', false); end if;
  insert into public.turno_por_regularizar (uid, turno_id, conteo_id, evento, metodo, ocurrido_en, anotado_en, dispositivo)
  values (v_uid, t.id, v_conteo, p_evento - 'usuario' - 'dispositivo' - 'anotado_en' - 'recuperado', p_metodo, v_hora, v_anotado, v_disp);
  perform public.op_turno__origen(t.id, v_uid, p_evento);
  return jsonb_build_object('retenido', true, 'estado', 'ok');
end $$;
-- Decide otra persona, con el conteo ya cerrado: aplicarlo (sale de existencias una vez), darlo por incluido en lo contado o descartarlo.
create function public.op_corte_regularizar(p_id uuid, p_decision text, p_motivo text) returns jsonb
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare r public.turno_por_regularizar; v jsonb; v_id uuid; v_kg numeric; v_motivo text := btrim(coalesce(p_motivo, ''));
begin
  if not public.op_turno_configura() then raise exception 'La regularización la deciden producción, gerencia o el administrador.' using errcode = '42501'; end if;
  if not public.control_activo('operacion_turno_v2') then raise exception 'Esta función todavía no está habilitada.'; end if;
  select * into r from public.turno_por_regularizar where id = p_id for update;
  if r.id is null then raise exception 'Ese registro no existe.'; end if;
  if r.decision is not null then raise exception 'Ese registro ya fue regularizado: actualice la pantalla.'; end if;
  if r.registrado_por = auth.uid() then raise exception 'Usted envió este registro: lo decide otra persona autorizada.' using errcode = '42501'; end if;
  if (select estado from public.conteos_corte where id = r.conteo_id) = 'abierto' then raise exception 'El conteo físico sigue abierto: se regulariza cuando se cierre.'; end if;
  if p_decision is null or p_decision not in ('aplicar', 'incluido', 'descartar') then raise exception 'Elija qué hacer con el registro.'; end if;
  if length(v_motivo) not between 10 and 500 then raise exception 'Escriba cómo se comparó con el conteo (de 10 a 500 letras).'; end if;
  if p_decision = 'aplicar' then
    if not public.opera_planta() then raise exception 'Aplicarlo a existencias corresponde a producción o al administrador.' using errcode = '42501'; end if;
    v := public.registrar_evento_turno(r.turno_id, r.evento || jsonb_build_object('hora_real', to_char(r.ocurrido_en at time zone 'America/La_Paz', 'HH24:MI'), 'nota', left(concat_ws(' · ', nullif(r.evento ->> 'nota', ''), 'Anterior al corte, regularizado'), 300)));
    select e.id, e.kg into v_id, v_kg from public.eventos_turno e where e.uid = r.uid and e.anulado_en is null;
    if v_id is null then raise exception 'No se pudo aplicar el registro: revise el turno.'; end if;
    -- El asiento conserva la hora real del hecho, aunque la decisión llegue otro día.
    update public.eventos_turno set ocurrido_en = r.ocurrido_en where id = v_id and ocurrido_en is distinct from r.ocurrido_en;
    if r.metodo is not null then perform public.consumo__guardar_metodo(v_id, v_kg, r.metodo); end if;
  end if;
  update public.turno_por_regularizar set decision = p_decision, decidido_en = now(), decidido_por = auth.uid(), motivo = v_motivo, evento_id = v_id where id = r.id;
  return jsonb_build_object('estado', 'ok');
end $$;
-- Lo que llegó tarde respecto del último corte, con hora real, hora de registro, cuenta y equipo. Con el conteo abierto no lleva kilos.
create function public.op_corte_tardios() returns jsonb
language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare c public.conteos_corte; v_ver boolean;
begin
  if not public.op_turno_configura() then raise exception 'La regularización la consultan producción, gerencia o el administrador.' using errcode = '42501'; end if;
  if not public.control_activo('operacion_turno_v2') then return jsonb_build_object('activo', false); end if;
  select * into c from public.conteos_corte where estado <> 'anulado' order by corte desc limit 1;
  if c.id is null then return jsonb_build_object('activo', true, 'corte', null, 'filas', '[]'::jsonb); end if;
  v_ver := c.estado = 'cerrado';
  return jsonb_build_object('activo', true, 'conteo_id', c.id, 'corte', c.corte, 'conteo_abierto', not v_ver, 'filas', (select coalesce(jsonb_agg(to_jsonb(x) order by x.ocurrido_en, x.registrado_en), '[]') from (
    select r.id, r.uid, 'retenido' as clase, r.turno_id, ln.nombre as linea, r.evento ->> 'tipo' as tipo, r.evento ->> 'clase' as material, s.codigo as silo, case when v_ver then (r.evento ->> 'kg')::numeric end as kg,
           r.ocurrido_en, r.anotado_en, r.registrado_en, u.nombre as por, r.dispositivo, r.decision, r.decidido_en, d.nombre as decidido_por, r.motivo,
           v_ver and r.decision is null and r.registrado_por is distinct from auth.uid() as puede, public.opera_planta() as puede_aplicar
      from public.turno_por_regularizar r join public.turnos_planta t on t.id = r.turno_id join public.lineas_planta ln on ln.id = t.linea_id left join public.silos s on s.id::text = r.evento ->> 'silo_id'
      join public.usuarios u on u.id = r.registrado_por left join public.usuarios d on d.id = r.decidido_por where r.conteo_id = c.id
    union all
    -- Lo que entró por los caminos de siempre (cierre del turno, envasado) ya mueve libros: el conteo lo lista como tardío y no cambia.
    select e.id, e.uid, 'en_libros', e.turno_id, ln.nombre, e.tipo, e.clase, min(s.codigo), case when v_ver then round(sum(p.al_corte_kg), 1) end, min(p.ocurrido_en), o.anotado_en, max(p.registrado_en), min(u.nombre), o.dispositivo, null, null, null, null, false, false
      from public.conteo_corte__posteriores(c.corte) p join public.movimientos_lote m on m.id = p.id join public.eventos_turno e on e.id = m.evento_turno_id join public.turnos_planta t on t.id = e.turno_id join public.lineas_planta ln on ln.id = t.linea_id
      left join public.silos s on s.id = p.silo_id left join public.usuarios u on u.id = p.registrado_por left join public.turno_origen_registros o on o.uid = e.uid
     where p.clase = 'tardio' and not exists (select 1 from public.turno_por_regularizar r where r.uid = e.uid) group by e.id, e.uid, e.turno_id, ln.nombre, e.tipo, e.clase, o.anotado_en, o.dispositivo) x));
end $$;

-- 10f. Permiso para recuperar el turno tras un reinicio sin señal: vence dos horas después del fin del turno y nunca pasa de 14 horas.
create function public.op_turno_recuperacion(p_turno uuid, p_dispositivo uuid) returns jsonb
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare t public.turnos_planta; v_fin timestamptz; v_vence timestamptz;
begin
  if not public.opera_planta() then raise exception 'Solo quien registra en el turno puede recuperarlo sin señal.' using errcode = '42501'; end if;
  if not public.control_activo('operacion_turno_v2') then return jsonb_build_object('activo', false); end if;
  if p_dispositivo is null then raise exception 'Falta el equipo.'; end if;
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  select w.fin into v_fin from public.ventana_turno(t.id) w;
  v_vence := least(v_fin + interval '2 hours', now() + interval '14 hours');
  if t.estado <> 'abierto' or public.turno_rechaza_eventos(t) is not null or v_vence is null or v_vence <= now() then
    update public.turno_recuperaciones set vence_en = greatest(now(), autorizado_en + interval '1 second') where turno_id = t.id and dispositivo = p_dispositivo and vence_en > now();
    return jsonb_build_object('activo', false);
  end if;
  insert into public.turno_recuperaciones (turno_id, dispositivo, vence_en) values (t.id, p_dispositivo, v_vence) on conflict (turno_id, dispositivo, usuario_id) do update set vence_en = excluded.vence_en;
  return jsonb_build_object('activo', true, 'vence', v_vence);
end $$;
-- Los registros que entran por las funciones de siempre informan aparte de qué equipo salieron.
create function public.op_turno_origen_informar(p_turno uuid, p_evento jsonb) returns void
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare v_uid uuid;
begin
  if not public.opera_planta() then raise exception 'Sin permiso para informar el equipo.' using errcode = '42501'; end if;
  if not public.control_activo('operacion_turno_v2') then return; end if;
  begin v_uid := (p_evento ->> 'uid')::uuid; exception when data_exception then return; end;
  if exists (select 1 from public.eventos_turno e where e.uid = v_uid and e.turno_id = p_turno and e.registrado_por = auth.uid()) then perform public.op_turno__origen(p_turno, v_uid, p_evento - 'recuperado'); end if;
end $$;

-- 11. Mezcla común: cada incorporación manual y sus proporciones. Solo lee: el consumo se registra donde siempre.
create function public.op_turno_mezcla(p_turno uuid) returns jsonb
language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare t public.turnos_planta; e jsonb; v_version uuid; v_reg jsonb; v_manual numeric; v_calc numeric; v_mezcla numeric; v_suficiente boolean;
begin
  if not public.op_turno_ve() then raise exception 'Sin permiso para ver la operación del turno.' using errcode = '42501'; end if;
  if not public.control_activo('operacion_turno_v2') then return jsonb_build_object('activo', false); end if;
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if not exists (select 1 from public.lineas_planta where id = t.linea_id and registro_produccion = 'estimado') then return jsonb_build_object('activo', false); end if;
  e := public.calcular_estimado_turno(t.id);
  -- La fórmula del turno; si nadie la eligió, la única aprobada y vigente de la línea. Con dos o más no se adivina.
  select f.version_id into v_version from public.turno_formulas f where f.turno_id = t.id order by f.desde desc limit 1;
  if v_version is null then
    select case when count(*) = 1 then (array_agg(q.id))[1] end into v_version
      from (select distinct on (f.id) v.id from public.formulaciones f join public.formulacion_versiones v on v.formulacion_id = f.id
             where f.linea_id = t.linea_id and f.activo and v.estado = 'aprobada' and v.vigente_desde <= t.fecha order by f.id, v.version desc) q;
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('uid', x.uid, 'hora', coalesce(x.ocurrido_en, x.registrado_en), 'registrado_en', x.registrado_en, 'producto_id', q.producto_id, 'ingrediente', q.nombre, 'clase', x.clase,
             'ubicacion', s.codigo, 'lotes', q.lotes, 'kg', x.kg, 'metodo', coalesce(public.consumo__metodo(x.id), i.metodo), 'unidades', coalesce(d.unidades, i.unidades), 'peso_unidad_kg', coalesce(d.peso_unidad_kg, i.kg_unidad),
             'fundamento', d.fundamento, 'responsable', coalesce(i.responsable, j.nombre, u.nombre), 'registro', u.nombre, 'nota', x.nota,
             'formula', (select z.codigo || ' v' || v.version from public.turno_formulas tf join public.formulacion_versiones v on v.id = tf.version_id join public.formulaciones z on z.id = v.formulacion_id
                          where tf.turno_id = t.id and tf.desde <= coalesce(x.ocurrido_en, x.registrado_en) order by tf.desde desc limit 1)) order by coalesce(x.ocurrido_en, x.registrado_en)), '[]'), coalesce(sum(x.kg), 0)
    into v_reg, v_manual
    from public.eventos_turno x left join public.incorporaciones_ingrediente i on i.evento_id = x.id left join public.silos s on s.id = x.silo_id left join public.usuarios u on u.id = x.registrado_por left join public.jefes_turno j on j.id = x.jefe_id
    left join lateral (select c.unidades, c.peso_unidad_kg, c.fundamento from public.consumo_determinaciones c where c.evento_id = x.id order by c.id desc limit 1) d on true
    cross join lateral (select (array_agg(l.producto_id))[1] as producto_id, coalesce(string_agg(distinct p.nombre, ', '), s.nombre, s.codigo) as nombre, coalesce(jsonb_agg(distinct l.codigo) filter (where l.codigo is not null), '[]') as lotes
                          from public.movimientos_lote m join public.lotes_producidos l on l.id = m.lote_id join public.productos p on p.id = l.producto_id where m.evento_turno_id = x.id) q
   where x.turno_id = t.id and x.tipo = 'consumo' and x.anulado_en is null and not coalesce(x.asiento_estimado, false) and x.cierre_dia_id is null;
  -- La soya y lo que falta declarar de HIS-EXT no se pesan: se muestran aparte, como calculados, para no sumarlos dos veces.
  v_calc := coalesce((e ->> 'soya_kg')::numeric, 0) + coalesce((e -> 'his_ext_registro' ->> 'pendiente_kg')::numeric, 0);
  v_mezcla := v_manual + v_calc;
  v_suficiente := coalesce((e ->> 'total_kg')::numeric, 0) > 0 and v_calc > 0
    and exists (select 1 from public.horas_efectivas_turno h where h.turno_id = t.id and h.horas > 0);
  return jsonb_build_object('activo', true, 'registros', v_reg, 'incorporado_kg', v_manual, 'soya_calculada_kg', case when v_suficiente then (e ->> 'soya_kg')::numeric end,
    'his_ext', public.op_turno__his_ext(t.id, e), 'mezcla_kg', case when v_suficiente then v_mezcla end, 'suficiente', v_suficiente,
    'formula', (select jsonb_build_object('version_id', v.id, 'codigo', f.codigo, 'nombre', f.nombre, 'version', v.version, 'vigente_desde', v.vigente_desde, 'tolerancia_pts', v.tolerancia_pts,
                       'elegida', exists (select 1 from public.turno_formulas q where q.turno_id = t.id)) from public.formulacion_versiones v join public.formulaciones f on f.id = v.formulacion_id where v.id = v_version),
    'proporciones', (select coalesce(jsonb_agg(jsonb_build_object('ingrediente', coalesce(p.nombre, k.nombre), 'kg', coalesce(k.kg, 0), 'registros', coalesce(k.n, 0), 'pct', case when v_suficiente then round(coalesce(k.kg, 0) / v_mezcla * 100, 1) end,
                       'formula_pct', fi.pct, 'desviacion_pts', case when v_suficiente and fi.pct is not null then round(coalesce(k.kg, 0) / v_mezcla * 100 - fi.pct, 1) end,
                       'fuera', v_suficiente and fi.pct is not null and abs(coalesce(k.kg, 0) / v_mezcla * 100 - fi.pct) > (select tolerancia_pts from public.formulacion_versiones where id = v_version)) order by fi.pct desc nulls last, k.kg desc), '[]')
        from (select (a ->> 'producto_id')::uuid as id, max(a ->> 'ingrediente') as nombre, sum((a ->> 'kg')::numeric) as kg, count(*) as n from jsonb_array_elements(v_reg) a group by 1) k
        full join (select * from public.formulacion_ingredientes where version_id = v_version and not estimado) fi on fi.producto_id = k.id left join public.productos p on p.id = coalesce(fi.producto_id, k.id)));
end $$;

-- 12. Controles del turno en tres niveles. A advierte; B impide el cierre definitivo; C impide la aprobación.
create function public.op_turno__controles(p_turno uuid) returns jsonb
language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare
  t public.turnos_planta; ln public.lineas_planta; v jsonb := '[]'; e jsonb; d jsonb; r public.turno_relevos; c public.cierres_dia_planta; q record; v_n integer; v_txt text; v_dur numeric; v_kg numeric; v_dia boolean; v_pct numeric; v_estim boolean;
  v_margen numeric := public.config_entero('revisor_horas_min', 15);
begin
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null then return v; end if;
  select * into ln from public.lineas_planta where id = t.linea_id;
  v_estim := ln.registro_produccion = 'estimado'; v_dia := public.linea_cierre_dia(t.linea_id, t.fecha);
  v_dur := (public.duracion_turno_interna(t.id) ->> 'horas')::numeric;
  select * into r from public.turno_relevos where turno_id = t.id and anulado_en is null;

  -- ── B · Impide el cierre definitivo ──
  select string_agg(x.txt, '; ') into v_txt from (
    select q2.nombre || ': ' || public.num_es(h.horas, 'FM990.09') || ' h en un turno de ' || public.num_es(v_dur, 'FM990.09') || ' h' as txt from public.horas_efectivas_turno h join public.equipos_planta q2 on q2.id = h.equipo_id
     where h.turno_id = t.id and h.horas > least(24, coalesce(v_dur, 24) + 0.5)
    union all
    select q2.nombre || ': la marcha anotada suma ' || public.num_es(z.h, 'FM990.09') || ' h' from (select m.equipo_id, round((sum(extract(epoch from coalesce(m.hasta, t.cerrado_en, now()) - m.desde)) filter (where m.en_marcha) / 3600)::numeric, 2) as h from public.op_turno__tramos(t.id) m group by 1) z
      join public.equipos_planta q2 on q2.id = z.equipo_id where z.h > 24
    union all
    select 'una parada termina antes de empezar o dura más que el turno' where exists (select 1 from public.eventos_turno x where x.turno_id = t.id and x.tipo = 'parada' and x.anulado_en is null
      and (x.parada_fin < x.parada_inicio or coalesce(x.minutos, 0) > (coalesce(v_dur, 24) + 1) * 60))) x;
  v := v || jsonb_build_object('clave', 'horas_imposibles', 'nivel', 'B', 'ok', v_txt is null, 'titulo', 'Horas posibles', 'texto', coalesce('Horas imposibles. ' || v_txt, 'Las horas anotadas caben en el turno'), 'donde', 'cerrar');

  v_txt := case when r.id is not null and not exists (select 1 from public.jefes_turno where id = r.entrego_id and activo) then 'La entrega la firmó un jefe que ya no está activo'
                when t.jefe_cierre_id is not null and not exists (select 1 from public.jefes_turno where id = t.jefe_cierre_id) then 'La firma del cierre no corresponde a un jefe'
                when t.estado <> 'abierto' and t.jefe_cierre_id is null then 'El cierre no tiene firma de un jefe' end;
  v := v || jsonb_build_object('clave', 'firma_invalida', 'nivel', 'B', 'ok', v_txt is null, 'titulo', 'Firmas', 'texto', coalesce(v_txt, 'Las firmas registradas son válidas; el PIN se comprueba al cerrar'), 'donde', 'relevo');

  select coalesce(sum(pendientes), 0) into v_n from public.turno_colas where turno_id = t.id and pendientes > 0 and descartado_en is null;
  v := v || jsonb_build_object('clave', 'sin_sincronizar', 'nivel', 'B', 'ok', v_n = 0, 'titulo', 'Registros enviados',
    'texto', case when v_n = 0 then 'Ninguna tableta informó registros sin enviar' when v_n = 1 then 'Una tableta tiene 1 registro sin enviar' else 'Hay ' || v_n || ' registros sin enviar en las tabletas' end, 'donde', 'pendientes');

  -- ── C · Impide la aprobación ──
  if v_estim then
    e := public.calcular_estimado_turno(t.id);
    d := public.op_turno__his_ext(t.id, e); v_kg := (d ->> 'consumo_kg')::numeric;
    v := v || jsonb_build_object('clave', 'his_ext_pendiente', 'nivel', 'C', 'ok', d ->> 'estado' in ('confirmado', 'no_utilizado', 'no_aplica'), 'titulo', 'HIS-EXT', 'donde', 'his_ext', 'texto', case d ->> 'estado'
      when 'confirmado' then 'HIS-EXT, consumo confirmado: ' || public.num_es(v_kg, 'FM999G990.0') || ' kg' when 'no_utilizado' then 'HIS-EXT no se utilizó, confirmado expresamente'
      when 'sin_respaldo' then 'HIS-EXT, consumo sin respaldo: ' || public.num_es((d ->> 'sin_respaldo_kg')::numeric, 'FM999G990.0') || ' kg sin método de medición' when 'no_aplica' then 'HIS-EXT sigue la fórmula de la línea'
      else case when (d ->> 'parcial')::boolean then 'HIS-EXT pendiente de declaración: hay ' || public.num_es(v_kg, 'FM999G990.0') || ' kg anotados y falta confirmar si es todo' else 'HIS-EXT pendiente de declaración' end end);
    v_txt := null;
    if public.turno_usa_origen_soya(t.id) then select string_agg(a.texto, '; ') into v_txt from public.soya_origen_alertas(t.id) a where a.bloquea and a.clave = 'soya_sin_silo';
    elsif cardinality(ln.silos_materia_prima) > 1 and not exists (select 1 from public.turno_silos_soya s where s.turno_id = t.id) then v_txt := 'Falta confirmar de qué silo se alimentó la línea: hay ' || cardinality(ln.silos_materia_prima) || ' posibles';
    end if;
    v := v || jsonb_build_object('clave', 'silo_sin_confirmar', 'nivel', 'C', 'ok', v_txt is null, 'titulo', 'Silo de alimentación', 'texto', coalesce(v_txt, 'Silo de alimentación confirmado'), 'donde', 'soya');
    if public.turno_usa_origen_soya(t.id) then
      select string_agg(a.texto, '; ') into v_txt from public.soya_origen_alertas(t.id) a where a.bloquea and a.clave <> 'soya_sin_silo';
      if v_txt is not null then v := v || jsonb_build_object('clave', 'soya_diferencia', 'nivel', 'C', 'ok', false, 'titulo', 'Existencia del silo', 'texto', v_txt, 'donde', 'soya'); end if;
    end if;
  end if;
  select string_agg(distinct coalesce(s.codigo, 'sin ubicación') || ' ' || public.num_es(x.kg, 'FM999G990.0') || ' kg', ', ') into v_txt
    from public.eventos_turno x left join public.silos s on s.id = x.silo_id left join public.incorporaciones_ingrediente i on i.evento_id = x.id
   where x.turno_id = t.id and x.tipo = 'consumo' and x.anulado_en is null and not coalesce(x.asiento_estimado, false) and x.cierre_dia_id is null
     and coalesce(public.consumo__metodo(x.id), i.metodo, 'sin_respaldo') = 'sin_respaldo';
  if v_txt is null and v_estim then
    select string_agg(coalesce(a ->> 'producto', a ->> 'codigo'), ', ') into v_txt from jsonb_array_elements(public.faltantes_cierre_turno(t.id) -> 'aditivos') a;
    v_txt := 'Falta registrar ' || v_txt;
  else v_txt := 'Consumos sin método o sin respaldo: ' || v_txt;
  end if;
  v := v || jsonb_build_object('clave', 'consumo_sin_respaldo', 'nivel', 'C', 'ok', v_txt is null, 'titulo', 'Consumos obligatorios', 'texto', coalesce(v_txt, 'Cada consumo tiene su método'), 'donde', 'consumo');

  select count(*) into v_n from public.turno_por_regularizar where turno_id = t.id and decision is null;
  if v_n > 0 then v := v || jsonb_build_object('clave', 'corte_por_regularizar', 'nivel', 'C', 'ok', false, 'titulo', 'Corte de inventario', 'texto', v_n || case when v_n = 1 then ' registro anterior al corte espera' else ' registros anteriores al corte esperan' end || ' su regularización: no movió existencias', 'donde', 'corte'); end if;

  if v_dia then
    select * into c from public.cierres_dia_planta where linea_id = t.linea_id and fecha = t.fecha and estado <> 'anulado' order by registrado_en desc limit 1;
    v := v || jsonb_build_object('clave', 'cierre_dia', 'nivel', 'C', 'ok', c.id is not null, 'titulo', 'Cierre del día', 'texto', case when c.id is null then 'Falta el cierre del día: sin él el balance está incompleto' else 'Cierre del día registrado' end, 'donde', 'dia');
    if c.id is not null then
      v := v || jsonb_build_object('clave', 'consumo_dia', 'nivel', 'C', 'ok', c.consumo_medido_kg is not null, 'justificable', true, 'titulo', 'Consumo del día', 'texto', case when c.consumo_medido_kg is null then 'El consumo del día se calculó con la salida: no tiene medición' else 'Consumo del día con medición' end, 'donde', 'dia');
      v_kg := coalesce(c.consumo_medido_kg - coalesce(c.en_proceso_final_kg - c.en_proceso_inicial_kg, 0), c.salida_kg);
      v_pct := case when v_kg > 0 then round(coalesce(c.merma_no_explicada_kg, 0) * 100 / v_kg, 2) end;
      v := v || jsonb_build_object('clave', 'diferencia', 'nivel', 'C', 'ok', coalesce(abs(v_pct) <= coalesce(ln.tolerancia_dia_pct, 1.5), true), 'justificable', true, 'titulo', 'Diferencia de balance',
        'texto', case when abs(v_pct) > coalesce(ln.tolerancia_dia_pct, 1.5) then 'Diferencia del día ' || public.pct_texto(v_pct) || ', fuera de la tolerancia de ' || public.pct_texto(coalesce(ln.tolerancia_dia_pct, 1.5)) else 'Diferencia del día dentro de la tolerancia' end, 'donde', 'dia');
    end if;
  else
    select a ->> 'texto' into v_txt from jsonb_array_elements(public.alertas_rojas_turno_interna(t.id)) a where a ->> 'clave' = 'aprobar_balance_fuera';
    if v_txt is null and not v_estim and t.estado <> 'abierto' then
      d := public.diferencia_turno(t.id);
      if (d ->> 'fuera')::boolean then v_txt := case when d ->> 'diferencia_pct' is null then 'No hay materia prima registrada con qué comparar' else 'Diferencia del turno ' || public.pct_texto((d ->> 'diferencia_pct')::numeric) || ', fuera de la tolerancia de ' || public.pct_texto((d ->> 'tolerancia_pct')::numeric) end; end if;
    end if;
    v := v || jsonb_build_object('clave', 'diferencia', 'nivel', 'C', 'ok', v_txt is null, 'justificable', true, 'titulo', 'Diferencia de balance', 'texto', coalesce(v_txt, case when t.estado = 'abierto' then 'Se calcula al cerrar' else 'Sin diferencias fuera de la tolerancia' end), 'donde', 'revision');
  end if;

  -- Producto en proceso: una etapa sin declarar o sin medir deja el balance incompleto. Sin medir se acepta con su justificación.
  select string_agg(x.nombre || ' (' || x.falta || ')', ', ' order by x.orden) into v_txt from (
    select et.nombre, et.orden, string_agg(case when p.id is null then 'sin declarar ' else 'sin medir ' end || case m.m when 'apertura' then 'al recibir' else 'al entregar' end, ' y ' order by m.m) as falta
      from public.etapas_planta et cross join (values ('apertura'), ('cierre')) m(m) left join public.turno_en_proceso p on p.turno_id = t.id and p.etapa_id = et.id and p.momento = m.m and p.anulado_en is null
     where et.linea_id = t.linea_id and et.activo and coalesce(et.en_proceso, true) and p.kg is null and (m.m = 'apertura' or t.estado <> 'abierto') group by et.id) x;
  v := v || jsonb_build_object('clave', 'en_proceso', 'nivel', 'C', 'ok', v_txt is null, 'justificable', true, 'titulo', 'Producto en proceso', 'texto', coalesce('Balance incompleto: ' || v_txt, 'Producto en proceso declarado en cada etapa'), 'donde', 'proceso');

  -- ── A · Advierte ──
  v := v || jsonb_build_object('clave', 'lista_apertura', 'nivel', 'A', 'ok', exists (select 1 from public.turno_lista_apertura where turno_id = t.id and anulado_en is null and not exists (select 1 from jsonb_each(puntos) z where z.value ->> 'estado' = 'observado')),
    'titulo', 'Revisión de apertura', 'texto', case when not exists (select 1 from public.turno_lista_apertura where turno_id = t.id and anulado_en is null) then 'Falta la revisión de apertura'
      when exists (select 1 from public.turno_lista_apertura, jsonb_each(puntos) z where turno_id = t.id and anulado_en is null and z.value ->> 'estado' = 'observado') then 'La revisión de apertura tiene puntos observados' else 'Revisión de apertura conforme' end, 'donde', 'apertura');
  select string_agg(q2.nombre, ', ' order by q2.nombre) into v_txt from public.equipos_planta q2 where q2.linea_id = t.linea_id and q2.activo and (not v_estim or coalesce(q2.capacidad_kg_h, 0) > 0)
     and not exists (select 1 from public.turno_marcha m where m.turno_id = t.id and m.equipo_id = q2.id and m.anulado_en is null);
  v := v || jsonb_build_object('clave', 'marcha_sin_anotar', 'nivel', 'A', 'ok', v_txt is null, 'titulo', 'Marcha de las máquinas', 'texto', coalesce('Sin marcha anotada: ' || v_txt, 'Cada máquina tiene su marcha anotada'), 'donde', 'maquinas');
  if t.estado <> 'abierto' then
    select string_agg(q2.nombre, ', ') into v_txt from public.op_turno__tramos(t.id) m join public.equipos_planta q2 on q2.id = m.equipo_id where m.hasta is null;
    v := v || jsonb_build_object('clave', 'marcha_sin_fin', 'nivel', 'A', 'ok', v_txt is null, 'titulo', 'Fin de la marcha', 'texto', coalesce('Falta el fin o la entrega en marcha de ' || v_txt, 'La marcha de cada máquina quedó cerrada'), 'donde', 'maquinas');
    select string_agg(q2.nombre || ': ' || public.num_es(h.horas, 'FM990.09') || ' h anotadas y ' || public.num_es(z.h, 'FM990.09') || ' h de marcha', '; ') into v_txt
      from public.horas_efectivas_turno h join public.equipos_planta q2 on q2.id = h.equipo_id
      join (select m.equipo_id, round((coalesce(sum(extract(epoch from m.hasta - m.desde)) filter (where m.en_marcha), 0) / 3600)::numeric, 2) as h, bool_and(m.hasta is not null) as completo from public.op_turno__tramos(t.id) m group by 1) z on z.equipo_id = h.equipo_id and z.completo
     where h.turno_id = t.id and abs(h.horas - z.h) * 60 >= v_margen;
    if v_txt is not null then v := v || jsonb_build_object('clave', 'horas_y_marcha', 'nivel', 'A', 'ok', false, 'titulo', 'Horas y marcha', 'texto', v_txt, 'donde', 'maquinas'); end if;
  end if;
  select count(*) into v_n from public.turno_controles where turno_id = t.id and fuera and anulado_en is null;
  v := v || jsonb_build_object('clave', 'lectura_fuera', 'nivel', 'A', 'ok', v_n = 0, 'titulo', 'Controles técnicos', 'texto', case when v_n = 0 then 'Sin lecturas fuera del rango autorizado' else v_n || ' fuera del rango autorizado, con la acción tomada' end, 'donde', 'controles');
  select count(*) into v_n from public.turno_evidencias where turno_id = t.id and confirmado_en is null;
  if v_n > 0 then v := v || jsonb_build_object('clave', 'foto_pendiente', 'nivel', 'A', 'ok', false, 'titulo', 'Fotografías', 'texto', v_n || case when v_n = 1 then ' fotografía todavía no llegó completa' else ' fotografías todavía no llegaron completas' end, 'donde', 'evidencia'); end if;
  v := v || jsonb_build_object('clave', 'relevo', 'nivel', 'A', 'ok', coalesce(r.recibido_en is not null or r.ratificado_conforme, false), 'titulo', 'Entrega y recepción',
    'texto', case when r.id is null then 'Falta documentar la entrega' when r.continua_en is not null and r.ratificado_en is null then 'Continuidad del mismo responsable sin ratificar' when r.ratificado_conforme = false then 'La continuidad fue observada por el supervisor'
      when r.continua_en is not null then 'Continuidad ratificada' when r.recibido_en is null then 'Entregado: falta que lo reciba el jefe entrante' when not r.conforme then 'Recibido con observaciones' else 'Entregado y recibido conforme' end, 'donde', 'relevo');

  -- Lo justificado deja de impedir, mientras el control siga diciendo lo mismo.
  return (select jsonb_agg(x.i || jsonb_build_object('ok', (x.i ->> 'ok')::boolean or j.motivo is not null, 'justificacion', case when not (x.i ->> 'ok')::boolean and j.motivo is not null then jsonb_build_object('motivo', j.motivo, 'por', j.nombre, 'en', j.registrado_en) end) order by x.n)
            from jsonb_array_elements(v) with ordinality x(i, n)
            left join lateral (select k.motivo, u.nombre, k.registrado_en from public.turno_justificaciones k join public.usuarios u on u.id = k.registrado_por
                                where k.turno_id = t.id and k.clave = x.i ->> 'clave' and k.texto_control = x.i ->> 'texto' and coalesce((x.i ->> 'justificable')::boolean, false) order by k.registrado_en desc limit 1) j on true);
end $$;

-- Un nivel rige solo con su interruptor encendido y para los turnos abiertos después: nada cae sobre lo ya trabajado.
create function public.op_turno__rige(p_clave text, p_abierto timestamptz) returns boolean
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select public.control_activo('operacion_turno_v2') and coalesce((select c.activo and c.actualizado_en <= p_abierto from public.controles_produccion c where c.clave = p_clave), false)
$$;

create function public.op_turno_controles(p_turno uuid) returns jsonb
language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare t public.turnos_planta;
begin
  if not public.op_turno_ve() then raise exception 'Sin permiso para ver la operación del turno.' using errcode = '42501'; end if;
  if not public.control_activo('operacion_turno_v2') then return jsonb_build_object('activo', false); end if;
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  return jsonb_build_object('activo', true, 'impide_cierre', public.op_turno__rige('op_impide_cierre', t.abierto_en), 'impide_aprobacion', public.op_turno__rige('op_impide_aprobacion', t.abierto_en),
    'puede_justificar', t.estado <> 'aprobado' and (public.opera_planta() or public.op_turno_configura()), 'puede_descartar', t.estado <> 'aprobado' and public.op_turno_configura(),
    'colas', (select coalesce(jsonb_agg(jsonb_build_object('dispositivo', k.dispositivo, 'pendientes', k.pendientes, 'informado_en', k.informado_en, 'por', u.nombre, 'descartado_motivo', k.descartado_motivo) order by k.informado_en), '[]')
                from public.turno_colas k join public.usuarios u on u.id = k.informado_por where k.turno_id = t.id and k.pendientes > 0),
    'items', public.op_turno__controles(t.id));
end $$;

create function public.op_turno_justificar(p_turno uuid, p_clave text, p_motivo text) returns jsonb
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare t public.turnos_planta; x jsonb; v_motivo text := btrim(coalesce(p_motivo, ''));
begin
  if not (public.opera_planta() or public.op_turno_configura()) then raise exception 'Sin permiso para justificar.' using errcode = '42501'; end if;
  if not public.control_activo('operacion_turno_v2') then raise exception 'Esta función todavía no está habilitada.'; end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if t.estado = 'aprobado' then raise exception 'El turno ya está aprobado.'; end if;
  if length(v_motivo) not between 10 and 500 then raise exception 'Escriba la justificación (de 10 a 500 letras).'; end if;
  select i into x from jsonb_array_elements(public.op_turno__controles(t.id)) i where i ->> 'clave' = p_clave;
  if x is null or not coalesce((x ->> 'justificable')::boolean, false) then raise exception 'Ese punto no se justifica: hay que corregirlo.'; end if;
  if (x ->> 'ok')::boolean then raise exception 'Ese punto ya está resuelto: actualice la pantalla.'; end if;
  insert into public.turno_justificaciones (turno_id, clave, texto_control, motivo) values (t.id, p_clave, x ->> 'texto', v_motivo);
  return jsonb_build_object('estado', 'ok');
end $$;

-- La tableta informa cuánto le falta enviar de cada turno, y vuelve a informar cuando termina.
create function public.op_turno_cola_informar(p_dispositivo uuid, p_turnos jsonb) returns jsonb
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
begin
  if not public.opera_planta() then raise exception 'Sin permiso para informar pendientes.' using errcode = '42501'; end if;
  if not public.control_activo('operacion_turno_v2') then return jsonb_build_object('estado', 'apagado'); end if;
  if p_dispositivo is null or jsonb_typeof(coalesce(p_turnos, 'null')) <> 'object' then raise exception 'Faltan los datos de la tableta.'; end if;
  insert into public.turno_colas (turno_id, dispositivo, pendientes)
  select t.id, p_dispositivo, least((x.value #>> '{}')::integer, 10000) from jsonb_each(p_turnos) x join public.turnos_planta t on t.id::text = x.key where t.estado <> 'aprobado' and jsonb_typeof(x.value) = 'number' and (x.value #>> '{}')::numeric >= 0
  on conflict (turno_id, dispositivo) do update set informado_en = now(), informado_por = auth.uid(),
    descartado_en = case when excluded.pendientes > turno_colas.pendientes then null else turno_colas.descartado_en end, descartado_por = case when excluded.pendientes > turno_colas.pendientes then null else turno_colas.descartado_por end,
    descartado_motivo = case when excluded.pendientes > turno_colas.pendientes then null else turno_colas.descartado_motivo end, pendientes = excluded.pendientes;
  return jsonb_build_object('estado', 'ok');
end $$;
-- Una tableta rota o perdida no puede frenar el cierre para siempre: un supervisor lo descarta con su motivo.
create function public.op_turno_cola_descartar(p_turno uuid, p_dispositivo uuid, p_motivo text) returns jsonb
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
begin
  if not public.op_turno_configura() then raise exception 'Esto lo autoriza producción, gerencia o el administrador.' using errcode = '42501'; end if;
  if length(btrim(coalesce(p_motivo, ''))) not between 10 and 300 then raise exception 'Escriba el motivo (de 10 a 300 letras).'; end if;
  update public.turno_colas set descartado_en = now(), descartado_por = auth.uid(), descartado_motivo = btrim(p_motivo) where turno_id = p_turno and dispositivo = p_dispositivo and pendientes > 0 and descartado_en is null;
  if not found then raise exception 'Esa tableta ya no tiene pendientes en este turno.'; end if;
  return jsonb_build_object('estado', 'ok');
end $$;

-- Un solo punto que hace valer los niveles, cualquiera sea la función que cierre o apruebe (también el cierre del día).
create function public.op_turno__impedir() returns trigger
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare v text; v_nivel text;
begin
  if old.estado = 'abierto' and new.estado = 'cerrado' and public.op_turno__rige('op_impide_cierre', new.abierto_en) then v_nivel := 'B';
    if new.jefe_cierre_id is null or not exists (select 1 from public.jefes_turno where id = new.jefe_cierre_id and activo) then raise exception 'No se puede cerrar todavía: la firma no corresponde a un jefe de turno activo.'; end if;
  elsif new.estado = 'aprobado' and old.estado <> 'aprobado' and public.op_turno__rige('op_impide_aprobacion', new.abierto_en) and not public.turno_sin_horas_historicas(new.id) then v_nivel := 'C';
  else return new;
  end if;
  select string_agg(x ->> 'texto', '; ') into v from jsonb_array_elements(public.op_turno__controles(new.id)) x where x ->> 'nivel' = v_nivel and not (x ->> 'ok')::boolean;
  if v is not null then raise exception '%: %.', case v_nivel when 'B' then 'No se puede cerrar todavía' else 'No se puede aprobar' end, v; end if;
  return new;
end $$;
create trigger turnos_planta_op_niveles before update of estado on public.turnos_planta for each row execute function public.op_turno__impedir();

-- 13. Nadie sin sesión ejecuta nada. Las funciones con «__» son internas.
do $$
declare f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_proc p where p.pronamespace = 'public'::regnamespace and (p.proname like 'op\_turno%' or p.proname like 'op\_relevo%' or p.proname like 'op\_evidencia%' or p.proname like 'op\_control%' or p.proname like 'op\_corte%' or p.proname in ('op_lineas_ahora', 'op_ingrediente_registrar')) and p.prorettype <> 'trigger'::regtype loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    if f::text !~ '__' then execute format('grant execute on function %s to authenticated', f); end if;
  end loop;
end $$;
revoke all on function public.op_turno__impedir() from public, anon, authenticated;

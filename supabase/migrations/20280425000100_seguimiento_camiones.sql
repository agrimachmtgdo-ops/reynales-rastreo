-- =============================================================================
-- Plan Maestro 1.0 · F0-B · Seguimiento de camiones: a quién se le perdió la pista, por qué y quién lo atiende.
--
-- Hoy la alarma «sin contacto» solo mira camiones que alguna vez enviaron señal: el que nunca vinculó la aplicación
-- viaja sin que nadie se entere. Esta migración:
--   1. Distingue la situación de cada camión en viaje: en línea, sin señal (perdió contacto), aplicación sin vincular,
--      sin primera posición GPS, sin cobertura autorizada o seguimiento manual autorizado.
--   2. Guarda cada contacto humano (fecha, hora, usuario, fuente y resultado). Un contacto se anula, nunca se borra ni
--      se edita. No cambia la señal GPS: una llamada confirma que se habló, no dónde está el teléfono.
--   3. Fija responsable y próxima verificación del camión, con su historia.
--   4. Alarmas nuevas: camion_sin_app, camion_sin_gps, seguimiento_por_verificar y seguimiento_escalado (a gerencia).
--      Las causas se excluyen entre sí y «sin contacto» sigue igual: un camión no abre dos alarmas por lo mismo.
--   5. Parámetros del piloto en configuracion, editables en Ajustes del tablero: seguimiento_app_antes = true (la
--      aplicación se verifica antes de la salida), seguimiento_sin_app_min = 15, seguimiento_sin_gps_min = 15 (primera
--      posición), seguimiento_verificar_h = 2 (comprobación manual) y seguimiento_escalar_h = 6 (aviso a gerencia).
--   6. Excepciones por falta de cobertura o seguimiento manual: logística las pide con motivo y vencimiento, gerencia o
--      el administrador las autoriza. Solo la autorizada y vigente cambia los avisos; al vencer, vuelven solos.
--   7. Portería: sin aplicación verificada el camión aparece en rojo y la salida exige motivo; nunca impide registrarla.
--
-- No cambia asignaciones, eventos ni señales. Reversión: supabase/revertir/20280425000100_seguimiento_camiones.sql.
-- =============================================================================

insert into public.configuracion (clave, valor) values
  ('seguimiento_app_antes', 'true'::jsonb),
  ('seguimiento_sin_app_min', '15'::jsonb),
  ('seguimiento_sin_gps_min', '15'::jsonb),
  ('seguimiento_verificar_h', '2'::jsonb),
  ('seguimiento_escalar_h', '6'::jsonb)
on conflict (clave) do nothing;

insert into public.alarma_tipos (tipo, nombre, nivel, area, perfiles, cierre, plazo_min, rapida, orden) values
  ('camion_por_salir_sin_app',  'Camión en planta sin la aplicación verificada', 'decidir', 'misiones', '{logistica}', 'origen', null, true, 20),
  ('excepcion_por_autorizar',   'Excepción de seguimiento por autorizar',       'decidir',  'misiones', '{gerencia}',  'origen', null, true, 25),
  ('camion_sin_app',            'Camión en viaje sin la aplicación vinculada',  'decidir',  'misiones', '{logistica}', 'origen', null, true, 21),
  ('camion_sin_gps',            'Aplicación vinculada sin primera posición',    'decidir',  'misiones', '{logistica}', 'origen', null, true, 22),
  ('seguimiento_por_verificar', 'Verificación de camión vencida',               'decidir',  'misiones', '{logistica}', 'origen', null, true, 23),
  ('seguimiento_escalado',      'Camión sin noticias: sube a gerencia',         'escalada', 'misiones', '{gerencia}',  'origen', null, true, 24)
on conflict (tipo) do nothing;

-- ── Estado del seguimiento (una fila por camión) y su historia ────────────────────────────
create table if not exists public.seguimiento_camion (
  asignacion_id        uuid primary key references public.asignaciones (id) on delete cascade,
  responsable_id       uuid references public.usuarios (id),
  responsable_en       timestamptz,
  proxima_verificacion timestamptz,
  actualizado_en       timestamptz not null default now()
);

-- Excepciones al seguimiento por aplicación. Se autorizan, rechazan o retiran; nunca se editan ni se borran.
create table if not exists public.seguimiento_excepciones (
  id             uuid primary key default gen_random_uuid(),
  asignacion_id  uuid not null references public.asignaciones (id) on delete cascade,
  tipo           text not null check (tipo in ('sin_cobertura', 'manual')),
  motivo         text not null check (length(motivo) between 10 and 300),
  vence_en       timestamptz not null,
  estado         text not null default 'pedida' check (estado in ('pedida', 'autorizada', 'rechazada', 'retirada')),
  pedida_por     uuid not null references public.usuarios (id),
  pedida_en      timestamptz not null default now(),
  resuelta_por   uuid references public.usuarios (id),
  resuelta_en    timestamptz,
  respuesta      text check (length(respuesta) <= 300),
  constraint seguimiento_excepcion_resuelta check ((estado = 'pedida') = (resuelta_en is null))
);
-- Un camión tiene, como máximo, una excepción pedida o autorizada a la vez.
create unique index if not exists seguimiento_excepcion_viva on public.seguimiento_excepciones (asignacion_id) where estado in ('pedida', 'autorizada');

create table if not exists public.seguimiento_contactos (
  id                   uuid primary key default gen_random_uuid(),
  asignacion_id        uuid not null references public.asignaciones (id) on delete cascade,
  contactado_en        timestamptz not null,
  fuente               text not null check (fuente in ('llamada_chofer', 'whatsapp_chofer', 'transportista', 'cliente', 'en_persona', 'otro')),
  con_quien            text check (length(con_quien) <= 120),
  resultado            text not null check (resultado in ('en_camino', 'detenido', 'con_problema', 'llego', 'sin_respuesta')),
  lugar                text check (length(lugar) <= 160),
  nota                 text check (length(nota) <= 500),
  proxima_verificacion timestamptz,
  registrado_por       uuid not null references public.usuarios (id),
  registrado_en        timestamptz not null default now(),
  anulado_en           timestamptz,
  anulado_por          uuid references public.usuarios (id),
  anulado_motivo       text,
  constraint seguimiento_contacto_no_futuro check (contactado_en <= registrado_en + interval '5 minutes')
);
create index if not exists seguimiento_contactos_camion on public.seguimiento_contactos (asignacion_id, contactado_en desc);

create table if not exists public.seguimiento_historial (
  id            bigint generated always as identity primary key,
  asignacion_id uuid not null references public.asignaciones (id) on delete cascade,
  accion        text not null check (accion in ('contacto', 'contacto_anulado', 'responsable', 'verificacion', 'excepcion_pedida', 'excepcion_autorizada',
                                                 'excepcion_rechazada', 'excepcion_retirada', 'salida_sin_app')),
  detalle       text,
  usuario_id    uuid references public.usuarios (id),
  creado_en     timestamptz not null default now()
);
create index if not exists seguimiento_historial_camion on public.seguimiento_historial (asignacion_id, id desc);

alter table public.seguimiento_camion    enable row level security;
alter table public.seguimiento_contactos enable row level security;
alter table public.seguimiento_historial enable row level security;
alter table public.seguimiento_excepciones enable row level security;
revoke all on public.seguimiento_camion, public.seguimiento_contactos, public.seguimiento_historial, public.seguimiento_excepciones from public, anon, authenticated;
grant select on public.seguimiento_camion, public.seguimiento_contactos, public.seguimiento_historial, public.seguimiento_excepciones to authenticated;
do $$
declare t text;
begin
  foreach t in array array['seguimiento_camion', 'seguimiento_contactos', 'seguimiento_historial', 'seguimiento_excepciones'] loop
    execute format('drop policy if exists %I on public.%I', t || '_leer', t);
    execute format('create policy %I on public.%I for select to authenticated using (public.es_personal() and (not public.solo_clientes_propios() or public.asignacion_propia(asignacion_id)))', t || '_leer', t);
  end loop;
end $$;

-- ── Situación de los camiones en viaje (interna: la usan la pantalla y las alarmas) ───────
create or replace function public.seguimiento_base()
returns table (
  asignacion_id uuid, mision_id uuid, situacion text, inicio_viaje timestamptz,
  ultima_posicion timestamptz, ultima_comunicacion timestamptz, ultimo_contacto timestamptz, ultimo_contacto_resultado text,
  ultima_etapa timestamptz, ultima_noticia timestamptz, en_bloqueo boolean,
  excepcion_id uuid, excepcion_motivo text, excepcion_vence timestamptz, responsable_id uuid, proxima_verificacion timestamptz
)
language sql stable security definer
set search_path = public, pg_temp as $$
  select b.id, b.mision_id,
         case when b.x_tipo = 'manual' then 'manual'
              -- Sin cobertura autorizada: solo mientras el teléfono de verdad calla; si vuelve la señal, queda en línea.
              when b.x_tipo = 'sin_cobertura'
                   and (b.ultima_senal is null or b.telefono < now() - make_interval(mins => public.config_entero('sin_contacto_aviso_min', 120))) then 'sin_cobertura'
              when b.telefono is null and not b.vinculada then 'sin_app'
              when b.telefono is not null and b.telefono < now() - make_interval(mins => public.config_entero('sin_contacto_alerta_min', 240)) then 'sin_senal'
              when b.ultima_senal is null then 'sin_gps'
              else 'en_linea' end,
         b.inicio, b.ultima_senal, b.telefono, b.con_exito, b.resultado, b.etapa_en,
         greatest(b.telefono, b.con_exito, b.inicio), b.bloqueo_id is not null,
         b.x_id, b.x_motivo, b.x_vence, b.responsable_id,
         -- En manual siempre hay una comprobación pendiente: la acordada o, si no se fijó, cada N horas desde el último contacto.
         case when b.x_tipo = 'manual'
              then coalesce(b.proxima_verificacion, greatest(b.con_exito, b.x_desde, b.inicio) + make_interval(hours => public.config_entero('seguimiento_verificar_h', 2)))
              else b.proxima_verificacion end
    from (
      select a.id, a.mision_id, a.ultima_senal, a.bloqueo_id, greatest(a.ultima_senal, a.tel_estado_en) as telefono,
             s.responsable_id, s.proxima_verificacion,
             x.id as x_id, x.tipo as x_tipo, x.motivo as x_motivo, x.vence_en as x_vence, x.resuelta_en as x_desde,
             exists (select 1 from public.invitaciones_chofer i where i.asignacion_id = a.id and i.usado_en is not null) as vinculada,
             -- Desde cuándo viaja: la salida por portería o el primer cambio a una etapa de viaje; si no consta, cuándo se asignó.
             coalesce(a.salida_porteria,
                      (select min(e.ocurrido_en) from public.eventos e
                        where e.asignacion_id = a.id and e.tipo = 'cambio_etapa'
                          and e.etapa_nueva in ('cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera')),
                      a.creado_en) as inicio,
             (select max(e.ocurrido_en) from public.eventos e where e.asignacion_id = a.id and e.tipo = 'cambio_etapa') as etapa_en,
             (select max(c.contactado_en) from public.seguimiento_contactos c
               where c.asignacion_id = a.id and c.anulado_en is null and c.resultado <> 'sin_respuesta') as con_exito,
             (select c.resultado from public.seguimiento_contactos c
               where c.asignacion_id = a.id and c.anulado_en is null order by c.contactado_en desc, c.registrado_en desc limit 1) as resultado
        from public.asignaciones a
        left join public.seguimiento_camion s on s.asignacion_id = a.id
        left join public.seguimiento_excepciones x on x.asignacion_id = a.id and x.estado = 'autorizada' and x.vence_en > now()
       where a.etapa in ('cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera')
    ) b
$$;
revoke all on function public.seguimiento_base() from public, anon, authenticated;

/** Lo que lee el panel: la situación de los camiones en viaje que el usuario puede ver. */
create or replace function public.seguimiento_camiones(p_mision uuid default null)
returns table (
  asignacion_id uuid, mision_id uuid, situacion text, inicio_viaje timestamptz,
  ultima_posicion timestamptz, ultima_comunicacion timestamptz, ultimo_contacto timestamptz, ultimo_contacto_resultado text,
  ultima_etapa timestamptz, ultima_noticia timestamptz, en_bloqueo boolean,
  excepcion_id uuid, excepcion_motivo text, excepcion_vence timestamptz,
  responsable_id uuid, responsable text, proxima_verificacion timestamptz, verificacion_vencida boolean, escalado boolean
)
language sql stable security definer
set search_path = public, pg_temp as $$
  select b.asignacion_id, b.mision_id, b.situacion, b.inicio_viaje, b.ultima_posicion, b.ultima_comunicacion, b.ultimo_contacto,
         b.ultimo_contacto_resultado, b.ultima_etapa, b.ultima_noticia, b.en_bloqueo,
         b.excepcion_id, b.excepcion_motivo, b.excepcion_vence, b.responsable_id, u.nombre, b.proxima_verificacion,
         coalesce(b.situacion not in ('en_linea', 'sin_cobertura') and not b.en_bloqueo and b.proxima_verificacion < now(), false),
         b.situacion not in ('en_linea', 'sin_cobertura') and not b.en_bloqueo
           and b.ultima_noticia < now() - make_interval(hours => public.config_entero('seguimiento_escalar_h', 6))
    from public.seguimiento_base() b
    left join public.usuarios u on u.id = b.responsable_id
   where public.es_personal()
     and (p_mision is null or b.mision_id = p_mision)
     and (not public.solo_clientes_propios() or public.asignacion_propia(b.asignacion_id))
$$;
revoke all on function public.seguimiento_camiones(uuid) from public, anon;
grant execute on function public.seguimiento_camiones(uuid) to authenticated;

/** Contactos de los camiones de una misión, con el nombre de quien registró (los anulados quedan a la vista). */
create or replace function public.seguimiento_contactos_mision(p_mision uuid)
returns table (
  id uuid, asignacion_id uuid, contactado_en timestamptz, fuente text, con_quien text, resultado text, lugar text, nota text,
  proxima_verificacion timestamptz, registrado_en timestamptz, registro text, es_mio boolean, anulado_en timestamptz, anulo text, anulado_motivo text
)
language sql stable security definer
set search_path = public, pg_temp as $$
  select c.id, c.asignacion_id, c.contactado_en, c.fuente, c.con_quien, c.resultado, c.lugar, c.nota,
         c.proxima_verificacion, c.registrado_en, u.nombre, c.registrado_por = auth.uid(), c.anulado_en, x.nombre, c.anulado_motivo
    from public.seguimiento_contactos c
    join public.asignaciones a on a.id = c.asignacion_id
    left join public.usuarios u on u.id = c.registrado_por
    left join public.usuarios x on x.id = c.anulado_por
   where a.mision_id = p_mision and public.es_personal()
     and (not public.solo_clientes_propios() or public.asignacion_propia(a.id))
   order by c.contactado_en desc, c.registrado_en desc
$$;
revoke all on function public.seguimiento_contactos_mision(uuid) from public, anon;
grant execute on function public.seguimiento_contactos_mision(uuid) to authenticated;

/** Quiénes pueden quedar como responsables: logística y administración activas. */
create or replace function public.seguimiento_responsables()
returns table (id uuid, nombre text)
language sql stable security definer
set search_path = public, pg_temp as $$
  select u.id, u.nombre from public.usuarios u
   where public.puede_editar() and u.activo and u.perfiles && array['logistica', 'administrador'] order by u.nombre
$$;
revoke all on function public.seguimiento_responsables() from public, anon;
grant execute on function public.seguimiento_responsables() to authenticated;

-- ── Acciones ──────────────────────────────────────────────────────────────────────────────
create or replace function public.seguimiento_exigir(p_asignacion uuid)
returns void language plpgsql stable security definer
set search_path = public, pg_temp as $$
declare v_etapa text;
begin
  if not public.puede_editar() then
    raise exception 'Solo logística o el administrador registran el seguimiento.' using errcode = '42501';
  end if;
  select a.etapa::text into v_etapa from public.asignaciones a where a.id = p_asignacion;
  if v_etapa is null then raise exception 'No existe ese camión.'; end if;
  if v_etapa in ('programado', 'entregado', 'cancelado') then
    raise exception 'El seguimiento se registra mientras el camión está en viaje.';
  end if;
end $$;
revoke all on function public.seguimiento_exigir(uuid) from public, anon, authenticated;

create or replace function public.seguimiento_registrar_contacto(
  p_asignacion uuid, p_contactado_en timestamptz, p_fuente text, p_con_quien text, p_resultado text,
  p_lugar text, p_nota text, p_proxima timestamptz
) returns uuid language plpgsql security definer
set search_path = public, pg_temp as $$
declare
  v_id uuid;
  v_cuando timestamptz := coalesce(p_contactado_en, now());
  v_proxima timestamptz := coalesce(p_proxima, now() + make_interval(hours => public.config_entero('seguimiento_verificar_h', 2)));
  v_nota text := nullif(btrim(coalesce(p_nota, '')), '');
begin
  perform public.seguimiento_exigir(p_asignacion);
  if v_cuando > now() + interval '5 minutes' then raise exception 'La hora del contacto no puede ser futura.'; end if;
  if v_cuando < now() - interval '7 days' then raise exception 'El contacto no puede tener más de 7 días.'; end if;
  if v_proxima <= now() then raise exception 'La próxima verificación debe ser una hora futura.'; end if;
  if v_proxima > now() + interval '72 hours' then raise exception 'La próxima verificación puede ser, como máximo, dentro de 72 horas.'; end if;
  if v_nota is null and v_proxima > now() + make_interval(hours => public.config_entero('seguimiento_verificar_h', 2), mins => 5) then
    raise exception 'La comprobación es cada % h. Para dejarla más tarde, explique el motivo en la nota.', public.config_entero('seguimiento_verificar_h', 2);
  end if;
  if p_fuente is null or p_fuente not in ('llamada_chofer', 'whatsapp_chofer', 'transportista', 'cliente', 'en_persona', 'otro') then
    raise exception 'Elija con quién o cómo se hizo el contacto.';
  end if;
  if p_resultado is null or p_resultado not in ('en_camino', 'detenido', 'con_problema', 'llego', 'sin_respuesta') then
    raise exception 'Elija el resultado del contacto.';
  end if;
  if (p_resultado = 'con_problema' or p_fuente = 'otro') and v_nota is null then raise exception 'Explique en la nota qué pasó.'; end if;
  -- Doble toque: el mismo contacto del mismo usuario en el último minuto no se guarda dos veces.
  perform pg_advisory_xact_lock(hashtextextended('seguimiento:' || p_asignacion::text, 0));
  select c.id into v_id from public.seguimiento_contactos c
   where c.asignacion_id = p_asignacion and c.registrado_por = auth.uid() and c.anulado_en is null
     and c.registrado_en > now() - interval '1 minute'
     and (c.fuente, c.resultado, c.con_quien, c.lugar, c.nota)
         is not distinct from (p_fuente, p_resultado, nullif(btrim(p_con_quien), ''), nullif(btrim(p_lugar), ''), v_nota)
   limit 1;
  if v_id is not null then return v_id; end if;

  insert into public.seguimiento_contactos
    (asignacion_id, contactado_en, fuente, con_quien, resultado, lugar, nota, proxima_verificacion, registrado_por)
  values (p_asignacion, v_cuando, p_fuente, nullif(btrim(p_con_quien), ''), p_resultado, nullif(btrim(p_lugar), ''), v_nota, v_proxima, auth.uid())
  returning id into v_id;
  insert into public.seguimiento_camion (asignacion_id, responsable_id, responsable_en, proxima_verificacion)
  values (p_asignacion, auth.uid(), now(), v_proxima)
  on conflict (asignacion_id) do update
     set proxima_verificacion = excluded.proxima_verificacion, actualizado_en = now(),
         responsable_id = coalesce(public.seguimiento_camion.responsable_id, excluded.responsable_id),
         responsable_en = coalesce(public.seguimiento_camion.responsable_en, excluded.responsable_en);
  insert into public.seguimiento_historial (asignacion_id, accion, detalle, usuario_id)
  values (p_asignacion, 'contacto', p_fuente || ' · ' || p_resultado, auth.uid());
  return v_id;
end $$;
revoke all on function public.seguimiento_registrar_contacto(uuid, timestamptz, text, text, text, text, text, timestamptz) from public, anon;
grant execute on function public.seguimiento_registrar_contacto(uuid, timestamptz, text, text, text, text, text, timestamptz) to authenticated;

create or replace function public.seguimiento_anular_contacto(p_id uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public, pg_temp as $$
declare
  c public.seguimiento_contactos;
  v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
begin
  if not public.puede_editar() then
    raise exception 'Solo logística o el administrador anulan un contacto.' using errcode = '42501';
  end if;
  if v_motivo is null or length(v_motivo) < 10 then raise exception 'Explique por qué anula el contacto (mínimo 10 letras).'; end if;
  select * into c from public.seguimiento_contactos where id = p_id for update;
  if c.id is null then raise exception 'No existe ese contacto.'; end if;
  if c.anulado_en is not null then raise exception 'Ese contacto ya está anulado.'; end if;
  if c.registrado_por <> auth.uid() and not public.es_administrador() then
    raise exception 'Solo quien registró el contacto o el administrador lo anulan.' using errcode = '42501';
  end if;
  update public.seguimiento_contactos set anulado_en = now(), anulado_por = auth.uid(), anulado_motivo = left(v_motivo, 300) where id = p_id;
  -- La próxima verificación vuelve a la del último contacto que sigue en pie (o queda sin fecha).
  update public.seguimiento_camion s
     set proxima_verificacion = (select x.proxima_verificacion from public.seguimiento_contactos x
                                  where x.asignacion_id = c.asignacion_id and x.anulado_en is null
                                  order by x.registrado_en desc limit 1),
         actualizado_en = now()
   where s.asignacion_id = c.asignacion_id and s.proxima_verificacion is not distinct from c.proxima_verificacion;
  insert into public.seguimiento_historial (asignacion_id, accion, detalle, usuario_id)
  values (c.asignacion_id, 'contacto_anulado', left(v_motivo, 300), auth.uid());
end $$;
revoke all on function public.seguimiento_anular_contacto(uuid, text) from public, anon;
grant execute on function public.seguimiento_anular_contacto(uuid, text) to authenticated;

create or replace function public.seguimiento_asignar(p_asignacion uuid, p_responsable uuid, p_proxima timestamptz)
returns void language plpgsql security definer
set search_path = public, pg_temp as $$
declare v_nombre text;
begin
  perform public.seguimiento_exigir(p_asignacion);
  select u.nombre into v_nombre from public.usuarios u
   where u.id = p_responsable and u.activo and u.perfiles && array['logistica', 'administrador'];
  if v_nombre is null then raise exception 'Elija un responsable activo de logística o administración.'; end if;
  if p_proxima is null or p_proxima <= now() then raise exception 'La próxima verificación debe ser una hora futura.'; end if;
  if p_proxima > now() + interval '72 hours' then raise exception 'La próxima verificación puede ser, como máximo, dentro de 72 horas.'; end if;
  insert into public.seguimiento_camion (asignacion_id, responsable_id, responsable_en, proxima_verificacion)
  values (p_asignacion, p_responsable, now(), p_proxima)
  on conflict (asignacion_id) do update
     set responsable_id = excluded.responsable_id, responsable_en = now(), proxima_verificacion = excluded.proxima_verificacion, actualizado_en = now();
  insert into public.seguimiento_historial (asignacion_id, accion, detalle, usuario_id)
  values (p_asignacion, 'responsable', v_nombre || ' · verificar ' || to_char(p_proxima at time zone 'America/La_Paz', 'DD/MM/YYYY HH24:MI'), auth.uid());
end $$;
revoke all on function public.seguimiento_asignar(uuid, uuid, timestamptz) from public, anon;
grant execute on function public.seguimiento_asignar(uuid, uuid, timestamptz) to authenticated;

-- ── Excepciones autorizadas ───────────────────────────────────────────────────────────────
/** Quién autoriza una excepción: gerencia o el administrador. */
create or replace function public.seguimiento_autoriza()
returns boolean language sql stable security definer
set search_path = public, pg_temp as $$
  select exists (select 1 from public.usuarios u where u.id = auth.uid() and u.activo and u.perfiles && array['gerencia', 'administrador'])
$$;
revoke all on function public.seguimiento_autoriza() from public, anon, authenticated;

create or replace function public.seguimiento_excepcion_pedir(p_asignacion uuid, p_tipo text, p_motivo text, p_horas integer)
returns text language plpgsql security definer
set search_path = public, pg_temp as $$
declare
  v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
  v_tope integer := case when p_tipo = 'sin_cobertura' then 24 else 72 end;
  v_directa boolean := public.seguimiento_autoriza();
  v_etapa text;
begin
  if not (public.puede_editar() or v_directa) then
    raise exception 'Solo logística, gerencia o el administrador piden una excepción.' using errcode = '42501';
  end if;
  if p_tipo is null or p_tipo not in ('sin_cobertura', 'manual') then raise exception 'Elija el tipo de excepción.'; end if;
  if v_motivo is null or length(v_motivo) < 10 then raise exception 'Explique el motivo de la excepción (mínimo 10 letras).'; end if;
  if p_horas is null or p_horas not between 1 and v_tope then raise exception 'La excepción puede durar de 1 a % horas.', v_tope; end if;
  select a.etapa::text into v_etapa from public.asignaciones a where a.id = p_asignacion for update;
  if v_etapa is null then raise exception 'No existe ese camión.'; end if;
  if v_etapa in ('entregado', 'cancelado') then raise exception 'El viaje de este camión ya terminó.'; end if;
  if v_etapa = 'programado' and p_tipo = 'sin_cobertura' then raise exception 'La falta de cobertura se pide cuando el camión está en viaje.'; end if;
  -- La que ya venció deja de ocupar el lugar.
  update public.seguimiento_excepciones set estado = 'retirada', respuesta = 'Vencida', resuelta_en = coalesce(resuelta_en, now())
   where asignacion_id = p_asignacion and estado in ('pedida', 'autorizada') and vence_en <= now();
  if exists (select 1 from public.seguimiento_excepciones where asignacion_id = p_asignacion and estado in ('pedida', 'autorizada')) then
    raise exception 'Este camión ya tiene una excepción pedida o vigente.';
  end if;
  insert into public.seguimiento_excepciones (asignacion_id, tipo, motivo, vence_en, estado, pedida_por, resuelta_por, resuelta_en)
  values (p_asignacion, p_tipo, left(v_motivo, 300), now() + make_interval(hours => p_horas),
          case when v_directa then 'autorizada' else 'pedida' end, auth.uid(),
          case when v_directa then auth.uid() end, case when v_directa then now() end);
  insert into public.seguimiento_historial (asignacion_id, accion, detalle, usuario_id)
  values (p_asignacion, case when v_directa then 'excepcion_autorizada' else 'excepcion_pedida' end,
          p_tipo || ' · ' || p_horas || ' h · ' || left(v_motivo, 300), auth.uid());
  return case when v_directa then 'autorizada' else 'pedida' end;
end $$;
revoke all on function public.seguimiento_excepcion_pedir(uuid, text, text, integer) from public, anon;
grant execute on function public.seguimiento_excepcion_pedir(uuid, text, text, integer) to authenticated;

create or replace function public.seguimiento_excepcion_resolver(p_id uuid, p_accion text, p_respuesta text default null)
returns void language plpgsql security definer
set search_path = public, pg_temp as $$
declare
  x public.seguimiento_excepciones;
  v_respuesta text := left(nullif(btrim(coalesce(p_respuesta, '')), ''), 300);
begin
  if p_accion is null or p_accion not in ('autorizada', 'rechazada', 'retirada') then raise exception 'Elija qué hacer con la excepción.'; end if;
  if p_accion in ('autorizada', 'rechazada') and not public.seguimiento_autoriza() then
    raise exception 'Solo gerencia o el administrador autorizan una excepción.' using errcode = '42501';
  end if;
  if p_accion = 'retirada' and not (public.puede_editar() or public.seguimiento_autoriza()) then
    raise exception 'Solo logística, gerencia o el administrador retiran una excepción.' using errcode = '42501';
  end if;
  select * into x from public.seguimiento_excepciones where id = p_id for update;
  if x.id is null then raise exception 'No existe esa excepción.'; end if;
  if p_accion = 'retirada' then
    if x.estado not in ('pedida', 'autorizada') then raise exception 'Esa excepción ya no está vigente.'; end if;
  else
    if x.estado <> 'pedida' then raise exception 'Esa excepción ya fue resuelta.'; end if;
    if p_accion = 'autorizada' and x.vence_en <= now() then raise exception 'El plazo pedido ya venció: pida una excepción nueva.'; end if;
    if p_accion = 'rechazada' and length(coalesce(v_respuesta, '')) < 10 then raise exception 'Explique por qué se rechaza (mínimo 10 letras).'; end if;
  end if;
  update public.seguimiento_excepciones set estado = p_accion, resuelta_por = auth.uid(), resuelta_en = now(), respuesta = coalesce(v_respuesta, respuesta) where id = p_id;
  insert into public.seguimiento_historial (asignacion_id, accion, detalle, usuario_id)
  values (x.asignacion_id, 'excepcion_' || p_accion, concat_ws(' · ', x.tipo, v_respuesta), auth.uid());
end $$;
revoke all on function public.seguimiento_excepcion_resolver(uuid, text, text) from public, anon;
grant execute on function public.seguimiento_excepcion_resolver(uuid, text, text) to authenticated;

/** Excepciones de los camiones de una misión, con nombres, si están vigentes y si el usuario puede autorizar. */
create or replace function public.seguimiento_excepciones_mision(p_mision uuid)
returns table (id uuid, asignacion_id uuid, tipo text, motivo text, vence_en timestamptz, estado text, vigente boolean,
               pidio text, pedida_en timestamptz, resolvio text, resuelta_en timestamptz, respuesta text, puede_autorizar boolean)
language sql stable security definer
set search_path = public, pg_temp as $$
  select x.id, x.asignacion_id, x.tipo, x.motivo, x.vence_en, x.estado, x.estado = 'autorizada' and x.vence_en > now(),
         p.nombre, x.pedida_en, r.nombre, x.resuelta_en, x.respuesta, public.seguimiento_autoriza()
    from public.seguimiento_excepciones x
    join public.asignaciones a on a.id = x.asignacion_id
    left join public.usuarios p on p.id = x.pedida_por
    left join public.usuarios r on r.id = x.resuelta_por
   where a.mision_id = p_mision and public.es_personal()
     and (not public.solo_clientes_propios() or public.asignacion_propia(a.id))
   order by x.pedida_en desc
$$;
revoke all on function public.seguimiento_excepciones_mision(uuid) from public, anon;
grant execute on function public.seguimiento_excepciones_mision(uuid) to authenticated;

-- ── Aplicación verificada antes de la salida ──────────────────────────────────────────────
/** ¿Puede salir en cuanto a la aplicación? Sí, si el teléfono se comunicó en las últimas 24 h, hay excepción manual
 *  autorizada, el camión ya salió o la verificación está apagada. */
create or replace function public.seguimiento_app_lista(p_asignacion uuid)
returns boolean language sql stable security definer
set search_path = public, pg_temp as $$
  select coalesce((select c.valor <> 'true'::jsonb from public.configuracion c where c.clave = 'seguimiento_app_antes'), true)
      or exists (select 1 from public.asignaciones a where a.id = p_asignacion
                  and (a.salida_porteria is not null or a.registro_tardio_en is not null
                       or greatest(a.ultima_senal, a.tel_estado_en) > now() - interval '24 hours'))
      or exists (select 1 from public.seguimiento_excepciones x where x.asignacion_id = p_asignacion and x.tipo = 'manual'
                  and x.estado = 'autorizada' and x.vence_en > now())
$$;
revoke all on function public.seguimiento_app_lista(uuid) from public, anon, authenticated;

/** La usa portería al marcar la salida: sin aplicación verificada pide el motivo y lo deja en la historia. */
create or replace function public.seguimiento_salida_sin_app(p_asignacion uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public, pg_temp as $$
begin
  if public.seguimiento_app_lista(p_asignacion) then return; end if;
  if length(btrim(coalesce(p_motivo, ''))) < 10 then
    raise exception 'La aplicación del chofer no está verificada. Si sale igual, escriba el motivo (10 letras o más).';
  end if;
  insert into public.seguimiento_historial (asignacion_id, accion, detalle, usuario_id)
  values (p_asignacion, 'salida_sin_app', left(btrim(p_motivo), 300), auth.uid());
end $$;
revoke all on function public.seguimiento_salida_sin_app(uuid, text) from public, anon, authenticated;

-- Portería: se agrega la verificación en tres puntos del texto vigente; si no es el esperado, la migración se detiene.
do $$
declare
  v_lista text := pg_get_functiondef('public.porteria_camiones(text)'::regprocedure);
  v_salida text := pg_get_functiondef('public.porteria_marcar_salida(uuid, text)'::regprocedure);
  c_lista constant text := '(a.fin_carga is not null or a.liberado_en is not null) as lista';
  c_falta constant text := 'case when a.fin_carga is null and a.liberado_en is null then ''Cierre de carga'' end';
  c_marca constant text := 'if a.salida_porteria is not null then raise exception ''La salida de este camión ya está marcada.''; end if;';
begin
  if position('seguimiento_app_lista' in v_lista) > 0 then return; end if;
  if (length(v_lista) - length(replace(v_lista, c_lista, ''))) / length(c_lista) <> 1
     or (length(v_lista) - length(replace(v_lista, c_falta, ''))) / length(c_falta) <> 1
     or (length(v_salida) - length(replace(v_salida, c_marca, ''))) / length(c_marca) <> 1 then
    raise exception 'Las funciones de portería no tienen el texto esperado: revise la versión vigente antes de aplicar F0-B.';
  end if;
  v_lista := replace(v_lista, c_lista, '((a.fin_carga is not null or a.liberado_en is not null) and public.seguimiento_app_lista(a.id)) as lista');
  v_lista := replace(v_lista, c_falta, c_falta || ', case when not public.seguimiento_app_lista(a.id) then ''Aplicación del chofer sin verificar'' end');
  v_salida := replace(v_salida, c_marca, c_marca || ' perform public.seguimiento_salida_sin_app(a.id, p_motivo);');
  execute v_lista;
  execute v_salida;
end $$;

create or replace function public.fijar_plazos_seguimiento(
  p_app_antes boolean, p_sin_app_min integer, p_sin_gps_min integer, p_verificar_h integer, p_escalar_h integer
)
returns void language plpgsql security definer
set search_path = public, pg_temp as $$
begin
  if not public.es_administrador() then
    raise exception 'Solo el administrador cambia estos plazos.' using errcode = '42501';
  end if;
  if p_sin_app_min is null or p_sin_app_min not between 15 and 1440 or p_sin_gps_min is null or p_sin_gps_min not between 15 and 1440 then
    raise exception 'Los avisos de aplicación y de primera posición van de 15 a 1440 minutos.';
  end if;
  if p_app_antes is null then raise exception 'Indique si la aplicación se verifica antes de la salida.'; end if;
  if p_verificar_h is null or p_verificar_h not between 1 and 72 then raise exception 'La próxima verificación va de 1 a 72 horas.'; end if;
  if p_escalar_h is null or p_escalar_h not between 2 and 168 then raise exception 'El aviso a gerencia va de 2 a 168 horas.'; end if;
  if p_escalar_h <= p_verificar_h then raise exception 'El aviso a gerencia debe ser posterior a la comprobación manual.'; end if;
  insert into public.configuracion (clave, valor, actualizado_en) values
    ('seguimiento_app_antes', to_jsonb(p_app_antes), now()), ('seguimiento_sin_app_min', to_jsonb(p_sin_app_min), now()), ('seguimiento_sin_gps_min', to_jsonb(p_sin_gps_min), now()),
    ('seguimiento_verificar_h', to_jsonb(p_verificar_h), now()), ('seguimiento_escalar_h', to_jsonb(p_escalar_h), now())
  on conflict (clave) do update set valor = excluded.valor, actualizado_en = now();
end $$;
revoke all on function public.fijar_plazos_seguimiento(boolean, integer, integer, integer, integer) from public, anon;
grant execute on function public.fijar_plazos_seguimiento(boolean, integer, integer, integer, integer) to authenticated;

-- ── Alarmas ───────────────────────────────────────────────────────────────────────────────
/** ¿Tiene una excepción autorizada y vigente? Entonces «sin contacto» no repite el aviso. */
create or replace function public.seguimiento_exceptuado(p_ref text)
returns boolean language sql stable security definer
set search_path = public, pg_temp as $$
  select exists (select 1 from public.seguimiento_excepciones x where x.asignacion_id::text = p_ref and x.estado = 'autorizada' and x.vence_en > now())
$$;
revoke all on function public.seguimiento_exceptuado(text) from public, anon, authenticated;

create or replace function public.seguimiento_alarmas_fuentes(p_todas boolean default false)
returns table (tipo text, ref_id text, titulo text, detalle text, quien text, enlace text, desde timestamptz, datos jsonb)
language sql stable security definer
set search_path = public, pg_temp as $$
  with x as (
    select b.*, coalesce(v.placa, 'sin placa') as placa, concat_ws(' · ', c.nombre, m.codigo, cl.razon_social) as quienes,
           (select 'Atiende ' || u.nombre from public.usuarios u where u.id = b.responsable_id) as atiende,
           '/misiones/' || b.mision_id || '?camion=' || b.asignacion_id as ir
      from public.seguimiento_base() b
      join public.asignaciones a on a.id = b.asignacion_id
      join public.misiones m on m.id = b.mision_id
      left join public.vehiculos v on v.id = a.vehiculo_id
      left join public.conductores c on c.id = a.conductor_id
      left join public.clientes cl on cl.id = m.cliente_id
     where not b.en_bloqueo
  )
  -- En planta, todavía sin la aplicación verificada: hay tiempo de resolverlo antes de la salida (últimos 3 días).
  select 'camion_por_salir_sin_app', a.id::text, 'Verificar la aplicación antes de la salida · ' || coalesce(v.placa, 'sin placa'),
         concat_ws(' · ', c.nombre, m.codigo, cl.razon_social) || '. Pida al chofer que la abra o pida seguimiento manual a gerencia.',
         null::text, '/misiones/' || a.mision_id || '?camion=' || a.id, a.llegada_fabrica, jsonb_build_object('mision_id', a.mision_id)
    from public.asignaciones a
    join public.misiones m on m.id = a.mision_id
    left join public.vehiculos v on v.id = a.vehiculo_id
    left join public.conductores c on c.id = a.conductor_id
    left join public.clientes cl on cl.id = m.cliente_id
   where a.etapa = 'programado' and coalesce(a.tramo, 1) = 1 and a.salida_porteria is null
     and a.llegada_fabrica > now() - interval '3 days' and not public.seguimiento_app_lista(a.id)
  union all
  select 'excepcion_por_autorizar', e.asignacion_id::text,
         case e.tipo when 'manual' then 'Autorizar seguimiento manual · ' else 'Autorizar viaje sin cobertura · ' end || coalesce(v.placa, 'sin placa'),
         'Pide ' || coalesce(u.nombre, 'logística') || ' hasta ' || to_char(e.vence_en at time zone 'America/La_Paz', 'DD/MM/YYYY HH24:MI') || ': «' || e.motivo || '»',
         null::text, '/misiones/' || a.mision_id || '?camion=' || a.id, e.pedida_en, jsonb_build_object('mision_id', a.mision_id)
    from public.seguimiento_excepciones e
    join public.asignaciones a on a.id = e.asignacion_id
    left join public.vehiculos v on v.id = a.vehiculo_id
    left join public.usuarios u on u.id = e.pedida_por
   where e.estado = 'pedida' and e.vence_en > now() and a.etapa not in ('entregado', 'cancelado')
  union all
  -- Nunca vinculó la aplicación.
  select 'camion_sin_app', x.asignacion_id::text, 'Camión ' || x.placa || ' viaja sin la aplicación vinculada',
         x.quienes || ' · en viaje desde ' || to_char(x.inicio_viaje at time zone 'America/La_Paz', 'DD/MM/YYYY HH24:MI')
           || '. Vincule la aplicación o pida seguimiento manual a gerencia.',
         x.atiende, x.ir, x.inicio_viaje, jsonb_build_object('mision_id', x.mision_id)
    from x where x.situacion = 'sin_app'
     and x.inicio_viaje < now() - make_interval(mins => public.config_entero('seguimiento_sin_app_min', 15))
  union all
  -- Vinculada y con contacto (o sin él), pero todavía sin una posición. La señal perdida va en «sin contacto».
  select 'camion_sin_gps', x.asignacion_id::text, 'Camión ' || x.placa || ' sin primera posición GPS',
         x.quienes || ' · en viaje desde ' || to_char(x.inicio_viaje at time zone 'America/La_Paz', 'DD/MM/YYYY HH24:MI')
           || '. Pida al chofer que active la ubicación.',
         x.atiende, x.ir, x.inicio_viaje, jsonb_build_object('mision_id', x.mision_id)
    from x where x.situacion = 'sin_gps'
     and x.inicio_viaje < now() - make_interval(mins => public.config_entero('seguimiento_sin_gps_min', 15))
     -- Si además el teléfono calla, ya avisa «sin contacto»: no se abren dos alarmas por el mismo camión.
     and (x.ultima_comunicacion is null or x.ultima_comunicacion >= now() - make_interval(mins => public.config_entero('sin_contacto_aviso_min', 120)))
  union all
  -- Alguien quedó en volver a verificar y la hora pasó.
  select 'seguimiento_por_verificar', x.asignacion_id::text, 'Verificar camión ' || x.placa,
         x.quienes || ' · la verificación era a las ' || to_char(x.proxima_verificacion at time zone 'America/La_Paz', 'HH24:MI "del" DD/MM/YYYY'),
         x.atiende, x.ir, x.proxima_verificacion, jsonb_build_object('mision_id', x.mision_id)
    from x where x.situacion not in ('en_linea', 'sin_cobertura') and x.proxima_verificacion < now()
  union all
  -- Ni teléfono ni contacto humano con respuesta en N horas.
  select 'seguimiento_escalado', x.asignacion_id::text, 'Sin noticias del camión ' || x.placa,
         x.quienes || ' · última noticia ' || to_char(x.ultima_noticia at time zone 'America/La_Paz', 'DD/MM/YYYY HH24:MI')
           || ' · ' || case x.situacion when 'sin_app' then 'aplicación sin vincular' when 'sin_gps' then 'sin primera posición'
                                        when 'manual' then 'seguimiento manual' else 'señal perdida' end,
         x.atiende, x.ir, x.ultima_noticia + make_interval(hours => public.config_entero('seguimiento_escalar_h', 6)),
         jsonb_build_object('mision_id', x.mision_id, 'situacion', x.situacion)
    from x where x.situacion not in ('en_linea', 'sin_cobertura')
     and x.ultima_noticia < now() - make_interval(hours => public.config_entero('seguimiento_escalar_h', 6))
$$;
revoke all on function public.seguimiento_alarmas_fuentes(boolean) from public, anon, authenticated;

-- Se conectan al centro de alarmas cambiando solo dos puntos del texto vigente de alarmas_fuentes (así no se pisa
-- ninguna fuente agregada por otra migración). Si el texto no es el esperado, la migración se detiene sin cambiar nada.
do $$
declare
  v_def text := pg_get_functiondef('public.alarmas_fuentes(boolean)'::regprocedure);
  v_nuevo text;
  c_bloqueo constant text := 'a.id::text = f.ref_id and a.bloqueo_id is not null))';
  c_cierre constant text := 'select d.* from public.despacho_alarmas_fuentes(p_todas) d';
begin
  if position('seguimiento_alarmas_fuentes' in v_def) > 0 then return; end if;
  if (length(v_def) - length(replace(v_def, c_bloqueo, ''))) / length(c_bloqueo) <> 1
     or (length(v_def) - length(replace(v_def, c_cierre, ''))) / length(c_cierre) <> 1 then
    raise exception 'alarmas_fuentes no tiene el texto esperado: revise la versión vigente antes de aplicar F0-B.';
  end if;
  v_nuevo := replace(v_def, c_bloqueo, c_bloqueo || ' and not (f.tipo in (''sin_contacto'', ''sin_contacto_aviso'') and public.seguimiento_exceptuado(f.ref_id))');
  v_nuevo := replace(v_nuevo, c_cierre, c_cierre || ' union all select sg.* from public.seguimiento_alarmas_fuentes(p_todas) sg');
  execute v_nuevo;
end $$;
revoke all on function public.alarmas_fuentes(boolean) from public, anon, authenticated;

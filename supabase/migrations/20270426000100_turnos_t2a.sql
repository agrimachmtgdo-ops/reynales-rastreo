-- =============================================================================
-- Control de producción · T2a: entrega del turno y firmas (plan T2 y diseño
-- «Turnos T2a - entrega del turno, corrección y PIN» aprobados por Ronald el 2026-12-04)
--
-- 20 Entrega: el jefe que abre el turno siguiente recibe la línea. Si el último turno
--    cerrado de la línea (últimas 24 horas) no fue recibido, abrir_turno exige p_recibe
--    y anota recibido_por / recibido_en en ese turno («Entregó · Recibió»).
-- 29 Reabrir = corrección: el turno sigue cerrado (o vuelve de aprobado a cerrado) y
--    acepta registros y anulaciones durante 2 horas (correccion_hasta) sin bloquear la
--    línea, que puede tener otro turno abierto. Ya no se borra la lectura final de energía.
--    terminar_correccion cierra la ventana antes. No se aprueba un turno en corrección.
-- 31 Firma con PIN: envasar acepta una firma vigente de 30 minutos (por navegador y
--    usuario) en lugar del PIN. Abrir, cerrar y la limpieza siempre piden el PIN.
--    desbloquear_pin_jefe: producción o el administrador, con registro de quién y cuándo.
--    Lotes nuevos con año: PREFIJO-AAMMDD-NN. Los lotes ya creados no cambian.
--
-- No borra ni cambia turnos, eventos ni lotes existentes.
-- Reversión: supabase/revertir/20270426000100_turnos_t2a.sql
-- =============================================================================
set search_path = public, extensions;

alter table public.turnos_planta
  add column correccion_hasta timestamptz,
  add column recibido_por uuid references public.jefes_turno (id) on delete restrict,
  add column recibido_en timestamptz,
  add constraint turnos_planta_recibido check ((recibido_por is null) = (recibido_en is null));
comment on column public.turnos_planta.correccion_hasta is 'T2a: el turno cerrado acepta registros hasta esta hora (reabierto para corregir).';
comment on column public.turnos_planta.recibido_por is 'T2a: jefe del turno siguiente que recibió la línea (leyó las novedades).';

alter table public.jefes_turno
  add column pin_desbloqueado_por uuid references public.usuarios (id) on delete set null,
  add column pin_desbloqueado_en timestamptz;

-- Firma vigente de un jefe (30 minutos) para envasar sin repetir el PIN. Solo se guarda el hash.
create table public.firmas_jefe (
  token_hash text primary key,
  jefe_id    uuid not null references public.jefes_turno (id) on delete cascade,
  usuario_id uuid references public.usuarios (id) on delete cascade,
  vence_en   timestamptz not null,
  creado_en  timestamptz not null default now()
);
comment on table public.firmas_jefe is 'T2a: firma con PIN vigente 30 minutos en un navegador. Se usa solo desde funciones.';
alter table public.firmas_jefe enable row level security;
revoke all on public.firmas_jefe from anon, authenticated;

-- ---------------------------------------------------------------------------
-- Registros: también durante la corrección
-- ---------------------------------------------------------------------------
create or replace function public.turno_rechaza_eventos(t public.turnos_planta, p_anular boolean default false)
returns text language plpgsql stable
set search_path = public as $$
declare
  v_fin timestamptz;
  v_limite timestamptz;
begin
  if t.estado = 'aprobado' then
    return case when p_anular then 'El turno ya está aprobado: no se anulan eventos.'
                else 'El turno ya está aprobado: no admite más registros.' end;
  end if;
  -- T2a: reabierto para corregir (sigue cerrado).
  if t.estado = 'cerrado' and t.correccion_hasta > now() then
    return null;
  end if;
  if t.estado = 'cerrado' and t.cerrado_en <= now() - interval '2 hours' then
    return 'Pasaron más de 2 horas desde el cierre: pida al administrador o a gerencia que lo reabra para corregir.';
  end if;
  -- Hasta 2 horas después de la hora de fin (o de una reapertura anterior a T2a).
  v_fin := public.fin_turno_planta(t);
  v_limite := greatest(v_fin + interval '2 hours', t.reabierto_en + interval '2 hours');
  if v_fin is null or now() <= v_limite then
    return null;
  end if;
  if t.estado = 'cerrado' then
    return format('Este turno terminó a las %s: ya no admite registros. Si falta algo, pida al administrador o a gerencia que lo reabra para corregir.',
                  to_char(v_fin at time zone 'America/La_Paz', 'HH24:MI'));
  end if;
  return format('Este turno terminó a las %s. Ciérrelo para abrir el siguiente.',
                to_char(v_fin at time zone 'America/La_Paz', 'HH24:MI'));
end $$;

-- ---------------------------------------------------------------------------
-- 20 · Entrega del turno
-- ---------------------------------------------------------------------------
-- Último turno cerrado de la línea que nadie recibió todavía (últimas 24 horas), o null.
create or replace function public.turno_por_recibir(p_linea uuid)
returns uuid language sql stable
set search_path = public as $$
  select id from (
    select id, recibido_en, cerrado_en from public.turnos_planta
     where linea_id = p_linea and estado <> 'abierto'
     order by cerrado_en desc nulls last limit 1
  ) u
  where u.recibido_en is null and u.cerrado_en > now() - interval '24 hours'
$$;
revoke execute on function public.turno_por_recibir(uuid) from public, anon, authenticated;

drop function public.abrir_turno(uuid, uuid, date, uuid, text, jsonb);
create function public.abrir_turno(p_linea uuid, p_turno uuid, p_fecha date, p_jefe uuid, p_pin text, p_lecturas jsonb,
                                   p_recibe boolean default false)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  hoy date := (now() at time zone 'America/La_Paz')::date;
  v_fecha date := coalesce(p_fecha, (now() at time zone 'America/La_Paz')::date);
  v_pin jsonb;
  v_id uuid;
  v_anterior uuid;
  pl public.turnos_plantilla;
  v_inicio timestamptz;
  v_fin timestamptz;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador abren turnos.' using errcode = '42501';
  end if;
  if not exists (select 1 from public.lineas_planta where id = p_linea and activo) then
    raise exception 'Elija una línea activa.';
  end if;
  select * into pl from public.turnos_plantilla where id = p_turno and activo;
  if pl.id is null then
    raise exception 'Elija el turno (mañana, tarde o noche).';
  end if;
  if v_fecha > hoy or v_fecha < hoy - 1 then
    raise exception 'El turno es de hoy o de ayer (turno de noche).';
  end if;
  -- Solo el turno de la hora actual, con 2 horas de margen antes del inicio y después del fin.
  v_inicio := (v_fecha + pl.hora_inicio) at time zone 'America/La_Paz';
  v_fin := ((v_fecha + case when pl.hora_fin <= pl.hora_inicio then 1 else 0 end) + pl.hora_fin) at time zone 'America/La_Paz';
  if now() < v_inicio - interval '2 hours' or now() > v_fin + interval '2 hours' then
    raise exception 'El turno % del % va de % a %: no corresponde a esta hora. Elija el turno actual.',
      lower(pl.nombre), to_char(v_fecha, 'DD/MM'), to_char(pl.hora_inicio, 'HH24:MI'), to_char(pl.hora_fin, 'HH24:MI');
  end if;
  if exists (select 1 from public.partes_diarios where fecha = v_fecha and estado = 'aprobado') then
    raise exception 'El parte del % ya está aprobado: pida al administrador que lo reabra antes de abrir otro turno.', to_char(v_fecha, 'DD/MM');
  end if;
  if exists (select 1 from public.turnos_planta where linea_id = p_linea and estado = 'abierto') then
    raise exception 'Esta línea ya tiene un turno abierto. Ciérrelo antes de abrir otro.';
  end if;
  if exists (select 1 from public.turnos_planta where linea_id = p_linea and fecha = v_fecha and turno_id = p_turno) then
    raise exception 'Ese turno ya se registró en esta línea y fecha.';
  end if;
  if p_jefe is null then
    raise exception 'Elija el jefe de turno.';
  end if;
  -- T2a: quien abre recibe la línea del turno anterior.
  v_anterior := public.turno_por_recibir(p_linea);
  if v_anterior is not null and not coalesce(p_recibe, false) then
    raise exception 'Marque «Leí las novedades y recibo la línea» para abrir el turno.';
  end if;

  v_pin := public.verificar_pin_jefe(p_jefe, p_pin);
  if v_pin ->> 'estado' <> 'ok' then
    return v_pin;
  end if;

  insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id)
  values (p_linea, v_fecha, p_turno, p_jefe)
  returning id into v_id;
  if v_anterior is not null then
    update public.turnos_planta set recibido_por = p_jefe, recibido_en = now() where id = v_anterior;
  end if;
  perform public.guardar_lecturas_turno(v_id, p_linea, 'apertura', p_lecturas);
  return jsonb_build_object('estado', 'ok', 'turno_id', v_id, 'recibido', v_anterior);
end $$;
revoke execute on function public.abrir_turno(uuid, uuid, date, uuid, text, jsonb, boolean) from public, anon;
grant execute on function public.abrir_turno(uuid, uuid, date, uuid, text, jsonb, boolean) to authenticated;

-- ---------------------------------------------------------------------------
-- 29 · Reabrir = corrección de 2 horas
-- ---------------------------------------------------------------------------
create or replace function public.reabrir_turno(p_turno uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  t public.turnos_planta;
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('gerencia')) then
    raise exception 'Solo el administrador o gerencia reabren turnos.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_motivo)), 0) < 5 then
    raise exception 'Escriba por qué se reabre el turno.';
  end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if t.estado = 'abierto' then raise exception 'El turno está abierto: se corrige ahí mismo.'; end if;
  if t.correccion_hasta > now() then
    raise exception 'El turno ya está en corrección hasta las %.', to_char(t.correccion_hasta at time zone 'America/La_Paz', 'HH24:MI');
  end if;
  -- Sigue cerrado (con su cierre, su firma y su lectura final); solo admite correcciones 2 horas.
  update public.turnos_planta
     set estado = 'cerrado', aprobado_en = null, aprobado_por = null,
         correccion_hasta = now() + interval '2 hours',
         reabierto_en = now(), reabierto_por = auth.uid(), motivo_reapertura = left(btrim(p_motivo), 300)
   where id = t.id;
  -- Si el día ya tenía el parte aprobado, el parte pasa a «reabierto» (la copia queda en el historial).
  update public.partes_diarios
     set estado = 'reabierto',
         historial = historial || jsonb_build_object('aprobado_en', aprobado_en, 'aprobado_por', aprobado_por,
                        'novedades', to_jsonb(novedades), 'copia', copia,
                        'reabierto_en', now(), 'reabierto_por', auth.uid(),
                        'motivo', left('Se reabrió un turno: ' || btrim(p_motivo), 300))
   where fecha = t.fecha and estado = 'aprobado';
end $$;

-- Termina la corrección antes de las 2 horas: el turno queda «Por aprobar».
create or replace function public.terminar_correccion(p_turno uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  t public.turnos_planta;
begin
  if not (public.opera_planta() or public.tiene_perfil('gerencia')) then
    raise exception 'Solo planta, producción, gerencia o el administrador terminan la corrección.' using errcode = '42501';
  end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if not coalesce(t.correccion_hasta > now(), false) then raise exception 'El turno no está en corrección.'; end if;
  update public.turnos_planta set correccion_hasta = now() where id = t.id;
end $$;
revoke execute on function public.terminar_correccion(uuid) from public, anon;
grant execute on function public.terminar_correccion(uuid) to authenticated;

create or replace function public.aprobar_turno(p_turno uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  t public.turnos_planta;
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('produccion')) then
    raise exception 'Solo producción o el administrador aprueban turnos.' using errcode = '42501';
  end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if t.estado = 'abierto' then raise exception 'El turno sigue abierto: ciérrelo primero.'; end if;
  if t.estado = 'aprobado' then raise exception 'El turno ya está aprobado.'; end if;
  if t.correccion_hasta > now() then
    raise exception 'El turno está en corrección hasta las %: termine la corrección antes de aprobar.',
      to_char(t.correccion_hasta at time zone 'America/La_Paz', 'HH24:MI');
  end if;
  -- T1a: quien registró el turno no lo aprueba, y un turno con «error de datos» no se aprueba.
  if public.registro_turno(t.id) then
    raise exception 'Usted registró este turno: lo aprueba otra persona de producción.' using errcode = '42501';
  end if;
  if public.calcular_balance_planta(t.linea_id, array[t.id], 'turno') ->> 'semaforo' = 'error_datos' then
    raise exception 'El balance del turno tiene un error de datos (salió más de lo que entró): corríjalo antes de aprobar.';
  end if;
  update public.turnos_planta set estado = 'aprobado', aprobado_por = auth.uid(), aprobado_en = now() where id = t.id;
end $$;

-- Aprobar el día: no con un turno en corrección (resto igual que T1a).
create or replace function public.aprobar_parte_diario(p_fecha date, p_novedades text[], p_metas jsonb)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  v_nov text[];
  v_abiertos integer;
  v_turnos integer;
  v_aprobados integer;
  p public.partes_diarios;
  v_propios text;
  v_error text;
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('produccion')) then
    raise exception 'Solo producción o el administrador aprueban el parte diario.' using errcode = '42501';
  end if;
  select coalesce(array_agg(btrim(x) order by o), '{}') into v_nov
    from unnest(coalesce(p_novedades, '{}')) with ordinality u(x, o) where btrim(coalesce(x, '')) <> '';
  if cardinality(v_nov) > 3 then raise exception 'Son hasta tres novedades.'; end if;
  if exists (select 1 from unnest(v_nov) x where length(x) > 300) then
    raise exception 'Cada novedad va hasta 300 letras.';
  end if;
  select * into p from public.partes_diarios where fecha = p_fecha for update;
  if p.fecha is not null and p.estado = 'aprobado' then raise exception 'El parte de ese día ya está aprobado.'; end if;
  select count(*), count(*) filter (where estado = 'abierto') into v_turnos, v_abiertos
    from public.turnos_planta where fecha = p_fecha;
  if v_turnos = 0 then raise exception 'No hay turnos ese día.'; end if;
  if v_abiertos > 0 then
    raise exception 'Hay % turno% abierto%: ciérrelo% antes de aprobar el día.',
      v_abiertos, case when v_abiertos = 1 then '' else 's' end, case when v_abiertos = 1 then '' else 's' end,
      case when v_abiertos = 1 then '' else 's' end;
  end if;

  -- T2a: un turno en corrección no se aprueba hasta que termine la corrección.
  if exists (select 1 from public.turnos_planta where fecha = p_fecha and correccion_hasta > now()) then
    raise exception 'Hay un turno en corrección ese día: termine la corrección antes de aprobar el día.';
  end if;

  -- T1a: aprobar el día aprueba sus turnos cerrados: las mismas reglas que aprobar_turno.
  select string_agg(l.nombre || ' · ' || tp.nombre, ', ') into v_propios
    from public.turnos_planta t
    join public.lineas_planta l on l.id = t.linea_id
    join public.turnos_plantilla tp on tp.id = t.turno_id
   where t.fecha = p_fecha and t.estado = 'cerrado' and public.registro_turno(t.id);
  if v_propios is not null then
    raise exception 'Usted registró %: otra persona de producción aprueba el día.', v_propios using errcode = '42501';
  end if;
  select string_agg(b ->> 'linea', ', ') into v_error
    from jsonb_array_elements(public.balance_dia(p_fecha)) b where b ->> 'semaforo' = 'error_datos';
  if v_error is not null then
    raise exception 'El balance de % tiene un error de datos (salió más de lo que entró): corríjalo antes de aprobar el día.', v_error;
  end if;

  update public.turnos_planta set estado = 'aprobado', aprobado_por = auth.uid(), aprobado_en = now()
   where fecha = p_fecha and estado = 'cerrado';
  get diagnostics v_aprobados = row_count;

  insert into public.partes_diarios (fecha, estado, novedades, copia, aprobado_por, aprobado_en)
  values (p_fecha, 'aprobado', v_nov,
          jsonb_build_object('lineas', public.balance_dia(p_fecha), 'metas', coalesce(p_metas, '{}'), 'turnos', v_turnos),
          auth.uid(), now())
  on conflict (fecha) do update
    set estado = 'aprobado', novedades = excluded.novedades, copia = excluded.copia,
        aprobado_por = excluded.aprobado_por, aprobado_en = excluded.aprobado_en;
  return jsonb_build_object('turnos_aprobados', v_aprobados);
end $$;

-- ---------------------------------------------------------------------------
-- 31 · Firma vigente 30 minutos, desbloqueo del PIN y lote con año
-- ---------------------------------------------------------------------------
-- Firma de envasado: una firma vigente del mismo jefe y usuario evita repetir el PIN.
-- Sin firma vigente y sin PIN responde «firma_vencida» (no cuenta como intento fallido).
-- Con el PIN correcto entrega una firma nueva por 30 minutos.
create or replace function public.verificar_firma_jefe(p_jefe uuid, p_pin text, p_firma text)
returns jsonb language plpgsql security definer
set search_path = public, extensions as $$
declare
  f public.firmas_jefe;
  j public.jefes_turno;
  v_pin jsonb;
  v_token text;
  v_vence timestamptz;
begin
  if nullif(p_firma, '') is not null then
    select * into f from public.firmas_jefe
     where token_hash = encode(digest(p_firma, 'sha256'), 'hex') and jefe_id = p_jefe
       and usuario_id is not distinct from auth.uid() and vence_en > now();
    select * into j from public.jefes_turno where id = p_jefe;
    if f.token_hash is not null and j.activo and not coalesce(j.pin_bloqueado_hasta > now(), false) then
      return jsonb_build_object('estado', 'ok', 'firma', p_firma, 'vence', f.vence_en);
    end if;
  end if;
  if nullif(p_pin, '') is null then
    return jsonb_build_object('estado', 'firma_vencida');
  end if;
  v_pin := public.verificar_pin_jefe(p_jefe, p_pin);
  if v_pin ->> 'estado' <> 'ok' then
    return v_pin;
  end if;
  delete from public.firmas_jefe where vence_en < now() - interval '1 day';
  v_token := encode(gen_random_bytes(24), 'hex');
  v_vence := now() + interval '30 minutes';
  insert into public.firmas_jefe (token_hash, jefe_id, usuario_id, vence_en)
  values (encode(digest(v_token, 'sha256'), 'hex'), p_jefe, auth.uid(), v_vence);
  return jsonb_build_object('estado', 'ok', 'firma', v_token, 'vence', v_vence);
end $$;
revoke execute on function public.verificar_firma_jefe(uuid, text, text) from public, anon, authenticated;

-- Producción o el administrador desbloquean el PIN de un jefe (queda quién y cuándo).
create or replace function public.desbloquear_pin_jefe(p_jefe uuid)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('produccion')) then
    raise exception 'Solo producción o el administrador desbloquean el PIN.' using errcode = '42501';
  end if;
  update public.jefes_turno
     set pin_intentos = 0, pin_bloqueado_hasta = null, pin_desbloqueado_por = auth.uid(), pin_desbloqueado_en = now()
   where id = p_jefe;
  if not found then raise exception 'El jefe de turno ya no existe.'; end if;
end $$;
revoke execute on function public.desbloquear_pin_jefe(uuid) from public, anon;
grant execute on function public.desbloquear_pin_jefe(uuid) to authenticated;

-- Lote con año: PREFIJO-AAMMDD-NN (antes PREFIJO-DDMM-NN, que se repetía cada año).
create or replace function public.codigo_lote_planta(p_producto uuid, p_fecha date)
returns text language plpgsql stable
set search_path = public as $$
declare
  v_prefijo text;
  v_base text;
  n integer := 1;
begin
  select coalesce(p.prefijo_lote,
           nullif(upper(left(string_agg(left(w, 1), '' order by o), 6)), ''))
    into v_prefijo
    from public.productos p
    left join lateral unnest(regexp_split_to_array(
           translate(p.nombre, 'áéíóúÁÉÍÓÚñÑ', 'aeiouAEIOUnN'), '[^A-Za-z]+')) with ordinality as t(w, o)
      on length(w) > 2
   where p.id = p_producto
   group by p.prefijo_lote;
  v_base := coalesce(v_prefijo, 'L') || '-' || to_char(p_fecha, 'YYMMDD') || '-';
  while exists (select 1 from public.lotes_producidos where codigo = v_base || lpad(n::text, 2, '0')) loop
    n := n + 1;
  end loop;
  return v_base || lpad(n::text, 2, '0');
end $$;

-- Envasar: firma vigente o PIN (resto igual que T1b).
create or replace function public.envasar_turno(p_turno uuid, p_datos jsonb)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  t public.turnos_planta;
  v_uid uuid;
  v_producto uuid;
  v_pres text := coalesce(p_datos ->> 'presentacion', '');
  v_unid integer;
  v_kg numeric;
  v_jefe uuid;
  v_nota text := nullif(btrim(coalesce(p_datos ->> 'nota', '')), '');
  v_previo record;
  v_pin jsonb;
  v_vida integer;
  l public.lotes_producidos;
  v_id uuid;
  v_balanza numeric;
  v_origen text;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador envasan.' using errcode = '42501';
  end if;
  begin
    v_uid := nullif(p_datos ->> 'uid', '')::uuid;
    v_producto := nullif(p_datos ->> 'producto_id', '')::uuid;
    v_jefe := nullif(p_datos ->> 'jefe_id', '')::uuid;
    if v_pres = 'granel' then
      v_kg := round(nullif(p_datos ->> 'kg', '')::numeric, 1);
    else
      v_unid := nullif(p_datos ->> 'unidades', '')::numeric::integer;
      -- T1b: peso de balanza del big bag (opcional; sin él queda «nominal»).
      v_balanza := round(nullif(p_datos ->> 'kg_balanza', '')::numeric, 1);
    end if;
  exception when data_exception then
    raise exception 'Hay un dato mal escrito (número o código): revise lo que escribió e inténtelo de nuevo.';
  end;
  if v_uid is null then raise exception 'Falta el identificador del evento.'; end if;
  perform pg_advisory_xact_lock(hashtextextended('evento_turno:' || v_uid::text, 0));
  select e.id, e.lote_id, l2.codigo into v_previo
    from public.eventos_turno e left join public.lotes_producidos l2 on l2.id = e.lote_id where e.uid = v_uid;
  if v_previo.id is not null then
    return jsonb_build_object('estado', 'repetido', 'evento_id', v_previo.id, 'lote_id', v_previo.lote_id, 'codigo', v_previo.codigo);
  end if;

  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if public.turno_rechaza_eventos(t) is not null then
    raise exception '%', public.turno_rechaza_eventos(t);
  end if;
  if not exists (select 1 from public.productos_envasado_linea(t.linea_id) p where p.id = v_producto) then
    raise exception 'Elija un producto que salga de esta línea.';
  end if;
  if v_pres not in ('saco_50', 'saco_40', 'big_bag_1200', 'granel') then raise exception 'Elija la presentación.'; end if;
  if v_pres = 'granel' then
    if v_kg is null or v_kg <= 0 then raise exception 'Escriba los kg envasados a granel.'; end if;
    if v_kg > 200000 then raise exception 'Revise los kg: son más de 200.000.'; end if;
  else
    if v_unid is null or v_unid < 1 then raise exception 'Escriba cuántos sacos o big bags se envasaron.'; end if;
    if v_unid > 5000 then raise exception 'Revise la cantidad: son más de 5.000 en un registro.'; end if;
    v_kg := v_unid * public.kg_por_unidad(v_pres);
    v_origen := 'nominal';
    if v_pres = 'big_bag_1200' and v_balanza is not null then
      if v_balanza < v_unid * public.kg_por_unidad(v_pres) * 0.7 or v_balanza > v_unid * public.kg_por_unidad(v_pres) * 1.3 then
        raise exception 'Revise el peso de balanza: % big bag% deberían pesar cerca de % kg.', v_unid,
          case when v_unid = 1 then '' else 's' end, replace(to_char(v_unid * public.kg_por_unidad(v_pres), 'FM999,999,990'), ',', '.');
      end if;
      v_kg := v_balanza;
      v_origen := 'pesado';
    end if;
  end if;
  if v_pres = 'granel' then v_origen := 'pesado'; end if;
  if v_jefe is null then raise exception 'Elija el jefe de turno que firma.'; end if;

  -- T2a: firma vigente (30 minutos) o PIN.
  v_pin := public.verificar_firma_jefe(v_jefe, p_datos ->> 'pin', p_datos ->> 'firma');
  if v_pin ->> 'estado' <> 'ok' then
    return v_pin;
  end if;

  -- Lote del turno para ese producto y presentación, mientras siga sin liberar.
  select * into l from public.lotes_producidos
   where turno_id = t.id and producto_id = v_producto and presentacion = v_pres and clase = 'terminado'
     and estado in ('en_produccion', 'en_analisis')
   order by creado_en desc limit 1
   for update;
  if l.id is null then
    select vida_util_dias into v_vida from public.productos where id = v_producto;
    insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, estado, origen, clase,
                                         unidades_producidas, kg_producidos, turno_id)
    values (v_producto, public.codigo_lote_planta(v_producto, t.fecha), t.fecha, t.fecha + v_vida, v_pres, 'en_analisis',
            'produccion', 'terminado', v_unid, v_kg, t.id)
    returning * into l;
  else
    update public.lotes_producidos
       set unidades_producidas = case when v_pres = 'granel' then null else unidades_producidas + v_unid end,
           kg_producidos = kg_producidos + v_kg
     where id = l.id;
  end if;

  insert into public.eventos_turno (turno_id, uid, tipo, kg, unidades, presentacion, producto_id, lote_id, jefe_id, nota, detalle, peso_origen)
  values (t.id, v_uid, 'envasado', v_kg, v_unid, v_pres, v_producto, l.id, v_jefe, v_nota,
          jsonb_build_array(jsonb_build_object('lote_id', l.id, 'codigo', l.codigo, 'kg', v_kg,
            'producto', (select nombre from public.productos where id = v_producto))), v_origen)
  returning id into v_id;
  insert into public.movimientos_lote (lote_id, tipo, unidades, kg, evento_turno_id, motivo)
  values (l.id, 'produccion', v_unid, v_kg, v_id, 'Envasado turno ' || t.fecha);
  return jsonb_build_object('estado', 'ok', 'evento_id', v_id, 'lote_id', l.id, 'codigo', l.codigo,
                            'firma', v_pin ->> 'firma', 'vence', v_pin ->> 'vence');
end $$;

-- Las demás funciones reemplazadas conservan sus permisos (create or replace).

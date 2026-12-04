-- =============================================================================
-- Módulo «Tipo de cambio» · T1: lectura automática del tipo de cambio oficial del BCB
-- (plan aprobado por Ronald el 2026-12-04, decisiones recomendadas).
--
--   * Desde el 29/06/2026 el tipo de cambio es flexible: el BCB publica cada día un único
--     Tipo de Cambio Oficial (TCO) con fecha de corte y fecha de vigencia. Manda la VIGENCIA.
--   * La función de Supabase «tipo-cambio-bcb» lee la página del BCB 3 veces al día
--     (19:00, 22:00 y 07:00 de La Paz) y llama a registrar_tipo_cambio_bcb().
--   * En tipos_cambio solo entran valores válidos: los que superan el límite de variación
--     (3 % por defecto) quedan en tipos_cambio_revision hasta que el administrador los confirme.
--   * Un valor cargado a mano manda: la lectura del BCB no lo pisa, solo anota su valor al lado.
--   * Bitácora de cada cambio (quién, cuándo, valor anterior y nuevo, motivo) y registro de
--     cada lectura (bien o mal).
--   * El tipo de cambio es dato público: lo leen todos los usuarios del panel (también comercial).
-- Lo ya congelado (cotizaciones emitidas, condiciones de pedido, fletes en Bs) no cambia.
-- Reversión: supabase/revertir/20270321000100_tipo_cambio_bcb.sql
-- =============================================================================
set search_path = public, extensions;

-- ---------------------------------------------------------------------------
-- 1. Origen de cada valor.
-- ---------------------------------------------------------------------------
alter table public.tipos_cambio
  add column fuente     text not null default 'manual' check (fuente in ('manual', 'bcb')),
  add column fecha_corte date,
  add column valor_bcb  numeric(8, 4) check (valor_bcb is null or valor_bcb between 1 and 50),
  add column motivo     text;
comment on column public.tipos_cambio.fuente is 'manual = cargado por el administrador (manda); bcb = leído de la web del BCB.';
comment on column public.tipos_cambio.fecha_corte is 'Día de las operaciones que el BCB usó para calcular el valor (la fecha de la fila es la de vigencia).';
comment on column public.tipos_cambio.valor_bcb is 'Lo que publicó el BCB para ese día, aunque mande un valor manual.';
comment on column public.tipos_cambio.motivo is 'Por qué se cargó o corrigió a mano.';

-- Lectura para todo el personal del panel (antes solo quien ve costos).
drop policy tipos_cambio_leer on public.tipos_cambio;
create policy tipos_cambio_leer on public.tipos_cambio for select to authenticated using (public.es_personal());

-- ---------------------------------------------------------------------------
-- 2. Valores que esperan revisión (variación fuera de lo normal).
-- ---------------------------------------------------------------------------
create table public.tipos_cambio_revision (
  fecha        date primary key,
  bs_por_usd   numeric(8, 4) not null check (bs_por_usd between 1 and 50),
  fecha_corte  date,
  anterior     numeric(8, 4),
  variacion_pct numeric(7, 2),
  detectado_en timestamptz not null default now()
);
comment on table public.tipos_cambio_revision is
  'Valores del BCB que cambian más que el límite contra el día anterior: no se usan hasta que el administrador los confirme.';
alter table public.tipos_cambio_revision enable row level security;
create policy tipos_cambio_revision_leer on public.tipos_cambio_revision for select to authenticated using (public.es_personal());
revoke all on public.tipos_cambio_revision from anon;
revoke insert, update, delete on public.tipos_cambio_revision from authenticated;

-- ---------------------------------------------------------------------------
-- 3. Bitácora de cambios.
-- ---------------------------------------------------------------------------
create table public.tipos_cambio_bitacora (
  id             bigint generated always as identity primary key,
  fecha          date not null,
  accion         text not null check (accion in ('alta', 'cambio', 'baja')),
  valor_anterior numeric(8, 4),
  valor_nuevo    numeric(8, 4),
  fuente         text,
  motivo         text,
  usuario_id     uuid,
  registrado_en  timestamptz not null default now()
);
create index tipos_cambio_bitacora_fecha on public.tipos_cambio_bitacora (fecha, registrado_en desc);
alter table public.tipos_cambio_bitacora enable row level security;
create policy tipos_cambio_bitacora_leer on public.tipos_cambio_bitacora for select to authenticated using (public.es_personal());
revoke all on public.tipos_cambio_bitacora from anon;
revoke insert, update, delete on public.tipos_cambio_bitacora from authenticated;

create or replace function public.tipos_cambio_anotar()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    insert into public.tipos_cambio_bitacora (fecha, accion, valor_nuevo, fuente, motivo, usuario_id)
    values (new.fecha, 'alta', new.bs_por_usd, new.fuente, new.motivo, auth.uid());
  elsif tg_op = 'UPDATE' then
    if new.bs_por_usd is distinct from old.bs_por_usd or new.fuente is distinct from old.fuente then
      insert into public.tipos_cambio_bitacora (fecha, accion, valor_anterior, valor_nuevo, fuente, motivo, usuario_id)
      values (new.fecha, 'cambio', old.bs_por_usd, new.bs_por_usd, new.fuente, new.motivo, auth.uid());
    end if;
  else
    insert into public.tipos_cambio_bitacora (fecha, accion, valor_anterior, fuente, usuario_id)
    values (old.fecha, 'baja', old.bs_por_usd, old.fuente, auth.uid());
  end if;
  return null;
end $$;
create trigger tipos_cambio_anotar after insert or update or delete on public.tipos_cambio
  for each row execute function public.tipos_cambio_anotar();

-- El valor que ya existía queda en la bitácora como punto de partida.
insert into public.tipos_cambio_bitacora (fecha, accion, valor_nuevo, fuente, motivo, usuario_id, registrado_en)
select fecha, 'alta', bs_por_usd, fuente, 'Valor existente antes del módulo de tipo de cambio', actualizado_por, actualizado_en
  from public.tipos_cambio;

-- ---------------------------------------------------------------------------
-- 4. Registro de lecturas de la web del BCB.
-- ---------------------------------------------------------------------------
create table public.tipos_cambio_lecturas (
  id             bigint generated always as identity primary key,
  leido_en       timestamptz not null default now(),
  ok             boolean not null,
  valor          numeric(8, 4),
  fecha_vigencia date,
  fecha_corte    date,
  dias_nuevos    integer not null default 0,
  dias_revision  integer not null default 0,
  mensaje        text
);
create index tipos_cambio_lecturas_leido on public.tipos_cambio_lecturas (leido_en desc);
alter table public.tipos_cambio_lecturas enable row level security;
create policy tipos_cambio_lecturas_leer on public.tipos_cambio_lecturas for select to authenticated using (public.es_personal());
revoke all on public.tipos_cambio_lecturas from anon;
revoke insert, update, delete on public.tipos_cambio_lecturas from authenticated;

-- Límite de variación diaria que pide revisión (decisión 4: 3 %).
insert into public.configuracion (clave, valor, actualizado_en)
values ('tipo_cambio_variacion_max_pct', to_jsonb(3), now())
on conflict (clave) do nothing;

-- ---------------------------------------------------------------------------
-- 5. Carga manual con motivo (solo el administrador).
-- ---------------------------------------------------------------------------
create or replace function public.fijar_tipo_cambio_dia(p_fecha date, p_valor numeric, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not public.es_administrador() then
    raise exception 'Solo el administrador cambia el tipo de cambio.' using errcode = '42501';
  end if;
  if p_fecha is null or p_fecha > (now() at time zone 'America/La_Paz')::date + 1 or p_fecha < date '2020-01-01' then
    raise exception 'Elija una fecha válida (hasta mañana).' using errcode = '23514';
  end if;
  if p_valor is null or p_valor < 1 or p_valor > 50 then
    raise exception 'El tipo de cambio debe estar entre 1 y 50 bolivianos por dólar.' using errcode = '23514';
  end if;
  if length(trim(coalesce(p_motivo, ''))) < 3 then
    raise exception 'Anote el motivo de la carga o corrección.' using errcode = '23514';
  end if;
  insert into public.tipos_cambio (fecha, bs_por_usd, actualizado_en, actualizado_por, fuente, motivo)
  values (p_fecha, round(p_valor, 4), now(), auth.uid(), 'manual', trim(p_motivo))
  on conflict (fecha) do update
     set bs_por_usd = excluded.bs_por_usd, actualizado_en = now(), actualizado_por = auth.uid(),
         fuente = 'manual', motivo = excluded.motivo;
  delete from public.tipos_cambio_revision where fecha = p_fecha;
  -- La clave antigua queda con el valor de hoy, por compatibilidad.
  insert into public.configuracion (clave, valor, actualizado_en)
  values ('tipo_cambio_usd', to_jsonb(public.tipo_cambio_del_dia(null)), now())
  on conflict (clave) do update set valor = excluded.valor, actualizado_en = now();
end $$;

-- La pantalla anterior (Reportes → Costos) no pide motivo: se anota uno fijo hasta T2.
create or replace function public.fijar_tipo_cambio_dia(p_fecha date, p_valor numeric)
returns void language plpgsql security definer
set search_path = public as $$
begin
  perform public.fijar_tipo_cambio_dia(p_fecha, p_valor, 'Carga manual desde Reportes → Costos');
end $$;

/** El administrador acepta un valor del BCB que quedó en revisión. */
create or replace function public.confirmar_tipo_cambio_revision(p_fecha date)
returns void language plpgsql security definer
set search_path = public as $$
declare
  r public.tipos_cambio_revision;
begin
  if not public.es_administrador() then
    raise exception 'Solo el administrador confirma el tipo de cambio.' using errcode = '42501';
  end if;
  select * into r from public.tipos_cambio_revision where fecha = p_fecha;
  if r.fecha is null then raise exception 'Ese día no tiene un valor en revisión.'; end if;
  insert into public.tipos_cambio (fecha, bs_por_usd, actualizado_en, actualizado_por, fuente, fecha_corte, valor_bcb, motivo)
  values (r.fecha, r.bs_por_usd, now(), auth.uid(), 'bcb', r.fecha_corte, r.bs_por_usd,
          format('Variación de %s %% confirmada por el administrador', r.variacion_pct))
  on conflict (fecha) do update
     set bs_por_usd = excluded.bs_por_usd, actualizado_en = now(), actualizado_por = auth.uid(),
         fuente = 'bcb', fecha_corte = excluded.fecha_corte, valor_bcb = excluded.valor_bcb, motivo = excluded.motivo;
  delete from public.tipos_cambio_revision where fecha = p_fecha;
end $$;

revoke all on function public.fijar_tipo_cambio_dia(date, numeric, text), public.confirmar_tipo_cambio_revision(date) from public, anon;
grant execute on function public.fijar_tipo_cambio_dia(date, numeric, text), public.confirmar_tipo_cambio_revision(date) to authenticated;

-- ---------------------------------------------------------------------------
-- 6. Lo que guarda la lectura automática (solo la función de Supabase, con clave de servicio).
--    p_dias: [{"fecha":"2026-12-04","valor":12.07}, ...] (vigencias); p_corte: fecha de corte
--    del valor más reciente. Devuelve {nuevos, actualizados, revision, manuales_distintos}.
-- ---------------------------------------------------------------------------
create or replace function public.registrar_tipo_cambio_bcb(p_dias jsonb, p_vigencia date, p_corte date, p_valor numeric)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  v_hoy      date := (now() at time zone 'America/La_Paz')::date;
  v_limite   numeric := coalesce((select (valor #>> '{}')::numeric from public.configuracion where clave = 'tipo_cambio_variacion_max_pct'), 3);
  d          record;
  v_actual   public.tipos_cambio;
  v_anterior numeric;
  v_var      numeric;
  v_nuevos   int := 0;
  v_cambios  int := 0;
  v_revision int := 0;
  v_manual   int := 0;
  v_previo   numeric;   -- valor del día anterior en la misma lista del BCB
begin
  if jsonb_typeof(p_dias) is distinct from 'array' then raise exception 'p_dias debe ser una lista.'; end if;
  for d in
    select (e ->> 'fecha')::date as fecha, round((e ->> 'valor')::numeric, 4) as valor
      from jsonb_array_elements(p_dias) e
     order by 1
  loop
    -- Controles: rango y fecha (nada más allá de mañana ni antes del régimen flexible).
    continue when d.fecha is null or d.valor is null or d.valor < 1 or d.valor > 50
               or d.fecha > v_hoy + 1 or d.fecha < date '2026-06-27';
    v_anterior := v_previo;
    v_previo := d.valor;
    select * into v_actual from public.tipos_cambio where fecha = d.fecha;
    if v_actual.fecha is not null then
      if v_actual.fuente = 'manual' then
        -- El valor manual manda: solo se anota lo que dijo el BCB.
        if v_actual.valor_bcb is distinct from d.valor then
          update public.tipos_cambio set valor_bcb = d.valor where fecha = d.fecha;
        end if;
        if v_actual.bs_por_usd <> d.valor then v_manual := v_manual + 1; end if;
      elsif v_actual.bs_por_usd <> d.valor then
        update public.tipos_cambio
           set bs_por_usd = d.valor, valor_bcb = d.valor, actualizado_en = now(), actualizado_por = null,
               motivo = 'El BCB corrigió su publicación',
               fecha_corte = case when d.fecha = p_vigencia then p_corte else fecha_corte end
         where fecha = d.fecha;
        v_cambios := v_cambios + 1;
      end if;
      continue;
    end if;
    -- Día nuevo: ¿cambia demasiado contra el día anterior? Se compara con la serie del propio
    -- BCB (así un día retenido no arrastra a los siguientes); si no la trae, con el último valor guardado.
    if v_anterior is null then
      select t.bs_por_usd into v_anterior from public.tipos_cambio t where t.fecha < d.fecha order by t.fecha desc limit 1;
    end if;
    v_var := case when v_anterior is null then 0 else round(abs(d.valor / v_anterior - 1) * 100, 2) end;
    if v_var > v_limite then
      insert into public.tipos_cambio_revision (fecha, bs_por_usd, fecha_corte, anterior, variacion_pct)
      values (d.fecha, d.valor, case when d.fecha = p_vigencia then p_corte end, v_anterior, v_var)
      on conflict (fecha) do update set bs_por_usd = excluded.bs_por_usd, anterior = excluded.anterior,
             variacion_pct = excluded.variacion_pct, detectado_en = now();
      v_revision := v_revision + 1;
    else
      insert into public.tipos_cambio (fecha, bs_por_usd, actualizado_en, actualizado_por, fuente, fecha_corte, valor_bcb, motivo)
      values (d.fecha, d.valor, now(), null, 'bcb', case when d.fecha = p_vigencia then p_corte end, d.valor, null);
      delete from public.tipos_cambio_revision where fecha = d.fecha;
      v_nuevos := v_nuevos + 1;
    end if;
  end loop;

  insert into public.configuracion (clave, valor, actualizado_en)
  values ('tipo_cambio_usd', to_jsonb(public.tipo_cambio_del_dia(null)), now())
  on conflict (clave) do update set valor = excluded.valor, actualizado_en = now();

  insert into public.tipos_cambio_lecturas (ok, valor, fecha_vigencia, fecha_corte, dias_nuevos, dias_revision, mensaje)
  values (true, p_valor, p_vigencia, p_corte, v_nuevos, v_revision,
          nullif(concat_ws(' · ',
            case when v_cambios > 0 then v_cambios || ' día(s) corregidos por el BCB' end,
            case when v_manual > 0 then v_manual || ' día(s) manuales distintos del BCB' end), ''));

  return jsonb_build_object('nuevos', v_nuevos, 'actualizados', v_cambios, 'revision', v_revision, 'manuales_distintos', v_manual);
end $$;

/** Una lectura que falló (la web no respondió o cambió de formato). */
create or replace function public.registrar_lectura_tc_fallida(p_mensaje text)
returns void language sql security definer
set search_path = public as $$
  insert into public.tipos_cambio_lecturas (ok, mensaje) values (false, left(coalesce(p_mensaje, 'Error desconocido'), 500));
$$;

revoke all on function public.registrar_tipo_cambio_bcb(jsonb, date, date, numeric), public.registrar_lectura_tc_fallida(text)
  from public, anon, authenticated;
grant execute on function public.registrar_tipo_cambio_bcb(jsonb, date, date, numeric), public.registrar_lectura_tc_fallida(text)
  to service_role;

-- ---------------------------------------------------------------------------
-- 7. Estado del tipo de cambio para el panel (aviso si no se actualizó).
-- ---------------------------------------------------------------------------
create or replace function public.estado_tipo_cambio()
returns jsonb language sql stable security definer
set search_path = public as $$
  with hoy as (select (now() at time zone 'America/La_Paz') as ahora,
                      (now() at time zone 'America/La_Paz')::date as dia)
  select jsonb_build_object(
    'hoy', (select dia from hoy),
    'valor_hoy', public.tipo_cambio_del_dia(null),
    'tiene_hoy', exists (select 1 from public.tipos_cambio t, hoy where t.fecha = hoy.dia),
    'fuente_hoy', (select t.fuente from public.tipos_cambio t, hoy where t.fecha <= hoy.dia order by t.fecha desc limit 1),
    'fecha_valor', (select t.fecha from public.tipos_cambio t, hoy where t.fecha <= hoy.dia order by t.fecha desc limit 1),
    'manana', (select t.bs_por_usd from public.tipos_cambio t, hoy where t.fecha = hoy.dia + 1),
    'en_revision', (select count(*) from public.tipos_cambio_revision),
    'ultima_lectura', (select jsonb_build_object('leido_en', l.leido_en, 'ok', l.ok, 'mensaje', l.mensaje)
                         from public.tipos_cambio_lecturas l order by l.leido_en desc limit 1),
    'ultima_lectura_ok', (select max(l.leido_en) from public.tipos_cambio_lecturas l where l.ok),
    -- Desde las 09:00 de La Paz, sin valor del día: aviso.
    'alerta', (select extract(hour from hoy.ahora) >= 9
                      and not exists (select 1 from public.tipos_cambio t where t.fecha = hoy.dia) from hoy)
  )
  where public.es_personal()
$$;
revoke all on function public.estado_tipo_cambio() from public, anon;
grant execute on function public.estado_tipo_cambio() to authenticated;

-- ---------------------------------------------------------------------------
-- 8. Lectura programada: 19:00, 22:00 y 07:00 de La Paz (23:00, 02:00 y 11:00 UTC).
-- ---------------------------------------------------------------------------
do $cron$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron')
     and exists (select 1 from pg_extension where extname = 'pg_net') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'tipo-cambio-bcb';
    perform cron.schedule(
      'tipo-cambio-bcb',
      '0 2,11,23 * * *',
      $job$
        select net.http_post(
          url := 'https://senprobwnznwtmhqcnry.supabase.co/functions/v1/tipo-cambio-bcb',
          headers := jsonb_build_object('Content-Type', 'application/json', 'x-clave-tarea',
                       (select decrypted_secret from vault.decrypted_secrets where name = 'tareas_clave')),
          body := '{}'::jsonb,
          timeout_milliseconds := 60000
        );
      $job$
    );
  end if;
end
$cron$;

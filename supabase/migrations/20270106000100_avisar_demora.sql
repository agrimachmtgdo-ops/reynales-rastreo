-- =============================================================================
-- App de choferes · Entrega A2: «Avisar demora»
-- (plan «Mejoras de la app de choferes» v2, aprobado por Ronald el 2026-11-29)
--
--  * avisar_demora(...): el chofer avisa por qué está detenido (bloqueo de ruta, control
--    de policía o aduana, falla del camión, clima o camino cerrado, otro motivo), con
--    ubicación, una nota y una foto opcional tomada con la cámara (la app manda el nombre
--    del archivo; el servidor lo guarda en la carpeta de la misión y devuelve la ruta). Funciona sin señal:
--    la app lo guarda y lo envía después con la hora del teléfono.
--  * El aviso pausa la alerta de «Detenido» del panel durante 2 horas, renovable UNA vez
--    en la misma parada. Si el camión se mueve más de 300 m, la pausa termina sola.
--    Nunca apaga las alertas de desvío, sin señal ni emergencia (se calculan aparte).
--  * Queda en el historial de la misión (eventos, tipo «incidencia») y en reportes.
--  * Las fotos de las demoras siguen el mismo plazo de conservación que las de la entrega
--    (retencion_fotos_meses, 12 meses): la función retencion-fotos las borra cada mes.
--
-- No borra ni cambia datos existentes. Reversión: supabase/revertir/20270106000100_avisar_demora.sql
-- =============================================================================
set search_path = public, extensions;

alter table public.asignaciones
  add column demora_motivo   text check (demora_motivo is null or demora_motivo in ('bloqueo', 'control', 'falla', 'clima', 'otro')),
  add column demora_desde    timestamptz,
  add column demora_hasta    timestamptz,
  add column demora_renovada boolean not null default false;
comment on column public.asignaciones.demora_motivo is 'Motivo del último aviso de demora del chofer.';
comment on column public.asignaciones.demora_desde is 'Cuándo empezó la pausa de la alerta de detención (primer aviso de la parada).';
comment on column public.asignaciones.demora_hasta is 'Hasta cuándo el aviso de demora pausa la alerta de «Detenido» (2 h, renovable una vez).';
comment on column public.asignaciones.demora_renovada is 'La pausa de esta parada ya se renovó una vez.';

-- ---------------------------------------------------------------------------
-- Aviso del chofer
-- ---------------------------------------------------------------------------
create or replace function public.avisar_demora(
  p_asignacion uuid,
  p_motivo text,
  p_nota text default null,
  p_lat double precision default null,
  p_lon double precision default null,
  p_foto text default null,
  p_hora_dispositivo timestamptz default null
) returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  inv public.invitaciones_chofer;
  a public.asignaciones;
  v_hora timestamptz := least(coalesce(p_hora_dispositivo, now()), now());
  v_nota text := left(nullif(btrim(p_nota), ''), 300);
  v_foto text;
  con_ubicacion boolean := p_lat is not null and p_lon is not null
                           and p_lat between -90 and 90 and p_lon between -180 and 180;
  misma_parada boolean;
  v_pausa text;
  v_hasta timestamptz;
begin
  inv := public.invitacion_de_sesion(p_asignacion);
  if inv.id is null then
    raise exception 'Sin acceso a este viaje' using errcode = '42501';
  end if;
  if p_motivo is null or p_motivo not in ('bloqueo', 'control', 'falla', 'clima', 'otro') then
    raise exception 'Motivo de demora no válido';
  end if;

  select * into a from public.asignaciones where id = p_asignacion for update;
  if a.etapa not in ('cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera') then
    raise exception 'Este viaje no está en camino.';
  end if;

  -- Un aviso guardado sin señal no puede llegar con una hora de hace días.
  v_hora := greatest(v_hora, now() - interval '2 days');

  -- La app manda solo el nombre del archivo; la carpeta es siempre la de esta misión.
  if p_foto ~ '^demora-[a-z0-9]{6,40}\.jpg$' then
    v_foto := a.mision_id::text || '/' || p_foto;
  end if;

  -- Si la app reintenta el mismo aviso, no se duplica.
  if exists (select 1 from public.eventos e
              where e.asignacion_id = p_asignacion and e.tipo = 'incidencia'
                and e.detalle ->> 'motivo' = 'demora_chofer' and e.detalle ->> 'causa' = p_motivo
                and e.ocurrido_en between v_hora - interval '2 minutes' and v_hora + interval '2 minutes') then
    return jsonb_build_object('ok', true, 'repetido', true, 'pausa', 'repetido', 'hasta', a.demora_hasta,
      'foto_ruta', (select e.foto_ruta from public.eventos e
                     where e.asignacion_id = p_asignacion and e.detalle ->> 'motivo' = 'demora_chofer'
                       and e.detalle ->> 'causa' = p_motivo and e.foto_ruta is not null
                       and e.ocurrido_en between v_hora - interval '2 minutes' and v_hora + interval '2 minutes'
                     order by e.ocurrido_en desc limit 1));
  end if;

  -- ¿Es la misma parada que el aviso anterior? (el camión no se movió más de 300 m desde entonces)
  misma_parada := a.demora_desde is not null
                  and (a.demora_hasta > now() and a.detenido_desde is null
                       or a.detenido_desde is not null and a.demora_desde >= a.detenido_desde);

  if v_hora + interval '2 hours' <= now() then
    v_pausa := 'tarde';           -- llegó tarde (sin señal): queda en el historial, no pausa nada
  elsif not misma_parada then
    v_pausa := 'pausa';
    v_hasta := v_hora + interval '2 hours';
    update public.asignaciones
       set demora_motivo = p_motivo, demora_desde = v_hora, demora_hasta = v_hasta, demora_renovada = false
     where id = p_asignacion;
  elsif not a.demora_renovada then
    v_pausa := 'renovada';
    v_hasta := greatest(a.demora_hasta, v_hora + interval '2 hours');
    update public.asignaciones
       set demora_motivo = p_motivo, demora_hasta = v_hasta, demora_renovada = true
     where id = p_asignacion;
  else
    v_pausa := 'limite';          -- ya se renovó una vez: despacho vuelve a ver la alerta
    v_hasta := a.demora_hasta;
    update public.asignaciones set demora_motivo = p_motivo where id = p_asignacion;
  end if;

  insert into public.eventos (asignacion_id, tipo, origen, ocurrido_en, hora_dispositivo, foto_ruta, detalle, registrado_por)
  values (p_asignacion, 'incidencia', 'chofer', v_hora, p_hora_dispositivo, v_foto,
          jsonb_build_object('motivo', 'demora_chofer', 'causa', p_motivo, 'pausa', v_pausa)
            || case when v_hasta is not null then jsonb_build_object('pausa_hasta', v_hasta) else '{}'::jsonb end
            || case when v_nota is not null then jsonb_build_object('nota', v_nota) else '{}'::jsonb end
            || case when con_ubicacion then jsonb_build_object('lat', p_lat, 'lon', p_lon) else '{}'::jsonb end,
          auth.uid());

  return jsonb_build_object('ok', true, 'pausa', v_pausa, 'hasta', v_hasta, 'foto_ruta', v_foto);
end $$;

-- ---------------------------------------------------------------------------
-- Alerta de «detención larga» del servidor (evento en el historial): igual que antes,
-- salvo que no se genera mientras la pausa del aviso de demora siga vigente en esa parada.
-- Las alertas de desvío no cambian.
-- ---------------------------------------------------------------------------
create or replace function public.trg_alerta_desvio()
returns trigger language plpgsql security definer
set search_path = public, extensions as $$
declare
  a record;
  v_inicio timestamptz;
  v_res jsonb;
  v_prev record;
  v_res_prev jsonb;
  v_lejos timestamptz;
  v_parado timestamptz;
begin
  if new.simulada or coalesce(new.precision_m, 0) > 2000 then return null; end if;
  select x.id, x.etapa, x.desvio_desde, x.demora_desde, x.demora_hasta into a from public.asignaciones x where x.id = new.asignacion_id;
  if a.id is null or a.etapa not in ('en_ruta', 'en_frontera', 'cruzo_frontera') then return null; end if;
  -- Solo la ubicación más reciente (las que llegan tarde por falta de señal no avisan).
  if exists (select 1 from public.posiciones p
              where p.asignacion_id = new.asignacion_id and not p.simulada and p.capturado_en > new.capturado_en) then
    return null;
  end if;
  v_inicio := coalesce(public.inicio_viaje(a.id), '-infinity');
  if new.capturado_en < v_inicio then return null; end if;

  -- Desvío del corredor.
  v_res := public.fuera_de_corredor(a.id, new.punto);
  if v_res is not null and not (v_res ->> 'fuera')::boolean and a.desvio_desde is not null then
    update public.asignaciones set desvio_desde = null where id = a.id;
    insert into public.eventos (asignacion_id, tipo, origen, ocurrido_en, detalle)
    values (a.id, 'nota', 'sistema', least(new.capturado_en, now()),
            jsonb_build_object('motivo', 'volvio_a_ruta', 'desde', a.desvio_desde));
  elsif v_res is not null and (v_res ->> 'fuera')::boolean and a.desvio_desde is null then
    select p.capturado_en, p.punto into v_prev
      from public.posiciones p
     where p.asignacion_id = a.id and not p.simulada and coalesce(p.precision_m, 0) <= 2000
       and p.capturado_en < new.capturado_en and p.capturado_en >= v_inicio
     order by p.capturado_en desc limit 1;
    if v_prev.capturado_en is not null then
      v_res_prev := public.fuera_de_corredor(a.id, v_prev.punto);
      if v_res_prev is not null and (v_res_prev ->> 'fuera')::boolean then
        update public.asignaciones set desvio_desde = v_prev.capturado_en where id = a.id;
        insert into public.eventos (asignacion_id, tipo, origen, ocurrido_en, detalle)
        values (a.id, 'incidencia', 'sistema', least(new.capturado_en, now()),
                jsonb_build_object('motivo', 'desvio_ruta', 'km', v_res -> 'km', 'base', v_res ->> 'base',
                                   'ruta', v_res ->> 'ruta', 'corredor_km', public.config_entero('desvio_corredor_m', 10000) / 1000.0));
      end if;
    end if;
  end if;

  -- Detención larga fuera de un lugar conocido (no en frontera).
  if a.etapa <> 'en_frontera'
     and not exists (select 1 from public.ubicaciones u where u.activo and st_dwithin(u.punto, new.punto, u.radio_m + 500)) then
    select max(p.capturado_en) into v_lejos
      from public.posiciones p
     where p.asignacion_id = a.id and not p.simulada and p.capturado_en < new.capturado_en
       and not st_dwithin(p.punto, new.punto, 300);
    select min(p.capturado_en) into v_parado
      from public.posiciones p
     where p.asignacion_id = a.id and not p.simulada
       and p.capturado_en > coalesce(v_lejos, '-infinity') and p.capturado_en >= v_inicio and p.capturado_en <= new.capturado_en;
    if v_parado is not null
       and new.capturado_en - v_parado >= make_interval(mins => public.config_entero('detencion_larga_min', 180))
       -- A2: el chofer avisó una demora en esta parada y la pausa sigue vigente (2 h, renovable una vez).
       and not (a.demora_hasta is not null and a.demora_hasta > new.capturado_en and a.demora_desde >= v_parado)
       and not exists (select 1 from public.eventos e
                        where e.asignacion_id = a.id and e.tipo = 'incidencia'
                          and e.detalle ->> 'motivo' = 'detencion_larga' and e.ocurrido_en >= v_parado) then
      insert into public.eventos (asignacion_id, tipo, origen, ocurrido_en, detalle)
      values (a.id, 'incidencia', 'sistema', least(new.capturado_en, now()),
              jsonb_build_object('motivo', 'detencion_larga', 'desde', v_parado,
                                 'minutos', round(extract(epoch from new.capturado_en - v_parado) / 60)));
    end if;
  end if;
  return null;
end $$;

-- ---------------------------------------------------------------------------
-- Foto de la demora: la app la sube después (cuando hay señal) y la confirma aquí.
-- ---------------------------------------------------------------------------
create policy documentos_archivo_subir_demora on storage.objects for insert to authenticated
  with check (bucket_id = 'documentos' and name like '%/demora-%'
              and public.chofer_puede_subir_entrega(public.mision_de_ruta(name)));

create or replace function public.foto_demora_subida(p_asignacion uuid, p_ruta text)
returns void language plpgsql security definer
set search_path = public, storage as $$
declare
  ev public.eventos;
begin
  select * into ev from public.eventos
   where asignacion_id = p_asignacion and foto_ruta = p_ruta and detalle ->> 'motivo' = 'demora_chofer'
   for update;
  if ev.id is null then raise exception 'Esa foto no es de esta demora.'; end if;
  if not ((ev.registrado_por = auth.uid() and auth.uid() is not null) or public.puede_editar()) then
    raise exception 'Sin acceso a este viaje' using errcode = '42501';
  end if;
  if not exists (select 1 from storage.objects where bucket_id = 'documentos' and name = p_ruta) then
    raise exception 'El archivo no se subió. Intente de nuevo.';
  end if;
  if (ev.detalle ->> 'foto_subida')::boolean then return; end if;
  update public.eventos set detalle = detalle || jsonb_build_object('foto_subida', true) where id = ev.id;
end $$;

-- ---------------------------------------------------------------------------
-- Plazo de conservación de las fotos de demora (mismo plazo que las de la entrega).
-- ---------------------------------------------------------------------------
create or replace function public.fotos_demora_vencidas(p_limite int default 200)
returns table (evento_id uuid, ruta text)
language sql stable security definer
set search_path = public as $$
  select e.id, e.foto_ruta
    from public.eventos e
   where e.foto_ruta is not null
     and e.detalle ->> 'motivo' = 'demora_chofer'
     and e.detalle ->> 'foto_borrada_en' is null
     and e.ocurrido_en < now() - make_interval(months => greatest(6,
           coalesce((select (valor #>> '{}')::int from public.configuracion where clave = 'retencion_fotos_meses'), 12)))
   order by e.ocurrido_en
   limit greatest(1, least(p_limite, 500))
$$;

create or replace function public.marcar_fotos_demora_borradas(p_eventos uuid[])
returns integer language sql security definer
set search_path = public as $$
  with x as (
    update public.eventos set detalle = detalle || jsonb_build_object('foto_borrada_en', now())
     where id = any (p_eventos) and detalle ->> 'motivo' = 'demora_chofer' and detalle ->> 'foto_borrada_en' is null
    returning 1
  ) select count(*)::int from x
$$;

-- ---------------------------------------------------------------------------
-- Permisos
-- ---------------------------------------------------------------------------
revoke execute on function public.avisar_demora(uuid, text, text, double precision, double precision, text, timestamptz),
  public.foto_demora_subida(uuid, text), public.fotos_demora_vencidas(int), public.marcar_fotos_demora_borradas(uuid[])
  from public, anon;
grant execute on function public.avisar_demora(uuid, text, text, double precision, double precision, text, timestamptz),
  public.foto_demora_subida(uuid, text) to authenticated;
revoke execute on function public.fotos_demora_vencidas(int), public.marcar_fotos_demora_borradas(uuid[]) from authenticated;
grant execute on function public.fotos_demora_vencidas(int), public.marcar_fotos_demora_borradas(uuid[]) to service_role;

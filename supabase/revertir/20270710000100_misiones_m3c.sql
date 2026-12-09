-- Reversión de 20270710000100_misiones_m3c.sql: quita los bloqueos de ruta.
-- Borra los bloqueos registrados y su historial por camión (las notas en eventos quedan).
set search_path = public, extensions;

drop function if exists public.alarmas_fuentes(boolean);
alter function public.alarmas_fuentes_base(boolean) rename to alarmas_fuentes;
revoke all on function public.alarmas_fuentes(boolean) from public, anon, authenticated;
delete from public.alarma_eventos where alarma_id in (select id from public.alarmas where tipo in ('bloqueo_reportado', 'bloqueo_largo'));
delete from public.alarmas where tipo in ('bloqueo_reportado', 'bloqueo_largo');
delete from public.alarma_tipos where tipo in ('bloqueo_reportado', 'bloqueo_largo');

create or replace function public.revisar_sin_contacto()
returns integer language plpgsql security definer
set search_path = public, extensions as $$
declare
  v_min integer := public.config_entero('sin_contacto_alerta_min', 240);
  n integer;
begin
  with candidatos as (
    select a.id, greatest(a.ultima_senal, a.tel_estado_en) as contacto
      from public.asignaciones a
     where a.etapa in ('cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera')
       and greatest(a.ultima_senal, a.tel_estado_en) is not null
       and greatest(a.ultima_senal, a.tel_estado_en) < now() - make_interval(mins => v_min)
  ), nuevos as (
    insert into public.eventos (asignacion_id, tipo, origen, ocurrido_en, detalle)
    select c.id, 'incidencia', 'sistema', now(),
           jsonb_build_object('motivo', 'sin_contacto', 'desde', c.contacto,
                              'minutos', round(extract(epoch from now() - c.contacto) / 60))
      from candidatos c
     where not exists (select 1 from public.eventos e
                        where e.asignacion_id = c.id and e.tipo = 'incidencia'
                          and e.detalle ->> 'motivo' = 'sin_contacto' and e.ocurrido_en >= c.contacto)
    returning 1
  )
  select count(*) into n from nuevos;
  return n;
end $$;
revoke all on function public.revisar_sin_contacto() from public, anon, authenticated;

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

drop trigger if exists asignaciones_bloqueo_fin_viaje on public.asignaciones;
drop function if exists public.trg_bloqueo_fin_viaje();
drop function if exists public.cerrar_bloqueo(uuid, timestamptz, text);
drop function if exists public.bloqueo_quitar_camion(uuid, uuid, text);
drop function if exists public.bloqueo_liberar(uuid, timestamptz, uuid, text);
drop function if exists public.registrar_bloqueo(jsonb);
drop function if exists public.bloqueo_agregar_camiones(uuid, uuid[], timestamptz);
drop function if exists public.camiones_cerca_bloqueo(double precision, double precision, numeric);
drop function if exists public.horas_bloqueo(uuid);
alter table public.asignaciones drop column if exists bloqueo_id;
drop table if exists public.bloqueo_camiones;
drop table if exists public.bloqueos;
delete from public.configuracion where clave in ('bloqueo_radio_km', 'bloqueo_aviso_gerencia_h');

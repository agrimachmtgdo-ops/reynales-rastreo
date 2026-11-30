-- Reversión de 20270106000100_avisar_demora.sql (app de choferes A2: «Avisar demora»).
-- La app 0.2.x guarda el aviso y lo reintenta; el historial de avisos (eventos) se conserva.
-- Las fotos de demora ya subidas quedan en el almacenamiento (bórrelas antes si hace falta).
set search_path = public, extensions;

-- Alerta de detención larga: vuelve la versión de 20270101000100_alerta_desvio.sql.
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
  select x.id, x.etapa, x.desvio_desde into a from public.asignaciones x where x.id = new.asignacion_id;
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

drop policy if exists documentos_archivo_subir_demora on storage.objects;
drop function if exists public.avisar_demora(uuid, text, text, double precision, double precision, text, timestamptz);
drop function if exists public.foto_demora_subida(uuid, text);
drop function if exists public.fotos_demora_vencidas(int);
drop function if exists public.marcar_fotos_demora_borradas(uuid[]);
alter table public.asignaciones
  drop column if exists demora_motivo,
  drop column if exists demora_desde,
  drop column if exists demora_hasta,
  drop column if exists demora_renovada;

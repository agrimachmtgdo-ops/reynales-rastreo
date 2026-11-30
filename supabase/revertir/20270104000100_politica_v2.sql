-- Reversión de 20270104000100_politica_v2.sql (app de choferes A0: política de rastreo v2).
-- Se detiene si la v2 (u otra versión nueva) ya fue publicada o aceptada: en ese caso los
-- consentimientos la citan y no debe borrarse. Solo quita el borrador sin publicar.
set search_path = public, extensions;

do $$
begin
  if exists (select 1 from public.politicas_rastreo where version <> '2026-11-v1' and publicada_en is not null) then
    raise exception 'Hay una política nueva publicada: no se revierte (los consentimientos la citan).';
  end if;
end $$;

do $cron$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'retencion-fotos-mensual';
  end if;
end
$cron$;

drop trigger if exists politicas_proteger on public.politicas_rastreo;
drop function if exists public.trg_proteger_politica();
drop function if exists public.guardar_politica_borrador(text, text, text[]);
drop function if exists public.publicar_politica(text);
drop function if exists public.politicas_panel();
drop function if exists public.fotos_entrega_vencidas(int);
drop function if exists public.marcar_fotos_borradas(uuid[]);

delete from public.politicas_rastreo where publicada_en is null and not vigente
  and not exists (select 1 from public.consentimientos c where c.version_politica = politicas_rastreo.version);
delete from public.configuracion where clave = 'retencion_fotos_meses';

-- resumen_viaje tal como quedó en 20261204000100_transbordo.sql.
create or replace function public.resumen_viaje(p_asignacion uuid)
returns jsonb language sql stable security definer
set search_path = public as $$
  select jsonb_build_object(
    'asignacion_id', a.id,
    'mision_codigo', m.codigo,
    'etapa', a.etapa,
    'tramo', a.tramo,
    'transbordo', sig.id is not null,
    'origen', case when a.tramo > 1 then coalesce(ti.lugar_inicio, 'Punto de transbordo') else o.nombre end,
    'destino', case when sig.id is not null
                    then 'Transbordo: ' || coalesce(sig.lugar_inicio, 'lugar indicado por despacho')
                    else d.nombre || coalesce(' (' || d.ciudad || ')', '') end,
    'destino_pais', case when sig.id is not null then 'BO' else d.pais end,
    'placa', v.placa,
    'conductor', c.nombre,
    'telefono_coordinador', m.telefono_coordinador,
    'requiere_consentimiento', not public.tiene_consentimiento(a.conductor_id),
    'politica', (select jsonb_build_object('version', p.version, 'texto', p.texto) from public.politica_vigente() p)
  )
  from public.asignaciones a
  join public.misiones m on m.id = a.mision_id
  join public.ubicaciones o on o.id = m.origen_id
  join public.ubicaciones d on d.id = m.destino_id
  join public.vehiculos v on v.id = a.vehiculo_id
  join public.conductores c on c.id = a.conductor_id
  left join public.tramos ti on ti.mision_id = m.id and ti.numero = a.tramo
  left join public.tramos sig on sig.mision_id = m.id and sig.numero = a.tramo + 1
  where a.id = p_asignacion
$$;

alter table public.pruebas_entrega drop column if exists fotos_borradas_en;
alter table public.politicas_rastreo
  drop column if exists resumen,
  drop column if exists publicada_en,
  drop column if exists publicada_por;

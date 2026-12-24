-- Vuelve atrás la migración 20280527000100. No borra información: con conteos registrados se detiene.
do $$ begin
  if exists (select 1 from public.conteos_corte) then raise exception 'Hay conteos físicos registrados: guarde una copia antes de revertir.'; end if;
end $$;
drop function public.confiabilidad_planta();
drop function public.conteo_corte_ver(uuid);
drop function public.conteo_corte_terminar(uuid, text);
drop function public.conteo_corte_anotar(uuid, jsonb);
drop function public.conteo_corte_abrir(timestamptz, text);
create or replace function public.controles_fisicos_silo(p_silo uuid)
 returns table(momento timestamp with time zone, tipo text, fisico_kg numeric)
 language sql stable security definer set search_path to 'public', 'pg_temp'
as $function$
  select k.hasta, 'cierre', 0::numeric from public.cierres_lote_silo k where k.silo_id = p_silo and k.anulado_en is null
  union all
  select c.contado_en, 'conteo', c.kg_contado from public.conteos_silo c
   where c.silo_id = p_silo and c.estado in ('ok', 'aprobado')
     and not exists (select 1 from public.cierres_lote_silo k where k.conteo_silo_id = c.id and k.anulado_en is null)
$function$;
drop function public.saldo_libros_al(uuid, uuid, timestamptz);
drop table public.conteos_corte_partidas;
drop table public.conteos_corte;

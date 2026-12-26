-- Deshace la migración 20280730000100. No toca conteos, existencias ni ajustes hechos.
drop trigger ajuste_con_respaldo on public.conteos_silo;
drop trigger ajuste_con_respaldo on public.ajustes_lote_solicitudes;
drop function public.trg_ajuste_con_respaldo();
create or replace function public.limite_ajuste_lote(p_kg_producidos numeric)
returns numeric language sql immutable set search_path to 'public' as $$
  select least(1000, round(0.02 * coalesce(p_kg_producidos, 0), 1))
$$;
delete from public.controles_produccion_historial where clave = 'ajuste_con_respaldo';
delete from public.controles_produccion where clave = 'ajuste_con_respaldo';
drop function public.conteo_corte_registros(uuid);
drop function public.conteo_corte__posteriores(timestamptz);

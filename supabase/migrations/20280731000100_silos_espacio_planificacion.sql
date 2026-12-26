-- Espacio en los silos de harina para la planificación (Gerencia, 25/12/2026, punto 5).
-- Suma lo que cabe y lo que ya está de más, para avisar cuando la producción programada no entra. Es una consulta: no reparte
-- harina, no cambia capacidades ni saldos y no bloquea nada.
-- Reversión: supabase/revertir/20280731000100_silos_espacio_planificacion.sql

-- Capacidad físicamente comprobada: la mediana de sus ensayos vigentes, con tres o más. Con menos, todavía no está comprobada.
-- Es la misma cuenta que muestra la pantalla de Capacidad medida.
create function public.capacidad_comprobada_silo(p_silo uuid) returns numeric
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select case when count(*) >= 3 then round((percentile_cont(0.5) within group (order by round(e.volumen_util_m3 * e.densidad_kg_m3)))::numeric) end
    from public.silos_ensayos e where e.silo_id = p_silo and e.anulado_en is null
$$;

-- Total de la línea, nunca silo por silo. El espacio se calcula con la capacidad comprobada y, si falta, con la nominal.
-- Con un conteo físico abierto, quien puede contar no recibe cifras.
create function public.espacio_silos_harina() returns jsonb
language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare v jsonb; v_conteo timestamptz;
begin
  if not public.ve_balance_planta() then raise exception 'El espacio en silos lo consultan producción, gerencia y el administrador.' using errcode = '42501'; end if;
  select k.corte into v_conteo from public.conteos_corte k where k.estado = 'abierto';
  if v_conteo is not null and public.opera_planta() then return jsonb_build_object('conteo_abierto', v_conteo, 'silos', 0); end if;
  with s as (
    select x.codigo, coalesce(public.capacidad_comprobada_silo(x.id), nullif(x.capacidad_kg, 0)) as cap, public.capacidad_comprobada_silo(x.id) is not null as medida, round(public.saldo_silo(x.id), 1) as saldo,
           exists (select 1 from public.controles_fisicos_silo(x.id) f where f.tipo = 'conteo')
             or exists (select 1 from public.cierres_lote_silo k where k.silo_id = x.id and k.anulado_en is null and k.comprobacion is not null) as contado
      from public.silos x where x.activo and public.es_silo_harina(x.id)
  )
  select jsonb_build_object('calculado_en', now(), 'conteo_abierto', v_conteo, 'silos', count(*), 'capacidad_kg', coalesce(sum(cap), 0), 'saldo_kg', coalesce(sum(saldo), 0),
           'libre_kg', coalesce(sum(greatest(cap - saldo, 0)), 0), 'exceso_kg', coalesce(sum(greatest(saldo - cap, 0)), 0),
           'sin_capacidad', coalesce(jsonb_agg(codigo order by codigo) filter (where cap is null), '[]'), 'capacidad_sin_medir', coalesce(jsonb_agg(codigo order by codigo) filter (where not medida), '[]'),
           'saldo_sin_medir', coalesce(jsonb_agg(codigo order by codigo) filter (where not contado), '[]')) into v from s;
  return v || jsonb_build_object('productos', (select coalesce(jsonb_agg(distinct p), '[]') from (
    select x.producto_id as p from public.silos x where x.activo and public.es_silo_harina(x.id) and x.producto_id is not null
    union select l.producto_id from public.lineas_planta l join public.silos x on x.linea_id = l.id where x.activo and public.es_silo_harina(x.id) and l.producto_id is not null) z));
end $$;
comment on function public.espacio_silos_harina() is 'Espacio libre y exceso de los silos de harina en total, para avisar en la planificación. Solo lectura.';

revoke all on function public.capacidad_comprobada_silo(uuid), public.espacio_silos_harina() from public, anon, authenticated;
grant execute on function public.espacio_silos_harina() to authenticated;

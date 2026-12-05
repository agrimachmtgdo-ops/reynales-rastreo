-- Reversión de 20270206000100_estiba_cierre.sql (P2: cierre y aprobación de la semana de estiba).
-- Quita estados, líneas congeladas, diferencias, historial y bloqueos; vuelve liquidacion_estiba y
-- pagar_estiba como en D2 (pago directo sin cerrar ni aprobar). Los pagos ya hechos se conservan.
-- Se detiene si hay semanas cerradas (para no perder lo congelado sin aviso).
set search_path = public, extensions;
do $$
begin
  if exists (select 1 from public.liquidaciones_estiba) then
    raise exception 'Hay semanas de estiba cerradas: bórrelas a propósito (delete from public.diferencias_estiba; delete from public.liquidaciones_estiba) antes de revertir.';
  end if;
end $$;

drop trigger if exists tarifas_estiba_vigencia_revisar on public.tarifas_estiba_vigencia;
drop trigger if exists trabajos_camion_estiba_revisar on public.trabajos_camion;
drop trigger if exists cargas_lote_estiba_revisar on public.cargas_lote;
drop trigger if exists asignaciones_estiba_revisar_borrado on public.asignaciones;
drop trigger if exists asignaciones_estiba_revisar on public.asignaciones;
drop trigger if exists ajustes_estiba_bloqueo on public.ajustes_estiba;
drop trigger if exists trabajos_camion_estiba_bloqueo on public.trabajos_camion;
drop trigger if exists asignaciones_estiba_bloqueo on public.asignaciones;
drop function if exists public.trg_estiba_revisar_tarifa();
drop function if exists public.trg_estiba_revisar();
drop function if exists public.trg_estiba_bloqueo_ajustes();
drop function if exists public.trg_estiba_bloqueo_trabajos();
drop function if exists public.trg_estiba_bloqueo_asignacion();
drop function if exists public.estiba_cerrada(date, uuid);
drop function if exists public.reabrir_estiba(date, uuid, text);
drop function if exists public.aprobar_estiba(date, uuid);
drop function if exists public.cerrar_estiba(date, uuid);

create or replace function public.liquidacion_estiba(p_semana date)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  v jsonb;
  v_ve boolean := public.puede_ver_costos();
begin
  if not (public.puede_cargar() or v_ve) then
    raise exception 'Sin permiso para ver la estiba.' using errcode = '42501';
  end if;
  if p_semana is null or extract(isodow from p_semana) <> 1 then raise exception 'La semana empieza el lunes.'; end if;
  v := public.calcular_estiba(p_semana);
  return jsonb_set(v, '{cuadrillas}', coalesce((
    select jsonb_agg(x order by x ->> 'nombre') from (
      select case when pg.id is null then c
                  else (case when v_ve then pg.detalle
                             else pg.detalle - 'monto' - 'ajustes' - 'total' - 'tarifas'
                                  || jsonb_build_object('detalle', (select coalesce(jsonb_agg(d - 'monto'), '[]'::jsonb)
                                                                      from jsonb_array_elements(pg.detalle -> 'detalle') d)) end)
                       || jsonb_build_object('pagada_en', pg.pagada_en,
                                             'pagada_por', (select nombre from public.usuarios where id = pg.pagada_por)) end as x
        from jsonb_array_elements(v -> 'cuadrillas') c
        left join public.pagos_estiba pg on pg.semana = p_semana and pg.cuadrilla_id = (c ->> 'cuadrilla_id')::uuid
      union all
      -- Pagadas cuyo cálculo en vivo ya no aparece (p. ej. camión cancelado después del pago).
      select (case when v_ve then pg.detalle else pg.detalle - 'monto' - 'ajustes' - 'total' - 'tarifas' end)
             || jsonb_build_object('pagada_en', pg.pagada_en, 'pagada_por', (select nombre from public.usuarios where id = pg.pagada_por))
        from public.pagos_estiba pg
       where pg.semana = p_semana
         and not exists (select 1 from jsonb_array_elements(v -> 'cuadrillas') c where (c ->> 'cuadrilla_id')::uuid = pg.cuadrilla_id)
    ) z), '[]'::jsonb));
end $$;

create or replace function public.pagar_estiba(p_semana date, p_cuadrilla uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v jsonb;
  c jsonb;
begin
  if not public.puede_ver_costos() then
    raise exception 'Solo administración, gerencia o logística marcan la estiba como pagada.' using errcode = '42501';
  end if;
  if p_semana is null or extract(isodow from p_semana) <> 1 then raise exception 'La semana empieza el lunes.'; end if;
  if p_semana + 7 > (now() at time zone 'America/La_Paz')::date then
    raise exception 'La semana todavía no terminó: se paga desde el lunes siguiente.';
  end if;
  perform 1 from public.cuadrillas where id = p_cuadrilla for update;
  if not found then raise exception 'No existe esa cuadrilla.'; end if;
  if public.estiba_pagada(p_semana, p_cuadrilla) then raise exception 'Esa semana ya está pagada.'; end if;
  v := public.calcular_estiba(p_semana);
  select x into c from jsonb_array_elements(v -> 'cuadrillas') x where (x ->> 'cuadrilla_id')::uuid = p_cuadrilla;
  if c is null then raise exception 'La cuadrilla no tiene camiones ni ajustes esa semana.'; end if;
  if (c ->> 'sin_tarifa')::boolean then
    raise exception 'Falta la tarifa de alguna presentación cargada: el administrador debe cargarla antes de pagar.';
  end if;
  insert into public.pagos_estiba (semana, cuadrilla_id, total_bs, detalle)
  values (p_semana, p_cuadrilla, (c ->> 'total')::numeric, c || jsonb_build_object('tarifas', v -> 'tarifas'));
end $$;

drop function if exists public.liquidacion_congelada_estiba(uuid);
drop function if exists public.diferencias_pendientes_estiba(uuid, date);
drop function if exists public.diferencia_linea_estiba(uuid);
drop function if exists public.monto_vivo_estiba(uuid, uuid);
drop function if exists public.puede_aprobar_estiba();
drop table if exists public.historial_liquidacion_estiba;
drop table if exists public.diferencias_estiba;
drop table if exists public.lineas_estiba;
drop table if exists public.liquidaciones_estiba;

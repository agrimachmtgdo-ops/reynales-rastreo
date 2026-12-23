-- Deshace F8 (costos, presupuesto y cobertura de sensores). Se niega si ya hay registros: son decisiones reales. No toca lotes, turnos ni compras.
do $$
begin
  if exists (select 1 from public.cos_cargos) or exists (select 1 from public.cos_presupuestos) or exists (select 1 from public.iot_devices where ambiente <> 'por_verificar') then
    raise exception 'Hay costos, presupuestos o dispositivos ya clasificados: vuelva a la versión anterior del panel sin revertir la base.';
  end if;
end $$;
do $$
begin
  execute replace(pg_get_functiondef('public.marcha_sensor_turno(uuid)'::regprocedure), ' and d.ambiente <> ''piloto''', '');
end $$;
drop trigger iot_parada_de_prueba on public.iot_paradas;
do $$
declare f record;
begin
  for f in select p.oid::regprocedure firma from pg_proc p where p.pronamespace = 'public'::regnamespace and (p.proname like 'cos\_%' or p.proname in ('iot_dispositivo_ambiente', 'iot__parada_de_prueba', 'turno_cobertura')) loop
    execute format('drop function %s', f.firma);
  end loop;
end $$;
drop table public.cos_repartos, public.cos_cargos, public.cos_presupuestos;
alter table public.iot_devices drop column ambiente;
alter table public.centros_costo drop column linea_id;

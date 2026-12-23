-- Deshace F8 (costos y presupuesto). Se niega si ya hay registros: son decisiones reales. No toca lotes, turnos ni compras.
do $$
begin
  if exists (select 1 from public.cos_cargos) or exists (select 1 from public.cos_presupuestos) then
    raise exception 'Hay costos o presupuestos: vuelva a la versión anterior del panel sin revertir la base.';
  end if;
end $$;
do $$
declare f record;
begin
  for f in select p.oid::regprocedure firma from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname like 'cos\_%' loop
    execute format('drop function %s', f.firma);
  end loop;
end $$;
drop table public.cos_repartos, public.cos_cargos, public.cos_presupuestos;
alter table public.centros_costo drop column linea_id;

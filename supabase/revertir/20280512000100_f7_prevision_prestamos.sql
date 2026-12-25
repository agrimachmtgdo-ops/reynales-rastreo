-- Deshace F7 (previsión, préstamos y cuadre). Se niega si ya hay registros: son decisiones reales. No toca movimientos ni saldos.
do $$
begin
  if exists (select 1 from public.tes_prestamos) or exists (select 1 from public.tes_compromisos) or exists (select 1 from public.tes_fechas) or exists (select 1 from public.tes_versiones)
     or exists (select 1 from public.tes_minimos) or exists (select 1 from public.tes_escenarios where ajustado_en is not null) or exists (select 1 from public.erp_movimientos_banco where traspaso_id is not null) then
    raise exception 'Hay préstamos, compromisos, previsiones o comisiones registrados: vuelva a la versión anterior del panel sin revertir la base.';
  end if;
end $$;
do $$
declare
  f record;
  v text;
begin
  for f in select p.oid, p.proname, pg_get_functiondef(p.oid) d from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname in ('erp__movimientos', 'fin__partidas', 'erp_traspaso_registrar', 'erp_traspaso_anular') loop
    v := case when f.proname in ('erp__movimientos', 'fin__partidas') then regexp_replace(f.d, '  union all -- F7\n.*? -- F7\n', '')
              else regexp_replace(f.d, '  -- F7: comisión\n.*?-- F7: fin\n', '') end;
    if v = f.d then raise exception 'No se encontró el cambio de F7 en %.', f.proname; end if;
    execute v;
  end loop;
end $$;
do $$
declare f record;
begin
  for f in select p.oid::regprocedure as firma from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname like 'tes\_%' and p.proname <> 'tes__version_fija' loop
    execute format('drop function %s', f.firma);
  end loop;
end $$;
alter table public.erp_movimientos_banco drop column traspaso_id;
drop table public.tes_versiones, public.tes_minimos, public.tes_fechas, public.tes_compromisos, public.tes_prestamo_movs, public.tes_prestamo_cuotas, public.tes_prestamo_planes, public.tes_prestamos, public.tes_escenarios;
drop function public.tes__version_fija();

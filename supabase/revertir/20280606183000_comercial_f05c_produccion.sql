do $cambio$
declare
  f regprocedure;
  anterior text;
  nuevo text;
  cuerpo text;
begin
  for f,anterior,nuevo in select * from (values
    ('public.cumplimiento_plan(date,date)'::regprocedure,$antes$lp.fecha, lp.turno_id, lp.kg
        from public.f05c__produccion() lp left join public.turnos_planta tp on tp.id = lp.turno_id
       where lp.fecha between p_desde and p_hasta$antes$,$despues$coalesce(tp.fecha, lp.fecha_produccion) as fecha, lp.turno_id, lp.kg_producidos as kg
        from public.lotes_producidos lp left join public.turnos_planta tp on tp.id = lp.turno_id
       where lp.clase = 'terminado' and coalesce(tp.fecha, lp.fecha_produccion) between p_desde and p_hasta$despues$),
    ('public.datos_plan_produccion()'::regprocedure,$antes$'producido_hoy', (select coalesce(jsonb_agg(jsonb_build_object('producto_id', x.producto_id, 'kg', x.kg)), '[]')
      from (select producto_id, sum(kg) as kg
              from public.f05c__produccion()
             where fecha = hoy
             group by 1) x),
    'producido', (select coalesce(jsonb_agg(jsonb_build_object('producto_id', x.producto_id, 'kg', x.kg)), '[]')
      from (select producto_id, sum(kg) as kg
              from public.f05c__produccion()
             where fecha >= hoy - 60 and fecha < hoy
             group by 1) x)$antes$,$despues$'producido', (select coalesce(jsonb_agg(jsonb_build_object('producto_id', x.producto_id, 'kg', x.kg)), '[]')
      from (select producto_id, sum(kg_producidos) as kg
              from public.lotes_producidos
             where clase = 'terminado' and origen = 'produccion' and fecha_produccion >= hoy - 60 and fecha_produccion < hoy
             group by 1) x)$despues$)
  ) cambios(funcion,previo,siguiente) loop
    select prosrc into strict cuerpo from pg_proc where oid=f;
    anterior:=replace(anterior,chr(13),'');
    nuevo:=replace(nuevo,chr(13),'');
    if position(chr(13)||chr(10) in cuerpo)>0 then
      anterior:=replace(anterior,chr(10),chr(13)||chr(10));
      nuevo:=replace(nuevo,chr(10),chr(13)||chr(10));
    end if;
    if position(anterior in cuerpo)=0 then raise exception 'Revisar la definición vigente de %',f; end if;
    execute replace(pg_get_functiondef(f),anterior,nuevo);
  end loop;
end $cambio$;
drop function public.f05c__produccion();

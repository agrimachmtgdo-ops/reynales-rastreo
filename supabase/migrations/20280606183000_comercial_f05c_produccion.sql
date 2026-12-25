-- F05-C. Una entrada de producción por origen. El cambio de presentación no fabrica producto.
create function public.f05c__produccion()
returns table(producto_id uuid, fecha date, turno_id uuid, kg numeric)
language sql stable security definer set search_path = public as $$
  with lotes as materialized (
    select l.id,l.producto_id,l.turno_id,l.fecha_produccion,l.kg_producidos
      from public.lotes_producidos l
     where l.clase='terminado' and l.origen='produccion' and l.lote_origen_id is null
  ), partes as materialized (
    select l.id,l.producto_id,coalesce(e.turno_id,l.turno_id) turno_id,l.fecha_produccion,
           m.kg,e.anulado_en,m.envasado_silo_id
      from lotes l join public.movimientos_lote m on m.lote_id=l.id and m.tipo='produccion'
      left join public.eventos_turno e on e.id=m.evento_turno_id
  ), originales as (
    select p.producto_id,p.turno_id,p.fecha_produccion,p.kg from partes p
     where p.anulado_en is null and p.envasado_silo_id is null
    union all
    -- Solo lotes históricos sin ningún parte. Un parte anulado nunca reactiva el total del lote.
    select l.producto_id,l.turno_id,l.fecha_produccion,l.kg_producidos from lotes l
     where not exists (select 1 from partes p where p.id=l.id)
  )
  select o.producto_id,coalesce(t.fecha,o.fecha_produccion) fecha,o.turno_id,o.kg
    from originales o left join public.turnos_planta t on t.id=o.turno_id
$$;
revoke all on function public.f05c__produccion() from public,anon,authenticated;

do $cambio$
declare
  f regprocedure;
  anterior text;
  nuevo text;
  cuerpo text;
begin
  for f,anterior,nuevo in select * from (values
    ('public.cumplimiento_plan(date,date)'::regprocedure,$antes$coalesce(tp.fecha, lp.fecha_produccion) as fecha, lp.turno_id, lp.kg_producidos as kg
        from public.lotes_producidos lp left join public.turnos_planta tp on tp.id = lp.turno_id
       where lp.clase = 'terminado' and coalesce(tp.fecha, lp.fecha_produccion) between p_desde and p_hasta$antes$,$despues$lp.fecha, lp.turno_id, lp.kg
        from public.f05c__produccion() lp left join public.turnos_planta tp on tp.id = lp.turno_id
       where lp.fecha between p_desde and p_hasta$despues$),
    ('public.datos_plan_produccion()'::regprocedure,$antes$'producido', (select coalesce(jsonb_agg(jsonb_build_object('producto_id', x.producto_id, 'kg', x.kg)), '[]')
      from (select producto_id, sum(kg_producidos) as kg
              from public.lotes_producidos
             where clase = 'terminado' and origen = 'produccion' and fecha_produccion >= hoy - 60 and fecha_produccion < hoy
             group by 1) x)$antes$,$despues$'producido_hoy', (select coalesce(jsonb_agg(jsonb_build_object('producto_id', x.producto_id, 'kg', x.kg)), '[]')
      from (select producto_id, sum(kg) as kg
              from public.f05c__produccion()
             where fecha = hoy
             group by 1) x),
    'producido', (select coalesce(jsonb_agg(jsonb_build_object('producto_id', x.producto_id, 'kg', x.kg)), '[]')
      from (select producto_id, sum(kg) as kg
              from public.f05c__produccion()
             where fecha >= hoy - 60 and fecha < hoy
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

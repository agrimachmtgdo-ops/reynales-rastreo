do $cambio$
declare
  f regprocedure := 'public.exi_compromisos()'::regprocedure;
  cuerpo text;
  nuevo text := replace($nuevo$
  with stock as (
    select l.producto_id, pr.producto_base_id, l.presentacion, sum(l.disponible_kg) as disp, sum(l.retenido_kg) as ret, sum(l.reservado_kg) as res
      from public.exi__lotes() l join public.productos pr on pr.id = l.producto_id group by 1, 2, 3
  ), v as (
    select * from public.f05a__compromisos()
  ), a as (
    select v.*, coalesce((select sum(s.disp) from stock s where (s.producto_id = v.producto_id or s.producto_base_id = v.producto_id) and (v.presentacion is null or s.presentacion = v.presentacion)), 0) as disp,
           coalesce((select sum(s.ret) from stock s where (s.producto_id = v.producto_id or s.producto_base_id = v.producto_id) and (v.presentacion is null or s.presentacion = v.presentacion)), 0) as ret,
           coalesce((select sum(s.res) from stock s where (s.producto_id = v.producto_id or s.producto_base_id = v.producto_id) and (v.presentacion is null or s.presentacion = v.presentacion)), 0) as res,
           coalesce(sum(v.por_reservar_kg) over (partition by v.producto_id order by v.fecha, case v.prioridad when 'urgente' then 0 when 'alta' then 1 else 2 end, v.venta, v.linea
                                                 rows between unbounded preceding and 1 preceding), 0) as antes
      from v
  ), f as (
    -- Primero se reparte lo disponible y, para lo que falta, lo retenido; el resto hay que producirlo.
    select a.*, greatest(a.por_reservar_kg - greatest(a.disp - a.antes, 0), 0) as falta, greatest(a.antes - a.disp, 0) as falta_antes from a
  )
  select a.tipo, a.id, a.linea, a.venta, a.cliente, a.producto_id, a.producto, a.presentacion, a.fecha, a.prioridad, a.tope_kg, a.cargado_kg, a.reservado_kg, a.por_reservar_kg,
         a.disp, a.falta, a.ret, public.exi_puede_reservar(a.cliente_id),
         least(a.falta, greatest(a.ret - a.falta_antes, 0)), a.falta - least(a.falta, greatest(a.ret - a.falta_antes, 0)), least(a.falta, greatest(a.res - a.reservado_kg, 0))
    from f a
   where public.es_personal() and (not public.solo_clientes_propios() or (a.cliente_id is not null and public.cliente_propio(a.cliente_id)))
     and (a.pendiente_kg > 0 or a.reservado_kg > 0)
   order by a.fecha, a.venta, a.linea
$nuevo$,chr(13),'');
begin
  select prosrc into strict cuerpo from pg_proc where oid=f;
  if replace(cuerpo,chr(13),'') <> replace($antes$
  select a.tipo,a.id,a.linea,a.venta,a.cliente,a.producto_id,a.producto,a.presentacion,a.fecha,a.prioridad,
         a.tope_kg,a.cargado_kg,a.reservado_kg,a.por_reservar_kg,
         b.libre,a.por_reservar_kg-b.libre-b.envasar,b.espera,public.exi_puede_reservar(a.cliente_id),
         b.espera,a.por_reservar_kg-b.libre-b.envasar-b.espera,b.ajena
    from public.f05a__compromisos() a
    join public.f05b__cobertura() b on b.origen=a.tipo and b.documento=a.id and b.renglon is not distinct from a.linea
   where public.es_personal() and (not public.solo_clientes_propios() or (a.cliente_id is not null and public.cliente_propio(a.cliente_id)))
   order by a.fecha,a.venta,a.linea
$antes$,chr(13),'') then
    raise exception 'Revisar la definición vigente de %', f;
  end if;
  if position(chr(13) in cuerpo)>0 then nuevo:=replace(nuevo,chr(10),chr(13)||chr(10)); end if;
  execute replace(pg_get_functiondef(f),cuerpo,nuevo);
end $cambio$;
drop function public.f05b__cobertura();

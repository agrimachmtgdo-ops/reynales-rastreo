-- F05-B. Simulación global por lote. Sin escrituras ni reservas implícitas.
create function public.f05b__cobertura()
returns table (origen text, documento uuid, renglon uuid, libre numeric, espera numeric, ajena numeric, envasar numeric)
language plpgsql stable security definer set search_path = public as $$
declare
  v record;
  l record;
  lotes jsonb;
  usados jsonb := '{}';
  pendientes jsonb := '{}';
  kg numeric;
begin
  -- exi__lotes ya descuenta reservas y cargas. No restarlas otra vez.
  select jsonb_agg(jsonb_build_object('clave',e.lote_id,'prod',e.producto_id,'base',p.producto_base_id,
      'silo',case when e.presentacion='granel' and lp.silo_id is not null then public.es_silo_harina(lp.silo_id) else false end,
      'pres',e.presentacion,'vence',lp.vence,'disp',e.disponible_kg,'res',e.reservado_kg,
      'ret',case when lp.estado='rechazado' or lp.vence<public.erp__hoy() then 0
                 else greatest(e.retenido_kg-e.sin_respaldo_kg,0) end))
    into lotes from public.exi__lotes() e
    join public.productos p on p.id=e.producto_id
    join public.lotes_producidos lp on lp.id=e.lote_id
    where e.saldo_kg>0;
  for v in select * from public.f05a__compromisos() c
    where c.pendiente_kg>0 or c.reservado_kg>0
    order by c.fecha, case c.prioridad when 'urgente' then 0 when 'alta' then 1 else 2 end,
             c.venta,c.linea,c.tipo,c.id
  loop
    origen:=v.tipo; documento:=v.id; renglon:=v.linea;
    libre:=0; espera:=0; ajena:=0; envasar:=0;
    -- Primero aptos, después pendientes de liberación. FEFO y desempate estable.
    for l in select j.* from jsonb_to_recordset(lotes) as j(clave text,prod uuid,base uuid,
        pres text,vence date,disp numeric,res numeric,ret numeric)
      where (j.prod=v.producto_id or j.base=v.producto_id)
        and (v.presentacion is null or j.pres=v.presentacion)
      order by j.vence,j.clave
    loop
      kg:=least(v.por_reservar_kg-libre,l.disp-coalesce((usados->>l.clave)::numeric,0));
      if kg>0 then
        libre:=libre+kg;
        usados:=jsonb_set(usados,array[l.clave],to_jsonb(coalesce((usados->>l.clave)::numeric,0)+kg));
      end if;
      ajena:=ajena+l.res;
    end loop;
    ajena:=least(v.por_reservar_kg-libre,greatest(ajena-v.reservado_kg,0));
    -- Harina extruida en silo. Reduce fabricación, nunca la cantidad por reservar en sacos.
    -- Se consume el mismo saldo virtual que en una venta directa a granel.
    if v.presentacion like 'saco_%' and libre<v.por_reservar_kg then
      for l in select j.* from jsonb_to_recordset(lotes) as j(clave text,prod uuid,base uuid,
          silo boolean,vence date,disp numeric)
        where j.silo and j.disp>0 and (j.prod=v.producto_id or j.base=v.producto_id)
        order by j.vence,j.clave
      loop
        kg:=least(v.por_reservar_kg-libre-envasar,l.disp-coalesce((usados->>l.clave)::numeric,0));
        if kg>0 then
          envasar:=envasar+kg;
          usados:=jsonb_set(usados,array[l.clave],to_jsonb(coalesce((usados->>l.clave)::numeric,0)+kg));
        end if;
        exit when libre+envasar>=v.por_reservar_kg;
      end loop;
    end if;
    ajena:=least(ajena,v.por_reservar_kg-libre-envasar);
    if libre+envasar<v.por_reservar_kg then
      for l in select j.* from jsonb_to_recordset(lotes) as j(clave text,prod uuid,base uuid,
          pres text,vence date,ret numeric,silo boolean)
        where j.ret>0 and (j.prod=v.producto_id or j.base=v.producto_id)
          and (v.presentacion is null or j.pres=v.presentacion or (j.silo and v.presentacion like 'saco_%'))
        order by j.vence,j.clave
      loop
        kg:=least(v.por_reservar_kg-libre-envasar-espera,l.ret-coalesce((pendientes->>l.clave)::numeric,0));
        if kg>0 then
          espera:=espera+kg;
          pendientes:=jsonb_set(pendientes,array[l.clave],to_jsonb(coalesce((pendientes->>l.clave)::numeric,0)+kg));
        end if;
        exit when libre+envasar+espera>=v.por_reservar_kg;
      end loop;
    end if;
    return next;
  end loop;
end $$;
revoke all on function public.f05b__cobertura() from public, anon, authenticated;
do $cambio$
declare
  f regprocedure := 'public.exi_compromisos()'::regprocedure;
  cuerpo text;
  nuevo text := replace($nuevo$
  select a.tipo,a.id,a.linea,a.venta,a.cliente,a.producto_id,a.producto,a.presentacion,a.fecha,a.prioridad,
         a.tope_kg,a.cargado_kg,a.reservado_kg,a.por_reservar_kg,
         b.libre,a.por_reservar_kg-b.libre-b.envasar,b.espera,public.exi_puede_reservar(a.cliente_id),
         b.espera,a.por_reservar_kg-b.libre-b.envasar-b.espera,b.ajena
    from public.f05a__compromisos() a
    join public.f05b__cobertura() b on b.origen=a.tipo and b.documento=a.id and b.renglon is not distinct from a.linea
   where public.es_personal() and (not public.solo_clientes_propios() or (a.cliente_id is not null and public.cliente_propio(a.cliente_id)))
   order by a.fecha,a.venta,a.linea
$nuevo$,chr(13),'');
begin
  select prosrc into strict cuerpo from pg_proc where oid=f;
  if replace(cuerpo,chr(13),'') <> replace($antes$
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
$antes$,chr(13),'') then
    raise exception 'Revisar la definición vigente de %', f;
  end if;
  if position(chr(13) in cuerpo)>0 then nuevo:=replace(nuevo,chr(10),chr(13)||chr(10)); end if;
  execute replace(pg_get_functiondef(f),cuerpo,nuevo);
end $cambio$;

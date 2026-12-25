-- F05-A comercial. Compartir la selección de Compromisos sin cambiar el reparto de inventario.
-- El plan conserva su permiso de Planta y sólo publica cantidades agregadas, sin clientes.
create function public.f05a__compromisos() returns table(
  tipo text,id uuid,linea uuid,venta text,cliente text,cliente_id uuid,producto_id uuid,
  producto text,presentacion text,fecha date,prioridad text,tope_kg numeric,cargado_kg numeric,
  reservado_kg numeric,pendiente_kg numeric,por_reservar_kg numeric)
language sql stable security definer set search_path=public as $$
  select 'pedido' as tipo, p.id, null::uuid as linea, p.codigo as venta, c.razon_social as cliente, p.cliente_id, p.producto_id, coalesce(pr.nombre, p.producto) as producto, p.presentacion,
           coalesce((select min(e.fecha_carga_planificada) from public.programa_envios e where e.pedido_id = p.id and e.estado in ('planificado', 'pendiente')), p.entrega_hasta) as fecha,
           p.prioridad, x.*
      from public.pedidos p join public.clientes c on c.id = p.cliente_id left join public.productos pr on pr.id = p.producto_id cross join lateral public.exi__pedido(p.id) x
     where p.estado in ('confirmado', 'en_ejecucion') and p.cerrado_en is null
    union all
    select 'nota', n.id, li.id, n.codigo, t.nombre, null, li.producto_id, pr.nombre, li.presentacion, coalesce(n.fecha_entrega, n.fecha), 'normal', x.*
      from public.vl_notas n join public.vl_lineas li on li.nota_id = n.id join public.productos pr on pr.id = li.producto_id left join public.terceros t on t.id = n.tercero_id
      cross join lateral public.exi__linea(li.id) x where n.estado in ('por_aprobar', 'por_cobrar', 'lista')
$$;
revoke all on function public.f05a__compromisos() from public,anon,authenticated;

do $cambio$
declare
  f regprocedure;
  cuerpo text;
  original text;
  siguiente text;
  a text;
  b text;
begin
  for f,a,b in select * from (values
    ('public.exi_compromisos()'::regprocedure,$antes$select 'pedido' as tipo, p.id, null::uuid as linea, p.codigo as venta, c.razon_social as cliente, p.cliente_id, p.producto_id, coalesce(pr.nombre, p.producto) as producto, p.presentacion,
           coalesce((select min(e.fecha_carga_planificada) from public.programa_envios e where e.pedido_id = p.id and e.estado in ('planificado', 'pendiente')), p.entrega_hasta) as fecha,
           p.prioridad, x.*
      from public.pedidos p join public.clientes c on c.id = p.cliente_id left join public.productos pr on pr.id = p.producto_id cross join lateral public.exi__pedido(p.id) x
     where p.estado in ('confirmado', 'en_ejecucion') and p.cerrado_en is null
    union all
    select 'nota', n.id, li.id, n.codigo, t.nombre, null, li.producto_id, pr.nombre, li.presentacion, coalesce(n.fecha_entrega, n.fecha), 'normal', x.*
      from public.vl_notas n join public.vl_lineas li on li.nota_id = n.id join public.productos pr on pr.id = li.producto_id left join public.terceros t on t.id = n.tercero_id
      cross join lateral public.exi__linea(li.id) x where n.estado in ('por_aprobar', 'por_cobrar', 'lista')$antes$,$despues$select * from public.f05a__compromisos()$despues$),
    ('public.datos_plan_produccion()'::regprocedure,$antes$with env as (
        select pe.producto_id, e.fecha_carga_planificada as fecha,
               case when e.fecha_carga_planificada is null then coalesce(e.entrega_vigente, pe.entrega_hasta) end as hasta,
               e.toneladas * 1000 as kg_envio,
               public.tolerancia_pedido(pe.id) as tol,
               (select coalesce(sum(a.kg_lotes), 0) from public.misiones m join public.asignaciones a on a.mision_id = m.id
                 where m.envio_id = e.id and m.etapa <> 'cancelado' and a.etapa <> 'cancelado' and coalesce(a.tramo, 1) = 1) as cargado
          from public.programa_envios e join public.pedidos pe on pe.id = e.pedido_id
         where e.estado in ('planificado', 'pendiente', 'en_curso') and pe.estado not in ('borrador', 'cancelado')
           and pe.producto_id is not null
      ), sin_programar as (
        select pe.producto_id, null::date as fecha, pe.entrega_hasta as hasta,
               pe.toneladas * 1000 - coalesce((select sum(e.toneladas) from public.programa_envios e
                                                where e.pedido_id = pe.id and e.estado <> 'cancelado'), 0) * 1000 as kg,
               public.tolerancia_pedido(pe.id) as tol, pe.toneladas * 1000 as total
          from public.pedidos pe
         where pe.estado in ('confirmado', 'en_ejecucion') and pe.producto_id is not null
      ), filas as (
        select producto_id, fecha, hasta, 'envio' as origen,
               case when cargado >= kg_envio * (1 - tol) then 0 else greatest(kg_envio - cargado, 0) end as kg
          from env
        union all
        select producto_id, fecha, hasta, 'pedido', kg from sin_programar where kg > total * tol
      )$antes$,$despues$with base as materialized (
        select * from public.f05a__compromisos() where producto_id is not null and pendiente_kg > 0
      ), pedidos as (
        select b.id, b.producto_id, b.pendiente_kg, b.tope_kg, p.entrega_hasta,
               public.tolerancia_pedido(b.id) as tol
          from base b join public.pedidos p on p.id = b.id where b.tipo = 'pedido'
      ), env as (
        select p.*, e.numero, e.id as envio, e.fecha_carga_planificada as fecha,
               case when e.fecha_carga_planificada is null then coalesce(e.entrega_vigente,p.entrega_hasta) end as hasta,
               e.toneladas * 1000 as kg_envio,
               (select coalesce(sum(coalesce(a.kg_lotes, a.peso_bruto_kg - a.tara_kg,
                   case when a.etapa <> 'programado' then a.toneladas_cargadas * 1000 end)), 0)
                  from public.misiones m join public.asignaciones a on a.mision_id = m.id
                 where m.envio_id=e.id and m.etapa<>'cancelado' and a.etapa<>'cancelado'
                   and coalesce(a.tramo,1)=1) as cargado
          from pedidos p join public.programa_envios e on e.pedido_id=p.id
         where e.estado in ('planificado','pendiente','en_curso')
      ), saldos as (
        select e.*, case when cargado >= kg_envio*(1-tol) then 0 else greatest(kg_envio-cargado,0) end as resto
          from env e
      ), reparto as (
        -- Una reprogramación o sobrecarga no puede crear demanda por encima del saldo del pedido.
        select s.*, least(resto,greatest(pendiente_kg-coalesce(sum(resto) over
          (partition by id order by coalesce(fecha,hasta),numero,envio rows between unbounded preceding and 1 preceding),0),0)) as kg
        from saldos s
      ), sin_programar as (
        select p.*,p.tope_kg-coalesce((select sum(e.toneladas)*1000 from public.programa_envios e
          where e.pedido_id=p.id and e.estado<>'cancelado'),0) as faltan,
          p.pendiente_kg-coalesce((select sum(r.kg) from reparto r where r.id=p.id),0) as saldo
        from pedidos p
      ), filas as (
        select producto_id,fecha,hasta,'envio' as origen,kg from reparto
        union all
        select producto_id,null::date,entrega_hasta,'pedido',least(faltan,saldo)
          from sin_programar where faltan>tope_kg*tol
        union all
        -- Cada línea local una vez. La reserva no es carga. Las notas históricas ya cargadas quedan fuera.
        select producto_id,fecha,null::date,'local',pendiente_kg from base where tipo='nota'
      )$despues$)
  ) cambios(funcion,anterior,nuevo) loop
    select prosrc into strict cuerpo from pg_proc where oid=f;
    original := replace(a,chr(13),'');
    siguiente := replace(b,chr(13),'');
    if position(chr(13)||chr(10) in cuerpo)>0 then
      original := replace(original,chr(10),chr(13)||chr(10));
      siguiente := replace(siguiente,chr(10),chr(13)||chr(10));
    end if;
    if position(original in cuerpo)=0 then raise exception 'Revisar la definición vigente de %',f; end if;
    execute replace(pg_get_functiondef(f),original,siguiente);
  end loop;
end $cambio$;

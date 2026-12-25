-- F01. Contar únicamente salidas del primer tramo, sin alterar los datos ni los permisos.
create or replace function public.erp__ciclo_envios(p_pedido uuid default null)
returns table (pedido_id uuid, envio_id uuid, numero smallint, estado text, programado_kg numeric, camion_kg numeric, tramos integer,
               despachado_kg numeric, estimado_kg numeric, entregado_kg numeric, aceptado_kg numeric, sin_constancia_kg numeric, faltante_kg numeric)
language sql stable security definer set search_path = public as $$
  with env as (
    select e.id, e.pedido_id, e.numero, e.estado, e.toneladas * 1000 kg,
           e.toneladas * 1000 / greatest(coalesce(nullif(e.camiones_necesarios, 0)::integer, ceil(e.toneladas / 29)::integer), 1) camion,
           greatest(public.ultimo_tramo_envio(e.id)::integer,
                    coalesce((select max(coalesce(a.tramo, 1)) from public.asignaciones a join public.misiones m on m.id = a.mision_id where m.envio_id = e.id and a.etapa <> 'cancelado'), 1)) tramos
      from public.programa_envios e where e.estado not in ('planificado', 'cancelado') and (p_pedido is null or e.pedido_id = p_pedido)
  ), cam as (
    select m.envio_id, a.id, coalesce(a.tramo, 1) tramo, a.etapa::text etapa, a.toneladas_cargadas * 1000 cargado, a.toneladas_declaradas * 1000 declarado,
           a.ticket_balanza is not null or a.peso_bruto_kg is not null pesado, q.kg_recibidos recibido
      from public.asignaciones a join public.misiones m on m.id = a.mision_id left join public.pruebas_entrega q on q.asignacion_id = a.id
     where m.envio_id in (select id from env) and a.etapa <> 'cancelado'
  ), sal as (
    -- Sin salidas el LEFT JOIN conserva el envío. Solo una asignación real puede aportar peso previsto.
    select e.id,
           coalesce(sum(coalesce(c.cargado, e.camion)) filter (where c.id is not null), 0) kg,
           coalesce(sum(coalesce(c.cargado, e.camion)) filter (where c.id is not null and not c.pesado), 0) estimado
      from env e left join cam c on c.envio_id = e.id and c.tramo = 1 and c.etapa <> 'programado' group by e.id
  ), fin as (
    select e.id, coalesce(sum(x.kg), 0) entregado, coalesce(sum(x.recibido), 0) aceptado, coalesce(sum(x.kg) filter (where x.recibido is null), 0) sin_constancia,
           coalesce(sum(greatest(x.kg - x.recibido, 0)), 0) faltante
      from env e join sal s on s.id = e.id
      left join lateral (select case when e.tramos = 1 then coalesce(c.cargado, e.camion)
                                     else coalesce(c.declarado, s.kg / (select count(*) from cam d where d.envio_id = e.id and d.tramo = e.tramos)) end kg, c.recibido
                           from cam c where c.envio_id = e.id and c.tramo = e.tramos and c.etapa = 'entregado') x on true
     group by e.id
  )
  select e.pedido_id, e.id, e.numero, e.estado, e.kg, e.camion, e.tramos, s.kg, s.estimado, least(s.kg, f.entregado), f.aceptado, f.sin_constancia, f.faltante
    from env e join sal s on s.id = e.id join fin f on f.id = e.id
$$;

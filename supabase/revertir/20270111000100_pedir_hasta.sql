-- Reversión de 20270111000100_pedir_hasta.sql (pedir camiones T1: «va hasta» y tramo 2).
-- Se detiene si ya hay pedidos de camiones del tramo 2: anúlelos o bórrelos antes.
-- Se pierde el punto «va hasta» de cada pedido (los tramos ya creados en las misiones se conservan).
set search_path = public, extensions;

do $$
begin
  if exists (select 1 from public.solicitudes_camiones where tramo = 2) then
    raise exception 'Hay pedidos de camiones del tramo 2: no se puede revertir sin perder a qué tramo pertenecen.';
  end if;
end $$;

drop function public.pedir_camiones(uuid, uuid, integer, timestamptz, numeric, text, text, text, smallint, uuid);

create or replace function public.pedir_camiones(
  p_envio uuid, p_transportista uuid, p_camiones integer, p_presentacion timestamptz default null,
  p_tarifa numeric default null, p_tarifa_tipo text default 'viaje', p_moneda text default 'BOB', p_nota text default null
) returns uuid language plpgsql security definer
set search_path = public as $$
declare
  e public.programa_envios := public.envio_para_camiones(p_envio);
  v_id uuid;
begin
  if not exists (select 1 from public.transportistas where id = p_transportista) then
    raise exception 'Elija el transportista.';
  end if;
  if p_camiones is null or p_camiones < 1 or p_camiones > 60 then
    raise exception 'Escriba cuántos camiones pide (entre 1 y 60).';
  end if;
  if p_tarifa is not null and p_tarifa < 0 then raise exception 'La tarifa no puede ser negativa.'; end if;
  if coalesce(p_tarifa_tipo, 'viaje') not in ('viaje', 'tonelada') then raise exception 'La tarifa es por viaje o por tonelada.'; end if;
  if coalesce(p_moneda, 'BOB') not in ('BOB', 'USD') then raise exception 'La moneda es BOB o USD.'; end if;
  if exists (select 1 from public.solicitudes_camiones
              where envio_id = e.id and transportista_id = p_transportista and estado in ('pedido', 'confirmado')) then
    raise exception 'Ese transportista ya tiene un pedido abierto para este envío: cambie su respuesta o anúlelo.';
  end if;
  insert into public.solicitudes_camiones (envio_id, transportista_id, camiones_pedidos, presentacion, tarifa, tarifa_tipo, moneda, nota)
  values (e.id, p_transportista, p_camiones, coalesce(p_presentacion, e.presentacion), p_tarifa,
          coalesce(p_tarifa_tipo, 'viaje'), coalesce(p_moneda, 'BOB'), nullif(trim(coalesce(p_nota, '')), ''))
  returning id into v_id;
  return v_id;
end $$;

create or replace function public.crear_mision_envio(p_envio uuid, p_origen uuid default null)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  e public.programa_envios := public.envio_para_camiones(p_envio);
  p public.pedidos;
  v_origen uuid := p_origen;
  v_id uuid;
begin
  v_id := public.mision_de_envio(e.id);
  if v_id is not null then return v_id; end if;
  if v_origen is null then
    if (select count(*) from public.ubicaciones where tipo = 'fabrica') <> 1 then
      raise exception 'Elija la fábrica de origen.';
    end if;
    select id into v_origen from public.ubicaciones where tipo = 'fabrica';
  elsif not exists (select 1 from public.ubicaciones where id = v_origen and tipo = 'fabrica') then
    raise exception 'El origen debe ser una fábrica.';
  end if;
  select * into p from public.pedidos where id = e.pedido_id;
  insert into public.misiones (cliente_id, origen_id, destino_id, tipo_carga, tonelaje_objetivo, entrega_comprometida, envio_id, notas)
  values (p.cliente_id, v_origen, p.destino_id, p.producto, e.toneladas,
          public.fin_del_dia_bolivia(coalesce(e.entrega_comprometida, e.entrega_vigente)), e.id,
          format('Pedido %s%s · envío %s · %s', p.codigo,
                 coalesce(' (OC ' || p.orden_compra || ')', ''), e.numero, p.incoterm))
  returning id into v_id;
  return v_id;
end $$;

create or replace function public.agregar_camion_solicitud(p_solicitud uuid, p_conductor uuid, p_vehiculo uuid)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  s public.solicitudes_camiones;
  v_mision uuid;
  v_id uuid;
begin
  select * into s from public.solicitudes_camiones where id = p_solicitud for update;
  if s.id is null then raise exception 'No existe ese pedido de camiones.'; end if;
  perform public.envio_para_camiones(s.envio_id);
  if s.estado <> 'confirmado' then
    raise exception 'Primero registre cuántos camiones confirmó el transportista.';
  end if;
  if (select count(*) from public.asignaciones where solicitud_id = s.id and etapa <> 'cancelado') >= s.camiones_confirmados then
    raise exception 'Ya están cargados los % camiones que confirmó este transportista.', s.camiones_confirmados;
  end if;
  if not exists (select 1 from public.conductores where id = p_conductor and transportista_id = s.transportista_id) then
    raise exception 'El chofer no pertenece a ese transportista (regístrelo en Catálogos).';
  end if;
  if not exists (select 1 from public.vehiculos where id = p_vehiculo and transportista_id = s.transportista_id) then
    raise exception 'El camión no pertenece a ese transportista (regístrelo en Catálogos).';
  end if;
  v_mision := public.mision_de_envio(s.envio_id);
  if v_mision is null then raise exception 'Primero cree la misión del envío.'; end if;
  if exists (select 1 from public.asignaciones
              where mision_id = v_mision and etapa <> 'cancelado' and (vehiculo_id = p_vehiculo or conductor_id = p_conductor)) then
    raise exception 'Ese chofer o ese camión ya está en este envío.';
  end if;
  insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, tramo, solicitud_id)
  values (v_mision, s.transportista_id, p_conductor, p_vehiculo, 1, s.id)
  returning id into v_id;
  return v_id;
end $$;

create or replace function public.resumen_programa(p_desde date, p_hasta date, p_envio uuid default null)
returns table (
  envio_id uuid, numero smallint, estado text, toneladas numeric,
  fecha_carga date, entrega_vigente date, entrega_comprometida date, presentacion timestamptz, embarque_fecha date,
  pedido_id uuid, pedido_codigo text, orden_compra text, producto text, incoterm text,
  cliente text, destino text, destino_pais text,
  camiones_necesarios integer, camiones_pedidos integer, camiones_confirmados integer,
  camiones_asignados integer, camiones_en_fabrica integer, camiones_ausentes integer,
  mision_id uuid, mision_codigo text, mision_etapa text, costo jsonb
) language plpgsql stable security definer
set search_path = public as $$
#variable_conflict use_column
begin
  if not public.es_personal() then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  return query
  select e.id, e.numero, e.estado, e.toneladas,
         e.fecha_carga_planificada, e.entrega_vigente, e.entrega_comprometida, e.presentacion, e.embarque_fecha,
         p.id, p.codigo, p.orden_compra, p.producto, p.incoterm,
         c.razon_social, u.nombre, u.pais::text,
         coalesce(e.camiones_necesarios, public.camiones_estimados(e.toneladas)),
         coalesce(s.pedidos, 0), coalesce(s.confirmados, 0),
         coalesce(a.asignados, 0), coalesce(a.en_fabrica, 0), coalesce(a.ausentes, 0),
         m.id, m.codigo, m.etapa::text, s.costo
    from public.programa_envios e
    join public.pedidos p on p.id = e.pedido_id
    join public.clientes c on c.id = p.cliente_id
    join public.ubicaciones u on u.id = p.destino_id
    left join public.misiones m on m.id = public.mision_de_envio(e.id)
    left join lateral (
      select sum(sc.camiones_pedidos) filter (where sc.estado in ('pedido', 'confirmado'))::int as pedidos,
             sum(sc.camiones_confirmados) filter (where sc.estado = 'confirmado')::int as confirmados,
             (select jsonb_object_agg(moneda, total) from (
                select sc2.moneda, round(sum(public.costo_solicitud(sc2.id)), 2) as total
                  from public.solicitudes_camiones sc2
                 where sc2.envio_id = e.id and sc2.estado = 'confirmado' and sc2.tarifa is not null
                 group by sc2.moneda) t) as costo
        from public.solicitudes_camiones sc where sc.envio_id = e.id
    ) s on true
    left join lateral (
      select count(*) filter (where x.etapa <> 'cancelado')::int as asignados,
             count(*) filter (where x.etapa <> 'cancelado' and (x.llegada_fabrica is not null or x.etapa <> 'programado'))::int as en_fabrica,
             count(*) filter (where x.ausencia_causa is not null)::int as ausentes
        from public.asignaciones x where x.mision_id = m.id and x.tramo = 1
    ) a on true
   where (p_envio is not null and e.id = p_envio)
      or (p_envio is null and e.estado in ('pendiente', 'en_curso', 'cumplido')
          and coalesce(e.fecha_carga_planificada, e.entrega_vigente) between p_desde and p_hasta)
   order by coalesce(e.fecha_carga_planificada, e.entrega_vigente), p.codigo, e.numero;
end $$;

create or replace function public.costo_solicitud(p_solicitud uuid)
returns numeric language sql stable security definer
set search_path = public as $$
  select case
    when s.tarifa is null or s.estado <> 'confirmado' then null
    when s.tarifa_tipo = 'viaje' then s.tarifa * coalesce(s.camiones_confirmados, 0)
    else s.tarifa * coalesce(
      (select sum(a.toneladas_cargadas) from public.asignaciones a
        where a.solicitud_id = s.id and a.etapa <> 'cancelado' and a.toneladas_cargadas is not null),
      e.toneladas * coalesce(s.camiones_confirmados, 0)
        / greatest(coalesce(e.camiones_necesarios, public.camiones_estimados(e.toneladas)), 1))
  end
  from public.solicitudes_camiones s join public.programa_envios e on e.id = s.envio_id
  where s.id = p_solicitud
$$;

drop function public.asegurar_tramo_transbordo(uuid);
drop function public.transbordo_de_envio(uuid);
alter table public.solicitudes_camiones
  drop constraint solicitudes_hasta_tramo1,
  drop column hasta_id,
  drop column tramo;

revoke execute on function public.pedir_camiones(uuid, uuid, integer, timestamptz, numeric, text, text, text) from public, anon;
grant execute on function public.pedir_camiones(uuid, uuid, integer, timestamptz, numeric, text, text, text) to authenticated;

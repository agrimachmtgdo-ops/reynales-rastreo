-- =============================================================================
-- Pedir camiones T1: hasta dónde va el camión y pedido de camiones del tramo 2
-- (aprobado por Ronald el 2026-11-30: para Perú el transbordo en El Alto viene marcado y el
-- lugar sale solo del catálogo de Ubicaciones).
--
--   * solicitudes_camiones.tramo (1 por defecto: lo existente no cambia) y .hasta_id
--     (solo tramo 1: punto de transbordo del catálogo; vacío = destino final del pedido).
--   * Todos los pedidos vivos del tramo 1 de un envío van al mismo lugar: o todos directo al
--     destino final, o todos al mismo punto de transbordo (la misión tiene un solo tramo 2).
--   * El tramo 2 se pide igual que el 1 (transportista, camiones, tarifa, respuesta, placas),
--     sale del punto de transbordo y va al destino final del pedido.
--   * Con un pedido de transbordo, la misión del envío recibe sola su tramo 2 con el punto del
--     catálogo (y la empresa del primer pedido del tramo 2): al pedir, al crear la misión y al
--     cargar placas del tramo 2.
--   * El programa sigue contando solo el tramo 1 (camiones necesarios = salida de fábrica); el
--     costo del flete suma los dos tramos. Por tonelada, el tramo 2 usa las toneladas declaradas.
-- No borra ni cambia datos existentes.
-- Reversión: supabase/revertir/20270111000100_pedir_hasta.sql
-- =============================================================================
set search_path = public, extensions;

alter table public.solicitudes_camiones
  add column tramo smallint not null default 1 check (tramo in (1, 2)),
  add column hasta_id uuid references public.ubicaciones (id) on delete restrict,
  add constraint solicitudes_hasta_tramo1 check (tramo = 1 or hasta_id is null);
comment on column public.solicitudes_camiones.tramo is 'Tramo que hacen estos camiones: 1 sale de fábrica; 2 sale del punto de transbordo.';
comment on column public.solicitudes_camiones.hasta_id is 'Tramo 1: punto de transbordo del catálogo donde termina el camión. Vacío = destino final del pedido.';

-- Punto de transbordo del envío (de sus pedidos vivos del tramo 1), o nulo si va directo.
create or replace function public.transbordo_de_envio(p_envio uuid)
returns uuid language sql stable security definer
set search_path = public as $$
  select hasta_id from public.solicitudes_camiones
   where envio_id = p_envio and tramo = 1 and estado in ('pedido', 'confirmado') and hasta_id is not null
   order by creado_en limit 1
$$;

-- Deja la misión del envío con su tramo 2 en el punto de transbordo (si corresponde).
create or replace function public.asegurar_tramo_transbordo(p_envio uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_mision uuid := public.mision_de_envio(p_envio);
  v_punto uuid := public.transbordo_de_envio(p_envio);
  v_empresa uuid;
  v_nombre text;
begin
  if v_mision is null or v_punto is null then return; end if;
  select transportista_id into v_empresa from public.solicitudes_camiones
   where envio_id = p_envio and tramo = 2 and estado in ('pedido', 'confirmado') order by creado_en limit 1;
  select nombre into v_nombre from public.ubicaciones where id = v_punto;
  if not exists (select 1 from public.tramos where mision_id = v_mision and numero = 2) then
    insert into public.tramos (mision_id, numero, transportista_id, lugar_inicio, ubicacion_id)
    values (v_mision, 2, v_empresa, v_nombre, v_punto);
  else
    update public.tramos
       set ubicacion_id = coalesce(ubicacion_id, v_punto),
           lugar_inicio = coalesce(lugar_inicio, v_nombre),
           transportista_id = coalesce(transportista_id, v_empresa)
     where mision_id = v_mision and numero = 2
       and (ubicacion_id is null or lugar_inicio is null or transportista_id is null);
  end if;
end $$;

-- Costo de una solicitud: por viaje = tarifa × camiones confirmados; por tonelada =
-- tarifa × toneladas de sus camiones (pesadas en fábrica o declaradas en el tramo 2; si aún
-- no cargaron, la parte del envío).
create or replace function public.costo_solicitud(p_solicitud uuid)
returns numeric language sql stable security definer
set search_path = public as $$
  select case
    when s.tarifa is null or s.estado <> 'confirmado' then null
    when s.tarifa_tipo = 'viaje' then s.tarifa * coalesce(s.camiones_confirmados, 0)
    else s.tarifa * coalesce(
      (select sum(coalesce(a.toneladas_cargadas, a.toneladas_declaradas)) from public.asignaciones a
        where a.solicitud_id = s.id and a.etapa <> 'cancelado'
          and coalesce(a.toneladas_cargadas, a.toneladas_declaradas) is not null),
      e.toneladas * coalesce(s.camiones_confirmados, 0)
        / greatest(coalesce(e.camiones_necesarios, public.camiones_estimados(e.toneladas)), 1))
  end
  from public.solicitudes_camiones s join public.programa_envios e on e.id = s.envio_id
  where s.id = p_solicitud
$$;

drop function public.pedir_camiones(uuid, uuid, integer, timestamptz, numeric, text, text, text);

-- Pide camiones a un transportista para el tramo 1 (hasta el destino final o hasta un
-- punto de transbordo) o para el tramo 2 (del transbordo al destino final). Devuelve la solicitud.
create or replace function public.pedir_camiones(
  p_envio uuid, p_transportista uuid, p_camiones integer, p_presentacion timestamptz default null,
  p_tarifa numeric default null, p_tarifa_tipo text default 'viaje', p_moneda text default 'BOB', p_nota text default null,
  p_tramo smallint default 1, p_hasta uuid default null
) returns uuid language plpgsql security definer
set search_path = public as $$
declare
  e public.programa_envios := public.envio_para_camiones(p_envio);
  v_tramo smallint := coalesce(p_tramo, 1);
  v_destino uuid;
  v_otro uuid;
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
  if v_tramo not in (1, 2) then raise exception 'El tramo es 1 (desde fábrica) o 2 (desde el transbordo).'; end if;

  select destino_id into v_destino from public.pedidos where id = e.pedido_id;
  if v_tramo = 1 then
    if p_hasta is not null then
      if not exists (select 1 from public.ubicaciones where id = p_hasta and tipo <> 'fabrica') then
        raise exception 'Elija el punto de transbordo del catálogo de Ubicaciones.';
      end if;
      if p_hasta = v_destino then
        raise exception 'El punto de transbordo es el mismo destino final: elija «Destino final».';
      end if;
    end if;
    -- Todos los camiones del tramo 1 terminan en el mismo lugar (la misión tiene un solo tramo 2).
    select coalesce(hasta_id, v_destino) into v_otro from public.solicitudes_camiones
     where envio_id = e.id and tramo = 1 and estado in ('pedido', 'confirmado')
       and hasta_id is distinct from p_hasta
     limit 1;
    if v_otro is not null then
      raise exception 'Los otros camiones de este envío van hasta %: todos los del tramo 1 deben ir al mismo lugar.',
        (select nombre from public.ubicaciones where id = v_otro);
    end if;
  else
    if p_hasta is not null then raise exception 'El tramo 2 va siempre al destino final del pedido.'; end if;
    if public.transbordo_de_envio(e.id) is null then
      raise exception 'Primero pida los camiones del tramo 1 con transbordo («Este camión va hasta»).';
    end if;
  end if;

  if exists (select 1 from public.solicitudes_camiones
              where envio_id = e.id and tramo = v_tramo and transportista_id = p_transportista and estado in ('pedido', 'confirmado')) then
    raise exception 'Ese transportista ya tiene un pedido abierto para este tramo del envío: cambie su respuesta o anúlelo.';
  end if;
  insert into public.solicitudes_camiones (envio_id, transportista_id, camiones_pedidos, presentacion, tarifa, tarifa_tipo, moneda, nota, tramo, hasta_id)
  values (e.id, p_transportista, p_camiones,
          case when v_tramo = 1 then coalesce(p_presentacion, e.presentacion) else p_presentacion end,
          p_tarifa, coalesce(p_tarifa_tipo, 'viaje'), coalesce(p_moneda, 'BOB'), nullif(trim(coalesce(p_nota, '')), ''),
          v_tramo, case when v_tramo = 1 then p_hasta end)
  returning id into v_id;
  perform public.asegurar_tramo_transbordo(e.id);
  return v_id;
end $$;

-- Crea la misión del envío (una viva por envío); con transbordo, también su tramo 2.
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
  if v_id is not null then
    perform public.asegurar_tramo_transbordo(e.id);
    return v_id;
  end if;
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
  perform public.asegurar_tramo_transbordo(e.id);
  return v_id;
end $$;

-- Carga un camión (placa y chofer) del transportista de la solicitud, en el tramo de la solicitud.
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
  if s.tramo = 2 then perform public.asegurar_tramo_transbordo(s.envio_id); end if;
  if exists (select 1 from public.asignaciones
              where mision_id = v_mision and etapa <> 'cancelado' and (vehiculo_id = p_vehiculo or conductor_id = p_conductor)) then
    raise exception 'Ese chofer o ese camión ya está en este envío.';
  end if;
  insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, tramo, solicitud_id)
  values (v_mision, s.transportista_id, p_conductor, p_vehiculo, s.tramo, s.id)
  returning id into v_id;
  return v_id;
end $$;

-- Resumen del programa: los camiones pedidos y confirmados cuentan solo el tramo 1 (salida de fábrica).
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
        from public.solicitudes_camiones sc where sc.envio_id = e.id and sc.tramo = 1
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

revoke execute on function
  public.transbordo_de_envio(uuid), public.asegurar_tramo_transbordo(uuid),
  public.pedir_camiones(uuid, uuid, integer, timestamptz, numeric, text, text, text, smallint, uuid)
  from public, anon;
grant execute on function
  public.pedir_camiones(uuid, uuid, integer, timestamptz, numeric, text, text, text, smallint, uuid)
  to authenticated;

-- Reversión de 20270112000100_tipos_tarifa.sql (pedir camiones T2: formas de cobro y tarifario).
-- Se detiene si algún pedido o costo usa una forma de cobro que no sea viaje o tonelada.
-- Se pierde el tarifario por ruta y el porcentaje del aviso.
set search_path = public, extensions;

do $$
begin
  if exists (select 1 from public.solicitudes_camiones where tarifa_tipo not in ('viaje', 'tonelada'))
     or exists (select 1 from public.costos_viaje where tarifa_tipo not in ('viaje', 'tonelada')) then
    raise exception 'Hay pedidos o costos cobrados por bolsa, quintal u otra forma nueva: no se puede revertir sin perderlos.';
  end if;
end $$;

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

create or replace function public.costos_camiones(p_tc numeric)
returns table (
  asignacion_id uuid, mision_id uuid, tramo int, transportista_id uuid, etapa text, toneladas numeric,
  tarifa numeric, tarifa_tipo text, moneda text, origen_tarifa text,
  costo_tarifa_bs numeric, costo_tarifa_usd numeric,
  ajuste numeric, ajuste_moneda text, ajuste_motivo text, ajuste_bs numeric, ajuste_usd numeric,
  costo_bs numeric, costo_usd numeric
) language sql stable security definer
set search_path = public as $$
  with base as (
    select a.id, a.mision_id, coalesce(a.tramo, 1) as tramo, a.transportista_id, a.etapa::text as etapa,
           coalesce(a.toneladas_cargadas, a.toneladas_declaradas) as tn,
           case when d.asignacion_id is not null then d.tarifa
                when s.estado = 'confirmado' and s.tarifa is not null then s.tarifa end as tarifa,
           case when d.asignacion_id is not null then d.tarifa_tipo
                when s.estado = 'confirmado' and s.tarifa is not null then s.tarifa_tipo::text end as tarifa_tipo,
           case when d.asignacion_id is not null then d.moneda
                when s.estado = 'confirmado' and s.tarifa is not null then s.moneda::text end as moneda,
           case when d.asignacion_id is not null then 'directo'
                when s.estado = 'confirmado' and s.tarifa is not null then 'solicitud' end as origen,
           j.monto, j.moneda as j_moneda, j.motivo
      from public.asignaciones a
      left join public.costos_viaje d on d.asignacion_id = a.id
      left join public.solicitudes_camiones s on s.id = a.solicitud_id
      left join public.costos_ajuste j on j.asignacion_id = a.id
     where a.etapa <> 'cancelado'
  ),
  monto as (
    select b.*,
           case when b.tarifa is null then null
                when b.tarifa_tipo = 'tonelada' then b.tarifa * b.tn
                else b.tarifa end as base_moneda
      from base b
  ),
  conv as (
    select m.*,
           m.base_moneda * case when m.moneda = 'USD' then p_tc else 1 end as t_bs,
           m.base_moneda / case when m.moneda = 'USD' then 1 else p_tc end as t_usd,
           m.monto * case when m.j_moneda = 'USD' then p_tc else 1 end as j_bs,
           m.monto / case when m.j_moneda = 'USD' then 1 else p_tc end as j_usd
      from monto m
  )
  select c.id, c.mision_id, c.tramo, c.transportista_id, c.etapa, c.tn,
         c.tarifa, c.tarifa_tipo, c.moneda, c.origen,
         round(c.t_bs, 2), round(c.t_usd, 2),
         c.monto, coalesce(c.j_moneda, 'BOB'), c.motivo, round(c.j_bs, 2), round(c.j_usd, 2),
         case when c.t_bs is null and c.j_bs is null then null else round(coalesce(c.t_bs, 0) + coalesce(c.j_bs, 0), 2) end,
         case when c.t_usd is null and c.j_usd is null then null else round(coalesce(c.t_usd, 0) + coalesce(c.j_usd, 0), 2) end
    from conv c
$$;

create or replace function public.fijar_costo_viaje(
  p_asignacion uuid, p_tarifa numeric, p_tipo text default 'viaje', p_moneda text default 'BOB'
) returns void language plpgsql security definer
set search_path = public as $$
declare
  v_id uuid;
  v_habia boolean;
begin
  if not public.puede_editar() then
    raise exception 'Solo el administrador o logística anotan el costo del flete.' using errcode = '42501';
  end if;
  select id into v_id from public.asignaciones where id = p_asignacion;
  if v_id is null then raise exception 'No existe ese camión.' using errcode = 'P0002'; end if;
  if p_tarifa is not null and (p_tarifa <= 0 or p_tarifa > 1000000) then
    raise exception 'La tarifa debe ser mayor que cero.' using errcode = '23514';
  end if;
  if coalesce(p_tipo, 'viaje') not in ('viaje', 'tonelada') then
    raise exception 'La tarifa es por viaje o por tonelada.' using errcode = '23514';
  end if;
  if coalesce(p_moneda, 'BOB') not in ('BOB', 'USD') then
    raise exception 'La moneda debe ser BOB o USD.' using errcode = '23514';
  end if;
  v_habia := exists (select 1 from public.costos_viaje where asignacion_id = v_id);
  if p_tarifa is null then
    delete from public.costos_viaje where asignacion_id = v_id;
  else
    insert into public.costos_viaje (asignacion_id, tarifa, tarifa_tipo, moneda, actualizado_en, actualizado_por)
    values (v_id, p_tarifa, coalesce(p_tipo, 'viaje'), coalesce(p_moneda, 'BOB'), now(), auth.uid())
    on conflict (asignacion_id) do update
      set tarifa = excluded.tarifa, tarifa_tipo = excluded.tarifa_tipo, moneda = excluded.moneda,
          actualizado_en = now(), actualizado_por = auth.uid();
  end if;
  -- El historial lo ve todo el personal: registra el cambio, no el monto.
  insert into public.eventos (asignacion_id, tipo, origen, ocurrido_en, detalle)
  values (v_id, 'nota', 'despacho', now(),
          jsonb_build_object('motivo', 'costo_viaje',
                             'nota', case when p_tarifa is null then 'Se quitó el costo del viaje.'
                                          when v_habia then 'Se cambió el costo del viaje.'
                                          else 'Se anotó el costo del viaje.' end));
end $$;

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

alter table public.solicitudes_camiones
  drop constraint solicitudes_camiones_tarifa_tipo_fkey,
  add constraint solicitudes_camiones_tarifa_tipo_check check (tarifa_tipo in ('viaje', 'tonelada'));
alter table public.costos_viaje
  drop constraint costos_viaje_tarifa_tipo_fkey,
  add constraint costos_viaje_tarifa_tipo_check check (tarifa_tipo in ('viaje', 'tonelada'));
drop function public.fijar_tarifa_alerta_pct(numeric);
delete from public.configuracion where clave = 'tarifa_alerta_pct';
drop table public.tarifas_ruta;
drop function public.guardar_tipo_tarifa(text, text, numeric, boolean);
drop function public.tipo_tarifa_valido(text);
drop function public.unidades_por_tonelada(text);
drop table public.tipos_tarifa;

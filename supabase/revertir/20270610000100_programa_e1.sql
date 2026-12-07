-- Revierte Programa · Entrega 1 (20270610000100_programa_e1.sql). No borra datos de envíos ni misiones:
-- quita las columnas de cierre con peso previsto y vuelve las funciones a su versión anterior.
set search_path = public, extensions;

drop trigger if exists programa_envios_cancela_mision on public.programa_envios;
drop function if exists public.trg_envio_cancela_mision();

drop trigger if exists asignaciones_estado_envio on public.asignaciones;
create trigger asignaciones_estado_envio
  after insert or delete or update of etapa, toneladas_cargadas, tramo, mision_id on public.asignaciones
  for each row execute function public.trg_asignacion_estado_envio();

drop function if exists public.cerrar_envio_peso_previsto(uuid, text);

create or replace function public.recalcular_estado_pedido(p_pedido uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  p public.pedidos;
  vivos int;
  cumplidos int;
  movidos int;
  nuevo text;
begin
  select * into p from public.pedidos where id = p_pedido for update;
  if p.id is null or p.estado not in ('confirmado', 'en_ejecucion', 'cumplido') then return; end if;
  select count(*) filter (where estado <> 'cancelado'),
         count(*) filter (where estado = 'cumplido'),
         count(*) filter (where estado in ('en_curso', 'cumplido'))
    into vivos, cumplidos, movidos
    from public.programa_envios where pedido_id = p_pedido;
  nuevo := case
    when vivos > 0 and cumplidos = vivos and public.toneladas_programadas(p_pedido) >= p.toneladas * 0.97 then 'cumplido'
    when movidos > 0 then 'en_ejecucion'
    else 'confirmado'
  end;
  if nuevo <> p.estado then
    update public.pedidos set estado = nuevo, actualizado_en = now() where id = p_pedido;
  end if;
end $$;


create or replace function public.envio_cubierto(p_envio uuid)
returns boolean language plpgsql stable security definer
set search_path = public as $$
declare
  e public.programa_envios;
  v_mision uuid := public.mision_de_envio(p_envio);
  v_camiones int;
  v_sin_peso int;
  v_toneladas numeric;
  v_tol numeric;
begin
  select * into e from public.programa_envios where id = p_envio;
  if e.id is null or v_mision is null then return false; end if;
  select count(*), count(*) filter (where toneladas_cargadas is null), coalesce(sum(toneladas_cargadas), 0)
    into v_camiones, v_sin_peso, v_toneladas
    from public.asignaciones
   where mision_id = v_mision and tramo = 1 and etapa <> 'cancelado';
  if v_camiones = 0 then return false; end if;
  -- Salieron todos los camiones necesarios (si faltó peso en alguno, el cumplimiento lo marca «incompleto»).
  if v_camiones >= coalesce(e.camiones_necesarios, public.camiones_estimados(e.toneladas), 1) then return true; end if;
  -- Menos camiones, pero con peso registrado que cubre las toneladas del envío.
  if v_sin_peso = 0 and e.toneladas is not null then
    select coalesce((select (valor #>> '{}')::numeric from public.configuracion where clave = 'otif_tolerancia_pct'), 3) into v_tol;
    return v_toneladas >= e.toneladas * (1 - v_tol / 100);
  end if;
  return false;
end $$;


drop function if exists public.toneladas_despachadas_envio(uuid);
drop function if exists public.camion_pesado(public.asignaciones);

alter table public.programa_envios
  drop column if exists cierre_previsto_en,
  drop column if exists cierre_previsto_por,
  drop column if exists cierre_previsto_causa;

revoke update (toneladas_declaradas) on table public.asignaciones from authenticated;
grant update on table public.asignaciones to authenticated;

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


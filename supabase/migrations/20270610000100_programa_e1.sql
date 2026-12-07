-- =============================================================================
-- Programa · Entrega 1: seguridad y peso real (revisión del 7-dic-2026, aprobada por Ronald).
--
-- C1  resumen_programa aplica el filtro «solo mis clientes» del comercial (antes lo saltaba
--     por ser SECURITY DEFINER y mostraba envíos, OC y costo de flete de todos los clientes).
-- A7  El panel ya no puede cambiar cualquier columna de un camión (asignaciones) por la API:
--     solo «toneladas_declaradas» (tramo 2), la única escritura directa que usa el panel.
--     Peso de balanza, etapas, llegada y ausencia siguen por sus funciones. Alta y baja no cambian.
-- A6  Un envío se da por cubierto solo con camiones PESADOS (ticket o peso bruto). Un camión con
--     peso previsto deja el envío «en curso» hasta registrar la balanza, salvo que el
--     administrador o gerencia lo cierre con «Cerrar con peso previsto» (con causa).
--     El pedido queda «cumplido» con toneladas despachadas (pesadas, o previstas si el envío se
--     cerró así), no con toneladas programadas.
--     Historial: los envíos que hoy están «cumplido» y no cumplirían la regla nueva quedan
--     marcados como cerrados con peso previsto (causa «Cerrado antes de la regla de balanza»),
--     para que nada cerrado se reabra.
-- M3  Al cancelar un envío, su misión sin camiones también se cancela (antes quedaba suelta).
--     Las misiones que ya quedaron sueltas NO se tocan: se listan para revisarlas.
--
-- No borra datos. Reversión: supabase/revertir/20270610000100_programa_e1.sql
-- =============================================================================
set search_path = public, extensions;

-- ---------------------------------------------------------------------------
-- C1. Programa: filtro del comercial
-- ---------------------------------------------------------------------------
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
   where ((p_envio is not null and e.id = p_envio)
      or (p_envio is null and e.estado in ('pendiente', 'en_curso', 'cumplido')
          and coalesce(e.fecha_carga_planificada, e.entrega_vigente) between p_desde and p_hasta))
     -- Entrega 1 (C1): el comercial «solo sus clientes» ve solo lo suyo, igual que en las tablas.
     and (not public.solo_clientes_propios() or public.cliente_propio(p.cliente_id))
   order by coalesce(e.fecha_carga_planificada, e.entrega_vigente), p.codigo, e.numero;
end $$;


-- ---------------------------------------------------------------------------
-- A7. Camiones: sin UPDATE general desde el panel
-- ---------------------------------------------------------------------------
revoke update on table public.asignaciones from authenticated, anon;
grant update (toneladas_declaradas) on table public.asignaciones to authenticated;

-- ---------------------------------------------------------------------------
-- A6. Cierre con peso real
-- ---------------------------------------------------------------------------
alter table public.programa_envios
  add column if not exists cierre_previsto_en timestamptz,
  add column if not exists cierre_previsto_por uuid references public.usuarios (id) on delete set null,
  add column if not exists cierre_previsto_causa text
    check (cierre_previsto_causa is null or length(cierre_previsto_causa) between 3 and 300);
comment on column public.programa_envios.cierre_previsto_en is
  'Entrega 1 Programa: el envío se dio por cumplido con peso previsto (sin ticket de balanza en algún camión).';

-- ¿El camión del tramo 1 tiene peso de balanza?
create or replace function public.camion_pesado(a public.asignaciones)
returns boolean language sql immutable as $$
  select coalesce(nullif(trim(a.ticket_balanza), ''), a.peso_bruto_kg::text) is not null and a.toneladas_cargadas is not null
$$;

create or replace function public.envio_cubierto(p_envio uuid)
returns boolean language plpgsql stable security definer
set search_path = public as $$
declare
  e public.programa_envios;
  v_mision uuid := public.mision_de_envio(p_envio);
  v_camiones int;
  v_sin_balanza int;
  v_toneladas numeric;
  v_tol numeric;
begin
  select * into e from public.programa_envios where id = p_envio;
  if e.id is null or v_mision is null then return false; end if;
  select count(*), count(*) filter (where not public.camion_pesado(a)), coalesce(sum(a.toneladas_cargadas), 0)
    into v_camiones, v_sin_balanza, v_toneladas
    from public.asignaciones a
   where a.mision_id = v_mision and a.tramo = 1 and a.etapa <> 'cancelado';
  if v_camiones = 0 then return false; end if;
  -- Cerrado a mano con peso previsto (administrador o gerencia, con causa).
  if e.cierre_previsto_en is not null then return true; end if;
  -- Todos los camiones que salieron deben tener peso de balanza.
  if v_sin_balanza > 0 then return false; end if;
  -- Salieron los camiones necesarios, todos pesados.
  if v_camiones >= coalesce(e.camiones_necesarios, public.camiones_estimados(e.toneladas), 1) then return true; end if;
  -- Menos camiones, pero el peso de balanza cubre las toneladas del envío (tolerancia de cumplimiento).
  if e.toneladas is not null then
    select coalesce((select (valor #>> '{}')::numeric from public.configuracion where clave = 'otif_tolerancia_pct'), 3) into v_tol;
    return v_toneladas >= e.toneladas * (1 - v_tol / 100);
  end if;
  return false;
end $$;

-- Toneladas despachadas de un envío: pesadas; si se cerró con peso previsto, lo previsto
-- (o las toneladas del envío si un camión no tiene ningún peso).
create or replace function public.toneladas_despachadas_envio(p_envio uuid)
returns numeric language sql stable security definer
set search_path = public as $$
  select case
           when e.cierre_previsto_en is not null then
             coalesce((select sum(coalesce(a.toneladas_cargadas,
                                   e.toneladas / greatest(coalesce(e.camiones_necesarios, public.camiones_estimados(e.toneladas)), 1)))
                         from public.asignaciones a
                        where a.mision_id = public.mision_de_envio(e.id) and a.tramo = 1 and a.etapa <> 'cancelado'), 0)
           else
             coalesce((select sum(a.toneladas_cargadas)
                         from public.asignaciones a
                        where a.mision_id = public.mision_de_envio(e.id) and a.tramo = 1 and a.etapa <> 'cancelado'
                          and public.camion_pesado(a)), 0)
         end
    from public.programa_envios e where e.id = p_envio
$$;

create or replace function public.recalcular_estado_pedido(p_pedido uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  p public.pedidos;
  vivos int;
  cumplidos int;
  movidos int;
  v_despachadas numeric;
  nuevo text;
begin
  select * into p from public.pedidos where id = p_pedido for update;
  if p.id is null or p.estado not in ('confirmado', 'en_ejecucion', 'cumplido') then return; end if;
  select count(*) filter (where estado <> 'cancelado'),
         count(*) filter (where estado = 'cumplido'),
         count(*) filter (where estado in ('en_curso', 'cumplido'))
    into vivos, cumplidos, movidos
    from public.programa_envios where pedido_id = p_pedido;
  select coalesce(sum(public.toneladas_despachadas_envio(id)), 0) into v_despachadas
    from public.programa_envios where pedido_id = p_pedido and estado = 'cumplido';
  nuevo := case
    when vivos > 0 and cumplidos = vivos and v_despachadas >= p.toneladas * 0.97 then 'cumplido'
    when movidos > 0 then 'en_ejecucion'
    else 'confirmado'
  end;
  if nuevo <> p.estado then
    update public.pedidos set estado = nuevo, actualizado_en = now() where id = p_pedido;
  end if;
end $$;

-- Cerrar un envío con peso previsto: administrador o gerencia, con causa. Solo si la misión
-- ya está entregada y lo único que falta es el peso de balanza.
create or replace function public.cerrar_envio_peso_previsto(p_envio uuid, p_causa text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  e public.programa_envios;
  v_etapa public.etapa_envio;
begin
  if not (public.es_administrador() or public.tiene_perfil('gerencia')) then
    raise exception 'Solo el administrador o gerencia cierran un envío con peso previsto.' using errcode = '42501';
  end if;
  select * into e from public.programa_envios where id = p_envio for update;
  if e.id is null then raise exception 'No existe ese envío.'; end if;
  if e.estado <> 'en_curso' then raise exception 'Solo se cierra así un envío en curso.'; end if;
  select etapa into v_etapa from public.misiones where id = public.mision_de_envio(p_envio);
  if v_etapa is distinct from 'entregado' then
    raise exception 'La misión del envío aún no está entregada.';
  end if;
  if coalesce(length(trim(p_causa)), 0) < 3 then
    raise exception 'Escriba la causa (por ejemplo: la balanza no funcionó ese día).';
  end if;
  update public.programa_envios
     set cierre_previsto_en = now(), cierre_previsto_por = auth.uid(), cierre_previsto_causa = trim(p_causa)
   where id = p_envio;
  perform public.recalcular_estado_envio(p_envio);
end $$;

revoke execute on function public.cerrar_envio_peso_previsto(uuid, text) from public, anon;
grant execute on function public.cerrar_envio_peso_previsto(uuid, text) to authenticated;
revoke execute on function public.camion_pesado(public.asignaciones), public.toneladas_despachadas_envio(uuid)
  from public, anon, authenticated;

-- El ticket o el peso bruto también recalculan el envío.
drop trigger if exists asignaciones_estado_envio on public.asignaciones;
create trigger asignaciones_estado_envio
  after insert or delete or update of etapa, toneladas_cargadas, ticket_balanza, peso_bruto_kg, tramo, mision_id
  on public.asignaciones
  for each row execute function public.trg_asignacion_estado_envio();

-- Historial: lo que hoy está «cumplido» y no cumpliría la regla nueva queda como cerrado con peso previsto.
update public.programa_envios e
   set cierre_previsto_en = now(), cierre_previsto_causa = 'Cerrado antes de la regla de balanza (dic-2026)'
 where e.estado = 'cumplido' and e.cierre_previsto_en is null and not public.envio_cubierto(e.id);

-- ---------------------------------------------------------------------------
-- M3. Envío cancelado → su misión sin camiones también se cancela
-- ---------------------------------------------------------------------------
create or replace function public.trg_envio_cancela_mision()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  update public.misiones m set etapa = 'cancelado'
   where m.envio_id = new.id and m.etapa = 'programado'
     and not exists (select 1 from public.asignaciones a where a.mision_id = m.id and a.etapa <> 'cancelado');
  return null;
end $$;
revoke execute on function public.trg_envio_cancela_mision() from public, anon, authenticated;

drop trigger if exists programa_envios_cancela_mision on public.programa_envios;
create trigger programa_envios_cancela_mision
  after update of estado on public.programa_envios
  for each row when (new.estado = 'cancelado' and old.estado is distinct from 'cancelado')
  execute function public.trg_envio_cancela_mision();

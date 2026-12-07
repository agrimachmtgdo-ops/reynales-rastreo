-- =============================================================================
-- Programa · Entrega 2: semáforo confiable (revisión del 7-dic-2026, aprobada por Ronald).
--
-- A2  resumen_programa también devuelve el tramo 2 (El Alto → destino): si el envío va con
--     transbordo y cuántos camiones del tramo 2 se pidieron y confirmaron, con su presentación.
--     Cambia el tipo de retorno: se borra y se vuelve a crear (con el filtro del comercial, E1).
-- A4  confirmar_programa exige la fecha de carga de cada envío planificado.
-- A5  cambiar_fecha_carga mueve también la presentación del envío y de sus pedidos de camiones
--     del tramo 1 (mismos días de diferencia, misma hora). Devuelve a qué transportistas hay que
--     reenviar el mensaje. La presentación del tramo 2 no se mueve (depende del viaje).
-- A1 y A3 son solo de pantalla (camiones que no se presentaron y bloque «Atrasados»).
--
-- No borra datos. Reversión: supabase/revertir/20270612000100_programa_e2.sql
-- =============================================================================
set search_path = public, extensions;

-- ---------------------------------------------------------------------------
-- A2. Programa con el tramo 2
-- ---------------------------------------------------------------------------
drop function if exists public.resumen_programa(date, date, uuid);
create or replace function public.resumen_programa(p_desde date, p_hasta date, p_envio uuid default null)
returns table (
  envio_id uuid, numero smallint, estado text, toneladas numeric,
  fecha_carga date, entrega_vigente date, entrega_comprometida date, presentacion timestamptz, embarque_fecha date,
  pedido_id uuid, pedido_codigo text, orden_compra text, producto text, incoterm text,
  cliente text, destino text, destino_pais text,
  camiones_necesarios integer, camiones_pedidos integer, camiones_confirmados integer,
  camiones_asignados integer, camiones_en_fabrica integer, camiones_ausentes integer,
  mision_id uuid, mision_codigo text, mision_etapa text, costo jsonb,
  transbordo boolean, t2_pedidos integer, t2_confirmados integer, t2_presentacion timestamptz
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
         m.id, m.codigo, m.etapa::text, s.costo,
         public.transbordo_de_envio(e.id) is not null,
         coalesce(t2.pedidos, 0), coalesce(t2.confirmados, 0), t2.presentacion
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
    left join lateral (
      select sum(sc.camiones_pedidos) filter (where sc.estado in ('pedido', 'confirmado'))::int as pedidos,
             sum(sc.camiones_confirmados) filter (where sc.estado = 'confirmado')::int as confirmados,
             min(sc.presentacion) filter (where sc.estado in ('pedido', 'confirmado')) as presentacion
        from public.solicitudes_camiones sc where sc.envio_id = e.id and sc.tramo = 2
    ) t2 on true
   where ((p_envio is not null and e.id = p_envio)
      or (p_envio is null and e.estado in ('pendiente', 'en_curso', 'cumplido')
          and coalesce(e.fecha_carga_planificada, e.entrega_vigente) between p_desde and p_hasta))
     -- Entrega 1 (C1): el comercial «solo sus clientes» ve solo lo suyo, igual que en las tablas.
     and (not public.solo_clientes_propios() or public.cliente_propio(p.cliente_id))
   order by coalesce(e.fecha_carga_planificada, e.entrega_vigente), p.codigo, e.numero;
end $$;

-- ---------------------------------------------------------------------------
-- A4. Fecha de carga obligatoria al confirmar
-- ---------------------------------------------------------------------------
create or replace function public.confirmar_programa(p_pedido uuid)
returns integer language plpgsql security definer
set search_path = public as $$
declare
  p public.pedidos;
  n int;
  sin_fecha text;
begin
  select * into p from public.pedidos where id = p_pedido for update;
  if p.id is null then raise exception 'No existe ese pedido.'; end if;
  if not public.puede_programar(p.cliente_id) then
    raise exception 'Solo el administrador, el comercial del cliente o logística confirman el programa.' using errcode = '42501';
  end if;
  if p.estado not in ('confirmado', 'en_ejecucion') then
    raise exception 'Primero confirme el pedido; después, su programa de envíos.';
  end if;
  select string_agg(numero::text, ', ' order by numero) into sin_fecha
    from public.programa_envios
   where pedido_id = p_pedido and estado = 'planificado' and fecha_carga_planificada is null;
  if sin_fecha is not null then
    raise exception 'Falta la fecha de carga en el envío %: complétela en el programa antes de confirmarlo.', sin_fecha;
  end if;
  update public.programa_envios set estado = 'pendiente', entrega_comprometida = entrega_vigente
   where pedido_id = p_pedido and estado = 'planificado';
  get diagnostics n = row_count;
  if n = 0 then raise exception 'No hay envíos planificados por confirmar.'; end if;
  update public.pedidos set actualizado_en = now() where id = p_pedido;
  return n;
end $$;

-- ---------------------------------------------------------------------------
-- A5. Cambiar la fecha de carga mueve la presentación
-- ---------------------------------------------------------------------------
drop function if exists public.cambiar_fecha_carga(uuid, date, text, text);
create function public.cambiar_fecha_carga(p_envio uuid, p_fecha date, p_causa text, p_nota text default null)
returns text[] language plpgsql security definer
set search_path = public as $$
declare
  e public.programa_envios;
  p public.pedidos;
  v_dias int;
  v_avisar text[];
begin
  select * into e from public.programa_envios where id = p_envio for update;
  if e.id is null then raise exception 'No existe ese envío.'; end if;
  select * into p from public.pedidos where id = e.pedido_id;
  if not public.puede_programar(p.cliente_id) then
    raise exception 'Solo el administrador, el comercial del cliente o logística cambian la fecha de carga.' using errcode = '42501';
  end if;
  if e.estado <> 'pendiente' then
    raise exception 'Solo se corrige la fecha de carga de un envío confirmado que aún no salió. Un envío planificado se cambia en el programa.';
  end if;
  if p_fecha is null then raise exception 'Elija la nueva fecha de carga.'; end if;
  if p_fecha > e.entrega_vigente then
    raise exception 'La fecha de carga no puede ser posterior a la entrega (%). Si la entrega también cambia, reprograme primero.', to_char(e.entrega_vigente, 'DD/MM/YYYY');
  end if;
  if p_fecha is not distinct from e.fecha_carga_planificada then
    raise exception 'No hay cambios: la fecha de carga es la misma.';
  end if;
  if p_causa is null or p_causa not in ('cliente', 'produccion', 'transporte', 'aduana', 'clima_via', 'otra') then
    raise exception 'Elija la causa del cambio.';
  end if;
  if p_causa = 'otra' and coalesce(trim(p_nota), '') = '' then
    raise exception 'Con la causa «Otra», escriba una nota que explique el cambio.';
  end if;
  insert into public.cambios_compromiso (envio_id, tipo, fecha_anterior, fecha_nueva, causa, nota, mueve_compromiso)
  values (p_envio, 'carga', e.fecha_carga_planificada, p_fecha, p_causa, nullif(trim(coalesce(p_nota, '')), ''), false);
  -- Días que se corre la carga (sin fecha anterior, se toma la entrega, como en el Programa).
  v_dias := p_fecha - coalesce(e.fecha_carga_planificada, e.entrega_vigente);
  update public.programa_envios
     set fecha_carga_planificada = p_fecha,
         presentacion = case when presentacion is null then null else presentacion + make_interval(days => v_dias) end
   where id = p_envio;
  -- Pedidos de camiones del tramo 1 vivos: misma hora, mismos días de diferencia.
  with movidas as (
    update public.solicitudes_camiones sc
       set presentacion = sc.presentacion + make_interval(days => v_dias)
     where sc.envio_id = p_envio and sc.tramo = 1 and sc.estado in ('pedido', 'confirmado')
       and sc.presentacion is not null and v_dias <> 0
    returning sc.transportista_id
  )
  select array_agg(distinct t.razon_social order by t.razon_social) into v_avisar
    from public.solicitudes_camiones sc join public.transportistas t on t.id = sc.transportista_id
   where sc.envio_id = p_envio and sc.tramo = 1 and sc.estado in ('pedido', 'confirmado');
  update public.pedidos set actualizado_en = now() where id = p.id;
  return coalesce(v_avisar, array[]::text[]);
end $$;

revoke execute on function public.cambiar_fecha_carga(uuid, date, text, text) from public, anon;
grant execute on function public.cambiar_fecha_carga(uuid, date, text, text) to authenticated;

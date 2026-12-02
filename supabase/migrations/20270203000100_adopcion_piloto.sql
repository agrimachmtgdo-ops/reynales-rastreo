-- =============================================================================
-- Versión 2.0 · Fase 0 · 0.4: tablero de adopción del piloto
-- (diseño aprobado por Ronald el 2026-12-02)
--
--  * Cinco metas nuevas en configuracion (editables por el administrador):
--      meta_adopcion_viajes_pct     100 · envíos del programa con misión creada
--      meta_adopcion_gps_pct         90 · viajes con GPS útil (señal ≥ meta_senal_pct del recorrido)
--      meta_adopcion_ticket_pct      95 · camiones del tramo 1 con ticket de balanza
--      meta_adopcion_prueba_pct      90 · camiones entregados con prueba de entrega completa
--      meta_adopcion_documentos_pct 100 · misiones con documentos de salida completos al salir
--  * metas_adopcion(): las cinco metas, para el personal.
--  * fijar_metas_adopcion(...): solo el administrador.
--  * adopcion_piloto(desde, hasta): datos por camión y por envío para el tablero. Solo lectura;
--    la ven administración, logística y gerencia (puede_ver_costos), no el comercial.
--
-- No borra ni modifica datos existentes. No agrega valores a ningún enum.
-- Reversión: supabase/revertir/20270203000100_adopcion_piloto.sql
-- =============================================================================
set search_path = public, extensions;

insert into public.configuracion (clave, valor) values
  ('meta_adopcion_viajes_pct', '100'),
  ('meta_adopcion_gps_pct', '90'),
  ('meta_adopcion_ticket_pct', '95'),
  ('meta_adopcion_prueba_pct', '90'),
  ('meta_adopcion_documentos_pct', '100')
on conflict (clave) do nothing;

create or replace function public.metas_adopcion()
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  function_result jsonb;
begin
  if not public.es_personal() then
    raise exception 'Solo el personal ve las metas.' using errcode = '42501';
  end if;
  select jsonb_build_object(
    'viajes_pct', coalesce(max((valor #>> '{}')::numeric) filter (where clave = 'meta_adopcion_viajes_pct'), 100),
    'gps_pct', coalesce(max((valor #>> '{}')::numeric) filter (where clave = 'meta_adopcion_gps_pct'), 90),
    'ticket_pct', coalesce(max((valor #>> '{}')::numeric) filter (where clave = 'meta_adopcion_ticket_pct'), 95),
    'prueba_pct', coalesce(max((valor #>> '{}')::numeric) filter (where clave = 'meta_adopcion_prueba_pct'), 90),
    'documentos_pct', coalesce(max((valor #>> '{}')::numeric) filter (where clave = 'meta_adopcion_documentos_pct'), 100),
    'senal_viaje_pct', coalesce(max((valor #>> '{}')::numeric) filter (where clave = 'meta_senal_pct'), 80))
    into function_result
    from public.configuracion
   where clave like 'meta_adopcion_%' or clave = 'meta_senal_pct';
  return function_result;
end $$;

create or replace function public.fijar_metas_adopcion(
  p_viajes numeric, p_gps numeric, p_ticket numeric, p_prueba numeric, p_documentos numeric
) returns void language plpgsql security definer
set search_path = public as $$
begin
  if not public.es_administrador() then
    raise exception 'Solo el administrador cambia las metas del piloto.' using errcode = '42501';
  end if;
  if p_viajes is null or p_gps is null or p_ticket is null or p_prueba is null or p_documentos is null
     or least(p_viajes, p_gps, p_ticket, p_prueba, p_documentos) < 50
     or greatest(p_viajes, p_gps, p_ticket, p_prueba, p_documentos) > 100 then
    raise exception 'Las metas del piloto deben estar entre 50 y 100 %%.';
  end if;
  insert into public.configuracion (clave, valor, actualizado_en) values
    ('meta_adopcion_viajes_pct', to_jsonb(p_viajes), now()),
    ('meta_adopcion_gps_pct', to_jsonb(p_gps), now()),
    ('meta_adopcion_ticket_pct', to_jsonb(p_ticket), now()),
    ('meta_adopcion_prueba_pct', to_jsonb(p_prueba), now()),
    ('meta_adopcion_documentos_pct', to_jsonb(p_documentos), now())
  on conflict (clave) do update set valor = excluded.valor, actualizado_en = now();
end $$;

-- Camiones que salieron en el período (tramo 1 de fábrica; tramo 2 o 3 del transbordo) y envíos
-- del programa con fecha de carga en el período. Fechas de Bolivia (UTC-4).
create or replace function public.adopcion_piloto(p_desde date, p_hasta date)
returns jsonb language plpgsql stable security definer
set search_path = public, extensions as $$
declare
  v_ini timestamptz := (p_desde::timestamp at time zone 'America/La_Paz');
  v_fin timestamptz := ((p_hasta + 1)::timestamp at time zone 'America/La_Paz');
  v_hueco constant interval := interval '15 minutes';
  v_camiones jsonb;
  v_envios jsonb;
begin
  if not public.puede_ver_costos() then
    raise exception 'El tablero de adopción es para administración, logística y gerencia.' using errcode = '42501';
  end if;
  if p_desde is null or p_hasta is null or p_hasta < p_desde or p_hasta - p_desde > 120 then
    raise exception 'Elija un período de hasta 120 días.';
  end if;

  with salidas as (
    select a.id, min(e.ocurrido_en) as salida
      from public.asignaciones a
      join public.eventos e on e.asignacion_id = a.id and e.tipo = 'cambio_etapa'
     where a.etapa <> 'cancelado'
       and ((coalesce(a.tramo, 1) = 1 and e.etapa_nueva in ('cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera', 'entregado'))
         or (coalesce(a.tramo, 1) > 1 and e.etapa_nueva in ('en_ruta', 'en_frontera', 'cruzo_frontera', 'entregado')))
     group by a.id
    having min(e.ocurrido_en) >= v_ini and min(e.ocurrido_en) < v_fin
  ),
  camiones as (
    select a.id, a.mision_id, m.codigo as mision, coalesce(a.tramo, 1) as tramo, public.ultimo_tramo(a.mision_id) as ultimo,
           a.transportista_id, t.razon_social as transportista, v.placa, co.nombre as chofer, co.telefono,
           a.etapa::text as etapa, s.salida,
           (select min(e.ocurrido_en) from public.eventos e
             where e.asignacion_id = a.id and e.tipo = 'cambio_etapa' and e.etapa_nueva = 'entregado') as fin,
           (a.ticket_balanza is not null and a.toneladas_cargadas is not null) as con_ticket,
           p.asignacion_id is not null as con_prueba,
           (p.foto_guia is not null and not p.sin_guia) as prueba_con_foto
      from salidas s
      join public.asignaciones a on a.id = s.id
      join public.misiones m on m.id = a.mision_id
      join public.transportistas t on t.id = a.transportista_id
      left join public.vehiculos v on v.id = a.vehiculo_id
      left join public.conductores co on co.id = a.conductor_id
      left join public.pruebas_entrega p on p.asignacion_id = a.id
     where m.etapa <> 'cancelado'
  ),
  medidos as (
    select c.*,
      extract(epoch from (coalesce(c.fin, now()) - c.salida)) / 60 as minutos_viaje,
      coalesce((
        select sum(extract(epoch from g.hueco) / 60)
          from (
            select lead(x.t) over (order by x.t) - x.t as hueco
              from (select c.salida as t
                    union all
                    select po.capturado_en from public.posiciones po
                     where po.asignacion_id = c.id and not po.simulada
                       and po.capturado_en > c.salida and po.capturado_en < coalesce(c.fin, now())
                    union all
                    select coalesce(c.fin, now())) x
          ) g
         where g.hueco > v_hueco
      ), 0) as minutos_sin_senal
      from camiones c
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', id, 'mision_id', mision_id, 'mision', mision, 'tramo', tramo, 'ultimo', ultimo,
           'transportista_id', transportista_id, 'transportista', transportista, 'placa', placa,
           'chofer', chofer, 'telefono', telefono, 'etapa', etapa, 'salida', salida, 'fin', fin,
           'minutos_viaje', round(greatest(minutos_viaje, 0)::numeric, 1),
           'minutos_sin_senal', round(minutos_sin_senal::numeric, 1),
           'con_ticket', con_ticket, 'con_prueba', con_prueba, 'prueba_con_foto', prueba_con_foto)
         order by salida), '[]'::jsonb)
    into v_camiones
    from medidos;

  select coalesce(jsonb_agg(jsonb_build_object(
           'id', e.id, 'pedido', pe.codigo, 'cliente', cl.razon_social, 'numero', e.numero,
           'fecha_carga', e.fecha_carga_planificada, 'toneladas', e.toneladas, 'estado', e.estado,
           'mision_id', mi.id, 'mision', mi.codigo)
         order by e.fecha_carga_planificada, pe.codigo, e.numero), '[]'::jsonb)
    into v_envios
    from public.programa_envios e
    join public.pedidos pe on pe.id = e.pedido_id
    join public.clientes cl on cl.id = pe.cliente_id
    left join public.misiones mi on mi.id = public.mision_de_envio(e.id)
   where e.estado <> 'cancelado' and pe.estado <> 'cancelado'
     and e.fecha_carga_planificada between p_desde and p_hasta;

  return jsonb_build_object('camiones', v_camiones, 'envios', v_envios);
end $$;

revoke execute on function public.metas_adopcion(),
  public.fijar_metas_adopcion(numeric, numeric, numeric, numeric, numeric),
  public.adopcion_piloto(date, date) from public, anon;
grant execute on function public.metas_adopcion(),
  public.fijar_metas_adopcion(numeric, numeric, numeric, numeric, numeric),
  public.adopcion_piloto(date, date) to authenticated;

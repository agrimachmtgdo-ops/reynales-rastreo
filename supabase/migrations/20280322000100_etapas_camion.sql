-- Camión sin registro en planta (caso 6273PFK) · Entrega 1: barra de etapas del camión, llegada a planta por
-- logística, almacén o producción (con quién la marcó) y alarmas de camión atascado.
--   1. asignaciones.llegada_fabrica_por: quién marcó la llegada a planta.
--   2. registrar_llegada: también producción; guarda quién la marcó.
--   3. etapas_camion(uuid[]): datos de las etapas de cada camión para la barra (horas y nombres, sin montos),
--      para todo el personal (almacén y producción no leen las solicitudes a transportistas).
--   4. Plazos en configuracion: camion_sin_llegada_h = 3, carga_sin_cerrar_h = 8, carga_sin_cerrar_gerencia_h = 24.
--   5. Alarmas: camion_sin_llegada, carga_sin_cerrar, carga_sin_cerrar_gerencia, camiones_dia_incompletos
--      (fuente interna despacho_alarmas_fuentes, agregada al final de alarmas_fuentes).

-- 1. Quién marcó la llegada ------------------------------------------------------------------------------------------
alter table public.asignaciones
  add column if not exists llegada_fabrica_por uuid references public.usuarios (id) on delete set null;
comment on column public.asignaciones.llegada_fabrica_por is 'Quién marcó la llegada a planta (logística, almacén o producción).';

-- 2. Llegada a planta: logística, almacén o producción ---------------------------------------------------------------
create or replace function public.registrar_llegada(p_asignacion uuid, p_momento timestamptz default now())
returns void language plpgsql security definer set search_path = public as $$
declare
  a public.asignaciones;
  v_momento timestamptz := least(coalesce(p_momento, now()), now());
begin
  if not (public.puede_cargar() or public.tiene_perfil('produccion')) then
    raise exception 'Solo logística, almacén, producción o el administrador registran llegadas.' using errcode = '42501';
  end if;
  select * into a from public.asignaciones where id = p_asignacion for update;
  if a.id is null then raise exception 'No existe ese camión.'; end if;
  if a.etapa = 'cancelado' then raise exception 'El camión está anulado.'; end if;
  if a.tramo <> 1 then raise exception 'La llegada a fábrica es solo para camiones del primer tramo.'; end if;
  if a.etapa <> 'programado' and a.llegada_fabrica is not null then
    raise exception 'El camión ya salió de fábrica: la hora de llegada no se cambia.';
  end if;
  if v_momento < now() - interval '3 days' then raise exception 'La hora de llegada no puede ser de hace más de 3 días.'; end if;
  update public.asignaciones set llegada_fabrica = v_momento, llegada_fabrica_por = auth.uid() where id = a.id;
end $$;
revoke execute on function public.registrar_llegada(uuid, timestamptz) from public, anon;
grant execute on function public.registrar_llegada(uuid, timestamptz) to authenticated;

-- 3. Datos de la barra de etapas -------------------------------------------------------------------------------------
-- Una fila por camión pedido (máximo 200). Sin montos: solo si hay tarifa. Respeta «solo clientes propios».
-- Salida: primer «en ruta» o posterior; si no hay, el «cargado» (misma regla que salidaDeEventos del panel).
create or replace function public.etapas_camion(p_ids uuid[])
returns table (
  asignacion_id uuid, tramo smallint, etapa text, asignado_en timestamptz,
  solicitud_en timestamptz, solicitud_por text, respondida_en timestamptz, solicitud_estado text, con_tarifa boolean,
  presentacion timestamptz,
  llegada_en timestamptz, llegada_por text,
  inspeccion_en timestamptz, inspeccion_resultado text, inspeccion_por text,
  liberado_en timestamptz, liberado_por text,
  lotes integer, cuadrilla boolean, inicio_carga timestamptz, fin_carga timestamptz, con_ticket boolean, con_precinto boolean,
  salida_en timestamptz, salida_origen text, salida_por text,
  transbordo_llegada_en timestamptz, recepcion_en timestamptz, recepcion_conforme boolean,
  entrega_en timestamptz, entrega_origen text,
  app_activa boolean
)
language sql stable security definer
set search_path = public, pg_temp as $$
  select a.id, coalesce(a.tramo, 1)::smallint, a.etapa::text, a.creado_en,
         s.creado_en, us.nombre, s.respondido_en, s.estado, (s.tarifa is not null),
         coalesce(s.presentacion, e.presentacion),
         a.llegada_fabrica, ul.nombre,
         i.realizada_en, i.resultado::text, coalesce(i.inspector_nombre, ui.nombre),
         a.liberado_en, ulb.nombre,
         (select count(*)::int from public.cargas_lote cl where cl.asignacion_id = a.id),
         (a.cuadrilla_id is not null), a.inicio_carga, a.fin_carga,
         (nullif(btrim(a.ticket_balanza), '') is not null), (nullif(btrim(a.precinto), '') is not null),
         sal.ocurrido_en, sal.origen, usal.nombre,
         a.llegada_transbordo, rt.registrada_en, rt.conforme_chofer,
         coalesce(pe.registrada_en, ent.ocurrido_en), coalesce(pe.origen::text, ent.origen),
         (a.tel_estado_en is not null or a.ultima_senal is not null)
    from public.asignaciones a
    join public.misiones m on m.id = a.mision_id
    left join public.programa_envios e on e.id = m.envio_id
    left join public.solicitudes_camiones s on s.id = a.solicitud_id
    left join public.usuarios us on us.id = s.creado_por
    left join public.usuarios ul on ul.id = a.llegada_fabrica_por
    left join public.usuarios ulb on ulb.id = a.liberado_por
    left join lateral (
      select x.realizada_en, x.resultado, x.inspector_nombre, x.inspector_id
        from public.inspecciones_camion x where x.asignacion_id = a.id order by x.realizada_en desc limit 1
    ) i on true
    left join public.usuarios ui on ui.id = i.inspector_id
    left join lateral (
      select ev.ocurrido_en, ev.origen::text as origen, ev.registrado_por
        from public.eventos ev
       where ev.asignacion_id = a.id and ev.tipo = 'cambio_etapa'
         and ev.etapa_nueva::text = any (case when coalesce(a.tramo, 1) = 1
               then array['cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera', 'entregado']
               else array['en_ruta', 'en_frontera', 'cruzo_frontera', 'entregado'] end)
       order by (ev.etapa_nueva::text = 'cargado'), ev.ocurrido_en
       limit 1
    ) sal on true
    left join public.usuarios usal on usal.id = sal.registrado_por
    left join lateral (
      select r.registrada_en, r.conforme_chofer from public.recepciones_transbordo r
       where r.asignacion_id = a.id order by r.registrada_en desc limit 1
    ) rt on true
    left join lateral (
      select p.registrada_en, p.origen from public.pruebas_entrega p
       where p.asignacion_id = a.id order by p.registrada_en limit 1
    ) pe on true
    left join lateral (
      select ev.ocurrido_en, ev.origen::text as origen from public.eventos ev
       where ev.asignacion_id = a.id and ev.tipo = 'cambio_etapa' and ev.etapa_nueva::text = 'entregado'
       order by ev.ocurrido_en limit 1
    ) ent on true
   where a.id = any (p_ids[1:200])
     and public.es_personal()
     and (not public.solo_clientes_propios() or public.asignacion_propia(a.id))
$$;
revoke all on function public.etapas_camion(uuid[]) from public, anon;
grant execute on function public.etapas_camion(uuid[]) to authenticated;

-- 4. Plazos ---------------------------------------------------------------------------------------------------------
insert into public.configuracion (clave, valor) values
  ('camion_sin_llegada_h', '3'::jsonb),
  ('carga_sin_cerrar_h', '8'::jsonb),
  ('carga_sin_cerrar_gerencia_h', '24'::jsonb)
on conflict (clave) do nothing;

-- 5. Alarmas ---------------------------------------------------------------------------------------------------------
insert into public.alarma_tipos (tipo, nombre, nivel, area, perfiles, cierre, plazo_min, rapida, orden) values
  ('camion_sin_llegada',        'Camión sin llegada a planta tras la presentación', 'decidir',  'almacen', '{logistica,almacen}', 'origen', null, true,  66),
  ('carga_sin_cerrar',          'Camión en planta sin cerrar la carga',            'decidir',  'almacen', '{almacen,logistica}', 'origen', null, true,  67),
  ('carga_sin_cerrar_gerencia', 'Camión un día en planta sin cerrar la carga',     'escalada', 'almacen', '{gerencia}',          'origen', null, true,  68),
  ('camiones_dia_incompletos',  'Camiones del día con registro incompleto',        'resumen',  'almacen', '{gerencia}',          'origen', null, false, 69)
on conflict (tipo) do nothing;

create or replace function public.despacho_alarmas_fuentes(p_todas boolean default false)
returns table (tipo text, ref_id text, titulo text, detalle text, quien text, enlace text, desde timestamptz, datos jsonb)
language sql stable security definer
set search_path = public, pg_temp as $$
  with camiones as (
    select a.id, a.mision_id, a.llegada_fabrica, a.fin_carga, a.liberado_en, a.etapa,
           coalesce(s.presentacion, e.presentacion) as presentacion,
           coalesce(v.placa, 'Sin placa') as placa, m.codigo, c.razon_social as cliente
      from public.asignaciones a
      join public.misiones m on m.id = a.mision_id
      left join public.programa_envios e on e.id = m.envio_id
      left join public.solicitudes_camiones s on s.id = a.solicitud_id
      left join public.vehiculos v on v.id = a.vehiculo_id
      left join public.clientes c on c.id = m.cliente_id
     where coalesce(a.tramo, 1) = 1 and a.etapa = 'programado'
  )
  -- Presentación vencida hace más de N horas (3) y nadie marcó la llegada (últimos 7 días).
  select 'camion_sin_llegada', x.id::text,
         'Camión sin llegada a planta · ' || x.placa,
         coalesce(x.cliente, 'Sin cliente') || ' · ' || x.codigo || ' · presentación ' || to_char(x.presentacion at time zone 'America/La_Paz', 'DD/MM HH24:MI')
           || '. ¿Llegó, cargó o no se presentó?',
         null::text, '/almacen/' || x.id, x.presentacion, jsonb_build_object('mision_id', x.mision_id)
    from camiones x
   where x.llegada_fabrica is null and x.presentacion is not null
     and x.presentacion < now() - make_interval(hours => public.config_entero('camion_sin_llegada_h', 3))
     and x.presentacion > now() - interval '7 days'
  union all
  -- En planta más de N horas (8) sin cerrar la carga ni liberar.
  select 'carga_sin_cerrar', k.id::text,
         'Carga sin cerrar · ' || k.placa,
         coalesce(k.cliente, 'Sin cliente') || ' · ' || k.codigo || ' · llegó ' || to_char(k.llegada_fabrica at time zone 'America/La_Paz', 'DD/MM HH24:MI')
           || '. Cierre la carga o avise si ya salió.',
         null::text, '/almacen/' || k.id, k.llegada_fabrica, jsonb_build_object('mision_id', k.mision_id)
    from camiones k
   where k.llegada_fabrica is not null and k.fin_carga is null and k.liberado_en is null
     and k.llegada_fabrica < now() - make_interval(hours => public.config_entero('carga_sin_cerrar_h', 8))
  union all
  -- Lo mismo a gerencia pasadas N horas (24).
  select 'carga_sin_cerrar_gerencia', k.id::text,
         'Un día sin cerrar la carga · ' || k.placa,
         coalesce(k.cliente, 'Sin cliente') || ' · ' || k.codigo || ' · llegó ' || to_char(k.llegada_fabrica at time zone 'America/La_Paz', 'DD/MM HH24:MI'),
         null::text, '/almacen/' || k.id, k.llegada_fabrica, jsonb_build_object('mision_id', k.mision_id)
    from camiones k
   where k.llegada_fabrica is not null and k.fin_carga is null and k.liberado_en is null
     and k.llegada_fabrica < now() - make_interval(hours => public.config_entero('carga_sin_cerrar_gerencia_h', 24))
  union all
  -- Revisión de las 20:00 (La Paz): camiones con presentación hoy que siguen sin llegada o sin carga cerrada.
  select 'camiones_dia_incompletos', to_char(now() at time zone 'America/La_Paz', 'YYYY-MM-DD'),
         'Camiones de hoy con registro incompleto (' || count(*) || ')',
         string_agg(k.placa || case when k.llegada_fabrica is null then ' (sin llegada)' else ' (sin cerrar)' end, ', ' order by k.presentacion),
         null::text, '/almacen', min(k.presentacion), '{}'::jsonb
    from camiones k
   where (now() at time zone 'America/La_Paz')::time >= time '20:00'
     and (k.presentacion at time zone 'America/La_Paz')::date = (now() at time zone 'America/La_Paz')::date
     and k.fin_carga is null and k.liberado_en is null
  having count(*) > 0
$$;
revoke all on function public.despacho_alarmas_fuentes(boolean) from public, anon, authenticated;

-- Fuentes del centro de alarmas (copia de 20280319000100 + camiones atascados al final) -------------------------------
create or replace function public.alarmas_fuentes(p_todas boolean default false)
returns table (tipo text, ref_id text, titulo text, detalle text, quien text, enlace text, desde timestamptz, datos jsonb)
language sql stable security definer
set search_path = public as $$
  -- Las de siempre, menos «sin contacto» y «fuera de ruta» de camiones detenidos en un bloqueo registrado,
  -- y menos la diferencia de estiba de la base (abajo va la que cuenta solo diferencias distintas de cero).
  select f.* from public.alarmas_fuentes_base(p_todas) f
   where not (f.tipo in ('sin_contacto', 'sin_contacto_aviso', 'desvio_ruta')
              and exists (select 1 from public.asignaciones a where a.id::text = f.ref_id and a.bloqueo_id is not null))
     and f.tipo <> 'estiba_diferencias'
  union all
  -- El chofer avisó un bloqueo (Avisar demora → Bloqueo de ruta) y despacho todavía no lo confirmó.
  select 'bloqueo_reportado', a.id::text,
         'El chofer avisó un bloqueo · ' || coalesce(v.placa, 'camión'),
         concat_ws(' · ', c.nombre, m.codigo, cl.razon_social),
         null::text, '/misiones/bloqueos?camion=' || a.id, a.demora_desde, '{}'::jsonb
    from public.asignaciones a
    join public.misiones m on m.id = a.mision_id
    left join public.vehiculos v on v.id = a.vehiculo_id
    left join public.conductores c on c.id = a.conductor_id
    left join public.clientes cl on cl.id = m.cliente_id
   where a.demora_motivo = 'bloqueo' and a.demora_hasta > now() and a.bloqueo_id is null
     and a.etapa in ('cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera')
  union all
  -- Bloqueo abierto hace más de 24 horas: aviso a gerencia.
  select 'bloqueo_largo', b.id::text,
         'Bloqueo de ruta hace ' || floor(extract(epoch from now() - b.inicio) / 3600)::int || ' h · ' || b.lugar,
         concat_ws(' · ', case b.causa when 'social' then 'Bloqueo social' when 'clima' then 'Clima o camino cerrado'
                                       when 'frontera' then 'Frontera o aduana cerrada' else 'Otra causa' end,
                   (select count(*) from public.bloqueo_camiones bc where bc.bloqueo_id = b.id and bc.hasta is null) || ' camiones detenidos'),
         null::text, '/misiones/bloqueos', b.inicio,
         jsonb_build_object('horas', floor(extract(epoch from now() - b.inicio) / 3600)::int)
    from public.bloqueos b
   where b.fin is null
     and b.inicio < now() - make_interval(hours => public.config_entero('bloqueo_aviso_gerencia_h', 24))
  union all
  -- C0 · Pasaron 9 días sin guardar una semana nueva de la SUNAT (lo que no se guarda se pierde).
  select 'mercado_crudo_atrasado', coalesce(x.semana, 'sin_crudos'),
         'Semanas de la SUNAT sin guardar hace ' || floor(extract(epoch from now() - x.desde) / 86400)::int || ' días',
         case when x.semana is null then 'Todavía no se guardó ninguna semana.'
              else 'La última semana guardada es la del ' || substr(x.semana, 1, 2) || ' al ' || substr(x.semana, 3, 2) || '/'
                   || substr(x.semana, 5, 2) || '/20' || substr(x.semana, 7, 2) || '.' end
           || ' La SUNAT solo publica unas 8 semanas: revise la lectura de Aduanet.',
         null::text, '/precios/mercado', x.desde + interval '9 days',
         jsonb_build_object('semana', x.semana)
    from public.mercado_crudo_atraso() x
   where p_todas and x.atrasado
  union all
  -- C0 · El crudo de un archivo falló demasiadas veces: la función ya no lo reintenta sola.
  select 'mercado_crudo_fallido', f.archivo,
         'Crudo de la SUNAT que no se pudo guardar · ' || f.archivo,
         'Falló ' || f.fallos || ' veces y ya no se reintenta solo. Último error: ' || coalesce(f.ultimo_error, 'sin detalle')
           || ' · La SUNAT lo deja publicado unas 8 semanas. Para reintentar: select public.mercado_crudo_reintentar('''
           || f.archivo || ''');',
         null::text, '/precios/mercado', f.ultimo_intento,
         jsonb_build_object('semana', f.semana, 'fallos', f.fallos)
    from public.mercado_crudo_fallos f
   where p_todas
     and f.fallos >= public.config_entero('mercado_crudo_max_fallos', 3)
     and not exists (select 1 from public.mercado_crudos c where c.fuente = f.fuente and lower(c.archivo) = f.archivo)
     and public.mercado_semana_orden(f.semana) >= to_char((now() at time zone 'America/La_Paz') - interval '70 days', 'YYMMDD')
  union all
  -- I3: camiones de una semana de estiba ya cerrada que cambiaron después y SÍ cambian el pago.
  select 'estiba_diferencias', le.cuadrilla_id || ':' || le.semana,
         'Diferencia de estiba · ' || c.nombre,
         'Semana del ' || to_char(le.semana, 'DD/MM') || ' · ' || count(*)
           || case when count(*) = 1 then ' camión con diferencia' else ' camiones con diferencia' end,
         null::text, '/almacen/estiba', (le.semana + time '00:00') at time zone 'America/La_Paz', '{}'::jsonb
    from public.lineas_estiba le
    join public.cuadrillas c on c.id = le.cuadrilla_id
   where p_todas and le.revisar and public.diferencia_linea_estiba(le.id) <> 0
   group by le.cuadrilla_id, le.semana, c.nombre
  union all
  -- C1: semana terminada (lunes a domingo) con cuadrillas externas que cargaron y no se cerró ni se pagó.
  select 'estiba_semana_sin_cerrar', s.semana::text,
         'Estiba sin cerrar · semana del ' || to_char(s.semana, 'DD/MM'),
         string_agg(distinct s.nombre, ', ') || ' · ' || count(distinct s.asig)
           || case when count(distinct s.asig) = 1 then ' camión' else ' camiones' end,
         null::text, '/almacen/estiba?semana=' || s.semana, ((s.semana + 7) + time '00:00') at time zone 'America/La_Paz', '{}'::jsonb
    from (
      select public.semana_estiba(a.fin_carga) as semana, c.id as cua, c.nombre, a.id as asig, public.fecha_estiba(a.fin_carga) as dia
        from public.asignaciones a
        cross join lateral (values (a.cuadrilla_id), (a.cuadrilla_relevo_id)) x(cua)
        join public.cuadrillas c on c.id = x.cua
       where a.fin_carga is not null and a.fin_carga > now() - interval '120 days'
         and coalesce(a.tramo, 1) = 1 and a.etapa <> 'cancelado'
    ) s
   where s.semana + 7 <= public.fecha_estiba(now())
     and public.tipo_cuadrilla_en(s.cua, s.dia) <> 'planta'
     and not exists (select 1 from public.liquidaciones_estiba l where l.semana = s.semana and l.cuadrilla_id = s.cua)
     and not exists (select 1 from public.pagos_estiba pg where pg.semana = s.semana and pg.cuadrilla_id = s.cua and pg.anulado_en is null)
   group by s.semana
  union all
  -- C1: camiones con la carga cerrada y sin cuadrilla de estiba (una alarma por semana).
  select 'estiba_sin_cuadrilla', public.semana_estiba(a.fin_carga)::text,
         'Camiones sin cuadrilla de estiba · semana del ' || to_char(public.semana_estiba(a.fin_carga), 'DD/MM'),
         count(*) || case when count(*) = 1 then ' camión: ' else ' camiones: ' end
           || string_agg(coalesce(v.placa, m.codigo), ', ' order by a.fin_carga),
         null::text, '/almacen/estiba?semana=' || public.semana_estiba(a.fin_carga), min(a.fin_carga), '{}'::jsonb
    from public.asignaciones a
    join public.misiones m on m.id = a.mision_id
    left join public.vehiculos v on v.id = a.vehiculo_id
   where a.fin_carga is not null and a.fin_carga > now() - interval '120 days'
     and coalesce(a.tramo, 1) = 1 and a.etapa <> 'cancelado' and a.cuadrilla_id is null
   group by public.semana_estiba(a.fin_carga)
  union all
  -- I5: presentación cargada por una cuadrilla externa sin tarifa para ese día (el monto saldría en cero).
  select 'estiba_sin_tarifa', s.presentacion,
         'Falta la tarifa de estiba · ' || case s.presentacion when 'saco_50' then 'saco de 50 kg' when 'saco_40' then 'saco de 40 kg'
                                                              when 'big_bag_1200' then 'big bag' when 'granel' then 'granel'
                                                              else s.presentacion end,
         count(distinct s.asig) || case when count(distinct s.asig) = 1 then ' camión cargado' else ' camiones cargados' end
           || ' desde el ' || to_char(min(s.dia), 'DD/MM') || ' sin tarifa',
         null::text, '/almacen/estiba?vista=tarifas', min(s.fin_carga), '{}'::jsonb
    from (
      select a.id as asig, a.fin_carga, public.fecha_estiba(a.fin_carga) as dia, x.cuadrilla_id as cua, x.presentacion, x.cantidad
        from public.asignaciones a
        cross join lateral public.reparto_estiba(a.id) x
       where a.fin_carga is not null and a.fin_carga > now() - interval '120 days'
         and coalesce(a.tramo, 1) = 1 and a.etapa <> 'cancelado'
    ) s
   where s.cua is not null and s.cantidad > 0
     and public.tipo_cuadrilla_en(s.cua, s.dia) <> 'planta'
     and public.tarifa_estiba_en(s.presentacion, null, s.dia) is null
     and not exists (select 1 from public.liquidaciones_estiba l where l.semana = public.semana_estiba(s.fin_carga) and l.cuadrilla_id = s.cua)
   group by s.presentacion
  union all
  -- K3 · Cobranzas: anticipados despachados sin pago, cuotas que vencen en 48 h y cuotas sin fecha con carga despachada.
  select k.* from public.cxc_alarmas_fuentes() k
  union all
  -- IoT: falla de motor de una extrusora y mantenimiento por vencer con horas del ESP32.
  select i.* from public.iot_alarmas_fuentes(p_todas) i
  union all
  -- Camión sin registro en planta: sin llegada tras la presentación, carga sin cerrar y revisión de las 20:00.
  select d.* from public.despacho_alarmas_fuentes(p_todas) d
$$;
revoke all on function public.alarmas_fuentes(boolean) from public, anon, authenticated;

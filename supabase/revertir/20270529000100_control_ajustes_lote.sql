-- Reversión de 20270529000100_control_ajustes_lote (L1): vuelve al ajuste libre de 20270121000100 y a las fuentes
-- del Centro de alarmas de WhatsApp P1 (20270528000100).
-- No se pierde nada: las solicitudes y las correcciones quedan copiadas en respaldo_ajustes_lote_l1 y
-- respaldo_correcciones_lote_l1, y cada corrección ya hecha pasa a ser un ajuste «otro» con el mismo kg.

-- ── Respaldo ────────────────────────────────────────────────────────────────────────────────
create table if not exists public.respaldo_ajustes_lote_l1 as table public.ajustes_lote_solicitudes;
create table if not exists public.respaldo_correcciones_lote_l1 as
  select id, lote_id, tipo, motivo_tipo, unidades, kg, motivo, registrado_por, creado_en, corrige_id, aprobado_por
    from public.movimientos_lote where corrige_id is not null or aprobado_por is not null;
alter table public.respaldo_ajustes_lote_l1 enable row level security;
alter table public.respaldo_correcciones_lote_l1 enable row level security;
revoke all on public.respaldo_ajustes_lote_l1, public.respaldo_correcciones_lote_l1 from anon, authenticated;

-- ── Centro de alarmas ───────────────────────────────────────────────────────────────────────
create or replace function public.alarmas_fuentes(p_todas boolean default false)
returns table (tipo text, ref_id text, titulo text, detalle text, quien text, enlace text, desde timestamptz, datos jsonb)
language sql stable security definer
set search_path = public as $$
  -- Emergencia del chofer (activa hasta que despacho la marca atendida).
  select 'emergencia_chofer', a.id::text,
         'Emergencia marcada por el chofer · ' || coalesce(v.placa, 'camión'),
         concat_ws(' · ', c.nombre, m.codigo, cl.razon_social, coalesce(a.emergencia_motivo, 'sin motivo')),
         null::text, '/misiones/' || m.id, a.emergencia_en,
         jsonb_build_object('motivo', a.emergencia_motivo)
    from public.asignaciones a
    join public.misiones m on m.id = a.mision_id
    left join public.vehiculos v on v.id = a.vehiculo_id
    left join public.conductores c on c.id = a.conductor_id
    left join public.clientes cl on cl.id = m.cliente_id
   where a.emergencia_en is not null and a.etapa not in ('entregado', 'cancelado')
  union all
  -- Camión en viaje sin contacto del teléfono (mismo umbral que la alerta roja del tablero).
  select 'sin_contacto', a.id::text,
         'Camión ' || coalesce(v.placa, '') || ' sin contacto hace ' ||
           case when x.min >= 120 then floor(x.min / 60)::int || ' h ' || lpad((x.min % 60)::int::text, 2, '0') || ' min'
                else x.min::int || ' min' end,
         concat_ws(' · ', c.nombre, m.codigo, cl.razon_social),
         null, '/misiones/' || m.id, x.contacto,
         jsonb_build_object('minutos', x.min::int)
    from public.asignaciones a
    cross join lateral (select greatest(a.ultima_senal, a.tel_estado_en) as contacto,
                               floor(extract(epoch from now() - greatest(a.ultima_senal, a.tel_estado_en)) / 60) as min) x
    join public.misiones m on m.id = a.mision_id
    left join public.vehiculos v on v.id = a.vehiculo_id
    left join public.conductores c on c.id = a.conductor_id
    left join public.clientes cl on cl.id = m.cliente_id
   where a.etapa in ('cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera')
     and x.contacto is not null
     and x.contacto < now() - make_interval(mins => public.config_entero('sin_contacto_alerta_min', 240))
  union all
  -- Recepción rechazada en las últimas 24 h (se marca vista a mano).
  select 'recepcion_rechazada', r.id::text,
         'Recepción rechazada · ' || r.placa,
         concat_ws(' · ', pv.nombre, nullif(r.decision_motivo, '')),
         (select 'Autorizó ' || u.nombre from public.usuarios u where u.id = r.decision_autoriza),
         '/produccion/recepciones/' || r.id, coalesce(r.salida_en, r.entrada_en), '{}'::jsonb
    from public.recepciones_planta r
    left join public.proveedores pv on pv.id = r.proveedor_id
   where r.estado = 'rechazada' and r.anulada_en is null
     and coalesce(r.salida_en, r.entrada_en) > now() - interval '24 hours'
  union all
  -- Cotización que espera autorización por precio bajo el piso.
  select 'cotizacion_bajo_piso', q.id::text,
         'Cotización bajo el precio piso · ' || cl.razon_social,
         concat_ws(' · ',
           (select string_agg(distinct p.nombre, ', ') from public.cotizacion_lineas l join public.productos p on p.id = l.producto_id where l.cotizacion_id = q.id),
           q.incoterm || ' ' || coalesce(u.nombre, ''),
           replace(to_char(q.toneladas, 'FM999,990.##'), ',', '.') || ' t'),
         (select 'Pidió ' || us.nombre from public.usuarios us where us.id = q.comercial_id),
         '/pedidos/cotizaciones/' || q.id, q.actualizado_en, '{}'::jsonb
    from public.cotizaciones q
    join public.clientes cl on cl.id = q.cliente_id
    left join public.ubicaciones u on u.id = q.lugar_id
   where q.estado = 'pendiente_aprobacion'
  union all
  -- Precio de lista o piso propuesto por el comercial.
  select 'precio_propuesta', pp.id::text,
         'Propuesta de precio · ' || p.nombre,
         concat_ws(' · ', pp.incoterm || ' ' || coalesce(u.nombre, ''),
           case when pp.precio_lista is not null then 'lista ' || pp.precio_lista end,
           case when pp.precio_piso is not null then 'piso ' || pp.precio_piso end,
           'desde ' || to_char(pp.vigente_desde, 'DD/MM/YYYY')),
         (select 'Propuso ' || us.nombre from public.usuarios us where us.id = pp.propuesto_por),
         '/precios', pp.propuesto_en, '{}'::jsonb
    from public.precios_propuestas pp
    join public.productos p on p.id = pp.producto_id
    left join public.ubicaciones u on u.id = pp.lugar_id
   where pp.estado = 'pendiente'
  union all
  -- Semana de estiba cerrada que nadie aprobó (una alarma por semana).
  select 'estiba_por_aprobar', le.semana::text,
         'Liquidación de estiba · semana del ' || to_char(le.semana, 'DD/MM'),
         count(*) || case when count(*) = 1 then ' cuadrilla · ' else ' cuadrillas · ' end
           || sum(le.camiones) || ' camiones · Bs ' || replace(to_char(sum(le.total_bs), 'FM999,999,990'), ',', '.'),
         'Quien cerró no puede aprobarla',
         '/almacen/estiba', min(le.cerrada_en), '{}'::jsonb
    from public.liquidaciones_estiba le
   where le.estado = 'cerrada'
   group by le.semana
  union all
  -- Camión con soya en planta que no se puede aceptar sin condición.
  select 'recepcion_fuera_norma', r.id::text,
         'Recepción de soya fuera de norma · ' || r.placa,
         concat_ws(' · ', pv.nombre,
           nullif(concat_ws(', ',
             (select string_agg(replace(x, '_', ' '), ', ') from jsonb_array_elements_text(g.v -> 'sobre_maximo') x)
               || case when jsonb_array_length(coalesce(g.v -> 'sobre_maximo', '[]')) > 0 then ' sobre el máximo' end,
             case when r.insectos_vivos then 'insectos vivos' end,
             case when coalesce(r.olor, 'normal') <> 'normal' then 'olor ' || r.olor end), '')),
         'Camión en planta',
         '/produccion/recepciones/' || r.id, r.entrada_en, '{}'::jsonb
    from public.recepciones_planta r
    left join public.proveedores pv on pv.id = r.proveedor_id
    cross join lateral (select public.grado_recepcion(r.producto_id, public.valores_recepcion(r)) as v) g
   where r.tipo = 'soya' and r.estado = 'en_planta' and r.anulada_en is null
     and (jsonb_array_length(coalesce(g.v -> 'sobre_maximo', '[]')) > 0
          or r.insectos_vivos or coalesce(r.olor, 'normal') <> 'normal')
  union all
  -- WhatsApp sin respuesta: sube a los N minutos laborales (alarma_tipos.plazo_min, 30).
  select 'whatsapp_escalada', w.conversacion_id::text,
         'WhatsApp sin respuesta · ' || coalesce(cl.razon_social, cv.nombre_perfil, '+' || cv.telefono),
         'Espera desde las ' || to_char(w.pendiente_desde at time zone 'America/La_Paz', 'HH24:MI'),
         (select 'Atiende ' || us.nombre from public.usuarios us where us.id = cv.asignado_a),
         '/comercial/whatsapp?c=' || cv.id, w.pendiente_desde, '{}'::jsonb
    from (select distinct on (conversacion_id) conversacion_id, pendiente_desde from public.wa_alertas
           where resuelta_en is null order by conversacion_id, pendiente_desde) w
    join public.wa_conversaciones cv on cv.id = w.conversacion_id
    left join public.clientes cl on cl.id = cv.cliente_id
   where cv.tipo_contacto is not null  -- P1 · 1.3: sin clasificar no escala
     and public.minutos_laborales(w.pendiente_desde, now())
         >= coalesce((select t.plazo_min from public.alarma_tipos t where t.tipo = 'whatsapp_escalada'), 30)
  union all
  -- ── Resumen (E2), rápidas ──
  -- Camión sin contacto entre el aviso ámbar (2 h) y la alerta roja (4 h, que es urgente).
  select 'sin_contacto_aviso', a.id::text,
         'Camión ' || coalesce(v.placa, '') || ' sin contacto hace ' || floor(x.min / 60)::int || ' h ' || lpad((x.min % 60)::int::text, 2, '0') || ' min',
         concat_ws(' · ', c.nombre, m.codigo, cl.razon_social),
         null, '/misiones/' || m.id, x.contacto, jsonb_build_object('minutos', x.min::int)
    from public.asignaciones a
    cross join lateral (select greatest(a.ultima_senal, a.tel_estado_en) as contacto,
                               floor(extract(epoch from now() - greatest(a.ultima_senal, a.tel_estado_en)) / 60) as min) x
    join public.misiones m on m.id = a.mision_id
    left join public.vehiculos v on v.id = a.vehiculo_id
    left join public.conductores c on c.id = a.conductor_id
    left join public.clientes cl on cl.id = m.cliente_id
   where a.etapa in ('cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera')
     and x.contacto is not null
     and x.contacto <  now() - make_interval(mins => public.config_entero('sin_contacto_aviso_min', 120))
     and x.contacto >= now() - make_interval(mins => public.config_entero('sin_contacto_alerta_min', 240))
  union all
  -- Camión fuera del corredor de su ruta aprobada.
  select 'desvio_ruta', a.id::text,
         'Camión ' || coalesce(v.placa, '') || ' fuera de su ruta',
         concat_ws(' · ', c.nombre, m.codigo, cl.razon_social),
         null, '/misiones/' || m.id, a.desvio_desde, '{}'::jsonb
    from public.asignaciones a
    join public.misiones m on m.id = a.mision_id
    left join public.vehiculos v on v.id = a.vehiculo_id
    left join public.conductores c on c.id = a.conductor_id
    left join public.clientes cl on cl.id = m.cliente_id
   where a.desvio_desde is not null and a.etapa in ('cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera')
  union all
  -- Aviso de despacho que el chofer no marcó «Entendido» en 15 minutos (últimas 24 h).
  select 'aviso_sin_entendido', ac.id::text,
         'Aviso sin «Entendido» · ' || coalesce(v.placa, 'camión'),
         concat_ws(' · ', c.nombre, m.codigo, '«' || left(ac.texto, 80) || '»'),
         case when ac.recibido_en is null then 'No llegó al teléfono' else 'Llegó, sin confirmar' end,
         '/misiones/' || m.id, ac.creado_en, '{}'::jsonb
    from public.avisos_chofer ac
    join public.asignaciones a on a.id = ac.asignacion_id
    join public.misiones m on m.id = a.mision_id
    left join public.vehiculos v on v.id = a.vehiculo_id
    left join public.conductores c on c.id = a.conductor_id
   where ac.entendido_en is null
     and ac.creado_en < now() - interval '15 minutes' and ac.creado_en > now() - interval '24 hours'
     and a.etapa not in ('entregado', 'cancelado')
  union all
  -- Camión que salió por excepción, sin inspección aprobada o sin carga cerrada (últimas 24 h).
  select 'liberado_sin_inspeccion', a.id::text,
         'Camión liberado a mano · ' || coalesce(v.placa, 'camión'),
         concat_ws(' · ', m.codigo, a.liberado_motivo),
         (select 'Liberó ' || u.nombre from public.usuarios u where u.id = a.liberado_por),
         '/misiones/' || m.id, a.liberado_en, '{}'::jsonb
    from public.asignaciones a
    join public.misiones m on m.id = a.mision_id
    left join public.vehiculos v on v.id = a.vehiculo_id
   where a.liberado_en > now() - interval '24 hours'
  union all
  -- ── Resumen (E2), lentas: cada 5 minutos ──
  -- Tarifa respondida en los últimos 7 días que supera el tarifario en más del % fijado.
  select 'tarifa_sobre_tarifario', s.id::text,
         'Tarifa sobre el tarifario · ' || t.razon_social,
         'Bs ' || replace(to_char(s.tarifa, 'FM999,999,990'), ',', '.') || ' por ' || replace(s.tarifa_tipo, '_', ' ')
           || ' · tarifario Bs ' || replace(to_char(r.tarifa, 'FM999,999,990'), ',', '.')
           || ' (+' || round((s.tarifa / r.tarifa - 1) * 100) || ' %)',
         null, '/programa/' || s.envio_id, coalesce(s.respondido_en, s.creado_en), '{}'::jsonb
    from public.solicitudes_camiones s
    join public.programa_envios e on e.id = s.envio_id
    join public.pedidos p on p.id = e.pedido_id
    join public.transportistas t on t.id = s.transportista_id
    cross join lateral (
      select r.tarifa from public.tarifas_ruta r
       where r.hasta_id = coalesce(s.hasta_id, p.destino_id) and r.tarifa_tipo = s.tarifa_tipo and r.moneda = s.moneda
         and (r.transportista_id = s.transportista_id or r.transportista_id is null)
         and r.vigente_desde <= (coalesce(s.respondido_en, s.creado_en) at time zone 'America/La_Paz')::date
         and (r.vigente_hasta is null or r.vigente_hasta >= (coalesce(s.respondido_en, s.creado_en) at time zone 'America/La_Paz')::date)
       order by (r.transportista_id is null), r.vigente_desde desc limit 1) r
   where p_todas and s.tarifa is not null and s.estado in ('pedido', 'confirmado')
     and coalesce(s.respondido_en, s.creado_en) > now() - interval '7 days'
     and s.tarifa > r.tarifa * (1 + public.config_entero('tarifa_alerta_pct', 10) / 100.0)
  union all
  -- Pedido con envíos atrasados o reprogramados después de la fecha comprometida.
  select 'pedido_en_riesgo', p.id::text,
         'Pedido en riesgo · ' || cl.razon_social,
         concat_ws(' · ', p.codigo, p.producto,
           case when count(*) filter (where e.entrega_vigente < x.hoy) > 0
                then count(*) filter (where e.entrega_vigente < x.hoy)
                     || case when count(*) filter (where e.entrega_vigente < x.hoy) = 1 then ' envío atrasado' else ' envíos atrasados' end end,
           case when count(*) filter (where e.entrega_vigente > e.entrega_comprometida) > 0
                then count(*) filter (where e.entrega_vigente > e.entrega_comprometida)
                     || case when count(*) filter (where e.entrega_vigente > e.entrega_comprometida) = 1 then ' envío' else ' envíos' end
                     || ' después de la fecha comprometida' end),
         (select 'Comercial ' || u.nombre from public.usuarios u where u.id = p.comercial_id),
         '/pedidos/' || p.id,
         (min(least(e.entrega_vigente, coalesce(e.entrega_comprometida, e.entrega_vigente))) + time '00:00') at time zone 'America/La_Paz',
         '{}'::jsonb
    from public.pedidos p
    cross join (select (now() at time zone 'America/La_Paz')::date as hoy) x
    join public.clientes cl on cl.id = p.cliente_id
    join public.programa_envios e on e.pedido_id = p.id
   where p_todas and p.estado in ('confirmado', 'en_ejecucion') and e.estado in ('pendiente', 'en_curso')
     and (e.entrega_vigente < x.hoy or e.entrega_vigente > e.entrega_comprometida)
   group by p.id, p.codigo, p.producto, p.comercial_id, cl.razon_social
  union all
  -- Cotización aprobada a la que le falta el contrato firmado o el anticipo exigido.
  select 'requisito_pedido', q.id::text,
         'Falta ' || case when not d.contrato and d.falta_anticipo then 'contrato y anticipo'
                          when not d.contrato then 'contrato firmado' else 'anticipo' end || ' · ' || cl.razon_social,
         concat_ws(' · ', 'Proforma ' || public.codigo_cotizacion(q.anio, q.numero),
           case when q.pedido_id is null then 'pedido sin generar' else 'pedido ya generado' end),
         (select 'Comercial ' || u.nombre from public.usuarios u where u.id = q.comercial_id),
         '/pedidos/cotizaciones/' || q.id, coalesce(q.aprobada_registrada_en, q.actualizado_en), '{}'::jsonb
    from public.cotizaciones q
    join public.clientes cl on cl.id = q.cliente_id
    left join public.pedidos p on p.id = q.pedido_id
    cross join lateral (select
      exists (select 1 from public.documentos_comerciales dc where dc.cotizacion_id = q.id and dc.anulado_en is null and dc.tipo = 'contrato')
        or exists (select 1 from public.contratos k where k.cotizacion_id = q.id and k.estado = 'firmado') as contrato,
      q.terminos_pago in ('anticipado', 'anticipo_y_saldo')
        and not exists (select 1 from public.documentos_comerciales dc where dc.cotizacion_id = q.id and dc.anulado_en is null and dc.tipo = 'anticipo') as falta_anticipo) d
   where p_todas and q.estado = 'aprobada' and (p.id is null or p.estado not in ('cumplido', 'cancelado'))
     and (not d.contrato or d.falta_anticipo)
  union all
  -- Copia final del contrato que no se pudo enviar por WhatsApp.
  select 'contrato_copia_fallida', e.id::text,
         'Copia del contrato no enviada · ' || cl.razon_social,
         concat_ws(' · ', 'Contrato ' || k.numero, e.contacto_nombre, left(e.copia_error, 120)),
         null, '/pedidos/cotizaciones/' || k.cotizacion_id, coalesce(e.copia_intento_en, e.firmado_en), '{}'::jsonb
    from public.contrato_enlaces e
    join public.contratos k on k.id = e.contrato_id
    join public.cotizaciones q on q.id = k.cotizacion_id
    join public.clientes cl on cl.id = q.cliente_id
   where p_todas and e.copia_estado = 'fallida' and e.anulado_en is null
  union all
  -- Análisis semanal del mercado que nadie revisó (últimas 2 semanas).
  select 'mercado_por_revisar', ma.id::text,
         'Análisis de mercado por revisar · semana al ' || to_char(ma.semana_hasta, 'DD/MM'),
         left(ma.resumen, 160), null, '/precios/mercado', ma.creado_en, '{}'::jsonb
    from public.mercado_analisis ma
   where p_todas and ma.estado = 'borrador' and ma.creado_en > now() - interval '14 days'
  union all
  -- Valor del BCB con variación fuera de lo normal que espera confirmación.
  select 'tipo_cambio_revision', tr.fecha::text,
         'Tipo de cambio por confirmar · ' || to_char(tr.fecha, 'DD/MM'),
         concat_ws(' · ', 'BCB Bs ' || replace(tr.bs_por_usd::text, '.', ','),
           case when tr.variacion_pct is not null then 'variación ' || replace(tr.variacion_pct::text, '.', ',') || ' %' end),
         null, '/tipo-cambio', tr.detectado_en, '{}'::jsonb
    from public.tipos_cambio_revision tr
   where p_todas
  union all
  -- Conteo de silo fuera de tolerancia que espera la aprobación del ajuste.
  select 'ajuste_silo', cs.id::text,
         'Ajuste de silo por aprobar · ' || coalesce(si.nombre, si.codigo),
         'Diferencia ' || replace(to_char(cs.diferencia_kg, 'FM999,999,990'), ',', '.') || ' kg'
           || coalesce(' (' || replace(cs.diferencia_pct::text, '.', ',') || ' %)', ''),
         null, '/produccion/silos', cs.contado_en, '{}'::jsonb
    from public.conteos_silo cs
    join public.silos si on si.id = cs.silo_id
   where p_todas and cs.estado = 'por_aprobar'
  union all
  -- Día con turnos cerrados que producción no aprobó (últimas 2 semanas).
  select 'parte_sin_aprobar', t.fecha::text,
         'Parte diario sin aprobar · ' || to_char(t.fecha, 'DD/MM'),
         count(*) || case when count(*) = 1 then ' turno cerrado sin aprobar' else ' turnos cerrados sin aprobar' end,
         null, '/produccion/parte?fecha=' || t.fecha, ((t.fecha + 1) + time '00:00') at time zone 'America/La_Paz', '{}'::jsonb
    from public.turnos_planta t
   where p_todas and t.estado = 'cerrado'
     and t.fecha < (now() at time zone 'America/La_Paz')::date
     and t.fecha >= (now() at time zone 'America/La_Paz')::date - 14
   group by t.fecha
  union all
  -- Lote terminado en análisis o retenido por más de 24 h (últimos 30 días).
  select 'lote_sin_liberar', l.id::text,
         'Lote ' || l.codigo || case when l.estado = 'retenido' then ' retenido' else ' sin liberar' end,
         pr.nombre, null, '/lotes/' || l.id, l.creado_en, '{}'::jsonb
    from public.lotes_producidos l
    join public.productos pr on pr.id = l.producto_id
   where p_todas and l.clase = 'terminado' and l.estado in ('en_analisis', 'retenido')
     and l.creado_en < now() - interval '24 hours' and l.creado_en > now() - interval '30 days'
  union all
  -- Mantenimiento preventivo vencido (por horas de marcha o por días).
  select 'mantenimiento_vencido', ta.id::text,
         'Mantenimiento vencido · ' || eq.nombre,
         ta.nombre || ' · ' || (x.e ->> 'pct') || ' % del plazo',
         null, '/produccion/mantenimiento', (x.e ->> 'desde')::timestamptz, '{}'::jsonb
    from public.tareas_mantenimiento ta
    join public.equipos_planta eq on eq.id = ta.equipo_id
    cross join lateral (select public.estado_tarea_mantenimiento(ta.id) as e) x
   where p_todas and ta.activo and x.e ->> 'estado' = 'vencida'
  union all
  -- Camiones de una semana de estiba ya cerrada que cambiaron después (posible diferencia).
  select 'estiba_diferencias', le.cuadrilla_id || ':' || le.semana,
         'Diferencia de estiba · ' || c.nombre,
         'Semana del ' || to_char(le.semana, 'DD/MM') || ' · ' || count(*)
           || case when count(*) = 1 then ' camión por revisar' else ' camiones por revisar' end,
         null, '/almacen/estiba', (le.semana + time '00:00') at time zone 'America/La_Paz', '{}'::jsonb
    from public.lineas_estiba le
    join public.cuadrillas c on c.id = le.cuadrilla_id
   where p_todas and le.revisar
   group by le.cuadrilla_id, le.semana, c.nombre
$$;
revoke all on function public.alarmas_fuentes(boolean) from public, anon, authenticated;
delete from public.alarmas where tipo = 'ajuste_lote_por_aprobar';
delete from public.alarma_tipos where tipo = 'ajuste_lote_por_aprobar';

-- ── Funciones ───────────────────────────────────────────────────────────────────────────────
drop function if exists public.corregir_movimiento_lote(uuid, text);
drop function if exists public.aprobar_ajuste_lote(uuid);
drop function if exists public.rechazar_ajuste_lote(uuid, text);
drop function if exists public.aprueba_ajustes_lote();
drop function if exists public.limite_ajuste_lote(numeric);
drop function public.ajustar_lote(uuid, numeric, text, text);
create function public.ajustar_lote(p_lote uuid, p_cantidad numeric, p_motivo_tipo text, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  l public.lotes_producidos;
  v_unid integer;
  v_kg numeric;
begin
  if not public.puede_registrar_lotes() then
    raise exception 'Solo producción, almacén, logística o el administrador ajustan lotes.' using errcode = '42501';
  end if;
  select * into l from public.lotes_producidos where id = p_lote for update;
  if l.id is null then raise exception 'No existe ese lote.'; end if;
  if p_motivo_tipo is null or p_motivo_tipo not in ('merma', 'rotura', 'conteo', 'muestra', 'reproceso', 'otro') then
    raise exception 'Elija el tipo de ajuste.';
  end if;
  if length(btrim(coalesce(p_motivo, ''))) < 5 then raise exception 'Escriba el motivo del ajuste (al menos 5 letras).'; end if;
  if p_cantidad is null or p_cantidad = 0 then raise exception 'Escriba la cantidad del ajuste.'; end if;
  if l.presentacion = 'granel' then
    v_kg := round(p_cantidad, 1);
  else
    if p_cantidad <> trunc(p_cantidad) then raise exception 'Escriba sacos o big bags enteros.'; end if;
    v_unid := p_cantidad::integer;
    v_kg := v_unid * public.kg_por_unidad(l.presentacion);
  end if;
  if l.saldo_kg + v_kg < 0 then
    raise exception 'El ajuste dejaría el saldo en negativo (saldo actual: %).',
      case when l.presentacion = 'granel' then l.saldo_kg || ' kg' else l.saldo_unidades || ' unidades' end;
  end if;
  insert into public.movimientos_lote (lote_id, tipo, motivo_tipo, unidades, kg, motivo)
  values (p_lote, 'ajuste', p_motivo_tipo, v_unid, v_kg, btrim(p_motivo));
end $$;
revoke execute on function public.ajustar_lote(uuid, numeric, text, text) from public, anon;
grant execute on function public.ajustar_lote(uuid, numeric, text, text) to authenticated;

-- ── Tablas ──────────────────────────────────────────────────────────────────────────────────
drop table public.ajustes_lote_solicitudes;
alter table public.movimientos_lote drop constraint movimientos_lote_correccion;
update public.movimientos_lote
   set tipo = 'ajuste', motivo_tipo = 'otro', motivo = left('Corrección: ' || coalesce(motivo, ''), 300)
 where tipo = 'correccion';
drop index public.movimientos_lote_corregido;
alter table public.movimientos_lote drop column corrige_id, drop column aprobado_por;
alter table public.movimientos_lote drop constraint movimientos_lote_tipo_check;
alter table public.movimientos_lote add constraint movimientos_lote_tipo_check check (tipo in (
  'produccion', 'inventario_inicial', 'ajuste', 'carga', 'devolucion', 'recepcion', 'anulacion', 'consumo',
  'anulacion_consumo', 'anulacion_envasado', 'rechazo'));

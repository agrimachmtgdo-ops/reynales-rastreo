-- =============================================================================
-- Centro de alarmas · Entrega E2: escalada, resumen de las 7:30, fuera de oficina y reglas
-- (plan de 3 entregas aprobado por Ronald el 2026-12-05; decisiones «como recomiendas»)
--
--  * 15 fuentes nuevas de nivel «Resumen» (no suenan): camión sin contacto 2 h, fuera de ruta,
--    aviso al chofer sin «Entendido», camión liberado sin inspección, tarifa sobre el tarifario,
--    pedido en riesgo, cotización aprobada sin contrato o anticipo, copia del contrato no enviada,
--    análisis de mercado por revisar, tipo de cambio por confirmar, ajuste de silo por aprobar,
--    parte diario sin aprobar, lote sin liberar, mantenimiento vencido y diferencias de estiba.
--  * Escalada: una alarma de «Resumen» que su área no resolvió en su plazo (minutos dentro del
--    horario laboral: el de WhatsApp, L–V 8–18 y sáb 8–12) sube a «Escaladas» y suena.
--    WhatsApp: sube a los 30 minutos laborales sin respuesta (antes 45).
--  * Resumen diario a la hora fijada (07:30): queda guardado y se ve en «Pendientes».
--  * Fuera de oficina: mientras gerencia lo tiene activo, el administrador recibe los sonidos de
--    «Por decidir» y «Escaladas» (las urgentes suenan siempre a ambos).
--  * Reglas editables (Catálogos → Alarmas): nivel, plazo y encendido de cada tipo; hora del resumen.
--  * Las fuentes lentas (resumen) se revisan cada 5 minutos; las rápidas, cada minuto.
--
-- No borra ni cambia datos de origen. Reversión: supabase/revertir/20270521000100_centro_alarmas_e2.sql
-- =============================================================================
set search_path = public, extensions;

-- ── Tipos: frecuencia, plazo y quién los cambió ────────────────────────────────────────────
alter table public.alarma_tipos
  add column rapida          boolean not null default true,
  add column actualizado_por uuid references public.usuarios (id) on delete set null,
  add column actualizado_en  timestamptz;
comment on column public.alarma_tipos.rapida is 'true: se revisa cada minuto; false: cada 5 minutos (consultas más pesadas).';
comment on column public.alarma_tipos.plazo_min is 'Minutos laborales: en «Resumen», plazo para escalar; en WhatsApp, espera que la sube.';

update public.alarma_tipos set plazo_min = 30 where tipo = 'whatsapp_escalada';
update public.alarma_tipos set nombre = 'WhatsApp sin respuesta' where tipo = 'whatsapp_escalada';

insert into public.alarma_tipos (tipo, nombre, nivel, area, perfiles, cierre, plazo_min, rapida, orden) values
  ('sin_contacto_aviso',      'Camión sin contacto 2 horas',                  'resumen', 'misiones',       '{logistica}',           'origen', 120,  true,  110),
  ('desvio_ruta',             'Camión fuera de su ruta',                      'resumen', 'misiones',       '{logistica}',           'origen', 120,  true,  120),
  ('aviso_sin_entendido',     'Aviso al chofer sin «Entendido»',              'resumen', 'misiones',       '{logistica}',           'origen', 60,   true,  130),
  ('liberado_sin_inspeccion', 'Camión liberado sin inspección aprobada',      'resumen', 'almacen',        '{administrador}',       'manual', null, true,  140),
  ('tarifa_sobre_tarifario',  'Tarifa del transportista sobre el tarifario',  'resumen', 'misiones',       '{logistica}',           'origen', null, false, 150),
  ('pedido_en_riesgo',        'Pedido en riesgo de incumplir',                'resumen', 'comercial',      '{comercial,logistica}', 'origen', null, false, 160),
  ('requisito_pedido',        'Cotización aprobada sin contrato o anticipo',  'resumen', 'comercial',      '{comercial}',           'origen', 600,  false, 170),
  ('contrato_copia_fallida',  'Copia del contrato no enviada',                'resumen', 'comercial',      '{comercial}',           'origen', 120,  false, 180),
  ('mercado_por_revisar',     'Análisis de mercado por revisar',              'resumen', 'precios',        '{comercial}',           'origen', 600,  false, 190),
  ('tipo_cambio_revision',    'Tipo de cambio del BCB por confirmar',         'resumen', 'administracion', '{administrador}',       'origen', 240,  false, 200),
  ('ajuste_silo',             'Ajuste de silo por aprobar',                   'resumen', 'produccion',     '{produccion}',          'origen', 120,  false, 210),
  ('parte_sin_aprobar',       'Parte diario sin aprobar',                     'resumen', 'produccion',     '{produccion}',          'origen', 240,  false, 220),
  ('lote_sin_liberar',        'Lote sin liberar después de 24 horas',         'resumen', 'produccion',     '{produccion}',          'origen', 240,  false, 230),
  ('mantenimiento_vencido',   'Mantenimiento vencido',                        'resumen', 'produccion',     '{produccion}',          'origen', 480,  false, 240),
  ('estiba_diferencias',      'Diferencia de estiba después del cierre',      'resumen', 'almacen',        '{administrador}',       'origen', null, false, 250);

-- ── Alarmas: escalada ──────────────────────────────────────────────────────────────────────
alter table public.alarmas
  add column escalada_en  timestamptz,
  add column nivel_origen text check (nivel_origen is null or nivel_origen in ('urgente', 'decidir', 'resumen')),
  add constraint alarmas_escalada check ((escalada_en is null) = (nivel_origen is null));
comment on column public.alarmas.escalada_en is 'Cuándo subió a «Escaladas» por no resolverse en el plazo de su tipo.';
comment on column public.alarmas.nivel_origen is 'Nivel que tenía antes de escalar.';

alter table public.alarma_eventos drop constraint alarma_eventos_accion_check;
alter table public.alarma_eventos add constraint alarma_eventos_accion_check
  check (accion in ('creada', 'tomada', 'pospuesta', 'reabierta', 'resuelta', 'escalada'));

-- ── Ajustes ────────────────────────────────────────────────────────────────────────────────
insert into public.configuracion (clave, valor) values
  ('alarmas_resumen_hora', '"07:30"'::jsonb),
  ('alarmas_fuera_oficina', '{"activo": false, "hasta": null}'::jsonb)
on conflict (clave) do nothing;

-- Gerencia o administración (quien ve «Pendientes»).
create or replace function public.ve_pendientes()
returns boolean language sql stable security definer
set search_path = public as $$
  select exists (select 1 from public.usuarios u
                  where u.id = auth.uid() and u.activo and u.perfiles && array['gerencia', 'administrador'])
$$;
revoke execute on function public.ve_pendientes() from public, anon;
grant execute on function public.ve_pendientes() to authenticated;

-- Fuera de oficina vigente (se apaga solo después de la fecha «hasta»).
create or replace function public.alarmas_fuera_oficina()
returns boolean language sql stable security definer
set search_path = public as $$
  select coalesce((v ->> 'activo')::boolean, false)
         and (v ->> 'hasta' is null or (v ->> 'hasta')::date >= (now() at time zone 'America/La_Paz')::date)
    from (select coalesce((select valor from public.configuracion where clave = 'alarmas_fuera_oficina'), '{}'::jsonb) as v) x
$$;
revoke execute on function public.alarmas_fuera_oficina() from public, anon;
grant execute on function public.alarmas_fuera_oficina() to authenticated;

-- ── Resumen diario ─────────────────────────────────────────────────────────────────────────
create table public.alarma_resumenes (
  fecha       date primary key,
  generado_en timestamptz not null default now(),
  datos       jsonb not null
);
comment on table public.alarma_resumenes is 'Resumen diario del centro de alarmas (E2): foto de lo pendiente a la hora fijada y lo de ayer.';
alter table public.alarma_resumenes enable row level security;
create policy alarma_resumenes_leer on public.alarma_resumenes for select to authenticated using (public.ve_pendientes());
revoke all on public.alarma_resumenes from anon, authenticated;
grant select on public.alarma_resumenes to authenticated;

-- ── Fuentes (E1 + E2). p_todas = también las lentas ────────────────────────────────────────
drop function public.alarmas_fuentes();
create function public.alarmas_fuentes(p_todas boolean default false)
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
   where public.minutos_laborales(w.pendiente_desde, now())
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

-- ── Resumen diario: se guarda una vez por día, desde la hora fijada ────────────────────────
create or replace function public.alarmas_generar_resumen(p_forzar boolean default false)
returns boolean language plpgsql security definer
set search_path = public as $$
declare
  v_hoy date := (now() at time zone 'America/La_Paz')::date;
  v_hora time := coalesce((select (valor #>> '{}')::time from public.configuracion where clave = 'alarmas_resumen_hora'), time '07:30');
  v_ini timestamptz := ((v_hoy - 1) + time '00:00') at time zone 'America/La_Paz';
  v_fin timestamptz := (v_hoy + time '00:00') at time zone 'America/La_Paz';
begin
  if not p_forzar and ((now() at time zone 'America/La_Paz')::time < v_hora
                       or exists (select 1 from public.alarma_resumenes where fecha = v_hoy)) then
    return false;
  end if;
  insert into public.alarma_resumenes (fecha, datos)
  select v_hoy, jsonb_build_object(
    'abiertas', (select jsonb_build_object(
        'urgente',  count(*) filter (where nivel = 'urgente'),
        'decidir',  count(*) filter (where nivel = 'decidir'),
        'escalada', count(*) filter (where nivel = 'escalada'),
        'resumen',  count(*) filter (where nivel = 'resumen'))
       from public.alarmas where estado <> 'resuelta'),
    'ayer', (select jsonb_build_object(
        'creadas',   count(*) filter (where creada_en >= v_ini and creada_en < v_fin),
        'resueltas', count(*) filter (where resuelta_en >= v_ini and resuelta_en < v_fin),
        'escaladas', count(*) filter (where escalada_en >= v_ini and escalada_en < v_fin),
        'urgentes',  count(*) filter (where creada_en >= v_ini and creada_en < v_fin and coalesce(nivel_origen, nivel) = 'urgente'))
       from public.alarmas where creada_en >= v_ini or resuelta_en >= v_ini or escalada_en >= v_ini),
    'tipos', coalesce((
      select jsonb_agg(jsonb_build_object(
               'tipo', t.tipo, 'nombre', t.nombre, 'area', t.area, 'cantidad', g.cantidad,
               'escaladas', g.escaladas, 'desde', g.desde, 'ejemplos', g.ejemplos) order by t.orden)
        from public.alarma_tipos t
        join (select a.tipo, count(*) as cantidad, count(*) filter (where a.escalada_en is not null) as escaladas,
                     min(a.desde) as desde,
                     (array_agg(jsonb_build_object('titulo', a.titulo, 'enlace', a.enlace) order by a.desde))[1:3] as ejemplos
                from public.alarmas a
               where a.estado <> 'resuelta' and coalesce(a.nivel_origen, a.nivel) = 'resumen'
               group by a.tipo) g on g.tipo = t.tipo), '[]'::jsonb))
  on conflict (fecha) do update set datos = excluded.datos, generado_en = now();
  return true;
end $$;
revoke all on function public.alarmas_generar_resumen(boolean) from public, anon, authenticated;

-- ── Sincronizar (E2): + escalada, cambio de nivel por reglas y resumen ─────────────────────
drop function public.alarmas_sincronizar();
create function public.alarmas_sincronizar(p_todas boolean default false)
returns integer language plpgsql security definer
set search_path = public as $$
declare
  n integer := 0;
  k integer;
begin
  create temporary table if not exists _alarmas_ahora (
    tipo text, ref_id text, titulo text, detalle text, quien text, enlace text, desde timestamptz, datos jsonb
  ) on commit drop;
  truncate _alarmas_ahora;
  insert into _alarmas_ahora
  select f.* from public.alarmas_fuentes(p_todas) f
    join public.alarma_tipos t on t.tipo = f.tipo and t.activa;

  -- Nuevas (las de cierre manual, solo si ese origen nunca tuvo alarma).
  with nuevas as (
    insert into public.alarmas (tipo, ref_id, nivel, area, titulo, detalle, quien, enlace, desde, datos)
    select x.tipo, x.ref_id, t.nivel, t.area, left(x.titulo, 200), left(x.detalle, 400), left(x.quien, 200), x.enlace,
           coalesce(x.desde, now()), coalesce(x.datos, '{}')
      from _alarmas_ahora x
      join public.alarma_tipos t on t.tipo = x.tipo
     where not exists (select 1 from public.alarmas a
                        where a.tipo = x.tipo and a.ref_id = x.ref_id
                          and (a.estado <> 'resuelta' or t.cierre = 'manual'))
    returning id
  ), ev as (
    insert into public.alarma_eventos (alarma_id, accion) select id, 'creada' from nuevas returning 1
  )
  select count(*) into k from ev;
  n := n + k;

  -- Vivas: refrescar el texto.
  update public.alarmas a
     set titulo = left(x.titulo, 200), detalle = left(x.detalle, 400), quien = left(x.quien, 200),
         enlace = x.enlace, datos = coalesce(x.datos, '{}')
    from _alarmas_ahora x
   where a.tipo = x.tipo and a.ref_id = x.ref_id and a.estado <> 'resuelta'
     and (a.titulo, a.detalle, a.quien, a.enlace, a.datos) is distinct from
         (left(x.titulo, 200), left(x.detalle, 400), left(x.quien, 200), x.enlace, coalesce(x.datos, '{}'));

  -- Vivas sin escalar: siguen el nivel y el área que fijan las reglas.
  update public.alarmas a set nivel = t.nivel, area = t.area
    from public.alarma_tipos t
   where t.tipo = a.tipo and a.estado <> 'resuelta' and a.escalada_en is null
     and (a.nivel, a.area) is distinct from (t.nivel, t.area);

  -- Pospuestas cuyo plazo venció: vuelven a abiertas.
  with re as (
    update public.alarmas set estado = 'abierta', pospuesta_hasta = null
     where estado = 'pospuesta' and pospuesta_hasta <= now()
    returning id
  )
  insert into public.alarma_eventos (alarma_id, accion, nota) select id, 'reabierta', 'Terminó el plazo de espera' from re;

  -- Escalada: «Resumen» abierta (nadie la tomó) más allá de su plazo en minutos laborales.
  with esc as (
    update public.alarmas a
       set nivel = 'escalada', nivel_origen = a.nivel, escalada_en = now()
      from public.alarma_tipos t
     where t.tipo = a.tipo and a.estado = 'abierta' and a.escalada_en is null and a.nivel = 'resumen'
       and t.plazo_min is not null
       and public.minutos_laborales(a.creada_en, now()) >= t.plazo_min
    returning a.id, t.plazo_min
  )
  insert into public.alarma_eventos (alarma_id, accion, nota)
  select id, 'escalada', 'Sin resolver ' || case when plazo_min % 60 = 0 then (plazo_min / 60) || ' h' else plazo_min || ' min' end
                         || ' laborales: sube a gerencia'
    from esc;

  -- Cerrar las que ya no están en su origen (solo los tipos revisados en esta vuelta),
  -- las manuales de más de 24 h y las de tipos apagados.
  with cerradas as (
    update public.alarmas a
       set estado = 'resuelta', pospuesta_hasta = null, resuelta_en = now(),
           resuelta_como = case when not t.activa then 'tipo_apagado' when t.cierre = 'manual' then 'vencida' else 'origen' end
      from public.alarma_tipos t
     where t.tipo = a.tipo and a.estado <> 'resuelta'
       and (not t.activa
            or (t.cierre = 'origen' and (t.rapida or p_todas)
                and not exists (select 1 from _alarmas_ahora x where x.tipo = a.tipo and x.ref_id = a.ref_id))
            or (t.cierre = 'manual' and a.creada_en < now() - interval '24 hours'))
    returning a.id, a.resuelta_como
  )
  insert into public.alarma_eventos (alarma_id, accion, nota)
  select id, 'resuelta', case resuelta_como when 'origen' then 'Se resolvió en su pantalla'
                                            when 'vencida' then 'Cerrada sola a las 24 h'
                                            else 'Tipo de alarma apagado' end
    from cerradas;
  get diagnostics k = row_count;
  n := n + k;

  if p_todas then perform public.alarmas_generar_resumen(false); end if;
  return n;
end $$;
revoke all on function public.alarmas_sincronizar(boolean) from public, anon, authenticated;

-- alarmas_refrescar() (E1) sigue igual: llama a alarmas_sincronizar() con las rápidas.

-- ── Para la campana: ¿me suenan «Por decidir» y «Escaladas»? ¿Hay resumen de hoy? ───────────
create or replace function public.alarmas_campana()
returns jsonb language sql stable security definer
set search_path = public as $$
  select jsonb_build_object(
    'suena', u.perfiles && array['gerencia'] and not public.alarmas_fuera_oficina()
             or u.perfiles && array['administrador'] and (public.alarmas_fuera_oficina() or not exists (
                  select 1 from public.usuarios g where g.activo and g.perfiles && array['gerencia'])),
    'fuera_oficina', public.alarmas_fuera_oficina(),
    'resumen', (select r.fecha from public.alarma_resumenes r
                 where r.fecha = (now() at time zone 'America/La_Paz')::date))
    from public.usuarios u
   where u.id = auth.uid() and u.activo and u.perfiles && array['gerencia', 'administrador']
$$;
revoke execute on function public.alarmas_campana() from public, anon;
grant execute on function public.alarmas_campana() to authenticated;

-- ── Reglas (Catálogos → Alarmas): solo gerencia o administración ───────────────────────────
create or replace function public.guardar_alarma_tipo(p_tipo text, p_nivel text, p_plazo_min integer, p_activa boolean)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not public.ve_pendientes() then raise exception 'Solo gerencia o administración cambian las reglas de alarmas.'; end if;
  if p_nivel is null or p_nivel not in ('urgente', 'decidir', 'escalada', 'resumen') then raise exception 'Nivel no válido.'; end if;
  if p_plazo_min is not null and p_plazo_min not between 5 and 10080 then
    raise exception 'El plazo va de 5 minutos a 7 días (10.080 minutos).';
  end if;
  update public.alarma_tipos
     set nivel = p_nivel, plazo_min = p_plazo_min, activa = coalesce(p_activa, true),
         actualizado_por = auth.uid(), actualizado_en = now()
   where tipo = p_tipo;
  if not found then raise exception 'No existe ese tipo de alarma.'; end if;
end $$;

create or replace function public.fijar_alarmas_resumen_hora(p_hora text)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not public.ve_pendientes() then raise exception 'Solo gerencia o administración cambian la hora del resumen.'; end if;
  if coalesce(p_hora, '') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' then raise exception 'Escriba la hora como 07:30.'; end if;
  insert into public.configuracion (clave, valor, actualizado_en) values ('alarmas_resumen_hora', to_jsonb(p_hora), now())
  on conflict (clave) do update set valor = excluded.valor, actualizado_en = now();
end $$;

create or replace function public.fijar_fuera_oficina(p_activo boolean, p_hasta date)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not public.ve_pendientes() then raise exception 'Solo gerencia o administración marcan «fuera de oficina».'; end if;
  if p_activo and p_hasta is not null and p_hasta < (now() at time zone 'America/La_Paz')::date then
    raise exception 'La fecha de regreso no puede ser anterior a hoy.';
  end if;
  insert into public.configuracion (clave, valor, actualizado_en)
  values ('alarmas_fuera_oficina', jsonb_build_object('activo', coalesce(p_activo, false),
            'hasta', case when p_activo then p_hasta end, 'por', auth.uid(), 'en', now()), now())
  on conflict (clave) do update set valor = excluded.valor, actualizado_en = now();
end $$;

revoke execute on function public.guardar_alarma_tipo(text, text, integer, boolean), public.fijar_alarmas_resumen_hora(text),
  public.fijar_fuera_oficina(boolean, date) from public, anon;
grant execute on function public.guardar_alarma_tipo(text, text, integer, boolean), public.fijar_alarmas_resumen_hora(text),
  public.fijar_fuera_oficina(boolean, date) to authenticated;

-- ── Primera carga y tareas (solo donde existe pg_cron: Supabase) ───────────────────────────
select public.alarmas_sincronizar(true);

do $cron$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'alarmas-resumen-5-min';
    perform cron.schedule('alarmas-resumen-5-min', '*/5 * * * *', $$select public.alarmas_sincronizar(true)$$);
  end if;
end
$cron$;

-- Reversión del centro de alarmas E2 (vuelve a E1). Borra las alarmas de los 15 tipos de resumen
-- y el resumen diario; las alarmas de E1 y su historial quedan.
set search_path = public, extensions;

do $cron$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'alarmas-resumen-5-min';
  end if;
end
$cron$;

drop function if exists public.alarmas_campana();
drop function if exists public.guardar_alarma_tipo(text, text, integer, boolean);
drop function if exists public.fijar_alarmas_resumen_hora(text);
drop function if exists public.fijar_fuera_oficina(boolean, date);
drop function if exists public.alarmas_sincronizar(boolean);
drop function if exists public.alarmas_generar_resumen(boolean);
drop function if exists public.alarmas_fuentes(boolean);
drop table if exists public.alarma_resumenes;
drop function if exists public.alarmas_fuera_oficina();
drop function if exists public.ve_pendientes();
delete from public.configuracion where clave in ('alarmas_resumen_hora', 'alarmas_fuera_oficina');

-- Alarmas de E2 y escaladas: fuera (el historial se borra con ellas).
delete from public.alarmas where tipo in ('sin_contacto_aviso', 'desvio_ruta', 'aviso_sin_entendido', 'liberado_sin_inspeccion',
  'tarifa_sobre_tarifario', 'pedido_en_riesgo', 'requisito_pedido', 'contrato_copia_fallida', 'mercado_por_revisar',
  'tipo_cambio_revision', 'ajuste_silo', 'parte_sin_aprobar', 'lote_sin_liberar', 'mantenimiento_vencido', 'estiba_diferencias');
update public.alarmas set nivel = nivel_origen where nivel_origen is not null;
delete from public.alarmas where tipo = 'whatsapp_escalada';  -- E2 cambió su referencia (conversación); E1 las vuelve a crear
delete from public.alarma_eventos where accion = 'escalada';
delete from public.alarma_tipos where tipo in ('sin_contacto_aviso', 'desvio_ruta', 'aviso_sin_entendido', 'liberado_sin_inspeccion',
  'tarifa_sobre_tarifario', 'pedido_en_riesgo', 'requisito_pedido', 'contrato_copia_fallida', 'mercado_por_revisar',
  'tipo_cambio_revision', 'ajuste_silo', 'parte_sin_aprobar', 'lote_sin_liberar', 'mantenimiento_vencido', 'estiba_diferencias');
update public.alarma_tipos set plazo_min = null, nombre = 'WhatsApp sin respuesta (escalada)' where tipo = 'whatsapp_escalada';

alter table public.alarma_eventos drop constraint alarma_eventos_accion_check;
alter table public.alarma_eventos add constraint alarma_eventos_accion_check
  check (accion in ('creada', 'tomada', 'pospuesta', 'reabierta', 'resuelta'));
alter table public.alarmas drop constraint alarmas_escalada, drop column escalada_en, drop column nivel_origen;
alter table public.alarma_tipos drop column rapida, drop column actualizado_por, drop column actualizado_en;

-- Funciones de E1, tal como estaban.
create or replace function public.alarmas_fuentes()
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
  -- WhatsApp sin respuesta que ya escaló (45 min).
  select 'whatsapp_escalada', w.id::text,
         'WhatsApp sin respuesta · ' || coalesce(cl.razon_social, cv.nombre_perfil, '+' || cv.telefono),
         'Espera desde las ' || to_char(w.pendiente_desde at time zone 'America/La_Paz', 'HH24:MI'),
         (select 'Atiende ' || us.nombre from public.usuarios us where us.id = cv.asignado_a),
         '/comercial/whatsapp?c=' || cv.id, w.pendiente_desde, '{}'::jsonb
    from (select distinct on (conversacion_id) * from public.wa_alertas
           where nivel = 'escalada' and resuelta_en is null order by conversacion_id, pendiente_desde) w
    join public.wa_conversaciones cv on cv.id = w.conversacion_id
    left join public.clientes cl on cl.id = cv.cliente_id
$$;
revoke all on function public.alarmas_fuentes() from public, anon, authenticated;

create or replace function public.alarmas_sincronizar()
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
  select f.* from public.alarmas_fuentes() f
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

  -- Vivas: refrescar el texto (minutos sin contacto, totales de la semana, etc.).
  update public.alarmas a
     set titulo = left(x.titulo, 200), detalle = left(x.detalle, 400), quien = left(x.quien, 200),
         enlace = x.enlace, datos = coalesce(x.datos, '{}')
    from _alarmas_ahora x
   where a.tipo = x.tipo and a.ref_id = x.ref_id and a.estado <> 'resuelta'
     and (a.titulo, a.detalle, a.quien, a.enlace, a.datos) is distinct from
         (left(x.titulo, 200), left(x.detalle, 400), left(x.quien, 200), x.enlace, coalesce(x.datos, '{}'));

  -- Pospuestas cuyo plazo venció: vuelven a abiertas.
  with re as (
    update public.alarmas set estado = 'abierta', pospuesta_hasta = null
     where estado = 'pospuesta' and pospuesta_hasta <= now()
    returning id
  )
  insert into public.alarma_eventos (alarma_id, accion, nota) select id, 'reabierta', 'Terminó el plazo de espera' from re;

  -- Cerrar las que ya no están en su origen (cierre=origen), las manuales de más de 24 h
  -- y las de tipos apagados.
  with cerradas as (
    update public.alarmas a
       set estado = 'resuelta', pospuesta_hasta = null, resuelta_en = now(),
           resuelta_como = case when not t.activa then 'tipo_apagado' when t.cierre = 'manual' then 'vencida' else 'origen' end
      from public.alarma_tipos t
     where t.tipo = a.tipo and a.estado <> 'resuelta'
       and (not t.activa
            or (t.cierre = 'origen' and not exists (select 1 from _alarmas_ahora x where x.tipo = a.tipo and x.ref_id = a.ref_id))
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
  return n;
end $$;
revoke all on function public.alarmas_sincronizar() from public, anon, authenticated;

select public.alarmas_sincronizar();

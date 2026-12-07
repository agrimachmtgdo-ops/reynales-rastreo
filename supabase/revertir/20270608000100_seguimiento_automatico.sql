-- Revierte 20270608000100_seguimiento_automatico (Corrección 2).
-- Las tareas creadas por el sistema quedan como «manual» y los motivos nuevos de anulación pasan a «otro» (con el detalle).
set search_path = public, extensions;
drop trigger if exists pedidos_seguimiento on public.pedidos;
drop trigger if exists cotizacion_eventos_seguimiento on public.cotizacion_eventos;
drop trigger if exists cotizaciones_seguimiento on public.cotizaciones;
drop trigger if exists tareas_tipo_por_titulo on public.tareas_comerciales;
drop function if exists public.cotizacion_anular(uuid, text, text);
drop function if exists public.cotizacion_pedidos_activos(uuid);
drop function if exists public.seguimiento_pedido_cancelado();
drop function if exists public.seguimiento_pedido_generado();
drop function if exists public.seguimiento_desde_cotizacion();
drop function if exists public.prospecto_mover_solo(uuid, text, uuid, text, text, text);
drop function if exists public.cotizacion_prospectos(uuid);
drop function if exists public.tareas_cerrar_solas(uuid, text[], text);
drop function if exists public.tarea_tipo_por_titulo();
update public.tareas_comerciales set origen = 'manual' where origen = 'sistema';
alter table public.tareas_comerciales drop column if exists tipo, drop column if exists cerrada_sola;
alter table public.tareas_comerciales drop constraint tareas_comerciales_origen_check;
alter table public.tareas_comerciales add constraint tareas_comerciales_origen_check check (origen in ('manual', 'cotizacion', 'whatsapp'));
update public.cotizaciones
   set perdida_detalle = left(concat_ws(': ', case perdida_motivo when 'prueba' then 'Prueba' when 'error_carga' then 'Error al cargar'
                                                                  when 'retracto' then 'El cliente se retractó' end, perdida_detalle), 300),
       perdida_motivo = 'otro'
 where perdida_motivo in ('prueba', 'error_carga', 'retracto');
alter table public.cotizaciones drop constraint cotizaciones_perdida_motivo_check;
alter table public.cotizaciones add constraint cotizaciones_perdida_motivo_check
  check (perdida_motivo in ('precio', 'plazo', 'calidad', 'competidor', 'no_compro', 'flete', 'pago', 'vencida', 'otro'));
alter table public.cotizaciones drop column if exists anulada_en, drop column if exists anulada_por;

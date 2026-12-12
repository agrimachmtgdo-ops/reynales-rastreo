-- Revierte 20270727000100_seguridad_funciones: vuelven las definiciones y los permisos anteriores.
-- No borra ni cambia datos. OJO: deja otra vez abiertas a cualquier sesión (incluida la anónima del chofer)
-- las funciones que la migración había cerrado. Úsela solo si algo del panel dejó de funcionar.

-- 4 · Reglas del contrato
drop policy if exists contrato_reglas_leer on public.contrato_reglas;
create policy contrato_reglas_leer on public.contrato_reglas for select to authenticated using (true);

-- 3 · anon vuelve a tener las tres funciones (como estaban en producción)
grant execute on function public.resumen_programa(date, date, uuid), public.tipos_cambio_anotar(), public.generar_pin_enlace(uuid) to anon;
grant execute on function public.tipos_cambio_anotar() to authenticated;

-- 2 · Definiciones anteriores (sin la validación de rol)
CREATE OR REPLACE FUNCTION public.config_comercial(p_clave text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select valor from public.configuracion where clave = p_clave
$function$

;

CREATE OR REPLACE FUNCTION public.tara_habitual_placa(p_placa text, p_excluir uuid DEFAULT NULL::uuid)
 RETURNS TABLE(mediana numeric, viajes integer)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select round(percentile_cont(0.5) within group (order by t.tara_kg)::numeric, 1), count(*)::integer
    from (select r.tara_kg from public.recepciones_planta r
           where r.placa = upper(btrim(p_placa)) and r.estado = 'cerrada' and r.anulada_en is null
             and (p_excluir is null or r.id <> p_excluir)
           order by r.fecha desc limit 10) t
$function$

;

CREATE OR REPLACE FUNCTION public.cotizacion_pedidos_activos(p_cotizacion uuid)
 RETURNS TABLE(pedido_id uuid, codigo text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select distinct d.id, d.codigo from public.pedidos d
   where d.estado <> 'cancelado'
     and d.id in (select q.pedido_id from public.cotizaciones q where q.id = p_cotizacion
                  union select l.pedido_id from public.cotizacion_lineas l where l.cotizacion_id = p_cotizacion)
$function$

;

CREATE OR REPLACE FUNCTION public.siguiente_numero_proforma()
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  with h as (select extract(year from now() at time zone 'America/La_Paz')::integer as anio),
       ini as (select public.config_comercial('proforma_numero_inicial') as v)
  select public.codigo_cotizacion(h.anio,
           coalesce((select ultimo from public.proforma_numeros where anio = h.anio),
                    case when (ini.v ->> 'anio')::integer = h.anio then coalesce((ini.v ->> 'ultimo')::integer, 0) else 0 end) + 1)
    from h, ini
$function$

;

CREATE OR REPLACE FUNCTION public.sugerir_codigo_muestra()
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  with p as (select 'MT-' || to_char((now() at time zone 'America/La_Paz')::date, 'YYMMDD') || '-' as pre)
  select p.pre || lpad((coalesce(max(substr(a.muestra_codigo, length(p.pre) + 1)::integer), 0) + 1)::text, 2, '0')
    from p left join public.asignaciones a
      on a.muestra_codigo like p.pre || '%' and substr(a.muestra_codigo, length(p.pre) + 1) ~ '^[0-9]{1,4}$'
   group by p.pre
$function$

;

CREATE OR REPLACE FUNCTION public.dias_anticipacion_camiones()
 RETURNS integer
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select coalesce((select (valor #>> '{}')::int from public.configuracion where clave = 'dias_anticipacion_camiones'), 4)
$function$

;

CREATE OR REPLACE FUNCTION public.wa_avisos_estado()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select jsonb_build_object(
    'config', public.wa_avisos_config(),
    'yo', (select count(*) from public.alarma_suscripciones s where s.usuario_id = auth.uid() and s.activa),
    'reciben', to_jsonb(public.wa_avisos_reciben()),
    'final', public.wa_escalar_final(),
    'personas', case when public.ve_pendientes() then coalesce((
      select jsonb_agg(jsonb_build_object('id', u.id, 'nombre', u.nombre, 'celulares', x.n, 'ultimo_ok', x.ok,
                                          'gerencia', u.perfiles && array['gerencia'],
                                          'perfiles', to_jsonb(u.perfiles),
                                          'recibe', u.id = any (public.wa_avisos_reciben()))
                       order by (u.id = any (public.wa_avisos_reciben())) desc, u.nombre)
        from public.usuarios u
        cross join lateral (select count(*) filter (where s.activa) as n, max(s.ultimo_ok_en) as ok
                              from public.alarma_suscripciones s where s.usuario_id = u.id) x
       where u.activo and u.perfiles && array['gerencia', 'administrador', 'comercial']), '[]'::jsonb) end,
    'fallos', case when public.ve_pendientes() then public.wa_ia_fallos_seguidos() end,
    'semana', case when public.ve_pendientes() then (
      select jsonb_build_object('alarmas', count(distinct a.id),
                                'avisos', count(p.id) filter (where p.estado = 'enviado'),
                                'fallidos', count(p.id) filter (where p.estado = 'fallido'))
        from public.alarmas a left join public.alarma_push p on p.alarma_id = a.id
       where a.tipo = 'whatsapp_urgente' and a.creada_en > now() - interval '7 days') end)
$function$

;

-- 1 · Funciones internas: vuelve el EXECUTE de authenticated (como estaba en producción por el privilegio por defecto)
grant execute on function
  public.wa_unir_por_contacto(uuid),
  public.tarea_a_cotizacion(uuid, timestamptz),
  public.tarea_titulo_cotizacion(public.cotizaciones),
  public.tarea_responsable_valido(uuid),
  public.mision_de_envio(uuid),
  public.transbordo_de_envio(uuid),
  public.ultimo_tramo_envio(uuid),
  public.saldo_silo(uuid),
  public.descuento_tabla(uuid, text, numeric),
  public.grado_recepcion(uuid, jsonb),
  public.horas_bloqueo(uuid),
  public.inspeccion_aprobada(uuid),
  public.estiba_cerrada(date, uuid),
  public.estiba_pagada(date, uuid),
  public.rojo_fenol_pendiente(uuid),
  public.contrato_a_precio_lista(uuid),
  public.total_cotizacion(uuid),
  public.precio_neto_cotizacion(uuid),
  public.producto_plantilla(uuid),
  public.tolerancia_pedido(uuid),
  public.sumar_dias_habiles(date, integer),
  public.es_dia_carga(date),
  public.responsable_sugerido_novedad(text, numeric, numeric, text),
  public.unidades_por_tonelada(text),
  public.tipo_tarifa_valido(text),
  public.wa_horario_texto(jsonb),
  public.wa_fuera_horario_texto(jsonb),
  public.wa_ausente(uuid, timestamptz),
  public.wa_responsable_actual(timestamptz),
  public.wa_suplente(uuid, timestamptz),
  public.pago_estiba_json(date, uuid),
  public.pagos_anulados_estiba(date, uuid),
  public.config_numero(text, numeric),
  public.tolerancia_entrega_pct(),
  public.ajustes_cumplimiento(),
  public.alarmas_en_silencio(timestamptz)
to authenticated;

-- Ayudas nuevas (ya no las usa ninguna función tras volver las definiciones anteriores)
drop function if exists public.exigir_permiso(boolean, text);
drop function if exists public.es_llamada_interna();

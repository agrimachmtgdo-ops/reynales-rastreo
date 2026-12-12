-- Seguridad de funciones (revisión del 11-dic-2026).
-- El inicio de sesión anónimo está activo para la app del chofer: cualquiera puede obtener el rol «authenticated».
-- En Supabase toda función nueva del esquema public queda ejecutable por anon y authenticated (privilegio explícito,
-- no solo PUBLIC), así que «revoke ... from public» no basta. Esta migración:
--   1. Quita EXECUTE a public, anon y authenticated en las funciones internas que no revisan permisos
--      (solo las llaman otras funciones SECURITY DEFINER, que corren como dueño y no necesitan el permiso).
--   2. Añade la validación de rol (errcode 42501) en las que llama el panel y entregaban datos a cualquiera.
--   3. Quita a anon tres funciones que no deben ser públicas (resumen_programa, tipos_cambio_anotar, generar_pin_enlace).
--   4. La política contrato_reglas_leer pasa de «true» a es_personal().
-- No cambia datos. Reversión: supabase/revertir/20270727000100_seguridad_funciones.sql

-- ---------------------------------------------------------------------------
-- Ayudas: llamada interna (cron, service_role o SQL Editor) y exigencia de permiso
-- ---------------------------------------------------------------------------
-- Interna = sin sesión de un usuario de la API (anon/authenticated). Una función SECURITY DEFINER llamada por el panel
-- conserva el rol de la sesión, así que dentro del panel cuenta el permiso de la persona.
create or replace function public.es_llamada_interna()
returns boolean language sql stable
set search_path = public as $$
  select coalesce(auth.role(), '') not in ('anon', 'authenticated')
$$;

create or replace function public.exigir_permiso(p_permitido boolean, p_mensaje text default 'No tiene permiso para esta consulta.')
returns void language plpgsql stable
set search_path = public as $$
begin
  if not coalesce(p_permitido, false) and not public.es_llamada_interna() then
    raise exception '%', p_mensaje using errcode = '42501';
  end if;
end $$;

revoke all on function public.es_llamada_interna(), public.exigir_permiso(boolean, text) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 1 · Funciones internas: sin EXECUTE para la API
-- ---------------------------------------------------------------------------
-- Las cinco de la revisión (más tara_habitual_placa y config_comercial, que se validan abajo porque las usa el panel):
--   wa_unir_por_contacto  · la llaman cliente_contacto_guardar y prospecto_contactos_al_cliente.
--   tarea_a_cotizacion    · la llaman tarea_guardar, tarea_hecha, tarea_posponer y tarea_cancelar.
-- Y las que el recorrido completo encontró sin validación (todas se usan solo desde otras funciones de la base):
revoke all on function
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
from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 2 · Funciones del panel que entregaban datos a cualquiera: validación de rol al inicio
-- ---------------------------------------------------------------------------
-- config_comercial: cualquier fila de configuracion. Mismo alcance que la tabla (política configuracion_leer = es_personal).
create or replace function public.config_comercial(p_clave text)
returns jsonb language sql stable security definer
set search_path = public as $$
  select public.exigir_permiso(public.es_personal(), 'Solo el personal lee la configuración.');
  select valor from public.configuracion where clave = p_clave
$$;

-- tara_habitual_placa: lee recepciones_planta (Producción → Recepciones → salida).
create or replace function public.tara_habitual_placa(p_placa text, p_excluir uuid default null)
returns table (mediana numeric, viajes integer) language sql stable security definer
set search_path = public as $$
  select public.exigir_permiso(public.lee_planta(), 'Solo el personal de planta consulta la tara habitual.');
  select round(percentile_cont(0.5) within group (order by t.tara_kg)::numeric, 1), count(*)::integer
    from (select r.tara_kg from public.recepciones_planta r
           where r.placa = upper(btrim(p_placa)) and r.estado = 'cerrada' and r.anulada_en is null
             and (p_excluir is null or r.id <> p_excluir)
           order by r.fecha desc limit 10) t
$$;

-- cotizacion_pedidos_activos: pedidos de una cotización (ficha de la cotización). Quien puede ver sus precios.
create or replace function public.cotizacion_pedidos_activos(p_cotizacion uuid)
returns table (pedido_id uuid, codigo text) language sql stable security definer
set search_path = public as $$
  select public.exigir_permiso(public.es_personal() and not exists (
           select 1 from public.cotizaciones q where q.id = p_cotizacion and not public.puede_ver_precio(q.cliente_id)),
         'No tiene acceso a esta cotización.');
  select distinct d.id, d.codigo from public.pedidos d
   where d.estado <> 'cancelado'
     and d.id in (select q.pedido_id from public.cotizaciones q where q.id = p_cotizacion
                  union select l.pedido_id from public.cotizacion_lineas l where l.cotizacion_id = p_cotizacion)
$$;

-- siguiente_numero_proforma: número de la próxima proforma (Cotizaciones).
create or replace function public.siguiente_numero_proforma()
returns text language sql stable security definer
set search_path = public as $$
  select public.exigir_permiso(public.es_personal(), 'Solo el personal consulta la numeración.');
  with h as (select extract(year from now() at time zone 'America/La_Paz')::integer as anio),
       ini as (select public.config_comercial('proforma_numero_inicial') as v)
  select public.codigo_cotizacion(h.anio,
           coalesce((select ultimo from public.proforma_numeros where anio = h.anio),
                    case when (ini.v ->> 'anio')::integer = h.anio then coalesce((ini.v ->> 'ultimo')::integer, 0) else 0 end) + 1)
    from h, ini
$$;

-- sugerir_codigo_muestra: código de la próxima muestra (Almacén → ficha del camión).
create or replace function public.sugerir_codigo_muestra()
returns text language sql stable security definer
set search_path = public as $$
  select public.exigir_permiso(public.es_personal(), 'Solo el personal consulta los códigos de muestra.');
  with p as (select 'MT-' || to_char((now() at time zone 'America/La_Paz')::date, 'YYMMDD') || '-' as pre)
  select p.pre || lpad((coalesce(max(substr(a.muestra_codigo, length(p.pre) + 1)::integer), 0) + 1)::text, 2, '0')
    from p left join public.asignaciones a
      on a.muestra_codigo like p.pre || '%' and substr(a.muestra_codigo, length(p.pre) + 1) ~ '^[0-9]{1,4}$'
   group by p.pre
$$;

-- dias_anticipacion_camiones: ajuste de Programa.
create or replace function public.dias_anticipacion_camiones()
returns integer language sql stable security definer
set search_path = public as $$
  select public.exigir_permiso(public.es_personal(), 'Solo el personal consulta este ajuste.');
  select coalesce((select (valor #>> '{}')::int from public.configuracion where clave = 'dias_anticipacion_camiones'), 4)
$$;

grant execute on function
  public.config_comercial(text),
  public.tara_habitual_placa(text, uuid),
  public.cotizacion_pedidos_activos(uuid),
  public.siguiente_numero_proforma(),
  public.sugerir_codigo_muestra(),
  public.dias_anticipacion_camiones()
to authenticated;
revoke all on function
  public.config_comercial(text),
  public.tara_habitual_placa(text, uuid),
  public.cotizacion_pedidos_activos(uuid),
  public.siguiente_numero_proforma(),
  public.sugerir_codigo_muestra(),
  public.dias_anticipacion_camiones()
from public, anon;

-- wa_avisos_estado (Comercial → WhatsApp → Reglas): la configuración de avisos y las personas que los reciben.
do $$
declare
  v_def text := pg_get_functiondef('public.wa_avisos_estado()'::regprocedure);
begin
  -- Se conserva el cuerpo vigente y solo se antepone la validación.
  if position('exigir_permiso' in v_def) = 0 then
    v_def := replace(v_def, E'AS $function$\n', E'AS $function$\n  select public.exigir_permiso(public.es_personal(), ''Solo el personal ve los avisos de WhatsApp.'');\n');
    execute v_def;
  end if;
end $$;
revoke all on function public.wa_avisos_estado() from public, anon;
grant execute on function public.wa_avisos_estado() to authenticated;

-- ---------------------------------------------------------------------------
-- 3 · Funciones que anon no debe ejecutar
-- ---------------------------------------------------------------------------
-- resumen_programa ya exige es_personal(); tipos_cambio_anotar es un disparador; generar_pin_enlace exige puede_editar().
revoke all on function public.resumen_programa(date, date, uuid) from public, anon;
grant execute on function public.resumen_programa(date, date, uuid) to authenticated;
revoke all on function public.tipos_cambio_anotar() from public, anon, authenticated;
revoke all on function public.generar_pin_enlace(uuid) from public, anon;
grant execute on function public.generar_pin_enlace(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- 4 · Reglas del contrato: solo el personal
-- ---------------------------------------------------------------------------
drop policy if exists contrato_reglas_leer on public.contrato_reglas;
create policy contrato_reglas_leer on public.contrato_reglas for select to authenticated using (public.es_personal());

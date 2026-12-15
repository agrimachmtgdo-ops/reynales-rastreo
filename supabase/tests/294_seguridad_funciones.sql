-- Seguridad de funciones (20270727000100): una sesión anónima (la que usa la app del chofer) ya no puede usar las
-- funciones cerradas, y el personal con rol sigue pudiendo.
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
-- Código de error de una sentencia (null si no falla).
create function pg_temp.codigo_de(sql text) returns text language plpgsql as $$
begin
  execute sql;
  return null;
exception when others then
  return sqlstate;
end $$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.codigo_de(text) to authenticated, anon;

-- Datos
insert into auth.users (email, is_anonymous) values (null, true) returning id as anonimo \gset
insert into auth.users (email) values ('adm294@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('log294@reynales.test') returning id as log \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';
insert into public.clientes (razon_social, pais) values ('Cliente 294', 'PE') returning id as cli \gset
select id as dst from public.ubicaciones limit 1 \gset

-- 1 · Permisos: las funciones internas ya no se pueden llamar desde la API
select pg_temp.verificar(not exists (
  select 1 from unnest(array[
    'public.wa_unir_por_contacto(uuid)', 'public.tarea_a_cotizacion(uuid, timestamptz)',
    'public.tarea_titulo_cotizacion(public.cotizaciones)', 'public.tarea_responsable_valido(uuid)',
    'public.mision_de_envio(uuid)', 'public.transbordo_de_envio(uuid)', 'public.ultimo_tramo_envio(uuid)',
    'public.saldo_silo(uuid)', 'public.descuento_tabla(uuid, text, numeric)', 'public.grado_recepcion(uuid, jsonb)',
    'public.horas_bloqueo(uuid)', 'public.inspeccion_aprobada(uuid)', 'public.estiba_cerrada(date, uuid)',
    'public.estiba_pagada(date, uuid)', 'public.rojo_fenol_pendiente(uuid)', 'public.contrato_a_precio_lista(uuid)',
    'public.total_cotizacion(uuid)', 'public.precio_neto_cotizacion(uuid)', 'public.producto_plantilla(uuid)',
    'public.tolerancia_pedido(uuid)', 'public.sumar_dias_habiles(date, integer)', 'public.es_dia_carga(date)',
    'public.responsable_sugerido_novedad(text, numeric, numeric, text)', 'public.unidades_por_tonelada(text)',
    'public.tipo_tarifa_valido(text)', 'public.wa_horario_texto(jsonb)', 'public.wa_fuera_horario_texto(jsonb)',
    'public.wa_ausente(uuid, timestamptz)', 'public.wa_responsable_actual(timestamptz)', 'public.wa_suplente(uuid, timestamptz)',
    'public.pago_estiba_json(date, uuid)', 'public.pagos_anulados_estiba(date, uuid)', 'public.config_numero(text, numeric)',
    'public.tolerancia_entrega_pct()', 'public.ajustes_cumplimiento()', 'public.alarmas_en_silencio(timestamptz)',
    'public.tipos_cambio_anotar()', 'public.es_llamada_interna()', 'public.exigir_permiso(boolean, text)']) f
   where has_function_privilege('authenticated', f::regprocedure, 'execute') or has_function_privilege('anon', f::regprocedure, 'execute')),
  'las funciones internas no son ejecutables por authenticated ni anon');

select pg_temp.verificar(not has_function_privilege('anon', 'public.resumen_programa(date, date, uuid)', 'execute')
                     and not has_function_privilege('anon', 'public.generar_pin_enlace(uuid)', 'execute')
                     and has_function_privilege('authenticated', 'public.resumen_programa(date, date, uuid)', 'execute')
                     and has_function_privilege('authenticated', 'public.generar_pin_enlace(uuid)', 'execute'),
                     'resumen_programa y generar_pin_enlace: solo con sesión, no anon');

-- Solo las funciones públicas por enlace, PIN o código siguen abiertas para anon.
select pg_temp.verificar(not exists (
  select 1 from pg_proc p
   where p.pronamespace = 'public'::regnamespace and p.prosecdef and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not in ('seguimiento_publico', 'seguimiento_pedido_publico', 'seguimiento_eta_publico',
                           'seguimiento_documentos_resumen', 'seguimiento_documentos_publico', 'pase_documento_vigente',
                           'contrato_por_enlace', 'contrato_pdf_por_enlace', 'firmar_contrato_cliente',
                           'verificar_contrato', 'enlace_app_chofer', 'enlace_app_chofer_ios')),
  'anon solo ejecuta las funciones públicas con enlace, PIN o código');

-- 2 · Sesión anónima (como la del chofer): todo falla con 42501 y no ve las reglas del contrato
select set_config('request.jwt.claims', json_build_object('sub', :'anonimo', 'role', 'authenticated', 'is_anonymous', true)::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.codigo_de(format('select public.wa_unir_por_contacto(%L)', gen_random_uuid())) = '42501', 'anónimo: wa_unir_por_contacto rechazada');
select pg_temp.verificar(pg_temp.codigo_de(format('select public.tarea_a_cotizacion(%L, now())', gen_random_uuid())) = '42501', 'anónimo: tarea_a_cotizacion rechazada');
select pg_temp.verificar(pg_temp.codigo_de('select public.config_comercial(''exportador'')') = '42501', 'anónimo: config_comercial rechazada');
select pg_temp.verificar(pg_temp.codigo_de('select * from public.tara_habitual_placa(''1234ABC'', null)') = '42501', 'anónimo: tara_habitual_placa rechazada');
select pg_temp.verificar(pg_temp.codigo_de(format('select * from public.cotizacion_pedidos_activos(%L)', gen_random_uuid())) = '42501', 'anónimo: cotizacion_pedidos_activos rechazada');
select pg_temp.verificar(pg_temp.codigo_de('select public.siguiente_numero_proforma()') = '42501', 'anónimo: siguiente_numero_proforma rechazada');
select pg_temp.verificar(pg_temp.codigo_de('select public.sugerir_codigo_muestra()') = '42501', 'anónimo: sugerir_codigo_muestra rechazada');
select pg_temp.verificar(pg_temp.codigo_de('select public.dias_anticipacion_camiones()') = '42501', 'anónimo: dias_anticipacion_camiones rechazada');
select pg_temp.verificar(pg_temp.codigo_de('select public.wa_avisos_estado()') = '42501', 'anónimo: wa_avisos_estado rechazada');
select pg_temp.verificar(pg_temp.codigo_de('select * from public.resumen_programa(null, null, null)') = '42501', 'anónimo: resumen_programa rechazada');
select pg_temp.verificar(pg_temp.codigo_de(format('select public.saldo_silo(%L)', gen_random_uuid())) = '42501', 'anónimo: saldo_silo rechazada');
select pg_temp.verificar((select count(*) from public.contrato_reglas) = 0, 'anónimo: no ve las reglas del contrato');
reset role;

-- 3 · Personal con rol: sigue pudiendo usarlas (directo y a través de otras funciones)
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.codigo_de('select public.config_comercial(''exportador'')') is null, 'administrador: config_comercial funciona');
select pg_temp.verificar(pg_temp.codigo_de('select * from public.tara_habitual_placa(''1234ABC'', null)') is null, 'administrador: tara_habitual_placa funciona');
select pg_temp.verificar((select count(*) from public.cotizacion_pedidos_activos(gen_random_uuid())) = 0, 'administrador: cotizacion_pedidos_activos funciona');
select pg_temp.verificar(public.siguiente_numero_proforma() is not null, 'administrador: siguiente_numero_proforma (usa config_comercial por dentro)');
select pg_temp.verificar(public.sugerir_codigo_muestra() like 'MT-%', 'administrador: sugerir_codigo_muestra funciona');
select pg_temp.verificar(public.dias_anticipacion_camiones() > 0, 'administrador: dias_anticipacion_camiones funciona');
select pg_temp.verificar(public.wa_avisos_estado() ? 'config', 'administrador: wa_avisos_estado funciona');
select pg_temp.verificar((select count(*) from public.contrato_reglas) = 1, 'administrador: ve las reglas del contrato');
select pg_temp.verificar(pg_temp.codigo_de('select * from public.resumen_programa(current_date, current_date, null)') is null, 'administrador: resumen_programa funciona');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'log', 'role', 'authenticated')::text, false) \gset
set role authenticated;
-- cliente_contacto_guardar llama por dentro a wa_unir_por_contacto (ya sin EXECUTE para la API).
select pg_temp.verificar(public.cliente_contacto_guardar(:'cli', null, 'Contacto 294', null, '+51 9' || lpad((floor(random() * 1e8))::bigint::text, 8, '0'), null, true) is not null,
                         'logística: guardar un contacto sigue uniendo sus chats (función interna)');
-- plazo_pedido llama por dentro a es_dia_carga.
select pg_temp.verificar(pg_temp.codigo_de(format('select public.plazo_pedido(%L, %L, current_date + 30)', :'cli', :'dst')) is null,
                         'logística: plazo_pedido sigue funcionando (usa es_dia_carga por dentro)');
reset role;

-- 4 · Llamada interna (cron o SQL Editor, sin sesión de la API): sin cambios
select set_config('request.jwt.claims', '{}', false) \gset
select pg_temp.verificar(public.config_comercial('exportador') is not distinct from (select valor from public.configuracion where clave = 'exportador'),
                         'llamada interna: config_comercial funciona sin sesión');

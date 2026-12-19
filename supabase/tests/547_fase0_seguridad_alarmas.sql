-- Fase 0 · Seguridad de seis lecturas y orden de las alarmas (responsable, plazo y cierre solo).
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
create function pg_temp.como(usuario uuid, anonimo boolean default false) returns void language sql as $$
  select set_config('request.jwt.claims',
    json_build_object('sub', usuario, 'role', 'authenticated', 'is_anonymous', anonimo)::text, false)
$$;
create function pg_temp.error_de(sql text) returns text language plpgsql as $$
begin
  execute sql;
  return null;
exception when others then
  return sqlerrm;
end $$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.como(uuid, boolean), pg_temp.error_de(text) to authenticated, anon;

insert into auth.users (email) values ('tes547@reynales.test') returning id as tes \gset
insert into auth.users (email) values ('por547@reynales.test') returning id as por \gset
insert into auth.users (is_anonymous) values (true) returning id as chofer \gset
update public.usuarios set activo = true, perfiles = '{tesoreria}' where id = :'tes';
update public.usuarios set activo = true, perfiles = '{porteria}' where id = :'por';
-- Un turno de harina (línea estimada) con el cierre con datos reales encendido (se deja como estaba al final).
select coalesce((select activo from public.controles_produccion where clave = 'cierre_con_datos_reales'), false) as ctl_antes \gset
update public.controles_produccion set activo = true where clave = 'cierre_con_datos_reales';
select t.id as turno from public.turnos_planta t join public.lineas_planta l on l.id = t.linea_id
 where l.registro_produccion = 'estimado' order by t.abierto_en desc nulls last limit 1 \gset

-- 1. Seguridad: la sesión anónima del chofer ya no lee nada de esto.
select pg_temp.como(:'chofer', true);
set role authenticated;
select pg_temp.verificar((select count(*) from public.vl_plantas_lista()) = 0, 'sesión anónima: sin plantas de ventas locales');
select pg_temp.verificar(public.tesoreria_limites() is null, 'sesión anónima: sin límites de tesorería');
select pg_temp.verificar(public.fin_firmas() is null, 'sesión anónima: sin montos de firma');
select pg_temp.verificar((public.faltantes_cierre_turno(:'turno') ->> 'aplica')::boolean = false,
  'sesión anónima: los faltantes del cierre dicen «no aplica»');
select pg_temp.verificar(pg_temp.error_de('select public.erp_saldo(gen_random_uuid(), ''BOB'')') like '%permission denied%', 'saldo del ERP: sin acceso directo');
select pg_temp.verificar(pg_temp.error_de('select public.fin_cuenta_texto(gen_random_uuid())') like '%permission denied%', 'texto de la cuenta: sin acceso directo');
select pg_temp.verificar(pg_temp.error_de('select public.fin_cuenta_vigente(gen_random_uuid())') like '%permission denied%', 'cuenta vigente: sin acceso directo');
select pg_temp.verificar(pg_temp.error_de('select public.erp_kilos_recepcion(gen_random_uuid())') like '%permission denied%', 'kilos de recepción: sin acceso directo');
reset role;

-- El personal sí: tesorería lee sus límites y firmas; portería lee las plantas.
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar(public.tesoreria_limites() ? 'una_aprobacion', 'tesorería lee sus límites');
select pg_temp.verificar(public.fin_firmas() ? 'gerente', 'el personal lee los montos de firma');
select pg_temp.verificar((public.faltantes_cierre_turno(:'turno') ->> 'aplica')::boolean, 'el personal ve los faltantes del cierre');
reset role;
select pg_temp.como(:'por');
set role authenticated;
select pg_temp.verificar((select count(*) from public.vl_plantas_lista()) > 0, 'portería lee las plantas de ventas locales');
reset role;
-- Las funciones de la base (como dueño) siguen usándolas.
select set_config('request.jwt.claims', '{"role": "service_role"}', false) \g /dev/null
select pg_temp.verificar(public.erp_saldo(gen_random_uuid(), 'BOB') = 0, 'las funciones de la base siguen calculando saldos');
select pg_temp.verificar(public.tesoreria_limites() is not null, 'una llamada interna lee los límites');

-- 2. Alarmas: tipos según la tabla aprobada.
select pg_temp.verificar((select plazo_min from public.alarma_tipos where tipo = 'lote_sin_liberar') = 960, 'lote sin liberar sube a gerencia a los 2 días laborales');
select pg_temp.verificar((select cierre_horas from public.alarma_tipos where tipo = 'whatsapp_escalada') = 168, 'WhatsApp sin respuesta se cierra a los 7 días');
select pg_temp.verificar((select cierre_horas from public.alarma_tipos where tipo = 'requisito_pedido') = 360, 'cotización sin contrato se cierra a los 15 días');
select pg_temp.verificar((select cierre_horas from public.alarma_tipos where tipo = 'whatsapp_urgente') = 48, 'WhatsApp urgente se cierra a las 48 h');
select pg_temp.verificar((select not activa from public.alarma_tipos where tipo = 'parte_sin_aprobar'), 'parte diario sin aprobar se apaga (lo cubre turno sin aprobar)');
select pg_temp.verificar((select nivel = 'resumen' and perfiles = '{almacen}' and plazo_min = 480 from public.alarma_tipos where tipo = 'estiba_sin_cuadrilla'),
  'estiba sin cuadrilla: almacén, 1 día y luego gerencia');
select pg_temp.verificar((select nivel = 'resumen' and perfiles = '{administrador}' and plazo_min = 960 from public.alarma_tipos where tipo = 'estiba_semana_sin_cerrar'),
  'semana de estiba sin cerrar: administrador, 2 días y luego gerencia');

-- Cierre solo: un camión sin contacto con plazo de 1 h (solo en esta prueba).
select id as asig from public.asignaciones order by creado_en limit 1 \gset
update public.asignaciones set etapa = 'en_ruta', ultima_senal = now() - interval '5 hours', tel_estado_en = null, emergencia_en = null where id = :'asig';
update public.alarma_tipos set cierre_horas = 1 where tipo = 'sin_contacto';
delete from public.alarmas where tipo = 'sin_contacto' and ref_id = :'asig';
select public.alarmas_sincronizar() \g /dev/null
select pg_temp.verificar((select estado = 'resuelta' and resuelta_como = 'vencida' from public.alarmas where tipo = 'sin_contacto' and ref_id = :'asig'),
  'pasado su plazo, la alarma se cierra sola aunque siga en su origen');
select pg_temp.verificar((select e.nota = 'Cerrada sola a las 1 h' from public.alarma_eventos e join public.alarmas a on a.id = e.alarma_id
                           where a.tipo = 'sin_contacto' and a.ref_id = :'asig' and e.accion = 'resuelta'), 'el historial dice por qué se cerró');
select public.alarmas_sincronizar() \g /dev/null
select pg_temp.verificar((select count(*) from public.alarmas where tipo = 'sin_contacto' and ref_id = :'asig') = 1,
  'no vuelve a abrirse si su origen no trae nada nuevo');
-- Si el origen trae algo más nuevo que el cierre, vuelve (aquí: el cierre fue antes de que empezara).
update public.alarmas set resuelta_en = now() - interval '6 hours' where tipo = 'sin_contacto' and ref_id = :'asig';
update public.alarma_tipos set cierre_horas = null where tipo = 'sin_contacto';
select public.alarmas_sincronizar() \g /dev/null
select pg_temp.verificar((select count(*) from public.alarmas where tipo = 'sin_contacto' and ref_id = :'asig' and estado = 'abierta') = 1,
  'vuelve a abrirse cuando su origen trae algo más nuevo que el cierre');

-- Manuales sin plazo propio: siguen cerrándose a las 24 h desde que se crearon.
insert into public.alarmas (tipo, ref_id, nivel, area, titulo, desde, creada_en)
values ('whatsapp_apertura', 'prueba547', 'decidir', 'comercial', 'Prueba 547', now() - interval '30 hours', now() - interval '2 hours');
select public.alarmas_sincronizar() \g /dev/null
select pg_temp.verificar((select estado <> 'resuelta' from public.alarmas where tipo = 'whatsapp_apertura' and ref_id = 'prueba547'),
  'manual sin plazo propio: a las 2 h sigue abierta');
update public.alarmas set creada_en = now() - interval '25 hours' where tipo = 'whatsapp_apertura' and ref_id = 'prueba547';
select public.alarmas_sincronizar() \g /dev/null
select pg_temp.verificar((select resuelta_como = 'vencida' from public.alarmas where tipo = 'whatsapp_apertura' and ref_id = 'prueba547'),
  'manual sin plazo propio: a las 24 h se cierra sola');
-- Tipo apagado: sus alarmas se cierran.
insert into public.alarmas (tipo, ref_id, nivel, area, titulo) values ('parte_sin_aprobar', '2000-01-01', 'resumen', 'produccion', 'Prueba 547');
select public.alarmas_sincronizar() \g /dev/null
select pg_temp.verificar((select resuelta_como = 'tipo_apagado' from public.alarmas where tipo = 'parte_sin_aprobar' and ref_id = '2000-01-01'),
  'parte diario sin aprobar: las abiertas se cierran por tipo apagado');
update public.controles_produccion set activo = :'ctl_antes'::boolean where clave = 'cierre_con_datos_reales';
delete from public.alarmas where ref_id in ('prueba547', '2000-01-01') or (tipo = 'sin_contacto' and ref_id = :'asig');

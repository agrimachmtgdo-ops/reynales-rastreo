-- Centro de alarmas E2: fuentes de resumen (rápidas y lentas), escalada, reglas, fuera de oficina y resumen diario.
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
create function pg_temp.como(usuario uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', usuario, 'role', 'authenticated')::text, false)
$$;
create function pg_temp.error_de(sql text) returns text language plpgsql as $$
begin
  execute sql;
  return null;
exception when others then
  return sqlerrm;
end $$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.como(uuid), pg_temp.error_de(text) to authenticated, anon;

insert into auth.users (email, raw_user_meta_data) values ('ger234@reynales.test', '{"nombre": "Gerente 234"}') returning id as ger \gset
insert into auth.users (email, raw_user_meta_data) values ('adm234@reynales.test', '{"nombre": "Admin 234"}') returning id as adm \gset
insert into auth.users (email, raw_user_meta_data) values ('log234@reynales.test', '{"nombre": "Logística 234"}') returning id as log \gset
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';

select pg_temp.verificar((select count(*) = 23 from public.alarma_tipos), '23 tipos de alarma (8 de E1 + 15 de resumen)');
select pg_temp.verificar((select plazo_min = 30 from public.alarma_tipos where tipo = 'whatsapp_escalada'), 'WhatsApp sube a los 30 min laborales');

-- Todo el día es «laboral» para la prueba (se restaura al final).
select valor as horario_antes from public.configuracion where clave = 'whatsapp_horario' \gset
insert into public.configuracion (clave, valor) values ('whatsapp_horario',
  '{"1":["00:00","23:59"],"2":["00:00","23:59"],"3":["00:00","23:59"],"4":["00:00","23:59"],"5":["00:00","23:59"],"6":["00:00","23:59"],"7":["00:00","23:59"]}')
on conflict (clave) do update set valor = excluded.valor;
delete from public.feriados where fecha >= current_date - 2;

-- Rápida: camión sin contacto 3 h → «Resumen» (no urgente).
select id as a1 from public.asignaciones order by creado_en limit 1 \gset
update public.asignaciones set etapa = 'en_ruta', ultima_senal = now() - interval '3 hours', tel_estado_en = null, emergencia_en = null where id = :'a1';
select public.alarmas_sincronizar() \g /dev/null
select pg_temp.verificar((select nivel = 'resumen' from public.alarmas where tipo = 'sin_contacto_aviso' and ref_id = :'a1' and estado = 'abierta'), 'sin contacto 3 h: alarma de resumen');
select pg_temp.verificar(not exists (select 1 from public.alarmas where tipo = 'sin_contacto' and ref_id = :'a1' and estado <> 'resuelta'), 'todavía no es urgente');
-- A las 5 h pasa a urgente y la de resumen se cierra.
update public.asignaciones set ultima_senal = now() - interval '5 hours' where id = :'a1';
select public.alarmas_sincronizar() \g /dev/null
select pg_temp.verificar((select count(*) = 1 from public.alarmas where tipo = 'sin_contacto' and ref_id = :'a1' and estado = 'abierta')
  and not exists (select 1 from public.alarmas where tipo = 'sin_contacto_aviso' and ref_id = :'a1' and estado <> 'resuelta'), 'a las 4 h sube a urgente y la ámbar se cierra');
update public.asignaciones set ultima_senal = now() where id = :'a1';

-- Lenta: tipo de cambio por confirmar. Solo se revisa con p_todas.
delete from public.tipos_cambio_revision;
insert into public.tipos_cambio_revision (fecha, bs_por_usd, anterior, variacion_pct) values (current_date, 7.5, 6.96, 7.76);
select public.alarmas_sincronizar(false) \g /dev/null
select pg_temp.verificar(not exists (select 1 from public.alarmas where tipo = 'tipo_cambio_revision' and estado <> 'resuelta'), 'las lentas no se revisan cada minuto');
select public.alarmas_sincronizar(true) \g /dev/null
select id as tc from public.alarmas where tipo = 'tipo_cambio_revision' and ref_id = current_date::text and estado = 'abierta' \gset
select pg_temp.verificar(:'tc' is not null, 'cada 5 minutos aparece el tipo de cambio por confirmar');
select public.alarmas_sincronizar(false) \g /dev/null
select pg_temp.verificar((select estado = 'abierta' from public.alarmas where id = :'tc'), 'la vuelta rápida no cierra las lentas');

-- Escalada: 240 min laborales sin resolver → «Escaladas».
update public.alarmas set creada_en = now() - interval '3 hours' where id = :'tc';
select public.alarmas_sincronizar() \g /dev/null
select pg_temp.verificar((select nivel = 'resumen' and escalada_en is null from public.alarmas where id = :'tc'), 'antes del plazo no escala');
update public.alarmas set creada_en = now() - interval '5 hours' where id = :'tc';
select public.alarmas_sincronizar() \g /dev/null
select pg_temp.verificar((select nivel = 'escalada' and nivel_origen = 'resumen' and escalada_en is not null from public.alarmas where id = :'tc'), 'pasado el plazo sube a escaladas');
select pg_temp.verificar((select nota like 'Sin resolver 4 h laborales%' from public.alarma_eventos where alarma_id = :'tc' and accion = 'escalada'), 'historial: escalada con su plazo');
-- Fuera del horario laboral no corre el plazo.
update public.configuracion set valor = '{}' where clave = 'whatsapp_horario';
insert into public.tipos_cambio_revision (fecha, bs_por_usd) values (current_date - 1, 7.4);
select public.alarmas_sincronizar(true) \g /dev/null
update public.alarmas set creada_en = now() - interval '10 hours' where tipo = 'tipo_cambio_revision' and ref_id = (current_date - 1)::text;
select public.alarmas_sincronizar() \g /dev/null
select pg_temp.verificar((select nivel = 'resumen' from public.alarmas where tipo = 'tipo_cambio_revision' and ref_id = (current_date - 1)::text and estado = 'abierta'), 'sin horario laboral el plazo no corre');
-- Tomada (en atención) no escala.
select pg_temp.como(:'adm');
select id as tc2 from public.alarmas where tipo = 'tipo_cambio_revision' and ref_id = (current_date - 1)::text and estado = 'abierta' \gset
set role authenticated;
select public.alarma_tomar(:'tc2') \g /dev/null
reset role;
update public.configuracion set valor = '{"1":["00:00","23:59"],"2":["00:00","23:59"],"3":["00:00","23:59"],"4":["00:00","23:59"],"5":["00:00","23:59"],"6":["00:00","23:59"],"7":["00:00","23:59"]}' where clave = 'whatsapp_horario';
select public.alarmas_sincronizar() \g /dev/null
select pg_temp.verificar((select escalada_en is null from public.alarmas where id = :'tc2'), 'la que alguien tomó no escala');

-- Reglas: gerencia cambia el nivel; las vivas lo siguen. Logística no puede.
select pg_temp.como(:'ger');
set role authenticated;
select public.guardar_alarma_tipo('tipo_cambio_revision', 'decidir', 120, true) \g /dev/null
reset role;
select public.alarmas_sincronizar() \g /dev/null
select pg_temp.verificar((select nivel = 'decidir' from public.alarmas where id = :'tc2'), 'la regla cambia el nivel de las vivas');
select pg_temp.verificar((select nivel = 'escalada' from public.alarmas where id = :'tc'), 'una escalada se queda escalada');
select pg_temp.verificar((select actualizado_por = :'ger' from public.alarma_tipos where tipo = 'tipo_cambio_revision'), 'queda quién cambió la regla');
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de('select public.guardar_alarma_tipo(''tipo_cambio_revision'', ''resumen'', 60, true)') like '%Solo gerencia%', 'logística no cambia reglas');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de('select public.guardar_alarma_tipo(''tipo_cambio_revision'', ''resumen'', 2, true)') like '%5 minutos a 7 días%', 'plazo entre 5 min y 7 días');
select pg_temp.verificar(pg_temp.error_de('select public.fijar_alarmas_resumen_hora(''7:30'')') like '%07:30%', 'hora del resumen con formato HH:MM');
select public.guardar_alarma_tipo('tipo_cambio_revision', 'resumen', 240, true) \g /dev/null

-- Fuera de oficina: gerencia deja de sonar y suena el administrador.
select pg_temp.verificar((select (public.alarmas_campana() ->> 'suena')::boolean), 'a gerencia le suenan «Por decidir» y «Escaladas»');
select pg_temp.como(:'adm');
select pg_temp.verificar(not (select (public.alarmas_campana() ->> 'suena')::boolean), 'al administrador no, mientras gerencia está');
select pg_temp.como(:'ger');
select public.fijar_fuera_oficina(true, current_date + 3) \g /dev/null
select pg_temp.verificar(not (select (public.alarmas_campana() ->> 'suena')::boolean) and (select (public.alarmas_campana() ->> 'fuera_oficina')::boolean), 'fuera de oficina: a gerencia no le suena');
select pg_temp.como(:'adm');
select pg_temp.verificar((select (public.alarmas_campana() ->> 'suena')::boolean), 'fuera de oficina: le suena al administrador');
select pg_temp.verificar(pg_temp.error_de('select public.fijar_fuera_oficina(true, current_date - 1)') like '%anterior a hoy%', 'la fecha de regreso no puede ser pasada');
select public.fijar_fuera_oficina(false, null) \g /dev/null
select pg_temp.como(:'log');
select pg_temp.verificar((select public.alarmas_campana() is null), 'la campana no responde a quien no ve Pendientes');
reset role;
-- Fuera de oficina que ya pasó su fecha se apaga solo.
update public.configuracion set valor = jsonb_build_object('activo', true, 'hasta', current_date - 1) where clave = 'alarmas_fuera_oficina';
select pg_temp.verificar(not public.alarmas_fuera_oficina(), 'fuera de oficina vence solo después de la fecha');
update public.configuracion set valor = '{"activo": false, "hasta": null}' where clave = 'alarmas_fuera_oficina';

-- Resumen diario.
delete from public.alarma_resumenes;
update public.configuracion set valor = '"23:59"' where clave = 'alarmas_resumen_hora';
select pg_temp.verificar(not public.alarmas_generar_resumen(false) or (now() at time zone 'America/La_Paz')::time >= time '23:59', 'antes de la hora no se genera');
select pg_temp.verificar(public.alarmas_generar_resumen(true), 'se genera el resumen');
select pg_temp.verificar((select datos -> 'tipos' @> '[{"tipo": "tipo_cambio_revision"}]' and (datos -> 'abiertas' ->> 'escalada')::int >= 1
  from public.alarma_resumenes where fecha = (now() at time zone 'America/La_Paz')::date), 'el resumen lista lo pendiente por tipo y las escaladas');
update public.configuracion set valor = '"00:00"' where clave = 'alarmas_resumen_hora';
select pg_temp.verificar(not public.alarmas_generar_resumen(false), 'una sola vez por día');
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar((select count(*) = 1 from public.alarma_resumenes), 'gerencia ve el resumen');
select pg_temp.verificar((select (public.alarmas_campana() ->> 'resumen') is not null), 'la campana sabe que hay resumen de hoy');
select pg_temp.como(:'log');
select pg_temp.verificar((select count(*) = 0 from public.alarma_resumenes), 'logística no ve el resumen');
select pg_temp.verificar((select count(*) > 0 from public.alarmas where tipo = 'sin_contacto_aviso'), 'logística ve las de resumen de su área');
reset role;
update public.configuracion set valor = '"07:30"' where clave = 'alarmas_resumen_hora';

-- Al resolverse en su origen, la escalada también se cierra.
delete from public.tipos_cambio_revision;
select public.alarmas_sincronizar(true) \g /dev/null
select pg_temp.verificar((select estado = 'resuelta' and resuelta_como = 'origen' from public.alarmas where id = :'tc'), 'la escalada se cierra al resolverse');

-- Permisos.
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.alarmas_generar_resumen(boolean)', 'execute')
  and not has_function_privilege('authenticated', 'public.alarmas_sincronizar(boolean)', 'execute')
  and not has_function_privilege('authenticated', 'public.alarmas_fuentes(boolean)', 'execute')
  and has_function_privilege('authenticated', 'public.guardar_alarma_tipo(text, text, integer, boolean)', 'execute')
  and not has_function_privilege('anon', 'public.guardar_alarma_tipo(text, text, integer, boolean)', 'execute')
  and not has_table_privilege('anon', 'public.alarma_resumenes', 'select'), 'permisos de E2');

-- Todas las fuentes lentas corren sin error.
select pg_temp.verificar((select count(*) >= 0 from public.alarmas_fuentes(true)), 'las 23 fuentes corren');

-- Restaurar.
update public.configuracion set valor = :'horario_antes'::jsonb where clave = 'whatsapp_horario';

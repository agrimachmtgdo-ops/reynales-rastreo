-- Alertas de conexión del chofer (E1): puntos atrasados del último envío, estado del teléfono,
-- incidencia «sin_contacto» a las 4 h (una por silencio) y tiempos ajustables solo por el administrador.
\set QUIET on
\pset tuples_only on
\pset format unaligned

create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then
    raise exception 'FALLÓ: %', mensaje;
  end if;
  raise notice 'ok - %', mensaje;
end $$;
create function pg_temp.error_de(sql text) returns text language plpgsql as $$
begin
  execute sql;
  return null;
exception when others then
  return sqlerrm;
end $$;
create function pg_temp.como(usuario uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', usuario, 'role', 'authenticated')::text, false)
$$;
create function pg_temp.como_chofer(usuario uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', usuario, 'role', 'authenticated', 'is_anonymous', true)::text, false)
$$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text), pg_temp.como(uuid), pg_temp.como_chofer(uuid) to authenticated, anon;

insert into auth.users (email) values ('adm151@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('log151@reynales.test') returning id as log \gset
insert into auth.users (is_anonymous) values (true) returning id as chofer \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';

insert into public.clientes (razon_social, pais) values ('Cliente 151', 'BO') returning id as cli \gset
select id as dest from public.ubicaciones where nombre = 'La Paz' \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
insert into public.transportistas (razon_social, telefono) values ('Trans 151', '+59170000151') returning id as t1 \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer 151') returning id as c1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1510ABC') returning id as v1 \gset
insert into public.misiones (cliente_id, origen_id, destino_id, factura)
  values (:'cli', :'fab', :'dest', 'F-151') returning id as m1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id)
  values (:'m1', :'t1', :'c1', :'v1') returning id as a1 \gset

select pg_temp.como(:'adm');
set role authenticated;
select codigo as codigo from public.crear_invitacion(:'a1') \gset
reset role;
select version as pol from public.politicas_rastreo where vigente \gset
select pg_temp.como_chofer(:'chofer');
set role authenticated;
select public.activar_invitacion(:'codigo', 'android-151') \g /dev/null
select public.aceptar_politica(:'a1', :'pol') \g /dev/null
select public.marcar_etapa_chofer(:'a1', 'cargado') \g /dev/null
reset role;
-- El viaje empezó hace 10 h (los puntos guardados sin señal son posteriores).
update public.eventos set ocurrido_en = now() - interval '10 hours' where asignacion_id = :'a1' and etapa_nueva = 'cargado';

-- Envío tras 8 h sin señal: 3 puntos, el más antiguo de hace 8 h.
select extract(epoch from now() - interval '8 hours')::bigint as t1s,
       extract(epoch from now() - interval '4 hours')::bigint as t2s,
       extract(epoch from now() - interval '30 minutes')::bigint as t3s \gset
select pg_temp.como_chofer(:'chofer');
set role authenticated;
select public.registrar_posiciones_v2(:'a1',
  format('[[%s,-2144765,-6407910,40,20,0],[%s,-2144700,-6407800,30,20,0],[%s,-2144600,-6407700,0,20,0]]', :'t1s', :'t2s', :'t3s')::jsonb,
  '{"v":"0.2.0","bat":37,"carga":false,"gps":true,"perm":true,"cola":0,"ahorro":true,"red":true}'::jsonb) \g /dev/null
reset role;
select pg_temp.verificar((select tel_lote_puntos = 3 and abs(extract(epoch from tel_lote_desde - (now() - interval '8 hours'))) < 2
                            from public.asignaciones where id = :'a1'), 'guarda cuántos puntos llegaron y desde cuándo');
select pg_temp.verificar((select tel_pendientes = 0 and tel_ahorro and tel_datos and tel_bateria = 37
                            from public.asignaciones where id = :'a1'), 'guarda cola, ahorro de batería y datos móviles');

-- Un segundo lote del mismo envío (segundos después) se suma y conserva el punto más antiguo.
select extract(epoch from now() - interval '20 minutes')::bigint as t4s \gset
select pg_temp.como_chofer(:'chofer');
set role authenticated;
select public.registrar_posiciones_v2(:'a1', format('[[%s,-2144500,-6407600,10,20,0]]', :'t4s')::jsonb, '{"v":"0.2.0","cola":"x"}'::jsonb) \g /dev/null
reset role;
select pg_temp.verificar((select tel_lote_puntos = 4 and tel_lote_desde < now() - interval '7 hours' and tel_pendientes = 0
                            from public.asignaciones where id = :'a1'), 'suma lotes seguidos e ignora valores inválidos');

-- Un envío sin meta (app anterior) también marca el contacto y los puntos.
update public.asignaciones set tel_estado_en = now() - interval '10 minutes' where id = :'a1';
select extract(epoch from now() - interval '5 minutes')::bigint as t5s \gset
select pg_temp.como_chofer(:'chofer');
set role authenticated;
select public.registrar_posiciones_v2(:'a1', format('[[%s,-2144400,-6407500,10,20,0]]', :'t5s')::jsonb) \g /dev/null
reset role;
select pg_temp.verificar((select tel_lote_puntos = 1 and tel_estado_en > now() - interval '1 minute' from public.asignaciones where id = :'a1'),
  'sin meta: registra el contacto y reinicia la cuenta de puntos');

-- Incidencia a las 4 h sin contacto, una sola vez por silencio.
update public.asignaciones set etapa = 'en_ruta', ultima_senal = now() - interval '5 hours', tel_estado_en = now() - interval '4 hours 30 minutes' where id = :'a1';
select pg_temp.verificar(public.revisar_sin_contacto() = 1, 'registra la incidencia a las 4 h sin contacto');
select pg_temp.verificar(public.revisar_sin_contacto() = 0, 'no la repite en el mismo silencio');
select pg_temp.verificar((select detalle ->> 'motivo' = 'sin_contacto' and (detalle ->> 'minutos')::int between 269 and 271
                            from public.eventos where asignacion_id = :'a1' and tipo = 'incidencia' and detalle ->> 'motivo' = 'sin_contacto'),
  'la incidencia guarda desde cuándo y cuántos minutos');
update public.asignaciones set tel_estado_en = now() - interval '3 hours' where id = :'a1';
select pg_temp.verificar(public.revisar_sin_contacto() = 0, 'menos de 4 h: no registra');
update public.asignaciones set etapa = 'entregado', tel_estado_en = now() - interval '9 hours' where id = :'a1';
select pg_temp.verificar(public.revisar_sin_contacto() = 0, 'un viaje cerrado no registra');

-- Tiempos ajustables: solo administrador, con límites.
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de('select public.fijar_minutos_sin_contacto(60, 120)') like 'Solo el administrador%', 'logística no cambia los tiempos');
select pg_temp.verificar(pg_temp.error_de('select public.revisar_sin_contacto()') is not null, 'el panel no ejecuta la revisión');
reset role;
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de('select public.fijar_minutos_sin_contacto(120, 60)') like '%mayor que el aviso%', 'la alerta debe ser mayor que el aviso');
select public.fijar_minutos_sin_contacto(90, 180) \g /dev/null
reset role;
select pg_temp.verificar((select public.config_entero('sin_contacto_alerta_min', 0) = 180 and public.config_entero('sin_contacto_aviso_min', 0) = 90), 'el administrador cambia los tiempos');
update public.configuracion set valor = case clave when 'sin_contacto_aviso_min' then '120'::jsonb else '240'::jsonb end where clave in ('sin_contacto_aviso_min', 'sin_contacto_alerta_min');

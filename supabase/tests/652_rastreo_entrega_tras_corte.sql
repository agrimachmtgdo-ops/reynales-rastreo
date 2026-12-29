-- Rastreo tras un corte (T11) y entrega guardada sin red (T12, parte del servidor): los puntos atrasados conservan su hora y no pasan por actuales.
\set QUIET on
\pset tuples_only on
\pset format unaligned

create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
create function pg_temp.error_de(sql text) returns text language plpgsql as $$
begin
  execute sql;
  return null;
exception when others then
  return sqlerrm;
end $$;
-- Ejecuta y deshace: 'FILAS:n' o el texto del error.
create function pg_temp.filas(sql text) returns text language plpgsql as $$
declare n int;
begin
  begin
    execute sql;
    get diagnostics n = row_count;
    raise exception 'FILAS:%', n;
  exception when others then
    return sqlerrm;
  end;
end $$;
create function pg_temp.como(usuario uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', usuario, 'role', 'authenticated')::text, false)
$$;
create function pg_temp.como_chofer(usuario uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', usuario, 'role', 'authenticated', 'is_anonymous', true)::text, false)
$$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text), pg_temp.filas(text),
  pg_temp.como(uuid), pg_temp.como_chofer(uuid) to authenticated, anon;

begin;
insert into auth.users (email) values ('adm652@reynales.test') returning id as adm \gset
insert into auth.users (is_anonymous) values (true) returning id as chofer \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
insert into public.clientes (razon_social, pais) values ('Cliente 652', 'PE') returning id as cli \gset
select id as puno from public.ubicaciones where nombre = 'Puno' \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
insert into public.transportistas (razon_social) values ('Trans 652') returning id as t1 \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer 652') returning id as c1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '6520AAA') returning id as v1 \gset
insert into public.misiones (cliente_id, origen_id, destino_id, fuera_programa_motivo) values (:'cli', :'fab', :'puno', 'Prueba 652') returning id as m1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m1', :'t1', :'c1', :'v1') returning id as a1 \gset
select version as vig from public.politicas_rastreo where vigente \gset
select pg_temp.como(:'adm');
set role authenticated;
select codigo as cod1 from public.crear_invitacion(:'a1') \gset
reset role;
select pg_temp.como_chofer(:'chofer');
set role authenticated;
select public.activar_invitacion(:'cod1', 'tel-652') \g /dev/null
select public.aceptar_politica(:'a1', :'vig') \g /dev/null
reset role;
select public.aplicar_etapa(:'a1', 'en_ruta', 'sistema', now() - interval '6 hours', '{}') \g /dev/null
select extract(epoch from date_trunc('second', now()))::bigint as t0 \gset

-- T11: llega primero el punto de ahora y después el lote de hace tres horas que quedó en el teléfono.
select pg_temp.como_chofer(:'chofer');
set role authenticated;
select public.registrar_posiciones(:'a1', jsonb_build_array(jsonb_build_array(:t0 - 60, -1800000, -6500000, 40, 10, 0))) ->> 'nuevas' as n1 \gset
select public.registrar_posiciones(:'a1', jsonb_build_array(jsonb_build_array(:t0 - 10800, -1900000, -6450000, 40, 10, 0), jsonb_build_array(:t0 - 10740, -1899000, -6450000, 40, 10, 0))) ->> 'nuevas' as n2 \gset
select public.registrar_posiciones(:'a1', jsonb_build_array(jsonb_build_array(:t0 - 10800, -1900000, -6450000, 40, 10, 0))) ->> 'nuevas' as n3 \gset
reset role;
select pg_temp.verificar(:n1 = 1 and :n2 = 2 and :n3 = 0, 'los atrasados se guardan y el reenvío no los duplica');
select pg_temp.verificar((select ultima_senal = to_timestamp(:t0 - 60) and round(ultima_lat::numeric, 2) = -18.00 from public.asignaciones where id = :'a1'), 'la posición actual no retrocede con los puntos atrasados');
select pg_temp.verificar((select count(*) = 2 and bool_and(recibido_en - capturado_en > interval '2 hours 50 minutes') from public.posiciones where asignacion_id = :'a1' and capturado_en < now() - interval '2 hours'),
  'cada punto conserva su hora de GPS y la de recepción');

-- T12: la entrega confirmada hace dos horas, enviada dos veces porque se perdió la respuesta.
select jsonb_build_object('recibido_por', 'Recepción 652', 'completo', false, 'kg', 29000, 'novedad', 'sin_novedad', 'sin_guia', true, 'retraso_s', 7200) as datos \gset
select pg_temp.como_chofer(:'chofer');
set role authenticated;
select coalesce(public.registrar_entrega_chofer(:'a1', :'datos'::jsonb, now() - interval '2 hours') ->> 'repetida', 'false') as r1 \gset
select public.registrar_entrega_chofer(:'a1', :'datos'::jsonb, now() - interval '2 hours') ->> 'repetida' as r2 \gset
select public.registrar_posiciones(:'a1', jsonb_build_array(jsonb_build_array(:t0 - 30, -1810000, -6500000, 40, 10, 0))) as despues \gset
reset role;
select pg_temp.verificar(:'r1' = 'false' and :'r2' = 'true' and (select count(*) = 1 from public.pruebas_entrega where asignacion_id = :'a1'), 'una sola entrega aunque se envíe dos veces');
select pg_temp.verificar((select count(*) = 1 and bool_and(abs(extract(epoch from now() - ocurrido_en) - 7200) < 5) from public.eventos where asignacion_id = :'a1' and etapa_nueva = 'entregado'), 'un solo «entregado», con la hora en que el chofer la confirmó');
select pg_temp.verificar(not (:'despues'::jsonb ->> 'rastrear')::boolean and (:'despues'::jsonb ->> 'nuevas')::int = 0, 'el rastreo queda detenido');
rollback;

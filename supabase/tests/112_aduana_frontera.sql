-- Aduana y frontera: canal, levante y horas por paso de frontera (registra logística).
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
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text), pg_temp.como(uuid) to authenticated, anon;

insert into auth.users (email) values ('log112@reynales.test') returning id as log \gset
insert into auth.users (email) values ('ger112@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, rol = 'despacho' where id = :'log';
update public.usuarios set activo = true, rol = 'gerencia' where id = :'ger';
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
select id as puno from public.ubicaciones where nombre = 'Puno' \gset
select id as desa from public.ubicaciones where nombre = 'Paso fronterizo Desaguadero' \gset
insert into public.clientes (razon_social, pais) values ('Cliente 112', 'PE') returning id as cli \gset
insert into public.transportistas (razon_social) values ('Trans 112') returning id as t1 \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer 112') returning id as c1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1120ABC') returning id as v1 \gset
insert into public.misiones (cliente_id, origen_id, destino_id, factura) values (:'cli', :'fab', :'puno', 'F-112') returning id as m1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m1', :'t1', :'c1', :'v1') returning id as a1 \gset
grant select on public.pasos_frontera to authenticated;


select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_paso_frontera(%L, %L, 'verde')$$, :'a1', :'desa')) like '%todavía no salió%',
  'un camión programado no registra aduana');
reset role;
select public.aplicar_etapa(:'a1', 'en_ruta', 'despacho', now() - interval '8 hours') \g /dev/null

select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_paso_frontera(%L, %L, 'verde')$$, :'a1', :'desa')) like '%Solo el administrador o logística%',
  'gerencia no registra la aduana');
reset role;

select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_paso_frontera(%L, %L, 'verde')$$, :'a1', :'puno')) like '%paso de frontera del catálogo%',
  'solo se registra en un paso de frontera');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_paso_frontera(%L, %L, 'azul')$$, :'a1', :'desa')) is not null,
  'el canal es verde, amarillo o rojo');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_paso_frontera(%L, %L, p_levante => now() + interval '2 hours')$$, :'a1', :'desa')) like '%futuras%',
  'no se aceptan horas futuras');

select public.registrar_paso_frontera(:'a1', :'desa', 'verde', 'DIM-0001', 'Agencia Andina',
  now() - interval '3 hours', now() - interval '2 hours', now() - interval '1 hour') as p1 \gset
select pg_temp.verificar((select canal = 'verde' and numero_declaracion = 'DIM-0001' and levante_en is not null and salida_en is null
                            from public.pasos_frontera where id = :'p1'), 'logística registra canal, declaración y levante');
-- Un dato en blanco no borra lo registrado; se completa la salida.
select public.registrar_paso_frontera(:'a1', :'desa', p_salida => now() - interval '30 minutes') \g /dev/null
select pg_temp.verificar((select canal = 'verde' and agente = 'Agencia Andina' and salida_en is not null and count(*) over () = 1
                            from public.pasos_frontera where asignacion_id = :'a1'), 'corregir completa sin borrar ni duplicar');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_paso_frontera(%L, %L, p_levante => now() - interval '5 hours')$$, :'a1', :'desa')) like '%orden de las horas%',
  'el levante no puede ser antes de la llegada');
select pg_temp.verificar((select count(*) from public.pasos_frontera) = 1, 'gerencia y logística leen los pasos (personal)');
reset role;
select pg_temp.verificar((select count(*) from public.eventos where asignacion_id = :'a1' and detalle ->> 'motivo' = 'aduana') = 2,
  'cada registro queda en el historial');
select pg_temp.verificar((select count(*) from public.eventos where asignacion_id = :'a1' and detalle ->> 'motivo' = 'canal_rojo') = 0,
  'canal verde no deja alerta');

select pg_temp.como(:'log');
set role authenticated;
select public.registrar_paso_frontera(:'a1', :'desa', 'rojo') \g /dev/null
select public.registrar_paso_frontera(:'a1', :'desa', 'rojo') \g /dev/null
reset role;
select pg_temp.verificar((select count(*) from public.eventos where asignacion_id = :'a1' and tipo = 'incidencia' and detalle ->> 'motivo' = 'canal_rojo') = 1,
  'canal rojo deja una sola alerta');

set role anon;
select pg_temp.verificar(pg_temp.error_de('select count(*) from public.pasos_frontera') is not null, 'el público no lee la aduana');
reset role;

\echo '✔ 112_aduana_frontera'

-- Nuevo pedido · paso 3: feriados por país, días de recepción del cliente, días de viaje por ruta,
-- días de carga de la planta y plazo del pedido. Todo se deshace al final.
\set QUIET on
\pset tuples_only on
\pset format unaligned
begin;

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

-- ---------- Datos ----------
insert into auth.users (email) values ('adm264@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, rol = 'administrador', perfiles = array['administrador'], nombre = 'Admin 264' where id = :'adm';
insert into auth.users (email) values ('com264@reynales.test') returning id as com \gset
insert into auth.users (email) values ('log264@reynales.test') returning id as log \gset
select pg_temp.como(:'adm');
set role authenticated;
select public.registrar_personal('com264@reynales.test', 'Comercial 264', 'comercial') \g /dev/null
select public.registrar_personal('log264@reynales.test', 'Logística 264', 'logistica') \g /dev/null
reset role;
update public.usuarios set perfiles = array['comercial'] where id = :'com';
update public.usuarios set perfiles = array['logistica'] where id = :'log';

insert into public.ubicaciones (nombre, pais, tipo, lat, lon) values ('Planta 264', 'BO', 'fabrica', -21.9, -63.6) returning id as planta \gset
insert into public.ubicaciones (nombre, pais, tipo, lat, lon) values ('Destino PE 264', 'PE', 'destino', -16.5, -69.0) returning id as dpe \gset
insert into public.ubicaciones (nombre, pais, tipo, lat, lon) values ('Destino BO 264', 'BO', 'destino', -16.5, -68.2) returning id as dbo \gset
insert into public.rutas (nombre, origen_id, destino_id, trazado, distancia_km, duracion_min, estado)
values ('Planta 264 → Destino PE 264', :'planta', :'dpe', 'LINESTRING(-63.6 -21.9, -69 -16.5)', 1500, 1340, 'aprobada') returning id as rpe \gset
insert into public.rutas (nombre, origen_id, destino_id, trazado, distancia_km, duracion_min, estado)
values ('Planta 264 → Destino BO 264', :'planta', :'dbo', 'LINESTRING(-63.6 -21.9, -68.2 -16.5)', 1300, 1340, 'aprobada') returning id as rbo \gset
insert into public.clientes (razon_social, pais) values ('Cliente 264 L-S', 'PE') returning id as cls \gset
insert into public.clientes (razon_social, pais, dias_recepcion) values ('Cliente 264 L-V', 'PE', '{1,2,3,4,5}') returning id as clv \gset

-- ---------- Feriados por país ----------
-- (otra prueba de la suite vacía los feriados de Bolivia: se aseguran los que usa esta)
insert into public.feriados (fecha, pais, nombre) values ('2026-12-25', 'BO', 'Navidad'), ('2027-05-27', 'BO', 'Corpus Christi')
on conflict do nothing;
select pg_temp.verificar((select column_default from information_schema.columns where table_name = 'feriados' and column_name = 'pais') like '''BO''%'
                     and not exists (select 1 from public.feriados where pais is null),
  'los feriados que ya había quedan como de Bolivia');
select pg_temp.verificar(exists (select 1 from public.feriados where fecha = '2026-12-08' and pais = 'PE'), 'se cargan los feriados de Perú (8 de diciembre)');
select pg_temp.verificar(exists (select 1 from public.feriados where fecha = '2026-12-25' and pais = 'PE')
                     and exists (select 1 from public.feriados where fecha = '2026-12-25' and pais = 'BO'), 'la misma fecha puede ser feriado en los dos países');
-- 7-jun-2027 es feriado solo en Perú: para la validez de cotizaciones (Bolivia) cuenta como hábil.
select pg_temp.verificar(public.sumar_dias_habiles('2027-06-04', 1) = '2027-06-07', 'días hábiles de cotizaciones ignoran los feriados de Perú');
select pg_temp.verificar(public.sumar_dias_habiles('2027-05-26', 1) = '2027-05-28', 'días hábiles siguen saltando los feriados de Bolivia (Corpus Christi)');
select pg_temp.verificar(position('pais = ''BO''' in (select prosrc from pg_proc where proname = 'wa_tramos_horario')) > 0,
  'el horario de WhatsApp sigue con los feriados de Bolivia');

select pg_temp.como(:'com');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de($$select public.fijar_feriado('2027-04-10', 'Prueba', false, 'PE')$$) like 'Solo el administrador%',
  'un comercial no cambia los feriados');
reset role;
select pg_temp.como(:'adm');
set role authenticated;
select public.fijar_feriado('2027-04-10', 'Feriado 264', false, 'pe');
reset role;
select pg_temp.verificar(exists (select 1 from public.feriados where fecha = '2027-04-10' and pais = 'PE' and nombre = 'Feriado 264')
                     and not exists (select 1 from public.feriados where fecha = '2027-04-10' and pais = 'BO'), 'el administrador agrega un feriado de Perú');
set role authenticated;
select public.fijar_feriado('2027-04-10', '', true, 'PE');
select pg_temp.verificar(pg_temp.error_de($$select public.fijar_feriado('2027-04-11', 'X', false, 'PER')$$) = 'País no válido.', 'país de dos letras');
reset role;
select pg_temp.verificar(not exists (select 1 from public.feriados where fecha = '2027-04-10'), 'y lo quita');

-- ---------- Días de recepción ----------
select pg_temp.verificar((select dias_recepcion from public.clientes where id = :'cls') = '{1,2,3,4,5,6}', 'por defecto el cliente recibe de lunes a sábado');
select pg_temp.verificar(pg_temp.error_de(format($$update public.clientes set dias_recepcion = '{}' where id = %L$$, :'cls')) like '%clientes_dias_recepcion_validos%',
  'al menos un día de recepción');
select pg_temp.verificar(pg_temp.error_de(format($$update public.clientes set dias_recepcion = '{0,8}' where id = %L$$, :'cls')) like '%clientes_dias_recepcion_validos%',
  'los días van de 1 (lunes) a 7 (domingo)');

-- ---------- Días de viaje ----------
select pg_temp.como(:'com');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.fijar_dias_transito(%L, 4)$$, :'rpe')) like 'Solo el administrador o logística%',
  'un comercial no cambia los días de viaje');
select pg_temp.verificar((select dias from public.dias_transito_destino(:'dpe')) = 1 and (select estimado from public.dias_transito_destino(:'dpe')),
  'sin dato: 1.340 min de Google → 1 día, marcado como estimado');
reset role;
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.fijar_dias_transito(%L, 31)$$, :'rpe')) = 'Los días de viaje van de 1 a 30.', 'máximo 30 días');
select public.fijar_dias_transito(:'rpe', 4);
select pg_temp.verificar((select dias from public.dias_transito_destino(:'dpe')) = 4 and not (select estimado from public.dias_transito_destino(:'dpe')),
  'logística anota 4 días reales de viaje');
reset role;

-- ---------- Días de carga ----------
select pg_temp.verificar(public.es_dia_carga('2027-10-16') and not public.es_dia_carga('2027-10-17'), 'la planta carga el sábado y no el domingo');
select pg_temp.verificar(not public.es_dia_carga('2027-05-27') and public.es_dia_carga('2027-06-07'),
  'no carga en feriado de Bolivia; sí en feriado solo de Perú');

-- ---------- Plazo del pedido ----------
select pg_temp.como(:'com');
set role authenticated;
-- Domingo 12-dic-2027 → llega el sábado 11; 4 días de viaje → carga el martes 7.
select public.plazo_pedido(:'cls', :'dpe', '2027-12-12') as p \gset
select pg_temp.verificar((:'p'::jsonb ->> 'llegada') = '2027-12-11' and (:'p'::jsonb ->> 'limite_no_recibe') = 'domingo',
  'fecha límite en domingo: llega el sábado y avisa «domingo»');
select pg_temp.verificar((:'p'::jsonb ->> 'ultimo_dia_carga') = '2027-12-07' and (:'p'::jsonb ->> 'dias_transito')::int = 4,
  'último día de carga = llegada − 4 días de viaje');
select pg_temp.verificar((:'p'::jsonb ->> 'dias_carga')::int > 0 and (:'p'::jsonb ->> 'pais_destino') = 'PE', 'cuenta los días de carga que quedan y el país del destino');
-- El cliente que no recibe sábado: llega el viernes 10 → carga el lunes 6.
select public.plazo_pedido(:'clv', :'dpe', '2027-12-11') as p \gset
select pg_temp.verificar((:'p'::jsonb ->> 'llegada') = '2027-12-10' and (:'p'::jsonb ->> 'limite_no_recibe') = 'el cliente no recibe ese día'
                     and (:'p'::jsonb ->> 'ultimo_dia_carga') = '2027-12-06', 'cliente de lunes a viernes: el sábado no recibe');
-- Feriados de Perú 28 y 29 de julio: llega el 27.
select public.plazo_pedido(:'cls', :'dpe', '2027-07-29') as p \gset
select pg_temp.verificar((:'p'::jsonb ->> 'llegada') = '2027-07-27' and (:'p'::jsonb ->> 'limite_no_recibe') = 'feriado: Fiestas Patrias',
  'feriado del país del destino: llega antes');
-- El mismo día en Bolivia no es feriado.
select public.plazo_pedido(:'cls', :'dbo', '2027-07-29') as p \gset
select pg_temp.verificar((:'p'::jsonb ->> 'llegada') = '2027-07-29' and (:'p'::jsonb ->> 'limite_no_recibe') is null,
  'destino en Bolivia: los feriados de Perú no cuentan');
-- Ruta estimada (1 día): llega viernes 28-may-2027; el 27 es Corpus (Bolivia) → carga el miércoles 26.
select public.plazo_pedido(:'cls', :'dbo', '2027-05-28') as p \gset
select pg_temp.verificar((:'p'::jsonb ->> 'ultimo_dia_carga') = '2027-05-26' and (:'p'::jsonb ->> 'transito_estimado')::boolean,
  'el día de carga salta el feriado de Bolivia');
-- Llega lunes 18-oct-2027 con 1 día de viaje → domingo 17 → carga el sábado 16.
select public.plazo_pedido(:'cls', :'dbo', '2027-10-18') as p \gset
select pg_temp.verificar((:'p'::jsonb ->> 'ultimo_dia_carga') = '2027-10-16', 'el día de carga salta el domingo');
-- Sin ruta al destino: no calcula el último día de carga.
reset role;
insert into public.ubicaciones (nombre, pais, tipo, lat, lon) values ('Sin ruta 264', 'PE', 'destino', -15.8, -70.0) returning id as dsr \gset
set role authenticated;
select public.plazo_pedido(:'cls', :'dsr', '2027-12-10') as p \gset
select pg_temp.verificar((:'p'::jsonb ->> 'llegada') = '2027-12-10' and (:'p'::jsonb -> 'ultimo_dia_carga') = 'null'::jsonb,
  'sin ruta: da la llegada pero no el último día de carga');
select pg_temp.verificar(jsonb_array_length(public.plazo_pedido(:'cls', :'dpe', '2027-12-31') -> 'feriados') > 0, 'lista los feriados del camino');
reset role;

select pg_temp.verificar(not has_function_privilege('anon', 'public.plazo_pedido(uuid,uuid,date)', 'execute')
                     and not has_function_privilege('anon', 'public.fijar_dias_transito(uuid,integer)', 'execute')
                     and not has_function_privilege('anon', 'public.fijar_feriado(date,text,boolean,text)', 'execute'), 'sin acceso anónimo');

rollback;

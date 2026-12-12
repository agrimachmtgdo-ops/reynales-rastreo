-- C2 · Recepción de grano: la decisión se toma en la entrada, antes de descargar.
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
create function pg_temp.como(usuario uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', usuario, 'role', 'authenticated')::text, false)
$$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text), pg_temp.como(uuid) to authenticated, anon;

select u.id as pro from public.usuarios u join auth.users a on a.id = u.id where a.email = 'pro297@reynales.test' \gset
insert into auth.users (email) values ('ger297@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
insert into auth.users (email) values ('alm297@reynales.test') returning id as alm \gset
update public.usuarios set activo = true, perfiles = '{almacen}' where id = :'alm';
select id as soya from public.productos where codigo = 'S-297' \gset
select id as silo from public.silos where codigo = 'SL-297' \gset
select id as prov from public.proveedores where codigo = 'PR-297' \gset
select id as vieja from public.recepciones_planta where placa = '2970-OLD' \gset
select pg_temp.verificar((select estado = 'en_planta' and decision is null from public.recepciones_planta where id = :'vieja'),
  'antes del cambio: un camión en patio sin decisión');

-- Datos base de una entrada de soya (se le suma la decisión en cada caso).
create temp table base (d jsonb);
insert into base values (jsonb_build_object('proveedor_id', :'prov', 'producto_id', :'soya', 'silo_id', :'silo', 'guia', 'G', 'ticket', 'E',
  'bruto_kg', 40000, 'humedad_pct', 12.5, 'impurezas_pct', 0.8));
grant select on base to authenticated;

set role authenticated;
select pg_temp.como(:'alm');

-- 1 · Sin decisión, la soya no entra.
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_entrada_recepcion(%L)',
  (select d || '{"placa":"2971-AAA"}' from base))) like '%antes de descargar%', 'soya sin decisión: no se registra');

-- 2 · Aceptar en la entrada (muestra limpia): queda en planta con su decisión y su historial.
select public.registrar_entrada_recepcion((select d || '{"placa":"2972-AAA","decision":"aceptar"}' from base)) as r1 \gset
select pg_temp.verificar((select estado = 'en_planta' and decision = 'aceptada' and decision_momento = 'entrada' and decision_en is not null
                            and silo_id = :'silo' and lote_id is null from public.recepciones_planta where id = :'r1'),
  'aceptar en la entrada: en planta, decidido antes de descargar, todavía sin lote');
select pg_temp.verificar((select count(*) = 1 from public.recepciones_decisiones where recepcion_id = :'r1' and momento = 'entrada' and decision = 'aceptada'),
  'el historial guarda la decisión de la entrada');
-- La salida solo pesa la tara: crea el lote con la decisión de la entrada.
select public.registrar_salida_recepcion(:'r1', '{"tara_kg":14000,"ticket":"S1","confirmar_alertas":true}') \gset
select pg_temp.verificar((select estado = 'cerrada' and lote_id is not null and decision = 'aceptada' and decision_momento = 'entrada'
                            from public.recepciones_planta where id = :'r1'), 'la salida cierra con la decisión de la entrada y crea el lote');
select pg_temp.verificar((select count(*) = 1 from public.recepciones_decisiones where recepcion_id = :'r1'), 'la salida no duplica el historial');

-- 3 · «Aceptar» no se puede con problemas en la muestra (regla de siempre).
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_entrada_recepcion(%L)',
  (select d || '{"placa":"2973-AAA","decision":"aceptar","insectos_vivos":true}' from base))) like 'No se puede aceptar sin condición: insectos vivos%',
  'aceptar con insectos vivos: no se puede');
select pg_temp.verificar(not exists (select 1 from public.recepciones_planta where placa = '2973-AAA'), 'y no queda ningún registro');

-- 4 · Rechazar en la entrada: no pide silo, no descarga, no crea lote.
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_entrada_recepcion(%L)',
  (select (d - 'silo_id') || '{"placa":"2974-AAA","decision":"rechazar","motivo":"Gorgojo vivo"}' from base))) like '%quién autoriza%',
  'rechazar exige quién autoriza');
select public.registrar_entrada_recepcion((select (d - 'silo_id') || jsonb_build_object('placa', '2974-AAA', 'decision', 'rechazar',
  'autoriza', :'ger', 'motivo', 'Gorgojo vivo en la muestra', 'insectos_vivos', true) from base)) as r2 \gset
select pg_temp.verificar((select estado = 'rechazada' and silo_id is null and lote_id is null and decision = 'rechazada'
                            and decision_momento = 'entrada' and decision_autoriza = :'ger' and salida_en is not null
                            and problemas @> '[{"tipo":"insectos"}]' from public.recepciones_planta where id = :'r2'),
  'rechazado en la entrada: sin silo, sin lote, con quién autorizó y el motivo');
select pg_temp.verificar(not exists (select 1 from public.lotes_producidos l join public.recepciones_planta r on r.lote_id = l.id where r.id = :'r2'),
  'rechazar en la entrada no crea lote ni inventario');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_salida_recepcion(%L, %L)', :'r2', '{"tara_kg":14000,"ticket":"S2"}')) is null
  and (select estado = 'rechazada' and lote_id is null from public.recepciones_planta where id = :'r2'), 'la salida de un rechazado no hace nada');
-- La placa rechazada puede volver a entrar (no queda «en planta»).
select public.registrar_entrada_recepcion((select d || '{"placa":"2974-AAA","decision":"aceptar","guia":"G2"}' from base)) as r2b \gset
select pg_temp.verificar(:'r2b' is not null, 'el camión rechazado puede volver a entrar otro día');
-- Sin silo y sin rechazo: no entra.
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_entrada_recepcion(%L)',
  (select (d - 'silo_id') || '{"placa":"2975-AAA","decision":"aceptar"}' from base))) like '%silo%', 'aceptado sin silo: no entra');

-- 5 · Aceptar con condición en la entrada; la salida no deja cambiarla.
select public.registrar_entrada_recepcion((select d || jsonb_build_object('placa', '2976-AAA', 'decision', 'condicion',
  'autoriza', :'pro', 'motivo', 'Olor leve, castigo pactado', 'olor', 'moho') from base)) as r3 \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_salida_recepcion(%L, %L)', :'r3',
  '{"tara_kg":14000,"ticket":"S3","confirmar_alertas":true,"decision":"rechazar"}')) like '%ya se tomó en la entrada%',
  'la salida no cambia la decisión de la entrada');
select public.registrar_salida_recepcion(:'r3', '{"tara_kg":14000,"ticket":"S3","confirmar_alertas":true}') \gset
select pg_temp.verificar((select estado = 'cerrada' and decision = 'condicion' and decision_autoriza = :'pro' and lote_id is not null
                            from public.recepciones_planta where id = :'r3'), 'con condición: la salida cierra y conserva quién autorizó');

-- 6 · Cambiar la decisión de un camión en planta: solo quien autoriza, con motivo; queda en el historial.
select public.registrar_entrada_recepcion((select d || '{"placa":"2977-AAA","decision":"aceptar"}' from base)) as r4 \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.cambiar_decision_recepcion(%L, %L, %L)', :'r4', 'rechazar', 'Gorgojo al descargar'))
  like '%Solo administración, gerencia o producción%', 'almacén no cambia la decisión');
select pg_temp.como(:'pro');
select pg_temp.verificar(pg_temp.error_de(format('select public.cambiar_decision_recepcion(%L, %L, %L)', :'r4', 'rechazar', 'no'))
  like '%por qué cambia%', 'cambiar exige motivo');
select pg_temp.verificar(public.cambiar_decision_recepcion(:'r4', 'rechazar', 'Gorgojo vivo al descargar') = 'rechazada', 'producción la cambia a rechazo');
select pg_temp.verificar((select estado = 'rechazada' and decision = 'rechazada' and decision_autoriza = :'pro' and lote_id is null
                            and decision_momento = 'cambio' from public.recepciones_planta where id = :'r4'), 'queda rechazada, a su nombre, sin lote y marcada como cambio');
select pg_temp.verificar((select count(*) = 2 and bool_or(momento = 'cambio' and cambio_motivo = 'Gorgojo vivo al descargar' and registrado_por = :'pro')
                            from public.recepciones_decisiones where recepcion_id = :'r4'), 'el historial tiene la entrada y el cambio con su motivo');
select pg_temp.verificar(pg_temp.error_de(format('select public.cambiar_decision_recepcion(%L, %L, %L)', :'r1', 'rechazar', 'Ya cerrado igual'))
  like '%sigue en planta%', 'una recepción cerrada no cambia de decisión');

-- 7 · Camión antiguo (entró sin decisión): se cierra como hoy, decidiendo en la salida.
select pg_temp.como(:'alm');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_salida_recepcion(%L, %L)', :'vieja',
  '{"tara_kg":14000,"ticket":"S5","confirmar_alertas":true}')) like 'No se puede aceptar sin condición%',
  'antiguo con insectos: la salida pide decidir, como antes');
select pg_temp.verificar(pg_temp.error_de(format('select public.cambiar_decision_recepcion(%L, %L, %L)', :'vieja', 'rechazar', 'Probando el cambio'))
  is not null, 'un antiguo sin decisión no usa «cambiar»');
select public.registrar_salida_recepcion(:'vieja', jsonb_build_object('tara_kg', 14000, 'ticket', 'S5', 'confirmar_alertas', true,
  'decision', 'condicion', 'autoriza', :'ger', 'motivo', 'Se fumiga antes de usar')) \gset
select pg_temp.verificar((select estado = 'cerrada' and decision = 'condicion' and decision_momento = 'salida' and lote_id is not null
                            from public.recepciones_planta where id = :'vieja'), 'antiguo: cerrado en la salida con su decisión');
select pg_temp.verificar((select count(*) = 1 from public.recepciones_decisiones where recepcion_id = :'vieja' and momento = 'salida'),
  'antiguo: la decisión de la salida queda en el historial');

-- 7b · Gerencia también puede cambiar la decisión (misma regla que la base).
select pg_temp.como(:'alm');
select public.registrar_entrada_recepcion((select d || '{"placa":"2978-AAA","decision":"aceptar"}' from base)) as r5 \gset
select pg_temp.como(:'ger');
select pg_temp.verificar(public.cambiar_decision_recepcion(:'r5', 'condicion', 'Se vio humedad alta en la descarga') = 'condicion',
  'gerencia cambia la decisión');

-- 7c · Aditivo: entrada y salida después de la migración (sin decisión, como antes).
select pg_temp.como(:'alm');
select id as t_adit from public.tipos_proveedor where recepcion = 'aditivo' limit 1 \gset
reset role;
insert into public.productos (nombre, codigo, tipo_material) values ('Aditivo 297', 'A-297', 'aditivo') returning id as adit \gset
insert into public.silos (codigo, nombre, tipo, capacidad_kg) values ('AL-297', 'Almacén 297', 'almacen', 900000) returning id as alm_a \gset
set role authenticated;
select pg_temp.como(:'pro');
select public.guardar_proveedor(null, '{"codigo":"PR-297A","nombre":"Proveedor aditivo 297"}', array[:'t_adit']::uuid[]) as prov_a \gset
select pg_temp.como(:'alm');
select public.registrar_entrada_recepcion(jsonb_build_object('tipo', 'aditivo', 'proveedor_id', :'prov_a', 'producto_id', :'adit', 'silo_id', :'alm_a',
  'placa', '2979-ADI', 'guia', 'G-ADI', 'ticket', 'E-ADI', 'bruto_kg', 20000, 'humedad_pct', 5)) as ra \gset
select pg_temp.verificar((select estado = 'en_planta' and decision is null and decision_momento is null from public.recepciones_planta where id = :'ra'),
  'aditivo: entra sin decisión, como antes');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_salida_recepcion(%L, %L)', :'ra',
  '{"tara_kg":12000,"ticket":"S-ADI","confirmar_alertas":true}')) is null, 'aditivo: la salida cierra');
select pg_temp.verificar((select estado = 'cerrada' and decision is null from public.recepciones_planta where id = :'ra'),
  'aditivo: cerrado sin decisión de soya');

-- 8 · Sin acceso anónimo ni escritura directa del historial.
reset role;
set role anon;
select pg_temp.verificar(pg_temp.error_de(format('select public.cambiar_decision_recepcion(%L, %L, %L)', :'r1', 'aceptar', 'Prueba anónima'))
  like '%permission denied%', 'anónimo no cambia decisiones');
reset role;
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('insert into public.recepciones_decisiones (recepcion_id, decision, momento) values (%L, %L, %L)',
  :'r1', 'rechazada', 'cambio')) like '%permission denied%', 'nadie escribe el historial a mano');
reset role;
select pg_temp.verificar(not has_table_privilege('anon', 'public.recepciones_decisiones', 'select'), 'anónimo no lee el historial');

-- (Sin limpieza: la reversión ya no se detiene con rechazados sin silo ni borra el historial.)

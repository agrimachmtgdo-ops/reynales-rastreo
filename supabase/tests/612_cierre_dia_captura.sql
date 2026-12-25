-- Cierre del día con pesajes individuales (20280607000100): bruto, tara y neto; pendiente, cero y sin respaldo; historial;
-- un lote por destino; resumen que no deja rastro; registro igual al resumen, una sola vez. Datos ficticios; todo se deshace.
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
create function pg_temp.como(u uuid) returns void language plpgsql as $$ begin perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, false); end $$;
grant execute on function pg_temp.como(uuid), pg_temp.verificar(boolean, text), pg_temp.error_de(text) to authenticated, anon, service_role;

begin;
insert into auth.users (email) values ('tab612@reynales.test') returning id as tab \gset
insert into auth.users (email) values ('com612@reynales.test') returning id as com \gset
insert into auth.users (email) values ('adm612@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';

select (now() at time zone 'America/La_Paz')::date - 1 as ayer \gset
insert into public.configuracion (clave, valor) values ('jefe_turno_j3_desde', to_jsonb(to_char(:'ayer'::date, 'YYYY-MM-DD')))
  on conflict (clave) do update set valor = excluded.valor;
update public.controles_produccion set activo = false where clave in ('cierre_dia_consumo_medido', 'cierre_dia_tras_ultimo_turno');

insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias)
values ('Soya C-1 612', 'terminado', 'YP', true, 90) returning id as prod \gset
select id as mp from public.productos where tipo_material = 'materia_prima' limit 1 \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, registro_consumo, cierre_dia_desde)
values ('soya_cierre_prueba', 'Soya 612', 612, false, :'prod', 'dia', :'ayer'::date - 5) returning id as lin \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id)
values ('otra_cierre_prueba', 'Otra 612', 613, false, :'prod') returning id as otra \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values
  ('M612', '03:00', '11:00', 1, :'lin'), ('T612', '11:00', '19:00', 2, :'lin'), ('N612', '19:00', '03:00', 3, :'lin');
insert into public.etapas_planta (linea_id, nombre, orden) values (:'lin', 'Limpieza 612', 1) returning id as limpieza \gset
insert into public.etapas_planta (linea_id, nombre, orden) values (:'otra', 'Molienda 612', 1) returning id as ajena \gset
insert into public.silos (codigo, nombre, tipo, producto_id) values ('SY-612', 'Silo soya 612', 'silo', :'mp') returning id as silo \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, kg_producidos, clase, silo_id, origen)
values (:'mp', 'SH-612-A', :'ayer'::date - 9, 'granel', 'liberado', 3000, 'materia_prima', :'silo', 'recepcion') returning id as la \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, kg_producidos, clase, silo_id, origen)
values (:'mp', 'SH-612-B', :'ayer'::date - 3, 'granel', 'liberado', 50000, 'materia_prima', :'silo', 'recepcion') returning id as lb \gset
insert into public.movimientos_lote (lote_id, tipo, kg) values (:'la', 'recepcion', 3000), (:'lb', 'recepcion', 50000);
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, kg_producidos, unidades_producidas)
values (:'prod', 'YP-612', :'ayer', 'saco_50', 'liberado', 12000, 240) returning id as lote \gset

-- Conceptos de la línea de prueba: solo estos nueve quedan activos para ella.
update public.motivos_planta set activo = false where tipo = 'merma';
update public.motivos_planta set activo = true, lineas = null, etapa_id = null
 where tipo = 'merma' and nombre in ('Grano partido', 'Rechazo electrónica', 'Granillo', 'Sobre medida', 'Cascarilla', 'Barrido sucio', 'Sacos rotos');
insert into public.motivos_planta (tipo, nombre, destino, clasificacion, orden) values ('merma', 'Polvo no recuperable', 'descarte', 'merma_real', 50)
  on conflict (tipo, nombre) do update set activo = true, lineas = null, destino = 'descarte', clasificacion = 'merma_real', silo_id = null, producto_id = null;
insert into public.motivos_planta (tipo, nombre, destino, clasificacion, orden, lineas) values ('merma', 'Solo de la otra 612', 'descarte', 'merma_real', 60, array[:'otra'::uuid]) returning id as ajeno \gset
select id as partido from public.motivos_planta where nombre = 'Grano partido' \gset
select id as rechazo from public.motivos_planta where nombre = 'Rechazo electrónica' \gset
select id as granillo from public.motivos_planta where nombre = 'Granillo' \gset
select id as sobre from public.motivos_planta where nombre = 'Sobre medida' \gset
select id as casca from public.motivos_planta where nombre = 'Cascarilla' \gset
select id as barrido from public.motivos_planta where nombre = 'Barrido sucio' \gset
select id as rotos from public.motivos_planta where nombre = 'Sacos rotos' \gset
select id as polvo from public.motivos_planta where nombre = 'Polvo no recuperable' \gset

select pg_temp.como(:'adm'); set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe de día 612', '6121', true) as jefe \gset
reset role;
insert into public.trabajadores (nombre, linea_id) values ('Pesador 612', :'lin') returning id as w1 \gset

-- Dos turnos de ayer (falta la tarde): 100 sacos y 140 sacos.
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, cerrado_en, jefe_cierre_id, abierto_por, hora_inicio, hora_fin)
select :'lin', :'ayer', p.id, :'jefe', now() - interval '20 hours', 'cerrado', now() - interval '2 hours', :'jefe', :'tab', p.hora_inicio, p.hora_fin
  from public.turnos_plantilla p where p.linea_id = :'lin' and p.nombre <> 'T612';
set session_replication_role = replica;
insert into public.eventos_turno (turno_id, uid, tipo, kg, producto_id, presentacion, unidades, lote_id, jefe_id, registrado_por)
select t.id, gen_random_uuid(), 'envasado', case p.nombre when 'M612' then 5000 else 7000 end, :'prod', 'saco_50', case p.nombre when 'M612' then 100 else 140 end, :'lote', :'jefe', :'tab'
  from public.turnos_planta t join public.turnos_plantilla p on p.id = t.turno_id where t.linea_id = :'lin';
set session_replication_role = origin;

create function pg_temp.foto() returns text language sql security definer as $$
  select md5(concat_ws('#', (select count(*) || ':' || coalesce(sum(kg), 0) from public.movimientos_lote), (select count(*) || ':' || sum(saldo_kg) || ':' || sum(kg_producidos) from public.lotes_producidos),
    (select count(*) from public.eventos_turno), (select count(*) from public.cierres_dia_planta), (select string_agg(id::text || estado, ',' order by id) from public.turnos_planta))) $$;
-- Llamadas cortas con la línea, el día y las personas de esta prueba.
select format($f$create function pg_temp.pesar(m uuid, i uuid, d jsonb, v integer default null) returns jsonb language sql as $b$
  select public.cierre_pesaje_guardar(%L, %L, m, i, v, jsonb_build_object('pesado_por', %L::uuid, 'pesado_en', %L::timestamptz) || d) $b$ $f$, :'lin', :'ayer', :'w1', now() - interval '1 hour') \gexec
select format($f$create function pg_temp.declarar(m uuid, e text, n text default null, et uuid default null) returns void language sql as $b$
  select public.cierre_concepto_declarar(%L, %L, m, e, n, et) $b$ $f$, :'lin', :'ayer') \gexec
select format($f$create function pg_temp.ver(u uuid, pin text default '6121', cons jsonb default null, nov text default 'Polvo pesado con balanza de piso', j uuid default %L) returns jsonb language sql as $b$
  select public.cierre_dia_previsualizar(%L, %L, %L, j, pin, nov, u, cons, null) $b$ $f$, :'jefe', :'lin', :'ayer', :'silo') \gexec
select format($f$create function pg_temp.reg(u uuid, h text, cons jsonb default null) returns jsonb language sql as $b$
  select public.cierre_dia_registrar(%L, %L, %L, %L, '6121', 'Polvo pesado con balanza de piso', u, cons, null, h) $b$ $f$, :'lin', :'ayer', :'silo', :'jefe') \gexec
grant execute on all functions in schema pg_temp to authenticated;
select pg_temp.foto() as foto0 \gset
select gen_random_uuid() as u1, gen_random_uuid() as p1, gen_random_uuid() as p2, gen_random_uuid() as p3 \gset

select pg_temp.como(:'tab'); set role authenticated;
-- 1. Pesajes: bruto, tara, neto, decimales, negativos y repetidos.
select pg_temp.verificar(pg_temp.pesar(:'partido', :'p1', '{"bruto": 812.5, "tara": 12, "recipiente": "BB-01"}') @> '{"estado": "ok", "neto": 800.5}', 'neto = bruto menos tara');
select pg_temp.verificar(pg_temp.pesar(:'partido', :'p1', '{"bruto": 812.5, "tara": 12, "recipiente": "BB-01"}') ->> 'estado' = 'repetido' and (select count(*) = 1 from public.cierre_pesajes where linea_id = :'lin'), 'doble envío del mismo pesaje: no se duplica');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.pesar(%L, gen_random_uuid(), %L)', :'partido', '{"neto": 800.5, "recipiente": "BB-01"}')) like 'Ese pesaje de «Grano partido» ya está registrado%', 'mismo peso, hora y recipiente: rechazado');
select pg_temp.pesar(:'partido', :'p2', '{"neto": 400, "recipiente": "BB-02"}') \gset
select pg_temp.verificar((select sum(neto_kg) = 1200.5 and count(*) = 2 and count(bruto_kg) = 1 from public.cierre_pesajes where linea_id = :'lin' and motivo_id = :'partido'), 'varios pesajes por concepto; el neto directo no inventa bruto ni tara');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.pesar(%L, gen_random_uuid(), %L)', :'rechazo', '{"neto": -5}')) like 'Revise los kg del pesaje%', 'neto negativo: rechazado');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.pesar(%L, gen_random_uuid(), %L)', :'rechazo', '{"neto": 0}')) like '%confirme el cero%', 'un pesaje no vale cero');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.pesar(%L, gen_random_uuid(), %L)', :'rechazo', '{"neto": 5.25}')) like '%un decimal como máximo%', 'dos decimales: rechazado');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.pesar(%L, gen_random_uuid(), %L)', :'rechazo', '{"neto": "abc"}')) like 'Hay un dato mal escrito%', 'texto en lugar de kg: rechazado');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.pesar(%L, gen_random_uuid(), %L)', :'rechazo', '{"bruto": 10, "tara": 10}')) like 'La tara no puede ser%', 'tara igual al bruto: rechazada');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.pesar(%L, gen_random_uuid(), %L)', :'rechazo', '{"bruto": 10}')) like 'Escriba la tara%', 'bruto sin tara: la pide, no la supone');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.pesar(%L, gen_random_uuid(), %L)', :'rechazo', '{"bruto": 100, "tara": 10, "neto": 95}')) = 'El neto no es el bruto menos la tara.', 'neto que no cuadra: rechazado');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.pesar(%L, gen_random_uuid(), %L)', :'rechazo', '{}')) like 'Escriba el peso neto%', 'pesaje vacío: rechazado');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.pesar(%L, gen_random_uuid(), jsonb_build_object(%L, 5, %L, now() + interval %L))', :'rechazo', 'neto', 'pesado_en', '1 hour')) like '%no puede ser futura%', 'hora futura: rechazada');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.pesar(%L, gen_random_uuid(), jsonb_build_object(%L, 5, %L, now() - interval %L))', :'rechazo', 'neto', 'pesado_en', '5 days')) like '%anterior al día%', 'hora anterior al día: rechazada');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.pesar(%L, gen_random_uuid(), %L)', :'rechazo', '{"neto": 5, "pesado_por": null}')) = 'Elija quién pesó.', 'sin responsable: rechazado');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.pesar(%L, gen_random_uuid(), %L)', :'ajeno', '{"neto": 5}')) like 'El catálogo cambió: «Solo de la otra 612»%', 'concepto de otra línea: rechazado');
-- Corregir y eliminar, con historial.
select pg_temp.pesar(:'partido', :'p2', '{"neto": 410, "recipiente": "BB-02"}', 1) \gset
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.pesar(%L, %L, %L, 1)', :'partido', :'p2', '{"neto": 420}')) like 'Otra persona cambió%', 'corregir sobre una versión vieja: rechazado');
select pg_temp.pesar(:'partido', :'p2', '{"neto": 400, "recipiente": "BB-02"}', 2) \gset
select pg_temp.pesar(:'granillo', :'p3', '{"neto": 999}') \gset
select public.cierre_pesaje_eliminar(:'p3', 1); select public.cierre_pesaje_eliminar(:'p3', 1);
select pg_temp.verificar(not exists (select 1 from public.cierre_pesajes where id = :'p3') and (select count(*) = 1 and bool_and((antes ->> 'neto_kg')::numeric = 999 and por = :'tab') from public.cierre_pesajes_historial where pesaje_id = :'p3' and accion = 'pesaje_eliminado')
  and (select count(*) = 2 from public.cierre_pesajes_historial where pesaje_id = :'p2' and accion = 'pesaje_corregido' and antes is not null and despues is not null), 'el historial conserva lo corregido y lo eliminado, con quién');
select public.cierre_dia_pesajes(:'lin', :'ayer') as vista \gset
select pg_temp.verificar(jsonb_array_length(:'vista'::jsonb -> 'pesajes') = 2 and (:'vista'::jsonb -> 'pesajes') @> '[{"bruto": 812.5, "tara": 12, "neto": 800.5, "recipiente": "BB-01", "responsable": "Pesador 612", "version": 1}]'
  and (:'vista'::jsonb -> 'historial') @> '[{"accion": "pesaje_eliminado", "antes": {"neto": 999}}, {"accion": "pesaje_corregido", "antes": {"neto": 400}, "despues": {"neto": 410}}]', 'la tableta ve los pesajes, quién pesó y qué cambió');
select pg_temp.verificar(pg_temp.error_de(format('insert into public.cierre_pesajes (id, linea_id, fecha, motivo_id, neto_kg, pesado_en, pesado_por) values (gen_random_uuid(), %L, %L, %L, 5, now(), %L)', :'lin', :'ayer', :'partido', :'w1')) like '%permission denied%'
  and pg_temp.error_de('delete from public.cierre_pesajes_historial') like '%permission denied%', 'pesajes e historial solo se escriben por sus funciones');

-- 2. Pendiente, cero, sin respaldo.
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.ver(%L)', :'u1')) like 'Falta registrar: %Granillo%' and pg_temp.error_de(format('select pg_temp.ver(%L)', :'u1')) not like '%Grano partido%', 'lo que falta se nombra; nunca se completa con cero');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.declarar(%L, %L)', :'partido', 'cero')) like '%tiene pesajes%', 'un concepto con pesajes no se confirma en cero');
select pg_temp.declarar(:'sobre', 'cero'); select pg_temp.declarar(:'barrido', 'cero');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.declarar(%L, %L)', :'casca', 'sin_respaldo')) like 'Escriba qué falta para respaldar «Cascarilla»%', 'sin respaldo pide decir qué falta');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.declarar(%L, null, null, %L)', :'granillo', :'ajena')) like 'El punto de proceso de «Granillo» no es%', 'punto de otra línea: rechazado');
select pg_temp.declarar(:'partido', null, null, :'limpieza');
select pg_temp.declarar(:'casca', 'sin_respaldo', 'No se encontró la boleta');
select pg_temp.pesar(:'rechazo', gen_random_uuid(), '{"bruto": 815, "tara": 15}') \gset
select pg_temp.pesar(:'granillo', gen_random_uuid(), '{"neto": 300}') \gset
select pg_temp.pesar(:'rotos', gen_random_uuid(), '{"neto": 40}') \gset
select pg_temp.declarar(:'polvo', 'cero');
select pg_temp.pesar(:'polvo', gen_random_uuid(), '{"neto": 10}') \gset
select pg_temp.verificar((select estado is null from public.cierre_conceptos where linea_id = :'lin' and motivo_id = :'polvo') and exists (select 1 from public.cierre_pesajes_historial where motivo_id = :'polvo' and accion = 'declaracion_retirada'), 'un pesaje retira el cero que lo contradice y queda en el historial');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.ver(%L)', :'u1')) like 'Sin respaldo: Cascarilla.%', 'un dato histórico sin respaldo no deja cerrar el día');
select pg_temp.declarar(:'casca', null);
select pg_temp.pesar(:'casca', gen_random_uuid(), '{"neto": 90}') \gset
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.ver(%L, nov => %L)', :'u1', '')) like 'Merma real (Polvo%', 'la merma real sigue pidiendo cómo se comprobó');
select pg_temp.verificar(pg_temp.foto() = :'foto0', 'pesar, corregir y declarar no mueve inventario ni cambia turnos');

-- 3. Resumen: los movimientos exactos, un lote por destino y ningún rastro.
select pg_temp.ver(:'u1') as res \gset
select pg_temp.verificar(:'res'::jsonb ->> 'estado' = 'ok' and (:'res'::jsonb ->> 'salida_kg')::numeric = 14400.5, 'consumo calculado: 12.000 envasados + 2.400,5; los 40 de reproceso no suman');
select pg_temp.verificar((select sum((x ->> 'kg')::numeric) filter (where x ->> 'tipo' = 'consumo') = -14400.5 and sum((x ->> 'kg')::numeric) filter (where x ->> 'tipo' = 'produccion') = 2390.5
  and count(*) filter (where x ->> 'tipo' = 'produccion') = 2 and bool_or(x ->> 'lote' = 'SH-612-A' and (x ->> 'kg')::numeric = -3000 and (x ->> 'queda')::numeric = 0)
  from jsonb_array_elements(:'res'::jsonb -> 'movimientos') x), 'sale la soya por lote y entran dos lotes: uno por destino; merma real y reproceso no entran');
select pg_temp.verificar((:'res'::jsonb -> 'movimientos') @> '[{"kg": 2000.5, "detalle": [{"motivo": "Grano partido", "kg": 1200.5}, {"motivo": "Rechazo electrónica", "kg": 800}]}, {"kg": 390, "detalle": [{"motivo": "Cascarilla", "kg": 90}, {"motivo": "Granillo", "kg": 300}]}]', 'cada lote consolidado conserva el detalle por concepto');
select pg_temp.verificar(pg_temp.foto() = :'foto0' and not (:'res'::jsonb ? 'cierre_id') and not exists (select 1 from public.cierre_pesajes where cierre_id is not null), 'ver el resumen no deja cierre, lotes ni movimientos');
select pg_temp.verificar(pg_temp.ver(:'u1', '9999') @> '{"estado": "pin_incorrecto", "restantes": 4}', 'PIN errado: no hay resumen');
reset role;
select pg_temp.verificar((select pin_intentos = 1 from public.jefes_turno where id = :'jefe'), 'el PIN errado en el resumen cuenta como intento');
select pg_temp.como(:'tab'); set role authenticated;

-- 4. Registro: igual al resumen, una sola vez.
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.reg(%L, null)', :'u1')) like 'Los pesajes o las existencias cambiaron%', 'sin haber visto el resumen no registra');
reset role; savepoint cambio; select pg_temp.como(:'tab'); set role authenticated;
select pg_temp.pesar(:'granillo', gen_random_uuid(), '{"neto": 1}') \gset
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.reg(%L, %L)', :'u1', :'res'::jsonb ->> 'huella')) like 'Los pesajes o las existencias cambiaron%', 'si alguien agrega un pesaje después del resumen no registra');
reset role; rollback to cambio;
insert into public.movimientos_lote (lote_id, tipo, kg, motivo_tipo, motivo) values (:'la', 'ajuste', -100, 'merma', 'Prueba 612');
select pg_temp.como(:'tab'); set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.reg(%L, %L)', :'u1', :'res'::jsonb ->> 'huella')) like 'Los pesajes o las existencias cambiaron%', 'si otro movimiento usó el silo después del resumen no registra');
reset role; rollback to cambio; select pg_temp.como(:'tab'); set role authenticated;
select pg_temp.verificar(pg_temp.foto() = :'foto0', 'todavía no hay movimientos');
select pg_temp.reg(:'u1', :'res'::jsonb ->> 'huella') as r1 \gset
select pg_temp.verificar(:'r1'::jsonb ->> 'estado' = 'ok' and (:'r1'::jsonb -> 'movimientos') = (:'res'::jsonb -> 'movimientos'), 'lo registrado es exactamente lo que mostró el resumen');
select pg_temp.verificar((select salida_kg = 14400.5 and envasado_kg = 12000 and reproceso_kg = 40 and consumo_medido_kg is null and en_proceso_inicial_kg is null and jsonb_array_length(captura) = 8 and jsonb_array_length(mermas) = 6
  and captura @> '[{"motivo": "Sobre medida", "estado": "cero", "kg": 0, "pesajes": []}, {"motivo": "Grano partido", "kg": 1200.5, "etapa": "Limpieza 612", "pesajes": [{"bruto": 812.5, "tara": 12, "neto": 800.5, "recipiente": "BB-01", "responsable": "Pesador 612"}]}]'
  from public.cierres_dia_planta where id = (:'r1'::jsonb ->> 'cierre_id')::uuid), 'el cierre guarda la foto de los pesajes y los ceros confirmados');
reset role;
select pg_temp.verificar((select count(*) = 2 and bool_and(l.kg_producidos = q.pesado and l.saldo_kg = q.pesado and q.pesado = q.eventos and q.eventos = q.movido and q.partidas = q.movimientos)
  from public.lotes_producidos l cross join lateral (select
    (select sum(neto_kg) from public.cierre_pesajes where lote_id = l.id) as pesado,
    (select sum(kg) from public.eventos_turno where lote_id = l.id and tipo = 'merma') as eventos, (select count(*) from public.eventos_turno where lote_id = l.id and tipo = 'merma') as partidas,
    (select sum(kg) from public.movimientos_lote where lote_id = l.id) as movido, (select count(*) from public.movimientos_lote where lote_id = l.id) as movimientos) q
  where l.clase = 'subproducto' and l.turno_id in (select id from public.turnos_planta where linea_id = :'lin'))
  and (select count(*) = 5 and count(distinct lote_id) = 2 and bool_and(cierre_id = (:'r1'::jsonb ->> 'cierre_id')::uuid) from public.cierre_pesajes x join public.motivos_planta m on m.id = x.motivo_id where x.linea_id = :'lin' and m.clasificacion in ('subproducto_extrusion', 'descarte_comercializable')),
  'pesajes = partidas = movimientos = existencias en cada destino, y cada pesaje apunta a un solo lote');
select pg_temp.como(:'tab'); set role authenticated;
reset role;
select pg_temp.verificar((select count(distinct x.lote_id) = 1 and bool_and(l.kg_producidos = 2000.5 and l.saldo_kg = 2000.5) from public.cierre_pesajes x join public.lotes_producidos l on l.id = x.lote_id where x.linea_id = :'lin' and x.motivo_id in (:'partido', :'rechazo'))
  and (select count(distinct x.lote_id) = 1 and bool_and(l.saldo_kg = 390) from public.cierre_pesajes x join public.lotes_producidos l on l.id = x.lote_id where x.linea_id = :'lin' and x.motivo_id in (:'granillo', :'casca'))
  and (select bool_and(lote_id is null and cierre_id is not null) from public.cierre_pesajes where linea_id = :'lin' and motivo_id in (:'polvo', :'rotos')), 'cada pesaje llega a su lote consolidado, sin duplicar kg');
select pg_temp.como(:'tab'); set role authenticated;
select pg_temp.foto() as foto1 \gset
select pg_temp.verificar(pg_temp.reg(:'u1', :'res'::jsonb ->> 'huella') ->> 'estado' = 'repetido' and pg_temp.foto() = :'foto1', 'doble envío: responde «repetido» y no duplica movimientos');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.reg(gen_random_uuid(), %L)', :'res'::jsonb ->> 'huella')) like '%ya está registrado%' and pg_temp.foto() = :'foto1', 'otro envío del mismo día: rechazado, sin duplicar');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.pesar(%L, gen_random_uuid(), %L)', :'granillo', '{"neto": 5}')) like '%ya está registrado%' and pg_temp.error_de(format('select public.cierre_pesaje_eliminar(%L, 1)', :'p1')) like '%ya está registrado%', 'un día registrado no admite cambios en sus pesajes');
select pg_temp.verificar((public.cierre_dia_ficha((:'r1'::jsonb ->> 'cierre_id')::uuid) -> 'lotes') @> '[{"motivos": ["Grano partido", "Rechazo electrónica"], "clasificacion": "subproducto_extrusion", "kg": 2000.5}]', 'la ficha del cierre muestra el lote consolidado y su clase');

-- 5. Corrección: se anula, los pesajes vuelven a ser corregibles y el historial queda; con soya medida, la diferencia va aparte.
reset role; select pg_temp.como(:'adm'); set role authenticated;
select public.anular_cierre_dia((:'r1'::jsonb ->> 'cierre_id')::uuid, 'Granillo mal pesado');
reset role;
select pg_temp.verificar((select sum(saldo_kg) = 53000 from public.lotes_producidos where silo_id = :'silo') and (select sum(saldo_kg) = 0 from public.lotes_producidos where turno_id in (select id from public.turnos_planta where linea_id = :'lin') and clase = 'subproducto'), 'al anular vuelve toda la soya y salen los subproductos');
select pg_temp.verificar((select bool_and(cierre_id is null and lote_id is null) and count(*) = 7 from public.cierre_pesajes where linea_id = :'lin') and (select captura is not null from public.cierres_dia_planta where id = (:'r1'::jsonb ->> 'cierre_id')::uuid), 'los pesajes quedan para corregir y el cierre anulado conserva su foto');
select pg_temp.como(:'tab'); set role authenticated;
select gen_random_uuid() as u2 \gset
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.ver(%L, cons => %L)', :'u2', '{"kg": 14000, "fuente": "tolva"}')) like 'La soya medida%es menor%', 'soya medida menor que lo que salió: se rechaza, como hoy');
select pg_temp.ver(:'u2', cons => '{"kg": 14500.5, "fuente": "tolva"}') as res2 \gset
select pg_temp.verificar((:'res2'::jsonb ->> 'salida_kg')::numeric = 14400.5 and (:'res2'::jsonb ->> 'consumo_kg')::numeric = 14500.5 and (:'res2'::jsonb ->> 'merma_no_explicada_kg')::numeric = 100, 'medido, calculado y diferencia van por separado');
select pg_temp.reg(:'u2', :'res2'::jsonb ->> 'huella', cons => '{"kg": 14500.5, "fuente": "tolva"}') as r2 \gset
select pg_temp.verificar((select merma_no_explicada_kg = 100 and descarte_kg = 400 and en_proceso_inicial_kg is null and en_proceso_final_kg is null from public.cierres_dia_planta where id = (:'r2'::jsonb ->> 'cierre_id')::uuid), 'sin producto en proceso anotado, la cuenta es la de siempre; la diferencia no se vuelve merma');
select pg_temp.verificar((select count(*) = 2 and count(*) filter (where estado = 'anulado' and motivo_anulacion = 'Granillo mal pesado') = 1 from public.cierres_dia_planta where linea_id = :'lin'), 'el cierre anulado queda en el historial');
reset role;
select pg_temp.verificar((select sum(l.saldo_kg) = 2390.5 and count(*) filter (where l.saldo_kg > 0) = 2 from public.lotes_producidos l where l.turno_id in (select id from public.turnos_planta where linea_id = :'lin') and l.clase = 'subproducto'), 'al registrar de nuevo no se duplican lotes ni existencias');

-- 6. Producto en proceso entre jornadas: cuenta con los dos datos y no deja diferencias ficticias.
select pg_temp.como(:'adm'); set role authenticated;
select public.anular_cierre_dia((:'r2'::jsonb ->> 'cierre_id')::uuid, 'Prueba de producto en proceso');
reset role;
select t.id as t1 from public.turnos_planta t join public.turnos_plantilla p on p.id = t.turno_id where t.linea_id = :'lin' and p.nombre = 'M612' \gset
select t.id as t2 from public.turnos_planta t join public.turnos_plantilla p on p.id = t.turno_id where t.linea_id = :'lin' and p.nombre = 'N612' \gset
update public.turnos_planta set abierto_en = now() - interval '26 hours' where id = :'t1';
savepoint proceso;
insert into public.en_proceso_turno (turno_id, etapa_id, momento, kg) values (:'t2', :'limpieza', 'cierre', 800);
select pg_temp.como(:'tab'); set role authenticated;
select pg_temp.verificar((pg_temp.ver(gen_random_uuid()) ->> 'consumo_kg')::numeric = 14400.5 and (public.cierre_dia_pesajes(:'lin', :'ayer') -> 'en_proceso') @> '{"inicial": null, "final": 800}', 'con un solo dato no se supone el otro: el consumo no cambia');
reset role;
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, cerrado_en, jefe_cierre_id, abierto_por, hora_inicio, hora_fin)
select :'lin', :'ayer'::date - 1, id, :'jefe', now() - interval '40 hours', 'cerrado', now() - interval '32 hours', :'jefe', :'tab', hora_inicio, hora_fin from public.turnos_plantilla where linea_id = :'lin' and nombre = 'N612' returning id as t0 \gset
insert into public.en_proceso_turno (turno_id, etapa_id, momento, kg) values (:'t0', :'limpieza', 'cierre', 500);
select pg_temp.como(:'tab'); set role authenticated;
select gen_random_uuid() as u4 \gset
select pg_temp.ver(:'u4') as res4 \gset
select pg_temp.verificar(:'res4'::jsonb @> '{"salida_kg": 14400.5, "consumo_kg": 14700.5, "en_proceso_inicial_kg": 500, "en_proceso_final_kg": 800, "merma_no_explicada_kg": null}', 'lo que dejó la jornada anterior es lo inicial de esta: consumo = salidas + 800 − 500');
select pg_temp.reg(:'u4', :'res4'::jsonb ->> 'huella') as r4 \gset
select public.balance_masa(:'lin', :'ayer', :'ayer') -> 0 as b4 \gset
select pg_temp.verificar(:'b4'::jsonb @> '{"consumo_kg": 14700.5, "procesada_kg": 14400.5, "diferencia_kg": null, "comercial_pct": 83.3, "extrusion_pct": 13.9, "descarte_pct": 2.7, "merma_pct": 0.1, "aprovechamiento_pct": 97.2}', 'los indicadores van sobre la soya procesada, no sobre lo que quedó en la línea');
reset role;
select pg_temp.verificar((select sum(-m.kg) = 14700.5 from public.movimientos_lote m join public.eventos_turno e on e.id = m.evento_turno_id where e.cierre_dia_id = (:'r4'::jsonb ->> 'cierre_id')::uuid and m.tipo = 'consumo')
  and (public.calcular_balance_planta(:'lin', array[:'t1', :'t2']::uuid[], 'dia') ->> 'diferencia_kg')::numeric = 0, 'del silo sale lo mismo que muestra el resumen y el balance oficial queda sin diferencia ficticia');
rollback to proceso;
insert into public.en_proceso_turno (turno_id, etapa_id, momento, kg) values (:'t1', :'limpieza', 'apertura', 800), (:'t2', :'limpieza', 'cierre', 200);
select pg_temp.como(:'tab'); set role authenticated;
select pg_temp.verificar(pg_temp.ver(gen_random_uuid(), cons => '{"kg": 13900.5, "fuente": "tolva"}') @> '{"salida_kg": 14400.5, "consumo_kg": 13900.5, "merma_no_explicada_kg": 100}', 'soya medida: sale lo medido; la diferencia es 100 y no −500');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.ver(gen_random_uuid(), cons => %L)', '{"kg": 13700, "fuente": "tolva"}')) like 'La soya medida%con el producto en proceso%', 'medida menor que lo que salió, ya descontado lo que estaba en la línea: se rechaza');
select pg_temp.verificar((pg_temp.ver(gen_random_uuid()) ->> 'consumo_kg')::numeric = 13800.5, 'si la línea se vacía, el consumo del día baja');
reset role; update public.en_proceso_turno set kg = 20000 where turno_id = :'t1'; select pg_temp.como(:'tab'); set role authenticated;
select pg_temp.verificar(pg_temp.error_de('select pg_temp.ver(gen_random_uuid())') like 'Al inicio había 20.000,0 kg en proceso%', 'más producto en proceso que salidas: pide revisarlo');
reset role; rollback to proceso;

-- 7. Una mezcla física por lote: lo que no se mezcló va aparte; por clasificar conserva lote propio; un pesaje del jefe que
--    firma lleva a aprobación de gerencia.
select pg_temp.como(:'tab'); set role authenticated;
select public.cierre_concepto_declarar(:'lin', :'ayer', :'granillo', null, null, null, true);
select pg_temp.ver(gen_random_uuid()) as res5 \gset
select pg_temp.verificar((select count(*) = 3 and sum((x ->> 'kg')::numeric) = 2390.5 and bool_or(x -> 'detalle' = '[{"kg": 300, "motivo": "Granillo"}]') from jsonb_array_elements(:'res5'::jsonb -> 'movimientos') x where x ->> 'tipo' = 'produccion')
  and exists (select 1 from public.cierre_pesajes_historial where motivo_id = :'granillo' and (despues ->> 'lote_aparte')::boolean), 'lo que no se mezcló entra en su propio lote, con los mismos kg');
select public.cierre_concepto_declarar(:'lin', :'ayer', :'granillo', null, null, null, false);
reset role;
insert into public.trabajadores (nombre, linea_id, jefe_turno_id) values ('Jefe que pesa 612', :'lin', :'jefe') returning id as w2 \gset
select pg_temp.como(:'tab'); set role authenticated;
select pg_temp.pesar(:'barrido', gen_random_uuid(), jsonb_build_object('neto', 25, 'pesado_por', :'w2'::uuid, 'pesado_en', now() - interval '3 hours')) \gset
select pg_temp.ver(:'u1'::uuid) ->> 'estado' as rep \gset
select pg_temp.ver(gen_random_uuid()) as res3 \gset
select pg_temp.verificar(:'rep' = 'repetido' and (select count(*) filter (where x ->> 'tipo' = 'produccion') = 3 from jsonb_array_elements(:'res3'::jsonb -> 'movimientos') x), 'lo que está por clasificar no se mezcla con los descartes');
select pg_temp.verificar((:'res3'::jsonb ->> 'misma_persona_pesaje')::boolean and not (:'res'::jsonb ->> 'misma_persona_pesaje')::boolean, 'basta un pesaje de quien firma para que lo apruebe gerencia');

-- 8. Quién puede.
reset role; select pg_temp.como(:'com'); set role authenticated;
select pg_temp.verificar(pg_temp.error_de('select pg_temp.ver(gen_random_uuid())') like 'Solo la tableta de planta%' and pg_temp.error_de(format('select pg_temp.pesar(%L, gen_random_uuid(), %L)', :'partido', '{"neto": 5}')) like 'Solo la tableta de planta%'
  and pg_temp.error_de(format('select pg_temp.declarar(%L, %L)', :'sobre', 'cero')) like 'Solo la tableta de planta%', 'comercial no pesa, no declara ni ve el resumen');
reset role;
select pg_temp.verificar(not has_function_privilege('anon', 'public.cierre_dia_registrar(uuid,date,uuid,uuid,text,text,uuid,jsonb,jsonb,text)', 'execute') and not has_function_privilege('anon', 'public.cierre_dia_pesajes(uuid,date)', 'execute') and not has_function_privilege('anon', 'public.cierre_pesaje_guardar(uuid,date,uuid,uuid,integer,jsonb)', 'execute')
  and not has_function_privilege('authenticated', 'public.cierre_dia_ejecutar(uuid,date,uuid,uuid,text,text,uuid,jsonb,jsonb)', 'execute') and not has_function_privilege('authenticated', 'public.cierre_dia_captura(uuid,date)', 'execute')
  and not has_function_privilege('authenticated', 'public.merma_a_silo(public.turnos_planta,public.motivos_planta,numeric,uuid)', 'execute'), 'permisos: nada para anónimos y lo interno cerrado');
rollback;

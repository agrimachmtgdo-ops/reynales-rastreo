-- Control de producción · Fase 2b: registro por evento.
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
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text) to authenticated, anon;

insert into auth.users (email) values ('adm167@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('pro167@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('tab167@reynales.test') returning id as tab \gset
insert into auth.users (email) values ('com167@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';

select id as harina from public.lineas_planta where codigo = 'harina' \gset
select id as manana from public.turnos_plantilla where nombre = 'Mañana' \gset
select id as tarde from public.turnos_plantilla where nombre = 'Tarde' \gset
select id as mp from public.productos where codigo = 'SOYA-MP' \gset
select id as m_merma from public.motivos_planta where tipo = 'merma' order by orden limit 1 \gset
select id as m_parada from public.motivos_planta where tipo = 'parada' order by orden limit 1 \gset
select id as etapa from public.etapas_planta where linea_id = :'harina' order by orden limit 1 \gset
select id as t_soya from public.tipos_proveedor where recepcion = 'soya' \gset
select id as t_adi from public.tipos_proveedor where recepcion = 'aditivo' \gset
insert into public.silos (codigo, nombre, tipo) values ('SL-167', 'Silo 167', 'silo') returning id as silo \gset
insert into public.silos (codigo, nombre, tipo, admite_alergeno) values ('AD-167', 'Aditivos 167', 'almacen', true) returning id as silo_adi \gset
insert into public.productos (nombre, tipo_material) values ('Aditivo 167', 'aditivo') returning id as adi \gset
insert into public.equipos_planta (linea_id, nombre, medidor_energia) values (:'harina', 'Molino 167', true) returning id as eq \gset

-- Lotes: dos recepciones de soya (la más antigua primero) y un aditivo en cuarentena
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((select l.producto_id is not null from public.lineas_planta l where l.codigo = 'harina'), 'la línea de harina sabe qué produce');
select public.guardar_proveedor(null, '{"codigo":"PR-167","nombre":"Juan Mamani"}', array[:'t_soya']::uuid[]) as p_soya \gset
select public.guardar_proveedor(null, '{"codigo":"PV-167","nombre":"Aceitera 167"}', array[:'t_adi']::uuid[]) as p_adi \gset
select public.registrar_recepcion(jsonb_build_object('proveedor_id', :'p_soya', 'producto_id', :'mp', 'silo_id', :'silo', 'codigo', 'RS-A167',
  'fecha', (now() - interval '2 days')::text, 'placa', '1111-AAA', 'bruto_kg', 14000, 'tara_kg', 10000, 'humedad_pct', 13, 'impurezas_pct', 1)) as r1 \gset
select public.registrar_recepcion(jsonb_build_object('proveedor_id', :'p_soya', 'producto_id', :'mp', 'silo_id', :'silo', 'codigo', 'RS-B167',
  'placa', '2222-BBB', 'bruto_kg', 30000, 'tara_kg', 10000, 'humedad_pct', 13, 'impurezas_pct', 1)) as r2 \gset
select public.registrar_recepcion(jsonb_build_object('tipo', 'aditivo', 'proveedor_id', :'p_adi', 'producto_id', :'adi', 'silo_id', :'silo_adi',
  'placa', '3333-CCC', 'bruto_kg', 12000, 'tara_kg', 10000, 'humedad_pct', 9)) as r3 \gset
select lote_id as lote_a from public.recepciones_planta where id = :'r1' \gset
select lote_id as lote_b from public.recepciones_planta where id = :'r2' \gset
select lote_id as lote_adi from public.recepciones_planta where id = :'r3' \gset
select public.guardar_jefe_turno(null, 'Jefe 167', '4821', true) as jefe \gset
reset role;

-- La tableta abre el turno y registra
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.abrir_turno(:'harina', :'manana', null, :'jefe', '4821', jsonb_build_array(jsonb_build_object('equipo_id', :'eq', 'lectura', 1000))) ->> 'turno_id' as t1 \gset
select pg_temp.verificar((select count(*) >= 2 from jsonb_array_elements(public.silos_para_consumo()) s where s ->> 'codigo' in ('SL-167', 'AD-167')), 'la tableta ve los silos con sus lotes');
select pg_temp.verificar((select count(*) from public.motivos_planta) > 0 and (select count(*) from public.etapas_planta) > 0, 'la tableta lee motivos y etapas');
select pg_temp.verificar((select count(*) = 0 from public.lotes_producidos), 'la tableta no lee Lotes directamente');
select pg_temp.verificar(jsonb_typeof(public.datos_plan_planta() -> 'productos') = 'array', 'la tableta recibe los datos del plan');

-- Consumo: 6.000 kg salen 4.000 del lote más antiguo y 2.000 del siguiente
select gen_random_uuid() as u1 \gset
select public.registrar_evento_turno(:'t1', jsonb_build_object('uid', :'u1', 'tipo', 'consumo', 'silo_id', :'silo', 'clase', 'materia_prima', 'kg', 6000)) ->> 'evento_id' as e1 \gset
select pg_temp.verificar((select public.registrar_evento_turno(:'t1', jsonb_build_object('uid', :'u1', 'tipo', 'consumo', 'silo_id', :'silo', 'clase', 'materia_prima', 'kg', 6000)) ->> 'estado') = 'repetido', 'un envío repetido no se registra dos veces');
reset role;
select pg_temp.verificar((select saldo_kg = 0 from public.lotes_producidos where id = :'lote_a') and (select saldo_kg = 18000 from public.lotes_producidos where id = :'lote_b'), 'el más antiguo primero: 4.000 + 2.000');
select pg_temp.verificar((select jsonb_array_length(detalle) = 2 and detalle -> 0 ->> 'codigo' = 'RS-A167' from public.eventos_turno where id = :'e1'), 'el evento guarda qué lotes salieron');
select pg_temp.verificar((select count(*) = 2 from public.movimientos_lote where evento_turno_id = :'e1' and tipo = 'consumo'), 'movimientos de consumo con su evento');
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_evento_turno('%s', '{"uid":"%s","tipo":"consumo","silo_id":"%s","clase":"materia_prima","kg":50000}')$$, :'t1', gen_random_uuid(), :'silo')) like '%18.000 kg disponibles%', 'no se consume más que el saldo del silo');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_evento_turno('%s', '{"uid":"%s","tipo":"consumo","silo_id":"%s","clase":"aditivo","kg":100}')$$, :'t1', gen_random_uuid(), :'silo_adi')) like '%0 kg disponibles%', 'un aditivo en cuarentena no se consume');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_evento_turno('%s', '{"uid":"%s","tipo":"consumo","silo_id":"%s","lote_id":"%s","clase":"aditivo","kg":100}')$$, :'t1', gen_random_uuid(), :'silo_adi', :'lote_adi')) like '%cuarentena%', 'tampoco eligiéndolo a mano');
-- Lote elegido a mano
select public.registrar_evento_turno(:'t1', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'consumo', 'silo_id', :'silo', 'lote_id', :'lote_b', 'clase', 'materia_prima', 'kg', 1000)) \g /dev/null
-- Merma, parada, humedad, energía, nota
select public.registrar_evento_turno(:'t1', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'merma', 'kg', 38, 'motivo_id', :'m_merma', 'etapa_id', :'etapa')) \g /dev/null
select public.registrar_evento_turno(:'t1', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'merma', 'kg', 12, 'motivo_id', :'m_merma', 'estimada', true)) \g /dev/null
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_evento_turno('%s', '{"uid":"%s","tipo":"parada","minutos":5,"motivo_id":"%s"}')$$, :'t1', gen_random_uuid(), :'m_parada')) like '%10 minutos%', 'parada desde 10 minutos');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_evento_turno('%s', '{"uid":"%s","tipo":"parada","minutos":20,"motivo_id":"%s"}')$$, :'t1', gen_random_uuid(), :'m_merma')) like '%motivo de la parada%', 'la parada lleva motivo de parada');
select public.registrar_evento_turno(:'t1', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'parada', 'minutos', 25, 'motivo_id', :'m_parada', 'equipo_id', :'eq')) \g /dev/null
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_evento_turno('%s', '{"uid":"%s","tipo":"humedad","valor":40,"etapa_id":"%s"}')$$, :'t1', gen_random_uuid(), :'etapa')) like '%5 a 30%', 'humedad de 5 a 30 %');
select public.registrar_evento_turno(:'t1', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'humedad', 'valor', 12.5, 'etapa_id', :'etapa')) \g /dev/null
select public.registrar_evento_turno(:'t1', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'energia', 'valor', 1200, 'equipo_id', :'eq')) \g /dev/null
select public.registrar_evento_turno(:'t1', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'nota', 'nota', 'Cambio a SL-02')) \g /dev/null
select pg_temp.verificar((select count(*) = 8 from public.eventos_turno where turno_id = :'t1'), 'ocho eventos registrados');
select pg_temp.verificar(pg_temp.error_de('insert into public.eventos_turno (turno_id, uid, tipo, nota) values (gen_random_uuid(), gen_random_uuid(), ''nota'', ''xx'')') is not null, 'nadie escribe directo en eventos');
-- Anular devuelve los kg
select pg_temp.verificar(pg_temp.error_de(format($$select public.anular_evento_turno('%s', 'x')$$, :'e1')) like '%por qué%', 'anular pide motivo');
select public.anular_evento_turno(:'e1', 'Un cero de más') \g /dev/null
reset role;
select pg_temp.verificar((select saldo_kg = 4000 from public.lotes_producidos where id = :'lote_a') and (select saldo_kg = 19000 from public.lotes_producidos where id = :'lote_b'), 'anular devuelve los kg a sus lotes');
select pg_temp.verificar((select anulado_en is not null and motivo_anulacion = 'Un cero de más' from public.eventos_turno where id = :'e1'), 'evento anulado con motivo');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.anular_evento_turno('%s', 'otra vez')$$, :'e1')) like '%ya está anulado%', 'no se anula dos veces');
-- Cerrar: 2 horas para completar
select public.cerrar_turno(:'t1', :'jefe', '4821', null, jsonb_build_array(jsonb_build_object('equipo_id', :'eq', 'lectura', 1500))) \g /dev/null
select public.registrar_evento_turno(:'t1', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'nota', 'nota', 'Faltaba anotar')) \g /dev/null
reset role;
update public.turnos_planta set cerrado_en = now() - interval '3 hours' where id = :'t1';
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_evento_turno('%s', '{"uid":"%s","tipo":"nota","nota":"tarde"}')$$, :'t1', gen_random_uuid())) like '%2 horas%', 'pasadas 2 horas del cierre no se registra');
reset role;

-- Comercial no registra; visitante no ve nada
select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((select count(*) >= 9 from public.eventos_turno), 'el personal lee los eventos');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_evento_turno('%s', '{"uid":"%s","tipo":"nota","nota":"hola"}')$$, :'t1', gen_random_uuid())) like 'Solo la tableta%', 'comercial no registra eventos');
reset role;
-- Aprobado: nada más
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.aprobar_turno(:'t1') \g /dev/null
select pg_temp.verificar(pg_temp.error_de(format($$select public.anular_evento_turno('%s', 'tarde ya')$$, (select id from public.eventos_turno where turno_id = :'t1' and tipo = 'nota' limit 1))) like '%aprobado%', 'un turno aprobado no se toca');
reset role;
set role anon;
select pg_temp.verificar(pg_temp.error_de($$select count(*) from public.eventos_turno$$) is not null, 'un visitante no lee eventos');
select pg_temp.verificar(pg_temp.error_de($$select public.silos_para_consumo()$$) is not null, 'un visitante no ve silos');
select pg_temp.verificar(pg_temp.error_de($$select public.datos_plan_planta()$$) is not null, 'un visitante no ve el plan');
reset role;

-- Limpieza para la ida y vuelta de la reversión
delete from public.movimientos_lote where evento_turno_id is not null;
delete from public.eventos_turno;
delete from public.lecturas_energia_turno;
delete from public.turnos_planta;
delete from public.jefes_turno;
delete from public.recepciones_planta;
delete from public.movimientos_lote where lote_id in (select id from public.lotes_producidos where clase <> 'terminado');
delete from public.lotes_producidos where clase <> 'terminado';
delete from public.proveedores_tipos;
delete from public.proveedores;
delete from public.equipos_planta where nombre = 'Molino 167';
delete from public.silos where codigo in ('SL-167', 'AD-167');
delete from public.productos where id = :'adi';
update public.usuarios set perfiles = '{gerencia}' where id = :'tab';

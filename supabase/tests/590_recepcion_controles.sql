-- Recepción en planta · seis controles (20280520000100): ticket y guía sin repetir, placa válida, hora y foto de la boleta,
-- rango del neto en configuracion, aditivo con análisis para liberarse y saldos solo como lote de apertura.
\set QUIET on
\pset tuples_only on
\pset format unaligned
begin;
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

insert into auth.users (email) values ('pro590@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('com590@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
insert into auth.users (email) values ('ger590@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
insert into public.productos (nombre, codigo, tipo_material, prefijo_lote) values ('Soya 590', 'S-590', 'materia_prima', 'SQ') returning id as soya \gset
insert into public.productos (nombre, codigo, tipo_material, prefijo_lote) values ('Aditivo 590', 'A-590', 'aditivo', 'AQ') returning id as adi \gset
insert into public.silos (codigo, nombre, tipo, capacidad_kg) values ('S590', 'Silo 590', 'silo', 900000) returning id as silo \gset
insert into public.silos (codigo, nombre, tipo) values ('A590', 'Almacén 590', 'almacen') returning id as alm \gset
select id as t_mp from public.tipos_proveedor where recepcion = 'materia_prima' and activo limit 1 \gset
select id as t_ad from public.tipos_proveedor where recepcion = 'aditivo' and activo limit 1 \gset
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, true) \gset
set local role authenticated;
select public.guardar_proveedor(null, '{"codigo":"PR-590","nombre":"Productor 590"}', array[:'t_mp']::uuid[]) as prov \gset
select public.guardar_proveedor(null, '{"codigo":"PR-591","nombre":"Productor 591"}', array[:'t_mp']::uuid[]) as prov2 \gset
select public.guardar_proveedor(null, '{"codigo":"PA-590","nombre":"Aditivos 590"}', array[:'t_ad']::uuid[]) as prov_a \gset
reset role;
-- Entrada de soya con lo de siempre; cada prueba cambia lo suyo.
create temp table base590 as select jsonb_build_object('proveedor_id', :'prov', 'producto_id', :'soya', 'silo_id', :'silo', 'placa', '5900-AAA', 'guia', 'G-590',
  'ticket', '59001', 'bruto_kg', 68000, 'humedad_pct', 12, 'impurezas_pct', 1, 'decision', 'aceptar') as s,
  jsonb_build_object('tipo', 'aditivo', 'proveedor_id', :'prov_a', 'producto_id', :'adi', 'silo_id', :'alm', 'placa', '5909-ZZZ', 'guia', 'GA-590',
  'ticket', '59090', 'bruto_kg', 13000, 'humedad_pct', 9) as a;
grant select on base590 to authenticated;
create function pg_temp.entrar(d jsonb, base text default 's') returns uuid language sql as $$
  select public.registrar_entrada_recepcion((select case base when 'a' then a else s end from base590) || d) $$;
create function pg_temp.error_entrar(d jsonb, base text default 's') returns text language plpgsql as $$
begin perform pg_temp.entrar(d, base); return null; exception when others then return sqlerrm; end $$;
create function pg_temp.error_salir(i uuid, d jsonb) returns text language plpgsql as $$
begin perform public.registrar_salida_recepcion(i, d); return null; exception when others then return sqlerrm; end $$;
grant execute on function pg_temp.entrar(jsonb, text), pg_temp.error_entrar(jsonb, text), pg_temp.error_salir(uuid, jsonb) to authenticated;
insert into storage.objects (bucket_id, name) values ('erp', 'boletas/59000000-0000-4000-8000-000000000001.jpg'), ('erp', 'boletas/59000000-0000-4000-8000-000000000002.pdf');
set local role authenticated;

-- 2 · Placa
select pg_temp.verificar(pg_temp.error_entrar('{"placa":"59001"}') like 'En la placa está el número%', 'el número de ticket no vale como placa');
select pg_temp.verificar(pg_temp.error_entrar('{"placa":"g590"}') like 'En la placa está el número%', 'el número de guía no vale como placa');
select pg_temp.verificar(pg_temp.error_entrar('{"placa":"6090"}') like 'La placa «6090» no parece%', 'solo números no es una placa');
select pg_temp.verificar(pg_temp.error_entrar('{"placa":"CAMION"}') like '%no parece una placa%', 'solo letras no es una placa');

-- El panel anterior (sin «controles») sigue registrando: la hora la pone la base y no se pide foto.
select pg_temp.entrar('{}') as r1 \gset
select pg_temp.verificar((select estado = 'en_planta' and not pide_boleta and entrada_en = now() from public.recepciones_planta where id = :'r1'), 'el panel anterior registra la entrada como siempre');
select pg_temp.verificar(pg_temp.error_entrar('{"placa":"5900 aaa","ticket":"59002","guia":"G-591"}') like '%ya está en planta%', 'la misma placa sin guion ya está en planta');

-- 4 · Rango del neto
select pg_temp.verificar(public.alertas_salida_recepcion(:'r1', 15000) = '[]', '53 t de neto ya no dan alerta (máximo 56 t)');
select pg_temp.verificar(public.alertas_salida_recepcion(:'r1', 11000)::text like '%fuera de lo normal%(5 a 56 t)%', '57 t de neto dan alerta con el rango en el texto');

-- 1 · Ticket y guía
select pg_temp.verificar(pg_temp.error_entrar('{"placa":"5901-AAA","ticket":"059001","guia":"G-599"}') like 'El ticket 059001 ya está registrado en el camión 5900-AAA%', 'el ticket repetido se bloquea aunque tenga un cero delante');
select pg_temp.verificar(pg_temp.error_entrar('{"placa":"5901-AAA","ticket":"59002"}') like 'La guía G-590 de este proveedor ya está registrada%', 'la guía repetida del mismo proveedor se bloquea');
select pg_temp.verificar(public.registrar_salida_recepcion(:'r1', '{"tara_kg":15000,"ticket":"59001"}') = :'r1', 'la salida con el mismo ticket de su entrada cierra');
select l.codigo as cod1 from public.recepciones_planta r join public.lotes_producidos l on l.id = r.lote_id where r.id = :'r1' \gset
select pg_temp.verificar(pg_temp.error_entrar('{"placa":"5901-AAA","guia":"G-599"}') like '%en la recepción ' || :'cod1' || ' del %', 'el aviso dice en qué recepción está el ticket');
select pg_temp.entrar(jsonb_build_object('proveedor_id', :'prov2', 'placa', '5902-AAA', 'ticket', '59003')) as r2 \gset
select pg_temp.verificar(:'r2' is not null, 'la misma guía de otro proveedor sí entra');
select pg_temp.verificar(pg_temp.error_salir(:'r2', '{"tara_kg":15000,"ticket":"59001"}') like 'El ticket 59001 ya está registrado%', 'la salida no acepta el ticket de otra recepción');
select set_config('request.jwt.claims', json_build_object('sub', :'ger', 'role', 'authenticated')::text, true) \gset
select public.anular_recepcion(:'r2', 'Prueba de anulación') \gset
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, true) \gset
select pg_temp.verificar(pg_temp.error_entrar('{"placa":"5903-AAA","ticket":"59003","guia":"G-593"}') is null, 'una recepción anulada libera su ticket');

-- 3 · Hora y foto de la boleta (pantalla nueva)
select pg_temp.verificar(pg_temp.error_entrar('{"controles":true,"placa":"5904-AAA","ticket":"59004","guia":"G-594"}') like 'Escriba la hora de entrada%', 'la pantalla nueva pide la hora de entrada');
select pg_temp.verificar(pg_temp.error_entrar(jsonb_build_object('controles', true, 'placa', '5904-AAA', 'ticket', '59004', 'guia', 'G-594', 'entrada_en', now() + interval '1 hour')) like '%no puede ser futura%', 'la hora de entrada no puede ser futura');
select pg_temp.verificar(pg_temp.error_entrar(jsonb_build_object('controles', true, 'placa', '5904-AAA', 'ticket', '59004', 'guia', 'G-594', 'entrada_en', now() - interval '16 days')) like '%más de 15 días%', 'ni de hace más de 15 días');
select pg_temp.entrar(jsonb_build_object('controles', true, 'placa', '5904-AAA', 'ticket', '59004', 'guia', 'G-594', 'entrada_en', now() - interval '3 hours')) as r4 \gset
select pg_temp.verificar((select entrada_en = now() - interval '3 hours' and fecha = entrada_en and creado_en = now() and pide_boleta from public.recepciones_planta where id = :'r4'), 'guarda la hora de la boleta y aparte cuándo se registró');
select pg_temp.verificar(pg_temp.error_salir(:'r4', jsonb_build_object('controles', true, 'tara_kg', 15000, 'ticket', '59004', 'salida_en', now())) like 'Suba la foto de la boleta%', 'la salida pide la foto');
select pg_temp.verificar(pg_temp.error_salir(:'r4', jsonb_build_object('controles', true, 'tara_kg', 15000, 'ticket', '59004', 'foto_despues', true, 'salida_en', now() - interval '4 hours')) like '%anterior a la de entrada%', 'la salida no es antes de la entrada');
select pg_temp.verificar(pg_temp.error_salir(:'r4', jsonb_build_object('controles', true, 'tara_kg', 15000, 'ticket', '59004', 'salida_en', now(), 'foto_boleta', 'boletas/59000000-0000-4000-8000-00000000000f.jpg')) like 'No se encontró la foto%', 'la foto tiene que estar subida');
select public.registrar_salida_recepcion(:'r4', jsonb_build_object('controles', true, 'tara_kg', 15000, 'ticket', '59004', 'foto_boleta', 'boletas/59000000-0000-4000-8000-000000000001.jpg', 'salida_en', now() - interval '2 hours')) \gset
select pg_temp.verificar((select estado = 'cerrada' and salida_en = now() - interval '2 hours' and foto_boleta like 'boletas/%1.jpg' from public.recepciones_planta where id = :'r4'), 'cierra con la hora de salida y la foto');
select pg_temp.entrar(jsonb_build_object('controles', true, 'placa', '5905-AAA', 'ticket', '59005', 'guia', 'G-595', 'entrada_en', now() - interval '1 hour')) as r5 \gset
select public.registrar_salida_recepcion(:'r5', jsonb_build_object('controles', true, 'tara_kg', 15000, 'ticket', '59005', 'foto_despues', true, 'salida_en', now())) \gset
select pg_temp.verificar((select foto_boleta is null and pide_boleta from public.recepciones_planta where id = :'r5'), '«La subo después» cierra y deja la foto pendiente');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_foto_boleta(%L, 'boletas/59000000-0000-4000-8000-000000000001.jpg')$$, :'r5')) like 'Esa foto ya es de otra%', 'la foto de otra recepción no vale');
select public.guardar_foto_boleta(:'r5', 'boletas/59000000-0000-4000-8000-000000000002.pdf') \gset
select pg_temp.verificar((select foto_boleta like '%2.pdf' from public.recepciones_planta where id = :'r5'), 'la foto pendiente se sube después');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_foto_boleta(%L, 'boletas/59000000-0000-4000-8000-000000000002.pdf')$$, :'r5')) like '%ya tiene su foto%', 'producción no reemplaza una foto guardada');
-- Envío repetido de la misma pantalla: devuelve la misma recepción, no el aviso de ticket repetido.
select gen_random_uuid() as u \gset
select pg_temp.entrar(jsonb_build_object('uid', :'u', 'placa', '5906-AAA', 'ticket', '59006', 'guia', 'G-596')) as r6 \gset
select pg_temp.verificar(pg_temp.entrar(jsonb_build_object('uid', :'u', 'placa', '5906-AAA', 'ticket', '59006', 'guia', 'G-596')) = :'r6', 'el doble clic no duplica ni da error');
select pg_temp.verificar((select viajes = 1 from public.tara_habitual_placa('5900 aaa')), 'la tara habitual reconoce la placa sin guion');
-- Carga mixta: el mismo camión pesa dos veces con dos boletas.
select public.registrar_salida_recepcion(:'r6', '{"tara_kg":43000,"ticket":"59006"}') \gset
select pg_temp.verificar(pg_temp.error_entrar('{"placa":"5906-AAA","ticket":"59007","guia":"G-597","bruto_kg":43000}') is null, 'la carga mixta (mismo camión, segunda boleta) sigue entrando');

-- 6 · Saldos que ya estaban en planta
select pg_temp.verificar(pg_temp.error_entrar('{"observaciones":"Cargo inicial de saldo"}', 'a') like 'Un saldo que ya estaba%', 'un cargo inicial no entra como camión');
select pg_temp.entrar('{"bruto_kg":48000}', 'a') as a1 \gset
select pg_temp.verificar(pg_temp.error_salir(:'a1', '{"tara_kg":1000,"ticket":"59090"}') like 'Un camión de 1.000 kg no puede traer 47.000 kg%', 'una tara inventada no cierra');
select set_config('request.jwt.claims', json_build_object('sub', :'ger', 'role', 'authenticated')::text, true) \gset
select public.anular_recepcion(:'a1', 'Saldo inicial de prueba') \gset
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, true) \gset
select public.registrar_lote_apertura(jsonb_build_object('producto_id', :'adi', 'silo_id', :'alm', 'kg', 47000)) as ap \gset
select pg_temp.verificar((select estado = 'liberado' and origen = 'inventario_inicial' from public.lotes_producidos where id = :'ap'), 'el lote de apertura entra liberado, como siempre');
select pg_temp.verificar((select bool_and(cumple) from public.requisitos_liberar(:'ap')), 'al inventario inicial no se le pide análisis');

-- 5 · Aditivo con análisis
select pg_temp.entrar('{}', 'a') as a2 \gset
select public.registrar_salida_recepcion(:'a2', '{"tara_kg":5000,"ticket":"59090"}') \gset
select lote_id as la from public.recepciones_planta where id = :'a2' \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.decidir_lote(%L, ''liberar'', null)', :'la')) like 'Para liberar falta: Análisis del aditivo%', 'un aditivo recibido no se libera sin análisis');
select public.registrar_analisis(:'la', 'laboratorio', '{}') \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.decidir_lote(%L, ''liberar'', null)', :'la')) like 'Para liberar falta: Análisis del aditivo%', 'un análisis vacío no cuenta');
select public.registrar_analisis(:'la', 'laboratorio', '{"numero_informe":"INF-590"}') \gset
select public.decidir_lote(:'la', 'liberar', null);
select pg_temp.verificar((select estado = 'liberado' from public.lotes_producidos where id = :'la'), 'con su análisis se libera');
reset role;
-- Un aditivo que ya estaba liberado antes de este cambio sigue liberado (no se toca ningún lote).
select pg_temp.verificar(not exists (select 1 from public.cambios_estado_lote where lote_id = :'ap'), 'el lote de apertura no cambió de estado');

-- Permisos
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.registrar_entrada_recepcion_base(jsonb)', 'execute')
  and not has_function_privilege('authenticated', 'public.registrar_salida_recepcion_base(uuid, jsonb)', 'execute')
  and not has_function_privilege('authenticated', 'public.registrar_recepcion(jsonb)', 'execute')
  and not has_function_privilege('anon', 'public.guardar_foto_boleta(uuid, text)', 'execute'), 'los controles no se pueden saltar por la API');
select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, true) \gset
set local role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_foto_boleta(%L, 'x')$$, :'r5')) like 'Solo producción%', 'comercial no sube la boleta');
select pg_temp.verificar(pg_temp.error_de($$insert into storage.objects (bucket_id, name) values ('erp', 'boletas/x.jpg')$$) is not null, 'ni escribe en la carpeta de boletas');
reset role;
rollback;

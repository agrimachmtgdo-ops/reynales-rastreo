-- Fase 1 · A · Con el módulo «acopio» prendido (Planta Monteagudo): configuración, carga de productores desde una
-- planilla con revisión de duplicados por CI o NIT, boletas numeradas con varias pesadas, tara de sacos y neto,
-- permisos y anulación. Al final se apaga otra vez: todo vuelve a quedar inerte.
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(cond boolean, msg text) returns void language plpgsql as $$
begin
  if cond is not true then raise exception 'FALLÓ: %', msg; end if;
  raise notice 'ok - %', msg;
end $$;
create function pg_temp.error_de(sql text) returns text language plpgsql as $$
begin
  execute sql;
  return null;
exception when others then
  return sqlstate || ' ' || sqlerrm;
end $$;
create function pg_temp.como(u uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, false)
$$;

insert into auth.users (email) values ('adm431@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
insert into auth.users (email) values ('pro431@reynales.test') returning id as pro \gset
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
insert into auth.users (email) values ('alm431@reynales.test') returning id as alm \gset
update public.usuarios set activo = true, perfiles = '{almacen}' where id = :'alm';
insert into auth.users (email) values ('ger431@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';

insert into public.productos (nombre, codigo, tipo_material) values ('Maní descascarado 431', 'MD-431', 'materia_prima') returning id as mani \gset
insert into public.productos (nombre, codigo, tipo_material) values ('Aditivo 431', 'AD-431', 'aditivo') returning id as adi \gset
select id as t_adi from public.tipos_proveedor where recepcion = 'aditivo' order by nombre limit 1 \gset
select id as t_mp from public.tipos_proveedor where recepcion = 'materia_prima' order by nombre limit 1 \gset

-- 1 · El administrador prende el módulo.
select pg_temp.como(:'pro');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de($$select public.cambiar_modulo('acopio', true)$$) like '42501%', 'producción no prende módulos');
reset role;
select pg_temp.como(:'adm');
set role authenticated;
select public.cambiar_modulo('acopio', true) \g /dev/null
reset role;
select pg_temp.verificar(public.acopio_activo(), 'el administrador prende el acopio');

-- 2 · Tipo «Productor de maní» (catálogo de planta) y configuración.
select pg_temp.como(:'pro');
set role authenticated;
select public.guardar_catalogo_planta('tipos_proveedor', null, '{"nombre":"Productor de maní 431","recepcion":"materia_prima","orden":9}') as t_mani \gset
-- Un productor de soya ya registrado con su CI (para la revisión de duplicados).
select public.guardar_proveedor(null, '{"codigo":"PS-431","nombre":"Juan Pérez","documento":"7.123.456"}', array[:'t_mp']::uuid[]) as juan \gset
select pg_temp.verificar(pg_temp.error_de($$select public.acopio_revisar_productores('[{"nombre":"X","documento":"123"}]')$$)
  = 'P0001 Falta elegir el tipo de proveedor de los productores en Acopio → Configuración.', 'sin configuración no se revisa la planilla');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_configuracion_acopio('{"tara_saco_kg":0.2}')$$)) like '42501 Solo el administrador%',
  'solo el administrador cambia la configuración');
reset role;
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_configuracion_acopio(jsonb_build_object('tipo_proveedor_id', %L))$$, :'t_adi'))
  like '%debe estar activo y recibir materia prima%', 'el tipo de los productores recibe materia prima');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_configuracion_acopio(jsonb_build_object('producto_id', %L))$$, :'adi'))
  like '%materia prima activa%', 'el producto que se acopia es materia prima');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_configuracion_acopio('{"tara_saco_kg":"6"}')$$) like '%de 0 a 5 kg%', 'peso de un saco vacío de 0 a 5 kg');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_configuracion_acopio('{"tara_saco_kg":"0,2"}')$$) like '%debe ser un número%', 'peso escrito con coma: mensaje claro');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_configuracion_acopio('{"siguiente_numero":"12.5"}')$$) like '%sin decimales%', 'número de boleta entero');
select public.guardar_configuracion_acopio(jsonb_build_object('tipo_proveedor_id', :'t_mani', 'producto_id', :'mani', 'tara_saco_kg', '0.15',
  'siguiente_numero', 1001)) \g /dev/null
reset role;
select pg_temp.verificar((select tipo_proveedor_id = :'t_mani' and producto_id = :'mani' and tara_saco_kg = 0.15 and siguiente_numero = 1001
  and actualizado_por = :'adm' from public.acopio_configuracion), 'configuración guardada');

-- 3 · Planilla de productores: vista previa (no guarda) y confirmación (crea solo los nuevos).
\set planilla '[{"fila":2,"nombre":"Juan  Perez","documento":"7123456","zona":"Candua","municipio":"Monteagudo","telefono":"700-11-223"},{"fila":3,"nombre":"María Flores","documento":"5.499.001 CH","zona":"San Juan","municipio":"Monteagudo","telefono":"(+591) 71234567"},{"fila":4,"nombre":"Pedro Flores","documento":"5499001ch"},{"fila":5,"nombre":"","documento":"1234567"},{"fila":6,"nombre":"Ana Gómez","documento":" "},{"fila":7,"nombre":"Luis Vaca","documento":"8888888","telefono":"no tiene"},{"fila":8,"codigo":"pr-x1","nombre":"Rosa Cruz","documento":"9999999","zona":"Pedernal"}]'
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.acopio_revisar_productores(%L)', :'planilla')) like '42501 Solo el administrador, gerencia o producción%',
  'almacén no carga productores');
reset role;
select pg_temp.como(:'pro');
set role authenticated;
select public.acopio_revisar_productores(:'planilla') as previa \gset
reset role;
select pg_temp.verificar((:'previa'::jsonb ->> 'nuevos')::int = 2 and (:'previa'::jsonb ->> 'existen')::int = 1
  and (:'previa'::jsonb ->> 'repetidos')::int = 1 and (:'previa'::jsonb ->> 'errores')::int = 3, 'vista previa: 2 nuevos, 1 ya registrado, 1 repetido y 3 con error');
select pg_temp.verificar((select string_agg(x ->> 'fila' || ':' || (x ->> 'estado'), ',' order by (x ->> 'fila')::int)
  from jsonb_array_elements(:'previa'::jsonb -> 'filas') x) = '2:existe,3:nuevo,4:repetido,5:error,6:error,7:error,8:nuevo', 'estado de cada fila');
select pg_temp.verificar((select x ->> 'mensaje' from jsonb_array_elements(:'previa'::jsonb -> 'filas') x where x ->> 'fila' = '2')
  = 'Ya está registrado: Juan Pérez (PS-431).', 'el CI con puntos se reconoce como el mismo');
select pg_temp.verificar((select x ->> 'mensaje' from jsonb_array_elements(:'previa'::jsonb -> 'filas') x where x ->> 'fila' = '4')
  = 'El CI o NIT 5499001ch ya está en la fila 3 de la planilla.', 'el repetido dice en qué fila está el primero');
select pg_temp.verificar((select string_agg(x ->> 'mensaje', ' | ' order by (x ->> 'fila')::int) from jsonb_array_elements(:'previa'::jsonb -> 'filas') x where x ->> 'estado' = 'error')
  = 'Falta el nombre. | Falta el CI o NIT. | El teléfono no es válido: solo números (y + al inicio), de 6 a 20.', 'motivo de cada error');
select pg_temp.verificar((select string_agg(x ->> 'codigo', ',' order by (x ->> 'fila')::int) from jsonb_array_elements(:'previa'::jsonb -> 'filas') x where x ->> 'estado' = 'nuevo')
  = 'PM-0001,PR-X1', 'código PM-0001 para el nuevo sin código; el escrito se respeta en mayúsculas');
select pg_temp.verificar((select count(*) from public.proveedores where documento in ('5.499.001 CH', '9999999')) = 0, 'la vista previa no guarda nada');

select pg_temp.como(:'pro');
set role authenticated;
select public.acopio_importar_productores(:'planilla') as hecho \gset
reset role;
select pg_temp.verificar((:'hecho'::jsonb ->> 'creados')::int = 2, 'se crean los 2 nuevos');
select pg_temp.verificar((select codigo = 'PM-0001' and nombre = 'María Flores' and zona = 'San Juan' and municipio = 'Monteagudo'
  and telefono = '+591 71234567' and activo from public.proveedores where documento = '5.499.001 CH'), 'productor con comunidad, municipio y teléfono ordenado');
select pg_temp.verificar((select count(*) from public.proveedores p join public.proveedores_tipos pt on pt.proveedor_id = p.id
  where p.codigo in ('PM-0001', 'PR-X1') and pt.tipo_id = :'t_mani') = 2, 'los nuevos quedan con el tipo de productores');
select pg_temp.verificar((select municipio is null and nombre = 'Juan Pérez' from public.proveedores where id = :'juan'), 'el ya registrado no se toca');
select pg_temp.como(:'pro');
set role authenticated;
select public.acopio_importar_productores(:'planilla') as otra \gset
reset role;
select pg_temp.verificar((:'otra'::jsonb ->> 'creados')::int = 0, 'la misma planilla otra vez no crea nada (todos ya existen)');
select id as maria from public.proveedores where codigo = 'PM-0001' \gset
select id as rosa from public.proveedores where codigo = 'PR-X1' \gset

-- 4 · Boletas de acopio.
select gen_random_uuid() as uid1 \gset
\set p3 '[{"bruto_kg":520.5,"sacos":10},{"bruto_kg":498,"sacos":10},{"bruto_kg":"260","sacos":"5"}]'
select pg_temp.como(:'alm');
set role authenticated;
select public.registrar_boleta_acopio(jsonb_build_object('id', :'uid1', 'proveedor_id', :'maria', 'pesadas', :'p3'::jsonb, 'placa', ' 2345 abc ')) as b1 \gset
reset role;
select (:'b1'::jsonb ->> 'id') as b1id \gset
select pg_temp.verificar((:'b1'::jsonb ->> 'numero')::int = 1001, 'la primera boleta lleva el número configurado (1001)');
select pg_temp.verificar((select numero = 1001 and fecha = (now() at time zone 'America/La_Paz')::date and producto_id = :'mani' and sacos = 25
  and bruto_kg = 1278.5 and tara_saco_kg = 0.15 and tara_kg = 3.8 and neto_kg = 1274.7 and placa = '2345ABC' and registrado_por = :'alm'
  and anulada_en is null from public.boletas_acopio where id = :'b1id'),
  'bruto = suma de las pesadas; tara = 25 sacos × 0,15 kg = 3,8 kg; neto 1.274,7 kg; producto y fecha por omisión');
select pg_temp.verificar((select array_agg(numero || ':' || bruto_kg || ':' || sacos order by numero) from public.pesadas_boleta_acopio
  where boleta_id = :'b1id') = array['1:520.5:10', '2:498.0:10', '3:260.0:5'], 'cada pesada queda guardada');
select pg_temp.verificar((select siguiente_numero from public.acopio_configuracion) = 1002, 'el siguiente número avanza');

-- La misma boleta enviada dos veces (doble toque o reintento) no se duplica.
select pg_temp.como(:'alm');
set role authenticated;
select public.registrar_boleta_acopio(jsonb_build_object('id', :'uid1', 'proveedor_id', :'maria', 'pesadas', :'p3'::jsonb)) as b1b \gset
select public.registrar_boleta_acopio(jsonb_build_object('proveedor_id', :'rosa', 'fecha', (now() at time zone 'America/La_Paz')::date - 1,
  'tara_saco_kg', '0', 'producto_id', :'mani', 'observaciones', ' Entrega de prueba ',
  'pesadas', '[{"bruto_kg":61.2,"sacos":1}]'::jsonb)) as b2 \gset
reset role;
select pg_temp.verificar((:'b1b'::jsonb ->> 'numero')::int = 1001 and (:'b1b'::jsonb ->> 'repetida')::boolean
  and (select count(*) from public.boletas_acopio) = 2, 'repetida: devuelve la misma boleta y no crea otra');
select pg_temp.verificar((select numero = 1002 and fecha = (now() at time zone 'America/La_Paz')::date - 1 and tara_kg = 0 and neto_kg = 61.2
  and observaciones = 'Entrega de prueba' and placa is null from public.boletas_acopio where id = (:'b2'::jsonb ->> 'id')::uuid),
  'boleta de un saco, de ayer y sin tara: número 1002, neto = bruto');

-- Errores claros.
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_boleta_acopio(jsonb_build_object('proveedor_id', %L, 'pesadas', '[{"bruto_kg":50,"sacos":1}]'::jsonb))$$, :'juan'))
  = 'P0001 El proveedor elegido no es del tipo «Productor de maní 431». Márquelo en Catálogos → Planta → Proveedores.', 'solo productores del tipo configurado');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_boleta_acopio(jsonb_build_object('proveedor_id', %L))$$, :'maria'))
  = 'P0001 Escriba al menos una pesada de la báscula de plataforma.', 'sin pesadas no hay boleta');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_boleta_acopio(jsonb_build_object('proveedor_id', %L, 'pesadas', '[{"bruto_kg":50,"sacos":2.5}]'::jsonb))$$, :'maria'))
  like '%Pesada 1: escriba cuántos sacos%', 'los sacos son enteros');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_boleta_acopio(jsonb_build_object('proveedor_id', %L, 'pesadas', '[{"bruto_kg":50,"sacos":1},{"bruto_kg":"0","sacos":1}]'::jsonb))$$, :'maria'))
  like '%Pesada 2: escriba el peso%', 'cada pesada pesa más de 0 kg');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_boleta_acopio(jsonb_build_object('proveedor_id', %L, 'pesadas', '[{"bruto_kg":"50,5","sacos":1}]'::jsonb))$$, :'maria'))
  like '%Pesada 1: el peso debe ser un número.', 'un peso que no es número: mensaje claro');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_boleta_acopio(jsonb_build_object('proveedor_id', %L, 'fecha', (now() at time zone 'America/La_Paz')::date + 1, 'pesadas', '[{"bruto_kg":50,"sacos":1}]'::jsonb))$$, :'maria'))
  like '%no puede ser posterior a hoy%', 'no se registran boletas con fecha futura');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_boleta_acopio(jsonb_build_object('proveedor_id', %L, 'pesadas', '[{"bruto_kg":1,"sacos":10}]'::jsonb))$$, :'maria'))
  = 'P0001 La tara de los sacos (1.5 kg) no puede ser igual o mayor que el peso bruto (1.0 kg).', 'la tara de los sacos es menor que el bruto');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_boleta_acopio(jsonb_build_object('proveedor_id', %L, 'producto_id', %L, 'pesadas', '[{"bruto_kg":50,"sacos":1}]'::jsonb))$$, :'maria', :'adi'))
  like '%materia prima activa%', 'el producto de la boleta es materia prima');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_boleta_acopio(jsonb_build_object('proveedor_id', %L, 'pesadas', '[{"bruto_kg":50,"sacos":1}]'::jsonb))$$, :'maria'))
  like '42501 Las boletas de acopio las registran%', 'gerencia no registra boletas (las registra recepción)');
reset role;
select pg_temp.verificar((select count(*) from public.boletas_acopio) = 2 and (select siguiente_numero from public.acopio_configuracion) = 1003,
  'los intentos con error no gastan números');

-- El número no puede bajar de lo ya usado.
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_configuracion_acopio('{"siguiente_numero":1000}')$$)
  = 'P0001 El siguiente número de boleta no puede ser menor que 1003 (ya hay boletas hasta el 1002).', 'el número de boleta no se reutiliza');
reset role;

-- 5 · Lectura con sesión y sin sesión.
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar((select count(*) from public.boletas_acopio) = 2 and (select count(*) from public.pesadas_boleta_acopio) = 4
  and (select count(*) from public.acopio_configuracion) = 1, 'con el módulo prendido el personal ve boletas, pesadas y configuración');
reset role;
set role anon;
select pg_temp.verificar(pg_temp.error_de('select count(*) from public.boletas_acopio') like '42501%', 'anon no lee boletas');
reset role;

-- 6 · Anulación con motivo.
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.anular_boleta_acopio(%L, 'Pesada equivocada')$$, :'b1id')) like '42501 Solo gerencia o el administrador%',
  'almacén no anula boletas');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.anular_boleta_acopio(%L, 'mal')$$, :'b1id')) like '%motivo de la anulación%', 'la anulación pide motivo');
select public.anular_boleta_acopio(:'b1id', 'Pesada equivocada, se rehace') \g /dev/null
select pg_temp.verificar(pg_temp.error_de(format($$select public.anular_boleta_acopio(%L, 'Otra vez')$$, :'b1id')) = 'P0001 La boleta ya está anulada.', 'no se anula dos veces');
reset role;
select pg_temp.verificar((select anulada_por = :'ger' and anulada_motivo = 'Pesada equivocada, se rehace' and numero = 1001 from public.boletas_acopio where id = :'b1id'),
  'la boleta anulada conserva su número, con quién y por qué');

-- 7 · Municipio desde el catálogo: se guarda si llega; si no llega, se deja.
select pg_temp.como(:'pro');
set role authenticated;
select public.guardar_proveedor(:'rosa', '{"codigo":"PR-X1","nombre":"Rosa Cruz","documento":"9999999","zona":"Pedernal","municipio":"Villa Vaca Guzmán"}', array[:'t_mani']::uuid[]) \g /dev/null
select public.guardar_proveedor(:'rosa', '{"codigo":"PR-X1","nombre":"Rosa Cruz","documento":"9999999","zona":"Pedernal"}', array[:'t_mani']::uuid[]) \g /dev/null
reset role;
select pg_temp.verificar((select municipio from public.proveedores where id = :'rosa') = 'Villa Vaca Guzmán', 'el municipio se guarda y no se borra si el formulario no lo manda');

-- 8 · Apagado otra vez: todo queda inerte y los datos se conservan.
select pg_temp.como(:'adm');
set role authenticated;
select public.cambiar_modulo('acopio', false) \g /dev/null
reset role;
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar((select count(*) from public.boletas_acopio) = 0, 'apagado: no se ven las boletas');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_boleta_acopio(jsonb_build_object('proveedor_id', %L, 'pesadas', '[{"bruto_kg":50,"sacos":1}]'::jsonb))$$, :'maria'))
  like '42501 El acopio no está activo%', 'apagado: no se registran boletas');
reset role;
select pg_temp.verificar((select count(*) from public.boletas_acopio) = 2, 'apagado: los datos se conservan');

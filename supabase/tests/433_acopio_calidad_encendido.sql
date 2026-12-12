-- Fase 1 · B · Con el módulo «acopio» prendido (Planta Monteagudo): configuración de la calidad, destinos y límites de
-- aflatoxina, análisis de calidad por boleta y por microlote (rubros y calibres del catálogo), microlotes con su
-- trazabilidad, retención y liberación por aflatoxina, decisiones de gerencia, anulaciones y permisos.
-- Al final se apaga otra vez: todo vuelve a quedar inerte. Los valores (límites, rubros) son de prueba, no reales.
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

insert into auth.users (email) values ('adm433@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
insert into auth.users (email) values ('pro433@reynales.test') returning id as pro \gset
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
insert into auth.users (email) values ('alm433@reynales.test') returning id as alm \gset
update public.usuarios set activo = true, perfiles = '{almacen}' where id = :'alm';
insert into auth.users (email) values ('ger433@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
insert into auth.users (email) values ('log433@reynales.test') returning id as log \gset
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';
insert into auth.users (email) values ('com433@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
insert into auth.users (email) values ('tes433@reynales.test') returning id as tes \gset
update public.usuarios set activo = true, perfiles = '{tesoreria}' where id = :'tes';

-- Productores, tipo y producto de la prueba 431 (se conservan tras la ida y vuelta de la reversión de la Parte A).
select id as mani from public.productos where codigo = 'MD-431' \gset
select id as t_mani from public.tipos_proveedor where nombre = 'Productor de maní 431' \gset
select id as maria from public.proveedores where codigo = 'PM-0001' \gset
select id as rosa from public.proveedores where codigo = 'PR-X1' \gset
insert into public.productos (nombre, codigo, tipo_material) values ('Sésamo 433', 'SE-433', 'materia_prima') returning id as sesamo \gset

-- 1 · Prender el módulo y configurar el acopio (Parte A).
select pg_temp.como(:'adm');
set role authenticated;
select public.cambiar_modulo('acopio', true) \g /dev/null
select public.guardar_configuracion_acopio(jsonb_build_object('tipo_proveedor_id', :'t_mani', 'producto_id', :'mani', 'tara_saco_kg', '0.15',
  'siguiente_numero', 2001)) \g /dev/null
reset role;
select pg_temp.verificar(public.acopio_activo(), 'el administrador prende el acopio');

-- 2 · Qué se mide: rubros y calibres del catálogo de la Fase 0 (Materias primas → «Editar muestra»).
select pg_temp.como(:'pro');
set role authenticated;
select public.guardar_rubros_recepcion(:'mani', '{"rubros":[
  {"rubro":"humedad","nombre":"Humedad","minimo":2,"maximo":30,"obligatorio":true},
  {"rubro":"impurezas","nombre":"Impurezas","minimo":0,"maximo":20},
  {"rubro":"impurezas_criticas","nombre":"Impurezas críticas","minimo":0,"maximo":100},
  {"rubro":"dano_mayor","nombre":"Daño mayor","minimo":0,"maximo":100,"obligatorio":true},
  {"rubro":"dano_menor","nombre":"Daño menor","minimo":0,"maximo":100},
  {"rubro":"aflatoxina","nombre":"Aflatoxina","unidad":"ppb","minimo":0,"maximo":1000}],
  "clases":[{"codigo":"38/42"},{"codigo":"40/50"},{"codigo":"50/60"}]}') \g /dev/null
select public.guardar_rubros_recepcion(:'sesamo', '{"rubros":[{"rubro":"humedad","nombre":"Humedad","minimo":2,"maximo":30,"obligatorio":true}],
  "clases":[{"codigo":"S-1"}]}') \g /dev/null
reset role;
select id as c38 from public.clases_producto where producto_id = :'mani' and codigo = '38/42' \gset
select id as c40 from public.clases_producto where producto_id = :'mani' and codigo = '40/50' \gset
select id as c50 from public.clases_producto where producto_id = :'mani' and codigo = '50/60' \gset
select id as cs1 from public.clases_producto where producto_id = :'sesamo' and codigo = 'S-1' \gset
select pg_temp.verificar((select string_agg(rubro, ',' order by orden) from public.acopio_rubros(:'mani'))
  = 'humedad,impurezas,impurezas_criticas,dano_mayor,dano_menor', 'la muestra usa los rubros del catálogo, sin la aflatoxina (va por microlote)');

-- 3 · Configuración de la calidad: solo el administrador.
select pg_temp.como(:'pro');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_configuracion_calidad_acopio('{"calibres_tolerancia_pct":0.5}')$$)
  like '42501 Solo el administrador%', 'producción no cambia la configuración de calidad');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_configuracion_calidad_acopio('{"calibres_tolerancia_pct":0.5}')$$)
  like '42501 Solo el administrador%', 'gerencia tampoco');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_destino_aflatoxina(null, '{"nombre":"Destino 433","limite_ppb":10,"accion":"retener"}')$$)
  like '42501 Solo el administrador%', 'gerencia no cambia los límites de aflatoxina');
reset role;
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_configuracion_calidad_acopio('{"calibres_tolerancia_pct":"6"}')$$)
  like '%de 0 a 5 puntos%', 'tolerancia de la suma de calibres de 0 a 5 puntos');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_configuracion_calidad_acopio('{"aflatoxina_obligatoria":"tal vez"}')$$)
  like '%sí o no%', 'aflatoxina obligatoria: sí o no');
select public.guardar_configuracion_calidad_acopio('{"calibres_tolerancia_pct":"0.5"}') \g /dev/null
reset role;
select pg_temp.verificar((select calibres_tolerancia_pct = 0.5 and aflatoxina_obligatoria and actualizado_por = :'adm' from public.acopio_configuracion),
  'configuración de calidad guardada (la aflatoxina sigue obligatoria: solo cambia lo que llega)');

-- 4 · Destinos y límites de aflatoxina (valores de prueba).
select pg_temp.como(:'adm');
set role authenticated;
select public.guardar_destino_aflatoxina(null, '{"nombre":"Destino A 433","limite_ppb":"10","accion":"retener"}') as da \gset
select public.guardar_destino_aflatoxina(null, '{"nombre":"Destino B 433","limite_ppb":20,"accion":"precio_distinto"}') as db \gset
select public.guardar_destino_aflatoxina(null, '{"nombre":"Destino C 433","limite_ppb":5,"accion":"rechazar","activo":false}') as dc \gset
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_destino_aflatoxina(null, '{"nombre":" destino a 433 ","limite_ppb":4,"accion":"retener"}')$$)
  = 'P0001 Ya hay un destino «destino a 433».', 'no se repite un destino');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_destino_aflatoxina(null, '{"nombre":"Destino D","limite_ppb":0,"accion":"retener"}')$$)
  like '%de más de 0 a 1.000 ppb%', 'el límite es mayor que 0');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_destino_aflatoxina(null, '{"nombre":"Destino D","limite_ppb":4,"accion":"quemar"}')$$)
  like '%retener, rechazar, otro destino o precio distinto%', 'la acción es una de las previstas');
reset role;
select pg_temp.verificar((select limite_ppb = 10 and accion = 'retener' and activo and actualizado_por = :'adm' from public.acopio_destinos where id = :'da')
  and (select not activo from public.acopio_destinos where id = :'dc'), 'destinos con su límite y su acción');

-- 5 · Boletas (Parte A) para la prueba.
select pg_temp.como(:'alm');
set role authenticated;
select public.registrar_boleta_acopio(jsonb_build_object('proveedor_id', :'maria', 'pesadas', '[{"bruto_kg":1000,"sacos":20}]'::jsonb)) ->> 'id' as b1 \gset
select public.registrar_boleta_acopio(jsonb_build_object('proveedor_id', :'rosa', 'pesadas', '[{"bruto_kg":500,"sacos":10}]'::jsonb)) ->> 'id' as b2 \gset
reset role;
select pg_temp.verificar((select numero = 2001 and neto_kg = 997.0 from public.boletas_acopio where id = :'b1')
  and (select numero = 2002 and neto_kg = 498.5 from public.boletas_acopio where id = :'b2'), 'boletas 2001 (997 kg neto) y 2002 (498,5 kg)');

-- 6 · Análisis de calidad de la boleta.
\set muestra '{"humedad":"7.5","impurezas":"1.2345","impurezas_criticas":"0","dano_mayor":"9","dano_menor":" 2 "}'
select gen_random_uuid() as an1 \gset
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_calidad_acopio(jsonb_build_object('boleta_id', %L, 'valores', '{"impurezas":1}'::jsonb,
  'calibres', jsonb_build_array(jsonb_build_object('clase_id', %L, 'pct', 100))))$$, :'b1', :'c38'))
  = 'P0001 Escriba «Humedad» (es obligatorio).', 'los rubros obligatorios del catálogo se piden');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_calidad_acopio(jsonb_build_object('boleta_id', %L, 'valores', '{"humedad":45,"dano_mayor":1}'::jsonb,
  'calibres', jsonb_build_array(jsonb_build_object('clase_id', %L, 'pct', 100))))$$, :'b1', :'c38'))
  = 'P0001 «Humedad» va de 2 a 30 %.', 'cada rubro dentro de su rango del catálogo');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_calidad_acopio(jsonb_build_object('boleta_id', %L, 'valores', '{"humedad":"7,5","dano_mayor":1}'::jsonb,
  'calibres', jsonb_build_array(jsonb_build_object('clase_id', %L, 'pct', 100))))$$, :'b1', :'c38'))
  = 'P0001 «Humedad» debe ser un número.', 'un valor que no es número: mensaje claro');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_calidad_acopio(jsonb_build_object('boleta_id', %L, 'valores', '{"humedad":7,"dano_mayor":1,"aflatoxina":3}'::jsonb,
  'calibres', jsonb_build_array(jsonb_build_object('clase_id', %L, 'pct', 100))))$$, :'b1', :'c38'))
  = 'P0001 El rubro «aflatoxina» no es de la muestra de este producto.', 'la aflatoxina no va en la muestra (va por microlote)');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_calidad_acopio(jsonb_build_object('boleta_id', %L, 'valores', '{"humedad":7,"dano_mayor":1}'::jsonb))$$, :'b1'))
  = 'P0001 Escriba la distribución por calibre (en % de la muestra).', 'con calibres en el catálogo, la distribución es obligatoria');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_calidad_acopio(jsonb_build_object('boleta_id', %L, 'valores', '{"humedad":7,"dano_mayor":1}'::jsonb,
  'calibres', jsonb_build_array(jsonb_build_object('clase_id', %L, 'pct', 60), jsonb_build_object('clase_id', %L, 'pct', '39.4'))))$$, :'b1', :'c38', :'c40'))
  = 'P0001 La distribución por calibre suma 99,4 %: debe sumar 100 % (± 0,5 puntos).', 'la suma de calibres respeta la tolerancia configurada');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_calidad_acopio(jsonb_build_object('boleta_id', %L, 'valores', '{"humedad":7,"dano_mayor":1}'::jsonb,
  'calibres', jsonb_build_array(jsonb_build_object('clase_id', %L, 'pct', 50), jsonb_build_object('clase_id', %L, 'pct', 50))))$$, :'b1', :'c38', :'c38'))
  = 'P0001 El calibre 38/42 está dos veces.', 'un calibre no va dos veces');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_calidad_acopio(jsonb_build_object('boleta_id', %L, 'valores', '{"humedad":7,"dano_mayor":1}'::jsonb,
  'calibres', jsonb_build_array(jsonb_build_object('clase_id', %L, 'pct', 100))))$$, :'b1', :'cs1'))
  like 'P0001 Elija un calibre del producto%', 'solo calibres del producto de la boleta');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_calidad_acopio(jsonb_build_object('boleta_id', %L, 'valores', '{"humedad":7,"dano_mayor":1}'::jsonb,
  'calibres', jsonb_build_array(jsonb_build_object('clase_id', %L, 'pct', 101))))$$, :'b1', :'c38'))
  = 'P0001 Calibre 38/42: el porcentaje va de 0 a 100 %.', 'cada calibre de 0 a 100 %');
-- Suma 99,6 % (dentro de ± 0,5) con redondeo a 0,01: 30,004 → 30,00.
select public.registrar_calidad_acopio(jsonb_build_object('id', :'an1', 'boleta_id', :'b1', 'valores', :'muestra'::jsonb,
  'calibres', jsonb_build_array(jsonb_build_object('clase_id', :'c38', 'pct', '59.6'), jsonb_build_object('clase_id', :'c40', 'pct', '30.004'),
    jsonb_build_object('clase_id', :'c50', 'pct', 10)), 'observaciones', ' Muestra de 500 g ')) \g /dev/null
select public.registrar_calidad_acopio(jsonb_build_object('id', :'an1', 'boleta_id', :'b1', 'valores', '{}'::jsonb)) as an1b \gset
reset role;
select pg_temp.verificar((:'an1b'::jsonb ->> 'repetido')::boolean and (select count(*) from public.analisis_calidad_acopio where boleta_id = :'b1') = 1,
  'el mismo análisis enviado dos veces no se duplica');
select pg_temp.verificar((select string_agg(rubro || '=' || valor, ',' order by orden) from public.valores_calidad_acopio where analisis_id = :'an1')
  = 'humedad=7.500,impurezas=1.235,impurezas_criticas=0.000,dano_mayor=9.000,dano_menor=2.000', 'valores redondeados en la base (1,2345 → 1,235)');
select pg_temp.verificar((select string_agg(codigo || '=' || pct, ',' order by orden) from public.calibres_calidad_acopio where analisis_id = :'an1')
  = '38/42=59.60,40/50=30.00,50/60=10.00', 'distribución por calibre en % (30,004 → 30,00)');
select pg_temp.verificar((select registrado_por = :'alm' and observaciones = 'Muestra de 500 g' and microlote_id is null and reemplazado_en is null
  from public.analisis_calidad_acopio where id = :'an1'), 'con quién y cuándo; análisis de la boleta');

-- Un análisis nuevo reemplaza al vigente (el anterior queda guardado).
select pg_temp.como(:'pro');
set role authenticated;
select public.registrar_calidad_acopio(jsonb_build_object('boleta_id', :'b1', 'valores', '{"humedad":8,"dano_mayor":7.25}'::jsonb,
  'calibres', jsonb_build_array(jsonb_build_object('clase_id', :'c38', 'pct', 100)))) ->> 'id' as an2 \gset
reset role;
select pg_temp.verificar((select reemplazado_en is not null and reemplazado_por = :'an2' from public.analisis_calidad_acopio where id = :'an1')
  and (select count(*) from public.analisis_calidad_acopio where boleta_id = :'b1' and reemplazado_en is null and microlote_id is null) = 1,
  'el análisis nuevo reemplaza al anterior, que se conserva; uno vigente por boleta');

-- Quién registra la calidad.
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_calidad_acopio(jsonb_build_object('boleta_id', %L, 'valores', '{"humedad":7}'::jsonb))$$, :'b1'))
  like '42501 La calidad del acopio la registran%', 'gerencia no registra la calidad (la registra recepción)');
reset role;
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_calidad_acopio(jsonb_build_object('boleta_id', %L, 'valores', '{"humedad":7}'::jsonb))$$, :'b1'))
  like '42501 La calidad del acopio la registran%', 'logística no registra la calidad');
reset role;

-- 7 · Microlotes: la boleta 2001 se divide en dos (uno por kg, el otro con lo que queda).
select gen_random_uuid() as u1 \gset
select gen_random_uuid() as u2 \gset
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.crear_microlotes_acopio(jsonb_build_object('boleta_id', %L, 'partes', '[{"kg":"100"}]'::jsonb))$$, :'b1'))
  = 'P0001 Microlote 1: elija el calibre.', 'con calibres en el catálogo, cada microlote lleva su calibre');
select pg_temp.verificar(pg_temp.error_de(format($$select public.crear_microlotes_acopio(jsonb_build_object('boleta_id', %L, 'partes',
  jsonb_build_array(jsonb_build_object('clase_id', %L), jsonb_build_object('clase_id', %L))))$$, :'b1', :'c38', :'c40'))
  like '%Solo un microlote puede ir sin kg%', 'solo uno va sin kg');
select pg_temp.verificar(pg_temp.error_de(format($$select public.crear_microlotes_acopio(jsonb_build_object('boleta_id', %L, 'partes',
  jsonb_build_array(jsonb_build_object('kg', '600', 'clase_id', %L), jsonb_build_object('kg', '397.01', 'clase_id', %L))))$$, :'b1', :'c38', :'c40'))
  = 'P0001 Los microlotes suman más que lo que queda de la boleta: quedan 997 kg de 997 kg de neto.', 'la suma no pasa el neto de la boleta');
select pg_temp.verificar(pg_temp.error_de(format($$select public.crear_microlotes_acopio(jsonb_build_object('boleta_id', %L, 'partes',
  jsonb_build_array(jsonb_build_object('kg', '100', 'clase_id', %L, 'destino_id', %L))))$$, :'b1', :'c38', :'dc'))
  like '%el destino no existe o está inactivo%', 'solo destinos activos');
select pg_temp.verificar(pg_temp.error_de(format($$select public.crear_microlotes_acopio(jsonb_build_object('boleta_id', %L, 'partes',
  jsonb_build_array(jsonb_build_object('kg', '100', 'clase_id', %L))))$$, :'b1', :'cs1'))
  like '%elija un calibre del producto%', 'el calibre es del producto de la boleta');
select public.crear_microlotes_acopio(jsonb_build_object('boleta_id', :'b1', 'partes', jsonb_build_array(
  jsonb_build_object('id', :'u1', 'kg', '400.555', 'clase_id', :'c38', 'ubicacion', ' Almacén  1 '),
  jsonb_build_object('id', :'u2', 'kg', '', 'clase_id', :'c40', 'destino_id', :'da')))) as m1 \gset
select public.crear_microlotes_acopio(jsonb_build_object('boleta_id', :'b1', 'partes', jsonb_build_array(
  jsonb_build_object('id', :'u1', 'kg', '400.555', 'clase_id', :'c38'), jsonb_build_object('id', :'u2', 'clase_id', :'c40')))) as m1b \gset
reset role;
select pg_temp.verificar((select string_agg(x ->> 'codigo' || ':' || (x ->> 'kg') || ':' || (x ->> 'estado'), ',') from jsonb_array_elements(:'m1'::jsonb -> 'microlotes') x)
  = 'ML-002001-1:400.56:pendiente_laboratorio,ML-002001-2:596.44:pendiente_laboratorio',
  'códigos ML-002001-1 y -2; 400,555 → 400,56 kg (redondeo en la base) y el otro lleva lo que queda (596,44); esperan laboratorio');
select pg_temp.verificar((:'m1b'::jsonb ->> 'repetido')::boolean and jsonb_array_length(:'m1b'::jsonb -> 'microlotes') = 2
  and (select count(*) from public.microlotes_acopio where boleta_id = :'b1') = 2, 'enviado dos veces: devuelve los mismos y no crea otros');
select pg_temp.verificar((select proveedor_id = :'maria' and clase_id = :'c38' and ubicacion = 'Almacén 1' and requiere_laboratorio and creado_por = :'alm'
  and destino_id is null from public.microlotes_acopio where id = :'u1'), 'el microlote conserva productor, calibre, ubicación y quién lo armó');
select pg_temp.verificar((select count(*) from public.microlotes_acopio_eventos where microlote_id in (:'u1', :'u2') and evento = 'creado') = 2,
  'cada microlote empieza su historia');
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.crear_microlotes_acopio(jsonb_build_object('boleta_id', %L, 'partes',
  jsonb_build_array(jsonb_build_object('clase_id', %L))))$$, :'b1', :'c38'))
  = 'P0001 La boleta ya está dividida en microlotes por todo su neto (997 kg).', 'una boleta dividida por todo su neto no admite más');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.crear_microlotes_acopio(jsonb_build_object('boleta_id', %L, 'partes',
  jsonb_build_array(jsonb_build_object('kg', 1, 'clase_id', %L))))$$, :'b2', :'c38'))
  like '42501 Los microlotes los arman%', 'gerencia no arma microlotes');
reset role;

-- Trazabilidad en los dos sentidos.
select pg_temp.verificar((select string_agg(m.codigo, ',' order by m.codigo) from public.microlotes_acopio m where m.proveedor_id = :'maria')
  = 'ML-002001-1,ML-002001-2', 'del productor a sus microlotes');
select pg_temp.verificar((select b.numero = 2001 and p.nombre = 'María Flores' from public.microlotes_acopio m
  join public.boletas_acopio b on b.id = m.boleta_id join public.proveedores p on p.id = m.proveedor_id where m.codigo = 'ML-002001-2'),
  'del microlote a su boleta y su productor');
select pg_temp.verificar(exists (select 1 from pg_indexes where tablename = 'microlotes_acopio' and indexname = 'microlotes_acopio_proveedor_idx'),
  'la consulta por productor usa un índice');

-- Calidad de un microlote (aparte de la de la boleta).
select pg_temp.como(:'alm');
set role authenticated;
select public.registrar_calidad_acopio(jsonb_build_object('microlote_id', :'u2', 'valores', '{"humedad":6.8,"dano_mayor":3}'::jsonb,
  'calibres', jsonb_build_array(jsonb_build_object('clase_id', :'c40', 'pct', 100)))) ->> 'id' as an3 \gset
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_calidad_acopio(jsonb_build_object('boleta_id', %L, 'microlote_id', %L, 'valores', '{"humedad":7}'::jsonb))$$, :'b2', :'u2'))
  = 'P0001 El microlote no es de esa boleta.', 'el microlote es de la boleta indicada');
reset role;
select pg_temp.verificar((select boleta_id = :'b1' and microlote_id = :'u2' from public.analisis_calidad_acopio where id = :'an3')
  and (select count(*) from public.analisis_calidad_acopio where boleta_id = :'b1' and reemplazado_en is null) = 2,
  'el análisis del microlote no reemplaza al de la boleta');

-- 8 · Aflatoxina.
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_aflatoxina_acopio(jsonb_build_object('microlote_id', %L, 'ppb', 4, 'metodo', 'HPLC'))$$, :'u1'))
  like 'P0001 Elija el destino del microlote%', 'sin destino no se sabe el límite');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_aflatoxina_acopio(jsonb_build_object('microlote_id', %L, 'ppb', 4, 'destino_id', %L))$$, :'u1', :'da'))
  like '%método del análisis%', 'el método es obligatorio');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_aflatoxina_acopio(jsonb_build_object('microlote_id', %L, 'ppb', 4, 'metodo', 'HPLC', 'destino_id', %L,
  'fecha', (now() at time zone 'America/La_Paz')::date + 1))$$, :'u1', :'da'))
  like '%no puede ser posterior a hoy%', 'el resultado no tiene fecha futura');
-- Dentro del límite (4,5 ≤ 10): liberado.
select public.registrar_aflatoxina_acopio(jsonb_build_object('microlote_id', :'u1', 'ppb', '4.5', 'metodo', ' HPLC ', 'laboratorio', 'Laboratorio 433',
  'certificado', 'C-0001', 'destino_id', :'da')) as r1 \gset
-- Fuera del límite (12,3 > 10): retenido.
select public.registrar_aflatoxina_acopio(jsonb_build_object('microlote_id', :'u2', 'ppb', 12.3, 'metodo', 'Tira rápida')) as r2 \gset
reset role;
select pg_temp.verificar(:'r1'::jsonb = '{"estado":"liberado","dictamen":"dentro_limite","limite_ppb":10.00}'::jsonb
  and (select estado = 'liberado' and aflatoxina_ppb = 4.5 and aflatoxina_limite_ppb = 10 and aflatoxina_metodo = 'HPLC' and aflatoxina_certificado = 'C-0001'
       and destino_id = :'da' and aflatoxina_por = :'alm' from public.microlotes_acopio where id = :'u1'),
  'resultado dentro del límite del destino: liberado, con método, laboratorio, certificado y quién');
select pg_temp.verificar(:'r2'::jsonb ->> 'estado' = 'retenido' and :'r2'::jsonb ->> 'dictamen' = 'fuera_limite',
  'resultado sobre el límite: retenido, fuera de límite');

-- Un retenido sigue retenido aunque llegue otro resultado: solo gerencia lo saca.
select pg_temp.como(:'pro');
set role authenticated;
select public.registrar_aflatoxina_acopio(jsonb_build_object('microlote_id', :'u2', 'ppb', 3, 'metodo', 'HPLC')) ->> 'estado' as r3 \gset
reset role;
select pg_temp.verificar(:'r3' = 'retenido' and (select aflatoxina_dictamen = 'dentro_limite' from public.microlotes_acopio where id = :'u2'),
  'un nuevo resultado no libera a un retenido (queda el dictamen nuevo para gerencia)');

-- Decisión de gerencia.
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.decidir_microlote_acopio(%L, 'liberar', 'Resultado nuevo dentro del límite')$$, :'u2'))
  like '42501 Solo gerencia o el administrador deciden%', 'almacén no decide sobre un retenido');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.decidir_microlote_acopio(%L, 'liberar', 'ok')$$, :'u2'))
  like '%motivo de la decisión%', 'la decisión pide motivo');
select pg_temp.verificar(pg_temp.error_de(format($$select public.decidir_microlote_acopio(%L, 'liberar', 'Ya está liberado')$$, :'u1'))
  = 'P0001 Solo se libera un microlote retenido (con su resultado de laboratorio).', 'solo se libera un retenido');
select pg_temp.verificar(pg_temp.error_de(format($$select public.decidir_microlote_acopio(%L, 'cambiar_destino', 'Mismo destino', %L)$$, :'u2', :'da'))
  = 'P0001 El microlote ya tiene ese destino.', 'cambiar de destino a otro distinto');
select public.decidir_microlote_acopio(:'u2', 'cambiar_destino', 'Se destina al mercado con límite mayor', :'db') ->> 'estado' as r4 \gset
reset role;
select pg_temp.verificar(:'r4' = 'liberado' and (select destino_id = :'db' and aflatoxina_limite_ppb = 20 and decision_por = :'ger'
  and decision_motivo = 'Se destina al mercado con límite mayor' from public.microlotes_acopio where id = :'u2'),
  'gerencia cambia el destino: dentro del límite nuevo queda liberado, con motivo y usuario');

-- Retener a la espera de laboratorio y rechazar.
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.retener_microlote_acopio(%L, 'mal')$$, :'u1')) like '%motivo de la retención%', 'retener pide motivo');
select public.retener_microlote_acopio(:'u1', 'Sacos mojados al revisar la pila') \g /dev/null
select pg_temp.verificar(pg_temp.error_de(format($$select public.retener_microlote_acopio(%L, 'Otra retención')$$, :'u1'))
  like '%Solo se retiene un microlote liberado (este está pendiente laboratorio)%', 'no se retiene dos veces');
reset role;
select pg_temp.verificar((select estado = 'pendiente_laboratorio' and requiere_laboratorio and aflatoxina_ppb is null from public.microlotes_acopio where id = :'u1')
  and (select detalle ->> 'ppb_anterior' = '4.50' and motivo = 'Sacos mojados al revisar la pila' and usuario = :'alm'
       from public.microlotes_acopio_eventos where microlote_id = :'u1' and evento = 'retenido'),
  'retenido: vuelve a esperar laboratorio; el resultado anterior queda en la historia');
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.decidir_microlote_acopio(%L, 'liberar', 'Liberar sin resultado')$$, :'u1'))
  like 'P0001 Solo se libera un microlote retenido%', 'pendiente de laboratorio: no se libera sin resultado');
select public.decidir_microlote_acopio(:'u1', 'rechazar', 'Sacos mojados, no se compra') \g /dev/null
reset role;
select pg_temp.verificar((select estado = 'rechazado' and decision_por = :'ger' from public.microlotes_acopio where id = :'u1'), 'gerencia rechaza un microlote pendiente');
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_aflatoxina_acopio(jsonb_build_object('microlote_id', %L, 'ppb', 1, 'metodo', 'HPLC', 'destino_id', %L))$$, :'u1', :'da'))
  = 'P0001 El microlote está rechazado: no se registra su resultado.', 'un rechazado no recibe resultados');
reset role;
select pg_temp.verificar(pg_temp.error_de(format($$update public.microlotes_acopio set estado = 'retenido', aflatoxina_ppb = null, aflatoxina_dictamen = null,
  aflatoxina_limite_ppb = null where id = %L$$, :'u2')) like '23514 %microlotes_acopio_retenido%', 'la base no deja un retenido sin resultado');
select pg_temp.verificar((select string_agg(evento, ',' order by id) from public.microlotes_acopio_eventos where microlote_id = :'u2')
  = 'creado,laboratorio,laboratorio,destino', 'la historia del microlote guarda cada paso');

-- Aflatoxina no obligatoria: un microlote nuevo nace liberado. Un retenido fuera de límite lo libera gerencia con motivo.
select pg_temp.como(:'adm');
set role authenticated;
select public.guardar_configuracion_calidad_acopio('{"aflatoxina_obligatoria":false}') \g /dev/null
reset role;
select pg_temp.como(:'alm');
set role authenticated;
select public.crear_microlotes_acopio(jsonb_build_object('boleta_id', :'b2', 'partes', jsonb_build_array(
  jsonb_build_object('kg', '200', 'clase_id', :'c50', 'destino_id', :'da'), jsonb_build_object('kg', '100.5', 'clase_id', :'c50')))) as m2 \gset
reset role;
select (:'m2'::jsonb -> 'microlotes' -> 0 ->> 'id') as u3 \gset
select (:'m2'::jsonb -> 'microlotes' -> 1 ->> 'id') as u4 \gset
select pg_temp.verificar((select estado = 'liberado' and not requiere_laboratorio and proveedor_id = :'rosa' and codigo = 'ML-002002-1' from public.microlotes_acopio where id = :'u3'),
  'aflatoxina no obligatoria: el microlote nace liberado');
select pg_temp.verificar((select sum(kg) = 300.5 from public.microlotes_acopio where boleta_id = :'b2'), 'parte de la boleta (300,5 de 498,5 kg) queda en microlotes');
select pg_temp.como(:'alm');
set role authenticated;
select public.registrar_aflatoxina_acopio(jsonb_build_object('microlote_id', :'u3', 'ppb', 15, 'metodo', 'HPLC')) \g /dev/null
reset role;
select pg_temp.verificar((select estado = 'retenido' from public.microlotes_acopio where id = :'u3'), 'también sin obligación: sobre el límite queda retenido');
select pg_temp.como(:'ger');
set role authenticated;
select public.decidir_microlote_acopio(:'u3', 'liberar', 'Se vende con análisis del cliente') \g /dev/null
reset role;
select pg_temp.verificar((select estado = 'liberado' and aflatoxina_dictamen = 'fuera_limite' and decision_motivo = 'Se vende con análisis del cliente'
  from public.microlotes_acopio where id = :'u3'), 'gerencia libera un retenido: queda liberado con el dictamen y el motivo');

-- 9 · Anulaciones.
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.anular_boleta_acopio(%L, 'Boleta mal registrada')$$, :'b2'))
  = 'P0001 La boleta tiene microlotes sin anular: anúlelos primero (Acopio → Microlotes).', 'no se anula una boleta con microlotes');
reset role;
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.anular_microlote_acopio(%L, 'Error de kg')$$, :'u4')) like '42501 Solo gerencia o el administrador anulan%',
  'almacén no anula microlotes');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select public.anular_microlote_acopio(:'u4', 'Kg mal escritos, se rehace') \g /dev/null
select pg_temp.verificar(pg_temp.error_de(format($$select public.anular_microlote_acopio(%L, 'Otra vez')$$, :'u4')) = 'P0001 El microlote ya está anulado.', 'no se anula dos veces');
reset role;
select pg_temp.verificar((select estado = 'anulado' and anulado_por = :'ger' and codigo = 'ML-002002-2' from public.microlotes_acopio where id = :'u4'),
  'el microlote anulado conserva su código, con quién y por qué');
select pg_temp.como(:'alm');
set role authenticated;
select (public.crear_microlotes_acopio(jsonb_build_object('boleta_id', :'b2', 'partes', jsonb_build_array(jsonb_build_object('clase_id', :'c50'))))
  -> 'microlotes' -> 0) as m3 \gset
reset role;
select pg_temp.verificar(:'m3'::jsonb ->> 'codigo' = 'ML-002002-3' and (:'m3'::jsonb ->> 'kg')::numeric = 298.5,
  'los kg del anulado vuelven a quedar libres; el código no se reutiliza');

-- 10 · Lectura por perfil.
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar((select count(*) from public.microlotes_acopio) = 5 and (select count(*) from public.analisis_calidad_acopio) = 3
  and (select count(*) from public.valores_calidad_acopio) > 0 and (select count(*) from public.calibres_calidad_acopio) > 0
  and (select count(*) from public.microlotes_acopio_eventos) > 0 and (select count(*) from public.acopio_destinos) = 3, 'almacén ve calidad, microlotes, historia y destinos');
reset role;
select pg_temp.como(:'pro');
set role authenticated;
select pg_temp.verificar((select count(*) from public.microlotes_acopio) = 5, 'producción ve los microlotes');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar((select count(*) from public.microlotes_acopio) = 5 and (select count(*) from public.analisis_calidad_acopio) = 3, 'gerencia ve los microlotes y la calidad');
reset role;
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar((select count(*) from public.microlotes_acopio) = 0 and (select count(*) from public.analisis_calidad_acopio) = 0
  and (select count(*) from public.acopio_destinos) = 0 and (select count(*) from public.microlotes_acopio_eventos) = 0, 'logística no ve la calidad ni los microlotes');
select pg_temp.verificar(pg_temp.error_de(format($$select public.crear_microlotes_acopio(jsonb_build_object('boleta_id', %L, 'partes', '[{}]'::jsonb))$$, :'b2'))
  like '42501%', 'logística no arma microlotes');
reset role;
select pg_temp.como(:'com');
set role authenticated;
select pg_temp.verificar((select count(*) from public.microlotes_acopio) = 0 and (select count(*) from public.valores_calidad_acopio) = 0
  and (select count(*) from public.calibres_calidad_acopio) = 0, 'comercial no ve la calidad ni los microlotes');
select pg_temp.verificar(pg_temp.error_de(format($$select public.decidir_microlote_acopio(%L, 'rechazar', 'Prueba comercial')$$, :'u2')) like '42501%', 'comercial no decide');
reset role;
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar((select count(*) from public.microlotes_acopio) = 0 and (select count(*) from public.analisis_calidad_acopio) = 0, 'tesorería no ve la calidad ni los microlotes');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_aflatoxina_acopio(jsonb_build_object('microlote_id', %L, 'ppb', 1, 'metodo', 'HPLC'))$$, :'u2'))
  like '42501%', 'tesorería no registra aflatoxina');
reset role;

-- 11 · Apagado otra vez: todo inerte y los datos se conservan.
select pg_temp.como(:'adm');
set role authenticated;
select public.cambiar_modulo('acopio', false) \g /dev/null
reset role;
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar((select count(*) from public.microlotes_acopio) = 0 and (select count(*) from public.analisis_calidad_acopio) = 0, 'apagado: no se ven microlotes ni análisis');
select pg_temp.verificar(pg_temp.error_de(format($$select public.crear_microlotes_acopio(jsonb_build_object('boleta_id', %L, 'partes', '[{}]'::jsonb))$$, :'b2'))
  like '42501 El acopio no está activo%', 'apagado: no se arman microlotes');
reset role;
select pg_temp.verificar((select count(*) from public.microlotes_acopio) = 5 and (select count(*) from public.analisis_calidad_acopio) = 3, 'apagado: los datos se conservan');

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
  {"rubro":"dano_mayor","nombre":"Daño mayor","minimo":0,"maximo":100,"obligatorio":true,"tope_alerta":8,"maximo_aceptar":20},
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
select pg_temp.verificar((select tope_alerta = 8 and maximo_aceptar = 20 from public.acopio_rubros(:'mani') where rubro = 'dano_mayor')
  and (select tope_alerta is null and maximo_aceptar is null from public.acopio_rubros(:'mani') where rubro = 'dano_menor'),
  'con su tope de alerta y su máximo para aceptar del catálogo');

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
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_configuracion_calidad_acopio('{"calibres_tolerancia_pct":"0.5"}')$$)
  = 'P0001 Escriba el motivo del cambio (queda en la historia).', 'todo cambio de la configuración pide motivo');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_configuracion_calidad_acopio('{"calibres_tolerancia_pct":"0.5","motivo":"ok"}')$$)
  like '%motivo del cambio (al menos 5 letras)%', 'el motivo tiene al menos 5 letras');
select public.guardar_configuracion_calidad_acopio('{"calibres_tolerancia_pct":"0.5","motivo":"Balanza de muestras de 0,1 g"}') \g /dev/null
select pg_temp.verificar(not public.guardar_configuracion_calidad_acopio('{"calibres_tolerancia_pct":"0.50"}'), 'sin cambios no pide motivo ni deja historia');
reset role;
select pg_temp.verificar((select calibres_tolerancia_pct = 0.5 and aflatoxina_obligatoria and actualizado_por = :'adm' from public.acopio_configuracion),
  'configuración de calidad guardada (la aflatoxina sigue obligatoria: solo cambia lo que llega)');
select pg_temp.verificar((select count(*) = 1 and bool_and(antes ->> 'calibres_tolerancia_pct' = '0.00' and despues ->> 'calibres_tolerancia_pct' = '0.50'
  and motivo = 'Balanza de muestras de 0,1 g' and usuario = :'adm') from public.acopio_calidad_cambios where tipo = 'configuracion'),
  'el cambio queda en la historia: antes, después, motivo y quién');

-- 4 · Destinos y límites de aflatoxina (valores de prueba).
select pg_temp.como(:'adm');
set role authenticated;
select public.guardar_destino_aflatoxina(null, '{"nombre":"Destino A 433","limite_ppb":"10","accion":"retener"}') as da \gset
select public.guardar_destino_aflatoxina(null, '{"nombre":"Destino B 433","limite_ppb":20,"accion":"precio_distinto"}') as db \gset
select public.guardar_destino_aflatoxina(null, '{"nombre":"Destino C 433","limite_ppb":5,"accion":"rechazar","activo":false}') as dc \gset
select public.guardar_destino_aflatoxina(null, '{"nombre":"Destino D 433","limite_ppb":15,"limite_b1_ppb":"2","accion":"rechazar"}') as dd \gset
select public.guardar_destino_aflatoxina(null, '{"nombre":"Destino E 433","limite_ppb":30,"accion":"otro_destino","motivo":"Mercado local"}') as de \gset
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_destino_aflatoxina(null, '{"nombre":"Destino F","limite_ppb":4,"limite_b1_ppb":5,"accion":"retener"}')$$)
  like '%límite de B1 va de más de 0 hasta el límite de aflatoxinas totales (4 ppb)%', 'el límite de B1 no pasa el total');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_destino_aflatoxina(null, '{"nombre":" destino a 433 ","limite_ppb":4,"accion":"retener"}')$$)
  = 'P0001 Ya hay un destino «destino a 433».', 'no se repite un destino');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_destino_aflatoxina(null, '{"nombre":"Destino D","limite_ppb":0,"accion":"retener"}')$$)
  like '%de más de 0 a 1.000 ppb%', 'el límite es mayor que 0');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_destino_aflatoxina(null, '{"nombre":"Destino D","limite_ppb":4,"accion":"quemar"}')$$)
  like '%retener, rechazar, otro destino o precio distinto%', 'la acción es una de las previstas');
reset role;
select pg_temp.verificar((select limite_ppb = 10 and accion = 'retener' and activo and actualizado_por = :'adm' from public.acopio_destinos where id = :'da')
  and (select not activo from public.acopio_destinos where id = :'dc') and (select limite_b1_ppb = 2 from public.acopio_destinos where id = :'dd'),
  'destinos con su límite, su límite de B1 y su acción');
select pg_temp.verificar((select count(*) from public.acopio_calidad_cambios where tipo = 'destino') = 5
  and (select motivo = 'Mercado local' and antes is null and despues ->> 'accion' = 'otro_destino' from public.acopio_calidad_cambios where referencia = :'de'),
  'cada destino guardado queda en la historia');
select pg_temp.verificar(public.acopio_dictamen(1.5, null, 15, 2) = 'dentro_limite' and public.acopio_dictamen(3, null, 15, 2) = 'fuera_limite'
  and public.acopio_dictamen(5, 1, 15, 2) = 'dentro_limite' and public.acopio_dictamen(5, 3, 15, 2) = 'fuera_limite'
  and public.acopio_dictamen(16, 1, 15, 2) = 'fuera_limite' and public.acopio_dictamen(15, null, 15, null) = 'dentro_limite',
  'dictamen: fuera si pasa el total o la B1; sin B1, el total se compara con el límite de B1');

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
select pg_temp.verificar((:'an1b'::jsonb ->> 'repetido')::boolean and not (:'an1b'::jsonb ->> 'fuera_aceptacion')::boolean
  and (select count(*) from public.analisis_calidad_acopio where boleta_id = :'b1') = 1,
  'el mismo análisis enviado dos veces no se duplica');
select pg_temp.verificar((select string_agg(rubro || '=' || valor, ',' order by orden) from public.valores_calidad_acopio where analisis_id = :'an1')
  = 'humedad=7.500,impurezas=1.235,impurezas_criticas=0.000,dano_mayor=9.000,dano_menor=2.000', 'valores redondeados en la base (1,2345 → 1,235)');
select pg_temp.verificar((select string_agg(codigo || '=' || pct, ',' order by orden) from public.calibres_calidad_acopio where analisis_id = :'an1')
  = '38/42=59.60,40/50=30.00,50/60=10.00', 'distribución por calibre en % (30,004 → 30,00)');
select pg_temp.verificar((select registrado_por = :'alm' and observaciones = 'Muestra de 500 g' and microlote_id is null and reemplazado_en is null
  and not fuera_aceptacion and rubros_fuera = '{}' from public.analisis_calidad_acopio where id = :'an1'),
  'con quién y cuándo; análisis de la boleta (daño mayor 9: sobre el tope de alerta 8, pero dentro del máximo para aceptar 20)');
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_calidad_acopio(jsonb_build_object('id', %L, 'boleta_id', %L, 'valores', '{}'::jsonb))$$, :'an1', :'b2'))
  = 'P0001 El identificador del análisis ya se usó en otra boleta o microlote. Recargue la página.', 'el reenvío del análisis solo vale en la misma boleta');
reset role;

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
  jsonb_build_array(jsonb_build_object('clase_id', %L, 'destino_id', %L, 'ubicacion', 'Pila 1'), jsonb_build_object('clase_id', %L))))$$, :'b1', :'c38', :'da', :'c40'))
  like '%Solo un microlote puede ir sin kg%', 'solo uno va sin kg');
select pg_temp.verificar(pg_temp.error_de(format($$select public.crear_microlotes_acopio(jsonb_build_object('boleta_id', %L, 'partes',
  jsonb_build_array(jsonb_build_object('kg', '600', 'clase_id', %L, 'destino_id', %L, 'ubicacion', 'Pila 1'),
    jsonb_build_object('kg', '397.01', 'clase_id', %L, 'destino_id', %L, 'ubicacion', 'Pila 2'))))$$, :'b1', :'c38', :'da', :'c40', :'da'))
  = 'P0001 Los microlotes suman más que lo que queda de la boleta: quedan 997 kg de 997 kg de neto.', 'la suma no pasa el neto de la boleta');
select pg_temp.verificar(pg_temp.error_de(format($$select public.crear_microlotes_acopio(jsonb_build_object('boleta_id', %L, 'partes',
  jsonb_build_array(jsonb_build_object('kg', '100', 'clase_id', %L, 'destino_id', %L))))$$, :'b1', :'c38', :'dc'))
  like '%el destino no existe o está inactivo%', 'solo destinos activos');
select pg_temp.verificar(pg_temp.error_de(format($$select public.crear_microlotes_acopio(jsonb_build_object('boleta_id', %L, 'partes',
  jsonb_build_array(jsonb_build_object('kg', '100', 'clase_id', %L))))$$, :'b1', :'cs1'))
  like '%elija un calibre del producto%', 'el calibre es del producto de la boleta');
select pg_temp.verificar(pg_temp.error_de(format($$select public.crear_microlotes_acopio(jsonb_build_object('boleta_id', %L, 'partes',
  jsonb_build_array(jsonb_build_object('kg', '100', 'clase_id', %L, 'ubicacion', 'Pila 1'))))$$, :'b1', :'c38'))
  = 'P0001 Microlote 1: elija el destino (su límite de aflatoxina decide si queda liberado).', 'con la aflatoxina obligatoria, el destino es obligatorio');
select pg_temp.verificar(pg_temp.error_de(format($$select public.crear_microlotes_acopio(jsonb_build_object('boleta_id', %L, 'partes',
  jsonb_build_array(jsonb_build_object('kg', '100', 'clase_id', %L, 'destino_id', %L))))$$, :'b1', :'c38', :'da'))
  = 'P0001 Microlote 1: escriba la ubicación (almacén o pila): queda pendiente de laboratorio.', 'lo que espera laboratorio lleva ubicación');
select public.crear_microlotes_acopio(jsonb_build_object('boleta_id', :'b1', 'partes', jsonb_build_array(
  jsonb_build_object('id', :'u1', 'kg', '400.555', 'clase_id', :'c38', 'ubicacion', ' Almacén  1 ', 'destino_id', :'da'),
  jsonb_build_object('id', :'u2', 'kg', '', 'clase_id', :'c40', 'destino_id', :'da', 'ubicacion', 'Pila 2')))) as m1 \gset
select public.crear_microlotes_acopio(jsonb_build_object('boleta_id', :'b1', 'partes', jsonb_build_array(
  jsonb_build_object('id', :'u1', 'kg', '400.555', 'clase_id', :'c38'), jsonb_build_object('id', :'u2', 'clase_id', :'c40')))) as m1b \gset
select pg_temp.verificar(pg_temp.error_de(format($$select public.crear_microlotes_acopio(jsonb_build_object('boleta_id', %L, 'partes',
  jsonb_build_array(jsonb_build_object('id', %L, 'kg', '1', 'clase_id', %L))))$$, :'b2', :'u1', :'c38'))
  = 'P0001 El identificador del microlote ya se usó en otra boleta. Recargue la página.', 'el reenvío solo vale en la misma boleta');
reset role;
select pg_temp.verificar((select string_agg(x ->> 'codigo' || ':' || (x ->> 'kg') || ':' || (x ->> 'estado'), ',') from jsonb_array_elements(:'m1'::jsonb -> 'microlotes') x)
  = 'ML-002001-1:400.56:pendiente_laboratorio,ML-002001-2:596.44:pendiente_laboratorio',
  'códigos ML-002001-1 y -2; 400,555 → 400,56 kg (redondeo en la base) y el otro lleva lo que queda (596,44); esperan laboratorio');
select pg_temp.verificar((:'m1b'::jsonb ->> 'repetido')::boolean and jsonb_array_length(:'m1b'::jsonb -> 'microlotes') = 2
  and (select count(*) from public.microlotes_acopio where boleta_id = :'b1') = 2, 'enviado dos veces: devuelve los mismos y no crea otros');
select pg_temp.verificar((select proveedor_id = :'maria' and clase_id = :'c38' and ubicacion = 'Almacén 1' and requiere_laboratorio and creado_por = :'alm'
  and destino_id = :'da' and muestra = 1 from public.microlotes_acopio where id = :'u1'), 'el microlote conserva productor, calibre, ubicación, destino y quién lo armó');
select pg_temp.verificar((select bool_and(not (detalle ->> 'sin_analisis')::boolean and not (detalle ->> 'fuera_aceptacion')::boolean)
  from public.microlotes_acopio_eventos where microlote_id in (:'u1', :'u2') and evento = 'creado'), 'nacen esperando el análisis (sin_analisis = false)');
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


-- 8 · Aflatoxina: cada resultado se compara con el destino DEL MICROLOTE (no se elige al registrar).
select gen_random_uuid() as ra1 \gset
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_aflatoxina_acopio(jsonb_build_object('microlote_id', %L, 'ppb', 4, 'metodo', 'HPLC', 'destino_id', %L))$$, :'u1', :'db'))
  = 'P0001 El destino no se cambia al registrar un resultado: lo cambian gerencia o el administrador, con motivo.',
  'almacén no cambia el destino al registrar el resultado');
select pg_temp.verificar(pg_temp.error_de(format($$select public.decidir_microlote_acopio(%L, 'cambiar_destino', 'Otro mercado con más límite', %L)$$, :'u1', :'db'))
  like '42501 Solo gerencia o el administrador deciden%', 'ni con una decisión: el destino lo cambian gerencia o el administrador');
reset role;
select pg_temp.verificar((select destino_id = :'da' and estado = 'pendiente_laboratorio' from public.microlotes_acopio where id = :'u1')
  and not exists (select 1 from public.resultados_aflatoxina_acopio where microlote_id = :'u1'), 'el microlote sigue con su destino y sin resultado');
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_aflatoxina_acopio(jsonb_build_object('microlote_id', %L, 'ppb', 4))$$, :'u1'))
  like '%método del análisis%', 'el método es obligatorio');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_aflatoxina_acopio(jsonb_build_object('microlote_id', %L, 'ppb', 4, 'metodo', 'HPLC',
  'fecha', (now() at time zone 'America/La_Paz')::date + 1))$$, :'u1'))
  like '%no puede ser posterior a hoy%', 'el resultado no tiene fecha futura');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_aflatoxina_acopio(jsonb_build_object('microlote_id', %L, 'ppb', 4, 'b1_ppb', 5, 'metodo', 'HPLC'))$$, :'u1'))
  = 'P0001 La aflatoxina B1 va de 0 hasta el total (4 ppb).', 'la B1 no pasa el total');
-- Dentro del límite (4,5 ≤ 10): liberado.
select public.registrar_aflatoxina_acopio(jsonb_build_object('id', :'ra1', 'microlote_id', :'u1', 'ppb', '4.5', 'b1_ppb', '1.2', 'metodo', ' HPLC ',
  'laboratorio', 'Laboratorio 433', 'codigo_muestra', 'M-433-1', 'certificado', 'C-0001')) as r1 \gset
select public.registrar_aflatoxina_acopio(jsonb_build_object('id', :'ra1', 'microlote_id', :'u1', 'ppb', '4.5', 'metodo', 'HPLC')) as r1b \gset
-- Fuera del límite (12,3 > 10): retenido.
select public.registrar_aflatoxina_acopio(jsonb_build_object('microlote_id', :'u2', 'ppb', 12.3, 'metodo', 'Tira rápida')) as r2 \gset
reset role;
select pg_temp.verificar(:'r1'::jsonb ->> 'estado' = 'liberado' and :'r1'::jsonb ->> 'dictamen' = 'dentro_limite' and (:'r1'::jsonb ->> 'cuenta')::boolean
  and (select estado = 'liberado' and aflatoxina_ppb = 4.5 and aflatoxina_b1_ppb = 1.2 and aflatoxina_limite_ppb = 10 and aflatoxina_resultado_id = :'ra1'
       and destino_id = :'da' from public.microlotes_acopio where id = :'u1'),
  'resultado dentro del límite del destino del microlote: liberado');
select pg_temp.verificar((select metodo = 'HPLC' and laboratorio = 'Laboratorio 433' and codigo_muestra = 'M-433-1' and certificado = 'C-0001'
  and registrado_por = :'alm' and muestra = 1 and cuenta and dictamen = 'dentro_limite' and limite_ppb = 10 and destino_id = :'da'
  from public.resultados_aflatoxina_acopio where id = :'ra1'), 'el resultado queda guardado: quién, cuándo, ppb, B1, método, muestra y certificado');
select pg_temp.verificar((:'r1b'::jsonb ->> 'repetido')::boolean and (select count(*) from public.resultados_aflatoxina_acopio where microlote_id = :'u1') = 1,
  'el mismo resultado enviado dos veces no se duplica');
select pg_temp.verificar(:'r2'::jsonb ->> 'estado' = 'retenido' and :'r2'::jsonb ->> 'dictamen' = 'fuera_limite',
  'resultado sobre el límite: retenido, fuera de límite');

-- Un resultado nuevo nunca mejora a un retenido: en el microlote manda el peor de la muestra.
select pg_temp.como(:'pro');
set role authenticated;
select public.registrar_aflatoxina_acopio(jsonb_build_object('microlote_id', :'u2', 'ppb', 3, 'metodo', 'HPLC')) as r3 \gset
reset role;
select pg_temp.verificar(:'r3'::jsonb ->> 'estado' = 'retenido' and not (:'r3'::jsonb ->> 'cuenta')::boolean
  and (select aflatoxina_ppb = 12.3 and aflatoxina_dictamen = 'fuera_limite' from public.microlotes_acopio where id = :'u2'),
  'un resultado más bajo queda guardado pero no mejora al retenido (sigue 12,3 ppb, fuera de límite)');
select pg_temp.como(:'pro');
set role authenticated;
select public.registrar_aflatoxina_acopio(jsonb_build_object('microlote_id', :'u2', 'ppb', 15, 'metodo', 'HPLC')) \g /dev/null
reset role;
select pg_temp.verificar((select aflatoxina_ppb = 15 from public.microlotes_acopio where id = :'u2')
  and (select count(*) from public.resultados_aflatoxina_acopio where microlote_id = :'u2') = 3,
  'uno peor sí pasa a mandar; los tres resultados quedan guardados');

-- Decisiones de gerencia.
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
select pg_temp.verificar(pg_temp.error_de(format($$select public.decidir_microlote_acopio(%L, 'liberar', 'Se vende igual al cliente')$$, :'u2'))
  like '42501 Un microlote fuera de límite lo libera solo el administrador%', 'destino «retener»: gerencia no libera un fuera de límite');
select pg_temp.verificar(pg_temp.error_de(format($$select public.decidir_microlote_acopio(%L, 'cambiar_destino', 'Mismo destino', %L)$$, :'u2', :'da'))
  = 'P0001 El microlote ya tiene ese destino.', 'cambiar de destino a otro distinto');
select pg_temp.verificar(pg_temp.error_de(format($$select public.decidir_microlote_acopio(%L, 'cambiar_destino', 'Destino inactivo', %L)$$, :'u2', :'dc'))
  = 'P0001 Elija un destino activo.', 'solo a un destino activo');
select public.decidir_microlote_acopio(:'u2', 'cambiar_destino', 'Se destina al mercado con límite mayor', :'db') ->> 'estado' as r4 \gset
reset role;
select pg_temp.verificar(:'r4' = 'liberado' and (select destino_id = :'db' and aflatoxina_limite_ppb = 20 and aflatoxina_ppb = 15 and aflatoxina_dictamen = 'dentro_limite'
  and decision_por = :'ger' and decision_motivo = 'Se destina al mercado con límite mayor' from public.microlotes_acopio where id = :'u2'),
  'gerencia cambia el destino: el peor resultado (15) dentro del límite nuevo (20) queda liberado, con motivo y usuario');

-- Retener a la espera de laboratorio (muestra nueva) y rechazar.
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.retener_microlote_acopio(%L, 'mal')$$, :'u1')) like '%motivo de la retención%', 'retener pide motivo');
select public.retener_microlote_acopio(:'u1', 'Sacos mojados al revisar la pila') \g /dev/null
select pg_temp.verificar(pg_temp.error_de(format($$select public.retener_microlote_acopio(%L, 'Otra retención')$$, :'u1'))
  like '%Solo se retiene un microlote liberado (este está pendiente laboratorio)%', 'no se retiene dos veces');
reset role;
select pg_temp.verificar((select estado = 'pendiente_laboratorio' and requiere_laboratorio and aflatoxina_ppb is null and aflatoxina_resultado_id is null and muestra = 2
       from public.microlotes_acopio where id = :'u1')
  and (select detalle ->> 'ppb_anterior' = '4.50' and motivo = 'Sacos mojados al revisar la pila' and usuario = :'alm'
       from public.microlotes_acopio_eventos where microlote_id = :'u1' and evento = 'retenido')
  and exists (select 1 from public.resultados_aflatoxina_acopio where id = :'ra1'),
  'retenido: vuelve a esperar laboratorio con una muestra nueva; el resultado anterior queda guardado');
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.decidir_microlote_acopio(%L, 'liberar', 'Liberar sin resultado')$$, :'u1'))
  like 'P0001 Solo se libera un microlote retenido%', 'pendiente de laboratorio: no se libera sin resultado');
select pg_temp.verificar(pg_temp.error_de(format($$select public.anular_microlote_acopio(%L, 'Se rehace el microlote')$$, :'u1'))
  = 'P0001 El microlote tiene resultados de laboratorio: no se anula (gerencia lo rechaza o decide).', 'con resultados no se anula');
select public.decidir_microlote_acopio(:'u1', 'rechazar', 'Sacos mojados, no se compra') \g /dev/null
reset role;
select pg_temp.verificar((select estado = 'rechazado' and decision_por = :'ger' from public.microlotes_acopio where id = :'u1'), 'gerencia rechaza un microlote pendiente');
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_aflatoxina_acopio(jsonb_build_object('microlote_id', %L, 'ppb', 1, 'metodo', 'HPLC'))$$, :'u1'))
  = 'P0001 El microlote está rechazado: no se registra su resultado.', 'un rechazado no recibe resultados');
reset role;
select pg_temp.verificar(pg_temp.error_de(format($$update public.microlotes_acopio set estado = 'retenido', aflatoxina_ppb = null, aflatoxina_b1_ppb = null,
  aflatoxina_dictamen = null, aflatoxina_limite_ppb = null, aflatoxina_resultado_id = null where id = %L$$, :'u2'))
  like '23514 %microlotes_acopio_retenido%', 'la base no deja un retenido sin resultado');
select pg_temp.verificar((select string_agg(evento, ',' order by id) from public.microlotes_acopio_eventos where microlote_id = :'u2')
  = 'creado,laboratorio,laboratorio,laboratorio,destino', 'la historia del microlote guarda cada paso');

-- 9 · Aflatoxina no obligatoria: solo el administrador, con motivo, y queda en la historia.
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_configuracion_calidad_acopio('{"aflatoxina_obligatoria":false,"motivo":"El cliente analiza"}')$$)
  like '42501 Solo el administrador%', 'gerencia no apaga la aflatoxina obligatoria');
reset role;
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_configuracion_calidad_acopio('{"aflatoxina_obligatoria":false}')$$)
  = 'P0001 Escriba el motivo para dejar el análisis de aflatoxina sin obligación (queda en la historia).', 'apagarla pide motivo');
select public.guardar_configuracion_calidad_acopio('{"aflatoxina_obligatoria":false,"motivo":"El cliente hace su propio análisis"}') \g /dev/null
reset role;
select pg_temp.verificar((select not aflatoxina_obligatoria from public.acopio_configuracion)
  and (select (antes ->> 'aflatoxina_obligatoria')::boolean and not (despues ->> 'aflatoxina_obligatoria')::boolean and usuario = :'adm'
       from public.acopio_calidad_cambios where tipo = 'configuracion' and motivo = 'El cliente hace su propio análisis'),
  'el administrador la apaga con motivo: queda en la historia');
select pg_temp.como(:'alm');
set role authenticated;
select public.crear_microlotes_acopio(jsonb_build_object('boleta_id', :'b2', 'partes', jsonb_build_array(
  jsonb_build_object('kg', '200', 'clase_id', :'c50', 'destino_id', :'da'), jsonb_build_object('kg', '100.5', 'clase_id', :'c50')))) as m2 \gset
reset role;
select (:'m2'::jsonb -> 'microlotes' -> 0 ->> 'id') as u3 \gset
select (:'m2'::jsonb -> 'microlotes' -> 1 ->> 'id') as u4 \gset
select pg_temp.verificar((select estado = 'liberado' and not requiere_laboratorio and proveedor_id = :'rosa' and codigo = 'ML-002002-1' from public.microlotes_acopio where id = :'u3')
  and (select destino_id is null and ubicacion is null from public.microlotes_acopio where id = :'u4'),
  'aflatoxina no obligatoria: nacen liberados (destino y ubicación opcionales)');
select pg_temp.verificar((select bool_and((detalle ->> 'sin_analisis')::boolean) and count(*) = 2 from public.microlotes_acopio_eventos
  where microlote_id in (:'u3', :'u4') and evento = 'creado'), 'su historia dice que nacieron sin análisis de aflatoxina');
select pg_temp.verificar((select sum(kg) = 300.5 from public.microlotes_acopio where boleta_id = :'b2'), 'parte de la boleta (300,5 de 498,5 kg) queda en microlotes');
-- Un resultado sobre el límite retiene también a uno que nació liberado (y pide dónde está).
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_aflatoxina_acopio(jsonb_build_object('microlote_id', %L, 'ppb', 15, 'metodo', 'HPLC'))$$, :'u3'))
  = 'P0001 Escriba la ubicación (almacén o pila) del microlote: queda retenido.', 'lo que queda retenido necesita ubicación');
select public.registrar_aflatoxina_acopio(jsonb_build_object('microlote_id', :'u3', 'ppb', 15, 'metodo', 'HPLC', 'ubicacion', 'Pila 3')) \g /dev/null
reset role;
select pg_temp.verificar((select estado = 'retenido' and ubicacion = 'Pila 3' from public.microlotes_acopio where id = :'u3'), 'también sin obligación: sobre el límite queda retenido');
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.decidir_microlote_acopio(%L, 'liberar', 'Se vende con análisis del cliente')$$, :'u3'))
  like '42501 Un microlote fuera de límite lo libera solo el administrador%', 'gerencia no libera un fuera de límite');
reset role;
select pg_temp.como(:'adm');
set role authenticated;
select public.decidir_microlote_acopio(:'u3', 'liberar', 'Se vende con análisis del cliente') \g /dev/null
reset role;
select pg_temp.verificar((select estado = 'liberado' and aflatoxina_dictamen = 'fuera_limite' and decision_motivo = 'Se vende con análisis del cliente' and decision_por = :'adm'
  from public.microlotes_acopio where id = :'u3'), 'destino «retener»: el administrador lo libera con motivo, con el dictamen a la vista');

-- Calidad fuera de aceptación (daño mayor 25 > máximo para aceptar 20).
select pg_temp.como(:'alm');
set role authenticated;
select public.registrar_calidad_acopio(jsonb_build_object('boleta_id', :'b2', 'valores', '{"humedad":7,"dano_mayor":25}'::jsonb,
  'calibres', jsonb_build_array(jsonb_build_object('clase_id', :'c50', 'pct', 100)))) as an4 \gset
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_calidad_acopio(jsonb_build_object('boleta_id', %L, 'valores', '{"humedad":7,"dano_mayor":5}'::jsonb,
  'calibres', jsonb_build_array(jsonb_build_object('clase_id', %L, 'pct', 100))))$$, :'b2', :'c50'))
  = '42501 Ya hay un microlote liberado con esta calidad: la corrigen solo gerencia o el administrador.', 'almacén no corrige la calidad de un liberado');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select public.registrar_calidad_acopio(jsonb_build_object('boleta_id', :'b2', 'valores', '{"humedad":7,"dano_mayor":22}'::jsonb,
  'calibres', jsonb_build_array(jsonb_build_object('clase_id', :'c50', 'pct', 100)))) ->> 'id' as an5 \gset
reset role;
select pg_temp.verificar((:'an4'::jsonb ->> 'fuera_aceptacion')::boolean
  and (select fuera_aceptacion and rubros_fuera = '{dano_mayor}' and reemplazado_por = :'an5' from public.analisis_calidad_acopio where id = (:'an4'::jsonb ->> 'id')::uuid)
  and (select fuera_aceptacion and registrado_por = :'ger' from public.analisis_calidad_acopio where id = :'an5'),
  'sobre el máximo para aceptar el análisis queda fuera de aceptación; gerencia sí corrige la calidad');
-- Con la calidad fuera de aceptación, un microlote nuevo espera laboratorio aunque la aflatoxina no sea obligatoria.
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.crear_microlotes_acopio(jsonb_build_object('boleta_id', %L, 'partes',
  jsonb_build_array(jsonb_build_object('kg', '50', 'clase_id', %L, 'ubicacion', 'Pila 5'))))$$, :'b2', :'c50'))
  = 'P0001 Microlote 1: elija el destino (su límite de aflatoxina decide si queda liberado).', 'fuera de aceptación: el destino es obligatorio');
select public.crear_microlotes_acopio(jsonb_build_object('boleta_id', :'b2', 'partes', jsonb_build_array(
  jsonb_build_object('kg', '50', 'clase_id', :'c50', 'destino_id', :'da', 'ubicacion', 'Pila 5')))) as m3 \gset
reset role;
select (:'m3'::jsonb -> 'microlotes' -> 0 ->> 'id') as u5 \gset
select pg_temp.verificar((:'m3'::jsonb ->> 'fuera_aceptacion')::boolean
  and (select estado = 'pendiente_laboratorio' and requiere_laboratorio from public.microlotes_acopio where id = :'u5')
  and (select not (detalle ->> 'sin_analisis')::boolean and (detalle ->> 'fuera_aceptacion')::boolean and detalle -> 'rubros_fuera' = '["dano_mayor"]'
       from public.microlotes_acopio_eventos where microlote_id = :'u5' and evento = 'creado'),
  'fuera de aceptación: nace pendiente de laboratorio aunque la aflatoxina no sea obligatoria');

-- 10 · Destino asignado por gerencia, límite de B1, remuestreo y lo que manda el destino fuera de límite (u4).
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_aflatoxina_acopio(jsonb_build_object('microlote_id', %L, 'ppb', 5, 'metodo', 'HPLC'))$$, :'u4'))
  like 'P0001 El microlote no tiene destino: gerencia o el administrador se lo asignan%', 'sin destino no hay límite: lo asigna gerencia');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select public.decidir_microlote_acopio(:'u4', 'cambiar_destino', 'Mercado con límite de B1', :'dd') ->> 'estado' as r5 \gset
reset role;
select pg_temp.verificar(:'r5' = 'liberado' and (select destino_id = :'dd' from public.microlotes_acopio where id = :'u4'), 'gerencia le asigna destino (sin resultado sigue como estaba)');
select pg_temp.como(:'alm');
set role authenticated;
select public.registrar_aflatoxina_acopio(jsonb_build_object('microlote_id', :'u4', 'ppb', 5, 'b1_ppb', 3, 'metodo', 'HPLC', 'ubicacion', 'Pila 4')) ->> 'estado' as r6 \gset
reset role;
select pg_temp.verificar(:'r6' = 'retenido' and (select aflatoxina_dictamen = 'fuera_limite' and aflatoxina_b1_ppb = 3 and aflatoxina_limite_b1_ppb = 2
  from public.microlotes_acopio where id = :'u4'), 'total dentro (5 ≤ 15) pero B1 fuera (3 > 2): retenido');
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.decidir_microlote_acopio(%L, 'liberar', 'Se vende igual al cliente')$$, :'u4'))
  = 'P0001 Con el destino «Destino D 433», fuera de límite corresponde rechazar: se rechaza o se cambia de destino (no se libera).',
  'destino «rechazar»: no se libera');
select pg_temp.verificar(pg_temp.error_de(format($$select public.anular_microlote_acopio(%L, 'Se anula para rehacer')$$, :'u4'))
  = 'P0001 Un microlote retenido no se anula: queda en la historia.', 'un retenido no se «lava» anulándolo');
select pg_temp.verificar(pg_temp.error_de(format($$select public.decidir_microlote_acopio(%L, 'remuestrear', 'ok')$$, :'u4'))
  like '%motivo de la decisión%', 'otra muestra pide motivo');
select public.decidir_microlote_acopio(:'u4', 'remuestrear', 'Contramuestra del laboratorio') ->> 'estado' as r7 \gset
reset role;
select pg_temp.verificar(:'r7' = 'pendiente_laboratorio' and (select muestra = 2 and aflatoxina_ppb is null from public.microlotes_acopio where id = :'u4')
  and (select motivo = 'Contramuestra del laboratorio' and usuario = :'ger' from public.microlotes_acopio_eventos where microlote_id = :'u4' and evento = 'remuestreo'),
  'gerencia ordena otra muestra, con motivo: vuelve a esperar laboratorio');
select pg_temp.como(:'alm');
set role authenticated;
select public.registrar_aflatoxina_acopio(jsonb_build_object('microlote_id', :'u4', 'ppb', 1, 'b1_ppb', 0.5, 'metodo', 'HPLC')) ->> 'estado' as r8 \gset
select public.registrar_aflatoxina_acopio(jsonb_build_object('microlote_id', :'u4', 'ppb', 20, 'metodo', 'HPLC')) ->> 'estado' as r9 \gset
reset role;
select pg_temp.verificar(:'r8' = 'liberado' and :'r9' = 'retenido' and (select aflatoxina_ppb = 20 from public.microlotes_acopio where id = :'u4'),
  'el resultado de la muestra nueva sí cuenta (liberado); uno nuevo fuera de límite lo retiene otra vez');
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.decidir_microlote_acopio(%L, 'liberar', 'Lo libera el administrador')$$, :'u4'))
  like 'P0001 Con el destino «Destino D 433», fuera de límite corresponde rechazar%', 'tampoco lo libera el administrador');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select public.decidir_microlote_acopio(:'u4', 'cambiar_destino', 'Mercado local con más límite', :'de') ->> 'estado' as r10 \gset
reset role;
select pg_temp.verificar(:'r10' = 'liberado', 'con otro destino (20 ≤ 30) queda liberado');
select pg_temp.como(:'alm');
set role authenticated;
select public.registrar_aflatoxina_acopio(jsonb_build_object('microlote_id', :'u4', 'ppb', 35, 'metodo', 'HPLC')) \g /dev/null
reset role;
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.decidir_microlote_acopio(%L, 'liberar', 'Lo libera el administrador')$$, :'u4'))
  = 'P0001 Con el destino «Destino E 433», fuera de límite corresponde pasarlo a otro destino: cambie el destino (no se libera).',
  'destino «otro destino»: no se libera, se cambia de destino');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select public.decidir_microlote_acopio(:'u4', 'rechazar', 'Fuera de todo límite') \g /dev/null
select pg_temp.verificar(pg_temp.error_de(format($$select public.anular_microlote_acopio(%L, 'Se anula para rehacer')$$, :'u4'))
  = 'P0001 Un microlote rechazado no se anula: queda en la historia.', 'un rechazado no se anula');
reset role;
select pg_temp.verificar((select string_agg(muestra || ':' || trim_scale(ppb) || ':' || cuenta, ',' order by registrado_en, id) from public.resultados_aflatoxina_acopio where microlote_id = :'u4')
  = '1:5:true,2:1:true,2:20:true,2:35:true' and (select estado = 'rechazado' from public.microlotes_acopio where id = :'u4'),
  'todos los resultados quedan guardados con su muestra');

-- 11 · Anulaciones.
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.anular_boleta_acopio(%L, 'Boleta mal registrada')$$, :'b2'))
  = 'P0001 La boleta tiene microlotes sin anular: anúlelos primero (Acopio → Microlotes).', 'no se anula una boleta con microlotes');
reset role;
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.anular_microlote_acopio(%L, 'Error de kg')$$, :'u5')) like '42501 Solo gerencia o el administrador anulan%',
  'almacén no anula microlotes');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.anular_microlote_acopio(%L, 'Kg mal escritos')$$, :'u3'))
  = 'P0001 El microlote tiene resultados de laboratorio: no se anula (gerencia lo rechaza o decide).', 'un liberado con resultados no se anula');
select public.anular_microlote_acopio(:'u5', 'Kg mal escritos, se rehace') \g /dev/null
select pg_temp.verificar(pg_temp.error_de(format($$select public.anular_microlote_acopio(%L, 'Otra vez')$$, :'u5')) = 'P0001 El microlote ya está anulado.', 'no se anula dos veces');
reset role;
select pg_temp.verificar((select estado = 'anulado' and anulado_por = :'ger' and codigo = 'ML-002002-3' from public.microlotes_acopio where id = :'u5'),
  'un pendiente sin resultados se anula: conserva su código, con quién y por qué');
select pg_temp.como(:'alm');
set role authenticated;
select (public.crear_microlotes_acopio(jsonb_build_object('boleta_id', :'b2', 'partes', jsonb_build_array(jsonb_build_object('clase_id', :'c50',
  'destino_id', :'da', 'ubicacion', 'Pila 6')))) -> 'microlotes' -> 0) as m4 \gset
reset role;
select pg_temp.verificar(:'m4'::jsonb ->> 'codigo' = 'ML-002002-4' and (:'m4'::jsonb ->> 'kg')::numeric = 198 and :'m4'::jsonb ->> 'estado' = 'pendiente_laboratorio',
  'los kg del anulado vuelven a quedar libres; el código no se reutiliza');

-- 12 · Lectura por perfil.
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar((select count(*) from public.microlotes_acopio) = 6 and (select count(*) from public.analisis_calidad_acopio) = 5
  and (select count(*) from public.valores_calidad_acopio) > 0 and (select count(*) from public.calibres_calidad_acopio) > 0
  and (select count(*) from public.microlotes_acopio_eventos) > 0 and (select count(*) from public.acopio_destinos) = 5
  and (select count(*) from public.resultados_aflatoxina_acopio) = 9 and (select count(*) from public.acopio_calidad_cambios) = 7,
  'almacén ve calidad, microlotes, resultados, historia, destinos y los cambios de la configuración');
reset role;
select pg_temp.como(:'pro');
set role authenticated;
select pg_temp.verificar((select count(*) from public.microlotes_acopio) = 6, 'producción ve los microlotes');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar((select count(*) from public.microlotes_acopio) = 6 and (select count(*) from public.analisis_calidad_acopio) = 5, 'gerencia ve los microlotes y la calidad');
reset role;
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar((select count(*) from public.microlotes_acopio) = 0 and (select count(*) from public.analisis_calidad_acopio) = 0
  and (select count(*) from public.acopio_destinos) = 0 and (select count(*) from public.microlotes_acopio_eventos) = 0
  and (select count(*) from public.resultados_aflatoxina_acopio) = 0 and (select count(*) from public.acopio_calidad_cambios) = 0,
  'logística no ve la calidad ni los microlotes');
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

-- 12b · Retener para contramuestra (20271210000100): dentro del límite pero a menos de X % de él → retenido para
-- contramuestra; la contramuestra (el resultado siguiente) va a una muestra nueva y se evalúa como el primero.
select pg_temp.verificar(public.acopio_cerca_limite(8.01, null, 10, null, 20) and not public.acopio_cerca_limite(8, null, 10, null, 20)
  and public.acopio_cerca_limite(10, null, 10, null, 20) and not public.acopio_cerca_limite(10.01, null, 10, null, 20)
  and public.acopio_cerca_limite(5, 1.7, 15, 2, 20) and not public.acopio_cerca_limite(5, 1.6, 15, 2, 20)
  and public.acopio_cerca_limite(1.7, null, 15, 2, 20) and not public.acopio_cerca_limite(5, 2.1, 15, 2, 20)
  and not public.acopio_cerca_limite(9, null, 10, null, null) and not public.acopio_cerca_limite(9, null, 10, null, 0),
  'cerca del límite: total > límite × (1 − X/100) o B1 > límite de B1 × (1 − X/100); fuera de límite no cuenta; vacío o 0 = apagado');
select pg_temp.verificar((select aflatoxina_margen_contramuestra_pct = 20 from public.acopio_configuracion), 'el margen para contramuestra viene en 20 %');
select (:'m4'::jsonb ->> 'id') as u6 \gset
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_configuracion_calidad_acopio('{"aflatoxina_margen_contramuestra_pct":10,"motivo":"Prueba de gerencia"}')$$)
  like '42501 Solo el administrador%', 'gerencia no cambia el margen para contramuestra');
reset role;
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_configuracion_calidad_acopio('{"aflatoxina_margen_contramuestra_pct":60,"motivo":"Más margen"}')$$)
  = 'P0001 El margen para contramuestra va de 0 a 50 % (vacío o 0 = no se retiene para contramuestra).', 'el margen va de 0 a 50 %');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_configuracion_calidad_acopio('{"aflatoxina_margen_contramuestra_pct":"mucho","motivo":"Más margen"}')$$)
  = 'P0001 El margen para contramuestra debe ser un número (%).', 'el margen es un número');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_configuracion_calidad_acopio('{"aflatoxina_margen_contramuestra_pct":25}')$$)
  = 'P0001 Escriba el motivo del cambio (queda en la historia).', 'cambiar el margen pide motivo');
select pg_temp.verificar(not public.guardar_configuracion_calidad_acopio('{"aflatoxina_margen_contramuestra_pct":"20.00"}'), 'el mismo margen no es un cambio');
reset role;

-- Dentro del margen (8,5 ppb con límite 10 y 20 %: más de 8) → retenido para contramuestra.
select pg_temp.como(:'alm');
set role authenticated;
select public.registrar_aflatoxina_acopio(jsonb_build_object('microlote_id', :'u6', 'ppb', '8.5', 'metodo', 'HPLC')) as r11 \gset
reset role;
select pg_temp.verificar(:'r11'::jsonb ->> 'estado' = 'retenido' and :'r11'::jsonb ->> 'dictamen' = 'dentro_limite' and (:'r11'::jsonb ->> 'contramuestra_pct')::numeric = 20
  and (select estado = 'retenido' and aflatoxina_dictamen = 'dentro_limite' and aflatoxina_contramuestra_pct = 20 and muestra = 1 and aflatoxina_ppb = 8.5
       from public.microlotes_acopio where id = :'u6')
  and (select (detalle ->> 'contramuestra_pct')::numeric = 20 and not (detalle ->> 'contramuestra')::boolean and estado = 'retenido'
       from public.microlotes_acopio_eventos where microlote_id = :'u6' and evento = 'laboratorio'),
  'a menos de 20 % del límite (8,5 de 10 ppb): queda retenido para contramuestra, con el margen guardado');
-- Justo en el borde del margen (8 = 10 × 0,8: no lo pasa) → la contramuestra lo libera (muestra nueva).
select pg_temp.como(:'alm');
set role authenticated;
select public.registrar_aflatoxina_acopio(jsonb_build_object('microlote_id', :'u6', 'ppb', 8, 'metodo', 'HPLC', 'codigo_muestra', 'CM-1')) as r12 \gset
reset role;
select pg_temp.verificar(:'r12'::jsonb ->> 'estado' = 'liberado' and (:'r12'::jsonb ->> 'contramuestra')::boolean and :'r12'::jsonb ->> 'contramuestra_pct' is null
  and (select estado = 'liberado' and aflatoxina_contramuestra_pct is null and muestra = 2 and aflatoxina_ppb = 8 from public.microlotes_acopio where id = :'u6')
  and (select string_agg(muestra || ':' || trim_scale(ppb) || ':' || cuenta, ',' order by registrado_en, id) from public.resultados_aflatoxina_acopio where microlote_id = :'u6')
      = '1:8.5:true,2:8:true',
  'la contramuestra va a una muestra nueva y se evalúa como la primera: 8 ppb no pasa el margen (8 = 10 × 0,8) → liberado');
-- Otra vez cerca: gerencia lo libera con motivo (está dentro del límite).
select pg_temp.como(:'alm');
set role authenticated;
select public.retener_microlote_acopio(:'u6', 'Revisión de la contramuestra', null) \g /dev/null
select public.registrar_aflatoxina_acopio(jsonb_build_object('microlote_id', :'u6', 'ppb', 9, 'metodo', 'HPLC')) ->> 'estado' as r13 \gset
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select public.decidir_microlote_acopio(:'u6', 'liberar', 'Contramuestra del cliente conforme') ->> 'estado' as r14 \gset
reset role;
select pg_temp.verificar(:'r13' = 'retenido' and :'r14' = 'liberado'
  and (select aflatoxina_contramuestra_pct is null and muestra = 3 and decision_por = :'ger' from public.microlotes_acopio where id = :'u6')
  and (select (detalle ->> 'contramuestra_pct_antes')::numeric = 20 from public.microlotes_acopio_eventos where microlote_id = :'u6' and evento = 'liberado'),
  'un retenido para contramuestra (dentro del límite) lo libera gerencia, con motivo');
-- Sobre el límite: como antes (retenido; un resultado nuevo no lo mejora ni cuenta como contramuestra).
select pg_temp.como(:'alm');
set role authenticated;
select public.retener_microlote_acopio(:'u6', 'Nueva sospecha de humedad', null) \g /dev/null
select public.registrar_aflatoxina_acopio(jsonb_build_object('microlote_id', :'u6', 'ppb', 17, 'metodo', 'HPLC')) ->> 'estado' as r15 \gset
select public.registrar_aflatoxina_acopio(jsonb_build_object('microlote_id', :'u6', 'ppb', 1, 'metodo', 'HPLC')) ->> 'estado' as r16 \gset
reset role;
select pg_temp.verificar(:'r15' = 'retenido' and :'r16' = 'retenido'
  and (select estado = 'retenido' and aflatoxina_dictamen = 'fuera_limite' and aflatoxina_contramuestra_pct is null and muestra = 4 and aflatoxina_ppb = 17
       from public.microlotes_acopio where id = :'u6'),
  'fuera de límite sigue igual: retenido, sin contramuestra, y un resultado mejor no lo saca');
-- Cambiar de destino también mira el margen: 17 ppb con límite 20 → dentro, pero a menos de 20 % (más de 16).
select pg_temp.como(:'ger');
set role authenticated;
select public.decidir_microlote_acopio(:'u6', 'cambiar_destino', 'Mercado con límite mayor', :'db') ->> 'estado' as r17 \gset
reset role;
select pg_temp.verificar(:'r17' = 'retenido'
  and (select estado = 'retenido' and aflatoxina_dictamen = 'dentro_limite' and aflatoxina_contramuestra_pct = 20 and destino_id = :'db'
       from public.microlotes_acopio where id = :'u6'),
  'con el destino nuevo queda dentro del límite pero cerca: retenido para contramuestra');
-- Margen apagado: pide motivo, queda en la historia y la contramuestra se evalúa sin margen.
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_configuracion_calidad_acopio('{"aflatoxina_margen_contramuestra_pct":null}')$$)
  = 'P0001 Escriba el motivo para dejar de retener para contramuestra (queda en la historia).', 'apagar el margen pide motivo');
select public.guardar_configuracion_calidad_acopio('{"aflatoxina_margen_contramuestra_pct":"","motivo":"El laboratorio repite cada análisis"}') \g /dev/null
reset role;
select pg_temp.verificar((select aflatoxina_margen_contramuestra_pct is null from public.acopio_configuracion)
  and (select (antes ->> 'aflatoxina_margen_contramuestra_pct')::numeric = 20 and despues -> 'aflatoxina_margen_contramuestra_pct' = 'null'::jsonb and usuario = :'adm'
       from public.acopio_calidad_cambios where tipo = 'configuracion' and motivo = 'El laboratorio repite cada análisis'),
  'el administrador apaga el margen con motivo: queda en la historia');
select pg_temp.como(:'alm');
set role authenticated;
select public.registrar_aflatoxina_acopio(jsonb_build_object('microlote_id', :'u6', 'ppb', 19, 'metodo', 'HPLC')) as r18 \gset
reset role;
select pg_temp.verificar(:'r18'::jsonb ->> 'estado' = 'liberado' and (:'r18'::jsonb ->> 'contramuestra')::boolean
  and (select estado = 'liberado' and aflatoxina_contramuestra_pct is null and muestra = 5 and aflatoxina_ppb = 19 from public.microlotes_acopio where id = :'u6'),
  'sin margen: 19 ppb con límite 20 queda liberado');
select pg_temp.verificar(pg_temp.error_de(format($$update public.microlotes_acopio set aflatoxina_contramuestra_pct = 20, aflatoxina_dictamen = 'fuera_limite' where id = %L$$, :'u6'))
  like '23514%', 'la base no guarda una contramuestra fuera de límite');

-- 13 · Apagado otra vez: todo inerte y los datos se conservan.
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
select pg_temp.verificar((select count(*) from public.microlotes_acopio) = 6 and (select count(*) from public.analisis_calidad_acopio) = 5, 'apagado: los datos se conservan');

-- Fase 0 · D · Rubros de calidad y clases por producto, y tipo de recepción desde el catálogo.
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
  return sqlerrm;
end $$;

-- Catálogo de tipos de recepción.
select pg_temp.verificar(
  (select array_agg(codigo order by orden) from public.tipos_recepcion) = array['materia_prima', 'aditivo', 'otro'],
  'el catálogo de tipos de recepción tiene materia prima, aditivo y otro');
select pg_temp.verificar(
  pg_temp.error_de($$update public.recepciones_planta set tipo = 'maiz' where id = (select id from public.recepciones_planta limit 1)$$) like '%recepciones_planta_tipo_fkey%',
  'una recepción no puede tener un tipo fuera del catálogo');
select pg_temp.verificar(
  pg_temp.error_de($$update public.tipos_proveedor set recepcion = 'soya' where id = (select id from public.tipos_proveedor limit 1)$$) like '%tipos_proveedor_recepcion_fkey%',
  'un tipo de proveedor no puede recibir un tipo fuera del catálogo (ni el antiguo «soya»)');
select pg_temp.verificar(
  public.tipo_recepcion_normal('soya') = 'materia_prima' and public.tipo_recepcion_normal('aditivo') = 'aditivo'
  and public.tipo_recepcion_normal('') is null and public.tipo_recepcion_normal(null) is null,
  '«soya» se sigue aceptando y se guarda como materia prima');

-- Usuarios.
insert into auth.users (email) values ('pro422@reynales.test') returning id as pro \gset
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
insert into auth.users (email) values ('alm422@reynales.test') returning id as alm \gset
update public.usuarios set activo = true, perfiles = '{almacen}' where id = :'alm';
create function pg_temp.como(u uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, false)
$$;

-- Un maní (materia prima nueva) con sus propios rubros y calibres.
insert into public.productos (nombre, codigo, tipo_material, prefijo_lote) values ('Maní 422', 'M-422', 'materia_prima', 'MN') returning id as mani \gset
insert into public.productos (nombre, codigo, tipo_material) values ('Terminado 422', 'T-422', 'terminado') returning id as term \gset
select pg_temp.como(:'pro');
set role authenticated;
select pg_temp.verificar(
  (select count(*) from public.rubros_de_recepcion(array[:'mani']::uuid[])) = 8
  and not exists (select 1 from public.rubros_recepcion where producto_id = :'mani'),
  'un producto nuevo sin rubros propios recibe los de siempre de su tipo');
reset role;

\set rubros_mani '{"rubros":[{"rubro":"humedad","nombre":"Humedad","minimo":4,"maximo":20,"obligatorio":true,"tope_alerta":9},{"rubro":"impurezas","nombre":"Impurezas","minimo":0,"maximo":20,"obligatorio":true},{"rubro":"danado","nombre":"Grano dañado","minimo":0,"maximo":100},{"rubro":"aflatoxina","nombre":"Aflatoxina","unidad":"ppb","minimo":0,"maximo":500,"obligatorio":true,"tope_alerta":20},{"rubro":"granos_100g","nombre":"Granos en 100 g","unidad":"granos","minimo":50,"maximo":400}],"clases":[{"codigo":"38/42","nombre":"Calibre 38/42","regla":"38 a 42 granos por onza"},{"codigo":"40/50","nombre":"Calibre 40/50"},{"codigo":"50/60"}],"plataforma":true}'
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar(
  pg_temp.error_de(format('select public.guardar_rubros_recepcion(%L, %L)', :'mani', :'rubros_mani')) like 'Solo el administrador, gerencia o producción%',
  'almacén no edita los rubros de un producto');
reset role;
select pg_temp.como(:'pro');
set role authenticated;
select public.guardar_rubros_recepcion(:'mani', :'rubros_mani');
select pg_temp.verificar(
  (select array_agg(rubro || ':' || unidad || ':' || obligatorio || ':' || coalesce(tope_alerta::text, '-') order by orden)
     from public.rubros_de_recepcion(array[:'mani']::uuid[]))
    = array['humedad:%:true:9.000', 'impurezas:%:true:-', 'danado:%:false:-', 'aflatoxina:ppb:true:20.000', 'granos_100g:granos:false:-'],
  'producción guarda los rubros del maní con su unidad, obligatorio y tope de alerta');
select pg_temp.verificar(
  (select array_agg(codigo order by orden) from public.clases_producto where producto_id = :'mani' and activo) = array['38/42', '40/50', '50/60']
  and (select regla from public.clases_producto where producto_id = :'mani' and codigo = '38/42') = '38 a 42 granos por onza',
  'y sus calibres');
reset role;
select pg_temp.verificar(
  (select recepcion_plataforma and recepcion_humedad_tope = 9 and recepcion_impurezas_tope is null from public.productos where id = :'mani'),
  'el producto queda marcado para báscula de plataforma y con el tope de humedad de su rubro');

-- Se puede quitar un rubro y una clase; volver a guardar no duplica.
select pg_temp.como(:'pro');
set role authenticated;
select public.guardar_rubros_recepcion(:'mani',
  '{"rubros":[{"rubro":"humedad","nombre":"Humedad","minimo":4,"maximo":20,"obligatorio":true,"tope_alerta":9},{"rubro":"impurezas","nombre":"Impurezas","minimo":0,"maximo":20,"obligatorio":true},{"rubro":"aflatoxina","nombre":"Aflatoxina","unidad":"ppb","minimo":0,"maximo":500,"obligatorio":true,"tope_alerta":20}],"clases":[{"codigo":"38/42","nombre":"Calibre 38/42","regla":"38 a 42 granos por onza"},{"codigo":"40/50"}]}');
reset role;
select pg_temp.verificar(
  (select array_agg(rubro order by orden) from public.rubros_recepcion where producto_id = :'mani') = array['humedad', 'impurezas', 'aflatoxina']
  and (select array_agg(codigo || ':' || activo order by codigo) from public.clases_producto where producto_id = :'mani')
      = array['38/42:true', '40/50:true', '50/60:false']
  and (select recepcion_plataforma from public.productos where id = :'mani'),
  'quitar un rubro lo borra de la lista; quitar una clase la desactiva (las recepciones viejas la siguen viendo)');

-- Validaciones.
select pg_temp.como(:'pro');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_rubros_recepcion(%L, %L)', :'mani', '{"rubros":[],"clases":[]}'))
  = 'Defina al menos un rubro de la muestra (por ejemplo, humedad).', 'hace falta al menos un rubro');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_rubros_recepcion(%L, %L)', :'term', '{"rubros":[{"rubro":"humedad","nombre":"Humedad","minimo":5,"maximo":30}]}'))
  = 'Ese producto no es materia prima ni aditivo.', 'un producto terminado no tiene rubros de recepción');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_rubros_recepcion(%L, %L)', :'mani', '{"rubros":[{"rubro":"Humedad Ñ","nombre":"Humedad","minimo":5,"maximo":30}]}'))
  like 'Rubro 1: el código solo admite%', 'el código del rubro es simple');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_rubros_recepcion(%L, %L)', :'mani', '{"rubros":[{"rubro":"humedad","nombre":"Humedad","minimo":5,"maximo":30},{"rubro":"humedad","nombre":"Otra","minimo":5,"maximo":30}]}'))
  = 'El rubro «humedad» está dos veces.', 'un rubro no se repite');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_rubros_recepcion(%L, %L)', :'mani', '{"rubros":[{"rubro":"aflatoxina","nombre":"Aflatoxina","unidad":"ppb","minimo":50,"maximo":10}]}'))
  = '«Aflatoxina»: el mínimo debe ser menor que el máximo.', 'el mínimo va antes que el máximo');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_rubros_recepcion(%L, %L)', :'mani', '{"rubros":[{"rubro":"humedad","nombre":"Humedad","minimo":1,"maximo":30}]}'))
  = 'La humedad va de 2 a 30 %.', 'la humedad no sale del rango de su columna');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_rubros_recepcion(%L, %L)', :'mani', '{"rubros":[{"rubro":"danado","nombre":"Dañado","unidad":"g","minimo":0,"maximo":100}]}'))
  = '«Dañado» se mide en %.', 'los rubros de siempre se miden en %');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_rubros_recepcion(%L, %L)', :'mani', '{"rubros":[{"rubro":"aflatoxina","nombre":"Aflatoxina","unidad":"ppb","minimo":0,"maximo":500,"tope_alerta":900}]}'))
  = '«Aflatoxina»: el tope de alerta debe estar entre el mínimo y el máximo.', 'el tope de alerta cae dentro del rango');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_rubros_recepcion(%L, %L)', :'mani', '{"rubros":[{"rubro":"humedad","nombre":"Humedad","minimo":5,"maximo":30}],"clases":[{"codigo":"c-1"},{"codigo":"C-1"}]}'))
  = 'La clase «C-1» está dos veces.', 'una clase no se repite (sin importar mayúsculas)');
-- Revisión de especialistas · 7: en materia prima la humedad no se quita ni queda opcional (la usa el balance de planta).
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_rubros_recepcion(%L, %L)', :'mani', '{"rubros":[{"rubro":"impurezas","nombre":"Impurezas","minimo":0,"maximo":20,"obligatorio":true}],"clases":[]}'))
  = 'La humedad es obligatoria en la materia prima: no se puede quitar de la muestra (la usa el balance de planta).', 'la humedad no se quita de la materia prima');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_rubros_recepcion(%L, %L)', :'mani', '{"rubros":[{"rubro":"humedad","nombre":"Humedad","minimo":4,"maximo":20,"obligatorio":false}],"clases":[]}'))
  = 'La humedad es obligatoria en la materia prima: no se puede dejar opcional (la usa el balance de planta).', 'la humedad no queda opcional en la materia prima');
select pg_temp.verificar(
  (select array_agg(rubro || ':' || obligatorio order by orden) from public.rubros_recepcion where producto_id = :'mani')
    = array['humedad:true', 'impurezas:true', 'aflatoxina:true'],
  'y un intento rechazado no cambia nada');
-- Revisión de especialistas · 12: un tope de la tabla de descuentos fuera del rango de la muestra da un mensaje claro.
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_descuentos_recepcion(%L, %L)', :'mani', '{"humedad_tope":25,"humedad":[],"impurezas":[],"lineas":[]}'))
  = 'El tope de alerta de la humedad (25 %) queda fuera del rango de la muestra de Maní 422 (4 a 20 %). Elija un tope dentro de ese rango o cambie el rango en Materias primas → «Editar muestra».',
  'el tope de humedad fuera del rango de la muestra se explica (no sale el error del control de la tabla)');
reset role;

-- El tope que se edita en la tabla de descuentos queda igual en los rubros (y al revés).
select id as soya from public.productos where tipo_material = 'materia_prima' and exists (select 1 from public.rubros_recepcion r where r.producto_id = productos.id and r.rubro = 'danado') order by creado_en limit 1 \gset
select pg_temp.como(:'pro');
set role authenticated;
select public.guardar_descuentos_recepcion(:'soya', '{"humedad_tope":17,"impurezas_tope":3,"humedad":[],"impurezas":[],"lineas":[]}');
reset role;
select pg_temp.verificar(
  (select tope_alerta from public.rubros_recepcion where producto_id = :'soya' and rubro = 'humedad') = 17
  and (select tope_alerta from public.rubros_recepcion where producto_id = :'soya' and rubro = 'impurezas') = 3,
  'los topes de la tabla de descuentos pasan a los rubros');

-- Permisos y seguridad por filas de las tablas nuevas.
set role anon;
select pg_temp.verificar(pg_temp.error_de('select count(*) from public.rubros_recepcion') like 'permission denied%'
  and pg_temp.error_de('select count(*) from public.clases_producto') like 'permission denied%'
  and pg_temp.error_de('select count(*) from public.pesadas_recepcion') like 'permission denied%'
  and pg_temp.error_de('select count(*) from public.tipos_recepcion') like 'permission denied%'
  and pg_temp.error_de('select * from public.rubros_de_recepcion(null)') like 'permission denied%',
  'un anónimo no ve rubros, clases, pesadas ni tipos');
reset role;
select pg_temp.como(:'pro');
set role authenticated;
select pg_temp.verificar(
  pg_temp.error_de(format($$insert into public.rubros_recepcion (producto_id, rubro, nombre) values (%L, 'x1', 'X uno')$$, :'mani')) like 'permission denied%'
  and pg_temp.error_de(format($$insert into public.clases_producto (producto_id, codigo) values (%L, 'Z')$$, :'mani')) like 'permission denied%'
  and pg_temp.error_de($$delete from public.pesadas_recepcion$$) like 'permission denied%'
  and pg_temp.error_de(format($$select public.muestra_recepcion(%L, '{}')$$, :'mani')) like 'permission denied%',
  'el personal solo escribe por las funciones');
select pg_temp.verificar(
  (select count(*) from public.clases_producto where producto_id = :'mani') = 3,
  'el personal lee las clases');
reset role;
select pg_temp.verificar(
  (select bool_and(prosecdef and proconfig @> array['search_path=public'])
     from pg_proc where proname in ('rubros_de_recepcion', 'muestra_recepcion', 'guardar_rubros_recepcion',
                                    'registrar_entrada_recepcion', 'registrar_salida_recepcion', 'trg_productos_tope_rubros',
                                    'sobre_maximo_recepcion', 'guardar_descuentos_recepcion')
                    and pronamespace = 'public'::regnamespace),
  'las funciones nuevas o cambiadas son SECURITY DEFINER con search_path fijo');
select pg_temp.verificar(
  (select bool_and(proconfig @> array['search_path=public']) from pg_proc
    where proname in ('tipo_recepcion_normal', 'rubros_por_omision', 'numero_recepcion', 'entero_recepcion') and pronamespace = 'public'::regnamespace),
  'las funciones puras (sin tablas) también fijan su search_path');
select pg_temp.verificar(
  (select bool_and(relrowsecurity) from pg_class where oid in ('public.tipos_recepcion'::regclass, 'public.rubros_recepcion'::regclass,
                                                               'public.clases_producto'::regclass, 'public.pesadas_recepcion'::regclass)),
  'las tablas nuevas tienen seguridad por filas');
select pg_temp.verificar(
  not has_function_privilege('authenticated', 'public.sobre_maximo_recepcion(public.recepciones_planta)', 'execute')
  and not has_function_privilege('authenticated', 'public.numero_recepcion(text,text)', 'execute')
  and not has_function_privilege('anon', 'public.entero_recepcion(text,text)', 'execute'),
  'las ayudas internas no se llaman desde fuera');
select pg_temp.verificar(
  not has_table_privilege('authenticated', 'public.rubros_recepcion', 'truncate')
  and not has_table_privilege('authenticated', 'public.clases_producto', 'truncate')
  and not has_table_privilege('authenticated', 'public.pesadas_recepcion', 'truncate')
  and not has_table_privilege('authenticated', 'public.tipos_recepcion', 'truncate')
  and not has_table_privilege('anon', 'public.pesadas_recepcion', 'truncate'),
  'nadie del panel puede vaciar (truncate) las tablas nuevas');

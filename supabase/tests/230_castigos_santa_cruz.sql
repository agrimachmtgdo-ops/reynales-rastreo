-- Castigos de recepción con la tabla local de Santa Cruz (grado y peso líquido).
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

-- La migración cargó la tabla en las materias primas activas que ya existían.
select pg_temp.verificar((select bool_and(n = 8) and count(*) > 0 from (
    select count(c.*) n from public.productos p left join public.castigos_recepcion c on c.producto_id = p.id
     where p.tipo_material = 'materia_prima' and p.activo group by p.id) x), 'carga inicial: 8 rubros en cada materia prima activa');
select pg_temp.verificar((select bool_and(v.datos -> 'castigos' @> '[{"rubro":"inmaduro","maximo":10.0}]')
                            from public.descuentos_recepcion_versiones v
                           where v.version = (select max(version) from public.descuentos_recepcion_versiones w where w.producto_id = v.producto_id)
                             and exists (select 1 from public.castigos_recepcion c where c.producto_id = v.producto_id)), 'carga inicial: versión nueva con los castigos');

-- Castigo por rubro: (valor − tolerancia) × relación; tramos sumados.
select pg_temp.verificar(public.castigo_rubro('[{"desde":13,"relacion":1}]', 13.7) = 0.70, 'humedad 13,7: castigo 0,70');
select pg_temp.verificar(public.castigo_rubro('[{"desde":13,"relacion":1}]', 12.4) = 0, 'humedad 12,4: sin castigo');
select pg_temp.verificar(public.castigo_rubro('[{"desde":8,"relacion":0.5}]', 9) = 0.50, 'dañado 9,0: castigo 0,50');
select pg_temp.verificar(public.castigo_rubro('[{"desde":3,"relacion":0.5},{"desde":5,"relacion":1}]', 4) = 0.50, 'inmaduro 4: primer tramo');
select pg_temp.verificar(public.castigo_rubro('[{"desde":3,"relacion":0.5},{"desde":5,"relacion":1}]', 6) = 2.00, 'inmaduro 6: 1,0 + 1,0 (tramos sumados)');
select pg_temp.verificar(public.castigo_rubro('[{"desde":2,"relacion":0.125}]', 3.1) = 0.14, 'otros colores 3,1: 0,14');

insert into auth.users (email) values ('pro230@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('ger230@reynales.test') returning id as ger \gset
insert into auth.users (email) values ('com230@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';

select id as t_soya from public.tipos_proveedor where recepcion = 'soya' \gset
insert into public.productos (nombre, codigo, tipo_material, prefijo_lote) values ('Soya 230', 'S-230', 'materia_prima', 'SX') returning id as soya \gset
insert into public.productos (nombre, codigo, tipo_material, prefijo_lote) values ('Aditivo 230', 'A-230', 'aditivo', 'AX') returning id as adit \gset
insert into public.silos (codigo, nombre, tipo, capacidad_kg) values ('SL-230', 'Silo 230', 'silo', 900000) returning id as silo \gset

select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_proveedor(null, '{"codigo":"PR-230","nombre":"Productor 230"}', array[:'t_soya']::uuid[]) as prov \gset

-- Guardar la tabla de Santa Cruz (como el botón «Cargar tabla de Santa Cruz»).
\set tabla_sc '{"castigos":[{"rubro":"humedad","tramos":[{"desde":13,"relacion":1}],"maximo":25,"obligatorio":true},{"rubro":"impurezas","tramos":[{"desde":1,"relacion":1}],"maximo":15,"obligatorio":true},{"rubro":"danado","tramos":[{"desde":8,"relacion":0.5}],"maximo":25},{"rubro":"inmaduro","tramos":[{"desde":3,"relacion":0.5},{"desde":5,"relacion":1}],"maximo":10},{"rubro":"partido","tramos":[{"desde":15,"relacion":0.25}],"maximo":30},{"rubro":"calor","tramos":[{"desde":0.5,"relacion":1}],"maximo":5},{"rubro":"otros_colores","tramos":[{"desde":2,"relacion":0.125}],"maximo":10},{"rubro":"enfermedades","tramos":[{"desde":2,"relacion":0.125}],"maximo":10}],"lineas":[]}'
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_descuentos_recepcion(%L, '{"castigos":[{"rubro":"humedad","tramos":[{"desde":13,"relacion":1}]}]}')$$, :'soya'))
  like '%humedad e impurezas%', 'la tabla de castigos exige humedad e impurezas');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_descuentos_recepcion(%L, '{"castigos":[{"rubro":"humedad","tramos":[{"desde":13,"relacion":1}],"maximo":12},{"rubro":"impurezas","tramos":[{"desde":1,"relacion":1}]}]}')$$, :'soya'))
  like '%mayor que su tolerancia%', 'el máximo debe pasar la tolerancia');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_descuentos_recepcion(%L, '{"castigos":[{"rubro":"inmaduro","tramos":[{"desde":5,"relacion":1},{"desde":3,"relacion":0.5}]},{"rubro":"humedad","tramos":[{"desde":13,"relacion":1}]},{"rubro":"impurezas","tramos":[{"desde":1,"relacion":1}]}]}')$$, :'soya'))
  like '%de menor a mayor%', 'los tramos van de menor a mayor');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_descuentos_recepcion(%L, '{"castigos":[{"rubro":"humedad","tramos":[{"desde":13,"relacion":1}]},{"rubro":"impurezas","tramos":[{"desde":1,"relacion":1}]}]}')$$, :'adit'))
  like '%para la soya%', 'un aditivo no lleva tabla de castigos');
select public.guardar_descuentos_recepcion(:'soya', :'tabla_sc');
reset role;
select pg_temp.verificar((select count(*) = 8 from public.castigos_recepcion where producto_id = :'soya'), 'tabla de Santa Cruz guardada: 8 rubros');
select pg_temp.verificar((select tramos = '[{"desde": 3.0, "relacion": 0.5}, {"desde": 5.0, "relacion": 1.0}]'::jsonb from public.castigos_recepcion
                           where producto_id = :'soya' and rubro = 'inmaduro'), 'inmaduro con dos tramos');
select pg_temp.verificar((select count(*) = 0 from public.descuentos_recepcion where producto_id = :'soya'), 'con castigos no quedan rangos');

-- Las 3 boletas de Santa Cruz: grado y peso líquido al kilo.
set role authenticated;
select public.registrar_entrada_recepcion(jsonb_build_object('proveedor_id', :'prov', 'producto_id', :'soya', 'silo_id', :'silo',
  'placa', '2301-AAA', 'guia', '1001553', 'ticket', 'E-1', 'bruto_kg', 60000, 'humedad_pct', 13.7, 'impurezas_pct', 0.4)) as b1 \gset
select public.registrar_entrada_recepcion(jsonb_build_object('proveedor_id', :'prov', 'producto_id', :'soya', 'silo_id', :'silo',
  'placa', '2302-AAA', 'guia', '1000978', 'ticket', 'E-2', 'bruto_kg', 60000, 'humedad_pct', 12.4, 'impurezas_pct', 1.5)) as b2 \gset
select public.registrar_entrada_recepcion(jsonb_build_object('proveedor_id', :'prov', 'producto_id', :'soya', 'silo_id', :'silo',
  'placa', '2303-AAA', 'guia', '1001014', 'ticket', 'E-3', 'bruto_kg', 60000, 'humedad_pct', 12.4, 'impurezas_pct', 1.0)) as b3 \gset
select public.registrar_salida_recepcion(:'b1', '{"tara_kg":9760,"ticket":"S-1","confirmar_alertas":true}') \gset
select public.registrar_salida_recepcion(:'b2', '{"tara_kg":12290,"ticket":"S-2","confirmar_alertas":true}') \gset
select public.registrar_salida_recepcion(:'b3', '{"tara_kg":11400,"ticket":"S-3","confirmar_alertas":true}') \gset
reset role;
select pg_temp.verificar((select neto_kg = 50240 and grado = 99.30 and neto_kg - descuento_kg = 49888 and descuento_humedad_pct = 0.70
                                 and descuento_impurezas_pct = 0 and decision = 'aceptada' and castigos ->> 'humedad' = '0.70'
                            from public.recepciones_planta where id = :'b1'), 'boleta 1001553: grado 99,30 y 49.888 kg');
select pg_temp.verificar((select neto_kg = 47710 and grado = 99.50 and neto_kg - descuento_kg = 47471 from public.recepciones_planta where id = :'b2'),
  'boleta 1000978: grado 99,50 y 47.471 kg');
select pg_temp.verificar((select neto_kg = 48600 and grado = 100 and descuento_kg = 0 from public.recepciones_planta where id = :'b3'),
  'boleta 1001014: grado 100 y 48.600 kg');
select pg_temp.verificar((select l.saldo_kg = 50240 from public.recepciones_planta r join public.lotes_producidos l on l.id = r.lote_id where r.id = :'b1'),
  'el lote entra con el neto físico (el castigo no baja el saldo)');
select pg_temp.verificar((select descuentos_version_id is not null from public.recepciones_planta where id = :'b1'), 'la recepción guarda la versión de la tabla');

-- Ejemplo del diseño: neto 24.240, H 15,2 · I 2,4 · dañado 9,0 → grado 95,90 y 23.246 kg.
set role authenticated;
select public.registrar_entrada_recepcion(jsonb_build_object('proveedor_id', :'prov', 'producto_id', :'soya', 'silo_id', :'silo',
  'placa', '2345-KLM', 'guia', 'G-004512', 'ticket', 'TB-018734', 'bruto_kg', 38420, 'humedad_pct', 15.2, 'impurezas_pct', 2.4,
  'danado_pct', 9, 'inmaduro_pct', 0.3, 'partido_pct', 6, 'olor', 'normal', 'insectos_vivos', false)) as d1 \gset
select public.registrar_salida_recepcion(:'d1', '{"tara_kg":14180,"ticket":"TB-018741"}') \gset
reset role;
select pg_temp.verificar((select grado = 95.90 and neto_kg - descuento_kg = 23246 and inmaduro_pct = 0.3 and partido_pct = 6 and olor = 'normal'
                            from public.recepciones_planta where id = :'d1'), 'ejemplo del diseño: grado 95,90 y 23.246 kg');

-- Sobre el máximo: no se acepta sin condición.
set role authenticated;
select public.registrar_entrada_recepcion(jsonb_build_object('proveedor_id', :'prov', 'producto_id', :'soya', 'silo_id', :'silo',
  'placa', '2304-AAA', 'guia', 'G-4', 'ticket', 'E-4', 'bruto_kg', 40000, 'humedad_pct', 12, 'impurezas_pct', 1, 'danado_pct', 27)) as m1 \gset
select pg_temp.verificar((select public.problemas_recepcion(:'m1') = '[{"tipo":"maximo","rubro":"danado"}]'), 'dañado 27: problema «sobre su máximo»');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_salida_recepcion(%L, '{"tara_kg":15000,"ticket":"S-4"}')$$, :'m1'))
  like '%dañado sobre su máximo%', 'sobre el máximo no se acepta sin condición');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_salida_recepcion(%L, '{"tara_kg":15000,"ticket":"S-4","decision":"condicion","motivo":"Industria con castigo pactado"}')$$, :'m1'))
  like '%quién autoriza%', 'con condición pide quién autoriza');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_salida_recepcion(%L, '{"tara_kg":15000,"ticket":"S-4","decision":"condicion","autoriza":"%s","motivo":"Industria"}')$$, :'m1', :'com'))
  like '%quién autoriza%', 'comercial no autoriza');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_salida_recepcion(%L, '{"tara_kg":15000,"ticket":"S-4","decision":"condicion","autoriza":"%s","motivo":"no"}')$$, :'m1', :'ger'))
  like '%motivo%', 'con condición pide el motivo');
select public.registrar_salida_recepcion(:'m1', jsonb_build_object('tara_kg', 15000, 'ticket', 'S-4', 'decision', 'condicion', 'autoriza', :'ger',
  'motivo', 'Dañado 27 %: se acepta para industria con castigo pactado')) \gset
reset role;
select pg_temp.verificar((select estado = 'cerrada' and decision = 'condicion' and decision_autoriza = :'ger' and lote_id is not null
                                 and grado = 90.50 and problemas = '[{"tipo":"maximo","rubro":"danado"}]'
                            from public.recepciones_planta where id = :'m1'), 'aceptada con condición: lote, quién autorizó y el problema');

-- Lista de quién autoriza (producción la ve aunque no lea la tabla de usuarios).
set role authenticated;
select pg_temp.verificar((select count(*) filter (where id = :'ger' and perfil = 'Gerencia') = 1 and count(*) filter (where id = :'com') = 0
                            from public.autorizan_recepcion()), 'autorizan: gerencia sí, comercial no');
reset role;

-- Insectos vivos: se rechaza sin tara; no crea lote ni inventario y no se anula.
set role authenticated;
select public.registrar_entrada_recepcion(jsonb_build_object('proveedor_id', :'prov', 'producto_id', :'soya', 'silo_id', :'silo',
  'placa', '2305-AAA', 'guia', 'G-5', 'ticket', 'E-5', 'bruto_kg', 40000, 'humedad_pct', 12, 'impurezas_pct', 1, 'insectos_vivos', true)) as r1 \gset
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_salida_recepcion(%L, '{"tara_kg":15000,"ticket":"S-5"}')$$, :'r1'))
  like '%insectos vivos%', 'insectos vivos: no se acepta sin condición');
select public.registrar_salida_recepcion(:'r1', jsonb_build_object('decision', 'rechazar', 'autoriza', :'pro', 'motivo', 'Gorgojo vivo en la muestra')) \gset
select pg_temp.verificar((select public.registrar_salida_recepcion(:'r1', '{"tara_kg":15000,"ticket":"S-9"}') = :'r1'), 'rechazo repetido: devuelve la misma');
reset role;
select pg_temp.verificar((select estado = 'rechazada' and decision = 'rechazada' and lote_id is null and tara_kg is null and descuento_kg = 0
                                 and salida_en is not null and decision_motivo = 'Gorgojo vivo en la muestra'
                            from public.recepciones_planta where id = :'r1'), 'rechazada: sin lote ni tara');
select pg_temp.verificar((select count(*) = 0 from public.recepciones_planta where placa = '2305-AAA' and estado = 'en_planta'), 'el camión rechazado ya no está en planta');
select set_config('request.jwt.claims', json_build_object('sub', :'ger', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.anular_recepcion(%L, 'prueba')$$, :'r1')) like '%rechazado%', 'una recepción rechazada no se anula');
reset role;

-- Rubro obligatorio de la tabla: la entrada lo exige.
update public.castigos_recepcion set obligatorio = true where producto_id = :'soya' and rubro = 'danado';
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_entrada_recepcion('{"proveedor_id":"%s","producto_id":"%s","silo_id":"%s","placa":"2306-AAA","guia":"G-6","ticket":"E-6","bruto_kg":40000,"humedad_pct":12,"impurezas_pct":1}')$$,
  :'prov', :'soya', :'silo')) like '%grano dañado%obligatorio%', 'rubro obligatorio: la entrada lo pide');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_entrada_recepcion('{"proveedor_id":"%s","producto_id":"%s","silo_id":"%s","placa":"2306-AAA","guia":"G-6","ticket":"E-6","bruto_kg":40000,"humedad_pct":12,"impurezas_pct":1,"danado_pct":1,"partido_pct":140}')$$,
  :'prov', :'soya', :'silo')) like '%de 0 a 100%', 'los rubros van de 0 a 100 %');
reset role;
update public.castigos_recepcion set obligatorio = false where producto_id = :'soya' and rubro = 'danado';

-- Volver a rangos borra los castigos (un solo método).
set role authenticated;
select public.guardar_descuentos_recepcion(:'soya', '{"humedad":[{"desde":13.1,"pct":0.5}],"impurezas":[],"lineas":[]}');
reset role;
select pg_temp.verificar((select count(*) = 0 from public.castigos_recepcion where producto_id = :'soya')
                         and (select count(*) = 1 from public.descuentos_recepcion where producto_id = :'soya'), 'con rangos no quedan castigos');
select pg_temp.verificar(public.grado_recepcion(:'soya', '{"humedad":15}') is null, 'sin castigos: grado nulo (se usa la tabla de rangos)');

-- Permisos.
select pg_temp.verificar(not has_table_privilege('anon', 'public.castigos_recepcion', 'select'), 'anon no lee castigos');
select pg_temp.verificar(not has_function_privilege('anon', 'public.grado_recepcion(uuid, jsonb)', 'execute'), 'anon no calcula grado');
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.autoriza_recepcion(uuid)', 'execute'), 'autoriza_recepcion es interna');

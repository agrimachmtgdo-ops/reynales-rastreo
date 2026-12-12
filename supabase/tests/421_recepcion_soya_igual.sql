-- Fase 0 · D · Después de la migración: la soya se recibe exactamente igual que antes.
--   * las recepciones que ya existían quedan igual (solo «soya» pasa a «materia_prima»),
--   * los tipos de proveedor «soya» pasan a «materia_prima»,
--   * el mismo escenario de 420, corrido con las funciones nuevas («B»), da los mismos pesos, descuentos,
--     grado, decisión, alertas, estado y lote que con las funciones de hoy («A»).
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(cond boolean, msg text) returns void language plpgsql as $$
begin
  if cond is not true then raise exception 'FALLÓ: %', msg; end if;
  raise notice 'ok - %', msg;
end $$;

-- Recepciones existentes.
select pg_temp.verificar(
  not exists (select 1 from prueba420.filas_antes a left join public.recepciones_planta r on r.id = a.id
               where r.id is null
                  or r.tipo is distinct from case a.tipo when 'soya' then 'materia_prima' else a.tipo end
                  or (to_jsonb(r) - array['tipo', 'pesaje', 'sacos', 'clase_id', 'calidad']) <> a.fila),
  'las recepciones que ya existían no cambian (solo el tipo soya pasa a materia prima)');
select pg_temp.verificar(
  not exists (select 1 from public.recepciones_planta r join prueba420.filas_antes a using (id)
               where r.pesaje <> 'camion' or r.sacos is not null or r.clase_id is not null or r.calidad <> '{}'),
  'las recepciones existentes quedan como camión, sin sacos, sin clase y sin rubros extra');
select pg_temp.verificar(
  (select count(*) from prueba420.filas_antes) = (select count(*) from public.recepciones_planta r join prueba420.filas_antes a using (id))
  and not exists (select 1 from public.recepciones_planta where tipo = 'soya'),
  'ninguna recepción se borra y ya no queda el tipo «soya»');
select pg_temp.verificar(
  not exists (select 1 from prueba420.tipos_proveedor_antes a join public.tipos_proveedor t using (id)
               where t.recepcion is distinct from case a.recepcion when 'soya' then 'materia_prima' else a.recepcion end),
  'los tipos de proveedor de soya pasan a materia prima; los demás igual');

-- La soya conserva sus rubros y sus clases.
select pg_temp.verificar(
  (select array_agg(rubro order by orden) from public.rubros_recepcion where producto_id = prueba420.id('s_cas'))
    = array['humedad', 'impurezas', 'danado', 'inmaduro', 'partido', 'calor', 'otros_colores', 'enfermedades'],
  'la soya tiene los mismos rubros de hoy, en el mismo orden');
select pg_temp.verificar(
  (select bool_and(obligatorio) = false from public.rubros_recepcion where producto_id = prueba420.id('s_cas') and rubro not in ('humedad', 'impurezas'))
  and (select bool_and(obligatorio) from public.rubros_recepcion where producto_id = prueba420.id('s_cas') and rubro in ('humedad', 'impurezas')),
  'humedad e impurezas obligatorias para la soya; los demás rubros, opcionales');
select pg_temp.verificar(
  (select tope_alerta from public.rubros_recepcion where producto_id = prueba420.id('s_des') and rubro = 'humedad') = 18
  and (select tope_alerta from public.rubros_recepcion where producto_id = prueba420.id('s_des') and rubro = 'impurezas') = 4,
  'los topes de alerta que ya tenía el producto pasan a sus rubros');
select pg_temp.verificar(
  (select array_agg(rubro order by orden) from public.rubros_recepcion where producto_id = prueba420.id('adi')) = array['humedad', 'impurezas']
  and (select obligatorio from public.rubros_recepcion where producto_id = prueba420.id('adi') and rubro = 'humedad')
  and not (select obligatorio from public.rubros_recepcion where producto_id = prueba420.id('adi') and rubro = 'impurezas'),
  'el aditivo pide humedad y deja impurezas opcional, como hoy');
select pg_temp.verificar(
  not exists (select 1 from public.productos p where p.clase_tamano is not null
                and (select count(*) from public.clases_producto c where c.producto_id = coalesce(p.producto_base_id, p.id)
                      and c.codigo in ('C-1', 'C-2', 'C-3')) <> 3),
  'cada producto con clase de tamaño tiene en su catálogo las clases C-1, C-2 y C-3');

-- Corrida B con las funciones nuevas.
select id as pro from prueba420.datos where clave = 'pro' \gset
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select prueba420.escenario('B') as ids \gset
select prueba420.rechazos('B') as rechazos \gset
reset role;
insert into prueba420.resultados values ('B_rechazos', :'rechazos');
insert into prueba420.resultados
select 'B', jsonb_object_agg(k, prueba420.resultado(v::uuid)) from jsonb_each_text(:'ids') e (k, v);
insert into prueba420.resultados values ('B_tipos', (select jsonb_object_agg(k, (select tipo from public.recepciones_planta where id = v::uuid))
                                                     from jsonb_each_text(:'ids') e (k, v)));

select pg_temp.verificar(
  (select count(*) from jsonb_object_keys((select res from prueba420.resultados where corrida = 'B'))) = 15,
  'el escenario B registró los 15 casos');
-- Diferencias caso por caso (debe salir vacío).
select k || ': ' || a.v::text || ' ≠ ' || b.v::text
  from jsonb_each((select res from prueba420.resultados where corrida = 'A')) a (k, v)
  join jsonb_each((select res from prueba420.resultados where corrida = 'B')) b (k, v) using (k)
 where a.v <> b.v;
select pg_temp.verificar(
  (select res from prueba420.resultados where corrida = 'A') = (select res from prueba420.resultados where corrida = 'B'),
  'la soya y los aditivos dan los mismos pesos, descuentos, grado, decisión, alertas, estado y lote que antes');
select pg_temp.verificar(
  (select res from prueba420.resultados where corrida = 'B_tipos')
    = (select jsonb_object_agg(k, case v #>> '{}' when 'soya' then 'materia_prima' else v #>> '{}' end)
         from jsonb_each((select res from prueba420.resultados where corrida = 'A_tipos')) e (k, v)),
  'el tipo de cada recepción es el mismo, con «materia_prima» donde antes decía «soya»');

-- Rechazos de validación: los mismos, con el mismo mensaje. El único cambio de texto, documentado, es que el
-- rubro obligatorio de la tabla de castigos dice «este producto» en vez de «este tipo de soya».
select k || ': «' || (a.v #>> '{}') || '» ≠ «' || (b.v #>> '{}') || '»'
  from jsonb_each((select res from prueba420.resultados where corrida = 'A_rechazos')) a (k, v)
  join jsonb_each((select res from prueba420.resultados where corrida = 'B_rechazos')) b (k, v) using (k)
 where replace(a.v #>> '{}', 'este tipo de soya', 'este producto') <> b.v #>> '{}';
select pg_temp.verificar(
  (select jsonb_object_agg(k, replace(v, 'este tipo de soya', 'este producto'))
     from jsonb_each_text((select res from prueba420.resultados where corrida = 'A_rechazos')) e (k, v))
    = (select res from prueba420.resultados where corrida = 'B_rechazos'),
  'la soya se rechaza en los mismos casos y con los mismos mensajes (humedad 4,9, impurezas vacías o 20,5, rubro obligatorio, aceptar con problemas, 100,04 y −1 %); 30,04 % de humedad sigue valiendo 30,0 %');

-- La tabla de castigos de la soya se guarda igual con la función nueva: mismos tramos, máximos y redondeo,
-- y la misma foto de versión; y se rechaza en los mismos casos, con los mismos mensajes (el del aditivo dice
-- «materia prima» en vez de «soya (materia prima)»).
\set tabla_sc '{"castigos":[{"rubro":"humedad","tramos":[{"desde":13,"relacion":1}],"maximo":25,"obligatorio":true},{"rubro":"impurezas","tramos":[{"desde":1,"relacion":1}],"maximo":15,"obligatorio":true},{"rubro":"danado","tramos":[{"desde":8,"relacion":0.5}],"maximo":25},{"rubro":"inmaduro","tramos":[{"desde":3,"relacion":0.5},{"desde":5,"relacion":1}],"maximo":10},{"rubro":"partido","tramos":[{"desde":15,"relacion":0.25}],"maximo":30},{"rubro":"calor","tramos":[{"desde":0.5,"relacion":1}],"maximo":5}],"lineas":[]}'
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select prueba420.errores_tabla() as errores_tabla \gset
select public.guardar_descuentos_recepcion(prueba420.id('s_cas'), :'tabla_sc');
reset role;
insert into prueba420.resultados values ('B_errores_tabla', :'errores_tabla');
select pg_temp.verificar(
  not exists (
    (select producto_id, rubro, tramos, maximo, obligatorio from prueba420.castigos_antes where producto_id = prueba420.id('s_cas'))
    except
    (select producto_id, rubro, tramos::text, maximo::text, obligatorio from public.castigos_recepcion where producto_id = prueba420.id('s_cas')))
  and (select count(*) from prueba420.castigos_antes where producto_id = prueba420.id('s_cas'))
      = (select count(*) from public.castigos_recepcion where producto_id = prueba420.id('s_cas')),
  'guardar de nuevo la tabla de castigos de la soya da exactamente los mismos tramos y máximos (25.0 sigue siendo 25.0)');
select pg_temp.verificar(
  (select datos from public.descuentos_recepcion_versiones where producto_id = prueba420.id('s_cas') order by version desc limit 1)
    = (select datos from public.descuentos_recepcion_versiones where producto_id = prueba420.id('s_cas') order by version desc offset 1 limit 1),
  'y la nueva versión de la tabla es igual a la anterior');
select k || ': «' || (a.v #>> '{}') || '» ≠ «' || (b.v #>> '{}') || '»'
  from jsonb_each((select res from prueba420.resultados where corrida = 'A_errores_tabla')) a (k, v)
  join jsonb_each((select res from prueba420.resultados where corrida = 'B_errores_tabla')) b (k, v) using (k)
 where replace(a.v #>> '{}', 'la soya (materia prima)', 'la materia prima') <> b.v #>> '{}';
select pg_temp.verificar(
  (select jsonb_object_agg(k, replace(v, 'la soya (materia prima)', 'la materia prima'))
     from jsonb_each_text((select res from prueba420.resultados where corrida = 'A_errores_tabla')) e (k, v))
    = (select res from prueba420.resultados where corrida = 'B_errores_tabla'),
  'la tabla de castigos de la soya se rechaza en los mismos casos y con los mismos mensajes');

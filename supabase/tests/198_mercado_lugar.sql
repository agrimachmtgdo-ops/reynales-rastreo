-- Precios → Mercado · M4b: mercado solo de Desaguadero y comparación por lugar.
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
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text) to authenticated, anon, service_role;

select pg_temp.verificar(public.mercado_norm('R. Trading S.A.') = 'RTRADINGSA', 'normaliza nombres para comparar marca e importador');

-- Lugares, producto, precios por lugar, tarifa y tipo de cambio.
select id as pe from public.ubicaciones where pais = 'PE' and nombre = 'Desaguadero (Perú)' \gset
select public.lugar_precio_habitual('FOB') as bo \gset
select public.lugar_precio_habitual('FCA') as fab \gset
select id as puno from public.ubicaciones where nombre = 'Puno' \gset
insert into auth.users (email) values ('adm198@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
insert into public.productos (nombre, presentacion) values ('Harina 198', 'Sacos de 50 kg') returning id as prod \gset
update public.mercado_subpartidas set producto_id = :'prod' where subpartida = '1208100000';
insert into public.precios_referencia (producto_id, incoterm, lugar_id, precio_lista, precio_piso, vigente_desde) values
  (:'prod', 'CPT', :'pe', 510, 505, current_date - 10),
  (:'prod', 'CPT', :'puno', 560, 550, current_date - 10),
  (:'prod', 'FOB', :'bo', 505, 500, current_date - 10),
  (:'prod', 'FCA', :'fab', 400, 395, current_date - 10),
  (:'prod', 'FCA', :'puno', 420, 410, current_date - 10);
delete from public.tipos_cambio where fecha >= current_date - 30;
insert into public.tipos_cambio (fecha, bs_por_usd) values (current_date - 1, 7);
insert into public.tarifas_ruta (origen_id, hasta_id, tarifa, tarifa_tipo, moneda, vigente_desde)
  values (:'fab', :'bo', 700, 'tonelada', 'BOB', current_date - 30);

-- Flete por tonelada: 700 Bs/t ÷ 7 = 100 USD/t; por viaje se divide entre 29 t; sin tarifa, vacío.
select set_config('request.jwt.claims', '{"role":"service_role"}', false) \g /dev/null
set role service_role;
select pg_temp.verificar((public.mercado_flete_t(:'fab', :'bo', current_date) ->> 'usd_t')::numeric = 100, 'flete por tonelada en USD');
select pg_temp.verificar(public.mercado_flete_t(:'puno', :'bo', current_date) is null, 'sin tarifa no hay flete');
select pg_temp.verificar((public.mercado_flete_t(:'bo', :'bo', current_date) ->> 'usd_t')::numeric = 0, 'en la frontera el flete es 0');
reset role;
insert into public.tarifas_ruta (origen_id, hasta_id, tarifa, tarifa_tipo, moneda, vigente_desde)
  values (:'puno', :'pe', 20300, 'viaje', 'BOB', current_date - 30) returning id as t_viaje \gset
set role service_role;
select pg_temp.verificar((public.mercado_flete_t(:'puno', :'pe', current_date) ->> 'usd_t')::numeric = 100, 'por viaje: 20.300 Bs ÷ 29 t ÷ 7');
reset role;
delete from public.tarifas_ruta where id = :'t_viaje';
set role anon;
select pg_temp.verificar(pg_temp.error_de(format('select public.mercado_flete_t(%L, %L, current_date)', :'fab', :'bo')) like '%permission denied%',
  'anónimo no consulta fletes');
reset role;

-- SUNAT, dos semanas de 2031 (más recientes que cualquier otra prueba):
--  11 competencia FCA Santa Cruz 100 t a 480 (CIF 490) · 12 competencia CPT Desaguadero 100 t a 500 (CIF 510)
--  13 CPT Lima (otro destino) · 14 marca = importador · 15 Reynales CPT Desaguadero 50 t a 520 (CIF 530)
--  16 atípico (700, 40 % sobre la mediana) · 17 precio imposible.
set role service_role;
select public.mercado_guardar_importaciones('ma-198.zip', '[
  {"aduana":"262","anio":"31","numero":"000011","serie":1,"fecha_numeracion":"2031-03-04","importador_ruc":"20100000011",
   "importador":"MOLINO UNO","subpartida":"1208100000","fob_usd":48000,"flete_usd":1000,"seguro_usd":0,"peso_neto_kg":100000},
  {"aduana":"262","anio":"31","numero":"000012","serie":1,"fecha_numeracion":"2031-03-11","importador_ruc":"20100000012",
   "importador":"MOLINO DOS","subpartida":"1208100000","fob_usd":50000,"flete_usd":1000,"seguro_usd":0,"peso_neto_kg":100000},
  {"aduana":"262","anio":"31","numero":"000013","serie":1,"fecha_numeracion":"2031-03-11","importador_ruc":"20100000013",
   "importador":"R. TRADING S.A.","subpartida":"1208100000","fob_usd":22500,"flete_usd":2500,"seguro_usd":0,"peso_neto_kg":50000},
  {"aduana":"262","anio":"31","numero":"000014","serie":1,"fecha_numeracion":"2031-03-11","importador_ruc":"20100000014",
   "importador":"ALIMENTOS SOL S.A.C.","subpartida":"1208100000","fob_usd":20000,"flete_usd":500,"seguro_usd":0,"peso_neto_kg":50000},
  {"aduana":"262","anio":"31","numero":"000015","serie":1,"fecha_numeracion":"2031-03-11","importador_ruc":"20100000015",
   "importador":"CLIENTE NUESTRO","subpartida":"1208100000","fob_usd":26000,"flete_usd":500,"seguro_usd":0,"peso_neto_kg":50000},
  {"aduana":"262","anio":"31","numero":"000016","serie":1,"fecha_numeracion":"2031-03-11","importador_ruc":"20100000016",
   "importador":"MOLINO TRES","subpartida":"1208100000","fob_usd":35000,"flete_usd":500,"seguro_usd":0,"peso_neto_kg":50000},
  {"aduana":"262","anio":"31","numero":"000017","serie":1,"fecha_numeracion":"2031-03-11","importador_ruc":"20100000017",
   "importador":"DUDOSO","subpartida":"1208100000","fob_usd":9000,"flete_usd":0,"seguro_usd":0,"peso_neto_kg":1000}]'::jsonb) \g /dev/null
select public.mercado_guardar_items('mb-198.zip', '[
  {"aduana":"262","anio":"31","numero":"000011","sec_proveedor":1,"sec_factura":1,"item":"1","fecha_numeracion":"2031-03-04",
   "subpartida":"1208100000","marca":"CAICO","cantidad":100,"unidad":"TM","fob_item_usd":48000,"incoterm":"FCA","lugar_entrega":"SANTA CRUZ-4"},
  {"aduana":"262","anio":"31","numero":"000012","sec_proveedor":1,"sec_factura":1,"item":"1","fecha_numeracion":"2031-03-11",
   "subpartida":"1208100000","marca":"GRAN ALIMENTO","cantidad":100,"unidad":"TM","fob_item_usd":50000,"incoterm":"CPT","lugar_entrega":"DESAGUADERO-4"},
  {"aduana":"262","anio":"31","numero":"000013","sec_proveedor":1,"sec_factura":1,"item":"1","fecha_numeracion":"2031-03-11",
   "subpartida":"1208100000","marca":"R TRADING","cantidad":50,"unidad":"TM","fob_item_usd":22500,"incoterm":"CPT","lugar_entrega":"LIMA-1"},
  {"aduana":"262","anio":"31","numero":"000014","sec_proveedor":1,"sec_factura":1,"item":"1","fecha_numeracion":"2031-03-11",
   "subpartida":"1208100000","marca":"Alimentos Sol","cantidad":50,"unidad":"TM","fob_item_usd":20000,"incoterm":"FCA","lugar_entrega":"SANTA CRUZ-4"},
  {"aduana":"262","anio":"31","numero":"000015","sec_proveedor":1,"sec_factura":1,"item":"1","fecha_numeracion":"2031-03-11",
   "subpartida":"1208100000","marca":"Reynales","cantidad":50,"unidad":"TM","fob_item_usd":26000,"incoterm":"CPT","lugar_entrega":"DESAGUADEROPERU-4"},
  {"aduana":"262","anio":"31","numero":"000016","sec_proveedor":1,"sec_factura":1,"item":"1","fecha_numeracion":"2031-03-11",
   "subpartida":"1208100000","marca":"XYZ","cantidad":50,"unidad":"TM","fob_item_usd":35000,"incoterm":"FCA","lugar_entrega":"SANTA CRUZ-4"}]'::jsonb) \g /dev/null
select public.mercado_resumen() as r \gset
reset role;

select pg_temp.verificar((:'r'::jsonb ->> 'version')::int = 2 and (:'r'::jsonb ->> 'hasta') = '2031-03-11', 'resumen versión 2 hasta el último dato');
select pg_temp.verificar((:'r'::jsonb #>> '{parametros,desfase}') like '%2 a 6 semanas%', 'informa el desfase de la SUNAT');
-- Mercado: solo 11 y 12 (200 t). FOB ponderado 490, CIF 500, mediana FOB 490.
select pg_temp.verificar((select (v ->> 'fob_t')::numeric = 490 and (v ->> 'cif_t')::numeric = 500 and (v ->> 'toneladas')::numeric = 200
                                 and (v ->> 'fob_mediana')::numeric = 490 and (v ->> 'declaraciones')::int = 2
                            from jsonb_array_elements(:'r'::jsonb -> 'ventana') v),
  'el mercado deja fuera Lima, la marca del importador, el atípico, lo dudoso y lo propio');
select pg_temp.verificar((select (v ->> 'propia_fob_t')::numeric = 520 and (v ->> 'propia_cif_t')::numeric = 530
                            from jsonb_array_elements(:'r'::jsonb -> 'ventana') v), 'Reynales aparte: FOB 520 y CIF 530');
select pg_temp.verificar((select string_agg(x ->> 'motivo', ',' order by x ->> 'motivo') from jsonb_array_elements(:'r'::jsonb -> 'exclusiones') x)
  = 'atipico,dudoso,marca_importador,otro_destino', 'cada exclusión se informa con su motivo');
select pg_temp.verificar((select x ->> 'importadores' from jsonb_array_elements(:'r'::jsonb -> 'exclusiones') x where x ->> 'motivo' = 'otro_destino')
  = 'R. TRADING S.A.', 'la exclusión nombra al importador');
select pg_temp.verificar((select (s ->> 'fob_t_mercado')::numeric = 500 from jsonb_array_elements(:'r'::jsonb -> 'semanas') s
                           where s ->> 'semana' = '2031-03-10'), 'la semana muestra el FOB de la competencia');
select pg_temp.verificar((select t ->> 'sugerida' = 'sube' and (t ->> 'cambio_pct')::numeric = 4.2
                            from jsonb_array_elements(:'r'::jsonb -> 'tendencia') t), 'tendencia calculada: 500 frente a 480 = +4,2 %');
select pg_temp.verificar((select m ->> 'grupo' = 'otro_destino' and m ->> 'tipo_valor' like 'FOB SUNAT%'
                            from jsonb_array_elements(:'r'::jsonb -> 'marcas') m where m ->> 'marca' = 'R TRADING'),
  'la marca de Lima se marca como otro destino');

-- Comparación por lugar.
select (c ->> 'comparable')::numeric as cpt_comp, (c ->> 'diferencia_pct')::numeric as cpt_dif, c ->> 'estado' as cpt_est,
       (c ->> 'rango_base_min')::numeric as cpt_min
  from jsonb_array_elements(:'r'::jsonb -> 'comparacion') c where c ->> 'incoterm' = 'CPT' and c ->> 'lugar_id' = :'pe' \gset
select pg_temp.verificar(:'cpt_comp'::numeric = 510 and :'cpt_dif'::numeric = 2.0 and :'cpt_est' = 'ok', 'CPT Desaguadero (Perú) 510 frente al CIF 500: +2 %');
select pg_temp.verificar(:'cpt_min'::numeric = 505, 'el rango base nunca baja del piso');
select pg_temp.verificar((select c ->> 'estado' = 'no_comparable' from jsonb_array_elements(:'r'::jsonb -> 'comparacion') c
                           where c ->> 'incoterm' = 'CPT' and c ->> 'lugar_id' = :'puno'), 'CPT Puno no tiene punto de comparación');
select pg_temp.verificar((select c ->> 'punto_comparacion' = 'FOB' and (c ->> 'diferencia_pct')::numeric = 3.1
                            from jsonb_array_elements(:'r'::jsonb -> 'comparacion') c where c ->> 'incoterm' = 'FOB'),
  'FOB frontera 505 frente al FOB 490: +3,1 %');
select pg_temp.verificar((select c ->> 'punto_comparacion' = 'FOB_FLETE' and (c ->> 'comparable')::numeric = 500
                                 and (c ->> 'diferencia_pct')::numeric = 2.0 and (c #>> '{flete,usd_t}')::numeric = 100
                                 and (c ->> 'rango_base_min')::numeric = 395 and (c ->> 'rango_base_max')::numeric = 395
                            from jsonb_array_elements(:'r'::jsonb -> 'comparacion') c where c ->> 'incoterm' = 'FCA' and c ->> 'lugar_id' = :'fab'),
  'FCA fábrica 400 + flete 100 = 500 frente al FOB 490; rango base en FCA recortado al piso');
select pg_temp.verificar((select c ->> 'estado' = 'falta_tarifa' and c ->> 'diferencia_pct' is null
                            from jsonb_array_elements(:'r'::jsonb -> 'comparacion') c where c ->> 'incoterm' = 'FCA' and c ->> 'lugar_id' = :'puno'),
  'FCA sin tarifa queda como «falta tarifa»');
-- Lecturas del CPT.
select pg_temp.verificar((select (l #>> '{b,fob_diferencia_pct}')::numeric = 6.1 and (l #>> '{b,cif_diferencia_pct}')::numeric = 6.0
                                 and jsonb_array_length(l -> 'a') = 1
                            from jsonb_array_elements(:'r'::jsonb -> 'lecturas') l), 'lecturas a y b del CPT');
select pg_temp.verificar((select c ->> 'nivel' = 'baja' from jsonb_array_elements(:'r'::jsonb -> 'confianza_sugerida') c),
  'con 2 declaraciones la confianza sugerida es baja');

-- Guardado del análisis: versión, reemplazo y prueba.
set role service_role;
select public.mercado_guardar_analisis('{"semana_hasta":"2031-03-11","resumen":"v1","confianza":"media"}') as a1 \gset
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \g /dev/null
set role authenticated;
select public.mercado_revisar_analisis(:'a1', null);
reset role;
select set_config('request.jwt.claims', '{"role":"service_role"}', false) \g /dev/null
set role service_role;
select pg_temp.verificar(public.mercado_guardar_analisis('{"semana_hasta":"2031-03-11","resumen":"otra v1"}') = :'a1',
  'en la misma versión, uno revisado no se pisa');
select public.mercado_guardar_analisis('{"semana_hasta":"2031-03-11","resumen":"prueba v2","version":2,"prueba":true,"lecturas":{"cpt":"x"}}') as ap \gset
select pg_temp.verificar(:'ap' <> :'a1', 'la prueba se guarda aparte');
select pg_temp.verificar(public.mercado_guardar_analisis('{"semana_hasta":"2031-03-11","version":2,"error":"falló"}') = :'a1',
  'un error de la versión nueva no reemplaza un análisis útil');
select public.mercado_guardar_analisis('{"semana_hasta":"2031-03-11","resumen":"v2","version":2,"confianza":"baja"}') as a2 \gset
reset role;
select pg_temp.verificar((select estado from public.mercado_analisis where id = :'a1') = 'reemplazado', 'la versión 1 queda reemplazada');
select pg_temp.verificar((select estado = 'borrador' and version = 2 from public.mercado_analisis where id = :'a2'), 'la versión 2 queda en borrador');
select pg_temp.verificar((select estado = 'prueba' and lecturas ->> 'cpt' = 'x' from public.mercado_analisis where id = :'ap'), 'la prueba guarda sus lecturas');
select pg_temp.verificar((select count(*) = 1 from public.mercado_analisis where semana_hasta = '2031-03-11' and estado in ('borrador', 'revisado', 'error')),
  'un solo análisis vigente por semana');
select pg_temp.verificar(pg_temp.error_de($q$insert into public.mercado_analisis (semana_hasta, estado) values ('2031-03-11', 'borrador')$q$) like '%duplicate%',
  'no se pueden tener dos vigentes de la misma semana');

-- Limpieza: queda un análisis reemplazado y su versión 2 para la ida y vuelta de la reversión.
delete from public.mercado_analisis where id = :'ap';
delete from public.tarifas_ruta where origen_id = :'fab' and hasta_id = :'bo' and tarifa = 700;
delete from public.precios_referencia where producto_id = :'prod';

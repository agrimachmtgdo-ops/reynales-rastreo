-- Precios → Mercado (M2): indicadores, comparación con nuestros precios y borradores del análisis con IA.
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
create function pg_temp.como(usuario uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', usuario, 'role', 'authenticated')::text, false)
$$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text), pg_temp.como(uuid) to authenticated, anon, service_role;

insert into auth.users (email) values ('adm196@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('com196@reynales.test') returning id as com \gset
insert into auth.users (email) values ('alm196@reynales.test') returning id as alm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
update public.usuarios set activo = true, perfiles = '{almacen}' where id = :'alm';

-- Toneladas de un ítem.
select pg_temp.verificar(public.mercado_toneladas(116, 'TM') = 116, 'TM se toma tal cual');
select pg_temp.verificar(public.mercado_toneladas(28150, 'KG') = 28.15, 'más de 1.000 se toma como kilos');
select pg_temp.verificar(public.mercado_toneladas(28.403, 'KG') = 28.403, 'KG con 28,403 son toneladas (error de la SUNAT)');
select pg_temp.verificar(public.mercado_toneladas(0, 'TM') is null, 'sin cantidad → vacío');

-- Sin datos (la función entra con la clave de servicio: rol service_role en el JWT).
select set_config('request.jwt.claims', '{"role":"service_role"}', false) \g /dev/null
set role service_role;
select public.mercado_resumen() as r0 \gset
reset role;
select pg_temp.verificar((:'r0'::jsonb ->> 'hay_datos')::boolean = false, 'sin declaraciones el resumen lo dice');

-- Nuestro producto y precios vigentes.
insert into public.productos (nombre, presentacion) values ('Harina 196', 'Sacos de 50 kg') returning id as prod \gset
update public.mercado_subpartidas set producto_id = :'prod' where subpartida = '1208100000';
insert into public.precios_referencia (producto_id, incoterm, precio_lista, precio_piso, vigente_desde) values
  (:'prod', 'CPT', 510, 505, current_date - 10),
  (:'prod', 'FOB', 505, 500, current_date - 10),
  (:'prod', 'FCA', 400, 395, current_date - 10);

-- Mercado: dos semanas, una declaración propia (marca REYNALES) y una con precio imposible.
set role service_role;
select public.mercado_guardar_importaciones('ma-prueba.zip', '[
  {"aduana":"262","anio":"30","numero":"000001","serie":1,"fecha_numeracion":"2030-03-05","importador_ruc":"20100000001",
   "importador":"MOLINO UNO","subpartida":"1208100000","fob_usd":50000,"flete_usd":1000,"seguro_usd":0,"peso_neto_kg":100000},
  {"aduana":"262","anio":"30","numero":"000002","serie":1,"fecha_numeracion":"2030-03-12","importador_ruc":"20100000002",
   "importador":"MOLINO DOS","subpartida":"1208100000","fob_usd":46000,"flete_usd":1000,"seguro_usd":0,"peso_neto_kg":100000},
  {"aduana":"262","anio":"30","numero":"000003","serie":1,"fecha_numeracion":"2030-03-12","importador_ruc":"20100000003",
   "importador":"CLIENTE NUESTRO","subpartida":"1208100000","fob_usd":25000,"flete_usd":0,"seguro_usd":0,"peso_neto_kg":50000},
  {"aduana":"262","anio":"30","numero":"000004","serie":1,"fecha_numeracion":"2030-03-12","importador_ruc":"20100000004",
   "importador":"DUDOSO","subpartida":"1208100000","fob_usd":9000,"flete_usd":0,"seguro_usd":0,"peso_neto_kg":1000}]'::jsonb) \g /dev/null
select public.mercado_guardar_items('mb-prueba.zip', '[
  {"aduana":"262","anio":"30","numero":"000001","sec_proveedor":1,"sec_factura":1,"item":"1","fecha_numeracion":"2030-03-05",
   "subpartida":"1208100000","marca":"CAICO","cantidad":100,"unidad":"TM","fob_item_usd":50000,"incoterm":"FCA","lugar_entrega":"SANTA CRUZ-4"},
  {"aduana":"262","anio":"30","numero":"000002","sec_proveedor":1,"sec_factura":1,"item":"1","fecha_numeracion":"2030-03-12",
   "subpartida":"1208100000","marca":"GRAN ALIMENTO","cantidad":100000,"unidad":"KG","fob_item_usd":46000,"incoterm":"FCA","lugar_entrega":"SANTA CRUZ-3"},
  {"aduana":"262","anio":"30","numero":"000003","sec_proveedor":1,"sec_factura":1,"item":"1","fecha_numeracion":"2030-03-12",
   "subpartida":"1208100000","marca":"Reynales","cantidad":50,"unidad":"TM","fob_item_usd":25000,"incoterm":"CPT","lugar_entrega":"DESAGUADERO-4"}]'::jsonb) \g /dev/null
select public.mercado_resumen() as r \gset
reset role;

select pg_temp.verificar((:'r'::jsonb ->> 'hasta') = '2030-03-12', 'el resumen llega hasta el último dato');
select pg_temp.verificar(jsonb_array_length(:'r'::jsonb -> 'semanas') = 2, 'dos semanas de harina');
select pg_temp.verificar((:'r'::jsonb #>> '{dudosos,series}')::int = 1, 'la serie con precio imposible queda fuera');
select pg_temp.verificar((select (v ->> 'fob_t')::numeric = 480 and (v ->> 'cif_t')::numeric = 490 and (v ->> 'toneladas')::numeric = 200
                            from jsonb_array_elements(:'r'::jsonb -> 'ventana') v where v ->> 'subpartida' = '1208100000'),
  'mercado de la ventana sin la marca propia: FOB 480 y CIF 490 por t');
select pg_temp.verificar((select (v ->> 'propia_fob_t')::numeric = 500 and (v ->> 'propia_toneladas')::numeric = 50
                            from jsonb_array_elements(:'r'::jsonb -> 'ventana') v where v ->> 'subpartida' = '1208100000'),
  'la marca propia se muestra aparte');
select pg_temp.verificar((select (v ->> 'fca_competencia_t')::numeric = 480
                            from jsonb_array_elements(:'r'::jsonb -> 'ventana') v where v ->> 'subpartida' = '1208100000'),
  'FCA de la competencia (TM y KG llevados a toneladas)');
select pg_temp.verificar((select bool_and((m ->> 'propia')::boolean) from jsonb_array_elements(:'r'::jsonb -> 'marcas') m
                           where m ->> 'marca' = 'REYNALES'), 'la marca propia se reconoce sin importar mayúsculas');
select pg_temp.verificar((select m ->> 'lugar' = 'SANTA CRUZ' from jsonb_array_elements(:'r'::jsonb -> 'marcas') m
                           where m ->> 'marca' = 'GRAN ALIMENTO'), 'el lugar de entrega pierde el sufijo «-3»');
select pg_temp.verificar((select not (c ->> 'aviso')::boolean and (c ->> 'diferencia_pct')::numeric = 4.1
                            from jsonb_array_elements(:'r'::jsonb -> 'comparacion') c where c ->> 'incoterm' = 'CPT'),
  'CPT 510 frente a CIF 490: +4,1 %, sin aviso');
select pg_temp.verificar((select (c ->> 'aviso')::boolean and (c ->> 'diferencia_pct')::numeric = 5.2
                            from jsonb_array_elements(:'r'::jsonb -> 'comparacion') c where c ->> 'incoterm' = 'FOB'),
  'FOB 505 frente a FOB 480: +5,2 %, con aviso');
select pg_temp.verificar((select (c ->> 'aviso')::boolean and (c ->> 'diferencia_pct')::numeric = -16.7
                            from jsonb_array_elements(:'r'::jsonb -> 'comparacion') c where c ->> 'incoterm' = 'FCA'),
  'FCA 400 frente a FCA de la competencia 480: −16,7 %, con aviso');
select pg_temp.verificar((select count(*) from jsonb_array_elements(:'r'::jsonb -> 'importadores')) = 3,
  'importadores de la ventana (sin la serie dudosa)');

-- Quién ve el resumen.
set role authenticated;
select pg_temp.como(:'com');
select pg_temp.verificar(public.mercado_resumen() ->> 'hay_datos' = 'true', 'comercial ve el resumen');
select pg_temp.como(:'alm');
select pg_temp.verificar(public.mercado_resumen() is null, 'almacén no ve el resumen');
reset role;
set role anon;
select pg_temp.verificar(pg_temp.error_de('select public.mercado_resumen()') is not null, 'sin sesión no hay resumen');
reset role;

-- Borradores del análisis.
set role service_role;
select public.mercado_guardar_analisis('{"semana_hasta":"2030-03-12","modelo":"prueba","resumen":"Mercado estable.",
  "tendencia":"baja","competidores":[{"marca":"CAICO"}],"sugerencias":[{"incoterm":"FOB","precio_minimo":480,"precio_maximo":495}],
  "riesgos":["Poca muestra"],"confianza":"media","tokens_entrada":1000,"tokens_salida":500}'::jsonb) as a1 \gset
select public.mercado_guardar_analisis('{"semana_hasta":"2030-03-12","modelo":"prueba","resumen":"Rehecho.","tendencia":"estable"}'::jsonb) as a2 \gset
reset role;
select pg_temp.verificar(:'a1' = :'a2', 'rehacer la misma semana actualiza el borrador');
select pg_temp.verificar((select resumen = 'Rehecho.' and estado = 'borrador' from public.mercado_analisis where id = :'a1'), 'el borrador se rehízo');

set role authenticated;
select pg_temp.como(:'alm');
select pg_temp.verificar(pg_temp.error_de(format('select public.mercado_revisar_analisis(%L)', :'a1')) is not null, 'almacén no revisa');
select pg_temp.verificar((select count(*) from public.mercado_analisis) = 0, 'almacén no ve los análisis');
select pg_temp.como(:'com');
select pg_temp.verificar(pg_temp.error_de('insert into public.mercado_analisis (semana_hasta) values (''2030-01-01'')') is not null,
  'comercial no escribe análisis a mano');
select pg_temp.verificar(pg_temp.error_de('select public.mercado_guardar_analisis(''{"semana_hasta":"2030-01-01"}'')') is not null,
  'comercial no guarda análisis (solo la función)');
select public.mercado_revisar_analisis(:'a1', 'Visto en reunión') \g /dev/null
select pg_temp.verificar((select estado = 'revisado' and revisado_por = :'com' and comentario = 'Visto en reunión'
                            from public.mercado_analisis where id = :'a1'), 'comercial marca el análisis como revisado');
select pg_temp.verificar(pg_temp.error_de(format('select public.mercado_revisar_analisis(%L)', :'a1')) like '%borrador%',
  'un análisis revisado no se revisa dos veces');
reset role;

set role service_role;
select public.mercado_guardar_analisis('{"semana_hasta":"2030-03-12","resumen":"Pisado"}'::jsonb) \g /dev/null
select public.mercado_guardar_analisis('{"semana_hasta":"2030-03-19","error":"Falta la clave"}'::jsonb) as a3 \gset
reset role;
select pg_temp.verificar((select resumen = 'Rehecho.' from public.mercado_analisis where id = :'a1'), 'un análisis revisado no se pisa');
select pg_temp.verificar((select estado = 'error' from public.mercado_analisis where id = :'a3'), 'un fallo queda anotado como error');

-- Limpieza para las pruebas siguientes.
delete from public.mercado_analisis;
delete from public.mercado_items;
delete from public.mercado_importaciones;
update public.mercado_subpartidas set producto_id = null;
delete from public.productos where id = :'prod';

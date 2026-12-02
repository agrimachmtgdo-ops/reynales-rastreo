-- Almacén · Fase C1: identidad en puerta, talonarios, precintos sin repetir, muestra testigo y fotos del cierre.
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
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text), pg_temp.como(uuid) to authenticated, anon;

insert into auth.users (email) values ('alm137@reynales.test') returning id as alm \gset
update public.usuarios set activo = true, perfiles = '{almacen}' where id = :'alm';
insert into auth.users (email) values ('com137@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
insert into auth.users (email) values ('adm137@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
insert into public.clientes (razon_social, pais) values ('Cliente 137', 'BO') returning id as cli \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
select id as dst from public.ubicaciones where nombre = 'Puno' \gset
insert into public.transportistas (razon_social) values ('Trans 137') returning id as t1 \gset
select id as har from public.productos where nombre = 'Harina Integral' \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer 137') returning id as c1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1370ABC') returning id as v1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1371ABC') returning id as v2 \gset
insert into public.misiones (cliente_id, origen_id, destino_id, producto_id, factura)
  values (:'cli', :'fab', :'dst', :'har', 'F-137') returning id as m1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id)
  values (:'m1', :'t1', :'c1', :'v1') returning id as a1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id)
  values (:'m1', :'t1', :'c1', :'v2') returning id as a2 \gset

select pg_temp.como(:'alm');
set role authenticated;

-- Identidad en puerta
select pg_temp.verificar(pg_temp.error_de(format($$select public.verificar_identidad('%s', false, '', null)$$, :'a1')) like '%qué no coincide%', 'si no coincide hay que escribir qué');
select public.verificar_identidad(:'a1', false, 'Vino otro chofer: Pedro Quispe', null);
select pg_temp.verificar((select identidad_coincide = false and identidad_nota like 'Vino otro%' and llegada_fabrica is not null from public.asignaciones where id = :'a1'), 'queda la comprobación y la llegada a fábrica');
select pg_temp.verificar((select count(*) = 1 from public.eventos where asignacion_id = :'a1' and detalle ->> 'motivo' = 'identidad_no_coincide'), 'no coincide deja una alerta en la misión');
select pg_temp.verificar(pg_temp.error_de(format($$select public.verificar_identidad('%s', true, null, 'otra/ident-x.jpg')$$, :'a1')) like '%Foto no válida%', 'la foto del carnet debe ser de la misión');
select public.verificar_identidad(:'a1', true, null, :'m1' || '/ident-1.jpg');
select pg_temp.verificar((select identidad_coincide and identidad_foto = :'m1' || '/ident-1.jpg' from public.asignaciones where id = :'a1'), 'se puede corregir a «coinciden» con foto');

-- Talonarios
select public.registrar_talonario('a-', '004501', '004600', null, 'Caja 1') as tal \gset
select pg_temp.verificar(pg_temp.error_de($$select public.registrar_talonario('A-', '004590', '004700', null, null)$$) like '%Se cruza con el talonario A-004501 a A-004600%', 'no se cruzan dos talonarios del mismo prefijo');
select pg_temp.verificar(pg_temp.error_de($$select public.registrar_talonario('A1', '1', '10', null, null)$$) like '%prefijo%', 'el prefijo termina en letra o guion');
select pg_temp.verificar(pg_temp.error_de($$select public.registrar_talonario('', '1', '9000', null, null)$$) like '%5.000%', 'hasta 5.000 precintos por talonario');
select pg_temp.verificar((select siguiente = 'A-004501' and total = 100 and usados = 0 from public.resumen_talonarios() where id = :'tal'), 'el resumen da el siguiente número libre');

-- Inspección aprobada de los dos camiones
select public.registrar_inspeccion(x, (select jsonb_object_agg(k, true) from jsonb_object_keys(public.puntos_inspeccion()) k), null, 'aprobado', null, '{}')
  from unnest(array[:'a1', :'a2']::uuid[]) x;

-- Cierre con dos precintos y muestra
select public.sugerir_codigo_muestra() as mt \gset
select pg_temp.verificar(:'mt' ~ '^MT-[0-9]{6}-01$', 'código de muestra sugerido MT-AAMMDD-01');
select public.cerrar_carga(:'a1', '[{"numero":"a-004501","posicion":"puerta"},{"numero":" A-004502 ","posicion":"lona"}]', :'mt', null, null);
select pg_temp.verificar((select precinto = 'A-004501,A-004502' and fin_carga is not null and muestra_codigo = :'mt' from public.asignaciones where id = :'a1'), 'cierra con la lista de precintos y la muestra');
select pg_temp.verificar((select count(*) = 2 from public.precintos where asignacion_id = :'a1' and talonario_id = :'tal' and estado = 'colocado'), 'los precintos quedan en su talonario');
select pg_temp.verificar((select count(*) = 0 from public.eventos where asignacion_id = :'a1' and detalle ->> 'motivo' in ('precinto_fuera_talonario', 'sin_muestra_testigo')), 'sin alertas si todo está en regla');
select pg_temp.verificar((select siguiente = 'A-004503' and usados = 2 from public.resumen_talonarios() where id = :'tal'), 'el siguiente libre avanza');
select pg_temp.verificar(public.sugerir_codigo_muestra() ~ '-02$', 'la siguiente muestra del día es la 02');

-- Un número repetido no se deja guardar nunca
select pg_temp.verificar(pg_temp.error_de(format($$select public.cerrar_carga('%s', '[{"numero":"A-004501"}]', null)$$, :'a2')) like '%ya se usó en el camión 1370ABC%', 'precinto usado en otro camión: no se guarda');
select pg_temp.verificar(pg_temp.error_de(format($$select public.cerrar_carga('%s', '[{"numero":"B1"},{"numero":"B2"},{"numero":"B3"},{"numero":"B4"},{"numero":"B5"}]', null)$$, :'a2')) like '%Hasta 4%', 'hasta 4 precintos por camión');
select pg_temp.verificar(pg_temp.error_de(format($$select public.cerrar_carga('%s', '[{"numero":"B1"},{"numero":"b1"}]', null)$$, :'a2')) like '%dos veces%', 'el mismo número dos veces en la lista');
select pg_temp.verificar(pg_temp.error_de(format($$select public.cerrar_carga('%s', '[{"numero":"B1","posicion":"techo"}]', null)$$, :'a2')) like '%Posición%', 'posición válida');
select pg_temp.verificar(pg_temp.error_de(format($$select public.cerrar_carga('%s', '[{"numero":"B1"}]', '%s')$$, :'a2', :'mt')) like '%ya está registrada en otro camión%', 'la muestra no se repite');

-- Fuera de talonario y sin muestra: se cierra con alertas
select public.cerrar_carga(:'a2', '[{"numero":"X-999","posicion":"otro"}]', null);
select pg_temp.verificar((select count(*) = 1 from public.eventos where asignacion_id = :'a2' and detalle ->> 'motivo' = 'precinto_fuera_talonario'), 'precinto fuera de los talonarios: alerta');
select pg_temp.verificar((select count(*) = 1 from public.eventos where asignacion_id = :'a2' and detalle ->> 'motivo' = 'sin_muestra_testigo'), 'cierre sin muestra: alerta');

-- Corregir: el precinto quitado se anula y no vuelve a usarse
select public.cerrar_carga(:'a1', '[{"numero":"A-004501","posicion":"puerta"}]', :'mt');
select pg_temp.verificar((select estado = 'anulado' and motivo_anulacion like 'Quitado%' from public.precintos where numero = 'A-004502'), 'el precinto quitado al corregir queda anulado');
select pg_temp.verificar((select precinto = 'A-004501' from public.asignaciones where id = :'a1'), 'la lista del camión se actualiza');
select pg_temp.verificar(pg_temp.error_de(format($$select public.cerrar_carga('%s', '[{"numero":"A-004502"}]', null)$$, :'a2')) like '%fue anulado%', 'un número anulado no se vuelve a usar');

-- Anular un precinto roto que nunca se puso
select public.anular_precinto('a-004503', 'Se rompió al ponerlo', :'a2');
select pg_temp.verificar((select estado = 'anulado' and talonario_id = :'tal' and asignacion_id = :'a2' from public.precintos where numero = 'A-004503'), 'precinto roto registrado como anulado');
select pg_temp.verificar((select usados = 1 and anulados = 2 and siguiente = 'A-004504' from public.resumen_talonarios() where id = :'tal'), 'resumen: 1 usado, 2 anulados');
select pg_temp.verificar(pg_temp.error_de($$select public.anular_precinto('A-004503', 'Otra vez', null)$$) like '%ya está anulado%', 'no se anula dos veces');
select pg_temp.verificar(pg_temp.error_de($$select public.anular_precinto('A-004509', 'x', null)$$) like '%motivo%', 'anular pide motivo');

-- Fotos del cierre
select pg_temp.verificar(pg_temp.error_de(format($$select public.cerrar_carga('%s', '[{"numero":"X-999"}]', null, '{otra/cierre-1.jpg}', null)$$, :'a2')) like '%Fotos no válidas%', 'las fotos deben ser de la misión');
select pg_temp.verificar(pg_temp.error_de('select public.fijar_ajustes_cierre(true, 90)') like '%administrador%', 'solo el administrador vuelve obligatorias las fotos');
reset role;
select pg_temp.como(:'adm');
set role authenticated;
select public.fijar_ajustes_cierre(true, 120);
select pg_temp.verificar(public.cierre_fotos_obligatorias(), 'fotos obligatorias activadas');
select pg_temp.verificar(pg_temp.error_de(format($$select public.cerrar_carga('%s', '[{"numero":"X-999"}]', null, '{%s/cierre-1.jpg}', null)$$, :'a2', :'m1')) like '%obligatorias%', 'con fotos obligatorias faltando la de la carga no se cierra');
select public.cerrar_carga(:'a2', '[{"numero":"X-999"}]', null, array[:'m1' || '/cierre-1.jpg'], array[:'m1' || '/cierre-2.jpg']);
select pg_temp.verificar((select cardinality(fotos_precinto) = 1 and cardinality(fotos_carga) = 1 from public.asignaciones where id = :'a2'), 'quedan las fotos del precinto y de la carga');
select public.cerrar_carga(:'a2', '[{"numero":"X-999"}]', null);
select pg_temp.verificar((select cardinality(fotos_carga) = 1 from public.asignaciones where id = :'a2'), 'corregir sin fotos nuevas conserva las anteriores');
select public.fijar_ajustes_cierre(false, 90);
reset role;
select pg_temp.como(:'alm');
set role authenticated;

-- La función anterior (un solo precinto) sigue funcionando
select public.cerrar_carga(:'a1', 'A-004505');
select pg_temp.verificar((select precinto = 'A-004505' and muestra_codigo = :'mt' from public.asignaciones where id = :'a1'), 'cerrar_carga con un solo precinto conserva la muestra');
select pg_temp.verificar((select estado = 'anulado' from public.precintos where numero = 'A-004501'), 'y anula el precinto reemplazado');

-- Muestra: descartar
select public.descartar_muestra(:'a1');
select pg_temp.verificar((select muestra_descartada_en is not null from public.asignaciones where id = :'a1'), 'muestra marcada como descartada');
select pg_temp.verificar(pg_temp.error_de(format($$select public.descartar_muestra('%s')$$, :'a1')) like '%no tiene una muestra%', 'no se descarta dos veces');

-- Camión que ya salió: su precinto no se anula
reset role;
update public.asignaciones set etapa = 'en_ruta' where id = :'a1';
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de($$select public.anular_precinto('A-004505', 'Prueba de salida', null)$$) like '%ya salió%', 'el precinto de un camión que salió no se anula');
select pg_temp.verificar(pg_temp.error_de(format($$select public.verificar_identidad('%s', true, null, null)$$, :'a1')) like '%ya salió%', 'la puerta es antes de salir');

-- Permisos
reset role;
select pg_temp.como(:'com');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.verificar_identidad('%s', true, null, null)$$, :'a2')) like '%Solo almacén%', 'comercial no comprueba la puerta');
select pg_temp.verificar(pg_temp.error_de($$select public.registrar_talonario('Z-', '1', '10', null, null)$$) like '%Solo almacén%', 'comercial no registra talonarios');
select pg_temp.verificar(pg_temp.error_de($$insert into public.precintos (numero) values ('HACK1')$$) is not null, 'nadie escribe precintos directo');
select pg_temp.verificar(pg_temp.error_de($$select public.talonario_de('A-004501')$$) is not null, 'talonario_de no se expone');
reset role;
set role anon;
select pg_temp.verificar(pg_temp.error_de('select count(*) from public.precintos') is not null, 'anónimo no lee precintos');
reset role;

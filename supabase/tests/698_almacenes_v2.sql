-- Almacenes v2.0: sector, entrega del envasado, traslados, origen de cargas, conteo por sector y reversión. Datos inventados; todo se deshace.
\set QUIET on
\pset tuples_only on
\pset format unaligned
begin;
insert into public.ubicaciones (nombre, pais, tipo, lat, lon) select v.n, 'PE', v.t::public.tipo_ubicacion, -15.8, -70 from (values ('Puno', 'destino'), ('Fábrica 698', 'fabrica')) v (n, t)
 where not exists (select 1 from public.ubicaciones u where u.nombre = v.n or (v.t = 'fabrica' and u.tipo = 'fabrica'));
-- Otras pruebas dejan lotes con saldo y sin movimientos. Se anota la diferencia inicial de cada lote (cero si cuadra): al terminar debe ser la misma.
create temp view descuadre as select l.id, l.saldo_kg - coalesce((select sum(m.kg) from public.movimientos_lote m where m.lote_id = l.id), 0) as kg,
  coalesce(l.saldo_unidades, 0) - coalesce((select sum(m.unidades) from public.movimientos_lote m where m.lote_id = l.id), 0) as unidades from public.lotes_producidos l;
create temp table descuadre_previo on commit drop as select * from descuadre;
\ir apoyo/salidas_calidad_base.sql
update public.conteos_corte set estado = 'cerrado', cerrado_en = now() where estado = 'abierto';
create function pg_temp.pide(p_sql text, p_texto text, p_mensaje text) returns void language plpgsql as $$
declare e text := pg_temp.error_de(p_sql);
begin if e is null or e not like '%' || p_texto || '%' then raise exception 'FALLÓ: % (dijo: %)', p_mensaje, coalesce(e, 'nada'); end if; raise notice 'ok - %', p_mensaje; end $$;
create function pg_temp.saldo(p_lote uuid) returns text language sql as $$ select saldo_kg::float || '/' || coalesce(saldo_unidades::text, '-') from public.lotes_producidos where id = p_lote $$;
create function pg_temp.en(p_lote uuid, p_sector uuid) returns text language sql security definer as $$ select kg::float || '/' || unidades from public.alm__en_sector(p_lote, p_sector) $$;
create function pg_temp.fila(p_lote uuid) returns jsonb language sql as $$ select x from jsonb_array_elements(public.alm_existencias() -> 'lotes') x where x ->> 'lote_id' = p_lote::text $$;
create function pg_temp.doc(p_id uuid) returns jsonb language sql as $$ select x from jsonb_array_elements(public.alm_pendientes() -> 'documentos') x where x ->> 'documento_id' = p_id::text $$;
create function pg_temp.d(variadic p text[]) returns jsonb language sql as $$ select jsonb_object(p) || jsonb_build_object('uid', gen_random_uuid()) $$;
grant execute on all functions in schema pg_temp to authenticated;

-- ═════ Sin sectores no cambia nada
set role authenticated; select pg_temp.como(:'alm') \gset
select pg_temp.verificar((select public.alm_pendientes() ->> 'inicio') is null and jsonb_array_length(public.alm_pendientes() -> 'documentos') = 0, 'sin sectores registrados nada queda pendiente');
select pg_temp.verificar((pg_temp.fila(:'lib') ->> 'kg')::numeric = 5000 and pg_temp.fila(:'lib') -> 'lugares' = '[]' and (pg_temp.fila(:'lib') ->> 'entrega_kg')::numeric = 0, 'un lote histórico sin sector conserva sus kilos, sin sector inventado');
select pg_temp.pide('select public.alm_guardar_sector(null, ''Nave 1'', ''A'')', 'los registran Producción', 'almacén no registra sectores');
select pg_temp.como(:'pro') \gset
reset role;
insert into public.alm_sectores (nave, sector, creado_en) values ('Nave 1', 'A', now() - interval '1 minute') returning id as sa \gset
set role authenticated;
select public.alm_guardar_sector(null, 'Nave 1', 'B') as sb \gset
select public.alm_guardar_sector(null, 'Nave 2', 'A') as sc \gset
select pg_temp.pide('select public.alm_guardar_sector(null, ''nave 1'', ''a'')', 'ya está registrado', 'el mismo sector no se repite');
reset role;
-- Lo inventado antes del módulo es histórico; aquí se separa por hora.
update public.movimientos_lote set creado_en = now() - interval '2 days' where lote_id in (select id from public.lotes_producidos where codigo like 'P66-%');

-- ═════ Traslado: dos movimientos vinculados, saldo global igual
set role authenticated; select pg_temp.como(:'alm') \gset
select pg_temp.d('lote_id', :'lib', 'sector_id', :'sa', 'completos', '60') as t1 \gset
select public.alm_transferir(:'t1') as r1 \gset
select pg_temp.verificar(pg_temp.saldo(:'lib') = '5000/100' and pg_temp.en(:'lib', :'sa') = '3000/60', 'el traslado desde «por confirmar» ubica 60 sacos y el lote sigue en 5.000 kg');
select pg_temp.verificar((select count(*) = 2 and sum(kg) = 0 and sum(unidades) = 0 from public.movimientos_lote where lote_id = :'lib' and tipo = 'traslado'), 'son dos movimientos que suman cero');
select pg_temp.verificar(public.alm_transferir(:'t1') ->> 'estado' = 'repetida' and (select count(*) = 2 from public.movimientos_lote where lote_id = :'lib' and tipo = 'traslado'), 'el reintento con el mismo identificador no lo repite');
select pg_temp.pide(format('select public.alm_transferir(%L)', pg_temp.d('lote_id', :'lib', 'origen_sector_id', :'sa', 'sector_id', :'sa', 'completos', '1')), 'distinto del origen', 'el destino no puede ser el origen');
select pg_temp.pide(format('select public.alm_transferir(%L)', pg_temp.d('lote_id', :'lib', 'origen_sector_id', :'sa', 'sector_id', :'sb', 'completos', '61')), 'hay 60 envases', 'no se traslada más de lo que hay en el sector');
select pg_temp.pide(format('select public.alm_transferir(%L)', pg_temp.d('lote_id', :'lib', 'origen_sector_id', :'sa', 'sector_id', :'sb', 'completos', '1.5')), 'números enteros', 'los envases son enteros');
select pg_temp.pide(format('select public.alm_transferir(%L)', pg_temp.d('lote_id', :'lib', 'origen_sector_id', :'sa', 'completos', '5')), 'nave y el sector', 'el destino es obligatorio');
select public.alm_transferir(pg_temp.d('lote_id', :'lib', 'origen_sector_id', :'sa', 'sector_id', :'sb', 'completos', '20')) ->> 'id' as t2 \gset
select pg_temp.verificar(pg_temp.en(:'lib', :'sa') = '2000/40' and pg_temp.en(:'lib', :'sb') = '1000/20' and pg_temp.saldo(:'lib') = '5000/100', 'el traslado entre sectores deja 40 y 20 sacos');
select public.alm_anular(:'t2', 'Se trasladó otro lote') \gset
select pg_temp.verificar(pg_temp.en(:'lib', :'sa') = '3000/60' and pg_temp.en(:'lib', :'sb') = '0/0' and pg_temp.saldo(:'lib') = '5000/100' and (select count(*) = 6 from public.movimientos_lote where lote_id = :'lib' and tipo = 'traslado'), 'la anulación es un contramovimiento y no borra el original');

-- ═════ Salida de un lote repartido: el origen queda por confirmar, la carga no se impide
reset role; insert into public.movimientos_lote (lote_id, tipo, unidades, kg, asignacion_id) values (:'lib', 'carga', -10, -500, :'a1') returning id as mc \gset
set role authenticated;
select pg_temp.verificar((pg_temp.fila(:'lib') ->> 'origen_por_confirmar')::boolean and pg_temp.saldo(:'lib') = '4500/90', 'la carga descuenta una vez y pide confirmar de qué lugar salió');
select pg_temp.pide(format('select public.alm_transferir(%L)', pg_temp.d('lote_id', :'lib', 'origen_sector_id', :'sa', 'sector_id', :'sb', 'completos', '1')), 'salida sin origen', 'sin origen confirmado no se traslada ese lote');
select public.alm_confirmar_origen(pg_temp.d('movimiento_id', :'mc', 'sector_id', :'sa')) \gset
select pg_temp.verificar(pg_temp.en(:'lib', :'sa') = '2500/50' and pg_temp.saldo(:'lib') = '4500/90' and not (pg_temp.fila(:'lib') ->> 'origen_por_confirmar')::boolean, 'confirmar el origen baja el sector y no vuelve a descontar el lote');
-- Descarga parcial: vuelve solo lo devuelto y espera su sector.
reset role; insert into public.movimientos_lote (lote_id, tipo, unidades, kg, asignacion_id) values (:'lib', 'devolucion', 4, 200, :'a1') returning id as md \gset
set role authenticated;
select pg_temp.verificar(pg_temp.saldo(:'lib') = '4700/94' and pg_temp.doc(:'md') ->> 'clase' = 'ingreso' and (pg_temp.doc(:'md') ->> 'kg')::numeric = 200, 'la descarga parcial devuelve 200 kg y queda como ingreso por ubicar');
select public.alm_recibir(pg_temp.d('documento_tipo', 'movimiento', 'documento_id', :'md', 'sector_id', :'sc', 'metodo', 'nominal', 'completos', '4')) \gset
select pg_temp.verificar(pg_temp.en(:'lib', :'sc') = '200/4' and pg_temp.saldo(:'lib') = '4700/94' and pg_temp.doc(:'md') is null, 'ubicar la devolución no suma otro ingreso');

-- ═════ Envasado: entrega, diferencia, parciales y carga directa
reset role;
insert into public.lineas_planta (codigo, nombre, registro_produccion) values ('harina_alm', 'Harina 698', 'estimado') returning id as lin \gset
insert into public.silos (codigo, nombre, tipo, linea_id) select 'S698', 'Silo 698', tipo, :'lin' from public.silos where tipo is not null limit 1 returning id as silo \gset
create function pg_temp.envasado(p_silo uuid, p_linea uuid, p_prod uuid, p_quien uuid, p_unidades int[], p_kg numeric[]) returns uuid language plpgsql as $$
declare v uuid; l uuid; i int;
begin
  insert into public.envasados_silo (uid, silo_id, linea_id, producto_id, presentacion, unidades, kg, envasado_en, registrado_por)
    select gen_random_uuid(), p_silo, p_linea, p_prod, 'saco_50', sum(u), (select sum(k) from unnest(p_kg) k), now() - interval '20 seconds', p_quien from unnest(p_unidades) u returning id into v;
  for i in 1 .. cardinality(p_unidades) loop
    insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, unidades_producidas, kg_producidos)
      values (p_prod, 'ENV698-' || upper(left(v::text, 8)) || '-' || i, current_date, 'saco_50', 'liberado', p_unidades[i], p_kg[i]) returning id into l;
    insert into public.movimientos_lote (lote_id, tipo, unidades, kg, envasado_silo_id) values (l, 'produccion', p_unidades[i], p_kg[i], v);
  end loop;
  return v;
end $$;
create function pg_temp.lote_de(p_env uuid, p_n int default 1) returns uuid language sql as $$ select id from public.lotes_producidos where codigo = 'ENV698-' || upper(left(p_env::text, 8)) || '-' || p_n $$;
select pg_temp.envasado(:'silo', :'lin', :'prod', :'pro', '{10}', '{500}') as e1, pg_temp.envasado(:'silo', :'lin', :'prod', :'pro', '{10}', '{500}') as e2, pg_temp.envasado(:'silo', :'lin', :'prod', :'pro', '{7,5}', '{360,240}') as e3, pg_temp.envasado(:'silo', :'lin', :'prod', :'pro', '{8}', '{400}') as e4 \gset
grant execute on all functions in schema pg_temp to authenticated;
set role authenticated; select pg_temp.como(:'alm') \gset
select pg_temp.verificar((pg_temp.fila(pg_temp.lote_de(:'e1')) ->> 'entrega_kg')::numeric = 500 and pg_temp.doc(:'e1') ->> 'entrego_id' = :'pro', 'el envasado ya está en el libro y se muestra «en entrega», con quién lo entregó');
select pg_temp.pide(format('select public.alm_recibir(%L)', pg_temp.d('documento_tipo', 'envasado', 'documento_id', :'e1', 'sector_id', :'sa', 'metodo', 'nominal', 'completos', '10', 'modalidad', 'unico')), 'responsable único', 'almacén no puede hacerse pasar por responsable único');
select pg_temp.pide(format('select public.alm_transferir(%L)', pg_temp.d('lote_id', pg_temp.lote_de(:'e1')::text, 'sector_id', :'sa', 'completos', '10')), 'en entrega', 'lo que está en entrega se recibe, no se traslada');
select pg_temp.como(:'pro') \gset
select pg_temp.pide(format('select public.alm_recibir(%L)', pg_temp.d('documento_tipo', 'envasado', 'documento_id', :'e1', 'sector_id', :'sa', 'metodo', 'nominal', 'completos', '10', 'modalidad', 'dos')), 'otra persona', 'quien entregó no puede confirmar también la recepción');
select pg_temp.como(:'alm') \gset
select public.alm_recibir(pg_temp.d('documento_tipo', 'envasado', 'documento_id', :'e1', 'sector_id', :'sa', 'metodo', 'nominal', 'completos', '10', 'modalidad', 'dos')) ->> 'id' as o1 \gset
select pg_temp.verificar(pg_temp.saldo(pg_temp.lote_de(:'e1')) = '500/10' and pg_temp.en(pg_temp.lote_de(:'e1'), :'sa') = '500/10' and (select count(*) = 1 from public.movimientos_lote where lote_id = pg_temp.lote_de(:'e1')), 'embodegar no crea otro movimiento: el lote sigue en 500 kg');
select pg_temp.verificar((select entregado_por = :'pro' and recibido_por = :'alm' and modalidad = 'dos' and metodo = 'nominal' and estado = 'confirmada' from public.alm_operaciones where id = :'o1'), 'quedan las dos personas, la hora y el método');
select pg_temp.pide(format('select public.alm_recibir(%L)', pg_temp.d('documento_tipo', 'envasado', 'documento_id', :'e1', 'sector_id', :'sa', 'metodo', 'nominal', 'completos', '10', 'modalidad', 'dos')), 'ya quedó ubicado', 'el mismo envasado no se recibe dos veces');
select pg_temp.verificar(public.alm_firmas() ->> :'pro' = 'Persona Pro66' and public.alm_firmas() ->> :'alm' = 'Persona Alm66' and public.alm_firmas() ->> :'com' is null, 'se leen los nombres de quienes firman operaciones y de nadie más');
-- Diferencia: 8 completos y un parcial de 20 kg.
select jsonb_build_object('documento_tipo', 'envasado', 'documento_id', :'e2', 'sector_id', :'sb', 'metodo', 'nominal', 'completos', 8, 'parciales', '[20]'::jsonb, 'modalidad', 'dos') as dif \gset
select pg_temp.pide(format('select public.alm_recibir(%L)', :'dif'::jsonb || pg_temp.d('uid', '')), 'escriba qué pasó', 'una diferencia exige explicación');
select public.alm_recibir(:'dif'::jsonb || pg_temp.d('observacion', 'Faltó un saco')) as rd \gset
select pg_temp.verificar((:'rd'::jsonb ->> 'con_diferencia')::boolean and pg_temp.en(pg_temp.lote_de(:'e2'), :'sb') = '420/9' and pg_temp.saldo(pg_temp.lote_de(:'e2')) = '500/10' and (pg_temp.fila(pg_temp.lote_de(:'e2')) ->> 'entrega_kg')::numeric = 80, 'se ubican 420 kg y los 80 kg restantes siguen en entrega, sin ajuste');
select pg_temp.verificar(pg_temp.fila(pg_temp.lote_de(:'e2')) #>> '{lugares,0,parciales,0,kg}' = '20.00', 'el parcial queda identificado con su lote y su sector');
-- El parcial viaja identificado.
select (pg_temp.fila(pg_temp.lote_de(:'e2')) #>> '{lugares,0,parciales,0,id}') as par \gset
select pg_temp.pide(format('select public.alm_transferir(%L)', pg_temp.d('lote_id', pg_temp.lote_de(:'e2')::text, 'origen_sector_id', :'sb', 'sector_id', :'sc', 'completos', '9')), 'son parciales', 'un parcial no pasa como saco completo');
select public.alm_transferir(pg_temp.d('lote_id', pg_temp.lote_de(:'e2')::text, 'origen_sector_id', :'sb', 'sector_id', :'sc', 'completos', '3') || jsonb_build_object('parciales', jsonb_build_array(:'par'))) as rt \gset
select pg_temp.verificar((:'rt'::jsonb ->> 'kg')::numeric = 170 and pg_temp.en(pg_temp.lote_de(:'e2'), :'sc') = '170/4' and pg_temp.en(pg_temp.lote_de(:'e2'), :'sb') = '250/5', 'tres sacos y el parcial de 20 kg son 170 kg');
-- Varios lotes: con todo completo se ubica cada uno con sus kilos de libro; con diferencia se pide lote por lote.
select pg_temp.pide(format('select public.alm_recibir(%L)', pg_temp.d('documento_tipo', 'envasado', 'documento_id', :'e3', 'sector_id', :'sa', 'metodo', 'nominal', 'completos', '11', 'modalidad', 'dos', 'observacion', 'Falta uno')), 'lote por lote', 'con varios lotes, una diferencia se identifica por lote');
select public.alm_recibir(pg_temp.d('documento_tipo', 'envasado', 'documento_id', :'e3', 'sector_id', :'sa', 'metodo', 'nominal', 'completos', '12', 'modalidad', 'dos')) ->> 'id' as o3 \gset
select pg_temp.verificar(pg_temp.en(pg_temp.lote_de(:'e3', 1), :'sa') = '360/7' and pg_temp.en(pg_temp.lote_de(:'e3', 2), :'sa') = '240/5', 'el envasado de dos lotes se recibe junto y cada lote conserva sus kilos');
select public.alm_anular(:'o3', 'Sector equivocado') \gset
select pg_temp.verificar(pg_temp.en(pg_temp.lote_de(:'e3', 1), :'sa') = '0/0' and (pg_temp.doc(:'e3') ->> 'kg')::numeric = 600, 'anular la recepción la deja otra vez pendiente');
-- Carga directa: sin nave ficticia.
select public.alm_recibir(pg_temp.d('documento_tipo', 'envasado', 'documento_id', :'e4', 'destino', 'directa', 'asignacion_id', :'a2', 'metodo', 'nominal', 'completos', '8', 'modalidad', 'dos')) \gset
select pg_temp.verificar((pg_temp.fila(pg_temp.lote_de(:'e4')) ->> 'directa_kg')::numeric = 400 and pg_temp.fila(pg_temp.lote_de(:'e4')) -> 'lugares' = '[]', 'la carga directa queda para el camión, sin nave');
reset role; insert into public.movimientos_lote (lote_id, tipo, unidades, kg, asignacion_id) values (pg_temp.lote_de(:'e4'), 'carga', -8, -400, :'a2'); 
select pg_temp.verificar(pg_temp.saldo(pg_temp.lote_de(:'e4')) = '0/0' and not exists (select 1 from public.alm__origenes_por_confirmar(pg_temp.lote_de(:'e4'))), 'al cargarla se descuenta una vez y no pide origen');
-- Salida única posible: toma su sector sola. Anular el envasado devuelve el sector a cero.
insert into public.movimientos_lote (lote_id, tipo, unidades, kg, asignacion_id) values (pg_temp.lote_de(:'e1'), 'carga', -4, -200, :'a1');
select pg_temp.verificar(pg_temp.en(pg_temp.lote_de(:'e1'), :'sa') = '300/6', 'si el lote está en un solo sector, la carga baja de ahí sin preguntar');
insert into public.movimientos_lote (lote_id, tipo, unidades, kg, asignacion_id) values (pg_temp.lote_de(:'e1'), 'devolucion', 4, 200, :'a1');

-- ═════ Métodos de peso
select pg_temp.verificar((select kg = 500 and unidades = 10 from public.alm_calcular('{"metodo":"muestreo","completos":10,"muestra_n":2,"muestra_kg":100}', 50)), 'muestreo: 2 sacos con 100 kg dan 500 kg');
select pg_temp.verificar((select kg = 519 and unidades = 11 from public.alm_calcular('{"metodo":"muestreo","completos":10,"muestra_n":2,"muestra_kg":99.8,"parciales":[20]}', 50)), 'el parcial se suma aparte y la muestra una sola vez');
select pg_temp.verificar((select kg = 120.5 and unidades = 3 and completos = 2 from public.alm_calcular('{"metodo":"individual","completos":2,"parciales":[20.5],"pesos":[50,50,20.5]}', 50)), 'individual: el parcial ya está en la suma');
select pg_temp.pide('select * from public.alm_calcular(''{"metodo":"muestreo","completos":3,"muestra_n":4,"muestra_kg":200}'', 50)', 'de 1 a 3', 'la muestra no pasa del total');
select pg_temp.verificar((select kg = 18 and unidades = 1 from public.alm_calcular('{"metodo":"muestreo","completos":0,"parciales":[18]}', 50)), 'solo con parciales no se extrapola');

-- ═════ Conteo ciego por sector
set role authenticated; select pg_temp.como(:'pro') \gset
select pg_temp.verificar(jsonb_typeof(public.alm_pendientes_corte()) = 'array' and public.alm_pendientes_corte()::text like '%Envasado sin recibir%' and public.alm_pendientes_corte()::text not like '%"kg"%', 'antes de abrir se listan los pendientes, sin kilos');
select public.conteo_corte_abrir(now(), 'Prueba 698') as cc \gset
select pg_temp.como(:'alm') \gset
select pg_temp.pide('select public.alm_existencias()', 'conteo físico abierto', 'con el conteo abierto, quien cuenta no ve existencias');
select pg_temp.pide('select public.alm_pendientes()', 'conteo físico abierto', 'ni los pendientes con sus kilos');
select pg_temp.verificar((select count(*) = 0 from public.alm_ubicaciones) and (select count(*) = 0 from public.alm_operaciones), 'ni leyendo las tablas');
select jsonb_build_object('lote_id', :'lib', 'metodo', 'nominal', 'responsable', 'Contador 698') as base \gset
select public.alm_conteo_anotar(:'cc', :'base'::jsonb || jsonb_build_object('sector_id', :'sa', 'completos', 50)) \gset
select public.alm_conteo_anotar(:'cc', :'base'::jsonb || jsonb_build_object('sector_id', :'sc', 'completos', 3, 'parciales', '[50]'::jsonb)) \gset
select public.alm_conteo_anotar(:'cc', :'base'::jsonb || jsonb_build_object('sin_sector', 'true', 'completos', 39, 'parciales', '[25,25]'::jsonb)) \gset
select pg_temp.verificar(jsonb_array_length(public.alm_conteo_ver(:'cc') -> 'detalle') = 3 and public.alm_conteo_ver(:'cc') -> 'comparacion' = '[]' and public.alm_conteo_ver(:'cc')::text not like '%libro_kg%', 'quien cuenta ve lo que anotó y nada del libro');
select pg_temp.pide(format('select public.alm_conteo_anotar(%L, %L)', :'cc', :'base'::jsonb || jsonb_build_object('sector_id', :'sb', 'completos', 0)), 'Vacío, comprobado', 'dejar en blanco no es contar cero');
select pg_temp.como(:'pro') \gset
select public.conteo_corte_terminar(:'cc') \gset
select x as cmp from jsonb_array_elements(public.alm_conteo_ver(:'cc') -> 'comparacion') x where x ->> 'lote_id' = :'lib' \gset
select pg_temp.verificar((:'cmp'::jsonb ->> 'diferencia_kg')::numeric = 0 and (:'cmp'::jsonb ->> 'diferencia_unidades')::int = 1, 'mismo peso con un envase más: la diferencia por unidades se ve');
select pg_temp.verificar(jsonb_array_length(:'cmp'::jsonb -> 'sectores') = 3 and pg_temp.saldo(:'lib') = '4700/94', 'la comparación es por sector y cerrar no cambia el saldo');
select pg_temp.pide(format('select public.alm_conteo_anotar(%L, %L)', :'cc', :'base'::jsonb || jsonb_build_object('sector_id', :'sa', 'completos', 1)), 'ya no está abierto', 'lo cerrado no se corrige');
select pg_temp.como(:'alm') \gset
select pg_temp.verificar(public.alm_conteo_ver(:'cc') -> 'detalle' = '[]' and jsonb_array_length(public.alm_existencias() -> 'lotes') > 0, 'cerrado el conteo, las existencias vuelven');

-- ═════ Permisos
select pg_temp.como(:'com') \gset
select pg_temp.pide('select public.alm_existencias()', 'Solo almacén', 'comercial no entra a Almacenes');
select pg_temp.pide(format('insert into public.alm_ubicaciones (movimiento_id, lote_id, kg) values (%L, %L, 1)', :'mc', :'lib'), '42501', 'nadie escribe directo en las tablas');
reset role;
-- Ningún saldo del libro cambió por ubicar: la suma de movimientos sigue siendo el saldo.
-- Un lote que ya venía descuadrado tampoco puede descuadrarse más: se compara contra su diferencia inicial, en kilos y en unidades.
create temp view descuadre_nuevo as select d.id from descuadre d left join descuadre_previo p on p.id = d.id
 where d.kg <> coalesce(p.kg, 0) or d.unidades <> coalesce(p.unidades, 0);
select pg_temp.verificar(not exists (select 1 from descuadre_nuevo), 'ningún lote ganó diferencia con su libro, ni los que ya venían con una');
-- La comprobación avisa: un kilo sin movimiento, en un lote cuadrado o en uno que ya venía descuadrado, se detecta.
savepoint descuadre_a_proposito;
alter table public.lotes_producidos disable trigger user;
insert into descuadre_previo select id, 5, 0 from descuadre where id = :'lib' and not exists (select 1 from descuadre_previo p where p.id = :'lib');
update descuadre_previo set kg = 5 where id = :'lib';
update public.lotes_producidos set saldo_kg = saldo_kg + 5 where id = :'lib';
select pg_temp.verificar(not exists (select 1 from descuadre_nuevo where id = :'lib'), 'un descuadre anterior que no cambia no es una falla');
update public.lotes_producidos set saldo_kg = saldo_kg + 1 where id = :'lib';
select pg_temp.verificar(exists (select 1 from descuadre_nuevo where id = :'lib'), 'un descuadre anterior que aumenta se detecta');
rollback to savepoint descuadre_a_proposito;
rollback;

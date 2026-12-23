-- Soya para leche (20280519000100): clasificación, un lote por categoría, balance por jornada, ficha del cierre, efecto exacto
-- de aprobar y venta del descarte a granel. Todo dentro de una transacción.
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
create function pg_temp.como(u uuid) returns void language plpgsql as $$ begin perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, false); end $$;
grant execute on function pg_temp.como(uuid), pg_temp.verificar(boolean, text), pg_temp.error_de(text) to authenticated, anon, service_role;

begin;
insert into auth.users (email) values ('tab593@reynales.test') returning id as tab \gset
insert into auth.users (email) values ('pro593@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('ger593@reynales.test') returning id as ger \gset
insert into auth.users (email) values ('adm593@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';

select (now() at time zone 'America/La_Paz')::date - 1 as ayer \gset
select valor as desde_antes from public.configuracion where clave = 'jefe_turno_j3_desde' \gset
update public.configuracion set valor = to_jsonb(to_char(:'ayer'::date, 'YYYY-MM-DD')) where clave = 'jefe_turno_j3_desde';

insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias)
values ('Soya C-1 593', 'terminado', 'YL', true, 90) returning id as prod \gset
select id as mp from public.productos where tipo_material = 'materia_prima' limit 1 \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, registro_consumo, cierre_dia_desde)
values ('soya_leche_prueba', 'Soya J3 593', 593, false, :'prod', 'dia', :'ayer'::date - 5) returning id as lin \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id)
values ('otra_leche_prueba', 'Otra 593', 545, false, :'prod') returning id as otra \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values
  ('M593', '03:00', '11:00', 1, :'lin'), ('T593', '11:00', '19:00', 2, :'lin'), ('N593', '19:00', '03:00', 3, :'lin');
insert into public.silos (codigo, nombre, tipo, producto_id) values ('SY-593', 'Silo soya 593', 'silo', :'mp') returning id as silo \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, kg_producidos, clase, silo_id, origen)
values (:'mp', 'SH-593-A', :'ayer'::date - 9, 'granel', 'liberado', 90000, 'materia_prima', :'silo', 'recepcion') returning id as la \gset
insert into public.movimientos_lote (lote_id, tipo, kg) values (:'la', 'recepcion', 90000);
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, kg_producidos, unidades_producidas)
values (:'prod', 'YL-593', :'ayer', 'saco_50', 'liberado', 40000, 800) returning id as lote \gset
-- Motivos del catálogo, los de siempre, en la línea de prueba.
update public.motivos_planta set lineas = null, etapa_id = null where tipo = 'merma';
insert into public.motivos_planta (tipo, nombre, destino, clasificacion) values ('merma', 'Polvo no recuperable', 'descarte', 'merma_real') on conflict (tipo, nombre) do nothing;
select id as partido from public.motivos_planta where nombre = 'Grano partido' \gset
select id as rechazo from public.motivos_planta where nombre = 'Rechazo electrónica' \gset
select id as granillo from public.motivos_planta where nombre = 'Granillo' \gset
select id as sobre from public.motivos_planta where nombre = 'Sobre medida' \gset
select id as casca from public.motivos_planta where nombre = 'Cascarilla' \gset
select id as barrido from public.motivos_planta where nombre = 'Barrido sucio' \gset
select id as purga from public.motivos_planta where nombre = 'Purga de arranque o parada' \gset
select id as polvo from public.motivos_planta where nombre = 'Polvo no recuperable' \gset

select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe de día 593', '5931', true) as jefe \gset
reset role;
-- Personal: quien pesa (sin cuenta) y el jefe de día (su trabajador lleva su PIN).
insert into public.trabajadores (nombre, linea_id) values ('Pesador 593', :'lin') returning id as w1 \gset
insert into public.trabajadores (nombre, linea_id, jefe_turno_id) values ('Jefe de día 593', :'lin', :'jefe') returning id as w2 \gset

-- Tres turnos de ayer, cerrados, con envasado 10.000 / 8.000 / 12.000 kg.
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, cerrado_en, jefe_cierre_id, abierto_por, hora_inicio, hora_fin)
select :'lin', :'ayer', p.id, :'jefe', now() - interval '20 hours', 'cerrado', now() - interval '2 hours', :'jefe', :'tab', p.hora_inicio, p.hora_fin
  from public.turnos_plantilla p where p.linea_id = :'lin';
select id as tm from public.turnos_planta where linea_id = :'lin' and turno_id = (select id from public.turnos_plantilla where nombre = 'M593') \gset
select id as tt from public.turnos_planta where linea_id = :'lin' and turno_id = (select id from public.turnos_plantilla where nombre = 'T593') \gset
select id as tn from public.turnos_planta where linea_id = :'lin' and turno_id = (select id from public.turnos_plantilla where nombre = 'N593') \gset
set session_replication_role = replica;
insert into public.eventos_turno (turno_id, uid, tipo, kg, producto_id, presentacion, unidades, lote_id, jefe_id, registrado_por) values
  (:'tm', gen_random_uuid(), 'envasado', 10000, :'prod', 'saco_50', 200, :'lote', :'jefe', :'tab'),
  (:'tt', gen_random_uuid(), 'envasado', 8000, :'prod', 'saco_50', 160, :'lote', :'jefe', :'tab'),
  (:'tn', gen_random_uuid(), 'envasado', 12000, :'prod', 'saco_50', 240, :'lote', :'jefe', :'tab');
set session_replication_role = origin;


create temp table foto as select (select count(*) from public.movimientos_lote) as movs, (select sum(saldo_kg) from public.lotes_producidos) as saldo;
grant select on foto to authenticated;
-- 1. Clasificación.
select pg_temp.verificar((select clasificacion from public.motivos_planta where id = :'partido') = 'subproducto_extrusion' and (select clasificacion from public.motivos_planta where id = :'rechazo') = 'subproducto_extrusion',
  'grano partido y rechazo electrónico son subproductos para extrusión');
select pg_temp.verificar((select bool_and(clasificacion = 'descarte_comercializable') from public.motivos_planta where id in (:'granillo', :'sobre', :'casca')), 'granillo, sobremedida y cascarilla son descartes comercializables');
select pg_temp.verificar((select bool_and(clasificacion is null) from public.motivos_planta where nombre in ('Barrido sucio', 'Harina fuera de especificación')), 'barrido sucio y harina fuera de especificación quedan por clasificar');
select pg_temp.como(:'pro'); set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.motivo_clasificar(%L, %L, %L)', :'barrido', 'merma_real', 'Prueba 593')) like '%Gerencia%', 'producción no clasifica');
select pg_temp.verificar(pg_temp.error_de(format('update public.motivos_planta set clasificacion = null where id = %L', :'granillo')) is not null
  or (select clasificacion is not null from public.motivos_planta where id = :'granillo'), 'la clasificación no se escribe directo');
reset role;

-- 2. Cierre del día: exige el respaldo de la merma real y crea un lote por categoría.
select pg_temp.como(:'tab'); set role authenticated;
select jsonb_build_array(jsonb_build_object('motivo_id', :'partido', 'kg', 4000), jsonb_build_object('motivo_id', :'rechazo', 'kg', 2000), jsonb_build_object('motivo_id', :'granillo', 'kg', 500),
  jsonb_build_object('motivo_id', :'sobre', 'kg', 100), jsonb_build_object('motivo_id', :'casca', 'kg', 150), jsonb_build_object('motivo_id', :'barrido', 'kg', 40),
  jsonb_build_object('motivo_id', :'purga', 'kg', 70), jsonb_build_object('motivo_id', :'polvo', 'kg', 60)) as mermas \gset
select jsonb_build_object('pesado_por', :'w1', 'pesado_en', now() - interval '1 hour') as pesaje \gset
select pg_temp.verificar(jsonb_array_length((public.balance_masa(:'lin', :'ayer', :'ayer'))) = 1 and public.balance_masa(:'lin', :'ayer', :'ayer') -> 0 ->> 'situacion' = 'sin_cierre'
  and (public.balance_masa(:'lin', :'ayer', :'ayer') -> 0 ->> 'producto_kg')::numeric = 30000 and public.balance_masa(:'lin', :'ayer', :'ayer') -> 0 ->> 'consumo_kg' is null,
  'jornada sin cierre: muestra lo envasado y deja el consumo sin dato, no en cero');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_cierre_dia(%L, %L, %L, %L, %L, %L, null, gen_random_uuid(), null, %L)', :'lin', :'ayer', :'silo', :'mermas', :'jefe', '5931', :'pesaje')) like 'Merma real (Polvo%cómo se comprobó%',
  'la merma real exige decir cómo se comprobó');
select public.registrar_cierre_dia(:'lin', :'ayer', :'silo', :'mermas', :'jefe', '5931', 'Polvo pesado en el ciclón con balanza', gen_random_uuid(), null, :'pesaje') ->> 'cierre_id' as c1 \gset
reset role;
select pg_temp.verificar(not exists (select 1 from public.motivos_borrador_linea(:'lin') where id = :'polvo'), 'la merma real no se cuenta en bolsas en la tableta');
select pg_temp.verificar((select salida_kg = 36850 and descarte_kg = 850 and his_ext_kg = 6000 and reproceso_kg = 70 from public.cierres_dia_planta where id = :'c1'), 'la salida de soya no cambia: envasado + todo lo que salió, sin el reproceso');
select pg_temp.verificar((select count(distinct e.lote_id) = 2 and count(distinct l.producto_id) = 1 and count(distinct l.silo_id) = 1 from public.eventos_turno e join public.lotes_producidos l on l.id = e.lote_id
  where e.cierre_dia_id = :'c1' and e.motivo_id in (:'partido', :'rechazo')), 'partido y rechazo: dos lotes, mismo producto HIS-EXT y mismo silo');
select pg_temp.verificar((select bool_and(l.kg_producidos = x.kg and l.saldo_kg = x.kg and l.motivo_planta_id = x.motivo_id) and count(*) = 6 from (select lote_id, motivo_id, sum(kg) kg from public.eventos_turno where cierre_dia_id = :'c1' and lote_id is not null and tipo = 'merma' group by 1, 2) x
  join public.lotes_producidos l on l.id = x.lote_id), 'un lote por categoría, con su cantidad exacta');
select pg_temp.verificar(not exists (select 1 from public.eventos_turno where cierre_dia_id = :'c1' and motivo_id = :'polvo' and lote_id is not null), 'la merma real no entra a ningún silo');
select pg_temp.verificar((select saldo - 36850 + 6790 from foto) = (select sum(saldo_kg) from public.lotes_producidos), 'existencias: baja la soya y entran 6.000 a HIS-01 y 790 a DES-01, una sola vez');

-- 3. Balance por jornada.
select pg_temp.como(:'pro'); set role authenticated;
select public.balance_masa(:'lin', :'ayer', :'ayer') -> 0 as b \gset
select pg_temp.verificar(:'b'::jsonb ->> 'situacion' = 'por_aprobar' and :'b'::jsonb ->> 'consumo_metodo' = 'calculado' and :'b'::jsonb ->> 'diferencia_kg' is null, 'consumo calculado: no se presenta una diferencia');
select pg_temp.verificar((:'b'::jsonb ->> 'subproducto_kg')::numeric = 6000 and (:'b'::jsonb ->> 'descarte_kg')::numeric = 750 and (:'b'::jsonb ->> 'por_clasificar_kg')::numeric = 40
  and (:'b'::jsonb ->> 'merma_real_kg')::numeric = 60 and (:'b'::jsonb ->> 'reproceso_kg')::numeric = 70, 'cada categoría por separado');
select pg_temp.verificar((:'b'::jsonb ->> 'producto_kg')::numeric + 6000 + 750 + 40 + 60 = (:'b'::jsonb ->> 'consumo_kg')::numeric, 'el balance suma la soya que salió');
select pg_temp.verificar((:'b'::jsonb ->> 'comercial_pct')::numeric = 81.4 and (:'b'::jsonb ->> 'extrusion_pct')::numeric = 16.3 and (:'b'::jsonb ->> 'descarte_pct')::numeric = 2.0 and (:'b'::jsonb ->> 'aprovechamiento_pct')::numeric = 97.7,
  'rendimiento comercial, a extrusión, descarte y aprovechamiento son cifras distintas');

-- 4. Clasificar después no reescribe el cierre.
reset role; select pg_temp.como(:'ger'); set role authenticated;
select public.motivo_clasificar(:'barrido', 'merma_real', 'Decisión de Gerencia de prueba');
select pg_temp.verificar((public.balance_masa(:'lin', :'ayer', :'ayer') -> 0 ->> 'por_clasificar_kg')::numeric = 40, 'el cierre registrado conserva su clasificación');
reset role;
select pg_temp.verificar((select antes is null and despues = 'merma_real' and nota like 'Decisión%' and por = :'ger' from public.motivos_clasificacion where motivo_id = :'barrido'), 'queda quién lo clasificó y por qué');
select pg_temp.verificar((select silo_id is null from public.motivos_planta where id = :'barrido'), 'desde ahora no entra al silo de descarte');

-- 5. Ficha y efecto exacto de aprobar.
select pg_temp.como(:'pro'); set role authenticated;
select public.cierre_dia_ficha(:'c1') as f \gset
select pg_temp.verificar((:'f'::jsonb #>> '{aprobar,turnos}')::int = 3 and (:'f'::jsonb #>> '{aprobar,movimientos_nuevos}')::int = 0, 'la ficha dice qué hará aprobar: tres turnos, ningún movimiento');
select pg_temp.verificar((select sum((m ->> 'kg')::numeric) from jsonb_array_elements(:'f'::jsonb -> 'movimientos') m) = -36850 + 6790, 'la ficha muestra los movimientos que generó el cierre');
select pg_temp.verificar(:'f'::jsonb #>> '{materia_prima,0,codigo}' = 'SH-593-A' and jsonb_array_length(:'f'::jsonb -> 'lotes') = 7, 'trazabilidad: lote de soya, envasado y seis lotes de subproductos y descartes');
reset role;
create temp table antes as select (select count(*) from public.movimientos_lote) as movs, (select md5(string_agg(id::text || saldo_kg || estado, ',' order by id)) from public.lotes_producidos) as lotes,
  (select count(*) from public.eventos_turno) as evs;
select pg_temp.como(:'pro'); set role authenticated;
select public.aprobar_cierre_dia(:'c1');
reset role;
select pg_temp.verificar((select movs = (select count(*) from public.movimientos_lote) and evs = (select count(*) from public.eventos_turno)
  and lotes = (select md5(string_agg(id::text || saldo_kg || estado, ',' order by id)) from public.lotes_producidos) from antes), 'aprobar no mueve existencias, no crea lotes ni libera nada');
select pg_temp.verificar((select bool_and(estado = 'aprobado') and count(*) = 3 from public.turnos_planta where linea_id = :'lin'), 'aprobar cambia el estado del cierre y de sus tres turnos');

-- 6. Con soya medida, la diferencia queda por investigar.
select pg_temp.como(:'adm'); set role authenticated;
select public.anular_cierre_dia(:'c1', 'Repetir con soya medida');
reset role;
select pg_temp.verificar((select saldo from foto) = (select sum(saldo_kg) from public.lotes_producidos), 'anular devuelve todo como estaba');
select pg_temp.como(:'tab'); set role authenticated;
select public.registrar_cierre_dia(:'lin', :'ayer', :'silo', jsonb_build_array(jsonb_build_object('motivo_id', :'granillo', 'kg', 500)), :'jefe', '5931', null, gen_random_uuid(),
  '{"kg":31000,"fuente":"tolva"}', :'pesaje') ->> 'cierre_id' as c2 \gset
select pg_temp.verificar((public.balance_masa(:'lin', :'ayer', :'ayer') -> 0 ->> 'diferencia_kg')::numeric = 500 and (public.balance_masa(:'lin', :'ayer', :'ayer') -> 0 ->> 'merma_real_kg')::numeric = 0,
  'soya medida: la diferencia aparece aparte y no se convierte en merma');
reset role;
select l.id as des, l.producto_id as pdes from public.eventos_turno e join public.lotes_producidos l on l.id = e.lote_id where e.cierre_dia_id = :'c2' and e.tipo = 'merma' limit 1 \gset

-- 7. Venta del descarte a granel.
insert into auth.users (email) values ('ven593@reynales.test') returning id as ven \gset
insert into auth.users (email) values ('con593@reynales.test') returning id as con \gset
insert into auth.users (email) values ('alm593@reynales.test') returning id as alm \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'ven';
update public.usuarios set activo = true, perfiles = '{tesoreria}' where id = :'con';
update public.usuarios set activo = true, perfiles = '{almacen}' where id = :'alm';
delete from public.erp_cargos; insert into public.erp_cargos (usuario_id, cargo) values (:'ger', 'gerente_general'), (:'con', 'contadora');
select id as yac from public.unidades_negocio where nombre = 'Yacuiba' \gset
insert into public.clientes (razon_social, pais, nit_ruc) values ('Granja 593', 'BO', '5930001') returning tercero_id as t1 \gset
insert into public.cuentas_bancarias (banco, moneda, tipo, clase, uso) values ('Caja 593', 'BOB', 'efectivo', 'caja', 'cobros') returning id as caja \gset
select pg_temp.como(:'ger'); set role authenticated;
select public.vl_precio_fijar(:'yac', :'pdes', 1.20, null) \gset
select pg_temp.verificar((select presentacion = 'granel' and precio_saco = 1.20 from public.vl_precios_lista(:'yac') where producto_id = :'pdes'), 'el descarte está en la lista de precios, por kilo');
select public.vl_planta_guardar(:'yac', jsonb_build_object('caja_id', :'caja')) \gset
reset role; select pg_temp.como(:'ven'); set role authenticated;
select public.vl_nota_registrar(jsonb_build_object('unidad_id', :'yac', 'tercero_id', :'t1', 'forma_pago', 'contado', 'lineas', jsonb_build_array(jsonb_build_object('producto_id', :'pdes', 'sacos', 300)))) as n1 \gset
reset role;
select pg_temp.verificar((select presentacion = 'granel' and kg_unidad = 1 and sacos = 300 and importe = 360 from public.vl_lineas where nota_id = :'n1'), 'nota de 300 kg a Bs 1,20 = Bs 360');
select id as li from public.vl_lineas where nota_id = :'n1' \gset
select pg_temp.como(:'con'); set role authenticated;
select public.vl_cobrar(:'n1', '{"medio":"efectivo"}') \gset
reset role; select pg_temp.como(:'alm'); set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.vl_cargar(%L, %L)', :'n1', jsonb_build_array(jsonb_build_object('linea_id', :'li', 'lote_id', :'des', 'sacos', 501)))) like '%solo quedan%kg%', 'no se carga más de lo que hay');
select public.vl_cargar(:'n1', jsonb_build_array(jsonb_build_object('linea_id', :'li', 'lote_id', :'des', 'sacos', 300)));
select public.vl_salida(:'n1', '593-XYZ', 'Chofer de prueba');
reset role;
select pg_temp.verificar((select saldo_kg = 200 from public.lotes_producidos where id = :'des') and (select count(*) = 1 and sum(kg) = -300 and bool_and(unidades is null) from public.movimientos_lote where nota_venta_id = :'n1'), 'la venta descuenta 300 kg de DES-01, una sola vez');
select pg_temp.verificar((select count(*) = 1 and sum(total) = 360 from public.erp_facturas where nota_venta_id = :'n1') and exists (select 1 from public.erp_cobros c join public.vl_notas n on n.cobro_id = c.id where n.id = :'n1'), 'una sola cuenta por cobrar y su cobro en caja');
select pg_temp.como(:'ven'); set role authenticated;
select public.vl_devolucion_registrar(:'n1', jsonb_build_object('motivo', 'Sobró carga', 'cargas', (select jsonb_agg(jsonb_build_object('carga_id', id, 'sacos', 50)) from public.vl_cargas where nota_id = :'n1'))) as d1 \gset
reset role; select pg_temp.como(:'ger'); set role authenticated;
select public.vl_devolucion_decidir(:'d1', true, null);
select pg_temp.verificar((public.cierre_dia_ficha(:'c2') -> 'lotes') @? '$[*].salidas[*] ? (@.donde starts with "Venta local")', 'la ficha del cierre muestra a dónde se vendió');
reset role;
select pg_temp.verificar((select saldo_kg = 250 from public.lotes_producidos where id = :'des'), 'la devolución vuelve en kilos');
select pg_temp.verificar(not has_function_privilege('anon', 'public.balance_masa(uuid,date,date)', 'execute') and not has_function_privilege('anon', 'public.cierre_dia_ficha(uuid)', 'execute')
  and not has_function_privilege('anon', 'public.motivo_clasificar(uuid,text,text)', 'execute') and (select relrowsecurity from pg_class where oid = 'public.motivos_clasificacion'::regclass), 'permisos y seguridad por fila');
rollback;

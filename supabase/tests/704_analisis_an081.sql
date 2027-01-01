-- AN-08.1: revisión antes de despachar, decisión de ingreso, marcha declarada, pendientes documentales, cruces de envasado e incidencias. Datos inventados; todo se deshace.
\set QUIET on
\pset tuples_only on
\pset format unaligned
begin;
insert into public.ubicaciones (nombre, pais, tipo, lat, lon) select v.n, 'PE', v.t::public.tipo_ubicacion, -15.8, -70 from (values ('Puno', 'destino'), ('Fábrica 704', 'fabrica')) v (n, t)
 where not exists (select 1 from public.ubicaciones u where u.nombre = v.n or (v.t = 'fabrica' and u.tipo = 'fabrica'));
\ir apoyo/salidas_calidad_base.sql
update public.calidad_autorizados set retirado_en = now(), motivo_retiro = 'Datos de otra prueba' where retirado_en is null;
insert into public.calidad_autorizados (usuario_id, cargo, motivo) values (:'sup', 'titular', 'Prueba 704');
update public.trabajadores set activo = false; update public.jefes_turno set activo = false;
insert into public.jefes_turno (nombre, pin_hash) values ('Jefe 704', 'x') returning id as j1 \gset
insert into public.trabajadores (nombre, usuario_id, categoria, area) values ('Ficha Sup 704', :'sup', 'otro', 'oficina'), ('Ficha Log 704', :'log', 'otro', 'oficina'), ('Ficha Pro 704', :'pro', 'otro', 'oficina');
select pg_temp.verificar((select not activo from public.controles_produccion where clave = 'revision_despacho'), 'la exigencia nueva se instala apagada');
create function pg_temp.hace(p interval) returns timestamptz language sql as $$ select now() - p $$;
create function pg_temp.estado(p_lote uuid) returns text language sql as $$ select estado from public.lotes_producidos where id = p_lote $$;
create function pg_temp.sit(p_lote uuid) returns text language sql as $$ select public.ana_lote(p_lote) ->> 'situacion' $$;
create function pg_temp.motivo(p_lote uuid) returns text language sql as $$ select string_agg(x ->> 'motivo' || '=' || (x ->> 'resuelve'), ' | ') from jsonb_array_elements(public.ana_lote(p_lote) -> 'revision') x $$;
create function pg_temp.cargar(p_camion uuid, p_lote uuid, p_n int default 10) returns text language sql as $$ select pg_temp.error_de(format('select public.cargar_lote_producido(%L, %L, %s)', p_camion, p_lote, p_n)) $$;
create function pg_temp.reservar(p_pedido uuid, p_lote uuid) returns text language sql as $$ select pg_temp.error_de(format('select public.exi_reservar(%L)', jsonb_build_object('uid', gen_random_uuid(), 'pedido_id', p_pedido, 'lote_id', p_lote, 'cantidad', 20))) $$;
create function pg_temp.revisar(p_lote uuid, p jsonb default '{}') returns uuid language sql as $$
  select public.ana_revisar_liberacion(p_lote, jsonb_build_object('uid', gen_random_uuid(), 'motivo', 'Se revisó el informe y su muestra', 'version_lote', v ->> 'version', 'evidencia', v ->> 'huella') || p) from (select public.ana_lote(p_lote) as v) q $$;
create function pg_temp.huella() returns text language sql security definer as $$
  select md5(string_agg(t, '|')) from (select (select string_agg(l::text, ',' order by l.id) from public.lotes_producidos l) as t union all select (select string_agg(m::text, ',' order by m.id) from public.movimientos_lote m) union all select (select string_agg(a::text, ',' order by a.id) from public.analisis_lote a)
    union all select (select string_agg(c::text, ',' order by c.id) from public.cambios_estado_lote c) union all select (select string_agg(p::text, ',' order by p.id) from public.pruebas_rojo_fenol p)) q $$;
grant execute on all functions in schema pg_temp to authenticated;
-- Un informe anterior al registro de cobertura no dice qué producción cubre.
create function pg_temp.antiguo(p_codigo text, p_producto uuid, p_pres text default 'saco_50') returns uuid language plpgsql as $$
declare v uuid := pg_temp.lote(p_codigo, p_producto, 'liberado', p_pres);
begin insert into public.analisis_lote (lote_id, tipo, laboratorio, numero_informe, archivos, creado_en) values (v, 'laboratorio', 'Laboratorio 704', 'INF-' || p_codigo, array['calidad/' || v || '/i.pdf'], clock_timestamp()); return v; end $$;
update public.pedidos set producto_id = :'prod', presentacion = 'saco_50' where id = :'ped';
select pg_temp.antiguo('R-VIEJO', :'prod') as viejo, pg_temp.antiguo('R-LOCAL', :'ploc', 'saco_40') as vloc, pg_temp.lote('R-SIN', :'prod') as sinev \gset
set constraints all immediate; set constraints all deferred;
select pg_temp.huella() as antes \gset
select pg_temp.como(:'adm');
savepoint base;

-- ═════ Consultar no escribe
set role authenticated; select pg_temp.como(:'sup');
select public.ana_lotes_terminado() is not null, public.ana_laboratorio() is not null, public.ana_buscar_lotes('{}') is not null, public.ana_expediente(:'viejo') is not null, public.ana_certificado_ver(:'viejo') is not null, public.calidad_lote_ficha(:'viejo') is not null \g /dev/null
select pg_temp.verificar(pg_temp.huella() = :'antes', 'las consultas dejan idénticos lotes, movimientos, análisis, estados y pruebas');

-- ═════ Situación: el estado original se conserva y el motivo va aparte
select pg_temp.verificar(pg_temp.sit(:'lib') like 'Liberado%' and public.ana_lote(:'lib') -> 'revision' = '[]', 'con evidencia vigente la liberación se sostiene');
select pg_temp.verificar(pg_temp.sit(:'viejo') = 'Revisión requerida' and pg_temp.estado(:'viejo') = 'liberado' and pg_temp.motivo(:'viejo') like '%no dice qué producción cubre=revision%', 'sin cobertura declarada pide revisión y el lote sigue liberado');
select pg_temp.verificar(pg_temp.motivo(:'sinev') like '%=evidencia%', 'sin análisis lo que falta es evidencia, no una firma');
select pg_temp.verificar((select bool_and(case when x ->> 'id' = :'viejo' then x ->> 'situacion' = 'Revisión requerida' else true end) and count(*) filter (where x ->> 'id' = :'viejo') = 1 from jsonb_array_elements(public.ana_lotes_terminado()) x)
  and public.ana_laboratorio() -> 'revision' ? :'viejo' and public.ana_expediente(:'viejo') -> 'situacion' ->> 'situacion' = 'Revisión requerida' and public.calidad_lote_ficha(:'viejo') ->> 'revision' like '%no dice qué producción cubre%'
  and jsonb_array_length(public.ana_certificado_ver(:'viejo') -> 'revision') = 1, 'AN-03, AN-04, AN-05 y la ficha del lote dicen lo mismo');

-- ═════ Apagado avisa; encendido exige
select pg_temp.como(:'log');
savepoint apagado;
select pg_temp.verificar(pg_temp.cargar(:'a1', :'viejo') is null, 'apagado no impide la carga');
rollback to apagado;
reset role; update public.controles_produccion set activo = true where clave = 'revision_despacho'; savepoint prendido;
set role authenticated; select pg_temp.como(:'log');
select pg_temp.verificar(pg_temp.cargar(:'a1', :'lib') is null, 'operación válida: el lote con evidencia vigente se carga');
select pg_temp.verificar(pg_temp.cargar(:'a1', :'viejo') like '%revisión requerida de Calidad%', 'cobertura insuficiente: no se carga');
select pg_temp.verificar(pg_temp.cargar(:'a1', :'ana') like '%sin dictamen de liberación vigente%', 'sin dictamen no se carga');
select pg_temp.verificar(pg_temp.reservar(:'ped', :'viejo') is not null and pg_temp.reservar(:'ped', :'lib') is null, 'tampoco se reserva, y el que sí cumple se reserva');
reset role;
select pg_temp.verificar(pg_temp.error_de(format('insert into public.movimientos_lote (lote_id, tipo, unidades, kg, asignacion_id) values (%L, ''carga'', -1, -50, %L)', :'viejo', :'a1')) like '%revisión requerida%', 'ni por el libro de movimientos');
rollback to prendido;

-- ═════ La producción cambió con el lote ya en el camión: cierre de carga y Portería
set role authenticated; select pg_temp.como(:'log'); select pg_temp.cargar(:'a1', :'lib') is null \g /dev/null
reset role;
delete from public.analisis_lote where lote_id = :'lib'; 
update public.lotes_producidos set estado = 'liberado' where id = :'lib' and estado <> 'liberado';
select pg_temp.verificar(pg_temp.estado(:'lib') = 'liberado' and exists (select 1 from public.ana__revision(:'lib')), 'el respaldo dejó de alcanzar con el lote a bordo');
select pg_temp.verificar(pg_temp.error_de(format('update public.asignaciones set fin_carga = now() where id = %L', :'a1')) like '%revisión requerida%', 'no se cierra la carga');
select pg_temp.verificar(pg_temp.error_de(format('update public.asignaciones set salida_porteria = now(), salida_porteria_autorizada = true where id = %L', :'a1')) like '%revisión requerida%', 'ni se autoriza la salida, por cualquier vía');
select pg_temp.verificar((select impide and causa = 'revisión requerida' and not admite_excepcion from public.calidad_antes_de_salir(array[:'a1']::uuid[], '{}') where lote = 'P66-LIB'), 'Portería lo ve antes de intentarlo');
rollback to prendido;

-- ═════ Venta local: la misma regla al cargar y al salir
select pg_temp.nota('R-NOTA', :'uni', :'ter', :'ploc') as nt \gset
select id as nl from public.vl_lineas where nota_id = :'nt' \gset
set role authenticated; select pg_temp.como(:'log');
create function pg_temp.local(p_nota uuid, p_linea uuid, p_lote uuid) returns text language sql as $$ select pg_temp.error_de(format('select public.vl_cargar(%L, %L)', p_nota, jsonb_build_array(jsonb_build_object('linea_id', p_linea, 'lote_id', p_lote, 'sacos', 10)))) $$;
select pg_temp.verificar(pg_temp.local(:'nt', :'nl', :'vloc') like '%revisión requerida%', 'la venta local no carga un lote por revisar');
select pg_temp.verificar(pg_temp.local(:'nt', :'nl', :'loc') is null, 'y carga el que cumple');
reset role; delete from public.analisis_lote where lote_id = :'loc'; update public.lotes_producidos set estado = 'liberado' where id = :'loc' and estado <> 'liberado';
set role authenticated; select pg_temp.como(:'gua');
select pg_temp.verificar(pg_temp.error_de(format('select public.vl_salida(%L, %L, %L)', :'nt', '066VLO', 'Retira 66')) like '%revisión requerida%', 'ni sale si dejó de cumplir');
reset role; rollback to prendido;

-- ═════ Revisar: quién, con qué y hasta cuándo vale
set role authenticated; select pg_temp.como(:'pro');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.revisar(%L)', :'viejo')) like '42501%', 'la revisión es de una persona autorizada');
select pg_temp.como(:'sup');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.revisar(%L, %L)', :'viejo', '{"motivo": "ok"}')) like '%fundamento%', 'lleva fundamento');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.revisar(%L, %L)', :'viejo', '{"evidencia": "otra"}')) like '%Cambió la evidencia%', 'una pantalla vieja no decide');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.revisar(%L)', :'sinev')) like '%no reemplaza la evidencia%', 'una confirmación no reemplaza el análisis que falta');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.revisar(%L)', :'ret')) like '%no está liberado%', 'ni levanta una retención');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.revisar(%L)', :'lib')) like '%no tiene nada por revisar%', 'ni se usa donde no hace falta');
select gen_random_uuid() as u \gset
select pg_temp.revisar(:'viejo', jsonb_build_object('uid', :'u')) as r1 \gset
select pg_temp.verificar(pg_temp.revisar(:'viejo', jsonb_build_object('uid', :'u')) = :'r1'::uuid and (select count(*) = 1 from public.ana_dictamenes where lote_id = :'viejo' and decision = 'revisado'), 'repetir el envío no duplica');
select pg_temp.verificar(pg_temp.estado(:'viejo') = 'liberado' and public.ana_lote(:'viejo') -> 'revision' = '[]' and public.ana_lote(:'viejo') -> 'liberacion' is not null, 'revisado: el estado no cambia y queda al día');
select pg_temp.verificar(exists (select 1 from jsonb_array_elements(public.ana_expediente(:'viejo') -> 'antecedentes') a where a ->> 'titulo' = 'Liberación revisada'), 'la causa resuelta queda como antecedente');
select pg_temp.como(:'log'); savepoint revisado;
select pg_temp.verificar(pg_temp.cargar(:'a1', :'viejo') is null, 'ya se puede cargar');
rollback to revisado; reset role;
insert into public.movimientos_lote (lote_id, tipo, unidades, kg, creado_en) values (:'viejo', 'produccion', 20, 1000, clock_timestamp()); set constraints all immediate; set constraints all deferred;
select pg_temp.verificar(pg_temp.estado(:'viejo') <> 'liberado' or exists (select 1 from public.ana__revision(:'viejo') where resuelve = 'evidencia'), 'con producción nueva la revisión anterior deja de valer y pide evidencia');
set role authenticated; select pg_temp.como(:'log');
select pg_temp.verificar(pg_temp.cargar(:'a1', :'viejo') is not null, 'y no se despacha');
reset role; rollback to prendido;

-- ═════ Requisito especial de un pedido: solo ese pedido
insert into public.parametros_analisis (producto_id, momento, nombre, unidad, tipo, minimo, maximo, obligatorio, retiene, orden) values (:'prod', 'planta', 'Humedad 704', '%', 'numero', null, 13, true, false, 1) returning id as par \gset
set constraints all immediate; set constraints all deferred;
select pg_temp.lote('R-ESP', :'prod') as esp \gset
select pg_temp.respaldar(:'esp');
insert into public.analisis_lote (lote_id, tipo, valores, archivos, cubre_lote, version_lote, creado_en) values (:'esp', 'planta', jsonb_build_object(:'par', 12.5), '{}', true, public.calidad__version_lote(:'esp'), clock_timestamp());
insert into public.clientes (razon_social, pais) values ('Otro cliente 704', 'PE') returning id as cli2 \gset
insert into public.pedidos (cliente_id, producto, producto_id, presentacion, destino_id, incoterm, estado, toneladas, entrega_hasta) values (:'cli2', 'Harina de prueba 66', :'prod', 'saco_50', :'dest', 'CPT', 'confirmado', 29, current_date + 30) returning id as ped2 \gset
update public.ana_fichas f set definicion = f.definicion || jsonb_build_object('condiciones', jsonb_build_array(jsonb_build_object('tipo', 'Cliente', 'quien', r.quien, 'ref_tipo', r.ref_tipo, 'ref_id', r.ref_id, 'clave', :'par', 'etapa', 'planta', 'nombre', 'Humedad 704', 'unidad', '%', 'maximo', 12)))
  from public.ana__condicion_ref('Cliente', 'Cliente de prueba 66', null) r where f.producto_id = :'prod' and f.estado = 'vigente';
set role authenticated; select pg_temp.como(:'log');
select pg_temp.verificar(pg_temp.reservar(:'ped', :'esp') like '%No apto%' and pg_temp.reservar(:'ped2', :'esp') is null, 'la condición comercial detiene solo a su pedido');
select pg_temp.como(:'sup');
select pg_temp.verificar(public.ana_lote(:'esp') -> 'revision' = '[]', 'y no aparece como pendiente general del lote');
reset role; rollback to base;

-- ═════ Agotado con el dictamen abierto
insert into public.movimientos_lote (lote_id, tipo, motivo_tipo, motivo, unidades, kg) values (:'ana', 'ajuste', 'otro', 'Agotado', -100, -5000);
set role authenticated; select pg_temp.como(:'sup');
select pg_temp.verificar(pg_temp.sit(:'ana') = 'Documental histórico' and pg_temp.estado(:'ana') = 'en_analisis', 'agotado: pendiente documental, sin dictamen retroactivo');
select pg_temp.verificar(public.ana_buscar_lotes('{"calidad": "documental"}') -> 'lotes' @> jsonb_build_array(jsonb_build_object('id', :'ana')) and not public.ana_laboratorio() -> 'por_enviar' @> to_jsonb(:'ana'::text), 'tiene su filtro y sale de la cola de análisis');
reset role; insert into public.movimientos_lote (lote_id, tipo, motivo_tipo, motivo, unidades, kg) values (:'ana', 'ajuste', 'otro', 'Apareció saldo', 10, 500);
set role authenticated;
select pg_temp.verificar(pg_temp.sit(:'ana') <> 'Documental histórico', 'si vuelve a tener saldo se reevalúa solo');
reset role; rollback to base;

-- ═════ Salida anterior al dictamen: se conserva aunque después se libere
insert into public.movimientos_lote (lote_id, tipo, unidades, kg, asignacion_id, creado_en) values (:'ana', 'carga', -40, -2000, :'a2', now() - interval '3 days');
update public.asignaciones set salida_porteria = now() - interval '3 days', salida_porteria_autorizada = false, salida_porteria_motivo = 'Salió antes' where id = :'a2';
insert into public.cambios_estado_lote (lote_id, estado_anterior, estado_nuevo, motivo, automatico, creado_en) values (:'ana', 'en_produccion', 'en_analisis', 'Inicio', true, now() - interval '5 days');
update public.lotes_producidos set estado = 'liberado' where id = :'ana';
set role authenticated; select pg_temp.como(:'sup');
select pg_temp.verificar((select count(*) = 1 from jsonb_array_elements(public.ana_expediente(:'ana') -> 'incidencias') i where i ->> 'titulo' = 'Salida anterior al dictamen' and i ->> 'categoria' = 'operativa' and (i ->> 'kg')::numeric = 2000), 'la salida previa al dictamen sigue a la vista con el lote ya liberado');
reset role; rollback to base;
insert into public.movimientos_lote (lote_id, tipo, unidades, kg, asignacion_id) values (:'lib', 'carga', -40, -2000, :'a2');
set role authenticated; select pg_temp.como(:'sup');
select pg_temp.verificar((select d ->> 'efectiva' is null and (d ->> 'kg')::numeric = 2000 from jsonb_array_elements(public.ana_expediente(:'lib') -> 'destinos') d), 'cargado y descontado sin salida confirmada no figura como salido');
reset role; insert into public.movimientos_lote (lote_id, tipo, unidades, kg, asignacion_id) values (:'lib', 'devolucion', 40, 2000, :'a2');
set role authenticated;
select pg_temp.verificar(jsonb_array_length(public.ana_expediente(:'lib') -> 'destinos') = 0, 'la descarga compensa solo su propio movimiento');
reset role; rollback to base;

-- ═════ Decisión de ingreso: por identificador de recepción y lote
insert into public.proveedores (codigo, nombre) values ('P704', 'Proveedor 704') returning id as prov \gset
insert into public.productos (nombre, presentacion, tipo_material) values ('Grano 704', 'Granel', 'materia_prima') returning id as gra \gset
insert into public.silos (codigo, nombre, tipo, capacidad_kg) values ('S704', 'Silo 704', 'silo', 50000) returning id as sil \gset
create function pg_temp.recibir(p_cod text, p_estado text, p_decision text, p_prov uuid, p_gra uuid, p_sil uuid) returns uuid language plpgsql as $$
declare l uuid; r uuid;
begin
  insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, kg_producidos, clase) values (p_gra, p_cod, current_date, 'granel', p_estado, 'recepcion', 1000, 'materia_prima') returning id into l;
  insert into public.movimientos_lote (lote_id, tipo, kg) values (l, 'recepcion', 1000);
  insert into public.recepciones_planta (tipo, fecha, proveedor_id, producto_id, placa, bruto_kg, tara_kg, silo_id, lote_id, humedad_base, impurezas_base, estado, entrada_en, decision, decision_autoriza, decision_en, decision_motivo)
    values ('materia_prima', now() - interval '2 hours', p_prov, p_gra, '704AAA', 2000, 1000, p_sil, l, 13, 1, 'cerrada', now() - interval '2 hours', p_decision, (select id from public.usuarios where nombre = 'Persona Alm66'), now() - interval '1 hour', 'Prueba') returning id into r; return r;
end $$;
select pg_temp.recibir('M-OK', 'liberado', 'aceptada', :'prov', :'gra', :'sil') as r1, pg_temp.recibir('M-SIN', 'liberado', null, :'prov', :'gra', :'sil') as r2, pg_temp.recibir('M-CON', 'retenido', 'aceptada', :'prov', :'gra', :'sil') as r3 \gset
set role authenticated; select pg_temp.como(:'sup');
select public.ana_ingresos(array[:'r1', :'r2', :'r3']::uuid[]) as ing \gset
select pg_temp.verificar(:'ing'::jsonb -> :'r1' ->> 'texto' = 'Aceptado' and :'ing'::jsonb -> :'r1' ->> 'fuente' = 'Báscula' and :'ing'::jsonb -> :'r1' ->> 'en' is not null and :'ing'::jsonb -> :'r1' ->> 'usuario' is not null, 'dice qué se decidió, dónde, cuándo y quién');
select pg_temp.verificar(:'ing'::jsonb -> :'r2' ->> 'texto' = 'Sin decisión registrada', 'un lote liberado o con saldo no prueba la aceptación');
select pg_temp.verificar(:'ing'::jsonb -> :'r3' ->> 'texto' = 'Revisar origen' and jsonb_array_length(:'ing'::jsonb -> :'r3' -> 'evidencias') >= 1, 'misma placa, otra recepción: la contradicción se muestra y no alcanza a la primera');
reset role;
-- ═════ Origen: lo externo tiene recepción; lo que salió de la planta tiene turno generador o se dice que falta el vínculo
insert into public.productos (nombre, presentacion, tipo_material) values ('Extrusado 704', 'Granel', 'subproducto') returning id as pex \gset
insert into public.lineas_planta (codigo, nombre) values ('prueba_revision', 'Harina 704') returning id as lin \gset
select id as dia from public.turnos_plantilla order by 1 limit 1 \gset
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, hora_inicio, hora_fin, abierto_en) select :'lin', (i at time zone 'America/La_Paz')::date, :'dia', :'j1', (i at time zone 'America/La_Paz')::time, ((i + interval '6 hours') at time zone 'America/La_Paz')::time, i from (select now() - interval '3 hours' as i) q returning id as tur \gset
create function pg_temp.insumo(p_cod text, p_prod uuid, p_turno uuid) returns uuid language plpgsql as $$
declare v uuid; begin insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, kg_producidos, clase, turno_id) values (p_prod, p_cod, current_date, 'granel', 'liberado', 'produccion', 800, 'subproducto', p_turno) returning id into v;
  insert into public.movimientos_lote (lote_id, tipo, kg) values (v, 'produccion', 800); return v; end $$;
select pg_temp.insumo('EXT-704', :'pex', :'tur') as ex1, pg_temp.insumo('EXT-705', :'pex', null) as ex2, (select lote_id from public.recepciones_planta where id = :'r1') as mp \gset
create function pg_temp.consume(p_turno uuid, p_lote uuid, p_kg numeric) returns void language plpgsql as $$
declare e uuid; begin insert into public.eventos_turno (turno_id, uid, tipo, kg, clase, silo_id) values (p_turno, gen_random_uuid(), 'consumo', p_kg, 'materia_prima', (select id from public.silos where codigo = 'S704')) returning id into e; insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id) values (p_lote, 'consumo', -p_kg, e); end $$;
select pg_temp.consume(:'tur', :'ex1', 500), pg_temp.consume(:'tur', :'ex2', 100), pg_temp.consume(:'tur', :'mp', 400) \g /dev/null
insert into public.eventos_turno (turno_id, uid, tipo, kg, lote_id, silo_id, producto_id, asiento_estimado) values (:'tur', gen_random_uuid(), 'llenado', 900, :'lib', :'sil', :'prod', true) returning id as ell \gset
insert into public.movimientos_lote (lote_id, tipo, unidades, kg, evento_turno_id) values (:'lib', 'produccion', 18, 900, :'ell');
set role authenticated; select pg_temp.como(:'sup');
select public.ana_expediente(:'lib') as exp \gset
select pg_temp.verificar((select count(*) = 3 and sum((o ->> 'kg')::numeric) = 1000 and bool_and(case o ->> 'codigo' when 'M-OK' then o ->> 'tipo' = 'externo' and o -> 'ingreso' ->> 'texto' = 'Aceptado' and o ->> 'proveedor' = 'Proveedor 704'
  when 'EXT-704' then o ->> 'tipo' = 'subproducto' and (o -> 'generador' ->> 'vinculo')::boolean and o -> 'generador' ->> 'linea' = 'Harina 704' and (o -> 'generador' ->> 'generado_kg')::numeric = 800 and (o -> 'generador' ->> 'reutilizado_kg')::numeric = 500 and o -> 'ingreso' = 'null'
  else not (o -> 'generador' ->> 'vinculo')::boolean end) from jsonb_array_elements(:'exp'::jsonb -> 'origen') o), 'lo externo lleva su decisión; el subproducto, su turno generador o la falta de vínculo');
select pg_temp.verificar((select count(*) = 1 and bool_and((j ->> 'consumo_kg')::numeric = 1000 and (j ->> 'producto_kg')::numeric = 900 and j -> 'formulas' = '[]' and jsonb_array_length(j -> 'consumos') = 3) from jsonb_array_elements(:'exp'::jsonb -> 'jornadas') j), 'el consumo de la jornada aparece una sola vez, con su método, y sin fórmula registrada no se compara');
reset role; rollback to base;

-- ═════ Rojo fenol: extrusora y hora según la marcha declarada
insert into public.lineas_planta (codigo, nombre) values ('prueba_revision', 'Harina 704') returning id as lin \gset
insert into public.etapas_planta (linea_id, orden, nombre) values (:'lin', 1, 'Extrusado') returning id as eta \gset
insert into public.equipos_planta (linea_id, etapa_id, nombre) values (:'lin', :'eta', 'Extrusora A') returning id as e1 \gset
insert into public.equipos_planta (linea_id, etapa_id, nombre) values (:'lin', :'eta', 'Extrusora B') returning id as e2 \gset
select id as dia from public.turnos_plantilla order by 1 limit 1 \gset
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, hora_inicio, hora_fin, abierto_en) select :'lin', (i at time zone 'America/La_Paz')::date, :'dia', :'j1', (i at time zone 'America/La_Paz')::time, ((i + interval '6 hours') at time zone 'America/La_Paz')::time, i from (select now() - interval '3 hours' as i) q returning id as tur \gset
insert into public.turno_marcha (uid, turno_id, equipo_id, accion, ocurrido_en) values (gen_random_uuid(), :'tur', :'e1', 'inicio', now() - interval '2 hours');
create function pg_temp.pro(p jsonb) returns uuid language sql as $$ select public.ana_proceso_registrar(jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'rojo_fenol', 'resultado', 'adecuado', 'tomada_en', now() - interval '5 minutes') || p) $$;
grant execute on all functions in schema pg_temp to authenticated;
set role authenticated; select pg_temp.como(:'pro');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.pro(%L)', jsonb_build_object('turno_id', :'tur', 'equipo_id', :'e1', 'tomada_en', now() - interval '150 minutes', 'tardio_motivo', 'Se anotó después'))) like '%anterior al arranque declarado%', 'una muestra no es anterior al arranque');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.pro(%L)', jsonb_build_object('turno_id', :'tur', 'equipo_id', null))) is not null, 'la extrusora es obligatoria');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.pro(%L)', jsonb_build_object('turno_id', :'tur', 'equipo_id', :'e1', 'tomada_en', now() - interval '90 minutes'))) is not null, 'un registro tardío pide motivo');
select gen_random_uuid() as u \gset
select pg_temp.pro(jsonb_build_object('uid', :'u', 'turno_id', :'tur', 'equipo_id', :'e1')) as p1 \gset
select pg_temp.verificar(pg_temp.pro(jsonb_build_object('uid', :'u', 'turno_id', :'tur', 'equipo_id', :'e1')) = :'p1'::uuid, 'un reintento devuelve la misma muestra');
select pg_temp.verificar((select tomada_en = now() - interval '5 minutes' and creado_en > tomada_en and registrado_por = :'pro' from public.pruebas_rojo_fenol where id = :'p1'), 'guarda por separado la toma, el registro y el responsable');
select pg_temp.verificar(pg_temp.pro(jsonb_build_object('turno_id', :'tur', 'equipo_id', :'e2')) is not null, 'sin marcha declarada la prueba se admite y la falta queda señalada');
reset role; rollback to base;

-- ═════ Envasado: coincidencia de horarios y partidas de varios silos
insert into public.lineas_planta (codigo, nombre) values ('prueba_revision', 'Harina 704') returning id as lin \gset
insert into public.silos (codigo, nombre, tipo, capacidad_kg) values ('S704', 'Silo 704', 'silo', 50000), ('T704', 'Silo 704 bis', 'silo', 50000);
create function pg_temp.envasar(p_silo text, p_lin uuid, p_prod uuid, p_lote uuid, p_de interval, p_a interval, p_n int) returns void language sql as $$
  insert into public.envasados_silo (uid, silo_id, linea_id, producto_id, presentacion, unidades, kg, peso_origen, iniciado_en, envasado_en, detalle) select gen_random_uuid(), s.id, p_lin, p_prod, 'saco_50', p_n, p_n * 50, 'nominal', now() - p_de, now() - p_a, jsonb_build_object('partes', jsonb_build_array(jsonb_build_object('lote_id', p_lote))) from public.silos s where s.codigo = p_silo $$;
select pg_temp.envasar('S704', :'lin', :'prod', :'lib', '5 hours', '4 hours', 20), pg_temp.envasar('T704', :'lin', :'prod', :'lib', '5 hours', '4 hours', 20) \g /dev/null
select pg_temp.verificar(public.ana__envasados_cruce(:'lib') = '[]', 'dos silos a la vez es una operación normal');
select pg_temp.envasar('S704', :'lin', :'prod', :'ana', '270 minutes', '210 minutes', 30) \g /dev/null
set role authenticated; select pg_temp.como(:'sup');
select pg_temp.verificar((select count(*) = 1 and bool_and(i ->> 'titulo' = 'Envasados que se cruzan en el silo' and not (i -> 'cruce' ->> 'mismos_datos')::boolean and i ->> 'accion' like '%no un duplicado demostrado%' and i -> 'cruce' -> 'lotes' = '["P66-ANA", "P66-LIB"]') from jsonb_array_elements(public.ana_expediente(:'lib') -> 'incidencias') i where i ->> 'tipo' = 'envasado'), 'el cruce se señala con sus lotes, sin llamarlo duplicado');
reset role; select pg_temp.verificar((select count(*) = 3 from public.envasados_silo where linea_id = :'lin' and anulado_en is null), 'y no anula nada');
rollback to base;

-- ═════ Permisos
set role authenticated; select pg_temp.como(:'pla');
select pg_temp.verificar(pg_temp.error_de(format('select public.ana_revisar_liberacion(%L, %L)', :'viejo', jsonb_build_object('uid', gen_random_uuid()))) like '42501%', 'la cuenta de tableta no revisa');
set role anon;
select pg_temp.verificar(pg_temp.error_de('select public.ana_ingresos(''{}'')') like '42501%', 'sin sesión no hay acceso');
reset role;
rollback;

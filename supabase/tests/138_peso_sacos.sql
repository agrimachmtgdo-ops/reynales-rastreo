-- Almacén · Fase C2a: tara habitual, sobrepeso del vehículo y conteo de sacos.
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

insert into auth.users (email) values ('alm138@reynales.test') returning id as alm \gset
update public.usuarios set activo = true, perfiles = '{almacen}' where id = :'alm';
insert into auth.users (email) values ('log138@reynales.test') returning id as log \gset
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';
insert into auth.users (email) values ('com138@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
insert into auth.users (email) values ('adm138@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
insert into public.clientes (razon_social, pais) values ('Cliente 138', 'BO') returning id as cli \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
select id as dst from public.ubicaciones where nombre = 'Puno' \gset
insert into public.transportistas (razon_social) values ('Trans 138') returning id as t1 \gset
select id as har from public.productos where nombre = 'Harina Integral' \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer 138') returning id as c1 \gset

-- Referencias de la Ley 441 y datos del vehículo
select pg_temp.verificar(public.peso_bruto_referencia('C2') = 18000 and public.peso_bruto_referencia('T3S3') = 45000
  and public.peso_bruto_referencia('C3R3') = 45000 and public.peso_bruto_referencia('X') is null, 'pesos de referencia por configuración');
select pg_temp.verificar(pg_temp.error_de($$insert into public.vehiculos (transportista_id, placa, configuracion) values ((select id from public.transportistas where razon_social = 'Trans 138'), '1389ZZZ', 'T9')$$) is not null, 'configuración no válida se rechaza');
select pg_temp.verificar(pg_temp.error_de($$insert into public.vehiculos (transportista_id, placa, peso_bruto_max_kg) values ((select id from public.transportistas where razon_social = 'Trans 138'), '1388ZZZ', 500)$$) is not null, 'peso máximo fuera de rango se rechaza');
insert into public.vehiculos (transportista_id, placa, configuracion, peso_bruto_max_kg)
  values (:'t1', '1380ABC', 'T3S3', 45000) returning id as v1 \gset
insert into public.misiones (cliente_id, origen_id, destino_id, producto_id, factura)
  values (:'cli', :'fab', :'dst', :'har', 'F-138') returning id as m1 \gset

-- Tres viajes anteriores con tara ~15.000 kg
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, tara_kg, peso_bruto_kg, fin_carga)
select :'m1', :'t1', :'c1', :'v1', x, x + 29000, now() - (n || ' days')::interval
  from (values (15000, 3), (15100, 2), (14950, 1)) v(x, n);
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id)
  values (:'m1', :'t1', :'c1', :'v1') returning id as a1 \gset
select pg_temp.verificar((select mediana = 15000 and viajes = 3 from public.tara_habitual(:'v1', :'a1')), 'tara habitual = mediana de los viajes anteriores');

-- Balanza (logística): tara fuera de lo habitual y sobrepeso
select pg_temp.como(:'log');
set role authenticated;
select public.registrar_balanza(:'a1', 'T-1', 46000, 15200, null);
select pg_temp.verificar((select count(*) = 0 from public.eventos where asignacion_id = :'a1' and detalle ->> 'motivo' = 'tara_anomala'), 'tara dentro del 3 %: sin alerta');
select pg_temp.verificar((select count(*) = 1 from public.eventos where asignacion_id = :'a1' and detalle ->> 'motivo' = 'sobrepeso'
  and (detalle ->> 'exceso_kg')::numeric = 1000 and (detalle ->> 'dentro_tolerancia')::boolean), 'sobrepeso de 1.000 kg dentro de la tolerancia: alerta');
select public.registrar_balanza(:'a1', 'T-1', 46000, 16000, null);
select pg_temp.verificar((select count(*) = 1 from public.eventos where asignacion_id = :'a1' and detalle ->> 'motivo' = 'tara_anomala'
  and (detalle ->> 'habitual_kg')::numeric = 15000 and (detalle ->> 'diferencia_pct')::numeric = 6.7), 'tara 6,7 % sobre lo habitual: alerta');
select pg_temp.verificar((select count(*) = 1 from public.eventos where asignacion_id = :'a1' and detalle ->> 'motivo' = 'sobrepeso'), 'mismo bruto: no repite la alerta de sobrepeso');
select public.registrar_balanza(:'a1', 'T-1', 44000, 15000, null);
select pg_temp.verificar((select count(*) = 1 from public.eventos where asignacion_id = :'a1' and detalle ->> 'motivo' = 'sobrepeso'), 'bajo el máximo: sin alerta nueva');
reset role;

-- Pocos viajes: sin alerta de tara
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1381ABC') returning id as v2 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, tara_kg)
  values (:'m1', :'t1', :'c1', :'v2', 10000) returning id as a0 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id)
  values (:'m1', :'t1', :'c1', :'v2') returning id as a2 \gset
select pg_temp.como(:'log');
set role authenticated;
select public.registrar_balanza(:'a2', 'T-2', 40000, 14000, null);
select pg_temp.verificar((select count(*) = 0 from public.eventos where asignacion_id = :'a2' and detalle ->> 'motivo' in ('tara_anomala', 'sobrepeso')), 'con menos de 3 viajes y sin máximo: sin alertas');
reset role;

-- Lotes en sacos del camión a1: 300 + 280
insert into public.cargas_lote (asignacion_id, producto_id, lote, presentacion, unidades, kg)
values (:'a1', :'har', 'L138-A', 'saco_50', 300, 15000), (:'a1', :'har', 'L138-B', 'saco_50', 280, 14000);
select public.registrar_inspeccion(:'a1', (select jsonb_object_agg(k, true) from jsonb_object_keys(public.puntos_inspeccion()) k), null, 'aprobado', null, '{}');

select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.cerrar_carga('%s', '[{"numero":"S138-1"}]', null)$$, :'a1')) like '%Cuente los sacos%', 'sin conteo de sacos no se cierra');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_conteo_sacos('%s', null, 0, null)$$, :'a1')) like '%cuántos sacos%', 'el conteo es obligatorio');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_conteo_sacos('%s', 580, 3, null)$$, :'a1')) like '%qué lote%', 'con rotos hay que decir el lote');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_conteo_sacos('%s', 580, 3, 'OTRO')$$, :'a1')) like '%lotes del camión%', 'el lote de repuesto debe ser del camión');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_conteo_sacos('%s', 5, 9, null)$$, :'a1')) like '%rotos%', 'rotos no superan el total');
select public.registrar_conteo_sacos(:'a1', 580, 3, 'l138-b');
select pg_temp.verificar((select sacos_contados = 580 and sacos_rotos = 3 and lote_repuesto = 'L138-B' from public.asignaciones where id = :'a1'), 'conteo guardado con su lote de repuesto');
select pg_temp.verificar((select count(*) = 0 from public.eventos where asignacion_id = :'a1' and detalle ->> 'motivo' = 'sacos_diferencia'), 'conteo igual a los lotes: sin alerta');
select public.registrar_conteo_sacos(:'a1', 578, 0, null);
select pg_temp.verificar((select count(*) = 1 from public.eventos where asignacion_id = :'a1' and detalle ->> 'motivo' = 'sacos_diferencia' and (detalle ->> 'lotes')::int = 580), 'conteo distinto a los lotes: alerta');
select public.registrar_conteo_sacos(:'a1', 578, 0, null);
select pg_temp.verificar((select count(*) = 2 from public.eventos where asignacion_id = :'a1' and detalle ->> 'accion' = 'sacos_contados'), 'el mismo conteo no repite la nota');
select public.cerrar_carga(:'a1', '[{"numero":"S138-1"}]', null);
select pg_temp.verificar((select fin_carga is not null from public.asignaciones where id = :'a1'), 'con conteo la carga se cierra');

-- Granel: no pide conteo
reset role;
insert into public.cargas_lote (asignacion_id, producto_id, lote, presentacion, kg) values (:'a2', :'har', 'L138-G', 'granel', 26000);
select public.registrar_inspeccion(:'a2', (select jsonb_object_agg(k, true) from jsonb_object_keys(public.puntos_inspeccion()) k), null, 'aprobado', null, '{}');
select pg_temp.como(:'alm');
set role authenticated;
select public.cerrar_carga(:'a2', '[{"numero":"S138-2"}]', null);
select pg_temp.verificar((select fin_carga is not null and sacos_contados is null from public.asignaciones where id = :'a2'), 'a granel se cierra sin conteo');

-- Ajustes y permisos
select pg_temp.verificar(pg_temp.error_de('select public.fijar_ajustes_tara(5, 3)') like '%administrador%', 'solo el administrador cambia la tolerancia');
reset role;
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de('select public.fijar_ajustes_tara(50, 3)') like '%0,5 %', 'tolerancia en rango');
select public.fijar_ajustes_tara(5, 2);
select pg_temp.verificar((select valor::text = '5' from public.configuracion where clave = 'tara_tolerancia_pct'), 'tolerancia guardada');
select public.fijar_ajustes_tara(3, 3);
reset role;
select pg_temp.como(:'com');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_conteo_sacos('%s', 1, 0, null)$$, :'a1')) like '%Solo almacén%', 'comercial no cuenta sacos');
reset role;
set role anon;
select pg_temp.verificar(pg_temp.error_de(format($$select * from public.tara_habitual('%s')$$, :'v1')) is not null, 'anónimo no consulta la tara habitual');
reset role;

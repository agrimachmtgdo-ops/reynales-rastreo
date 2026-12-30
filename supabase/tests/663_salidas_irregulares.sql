-- Decisión 10 · Salida irregular: hora efectiva aparte de la de registro, responsable, motivo, condiciones y evidencia; un solo pendiente; cierre por otra persona de Gerencia.
-- Ningún registro mueve inventario ni carga. Con los controles como están: apagados.
\set QUIET on
\pset tuples_only on
\pset format unaligned
\ir apoyo/salidas_calidad_base.sql
update public.exi_politica set calidad_obligatoria = false;
select 'salidas/' || gen_random_uuid() || '.jpg' as foto, 'salidas/' || gen_random_uuid() || '.pdf' as acta \gset
insert into storage.objects (bucket_id, name) values ('erp', :'foto'), ('erp', :'acta');
select pg_temp.como(:'adm');
select public.cargar_lote_producido(:'a1', :'ana', 20), public.cargar_lote_producido(:'a2', :'lib', 20), public.cargar_lote_producido(:'a3', :'lib', 10) \g /dev/null
update public.asignaciones set liberado_en = now() - interval '2 hours', liberado_motivo = 'Prueba 663' where id in (:'a1', :'a2');
-- Foto de inventario y cargas: tiene que ser la misma al final de cada registro.
create function pg_temp.huella() returns text language sql as $$
  select md5(concat((select string_agg(m::text, '|' order by m.id) from public.movimientos_lote m), (select string_agg(c::text, '|' order by c.id) from public.cargas_lote c), (select string_agg(v::text, '|' order by v.id) from public.vl_cargas v),
                    (select string_agg(l.id || ':' || l.saldo_kg || ':' || l.estado, '|' order by l.id) from public.lotes_producidos l), (select string_agg(r::text, '|' order by r.id) from public.exi_reservas r)))
$$;
select pg_temp.huella() as antes \gset
savepoint inicio;

-- La marca de siempre: sin carga cerrada y con motivo. Nace un pendiente, sin evidencia y señalado.
set role authenticated; select pg_temp.como(:'gua');
select pg_temp.verificar(not public.porteria_marcar_salida(:'a3', 'Salió durante el relevo'), 'Portería registra la salida sin autorización');
select pg_temp.verificar((select count(*) = 1 and bool_and(estado = 'abierto' and origen = 'porteria' and not calculada and condiciones = array['Cierre de carga'] and evidencias = '[]' and registro = 'Persona Gua66' and responsable_salida = 'Persona Gua66' and not puede_tomar and not puede_cerrar)
  from public.salidas_irregulares_lista() where asignacion_id = :'a3'), 'genera exactamente un pendiente abierto, con la evidencia faltante');
reset role; rollback to inicio;

-- Con hora efectiva y evidencia.
set role authenticated; select pg_temp.como(:'gua');
select jsonb_build_object('asignacion_id', :'a1', 'salida_efectiva', now() - interval '40 minutes', 'motivo', 'Salió sin pasar por la garita', 'responsable', 'Jefe de despacho de turno', 'evidencia', jsonb_build_array(:'foto')) as reg \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.salida_irregular_registrar(%L)', :'reg'::jsonb || jsonb_build_object('salida_efectiva', now() + interval '5 minutes'))) like '%no puede ser futura%', 'nunca futura');
select pg_temp.verificar(pg_temp.error_de(format('select public.salida_irregular_registrar(%L)', :'reg'::jsonb || jsonb_build_object('salida_efectiva', now() - interval '150 minutes'))) like '%anterior a la carga cerrada%', 'ni anterior al fin de carga');
select pg_temp.verificar(pg_temp.error_de(format('select public.salida_irregular_registrar(%L)', :'reg'::jsonb - 'salida_efectiva')) like '%fecha y hora en que salió%', 'la hora efectiva es obligatoria');
select pg_temp.verificar(pg_temp.error_de(format('select public.salida_irregular_registrar(%L)', :'reg'::jsonb || '{"motivo": "corto"}')) like '%qué pasó%', 'el motivo también');
select pg_temp.verificar(pg_temp.error_de(format('select public.salida_irregular_registrar(%L)', :'reg'::jsonb - 'responsable')) like '%responsable%', 'y el responsable');
select pg_temp.verificar(pg_temp.error_de(format('select public.salida_irregular_registrar(%L)', :'reg'::jsonb || '{"evidencia": ["salidas/00000000-0000-0000-0000-000000000000.jpg"]}')) like '%no se subió bien%', 'un archivo inventado no vale como evidencia');
select public.salida_irregular_registrar(:'reg') as r1 \gset
select :'r1'::jsonb ->> 'id' as s1 \gset
select pg_temp.verificar((public.salida_irregular_registrar(:'reg') ->> 'repetida')::boolean and public.salida_irregular_registrar(:'reg') ->> 'id' = :'s1', 'repetir el registro devuelve el mismo, no otro');
select pg_temp.verificar(pg_temp.error_de(format('select public.porteria_marcar_salida(%L, %L)', :'a1', 'Otra marca del mismo camión')) like '%ya está marcada%', 'la puerta no se marca dos veces');
select pg_temp.verificar((select salida_efectiva = now() - interval '40 minutes' and registrada_en = now() and responsable_salida = 'Jefe de despacho de turno' and condiciones = array['Salida sin marcar en Portería en su momento', 'Sin liberar por Calidad: lote P66-ANA en análisis']
  and jsonb_array_length(evidencias) = 1 and placa = '066AAA' and conductor = 'Chofer 66' from public.salidas_irregulares_lista() where asignacion_id = :'a1'), 'hora efectiva y hora de registro por separado, con condiciones, responsable y evidencia');
select pg_temp.verificar((select not salida_autorizada from public.porteria_camiones('066AAA')), 'Portería la muestra sin autorización');
reset role;
select pg_temp.verificar((select salida_porteria_autorizada = false and salida_porteria = now() - interval '40 minutes' and etapa = 'en_ruta' from public.asignaciones where id = :'a1')
  and (select ocurrido_en = now() - interval '40 minutes' from public.eventos where asignacion_id = :'a1' and etapa_nueva = 'en_ruta'), 'nunca autorizada; el viaje empieza a la hora efectiva');
select pg_temp.verificar(pg_temp.huella() = :'antes', 'no movió inventario, cargas, saldos ni reservas');
select pg_temp.verificar((select count(*) = 1 from public.alarmas_fuentes(false) where tipo = 'salida_sin_autorizacion' and ref_id = :'a1'), 'la alarma de Portería (F6) sigue avisando');

-- El original no cambia por ningún camino.
select pg_temp.verificar(pg_temp.error_de(format('update public.salidas_irregulares set motivo = %L where id = %L', 'Otro motivo inventado', :'s1')) like '%no se modifica%' and pg_temp.error_de(format('delete from public.salidas_irregulares where id = %L', :'s1')) like '%no se borra%', 'el registro no se edita ni se borra');
select pg_temp.verificar(pg_temp.error_de(format('update public.salidas_irregulares_eventos set nota = %L where salida_id = %L', 'x', :'s1')) like '%no se borra ni se modifica%', 'tampoco su historia');
select pg_temp.como(:'log'); set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('update public.asignaciones set salida_porteria_autorizada = true where id = %L', :'a1')) like '42501%' and pg_temp.error_de(format('update public.asignaciones set salida_porteria = now() where id = %L', :'a1')) like '42501%', 'Logística no la convierte en autorizada ni le cambia la hora');
select pg_temp.verificar(pg_temp.error_de(format('delete from public.asignaciones where id = %L', :'a1')) is not null, 'ni la borra con el camión');
reset role;
select pg_temp.verificar(pg_temp.error_de(format('update public.asignaciones set salida_porteria_autorizada = true where id = %L', :'a1')) like '%no se modifica%' and pg_temp.error_de(format('update public.asignaciones set salida_porteria = now() where id = %L', :'a1')) like '%no se modifica%', 'ni una función interna o el soporte');

-- Regularización.
select public.erp__hoy() + 3 as plazo \gset
select public.alarmas_sincronizar(true) \g /dev/null
set role authenticated; select pg_temp.como(:'gua');
select pg_temp.verificar(pg_temp.error_de(format('select public.salida_irregular_tomar(%L)', :'s1')) like '42501%' and pg_temp.error_de(format('select public.salida_irregular_cerrar(%L, %L, null, %L)', :'s1', 'Cierre del propio guardia', 'Acta 663')) like '42501%', 'Portería no lo toma ni lo cierra');
select pg_temp.como(:'com');
select pg_temp.verificar(pg_temp.error_de('select * from public.salidas_irregulares_lista()') like '42501%' and pg_temp.error_de(format('select public.salida_irregular_registrar(%L)', :'reg')) like '42501%', 'Comercial no ve ni registra');
select pg_temp.como(:'tes');
select pg_temp.verificar(pg_temp.error_de('select * from public.salidas_irregulares_lista()') like '42501%', 'Tesorería tampoco');
select pg_temp.verificar(public.salida_irregular_archivo(:'s1', (select 1)) is null, 'ni obtiene la ruta de un archivo');
select pg_temp.como(:'alm');
select pg_temp.verificar(pg_temp.error_de(format('select public.salida_irregular_tomar(%L, %L)', :'s1', current_date - 3)) like '%plazo%', 'el plazo no va hacia atrás');
select public.salida_irregular_tomar(:'s1', :'plazo');
select pg_temp.verificar((select estado = 'en_curso' and responsable = 'Persona Alm66' and plazo is not null and dias = 0 and puede_tomar and not puede_cerrar from public.salidas_irregulares_lista() where id = :'s1'), 'Almacén lo toma: en curso, con responsable, plazo y antigüedad');
select pg_temp.verificar(pg_temp.error_de(format('select public.salida_irregular_cerrar(%L, %L, null, %L)', :'s1', 'Cierre de Almacén', 'Acta 663')) like '42501%', 'pero no lo cierra');
reset role;
select pg_temp.verificar((select estado = 'en_atencion' and tomada_nombre = 'Persona Alm66' from public.alarmas where tipo = 'salida_sin_autorizacion' and ref_id = :'a1'), 'la alarma pasa a tener responsable');
-- La alarma puede apagarse; el pendiente no.
update public.alarmas set estado = 'resuelta', resuelta_en = now(), resuelta_como = 'vencida' where tipo = 'salida_sin_autorizacion' and ref_id = :'a1';
set role authenticated; select pg_temp.como(:'ger');
select pg_temp.verificar((select estado = 'en_curso' and puede_cerrar from public.salidas_irregulares_lista() where id = :'s1'), 'aunque la alarma se cierre sola a las 24 horas, el pendiente sigue abierto');
select pg_temp.verificar(pg_temp.error_de(format('select public.salida_irregular_cerrar(%L, %L)', :'s1', 'Se revisó el caso completo')) like '%documento de cierre%', 'sin documento no se cierra');
select public.salida_irregular_cerrar(:'s1', 'Se verificó la carga en destino', :'acta', 'Acta de prueba 663');
select pg_temp.verificar(pg_temp.error_de(format('select public.salida_irregular_cerrar(%L, %L, null, %L)', :'s1', 'Cerrar otra vez el caso', 'Acta 663')) like '%ya está regularizada%', 'no se cierra dos veces');
select pg_temp.verificar(not exists (select 1 from public.salidas_irregulares_lista() where id = :'s1') and (select estado = 'regularizado' and cerro = 'Persona Ger66' and documento = :'acta' from public.salidas_irregulares_lista('regularizadas') where id = :'s1'), 'sale de pendientes y queda en regularizadas, con su documento');
select pg_temp.verificar((select not salida_autorizada from public.porteria_camiones('066AAA')), 'regularizar no la vuelve autorizada');
reset role;
select pg_temp.verificar(pg_temp.huella() = :'antes', 'ni mueve inventario');
rollback to inicio;

-- Gerencia que marca la salida no cierra su propio pendiente; y sin evidencia nadie lo cierra.
set role authenticated; select pg_temp.como(:'ger');
select public.salida_irregular_registrar(:'reg'::jsonb || '{"evidencia": []}') ->> 'id' as s2 \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.salida_irregular_cerrar(%L, %L, null, %L)', :'s2', 'Cierro lo que yo marqué', 'Acta 663')) like '42501 Quien marcó%', 'quien marcó la salida no la cierra');
select pg_temp.como(:'geb');
select pg_temp.verificar(pg_temp.error_de(format('select public.salida_irregular_cerrar(%L, %L, null, %L)', :'s2', 'Cierre sin evidencia', 'Acta 663')) like '%Falta la evidencia%', 'sin evidencia no se cierra');
select pg_temp.como(:'gua'); select public.salida_irregular_evidencia(:'s2', :'foto', 'Foto de la garita');
select pg_temp.verificar((select evidencias -> 0 ->> 'por' = 'Persona Gua66' from public.salidas_irregulares_lista() where id = :'s2'), 'la evidencia se agrega después, con quién y cuándo');
select pg_temp.como(:'geb'); select public.salida_irregular_cerrar(:'s2', 'Cierre con evidencia', null, 'Acta de prueba 663');
reset role; rollback to inicio;

-- Lo que lista la base no lleva importes ni clientes.
select pg_temp.verificar(not exists (select 1 from information_schema.parameters where specific_schema = 'public' and specific_name like any (array['salidas\_irregulares\_lista%', 'calidad\_antes\_de\_salir%']) and parameter_name ~ 'cliente|importe|monto|precio|saldo|total'), 'Portería no recibe clientes ni importes');
rollback;

-- Producción → Turnos: diferencia del turno, aprobar con motivo fuera de tolerancia,
-- «Corregir» solo administrador e historial de cambios.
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

insert into auth.users (email) values ('adm264@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('pro264@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('ger264@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';

select pg_temp.verificar((select valor = '3'::jsonb from public.configuracion where clave = 'turnos_tolerancia_pct'), 'tolerancia provisional ±3 % en configuración');
select pg_temp.verificar((select count(*) = 3 from public.configuracion where clave in ('turnos_tolerancia_pct', 'turnos_parada_ambar_min', 'turnos_merma_alerta_pct')), 'los tres límites de Turnos están en configuración');

insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden) values ('T264', '00:00', '06:00', 264) returning id as pl \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias)
values ('Harina 264', 'terminado', 'HY', true, 90) returning id as prod \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id) values ('t_dos_seis', 'Línea 264', 264, false, :'prod') returning id as lin \gset
insert into public.silos (codigo, nombre, tipo) values ('SL-264', 'Silo 264', 'silo') returning id as silo \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, kg_producidos)
values (:'prod', 'HY-264', current_date - 1, 'granel', 'liberado', 1000) returning id as lote \gset
select id as motivo from public.motivos_planta where activo limit 1 \gset

select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 264', '5264', true) as jefe \gset
reset role;

-- Dos turnos cerrados: A dentro (1 %), B fuera (8 %).
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, cerrado_en, jefe_cierre_id)
values (:'lin', current_date - 3, :'pl', :'jefe', now() - interval '80 hours', 'cerrado', now() - interval '74 hours', :'jefe') returning id as ta \gset
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, cerrado_en, jefe_cierre_id)
values (:'lin', current_date - 2, :'pl', :'jefe', now() - interval '56 hours', 'cerrado', now() - interval '50 hours', :'jefe') returning id as tb \gset
set session_replication_role = replica;
insert into public.eventos_turno (turno_id, uid, tipo, kg, silo_id, clase) values
  (:'ta', gen_random_uuid(), 'consumo', 1000, :'silo', 'materia_prima'),
  (:'tb', gen_random_uuid(), 'consumo', 1000, :'silo', 'materia_prima');
insert into public.eventos_turno (turno_id, uid, tipo, kg, motivo_id, destino) values
  (:'ta', gen_random_uuid(), 'merma', 20, :'motivo', 'descarte'),
  (:'tb', gen_random_uuid(), 'merma', 20, :'motivo', 'descarte'),
  (:'tb', gen_random_uuid(), 'merma', 300, :'motivo', 'reproceso');
insert into public.eventos_turno (turno_id, uid, tipo, kg, producto_id, presentacion, lote_id, jefe_id) values
  (:'ta', gen_random_uuid(), 'envasado', 970, :'prod', 'granel', :'lote', :'jefe'),
  (:'tb', gen_random_uuid(), 'envasado', 900, :'prod', 'granel', :'lote', :'jefe');
set session_replication_role = origin;

select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((public.diferencia_turno(:'ta') ->> 'diferencia_pct')::numeric = 1.00, 'diferencia = (1000 − 970 − 20) ÷ 1000 = 1 %');
select pg_temp.verificar((public.diferencia_turno(:'tb') ->> 'diferencia_pct')::numeric = 8.00, 'el reproceso no es merma: (1000 − 900 − 20) ÷ 1000 = 8 %');
select pg_temp.verificar(not (public.diferencia_turno(:'ta') ->> 'fuera')::boolean and (public.diferencia_turno(:'tb') ->> 'fuera')::boolean, 'A dentro y B fuera de ±3 %');
select public.aprobar_turno(:'ta');
select pg_temp.error_de(format('select public.aprobar_turno(%L)', :'tb')) as err_b \gset
select pg_temp.verificar(:'err_b' like '%fuera de la tolerancia (±3 %)%motivo%', 'fuera de tolerancia no se aprueba sin motivo');
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_turno(%L, %L)', :'tb', 'ok')) like '%motivo%', 'un motivo de menos de 5 letras no alcanza');
select public.aprobar_turno(:'tb', 'Derrame en la zaranda, ya corregido');
reset role;
select pg_temp.verificar((select estado = 'aprobado' and motivo_aprobacion is null and not aprobado_fuera_tolerancia from public.turnos_planta where id = :'ta'), 'A aprobado sin motivo');
select pg_temp.verificar((select estado = 'aprobado' and aprobado_por = :'pro' and aprobado_fuera_tolerancia and motivo_aprobacion = 'Derrame en la zaranda, ya corregido' from public.turnos_planta where id = :'tb'), 'B «Aprobado con motivo» guarda quién y por qué');
select pg_temp.verificar((select count(*) = 1 from public.turnos_historial where turno_id = :'tb' and accion = 'aprobado_con_motivo' and diferencia_pct = 8 and usuario_id = :'pro'), 'el historial registra la aprobación con motivo');

-- La tolerancia sale de configuración.
update public.configuracion set valor = '10'::jsonb where clave = 'turnos_tolerancia_pct';
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(not (public.diferencia_turno(:'tb') ->> 'fuera')::boolean, 'con tolerancia 10 % el mismo turno queda dentro');
reset role;
update public.configuracion set valor = '3'::jsonb where clave = 'turnos_tolerancia_pct';

-- Corregir: solo el administrador.
select set_config('request.jwt.claims', json_build_object('sub', :'ger', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.reabrir_turno(%L, %L)', :'tb', 'Revisar mermas')) like 'Solo el administrador%', 'gerencia ya no corrige un turno');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.reabrir_turno(%L, %L)', :'tb', 'x')) like 'Escriba por qué%', 'corregir exige motivo');
select public.reabrir_turno(:'tb', 'Faltó una merma');
select public.terminar_correccion(:'tb');
reset role;
select pg_temp.verificar((select estado = 'cerrado' and motivo_aprobacion is null and not aprobado_fuera_tolerancia and correccion_hasta <= now() from public.turnos_planta where id = :'tb'), 'Corregir quita la aprobación y su motivo; al terminar vuelve a Por aprobar');
select pg_temp.verificar((select array_agg(accion order by creado_en, accion) = '{aprobado_con_motivo,corregir,terminar_correccion}' from public.turnos_historial where turno_id = :'tb'), 'el historial guarda aprobar, corregir y terminar corrección');

-- Permisos.
select pg_temp.verificar(not has_function_privilege('anon', 'public.diferencia_turno(uuid)', 'execute') and not has_function_privilege('anon', 'public.aprobar_turno(uuid,text)', 'execute'), 'anon no ejecuta las funciones');
select pg_temp.verificar(not has_table_privilege('authenticated', 'public.turnos_historial', 'insert') and not has_table_privilege('anon', 'public.turnos_historial', 'select'), 'el historial solo se escribe desde las funciones');

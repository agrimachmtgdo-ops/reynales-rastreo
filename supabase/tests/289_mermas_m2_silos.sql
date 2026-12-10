-- Mermas M2: lo aprovechado entra a su silo como lote del turno. Usa el turno de la prueba 288.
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

-- 1 · Catálogo y grupos corregidos.
select id as his from public.silos where codigo = 'HIS-01' \gset
select id as des from public.silos where codigo = 'DES-01' \gset
select id as phis from public.productos where codigo = 'SP-HIS' \gset
select id as pdes from public.productos where codigo = 'SP-DES' \gset
select pg_temp.verificar(:'his' is not null and :'des' is not null, 'silos HIS-01 y DES-01 creados');
select pg_temp.verificar((select nombre from public.silos where id = :'des') = 'Silo descarte', 'DES-01 se llama Silo descarte');
select pg_temp.verificar((select prefijo_lote = 'HE' and tipo_material = 'subproducto' from public.productos where id = :'phis'), 'producto HIS-EXT con lotes HE');
select pg_temp.verificar((select destino = 'his_ext' and silo_id = :'his' and producto_id = :'phis' from public.motivos_planta where tipo = 'merma' and nombre = 'Grano partido'), 'Grano partido es HIS-EXT y va a HIS-01');
select pg_temp.verificar((select destino = 'his_ext' and silo_id = :'his' from public.motivos_planta where tipo = 'merma' and nombre = 'Rechazo electrónica'), 'Rechazo electrónica va a HIS-01');
select pg_temp.verificar((select destino = 'descarte' and silo_id = :'des' and producto_id = :'pdes' from public.motivos_planta where tipo = 'merma' and nombre = 'Granillo'), 'Granillo es descarte y va a DES-01');
select pg_temp.verificar((select destino = 'descarte' and silo_id = :'des' from public.motivos_planta where tipo = 'merma' and nombre = 'Cascarilla'), 'Cascarilla va a DES-01');
select pg_temp.verificar((select silo_id = :'des' from public.motivos_planta where tipo = 'merma' and nombre = 'Barrido sucio'), 'Barrido sucio va a DES-01');
select pg_temp.verificar((select silo_id is null from public.motivos_planta where tipo = 'merma' and nombre = 'Sobre medida'), 'el reproceso no va a silo');
select pg_temp.verificar(not exists (select 1 from public.eventos_turno e join public.motivos_planta m on m.id = e.motivo_id where e.tipo = 'merma' and e.destino <> m.destino), 'los registros tienen el grupo corregido');
select pg_temp.verificar(pg_temp.error_de($q$insert into public.motivos_planta (tipo, nombre, destino) values ('merma', 'HIS sin silo 289', 'his_ext')$q$) is not null, 'un motivo HIS-EXT sin silo se rechaza');
select pg_temp.verificar(not (select activo from public.productos where codigo = 'SP-LIM'), 'subproducto sin uso desactivado');
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.merma_a_silo(public.turnos_planta, public.motivos_planta, numeric, uuid)', 'execute'), 'merma_a_silo no se llama desde el panel');
select pg_temp.verificar(not has_table_privilege('authenticated', 'public.mermas_m2_respaldo', 'select'), 'el respaldo no es legible por usuarios');

-- 2 · Los registros de la prueba 288 se cargaron a sus lotes.
select t.id as t from public.turnos_planta t join public.lineas_planta l on l.id = t.linea_id where l.codigo = 't_dos_ocho_nueve' \gset
select id as lhe, codigo as che from public.lotes_producidos where turno_id = :'t' and silo_id = :'his' \gset
select id as lds, codigo as cds from public.lotes_producidos where turno_id = :'t' and silo_id = :'des' \gset
select pg_temp.verificar(:'che' like 'HE-%' and :'cds' like 'DS-%', 'lotes HE en HIS-01 y DS en DES-01');
select pg_temp.verificar((select saldo_kg = 200 and kg_producidos = 200 and clase = 'subproducto' and estado = 'liberado' from public.lotes_producidos where id = :'lhe'), 'HIS-EXT del turno: 200 kg de grano partido');
select pg_temp.verificar((select saldo_kg = 130 from public.lotes_producidos where id = :'lds'), 'descarte del turno: 100 Granillo + 30 Cascarilla en DES-01');
select pg_temp.verificar(not exists (select 1 from public.eventos_turno e join public.motivos_planta m on m.id = e.motivo_id
                                     where e.turno_id = :'t' and m.nombre = 'Sobre medida' and e.lote_id is not null), 'el reproceso no crea lote');
select public.calcular_balance_planta((select linea_id from public.turnos_planta where id = :'t'), array[:'t'::uuid], 'turno') -> 'merma_destino' as md \gset
select pg_temp.verificar((:'md'::jsonb ->> 'descarte_kg')::numeric = 130 and (:'md'::jsonb ->> 'his_ext_kg')::numeric = 200, 'el descarte en silo sigue siendo merma: 130 kg; HIS-EXT 200 kg');

-- 3 · Registro nuevo y anulación.
select id as adm from auth.users where email = 'adm288@reynales.test' \gset
select id as rechazo from public.motivos_planta where tipo = 'merma' and nombre = 'Rechazo electrónica' \gset
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.registrar_evento_turno(:'t', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'merma', 'kg', 50, 'motivo_id', :'rechazo')) ->> 'evento_id' as e2 \gset
reset role;
select pg_temp.verificar((select saldo_kg = 250 and kg_producidos = 250 from public.lotes_producidos where id = :'lhe'), 'Rechazo electrónica suma al mismo lote HIS-EXT: 250 kg');
select pg_temp.verificar((select lote_id = :'lhe' and silo_id = :'his' and detalle -> 0 ->> 'codigo' = :'che' from public.eventos_turno where id = :'e2'), 'el registro guarda lote y silo');
set role authenticated;
select public.anular_evento_turno(:'e2', 'Prueba 289');
reset role;
select pg_temp.verificar((select saldo_kg = 200 and kg_producidos = 200 from public.lotes_producidos where id = :'lhe'), 'anular descuenta el lote: 200 kg');

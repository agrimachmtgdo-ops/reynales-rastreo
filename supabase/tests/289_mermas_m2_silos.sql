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

-- 1 · Catálogo.
select id as his from public.silos where codigo = 'HIS-01' \gset
select id as par from public.silos where codigo = 'PAR-01' \gset
select id as phis from public.productos where codigo = 'SP-HIS' \gset
select id as ppar from public.productos where codigo = 'SP-PAR' \gset
select pg_temp.verificar(:'his' is not null and :'par' is not null, 'silos HIS-01 y PAR-01 creados');
select pg_temp.verificar((select prefijo_lote = 'HE' and tipo_material = 'subproducto' from public.productos where id = :'phis'), 'producto HIS-EXT con lotes HE');
select pg_temp.verificar((select silo_id = :'his' and producto_id = :'phis' from public.motivos_planta where tipo = 'merma' and nombre = 'Granillo'), 'Granillo va a HIS-01');
select pg_temp.verificar((select silo_id = :'his' from public.motivos_planta where tipo = 'merma' and nombre = 'Rechazo electrónica'), 'Rechazo electrónica va a HIS-01');
select pg_temp.verificar((select silo_id = :'par' and producto_id = :'ppar' from public.motivos_planta where tipo = 'merma' and nombre = 'Grano partido'), 'Grano partido va a PAR-01');
select pg_temp.verificar((select silo_id is null from public.motivos_planta where tipo = 'merma' and nombre = 'Cascarilla'), 'Cascarilla no va a silo');
select pg_temp.verificar(pg_temp.error_de($q$insert into public.motivos_planta (tipo, nombre, destino) values ('merma', 'HIS sin silo 289', 'his_ext')$q$) is not null, 'un motivo HIS-EXT sin silo se rechaza');
select pg_temp.verificar(not (select activo from public.productos where codigo = 'SP-LIM'), 'subproducto sin uso desactivado');
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.merma_a_silo(public.turnos_planta, public.motivos_planta, numeric, uuid)', 'execute'), 'merma_a_silo no se llama desde el panel');

-- 2 · Los registros de la prueba 288 se cargaron a sus lotes.
select t.id as t from public.turnos_planta t join public.lineas_planta l on l.id = t.linea_id where l.codigo = 't_dos_ocho_nueve' \gset
select id as lhe, codigo as che from public.lotes_producidos where turno_id = :'t' and silo_id = :'his' \gset
select pg_temp.verificar(:'che' like 'HE-%', 'lote HE en HIS-01');
select pg_temp.verificar((select saldo_kg = 100 and kg_producidos = 100 and clase = 'subproducto' and estado = 'liberado' from public.lotes_producidos where id = :'lhe'), 'HIS-EXT del turno: 100 kg con saldo');
select pg_temp.verificar((select saldo_kg = 200 from public.lotes_producidos where turno_id = :'t' and silo_id = :'par'), 'partido del turno: 200 kg en PAR-01');
select pg_temp.verificar(not exists (select 1 from public.lotes_producidos l join public.eventos_turno e on e.lote_id = l.id
                                     join public.motivos_planta m on m.id = e.motivo_id where e.turno_id = :'t' and m.nombre in ('Cascarilla', 'Sobre medida')), 'descarte y reproceso no crean lote');

-- 3 · Registro nuevo y anulación.
select id as adm from auth.users where email = 'adm288@reynales.test' \gset
select id as granillo from public.motivos_planta where tipo = 'merma' and nombre = 'Granillo' \gset
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.registrar_evento_turno(:'t', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'merma', 'kg', 50, 'motivo_id', :'granillo')) ->> 'evento_id' as e2 \gset
reset role;
select pg_temp.verificar((select saldo_kg = 150 and kg_producidos = 150 from public.lotes_producidos where id = :'lhe'), 'Granillo nuevo suma al mismo lote: 150 kg');
select pg_temp.verificar((select lote_id = :'lhe' and silo_id = :'his' and detalle -> 0 ->> 'codigo' = :'che' from public.eventos_turno where id = :'e2'), 'el registro guarda lote y silo');
select pg_temp.verificar((public.calcular_balance_planta((select linea_id from public.turnos_planta where id = :'t'), array[:'t'::uuid], 'turno') -> 'merma_destino' ->> 'his_ext_kg')::numeric = 150, 'el balance sigue contando la merma: 150 kg HIS-EXT');
set role authenticated;
select public.anular_evento_turno(:'e2', 'Prueba 289');
reset role;
select pg_temp.verificar((select saldo_kg = 100 and kg_producidos = 100 from public.lotes_producidos where id = :'lhe'), 'anular descuenta el lote: 100 kg');

-- Ensayos de capacidad de los silos: volumen, densidad, historial y que nada cambie la capacidad configurada. Se deshace al final.
begin;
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
insert into auth.users (email) select x || '617@reynales.test' from unnest(array['administrador', 'produccion', 'gerencia', 'planta', 'comercial']) x;
update public.usuarios u set activo = true, perfiles = array[split_part(a.email, '617', 1)] from auth.users a where a.id = u.id and a.email like '%617@reynales.test';
create function pg_temp.soy(p text) returns text language sql as $$ select set_config('request.jwt.claims', json_build_object('sub', (select id from auth.users where email = p || '617@reynales.test'), 'role', 'authenticated')::text, false) $$;
insert into public.silos (codigo, nombre, capacidad_kg) values ('S-617', 'Silo 617', 21700) returning id as silo \gset
create function pg_temp.d(p_mas jsonb default '{}') returns jsonb language sql volatile as $$
  select jsonb_build_object('uid', gen_random_uuid(), 'silo_id', (select id from public.silos where codigo = 'S-617'), 'ensayado_en', now() - interval '1 hour', 'responsable', 'Encargado 617', 'forma', 'cilindro',
    'ancho_m', 3, 'alto_cuerpo_m', 5, 'alto_tolva_m', 1.5, 'altura_util_m', 6, 'densidad_kg_m3', 520, 'humedad_pct', 7.5, 'evidencia', 'Foto y planilla 617') || p_mas $$;
create function pg_temp.err(p jsonb) returns text language sql as $$ select pg_temp.error_de(format('select public.registrar_ensayo_silo(%L)', p)) $$;

select pg_temp.verificar(public.volumen_silo_m3('cilindro', 2, null, 5, 0, 5) = 15.708 and public.volumen_silo_m3('cilindro', 2, null, 5, 1.5, 1.5) = 1.571 and public.volumen_silo_m3('cilindro', 2, null, 5, 1.5, 0.75) = 0.196
  and public.volumen_silo_m3('rectangular', 2, 3, 4, 1.5, 5.5) = 27 and public.volumen_silo_m3('cilindro', 2, null, 5, 0, 9) = 15.708, 'volumen de cilindro, tolva y rectángulo, a cualquier altura y sin pasar el borde');
select pg_temp.verificar((select count(*) = 1 and bool_and(capacidad_kg = 21700) from public.silos_capacidades where silo_id = :'silo'), 'el historial empieza con la capacidad que tiene el silo');

select pg_temp.soy('comercial') \gset
select pg_temp.verificar(pg_temp.err(pg_temp.d()) like 'Los ensayos de capacidad los registran%', 'comercial no registra ensayos');
select pg_temp.soy('gerencia') \gset
select pg_temp.verificar(pg_temp.err(pg_temp.d()) like 'Los ensayos de capacidad los registran%' and not has_table_privilege('authenticated', 'public.silos_ensayos', 'insert') and not has_table_privilege('authenticated', 'public.silos_capacidades', 'update'), 'gerencia consulta sin editar; nadie escribe las tablas directamente');

select pg_temp.soy('produccion') \gset
select pg_temp.d() as d \gset
select public.registrar_ensayo_silo(:'d') as r \gset
select pg_temp.verificar((select volumen_geometrico_m3 = 38.877 and volumen_util_m3 = 35.343 from public.silos_ensayos where id = (:'r'::jsonb ->> 'id')::uuid) and (:'r'::jsonb ->> 'capacidad_kg')::numeric = 18378, 'distingue volumen geométrico, volumen útil y kilos: 38,877 m³, 35,343 m³ y 18.378 kg');
select pg_temp.verificar(public.registrar_ensayo_silo(:'d') ->> 'estado' = 'repetido' and (select count(*) = 1 from public.silos_ensayos where silo_id = :'silo'), 'el doble envío no repite el ensayo');
select pg_temp.verificar((select capacidad_kg = 21700 from public.silos where id = :'silo') and (select count(*) = 1 from public.silos_capacidades where silo_id = :'silo'), 'registrar un ensayo NO cambia la capacidad configurada');
select pg_temp.verificar(pg_temp.err(pg_temp.d('{"altura_util_m": 7}')) like 'La altura útil no puede%' and pg_temp.err(pg_temp.d('{"densidad_kg_m3": 5}')) like 'Una medida está fuera%' and pg_temp.err(pg_temp.d('{"evidencia": ""}')) like 'Escriba qué respalda%'
  and pg_temp.err(pg_temp.d('{"peso_referencia_kg": 9000}')) like 'El peso de referencia va con%' and pg_temp.err(pg_temp.d('{"forma": "rectangular"}')) like 'Faltan las medidas%' and pg_temp.err(pg_temp.d(jsonb_build_object('ensayado_en', now() + interval '1 day'))) like 'La fecha del ensayo%', 'rechaza medidas imposibles o sin respaldo');
select public.anular_ensayo_silo((:'r'::jsonb ->> 'id')::uuid, 'Cinta mal puesta') \g /dev/null
select pg_temp.verificar((select anulado_en is not null and motivo_anulacion = 'Cinta mal puesta' from public.silos_ensayos where id = (:'r'::jsonb ->> 'id')::uuid), 'un ensayo se anula con motivo y queda a la vista');

update public.silos set nombre = 'Otro nombre' where id = :'silo';
update public.silos set capacidad_kg = 18000 where id = :'silo';
select pg_temp.verificar((select count(*) = 2 and count(*) filter (where capacidad_kg = 21700) = 1 and count(*) filter (where capacidad_kg = 18000 and desde is not null and usuario_id is not null) = 1 from public.silos_capacidades where silo_id = :'silo'),
  'si la capacidad se cambia en Catálogos, queda desde cuándo rige y quién la cambió; la anterior se conserva');
rollback;

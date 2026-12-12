-- E10: la aprobación manual con fecha de otro día exige una constancia subida.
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
insert into auth.users (email) values ('adm318@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
select id as cot from public.cotizaciones where numero is not null and emitida_en is not null order by creado_en limit 1 \gset
create function pg_temp.reiniciar(p uuid) returns void language sql as $$
  update public.cotizaciones set estado = 'enviada', aprobada_en = null, aprobada_registrada_en = null, aprobada_registro = null,
         aprobacion_tipo = null, aprobacion_nota = null, emitida_en = now() - interval '3 days',
         vence_el = ((now() at time zone 'America/La_Paz')::date + 5)
   where id = p;
  update public.documentos_comerciales set anulado_en = now(), motivo_anulacion = 'Prueba 318'
   where cotizacion_id = p and anulado_en is null and tipo in ('aceptacion', 'proforma', 'contrato');
$$;
select pg_temp.reiniciar(:'cot');

set role authenticated;
select pg_temp.como(:'adm');
-- Por teléfono con fecha de ayer y sin constancia: no se aprueba.
select pg_temp.verificar(pg_temp.error_de(format($q$select public.aprobar_cotizacion(%L, 'telefono', 'Juana Quispe por teléfono', %L)$q$,
  :'cot', now() - interval '1 day')) like '%otro día%suba primero la constancia%', 'por teléfono con fecha de otro día exige constancia');
select pg_temp.verificar((select estado = 'enviada' from public.cotizaciones where id = :'cot'), 'sigue enviada');
-- Por teléfono con la fecha de hoy: se aprueba como antes.
select public.aprobar_cotizacion(:'cot', 'telefono', 'Juana Quispe por teléfono', now());
select pg_temp.verificar((select estado = 'aprobada' and aprobacion_tipo = 'telefono' from public.cotizaciones where id = :'cot'),
  'por teléfono con la fecha de hoy se aprueba sin constancia');
-- Sin fecha (pantalla anterior): se toma hoy, se aprueba.
reset role;
select pg_temp.reiniciar(:'cot');
set role authenticated;
select public.aprobar_cotizacion(:'cot', 'telefono', 'Juana Quispe por teléfono');
select pg_temp.verificar((select estado = 'aprobada' from public.cotizaciones where id = :'cot'), 'sin fecha cuenta como hoy');
-- Con constancia subida, la fecha de otro día se acepta (por teléfono o por documento).
reset role;
select pg_temp.reiniciar(:'cot');
insert into storage.objects (bucket_id, name) values ('comercial', 'cotizaciones/' || :'cot' || '/acepta318.png');
set role authenticated;
select public.registrar_documento_cotizacion(:'cot', 'aceptacion', 'WhatsApp de ayer', 'cotizaciones/' || :'cot' || '/acepta318.png',
  repeat('c', 64), 2000, 'image/png') as doc \gset
select public.aprobar_cotizacion(:'cot', 'telefono', 'Juana Quispe por teléfono', now() - interval '1 day');
select pg_temp.verificar((select estado = 'aprobada' and aprobada_en < now() - interval '20 hours' from public.cotizaciones where id = :'cot'),
  'con la constancia subida, se aprueba con la fecha real de otro día');
reset role;
select pg_temp.reiniciar(:'cot');
delete from storage.objects where bucket_id = 'comercial' and name = 'cotizaciones/' || :'cot' || '/acepta318.png';

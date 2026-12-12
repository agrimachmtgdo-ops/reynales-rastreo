-- E11: el enlace de firma vence al fin del plazo de despacho si es antes de 7 días.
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
insert into auth.users (email) values ('adm319@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
select (now() at time zone 'America/La_Paz')::date as hoy \gset

-- Un contrato ya firmado por Reynales, hecho con plantilla vigente, y un contacto del cliente.
select id as k, cotizacion_id as kcot from public.contratos where firma_reynales_en is not null order by generado_en desc limit 1 \gset
select cliente_id as cli, despacho_desde as desde0, despacho_hasta as hasta0 from public.cotizaciones where id = :'kcot' \gset
update public.contratos set estado = 'anulado', anulado_en = now() where cotizacion_id = :'kcot' and anulado_en is null and id <> :'k';
update public.contratos set estado = 'firmado_reynales', plantilla_vigente = true, anulado_en = null, anulado_por = null, motivo_anulacion = null
 where id = :'k';
delete from public.clientes_contactos where telefono = '59170000319';
insert into public.clientes_contactos (cliente_id, nombre, cargo, telefono) values (:'cli', 'Contacto 319', 'Gerente', '59170000319') returning id as ct \gset
-- E2 · El contacto puede aprobar y firmar (sin esa marca no se envía el enlace ni vale «Acepto»).
update public.clientes_contactos set puede_aprobar = true, puede_firmar = true where id = :'ct';
do $$ begin
  if exists (select 1 from information_schema.columns where table_name = 'clientes_contactos' and column_name = 'puede_firmar') then
    execute 'update public.clientes_contactos set puede_firmar = true where telefono = ''59170000319''';
  end if;
end $$;
select valor::text as modo_previo from public.configuracion where clave = 'whatsapp_envio_modo' \gset
update public.configuracion set valor = '"activo"' where clave = 'whatsapp_envio_modo';

-- 1 · Despacho hasta dentro de 20 días: el enlace vence a los 7 días, como antes.
update public.cotizaciones set despacho_desde = null, despacho_hasta = :'hoy'::date + 20 where id = :'kcot';
select pg_temp.como(:'adm');
set role authenticated;
select public.contrato_enlace_preparar(:'k', :'ct') as p1 \gset
reset role;
select pg_temp.verificar((select vence_en between now() + interval '7 days' - interval '1 minute' and now() + interval '7 days' + interval '1 minute'
                            from public.contrato_enlaces where id = (:'p1'::jsonb ->> 'enlace')::uuid),
                         'con despacho lejano, el enlace vence a los 7 días');
select pg_temp.verificar(:'p1'::jsonb ->> 'vence' = to_char((now() + interval '7 days') at time zone 'America/La_Paz', 'DD/MM/YYYY'),
                         'el mensaje muestra la fecha de dentro de 7 días');

-- 2 · Despacho hasta dentro de 2 días: vence al terminar ese día (24:00 de La Paz).
update public.cotizaciones set despacho_hasta = :'hoy'::date + 2 where id = :'kcot';
set role authenticated;
select public.contrato_enlace_preparar(:'k', :'ct') as p2 \gset
reset role;
select pg_temp.verificar((select vence_en = ((:'hoy'::date + 3)::timestamp at time zone 'America/La_Paz')
                            from public.contrato_enlaces where id = (:'p2'::jsonb ->> 'enlace')::uuid),
                         'con despacho en 2 días, el enlace vence al fin del plazo de despacho');
select pg_temp.verificar(:'p2'::jsonb ->> 'vence' = to_char(:'hoy'::date + 2, 'DD/MM/YYYY'),
                         'el mensaje muestra el último día del plazo de despacho');
select pg_temp.verificar((select anulado_en is not null from public.contrato_enlaces where id = (:'p1'::jsonb ->> 'enlace')::uuid),
                         'el enlace anterior deja de servir, como antes');

-- 3 · Plazo de despacho terminado: no se envía.
update public.cotizaciones set despacho_hasta = :'hoy'::date - 1 where id = :'kcot';
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.contrato_enlace_preparar(%L, %L)', :'k', :'ct'))
                         like 'El plazo de despacho terminó el%nueva versión%', 'con el plazo de despacho terminado no se envía');
reset role;
select pg_temp.verificar((select anulado_en is null from public.contrato_enlaces where id = (:'p2'::jsonb ->> 'enlace')::uuid),
                         'y el enlace vigente no se anula');

-- Restaurar.
update public.cotizaciones set despacho_desde = nullif(:'desde0', '')::date, despacho_hasta = :'hasta0'::date where id = :'kcot';
update public.configuracion set valor = :'modo_previo'::jsonb where clave = 'whatsapp_envio_modo';
update public.contrato_enlaces set anulado_en = now() where contrato_id = :'k' and anulado_en is null and firmado_en is null;

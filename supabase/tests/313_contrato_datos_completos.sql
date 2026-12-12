-- E5 · emitir_contrato no genera el contrato si faltan dirección, ciudad, NIT o un contacto «Puede firmar».
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
create function pg_temp.como(usuario uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', usuario, 'role', 'authenticated')::text, false)
$$;
create function pg_temp.error_de(sql text) returns text language plpgsql as $$
begin
  execute sql;
  return null;
exception when others then
  return sqlerrm;
end $$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.como(uuid), pg_temp.error_de(text) to authenticated, anon;

insert into auth.users (email, raw_user_meta_data) values ('adm313@reynales.test', '{"nombre": "Admin 313"}') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';

-- Una proforma aprobada, sin contrato vigente, de un cliente propio de esta prueba.
insert into public.clientes (razon_social, pais) values ('Cliente 313 S.A.', 'PE') returning id as cli \gset
select id as cot from public.cotizaciones where emitida_en is not null and numero is not null order by creado_en desc limit 1 \gset
update public.contratos set estado = 'anulado', anulado_en = now(), motivo_anulacion = 'prueba 313' where cotizacion_id = :'cot' and anulado_en is null;
update public.cotizaciones set estado = 'aprobada', aprobada_en = now(), cliente_id = :'cli' where id = :'cot';
\set contenido '{"titulo": ["CONTRATO", "N.º 1"], "partes": {"vendedor": "Industrias Reynales", "comprador": "Cliente 313"}, "clausulas": [{"titulo": "OBJETO", "texto": "Venta."}]}'
\set emitir 'select public.emitir_contrato(''' :cot ''', ''{"clausulas": [{"titulo": "OBJETO", "texto": "Venta."}]}'')'

select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.error_de(:'emitir') as e1 \gset
reset role;
select pg_temp.verificar(:'e1' like 'No se puede generar el contrato: a Cliente 313 S.A. le falta dirección (con ciudad), NIT/RUC, un contacto marcado «Puede firmar».%',
                         'sin dirección, NIT ni firmante: no se genera y dice todo lo que falta');
select pg_temp.verificar(not exists (select 1 from public.contratos where cotizacion_id = :'cot' and anulado_en is null), 'no queda contrato a medias');

update public.clientes set direccion = 'Av. Siempre Viva 742', nit_ruc = '20123456789' where id = :'cli';
insert into public.clientes_contactos (cliente_id, nombre, telefono) values (:'cli', 'Firmante 313', '51987000313') returning id as k \gset
update public.clientes_contactos set puede_firmar = true where id = :'k';
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.error_de(:'emitir') as e2 \gset
reset role;
select pg_temp.verificar(:'e2' like '%le falta la ciudad en la dirección (después de una coma).%', 'dirección sin ciudad: pide la ciudad');

update public.clientes set direccion = 'Av. Siempre Viva 742, Lima' where id = :'cli';
update public.clientes_contactos set puede_firmar = false where id = :'k';
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.error_de(:'emitir') as e3 \gset
reset role;
select pg_temp.verificar(:'e3' like '%le falta un contacto marcado «Puede firmar».%', 'sin contacto que pueda firmar: no se genera');

update public.clientes_contactos set puede_firmar = true where id = :'k';
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar((public.emitir_contrato(:'cot', :'contenido') ->> 'nuevo')::boolean, 'con los datos completos se genera');
reset role;
select pg_temp.verificar((select count(*) = 1 from public.contratos where cotizacion_id = :'cot' and anulado_en is null), 'queda un contrato vigente');

-- Un contrato ya generado se devuelve igual aunque después falten datos.
update public.clientes set nit_ruc = null where id = :'cli';
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(not (public.emitir_contrato(:'cot', :'contenido') ->> 'nuevo')::boolean, 'un contrato existente no se toca');
reset role;
select pg_temp.verificar(public.cliente_faltantes_contrato(:'cli') = array['NIT/RUC'], 'la función de faltantes dice solo NIT/RUC');
select pg_temp.verificar(not has_function_privilege('anon', 'public.cliente_faltantes_contrato(uuid)', 'execute'), 'anónimo sin acceso');

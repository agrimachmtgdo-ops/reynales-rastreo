-- E1 · Sin firma automática con plantilla en borrador; ese contrato no se envía al cliente.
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

-- Titular con firma (de las pruebas W5a/W5b), firma automática encendida y precio de lista para la cotización.
select pg_temp.verificar(exists (select 1 from public.firmantes_empresa where rol = 'titular' and activo and tiene_firma), 'hay titular con firma');
select usuario_id as adm from public.firmantes_empresa where rol = 'titular' and activo \gset
select firma_automatica::text as auto_previa from public.contrato_reglas \gset
update public.contrato_reglas set firma_automatica = true;
select id as c1 from public.cotizaciones where emitida_en is not null and numero is not null order by creado_en limit 1 \gset
select cliente_id as cli from public.cotizaciones where id = :'c1' \gset
update public.cotizaciones set estado = 'aprobada', aprobada_en = now() where id = :'c1';
update public.contratos set estado = 'anulado', anulado_en = now(), motivo_anulacion = 'prueba 304' where cotizacion_id = :'c1' and anulado_en is null;
insert into public.precios_referencia (producto_id, incoterm, lugar_id, precio_lista, vigente_desde)
select distinct l.producto_id, c.incoterm, c.lugar_id, 0.01, '2020-01-01'::date
  from public.cotizacion_lineas l join public.cotizaciones c on c.id = l.cotizacion_id where c.id = :'c1'
returning id as precio \gset
insert into public.clientes_contactos (cliente_id, nombre, cargo, telefono) values (:'cli', 'Contacto 304', 'Gerente', '59170000304')
returning id as ct \gset
select coalesce(max(version), 0) + 1 as v_borr from public.plantillas_contrato \gset
insert into public.plantillas_contrato (version, estado, clausulas) values (:v_borr, 'borrador', '[{"titulo": "OBJETO", "texto": "Venta."}]');
\set cont '{"titulo": "CONTRATO 304", "plantilla": %s, "plantilla_borrador": false, "partes": {"vendedor": "Industrias Reynales", "comprador": "Cliente 304"}, "clausulas": [{"titulo": "OBJETO", "texto": "Venta."}]}'

-- 1 · Plantilla en borrador: no firma solo (aunque el panel diga que no es borrador) y queda «generado».
select pg_temp.como(:'adm');
set role authenticated;
select public.emitir_contrato(:'c1', format(:'cont', :v_borr)::jsonb) as r1 \gset
select (:'r1'::jsonb ->> 'id') as k1 \gset
select pg_temp.verificar(not (:'r1'::jsonb ->> 'firma_automatica')::boolean and not (:'r1'::jsonb ->> 'plantilla_vigente')::boolean,
  'plantilla en borrador: sin firma automática');
reset role;
select pg_temp.verificar((select estado = 'generado' and plantilla_vigente = false from public.contratos where id = :'k1'), 'queda «generado» y marcado sin plantilla vigente');

-- 2 · Aunque luego lo firme Reynales, no se envía al cliente: mensaje claro.
update public.contratos set estado = 'firmado_reynales', firma_reynales_en = now() where id = :'k1';
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.contrato_enlace_preparar(%L, %L)', :'k1', :'ct'))
  like 'Este contrato se generó con la plantilla en borrador%no se envía al cliente%', 'con plantilla en borrador no se envía al cliente');
reset role;
select pg_temp.verificar(not exists (select 1 from public.contrato_enlaces where contrato_id = :'k1'), 'no se crea enlace de firma');

-- 3 · Sin plantilla en el contenido: tampoco firma solo.
update public.contratos set estado = 'anulado', anulado_en = now(), motivo_anulacion = 'prueba 304' where id = :'k1';
set role authenticated;
select public.emitir_contrato(:'c1', '{"titulo": "CONTRATO 304", "clausulas": [{"titulo": "OBJETO", "texto": "Venta."}]}') as r0 \gset
select pg_temp.verificar(not (:'r0'::jsonb ->> 'firma_automatica')::boolean, 'sin plantilla: sin firma automática');
reset role;
update public.contratos set estado = 'anulado', anulado_en = now(), motivo_anulacion = 'prueba 304' where id = (:'r0'::jsonb ->> 'id')::uuid;

-- 4 · Plantilla vigente: firma solo y se puede enviar al cliente, como antes.
select coalesce((select version::text from public.plantillas_contrato where estado = 'vigente'), '') as v_prev \gset
update public.plantillas_contrato set estado = 'reemplazada' where estado = 'vigente';
update public.plantillas_contrato set estado = 'vigente' where version = :v_borr;
set role authenticated;
select public.emitir_contrato(:'c1', format(:'cont', :v_borr)::jsonb) as r2 \gset
select (:'r2'::jsonb ->> 'id') as k2 \gset
select pg_temp.verificar((:'r2'::jsonb ->> 'firma_automatica')::boolean and (:'r2'::jsonb ->> 'plantilla_vigente')::boolean,
  'plantilla vigente: firma automática');
select pg_temp.verificar((public.contrato_enlace_preparar(:'k2', :'ct') ->> 'token') ~ '^[0-9a-f]{32}$', 'plantilla vigente: se envía al cliente');
reset role;
select pg_temp.verificar((select estado = 'firmado_reynales' and plantilla_vigente from public.contratos where id = :'k2'), 'queda firmado por Reynales');

-- 5 · Los contratos anteriores (sin dato) se comportan como antes.
update public.contrato_enlaces set anulado_en = now() where contrato_id = :'k2';
update public.contratos set plantilla_vigente = null where id = :'k2';
set role authenticated;
select pg_temp.verificar((public.contrato_enlace_preparar(:'k2', :'ct') ->> 'token') is not null, 'contrato anterior a E1: se envía como antes');
reset role;

-- Limpieza para la ida y vuelta de la reversión.
delete from public.contrato_enlaces where contrato_id = :'k2';
update public.contratos set estado = 'anulado', anulado_en = now(), motivo_anulacion = 'prueba 304' where id = :'k2';
update public.plantillas_contrato set estado = 'borrador' where version = :v_borr;
update public.plantillas_contrato set estado = 'vigente' where version = nullif(:'v_prev', '')::integer;
update public.contrato_reglas set firma_automatica = :'auto_previa'::boolean;
delete from public.precios_referencia where id = :'precio';
delete from public.clientes_contactos where id = :'ct';

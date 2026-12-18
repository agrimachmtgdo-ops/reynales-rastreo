-- Proformas · Fase 1: piso habitual de respaldo, sin piso y exportación pasan por gerencia,
-- contrato de exportación sin firma automática y captura obligatoria al aprobar por teléfono.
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

select (now() at time zone 'America/La_Paz')::date as hoy \gset
insert into auth.users (email) values ('com537@reynales.test') returning id as com \gset
insert into auth.users (email) values ('adm537@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
insert into public.clientes (razon_social, pais, comercial_id) values ('Cliente nacional 537', 'BO', :'com') returning id as bo \gset
insert into public.clientes (razon_social, pais, comercial_id) values ('Cliente peruano 537', 'PE', :'com') returning id as pe_cli \gset
insert into public.productos (nombre, presentacion) values ('Harina 537', 'Sacos de 50 kg') returning id as p1 \gset
insert into public.productos (nombre, presentacion) values ('Grano 537 sin piso', 'Granel') returning id as p2 \gset
select id as pe from public.ubicaciones where pais = 'PE' and nombre = 'Desaguadero (Perú)' \gset
select id as planta from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset

set role authenticated;
select pg_temp.como(:'adm');
-- Piso 500 / lista 520 en el lugar habitual del CPT (Desaguadero).
select public.fijar_precio_referencia(:'p1', 'CPT', 520, 500, :'hoy'::date, null, null);
reset role;

select format('{"incoterm": "CPT", "moneda": "USD", "despacho_desde": "%s", "despacho_hasta": "%s", "terminos_pago": "anticipado", "medio_pago": "transferencia", "validez_dias": 10, "contacto": "Juana"}',
  :'hoy', (:'hoy'::date + 20)) as base \gset

create function pg_temp.nueva(cli uuid, lugar uuid, prod uuid, precio numeric, base jsonb, planta uuid) returns uuid language plpgsql as $$
declare v uuid;
begin
  v := public.guardar_cotizacion(null, base || jsonb_build_object('cliente_id', cli, 'lugar_id', lugar), '[]',
         jsonb_build_array(jsonb_build_object('producto_id', prod, 'toneladas', 29, 'tolerancia_pct', 5, 'precio_base', precio, 'descuentos', '[]'::jsonb)));
  perform public.cotizacion_entrega(v, jsonb_build_object('lugar_carga_id', planta));
  return v;
end $$;
grant execute on function pg_temp.nueva(uuid, uuid, uuid, numeric, jsonb, uuid) to authenticated;

set role authenticated;
select pg_temp.como(:'com');

-- 1 · Nacional, lugar sin precio propio: usa el piso habitual del Incoterm y se emite sola.
select pg_temp.nueva(:'bo', :'planta', :'p1', 530, (:'base')::jsonb, :'planta') as c1 \gset
select pg_temp.verificar(public.emitir_cotizacion(:'c1') = 'enviada', 'nacional sobre el piso habitual: se emite');
select pg_temp.verificar((select precio_piso = 500 from public.cotizacion_lineas where cotizacion_id = :'c1'), 'guarda el piso habitual del Incoterm');

-- 2 · Producto sin piso: pasa a gerencia; el administrador la autoriza.
select pg_temp.nueva(:'bo', :'pe', :'p2', 300, (:'base')::jsonb, :'planta') as c2 \gset
select pg_temp.verificar(public.emitir_cotizacion(:'c2') = 'pendiente_aprobacion', 'sin piso: pasa a gerencia');
select pg_temp.verificar(pg_temp.error_de(format('select public.autorizar_cotizacion(%L, true, null)', :'c2')) = 'Solo gerencia o el administrador autorizan esta proforma.',
  'el comercial no autoriza');
select pg_temp.como(:'adm');
select public.autorizar_cotizacion(:'c2', true, 'Visto');
select pg_temp.verificar((select estado = 'enviada' from public.cotizaciones where id = :'c2'), 'gerencia autoriza: queda enviada');

-- 3 · Exportación sobre el piso: pasa a gerencia igual.
select pg_temp.como(:'com');
select pg_temp.nueva(:'pe_cli', :'pe', :'p1', 530, (:'base')::jsonb, :'planta') as c3 \gset
select pg_temp.verificar(public.emitir_cotizacion(:'c3') = 'pendiente_aprobacion', 'exportación: pasa a gerencia');
select pg_temp.como(:'adm');
select public.autorizar_cotizacion(:'c3', true, 'Exportación revisada');
select pg_temp.verificar((select estado = 'enviada' from public.cotizaciones where id = :'c3'), 'exportación autorizada: enviada');

-- 4 · Gerencia emite ella misma algo sin piso: queda registrado como autorizado en la emisión.
select pg_temp.nueva(:'bo', :'pe', :'p2', 300, (:'base')::jsonb, :'planta') as c4 \gset
select pg_temp.verificar(public.emitir_cotizacion(:'c4') = 'enviada', 'gerencia emite sin piso: enviada');
select pg_temp.verificar((select autorizacion_origen = 'emision' and autorizada_por = :'adm' from public.cotizaciones where id = :'c4'),
  'queda registrado que gerencia la autorizó al emitir');

-- 5 · Aprobación por teléfono: en exportación exige la captura; en nacional, como antes.
select pg_temp.como(:'com');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.aprobar_cotizacion(%L, 'telefono', 'Juan Pérez por WhatsApp')$q$, :'c3')) like 'Es una exportación%',
  'exportación por teléfono sin captura: no se aprueba');
reset role;
insert into storage.objects (bucket_id, name) values ('comercial', 'cotizaciones/' || :'c3' || '/acepta537.png');
set role authenticated;
select pg_temp.como(:'com');
select public.registrar_documento_cotizacion(:'c3', 'aceptacion', 'WhatsApp del cliente', 'cotizaciones/' || :'c3' || '/acepta537.png',
  repeat('d', 64), 2000, 'image/png') as doc \gset
select public.aprobar_cotizacion(:'c3', 'telefono', 'Juan Pérez por WhatsApp');
select pg_temp.verificar((select estado = 'aprobada' from public.cotizaciones where id = :'c3'), 'exportación con captura: se aprueba');
select public.aprobar_cotizacion(:'c1', 'telefono', 'Juana Quispe por teléfono');
select pg_temp.verificar((select estado = 'aprobada' from public.cotizaciones where id = :'c1'), 'nacional por teléfono: se aprueba como antes');
reset role;

-- 6 · El contrato de exportación no se firma solo.
select pg_temp.verificar(public.contrato_a_precio_lista(:'c1'), 'contrato a precio de lista con la lista habitual (función interna, se revisa sin sesión)');
select pg_temp.verificar(public.cotizacion_es_exportacion(:'c3') and not public.cotizacion_es_exportacion(:'c1'), 'reconoce la exportación por el país del cliente');
select pg_temp.verificar(position('cotizacion_es_exportacion' in pg_get_functiondef('public.emitir_contrato(uuid,jsonb)'::regprocedure)) > 0,
  'emitir_contrato excluye la exportación de la firma automática');
select pg_temp.verificar(not has_function_privilege('anon', 'public.cotizacion_es_exportacion(uuid)', 'execute'), 'anon no ejecuta la función nueva');

-- Limpieza.
delete from storage.objects where bucket_id = 'comercial' and name = 'cotizaciones/' || :'c3' || '/acepta537.png';

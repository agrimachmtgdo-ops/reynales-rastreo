-- Precios · M4a: el precio de lista lleva el lugar de entrega.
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

-- Relleno: la ubicación peruana existe y todo precio o propuesta anterior quedó con su lugar habitual.
select id as pe from public.ubicaciones where pais = 'PE' and nombre = 'Desaguadero (Perú)' \gset
select id as bo from public.ubicaciones where pais = 'BO' and tipo = 'frontera' and nombre ilike '%desaguadero%' \gset
select public.lugar_precio_habitual('FCA') as fab \gset
select pg_temp.verificar(:'pe' is not null and (select tipo = 'destino' and radio_m = 500 from public.ubicaciones where id = :'pe'),
  'se creó «Desaguadero (Perú)» como destino peruano');
select pg_temp.verificar((select tipo = 'fabrica' from public.ubicaciones where id = :'fab'), 'FCA va a la fábrica');
select pg_temp.verificar(not exists (select 1 from public.precios_referencia where lugar_id is null)
  and not exists (select 1 from public.precios_propuestas where lugar_id is null), 'ningún precio ni propuesta sin lugar');
select pg_temp.verificar(not exists (select 1 from public.precios_referencia where incoterm = 'CPT' and lugar_id <> :'pe')
  and not exists (select 1 from public.precios_referencia where incoterm = 'FCA' and lugar_id <> :'fab')
  and not exists (select 1 from public.precios_referencia where incoterm = 'FOB' and lugar_id <> :'bo'),
  'relleno: CPT → Desaguadero (Perú), FCA → fábrica, FOB → Desaguadero (Bolivia)');
select pg_temp.verificar((select attnotnull from pg_attribute where attrelid = 'public.precios_referencia'::regclass and attname = 'lugar_id'),
  'el lugar es obligatorio');

insert into auth.users (email) values ('adm197@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
insert into auth.users (email) values ('com197@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{comercial}', nombre = 'Juana 197' where id = :'com';
insert into public.clientes (razon_social, pais, comercial_id) values ('Cliente 197', 'PE', :'com') returning id as cli \gset
insert into public.productos (nombre, presentacion) values ('Harina 197', 'Sacos de 50 kg') returning id as p1 \gset
select id as puno from public.ubicaciones where nombre = 'Puno' \gset
select (now() at time zone 'America/La_Paz')::date as hoy \gset

set role authenticated;
select pg_temp.como(:'adm');
select pg_temp.verificar(pg_temp.error_de(format('select public.fijar_precio_referencia(%L, %L, null::uuid, 510, 505, %L, null, null)', :'p1', 'CPT', :'hoy'))
  like '%lugar%', 'sin lugar no se carga');
select public.fijar_precio_referencia(:'p1', 'CPT', :'pe'::uuid, 510, 505, :'hoy'::date - 5, null, null) as cpt_pe \gset
-- Mismo producto e Incoterm en otro lugar: no choca.
select public.fijar_precio_referencia(:'p1', 'CPT', :'puno'::uuid, 560, 550, :'hoy'::date - 5, null, 'Puno') as cpt_puno \gset
select pg_temp.verificar((select count(*) = 2 from public.precios_referencia where producto_id = :'p1' and vigente_hasta is null),
  'dos lugares conviven con el mismo Incoterm');
-- En el mismo lugar, el nuevo cierra al anterior el día previo y no toca el otro lugar.
select public.fijar_precio_referencia(:'p1', 'CPT', :'pe'::uuid, 515, 508, :'hoy'::date + 3, null, null) as cpt_pe2 \gset
select pg_temp.verificar((select vigente_hasta = :'hoy'::date + 2 from public.precios_referencia where id = :'cpt_pe'), 'el anterior del mismo lugar se cierra');
select pg_temp.verificar((select vigente_hasta is null from public.precios_referencia where id = :'cpt_puno'), 'el otro lugar sigue abierto');
select pg_temp.verificar(pg_temp.error_de(format('select public.fijar_precio_referencia(%L, %L, %L::uuid, 515, 508, %L, %L, null)',
  :'p1', 'CPT', :'pe', :'hoy'::date - 10, :'hoy'::date - 1)) like '%Se cruza%', 'el cruce de fechas se controla en el mismo lugar');
select pg_temp.verificar(pg_temp.error_de(format('select public.cerrar_precio_referencia(%L, null)', :'cpt_pe')) like '%mismo producto, Incoterm y lugar%',
  'cerrar sin fecha choca solo con el mismo lugar');
select public.cerrar_precio_referencia(:'cpt_puno', :'hoy'::date + 30);

-- Precio vigente por lugar; la firma anterior usa el lugar habitual.
select pg_temp.verificar((select precio_piso = 505 from public.precio_vigente(:'p1', 'cpt', :'pe'::uuid, :'hoy')), 'vigente en Desaguadero (Perú)');
select pg_temp.verificar((select precio_piso = 550 from public.precio_vigente(:'p1', 'CPT', :'puno'::uuid, :'hoy')), 'vigente en Puno');
select pg_temp.verificar((select precio_piso = 505 from public.precio_vigente(:'p1', 'CPT', :'hoy'::date)), 'la firma anterior toma el lugar habitual');
select pg_temp.verificar(not exists (select 1 from public.precio_vigente(:'p1', 'CPT', :'bo'::uuid, :'hoy')), 'sin precio en un lugar sin lista');
-- La firma anterior de fijar carga en el lugar habitual (puente para el panel anterior).
select public.fijar_precio_referencia(:'p1', 'FOB', 505, 500, :'hoy'::date, null, null) as fob \gset
select pg_temp.verificar((select lugar_id = :'bo' from public.precios_referencia where id = :'fob'), 'puente: FOB en Desaguadero (Bolivia)');

-- Propuestas con lugar: una pendiente por producto, Incoterm y lugar.
select pg_temp.como(:'com');
select public.proponer_precio(:'p1', 'FCA', :'fab'::uuid, 400, 395, :'hoy'::date + 1, null, 'Precio en planta') as prop1 \gset
select public.proponer_precio(:'p1', 'FCA', :'puno'::uuid, 450, 440, :'hoy'::date + 1, null, 'Otra planta') as prop2 \gset
select pg_temp.verificar(pg_temp.error_de(format($q$select public.proponer_precio(%L, 'FCA', %L::uuid, 401, 396, %L, null, 'Repetida')$q$,
  :'p1', :'fab', :'hoy'::date + 2)) like '%Incoterm y lugar%', 'una sola pendiente por lugar');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.proponer_precio(%L, 'FCA', null::uuid, 401, 396, %L, null, 'Sin lugar')$q$,
  :'p1', :'hoy'::date + 2)) like '%lugar%', 'la propuesta exige lugar');
select pg_temp.como(:'adm');
select public.aprobar_propuesta_precio(:'prop1', null) as aprobado \gset
select pg_temp.verificar((select lugar_id = :'fab' and precio_lista = 400 from public.precios_referencia where id = :'aprobado'),
  'el precio aprobado entra en el lugar de la propuesta');

-- La cotización toma el piso de su mismo lugar.
\set datos '{"cliente_id": "%s", "incoterm": "CPT", "lugar_id": "%s", "despacho_desde": "%s", "despacho_hasta": "%s", "terminos_pago": "credito", "saldo_dias": 30, "medio_pago": "transferencia", "validez_dias": 10, "contacto": "Juana"}'
\set lineas '[{"producto_id": "%s", "toneladas": 29, "tolerancia_pct": 5, "precio_base": %s, "descuentos": []}]'
select public.guardar_cotizacion(null, format(:'datos', :'cli', :'puno', :'hoy', :'hoy'::date + 20)::jsonb, '[]',
  format(:'lineas', :'p1', 530)::jsonb) as c_puno \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.emitir_cotizacion(%L)', :'c_puno')) like 'BAJO_PISO:%piso USD 550%',
  'en Puno manda el piso de Puno (530 < 550)');
select public.guardar_cotizacion(null, format(:'datos', :'cli', :'pe', :'hoy', :'hoy'::date + 20)::jsonb, '[]',
  format(:'lineas', :'p1', 530)::jsonb) as c_pe \gset
select pg_temp.verificar(public.emitir_cotizacion(:'c_pe') = 'enviada', 'en Desaguadero (Perú) 530 está sobre el piso 505');
select pg_temp.verificar((select precio_piso = 505 from public.cotizacion_lineas where cotizacion_id = :'c_pe'), 'la línea guarda el piso de su lugar');
select public.guardar_cotizacion(null, format(:'datos', :'cli', :'bo', :'hoy', :'hoy'::date + 20)::jsonb, '[]',
  format(:'lineas', :'p1', 100)::jsonb) as c_bo \gset
select pg_temp.verificar(public.emitir_cotizacion(:'c_bo') = 'enviada'
  and (select precio_piso is null from public.cotizacion_lineas where cotizacion_id = :'c_bo'), 'un lugar sin lista no tiene piso');

-- Sin acceso anónimo.
reset role;
set role anon;
select pg_temp.verificar(pg_temp.error_de(format('select public.precio_vigente(%L, %L, %L::uuid, %L)', :'p1', 'CPT', :'pe', :'hoy')) like '%permission denied%',
  'anónimo no consulta precios');
reset role;

-- Limpieza para la ida y vuelta de la reversión: no deben quedar dos lugares con fechas cruzadas.
delete from public.cotizaciones where cliente_id = :'cli';
delete from public.precios_propuestas where producto_id = :'p1';
delete from public.precios_referencia where producto_id = :'p1';

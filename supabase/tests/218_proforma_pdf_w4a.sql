-- W4a: copia fija del PDF de la proforma (tipo «proforma_emitida»).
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
grant execute on function pg_temp.verificar(boolean, text), pg_temp.como(uuid), pg_temp.error_de(text) to authenticated;
select id as isa from public.usuarios where nombre = 'Isabel Paredes' \gset
select id as ron from public.usuarios where nombre = 'Ronald' \gset
select id as log from public.usuarios where nombre = 'Logística 201' \gset

-- Una cotización emitida y un borrador; ambos clientes a cargo de Isabel. Los PDF «subidos» se simulan en storage.
select id as cot from public.cotizaciones where emitida_en is not null and numero is not null and estado in ('enviada', 'aprobada') order by creado_en limit 1 \gset
select id as bor from public.cotizaciones where estado = 'borrador' order by creado_en limit 1 \gset
update public.clientes set comercial_id = :'isa' where id in (select cliente_id from public.cotizaciones where id in (:'cot', :'bor'));
insert into storage.objects (bucket_id, name) values
  ('comercial', 'cotizaciones/' || :'cot' || '/Proforma-a.pdf'),
  ('comercial', 'cotizaciones/' || :'cot' || '/Proforma-b.pdf'),
  ('comercial', 'cotizaciones/' || :'cot' || '/foto.jpg'),
  ('comercial', 'cotizaciones/' || :'bor' || '/Proforma-c.pdf');
select set_config('w4a.cot', :'cot', false) \g /dev/null
select set_config('w4a.bor', :'bor', false) \g /dev/null
select repeat('a', 64) as huella \gset

-- Controles.
select pg_temp.como(:'isa');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_proforma_emitida(%L, %L, %L, 1000)', :'bor', 'cotizaciones/' || :'bor' || '/Proforma-c.pdf', :'huella'))
                         like '%todavía no se emitió%', 'un borrador no tiene PDF fijo');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_proforma_emitida(%L, %L, %L, 1000)', :'cot', 'cotizaciones/' || :'bor' || '/Proforma-c.pdf', :'huella'))
                         like '%no corresponde%', 'la ruta debe ser de la misma cotización');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_proforma_emitida(%L, %L, %L, 1000)', :'cot', 'cotizaciones/' || :'cot' || '/foto.jpg', :'huella'))
                         like '%no corresponde%', 'solo PDF');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_proforma_emitida(%L, %L, %L, 1000)', :'cot', 'cotizaciones/' || :'cot' || '/no-existe.pdf', :'huella'))
                         like '%No se encontró%', 'el archivo tiene que estar subido');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_documento_cotizacion(%L, %L, null, %L, %L, 1000, %L)', :'cot', 'proforma_emitida', 'cotizaciones/' || :'cot' || '/Proforma-b.pdf', :'huella', 'application/pdf'))
                         like '%la genera el sistema%', 'nadie sube a mano una «proforma emitida»');
reset role;
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_proforma_emitida(%L, %L, %L, 1000)', :'cot', 'cotizaciones/' || :'cot' || '/Proforma-a.pdf', :'huella'))
                         like '%Solo el administrador o el comercial%', 'logística no guarda el PDF');
reset role;

-- Isabel guarda la copia fija; un segundo intento devuelve la misma.
select pg_temp.como(:'isa');
set role authenticated;
select public.registrar_proforma_emitida(:'cot', 'cotizaciones/' || :'cot' || '/Proforma-a.pdf', :'huella', 1000) as doc1 \gset
select public.registrar_proforma_emitida(:'cot', 'cotizaciones/' || :'cot' || '/Proforma-b.pdf', :'huella', 2000) as doc2 \gset
select pg_temp.verificar(:'doc1' = :'doc2', 'no se duplica: devuelve la copia vigente');
select pg_temp.verificar((select tipo = 'proforma_emitida' and mime = 'application/pdf' and descripcion like 'Proforma N.º %' and bytes = 1000 and subido_por = :'isa'
                            from public.documentos_comerciales where id = :'doc1'), 'queda como proforma emitida, con número y quien la generó');
select pg_temp.verificar((select pedido_id is not distinct from (select pedido_id from public.cotizaciones where id = :'cot')
                            from public.documentos_comerciales where id = :'doc1'), 'si ya hay pedido, también se ve en el pedido');
select pg_temp.verificar(pg_temp.error_de(format('update public.documentos_comerciales set bytes = 1 where id = %L', :'doc1')) is not null
                         or (select bytes = 1000 from public.documentos_comerciales where id = :'doc1'), 'nadie la modifica directamente');
-- No vale como constancia del cliente (la regla de aprobar mira aceptación, proforma y contrato).
select pg_temp.verificar(not exists (select 1 from public.documentos_comerciales where id = :'doc1' and tipo in ('aceptacion', 'proforma', 'contrato')),
                         'la copia del sistema no cuenta como constancia de aprobación');
select pg_temp.verificar(pg_temp.error_de(format('select public.anular_documento_comercial(%L, %L)', :'doc1', 'Prueba de anulación')) like '%Solo el administrador%',
                         'el comercial no anula la proforma emitida');
reset role;
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar((select count(*) = 0 from public.documentos_comerciales where id = :'doc1'), 'logística no ve el PDF con precios');
reset role;

-- El administrador la anula y se puede volver a generar.
select pg_temp.como(:'ron');
set role authenticated;
select public.anular_documento_comercial(:'doc1', 'Se corrigieron los datos del exportador');
select public.registrar_proforma_emitida(:'cot', 'cotizaciones/' || :'cot' || '/Proforma-b.pdf', :'huella', 2000) as doc3 \gset
reset role;
select pg_temp.verificar(:'doc3' <> :'doc1', 'tras anular, se genera una nueva copia');
select pg_temp.verificar((select count(*) = 1 from public.documentos_comerciales where cotizacion_id = :'cot' and tipo = 'proforma_emitida' and anulado_en is null),
                         'una sola copia vigente por cotización');
select pg_temp.verificar(pg_temp.error_de(format($q$insert into public.documentos_comerciales (cotizacion_id, tipo, ruta, sha256, bytes, mime)
                                                   values (%L, 'proforma_emitida', 'cotizaciones/x/otra.pdf', %L, 10, 'application/pdf')$q$, :'cot', :'huella'))
                         like '%duplicate key%', 'el índice impide dos copias vigentes');
select pg_temp.verificar(has_function_privilege('anon', 'public.registrar_proforma_emitida(uuid, text, text, integer)', 'execute') = false,
                         'anon no ejecuta la función');

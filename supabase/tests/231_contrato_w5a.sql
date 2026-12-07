-- W5a: contrato con huella, firmantes de Reynales, firma automática y con PIN, verificación pública.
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

insert into auth.users (email, raw_user_meta_data) values ('adm231@reynales.test', '{"nombre": "Ronald W5a"}') returning id as adm \gset
insert into auth.users (email, raw_user_meta_data) values ('sup231@reynales.test', '{"nombre": "Suplente W5a"}') returning id as sup \gset
insert into auth.users (email, raw_user_meta_data) values ('com231@reynales.test', '{"nombre": "Comercial W5a"}') returning id as com \gset
insert into auth.users (email, raw_user_meta_data) values ('log231@reynales.test', '{"nombre": "Logística W5a"}') returning id as log \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'sup';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';

-- Dos cotizaciones emitidas del mismo cliente: una aprobada sin precio de lista (pide PIN) y otra a precio de lista (automática).
select id as c1 from public.cotizaciones where emitida_en is not null and numero is not null order by creado_en limit 1 \gset
select cliente_id as cli from public.cotizaciones where id = :'c1' \gset
update public.clientes set comercial_id = :'com', direccion = null where id = :'cli';
update public.cotizaciones set estado = 'aprobada', aprobada_en = now(), comercial_id = :'com' where id = :'c1';
delete from public.precios_referencia
 where (producto_id, incoterm) in (select l.producto_id, c.incoterm from public.cotizacion_lineas l join public.cotizaciones c on c.id = l.cotizacion_id where c.id = :'c1');
select '{"titulo": "CONTRATO DE PRUEBA", "partes": {"vendedor": "Industrias Reynales", "comprador": "Cliente W5a"}, "clausulas": [{"titulo": "OBJETO", "texto": "Venta de prueba."}]}' as cont \gset
select encode('\x89504e470d0a1a0a'::bytea || decode(repeat('00', 200), 'hex'), 'base64') as png \gset

-- ── Configuración: solo el administrador ─────────────────────────────────────────────────
select pg_temp.como(:'com');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_firmante(%L, %L, %L, %L)', 'titular', :'com', 'Comercial', 'Comercial'))
                         like '%Solo el administrador%', 'el comercial no define firmantes');
select pg_temp.verificar(pg_temp.error_de('select public.fijar_reglas_contrato(false, null, null)') like '%Solo el administrador%',
                         'el comercial no cambia las reglas');
reset role;
select pg_temp.como(:'adm');
set role authenticated;
select public.guardar_firmante('titular', :'adm', 'Ronald Reynales', 'Representante Legal') as tit \gset
select public.guardar_firmante('suplente', :'sup', 'Suplente Reynales', 'Apoderado') as sup_f \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_firmante(%L, %L, %L, %L)', 'suplente', :'adm', 'X Y Z', 'Cargo')) like '%otro firmante%',
                         'una persona no ocupa los dos roles');
select pg_temp.verificar(pg_temp.error_de(format('select public.fijar_firma_firmante(%L, %L)', :'tit', encode('hola mundo', 'base64'))) like '%PNG%',
                         'la firma tiene que ser PNG');
select public.fijar_firma_firmante(:'tit', :'png') \g /dev/null
select pg_temp.verificar((select tiene_firma and not tiene_pin from public.firmantes_empresa where id = :'tit'), 'el titular queda con firma y sin PIN');
select pg_temp.verificar(pg_temp.error_de('select count(*) from public.firmantes_secretos') like '%permission denied%', 'nadie lee la tabla de secretos');
select pg_temp.verificar(pg_temp.error_de('select public.fijar_pin_firmante(null, ''1234'')') like '%menos fácil%', 'PIN obvio rechazado');
select public.fijar_pin_firmante(null, '2580') \g /dev/null
select pg_temp.verificar((select tiene_pin from public.firmantes_empresa where id = :'tit'), 'el titular pone su PIN');
select pg_temp.verificar(not public.fijar_pin_firmante('9999', '3690'), 'con el PIN actual errado no cambia');
reset role;
select pg_temp.verificar((select extensions.crypt('2580', pin_hash) = pin_hash from public.firmantes_secretos where firmante_id = :'tit'),
                         'cambiar el PIN exige el actual');
select pg_temp.verificar((select pin_intentos = 1 from public.firmantes_secretos where firmante_id = :'tit'), 'el intento con el PIN actual errado cuenta');
update public.firmantes_secretos set pin_intentos = 0 where firmante_id = :'tit';
select pg_temp.como(:'sup');
set role authenticated;
select pg_temp.verificar((select count(*) = 1 from public.firmantes_empresa), 'el suplente solo ve su propia ficha');
select pg_temp.verificar(public.ver_firma_firmante(:'tit') is null, 'el suplente no ve la firma del titular');
reset role;

-- ── Emitir: logística no puede, el comercial sí; sin precio de lista no hay firma automática ──────
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.emitir_contrato(%L, %L)', :'c1', :'cont')) like '%Solo el administrador o el comercial%',
                         'logística no genera contratos');
reset role;
select pg_temp.como(:'com');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.emitir_contrato(%L, %L)', :'c1', '{"clausulas": []}')) like '%vacío%',
                         'un contrato sin cláusulas no se emite');
select public.emitir_contrato(:'c1', :'cont') as r1 \gset
select (:'r1'::jsonb ->> 'id') as k1 \gset
select pg_temp.verificar((:'r1'::jsonb ->> 'nuevo')::boolean and not (:'r1'::jsonb ->> 'firma_automatica')::boolean,
                         'sin precio de lista: queda esperando la firma con PIN');
select pg_temp.verificar((select huella = encode(extensions.digest(convert_to(contenido::text, 'UTF8'), 'sha256'), 'hex') and codigo ~ '^[0-9A-Z]{10}$'
                            from public.contratos where id = :'k1'), 'la huella es la del contenido y hay código para el QR');
select pg_temp.verificar((public.emitir_contrato(:'c1', '{"clausulas": [{"titulo": "OTRO", "texto": "x"}]}') ->> 'id') = :'k1',
                         'un segundo intento devuelve el mismo contrato');
select pg_temp.verificar((select count(*) = 1 from public.tareas_comerciales where cliente_id = :'cli' and estado = 'pendiente'
                            and titulo like 'Completar datos del cliente%' and responsable_id = :'com'), 'falta la dirección: tarea para el comercial');
select pg_temp.verificar(pg_temp.error_de(format('select public.firmar_contrato_reynales(%L, %L)', :'k1', '2580')) like '%titular o el suplente%',
                         'el comercial no firma por Reynales');
select pg_temp.verificar(pg_temp.error_de(format('update public.contratos set estado = %L where id = %L', 'firmado_reynales', :'k1')) is not null
                         or (select estado = 'generado' from public.contratos where id = :'k1'), 'nadie cambia el contrato directamente');
select pg_temp.verificar(public.imagen_firma_contrato(:'k1') is null, 'sin firmar no se entrega la imagen de la firma');
reset role;

-- ── Firmar con PIN: dos errores, el tercero bloquea; luego firma ──────────────────────────
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar((public.firmar_contrato_reynales(:'k1', '1111') ->> 'quedan') = '2', 'PIN incorrecto: quedan 2');
select pg_temp.verificar((public.firmar_contrato_reynales(:'k1', '1112') ->> 'quedan') = '1', 'PIN incorrecto: queda 1');
select pg_temp.verificar((public.firmar_contrato_reynales(:'k1', '1113') ->> 'estado') = 'bloqueado', 'el tercer error bloquea 15 minutos');
select pg_temp.verificar((public.firmar_contrato_reynales(:'k1', '2580') ->> 'estado') = 'bloqueado', 'bloqueado aun con el PIN correcto');
reset role;
update public.firmantes_secretos set pin_bloqueado_hasta = now() - interval '1 second' where firmante_id = :'tit';
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar((public.firmar_contrato_reynales(:'k1', '2580') ->> 'estado') = 'ok', 'con el PIN correcto firma');
select pg_temp.verificar((select estado = 'firmado_reynales' and firma_reynales_modo = 'pin' and firma_reynales_nombre = 'Ronald Reynales'
                                 and firma_reynales_usuario = :'adm' from public.contratos where id = :'k1'), 'queda firmado por el titular, con PIN');
select pg_temp.verificar(pg_temp.error_de(format('select public.firmar_contrato_reynales(%L, %L)', :'k1', '2580')) like '%ya firmó%', 'no se firma dos veces');
select pg_temp.verificar(public.imagen_firma_contrato(:'k1') is not null, 'firmado: el panel obtiene la imagen para el PDF');
select pg_temp.verificar((select count(*) = 3 from public.contrato_eventos where contrato_id = :'k1' and tipo = 'pin_fallido'),
                         'los intentos fallidos quedan en la constancia');
reset role;

-- PDF: ruta de la misma cotización y archivo subido.
select 'cotizaciones/' || :'c1' || '/Contrato-w5a.pdf' as ruta \gset
insert into storage.objects (bucket_id, name) values ('comercial', :'ruta');
select pg_temp.como(:'com');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_pdf_contrato(%L, %L, %L, 1000)', :'k1', 'cotizaciones/otra/x.pdf', repeat('a', 64)))
                         like '%no corresponde%', 'el PDF tiene que ser de la misma cotización');
select public.registrar_pdf_contrato(:'k1', :'ruta', repeat('b', 64), 1234) \g /dev/null
select pg_temp.verificar((select pdf_ruta = :'ruta' and pdf_bytes = 1234 from public.contratos where id = :'k1'), 'se guarda el PDF');
select pg_temp.verificar(pg_temp.error_de(format('select public.anular_contrato(%L, %L)', :'k1', 'Prueba W5a')) like '%Solo el administrador%',
                         'el comercial no anula un contrato');
reset role;
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar((select count(*) = 0 from public.contratos where id = :'k1'), 'logística no ve el contrato (tiene precios)');
select pg_temp.verificar(public.imagen_firma_contrato(:'k1') is null, 'logística no obtiene la imagen de la firma');
reset role;

-- ── Verificación pública ─────────────────────────────────────────────────────────────────
select codigo as cod from public.contratos where id = :'k1' \gset
set role anon;
select pg_temp.verificar((select (public.verificar_contrato(lower(:'cod')) ->> 'estado') = 'firmado_reynales'), 'el QR muestra el estado (sin distinguir mayúsculas)');
select pg_temp.verificar((select public.verificar_contrato(:'cod') ->> 'comprador') = 'Cliente W5a', 'muestra las partes');
select pg_temp.verificar(public.verificar_contrato(:'cod')::text not like '%precio%', 'sin precios');
select pg_temp.verificar(public.verificar_contrato('NOEXISTE00') is null, 'un código inventado no muestra nada');
select pg_temp.verificar(pg_temp.error_de('select count(*) from public.contratos') like '%permission denied%', 'anónimo no lee contratos');
reset role;

-- ── Anular y volver a emitir a precio de lista: firma automática ───────────────────────────
select pg_temp.como(:'adm');
set role authenticated;
select public.anular_contrato(:'k1', 'Prueba W5a: se vuelve a emitir') \g /dev/null
reset role;
insert into public.precios_referencia (producto_id, incoterm, lugar_id, precio_lista, vigente_desde)
select distinct l.producto_id, c.incoterm, c.lugar_id, 0.01, '2020-01-01'::date
  from public.cotizacion_lineas l join public.cotizaciones c on c.id = l.cotizacion_id where c.id = :'c1';
select pg_temp.como(:'com');
set role authenticated;
select public.emitir_contrato(:'c1', :'cont') as r2 \gset
select pg_temp.verificar((:'r2'::jsonb ->> 'id') <> :'k1' and (:'r2'::jsonb ->> 'firma_automatica')::boolean, 'a precio de lista: contrato nuevo firmado solo');
select pg_temp.verificar((select firma_reynales_modo = 'automatica' and firma_reynales_cargo = 'Representante Legal' from public.contratos where id = (:'r2'::jsonb ->> 'id')::uuid),
                         'firma automática a nombre del titular');
select pg_temp.verificar((select count(*) = 1 from public.tareas_comerciales where cliente_id = :'cli' and estado = 'pendiente' and titulo like 'Completar datos%'),
                         'no se repite la tarea de completar datos');
reset role;
select pg_temp.como(:'adm');
set role authenticated;
select public.fijar_reglas_contrato(false, null, null) \g /dev/null
select pg_temp.verificar((select not firma_automatica and recordatorio_horas = 48 and not original_papel from public.contrato_reglas), 'la regla se apaga');
reset role;

-- E13: PIN de firmante de 6 dígitos y bloqueo creciente (15 min, 1 h, 24 h).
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
select usuario_id as adm, id as fir from public.firmantes_empresa where rol = 'titular' and activo and tiene_firma \gset
select firma_automatica::text as auto_previa from public.contrato_reglas \gset
update public.contrato_reglas set firma_automatica = false;
select id as c1 from public.cotizaciones where emitida_en is not null and numero is not null order by creado_en limit 1 \gset
update public.cotizaciones set estado = 'aprobada', aprobada_en = now() where id = :'c1';
update public.contratos set estado = 'anulado', anulado_en = now(), motivo_anulacion = 'prueba 321' where cotizacion_id = :'c1' and anulado_en is null;
-- Contenido mínimo; si ya está la comparación de E12, se agrega el bloque «datos» correcto.
select pg_temp.como(:'adm');
set role authenticated;
select '{"titulo": "CONTRATO 321", "clausulas": [{"titulo": "OBJETO", "texto": "Venta."}]}'::jsonb || jsonb_build_object('datos', jsonb_build_object(
  'moneda', c.moneda, 'incoterm', c.incoterm, 'lugar_id', c.lugar_id,
  'toneladas', (select sum(toneladas) from public.cotizacion_lineas where cotizacion_id = c.id),
  'total', (select round(sum(public.precio_neto_linea(l.id) * l.toneladas), 2) from public.cotizacion_lineas l where l.cotizacion_id = c.id),
  'lineas', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'toneladas', l.toneladas, 'precio', public.precio_neto_linea(l.id))), '[]')
               from public.cotizacion_lineas l where l.cotizacion_id = c.id))) as cont
  from public.cotizaciones c where c.id = :'c1' \gset
select (public.emitir_contrato(:'c1', :'cont'::jsonb) ->> 'id') as k \gset
reset role;
select pg_temp.verificar((select estado = 'generado' from public.contratos where id = :'k'), 'contrato por firmar');

-- 1 · El PIN de 4 números ya guardado no sirve para firmar: pide cambiarlo (sin contar intento).
select pg_temp.verificar((select tiene_pin and not pin_seis from public.firmantes_empresa where id = :'fir'), 'el PIN anterior queda marcado como de 4 números');
set role authenticated;
select pg_temp.verificar((public.firmar_contrato_reynales(:'k', '2580') ->> 'estado') = 'cambiar_pin', 'con PIN de 4 números pide cambiarlo');
-- 2 · Cambiar a 6 números usando el de 4 como PIN actual; los fáciles se rechazan.
select pg_temp.verificar(pg_temp.error_de('select public.fijar_pin_firmante(''2580'', ''3690'')') like '%6 números%', 'el PIN nuevo debe tener 6 números');
select pg_temp.verificar(pg_temp.error_de('select public.fijar_pin_firmante(''2580'', ''777777'')') like '%menos fácil%', 'números repetidos rechazados');
select pg_temp.verificar(pg_temp.error_de('select public.fijar_pin_firmante(''2580'', ''123456'')') like '%menos fácil%', '123456 rechazado');
select pg_temp.verificar(public.fijar_pin_firmante('2580', '258014'), 'con el PIN de 4 como actual se pone uno de 6');
reset role;
select pg_temp.verificar((select pin_seis from public.firmantes_empresa where id = :'fir'), 'queda marcado de 6 números');

-- 3 · Bloqueo creciente: 15 minutos, luego 1 hora, luego 24 horas.
set role authenticated;
select pg_temp.verificar((public.firmar_contrato_reynales(:'k', '2580') ->> 'quedan') = '2', 'un PIN de 4 números ya no vale: quedan 2');
select pg_temp.verificar((public.firmar_contrato_reynales(:'k', '000001') ->> 'quedan') = '1', 'queda 1');
select public.firmar_contrato_reynales(:'k', '000002') as b1 \gset
reset role;
select pg_temp.verificar(:'b1'::jsonb ->> 'estado' = 'bloqueado' and :'b1'::jsonb ->> 'espera' = '15 minutos'
  and (select pin_bloqueado_hasta between now() + interval '14 minutes' and now() + interval '16 minutes' and pin_bloqueos = 1
         from public.firmantes_secretos where firmante_id = :'fir'), 'primer bloqueo: 15 minutos');
update public.firmantes_secretos set pin_bloqueado_hasta = now() - interval '1 second' where firmante_id = :'fir';
set role authenticated;
select public.firmar_contrato_reynales(:'k', '000003') \g /dev/null
select public.firmar_contrato_reynales(:'k', '000004') \g /dev/null
select public.firmar_contrato_reynales(:'k', '000005') as b2 \gset
reset role;
select pg_temp.verificar(:'b2'::jsonb ->> 'espera' = '1 hora'
  and (select pin_bloqueado_hasta between now() + interval '59 minutes' and now() + interval '61 minutes' and pin_bloqueos = 2
         from public.firmantes_secretos where firmante_id = :'fir'), 'segundo bloqueo: 1 hora');
update public.firmantes_secretos set pin_bloqueado_hasta = now() - interval '1 second' where firmante_id = :'fir';
set role authenticated;
select public.firmar_contrato_reynales(:'k', '000006') \g /dev/null
select public.firmar_contrato_reynales(:'k', '000007') \g /dev/null
select public.firmar_contrato_reynales(:'k', '000008') as b3 \gset
reset role;
select pg_temp.verificar(:'b3'::jsonb ->> 'espera' = '24 horas'
  and (select pin_bloqueado_hasta between now() + interval '23 hours 59 minutes' and now() + interval '24 hours 1 minute'
         from public.firmantes_secretos where firmante_id = :'fir'), 'tercer bloqueo: 24 horas');
select pg_temp.verificar((select count(*) = 3 from public.contrato_eventos where contrato_id = :'k' and tipo = 'pin_fallido' and (detalle ->> 'bloqueado')::boolean),
  'cada bloqueo queda en el historial del contrato');
set role authenticated;
select pg_temp.verificar((public.firmar_contrato_reynales(:'k', '258014') ->> 'estado') = 'bloqueado', 'bloqueado aun con el PIN correcto');
reset role;

-- 4 · Pasado el bloqueo, el PIN correcto firma y el contador vuelve a cero.
update public.firmantes_secretos set pin_bloqueado_hasta = now() - interval '1 second' where firmante_id = :'fir';
set role authenticated;
select pg_temp.verificar((public.firmar_contrato_reynales(:'k', '258014') ->> 'estado') = 'ok', 'con el PIN de 6 correcto firma');
reset role;
select pg_temp.verificar((select pin_bloqueos = 0 and pin_intentos = 0 from public.firmantes_secretos where firmante_id = :'fir'), 'el contador de bloqueos vuelve a cero');

-- 5 · Cambiar el PIN con el actual errado también bloquea en forma creciente.
set role authenticated;
select pg_temp.verificar(not public.fijar_pin_firmante('111111', '369258'), 'con el PIN actual errado no cambia');
select public.fijar_pin_firmante('111112', '369258') \g /dev/null
select public.fijar_pin_firmante('111113', '369258') \g /dev/null
reset role;
select pg_temp.verificar((select pin_bloqueos = 1 and pin_bloqueado_hasta > now() from public.firmantes_secretos where firmante_id = :'fir'),
  'tres errores al cambiar el PIN también bloquean');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de('select public.fijar_pin_firmante(''258014'', ''369258'')') like 'PIN bloqueado%hasta las%', 'bloqueado, no deja cambiar');
reset role;

-- 6 · El administrador borra el PIN: todo vuelve a cero y el firmante pone uno nuevo.
update public.firmantes_secretos set pin_bloqueado_hasta = null where firmante_id = :'fir';
set role authenticated;
select public.quitar_pin_firmante(:'fir');
select pg_temp.verificar(public.fijar_pin_firmante(null, '258014'), 'tras borrarlo, pone uno nuevo de 6');
reset role;
select pg_temp.verificar((select pin_seis and tiene_pin from public.firmantes_empresa where id = :'fir')
  and (select pin_bloqueos = 0 from public.firmantes_secretos where firmante_id = :'fir'), 'listo para firmar con 6 números');
select pg_temp.verificar(not has_function_privilege('anon', 'public.fijar_pin_firmante(text, text)', 'execute'), 'anon sin acceso');
update public.contrato_reglas set firma_automatica = :'auto_previa'::boolean;
update public.contratos set estado = 'anulado', anulado_en = now(), motivo_anulacion = 'prueba 321' where id = :'k';

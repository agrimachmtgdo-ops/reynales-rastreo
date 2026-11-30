-- App de choferes A4: avisos de despacho al chofer (enviar, entregar con el envío, recibido, entendido y automáticos).
\set QUIET on
\pset tuples_only on
\pset format unaligned

create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then
    raise exception 'FALLÓ: %', mensaje;
  end if;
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
create function pg_temp.como_chofer(usuario uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', usuario, 'role', 'authenticated', 'is_anonymous', true)::text, false)
$$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text), pg_temp.como(uuid), pg_temp.como_chofer(uuid) to authenticated, anon;

insert into auth.users (email) values ('adm121@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('com121@reynales.test') returning id as com \gset
insert into auth.users (is_anonymous) values (true) returning id as chofer \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';

insert into public.clientes (razon_social, pais) values ('Cliente 121', 'PE') returning id as cli \gset
select id as dest from public.ubicaciones where nombre = 'Puno' \gset
select id as lpz from public.ubicaciones where nombre = 'La Paz' \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
insert into public.transportistas (razon_social) values ('Trans 121') returning id as t1 \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer 121') returning id as c1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1210ABC') returning id as v1 \gset
insert into public.misiones (cliente_id, origen_id, destino_id, factura)
  values (:'cli', :'fab', :'dest', 'F-121') returning id as m1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id)
  values (:'m1', :'t1', :'c1', :'v1') returning id as a1 \gset

select pg_temp.como(:'adm');
set role authenticated;
select codigo as codigo from public.crear_invitacion(:'a1') \gset
reset role;
select version as pol from public.politicas_rastreo where vigente \gset
select pg_temp.como_chofer(:'chofer');
set role authenticated;
select public.activar_invitacion(:'codigo', 'android-121') \g /dev/null
select public.aceptar_politica(:'a1', :'pol') \g /dev/null
select public.marcar_etapa_chofer(:'a1', 'cargado') \g /dev/null
-- El chofer no puede enviar avisos.
select pg_temp.verificar(pg_temp.error_de(format($$select public.enviar_aviso_chofer(%L, 'hola')$$, :'a1')) is not null, 'el chofer no envía avisos');
reset role;

-- Comercial no envía; el administrador sí (con límite de 200 caracteres).
select pg_temp.como(:'com');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.enviar_aviso_chofer(%L, 'Llame a despacho')$$, :'a1')) like 'Solo logística%', 'comercial no envía avisos');
reset role;
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.enviar_aviso_chofer(%L, %L)$$, :'a1', repeat('x', 201))) like '%200 caracteres%', 'rechaza más de 200 caracteres');
select public.enviar_aviso_chofer(:'a1', '  Llame a despacho  ') as av1 \gset
reset role;
select pg_temp.verificar((select texto = 'Llame a despacho' and origen = 'despacho' and creado_por = :'adm' from public.avisos_chofer where id = :'av1'), 'guarda el aviso sin espacios sobrantes');

-- Llega con el siguiente envío y se repite hasta confirmar.
select pg_temp.como_chofer(:'chofer');
set role authenticated;
select public.registrar_posiciones_v2(:'a1', '[]'::jsonb) as r1 \gset
select pg_temp.verificar(jsonb_array_length(:'r1'::jsonb -> 'avisos') = 1 and :'r1'::jsonb -> 'avisos' -> 0 ->> 'texto' = 'Llame a despacho', 'el aviso viaja con la respuesta del envío');
select public.registrar_posiciones_v2(:'a1', '[]'::jsonb) as r2 \gset
select pg_temp.verificar(jsonb_array_length(:'r2'::jsonb -> 'avisos') = 1, 'se repite mientras no se confirme');
select pg_temp.verificar(public.marcar_avisos(:'a1', array[:'av1'::uuid]) = 1, 'confirma recibido');
select public.registrar_posiciones_v2(:'a1', '[]'::jsonb) as r3 \gset
select pg_temp.verificar(jsonb_array_length(:'r3'::jsonb -> 'avisos') = 0, 'una vez recibido ya no se repite');
select public.marcar_avisos(:'a1', '{}', array[:'av1'::uuid]) \g /dev/null
reset role;
select pg_temp.verificar((select recibido_en is not null and entendido_en is not null from public.avisos_chofer where id = :'av1'), 'guarda recibido y entendido');

-- Otro teléfono no confirma avisos ajenos.
insert into auth.users (is_anonymous) values (true) returning id as intruso \gset
select pg_temp.como_chofer(:'intruso');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.marcar_avisos(%L, array[%L::uuid])$$, :'a1', :'av1')) like 'Sin acceso%', 'otro teléfono no confirma');
reset role;

-- Automáticos: cambio de destino (último tramo) y de transbordo (tramo anterior).
select pg_temp.como(:'adm');
update public.misiones set destino_id = :'lpz' where id = :'m1';
select pg_temp.verificar((select count(*) = 1 from public.avisos_chofer where asignacion_id = :'a1' and origen = 'sistema' and texto like 'Despacho cambió el destino: La Paz%'),
  'cambiar el destino avisa al camión');
update public.misiones set factura = 'F-121b' where id = :'m1';
select pg_temp.verificar((select count(*) = 1 from public.avisos_chofer where asignacion_id = :'a1' and origen = 'sistema'), 'otros cambios de la misión no avisan');
insert into public.tramos (mision_id, numero, lugar_inicio) values (:'m1', 2, 'Senkata') returning id as tr2 \gset
update public.tramos set lugar_inicio = 'Ventilla' where id = :'tr2';
select pg_temp.verificar((select count(*) = 1 from public.avisos_chofer where asignacion_id = :'a1' and texto = 'Cambió el punto de transbordo: Ventilla.'),
  'cambiar el lugar del transbordo avisa al camión del tramo anterior');
-- Un viaje cerrado no recibe avisos.
update public.asignaciones set etapa = 'entregado' where id = :'a1';
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.enviar_aviso_chofer(%L, 'hola')$$, :'a1')) like '%cerrado%', 'viaje cerrado no recibe avisos');
reset role;

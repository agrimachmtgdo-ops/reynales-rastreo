-- Misiones · Entrega M3a: transbordo confiable (recepción, precinto, tolerancia, conformidad del chofer).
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
create function pg_temp.como_chofer(usuario uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', usuario, 'role', 'authenticated', 'is_anonymous', true)::text, false)
$$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text), pg_temp.como(uuid), pg_temp.como_chofer(uuid)
  to authenticated, anon;

insert into auth.users (email) values ('adm260@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('com260@reynales.test') returning id as com \gset
insert into auth.users (is_anonymous) values (true) returning id as chofer \gset
insert into auth.users (is_anonymous) values (true) returning id as otro \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
insert into public.clientes (razon_social, pais) values ('Cliente 260', 'PE') returning id as cli \gset
select id as puno from public.ubicaciones where nombre = 'Puno' \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
insert into public.ubicaciones (nombre, tipo, lat, lon) values ('Senkata 260', 'punto_ruta', -16.56, -68.20) returning id as senk \gset
insert into public.productos (nombre, presentacion) values ('Harina 260', 'Sacos de 50 kg') returning id as prod \gset
insert into public.transportistas (razon_social) values ('Trans 260') returning id as t1 \gset
insert into public.transportistas (razon_social) values ('Transbordo 260') returning id as t2 \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer 260') returning id as c1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '2600AAA') returning id as v1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '2600BBB') returning id as v2 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '2600CCC') returning id as v3 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '2600DDD') returning id as v4 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '2600EEE') returning id as v5 \gset
-- m1: con transbordo en Senkata (punto del catálogo). m2: directo a Puno (entrega al cliente).
insert into public.misiones (cliente_id, origen_id, destino_id, producto_id, fuera_programa_motivo)
  values (:'cli', :'fab', :'puno', :'prod', 'Prueba 260') returning id as m1 \gset
insert into public.misiones (cliente_id, origen_id, destino_id, producto_id, fuera_programa_motivo)
  values (:'cli', :'fab', :'puno', :'prod', 'Prueba 260 B') returning id as m2 \gset
insert into public.tramos (mision_id, numero, transportista_id, lugar_inicio, ubicacion_id) values (:'m1', 2, :'t2', 'Senkata', :'senk');
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m1', :'t1', :'c1', :'v1') returning id as a1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m1', :'t1', :'c1', :'v2') returning id as a2 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m1', :'t1', :'c1', :'v5') returning id as a5 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m2', :'t1', :'c1', :'v3') returning id as a3 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m2', :'t1', :'c1', :'v4') returning id as a4 \gset
update public.asignaciones set precinto = 'PR-260' where id = :'a4';

select pg_temp.como(:'adm');
set role authenticated;
select public.guardar_lote(:'a1', null, jsonb_build_object('producto_id', :'prod', 'lote', 'L260A', 'presentacion', 'saco_50', 'unidades', 580)) \g /dev/null
select codigo as cod1 from public.crear_invitacion(:'a1') \gset
select codigo as cod3 from public.crear_invitacion(:'a3') \gset
select codigo as cod4 from public.crear_invitacion(:'a4') \gset
reset role;
select version as vig from public.politicas_rastreo where vigente \gset

-- QA-11: un camión sale y otro sigue en fábrica: la misión pasa a «En ruta».
select public.aplicar_etapa(:'a2', 'en_ruta', 'despacho', now() - interval '3 hours') \g /dev/null
select pg_temp.verificar((select etapa = 'en_ruta' from public.misiones where id = :'m1'), 'la misión sigue al camión que salió aunque otro siga en fábrica');

-- LOG-1: el chofer del tramo 1 ya no cierra con «Entregado»; marca «Llegué al transbordo».
select pg_temp.como_chofer(:'chofer');
set role authenticated;
select public.activar_invitacion(:'cod1', 'android-260') \g /dev/null
select public.aceptar_politica(:'a1', :'vig') \g /dev/null
select public.marcar_etapa_chofer(:'a1', 'cargado', now() - interval '2 hours') \g /dev/null
select pg_temp.verificar(pg_temp.error_de(format('select public.marcar_etapa_chofer(%L, ''entregado'')', :'a1')) like 'En el transbordo su viaje se cierra%',
  'el chofer del tramo 1 no puede marcar «Entregado»');
select pg_temp.verificar((public.chofer_llegue_transbordo(:'a1') ->> 'repetida')::boolean = false, '«Llegué al transbordo» queda registrado');
select pg_temp.verificar((public.chofer_llegue_transbordo(:'a1') ->> 'repetida')::boolean, 'y repetido responde ok');
select pg_temp.verificar(public.recepcion_para_chofer(:'a1') is null, 'antes de la recepción el chofer no ve conteo');
reset role;
select pg_temp.verificar((select llegada_transbordo is not null and etapa = 'cargado' from public.asignaciones where id = :'a1'),
  'el viaje sigue abierto hasta la recepción');
select pg_temp.verificar((public.resumen_viaje(:'a1') ->> 'llegada_transbordo') is not null, 'la app recibe la llegada al transbordo');
select pg_temp.verificar(pg_temp.error_de(format('select public.chofer_llegue_transbordo(%L)', :'a3')) is not null, 'sin código del viaje no se marca la llegada');

-- LOG-1: llegada automática cuando el GPS entra al punto del transbordo.
insert into public.posiciones (asignacion_id, capturado_en, punto)
  values (:'a2', now() - interval '10 minutes', extensions.st_setsrid(extensions.st_makepoint(-68.2005, -16.5602), 4326)::extensions.geography);
select pg_temp.verificar((select llegada_transbordo is not null from public.asignaciones where id = :'a2'), 'el GPS en Senkata marca la llegada al transbordo');
select pg_temp.verificar(exists (select 1 from public.eventos where asignacion_id = :'a2' and detalle ->> 'motivo' = 'llegada_transbordo'
                                   and (detalle ->> 'automatica')::boolean), 'con su nota automática');

-- LOG-1: despacho registra la recepción cuando la empresa del transbordo no tiene cuenta.
\set fr :m1 '/transb-r260.jpg'
\set fp :m1 '/transb-p260.jpg'
\set ft :m1 '/transb-t260.jpg'
select pg_temp.como(:'com');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_recepcion_despacho(%L, jsonb_build_object('presentacion','saco_50','unidades',580,'precinto_estado','sin_precinto','fotos',jsonb_build_array(%L)))$$, :'a1', :'fr')) like 'Solo el administrador o logística%',
  'comercial no registra la recepción');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_recepcion_transbordo(%L, '{}'::jsonb, null, 'despacho')$$, :'a1')) is not null,
  'el núcleo de la recepción no se llama directo');
select pg_temp.como(:'adm');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_recepcion_despacho(%L, jsonb_build_object('presentacion','saco_50','unidades',578,'fotos',jsonb_build_array(%L)))$$, :'a1', :'fr')) like 'Indique cómo llegó el precinto%',
  'el precinto es obligatorio');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_recepcion_despacho(%L, jsonb_build_object('presentacion','saco_50','unidades',578,'precinto_estado','intacto','fotos',jsonb_build_array(%L)))$$, :'a1', :'fr')) like 'Tome la foto del precinto%',
  'con precinto, la foto es obligatoria');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_recepcion_despacho(%L, jsonb_build_object('presentacion','saco_50','unidades',578,'precinto_estado','roto','precinto_foto','otra/x.jpg','fotos',jsonb_build_array(%L)))$$, :'a1', :'fr')) like 'Fotos no válidas%',
  'la foto del precinto debe ser de esta misión');
select public.registrar_recepcion_despacho(:'a1', jsonb_build_object('presentacion', 'saco_50', 'unidades', 578, 'precinto_estado', 'roto',
  'precinto_leido', 'PR-1', 'precinto_foto', :'fp', 'fotos', jsonb_build_array(:'fr'))) as r1 \gset
reset role;
select pg_temp.verificar((:'r1'::jsonb ->> 'fuera_tolerancia')::boolean and (:'r1'::jsonb ->> 'diferencia_unidades')::int = -2,
  'en sacos se compara el número: faltan 2 sacos (se avisa, no se bloquea)');
select pg_temp.verificar((select etapa = 'entregado' from public.asignaciones where id = :'a1'), 'la recepción cierra el viaje del tramo 1');
select pg_temp.verificar((select origen = 'despacho' and precinto_estado = 'roto' and registrado_por = :'adm' from public.recepciones_transbordo where asignacion_id = :'a1'),
  'queda la recepción de despacho con el precinto');
select pg_temp.verificar(exists (select 1 from public.eventos where asignacion_id = :'a1' and tipo = 'incidencia'
  and detalle ->> 'motivo' = 'diferencia_transbordo' and (detalle ->> 'diferencia_unidades')::int = -2), 'incidencia por los 2 sacos');
select pg_temp.verificar(exists (select 1 from public.eventos where asignacion_id = :'a1' and tipo = 'incidencia'
  and detalle ->> 'motivo' = 'precinto_transbordo' and detalle ->> 'estado' = 'roto'), 'incidencia por el precinto roto');

-- LOG-7: granel exige ticket de balanza con foto; dentro del 1 % no avisa.
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_recepcion_despacho(%L, jsonb_build_object('presentacion','granel','kg',29000,'precinto_estado','sin_precinto','fotos',jsonb_build_array(%L)))$$, :'a2', :'fr')) like 'En granel, escriba el número del ticket%',
  'en granel se exige el ticket de balanza');
select public.registrar_recepcion_despacho(:'a2', jsonb_build_object('presentacion', 'granel', 'kg', 29000, 'precinto_estado', 'sin_precinto',
  'ticket_balanza', 'TK-55', 'ticket_foto', :'ft', 'fotos', jsonb_build_array(:'fr'))) as r2 \gset
reset role;
select pg_temp.verificar((select ticket_balanza = 'TK-55' and ticket_foto = :'ft' from public.recepciones_transbordo where asignacion_id = :'a2'),
  'el ticket y su foto quedan guardados');
select pg_temp.verificar(public.tolerancia_transbordo_pct() = 1, 'la tolerancia del granel es 1 % (configurable)');

-- LOG-1: el chofer revisa el conteo y marca No conforme con motivo.
select pg_temp.como_chofer(:'chofer');
set role authenticated;
select public.recepcion_para_chofer(:'a1') as rc \gset
select pg_temp.verificar((:'rc'::jsonb ->> 'unidades')::int = 578 and (:'rc'::jsonb ->> 'unidades_esperadas')::int = 580
                         and (:'rc'::jsonb ->> 'puede_responder')::boolean and :'rc'::jsonb ->> 'recibio' = 'Despacho',
  'después del cierre el chofer ve lo que contaron');
select pg_temp.verificar(pg_temp.error_de(format('select public.chofer_conformidad_recepcion(%L, false, ''no'')', :'a1')) like 'Explique por qué%',
  '«No conforme» exige el motivo');
select public.chofer_conformidad_recepcion(:'a1', false, 'Entregué 580 sacos, conté con el operador') \g /dev/null
select pg_temp.verificar((public.chofer_conformidad_recepcion(:'a1', true) ->> 'repetida')::boolean, 'la respuesta no se cambia después');
reset role;
select pg_temp.verificar((select conforme_chofer = false and conforme_en is not null from public.recepciones_transbordo where asignacion_id = :'a1'),
  'queda «No conforme»');
select pg_temp.verificar(exists (select 1 from public.eventos where asignacion_id = :'a1' and tipo = 'incidencia' and detalle ->> 'motivo' = 'recepcion_no_conforme'),
  'y una incidencia para despacho');
select pg_temp.como_chofer(:'otro');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.recepcion_para_chofer(%L)', :'a1')) like 'Sin acceso%', 'otro teléfono no ve el conteo');
reset role;

-- La recepción del último tramo no se registra en el transbordo.
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_recepcion_despacho(%L, '{}'::jsonb)$$, :'a3')) like 'Este camión entrega al cliente%',
  'un camión que va al cliente no tiene recepción de transbordo');
reset role;

-- LOG-2: precinto en la entrega al cliente.
select pg_temp.como_chofer(:'chofer');
set role authenticated;
select public.activar_invitacion(:'cod4', 'android-260') \g /dev/null
select public.aceptar_politica(:'a4', :'vig') \g /dev/null
select public.marcar_etapa_chofer(:'a4', 'cargado') \g /dev/null
select pg_temp.verificar((public.carga_para_entrega(:'a4') -> 'precintos') = '["PR-260"]'::jsonb, 'la app sabe qué precinto revisar');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_entrega_chofer(%L, jsonb_build_object('recibido_por','Almacén Puno','kg',29000,'sin_guia',true,'precinto_estado','intacto'))$$, :'a4')) like 'Tome la foto del precinto%',
  'en la entrega, el precinto lleva foto');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_entrega_chofer(%L, jsonb_build_object('recibido_por','Almacén Puno','kg',29000,'sin_guia',true,'precinto_estado',null))$$, :'a4')) like 'Indique cómo llegó el precinto%',
  'la app nueva siempre responde el precinto');
select public.registrar_entrega_chofer(:'a4', jsonb_build_object('recibido_por', 'Almacén Puno', 'kg', 29000, 'sin_guia', true,
  'precinto_estado', 'no_coincide', 'precinto_leido', 'PR-999', 'precinto_foto', :'m2' || '/entrega-p260.jpg')) \g /dev/null
-- Una entrega guardada por la app anterior (sin la pregunta del precinto) se acepta.
select public.activar_invitacion(:'cod3', 'android-260') \g /dev/null
select public.aceptar_politica(:'a3', :'vig') \g /dev/null
select public.marcar_etapa_chofer(:'a3', 'cargado') \g /dev/null
select public.registrar_entrega_chofer(:'a3', jsonb_build_object('recibido_por', 'Almacén Puno', 'kg', 29000, 'sin_guia', true)) \g /dev/null
reset role;
select pg_temp.verificar((select precinto_estado = 'no_coincide' and precinto_leido = 'PR-999' from public.pruebas_entrega where asignacion_id = :'a4'),
  'queda el precinto leído en la entrega');
select pg_temp.verificar(exists (select 1 from public.eventos where asignacion_id = :'a4' and tipo = 'incidencia'
  and detalle ->> 'motivo' = 'precinto_entrega' and detalle -> 'esperados' = '["PR-260"]'::jsonb), 'incidencia: el precinto no coincide');
select pg_temp.verificar((select etapa = 'entregado' and precinto_estado is null from public.asignaciones a join public.pruebas_entrega p on p.asignacion_id = a.id where a.id = :'a3'),
  'la entrega de la app anterior se registra sin precinto');

-- LOG-2: despacho corrige el precinto de una entrega (sin foto) y queda la incidencia.
update public.pruebas_entrega set origen = 'logistica' where asignacion_id = :'a3';
select pg_temp.como(:'adm');
set role authenticated;
select public.registrar_entrega_despacho(:'a3', jsonb_build_object('recibido_por', 'Almacén Puno', 'kg', 29000, 'precinto_estado', 'roto')) \g /dev/null
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_entrega_despacho(%L, jsonb_build_object('recibido_por','Almacén Puno','kg',29000,'precinto_estado','roto','precinto_foto',%L))$$, :'a3', :'m2' || '/entrega-x.jpg')) like 'Desde el panel, la foto del precinto%',
  'desde el panel no se adjunta la foto del precinto');
reset role;
select pg_temp.verificar(exists (select 1 from public.eventos where asignacion_id = :'a3' and detalle ->> 'motivo' = 'precinto_entrega' and detalle ->> 'estado' = 'roto'),
  'la corrección de despacho también deja la incidencia');
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.trg_precinto_llegada()', 'execute'), 'el disparador del precinto es interno');

select pg_temp.verificar(true, 'M3a: transbordo confiable');

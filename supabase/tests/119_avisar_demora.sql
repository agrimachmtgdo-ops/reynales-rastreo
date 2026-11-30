-- App de choferes A2: «Avisar demora» (pausa de la alerta de detención, foto y plazo de fotos).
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

insert into auth.users (email) values ('adm119@reynales.test') returning id as adm \gset
insert into auth.users (is_anonymous) values (true) returning id as chofer \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';

insert into public.clientes (razon_social, pais) values ('Cliente 119', 'PE') returning id as cli \gset
select id as dest from public.ubicaciones where nombre = 'Puno' \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
insert into public.transportistas (razon_social) values ('Trans 119') returning id as t1 \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer 119') returning id as c1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1190ABC') returning id as v1 \gset
insert into public.misiones (cliente_id, origen_id, destino_id, factura)
  values (:'cli', :'fab', :'dest', 'F-119') returning id as m1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id)
  values (:'m1', :'t1', :'c1', :'v1') returning id as a1 \gset

select pg_temp.como(:'adm');
set role authenticated;
select codigo as codigo from public.crear_invitacion(:'a1') \gset
reset role;
select version as pol from public.politicas_rastreo where vigente \gset
select pg_temp.como_chofer(:'chofer');
set role authenticated;
select public.activar_invitacion(:'codigo', 'android-119') \g /dev/null
select public.aceptar_politica(:'a1', :'pol') \g /dev/null

-- Antes de iniciar el viaje no se puede avisar demora.
select pg_temp.verificar(pg_temp.error_de(format($$select public.avisar_demora(%L, 'bloqueo')$$, :'a1')) like '%no está en camino%', 'sin viaje iniciado no acepta avisos');
select public.marcar_etapa_chofer(:'a1', 'cargado') \g /dev/null
select pg_temp.verificar(pg_temp.error_de(format($$select public.avisar_demora(%L, 'siesta')$$, :'a1')) like 'Motivo%', 'rechaza un motivo desconocido');
reset role;

-- El camión está quieto desde hace 3 h (lo calcula el servidor con cada ubicación).
update public.asignaciones set ultima_lat = -16.5, ultima_lon = -68.15, ultima_senal = now() - interval '3 hours' where id = :'a1';
update public.asignaciones set ultima_senal = now() where id = :'a1';

select pg_temp.como_chofer(:'chofer');
set role authenticated;
select public.avisar_demora(:'a1', 'bloqueo', '  Bloqueo de vecinos en el puente  ', -16.5, -68.15,
  'demora-abc123xyz.jpg', now() - interval '1 minute') as r1 \gset
select pg_temp.verificar(:'r1'::jsonb ->> 'pausa' = 'pausa' and :'r1'::jsonb ->> 'foto_ruta' = :'m1' || '/demora-abc123xyz.jpg', 'el primer aviso pausa la alerta y devuelve la ruta de la foto');
-- Reintento del mismo aviso (la app no supo si llegó): no se duplica.
select public.avisar_demora(:'a1', 'bloqueo', null, null, null, null, now() - interval '1 minute') as r2 \gset
select pg_temp.verificar((:'r2'::jsonb ->> 'repetido')::boolean and :'r2'::jsonb ->> 'foto_ruta' = :'m1' || '/demora-abc123xyz.jpg', 'un reintento no duplica el aviso y devuelve la misma foto');
reset role;
select pg_temp.verificar((select demora_motivo = 'bloqueo' and demora_hasta between now() + interval '118 minutes' and now() + interval '120 minutes' and not demora_renovada
  from public.asignaciones where id = :'a1'), 'pausa de 2 h desde la hora del aviso');
select pg_temp.verificar((select count(*) = 1 and bool_and(foto_ruta = :'m1' || '/demora-abc123xyz.jpg' and detalle ->> 'nota' = 'Bloqueo de vecinos en el puente'
  and origen = 'chofer' and (detalle ->> 'lat')::float = -16.5)
  from public.eventos where asignacion_id = :'a1' and detalle ->> 'motivo' = 'demora_chofer'), 'el historial guarda motivo, nota, ubicación y foto');

-- Pasa 1 hora (se corre el reloj de los datos) y el chofer renueva (una sola vez en la misma parada).
update public.asignaciones set demora_desde = demora_desde - interval '1 hour', demora_hasta = demora_hasta - interval '1 hour' where id = :'a1';
update public.eventos set ocurrido_en = ocurrido_en - interval '1 hour' where asignacion_id = :'a1' and detalle ->> 'motivo' = 'demora_chofer';
select pg_temp.como_chofer(:'chofer');
set role authenticated;
select public.avisar_demora(:'a1', 'bloqueo', 'Sigue el bloqueo') as r3 \gset
select pg_temp.verificar(:'r3'::jsonb ->> 'pausa' = 'renovada', 'el segundo aviso renueva la pausa');
select public.avisar_demora(:'a1', 'control') as r4 \gset
select pg_temp.verificar(:'r4'::jsonb ->> 'pausa' = 'limite', 'el tercer aviso queda en el historial pero no extiende la pausa');
reset role;
select pg_temp.verificar((select demora_renovada and demora_motivo = 'control' from public.asignaciones where id = :'a1'), 'renovada una vez; guarda el último motivo');

-- El camión se mueve más de 300 m y se detiene otra vez: parada nueva, pausa nueva.
update public.asignaciones set ultima_lat = -16.6, ultima_lon = -68.2, ultima_senal = now() where id = :'a1';
select pg_temp.como_chofer(:'chofer');
set role authenticated;
select public.avisar_demora(:'a1', 'falla') as r5 \gset
select pg_temp.verificar(:'r5'::jsonb ->> 'pausa' = 'pausa', 'en una parada nueva el aviso vuelve a pausar');
-- Un aviso que llega tarde (guardado sin señal hace 3 h) queda en el historial sin pausar.
select public.avisar_demora(:'a1', 'clima', null, null, null, null, now() - interval '3 hours') as r6 \gset
select pg_temp.verificar(:'r6'::jsonb ->> 'pausa' = 'tarde', 'un aviso atrasado no pausa');
-- Un nombre con carpeta (otra misión) o raro: se ignora.
select public.avisar_demora(:'a1', 'otro', 'x', null, null, gen_random_uuid()::text || '/demora-abc123xyz.jpg') \g /dev/null
reset role;
select pg_temp.verificar((select foto_ruta is null from public.eventos where asignacion_id = :'a1' and detalle ->> 'causa' = 'otro'), 'no acepta una ruta de otra carpeta');

-- Foto subida: primero falla si no está en el almacenamiento; luego se confirma.
select pg_temp.como_chofer(:'chofer');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.foto_demora_subida(%L, %L)$$, :'a1', :'m1' || '/demora-abc123xyz.jpg')) like 'El archivo no se subió%', 'exige el archivo en el almacenamiento');
select pg_temp.verificar(pg_temp.error_de(format($$select public.foto_demora_subida(%L, %L)$$, :'a1', :'m1' || '/demora-otra.jpg')) like '%no es de esta demora%', 'rechaza una foto que no es de un aviso');
reset role;
insert into storage.objects (bucket_id, name) values ('documentos', :'m1' || '/demora-abc123xyz.jpg');
select pg_temp.como_chofer(:'chofer');
set role authenticated;
select public.foto_demora_subida(:'a1', :'m1' || '/demora-abc123xyz.jpg') \g /dev/null
reset role;
select pg_temp.verificar((select (detalle ->> 'foto_subida')::boolean from public.eventos where foto_ruta = :'m1' || '/demora-abc123xyz.jpg'), 'marca la foto como subida');

-- Intruso: sin acceso.
insert into auth.users (is_anonymous) values (true) returning id as intruso \gset
select pg_temp.como_chofer(:'intruso');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.avisar_demora(%L, 'bloqueo')$$, :'a1')) like 'Sin acceso%', 'otro teléfono no puede avisar');
select pg_temp.verificar(pg_temp.error_de('select public.fotos_demora_vencidas(10)') is not null, 'el chofer no ve la lista de fotos vencidas');
reset role;

-- Plazo de conservación: una foto de hace 13 meses vence; la de hoy no.
update public.eventos set ocurrido_en = now() - interval '13 months' where foto_ruta = :'m1' || '/demora-abc123xyz.jpg';
select pg_temp.verificar((select count(*) = 1 from public.fotos_demora_vencidas(50) where ruta = :'m1' || '/demora-abc123xyz.jpg'), 'la foto de 13 meses aparece como vencida');
select evento_id as ev from public.fotos_demora_vencidas(50) where ruta = :'m1' || '/demora-abc123xyz.jpg' \gset
select pg_temp.verificar(public.marcar_fotos_demora_borradas(array[:'ev'::uuid]) = 1, 'marca la foto como borrada');
select pg_temp.verificar((select count(*) = 0 from public.fotos_demora_vencidas(50) where ruta = :'m1' || '/demora-abc123xyz.jpg'), 'ya no aparece como vencida');

-- Viaje entregado: ya no se avisan demoras.
update public.asignaciones set etapa = 'entregado' where id = :'a1';
select pg_temp.como_chofer(:'chofer');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.avisar_demora(%L, 'bloqueo')$$, :'a1')) is not null, 'un viaje cerrado no acepta avisos');
reset role;

-- La alerta de «detención larga» del servidor espera mientras la pausa del aviso siga vigente.
create function pg_temp.pos(asig uuid, hace_min integer, lat double precision, lon double precision) returns void language sql as $$
  insert into public.posiciones (asignacion_id, capturado_en, punto, simulada)
  values (asig, now() - make_interval(mins => hace_min), extensions.st_setsrid(extensions.st_makepoint(lon, lat), 4326)::extensions.geography, false) $$;
create function pg_temp.largas(asig uuid) returns bigint language sql as $$
  select count(*) from public.eventos where asignacion_id = asig and detalle ->> 'motivo' = 'detencion_larga' $$;
select pg_temp.como(:'adm') \g /dev/null
insert into public.misiones (cliente_id, origen_id, destino_id, factura)
  values (:'cli', :'fab', :'dest', 'F-119-2') returning id as m2 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id)
  values (:'m2', :'t1', :'c1', :'v1') returning id as a2 \gset
select public.aplicar_etapa(:'a2', 'en_ruta', 'despacho', now() - interval '10 hours') \g /dev/null
select pg_temp.pos(:'a2', 400, -18.9, -64.7);
select pg_temp.pos(:'a2', 300, -18.597, -65.0565);
update public.asignaciones set demora_motivo = 'bloqueo', demora_desde = now() - interval '150 minutes', demora_hasta = now() + interval '30 minutes' where id = :'a2';
select pg_temp.pos(:'a2', 100, -18.5971, -65.0564);
select pg_temp.verificar(pg_temp.largas(:'a2') = 0, 'con la pausa vigente, 3 h 20 min parado no genera la alerta del servidor');
update public.asignaciones set demora_hasta = now() - interval '20 minutes' where id = :'a2';
select pg_temp.pos(:'a2', 5, -18.597, -65.0565);
select pg_temp.verificar(pg_temp.largas(:'a2') = 1, 'al vencer la pausa, la alerta del servidor vuelve');

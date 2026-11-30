-- App de choferes A0: política de rastreo v2 (borrador, publicación, protección,
-- resumen en el viaje, nueva aceptación y conservación de fotos de la entrega).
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

insert into auth.users (email) values ('adm117@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('log117@reynales.test') returning id as log \gset
insert into auth.users (is_anonymous) values (true) returning id as chofer \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';

insert into public.clientes (razon_social, pais) values ('Cliente 117', 'PE') returning id as cli \gset
select id as dest from public.ubicaciones where nombre = 'Puno' \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
insert into public.transportistas (razon_social) values ('Trans 117') returning id as t1 \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer 117') returning id as c1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1170ABC') returning id as v1 \gset
insert into public.misiones (cliente_id, origen_id, destino_id, factura)
  values (:'cli', :'fab', :'dest', 'F-117') returning id as m1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id)
  values (:'m1', :'t1', :'c1', :'v1') returning id as a1 \gset

-- Estado inicial: v1 vigente y publicada; v2 guardada como borrador.
select pg_temp.verificar((select publicada_en is not null from public.politicas_rastreo where version = '2026-11-v1'), 'la v1 queda marcada como publicada');
select pg_temp.verificar((select not vigente and publicada_en is null and cardinality(resumen) = 4 from public.politicas_rastreo where version = '2026-12-v2'), 'la v2 existe como borrador con su resumen');

-- El chofer acepta la v1.
select pg_temp.como(:'adm');
set role authenticated;
select codigo as codigo from public.crear_invitacion(:'a1') \gset
reset role;
select pg_temp.como_chofer(:'chofer');
set role authenticated;
select public.activar_invitacion(:'codigo', 'android-117') \g /dev/null
select public.aceptar_politica(:'a1', '2026-11-v1') \g /dev/null
select public.mi_viaje() as viaje \gset
select pg_temp.verificar(not (:'viaje'::jsonb ->> 'requiere_consentimiento')::boolean, 'con la v1 aceptada no se pide aceptación');
select pg_temp.verificar((:'viaje'::jsonb -> 'politica' ->> 'version') = '2026-11-v1' and (:'viaje'::jsonb -> 'politica' -> 'resumen') = 'null'::jsonb,
  'el viaje trae la política vigente (la v1 no tiene resumen: la app usa el suyo)');
select pg_temp.verificar(pg_temp.error_de($$select public.publicar_politica('2026-12-v2')$$) like 'Solo el administrador%', 'el chofer no publica');
reset role;

-- Permisos del panel.
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_politica_borrador('2026-12-v2', repeat('x', 300), array['a'])$$) like 'Solo el administrador%', 'logística no cambia la política');
select pg_temp.verificar(pg_temp.error_de($$select public.publicar_politica('2026-12-v2')$$) like 'Solo el administrador%', 'logística no publica');
select pg_temp.verificar((select count(*) from public.politicas_panel()) = 2, 'logística ve las versiones');
reset role;

-- Administrador: validaciones, corrección del borrador, publicación.
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_politica_borrador('v 2', repeat('x', 300), array['a'])$$) like 'La versión debe%', 'valida el nombre de la versión');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_politica_borrador('2026-12-v2', 'corto', array['a'])$$) like 'El texto de la política%', 'valida el largo del texto');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_politica_borrador('2026-12-v2', repeat('x', 300), array[]::text[])$$) like 'El resumen debe%', 'exige resumen');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_politica_borrador('2026-11-v1', repeat('x', 300), array['a'])$$) like '%ya está publicada%', 'no cambia una versión publicada');
select pg_temp.verificar(pg_temp.error_de($$update public.politicas_rastreo set texto = 'otro' where version = '2026-11-v1'$$) like 'Una política publicada no se cambia%', 'tampoco directo en la tabla');
select pg_temp.verificar(pg_temp.error_de($$delete from public.politicas_rastreo where version = '2026-11-v1'$$) like 'Una política publicada no se borra%', 'ni se borra');
select public.guardar_politica_borrador('2026-12-v2', (select texto from public.politicas_rastreo where version = '2026-12-v2') || E'\n\nCorregido por el abogado.',
  array['  Frase uno.  ', '', 'Frase dos.']) \g /dev/null
select pg_temp.verificar((select resumen = array['Frase uno.', 'Frase dos.'] and texto like '%Corregido por el abogado.' from public.politicas_rastreo where version = '2026-12-v2'),
  'corrige el borrador (limpia frases vacías)');
select public.publicar_politica('2026-12-v2') as pub \gset
select pg_temp.verificar((:'pub'::jsonb ->> 'anterior') = '2026-11-v1', 'publica la v2 y retira la v1');
select pg_temp.verificar((select vigente and publicada_en is not null and publicada_por = :'adm'::uuid from public.politicas_rastreo where version = '2026-12-v2'), 'la v2 queda vigente con quién y cuándo');
select pg_temp.verificar((select count(*) from public.politicas_rastreo where vigente) = 1, 'una sola vigente');
select pg_temp.verificar(pg_temp.error_de($$select public.publicar_politica('2026-12-v2')$$) like '%ya fue publicada%', 'no se publica dos veces');
select pg_temp.verificar(pg_temp.error_de($$update public.politicas_rastreo set resumen = array['x'] where version = '2026-12-v2'$$) like 'Una política publicada no se cambia%', 'la v2 publicada ya no se cambia');
reset role;

-- El chofer debe aceptar la v2; el viaje trae el resumen.
select pg_temp.como_chofer(:'chofer');
set role authenticated;
select public.mi_viaje() as viaje \gset
select pg_temp.verificar((:'viaje'::jsonb ->> 'requiere_consentimiento')::boolean, 'tras publicar, se pide aceptar de nuevo');
select pg_temp.verificar((:'viaje'::jsonb -> 'politica' -> 'resumen') = '["Frase uno.", "Frase dos."]'::jsonb, 'el viaje trae el resumen de la v2');
select public.aceptar_politica(:'a1', '2026-12-v2') \g /dev/null
select public.mi_viaje() as viaje \gset
select pg_temp.verificar(not (:'viaje'::jsonb ->> 'requiere_consentimiento')::boolean, 'aceptada la v2, sigue el viaje');
reset role;
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar((select aceptaciones = 1 from public.politicas_panel() where version = '2026-12-v2'), 'el panel cuenta la aceptación');
reset role;

-- Conservación de fotos: solo lo subido y con más de 12 meses; solo el servicio.
insert into public.pruebas_entrega (asignacion_id, recibido_por, kg_recibidos, foto_guia, fotos_subidas, origen, registrada_en)
  values (:'a1', 'Juan', 29000, :'m1' || '/entrega-g.jpg', array[:'m1' || '/entrega-g.jpg'], 'logistica', now() - interval '13 months')
  returning id as p1 \gset
select pg_temp.verificar((select count(*) from public.fotos_entrega_vencidas()) = 1, 'detecta la foto vencida');
update public.configuracion set valor = '24'::jsonb where clave = 'retencion_fotos_meses';
select pg_temp.verificar((select count(*) from public.fotos_entrega_vencidas()) = 0, 'el plazo se configura');
update public.configuracion set valor = '12'::jsonb where clave = 'retencion_fotos_meses';
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de($$select * from public.fotos_entrega_vencidas()$$) is not null, 'el personal no ejecuta la limpieza');
reset role;
select pg_temp.verificar(public.marcar_fotos_borradas(array[:'p1'::uuid]) = 1, 'marca las fotos borradas');
select pg_temp.verificar((select count(*) from public.fotos_entrega_vencidas()) = 0, 'no se vuelven a pedir');

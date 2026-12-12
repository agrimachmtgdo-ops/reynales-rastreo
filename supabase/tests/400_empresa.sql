-- Fase 0 · Parte B · Datos de la empresa: una sola fila con lo que ya había, lectura con sesión, función pública
-- mínima, escritura solo del administrador con mensajes en español, logo en «empresa» y funciones sin el nombre escrito.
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

insert into auth.users (email) values ('adm400@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('com400@reynales.test') returning id as com \gset
insert into auth.users (email, is_anonymous) values (null, true) returning id as chofer \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
select coalesce(nullif(btrim(valor ->> 'nit'), ''), '') as nit_inicial from public.configuracion where clave = 'exportador' \gset

-- 1 · La fila inicial sale de lo que ya existía (datos del exportador, logo del sitio, colores de la marca).
select pg_temp.verificar((select count(*) from public.empresa) = 1, 'hay una sola fila de empresa');
select pg_temp.verificar((select razon_social from public.empresa)
                         = (select valor ->> 'razon_social' from public.configuracion where clave = 'exportador'),
  'la razón social es la del exportador de Configuración comercial');
select pg_temp.verificar((select nombre_corto from public.empresa) = 'Industrias Reynales', 'el nombre corto es el que muestran hoy las pantallas');
select pg_temp.verificar((select logo_url = '/logo.png' and tipo = 'planta' and color_primario = '#5A371B' and color_secundario = '#00963F'
                            from public.empresa), 'logo del sitio, tipo planta y colores de la marca');
select pg_temp.verificar((select nit is not distinct from nullif(c.valor ->> 'nit', '') and sitio_web is null
                            from public.empresa, public.configuracion c where c.clave = 'exportador'),
  'lo que no existía queda vacío (no se inventa)');
select pg_temp.verificar(pg_temp.error_de($$insert into public.empresa (unica, razon_social, nombre_corto) values (false, 'Otra', 'Otra')$$) is not null,
  'no se puede agregar una segunda fila');
select pg_temp.verificar(pg_temp.error_de($$insert into public.empresa (razon_social, nombre_corto) values ('Otra', 'Otra')$$) is not null,
  'tampoco con la clave por defecto');
select pg_temp.verificar((select relrowsecurity from pg_class where oid = 'public.empresa'::regclass), 'la tabla tiene seguridad por filas');

-- 2 · Sin sesión: no lee la tabla; la función pública da solo nombre corto, razón social y logo.
set role anon;
select pg_temp.verificar(pg_temp.error_de('select * from public.empresa') is not null, 'sin sesión no se lee la tabla');
select pg_temp.verificar((select array_agg(k order by k) from jsonb_object_keys(public.empresa_publica()) k)
                         = array['logo_url', 'nombre_corto', 'razon_social'], 'la función pública devuelve solo 3 datos');
select pg_temp.verificar(public.empresa_publica() ->> 'nombre_corto' = 'Industrias Reynales', 'la función pública da el nombre corto');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_empresa('{"nombre_corto": "X"}')$$) is not null, 'sin sesión no se guarda');
reset role;
select pg_temp.verificar(not has_function_privilege('anon', 'public.guardar_empresa(jsonb)', 'execute'), 'anon no ejecuta guardar_empresa');
select pg_temp.verificar(not has_function_privilege('anon', 'public.empresa_nombre()', 'execute')
                         and not has_function_privilege('anon', 'public.empresa_razon_social()', 'execute'), 'anon no ejecuta las internas');
select pg_temp.verificar(has_function_privilege('anon', 'public.empresa_publica()', 'execute'), 'anon sí ejecuta empresa_publica');
select pg_temp.verificar(not has_table_privilege('authenticated', 'public.empresa', 'insert')
                         and not has_table_privilege('authenticated', 'public.empresa', 'update')
                         and not has_table_privilege('authenticated', 'public.empresa', 'delete'), 'nadie escribe directo en la tabla');
select pg_temp.verificar((select bool_and(p.proconfig is not null and exists (select 1 from unnest(p.proconfig) c where c like 'search_path=%'))
                            from pg_proc p where p.oid in ('public.empresa_publica()'::regprocedure, 'public.empresa_nombre()'::regprocedure,
                                                           'public.empresa_razon_social()'::regprocedure, 'public.guardar_empresa(jsonb)'::regprocedure)),
  'las funciones nuevas fijan search_path');

-- 3 · Con sesión (personal o chofer) se lee; quien no es administrador no guarda.
select pg_temp.como(:'com');
set role authenticated;
select pg_temp.verificar((select nombre_corto from public.empresa) = 'Industrias Reynales', 'el personal lee los datos');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_empresa('{"nombre_corto": "Otra"}')$$)
                         = 'Solo el administrador cambia los datos de la empresa.', 'el comercial no guarda');
select pg_temp.verificar(pg_temp.error_de($$update public.empresa set nombre_corto = 'Otra'$$) is not null, 'ni escribe directo');
reset role;
select pg_temp.como(:'chofer');
set role authenticated;
select pg_temp.verificar((select nombre_corto from public.empresa) = 'Industrias Reynales', 'el chofer (sesión anónima) lee el nombre');
reset role;

-- 4 · El administrador: validación con mensajes en español.
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_empresa('{"razon_social": "AB"}')$$) = 'Anote la razón social (de 3 a 150 letras).', 'razón social corta');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_empresa('{"nombre_corto": " "}')$$) like 'Anote el nombre corto%', 'nombre corto vacío');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_empresa('{"nit": "12AB"}')$$) = 'El NIT lleva solo números (de 5 a 15).', 'NIT con letras');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_empresa('{"correo": "ventas@"}')$$) = 'El correo no es válido.', 'correo inválido');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_empresa('{"telefono": "llamar"}')$$) like 'El teléfono lleva solo números%', 'teléfono inválido');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_empresa('{"sitio_web": "www.x.com"}')$$) like 'El sitio web empieza con https://%', 'sitio sin https');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_empresa('{"logo_url": "javascript:alert(1)"}')$$) like 'El logo debe ser%', 'logo con dirección peligrosa');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_empresa('{"logo_url": "http://otro.com/l.png"}')$$) like 'El logo debe ser%', 'logo sin https');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_empresa('{"logo_url": "//otro.com/l.png"}')$$) like 'El logo debe ser%', 'logo de otro sitio sin protocolo');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_empresa('{"tipo": "fabrica"}')$$) = 'El tipo es «planta» o «comercial».', 'tipo inválido');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_empresa('{"color_primario": "rojo"}')$$) like 'Los colores van como #RRGGBB%', 'color inválido');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_empresa('[1]')$$) = 'No llegaron los datos de la empresa.', 'datos que no son objeto');
select pg_temp.verificar((select nombre_corto = 'Industrias Reynales' and coalesce(nit, '') = :'nit_inicial' from public.empresa),
  'un error no cambia nada');

-- 5 · Guarda solo lo que manda; el aviso de WhatsApp fuera de horario toma el nombre nuevo.
select (public.guardar_empresa('{"razon_social": " Planta Monteagudo S.R.L. ", "nombre_corto": "Planta Monteagudo", "nit": "1234 5678",
                                 "correo": "Ventas@Planta.BO", "sitio_web": "https://planta.bo", "tipo": "comercial",
                                 "logo_url": "https://ejemplo.supabase.co/storage/v1/object/public/empresa/logo-1.png",
                                 "color_secundario": ""}') ->> 'nombre_corto') as guardado \gset
select pg_temp.verificar(:'guardado' = 'Planta Monteagudo', 'devuelve los datos guardados');
select pg_temp.verificar((select razon_social = 'Planta Monteagudo S.R.L.' and nit = '12345678' and correo = 'ventas@planta.bo'
                                 and tipo = 'comercial' and color_secundario is null and color_primario = '#5A371B'
                                 and logo_url like 'https://%' and actualizado_por = :'adm'::uuid from public.empresa),
  'limpia espacios, guarda NIT sin espacios, correo en minúsculas y deja igual lo que no mandó');
reset role;
select pg_temp.verificar(public.wa_fuera_horario_texto(null) like 'Gracias por escribir a Planta Monteagudo. %', 'el aviso fuera de horario usa el nombre nuevo');
select pg_temp.verificar((select valor #>> '{}' from public.configuracion where clave = 'whatsapp_fuera_horario') like 'Gracias por escribir a Planta Monteagudo. %',
  'y el texto guardado para el envío automático se actualizó');
set role anon;
select pg_temp.verificar(public.empresa_publica() ->> 'razon_social' = 'Planta Monteagudo S.R.L.', 'la función pública ve el cambio');
reset role;

-- 6 · Logo: solo el administrador sube al almacenamiento «empresa», con nombre logo-….
select pg_temp.verificar((select public from storage.buckets where id = 'empresa'), 'el almacenamiento del logo es público');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de($$insert into storage.objects (bucket_id, name) values ('empresa', 'logo-400.png')$$) is null, 'el administrador sube el logo');
select pg_temp.verificar(pg_temp.error_de($$insert into storage.objects (bucket_id, name) values ('empresa', 'otra/cosa.pdf')$$) is not null, 'solo archivos logo-….png o .jpg');
reset role;
select pg_temp.como(:'com');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de($$insert into storage.objects (bucket_id, name) values ('empresa', 'logo-401.png')$$) is not null, 'el comercial no sube logos');
reset role;

-- 7 · Ninguna función de la base tiene el nombre escrito.
select pg_temp.verificar(not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                                      where n.nspname = 'public' and p.prosrc like '%Industrias Reynales%'),
  'ninguna función de public tiene «Industrias Reynales» escrito');

-- Deja los datos como estaban para la ida y vuelta de la reversión.
delete from storage.objects where bucket_id = 'empresa';
update public.empresa set razon_social = (select coalesce(nullif(btrim(valor ->> 'razon_social'), ''), 'Industrias Reynales') from public.configuracion where clave = 'exportador'),
                          nombre_corto = 'Industrias Reynales', nit = (select nullif(btrim(valor ->> 'nit'), '') from public.configuracion where clave = 'exportador'),
                          correo = (select nullif(btrim(valor ->> 'correo'), '') from public.configuracion where clave = 'exportador'),
                          sitio_web = null, tipo = 'planta', logo_url = '/logo.png', color_secundario = '#00963F';
select public.wa_fuera_horario_sincronizar() \g /dev/null

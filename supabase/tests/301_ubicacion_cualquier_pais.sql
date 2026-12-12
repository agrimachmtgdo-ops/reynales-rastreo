-- Ubicaciones de cualquier país: Buenaventura (Colombia) se guarda y toma la hora de Bogotá.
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

begin;
select pg_temp.verificar(pg_temp.error_de($q$insert into public.ubicaciones (nombre, ciudad, pais, tipo, lat, lon, radio_m)
  values ('Buenaventura 301', 'Buenaventura', 'CO', 'destino', 3.8801, -77.0312, 2000)$q$) is null,
  'un destino en Colombia se guarda');
select pg_temp.verificar(pg_temp.error_de($q$insert into public.ubicaciones (nombre, ciudad, pais, tipo, lat, lon, radio_m)
  values ('X 301', 'X', 'co', 'destino', 3.88, -77.03, 2000)$q$) is not null,
  'el código en minúsculas se rechaza');
select pg_temp.verificar(public.zona_de_pais('CO') = 'America/Bogota', 'Colombia toma la hora de Bogotá');
select pg_temp.verificar(public.zona_de_pais('PE') = 'America/Lima' and public.zona_de_pais('CL') = 'America/Santiago'
                         and public.zona_de_pais('BO') = 'America/La_Paz' and public.zona_de_pais('ZZ') = 'America/La_Paz',
                         'Perú, Chile, Bolivia y un país sin hora conocida no cambian');
select pg_temp.verificar(position('zona_de_pais(m.destino_pais)' in pg_get_functiondef('public.seguimiento_publico(text)'::regprocedure)) > 0,
                         'el seguimiento del cliente usa la hora del país del destino');
select pg_temp.verificar(exists (select 1 from pg_timezone_names where name = public.zona_de_pais(c))
                         , 'zona válida: ' || c)
  from unnest(array['PE','CL','CO','EC','AR','BR','PY','UY','VE','MX','PA','BO']) c;
rollback;

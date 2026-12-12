-- Fase 0 · parte C · supabase/nueva-base/preparar.sql se niega a correr en una base con datos de trabajo (la base de
-- pruebas de siempre, que tiene misiones, pedidos, cotizaciones…) y no cambia nada. Lo corre run-local.sh desde
-- supabase/ (el archivo se lee con psql y se ejecuta dentro de una función para ver el error).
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
  return sqlstate || ' ' || sqlerrm;
end $$;
\set preparar `cat nueva-base/preparar.sql`

create temp table antes as
  select (select count(*) from public.configuracion_modulos where activo) as modulos,
         (select count(*) from public.productos where activo) as productos,
         (select count(*) from public.lineas_planta where activo) as lineas,
         (select count(*) from public.configuracion) as configuracion;

select pg_temp.error_de(:'preparar') as error \gset
select pg_temp.verificar(:'error' like 'P0001 Esta base ya tiene datos de trabajo (public.%): preparar.sql es solo para una base recién creada. No se cambió nada.',
  'preparar.sql se niega en una base con datos de trabajo, con un mensaje claro');
select pg_temp.verificar((select modulos = (select count(*) from public.configuracion_modulos where activo)
                            and productos = (select count(*) from public.productos where activo)
                            and lineas = (select count(*) from public.lineas_planta where activo)
                            and configuracion = (select count(*) from public.configuracion) from antes)
  and not exists (select 1 from public.configuracion where clave = 'nueva_base_preparada'),
  'y no cambió nada (módulos, productos, líneas, configuración)');

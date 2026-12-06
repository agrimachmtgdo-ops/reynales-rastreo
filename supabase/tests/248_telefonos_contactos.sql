-- Corrección única de teléfonos de contactos (después de 247, que deja tres números sin código).
\set QUIET on
\pset tuples_only on
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
select pg_temp.verificar((select telefono from public.clientes_contactos where nombre = 'Sin código 247') = '59176000250', '8 dígitos: corregido con +591');
select pg_temp.verificar((select telefono from public.clientes_contactos where nombre = 'Perú 247') = '955000247', 'Perú sin código: no se toca');
select pg_temp.verificar((select telefono from public.clientes_contactos where nombre = 'Raro 247') = '55000247', '8 dígitos que no son de Bolivia: no se toca');
select pg_temp.verificar((select count(*) = 2 from public.contactos_telefono_correccion where estado = 'dudoso' and nombre in ('Perú 247', 'Raro 247')), 'los dos quedan como dudosos');
select pg_temp.verificar(exists (select 1 from public.contactos_telefono_correccion where estado = 'corregido' and nombre = 'Sin código 247' and antes = '76000250'),
                         'el corregido queda en el reporte con el valor anterior');

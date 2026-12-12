-- Compradores: aceite de maní y oportunidades solo en productos que vendemos (Ronald, 2026-12-10).
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
create function pg_temp.compra(p_sub text, p_numero text, p_fecha date, p_ruc text, p_nombre text, p_t numeric, p_fob_t numeric)
returns void language sql as $$
  select public.mercado_guardar_importaciones('ma282.zip', jsonb_build_array(jsonb_build_object(
    'aduana', '262', 'anio', '27', 'numero', p_numero, 'serie', 1, 'fecha_numeracion', p_fecha,
    'importador_ruc', p_ruc, 'importador', p_nombre, 'pais_origen', 'BO', 'subpartida', p_sub,
    'fob_usd', p_t * p_fob_t, 'peso_neto_kg', p_t * 1000)));
$$;
grant execute on function pg_temp.verificar(boolean, text) to service_role;
grant execute on function pg_temp.compra(text, text, date, text, text, numeric, numeric) to service_role;

-- 1. Productos.
select pg_temp.verificar((select count(*) from public.mercado_subpartidas where subpartida in ('1508100000', '1508900000') and activa) = 2,
  'aceite de maní crudo y refinado vigilados');
select pg_temp.verificar((select array_agg(subpartida order by subpartida) from public.mercado_subpartidas where vendemos)
                         = array['1201900000', '1202420000', '1208100000', '1508100000', '1508900000', '2304000000'],
  'vendemos: grano, maní, harina, aceites de maní y torta');
select pg_temp.verificar(not (select vendemos from public.mercado_subpartidas where subpartida = '1507100000'),
  'el aceite de soya queda solo como información de mercado');
select pg_temp.verificar((select mercado_parametros() -> 'subpartidas') ? '1508900000', 'la lectura de la SUNAT trae el aceite de maní');
select pg_temp.verificar(public.mercado_precio_valido('1508100000', 1800) and not public.mercado_precio_valido('1508100000', 300),
  'rango de precio del aceite de maní');

-- 2. Oportunidad abierta de un producto que no vendemos: quedó cerrada al aplicar (la siembra run-local.sh).
select pg_temp.verificar((select estado = 'vencida' and datos ->> 'cerrada' = 'no_vendemos'
                            from public.mercado_oportunidades where ruc = '20888888282'),
  'la oportunidad abierta de ajonjolí se cerró con la marca no_vendemos');

-- 3. Detección solo en lo que vendemos: el mismo comprador crece en harina, ajonjolí y aceite de maní.
delete from public.mercado_oportunidades;
delete from public.mercado_items;
delete from public.mercado_importaciones;
set role service_role;
select pg_temp.compra('1208100000', '282001', '2027-01-05', '20222222282', 'CRECE SAC', 100, 500);
select pg_temp.compra('1208100000', '282002', '2027-02-15', '20222222282', 'CRECE SAC', 400, 500);
select pg_temp.compra('1207409000', '282003', '2027-01-15', '20222222282', 'CRECE SAC', 100, 1500);
select pg_temp.compra('1207409000', '282004', '2027-02-15', '20222222282', 'CRECE SAC', 400, 1500);
select pg_temp.compra('1508100000', '282005', '2027-01-15', '20222222282', 'CRECE SAC', 100, 1800);
select pg_temp.compra('1508100000', '282006', '2027-02-15', '20222222282', 'CRECE SAC', 400, 1800);
-- Nuevo en harina dentro de los últimos 14 días.
select pg_temp.compra('1208100000', '282007', '2027-02-20', '20333333282', 'NUEVO SRL', 30, 500);
select public.mercado_detectar_oportunidades() as n \gset
reset role;
select pg_temp.verificar(exists (select 1 from public.mercado_oportunidades where tipo = 'crece' and subpartida = '1208100000'),
  'harina: crece');
select pg_temp.verificar(exists (select 1 from public.mercado_oportunidades where tipo = 'crece' and subpartida = '1508100000'),
  'aceite crudo de maní: crece');
select pg_temp.verificar(not exists (select 1 from public.mercado_oportunidades where subpartida = '1207409000'),
  'ajonjolí (no lo vendemos): sin oportunidad');
select pg_temp.verificar(exists (select 1 from public.mercado_oportunidades where tipo = 'nuevo' and ruc = '20333333282'
                                   and detalle like 'Primera compra en nuestros datos el 20/02: 30 t.%'),
  'nuevo: «primera compra en nuestros datos»');

-- 4. Permisos sin cambio.
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.mercado_detectar_oportunidades()', 'execute')
                         and not has_function_privilege('anon', 'public.mercado_detectar_oportunidades()', 'execute'),
  'solo el servidor corre la detección');

delete from public.mercado_oportunidades;
delete from public.mercado_items;
delete from public.mercado_importaciones;

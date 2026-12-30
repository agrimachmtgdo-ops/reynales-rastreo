-- Ventas locales y libro de ventas: el panel lee estas listas en páginas de 1.000 (max_rows). Con 1.001 filas y muchas de la
-- misma fecha, las páginas unidas deben dar cada fila una vez y el mismo total. Todo dentro de una transacción que se deshace.
\set QUIET on
\pset tuples_only on
\pset format unaligned
begin;
create function pg_temp.verificar(cond boolean, msg text) returns void language plpgsql as $$
begin
  if cond is not true then raise exception 'FALLÓ: %', msg; end if;
  raise notice 'ok - %', msg;
end $$;
-- Lee como el panel: páginas de 1.000 con ese orden. Devuelve filas, filas distintas y la suma de una columna.
create function pg_temp.por_paginas(p_de text, p_orden text, p_suma text) returns jsonb language plpgsql as $$
declare v_filas bigint := 0; v_pag bigint; v_claves text[] := '{}'; v_suma numeric := 0; k text[]; s numeric;
begin
  for i in 0..20 loop
    execute format('select count(*), coalesce(array_agg(id::text), ''{}''), coalesce(sum(%s), 0) from (select * from %s order by %s limit 1000 offset %s) x', p_suma, p_de, p_orden, i * 1000) into v_pag, k, s;
    v_filas := v_filas + v_pag; v_claves := v_claves || k; v_suma := v_suma + s;
    exit when v_pag < 1000;
  end loop;
  return jsonb_build_object('filas', v_filas, 'distintas', (select count(distinct c) from unnest(v_claves) c), 'suma', v_suma::int);
end $$;
select public.erp__hoy() as hoy \gset
insert into auth.users (email) values ('adm648@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
insert into public.clientes (razon_social, pais, nit_ruc) values ('Cliente 648', 'BO', '6480001') returning id as cli, tercero_id as ter \gset
select id as yac from public.unidades_negocio where nombre = 'Yacuiba' \gset
select id as mon from public.unidades_negocio where nombre = 'Monteagudo' \gset

-- 1. Notas de venta local: 1.001 en dos plantas, con números repetidos entre ellas y solo tres fechas.
insert into public.vl_notas (unidad_id, numero, codigo, fecha, tercero_id, modalidad, forma_pago, total_lista, total, estado)
select case when g % 2 = 0 then :'yac'::uuid else :'mon'::uuid end, 648000 + g / 2, 'NV-648-' || case when g % 2 = 0 then 'Y' else 'M' end || lpad((g / 2)::text, 6, '0'),
       :'hoy'::date - g % 3, :'ter', 'retiro', 'contado', 100, 100, 'por_cobrar'
  from generate_series(1, 1001) g;
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, true) as x \gset
set local role authenticated;
select pg_temp.por_paginas($$(select * from public.vl_notas_lista(null, null, null, null) where codigo like 'NV-648-%') q$$, 'fecha desc, codigo desc', 'total') as n \gset
select pg_temp.verificar(:'n'::jsonb = '{"filas": 1001, "distintas": 1001, "suma": 100100}', 'ventas locales: 1.001 notas, cada una una vez, Bs 100.100');
select pg_temp.verificar((select count(*) = 1000 and sum(total) = 100000 from (select * from public.vl_notas_lista(null, null, null, null) where codigo like 'NV-648-%' limit 1000) x),
  'una sola consulta de 1.000 filas dejaba fuera una nota y Bs 100');
reset role;

-- 2. Libro de ventas: 1.001 documentos del mismo día.
set local session_replication_role = replica;
insert into public.ventas_documentos (tipo, numero, fecha, cliente_id, moneda, monto, estado)
select 'factura', '648-' || lpad(g::text, 5, '0'), :'hoy', :'cli', 'BOB', 10, 'vigente' from generate_series(1, 1001) g;
set local session_replication_role = origin;
set local role authenticated;
select pg_temp.por_paginas(format($$(select * from public.libro_ventas(%L, %L) where cliente_id = %L) q$$, :'hoy', :'hoy', :'cli'), 'fecha, tipo, numero, id', 'monto') as l \gset
select pg_temp.verificar(:'l'::jsonb = '{"filas": 1001, "distintas": 1001, "suma": 10010}', 'libro de ventas: 1.001 documentos, cada uno una vez, Bs 10.010');
reset role;
rollback;

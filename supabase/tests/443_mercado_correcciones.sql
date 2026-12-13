-- Etapa 1 · correcciones del panel Mercado (20271207000100): marcas con el peso de la serie, comprador en todas
-- las aduanas y FOB atípico a más de 30 % de la mediana.
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
create function pg_temp.como(usuario uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', usuario, 'role', 'authenticated')::text, false)
$$;
create function pg_temp.serie(p_aduana text, p_numero text, p_fecha date, p_ruc text, p_nombre text, p_t numeric,
                              p_fob_t numeric, p_marca text, p_inc text default 'FCA', p_lugar text default 'SANTA CRUZ',
                              p_cantidad numeric default null)
returns void language sql as $$
  select public.mercado_guardar_importaciones('ma443.zip', jsonb_build_array(jsonb_build_object(
    'aduana', p_aduana, 'anio', '26', 'numero', p_numero, 'serie', 1, 'fecha_numeracion', p_fecha,
    'importador_ruc', p_ruc, 'importador', p_nombre, 'pais_origen', 'BO', 'subpartida', '1208100000',
    'fob_usd', p_t * p_fob_t, 'flete_usd', p_t * 5, 'seguro_usd', p_t * 2, 'peso_neto_kg', p_t * 1000)));
  select public.mercado_guardar_items('mb443.zip', jsonb_build_array(jsonb_build_object(
    'aduana', p_aduana, 'anio', '26', 'numero', p_numero, 'sec_proveedor', 1, 'sec_factura', 1, 'item', '1',
    'fecha_numeracion', p_fecha, 'subpartida', '1208100000', 'marca', p_marca, 'pais_origen', 'BO',
    'cantidad', coalesce(p_cantidad, p_t), 'unidad', 'TM', 'fob_item_usd', p_t * p_fob_t, 'incoterm', p_inc, 'lugar_entrega', p_lugar)));
$$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.como(uuid) to authenticated, anon, service_role;
grant execute on function pg_temp.serie(text, text, date, text, text, numeric, numeric, text, text, text, numeric) to service_role;

insert into auth.users (email) values ('adm443@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';

delete from public.mercado_items;
delete from public.mercado_importaciones;

-- Desaguadero (262): Molino compra a Gran Alimento (una serie a 903, atípica) y a la marca propia; Liz y otro a Caico;
-- Puratos 0,9 t con la cantidad del ítem mal (850 TM). Callao (118): Molino compra a Agrotram y otro importa 300 t.
-- Comparables de la ventana: 903, 506, 483, 495, 500, 520 → mediana 503; 903 se aleja +79 %.
set role service_role;
select pg_temp.serie('262', '443001', '2026-11-10', '20607784443', 'MOLINO NORTE TRADING S.A.C.', 145, 903, 'GRAN ALIMENTO');
select pg_temp.serie('262', '443002', '2026-11-12', '20607784443', 'MOLINO NORTE TRADING S.A.C.', 29, 506, 'GRAN ALIMENTO');
select pg_temp.serie('262', '443003', '2026-11-20', '20607784443', 'MOLINO NORTE TRADING S.A.C.', 29, 483, 'REYNALES', 'CPT', 'DESAGUADERO');
select pg_temp.serie('262', '443004', '2026-11-25', '20999999443', 'ALIMENTOS LIZ E.I.R.L.', 30, 495, 'CAICO');
select pg_temp.serie('262', '443005', '2026-12-01', '20777777443', 'OTRO IMPORTADOR S.A.C.', 30, 500, 'CAICO');
select pg_temp.serie('262', '443006', '2026-12-05', '20100000443', 'PURATOS PERU S.A.', 0.9, 520, 'PURATOS', 'FCA', 'SANTA CRUZ', 850);
select pg_temp.serie('118', '443101', '2026-11-28', '20607784443', 'MOLINO NORTE TRADING S.A.C.', 20, 470, 'AGROTRAM');
select pg_temp.serie('118', '443102', '2026-12-02', '20666666443', 'CALLAO GRANOS S.A.C.', 300, 480, 'GRANOS');
reset role;

-- 1. Compradores: marcas con el peso de la serie; la suma de marcas = toneladas de cada importador.
select pg_temp.verificar((select toneladas = 0.9 and (marcas -> 0 ->> 'toneladas')::numeric = 0.9
                            from public.mercado_compradores_filas('1208100000', 'todas', '2026-10-05', '2026-12-05') where ruc = '20100000443'),
                         'Puratos: 0,9 t en toneladas y en su marca (no 850)');
select pg_temp.verificar(not exists (
                           select 1 from (values ('todas'), ('desaguadero'), ('otras')) a(x)
                           cross join lateral public.mercado_compradores_filas('1208100000', a.x, '2026-10-05', '2026-12-05') f
                            where abs(f.toneladas - (select coalesce(sum((m ->> 'toneladas')::numeric), 0) from jsonb_array_elements(f.marcas) m))
                                  > 0.05 * greatest(jsonb_array_length(f.marcas), 1)),
                         'la suma de toneladas de las marcas es igual a las toneladas de cada importador');
select pg_temp.verificar((select propia_t = 29 from public.mercado_compradores_filas('1208100000', 'todas', '2026-10-05', '2026-12-05')
                           where ruc = '20607784443'),
                         'la parte propia de Molino sale del peso de su serie (29 t)');

-- 2. Participación por mes: el FOB de Gran Alimento deja fuera la serie de 903.
select pg_temp.como(:'adm');
set role authenticated;
create temp table p_mes as select * from public.mercado_participacion('1208100000', '2026-10-05', '2026-12-05', 'mes');
create temp table p_comp as select * from public.mercado_participacion('1208100000', '2026-10-05', '2026-12-05', 'comprador');
reset role;
select pg_temp.verificar((select toneladas = 174 and fob_t = 506 from p_mes where grupo = '2026-11' and exportador = 'Gran Alimento'),
                         'participación: Gran Alimento 174 t con FOB 506 (la serie de 903 cuenta en toneladas, no en el FOB)');
select pg_temp.verificar((select fob_t = 506 from p_comp where grupo = '20607784443' and exportador = 'Gran Alimento'),
                         'participación por comprador: Gran Alimento para Molino a 506');

-- 3. Panel de la conversación.
insert into public.clientes (razon_social, pais, nit_ruc) values ('Molino Norte 443', 'PE', '20607784443') returning id as cli \gset
insert into public.wa_conversaciones (telefono, nombre_perfil, cliente_id, ultimo_entrante_en)
values ('51900443001', 'Cecilia', :'cli', now() - interval '1 hour') returning id as c_cli \gset
insert into public.wa_analisis (conversacion_id, desde_momento, hasta_momento, estado, intencion, pais, datos, analizado_en)
values (:'c_cli', now() - interval '2 hours', now() - interval '1 hour', 'hecho', 'cotizar', 'Perú',
        jsonb_build_object('producto', 'harina integral de soya'), now() - interval '1 hour');
select pg_temp.como(:'adm');
set role authenticated;
select public.mercado_contexto_conversacion(:'c_cli') as k \gset
reset role;

select pg_temp.verificar((:'k'::jsonb -> 'comprador' ->> 'toneladas')::numeric = 223
                         and :'k'::jsonb -> 'comprador' ->> 'ultima_compra' = '2026-11-28'
                         and :'k'::jsonb -> 'comprador' -> 'aduanas' @> '["118", "262"]'::jsonb,
                         'comprador: toneladas y última compra en todas las aduanas (Desaguadero y Callao)');
select pg_temp.verificar(exists (select 1 from jsonb_array_elements(:'k'::jsonb -> 'comprador' -> 'exportadores') e
                                  where e ->> 'exportador' = 'Agrotram' and (e ->> 'toneladas')::numeric = 20 and e -> 'fob_t' = 'null'::jsonb)
                         and exists (select 1 from jsonb_array_elements(:'k'::jsonb -> 'comprador' -> 'exportadores') e
                                      where e ->> 'exportador' = 'Gran Alimento' and (e ->> 'toneladas')::numeric = 174
                                        and (e ->> 'fob_t')::numeric = 506),
                         'comprador: la serie de Callao cuenta en toneladas sin FOB (*); Gran Alimento a 506, no 903');
select pg_temp.verificar((:'k'::jsonb -> 'comprador' ->> 'atipicas')::int = 1,
                         'comprador: avisa 1 declaración con FOB fuera de rango');
select pg_temp.verificar((:'k'::jsonb -> 'mercado' ->> 'toneladas')::numeric = 263.9
                         and (:'k'::jsonb -> 'mercado' ->> 'fob_maximo')::numeric = 520
                         and (:'k'::jsonb -> 'mercado' ->> 'fob_minimo')::numeric = 483
                         and (:'k'::jsonb -> 'mercado' ->> 'atipicas')::int = 1,
                         'mercado: sigue en frontera; el 903 queda fuera de promedio, mínimo y máximo');
select pg_temp.verificar((:'k'::jsonb -> 'mercado' ->> 'otras_aduanas_t')::numeric = 320
                         and (:'k'::jsonb -> 'mercado' ->> 'otras_aduanas_pct')::numeric > 20,
                         'mercado: informa las 320 t que entraron por otras aduanas (más del 20 %)');
select pg_temp.verificar(not exists (select 1 from regexp_matches(:'k'::text, '"[a-z_]*costo[a-z_]*"\s*:', 'gi')),
                         'el panel sigue sin campos de costo');

-- 4. No cambia los datos de la SUNAT.
select pg_temp.verificar((select fob_usd = 145 * 903 from public.mercado_importaciones where numero = '443001'),
                         'la serie de 903 sigue igual en la base');
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.mercado_series_aduanas(text,date,date,boolean)', 'execute')
                         and not has_function_privilege('anon', 'public.mercado_series_aduanas(text,date,date,boolean)', 'execute'),
                         'mercado_series_aduanas es interna (solo service_role)');

-- Limpieza.
delete from public.wa_conversaciones where telefono = '51900443001';
delete from public.clientes where id = :'cli';
delete from public.mercado_items where archivo = 'mb443.zip';
delete from public.mercado_importaciones where archivo = 'ma443.zip';

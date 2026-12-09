-- Comercial → Compradores del Perú (F1a): todas las aduanas, Mercado solo Desaguadero, lista, ficha y oportunidades.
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
-- Una serie y su ítem (como la función de lectura).
create function pg_temp.compra(p_aduana text, p_numero text, p_fecha date, p_ruc text, p_nombre text, p_t numeric,
                               p_fob_t numeric, p_marca text, p_inc text default 'FCA', p_lugar text default 'SANTA CRUZ')
returns void language sql as $$
  select public.mercado_guardar_importaciones('ma272.zip', jsonb_build_array(jsonb_build_object(
    'aduana', p_aduana, 'anio', '27', 'numero', p_numero, 'serie', 1, 'fecha_numeracion', p_fecha,
    'importador_ruc', p_ruc, 'importador', p_nombre, 'pais_origen', 'BO', 'subpartida', '1208100000',
    'fob_usd', p_t * p_fob_t, 'flete_usd', p_t * 5, 'seguro_usd', p_t * 2, 'peso_neto_kg', p_t * 1000)));
  select public.mercado_guardar_items('mb272.zip', jsonb_build_array(jsonb_build_object(
    'aduana', p_aduana, 'anio', '27', 'numero', p_numero, 'sec_proveedor', 1, 'sec_factura', 1, 'item', '1',
    'fecha_numeracion', p_fecha, 'subpartida', '1208100000', 'marca', p_marca, 'cantidad', p_t, 'unidad', 'TM',
    'fob_item_usd', p_t * p_fob_t, 'incoterm', p_inc, 'lugar_entrega', p_lugar)));
$$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text), pg_temp.como(uuid) to authenticated, anon, service_role;
grant execute on function pg_temp.compra(text, text, date, text, text, numeric, numeric, text, text, text) to service_role;

insert into auth.users (email) values ('adm272@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('com272@reynales.test') returning id as com \gset
insert into auth.users (email) values ('alm272@reynales.test') returning id as alm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
update public.usuarios set activo = true, perfiles = '{almacen}' where id = :'alm';

insert into public.configuracion (clave, valor) values ('mercado_marcas_propias', '["REYNALES"]')
on conflict (clave) do update set valor = excluded.valor;
insert into public.clientes (razon_social, pais, nit_ruc, comercial_id) values ('Molino A 272', 'PE', '20-111111111', :'com') returning id as cli \gset
insert into public.prospectos (empresa, nit, pais, comercial_id) values ('Estable D 272', '20444444444', 'Perú', :'com') returning id as pro_d \gset

-- 1. Se leen todas las aduanas y los archivos leídos antes del cambio se vuelven a leer.
insert into public.mercado_lecturas (leido_en, semana, archivo, tipo, ok) values
  (now() - interval '1 day', '01070227', 'ma01070227.zip', 'ma', true),
  (now() + interval '1 minute', '08140227', 'ma08140227.zip', 'ma', true);
set role service_role;
select public.mercado_parametros() as p \gset
reset role;
select pg_temp.verificar((:'p'::jsonb -> 'aduanas') = '["*"]'::jsonb, 'la lectura guarda todas las aduanas');
select pg_temp.verificar(not (:'p'::jsonb -> 'leidos') ? 'ma01070227.zip', 'un archivo leído antes del cambio se vuelve a leer');
select pg_temp.verificar((:'p'::jsonb -> 'leidos') ? 'ma08140227.zip', 'un archivo leído después del cambio no se repite');

-- Base de prueba: se parte sin datos de mercado de pruebas anteriores.
delete from public.mercado_items;
delete from public.mercado_importaciones;
-- Datos: A cliente que bajó (nuestra marca), B crece, C nuevo por el Callao, D estable (prospecto), E antiguo.
set role service_role;
select pg_temp.compra('262', '900001', '2026-11-20', '20555555555', 'ANTIGUO E SAC', 50, 480, 'CAICO');
select pg_temp.compra('262', '900002', '2027-01-10', '20111111111', 'MOLINO A SAC', 300, 505, 'REYNALES', 'CPT', 'DESAGUADERO');
select pg_temp.compra('262', '900003', '2027-02-20', '20111111111', 'MOLINO A SAC', 100, 505, 'REYNALES', 'CPT', 'DESAGUADERO');
select pg_temp.compra('262', '900004', '2027-01-15', '20222222222', 'CRECE B SAC', 100, 498, 'GRAN ALIMENTO');
select pg_temp.compra('262', '900005', '2027-02-15', '20222222222', 'CRECE B SAC', 400, 500, 'GRAN ALIMENTO');
select pg_temp.compra('262', '900006', '2027-01-12', '20444444444', 'ESTABLE D SRL', 100, 495, 'CAICO');
select pg_temp.compra('262', '900007', '2027-02-12', '20444444444', 'ESTABLE D SRL', 100, 495, 'CAICO');
select pg_temp.compra('118', '900008', '2027-02-27', '20333333333', 'NUEVO C SRL', 60, 900, 'SIN MARCA', 'CFR', 'CALLAO');
reset role;

-- 2. Precios → Mercado no cambia: solo Desaguadero.
set role authenticated;
select pg_temp.como(:'adm');
select public.mercado_resumen(8) as r \gset
reset role;
select pg_temp.verificar((:'r'::jsonb ->> 'hasta') = '2027-02-20', 'Mercado toma la última fecha de Desaguadero, no la del Callao');
select pg_temp.verificar(not exists (select 1 from jsonb_array_elements(:'r'::jsonb -> 'importadores') x where x ->> 'ruc' = '20333333333'),
  'el comprador del Callao no entra en Mercado');

-- 3. Lista de compradores.
set role authenticated;
select pg_temp.como(:'com');
select public.mercado_compradores('1208100000', 'desaguadero', 8) as l \gset
select public.mercado_compradores('1208100000', 'otras', 8) as lo \gset
reset role;
select pg_temp.verificar((:'l'::jsonb #>> '{resumen,compradores}')::int = 3, 'Desaguadero: 3 compradores en la ventana (A, B y D)');
select pg_temp.verificar((:'l'::jsonb #>> '{resumen,toneladas}')::numeric = 1100, 'Desaguadero: 1.100 t');
select pg_temp.verificar((:'l'::jsonb #>> '{resumen,propia_pct}')::numeric = 36.4, 'participación con nuestra marca: 36,4 %');
select pg_temp.verificar((:'l'::jsonb #>> '{compradores,0,ruc}') = '20222222222', 'ordenados por volumen (B primero)');
select pg_temp.verificar((select x ->> 'relacion' = 'cliente' and (x ->> 'cliente_id')::uuid = :'cli'
                                 and (x ->> 'comparable')::boolean and (x ->> 'tendencia_pct')::int = -67
                            from jsonb_array_elements(:'l'::jsonb -> 'compradores') x where x ->> 'ruc' = '20111111111'),
  'A es cliente (RUC con guion se reconoce), comparable y bajó 67 %');
select pg_temp.verificar((select x ->> 'relacion' = 'prospecto' and (x ->> 'prospecto_id')::uuid = :'pro_d'
                            from jsonb_array_elements(:'l'::jsonb -> 'compradores') x where x ->> 'ruc' = '20444444444'),
  'D es prospecto');
select pg_temp.verificar((select x ->> 'relacion' = 'sin_contacto' and x #>> '{marcas,0,marca}' = 'GRAN ALIMENTO'
                            from jsonb_array_elements(:'l'::jsonb -> 'compradores') x where x ->> 'ruc' = '20222222222'),
  'B sin contacto y compra Gran Alimento');
select pg_temp.verificar(jsonb_array_length(:'lo'::jsonb -> 'compradores') = 1
                         and (:'lo'::jsonb #>> '{compradores,0,ruc}') = '20333333333'
                         and (:'lo'::jsonb #>> '{compradores,0,aduanas,0,nombre}') = 'Callao (marítima)'
                         and not (:'lo'::jsonb #>> '{compradores,0,comparable}')::boolean,
  'Otras aduanas: solo C, por el Callao, precio no comparable');

set role authenticated;
select pg_temp.como(:'alm');
select pg_temp.verificar(pg_temp.error_de('select public.mercado_compradores()') is not null, 'almacén no ve compradores');
select pg_temp.como(:'com');
select pg_temp.verificar(pg_temp.error_de('select public.mercado_detectar_oportunidades()') is not null, 'el personal no corre la detección');
select pg_temp.verificar(pg_temp.error_de('insert into public.mercado_oportunidades (tipo, ruc, subpartida, semana, detalle) values (''nuevo'', ''20999999999'', ''1208100000'', current_date, ''x'')') is not null,
  'nadie escribe oportunidades a mano');
reset role;
set role anon;
select pg_temp.verificar(pg_temp.error_de('select public.mercado_compradores()') is not null, 'sin sesión no se ve nada');
reset role;

-- 4. Detección (la llama la lectura al terminar).
set role service_role;
select public.mercado_terminar_carga_inicial() \g /dev/null
select public.mercado_detectar_oportunidades() as n2 \gset
reset role;
select pg_temp.verificar((select count(*) from public.mercado_oportunidades) = 3, 'detecta 3 oportunidades');
select pg_temp.verificar(:n2 = 0, 'correr de nuevo no repite');
select pg_temp.verificar(exists (select 1 from public.mercado_oportunidades where tipo = 'cliente_bajo' and ruc = '20111111111'
                                   and detalle like '100 t en los últimos 30 días frente a 300 t%'), 'A: cliente que bajó');
select pg_temp.verificar(exists (select 1 from public.mercado_oportunidades where tipo = 'crece' and ruc = '20222222222'
                                   and detalle like '%Gran Alimento.'), 'B: crece rápido');
select pg_temp.verificar(exists (select 1 from public.mercado_oportunidades where tipo = 'nuevo' and ruc = '20333333333'),
  'C: comprador nuevo');
select pg_temp.verificar(not exists (select 1 from public.mercado_oportunidades where ruc = '20444444444'), 'D estable: sin oportunidad');
select id as op_a from public.mercado_oportunidades where ruc = '20111111111' \gset
select id as op_b from public.mercado_oportunidades where ruc = '20222222222' \gset
select id as op_c from public.mercado_oportunidades where ruc = '20333333333' \gset

-- 5. Ficha.
set role authenticated;
select pg_temp.como(:'com');
select public.mercado_comprador('20222222222') as fb \gset
reset role;
select pg_temp.verificar((:'fb'::jsonb ->> 'toneladas')::numeric = 500 and (:'fb'::jsonb ->> 't_30')::numeric = 400
                         and (:'fb'::jsonb #>> '{marcas,0,pct}')::int = 100
                         and jsonb_array_length(:'fb'::jsonb -> 'oportunidades') = 1
                         and (:'fb'::jsonb ->> 'relacion') = 'sin_contacto'
                         and jsonb_array_length(:'fb'::jsonb -> 'semanas') = 9,
  'ficha de B: 500 t, 400 en 30 días, 100 % Gran Alimento, oportunidad abierta, 9 semanas');

-- 6. Acciones.
set role authenticated;
select pg_temp.como(:'com');
select public.mercado_crear_prospecto('20222222222', '1208100000', :'op_b') as pro_b \gset
select public.mercado_crear_prospecto('20222222222') as pro_b2 \gset
select pg_temp.error_de('select public.mercado_crear_prospecto(''20111111111'')') as err_a \gset
select public.mercado_oportunidad_tarea(:'op_a') as tarea \gset
select pg_temp.error_de(format('select public.mercado_oportunidad_tarea(%L)', :'op_a')) as err_t \gset
select public.mercado_oportunidad_descartar(:'op_c') \g /dev/null
select public.mercado_compradores('1208100000', 'desaguadero', 8) as l2 \gset
reset role;
select pg_temp.verificar((select nit = '20222222222' and pais = 'Perú' and comercial_id = :'com' and estado = 'nuevo'
                            from public.prospectos where id = :'pro_b'), 'crear prospecto: queda con RUC, Perú y su comercial');
select pg_temp.verificar(:'pro_b' = :'pro_b2', 'el mismo RUC no crea dos prospectos');
select pg_temp.verificar((select estado = 'prospecto' and prospecto_id = :'pro_b' from public.mercado_oportunidades where id = :'op_b'),
  'la oportunidad pasa a prospecto');
select pg_temp.verificar(:'err_a' like '%ya es del cliente Molino A 272%', 'un RUC de cliente no se vuelve prospecto');
select pg_temp.verificar((select t.responsable_id = :'com' and t.cliente_id = :'cli' and t.titulo like 'Llamar a Molino A Sac%'
                            from public.tareas_comerciales t where t.id = :'tarea'), 'crear tarea: para el comercial y unida al cliente');
select pg_temp.verificar((select estado = 'tarea' and tarea_id = :'tarea' from public.mercado_oportunidades where id = :'op_a')
                         and :'err_t' like '%ya fue atendida%', 'la oportunidad pasa a tarea una sola vez');
select pg_temp.verificar((select estado from public.mercado_oportunidades where id = :'op_c') = 'descartada', 'descartar');
select pg_temp.verificar((select x ->> 'relacion' = 'prospecto'
                            from jsonb_array_elements(:'l2'::jsonb -> 'compradores') x where x ->> 'ruc' = '20222222222')
                         and jsonb_array_length(:'l2'::jsonb -> 'oportunidades') = 0,
  'la lista muestra a B como prospecto y sin oportunidades abiertas');

-- 7. Vencen las abiertas viejas.
insert into public.mercado_oportunidades (tipo, ruc, subpartida, semana, detalle, detectada_en)
values ('nuevo', '20999999999', '1208100000', '2026-12-01', 'Vieja', now() - interval '40 days');
set role service_role;
select public.mercado_detectar_oportunidades() \g /dev/null
reset role;
select pg_temp.verificar((select estado from public.mercado_oportunidades where ruc = '20999999999') = 'vencida',
  'una oportunidad abierta de más de 5 semanas vence');

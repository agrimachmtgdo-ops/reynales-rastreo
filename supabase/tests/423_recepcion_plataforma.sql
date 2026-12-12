-- Fase 0 · D · Entregas chicas en báscula de plataforma (sacos, una o varias pesadas), clase o calibre
-- y rubros propios del producto (por ejemplo, aflatoxina).
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(cond boolean, msg text) returns void language plpgsql as $$
begin
  if cond is not true then raise exception 'FALLÓ: %', msg; end if;
  raise notice 'ok - %', msg;
end $$;
create function pg_temp.error_de(sql text) returns text language plpgsql as $$
begin
  execute sql;
  return null;
exception when others then
  return sqlerrm;
end $$;
create function pg_temp.como(u uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, false)
$$;

insert into auth.users (email) values ('pro423@reynales.test') returning id as pro \gset
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
insert into auth.users (email) values ('ger423@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';

insert into public.productos (nombre, codigo, tipo_material, prefijo_lote) values ('Maní 423', 'M-423', 'materia_prima', 'MA') returning id as mani \gset
insert into public.productos (nombre, codigo, tipo_material, prefijo_lote) values ('Soya 423', 'S-423', 'materia_prima', 'SY') returning id as soya \gset
insert into public.productos (nombre, codigo, tipo_material) values ('Aditivo 423', 'A-423', 'aditivo') returning id as adi \gset
insert into public.silos (codigo, nombre, tipo, capacidad_kg) values ('S423-1', 'Silo 423', 'silo', 900000) returning id as silo \gset
insert into public.silos (codigo, nombre, tipo, capacidad_kg) values ('S423-2', 'Silo 423 chico', 'silo', 500) returning id as silo_chico \gset
insert into public.silos (codigo, nombre, tipo, capacidad_kg) values ('S423-3', 'Almacén 423', 'almacen', 900000) returning id as almacen \gset
select id as t_mp from public.tipos_proveedor where recepcion = 'materia_prima' order by nombre limit 1 \gset
select id as t_adi from public.tipos_proveedor where recepcion = 'aditivo' order by nombre limit 1 \gset

select pg_temp.como(:'pro');
set role authenticated;
select public.guardar_proveedor(null, '{"codigo":"PR-423","nombre":"Productor 423"}', array[:'t_mp']::uuid[]) as prov \gset
select public.guardar_proveedor(null, '{"codigo":"PA-423","nombre":"Aditivos 423"}', array[:'t_adi']::uuid[]) as prov_adi \gset
select public.guardar_rubros_recepcion(:'mani',
  '{"rubros":[{"rubro":"humedad","nombre":"Humedad","minimo":4,"maximo":20,"obligatorio":true,"tope_alerta":9},{"rubro":"impurezas","nombre":"Impurezas","minimo":0,"maximo":20,"obligatorio":true},{"rubro":"aflatoxina","nombre":"Aflatoxina","unidad":"ppb","minimo":0,"maximo":500,"obligatorio":true,"tope_alerta":20}],"clases":[{"codigo":"38/42","nombre":"Calibre 38/42"},{"codigo":"40/50"},{"codigo":"50/60"}],"plataforma":true}');
select public.guardar_rubros_recepcion(:'mani',
  '{"rubros":[{"rubro":"humedad","nombre":"Humedad","minimo":4,"maximo":20,"obligatorio":true,"tope_alerta":9},{"rubro":"impurezas","nombre":"Impurezas","minimo":0,"maximo":20,"obligatorio":true},{"rubro":"aflatoxina","nombre":"Aflatoxina","unidad":"ppb","minimo":0,"maximo":500,"obligatorio":true,"tope_alerta":20}],"clases":[{"codigo":"38/42","nombre":"Calibre 38/42"},{"codigo":"40/50"}]}');
select public.guardar_rubros_recepcion(:'adi', '{"rubros":[{"rubro":"humedad","nombre":"Humedad","minimo":2,"maximo":30,"obligatorio":true}],"clases":[],"plataforma":true}');
reset role;
select id as c3842 from public.clases_producto where producto_id = :'mani' and codigo = '38/42' \gset
select id as c5060 from public.clases_producto where producto_id = :'mani' and codigo = '50/60' \gset
select id as c_soya from public.clases_producto where codigo = 'C-1' limit 1 \gset

\set base '{"pesaje":"plataforma","guia":"","ticket":"","decision":"aceptar"}'
select jsonb_build_object('proveedor_id', :'prov', 'producto_id', :'mani', 'silo_id', :'silo') || :'base'::jsonb as base_mani \gset

select pg_temp.como(:'pro');
set role authenticated;
-- 1 · Tres pesadas con sacos, calibre y aflatoxina: se registra y se cierra en un solo paso.
select public.registrar_entrada_recepcion(:'base_mani'::jsonb || jsonb_build_object(
  'clase_id', :'c3842', 'humedad_pct', 7, 'impurezas_pct', 0.8, 'calidad', jsonb_build_object('aflatoxina', 12.5),
  'pesadas', jsonb_build_array(jsonb_build_object('bruto_kg', 520.5, 'tara_kg', 1.5, 'sacos', 10),
                               jsonb_build_object('bruto_kg', 498, 'tara_kg', 1, 'sacos', 10),
                               jsonb_build_object('bruto_kg', 260, 'tara_kg', 0.5, 'sacos', 5)))) as r1 \gset
reset role;
select pg_temp.verificar(
  (select estado = 'cerrada' and tipo = 'materia_prima' and pesaje = 'plataforma' and placa is null and guia is null
          and bruto_kg = 1278.5 and tara_kg = 3 and neto_kg = 1275.5 and sacos = 25 and clase_id = :'c3842'
          and calidad = '{"aflatoxina": 12.5}' and humedad_pct = 7 and impurezas_pct = 0.8 and decision = 'aceptada'
          and alertas_salida = '[]' and lote_id is not null
     from public.recepciones_planta where id = :'r1'),
  'tres pesadas de plataforma: bruto, tara y neto son la suma; 25 sacos, calibre y aflatoxina guardados; cerrada');
select pg_temp.verificar(
  (select array_agg(numero || ':' || bruto_kg || ':' || tara_kg || ':' || neto_kg || ':' || sacos order by numero)
     from public.pesadas_recepcion where recepcion_id = :'r1') = array['1:520.5:1.5:519.0:10', '2:498.0:1.0:497.0:10', '3:260.0:0.5:259.5:5'],
  'cada pesada queda guardada');
select pg_temp.verificar(
  (select l.kg_producidos = 1275.5 and l.estado = 'liberado' and l.origen = 'recepcion' from public.lotes_producidos l
     join public.recepciones_planta r on r.lote_id = l.id where r.id = :'r1'),
  'crea el lote de materia prima con el neto');

select pg_temp.como(:'pro');
set role authenticated;
-- Una sola pesada de un saco: el peso puede ser menor de 100 kg.
select public.registrar_entrada_recepcion(:'base_mani'::jsonb || jsonb_build_object(
  'humedad_pct', 8, 'impurezas_pct', 0.5, 'calidad', jsonb_build_object('aflatoxina', 35), 'sacos', 1,
  'pesadas', jsonb_build_array(jsonb_build_object('bruto_kg', 46.2)))) as r2 \gset
reset role;
select pg_temp.verificar(
  (select estado = 'cerrada' and bruto_kg = 46.2 and tara_kg = 0 and neto_kg = 46.2 and sacos = 1 and clase_id is null
     from public.recepciones_planta where id = :'r2'),
  'un solo saco de 46,2 kg: sin tara de camión ni calibre');
select pg_temp.verificar(
  (select decision = 'aceptada' and problemas = '[]' from public.recepciones_planta where id = :'r2'),
  'el tope de alerta de la aflatoxina avisa en pantalla pero no impide aceptar (como el tope de humedad de hoy)');

-- Mismo identificador: no se duplica.
select gen_random_uuid() as uid \gset
select pg_temp.como(:'pro');
set role authenticated;
select public.registrar_entrada_recepcion(:'base_mani'::jsonb || jsonb_build_object('uid', :'uid',
  'humedad_pct', 8, 'impurezas_pct', 0.5, 'calidad', jsonb_build_object('aflatoxina', 3),
  'pesadas', jsonb_build_array(jsonb_build_object('bruto_kg', 300), jsonb_build_object('bruto_kg', 280)))) as r3a \gset
select public.registrar_entrada_recepcion(:'base_mani'::jsonb || jsonb_build_object('uid', :'uid',
  'humedad_pct', 8, 'impurezas_pct', 0.5, 'calidad', jsonb_build_object('aflatoxina', 3),
  'pesadas', jsonb_build_array(jsonb_build_object('bruto_kg', 300), jsonb_build_object('bruto_kg', 280)))) as r3b \gset
reset role;
select pg_temp.verificar(:'r3a' = :'r3b' and (select count(*) from public.pesadas_recepcion where recepcion_id = :'r3a') = 2,
  'repetir el envío con el mismo identificador no duplica la recepción ni sus pesadas');

-- Una entrega en sacos que trae placa no cuenta para la tara habitual del camión.
select pg_temp.como(:'pro');
set role authenticated;
select public.registrar_entrada_recepcion(:'base_mani'::jsonb || jsonb_build_object('placa', '423PLT',
  'humedad_pct', 8, 'impurezas_pct', 0.5, 'calidad', jsonb_build_object('aflatoxina', 2),
  'pesadas', jsonb_build_array(jsonb_build_object('bruto_kg', 300, 'tara_kg', 2)))) is not null as ok \gset
select pg_temp.verificar((select viajes from public.tara_habitual_placa('423PLT')) = 0,
  'la tara habitual de una placa solo cuenta viajes en la báscula de camiones');
reset role;

-- Errores.
select pg_temp.como(:'pro');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_entrada_recepcion(%L)', :'base_mani'::jsonb || jsonb_build_object(
  'humedad_pct', 8, 'impurezas_pct', 0.5, 'pesadas', jsonb_build_array(jsonb_build_object('bruto_kg', 300)))))
  = 'Escriba «Aflatoxina» de la muestra: es obligatorio para este producto.', 'un rubro obligatorio del producto se exige');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_entrada_recepcion(%L)', :'base_mani'::jsonb || jsonb_build_object(
  'humedad_pct', 8, 'impurezas_pct', 0.5, 'calidad', jsonb_build_object('aflatoxina', 900), 'pesadas', jsonb_build_array(jsonb_build_object('bruto_kg', 300)))))
  = '«Aflatoxina» debe estar entre 0 y 500 ppb.', 'un rubro fuera de su rango se rechaza con su unidad');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_entrada_recepcion(%L)', :'base_mani'::jsonb || jsonb_build_object(
  'humedad_pct', 3, 'impurezas_pct', 0.5, 'calidad', jsonb_build_object('aflatoxina', 1), 'pesadas', jsonb_build_array(jsonb_build_object('bruto_kg', 300)))))
  = 'La humedad debe estar entre 4 y 20 %.', 'la humedad usa el rango del producto');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_entrada_recepcion(%L)', :'base_mani'::jsonb || jsonb_build_object(
  'humedad_pct', 8, 'impurezas_pct', 0.5, 'calidad', jsonb_build_object('aflatoxina', 1, 'proteina', 40), 'pesadas', jsonb_build_array(jsonb_build_object('bruto_kg', 300)))))
  = 'El rubro «proteina» no está en la lista de este producto.', 'un rubro que el producto no mide no se guarda en silencio');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_entrada_recepcion(%L)', :'base_mani'::jsonb || jsonb_build_object(
  'humedad_pct', 8, 'impurezas_pct', 0.5, 'calidad', jsonb_build_object('aflatoxina', 1), 'clase_id', :'c_soya', 'pesadas', jsonb_build_array(jsonb_build_object('bruto_kg', 300)))))
  = 'Elija una clase o calibre de Maní 423.', 'la clase debe ser del producto');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_entrada_recepcion(%L)', :'base_mani'::jsonb || jsonb_build_object(
  'humedad_pct', 8, 'impurezas_pct', 0.5, 'calidad', jsonb_build_object('aflatoxina', 1), 'clase_id', :'c5060', 'pesadas', jsonb_build_array(jsonb_build_object('bruto_kg', 300)))))
  = 'Elija una clase o calibre de Maní 423.', 'una clase dada de baja ya no se elige');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_entrada_recepcion(%L)', :'base_mani'::jsonb || jsonb_build_object(
  'humedad_pct', 8, 'impurezas_pct', 0.5, 'calidad', jsonb_build_object('aflatoxina', 1), 'pesadas', '[]'::jsonb)))
  = 'Escriba al menos una pesada de la báscula de plataforma.', 'hace falta al menos una pesada');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_entrada_recepcion(%L)', :'base_mani'::jsonb || jsonb_build_object(
  'humedad_pct', 8, 'impurezas_pct', 0.5, 'calidad', jsonb_build_object('aflatoxina', 1),
  'pesadas', jsonb_build_array(jsonb_build_object('bruto_kg', 300), jsonb_build_object('bruto_kg', 20, 'tara_kg', 20)))))
  = 'Pesada 2: la tara (envase o tarima) no puede ser negativa ni igual o mayor que el peso.', 'la tara de una pesada es menor que su peso');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_entrada_recepcion(%L)', :'base_mani'::jsonb || jsonb_build_object(
  'humedad_pct', 8, 'impurezas_pct', 0.5, 'calidad', jsonb_build_object('aflatoxina', 1),
  'pesadas', jsonb_build_array(jsonb_build_object('bruto_kg', 300, 'sacos', 0)))))
  = 'Pesada 1: los sacos van de 1 a 10.000.', 'los sacos de una pesada son al menos uno');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_entrada_recepcion(%L)', jsonb_build_object(
  'pesaje', 'plataforma', 'decision', 'aceptar', 'proveedor_id', :'prov', 'producto_id', :'soya', 'silo_id', :'silo',
  'humedad_pct', 12, 'impurezas_pct', 1, 'pesadas', jsonb_build_array(jsonb_build_object('bruto_kg', 300)))))
  = 'Soya 423 no se recibe en báscula de plataforma. Márquelo «se recibe en sacos» en Catálogos → Planta → Materias primas.',
  'solo los productos marcados se reciben en plataforma');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_entrada_recepcion(%L)', :'base_mani'::jsonb || jsonb_build_object(
  'pesaje', 'balanza', 'humedad_pct', 8, 'impurezas_pct', 0.5, 'calidad', jsonb_build_object('aflatoxina', 1))))
  = 'Elija cómo se pesa: báscula de camiones o báscula de plataforma.', 'solo hay dos básculas');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_entrada_recepcion(%L)', :'base_mani'::jsonb || jsonb_build_object(
  'tipo', 'otro', 'humedad_pct', 8, 'impurezas_pct', 0.5, 'calidad', jsonb_build_object('aflatoxina', 1), 'pesadas', jsonb_build_array(jsonb_build_object('bruto_kg', 300)))))
  = 'Tipo de recepción no válido.', '«otro» está en el catálogo pero todavía no se recibe por esta pantalla');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_entrada_recepcion(%L)', :'base_mani'::jsonb || jsonb_build_object(
  'sacos', 0, 'humedad_pct', 8, 'impurezas_pct', 0.5, 'calidad', jsonb_build_object('aflatoxina', 1), 'pesadas', jsonb_build_array(jsonb_build_object('bruto_kg', 300)))))
  = 'El número de sacos va de 1 a 100.000.', 'el total de sacos es al menos uno');

-- El silo que no alcanza se confirma, como en la salida de un camión.
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_entrada_recepcion(%L)', :'base_mani'::jsonb || jsonb_build_object(
  'silo_id', :'silo_chico', 'humedad_pct', 8, 'impurezas_pct', 0.5, 'calidad', jsonb_build_object('aflatoxina', 1),
  'pesadas', jsonb_build_array(jsonb_build_object('bruto_kg', 400), jsonb_build_object('bruto_kg', 300)))))
  like 'Revise y confirme las alertas antes de cerrar:%', 'sin confirmar, un silo que no alcanza detiene el registro');
reset role;
select pg_temp.verificar(not exists (select 1 from public.recepciones_planta where silo_id = :'silo_chico'),
  'y no queda nada a medias');
select pg_temp.como(:'pro');
set role authenticated;
select public.registrar_entrada_recepcion(:'base_mani'::jsonb || jsonb_build_object(
  'silo_id', :'silo_chico', 'confirmar_alertas', true, 'humedad_pct', 8, 'impurezas_pct', 0.5, 'calidad', jsonb_build_object('aflatoxina', 1),
  'pesadas', jsonb_build_array(jsonb_build_object('bruto_kg', 400), jsonb_build_object('bruto_kg', 300)))) as r4 \gset
reset role;
select pg_temp.verificar(
  (select estado = 'cerrada' and alertas_salida @> '[{"tipo": "silo_lleno"}]' and not alertas_salida @> '[{"tipo": "tara_baja"}]'
          and not alertas_salida @> '[{"tipo": "neto_fuera"}]'
     from public.recepciones_planta where id = :'r4'),
  'confirmada, queda la alerta del silo; las alertas de camión (tara y neto) no aplican a la plataforma');

-- Rechazada en la entrada: quedan las pesadas, sin silo ni lote.
select pg_temp.como(:'pro');
set role authenticated;
select public.registrar_entrada_recepcion(:'base_mani'::jsonb || jsonb_build_object(
  'decision', 'rechazar', 'autoriza', :'ger', 'motivo', 'Aflatoxina alta en la muestra', 'humedad_pct', 8, 'impurezas_pct', 0.5,
  'calidad', jsonb_build_object('aflatoxina', 400), 'pesadas', jsonb_build_array(jsonb_build_object('bruto_kg', 300, 'sacos', 6)))) as r5 \gset
reset role;
select pg_temp.verificar(
  (select estado = 'rechazada' and silo_id is null and lote_id is null and tara_kg is null and sacos = 6 and decision = 'rechazada'
     from public.recepciones_planta where id = :'r5')
  and (select count(*) from public.pesadas_recepcion where recepcion_id = :'r5') = 1,
  'rechazada en la entrada: guarda la pesada y los sacos, sin silo ni lote');

-- Aditivo en sacos: entra en cuarentena.
select pg_temp.como(:'pro');
set role authenticated;
select public.registrar_entrada_recepcion(jsonb_build_object('pesaje', 'plataforma', 'proveedor_id', :'prov_adi', 'producto_id', :'adi',
  'silo_id', :'almacen', 'humedad_pct', 6, 'pesadas', jsonb_build_array(jsonb_build_object('bruto_kg', 25.4, 'sacos', 1),
                                                                         jsonb_build_object('bruto_kg', 25.1, 'sacos', 1)))) as r6 \gset
reset role;
select pg_temp.verificar(
  (select r.tipo = 'aditivo' and r.estado = 'cerrada' and r.neto_kg = 50.5 and r.sacos = 2 and l.estado = 'en_analisis'
     from public.recepciones_planta r join public.lotes_producidos l on l.id = r.lote_id where r.id = :'r6'),
  'un aditivo en sacos se recibe en plataforma y su lote queda en análisis');

-- Camión con sacos, calibre y aflatoxina: dos pesadas de siempre.
select pg_temp.como(:'pro');
set role authenticated;
select public.registrar_entrada_recepcion(jsonb_build_object('proveedor_id', :'prov', 'producto_id', :'mani', 'silo_id', :'silo',
  'placa', '423ABC', 'guia', 'G-423', 'ticket', 'T-423', 'bruto_kg', 30000, 'sacos', 600, 'clase_id', :'c3842',
  'humedad_pct', 8, 'impurezas_pct', 0.5, 'calidad', jsonb_build_object('aflatoxina', 4), 'decision', 'aceptar')) as r7 \gset
select public.registrar_salida_recepcion(:'r7', '{"tara_kg": 12000, "ticket": "T-423S"}') is not null as salida_ok \gset
reset role;
select pg_temp.verificar(
  (select estado = 'cerrada' and pesaje = 'camion' and neto_kg = 18000 and sacos = 600 and clase_id = :'c3842'
          and calidad = '{"aflatoxina": 4}'
     from public.recepciones_planta where id = :'r7')
  and not exists (select 1 from public.pesadas_recepcion where recepcion_id = :'r7'),
  'un camión también puede traer sacos, calibre y rubros propios; sus pesos siguen siendo entrada y salida');
select pg_temp.verificar(
  (select (public.valores_recepcion(r) ->> 'aflatoxina')::numeric = 4 from public.recepciones_planta r where id = :'r7'),
  'los rubros propios forman parte de los valores de la muestra');

-- Las pesadas no se tocan a mano.
select pg_temp.como(:'pro');
set role authenticated;
select pg_temp.verificar(
  pg_temp.error_de(format('update public.pesadas_recepcion set bruto_kg = 1 where recepcion_id = %L', :'r1')) like 'permission denied%'
  and (select count(*) from public.pesadas_recepcion where recepcion_id = :'r1') = 3,
  'el personal ve las pesadas pero no las cambia');
reset role;

-- Revisión de especialistas · 1: una entrega en sacos rechazada (sin placa) no rompe el centro de alarmas.
-- Antes, el título quedaba vacío (null) y alarmas_sincronizar fallaba entera: ninguna alarma ni emergencia por 24 h.
select public.alarmas_sincronizar(true) is not null as sync_ok \gset
select pg_temp.verificar(
  (select titulo = 'Recepción rechazada · entrega en sacos' from public.alarmas where tipo = 'recepcion_rechazada' and ref_id = :'r5'),
  'la entrega en sacos rechazada da su alarma («entrega en sacos» en lugar de la placa) y la sincronización termina');
select pg_temp.verificar(
  not exists (select 1 from public.alarmas where titulo is null),
  'ninguna alarma queda sin título');

-- Revisión de especialistas · 9: números mal escritos dan un mensaje claro (no el error de PostgreSQL).
select pg_temp.como(:'pro');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_entrada_recepcion(%L)', :'base_mani'::jsonb || jsonb_build_object(
  'sacos', 2.5, 'humedad_pct', 8, 'impurezas_pct', 0.5, 'calidad', jsonb_build_object('aflatoxina', 1), 'pesadas', jsonb_build_array(jsonb_build_object('bruto_kg', 300)))))
  = 'El número de sacos se cuenta entero (sin decimales), de 1 a 100.000.', 'los sacos con decimales se rechazan con un mensaje claro');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_entrada_recepcion(%L)', :'base_mani'::jsonb || jsonb_build_object(
  'sacos', 'diez', 'humedad_pct', 8, 'impurezas_pct', 0.5, 'calidad', jsonb_build_object('aflatoxina', 1), 'pesadas', jsonb_build_array(jsonb_build_object('bruto_kg', 300)))))
  = 'El número de sacos se cuenta entero (sin decimales), de 1 a 100.000.', 'los sacos que no son número también');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_entrada_recepcion(%L)', :'base_mani'::jsonb || jsonb_build_object(
  'humedad_pct', 8, 'impurezas_pct', 0.5, 'calidad', jsonb_build_object('aflatoxina', 1), 'pesadas', jsonb_build_array(jsonb_build_object('bruto_kg', 300, 'sacos', 1.5)))))
  = 'Pesada 1: los sacos se cuentan enteros (sin decimales), de 1 a 10.000.', 'los sacos de una pesada, enteros');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_entrada_recepcion(%L)', :'base_mani'::jsonb || jsonb_build_object(
  'humedad_pct', 8, 'impurezas_pct', 0.5, 'calidad', jsonb_build_object('aflatoxina', 1), 'pesadas', jsonb_build_array(jsonb_build_object('bruto_kg', 300), jsonb_build_object('bruto_kg', '1,2,3')))))
  = 'Pesada 2: el peso debe ser un número en kg.', 'el peso de una pesada que no es número');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_entrada_recepcion(%L)', :'base_mani'::jsonb || jsonb_build_object(
  'humedad_pct', 8, 'impurezas_pct', 0.5, 'calidad', jsonb_build_object('aflatoxina', 1), 'pesadas', jsonb_build_array(jsonb_build_object('bruto_kg', 300, 'tara_kg', 'x')))))
  = 'Pesada 1: la tara debe ser un número en kg.', 'la tara de una pesada que no es número');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_entrada_recepcion(%L)', jsonb_build_object('proveedor_id', :'prov', 'producto_id', :'mani',
  'silo_id', :'silo', 'placa', '423NUM', 'guia', 'G', 'ticket', 'T', 'bruto_kg', '30.000 kg', 'humedad_pct', 8, 'impurezas_pct', 0.5,
  'calidad', jsonb_build_object('aflatoxina', 1), 'decision', 'aceptar')))
  = 'El peso bruto debe estar entre 1.000 y 75.000 kg.', 'el bruto del camión que no es número');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_entrada_recepcion(%L)', :'base_mani'::jsonb || jsonb_build_object(
  'humedad_pct', 8, 'impurezas_pct', 0.5, 'calidad', jsonb_build_object('aflatoxina', 'alta'), 'pesadas', jsonb_build_array(jsonb_build_object('bruto_kg', 300)))))
  = '«Aflatoxina» de la muestra debe ser un número.', 'un rubro que no es número');
reset role;

-- Revisión de especialistas · 13: las clases C-1, C-2 y C-3 de una familia de productos terminados no son de recepción.
insert into public.productos (nombre, codigo, tipo_material) values ('Soya terminada 423', 'T-423S', 'terminado') returning id as term \gset
insert into public.clases_producto (producto_id, codigo) values (:'term', 'C-1') returning id as c_term \gset
insert into public.productos (nombre, codigo, tipo_material, prefijo_lote, producto_base_id) values ('Soya base 423', 'S-423B', 'materia_prima', 'SB', :'term') returning id as soya_b \gset
insert into public.silos (codigo, nombre, tipo, capacidad_kg) values ('S423-4', 'Silo 423 soya', 'silo', 900000) returning id as silo_soya \gset
select pg_temp.como(:'pro');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_entrada_recepcion(%L)', jsonb_build_object('proveedor_id', :'prov', 'producto_id', :'soya_b',
  'silo_id', :'silo_soya', 'placa', '423CLS', 'guia', 'G', 'ticket', 'T', 'bruto_kg', 30000, 'humedad_pct', 12, 'impurezas_pct', 1,
  'clase_id', :'c_term', 'decision', 'aceptar')))
  = 'Elija una clase o calibre de Soya base 423.', 'una clase de un producto terminado no se acepta en la recepción');
reset role;

-- Revisión de especialistas · 2: un rubro con «máximo para aceptar» decide (no solo avisa).
\set rubros_max '{"rubros":[{"rubro":"humedad","nombre":"Humedad","minimo":4,"maximo":20,"obligatorio":true,"tope_alerta":9},{"rubro":"impurezas","nombre":"Impurezas","minimo":0,"maximo":20,"obligatorio":true},{"rubro":"aflatoxina","nombre":"Aflatoxina","unidad":"ppb","minimo":0,"maximo":500,"obligatorio":true,"tope_alerta":10,"maximo_aceptar":20}],"clases":[{"codigo":"38/42","nombre":"Calibre 38/42"},{"codigo":"40/50"}]}'
select pg_temp.como(:'pro');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_rubros_recepcion(%L, %L)', :'mani',
  replace(:'rubros_max', '"maximo_aceptar":20', '"maximo_aceptar":900'))) = '«Aflatoxina»: el máximo para aceptar debe estar entre el mínimo y el máximo.',
  'el máximo para aceptar cae dentro del rango del rubro');
select public.guardar_rubros_recepcion(:'mani', :'rubros_max');
select pg_temp.verificar(
  (select maximo_aceptar = 20 from public.rubros_de_recepcion(array[:'mani']::uuid[]) where rubro = 'aflatoxina'),
  'el máximo para aceptar queda guardado');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_entrada_recepcion(%L)', :'base_mani'::jsonb || jsonb_build_object(
  'humedad_pct', 8, 'impurezas_pct', 0.5, 'calidad', jsonb_build_object('aflatoxina', 35), 'pesadas', jsonb_build_array(jsonb_build_object('bruto_kg', 300)))))
  = 'No se puede aceptar sin condición: aflatoxina sobre su máximo. Elija «Aceptar con condición» o «Rechazar».',
  'un maní con aflatoxina sobre el máximo no se puede «aceptar»');
select public.registrar_entrada_recepcion(:'base_mani'::jsonb || jsonb_build_object(
  'decision', 'condicion', 'autoriza', :'ger', 'motivo', 'Se separa para otro uso', 'humedad_pct', 8, 'impurezas_pct', 0.5,
  'calidad', jsonb_build_object('aflatoxina', 35), 'pesadas', jsonb_build_array(jsonb_build_object('bruto_kg', 300)))) as r8 \gset
select public.registrar_entrada_recepcion(:'base_mani'::jsonb || jsonb_build_object(
  'humedad_pct', 8, 'impurezas_pct', 0.5, 'calidad', jsonb_build_object('aflatoxina', 20), 'pesadas', jsonb_build_array(jsonb_build_object('bruto_kg', 300)))) as r9 \gset
select public.registrar_entrada_recepcion(jsonb_build_object('proveedor_id', :'prov', 'producto_id', :'mani', 'silo_id', :'silo',
  'placa', '423MAX', 'guia', 'G-423M', 'ticket', 'T-423M', 'bruto_kg', 30000, 'humedad_pct', 8, 'impurezas_pct', 0.5,
  'calidad', jsonb_build_object('aflatoxina', 40), 'decision', 'condicion', 'autoriza', :'ger', 'motivo', 'Con descuento acordado')) as r10 \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.cambiar_decision_recepcion(%L, %L, %L)', :'r10', 'aceptar', 'Se acepta igual'))
  like 'No se puede aceptar sin condición%', 'tampoco se cambia a «aceptar» con el camión en planta');
reset role;
select pg_temp.verificar(
  (select decision = 'condicion' and problemas @> '[{"tipo": "maximo", "rubro": "aflatoxina"}]' from public.recepciones_planta where id = :'r8')
  and (select decision = 'aceptada' and problemas = '[]' from public.recepciones_planta where id = :'r9'),
  'con condición sí entra (y guarda el problema); justo en el máximo se acepta');
select public.alarmas_sincronizar(true) is not null as sync_ok \gset
select pg_temp.verificar(
  (select titulo = 'Recepción fuera de norma · 423MAX' and detalle like '%aflatoxina sobre el máximo%'
     from public.alarmas where tipo = 'recepcion_fuera_norma' and ref_id = :'r10'),
  'el camión en planta con aflatoxina sobre el máximo da la alarma de recepción fuera de norma');

-- Revisión de especialistas · 2: la tabla de castigos acepta los rubros propios del producto, dentro de su rango.
\set castigos_mani '{"castigos":[{"rubro":"humedad","tramos":[{"desde":9,"relacion":1}],"maximo":14,"obligatorio":true},{"rubro":"impurezas","tramos":[{"desde":1,"relacion":1}],"obligatorio":true},{"rubro":"aflatoxina","tramos":[{"desde":4.0005,"relacion":0.1}],"maximo":15,"obligatorio":true}],"lineas":[]}'
select pg_temp.como(:'pro');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_descuentos_recepcion(%L, %L)', :'mani',
  replace(:'castigos_mani', '"desde":4.0005', '"desde":600'))) = 'La tolerancia o tramo de Aflatoxina va de 0 a 500 ppb.',
  'el tramo de un rubro propio va dentro de su rango');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_descuentos_recepcion(%L, %L)', :'mani',
  replace(:'castigos_mani', '"maximo":15,', '"maximo":600,'))) = 'El máximo de Aflatoxina debe ser mayor que su tolerancia y hasta 500 ppb.',
  'el máximo de un rubro propio va dentro de su rango');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_descuentos_recepcion(%L, %L)', :'mani',
  replace(:'castigos_mani', '"rubro":"aflatoxina"', '"rubro":"proteina"'))) = 'El rubro «proteina» no está en la muestra del producto: agréguelo primero en «Editar muestra».',
  'un rubro que no está en la muestra no entra a la tabla de castigos');
select public.guardar_descuentos_recepcion(:'mani', :'castigos_mani');
select pg_temp.verificar(
  (select tramos = '[{"desde": 4.001, "relacion": 0.100}]' and maximo = 15 from public.castigos_recepcion where producto_id = :'mani' and rubro = 'aflatoxina'),
  'el castigo de la aflatoxina queda guardado (redondeado a 3 decimales)');
select public.registrar_entrada_recepcion(jsonb_build_object('proveedor_id', :'prov', 'producto_id', :'mani', 'silo_id', :'silo',
  'placa', '423CAS', 'guia', 'G-423C', 'ticket', 'T-423C', 'bruto_kg', 30000, 'humedad_pct', 8, 'impurezas_pct', 0.5,
  'calidad', jsonb_build_object('aflatoxina', 14.001), 'decision', 'aceptar')) as r11 \gset
select public.registrar_salida_recepcion(:'r11', '{"tara_kg": 12000, "ticket": "T-423CS", "confirmar_alertas": true}') is not null as s11 \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_entrada_recepcion(%L)', jsonb_build_object('proveedor_id', :'prov', 'producto_id', :'mani', 'silo_id', :'silo',
  'placa', '423CAT', 'guia', 'G-423C', 'ticket', 'T-423C', 'bruto_kg', 30000, 'humedad_pct', 8, 'impurezas_pct', 0.5,
  'calidad', jsonb_build_object('aflatoxina', 16), 'decision', 'aceptar')))
  like 'No se puede aceptar sin condición: aflatoxina sobre su máximo%', 'sobre el máximo de la tabla de castigos tampoco se acepta');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_rubros_recepcion(%L, %L)', :'mani',
  '{"rubros":[{"rubro":"humedad","nombre":"Humedad","minimo":4,"maximo":20,"obligatorio":true},{"rubro":"impurezas","nombre":"Impurezas","minimo":0,"maximo":20,"obligatorio":true}],"clases":[]}'))
  = 'El rubro «aflatoxina» tiene castigos en la tabla del producto: quítelo primero de la tabla de castigos (Editar castigos).',
  'un rubro con castigos no se quita de la muestra');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_rubros_recepcion(%L, %L)', :'mani',
  replace(:'rubros_max', '"minimo":0,"maximo":500', '"minimo":0,"maximo":10'))) = '«Aflatoxina»: el máximo para aceptar debe estar entre el mínimo y el máximo.',
  'achicar el rango no deja el máximo para aceptar afuera');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_rubros_recepcion(%L, %L)', :'mani',
  replace(replace(:'rubros_max', '"minimo":0,"maximo":500', '"minimo":0,"maximo":12'), '"maximo_aceptar":20', '"maximo_aceptar":12')))
  = '«Aflatoxina»: la tabla de castigos usa valores fuera del rango nuevo. Corrija primero la tabla de castigos.',
  'achicar el rango no deja la tabla de castigos afuera');
reset role;
select pg_temp.verificar(
  (select estado = 'cerrada' and grado < 100 and (castigos ->> 'aflatoxina')::numeric > 0 and decision = 'aceptada'
     from public.recepciones_planta where id = :'r11'),
  'la aflatoxina castiga el grado según la tabla del producto');

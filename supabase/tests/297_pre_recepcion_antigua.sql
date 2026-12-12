-- C2 · Antes de la migración: un camión de soya entra como hoy (sin decisión) y queda en patio.
\set QUIET on
\pset tuples_only on
\pset format unaligned
insert into auth.users (email) values ('pro297@reynales.test') returning id as pro \gset
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
select id as t_soya from public.tipos_proveedor where recepcion = 'soya' \gset
insert into public.productos (nombre, codigo, tipo_material, prefijo_lote) values ('Soya 297', 'S-297', 'materia_prima', 'SZ') returning id as soya \gset
insert into public.silos (codigo, nombre, tipo, capacidad_kg) values ('SL-297', 'Silo 297', 'silo', 900000) returning id as silo \gset
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_proveedor(null, '{"codigo":"PR-297","nombre":"Productor 297"}', array[:'t_soya']::uuid[]) as prov \gset
\set tabla_sc '{"castigos":[{"rubro":"humedad","tramos":[{"desde":13,"relacion":1}],"maximo":25,"obligatorio":true},{"rubro":"impurezas","tramos":[{"desde":1,"relacion":1}],"maximo":15,"obligatorio":true},{"rubro":"danado","tramos":[{"desde":8,"relacion":0.5}],"maximo":25}],"lineas":[]}'
select public.guardar_descuentos_recepcion(:'soya', :'tabla_sc');
-- Con insectos vivos: en la salida solo se podrá «Aceptar con condición» o «Rechazar».
select public.registrar_entrada_recepcion(jsonb_build_object('proveedor_id', :'prov', 'producto_id', :'soya', 'silo_id', :'silo',
  'placa', '2970-OLD', 'guia', 'G-2970', 'ticket', 'E-2970', 'bruto_kg', 40000, 'humedad_pct', 12.5, 'impurezas_pct', 0.8, 'insectos_vivos', true)) as vieja \gset
reset role;

-- Fase 0 · D · Antes de la migración de la recepción configurable:
--   * guarda una foto de todas las recepciones que ya existen (para comprobar que la migración no cambia nada más que el tipo),
--   * arma un escenario de recepciones de soya (y aditivos) que se corre igual antes y después de la migración,
--   * corre el escenario «A» con las funciones de hoy y guarda el resultado (también los rechazos de validación:
--     el mensaje de cada muestra o decisión que no se acepta).
-- 421 vuelve a correrlo («B») con las funciones nuevas y compara.
\set QUIET on
\pset tuples_only on
\pset format unaligned
create schema prueba420;
grant usage on schema prueba420 to authenticated;
create table prueba420.datos (clave text primary key, id uuid not null);
grant select on prueba420.datos to authenticated;
create table prueba420.resultados (corrida text primary key, res jsonb not null);
create function prueba420.id(k text) returns uuid language sql stable as $$ select id from prueba420.datos where clave = k $$;
grant execute on function prueba420.id(text) to authenticated;

-- Foto de las recepciones existentes (todas las columnas menos el tipo, que la migración traduce).
create table prueba420.filas_antes as
  select id, tipo, to_jsonb(r) - 'tipo' as fila from public.recepciones_planta r;
create table prueba420.tipos_proveedor_antes as select id, recepcion from public.tipos_proveedor;

-- Usuarios: producción registra; gerencia autoriza.
insert into auth.users (email) values ('pro420@reynales.test') returning id as pro \gset
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
insert into auth.users (email) values ('ger420@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
insert into prueba420.datos values ('pro', :'pro'), ('ger', :'ger');

-- Productos: soya con tabla de castigos, soya con tabla de descuentos, soya sin tabla (fórmula sobre la base) y un aditivo.
insert into public.productos (nombre, codigo, tipo_material, prefijo_lote) values ('Soya 420 castigos', 'S-420C', 'materia_prima', 'SCA') returning id as s_cas \gset
insert into public.productos (nombre, codigo, tipo_material, prefijo_lote) values ('Soya 420 descuentos', 'S-420D', 'materia_prima', 'SDE') returning id as s_des \gset
insert into public.productos (nombre, codigo, tipo_material, prefijo_lote) values ('Soya 420 base', 'S-420B', 'materia_prima', 'SBA') returning id as s_bas \gset
insert into public.productos (nombre, codigo, tipo_material) values ('Aditivo 420', 'A-420', 'aditivo') returning id as adi \gset
insert into public.productos (nombre, codigo, tipo_material, prefijo_lote) values ('Soya 420 obligatorio', 'S-420O', 'materia_prima', 'SOB') returning id as s_obl \gset
insert into prueba420.datos values ('s_cas', :'s_cas'), ('s_des', :'s_des'), ('s_bas', :'s_bas'), ('adi', :'adi'), ('s_obl', :'s_obl');

-- Un silo por caso y por corrida (A antes, B después), para que el saldo de una corrida no cambie las alertas de la otra.
do $$
declare
  c text;
  n int;
  v uuid;
begin
  foreach c in array array['A', 'B'] loop
    for n in 1..16 loop
      insert into public.silos (codigo, nombre, tipo, capacidad_kg)
      values ('S420-' || c || '-' || n, 'Silo 420 ' || c || n,
              case when n in (7, 8) then 'almacen' else 'silo' end,
              case when n = 6 then 1000 else 900000 end)
      returning id into v;
      insert into prueba420.datos values ('silo_' || c || '_' || n, v);
    end loop;
  end loop;
end $$;

select id as t_soya from public.tipos_proveedor where recepcion = 'soya' limit 1 \gset
select id as t_adi from public.tipos_proveedor where recepcion = 'aditivo' limit 1 \gset
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_proveedor(null, '{"codigo":"PR-420","nombre":"Productor 420"}', array[:'t_soya']::uuid[]) as prov \gset
select public.guardar_proveedor(null, '{"codigo":"PA-420","nombre":"Aditivos 420"}', array[:'t_adi']::uuid[]) as prov_adi \gset
\set tabla_sc '{"castigos":[{"rubro":"humedad","tramos":[{"desde":13,"relacion":1}],"maximo":25,"obligatorio":true},{"rubro":"impurezas","tramos":[{"desde":1,"relacion":1}],"maximo":15,"obligatorio":true},{"rubro":"danado","tramos":[{"desde":8,"relacion":0.5}],"maximo":25},{"rubro":"inmaduro","tramos":[{"desde":3,"relacion":0.5},{"desde":5,"relacion":1}],"maximo":10},{"rubro":"partido","tramos":[{"desde":15,"relacion":0.25}],"maximo":30},{"rubro":"calor","tramos":[{"desde":0.5,"relacion":1}],"maximo":5}],"lineas":[]}'
select public.guardar_descuentos_recepcion(:'s_cas', :'tabla_sc');
select public.guardar_descuentos_recepcion(:'s_obl',
  '{"castigos":[{"rubro":"humedad","tramos":[{"desde":13,"relacion":1}],"obligatorio":true},{"rubro":"impurezas","tramos":[{"desde":1,"relacion":1}],"obligatorio":true},{"rubro":"danado","tramos":[{"desde":8,"relacion":0.5}],"maximo":25,"obligatorio":true}],"lineas":[]}');
select public.guardar_descuentos_recepcion(:'s_des',
  '{"humedad_tope":18,"impurezas_tope":4,"humedad":[{"desde":13.1,"pct":1},{"desde":14.1,"pct":2.5}],"impurezas":[{"desde":1.1,"pct":0.5},{"desde":2.1,"pct":1.25}],"lineas":[]}');
reset role;
insert into prueba420.datos values ('prov', :'prov'), ('prov_adi', :'prov_adi');

-- El escenario: devuelve {caso: id de la recepción}. Corre como el usuario de producción.
create function prueba420.escenario(c text) returns jsonb language plpgsql as $$
declare
  v jsonb := '{}';
  r uuid;
  base jsonb := jsonb_build_object('proveedor_id', prueba420.id('prov'), 'guia', 'G-420', 'ticket', 'E-420');
  adi jsonb := jsonb_build_object('proveedor_id', prueba420.id('prov_adi'), 'guia', 'GA-420', 'ticket', 'EA-420', 'tipo', 'aditivo',
                                  'producto_id', prueba420.id('adi'));
begin
  -- 1 · Castigos, muestra limpia, aceptar.
  r := public.registrar_entrada_recepcion(base || jsonb_build_object('tipo', 'soya', 'producto_id', prueba420.id('s_cas'),
         'silo_id', prueba420.id('silo_' || c || '_1'), 'placa', '4201-' || c || 'AA', 'bruto_kg', 40120.44, 'humedad_pct', 12.6,
         'impurezas_pct', 0.9, 'decision', 'aceptar'));
  perform public.registrar_salida_recepcion(r, '{"tara_kg": 14310.26, "ticket": "S1", "confirmar_alertas": true}');
  v := v || jsonb_build_object('1_castigos_aceptar', r);
  -- 2 · Castigos con castigo en varios rubros y dañado sobre el máximo: con condición.
  r := public.registrar_entrada_recepcion(base || jsonb_build_object('tipo', 'soya', 'producto_id', prueba420.id('s_cas'),
         'silo_id', prueba420.id('silo_' || c || '_2'), 'placa', '4202-' || c || 'AA', 'bruto_kg', 38950, 'humedad_pct', 16.34,
         'impurezas_pct', 2.4, 'danado_pct', 27, 'inmaduro_pct', 6.2, 'partido_pct', 18, 'calor_pct', 0.8, 'otros_colores_pct', 1,
         'decision', 'condicion', 'autoriza', prueba420.id('ger'), 'motivo', 'Precio rebajado según acuerdo'));
  perform public.registrar_salida_recepcion(r, '{"tara_kg": 13980, "ticket": "S2", "confirmar_alertas": true}');
  v := v || jsonb_build_object('2_castigos_condicion', r);
  -- 3 · Rechazado en la entrada (insectos y moho).
  r := public.registrar_entrada_recepcion(base || jsonb_build_object('tipo', 'soya', 'producto_id', prueba420.id('s_cas'),
         'placa', '4203-' || c || 'AA', 'bruto_kg', 41000, 'humedad_pct', 13.5, 'impurezas_pct', 1.2, 'insectos_vivos', true,
         'olor', 'moho', 'decision', 'rechazar', 'autoriza', prueba420.id('ger'), 'motivo', 'Gorgojo vivo y olor a moho'));
  v := v || jsonb_build_object('3_rechazo_entrada', r);
  -- 4 · Tabla de descuentos del producto (rangos de humedad e impurezas).
  r := public.registrar_entrada_recepcion(base || jsonb_build_object('tipo', 'soya', 'producto_id', prueba420.id('s_des'),
         'silo_id', prueba420.id('silo_' || c || '_4'), 'placa', '4204-' || c || 'AA', 'bruto_kg', 39555.5, 'humedad_pct', 14.2,
         'impurezas_pct', 2.15, 'decision', 'aceptar'));
  perform public.registrar_salida_recepcion(r, '{"tara_kg": 14402.3, "ticket": "S4", "confirmar_alertas": true}');
  v := v || jsonb_build_object('4_tabla_descuentos', r);
  -- 5 · Sin tabla: fórmula sobre la base de configuración (13 % y 1 %).
  r := public.registrar_entrada_recepcion(base || jsonb_build_object('tipo', 'soya', 'producto_id', prueba420.id('s_bas'),
         'silo_id', prueba420.id('silo_' || c || '_5'), 'placa', '4205-' || c || 'AA', 'bruto_kg', 37010, 'humedad_pct', 15.4,
         'impurezas_pct', 3.1, 'danado_pct', 4, 'decision', 'aceptar'));
  perform public.registrar_salida_recepcion(r, '{"tara_kg": 13555, "ticket": "S5", "confirmar_alertas": true}');
  v := v || jsonb_build_object('5_formula_base', r);
  -- 6 · Alertas de la salida: tara baja, neto fuera de lo normal y silo que no alcanza (confirmadas).
  r := public.registrar_entrada_recepcion(base || jsonb_build_object('tipo', 'soya', 'producto_id', prueba420.id('s_bas'),
         'silo_id', prueba420.id('silo_' || c || '_6'), 'placa', '4206-' || c || 'AA', 'bruto_kg', 4000, 'humedad_pct', 12,
         'impurezas_pct', 0.5, 'decision', 'aceptar'));
  perform public.registrar_salida_recepcion(r, '{"tara_kg": 2500, "ticket": "S6", "confirmar_alertas": true}');
  v := v || jsonb_build_object('6_alertas', r);
  -- 7 · Aditivo: humedad sola, entra en cuarentena.
  r := public.registrar_entrada_recepcion(adi || jsonb_build_object('silo_id', prueba420.id('silo_' || c || '_7'),
         'placa', '4207-' || c || 'AA', 'bruto_kg', 1250.6, 'humedad_pct', 9.5));
  perform public.registrar_salida_recepcion(r, '{"tara_kg": 250.2, "ticket": "S7", "confirmar_alertas": true}');
  v := v || jsonb_build_object('7_aditivo', r);
  -- 8 · Aditivo con impurezas y grano dañado.
  r := public.registrar_entrada_recepcion(adi || jsonb_build_object('silo_id', prueba420.id('silo_' || c || '_8'),
         'placa', '4208-' || c || 'AA', 'bruto_kg', 3400, 'humedad_pct', 2.5, 'impurezas_pct', 1.5, 'danado_pct', 3));
  perform public.registrar_salida_recepcion(r, '{"tara_kg": 1100, "ticket": "S8", "confirmar_alertas": true}');
  v := v || jsonb_build_object('8_aditivo_extras', r);
  -- 9 · Aceptado en la entrada, cambiado a «con condición» en planta y cerrado.
  r := public.registrar_entrada_recepcion(base || jsonb_build_object('tipo', 'soya', 'producto_id', prueba420.id('s_cas'),
         'silo_id', prueba420.id('silo_' || c || '_9'), 'placa', '4209-' || c || 'AA', 'bruto_kg', 42000, 'humedad_pct', 13.9,
         'impurezas_pct', 1.6, 'decision', 'aceptar'));
  perform public.cambiar_decision_recepcion(r, 'condicion', 'Acuerdo de precio con el productor');
  perform public.registrar_salida_recepcion(r, '{"tara_kg": 14100, "ticket": "S9", "confirmar_alertas": true}');
  v := v || jsonb_build_object('9_cambio_condicion', r);
  -- 10 · Cambiado a «rechazar» con el camión en planta.
  r := public.registrar_entrada_recepcion(base || jsonb_build_object('tipo', 'soya', 'producto_id', prueba420.id('s_cas'),
         'silo_id', prueba420.id('silo_' || c || '_10'), 'placa', '4210-' || c || 'AA', 'bruto_kg', 40500, 'humedad_pct', 12.1,
         'impurezas_pct', 0.7, 'decision', 'aceptar'));
  perform public.cambiar_decision_recepcion(r, 'rechazar', 'El productor retira la carga');
  v := v || jsonb_build_object('10_cambio_rechazo', r);
  -- 11 · Recepción antigua en un solo paso (registrar_recepcion), sin tabla.
  r := public.registrar_recepcion(jsonb_build_object('tipo', 'soya', 'proveedor_id', prueba420.id('prov'), 'producto_id', prueba420.id('s_bas'),
         'silo_id', prueba420.id('silo_' || c || '_11'), 'placa', '4211-' || c || 'AA', 'bruto_kg', 30000.04, 'tara_kg', 12000,
         'humedad_pct', 14, 'impurezas_pct', 2));
  v := v || jsonb_build_object('11_un_paso', r);
  -- 12 · Entrada sin tipo: la soya era el tipo por omisión (ahora sale del producto).
  r := public.registrar_entrada_recepcion(base || jsonb_build_object('producto_id', prueba420.id('s_des'),
         'silo_id', prueba420.id('silo_' || c || '_12'), 'placa', '4212-' || c || 'AA', 'bruto_kg', 36000, 'humedad_pct', 13.05,
         'impurezas_pct', 1.1, 'decision', 'aceptar'));
  perform public.registrar_salida_recepcion(r, '{"tara_kg": 12000, "ticket": "S12", "confirmar_alertas": true}');
  v := v || jsonb_build_object('12_sin_tipo', r);
  -- 13 · La misma placa tres veces: la tercera tara se aleja de la habitual (alerta «tara habitual», confirmada).
  r := public.registrar_entrada_recepcion(base || jsonb_build_object('tipo', 'soya', 'producto_id', prueba420.id('s_bas'),
         'silo_id', prueba420.id('silo_' || c || '_13'), 'placa', '4213-' || c || 'AA', 'bruto_kg', 38000, 'humedad_pct', 12.5,
         'impurezas_pct', 0.8, 'decision', 'aceptar'));
  perform public.registrar_salida_recepcion(r, '{"tara_kg": 14000, "ticket": "S13a", "confirmar_alertas": true}');
  v := v || jsonb_build_object('13_tara_habitual_1', r);
  r := public.registrar_entrada_recepcion(base || jsonb_build_object('tipo', 'soya', 'producto_id', prueba420.id('s_bas'),
         'silo_id', prueba420.id('silo_' || c || '_14'), 'placa', '4213-' || c || 'AA', 'bruto_kg', 38500, 'humedad_pct', 12.8,
         'impurezas_pct', 0.9, 'decision', 'aceptar'));
  perform public.registrar_salida_recepcion(r, '{"tara_kg": 14100, "ticket": "S13b", "confirmar_alertas": true}');
  v := v || jsonb_build_object('13_tara_habitual_2', r);
  r := public.registrar_entrada_recepcion(base || jsonb_build_object('tipo', 'soya', 'producto_id', prueba420.id('s_bas'),
         'silo_id', prueba420.id('silo_' || c || '_15'), 'placa', '4213-' || c || 'AA', 'bruto_kg', 41000, 'humedad_pct', 13.2,
         'impurezas_pct', 1.1, 'decision', 'aceptar'));
  perform public.registrar_salida_recepcion(r, '{"tara_kg": 18000, "ticket": "S13c", "confirmar_alertas": true}');
  v := v || jsonb_build_object('13_tara_habitual_3', r);
  return v;
end $$;
grant execute on function prueba420.escenario(text) to authenticated;

-- Rechazos de validación: el mensaje con que se rechaza cada entrada (o «ok» y lo guardado si se acepta).
-- Cada intento corre en su propio bloque: un rechazo no deja nada.
create function prueba420.intento(p jsonb) returns text language plpgsql as $$
declare
  r uuid;
begin
  r := public.registrar_entrada_recepcion(p);
  return (select format('ok: humedad %s, impurezas %s', humedad_pct, impurezas_pct) from public.recepciones_planta where id = r);
exception when others then
  return sqlerrm;
end $$;
create function prueba420.rechazos(c text) returns jsonb language plpgsql as $$
declare
  base jsonb := jsonb_build_object('tipo', 'soya', 'proveedor_id', prueba420.id('prov'), 'guia', 'G-420', 'ticket', 'E-420',
                                   'producto_id', prueba420.id('s_cas'), 'silo_id', prueba420.id('silo_' || c || '_16'),
                                   'bruto_kg', 40000, 'humedad_pct', 12, 'impurezas_pct', 1, 'decision', 'aceptar');
begin
  return jsonb_build_object(
    'humedad_4_9', prueba420.intento(base || jsonb_build_object('placa', '4291-' || c || 'AA', 'humedad_pct', 4.9)),
    'impurezas_vacias', prueba420.intento((base - 'impurezas_pct') || jsonb_build_object('placa', '4292-' || c || 'AA')),
    'impurezas_20_5', prueba420.intento(base || jsonb_build_object('placa', '4293-' || c || 'AA', 'impurezas_pct', 20.5)),
    'castigo_obligatorio_falta', prueba420.intento(base || jsonb_build_object('placa', '4294-' || c || 'AA', 'producto_id', prueba420.id('s_obl'))),
    'aceptar_con_problemas', prueba420.intento(base || jsonb_build_object('placa', '4295-' || c || 'AA', 'danado_pct', 27)),
    'danado_100_04', prueba420.intento(base || jsonb_build_object('placa', '4296-' || c || 'AA', 'danado_pct', 100.04)),
    'partido_menos_1', prueba420.intento(base || jsonb_build_object('placa', '4297-' || c || 'AA', 'partido_pct', -1)),
    'humedad_30_04_redondea', prueba420.intento(base || jsonb_build_object('placa', '4298-' || c || 'AA', 'producto_id', prueba420.id('s_bas'),
                                   'humedad_pct', 30.04, 'impurezas_pct', 20.04, 'decision', 'rechazar', 'autoriza', prueba420.id('ger'),
                                   'motivo', 'Muestra fuera de norma'))
  );
end $$;
grant execute on function prueba420.intento(jsonb), prueba420.rechazos(text) to authenticated;

-- Rechazos de la tabla de castigos de la soya (y del aditivo): el mensaje de cada tabla que no se guarda.
create function prueba420.error_tabla(p_producto uuid, p_datos jsonb) returns text language plpgsql as $$
begin
  perform public.guardar_descuentos_recepcion(p_producto, p_datos);
  return 'ok';
exception when others then
  return sqlerrm;
end $$;
create function prueba420.errores_tabla() returns jsonb language plpgsql as $$
declare
  t jsonb := '{"castigos":[{"rubro":"humedad","tramos":[{"desde":13,"relacion":1}],"maximo":25,"obligatorio":true},{"rubro":"impurezas","tramos":[{"desde":1,"relacion":1}],"maximo":15,"obligatorio":true},{"rubro":"danado","tramos":[{"desde":8,"relacion":0.5}],"maximo":25}],"lineas":[]}';
begin
  return jsonb_build_object(
    'desde_101', prueba420.error_tabla(prueba420.id('s_cas'), jsonb_set(t, '{castigos,0,tramos,0,desde}', '101')),
    'desde_menos_1', prueba420.error_tabla(prueba420.id('s_cas'), jsonb_set(t, '{castigos,2,tramos,0,desde}', '-1')),
    'maximo_101', prueba420.error_tabla(prueba420.id('s_cas'), jsonb_set(t, '{castigos,2,maximo}', '101')),
    'maximo_bajo_tolerancia', prueba420.error_tabla(prueba420.id('s_cas'), jsonb_set(t, '{castigos,2,maximo}', '8')),
    'relacion_11', prueba420.error_tabla(prueba420.id('s_cas'), jsonb_set(t, '{castigos,2,tramos,0,relacion}', '11')),
    'tramos_desordenados', prueba420.error_tabla(prueba420.id('s_cas'), jsonb_set(t, '{castigos,2,tramos}', '[{"desde":8,"relacion":0.5},{"desde":5,"relacion":1}]')),
    'rubro_repetido', prueba420.error_tabla(prueba420.id('s_cas'), jsonb_set(t, '{castigos,2,rubro}', '"humedad"')),
    'sin_impurezas', prueba420.error_tabla(prueba420.id('s_cas'), jsonb_set(t, '{castigos,1,rubro}', '"partido"')),
    'aditivo_con_castigos', prueba420.error_tabla(prueba420.id('adi'), t));
end $$;
grant execute on function prueba420.error_tabla(uuid, jsonb), prueba420.errores_tabla() to authenticated;
create table prueba420.castigos_antes as
  select producto_id, rubro, tramos::text as tramos, maximo::text as maximo, obligatorio from public.castigos_recepcion
   where producto_id in (prueba420.id('s_cas'), prueba420.id('s_obl'));

-- Lo que se compara de cada recepción: pesos, muestra, descuentos, grado, decisión, alertas (su tipo), estado y su lote.
create function prueba420.resultado(p_id uuid) returns jsonb language sql stable as $$
  select jsonb_build_object(
    'estado', r.estado, 'bruto', r.bruto_kg, 'tara', r.tara_kg, 'neto', r.neto_kg,
    'humedad', r.humedad_pct, 'impurezas', r.impurezas_pct, 'danado', r.danado_pct, 'inmaduro', r.inmaduro_pct,
    'partido', r.partido_pct, 'calor', r.calor_pct, 'otros_colores', r.otros_colores_pct, 'enfermedades', r.enfermedades_pct,
    'olor', r.olor, 'insectos', r.insectos_vivos, 'humedad_base', r.humedad_base, 'impurezas_base', r.impurezas_base,
    'descuento_kg', r.descuento_kg, 'descuento_humedad_pct', r.descuento_humedad_pct, 'descuento_impurezas_pct', r.descuento_impurezas_pct,
    'version_descuentos', r.descuentos_version_id, 'grado', r.grado, 'castigos', r.castigos, 'problemas', r.problemas,
    'decision', r.decision, 'decision_momento', r.decision_momento, 'decision_motivo', r.decision_motivo,
    'decision_autoriza', r.decision_autoriza, 'producto', r.producto_id, 'proveedor', r.proveedor_id,
    'con_silo', r.silo_id is not null, 'guia', r.guia, 'ticket_entrada', r.ticket_entrada, 'ticket_salida', r.ticket_salida,
    'alertas', (select coalesce(jsonb_agg(a ->> 'tipo' order by o), '[]') from jsonb_array_elements(r.alertas_salida) with ordinality x (a, o)),
    'lote', (select jsonb_build_object('kg', l.kg_producidos, 'saldo', l.saldo_kg, 'estado', l.estado, 'clase', l.clase,
                                       'presentacion', l.presentacion, 'origen', l.origen, 'producto', l.producto_id)
               from public.lotes_producidos l where l.id = r.lote_id),
    'movimientos', (select coalesce(jsonb_agg(jsonb_build_object('tipo', m.tipo, 'kg', m.kg) order by m.creado_en, m.tipo), '[]')
                      from public.movimientos_lote m where m.lote_id = r.lote_id),
    'historial', (select coalesce(jsonb_agg(jsonb_build_object('decision', d.decision, 'momento', d.momento, 'motivo', d.motivo,
                                                               'cambio_motivo', d.cambio_motivo) order by d.registrado_en, d.momento), '[]')
                    from public.recepciones_decisiones d where d.recepcion_id = r.id))
  from public.recepciones_planta r where r.id = p_id
$$;

-- Corrida A: con las funciones de hoy (antes de la migración).
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select prueba420.escenario('A') as ids \gset
select prueba420.rechazos('A') as rechazos \gset
select prueba420.errores_tabla() as errores_tabla \gset
reset role;
insert into prueba420.resultados values ('A_rechazos', :'rechazos'), ('A_errores_tabla', :'errores_tabla');
insert into prueba420.resultados
select 'A', jsonb_object_agg(k, prueba420.resultado(v::uuid)) from jsonb_each_text(:'ids') e (k, v);
insert into prueba420.resultados values ('A_tipos', (select jsonb_object_agg(k, (select tipo from public.recepciones_planta where id = v::uuid))
                                                     from jsonb_each_text(:'ids') e (k, v)));
do $$
begin
  if (select count(*) from jsonb_object_keys((select res from prueba420.resultados where corrida = 'A'))) <> 15 then
    raise exception 'FALLÓ: el escenario A no registró los 15 casos';
  end if;
  -- El escenario de verdad prueba la alerta de tara habitual y los rechazos.
  if not ((select res from prueba420.resultados where corrida = 'A') #> '{13_tara_habitual_3,alertas}' ? 'tara_habitual')
     or ((select res from prueba420.resultados where corrida = 'A') #> '{13_tara_habitual_2,alertas}' ? 'tara_habitual') then
    raise exception 'FALLÓ: la tercera tara de la placa debía dar la alerta de tara habitual (y la segunda no)';
  end if;
  if exists (select 1 from jsonb_each_text((select res from prueba420.resultados where corrida = 'A_errores_tabla')) e (k, v) where v = 'ok') then
    raise exception 'FALLÓ: cada tabla de castigos no válida debía rechazarse: %', (select res from prueba420.resultados where corrida = 'A_errores_tabla');
  end if;
  if exists (select 1 from jsonb_each_text((select res from prueba420.resultados where corrida = 'A_rechazos')) e (k, v)
              where (k = 'humedad_30_04_redondea') <> (v like 'ok:%')) then
    raise exception 'FALLÓ: cada rechazo de validación debía rechazarse (y 30,04 %% de humedad aceptarse como 30,0 %%): %',
      (select res from prueba420.resultados where corrida = 'A_rechazos');
  end if;
  raise notice 'ok - escenario A registrado con las funciones de hoy';
end $$;

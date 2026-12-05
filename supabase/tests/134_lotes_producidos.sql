-- Almacén · Fase B1: lotes producidos, saldo, ajustes y perfil «produccion».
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
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text), pg_temp.como(uuid) to authenticated, anon;

insert into auth.users (email) values ('pro134@reynales.test') returning id as pro \gset
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
insert into auth.users (email) values ('com134@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
insert into auth.users (email) values ('alm134@reynales.test') returning id as alm \gset
update public.usuarios set activo = true, perfiles = '{almacen}' where id = :'alm';
insert into auth.users (email) values ('adm134@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';

select pg_temp.verificar((select perfiles = '{produccion}' and rol = 'gerencia' from public.usuarios where id = :'pro'),
  'perfil produccion válido; su rol de base es de solo lectura');
select pg_temp.verificar(public.normalizar_perfiles('{gerencia,produccion,almacen}') = '{almacen,produccion,gerencia}', 'orden de perfiles con produccion');

insert into public.productos (nombre, vida_util_dias) values ('Soya en grano 134', 180) returning id as soy \gset
select id as har from public.productos where nombre = 'Harina Integral' \gset
update public.productos set vida_util_dias = 90, prefijo_lote = 'HIS' where id = :'har';

set role authenticated;

-- Permisos
select pg_temp.como(:'com');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_lote_producido('{"producto_id":"%s","presentacion":"saco_50","unidades":10}')$$, :'har')) like 'Solo producción%', 'comercial no registra lotes');
select pg_temp.verificar((select count(*) from public.lotes_producidos) = 0, 'comercial ve el inventario (vacío)');
select pg_temp.verificar(pg_temp.error_de($$insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, kg_producidos) select id, 'X1', current_date, 'granel', 1 from public.productos limit 1$$) is not null, 'nadie escribe la tabla directamente');

-- Registro por producción con número sugerido
select pg_temp.como(:'pro');
select public.registrar_lote_producido(jsonb_build_object('producto_id', :'har', 'presentacion', 'saco_50', 'unidades', 580,
  'fecha_produccion', '2026-12-01', 'nave', 'Nave 1')) as l1 \gset
select pg_temp.verificar((select codigo = 'HIS-0112-01' from public.lotes_producidos where id = :'l1'), 'número sugerido con prefijo y fecha: HIS-0112-01');
select pg_temp.verificar((select estado = 'en_produccion' and origen = 'produccion' and kg_producidos = 29000 and saldo_unidades = 580 and saldo_kg = 29000
  and vence = date '2027-03-01' from public.lotes_producidos where id = :'l1'), 'lote nuevo: en producción, saldo 580 sacos / 29.000 kg, vence a los 90 días');
select public.registrar_lote_producido(jsonb_build_object('producto_id', :'har', 'presentacion', 'saco_50', 'unidades', 100,
  'fecha_produccion', '2026-12-01')) as l2 \gset
select pg_temp.verificar((select codigo = 'HIS-0112-02' from public.lotes_producidos where id = :'l2'), 'segundo lote del día: HIS-0112-02');
select pg_temp.verificar(public.sugerir_codigo_lote(:'soy', '2026-11-26') = 'SG-2611-01', 'sin prefijo: iniciales del nombre (Soya en grano → SG)');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_lote_producido('{"producto_id":"%s","codigo":"his-0112-01","presentacion":"saco_50","unidades":5}')$$, :'har')) like 'Ya existe el lote HIS-0112-01%', 'no repite número de lote del mismo producto (en mayúsculas)');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_lote_producido('{"producto_id":"%s","presentacion":"saco_50","unidades":5,"fecha_produccion":"2099-01-01"}')$$, :'har')) like '%futura%', 'fecha futura rechazada');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_lote_producido('{"producto_id":"%s","presentacion":"saco_50"}')$$, :'har')) like 'Escriba cuántos%', 'sacos obligatorios');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_lote_producido('{"producto_id":"%s","presentacion":"granel"}')$$, :'soy')) like 'Escriba los kg%', 'granel exige kg');

-- Inventario inicial (almacén) en granel
select pg_temp.como(:'alm');
select public.registrar_lote_producido(jsonb_build_object('producto_id', :'soy', 'codigo', 'SOY-2611-04', 'presentacion', 'granel', 'kg', 32000,
  'fecha_produccion', '2026-11-26', 'inicial', true)) as l3 \gset
select pg_temp.verificar((select estado = 'liberado' and origen = 'inventario_inicial' and saldo_unidades is null and saldo_kg = 32000
  from public.lotes_producidos where id = :'l3'), 'inventario inicial entra liberado, granel sin unidades');
select pg_temp.verificar((select tipo from public.movimientos_lote where lote_id = :'l3') = 'inventario_inicial', 'movimiento de inventario inicial');

-- Ajustes
select pg_temp.verificar(pg_temp.error_de(format($$select public.ajustar_lote('%s', -3, 'rotura', 'no')$$, :'l1')) like 'Escriba el motivo%', 'ajuste exige motivo');
select pg_temp.verificar(pg_temp.error_de(format($$select public.ajustar_lote('%s', -3, 'robo', 'sacos rotos')$$, :'l1')) like 'Elija el tipo%', 'tipo de ajuste válido');
select pg_temp.verificar(pg_temp.error_de(format($$select public.ajustar_lote('%s', -1.5, 'rotura', 'sacos rotos')$$, :'l1')) like '%enteros%', 'sacos enteros');
select public.ajustar_lote(:'l1', -3, 'rotura', 'Sacos rotos en el apilado');
select pg_temp.verificar((select saldo_unidades = 577 and saldo_kg = 28850 from public.lotes_producidos where id = :'l1'), 'ajuste −3 sacos: saldo 577 / 28.850 kg');
select pg_temp.verificar(pg_temp.error_de(format($$select public.ajustar_lote('%s', -600, 'conteo', 'conteo físico')$$, :'l1')) like '%negativo%577 unidades%', 'el saldo no queda negativo');
select public.ajustar_lote(:'l3', -120.5, 'merma', 'Merma por humedad');
select pg_temp.verificar((select saldo_kg = 31879.5 from public.lotes_producidos where id = :'l3'), 'ajuste en granel por kg');
select pg_temp.verificar((select count(*) from public.movimientos_lote where lote_id = :'l1') = 2, 'movimientos: producción + ajuste');
select pg_temp.verificar(pg_temp.error_de(format($$delete from public.movimientos_lote where lote_id = '%s'$$, :'l1')) is not null
  or (select count(*) from public.movimientos_lote where lote_id = :'l1') = 2, 'los movimientos no se borran');

-- Corrección
select public.corregir_lote_producido(:'l2', '{"codigo":"HIS-0112-09","fecha_produccion":"2026-11-30","nave":"Nave 3"}');
select pg_temp.verificar((select codigo = 'HIS-0112-09' and vence = date '2027-02-28' and nave = 'Nave 3' from public.lotes_producidos where id = :'l2'),
  'corrección de número, fecha (recalcula vencimiento) y nave');
select pg_temp.verificar(pg_temp.error_de(format($$select public.corregir_lote_producido('%s', '{"codigo":"HIS-0112-01"}')$$, :'l2')) like 'Ya existe%', 'corrección no duplica número');
select pg_temp.como(:'com');
select pg_temp.verificar(pg_temp.error_de(format($$select public.ajustar_lote('%s', -1, 'rotura', 'sacos rotos')$$, :'l1')) like 'Solo producción%', 'comercial no ajusta');

-- Perfil en la ficha de usuarios
select pg_temp.como(:'adm');
select public.guardar_personal(:'alm', 'Almacén 134', '{almacen,produccion}'::text[], true);
select pg_temp.verificar((select perfiles = '{almacen,produccion}' from public.usuarios where id = :'alm'), 'el administrador asigna el perfil produccion');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_personal('%s', 'X', '{bodega}'::text[], true)$$, :'alm')) like 'Elija un perfil válido%', 'perfil desconocido rechazado');

reset role;
select set_config('request.jwt.claims', '', false);
delete from public.lotes_producidos where producto_id in (:'har', :'soy');
delete from public.productos where id = :'soy';
update public.productos set vida_util_dias = null, prefijo_lote = null where id = :'har';

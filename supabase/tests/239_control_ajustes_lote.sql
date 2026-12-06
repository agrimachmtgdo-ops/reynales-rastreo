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
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text) to authenticated, anon;

insert into auth.users (email) values ('adm239@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('ger239@reynales.test') returning id as ger \gset
insert into auth.users (email) values ('pro239@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('com239@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';

insert into public.productos (nombre, tipo_material, prefijo_lote, vida_util_dias) values ('Soya 239 C-2', 'terminado', 'SQ', 180) returning id as prod \gset
-- Lote como SG-0112-01 C-2: 909 sacos, 45.450 kg → límite 909 kg (2 %).
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, estado, origen, unidades_producidas, kg_producidos)
values (:'prod', 'SQ-239-01', current_date, current_date + 180, 'saco_50', 'liberado', 'inventario_inicial', 909, 45450) returning id as lote \gset
insert into public.movimientos_lote (lote_id, tipo, unidades, kg) values (:'lote', 'inventario_inicial', 909, 45450) returning id as m_ini \gset
insert into public.movimientos_lote (lote_id, tipo, unidades, kg) values (:'lote', 'devolucion', 1, 50) returning id as m_dev \gset

select pg_temp.verificar(public.limite_ajuste_lote(45450) = 909 and public.limite_ajuste_lote(100000) = 1000, 'límite: 1.000 kg o el 2 %, lo que sea menor');
select pg_temp.verificar(not has_table_privilege('anon', 'public.ajustes_lote_solicitudes', 'select'), 'anon no ve las solicitudes');
select pg_temp.verificar(not has_function_privilege('anon', 'public.aprobar_ajuste_lote(uuid)', 'execute'), 'anon no aprueba');

-- ── Producción ajusta ─────────────────────────────────────────────────────────────────────
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((public.ajustar_lote(:'lote', -5, 'merma', 'Sacos rotos al estibar') ->> 'estado') = 'aplicado', 'bajo el límite entra directo');
select id as m_merma from public.movimientos_lote where lote_id = :'lote' and tipo = 'ajuste' and motivo_tipo = 'merma' \gset
select pg_temp.verificar((select saldo_unidades = 905 and saldo_kg = 45250 from public.lotes_producidos where id = :'lote'), 'saldo 905 sacos');
select pg_temp.verificar(pg_temp.error_de(format('select public.ajustar_lote(%L, 2, %L, %L)', :'lote', 'merma', 'Aparecieron sacos')) like 'Solo un conteo físico o un reproceso%', 'sumar con merma no se permite');
select pg_temp.verificar(pg_temp.error_de(format('select public.ajustar_lote(%L, -1, %L, %L)', :'lote', 'rotura', 'roto')) like '%al menos 10 letras%', 'motivo corto no se acepta');
select pg_temp.verificar((public.ajustar_lote(:'lote', 2, 'conteo', 'Conteo físico de la nave 2') ->> 'estado') = 'aplicado', 'sumar por conteo sí');
-- Sobre el límite: −36 sacos = 1.800 kg > 909 kg.
select (public.ajustar_lote(:'lote', -36, 'conteo', 'Conteo físico L0: 871 sacos')) ->> 'solicitud' as sol1 \gset
select pg_temp.verificar(:'sol1' is not null, 'sobre el límite queda pendiente');
select pg_temp.verificar((select saldo_unidades = 907 from public.lotes_producidos where id = :'lote'), 'pendiente no mueve el saldo');
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_ajuste_lote(%L)', :'sol1')) like 'Solo gerencia o el administrador%', 'producción no aprueba');
select pg_temp.verificar(pg_temp.error_de(format('select public.corregir_movimiento_lote(%L, %L)', :'m_dev', 'La devolución estaba mal')) like 'Este movimiento no se corrige aquí%', 'una devolución no se corrige aquí');
select pg_temp.verificar(pg_temp.error_de(format('select public.corregir_movimiento_lote(%L, %L)', :'m_ini', 'Inventario inicial equivocado')) like '%saldo en negativo%', 'no se anula lo que ya salió');
select pg_temp.verificar((public.corregir_movimiento_lote(:'m_merma', 'Eran sacos del lote C-3') ->> 'estado') = 'aplicado', 'corregir la merma de 250 kg');
select pg_temp.verificar((select saldo_unidades = 912 from public.lotes_producidos where id = :'lote'), 'la corrección devuelve los 5 sacos');
select pg_temp.verificar(pg_temp.error_de(format('select public.corregir_movimiento_lote(%L, %L)', :'m_merma', 'Otra vez la misma merma')) = 'Ese movimiento ya fue corregido.', 'cada movimiento se corrige una vez');
reset role;

select public.alarmas_sincronizar() \g /dev/null
select pg_temp.verificar((select nivel = 'decidir' and enlace = '/lotes/ajustes' from public.alarmas where tipo = 'ajuste_lote_por_aprobar' and ref_id = :'sol1' and estado = 'abierta'), 'alarma «Ajuste de lote por aprobar»');

-- ── Comercial no ajusta ───────────────────────────────────────────────────────────────────
select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.ajustar_lote(%L, -1, %L, %L)', :'lote', 'merma', 'Saco roto en la nave')) like 'Solo producción%', 'comercial no ajusta');
reset role;

-- ── Gerencia aprueba ──────────────────────────────────────────────────────────────────────
select set_config('request.jwt.claims', json_build_object('sub', :'ger', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((public.aprobar_ajuste_lote(:'sol1') ->> 'estado') = 'aprobada', 'gerencia aprueba');
select pg_temp.verificar((select saldo_unidades = 876 from public.lotes_producidos where id = :'lote'), 'al aprobar baja el saldo 36 sacos');
select pg_temp.verificar((select registrado_por = :'pro' and aprobado_por = :'ger' from public.movimientos_lote m
                           join public.ajustes_lote_solicitudes s on s.movimiento_id = m.id where s.id = :'sol1'), 'el movimiento guarda quién pidió y quién aprobó');
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_ajuste_lote(%L)', :'sol1')) = 'Esa solicitud ya fue resuelta.', 'no se aprueba dos veces');
reset role;
select public.alarmas_sincronizar() \g /dev/null
select pg_temp.verificar(not exists (select 1 from public.alarmas where tipo = 'ajuste_lote_por_aprobar' and ref_id = :'sol1' and estado <> 'resuelta'), 'la alarma se cierra al aprobar');

-- ── Corrección sobre el límite y rechazo ──────────────────────────────────────────────────
select movimiento_id as m_aprob from public.ajustes_lote_solicitudes where id = :'sol1' \gset
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select (public.corregir_movimiento_lote(:'m_aprob', 'El conteo de ayer estaba mal')) ->> 'solicitud' as sol2 \gset
select pg_temp.verificar(:'sol2' is not null, 'corrección de 1.800 kg queda pendiente');
select pg_temp.verificar(pg_temp.error_de(format('select public.corregir_movimiento_lote(%L, %L)', :'m_aprob', 'Otra vez el mismo conteo')) like 'Ya hay una corrección%', 'no dos correcciones pendientes del mismo');
select (public.ajustar_lote(:'lote', -30, 'muestra', 'Muestras para el cliente')) ->> 'solicitud' as sol3 \gset
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((public.aprobar_ajuste_lote(:'sol2') ->> 'estado') = 'aprobada', 'el administrador aprueba la corrección');
select pg_temp.verificar((select saldo_unidades = 912 and exists (select 1 from public.movimientos_lote where corrige_id = :'m_aprob' and tipo = 'correccion' and aprobado_por = :'adm')
                            from public.lotes_producidos where id = :'lote'), 'la corrección aprobada devuelve los 36 sacos');
select pg_temp.verificar(pg_temp.error_de(format('select public.rechazar_ajuste_lote(%L, %L)', :'sol3', 'no')) like '%al menos 5 letras%', 'rechazo pide motivo');
select public.rechazar_ajuste_lote(:'sol3', 'No se sacaron muestras') \g /dev/null
select pg_temp.verificar((select estado = 'rechazada' and nota is not null from public.ajustes_lote_solicitudes where id = :'sol3')
  and (select saldo_unidades = 912 from public.lotes_producidos where id = :'lote'), 'rechazado no mueve el saldo');
reset role;
select pg_temp.verificar((select saldo_kg = 45600 and saldo_unidades = 912 from public.lotes_producidos where id = :'lote'), 'saldo final cuadra (909 + 1 + 2 = 912 sacos)');

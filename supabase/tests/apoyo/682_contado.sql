-- Personas, planta, cuenta y ventas al contado inventadas para las pruebas 682 a 684. Continúa la transacción que abre 666_base.
\ir 666_base.sql
insert into auth.users (email) values ('gg682@prueba.test') returning id as gg \gset
insert into auth.users (email) values ('con682@prueba.test') returning id as con \gset
update public.usuarios set activo = true, perfiles = '{gerencia}', nombre = 'Gerente de prueba' where id = :'gg';
update public.usuarios set activo = true, perfiles = '{tesoreria}' where id = :'con';
delete from public.erp_cargos;
insert into public.erp_cargos (usuario_id, cargo) values (:'gg', 'gerente_general'), (:'con', 'contadora');
insert into public.cuentas_bancarias (banco, moneda, tipo, clase, ultimos4) values ('Banco 682', 'BOB', 'corriente', 'banco', '0682') returning id as bs \gset
insert into public.terceros (nombre, documento) values ('Cliente local 682', '6820001') returning id as ter \gset
insert into public.terceros (nombre, documento) values ('Cliente local 682 B', '6820002') returning id as terb \gset
select id as yac from public.unidades_negocio where nombre = 'Yacuiba' \gset
-- Una nota de sacos a 50 Bs cada uno.
create function pg_temp.nota(p_ter uuid, p_yac uuid, p_prod uuid, p_num int, p_sacos int, p_forma text default 'contado') returns uuid language plpgsql as $$
declare n uuid;
begin
  insert into public.vl_notas (codigo, numero, unidad_id, tercero_id, modalidad, forma_pago, plazo_dias, estado, fecha, total_lista, total)
  values ('NV-T-' || p_num, p_num, p_yac, p_ter, 'retiro', p_forma, case p_forma when 'credito' then 30 else 0 end, 'por_cobrar', public.erp__hoy(), p_sacos * 50, p_sacos * 50) returning id into n;
  insert into public.vl_lineas (nota_id, orden, producto_id, presentacion, kg_unidad, sacos, precio_lista, precio, descuento_pct, importe) values (n, 1, p_prod, 'saco_50', 50, p_sacos, 50, 50, 0, p_sacos * 50);
  if p_forma = 'credito' then update public.vl_notas set estado = 'lista' where id = n; perform public.vl__facturar(n); end if;
  return n;
end $$;
create function pg_temp.cobrar(p_nota uuid, p_cuenta uuid) returns uuid language sql as $$ select public.vl_cobrar(p_nota, jsonb_build_object('medio', 'transferencia', 'cuenta_id', p_cuenta, 'referencia', 'OP-682')) $$;
create function pg_temp.vl_carga(p_nota uuid, p_lote uuid, p_mas jsonb default '{}') returns void language sql as $$
  select public.vl_cargar(p_nota, (select jsonb_agg(jsonb_build_object('linea_id', l.id, 'lote_id', p_lote, 'sacos', l.sacos) || p_mas) from public.vl_lineas l where l.nota_id = p_nota)) $$;
-- Un cobro nuevo del cliente por Cobros del ERP: lo registra administración y lo confirma el Gerente General.
create function pg_temp.cobro_nuevo(p_ter uuid, p_cuenta uuid, p_monto numeric, p_con uuid, p_gg uuid, p_venta uuid default null, p_confirma boolean default true) returns uuid language plpgsql as $$
declare k uuid;
begin
  perform pg_temp.como(p_con);
  k := public.erp_cobro_registrar(jsonb_build_object('tipo', case when p_venta is null then 'cobro' else 'anticipo' end, 'tercero_id', p_ter, 'venta_id', p_venta, 'recibido', p_monto, 'medio', 'transferencia', 'cuenta_id', p_cuenta, 'referencia', 'OP nueva'));
  perform pg_temp.como(p_gg);
  if p_confirma then perform public.erp_cobro_confirmar(k); end if;
  return k;
end $$;

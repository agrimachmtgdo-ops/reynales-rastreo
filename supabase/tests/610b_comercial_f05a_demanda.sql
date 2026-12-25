-- F05-A. Datos sintéticos y verificación del cálculo agregado publicado al plan.
\set QUIET on
\pset tuples_only on
\pset format unaligned
begin;
create function pg_temp.verificar(cond boolean, msg text) returns void language plpgsql as $$
begin
  if cond is not true then raise exception 'FALLÓ: %', msg; end if;
  raise notice 'ok - %', msg;
end $$;
create function pg_temp.error_de(sql text) returns text language plpgsql as $$
begin
  execute sql; return null;
exception when others then return sqlstate || ' ' || sqlerrm;
end $$;
create function pg_temp.como(u uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true)
$$;
insert into auth.users (email) values ('control610@ficticio.test') returning id as adm \gset
update public.usuarios set activo=true, perfiles='{administrador}' where id=:'adm';
insert into public.clientes(razon_social,pais,nit_ruc) values('Control 610','BO','6100088') returning id as cli,tercero_id as ter \gset
insert into public.productos(nombre,presentacion,se_planifica,capacidad_kg_dia) values('Producto 610','Sacos de 50 kg',true,50000) returning id as prod \gset
select id as dst from public.ubicaciones where tipo='destino' limit 1 \gset
create function pg_temp.pedido(p_cli uuid, p_prod uuid, p_dst uuid, p_t numeric) returns uuid language sql as $$
  insert into public.pedidos (cliente_id, producto, producto_id, destino_id, incoterm, estado, toneladas, entrega_hasta, confirmado_en, presentacion)
  values (p_cli, 'x', p_prod, p_dst, 'DAP', 'confirmado', p_t, public.erp__hoy() + 5, now(), 'saco_50') returning id
$$;
create function pg_temp.nota(p_ter uuid, p_prod uuid, p_sacos int, p_estado text, p_num bigint) returns uuid language plpgsql as $$
declare v uuid;
begin
  insert into public.vl_notas (unidad_id, numero, codigo, fecha, tercero_id, modalidad, forma_pago, total_lista, total, estado)
  select id, p_num, 'NV-T610-' || p_num, public.erp__hoy(), p_ter, 'retiro', 'contado', p_sacos * 100, p_sacos * 100, p_estado from public.unidades_negocio where nombre = 'Yacuiba' returning id into v;
  insert into public.vl_lineas (nota_id, orden, producto_id, presentacion, kg_unidad, sacos, precio_lista, precio, descuento_pct, importe) values (v, 1, p_prod, 'saco_50', 50, p_sacos, 100, 100, 0, p_sacos * 100);
  return v;
end $$;

select pg_temp.como(:'adm');
select pg_temp.verificar(not has_function_privilege('anon','public.f05a__compromisos()','execute')
 and not has_function_privilege('authenticated','public.f05a__compromisos()','execute'),'orígenes privados');
select pg_temp.pedido(:'cli',:'prod',:'dst',41) as cerrado \gset
insert into public.programa_envios(pedido_id,numero,toneladas,fecha_carga_planificada,entrega_vigente,estado)
 values(:'cerrado',1,41,current_date,current_date+1,'en_curso');
update public.pedidos set estado='cumplido',cerrado_en=now(),cerrado_por=:'adm',cierre_motivo='otro',cierre_nota='Prueba de cierre' where id=:'cerrado';
select pg_temp.pedido(:'cli',:'prod',:'dst',60) as vigente \gset
insert into public.programa_envios(pedido_id,numero,toneladas,fecha_carga_planificada,entrega_vigente,estado)
 values(:'vigente',1,40,current_date,current_date+1,'pendiente');
select pg_temp.nota(:'ter',:'prod',140,'lista',61034) as nv \gset
insert into public.vl_lineas(nota_id,orden,producto_id,presentacion,kg_unidad,sacos,precio_lista,precio,descuento_pct,importe)
 values(:'nv',2,:'prod','saco_50',50,20,100,100,0,2000);
select pg_temp.nota(:'ter',:'prod',10,'cargada',61035) as cargada \gset
create temp view plan_actual as
 select (x->>'producto_id')::uuid as producto, x->>'origen' as origen, (x->>'kg')::numeric as kg,
 (x->>'fecha')::date as fecha from jsonb_array_elements(public.datos_plan_produccion()->'demanda') x;
select pg_temp.verificar((select sum(kg)=40000 from plan_actual where producto=:'prod' and origen='envio'),'el envío residual del pedido cumplido no entra');
select pg_temp.verificar((select sum(kg)=20000 from plan_actual where producto=:'prod' and origen='pedido'),'solo el remanente no programado');
select pg_temp.verificar((select sum(kg)=8000 and bool_and(fecha=public.erp__hoy()) from plan_actual where producto=:'prod' and origen='local'),'nota lista una vez por línea y nota cargada fuera');
select pg_temp.verificar((select sum(kg) from plan_actual where producto=:'prod')=
 (select sum(por_reservar_kg+reservado_kg) from public.exi_compromisos() where producto_id=:'prod'),'plan y compromisos coinciden');
update public.vl_notas set fecha_entrega=public.erp__hoy()+4 where id=:'nv';
select pg_temp.verificar((select sum(kg)=8000 and bool_and(fecha=public.erp__hoy()+4) from plan_actual where producto=:'prod' and origen='local'),'fecha de entrega sin duplicar');
update public.vl_notas set estado='cargada' where id=:'nv';
select pg_temp.verificar((select sum(kg)=60000 from plan_actual where producto=:'prod'),'al cargar sale la nota y quedan los pedidos');
rollback;

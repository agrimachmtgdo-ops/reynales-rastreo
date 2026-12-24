-- F01. El envío sigue visible aunque no tenga salidas.
\set ON_ERROR_STOP on
begin;
create function pg_temp.comprobar(p uuid, e uuid, despacho numeric, estimado numeric, transito numeric)
returns void language plpgsql as $$
declare r record;
begin
  select * into strict r from public.erp__ciclo_envios(p) where envio_id = e;
  if row(r.despachado_kg, r.estimado_kg, r.despachado_kg - r.entregado_kg)
     is distinct from row(despacho, estimado, transito) then
    raise exception 'F01: se esperaba despacho %, estimado %, tránsito %. Resultado %', despacho, estimado, transito, r;
  end if;
end $$;
select public.erp__hoy() as hoy \gset
insert into public.clientes (razon_social, pais, nit_ruc) values ('Cliente F01', 'BO', '6030001') returning id as cli \gset
select id as dst from public.ubicaciones where tipo <> 'fabrica' limit 1 \gset
insert into public.transportistas (razon_social) values ('Trans 603') returning id as t \gset
insert into public.conductores (transportista_id, nombre) values (:'t', 'Chofer 603') returning id as ch \gset
insert into public.vehiculos (transportista_id, placa) values (:'t', '6031ABC') returning id as v1 \gset
insert into public.pedidos (cliente_id, producto, destino_id, incoterm, estado, toneladas, entrega_hasta, confirmado_en)
values (:'cli', 'Harina 603', :'dst', 'CPT', 'en_ejecucion', 100, :'hoy'::date + 30, now()) returning id as ped \gset
insert into public.programa_envios (pedido_id, numero, toneladas, fecha_carga_planificada, entrega_vigente, estado, camiones_necesarios)
values (:'ped', 1, 60, :'hoy', :'hoy'::date + 5, 'en_curso', 2) returning id as e1 \gset
insert into public.misiones (cliente_id, origen_id, destino_id, envio_id) values (:'cli', (select id from public.ubicaciones where tipo = 'fabrica' limit 1), :'dst', :'e1') returning id as m1 \gset
select pg_temp.comprobar(:'ped', :'e1', 0, 0, 0);
-- Aislar el cálculo de los controles de cambio de etapa.
set local session_replication_role = replica;
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, etapa)
values (:'m1', :'t', :'ch', :'v1', 'programado') returning id as a1 \gset
select pg_temp.comprobar(:'ped', :'e1', 0, 0, 0);
update public.asignaciones set etapa = 'cancelado' where id = :'a1';
select pg_temp.comprobar(:'ped', :'e1', 0, 0, 0);
update public.asignaciones set etapa = 'en_ruta' where id = :'a1';
select pg_temp.comprobar(:'ped', :'e1', 30000, 30000, 30000);
update public.asignaciones set toneladas_cargadas = 28, peso_bruto_kg = 43000, tara_kg = 15000, fin_carga = now() where id = :'a1';
select pg_temp.comprobar(:'ped', :'e1', 28000, 0, 28000);
update public.asignaciones set etapa = 'entregado' where id = :'a1';
select pg_temp.comprobar(:'ped', :'e1', 28000, 0, 0);
rollback;

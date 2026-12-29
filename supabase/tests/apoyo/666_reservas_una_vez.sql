-- Parte de 666: se corre con la protección de reservas apagada y encendida (:vuelta).
select pg_temp.pedido(:'cli', :'hi', :'dst', 70, 10) as pa \gset
select pg_temp.camion(:'pa', :'cli', :'org', :'dst', :'tr', :'ch', '666AAA') as aa \gset
select pg_temp.camion(:'pa', :'cli', :'org', :'dst', :'tr', :'ch', '666BBB') as ab \gset
select pg_temp.como(:'alm');
select pg_temp.reservar(:'pa', 40, 'uid-666-a') as r1 \gset
select pg_temp.reservar(:'pa', 40, 'uid-666-a') as r2 \gset
select pg_temp.verificar((:'r2'::jsonb ->> 'repetida')::boolean and :'r2'::jsonb - 'repetida' = :'r1'::jsonb and (select count(*) = 1 and sum(kg) = 2000 from public.exi_reservas where pedido_id = :'pa'), :'vuelta' || ': el reintento de la misma reserva devuelve la primera y no aparta otra vez');
select pg_temp.como(:'ger');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.reservar(%L, 40, ''uid-666-a'')', :'pa')) <> '', :'vuelta' || ': otra persona no usa ese identificador');
select pg_temp.como(:'alm');
select pg_temp.reservar(:'pa', 37, 'uid-666-b') as r1 \gset
select pg_temp.reservar(:'pa', 37, 'uid-666-b') as r2 \gset
select pg_temp.verificar((select sum(kg) = 3850 from public.exi_reservas where pedido_id = :'pa') and pg_temp.error_de(format('select pg_temp.reservar(%L, 1)', :'pa')) like '%solo le falta reservar 0 sacos%', :'vuelta' || ': 70 más 10 % son 77 y la tolerancia no se vuelve a gastar');
-- La carga también se atiende una sola vez, y todo o nada.
select pg_temp.cargar(:'aa', :'l1', 50, 'uid-666-c') as c1 \gset
select pg_temp.cargar(:'aa', :'l1', 50, 'uid-666-c') as c2 \gset
select pg_temp.verificar((:'c2'::jsonb ->> 'repetida')::boolean and (select unidades = 50 from public.cargas_lote where asignacion_id = :'aa') and pg_temp.est(:'l1') = '27/123/50', :'vuelta' || ': el reintento de una carga no sube otros 50 sacos');
select pg_temp.verificar(pg_temp.error_de(format('select public.cargar_lotes_camion(%L, %L, ''uid-666-d'')', :'ab', jsonb_build_array(jsonb_build_object('lote_id', :'l1', 'cantidad', 20), jsonb_build_object('lote_id', :'l2', 'cantidad', 900)))) like '%solo quedan 200 sacos%'
  and pg_temp.est(:'l1') = '27/123/50' and not exists (select 1 from public.cargas_lote where asignacion_id = :'ab'), :'vuelta' || ': si un lote no alcanza no se carga ninguno');
-- Camión cancelado con la carga arriba: esos sacos volverán a su reserva, así que no se reservan de nuevo.
update public.asignaciones set etapa = 'cancelado' where id = :'aa';
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.reservar(%L, 1)', :'pa')) like '%solo le falta reservar 0 sacos%', :'vuelta' || ': cancelar un camión cargado no abre lugar para reservar otra vez');
select public.quitar_lote((select id from public.cargas_lote where asignacion_id = :'aa'));
select pg_temp.verificar(pg_temp.est(:'l1') = '77/123/0' and (select sum(kg - consumido_kg - liberado_kg) = 3850 from public.exi_reservas where pedido_id = :'pa'), :'vuelta' || ': al descargarlo todo vuelve a la reserva: 77, ni uno más');

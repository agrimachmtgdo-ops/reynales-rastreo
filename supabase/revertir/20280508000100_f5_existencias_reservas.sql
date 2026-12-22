-- Deshace F5 (existencias y reservas). Se niega si ya hay reservas o retenciones: son decisiones reales. No toca lotes ni movimientos.
do $$
begin
  if exists (select 1 from public.exi_reservas) or exists (select 1 from public.exi_retenciones) or exists (select 1 from public.exi_eventos) then
    raise exception 'Hay reservas, retenciones o avisos registrados: vuelva a la versión anterior del panel sin revertir la base.';
  end if;
end $$;
drop trigger exi_pedido_cerrado on public.pedidos;
drop trigger exi_envio_cancelado on public.programa_envios;
drop trigger exi_nota_cerrada on public.vl_notas;
drop trigger asignaciones_exi_salida on public.asignaciones;
drop trigger vl_notas_exi_salida on public.vl_notas;
drop trigger cargas_lote_exi_a_mano on public.cargas_lote;
drop trigger movimientos_lote_exi_antes on public.movimientos_lote;
drop trigger movimientos_lote_exi_despues on public.movimientos_lote;
drop trigger exi_solicitud_resuelta on public.ajustes_lote_solicitudes;
do $$
declare f record;
begin
  for f in select p.oid::regprocedure as firma from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname like 'exi\_%' loop
    execute format('drop function %s', f.firma);
  end loop;
end $$;
drop table public.exi_eventos, public.exi_retenciones, public.exi_consumos, public.exi_reservas, public.exi_politica;

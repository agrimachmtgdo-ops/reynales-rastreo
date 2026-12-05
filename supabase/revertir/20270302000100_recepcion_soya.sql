-- Reversión de 20270302000100_recepcion_soya.sql (recepción de soya).
-- Se detiene si ya hay recepciones o lotes de planta, para no perder datos reales.
do $$ begin
  if exists (select 1 from public.recepciones_planta) or exists (select 1 from public.lotes_producidos where clase <> 'terminado') then
    raise exception 'Hay recepciones o lotes de planta registrados: respáldelos antes de revertir.';
  end if;
end $$;
drop function if exists public.anular_recepcion(uuid, text);
drop function if exists public.registrar_recepcion(jsonb);
drop function if exists public.puede_registrar_recepcion();
drop function if exists public.descuento_recepcion(numeric, numeric, numeric, numeric, numeric);
drop table if exists public.recepciones_planta;
delete from public.configuracion where clave in ('recepcion_humedad_base', 'recepcion_impurezas_base');
delete from public.productos p where p.codigo = 'SOYA-MP'
   and not exists (select 1 from public.lotes_producidos l where l.producto_id = p.id);
drop trigger if exists cargas_lote_solo_terminado on public.cargas_lote;
drop function if exists public.trg_carga_solo_terminado();
drop trigger if exists lotes_producidos_clase_fija on public.lotes_producidos;
drop function if exists public.trg_lote_clase_fija();
alter table public.movimientos_lote drop constraint movimientos_lote_tipo_check;
alter table public.movimientos_lote add constraint movimientos_lote_tipo_check
  check (tipo in ('produccion', 'inventario_inicial', 'ajuste', 'carga', 'devolucion'));
alter table public.lotes_producidos drop constraint lotes_producidos_origen_check;
alter table public.lotes_producidos add constraint lotes_producidos_origen_check
  check (origen in ('produccion', 'inventario_inicial'));
drop index if exists public.lotes_producidos_clase_idx;
alter table public.lotes_producidos drop column if exists silo_id, drop column if exists clase;

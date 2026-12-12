-- O1 · Destino del camión en reglas marítimas (revisión del módulo de cotización del 12-dic-2026).
-- En FAS, FOB, CFR y CIF el camión termina su viaje en el puerto de embarque, no en el lugar Incoterm (que en CFR
-- y CIF es el puerto de destino, al otro lado del mar). Por eso el pedido que nace de la cotización:
--  * va al puerto de embarque: pedidos.destino_id = cotizaciones.puerto_embarque_id;
--  * guarda el lugar Incoterm aparte: pedidos.lugar_incoterm_id = cotizaciones.lugar_id.
-- En las demás reglas no cambia nada (destino = lugar Incoterm; lugar_incoterm_id queda vacío).
-- Los pedidos existentes no se tocan.
-- Reversión: supabase/revertir/20270811000100_destino_puerto.sql
set search_path = public, extensions;

alter table public.pedidos
  add column if not exists lugar_incoterm_id uuid references public.ubicaciones (id) on delete set null;
comment on column public.pedidos.lugar_incoterm_id is
  'O1: en FAS, FOB, CFR y CIF, lugar Incoterm de la cotización (el destino del camión es el puerto de embarque). Vacío en las demás reglas.';

-- Cambio puntual en la función vigente (algunas funciones de producción tienen fines de línea CRLF: se normalizan).
do $$
declare
  v_src text := replace(pg_get_functiondef('public.generar_pedido_cotizacion(uuid,date)'::regprocedure), E'\r\n', E'\n');
  v_de1 text := '''destino_id'', c.lugar_id,';
  v_a1 text := '''destino_id'', case when public.es_regla_maritima(c.incoterm) and c.puerto_embarque_id is not null then c.puerto_embarque_id else c.lugar_id end,';
  v_de2 text := 'lugar_carga_id = c.lugar_carga_id where id = v_pedido;';
  v_a2 text := 'lugar_carga_id = c.lugar_carga_id, lugar_incoterm_id = case when public.es_regla_maritima(c.incoterm) and c.puerto_embarque_id is not null then c.lugar_id end where id = v_pedido;';
begin
  if position(v_de1 in v_src) = 0 then
    raise exception 'generar_pedido_cotizacion cambió (falta «%»): revise la migración O1.', v_de1;
  end if;
  if position(v_de2 in v_src) = 0 then
    raise exception 'generar_pedido_cotizacion cambió (falta «%»): revise la migración O1.', v_de2;
  end if;
  execute replace(replace(v_src, v_de1, v_a1), v_de2, v_a2);
end $$;

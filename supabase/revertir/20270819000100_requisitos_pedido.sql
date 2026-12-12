-- Reversión de E6 (20270819000100_requisitos_pedido): el interruptor vuelve a bloquear todos los pedidos y el
-- anticipo vuelve a contar con solo subir el comprobante. Se quitan monto y fecha de los anticipos.
set search_path = public, extensions;

create or replace function public.cotizacion_requisitos_pedido(p_id uuid)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  c public.cotizaciones;
  v_contrato boolean;
  v_anticipo boolean;
  v_exige_anticipo boolean;
  v_bloquea boolean := coalesce((public.config_comercial('exigir_contrato_anticipo') #>> '{}')::boolean, false);
  v_pendientes text[] := '{}';
begin
  select * into c from public.cotizaciones where id = p_id;
  if c.id is null or not public.puede_ver_precio(c.cliente_id) then return null; end if;
  v_contrato := exists (select 1 from public.documentos_comerciales where cotizacion_id = p_id and anulado_en is null and tipo = 'contrato')
             or exists (select 1 from public.contratos where cotizacion_id = p_id and estado = 'firmado');
  v_anticipo := exists (select 1 from public.documentos_comerciales where cotizacion_id = p_id and anulado_en is null and tipo = 'anticipo');
  v_exige_anticipo := c.terminos_pago in ('anticipado', 'anticipo_y_saldo');
  if not v_contrato then v_pendientes := array_append(v_pendientes, 'contrato'); end if;
  if v_exige_anticipo and not v_anticipo then v_pendientes := array_append(v_pendientes, 'anticipo'); end if;
  return jsonb_build_object(
    'hay_contrato', v_contrato,
    'anticipo_exigido', v_exige_anticipo,
    'anticipo_pct', c.anticipo_pct,
    'hay_anticipo', v_anticipo,
    'modo', case when v_bloquea then 'bloqueo' else 'aviso' end,
    'pendientes', to_jsonb(v_pendientes));
end $$;

drop function if exists public.anticipo_registrar(uuid, numeric, date);
alter table public.documentos_comerciales drop constraint if exists documentos_comerciales_anticipo_datos;
alter table public.documentos_comerciales drop column if exists anticipo_monto, drop column if exists anticipo_fecha;

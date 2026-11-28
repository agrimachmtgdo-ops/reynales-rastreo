-- Seguimiento del cliente: datos de su pedido (orden de compra, fecha comprometida y avance).
--
-- Función NUEVA y aparte de seguimiento_publico (que no cambia). Usa el mismo enlace y las
-- mismas reglas: token válido, enlace activo y vigente, misión no cancelada y, si ya se
-- entregó, solo durante 48 horas. No registra visitas (eso lo hace seguimiento_publico).
-- Devuelve null si la misión no pertenece a un envío del programa de un pedido.
-- Reversión: supabase/revertir/20261221000100_seguimiento_pedido.sql (no toca datos).

create or replace function public.seguimiento_pedido_publico(p_token text)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  enl public.enlaces_seguimiento;
  m public.misiones;
  env public.programa_envios;
  ped public.pedidos;
  fin timestamptz;
  ultimo smallint;
  total_envios int;
  entregadas numeric;
begin
  if p_token is null or p_token !~ '^[0-9a-f]{32}$' then
    return null;
  end if;
  select * into enl from public.enlaces_seguimiento where token = p_token;
  if enl.id is null or enl.estado <> 'activo' or enl.vence_en < now() then
    return null;
  end if;
  select * into m from public.misiones where id = enl.mision_id;
  if m.id is null or m.etapa = 'cancelado' or m.envio_id is null then
    return null;
  end if;
  -- Misma ventana que seguimiento_publico: 48 horas después de la entrega final.
  if m.etapa = 'entregado' then
    select coalesce(max(t.numero), 1) into ultimo from public.tramos t where t.mision_id = m.id;
    select max(e.ocurrido_en) into fin
      from public.eventos e join public.asignaciones a on a.id = e.asignacion_id
     where a.mision_id = m.id and a.tramo = ultimo and e.etapa_nueva = 'entregado';
    if fin is not null and fin < now() - interval '48 hours' then
      return null;
    end if;
  end if;

  select * into env from public.programa_envios where id = m.envio_id;
  select * into ped from public.pedidos where id = env.pedido_id;
  if ped.id is null or ped.estado = 'cancelado' then
    return null;
  end if;

  select count(*) into total_envios
    from public.programa_envios where pedido_id = ped.id and estado <> 'cancelado';
  -- Toneladas entregadas del pedido: lo pesado en fábrica de las misiones ya entregadas.
  select coalesce(sum(a.toneladas_cargadas), 0) into entregadas
    from public.misiones mi
    join public.programa_envios pe on pe.id = mi.envio_id
    join public.asignaciones a on a.mision_id = mi.id and a.tramo = 1 and a.etapa <> 'cancelado'
   where pe.pedido_id = ped.id and mi.etapa = 'entregado';

  return jsonb_build_object(
    'pedido', ped.codigo,
    'orden_compra', ped.orden_compra,
    'envio_numero', env.numero,
    'envios_total', total_envios,
    'envio_toneladas', env.toneladas,
    'entrega_comprometida', env.entrega_vigente,
    'hito', ped.hito,
    'pedido_toneladas', ped.toneladas,
    'pedido_entregadas', entregadas
  );
end $$;

revoke all on function public.seguimiento_pedido_publico(text) from public;
grant execute on function public.seguimiento_pedido_publico(text) to anon, authenticated;
comment on function public.seguimiento_pedido_publico(text) is
  'Datos del pedido para la página pública de seguimiento (orden de compra, fecha comprometida, avance). Solo lectura.';

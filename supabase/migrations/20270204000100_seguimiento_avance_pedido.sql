-- Página de seguimiento del cliente: el «Avance de su pedido» suma TODOS los envíos del pedido.
-- Antes solo devolvía las toneladas entregadas y la página calculaba «en camino» con los camiones
-- del envío del enlace (PED-V9PR3W: 2 envíos, cada enlace mostraba una parte).
-- Ahora devuelve, además, los envíos del pedido con sus camiones (todos los tramos) para que la
-- página use el mismo cálculo que el panel (lib/pedidos resumenDespacho: balanza, transbordo, previsto).
-- No expone patentes, choferes ni números de ticket: solo etapa, tramo, toneladas y si hubo balanza.
-- Reversión: supabase/revertir/20270204000100_seguimiento_avance_pedido.sql
create or replace function public.seguimiento_pedido_publico(p_token text)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  enl public.enlaces_seguimiento;
  m public.misiones;
  env public.programa_envios;
  ped public.pedidos;
  fin timestamptz;
  ultimo smallint;
  total_envios int;
  entregadas numeric;
  envios jsonb;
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
  -- Toneladas entregadas del pedido: lo pesado en fábrica de las misiones ya entregadas (compatibilidad).
  select coalesce(sum(a.toneladas_cargadas), 0) into entregadas
    from public.misiones mi
    join public.programa_envios pe on pe.id = mi.envio_id
    join public.asignaciones a on a.mision_id = mi.id and a.tramo = 1 and a.etapa <> 'cancelado'
   where pe.pedido_id = ped.id and mi.etapa = 'entregado';

  -- Envíos del pedido con los camiones de sus misiones (todos los tramos).
  select coalesce(jsonb_agg(jsonb_build_object(
           'numero', pe.numero,
           'toneladas', pe.toneladas,
           'camiones_necesarios', pe.camiones_necesarios,
           'camiones', coalesce((
             select jsonb_agg(jsonb_build_object(
                      'etapa', a.etapa,
                      'tramo', a.tramo,
                      'toneladas_cargadas', a.toneladas_cargadas,
                      'toneladas_declaradas', a.toneladas_declaradas,
                      'balanza', (a.ticket_balanza is not null and a.ticket_balanza <> '') or a.peso_bruto_kg is not null))
               from public.misiones mi
               join public.asignaciones a on a.mision_id = mi.id
              where mi.envio_id = pe.id and mi.etapa <> 'cancelado'), '[]'::jsonb))
         order by pe.numero), '[]'::jsonb)
    into envios
    from public.programa_envios pe
   where pe.pedido_id = ped.id and pe.estado <> 'cancelado';

  return jsonb_build_object(
    'pedido', ped.codigo,
    'orden_compra', ped.orden_compra,
    'envio_numero', env.numero,
    'envios_total', total_envios,
    'envio_toneladas', env.toneladas,
    'entrega_comprometida', env.entrega_vigente,
    'hito', ped.hito,
    'pedido_toneladas', ped.toneladas,
    'pedido_entregadas', entregadas,
    'envios', envios
  );
end $$;

revoke all on function public.seguimiento_pedido_publico(text) from public;
grant execute on function public.seguimiento_pedido_publico(text) to anon, authenticated;

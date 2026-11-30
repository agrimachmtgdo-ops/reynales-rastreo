-- Revierte 20270113000100_respuesta_tarifa: vuelve a la respuesta solo con monto.
-- Las notas de respuesta pasan a la nota del pedido (si esta estaba vacía) para no perderlas.
update public.solicitudes_camiones
   set nota = coalesce(nota, nota_respuesta)
 where nota_respuesta is not null;

drop function if exists public.responder_solicitud(uuid, integer, numeric, text, text, text);
create or replace function public.responder_solicitud(
  p_solicitud uuid, p_confirmados integer, p_tarifa numeric default null, p_nota text default null
) returns void language plpgsql security definer
set search_path = public as $$
declare
  s public.solicitudes_camiones;
  v_asignados int;
begin
  select * into s from public.solicitudes_camiones where id = p_solicitud for update;
  if s.id is null then raise exception 'No existe ese pedido de camiones.'; end if;
  perform public.envio_para_camiones(s.envio_id);
  if s.estado = 'anulado' then raise exception 'El pedido de camiones está anulado.'; end if;
  if p_confirmados is null or p_confirmados < 0 or p_confirmados > s.camiones_pedidos then
    raise exception 'Los camiones confirmados deben estar entre 0 y los % pedidos.', s.camiones_pedidos;
  end if;
  select count(*) into v_asignados from public.asignaciones where solicitud_id = s.id and etapa <> 'cancelado';
  if p_confirmados < v_asignados then
    raise exception 'Ya hay % camiones de este transportista asignados: anule alguno antes de bajar la confirmación.', v_asignados;
  end if;
  if p_tarifa is not null and p_tarifa < 0 then raise exception 'La tarifa no puede ser negativa.'; end if;
  update public.solicitudes_camiones
     set camiones_confirmados = p_confirmados,
         estado = case when p_confirmados = 0 then 'rechazado' else 'confirmado' end,
         tarifa = coalesce(p_tarifa, tarifa),
         nota = coalesce(nullif(trim(coalesce(p_nota, '')), ''), nota),
         respondido_en = now()
   where id = s.id;
end $$;
revoke execute on function public.responder_solicitud(uuid, integer, numeric, text) from public, anon;
grant execute on function public.responder_solicitud(uuid, integer, numeric, text) to authenticated;

alter table public.solicitudes_camiones
  drop column if exists nota_respuesta,
  drop column if exists tarifa_pedida,
  drop column if exists tarifa_tipo_pedida,
  drop column if exists moneda_pedida;

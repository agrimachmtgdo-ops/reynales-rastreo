-- Respuesta del transportista: puede acordar otra moneda u otra forma de cobro (no solo el monto),
-- guarda lo que se pidió para compararlo y su nota va aparte (no reemplaza la nota del pedido).
alter table public.solicitudes_camiones
  add column if not exists nota_respuesta text check (nota_respuesta is null or length(nota_respuesta) <= 500),
  add column if not exists tarifa_pedida numeric(12, 2),
  add column if not exists tarifa_tipo_pedida text,
  add column if not exists moneda_pedida text;

comment on column public.solicitudes_camiones.nota_respuesta is 'Nota de la respuesta del transportista (ej. «confirmó por teléfono»).';
comment on column public.solicitudes_camiones.tarifa_pedida is 'Tarifa con la que se pidió (se guarda al registrar la primera respuesta).';

drop function if exists public.responder_solicitud(uuid, integer, numeric, text);
create or replace function public.responder_solicitud(
  p_solicitud uuid, p_confirmados integer, p_tarifa numeric default null, p_nota text default null,
  p_tarifa_tipo text default null, p_moneda text default null
) returns void language plpgsql security definer
set search_path = public as $$
declare
  s public.solicitudes_camiones;
  v_asignados int;
  v_tipo text;
  v_moneda text;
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
  v_tipo := coalesce(nullif(trim(coalesce(p_tarifa_tipo, '')), ''), s.tarifa_tipo);
  if v_tipo <> s.tarifa_tipo and not public.tipo_tarifa_valido(v_tipo) then
    raise exception 'La forma de cobro «%» no existe o está inactiva.', v_tipo;
  end if;
  v_moneda := coalesce(nullif(trim(coalesce(p_moneda, '')), ''), s.moneda);
  if v_moneda not in ('BOB', 'USD') then raise exception 'La moneda es Bs o US$.'; end if;
  update public.solicitudes_camiones
     set camiones_confirmados = p_confirmados,
         estado = case when p_confirmados = 0 then 'rechazado' else 'confirmado' end,
         -- Lo pedido se guarda una sola vez, antes de la primera respuesta.
         tarifa_pedida = case when respondido_en is null then tarifa else tarifa_pedida end,
         tarifa_tipo_pedida = case when respondido_en is null then tarifa_tipo else tarifa_tipo_pedida end,
         moneda_pedida = case when respondido_en is null then moneda else moneda_pedida end,
         tarifa = coalesce(p_tarifa, tarifa),
         tarifa_tipo = v_tipo,
         moneda = v_moneda,
         nota_respuesta = coalesce(nullif(trim(coalesce(p_nota, '')), ''), nota_respuesta),
         respondido_en = now()
   where id = s.id;
end $$;

revoke execute on function public.responder_solicitud(uuid, integer, numeric, text, text, text) from public, anon;
grant execute on function public.responder_solicitud(uuid, integer, numeric, text, text, text) to authenticated;

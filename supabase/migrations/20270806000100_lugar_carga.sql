-- I6 · Lugar de carga por cotización (revisión del módulo de cotización del 12-dic-2026, proforma 143/26 que carga
-- en Santa Cruz). Hasta ahora «Lugar de carga» y la frase del riesgo salían de un solo dato de Configuración
-- (exportador), igual para todas las proformas.
--  * cotizaciones.lugar_carga_id: dónde carga la mercadería (una planta u otro lugar de origen en Bolivia).
--    Obligatorio para emitir; se guarda con cotizacion_entrega(p_id, p_datos) junto con el puerto de embarque (I1).
--  * Una versión nueva hereda el lugar de carga.
--  * pedidos.lugar_carga_id: el pedido que nace de la cotización recuerda dónde carga (Programa lo propone como
--    fábrica de origen del camión).
-- Las cotizaciones y pedidos existentes no cambian: sin lugar de carga, los documentos siguen usando Configuración.
-- Reversión: supabase/revertir/20270806000100_lugar_carga.sql
set search_path = public, extensions;

alter table public.cotizaciones
  add column if not exists lugar_carga_id uuid references public.ubicaciones (id) on delete restrict;
alter table public.pedidos
  add column if not exists lugar_carga_id uuid references public.ubicaciones (id) on delete set null;
comment on column public.cotizaciones.lugar_carga_id is 'I6: lugar de carga (planta u otro origen en Bolivia). Obligatorio para emitir.';
comment on column public.pedidos.lugar_carga_id is 'I6: lugar de carga de la cotización de la que nació el pedido.';

-- Guarda el puerto de embarque (I1) y el lugar de carga (I6) del borrador.
-- p_datos: {puerto_embarque_id, lugar_carga_id?}. Sin la clave lugar_carga_id, el lugar de carga no cambia.
create or replace function public.cotizacion_entrega(p_id uuid, p_datos jsonb)
returns void language plpgsql security definer
set search_path = public as $$
declare
  c public.cotizaciones;
  v_puerto uuid := nullif(p_datos ->> 'puerto_embarque_id', '')::uuid;
  v_carga uuid := nullif(p_datos ->> 'lugar_carga_id', '')::uuid;
begin
  select * into c from public.cotizaciones where id = p_id for update;
  if c.id is null then raise exception 'La cotización no existe.'; end if;
  if not public.puede_editar_pedidos(c.cliente_id) then raise exception 'No puede cambiar esta cotización.'; end if;
  if c.estado <> 'borrador' then raise exception 'Solo un borrador se cambia. Para cambiar una cotización emitida, cree una nueva versión.'; end if;
  if not public.es_regla_maritima(c.incoterm) then
    v_puerto := null;
  elsif v_puerto is not null and not exists (select 1 from public.ubicaciones where id = v_puerto) then
    raise exception 'El puerto de embarque elegido no existe.';
  end if;
  if p_datos ? 'lugar_carga_id' then
    if v_carga is null then raise exception 'Elija el lugar de carga.'; end if;
    if not exists (select 1 from public.ubicaciones where id = v_carga) then raise exception 'El lugar de carga elegido no existe.'; end if;
    if not exists (select 1 from public.ubicaciones where id = v_carga and pais = 'BO') then
      raise exception 'El lugar de carga debe estar en Bolivia (una planta u otro lugar de origen).';
    end if;
  else
    v_carga := c.lugar_carga_id;
  end if;
  update public.cotizaciones set puerto_embarque_id = v_puerto, lugar_carga_id = v_carga where id = p_id;
end $$;

-- Sin lugar de carga, una cotización no se emite (vale para todo camino de emisión).
create or replace function public.cotizacion_exige_lugar_carga()
returns trigger language plpgsql
set search_path = public as $$
begin
  if old.estado = 'borrador' and new.estado in ('enviada', 'pendiente_aprobacion') and new.lugar_carga_id is null then
    raise exception 'LUGAR_CARGA: Falta el lugar de carga. Elija en la cotización la planta o el lugar donde se carga y vuelva a emitir.';
  end if;
  return new;
end $$;

drop trigger if exists cotizacion_exige_lugar_carga on public.cotizaciones;
create trigger cotizacion_exige_lugar_carga before update of estado on public.cotizaciones
  for each row execute function public.cotizacion_exige_lugar_carga();

-- Versión nueva: hereda el lugar de carga de la anterior.
create or replace function public.cotizacion_carga_heredar()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  if new.anterior_id is not null and new.lugar_carga_id is null then
    select lugar_carga_id into new.lugar_carga_id from public.cotizaciones where id = new.anterior_id;
  end if;
  return new;
end $$;

drop trigger if exists cotizacion_carga_heredar on public.cotizaciones;
create trigger cotizacion_carga_heredar before insert on public.cotizaciones
  for each row execute function public.cotizacion_carga_heredar();

-- El pedido que nace de la cotización guarda el lugar de carga (cambio puntual en la función vigente).
do $$
declare
  v_src text := pg_get_functiondef('public.generar_pedido_cotizacion(uuid,date)'::regprocedure);
  v_de text := 'presentacion = public.presentacion_codigo(r.presentacion) where id = v_pedido;';
  v_a text := 'presentacion = public.presentacion_codigo(r.presentacion), lugar_carga_id = c.lugar_carga_id where id = v_pedido;';
begin
  if position(v_de in v_src) = 0 then
    raise exception 'generar_pedido_cotizacion cambió (falta «%»): revise la migración I6.', v_de;
  end if;
  execute replace(v_src, v_de, v_a);
end $$;

revoke all on function public.cotizacion_exige_lugar_carga() from public, anon, authenticated;
revoke all on function public.cotizacion_carga_heredar() from public, anon, authenticated;
revoke all on function public.cotizacion_entrega(uuid, jsonb) from public, anon;
grant execute on function public.cotizacion_entrega(uuid, jsonb) to authenticated;

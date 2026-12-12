-- I1 · Puerto de embarque en la cotización (revisión del módulo de cotización del 12-dic-2026, proforma 143/26:
-- CFR Buenaventura con embarque en Arica, Chile, que la proforma no decía).
--  * cotizaciones.puerto_embarque_id: ubicación del puerto donde la mercadería se pone a bordo (o al costado del buque).
--  * Obligatorio en FAS, FOB, CFR y CIF: sin él la cotización no se emite (ni pasa a «Espera a gerencia»).
--    En las demás reglas no se usa y se guarda vacío.
--  * cotizacion_entrega(p_id, p_datos): guarda el puerto del borrador (el panel la llama justo después de guardar).
--  * Una versión nueva hereda el puerto de la anterior.
-- No cambia cotizaciones existentes: las ya emitidas quedan como están.
-- Reversión: supabase/revertir/20270805000100_puerto_embarque.sql

alter table public.cotizaciones
  add column if not exists puerto_embarque_id uuid references public.ubicaciones (id) on delete restrict;
create index if not exists cotizaciones_puerto_embarque_idx on public.cotizaciones (puerto_embarque_id) where puerto_embarque_id is not null;
comment on column public.cotizaciones.puerto_embarque_id is
  'I1: puerto de embarque (FAS, FOB, CFR y CIF; obligatorio para emitir en esas reglas). Vacío en las demás reglas.';

-- Reglas marítimas de Incoterms® 2020 (las que nombran un puerto de embarque).
create or replace function public.es_regla_maritima(p_incoterm text)
returns boolean language sql immutable
set search_path = public as $$
  select upper(coalesce(p_incoterm, '')) in ('FAS', 'FOB', 'CFR', 'CIF')
$$;

-- Guarda el puerto de embarque del borrador. p_datos: {puerto_embarque_id}.
create or replace function public.cotizacion_entrega(p_id uuid, p_datos jsonb)
returns void language plpgsql security definer
set search_path = public as $$
declare
  c public.cotizaciones;
  v_puerto uuid := nullif(p_datos ->> 'puerto_embarque_id', '')::uuid;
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
  update public.cotizaciones set puerto_embarque_id = v_puerto where id = p_id;
end $$;

-- Sin puerto de embarque, una cotización FAS, FOB, CFR o CIF no se emite (vale para todo camino de emisión).
create or replace function public.cotizacion_exige_puerto()
returns trigger language plpgsql
set search_path = public as $$
begin
  if old.estado = 'borrador' and new.estado in ('enviada', 'pendiente_aprobacion')
     and public.es_regla_maritima(new.incoterm) and new.puerto_embarque_id is null then
    raise exception 'PUERTO_EMBARQUE: En % falta el puerto de embarque. Elíjalo en la cotización (por ejemplo, Arica) y vuelva a emitir.', upper(new.incoterm);
  end if;
  return new;
end $$;

drop trigger if exists cotizacion_exige_puerto on public.cotizaciones;
create trigger cotizacion_exige_puerto before update of estado on public.cotizaciones
  for each row execute function public.cotizacion_exige_puerto();

-- Versión nueva: hereda el puerto de embarque de la anterior.
create or replace function public.cotizacion_puerto_heredar()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  if new.anterior_id is not null and new.puerto_embarque_id is null then
    select puerto_embarque_id into new.puerto_embarque_id from public.cotizaciones where id = new.anterior_id;
  end if;
  return new;
end $$;

drop trigger if exists cotizacion_puerto_heredar on public.cotizaciones;
create trigger cotizacion_puerto_heredar before insert on public.cotizaciones
  for each row execute function public.cotizacion_puerto_heredar();

revoke all on function public.cotizacion_entrega(uuid, jsonb) from public, anon;
grant execute on function public.cotizacion_entrega(uuid, jsonb) to authenticated;
revoke all on function public.cotizacion_exige_puerto() from public, anon, authenticated;
revoke all on function public.cotizacion_puerto_heredar() from public, anon, authenticated;
grant execute on function public.es_regla_maritima(text) to authenticated;

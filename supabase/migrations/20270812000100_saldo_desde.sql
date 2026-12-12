-- O2 · Saldo con fecha de referencia (revisión del módulo de cotización del 12-dic-2026).
-- «Saldo a 30 días» no dice desde cuándo corren los días. Columna nueva cotizaciones.saldo_desde:
--   factura               → «desde la fecha de factura»
--   documento_transporte  → «desde la fecha del B/L» (reglas marítimas) o «del documento de transporte» (las demás)
--   llegada_destino       → «desde la llegada a destino»
-- Solo vale cuando hay saldo con días (anticipo y saldo con días > 0, o crédito); en otro caso se guarda vacío.
-- Es opcional: si está vacío, el panel avisa antes de emitir (no bloquea). Una versión nueva lo hereda.
-- Texto en columna aparte con CHECK (no es un enum). Las cotizaciones existentes quedan vacías.
-- Reversión: supabase/revertir/20270812000100_saldo_desde.sql
set search_path = public, extensions;

alter table public.cotizaciones
  add column if not exists saldo_desde text
    constraint cotizaciones_saldo_desde_check check (saldo_desde in ('factura', 'documento_transporte', 'llegada_destino'));
comment on column public.cotizaciones.saldo_desde is
  'O2: desde cuándo corren los días del saldo (factura, documento_transporte, llegada_destino). Vacío = sin indicar.';

-- Guarda la fecha de referencia del saldo del borrador (después de guardar_cotizacion, con los términos ya al día).
create or replace function public.cotizacion_saldo_desde(p_id uuid, p_valor text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  c public.cotizaciones;
  v text := nullif(p_valor, '');
begin
  select * into c from public.cotizaciones where id = p_id for update;
  if c.id is null then raise exception 'La cotización no existe.'; end if;
  if not public.puede_editar_pedidos(c.cliente_id) then raise exception 'No puede cambiar esta cotización.'; end if;
  if c.estado <> 'borrador' then raise exception 'Solo un borrador se cambia. Para cambiar una cotización emitida, cree una nueva versión.'; end if;
  if v is not null and v not in ('factura', 'documento_transporte', 'llegada_destino') then
    raise exception 'Elija desde cuándo corre el saldo: fecha de factura, fecha del B/L o documento de transporte, o llegada a destino.';
  end if;
  if not (c.terminos_pago = 'credito' or (c.terminos_pago = 'anticipo_y_saldo' and coalesce(c.saldo_dias, 0) > 0)) then
    v := null;
  end if;
  update public.cotizaciones set saldo_desde = v where id = p_id;
end $$;

-- Versión nueva: hereda la fecha de referencia del saldo.
create or replace function public.cotizacion_saldo_heredar()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  if new.anterior_id is not null and new.saldo_desde is null then
    select saldo_desde into new.saldo_desde from public.cotizaciones where id = new.anterior_id;
  end if;
  return new;
end $$;

drop trigger if exists cotizacion_saldo_heredar on public.cotizaciones;
create trigger cotizacion_saldo_heredar before insert on public.cotizaciones
  for each row execute function public.cotizacion_saldo_heredar();

revoke all on function public.cotizacion_saldo_heredar() from public, anon, authenticated;
revoke all on function public.cotizacion_saldo_desde(uuid, text) from public, anon;
grant execute on function public.cotizacion_saldo_desde(uuid, text) to authenticated;

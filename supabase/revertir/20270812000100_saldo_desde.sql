-- Reversión de O2 · Saldo con fecha de referencia. Quita la función, el disparador y la columna.
-- Se niega si alguna cotización ya tiene fecha de referencia del saldo (se perdería): revíselas antes.
set search_path = public, extensions;
do $$
begin
  if exists (select 1 from public.cotizaciones where saldo_desde is not null) then
    raise exception 'Hay cotizaciones con fecha de referencia del saldo: la reversión borraría ese dato. Revíselas antes de revertir.';
  end if;
end $$;
drop trigger if exists cotizacion_saldo_heredar on public.cotizaciones;
drop function if exists public.cotizacion_saldo_heredar();
drop function if exists public.cotizacion_saldo_desde(uuid, text);
alter table public.cotizaciones drop column if exists saldo_desde;

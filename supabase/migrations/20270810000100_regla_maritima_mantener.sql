-- I4 · Aviso de regla marítima con carga en el interior (revisión del módulo de cotización del 12-dic-2026).
-- La ICC recomienda CPT o CIP cuando la carga se entrega antes del puerto (camión o contenedor). Si se cotiza
-- FAS, FOB, CFR o CIF con lugar de carga en Bolivia, el panel avisa y ofrece «Cambiar a CPT» o «Mantener».
-- Esta migración guarda la decisión «Mantener», igual que la del lugar pedido (corrección 3):
--  * regla_mantenida_para = «INCOTERM|lugar_carga_id» para el que se decidió; quién y cuándo.
--  * Si después cambian la regla o el lugar de carga, la decisión deja de valer y el aviso vuelve (lo compara el panel).
--  * Una versión nueva hereda la decisión. No bloquea nada ni cambia la regla por su cuenta.
-- No cambia datos existentes. Reversión: supabase/revertir/20270810000100_regla_maritima_mantener.sql
set search_path = public, extensions;

alter table public.cotizaciones
  add column if not exists regla_mantenida_para text check (regla_mantenida_para is null or length(regla_mantenida_para) <= 60),
  add column if not exists regla_mantenida_por uuid references public.usuarios (id) on delete set null,
  add column if not exists regla_mantenida_en timestamptz;
comment on column public.cotizaciones.regla_mantenida_para is
  'I4: «INCOTERM|lugar_carga_id» para el que se decidió mantener una regla marítima con carga en el interior.';

-- Guarda («Mantener» = true) o quita (false) la decisión para la regla y el lugar de carga actuales del borrador.
create or replace function public.cotizacion_regla_mantener(p_id uuid, p_mantener boolean)
returns void language plpgsql security definer
set search_path = public as $$
declare c public.cotizaciones;
begin
  select * into c from public.cotizaciones where id = p_id for update;
  if c.id is null then raise exception 'La cotización no existe.'; end if;
  if not public.puede_editar_pedidos(c.cliente_id) then raise exception 'No puede cambiar esta cotización.'; end if;
  if c.estado <> 'borrador' then raise exception 'Solo un borrador se cambia. Para cambiar una cotización emitida, cree una nueva versión.'; end if;
  if coalesce(p_mantener, false) and c.regla_mantenida_para = upper(c.incoterm) || '|' || coalesce(c.lugar_carga_id::text, '') then
    return;  -- ya decidido para esta regla y lugar: se conserva quién y cuándo
  end if;
  update public.cotizaciones
     set regla_mantenida_para = case when p_mantener then upper(c.incoterm) || '|' || coalesce(c.lugar_carga_id::text, '') end,
         regla_mantenida_por = case when p_mantener then auth.uid() end,
         regla_mantenida_en = case when p_mantener then now() end
   where id = p_id;
end $$;

-- Versión nueva: hereda la decisión de la anterior.
create or replace function public.cotizacion_regla_heredar()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  if new.anterior_id is not null and new.regla_mantenida_para is null then
    select regla_mantenida_para, regla_mantenida_por, regla_mantenida_en
      into new.regla_mantenida_para, new.regla_mantenida_por, new.regla_mantenida_en
      from public.cotizaciones where id = new.anterior_id;
  end if;
  return new;
end $$;

drop trigger if exists cotizacion_regla_heredar on public.cotizaciones;
create trigger cotizacion_regla_heredar before insert on public.cotizaciones
  for each row execute function public.cotizacion_regla_heredar();

revoke all on function public.cotizacion_regla_mantener(uuid, boolean) from public, anon;
grant execute on function public.cotizacion_regla_mantener(uuid, boolean) to authenticated;
revoke all on function public.cotizacion_regla_heredar() from public, anon, authenticated;

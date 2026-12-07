-- Corrección 3 · aviso cuando el lugar cotizado no es el que pidió el cliente (falla 5 de la prueba del 6-dic).
-- * cotizaciones.lugar_pedido: lo que dijo el cliente («Perú», «Puno»), tomado del chat o escrito por el comercial.
-- * «Mantener»: guarda para qué Incoterm y lugar se decidió, quién y cuándo. Si después cambia el Incoterm o el lugar,
--   la decisión deja de valer y el aviso vuelve (la comparación la hace el panel).
-- * Una versión nueva hereda lo pedido y la decisión.
-- No bloquea nada: solo avisa.

alter table public.cotizaciones
  add column if not exists lugar_pedido text check (lugar_pedido is null or length(lugar_pedido) <= 120),
  add column if not exists lugar_mantenido_para text,
  add column if not exists lugar_mantenido_por uuid references public.usuarios (id) on delete set null,
  add column if not exists lugar_mantenido_en timestamptz;

comment on column public.cotizaciones.lugar_pedido is 'Corrección 3: lugar de entrega que pidió el cliente (texto libre).';
comment on column public.cotizaciones.lugar_mantenido_para is 'Corrección 3: «INCOTERM|lugar_id» para el que se decidió «Mantener» aunque el cliente pidió otro lugar.';

-- Versión nueva: hereda lo pedido y la decisión de la versión anterior.
create or replace function public.cotizacion_lugar_heredar()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  if new.anterior_id is not null and new.lugar_pedido is null then
    select lugar_pedido, lugar_mantenido_para, lugar_mantenido_por, lugar_mantenido_en
      into new.lugar_pedido, new.lugar_mantenido_para, new.lugar_mantenido_por, new.lugar_mantenido_en
      from public.cotizaciones where id = new.anterior_id;
  end if;
  return new;
end $$;

drop trigger if exists cotizacion_lugar_heredar on public.cotizaciones;
create trigger cotizacion_lugar_heredar before insert on public.cotizaciones
  for each row execute function public.cotizacion_lugar_heredar();

-- Guarda lo pedido y la decisión. p_mantener = true: «Mantener» el Incoterm y lugar actuales; false: sin decisión.
create or replace function public.cotizacion_lugar(p_id uuid, p_lugar_pedido text, p_mantener boolean)
returns void language plpgsql security definer
set search_path = public as $$
declare c public.cotizaciones;
begin
  select * into c from public.cotizaciones where id = p_id;
  if c.id is null then raise exception 'La cotización no existe.'; end if;
  if not public.puede_editar_pedidos(c.cliente_id) then raise exception 'No puede cambiar esta cotización.'; end if;
  if c.estado not in ('borrador', 'pendiente_aprobacion') then
    raise exception 'El lugar ya quedó fijo: la cotización está emitida.';
  end if;
  update public.cotizaciones
     set lugar_pedido = coalesce(nullif(left(btrim(p_lugar_pedido), 120), ''), lugar_pedido),
         lugar_mantenido_para = case when p_mantener then c.incoterm || '|' || coalesce(c.lugar_id::text, '') end,
         lugar_mantenido_por = case when p_mantener then auth.uid() end,
         lugar_mantenido_en = case when p_mantener then now() end
   where id = p_id;
end $$;

revoke all on function public.cotizacion_lugar(uuid, text, boolean) from public, anon;
grant execute on function public.cotizacion_lugar(uuid, text, boolean) to authenticated;
revoke all on function public.cotizacion_lugar_heredar() from public, anon, authenticated;

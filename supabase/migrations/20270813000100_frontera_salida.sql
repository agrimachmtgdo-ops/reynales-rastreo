-- O4 · Ruta de tránsito: frontera de salida (revisión del módulo de cotización del 12-dic-2026).
-- Campo opcional cotizaciones.frontera_salida_id: el paso fronterizo por el que sale la mercadería de Bolivia
-- (una ubicación de tipo «frontera»). Se ve en la ficha de la cotización y pasa al pedido que nace de ella
-- (pedidos.frontera_salida_id). Una versión nueva lo hereda. Las cotizaciones y pedidos existentes quedan vacíos.
-- Reversión: supabase/revertir/20270813000100_frontera_salida.sql
set search_path = public, extensions;

alter table public.cotizaciones
  add column if not exists frontera_salida_id uuid references public.ubicaciones (id) on delete restrict;
alter table public.pedidos
  add column if not exists frontera_salida_id uuid references public.ubicaciones (id) on delete set null;
comment on column public.cotizaciones.frontera_salida_id is 'O4: frontera de salida de Bolivia (ubicación de tipo frontera). Opcional.';
comment on column public.pedidos.frontera_salida_id is 'O4: frontera de salida de la cotización de la que nació el pedido.';

-- Guarda la frontera de salida del borrador (vacío = sin indicar).
create or replace function public.cotizacion_frontera_salida(p_id uuid, p_frontera uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  c public.cotizaciones;
begin
  select * into c from public.cotizaciones where id = p_id for update;
  if c.id is null then raise exception 'La cotización no existe.'; end if;
  if not public.puede_editar_pedidos(c.cliente_id) then raise exception 'No puede cambiar esta cotización.'; end if;
  if c.estado <> 'borrador' then raise exception 'Solo un borrador se cambia. Para cambiar una cotización emitida, cree una nueva versión.'; end if;
  if p_frontera is not null and not exists (select 1 from public.ubicaciones where id = p_frontera and tipo = 'frontera') then
    raise exception 'La frontera de salida debe ser un paso fronterizo (Catálogos → Ubicaciones, tipo frontera).';
  end if;
  update public.cotizaciones set frontera_salida_id = p_frontera where id = p_id;
end $$;

-- Versión nueva: hereda la frontera de salida.
create or replace function public.cotizacion_frontera_heredar()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  if new.anterior_id is not null and new.frontera_salida_id is null then
    select frontera_salida_id into new.frontera_salida_id from public.cotizaciones where id = new.anterior_id;
  end if;
  return new;
end $$;

drop trigger if exists cotizacion_frontera_heredar on public.cotizaciones;
create trigger cotizacion_frontera_heredar before insert on public.cotizaciones
  for each row execute function public.cotizacion_frontera_heredar();

-- El pedido que nace de la cotización guarda la frontera (cambio puntual; se inserta antes de lugar_carga_id para
-- no tocar el texto que usa O1). Algunas funciones de producción tienen fines de línea CRLF: se normalizan.
do $$
declare
  v_src text := replace(pg_get_functiondef('public.generar_pedido_cotizacion(uuid,date)'::regprocedure), E'\r\n', E'\n');
  v_de text := 'lugar_carga_id = c.lugar_carga_id';
  v_a text := 'frontera_salida_id = c.frontera_salida_id, lugar_carga_id = c.lugar_carga_id';
begin
  if position(v_a in v_src) > 0 then return; end if;
  if position(v_de in v_src) = 0 then
    raise exception 'generar_pedido_cotizacion cambió (falta «%»): revise la migración O4.', v_de;
  end if;
  execute replace(v_src, v_de, v_a);
end $$;

revoke all on function public.cotizacion_frontera_heredar() from public, anon, authenticated;
revoke all on function public.cotizacion_frontera_salida(uuid, uuid) from public, anon;
grant execute on function public.cotizacion_frontera_salida(uuid, uuid) to authenticated;

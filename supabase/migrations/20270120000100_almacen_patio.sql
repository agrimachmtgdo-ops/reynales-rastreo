-- =============================================================================
-- Almacén · Fase A, entrega A1: patio y tiempos en planta
-- (plan «Mejoras del módulo Almacén», diseño aprobado por Ronald el 2026-12-01)
--
--  * registrar_llegada: ahora también la registra almacén (antes solo logística
--    o el administrador). Sirve para corregir la hora: no acepta una hora futura,
--    ni anterior en más de 3 días, ni un camión que ya salió de fábrica.
--  * Umbrales del semáforo del tiempo en planta, en minutos, ajustables:
--    almacen_espera_amarilla_min (120) y almacen_espera_roja_min (240). Los cambia
--    el administrador con fijar_espera_almacen(amarilla, roja).
--
-- No borra ni modifica datos existentes. Reversión:
-- supabase/revertir/20270120000100_almacen_patio.sql
-- =============================================================================
set search_path = public, extensions;

insert into public.configuracion (clave, valor) values
  ('almacen_espera_amarilla_min', '120'),
  ('almacen_espera_roja_min', '240')
on conflict (clave) do nothing;

-- Llegada del camión a fábrica (antes de cargar).
create or replace function public.registrar_llegada(p_asignacion uuid, p_momento timestamptz default now())
returns void language plpgsql security definer
set search_path = public as $$
declare
  a public.asignaciones;
  v_momento timestamptz := least(coalesce(p_momento, now()), now());
begin
  if not public.puede_cargar() then
    raise exception 'Solo almacén, logística o el administrador registran llegadas.' using errcode = '42501';
  end if;
  select * into a from public.asignaciones where id = p_asignacion for update;
  if a.id is null then raise exception 'No existe ese camión.'; end if;
  if a.etapa = 'cancelado' then raise exception 'El camión está anulado.'; end if;
  if a.tramo <> 1 then raise exception 'La llegada a fábrica es solo para camiones del primer tramo.'; end if;
  if a.etapa <> 'programado' and a.llegada_fabrica is not null then
    raise exception 'El camión ya salió de fábrica: la hora de llegada no se cambia.';
  end if;
  if v_momento < now() - interval '3 days' then
    raise exception 'La hora de llegada no puede ser de hace más de 3 días.';
  end if;
  update public.asignaciones set llegada_fabrica = v_momento where id = a.id;
end $$;

-- Umbrales del semáforo (solo el administrador).
create or replace function public.fijar_espera_almacen(p_amarilla integer, p_roja integer)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not public.es_administrador() then
    raise exception 'Solo el administrador cambia el semáforo de Almacén.' using errcode = '42501';
  end if;
  if p_amarilla is null or p_roja is null or p_amarilla < 15 or p_roja > 1440 or p_roja <= p_amarilla then
    raise exception 'Use minutos entre 15 y 1440, con el rojo mayor que el amarillo.';
  end if;
  insert into public.configuracion (clave, valor, actualizado_en) values
    ('almacen_espera_amarilla_min', to_jsonb(p_amarilla), now()),
    ('almacen_espera_roja_min', to_jsonb(p_roja), now())
  on conflict (clave) do update set valor = excluded.valor, actualizado_en = now();
end $$;

revoke execute on function public.registrar_llegada(uuid, timestamptz), public.fijar_espera_almacen(integer, integer) from public, anon;
grant execute on function public.registrar_llegada(uuid, timestamptz), public.fijar_espera_almacen(integer, integer) to authenticated;

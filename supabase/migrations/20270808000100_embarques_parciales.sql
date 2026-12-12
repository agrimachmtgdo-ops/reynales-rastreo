-- I7 · Embarques parciales por cotización (revisión del módulo de cotización del 12-dic-2026).
-- Hasta ahora la proforma decía siempre «Embarques parciales permitidos.» (texto fijo).
--  * cotizaciones.embarques_parciales: true = permitidos, false = no permitidos (lo nuevo empieza en false).
--    Vacío en las cotizaciones anteriores: su proforma sigue diciendo «permitidos», como cuando se emitieron.
--  * cotizaciones.embarques_parciales_detalle: aclaración corta opcional («un solo contenedor»).
--  * Se guardan con cotizacion_entrega(p_id, p_datos) (claves opcionales) y la versión nueva los hereda.
-- No cambia datos existentes. Reversión: supabase/revertir/20270808000100_embarques_parciales.sql
set search_path = public, extensions;

alter table public.cotizaciones
  add column if not exists embarques_parciales boolean,
  add column if not exists embarques_parciales_detalle text
    check (embarques_parciales_detalle is null or length(embarques_parciales_detalle) <= 80);
alter table public.cotizaciones alter column embarques_parciales set default false;
comment on column public.cotizaciones.embarques_parciales is
  'I7: embarques parciales permitidos (true) o no (false). Vacío en cotizaciones anteriores a I7 (se imprimían «permitidos»).';
comment on column public.cotizaciones.embarques_parciales_detalle is 'I7: aclaración corta de los embarques parciales (hasta 80 caracteres).';

-- Guarda puerto de embarque (I1), lugar de carga (I6) y embarques parciales (I7) del borrador.
-- p_datos: {puerto_embarque_id, lugar_carga_id?, embarques_parciales?, embarques_parciales_detalle?}.
-- Una clave que no viene deja el dato como estaba (salvo el puerto, que siempre se envía).
create or replace function public.cotizacion_entrega(p_id uuid, p_datos jsonb)
returns void language plpgsql security definer
set search_path = public as $$
declare
  c public.cotizaciones;
  v_puerto uuid := nullif(p_datos ->> 'puerto_embarque_id', '')::uuid;
  v_carga uuid := nullif(p_datos ->> 'lugar_carga_id', '')::uuid;
  v_parciales boolean;
  v_detalle text;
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
  if p_datos ? 'embarques_parciales' then
    if jsonb_typeof(p_datos -> 'embarques_parciales') <> 'boolean' then raise exception 'Indique si se permiten embarques parciales.'; end if;
    v_parciales := (p_datos ->> 'embarques_parciales')::boolean;
  else
    v_parciales := c.embarques_parciales;
  end if;
  if p_datos ? 'embarques_parciales_detalle' then
    v_detalle := nullif(btrim(coalesce(p_datos ->> 'embarques_parciales_detalle', '')), '');
    if length(v_detalle) > 80 then raise exception 'El detalle de los embarques parciales admite hasta 80 caracteres.'; end if;
  else
    v_detalle := c.embarques_parciales_detalle;
  end if;
  update public.cotizaciones
     set puerto_embarque_id = v_puerto, lugar_carga_id = v_carga,
         embarques_parciales = v_parciales, embarques_parciales_detalle = v_detalle
   where id = p_id;
end $$;

-- Versión nueva: hereda los embarques parciales de la anterior.
create or replace function public.cotizacion_parciales_heredar()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  if new.anterior_id is not null then
    select embarques_parciales, embarques_parciales_detalle into new.embarques_parciales, new.embarques_parciales_detalle
      from public.cotizaciones where id = new.anterior_id;
  end if;
  return new;
end $$;

drop trigger if exists cotizacion_parciales_heredar on public.cotizaciones;
create trigger cotizacion_parciales_heredar before insert on public.cotizaciones
  for each row execute function public.cotizacion_parciales_heredar();

revoke all on function public.cotizacion_parciales_heredar() from public, anon, authenticated;
revoke all on function public.cotizacion_entrega(uuid, jsonb) from public, anon;
grant execute on function public.cotizacion_entrega(uuid, jsonb) to authenticated;

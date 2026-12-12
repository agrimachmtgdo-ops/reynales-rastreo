-- F7 + F8 · Seguimiento con responsable y canal, y contacto elegido de la lista del cliente
-- (encargo «Formulario de cotización: pago, validez y seguimiento», 12-dic-2026).
--   cotizaciones.seguimiento_responsable  usuario que hace el próximo seguimiento (si no hay, el comercial, como hoy)
--   cotizaciones.seguimiento_canal        whatsapp | llamada | correo | visita
--   contacto_id                           el panel manda el contacto elegido de la lista; debe ser de ese cliente
-- Solo actúa si el panel manda las claves seguimiento_canal / contacto_id; sin ellas, guardar_cotizacion se comporta como antes.
-- La tarea de seguimiento pendiente pasa al responsable elegido y anota el canal en su detalle.
-- Datos existentes: NO se tocan (columnas nuevas en blanco = como hoy: la tarea queda con el comercial del cliente).
-- Reversión: supabase/revertir/20270831000100_seguimiento_responsable.sql
set search_path = public, extensions;

alter table public.cotizaciones
  add column if not exists seguimiento_responsable uuid references public.usuarios (id) on delete set null,
  add column if not exists seguimiento_canal text constraint cotizaciones_seguimiento_canal_check
    check (seguimiento_canal in ('whatsapp', 'llamada', 'correo', 'visita'));
comment on column public.cotizaciones.seguimiento_responsable is 'F7: quién hace el próximo seguimiento (en blanco = el comercial del cliente).';
comment on column public.cotizaciones.seguimiento_canal is 'F7: por dónde se hace el próximo seguimiento.';

-- Revisa responsable, canal y contacto (interna). Devuelve lo que se guarda.
create or replace function public.cotizacion_seguimiento_campos(p_cliente uuid, p_datos jsonb,
  out responsable uuid, out canal text, out con_contacto boolean, out contacto uuid)
language plpgsql stable
set search_path = public as $$
begin
  if p_datos ? 'seguimiento_canal' then
    canal := nullif(p_datos ->> 'seguimiento_canal', '');
    responsable := nullif(p_datos ->> 'seguimiento_responsable', '')::uuid;
    if nullif(p_datos ->> 'proximo_seguimiento', '') is null then
      canal := null; responsable := null;
    else
      if canal is null or canal not in ('whatsapp', 'llamada', 'correo', 'visita') then
        raise exception 'Elija el canal del seguimiento: WhatsApp, llamada, correo o visita.';
      end if;
      if responsable is null then raise exception 'Elija quién hace el seguimiento.'; end if;
      if not exists (select 1 from public.usuarios where id = responsable and activo) then
        raise exception 'El responsable del seguimiento no es un usuario activo.';
      end if;
    end if;
  end if;
  con_contacto := p_datos ? 'contacto_id';
  if con_contacto then
    contacto := nullif(p_datos ->> 'contacto_id', '')::uuid;
    if contacto is not null and not exists (select 1 from public.clientes_contactos where id = contacto and cliente_id = p_cliente) then
      raise exception 'El contacto elegido no es de este cliente.';
    end if;
  end if;
end $$;

do $$
declare
  v_src text := replace(pg_get_functiondef('public.guardar_cotizacion(uuid,jsonb,jsonb,jsonb)'::regprocedure), E'\r\n', E'\n');
  v_de text := E'  return v_id;\n';
  v_a  text := E'  if p_datos ? ''seguimiento_canal'' or p_datos ? ''contacto_id'' then   -- F7\n'
            || E'    perform public.cotizacion_seguimiento_guardar(v_id, p_datos);\n'
            || E'  end if;\n' || v_de;
begin
  if position(v_de in v_src) = 0 or position('F7' in v_src) > 0 then
    raise exception 'guardar_cotizacion cambió: revise la migración F7.';
  end if;
  -- La función que guarda se crea antes del parche (plpgsql la resuelve al ejecutar).
  execute replace(v_src, v_de, v_a);
end $$;

create or replace function public.cotizacion_seguimiento_guardar(p_cotizacion uuid, p_datos jsonb)
returns void language plpgsql security definer
set search_path = public as $$
declare
  c public.cotizaciones;
  x record;
begin
  select * into c from public.cotizaciones where id = p_cotizacion;
  select * into x from public.cotizacion_seguimiento_campos(c.cliente_id, p_datos);
  if p_datos ? 'seguimiento_canal' then
    update public.cotizaciones set seguimiento_responsable = x.responsable, seguimiento_canal = x.canal where id = p_cotizacion;
  end if;
  if x.con_contacto and x.contacto is not null then
    update public.cotizaciones set contacto_id = x.contacto where id = p_cotizacion;
  end if;
end $$;

-- La versión nueva hereda responsable y canal.
create or replace function public.cotizacion_seguimiento_heredar()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  if new.anterior_id is not null and new.seguimiento_canal is null then
    select seguimiento_responsable, seguimiento_canal into new.seguimiento_responsable, new.seguimiento_canal
      from public.cotizaciones where id = new.anterior_id;
  end if;
  return new;
end $$;
drop trigger if exists cotizacion_seguimiento_heredar on public.cotizaciones;
create trigger cotizacion_seguimiento_heredar before insert on public.cotizaciones
  for each row execute function public.cotizacion_seguimiento_heredar();

-- La tarea de seguimiento pendiente: responsable y canal (corre después de tareas_desde_cotizacion, por nombre).
create or replace function public.tarea_seguimiento_responsable()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  v_canal text := case new.seguimiento_canal when 'whatsapp' then 'WhatsApp' when 'llamada' then 'Llamada'
                    when 'correo' then 'Correo' when 'visita' then 'Visita' end;
begin
  if new.seguimiento_responsable is null and new.seguimiento_canal is null then return new; end if;
  update public.tareas_comerciales
     set responsable_id = coalesce(new.seguimiento_responsable, responsable_id),
         detalle = case when v_canal is not null and (detalle is null or detalle like 'Canal: %') then 'Canal: ' || v_canal else detalle end,
         actualizado_en = now()
   where cotizacion_id = new.id and origen = 'cotizacion' and estado = 'pendiente'
     and (responsable_id is distinct from coalesce(new.seguimiento_responsable, responsable_id)
          or (v_canal is not null and (detalle is null or detalle like 'Canal: %') and detalle is distinct from 'Canal: ' || v_canal));
  return new;
end $$;
drop trigger if exists tareas_seguimiento_responsable on public.cotizaciones;
create trigger tareas_seguimiento_responsable after insert or update of seguimiento_responsable, seguimiento_canal, proximo_seguimiento, estado
  on public.cotizaciones for each row execute function public.tarea_seguimiento_responsable();

revoke all on function public.cotizacion_seguimiento_campos(uuid, jsonb), public.cotizacion_seguimiento_guardar(uuid, jsonb),
  public.cotizacion_seguimiento_heredar(), public.tarea_seguimiento_responsable() from public, anon, authenticated;

-- Reversión de 20270503000100_whatsapp_w3b.sql.
-- Se detiene si ya hay contactos cargados por el equipo (manual, desde WhatsApp o desde un prospecto): los
-- copiados del catálogo de clientes se pueden quitar porque siguen en Catálogos → Clientes.
-- Las conversaciones que se unieron a un cliente y las archivadas se quedan como están.
set search_path = public, extensions;

do $$
begin
  if exists (select 1 from public.clientes_contactos where origen <> 'catalogo') then
    raise exception 'Hay contactos de clientes cargados después de W3b; la reversión se detiene para no perderlos.';
  end if;
end $$;

drop trigger if exists wa_conversacion_a_contacto on public.wa_conversaciones;
drop trigger if exists prospectos_contactos_al_cliente on public.prospectos;
drop function if exists public.wa_archivar_inactivas();
drop function if exists public.wa_inactivas();
drop function if exists public.wa_archivar(uuid);
drop function if exists public.wa_clasificar(uuid, text, uuid);
drop function if exists public.prospecto_contactos_al_cliente();
drop function if exists public.cliente_contacto_quitar(uuid);
drop function if exists public.cliente_contacto_guardar(uuid, uuid, text, text, text, text, boolean);
drop function if exists public.wa_conversacion_a_contacto();
drop function if exists public.wa_unir_por_contacto(uuid);
drop table if exists public.clientes_contactos;
drop function if exists public.wa_mismo_numero(text, text);
drop function if exists public.cliente_contacto_puede(uuid);
alter table public.wa_conversaciones drop column if exists unida_por_contacto_en;

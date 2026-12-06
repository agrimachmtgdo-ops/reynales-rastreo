-- Revierte 20270607000200_telefonos_contactos: devuelve los teléfonos y los datos sueltos del cliente como estaban.
set search_path = public, extensions;
update public.clientes_contactos k set telefono = r.antes
  from public.contactos_telefono_correccion r
 where r.tipo = 'contacto' and r.estado = 'corregido' and r.fila_id = k.id and k.telefono = r.despues;
alter table public.clientes disable trigger clientes_telefono;
update public.clientes c set whatsapp = r.antes, contacto = r.contacto_antes
  from public.contactos_telefono_correccion r
 where r.tipo = 'cliente' and r.fila_id = c.id;
alter table public.clientes enable trigger clientes_telefono;
drop table if exists public.contactos_telefono_correccion;

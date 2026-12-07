-- Corrección 1 · corrección ÚNICA de los teléfonos de contactos guardados sin código de país.
-- Va aparte de 20270607000100_envio_persona_correcta (que ya exige el código al guardar) y se aplica una sola vez.
--
-- * 8 dígitos que empiezan en 6 o 7 (celular de Bolivia) → se agrega 591.
-- * Lo demás que no tiene código (9 dígitos que empiezan en 9, números cortos, etc.) NO se toca: queda «dudoso».
-- * Si al corregir el número ya es de otro contacto del mismo cliente, queda «dudoso» (no se duplica).
-- * Los números corregidos se unen a sus conversaciones de WhatsApp (si son de un solo cliente).
-- * El WhatsApp y la persona de contacto sueltos de cada cliente pasan a ser los del contacto principal.
-- Todo queda anotado en contactos_telefono_correccion; al final se muestra el reporte.
-- Reversión: supabase/revertir/20270607000200_telefonos_contactos.sql
set search_path = public, extensions;

create table if not exists public.contactos_telefono_correccion (
  id           bigserial primary key,
  tipo         text not null check (tipo in ('contacto', 'cliente')),
  fila_id      uuid not null,
  cliente      text not null,
  nombre       text,
  antes        text,
  despues      text,
  contacto_antes text,
  estado       text not null check (estado in ('corregido', 'dudoso', 'actualizado')),
  motivo       text,
  hecho_en     timestamptz not null default now()
);
comment on table public.contactos_telefono_correccion is 'Corrección 1: reporte (y respaldo) de la corrección única de teléfonos de contactos.';
alter table public.contactos_telefono_correccion enable row level security;
drop policy if exists contactos_telefono_correccion_leer on public.contactos_telefono_correccion;
create policy contactos_telefono_correccion_leer on public.contactos_telefono_correccion
  for select to authenticated using (public.es_administrador() or public.tiene_perfil('gerencia'));
revoke all on public.contactos_telefono_correccion from anon;
revoke insert, update, delete, truncate on public.contactos_telefono_correccion from authenticated;
grant select on public.contactos_telefono_correccion to authenticated;

do $correccion$
declare
  k record;
  v_nuevo text;
begin
  for k in
    select cc.*, c.razon_social from public.clientes_contactos cc join public.clientes c on c.id = cc.cliente_id
     where cc.telefono is not null
       and (public.normalizar_telefono('+' || cc.telefono) is distinct from '+' || cc.telefono or length(cc.telefono) < 10)
     order by c.razon_social, cc.nombre
  loop
    v_nuevo := case when k.telefono ~ '^[67][0-9]{7}$' then substr(public.normalizar_telefono('+591' || k.telefono), 2) end;
    if v_nuevo is not null and exists (select 1 from public.clientes_contactos x
                                         where x.cliente_id = k.cliente_id and x.telefono = v_nuevo and x.id <> k.id) then
      insert into public.contactos_telefono_correccion (tipo, fila_id, cliente, nombre, antes, despues, estado, motivo)
      values ('contacto', k.id, k.razon_social, k.nombre, k.telefono, null, 'dudoso', 'Con +591 repite otro contacto del mismo cliente');
    elsif v_nuevo is not null then
      update public.clientes_contactos set telefono = v_nuevo where id = k.id;
      perform public.wa_unir_por_contacto(k.id);
      insert into public.contactos_telefono_correccion (tipo, fila_id, cliente, nombre, antes, despues, estado, motivo)
      values ('contacto', k.id, k.razon_social, k.nombre, k.telefono, v_nuevo, 'corregido', '8 dígitos: se agregó +591');
    else
      insert into public.contactos_telefono_correccion (tipo, fila_id, cliente, nombre, antes, despues, estado, motivo)
      values ('contacto', k.id, k.razon_social, k.nombre, k.telefono, null, 'dudoso',
              case when length(k.telefono) = 9 and left(k.telefono, 1) = '9' then 'Parece de Perú (falta +51): revisar a mano'
                   when length(k.telefono) = 8 then '8 dígitos que no empiezan en 6 o 7 (no es celular de Bolivia): revisar a mano'
                   else 'Sin código de país o incompleto: revisar a mano' end);
    end if;
  end loop;

  -- El WhatsApp y la persona de contacto sueltos del cliente = los del contacto principal.
  for k in
    select c.id, c.razon_social, c.contacto, c.whatsapp, p.nombre, p.telefono
      from public.clientes c join public.clientes_contactos p on p.cliente_id = c.id and p.principal
     where c.contacto is distinct from p.nombre
        or (p.telefono is not null and length(p.telefono) >= 10 and c.whatsapp is distinct from '+' || p.telefono)
  loop
    update public.clientes
       set contacto = k.nombre,
           whatsapp = case when k.telefono is not null and length(k.telefono) >= 10 then '+' || k.telefono else whatsapp end
     where id = k.id;
    insert into public.contactos_telefono_correccion (tipo, fila_id, cliente, nombre, antes, despues, contacto_antes, estado, motivo)
    values ('cliente', k.id, k.razon_social, k.nombre, k.whatsapp,
            case when k.telefono is not null and length(k.telefono) >= 10 then '+' || k.telefono else k.whatsapp end,
            k.contacto, 'actualizado',
            format('Datos sueltos del cliente = contacto principal (antes: %s)', coalesce(k.contacto, 'sin nombre')));
  end loop;
end
$correccion$;

-- ── Reporte ─────────────────────────────────────────────────────────────────────────────────
select 'RESUMEN' as que, null as cliente, null as contacto, null as antes, null as despues,
       format('%s corregidos · %s dudosos para revisar a mano · %s clientes actualizados',
              count(*) filter (where estado = 'corregido'), count(*) filter (where estado = 'dudoso'),
              count(*) filter (where estado = 'actualizado')) as detalle, 0 as orden
  from public.contactos_telefono_correccion
union all
select upper(estado), cliente, nombre, antes, despues, motivo,
       case estado when 'dudoso' then 1 when 'corregido' then 2 else 3 end
  from public.contactos_telefono_correccion
 order by orden, cliente, contacto;

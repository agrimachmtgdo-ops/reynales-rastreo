-- E2 · Contactos que pueden aprobar y firmar (revisión del módulo de cotización del 12-dic-2026).
--  * clientes_contactos.puede_aprobar y puede_firmar (sí/no, por defecto «no»). Se cambian con
--    cliente_contacto_facultades, desde Catálogos → Clientes (los mismos que cambian los contactos).
--  * «Acepto la proforma» por WhatsApp aprueba solo si el número es de un contacto con «puede aprobar».
--    Si es contacto pero no puede aprobar, no se aprueba: queda una tarea, igual que un número no registrado
--    (resultado «no_contacto»). «Tengo una consulta» sigue igual.
--  * El enlace de firma del contrato solo se prepara para un contacto con «puede firmar».
--  * La constancia del envío guarda también el cargo del contacto (para el bloque de firma del comprador).
-- Las aprobaciones, envíos y contratos ya registrados no cambian. Nadie queda marcado: hay que marcar a cada
-- persona en Catálogos → Clientes.
-- Reversión: supabase/revertir/20270816000100_contactos_facultades.sql
set search_path = public, extensions;

alter table public.clientes_contactos
  add column if not exists puede_aprobar boolean not null default false,
  add column if not exists puede_firmar  boolean not null default false;
comment on column public.clientes_contactos.puede_aprobar is 'E2: su «Acepto» por WhatsApp aprueba la proforma.';
comment on column public.clientes_contactos.puede_firmar  is 'E2: puede recibir el enlace y firmar el contrato por el cliente.';

create or replace function public.cliente_contacto_facultades(p_contacto uuid, p_aprobar boolean, p_firmar boolean)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_cliente uuid;
begin
  select cliente_id into v_cliente from public.clientes_contactos where id = p_contacto;
  if v_cliente is null then raise exception 'Contacto no encontrado.'; end if;
  if not public.cliente_contacto_puede(v_cliente) then
    raise exception 'Solo administración, gerencia, logística o el comercial del cliente cambian sus contactos.' using errcode = '42501';
  end if;
  update public.clientes_contactos
     set puede_aprobar = coalesce(p_aprobar, false), puede_firmar = coalesce(p_firmar, false)
   where id = p_contacto;
end $$;
revoke all on function public.cliente_contacto_facultades(uuid, boolean, boolean) from public, anon;
grant execute on function public.cliente_contacto_facultades(uuid, boolean, boolean) to authenticated;

-- Cambios puntuales en las funciones vigentes (algunas tienen fines de línea CRLF en producción: se normalizan).
do $$
declare
  v_src text;
  v_de1 text := E'  v_contacto boolean;\n';
  v_a1  text := E'  v_contacto boolean;\n  v_aprueba boolean;\n';
  v_de2 text := E'  v_contacto := exists (select 1 from public.clientes_contactos where cliente_id = c.cliente_id and telefono = v_tel);\n';
  v_a2  text := v_de2 || E'  v_aprueba := exists (select 1 from public.clientes_contactos where cliente_id = c.cliente_id and telefono = v_tel and puede_aprobar);\n';
  v_de3 text := E'  elsif v_resp = ''consulta'' then\n';
  v_a3  text := E'  elsif v_resp = ''acepto'' and not v_aprueba then\n'
    || E'    v_resultado := ''no_contacto'';\n'
    || E'    v_tarea := public.wa_proforma_tarea(e, c, ''Revisar aceptación de la proforma '' || v_cod || '': el contacto no puede aprobar'',\n'
    || E'      ''Respondió «'' || new.texto || ''» desde +'' || coalesce(v_tel, ''?'') || '', que es contacto del cliente pero no está marcado «Puede aprobar». ''\n'
    || E'      || ''No se aprobó: confirme con el cliente y registre la aprobación a mano o marque al contacto en Catálogos → Clientes.'');\n'
    || v_de3;
begin
  v_src := replace(pg_get_functiondef('public.wa_proforma_respuesta()'::regprocedure), E'\r\n', E'\n');
  if position(v_de1 in v_src) = 0 or position(v_de2 in v_src) = 0 or position(v_de3 in v_src) = 0 then
    raise exception 'wa_proforma_respuesta cambió: revise la migración E2.';
  end if;
  execute replace(replace(replace(v_src, v_de1, v_a1), v_de2, v_a2), v_de3, v_a3);
end $$;

do $$
declare
  v_src text;
  v_de text := E'  if ct.telefono is null then raise exception ''El contacto no tiene número de WhatsApp.''; end if;\n';
  v_a  text := v_de
    || E'  if not ct.puede_firmar then\n'
    || E'    raise exception ''% no está autorizado para firmar por el cliente. Márquelo «Puede firmar» en Catálogos → Clientes o elija a otra persona.'', ct.nombre;\n'
    || E'  end if;\n';
begin
  v_src := replace(pg_get_functiondef('public.contrato_enlace_preparar(uuid,uuid)'::regprocedure), E'\r\n', E'\n');
  if position(v_de in v_src) = 0 then raise exception 'contrato_enlace_preparar cambió: revise la migración E2.'; end if;
  execute replace(v_src, v_de, v_a);
end $$;

do $$
declare
  v_src text;
  v_de text := '''contacto'', e.contacto_nombre, ''telefono'', e.telefono, ''modo'', p_modo)';
  v_a  text := '''contacto'', e.contacto_nombre, ''cargo'', e.contacto_cargo, ''telefono'', e.telefono, ''modo'', p_modo)';
begin
  v_src := replace(pg_get_functiondef('public.contrato_enlace_registrar(uuid,text,text,uuid)'::regprocedure), E'\r\n', E'\n');
  if position(v_de in v_src) = 0 then raise exception 'contrato_enlace_registrar cambió: revise la migración E2.'; end if;
  execute replace(v_src, v_de, v_a);
end $$;

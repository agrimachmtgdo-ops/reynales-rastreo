-- Reversión de E2 (20270816000100_contactos_facultades): las funciones vuelven a su texto anterior y se quitan
-- las dos columnas (se pierde quién estaba marcado «puede aprobar» / «puede firmar»).
set search_path = public, extensions;

do $$
declare
  v_src text;
  v_bloque text := E'  elsif v_resp = ''acepto'' and not v_aprueba then\n'
    || E'    v_resultado := ''no_contacto'';\n'
    || E'    v_tarea := public.wa_proforma_tarea(e, c, ''Revisar aceptación de la proforma '' || v_cod || '': el contacto no puede aprobar'',\n'
    || E'      ''Respondió «'' || new.texto || ''» desde +'' || coalesce(v_tel, ''?'') || '', que es contacto del cliente pero no está marcado «Puede aprobar». ''\n'
    || E'      || ''No se aprobó: confirme con el cliente y registre la aprobación a mano o marque al contacto en Catálogos → Clientes.'');\n';
  v_linea text := E'  v_aprueba := exists (select 1 from public.clientes_contactos where cliente_id = c.cliente_id and telefono = v_tel and puede_aprobar);\n';
begin
  v_src := replace(pg_get_functiondef('public.wa_proforma_respuesta()'::regprocedure), E'\r\n', E'\n');
  if position(v_bloque in v_src) > 0 then
    execute replace(replace(replace(v_src, v_bloque, ''), v_linea, ''), E'  v_aprueba boolean;\n', '');
  end if;

  v_src := replace(pg_get_functiondef('public.contrato_enlace_preparar(uuid,uuid)'::regprocedure), E'\r\n', E'\n');
  execute replace(v_src,
    E'  if not ct.puede_firmar then\n'
    || E'    raise exception ''% no está autorizado para firmar por el cliente. Márquelo «Puede firmar» en Catálogos → Clientes o elija a otra persona.'', ct.nombre;\n'
    || E'  end if;\n', '');

  v_src := replace(pg_get_functiondef('public.contrato_enlace_registrar(uuid,text,text,uuid)'::regprocedure), E'\r\n', E'\n');
  execute replace(v_src, ', ''cargo'', e.contacto_cargo', '');
end $$;

drop function if exists public.cliente_contacto_facultades(uuid, boolean, boolean);
alter table public.clientes_contactos drop column if exists puede_aprobar, drop column if exists puede_firmar;

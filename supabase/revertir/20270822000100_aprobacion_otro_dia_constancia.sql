-- Revierte E10: la aprobación «por teléfono» vuelve a aceptarse con fecha de otro día sin constancia subida.
set search_path = public, extensions;

do $$
declare
  v_src text;
  v_de text := E'  -- E10: con fecha de otro día, la constancia subida es obligatoria.\n'
    || E'  if v_dia <> (now() at time zone ''America/La_Paz'')::date\n'
    || E'     and not exists (select 1 from public.documentos_comerciales where cotizacion_id = p_id and anulado_en is null\n'
    || E'                       and tipo in (''aceptacion'', ''proforma'', ''contrato'')) then\n'
    || E'    raise exception ''La aprobación es del % (otro día): suba primero la constancia del cliente (proforma firmada, correo o captura de WhatsApp) en Documentos.'',\n'
    || E'      to_char(v_dia, ''DD/MM/YYYY'');\n'
    || E'  end if;\n';
begin
  v_src := replace(pg_get_functiondef('public.aprobar_cotizacion(uuid,text,text,timestamptz)'::regprocedure), E'\r\n', E'\n');
  if position(v_de in v_src) = 0 then raise exception 'aprobar_cotizacion no tiene el cambio de E10.'; end if;
  execute replace(v_src, v_de, '');
end $$;

-- E10 · Aprobación manual con fecha de otro día: exige constancia subida (revisión del 12-dic-2026).
-- «Aprobó por teléfono» se acepta solo con la fecha de hoy. Si la aprobación se registra con la fecha de
-- otro día (ayer o antes), hace falta una constancia del cliente ya subida en Documentos: proforma firmada,
-- correo o captura de WhatsApp (tipos aceptacion, proforma o contrato), sea cual sea el tipo elegido.
-- Las aprobaciones ya registradas no cambian.
-- Reversión: supabase/revertir/20270822000100_aprobacion_otro_dia_constancia.sql
set search_path = public, extensions;

do $$
declare
  v_src text;
  v_de text := E'  if p_tipo = ''documento'' then\n';
  v_a  text := E'  -- E10: con fecha de otro día, la constancia subida es obligatoria.\n'
    || E'  if v_dia <> (now() at time zone ''America/La_Paz'')::date\n'
    || E'     and not exists (select 1 from public.documentos_comerciales where cotizacion_id = p_id and anulado_en is null\n'
    || E'                       and tipo in (''aceptacion'', ''proforma'', ''contrato'')) then\n'
    || E'    raise exception ''La aprobación es del % (otro día): suba primero la constancia del cliente (proforma firmada, correo o captura de WhatsApp) en Documentos.'',\n'
    || E'      to_char(v_dia, ''DD/MM/YYYY'');\n'
    || E'  end if;\n'
    || v_de;
begin
  v_src := replace(pg_get_functiondef('public.aprobar_cotizacion(uuid,text,text,timestamptz)'::regprocedure), E'\r\n', E'\n');
  if position(v_de in v_src) = 0 then raise exception 'aprobar_cotizacion cambió: revise la migración E10.'; end if;
  execute replace(v_src, v_de, v_a);
end $$;

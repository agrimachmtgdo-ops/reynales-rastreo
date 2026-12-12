-- Revierte E8: la respuesta a la proforma vuelve a reconocerse solo por el texto del botón,
-- y se quita wa_mensajes.boton_id (se pierde el identificador guardado de los botones pulsados).
set search_path = public, extensions;

do $$
declare
  v_src text;
  v_de text := E'    when lower(new.boton_id) in (''acepto'', ''consulta'') then lower(new.boton_id)   -- E8: primero el botón\n';
begin
  v_src := replace(pg_get_functiondef('public.wa_proforma_respuesta()'::regprocedure), E'\r\n', E'\n');
  if position(v_de in v_src) = 0 then raise exception 'wa_proforma_respuesta no tiene el cambio de E8.'; end if;
  execute replace(v_src, v_de, '');
end $$;

do $$
declare
  v_src text;
  v_de1 text := E'nombre_archivo, responde_a, estado, momento, edita_a, media_estado, boton_id)';
  v_a1  text := E'nombre_archivo, responde_a, estado, momento, edita_a, media_estado)';
  v_de2 text := E'          case when v_media ->> ''id'' is not null then ''pendiente'' end,\n'
    || E'          left(case v_tipo when ''button'' then p_mensaje -> ''button'' ->> ''payload''\n'
    || E'                           when ''interactive'' then coalesce(p_mensaje -> ''interactive'' -> ''button_reply'' ->> ''id'',\n'
    || E'                                                             p_mensaje -> ''interactive'' -> ''list_reply'' ->> ''id'') end, 256))   -- E8\n';
  v_a2  text := E'          case when v_media ->> ''id'' is not null then ''pendiente'' end)\n';
begin
  v_src := replace(pg_get_functiondef('public.wa_guardar_mensaje(jsonb,text,text,text,text,text)'::regprocedure), E'\r\n', E'\n');
  if position(v_de1 in v_src) = 0 or position(v_de2 in v_src) = 0 then
    raise exception 'wa_guardar_mensaje no tiene el cambio de E8.';
  end if;
  execute replace(replace(v_src, v_de1, v_a1), v_de2, v_a2);
end $$;

alter table public.wa_mensajes drop column if exists boton_id;

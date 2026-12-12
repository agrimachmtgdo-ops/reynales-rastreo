-- E8 · Respuesta a la proforma reconocida por el identificador del botón (revisión del 12-dic-2026).
--  * wa_mensajes.boton_id guarda el identificador del botón que pulsó el cliente: el «id» del botón
--    interactivo (acepto / consulta) o el «payload» del botón de la plantilla.
--  * wa_proforma_respuesta decide primero por ese identificador y, si no viene (mensajes anteriores,
--    plantilla sin payload), por el texto del botón, como hasta hoy.
-- La revisión de la plantilla antes de enviar (dos botones y el PDF como encabezado) está en la función
-- whatsapp-enviar (hay que republicarla). Los mensajes ya guardados no cambian.
-- Reversión: supabase/revertir/20270821000100_respuesta_por_boton.sql
set search_path = public, extensions;

alter table public.wa_mensajes
  add column if not exists boton_id text check (boton_id is null or length(boton_id) <= 256);
comment on column public.wa_mensajes.boton_id is
  'E8: identificador del botón pulsado (id del botón interactivo o payload del botón de plantilla).';

do $$
declare
  v_src text;
  v_de1 text := E'nombre_archivo, responde_a, estado, momento, edita_a, media_estado)';
  v_a1  text := E'nombre_archivo, responde_a, estado, momento, edita_a, media_estado, boton_id)';
  v_de2 text := E'          case when v_media ->> ''id'' is not null then ''pendiente'' end)\n  on conflict (wa_id) do nothing';
  v_a2  text := E'          case when v_media ->> ''id'' is not null then ''pendiente'' end,\n'
    || E'          left(case v_tipo when ''button'' then p_mensaje -> ''button'' ->> ''payload''\n'
    || E'                           when ''interactive'' then coalesce(p_mensaje -> ''interactive'' -> ''button_reply'' ->> ''id'',\n'
    || E'                                                             p_mensaje -> ''interactive'' -> ''list_reply'' ->> ''id'') end, 256))   -- E8\n'
    || E'  on conflict (wa_id) do nothing';
begin
  v_src := replace(pg_get_functiondef('public.wa_guardar_mensaje(jsonb,text,text,text,text,text)'::regprocedure), E'\r\n', E'\n');
  if position(v_de1 in v_src) = 0 or position(v_de2 in v_src) = 0 then
    raise exception 'wa_guardar_mensaje cambió: revise la migración E8.';
  end if;
  execute replace(replace(v_src, v_de1, v_a1), v_de2, v_a2);
end $$;

do $$
declare
  v_src text;
  v_de text := E'  v_resp := case\n    when new.texto ilike ''acepto%'' then ''acepto''\n';
  v_a  text := E'  v_resp := case\n'
    || E'    when lower(new.boton_id) in (''acepto'', ''consulta'') then lower(new.boton_id)   -- E8: primero el botón\n'
    || E'    when new.texto ilike ''acepto%'' then ''acepto''\n';
begin
  v_src := replace(pg_get_functiondef('public.wa_proforma_respuesta()'::regprocedure), E'\r\n', E'\n');
  if position(v_de in v_src) = 0 then raise exception 'wa_proforma_respuesta cambió: revise la migración E8.'; end if;
  execute replace(v_src, v_de, v_a);
end $$;

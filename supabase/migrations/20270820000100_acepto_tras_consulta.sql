-- E7 · «Acepto» después de «Tengo una consulta» (revisión del módulo de cotización del 12-dic-2026).
-- Hasta hoy solo valía la primera respuesta a cada envío de la proforma: si el cliente pulsaba
-- «Tengo una consulta» y, ya aclarada, pulsaba «Acepto la proforma», el «Acepto» se ignoraba.
-- Ahora:
--  * «Acepto» después de una consulta se procesa igual que un «Acepto» directo (con las mismas
--    revisiones: contacto, vigencia y validez). La respuesta del envío pasa a «acepto».
--  * Una segunda «consulta» sobre el mismo envío no crea otra tarea.
--  * Después de un «Acepto» ya registrado, se sigue ignorando cualquier otra respuesta.
-- La consulta queda en el historial de la cotización (evento respuesta_whatsapp) y su tarea no se borra.
-- Reversión: supabase/revertir/20270820000100_acepto_tras_consulta.sql
set search_path = public, extensions;

do $$
declare
  v_src text;
  v_de1 text := E'  if e.id is null or e.respuesta is not null then return new; end if;';
  v_a1  text := E'  if e.id is null or e.respuesta is not distinct from ''acepto'' then return new; end if;';
  v_de2 text := E'  if v_resp is null then return new; end if;\n';
  v_a2  text := v_de2
    || E'  if e.respuesta = ''consulta'' and v_resp = ''consulta'' then return new; end if;   -- E7: consulta repetida\n';
begin
  v_src := replace(pg_get_functiondef('public.wa_proforma_respuesta()'::regprocedure), E'\r\n', E'\n');
  if position(v_de1 in v_src) = 0 or position(v_de2 in v_src) = 0 then
    raise exception 'wa_proforma_respuesta cambió: revise la migración E7.';
  end if;
  execute replace(replace(v_src, v_de1, v_a1), v_de2, v_a2);
end $$;

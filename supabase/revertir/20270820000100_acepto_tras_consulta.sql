-- Revierte E7: vuelve a valer solo la primera respuesta a cada envío de la proforma.
-- Las respuestas ya registradas no cambian.
set search_path = public, extensions;

do $$
declare
  v_src text;
  v_de1 text := E'  if e.id is null or e.respuesta is not distinct from ''acepto'' then return new; end if;';
  v_a1  text := E'  if e.id is null or e.respuesta is not null then return new; end if;';
  v_de2 text := E'  if e.respuesta = ''consulta'' and v_resp = ''consulta'' then return new; end if;   -- E7: consulta repetida\n';
begin
  v_src := replace(pg_get_functiondef('public.wa_proforma_respuesta()'::regprocedure), E'\r\n', E'\n');
  if position(v_de1 in v_src) = 0 or position(v_de2 in v_src) = 0 then
    raise exception 'wa_proforma_respuesta no tiene el cambio de E7.';
  end if;
  execute replace(replace(v_src, v_de1, v_a1), v_de2, '');
end $$;

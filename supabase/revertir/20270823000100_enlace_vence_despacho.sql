-- Revierte E11: el enlace de firma vuelve a vencer siempre a los 7 días. Los enlaces ya enviados no cambian.
set search_path = public, extensions;

do $$
declare
  v_src text;
  v_de1 text := E'  v_cli text;\n  v_vence timestamptz;\nbegin\n';
  v_a1  text := E'  v_cli text;\nbegin\n';
  v_de2 text := E'  -- E11: vence a los 7 días o al terminar el plazo de despacho, lo que ocurra primero.\n'
    || E'  v_vence := least(now() + interval ''7 days'', ((c.despacho_hasta + 1)::timestamp at time zone ''America/La_Paz''));\n'
    || E'  if v_vence <= now() then\n'
    || E'    raise exception ''El plazo de despacho terminó el %: cree una nueva versión de la cotización con fechas vigentes antes de enviar el contrato.'',\n'
    || E'      to_char(c.despacho_hasta, ''DD/MM/YYYY'');\n'
    || E'  end if;\n';
  v_de3 text := E'conversacion_id, creado_por, vence_en)\n  values (k.id, v_tok, ct.id, ct.nombre, nullif(btrim(coalesce(ct.cargo, '''')), ''''), ct.telefono, v_conv.id, auth.uid(), v_vence)';
  v_a3  text := E'conversacion_id, creado_por)\n  values (k.id, v_tok, ct.id, ct.nombre, nullif(btrim(coalesce(ct.cargo, '''')), ''''), ct.telefono, v_conv.id, auth.uid())';
  v_de4 text := E'''vence'', to_char((v_vence - interval ''1 second'') at time zone ''America/La_Paz'', ''DD/MM/YYYY''),';
  v_a4  text := E'''vence'', to_char((now() + interval ''7 days'') at time zone ''America/La_Paz'', ''DD/MM/YYYY''),';
begin
  v_src := replace(pg_get_functiondef('public.contrato_enlace_preparar(uuid,uuid)'::regprocedure), E'\r\n', E'\n');
  if position(v_de1 in v_src) = 0 or position(v_de2 in v_src) = 0 or position(v_de3 in v_src) = 0 or position(v_de4 in v_src) = 0 then
    raise exception 'contrato_enlace_preparar no tiene el cambio de E11.';
  end if;
  execute replace(replace(replace(replace(v_src, v_de1, v_a1), v_de2, ''), v_de3, v_a3), v_de4, v_a4);
end $$;

-- E5 · No generar contrato con datos incompletos (revisión del módulo de cotización del 12-dic-2026).
-- emitir_contrato se detiene, con un mensaje que dice qué falta, si el cliente no tiene:
--  * dirección;
--  * ciudad en la dirección (la dirección es texto libre: se toma como completa cuando tiene al menos dos partes
--    separadas por coma, «Calle 1 # 2-3, Cali», la misma regla del aviso D1 de la cotización);
--  * NIT/RUC;
--  * al menos un contacto marcado «Puede firmar» (E2).
-- Antes el contrato salía igual y quedaba una tarea «Completar datos del cliente». Los contratos ya generados
-- no cambian (si ya existe uno vigente, se devuelve como antes).
-- Requiere E2 (20270816000100_contactos_facultades). Reversión: supabase/revertir/20270817000100_contrato_datos_completos.sql
set search_path = public, extensions;

create or replace function public.cliente_faltantes_contrato(p_cliente uuid)
returns text[] language sql stable security definer
set search_path = public as $$
  select array_remove(array[
    case when nullif(btrim(coalesce(cli.direccion, '')), '') is null then 'dirección (con ciudad)' end,
    case when nullif(btrim(coalesce(cli.direccion, '')), '') is not null
          and (select count(*) from unnest(string_to_array(cli.direccion, ',')) x where btrim(x) <> '') < 2
         then 'la ciudad en la dirección (después de una coma)' end,
    case when nullif(btrim(coalesce(cli.nit_ruc, '')), '') is null then 'NIT/RUC' end,
    case when not exists (select 1 from public.clientes_contactos k where k.cliente_id = cli.id and k.puede_firmar)
         then 'un contacto marcado «Puede firmar»' end], null)
  from public.clientes cli where cli.id = p_cliente
$$;
comment on function public.cliente_faltantes_contrato(uuid) is 'E5: datos del cliente que faltan para generar el contrato (vacío = completo).';
revoke all on function public.cliente_faltantes_contrato(uuid) from public, anon;
grant execute on function public.cliente_faltantes_contrato(uuid) to authenticated;

do $$
declare
  v_src text;
  v_de text := E'  loop\n    v_cod := ';
  v_a  text := E'  -- E5 · Con datos del cliente incompletos no se genera: el mensaje dice qué falta.\n'
    || E'  v_falta := public.cliente_faltantes_contrato(c.cliente_id);\n'
    || E'  if coalesce(array_length(v_falta, 1), 0) > 0 then\n'
    || E'    raise exception ''No se puede generar el contrato: a % le falta %. Complételo en Catálogos → Clientes.'',\n'
    || E'      (select razon_social from public.clientes where id = c.cliente_id), array_to_string(v_falta, '', '');\n'
    || E'  end if;\n'
    || E'  v_falta := null;\n\n'
    || v_de;
begin
  v_src := replace(pg_get_functiondef('public.emitir_contrato(uuid,jsonb)'::regprocedure), E'\r\n', E'\n');
  if position(v_de in v_src) = 0 then raise exception 'emitir_contrato cambió: revise la migración E5.'; end if;
  execute replace(v_src, v_de, v_a);
end $$;

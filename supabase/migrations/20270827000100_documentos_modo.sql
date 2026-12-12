-- F2 · Cómo recibe el cliente los documentos (encargo «Formulario de cotización: pago, validez y seguimiento», 12-dic-2026).
-- «Contra documentos» no decía qué documentos ni cómo llegan. Columna nueva documentos_modo en cotizaciones y condiciones_pedido:
--   copias_electronicas → copias electrónicas (PDF) de los documentos de embarque
--   originales_banco    → originales por vía bancaria (cobranza documentaria)
--   originales_courier  → originales por courier
-- La lista de documentos sigue siendo la de cada regla Incoterm (I5); esto solo dice cómo se entregan.
-- Obligatorio cuando se paga contra documentos: términos «Contra documentos» o saldo «contra documentos» (F1).
-- Solo actúa si el panel manda la clave documentos_modo; sin ella, guardar_* se comportan como antes.
-- Datos existentes: NO se tocan (vacío = sin indicar; se ven igual). Una versión nueva y el pedido lo heredan.
-- Reversión: supabase/revertir/20270827000100_documentos_modo.sql
set search_path = public, extensions;

alter table public.cotizaciones
  add column if not exists documentos_modo text
    constraint cotizaciones_documentos_modo_check check (documentos_modo in ('copias_electronicas', 'originales_banco', 'originales_courier'));
comment on column public.cotizaciones.documentos_modo is
  'F2: cómo recibe el cliente los documentos (copias_electronicas, originales_banco, originales_courier). Vacío = sin indicar.';
alter table public.condiciones_pedido
  add column if not exists documentos_modo text
    constraint condiciones_pedido_documentos_modo_check check (documentos_modo in ('copias_electronicas', 'originales_banco', 'originales_courier'));
comment on column public.condiciones_pedido.documentos_modo is 'F2: cómo recibe el cliente los documentos. Vacío = sin indicar.';

-- Revisa y devuelve cómo se entregan los documentos (interna).
create or replace function public.pago_documentos_modo(p_terminos text, p_datos jsonb)
returns text language plpgsql stable
set search_path = public as $$
declare
  v text := nullif(p_datos ->> 'documentos_modo', '');
begin
  if v is not null and v not in ('copias_electronicas', 'originales_banco', 'originales_courier') then
    raise exception 'Elija cómo recibe los documentos: copias electrónicas, originales por banco u originales por courier.';
  end if;
  if v is null and (p_terminos = 'contra_documentos'
                    or (p_terminos = 'anticipo_y_saldo' and p_datos ->> 'saldo_vence' = 'contra_documentos')) then
    raise exception 'Elija cómo recibe el cliente los documentos (se paga contra documentos).';
  end if;
  return v;
end $$;

do $$
declare
  v_src text;
  f text;
  v_de text;
  v_a  text;
begin
  foreach f in array array['public.guardar_cotizacion(uuid,jsonb,jsonb,jsonb)', 'public.guardar_condiciones_pedido(uuid,jsonb)'] loop
    v_src := replace(pg_get_functiondef(f::regprocedure), E'\r\n', E'\n');
    if f like 'public.guardar_cotizacion%' then
      v_de := E'  perform public.espejar_lineas_cotizacion(v_id);\n';
      v_a  := E'  if p_datos ? ''documentos_modo'' then   -- F2\n'
           || E'    update public.cotizaciones set documentos_modo = public.pago_documentos_modo(v_terminos, p_datos) where id = v_id;\n'
           || E'  end if;\n' || v_de;
    else
      v_de := E'\nend $function$';
      v_a  := E'\n  if p_datos ? ''documentos_modo'' then   -- F2\n'
           || E'    update public.condiciones_pedido set documentos_modo = public.pago_documentos_modo(v_terminos, p_datos) where pedido_id = p_pedido;\n'
           || E'  end if;' || v_de;
    end if;
    if position(v_de in v_src) = 0 or position('F2' in v_src) > 0 then
      raise exception '% cambió: revise la migración F2.', f;
    end if;
    execute replace(v_src, v_de, v_a);
  end loop;
end $$;

-- Versión nueva: hereda cómo se entregan los documentos.
create or replace function public.cotizacion_documentos_heredar()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  if new.anterior_id is not null and new.documentos_modo is null then
    select documentos_modo into new.documentos_modo from public.cotizaciones where id = new.anterior_id;
  end if;
  return new;
end $$;
drop trigger if exists cotizacion_documentos_heredar on public.cotizaciones;
create trigger cotizacion_documentos_heredar before insert on public.cotizaciones
  for each row execute function public.cotizacion_documentos_heredar();

-- Condiciones nuevas de un pedido que viene de una cotización: copian cómo se entregan los documentos.
create or replace function public.condiciones_documentos_de_cotizacion()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  if new.documentos_modo is null then
    select q.documentos_modo into new.documentos_modo
      from public.pedidos p join public.cotizaciones q on q.id = p.cotizacion_id
     where p.id = new.pedido_id;
  end if;
  return new;
end $$;
drop trigger if exists condiciones_documentos_de_cotizacion on public.condiciones_pedido;
create trigger condiciones_documentos_de_cotizacion before insert on public.condiciones_pedido
  for each row execute function public.condiciones_documentos_de_cotizacion();

revoke all on function public.pago_documentos_modo(text, jsonb), public.cotizacion_documentos_heredar(),
  public.condiciones_documentos_de_cotizacion() from public, anon, authenticated;

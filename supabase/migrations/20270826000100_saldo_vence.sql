-- F1 · «¿Cuándo paga el saldo?» (encargo «Formulario de cotización: pago, validez y seguimiento», 12-dic-2026).
-- Hasta hoy el saldo solo se decía con un número de días: 0 = antes de cada embarque, N = a N días.
-- No había forma de decir «contra documentos» ni «en una fecha fija». Columnas nuevas:
--   cotizaciones.saldo_vence / saldo_fecha  y  condiciones_pedido.saldo_vence / saldo_desde / saldo_fecha
--   saldo_vence: antes_embarque | dias_desde | contra_documentos | fecha
--     antes_embarque     → saldo_dias = 0 (igual que hoy)
--     dias_desde         → saldo_dias 1..365 y saldo_desde obligatorio (factura, documento de transporte, llegada)
--     contra_documentos  → sin días; se paga al recibir los documentos (solo con anticipo y saldo)
--     fecha              → sin días; saldo_fecha (no anterior a hoy, hora de La Paz)
--   Con crédito solo valen dias_desde y fecha.
-- Datos existentes: NO se tocan. saldo_vence vacío = dato antiguo y se lee como hasta hoy por saldo_dias
-- (0 → antes de embarque; más de 0 → a días). Por eso las cotizaciones y pedidos actuales se ven igual.
-- guardar_cotizacion y guardar_condiciones_pedido aceptan los datos nuevos solo si el panel los manda
-- (clave saldo_vence en p_datos); sin esa clave se comportan como antes.
-- El pedido copia «cuándo paga el saldo» de su cotización al crearse sus condiciones (disparador),
-- sin cambiar generar_pedido_cotizacion ni vincular_pedido_cotizacion. Una versión nueva lo hereda.
-- Reversión: supabase/revertir/20270826000100_saldo_vence.sql
set search_path = public, extensions;

alter table public.cotizaciones
  add column if not exists saldo_vence text
    constraint cotizaciones_saldo_vence_check check (saldo_vence in ('antes_embarque', 'dias_desde', 'contra_documentos', 'fecha')),
  add column if not exists saldo_fecha date;
comment on column public.cotizaciones.saldo_vence is
  'F1: cuándo se paga el saldo (antes_embarque, dias_desde, contra_documentos, fecha). Vacío = dato antiguo: se lee por saldo_dias.';
comment on column public.cotizaciones.saldo_fecha is 'F1: fecha fija del saldo (solo con saldo_vence = fecha).';

alter table public.condiciones_pedido
  add column if not exists saldo_vence text
    constraint condiciones_pedido_saldo_vence_check check (saldo_vence in ('antes_embarque', 'dias_desde', 'contra_documentos', 'fecha')),
  add column if not exists saldo_desde text
    constraint condiciones_pedido_saldo_desde_check check (saldo_desde in ('factura', 'documento_transporte', 'llegada_destino')),
  add column if not exists saldo_fecha date;
comment on column public.condiciones_pedido.saldo_vence is
  'F1: cuándo se paga el saldo. Vacío = dato antiguo: se lee por saldo_dias.';
comment on column public.condiciones_pedido.saldo_desde is 'F1: desde cuándo corren los días del saldo (como cotizaciones.saldo_desde).';
comment on column public.condiciones_pedido.saldo_fecha is 'F1: fecha fija del saldo.';

-- Revisa «cuándo paga el saldo» y devuelve los días que se guardan en saldo_dias.
-- Sin clave saldo_vence (o vacía) devuelve los días tal como llegaron: comportamiento de siempre.
create or replace function public.pago_saldo_dias(p_terminos text, p_saldo integer, p_datos jsonb)
returns integer language plpgsql stable
set search_path = public as $$
declare
  v text := nullif(p_datos ->> 'saldo_vence', '');
  v_desde text := nullif(p_datos ->> 'saldo_desde', '');
  v_fecha date;
begin
  if v is null or p_terminos not in ('anticipo_y_saldo', 'credito') then return p_saldo; end if;
  if v not in ('antes_embarque', 'dias_desde', 'contra_documentos', 'fecha') then
    raise exception 'Elija cuándo se paga el saldo: antes de cargar, a días, contra documentos o en una fecha fija.';
  end if;
  if p_terminos = 'credito' and v not in ('dias_desde', 'fecha') then
    raise exception 'Con crédito, el saldo se paga a días o en una fecha fija.';
  end if;
  if v = 'antes_embarque' then return 0; end if;
  if v = 'dias_desde' then
    if p_saldo is null or p_saldo < 1 or p_saldo > 365 then raise exception 'Anote en cuántos días se paga el saldo (1 a 365).'; end if;
    if v_desde is null then raise exception 'Elija desde cuándo corren los días del saldo.'; end if;
    if v_desde not in ('factura', 'documento_transporte', 'llegada_destino') then
      raise exception 'Elija desde cuándo corre el saldo: fecha de factura, fecha del B/L o documento de transporte, o llegada a destino.';
    end if;
    return p_saldo;
  end if;
  if v = 'fecha' then
    v_fecha := nullif(p_datos ->> 'saldo_fecha', '')::date;
    if v_fecha is null then raise exception 'Anote la fecha en que se paga el saldo.'; end if;
    if v_fecha < (now() at time zone 'America/La_Paz')::date then raise exception 'La fecha del saldo no puede ser anterior a hoy.'; end if;
  end if;
  return null;   -- contra documentos o fecha fija: sin días
end $$;

-- Los tres datos que se guardan junto con los términos (solo con anticipo y saldo o crédito).
create or replace function public.pago_saldo_campos(p_terminos text, p_datos jsonb,
  out vence text, out desde text, out fecha date)
language plpgsql stable
set search_path = public as $$
begin
  if p_terminos not in ('anticipo_y_saldo', 'credito') then return; end if;
  vence := nullif(p_datos ->> 'saldo_vence', '');
  if vence = 'dias_desde' then desde := nullif(p_datos ->> 'saldo_desde', ''); end if;
  if vence = 'fecha' then fecha := nullif(p_datos ->> 'saldo_fecha', '')::date; end if;
end $$;

-- Parche de guardar_cotizacion y guardar_condiciones_pedido (mismo texto en las dos).
do $$
declare
  v_src text;
  f text;
  v_de0 text := E'  if v_terminos = ''anticipado'' then';
  v_a0  text := E'  v_saldo := public.pago_saldo_dias(v_terminos, v_saldo, p_datos);   -- F1: «¿Cuándo lo paga?»\n' || v_de0;
  v_de1 text := E'    if v_saldo is null then raise exception ''Anote en cuántos días se paga el saldo (0 = antes de cada embarque).''; end if;';
  v_a1  text := E'    if v_saldo is null and coalesce(p_datos ->> ''saldo_vence'', '''') not in (''contra_documentos'', ''fecha'') then raise exception ''Anote en cuántos días se paga el saldo (0 = antes de cada embarque).''; end if;   -- F1';
  v_de2 text := E'    if v_saldo is null or v_saldo <= 0 then raise exception ''Con crédito, anote el plazo en días.''; end if;';
  v_a2  text := E'    if (v_saldo is null or v_saldo <= 0) and coalesce(p_datos ->> ''saldo_vence'', '''') <> ''fecha'' then raise exception ''Con crédito, anote el plazo en días.''; end if;   -- F1';
  v_de3 text;
  v_a3  text;
begin
  foreach f in array array['public.guardar_cotizacion(uuid,jsonb,jsonb,jsonb)', 'public.guardar_condiciones_pedido(uuid,jsonb)'] loop
    v_src := replace(pg_get_functiondef(f::regprocedure), E'\r\n', E'\n');
    if f like 'public.guardar_cotizacion%' then
      v_de3 := E'  where id = v_id;\n\n  delete from public.cotizacion_descuentos';
      v_a3  := E'  where id = v_id;\n'
        || E'  if p_datos ? ''saldo_vence'' then   -- F1\n'
        || E'    update public.cotizaciones set (saldo_vence, saldo_desde, saldo_fecha) =\n'
        || E'      (select x.vence, x.desde, x.fecha from public.pago_saldo_campos(v_terminos, p_datos) x) where id = v_id;\n'
        || E'  end if;\n\n  delete from public.cotizacion_descuentos';
    else
      v_de3 := E'         nota = excluded.nota, actualizado_en = now(), actualizado_por = auth.uid();\n';
      v_a3  := v_de3
        || E'  if p_datos ? ''saldo_vence'' then   -- F1\n'
        || E'    update public.condiciones_pedido set (saldo_vence, saldo_desde, saldo_fecha) =\n'
        || E'      (select x.vence, x.desde, x.fecha from public.pago_saldo_campos(v_terminos, p_datos) x) where pedido_id = p_pedido;\n'
        || E'  end if;\n';
    end if;
    if position(v_de0 in v_src) = 0 or position(v_de1 in v_src) = 0 or position(v_de2 in v_src) = 0 or position(v_de3 in v_src) = 0
       or position('F1' in v_src) > 0 then
      raise exception '% cambió: revise la migración F1.', f;
    end if;
    execute replace(replace(replace(replace(v_src, v_de0, v_a0), v_de1, v_a1), v_de2, v_a2), v_de3, v_a3);
  end loop;
end $$;

-- Versión nueva: hereda cuándo se paga el saldo.
create or replace function public.cotizacion_saldo_vence_heredar()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  if new.anterior_id is not null and new.saldo_vence is null then
    select saldo_vence, saldo_fecha into new.saldo_vence, new.saldo_fecha from public.cotizaciones where id = new.anterior_id;
  end if;
  return new;
end $$;
drop trigger if exists cotizacion_saldo_vence_heredar on public.cotizaciones;
create trigger cotizacion_saldo_vence_heredar before insert on public.cotizaciones
  for each row execute function public.cotizacion_saldo_vence_heredar();

-- Condiciones nuevas de un pedido que viene de una cotización: copian cuándo y desde cuándo se paga el saldo,
-- solo si los términos y los días son los mismos de la cotización.
create or replace function public.condiciones_saldo_de_cotizacion()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  c public.cotizaciones;
begin
  if new.saldo_vence is not null or new.saldo_desde is not null or new.saldo_fecha is not null then return new; end if;
  select q.* into c from public.pedidos p join public.cotizaciones q on q.id = p.cotizacion_id where p.id = new.pedido_id;
  if c.id is null or c.terminos_pago is distinct from new.terminos_pago or c.saldo_dias is distinct from new.saldo_dias then
    return new;
  end if;
  new.saldo_vence := c.saldo_vence;
  new.saldo_desde := c.saldo_desde;
  new.saldo_fecha := c.saldo_fecha;
  return new;
end $$;
drop trigger if exists condiciones_saldo_de_cotizacion on public.condiciones_pedido;
create trigger condiciones_saldo_de_cotizacion before insert on public.condiciones_pedido
  for each row execute function public.condiciones_saldo_de_cotizacion();

revoke all on function public.pago_saldo_dias(text, integer, jsonb), public.pago_saldo_campos(text, jsonb),
  public.cotizacion_saldo_vence_heredar(), public.condiciones_saldo_de_cotizacion() from public, anon, authenticated;

-- F3 · Anticipo con plazo, punto de partida y medio propio (encargo «Formulario de cotización: pago, validez y seguimiento», 12-dic-2026).
-- «30 % de anticipo» no decía hasta cuándo se paga ni con qué medio. Columnas nuevas en cotizaciones y condiciones_pedido:
--   anticipo_vence      antes_despacho | dias_desde | fecha
--   anticipo_plazo_dias días HÁBILES (1 a 90) cuando anticipo_vence = dias_desde
--   anticipo_desde      firma_contrato | emision_proforma (desde cuándo corre el plazo)
--   anticipo_fecha      fecha fija (no anterior a hoy, hora de La Paz)
--   anticipo_medio / saldo_medio   medio de pago de cada parte (vacío = el medio de pago general)
-- Obligatorio con «Anticipo y saldo» cuando el panel manda la clave anticipo_vence; sin ella, todo como antes.
-- Datos existentes: NO se tocan (vacío = como hasta hoy). Una versión nueva y el pedido lo heredan.
-- Reversión: supabase/revertir/20270828000100_anticipo_plazo.sql
set search_path = public, extensions;

alter table public.cotizaciones
  add column if not exists anticipo_vence text
    constraint cotizaciones_anticipo_vence_check check (anticipo_vence in ('antes_despacho', 'dias_desde', 'fecha')),
  add column if not exists anticipo_plazo_dias smallint
    constraint cotizaciones_anticipo_plazo_check check (anticipo_plazo_dias between 1 and 90),
  add column if not exists anticipo_desde text
    constraint cotizaciones_anticipo_desde_check check (anticipo_desde in ('firma_contrato', 'emision_proforma')),
  add column if not exists anticipo_fecha date,
  add column if not exists anticipo_medio text
    constraint cotizaciones_anticipo_medio_check check (anticipo_medio in ('transferencia', 'carta_credito', 'cheque', 'efectivo', 'otro')),
  add column if not exists saldo_medio text
    constraint cotizaciones_saldo_medio_check check (saldo_medio in ('transferencia', 'carta_credito', 'cheque', 'efectivo', 'otro'));
alter table public.condiciones_pedido
  add column if not exists anticipo_vence text
    constraint condiciones_pedido_anticipo_vence_check check (anticipo_vence in ('antes_despacho', 'dias_desde', 'fecha')),
  add column if not exists anticipo_plazo_dias smallint
    constraint condiciones_pedido_anticipo_plazo_check check (anticipo_plazo_dias between 1 and 90),
  add column if not exists anticipo_desde text
    constraint condiciones_pedido_anticipo_desde_check check (anticipo_desde in ('firma_contrato', 'emision_proforma')),
  add column if not exists anticipo_fecha date,
  add column if not exists anticipo_medio text
    constraint condiciones_pedido_anticipo_medio_check check (anticipo_medio in ('transferencia', 'carta_credito', 'cheque', 'efectivo', 'otro')),
  add column if not exists saldo_medio text
    constraint condiciones_pedido_saldo_medio_check check (saldo_medio in ('transferencia', 'carta_credito', 'cheque', 'efectivo', 'otro'));
comment on column public.cotizaciones.anticipo_vence is 'F3: cuándo se paga el anticipo (antes_despacho, dias_desde, fecha). Vacío = dato anterior.';
comment on column public.cotizaciones.anticipo_plazo_dias is 'F3: días hábiles para pagar el anticipo (con anticipo_vence = dias_desde).';
comment on column public.cotizaciones.anticipo_desde is 'F3: desde cuándo corre el plazo del anticipo (firma_contrato, emision_proforma).';
comment on column public.cotizaciones.anticipo_medio is 'F3: medio de pago del anticipo (vacío = medio_pago).';
comment on column public.cotizaciones.saldo_medio is 'F3: medio de pago del saldo (vacío = medio_pago).';
comment on column public.condiciones_pedido.anticipo_vence is 'F3: cuándo se paga el anticipo. Vacío = dato anterior.';

-- Revisa el anticipo y devuelve lo que se guarda (interna). Solo con «Anticipo y saldo»; en otro caso, todo vacío.
create or replace function public.pago_anticipo_campos(p_terminos text, p_datos jsonb,
  out vence text, out plazo smallint, out desde text, out fecha date, out medio_anticipo text, out medio_saldo text)
language plpgsql stable
set search_path = public as $$
declare
  v_medios text[] := array['transferencia', 'carta_credito', 'cheque', 'efectivo', 'otro'];
  v_plazo integer;
begin
  if p_terminos is distinct from 'anticipo_y_saldo' then return; end if;
  vence := nullif(p_datos ->> 'anticipo_vence', '');
  if vence is null then raise exception 'Elija cuándo se paga el anticipo: antes del despacho, a días hábiles o en una fecha fija.'; end if;
  if vence not in ('antes_despacho', 'dias_desde', 'fecha') then
    raise exception 'Elija cuándo se paga el anticipo: antes del despacho, a días hábiles o en una fecha fija.';
  end if;
  if vence = 'dias_desde' then
    v_plazo := nullif(p_datos ->> 'anticipo_plazo_dias', '')::integer;
    if v_plazo is null or v_plazo < 1 or v_plazo > 90 then raise exception 'Anote en cuántos días hábiles se paga el anticipo (1 a 90).'; end if;
    plazo := v_plazo;
    desde := nullif(p_datos ->> 'anticipo_desde', '');
    if desde is null or desde not in ('firma_contrato', 'emision_proforma') then
      raise exception 'Elija desde cuándo corre el plazo del anticipo: firma del contrato o emisión de la proforma.';
    end if;
  elsif vence = 'fecha' then
    fecha := nullif(p_datos ->> 'anticipo_fecha', '')::date;
    if fecha is null then raise exception 'Anote la fecha en que se paga el anticipo.'; end if;
    if fecha < (now() at time zone 'America/La_Paz')::date then raise exception 'La fecha del anticipo no puede ser anterior a hoy.'; end if;
  end if;
  medio_anticipo := nullif(p_datos ->> 'anticipo_medio', '');
  medio_saldo := nullif(p_datos ->> 'saldo_medio', '');
  if (medio_anticipo is not null and medio_anticipo <> all (v_medios)) or (medio_saldo is not null and medio_saldo <> all (v_medios)) then
    raise exception 'Elija el medio de pago del anticipo y del saldo de la lista.';
  end if;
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
      v_de := E'  return v_id;\n';
      v_a  := E'  if p_datos ? ''anticipo_vence'' then   -- F3\n'
           || E'    update public.cotizaciones set (anticipo_vence, anticipo_plazo_dias, anticipo_desde, anticipo_fecha, anticipo_medio, saldo_medio) =\n'
           || E'      (select x.vence, x.plazo, x.desde, x.fecha, x.medio_anticipo, x.medio_saldo from public.pago_anticipo_campos(v_terminos, p_datos) x) where id = v_id;\n'
           || E'  end if;\n' || v_de;
    else
      v_de := E'\nend $function$';
      v_a  := E'\n  if p_datos ? ''anticipo_vence'' then   -- F3\n'
           || E'    update public.condiciones_pedido set (anticipo_vence, anticipo_plazo_dias, anticipo_desde, anticipo_fecha, anticipo_medio, saldo_medio) =\n'
           || E'      (select x.vence, x.plazo, x.desde, x.fecha, x.medio_anticipo, x.medio_saldo from public.pago_anticipo_campos(v_terminos, p_datos) x) where pedido_id = p_pedido;\n'
           || E'  end if;' || v_de;
    end if;
    if position(v_de in v_src) = 0 or position('F3' in v_src) > 0 then
      raise exception '% cambió: revise la migración F3.', f;
    end if;
    execute replace(v_src, v_de, v_a);
  end loop;
end $$;

-- Versión nueva: hereda el anticipo.
create or replace function public.cotizacion_anticipo_heredar()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  if new.anterior_id is not null and new.anticipo_vence is null then
    select anticipo_vence, anticipo_plazo_dias, anticipo_desde, anticipo_fecha, anticipo_medio, saldo_medio
      into new.anticipo_vence, new.anticipo_plazo_dias, new.anticipo_desde, new.anticipo_fecha, new.anticipo_medio, new.saldo_medio
      from public.cotizaciones where id = new.anterior_id;
  end if;
  return new;
end $$;
drop trigger if exists cotizacion_anticipo_heredar on public.cotizaciones;
create trigger cotizacion_anticipo_heredar before insert on public.cotizaciones
  for each row execute function public.cotizacion_anticipo_heredar();

-- Condiciones nuevas de un pedido que viene de una cotización: copian el anticipo si términos y porcentaje coinciden.
create or replace function public.condiciones_anticipo_de_cotizacion()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  c public.cotizaciones;
begin
  if new.anticipo_vence is not null then return new; end if;
  select q.* into c from public.pedidos p join public.cotizaciones q on q.id = p.cotizacion_id where p.id = new.pedido_id;
  if c.id is null or c.terminos_pago is distinct from new.terminos_pago or c.anticipo_pct is distinct from new.anticipo_pct then
    return new;
  end if;
  new.anticipo_vence := c.anticipo_vence;
  new.anticipo_plazo_dias := c.anticipo_plazo_dias;
  new.anticipo_desde := c.anticipo_desde;
  new.anticipo_fecha := c.anticipo_fecha;
  new.anticipo_medio := c.anticipo_medio;
  new.saldo_medio := c.saldo_medio;
  return new;
end $$;
drop trigger if exists condiciones_anticipo_de_cotizacion on public.condiciones_pedido;
create trigger condiciones_anticipo_de_cotizacion before insert on public.condiciones_pedido
  for each row execute function public.condiciones_anticipo_de_cotizacion();

revoke all on function public.pago_anticipo_campos(text, jsonb), public.cotizacion_anticipo_heredar(),
  public.condiciones_anticipo_de_cotizacion() from public, anon, authenticated;

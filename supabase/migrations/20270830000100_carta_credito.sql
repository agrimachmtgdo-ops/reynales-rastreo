-- F4 · Carta de crédito como forma de pago (encargo «Formulario de cotización: pago, validez y seguimiento», 12-dic-2026).
-- Hasta hoy «Carta de crédito» era solo un medio de pago, sin sus datos. Ahora es también una forma de pago
-- (terminos_pago = 'carta_credito', se amplía el CHECK; no es un enum) con sus datos, en cotizaciones y condiciones_pedido:
--   lc_plazo            a_la_vista | dias
--   lc_dias             días de la carta a plazo (1 a 360)
--   lc_banco_emisor     banco del comprador que emite la carta (obligatorio)
--   lc_banco_confirmador banco que la confirma (opcional)
--   lc_apertura_hasta   fecha límite para que el comprador abra la carta (no anterior a hoy)
-- Solo actúa si el panel manda la clave lc_plazo o elige carta de crédito; si no, guardar_* se comportan como antes.
-- Datos existentes: NO se tocan (ninguna cotización ni pedido usa esta forma todavía). Versión nueva y pedido la heredan.
-- Cuotas de cobranza: con carta de crédito, una cuota que vence al presentar los documentos al banco (o N días después).
-- Reversión: supabase/revertir/20270830000100_carta_credito.sql
set search_path = public, extensions;

alter table public.cotizaciones drop constraint if exists cotizaciones_terminos_pago_check;
alter table public.cotizaciones add constraint cotizaciones_terminos_pago_check
  check (terminos_pago in ('anticipado', 'anticipo_y_saldo', 'credito', 'contra_documentos', 'carta_credito'));
alter table public.condiciones_pedido drop constraint if exists condiciones_pedido_terminos_pago_check;
alter table public.condiciones_pedido add constraint condiciones_pedido_terminos_pago_check
  check (terminos_pago in ('anticipado', 'anticipo_y_saldo', 'credito', 'contra_documentos', 'carta_credito'));

alter table public.cotizaciones
  add column if not exists lc_plazo text constraint cotizaciones_lc_plazo_check check (lc_plazo in ('a_la_vista', 'dias')),
  add column if not exists lc_dias smallint constraint cotizaciones_lc_dias_check check (lc_dias between 1 and 360),
  add column if not exists lc_banco_emisor text constraint cotizaciones_lc_banco_emisor_check check (length(btrim(lc_banco_emisor)) between 2 and 120),
  add column if not exists lc_banco_confirmador text constraint cotizaciones_lc_banco_confirmador_check check (length(btrim(lc_banco_confirmador)) between 2 and 120),
  add column if not exists lc_apertura_hasta date;
alter table public.condiciones_pedido
  add column if not exists lc_plazo text constraint condiciones_pedido_lc_plazo_check check (lc_plazo in ('a_la_vista', 'dias')),
  add column if not exists lc_dias smallint constraint condiciones_pedido_lc_dias_check check (lc_dias between 1 and 360),
  add column if not exists lc_banco_emisor text constraint condiciones_pedido_lc_banco_emisor_check check (length(btrim(lc_banco_emisor)) between 2 and 120),
  add column if not exists lc_banco_confirmador text constraint condiciones_pedido_lc_banco_confirmador_check check (length(btrim(lc_banco_confirmador)) between 2 and 120),
  add column if not exists lc_apertura_hasta date;
comment on column public.cotizaciones.lc_plazo is 'F4: carta de crédito a la vista o a días (con terminos_pago = carta_credito).';
comment on column public.cotizaciones.lc_apertura_hasta is 'F4: fecha límite para que el comprador abra la carta de crédito.';

-- Revisa los datos de la carta de crédito y devuelve lo que se guarda (interna). Con otros términos, todo vacío.
create or replace function public.pago_lc_campos(p_terminos text, p_datos jsonb,
  out plazo text, out dias smallint, out emisor text, out confirmador text, out apertura date)
language plpgsql stable
set search_path = public as $$
declare
  v_dias integer;
begin
  if p_terminos is distinct from 'carta_credito' then return; end if;
  plazo := nullif(p_datos ->> 'lc_plazo', '');
  if plazo is null or plazo not in ('a_la_vista', 'dias') then raise exception 'Elija si la carta de crédito es a la vista o a días.'; end if;
  if plazo = 'dias' then
    v_dias := nullif(p_datos ->> 'lc_dias', '')::integer;
    if v_dias is null or v_dias < 1 or v_dias > 360 then raise exception 'Anote a cuántos días es la carta de crédito (1 a 360).'; end if;
    dias := v_dias;
  end if;
  emisor := nullif(btrim(coalesce(p_datos ->> 'lc_banco_emisor', '')), '');
  if emisor is null or length(emisor) < 2 then raise exception 'Anote el banco emisor de la carta de crédito.'; end if;
  if length(emisor) > 120 then raise exception 'El nombre del banco emisor es muy largo (máximo 120 caracteres).'; end if;
  confirmador := nullif(btrim(coalesce(p_datos ->> 'lc_banco_confirmador', '')), '');
  if confirmador is not null and (length(confirmador) < 2 or length(confirmador) > 120) then
    raise exception 'Revise el banco confirmador (2 a 120 caracteres) o déjelo vacío.';
  end if;
  apertura := nullif(p_datos ->> 'lc_apertura_hasta', '')::date;
  if apertura is null then raise exception 'Anote hasta qué fecha el comprador debe abrir la carta de crédito.'; end if;
  if apertura < (now() at time zone 'America/La_Paz')::date then raise exception 'La fecha para abrir la carta de crédito no puede ser anterior a hoy.'; end if;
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
      v_a  := E'  if p_datos ? ''lc_plazo'' or v_terminos = ''carta_credito'' then   -- F4\n'
           || E'    update public.cotizaciones set (lc_plazo, lc_dias, lc_banco_emisor, lc_banco_confirmador, lc_apertura_hasta) =\n'
           || E'      (select x.plazo, x.dias, x.emisor, x.confirmador, x.apertura from public.pago_lc_campos(v_terminos, p_datos) x) where id = v_id;\n'
           || E'  end if;\n' || v_de;
    else
      v_de := E'\nend $function$';
      v_a  := E'\n  if p_datos ? ''lc_plazo'' or v_terminos = ''carta_credito'' then   -- F4\n'
           || E'    update public.condiciones_pedido set (lc_plazo, lc_dias, lc_banco_emisor, lc_banco_confirmador, lc_apertura_hasta) =\n'
           || E'      (select x.plazo, x.dias, x.emisor, x.confirmador, x.apertura from public.pago_lc_campos(v_terminos, p_datos) x) where pedido_id = p_pedido;\n'
           || E'  end if;' || v_de;
    end if;
    if position(v_de in v_src) = 0 or position('F4' in v_src) > 0 then
      raise exception '% cambió: revise la migración F4.', f;
    end if;
    execute replace(v_src, v_de, v_a);
  end loop;
end $$;

-- Versión nueva y pedido: heredan los datos de la carta.
create or replace function public.cotizacion_lc_heredar()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  if new.anterior_id is not null and new.lc_plazo is null then
    select lc_plazo, lc_dias, lc_banco_emisor, lc_banco_confirmador, lc_apertura_hasta
      into new.lc_plazo, new.lc_dias, new.lc_banco_emisor, new.lc_banco_confirmador, new.lc_apertura_hasta
      from public.cotizaciones where id = new.anterior_id;
  end if;
  return new;
end $$;
drop trigger if exists cotizacion_lc_heredar on public.cotizaciones;
create trigger cotizacion_lc_heredar before insert on public.cotizaciones
  for each row execute function public.cotizacion_lc_heredar();

create or replace function public.condiciones_lc_de_cotizacion()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  c public.cotizaciones;
begin
  if new.lc_plazo is not null or new.terminos_pago is distinct from 'carta_credito' then return new; end if;
  select q.* into c from public.pedidos p join public.cotizaciones q on q.id = p.cotizacion_id where p.id = new.pedido_id;
  if c.id is null or c.terminos_pago is distinct from 'carta_credito' then return new; end if;
  new.lc_plazo := c.lc_plazo; new.lc_dias := c.lc_dias; new.lc_banco_emisor := c.lc_banco_emisor;
  new.lc_banco_confirmador := c.lc_banco_confirmador; new.lc_apertura_hasta := c.lc_apertura_hasta;
  return new;
end $$;
drop trigger if exists condiciones_lc_de_cotizacion on public.condiciones_pedido;
create trigger condiciones_lc_de_cotizacion before insert on public.condiciones_pedido
  for each row execute function public.condiciones_lc_de_cotizacion();

-- Cuotas: con carta de crédito, la cuota (que la función arma como «contra documentos») vence al presentar
-- los documentos al banco, o N días después en la carta a plazo.
create or replace function public.cxc_cuotas_carta_credito(p_pedido uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  c public.condiciones_pedido;
begin
  select * into c from public.condiciones_pedido where pedido_id = p_pedido;
  if c.pedido_id is null or c.terminos_pago is distinct from 'carta_credito' then return; end if;
  update public.cxc_cuotas
     set termino = 'otro', vence_regla = 'hecho',
         vence_dias = case when c.lc_plazo = 'dias' then c.lc_dias end,
         vence_hecho = case when c.lc_plazo = 'dias'
                            then format('carta de crédito: %s días desde la presentación de documentos al banco', c.lc_dias)
                            else 'carta de crédito a la vista: presentación de documentos al banco' end
   where pedido_id = p_pedido and origen = 'pedido' and not anulada;
end $$;

do $$
declare
  v_src text := replace(pg_get_functiondef('public.cxc_crear_cuotas_pedido(uuid)'::regprocedure), E'\r\n', E'\n');
  v_de text := E'  insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)\n  select ''cuota''';
  v_a  text := E'  perform public.cxc_cuotas_carta_credito(p_pedido);   -- F4\n' || v_de;
begin
  if position(v_de in v_src) = 0 or position('F4' in v_src) > 0 then
    raise exception 'cxc_crear_cuotas_pedido cambió: revise la migración F4.';
  end if;
  execute replace(v_src, v_de, v_a);
end $$;

revoke all on function public.pago_lc_campos(text, jsonb), public.cotizacion_lc_heredar(), public.condiciones_lc_de_cotizacion(),
  public.cxc_cuotas_carta_credito(uuid) from public, anon, authenticated;

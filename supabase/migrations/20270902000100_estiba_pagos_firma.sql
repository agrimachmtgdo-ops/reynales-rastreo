-- Estiba · Control y pagos, PR 2 (pantallas). Revisión del 12 de diciembre de 2026, plan aprobado por Ronald.
-- Lo que la base necesita para las pantallas nuevas:
--   * I1 · Anticipo y pago en dos pasos: primero se registra (ya tiene número ANT/EST y queda «por firmar»),
--     después se imprime el recibo con número, se hace firmar y se sube la foto (subir_comprobante_estiba).
--     El comprobante deja de ser obligatorio al registrar.
--   * C3 · Anticipo grande «por aprobar»: más de Bs 1.000 (ajustable) o más del 50 % de lo acumulado en la
--     semana. Lo aprueba otra persona de gerencia o el administrador; mientras tanto no se descuenta, no se
--     sube su comprobante y la semana de esa cuadrilla no se puede cerrar.
--   * M5 · El tope y lo disponible para anticipos salen del saldo de la semana (carga + ajustes + diferencias
--     + saldo en contra − anticipos ya dados, también los por aprobar), no solo de lo cargado.
--   * M3 · El pago y el anticipo guardan el nombre de la cuadrilla y de su jefe del día: el recibo reimpreso
--     no cambia si después se renombra la cuadrilla.
--   * C1 · pendientes_estiba(): las semanas anteriores que quedaron sin cuadrilla, sin cerrar, sin aprobar o
--     sin pagar, para la franja «Pendiente de semanas anteriores».
--   * I4 y M2 · cuenta_cuadrilla_estiba(): todas las semanas sin cerrar de una cuadrilla (no solo esta y la
--     anterior), el saldo en contra y las diferencias pendientes.
--   * M1 · Las diferencias posteriores al cierre calculan cada semana una sola vez (antes, una vez por camión).
--   * M4 · reparto_camion_estiba(): la ficha del camión muestra el reparto del relevo que hace la base.
-- No cambia datos de camiones ni de liquidaciones. A los pagos y anticipos ya registrados solo se les copia el
-- nombre y el jefe actuales de su cuadrilla. Las definiciones anteriores quedan en estiba_firma_respaldo para
-- la reversión: supabase/revertir/20270902000100_estiba_pagos_firma.sql
set search_path = public, extensions;

-- ── Respaldo de las funciones que se reescriben ─────────────────────────────────────────────
create table if not exists public.estiba_firma_respaldo (
  firma      text primary key,
  definicion text not null,
  guardado_en timestamptz not null default now()
);
alter table public.estiba_firma_respaldo enable row level security;
revoke all on public.estiba_firma_respaldo from public, anon, authenticated;

insert into public.estiba_firma_respaldo (firma, definicion)
select p.oid::regprocedure::text, pg_get_functiondef(p.oid)
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where n.nspname = 'public'
   and p.proname in ('registrar_anticipo_estiba', 'registrar_pago_estiba', 'anticipos_semana_estiba', 'anticipos_json_estiba',
                     'pago_estiba_json', 'diferencias_pendientes_estiba')
on conflict (firma) do nothing;

-- ── Columnas nuevas ─────────────────────────────────────────────────────────────────────────
alter table public.anticipos_estiba alter column comprobante drop not null;
alter table public.anticipos_estiba
  add column if not exists por_aprobar boolean not null default false,
  add column if not exists aprobado_por uuid references public.usuarios(id) on delete set null,
  add column if not exists aprobado_en timestamptz,
  add column if not exists comprobante_subido_en timestamptz,
  add column if not exists comprobante_subido_por uuid references public.usuarios(id) on delete set null,
  add column if not exists cuadrilla_nombre text,
  add column if not exists cuadrilla_jefe text;
alter table public.pagos_estiba
  add column if not exists comprobante_subido_en timestamptz,
  add column if not exists comprobante_subido_por uuid references public.usuarios(id) on delete set null,
  add column if not exists cuadrilla_nombre text,
  add column if not exists cuadrilla_jefe text;

comment on column public.anticipos_estiba.por_aprobar is
  'Anticipo grande (más del monto de configuracion.estiba_anticipo_aprobar_desde o del 50 % de lo acumulado): no se descuenta hasta que lo apruebe otra persona (aprobado_en).';
comment on column public.anticipos_estiba.cuadrilla_nombre is 'Nombre de la cuadrilla el día del anticipo (para reimprimir el recibo igual).';
comment on column public.pagos_estiba.cuadrilla_nombre is 'Nombre de la cuadrilla el día del pago (para reimprimir el recibo igual).';

-- M3: lo que ya existe toma el nombre y el jefe actuales (es lo único que se sabe); lo nuevo, el del día.
update public.anticipos_estiba a set cuadrilla_nombre = c.nombre, cuadrilla_jefe = c.jefe
  from public.cuadrillas c where c.id = a.cuadrilla_id and a.cuadrilla_nombre is null;
update public.pagos_estiba p set cuadrilla_nombre = c.nombre, cuadrilla_jefe = c.jefe
  from public.cuadrillas c where c.id = p.cuadrilla_id and p.cuadrilla_nombre is null;

create or replace function public.trg_estiba_copia_cuadrilla()
returns trigger
language plpgsql security definer
set search_path = public as $$
begin
  select c.nombre, c.jefe into new.cuadrilla_nombre, new.cuadrilla_jefe from public.cuadrillas c where c.id = new.cuadrilla_id;
  return new;
end $$;
revoke all on function public.trg_estiba_copia_cuadrilla() from public, anon, authenticated;
drop trigger if exists anticipos_estiba_copia_cuadrilla on public.anticipos_estiba;
create trigger anticipos_estiba_copia_cuadrilla before insert on public.anticipos_estiba
  for each row execute function public.trg_estiba_copia_cuadrilla();
drop trigger if exists pagos_estiba_copia_cuadrilla on public.pagos_estiba;
create trigger pagos_estiba_copia_cuadrilla before insert on public.pagos_estiba
  for each row execute function public.trg_estiba_copia_cuadrilla();

-- ── Monto desde el que un anticipo pasa a aprobación ────────────────────────────────────────
insert into public.configuracion (clave, valor) values ('estiba_anticipo_aprobar_desde', to_jsonb(1000))
on conflict (clave) do nothing;

create or replace function public.anticipo_aprobar_desde_estiba()
returns numeric
language sql stable security definer
set search_path = public as $$
  select coalesce((select (valor #>> '{}')::numeric from public.configuracion where clave = 'estiba_anticipo_aprobar_desde'), 1000)
$$;
revoke all on function public.anticipo_aprobar_desde_estiba() from public, anon;
grant execute on function public.anticipo_aprobar_desde_estiba() to authenticated;

create or replace function public.fijar_anticipo_aprobar_desde(p_monto numeric)
returns void
language plpgsql security definer
set search_path = public as $$
begin
  if not public.es_administrador() then
    raise exception 'Solo el administrador cambia este ajuste.' using errcode = '42501';
  end if;
  if p_monto is null or p_monto < 0 or p_monto > 100000 then raise exception 'Escriba un monto entre 0 y 100.000.'; end if;
  insert into public.configuracion (clave, valor, actualizado_en)
  values ('estiba_anticipo_aprobar_desde', to_jsonb(round(p_monto, 2)), now())
  on conflict (clave) do update set valor = excluded.valor, actualizado_en = now();
end $$;
revoke all on function public.fijar_anticipo_aprobar_desde(numeric) from public, anon;
grant execute on function public.fijar_anticipo_aprobar_desde(numeric) to authenticated;

-- ── Anticipos que cuentan: los no anulados y, si eran grandes, ya aprobados ─────────────────
create or replace function public.anticipos_semana_estiba(p_semana date, p_cuadrilla uuid)
returns numeric
language sql stable security definer
set search_path = public as $$
  select coalesce(sum(monto_bs), 0) from public.anticipos_estiba
   where semana = p_semana and cuadrilla_id = p_cuadrilla and anulado_en is null
     and (not por_aprobar or aprobado_en is not null)
$$;
revoke all on function public.anticipos_semana_estiba(date, uuid) from public, anon, authenticated;

-- Un anticipo por aprobar traba el cierre de su semana (para no cerrar sin saber si se descuenta).
create or replace function public.trg_estiba_anticipo_pendiente()
returns trigger
language plpgsql security definer
set search_path = public as $$
declare
  v_num text;
begin
  select string_agg(numero, ', ' order by numero) into v_num from public.anticipos_estiba
   where semana = new.semana and cuadrilla_id = new.cuadrilla_id and anulado_en is null and por_aprobar and aprobado_en is null;
  if v_num is not null then
    raise exception 'Hay un anticipo por aprobar en esta semana (%): apruébelo o rechácelo antes de cerrar.', v_num;
  end if;
  return new;
end $$;
revoke all on function public.trg_estiba_anticipo_pendiente() from public, anon, authenticated;
drop trigger if exists liquidaciones_estiba_anticipo_pendiente on public.liquidaciones_estiba;
create trigger liquidaciones_estiba_anticipo_pendiente before insert on public.liquidaciones_estiba
  for each row execute function public.trg_estiba_anticipo_pendiente();

-- ── M5 · Lo acumulado de la semana y lo disponible para anticipos ───────────────────────────
-- Acumulado = carga + trabajos + ajustes + diferencias de semanas cerradas + saldo en contra anterior
-- (lo mismo que se pagaría hoy, antes de descontar anticipos). Uso interno.
create or replace function public.acumulado_estiba(p_semana date, p_cuadrilla uuid)
returns numeric
language plpgsql stable security definer
set search_path = public as $$
declare
  v_total numeric;
  v_dif numeric;
begin
  select (e ->> 'total')::numeric into v_total
    from jsonb_array_elements(public.calcular_estiba(p_semana, true) -> 'cuadrillas') e
   where (e ->> 'cuadrilla_id')::uuid = p_cuadrilla;
  select coalesce(sum(d.monto), 0) into v_dif from public.diferencias_pendientes_estiba(p_cuadrilla, p_semana) d;
  return round(coalesce(v_total, 0) + v_dif + public.saldo_pendiente_estiba(p_cuadrilla, p_semana), 2);
end $$;
revoke all on function public.acumulado_estiba(date, uuid) from public, anon, authenticated;

create or replace function public.disponible_anticipo_estiba(p_semana date, p_cuadrilla uuid)
returns jsonb
language plpgsql stable security definer
set search_path = public as $$
declare
  v_acum numeric;
  v_dados numeric;
  v_pend numeric;
  v_tope numeric;
begin
  if not public.puede_dinero_estiba() then
    raise exception 'Solo gerencia o el administrador ven el dinero de la estiba.' using errcode = '42501';
  end if;
  if p_semana is null or extract(isodow from p_semana) <> 1 then raise exception 'La semana empieza el lunes.'; end if;
  v_acum := public.acumulado_estiba(p_semana, p_cuadrilla);
  select coalesce(sum(monto_bs) filter (where not por_aprobar or aprobado_en is not null), 0),
         coalesce(sum(monto_bs) filter (where por_aprobar and aprobado_en is null), 0)
    into v_dados, v_pend
    from public.anticipos_estiba where semana = p_semana and cuadrilla_id = p_cuadrilla and anulado_en is null;
  v_tope := round(greatest(v_acum, 0) * 0.8, 2);
  return jsonb_build_object('acumulado', v_acum, 'anticipos', v_dados, 'por_aprobar', v_pend, 'tope', v_tope,
                            'disponible', greatest(v_tope - v_dados - v_pend, 0),
                            'aprobar_desde', public.anticipo_aprobar_desde_estiba(), 'mitad', round(greatest(v_acum, 0) * 0.5, 2));
end $$;
revoke all on function public.disponible_anticipo_estiba(date, uuid) from public, anon;
grant execute on function public.disponible_anticipo_estiba(date, uuid) to authenticated;

-- ── I1 + C3 + M5 · Registrar un anticipo (comprobante opcional; grande, por aprobar) ─────────
create or replace function public.registrar_anticipo_estiba(p_cuadrilla uuid, p_fecha date, p_monto numeric, p_medio text, p_referencia text,
                                                            p_recibio text, p_ci text, p_comprobante text, p_nota text, p_confirmar boolean default false)
returns jsonb
language plpgsql security definer
set search_path = public as $$
declare
  c public.cuadrillas;
  v_hoy date := (now() at time zone 'America/La_Paz')::date;
  v_semana date;
  v_ref text := nullif(btrim(p_referencia), '');
  v_recibio text := nullif(btrim(p_recibio), '');
  v_ci text := nullif(btrim(p_ci), '');
  v_nota text := nullif(btrim(p_nota), '');
  v_comp text := nullif(btrim(p_comprobante), '');
  v_acum numeric;
  v_previos numeric;
  v_monto numeric;
  v_supera boolean;
  v_aprobar boolean;
  v_numero text;
  v_id uuid;
begin
  if not public.puede_dinero_estiba() then
    raise exception 'Solo gerencia o el administrador registran anticipos de estiba.' using errcode = '42501';
  end if;
  select * into c from public.cuadrillas where id = p_cuadrilla;
  if c.id is null then raise exception 'Elija la cuadrilla.'; end if;
  if c.tipo = 'planta' then raise exception 'La cuadrilla de planta no cobra estiba: no recibe anticipos.'; end if;
  if p_fecha is null then raise exception 'Indique la fecha del anticipo.'; end if;
  if p_fecha > v_hoy then raise exception 'La fecha del anticipo no puede ser futura.'; end if;
  v_semana := p_fecha - (extract(isodow from p_fecha)::int - 1);
  if public.estiba_cerrada(v_semana, p_cuadrilla) then
    raise exception 'La semana de ese día ya está cerrada para %: el anticipo no entra.', c.nombre;
  end if;
  if p_monto is null or p_monto <= 0 or p_monto > 100000 then raise exception 'Escriba el monto del anticipo.'; end if;
  v_monto := round(p_monto, 2);
  if p_medio is null or p_medio not in ('efectivo', 'transferencia', 'qr') then raise exception 'Elija el medio de pago: efectivo, transferencia o QR.'; end if;
  if p_medio <> 'efectivo' and (v_ref is null or length(v_ref) < 3) then raise exception 'Anote el número de la transferencia o del QR.'; end if;
  if v_recibio is null or length(v_recibio) < 3 then raise exception 'Anote quién recibió el anticipo.'; end if;
  if v_ci is null or length(v_ci) < 5 then raise exception 'Anote el carnet de identidad de quien recibió.'; end if;
  -- I1: el comprobante puede subirse después (subir_comprobante_estiba); si viene, debe ser de esta semana y cuadrilla.
  if v_comp is not null and not exists (
       select 1 from storage.objects o
        where o.bucket_id = 'estiba' and o.name = v_comp
          and o.name like v_semana::text || '/' || p_cuadrilla::text || '/%') then
    raise exception 'El comprobante no se encontró: vuelva a subir la foto.';
  end if;
  if length(coalesce(v_ref, '')) > 100 or length(v_recibio) > 120 or length(v_ci) > 30 or length(coalesce(v_nota, '')) > 300 then
    raise exception 'Algún dato es demasiado largo.';
  end if;
  -- M5: tope del 80 % del acumulado de la semana, contando todos los anticipos ya dados (también los por aprobar).
  v_acum := public.acumulado_estiba(v_semana, p_cuadrilla);
  select coalesce(sum(monto_bs), 0) into v_previos from public.anticipos_estiba
   where semana = v_semana and cuadrilla_id = p_cuadrilla and anulado_en is null;
  v_supera := v_previos + v_monto > round(greatest(v_acum, 0) * 0.8, 2);
  if v_supera and not coalesce(p_confirmar, false) then
    raise exception 'TOPE: con este anticipo, % recibiría Bs % de Bs % acumulados esta semana (más del 80 %%). Confirme si igual lo entrega.',
      c.nombre, to_char(v_previos + v_monto, 'FM999G999G990D00'), to_char(greatest(v_acum, 0), 'FM999G999G990D00');
  end if;
  -- C3: grande (más del monto fijado o, con los anteriores, más del 50 % de lo acumulado) → por aprobar.
  v_aprobar := v_monto > public.anticipo_aprobar_desde_estiba() or v_previos + v_monto > round(greatest(v_acum, 0) * 0.5, 2);
  if v_aprobar and v_comp is not null then
    raise exception 'Este anticipo necesita aprobación: regístrelo sin comprobante y súbalo cuando esté aprobado y firmado.';
  end if;
  v_numero := format('ANT-%s-%s', extract(year from p_fecha)::int, lpad(nextval('public.anticipos_estiba_numero_seq')::text, 4, '0'));
  insert into public.anticipos_estiba (numero, semana, cuadrilla_id, fecha, monto_bs, medio, referencia, recibio, recibio_ci, comprobante, nota,
                                       supera_tope, por_aprobar, comprobante_subido_en, comprobante_subido_por)
  values (v_numero, v_semana, p_cuadrilla, p_fecha, v_monto, p_medio, v_ref, v_recibio, v_ci, v_comp, v_nota, v_supera, v_aprobar,
          case when v_comp is not null then now() end, case when v_comp is not null then auth.uid() end)
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'numero', v_numero, 'semana', v_semana, 'supera_tope', v_supera, 'por_aprobar', v_aprobar);
end $$;
revoke all on function public.registrar_anticipo_estiba(uuid, date, numeric, text, text, text, text, text, text, boolean) from public, anon;
grant execute on function public.registrar_anticipo_estiba(uuid, date, numeric, text, text, text, text, text, text, boolean) to authenticated;

-- C3 · Aprobar o rechazar un anticipo grande: gerencia o el administrador, nunca quien lo registró.
create or replace function public.aprobar_anticipo_estiba(p_anticipo uuid)
returns void
language plpgsql security definer
set search_path = public as $$
declare
  a public.anticipos_estiba;
begin
  if not public.puede_dinero_estiba() then
    raise exception 'Solo gerencia o el administrador aprueban anticipos de estiba.' using errcode = '42501';
  end if;
  select * into a from public.anticipos_estiba where id = p_anticipo for update;
  if a.id is null then raise exception 'No se encontró el anticipo.'; end if;
  if a.anulado_en is not null then raise exception 'Ese anticipo está anulado.'; end if;
  if not a.por_aprobar or a.aprobado_en is not null then raise exception 'Ese anticipo no está por aprobar.'; end if;
  if a.creado_por is not distinct from auth.uid() then
    raise exception 'Lo aprueba otra persona (gerencia o administrador), no quien lo registró.';
  end if;
  if public.estiba_cerrada(a.semana, a.cuadrilla_id) then raise exception 'La semana de ese anticipo ya está cerrada.'; end if;
  update public.anticipos_estiba set aprobado_en = now(), aprobado_por = auth.uid() where id = a.id;
end $$;
revoke all on function public.aprobar_anticipo_estiba(uuid) from public, anon;
grant execute on function public.aprobar_anticipo_estiba(uuid) to authenticated;

create or replace function public.rechazar_anticipo_estiba(p_anticipo uuid, p_motivo text)
returns void
language plpgsql security definer
set search_path = public as $$
declare
  a public.anticipos_estiba;
  v_motivo text := nullif(btrim(p_motivo), '');
begin
  if not public.puede_dinero_estiba() then
    raise exception 'Solo gerencia o el administrador rechazan anticipos de estiba.' using errcode = '42501';
  end if;
  if v_motivo is null or length(v_motivo) < 5 then raise exception 'Escriba el motivo del rechazo.'; end if;
  if length(v_motivo) > 300 then raise exception 'El motivo es demasiado largo.'; end if;
  select * into a from public.anticipos_estiba where id = p_anticipo for update;
  if a.id is null then raise exception 'No se encontró el anticipo.'; end if;
  if a.anulado_en is not null then raise exception 'Ese anticipo ya está anulado.'; end if;
  if not a.por_aprobar or a.aprobado_en is not null then raise exception 'Solo se rechaza un anticipo por aprobar; uno aprobado lo anula el administrador.'; end if;
  update public.anticipos_estiba set anulado_en = now(), anulado_por = auth.uid(), motivo_anulacion = 'Rechazado: ' || v_motivo where id = a.id;
end $$;
revoke all on function public.rechazar_anticipo_estiba(uuid, text) from public, anon;
grant execute on function public.rechazar_anticipo_estiba(uuid, text) to authenticated;

-- ── I1 · Registrar el pago (comprobante opcional: se sube después) ──────────────────────────
create or replace function public.registrar_pago_estiba(p_semana date, p_cuadrilla uuid, p_fecha date, p_medio text, p_referencia text,
                                                        p_recibio text, p_ci text, p_comprobante text, p_nota text)
returns jsonb
language plpgsql security definer
set search_path = public as $$
declare
  q public.liquidaciones_estiba;
  v_hoy date := (now() at time zone 'America/La_Paz')::date;
  v_ref text := nullif(btrim(p_referencia), '');
  v_recibio text := nullif(btrim(p_recibio), '');
  v_ci text := nullif(btrim(p_ci), '');
  v_nota text := nullif(btrim(p_nota), '');
  v_comp text := nullif(btrim(p_comprobante), '');
  v_numero text;
  v_id uuid;
begin
  if not public.puede_dinero_estiba() then
    raise exception 'Solo gerencia o el administrador registran pagos de estiba.' using errcode = '42501';
  end if;
  if p_semana is null or extract(isodow from p_semana) <> 1 then raise exception 'La semana empieza el lunes.'; end if;
  select * into q from public.liquidaciones_estiba where semana = p_semana and cuadrilla_id = p_cuadrilla for update;
  if q.id is null then raise exception 'Primero cierre y apruebe la semana.'; end if;
  if q.estado = 'pagada' or public.estiba_pagada(p_semana, p_cuadrilla) then raise exception 'Esa semana ya está pagada.'; end if;
  if q.estado <> 'aprobada' then raise exception 'La semana está cerrada pero falta aprobarla (gerencia o administrador).'; end if;
  if p_fecha is null then raise exception 'Indique la fecha del pago.'; end if;
  if p_fecha > v_hoy then raise exception 'La fecha del pago no puede ser futura.'; end if;
  if p_fecha < p_semana then raise exception 'La fecha del pago no puede ser anterior a la semana que se paga.'; end if;
  if p_medio is null or p_medio not in ('efectivo', 'transferencia', 'qr') then raise exception 'Elija el medio de pago: efectivo, transferencia o QR.'; end if;
  if p_medio <> 'efectivo' and (v_ref is null or length(v_ref) < 3) then
    raise exception 'Anote el número de la transferencia o del QR.';
  end if;
  if v_recibio is null or length(v_recibio) < 3 then raise exception 'Anote quién recibió el pago.'; end if;
  if v_ci is null or length(v_ci) < 5 then raise exception 'Anote el carnet de identidad de quien recibió.'; end if;
  -- I1: el recibo con número se imprime después de registrar; la foto firmada se sube con subir_comprobante_estiba.
  if v_comp is not null and not exists (
       select 1 from storage.objects o
        where o.bucket_id = 'estiba' and o.name = v_comp
          and o.name like p_semana::text || '/' || p_cuadrilla::text || '/%') then
    raise exception 'El comprobante no se encontró: vuelva a subir la foto.';
  end if;
  if length(coalesce(v_ref, '')) > 100 or length(v_recibio) > 120 or length(v_ci) > 30 or length(coalesce(v_nota, '')) > 300 then
    raise exception 'Algún dato es demasiado largo.';
  end if;
  v_numero := format('EST-%s-%s', extract(year from p_fecha)::int, lpad(nextval('public.pagos_estiba_numero_seq')::text, 4, '0'));
  insert into public.pagos_estiba (semana, cuadrilla_id, total_bs, detalle, numero, fecha_pago, medio, referencia, recibio, recibio_ci, comprobante, nota,
                                   comprobante_subido_en, comprobante_subido_por)
  values (p_semana, p_cuadrilla, q.total_bs,
          public.liquidacion_congelada_estiba(q.id) || jsonb_build_object('tarifas', public.tarifas_estiba_en(p_semana + 6) -> 'presentaciones'),
          v_numero, p_fecha, p_medio, v_ref, v_recibio, v_ci, v_comp, v_nota,
          case when v_comp is not null then now() end, case when v_comp is not null then auth.uid() end)
  returning id into v_id;
  update public.liquidaciones_estiba set estado = 'pagada', pagada_en = now() where id = q.id;
  insert into public.historial_liquidacion_estiba (semana, cuadrilla_id, accion, total_bs, motivo)
  values (p_semana, p_cuadrilla, 'pagada', q.total_bs, v_numero);
  return jsonb_build_object('id', v_id, 'numero', v_numero);
end $$;
revoke all on function public.registrar_pago_estiba(date, uuid, date, text, text, text, text, text, text) from public, anon;
grant execute on function public.registrar_pago_estiba(date, uuid, date, text, text, text, text, text, text) to authenticated;

-- I1 · Paso 2: subir la foto del recibo firmado (o la captura) de un anticipo o un pago ya registrado.
-- La primera vez la sube gerencia o el administrador; cambiarla después, solo el administrador.
create or replace function public.subir_comprobante_estiba(p_tipo text, p_id uuid, p_comprobante text)
returns void
language plpgsql security definer
set search_path = public as $$
declare
  v_comp text := nullif(btrim(p_comprobante), '');
  v_semana date;
  v_cua uuid;
  v_actual text;
  v_anulado timestamptz;
  v_pendiente boolean := false;
begin
  if not public.puede_dinero_estiba() then
    raise exception 'Solo gerencia o el administrador suben comprobantes de estiba.' using errcode = '42501';
  end if;
  if p_tipo = 'anticipo' then
    select semana, cuadrilla_id, comprobante, anulado_en, por_aprobar and aprobado_en is null
      into v_semana, v_cua, v_actual, v_anulado, v_pendiente
      from public.anticipos_estiba where id = p_id for update;
  elsif p_tipo = 'pago' then
    select semana, cuadrilla_id, comprobante, anulado_en into v_semana, v_cua, v_actual, v_anulado
      from public.pagos_estiba where id = p_id for update;
  else
    raise exception 'Tipo de recibo desconocido.';
  end if;
  if v_semana is null then raise exception 'No se encontró el recibo.'; end if;
  if v_anulado is not null then raise exception 'Ese recibo está anulado.'; end if;
  if v_pendiente then raise exception 'El anticipo todavía está por aprobar: súbalo cuando esté aprobado y firmado.'; end if;
  if v_actual is not null and not public.es_administrador() then
    raise exception 'Ese recibo ya tiene comprobante: solo el administrador lo cambia.';
  end if;
  if v_comp is null or not exists (
       select 1 from storage.objects o
        where o.bucket_id = 'estiba' and o.name = v_comp
          and o.name like v_semana::text || '/' || v_cua::text || '/%') then
    raise exception 'Suba la foto del recibo firmado o la captura del comprobante.';
  end if;
  if p_tipo = 'anticipo' then
    update public.anticipos_estiba set comprobante = v_comp, comprobante_subido_en = now(), comprobante_subido_por = auth.uid() where id = p_id;
  else
    update public.pagos_estiba set comprobante = v_comp, comprobante_subido_en = now(), comprobante_subido_por = auth.uid() where id = p_id;
  end if;
end $$;
revoke all on function public.subir_comprobante_estiba(text, uuid, text) from public, anon;
grant execute on function public.subir_comprobante_estiba(text, uuid, text) to authenticated;

-- ── Lo que ven las pantallas de los anticipos y del pago ────────────────────────────────────
create or replace function public.anticipos_json_estiba(p_semana date, p_cuadrilla uuid)
returns jsonb
language sql stable security definer
set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'numero', a.numero, 'fecha', a.fecha, 'monto', a.monto_bs, 'medio', a.medio,
                                               'referencia', a.referencia, 'recibio', a.recibio, 'recibio_ci', a.recibio_ci, 'nota', a.nota,
                                               'supera_tope', a.supera_tope, 'creado_por', u.nombre, 'anulado_en', a.anulado_en,
                                               'anulado_por', ua.nombre, 'motivo_anulacion', a.motivo_anulacion,
                                               'comprobante', a.comprobante is not null,
                                               'por_aprobar', a.por_aprobar and a.aprobado_en is null and a.anulado_en is null,
                                               'aprobado_en', a.aprobado_en, 'aprobado_por', uap.nombre,
                                               'puede_aprobar', a.por_aprobar and a.aprobado_en is null and a.anulado_en is null
                                                                and a.creado_por is distinct from auth.uid())
                            order by a.fecha, a.creado_en), '[]'::jsonb)
    from public.anticipos_estiba a
    left join public.usuarios u on u.id = a.creado_por
    left join public.usuarios ua on ua.id = a.anulado_por
    left join public.usuarios uap on uap.id = a.aprobado_por
   where a.semana = p_semana and a.cuadrilla_id = p_cuadrilla and public.puede_dinero_estiba()
$$;
revoke all on function public.anticipos_json_estiba(date, uuid) from public, anon, authenticated;

create or replace function public.pago_estiba_json(p_semana date, p_cuadrilla uuid)
returns jsonb
language sql stable security definer
set search_path = public as $$
  select jsonb_build_object('id', p.id, 'numero', p.numero, 'fecha_pago', p.fecha_pago, 'medio', p.medio, 'referencia', p.referencia,
                            'recibio', p.recibio, 'recibio_ci', p.recibio_ci, 'comprobante', p.comprobante is not null, 'nota', p.nota,
                            'total', p.total_bs, 'pagada_en', p.pagada_en, 'pagada_por', u.nombre,
                            'cuadrilla_nombre', p.cuadrilla_nombre, 'cuadrilla_jefe', p.cuadrilla_jefe, 'comprobante_subido_en', p.comprobante_subido_en)
    from public.pagos_estiba p left join public.usuarios u on u.id = p.pagada_por
   where p.semana = p_semana and p.cuadrilla_id = p_cuadrilla and p.anulado_en is null and public.puede_dinero_estiba()
$$;
revoke all on function public.pago_estiba_json(date, uuid) from public, anon, authenticated;

-- ── M1 · Diferencias posteriores al cierre: cada semana se calcula una sola vez ─────────────
create or replace function public.diferencias_pendientes_estiba(p_cuadrilla uuid, p_antes date)
returns table(linea_id uuid, semana_origen date, asignacion_id uuid, placa text, mision text, monto numeric)
language plpgsql stable security definer
set search_path = public as $$
#variable_conflict use_column
declare
  calc jsonb := '{}'::jsonb;
  r record;
  s text;
  m numeric;
begin
  for r in
    select l.id as l_id, l.semana as l_semana, l.asignacion_id as l_asig, l.placa as l_placa, l.mision as l_mision, l.monto_bs as l_monto,
           a.fin_carga as a_fin, a.etapa as a_etapa, a.tramo as a_tramo
      from public.lineas_estiba l left join public.asignaciones a on a.id = l.asignacion_id
     where l.cuadrilla_id = p_cuadrilla and l.revisar and l.semana < p_antes
     order by l.semana, l.fin_carga
  loop
    -- Lo mismo que monto_vivo_estiba, con el cálculo de cada semana guardado para las líneas siguientes.
    m := 0;
    if r.l_asig is not null and r.a_fin is not null and r.a_etapa <> 'cancelado' and coalesce(r.a_tramo, 1) = 1 then
      s := public.semana_estiba(r.a_fin)::text;
      if not calc ? s then calc := calc || jsonb_build_object(s, public.calcular_estiba(s::date, true)); end if;
      select (d ->> 'monto')::numeric into m
        from jsonb_array_elements(calc -> s -> 'cuadrillas') c, jsonb_array_elements(c -> 'detalle') d
       where (c ->> 'cuadrilla_id')::uuid = p_cuadrilla and (d ->> 'asignacion_id')::uuid = r.l_asig;
      m := coalesce(m, 0);
    end if;
    m := round(m - r.l_monto - coalesce((select sum(x.monto_bs) from public.diferencias_estiba x where x.linea_id = r.l_id), 0), 2);
    if m <> 0 then
      linea_id := r.l_id; semana_origen := r.l_semana; asignacion_id := r.l_asig; placa := r.l_placa; mision := r.l_mision; monto := m;
      return next;
    end if;
  end loop;
end $$;
revoke all on function public.diferencias_pendientes_estiba(uuid, date) from public, anon, authenticated;

-- ── M4 · Reparto del relevo como lo calcula la base, para la ficha del camión ───────────────
create or replace function public.reparto_camion_estiba(p_asignacion uuid)
returns jsonb
language plpgsql stable security definer
set search_path = public as $$
begin
  if not (public.puede_cargar() or public.puede_dinero_estiba()) then
    raise exception 'Sin permiso para ver la estiba.' using errcode = '42501';
  end if;
  return coalesce((select jsonb_agg(jsonb_build_object('cuadrilla_id', r.cuadrilla_id, 'presentacion', r.presentacion, 'cantidad', r.cantidad))
                     from public.reparto_estiba(p_asignacion) r), '[]'::jsonb);
end $$;
revoke all on function public.reparto_camion_estiba(uuid) from public, anon;
grant execute on function public.reparto_camion_estiba(uuid) to authenticated;

-- ── C1 · Pendiente de semanas anteriores ────────────────────────────────────────────────────
-- Cada semana ya terminada (hasta 120 días atrás) con camiones sin cuadrilla y, para quien maneja el
-- dinero, cuadrillas sin cerrar, sin aprobar o sin pagar. Además, anticipos por aprobar y recibos por firmar.
create or replace function public.pendientes_estiba()
returns jsonb
language plpgsql stable security definer
set search_path = public as $$
declare
  v_ve boolean := public.puede_dinero_estiba();
  v_actual date := public.semana_estiba(now());
  v_desde timestamptz := now() - interval '120 days';
  v_lista jsonb := '[]'::jsonb;
  s date;
  v jsonb;
  sc jsonb;
  pc jsonb;
  pa jsonb;
  pp jsonb;
  v_aprobar jsonb := '[]'::jsonb;
  v_firmar jsonb := '[]'::jsonb;
begin
  if not (public.puede_cargar() or v_ve) then
    raise exception 'Sin permiso para ver la estiba.' using errcode = '42501';
  end if;
  for s in
    select public.semana_estiba(a.fin_carga) from public.asignaciones a
     where a.fin_carga is not null and a.fin_carga > v_desde and coalesce(a.tramo, 1) = 1 and a.etapa <> 'cancelado'
       and public.semana_estiba(a.fin_carga) < v_actual
    union
    select l.semana from public.liquidaciones_estiba l where v_ve and l.estado <> 'pagada' and l.semana < v_actual
    union
    select an.semana from public.anticipos_estiba an
     where v_ve and an.anulado_en is null and an.semana < v_actual and an.creado_en > v_desde
       and not exists (select 1 from public.liquidaciones_estiba l where l.semana = an.semana and l.cuadrilla_id = an.cuadrilla_id)
    order by 1
  loop
    select coalesce(jsonb_agg(jsonb_build_object('asignacion_id', a.id, 'placa', ve.placa, 'mision', m.codigo, 'fin_carga', a.fin_carga)
                              order by a.fin_carga), '[]'::jsonb)
      into sc
      from public.asignaciones a
      join public.misiones m on m.id = a.mision_id
      left join public.vehiculos ve on ve.id = a.vehiculo_id
     where a.fin_carga >= (s::timestamp at time zone 'America/La_Paz') and a.fin_carga < ((s + 7)::timestamp at time zone 'America/La_Paz')
       and coalesce(a.tramo, 1) = 1 and a.etapa <> 'cancelado' and a.cuadrilla_id is null;
    pc := '[]'::jsonb; pa := '[]'::jsonb; pp := '[]'::jsonb;
    if v_ve then
      v := public.calcular_estiba(s, true);
      -- Sin cerrar: cuadrillas externas con camiones de esa semana, o con anticipos, sin liquidación ni pago anterior a P2.
      select coalesce(jsonb_agg(jsonb_build_object('cuadrilla_id', c.id, 'nombre', c.nombre, 'camiones', x.camiones, 'monto', x.total)
                                order by c.nombre), '[]'::jsonb)
        into pc
        from public.cuadrillas c
        cross join lateral (
          select (e ->> 'camiones')::int as camiones, (e ->> 'total')::numeric as total
            from jsonb_array_elements(v -> 'cuadrillas') e
           where (e ->> 'cuadrilla_id')::uuid = c.id) x
       where public.tipo_cuadrilla_en(c.id, s + 6) <> 'planta'
         and (x.camiones > 0 or exists (select 1 from public.anticipos_estiba an where an.semana = s and an.cuadrilla_id = c.id and an.anulado_en is null))
         and not exists (select 1 from public.liquidaciones_estiba l where l.semana = s and l.cuadrilla_id = c.id)
         and not exists (select 1 from public.pagos_estiba pg where pg.semana = s and pg.cuadrilla_id = c.id and pg.anulado_en is null);
      select coalesce(jsonb_agg(jsonb_build_object('cuadrilla_id', l.cuadrilla_id, 'nombre', c.nombre, 'monto', l.total_bs,
                                                   'puede_aprobar', public.puede_aprobar_estiba() and auth.uid() is distinct from l.cerrada_por)
                                order by c.nombre) filter (where l.estado = 'cerrada'), '[]'::jsonb),
             coalesce(jsonb_agg(jsonb_build_object('cuadrilla_id', l.cuadrilla_id, 'nombre', c.nombre, 'monto', l.total_bs)
                                order by c.nombre) filter (where l.estado = 'aprobada'), '[]'::jsonb)
        into pa, pp
        from public.liquidaciones_estiba l join public.cuadrillas c on c.id = l.cuadrilla_id
       where l.semana = s and l.estado in ('cerrada', 'aprobada');
    end if;
    if jsonb_array_length(sc) + jsonb_array_length(pc) + jsonb_array_length(pa) + jsonb_array_length(pp) > 0 then
      v_lista := v_lista || jsonb_build_array(jsonb_build_object('semana', s, 'sin_cuadrilla', sc, 'por_cerrar', pc, 'por_aprobar', pa, 'por_pagar', pp));
    end if;
  end loop;
  if v_ve then
    select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'numero', a.numero, 'semana', a.semana, 'cuadrilla_id', a.cuadrilla_id,
                                                 'nombre', coalesce(a.cuadrilla_nombre, c.nombre), 'monto', a.monto_bs,
                                                 'puede_aprobar', a.creado_por is distinct from auth.uid()) order by a.creado_en), '[]'::jsonb)
      into v_aprobar
      from public.anticipos_estiba a join public.cuadrillas c on c.id = a.cuadrilla_id
     where a.anulado_en is null and a.por_aprobar and a.aprobado_en is null;
    select coalesce(jsonb_agg(x order by x ->> 'numero'), '[]'::jsonb) into v_firmar from (
      select jsonb_build_object('tipo', 'anticipo', 'id', a.id, 'numero', a.numero, 'semana', a.semana, 'cuadrilla_id', a.cuadrilla_id,
                                'nombre', coalesce(a.cuadrilla_nombre, c.nombre), 'monto', a.monto_bs) as x
        from public.anticipos_estiba a join public.cuadrillas c on c.id = a.cuadrilla_id
       where a.anulado_en is null and a.comprobante is null and (not a.por_aprobar or a.aprobado_en is not null)
      union all
      select jsonb_build_object('tipo', 'pago', 'id', p.id, 'numero', p.numero, 'semana', p.semana, 'cuadrilla_id', p.cuadrilla_id,
                                'nombre', coalesce(p.cuadrilla_nombre, c.nombre), 'monto', p.total_bs)
        from public.pagos_estiba p join public.cuadrillas c on c.id = p.cuadrilla_id
       where p.anulado_en is null and p.comprobante is null and p.numero is not null and p.total_bs > 0) z;
  end if;
  return jsonb_build_object('semanas', v_lista, 'anticipos_por_aprobar', case when v_ve then v_aprobar end,
                            'por_firmar', case when v_ve then v_firmar end);
end $$;
revoke all on function public.pendientes_estiba() from public, anon;
grant execute on function public.pendientes_estiba() to authenticated;

-- ── I4 + M2 · Cuenta de la cuadrilla ────────────────────────────────────────────────────────
-- Todas las semanas sin cerrar de los últimos p_semanas lunes (calculadas en vivo, una vez cada una), el saldo en
-- contra que todavía no pasó a otra semana y las diferencias de semanas cerradas que esperan el próximo cierre.
create or replace function public.cuenta_cuadrilla_estiba(p_cuadrilla uuid, p_semanas integer default 26)
returns jsonb
language plpgsql stable security definer
set search_path = public as $$
declare
  v_actual date := public.semana_estiba(now());
  v_desde date := public.semana_estiba(now()) - 7 * least(greatest(coalesce(p_semanas, 26), 1), 104);
  v_lista jsonb := '[]'::jsonb;
  s date;
  x jsonb;
  v_ant numeric;
begin
  if not public.puede_dinero_estiba() then
    raise exception 'Solo gerencia o el administrador ven la cuenta de la cuadrilla.' using errcode = '42501';
  end if;
  for s in
    select public.semana_estiba(a.fin_carga) from public.asignaciones a
     where p_cuadrilla in (a.cuadrilla_id, a.cuadrilla_relevo_id) and a.fin_carga is not null
       and coalesce(a.tramo, 1) = 1 and a.etapa <> 'cancelado' and public.semana_estiba(a.fin_carga) >= v_desde
    union
    select an.semana from public.anticipos_estiba an
     where an.cuadrilla_id = p_cuadrilla and an.anulado_en is null and an.semana >= v_desde
    order by 1 desc
  loop
    continue when exists (select 1 from public.liquidaciones_estiba l where l.semana = s and l.cuadrilla_id = p_cuadrilla)
               or exists (select 1 from public.pagos_estiba pg where pg.semana = s and pg.cuadrilla_id = p_cuadrilla and pg.anulado_en is null);
    select e into x from jsonb_array_elements(public.calcular_estiba(s, true) -> 'cuadrillas') e where (e ->> 'cuadrilla_id')::uuid = p_cuadrilla;
    v_ant := public.anticipos_semana_estiba(s, p_cuadrilla);
    v_lista := v_lista || jsonb_build_array(jsonb_build_object(
      'semana', s, 'en_curso', s = v_actual, 'camiones', coalesce((x ->> 'camiones')::int, 0), 'unidades', coalesce(x -> 'unidades', '{}'::jsonb),
      'total', coalesce((x ->> 'total')::numeric, 0), 'anticipos', v_ant));
  end loop;
  return jsonb_build_object(
    'semanas_abiertas', v_lista,
    'saldo_en_contra', public.saldo_pendiente_estiba(p_cuadrilla, v_actual + 7),
    'diferencias', (select coalesce(sum(d.monto), 0) from public.diferencias_pendientes_estiba(p_cuadrilla, v_actual + 7) d));
end $$;
revoke all on function public.cuenta_cuadrilla_estiba(uuid, integer) from public, anon;
grant execute on function public.cuenta_cuadrilla_estiba(uuid, integer) to authenticated;

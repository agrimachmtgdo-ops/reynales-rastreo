-- ERP · Fase 3 · Pagos, caja y bancos (plan rehecho, aprobado por la gerencia el 16-dic-2026).
-- Solo agrega: tablas erp_*, tres columnas en erp_pagos, el cargo «contadora» y funciones erp_*. No cambia datos existentes.
--
-- Qué trae:
--   · Propuesta de pagos para el día fijo: el Jefe administrativo financiero (o el auxiliar) arma la lista con los pagos
--     registrados y la presenta; cada pago se firma con las mismas reglas de la fase 1 (hasta Bs 20.000 el Jefe, desde
--     Bs 20.000 el Gerente General; nadie aprueba lo que registró). Un pago fuera de la propuesta se marca urgente, con
--     motivo, y lleva las mismas firmas. Si cambia la cuenta del proveedor después de firmar, la firma se anula (fase 1).
--   · Al pagar se elige la cuenta de la empresa de la que sale el dinero (banco o caja, misma moneda). Ahí baja la deuda.
--   · Cuentas de la empresa (bancos Bs y USD, cajas por planta): saldo inicial con firma, traspasos entre cuentas,
--     cambio de dólares (lo decide el Gerente General; se anota dónde, monto y tipo de cambio real, y la diferencia con el
--     oficial como diferencia de cambio) y cargos o abonos del banco (comisiones, ITF, intereses).
--   · Caja chica: fondo fijo con custodio, gasto con tope de Bs 1.000, rendición (semanal o al gastar la mitad), reposición
--     que aprueba el Jefe administrativo financiero (nunca el custodio) y arqueo sorpresa (lo hace alguien que no es el custodio).
--   · Conciliación mensual por la contadora contra el extracto impreso: marca los movimientos que coinciden, anota lo que
--     el extracto trae y falta registrar, y cierra el mes.

-- 0. Cargo de contadora ------------------------------------------------------------------------------------------------
alter table public.erp_cargos drop constraint erp_cargos_cargo_check;
alter table public.erp_cargos add constraint erp_cargos_cargo_check
  check (cargo in ('gerente_general', 'jefe_adm_financiero', 'auxiliar_adm', 'despacho', 'comercial', 'contadora'));

create function public.erp_concilia() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce(public.erp_cargo() in ('contadora', 'gerente_general'), false)
$$;

-- Parámetros: día fijo de pagos (1 = lunes … 7 = domingo; vacío = cualquier día) y caja donde entra el efectivo cobrado.
insert into public.configuracion (clave, valor) values ('erp_dia_pagos', 'null'::jsonb), ('erp_caja_cobros', 'null'::jsonb)
on conflict (clave) do nothing;

create function public.erp__dia_pagos() returns int
language sql stable security definer set search_path = public as $$
  select nullif(valor #>> '{}', '')::int from public.configuracion where clave = 'erp_dia_pagos'
$$;
create function public.erp__caja_cobros() returns uuid
language sql stable security definer set search_path = public as $$
  select nullif(valor #>> '{}', '')::uuid from public.configuracion where clave = 'erp_caja_cobros'
$$;

-- 1. Cuentas de la empresa (tabla cuentas_bancarias: bancos y cajas) ---------------------------------------------------
-- Las registra el Gerente General o el Jefe administrativo financiero. Banco: solo los 4 últimos dígitos.
-- p: {id?, clase, nombre, moneda, tipo?, ultimos4?, titular?, fondo_fijo?, custodio_id?, activa?, caja_cobros?}
create function public.erp_cuenta_propia_guardar(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_id uuid := nullif(p ->> 'id', '')::uuid;
  v_clase text := coalesce(nullif(p ->> 'clase', ''), 'banco');
  v_nombre text := nullif(btrim(p ->> 'nombre'), '');
  v_moneda text := p ->> 'moneda';
  v_fondo numeric := nullif(p ->> 'fondo_fijo', '')::numeric;
  v_custodio uuid := nullif(p ->> 'custodio_id', '')::uuid;
  v_unidad uuid := (select id from public.unidades_negocio where nombre = 'Yacuiba');
begin
  if not public.erp_paga() then raise exception 'Las cuentas las registra el Gerente General o el Jefe administrativo financiero.'; end if;
  if v_clase not in ('banco', 'caja') then raise exception 'Elija banco o caja.'; end if;
  if v_nombre is null then raise exception 'Escriba el nombre del banco o de la caja.'; end if;
  if v_moneda not in ('BOB', 'USD') then raise exception 'Elija la moneda.'; end if;
  if v_clase = 'banco' and coalesce(p ->> 'ultimos4', '') !~ '^[0-9]{4}$' then raise exception 'Escriba los 4 últimos dígitos de la cuenta.'; end if;
  if v_fondo is not null and (v_clase <> 'caja' or v_moneda <> 'BOB') then raise exception 'El fondo fijo es solo para una caja chica en bolivianos.'; end if;
  if v_fondo is not null and v_custodio is null then raise exception 'Elija quién custodia la caja chica.'; end if;
  if v_custodio is not null and not exists (select 1 from public.usuarios where id = v_custodio and activo) then raise exception 'Ese custodio no existe.'; end if;
  if v_id is null then
    insert into public.cuentas_bancarias (clase, banco, moneda, tipo, ultimos4, titular, uso, unidad_id, custodio_id, fondo_fijo, creado_por)
    values (v_clase, v_nombre, v_moneda,
            case when v_clase = 'caja' then 'efectivo' else coalesce(nullif(p ->> 'tipo', ''), 'corriente') end,
            case when v_clase = 'banco' then p ->> 'ultimos4' end, nullif(btrim(p ->> 'titular'), ''),
            case when v_fondo is not null then 'pagos_menores' else 'cobros_pagos' end, v_unidad, v_custodio, v_fondo, auth.uid())
    returning id into v_id;
  else
    update public.cuentas_bancarias set banco = v_nombre, titular = nullif(btrim(p ->> 'titular'), ''), custodio_id = v_custodio,
           fondo_fijo = v_fondo, activa = coalesce((p ->> 'activa')::boolean, activa)
     where id = v_id;
    if not found then raise exception 'Esa cuenta no existe.'; end if;
  end if;
  if coalesce((p ->> 'caja_cobros')::boolean, false) then
    if v_clase <> 'caja' or v_moneda <> 'BOB' then raise exception 'El efectivo cobrado entra a una caja en bolivianos.'; end if;
    update public.configuracion set valor = to_jsonb(v_id::text), actualizado_en = now() where clave = 'erp_caja_cobros';
  end if;
  return v_id;
end $$;

-- Saldo inicial de cada cuenta (uno por cuenta). Lo firma el Gerente General; si lo registró él, el Jefe adm. financiero.
create table public.erp_saldos_iniciales (
  cuenta_id      uuid primary key references public.cuentas_bancarias (id) on delete restrict,
  fecha          date not null,
  monto          numeric(14, 2) not null check (monto >= 0),
  estado         text not null default 'registrado' check (estado in ('registrado', 'aprobado', 'rechazado')),
  motivo         text,
  registrado_por uuid references public.usuarios (id) on delete set null default auth.uid(),
  registrado_en  timestamptz not null default now(),
  aprobado_por   uuid references public.usuarios (id) on delete set null,
  aprobado_en    timestamptz
);

create function public.erp_saldo_inicial_registrar(p_cuenta uuid, p_fecha date, p_monto numeric) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.erp_paga() then raise exception 'El saldo inicial lo registra el Jefe administrativo financiero o el Gerente General.'; end if;
  if not exists (select 1 from public.cuentas_bancarias where id = p_cuenta) then raise exception 'Esa cuenta no existe.'; end if;
  if p_fecha is null or coalesce(p_monto, -1) < 0 then raise exception 'Escriba la fecha y el saldo.'; end if;
  if exists (select 1 from public.erp_saldos_iniciales where cuenta_id = p_cuenta and estado = 'aprobado') then
    raise exception 'Esa cuenta ya tiene saldo inicial aprobado. Una diferencia se corrige con la conciliación o el arqueo.';
  end if;
  insert into public.erp_saldos_iniciales (cuenta_id, fecha, monto) values (p_cuenta, p_fecha, round(p_monto, 2))
  on conflict (cuenta_id) do update set fecha = excluded.fecha, monto = excluded.monto, estado = 'registrado', motivo = null,
     registrado_por = auth.uid(), registrado_en = now(), aprobado_por = null, aprobado_en = null;
end $$;

create function public.erp_saldo_inicial_decidir(p_id uuid, p_aprobar boolean, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare
  s record;
begin
  select * into s from public.erp_saldos_iniciales where cuenta_id = p_id for update;
  if not found or s.estado <> 'registrado' then raise exception 'Ese saldo inicial ya fue decidido.'; end if;
  if not public.erp_puede_aprobar('soya', null, s.registrado_por) then
    raise exception 'El saldo inicial lo aprueba el Gerente General (si lo registró él, el Jefe administrativo financiero).';
  end if;
  if not p_aprobar and coalesce(length(btrim(p_motivo)), 0) < 3 then raise exception 'Escriba el motivo del rechazo.'; end if;
  update public.erp_saldos_iniciales set estado = case when p_aprobar then 'aprobado' else 'rechazado' end,
         motivo = nullif(btrim(p_motivo), ''), aprobado_por = auth.uid(), aprobado_en = now()
   where cuenta_id = p_id;
end $$;

-- 2. Traspasos entre cuentas y cambio de dólares --------------------------------------------------------------------
-- Misma moneda: queda hecho al registrarlo (no sale dinero de la empresa). Distinta moneda (cambio de dólares): lo decide
-- el Gerente General; al hacerse se anota el tipo de cambio real y la diferencia con el oficial queda como diferencia de cambio.
create table public.erp_traspasos (
  id              uuid primary key default gen_random_uuid(),
  numero          bigint generated always as identity,
  tipo            text not null check (tipo in ('traspaso', 'cambio', 'reposicion')),
  origen_id       uuid not null references public.cuentas_bancarias (id) on delete restrict,
  destino_id      uuid not null references public.cuentas_bancarias (id) on delete restrict,
  fecha           date not null,
  monto_origen    numeric(14, 2) not null check (monto_origen > 0),
  monto_destino   numeric(14, 2) check (monto_destino > 0),
  lugar           text check (lugar in ('banco', 'casa_cambio')),
  tc_real         numeric(10, 4) check (tc_real > 0),
  tc_oficial      numeric(10, 4) check (tc_oficial > 0),
  dif_cambio_bs   numeric(14, 2),
  referencia      text check (referencia is null or length(btrim(referencia)) between 1 and 80),
  nota            text check (nota is null or length(nota) <= 300),
  estado          text not null check (estado in ('registrado', 'aprobado', 'hecho', 'rechazado', 'anulado')),
  motivo          text,
  registrado_por  uuid references public.usuarios (id) on delete set null default auth.uid(),
  registrado_en   timestamptz not null default now(),
  aprobado_por    uuid references public.usuarios (id) on delete set null,
  aprobado_en     timestamptz,
  hecho_por       uuid references public.usuarios (id) on delete set null,
  hecho_en        timestamptz,
  check (origen_id <> destino_id),
  check (estado <> 'hecho' or monto_destino is not null)
);
comment on table public.erp_traspasos is
  'Dinero que pasa de una cuenta de la empresa a otra: traspaso (misma moneda), cambio de dólares o reposición de caja chica.';

-- p: {origen_id, destino_id, fecha, monto, lugar?, referencia?, nota?}
create function public.erp_traspaso_registrar(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  o public.cuentas_bancarias;
  d public.cuentas_bancarias;
  v_monto numeric := round((p ->> 'monto')::numeric, 2);
  v_fecha date := coalesce(nullif(p ->> 'fecha', '')::date, current_date);
  v_id uuid;
begin
  if not public.erp_paga() then raise exception 'Los traspasos los registra el Jefe administrativo financiero o el Gerente General.'; end if;
  select * into o from public.cuentas_bancarias where id = nullif(p ->> 'origen_id', '')::uuid and activa;
  select * into d from public.cuentas_bancarias where id = nullif(p ->> 'destino_id', '')::uuid and activa;
  if o.id is null or d.id is null then raise exception 'Elija la cuenta de origen y la de destino.'; end if;
  if o.id = d.id then raise exception 'El origen y el destino deben ser cuentas distintas.'; end if;
  if coalesce(v_monto, 0) <= 0 then raise exception 'Escriba el monto.'; end if;
  if d.fondo_fijo is not null then raise exception 'La caja chica se repone con su rendición, no con un traspaso.'; end if;
  if o.moneda = d.moneda then
    insert into public.erp_traspasos (tipo, origen_id, destino_id, fecha, monto_origen, monto_destino, referencia, nota, estado, hecho_por, hecho_en)
    values ('traspaso', o.id, d.id, v_fecha, v_monto, v_monto, nullif(btrim(p ->> 'referencia'), ''), nullif(btrim(p ->> 'nota'), ''),
            'hecho', auth.uid(), now())
    returning id into v_id;
  else
    if coalesce(p ->> 'lugar', '') not in ('banco', 'casa_cambio') then raise exception 'Indique si el cambio es en el banco o en una casa de cambio.'; end if;
    insert into public.erp_traspasos (tipo, origen_id, destino_id, fecha, monto_origen, lugar, nota, estado, aprobado_por, aprobado_en)
    values ('cambio', o.id, d.id, v_fecha, v_monto, p ->> 'lugar', nullif(btrim(p ->> 'nota'), ''),
            case when public.erp_es_gg() then 'aprobado' else 'registrado' end,
            case when public.erp_es_gg() then auth.uid() end, case when public.erp_es_gg() then now() end)
    returning id into v_id;
  end if;
  return v_id;
end $$;

create function public.erp_cambio_decidir(p_id uuid, p_aprobar boolean, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare
  t record;
begin
  if not public.erp_es_gg() then raise exception 'El cambio de dólares lo decide el Gerente General.'; end if;
  select * into t from public.erp_traspasos where id = p_id and tipo = 'cambio' for update;
  if not found or t.estado <> 'registrado' then raise exception 'Ese cambio ya fue decidido.'; end if;
  if not p_aprobar and coalesce(length(btrim(p_motivo)), 0) < 3 then raise exception 'Escriba el motivo del rechazo.'; end if;
  update public.erp_traspasos set estado = case when p_aprobar then 'aprobado' else 'rechazado' end,
         motivo = nullif(btrim(p_motivo), ''), aprobado_por = auth.uid(), aprobado_en = now()
   where id = p_id;
end $$;

-- Cambio hecho: tipo de cambio real (Bs por USD). Diferencia de cambio en Bs: lo que se recibió o pagó de más o de menos
-- frente al tipo de cambio oficial del día (positivo = ganancia).
create function public.erp_cambio_hecho(p_id uuid, p_tc numeric, p_referencia text) returns void
language plpgsql security definer set search_path = public as $$
declare
  t record;
  v_mon_o text;
  v_oficial numeric;
  v_usd numeric;
  v_destino numeric;
begin
  if not public.erp_paga() then raise exception 'El cambio lo hacen el Jefe administrativo financiero o el Gerente General.'; end if;
  select * into t from public.erp_traspasos where id = p_id and tipo = 'cambio' for update;
  if not found or t.estado <> 'aprobado' then raise exception 'Solo se hace un cambio aprobado por el Gerente General.'; end if;
  if coalesce(p_tc, 0) <= 0 then raise exception 'Escriba el tipo de cambio real.'; end if;
  select moneda into v_mon_o from public.cuentas_bancarias where id = t.origen_id;
  v_oficial := public.tipo_cambio_del_dia(current_date);
  if v_mon_o = 'USD' then   -- venta de dólares
    v_usd := t.monto_origen; v_destino := round(t.monto_origen * p_tc, 2);
  else                      -- compra de dólares
    v_destino := round(t.monto_origen / p_tc, 2); v_usd := v_destino;
  end if;
  update public.erp_traspasos set estado = 'hecho', tc_real = p_tc, tc_oficial = v_oficial, monto_destino = v_destino,
         dif_cambio_bs = round(v_usd * (p_tc - v_oficial) * case when v_mon_o = 'USD' then 1 else -1 end, 2),
         referencia = nullif(btrim(p_referencia), ''), hecho_por = auth.uid(), hecho_en = now(), fecha = current_date
   where id = p_id;
end $$;

create function public.erp_traspaso_anular(p_id uuid, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare
  t record;
begin
  if not public.erp_paga() then raise exception 'No tiene permiso para anular traspasos.'; end if;
  if coalesce(length(btrim(p_motivo)), 0) < 3 then raise exception 'Escriba el motivo de la anulación.'; end if;
  select * into t from public.erp_traspasos where id = p_id for update;
  if not found or t.estado in ('anulado', 'rechazado') then raise exception 'Ese traspaso ya está anulado.'; end if;
  if t.tipo = 'reposicion' then raise exception 'Una reposición de caja chica no se anula.'; end if;
  if public.erp__conciliado('traspaso', p_id) then raise exception 'Ese movimiento ya está conciliado: corríjalo con un movimiento nuevo.'; end if;
  update public.erp_traspasos set estado = 'anulado', motivo = btrim(p_motivo) where id = p_id;
end $$;

-- 3. Cargos y abonos del banco (comisiones, ITF, intereses) ----------------------------------------------------------
create table public.erp_movimientos_banco (
  id             uuid primary key default gen_random_uuid(),
  numero         bigint generated always as identity,
  cuenta_id      uuid not null references public.cuentas_bancarias (id) on delete restrict,
  fecha          date not null,
  tipo           text not null check (tipo in ('comision', 'itf', 'interes', 'otro_cargo', 'otro_abono')),
  monto          numeric(14, 2) not null check (monto > 0),
  concepto       text not null check (length(btrim(concepto)) between 3 and 200),
  estado         text not null default 'registrado' check (estado in ('registrado', 'anulado')),
  motivo         text,
  registrado_por uuid references public.usuarios (id) on delete set null default auth.uid(),
  registrado_en  timestamptz not null default now()
);
comment on table public.erp_movimientos_banco is 'Lo que el banco carga o abona por su cuenta (comisiones, ITF, intereses). Solo cuentas de banco.';

create function public.erp_mov_banco_registrar(p_cuenta uuid, p_fecha date, p_tipo text, p_monto numeric, p_concepto text,
                                               p_pendiente uuid default null) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_id uuid;
begin
  if not public.erp_registra() then raise exception 'No tiene permiso para registrar movimientos del banco.'; end if;
  if not exists (select 1 from public.cuentas_bancarias where id = p_cuenta and clase = 'banco') then raise exception 'Elija una cuenta de banco.'; end if;
  if coalesce(p_monto, 0) <= 0 then raise exception 'Escriba el monto.'; end if;
  insert into public.erp_movimientos_banco (cuenta_id, fecha, tipo, monto, concepto)
  values (p_cuenta, coalesce(p_fecha, current_date), p_tipo, round(p_monto, 2), btrim(coalesce(p_concepto, '')))
  returning id into v_id;
  if p_pendiente is not null then
    update public.erp_conciliacion_pendientes set resuelto_por = auth.uid(), resuelto_en = now(), mov_id = v_id
     where id = p_pendiente and resuelto_en is null;
  end if;
  return v_id;
end $$;

create function public.erp_mov_banco_anular(p_id uuid, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.erp_registra() then raise exception 'No tiene permiso.'; end if;
  if coalesce(length(btrim(p_motivo)), 0) < 3 then raise exception 'Escriba el motivo de la anulación.'; end if;
  if public.erp__conciliado('banco', p_id) then raise exception 'Ese movimiento ya está conciliado.'; end if;
  update public.erp_movimientos_banco set estado = 'anulado', motivo = btrim(p_motivo) where id = p_id and estado = 'registrado';
  if not found then raise exception 'Ese movimiento ya está anulado.'; end if;
end $$;

-- 4. Pagos: propuesta del día fijo, urgentes y cuenta de salida ------------------------------------------------------
create table public.erp_propuestas_pago (
  id             uuid primary key default gen_random_uuid(),
  numero         bigint generated always as identity,
  fecha_pago     date not null,
  estado         text not null default 'armando' check (estado in ('armando', 'presentada')),
  nota           text check (nota is null or length(nota) <= 300),
  registrado_por uuid references public.usuarios (id) on delete set null default auth.uid(),
  registrado_en  timestamptz not null default now(),
  presentada_en  timestamptz
);
comment on table public.erp_propuestas_pago is 'Propuesta de pagos del día fijo: lista de pagos registrados que se presenta para firma.';

alter table public.erp_pagos
  add column propuesta_id     uuid references public.erp_propuestas_pago (id) on delete restrict,
  add column urgente          boolean not null default false,
  add column urgente_motivo   text,
  add column cuenta_salida_id uuid references public.cuentas_bancarias (id) on delete restrict;
create index erp_pagos_propuesta_idx on public.erp_pagos (propuesta_id);

create function public.erp_propuesta_crear(p_fecha date, p_nota text) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_dia int := public.erp__dia_pagos();
  v_id uuid;
begin
  if not public.erp_registra() then raise exception 'La propuesta la arma el Jefe administrativo financiero o el auxiliar.'; end if;
  if p_fecha is null then raise exception 'Elija el día de pago.'; end if;
  if v_dia is not null and extract(isodow from p_fecha)::int <> v_dia then
    raise exception 'El día fijo de pagos es %. Un pago de otro día va como urgente.',
      (array['lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábado', 'domingo'])[v_dia];
  end if;
  if exists (select 1 from public.erp_propuestas_pago where fecha_pago = p_fecha) then raise exception 'Ya hay una propuesta para ese día.'; end if;
  insert into public.erp_propuestas_pago (fecha_pago, nota) values (p_fecha, nullif(btrim(p_nota), '')) returning id into v_id;
  return v_id;
end $$;

-- Agrega o quita pagos mientras se arma. Solo pagos registrados, no urgentes y que no estén en otra propuesta.
create function public.erp_propuesta_pagos(p_id uuid, p_pagos uuid[]) returns int
language plpgsql security definer set search_path = public as $$
declare
  v_n int;
begin
  if not public.erp_registra() then raise exception 'La propuesta la arma el Jefe administrativo financiero o el auxiliar.'; end if;
  if not exists (select 1 from public.erp_propuestas_pago where id = p_id and estado = 'armando') then
    raise exception 'Esa propuesta ya fue presentada: no se cambia.';
  end if;
  update public.erp_pagos set propuesta_id = null where propuesta_id = p_id and not (id = any (coalesce(p_pagos, '{}')));
  update public.erp_pagos set propuesta_id = p_id
   where id = any (coalesce(p_pagos, '{}')) and estado = 'registrado' and not urgente and (propuesta_id is null or propuesta_id = p_id);
  select count(*) into v_n from public.erp_pagos where propuesta_id = p_id;
  return v_n;
end $$;

create function public.erp_propuesta_presentar(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.erp_registra() then raise exception 'No tiene permiso.'; end if;
  if not exists (select 1 from public.erp_pagos where propuesta_id = p_id) then raise exception 'La propuesta no tiene pagos.'; end if;
  update public.erp_propuestas_pago set estado = 'presentada', presentada_en = now() where id = p_id and estado = 'armando';
  if not found then raise exception 'Esa propuesta ya fue presentada.'; end if;
end $$;

-- Firma de una vez todos los pagos de la propuesta que le corresponden a quien firma. Devuelve cuántos firmó.
create function public.erp_propuesta_firmar(p_id uuid) returns int
language plpgsql security definer set search_path = public as $$
declare
  r record;
  v_n int := 0;
begin
  if not exists (select 1 from public.erp_propuestas_pago where id = p_id and estado = 'presentada') then
    raise exception 'Primero se presenta la propuesta.';
  end if;
  for r in select id, origen_tipo, moneda, monto, registrado_por from public.erp_pagos
            where propuesta_id = p_id and estado = 'registrado' order by numero loop
    if public.erp_puede_aprobar(case when r.origen_tipo = 'estiba' then 'estiba' else 'general' end, public.erp_bs(r.moneda, r.monto), r.registrado_por) then
      perform public.erp_pago_decidir(r.id, true, null);
      v_n := v_n + 1;
    end if;
  end loop;
  if v_n = 0 then raise exception 'No hay pagos de esta propuesta que le corresponda firmar.'; end if;
  return v_n;
end $$;

-- Pago urgente: fuera de la propuesta, con motivo. Lleva las mismas firmas.
create function public.erp_pago_urgente(p_id uuid, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.erp_registra() then raise exception 'No tiene permiso.'; end if;
  if coalesce(length(btrim(p_motivo)), 0) < 3 then raise exception 'Escriba por qué es urgente.'; end if;
  update public.erp_pagos set urgente = true, urgente_motivo = btrim(p_motivo), propuesta_id = null
   where id = p_id and estado = 'registrado'
     and (propuesta_id is null or exists (select 1 from public.erp_propuestas_pago where id = propuesta_id and estado = 'armando'));
  if not found then raise exception 'Solo se marca urgente un pago por aprobar que no esté en una propuesta presentada.'; end if;
end $$;

-- Firma de un pago (reemplaza la de la fase 1): igual que antes, pero solo dentro de una propuesta presentada o si es urgente.
create or replace function public.erp_pago_decidir(p_id uuid, p_aprobar boolean, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare
  g record;
  v_cuenta uuid;
begin
  select * into g from public.erp_pagos where id = p_id for update;
  if not found or g.estado <> 'registrado' then raise exception 'Ese pago ya fue decidido.'; end if;
  if not public.erp_puede_aprobar(case when g.origen_tipo = 'estiba' then 'estiba' else 'general' end, public.erp_bs(g.moneda, g.monto), g.registrado_por) then
    raise exception 'No le corresponde aprobar este pago (desde Bs 20.000 aprueba el Gerente General; nadie aprueba lo que registró).';
  end if;
  if not p_aprobar then
    if coalesce(length(btrim(p_motivo)), 0) < 3 then raise exception 'Escriba el motivo del rechazo.'; end if;
    update public.erp_pagos set estado = 'rechazado', aprobado_por = auth.uid(), aprobado_en = now(), motivo = btrim(p_motivo) where id = p_id;
    return;
  end if;
  if g.medio = 'efectivo' and public.erp_bs(g.moneda, g.monto) >= 50000 then
    raise exception 'Desde Bs 50.000 el pago va por banco, no en efectivo.';
  end if;
  if not g.urgente and not exists (select 1 from public.erp_propuestas_pago where id = g.propuesta_id and estado = 'presentada') then
    raise exception 'Este pago se firma en la propuesta del día de pagos. Si no puede esperar, márquelo como urgente.';
  end if;
  if g.medio in ('transferencia', 'deposito') then
    select id into v_cuenta from public.erp_cuentas_bancarias where tercero_id = g.beneficiario_id and vigente;
    if v_cuenta is null then raise exception 'El beneficiario no tiene cuenta bancaria registrada.'; end if;
  end if;
  update public.erp_pagos set estado = 'aprobado', aprobado_por = auth.uid(), aprobado_en = now(), cuenta_id = v_cuenta where id = p_id;
end $$;

-- Hacer el pago: solo lo aprobado, desde una cuenta de la empresa de la misma moneda (efectivo: una caja). Baja la deuda.
create function public.erp_pago_hacer(p_id uuid, p_cuenta uuid, p_referencia text) returns void
language plpgsql security definer set search_path = public as $$
declare
  g record;
  c public.cuentas_bancarias;
begin
  select * into g from public.erp_pagos where id = p_id;
  if not found then raise exception 'Ese pago no existe.'; end if;
  select * into c from public.cuentas_bancarias where id = p_cuenta and activa;
  if c.id is null then raise exception 'Elija la cuenta de la que sale el dinero.'; end if;
  if c.moneda <> g.moneda then raise exception 'La cuenta de salida debe ser en %.', g.moneda; end if;
  if c.fondo_fijo is not null then raise exception 'La caja chica no paga deudas: solo gastos menores.'; end if;
  if g.medio = 'efectivo' and public.erp_bs(g.moneda, g.monto) >= 50000 then
    raise exception 'Desde Bs 50.000 el pago va por banco, no en efectivo. Anule este pago y regístrelo por transferencia.';
  end if;
  if (g.medio = 'efectivo') <> (c.clase = 'caja') then
    raise exception '%', case when g.medio = 'efectivo' then 'Un pago en efectivo sale de una caja.' else 'Un pago por banco sale de una cuenta de banco.' end;
  end if;
  perform public.erp__pago_pagado(p_id, p_referencia);
  update public.erp_pagos set cuenta_salida_id = p_cuenta where id = p_id;
end $$;

-- La marca de pagado de la fase 1 queda solo para uso interno: desde ahora se paga eligiendo la cuenta de salida.
alter function public.erp_pago_pagado(uuid, text) rename to erp__pago_pagado;
create function public.erp_pago_pagado(p_id uuid, p_referencia text) returns void
language plpgsql security definer set search_path = public as $$
begin
  raise exception 'Elija la cuenta de la que sale el dinero (pantalla Pagos y anticipos).';
end $$;

-- Datos de la fase 3 de cada pago (la lista de la fase 1 no cambia).
create function public.erp_pagos_fase3()
returns table (id uuid, urgente boolean, urgente_motivo text, propuesta_id uuid, propuesta_numero bigint, propuesta_estado text,
               cuenta_salida text, firmable boolean)
language sql stable security definer set search_path = public as $$
  select g.id, g.urgente, g.urgente_motivo, g.propuesta_id, pp.numero, pp.estado,
         (select c.banco || coalesce(' · ' || c.ultimos4, '') from public.cuentas_bancarias c where c.id = g.cuenta_salida_id),
         g.urgente or coalesce(pp.estado = 'presentada', false)
    from public.erp_pagos g left join public.erp_propuestas_pago pp on pp.id = g.propuesta_id
   where public.erp_acceso() and (g.origen_tipo is distinct from 'estiba' or public.erp_registra())
$$;

create function public.erp_propuestas_lista()
returns table (id uuid, numero bigint, fecha_pago date, estado text, nota text, registrado_por text, pagos bigint,
               por_firmar bigint, por_pagar bigint, pagados bigint, total_bob numeric, total_usd numeric, me_toca bigint)
language sql stable security definer set search_path = public as $$
  select pp.id, pp.numero, pp.fecha_pago, pp.estado, pp.nota, u.nombre, count(g.id),
         count(g.id) filter (where g.estado = 'registrado'), count(g.id) filter (where g.estado = 'aprobado'),
         count(g.id) filter (where g.estado = 'pagado'),
         coalesce(sum(g.monto) filter (where g.moneda = 'BOB' and g.estado not in ('rechazado', 'anulado')), 0),
         coalesce(sum(g.monto) filter (where g.moneda = 'USD' and g.estado not in ('rechazado', 'anulado')), 0),
         count(g.id) filter (where pp.estado = 'presentada' and g.estado = 'registrado'
           and public.erp_puede_aprobar(case when g.origen_tipo = 'estiba' then 'estiba' else 'general' end, public.erp_bs(g.moneda, g.monto), g.registrado_por))
    from public.erp_propuestas_pago pp
    left join public.erp_pagos g on g.propuesta_id = pp.id
    left join public.usuarios u on u.id = pp.registrado_por
   where public.erp_acceso()
   group by pp.id, u.nombre
   order by pp.fecha_pago desc
$$;

-- 5. Caja chica ---------------------------------------------------------------------------------------------------
create table public.erp_cc_rendiciones (
  id             uuid primary key default gen_random_uuid(),
  numero         bigint generated always as identity,
  caja_id        uuid not null references public.cuentas_bancarias (id) on delete restrict,
  total          numeric(14, 2) not null check (total > 0),
  estado         text not null default 'presentada' check (estado in ('presentada', 'aprobada', 'rechazada')),
  motivo         text,
  presentada_por uuid references public.usuarios (id) on delete set null default auth.uid(),
  presentada_en  timestamptz not null default now(),
  aprobado_por   uuid references public.usuarios (id) on delete set null,
  aprobado_en    timestamptz,
  traspaso_id    uuid references public.erp_traspasos (id) on delete restrict
);

create table public.erp_cc_gastos (
  id                 uuid primary key default gen_random_uuid(),
  numero             bigint generated always as identity,
  caja_id            uuid not null references public.cuentas_bancarias (id) on delete restrict,
  fecha              date not null,
  concepto           text not null check (length(btrim(concepto)) between 3 and 200),
  monto              numeric(14, 2) not null check (monto > 0 and monto <= 1000),
  comprobante        text not null check (comprobante in ('factura', 'recibo', 'sin_comprobante')),
  comprobante_numero text check (comprobante_numero is null or length(btrim(comprobante_numero)) between 1 and 40),
  rendicion_id       uuid references public.erp_cc_rendiciones (id) on delete restrict,
  estado             text not null default 'registrado' check (estado in ('registrado', 'anulado')),
  motivo             text,
  registrado_por     uuid references public.usuarios (id) on delete set null default auth.uid(),
  registrado_en      timestamptz not null default now()
);
create index erp_cc_gastos_caja_idx on public.erp_cc_gastos (caja_id, rendicion_id);

create function public.erp__es_custodio(p_caja uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.cuentas_bancarias where id = p_caja and custodio_id = auth.uid() and fondo_fijo is not null)
$$;

create function public.erp_cc_gasto_registrar(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_caja uuid := nullif(p ->> 'caja_id', '')::uuid;
  v_monto numeric := round((p ->> 'monto')::numeric, 2);
  v_id uuid;
begin
  if not public.erp__es_custodio(v_caja) then raise exception 'Los gastos de caja chica los registra su custodio.'; end if;
  if coalesce(v_monto, 0) <= 0 then raise exception 'Escriba el monto.'; end if;
  if v_monto > 1000 then raise exception 'El tope por gasto es Bs 1.000. Un gasto mayor va como pago normal, con su firma.'; end if;
  if v_monto > public.erp__saldo_cuenta(v_caja, null) then raise exception 'No alcanza el efectivo de la caja chica: presente la rendición.'; end if;
  if coalesce(p ->> 'comprobante', '') not in ('factura', 'recibo', 'sin_comprobante') then raise exception 'Indique el comprobante.'; end if;
  if p ->> 'comprobante' <> 'sin_comprobante' and nullif(btrim(p ->> 'comprobante_numero'), '') is null then
    raise exception 'Escriba el número del comprobante.';
  end if;
  insert into public.erp_cc_gastos (caja_id, fecha, concepto, monto, comprobante, comprobante_numero)
  values (v_caja, coalesce(nullif(p ->> 'fecha', '')::date, current_date), btrim(coalesce(p ->> 'concepto', '')), v_monto,
          p ->> 'comprobante', nullif(btrim(p ->> 'comprobante_numero'), ''))
  returning id into v_id;
  return v_id;
end $$;

create function public.erp_cc_gasto_anular(p_id uuid, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare
  g record;
begin
  select * into g from public.erp_cc_gastos where id = p_id for update;
  if not found or g.estado <> 'registrado' or g.rendicion_id is not null then raise exception 'Solo se anula un gasto que aún no se rindió.'; end if;
  if not public.erp__es_custodio(g.caja_id) then raise exception 'Lo anula el custodio de la caja chica.'; end if;
  if coalesce(length(btrim(p_motivo)), 0) < 3 then raise exception 'Escriba el motivo de la anulación.'; end if;
  update public.erp_cc_gastos set estado = 'anulado', motivo = btrim(p_motivo) where id = p_id;
end $$;

-- Rendición: el custodio presenta todos los gastos sin rendir.
create function public.erp_cc_rendir(p_caja uuid) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_total numeric;
  v_id uuid;
begin
  if not public.erp__es_custodio(p_caja) then raise exception 'La rendición la presenta el custodio de la caja chica.'; end if;
  if exists (select 1 from public.erp_cc_rendiciones where caja_id = p_caja and estado = 'presentada') then
    raise exception 'Ya hay una rendición esperando aprobación.';
  end if;
  select sum(monto) into v_total from public.erp_cc_gastos where caja_id = p_caja and estado = 'registrado' and rendicion_id is null;
  if coalesce(v_total, 0) = 0 then raise exception 'No hay gastos por rendir.'; end if;
  insert into public.erp_cc_rendiciones (caja_id, total) values (p_caja, v_total) returning id into v_id;
  update public.erp_cc_gastos set rendicion_id = v_id where caja_id = p_caja and estado = 'registrado' and rendicion_id is null;
  return v_id;
end $$;

-- Aprobar la rendición = reponer el fondo desde una cuenta de la empresa (en Bs). La aprueba el Jefe adm. financiero
-- (o el Gerente General si el Jefe es el custodio). Nunca el custodio. Rechazar devuelve los gastos a «por rendir».
create function public.erp_cc_rendicion_decidir(p_id uuid, p_aprobar boolean, p_origen uuid, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare
  r record;
  v_custodio uuid;
  o public.cuentas_bancarias;
  v_tr uuid;
begin
  select * into r from public.erp_cc_rendiciones where id = p_id for update;
  if not found or r.estado <> 'presentada' then raise exception 'Esa rendición ya fue decidida.'; end if;
  select custodio_id into v_custodio from public.cuentas_bancarias where id = r.caja_id;
  if v_custodio = auth.uid() or r.presentada_por = auth.uid() then raise exception 'El custodio no aprueba su propia reposición.'; end if;
  if not (coalesce(public.erp_cargo() = 'jefe_adm_financiero', false)
          or (public.erp_es_gg() and public.erp_cargo_de(v_custodio) = 'jefe_adm_financiero')) then
    raise exception 'La reposición la aprueba el Jefe administrativo financiero.';
  end if;
  if not p_aprobar then
    if coalesce(length(btrim(p_motivo)), 0) < 3 then raise exception 'Escriba el motivo del rechazo.'; end if;
    update public.erp_cc_rendiciones set estado = 'rechazada', motivo = btrim(p_motivo), aprobado_por = auth.uid(), aprobado_en = now() where id = p_id;
    update public.erp_cc_gastos set rendicion_id = null where rendicion_id = p_id;
    return;
  end if;
  select * into o from public.cuentas_bancarias where id = p_origen and activa;
  if o.id is null or o.moneda <> 'BOB' or o.fondo_fijo is not null then raise exception 'Elija la cuenta en bolivianos de la que sale la reposición.'; end if;
  insert into public.erp_traspasos (tipo, origen_id, destino_id, fecha, monto_origen, monto_destino, nota, estado,
                                    aprobado_por, aprobado_en, hecho_por, hecho_en)
  values ('reposicion', o.id, r.caja_id, current_date, r.total, r.total, format('Reposición de caja chica · rendición %s', r.numero),
          'hecho', auth.uid(), now(), auth.uid(), now())
  returning id into v_tr;
  update public.erp_cc_rendiciones set estado = 'aprobada', aprobado_por = auth.uid(), aprobado_en = now(), traspaso_id = v_tr where id = p_id;
end $$;

-- 6. Arqueo sorpresa ----------------------------------------------------------------------------------------------
-- Lo hace el Jefe adm. financiero o el Gerente General, nunca el custodio. Si hay diferencia, el ajuste lo aprueba
-- el Gerente General (si contó él, el Jefe adm. financiero) y recién ahí entra como movimiento de la caja.
create table public.erp_arqueos (
  id             uuid primary key default gen_random_uuid(),
  numero         bigint generated always as identity,
  caja_id        uuid not null references public.cuentas_bancarias (id) on delete restrict,
  fecha          date not null default current_date,
  contado        numeric(14, 2) not null check (contado >= 0),
  saldo_sistema  numeric(14, 2) not null,
  diferencia     numeric(14, 2) generated always as (contado - saldo_sistema) stored,
  nota           text check (nota is null or length(nota) <= 300),
  estado         text not null check (estado in ('cuadra', 'por_aprobar', 'ajustado', 'rechazado')),
  motivo         text,
  hecho_por      uuid references public.usuarios (id) on delete set null default auth.uid(),
  hecho_en       timestamptz not null default now(),
  aprobado_por   uuid references public.usuarios (id) on delete set null,
  aprobado_en    timestamptz
);

create function public.erp_arqueo_registrar(p_caja uuid, p_contado numeric, p_nota text) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_saldo numeric;
  v_id uuid;
begin
  if not public.erp_paga() then raise exception 'El arqueo lo hace el Jefe administrativo financiero o el Gerente General.'; end if;
  if not exists (select 1 from public.cuentas_bancarias where id = p_caja and clase = 'caja') then raise exception 'Elija una caja.'; end if;
  if exists (select 1 from public.cuentas_bancarias where id = p_caja and custodio_id = auth.uid()) then
    raise exception 'El custodio no hace el arqueo de su propia caja.';
  end if;
  if p_contado is null or p_contado < 0 then raise exception 'Escriba el efectivo contado.'; end if;
  v_saldo := public.erp__saldo_cuenta(p_caja, null);
  if round(p_contado, 2) <> v_saldo and coalesce(length(btrim(p_nota)), 0) < 3 then raise exception 'Hay diferencia: escriba la explicación.'; end if;
  insert into public.erp_arqueos (caja_id, contado, saldo_sistema, nota, estado)
  values (p_caja, round(p_contado, 2), v_saldo, nullif(btrim(p_nota), ''), case when round(p_contado, 2) = v_saldo then 'cuadra' else 'por_aprobar' end)
  returning id into v_id;
  return v_id;
end $$;

create function public.erp_arqueo_decidir(p_id uuid, p_aprobar boolean, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare
  a record;
begin
  select * into a from public.erp_arqueos where id = p_id for update;
  if not found or a.estado <> 'por_aprobar' then raise exception 'Ese arqueo no espera aprobación.'; end if;
  if not public.erp_puede_aprobar('soya', null, a.hecho_por) then
    raise exception 'El ajuste de arqueo lo aprueba el Gerente General (si contó él, el Jefe administrativo financiero).';
  end if;
  if not p_aprobar and coalesce(length(btrim(p_motivo)), 0) < 3 then raise exception 'Escriba el motivo del rechazo.'; end if;
  update public.erp_arqueos set estado = case when p_aprobar then 'ajustado' else 'rechazado' end, motivo = nullif(btrim(p_motivo), ''),
         aprobado_por = auth.uid(), aprobado_en = now()
   where id = p_id;
end $$;

-- 7. Conciliación mensual ------------------------------------------------------------------------------------------
create table public.erp_conciliaciones (
  id             uuid primary key default gen_random_uuid(),
  cuenta_id      uuid not null references public.cuentas_bancarias (id) on delete restrict,
  mes            date not null check (extract(day from mes) = 1),
  saldo_extracto numeric(14, 2),
  estado         text not null default 'abierta' check (estado in ('abierta', 'cerrada')),
  diferencia     numeric(14, 2),
  nota           text,
  abierta_por    uuid references public.usuarios (id) on delete set null default auth.uid(),
  abierta_en     timestamptz not null default now(),
  cerrada_por    uuid references public.usuarios (id) on delete set null,
  cerrada_en     timestamptz,
  unique (cuenta_id, mes)
);

create table public.erp_conciliacion_marcas (
  conciliacion_id uuid not null references public.erp_conciliaciones (id) on delete restrict,
  cuenta_id       uuid not null references public.cuentas_bancarias (id) on delete restrict,
  origen_tipo     text not null,
  origen_id       uuid not null,
  marcado_por     uuid references public.usuarios (id) on delete set null default auth.uid(),
  marcado_en      timestamptz not null default now(),
  primary key (cuenta_id, origen_tipo, origen_id)
);

-- Lo que trae el extracto y falta en el sistema: le llega al Jefe adm. financiero para registrarlo.
create table public.erp_conciliacion_pendientes (
  id              uuid primary key default gen_random_uuid(),
  conciliacion_id uuid not null references public.erp_conciliaciones (id) on delete restrict,
  fecha           date not null,
  concepto        text not null check (length(btrim(concepto)) between 3 and 200),
  monto           numeric(14, 2) not null check (monto <> 0),
  anotado_por     uuid references public.usuarios (id) on delete set null default auth.uid(),
  anotado_en      timestamptz not null default now(),
  resuelto_por    uuid references public.usuarios (id) on delete set null,
  resuelto_en     timestamptz,
  mov_id          uuid references public.erp_movimientos_banco (id) on delete set null
);

create function public.erp__conciliado(p_origen_tipo text, p_origen uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.erp_conciliacion_marcas where origen_tipo = p_origen_tipo and origen_id = p_origen)
$$;

-- 8. Movimientos de cada cuenta (todo lo que entra y sale) -----------------------------------------------------------
-- Entradas: saldo inicial aprobado, cobros confirmados (el efectivo, en la caja de cobros), traspasos recibidos, abonos
-- del banco, ajustes de arqueo positivos. Salidas: pagos hechos, traspasos enviados, gastos de caja chica, cargos del banco.
create function public.erp__movimientos()
returns table (cuenta_id uuid, fecha date, origen_tipo text, origen_id uuid, concepto text, monto numeric, registrado_en timestamptz)
language sql stable security definer set search_path = public as $$
  select s.cuenta_id, s.fecha, 'saldo_inicial', s.cuenta_id, 'Saldo inicial', s.monto, s.registrado_en
    from public.erp_saldos_iniciales s where s.estado = 'aprobado'
  union all
  select g.cuenta_salida_id, coalesce((g.pagado_en at time zone 'America/La_Paz')::date, g.fecha), 'pago', g.id,
         format('%s %s · %s%s', case g.tipo when 'anticipo' then 'Anticipo' else 'Pago' end, g.numero, b.nombre,
                coalesce(' · ' || g.referencia, '')),
         -g.monto, g.pagado_en
    from public.erp_pagos g join public.terceros b on b.id = g.beneficiario_id
   where g.estado = 'pagado' and g.cuenta_salida_id is not null
  union all
  select coalesce(k.cuenta_id, public.erp__caja_cobros()),
         case when k.medio = 'cheque' then coalesce((k.confirmado_en at time zone 'America/La_Paz')::date, k.fecha) else k.fecha end,
         'cobro', k.id, format('Cobro %s · %s%s', k.numero, t.nombre, coalesce(' · ' || k.referencia, '')), k.recibido, k.confirmado_en
    from public.erp_cobros k join public.terceros t on t.id = k.tercero_id
   where k.estado = 'confirmado' and coalesce(k.cuenta_id, public.erp__caja_cobros()) is not null
  union all
  select x.origen_id, x.fecha, 'traspaso', x.id,
         format('%s %s a %s%s', case x.tipo when 'cambio' then 'Cambio' when 'reposicion' then 'Reposición caja chica' else 'Traspaso' end,
                x.numero, d.banco, coalesce(' · TC ' || x.tc_real, '')), -x.monto_origen, x.hecho_en
    from public.erp_traspasos x join public.cuentas_bancarias d on d.id = x.destino_id where x.estado = 'hecho'
  union all
  select x.destino_id, x.fecha, 'traspaso', x.id,
         format('%s %s desde %s%s', case x.tipo when 'cambio' then 'Cambio' when 'reposicion' then 'Reposición caja chica' else 'Traspaso' end,
                x.numero, o.banco, coalesce(' · TC ' || x.tc_real, '')), x.monto_destino, x.hecho_en
    from public.erp_traspasos x join public.cuentas_bancarias o on o.id = x.origen_id where x.estado = 'hecho'
  union all
  select m.cuenta_id, m.fecha, 'banco', m.id, m.concepto, case when m.tipo in ('interes', 'otro_abono') then m.monto else -m.monto end, m.registrado_en
    from public.erp_movimientos_banco m where m.estado = 'registrado'
  union all
  select c.caja_id, c.fecha, 'gasto_cc', c.id, format('Gasto %s · %s', c.numero, c.concepto), -c.monto, c.registrado_en
    from public.erp_cc_gastos c where c.estado = 'registrado'
  union all
  select a.caja_id, a.fecha, 'arqueo', a.id, format('Ajuste por arqueo %s', a.numero), a.diferencia, a.aprobado_en
    from public.erp_arqueos a where a.estado = 'ajustado'
$$;

create function public.erp__saldo_cuenta(p_cuenta uuid, p_hasta date) returns numeric
language sql stable security definer set search_path = public as $$
  select coalesce(sum(monto), 0) from public.erp__movimientos() where cuenta_id = p_cuenta and (p_hasta is null or fecha <= p_hasta)
$$;

create function public.erp_cuentas_propias()
returns table (id uuid, clase text, nombre text, ultimos4 text, moneda text, activa boolean, fondo_fijo numeric, custodio_id uuid,
               custodio text, saldo numeric, sin_conciliar bigint, saldo_inicial_estado text, caja_cobros boolean, ultimo_arqueo date)
language sql stable security definer set search_path = public as $$
  with m as (select * from public.erp__movimientos())
  select c.id, c.clase, c.banco, c.ultimos4, c.moneda, c.activa, c.fondo_fijo, c.custodio_id, u.nombre,
         coalesce((select sum(m.monto) from m where m.cuenta_id = c.id), 0),
         (select count(*) from m where m.cuenta_id = c.id and not exists (
            select 1 from public.erp_conciliacion_marcas k where k.cuenta_id = c.id and k.origen_tipo = m.origen_tipo and k.origen_id = m.origen_id)),
         (select s.estado from public.erp_saldos_iniciales s where s.cuenta_id = c.id),
         c.id = public.erp__caja_cobros(),
         (select max(a.fecha) from public.erp_arqueos a where a.caja_id = c.id)
    from public.cuentas_bancarias c left join public.usuarios u on u.id = c.custodio_id
   where public.erp_acceso()
   order by c.activa desc, c.clase, c.fondo_fijo is not null, c.moneda, c.banco
$$;

create function public.erp_movimientos_cuenta(p_cuenta uuid, p_desde date, p_hasta date)
returns table (fecha date, origen_tipo text, origen_id uuid, concepto text, entrada numeric, salida numeric, saldo numeric,
               conciliado boolean, conciliacion_mes date)
language sql stable security definer set search_path = public as $$
  with m as (
    select x.*, sum(x.monto) over (order by x.fecha, x.registrado_en, x.origen_id) saldo
      from public.erp__movimientos() x where x.cuenta_id = p_cuenta
  )
  select m.fecha, m.origen_tipo, m.origen_id, m.concepto, case when m.monto > 0 then m.monto end, case when m.monto < 0 then -m.monto end,
         m.saldo, k.origen_id is not null, kc.mes
    from m
    left join public.erp_conciliacion_marcas k on k.cuenta_id = p_cuenta and k.origen_tipo = m.origen_tipo and k.origen_id = m.origen_id
    left join public.erp_conciliaciones kc on kc.id = k.conciliacion_id
   where public.erp_acceso() and (p_desde is null or m.fecha >= p_desde) and (p_hasta is null or m.fecha <= p_hasta)
   order by m.fecha, m.registrado_en, m.origen_id
$$;

create function public.erp_traspasos_lista()
returns table (id uuid, numero bigint, tipo text, origen text, destino text, mon_origen text, mon_destino text, fecha date,
               monto_origen numeric, monto_destino numeric, lugar text, tc_real numeric, tc_oficial numeric, dif_cambio_bs numeric,
               referencia text, nota text, estado text, motivo text, registrado_por text, puedo_decidir boolean, puedo_hacer boolean)
language sql stable security definer set search_path = public as $$
  select x.id, x.numero, x.tipo, o.banco || coalesce(' · ' || o.ultimos4, ''), d.banco || coalesce(' · ' || d.ultimos4, ''), o.moneda, d.moneda,
         x.fecha, x.monto_origen, x.monto_destino, x.lugar, x.tc_real, x.tc_oficial, x.dif_cambio_bs, x.referencia, x.nota, x.estado, x.motivo,
         u.nombre, x.tipo = 'cambio' and x.estado = 'registrado' and public.erp_es_gg(), x.tipo = 'cambio' and x.estado = 'aprobado' and public.erp_paga()
    from public.erp_traspasos x
    join public.cuentas_bancarias o on o.id = x.origen_id
    join public.cuentas_bancarias d on d.id = x.destino_id
    left join public.usuarios u on u.id = x.registrado_por
   where public.erp_acceso()
   order by x.numero desc
$$;

create function public.erp_cc_estado()
returns table (caja_id uuid, nombre text, fondo numeric, saldo numeric, custodio text, soy_custodio boolean, por_rendir numeric,
               gastos_por_rendir bigint, ultima_rendicion timestamptz, ultimo_arqueo date, rendicion_presentada uuid)
language sql stable security definer set search_path = public as $$
  select c.id, c.banco, c.fondo_fijo, public.erp__saldo_cuenta(c.id, null), u.nombre, c.custodio_id = auth.uid(),
         coalesce((select sum(g.monto) from public.erp_cc_gastos g where g.caja_id = c.id and g.estado = 'registrado' and g.rendicion_id is null), 0),
         (select count(*) from public.erp_cc_gastos g where g.caja_id = c.id and g.estado = 'registrado' and g.rendicion_id is null),
         (select max(r.presentada_en) from public.erp_cc_rendiciones r where r.caja_id = c.id),
         (select max(a.fecha) from public.erp_arqueos a where a.caja_id = c.id),
         (select r.id from public.erp_cc_rendiciones r where r.caja_id = c.id and r.estado = 'presentada' limit 1)
    from public.cuentas_bancarias c left join public.usuarios u on u.id = c.custodio_id
   where public.erp_acceso() and c.fondo_fijo is not null and c.activa
   order by c.banco
$$;

create function public.erp_cc_gastos_lista(p_caja uuid)
returns table (id uuid, numero bigint, fecha date, concepto text, monto numeric, comprobante text, comprobante_numero text,
               rendicion_numero bigint, rendicion_estado text, estado text, motivo text, registrado_por text)
language sql stable security definer set search_path = public as $$
  select g.id, g.numero, g.fecha, g.concepto, g.monto, g.comprobante, g.comprobante_numero, r.numero, r.estado, g.estado, g.motivo, u.nombre
    from public.erp_cc_gastos g
    left join public.erp_cc_rendiciones r on r.id = g.rendicion_id
    left join public.usuarios u on u.id = g.registrado_por
   where public.erp_acceso() and g.caja_id = p_caja
   order by g.rendicion_id is not null, g.fecha desc, g.numero desc
   limit 200
$$;

create function public.erp_cc_rendiciones_lista(p_caja uuid)
returns table (id uuid, numero bigint, total numeric, gastos bigint, estado text, motivo text, presentada_por text, presentada_en timestamptz,
               aprobado_por text, puedo_decidir boolean)
language sql stable security definer set search_path = public as $$
  select r.id, r.numero, r.total, (select count(*) from public.erp_cc_gastos g where g.rendicion_id = r.id), r.estado, r.motivo,
         up.nombre, r.presentada_en, ua.nombre,
         r.estado = 'presentada' and r.presentada_por is distinct from auth.uid() and c.custodio_id is distinct from auth.uid()
           and (coalesce(public.erp_cargo() = 'jefe_adm_financiero', false)
                or (public.erp_es_gg() and public.erp_cargo_de(c.custodio_id) = 'jefe_adm_financiero'))
    from public.erp_cc_rendiciones r
    join public.cuentas_bancarias c on c.id = r.caja_id
    left join public.usuarios up on up.id = r.presentada_por
    left join public.usuarios ua on ua.id = r.aprobado_por
   where public.erp_acceso() and r.caja_id = p_caja
   order by r.numero desc
$$;

create function public.erp_arqueos_lista()
returns table (id uuid, numero bigint, caja text, fecha date, contado numeric, saldo_sistema numeric, diferencia numeric, nota text,
               estado text, motivo text, hecho_por text, puedo_decidir boolean)
language sql stable security definer set search_path = public as $$
  select a.id, a.numero, c.banco, a.fecha, a.contado, a.saldo_sistema, a.diferencia, a.nota, a.estado, a.motivo, u.nombre,
         a.estado = 'por_aprobar' and public.erp_puede_aprobar('soya', null, a.hecho_por)
    from public.erp_arqueos a join public.cuentas_bancarias c on c.id = a.caja_id left join public.usuarios u on u.id = a.hecho_por
   where public.erp_acceso()
   order by a.numero desc
   limit 100
$$;

-- 9. Conciliación: funciones ------------------------------------------------------------------------------------
create function public.erp_conciliacion_abrir(p_cuenta uuid, p_mes date) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_mes date := date_trunc('month', p_mes)::date;
  v_id uuid;
begin
  if not public.erp_concilia() then raise exception 'La conciliación la hace la contadora.'; end if;
  if not exists (select 1 from public.cuentas_bancarias where id = p_cuenta and clase = 'banco') then raise exception 'Elija una cuenta de banco.'; end if;
  if exists (select 1 from public.erp_conciliaciones where cuenta_id = p_cuenta and mes < v_mes and estado = 'abierta') then
    raise exception 'Primero cierre la conciliación del mes anterior de esa cuenta.';
  end if;
  insert into public.erp_conciliaciones (cuenta_id, mes) values (p_cuenta, v_mes)
  on conflict (cuenta_id, mes) do update set mes = excluded.mes
  returning id into v_id;
  return v_id;
end $$;

-- Guarda el saldo del extracto y las marcas del mes: p_marcas son claves «tipo|id» de los movimientos que coinciden.
create function public.erp_conciliacion_guardar(p_id uuid, p_saldo_extracto numeric, p_marcas text[]) returns void
language plpgsql security definer set search_path = public as $$
declare
  k record;
  v_fin date;
begin
  if not public.erp_concilia() then raise exception 'La conciliación la hace la contadora.'; end if;
  select * into k from public.erp_conciliaciones where id = p_id for update;
  if not found or k.estado <> 'abierta' then raise exception 'Esa conciliación ya está cerrada.'; end if;
  v_fin := (k.mes + interval '1 month - 1 day')::date;
  update public.erp_conciliaciones set saldo_extracto = round(p_saldo_extracto, 2) where id = p_id;
  delete from public.erp_conciliacion_marcas where conciliacion_id = p_id;
  insert into public.erp_conciliacion_marcas (conciliacion_id, cuenta_id, origen_tipo, origen_id)
  select p_id, k.cuenta_id, m.origen_tipo, m.origen_id
    from public.erp__movimientos() m
   where m.cuenta_id = k.cuenta_id and m.fecha <= v_fin
     and (m.origen_tipo || '|' || m.origen_id) = any (coalesce(p_marcas, '{}'))
     and not exists (select 1 from public.erp_conciliacion_marcas x where x.cuenta_id = k.cuenta_id and x.origen_tipo = m.origen_tipo and x.origen_id = m.origen_id);
end $$;

create function public.erp_conciliacion_pendiente(p_id uuid, p_fecha date, p_concepto text, p_monto numeric) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.erp_concilia() then raise exception 'La conciliación la hace la contadora.'; end if;
  if not exists (select 1 from public.erp_conciliaciones where id = p_id and estado = 'abierta') then raise exception 'Esa conciliación ya está cerrada.'; end if;
  if coalesce(p_monto, 0) = 0 then raise exception 'Escriba el monto (negativo si es un cargo).'; end if;
  insert into public.erp_conciliacion_pendientes (conciliacion_id, fecha, concepto, monto)
  values (p_id, coalesce(p_fecha, current_date), btrim(coalesce(p_concepto, '')), round(p_monto, 2));
end $$;

-- Saldo conciliado = suma de todo lo marcado en esta cuenta hasta este mes. Diferencia = extracto − conciliado.
create function public.erp__conciliado_hasta(p_id uuid) returns numeric
language sql stable security definer set search_path = public as $$
  select coalesce(sum(m.monto), 0)
    from public.erp_conciliaciones k
    join public.erp_conciliacion_marcas x on x.cuenta_id = k.cuenta_id
    join public.erp_conciliaciones kx on kx.id = x.conciliacion_id and kx.mes <= k.mes
    join public.erp__movimientos() m on m.cuenta_id = x.cuenta_id and m.origen_tipo = x.origen_tipo and m.origen_id = x.origen_id
   where k.id = p_id
$$;

create function public.erp_conciliacion_cerrar(p_id uuid, p_nota text) returns void
language plpgsql security definer set search_path = public as $$
declare
  k record;
  v_dif numeric;
begin
  if not public.erp_concilia() then raise exception 'La conciliación la cierra la contadora.'; end if;
  select * into k from public.erp_conciliaciones where id = p_id for update;
  if not found or k.estado <> 'abierta' then raise exception 'Esa conciliación ya está cerrada.'; end if;
  if k.saldo_extracto is null then raise exception 'Anote el saldo del extracto.'; end if;
  v_dif := k.saldo_extracto - public.erp__conciliado_hasta(p_id);
  if v_dif <> 0 and coalesce(length(btrim(p_nota)), 0) < 3 then raise exception 'Queda una diferencia de %: escriba la explicación.', v_dif; end if;
  update public.erp_conciliaciones set estado = 'cerrada', diferencia = v_dif, nota = nullif(btrim(p_nota), ''),
         cerrada_por = auth.uid(), cerrada_en = now()
   where id = p_id;
end $$;

create function public.erp_conciliacion_ver(p_id uuid)
returns table (id uuid, cuenta_id uuid, cuenta text, moneda text, mes date, saldo_extracto numeric, estado text, diferencia_cierre numeric,
               nota text, saldo_sistema numeric, conciliado numeric, cerrada_por text)
language sql stable security definer set search_path = public as $$
  select k.id, k.cuenta_id, c.banco || coalesce(' · ' || c.ultimos4, ''), c.moneda, k.mes, k.saldo_extracto, k.estado, k.diferencia, k.nota,
         public.erp__saldo_cuenta(k.cuenta_id, (k.mes + interval '1 month - 1 day')::date), public.erp__conciliado_hasta(k.id), u.nombre
    from public.erp_conciliaciones k join public.cuentas_bancarias c on c.id = k.cuenta_id left join public.usuarios u on u.id = k.cerrada_por
   where public.erp_acceso() and k.id = p_id
$$;

create function public.erp_conciliaciones_lista()
returns table (id uuid, cuenta text, moneda text, mes date, saldo_extracto numeric, estado text, diferencia numeric, pendientes bigint)
language sql stable security definer set search_path = public as $$
  select k.id, c.banco || coalesce(' · ' || c.ultimos4, ''), c.moneda, k.mes, k.saldo_extracto, k.estado, k.diferencia,
         (select count(*) from public.erp_conciliacion_pendientes p where p.conciliacion_id = k.id and p.resuelto_en is null)
    from public.erp_conciliaciones k join public.cuentas_bancarias c on c.id = k.cuenta_id
   where public.erp_acceso()
   order by k.mes desc, c.banco
$$;

create function public.erp_conciliacion_pendientes_lista()
returns table (id uuid, conciliacion_id uuid, cuenta_id uuid, cuenta text, moneda text, mes date, fecha date, concepto text, monto numeric, resuelto boolean)
language sql stable security definer set search_path = public as $$
  select p.id, p.conciliacion_id, k.cuenta_id, c.banco || coalesce(' · ' || c.ultimos4, ''), c.moneda, k.mes, p.fecha, p.concepto, p.monto, p.resuelto_en is not null
    from public.erp_conciliacion_pendientes p
    join public.erp_conciliaciones k on k.id = p.conciliacion_id
    join public.cuentas_bancarias c on c.id = k.cuenta_id
   where public.erp_acceso()
   order by p.resuelto_en is not null, p.fecha
$$;

-- 10. Bandeja de firmas, permisos y parámetros -----------------------------------------------------------------------
create function public.erp_pendientes_caja()
returns table (clase text, id uuid, numero bigint, tercero text, descripcion text, moneda text, monto numeric,
               registrado_por text, registrado_en timestamptz, nivel text, puedo_aprobar boolean)
language sql stable security definer set search_path = public as $$
  select * from (
    select 'saldo_inicial'::text, s.cuenta_id, null::bigint, c.banco || coalesce(' · ' || c.ultimos4, ''), format('Saldo inicial al %s', to_char(s.fecha, 'DD/MM/YYYY')),
           c.moneda, s.monto, u.nombre, s.registrado_en, 'Gerente General'::text, public.erp_puede_aprobar('soya', null, s.registrado_por)
      from public.erp_saldos_iniciales s join public.cuentas_bancarias c on c.id = s.cuenta_id left join public.usuarios u on u.id = s.registrado_por
     where s.estado = 'registrado'
    union all
    select 'cambio', x.id, x.numero, o.banco || ' → ' || d.banco,
           format('Cambio de dólares en %s', case x.lugar when 'banco' then 'el banco' else 'casa de cambio' end),
           o.moneda, x.monto_origen, u.nombre, x.registrado_en, 'Gerente General', public.erp_es_gg()
      from public.erp_traspasos x join public.cuentas_bancarias o on o.id = x.origen_id join public.cuentas_bancarias d on d.id = x.destino_id
      left join public.usuarios u on u.id = x.registrado_por
     where x.tipo = 'cambio' and x.estado = 'registrado'
    union all
    select 'rendicion', r.id, r.numero, c.banco, format('Rendición de caja chica (%s gastos)', (select count(*) from public.erp_cc_gastos g where g.rendicion_id = r.id)),
           'BOB', r.total, u.nombre, r.presentada_en, 'Jefe adm. financiero',
           r.presentada_por is distinct from auth.uid() and c.custodio_id is distinct from auth.uid()
             and (coalesce(public.erp_cargo() = 'jefe_adm_financiero', false)
                  or (public.erp_es_gg() and public.erp_cargo_de(c.custodio_id) = 'jefe_adm_financiero'))
      from public.erp_cc_rendiciones r join public.cuentas_bancarias c on c.id = r.caja_id left join public.usuarios u on u.id = r.presentada_por
     where r.estado = 'presentada'
    union all
    select 'arqueo', a.id, a.numero, c.banco, format('Ajuste por arqueo: contado %s, sistema %s', a.contado, a.saldo_sistema),
           c.moneda, a.diferencia, u.nombre, a.hecho_en, 'Gerente General', public.erp_puede_aprobar('soya', null, a.hecho_por)
      from public.erp_arqueos a join public.cuentas_bancarias c on c.id = a.caja_id left join public.usuarios u on u.id = a.hecho_por
     where a.estado = 'por_aprobar'
  ) x
   where public.erp_acceso()
$$;

create function public.erp_yo_caja() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('gg', public.erp_es_gg(), 'paga', public.erp_paga(), 'registra', public.erp_registra(),
                            'concilia', public.erp_concilia(), 'dia_pagos', public.erp__dia_pagos(), 'caja_cobros', public.erp__caja_cobros(),
                            'custodio', exists (select 1 from public.cuentas_bancarias where custodio_id = auth.uid() and fondo_fijo is not null))
$$;

-- Día fijo de pagos: lo fija el Gerente General (1 = lunes … 7 = domingo; nulo = cualquier día).
create function public.erp_dia_pagos_fijar(p_dia int) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.erp_es_gg() then raise exception 'El día de pagos lo fija el Gerente General.'; end if;
  if p_dia is not null and p_dia not between 1 and 7 then raise exception 'Día no válido.'; end if;
  update public.configuracion set valor = coalesce(to_jsonb(p_dia), 'null'::jsonb), actualizado_en = now() where clave = 'erp_dia_pagos';
end $$;

create function public.erp_usuarios_activos() returns table (id uuid, nombre text)
language sql stable security definer set search_path = public as $$
  select u.id, u.nombre from public.usuarios u where public.erp_paga() and u.activo order by u.nombre
$$;

-- 11. Seguridad: lectura con acceso al ERP; nadie escribe directo en las tablas. -----------------------------------------
do $$
declare
  t text;
begin
  foreach t in array array['erp_saldos_iniciales', 'erp_traspasos', 'erp_movimientos_banco', 'erp_propuestas_pago', 'erp_cc_rendiciones',
                           'erp_cc_gastos', 'erp_arqueos', 'erp_conciliaciones', 'erp_conciliacion_marcas', 'erp_conciliacion_pendientes'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon', t);
    execute format('revoke insert, update, delete, truncate on public.%I from authenticated', t);
    execute format('create policy %I on public.%I for select to authenticated using (public.erp_acceso())', t || '_leer', t);
  end loop;
end $$;

do $$
declare
  r record;
begin
  for r in select p.oid::regprocedure as f, p.proname from pg_proc p
            where p.pronamespace = 'public'::regnamespace and p.proname like 'erp\_%' loop
    execute format('revoke all on function %s from public, anon', r.f);
    if r.proname like 'erp\_\_%' then
      execute format('revoke all on function %s from authenticated', r.f);
    else
      execute format('grant execute on function %s to authenticated', r.f);
    end if;
  end loop;
end $$;

-- F7 · Tesorería: previsión de caja, préstamos y cuadre por cuenta y moneda.
-- La previsión sale de los mismos saldos abiertos del consolidado (fin__partidas) y de los pagos en trámite: no guarda otra deuda.
-- Un préstamo entra a la caja con su desembolso y sale con cada pago; el saldo de capital baja solo por la parte de capital.
-- Un préstamo anterior al sistema se reconoce por lo que falta devolver a una fecha de corte, sin volver a sumar dinero.
-- Un pago anticipado o una reprogramación reemplazan el plan de cuotas con aprobación de Gerencia; el plan anterior queda guardado.
-- No crea saldos, préstamos ni compromisos: todo empieza vacío. No cambia movimientos anteriores.

create table public.tes_prestamos (
  id uuid primary key default gen_random_uuid(),
  numero bigint generated always as identity,
  tercero_id uuid not null references public.terceros (id) on delete restrict,
  unidad_id uuid references public.unidades_negocio (id) on delete restrict,
  moneda text not null check (moneda in ('BOB', 'USD')),
  capital numeric(14, 2) not null check (capital > 0),
  capital_original numeric(14, 2) not null,
  tasa_anual numeric(7, 4) check (tasa_anual >= 0 and tasa_anual < 1000),
  fecha date not null,
  contrato text not null check (length(btrim(contrato)) between 1 and 80),
  inicial boolean not null default false,
  desembolsado_en date,
  corte date,
  nota text check (length(nota) <= 500),
  estado text not null default 'registrado' check (estado in ('registrado', 'aprobado', 'rechazado', 'anulado')),
  motivo text,
  registrado_por uuid default auth.uid() references public.usuarios (id) on delete set null,
  registrado_en timestamptz not null default now(),
  decidido_por uuid references public.usuarios (id) on delete set null,
  decidido_en timestamptz,
  check (capital_original >= capital and (inicial or capital_original = capital)),
  check (inicial = (corte is not null) and inicial = (desembolsado_en is not null)),
  check (not inicial or (desembolsado_en >= fecha and corte >= desembolsado_en))
);
comment on column public.tes_prestamos.capital is 'Capital que reconoce el sistema: el del contrato o, si es inicial, lo que faltaba devolver a la fecha de corte.';
comment on column public.tes_prestamos.inicial is 'El dinero entró antes de usar el ERP: el capital pendiente se reconoce sin volver a sumarlo en caja.';
create unique index tes_prestamos_contrato on public.tes_prestamos (tercero_id, lower(btrim(contrato))) where estado in ('registrado', 'aprobado');

-- Cada versión del plan de cuotas. La primera nace con el préstamo; las demás, de una reprogramación o de un pago anticipado de capital.
create table public.tes_prestamo_planes (
  id uuid primary key default gen_random_uuid(),
  prestamo_id uuid not null references public.tes_prestamos (id) on delete cascade,
  numero integer not null check (numero > 0),
  estado text not null check (estado in ('propuesto', 'aprobado', 'vigente', 'reemplazado', 'rechazado')),
  motivo text not null default '',
  anticipo_fecha date,
  anticipo_capital numeric(14, 2) not null default 0 check (anticipo_capital >= 0),
  anticipo_interes numeric(14, 2) not null default 0 check (anticipo_interes >= 0),
  anticipo_cargos numeric(14, 2) not null default 0 check (anticipo_cargos >= 0),
  registrado_por uuid default auth.uid() references public.usuarios (id) on delete set null,
  registrado_en timestamptz not null default now(),
  decidido_por uuid references public.usuarios (id) on delete set null,
  decidido_en timestamptz,
  motivo_decision text,
  vigente_desde timestamptz,
  check ((anticipo_capital > 0) = (anticipo_fecha is not null)),
  check (anticipo_capital > 0 or anticipo_interes + anticipo_cargos = 0),
  unique (prestamo_id, numero)
);
comment on column public.tes_prestamo_planes.estado is '«aprobado»: espera el pago anticipado que lo pone en vigencia.';
create unique index tes_prestamo_planes_vigente on public.tes_prestamo_planes (prestamo_id) where estado = 'vigente';
create unique index tes_prestamo_planes_en_tramite on public.tes_prestamo_planes (prestamo_id) where estado in ('propuesto', 'aprobado');

create table public.tes_prestamo_cuotas (
  id uuid primary key default gen_random_uuid(),
  prestamo_id uuid not null references public.tes_prestamos (id) on delete cascade,
  plan_id uuid not null references public.tes_prestamo_planes (id) on delete cascade,
  numero integer not null check (numero > 0),
  vence date not null,
  capital numeric(14, 2) not null default 0 check (capital >= 0),
  interes numeric(14, 2) not null default 0 check (interes >= 0),
  seguro numeric(14, 2) not null default 0 check (seguro >= 0),
  comision numeric(14, 2) not null default 0 check (comision >= 0),
  otros numeric(14, 2) not null default 0 check (otros >= 0),
  check (capital + interes + seguro + comision + otros > 0),
  unique (plan_id, numero)
);
create index tes_prestamo_cuotas_prestamo on public.tes_prestamo_cuotas (prestamo_id);

create table public.tes_prestamo_movs (
  id uuid primary key default gen_random_uuid(),
  numero bigint generated always as identity,
  prestamo_id uuid not null references public.tes_prestamos (id) on delete restrict,
  cuota_id uuid references public.tes_prestamo_cuotas (id) on delete restrict,
  plan_id uuid references public.tes_prestamo_planes (id) on delete restrict,
  tipo text not null check (tipo in ('desembolso', 'pago', 'anticipado')),
  cuenta_id uuid not null references public.cuentas_bancarias (id) on delete restrict,
  fecha date not null,
  capital numeric(14, 2) not null default 0 check (capital >= 0),
  interes numeric(14, 2) not null default 0 check (interes >= 0),
  seguro numeric(14, 2) not null default 0 check (seguro >= 0),
  comision numeric(14, 2) not null default 0 check (comision >= 0),
  otros numeric(14, 2) not null default 0 check (otros >= 0),
  monto numeric(14, 2) generated always as (capital + interes + seguro + comision + otros) stored check (monto > 0),
  referencia text not null check (length(btrim(referencia)) between 1 and 80),
  estado text not null default 'hecho' check (estado in ('hecho', 'anulado')),
  motivo text,
  registrado_por uuid default auth.uid() references public.usuarios (id) on delete set null,
  registrado_en timestamptz not null default now(),
  anulado_por uuid references public.usuarios (id) on delete set null,
  anulado_en timestamptz,
  check ((tipo = 'pago') = (cuota_id is not null)),
  check ((tipo = 'anticipado') = (plan_id is not null)),
  check (tipo <> 'desembolso' or monto = capital)
);
create index tes_prestamo_movs_prestamo on public.tes_prestamo_movs (prestamo_id);
create index tes_prestamo_movs_cuota on public.tes_prestamo_movs (cuota_id);

-- Entradas y salidas con fecha que no nacen de un documento: sueldos, impuestos, una venta esperada.
create table public.tes_compromisos (
  id uuid primary key default gen_random_uuid(),
  serie uuid not null,
  sentido text not null check (sentido in ('entrada', 'salida')),
  clase text not null check (clase in ('compromiso', 'estimacion')),
  rubro text not null default 'otros' check (rubro in ('sueldos', 'impuestos', 'servicios', 'inversion', 'ventas', 'otros')),
  concepto text not null check (length(btrim(concepto)) between 3 and 160),
  unidad_id uuid references public.unidades_negocio (id) on delete restrict,
  moneda text not null check (moneda in ('BOB', 'USD')),
  monto numeric(14, 2) not null check (monto > 0),
  fecha date not null,
  estado text not null default 'activo' check (estado in ('activo', 'cumplido', 'anulado')),
  motivo text,
  registrado_por uuid default auth.uid() references public.usuarios (id) on delete set null,
  registrado_en timestamptz not null default now(),
  cerrado_por uuid references public.usuarios (id) on delete set null,
  cerrado_en timestamptz
);
create index tes_compromisos_fecha on public.tes_compromisos (fecha) where estado = 'activo';

-- Fecha probable de lo vencido o sin fecha. No cambia el vencimiento pactado.
create table public.tes_fechas (
  id uuid primary key default gen_random_uuid(),
  origen_tipo text not null,
  origen_id uuid not null,
  fecha date not null,
  motivo text not null check (length(btrim(motivo)) between 3 and 200),
  registrado_por uuid default auth.uid() references public.usuarios (id) on delete set null,
  registrado_en timestamptz not null default now(),
  vigente boolean not null default true
);
create unique index tes_fechas_vigente on public.tes_fechas (origen_tipo, origen_id) where vigente;

create table public.tes_minimos (
  moneda text primary key check (moneda in ('BOB', 'USD')),
  monto numeric(14, 2) not null check (monto >= 0),
  fijado_por uuid default auth.uid() references public.usuarios (id) on delete set null,
  fijado_en timestamptz not null default now()
);

-- Supuestos de cada escenario. Los porcentajes y días nacen neutros (100 % y 0 días): los define Gerencia. Ninguno cambia un vencimiento.
create table public.tes_escenarios (
  clave text primary key check (clave in ('conservador', 'base', 'optimista')),
  cobros_pct numeric(5, 2) not null default 100 check (cobros_pct between 0 and 100),
  cobros_atraso integer not null default 0 check (cobros_atraso between 0 and 90),
  estimaciones text not null check (estimaciones in ('ninguna', 'salidas', 'todas')),
  vencido_pagar boolean not null default false,
  vencido_cobrar_pct numeric(5, 2) not null default 0 check (vencido_cobrar_pct between 0 and 100),
  vencido_cobrar_dias integer not null default 0 check (vencido_cobrar_dias between 0 and 90),
  ajustado_por uuid references public.usuarios (id) on delete set null,
  ajustado_en timestamptz
);
insert into public.tes_escenarios (clave, estimaciones, vencido_pagar) values ('conservador', 'salidas', true), ('base', 'ninguna', false), ('optimista', 'todas', false);

-- Foto de una previsión, para compararla después con lo que pasó. No se cambia ni se borra.
create table public.tes_versiones (
  id uuid primary key default gen_random_uuid(),
  numero bigint generated always as identity,
  unidad_id uuid references public.unidades_negocio (id) on delete restrict,
  desde date not null,
  hasta date not null,
  nota text check (length(nota) <= 200),
  datos jsonb not null,
  guardado_por uuid default auth.uid() references public.usuarios (id) on delete set null,
  guardado_en timestamptz not null default now()
);

alter table public.erp_movimientos_banco add column traspaso_id uuid references public.erp_traspasos (id) on delete restrict;
comment on column public.erp_movimientos_banco.traspaso_id is 'Comisión cobrada por ese traspaso.';

alter table public.tes_prestamos enable row level security;
alter table public.tes_prestamo_planes enable row level security;
alter table public.tes_prestamo_cuotas enable row level security;
alter table public.tes_prestamo_movs enable row level security;
alter table public.tes_compromisos enable row level security;
alter table public.tes_fechas enable row level security;
alter table public.tes_minimos enable row level security;
alter table public.tes_escenarios enable row level security;
alter table public.tes_versiones enable row level security;
revoke all on public.tes_prestamos, public.tes_prestamo_planes, public.tes_escenarios, public.tes_prestamo_cuotas, public.tes_prestamo_movs, public.tes_compromisos, public.tes_fechas, public.tes_minimos, public.tes_versiones from public, anon, authenticated;

create trigger erp_mes_tes_prestamo_movs after insert or update on public.tes_prestamo_movs for each row execute function public.erp__bloqueo_mes('fecha', 'monto', 'hecho');

create function public.tes__version_fija() returns trigger language plpgsql set search_path = public as $$
begin
  raise exception 'Una previsión guardada no se cambia ni se borra.';
end $$;
create trigger tes_versiones_fija before update or delete on public.tes_versiones for each row execute function public.tes__version_fija();

-- ===== El libro de caja y el consolidado conocen los préstamos =====
do $$
declare
  v_def text;
  v_nuevo text;
begin
  v_def := pg_get_functiondef('public.erp__movimientos()'::regprocedure);
  v_nuevo := regexp_replace(v_def, '\$function\$\s*$', $t$  union all -- F7
  select v.cuenta_id, v.fecha, 'prestamo', v.id,
         format('%s préstamo %s · %s · %s', case v.tipo when 'desembolso' then 'Desembolso' when 'pago' then 'Pago' else 'Pago anticipado' end, p.numero, t.nombre, v.referencia),
         case v.tipo when 'desembolso' then v.monto else -v.monto end, v.registrado_en
    from public.tes_prestamo_movs v join public.tes_prestamos p on p.id = v.prestamo_id join public.terceros t on t.id = p.tercero_id where v.estado = 'hecho' -- F7
$t$ || '$function$');
  if v_nuevo = v_def then raise exception 'F7: el libro de caja no tiene la forma esperada.'; end if;
  execute v_nuevo;
  v_def := pg_get_functiondef('public.fin__partidas(date, uuid)'::regprocedure);
  v_nuevo := regexp_replace(v_def, '\$function\$\s*$', $t$  union all -- F7
  -- Préstamos: el capital recibido que falta devolver. Los intereses son gasto cuando se pagan, no deuda anticipada.
  select p.unidad_id, 'prestamos', 'pasivo', p.moneda, p.tercero_id, t.nombre, 'prestamo', p.id, 'Préstamo ' || p.numero, p.contrato, coalesce(p.corte, p.fecha),
         (select min(c.vence) from public.tes_prestamo_cuotas c join public.tes_prestamo_planes n on n.id = c.plan_id and n.estado = 'vigente' where c.prestamo_id = p.id
             and c.capital > coalesce((select sum(v.capital) from public.tes_prestamo_movs v where v.cuota_id = c.id and v.estado = 'hecho' and v.fecha <= p_corte), 0)),
         p.capital,
         case when p.inicial then p.capital else 0 end
         + coalesce((select sum(case v.tipo when 'desembolso' then v.capital else -v.capital end) from public.tes_prestamo_movs v where v.prestamo_id = p.id and v.estado = 'hecho' and v.fecha <= p_corte), 0)
    from public.tes_prestamos p join public.terceros t on t.id = p.tercero_id
   where p.estado = 'aprobado' and coalesce(p.corte, p.fecha) <= p_corte and (p_tercero is null or p.tercero_id = p_tercero) -- F7
$t$ || '$function$');
  if v_nuevo = v_def then raise exception 'F7: el consolidado no tiene la forma esperada.'; end if;
  execute v_nuevo;

  -- La comisión de un traspaso se registra con él, como un gasto aparte, y se anula con él.
  v_def := pg_get_functiondef('public.erp_traspaso_registrar(jsonb)'::regprocedure);
  v_nuevo := replace(v_def, '  return v_id;', $t$  -- F7: comisión
  if coalesce(nullif(p ->> 'comision', '')::numeric, 0) < 0 then raise exception 'La comisión no puede ser negativa.'; end if;
  if coalesce(nullif(p ->> 'comision', '')::numeric, 0) > 0 then
    if o.clase <> 'banco' or o.moneda <> d.moneda then raise exception 'La comisión se registra con un traspaso que sale de un banco en la misma moneda.'; end if;
    insert into public.erp_movimientos_banco (cuenta_id, fecha, tipo, monto, concepto, traspaso_id)
    select o.id, v_fecha, 'comision', round((p ->> 'comision')::numeric, 2), 'Comisión del traspaso ' || x.numero, v_id from public.erp_traspasos x where x.id = v_id;
  end if; -- F7: fin
  return v_id;$t$);
  if v_nuevo = v_def then raise exception 'F7: el traspaso no tiene la forma esperada.'; end if;
  execute v_nuevo;
  v_def := pg_get_functiondef('public.erp_traspaso_anular(uuid, text)'::regprocedure);
  v_nuevo := replace(v_def, '  update public.erp_traspasos set estado = ''anulado''', $t$  -- F7: comisión
  if exists (select 1 from public.erp_movimientos_banco b where b.traspaso_id = p_id and b.estado = 'registrado' and public.erp__conciliado('banco', b.id)) then
    raise exception 'La comisión de ese traspaso ya está conciliada: corríjalo con un movimiento nuevo.';
  end if;
  update public.erp_movimientos_banco set estado = 'anulado', motivo = btrim(p_motivo) where traspaso_id = p_id and estado = 'registrado'; -- F7: fin
  update public.erp_traspasos set estado = 'anulado'$t$);
  if v_nuevo = v_def then raise exception 'F7: la anulación del traspaso no tiene la forma esperada.'; end if;
  execute v_nuevo;
end $$;

-- ===== Permisos =====
create function public.tes__exigir(p_unidad uuid) returns void language plpgsql stable security definer set search_path = public as $$
begin
  perform public.exigir_permiso(public.fin__registra(), 'La previsión y los préstamos los ven el Gerente General, el Jefe administrativo financiero, el auxiliar, la contadora y el administrador.');
  if p_unidad is not null and not public.fin__ve_unidad(p_unidad) then raise exception 'No tiene acceso a esa planta.'; end if;
end $$;
-- Quien tiene plantas asignadas no registra ni ve lo que no tiene planta.
create function public.tes__exigir_unidad(p_unidad uuid) returns void language plpgsql stable security definer set search_path = public as $$
begin
  perform public.tes__exigir(p_unidad);
  if p_unidad is null and public.fin__restringido() then raise exception 'Elija la planta.'; end if;
end $$;

-- ===== Préstamos =====
create function public.tes__capital(p_prestamo uuid) returns numeric language sql stable security definer set search_path = public as $$
  select case when p.inicial then p.capital else 0 end
         + coalesce((select sum(case v.tipo when 'desembolso' then v.capital else -v.capital end) from public.tes_prestamo_movs v where v.prestamo_id = p.id and v.estado = 'hecho'), 0)
    from public.tes_prestamos p where p.id = p_prestamo and p.estado = 'aprobado'
$$;

-- Lo que falta pagar de cada cuota del plan indicado (por defecto, el vigente).
create function public.tes__cuotas_pendientes() returns table (cuota_id uuid, prestamo_id uuid, plan text, numero integer, vence date, capital numeric, interes numeric, seguro numeric, comision numeric, otros numeric, total numeric)
language sql stable security definer set search_path = public as $$
  select c.id, c.prestamo_id, n.estado, c.numero, c.vence, x.k, x.i, x.s, x.m, x.o, x.k + x.i + x.s + x.m + x.o
    from public.tes_prestamo_cuotas c join public.tes_prestamo_planes n on n.id = c.plan_id and n.estado in ('vigente', 'aprobado')
    left join lateral (select sum(m.capital) k, sum(m.interes) i, sum(m.seguro) s, sum(m.comision) m, sum(m.otros) o from public.tes_prestamo_movs m where m.cuota_id = c.id and m.estado = 'hecho') v on true
    cross join lateral (select greatest(c.capital - coalesce(v.k, 0), 0) k, greatest(c.interes - coalesce(v.i, 0), 0) i, greatest(c.seguro - coalesce(v.s, 0), 0) s,
                               greatest(c.comision - coalesce(v.m, 0), 0) m, greatest(c.otros - coalesce(v.o, 0), 0) o) x
$$;

create function public.tes__guardar_cuotas(p_prestamo uuid, p_plan uuid, p_cuotas jsonb, p_capital numeric, p_desde date) returns void language plpgsql security definer set search_path = public as $$
declare
  v_n integer;
  v_suma numeric;
begin
  select count(*), coalesce(sum(round(coalesce(nullif(c ->> 'capital', '')::numeric, 0), 2)), 0) into v_n, v_suma from jsonb_array_elements(coalesce(p_cuotas, '[]')) c;
  if v_n = 0 and p_capital > 0 then raise exception 'Escriba el plan de cuotas.'; end if;
  if v_n > 360 then raise exception 'El plan admite hasta 360 cuotas.'; end if;
  if v_suma <> p_capital then raise exception 'El capital de las cuotas suma % y debe sumar %.', v_suma, p_capital; end if;
  if exists (select 1 from jsonb_array_elements(coalesce(p_cuotas, '[]')) c where nullif(c ->> 'vence', '') is null or (c ->> 'vence')::date < p_desde) then
    raise exception 'Cada cuota necesita un vencimiento, desde el %.', to_char(p_desde, 'DD/MM/YYYY');
  end if;
  insert into public.tes_prestamo_cuotas (prestamo_id, plan_id, numero, vence, capital, interes, seguro, comision, otros)
  select p_prestamo, p_plan, row_number() over (order by (c.x ->> 'vence')::date, c.n), (c.x ->> 'vence')::date, round(coalesce(nullif(c.x ->> 'capital', '')::numeric, 0), 2),
         round(coalesce(nullif(c.x ->> 'interes', '')::numeric, 0), 2), round(coalesce(nullif(c.x ->> 'seguro', '')::numeric, 0), 2),
         round(coalesce(nullif(c.x ->> 'comision', '')::numeric, 0), 2), round(coalesce(nullif(c.x ->> 'otros', '')::numeric, 0), 2)
    from jsonb_array_elements(coalesce(p_cuotas, '[]')) with ordinality c (x, n);
end $$;

create function public.tes_prestamo_registrar(p jsonb) returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_id uuid;
  v_plan uuid;
  v_unidad uuid := nullif(p ->> 'unidad_id', '')::uuid;
  v_capital numeric := round((nullif(p ->> 'capital', ''))::numeric, 2);
  v_original numeric := round((nullif(p ->> 'capital_original', ''))::numeric, 2);
  v_fecha date := nullif(p ->> 'fecha', '')::date;
  v_inicial boolean := coalesce((p ->> 'inicial')::boolean, false);
  v_desembolso date := nullif(p ->> 'desembolsado_en', '')::date;
  v_corte date := nullif(p ->> 'corte', '')::date;
begin
  perform public.tes__exigir_unidad(v_unidad);
  if not exists (select 1 from public.terceros where id = nullif(p ->> 'tercero_id', '')::uuid) then raise exception 'Elija quién presta el dinero.'; end if;
  if coalesce(v_capital, 0) <= 0 then raise exception 'Escriba el capital.'; end if;
  if v_fecha is null then raise exception 'Escriba la fecha del contrato.'; end if;
  if v_fecha > public.erp__hoy() + 366 then raise exception 'La fecha del contrato está demasiado lejos.'; end if;
  if coalesce(btrim(p ->> 'contrato'), '') = '' then raise exception 'Escriba el número de operación o de contrato.'; end if;
  if v_inicial then
    if v_original is null or v_original < v_capital then raise exception 'Escriba el capital original: no puede ser menor que el pendiente.'; end if;
    if v_desembolso is null or v_desembolso < v_fecha then raise exception 'Escriba la fecha en que se recibió el dinero, desde la del contrato.'; end if;
    if v_corte is null or v_corte < v_desembolso or v_corte > public.erp__hoy() then raise exception 'Escriba a qué fecha corresponde el capital pendiente, entre el desembolso y hoy.'; end if;
  else
    v_original := v_capital; v_desembolso := null; v_corte := null;
  end if;
  begin
    insert into public.tes_prestamos (tercero_id, unidad_id, moneda, capital, capital_original, tasa_anual, fecha, contrato, inicial, desembolsado_en, corte, nota)
    values ((p ->> 'tercero_id')::uuid, v_unidad, p ->> 'moneda', v_capital, v_original, nullif(p ->> 'tasa_anual', '')::numeric, v_fecha, btrim(p ->> 'contrato'),
            v_inicial, v_desembolso, v_corte, nullif(btrim(p ->> 'nota'), '')) returning id into v_id;
  exception when unique_violation then raise exception 'Ese contrato ya está registrado para el mismo acreedor.';
  end;
  insert into public.tes_prestamo_planes (prestamo_id, numero, estado, motivo, vigente_desde) values (v_id, 1, 'vigente', 'Plan del contrato', now()) returning id into v_plan;
  perform public.tes__guardar_cuotas(v_id, v_plan, p -> 'cuotas', v_capital, v_fecha);
  return v_id;
end $$;

create function public.tes_prestamo_decidir(p_id uuid, p_aprobar boolean, p_motivo text) returns void language plpgsql security definer set search_path = public as $$
declare v public.tes_prestamos;
begin
  select * into v from public.tes_prestamos where id = p_id for update;
  if not found or v.estado <> 'registrado' then raise exception 'Ese préstamo ya fue decidido.'; end if;
  perform public.tes__exigir(v.unidad_id);
  if not public.erp_es_gg() then raise exception 'Los préstamos los aprueba el Gerente General.'; end if;
  if v.registrado_por = auth.uid() then raise exception 'Nadie aprueba lo que registró.'; end if;
  if not p_aprobar and coalesce(length(btrim(p_motivo)), 0) < 3 then raise exception 'Escriba el motivo del rechazo.'; end if;
  if p_aprobar and v.inicial and public.erp__mes_cerrado(v.corte) then raise exception 'El mes de la fecha de corte está cerrado: registre el préstamo con un corte de un mes abierto.'; end if;
  update public.tes_prestamos set estado = case when p_aprobar then 'aprobado' else 'rechazado' end, motivo = nullif(btrim(p_motivo), ''), decidido_por = auth.uid(), decidido_en = now() where id = p_id;
end $$;

create function public.tes_prestamo_anular(p_id uuid, p_motivo text) returns void language plpgsql security definer set search_path = public as $$
declare v public.tes_prestamos;
begin
  select * into v from public.tes_prestamos where id = p_id for update;
  if not found or v.estado not in ('registrado', 'aprobado') then raise exception 'Ese préstamo ya está cerrado.'; end if;
  perform public.tes__exigir(v.unidad_id);
  if v.estado = 'aprobado' and not public.erp_es_gg() then raise exception 'Un préstamo aprobado solo lo anula el Gerente General.'; end if;
  if coalesce(length(btrim(p_motivo)), 0) < 3 then raise exception 'Escriba el motivo de la anulación.'; end if;
  if exists (select 1 from public.tes_prestamo_movs where prestamo_id = p_id and estado = 'hecho') then raise exception 'Ese préstamo ya tiene dinero recibido o pagado: anule antes esos movimientos.'; end if;
  if v.inicial and v.estado = 'aprobado' and public.erp__mes_cerrado(v.corte) then raise exception 'El mes de ese préstamo está cerrado.'; end if;
  update public.tes_prestamos set estado = 'anulado', motivo = btrim(p_motivo), decidido_por = auth.uid(), decidido_en = now() where id = p_id;
end $$;

create function public.tes__cuenta(p_cuenta uuid, p_moneda text, p_fecha date) returns void language plpgsql stable security definer set search_path = public as $$
declare c public.cuentas_bancarias;
begin
  if not public.erp_paga() then raise exception 'El dinero lo mueve el Jefe administrativo financiero o el Gerente General.'; end if;
  select * into c from public.cuentas_bancarias where id = p_cuenta and activa;
  if c.id is null then raise exception 'Elija la cuenta.'; end if;
  if c.fondo_fijo is not null then raise exception 'La caja chica no recibe ni paga préstamos.'; end if;
  if c.moneda <> p_moneda then raise exception 'La cuenta y el préstamo están en monedas distintas.'; end if;
  if not public.fin__ve_unidad(c.unidad_id) then raise exception 'No tiene acceso a esa cuenta.'; end if;
  if p_fecha is null or p_fecha > public.erp__hoy() then raise exception 'La fecha no puede ser posterior a hoy.'; end if;
end $$;

create function public.tes_prestamo_desembolsar(p_id uuid, p_cuenta uuid, p_fecha date, p_monto numeric, p_referencia text) returns uuid language plpgsql security definer set search_path = public as $$
declare
  v public.tes_prestamos;
  v_recibido numeric;
  v_id uuid;
begin
  select * into v from public.tes_prestamos where id = p_id for update;
  if not found or v.estado <> 'aprobado' then raise exception 'El préstamo todavía no está aprobado.'; end if;
  perform public.tes__exigir(v.unidad_id);
  perform public.tes__cuenta(p_cuenta, v.moneda, p_fecha);
  if v.inicial then raise exception 'El dinero de ese préstamo entró antes de usar el sistema: no se vuelve a sumar.'; end if;
  if p_fecha < v.fecha then raise exception 'El desembolso no puede ser anterior al contrato.'; end if;
  if coalesce(p_monto, 0) <= 0 then raise exception 'Escriba el monto.'; end if;
  if coalesce(btrim(p_referencia), '') = '' then raise exception 'Escriba la referencia del comprobante.'; end if;
  select coalesce(sum(capital), 0) into v_recibido from public.tes_prestamo_movs where prestamo_id = p_id and tipo = 'desembolso' and estado = 'hecho';
  if v_recibido + round(p_monto, 2) > v.capital then raise exception 'Con ese monto lo recibido (%) supera el préstamo (%).', v_recibido + round(p_monto, 2), v.capital; end if;
  insert into public.tes_prestamo_movs (prestamo_id, tipo, cuenta_id, fecha, capital, referencia) values (p_id, 'desembolso', p_cuenta, p_fecha, round(p_monto, 2), btrim(p_referencia)) returning id into v_id;
  return v_id;
end $$;

-- El plan aprobado por Gerencia autoriza sus cuotas. Un interés o cargo mayor que el del plan (mora) lo registra el Gerente General.
create function public.tes_prestamo_pagar(p_cuota uuid, p_cuenta uuid, p_fecha date, p_montos jsonb, p_referencia text) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v public.tes_prestamos;
  q record;
  k numeric := round(coalesce(nullif(p_montos ->> 'capital', '')::numeric, 0), 2);
  i numeric := round(coalesce(nullif(p_montos ->> 'interes', '')::numeric, 0), 2);
  s numeric := round(coalesce(nullif(p_montos ->> 'seguro', '')::numeric, 0), 2);
  c numeric := round(coalesce(nullif(p_montos ->> 'comision', '')::numeric, 0), 2);
  o numeric := round(coalesce(nullif(p_montos ->> 'otros', '')::numeric, 0), 2);
  v_id uuid;
begin
  select p.* into v from public.tes_prestamos p where p.id = (select prestamo_id from public.tes_prestamo_cuotas where id = p_cuota) for update;
  if not found or v.estado <> 'aprobado' then raise exception 'El préstamo todavía no está aprobado.'; end if;
  perform public.tes__exigir(v.unidad_id);
  perform public.tes__cuenta(p_cuenta, v.moneda, p_fecha);
  if least(k, i, s, c, o) < 0 or k + i + s + c + o = 0 then raise exception 'Escriba lo pagado de capital, interés, seguro, comisión u otros cargos.'; end if;
  if coalesce(btrim(p_referencia), '') = '' then raise exception 'Escriba la referencia del comprobante.'; end if;
  if p_fecha < v.fecha then raise exception 'El pago no puede ser anterior al contrato.'; end if;
  if p_fecha <= v.corte then raise exception 'Los pagos hasta el % ya están descontados del capital pendiente de este préstamo.', to_char(v.corte, 'DD/MM/YYYY'); end if;
  select * into q from public.tes__cuotas_pendientes() where cuota_id = p_cuota and plan = 'vigente';
  if not found then raise exception 'Esa cuota es de un plan que ya no está vigente. Vuelva a abrir el préstamo.'; end if;
  if q.total = 0 then raise exception 'La cuota % ya está pagada.', q.numero; end if;
  if k > q.capital then raise exception 'La cuota % tiene % de capital pendiente. Si otra persona la acaba de pagar, vuelva a abrirla; si paga capital por adelantado, use «Cambiar el plan».', q.numero, q.capital; end if;
  if k > public.tes__capital(v.id) then raise exception 'El capital pagado supera lo que se recibió del préstamo.'; end if;
  if (i > q.interes or s > q.seguro or c > q.comision or o > q.otros) and not public.erp_es_gg() then raise exception 'El interés o los cargos superan lo pendiente de la cuota %: los registra el Gerente General.', q.numero; end if;
  -- Si espera un pago anticipado, el plan aprobado ya cuenta con el capital de hoy.
  if k > 0 and exists (select 1 from public.tes_prestamo_planes where prestamo_id = v.id and estado in ('propuesto', 'aprobado')) then
    raise exception 'Este préstamo tiene un cambio de plan en trámite: pague el anticipo o retire el cambio antes de pagar capital.';
  end if;
  insert into public.tes_prestamo_movs (prestamo_id, cuota_id, tipo, cuenta_id, fecha, capital, interes, seguro, comision, otros, referencia)
  values (v.id, p_cuota, 'pago', p_cuenta, p_fecha, k, i, s, c, o, btrim(p_referencia)) returning id into v_id;
  return v_id;
end $$;

-- ===== Cambio de plan: reprogramación o pago anticipado de capital =====
-- El plan nuevo viene del banco: aquí no se calcula interés. Su capital debe sumar lo que falta programar menos el anticipo.
create function public.tes__por_programar(p_prestamo uuid) returns numeric language sql stable security definer set search_path = public as $$
  select coalesce(sum(capital), 0) from public.tes__cuotas_pendientes() where prestamo_id = p_prestamo and plan = 'vigente'
$$;

create function public.tes__plan_poner(p_plan uuid) returns void language plpgsql security definer set search_path = public as $$
declare v_prestamo uuid := (select prestamo_id from public.tes_prestamo_planes where id = p_plan);
begin
  update public.tes_prestamo_planes set estado = 'reemplazado' where prestamo_id = v_prestamo and estado = 'vigente';
  update public.tes_prestamo_planes set estado = 'vigente', vigente_desde = now() where id = p_plan;
end $$;

create function public.tes_plan_proponer(p jsonb) returns uuid language plpgsql security definer set search_path = public as $$
declare
  v public.tes_prestamos;
  v_plan uuid;
  v_anticipo numeric := round(coalesce(nullif(p ->> 'anticipo_capital', '')::numeric, 0), 2);
  v_fecha date := nullif(p ->> 'anticipo_fecha', '')::date;
  v_falta numeric;
begin
  select * into v from public.tes_prestamos where id = nullif(p ->> 'prestamo_id', '')::uuid for update;
  if not found or v.estado <> 'aprobado' then raise exception 'El préstamo todavía no está aprobado.'; end if;
  perform public.tes__exigir_unidad(v.unidad_id);
  if exists (select 1 from public.tes_prestamo_planes where prestamo_id = v.id and estado in ('propuesto', 'aprobado')) then raise exception 'Ya hay un cambio de plan en trámite.'; end if;
  if coalesce(length(btrim(p ->> 'motivo')), 0) < 3 then raise exception 'Escriba el motivo del cambio y el documento del banco que lo respalda.'; end if;
  v_falta := public.tes__por_programar(v.id);
  if v_falta = 0 then raise exception 'El capital de este préstamo ya está pagado.'; end if;
  if v_anticipo < 0 then raise exception 'El pago anticipado no puede ser negativo.'; end if;
  if v_anticipo > 0 then
    if v_anticipo > public.tes__capital(v.id) then raise exception 'El pago anticipado supera el capital por devolver.'; end if;
    if v_fecha is null or v_fecha < public.erp__hoy() then raise exception 'Escriba cuándo se pagará el anticipo, desde hoy.'; end if;
  else v_fecha := null;
  end if;
  insert into public.tes_prestamo_planes (prestamo_id, numero, estado, motivo, anticipo_fecha, anticipo_capital, anticipo_interes, anticipo_cargos)
  select v.id, max(numero) + 1, 'propuesto', left(btrim(p ->> 'motivo'), 300), v_fecha, v_anticipo, round(coalesce(nullif(p ->> 'anticipo_interes', '')::numeric, 0), 2), round(coalesce(nullif(p ->> 'anticipo_cargos', '')::numeric, 0), 2)
    from public.tes_prestamo_planes where prestamo_id = v.id returning id into v_plan;
  perform public.tes__guardar_cuotas(v.id, v_plan, p -> 'cuotas', v_falta - v_anticipo, public.erp__hoy());
  return v_plan;
end $$;

create function public.tes_plan_decidir(p_plan uuid, p_aprobar boolean, p_motivo text) returns void language plpgsql security definer set search_path = public as $$
declare
  v public.tes_prestamos;
  n public.tes_prestamo_planes;
begin
  select p.* into v from public.tes_prestamos p where p.id = (select prestamo_id from public.tes_prestamo_planes where id = p_plan) for update;
  if not found then raise exception 'Ese cambio de plan no existe.'; end if;
  perform public.tes__exigir(v.unidad_id);
  select * into n from public.tes_prestamo_planes where id = p_plan;
  if n.estado <> 'propuesto' then raise exception 'Ese cambio de plan ya fue decidido.'; end if;
  if not public.erp_es_gg() then raise exception 'Los cambios de plan los aprueba el Gerente General.'; end if;
  if n.registrado_por = auth.uid() then raise exception 'Nadie aprueba lo que registró.'; end if;
  if not p_aprobar and coalesce(length(btrim(p_motivo)), 0) < 3 then raise exception 'Escriba el motivo del rechazo.'; end if;
  if p_aprobar and (select coalesce(sum(capital), 0) from public.tes_prestamo_cuotas where plan_id = p_plan) + n.anticipo_capital <> public.tes__por_programar(v.id) then
    raise exception 'El capital pendiente cambió desde que se propuso este plan: rechácelo y registre uno nuevo.';
  end if;
  update public.tes_prestamo_planes set estado = case when p_aprobar then 'aprobado' else 'rechazado' end, decidido_por = auth.uid(), decidido_en = now(), motivo_decision = nullif(btrim(p_motivo), '') where id = p_plan;
  if p_aprobar and n.anticipo_capital = 0 then perform public.tes__plan_poner(p_plan); end if;
end $$;

-- Retirar un cambio que todavía no rige: quien lo propuso, mientras espera; el Gerente General, también si ya lo aprobó.
create function public.tes_plan_retirar(p_plan uuid, p_motivo text) returns void language plpgsql security definer set search_path = public as $$
declare
  v public.tes_prestamos;
  n public.tes_prestamo_planes;
begin
  select p.* into v from public.tes_prestamos p where p.id = (select prestamo_id from public.tes_prestamo_planes where id = p_plan) for update;
  if not found then raise exception 'Ese cambio de plan no existe.'; end if;
  perform public.tes__exigir(v.unidad_id);
  select * into n from public.tes_prestamo_planes where id = p_plan;
  if n.estado not in ('propuesto', 'aprobado') then raise exception 'Ese cambio de plan ya no está en trámite.'; end if;
  if not public.erp_es_gg() and (n.estado = 'aprobado' or n.registrado_por is distinct from auth.uid()) then raise exception 'Lo retira quien lo propuso o el Gerente General.'; end if;
  if coalesce(length(btrim(p_motivo)), 0) < 3 then raise exception 'Escriba el motivo.'; end if;
  update public.tes_prestamo_planes set estado = 'rechazado', decidido_por = auth.uid(), decidido_en = now(), motivo_decision = btrim(p_motivo) where id = p_plan;
end $$;

-- El pago anticipado aprobado baja el capital y pone en vigencia el plan nuevo, en un solo paso.
create function public.tes_plan_pagar(p_plan uuid, p_cuenta uuid, p_fecha date, p_referencia text) returns uuid language plpgsql security definer set search_path = public as $$
declare
  v public.tes_prestamos;
  n public.tes_prestamo_planes;
  v_id uuid;
begin
  select p.* into v from public.tes_prestamos p where p.id = (select prestamo_id from public.tes_prestamo_planes where id = p_plan) for update;
  if not found then raise exception 'Ese cambio de plan no existe.'; end if;
  perform public.tes__exigir(v.unidad_id);
  select * into n from public.tes_prestamo_planes where id = p_plan;
  if n.estado <> 'aprobado' then raise exception 'El pago anticipado ya se hizo o todavía no está aprobado.'; end if;
  perform public.tes__cuenta(p_cuenta, v.moneda, p_fecha);
  if p_fecha < v.fecha or p_fecha <= v.corte then raise exception 'El pago no puede ser anterior al contrato ni a la fecha de corte.'; end if;
  if coalesce(btrim(p_referencia), '') = '' then raise exception 'Escriba la referencia del comprobante.'; end if;
  if n.anticipo_capital > public.tes__capital(v.id) then raise exception 'El pago anticipado supera el capital por devolver.'; end if;
  insert into public.tes_prestamo_movs (prestamo_id, plan_id, tipo, cuenta_id, fecha, capital, interes, otros, referencia)
  values (v.id, p_plan, 'anticipado', p_cuenta, p_fecha, n.anticipo_capital, n.anticipo_interes, n.anticipo_cargos, btrim(p_referencia)) returning id into v_id;
  perform public.tes__plan_poner(p_plan);
  return v_id;
end $$;

create function public.tes_prestamo_mov_anular(p_id uuid, p_motivo text) returns void language plpgsql security definer set search_path = public as $$
declare
  v public.tes_prestamos;
  m public.tes_prestamo_movs;
begin
  select p.* into v from public.tes_prestamos p where p.id = (select prestamo_id from public.tes_prestamo_movs where id = p_id) for update;
  if not found then raise exception 'Ese movimiento no existe.'; end if;
  perform public.tes__exigir(v.unidad_id);
  if not public.erp_paga() then raise exception 'El dinero lo mueve el Jefe administrativo financiero o el Gerente General.'; end if;
  select * into m from public.tes_prestamo_movs where id = p_id;
  if m.estado = 'anulado' then raise exception 'Ese movimiento ya está anulado.'; end if;
  if coalesce(length(btrim(p_motivo)), 0) < 3 then raise exception 'Escriba el motivo de la anulación.'; end if;
  if public.erp__conciliado('prestamo', p_id) then raise exception 'Ese movimiento ya está conciliado: corríjalo con un movimiento nuevo.'; end if;
  if m.tipo = 'desembolso' and public.tes__capital(v.id) < m.capital then raise exception 'Ya se devolvió parte de ese dinero: anule antes los pagos.'; end if;
  if m.tipo = 'pago' and m.capital > 0 and exists (select 1 from public.tes_prestamo_planes n where n.prestamo_id = v.id
       and (n.estado in ('propuesto', 'aprobado') or (n.estado = 'vigente' and n.id <> (select c.plan_id from public.tes_prestamo_cuotas c where c.id = m.cuota_id)))) then
    raise exception 'El plan de cuotas cambió, o está por cambiar, contando con ese pago: retire antes el cambio de plan o corríjalo con un movimiento nuevo.';
  end if;
  if m.tipo = 'anticipado' then
    if not exists (select 1 from public.tes_prestamo_planes where id = m.plan_id and estado = 'vigente')
       or exists (select 1 from public.tes_prestamo_planes where prestamo_id = v.id and estado in ('propuesto', 'aprobado'))
       or exists (select 1 from public.tes_prestamo_movs x join public.tes_prestamo_cuotas c on c.id = x.cuota_id where c.plan_id = m.plan_id and x.estado = 'hecho') then
      raise exception 'El plan que nació de ese pago ya tiene movimientos o cambios: corríjalo con un movimiento nuevo.';
    end if;
    -- Vuelve el plan anterior; el nuevo queda aprobado, a la espera de su pago.
    update public.tes_prestamo_planes set estado = 'aprobado', vigente_desde = null where id = m.plan_id;
    update public.tes_prestamo_planes set estado = 'vigente' where id = (select id from public.tes_prestamo_planes where prestamo_id = v.id and estado = 'reemplazado' order by vigente_desde desc, numero desc limit 1);
  end if;
  update public.tes_prestamo_movs set estado = 'anulado', motivo = btrim(p_motivo), anulado_por = auth.uid(), anulado_en = now() where id = p_id;
end $$;

create function public.tes_prestamos_lista() returns table (id uuid, numero bigint, acreedor text, unidad text, contrato text, moneda text, capital numeric, capital_original numeric, tasa_anual numeric, fecha date, inicial boolean, desembolsado_en date, corte date, estado text, motivo text,
  recibido numeric, saldo numeric, proximo_vence date, proximo_monto numeric, vencido numeric, registrado_por text, puedo_decidir boolean)
language plpgsql stable security definer set search_path = public as $$
begin
  perform public.tes__exigir(null);
  return query
    select p.id, p.numero, t.nombre, u.nombre, p.contrato, p.moneda, p.capital, p.capital_original, p.tasa_anual, p.fecha, p.inicial,
           case when p.inicial then p.desembolsado_en else (select min(v.fecha) from public.tes_prestamo_movs v where v.prestamo_id = p.id and v.tipo = 'desembolso' and v.estado = 'hecho') end, p.corte, p.estado, p.motivo,
           case when p.inicial then p.capital else coalesce((select sum(v.capital) from public.tes_prestamo_movs v where v.prestamo_id = p.id and v.tipo = 'desembolso' and v.estado = 'hecho'), 0) end,
           coalesce(public.tes__capital(p.id), 0), q.vence, q.monto,
           coalesce((select sum(c.total) from public.tes__cuotas_pendientes() c where c.prestamo_id = p.id and c.plan = 'vigente' and c.vence < public.erp__hoy() and p.estado = 'aprobado'), 0),
           r.nombre, p.estado = 'registrado' and public.erp_es_gg() and p.registrado_por is distinct from auth.uid()
      from public.tes_prestamos p join public.terceros t on t.id = p.tercero_id left join public.unidades_negocio u on u.id = p.unidad_id left join public.usuarios r on r.id = p.registrado_por
      left join lateral (select c.vence, c.total monto from public.tes__cuotas_pendientes() c
                          where c.prestamo_id = p.id and c.plan = 'vigente' and p.estado = 'aprobado' and c.total > 0 order by c.vence, c.numero limit 1) q on true
     where public.fin__ve_unidad(p.unidad_id)
     order by case p.estado when 'registrado' then 0 when 'aprobado' then 1 else 2 end, p.numero desc;
end $$;

create function public.tes_prestamo_ver(p_id uuid) returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  perform public.tes__exigir(null);
  if not exists (select 1 from public.tes_prestamos where id = p_id and public.fin__ve_unidad(unidad_id)) then return null; end if;
  return jsonb_build_object(
    'prestamo', (select to_jsonb(l) from public.tes_prestamos_lista() l where l.id = p_id),
    'nota', (select nota from public.tes_prestamos where id = p_id),
    'paga', public.erp_paga(), 'gg', public.erp_es_gg(),
    'cuotas', coalesce((select jsonb_agg(jsonb_build_object('id', c.id, 'numero', c.numero, 'vence', c.vence, 'capital', c.capital, 'interes', c.interes, 'seguro', c.seguro, 'comision', c.comision, 'otros', c.otros,
                      'falta', jsonb_build_object('capital', q.capital, 'interes', q.interes, 'seguro', q.seguro, 'comision', q.comision, 'otros', q.otros), 'falta_total', q.total) order by c.numero)
                 from public.tes_prestamo_cuotas c join public.tes__cuotas_pendientes() q on q.cuota_id = c.id and q.plan = 'vigente' where c.prestamo_id = p_id), '[]'),
    'por_programar', public.tes__por_programar(p_id),
    'planes', (select jsonb_agg(jsonb_build_object('id', n.id, 'numero', n.numero, 'estado', n.estado, 'motivo', n.motivo, 'anticipo_fecha', n.anticipo_fecha, 'anticipo_capital', n.anticipo_capital, 'anticipo_interes', n.anticipo_interes,
                      'anticipo_cargos', n.anticipo_cargos, 'por', u.nombre, 'registrado_en', n.registrado_en, 'motivo_decision', n.motivo_decision, 'mio', n.registrado_por is not distinct from auth.uid(),
                      'cuotas', (select coalesce(jsonb_agg(jsonb_build_object('numero', c.numero, 'vence', c.vence, 'capital', c.capital, 'interes', c.interes, 'seguro', c.seguro, 'comision', c.comision, 'otros', c.otros) order by c.numero), '[]') from public.tes_prestamo_cuotas c where c.plan_id = n.id)) order by n.numero desc)
                 from public.tes_prestamo_planes n left join public.usuarios u on u.id = n.registrado_por where n.prestamo_id = p_id),
    'movimientos', coalesce((select jsonb_agg(jsonb_build_object('id', v.id, 'numero', v.numero, 'tipo', v.tipo, 'cuota', c.numero, 'cuenta', b.banco || coalesce(' · ' || b.ultimos4, ''), 'fecha', v.fecha,
                      'capital', v.capital, 'interes', v.interes, 'seguro', v.seguro, 'comision', v.comision, 'otros', v.otros, 'monto', v.monto, 'referencia', v.referencia, 'estado', v.estado, 'motivo', v.motivo, 'por', u.nombre,
                      'conciliado', public.erp__conciliado('prestamo', v.id)) order by v.fecha, v.numero)
                 from public.tes_prestamo_movs v join public.cuentas_bancarias b on b.id = v.cuenta_id left join public.tes_prestamo_cuotas c on c.id = v.cuota_id left join public.usuarios u on u.id = v.registrado_por
                where v.prestamo_id = p_id), '[]'));
end $$;

-- ===== Previsión =====
-- Cada fila tiene importe y, si se puede ubicar en el calendario, fecha. Lo vencido o sin fecha queda con fecha nula hasta que alguien indique una probable.
create function public.tes__flujo(p_unidad uuid) returns table (fecha date, vence date, sentido text, moneda text, monto numeric, concepto text, titular text, clase text, origen_tipo text, origen_id uuid, probable boolean, rubro text, capital numeric)
language sql stable security definer set search_path = public as $$
  with hoy as (select public.erp__hoy() d, public.erp__dia_pagos() pagos),
  par as (
    select x.* from public.fin__partidas((select d from hoy)) x
     where x.rubro in ('por_cobrar', 'cheques', 'por_pagar', 'productores') and public.fin__ve_unidad(x.unidad_id) and (p_unidad is null or x.unidad_id = p_unidad)
  ),
  tram as (
    -- Pagos aprobados o ya puestos en una propuesta: salen en su fecha. Es la programación vigente de esa parte de la deuda.
    select g.id, g.numero, g.tipo, g.tercero_id, g.beneficiario_id, g.moneda, g.monto, g.origen_tipo, g.origen_id, g.estado,
           greatest(h.d, case when g.propuesta_id is not null then (select pp.fecha_pago from public.erp_propuestas_pago pp where pp.id = g.propuesta_id) when g.urgente then h.d
                              when h.pagos is null then h.d else h.d + ((h.pagos - extract(isodow from h.d)::int + 7) % 7) end) dia
      from public.erp_pagos g cross join hoy h
     where (g.estado = 'aprobado' or (g.estado = 'registrado' and g.propuesta_id is not null))
       and public.fin__ve_unidad(public.fin__unidad('pago', g.id)) and (p_unidad is null or public.fin__unidad('pago', g.id) = p_unidad)
  ),
  base as (
    select x.origen_tipo, x.origen_id, x.titular_id, x.titular, x.moneda, x.documento, x.vence, case when x.rubro = 'por_cobrar' then 'entrada' else 'salida' end sentido, case x.rubro when 'por_cobrar' then 'clientes' when 'por_pagar' then 'proveedores' else 'productores' end rubro,
           x.saldo - coalesce((select sum(g.monto) from tram g where x.rubro = 'por_pagar' and g.origen_tipo = x.origen_tipo and g.origen_id = x.origen_id), 0) saldo
      from par x where x.rubro in ('por_cobrar', 'por_pagar', 'productores') and x.saldo > 0
  ),
  -- Lo que baja la deuda del tercero sin decir qué documento se descuenta de lo más antiguo: cheques en cartera, pagos generales en trámite o ya hechos.
  descuento as (
    select titular_id, moneda, sentido, sum(monto) monto from (
      select titular_id, moneda, 'entrada' sentido, saldo monto from par where rubro = 'cheques'
      union all select titular_id, moneda, 'salida', -saldo from par where rubro = 'por_pagar' and saldo < 0
      union all select tercero_id, moneda, 'salida', monto from tram where origen_id is null and tipo = 'pago') y group by 1, 2, 3
  ),
  neto as (
    select b.*, b.saldo - greatest(0, least(b.saldo, coalesce(d.monto, 0) - coalesce(sum(b.saldo) over (partition by b.titular_id, b.moneda, b.sentido order by b.vence nulls last, b.documento, b.origen_id
                                                     rows between unbounded preceding and 1 preceding), 0))) queda
      from base b left join descuento d on d.titular_id = b.titular_id and d.moneda = b.moneda and d.sentido = b.sentido where b.saldo > 0
  ),
  todo as (
    select n.vence, n.sentido, n.moneda, n.queda monto, n.documento concepto, n.titular, 'saldo' clase, n.origen_tipo, n.origen_id, n.rubro, null::numeric capital from neto n where n.queda > 0
    union all
    select coalesce(x.vence, x.fecha), 'entrada', x.moneda, x.saldo, 'Cheque ' || coalesce(x.alias, x.documento), x.titular, 'cheque', x.origen_tipo, x.origen_id, 'clientes', null from par x where x.rubro = 'cheques' and x.saldo > 0
    union all
    select g.dia, 'salida', g.moneda, g.monto, format('%s %s%s', case g.tipo when 'anticipo' then 'Anticipo' else 'Pago' end, g.numero, case g.estado when 'registrado' then ' (sin firma)' else '' end), t.nombre, 'pago', 'pago', g.id, 'proveedores', null
      from tram g join public.terceros t on t.id = g.tercero_id
    union all
    -- Con un pago anticipado aprobado, la previsión ya usa el plan nuevo y el anticipo en su fecha.
    select c.vence, 'salida', p.moneda, c.total, format('Préstamo %s, cuota %s', p.numero, c.numero), t.nombre, 'prestamo', 'cuota_prestamo', c.cuota_id, 'prestamos', c.capital
      from public.tes__cuotas_pendientes() c join public.tes_prestamos p on p.id = c.prestamo_id join public.terceros t on t.id = p.tercero_id
     where p.estado = 'aprobado' and c.total > 0 and public.fin__ve_unidad(p.unidad_id) and (p_unidad is null or p.unidad_id = p_unidad)
       and c.plan = case when exists (select 1 from public.tes_prestamo_planes n where n.prestamo_id = p.id and n.estado = 'aprobado') then 'aprobado' else 'vigente' end
    union all
    select greatest(n.anticipo_fecha, (select d from hoy)), 'salida', p.moneda, n.anticipo_capital + n.anticipo_interes + n.anticipo_cargos, format('Préstamo %s, pago anticipado', p.numero), t.nombre, 'prestamo', 'plan_prestamo', n.id, 'prestamos', n.anticipo_capital
      from public.tes_prestamo_planes n join public.tes_prestamos p on p.id = n.prestamo_id and p.estado = 'aprobado' join public.terceros t on t.id = p.tercero_id
     where n.estado = 'aprobado' and public.fin__ve_unidad(p.unidad_id) and (p_unidad is null or p.unidad_id = p_unidad)
    union all
    select p.fecha, 'entrada', p.moneda, p.capital - coalesce(r.v, 0), format('Desembolso del préstamo %s', p.numero), t.nombre, 'estimacion', 'prestamo', p.id, 'desembolsos', null
      from public.tes_prestamos p join public.terceros t on t.id = p.tercero_id
      left join lateral (select sum(v.capital) v from public.tes_prestamo_movs v where v.prestamo_id = p.id and v.tipo = 'desembolso' and v.estado = 'hecho') r on true
     where p.estado = 'aprobado' and not p.inicial and p.capital > coalesce(r.v, 0) and public.fin__ve_unidad(p.unidad_id) and (p_unidad is null or p.unidad_id = p_unidad)
    union all
    select k.fecha, k.sentido, k.moneda, k.monto, k.concepto, null, k.clase, 'compromiso', k.id, k.rubro, null
      from public.tes_compromisos k where k.estado = 'activo' and public.fin__ve_unidad(k.unidad_id) and (p_unidad is null or k.unidad_id = p_unidad)
  )
  select case when f.fecha >= h.d then f.fecha when t.vence >= h.d then t.vence end, t.vence, t.sentido, t.moneda, round(t.monto, 2), t.concepto, t.titular, t.clase, t.origen_tipo, t.origen_id, coalesce(f.fecha >= h.d, false), t.rubro, t.capital
    from todo t cross join hoy h left join public.tes_fechas f on f.vigente and f.origen_tipo = t.origen_tipo and f.origen_id = t.origen_id and t.clase <> 'pago' and t.origen_tipo <> 'plan_prestamo'
$$;

-- Cuentas que cuentan como disponibles: todas menos la caja chica, que ya está destinada.
create function public.tes__disponibles(p_unidad uuid) returns table (cuenta_id uuid, moneda text) language sql stable security definer set search_path = public as $$
  select c.id, c.moneda from public.cuentas_bancarias c where c.fondo_fijo is null and public.fin__ve_unidad(c.unidad_id) and (p_unidad is null or c.unidad_id = p_unidad)
$$;

create function public.tes_prevision(p_unidad uuid default null, p_dias integer default 91) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_hoy date := public.erp__hoy();
  v_dias integer := case when p_dias in (7, 30) then p_dias else 91 end;
begin
  perform public.tes__exigir(p_unidad);
  return (
    with m as (select * from public.erp__movimientos()), f as materialized (select * from public.tes__flujo(p_unidad))
    select jsonb_build_object('hoy', v_hoy, 'dias', v_dias, 'hasta', v_hoy + v_dias - 1, 'tc', (select jsonb_build_object('valor', t.bs_por_usd, 'fecha', t.fecha) from public.tipos_cambio t where t.fecha <= v_hoy order by t.fecha desc limit 1),
      'paga', public.erp_paga(), 'gg', public.erp_es_gg(), 'escenarios', (select jsonb_object_agg(e.clave, to_jsonb(e) - 'ajustado_por' - 'clave') from public.tes_escenarios e),
      'inicial', (select jsonb_object_agg(x.moneda, coalesce((select sum(m.monto) from m join public.tes__disponibles(p_unidad) d on d.cuenta_id = m.cuenta_id where d.moneda = x.moneda and m.fecha <= v_hoy), 0)) from unnest(array['BOB', 'USD']) x (moneda)),
      'caja_chica', coalesce((select sum(m.monto) from m join public.cuentas_bancarias c on c.id = m.cuenta_id where c.fondo_fijo is not null and public.fin__ve_unidad(c.unidad_id) and (p_unidad is null or c.unidad_id = p_unidad)), 0),
      'sin_apertura', (select count(*) from public.tes__disponibles(p_unidad) d join public.cuentas_bancarias c on c.id = d.cuenta_id and c.activa where not exists (select 1 from public.erp_saldos_iniciales s where s.cuenta_id = c.id and s.estado = 'aprobado')),
      'minimos', coalesce((select jsonb_object_agg(moneda, monto) from public.tes_minimos), '{}'),
      'flujo', coalesce((select jsonb_agg(to_jsonb(f) order by f.fecha, f.sentido desc, f.concepto) from f where f.fecha between v_hoy and v_hoy + v_dias - 1), '[]'),
      'despues', coalesce((select jsonb_agg(to_jsonb(y)) from (select f.moneda, f.sentido, sum(f.monto) monto from f where f.fecha > v_hoy + v_dias - 1 group by 1, 2) y), '[]'),
      'fuera', coalesce((select jsonb_agg(to_jsonb(f) order by f.vence nulls last, f.concepto) from f where f.fecha is null), '[]')));
end $$;

create function public.tes_fecha_fijar(p_tipo text, p_id uuid, p_fecha date, p_motivo text) returns void language plpgsql security definer set search_path = public as $$
begin
  perform public.tes__exigir(null);
  if not exists (select 1 from public.tes__flujo(null) f where f.origen_tipo = p_tipo and f.origen_id = p_id and f.clase <> 'pago' and f.origen_tipo <> 'plan_prestamo') then raise exception 'Ese documento ya no está pendiente.'; end if;
  if p_fecha is not null and p_fecha < public.erp__hoy() then raise exception 'La fecha probable no puede ser anterior a hoy.'; end if;
  if p_fecha is not null and coalesce(length(btrim(p_motivo)), 0) < 3 then raise exception 'Escriba en qué se basa la fecha.'; end if;
  update public.tes_fechas set vigente = false where vigente and origen_tipo = p_tipo and origen_id = p_id;
  if p_fecha is not null then insert into public.tes_fechas (origen_tipo, origen_id, fecha, motivo) values (p_tipo, p_id, p_fecha, btrim(p_motivo)); end if;
end $$;

create function public.tes_minimo_fijar(p_moneda text, p_monto numeric) returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.erp_paga() then raise exception 'El saldo mínimo lo fija el Jefe administrativo financiero o el Gerente General.'; end if;
  if p_monto is null then delete from public.tes_minimos where moneda = p_moneda; return; end if;
  if p_monto < 0 then raise exception 'El saldo mínimo no puede ser negativo.'; end if;
  insert into public.tes_minimos (moneda, monto) values (p_moneda, round(p_monto, 2)) on conflict (moneda) do update set monto = excluded.monto, fijado_por = auth.uid(), fijado_en = now();
end $$;

create function public.tes_escenario_fijar(p_clave text, p jsonb) returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.erp_es_gg() then raise exception 'Los supuestos de los escenarios los fija el Gerente General.'; end if;
  if p_clave = 'base' then raise exception 'El escenario base usa solo lo pactado: no se ajusta.'; end if;
  if (p ->> 'cobros_pct')::numeric not between 0 and 100 or (p ->> 'vencido_cobrar_pct')::numeric not between 0 and 100 then raise exception 'Los porcentajes van de 0 a 100.'; end if;
  if (p ->> 'cobros_atraso')::integer not between 0 and 90 or (p ->> 'vencido_cobrar_dias')::integer not between 0 and 90 then raise exception 'Los días van de 0 a 90.'; end if;
  update public.tes_escenarios set cobros_pct = (p ->> 'cobros_pct')::numeric, cobros_atraso = (p ->> 'cobros_atraso')::integer, estimaciones = p ->> 'estimaciones', vencido_pagar = (p ->> 'vencido_pagar')::boolean,
         vencido_cobrar_pct = (p ->> 'vencido_cobrar_pct')::numeric, vencido_cobrar_dias = (p ->> 'vencido_cobrar_dias')::integer, ajustado_por = auth.uid(), ajustado_en = now() where clave = p_clave;
  if not found then raise exception 'Ese escenario no existe.'; end if;
end $$;

create function public.tes_compromiso_registrar(p jsonb) returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_serie uuid := gen_random_uuid();
  v_unidad uuid := nullif(p ->> 'unidad_id', '')::uuid;
  v_fecha date := nullif(p ->> 'fecha', '')::date;
  v_veces integer := coalesce(nullif(p ->> 'veces', '')::integer, 1);
  v_cada text := coalesce(nullif(p ->> 'cada', ''), 'mes');
begin
  perform public.tes__exigir_unidad(v_unidad);
  if v_fecha is null or v_fecha < public.erp__hoy() then raise exception 'Escriba una fecha desde hoy.'; end if;
  if coalesce(nullif(p ->> 'monto', '')::numeric, 0) <= 0 then raise exception 'Escriba el importe.'; end if;
  if coalesce(length(btrim(p ->> 'concepto')), 0) < 3 then raise exception 'Escriba el concepto.'; end if;
  if coalesce(nullif(p ->> 'rubro', ''), 'otros') not in ('sueldos', 'impuestos', 'servicios', 'inversion', 'ventas', 'otros') then raise exception 'Elija el tipo.'; end if;
  if v_veces not between 1 and 52 or v_cada not in ('semana', 'mes') then raise exception 'Repita entre 1 y 52 veces, por semana o por mes.'; end if;
  insert into public.tes_compromisos (serie, sentido, clase, rubro, concepto, unidad_id, moneda, monto, fecha)
  select v_serie, p ->> 'sentido', p ->> 'clase', coalesce(nullif(p ->> 'rubro', ''), 'otros'), btrim(p ->> 'concepto'), v_unidad, p ->> 'moneda', round((p ->> 'monto')::numeric, 2),
         case v_cada when 'semana' then v_fecha + 7 * n else (v_fecha + make_interval(months => n))::date end from generate_series(0, v_veces - 1) n;
  return v_serie;
end $$;

create function public.tes_compromiso_cerrar(p_id uuid, p_cumplido boolean, p_serie boolean, p_motivo text) returns integer language plpgsql security definer set search_path = public as $$
declare
  k public.tes_compromisos;
  n integer;
begin
  select * into k from public.tes_compromisos where id = p_id for update;
  if not found or k.estado <> 'activo' then raise exception 'Ese compromiso ya está cerrado.'; end if;
  perform public.tes__exigir(k.unidad_id);
  if not public.fin__ve_unidad(k.unidad_id) then raise exception 'No tiene acceso a esa planta.'; end if;
  if not p_cumplido and coalesce(length(btrim(p_motivo)), 0) < 3 then raise exception 'Escriba el motivo de la anulación.'; end if;
  update public.tes_compromisos set estado = case when p_cumplido then 'cumplido' else 'anulado' end, motivo = nullif(btrim(p_motivo), ''), cerrado_por = auth.uid(), cerrado_en = now()
   where estado = 'activo' and (id = p_id or (p_serie and not p_cumplido and serie = k.serie and fecha >= k.fecha));
  get diagnostics n = row_count;
  return n;
end $$;

create function public.tes_version_guardar(p_unidad uuid, p_nota text) returns bigint language plpgsql security definer set search_path = public as $$
declare
  d jsonb := public.tes_prevision(p_unidad, 91);
  v_n bigint;
begin
  if p_unidad is null and public.fin__restringido() then raise exception 'Elija la planta.'; end if;
  insert into public.tes_versiones (unidad_id, desde, hasta, nota, datos) values (p_unidad, (d ->> 'hoy')::date, (d ->> 'hasta')::date, nullif(btrim(p_nota), ''), d) returning numero into v_n;
  return v_n;
end $$;

create function public.tes_versiones_lista() returns table (id uuid, numero bigint, unidad text, desde date, hasta date, nota text, guardado_por text, guardado_en timestamptz) language plpgsql stable security definer set search_path = public as $$
begin
  perform public.tes__exigir(null);
  return query select v.id, v.numero, u.nombre, v.desde, v.hasta, v.nota, g.nombre, v.guardado_en from public.tes_versiones v left join public.unidades_negocio u on u.id = v.unidad_id left join public.usuarios g on g.id = v.guardado_por
    where public.fin__ve_unidad(v.unidad_id) order by v.numero desc limit 60;
end $$;

-- Lo que de verdad entró y salió por día. Un traspaso entre cuentas disponibles de la misma moneda no es entrada ni salida.
create function public.tes__realizado(p_unidad uuid, p_desde date, p_hasta date) returns table (fecha date, moneda text, entrada numeric, salida numeric) language sql stable security definer set search_path = public as $$
  with d as (select * from public.tes__disponibles(p_unidad))
  select m.fecha, d.moneda, coalesce(sum(m.monto) filter (where m.monto > 0), 0), coalesce(-sum(m.monto) filter (where m.monto < 0), 0)
    from public.erp__movimientos() m join d on d.cuenta_id = m.cuenta_id
   where m.fecha between p_desde and p_hasta and m.origen_tipo <> 'saldo_inicial'
     and not (m.origen_tipo = 'traspaso' and exists (select 1 from public.erp_traspasos x join d a on a.cuenta_id = x.origen_id join d b on b.cuenta_id = x.destino_id where x.id = m.origen_id and a.moneda = b.moneda))
   group by 1, 2
$$;

create function public.tes_realizado(p_unidad uuid, p_desde date, p_hasta date) returns table (fecha date, moneda text, entrada numeric, salida numeric) language plpgsql stable security definer set search_path = public as $$
begin
  perform public.tes__exigir(p_unidad);
  if p_hasta - p_desde > 400 then raise exception 'Elija un período de hasta 400 días.'; end if;
  return query select * from public.tes__realizado(p_unidad, p_desde, p_hasta) r order by r.fecha, r.moneda;
end $$;

create function public.tes_version_ver(p_id uuid) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v public.tes_versiones;
begin
  perform public.tes__exigir(null);
  select * into v from public.tes_versiones where id = p_id and public.fin__ve_unidad(unidad_id);
  if not found then return null; end if;
  return jsonb_build_object('numero', v.numero, 'nota', v.nota, 'desde', v.desde, 'hasta', v.hasta, 'guardado_en', v.guardado_en, 'hoy', public.erp__hoy(), 'datos', v.datos,
    'realizado', coalesce((select jsonb_agg(to_jsonb(r) order by r.fecha, r.moneda) from public.tes__realizado(v.unidad_id, v.desde, least(v.hasta, public.erp__hoy())) r), '[]'));
end $$;

-- ===== Cuadre por cuenta y moneda contra evidencia =====
-- La evidencia de un banco es su extracto conciliado; la de una caja, el arqueo.
create function public.tes_cuadre(p_desde date, p_hasta date, p_unidad uuid default null) returns table (cuenta_id uuid, unidad text, nombre text, clase text, moneda text, inicial numeric, entradas numeric, salidas numeric, final numeric,
  movimientos bigint, sin_evidencia bigint, importe_sin_evidencia numeric, conciliada_hasta date, ultimo_arqueo date, diferencia_arqueo numeric, con_apertura boolean)
language plpgsql stable security definer set search_path = public as $$
begin
  perform public.tes__exigir(p_unidad);
  if p_desde is null or p_hasta is null or p_hasta < p_desde then raise exception 'Elija el período.'; end if;
  return query
    with m as (select x.*, exists (select 1 from public.erp_conciliacion_marcas k where k.cuenta_id = x.cuenta_id and k.origen_tipo = x.origen_tipo and k.origen_id = x.origen_id) marcado from public.erp__movimientos() x),
    c as (select b.*, (select max(a.fecha) from public.erp_arqueos a where a.caja_id = b.id and a.fecha <= p_hasta) arq from public.cuentas_bancarias b where public.fin__ve_unidad(b.unidad_id) and (p_unidad is null or b.unidad_id = p_unidad))
    select c.id, u.nombre, c.banco || coalesce(' · ' || c.ultimos4, ''), c.clase, c.moneda,
           coalesce(sum(m.monto) filter (where m.fecha < p_desde), 0), coalesce(sum(m.monto) filter (where m.fecha >= p_desde and m.monto > 0), 0), coalesce(-sum(m.monto) filter (where m.fecha >= p_desde and m.monto < 0), 0), coalesce(sum(m.monto), 0),
           count(m.origen_id) filter (where m.fecha >= p_desde), count(m.origen_id) filter (where m.fecha >= p_desde and not s.ok), coalesce(sum(abs(m.monto)) filter (where m.fecha >= p_desde and not s.ok), 0),
           (select (max(k.mes) + interval '1 month - 1 day')::date from public.erp_conciliaciones k where k.cuenta_id = c.id and k.firmada_en is not null), c.arq,
           (select a.diferencia from public.erp_arqueos a where a.caja_id = c.id and a.fecha = c.arq order by a.numero desc limit 1),
           exists (select 1 from public.erp_saldos_iniciales z where z.cuenta_id = c.id and z.estado = 'aprobado')
      from c left join m on m.cuenta_id = c.id and m.fecha <= p_hasta left join public.unidades_negocio u on u.id = c.unidad_id
      cross join lateral (select case when c.clase = 'banco' then coalesce(m.marcado, false) else coalesce(m.fecha <= c.arq, false) end ok) s
     group by c.id, u.nombre, u.orden, c.banco, c.ultimos4, c.clase, c.moneda, c.arq, c.activa
    having c.activa or coalesce(sum(m.monto), 0) <> 0 or count(m.origen_id) > 0
     order by u.orden nulls last, c.clase, c.moneda, c.banco;
end $$;

do $$
declare f record;
begin
  for f in select p.oid::regprocedure as firma, p.proname from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname like 'tes\_%' loop
    execute format('revoke all on function %s from public, anon, authenticated', f.firma);
    if f.proname not like 'tes\_\_%' then execute format('grant execute on function %s to authenticated', f.firma); end if;
  end loop;
end $$;

-- =============================================================================
-- ERP financiero · E3: arqueo de caja, conciliación básica de banco y control
-- (diseño aprobado por Ronald el 2026-12-13, «Aprobar y programar E3»; lienzo Subframe «ERP - Tesorería»,
--  páginas «E3 arqueo de caja» y «E3 conciliación de banco y control»)
--
--  * ARQUEO: se cuenta la caja por billete. Lo que «debería haber» es el saldo confirmado del libro a esa fecha.
--    Contar no cambia el libro. Una diferencia pide explicación, responsable y fecha límite. Se resuelve
--    «sin ajuste» (apareció o se recuperó, con nota) o con un AJUSTE («Faltante de caja» / «Sobrante de caja»)
--    que entra al libro por aprobar: lo aprueba otra persona (administración o gerencia). El arqueo no se edita.
--  * CONCILIACIÓN: se compara el saldo del extracto con el libro a la misma fecha. Se marcan las líneas del libro
--    que ya aparecen en el extracto; las no marcadas son «en el libro, no en el banco». Lo que el banco muestra y
--    nadie registró son PARTIDAS con responsable y fecha («Registrar en el libro» crea el movimiento por revisar).
--    Se guarda solo con diferencia sin explicar = 0 y queda por revisar hasta que la mire otra persona.
--    Conciliar no fuerza el libro: nada se ajusta solo.
--  * CONTROL: días sin conciliar por banco (alarma a los 7) y cajas con movimientos sin arqueo (1 día).
--    Los plazos viven en configuracion (tesoreria_control) y los cambia administración o gerencia.
--
-- Rango de migraciones reservado para el ERP: 202802xx.
-- Reversión: supabase/revertir/20280204000100_erp_e3_arqueo_conciliacion.sql (se detiene si hay arqueos,
-- conciliaciones o partidas).
-- =============================================================================
set search_path = public, extensions;

-- ---------------------------------------------------------------------------
-- Bitácora y almacenamiento
-- ---------------------------------------------------------------------------
alter table public.tesoreria_bitacora drop constraint tesoreria_bitacora_entidad_check;
alter table public.tesoreria_bitacora add constraint tesoreria_bitacora_entidad_check
  check (entidad in ('corte', 'unidad', 'centro', 'concepto', 'tercero', 'cuenta', 'saldo', 'operacion', 'limites',
                     'pago_modulo', 'arqueo', 'conciliacion', 'partida', 'control'));

-- Fotos de arqueo (arq/) y extractos (conc/) en el mismo almacenamiento privado «tesoreria».
drop policy if exists tesoreria_archivo_subir on storage.objects;
create policy tesoreria_archivo_subir on storage.objects for insert to authenticated
  with check (bucket_id = 'tesoreria' and split_part(name, '/', 1) in ('mov', 'arq', 'conc') and public.gestiona_tesoreria());

-- ---------------------------------------------------------------------------
-- Conceptos del sistema: faltante y sobrante de caja
-- ---------------------------------------------------------------------------
insert into public.conceptos_financieros (codigo, nombre, tipo, grupo, pide_centro, orden, clave_sistema)
select (case c.tipo when 'ingreso' then 'ING' else 'EGR' end) || '-'
         || lpad((coalesce((select max(substr(codigo, 5)::int) from public.conceptos_financieros
                             where tipo = c.tipo and substr(codigo, 5) ~ '^[0-9]+$'), 0) + 1)::text, 2, '0'),
       c.nombre, c.tipo, 'operacion', true, c.orden, c.clave
  from (values ('egreso', 'Faltante de caja', 42, 'faltante_caja'), ('ingreso', 'Sobrante de caja', 43, 'sobrante_caja')) c (tipo, nombre, orden, clave)
 where not exists (select 1 from public.conceptos_financieros f where f.nombre = c.nombre);
update public.conceptos_financieros set clave_sistema = 'faltante_caja' where nombre = 'Faltante de caja' and clave_sistema is null;
update public.conceptos_financieros set clave_sistema = 'sobrante_caja' where nombre = 'Sobrante de caja' and clave_sistema is null;
do $$
begin
  if (select count(*) from public.conceptos_financieros where clave_sistema in ('faltante_caja', 'sobrante_caja')) <> 2 then
    raise exception 'No se pudieron preparar los conceptos «Faltante de caja» y «Sobrante de caja».';
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- Plazos de control
-- ---------------------------------------------------------------------------
insert into public.configuracion (clave, valor) values ('tesoreria_control', '{"dias_conciliacion": 7, "dias_arqueo": 1}'::jsonb)
on conflict (clave) do nothing;

create or replace function public.tesoreria_plazos()
returns jsonb language sql stable security definer
set search_path = public as $$
  select coalesce((select valor from public.configuracion where clave = 'tesoreria_control'),
                  '{"dias_conciliacion": 7, "dias_arqueo": 1}'::jsonb)
$$;

create or replace function public.guardar_plazos_tesoreria(p_dias_conciliacion integer, p_dias_arqueo integer)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not public.configura_tesoreria() then
    raise exception 'Los plazos los cambian administración o gerencia.' using errcode = '42501';
  end if;
  if p_dias_conciliacion is null or p_dias_conciliacion not between 1 and 31 then
    raise exception 'Días para conciliar: entre 1 y 31.';
  end if;
  if p_dias_arqueo is null or p_dias_arqueo not between 1 and 7 then
    raise exception 'Días para el arqueo: entre 1 y 7.';
  end if;
  insert into public.configuracion (clave, valor)
  values ('tesoreria_control', jsonb_build_object('dias_conciliacion', p_dias_conciliacion, 'dias_arqueo', p_dias_arqueo))
  on conflict (clave) do update set valor = excluded.valor;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('control', gen_random_uuid(), 'plazos', jsonb_build_object('dias_conciliacion', p_dias_conciliacion, 'dias_arqueo', p_dias_arqueo));
end $$;

-- ---------------------------------------------------------------------------
-- Tablas
-- ---------------------------------------------------------------------------
create table public.tesoreria_arqueos (
  id                   uuid primary key default gen_random_uuid(),
  cuenta_id            uuid not null references public.cuentas_bancarias (id) on delete restrict,
  fecha                date not null,
  contado_en           timestamptz not null default now(),
  custodio_id          uuid references public.usuarios (id) on delete set null,
  motivo               text not null check (motivo in ('cierre_dia', 'cambio_custodio', 'sorpresa', 'otro')),
  denominaciones       jsonb not null default '{}'::jsonb check (jsonb_typeof(denominaciones) = 'object'),
  contado              numeric(14, 2) not null check (contado >= 0),
  esperado             numeric(14, 2) not null,
  diferencia           numeric(14, 2) generated always as (contado - esperado) stored,
  -- Salidas o entradas de la caja que esperaban revisión al contar (no están en «esperado»).
  pendientes           integer not null default 0,
  explicacion          text check (explicacion is null or length(btrim(explicacion)) between 10 and 500),
  responsable_id       uuid references public.usuarios (id) on delete set null,
  vence                date,
  evidencia_ruta       text check (evidencia_ruta is null or evidencia_ruta ~ '^arq/'),
  estado               text not null check (estado in ('cuadra', 'por_resolver', 'resuelto')),
  resuelto_por         uuid references public.usuarios (id) on delete set null,
  resuelto_en          timestamptz,
  nota_resolucion      text,
  ajuste_operacion_id  uuid references public.tesoreria_operaciones (id) on delete restrict,
  registrado_por       uuid default auth.uid() references public.usuarios (id) on delete set null,
  registrado_en        timestamptz not null default now(),
  check (estado <> 'cuadra' or abs(contado - esperado) < 0.005),
  check (estado = 'cuadra' or (explicacion is not null and responsable_id is not null and vence is not null)),
  check (estado <> 'resuelto' or nota_resolucion is not null)
);
create index tesoreria_arqueos_cuenta_idx on public.tesoreria_arqueos (cuenta_id, fecha desc, contado_en desc);
comment on table public.tesoreria_arqueos is
  'Arqueos de caja: conteo por billete contra el saldo del libro. No cambia el libro; una diferencia se explica '
  'y, si hace falta, se ajusta con un movimiento aprobado por otra persona. No se edita ni se borra.';

create table public.tesoreria_conciliaciones (
  id                 uuid primary key default gen_random_uuid(),
  cuenta_id          uuid not null references public.cuentas_bancarias (id) on delete restrict,
  fecha              date not null,
  saldo_extracto     numeric(16, 2) not null,
  saldo_libro        numeric(16, 2) not null,
  en_libro_no_banco  numeric(16, 2) not null,
  en_banco_no_libro  numeric(16, 2) not null,
  lineas_abiertas    integer not null default 0,
  partidas_abiertas  integer not null default 0,
  extracto_ruta      text check (extracto_ruta is null or extracto_ruta ~ '^conc/'),
  estado             text not null default 'por_revisar' check (estado in ('por_revisar', 'revisada', 'anulada')),
  registrado_por     uuid default auth.uid() references public.usuarios (id) on delete set null,
  registrado_en      timestamptz not null default now(),
  revisado_por       uuid references public.usuarios (id) on delete set null,
  revisado_en        timestamptz,
  anulado_por        uuid references public.usuarios (id) on delete set null,
  anulado_en         timestamptz,
  motivo_anulacion   text,
  check (abs(saldo_extracto - (saldo_libro + en_libro_no_banco + en_banco_no_libro)) < 0.005),
  check (revisado_por is null or revisado_por is distinct from registrado_por),
  check (estado <> 'anulada' or motivo_anulacion is not null)
);
create unique index tesoreria_conciliaciones_fecha on public.tesoreria_conciliaciones (cuenta_id, fecha) where estado <> 'anulada';
comment on table public.tesoreria_conciliaciones is
  'Conciliación de un banco a la fecha del extracto: libro + partidas = extracto, sin diferencia sin explicar.';

create table public.tesoreria_partidas_banco (
  id               uuid primary key default gen_random_uuid(),
  cuenta_id        uuid not null references public.cuentas_bancarias (id) on delete restrict,
  fecha            date not null,
  descripcion      text not null check (length(btrim(descripcion)) between 3 and 200),
  direccion        text not null check (direccion in ('entra', 'sale')),
  monto            numeric(14, 2) not null check (monto > 0),
  responsable_id   uuid references public.usuarios (id) on delete set null,
  vence            date not null,
  estado           text not null default 'abierta' check (estado in ('abierta', 'registrada', 'cerrada')),
  -- Primera conciliación que la tomó en cuenta.
  conciliacion_id  uuid references public.tesoreria_conciliaciones (id) on delete set null,
  operacion_id     uuid references public.tesoreria_operaciones (id) on delete restrict,
  creada_por       uuid default auth.uid() references public.usuarios (id) on delete set null,
  creada_en        timestamptz not null default now(),
  cerrada_por      uuid references public.usuarios (id) on delete set null,
  cerrada_en       timestamptz,
  nota_cierre      text,
  check (estado <> 'registrada' or operacion_id is not null),
  check (estado <> 'cerrada' or nota_cierre is not null)
);
create index tesoreria_partidas_banco_cuenta_idx on public.tesoreria_partidas_banco (cuenta_id, estado, fecha);
comment on table public.tesoreria_partidas_banco is
  'Lo que el extracto muestra y el libro todavía no (comisiones, intereses, depósitos sin identificar), con responsable y fecha.';

alter table public.tesoreria_movimientos
  add column conciliacion_id uuid references public.tesoreria_conciliaciones (id) on delete set null;
create index tesoreria_movimientos_conciliacion_idx on public.tesoreria_movimientos (conciliacion_id);

alter table public.tesoreria_arqueos enable row level security;
alter table public.tesoreria_conciliaciones enable row level security;
alter table public.tesoreria_partidas_banco enable row level security;
create policy tesoreria_arqueos_leer on public.tesoreria_arqueos for select to authenticated using (public.gestiona_tesoreria());
create policy tesoreria_conciliaciones_leer on public.tesoreria_conciliaciones for select to authenticated using (public.gestiona_tesoreria());
create policy tesoreria_partidas_banco_leer on public.tesoreria_partidas_banco for select to authenticated using (public.gestiona_tesoreria());
revoke all on public.tesoreria_arqueos, public.tesoreria_conciliaciones, public.tesoreria_partidas_banco from anon;
revoke insert, update, delete, truncate on public.tesoreria_arqueos, public.tesoreria_conciliaciones, public.tesoreria_partidas_banco from authenticated;

-- ---------------------------------------------------------------------------
-- Funciones internas
-- ---------------------------------------------------------------------------
-- Cuenta activa de la clase pedida (caja o banco).
create or replace function public.tesoreria_cuenta_clase(p_cuenta uuid, p_clase text)
returns public.cuentas_bancarias language plpgsql stable security definer
set search_path = public as $$
declare
  c public.cuentas_bancarias;
begin
  select * into c from public.cuentas_bancarias where id = p_cuenta;
  if c.id is null or not c.activa then raise exception 'Elija una cuenta o caja activa.'; end if;
  if c.clase <> p_clase then
    raise exception '%', case p_clase when 'caja' then 'El arqueo es de una caja.' else 'La conciliación es de una cuenta de banco.' end;
  end if;
  if not exists (select 1 from public.saldos_apertura where cuenta_id = c.id and vigente) then
    raise exception 'Falta el saldo inicial de «%»: cárguelo en Cuentas y cajas.', c.banco;
  end if;
  return c;
end $$;

-- Saldo con signo de una línea (+ entra, − sale).
create or replace function public.tesoreria_signo(p_direccion text, p_monto numeric)
returns numeric language sql immutable
set search_path = public as $$
  select case p_direccion when 'entra' then p_monto else -p_monto end
$$;

-- Líneas del libro de un banco que cuentan a una fecha y todavía no se vieron en un extracto.
create or replace function public.tesoreria_lineas_sin_conciliar(p_cuenta uuid, p_fecha date)
returns setof public.tesoreria_movimientos language sql stable security definer
set search_path = public as $$
  select m.* from public.tesoreria_movimientos m
    join public.tesoreria_operaciones o on o.id = m.operacion_id
   where m.cuenta_id = p_cuenta and m.fecha_valor is not null and m.fecha_valor <= p_fecha and not m.anulado
     and o.estado in ('confirmado', 'anulado') and m.conciliacion_id is null
$$;

-- ---------------------------------------------------------------------------
-- Arqueo
-- ---------------------------------------------------------------------------
-- Lo que debería haber en la caja al contar: saldo anterior, lo del día, esperado y pendientes.
create or replace function public.tesoreria_arqueo_previo(p_cuenta uuid, p_fecha date)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  c        public.cuentas_bancarias;
  v_entra  numeric;
  v_sale   numeric;
  v_pend   integer;
  v_pmonto numeric;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Solo administración, gerencia y tesorería.' using errcode = '42501';
  end if;
  c := public.tesoreria_cuenta_clase(p_cuenta, 'caja');
  perform public.tesoreria_validar_fecha(p_fecha);
  select coalesce(sum(m.monto) filter (where m.direccion = 'entra'), 0), coalesce(sum(m.monto) filter (where m.direccion = 'sale'), 0)
    into v_entra, v_sale
    from public.tesoreria_movimientos m join public.tesoreria_operaciones o on o.id = m.operacion_id
   where m.cuenta_id = c.id and m.fecha_valor = p_fecha and not m.anulado and o.estado in ('confirmado', 'anulado');
  select count(*), coalesce(sum(public.tesoreria_signo(m.direccion, m.monto)), 0) into v_pend, v_pmonto
    from public.tesoreria_movimientos m join public.tesoreria_operaciones o on o.id = m.operacion_id
   where m.cuenta_id = c.id and coalesce(m.fecha_valor, m.fecha_esperada) <= p_fecha and not m.anulado
     and o.estado in ('por_revisar', 'por_aprobar');
  return jsonb_build_object(
    'caja', c.banco, 'moneda', c.moneda, 'custodio_id', c.custodio_id,
    'anterior', public.tesoreria_saldo_cuenta(c.id, p_fecha - 1),
    'entra', v_entra, 'sale', v_sale,
    'esperado', public.tesoreria_saldo_cuenta(c.id, p_fecha),
    'pendientes', v_pend, 'pendientes_monto', v_pmonto);
end $$;

-- p_datos: {cuenta_id, fecha, motivo, custodio_id?, denominaciones: {"200": 60, ..., "monedas": 10.5},
--           explicacion?, responsable_id?, vence?, evidencia_ruta?}
create or replace function public.registrar_arqueo(p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  c        public.cuentas_bancarias;
  v_fecha  date := nullif(p_datos ->> 'fecha', '')::date;
  v_den    jsonb := coalesce(p_datos -> 'denominaciones', '{}'::jsonb);
  v_mot    text := coalesce(nullif(p_datos ->> 'motivo', ''), 'cierre_dia');
  v_cust   uuid := nullif(p_datos ->> 'custodio_id', '')::uuid;
  v_resp   uuid := nullif(p_datos ->> 'responsable_id', '')::uuid;
  v_vence  date := nullif(p_datos ->> 'vence', '')::date;
  v_expl   text := nullif(btrim(p_datos ->> 'explicacion'), '');
  v_ruta   text := nullif(p_datos ->> 'evidencia_ruta', '');
  v_limpio jsonb := '{}'::jsonb;
  v_cont   numeric := 0;
  v_esp    numeric;
  v_pend   integer;
  k        text;
  v        jsonb;
  v_n      numeric;
  v_id     uuid;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'El arqueo lo registran administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  c := public.tesoreria_cuenta_clase(nullif(p_datos ->> 'cuenta_id', '')::uuid, 'caja');
  perform public.tesoreria_validar_fecha(v_fecha);
  if v_mot not in ('cierre_dia', 'cambio_custodio', 'sorpresa', 'otro') then raise exception 'Motivo no válido.'; end if;
  if jsonb_typeof(v_den) <> 'object' then raise exception 'El conteo no es válido.'; end if;
  for k, v in select * from jsonb_each(v_den) loop
    if jsonb_typeof(v) <> 'number' then raise exception 'Cantidad no válida para «%».', k; end if;
    v_n := (v #>> '{}')::numeric;
    if v_n < 0 then raise exception 'La cantidad de «%» no puede ser negativa.', k; end if;
    if k = 'monedas' then
      v_cont := v_cont + round(v_n, 2);
    elsif k ~ '^[0-9]+(\.[0-9]{1,2})?$' and k::numeric > 0 then
      if v_n <> trunc(v_n) then raise exception 'La cantidad de billetes de % debe ser entera.', k; end if;
      v_cont := v_cont + k::numeric * v_n;
    else
      raise exception 'Billete no válido: «%».', k;
    end if;
    if v_n > 0 then v_limpio := v_limpio || jsonb_build_object(k, v_n); end if;
  end loop;
  v_cont := round(v_cont, 2);
  if v_cont > 99999999 then raise exception 'El conteo es demasiado grande. Revise las cantidades.'; end if;
  v_esp := public.tesoreria_saldo_cuenta(c.id, v_fecha);
  select count(*) into v_pend
    from public.tesoreria_movimientos m join public.tesoreria_operaciones o on o.id = m.operacion_id
   where m.cuenta_id = c.id and coalesce(m.fecha_valor, m.fecha_esperada) <= v_fecha and not m.anulado
     and o.estado in ('por_revisar', 'por_aprobar');
  if abs(v_cont - v_esp) >= 0.005 then
    if v_expl is null or length(v_expl) < 10 then raise exception 'Explique la diferencia (al menos 10 letras).'; end if;
    if v_resp is null or not exists (select 1 from public.usuarios where id = v_resp and activo) then
      raise exception 'Elija quién resuelve la diferencia.';
    end if;
    if v_vence is null or v_vence < v_fecha then raise exception 'Elija hasta cuándo se resuelve (no antes del arqueo).'; end if;
  end if;
  if v_ruta is not null and v_ruta !~ '^arq/\d{4}/[0-9a-f-]{36}\.(pdf|jpg|jpeg|png|webp)$' then
    raise exception 'La foto del conteo no es válida. Vuelva a adjuntarla.';
  end if;
  insert into public.tesoreria_arqueos (cuenta_id, fecha, custodio_id, motivo, denominaciones, contado, esperado, pendientes,
                                        explicacion, responsable_id, vence, evidencia_ruta, estado)
  values (c.id, v_fecha, coalesce(v_cust, c.custodio_id), v_mot, v_limpio, v_cont, v_esp, v_pend,
          case when abs(v_cont - v_esp) >= 0.005 then v_expl end,
          case when abs(v_cont - v_esp) >= 0.005 then v_resp end,
          case when abs(v_cont - v_esp) >= 0.005 then v_vence end,
          v_ruta, case when abs(v_cont - v_esp) < 0.005 then 'cuadra' else 'por_resolver' end)
  returning id into v_id;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('arqueo', v_id, 'registrar', jsonb_build_object('contado', v_cont, 'esperado', v_esp, 'caja', c.banco));
  return v_id;
end $$;

-- Resolver una diferencia: «sin_ajuste» (se recuperó o apareció, con nota) o «ajustar» (movimiento por aprobar).
create or replace function public.resolver_arqueo(p_id uuid, p_accion text, p_nota text)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  a      public.tesoreria_arqueos;
  c      public.cuentas_bancarias;
  v_nota text := nullif(btrim(p_nota), '');
  v_op   uuid;
  v_est  text;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Solo administración, gerencia y tesorería.' using errcode = '42501';
  end if;
  select * into a from public.tesoreria_arqueos where id = p_id for update;
  if a.id is null then raise exception 'No existe ese arqueo.'; end if;
  if a.estado <> 'por_resolver' then raise exception 'Este arqueo no tiene una diferencia por resolver.'; end if;
  if v_nota is null or length(v_nota) < 10 then raise exception 'Escriba qué pasó (al menos 10 letras).'; end if;
  if a.ajuste_operacion_id is not null then
    select estado into v_est from public.tesoreria_operaciones where id = a.ajuste_operacion_id;
    if v_est in ('por_aprobar', 'por_revisar') then raise exception 'Ya hay un ajuste esperando aprobación.'; end if;
  end if;
  if p_accion = 'sin_ajuste' then
    update public.tesoreria_arqueos
       set estado = 'resuelto', resuelto_por = auth.uid(), resuelto_en = now(), nota_resolucion = v_nota
     where id = a.id;
    insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
    values ('arqueo', a.id, 'resolver_sin_ajuste', jsonb_build_object('nota', v_nota));
    return null;
  elsif p_accion = 'ajustar' then
    select * into c from public.cuentas_bancarias where id = a.cuenta_id;
    v_op := public.tesoreria_hecho_modulo(
      'manual', 'arqueo:' || a.id || ':' || to_char(clock_timestamp(), 'YYYYMMDDHH24MISSUS'),
      case when a.diferencia < 0 then 'sale' else 'entra' end, a.cuenta_id, a.fecha, abs(a.diferencia),
      public.concepto_sistema(case when a.diferencia < 0 then 'faltante_caja' else 'sobrante_caja' end),
      public.tesoreria_centro_codigo('ADM-001'), null,
      'Arqueo del ' || to_char(a.fecha, 'DD-MM-YYYY'),
      left((case when a.diferencia < 0 then 'Faltante' else 'Sobrante' end) || ' de caja · ' || v_nota, 500),
      'por_aprobar', 1::smallint, auth.uid(), null);
    if v_op is null then raise exception 'No se pudo registrar el ajuste (revise la fecha del arqueo y el corte).'; end if;
    update public.tesoreria_arqueos set ajuste_operacion_id = v_op where id = a.id;
    insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
    values ('arqueo', a.id, 'pedir_ajuste', jsonb_build_object('operacion', v_op, 'nota', v_nota));
    return v_op;
  else
    raise exception 'Acción no válida.';
  end if;
end $$;

-- Un ajuste de arqueo confirmado deja el arqueo resuelto (se aprobó en Por revisar).
create or replace function public.trg_ajuste_arqueo()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  if new.estado = 'confirmado' and old.estado is distinct from 'confirmado' then
    update public.tesoreria_arqueos
       set estado = 'resuelto', resuelto_por = auth.uid(), resuelto_en = now(),
           nota_resolucion = 'Ajustado con ' || new.numero
     where ajuste_operacion_id = new.id and estado = 'por_resolver';
  end if;
  return new;
end $$;
create trigger ajuste_arqueo after update of estado on public.tesoreria_operaciones
  for each row when (new.origen = 'manual' and new.origen_ref like 'arqueo:%') execute function public.trg_ajuste_arqueo();

-- Arqueos de una caja (o de todas), con el estado del ajuste.
create or replace function public.tesoreria_arqueos_lista(p_cuenta uuid default null, p_limite integer default 60)
returns table (id uuid, cuenta_id uuid, caja text, moneda text, fecha date, contado_en timestamptz, custodio text, motivo text,
               contado numeric, esperado numeric, diferencia numeric, pendientes integer, explicacion text, responsable text,
               vence date, estado text, nota_resolucion text, ajuste_numero text, ajuste_estado text, evidencia boolean,
               registrado_por text, es_mio boolean)
language plpgsql stable security definer
set search_path = public as $$
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Solo administración, gerencia y tesorería.' using errcode = '42501';
  end if;
  return query
  select a.id, a.cuenta_id, c.banco, c.moneda, a.fecha, a.contado_en, cu.nombre, a.motivo, a.contado, a.esperado, a.diferencia,
         a.pendientes, a.explicacion, re.nombre, a.vence, a.estado, a.nota_resolucion, o.numero, o.estado,
         a.evidencia_ruta is not null, rg.nombre, a.registrado_por = auth.uid()
    from public.tesoreria_arqueos a
    join public.cuentas_bancarias c on c.id = a.cuenta_id
    left join public.usuarios cu on cu.id = a.custodio_id
    left join public.usuarios re on re.id = a.responsable_id
    left join public.usuarios rg on rg.id = a.registrado_por
    left join public.tesoreria_operaciones o on o.id = a.ajuste_operacion_id
   where p_cuenta is null or a.cuenta_id = p_cuenta
   order by a.fecha desc, a.contado_en desc
   limit greatest(1, least(coalesce(p_limite, 60), 500));
end $$;

-- ---------------------------------------------------------------------------
-- Partidas del banco
-- ---------------------------------------------------------------------------
-- p_datos: {cuenta_id, fecha, descripcion, direccion, monto, responsable_id, vence}
create or replace function public.agregar_partida_banco(p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  c       public.cuentas_bancarias;
  v_fecha date := nullif(p_datos ->> 'fecha', '')::date;
  v_dir   text := p_datos ->> 'direccion';
  v_monto numeric := round(nullif(p_datos ->> 'monto', '')::numeric, 2);
  v_resp  uuid := nullif(p_datos ->> 'responsable_id', '')::uuid;
  v_vence date := nullif(p_datos ->> 'vence', '')::date;
  v_desc  text := nullif(btrim(p_datos ->> 'descripcion'), '');
  v_id    uuid;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Solo administración, gerencia y tesorería.' using errcode = '42501';
  end if;
  c := public.tesoreria_cuenta_clase(nullif(p_datos ->> 'cuenta_id', '')::uuid, 'banco');
  perform public.tesoreria_validar_fecha(v_fecha);
  if v_dir not in ('entra', 'sale') then raise exception 'Diga si el banco muestra una entrada o una salida.'; end if;
  if v_monto is null or v_monto <= 0 then raise exception 'Escriba el monto.'; end if;
  if v_desc is null or length(v_desc) < 3 then raise exception 'Escriba qué es (por ejemplo, «Comisión por mantenimiento»).'; end if;
  if v_resp is null or not exists (select 1 from public.usuarios where id = v_resp and activo) then
    raise exception 'Elija quién la resuelve.';
  end if;
  if v_vence is null or v_vence < v_fecha then raise exception 'Elija hasta cuándo se resuelve (no antes de la fecha del banco).'; end if;
  insert into public.tesoreria_partidas_banco (cuenta_id, fecha, descripcion, direccion, monto, responsable_id, vence)
  values (c.id, v_fecha, left(v_desc, 200), v_dir, v_monto, v_resp, v_vence)
  returning id into v_id;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('partida', v_id, 'agregar', jsonb_build_object('monto', v_monto, 'direccion', v_dir));
  return v_id;
end $$;

-- «Registrar en el libro»: crea el movimiento por revisar (lo confirma otra persona).
create or replace function public.registrar_partida_libro(p_partida uuid, p_concepto uuid, p_centro uuid)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  p     public.tesoreria_partidas_banco;
  k     public.conceptos_financieros;
  v_op  uuid;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Solo administración, gerencia y tesorería.' using errcode = '42501';
  end if;
  select * into p from public.tesoreria_partidas_banco where id = p_partida for update;
  if p.id is null then raise exception 'No existe esa partida.'; end if;
  if p.estado <> 'abierta' then raise exception 'Esta partida ya no está abierta.'; end if;
  select * into k from public.conceptos_financieros where id = p_concepto and activo;
  if k.id is null then raise exception 'Elija el concepto.'; end if;
  if (p.direccion = 'entra' and k.tipo <> 'ingreso') or (p.direccion = 'sale' and k.tipo <> 'egreso') then
    raise exception 'El concepto debe ser de %.', case p.direccion when 'entra' then 'ingreso' else 'egreso' end;
  end if;
  if k.pide_centro and p_centro is null then raise exception 'Elija el centro de costo.'; end if;
  if p_centro is not null and not exists (select 1 from public.centros_costo where id = p_centro and activo) then
    raise exception 'Centro de costo no válido.';
  end if;
  perform public.tesoreria_validar_fecha(p.fecha);
  v_op := public.tesoreria_hecho_modulo('manual', 'partida:' || p.id, p.direccion, p.cuenta_id, p.fecha, p.monto, k.id,
                                        case when k.pide_centro then p_centro end, null, 'Extracto', p.descripcion,
                                        'por_revisar', 0::smallint, auth.uid(), null);
  if v_op is null then raise exception 'No se pudo registrar en el libro.'; end if;
  -- Si una conciliación ya la contó como «en el banco», la línea nueva nace conciliada con ella.
  if p.conciliacion_id is not null then
    update public.tesoreria_movimientos set conciliacion_id = p.conciliacion_id where operacion_id = v_op;
  end if;
  update public.tesoreria_partidas_banco set estado = 'registrada', operacion_id = v_op where id = p.id;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('partida', p.id, 'registrar_libro', jsonb_build_object('operacion', v_op));
  return v_op;
end $$;

-- Cerrar sin registrar: el banco la corrigió o era un error del extracto.
create or replace function public.cerrar_partida_banco(p_partida uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  p public.tesoreria_partidas_banco;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Solo administración, gerencia y tesorería.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_motivo)), 0) < 10 then raise exception 'Escriba el motivo (al menos 10 letras).'; end if;
  select * into p from public.tesoreria_partidas_banco where id = p_partida for update;
  if p.id is null then raise exception 'No existe esa partida.'; end if;
  if p.estado <> 'abierta' then raise exception 'Esta partida ya no está abierta.'; end if;
  update public.tesoreria_partidas_banco
     set estado = 'cerrada', cerrada_por = auth.uid(), cerrada_en = now(), nota_cierre = btrim(p_motivo)
   where id = p.id;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('partida', p.id, 'cerrar', jsonb_build_object('motivo', btrim(p_motivo)));
end $$;

-- ---------------------------------------------------------------------------
-- Conciliación
-- ---------------------------------------------------------------------------
-- Lo que hace falta para conciliar un banco a una fecha: saldo del libro, líneas sin conciliar y partidas abiertas.
create or replace function public.tesoreria_conciliacion_previa(p_cuenta uuid, p_fecha date)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  c       public.cuentas_bancarias;
  v_ult   public.tesoreria_conciliaciones;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Solo administración, gerencia y tesorería.' using errcode = '42501';
  end if;
  c := public.tesoreria_cuenta_clase(p_cuenta, 'banco');
  perform public.tesoreria_validar_fecha(p_fecha);
  select * into v_ult from public.tesoreria_conciliaciones
   where cuenta_id = c.id and estado <> 'anulada' order by fecha desc limit 1;
  return jsonb_build_object(
    'cuenta', c.banco, 'moneda', c.moneda, 'ultimos4', c.ultimos4,
    'saldo_libro', public.tesoreria_saldo_cuenta(c.id, p_fecha),
    'ultima', case when v_ult.id is null then null else jsonb_build_object('fecha', v_ult.fecha, 'saldo_extracto', v_ult.saldo_extracto, 'estado', v_ult.estado) end,
    'lineas', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', m.id, 'fecha', m.fecha_valor, 'numero', o.numero, 'origen', o.origen,
               'detalle', k.codigo || ' · ' || k.nombre || coalesce(' · ' || t.nombre, '') || coalesce(' · ' || o.referencia, ''),
               'direccion', m.direccion, 'monto', m.monto,
               'sugerido', coalesce(o.origen_ref like 'partida:%', false))
             order by m.fecha_valor, o.numero, m.linea)
        from public.tesoreria_lineas_sin_conciliar(c.id, p_fecha) m
        join public.tesoreria_operaciones o on o.id = m.operacion_id
        join public.conceptos_financieros k on k.id = m.concepto_id
        left join public.terceros t on t.id = o.tercero_id), '[]'::jsonb),
    'partidas', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', p.id, 'fecha', p.fecha, 'descripcion', p.descripcion, 'direccion', p.direccion, 'monto', p.monto,
               'responsable', u.nombre, 'vence', p.vence, 'vencida', p.vence < public.tesoreria_hoy())
             order by p.fecha, p.creada_en)
        from public.tesoreria_partidas_banco p left join public.usuarios u on u.id = p.responsable_id
       where p.cuenta_id = c.id and p.estado = 'abierta' and p.fecha <= p_fecha), '[]'::jsonb));
end $$;

-- p_datos: {cuenta_id, fecha, saldo_extracto, marcados: [movimiento_id…], extracto_ruta?}
create or replace function public.guardar_conciliacion(p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  c        public.cuentas_bancarias;
  v_fecha  date := nullif(p_datos ->> 'fecha', '')::date;
  v_ext    numeric := round(nullif(p_datos ->> 'saldo_extracto', '')::numeric, 2);
  v_ruta   text := nullif(p_datos ->> 'extracto_ruta', '');
  v_marc   uuid[];
  v_libro  numeric;
  v_lnb    numeric;
  v_bnl    numeric;
  v_nlin   integer;
  v_npar   integer;
  v_dif    numeric;
  v_ult    date;
  v_id     uuid;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Concilian administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  c := public.tesoreria_cuenta_clase(nullif(p_datos ->> 'cuenta_id', '')::uuid, 'banco');
  perform public.tesoreria_validar_fecha(v_fecha);
  if v_ext is null then raise exception 'Escriba el saldo del extracto.'; end if;
  if v_ruta is not null and v_ruta !~ '^conc/\d{4}/[0-9a-f-]{36}\.(pdf|jpg|jpeg|png|webp)$' then
    raise exception 'El extracto adjunto no es válido. Vuelva a adjuntarlo.';
  end if;
  -- Una conciliación por banco a la vez, en orden.
  perform 1 from public.cuentas_bancarias where id = c.id for update;
  select max(fecha) into v_ult from public.tesoreria_conciliaciones where cuenta_id = c.id and estado <> 'anulada';
  if v_ult is not null and v_fecha <= v_ult then
    raise exception 'Este banco ya está conciliado al %: elija una fecha posterior.', to_char(v_ult, 'DD-MM-YYYY');
  end if;
  select coalesce(array_agg(distinct x::uuid), '{}') into v_marc
    from jsonb_array_elements_text(coalesce(p_datos -> 'marcados', '[]'::jsonb)) x;
  if exists (select 1 from unnest(v_marc) u
              where u not in (select id from public.tesoreria_lineas_sin_conciliar(c.id, v_fecha))) then
    raise exception 'Una línea marcada ya no está pendiente en este banco. Vuelva a abrir la conciliación.';
  end if;
  v_libro := public.tesoreria_saldo_cuenta(c.id, v_fecha);
  -- Lo que está en el libro y no en el banco se quita del libro para llegar al extracto.
  select coalesce(sum(-public.tesoreria_signo(m.direccion, m.monto)), 0), count(*) into v_lnb, v_nlin
    from public.tesoreria_lineas_sin_conciliar(c.id, v_fecha) m where m.id <> all (v_marc);
  select coalesce(sum(public.tesoreria_signo(p.direccion, p.monto)), 0), count(*) into v_bnl, v_npar
    from public.tesoreria_partidas_banco p where p.cuenta_id = c.id and p.estado = 'abierta' and p.fecha <= v_fecha;
  v_dif := v_ext - (v_libro + v_lnb + v_bnl);
  if abs(v_dif) >= 0.005 then
    raise exception 'Queda una diferencia sin explicar de % %. Revise lo marcado o agregue la partida que falta.',
      case c.moneda when 'USD' then 'USD' else 'Bs' end, to_char(v_dif, 'FM999G999G990D00');
  end if;
  insert into public.tesoreria_conciliaciones (cuenta_id, fecha, saldo_extracto, saldo_libro, en_libro_no_banco, en_banco_no_libro,
                                               lineas_abiertas, partidas_abiertas, extracto_ruta)
  values (c.id, v_fecha, v_ext, v_libro, v_lnb, v_bnl, v_nlin, v_npar, v_ruta)
  returning id into v_id;
  update public.tesoreria_movimientos set conciliacion_id = v_id where id = any (v_marc);
  update public.tesoreria_partidas_banco set conciliacion_id = v_id
   where cuenta_id = c.id and estado = 'abierta' and fecha <= v_fecha and conciliacion_id is null;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('conciliacion', v_id, 'guardar', jsonb_build_object('fecha', v_fecha, 'saldo_extracto', v_ext, 'marcadas', cardinality(v_marc)));
  return v_id;
end $$;

create or replace function public.revisar_conciliacion(p_id uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  k public.tesoreria_conciliaciones;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Revisan administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  select * into k from public.tesoreria_conciliaciones where id = p_id for update;
  if k.id is null then raise exception 'No existe esa conciliación.'; end if;
  if k.estado <> 'por_revisar' then raise exception 'Esta conciliación ya no espera revisión.'; end if;
  if k.registrado_por = auth.uid() then raise exception 'La revisa otra persona, no quien la hizo.'; end if;
  update public.tesoreria_conciliaciones set estado = 'revisada', revisado_por = auth.uid(), revisado_en = now() where id = p_id;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion) values ('conciliacion', p_id, 'revisar');
end $$;

-- Anular la última conciliación de un banco (administración o gerencia, con motivo): sus líneas vuelven a pendientes.
create or replace function public.anular_conciliacion(p_id uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  k public.tesoreria_conciliaciones;
begin
  if not public.configura_tesoreria() then
    raise exception 'Anulan administración o gerencia.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_motivo)), 0) < 10 then raise exception 'Escriba el motivo (al menos 10 letras).'; end if;
  select * into k from public.tesoreria_conciliaciones where id = p_id for update;
  if k.id is null or k.estado = 'anulada' then raise exception 'Esa conciliación no se puede anular.'; end if;
  if exists (select 1 from public.tesoreria_conciliaciones where cuenta_id = k.cuenta_id and estado <> 'anulada' and fecha > k.fecha) then
    raise exception 'Solo se anula la última conciliación de este banco.';
  end if;
  update public.tesoreria_movimientos set conciliacion_id = null where conciliacion_id = p_id;
  update public.tesoreria_partidas_banco set conciliacion_id = null where conciliacion_id = p_id;
  update public.tesoreria_conciliaciones
     set estado = 'anulada', anulado_por = auth.uid(), anulado_en = now(), motivo_anulacion = btrim(p_motivo)
   where id = p_id;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('conciliacion', p_id, 'anular', jsonb_build_object('motivo', btrim(p_motivo)));
end $$;

create or replace function public.tesoreria_conciliaciones_lista(p_cuenta uuid default null, p_limite integer default 30)
returns table (id uuid, cuenta_id uuid, cuenta text, moneda text, fecha date, saldo_extracto numeric, saldo_libro numeric,
               en_libro_no_banco numeric, en_banco_no_libro numeric, lineas_abiertas integer, partidas_abiertas integer,
               estado text, extracto boolean, registrado_por text, revisado_por text, es_mio boolean, motivo_anulacion text)
language plpgsql stable security definer
set search_path = public as $$
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Solo administración, gerencia y tesorería.' using errcode = '42501';
  end if;
  return query
  select k.id, k.cuenta_id, c.banco, c.moneda, k.fecha, k.saldo_extracto, k.saldo_libro, k.en_libro_no_banco, k.en_banco_no_libro,
         k.lineas_abiertas, k.partidas_abiertas, k.estado, k.extracto_ruta is not null, rg.nombre, rv.nombre,
         k.registrado_por = auth.uid(), k.motivo_anulacion
    from public.tesoreria_conciliaciones k
    join public.cuentas_bancarias c on c.id = k.cuenta_id
    left join public.usuarios rg on rg.id = k.registrado_por
    left join public.usuarios rv on rv.id = k.revisado_por
   where p_cuenta is null or k.cuenta_id = p_cuenta
   order by k.fecha desc, k.registrado_en desc
   limit greatest(1, least(coalesce(p_limite, 30), 300));
end $$;

-- ---------------------------------------------------------------------------
-- Control: una fila por cuenta o caja activa
-- ---------------------------------------------------------------------------
create or replace function public.tesoreria_control()
returns table (cuenta_id uuid, nombre text, moneda text, clase text, ultimos4 text, ultima date, dias integer,
               estado text, detalle text, por_resolver integer, por_resolver_monto numeric, por_resolver_vence date,
               partidas_abiertas integer, partidas_vencidas integer)
language plpgsql stable security definer
set search_path = public as $$
declare
  v_hoy  date := public.tesoreria_hoy();
  v_cor  date := public.tesoreria_fecha_corte();
  v_pl   jsonb := public.tesoreria_plazos();
  v_dc   integer := coalesce((v_pl ->> 'dias_conciliacion')::int, 7);
  v_da   integer := coalesce((v_pl ->> 'dias_arqueo')::int, 1);
  r      record;
  v_mov  date;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Solo administración, gerencia y tesorería.' using errcode = '42501';
  end if;
  for r in select c.* from public.cuentas_bancarias c where c.activa order by c.clase, c.banco loop
    cuenta_id := r.id; nombre := r.banco; moneda := r.moneda; clase := r.clase; ultimos4 := r.ultimos4;
    por_resolver := 0; por_resolver_monto := 0; por_resolver_vence := null; partidas_abiertas := 0; partidas_vencidas := 0;
    if r.clase = 'banco' then
      select max(k.fecha) into ultima from public.tesoreria_conciliaciones k where k.cuenta_id = r.id and k.estado <> 'anulada';
      select count(*), count(*) filter (where p.vence < v_hoy) into partidas_abiertas, partidas_vencidas
        from public.tesoreria_partidas_banco p where p.cuenta_id = r.id and p.estado = 'abierta';
      dias := v_hoy - coalesce(ultima, v_cor);
      if v_cor is not null and v_hoy <= v_cor then
        estado := 'sin_datos'; dias := null; detalle := 'El libro empieza después del corte';
      elsif not exists (select 1 from public.saldos_apertura s where s.cuenta_id = r.id and s.vigente) then
        estado := 'sin_datos'; dias := null; detalle := 'Falta el saldo inicial';
      elsif dias > v_dc then
        estado := 'atrasada'; detalle := 'Pasa el plazo de ' || v_dc || ' días';
      elsif partidas_vencidas > 0 then
        estado := 'atencion'; detalle := partidas_vencidas || ' partida(s) vencida(s)';
      else
        estado := 'al_dia'; detalle := case when ultima is null then 'Sin conciliar todavía' else 'Sin diferencia' end;
      end if;
    else
      select max(a.fecha) into ultima from public.tesoreria_arqueos a where a.cuenta_id = r.id;
      select count(*), coalesce(sum(a.diferencia), 0), min(a.vence) into por_resolver, por_resolver_monto, por_resolver_vence
        from public.tesoreria_arqueos a where a.cuenta_id = r.id and a.estado = 'por_resolver';
      -- Primer día con movimientos confirmados después del último arqueo.
      select min(m.fecha_valor) into v_mov
        from public.tesoreria_movimientos m join public.tesoreria_operaciones o on o.id = m.operacion_id
       where m.cuenta_id = r.id and m.fecha_valor is not null and not m.anulado and o.estado in ('confirmado', 'anulado')
         and m.fecha_valor > coalesce(ultima, v_cor, date '1900-01-01');
      dias := case when v_mov is null then 0 else v_hoy - v_mov end;
      if not exists (select 1 from public.saldos_apertura s where s.cuenta_id = r.id and s.vigente) then
        estado := 'sin_datos'; dias := null; detalle := 'Falta el saldo inicial';
      elsif v_mov is not null and dias >= v_da then
        estado := 'atrasada'; detalle := 'Movimientos del ' || to_char(v_mov, 'DD-MM') || ' sin arqueo';
      elsif por_resolver > 0 then
        estado := 'atencion';
        detalle := case when por_resolver_monto < 0 then 'Faltante ' else 'Sobrante ' end || 'por resolver';
      else
        estado := 'al_dia'; detalle := case when ultima is null then 'Sin arqueo todavía' else 'Cuadra' end;
      end if;
    end if;
    return next;
  end loop;
end $$;

-- ---------------------------------------------------------------------------
-- Permisos
-- ---------------------------------------------------------------------------
revoke all on function public.tesoreria_cuenta_clase(uuid, text) from public, anon, authenticated;
revoke all on function public.tesoreria_signo(text, numeric) from public, anon, authenticated;
revoke all on function public.tesoreria_lineas_sin_conciliar(uuid, date) from public, anon, authenticated;
revoke all on function public.trg_ajuste_arqueo() from public, anon, authenticated;
revoke all on function public.tesoreria_plazos() from public, anon;
revoke all on function public.guardar_plazos_tesoreria(integer, integer) from public, anon;
revoke all on function public.tesoreria_arqueo_previo(uuid, date) from public, anon;
revoke all on function public.registrar_arqueo(jsonb) from public, anon;
revoke all on function public.resolver_arqueo(uuid, text, text) from public, anon;
revoke all on function public.tesoreria_arqueos_lista(uuid, integer) from public, anon;
revoke all on function public.agregar_partida_banco(jsonb) from public, anon;
revoke all on function public.registrar_partida_libro(uuid, uuid, uuid) from public, anon;
revoke all on function public.cerrar_partida_banco(uuid, text) from public, anon;
revoke all on function public.tesoreria_conciliacion_previa(uuid, date) from public, anon;
revoke all on function public.guardar_conciliacion(jsonb) from public, anon;
revoke all on function public.revisar_conciliacion(uuid) from public, anon;
revoke all on function public.anular_conciliacion(uuid, text) from public, anon;
revoke all on function public.tesoreria_conciliaciones_lista(uuid, integer) from public, anon;
revoke all on function public.tesoreria_control() from public, anon;
grant execute on function public.tesoreria_plazos(), public.guardar_plazos_tesoreria(integer, integer),
  public.tesoreria_arqueo_previo(uuid, date), public.registrar_arqueo(jsonb), public.resolver_arqueo(uuid, text, text),
  public.tesoreria_arqueos_lista(uuid, integer), public.agregar_partida_banco(jsonb), public.registrar_partida_libro(uuid, uuid, uuid),
  public.cerrar_partida_banco(uuid, text), public.tesoreria_conciliacion_previa(uuid, date), public.guardar_conciliacion(jsonb),
  public.revisar_conciliacion(uuid), public.anular_conciliacion(uuid, text), public.tesoreria_conciliaciones_lista(uuid, integer),
  public.tesoreria_control() to authenticated;

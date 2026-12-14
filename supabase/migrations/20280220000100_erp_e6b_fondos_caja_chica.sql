-- =============================================================================
-- ERP financiero · E6b: fondos por rendir y caja chica de fondo fijo (diseño E6 aprobado por Ronald el 2026-12-14,
-- «Aprobar y programar E6»: tope de caja chica Bs 500 por gasto, rendición semanal; lienzo Subframe «ERP - Tesorería»,
-- páginas «E6 fondos por rendir» y «E6 caja chica de fondo fijo»)
--
--  Fondos por rendir (FPR-AAAA-NNNN): dinero entregado a una persona (custodio) para una finalidad y con plazo.
--  * Lo aprueba otra persona (al menos una aprobación; más según los límites). Aprobado, sale el dinero: libro
--    «Por revisar» con el concepto «Fondos entregados por rendir».
--  * La rendición detalla cada comprobante con concepto y centro (sin volver a sacar dinero) más la devolución en
--    efectivo o banco. Un comprobante sin foto queda observado y la rendición no se envía.
--  * Gastos + devolución = monto entregado. Si gastó de más, la diferencia es un reintegro que se paga aparte.
--  * La revisa otra persona que quien la envió; al aprobarla el fondo se cierra y la devolución entra al libro
--    («Por revisar»: la confirma quien la recibe).
--  * Un custodio con un fondo atrasado (pasó el plazo sin rendir) no recibe otro.
--
--  Caja chica de fondo fijo (una caja con fondo_fijo, por planta):
--  * Cada gasto se registra una sola vez: sale de la caja al libro («Por revisar») con su concepto y centro.
--    Tope por gasto (Bs 500 de inicio, configurable); más que eso va por Por pagar.
--  * Sin comprobante el gasto queda observado: espera y no entra a la reposición hasta corregirlo.
--  * Rendición semanal (RCC-AAAA-NNNN): junta los gastos con comprobante; la revisa otra persona. Al aprobarla, los
--    gastos quedan confirmados en el libro y la reposición entra como transferencia banco → caja por el mismo total
--    («Por revisar»). Es un pase entre cuentas propias: no es un segundo gasto.
--
-- Origen nuevo del libro: 'fondos'. Rango de migraciones reservado para el ERP: 202802xx.
-- Reversión: supabase/revertir/20280220000100_erp_e6b_fondos_caja_chica.sql (se detiene si ya hay fondos o gastos).
-- =============================================================================
set search_path = public, extensions;

-- ---------------------------------------------------------------------------
-- 1 · Conceptos del sistema, origen del libro, bitácora, configuración y archivos
-- ---------------------------------------------------------------------------
insert into public.conceptos_financieros (codigo, nombre, tipo, grupo, pide_centro, orden, clave_sistema)
select (case c.tipo when 'ingreso' then 'ING' else 'EGR' end) || '-'
         || lpad((coalesce((select max(substr(codigo, 5)::int) from public.conceptos_financieros
                             where tipo = c.tipo and substr(codigo, 5) ~ '^[0-9]+$'), 0) + 1)::text, 2, '0'),
       c.nombre, c.tipo, 'operacion', true, c.orden, c.clave
  from (values ('egreso', 'Fondos entregados por rendir', 46, 'fondo_por_rendir'),
               ('ingreso', 'Devolución de fondos por rendir', 47, 'devolucion_fondo')) c (tipo, nombre, orden, clave)
 where not exists (select 1 from public.conceptos_financieros f where f.nombre = c.nombre);
update public.conceptos_financieros set clave_sistema = 'fondo_por_rendir' where nombre = 'Fondos entregados por rendir' and clave_sistema is null;
update public.conceptos_financieros set clave_sistema = 'devolucion_fondo' where nombre = 'Devolución de fondos por rendir' and clave_sistema is null;
do $$
begin
  if (select count(*) from public.conceptos_financieros where clave_sistema in ('fondo_por_rendir', 'devolucion_fondo')) <> 2 then
    raise exception 'No se pudieron preparar los conceptos de fondos por rendir: revise Tesorería → Conceptos.';
  end if;
end $$;

alter table public.tesoreria_operaciones drop constraint tesoreria_operaciones_origen_check;
alter table public.tesoreria_operaciones add constraint tesoreria_operaciones_origen_check
  check (origen in ('manual', 'cobranzas', 'acopio', 'estiba', 'fletes', 'cxp', 'fondos'));

alter table public.tesoreria_bitacora drop constraint tesoreria_bitacora_entidad_check;
alter table public.tesoreria_bitacora add constraint tesoreria_bitacora_entidad_check
  check (entidad in ('corte', 'unidad', 'centro', 'concepto', 'tercero', 'cuenta', 'saldo', 'operacion', 'limites',
                     'pago_modulo', 'arqueo', 'conciliacion', 'partida', 'control', 'cxp', 'cxp_retencion', 'cxp_pago',
                     'cxp_anticipo', 'fondo', 'caja_chica'));

insert into public.configuracion (clave, valor) values ('tesoreria_caja_chica', '{"tope_gasto": 500, "dias_rendicion": 7}'::jsonb)
on conflict (clave) do nothing;

-- Comprobantes de fondos y caja chica en el almacenamiento privado «tesoreria», carpeta fon/.
drop policy if exists tesoreria_archivo_subir on storage.objects;
create policy tesoreria_archivo_subir on storage.objects for insert to authenticated
  with check (bucket_id = 'tesoreria' and split_part(name, '/', 1) in ('mov', 'arq', 'conc', 'cxp', 'fon') and public.gestiona_tesoreria());

-- Lo que viene de un módulo no se devuelve ni se anula desde Tesorería (agrega el nombre de Fondos y caja chica).
create or replace function public.trg_tesoreria_origen_modulo()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  if old.origen <> 'manual' and old.tipo <> 'reversa' and new.estado in ('rechazado', 'anulado')
     and new.estado is distinct from old.estado
     and coalesce(current_setting('tesoreria.desde_modulo', true), '') <> '1' then
    raise exception 'Este movimiento viene de %: si está mal, anúlelo allí y el libro se corrige solo.',
      case old.origen when 'cobranzas' then 'Cobranzas' when 'acopio' then 'Acopio' when 'estiba' then 'Estiba'
                      when 'cxp' then 'Tesorería → Por pagar' when 'fondos' then 'Tesorería → Fondos o Caja chica' else old.origen end;
  end if;
  return new;
end $$;

-- ---------------------------------------------------------------------------
-- 2 · Tablas
-- ---------------------------------------------------------------------------
create sequence public.fondos_rendir_numero_seq;
create sequence public.caja_chica_rendiciones_numero_seq;

create table public.fondos_rendir (
  id                      uuid primary key default gen_random_uuid(),
  numero                  text not null unique,
  tercero_id              uuid not null references public.terceros (id) on delete restrict,
  finalidad               text not null check (length(finalidad) between 5 and 300),
  centro_id               uuid references public.centros_costo (id) on delete restrict,
  cuenta_id               uuid not null references public.cuentas_bancarias (id) on delete restrict,
  medio                   text not null check (medio in ('transferencia', 'cheque', 'efectivo', 'qr', 'deposito')),
  fecha                   date not null,
  rinde_hasta             date not null,
  moneda                  text not null check (moneda in ('BOB', 'USD')),
  monto                   numeric(14, 2) not null check (monto > 0),
  equivalente_bs          numeric(14, 2) not null,
  referencia              text check (referencia is null or length(referencia) <= 120),
  estado                  text not null default 'por_aprobar'
                          check (estado in ('por_aprobar', 'entregado', 'en_revision', 'cerrado', 'rechazado', 'anulado')),
  aprobaciones_requeridas smallint not null default 1 check (aprobaciones_requeridas between 1 and 2),
  requiere_propietario    boolean not null default false,
  operacion_id            uuid references public.tesoreria_operaciones (id) on delete restrict,
  -- Rendición
  devolucion_monto        numeric(14, 2) not null default 0 check (devolucion_monto >= 0),
  devolucion_cuenta_id    uuid references public.cuentas_bancarias (id) on delete restrict,
  devolucion_medio        text check (devolucion_medio in ('transferencia', 'cheque', 'efectivo', 'qr', 'deposito')),
  devolucion_fecha        date,
  devolucion_operacion_id uuid references public.tesoreria_operaciones (id) on delete restrict,
  reintegro               numeric(14, 2) not null default 0 check (reintegro >= 0),
  reintegro_operacion_id  uuid references public.tesoreria_operaciones (id) on delete restrict,
  observacion             text,
  enviado_por             uuid references public.usuarios (id) on delete set null,
  enviado_en              timestamptz,
  revisado_por            uuid references public.usuarios (id) on delete set null,
  revisado_en             timestamptz,
  registrado_por          uuid default auth.uid() references public.usuarios (id) on delete set null,
  registrado_en           timestamptz not null default now(),
  entregado_en            timestamptz,
  cerrado_por             uuid references public.usuarios (id) on delete set null,
  cerrado_en              timestamptz,
  motivo_cierre           text,
  check (rinde_hasta >= fecha),
  check (estado not in ('rechazado', 'anulado') or motivo_cierre is not null),
  check (devolucion_monto = 0 or reintegro = 0)
);
create index fondos_rendir_tercero_idx on public.fondos_rendir (tercero_id, fecha desc);
comment on table public.fondos_rendir is
  'Fondo por rendir entregado a una persona (custodio) con finalidad y plazo. La rendición reparte el gasto por concepto '
  'y centro sin volver a sacar dinero; la devolución entra al libro y el exceso es un reintegro aparte.';

create table public.fondos_rendir_aprobaciones (
  fondo_id     uuid not null references public.fondos_rendir (id) on delete restrict,
  usuario_id   uuid not null references public.usuarios (id) on delete restrict,
  propietario  boolean not null default false,
  en           timestamptz not null default now(),
  primary key (fondo_id, usuario_id)
);

create table public.fondos_rendir_gastos (
  id             uuid primary key default gen_random_uuid(),
  fondo_id       uuid not null references public.fondos_rendir (id) on delete restrict,
  fecha          date not null,
  comprobante    text not null check (length(btrim(comprobante)) between 3 and 160),
  tipo_doc       text not null check (tipo_doc in ('factura', 'recibo', 'sin_documento')),
  concepto_id    uuid not null references public.conceptos_financieros (id) on delete restrict,
  centro_id      uuid references public.centros_costo (id) on delete restrict,
  monto          numeric(14, 2) not null check (monto > 0),
  foto_ruta      text check (foto_ruta is null or foto_ruta ~ '^fon/'),
  registrado_por uuid default auth.uid() references public.usuarios (id) on delete set null,
  registrado_en  timestamptz not null default now()
);
create index fondos_rendir_gastos_fondo_idx on public.fondos_rendir_gastos (fondo_id);

create table public.caja_chica_rendiciones (
  id               uuid primary key default gen_random_uuid(),
  numero           text not null unique,
  caja_id          uuid not null references public.cuentas_bancarias (id) on delete restrict,
  banco_id         uuid not null references public.cuentas_bancarias (id) on delete restrict,
  desde            date not null,
  hasta            date not null,
  total            numeric(14, 2) not null check (total > 0),
  gastos           integer not null check (gastos > 0),
  estado           text not null default 'en_revision' check (estado in ('en_revision', 'aprobada', 'devuelta')),
  operacion_id     uuid references public.tesoreria_operaciones (id) on delete restrict,
  enviado_por      uuid default auth.uid() references public.usuarios (id) on delete set null,
  enviado_en       timestamptz not null default now(),
  revisado_por     uuid references public.usuarios (id) on delete set null,
  revisado_en      timestamptz,
  motivo           text,
  check (hasta >= desde),
  check (estado <> 'devuelta' or motivo is not null)
);
create unique index caja_chica_rendicion_abierta on public.caja_chica_rendiciones (caja_id) where estado = 'en_revision';
create index caja_chica_rendiciones_caja_idx on public.caja_chica_rendiciones (caja_id, enviado_en desc);

create table public.caja_chica_gastos (
  id               uuid primary key default gen_random_uuid(),
  caja_id          uuid not null references public.cuentas_bancarias (id) on delete restrict,
  fecha            date not null,
  descripcion      text not null check (length(btrim(descripcion)) between 3 and 160),
  tipo_doc         text not null check (tipo_doc in ('factura', 'recibo', 'sin_documento')),
  concepto_id      uuid not null references public.conceptos_financieros (id) on delete restrict,
  centro_id        uuid references public.centros_costo (id) on delete restrict,
  monto            numeric(14, 2) not null check (monto > 0),
  foto_ruta        text check (foto_ruta is null or foto_ruta ~ '^fon/'),
  lote             text not null unique check (length(lote) between 8 and 80),
  estado           text not null default 'registrado' check (estado in ('registrado', 'observado', 'rendido', 'anulado')),
  observacion      text,
  rendicion_id     uuid references public.caja_chica_rendiciones (id) on delete restrict,
  operacion_id     uuid references public.tesoreria_operaciones (id) on delete restrict,
  registrado_por   uuid default auth.uid() references public.usuarios (id) on delete set null,
  registrado_en    timestamptz not null default now(),
  anulado_por      uuid references public.usuarios (id) on delete set null,
  anulado_en       timestamptz,
  motivo_anulacion text,
  check (estado <> 'anulado' or motivo_anulacion is not null),
  check (estado <> 'observado' or observacion is not null),
  check (estado <> 'rendido' or rendicion_id is not null)
);
create index caja_chica_gastos_caja_idx on public.caja_chica_gastos (caja_id, fecha desc);
create index caja_chica_gastos_rendicion_idx on public.caja_chica_gastos (rendicion_id) where rendicion_id is not null;
comment on table public.caja_chica_gastos is
  'Gasto de una caja chica de fondo fijo: sale de la caja al libro una sola vez. La rendición semanal lo confirma y la '
  'reposición (transferencia banco → caja) devuelve la caja a su fondo fijo.';

alter table public.fondos_rendir enable row level security;
alter table public.fondos_rendir_aprobaciones enable row level security;
alter table public.fondos_rendir_gastos enable row level security;
alter table public.caja_chica_rendiciones enable row level security;
alter table public.caja_chica_gastos enable row level security;
create policy fondos_rendir_leer on public.fondos_rendir for select to authenticated using (public.gestiona_tesoreria());
create policy fondos_rendir_aprobaciones_leer on public.fondos_rendir_aprobaciones for select to authenticated using (public.gestiona_tesoreria());
create policy fondos_rendir_gastos_leer on public.fondos_rendir_gastos for select to authenticated using (public.gestiona_tesoreria());
create policy caja_chica_rendiciones_leer on public.caja_chica_rendiciones for select to authenticated using (public.gestiona_tesoreria());
create policy caja_chica_gastos_leer on public.caja_chica_gastos for select to authenticated using (public.gestiona_tesoreria());
revoke all on public.fondos_rendir, public.fondos_rendir_aprobaciones, public.fondos_rendir_gastos,
  public.caja_chica_rendiciones, public.caja_chica_gastos from anon;
revoke insert, update, delete, truncate on public.fondos_rendir, public.fondos_rendir_aprobaciones, public.fondos_rendir_gastos,
  public.caja_chica_rendiciones, public.caja_chica_gastos from authenticated;
revoke all on sequence public.fondos_rendir_numero_seq, public.caja_chica_rendiciones_numero_seq from anon, authenticated;

-- ---------------------------------------------------------------------------
-- 3 · Funciones internas
-- ---------------------------------------------------------------------------
create or replace function public.tesoreria_caja_chica_config()
returns jsonb language sql stable security definer
set search_path = public as $$
  select coalesce((select valor from public.configuracion where clave = 'tesoreria_caja_chica'),
                  '{"tope_gasto": 500, "dias_rendicion": 7}'::jsonb)
$$;

-- Un concepto de gasto: egreso activo que no es del sistema.
create or replace function public.fondos_concepto_gasto(p_concepto uuid)
returns public.conceptos_financieros language plpgsql stable security definer
set search_path = public as $$
declare
  k public.conceptos_financieros;
begin
  select * into k from public.conceptos_financieros where id = p_concepto;
  if k.id is null or not k.activo then raise exception 'Elija el concepto del gasto.'; end if;
  if k.tipo <> 'egreso' or k.clave_sistema is not null then
    raise exception 'El concepto «%» no es de gasto: elija uno de egreso.', k.nombre;
  end if;
  return k;
end $$;

-- Centro activo (o ninguno). Si el concepto pide centro, es obligatorio.
create or replace function public.fondos_centro(p_centro uuid, p_pide boolean)
returns uuid language plpgsql stable security definer
set search_path = public as $$
begin
  if p_centro is null then
    if p_pide then raise exception 'Elija el centro de costo del gasto.'; end if;
    return null;
  end if;
  if not exists (select 1 from public.centros_costo where id = p_centro and activo) then
    raise exception 'Elija un centro de costo activo.';
  end if;
  return p_centro;
end $$;

-- Una caja chica: caja activa con fondo fijo.
create or replace function public.caja_chica_valida(p_caja uuid)
returns public.cuentas_bancarias language plpgsql stable security definer
set search_path = public as $$
declare
  c public.cuentas_bancarias := public.tesoreria_cuenta_activa(p_caja);
begin
  if c.clase <> 'caja' or c.fondo_fijo is null then
    raise exception '«%» no es una caja chica: en Cuentas y cajas, póngale un fondo fijo.', c.banco;
  end if;
  return c;
end $$;

-- Efectivo que debería haber en la caja: lo confirmado más lo pendiente (por revisar o aprobar) con fecha.
create or replace function public.caja_efectivo_previsto(p_caja uuid)
returns numeric language sql stable security definer
set search_path = public as $$
  select public.tesoreria_saldo_cuenta(p_caja)
       + coalesce((select sum(case m.direccion when 'entra' then m.monto else -m.monto end)
                     from public.tesoreria_movimientos m join public.tesoreria_operaciones o on o.id = m.operacion_id
                    where m.cuenta_id = p_caja and not m.anulado and m.fecha_valor is not null
                      and o.estado in ('por_revisar', 'por_aprobar')), 0)
$$;

-- Transferencia entre cuentas propias que nace de un módulo (misma moneda, sin comisión). Un evento, un hecho.
create or replace function public.tesoreria_transferencia_modulo(
  p_origen text, p_ref text, p_sale uuid, p_entra uuid, p_fecha date, p_monto numeric, p_referencia text, p_nota text,
  p_registrado uuid)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_cor   date := public.tesoreria_fecha_corte();
  v_id    uuid;
  a       public.cuentas_bancarias;
  b       public.cuentas_bancarias;
  v_monto numeric := round(p_monto, 2);
  v_conc  uuid := public.concepto_sistema('transferencia_propia');
begin
  if coalesce(v_monto, 0) <= 0 or p_fecha is null then return null; end if;
  if v_cor is not null and p_fecha <= v_cor then return null; end if;
  select id into v_id from public.tesoreria_operaciones where origen = p_origen and origen_ref = p_ref;
  if v_id is not null then return v_id; end if;
  select * into a from public.cuentas_bancarias where id = p_sale;
  select * into b from public.cuentas_bancarias where id = p_entra;
  if a.moneda <> b.moneda then raise exception 'La reposición pasa entre cuentas de la misma moneda.'; end if;
  insert into public.tesoreria_operaciones (numero, tipo, origen, origen_ref, fecha, estado, referencia, nota, equivalente_bs,
                                            tc_referencia, aprobaciones_requeridas, registrado_por)
  values (public.tesoreria_nuevo_numero('transferencia'), 'transferencia', p_origen, p_ref, p_fecha, 'por_revisar',
          left(nullif(btrim(p_referencia), ''), 120), left(nullif(btrim(p_nota), ''), 500),
          public.tesoreria_equivalente_bs(v_monto, a.moneda, p_fecha),
          case when a.moneda = 'USD' then public.tipo_cambio_del_dia(p_fecha) end, 0, p_registrado)
  returning id into v_id;
  insert into public.tesoreria_movimientos (operacion_id, linea, cuenta_id, direccion, monto, moneda, concepto_id, fecha_valor)
  values (v_id, 1, a.id, 'sale', v_monto, a.moneda, v_conc, p_fecha),
         (v_id, 2, b.id, 'entra', v_monto, b.moneda, v_conc, p_fecha);
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('operacion', v_id, 'desde_modulo', jsonb_build_object('origen', p_origen, 'ref', p_ref, 'estado', 'por_revisar'));
  return v_id;
end $$;

-- Un custodio con un fondo vencido sin rendir.
create or replace function public.fondo_atrasado_de(p_tercero uuid)
returns text language sql stable security definer
set search_path = public as $$
  select numero from public.fondos_rendir
   where tercero_id = p_tercero and estado = 'entregado' and rinde_hasta < public.tesoreria_hoy()
   order by rinde_hasta limit 1
$$;

-- Al llegar la última aprobación: sale el dinero (libro, por revisar).
create or replace function public.fondo_entregar(p_id uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  f     public.fondos_rendir;
  v_op  uuid;
begin
  select * into f from public.fondos_rendir where id = p_id for update;
  if f.fecha > public.tesoreria_hoy() then
    raise exception 'El fondo está fechado el %: apruébelo desde ese día, cuando sale el dinero.', to_char(f.fecha, 'DD-MM-YYYY');
  end if;
  perform public.tesoreria_validar_cuenta_modulo(f.cuenta_id, f.moneda, f.medio);
  v_op := public.tesoreria_hecho_modulo('fondos', 'fondo:' || f.id, 'sale', f.cuenta_id, f.fecha, f.monto,
            public.concepto_sistema('fondo_por_rendir'), f.centro_id, f.tercero_id, coalesce(f.referencia, f.numero),
            left('Fondo por rendir ' || f.numero || ' · ' || f.finalidad, 500), 'por_revisar', 0::smallint, f.registrado_por, null);
  update public.fondos_rendir set estado = 'entregado', entregado_en = now(), operacion_id = v_op where id = p_id;
end $$;

-- ---------------------------------------------------------------------------
-- 4 · Fondos por rendir: entregar, aprobar, rechazar, anular
-- ---------------------------------------------------------------------------
-- p_datos: {tercero_id, finalidad, centro_id?, cuenta_id, medio, fecha, rinde_hasta, monto, referencia?}
create or replace function public.registrar_fondo_rendir(p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_ter   public.terceros;
  v_cta   public.cuentas_bancarias;
  v_cen   uuid := nullif(p_datos ->> 'centro_id', '')::uuid;
  v_fin   text := nullif(btrim(p_datos ->> 'finalidad'), '');
  v_medio text := p_datos ->> 'medio';
  v_fecha date := nullif(p_datos ->> 'fecha', '')::date;
  v_hasta date := nullif(p_datos ->> 'rinde_hasta', '')::date;
  v_monto numeric := round(nullif(p_datos ->> 'monto', '')::numeric, 2);
  v_cor   date := public.tesoreria_fecha_corte();
  v_atr   text;
  v_equiv numeric;
  n       record;
  v_id    uuid;
  v_num   text;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Entregan fondos administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  select * into v_ter from public.terceros where id = nullif(p_datos ->> 'tercero_id', '')::uuid;
  if v_ter.id is null then raise exception 'Elija a quién se entrega el fondo (custodio).'; end if;
  if not v_ter.activo then raise exception 'La ficha de «%» está inactiva o fue unida a otra.', v_ter.nombre; end if;
  v_atr := public.fondo_atrasado_de(v_ter.id);
  if v_atr is not null then
    raise exception '% tiene el fondo % atrasado: no se entrega otro hasta que lo rinda.', v_ter.nombre, v_atr;
  end if;
  if v_fin is null or length(v_fin) < 5 then raise exception 'Escriba para qué es el fondo (al menos 5 letras).'; end if;
  if v_fecha is null then raise exception 'Escriba la fecha en que sale el dinero.'; end if;
  if v_cor is not null and v_fecha <= v_cor then
    raise exception 'Los fondos entregados hasta el corte del % se cargan como saldo de apertura, no aquí.', to_char(v_cor, 'DD-MM-YYYY');
  end if;
  if v_hasta is null then raise exception 'Escriba hasta cuándo debe rendir.'; end if;
  if v_hasta < v_fecha then raise exception 'El plazo para rendir no puede ser antes de la entrega.'; end if;
  if v_hasta > v_fecha + 60 then raise exception 'El plazo para rendir no puede pasar de 60 días.'; end if;
  if v_monto is null or v_monto <= 0 then raise exception 'Escriba el monto del fondo.'; end if;
  if v_medio is null or v_medio not in ('transferencia', 'cheque', 'efectivo', 'qr', 'deposito') then raise exception 'Elija cómo se entrega.'; end if;
  if v_cen is not null and not exists (select 1 from public.centros_costo where id = v_cen and activo) then
    raise exception 'Elija un centro de costo activo.';
  end if;
  v_cta := public.tesoreria_cuenta_activa(nullif(p_datos ->> 'cuenta_id', '')::uuid);
  perform public.tesoreria_validar_cuenta_modulo(v_cta.id, v_cta.moneda, v_medio);
  v_equiv := public.tesoreria_equivalente_bs(v_monto, v_cta.moneda, least(v_fecha, public.tesoreria_hoy()));
  select * into n from public.tesoreria_niveles(v_equiv);
  v_num := 'FPR-' || to_char(v_fecha, 'YYYY') || '-' || lpad(nextval('public.fondos_rendir_numero_seq')::text, 4, '0');
  insert into public.fondos_rendir (numero, tercero_id, finalidad, centro_id, cuenta_id, medio, fecha, rinde_hasta, moneda, monto,
                                    equivalente_bs, referencia, aprobaciones_requeridas, requiere_propietario)
  values (v_num, v_ter.id, v_fin, v_cen, v_cta.id, v_medio, v_fecha, v_hasta, v_cta.moneda, v_monto, v_equiv,
          nullif(btrim(p_datos ->> 'referencia'), ''), greatest(1, n.aprobaciones), n.propietario)
  returning id into v_id;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('fondo', v_id, 'registrar', jsonb_build_object('numero', v_num, 'custodio', v_ter.nombre, 'monto', v_monto,
                                                        'moneda', v_cta.moneda, 'cuenta', v_cta.banco, 'rinde_hasta', v_hasta));
  return v_id;
end $$;

create or replace function public.aprobar_fondo_rendir(p_id uuid)
returns text language plpgsql security definer
set search_path = public as $$
declare
  f       public.fondos_rendir;
  v_prop  boolean := public.es_propietario_tesoreria();
  v_hay   integer;
  v_hayp  boolean;
begin
  if not public.configura_tesoreria() then
    raise exception 'Aprueban administración o gerencia.' using errcode = '42501';
  end if;
  select * into f from public.fondos_rendir where id = p_id for update;
  if f.id is null then raise exception 'No existe ese fondo.'; end if;
  if f.estado <> 'por_aprobar' then raise exception 'Este fondo ya no espera aprobación.'; end if;
  if f.registrado_por = auth.uid() then raise exception 'No puede aprobar lo que usted registró.'; end if;
  if exists (select 1 from public.fondos_rendir_aprobaciones where fondo_id = p_id and usuario_id = auth.uid()) then
    raise exception 'Usted ya lo aprobó: falta otra persona.';
  end if;
  select count(*), coalesce(bool_or(propietario), false) into v_hay, v_hayp
    from public.fondos_rendir_aprobaciones where fondo_id = p_id;
  if f.requiere_propietario and v_hay = f.aprobaciones_requeridas - 1 and not v_hayp and not v_prop then
    raise exception 'Desde Bs % la última aprobación la da el propietario.',
      to_char((public.tesoreria_limites() ->> 'propietario')::numeric, 'FM999G999G990');
  end if;
  insert into public.fondos_rendir_aprobaciones (fondo_id, usuario_id, propietario) values (p_id, auth.uid(), v_prop);
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('fondo', p_id, 'aprobar', jsonb_build_object('propietario', v_prop, 'numero', v_hay + 1));
  if v_hay + 1 >= f.aprobaciones_requeridas then
    perform public.fondo_entregar(p_id);
    return 'entregado';
  end if;
  return 'falta_otra';
end $$;

create or replace function public.rechazar_fondo_rendir(p_id uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  f public.fondos_rendir;
begin
  if not public.configura_tesoreria() then
    raise exception 'Rechazan administración o gerencia.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_motivo)), 0) < 10 then raise exception 'Escriba el motivo (al menos 10 letras).'; end if;
  select * into f from public.fondos_rendir where id = p_id for update;
  if f.id is null then raise exception 'No existe ese fondo.'; end if;
  if f.estado <> 'por_aprobar' then raise exception 'Solo se rechaza un fondo que espera aprobación.'; end if;
  update public.fondos_rendir set estado = 'rechazado', cerrado_por = auth.uid(), cerrado_en = now(), motivo_cierre = btrim(p_motivo)
   where id = p_id;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('fondo', p_id, 'rechazar', jsonb_build_object('motivo', btrim(p_motivo)));
end $$;

-- Anular: uno que espera aprobación lo anula también quien lo registró; uno entregado, solo administración o gerencia,
-- sin gastos cargados (el libro se corrige solo).
create or replace function public.anular_fondo_rendir(p_id uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  f public.fondos_rendir;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Solo administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_motivo)), 0) < 10 then raise exception 'Escriba el motivo (al menos 10 letras).'; end if;
  select * into f from public.fondos_rendir where id = p_id for update;
  if f.id is null then raise exception 'No existe ese fondo.'; end if;
  if f.estado not in ('por_aprobar', 'entregado') then raise exception 'Solo se anula un fondo por aprobar o entregado sin rendir.'; end if;
  if not public.configura_tesoreria() and (f.estado = 'entregado' or f.registrado_por is distinct from auth.uid()) then
    raise exception 'Anulan administración o gerencia (o quien lo registró, mientras espera aprobación).' using errcode = '42501';
  end if;
  if exists (select 1 from public.fondos_rendir_gastos where fondo_id = p_id) then
    raise exception 'El fondo ya tiene gastos cargados: si el dinero volvió entero, ríndalo con la devolución.';
  end if;
  update public.fondos_rendir set estado = 'anulado', cerrado_por = auth.uid(), cerrado_en = now(), motivo_cierre = btrim(p_motivo)
   where id = p_id;
  if f.operacion_id is not null then
    perform public.tesoreria_retirar_modulo('fondos', 'fondo:' || f.id, 'Fondo ' || f.numero || ' anulado: ' || btrim(p_motivo));
  end if;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('fondo', p_id, 'anular', jsonb_build_object('motivo', btrim(p_motivo), 'estado_previo', f.estado, 'libro', f.operacion_id));
end $$;

-- ---------------------------------------------------------------------------
-- 5 · Fondos por rendir: rendición
-- ---------------------------------------------------------------------------
-- Cargar (o corregir) un comprobante. p_datos: {id?, fondo_id, fecha, comprobante, tipo_doc, concepto_id, centro_id?, monto, foto_ruta?}
create or replace function public.guardar_gasto_fondo(p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  f      public.fondos_rendir;
  k      public.conceptos_financieros;
  v_id   uuid := nullif(p_datos ->> 'id', '')::uuid;
  v_fec  date := nullif(p_datos ->> 'fecha', '')::date;
  v_doc  text := coalesce(nullif(p_datos ->> 'tipo_doc', ''), 'factura');
  v_txt  text := nullif(btrim(p_datos ->> 'comprobante'), '');
  v_m    numeric := round(nullif(p_datos ->> 'monto', '')::numeric, 2);
  v_ruta text := nullif(p_datos ->> 'foto_ruta', '');
  v_cen  uuid;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Cargan rendiciones administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  if v_id is not null then
    select fondo_id into f.id from public.fondos_rendir_gastos where id = v_id;
    if f.id is null then raise exception 'No existe ese comprobante.'; end if;
  end if;
  select * into f from public.fondos_rendir where id = coalesce(f.id, nullif(p_datos ->> 'fondo_id', '')::uuid) for update;
  if f.id is null then raise exception 'No existe ese fondo.'; end if;
  if f.estado <> 'entregado' then raise exception 'Solo se cargan comprobantes de un fondo entregado que no está en revisión.'; end if;
  if v_txt is null or length(v_txt) < 3 then raise exception 'Escriba el comprobante (por ejemplo «Fac. 881 Repuestos Oriente»).'; end if;
  if v_doc not in ('factura', 'recibo', 'sin_documento') then raise exception 'Elija el tipo de comprobante.'; end if;
  if v_fec is null then raise exception 'Escriba la fecha del gasto.'; end if;
  if v_fec < f.fecha then raise exception 'El gasto no puede ser antes de la entrega del fondo.'; end if;
  if v_fec > public.tesoreria_hoy() then raise exception 'La fecha del gasto no puede ser futura.'; end if;
  if v_m is null or v_m <= 0 then raise exception 'Escriba el monto del gasto.'; end if;
  if v_ruta is not null and v_ruta !~ '^fon/' then raise exception 'La foto no es válida.'; end if;
  k := public.fondos_concepto_gasto(nullif(p_datos ->> 'concepto_id', '')::uuid);
  v_cen := public.fondos_centro(coalesce(nullif(p_datos ->> 'centro_id', '')::uuid, f.centro_id), k.pide_centro);
  if v_id is null then
    insert into public.fondos_rendir_gastos (fondo_id, fecha, comprobante, tipo_doc, concepto_id, centro_id, monto, foto_ruta)
    values (f.id, v_fec, v_txt, v_doc, k.id, v_cen, v_m, v_ruta) returning id into v_id;
  else
    update public.fondos_rendir_gastos
       set fecha = v_fec, comprobante = v_txt, tipo_doc = v_doc, concepto_id = k.id, centro_id = v_cen, monto = v_m,
           foto_ruta = coalesce(v_ruta, foto_ruta)
     where id = v_id;
  end if;
  return v_id;
end $$;

create or replace function public.quitar_gasto_fondo(p_id uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  f public.fondos_rendir;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Solo administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  select r.* into f from public.fondos_rendir r join public.fondos_rendir_gastos g on g.fondo_id = r.id where g.id = p_id for update of r;
  if f.id is null then raise exception 'No existe ese comprobante.'; end if;
  if f.estado <> 'entregado' then raise exception 'La rendición ya se envió: no se quitan comprobantes.'; end if;
  delete from public.fondos_rendir_gastos where id = p_id;
end $$;

-- Enviar la rendición a revisión. p_datos: {fondo_id, devolucion_monto?, devolucion_cuenta_id?, devolucion_medio?, devolucion_fecha?}
create or replace function public.enviar_rendicion_fondo(p_datos jsonb)
returns void language plpgsql security definer
set search_path = public as $$
declare
  f       public.fondos_rendir;
  v_gas   numeric;
  v_sin   integer;
  v_dev   numeric := coalesce(round(nullif(p_datos ->> 'devolucion_monto', '')::numeric, 2), 0);
  v_medio text := nullif(p_datos ->> 'devolucion_medio', '');
  v_fecha date := nullif(p_datos ->> 'devolucion_fecha', '')::date;
  v_cta   public.cuentas_bancarias;
  v_rein  numeric := 0;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Envían rendiciones administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  select * into f from public.fondos_rendir where id = nullif(p_datos ->> 'fondo_id', '')::uuid for update;
  if f.id is null then raise exception 'No existe ese fondo.'; end if;
  if f.estado <> 'entregado' then raise exception 'Solo se rinde un fondo entregado que no está en revisión.'; end if;
  select coalesce(sum(monto), 0), count(*) filter (where foto_ruta is null) into v_gas, v_sin
    from public.fondos_rendir_gastos where fondo_id = f.id;
  if v_sin > 0 then
    raise exception 'Hay % comprobante% sin foto: quedan observados. Adjunte la foto antes de enviar.', v_sin, case when v_sin = 1 then '' else 's' end;
  end if;
  if v_dev < 0 then raise exception 'La devolución no puede ser negativa.'; end if;
  if v_gas + v_dev < f.monto then
    raise exception 'Gastos % + devolución % = %: faltan % para rendir los % entregados.',
      to_char(v_gas, 'FM999G999G990D00'), to_char(v_dev, 'FM999G999G990D00'), to_char(v_gas + v_dev, 'FM999G999G990D00'),
      to_char(f.monto - v_gas - v_dev, 'FM999G999G990D00'), to_char(f.monto, 'FM999G999G990D00');
  end if;
  if v_gas + v_dev > f.monto then
    if v_dev > 0 then
      raise exception 'Con gastos de % no hay nada que devolver: la devolución debe ser como mucho %.',
        to_char(v_gas, 'FM999G999G990D00'), to_char(greatest(f.monto - v_gas, 0), 'FM999G999G990D00');
    end if;
    v_rein := v_gas - f.monto;
  end if;
  if v_dev > 0 then
    if v_medio is null or v_medio not in ('transferencia', 'cheque', 'efectivo', 'qr', 'deposito') then
      raise exception 'Elija cómo devolvió el dinero.';
    end if;
    perform public.tesoreria_validar_fecha(v_fecha);
    if v_fecha < f.fecha then raise exception 'La devolución no puede ser antes de la entrega del fondo.'; end if;
    v_cta := public.tesoreria_cuenta_activa(nullif(p_datos ->> 'devolucion_cuenta_id', '')::uuid);
    if v_cta.moneda <> f.moneda then raise exception 'El fondo es en %: la devolución entra a una cuenta o caja en esa moneda.', f.moneda; end if;
    perform public.tesoreria_validar_cuenta_modulo(v_cta.id, v_cta.moneda, v_medio);
  end if;
  update public.fondos_rendir
     set estado = 'en_revision', devolucion_monto = v_dev, devolucion_cuenta_id = v_cta.id,
         devolucion_medio = case when v_dev > 0 then v_medio end, devolucion_fecha = case when v_dev > 0 then v_fecha end,
         reintegro = v_rein, enviado_por = auth.uid(), enviado_en = now(), observacion = null
   where id = f.id;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('fondo', f.id, 'enviar_rendicion', jsonb_build_object('gastos', v_gas, 'devolucion', v_dev, 'reintegro', v_rein));
end $$;

-- Observar: vuelve al custodio con la nota; los comprobantes se corrigen y se envía de nuevo.
create or replace function public.observar_rendicion_fondo(p_id uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  f public.fondos_rendir;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Solo administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_motivo)), 0) < 10 then raise exception 'Escriba qué hay que corregir (al menos 10 letras).'; end if;
  select * into f from public.fondos_rendir where id = p_id for update;
  if f.id is null then raise exception 'No existe ese fondo.'; end if;
  if f.estado <> 'en_revision' then raise exception 'Solo se observa una rendición en revisión.'; end if;
  update public.fondos_rendir
     set estado = 'entregado', observacion = btrim(p_motivo), devolucion_monto = 0, devolucion_cuenta_id = null,
         devolucion_medio = null, devolucion_fecha = null, reintegro = 0, enviado_por = null, enviado_en = null
   where id = p_id;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('fondo', p_id, 'observar_rendicion', jsonb_build_object('motivo', btrim(p_motivo)));
end $$;

-- Aprobar la rendición: otra persona que quien la envió. El fondo se cierra; la devolución entra al libro por revisar.
create or replace function public.aprobar_rendicion_fondo(p_id uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  f    public.fondos_rendir;
  v_op uuid;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Revisan administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  select * into f from public.fondos_rendir where id = p_id for update;
  if f.id is null then raise exception 'No existe ese fondo.'; end if;
  if f.estado <> 'en_revision' then raise exception 'Esta rendición no está en revisión.'; end if;
  if f.enviado_por = auth.uid() then raise exception 'La rendición la revisa otra persona, no quien la envió.'; end if;
  if f.devolucion_monto > 0 then
    v_op := public.tesoreria_hecho_modulo('fondos', 'devolucion:' || f.id, 'entra', f.devolucion_cuenta_id, f.devolucion_fecha,
              f.devolucion_monto, public.concepto_sistema('devolucion_fondo'), f.centro_id, f.tercero_id, f.numero,
              left('Devolución del fondo ' || f.numero, 500), 'por_revisar', 0::smallint, f.enviado_por, null);
  end if;
  update public.fondos_rendir
     set estado = 'cerrado', devolucion_operacion_id = v_op, revisado_por = auth.uid(), revisado_en = now(),
         cerrado_por = auth.uid(), cerrado_en = now()
   where id = p_id;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('fondo', p_id, 'aprobar_rendicion', jsonb_build_object('devolucion', f.devolucion_monto, 'reintegro', f.reintegro, 'libro', v_op));
end $$;

-- Pagar el reintegro (gastó de más). p_datos: {fondo_id, cuenta_id, medio, fecha, referencia?}
create or replace function public.pagar_reintegro_fondo(p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  f       public.fondos_rendir;
  v_cta   public.cuentas_bancarias;
  v_medio text := p_datos ->> 'medio';
  v_fecha date := nullif(p_datos ->> 'fecha', '')::date;
  v_op    uuid;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Pagan administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  select * into f from public.fondos_rendir where id = nullif(p_datos ->> 'fondo_id', '')::uuid for update;
  if f.id is null then raise exception 'No existe ese fondo.'; end if;
  if f.estado <> 'cerrado' or f.reintegro <= 0 then raise exception 'Este fondo no tiene un reintegro aprobado.'; end if;
  if f.reintegro_operacion_id is not null then raise exception 'El reintegro de % ya se pagó.', f.numero; end if;
  if v_medio is null or v_medio not in ('transferencia', 'cheque', 'efectivo', 'qr', 'deposito') then raise exception 'Elija cómo se paga.'; end if;
  perform public.tesoreria_validar_fecha(v_fecha);
  v_cta := public.tesoreria_cuenta_activa(nullif(p_datos ->> 'cuenta_id', '')::uuid);
  if v_cta.moneda <> f.moneda then raise exception 'El fondo es en %: el reintegro sale de una cuenta o caja en esa moneda.', f.moneda; end if;
  perform public.tesoreria_validar_cuenta_modulo(v_cta.id, v_cta.moneda, v_medio);
  v_op := public.tesoreria_hecho_modulo('fondos', 'reintegro:' || f.id, 'sale', v_cta.id, v_fecha, f.reintegro,
            public.concepto_sistema('fondo_por_rendir'), f.centro_id, f.tercero_id,
            coalesce(nullif(btrim(p_datos ->> 'referencia'), ''), f.numero),
            left('Reintegro del fondo ' || f.numero || ' (gastó de más)', 500), 'por_revisar', 0::smallint, auth.uid(), null);
  update public.fondos_rendir set reintegro_operacion_id = v_op where id = f.id;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('fondo', f.id, 'pagar_reintegro', jsonb_build_object('monto', f.reintegro, 'cuenta', v_cta.banco, 'libro', v_op));
  return v_op;
end $$;

-- ---------------------------------------------------------------------------
-- 6 · Caja chica: gastos
-- ---------------------------------------------------------------------------
-- p_datos: {clave, caja_id, fecha, descripcion, tipo_doc, concepto_id, centro_id?, monto, foto_ruta?}
create or replace function public.registrar_gasto_caja(p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_clave text := nullif(btrim(p_datos ->> 'clave'), '');
  c       public.cuentas_bancarias;
  k       public.conceptos_financieros;
  v_cfg   jsonb := public.tesoreria_caja_chica_config();
  v_fec   date := nullif(p_datos ->> 'fecha', '')::date;
  v_txt   text := nullif(btrim(p_datos ->> 'descripcion'), '');
  v_doc   text := coalesce(nullif(p_datos ->> 'tipo_doc', ''), 'factura');
  v_m     numeric := round(nullif(p_datos ->> 'monto', '')::numeric, 2);
  v_ruta  text := nullif(p_datos ->> 'foto_ruta', '');
  v_cen   uuid;
  v_eq    numeric;
  v_disp  numeric;
  v_id    uuid;
  v_op    uuid;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Registran gastos de caja administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  if v_clave is null or length(v_clave) < 8 then raise exception 'Falta la clave del formulario. Vuelva a abrir la página.'; end if;
  select id into v_id from public.caja_chica_gastos where lote = v_clave;
  if v_id is not null then return v_id; end if;
  c := public.caja_chica_valida(nullif(p_datos ->> 'caja_id', '')::uuid);
  perform 1 from public.cuentas_bancarias where id = c.id for update;
  perform public.tesoreria_validar_fecha(v_fec);
  if v_txt is null or length(v_txt) < 3 then raise exception 'Escriba en qué se gastó (por ejemplo «Ferretería Sucre · Fac. 552»).'; end if;
  if v_doc not in ('factura', 'recibo', 'sin_documento') then raise exception 'Elija el tipo de comprobante.'; end if;
  if v_m is null or v_m <= 0 then raise exception 'Escriba el monto del gasto.'; end if;
  if v_ruta is not null and v_ruta !~ '^fon/' then raise exception 'La foto no es válida.'; end if;
  v_eq := public.tesoreria_equivalente_bs(v_m, c.moneda, v_fec);
  if v_eq > (v_cfg ->> 'tope_gasto')::numeric then
    raise exception 'El tope por gasto de caja chica es Bs %: más que eso se registra en Por pagar.',
      to_char((v_cfg ->> 'tope_gasto')::numeric, 'FM999G999G990');
  end if;
  k := public.fondos_concepto_gasto(nullif(p_datos ->> 'concepto_id', '')::uuid);
  v_cen := public.fondos_centro(nullif(p_datos ->> 'centro_id', '')::uuid, k.pide_centro);
  v_disp := public.caja_efectivo_previsto(c.id);
  if v_m > v_disp then
    raise exception 'En la caja «%» debería haber %: no alcanza para este gasto. Rinda y reponga primero.',
      c.banco, to_char(v_disp, 'FM999G999G990D00');
  end if;
  insert into public.caja_chica_gastos (caja_id, fecha, descripcion, tipo_doc, concepto_id, centro_id, monto, foto_ruta, lote,
                                        estado, observacion)
  values (c.id, v_fec, v_txt, v_doc, k.id, v_cen, v_m, v_ruta, v_clave,
          case when v_ruta is null then 'observado' else 'registrado' end,
          case when v_ruta is null then 'Falta la foto del comprobante.' end)
  returning id into v_id;
  v_op := public.tesoreria_hecho_modulo('fondos', 'gasto:' || v_id, 'sale', c.id, v_fec, v_m, k.id, v_cen, null, null,
            left('Caja chica · ' || v_txt, 500), 'por_revisar', 0::smallint, auth.uid(), null);
  update public.caja_chica_gastos set operacion_id = v_op where id = v_id;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('caja_chica', v_id, 'gasto', jsonb_build_object('caja', c.banco, 'monto', v_m, 'concepto', k.nombre, 'sin_foto', v_ruta is null));
  return v_id;
end $$;

-- Corregir un gasto que no está rendido: foto, descripción, concepto y centro (estos dos, si el libro no lo confirmó).
-- p_datos: {id, descripcion?, tipo_doc?, concepto_id?, centro_id?, foto_ruta?}
create or replace function public.corregir_gasto_caja(p_datos jsonb)
returns void language plpgsql security definer
set search_path = public as $$
declare
  g      public.caja_chica_gastos;
  o      public.tesoreria_operaciones;
  k      public.conceptos_financieros;
  v_ruta text := nullif(p_datos ->> 'foto_ruta', '');
  v_cen  uuid;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Solo administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  select * into g from public.caja_chica_gastos where id = nullif(p_datos ->> 'id', '')::uuid for update;
  if g.id is null then raise exception 'No existe ese gasto.'; end if;
  if g.estado not in ('registrado', 'observado') then raise exception 'Este gasto ya está rendido o anulado.'; end if;
  if g.rendicion_id is not null then raise exception 'El gasto está en una rendición en revisión: espere la revisión.'; end if;
  if v_ruta is not null and v_ruta !~ '^fon/' then raise exception 'La foto no es válida.'; end if;
  k := public.fondos_concepto_gasto(coalesce(nullif(p_datos ->> 'concepto_id', '')::uuid, g.concepto_id));
  v_cen := public.fondos_centro(case when p_datos ? 'centro_id' then nullif(p_datos ->> 'centro_id', '')::uuid else g.centro_id end, k.pide_centro);
  if k.id <> g.concepto_id or v_cen is distinct from g.centro_id then
    select * into o from public.tesoreria_operaciones where id = g.operacion_id;
    if o.id is not null and o.estado <> 'por_revisar' then
      raise exception 'El libro ya confirmó este gasto: el concepto se cambia en Tesorería → Por revisar.';
    end if;
    update public.tesoreria_movimientos set concepto_id = k.id, centro_id = v_cen where operacion_id = g.operacion_id;
  end if;
  update public.caja_chica_gastos
     set descripcion = coalesce(nullif(btrim(p_datos ->> 'descripcion'), ''), descripcion),
         tipo_doc = coalesce(nullif(p_datos ->> 'tipo_doc', ''), tipo_doc),
         concepto_id = k.id, centro_id = v_cen,
         foto_ruta = coalesce(v_ruta, foto_ruta),
         estado = case when coalesce(v_ruta, foto_ruta) is not null then 'registrado' else 'observado' end,
         observacion = case when coalesce(v_ruta, foto_ruta) is not null then null else coalesce(observacion, 'Falta la foto del comprobante.') end
   where id = g.id;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('caja_chica', g.id, 'corregir', p_datos - 'id');
end $$;

-- Observar un gasto (falta respaldo, no corresponde…): espera y no entra a la reposición.
create or replace function public.observar_gasto_caja(p_id uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  g public.caja_chica_gastos;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Solo administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_motivo)), 0) < 10 then raise exception 'Escriba qué hay que corregir (al menos 10 letras).'; end if;
  select * into g from public.caja_chica_gastos where id = p_id for update;
  if g.id is null then raise exception 'No existe ese gasto.'; end if;
  if g.estado <> 'registrado' or g.rendicion_id is not null then raise exception 'Solo se observa un gasto registrado que no está en una rendición.'; end if;
  update public.caja_chica_gastos set estado = 'observado', observacion = btrim(p_motivo) where id = p_id;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('caja_chica', p_id, 'observar', jsonb_build_object('motivo', btrim(p_motivo)));
end $$;

-- Anular un gasto mal registrado (no rendido): el libro se corrige solo.
create or replace function public.anular_gasto_caja(p_id uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  g public.caja_chica_gastos;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Solo administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_motivo)), 0) < 10 then raise exception 'Escriba el motivo (al menos 10 letras).'; end if;
  select * into g from public.caja_chica_gastos where id = p_id for update;
  if g.id is null then raise exception 'No existe ese gasto.'; end if;
  if g.estado not in ('registrado', 'observado') or g.rendicion_id is not null then
    raise exception 'Solo se anula un gasto que no está rendido ni en una rendición.';
  end if;
  if not public.configura_tesoreria() and g.registrado_por is distinct from auth.uid() then
    raise exception 'Anulan administración o gerencia (o quien lo registró).' using errcode = '42501';
  end if;
  update public.caja_chica_gastos set estado = 'anulado', anulado_por = auth.uid(), anulado_en = now(), motivo_anulacion = btrim(p_motivo)
   where id = p_id;
  perform public.tesoreria_retirar_modulo('fondos', 'gasto:' || g.id, 'Gasto de caja chica anulado: ' || btrim(p_motivo));
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('caja_chica', p_id, 'anular', jsonb_build_object('motivo', btrim(p_motivo), 'monto', g.monto));
end $$;

-- ---------------------------------------------------------------------------
-- 7 · Caja chica: rendición y reposición
-- ---------------------------------------------------------------------------
-- Junta los gastos con comprobante que no están rendidos; la reposición saldrá del banco elegido.
-- p_datos: {caja_id, banco_id}
create or replace function public.enviar_rendicion_caja(p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  c     public.cuentas_bancarias;
  b     public.cuentas_bancarias;
  v_tot numeric;
  v_n   integer;
  v_des date;
  v_has date;
  v_id  uuid;
  v_num text;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Envían rendiciones administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  c := public.caja_chica_valida(nullif(p_datos ->> 'caja_id', '')::uuid);
  perform 1 from public.cuentas_bancarias where id = c.id for update;
  b := public.tesoreria_cuenta_activa(nullif(p_datos ->> 'banco_id', '')::uuid);
  if b.clase <> 'banco' then raise exception 'La reposición sale de un banco, no de la caja «%».', b.banco; end if;
  if b.moneda <> c.moneda then raise exception 'La caja es en %: la reposición sale de un banco en esa moneda.', c.moneda; end if;
  if exists (select 1 from public.caja_chica_rendiciones where caja_id = c.id and estado = 'en_revision') then
    raise exception 'La caja «%» ya tiene una rendición en revisión.', c.banco;
  end if;
  select coalesce(sum(monto), 0), count(*), min(fecha), max(fecha) into v_tot, v_n, v_des, v_has
    from public.caja_chica_gastos where caja_id = c.id and estado = 'registrado' and rendicion_id is null;
  if v_n = 0 then raise exception 'No hay gastos con comprobante para rendir en «%».', c.banco; end if;
  v_num := 'RCC-' || to_char(public.tesoreria_hoy(), 'YYYY') || '-' || lpad(nextval('public.caja_chica_rendiciones_numero_seq')::text, 4, '0');
  insert into public.caja_chica_rendiciones (numero, caja_id, banco_id, desde, hasta, total, gastos)
  values (v_num, c.id, b.id, v_des, v_has, v_tot, v_n) returning id into v_id;
  update public.caja_chica_gastos set rendicion_id = v_id
   where caja_id = c.id and estado = 'registrado' and rendicion_id is null;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('caja_chica', v_id, 'enviar_rendicion', jsonb_build_object('numero', v_num, 'caja', c.banco, 'total', v_tot, 'gastos', v_n));
  return v_id;
end $$;

-- Devolver la rendición (algo no cuadra): los gastos quedan libres para corregirlos y rendirlos de nuevo.
create or replace function public.devolver_rendicion_caja(p_id uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  r public.caja_chica_rendiciones;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Solo administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_motivo)), 0) < 10 then raise exception 'Escriba qué hay que corregir (al menos 10 letras).'; end if;
  select * into r from public.caja_chica_rendiciones where id = p_id for update;
  if r.id is null then raise exception 'No existe esa rendición.'; end if;
  if r.estado <> 'en_revision' then raise exception 'Esta rendición ya no está en revisión.'; end if;
  update public.caja_chica_gastos set rendicion_id = null where rendicion_id = p_id and estado = 'registrado';
  update public.caja_chica_rendiciones set estado = 'devuelta', motivo = btrim(p_motivo), revisado_por = auth.uid(), revisado_en = now()
   where id = p_id;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('caja_chica', p_id, 'devolver_rendicion', jsonb_build_object('motivo', btrim(p_motivo)));
end $$;

-- Aprobar: otra persona que quien la envió y que no registró sus gastos. Los gastos quedan confirmados en el libro y la
-- reposición (banco → caja) queda por revisar.
create or replace function public.aprobar_rendicion_caja(p_id uuid)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  r     public.caja_chica_rendiciones;
  c     public.cuentas_bancarias;
  v_hoy date := public.tesoreria_hoy();
  v_op  uuid;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Revisan administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  select * into r from public.caja_chica_rendiciones where id = p_id for update;
  if r.id is null then raise exception 'No existe esa rendición.'; end if;
  if r.estado <> 'en_revision' then raise exception 'Esta rendición ya no está en revisión.'; end if;
  if r.enviado_por = auth.uid() then raise exception 'La rendición la revisa otra persona, no quien la envió.'; end if;
  if exists (select 1 from public.caja_chica_gastos where rendicion_id = p_id and registrado_por = auth.uid()) then
    raise exception 'Usted registró gastos de esta rendición: la revisa otra persona.';
  end if;
  select * into c from public.cuentas_bancarias where id = r.caja_id;
  perform public.tesoreria_cuenta_activa(r.banco_id);
  -- Los gastos quedan confirmados en el libro (los que nadie confirmó antes).
  update public.tesoreria_operaciones o
     set estado = 'confirmado', revisado_por = auth.uid(), revisado_en = now()
    from public.caja_chica_gastos g
   where g.rendicion_id = p_id and o.id = g.operacion_id and o.estado = 'por_revisar';
  perform public.tesoreria_revisar_cajas(g.operacion_id)
     from public.caja_chica_gastos g where g.rendicion_id = p_id and g.operacion_id is not null limit 1;
  update public.caja_chica_gastos set estado = 'rendido' where rendicion_id = p_id;
  v_op := public.tesoreria_transferencia_modulo('fondos', 'reposicion:' || r.id, r.banco_id, r.caja_id, v_hoy, r.total,
            r.numero, 'Reposición de la caja chica «' || c.banco || '» (' || r.gastos || ' gastos del '
              || to_char(r.desde, 'DD-MM') || ' al ' || to_char(r.hasta, 'DD-MM') || ')', r.enviado_por);
  update public.caja_chica_rendiciones set estado = 'aprobada', operacion_id = v_op, revisado_por = auth.uid(), revisado_en = now()
   where id = p_id;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('caja_chica', p_id, 'aprobar_rendicion', jsonb_build_object('total', r.total, 'libro', v_op));
  return v_op;
end $$;

-- ---------------------------------------------------------------------------
-- 8 · Consultas
-- ---------------------------------------------------------------------------
create or replace function public.fondos_rendir_lista()
returns table (fondo_id uuid, numero text, tercero_id uuid, custodio text, finalidad text, centro text, fecha date, rinde_hasta date,
               moneda text, monto numeric, gastado numeric, comprobantes integer, sin_foto integer, devolucion numeric, reintegro numeric,
               reintegro_pagado boolean, estado text, dias_atraso integer, cuenta text, medio text,
               aprobaciones_requeridas smallint, aprobaciones integer, requiere_propietario boolean, puedo_aprobar boolean,
               puedo_revisar boolean, observacion text, registrado_por text, enviado_por text, libro_numero text, libro_estado text,
               motivo_cierre text)
language plpgsql stable security definer
set search_path = public as $$
declare
  v_hoy date := public.tesoreria_hoy();
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Solo administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  return query
  with b as (
    select f.*,
           coalesce((select sum(g.monto) from public.fondos_rendir_gastos g where g.fondo_id = f.id), 0) as gas,
           (select count(*)::int from public.fondos_rendir_gastos g where g.fondo_id = f.id) as ncomp,
           (select count(*)::int from public.fondos_rendir_gastos g where g.fondo_id = f.id and g.foto_ruta is null) as nsin,
           (select count(*)::int from public.fondos_rendir_aprobaciones p where p.fondo_id = f.id) as aprs,
           exists (select 1 from public.fondos_rendir_aprobaciones p where p.fondo_id = f.id and p.usuario_id = auth.uid()) as yo
      from public.fondos_rendir f
     where f.estado in ('por_aprobar', 'entregado', 'en_revision')
        or (f.estado = 'cerrado' and f.reintegro > 0 and f.reintegro_operacion_id is null)
        or f.cerrado_en > now() - interval '90 days'
  )
  select b.id, b.numero, b.tercero_id, t.nombre, b.finalidad,
         case when k.id is not null then k.codigo || ' ' || k.nombre end,
         b.fecha, b.rinde_hasta, b.moneda, b.monto, b.gas, b.ncomp, b.nsin, b.devolucion_monto, b.reintegro,
         b.reintegro_operacion_id is not null, b.estado,
         case when b.estado = 'entregado' and b.rinde_hasta < v_hoy then v_hoy - b.rinde_hasta end,
         c.banco || case when c.ultimos4 is not null then ' ••••' || c.ultimos4 else '' end, b.medio,
         b.aprobaciones_requeridas, b.aprs, b.requiere_propietario,
         b.estado = 'por_aprobar' and public.configura_tesoreria() and b.registrado_por is distinct from auth.uid() and not b.yo,
         b.estado = 'en_revision' and b.enviado_por is distinct from auth.uid(),
         b.observacion, u.nombre, ue.nombre, o.numero, o.estado, b.motivo_cierre
    from b
    join public.terceros t on t.id = b.tercero_id
    join public.cuentas_bancarias c on c.id = b.cuenta_id
    left join public.centros_costo k on k.id = b.centro_id
    left join public.usuarios u on u.id = b.registrado_por
    left join public.usuarios ue on ue.id = b.enviado_por
    left join public.tesoreria_operaciones o on o.id = b.operacion_id
   order by case b.estado when 'en_revision' then 0 when 'por_aprobar' then 1 when 'entregado' then 2 else 3 end,
            b.rinde_hasta, b.numero;
end $$;

create or replace function public.fondo_gastos(p_fondo uuid)
returns table (id uuid, fecha date, comprobante text, tipo_doc text, concepto_id uuid, concepto text, centro_id uuid, centro text,
               monto numeric, foto_ruta text)
language plpgsql stable security definer
set search_path = public as $$
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Solo administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  return query
  select g.id, g.fecha, g.comprobante, g.tipo_doc, g.concepto_id, k.codigo || ' ' || k.nombre, g.centro_id,
         case when cc.id is not null then cc.codigo end, g.monto, g.foto_ruta
    from public.fondos_rendir_gastos g
    join public.conceptos_financieros k on k.id = g.concepto_id
    left join public.centros_costo cc on cc.id = g.centro_id
   where g.fondo_id = p_fondo
   order by g.fecha, g.registrado_en;
end $$;

-- Una fila por caja chica: efectivo, gastado sin reponer, observados, vencimiento de la rendición y la que está en revisión.
create or replace function public.cajas_chicas_resumen()
returns table (caja_id uuid, caja text, moneda text, planta text, custodio text, fondo_fijo numeric, saldo_confirmado numeric,
               efectivo_previsto numeric, gastado numeric, gastos integer, observados numeric, n_observados integer,
               primer_gasto date, vence date, dias_atraso integer, rendicion_id uuid, rendicion_numero text, rendicion_total numeric,
               rendicion_puedo_revisar boolean, ultimo_arqueo date, tope_gasto numeric, dias_rendicion integer)
language plpgsql stable security definer
set search_path = public as $$
declare
  v_hoy date := public.tesoreria_hoy();
  v_cfg jsonb := public.tesoreria_caja_chica_config();
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Solo administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  return query
  with g as (
    select x.caja_id,
           coalesce(sum(x.monto) filter (where x.estado = 'registrado' and x.rendicion_id is null), 0) as gas,
           count(*) filter (where x.estado = 'registrado' and x.rendicion_id is null)::int as ngas,
           coalesce(sum(x.monto) filter (where x.estado = 'observado'), 0) as obs,
           count(*) filter (where x.estado = 'observado')::int as nobs,
           min(x.fecha) filter (where x.estado in ('registrado', 'observado') and x.rendicion_id is null) as primero
      from public.caja_chica_gastos x
     group by x.caja_id
  )
  select c.id, c.banco, c.moneda, un.nombre, us.nombre, c.fondo_fijo, public.tesoreria_saldo_cuenta(c.id),
         public.caja_efectivo_previsto(c.id), coalesce(g.gas, 0), coalesce(g.ngas, 0), coalesce(g.obs, 0), coalesce(g.nobs, 0),
         g.primero, g.primero + (v_cfg ->> 'dias_rendicion')::int,
         case when g.primero + (v_cfg ->> 'dias_rendicion')::int < v_hoy then v_hoy - (g.primero + (v_cfg ->> 'dias_rendicion')::int) end,
         r.id, r.numero, r.total,
         r.id is not null and r.enviado_por is distinct from auth.uid()
           and not exists (select 1 from public.caja_chica_gastos y where y.rendicion_id = r.id and y.registrado_por = auth.uid()),
         (select max(a.fecha) from public.tesoreria_arqueos a where a.cuenta_id = c.id),
         (v_cfg ->> 'tope_gasto')::numeric, (v_cfg ->> 'dias_rendicion')::int
    from public.cuentas_bancarias c
    left join g on g.caja_id = c.id
    left join public.unidades_negocio un on un.id = c.unidad_id
    left join public.usuarios us on us.id = c.custodio_id
    left join public.caja_chica_rendiciones r on r.caja_id = c.id and r.estado = 'en_revision'
   where c.clase = 'caja' and c.fondo_fijo is not null and c.activa
   order by c.banco;
end $$;

-- Gastos de una caja: los que no están rendidos y los de los últimos 60 días.
create or replace function public.caja_chica_gastos_lista(p_caja uuid)
returns table (id uuid, fecha date, descripcion text, tipo_doc text, concepto_id uuid, concepto text, centro_id uuid, centro text,
               monto numeric, foto_ruta text, estado text, observacion text, rendicion text, libro_numero text, libro_estado text,
               registrado_por text)
language plpgsql stable security definer
set search_path = public as $$
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Solo administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  return query
  select g.id, g.fecha, g.descripcion, g.tipo_doc, g.concepto_id, k.codigo || ' ' || k.nombre, g.centro_id,
         case when cc.id is not null then cc.codigo end, g.monto, g.foto_ruta, g.estado, coalesce(g.observacion, g.motivo_anulacion),
         r.numero, o.numero, o.estado, u.nombre
    from public.caja_chica_gastos g
    join public.conceptos_financieros k on k.id = g.concepto_id
    left join public.centros_costo cc on cc.id = g.centro_id
    left join public.caja_chica_rendiciones r on r.id = g.rendicion_id
    left join public.tesoreria_operaciones o on o.id = g.operacion_id
    left join public.usuarios u on u.id = g.registrado_por
   where g.caja_id = p_caja
     and (g.estado in ('registrado', 'observado') or g.fecha >= public.tesoreria_hoy() - 60)
   order by (g.estado in ('registrado', 'observado')) desc, g.fecha desc, g.registrado_en desc;
end $$;

create or replace function public.caja_chica_rendiciones_lista(p_caja uuid)
returns table (id uuid, numero text, desde date, hasta date, total numeric, gastos integer, estado text, banco text,
               enviado_por text, enviado_en timestamptz, revisado_por text, motivo text, libro_numero text, libro_estado text)
language plpgsql stable security definer
set search_path = public as $$
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Solo administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  return query
  select r.id, r.numero, r.desde, r.hasta, r.total, r.gastos, r.estado,
         b.banco || case when b.ultimos4 is not null then ' ••••' || b.ultimos4 else '' end,
         ue.nombre, r.enviado_en, ur.nombre, r.motivo, o.numero, o.estado
    from public.caja_chica_rendiciones r
    join public.cuentas_bancarias b on b.id = r.banco_id
    left join public.usuarios ue on ue.id = r.enviado_por
    left join public.usuarios ur on ur.id = r.revisado_por
    left join public.tesoreria_operaciones o on o.id = r.operacion_id
   where r.caja_id = p_caja
   order by r.enviado_en desc
   limit 20;
end $$;

-- Tope por gasto y días para rendir (administración o gerencia).
create or replace function public.guardar_caja_chica_config(p_tope numeric, p_dias integer)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not public.configura_tesoreria() then
    raise exception 'Lo cambian administración o gerencia.' using errcode = '42501';
  end if;
  if p_tope is null or p_tope < 50 or p_tope > 5000 then raise exception 'Tope por gasto: entre Bs 50 y Bs 5.000.'; end if;
  if p_dias is null or p_dias not between 1 and 31 then raise exception 'Días para rendir: entre 1 y 31.'; end if;
  insert into public.configuracion (clave, valor)
  values ('tesoreria_caja_chica', jsonb_build_object('tope_gasto', round(p_tope, 2), 'dias_rendicion', p_dias))
  on conflict (clave) do update set valor = excluded.valor;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('control', gen_random_uuid(), 'caja_chica', jsonb_build_object('tope_gasto', p_tope, 'dias_rendicion', p_dias));
end $$;

-- Ruta para abrir en Tesorería un hecho que vino de Por pagar o de Fondos y caja chica.
create or replace function public.tesoreria_origenes(p_operaciones uuid[])
returns table (operacion_id uuid, origen text, ruta text, movimiento_id uuid, concepto_id uuid, centro_id uuid)
language plpgsql stable security definer
set search_path = public as $$
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Solo administración, gerencia y tesorería.' using errcode = '42501';
  end if;
  return query
  with o as (
    select x.id, x.origen, coalesce(x.origen_ref, r.origen_ref) as ref
      from public.tesoreria_operaciones x
      left join public.tesoreria_operaciones r on r.id = x.reversa_de
     where x.id = any (p_operaciones)
  ), e as (
    select o.id, o.origen, split_part(o.ref, ':', 1) as clase,
           case when split_part(o.ref, ':', 2) ~ '^[0-9a-f-]{36}$' then split_part(o.ref, ':', 2)::uuid end as ref_id
      from o
  )
  select e.id, e.origen,
         case
           when e.origen = 'acopio' then (select '/acopio/cuentas/' || p.proveedor_id || '?pago=' || p.id from public.pagos_acopio p where p.id = e.ref_id)
           when e.origen = 'estiba' and e.clase = 'pago' then (select '/almacen/estiba/cuadrilla/' || p.cuadrilla_id from public.pagos_estiba p where p.id = e.ref_id)
           when e.origen = 'estiba' and e.clase = 'anticipo' then (select '/almacen/estiba/cuadrilla/' || a.cuadrilla_id from public.anticipos_estiba a where a.id = e.ref_id)
           when e.origen = 'cobranzas' then (select '/cobranzas?ver=abonos&cliente=' || b.cliente_id from public.cxc_abonos b where b.id = e.ref_id)
           when e.origen = 'cxp' and e.clase = 'pago' then (select '/tesoreria/pagar/pagos#' || p.numero from public.cxp_pagos p where p.id = e.ref_id)
           when e.origen = 'cxp' and e.clase = 'anticipo' then (select '/tesoreria/anticipos#' || a.numero from public.cxp_anticipos a where a.id = e.ref_id)
           when e.origen = 'cxp' and e.clase = 'devolucion' then
             (select '/tesoreria/anticipos#' || a.numero from public.cxp_anticipo_devoluciones d join public.cxp_anticipos a on a.id = d.anticipo_id where d.id = e.ref_id)
           when e.origen = 'fondos' and e.clase in ('fondo', 'devolucion', 'reintegro') then
             (select '/tesoreria/fondos#' || f.numero from public.fondos_rendir f where f.id = e.ref_id)
           when e.origen = 'fondos' and e.clase = 'gasto' then
             (select '/tesoreria/caja-chica?caja=' || g.caja_id from public.caja_chica_gastos g where g.id = e.ref_id)
           when e.origen = 'fondos' and e.clase = 'reposicion' then
             (select '/tesoreria/caja-chica?caja=' || r.caja_id from public.caja_chica_rendiciones r where r.id = e.ref_id)
         end,
         (select m.id from public.tesoreria_movimientos m where m.operacion_id = e.id order by m.linea limit 1),
         (select m.concepto_id from public.tesoreria_movimientos m where m.operacion_id = e.id order by m.linea limit 1),
         (select m.centro_id from public.tesoreria_movimientos m where m.operacion_id = e.id order by m.linea limit 1)
    from e;
end $$;

-- ---------------------------------------------------------------------------
-- 9 · Permisos
-- ---------------------------------------------------------------------------
revoke all on function public.trg_tesoreria_origen_modulo(), public.tesoreria_caja_chica_config(), public.fondos_concepto_gasto(uuid), public.fondos_centro(uuid, boolean),
  public.caja_chica_valida(uuid), public.caja_efectivo_previsto(uuid),
  public.tesoreria_transferencia_modulo(text, text, uuid, uuid, date, numeric, text, text, uuid),
  public.fondo_atrasado_de(uuid), public.fondo_entregar(uuid)
  from public, anon, authenticated;
revoke execute on function public.registrar_fondo_rendir(jsonb), public.aprobar_fondo_rendir(uuid), public.rechazar_fondo_rendir(uuid, text),
  public.anular_fondo_rendir(uuid, text), public.guardar_gasto_fondo(jsonb), public.quitar_gasto_fondo(uuid),
  public.enviar_rendicion_fondo(jsonb), public.observar_rendicion_fondo(uuid, text), public.aprobar_rendicion_fondo(uuid),
  public.pagar_reintegro_fondo(jsonb), public.registrar_gasto_caja(jsonb), public.corregir_gasto_caja(jsonb),
  public.observar_gasto_caja(uuid, text), public.anular_gasto_caja(uuid, text), public.enviar_rendicion_caja(jsonb),
  public.devolver_rendicion_caja(uuid, text), public.aprobar_rendicion_caja(uuid), public.fondos_rendir_lista(),
  public.fondo_gastos(uuid), public.cajas_chicas_resumen(), public.caja_chica_gastos_lista(uuid),
  public.caja_chica_rendiciones_lista(uuid), public.guardar_caja_chica_config(numeric, integer), public.tesoreria_origenes(uuid[])
  from public, anon;
grant execute on function public.registrar_fondo_rendir(jsonb), public.aprobar_fondo_rendir(uuid), public.rechazar_fondo_rendir(uuid, text),
  public.anular_fondo_rendir(uuid, text), public.guardar_gasto_fondo(jsonb), public.quitar_gasto_fondo(uuid),
  public.enviar_rendicion_fondo(jsonb), public.observar_rendicion_fondo(uuid, text), public.aprobar_rendicion_fondo(uuid),
  public.pagar_reintegro_fondo(jsonb), public.registrar_gasto_caja(jsonb), public.corregir_gasto_caja(jsonb),
  public.observar_gasto_caja(uuid, text), public.anular_gasto_caja(uuid, text), public.enviar_rendicion_caja(jsonb),
  public.devolver_rendicion_caja(uuid, text), public.aprobar_rendicion_caja(uuid), public.fondos_rendir_lista(),
  public.fondo_gastos(uuid), public.cajas_chicas_resumen(), public.caja_chica_gastos_lista(uuid),
  public.caja_chica_rendiciones_lista(uuid), public.guardar_caja_chica_config(numeric, integer), public.tesoreria_origenes(uuid[])
  to authenticated;

-- =============================================================================
-- ERP financiero · E2a: libro de tesorería (diseño E2 aprobado por Ronald el 2026-12-13,
-- «Aprobar y programar E2a»; lienzo Subframe «ERP - Tesorería»)
--
--  * Un HECHO (tesoreria_operaciones) tiene una o más LÍNEAS (tesoreria_movimientos), cada una en una
--    cuenta o caja: entra o sale, monto positivo en la moneda de la cuenta, concepto y centro de costo.
--  * Tipos de hecho: movimiento manual (cobro o pago que no viene de otro módulo), transferencia entre
--    cuentas propias (misma moneda o cambio de moneda, comisión aparte) y reversa (corrige un hecho
--    confirmado: nada se borra).
--  * El saldo de una cuenta se calcula: saldo inicial al corte + entradas − salidas de hechos confirmados
--    (o anulados junto con su reversa) con fecha en el banco. Lo que espera revisión o aprobación se
--    muestra aparte y no suma.
--  * Separación de funciones: quien registra no revisa ni aprueba lo suyo. Una salida (o transferencia)
--    desde Bs 1.000 equivalentes la aprueba administración o gerencia; desde Bs 20.000, dos personas
--    distintas; desde Bs 100.000, una de ellas el propietario. Los límites viven en configuracion
--    (tesoreria_limites) y los cambia administración o gerencia.
--  * Fondos en tránsito: la entrada de una transferencia que llega otro día queda sin fecha en el banco
--    (no suma en ninguna cuenta) hasta marcar «Llegó». Pasada la fecha esperada se muestra «Demorada».
--  * Una caja no queda en negativo al confirmar una salida.
--  * Un mismo registro enviado dos veces (clave del formulario) devuelve el mismo hecho; un mismo
--    comprobante no se registra dos veces.
--  * La conexión con Cobranzas, acopio y estiba es E2b (después de K1): origen y origen_ref ya quedan
--    listos para ese uso (un evento por efecto).
--
-- Rango de migraciones reservado para el ERP: 202802xx.
-- Reversión: supabase/revertir/20280202000100_erp_e2a_libro.sql (se detiene si ya hay hechos en el libro).
-- =============================================================================
set search_path = public, extensions;

-- ---------------------------------------------------------------------------
-- Bitácora: nuevas entidades
-- ---------------------------------------------------------------------------
alter table public.tesoreria_bitacora drop constraint tesoreria_bitacora_entidad_check;
alter table public.tesoreria_bitacora add constraint tesoreria_bitacora_entidad_check
  check (entidad in ('corte', 'unidad', 'centro', 'concepto', 'tercero', 'cuenta', 'saldo', 'operacion', 'limites'));

-- ---------------------------------------------------------------------------
-- Conceptos que usa el sistema (no dependen del nombre, que se puede cambiar)
-- ---------------------------------------------------------------------------
alter table public.conceptos_financieros add column clave_sistema text unique
  check (clave_sistema is null or clave_sistema ~ '^[a-z_]{3,40}$');
update public.conceptos_financieros set clave_sistema = 'transferencia_propia' where nombre = 'Transferencia entre cuentas propias';
update public.conceptos_financieros set clave_sistema = 'cambio_moneda' where nombre = 'Compra o venta de dólares';
update public.conceptos_financieros set clave_sistema = 'fondos_transito' where nombre = 'Fondos en tránsito';
update public.conceptos_financieros set clave_sistema = 'comision_bancaria' where nombre = 'Comisiones bancarias';

create or replace function public.concepto_sistema(p_clave text)
returns uuid language plpgsql stable security definer
set search_path = public as $$
declare
  v uuid;
begin
  select id into v from public.conceptos_financieros where clave_sistema = p_clave;
  if v is null then raise exception 'Falta el concepto del sistema «%». Revise Tesorería → Conceptos.', p_clave; end if;
  return v;
end $$;

-- ---------------------------------------------------------------------------
-- Límites de aprobación y propietario
-- ---------------------------------------------------------------------------
insert into public.configuracion (clave, valor) values
  ('tesoreria_limites', '{"una_aprobacion": 1000, "dos_aprobaciones": 20000, "propietario": 100000}'::jsonb),
  ('tesoreria_propietarios', '[]'::jsonb)
on conflict (clave) do nothing;

create or replace function public.tesoreria_hoy()
returns date language sql stable
set search_path = public as $$
  select (now() at time zone 'America/La_Paz')::date
$$;

create or replace function public.tesoreria_limites()
returns jsonb language sql stable security definer
set search_path = public as $$
  select coalesce((select valor from public.configuracion where clave = 'tesoreria_limites'),
                  '{"una_aprobacion": 1000, "dos_aprobaciones": 20000, "propietario": 100000}'::jsonb)
$$;

-- Propietario: quien figure en tesoreria_propietarios; si la lista está vacía, gerencia.
create or replace function public.es_propietario_tesoreria()
returns boolean language sql stable security definer
set search_path = public as $$
  select case
    when jsonb_array_length(coalesce((select valor from public.configuracion where clave = 'tesoreria_propietarios'), '[]'::jsonb)) = 0
      then public.tiene_perfil('gerencia')
    else coalesce((select valor from public.configuracion where clave = 'tesoreria_propietarios'), '[]'::jsonb) ? auth.uid()::text
  end
$$;

-- Bs equivalentes de un monto, al tipo de cambio de referencia del día.
create or replace function public.tesoreria_equivalente_bs(p_monto numeric, p_moneda text, p_fecha date)
returns numeric language sql stable security definer
set search_path = public as $$
  select round(case when p_moneda = 'USD' then p_monto * public.tipo_cambio_del_dia(p_fecha) else p_monto end, 2)
$$;

-- p_datos: {una_aprobacion, dos_aprobaciones, propietario, propietarios?: [uuid]}
create or replace function public.guardar_limites_tesoreria(p_datos jsonb)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_uno  numeric := (p_datos ->> 'una_aprobacion')::numeric;
  v_dos  numeric := (p_datos ->> 'dos_aprobaciones')::numeric;
  v_pro  numeric := (p_datos ->> 'propietario')::numeric;
  v_ant  jsonb := public.tesoreria_limites();
  v_per  jsonb := p_datos -> 'propietarios';
  v_id   text;
begin
  if not public.configura_tesoreria() then
    raise exception 'Los límites los cambian administración o gerencia.' using errcode = '42501';
  end if;
  if v_uno is null or v_dos is null or v_pro is null or v_uno < 0 or not (v_uno <= v_dos and v_dos <= v_pro) then
    raise exception 'Los límites van de menor a mayor: una aprobación ≤ dos aprobaciones ≤ propietario.';
  end if;
  insert into public.configuracion (clave, valor, actualizado_en)
  values ('tesoreria_limites', jsonb_build_object('una_aprobacion', v_uno, 'dos_aprobaciones', v_dos, 'propietario', v_pro), now())
  on conflict (clave) do update set valor = excluded.valor, actualizado_en = now();
  if v_per is not null then
    if jsonb_typeof(v_per) <> 'array' then raise exception 'Elija las personas propietarias.'; end if;
    for v_id in select jsonb_array_elements_text(v_per) loop
      if not exists (select 1 from public.usuarios where id::text = v_id and activo) then
        raise exception 'Una de las personas propietarias no es un usuario activo.';
      end if;
    end loop;
    insert into public.configuracion (clave, valor, actualizado_en) values ('tesoreria_propietarios', v_per, now())
    on conflict (clave) do update set valor = excluded.valor, actualizado_en = now();
  end if;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('limites', '00000000-0000-0000-0000-000000000000', 'cambiar', jsonb_build_object('nuevo', p_datos, 'anterior', v_ant));
end $$;

-- ---------------------------------------------------------------------------
-- Tablas del libro
-- ---------------------------------------------------------------------------
create sequence public.tesoreria_operaciones_numero_seq;

create table public.tesoreria_operaciones (
  id                       uuid primary key default gen_random_uuid(),
  numero                   text not null unique,
  tipo                     text not null check (tipo in ('movimiento', 'transferencia', 'reversa')),
  origen                   text not null default 'manual' check (origen in ('manual', 'cobranzas', 'acopio', 'estiba', 'fletes', 'cxp')),
  -- Identificador del evento de origen (o la clave del formulario): un evento, un hecho.
  origen_ref               text check (origen_ref is null or length(origen_ref) between 1 and 120),
  fecha                    date not null,
  estado                   text not null check (estado in ('por_aprobar', 'por_revisar', 'confirmado', 'rechazado', 'anulado')),
  tercero_id               uuid references public.terceros (id) on delete restrict,
  referencia               text check (referencia is null or length(referencia) <= 120),
  nota                     text check (nota is null or length(nota) <= 500),
  comprobante_ruta         text check (comprobante_ruta is null or comprobante_ruta ~ '^mov/'),
  comprobante_sha256       text check (comprobante_sha256 is null or comprobante_sha256 ~ '^[0-9a-f]{64}$'),
  equivalente_bs           numeric(16, 2) not null check (equivalente_bs >= 0),
  tc_referencia            numeric(8, 4),
  aprobaciones_requeridas  smallint not null default 0 check (aprobaciones_requeridas between 0 and 2),
  requiere_propietario     boolean not null default false,
  registrado_por           uuid default auth.uid() references public.usuarios (id) on delete set null,
  registrado_en            timestamptz not null default now(),
  revisado_por             uuid references public.usuarios (id) on delete set null,
  revisado_en              timestamptz,
  rechazado_por            uuid references public.usuarios (id) on delete set null,
  rechazado_en             timestamptz,
  motivo_rechazo           text,
  reversa_de               uuid unique references public.tesoreria_operaciones (id) on delete restrict,
  anulado_por              uuid references public.usuarios (id) on delete set null,
  anulado_en               timestamptz,
  motivo_anulacion         text,
  check ((tipo = 'reversa') = (reversa_de is not null)),
  check (estado <> 'rechazado' or motivo_rechazo is not null),
  check (estado <> 'anulado' or motivo_anulacion is not null),
  check (not requiere_propietario or aprobaciones_requeridas = 2)
);
create unique index tesoreria_operaciones_origen on public.tesoreria_operaciones (origen, origen_ref) where origen_ref is not null;
create unique index tesoreria_operaciones_comprobante on public.tesoreria_operaciones (comprobante_sha256)
  where comprobante_sha256 is not null and estado not in ('rechazado', 'anulado');
create index tesoreria_operaciones_estado_idx on public.tesoreria_operaciones (estado, fecha);
comment on table public.tesoreria_operaciones is
  'Libro de tesorería: un hecho (movimiento, transferencia o reversa) con sus líneas por cuenta. Nada se borra: '
  'un error se corrige con una reversa unida al original. Solo suman los hechos confirmados.';

create table public.tesoreria_movimientos (
  id              uuid primary key default gen_random_uuid(),
  operacion_id    uuid not null references public.tesoreria_operaciones (id) on delete restrict,
  linea           smallint not null check (linea between 1 and 20),
  cuenta_id       uuid not null references public.cuentas_bancarias (id) on delete restrict,
  direccion       text not null check (direccion in ('entra', 'sale')),
  monto           numeric(14, 2) not null check (monto > 0),
  moneda          text not null check (moneda in ('USD', 'BOB')),
  concepto_id     uuid not null references public.conceptos_financieros (id) on delete restrict,
  centro_id       uuid references public.centros_costo (id) on delete restrict,
  -- Fecha en el banco o caja. Vacía = en tránsito: todavía no suma.
  fecha_valor     date,
  fecha_esperada  date,
  -- Tránsito que no llegó (se revirtió): no tiene efecto.
  anulado         boolean not null default false,
  llegada_por     uuid references public.usuarios (id) on delete set null,
  llegada_en      timestamptz,
  unique (operacion_id, linea),
  check (fecha_valor is not null or fecha_esperada is not null),
  check (not anulado or fecha_valor is null)
);
create index tesoreria_movimientos_cuenta_idx on public.tesoreria_movimientos (cuenta_id, fecha_valor);
create index tesoreria_movimientos_transito_idx on public.tesoreria_movimientos (fecha_esperada) where fecha_valor is null and not anulado;
comment on table public.tesoreria_movimientos is
  'Líneas del libro: cada una entra o sale de una cuenta, en su moneda. Sin fecha en el banco = fondos en tránsito.';

create table public.tesoreria_aprobaciones (
  operacion_id  uuid not null references public.tesoreria_operaciones (id) on delete restrict,
  usuario_id    uuid not null references public.usuarios (id) on delete restrict,
  propietario   boolean not null default false,
  en            timestamptz not null default now(),
  primary key (operacion_id, usuario_id)
);

alter table public.tesoreria_operaciones enable row level security;
alter table public.tesoreria_movimientos enable row level security;
alter table public.tesoreria_aprobaciones enable row level security;
create policy tesoreria_operaciones_leer on public.tesoreria_operaciones for select to authenticated using (public.gestiona_tesoreria());
create policy tesoreria_movimientos_leer on public.tesoreria_movimientos for select to authenticated using (public.gestiona_tesoreria());
create policy tesoreria_aprobaciones_leer on public.tesoreria_aprobaciones for select to authenticated using (public.gestiona_tesoreria());
revoke all on public.tesoreria_operaciones, public.tesoreria_movimientos, public.tesoreria_aprobaciones from anon;
revoke insert, update, delete, truncate on public.tesoreria_operaciones, public.tesoreria_movimientos, public.tesoreria_aprobaciones from authenticated;
revoke all on sequence public.tesoreria_operaciones_numero_seq from public, anon, authenticated;

-- Una cuenta con movimientos no cambia de moneda (se crea otra cuenta).
create or replace function public.trg_cuenta_moneda_libro()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  if new.moneda is distinct from old.moneda and exists (select 1 from public.tesoreria_movimientos where cuenta_id = old.id) then
    raise exception 'Esta cuenta ya tiene movimientos en el libro: no se cambia su moneda. Cree otra cuenta.';
  end if;
  return new;
end $$;
create trigger cuenta_moneda_libro before update of moneda on public.cuentas_bancarias
  for each row execute function public.trg_cuenta_moneda_libro();

-- ---------------------------------------------------------------------------
-- Comprobantes (almacenamiento privado «tesoreria», carpeta mov/)
-- ---------------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('tesoreria', 'tesoreria', false, 10485760, array['application/pdf', 'image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do nothing;
create policy tesoreria_archivo_leer on storage.objects for select to authenticated
  using (bucket_id = 'tesoreria' and public.gestiona_tesoreria());
create policy tesoreria_archivo_subir on storage.objects for insert to authenticated
  with check (bucket_id = 'tesoreria' and split_part(name, '/', 1) = 'mov' and public.gestiona_tesoreria());

-- ---------------------------------------------------------------------------
-- Funciones internas
-- ---------------------------------------------------------------------------
create or replace function public.tesoreria_nuevo_numero(p_tipo text)
returns text language sql volatile security definer
set search_path = public as $$
  select case p_tipo when 'transferencia' then 'TRF' when 'reversa' then 'REV' else 'MOV' end
         || '-' || lpad(nextval('public.tesoreria_operaciones_numero_seq')::text, 5, '0')
$$;

-- Saldo confirmado de una cuenta (hasta una fecha, inclusive). Sin saldo inicial cuenta desde cero.
create or replace function public.tesoreria_saldo_cuenta(p_cuenta uuid, p_hasta date default null)
returns numeric language sql stable security definer
set search_path = public as $$
  select coalesce((select monto from public.saldos_apertura where cuenta_id = p_cuenta and vigente), 0)
       + coalesce((select sum(case m.direccion when 'entra' then m.monto else -m.monto end)
                     from public.tesoreria_movimientos m
                     join public.tesoreria_operaciones o on o.id = m.operacion_id
                    where m.cuenta_id = p_cuenta and m.fecha_valor is not null and not m.anulado
                      and o.estado in ('confirmado', 'anulado')
                      and (p_hasta is null or m.fecha_valor <= p_hasta)), 0)
$$;

-- Al confirmar: ninguna caja de las líneas que salen queda en negativo.
create or replace function public.tesoreria_revisar_cajas(p_operacion uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  r record;
begin
  for r in select distinct c.id, c.banco, c.moneda from public.tesoreria_movimientos m
             join public.cuentas_bancarias c on c.id = m.cuenta_id
            where m.operacion_id = p_operacion and m.direccion = 'sale' and c.clase = 'caja' loop
    if public.tesoreria_saldo_cuenta(r.id) < 0 then
      raise exception 'La caja «%» quedaría en negativo (% %). Revise el arqueo o registre primero la reposición.',
        r.banco, case r.moneda when 'USD' then 'USD' else 'Bs' end, to_char(public.tesoreria_saldo_cuenta(r.id), 'FM999G999G990D00');
    end if;
  end loop;
end $$;

-- Cuántas aprobaciones pide una salida de p_equivalente Bs.
create or replace function public.tesoreria_niveles(p_equivalente numeric, out aprobaciones smallint, out propietario boolean)
language plpgsql stable security definer
set search_path = public as $$
declare
  l jsonb := public.tesoreria_limites();
begin
  aprobaciones := case when p_equivalente >= (l ->> 'dos_aprobaciones')::numeric then 2
                       when p_equivalente >= (l ->> 'una_aprobacion')::numeric then 1 else 0 end;
  propietario := p_equivalente >= (l ->> 'propietario')::numeric;
end $$;

-- Valida una cuenta activa y devuelve su fila.
create or replace function public.tesoreria_cuenta_activa(p_cuenta uuid)
returns public.cuentas_bancarias language plpgsql stable security definer
set search_path = public as $$
declare
  c public.cuentas_bancarias;
begin
  select * into c from public.cuentas_bancarias where id = p_cuenta;
  if c.id is null then raise exception 'Elija la cuenta o caja.'; end if;
  if not c.activa then raise exception 'La cuenta «%» está inactiva.', c.banco; end if;
  return c;
end $$;

-- Valida la fecha de un hecho: después del corte y no en el futuro.
create or replace function public.tesoreria_validar_fecha(p_fecha date)
returns void language plpgsql stable security definer
set search_path = public as $$
declare
  v_cor date := public.tesoreria_fecha_corte();
begin
  if p_fecha is null then raise exception 'Escriba la fecha en el banco o caja.'; end if;
  if v_cor is not null and p_fecha <= v_cor then
    raise exception 'La fecha debe ser posterior al corte (%): lo anterior va en el saldo inicial.', to_char(v_cor, 'DD-MM-YYYY');
  end if;
  if p_fecha > public.tesoreria_hoy() then raise exception 'La fecha no puede ser futura.'; end if;
end $$;

-- ---------------------------------------------------------------------------
-- Registrar
-- ---------------------------------------------------------------------------
-- Cobro o pago manual. p_datos: {clave?, direccion (entra|sale), cuenta_id, fecha, monto, tercero_id?,
--   concepto_id, centro_id?, referencia?, nota?, comprobante_ruta?, comprobante_sha256?}
create or replace function public.registrar_movimiento_tesoreria(p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_clave  text := nullif(btrim(p_datos ->> 'clave'), '');
  v_dir    text := p_datos ->> 'direccion';
  v_fecha  date := nullif(p_datos ->> 'fecha', '')::date;
  v_monto  numeric := round(nullif(p_datos ->> 'monto', '')::numeric, 2);
  v_ter    uuid := nullif(p_datos ->> 'tercero_id', '')::uuid;
  v_con    public.conceptos_financieros;
  v_cen    uuid := nullif(p_datos ->> 'centro_id', '')::uuid;
  v_ref    text := nullif(btrim(p_datos ->> 'referencia'), '');
  v_ruta   text := nullif(p_datos ->> 'comprobante_ruta', '');
  v_sha    text := nullif(p_datos ->> 'comprobante_sha256', '');
  c        public.cuentas_bancarias;
  v_eq     numeric;
  v_niv    record;
  v_id     uuid;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'El libro lo llevan administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  if v_clave is not null then
    select id into v_id from public.tesoreria_operaciones where origen = 'manual' and origen_ref = v_clave;
    if v_id is not null then return v_id; end if;
  end if;
  if v_dir not in ('entra', 'sale') then raise exception 'Elija si entra o sale dinero.'; end if;
  c := public.tesoreria_cuenta_activa(nullif(p_datos ->> 'cuenta_id', '')::uuid);
  perform public.tesoreria_validar_fecha(v_fecha);
  if v_monto is null or v_monto <= 0 then raise exception 'Escriba un monto mayor a cero.'; end if;
  select * into v_con from public.conceptos_financieros where id = nullif(p_datos ->> 'concepto_id', '')::uuid;
  if v_con.id is null or not v_con.activo then raise exception 'Elija el concepto.'; end if;
  if v_con.tipo = 'neutro' then
    raise exception 'Un movimiento entre cuentas propias se registra como transferencia, no como cobro o pago.';
  end if;
  if (v_dir = 'entra') <> (v_con.tipo = 'ingreso') then
    raise exception 'El concepto «%» es de %: no corresponde a dinero que %.', v_con.nombre,
      case v_con.tipo when 'ingreso' then 'ingreso' else 'egreso' end, case v_dir when 'entra' then 'entra' else 'sale' end;
  end if;
  if v_con.pide_centro and v_cen is null then raise exception 'Elija el centro de costo.'; end if;
  if v_cen is not null and not exists (select 1 from public.centros_costo where id = v_cen and activo) then
    raise exception 'El centro de costo elegido no está activo.';
  end if;
  if v_ter is not null and not exists (select 1 from public.terceros where id = v_ter and fusionado_en is null) then
    raise exception 'El tercero elegido no existe (o se unió a otro).';
  end if;
  if v_ref is null and v_ruta is null then
    raise exception 'Anote la referencia (n.º de transacción, recibo o factura) o adjunte el comprobante.';
  end if;
  if v_ruta is not null and v_sha is null then raise exception 'No se pudo leer el comprobante. Vuelva a adjuntarlo.'; end if;
  if v_sha is not null and exists (select 1 from public.tesoreria_operaciones where comprobante_sha256 = v_sha and estado not in ('rechazado', 'anulado')) then
    raise exception 'Ese comprobante ya está registrado en el libro.';
  end if;

  v_eq := public.tesoreria_equivalente_bs(v_monto, c.moneda, v_fecha);
  if v_dir = 'sale' then
    select * into v_niv from public.tesoreria_niveles(v_eq);
  else
    select 0::smallint as aprobaciones, false as propietario into v_niv;
  end if;

  insert into public.tesoreria_operaciones (numero, tipo, origen, origen_ref, fecha, estado, tercero_id, referencia, nota,
                                            comprobante_ruta, comprobante_sha256, equivalente_bs, tc_referencia,
                                            aprobaciones_requeridas, requiere_propietario)
  values (public.tesoreria_nuevo_numero('movimiento'), 'movimiento', 'manual', v_clave, v_fecha,
          case when v_niv.aprobaciones > 0 then 'por_aprobar' else 'por_revisar' end, v_ter, v_ref,
          nullif(btrim(p_datos ->> 'nota'), ''), v_ruta, v_sha, v_eq,
          case when c.moneda = 'USD' then public.tipo_cambio_del_dia(v_fecha) end, v_niv.aprobaciones, v_niv.propietario)
  returning id into v_id;
  insert into public.tesoreria_movimientos (operacion_id, linea, cuenta_id, direccion, monto, moneda, concepto_id, centro_id, fecha_valor)
  values (v_id, 1, c.id, v_dir, v_monto, c.moneda, v_con.id, v_cen, v_fecha);
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('operacion', v_id, 'registrar', p_datos - 'clave' - 'comprobante_sha256');
  return v_id;
exception when unique_violation then
  if v_clave is not null then
    select id into v_id from public.tesoreria_operaciones where origen = 'manual' and origen_ref = v_clave;
    if v_id is not null then return v_id; end if;
  end if;
  raise exception 'Ese comprobante ya está registrado en el libro.';
end $$;

-- Transferencia entre cuentas propias. p_datos: {clave?, cuenta_origen, cuenta_destino, fecha, monto (lo que sale),
--   tc? (Bs por USD, si cambia la moneda), confirmar_tc?, comision?, comision_en? (origen|destino), comision_centro_id?,
--   fecha_esperada? (si llega otro día), referencia?, nota?, comprobante_ruta?, comprobante_sha256?}
create or replace function public.registrar_transferencia_tesoreria(p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_clave  text := nullif(btrim(p_datos ->> 'clave'), '');
  v_fecha  date := nullif(p_datos ->> 'fecha', '')::date;
  v_monto  numeric := round(nullif(p_datos ->> 'monto', '')::numeric, 2);
  v_tc     numeric := nullif(p_datos ->> 'tc', '')::numeric;
  v_com    numeric := round(nullif(p_datos ->> 'comision', '')::numeric, 2);
  v_com_en text := coalesce(nullif(p_datos ->> 'comision_en', ''), 'origen');
  v_com_cc uuid := nullif(p_datos ->> 'comision_centro_id', '')::uuid;
  v_esp    date := nullif(p_datos ->> 'fecha_esperada', '')::date;
  v_ruta   text := nullif(p_datos ->> 'comprobante_ruta', '');
  v_sha    text := nullif(p_datos ->> 'comprobante_sha256', '');
  a        public.cuentas_bancarias;
  b        public.cuentas_bancarias;
  v_recibe numeric;
  v_ref_tc numeric;
  v_conc   uuid;
  v_eq     numeric;
  v_niv    record;
  v_id     uuid;
  v_cc     public.cuentas_bancarias;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'El libro lo llevan administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  if v_clave is not null then
    select id into v_id from public.tesoreria_operaciones where origen = 'manual' and origen_ref = v_clave;
    if v_id is not null then return v_id; end if;
  end if;
  a := public.tesoreria_cuenta_activa(nullif(p_datos ->> 'cuenta_origen', '')::uuid);
  b := public.tesoreria_cuenta_activa(nullif(p_datos ->> 'cuenta_destino', '')::uuid);
  if a.id = b.id then raise exception 'Elija dos cuentas distintas.'; end if;
  perform public.tesoreria_validar_fecha(v_fecha);
  if v_monto is null or v_monto <= 0 then raise exception 'Escriba el monto que sale, mayor a cero.'; end if;

  if a.moneda = b.moneda then
    v_tc := null;
    v_recibe := v_monto;
    v_conc := public.concepto_sistema('transferencia_propia');
  else
    if v_tc is null or v_tc <= 0 then raise exception 'Escriba el tipo de cambio pactado (Bs por dólar).'; end if;
    if v_tc < 1 then
      raise exception 'El tipo de cambio % parece invertido: se escribe en Bs por dólar (por ejemplo 12,05).', v_tc;
    end if;
    v_ref_tc := public.tipo_cambio_del_dia(v_fecha);
    if abs(v_tc - v_ref_tc) / v_ref_tc > 0.03 and coalesce((p_datos ->> 'confirmar_tc')::boolean, false) is false then
      raise exception 'El tipo de cambio % se aleja más de 3 %% del de referencia del día (%). Si es correcto, marque «Confirmo el tipo de cambio».',
        v_tc, round(v_ref_tc, 4);
    end if;
    v_recibe := round(case when a.moneda = 'USD' then v_monto * v_tc else v_monto / v_tc end, 2);
    if v_recibe <= 0 then raise exception 'El monto recibido sale en cero: revise el monto y el tipo de cambio.'; end if;
    v_conc := public.concepto_sistema('cambio_moneda');
  end if;

  if v_esp is not null and v_esp <= v_fecha then v_esp := null; end if;
  if v_esp is not null and v_esp > v_fecha + 30 then raise exception 'La llegada esperada no puede pasar de 30 días.'; end if;

  if v_com is not null and v_com < 0 then raise exception 'La comisión no puede ser negativa.'; end if;
  if v_com = 0 then v_com := null; end if;
  if v_com is not null then
    if v_com_en not in ('origen', 'destino') then raise exception 'Elija de qué cuenta se cobró la comisión.'; end if;
    v_cc := case v_com_en when 'origen' then a else b end;
    if v_com_cc is null then select id into v_com_cc from public.centros_costo where codigo = 'ADM-001' and activo; end if;
    if v_com_cc is null or not exists (select 1 from public.centros_costo where id = v_com_cc and activo) then
      raise exception 'Elija el centro de costo de la comisión.';
    end if;
  end if;
  if v_sha is not null and exists (select 1 from public.tesoreria_operaciones where comprobante_sha256 = v_sha and estado not in ('rechazado', 'anulado')) then
    raise exception 'Ese comprobante ya está registrado en el libro.';
  end if;
  if v_ruta is not null and v_sha is null then raise exception 'No se pudo leer el comprobante. Vuelva a adjuntarlo.'; end if;

  v_eq := public.tesoreria_equivalente_bs(v_monto, a.moneda, v_fecha);
  select * into v_niv from public.tesoreria_niveles(v_eq);

  insert into public.tesoreria_operaciones (numero, tipo, origen, origen_ref, fecha, estado, referencia, nota,
                                            comprobante_ruta, comprobante_sha256, equivalente_bs, tc_referencia,
                                            aprobaciones_requeridas, requiere_propietario)
  values (public.tesoreria_nuevo_numero('transferencia'), 'transferencia', 'manual', v_clave, v_fecha,
          case when v_niv.aprobaciones > 0 then 'por_aprobar' else 'por_revisar' end,
          nullif(btrim(p_datos ->> 'referencia'), ''), nullif(btrim(p_datos ->> 'nota'), ''), v_ruta, v_sha, v_eq,
          coalesce(v_tc, case when a.moneda = 'USD' then public.tipo_cambio_del_dia(v_fecha) end),
          v_niv.aprobaciones, v_niv.propietario)
  returning id into v_id;
  insert into public.tesoreria_movimientos (operacion_id, linea, cuenta_id, direccion, monto, moneda, concepto_id, fecha_valor)
  values (v_id, 1, a.id, 'sale', v_monto, a.moneda, v_conc, v_fecha);
  insert into public.tesoreria_movimientos (operacion_id, linea, cuenta_id, direccion, monto, moneda, concepto_id, fecha_valor, fecha_esperada)
  values (v_id, 2, b.id, 'entra', v_recibe, b.moneda, v_conc, case when v_esp is null then v_fecha end, v_esp);
  if v_com is not null then
    insert into public.tesoreria_movimientos (operacion_id, linea, cuenta_id, direccion, monto, moneda, concepto_id, centro_id, fecha_valor)
    values (v_id, 3, v_cc.id, 'sale', v_com, v_cc.moneda, public.concepto_sistema('comision_bancaria'), v_com_cc, v_fecha);
  end if;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('operacion', v_id, 'registrar', (p_datos - 'clave' - 'comprobante_sha256') || jsonb_build_object('recibe', v_recibe));
  return v_id;
exception when unique_violation then
  if v_clave is not null then
    select id into v_id from public.tesoreria_operaciones where origen = 'manual' and origen_ref = v_clave;
    if v_id is not null then return v_id; end if;
  end if;
  raise exception 'Ese comprobante ya está registrado en el libro.';
end $$;

-- ---------------------------------------------------------------------------
-- Revisar, aprobar, rechazar
-- ---------------------------------------------------------------------------
-- «Coincide con el comprobante»: otra persona que la que registró. El hecho queda confirmado y suma.
create or replace function public.revisar_operacion_tesoreria(p_id uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  o public.tesoreria_operaciones;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Revisan administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  select * into o from public.tesoreria_operaciones where id = p_id for update;
  if o.id is null then raise exception 'No existe ese movimiento.'; end if;
  if o.estado = 'por_aprobar' then raise exception 'Este movimiento espera aprobación, no revisión.'; end if;
  if o.estado <> 'por_revisar' then raise exception 'Este movimiento ya no espera revisión.'; end if;
  if o.registrado_por = auth.uid() then raise exception 'Lo revisa otra persona, no quien lo registró.'; end if;
  update public.tesoreria_operaciones set estado = 'confirmado', revisado_por = auth.uid(), revisado_en = now() where id = p_id;
  perform public.tesoreria_revisar_cajas(p_id);
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion) values ('operacion', p_id, 'revisar');
end $$;

-- Aprobación independiente (administración o gerencia). Con las aprobaciones completas, queda confirmado.
create or replace function public.aprobar_operacion_tesoreria(p_id uuid)
returns text language plpgsql security definer
set search_path = public as $$
declare
  o        public.tesoreria_operaciones;
  v_prop   boolean := public.es_propietario_tesoreria();
  v_hay    integer;
  v_hayp   boolean;
begin
  if not public.configura_tesoreria() then
    raise exception 'Aprueban administración o gerencia.' using errcode = '42501';
  end if;
  select * into o from public.tesoreria_operaciones where id = p_id for update;
  if o.id is null then raise exception 'No existe ese movimiento.'; end if;
  if o.estado <> 'por_aprobar' then raise exception 'Este movimiento ya no espera aprobación.'; end if;
  if o.registrado_por = auth.uid() then raise exception 'No puede aprobar lo que usted registró.'; end if;
  if exists (select 1 from public.tesoreria_aprobaciones where operacion_id = p_id and usuario_id = auth.uid()) then
    raise exception 'Usted ya lo aprobó: falta otra persona.';
  end if;
  select count(*), coalesce(bool_or(propietario), false) into v_hay, v_hayp
    from public.tesoreria_aprobaciones where operacion_id = p_id;
  if o.requiere_propietario and v_hay = o.aprobaciones_requeridas - 1 and not v_hayp and not v_prop then
    raise exception 'Desde Bs % la última aprobación la da el propietario.',
      to_char((public.tesoreria_limites() ->> 'propietario')::numeric, 'FM999G999G990');
  end if;
  insert into public.tesoreria_aprobaciones (operacion_id, usuario_id, propietario) values (p_id, auth.uid(), v_prop);
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('operacion', p_id, 'aprobar', jsonb_build_object('propietario', v_prop, 'numero', v_hay + 1));
  if v_hay + 1 >= o.aprobaciones_requeridas then
    update public.tesoreria_operaciones set estado = 'confirmado', revisado_por = auth.uid(), revisado_en = now() where id = p_id;
    perform public.tesoreria_revisar_cajas(p_id);
    return 'confirmado';
  end if;
  return 'falta_otra';
end $$;

-- Devolver (por revisar) o rechazar (por aprobar), con motivo. No suma nunca; quien registró lo ve con el motivo.
create or replace function public.rechazar_operacion_tesoreria(p_id uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  o public.tesoreria_operaciones;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Solo administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_motivo)), 0) < 10 then raise exception 'Escriba el motivo (al menos 10 letras).'; end if;
  select * into o from public.tesoreria_operaciones where id = p_id for update;
  if o.id is null then raise exception 'No existe ese movimiento.'; end if;
  if o.estado not in ('por_aprobar', 'por_revisar') then raise exception 'Este movimiento ya no está pendiente.'; end if;
  if o.estado = 'por_aprobar' and not public.configura_tesoreria() and o.registrado_por is distinct from auth.uid() then
    raise exception 'Rechazan administración o gerencia (o quien lo registró, para retirarlo).' using errcode = '42501';
  end if;
  update public.tesoreria_operaciones
     set estado = 'rechazado', rechazado_por = auth.uid(), rechazado_en = now(), motivo_rechazo = btrim(p_motivo)
   where id = p_id;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('operacion', p_id, 'rechazar', jsonb_build_object('motivo', btrim(p_motivo), 'estado_anterior', o.estado));
end $$;

-- ---------------------------------------------------------------------------
-- Tránsito y reversa
-- ---------------------------------------------------------------------------
-- «Llegó»: la entrada en tránsito pasa a sumar desde la fecha en que se ve en el banco.
create or replace function public.marcar_llegada_tesoreria(p_movimiento uuid, p_fecha date)
returns void language plpgsql security definer
set search_path = public as $$
declare
  m public.tesoreria_movimientos;
  o public.tesoreria_operaciones;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Solo administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  select * into m from public.tesoreria_movimientos where id = p_movimiento for update;
  if m.id is null or m.fecha_valor is not null or m.anulado then raise exception 'Ese movimiento no está en tránsito.'; end if;
  select * into o from public.tesoreria_operaciones where id = m.operacion_id;
  if o.estado <> 'confirmado' then raise exception 'Primero debe aprobarse o revisarse la transferencia.'; end if;
  if p_fecha is null or p_fecha < o.fecha then raise exception 'La fecha de llegada no puede ser anterior a la salida.'; end if;
  if p_fecha > public.tesoreria_hoy() then raise exception 'La fecha de llegada no puede ser futura.'; end if;
  update public.tesoreria_movimientos set fecha_valor = p_fecha, llegada_por = auth.uid(), llegada_en = now() where id = p_movimiento;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('operacion', o.id, 'llego', jsonb_build_object('movimiento', p_movimiento, 'fecha', p_fecha, 'esperada', m.fecha_esperada));
end $$;

-- Anula un hecho confirmado con una reversa unida (administración o gerencia, con motivo). Lo que ya sumó se
-- devuelve con líneas al revés en p_fecha; lo que seguía en tránsito queda sin efecto. En una transferencia que no
-- llegó, p_conservar_comision deja la comisión (el banco la cobró igual).
create or replace function public.anular_operacion_tesoreria(p_id uuid, p_motivo text, p_fecha date default null,
                                                             p_conservar_comision boolean default false)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  o       public.tesoreria_operaciones;
  v_fecha date := coalesce(p_fecha, public.tesoreria_hoy());
  v_com   uuid := public.concepto_sistema('comision_bancaria');
  v_rev   uuid;
  v_n     smallint := 0;
  m       public.tesoreria_movimientos;
begin
  if not public.configura_tesoreria() then
    raise exception 'Anulan administración o gerencia.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_motivo)), 0) < 10 then raise exception 'Escriba el motivo (al menos 10 letras).'; end if;
  select * into o from public.tesoreria_operaciones where id = p_id for update;
  if o.id is null then raise exception 'No existe ese movimiento.'; end if;
  if o.tipo = 'reversa' then raise exception 'Una reversa no se anula: registre el movimiento correcto.'; end if;
  if o.estado in ('por_aprobar', 'por_revisar') then raise exception 'Todavía no suma: devuélvalo o recházelo en lugar de anularlo.'; end if;
  if o.estado <> 'confirmado' then raise exception 'Este movimiento ya no se puede anular.'; end if;
  perform public.tesoreria_validar_fecha(v_fecha);
  if v_fecha < o.fecha then raise exception 'La reversa no puede ser anterior al movimiento original.'; end if;

  insert into public.tesoreria_operaciones (numero, tipo, origen, fecha, estado, tercero_id, referencia, nota, equivalente_bs,
                                            tc_referencia, reversa_de, revisado_por, revisado_en)
  values (public.tesoreria_nuevo_numero('reversa'), 'reversa', o.origen, v_fecha, 'confirmado', o.tercero_id, o.numero,
          btrim(p_motivo), o.equivalente_bs, o.tc_referencia, o.id, auth.uid(), now())
  returning id into v_rev;
  for m in select * from public.tesoreria_movimientos where operacion_id = p_id order by linea loop
    continue when m.anulado or (p_conservar_comision and m.concepto_id = v_com);
    if m.fecha_valor is null then
      update public.tesoreria_movimientos set anulado = true where id = m.id;
    else
      v_n := v_n + 1;
      insert into public.tesoreria_movimientos (operacion_id, linea, cuenta_id, direccion, monto, moneda, concepto_id, centro_id, fecha_valor)
      values (v_rev, v_n, m.cuenta_id, case m.direccion when 'entra' then 'sale' else 'entra' end, m.monto, m.moneda,
              m.concepto_id, m.centro_id, greatest(v_fecha, m.fecha_valor));
    end if;
  end loop;
  update public.tesoreria_operaciones
     set estado = 'anulado', anulado_por = auth.uid(), anulado_en = now(), motivo_anulacion = btrim(p_motivo)
   where id = p_id;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('operacion', p_id, 'anular', jsonb_build_object('reversa', v_rev, 'motivo', btrim(p_motivo), 'conservar_comision', p_conservar_comision));
  return v_rev;
end $$;

-- ---------------------------------------------------------------------------
-- Lecturas para el panel
-- ---------------------------------------------------------------------------
-- Saldo de cada cuenta: inicial, confirmado (libro) y lo que espera (no suma).
create or replace function public.tesoreria_saldos()
returns table (cuenta_id uuid, moneda text, saldo_inicial numeric, entradas numeric, salidas numeric, saldo numeric,
               pendiente_entra numeric, pendiente_sale numeric, transito_entra numeric, ultimo_movimiento date)
language plpgsql stable security definer
set search_path = public as $$
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Solo administración, gerencia y tesorería.' using errcode = '42501';
  end if;
  return query
  select c.id, c.moneda, s.monto,
         coalesce(sum(m.monto) filter (where m.direccion = 'entra' and m.fecha_valor is not null and not m.anulado and o.estado in ('confirmado', 'anulado')), 0),
         coalesce(sum(m.monto) filter (where m.direccion = 'sale' and m.fecha_valor is not null and not m.anulado and o.estado in ('confirmado', 'anulado')), 0),
         coalesce(s.monto, 0)
           + coalesce(sum(case m.direccion when 'entra' then m.monto else -m.monto end)
                        filter (where m.fecha_valor is not null and not m.anulado and o.estado in ('confirmado', 'anulado')), 0),
         coalesce(sum(m.monto) filter (where m.direccion = 'entra' and o.estado in ('por_aprobar', 'por_revisar')), 0),
         coalesce(sum(m.monto) filter (where m.direccion = 'sale' and o.estado in ('por_aprobar', 'por_revisar')), 0),
         coalesce(sum(m.monto) filter (where m.direccion = 'entra' and m.fecha_valor is null and not m.anulado and o.estado = 'confirmado'), 0),
         max(m.fecha_valor) filter (where o.estado in ('confirmado', 'anulado'))
    from public.cuentas_bancarias c
    left join public.saldos_apertura s on s.cuenta_id = c.id and s.vigente
    left join public.tesoreria_movimientos m on m.cuenta_id = c.id
    left join public.tesoreria_operaciones o on o.id = m.operacion_id
   group by c.id, c.moneda, s.monto;
end $$;

-- Líneas del libro de una cuenta entre dos fechas (por fecha en el banco; el tránsito por la fecha esperada),
-- con el saldo confirmado al día anterior a p_desde para armar el saldo corrido.
create or replace function public.libro_cuenta(p_cuenta uuid, p_desde date, p_hasta date)
returns table (movimiento_id uuid, operacion_id uuid, numero text, tipo text, origen text, estado text, fecha date,
               fecha_valor date, fecha_esperada date, direccion text, monto numeric, moneda text, cuenta_texto text,
               concepto_codigo text, concepto_nombre text, centro_codigo text, tercero text, referencia text, nota text,
               contraparte text, tc numeric, anulado boolean, cuenta boolean, reversa_de_numero text, reversa_numero text,
               motivo text, registrado_por text, comprobante boolean, saldo_anterior numeric)
language plpgsql stable security definer
set search_path = public as $$
declare
  v_ant numeric;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Solo administración, gerencia y tesorería.' using errcode = '42501';
  end if;
  v_ant := public.tesoreria_saldo_cuenta(p_cuenta, p_desde - 1);
  return query
  select m.id, o.id, o.numero, o.tipo, o.origen, o.estado, o.fecha, m.fecha_valor, m.fecha_esperada, m.direccion, m.monto, m.moneda,
         c.banco, cf.codigo, cf.nombre, cc.codigo, t.nombre, o.referencia, o.nota,
         (select string_agg(c2.banco || ' · ' || case c2.moneda when 'USD' then 'USD' else 'Bs' end, ', ')
            from public.tesoreria_movimientos m2 join public.cuentas_bancarias c2 on c2.id = m2.cuenta_id
           where m2.operacion_id = o.id and m2.cuenta_id <> m.cuenta_id and m2.concepto_id = m.concepto_id),
         o.tc_referencia, m.anulado,
         (m.fecha_valor is not null and not m.anulado and o.estado in ('confirmado', 'anulado')),
         (select o2.numero from public.tesoreria_operaciones o2 where o2.id = o.reversa_de),
         (select o3.numero from public.tesoreria_operaciones o3 where o3.reversa_de = o.id),
         coalesce(o.motivo_rechazo, o.motivo_anulacion),
         (select u.nombre from public.usuarios u where u.id = o.registrado_por),
         o.comprobante_ruta is not null, v_ant
    from public.tesoreria_movimientos m
    join public.tesoreria_operaciones o on o.id = m.operacion_id
    join public.cuentas_bancarias c on c.id = m.cuenta_id
    join public.conceptos_financieros cf on cf.id = m.concepto_id
    left join public.centros_costo cc on cc.id = m.centro_id
    left join public.terceros t on t.id = o.tercero_id
   where m.cuenta_id = p_cuenta
     and coalesce(m.fecha_valor, m.fecha_esperada) between p_desde and p_hasta
   order by coalesce(m.fecha_valor, m.fecha_esperada), o.registrado_en, m.linea;
end $$;

-- Lo que espera a otra persona: por aprobar y por revisar, con lo que puede hacer quien consulta.
create or replace function public.tesoreria_pendientes()
returns table (operacion_id uuid, numero text, tipo text, estado text, fecha date, resumen text, detalle text,
               monto numeric, moneda text, direccion text, equivalente_bs numeric, registrado_por text, es_mio boolean,
               aprobaciones integer, aprobaciones_requeridas smallint, requiere_propietario boolean, aprobado_por text,
               puede_revisar boolean, puede_aprobar boolean, comprobante boolean, referencia text)
language plpgsql stable security definer
set search_path = public as $$
declare
  v_conf boolean := public.configura_tesoreria();
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Solo administración, gerencia y tesorería.' using errcode = '42501';
  end if;
  return query
  select o.id, o.numero, o.tipo, o.estado, o.fecha,
         case when o.tipo = 'transferencia' then
                (select c.banco || ' ' || case c.moneda when 'USD' then 'USD' else 'Bs' end from public.tesoreria_movimientos m join public.cuentas_bancarias c on c.id = m.cuenta_id where m.operacion_id = o.id and m.linea = 1)
                || ' → ' ||
                (select c.banco || ' ' || case c.moneda when 'USD' then 'USD' else 'Bs' end from public.tesoreria_movimientos m join public.cuentas_bancarias c on c.id = m.cuenta_id where m.operacion_id = o.id and m.linea = 2)
              else (select cf.nombre || ' · ' || cf.codigo || coalesce(' · ' || cc.codigo, '')
                      from public.tesoreria_movimientos m join public.conceptos_financieros cf on cf.id = m.concepto_id
                      left join public.centros_costo cc on cc.id = m.centro_id where m.operacion_id = o.id and m.linea = 1) end,
         concat_ws(' · ',
           (select c.banco || ' ' || case c.moneda when 'USD' then 'USD' else 'Bs' end from public.tesoreria_movimientos m join public.cuentas_bancarias c on c.id = m.cuenta_id where m.operacion_id = o.id and m.linea = 1 and o.tipo <> 'transferencia'),
           (select t.nombre from public.terceros t where t.id = o.tercero_id),
           o.referencia,
           case when o.tipo = 'transferencia' then
             (select to_char(m.monto, 'FM999G999G990D00') || ' ' || case m.moneda when 'USD' then 'USD' else 'Bs' end from public.tesoreria_movimientos m where m.operacion_id = o.id and m.linea = 2)
             || ' recibidos' end,
           case when (select m.fecha_esperada from public.tesoreria_movimientos m where m.operacion_id = o.id and m.linea = 2 and m.fecha_valor is null) is not null
                then 'llega ' || to_char((select m.fecha_esperada from public.tesoreria_movimientos m where m.operacion_id = o.id and m.linea = 2), 'DD-MM-YYYY') end),
         m1.monto, m1.moneda, m1.direccion, o.equivalente_bs,
         (select u.nombre from public.usuarios u where u.id = o.registrado_por),
         o.registrado_por = auth.uid(),
         (select count(*)::integer from public.tesoreria_aprobaciones a where a.operacion_id = o.id),
         o.aprobaciones_requeridas, o.requiere_propietario,
         (select string_agg(u.nombre, ', ' order by a.en) from public.tesoreria_aprobaciones a join public.usuarios u on u.id = a.usuario_id where a.operacion_id = o.id),
         o.estado = 'por_revisar' and o.registrado_por is distinct from auth.uid(),
         o.estado = 'por_aprobar' and v_conf and o.registrado_por is distinct from auth.uid()
           and not exists (select 1 from public.tesoreria_aprobaciones a where a.operacion_id = o.id and a.usuario_id = auth.uid()),
         o.comprobante_ruta is not null, o.referencia
    from public.tesoreria_operaciones o
    join public.tesoreria_movimientos m1 on m1.operacion_id = o.id and m1.linea = 1
   where o.estado in ('por_aprobar', 'por_revisar')
   order by o.fecha, o.registrado_en;
end $$;

-- Fondos en tránsito: entradas de transferencias que todavía no se ven en la cuenta de destino.
create or replace function public.tesoreria_transito()
returns table (movimiento_id uuid, operacion_id uuid, numero text, estado text, fecha date, fecha_esperada date,
               desde text, hacia text, monto_sale numeric, moneda_sale text, monto numeric, moneda text, tc numeric,
               dias_demora integer)
language plpgsql stable security definer
set search_path = public as $$
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Solo administración, gerencia y tesorería.' using errcode = '42501';
  end if;
  return query
  select m.id, o.id, o.numero, o.estado, o.fecha, m.fecha_esperada,
         (select c.banco || ' ' || case c.moneda when 'USD' then 'USD' else 'Bs' end from public.tesoreria_movimientos s join public.cuentas_bancarias c on c.id = s.cuenta_id where s.operacion_id = o.id and s.linea = 1),
         c.banco || ' ' || case c.moneda when 'USD' then 'USD' else 'Bs' end,
         (select s.monto from public.tesoreria_movimientos s where s.operacion_id = o.id and s.linea = 1),
         (select s.moneda from public.tesoreria_movimientos s where s.operacion_id = o.id and s.linea = 1),
         m.monto, m.moneda, case when o.tipo = 'transferencia' and (select s.moneda from public.tesoreria_movimientos s where s.operacion_id = o.id and s.linea = 1) <> m.moneda then o.tc_referencia end,
         greatest(public.tesoreria_hoy() - m.fecha_esperada, 0)
    from public.tesoreria_movimientos m
    join public.tesoreria_operaciones o on o.id = m.operacion_id
    join public.cuentas_bancarias c on c.id = m.cuenta_id
   where m.fecha_valor is null and not m.anulado and o.estado in ('por_aprobar', 'por_revisar', 'confirmado')
   order by m.fecha_esperada;
end $$;

-- ---------------------------------------------------------------------------
-- Permisos de las funciones
-- ---------------------------------------------------------------------------
revoke execute on function
  public.trg_cuenta_moneda_libro(), public.tesoreria_nuevo_numero(text), public.tesoreria_revisar_cajas(uuid),
  public.tesoreria_cuenta_activa(uuid), public.tesoreria_validar_fecha(date), public.tesoreria_saldo_cuenta(uuid, date),
  public.tesoreria_niveles(numeric), public.concepto_sistema(text), public.tesoreria_equivalente_bs(numeric, text, date)
from public, anon, authenticated;
revoke execute on function
  public.tesoreria_hoy(), public.tesoreria_limites(), public.es_propietario_tesoreria(),
  public.guardar_limites_tesoreria(jsonb), public.registrar_movimiento_tesoreria(jsonb),
  public.registrar_transferencia_tesoreria(jsonb), public.revisar_operacion_tesoreria(uuid),
  public.aprobar_operacion_tesoreria(uuid), public.rechazar_operacion_tesoreria(uuid, text),
  public.marcar_llegada_tesoreria(uuid, date), public.anular_operacion_tesoreria(uuid, text, date, boolean),
  public.tesoreria_saldos(), public.libro_cuenta(uuid, date, date), public.tesoreria_pendientes(), public.tesoreria_transito()
from public, anon;
grant execute on function
  public.tesoreria_hoy(), public.tesoreria_limites(), public.es_propietario_tesoreria(),
  public.guardar_limites_tesoreria(jsonb), public.registrar_movimiento_tesoreria(jsonb),
  public.registrar_transferencia_tesoreria(jsonb), public.revisar_operacion_tesoreria(uuid),
  public.aprobar_operacion_tesoreria(uuid), public.rechazar_operacion_tesoreria(uuid, text),
  public.marcar_llegada_tesoreria(uuid, date), public.anular_operacion_tesoreria(uuid, text, date, boolean),
  public.tesoreria_saldos(), public.libro_cuenta(uuid, date, date), public.tesoreria_pendientes(), public.tesoreria_transito()
to authenticated;

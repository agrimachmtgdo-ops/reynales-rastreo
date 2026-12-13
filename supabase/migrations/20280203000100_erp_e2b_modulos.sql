-- =============================================================================
-- ERP financiero · E2b: Cobranzas, Acopio y Estiba llegan solos al libro de tesorería
-- (diseño E2b aprobado por Ronald el 2026-12-13, «Aprobar y programar E2b»; lienzo Subframe «ERP - Tesorería»,
-- páginas «E2b por revisar desde los módulos» y «E2b de dónde sale el dinero en Acopio, Estiba y Cobranzas»)
--
--  * Cobranzas: un abono entra al libro cuando Tesorería lo confirma en el banco (ya lo revisó allí): queda
--    CONFIRMADO por el monto que entró. Si después se rechaza o se anula, el libro registra una reversa.
--    Los saldos iniciales de Cobranzas (origen saldo_inicial) no son dinero que se mueve: no entran.
--  * Acopio: cada pago o anticipo a un productor sale de la cuenta o caja elegida al registrarlo y queda
--    POR REVISAR. Un anticipo sin liquidación desde el límite de dos aprobaciones (Bs 20.000) queda POR APROBAR:
--    Gerencia o administración (no quien lo registró) da el visto bueno.
--  * Estiba: el pago de la semana y el anticipo salen de la cuenta o caja elegida y quedan POR REVISAR. Un anticipo
--    «por aprobar» en Estiba llega al libro solo cuando lo aprueban allí.
--  * Desde Tesorería no se devuelve ni se anula lo que viene de un módulo: se anula en el módulo y el libro se
--    corrige solo (lo pendiente queda sin efecto; lo confirmado, con una reversa unida al original).
--  * Efectivo sale o entra de una caja; transferencia, QR, depósito o cheque, de un banco; siempre en la moneda de
--    la cuenta. Lo fechado hasta el corte no entra (está en el saldo inicial). Lo que llegue sin cuenta se muestra
--    en «Pagos sin cuenta» para que Tesorería la asigne; mientras tanto no suma en ningún saldo.
--  * Conceptos automáticos (Tesorería los cambia al revisar): cliente de Bolivia = cobro de venta nacional, del
--    exterior = cobro de exportación (COM-001); acopio = materia prima maní (MON-003); estiba = estiba (LOG-001).
--
-- Rango de migraciones reservado para el ERP: 202802xx.
-- Reversión: supabase/revertir/20280203000100_erp_e2b_modulos.sql (se detiene si algún módulo ya llegó al libro
-- o ya tiene cuenta asignada).
-- =============================================================================
set search_path = public, extensions;

-- ---------------------------------------------------------------------------
-- Conceptos que usan los módulos (por clave, no por nombre)
-- ---------------------------------------------------------------------------
update public.conceptos_financieros set clave_sistema = 'cobro_exportacion' where nombre = 'Cobro de exportación' and clave_sistema is null;
update public.conceptos_financieros set clave_sistema = 'cobro_nacional' where nombre = 'Cobro de venta nacional' and clave_sistema is null;
update public.conceptos_financieros set clave_sistema = 'materia_prima_mani' where nombre = 'Materia prima: maní' and clave_sistema is null;
update public.conceptos_financieros set clave_sistema = 'estiba' where nombre = 'Estiba (cuadrillas)' and clave_sistema is null;
do $$
begin
  if (select count(*) from public.conceptos_financieros
       where clave_sistema in ('cobro_exportacion', 'cobro_nacional', 'materia_prima_mani', 'estiba')) <> 4 then
    raise exception 'Faltan conceptos (Cobro de exportación, Cobro de venta nacional, Materia prima: maní o Estiba (cuadrillas)): '
                    'revise Tesorería → Conceptos antes de aplicar E2b.';
  end if;
end $$;

-- Bitácora: asignar una cuenta a un pago que llegó sin ella.
alter table public.tesoreria_bitacora drop constraint tesoreria_bitacora_entidad_check;
alter table public.tesoreria_bitacora add constraint tesoreria_bitacora_entidad_check
  check (entidad in ('corte', 'unidad', 'centro', 'concepto', 'tercero', 'cuenta', 'saldo', 'operacion', 'limites', 'pago_modulo'));

-- ---------------------------------------------------------------------------
-- De qué cuenta o caja sale cada pago de Acopio y Estiba
-- ---------------------------------------------------------------------------
alter table public.pagos_acopio     add column cuenta_id uuid references public.cuentas_bancarias (id) on delete restrict;
alter table public.pagos_estiba     add column cuenta_id uuid references public.cuentas_bancarias (id) on delete restrict;
alter table public.anticipos_estiba add column cuenta_id uuid references public.cuentas_bancarias (id) on delete restrict;
comment on column public.pagos_acopio.cuenta_id is 'Cuenta o caja de la que salió el dinero (E2b): lleva el pago al libro de tesorería.';
comment on column public.pagos_estiba.cuenta_id is 'Cuenta o caja de la que salió el dinero (E2b): lleva el pago al libro de tesorería.';
comment on column public.anticipos_estiba.cuenta_id is 'Cuenta o caja de la que salió el dinero (E2b): lleva el anticipo al libro de tesorería.';

-- ---------------------------------------------------------------------------
-- Funciones internas
-- ---------------------------------------------------------------------------
-- La cuenta debe estar activa, en la moneda del pago, y ser caja para efectivo o banco para lo demás.
create or replace function public.tesoreria_validar_cuenta_modulo(p_cuenta uuid, p_moneda text, p_medio text)
returns void language plpgsql stable security definer
set search_path = public as $$
declare
  c public.cuentas_bancarias := public.tesoreria_cuenta_activa(p_cuenta);
begin
  if c.moneda <> p_moneda then
    raise exception 'La cuenta «%» es en %, y este pago es en %: elija una cuenta de la misma moneda.',
      c.banco, case c.moneda when 'USD' then 'dólares' else 'bolivianos' end, case p_moneda when 'USD' then 'dólares' else 'bolivianos' end;
  end if;
  if p_medio = 'efectivo' and c.clase <> 'caja' then
    raise exception 'Un pago en efectivo sale de una caja, no de «%».', c.banco;
  end if;
  if p_medio is distinct from 'efectivo' and c.clase <> 'banco' then
    raise exception 'Una transferencia, QR, depósito o cheque pasa por un banco, no por la caja «%».', c.banco;
  end if;
end $$;

-- Crea el hecho de un módulo (una línea). Un evento, un hecho: si ya existe, devuelve el mismo.
-- No crea nada si la fecha es hasta el corte (eso está en el saldo inicial) o si el monto es cero.
create or replace function public.tesoreria_hecho_modulo(
  p_origen text, p_ref text, p_direccion text, p_cuenta uuid, p_fecha date, p_monto numeric, p_concepto uuid,
  p_centro uuid, p_tercero uuid, p_referencia text, p_nota text, p_estado text, p_aprobaciones smallint,
  p_registrado uuid, p_revisado uuid)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_cor   date := public.tesoreria_fecha_corte();
  v_id    uuid;
  v_mon   text;
  v_monto numeric := round(p_monto, 2);
begin
  if p_cuenta is null or p_fecha is null or coalesce(v_monto, 0) <= 0 then return null; end if;
  if v_cor is not null and p_fecha <= v_cor then return null; end if;
  select id into v_id from public.tesoreria_operaciones where origen = p_origen and origen_ref = p_ref;
  if v_id is not null then return v_id; end if;
  select moneda into v_mon from public.cuentas_bancarias where id = p_cuenta;
  insert into public.tesoreria_operaciones (numero, tipo, origen, origen_ref, fecha, estado, tercero_id, referencia, nota,
                                            equivalente_bs, tc_referencia, aprobaciones_requeridas, registrado_por,
                                            revisado_por, revisado_en)
  values (public.tesoreria_nuevo_numero('movimiento'), 'movimiento', p_origen, p_ref, p_fecha, p_estado, p_tercero,
          left(nullif(btrim(p_referencia), ''), 120), left(nullif(btrim(p_nota), ''), 500),
          public.tesoreria_equivalente_bs(v_monto, v_mon, p_fecha),
          case when v_mon = 'USD' then public.tipo_cambio_del_dia(p_fecha) end, p_aprobaciones, p_registrado,
          case when p_estado = 'confirmado' then coalesce(p_revisado, auth.uid()) end,
          case when p_estado = 'confirmado' then now() end)
  returning id into v_id;
  insert into public.tesoreria_movimientos (operacion_id, linea, cuenta_id, direccion, monto, moneda, concepto_id, centro_id, fecha_valor)
  values (v_id, 1, p_cuenta, p_direccion, v_monto, v_mon, p_concepto, p_centro, p_fecha);
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('operacion', v_id, 'desde_modulo', jsonb_build_object('origen', p_origen, 'ref', p_ref, 'estado', p_estado));
  return v_id;
end $$;

-- El módulo anuló (o rechazó) su registro: lo pendiente queda sin efecto; lo confirmado se corrige con una reversa.
create or replace function public.tesoreria_retirar_modulo(p_origen text, p_ref text, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  o       public.tesoreria_operaciones;
  m       public.tesoreria_movimientos;
  v_mot   text := left(coalesce(nullif(btrim(p_motivo), ''), 'Anulado en el módulo de origen'), 500);
  v_fecha date;
  v_rev   uuid;
  v_n     smallint := 0;
begin
  select * into o from public.tesoreria_operaciones where origen = p_origen and origen_ref = p_ref for update;
  if o.id is null or o.estado in ('rechazado', 'anulado') then return; end if;
  perform set_config('tesoreria.desde_modulo', '1', true);
  if o.estado in ('por_revisar', 'por_aprobar') then
    update public.tesoreria_operaciones
       set estado = 'rechazado', rechazado_por = auth.uid(), rechazado_en = now(), motivo_rechazo = v_mot
     where id = o.id;
    insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
    values ('operacion', o.id, 'retirado_por_modulo', jsonb_build_object('motivo', v_mot, 'estado_anterior', o.estado));
  else
    v_fecha := greatest(public.tesoreria_hoy(), o.fecha);
    insert into public.tesoreria_operaciones (numero, tipo, origen, fecha, estado, tercero_id, referencia, nota, equivalente_bs,
                                              tc_referencia, reversa_de, revisado_por, revisado_en)
    values (public.tesoreria_nuevo_numero('reversa'), 'reversa', o.origen, v_fecha, 'confirmado', o.tercero_id, o.numero,
            v_mot, o.equivalente_bs, o.tc_referencia, o.id, auth.uid(), now())
    returning id into v_rev;
    for m in select * from public.tesoreria_movimientos where operacion_id = o.id order by linea loop
      continue when m.anulado;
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
       set estado = 'anulado', anulado_por = auth.uid(), anulado_en = now(), motivo_anulacion = v_mot
     where id = o.id;
    insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
    values ('operacion', o.id, 'retirado_por_modulo', jsonb_build_object('motivo', v_mot, 'reversa', v_rev));
  end if;
  perform set_config('tesoreria.desde_modulo', '', true);
end $$;

-- Centro de costo por código (null si no existe o está inactivo: el centro se completa al revisar).
create or replace function public.tesoreria_centro_codigo(p_codigo text)
returns uuid language sql stable security definer
set search_path = public as $$
  select id from public.centros_costo where codigo = p_codigo and activo
$$;

-- Cuántas aprobaciones pide un anticipo de acopio sin liquidación: una (visto bueno) desde el límite de dos.
create or replace function public.tesoreria_visto_bueno_acopio(p_monto numeric, p_moneda text, p_fecha date)
returns smallint language sql stable security definer
set search_path = public as $$
  select case when public.tesoreria_equivalente_bs(p_monto, p_moneda, p_fecha)
                   >= (public.tesoreria_limites() ->> 'dos_aprobaciones')::numeric then 1 else 0 end::smallint
$$;

-- ---------------------------------------------------------------------------
-- Lo que viene de un módulo no se devuelve ni se anula desde Tesorería
-- ---------------------------------------------------------------------------
create or replace function public.trg_tesoreria_origen_modulo()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  if old.origen <> 'manual' and old.tipo <> 'reversa' and new.estado in ('rechazado', 'anulado')
     and new.estado is distinct from old.estado
     and coalesce(current_setting('tesoreria.desde_modulo', true), '') <> '1' then
    raise exception 'Este movimiento viene de %: si está mal, anúlelo allí y el libro se corrige solo.',
      case old.origen when 'cobranzas' then 'Cobranzas' when 'acopio' then 'Acopio' when 'estiba' then 'Estiba' else old.origen end;
  end if;
  return new;
end $$;
create trigger tesoreria_origen_modulo before update of estado on public.tesoreria_operaciones
  for each row execute function public.trg_tesoreria_origen_modulo();

-- ---------------------------------------------------------------------------
-- Antes de guardar un pago: la cuenta elegida (del formulario) y su validación
-- ---------------------------------------------------------------------------
-- La cuenta llega por una variable de la transacción que fijan registrar_pago_acopio_libro,
-- registrar_pago_estiba_libro y registrar_anticipo_estiba_libro.
create or replace function public.tesoreria_cuenta_de_formulario()
returns uuid language sql stable security definer
set search_path = public as $$
  select nullif(current_setting('tesoreria.cuenta_pago', true), '')::uuid
$$;

create or replace function public.trg_pago_acopio_cuenta()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  if tg_op = 'INSERT' and new.cuenta_id is null then new.cuenta_id := public.tesoreria_cuenta_de_formulario(); end if;
  if new.cuenta_id is not null and (tg_op = 'INSERT' or new.cuenta_id is distinct from old.cuenta_id) then
    if tg_op = 'UPDATE' and old.cuenta_id is not null then raise exception 'Este pago ya tiene cuenta: no se cambia.'; end if;
    perform public.tesoreria_validar_cuenta_modulo(new.cuenta_id, new.moneda, new.medio);
  end if;
  return new;
end $$;
create trigger pago_acopio_cuenta before insert or update of cuenta_id on public.pagos_acopio
  for each row execute function public.trg_pago_acopio_cuenta();

create or replace function public.trg_pago_estiba_cuenta()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  if tg_op = 'INSERT' and new.cuenta_id is null then new.cuenta_id := public.tesoreria_cuenta_de_formulario(); end if;
  if new.cuenta_id is not null and (tg_op = 'INSERT' or new.cuenta_id is distinct from old.cuenta_id) then
    if tg_op = 'UPDATE' and old.cuenta_id is not null then raise exception 'Este pago ya tiene cuenta: no se cambia.'; end if;
    perform public.tesoreria_validar_cuenta_modulo(new.cuenta_id, 'BOB', coalesce(new.medio, 'efectivo'));
  end if;
  return new;
end $$;
create trigger pago_estiba_cuenta before insert or update of cuenta_id on public.pagos_estiba
  for each row execute function public.trg_pago_estiba_cuenta();

create or replace function public.trg_anticipo_estiba_cuenta()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  if tg_op = 'INSERT' and new.cuenta_id is null then new.cuenta_id := public.tesoreria_cuenta_de_formulario(); end if;
  if new.cuenta_id is not null and (tg_op = 'INSERT' or new.cuenta_id is distinct from old.cuenta_id) then
    if tg_op = 'UPDATE' and old.cuenta_id is not null then raise exception 'Este anticipo ya tiene cuenta: no se cambia.'; end if;
    perform public.tesoreria_validar_cuenta_modulo(new.cuenta_id, 'BOB', new.medio);
  end if;
  return new;
end $$;
create trigger anticipo_estiba_cuenta before insert or update of cuenta_id on public.anticipos_estiba
  for each row execute function public.trg_anticipo_estiba_cuenta();

-- ---------------------------------------------------------------------------
-- Después de guardar: el hecho en el libro (o su retiro)
-- ---------------------------------------------------------------------------
create or replace function public.trg_pago_acopio_libro()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  v_ref text := 'pago:' || new.id;
  v_monto numeric := new.monto_cts / 100.0;
  v_apr smallint;
begin
  if new.anulado_en is not null then
    if tg_op = 'UPDATE' and old.anulado_en is null then
      perform public.tesoreria_retirar_modulo('acopio', v_ref, 'Anulado en Acopio: ' || coalesce(new.anulado_motivo, 'sin motivo'));
    end if;
    return null;
  end if;
  if new.cuenta_id is null or (tg_op = 'UPDATE' and old.cuenta_id is not null) then return null; end if;
  v_apr := case when new.tipo = 'anticipo' then public.tesoreria_visto_bueno_acopio(v_monto, new.moneda, new.fecha) else 0 end;
  perform public.tesoreria_hecho_modulo(
    'acopio', v_ref, 'sale', new.cuenta_id, new.fecha, v_monto, public.concepto_sistema('materia_prima_mani'),
    public.tesoreria_centro_codigo('MON-003'), (select tercero_id from public.proveedores where id = new.proveedor_id),
    case new.tipo when 'anticipo' then 'Anticipo' else 'Pago' end || ' n.º ' || new.numero || coalesce(' · ' || new.referencia, ''),
    new.observaciones, case when v_apr > 0 then 'por_aprobar' else 'por_revisar' end, v_apr, new.registrado_por, null);
  return null;
end $$;
create trigger pago_acopio_libro after insert or update of cuenta_id, anulado_en on public.pagos_acopio
  for each row execute function public.trg_pago_acopio_libro();

create or replace function public.trg_pago_estiba_libro()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  v_ref text := 'pago:' || new.id;
begin
  if new.anulado_en is not null then
    if tg_op = 'UPDATE' and old.anulado_en is null then
      perform public.tesoreria_retirar_modulo('estiba', v_ref, 'Anulado en Estiba: ' || coalesce(new.motivo_anulacion, 'sin motivo'));
    end if;
    return null;
  end if;
  if new.cuenta_id is null or (tg_op = 'UPDATE' and old.cuenta_id is not null) then return null; end if;
  perform public.tesoreria_hecho_modulo(
    'estiba', v_ref, 'sale', new.cuenta_id, coalesce(new.fecha_pago, (new.pagada_en at time zone 'America/La_Paz')::date),
    new.total_bs, public.concepto_sistema('estiba'), public.tesoreria_centro_codigo('LOG-001'),
    (select tercero_id from public.cuadrillas where id = new.cuadrilla_id),
    'Recibo ' || coalesce(new.numero, 's/n') || ' · semana ' || to_char(new.semana, 'DD-MM') || coalesce(' · ' || new.referencia, ''),
    new.nota, 'por_revisar', 0::smallint, new.pagada_por, null);
  return null;
end $$;
create trigger pago_estiba_libro after insert or update of cuenta_id, anulado_en on public.pagos_estiba
  for each row execute function public.trg_pago_estiba_libro();

create or replace function public.trg_anticipo_estiba_libro()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  v_ref text := 'anticipo:' || new.id;
  v_vale boolean := new.anulado_en is null and (not coalesce(new.por_aprobar, false) or new.aprobado_en is not null);
  v_valia boolean;
begin
  if new.anulado_en is not null then
    if tg_op = 'UPDATE' and old.anulado_en is null then
      perform public.tesoreria_retirar_modulo('estiba', v_ref, 'Anulado en Estiba: ' || coalesce(new.motivo_anulacion, 'sin motivo'));
    end if;
    return null;
  end if;
  if not v_vale or new.cuenta_id is null then return null; end if;
  if tg_op = 'UPDATE' then
    v_valia := old.anulado_en is null and (not coalesce(old.por_aprobar, false) or old.aprobado_en is not null);
    if v_valia and old.cuenta_id is not null then return null; end if;
  end if;
  perform public.tesoreria_hecho_modulo(
    'estiba', v_ref, 'sale', new.cuenta_id, new.fecha, new.monto_bs, public.concepto_sistema('estiba'),
    public.tesoreria_centro_codigo('LOG-001'), (select tercero_id from public.cuadrillas where id = new.cuadrilla_id),
    'Anticipo ' || coalesce(new.numero, 's/n') || coalesce(' · ' || new.referencia, ''),
    new.nota, 'por_revisar', 0::smallint, new.creado_por, null);
  return null;
end $$;
create trigger anticipo_estiba_libro after insert or update of cuenta_id, aprobado_en, anulado_en on public.anticipos_estiba
  for each row execute function public.trg_anticipo_estiba_libro();

-- Cliente de Bolivia (o sin país) = venta nacional; del exterior = exportación.
create or replace function public.tesoreria_concepto_cobro(p_cliente uuid)
returns uuid language sql stable security definer
set search_path = public as $$
  select public.concepto_sistema(case
           when coalesce(lower(btrim(c.pais)), '') in ('', 'bolivia', 'bo', 'bol') then 'cobro_nacional'
           else 'cobro_exportacion' end)
    from public.clientes c where c.id = p_cliente
$$;

create or replace function public.trg_abono_libro()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  v_ref text := 'abono:' || new.id;
begin
  if new.origen = 'saldo_inicial' then return null; end if;
  if tg_op = 'UPDATE' and old.estado = 'confirmado' and new.estado in ('rechazado', 'anulado') then
    perform public.tesoreria_retirar_modulo('cobranzas', v_ref,
      case new.estado when 'rechazado' then 'Rechazado en Cobranzas: ' || coalesce(new.rechazado_motivo, 'sin motivo')
                      else 'Anulado en Cobranzas: ' || coalesce(new.anulado_motivo, 'sin motivo') end);
    return null;
  end if;
  if new.estado <> 'confirmado' or new.cuenta_id is null then return null; end if;
  if tg_op = 'UPDATE' and old.estado = 'confirmado' and old.cuenta_id is not null then return null; end if;
  perform public.tesoreria_hecho_modulo(
    'cobranzas', v_ref, 'entra', new.cuenta_id, new.fecha_valor, new.monto, public.tesoreria_concepto_cobro(new.cliente_id),
    public.tesoreria_centro_codigo('COM-001'), (select tercero_id from public.clientes where id = new.cliente_id),
    coalesce(new.numero_operacion, new.medio), new.glosa, 'confirmado', 0::smallint, new.registrado_por, new.confirmado_por);
  return null;
end $$;
create trigger abono_libro after insert or update of estado, cuenta_id on public.cxc_abonos
  for each row execute function public.trg_abono_libro();

-- ---------------------------------------------------------------------------
-- Registrar en el módulo con la cuenta (formularios de Acopio y Estiba)
-- ---------------------------------------------------------------------------
create or replace function public.tesoreria_exigir_cuenta(p_cuenta uuid, p_fecha date)
returns void language plpgsql stable security definer
set search_path = public as $$
declare
  v_cor date := public.tesoreria_fecha_corte();
begin
  if p_cuenta is null and (v_cor is null or coalesce(p_fecha, public.tesoreria_hoy()) > v_cor) then
    raise exception 'Elija de qué cuenta o caja sale el dinero.';
  end if;
end $$;

-- p_datos: los de registrar_pago_acopio + cuenta_id.
create or replace function public.registrar_pago_acopio_libro(p_datos jsonb)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  v_cuenta uuid := nullif(p_datos ->> 'cuenta_id', '')::uuid;
  r jsonb;
begin
  perform public.tesoreria_exigir_cuenta(v_cuenta, nullif(p_datos ->> 'fecha', '')::date);
  perform set_config('tesoreria.cuenta_pago', coalesce(v_cuenta::text, ''), true);
  r := public.registrar_pago_acopio(p_datos - 'cuenta_id');
  perform set_config('tesoreria.cuenta_pago', '', true);
  return r;
end $$;

create or replace function public.registrar_pago_estiba_libro(p_semana date, p_cuadrilla uuid, p_fecha date, p_medio text,
  p_referencia text, p_recibio text, p_ci text, p_comprobante text, p_nota text, p_cuenta uuid)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  r jsonb;
begin
  perform public.tesoreria_exigir_cuenta(p_cuenta, p_fecha);
  perform set_config('tesoreria.cuenta_pago', coalesce(p_cuenta::text, ''), true);
  r := public.registrar_pago_estiba(p_semana, p_cuadrilla, p_fecha, p_medio, p_referencia, p_recibio, p_ci, p_comprobante, p_nota);
  perform set_config('tesoreria.cuenta_pago', '', true);
  return r;
end $$;

create or replace function public.registrar_anticipo_estiba_libro(p_cuadrilla uuid, p_fecha date, p_monto numeric, p_medio text,
  p_referencia text, p_recibio text, p_ci text, p_comprobante text, p_nota text, p_confirmar boolean, p_cuenta uuid)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  r jsonb;
begin
  perform public.tesoreria_exigir_cuenta(p_cuenta, p_fecha);
  perform set_config('tesoreria.cuenta_pago', coalesce(p_cuenta::text, ''), true);
  r := public.registrar_anticipo_estiba(p_cuadrilla, p_fecha, p_monto, p_medio, p_referencia, p_recibio, p_ci, p_comprobante,
                                         p_nota, coalesce(p_confirmar, false));
  perform set_config('tesoreria.cuenta_pago', '', true);
  return r;
end $$;

-- ---------------------------------------------------------------------------
-- Tesorería: pagos sin cuenta, asignar cuenta, cambiar concepto y centro al revisar, enlaces al módulo
-- ---------------------------------------------------------------------------
create or replace function public.tesoreria_pagos_sin_cuenta()
returns table (tipo text, id uuid, fecha date, detalle text, direccion text, monto numeric, moneda text, medio text)
language plpgsql stable security definer
set search_path = public as $$
declare
  v_cor date := coalesce(public.tesoreria_fecha_corte(), date '1900-01-01');
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Solo administración, gerencia y tesorería.' using errcode = '42501';
  end if;
  return query
  select 'acopio'::text, p.id, p.fecha,
         (case p.tipo when 'anticipo' then 'Anticipo' else 'Pago' end) || ' n.º ' || p.numero || ' · ' || coalesce(pr.nombre, 'productor'),
         'sale'::text, p.monto_cts / 100.0, p.moneda, p.medio
    from public.pagos_acopio p left join public.proveedores pr on pr.id = p.proveedor_id
   where p.cuenta_id is null and p.anulado_en is null and p.fecha > v_cor
  union all
  select 'estiba_pago', e.id, coalesce(e.fecha_pago, (e.pagada_en at time zone 'America/La_Paz')::date),
         'Recibo ' || coalesce(e.numero, 's/n') || ' · ' || coalesce(e.cuadrilla_nombre, 'cuadrilla'),
         'sale', e.total_bs, 'BOB', coalesce(e.medio, 'efectivo')
    from public.pagos_estiba e
   where e.cuenta_id is null and e.anulado_en is null and e.total_bs > 0
     and coalesce(e.fecha_pago, (e.pagada_en at time zone 'America/La_Paz')::date) > v_cor
  union all
  select 'estiba_anticipo', a.id, a.fecha, 'Anticipo ' || coalesce(a.numero, 's/n') || ' · ' || coalesce(a.cuadrilla_nombre, 'cuadrilla'),
         'sale', a.monto_bs, 'BOB', a.medio
    from public.anticipos_estiba a
   where a.cuenta_id is null and a.anulado_en is null and (not coalesce(a.por_aprobar, false) or a.aprobado_en is not null)
     and a.fecha > v_cor
  union all
  select 'cobranzas', b.id, b.fecha_valor, 'Abono de ' || coalesce(c.razon_social, 'cliente'), 'entra', b.monto, b.moneda, b.medio
    from public.cxc_abonos b left join public.clientes c on c.id = b.cliente_id
   where b.cuenta_id is null and b.estado = 'confirmado' and b.origen <> 'saldo_inicial' and b.fecha_valor > v_cor
  order by 3, 4;
end $$;

-- Asigna la cuenta a un pago que llegó sin ella: desde ahí entra al libro. p_tipo: acopio | estiba_pago |
-- estiba_anticipo | cobranzas.
create or replace function public.asignar_cuenta_pago_tesoreria(p_tipo text, p_id uuid, p_cuenta uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_n integer;
  b   public.cxc_abonos;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Solo administración, gerencia y tesorería.' using errcode = '42501';
  end if;
  if p_cuenta is null then raise exception 'Elija la cuenta o caja.'; end if;
  if p_tipo = 'acopio' then
    update public.pagos_acopio set cuenta_id = p_cuenta where id = p_id and cuenta_id is null and anulado_en is null;
  elsif p_tipo = 'estiba_pago' then
    update public.pagos_estiba set cuenta_id = p_cuenta where id = p_id and cuenta_id is null and anulado_en is null;
  elsif p_tipo = 'estiba_anticipo' then
    update public.anticipos_estiba set cuenta_id = p_cuenta where id = p_id and cuenta_id is null and anulado_en is null;
  elsif p_tipo = 'cobranzas' then
    select * into b from public.cxc_abonos where id = p_id for update;
    if b.id is null or b.cuenta_id is not null or b.estado <> 'confirmado' then raise exception 'Ese abono ya no espera cuenta.'; end if;
    perform public.tesoreria_validar_cuenta_modulo(p_cuenta, b.moneda, case when b.medio = 'efectivo' then 'efectivo' else 'transferencia' end);
    update public.cxc_abonos set cuenta_id = p_cuenta where id = p_id;
  else
    raise exception 'Origen desconocido.';
  end if;
  get diagnostics v_n = row_count;
  if v_n = 0 then raise exception 'Ese pago ya no espera cuenta (ya la tiene o fue anulado).'; end if;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('pago_modulo', p_id, 'asignar_cuenta', jsonb_build_object('tipo', p_tipo, 'cuenta', p_cuenta));
end $$;

-- Al revisar, Tesorería corrige concepto y centro de una línea pendiente (no de una transferencia).
create or replace function public.reclasificar_movimiento_tesoreria(p_movimiento uuid, p_concepto uuid, p_centro uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  m public.tesoreria_movimientos;
  o public.tesoreria_operaciones;
  k public.conceptos_financieros;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Solo administración, gerencia y tesorería.' using errcode = '42501';
  end if;
  select * into m from public.tesoreria_movimientos where id = p_movimiento for update;
  if m.id is null then raise exception 'No existe esa línea.'; end if;
  select * into o from public.tesoreria_operaciones where id = m.operacion_id;
  if o.tipo <> 'movimiento' then raise exception 'Solo se corrige el concepto de un cobro o pago.'; end if;
  if o.estado not in ('por_revisar', 'por_aprobar') then raise exception 'Solo se corrige mientras espera revisión o aprobación.'; end if;
  select * into k from public.conceptos_financieros where id = p_concepto;
  if k.id is null or not k.activo then raise exception 'Elija un concepto activo.'; end if;
  if (m.direccion = 'entra' and k.tipo <> 'ingreso') or (m.direccion = 'sale' and k.tipo <> 'egreso') then
    raise exception 'El concepto debe ser de %.', case m.direccion when 'entra' then 'ingreso' else 'egreso' end;
  end if;
  if k.pide_centro and p_centro is null then raise exception 'Elija el centro de costo.'; end if;
  if p_centro is not null and not exists (select 1 from public.centros_costo where id = p_centro and activo) then
    raise exception 'Elija un centro de costo activo.';
  end if;
  update public.tesoreria_movimientos set concepto_id = p_concepto, centro_id = p_centro where id = p_movimiento;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('operacion', o.id, 'reclasificar', jsonb_build_object('movimiento', p_movimiento, 'concepto_antes', m.concepto_id,
          'centro_antes', m.centro_id, 'concepto', p_concepto, 'centro', p_centro));
end $$;

-- Para cada hecho: de qué módulo viene, la ruta para abrirlo allí y la línea (para reclasificar).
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
         end,
         (select m.id from public.tesoreria_movimientos m where m.operacion_id = e.id order by m.linea limit 1),
         (select m.concepto_id from public.tesoreria_movimientos m where m.operacion_id = e.id order by m.linea limit 1),
         (select m.centro_id from public.tesoreria_movimientos m where m.operacion_id = e.id order by m.linea limit 1)
    from e;
end $$;

-- Cuentas que un módulo puede elegir para pagar (activas). Las ve quien registra pagos en Acopio o dinero de Estiba,
-- aunque no gestione Tesorería: solo nombre, moneda, clase y últimos dígitos.
create or replace function public.cuentas_para_pagos()
returns table (id uuid, nombre text, moneda text, clase text, ultimos4 text)
language plpgsql stable security definer
set search_path = public as $$
begin
  if not (public.gestiona_tesoreria() or public.acopio_registra_pagos() or public.puede_dinero_estiba()) then
    raise exception 'Solo quien registra pagos de Acopio o Estiba, o Tesorería.' using errcode = '42501';
  end if;
  return query
  select c.id, c.banco, c.moneda, c.clase, c.ultimos4 from public.cuentas_bancarias c where c.activa order by c.clase, c.banco;
end $$;

-- ---------------------------------------------------------------------------
-- Permisos de las funciones
-- ---------------------------------------------------------------------------
revoke execute on function
  public.tesoreria_validar_cuenta_modulo(uuid, text, text),
  public.tesoreria_hecho_modulo(text, text, text, uuid, date, numeric, uuid, uuid, uuid, text, text, text, smallint, uuid, uuid),
  public.tesoreria_retirar_modulo(text, text, text), public.tesoreria_centro_codigo(text),
  public.tesoreria_visto_bueno_acopio(numeric, text, date), public.trg_tesoreria_origen_modulo(),
  public.tesoreria_cuenta_de_formulario(), public.trg_pago_acopio_cuenta(), public.trg_pago_estiba_cuenta(),
  public.trg_anticipo_estiba_cuenta(), public.trg_pago_acopio_libro(), public.trg_pago_estiba_libro(),
  public.trg_anticipo_estiba_libro(), public.tesoreria_concepto_cobro(uuid), public.trg_abono_libro(),
  public.tesoreria_exigir_cuenta(uuid, date)
from public, anon, authenticated;
revoke execute on function
  public.registrar_pago_acopio_libro(jsonb),
  public.registrar_pago_estiba_libro(date, uuid, date, text, text, text, text, text, text, uuid),
  public.registrar_anticipo_estiba_libro(uuid, date, numeric, text, text, text, text, text, text, boolean, uuid),
  public.tesoreria_pagos_sin_cuenta(), public.asignar_cuenta_pago_tesoreria(text, uuid, uuid),
  public.reclasificar_movimiento_tesoreria(uuid, uuid, uuid), public.tesoreria_origenes(uuid[]), public.cuentas_para_pagos()
from public, anon;
grant execute on function
  public.registrar_pago_acopio_libro(jsonb),
  public.registrar_pago_estiba_libro(date, uuid, date, text, text, text, text, text, text, uuid),
  public.registrar_anticipo_estiba_libro(uuid, date, numeric, text, text, text, text, text, text, boolean, uuid),
  public.tesoreria_pagos_sin_cuenta(), public.asignar_cuenta_pago_tesoreria(text, uuid, uuid),
  public.reclasificar_movimiento_tesoreria(uuid, uuid, uuid), public.tesoreria_origenes(uuid[]), public.cuentas_para_pagos()
to authenticated;

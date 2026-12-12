-- Revierte 20270803000100_cobranzas_r4: vuelve Cobranzas a R2/R1 (confirmar_abono, anular_abono y registrar_abono de R1).
-- Se detiene si ya hay datos de R4 (abonos rechazados, montos corregidos, saldos a favor iniciales sin cuenta,
-- diferencias cerradas o meses cerrados), para no perder información.
do $$
begin
  if exists (select 1 from public.cxc_abonos where estado = 'rechazado' or monto_declarado is not null
               or (cuenta_id is null and medio not in ('efectivo', 'cheque')))
     or exists (select 1 from public.cxc_ajustes where categoria is not null)
     or exists (select 1 from public.cxc_meses) then
    raise exception 'Cobranzas R4 ya tiene datos (rechazos, montos corregidos, saldos a favor, diferencias o meses cerrados). Revise antes de revertir.';
  end if;
end $$;

drop trigger if exists cxc_abono_mes_cerrado on public.cxc_abonos;
drop trigger if exists cxc_aplicacion_control on public.cxc_aplicaciones;
drop function if exists public.meses_cxc();
drop function if exists public.cerrar_mes_cxc(date);
drop function if exists public.reabrir_mes_cxc(date, text);
drop function if exists public.confirmar_abono_banco(uuid, numeric, jsonb);
drop function if exists public.rechazar_abono(uuid, text);
drop function if exists public.mover_aplicacion(uuid, text, uuid, numeric);
drop function if exists public.cargar_saldo_favor_inicial(jsonb);
drop function if exists public.trg_cxc_abono_mes_cerrado();
drop function if exists public.trg_cxc_aplicacion_control();
drop function if exists public.cxc_saldos_al(date);
drop function if exists public.cxc_pendientes_mes(date);
drop function if exists public.cxc_error_mes_cerrado(date);
drop function if exists public.cxc_mes_cerrado(date);
drop function if exists public.cxc_nombre_mes(date);
drop function if exists public.cxc_umbral_diferencia_usd();
drop function if exists public.cxc_nombre_categoria(text);
delete from public.cxc_bitacora where entidad = 'mes';
drop table if exists public.cxc_meses;

alter table public.cxc_bitacora drop constraint cxc_bitacora_entidad_check;
alter table public.cxc_bitacora add constraint cxc_bitacora_entidad_check
  check (entidad in ('cuenta', 'cuota', 'abono', 'ajuste'));
alter table public.cxc_ajustes drop column if exists categoria;

drop index public.cxc_abonos_operacion_uidx;
create unique index cxc_abonos_operacion_uidx on public.cxc_abonos (cuenta_id, upper(btrim(numero_operacion)))
  where numero_operacion is not null and estado <> 'anulado';
drop index public.cxc_abonos_archivo_uidx;
create unique index cxc_abonos_archivo_uidx on public.cxc_abonos (comprobante_sha256)
  where comprobante_sha256 is not null and estado <> 'anulado';
alter table public.cxc_abonos drop constraint cxc_abonos_banco;
alter table public.cxc_abonos add constraint cxc_abonos_banco check (medio in ('efectivo', 'cheque') or cuenta_id is not null);
alter table public.cxc_abonos drop constraint cxc_abonos_rechazado;
alter table public.cxc_abonos drop column rechazado_en, drop column rechazado_por, drop column rechazado_motivo, drop column monto_declarado;
alter table public.cxc_abonos drop constraint cxc_abonos_estado_check;
alter table public.cxc_abonos add constraint cxc_abonos_estado_check check (estado in ('declarado', 'confirmado', 'anulado'));

-- registrar_abono de R1
create or replace function public.registrar_abono(p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_id     uuid;
  v_cli    uuid := nullif(p_datos ->> 'cliente_id', '')::uuid;
  v_cta    uuid := nullif(p_datos ->> 'cuenta_id', '')::uuid;
  v_fecha  date := nullif(p_datos ->> 'fecha_valor', '')::date;
  v_mon    text := coalesce(nullif(p_datos ->> 'moneda', ''), 'USD');
  v_monto  numeric := round(nullif(p_datos ->> 'monto', '')::numeric, 2);
  v_op     text := nullif(btrim(p_datos ->> 'numero_operacion'), '');
  v_sha    text := nullif(lower(btrim(p_datos ->> 'comprobante_sha256')), '');
  v_ruta   text := nullif(btrim(p_datos ->> 'comprobante_ruta'), '');
  v_origen text := coalesce(nullif(p_datos ->> 'origen', ''), 'manual');
  v_conf   boolean := coalesce((p_datos ->> 'confirmar')::boolean, false);
  v_cta_mon text;
  v_previo record;
begin
  if v_cli is null or not exists (select 1 from public.clientes where id = v_cli) then raise exception 'Elija el cliente.'; end if;
  if not (public.gestiona_cobranzas() or (public.ve_cobranzas(v_cli) and public.es_comercial())) then
    raise exception 'No tiene permiso para registrar abonos de este cliente.' using errcode = '42501';
  end if;
  if v_conf and not public.gestiona_cobranzas() then
    raise exception 'Confirmar en banco lo hacen tesorería, gerencia o el administrador. Guárdelo como declarado.' using errcode = '42501';
  end if;
  if v_origen not in ('manual', 'whatsapp', 'saldo_inicial') then raise exception 'Origen del abono no válido.'; end if;
  if v_origen = 'saldo_inicial' and not public.gestiona_cobranzas() then
    raise exception 'Los saldos iniciales los cargan tesorería, gerencia o el administrador.' using errcode = '42501';
  end if;
  if v_fecha is null then raise exception 'Escriba la fecha valor del depósito.'; end if;
  if v_fecha > (now() at time zone 'America/La_Paz')::date + 1 then raise exception 'La fecha del depósito no puede ser futura.'; end if;
  if coalesce(v_monto, 0) <= 0 then raise exception 'Escriba el monto del depósito.'; end if;
  if v_mon not in ('USD', 'BOB') then raise exception 'Elija la moneda (USD o Bs).'; end if;
  if v_cta is not null then
    select moneda into v_cta_mon from public.cuentas_bancarias where id = v_cta and activa;
    if v_cta_mon is null then raise exception 'La cuenta que recibió no es una cuenta activa de la empresa.'; end if;
    if v_cta_mon <> v_mon then
      raise exception 'La cuenta elegida es en %, pero el depósito es en %. Elija una cuenta de la misma moneda.',
        case v_cta_mon when 'USD' then 'USD' else 'Bs' end, case v_mon when 'USD' then 'USD' else 'Bs' end;
    end if;
  end if;
  if coalesce(p_datos ->> 'medio', 'transferencia') not in ('efectivo', 'cheque') and v_cta is null then
    raise exception 'Elija la cuenta de la empresa que recibió el depósito.';
  end if;
  if v_ruta is not null and (v_ruta not like v_cli::text || '/%' or v_ruta like '%..%') then
    raise exception 'El comprobante no corresponde a la carpeta de este cliente.';
  end if;
  -- Duplicados: el mismo n.º de operación en la misma cuenta o el mismo archivo.
  if v_op is not null then
    select b.id, b.fecha_valor, b.monto into v_previo from public.cxc_abonos b
     where b.cuenta_id is not distinct from v_cta and upper(btrim(b.numero_operacion)) = upper(v_op) and b.estado <> 'anulado' limit 1;
    if v_previo.id is not null then
      raise exception 'Ese n.º de operación ya está registrado en esa cuenta (abono del %, monto %).', to_char(v_previo.fecha_valor, 'DD-MM-YYYY'), v_previo.monto
        using errcode = '23505';
    end if;
  end if;
  if v_sha is not null and exists (select 1 from public.cxc_abonos where comprobante_sha256 = v_sha and estado <> 'anulado') then
    raise exception 'Ese comprobante ya se registró antes (mismo archivo).' using errcode = '23505';
  end if;

  begin
    insert into public.cxc_abonos (cliente_id, cuenta_id, fecha_valor, moneda, monto, tipo_cambio, medio, numero_operacion,
                                   banco_origen, ordenante, glosa, comprobante_ruta, comprobante_sha256, origen, estado,
                                   registrado_por, confirmado_en, confirmado_por)
    values (v_cli, v_cta, v_fecha, v_mon, v_monto, public.tipo_cambio_del_dia(v_fecha),
            coalesce(nullif(p_datos ->> 'medio', ''), 'transferencia'), v_op,
            nullif(btrim(p_datos ->> 'banco_origen'), ''), nullif(btrim(p_datos ->> 'ordenante'), ''), nullif(btrim(p_datos ->> 'glosa'), ''),
            v_ruta, v_sha, v_origen,
            case when v_conf then 'confirmado' else 'declarado' end, auth.uid(),
            case when v_conf then now() end, case when v_conf then auth.uid() end)
    returning id into v_id;
  exception when unique_violation then
    -- Dos personas registraron el mismo depósito a la vez.
    raise exception 'Ese depósito ya fue registrado (mismo n.º de operación o mismo comprobante). Revise la lista de abonos.'
      using errcode = '23505';
  end;
  insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)
  values ('abono', v_id, v_cli, case when v_conf then 'registrar_confirmado' else 'registrar' end,
          (p_datos - 'aplicaciones' - 'comprobante_sha256' - 'ordenante' - 'banco_origen'));
  perform public.aplicar_abono(v_id, p_datos -> 'aplicaciones');
  return v_id;
end $$;

revoke execute on function public.registrar_abono(jsonb) from public, anon;
grant execute on function public.registrar_abono(jsonb) to authenticated;

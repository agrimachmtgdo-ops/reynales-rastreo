-- Reversión de ERP · E2b (20280203000100_erp_e2b_modulos.sql).
-- Se detiene si algún módulo ya llegó al libro, si algún pago ya tiene cuenta o si ya se asignó una cuenta desde
-- Tesorería: borrar eso perdería el vínculo entre el dinero y su origen.
set search_path = public, extensions;

do $$
begin
  if exists (select 1 from public.tesoreria_operaciones where origen in ('cobranzas', 'acopio', 'estiba')) then
    raise exception 'No se revierte E2b: el libro ya tiene movimientos que vienen de Cobranzas, Acopio o Estiba.';
  end if;
  if exists (select 1 from public.pagos_acopio where cuenta_id is not null)
     or exists (select 1 from public.pagos_estiba where cuenta_id is not null)
     or exists (select 1 from public.anticipos_estiba where cuenta_id is not null) then
    raise exception 'No se revierte E2b: hay pagos de Acopio o Estiba con su cuenta registrada.';
  end if;
  if exists (select 1 from public.tesoreria_bitacora where entidad = 'pago_modulo') then
    raise exception 'No se revierte E2b: la bitácora ya registra cuentas asignadas a pagos de los módulos.';
  end if;
end $$;

drop trigger if exists abono_libro on public.cxc_abonos;
drop trigger if exists anticipo_estiba_libro on public.anticipos_estiba;
drop trigger if exists pago_estiba_libro on public.pagos_estiba;
drop trigger if exists pago_acopio_libro on public.pagos_acopio;
drop trigger if exists anticipo_estiba_cuenta on public.anticipos_estiba;
drop trigger if exists pago_estiba_cuenta on public.pagos_estiba;
drop trigger if exists pago_acopio_cuenta on public.pagos_acopio;
drop trigger if exists tesoreria_origen_modulo on public.tesoreria_operaciones;

drop function if exists public.cuentas_para_pagos();
drop function if exists public.tesoreria_origenes(uuid[]);
drop function if exists public.reclasificar_movimiento_tesoreria(uuid, uuid, uuid);
drop function if exists public.asignar_cuenta_pago_tesoreria(text, uuid, uuid);
drop function if exists public.tesoreria_pagos_sin_cuenta();
drop function if exists public.registrar_anticipo_estiba_libro(uuid, date, numeric, text, text, text, text, text, text, boolean, uuid);
drop function if exists public.registrar_pago_estiba_libro(date, uuid, date, text, text, text, text, text, text, uuid);
drop function if exists public.registrar_pago_acopio_libro(jsonb);
drop function if exists public.tesoreria_exigir_cuenta(uuid, date);
drop function if exists public.trg_abono_libro();
drop function if exists public.tesoreria_concepto_cobro(uuid);
drop function if exists public.trg_anticipo_estiba_libro();
drop function if exists public.trg_pago_estiba_libro();
drop function if exists public.trg_pago_acopio_libro();
drop function if exists public.trg_anticipo_estiba_cuenta();
drop function if exists public.trg_pago_estiba_cuenta();
drop function if exists public.trg_pago_acopio_cuenta();
drop function if exists public.tesoreria_cuenta_de_formulario();
drop function if exists public.trg_tesoreria_origen_modulo();
drop function if exists public.tesoreria_visto_bueno_acopio(numeric, text, date);
drop function if exists public.tesoreria_centro_codigo(text);
drop function if exists public.tesoreria_retirar_modulo(text, text, text);
drop function if exists public.tesoreria_hecho_modulo(text, text, text, uuid, date, numeric, uuid, uuid, uuid, text, text, text, smallint, uuid, uuid);
drop function if exists public.tesoreria_validar_cuenta_modulo(uuid, text, text);

alter table public.anticipos_estiba drop column if exists cuenta_id;
alter table public.pagos_estiba drop column if exists cuenta_id;
alter table public.pagos_acopio drop column if exists cuenta_id;

alter table public.tesoreria_bitacora drop constraint tesoreria_bitacora_entidad_check;
alter table public.tesoreria_bitacora add constraint tesoreria_bitacora_entidad_check
  check (entidad in ('corte', 'unidad', 'centro', 'concepto', 'tercero', 'cuenta', 'saldo', 'operacion', 'limites'));

update public.conceptos_financieros set clave_sistema = null
 where clave_sistema in ('cobro_exportacion', 'cobro_nacional', 'materia_prima_mani', 'estiba');

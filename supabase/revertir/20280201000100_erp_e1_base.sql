-- Revierte 20280201000100_erp_e1_base (ERP · E1): quita empresas, centros, conceptos, terceros, saldos de apertura
-- y las columnas nuevas de cuentas_bancarias. Las cuentas bancarias de Cobranzas quedan como estaban.
-- Se detiene si ya se cargó algo en E1 (cualquier acción queda en la bitácora: saldos, cajas, cambios, uniones,
-- accesos), para no perder información.
do $$
begin
  if exists (select 1 from public.tesoreria_bitacora)
     or exists (select 1 from public.saldos_apertura)
     or exists (select 1 from public.cuentas_bancarias where clase = 'caja' or uso not in ('cobros', 'otro'))
     or exists (select 1 from public.terceros where fusionado_en is not null) then
    raise exception 'E1 ya tiene datos cargados (saldos, cajas, cambios o terceros unidos). Revise antes de revertir.';
  end if;
end $$;

drop trigger if exists tercero_origen on public.clientes;
drop trigger if exists tercero_origen on public.proveedores;
drop trigger if exists tercero_origen on public.transportistas;
drop trigger if exists tercero_origen on public.cuadrillas;
drop trigger if exists cuenta_empresa on public.cuentas_bancarias;

drop function if exists public.personas_tesoreria();
drop function if exists public.guardar_concepto(uuid, jsonb);
drop function if exists public.guardar_centro_costo(uuid, jsonb);
drop function if exists public.asignar_empresa_usuario(uuid, uuid, boolean);
drop function if exists public.guardar_unidad(uuid, jsonb);
drop function if exists public.guardar_empresa_grupo(uuid, jsonb);
drop function if exists public.revisar_saldo_apertura(uuid);
drop function if exists public.cargar_saldo_apertura(uuid, numeric, text, text);
drop function if exists public.guardar_cuenta_dinero(uuid, jsonb);
drop function if exists public.marcar_terceros_distintos(uuid, uuid);
drop function if exists public.unir_terceros(uuid, uuid, text);
drop function if exists public.guardar_tercero(uuid, jsonb);
drop function if exists public.terceros_posibles_duplicados();
drop function if exists public.terceros_lista();
drop function if exists public.trg_tercero_origen();
drop function if exists public.trg_cuenta_empresa();
drop function if exists public.tercero_datos_origen(text, jsonb);

drop table if exists public.saldos_apertura;

drop index if exists public.cuentas_bancarias_caja_unica;
drop index if exists public.cuentas_bancarias_empresa_idx;
alter table public.cuentas_bancarias drop constraint if exists cuentas_bancarias_clase_datos;
alter table public.cuentas_bancarias drop constraint cuentas_bancarias_uso_check;
alter table public.cuentas_bancarias add constraint cuentas_bancarias_uso_check check (uso in ('cobros', 'otro'));
alter table public.cuentas_bancarias drop constraint cuentas_bancarias_tipo_check;
alter table public.cuentas_bancarias add constraint cuentas_bancarias_tipo_check check (tipo in ('corriente', 'ahorro'));
alter table public.cuentas_bancarias alter column ultimos4 set not null;
alter table public.cuentas_bancarias
  drop column if exists fondo_fijo, drop column if exists custodio_id, drop column if exists unidad_id,
  drop column if exists clase, drop column if exists empresa_id;
comment on table public.cuentas_bancarias is
  'Cuentas de la empresa que reciben pagos de clientes. Solo los 4 últimos dígitos.';

alter table public.clientes drop column if exists tercero_id;
alter table public.proveedores drop column if exists tercero_id;
alter table public.transportistas drop column if exists tercero_id;
alter table public.cuadrillas drop column if exists tercero_id;
drop table if exists public.terceros_distintos;
drop table if exists public.terceros;
drop function if exists public.documento_normalizado(text);
drop function if exists public.nombre_normalizado(text);

drop table if exists public.conceptos_financieros;
drop table if exists public.centros_costo;
drop function if exists public.ve_empresa(uuid);
drop function if exists public.empresa_principal();
drop table if exists public.empresa_usuarios;
drop table if exists public.empresa_unidades;
drop table if exists public.empresas;
drop table if exists public.tesoreria_bitacora;
drop function if exists public.configura_tesoreria();
drop function if exists public.gestiona_tesoreria();

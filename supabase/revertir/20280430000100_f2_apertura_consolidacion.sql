-- Revierte 20280430000100_f2_apertura_consolidacion. Se detiene si F2 ya tiene datos: primero hay que copiarlos y revertir
-- las aperturas validadas desde la pantalla, para no dejar saldos sin su acta.
do $$
begin
  if exists (select 1 from public.fin_aperturas) or exists (select 1 from public.fin_ambitos) or exists (select 1 from public.fin_usuario_unidades)
     or exists (select 1 from public.fin_anticipos_aplicados) or exists (select 1 from public.erp_cobros where inicial)
     or exists (select 1 from public.erp_tercero_roles where rol in ('productor', 'prestador', 'otro')) then
    raise exception 'F2 ya tiene actas, plantas anotadas, alcances de usuario, anticipos aplicados o papeles nuevos: cópielos antes de revertir.';
  end if;
end $$;

-- Funciones que ya existían: vuelven a su texto anterior.
do $$
declare f regprocedure; v_src text; v text;
begin
  foreach f in array array['public.erp_puede_terceros()', 'public.erp_ve_ventas()', 'public.erp__ve_cierre()', 'public.erp_liquida_fletes()', 'public.gestiona_tesoreria()',
                           'public.gestiona_cobranzas()', 'public.ve_cobranzas(uuid)', 'public.puede_dinero_estiba()', 'public.acopio_ve_pagos()']::regprocedure[] loop
    select btrim(prosrc, E' \r\n;') into v_src from pg_proc where oid = f;
    if v_src not like 'select not public.fin\_\_restringido() and (%)' then raise exception 'La función % cambió de forma: revise la reversión.', f; end if;
    execute replace(pg_get_functiondef(f), v_src, 'select ' || substr(v_src, length('select not public.fin__restringido() and (') + 1, length(v_src) - length('select not public.fin__restringido() and (') - 1));
  end loop;
  v := pg_get_functiondef('public.erp__movimientos()'::regprocedure);
  execute replace(v, ' and not (k.inicial and k.medio <> ''cheque'')', '');
  v := pg_get_functiondef('public.erp_pago_registrar(jsonb)'::regprocedure);
  execute replace(v, '
       union all select 1 from public.erp_libro where v_origen_tipo = ''apertura'' and origen_tipo = ''apertura'' and tipo = ''deuda'' and origen_id = v_origen and tercero_id = v_tercero)', ')');
end $$;
create or replace function public.erp_cargo() returns text
language sql stable security definer set search_path = public as $$
  select c.cargo from public.erp_cargos c join public.usuarios u on u.id = c.usuario_id
   where c.usuario_id = auth.uid() and u.activo
$$;

drop table public.fin_apertura_eventos, public.fin_apertura_diferencias, public.fin_apertura_docs, public.fin_anticipos_aplicados, public.fin_usuario_unidades, public.fin_ambitos;
do $$
declare f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_proc p where p.pronamespace = 'public'::regnamespace
     and (p.proname like 'fin\_\_%' or p.proname like 'fin\_apertura%' or p.proname like 'fin\_consolidado%' or p.proname like 'fin\_unidad%' or p.proname like 'fin\_usuario\_unidades%' or p.proname like 'fin\_anticipo\_%'
          or p.proname in ('fin_anticipos_aplicados_lista', 'fin_control_detalle', 'fin_yo', 'fin_terceros', 'fin_ficha', 'fin_tercero_estado', 'fin_rastro'))
  loop
    execute format('drop function %s', f);
  end loop;
end $$;
drop table public.fin_aperturas;

alter table public.erp_cobros drop constraint erp_cobros_cuenta, add constraint erp_cobros_cuenta check (medio = 'efectivo' or cuenta_id is not null), drop column inicial;
alter table public.erp_libro drop constraint erp_libro_origen_tipo_check,
  add constraint erp_libro_origen_tipo_check check (origen_tipo in ('soya', 'soya_ajuste', 'compra', 'flete', 'estiba', 'pago', 'ajuste_cierre'));
alter table public.erp_pagos drop constraint erp_pagos_origen_tipo_check,
  add constraint erp_pagos_origen_tipo_check check (origen_tipo in ('soya', 'compra', 'flete', 'estiba'));
alter table public.erp_tercero_roles drop constraint erp_tercero_roles_rol_check,
  add constraint erp_tercero_roles_rol_check check (rol in ('cliente', 'proveedor', 'transportista', 'cuadrilla', 'chofer'));
delete from public.configuracion where clave = 'fin_unidad_acopio';

-- Revierte ERP · Fase 1 · Compras y deudas (20280301000100). Borra el módulo nuevo completo (tablas erp_*, funciones
-- erp_* y las columnas de contacto de terceros). Ojo: se pierde lo registrado en el módulo.
do $$
declare
  r record;
begin
  for r in select p.oid::regprocedure as f from pg_proc p
            where p.pronamespace = 'public'::regnamespace and p.proname like 'erp\_%' loop
    execute format('drop function if exists %s cascade', r.f);
  end loop;
end $$;
drop table if exists public.erp_estiba_cargas, public.erp_estiba, public.erp_flete_viajes, public.erp_fletes,
                     public.erp_lote_ajustes, public.erp_lote_camiones, public.erp_lotes_soya, public.erp_compra_lineas,
                     public.erp_libro, public.erp_pagos, public.erp_compras, public.erp_avisos, public.erp_cuentas_bancarias,
                     public.erp_tercero_roles, public.erp_cargos;
alter table public.terceros drop column if exists telefono, drop column if exists correo,
                            drop column if exists direccion, drop column if exists ciudad;

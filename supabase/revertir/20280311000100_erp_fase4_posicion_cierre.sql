-- Revierte la fase 4 del ERP (posición diaria y cierre mensual). Borra solo lo que agregó la fase 4: los candados de mes
-- cerrado, las tablas de meses y de ajustes de cierre, sus funciones y el tipo 'ajuste_cierre' del libro. Devuelve el
-- listado de movimientos de las cuentas a como estaba en la fase 3. No toca las fases 1 a 3 ni lo registrado en ellas.
-- Se detiene si ya hay meses cerrados o ajustes de cierre aprobados: borrarlos cambiaría saldos ya firmados.
do $$
begin
  if exists (select 1 from public.erp_meses where estado = 'cerrado') then
    raise exception 'Ya hay meses cerrados: la fase 4 no se revierte.';
  end if;
  if exists (select 1 from public.erp_ajustes_cierre where estado = 'aprobado') then
    raise exception 'Ya hay ajustes de cierre aprobados: la fase 4 no se revierte.';
  end if;
end $$;

drop trigger if exists erp_mes_libro on public.erp_libro;
drop trigger if exists erp_mes_compras on public.erp_compras;
drop trigger if exists erp_mes_facturas on public.erp_facturas;
drop trigger if exists erp_mes_notas_credito on public.erp_notas_credito;
drop trigger if exists erp_mes_cobros on public.erp_cobros;
drop trigger if exists erp_mes_saldos_iniciales on public.erp_saldos_iniciales;
drop trigger if exists erp_mes_traspasos on public.erp_traspasos;
drop trigger if exists erp_mes_movimientos_banco on public.erp_movimientos_banco;
drop trigger if exists erp_mes_cc_gastos on public.erp_cc_gastos;
drop trigger if exists erp_mes_arqueos on public.erp_arqueos;

do $$
declare
  r record;
begin
  for r in select p.oid::regprocedure as f from pg_proc p
            where p.pronamespace = 'public'::regnamespace and p.proname in (
              'erp__mes_inmutable', 'erp__mes_cerrado', 'erp__fecha_cuenta', 'erp__bloqueo_mes', 'erp__ve_cierre',
              'erp_ajuste_cierre_registrar', 'erp_ajuste_cierre_decidir', 'erp_ajustes_cierre_lista', 'erp_pendientes_cierre',
              'erp__cierre_control', 'erp__cierre_paquete', 'erp__primer_mes', 'erp__cierre_bloqueos', 'erp__cierre_limite',
              'erp_cierre_lista', 'erp_cierre_ver', 'erp_cierre_firmar_jefe', 'erp_cierre_firmar_gg', 'erp_cierre_devolver',
              'erp_posicion', 'erp__duplicado', 'erp_duplicado', 'erp_posibles_duplicados', 'erp_yo_cierre'
            ) loop
    execute format('drop function %s cascade', r.f);
  end loop;
end $$;

-- Movimientos de las cuentas, como en la fase 3 (sin los ajustes de cierre).
create or replace function public.erp__movimientos()
returns table (cuenta_id uuid, fecha date, origen_tipo text, origen_id uuid, concepto text, monto numeric, registrado_en timestamptz)
language sql stable security definer set search_path = public as $$
  select s.cuenta_id, s.fecha, 'saldo_inicial', s.cuenta_id, 'Saldo inicial', s.monto, s.registrado_en
    from public.erp_saldos_iniciales s where s.estado = 'aprobado'
  union all
  select g.cuenta_salida_id, coalesce((g.pagado_en at time zone 'America/La_Paz')::date, g.fecha), 'pago', g.id,
         format('%s %s · %s%s', case g.tipo when 'anticipo' then 'Anticipo' else 'Pago' end, g.numero, b.nombre,
                coalesce(' · ' || g.referencia, '')),
         -g.monto, g.pagado_en
    from public.erp_pagos g join public.terceros b on b.id = g.beneficiario_id
   where g.estado = 'pagado' and g.cuenta_salida_id is not null
  union all
  select coalesce(k.cuenta_id, public.erp__caja_cobros()),
         case when k.medio = 'cheque' then coalesce((k.confirmado_en at time zone 'America/La_Paz')::date, k.fecha) else k.fecha end,
         'cobro', k.id, format('Cobro %s · %s%s', k.numero, t.nombre, coalesce(' · ' || k.referencia, '')), k.recibido, k.confirmado_en
    from public.erp_cobros k join public.terceros t on t.id = k.tercero_id
   where k.estado = 'confirmado' and coalesce(k.cuenta_id, public.erp__caja_cobros()) is not null
  union all
  select x.origen_id, x.fecha, 'traspaso', x.id,
         format('%s %s a %s%s', case x.tipo when 'cambio' then 'Cambio' when 'reposicion' then 'Reposición caja chica' else 'Traspaso' end,
                x.numero, d.banco, coalesce(' · TC ' || x.tc_real, '')), -x.monto_origen, x.hecho_en
    from public.erp_traspasos x join public.cuentas_bancarias d on d.id = x.destino_id where x.estado = 'hecho'
  union all
  select x.destino_id, x.fecha, 'traspaso', x.id,
         format('%s %s desde %s%s', case x.tipo when 'cambio' then 'Cambio' when 'reposicion' then 'Reposición caja chica' else 'Traspaso' end,
                x.numero, o.banco, coalesce(' · TC ' || x.tc_real, '')), x.monto_destino, x.hecho_en
    from public.erp_traspasos x join public.cuentas_bancarias o on o.id = x.origen_id where x.estado = 'hecho'
  union all
  select m.cuenta_id, m.fecha, 'banco', m.id, m.concepto, case when m.tipo in ('interes', 'otro_abono') then m.monto else -m.monto end, m.registrado_en
    from public.erp_movimientos_banco m where m.estado = 'registrado'
  union all
  select c.caja_id, c.fecha, 'gasto_cc', c.id, format('Gasto %s · %s', c.numero, c.concepto), -c.monto, c.registrado_en
    from public.erp_cc_gastos c where c.estado = 'registrado'
  union all
  select a.caja_id, a.fecha, 'arqueo', a.id, format('Ajuste por arqueo %s', a.numero), a.diferencia, a.aprobado_en
    from public.erp_arqueos a where a.estado = 'ajustado'
$$;

delete from public.erp_conciliacion_marcas where origen_tipo = 'ajuste_cierre';
drop table if exists public.erp_ajustes_cierre, public.erp_meses;

-- El libro vuelve a sus tipos de origen de la fase 1 (no quedan renglones 'ajuste_cierre': solo nacen al aprobar).
alter table public.erp_libro drop constraint erp_libro_origen_tipo_check;
alter table public.erp_libro add constraint erp_libro_origen_tipo_check
  check (origen_tipo in ('soya', 'soya_ajuste', 'compra', 'flete', 'estiba', 'pago'));

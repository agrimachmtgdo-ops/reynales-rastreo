-- Revierte 20280817000100_finanzas_saldos_al_corte.sql. No borra cobros ni aplicaciones; se pierde la fecha de rechazo anotada,
-- y los cobros revertidos vuelven a desaparecer de su fecha original.
do $do$
declare
  r record;
  v text;
begin
  for r in select * from (values
    (1, 'public.erp__liberar_exceso(uuid)', $a$  v_exceso numeric;
begin
  perform public.erp__turno_cobros(f.tercero_id, f.moneda) from public.erp_facturas f where f.id = p_factura; -- 07
  v_exceso := -public.erp__saldo_factura(p_factura);
$a$, $a$  v_exceso numeric := -public.erp__saldo_factura(p_factura);
begin
$a$),
    (2, 'public.erp__aplicar_anticipos(uuid)', $a$  if not found or v.estado not in ('aprobada') then return; end if;
  perform public.erp__turno_cobros(v.tercero_id, v.moneda); -- 07
$a$, $a$  if not found or v.estado not in ('aprobada') then return; end if;
$a$),
    (3, 'public.erp__aplicar_cobros(uuid, text)', $a$begin
  perform public.erp__turno_cobros(p_tercero, p_moneda); -- 07
  for f in select x.id$a$, $a$begin
  for f in select x.id$a$),
    (4, 'public.erp_cobro_rechazar(uuid, text)', $a$set estado = 'rechazado', motivo = btrim(p_motivo), rechazado_en = now() where$a$, $a$set estado = 'rechazado', motivo = btrim(p_motivo) where$a$),
    (5, 'public.erp__cierre_paquete(date)', $a$(select sum(a.monto) from p, public.fin__aplicaciones(p.f) a where a.factura_id = f.id)$a$, $a$(select sum(a.monto) from public.erp_cobro_aplicaciones a, p where a.factura_id = f.id and a.activa and a.fecha <= p.f)$a$),
    (6, 'public.fin__movimientos_tercero(uuid, text)', $a$    from public.erp_cobros k where p_lado = 'cobrar' and k.tercero_id = p_tercero and (k.estado = 'confirmado' or public.erp__cobro_reverso(k) is not null)
  union all -- 07: el cobro revertido otro día devuelve la deuda ese día
  select public.erp__cobro_reverso(k), k.rechazado_en, 'cobro', k.id, 'C-' || k.numero, 'Cobro revertido · ' || k.motivo, k.moneda, k.importe, public.fin__unidad('cobro', k.id)
    from public.erp_cobros k where p_lado = 'cobrar' and k.tercero_id = p_tercero and public.erp__cobro_reverso(k) is not null
$a$, $a$    from public.erp_cobros k where p_lado = 'cobrar' and k.tercero_id = p_tercero and k.estado = 'confirmado'
$a$),
    (7, 'public.fin__partidas(date, uuid)', $a$     and (k.estado = 'en_cartera' or ((k.estado = 'confirmado' or public.erp__cobro_reverso(k) is not null) and (k.confirmado_en at time zone 'America/La_Paz')::date > p_corte)
          or (k.estado = 'rechazado' and public.erp__cobro_reverso(k) is null and (k.rechazado_en at time zone 'America/La_Paz')::date > p_corte))
$a$, $a$     and (k.estado = 'en_cartera' or (k.estado = 'confirmado' and (k.confirmado_en at time zone 'America/La_Paz')::date > p_corte))
$a$),
    (8, 'public.fin__partidas(date, uuid)', $a$   where (k.estado = 'confirmado' or public.erp__cobro_reverso(k) > p_corte) and k.fecha <= p_corte and (p_tercero is null or k.tercero_id = p_tercero)
$a$, $a$   where k.estado = 'confirmado' and k.fecha <= p_corte and (p_tercero is null or k.tercero_id = p_tercero)
$a$),
    (9, 'public.erp__movimientos()', $a$   where (k.estado = 'confirmado' or public.erp__cobro_reverso(k) is not null) and not (k.inicial and k.medio <> 'cheque') and coalesce(k.cuenta_id, public.erp__caja_cobros()) is not null
  union all -- 07: el cobro revertido otro día sale de la cuenta ese día
  select coalesce(k.cuenta_id, public.erp__caja_cobros()), public.erp__cobro_reverso(k), 'cobro_revertido', k.id,
         format('Cobro %s revertido · %s · %s', k.numero, t.nombre, k.motivo), -k.recibido, k.rechazado_en
    from public.erp_cobros k join public.terceros t on t.id = k.tercero_id
   where public.erp__cobro_reverso(k) is not null and not (k.inicial and k.medio <> 'cheque') and coalesce(k.cuenta_id, public.erp__caja_cobros()) is not null
$a$, $a$   where k.estado = 'confirmado' and not (k.inicial and k.medio <> 'cheque') and coalesce(k.cuenta_id, public.erp__caja_cobros()) is not null
$a$)
  ) x (n, f, viejo, nuevo) order by n loop
    -- En producción varias funciones tienen fines de línea de Windows.
    v := replace(pg_get_functiondef(r.f::regprocedure), chr(13), '');
    if array_length(string_to_array(v, r.viejo), 1) <> 2 then raise exception '07: % no tiene la forma esperada (cambio %).', r.f, r.n; end if;
    execute replace(v, r.viejo, r.nuevo);
  end loop;
end $do$;

create or replace function public.fin__aplicaciones(p_corte date) returns table (cobro_id uuid, factura_id uuid, monto numeric, fecha date)
language sql stable security definer set search_path = public as $$
  select a.cobro_id, a.factura_id, a.monto, x.fecha
    from public.erp_cobro_aplicaciones a join public.erp_cobros k on k.id = a.cobro_id
    cross join lateral (select case when k.inicial then greatest(a.fecha, (a.creado_en at time zone 'America/La_Paz')::date) else a.fecha end fecha) x
   where x.fecha <= p_corte and (a.activa or (a.revertida_en at time zone 'America/La_Paz')::date > p_corte)
$$;

drop function public.erp__turno_cobros(uuid, text);
drop function public.erp__cobro_reverso(public.erp_cobros);
alter table public.erp_cobros drop column rechazado_en;

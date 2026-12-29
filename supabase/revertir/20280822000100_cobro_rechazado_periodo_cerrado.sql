-- Revierte 20280822000100_cobro_rechazado_periodo_cerrado.sql. No borra cobros ni aplicaciones. Se pierden la fecha efectiva, la
-- referencia y el autor de los rechazos: un cobro revertido pasa a contarse el día en que se registró el rechazo, y uno que se
-- rechazó el mismo día en que se confirmó, aunque fuera de un mes cerrado, deja de mostrar su ingreso. Revise esos casos antes.
do $do$
declare
  r record;
  v text;
begin
  for r in select * from (values
    (1, 'public.vl_caja_dia(uuid, date)', $a$ and k.fecha = f.d and (k.estado = 'confirmado' or public.erp__cobro_reverso(k) is not null))$a$, $a$ and k.fecha = f.d and k.estado = 'confirmado')$a$),
    (2, 'public.vl__efectivo_dia(uuid, date)', $a$ and k.medio = 'efectivo' and (k.estado = 'confirmado' or public.erp__cobro_reverso(k) is not null)$a$, $a$ and k.medio = 'efectivo' and k.estado = 'confirmado'$a$),
    (3, 'public.fin_rastro(text, uuid)', $a$from public.erp_cobros where p_tipo = 'cobro' and id = p_id and confirmado_en is not null
    union all select k.rechazado_en, 'Rechazado', k.rechazado_por, concat_ws(' · ', k.motivo, 'Ref. ' || k.rechazo_referencia, 'Fecha efectiva ' || to_char(public.erp__cobro_reverso(k), 'DD/MM/YYYY')) from public.erp_cobros k where p_tipo = 'cobro' and k.id = p_id and k.rechazado_en is not null -- 3D
$a$, $a$from public.erp_cobros where p_tipo = 'cobro' and id = p_id and confirmado_en is not null
$a$),
    (4, 'public.erp_estado_cuenta(uuid)', $a$      from public.erp_cobros k where k.tercero_id = p_tercero and (k.estado = 'confirmado' or public.erp__cobro_reverso(k) is not null)
    union all -- 3D: el cobro rechazado devuelve la deuda en su fecha efectiva
    select public.erp__cobro_reverso(k), 'cobro_revertido', 'C-' || k.numero, 'Cobro rechazado · ' || k.motivo, k.moneda, k.importe, 0, k.rechazado_en
      from public.erp_cobros k where k.tercero_id = p_tercero and public.erp__cobro_reverso(k) is not null
$a$, $a$      from public.erp_cobros k where k.tercero_id = p_tercero and k.estado = 'confirmado'
$a$),
    (5, 'public.erp__movimientos()', $a$         format('Cobro %s revertido · %s · %s%s', k.numero, t.nombre, k.motivo, coalesce(' · ' || k.rechazo_referencia, '')), -k.recibido, k.rechazado_en
$a$, $a$         format('Cobro %s revertido · %s · %s', k.numero, t.nombre, k.motivo), -k.recibido, k.rechazado_en
$a$),
    (6, 'public.erp__cierre_paquete(date)', $a$coalesce((select sum(a.dif_cambio_bs) from public.fin__aplicaciones_det(p.f) a), 0) - coalesce((select sum(a.dif_cambio_bs) from public.fin__aplicaciones_det(p.m - 1) a), 0)$a$, $a$coalesce((select sum(a.dif_cambio_bs) from public.erp_cobro_aplicaciones a where a.activa and a.fecha between p.m and p.f), 0)$a$),
    (7, 'public.erp_cobro_confirmar(uuid)', $a$begin
  perform public.erp__turno_cobros(k.tercero_id, k.moneda) from public.erp_cobros k where k.id = p_id; -- 3D
  select * into c from public.erp_cobros where id = p_id for update;
$a$, $a$begin
  select * into c from public.erp_cobros where id = p_id for update;
$a$),
    (8, 'public.erp__aplicar(uuid, uuid, numeric)', $a$         case when public.erp__mes_cerrado(greatest(c.fecha, f.fecha)) then public.erp__hoy() else greatest(c.fecha, f.fecha) end -- 3D: nada nuevo entra en un mes cerrado
$a$, $a$         greatest(c.fecha, f.fecha)
$a$),
    (9, 'public.erp__bloqueo_mes()', $a$  f_n := public.erp__fecha_cuenta(tg_table_name, n, c_fecha, v_vale);
  if tg_table_name = 'erp_cobros' then -- 3D: un cobro revertido conserva su ingreso; lo que se mira es el mes de la reversión
    declare
      r_o date := public.erp__cobro_reverso(jsonb_populate_record(null::public.erp_cobros, o));
      r_n date := public.erp__cobro_reverso(jsonb_populate_record(null::public.erp_cobros, n));
    begin
      if r_o is not null then f_o := public.erp__fecha_cuenta(tg_table_name, o, c_fecha, v_vale || 'rechazado'::text); end if;
      if r_n is not null then f_n := public.erp__fecha_cuenta(tg_table_name, n, c_fecha, v_vale || 'rechazado'::text); end if;
      if r_o is distinct from r_n and (public.erp__mes_cerrado(r_o) or public.erp__mes_cerrado(r_n)) then
        raise exception 'El mes de % está cerrado: la reversión de un cobro lleva fecha de un mes abierto.', to_char(case when public.erp__mes_cerrado(r_n) then r_n else r_o end, 'MM/YYYY');
      end if;
    end;
  end if;
$a$, $a$  f_n := public.erp__fecha_cuenta(tg_table_name, n, c_fecha, v_vale);
$a$)
  ) x (n, f, viejo, nuevo) order by n loop
    -- En producción varias funciones tienen fines de línea de Windows.
    v := replace(pg_get_functiondef(r.f::regprocedure), chr(13), '');
    if array_length(string_to_array(v, r.viejo), 1) <> 2 then raise exception '3D: % no tiene la forma esperada (cambio %).', r.f, r.n; end if;
    execute replace(v, r.viejo, r.nuevo);
  end loop;
end $do$;

CREATE OR REPLACE FUNCTION public.erp_cobro_rechazar(p_id uuid, p_motivo text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  c public.erp_cobros;
begin
  if coalesce(btrim(p_motivo), '') = '' then raise exception 'Indique el motivo.'; end if;
  select * into c from public.erp_cobros where id = p_id for update;
  if not found or c.estado not in ('registrado', 'en_cartera', 'confirmado') then raise exception 'El cobro no se puede rechazar en su estado.'; end if;
  if not (public.erp_confirma_cobro(c.registrado_por) or public.erp_es_gg()) then
    raise exception 'Solo quien confirma cobros puede rechazarlos.';
  end if;
  update public.erp_cobro_aplicaciones set activa = false, revertida_en = now() where cobro_id = p_id and activa;
  update public.erp_cobros set estado = 'rechazado', motivo = btrim(p_motivo), rechazado_en = now() where id = p_id;
  perform public.erp__reaplicar(c.tercero_id, c.moneda);
end $function$;
drop function public.erp_cobro_revertir(uuid, text, date, text), public.erp_cobro_rechazo_ver(uuid);

CREATE OR REPLACE FUNCTION public.erp_dif_cambio(p_desde date, p_hasta date)
 RETURNS TABLE(fecha date, cliente text, factura text, cobro bigint, monto_usd numeric, tc_factura numeric, tc_cobro numeric, dif_bs numeric)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select a.fecha, t.nombre, f.numero, k.numero, a.monto, f.tc, k.tc, a.dif_cambio_bs
    from public.erp_cobro_aplicaciones a join public.erp_facturas f on f.id = a.factura_id
    join public.erp_cobros k on k.id = a.cobro_id join public.terceros t on t.id = f.tercero_id
   where public.erp_registra() and a.activa and f.moneda = 'USD' and a.fecha between p_desde and p_hasta and a.dif_cambio_bs <> 0
   order by a.fecha
$function$;

CREATE OR REPLACE FUNCTION public.fin__aplicaciones(p_corte date)
 RETURNS TABLE(cobro_id uuid, factura_id uuid, monto numeric, fecha date)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  with a as (
    select a.id, a.cobro_id, a.factura_id, a.monto, a.activa, a.creado_en, a.revertida_en, x.fecha
      from public.erp_cobro_aplicaciones a
      join public.erp_cobros k on k.id = a.cobro_id and (k.estado = 'confirmado' or public.erp__cobro_reverso(k) is not null)
      join public.erp_facturas f on f.id = a.factura_id and f.estado = 'emitida'
      cross join lateral (select case when k.inicial then greatest(a.fecha, (a.creado_en at time zone 'America/La_Paz')::date) else a.fecha end fecha) x
     where x.fecha <= p_corte and (a.activa or (a.revertida_en at time zone 'America/La_Paz')::date > p_corte)
  )
  select a.cobro_id, a.factura_id, a.monto, a.fecha from a
   where not exists (select 1 from a r where not r.activa and r.cobro_id = a.cobro_id and r.creado_en < a.creado_en and r.revertida_en <= a.creado_en)
     and not exists (select 1 from a r where not r.activa and r.factura_id = a.factura_id and r.creado_en < a.creado_en and r.revertida_en <= a.creado_en)
$function$;
drop function public.fin__aplicaciones_det(date);

CREATE OR REPLACE FUNCTION public.erp__cobro_reverso(k erp_cobros)
 RETURNS date
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  select case when k.estado = 'rechazado' and (k.rechazado_en at time zone 'America/La_Paz')::date > greatest((k.confirmado_en at time zone 'America/La_Paz')::date, k.fecha)
                   and k.confirmado_en is not null
              then (k.rechazado_en at time zone 'America/La_Paz')::date end
$function$;
alter table public.erp_cobros drop constraint erp_cobros_rechazo_fecha, drop column rechazo_fecha, drop column rechazo_referencia, drop column rechazado_por;

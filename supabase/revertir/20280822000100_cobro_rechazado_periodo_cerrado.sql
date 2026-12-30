-- Revierte 20280822000100_cobro_rechazado_periodo_cerrado.sql. No borra cobros ni aplicaciones. La fecha efectiva, la referencia del banco y quién
-- registró cada rechazo pasan a «respaldos». Con las reglas anteriores un cobro revertido cuenta el día en que se registró el rechazo, y uno de un
-- mes cerrado rechazado el mismo día en que se confirmó pierde su ingreso: si eso cambiara un saldo, una caja o un mes cerrado, la reversión se
-- detiene entera. En ese caso se dejan puestas esta migración y 20280817000100: las demás se revierten igual y el sitio anterior funciona con ellas.
begin;
set local lock_timeout = '15s'; -- Si alguien está usando las tablas, se detiene sin cambiar nada: repítala.
-- Copia íntegra en «respaldos» antes de quitar algo: una tabla nueva por reversión (fecha y hora), sin acceso para los usuarios, comparada fila por fila.
create schema if not exists respaldos;
revoke all on schema respaldos from public, anon, authenticated;
create or replace function pg_temp.respaldar(p_tabla text, p_filtro text default 'true', p_columnas text default '*') returns void language plpgsql as $r$
declare v_copia text := left(p_tabla, 42) || '_' || to_char(clock_timestamp(), 'YYYYMMDDHH24MISSUS'); v_n bigint; v_h numeric; v_n2 bigint; v_h2 numeric;
begin
  execute format('lock table public.%I in access exclusive mode', p_tabla);
  execute format('create table respaldos.%I as select %s from public.%I where %s', v_copia, p_columnas, p_tabla, p_filtro);
  execute format('alter table respaldos.%I enable row level security', v_copia);
  execute format('revoke all on respaldos.%I from public, anon, authenticated', v_copia);
  execute format('select count(*), coalesce(sum(hashtextextended(t::text, 0)), 0) from (select %s from public.%I where %s) t', p_columnas, p_tabla, p_filtro) into v_n, v_h;
  execute format('select count(*), coalesce(sum(hashtextextended(t::text, 0)), 0) from respaldos.%I t', v_copia) into v_n2, v_h2;
  if v_n <> v_n2 or v_h <> v_h2 then raise exception 'La copia de % no coincide con el original: no se cambió nada.', p_tabla; end if;
  execute format('comment on table respaldos.%I is %L', v_copia, format('Reversión 20280822000100 · copia de public.%s · %s filas · condición: %s · %s', p_tabla, v_n, p_filtro, to_char(clock_timestamp() at time zone 'America/La_Paz', 'DD/MM/YYYY HH24:MI')));
end $r$;
select pg_temp.respaldar('erp_cobros', 'num_nonnulls(rechazo_fecha, rechazo_referencia, rechazado_por) > 0', 'id, numero, estado, motivo, confirmado_en, rechazado_en, rechazo_fecha, rechazo_referencia, rechazado_por');
create temp table respaldos_cobros on commit drop as select k.numero from public.erp_cobros k where k.estado = 'rechazado' and k.confirmado_en is not null and k.rechazado_en is not null;
-- Los importes de cada cuenta por día, los saldos de hoy y de cada mes firmado o cerrado, y la caja de ventas locales: tienen que quedar iguales.
create or replace function pg_temp.importes() returns table (que text, v numeric) language sql as $h$
  select 'cuenta ' || m.cuenta_id || ' ' || m.fecha, sum(m.monto) from public.erp__movimientos() m group by 1
  union all
  select 'saldo ' || c.f || ' ' || concat_ws(' ', p.rubro, p.lado, p.moneda, p.origen_tipo, p.origen_id), sum(p.saldo)
    from (select public.erp__hoy() as f union select (m.mes + interval '1 month - 1 day')::date from public.erp_meses m where m.estado in ('firmado_jefe', 'cerrado')) c
    cross join lateral public.fin__partidas(c.f) p group by 1
  union all
  select 'cambio ' || m.mes, (public.erp__cierre_paquete(m.mes) ->> 'dif_cambio_bs')::numeric from public.erp_meses m where m.estado in ('firmado_jefe', 'cerrado')
  union all
  select 'caja local ' || q.unidad_id || ' ' || q.fecha, public.vl__efectivo_dia(q.unidad_id, q.fecha)
    from (select distinct n.unidad_id, k.fecha from public.vl_notas n join public.erp_cobros k on k.id = n.cobro_id where k.estado = 'rechazado') q
$h$;
create temp table importes_antes on commit drop as select que, sum(v) as v from pg_temp.importes() group by que having sum(v) <> 0;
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
do $$
declare v_n bigint; v_cobros text;
begin
  select count(*) into v_n from (select que, sum(v) as v from pg_temp.importes() group by que having sum(v) <> 0) d full join importes_antes a using (que) where a.v is distinct from d.v;
  if v_n > 0 then
    select string_agg('C-' || numero, ', ' order by numero) into v_cobros from respaldos_cobros;
    raise exception 'Volver atrás cambiaría importes ya registrados de caja, de clientes o de meses cerrados (% diferencias). No se cambió nada. Cobros rechazados después de confirmarse: %. Deje puesta esta migración y vuelva atrás solo el sitio (docs/REVERSION-ESTABILIZACION.md).',
      v_n, coalesce(v_cobros, 'ninguno');
  end if;
end $$;
alter table public.erp_cobros drop constraint erp_cobros_rechazo_fecha, drop column rechazo_fecha, drop column rechazo_referencia, drop column rechazado_por;
commit;

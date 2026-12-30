-- Revierte 20280817000100_finanzas_saldos_al_corte.sql. No borra cobros ni aplicaciones. La fecha de rechazo de cada cobro pasa a «respaldos».
-- Con las reglas anteriores un cobro revertido desaparece del día en que entró: si eso cambiara un saldo, una caja o un mes cerrado, la reversión
-- se detiene entera. En ese caso se deja esta migración puesta: el sitio anterior funciona con ella.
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
  execute format('comment on table respaldos.%I is %L', v_copia, format('Reversión 20280817000100 · copia de public.%s · %s filas · condición: %s · %s', p_tabla, v_n, p_filtro, to_char(clock_timestamp() at time zone 'America/La_Paz', 'DD/MM/YYYY HH24:MI')));
end $r$;
select pg_temp.respaldar('erp_cobros', 'rechazado_en is not null', 'id, numero, estado, motivo, confirmado_en, rechazado_en');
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
drop function public.erp__turno_cobros(uuid, text);
drop function public.erp__cobro_reverso(public.erp_cobros);
alter table public.erp_cobros drop column rechazado_en;
commit;

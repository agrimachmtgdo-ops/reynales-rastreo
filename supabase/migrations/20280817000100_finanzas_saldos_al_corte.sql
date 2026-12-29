-- Finanzas 07 (casos C21 y C24, escenario A19): un cobro revertido después de un corte no cambia el saldo de ese corte,
-- y dos cobros de la misma factura confirmados a la vez no la descargan dos veces.
--
-- Qué corrige:
--   1. Rechazar otro día un cobro ya confirmado borraba el ingreso de la cuenta en su fecha original, mientras la factura seguía
--      pagada a esa fecha: el corte cambiaba y dejaba de cuadrar. Ahora el ingreso queda en su día y sale el día de la reversión.
--      Si se confirma y se rechaza el mismo día sigue como antes: es un registro equivocado y no deja movimiento.
--   2. Al rechazar un cobro, anular una factura o aprobar una nota de crédito, el dinero libre se vuelve a aplicar con la fecha
--      del cobro. En un corte anterior se contaban las dos aplicaciones y la factura quedaba en negativo. Ahora cuenta la original.
--   3. Dos cobros distintos del mismo cliente confirmados al mismo tiempo se aplicaban los dos a la misma factura. Ahora esperan su
--      turno por cliente y moneda; lo que sobra queda a favor.
--
-- No cambia datos: los cobros rechazados antes de esta migración no tienen fecha de rechazo y siguen como estaban.
-- No cambia reglas: un cobro de un mes cerrado sigue sin poder rechazarse.
-- Reversión: supabase/revertir/20280817000100_finanzas_saldos_al_corte.sql

alter table public.erp_cobros add column rechazado_en timestamptz;
comment on column public.erp_cobros.rechazado_en is 'Cuándo se rechazó. Vacío en los rechazados antes de que existiera el dato.';

-- Día en que se revirtió un cobro que ya había entrado a la cuenta. Nulo si no se revirtió o si fue el mismo día en que se confirmó.
create function public.erp__cobro_reverso(k public.erp_cobros) returns date
language sql stable set search_path = public as $$
  select case when k.estado = 'rechazado' and (k.rechazado_en at time zone 'America/La_Paz')::date > greatest((k.confirmado_en at time zone 'America/La_Paz')::date, k.fecha)
                   and k.confirmado_en is not null
              then (k.rechazado_en at time zone 'America/La_Paz')::date end
$$;

-- Un cliente y moneda a la vez: el segundo espera y vuelve a leer el saldo.
create function public.erp__turno_cobros(p_tercero uuid, p_moneda text) returns void
language sql volatile security definer set search_path = public as $$
  select pg_advisory_xact_lock(hashtext('erp_cobros:' || p_tercero || ':' || p_moneda))
$$;
revoke all on function public.erp__cobro_reverso(public.erp_cobros), public.erp__turno_cobros(uuid, text) from public, anon, authenticated;

-- Lo aplicado a una fecha. Una aplicación nacida de una reversión posterior al corte no cuenta: a ese corte seguía la original.
create or replace function public.fin__aplicaciones(p_corte date) returns table (cobro_id uuid, factura_id uuid, monto numeric, fecha date)
language sql stable security definer set search_path = public as $$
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
$$;

do $do$
declare
  r record;
  v text;
begin
  for r in select * from (values
    (1, 'public.erp__movimientos()', $a$   where k.estado = 'confirmado' and not (k.inicial and k.medio <> 'cheque') and coalesce(k.cuenta_id, public.erp__caja_cobros()) is not null
$a$, $a$   where (k.estado = 'confirmado' or public.erp__cobro_reverso(k) is not null) and not (k.inicial and k.medio <> 'cheque') and coalesce(k.cuenta_id, public.erp__caja_cobros()) is not null
  union all -- 07: el cobro revertido otro día sale de la cuenta ese día
  select coalesce(k.cuenta_id, public.erp__caja_cobros()), public.erp__cobro_reverso(k), 'cobro_revertido', k.id,
         format('Cobro %s revertido · %s · %s', k.numero, t.nombre, k.motivo), -k.recibido, k.rechazado_en
    from public.erp_cobros k join public.terceros t on t.id = k.tercero_id
   where public.erp__cobro_reverso(k) is not null and not (k.inicial and k.medio <> 'cheque') and coalesce(k.cuenta_id, public.erp__caja_cobros()) is not null
$a$),
    (2, 'public.fin__partidas(date, uuid)', $a$   where k.estado = 'confirmado' and k.fecha <= p_corte and (p_tercero is null or k.tercero_id = p_tercero)
$a$, $a$   where (k.estado = 'confirmado' or public.erp__cobro_reverso(k) > p_corte) and k.fecha <= p_corte and (p_tercero is null or k.tercero_id = p_tercero)
$a$),
    (3, 'public.fin__partidas(date, uuid)', $a$     and (k.estado = 'en_cartera' or (k.estado = 'confirmado' and (k.confirmado_en at time zone 'America/La_Paz')::date > p_corte))
$a$, $a$     and (k.estado = 'en_cartera' or ((k.estado = 'confirmado' or public.erp__cobro_reverso(k) is not null) and (k.confirmado_en at time zone 'America/La_Paz')::date > p_corte)
          or (k.estado = 'rechazado' and public.erp__cobro_reverso(k) is null and (k.rechazado_en at time zone 'America/La_Paz')::date > p_corte))
$a$),
    (4, 'public.fin__movimientos_tercero(uuid, text)', $a$    from public.erp_cobros k where p_lado = 'cobrar' and k.tercero_id = p_tercero and k.estado = 'confirmado'
$a$, $a$    from public.erp_cobros k where p_lado = 'cobrar' and k.tercero_id = p_tercero and (k.estado = 'confirmado' or public.erp__cobro_reverso(k) is not null)
  union all -- 07: el cobro revertido otro día devuelve la deuda ese día
  select public.erp__cobro_reverso(k), k.rechazado_en, 'cobro', k.id, 'C-' || k.numero, 'Cobro revertido · ' || k.motivo, k.moneda, k.importe, public.fin__unidad('cobro', k.id)
    from public.erp_cobros k where p_lado = 'cobrar' and k.tercero_id = p_tercero and public.erp__cobro_reverso(k) is not null
$a$),
    (5, 'public.erp__cierre_paquete(date)', $a$(select sum(a.monto) from public.erp_cobro_aplicaciones a, p where a.factura_id = f.id and a.activa and a.fecha <= p.f)$a$, $a$(select sum(a.monto) from p, public.fin__aplicaciones(p.f) a where a.factura_id = f.id)$a$),
    (6, 'public.erp_cobro_rechazar(uuid, text)', $a$set estado = 'rechazado', motivo = btrim(p_motivo) where$a$, $a$set estado = 'rechazado', motivo = btrim(p_motivo), rechazado_en = now() where$a$),
    (7, 'public.erp__aplicar_cobros(uuid, text)', $a$begin
  for f in select x.id$a$, $a$begin
  perform public.erp__turno_cobros(p_tercero, p_moneda); -- 07
  for f in select x.id$a$),
    (8, 'public.erp__aplicar_anticipos(uuid)', $a$  if not found or v.estado not in ('aprobada') then return; end if;
$a$, $a$  if not found or v.estado not in ('aprobada') then return; end if;
  perform public.erp__turno_cobros(v.tercero_id, v.moneda); -- 07
$a$),
    (9, 'public.erp__liberar_exceso(uuid)', $a$  v_exceso numeric := -public.erp__saldo_factura(p_factura);
begin
$a$, $a$  v_exceso numeric;
begin
  perform public.erp__turno_cobros(f.tercero_id, f.moneda) from public.erp_facturas f where f.id = p_factura; -- 07
  v_exceso := -public.erp__saldo_factura(p_factura);
$a$)
  ) x (n, f, viejo, nuevo) order by n loop
    -- En producción varias funciones tienen fines de línea de Windows.
    v := replace(pg_get_functiondef(r.f::regprocedure), chr(13), '');
    if array_length(string_to_array(v, r.viejo), 1) <> 2 then raise exception '07: % no tiene la forma esperada (cambio %).', r.f, r.n; end if;
    execute replace(v, r.viejo, r.nuevo);
  end loop;
end $do$;

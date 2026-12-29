-- Plan 48 h · decisión 7: un cobro rechazado de un período cerrado se revierte en el período vigente.
--
-- Continúa 20280817000100 (Finanzas 07), que ya deja el ingreso en su día y lo saca el día de la reversión. Agrega:
--   1. Fecha efectiva de la reversión (hoy, o el día en que el banco la hizo si cae en un período abierto), quién la registró y la
--      referencia del banco. Con ella, un cobro de un mes cerrado se puede rechazar: el mes cerrado conserva su ingreso.
--   2. Lo que todavía se movía en el cierre: la diferencia de cambio del mes, las aplicaciones nuevas con fecha de un mes cerrado,
--      el cheque acreditado después del cierre, el estado de cuenta del cliente y la caja del día de ventas locales.
--   3. Rechazar, confirmar y aplicar cobros del mismo cliente y moneda esperan su turno: ninguna aplicación queda a nombre de un cobro
--      que otra sesión está rechazando.
--
-- No cambia datos: los cobros ya rechazados siguen con la regla de 07. No cambia permisos: rechaza quien ya podía rechazar.
-- Reversión: supabase/revertir/20280822000100_cobro_rechazado_periodo_cerrado.sql

alter table public.erp_cobros
  add column rechazo_fecha date,
  add column rechazo_referencia text check (length(btrim(rechazo_referencia)) between 1 and 80),
  add column rechazado_por uuid references public.usuarios (id) on delete set null,
  add constraint erp_cobros_rechazo_fecha check (rechazo_fecha is null or (estado = 'rechazado' and confirmado_en is not null and rechazo_fecha >= fecha));
comment on column public.erp_cobros.rechazo_fecha is 'Fecha efectiva de la reversión: ese día el dinero sale de la cuenta y vuelve la deuda. Vacía si el rechazo no dejó movimiento.';
comment on column public.erp_cobros.rechazo_referencia is 'Referencia del banco sobre el rechazo.';
comment on column public.erp_cobros.rechazado_por is 'Quién registró el rechazo.';

-- Día de la reversión de un cobro que ya había entrado a la cuenta. Sin fecha efectiva anotada vale la regla de 07.
create or replace function public.erp__cobro_reverso(k public.erp_cobros) returns date
language sql stable set search_path = public as $$
  select case when k.estado = 'rechazado' and k.confirmado_en is not null and k.rechazado_en is not null then
    coalesce(k.rechazo_fecha, case when (k.rechazado_en at time zone 'America/La_Paz')::date > greatest((k.confirmado_en at time zone 'America/La_Paz')::date, k.fecha)
                                   then (k.rechazado_en at time zone 'America/La_Paz')::date end) end
$$;

-- Aplicaciones que contaban a una fecha, con su diferencia de cambio y el día en que dejaron de contar.
create function public.fin__aplicaciones_det(p_corte date)
returns table (id uuid, cobro_id uuid, factura_id uuid, monto numeric, dif_cambio_bs numeric, fecha date, creada date, hasta date)
language sql stable security definer set search_path = public as $$
  with a as (
    select a.*, x.desde, x.fin
      from public.erp_cobro_aplicaciones a
      join public.erp_cobros k on k.id = a.cobro_id and (k.estado = 'confirmado' or public.erp__cobro_reverso(k) is not null)
      join public.erp_facturas f on f.id = a.factura_id and f.estado = 'emitida'
      -- Un saldo inicial cuenta desde que se aplicó y un cheque desde que se acreditó. Lo de un cobro revertido, hasta su fecha efectiva.
      cross join lateral (select greatest(a.fecha, case when k.inicial then (a.creado_en at time zone 'America/La_Paz')::date end,
                                          case when k.medio = 'cheque' then (k.confirmado_en at time zone 'America/La_Paz')::date end) desde,
                                 case when not a.activa then least((a.revertida_en at time zone 'America/La_Paz')::date, public.erp__cobro_reverso(k)) end fin) x
     where x.desde <= p_corte and (a.activa or x.fin > p_corte)
  )
  -- Una aplicación nacida de una reversión posterior al corte no cuenta: a ese corte seguía la original.
  select a.id, a.cobro_id, a.factura_id, a.monto, a.dif_cambio_bs, a.desde, (a.creado_en at time zone 'America/La_Paz')::date, a.fin from a
   where not exists (select 1 from a r where not r.activa and r.cobro_id = a.cobro_id and r.creado_en < a.creado_en and r.revertida_en <= a.creado_en)
     and not exists (select 1 from a r where not r.activa and r.factura_id = a.factura_id and r.creado_en < a.creado_en and r.revertida_en <= a.creado_en)
$$;

create or replace function public.fin__aplicaciones(p_corte date) returns table (cobro_id uuid, factura_id uuid, monto numeric, fecha date)
language sql stable security definer set search_path = public as $$
  select a.cobro_id, a.factura_id, a.monto, a.fecha from public.fin__aplicaciones_det(p_corte) a
$$;

-- Diferencia de cambio del período: lo que empezó a contar suma y lo que se revirtió resta en el período de la reversión.
create or replace function public.erp_dif_cambio(p_desde date, p_hasta date)
returns table (fecha date, cliente text, factura text, cobro bigint, monto_usd numeric, tc_factura numeric, tc_cobro numeric, dif_bs numeric)
language sql stable security definer set search_path = public as $$
  with i as (select * from public.fin__aplicaciones_det(p_desde - 1)), h as (select * from public.fin__aplicaciones_det(p_hasta)), m as (
    select case when h.fecha >= p_desde then h.fecha else greatest(p_desde, least(h.creada, p_hasta)) end fecha, h.factura_id, h.cobro_id, h.monto, h.dif_cambio_bs
      from h where not exists (select 1 from i where i.id = h.id)
    union all
    select coalesce(i.hasta, p_hasta), i.factura_id, i.cobro_id, -i.monto, -i.dif_cambio_bs from i where not exists (select 1 from h where h.id = i.id)
  )
  select m.fecha, t.nombre, f.numero, k.numero, m.monto, f.tc, k.tc, m.dif_cambio_bs
    from m join public.erp_facturas f on f.id = m.factura_id join public.erp_cobros k on k.id = m.cobro_id join public.terceros t on t.id = f.tercero_id
   where public.erp_registra() and f.moneda = 'USD' and m.dif_cambio_bs <> 0
   order by m.fecha, k.numero, f.numero
$$;

-- El único camino para rechazar un cobro. p_fecha: día en que el banco lo devolvió (vacío: hoy). Devuelve la fecha efectiva, o nada si
-- el rechazo no deja movimiento (no estaba confirmado, o se confirmó hoy por error en un mes abierto).
create function public.erp_cobro_revertir(p_id uuid, p_motivo text, p_fecha date, p_referencia text) returns date
language plpgsql security definer set search_path = public as $$
declare
  c public.erp_cobros;
  v_hoy date := public.erp__hoy();
  v_ref text := nullif(btrim(p_referencia), '');
  v_cuenta uuid;
  v_mov date;
  v_fecha date;
  v_ahora timestamptz;
begin
  if coalesce(btrim(p_motivo), '') = '' then raise exception 'Indique el motivo.'; end if;
  if length(v_ref) > 80 then raise exception 'La referencia del banco admite hasta 80 letras.'; end if;
  -- Primero el turno del cliente y después el cobro: el mismo orden que al confirmar.
  perform public.erp__turno_cobros(k.tercero_id, k.moneda) from public.erp_cobros k where k.id = p_id;
  select * into c from public.erp_cobros where id = p_id for update;
  if not found or c.estado not in ('registrado', 'en_cartera', 'confirmado', 'rechazado') then raise exception 'El cobro no se puede rechazar en su estado.'; end if;
  if not (public.erp_confirma_cobro(c.registrado_por) or public.erp_es_gg()) then
    raise exception 'Solo quien confirma cobros puede rechazarlos.';
  end if;
  if c.estado = 'rechazado' then raise exception 'El cobro ya está rechazado: no se puede rechazar otra vez.'; end if;
  if c.estado = 'confirmado' then
    v_mov := case when c.medio = 'cheque' then greatest(c.fecha, (c.confirmado_en at time zone 'America/La_Paz')::date) else c.fecha end;
    v_fecha := coalesce(p_fecha, v_hoy);
    -- El cierre del mes espera a que termine esta reversión, y al revés.
    perform 1 from public.erp_meses m where m.mes in (date_trunc('month', v_mov)::date, date_trunc('month', v_fecha)::date) order by m.mes for share;
    if v_fecha = v_hoy and v_hoy <= greatest(c.fecha, (c.confirmado_en at time zone 'America/La_Paz')::date) and not public.erp__mes_cerrado(v_mov) then
      v_fecha := null; -- 07: confirmado y rechazado el mismo día es un error de registro
    else
      if v_fecha > v_hoy then raise exception 'La fecha del rechazo no puede ser futura.'; end if;
      if v_fecha < v_mov then raise exception 'La fecha del rechazo no puede ser anterior al ingreso del cobro (%).', to_char(v_mov, 'DD/MM/YYYY'); end if;
      if exists (select 1 from public.erp_meses m where m.mes = date_trunc('month', v_fecha)::date and m.estado in ('firmado_jefe', 'cerrado')) then
        if v_fecha = v_hoy then raise exception 'El mes de % ya está cerrado: el cobro se podrá rechazar con fecha de un mes abierto.', to_char(v_fecha, 'MM/YYYY'); end if;
        raise exception 'El mes de % ya está cerrado: use una fecha de un mes abierto, por ejemplo la de hoy.', to_char(v_fecha, 'MM/YYYY');
      end if;
      v_cuenta := coalesce(c.cuenta_id, public.erp__caja_cobros());
      if v_fecha < v_hoy and (exists (select 1 from public.erp_conciliaciones x where x.cuenta_id = v_cuenta and x.mes = date_trunc('month', v_fecha)::date and x.estado = 'cerrada')
                              or exists (select 1 from public.erp_arqueos x where x.caja_id = v_cuenta and x.fecha >= v_fecha and x.estado <> 'rechazado')) then
        raise exception 'La cuenta ya tiene una conciliación o un arqueo que incluye el %: use la fecha de hoy.', to_char(v_fecha, 'DD/MM/YYYY');
      end if;
      -- Antes la salida solo se podía corregir con un ajuste de cierre: no se cuenta dos veces.
      if public.erp__mes_cerrado(v_mov) and coalesce((select sum(j.monto) from public.erp_ajustes_cierre j where j.clase = 'cuenta' and j.cuenta_id = v_cuenta
             and j.estado in ('propuesto', 'aprobado') and j.mes_original = date_trunc('month', v_mov)::date and j.documento ~ ('\m' || c.numero || '\M')), 0) = -c.recibido then
        raise exception 'La salida del cobro % ya se registró con un ajuste de cierre por el mismo monto. Rechace ese ajuste o registre el contrario antes de rechazar el cobro.', c.numero;
      end if;
    end if;
  end if;
  v_ahora := clock_timestamp(); -- la hora real: esta sesión pudo esperar a otra que aplicaba este cobro
  update public.erp_cobro_aplicaciones set activa = false, revertida_en = v_ahora where cobro_id = p_id and activa;
  update public.erp_cobros set estado = 'rechazado', motivo = btrim(p_motivo), rechazado_en = v_ahora, rechazado_por = auth.uid(),
         rechazo_fecha = v_fecha, rechazo_referencia = v_ref where id = p_id;
  perform public.erp__reaplicar(c.tercero_id, c.moneda);
  return v_fecha;
end $$;

create or replace function public.erp_cobro_rechazar(p_id uuid, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform public.erp_cobro_revertir(p_id, p_motivo, null, null);
end $$;

-- Lo que la ficha del cobro necesita para rechazarlo o para mostrar cómo se rechazó.
create function public.erp_cobro_rechazo_ver(p_id uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  c public.erp_cobros;
  v_mov date;
  v_hoy date := public.erp__hoy();
  v_cerrado date;
begin
  perform public.fin__exigir_consulta();
  select * into c from public.erp_cobros where id = p_id;
  if not found or not public.fin__ve_unidad(public.fin__unidad('cobro', p_id)) then raise exception 'Ese documento no existe.'; end if;
  v_mov := case when c.medio = 'cheque' then greatest(c.fecha, (c.confirmado_en at time zone 'America/La_Paz')::date) else c.fecha end;
  select max(m.mes) into v_cerrado from public.erp_meses m where m.estado in ('firmado_jefe', 'cerrado');
  return jsonb_build_object(
    'estado', c.estado, 'puede', c.estado = 'confirmado' and (public.erp_confirma_cobro(c.registrado_por) or public.erp_es_gg()),
    'cerrado', public.erp__mes_cerrado(v_mov), 'ingreso', v_mov, 'hoy', v_hoy,
    'desde', least(v_hoy, greatest(v_mov, (v_cerrado + interval '1 month')::date)),
    'cuenta', (select b.banco || coalesce(' · ' || b.ultimos4, '') from public.cuentas_bancarias b where b.id = coalesce(c.cuenta_id, public.erp__caja_cobros())),
    'conciliado', exists (select 1 from public.erp_conciliacion_marcas m where m.origen_tipo = 'cobro' and m.origen_id = p_id),
    'moneda', c.moneda, 'recibido', c.recibido, 'importe', c.importe,
    'motivo', c.motivo, 'referencia', c.rechazo_referencia, 'rechazado_en', c.rechazado_en,
    'rechazado_por', (select u.nombre from public.usuarios u where u.id = c.rechazado_por),
    'fecha_efectiva', public.erp__cobro_reverso(c),
    'facturas', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'numero', x.numero, 'monto', x.monto) order by x.fecha, x.numero)
      from (select f.id, f.numero, f.fecha, sum(a.monto) monto from public.erp_cobro_aplicaciones a join public.erp_facturas f on f.id = a.factura_id
             where a.cobro_id = p_id and (a.activa or (c.estado = 'rechazado' and a.revertida_en = c.rechazado_en)) group by f.id, f.numero, f.fecha) x), '[]'));
end $$;

revoke all on function public.fin__aplicaciones_det(date) from public, anon, authenticated;
revoke all on function public.erp_cobro_revertir(uuid, text, date, text), public.erp_cobro_rechazo_ver(uuid) from public, anon;
grant execute on function public.erp_cobro_revertir(uuid, text, date, text), public.erp_cobro_rechazo_ver(uuid) to authenticated;

do $do$
declare
  r record;
  v text;
begin
  for r in select * from (values
    (1, 'public.erp__bloqueo_mes()', $a$  f_n := public.erp__fecha_cuenta(tg_table_name, n, c_fecha, v_vale);
$a$, $a$  f_n := public.erp__fecha_cuenta(tg_table_name, n, c_fecha, v_vale);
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
$a$),
    (2, 'public.erp__aplicar(uuid, uuid, numeric)', $a$         greatest(c.fecha, f.fecha)
$a$, $a$         case when public.erp__mes_cerrado(greatest(c.fecha, f.fecha)) then public.erp__hoy() else greatest(c.fecha, f.fecha) end -- 3D: nada nuevo entra en un mes cerrado
$a$),
    (3, 'public.erp_cobro_confirmar(uuid)', $a$begin
  select * into c from public.erp_cobros where id = p_id for update;
$a$, $a$begin
  perform public.erp__turno_cobros(k.tercero_id, k.moneda) from public.erp_cobros k where k.id = p_id; -- 3D
  select * into c from public.erp_cobros where id = p_id for update;
$a$),
    (4, 'public.erp__cierre_paquete(date)', $a$coalesce((select sum(a.dif_cambio_bs) from public.erp_cobro_aplicaciones a where a.activa and a.fecha between p.m and p.f), 0)$a$,
     $a$coalesce((select sum(a.dif_cambio_bs) from public.fin__aplicaciones_det(p.f) a), 0) - coalesce((select sum(a.dif_cambio_bs) from public.fin__aplicaciones_det(p.m - 1) a), 0)$a$),
    (5, 'public.erp__movimientos()', $a$         format('Cobro %s revertido · %s · %s', k.numero, t.nombre, k.motivo), -k.recibido, k.rechazado_en
$a$, $a$         format('Cobro %s revertido · %s · %s%s', k.numero, t.nombre, k.motivo, coalesce(' · ' || k.rechazo_referencia, '')), -k.recibido, k.rechazado_en
$a$),
    (6, 'public.erp_estado_cuenta(uuid)', $a$      from public.erp_cobros k where k.tercero_id = p_tercero and k.estado = 'confirmado'
$a$, $a$      from public.erp_cobros k where k.tercero_id = p_tercero and (k.estado = 'confirmado' or public.erp__cobro_reverso(k) is not null)
    union all -- 3D: el cobro rechazado devuelve la deuda en su fecha efectiva
    select public.erp__cobro_reverso(k), 'cobro_revertido', 'C-' || k.numero, 'Cobro rechazado · ' || k.motivo, k.moneda, k.importe, 0, k.rechazado_en
      from public.erp_cobros k where k.tercero_id = p_tercero and public.erp__cobro_reverso(k) is not null
$a$),
    (7, 'public.fin_rastro(text, uuid)', $a$from public.erp_cobros where p_tipo = 'cobro' and id = p_id and confirmado_en is not null
$a$, $a$from public.erp_cobros where p_tipo = 'cobro' and id = p_id and confirmado_en is not null
    union all select k.rechazado_en, 'Rechazado', k.rechazado_por, concat_ws(' · ', k.motivo, 'Ref. ' || k.rechazo_referencia, 'Fecha efectiva ' || to_char(public.erp__cobro_reverso(k), 'DD/MM/YYYY')) from public.erp_cobros k where p_tipo = 'cobro' and k.id = p_id and k.rechazado_en is not null -- 3D
$a$),
    (8, 'public.vl__efectivo_dia(uuid, date)', $a$ and k.medio = 'efectivo' and k.estado = 'confirmado'$a$, $a$ and k.medio = 'efectivo' and (k.estado = 'confirmado' or public.erp__cobro_reverso(k) is not null)$a$),
    (9, 'public.vl_caja_dia(uuid, date)', $a$ and k.fecha = f.d and k.estado = 'confirmado')$a$, $a$ and k.fecha = f.d and (k.estado = 'confirmado' or public.erp__cobro_reverso(k) is not null))$a$)
  ) x (n, f, viejo, nuevo) order by n loop
    -- En producción varias funciones tienen fines de línea de Windows.
    v := replace(pg_get_functiondef(r.f::regprocedure), chr(13), '');
    if array_length(string_to_array(v, r.viejo), 1) <> 2 then raise exception '3D: % no tiene la forma esperada (cambio %).', r.f, r.n; end if;
    execute replace(v, r.viejo, r.nuevo);
  end loop;
end $do$;

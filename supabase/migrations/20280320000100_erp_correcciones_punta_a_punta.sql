-- ERP · Correcciones de la prueba de punta a punta (525): ocho reglas aprobadas que el sistema no cumplía y tres decisiones
-- del dueño. Solo redefine funciones erp_* (copiadas de su versión vigente, con el cambio justo), agrega dos columnas a las
-- conciliaciones, una función para firmarlas y otra para decidir quién aprueba una venta. Datos: solo enciende el
-- interruptor del control de despacho (configuracion.erp_control_despacho = true).
--   1. Logística (despacho) registraba cualquier pago o anticipo: sin origen, la condición de permiso daba nulo y no
--      bloqueaba. Ahora solo pagos de una liquidación de flete o estiba, o anticipos al transportista o a la cuadrilla.
--   2. El cheque recibido en cartera cuenta como cobrado para la deuda vencida del cliente y el control de despacho
--      (no baja el saldo de la factura: eso pasa cuando el banco lo acredita).
--   3. El límite de crédito compara lo pendiente más el camión que va a salir (kilos × precio de su venta aprobada).
--   4. El cierre del mes exige un arqueo de caja chica dentro de ese mes; el paquete muestra solo los arqueos del mes.
--   5. La contadora concilia y el Gerente General revisa y firma la conciliación cerrada. La lista de control del cierre
--      muestra las que faltan firmar, sin bloquear la firma del mes.
--   6. El cheque en cartera (también el diferido) entra al flujo de caja proyectado en su fecha de cobro; lo que cubre se
--      descuenta de las facturas del cliente para no contarlo dos veces.
--   7. Aviso de rendir la caja chica al gastar la mitad del fondo o a los 7 días de la última rendición.
--   8. Logística ve y liquida la estiba como los fletes (aprobarla sigue siendo del Jefe adm. financiero o del Gerente).
--   9. Decisiones del dueño (16-dic-2026):
--      a. El control de despacho queda ENCENDIDO: el camión de un cliente con deuda vencida o sobre su límite espera la
--         autorización del Gerente General (la reversión lo vuelve a apagar).
--      b. Producción (perfil «produccion»: producción y báscula) confirma la llegada de una compra aprobada, además de
--         administración. Solo eso: no ve deudas ni registra, aprueba, anula ni paga nada.
--      c. La venta nacional a crédito (forma de pago distinta de contado o anticipado) nace pendiente: la aprueba el
--         Gerente General; si él la registró, el Jefe adm. financiero. Nadie aprueba lo que registró. La nacional al
--         contado o anticipada y la exportación no cambian.
-- No cambia: los permisos de la contadora (registra compras y concilia, desde la 20280316000100).

-- 8. Estiba: logística la ve y la liquida -------------------------------------------------------------------------------
create or replace function public.erp_estiba_pendientes()
returns table (asignacion_id uuid, cuadrilla_id uuid, tercero_id uuid, cuadrilla text, fecha date, mision text, placa text, monto_bs numeric)
language sql stable security definer set search_path = public as $$
  select x.asignacion_id, x.cuadrilla_id, cu.tercero_id, cu.nombre, public.fecha_estiba(x.fin_carga), m.codigo, v.placa, x.monto
    from (
      select a.id as asignacion_id, q.cuadrilla_id, a.fin_carga, a.mision_id, a.vehiculo_id,
             round(public.monto_vivo_estiba(a.id, q.cuadrilla_id), 2) as monto
        from public.asignaciones a
        cross join lateral (select distinct c from unnest(array[a.cuadrilla_id, a.cuadrilla_relevo_id]) c where c is not null) q(cuadrilla_id)
       where a.fin_carga is not null and a.etapa <> 'cancelado' and coalesce(a.tramo, 1) = 1
    ) x
    join public.cuadrillas cu on cu.id = x.cuadrilla_id
    left join public.misiones m on m.id = x.mision_id
    left join public.vehiculos v on v.id = x.vehiculo_id
   where public.erp_liquida_fletes() and x.monto > 0
     and not exists (select 1 from public.erp_estiba_cargas ec join public.erp_estiba e on e.id = ec.liquidacion_id
                      where ec.asignacion_id = x.asignacion_id and ec.cuadrilla_id = x.cuadrilla_id and e.estado in ('registrada', 'aprobada'))
   order by 4, 5
$$;

create or replace function public.erp_estiba_liquidar(p_modalidad text, p_cargas jsonb, p_nota text) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_cuadrillas uuid[];
  v_tercero uuid;
  v_total numeric;
  v_id uuid;
  v_n integer := jsonb_array_length(coalesce(p_cargas, '[]'));
begin
  if not public.erp_liquida_fletes() then raise exception 'No tiene permiso para liquidar estiba.'; end if;
  create temp table if not exists erp_tmp_cargas (asignacion_id uuid, cuadrilla_id uuid, tercero_id uuid, fecha date, monto numeric) on commit drop;
  delete from erp_tmp_cargas;
  insert into erp_tmp_cargas
  select p.asignacion_id, p.cuadrilla_id, p.tercero_id, p.fecha, p.monto_bs from public.erp_estiba_pendientes() p
   where exists (select 1 from jsonb_array_elements(p_cargas) j
                  where (j ->> 'asignacion_id')::uuid = p.asignacion_id and (j ->> 'cuadrilla_id')::uuid = p.cuadrilla_id);
  if v_n = 0 or (select count(*) from erp_tmp_cargas) <> v_n then raise exception 'Alguna carga ya está liquidada o no tiene monto.'; end if;
  select array_agg(distinct cuadrilla_id), max(tercero_id::text)::uuid, sum(monto) into v_cuadrillas, v_tercero, v_total from erp_tmp_cargas;
  if cardinality(v_cuadrillas) <> 1 then raise exception 'Liquide las cargas de una sola cuadrilla.'; end if;
  if v_tercero is null then raise exception 'La cuadrilla no está ligada a un tercero; regístrela primero.'; end if;
  perform public.erp__exigir_documento(v_tercero);
  if p_modalidad = 'dia' and (select count(distinct fecha) from erp_tmp_cargas) <> 1 then
    raise exception 'La liquidación del día lleva cargas de un solo día.';
  end if;
  insert into public.erp_estiba (cuadrilla_id, tercero_id, modalidad, total, nota)
  values (v_cuadrillas[1], v_tercero, p_modalidad, v_total, nullif(btrim(p_nota), '')) returning id into v_id;
  insert into public.erp_estiba_cargas (liquidacion_id, asignacion_id, cuadrilla_id, monto)
  select v_id, asignacion_id, cuadrilla_id, monto from erp_tmp_cargas;
  return v_id;
end $$;

create or replace function public.erp_estiba_lista()
returns table (id uuid, numero bigint, tercero_id uuid, cuadrilla text, modalidad text, cargas bigint, total numeric, estado text,
               registrado_por text, registrado_en timestamptz, motivo text, nota text, puedo_aprobar boolean)
language sql stable security definer set search_path = public as $$
  select e.id, e.numero, e.tercero_id, cu.nombre, e.modalidad, (select count(*) from public.erp_estiba_cargas c where c.liquidacion_id = e.id),
         e.total, e.estado, u.nombre, e.registrado_en, e.motivo, e.nota,
         e.estado = 'registrada' and public.erp_puede_aprobar('estiba', e.total, e.registrado_por)
    from public.erp_estiba e join public.cuadrillas cu on cu.id = e.cuadrilla_id left join public.usuarios u on u.id = e.registrado_por
   where public.erp_liquida_fletes()
   order by e.numero desc
$$;

create or replace function public.erp_pagos_lista(p_estado text default null)
returns table (id uuid, numero bigint, tipo text, tercero_id uuid, tercero text, beneficiario text, origen_tipo text, origen_id uuid,
               fecha date, moneda text, monto numeric, medio text, nota text, estado text, registrado_por text, aprobado_por text,
               cuenta text, referencia text, motivo text, puedo_aprobar boolean, puedo_pagar boolean)
language sql stable security definer set search_path = public as $$
  select g.id, g.numero, g.tipo, g.tercero_id, t.nombre, b.nombre, g.origen_tipo, g.origen_id, g.fecha, g.moneda, g.monto, g.medio, g.nota,
         g.estado, ur.nombre, ua.nombre,
         (select c.banco || ' · ' || c.numero from public.erp_cuentas_bancarias c where c.id = coalesce(g.cuenta_id,
            (select c2.id from public.erp_cuentas_bancarias c2 where c2.tercero_id = g.beneficiario_id and c2.vigente))),
         g.referencia, g.motivo,
         g.estado = 'registrado' and public.erp_puede_aprobar(case when g.origen_tipo = 'estiba' then 'estiba' else 'general' end,
                                                              public.erp_bs(g.moneda, g.monto), g.registrado_por),
         g.estado = 'aprobado' and public.erp_paga()
    from public.erp_pagos g
    join public.terceros t on t.id = g.tercero_id
    join public.terceros b on b.id = g.beneficiario_id
    left join public.usuarios ur on ur.id = g.registrado_por
    left join public.usuarios ua on ua.id = g.aprobado_por
   where public.erp_acceso() and (p_estado is null or g.estado = p_estado)
     and (g.origen_tipo is distinct from 'estiba' or public.erp_liquida_fletes())
   order by g.numero desc
$$;

create or replace function public.erp_pagos_fase3()
returns table (id uuid, urgente boolean, urgente_motivo text, propuesta_id uuid, propuesta_numero bigint, propuesta_estado text,
               cuenta_salida text, firmable boolean)
language sql stable security definer set search_path = public as $$
  select g.id, g.urgente, g.urgente_motivo, g.propuesta_id, pp.numero, pp.estado,
         (select c.banco || coalesce(' · ' || c.ultimos4, '') from public.cuentas_bancarias c where c.id = g.cuenta_salida_id),
         g.urgente or coalesce(pp.estado = 'presentada', false)
    from public.erp_pagos g left join public.erp_propuestas_pago pp on pp.id = g.propuesta_id
   where public.erp_acceso() and (g.origen_tipo is distinct from 'estiba' or public.erp_liquida_fletes())
$$;

create or replace function public.erp_pendientes()
returns table (clase text, id uuid, numero bigint, tercero text, descripcion text, moneda text, monto numeric,
               registrado_por text, registrado_en timestamptz, nivel text, puedo_aprobar boolean)
language sql stable security definer set search_path = public as $$
  select * from (
    select 'soya_precio'::text, l.id, l.numero, t.nombre,
           format('Precio de soya: %s kg a %s %s/t', (select sum(public.erp_kilos_recepcion(c.recepcion_id)) from public.erp_lote_camiones c where c.lote_id = l.id), l.precio_t, l.moneda),
           l.moneda, round((select sum(public.erp_kilos_recepcion(c.recepcion_id)) from public.erp_lote_camiones c where c.lote_id = l.id) / 1000 * l.precio_t, 2),
           u.nombre, l.precio_registrado_en, 'Gerente General'::text, public.erp_puede_aprobar('soya', null, l.precio_registrado_por)
      from public.erp_lotes_soya l join public.terceros t on t.id = l.tercero_id left join public.usuarios u on u.id = l.precio_registrado_por
     where l.estado = 'en_precio' and l.precio_t is not null
    union all
    select 'soya_ajuste', a.id, l.numero, t.nombre, format('Ajuste de %s: %s', a.tipo, a.motivo), l.moneda, a.monto, u.nombre, a.registrado_en,
           'Gerente General', public.erp_puede_aprobar('soya', null, a.registrado_por)
      from public.erp_lote_ajustes a join public.erp_lotes_soya l on l.id = a.lote_id join public.terceros t on t.id = l.tercero_id
      left join public.usuarios u on u.id = a.registrado_por
     where a.estado = 'propuesto'
    union all
    select 'compra', k.id, k.numero, t.nombre, case when k.con_oc then 'Orden de compra' else 'Compra' end || coalesce(' · ' || k.area, ''),
           k.moneda, k.total, u.nombre, k.registrado_en,
           case when public.erp_bs(k.moneda, k.total) >= 20000 then 'Gerente General' else 'Jefe adm. financiero' end,
           public.erp_puede_aprobar('general', public.erp_bs(k.moneda, k.total), k.registrado_por)
      from public.erp_compras k join public.terceros t on t.id = k.tercero_id left join public.usuarios u on u.id = k.registrado_por
     where k.estado = 'registrada'
    union all
    select 'flete', f.id, f.numero, t.nombre, 'Liquidación de fletes (' || f.modalidad || ')', 'BOB', f.total, u.nombre, f.registrado_en,
           case when f.total >= 20000 then 'Gerente General' else 'Jefe adm. financiero' end,
           public.erp_puede_aprobar('general', f.total, f.registrado_por)
      from public.erp_fletes f join public.terceros t on t.id = f.tercero_id left join public.usuarios u on u.id = f.registrado_por
     where f.estado = 'registrada'
    union all
    select 'estiba', e.id, e.numero, t.nombre, 'Liquidación de estiba (' || e.modalidad || ')', 'BOB', e.total, u.nombre, e.registrado_en,
           'Jefe adm. financiero o Gerente General', public.erp_puede_aprobar('estiba', e.total, e.registrado_por)
      from public.erp_estiba e join public.terceros t on t.id = e.tercero_id left join public.usuarios u on u.id = e.registrado_por
     where e.estado = 'registrada' and public.erp_liquida_fletes()
    union all
    select 'pago', g.id, g.numero, t.nombre, initcap(g.tipo) || ' · ' || g.medio || case when g.beneficiario_id <> g.tercero_id then ' · a ' || b.nombre else '' end,
           g.moneda, g.monto, u.nombre, g.registrado_en,
           case when g.origen_tipo = 'estiba' then 'Jefe adm. financiero o Gerente General'
                when public.erp_bs(g.moneda, g.monto) >= 20000 then 'Gerente General' else 'Jefe adm. financiero' end,
           public.erp_puede_aprobar(case when g.origen_tipo = 'estiba' then 'estiba' else 'general' end, public.erp_bs(g.moneda, g.monto), g.registrado_por)
      from public.erp_pagos g join public.terceros t on t.id = g.tercero_id join public.terceros b on b.id = g.beneficiario_id
      left join public.usuarios u on u.id = g.registrado_por
     where g.estado = 'registrado' and (g.origen_tipo is distinct from 'estiba' or public.erp_liquida_fletes())
  ) x (clase, id, numero, tercero, descripcion, moneda, monto, registrado_por, registrado_en, nivel, puedo_aprobar)
  where public.erp_acceso()
  order by puedo_aprobar desc, registrado_en
$$;

create or replace function public.erp_saldos()
returns table (tercero_id uuid, nombre text, roles text[], saldo_bob numeric, saldo_usd numeric, soya_kg_sin_precio numeric,
               soya_lotes_sin_precio bigint, ultimo_movimiento date)
language sql stable security definer set search_path = public as $$
  with mov as (
    select l.tercero_id, sum(l.monto) filter (where l.moneda = 'BOB') bob, sum(l.monto) filter (where l.moneda = 'USD') usd, max(l.fecha) ult
      from public.erp_libro l
     where public.erp_acceso() and (l.origen_tipo <> 'estiba' or public.erp_liquida_fletes())
     group by 1
  ), soya as (
    select s.tercero_id, sum(public.erp_kilos_recepcion(c.recepcion_id)) kg, count(distinct s.id) lotes
      from public.erp_lotes_soya s join public.erp_lote_camiones c on c.lote_id = s.id
     where public.erp_acceso() and s.estado <> 'aprobado'
     group by 1
  )
  select t.id, t.nombre, public.erp_roles_tercero(t.id), coalesce(m.bob, 0), coalesce(m.usd, 0), coalesce(s.kg, 0), coalesce(s.lotes, 0), m.ult
    from public.terceros t
    left join mov m on m.tercero_id = t.id
    left join soya s on s.tercero_id = t.id
   where public.erp_acceso() and (m.tercero_id is not null or s.tercero_id is not null)
   order by coalesce(s.kg, 0) > 0 desc, abs(coalesce(m.bob, 0)) + abs(coalesce(m.usd, 0)) desc, t.nombre
$$;

create or replace function public.erp_libro_tercero(p_tercero uuid)
returns table (id uuid, fecha date, tipo text, concepto text, moneda text, monto numeric, saldo numeric, origen_tipo text,
               origen_id uuid, registrado_por text, registrado_en timestamptz)
language sql stable security definer set search_path = public as $$
  select l.id, l.fecha, l.tipo, l.concepto, l.moneda, l.monto,
         sum(l.monto) over (partition by l.moneda order by l.fecha, l.registrado_en, l.id),
         l.origen_tipo, l.origen_id, u.nombre, l.registrado_en
    from public.erp_libro l left join public.usuarios u on u.id = l.registrado_por
   where public.erp_acceso() and l.tercero_id = p_tercero and (l.origen_tipo <> 'estiba' or public.erp_liquida_fletes())
   order by l.moneda, l.fecha, l.registrado_en, l.id
$$;
drop policy erp_estiba_leer on public.erp_estiba;
create policy erp_estiba_leer on public.erp_estiba for select to authenticated using (public.erp_liquida_fletes());
drop policy erp_estiba_cargas_leer on public.erp_estiba_cargas;
create policy erp_estiba_cargas_leer on public.erp_estiba_cargas for select to authenticated using (public.erp_liquida_fletes());

-- 1. Pagos y anticipos de logística ---------------------------------------------------------------------------------
create or replace function public.erp_pago_registrar(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_tipo text := p ->> 'tipo';
  v_tercero uuid := (p ->> 'tercero_id')::uuid;
  v_benef uuid := coalesce(nullif(p ->> 'beneficiario_id', '')::uuid, (p ->> 'tercero_id')::uuid);
  v_moneda text := p ->> 'moneda';
  v_monto numeric := round((p ->> 'monto')::numeric, 2);
  v_medio text := p ->> 'medio';
  v_origen_tipo text := nullif(p ->> 'origen_tipo', '');
  v_origen uuid := nullif(p ->> 'origen_id', '')::uuid;
  v_en_tramite numeric;
  v_id uuid;
begin
  -- Logística (despacho) solo registra lo de fletes y estiba: el pago de una liquidación de flete o estiba, o el anticipo
  -- al transportista o a la cuadrilla (a cuenta de su viaje o su carga). Sin origen, nada más.
  if not (public.erp_registra()
          or (public.erp_liquida_fletes()
              and (coalesce(v_origen_tipo in ('flete', 'estiba'), false)
                   or (v_tipo = 'anticipo' and v_origen_tipo is null
                       and public.erp_roles_tercero(v_tercero) && array['transportista', 'cuadrilla'])))) then
    raise exception 'No tiene permiso para registrar pagos.';
  end if;
  if v_tipo not in ('anticipo', 'pago') then raise exception 'Elija anticipo o pago.'; end if;
  if coalesce(v_monto, 0) <= 0 then raise exception 'Escriba el monto.'; end if;
  if not exists (select 1 from public.terceros where id = v_tercero and activo) or not exists (select 1 from public.terceros where id = v_benef and activo) then
    raise exception 'Elija a quién se paga.';
  end if;
  perform public.erp__exigir_documento(v_tercero);
  perform public.erp__exigir_documento(v_benef);
  if v_origen_tipo is not null and not exists (
       select 1 from public.erp_lotes_soya where v_origen_tipo = 'soya' and id = v_origen and tercero_id = v_tercero
       union all select 1 from public.erp_compras where v_origen_tipo = 'compra' and id = v_origen and tercero_id = v_tercero
       union all select 1 from public.erp_fletes where v_origen_tipo = 'flete' and id = v_origen and tercero_id = v_tercero
       union all select 1 from public.erp_estiba where v_origen_tipo = 'estiba' and id = v_origen and tercero_id = v_tercero) then
    raise exception 'Ese documento no es de este tercero.';
  end if;
  if v_medio = 'efectivo' and public.erp_bs(v_moneda, v_monto) >= 50000 then
    raise exception 'Desde Bs 50.000 el pago va por banco, no en efectivo.';
  end if;
  if v_tipo = 'pago' then
    select coalesce(sum(monto), 0) into v_en_tramite from public.erp_pagos
     where tercero_id = v_tercero and moneda = v_moneda and tipo = 'pago' and estado in ('registrado', 'aprobado');
    if v_monto + v_en_tramite > public.erp_saldo(v_tercero, v_moneda) then
      raise exception 'El pago supera lo que se le debe (% %, con lo que ya está en trámite). Si es adelantado, regístrelo como anticipo.',
        public.erp_saldo(v_tercero, v_moneda) - v_en_tramite, v_moneda;
    end if;
  end if;
  insert into public.erp_pagos (tipo, tercero_id, beneficiario_id, origen_tipo, origen_id, fecha, moneda, monto, medio, nota)
  values (v_tipo, v_tercero, v_benef, v_origen_tipo, v_origen, coalesce((p ->> 'fecha')::date, current_date), v_moneda, v_monto, v_medio,
          nullif(btrim(p ->> 'nota'), ''))
  returning id into v_id;
  return v_id;
end $$;

-- 2 y 3. Cartera y control del camión ---------------------------------------------------------------------------------
-- Deuda vencida neta de cheques en cartera. El saldo de las facturas no cambia: el cheque baja la deuda al acreditarse.
create or replace function public.erp_cartera()
returns table (tercero_id uuid, cliente text, moneda text, pendiente numeric, vencido numeric, a_favor numeric, cheques_cartera numeric,
               limite numeric, limite_moneda text, plazo_dias integer, facturas_abiertas bigint, vence_proxima date)
language sql stable security definer set search_path = public as $$
  with fac as (
    select f.tercero_id, f.moneda, public.erp__saldo_factura(f.id) saldo, public.erp__vence(f.id) vence
      from public.erp_facturas f where f.estado = 'emitida'
  ), f2 as (
    select tercero_id, moneda, sum(saldo) filter (where saldo > 0) pendiente,
           sum(saldo) filter (where saldo > 0 and vence < public.erp__hoy()) vencido,
           count(*) filter (where saldo > 0) abiertas, min(vence) filter (where saldo > 0 and vence >= public.erp__hoy()) proxima
      from fac group by 1, 2
  ), cob as (
    select k.tercero_id, k.moneda, sum(public.erp__disponible(k.id)) a_favor,
           sum(k.importe) filter (where k.estado = 'en_cartera') cartera
      from public.erp_cobros k where k.estado in ('confirmado', 'en_cartera') group by 1, 2
  ), todo as (
    select tercero_id, moneda from f2 union select tercero_id, moneda from cob
  )
  select x.tercero_id, t.nombre, x.moneda, coalesce(f2.pendiente, 0),
         greatest(coalesce(f2.vencido, 0) - coalesce(cob.cartera, 0), 0), coalesce(cob.a_favor, 0),
         coalesce(cob.cartera, 0), cr.limite, cr.moneda, cr.plazo_dias, coalesce(f2.abiertas, 0), f2.proxima
    from todo x join public.terceros t on t.id = x.tercero_id
    left join f2 on f2.tercero_id = x.tercero_id and f2.moneda = x.moneda
    left join cob on cob.tercero_id = x.tercero_id and cob.moneda = x.moneda
    left join public.erp_credito cr on cr.tercero_id = x.tercero_id
   where public.erp_ve_ventas()
   order by greatest(coalesce(f2.vencido, 0) - coalesce(cob.cartera, 0), 0) desc, coalesce(f2.pendiente, 0) desc, t.nombre
$$;

create or replace function public.erp__control(p_asignacion uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_tercero uuid := public.erp__cliente_camion(p_asignacion);
  v_carga record;
  v_nacional boolean := false;
  v_vencido numeric := 0;
  v_pendiente numeric := 0;
  v_limite numeric := 0;
  v_camion numeric := 0;
  v_esperado numeric;
  v_dif numeric;
  v_margen numeric := public.erp__param('erp_margen_bascula_kg', 100);
  v_credito_req boolean := false;
  v_peso_req boolean := false;
begin
  select * into v_carga from public.erp__carga_camion(p_asignacion);
  if v_tercero is not null then
    v_nacional := exists (select 1 from public.erp_ventas where tercero_id = v_tercero and tipo = 'nacional' and estado = 'aprobada')
                  or exists (select 1 from public.erp_credito where tercero_id = v_tercero);
    select coalesce(sum(public.erp_bs(f.moneda, public.erp__saldo_factura(f.id))), 0)
      into v_pendiente
      from public.erp_facturas f where f.tercero_id = v_tercero and f.estado = 'emitida';
    -- Deuda vencida: el cheque recibido en cartera cuenta como cobrado (por moneda), aunque el banco aún no lo acredite.
    select coalesce(sum(public.erp_bs(x.moneda, greatest(x.vencido - coalesce((select sum(k.importe) from public.erp_cobros k
                      where k.tercero_id = v_tercero and k.moneda = x.moneda and k.estado = 'en_cartera'), 0), 0))), 0)
      into v_vencido
      from (select f.moneda, coalesce(sum(public.erp__saldo_factura(f.id)) filter (where public.erp__vence(f.id) < public.erp__hoy()), 0) vencido
              from public.erp_facturas f where f.tercero_id = v_tercero and f.estado = 'emitida' group by f.moneda) x;
    v_limite := coalesce((select public.erp_bs(moneda, limite) from public.erp_credito where tercero_id = v_tercero), 0);
    -- Con límite fijado, se compara lo pendiente más este camión (si aún no tiene factura: kilos × precio de su venta aprobada).
    if exists (select 1 from public.erp_credito where tercero_id = v_tercero)
       and not exists (select 1 from public.erp_factura_camiones where asignacion_id = p_asignacion and activa) then
      select public.erp_bs(v.moneda, round(coalesce(v_carga.kg_nominal, v_carga.neto_kg, 0) / 1000 * v.precio_t, 2)) into v_camion
        from public.erp_ventas v
       where v.tercero_id = v_tercero and v.estado = 'aprobada'
       order by v.producto_id is not distinct from (select m.producto_id from public.asignaciones a join public.misiones m on m.id = a.mision_id
                                                     where a.id = p_asignacion) desc,
                v.tipo = 'nacional' desc, v.registrado_en desc
       limit 1;
      v_camion := coalesce(v_camion, 0);
    end if;
    v_credito_req := v_nacional and (v_vencido > 0.009 or v_pendiente + v_camion > v_limite + 0.009);
  end if;
  if v_carga.sacos is not null and v_carga.pesado then
    v_esperado := v_carga.kg_nominal + v_carga.sacos * public.erp__param('erp_peso_saco_vacio_kg', 0.1);
    v_dif := v_carga.neto_kg - v_esperado;
    v_peso_req := abs(v_dif) > v_margen;
  end if;
  return jsonb_build_object(
    'tercero_id', v_tercero, 'nacional', v_nacional, 'vencido_bs', round(v_vencido, 2), 'pendiente_bs', round(v_pendiente, 2),
    'limite_bs', round(v_limite, 2), 'camion_bs', round(v_camion, 2), 'credito_requiere', v_credito_req,
    'credito_autorizado', exists (select 1 from public.erp_despacho_autorizaciones where asignacion_id = p_asignacion and tipo = 'credito'),
    'pesado', coalesce(v_carga.pesado, false), 'sacos', v_carga.sacos, 'kg_nominal', v_carga.kg_nominal,
    'esperado_kg', round(v_esperado, 1), 'neto_kg', v_carga.neto_kg, 'diferencia_kg', round(v_dif, 1), 'margen_kg', v_margen,
    'peso_requiere', v_peso_req,
    'peso_autorizado', exists (select 1 from public.erp_despacho_autorizaciones where asignacion_id = p_asignacion and tipo = 'peso'));
end $$;

-- 5. Firma del Gerente General en la conciliación ----------------------------------------------------------------------
alter table public.erp_conciliaciones add column firmada_por uuid references public.usuarios (id) on delete set null;
alter table public.erp_conciliaciones add column firmada_en timestamptz;
comment on column public.erp_conciliaciones.firmada_por is 'Gerente General que revisó y firmó la conciliación cerrada por la contadora.';

create function public.erp_conciliacion_firmar(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare
  k record;
begin
  if not public.erp_es_gg() then raise exception 'La conciliación la revisa y firma el Gerente General.'; end if;
  select * into k from public.erp_conciliaciones where id = p_id for update;
  if not found then raise exception 'No existe esa conciliación.'; end if;
  if k.estado <> 'cerrada' then raise exception 'Primero la contadora cierra la conciliación.'; end if;
  if k.firmada_por is not null then raise exception 'Esa conciliación ya está firmada.'; end if;
  if k.cerrada_por = auth.uid() then raise exception 'Nadie firma la conciliación que cerró él mismo.'; end if;
  update public.erp_conciliaciones set firmada_por = auth.uid(), firmada_en = now() where id = p_id;
end $$;

drop function public.erp_conciliacion_ver(uuid);
create function public.erp_conciliacion_ver(p_id uuid)
returns table (id uuid, cuenta_id uuid, cuenta text, moneda text, mes date, saldo_extracto numeric, estado text, diferencia_cierre numeric,
               nota text, saldo_sistema numeric, conciliado numeric, cerrada_por text, firmada_por text, firmada_en timestamptz)
language sql stable security definer set search_path = public as $$
  select k.id, k.cuenta_id, c.banco || coalesce(' · ' || c.ultimos4, ''), c.moneda, k.mes, k.saldo_extracto, k.estado, k.diferencia, k.nota,
         public.erp__saldo_cuenta(k.cuenta_id, (k.mes + interval '1 month - 1 day')::date), public.erp__conciliado_hasta(k.id), u.nombre,
         (select uf.nombre from public.usuarios uf where uf.id = k.firmada_por), k.firmada_en
    from public.erp_conciliaciones k join public.cuentas_bancarias c on c.id = k.cuenta_id left join public.usuarios u on u.id = k.cerrada_por
   where public.erp_acceso() and k.id = p_id
$$;


-- 4 y 5. Lista de control y paquete del cierre ------------------------------------------------------------------------
create or replace function public.erp__cierre_control(p_mes date)
returns table (orden int, clave text, titulo text, cantidad bigint, detalle text, bloquea boolean, enlace text)
language sql stable security definer set search_path = public as $$
  with p as (select date_trunc('month', p_mes)::date m, (date_trunc('month', p_mes) + interval '1 month - 1 day')::date f)
  select 1, 'compras', 'Compras sin aprobar o sin recibir', count(*), 'Hasta el último día del mes', true, '/erp/compras'
    from public.erp_compras k, p where k.estado in ('registrada', 'aprobada') and k.fecha <= p.f
  union all
  select 2, 'cobros', 'Cobros sin confirmar', count(*), 'Incluye cheques cuya fecha de cobro ya pasó', true, '/erp/firmas'
    from public.erp_cobros k, p
   where (k.estado = 'registrado' and k.fecha <= p.f) or (k.estado = 'en_cartera' and coalesce(k.cheque_fecha, k.fecha) <= p.f)
  union all
  select 3, 'caja_chica', 'Caja chica sin rendir o sin reponer',
         (select count(*) from public.erp_cc_gastos g where g.estado = 'registrado' and g.rendicion_id is null and g.fecha <= p.f)
         + (select count(*) from public.erp_cc_rendiciones r where r.estado = 'presentada'),
         'Gastos sin rendición y rendiciones sin aprobar', true, '/erp/caja-chica'
    from p
  union all
  select 4, 'arqueo', 'Caja chica sin arqueo del mes', count(*), 'Un arqueo dentro del mes, que cuadre o esté ajustado', true, '/erp/caja-chica'
    from public.cuentas_bancarias c, p
   where c.fondo_fijo is not null and c.activa and c.creado_en::date <= p.f
     and not exists (select 1 from public.erp_arqueos a where a.caja_id = c.id and a.fecha between p.m and p.f and a.estado in ('cuadra', 'ajustado'))
  union all
  select 5, 'bancos', 'Cuentas de banco sin conciliar el mes', count(*), 'Conciliación del mes cerrada por la contadora', true, '/erp/conciliacion'
    from public.cuentas_bancarias c, p
   where c.clase = 'banco' and c.activa and c.creado_en::date <= p.f
     and not exists (select 1 from public.erp_conciliaciones k where k.cuenta_id = c.id and k.mes = p.m and k.estado = 'cerrada')
  union all
  select 6, 'ajustes', 'Ajustes de cierre por aprobar', count(*), 'Correcciones de meses anteriores', true, '/erp/firmas'
    from public.erp_ajustes_cierre j where j.estado = 'propuesto'
  union all
  select 7, 'soya', 'Lotes de soya sin precio aprobado', count(*),
         coalesce(to_char(sum((select sum(public.erp_kilos_recepcion(lc.recepcion_id)) from public.erp_lote_camiones lc where lc.lote_id = l.id)),
                          'FM999G999G990') || ' kg sin precio; no impide cerrar', 'No impide cerrar'),
         false, '/erp/soya'
    from public.erp_lotes_soya l where l.estado <> 'aprobado'
  union all
  select 8, 'bancos_firma', 'Conciliaciones sin la firma del Gerente General', count(*),
         'La contadora concilia; el Gerente General revisa y firma. No impide cerrar', false, '/erp/conciliacion'
    from public.erp_conciliaciones k, p where k.mes = p.m and k.estado = 'cerrada' and k.firmada_por is null
$$;

create or replace function public.erp__cierre_paquete(p_mes date) returns jsonb
language sql stable security definer set search_path = public as $$
  with p as (
    select date_trunc('month', p_mes)::date m, (date_trunc('month', p_mes) + interval '1 month - 1 day')::date f,
           public.tipo_cambio_del_dia((date_trunc('month', p_mes) + interval '1 month - 1 day')::date) tc
  ), mov as (
    select x.* from public.erp__movimientos() x, p where x.fecha <= p.f
  ), cuentas as (
    select c.banco || coalesce(' · ' || c.ultimos4, '') nombre, c.clase, c.moneda, c.fondo_fijo is not null caja_chica,
           coalesce(sum(x.monto) filter (where x.fecha < p.m), 0) inicio,
           coalesce(sum(x.monto) filter (where x.fecha >= p.m and x.monto > 0), 0) entradas,
           coalesce(-sum(x.monto) filter (where x.fecha >= p.m and x.monto < 0), 0) salidas,
           coalesce(sum(x.monto), 0) fin
      from public.cuentas_bancarias c cross join p left join mov x on x.cuenta_id = c.id
     where c.activa or exists (select 1 from mov y where y.cuenta_id = c.id)
     group by c.id, c.banco, c.ultimos4, c.clase, c.moneda, c.fondo_fijo
  ), fac as (
    select f.id, f.tercero_id, f.moneda,
           f.total - coalesce((select sum(a.monto) from public.erp_cobro_aplicaciones a, p where a.factura_id = f.id and a.activa and a.fecha <= p.f), 0)
                   - coalesce((select sum(n.monto) from public.erp_notas_credito n, p where n.factura_id = f.id and n.estado = 'aprobada' and n.fecha <= p.f), 0) saldo,
           public.erp__vence(f.id) vence
      from public.erp_facturas f, p where f.estado = 'emitida' and f.fecha <= p.f
  ), deben as (
    select t.nombre cliente, fac.moneda, sum(fac.saldo) saldo, coalesce(sum(fac.saldo) filter (where fac.vence <= (select f from p)), 0) vencido
      from fac join public.terceros t on t.id = fac.tercero_id where fac.saldo > 0 group by t.nombre, fac.moneda
  ), debemos as (
    select t.nombre tercero, l.moneda, sum(l.monto) saldo
      from public.erp_libro l join public.terceros t on t.id = l.tercero_id, p
     where l.fecha <= p.f group by t.nombre, l.moneda having sum(l.monto) <> 0
  )
  select jsonb_build_object(
    'mes', p.m, 'desde', p.m, 'hasta', p.f, 'tc_cierre', p.tc, 'generado_en', now(),
    'cuentas', coalesce((select jsonb_agg(to_jsonb(c) order by c.clase, c.caja_chica, c.moneda, c.nombre) from cuentas c), '[]'),
    'compras', coalesce((select jsonb_agg(jsonb_build_object('numero', k.numero, 'fecha', k.fecha, 'proveedor', t.nombre, 'con_factura', k.con_factura,
                                  'factura_numero', k.factura_numero, 'moneda', k.moneda, 'total', k.total, 'estado', k.estado) order by k.fecha, k.numero)
                           from public.erp_compras k join public.terceros t on t.id = k.tercero_id
                          where k.fecha between p.m and p.f and k.estado not in ('anulada', 'rechazada')), '[]'),
    'ventas', coalesce((select jsonb_agg(jsonb_build_object('numero', f.numero, 'fecha', f.fecha, 'cliente', t.nombre, 'moneda', f.moneda, 'total', f.total,
                                 'tc', f.tc, 'total_bs', round(case when f.moneda = 'USD' then f.total * f.tc else f.total end, 2)) order by f.fecha, f.numero_int)
                          from public.erp_facturas f join public.terceros t on t.id = f.tercero_id
                         where f.fecha between p.m and p.f and f.estado = 'emitida'), '[]'),
    'notas_credito', coalesce((select jsonb_agg(jsonb_build_object('numero', n.numero, 'fecha', n.fecha, 'cliente', t.nombre, 'factura', f.numero,
                                 'moneda', n.moneda, 'monto', n.monto, 'motivo', n.motivo) order by n.fecha, n.numero)
                          from public.erp_notas_credito n join public.erp_facturas f on f.id = n.factura_id join public.terceros t on t.id = n.tercero_id
                         where n.fecha between p.m and p.f and n.estado = 'aprobada'), '[]'),
    'conciliaciones', coalesce((select jsonb_agg(jsonb_build_object('cuenta', c.banco || coalesce(' · ' || c.ultimos4, ''), 'moneda', c.moneda,
                                 'estado', coalesce(k.estado, 'sin abrir'), 'saldo_extracto', k.saldo_extracto, 'diferencia', k.diferencia, 'nota', k.nota,
                                 'saldo_sistema', (select coalesce(sum(x.monto), 0) from mov x where x.cuenta_id = c.id),
                                 'firmada_por', (select u.nombre from public.usuarios u where u.id = k.firmada_por), 'firmada_en', k.firmada_en)
                                 order by c.moneda, c.banco)
                          from public.cuentas_bancarias c left join public.erp_conciliaciones k on k.cuenta_id = c.id and k.mes = p.m
                         where c.clase = 'banco' and (c.activa or k.id is not null)), '[]'),
    'arqueos', coalesce((select jsonb_agg(jsonb_build_object('numero', a.numero, 'caja', c.banco, 'fecha', a.fecha, 'contado', a.contado,
                                 'saldo_sistema', a.saldo_sistema, 'diferencia', a.diferencia, 'estado', a.estado) order by a.fecha, a.numero)
                          from public.erp_arqueos a join public.cuentas_bancarias c on c.id = a.caja_id
                         where a.fecha between p.m and p.f and a.estado <> 'rechazado'), '[]'),
    'nos_deben', coalesce((select jsonb_agg(jsonb_build_object('cliente', d.cliente, 'moneda', d.moneda, 'saldo', d.saldo, 'vencido', d.vencido,
                                 'saldo_bs', round(case when d.moneda = 'USD' then d.saldo * p.tc else d.saldo end, 2)) order by d.moneda, d.saldo desc)
                          from deben d), '[]'),
    'debemos', coalesce((select jsonb_agg(jsonb_build_object('tercero', d.tercero, 'moneda', d.moneda, 'saldo', d.saldo) order by d.moneda, d.saldo desc)
                          from debemos d), '[]'),
    'dif_cambio_bs', coalesce((select sum(a.dif_cambio_bs) from public.erp_cobro_aplicaciones a where a.activa and a.fecha between p.m and p.f), 0)
                     + coalesce((select sum(x.dif_cambio_bs) from public.erp_traspasos x where x.estado = 'hecho' and x.fecha between p.m and p.f), 0),
    'ajustes', coalesce((select jsonb_agg(jsonb_build_object('numero', j.numero, 'fecha', j.fecha, 'corrige', j.documento, 'mes_original', j.mes_original,
                                 'moneda', j.moneda, 'monto', j.monto, 'motivo', j.motivo) order by j.numero)
                          from public.erp_ajustes_cierre j where j.estado = 'aprobado' and j.fecha between p.m and p.f), '[]')
  )
  from p
$$;

-- 6. Posición diaria: el cheque en cartera entra al flujo en su fecha de cobro -------------------------------------------
create or replace function public.erp_posicion(p_dias int default 7) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_hoy date := public.erp__hoy();
  v_dias int := case when p_dias = 30 then 30 else 7 end;
  v_hasta date;
  v_tc numeric := public.tipo_cambio_del_dia(public.erp__hoy());
  v_dia int := public.erp__dia_pagos();
  v_prox date;
begin
  if not public.erp__ve_cierre() then raise exception 'La posición la ven el Gerente General, el Jefe administrativo financiero, el auxiliar y la contadora.'; end if;
  v_hasta := v_hoy + v_dias;
  v_prox := case when v_dia is null then v_hoy else v_hoy + ((v_dia - extract(isodow from v_hoy)::int + 7) % 7) end;
  return (
    with cuentas as (
      select c.id, c.banco || coalesce(' · ' || c.ultimos4, '') nombre, c.clase, c.moneda, c.fondo_fijo is not null caja_chica,
             public.erp__saldo_cuenta(c.id, null) saldo
        from public.cuentas_bancarias c where c.activa
    ), fac as (
      select f.id, f.numero, f.tercero_id, t.nombre cliente, f.moneda, public.erp__saldo_factura(f.id) saldo, public.erp__vence(f.id) vence
        from public.erp_facturas f join public.terceros t on t.id = f.tercero_id where f.estado = 'emitida'
    ), chq as (
      select k.tercero_id, k.moneda, sum(k.importe) importe from public.erp_cobros k where k.estado = 'en_cartera' group by 1, 2
    ), fac_neta as (
      -- Lo que cubren los cheques en cartera del cliente se descuenta de sus facturas más antiguas (entra con el cheque).
      select f.*, f.saldo - greatest(0, least(f.saldo, coalesce(c.importe, 0)
               - coalesce(sum(f.saldo) over (partition by f.tercero_id, f.moneda order by f.vence nulls last, f.numero
                                             rows between unbounded preceding and 1 preceding), 0))) neto
        from fac f left join chq c on c.tercero_id = f.tercero_id and c.moneda = f.moneda where f.saldo > 0
    ), previstos as (
      select g.*, greatest(v_hoy, case when g.propuesta_id is not null then (select fecha_pago from public.erp_propuestas_pago pp where pp.id = g.propuesta_id)
                                       when g.urgente then v_hoy else v_prox end) dia
        from public.erp_pagos g where g.estado = 'aprobado' or (g.estado = 'registrado' and g.propuesta_id is not null)
    ), compras as (
      select k.id, k.numero, t.nombre proveedor, k.moneda, k.fecha + coalesce(k.plazo_dias, 0) vence,
             k.total - coalesce((select sum(g.monto) from public.erp_pagos g where g.origen_tipo = 'compra' and g.origen_id = k.id
                                    and (g.estado = 'pagado' or g.id in (select id from previstos))), 0) saldo
        from public.erp_compras k join public.terceros t on t.id = k.tercero_id where k.estado = 'recibida'
    ), libro as (
      select l.tercero_id, l.moneda, sum(l.monto) saldo from public.erp_libro l group by 1, 2
    ), mon as (select unnest(array['BOB', 'USD']) moneda), flujo as (
      select f.vence fecha, 'entrada' tipo, format('Factura %s · %s', f.numero, f.cliente) concepto, f.moneda, f.neto monto, '/erp/cobros' enlace
        from fac_neta f where f.neto > 0 and f.vence between v_hoy and v_hasta
      union all
      select greatest(v_hoy, coalesce(k.cheque_fecha, k.fecha)), 'entrada', format('Cheque %s · %s (en cartera)', k.cheque_numero, t.nombre),
             k.moneda, k.importe, '/erp/cobros'
        from public.erp_cobros k join public.terceros t on t.id = k.tercero_id
       where k.estado = 'en_cartera' and coalesce(k.cheque_fecha, k.fecha) <= v_hasta
      union all
      select g.dia, 'salida', format('%s %s · %s%s', case g.tipo when 'anticipo' then 'Anticipo' else 'Pago' end, g.numero, t.nombre,
                                     case when g.estado = 'registrado' then ' (en propuesta, sin firma)' when g.urgente then ' (urgente)' else '' end),
             g.moneda, g.monto, '/erp/propuestas'
        from previstos g join public.terceros t on t.id = g.tercero_id where g.dia <= v_hasta
      union all
      select k.vence, 'salida', format('Compra %s · %s (vence)', k.numero, k.proveedor), k.moneda, k.saldo, '/erp/compras'
        from compras k where k.saldo > 0 and k.vence between v_hoy and v_hasta
    )
    select jsonb_build_object(
      'hoy', v_hoy, 'dias', v_dias, 'hasta', v_hasta, 'tc', v_tc, 'proximo_pago', v_prox, 'dia_pagos', v_dia,
      'cuentas', coalesce((select jsonb_agg(jsonb_build_object('nombre', c.nombre, 'clase', c.clase, 'moneda', c.moneda, 'caja_chica', c.caja_chica,
                                   'saldo', c.saldo) order by c.clase, c.caja_chica, c.moneda, c.nombre) from cuentas c), '[]'),
      'totales', (select jsonb_build_object('BOB', coalesce(sum(saldo) filter (where moneda = 'BOB'), 0), 'USD', coalesce(sum(saldo) filter (where moneda = 'USD'), 0),
                                            'total_bs', round(coalesce(sum(case when moneda = 'USD' then saldo * v_tc else saldo end), 0), 2)) from cuentas),
      'cobrar', (select jsonb_object_agg(m.moneda, jsonb_build_object(
                    'vencido', coalesce((select sum(saldo) from fac where moneda = m.moneda and saldo > 0 and vence < v_hoy), 0),
                    'periodo', coalesce((select sum(saldo) from fac where moneda = m.moneda and saldo > 0 and vence between v_hoy and v_hasta), 0),
                    'despues', coalesce((select sum(saldo) from fac where moneda = m.moneda and saldo > 0 and vence > v_hasta), 0),
                    'sin_fecha', coalesce((select sum(saldo) from fac where moneda = m.moneda and saldo > 0 and vence is null), 0),
                    'a_favor', coalesce((select sum(public.erp__disponible(k.id)) from public.erp_cobros k where k.moneda = m.moneda and k.estado = 'confirmado'), 0)))
                   from mon m),
      'pagar', (select jsonb_object_agg(m.moneda, jsonb_build_object(
                    'vencido', coalesce((select sum(saldo) from compras where moneda = m.moneda and saldo > 0 and vence < v_hoy), 0),
                    'periodo', coalesce((select sum(saldo) from compras where moneda = m.moneda and saldo > 0 and vence between v_hoy and v_hasta), 0),
                    'despues', coalesce((select sum(saldo) from compras where moneda = m.moneda and saldo > 0 and vence > v_hasta), 0),
                    'sin_fecha', greatest(coalesce((select sum(saldo) from libro where moneda = m.moneda and saldo > 0), 0)
                                          - coalesce((select sum(saldo) from compras where moneda = m.moneda and saldo > 0), 0), 0),
                    'anticipos_dados', coalesce((select -sum(saldo) from libro where moneda = m.moneda and saldo < 0), 0)))
                  from mon m),
      'flujo', coalesce((select jsonb_agg(to_jsonb(x) order by x.fecha, x.tipo, x.concepto) from flujo x), '[]'),
      'cheques', coalesce((select jsonb_agg(jsonb_build_object('numero', k.numero, 'cliente', t.nombre, 'cheque', k.cheque_numero, 'banco', k.cheque_banco,
                                   'fecha', k.cheque_fecha, 'moneda', k.moneda, 'importe', k.importe) order by k.cheque_fecha, k.numero)
                           from public.erp_cobros k join public.terceros t on t.id = k.tercero_id where k.estado = 'en_cartera'), '[]'),
      'soya', (select jsonb_build_object('lotes', count(*),
                     'kg', coalesce(sum((select sum(public.erp_kilos_recepcion(lc.recepcion_id)) from public.erp_lote_camiones lc where lc.lote_id = l.id)), 0))
                 from public.erp_lotes_soya l where l.estado <> 'aprobado')
    )
  );
end $$;

-- 7. Caja chica: aviso de rendir ----------------------------------------------------------------------------------------
drop function public.erp_cc_estado();
create function public.erp_cc_estado()
returns table (caja_id uuid, nombre text, fondo numeric, saldo numeric, custodio text, soy_custodio boolean, por_rendir numeric,
               gastos_por_rendir bigint, ultima_rendicion timestamptz, ultimo_arqueo date, rendicion_presentada uuid,
               toca_rendir boolean, toca_rendir_motivo text)
language sql stable security definer set search_path = public as $$
  select c.id, c.banco, c.fondo_fijo, public.erp__saldo_cuenta(c.id, null), u.nombre, c.custodio_id = auth.uid(),
         coalesce((select sum(g.monto) from public.erp_cc_gastos g where g.caja_id = c.id and g.estado = 'registrado' and g.rendicion_id is null), 0),
         (select count(*) from public.erp_cc_gastos g where g.caja_id = c.id and g.estado = 'registrado' and g.rendicion_id is null),
         (select max(r.presentada_en) from public.erp_cc_rendiciones r where r.caja_id = c.id),
         (select max(a.fecha) from public.erp_arqueos a where a.caja_id = c.id),
         (select r.id from public.erp_cc_rendiciones r where r.caja_id = c.id and r.estado = 'presentada' limit 1),
         z.toca, case when not z.toca then null
                      when z.gastado >= c.fondo_fijo * 0.5 then format('Se gastó el %s %% del fondo', round(100 * z.gastado / c.fondo_fijo))
                      else format('Pasaron %s días desde la última rendición', public.erp__hoy() - z.desde) end
    from public.cuentas_bancarias c left join public.usuarios u on u.id = c.custodio_id
    cross join lateral (
      -- Toca rendir: hay gastos sin rendir, no hay una rendición presentada y se gastó la mitad del fondo o pasó una semana
      -- desde la última rendición (sin rendiciones, desde el gasto más antiguo sin rendir).
      select y.*, y.gastos > 0 and not y.presentada
                  and ((c.fondo_fijo > 0 and y.gastado >= c.fondo_fijo * 0.5) or y.desde <= public.erp__hoy() - 7) toca
        from (select count(*) gastos, coalesce(sum(g.monto), 0) gastado,
                     coalesce((select (max(r.presentada_en) at time zone 'America/La_Paz')::date from public.erp_cc_rendiciones r where r.caja_id = c.id),
                              min(g.fecha)) desde,
                     exists (select 1 from public.erp_cc_rendiciones r where r.caja_id = c.id and r.estado = 'presentada') presentada
                from public.erp_cc_gastos g where g.caja_id = c.id and g.estado = 'registrado' and g.rendicion_id is null) y
    ) z
   where public.erp_acceso() and c.fondo_fijo is not null and c.activa
   order by c.banco
$$;

create or replace function public.erp_pendientes_caja()
returns table (clase text, id uuid, numero bigint, tercero text, descripcion text, moneda text, monto numeric,
               registrado_por text, registrado_en timestamptz, nivel text, puedo_aprobar boolean)
language sql stable security definer set search_path = public as $$
  select * from (
    select 'saldo_inicial'::text, s.cuenta_id, null::bigint, c.banco || coalesce(' · ' || c.ultimos4, ''), format('Saldo inicial al %s', to_char(s.fecha, 'DD/MM/YYYY')),
           c.moneda, s.monto, u.nombre, s.registrado_en, 'Gerente General'::text, public.erp_puede_aprobar('soya', null, s.registrado_por)
      from public.erp_saldos_iniciales s join public.cuentas_bancarias c on c.id = s.cuenta_id left join public.usuarios u on u.id = s.registrado_por
     where s.estado = 'registrado'
    union all
    select 'cambio', x.id, x.numero, o.banco || ' → ' || d.banco,
           format('Cambio de dólares en %s', case x.lugar when 'banco' then 'el banco' else 'casa de cambio' end),
           o.moneda, x.monto_origen, u.nombre, x.registrado_en, 'Gerente General', public.erp_es_gg()
      from public.erp_traspasos x join public.cuentas_bancarias o on o.id = x.origen_id join public.cuentas_bancarias d on d.id = x.destino_id
      left join public.usuarios u on u.id = x.registrado_por
     where x.tipo = 'cambio' and x.estado = 'registrado'
    union all
    select 'rendicion', r.id, r.numero, c.banco, format('Rendición de caja chica (%s gastos)', (select count(*) from public.erp_cc_gastos g where g.rendicion_id = r.id)),
           'BOB', r.total, u.nombre, r.presentada_en, 'Jefe adm. financiero',
           r.presentada_por is distinct from auth.uid() and c.custodio_id is distinct from auth.uid()
             and (coalesce(public.erp_cargo() = 'jefe_adm_financiero', false)
                  or (public.erp_es_gg() and public.erp_cargo_de(c.custodio_id) = 'jefe_adm_financiero'))
      from public.erp_cc_rendiciones r join public.cuentas_bancarias c on c.id = r.caja_id left join public.usuarios u on u.id = r.presentada_por
     where r.estado = 'presentada'
    union all
    select 'arqueo', a.id, a.numero, c.banco, format('Ajuste por arqueo: contado %s, sistema %s', a.contado, a.saldo_sistema),
           c.moneda, a.diferencia, u.nombre, a.hecho_en, 'Gerente General', public.erp_puede_aprobar('soya', null, a.hecho_por)
      from public.erp_arqueos a join public.cuentas_bancarias c on c.id = a.caja_id left join public.usuarios u on u.id = a.hecho_por
     where a.estado = 'por_aprobar'
    union all
    select 'rendir_caja_chica', e.caja_id, null, e.nombre, 'Toca rendir la caja chica: ' || e.toca_rendir_motivo, 'BOB', e.por_rendir, e.custodio,
           (select min(g.registrado_en) from public.erp_cc_gastos g where g.caja_id = e.caja_id and g.estado = 'registrado' and g.rendicion_id is null),
           'Custodio de la caja chica', false
      from public.erp_cc_estado() e where e.toca_rendir
  ) x
   where public.erp_acceso()
$$;

-- 9a. Control de despacho encendido (decisión del dueño) ---------------------------------------------------------------
insert into public.configuracion (clave, valor) values ('erp_control_despacho', 'true'::jsonb)
on conflict (clave) do update set valor = excluded.valor, actualizado_en = now();

-- 9b. Producción (y báscula) confirma la llegada de la compra -----------------------------------------------------------
-- Quien pidió (producción) o administración confirma que llegó: recién ahí nace la deuda.
create or replace function public.erp_compra_recibir(p_id uuid, p_factura_numero text) returns void
language plpgsql security definer set search_path = public as $$
declare
  k record;
begin
  if not (public.erp_registra() or public.tiene_perfil('produccion')) then
    raise exception 'No tiene permiso para confirmar la recepción.';
  end if;
  select * into k from public.erp_compras where id = p_id for update;
  if not found or k.estado <> 'aprobada' then raise exception 'Solo se recibe una compra aprobada.'; end if;
  update public.erp_compras set estado = 'recibida', recibido_por = auth.uid(), recibido_en = now(),
         factura_numero = coalesce(nullif(btrim(p_factura_numero), ''), factura_numero),
         con_factura = con_factura or nullif(btrim(p_factura_numero), '') is not null
   where id = p_id;
  perform public.erp__asentar(k.tercero_id, k.moneda, current_date, 'deuda',
    format('Compra %s%s', k.numero, coalesce(' · factura ' || coalesce(nullif(btrim(p_factura_numero), ''), k.factura_numero), '')),
    k.total, 'compra', p_id);
end $$;

-- 9c. La venta nacional a crédito espera la aprobación del Gerente General ----------------------------------------------
-- ¿El usuario actual aprueba esta venta? Exportación: el Gerente General. Nacional a crédito: el Gerente General; si él la
-- registró, el Jefe adm. financiero. Nadie aprueba lo que registró.
create function public.erp_aprueba_venta(p_tipo text, p_registrado_por uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select case when p_tipo = 'exportacion' then public.erp_es_gg()
              when p_registrado_por is not distinct from auth.uid() then false
              else public.erp_confirma_cobro(p_registrado_por) end
$$;

create or replace function public.erp_venta_registrar(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_id uuid;
  v_tipo text := p->>'tipo';
  v_estado text;
begin
  if not public.erp_vende() then raise exception 'Solo Comercial o administración registran ventas.'; end if;
  if v_tipo not in ('exportacion', 'nacional') then raise exception 'Indique si la venta es de exportación o nacional.'; end if;
  if nullif(p->>'tercero_id', '') is null then raise exception 'Elija el cliente.'; end if;
  perform public.erp__exigir_documento((p->>'tercero_id')::uuid);
  if v_tipo = 'exportacion' and coalesce(p->>'documento', '') not in ('proforma', 'contrato') then
    raise exception 'Una exportación se registra con su proforma o contrato.';
  end if;
  -- Exportación: la aprueba el Gerente General (si él la registra, queda aprobada). Nacional al contado o anticipada: el precio
  -- ya viene confirmado. Nacional a crédito: espera al Gerente General (o al Jefe adm. financiero si la registró él).
  v_estado := case when v_tipo = 'exportacion' then case when public.erp_es_gg() then 'aprobada' else 'registrada' end
                   when coalesce(p->>'forma_pago', 'contado') in ('contado', 'anticipado') then 'aprobada'
                   else 'registrada' end;
  insert into public.erp_ventas (tipo, documento, referencia, tercero_id, cotizacion_id, contrato_id, pedido_id, producto_id, toneladas,
                                 moneda, precio_t, incoterm, forma_pago, anticipo_aplicacion, anticipo_pct, plazo_dias, plazo_desde,
                                 facturacion, flete, nota, estado, registrado_por, decidido_por, decidido_en)
  values (v_tipo, coalesce(p->>'documento', 'pedido'), nullif(btrim(p->>'referencia'), ''), (p->>'tercero_id')::uuid,
          nullif(p->>'cotizacion_id', '')::uuid, nullif(p->>'contrato_id', '')::uuid, nullif(p->>'pedido_id', '')::uuid,
          nullif(p->>'producto_id', '')::uuid, nullif(p->>'toneladas', '')::numeric, coalesce(p->>'moneda', 'USD'),
          (p->>'precio_t')::numeric, nullif(btrim(p->>'incoterm'), ''), coalesce(p->>'forma_pago', 'contado'),
          coalesce(nullif(p->>'anticipo_aplicacion', ''), 'proporcional'),
          coalesce(nullif(p->>'anticipo_pct', '')::numeric, case when p->>'forma_pago' = 'anticipado' then 100 end),
          coalesce(nullif(p->>'plazo_dias', '')::integer, 0), coalesce(nullif(p->>'plazo_desde', ''), 'factura'),
          coalesce(nullif(p->>'facturacion', ''), 'camion'), coalesce(nullif(p->>'flete', ''), 'incluido'),
          nullif(btrim(p->>'nota'), ''), v_estado, auth.uid(),
          case when v_estado = 'aprobada' then auth.uid() end, case when v_estado = 'aprobada' then now() end)
  returning id into v_id;
  return v_id;
end $$;

create or replace function public.erp_venta_decidir(p_id uuid, p_aprobar boolean, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare
  v public.erp_ventas;
begin
  select * into v from public.erp_ventas where id = p_id for update;
  if not found or v.estado <> 'registrada' then raise exception 'La venta no está esperando aprobación.'; end if;
  if not public.erp_aprueba_venta(v.tipo, v.registrado_por) then
    if v.tipo = 'exportacion' then raise exception 'Las proformas y contratos de exportación los aprueba el Gerente General.'; end if;
    raise exception 'La venta nacional a crédito la aprueba el Gerente General (si él la registró, el Jefe administrativo financiero); nadie aprueba lo que registró.';
  end if;
  if not p_aprobar and coalesce(btrim(p_motivo), '') = '' then raise exception 'Indique el motivo del rechazo.'; end if;
  update public.erp_ventas set estado = case when p_aprobar then 'aprobada' else 'rechazada' end,
         motivo = nullif(btrim(p_motivo), ''), decidido_por = auth.uid(), decidido_en = now() where id = p_id;
end $$;

-- Bandeja «Por aprobar»: la venta nacional a crédito también espera su firma (copia de la 20280316000100, cambia la venta).
create or replace function public.erp_pendientes_ventas()
returns table (clase text, id uuid, numero bigint, tercero text, descripcion text, moneda text, monto numeric, registrado_por text,
               registrado_en timestamptz, nivel text, puedo_aprobar boolean)
language sql stable security definer set search_path = public as $$
  select * from (
    select 'venta', v.id, v.numero, t.nombre,
           case when v.tipo = 'exportacion'
                then 'Exportación · ' || v.documento || coalesce(' ' || v.referencia, '') || ' · ' || v.incoterm || ' · ' || coalesce(v.toneladas || ' t', '')
                     || ' a ' || v.precio_t || '/t'
                else 'Nacional a crédito · ' || v.documento || coalesce(' ' || v.referencia, '') || ' · ' || v.plazo_dias || ' días · '
                     || coalesce(v.toneladas || ' t a ', '') || v.precio_t || '/t' end,
           v.moneda, round(coalesce(v.toneladas, 0) * v.precio_t, 2), u.nombre, v.registrado_en,
           case when v.tipo = 'nacional' and public.erp_cargo_de(v.registrado_por) = 'gerente_general' then 'Jefe adm. financiero' else 'Gerente General' end,
           public.erp_aprueba_venta(v.tipo, v.registrado_por)
      from public.erp_ventas v join public.terceros t on t.id = v.tercero_id left join public.usuarios u on u.id = v.registrado_por
     where v.estado = 'registrada'
    union all
    select 'cobro', k.id, k.numero, t.nombre,
           initcap(k.tipo) || ' · ' || k.medio || case when k.medio = 'cheque' then ' (cobrar el ' || to_char(k.cheque_fecha, 'DD/MM') || ')' else '' end
             || case when k.comision > 0 then ' · comisión ' || k.comision else '' end,
           k.moneda, k.importe, u.nombre, k.registrado_en,
           case when public.erp_cargo_de(k.registrado_por) = 'gerente_general' then 'Jefe adm. financiero' else 'Gerente General' end,
           public.erp_confirma_cobro(k.registrado_por)
      from public.erp_cobros k join public.terceros t on t.id = k.tercero_id left join public.usuarios u on u.id = k.registrado_por
     where k.estado in ('registrado', 'en_cartera')
    union all
    select 'nota_credito', n.id, n.numero, t.nombre, 'Nota de crédito · factura ' || f.numero || ' · ' || n.motivo, n.moneda, n.monto,
           u.nombre, n.registrado_en, 'Gerente General', public.erp_es_gg()
      from public.erp_notas_credito n join public.erp_facturas f on f.id = n.factura_id join public.terceros t on t.id = n.tercero_id
      left join public.usuarios u on u.id = n.registrado_por
     where n.estado = 'propuesta'
    union all
    select 'cxc_inicial', s.id, s.numero, t.nombre,
           'Saldo inicial por cobrar · documento ' || s.documento || ' del ' || to_char(s.fecha, 'DD/MM/YYYY') || ' · vence el '
             || to_char(s.vence, 'DD/MM/YYYY') || coalesce(' · ' || s.nota, ''),
           s.moneda, s.monto, u.nombre, s.registrado_en,
           case when public.erp_cargo_de(s.registrado_por) = 'gerente_general' then 'Jefe adm. financiero' else 'Gerente General' end,
           s.registrado_por is distinct from auth.uid() and public.erp_confirma_cobro(s.registrado_por)
      from public.erp_cxc_iniciales s join public.terceros t on t.id = s.tercero_id left join public.usuarios u on u.id = s.registrado_por
     where s.estado = 'registrado'
  ) x (clase, id, numero, tercero, descripcion, moneda, monto, registrado_por, registrado_en, nivel, puedo_aprobar)
  where public.erp_acceso()
  order by puedo_aprobar desc, registrado_en
$$;

-- Seguridad: las funciones que se volvieron a crear (y las nuevas) solo para usuarios con sesión.
revoke all on function public.erp_cc_estado(), public.erp_conciliacion_ver(uuid), public.erp_conciliacion_firmar(uuid),
  public.erp_aprueba_venta(text, uuid) from public, anon;
grant execute on function public.erp_cc_estado(), public.erp_conciliacion_ver(uuid), public.erp_conciliacion_firmar(uuid),
  public.erp_aprueba_venta(text, uuid) to authenticated;

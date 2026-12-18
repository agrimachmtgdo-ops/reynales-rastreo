-- Reversión de 20280329000100_erp_recepcion_parcial_firma_conciliacion: compras sin recepción parcial ni tipo (bien o servicio),
-- erp_compra_recibir(uuid, text) y erp_conciliacion_cerrar(uuid, text) como antes, sin devolución ni firma de varias
-- conciliaciones. El almacenamiento «erp» queda (vacío): Supabase no deja borrarlo por SQL. Las funciones vuelven a su versión de 20280320000100 (o de su fase).
-- Se detiene si hay datos que se perderían: recepciones registradas, compras parciales o de servicio, conciliaciones con
-- extracto adjunto o devueltas, o archivos en el almacenamiento «erp».
do $$
begin
  if exists (select 1 from public.erp_compra_recepciones) then
    raise exception 'Ya hay recepciones de compras registradas: se perdería el detalle de lo que llegó. Revise antes de revertir.';
  end if;
  if exists (select 1 from public.erp_compras where estado = 'parcial' or tipo = 'servicio' or saldo_cerrado_por is not null) then
    raise exception 'Hay compras parciales, de servicio o con saldo cerrado: se perdería ese dato. Revise antes de revertir.';
  end if;
  if exists (select 1 from public.erp_conciliaciones where extracto_ruta is not null or devuelta_en is not null)
     or exists (select 1 from public.erp_conciliacion_devoluciones) then
    raise exception 'Hay conciliaciones con extracto adjunto o devueltas: se perdería ese dato. Revise antes de revertir.';
  end if;
  if exists (select 1 from storage.objects where bucket_id = 'erp') then
    raise exception 'Hay archivos en el almacenamiento «erp»: se perderían. Revise antes de revertir.';
  end if;
end $$;

-- Funciones nuevas.
drop function if exists public.erp_compra_recibir(uuid, jsonb, text, text, text);
drop function if exists public.erp_compra_cerrar_saldo(uuid, text);
drop function if exists public.erp_compras_por_llegar();
drop function if exists public.erp_compra_para_recibir(uuid);
drop function if exists public.erp_compra_recepciones_lista(integer);
drop function if exists public.erp_conciliacion_cerrar(uuid, text, text);
drop function if exists public.erp_conciliacion_devolver(uuid, text);
drop function if exists public.erp_conciliacion_firmar_varias(uuid[]);
drop function if exists public.erp_compras_lista(text);
drop function if exists public.erp_conciliaciones_lista();
drop function if exists public.erp_conciliacion_ver(uuid);

-- Funciones como estaban.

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


create function public.erp_conciliacion_cerrar(p_id uuid, p_nota text) returns void
language plpgsql security definer set search_path = public as $$
declare
  k record;
  v_dif numeric;
begin
  if not public.erp_concilia() then raise exception 'La conciliación la cierra la contadora.'; end if;
  select * into k from public.erp_conciliaciones where id = p_id for update;
  if not found or k.estado <> 'abierta' then raise exception 'Esa conciliación ya está cerrada.'; end if;
  if k.saldo_extracto is null then raise exception 'Anote el saldo del extracto.'; end if;
  v_dif := k.saldo_extracto - public.erp__conciliado_hasta(p_id);
  if v_dif <> 0 and coalesce(length(btrim(p_nota)), 0) < 3 then raise exception 'Queda una diferencia de %: escriba la explicación.', v_dif; end if;
  update public.erp_conciliaciones set estado = 'cerrada', diferencia = v_dif, nota = nullif(btrim(p_nota), ''),
         cerrada_por = auth.uid(), cerrada_en = now()
   where id = p_id;
end $$;


create function public.erp_compras_lista(p_estado text default null)
returns table (id uuid, numero bigint, fecha date, tercero_id uuid, proveedor text, area text, solicitante text, con_oc boolean,
               moneda text, forma_pago text, plazo_dias integer, con_factura boolean, factura_numero text, total numeric,
               estado text, registrado_por text, motivo text, pagado numeric, puedo_aprobar boolean)
language sql stable security definer set search_path = public as $$
  select k.id, k.numero, k.fecha, k.tercero_id, t.nombre, k.area, k.solicitante, k.con_oc, k.moneda, k.forma_pago, k.plazo_dias,
         k.con_factura, k.factura_numero, k.total, k.estado, u.nombre, k.motivo,
         coalesce((select sum(g.monto) from public.erp_pagos g where g.origen_tipo = 'compra' and g.origen_id = k.id and g.estado = 'pagado'), 0),
         k.estado = 'registrada' and public.erp_puede_aprobar('general', public.erp_bs(k.moneda, k.total), k.registrado_por)
    from public.erp_compras k join public.terceros t on t.id = k.tercero_id
    left join public.usuarios u on u.id = k.registrado_por
   where public.erp_acceso() and (p_estado is null or k.estado = p_estado)
   order by k.numero desc
$$;


create or replace function public.erp_compra_registrar(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_id uuid;
  v_linea jsonb;
  v_total numeric := 0;
begin
  if not public.erp_registra() then raise exception 'No tiene permiso para registrar compras.'; end if;
  if not exists (select 1 from public.terceros where id = (p ->> 'tercero_id')::uuid and activo and fusionado_en is null) then
    raise exception 'Elija el proveedor.';
  end if;
  perform public.erp__exigir_documento((p ->> 'tercero_id')::uuid);
  if jsonb_array_length(coalesce(p -> 'lineas', '[]')) = 0 then raise exception 'Agregue al menos un renglón.'; end if;
  if coalesce((p ->> 'con_factura')::boolean, false) is false and nullif(btrim(p ->> 'factura_numero'), '') is not null then
    raise exception 'Marque «con factura» si anota el número de factura.';
  end if;
  for v_linea in select * from jsonb_array_elements(p -> 'lineas') loop
    v_total := v_total + round((v_linea ->> 'cantidad')::numeric * (v_linea ->> 'precio')::numeric, 2);
  end loop;
  insert into public.erp_compras (tercero_id, fecha, area, solicitante, con_oc, moneda, forma_pago, plazo_dias, con_factura,
                                  factura_numero, nota, total)
  values ((p ->> 'tercero_id')::uuid, coalesce((p ->> 'fecha')::date, current_date), nullif(btrim(p ->> 'area'), ''),
          nullif(btrim(p ->> 'solicitante'), ''), coalesce((p ->> 'con_oc')::boolean, false), p ->> 'moneda',
          p ->> 'forma_pago', nullif(p ->> 'plazo_dias', '')::integer, coalesce((p ->> 'con_factura')::boolean, false),
          nullif(btrim(p ->> 'factura_numero'), ''), nullif(btrim(p ->> 'nota'), ''), v_total)
  returning id into v_id;
  insert into public.erp_compra_lineas (compra_id, descripcion, cantidad, unidad, precio)
  select v_id, btrim(x ->> 'descripcion'), (x ->> 'cantidad')::numeric, nullif(btrim(x ->> 'unidad'), ''), (x ->> 'precio')::numeric
    from jsonb_array_elements(p -> 'lineas') x;
  return v_id;
end $$;


create or replace function public.erp_compra_anular(p_id uuid, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare
  k record;
begin
  if not public.erp_registra() then raise exception 'No tiene permiso para anular compras.'; end if;
  if coalesce(length(btrim(p_motivo)), 0) < 3 then raise exception 'Escriba el motivo de la anulación.'; end if;
  select * into k from public.erp_compras where id = p_id for update;
  if not found or k.estado in ('anulada', 'rechazada') then raise exception 'Esa compra ya está anulada o rechazada.'; end if;
  if k.estado = 'aprobada' or k.estado = 'recibida' then
    if not public.erp_paga() then raise exception 'Una compra aprobada la anula el Jefe administrativo financiero o el Gerente General.'; end if;
  end if;
  if exists (select 1 from public.erp_pagos g where g.origen_tipo = 'compra' and g.origen_id = p_id and g.estado in ('registrado', 'aprobado')) then
    raise exception 'La compra tiene pagos en trámite; anúlelos primero.';
  end if;
  if k.estado = 'recibida' then
    perform public.erp__asentar(k.tercero_id, k.moneda, current_date, 'anulacion',
      format('Anulación compra %s: %s', k.numero, btrim(p_motivo)), -k.total, 'compra', p_id);
  end if;
  update public.erp_compras set estado = 'anulada', motivo = btrim(p_motivo) where id = p_id;
end $$;


create or replace function public.erp_compra_detalle(p_id uuid) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
           'compra', to_jsonb(k) || jsonb_build_object('proveedor', t.nombre, 'documento', t.documento, 'telefono', t.telefono,
                                                     'direccion', t.direccion, 'ciudad', t.ciudad,
                                                     'registrado', (select nombre from public.usuarios where id = k.registrado_por),
                                                     'aprobado', (select nombre from public.usuarios where id = k.aprobado_por)),
           'lineas', coalesce((select jsonb_agg(to_jsonb(x) order by x.descripcion) from public.erp_compra_lineas x where x.compra_id = k.id), '[]'))
    from public.erp_compras k join public.terceros t on t.id = k.tercero_id
   where public.erp_acceso() and k.id = p_id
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


create function public.erp_conciliaciones_lista()
returns table (id uuid, cuenta text, moneda text, mes date, saldo_extracto numeric, estado text, diferencia numeric, pendientes bigint)
language sql stable security definer set search_path = public as $$
  select k.id, c.banco || coalesce(' · ' || c.ultimos4, ''), c.moneda, k.mes, k.saldo_extracto, k.estado, k.diferencia,
         (select count(*) from public.erp_conciliacion_pendientes p where p.conciliacion_id = k.id and p.resuelto_en is null)
    from public.erp_conciliaciones k join public.cuentas_bancarias c on c.id = k.cuenta_id
   where public.erp_acceso()
   order by k.mes desc, c.banco
$$;


revoke all on function public.erp_compra_recibir(uuid, text), public.erp_conciliacion_cerrar(uuid, text), public.erp_compras_lista(text),
  public.erp_conciliacion_ver(uuid), public.erp_conciliaciones_lista() from public, anon;
grant execute on function public.erp_compra_recibir(uuid, text), public.erp_conciliacion_cerrar(uuid, text), public.erp_compras_lista(text),
  public.erp_conciliacion_ver(uuid), public.erp_conciliaciones_lista() to authenticated;

-- Ayudas, tablas y columnas.
drop function if exists public.erp__compra_faltante(uuid);
drop function if exists public.erp__compra_recibido(uuid);
drop function if exists public.erp__compra_lineas_estado(uuid);
drop function if exists public.erp__cant(numeric);
drop policy if exists erp_archivo_leer on storage.objects;
drop policy if exists erp_archivo_subir on storage.objects;
-- El almacenamiento «erp» se deja: en Supabase storage.buckets rechaza el DELETE directo (protect_delete).
-- Si se quiere borrar, se vacía y se borra desde el panel (Storage → erp → Delete bucket).
drop table if exists public.erp_conciliacion_devoluciones;
alter table public.erp_conciliaciones drop column if exists extracto_ruta, drop column if exists devuelta_motivo,
  drop column if exists devuelta_por, drop column if exists devuelta_en;
drop table if exists public.erp_compra_recepcion_lineas;
drop table if exists public.erp_compra_recepciones;
drop function if exists public.erp_recibe_compras();
drop trigger erp_mes_compras on public.erp_compras;
create trigger erp_mes_compras after insert or update on public.erp_compras
  for each row execute function public.erp__bloqueo_mes('fecha', 'total', 'aprobada,recibida');
alter table public.erp_compras drop constraint erp_compras_estado_check;
alter table public.erp_compras add constraint erp_compras_estado_check
  check (estado in ('registrada', 'aprobada', 'recibida', 'rechazada', 'anulada'));
alter table public.erp_compras drop column if exists saldo_cerrado_en, drop column if exists saldo_cerrado_por, drop column if exists tipo;

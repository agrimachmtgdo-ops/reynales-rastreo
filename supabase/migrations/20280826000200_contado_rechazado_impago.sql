-- Venta al contado con el cobro rechazado y todavía impaga: no se carga ni sale (cuarta ronda, corrección obligatoria).
--   · Venta local: la nota ya pasó de «por cobrar» a «lista» con un cobro que después se rechazó. La regla de las nunca cobradas no cambia:
--     siguen en «por cobrar» y vl_cargar las detiene.
--   · Venta nacional o de exportación al contado con camión: si se rechazó un cobro suyo, no se suman lotes a sus camiones y Portería no marca la salida.
--   · Se resuelve solo cuando cobros confirmados cubren lo que falta. Un pago parcial no habilita.
--   · Excepción: Gerencia autoriza esa venta con motivo y referencia. Vale para ese rechazo; si se rechaza otro cobro, hace falta otra.
--   · Una salida que ya ocurrió se registra como irregular, con su evidencia, igual que en las demás reglas de Portería.
-- Rige desde esta migración: lo rechazado antes solo se lista. No cambia notas, cobros ni facturas. No afecta ventas a crédito.
-- Reversión: supabase/revertir/20280826000200_contado_rechazado_impago.sql

-- Desde cuándo rige. Si la migración se revirtió y vuelve, conserva la primera fecha: lo rechazado en el medio no queda libre.
do $$
declare r record; v timestamptz := now(); x timestamptz;
begin
  for r in select c.oid::regclass as t from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'respaldos' and c.relkind = 'r' and c.relname like 'contado_rechazo_desde_4b_%' loop
    execute format('select min((valor #>> ''{}'')::timestamptz) from %s', r.t) into x;
    v := least(v, x);
  end loop;
  insert into public.configuracion (clave, valor) values ('contado_rechazo_desde', to_jsonb(v)) on conflict (clave) do nothing;
end $$;

create table public.contado_autorizaciones (
  id uuid primary key default gen_random_uuid(),
  numero bigint generated always as identity unique,
  nota_id uuid references public.vl_notas(id) on delete restrict,
  venta_id uuid references public.erp_ventas(id) on delete restrict,
  cobro_id uuid not null references public.erp_cobros(id) on delete restrict,
  falta numeric(14,2) not null check (falta > 0),
  moneda text not null check (moneda in ('BOB', 'USD')),
  motivo text not null check (length(btrim(motivo)) between 10 and 300),
  referencia text not null check (length(btrim(referencia)) between 3 and 150),
  autorizado_por uuid not null default auth.uid() references public.usuarios(id) on delete restrict,
  autorizado_en timestamptz not null default now(),
  check ((nota_id is null) <> (venta_id is null))
);
comment on table public.contado_autorizaciones is 'Autorización de Gerencia para cargar y dejar salir una venta al contado con el cobro rechazado e impago. Una por venta y cobro rechazado.';
create unique index contado_autorizaciones_nota on public.contado_autorizaciones (nota_id, cobro_id) where nota_id is not null;
create unique index contado_autorizaciones_venta on public.contado_autorizaciones (venta_id, cobro_id) where venta_id is not null;
create table public.contado_autorizacion_usos (
  id bigint generated always as identity primary key,
  autorizacion_id uuid not null references public.contado_autorizaciones(id) on delete restrict,
  uso text not null check (uso in ('carga', 'salida')),
  asignacion_id uuid references public.asignaciones(id) on delete set null,
  registrado_por uuid default auth.uid() references public.usuarios(id) on delete set null,
  registrado_en timestamptz not null default now()
);
comment on table public.contado_autorizacion_usos is 'Cada carga y salida que se hizo con una autorización de contado impago.';
create index contado_autorizacion_usos_autorizacion on public.contado_autorizacion_usos (autorizacion_id);
create index contado_autorizacion_usos_asignacion on public.contado_autorizacion_usos (asignacion_id) where asignacion_id is not null;
alter table public.contado_autorizaciones enable row level security;
alter table public.contado_autorizacion_usos enable row level security;
revoke all on public.contado_autorizaciones, public.contado_autorizacion_usos from public, anon, authenticated;

-- Si la migración se revirtió y vuelve, recupera lo que la reversión guardó en «respaldos».
do $$
declare t text; r record;
begin
  foreach t in array array['contado_autorizaciones', 'contado_autorizacion_usos'] loop
    for r in select c.oid::regclass as de from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'respaldos' and c.relkind = 'r' and c.relname like t || '_4b_%' order by c.relname loop
      execute format('insert into public.%I overriding system value select (jsonb_populate_record(null::public.%I, to_jsonb(x))).* from %s x on conflict do nothing', t, t, r.de);
    end loop;
    perform setval(s, m) from (select pg_get_serial_sequence('public.' || t, a.attname) as s, (xpath('/row/m/text()', query_to_xml(format('select max(%I) as m from public.%I', a.attname, t), false, true, '')))[1]::text::bigint as m
                                 from pg_attribute a where a.attrelid = ('public.' || t)::regclass and a.attidentity <> '') q where m is not null;
  end loop;
end $$;

-- Venta al contado que lleva un camión: la de su factura o, si no tiene, la de su pedido.
create function public.contado__venta(p_asignacion uuid) returns uuid
language sql stable security definer set search_path = public as $$
  select v.id from public.erp_ventas v
   where v.forma_pago = 'contado' and v.estado in ('aprobada', 'cerrada')
     and v.id = coalesce((select f.venta_id from public.erp_factura_camiones c join public.erp_facturas f on f.id = c.factura_id where c.asignacion_id = p_asignacion and c.activa and f.estado = 'emitida' limit 1),
                         (select x.id from public.erp_ventas x where x.pedido_id = public.exi__pedido_de_asignacion(p_asignacion) and x.estado in ('aprobada', 'cerrada') order by x.registrado_en desc limit 1))
$$;

-- Lo que falta de los cobros hechos a nombre de una venta con camión (antes o después de facturar). Se sigue el orden de los hechos: cada rechazo
-- suma su importe y cada cobro confirmado después descuenta; así el rechazo de un cobro que reponía a otro no se cuenta dos veces.
create function public.contado__repuesto(p_venta uuid) returns numeric
language plpgsql stable security definer set search_path = public as $$
declare e record; v numeric := 0;
begin
  for e in
    with c as (select k.*, coalesce(k.rechazado_en, '-infinity') as en from public.erp_cobros k where k.venta_id = p_venta),
         f as (select x.id, exists (select 1 from public.erp_cobro_aplicaciones a join public.erp_cobros k on k.id = a.cobro_id and k.estado = 'rechazado' and k.venta_id is null where a.factura_id = x.id) as aparte
                 from public.erp_facturas x where x.venta_id = p_venta and x.estado = 'emitida')
    select c.en as t, 1 as orden, c.importe as suma, 0::numeric as resta from c where c.estado = 'rechazado'
    -- El minuto de margen es por la hora: la confirmación guarda cuándo empezó y el rechazo, cuándo terminó de esperar su turno.
    union all select least(c.confirmado_en + interval '1 minute', case when c.estado = 'rechazado' then c.en end), 0, 0, c.importe from c where c.confirmado_en is not null and c.estado in ('confirmado', 'rechazado')
    -- Cobros del cliente sin venta anotada: lo que pagó facturas de esta y lo que está libre.
    union all select k.confirmado_en + interval '1 minute', 0, 0, public.erp__disponible(k.id) + coalesce((select sum(a.monto) from public.erp_cobro_aplicaciones a join f on f.id = a.factura_id and not f.aparte where a.cobro_id = k.id and a.activa), 0)
      from public.erp_cobros k join public.erp_ventas v on v.id = p_venta and v.tercero_id = k.tercero_id and v.moneda = k.moneda where k.estado = 'confirmado' and k.venta_id is null
    union all select n.decidido_en + interval '1 minute', 0, 0, n.monto from public.erp_notas_credito n join f on f.id = n.factura_id and not f.aparte where n.estado = 'aprobada'
    order by 1, 2
  loop
    v := v + e.suma - least(v, e.resta);
  end loop;
  return v;
end $$;

-- El último cobro rechazado de una venta al contado y lo que sigue sin pagarse por él. Sin filas: no hay nada pendiente.
create function public.contado__impago(p_nota uuid, p_venta uuid)
returns table (cobro_id uuid, falta numeric, moneda text, rechazado_en timestamptz, rige boolean)
language sql stable security definer set search_path = public as $$
  with d as (
    select n.id as nota, null::uuid as venta, n.cobro_id, 'BOB' as moneda from public.vl_notas n where n.id = p_nota and n.forma_pago = 'contado' and n.estado in ('lista', 'cargada', 'salio')
    union all
    select null, v.id, null, v.moneda from public.erp_ventas v where v.id = p_venta and v.forma_pago = 'contado' and v.estado in ('aprobada', 'cerrada')
  ), f as (
    select x.id from public.erp_facturas x join d on x.nota_venta_id = d.nota or x.venta_id = d.venta where x.estado = 'emitida'
  ), k as (
    select k.id, k.numero, k.venta_id, coalesce(k.rechazado_en, '-infinity') as en from public.erp_cobros k
     where k.estado = 'rechazado' and (k.id in (select d.cobro_id from d) or k.venta_id in (select d.venta from d)
            or exists (select 1 from public.erp_cobro_aplicaciones a join f on f.id = a.factura_id where a.cobro_id = k.id))
  ), q as ( -- facturas que un cobro rechazado pagaba y volvieron a deberse, más lo cobrado a nombre de la venta
    select coalesce((select sum(greatest(public.erp__saldo_factura(f.id), 0)) from f
                      where p_nota is not null or exists (select 1 from public.erp_cobro_aplicaciones a join k on k.id = a.cobro_id and k.venta_id is null where a.factura_id = f.id)), 0)
         + case when exists (select 1 from k where k.venta_id = p_venta) then public.contado__repuesto(p_venta) else 0 end as falta
  )
  select u.id, q.falta, d.moneda, u.en,
         u.en >= coalesce((select (c.valor #>> '{}')::timestamptz from public.configuracion c where c.clave = 'contado_rechazo_desde'), 'infinity')
    from d, q, lateral (select k.* from k order by k.en desc, k.numero desc limit 1) u
   where q.falta > 0.009
$$;

-- Detiene la carga o la salida. Espera a quien esté rechazando o confirmando cobros de ese cliente.
create function public.contado__exigir(p_nota uuid, p_venta uuid, p_uso text, p_asignacion uuid) returns void
language plpgsql security definer set search_path = public as $$
declare v_tercero uuid; v_moneda text; v_doc text; x record; v_aut uuid;
begin
  if p_nota is not null then select tercero_id, 'BOB', 'La nota ' || codigo into v_tercero, v_moneda, v_doc from public.vl_notas where id = p_nota and forma_pago = 'contado';
  else select tercero_id, moneda, 'La venta ' || numero into v_tercero, v_moneda, v_doc from public.erp_ventas where id = p_venta and forma_pago = 'contado'; end if;
  if v_tercero is null then return; end if;
  perform public.erp__turno_cobros(v_tercero, v_moneda);
  select * into x from public.contado__impago(p_nota, p_venta);
  if x.cobro_id is null or not x.rige then return; end if;
  select a.id into v_aut from public.contado_autorizaciones a where a.cobro_id = x.cobro_id and (a.nota_id = p_nota or a.venta_id = p_venta);
  if v_aut is null then
    raise exception '% es al contado, su cobro fue rechazado y sigue impaga: %. Administración registra el nuevo cobro en ERP › Cobros y, al confirmarse por todo lo que falta, se habilita sola. Para no esperar, Gerencia la autoriza con motivo y referencia.',
      v_doc, case p_uso when 'carga' then 'no se carga' else 'no puede salir' end;
  end if;
  insert into public.contado_autorizacion_usos (autorizacion_id, uso, asignacion_id) values (v_aut, p_uso, p_asignacion);
end $$;

create function public.contado__trg_nota() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.estado = 'salio' and exists (select 1 from public.salidas_irregulares where nota_id = new.id) then return new; end if; -- ya salió: se registra el hecho
  perform public.contado__exigir(new.id, null, case new.estado when 'cargada' then 'carga' else 'salida' end, null);
  return new;
end $$;
create trigger vl_notas_contado_impago before update of estado on public.vl_notas
  for each row when (new.forma_pago = 'contado' and new.estado in ('cargada', 'salio') and old.estado is distinct from new.estado) execute function public.contado__trg_nota();

create function public.contado__trg_camion() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_asig uuid; v_venta uuid;
begin
  if tg_table_name = 'asignaciones' then
    if coalesce(current_setting('salida.responsable', true), '') <> '' then return new; end if; -- salida irregular: ya salió
    v_asig := new.id;
  else
    if tg_op = 'UPDATE' and new.asignacion_id = old.asignacion_id and coalesce(new.kg, 0) <= coalesce(old.kg, 0) and coalesce(new.unidades, 0) <= coalesce(old.unidades, 0) then return new; end if;
    v_asig := new.asignacion_id;
  end if;
  v_venta := public.contado__venta(v_asig);
  if v_venta is not null then perform public.contado__exigir(null, v_venta, case tg_table_name when 'asignaciones' then 'salida' else 'carga' end, v_asig); end if;
  return new;
end $$;
create trigger cargas_lote_contado_impago before insert or update of asignacion_id, unidades, kg on public.cargas_lote
  for each row execute function public.contado__trg_camion();
create trigger asignaciones_contado_impago before update of salida_porteria on public.asignaciones
  for each row when (old.salida_porteria is null and new.salida_porteria is not null and coalesce(new.tramo, 1) = 1) execute function public.contado__trg_camion();

create function public.contado__autoriza() returns boolean
language sql stable security definer set search_path = public as $$ select public.erp_es_gg() or public.tiene_perfil('gerencia') $$;

create function public.contado_autorizar(p_clase text, p_id uuid, p_motivo text, p_referencia text) returns uuid
language plpgsql security definer set search_path = public as $$
declare v_nota uuid; v_venta uuid; v_tercero uuid; v_moneda text; x record; v_id uuid;
begin
  if not public.contado__autoriza() then raise exception 'Una venta al contado con el cobro rechazado la autoriza Gerencia.' using errcode = '42501'; end if;
  if length(btrim(coalesce(p_motivo, ''))) not between 10 and 300 then raise exception 'Escriba el motivo de la autorización (de 10 a 300 letras).'; end if;
  if length(btrim(coalesce(p_referencia, ''))) not between 3 and 150 then raise exception 'Escriba la referencia o el documento que la respalda (de 3 a 150 letras).'; end if;
  if p_clase = 'nota' then select id, tercero_id, 'BOB' into v_nota, v_tercero, v_moneda from public.vl_notas where id = p_id for update;
  elsif p_clase = 'venta' then select id, tercero_id, moneda into v_venta, v_tercero, v_moneda from public.erp_ventas where id = p_id for update; end if;
  if v_tercero is null then raise exception 'La venta no existe.'; end if;
  perform public.erp__turno_cobros(v_tercero, v_moneda);
  select * into x from public.contado__impago(v_nota, v_venta);
  if x.cobro_id is null then raise exception 'La venta ya no tiene un cobro rechazado sin pagar: no hace falta autorizarla.'; end if;
  if not x.rige then raise exception 'Ese cobro se rechazó antes de esta regla: la venta no está bloqueada.'; end if;
  if exists (select 1 from public.vl_notas where id = v_nota and estado = 'salio') then raise exception 'La mercadería ya salió: no hay qué autorizar.'; end if;
  select a.id into v_id from public.contado_autorizaciones a where a.cobro_id = x.cobro_id and (a.nota_id = v_nota or a.venta_id = v_venta);
  if v_id is not null then return v_id; end if;
  insert into public.contado_autorizaciones (nota_id, venta_id, cobro_id, falta, moneda, motivo, referencia)
  values (v_nota, v_venta, x.cobro_id, x.falta, x.moneda, btrim(p_motivo), btrim(p_referencia)) returning id into v_id;
  return v_id;
end $$;

-- Ventas al contado con el cobro rechazado e impago, también las anteriores a la regla. Los importes y el cliente de otras áreas, solo para quien ve ventas.
create function public.contado_rechazados() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_ve boolean := public.vl_ve();
begin
  if not (v_ve or public.vl_carga() or public.vl_porteria()) then return '[]'; end if;
  return coalesce((select jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
      'clase', q.clase, 'id', q.id, 'codigo', q.codigo, 'estado', q.estado, 'rige', x.rige, 'bloqueada', x.rige and a.id is null and q.estado <> 'salio',
      'rechazado_en', nullif(x.rechazado_en, '-infinity'), 'cliente', q.cliente, 'pedido_id', q.pedido_id,
      'falta', case when v_ve then x.falta end, 'moneda', x.moneda, 'cobro', case when v_ve then k.numero end, 'motivo', case when v_ve then k.motivo end,
      'autorizacion', case when a.id is not null then jsonb_build_object('numero', a.numero, 'por', u.nombre, 'en', a.autorizado_en, 'motivo', a.motivo, 'referencia', a.referencia,
         'usos', (select count(*) from public.contado_autorizacion_usos s where s.autorizacion_id = a.id)) end,
      -- Camiones de la venta que siguen en planta: para avisar en Portería y en la carga antes de intentarlo.
      'camiones', case when q.clase = 'venta' then (select jsonb_agg(c.id) from public.programa_envios e join public.misiones m on m.envio_id = e.id join public.asignaciones c on c.mision_id = m.id
         where e.pedido_id = q.pedido_id and c.salida_porteria is null and c.etapa <> 'cancelado' and public.contado__venta(c.id) = q.id) end,
      'puede_autorizar', x.rige and a.id is null and q.estado <> 'salio' and public.contado__autoriza())) order by x.rechazado_en desc, q.codigo)
    from (select 'nota' as clase, n.id as nota, null::uuid as venta, n.id, n.codigo, n.estado, t.nombre as cliente, null::uuid as pedido_id
            from public.vl_notas n join public.terceros t on t.id = n.tercero_id
           where n.forma_pago = 'contado' and n.estado in ('lista', 'cargada', 'salio')
             and (exists (select 1 from public.erp_cobros k where k.id = n.cobro_id and k.estado = 'rechazado')
                  or exists (select 1 from public.erp_cobro_aplicaciones a join public.erp_cobros k on k.id = a.cobro_id and k.estado = 'rechazado' where a.factura_id = n.factura_id))
          union all
          select 'venta', null, v.id, v.id, 'Venta ' || v.numero, v.estado, t.nombre, v.pedido_id
            from public.erp_ventas v join public.terceros t on t.id = v.tercero_id
           where v.forma_pago = 'contado' and v.estado in ('aprobada', 'cerrada')
             and (exists (select 1 from public.erp_cobros k where k.venta_id = v.id and k.estado = 'rechazado')
                  or exists (select 1 from public.erp_facturas f join public.erp_cobro_aplicaciones a on a.factura_id = f.id join public.erp_cobros k on k.id = a.cobro_id and k.estado = 'rechazado' where f.venta_id = v.id))) q
    cross join lateral public.contado__impago(q.nota, q.venta) x
    join public.erp_cobros k on k.id = x.cobro_id
    left join public.contado_autorizaciones a on a.cobro_id = x.cobro_id and (a.nota_id = q.nota or a.venta_id = q.venta)
    left join public.usuarios u on u.id = a.autorizado_por), '[]');
end $$;

do $$
declare f regprocedure;
begin
  for f in select oid from pg_proc where pronamespace = 'public'::regnamespace and proname ~ '^contado_' loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
  end loop;
end $$;
grant execute on function public.contado_autorizar(text, uuid, text, text), public.contado_rechazados() to authenticated;
notify pgrst, 'reload schema';

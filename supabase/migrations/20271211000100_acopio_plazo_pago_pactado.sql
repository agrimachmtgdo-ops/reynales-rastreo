-- =============================================================================
-- Fase 1 · Parte D (cambio) · Acopio de maní: plazo de pago pactado con cada productor y plazo en cada liquidación
-- (decisión del dueño, 13-dic-2026: «puede ser al contado o a crédito, dependiendo de la negociación»).
-- Se apoya en 20271204000100_acopio_cuentas_productores.sql (y en las Partes A a C) y, como ella, va detrás del módulo
-- «acopio»: con el módulo apagado las tablas no muestran filas y las funciones se niegan.
--
--  1 · El plazo general (acopio_configuracion.pago_plazo_dias) queda como el plazo por omisión de la campaña.
--  2 · Plazos pactados con un productor (acopio_plazos_pago_pactados): días de 0 a 365 (0 = al contado: vence el día
--      que se aprueba la liquidación), con vigencia desde / hasta (sin solape para el mismo productor) y motivo.
--      Gerencia o el administrador; uno nuevo cierra el abierto anterior (el día antes). Cada alta y cierre queda en
--      acopio_pagos_eventos (evento «plazo_pactado»), junto a los cambios del plazo general.
--  3 · Plazo de cada liquidación (liquidaciones_acopio.pago_plazo_dias; vacío = sin plazo): se pone al prepararla y al
--      recalcularla en borrador, con el pactado del productor vigente en la FECHA DE LA LIQUIDACIÓN o, si no hay, el
--      general (pago_plazo_origen = pactado | general). Mientras no esté aprobada, gerencia o el administrador lo
--      cambian con motivo (cambiar_plazo_pago_liquidacion_acopio; origen «manual», y un recálculo lo respeta) o lo
--      vuelven al pactado o al general. Queda en la historia de la liquidación (evento «plazo»).
--  4 · La cuenta por pagar vence a los pago_plazo_dias de la LIQUIDACIÓN desde su aprobación (fecha de La Paz), no al
--      plazo general del momento. Una liquidación aprobada o anulada no cambia su plazo, y las cuentas ya creadas no se
--      tocan.
--  5 · Al aplicar esta migración, cada liquidación toma el plazo de su cuenta si ya la tiene (días entre la aprobación
--      y el vencimiento) o, si no, el general.
-- Permisos: ven los pactados administrador, gerencia, producción y tesorería (acopio_ve_pagos(), como las cuentas);
-- los ponen y cierran gerencia o el administrador.
-- Reversión: supabase/revertir/20271211000100_acopio_plazo_pago_pactado.sql (se detiene si hay plazos pactados, su
-- historia o una liquidación con plazo pactado o cambiado a mano).
-- =============================================================================

-- ---------------------------------------------------------------------------
-- 1 · Plazos pactados con un productor
-- ---------------------------------------------------------------------------
create table public.acopio_plazos_pago_pactados (
  id            uuid primary key default gen_random_uuid(),
  proveedor_id  uuid not null references public.proveedores (id) on delete restrict,
  -- 0 = al contado (vence el día de la aprobación).
  plazo_dias    smallint not null check (plazo_dias between 0 and 365),
  vigente_desde date not null,
  vigente_hasta date,
  motivo        text not null check (length(motivo) between 5 and 300),
  creado_por    uuid references public.usuarios (id) on delete set null,
  creado_en     timestamptz not null default now(),
  cerrado_por   uuid references public.usuarios (id) on delete set null,
  cerrado_en    timestamptz,
  constraint acopio_plazos_pago_pactados_vigencia check (vigente_hasta is null or vigente_hasta >= vigente_desde)
);
comment on table public.acopio_plazos_pago_pactados is
  'Plazo de pago negociado con un productor: días desde la aprobación de la liquidación hasta su vencimiento (0 = al contado), vigente desde / hasta (hasta vacío = sigue vigente; sin solape para el mismo productor). Una liquidación usa el vigente en su fecha; si no hay, el plazo general (acopio_configuracion.pago_plazo_dias). Se carga con guardar_plazo_pago_pactado_acopio() y se cierra con cerrar_plazo_pago_pactado_acopio().';
create index acopio_plazos_pago_pactados_busqueda_idx on public.acopio_plazos_pago_pactados (proveedor_id, vigente_desde desc);

-- Dos pactados del mismo productor no se superponen (también si alguien escribe directo en la tabla).
create or replace function public.acopio_plazos_pago_pactados_sin_solape()
returns trigger language plpgsql
set search_path = public as $$
declare
  p public.acopio_plazos_pago_pactados;
begin
  select * into p from public.acopio_plazos_pago_pactados x
   where x.id <> new.id and x.proveedor_id = new.proveedor_id
     and daterange(x.vigente_desde, x.vigente_hasta, '[]') && daterange(new.vigente_desde, new.vigente_hasta, '[]')
   limit 1;
  if p.id is not null then
    raise exception 'El productor ya tiene un plazo de pago pactado vigente del % al %: elija otras fechas o cierre ese pactado.',
      to_char(p.vigente_desde, 'DD/MM/YYYY'), coalesce(to_char(p.vigente_hasta, 'DD/MM/YYYY'), 'hoy (sin fecha de cierre)')
      using errcode = '23P01';
  end if;
  return new;
end $$;
revoke all on function public.acopio_plazos_pago_pactados_sin_solape() from public, anon, authenticated;
create trigger acopio_plazos_pago_pactados_sin_solape before insert or update on public.acopio_plazos_pago_pactados
  for each row execute function public.acopio_plazos_pago_pactados_sin_solape();

alter table public.acopio_plazos_pago_pactados enable row level security;
create policy acopio_plazos_pago_pactados_leer on public.acopio_plazos_pago_pactados for select to authenticated using (public.acopio_ve_pagos());
revoke all on public.acopio_plazos_pago_pactados from anon, authenticated;
grant select on public.acopio_plazos_pago_pactados to authenticated;

-- Historia: altas y cierres de pactados en acopio_pagos_eventos; cambios del plazo de una liquidación en su historia.
alter table public.acopio_pagos_eventos drop constraint acopio_pagos_eventos_evento_check;
alter table public.acopio_pagos_eventos add constraint acopio_pagos_eventos_evento_check
  check (evento in ('cuenta_creada', 'cuenta_anulada', 'pago', 'anticipo', 'aplicacion', 'pago_anulado', 'aplicacion_anulada', 'plazo', 'reglas',
                    'tipo_cambio', 'plazo_pactado'));
alter table public.liquidaciones_acopio_eventos drop constraint liquidaciones_acopio_eventos_evento_check;
alter table public.liquidaciones_acopio_eventos add constraint liquidaciones_acopio_eventos_evento_check
  check (evento in ('preparada', 'recalculada', 'enviada', 'devuelta', 'aprobada', 'anulada', 'alerta', 'alerta_resuelta', 'plazo'));

-- Plazo de un productor en una fecha: el pactado vigente o, si no hay, el general (null = sin plazo).
create or replace function public.acopio_plazo_pago_vigente(p_proveedor uuid, p_fecha date,
                                                            out plazo_dias smallint, out origen text, out pactado_id uuid)
language plpgsql stable
set search_path = public as $$
begin
  select p.plazo_dias, p.id into plazo_dias, pactado_id from public.acopio_plazos_pago_pactados p
   where p.proveedor_id = p_proveedor and p.vigente_desde <= p_fecha and (p.vigente_hasta is null or p.vigente_hasta >= p_fecha)
   order by p.vigente_desde desc limit 1;
  if pactado_id is not null then
    origen := 'pactado';
  else
    select c.pago_plazo_dias into plazo_dias from public.acopio_configuracion c where c.id;
    origen := 'general';
  end if;
end $$;
revoke all on function public.acopio_plazo_pago_vigente(uuid, date) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 2 · Plazo de cada liquidación
-- ---------------------------------------------------------------------------
alter table public.liquidaciones_acopio
  add column pago_plazo_dias smallint check (pago_plazo_dias is null or pago_plazo_dias between 0 and 365),
  add column pago_plazo_origen text not null default 'general' check (pago_plazo_origen in ('general', 'pactado', 'manual')),
  add column pago_plazo_pactado_id uuid references public.acopio_plazos_pago_pactados (id) on delete restrict,
  add column pago_plazo_motivo text check (pago_plazo_motivo is null or length(pago_plazo_motivo) between 5 and 300);
alter table public.liquidaciones_acopio add constraint liquidaciones_acopio_plazo_origen
  check ((pago_plazo_origen = 'pactado') = (pago_plazo_pactado_id is not null) and (pago_plazo_origen = 'manual') = (pago_plazo_motivo is not null));
comment on column public.liquidaciones_acopio.pago_plazo_dias is
  'Días desde la aprobación hasta el vencimiento de la cuenta por pagar (0 = al contado; vacío = sin plazo). Se pone al preparar y recalcular (pago_plazo_origen: pactado = el plazo pactado del productor vigente en la fecha de la liquidación, pago_plazo_pactado_id; general = el de acopio_configuracion) o lo cambia gerencia con motivo antes de aprobar (manual, pago_plazo_motivo).';

-- Liquidaciones que ya están: el plazo de su cuenta si la tienen; si no, el general.
update public.liquidaciones_acopio l
   set pago_plazo_dias = case when k.id is not null then k.vence_el - (k.aprobada_en at time zone 'America/La_Paz')::date
                              else (select c.pago_plazo_dias from public.acopio_configuracion c where c.id) end
  from public.liquidaciones_acopio x left join public.cuentas_pagar_acopio k on k.liquidacion_id = x.id
 where x.id = l.id;

-- Al preparar (insertar) o recalcular en borrador (la única escritura de una liquidación que sigue en borrador), el plazo
-- sale del pactado o del general, salvo que gerencia lo haya cambiado a mano. Aprobada o anulada, el plazo ya no cambia.
create or replace function public.acopio_liquidacion_plazo_pago()
returns trigger language plpgsql
set search_path = public as $$
declare
  v record;
begin
  if tg_op = 'UPDATE' and old.estado in ('aprobada', 'anulada')
     and (new.pago_plazo_dias, new.pago_plazo_origen, new.pago_plazo_pactado_id, new.pago_plazo_motivo)
         is distinct from (old.pago_plazo_dias, old.pago_plazo_origen, old.pago_plazo_pactado_id, old.pago_plazo_motivo) then
    raise exception 'La liquidación % está %: su plazo de pago ya no cambia.', old.numero, old.estado using errcode = '23514';
  end if;
  if new.pago_plazo_origen <> 'manual'
     and (tg_op = 'INSERT' or (old.estado = 'borrador' and new.estado = 'borrador')) then
    select * into v from public.acopio_plazo_pago_vigente(new.proveedor_id, new.fecha);
    new.pago_plazo_dias := v.plazo_dias;
    new.pago_plazo_origen := v.origen;
    new.pago_plazo_pactado_id := v.pactado_id;
    new.pago_plazo_motivo := null;
  end if;
  return new;
end $$;
revoke all on function public.acopio_liquidacion_plazo_pago() from public, anon, authenticated;
create trigger acopio_liquidacion_plazo_pago before insert or update on public.liquidaciones_acopio
  for each row execute function public.acopio_liquidacion_plazo_pago();

-- La cuenta nace al aprobar con el plazo DE LA LIQUIDACIÓN (antes: el general del momento) y se anula con ella.
create or replace function public.acopio_cuenta_de_liquidacion()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  v_cuenta public.cuentas_pagar_acopio;
  v_aplicado bigint;
begin
  if new.estado = 'aprobada' and (tg_op = 'INSERT' or old.estado is distinct from 'aprobada') then
    if new.total > 0 then
      insert into public.cuentas_pagar_acopio (liquidacion_id, proveedor_id, numero, fecha, moneda, monto_cts, aprobada_en, vence_el)
      values (new.id, new.proveedor_id, new.numero, new.fecha, new.moneda, round(new.total * 100)::bigint, coalesce(new.aprobado_en, now()),
              ((coalesce(new.aprobado_en, now()) at time zone 'America/La_Paz')::date) + new.pago_plazo_dias)
      on conflict (liquidacion_id) do nothing
      returning * into v_cuenta;
      if v_cuenta.id is not null then
        insert into public.acopio_pagos_eventos (evento, proveedor_id, cuenta_id, detalle, usuario)
        values ('cuenta_creada', new.proveedor_id, v_cuenta.id,
                jsonb_build_object('liquidacion', new.numero, 'monto_cts', v_cuenta.monto_cts, 'moneda', new.moneda, 'vence_el', v_cuenta.vence_el,
                                   'plazo_dias', new.pago_plazo_dias, 'plazo_origen', new.pago_plazo_origen),
                auth.uid());
      end if;
    end if;
  elsif tg_op = 'UPDATE' and old.estado = 'aprobada' and new.estado is distinct from 'aprobada' then
    select * into v_cuenta from public.cuentas_pagar_acopio where liquidacion_id = new.id for update;
    if v_cuenta.id is not null then
      select coalesce(sum(monto_cts), 0) into v_aplicado from public.aplicaciones_pago_acopio where cuenta_id = v_cuenta.id and anulada_en is null;
      if v_aplicado > 0 then
        raise exception 'La liquidación % tiene pagos o anticipos aplicados por %: no se anula. Primero gerencia anula esos pagos o aplicaciones (Acopio → Cuentas de productores).',
          new.numero, public.acopio_texto_cts(v_aplicado, v_cuenta.moneda) using errcode = '23503';
      end if;
      if v_cuenta.estado = 'vigente' then
        update public.cuentas_pagar_acopio set estado = 'anulada', anulada_en = now() where id = v_cuenta.id;
        insert into public.acopio_pagos_eventos (evento, proveedor_id, cuenta_id, motivo, detalle, usuario)
        values ('cuenta_anulada', new.proveedor_id, v_cuenta.id, new.anulada_motivo,
                jsonb_build_object('liquidacion', new.numero, 'monto_cts', v_cuenta.monto_cts, 'moneda', v_cuenta.moneda), auth.uid());
      end if;
    end if;
  end if;
  return null;
end $$;
revoke all on function public.acopio_cuenta_de_liquidacion() from public, anon, authenticated;

-- Cambiar el plazo de una liquidación en borrador o en revisión (gerencia o el administrador, con motivo). p_datos:
-- {plazo_dias (vacío = sin plazo; 0 = al contado), motivo} o {automatico: true, motivo} para volver al pactado del
-- productor o al general.
create or replace function public.cambiar_plazo_pago_liquidacion_acopio(p_id uuid, p_datos jsonb)
returns void language plpgsql security definer
set search_path = public as $$
declare
  l public.liquidaciones_acopio;
  v record;
  v_motivo text;
  v_dias numeric;
  v_auto boolean;
  v_origen text := 'manual';
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.acopio_decide(), 'El plazo de pago de una liquidación lo cambian gerencia o el administrador.');
  if p_datos is null or jsonb_typeof(p_datos) <> 'object' then raise exception 'Faltan los datos del plazo.'; end if;
  v_motivo := public.acopio_motivo(p_datos ->> 'motivo', 'Escriba el motivo del cambio (al menos 5 letras).');
  if v_motivo is null then raise exception 'Escriba el motivo del cambio (al menos 5 letras), por ejemplo «Acordado al contado con el productor».'; end if;
  v_auto := coalesce(p_datos ->> 'automatico', 'false') = 'true';
  if not v_auto then
    v_dias := public.acopio_numero(p_datos ->> 'plazo_dias', 'El plazo va en días enteros, de 0 (al contado) a 365 (vacío = sin plazo).');
    if v_dias is not null and (v_dias <> trunc(v_dias) or v_dias < 0 or v_dias > 365) then
      raise exception 'El plazo va en días enteros, de 0 (al contado) a 365 (vacío = sin plazo).';
    end if;
  end if;
  select * into l from public.liquidaciones_acopio where id = p_id for no key update;
  if l.id is null then raise exception 'La liquidación no existe.'; end if;
  if l.estado not in ('borrador', 'en_revision') then
    raise exception 'La liquidación % está %: el plazo de pago solo se cambia antes de aprobarla.', l.numero, replace(l.estado, '_', ' ');
  end if;
  if v_auto then
    select * into v from public.acopio_plazo_pago_vigente(l.proveedor_id, l.fecha);
    v_dias := v.plazo_dias;
    v_origen := v.origen;
    update public.liquidaciones_acopio
       set pago_plazo_dias = v.plazo_dias, pago_plazo_origen = v.origen, pago_plazo_pactado_id = v.pactado_id, pago_plazo_motivo = null
     where id = l.id;
  else
    update public.liquidaciones_acopio
       set pago_plazo_dias = v_dias, pago_plazo_origen = 'manual', pago_plazo_pactado_id = null, pago_plazo_motivo = v_motivo
     where id = l.id;
  end if;
  insert into public.liquidaciones_acopio_eventos (liquidacion_id, evento, estado, motivo, detalle, usuario)
  values (l.id, 'plazo', l.estado, v_motivo,
          jsonb_build_object('antes', l.pago_plazo_dias, 'origen_antes', l.pago_plazo_origen,
                             'despues', v_dias, 'origen', v_origen),
          auth.uid());
end $$;
revoke all on function public.cambiar_plazo_pago_liquidacion_acopio(uuid, jsonb) from public, anon;
grant execute on function public.cambiar_plazo_pago_liquidacion_acopio(uuid, jsonb) to authenticated;

-- ---------------------------------------------------------------------------
-- 3 · Cargar y cerrar plazos pactados (gerencia o el administrador, con motivo)
-- ---------------------------------------------------------------------------
-- p_datos: {proveedor_id, plazo_dias (0 = al contado), vigente_desde, vigente_hasta?, motivo}. Si el productor tiene un
-- pactado abierto (sin hasta) que empezó antes, se cierra el día anterior. Ningún otro solape. Devuelve el id. Las
-- liquidaciones guardan su propio plazo: un pactado nuevo vale para las que se preparan o recalculan desde ahora.
create or replace function public.guardar_plazo_pago_pactado_acopio(p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_prov uuid;
  v_prov_nombre text;
  v_dias numeric;
  v_desde date;
  v_hasta date;
  v_motivo text;
  abierto public.acopio_plazos_pago_pactados;
  nuevo public.acopio_plazos_pago_pactados;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.acopio_decide(), 'Los plazos de pago pactados con un productor los ponen gerencia o el administrador.');
  if p_datos is null or jsonb_typeof(p_datos) <> 'object' then raise exception 'Faltan los datos del plazo pactado.'; end if;
  v_prov := public.acopio_uuid(p_datos ->> 'proveedor_id', 'El productor no es válido.');
  if v_prov is null then raise exception 'Elija el productor.'; end if;
  select nombre into v_prov_nombre from public.proveedores where id = v_prov;
  if v_prov_nombre is null then raise exception 'El productor no existe.'; end if;
  v_dias := public.acopio_numero(p_datos ->> 'plazo_dias', 'El plazo va en días enteros, de 0 (al contado) a 365.');
  if v_dias is null then raise exception 'Escriba el plazo en días (0 = al contado).'; end if;
  if v_dias <> trunc(v_dias) or v_dias < 0 or v_dias > 365 then raise exception 'El plazo va en días enteros, de 0 (al contado) a 365.'; end if;
  begin
    v_desde := nullif(btrim(p_datos ->> 'vigente_desde'), '')::date;
    v_hasta := nullif(btrim(p_datos ->> 'vigente_hasta'), '')::date;
  exception when others then
    raise exception 'Las fechas de vigencia no son válidas.';
  end;
  if v_desde is null then raise exception 'Escriba desde qué fecha vale el plazo pactado.'; end if;
  if v_hasta is not null and v_hasta < v_desde then raise exception 'La vigencia termina antes de empezar.'; end if;
  v_motivo := public.acopio_motivo(p_datos ->> 'motivo', 'Escriba el motivo del plazo pactado (al menos 5 letras).');
  if v_motivo is null then
    raise exception 'Escriba el motivo del plazo pactado (al menos 5 letras), por ejemplo «Acordado con el productor para la campaña 2027».';
  end if;

  lock table public.acopio_plazos_pago_pactados in share row exclusive mode;
  select * into abierto from public.acopio_plazos_pago_pactados p
   where p.proveedor_id = v_prov and p.vigente_hasta is null and p.vigente_desde < v_desde;
  if abierto.id is not null then
    update public.acopio_plazos_pago_pactados set vigente_hasta = v_desde - 1, cerrado_por = auth.uid(), cerrado_en = now() where id = abierto.id;
  end if;
  insert into public.acopio_plazos_pago_pactados (proveedor_id, plazo_dias, vigente_desde, vigente_hasta, motivo, creado_por)
  values (v_prov, v_dias, v_desde, v_hasta, v_motivo, auth.uid())
  returning * into nuevo;
  insert into public.acopio_pagos_eventos (evento, proveedor_id, motivo, detalle, usuario)
  values ('plazo_pactado', v_prov, v_motivo,
          jsonb_build_object('id', nuevo.id, 'productor', v_prov_nombre, 'plazo_dias', nuevo.plazo_dias, 'vigente_desde', v_desde, 'vigente_hasta', v_hasta,
            'cierra', case when abierto.id is null then null
                           else jsonb_build_object('id', abierto.id, 'plazo_dias', abierto.plazo_dias, 'vigente_hasta', v_desde - 1) end),
          auth.uid());
  return nuevo.id;
end $$;
revoke all on function public.guardar_plazo_pago_pactado_acopio(jsonb) from public, anon;
grant execute on function public.guardar_plazo_pago_pactado_acopio(jsonb) to authenticated;

-- Cerrar (o mover) el fin de la vigencia de un plazo pactado, con motivo. p_hasta vacío = vuelve a quedar abierto (si no
-- se superpone con otro). Las liquidaciones que ya lo tomaron conservan su plazo.
create or replace function public.cerrar_plazo_pago_pactado_acopio(p_id uuid, p_hasta date, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_motivo text;
  v_prov_nombre text;
  p public.acopio_plazos_pago_pactados;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.acopio_decide(), 'Los plazos de pago pactados con un productor los ponen gerencia o el administrador.');
  v_motivo := public.acopio_motivo(p_motivo, 'Escriba el motivo (al menos 5 letras).');
  if v_motivo is null then raise exception 'Escriba el motivo (al menos 5 letras).'; end if;
  lock table public.acopio_plazos_pago_pactados in share row exclusive mode;
  select * into p from public.acopio_plazos_pago_pactados where id = p_id for update;
  if p.id is null then raise exception 'El plazo pactado no existe.'; end if;
  if p_hasta is not null and p_hasta < p.vigente_desde then
    raise exception 'El plazo pactado empieza el %: no se cierra antes.', to_char(p.vigente_desde, 'DD/MM/YYYY');
  end if;
  if p.vigente_hasta is not distinct from p_hasta then return; end if;
  update public.acopio_plazos_pago_pactados set vigente_hasta = p_hasta, cerrado_por = auth.uid(), cerrado_en = now() where id = p.id;
  select nombre into v_prov_nombre from public.proveedores where id = p.proveedor_id;
  insert into public.acopio_pagos_eventos (evento, proveedor_id, motivo, detalle, usuario)
  values ('plazo_pactado', p.proveedor_id, v_motivo,
          jsonb_build_object('id', p.id, 'productor', v_prov_nombre, 'plazo_dias', p.plazo_dias, 'vigente_desde', p.vigente_desde,
                             'vigente_hasta_antes', p.vigente_hasta, 'vigente_hasta', p_hasta),
          auth.uid());
end $$;
revoke all on function public.cerrar_plazo_pago_pactado_acopio(uuid, date, text) from public, anon;
grant execute on function public.cerrar_plazo_pago_pactado_acopio(uuid, date, text) to authenticated;

comment on column public.acopio_configuracion.pago_plazo_dias is
  'Plazo general de la campaña: días desde la aprobación de una liquidación hasta su vencimiento (0 = al contado; vacío = sin plazo). Lo toma cada liquidación al prepararse o recalcularse si el productor no tiene plazo pactado vigente (acopio_plazos_pago_pactados).';

-- Conteo físico y registros tardíos: ningún kilo se descuenta (ni se suma) dos veces, sin importar qué se guardó primero.
-- Ya existía el orden tardío → ajuste (pide recontar). Falta el contrario: el ajuste se aprueba y después se guarda un movimiento que
-- ocurrió antes de contar. El físico ya lo incluía: el registro se guarda completo, con su hora efectiva y su hora de registro, y en la
-- misma transacción entra un contramovimiento provisional por lo que era anterior a la hora de corte, con una conciliación por resolver.
-- El punto de control es uno: un disparador sobre movimientos_lote. Nunca edita ni borra conteos, ajustes ni movimientos anteriores.
-- Rige para los ajustes aprobados desde esta migración. De los anteriores solo hay una lista calculada (conteo_tardio_posibles).
-- Reversión: supabase/revertir/20280824000100_conteo_y_registros_tardios.sql

-- ═════ 1 · Tablas ═════
-- Copia fija de cada conteo que ajustó existencias, con su hora de corte. El conteo original no se toca.
create table public.conteos_ajustados (
  id uuid primary key default gen_random_uuid(),
  n bigint generated always as identity,
  clave text not null unique,
  tipo text not null check (tipo in ('conteo', 'cierre', 'quincena', 'lote')),
  silo_id uuid references public.silos (id),
  lote_id uuid references public.lotes_producidos (id) on delete cascade,
  conteo_silo_id uuid references public.conteos_silo (id) on delete cascade,
  cierre_lote_id uuid references public.cierres_lote_silo (id) on delete cascade,
  corte_quincena_id uuid references public.cortes_quincena (id) on delete cascade,
  corte timestamptz not null,
  kg_sistema numeric(12,1),
  kg_contado numeric(12,1),
  ajuste_kg numeric(12,1) not null,
  aprobado_por uuid references public.usuarios (id) on delete set null default auth.uid(),
  creado_en timestamptz not null default now(),
  anulado_en timestamptz,
  check (num_nonnulls(silo_id, lote_id) = 1)
);
create index conteos_ajustados_silo on public.conteos_ajustados (silo_id, corte desc) where anulado_en is null;
create index conteos_ajustados_lote on public.conteos_ajustados (lote_id, corte desc) where lote_id is not null and anulado_en is null;

-- Una por conteo y hecho (turno, envasado, recepción o camión): se decide de una vez si el físico lo incluía.
create table public.conciliaciones_conteo (
  id uuid primary key default gen_random_uuid(),
  conteo_ajustado_id uuid not null references public.conteos_ajustados (id) on delete cascade,
  clave text not null,
  detalle text not null,
  estado text not null default 'pendiente' check (estado in ('pendiente', 'compensada', 'no_incluida', 'reemplazada', 'sin_efecto')),
  sin_aplicar_kg numeric(12,1) not null default 0,
  creado_en timestamptz not null default now(),
  resuelto_por uuid references public.usuarios (id) on delete set null,
  resuelto_en timestamptz,
  motivo text check (motivo is null or length(motivo) <= 300),
  reemplazada_por uuid references public.conteos_ajustados (id) on delete set null,
  check ((estado = 'pendiente') = (resuelto_en is null))
);
create unique index conciliaciones_conteo_pendiente on public.conciliaciones_conteo (conteo_ajustado_id, clave) where estado = 'pendiente';

-- Movimientos de cada conteo: su ajuste, los tardíos (con la parte anterior al corte) y los contramovimientos. Un movimiento, una vez.
create table public.conciliaciones_conteo_movs (
  movimiento_id uuid primary key references public.movimientos_lote (id) on delete cascade,
  conteo_ajustado_id uuid not null references public.conteos_ajustados (id) on delete cascade,
  conciliacion_id uuid references public.conciliaciones_conteo (id) on delete cascade,
  papel text not null check (papel in ('ajuste', 'tardio', 'compensacion', 'reversion')),
  al_corte_kg numeric(12,1),
  desde timestamptz,
  hasta timestamptz
);
create index conciliaciones_conteo_movs_conteo on public.conciliaciones_conteo_movs (conteo_ajustado_id, papel);
create index conciliaciones_conteo_movs_conciliacion on public.conciliaciones_conteo_movs (conciliacion_id) where conciliacion_id is not null;

alter table public.conteos_ajustados enable row level security;
alter table public.conciliaciones_conteo enable row level security;
alter table public.conciliaciones_conteo_movs enable row level security;
revoke all on public.conteos_ajustados, public.conciliaciones_conteo, public.conciliaciones_conteo_movs from public, anon, authenticated;
comment on table public.conteos_ajustados is 'Conteos físicos que ajustaron existencias, con su hora de corte. Copia fija que hace la base al aplicar el ajuste.';
comment on table public.conciliaciones_conteo is 'Registros guardados después de un conteo ya ajustado y ocurridos antes de contar: contramovimiento provisional por confirmar.';

-- ═════ 2 · Hora efectiva y parte anterior al corte ═════
-- Qué parte de un hecho que duró de «desde» a «hasta» ya había ocurrido a la hora de corte.
create function public.conteo_tardio__fraccion(p_desde timestamptz, p_hasta timestamptz, p_corte timestamptz)
returns numeric language sql immutable set search_path to 'public', 'pg_temp' as $$
  select case when p_desde is null then 0 when p_corte >= p_hasta then 1 when p_corte <= p_desde then 0
              else extract(epoch from p_corte - p_desde) / extract(epoch from p_hasta - p_desde) end
$$;

-- Kilos de un movimiento anteriores al corte y su hora efectiva. Lo que el sistema calcula para un turno (llenados, receta, soya) ocurrió
-- a lo largo del turno, aunque se guarde al cerrarlo; lo anotado por una persona, a la hora que escribió. Sin hora conocida: no es tardío.
create function public.conteo_tardio__parte(m public.movimientos_lote, p_corte timestamptz, out kg numeric, out desde timestamptz, out hasta timestamptz)
language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare e public.eventos_turno; w record; v_en timestamptz; v_fin timestamptz; v_parte numeric; v_total numeric; v_acum numeric;
begin
  kg := 0;
  if m.evento_turno_id is not null then
    select * into e from public.eventos_turno where id = m.evento_turno_id;
    if (select t.fecha > (p_corte at time zone 'America/La_Paz')::date + 1 from public.turnos_planta t where t.id = e.turno_id) then return; end if;
    v_en := case when e.ocurrido_en is distinct from e.registrado_en then e.ocurrido_en end;
    if v_en is not null and not e.asiento_estimado then
      desde := v_en; hasta := v_en;
    else
      select * into w from public.horas_llenado_turno(e.turno_id);
      -- Un asiento parcial (al envasar con el turno abierto) o ya reemplazado llega hasta la hora en que se calculó.
      if e.asiento_estimado then
        select (x.detalle -> 0 ->> 'hasta')::timestamptz into v_fin from public.eventos_turno x
         where x.turno_id = e.turno_id and x.tipo = 'llenado' and x.asiento_estimado and x.registrado_en = e.registrado_en
           and (x.anulado_en is not null or x.detalle -> 0 ->> 'parcial' = 'true') and x.detalle -> 0 ->> 'hasta' is not null limit 1;
        w.hasta := greatest(least(w.hasta, v_fin), w.desde);
      end if;
      if v_en is not null then
        desde := v_en;
        hasta := greatest(v_en, coalesce((select min(z.hasta) from public.soya_tramos_turno(e.turno_id) z where z.silo_id = e.silo_id and z.desde = v_en), w.hasta));
      elsif e.asiento_estimado or e.registrado_en > w.hasta then desde := w.desde; hasta := w.hasta;
      else desde := e.registrado_en; hasta := e.registrado_en; end if;
    end if;
  elsif m.envasado_silo_id is not null then
    select v.envasado_en, v.envasado_en into desde, hasta from public.envasados_silo v where v.id = m.envasado_silo_id;
  elsif m.tipo in ('recepcion', 'anulacion') then
    select coalesce(p.salida_en, p.fecha), coalesce(p.salida_en, p.fecha) into desde, hasta from public.recepciones_planta p where p.lote_id = m.lote_id order by p.creado_en desc limit 1;
  elsif m.tipo = 'carga' and m.asignacion_id is not null then
    select coalesce(a.fin_carga, a.salida_porteria), coalesce(a.fin_carga, a.salida_porteria) into desde, hasta from public.asignaciones a where a.id = m.asignacion_id;
  end if;
  v_parte := public.conteo_tardio__fraccion(desde, hasta, p_corte);
  if e.tipo = 'llenado' and e.asiento_estimado and v_parte > 0 and v_parte < 1 then
    -- Llenado en cascada: los silos se llenan uno tras otro, igual que en saldo_silo_a_la_hora.
    select q.total, q.acum into v_total, v_acum from (
      select x.id, sum(x.kg) over () as total, sum(x.kg) over (order by coalesce((x.detalle -> 0 ->> 'orden')::int, 1), x.registrado_en, x.id) as acum
        from public.eventos_turno x where x.turno_id = e.turno_id and x.tipo = 'llenado' and x.asiento_estimado and x.anulado_en is not distinct from e.anulado_en) q where q.id = e.id;
    v_parte := least(e.kg, greatest(0, v_total * v_parte - (v_acum - e.kg))) / nullif(e.kg, 0);
  end if;
  kg := round(m.kg * coalesce(v_parte, 0), 1);
end $$;

-- ¿El movimiento es un hecho de planta? (Los ajustes de conteo y las correcciones no lo son; el que completa un envasado, sí.)
create function public.conteo_tardio__es_hecho(m public.movimientos_lote) returns boolean
language sql immutable set search_path to 'public', 'pg_temp' as $$
  select m.tipo in ('produccion', 'consumo', 'anulacion_consumo', 'anulacion_envasado', 'recepcion', 'anulacion', 'carga')
      or (m.tipo = 'ajuste' and m.motivo_tipo <> 'conteo' and num_nonnulls(m.evento_turno_id, m.envasado_silo_id) > 0)
$$;

-- El último conteo ajustado que alcanza a un lote.
create function public.conteo_tardio__conteo_vigente(p_lote uuid) returns public.conteos_ajustados
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select k.* from public.lotes_producidos l join public.conteos_ajustados k on k.lote_id = l.id or k.silo_id = l.silo_id
   where l.id = p_lote and k.anulado_en is null order by k.corte desc, k.n desc limit 1
$$;

-- Kilos ocurridos antes de un corte y guardados después: el ajuste, todavía sin aprobar, los aplicaría dos veces. Lo ya compensado no cuenta.
create function public.conteo_tardio__antes_de_aprobar(p_silo uuid, p_lote uuid, p_corte timestamptz) returns numeric
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select round(coalesce(sum(case when c.movimiento_id is not null then m.kg when public.conteo_tardio__es_hecho(m) then (public.conteo_tardio__parte(m, p_corte)).kg end), 0), 1)
    from public.movimientos_lote m join public.lotes_producidos l on l.id = m.lote_id
    left join public.conciliaciones_conteo_movs c on c.movimiento_id = m.id and c.papel in ('compensacion', 'reversion')
   where (l.id = p_lote or l.silo_id = p_silo) and m.creado_en > p_corte
$$;

-- Al aprobar un ajuste se espera a los movimientos del silo que otra sesión todavía no confirmó: así quedan de un lado o del otro, nunca
-- en medio. El orden evita que se esperen entre sí: la harina toma primero el silo; el consumo de soya, primero los lotes.
create function public.conteo_tardio__bloquear(p_silo uuid) returns void
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
begin
  if not public.es_silo_harina(p_silo) then perform 1 from public.lotes_producidos where silo_id = p_silo order by id for update; end if;
  perform 1 from public.silos where id = p_silo for update;
  perform 1 from public.lotes_producidos where silo_id = p_silo order by id for update;
end $$;

-- ═════ 3 · Contramovimiento provisional ═════
create function public.conteo_tardio__insertar(h public.conciliaciones_conteo, p_lote uuid, p_kg numeric, p_papel text) returns void
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare k public.conteos_ajustados; v_id uuid := gen_random_uuid(); v_pres text; v_donde text;
begin
  select * into k from public.conteos_ajustados where id = h.conteo_ajustado_id;
  select l.presentacion, coalesce(s.codigo, l.codigo) into v_pres, v_donde from public.lotes_producidos l left join public.silos s on s.id = k.silo_id where l.id = p_lote;
  perform set_config('conteo_tardio.propio', v_id::text, true);  -- el disparador reconoce su propio movimiento
  insert into public.movimientos_lote (id, lote_id, tipo, motivo_tipo, unidades, kg, motivo, conteo_silo_id, cierre_lote_id, corte_quincena_id)
  values (v_id, p_lote, 'ajuste', 'conteo', case when v_pres <> 'granel' then sign(p_kg) * round(abs(p_kg) / public.kg_por_unidad(v_pres)) end, p_kg,
          left(format(case p_papel when 'reversion' then 'El conteo de %s del %s no incluía: %s' else 'Ya contado en %s el %s (provisional): %s' end,
                      v_donde, to_char(k.corte at time zone 'America/La_Paz', 'DD/MM/YYYY HH24:MI'), h.detalle), 300),
          k.conteo_silo_id, k.cierre_lote_id, k.corte_quincena_id);
  insert into public.conciliaciones_conteo_movs (movimiento_id, conteo_ajustado_id, conciliacion_id, papel) values (v_id, k.id, h.id, p_papel);
end $$;

-- Reparte kilos entre los lotes que tocó el ajuste (deshace ahí lo que el ajuste tomó de más); el resto, en el lote del registro tardío.
-- Devuelve lo que pudo mover. Nunca deja un lote en negativo. «skip locked»: un lote ocupado por otra sesión no la hace esperar.
create function public.conteo_tardio__mover(p_conciliacion uuid, p_kg numeric, p_papel text, p_solo_ajuste boolean default false, p_clase text default null, p_lote uuid default null)
returns numeric language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare h public.conciliaciones_conteo; k public.conteos_ajustados; r record; v_saldo numeric; v_resto numeric := round(p_kg, 1); v_toma numeric;
begin
  select * into h from public.conciliaciones_conteo where id = p_conciliacion;
  select * into k from public.conteos_ajustados where id = h.conteo_ajustado_id;
  for r in
    with q as (select m.lote_id, sum(m.kg) filter (where c.conciliacion_id = h.id and c.papel <> 'tardio') as propio,
                      sum(m.kg) filter (where c.papel <> 'tardio') as neto, bool_or(c.papel = 'tardio' and c.conciliacion_id = h.id) as tardio
                 from public.conciliaciones_conteo_movs c join public.movimientos_lote m on m.id = c.movimiento_id where c.conteo_ajustado_id = k.id group by 1)
    select x.lote_id, x.tope, x.puesto from (
      select lote_id, abs(propio) as tope, 1 as puesto from q where sign(propio) = -sign(p_kg) and not p_solo_ajuste
      union all select lote_id, abs(neto) - case when sign(propio) = sign(neto) and not p_solo_ajuste then abs(propio) else 0 end, 2 from q where sign(neto) = -sign(p_kg)
      union all select lote_id, null, 3 from q where tardio and not p_solo_ajuste
      union all select l.id, null, 4 from public.lotes_producidos l where not p_solo_ajuste and (l.id = k.lote_id or (l.silo_id = k.silo_id and l.saldo_kg > 0))
    ) x join public.lotes_producidos l on l.id = x.lote_id
     where (p_lote is null or l.id = p_lote) and (p_clase is null or (l.clase = p_clase and l.estado = 'liberado'))
     order by x.puesto, l.fecha_produccion desc, l.creado_en desc, l.id
  loop
    exit when abs(v_resto) < 0.05;
    v_saldo := null;
    select saldo_kg into v_saldo from public.lotes_producidos where id = r.lote_id for update skip locked;
    continue when v_saldo is null;
    v_toma := least(abs(v_resto), coalesce(r.tope, abs(v_resto)));
    if v_resto < 0 then v_toma := least(v_toma, v_saldo); end if;
    continue when v_toma < 0.05;
    v_toma := v_toma * sign(v_resto);
    perform public.conteo_tardio__insertar(h, r.lote_id, v_toma, p_papel);
    v_resto := v_resto - v_toma;
  end loop;
  return round(p_kg, 1) - v_resto;
end $$;

-- Deja el contramovimiento igual a lo que era anterior al corte, ni más ni menos. Se puede repetir sin efecto.
create function public.conteo_tardio__cuadrar(p_conciliacion uuid) returns void
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare h public.conciliaciones_conteo; v_debe numeric; v_hay numeric; v_resto numeric;
begin
  select * into h from public.conciliaciones_conteo where id = p_conciliacion for update;
  if h.id is null or h.estado <> 'pendiente' then return; end if;
  select -coalesce(sum(c.al_corte_kg) filter (where c.papel = 'tardio'), 0), coalesce(sum(m.kg) filter (where c.papel <> 'tardio'), 0) into v_debe, v_hay
    from public.conciliaciones_conteo_movs c join public.movimientos_lote m on m.id = c.movimiento_id where c.conciliacion_id = h.id;
  v_resto := v_debe - v_hay;
  if abs(v_resto) >= 0.05 then v_resto := v_resto - public.conteo_tardio__mover(h.id, v_resto, 'compensacion'); end if;
  update public.conciliaciones_conteo set sin_aplicar_kg = v_resto where id = h.id and sin_aplicar_kg <> v_resto;
  if abs(v_debe) < 0.05 and abs(v_resto) < 0.05 then
    update public.conciliaciones_conteo set estado = 'sin_efecto', resuelto_en = now(), motivo = 'El registro tardío se anuló o se recalculó: no queda nada por conciliar.' where id = h.id;
  end if;
end $$;

-- La conciliación pendiente de un conteo para un hecho; si no hay, la abre.
create function public.conteo_tardio__conciliacion(p_conteo uuid, p_clave text, p_detalle text) returns uuid
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare v_id uuid;
begin
  insert into public.conciliaciones_conteo (conteo_ajustado_id, clave, detalle) values (p_conteo, p_clave, p_detalle) on conflict (conteo_ajustado_id, clave) where estado = 'pendiente' do nothing;
  select id into v_id from public.conciliaciones_conteo where conteo_ajustado_id = p_conteo and clave = p_clave and estado = 'pendiente';
  return v_id;
end $$;
create function public.conteo_tardio__detalle_turno(p_turno uuid) returns text
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select concat_ws(' · ', 'Turno ' || coalesce(tp.nombre || ' ', '') || 'del ' || to_char(t.fecha, 'DD/MM/YYYY'), li.nombre)
    from public.turnos_planta t join public.lineas_planta li on li.id = t.linea_id left join public.turnos_plantilla tp on tp.id = t.turno_id where t.id = p_turno
$$;

-- Al confirmar la transacción: mide los registros tardíos de un conteo, los agrupa por hecho y deja su contramovimiento.
create function public.conteo_tardio__asentar(p_conteo uuid) returns void
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare k public.conteos_ajustados; r record; m public.movimientos_lote; o record; p record; v_kg numeric; v_h uuid; v_hs uuid[] := '{}'; v_clave text; v_det text;
begin
  select * into k from public.conteos_ajustados where id = p_conteo;
  for r in select c.movimiento_id from public.conciliaciones_conteo_movs c join public.movimientos_lote x on x.id = c.movimiento_id
            where c.conteo_ajustado_id = k.id and c.papel = 'tardio' and c.al_corte_kg is null order by x.creado_en, x.id loop
    select * into m from public.movimientos_lote where id = r.movimiento_id;
    -- Otro conteo de esta misma operación (silo vaciado al envasar) ya lo tomó en cuenta.
    if (public.conteo_tardio__conteo_vigente(m.lote_id)).id is distinct from k.id then delete from public.conciliaciones_conteo_movs where movimiento_id = m.id; continue; end if;
    select * into p from public.conteo_tardio__parte(m, k.corte);
    v_kg := p.kg;
    -- Una anulación deshace la misma parte que se contó al registrar, aunque después cambien las horas del turno.
    if m.tipo in ('anulacion_consumo', 'anulacion_envasado') then
      select c.al_corte_kg, x.creado_en > k.creado_en as despues into o from public.movimientos_lote x left join public.conciliaciones_conteo_movs c on c.movimiento_id = x.id and c.conteo_ajustado_id = k.id and c.papel = 'tardio'
       where x.lote_id = m.lote_id and x.id <> m.id and x.kg = -m.kg and x.tipo not in ('anulacion_consumo', 'anulacion_envasado')
         and (x.evento_turno_id = m.evento_turno_id or (m.evento_turno_id is null and x.envasado_silo_id = m.envasado_silo_id)) order by (c.movimiento_id is null) limit 1;
      if found and o.al_corte_kg is not null then v_kg := -o.al_corte_kg; elsif found and o.despues then v_kg := 0; end if;
    end if;
    if abs(v_kg) < 0.05 then delete from public.conciliaciones_conteo_movs where movimiento_id = m.id; continue; end if;
    if m.evento_turno_id is not null then
      select 'turno:' || e.turno_id, public.conteo_tardio__detalle_turno(e.turno_id) into v_clave, v_det from public.eventos_turno e where e.id = m.evento_turno_id;
    elsif m.envasado_silo_id is not null then
      select 'envasado:' || v.id, format('Envasado de %s bultos del %s', v.unidades, to_char(v.envasado_en at time zone 'America/La_Paz', 'DD/MM/YYYY HH24:MI')) into v_clave, v_det from public.envasados_silo v where v.id = m.envasado_silo_id;
    elsif m.asignacion_id is not null then
      select 'camion:' || a.id, 'Carga de camión' || coalesce(' · ' || mi.codigo, '') into v_clave, v_det from public.asignaciones a left join public.misiones mi on mi.id = a.mision_id where a.id = m.asignacion_id;
    else
      select 'lote:' || l.id, 'Recepción · lote ' || l.codigo into v_clave, v_det from public.lotes_producidos l where l.id = m.lote_id;
    end if;
    v_h := public.conteo_tardio__conciliacion(k.id, v_clave, v_det);
    update public.conciliaciones_conteo_movs set conciliacion_id = v_h, al_corte_kg = v_kg, desde = p.desde, hasta = p.hasta where movimiento_id = m.id;
    if not v_h = any (v_hs) then v_hs := v_hs || v_h; end if;
  end loop;
  foreach v_h in array v_hs loop perform public.conteo_tardio__cuadrar(v_h); end loop;
end $$;

-- Un ajuste deja de valer (se anuló el cierre o se corrigió el ajuste): sus conciliaciones quedan sin efecto y se vuelve al conteo anterior.
create function public.conteo_tardio__anular(p_conteo uuid, p_devolver boolean) returns void
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare h record; v_kg numeric; r record; v_otros uuid[] := '{}'; k2 public.conteos_ajustados;
begin
  update public.conteos_ajustados set anulado_en = now() where id = p_conteo and anulado_en is null;
  if not found then return; end if;
  for h in select * from public.conciliaciones_conteo where conteo_ajustado_id = p_conteo and estado in ('pendiente', 'compensada', 'reemplazada') for update loop
    if p_devolver then
      select coalesce(sum(m.kg), 0) into v_kg from public.conciliaciones_conteo_movs c join public.movimientos_lote m on m.id = c.movimiento_id where c.conciliacion_id = h.id and c.papel <> 'tardio';
      if abs(v_kg) >= 0.05 then
        v_kg := v_kg + public.conteo_tardio__mover(h.id, -v_kg, 'reversion');
        if abs(v_kg) >= 0.05 then raise exception 'Ya no alcanza el saldo para deshacer el ajuste con su conciliación («%»): pida recontar.', h.detalle; end if;
      end if;
    end if;
    update public.conciliaciones_conteo set estado = 'sin_efecto', sin_aplicar_kg = 0, resuelto_por = auth.uid(), resuelto_en = now(), motivo = 'Se anuló el ajuste del conteo.' where id = h.id;
  end loop;
  update public.conciliaciones_conteo set estado = 'pendiente', resuelto_en = null, motivo = null, reemplazada_por = null where reemplazada_por = p_conteo and estado = 'reemplazada';
  -- Lo guardado mientras valía el ajuste anulado se mide contra el conteo ajustado anterior, si lo hay.
  for r in select c.movimiento_id, m.lote_id from public.conciliaciones_conteo_movs c join public.movimientos_lote m on m.id = c.movimiento_id where c.conteo_ajustado_id = p_conteo and c.papel = 'tardio' loop
    k2 := public.conteo_tardio__conteo_vigente(r.lote_id);
    continue when k2.id is null;
    update public.conciliaciones_conteo_movs set conteo_ajustado_id = k2.id, conciliacion_id = null, al_corte_kg = null, desde = null, hasta = null where movimiento_id = r.movimiento_id;
    if not k2.id = any (v_otros) then v_otros := v_otros || k2.id; end if;
  end loop;
  foreach p_conteo in array v_otros loop perform public.conteo_tardio__asentar(p_conteo); end loop;
end $$;

-- ═════ 4 · El único punto de control ═════
create function public.trg_conteo_tardio_mov() returns trigger
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare l public.lotes_producidos; k public.conteos_ajustados; c public.conteos_silo; v_tipo text; v_clave text; v_corte timestamptz; v_sis numeric; v_fis numeric; v_conteo uuid; v_nuevo boolean;
begin
  if tg_when = 'BEFORE' then
    if exists (select 1 from public.conciliaciones_conteo_movs x where x.movimiento_id = new.corrige_id and x.papel in ('compensacion', 'reversion')) then
      raise exception 'Ese movimiento es de una conciliación de conteo: resuélvala en Producción › Confiabilidad.';
    end if;
    return new;
  end if;
  if current_setting('conteo_tardio.propio', true) = new.id::text then return null; end if;

  if public.conteo_tardio__es_hecho(new) then
    -- El conteo que está a la vista ahora no pudo incluir este movimiento: se guardó después. Se mide al confirmar, con las horas ya puestas.
    k := public.conteo_tardio__conteo_vigente(new.lote_id);
    if k.id is not null then insert into public.conciliaciones_conteo_movs (movimiento_id, conteo_ajustado_id, papel) values (new.id, k.id, 'tardio'); end if;
    return null;
  end if;

  if new.tipo = 'correccion' then
    select x.conteo_ajustado_id into v_conteo from public.conciliaciones_conteo_movs x where x.movimiento_id = new.corrige_id and x.papel = 'ajuste';
    if v_conteo is null then return null; end if;
    insert into public.conciliaciones_conteo_movs (movimiento_id, conteo_ajustado_id, papel) values (new.id, v_conteo, 'ajuste');
    if (select abs(sum(m.kg)) < 0.05 from public.conciliaciones_conteo_movs x join public.movimientos_lote m on m.id = x.movimiento_id where x.conteo_ajustado_id = v_conteo and x.papel = 'ajuste') then
      perform public.conteo_tardio__anular(v_conteo, true);
    end if;
    return null;
  end if;

  -- Ajuste que viene de contar: queda la copia del conteo con su hora de corte.
  if new.tipo <> 'ajuste' or new.motivo_tipo <> 'conteo' or num_nonnulls(new.evento_turno_id, new.envasado_silo_id) > 0 then return null; end if;
  select * into l from public.lotes_producidos where id = new.lote_id;
  if new.cierre_lote_id is not null then
    select 'cierre', 'cierre:' || q.id, public.hora_cierre_silo(q), q.saldo_sistema_kg, 0 into v_tipo, v_clave, v_corte, v_sis, v_fis from public.cierres_lote_silo q where q.id = new.cierre_lote_id;
  elsif new.conteo_silo_id is not null then
    select * into c from public.conteos_silo where id = new.conteo_silo_id;
    v_tipo := 'conteo'; v_clave := 'conteo:' || c.id || ':' || extract(epoch from c.contado_en); v_corte := coalesce(c.medido_en, c.contado_en); v_sis := c.kg_sistema; v_fis := c.kg_contado;
  elsif new.corte_quincena_id is not null then
    select 'quincena', 'quincena:' || q.id || ':' || l.silo_id, q.medido_en into v_tipo, v_clave, v_corte from public.cortes_quincena q where q.id = new.corte_quincena_id;
  else
    -- Conteo de un lote: la hora en que se pidió el ajuste, aunque se apruebe después.
    v_tipo := 'lote'; v_clave := 'lote:' || new.id;
    v_corte := coalesce((select q.solicitado_en from public.ajustes_lote_solicitudes q where new.aprobado_por is not null and q.lote_id = new.lote_id and q.clase = 'ajuste' and q.kg = new.kg and q.motivo = new.motivo
                            and (q.estado = 'pendiente' or q.movimiento_id = new.id) order by q.solicitado_en limit 1), new.creado_en);
    v_sis := l.saldo_kg - new.kg; v_fis := l.saldo_kg;
  end if;
  if v_tipo <> 'lote' and l.silo_id is null then return null; end if;
  insert into public.conteos_ajustados as z (clave, tipo, silo_id, lote_id, conteo_silo_id, cierre_lote_id, corte_quincena_id, corte, kg_sistema, kg_contado, ajuste_kg)
  values (v_clave, v_tipo, case when v_tipo <> 'lote' then l.silo_id end, case when v_tipo = 'lote' then l.id end, new.conteo_silo_id, new.cierre_lote_id, new.corte_quincena_id, v_corte, v_sis, v_fis, new.kg)
  on conflict (clave) do update set ajuste_kg = z.ajuste_kg + excluded.ajuste_kg returning z.id, z.xmax = 0 into v_conteo, v_nuevo;
  insert into public.conciliaciones_conteo_movs (movimiento_id, conteo_ajustado_id, papel) values (new.id, v_conteo, 'ajuste');
  -- Este conteo ya se comparó con el saldo provisional: lo pendiente de los anteriores no tiene efecto.
  if v_nuevo then
    update public.conciliaciones_conteo h set estado = 'reemplazada', resuelto_en = now(), reemplazada_por = v_conteo, motivo = 'Un conteo posterior ajustó las mismas existencias.'
      from public.conteos_ajustados a left join public.lotes_producidos al on al.id = a.lote_id
     where a.id = h.conteo_ajustado_id and h.estado = 'pendiente' and a.id <> v_conteo and a.corte <= v_corte
       and case when v_tipo = 'lote' then a.lote_id = l.id else coalesce(a.silo_id, al.silo_id) = l.silo_id end;
  end if;
  return null;
end $$;
-- El nombre lo deja después de «movimientos_lote_saldo»: primero se espera el turno del lote y recién entonces se mira si hay conteo.
create trigger movimientos_lote_tardio after insert on public.movimientos_lote for each row execute function public.trg_conteo_tardio_mov();
create trigger movimientos_lote_conciliado before insert on public.movimientos_lote for each row when (new.corrige_id is not null) execute function public.trg_conteo_tardio_mov();
create trigger ajustes_lote_conciliado before insert on public.ajustes_lote_solicitudes for each row when (new.corrige_id is not null) execute function public.trg_conteo_tardio_mov();

create function public.trg_conteo_tardio_confirmar() returns trigger
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
begin
  if tg_table_name = 'cierres_lote_silo' then
    perform public.conteo_tardio__anular((select id from public.conteos_ajustados where clave = 'cierre:' || new.id), false);
  elsif new.papel = 'compensacion' then perform public.conteo_tardio__cuadrar(new.conciliacion_id);
  elsif exists (select 1 from public.conciliaciones_conteo_movs where movimiento_id = new.movimiento_id and papel = 'tardio' and al_corte_kg is null) then
    perform public.conteo_tardio__asentar((select conteo_ajustado_id from public.conciliaciones_conteo_movs where movimiento_id = new.movimiento_id));
  end if;
  return null;
end $$;
create constraint trigger conteo_tardio_confirmar after insert on public.conciliaciones_conteo_movs deferrable initially deferred
  for each row when (new.papel in ('tardio', 'compensacion')) execute function public.trg_conteo_tardio_confirmar();
-- La anulación de un cierre ya devuelve todo lo que movió, con sus contramovimientos: aquí solo se cierran las conciliaciones.
create trigger conteo_tardio_cierre_anulado after update of anulado_en on public.cierres_lote_silo for each row when (old.anulado_en is null and new.anulado_en is not null) execute function public.trg_conteo_tardio_confirmar();

-- ═════ 5 · El registro tardío no se bloquea ═════
-- Si el ajuste dejó el silo sin saldo para un consumo que ocurrió antes de contar, se devuelve primero lo justo de lo que el ajuste tomó.
-- Al confirmar, la conciliación deja solo lo que corresponde. Nunca devuelve más de lo que el ajuste descontó.
create function public.conteo_tardio__reponible(p_turno uuid, p_silo uuid, p_clase text, p_kg numeric, p_lote uuid default null, p_en timestamptz default null, out conteo uuid, out kg numeric)
language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare k public.conteos_ajustados; w record; v_antes numeric; v_hay numeric; v_tope numeric;
begin
  kg := 0;
  if coalesce(p_kg, 0) <= 0 then return; end if;
  select * into k from public.conteos_ajustados where silo_id = p_silo and anulado_en is null order by corte desc, n desc limit 1;
  if k.id is null or k.ajuste_kg >= 0 then return; end if;
  if p_en is not null then select p_en as desde, p_en as hasta into w; else select * into w from public.horas_llenado_turno(p_turno); end if;
  v_antes := p_kg * public.conteo_tardio__fraccion(w.desde, w.hasta, k.corte);
  if v_antes < 0.05 then return; end if;
  select coalesce(sum(saldo_kg), 0) into v_hay from public.lotes_producidos where silo_id = p_silo and clase = p_clase and estado = 'liberado' and (p_lote is null or id = p_lote);
  select coalesce(sum(-q.neto), 0) into v_tope from (select m.lote_id, sum(m.kg) as neto from public.conciliaciones_conteo_movs c join public.movimientos_lote m on m.id = c.movimiento_id
     where c.conteo_ajustado_id = k.id and c.papel <> 'tardio' group by 1) q join public.lotes_producidos l on l.id = q.lote_id
   where q.neto < 0 and l.clase = p_clase and l.estado = 'liberado' and (p_lote is null or l.id = p_lote);
  conteo := k.id; kg := round(greatest(least(p_kg - v_hay, v_antes, v_tope), 0), 1);
end $$;
create function public.conteo_tardio__reponer(p_turno uuid, p_silo uuid, p_clase text, p_kg numeric, p_lote uuid default null, p_en timestamptz default null)
returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare r record;
begin
  if (public.conteo_tardio__reponible(p_turno, p_silo, p_clase, p_kg, p_lote, p_en)).kg = 0 then return; end if;
  -- Dos consumos a la vez no toman lo mismo: el segundo espera y mide lo que quedó.
  perform 1 from public.lotes_producidos where silo_id = p_silo and clase = p_clase order by id for update;
  select * into r from public.conteo_tardio__reponible(p_turno, p_silo, p_clase, p_kg, p_lote, p_en);
  if r.kg = 0 then return; end if;
  perform public.conteo_tardio__mover(public.conteo_tardio__conciliacion(r.conteo, 'turno:' || p_turno, public.conteo_tardio__detalle_turno(p_turno)), r.kg, 'compensacion', true, p_clase, p_lote);
end $$;
create function public.conteo_tardio__reponer_soya(p_turno uuid, p_kg numeric) returns void
language sql security definer set search_path to 'public', 'pg_temp' as $$
  select public.conteo_tardio__reponer(p_turno, q.silo_id, 'materia_prima', p_kg * q.peso / q.total)
    from (select z.silo_id, sum(z.peso) as peso, sum(sum(z.peso)) over () as total from public.soya_tramos_turno(p_turno) z group by 1) q where q.silo_id is not null and q.peso > 0
$$;

do $parche$
declare r record; v text;
begin
  for r in select * from (values
    -- Aprobar el ajuste: primero se espera lo que otra sesión está guardando en el silo.
    ('public.aprobar_ajuste_silo(uuid, text)', $a$  select * into c from public.conteos_silo where id = p_conteo for update;
$a$, $a$  perform public.conteo_tardio__bloquear((select silo_id from public.conteos_silo where id = p_conteo));
  select * into c from public.conteos_silo where id = p_conteo for update;
$a$),
    ('public.aprobar_ajuste_silo(uuid, text)', $a$    select round(coalesce(sum(x.al_corte_kg), 0), 1) into v_kg from public.conteo_corte__posteriores(c.contado_en) x where x.silo_id = s.id and x.clase = 'tardio';
$a$, $a$    v_kg := public.conteo_tardio__antes_de_aprobar(s.id, null, c.contado_en);
$a$),
    ('public.aprobar_corte_quincena(uuid, boolean, text)', $a$    select * into v_silo from public.silos where id = (s ->> 'silo_id')::uuid for update;
$a$, $a$    perform public.conteo_tardio__bloquear((s ->> 'silo_id')::uuid);
    select * into v_silo from public.silos where id = (s ->> 'silo_id')::uuid for update;
    v_kg := public.conteo_tardio__antes_de_aprobar(v_silo.id, null, c.medido_en);
    if abs(v_kg) >= 0.1 then
      raise exception 'Después de medir el silo % se guardaron % kg que ocurrieron antes de la medida: el ajuste los aplicaría dos veces. Registre el corte de nuevo.', v_silo.codigo, public.num_es(v_kg, 'FM999G999G990.0');
    end if;
$a$),
    ('public.aprobar_ajuste_lote(uuid)', $a$  if s.clase = 'correccion' and exists$a$, $a$  if s.clase = 'ajuste' and s.motivo_tipo = 'conteo' and abs(public.conteo_tardio__antes_de_aprobar(null, l.id, s.solicitado_en)) >= 0.1 then
    raise exception 'Después de pedir este ajuste se guardaron movimientos del lote % que ocurrieron antes de contarlo: el ajuste los aplicaría dos veces. Rechácelo y pida uno nuevo.', l.codigo;
  end if;
  if s.clase = 'correccion' and exists$a$),
    -- Consumos que ocurrieron antes de contar: si el ajuste dejó el silo sin saldo, no se pierden ni se rechazan.
    ('public.consumo_por_receta(uuid, uuid, text, numeric)', $a$  select * into t from public.turnos_planta where id = p_turno;
$a$, $a$  select * into t from public.turnos_planta where id = p_turno;
  perform public.conteo_tardio__reponer(p_turno, p_silo, p_clase, p_kg);
$a$),
    ('public.soya_asentar_origen(uuid, numeric)', $a$  r := public.soya_reparto_turno(p_turno, p_kg);
$a$, $a$  perform public.conteo_tardio__reponer_soya(p_turno, p_kg);
  r := public.soya_reparto_turno(p_turno, p_kg);
$a$),
    ('public.registrar_evento_turno_base(uuid, jsonb)', $a$    if v_silo_codigo is null then raise exception 'Elija un silo activo.'; end if;
$a$, $a$    if v_silo_codigo is null then raise exception 'Elija un silo activo.'; end if;
    perform public.conteo_tardio__reponer(t.id, v_silo, v_clase, v_kg, v_lote, coalesce(v_ocurrido, case when t.estado = 'abierto' then now() end));
$a$),
    ('public.registrar_his_ext_turno(uuid, uuid, numeric, text, text, boolean)', $a$  perform pg_advisory_xact_lock(hashtext('his_ext__declarar'));
$a$, $a$  perform pg_advisory_xact_lock(hashtext('his_ext__declarar'));
  if t.estado <> 'abierto' then perform public.conteo_tardio__reponer(t.id, v_silo, 'subproducto', p_kg); end if;
$a$),
    ('public.his_ext__declarar(uuid, uuid, jsonb)', $a$    v_hay := public.his_ext__saldo_turno(t.id);
$a$, $a$    if t.estado <> 'abierto' then
      perform public.conteo_tardio__reponer(t.id, (select silo_id from public.motivos_planta where destino = 'his_ext' and silo_id is not null and activo order by silo_id limit 1), 'subproducto', v_kg);
    end if;
    v_hay := public.his_ext__saldo_turno(t.id);
$a$),
    -- La firma del jefe se pide en medio: antes solo se mide lo que se puede devolver y después se devuelve.
    ('public.registrar_cierre_dia(uuid, date, uuid, jsonb, uuid, text, text, uuid, jsonb, jsonb)', $a$  if v_disp < v_consumo then
$a$, $a$  if v_disp + (public.conteo_tardio__reponible(t_ancla.id, p_silo, 'materia_prima', v_consumo)).kg < v_consumo then
$a$),
    ('public.registrar_cierre_dia(uuid, date, uuid, jsonb, uuid, text, text, uuid, jsonb, jsonb)', $a$  v_partes := public.repartir_kg(v_consumo, v_peso_cons);
$a$, $a$  perform public.conteo_tardio__reponer(t_ancla.id, p_silo, 'materia_prima', v_consumo);
  v_partes := public.repartir_kg(v_consumo, v_peso_cons);
$a$)
  ) x (funcion, antes, despues) loop
    -- En producción algunas funciones tienen fines de línea de Windows: se quitan antes de buscar.
    v := replace(pg_get_functiondef(r.funcion::regprocedure), chr(13), '');
    if (length(v) - length(replace(v, r.antes, ''))) / length(r.antes) <> 1 then raise exception 'La función % no es la esperada: no se cambió nada.', r.funcion; end if;
    execute replace(v, r.antes, r.despues);
  end loop;
end $parche$;

-- ═════ 6 · Ver y resolver ═════
-- Quién resuelve: los mismos perfiles que aprueban el ajuste de ese silo; con «ajuste_con_respaldo» encendido, solo gerencia o el administrador.
create function public.conteo_tardio__resuelve(p_conteo uuid) returns boolean
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('gerencia')
      or (public.tiene_perfil('produccion') and not public.control_activo('ajuste_con_respaldo')
          and exists (select 1 from public.conteos_ajustados k where k.id = p_conteo and k.silo_id is not null and not public.es_silo_harina(k.silo_id)))
$$;

create function public.conciliaciones_conteo_lista(p_resueltas boolean default false) returns jsonb
language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
begin
  if not public.ve_balance_planta() then raise exception 'Las conciliaciones del conteo las ven producción, gerencia y el administrador.' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(q.j order by q.orden) from (
    select row_number() over (order by h.estado <> 'pendiente', coalesce(h.resuelto_en, h.creado_en) desc) as orden,
           jsonb_build_object('id', h.id, 'estado', h.estado, 'detalle', h.detalle, 'silo_id', k.silo_id, 'ubicacion', coalesce(s.codigo, lk.codigo), 'tipo_conteo', k.tipo,
             'corte', k.corte, 'contado_kg', k.kg_contado, 'sistema_kg', k.kg_sistema, 'ajuste_kg', k.ajuste_kg, 'ajuste_en', k.creado_en, 'ajuste_por', ua.nombre,
             'efectiva_desde', x.desde, 'efectiva_hasta', x.hasta, 'registrado_en', x.registrado_en, 'registrado_por', x.personas,
             'movido_kg', x.movido_kg, 'al_corte_kg', x.al_corte_kg, 'provisional_kg', x.provisional_kg, 'sin_aplicar_kg', h.sin_aplicar_kg,
             'supera_ajuste', x.al_corte_kg * k.ajuste_kg < 0 or abs(x.al_corte_kg) > abs(k.ajuste_kg) + 0.05,
             'lotes', x.lotes, 'creado_en', h.creado_en, 'resuelto_en', h.resuelto_en, 'resuelto_por', ur.nombre, 'motivo', h.motivo,
             'propio', x.propio, 'puede_resolver', h.estado = 'pendiente' and public.conteo_tardio__resuelve(k.id) and not x.propio) as j
      from public.conciliaciones_conteo h join public.conteos_ajustados k on k.id = h.conteo_ajustado_id
      left join public.silos s on s.id = k.silo_id left join public.lotes_producidos lk on lk.id = k.lote_id
      left join public.usuarios ua on ua.id = k.aprobado_por left join public.usuarios ur on ur.id = h.resuelto_por
      cross join lateral (
        select min(c.desde) as desde, max(c.hasta) as hasta, max(m.creado_en) filter (where c.papel = 'tardio') as registrado_en,
               string_agg(distinct u.nombre, ', ') filter (where c.papel = 'tardio') as personas, coalesce(bool_or(m.registrado_por = auth.uid()) filter (where c.papel = 'tardio'), false) as propio,
               coalesce(sum(m.kg) filter (where c.papel = 'tardio'), 0) as movido_kg, coalesce(sum(c.al_corte_kg), 0) as al_corte_kg, coalesce(sum(m.kg) filter (where c.papel <> 'tardio'), 0) as provisional_kg,
               (select coalesce(jsonb_agg(to_jsonb(g) order by g.lote), '[]') from (
                  select l.codigo as lote, coalesce(sum(m2.kg) filter (where c2.papel = 'tardio'), 0) as tardio_kg, coalesce(sum(m2.kg) filter (where c2.papel <> 'tardio'), 0) as provisional_kg
                    from public.conciliaciones_conteo_movs c2 join public.movimientos_lote m2 on m2.id = c2.movimiento_id join public.lotes_producidos l on l.id = m2.lote_id
                   where c2.conciliacion_id = h.id group by l.codigo) g) as lotes
          from public.conciliaciones_conteo_movs c join public.movimientos_lote m on m.id = c.movimiento_id left join public.usuarios u on u.id = m.registrado_por
         where c.conciliacion_id = h.id) x
     where h.estado = 'pendiente' or coalesce(p_resueltas, false)
     order by orden limit 200) q), '[]');
end $$;

-- compensar: el físico ya lo incluía, el contramovimiento queda firme. no_incluido: el físico no lo incluía, se devuelve con otro movimiento.
create function public.conciliacion_conteo_resolver(p_id uuid, p_decision text, p_motivo text default null) returns jsonb
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare h public.conciliaciones_conteo; k public.conteos_ajustados; v_motivo text := nullif(btrim(coalesce(p_motivo, '')), ''); v_kg numeric; v_final text;
begin
  v_final := case p_decision when 'compensar' then 'compensada' when 'no_incluido' then 'no_incluida' end;
  if v_final is null then raise exception 'Elija si el conteo ya lo incluía o no.'; end if;
  select * into h from public.conciliaciones_conteo where id = p_id;
  if h.id is null then raise exception 'La conciliación no existe.'; end if;
  if not public.conteo_tardio__resuelve(h.conteo_ajustado_id) then raise exception 'Esta conciliación la resuelve quien aprueba los ajustes de ese silo, gerencia o el administrador.' using errcode = '42501'; end if;
  select * into k from public.conteos_ajustados where id = h.conteo_ajustado_id;
  if k.silo_id is not null then perform public.conteo_tardio__bloquear(k.silo_id); else perform 1 from public.lotes_producidos where id = k.lote_id for update; end if;
  select * into h from public.conciliaciones_conteo where id = p_id for update;
  if h.estado = v_final then return jsonb_build_object('estado', h.estado, 'repetida', true); end if;
  if h.estado = 'reemplazada' then raise exception 'Un conteo posterior ya ajustó estas existencias: no queda nada por resolver.'; end if;
  if h.estado <> 'pendiente' then raise exception 'Esta conciliación ya fue resuelta.'; end if;
  if exists (select 1 from public.conciliaciones_conteo_movs c join public.movimientos_lote m on m.id = c.movimiento_id where c.conciliacion_id = h.id and c.papel = 'tardio' and m.registrado_por = auth.uid()) then
    raise exception 'La resuelve una persona distinta de quien guardó el registro tardío.' using errcode = '42501';
  end if;
  if length(v_motivo) > 300 then raise exception 'El motivo va hasta 300 letras.'; end if;
  if v_final = 'no_incluida' then
    if coalesce(length(v_motivo), 0) < 10 then raise exception 'Escriba cómo se comprobó que el conteo no lo incluía (al menos 10 letras).'; end if;
    select coalesce(sum(m.kg), 0) into v_kg from public.conciliaciones_conteo_movs c join public.movimientos_lote m on m.id = c.movimiento_id where c.conciliacion_id = h.id and c.papel <> 'tardio';
    if abs(v_kg) >= 0.05 then
      v_kg := v_kg + public.conteo_tardio__mover(h.id, -v_kg, 'reversion');
      if abs(v_kg) >= 0.05 then raise exception 'Ya no alcanza el saldo para descontar lo que el conteo no incluía. Pida recontar.'; end if;
    end if;
  else
    -- Lo que no se pudo aplicar por falta de saldo se intenta otra vez antes de dejarlo firme.
    perform public.conteo_tardio__cuadrar(h.id);
    select * into h from public.conciliaciones_conteo where id = h.id;
    if abs(h.sin_aplicar_kg) >= 0.05 then raise exception 'Faltan aplicar % kg porque los lotes ya no tienen saldo. Pida recontar.', public.num_es(h.sin_aplicar_kg, 'FM999G999G990.0'); end if;
  end if;
  update public.conciliaciones_conteo set estado = v_final, sin_aplicar_kg = 0, resuelto_por = auth.uid(), resuelto_en = now(), motivo = v_motivo where id = h.id;
  return jsonb_build_object('estado', v_final, 'repetida', false);
end $$;

-- Ajustes anteriores a esta migración: posibles dobles de los últimos 90 días. Solo calcula; no escribe ni compensa nada.
create function public.conteo_tardio_posibles() returns jsonb
language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
begin
  if not public.ve_balance_planta() then raise exception 'La revisión de ajustes anteriores la ven producción, gerencia y el administrador.' using errcode = '42501'; end if;
  return coalesce((
    with a as (
      select l.silo_id, coalesce(k.id, c.id, q.id) as ref, case when k.id is not null then 'cierre' when c.id is not null then 'conteo' else 'quincena' end as tipo,
             max(coalesce(public.hora_cierre_silo(k), c.medido_en, c.contado_en, q.medido_en)) as corte, min(m.creado_en) as aplicado, sum(m.kg) as ajuste_kg,
             bool_or(j.movimiento_id is not null) as vigente
        from public.movimientos_lote m join public.lotes_producidos l on l.id = m.lote_id
        left join public.cierres_lote_silo k on k.id = m.cierre_lote_id left join public.conteos_silo c on c.id = m.conteo_silo_id and k.id is null left join public.cortes_quincena q on q.id = m.corte_quincena_id
        left join public.conciliaciones_conteo_movs j on j.movimiento_id = m.id
       where m.tipo = 'ajuste' and m.motivo_tipo = 'conteo' and l.silo_id is not null and num_nonnulls(k.id, c.id, q.id) > 0 and k.anulado_en is null and m.creado_en > now() - interval '90 days'
       group by 1, 2, 3
    ), b as (select a.*, lead(a.aplicado) over (partition by a.silo_id order by a.aplicado) as siguiente from a),
    t as (
      select b.silo_id, b.ref, b.tipo, b.corte, b.aplicado, b.ajuste_kg, count(*) as registros, sum(p.kg) as tardio_kg, max(m.creado_en) as ultimo_en
        from b join public.lotes_producidos l on l.silo_id = b.silo_id join public.movimientos_lote m on m.lote_id = l.id and m.creado_en > b.aplicado and m.creado_en < coalesce(b.siguiente, 'infinity')
        cross join lateral public.conteo_tardio__parte(m, b.corte) p
       where not b.vigente and public.conteo_tardio__es_hecho(m) and p.kg <> 0 group by 1, 2, 3, 4, 5, 6)
    select jsonb_agg(jsonb_build_object('ubicacion', s.codigo, 'tipo_conteo', t.tipo, 'corte', t.corte, 'aplicado_en', t.aplicado, 'ajuste_kg', round(t.ajuste_kg, 1), 'tardio_kg', round(t.tardio_kg, 1), 'registros', t.registros, 'ultimo_en', t.ultimo_en) order by t.corte desc)
      from t join public.silos s on s.id = t.silo_id where abs(t.tardio_kg) >= 0.1), '[]');
end $$;

do $permisos$
declare r record;
begin
  for r in select p.oid::regprocedure as f from pg_proc p where p.pronamespace = 'public'::regnamespace and (p.proname like 'conteo\_tardio\_%' or p.proname like 'conciliacion%\_conteo\_%' or p.proname like 'trg\_conteo\_tardio\_%') loop
    execute format('revoke all on function %s from public, anon, authenticated', r.f);
  end loop;
end $permisos$;
grant execute on function public.conciliaciones_conteo_lista(boolean), public.conciliacion_conteo_resolver(uuid, text, text), public.conteo_tardio_posibles() to authenticated;
comment on function public.conciliaciones_conteo_lista(boolean) is 'Registros tardíos frente a conteos ya ajustados, con hora efectiva, de registro y de corte.';
comment on function public.conteo_tardio_posibles() is 'Posibles dobles de ajustes anteriores a la migración. Solo lectura.';

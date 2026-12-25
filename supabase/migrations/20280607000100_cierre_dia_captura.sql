-- Cierre del día (soya para leche): cada concepto se declara, el avance se guarda sin mover inventario y el cierre se
-- registra solo después de ver sus movimientos.
--
-- Qué agrega:
--   1. cierres_dia_planta.captura: cómo se declaró cada concepto (cantidad o cero confirmado). Los cierres anteriores
--      quedan en nulo: se muestran como siempre y no se les inventa el detalle.
--   2. cierres_dia_avance: lo escrito de un día que todavía no se puede cerrar (pendientes o sin respaldo). No es un
--      cierre: no crea movimientos, no cambia existencias ni turnos.
--   3. cierre_dia_previsualizar: corre registrar_cierre_dia y lo deshace; devuelve los movimientos que haría.
--   4. cierre_dia_registrar: valida contra el catálogo vigente, registra y exige que el resultado sea el del resumen.
--
-- Qué NO cambia: registrar_cierre_dia, merma_a_silo, balance_masa, anular_cierre_dia y aprobar_cierre_dia quedan
-- idénticas. El consumo, el reparto, los lotes y los silos se calculan como hoy.
-- No modifica ningún dato existente. Reversión: supabase/revertir/20280607000100_cierre_dia_captura.sql

-- ---------------------------------------------------------------------------
-- 1 · Detalle de lo declarado
-- ---------------------------------------------------------------------------
alter table public.cierres_dia_planta add column captura jsonb
  constraint cierres_dia_planta_captura_lista check (captura is null or jsonb_typeof(captura) = 'array');
comment on column public.cierres_dia_planta.captura is
  'Cómo se declaró cada concepto del catálogo: estado cantidad o cero, kg, punto y silo. Nulo en los cierres anteriores a 20280607000100.';

-- ---------------------------------------------------------------------------
-- 2 · Avance de un día sin cerrar
-- ---------------------------------------------------------------------------
create table public.cierres_dia_avance (
  linea_id uuid not null references public.lineas_planta (id) on delete cascade,
  fecha date not null,
  captura jsonb not null check (jsonb_typeof(captura) = 'array'),
  novedades text check (novedades is null or length(btrim(novedades)) between 2 and 500),
  guardado_por uuid default auth.uid() references public.usuarios (id) on delete set null,
  guardado_en timestamptz not null default now(),
  primary key (linea_id, fecha)
);
create index cierres_dia_avance_guardado_por on public.cierres_dia_avance (guardado_por);
comment on table public.cierres_dia_avance is
  'Cierre del día sin terminar: lo escrito, lo pendiente y lo que no tiene respaldo. No mueve inventario. Se borra al registrar el cierre.';
alter table public.cierres_dia_avance enable row level security;
revoke all on public.cierres_dia_avance from anon, authenticated;
grant select on public.cierres_dia_avance to authenticated;
create policy cierres_dia_avance_leer on public.cierres_dia_avance for select to authenticated using (public.lee_planta());

-- ---------------------------------------------------------------------------
-- 3 · Lo declarado frente al catálogo vigente
-- ---------------------------------------------------------------------------
-- Conceptos que lleva el cierre de una línea: motivos de merma activos de la línea o de todas.
create function public.cierre_dia_captura_revisar(p_linea uuid, p_captura jsonb, p_completa boolean)
returns jsonb language plpgsql stable security definer set search_path to 'public' as $$
declare
  x jsonb;
  mo public.motivos_planta;
  v_estado text;
  v_kg numeric;
  v_etapa uuid;
  v_nota text;
  v_vistos uuid[] := '{}';
  v_filas jsonb := '{}';
  v_faltan text;
  v_sin text;
begin
  if p_captura is null or jsonb_typeof(p_captura) <> 'array' then
    raise exception 'Faltan las cantidades del día.';
  end if;
  for x in select * from jsonb_array_elements(p_captura) loop
    begin
      select * into mo from public.motivos_planta where id = nullif(x ->> 'motivo_id', '')::uuid;
      v_kg := nullif(x ->> 'kg', '')::numeric;
      v_etapa := nullif(x ->> 'etapa_id', '')::uuid;
    exception when data_exception then
      raise exception 'Hay un dato mal escrito en las cantidades: revise lo que escribió.';
    end;
    if mo.id is null or mo.tipo <> 'merma' or not mo.activo or not (mo.lineas is null or p_linea = any (mo.lineas)) then
      raise exception 'El catálogo cambió: «%» ya no es un concepto de esta línea. Recargue la página.', coalesce(mo.nombre, 'un concepto');
    end if;
    if mo.id = any (v_vistos) then raise exception '«%» está dos veces.', mo.nombre; end if;
    v_vistos := v_vistos || mo.id;
    v_estado := coalesce(x ->> 'estado', '');
    v_nota := nullif(btrim(coalesce(x ->> 'nota', '')), '');
    if v_estado not in ('cantidad', 'cero', 'sin_respaldo', 'pendiente') then
      raise exception 'Indique cómo quedó «%»: cantidad, cero confirmado, sin respaldo o pendiente.', mo.nombre;
    end if;
    if v_estado = 'cantidad' then
      if v_kg is null or v_kg <= 0 or v_kg > 200000 then raise exception 'Revise los kg de «%».', mo.nombre; end if;
      if v_kg <> round(v_kg, 1) then raise exception 'Los kg de «%» llevan un decimal como máximo.', mo.nombre; end if;
    elsif v_estado = 'cero' then
      if coalesce(v_kg, 0) <> 0 then raise exception '«%» está en cero y trae kg: elija uno de los dos.', mo.nombre; end if;
      v_kg := 0;
    else
      if v_kg is not null then raise exception '«%» no tiene cantidad confirmada: no lleva kg.', mo.nombre; end if;
      if v_estado = 'sin_respaldo' and coalesce(length(v_nota), 0) < 5 then
        raise exception 'Escriba qué falta para respaldar «%».', mo.nombre;
      end if;
    end if;
    if v_etapa is not null and not exists (select 1 from public.etapas_planta e
                                            where e.id = v_etapa and e.linea_id = p_linea and e.activo) then
      raise exception 'El punto de proceso de «%» no es una etapa activa de la línea.', mo.nombre;
    end if;
    v_filas := v_filas || jsonb_build_object(mo.id::text, jsonb_build_object('motivo_id', mo.id, 'motivo', mo.nombre,
      'estado', v_estado, 'kg', v_kg, 'etapa_id', v_etapa, 'nota', case when v_estado = 'sin_respaldo' then left(v_nota, 200) end));
  end loop;

  if p_completa then
    select string_agg(m.nombre, ', ' order by m.orden, m.nombre) filter (where coalesce(v_filas -> m.id::text ->> 'estado', 'pendiente') = 'pendiente'),
           string_agg(m.nombre, ', ' order by m.orden, m.nombre) filter (where v_filas -> m.id::text ->> 'estado' = 'sin_respaldo')
      into v_faltan, v_sin
      from public.motivos_planta m
     where m.tipo = 'merma' and m.activo and (m.lineas is null or p_linea = any (m.lineas));
    if v_faltan is not null then
      raise exception 'Falta confirmar: %. Escriba los kg, o 0 si comprobó que no hubo.', v_faltan;
    end if;
    if v_sin is not null then
      raise exception 'Sin respaldo: %. El día no se cierra hasta confirmar esas cantidades; guarde el avance.', v_sin;
    end if;
  end if;

  return (select coalesce(jsonb_agg((v_filas -> m.id::text) || jsonb_build_object(
                   'clasificacion', coalesce(m.clasificacion, 'por_clasificar'), 'silo', s.codigo,
                   'etapa', (select nombre from public.etapas_planta where id = (v_filas -> m.id::text ->> 'etapa_id')::uuid)) order by m.orden, m.nombre), '[]')
            from public.motivos_planta m left join public.silos s on s.id = m.silo_id
           where v_filas ? m.id::text);
end $$;
revoke all on function public.cierre_dia_captura_revisar(uuid, jsonb, boolean) from public, anon, authenticated;

-- Guarda lo escrito sin cerrar el día. p_visto = guardado_en que vio la pantalla (nulo si no había avance).
create function public.cierre_dia_guardar_avance(p_linea uuid, p_fecha date, p_captura jsonb, p_novedades text, p_visto timestamptz)
returns timestamptz language plpgsql security definer set search_path to 'public' as $$
declare
  a public.cierres_dia_avance;
  v_captura jsonb;
  v_en timestamptz;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador registran el cierre del día.' using errcode = '42501';
  end if;
  if not public.linea_cierre_dia(p_linea, p_fecha) then raise exception 'La línea no lleva cierre del día en esa fecha.'; end if;
  if p_fecha > (now() at time zone 'America/La_Paz')::date then raise exception 'Ese día todavía no empezó.'; end if;
  -- El mismo candado que registrar_cierre_dia: el avance no se cruza con un cierre en curso.
  perform pg_advisory_xact_lock(hashtextextended('cierre_dia:' || p_linea::text || ':' || p_fecha::text, 0));
  if exists (select 1 from public.cierres_dia_planta where linea_id = p_linea and fecha = p_fecha and estado <> 'anulado') then
    raise exception 'El cierre del % ya está registrado.', to_char(p_fecha, 'DD/MM');
  end if;
  v_captura := public.cierre_dia_captura_revisar(p_linea, p_captura, false);
  select * into a from public.cierres_dia_avance where linea_id = p_linea and fecha = p_fecha;
  -- Al milisegundo: es lo que viaja por la pantalla.
  if a.linea_id is not null and date_trunc('milliseconds', a.guardado_en) is distinct from date_trunc('milliseconds', p_visto) then
    raise exception 'Otra persona guardó un avance de este día a las %. Abra la página en otra pestaña para verlo antes de guardar el suyo.',
      to_char(a.guardado_en at time zone 'America/La_Paz', 'HH24:MI');
  end if;
  insert into public.cierres_dia_avance as d (linea_id, fecha, captura, novedades, guardado_por, guardado_en)
  values (p_linea, p_fecha, v_captura, nullif(btrim(left(coalesce(p_novedades, ''), 500)), ''), auth.uid(), clock_timestamp())
  on conflict (linea_id, fecha) do update set captura = excluded.captura, novedades = excluded.novedades,
    guardado_por = excluded.guardado_por, guardado_en = excluded.guardado_en
  returning d.guardado_en into v_en;
  return v_en;
end $$;
revoke all on function public.cierre_dia_guardar_avance(uuid, date, jsonb, text, timestamptz) from public, anon;
grant execute on function public.cierre_dia_guardar_avance(uuid, date, jsonb, text, timestamptz) to authenticated;

-- ---------------------------------------------------------------------------
-- 4 · Resumen y registro
-- ---------------------------------------------------------------------------
-- Interna: valida lo declarado, llama a registrar_cierre_dia (sin cambios) y lee los movimientos que dejó.
create function public.cierre_dia_ejecutar(p_linea uuid, p_fecha date, p_silo uuid, p_captura jsonb, p_jefe uuid, p_pin text,
  p_novedades text, p_uid uuid, p_consumo jsonb, p_pesaje jsonb)
returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare
  v_captura jsonb;
  v_mov jsonb;
  r jsonb;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador registran el cierre del día.' using errcode = '42501';
  end if;
  -- Un reintento del mismo envío responde lo mismo aunque el catálogo haya cambiado después.
  if exists (select 1 from public.cierres_dia_planta where uid = p_uid) then
    return jsonb_build_object('estado', 'repetido');
  end if;
  v_captura := public.cierre_dia_captura_revisar(p_linea, p_captura, true);
  r := public.registrar_cierre_dia(p_linea, p_fecha, p_silo,
    (select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('motivo_id', x -> 'motivo_id', 'kg', x -> 'kg', 'etapa_id', x -> 'etapa_id'))), '[]')
       from jsonb_array_elements(v_captura) x where x ->> 'estado' = 'cantidad'),
    p_jefe, p_pin, p_novedades, p_uid, p_consumo, p_pesaje);
  if r ->> 'estado' <> 'ok' then return r; end if;
  update public.cierres_dia_planta set captura = v_captura where id = (r ->> 'cierre_id')::uuid;
  select coalesce(jsonb_agg(jsonb_build_object('tipo', q.tipo, 'lote', q.codigo, 'silo', q.silo, 'motivo', q.motivo, 'kg', q.kg, 'queda', q.saldo_kg)
                            order by q.tipo, q.silo, q.motivo, q.codigo), '[]') into v_mov
    from (select m.tipo, l.codigo, s.codigo as silo, mo.nombre as motivo, sum(m.kg) as kg, l.saldo_kg
            from public.movimientos_lote m
            join public.eventos_turno e on e.id = m.evento_turno_id and e.cierre_dia_id = (r ->> 'cierre_id')::uuid
            join public.lotes_producidos l on l.id = m.lote_id
            left join public.silos s on s.id = l.silo_id
            left join public.motivos_planta mo on mo.id = e.motivo_id
           group by m.tipo, l.codigo, s.codigo, mo.nombre, l.saldo_kg) q;
  return r || jsonb_build_object('captura', v_captura, 'movimientos', v_mov,
    'huella', md5(p_linea::text || p_fecha::text || p_silo::text || v_captura::text || coalesce(p_consumo::text, '')
                  || (select coalesce(string_agg(concat_ws('|', x ->> 'tipo', x ->> 'lote', x ->> 'motivo', x ->> 'kg'), ';' order by o), '')
                        from jsonb_array_elements(v_mov) with ordinality z(x, o))));
end $$;
revoke all on function public.cierre_dia_ejecutar(uuid, date, uuid, jsonb, uuid, text, text, uuid, jsonb, jsonb) from public, anon, authenticated;

-- Resumen antes de registrar: corre el cierre completo y lo deshace. Un PIN errado no se deshace: cuenta como intento.
create function public.cierre_dia_previsualizar(p_linea uuid, p_fecha date, p_silo uuid, p_captura jsonb, p_jefe uuid, p_pin text,
  p_novedades text, p_uid uuid, p_consumo jsonb default null, p_pesaje jsonb default null)
returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare
  r jsonb;
begin
  begin
    r := public.cierre_dia_ejecutar(p_linea, p_fecha, p_silo, p_captura, p_jefe, p_pin, p_novedades, p_uid, p_consumo, p_pesaje);
    if r ->> 'estado' = 'ok' then
      raise exception 'Resumen del cierre: se deshace.' using errcode = 'RY001';
    end if;
  exception when sqlstate 'RY001' then
    null;  -- lo registrado dentro de este bloque ya se deshizo; queda solo la respuesta
  end;
  return r - 'cierre_id';
end $$;
revoke all on function public.cierre_dia_previsualizar(uuid, date, uuid, jsonb, uuid, text, text, uuid, jsonb, jsonb) from public, anon;
grant execute on function public.cierre_dia_previsualizar(uuid, date, uuid, jsonb, uuid, text, text, uuid, jsonb, jsonb) to authenticated;

-- Registra el cierre. p_huella es la del resumen que se confirmó: si algo cambió entre medio, no registra nada.
create function public.cierre_dia_registrar(p_linea uuid, p_fecha date, p_silo uuid, p_captura jsonb, p_jefe uuid, p_pin text,
  p_novedades text, p_uid uuid, p_consumo jsonb, p_pesaje jsonb, p_huella text)
returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare
  r jsonb;
begin
  r := public.cierre_dia_ejecutar(p_linea, p_fecha, p_silo, p_captura, p_jefe, p_pin, p_novedades, p_uid, p_consumo, p_pesaje);
  if r ->> 'estado' <> 'ok' then return r; end if;
  if p_huella is distinct from r ->> 'huella' then
    raise exception 'Las existencias o las cantidades cambiaron después del resumen: no se registró nada. Revise los movimientos de nuevo.';
  end if;
  delete from public.cierres_dia_avance where linea_id = p_linea and fecha = p_fecha;
  return r;
end $$;
revoke all on function public.cierre_dia_registrar(uuid, date, uuid, jsonb, uuid, text, text, uuid, jsonb, jsonb, text) from public, anon;
grant execute on function public.cierre_dia_registrar(uuid, date, uuid, jsonb, uuid, text, text, uuid, jsonb, jsonb, text) to authenticated;

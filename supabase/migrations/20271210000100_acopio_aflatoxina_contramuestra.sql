-- =============================================================================
-- Fase 1 · Parte B (cambio) · Acopio de maní: RETENER PARA CONTRAMUESTRA un microlote cuyo resultado de aflatoxina
-- pasa el límite de su destino pero queda cerca de él (pedido del dueño, 13-dic-2026).
-- Se apoya en 20271202000100_acopio_calidad_microlote.sql y, como ella, va detrás del módulo «acopio».
--
--  1 · Configuración: acopio_configuracion.aflatoxina_margen_contramuestra_pct (X, de 0 a 50 %; vacío o 0 = apagado).
--      Viene en 20 %. Se cambia con guardar_configuracion_calidad_acopio() (solo el administrador, con motivo; queda en
--      acopio_calidad_cambios como los demás cambios de la configuración).
--  2 · Regla: un resultado DENTRO del límite de su destino pero a menos de X % de él queda «retenido para
--      contramuestra» en vez de liberado: total > límite × (1 − X/100), o B1 > límite de B1 × (1 − X/100) si el destino
--      tiene límite de B1 (sin B1 en el resultado se compara el total, como en acopio_dictamen). Fuera de límite todo
--      sigue igual. microlotes_acopio.aflatoxina_contramuestra_pct guarda el X con que quedó retenido (null = no).
--      · Al registrar el primer resultado (pendiente de laboratorio) y al cambiar de destino un microlote con resultado.
--      · Un liberado que recibe otro resultado sigue la regla de antes (solo fuera de límite lo retiene).
--  3 · Contramuestra: el siguiente resultado que se registra de un retenido para contramuestra va a una muestra nueva
--      y se evalúa como el primero: liberado, retenido (fuera de límite) u otra vez retenido para contramuestra.
--      También se puede liberar (gerencia o el administrador, con motivo: está dentro del límite), tomar otra muestra,
--      cambiar de destino o rechazar, como cualquier retenido. Cada paso queda en microlotes_acopio_eventos
--      (detalle.contramuestra_pct, detalle.contramuestra).
-- Reversión: supabase/revertir/20271210000100_acopio_aflatoxina_contramuestra.sql (se detiene si hay microlotes
-- retenidos para contramuestra).
-- =============================================================================

-- ---------------------------------------------------------------------------
-- 1 · Configuración y marca en el microlote
-- ---------------------------------------------------------------------------
alter table public.acopio_configuracion
  add column aflatoxina_margen_contramuestra_pct numeric(5, 2) default 20
    check (aflatoxina_margen_contramuestra_pct is null or aflatoxina_margen_contramuestra_pct between 0 and 50);
alter table public.acopio_configuracion alter column aflatoxina_margen_contramuestra_pct drop default;
comment on column public.acopio_configuracion.aflatoxina_margen_contramuestra_pct is
  'Margen para contramuestra (%): un resultado de aflatoxina dentro del límite del destino pero a menos de este porcentaje de él (total o B1) deja el microlote retenido para contramuestra. Vacío o 0 = no se retiene. Viene en 20; se cambia con motivo (acopio_calidad_cambios).';

alter table public.microlotes_acopio
  add column aflatoxina_contramuestra_pct numeric(5, 2),
  add constraint microlotes_acopio_contramuestra check (aflatoxina_contramuestra_pct is null
    or (aflatoxina_contramuestra_pct > 0 and aflatoxina_contramuestra_pct <= 50 and aflatoxina_dictamen = 'dentro_limite'));
comment on column public.microlotes_acopio.aflatoxina_contramuestra_pct is
  'Si quedó retenido para contramuestra: el margen (%) con que se evaluó (su resultado quedó dentro del límite pero a menos de ese porcentaje). null = no. El siguiente resultado va a una muestra nueva y se evalúa como el primero.';

-- ¿Dentro del límite pero a menos de p_pct % de él? Total sobre límite × (1 − p_pct/100), o B1 (el total si el
-- resultado no trae B1) sobre límite de B1 × (1 − p_pct/100) cuando el destino tiene límite de B1. p_pct vacío o 0 = no.
create or replace function public.acopio_cerca_limite(p_ppb numeric, p_b1 numeric, p_limite numeric, p_limite_b1 numeric, p_pct numeric)
returns boolean language sql immutable
set search_path = public as $$
  select coalesce(p_pct, 0) > 0
     and public.acopio_dictamen(p_ppb, p_b1, p_limite, p_limite_b1) = 'dentro_limite'
     and (p_ppb > p_limite * (1 - p_pct / 100)
          or (p_limite_b1 is not null and coalesce(p_b1, p_ppb) > p_limite_b1 * (1 - p_pct / 100)))
$$;
revoke all on function public.acopio_cerca_limite(numeric, numeric, numeric, numeric, numeric) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 2 · Funciones de 20271202000100 con el margen para contramuestra
-- ---------------------------------------------------------------------------

-- p_datos: {aflatoxina_obligatoria?, calibres_tolerancia_pct?, aflatoxina_margen_contramuestra_pct?, motivo} (solo
-- cambia lo que llega; vacío o null en el margen = no se retiene para contramuestra; el motivo es
-- obligatorio si algo cambia). Devuelve true si cambió algo.
create or replace function public.guardar_configuracion_calidad_acopio(p_datos jsonb)
returns boolean language plpgsql security definer
set search_path = public as $$
declare
  v_afla boolean;
  v_tol numeric;
  v_margen numeric;
  v_motivo text;
  c public.acopio_configuracion;
  antes public.acopio_configuracion;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.acopio_es_admin(), 'Solo el administrador cambia la configuración del acopio.');
  if p_datos is null or jsonb_typeof(p_datos) <> 'object' then raise exception 'Faltan los datos.'; end if;
  select * into c from public.acopio_configuracion where id for update;
  antes := c;
  if p_datos ? 'aflatoxina_obligatoria' then
    v_afla := case when jsonb_typeof(p_datos -> 'aflatoxina_obligatoria') = 'boolean' then (p_datos ->> 'aflatoxina_obligatoria')::boolean
                   when p_datos ->> 'aflatoxina_obligatoria' in ('true', 'false') then (p_datos ->> 'aflatoxina_obligatoria')::boolean end;
    if v_afla is null then raise exception 'Indique si el análisis de aflatoxina es obligatorio (sí o no).'; end if;
    c.aflatoxina_obligatoria := v_afla;
  end if;
  if p_datos ? 'calibres_tolerancia_pct' then
    v_tol := public.acopio_numero(p_datos ->> 'calibres_tolerancia_pct', 'La tolerancia de la suma de calibres debe ser un número.');
    if v_tol is null or v_tol < 0 or v_tol > 5 then
      raise exception 'La tolerancia de la suma de calibres va de 0 a 5 puntos.';
    end if;
    c.calibres_tolerancia_pct := round(v_tol, 2);
  end if;
  if p_datos ? 'aflatoxina_margen_contramuestra_pct' then
    v_margen := public.acopio_numero(p_datos ->> 'aflatoxina_margen_contramuestra_pct',
      'El margen para contramuestra debe ser un número (%).');
    if v_margen is not null and (v_margen < 0 or v_margen > 50) then
      raise exception 'El margen para contramuestra va de 0 a 50 %% (vacío o 0 = no se retiene para contramuestra).';
    end if;
    c.aflatoxina_margen_contramuestra_pct := round(v_margen, 2);
  end if;
  if c.aflatoxina_obligatoria = antes.aflatoxina_obligatoria and c.calibres_tolerancia_pct = antes.calibres_tolerancia_pct
     and c.aflatoxina_margen_contramuestra_pct is not distinct from antes.aflatoxina_margen_contramuestra_pct then
    return false;
  end if;
  v_motivo := public.acopio_motivo(p_datos ->> 'motivo', 'Escriba el motivo del cambio (al menos 5 letras).');
  if v_motivo is null then
    raise exception '%', case when antes.aflatoxina_obligatoria and not c.aflatoxina_obligatoria
      then 'Escriba el motivo para dejar el análisis de aflatoxina sin obligación (queda en la historia).'
      when coalesce(antes.aflatoxina_margen_contramuestra_pct, 0) > 0 and coalesce(c.aflatoxina_margen_contramuestra_pct, 0) = 0
      then 'Escriba el motivo para dejar de retener para contramuestra (queda en la historia).'
      else 'Escriba el motivo del cambio (queda en la historia).' end;
  end if;
  update public.acopio_configuracion
     set aflatoxina_obligatoria = c.aflatoxina_obligatoria, calibres_tolerancia_pct = c.calibres_tolerancia_pct,
         aflatoxina_margen_contramuestra_pct = c.aflatoxina_margen_contramuestra_pct,
         actualizado_en = now(), actualizado_por = auth.uid()
   where id;
  insert into public.acopio_calidad_cambios (tipo, antes, despues, motivo, usuario)
  values ('configuracion',
          jsonb_build_object('aflatoxina_obligatoria', antes.aflatoxina_obligatoria, 'calibres_tolerancia_pct', antes.calibres_tolerancia_pct,
                             'aflatoxina_margen_contramuestra_pct', antes.aflatoxina_margen_contramuestra_pct),
          jsonb_build_object('aflatoxina_obligatoria', c.aflatoxina_obligatoria, 'calibres_tolerancia_pct', c.calibres_tolerancia_pct,
                             'aflatoxina_margen_contramuestra_pct', c.aflatoxina_margen_contramuestra_pct),
          v_motivo, auth.uid());
  return true;
end $$;
revoke all on function public.guardar_configuracion_calidad_acopio(jsonb) from public, anon;
grant execute on function public.guardar_configuracion_calidad_acopio(jsonb) to authenticated;

-- p_datos: {id? (lo arma la pantalla: si llega dos veces no se duplica), microlote_id, ppb, b1_ppb?, metodo,
--   laboratorio?, codigo_muestra?, certificado?, fecha?, ubicacion? (si el microlote no tiene y queda retenido)}
-- Se compara SIEMPRE con el destino del microlote (no se elige aquí: el destino lo cambian gerencia o el
-- administrador con decidir_microlote_acopio). Cada resultado se guarda; en el microlote manda el peor de la muestra
-- vigente, así que un resultado nuevo nunca mejora a un retenido (solo una muestra nueva ordenada por gerencia).
--  · pendiente de laboratorio: dentro del límite → liberado; fuera → retenido; dentro pero a menos del margen para
--    contramuestra (acopio_configuracion.aflatoxina_margen_contramuestra_pct) → retenido para contramuestra.
--  · retenido para contramuestra: este resultado es la contramuestra: va a una muestra nueva y se evalúa como el
--    primero (liberado, retenido o, otra vez cerca del límite, retenido para contramuestra).
--  · liberado: si este resultado está fuera del límite → retenido; si no, sigue liberado.
--  · retenido (fuera de límite): sigue retenido.
-- Devuelve {id, estado, dictamen (el que manda), dictamen_resultado (el de este resultado), cuenta, limite_ppb, limite_b1_ppb,
-- contramuestra_pct (el margen, si quedó retenido para contramuestra), contramuestra (true si este resultado fue la contramuestra)}.
create or replace function public.registrar_aflatoxina_acopio(p_datos jsonb)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  v_hoy date := (now() at time zone 'America/La_Paz')::date;
  m public.microlotes_acopio;
  d public.acopio_destinos;
  ra public.resultados_aflatoxina_acopio;
  peor record;
  v_res uuid;
  v_id uuid;
  v_ppb numeric;
  v_b1 numeric;
  v_metodo text;
  v_lab text;
  v_codigo text;
  v_cert text;
  v_fecha date;
  v_ubic text;
  v_dictamen text;
  v_estado text;
  v_muestra smallint;
  v_contra boolean;
  v_margen numeric;
  v_cerca numeric;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.puede_registrar_recepcion(),
    'Los resultados de laboratorio los registran recepción (almacén), producción o el administrador.');
  if p_datos is null or jsonb_typeof(p_datos) <> 'object' then raise exception 'Faltan los datos del resultado.'; end if;
  if nullif(btrim(p_datos ->> 'destino_id'), '') is not null then
    raise exception 'El destino no se cambia al registrar un resultado: lo cambian gerencia o el administrador, con motivo.';
  end if;
  v_res := public.acopio_uuid(p_datos ->> 'id', 'El identificador del resultado no es válido.');
  v_id := public.acopio_uuid(p_datos ->> 'microlote_id', 'El microlote no es válido.');
  select * into m from public.microlotes_acopio where id = v_id for update;
  if m.id is null then raise exception 'El microlote no existe.'; end if;

  -- Ya registrado (doble toque o reintento): mismo microlote, mismo resultado.
  if v_res is not null then
    select * into ra from public.resultados_aflatoxina_acopio where id = v_res;
    if ra.id is not null then
      if ra.microlote_id <> m.id then raise exception 'El identificador del resultado ya se usó en otro microlote. Recargue la página.'; end if;
      return jsonb_build_object('id', ra.id, 'repetido', true, 'estado', m.estado, 'dictamen', m.aflatoxina_dictamen,
        'dictamen_resultado', ra.dictamen, 'cuenta', ra.cuenta, 'limite_ppb', ra.limite_ppb, 'limite_b1_ppb', ra.limite_b1_ppb);
    end if;
  end if;
  if m.estado in ('anulado', 'rechazado') then raise exception 'El microlote está %: no se registra su resultado.', m.estado; end if;
  if m.destino_id is null then
    raise exception 'El microlote no tiene destino: gerencia o el administrador se lo asignan (decisión «cambiar de destino») antes de registrar el resultado.';
  end if;
  select * into d from public.acopio_destinos where id = m.destino_id;

  v_ppb := public.acopio_numero(p_datos ->> 'ppb', 'El resultado de aflatoxina debe ser un número (ppb).');
  if v_ppb is null then raise exception 'Escriba el resultado de aflatoxinas totales (ppb).'; end if;
  v_ppb := round(v_ppb, 2);
  if v_ppb < 0 or v_ppb > 10000 then raise exception 'El resultado de aflatoxina va de 0 a 10.000 ppb.'; end if;
  v_b1 := public.acopio_numero(p_datos ->> 'b1_ppb', 'El resultado de aflatoxina B1 debe ser un número (ppb).');
  if v_b1 is not null then
    v_b1 := round(v_b1, 2);
    if v_b1 < 0 or v_b1 > v_ppb then raise exception 'La aflatoxina B1 va de 0 hasta el total (% ppb).', public.acopio_texto_numero(v_ppb); end if;
  end if;
  v_metodo := nullif(btrim(regexp_replace(coalesce(p_datos ->> 'metodo', ''), '\s+', ' ', 'g')), '');
  if v_metodo is null or length(v_metodo) not between 2 and 60 then
    raise exception 'Escriba el método del análisis (2 a 60 caracteres), por ejemplo HPLC o tira rápida.';
  end if;
  v_lab := nullif(btrim(regexp_replace(coalesce(p_datos ->> 'laboratorio', ''), '\s+', ' ', 'g')), '');
  if v_lab is not null and length(v_lab) not between 2 and 80 then raise exception 'El laboratorio va de 2 a 80 caracteres.'; end if;
  v_codigo := nullif(btrim(p_datos ->> 'codigo_muestra'), '');
  if v_codigo is not null and length(v_codigo) > 40 then raise exception 'El código de la muestra va hasta 40 caracteres.'; end if;
  v_cert := nullif(btrim(p_datos ->> 'certificado'), '');
  if v_cert is not null and length(v_cert) > 60 then raise exception 'El número de certificado va hasta 60 caracteres.'; end if;
  begin
    v_fecha := coalesce(nullif(btrim(p_datos ->> 'fecha'), '')::date, v_hoy);
  exception when others then
    raise exception 'La fecha del resultado no es válida.';
  end;
  if v_fecha > v_hoy then raise exception 'La fecha del resultado no puede ser posterior a hoy.'; end if;
  if v_fecha < (select fecha from public.boletas_acopio where id = m.boleta_id) then
    raise exception 'La fecha del resultado no puede ser anterior a la boleta.';
  end if;

  v_dictamen := public.acopio_dictamen(v_ppb, v_b1, d.limite_ppb, d.limite_b1_ppb);
  -- Retenido para contramuestra: este resultado es la contramuestra (una muestra nueva que se evalúa como la primera).
  v_contra := m.estado = 'retenido' and m.aflatoxina_contramuestra_pct is not null;
  v_muestra := m.muestra;
  if v_contra then
    if m.muestra >= 99 then raise exception 'El microlote ya tiene 99 muestras.'; end if;
    v_muestra := m.muestra + 1;
  end if;
  select aflatoxina_margen_contramuestra_pct into v_margen from public.acopio_configuracion where id;
  if (m.estado = 'pendiente_laboratorio' or v_contra)
     and public.acopio_cerca_limite(v_ppb, v_b1, d.limite_ppb, d.limite_b1_ppb, v_margen) then
    v_cerca := v_margen;
  end if;
  v_estado := case when m.estado = 'retenido' and not v_contra then 'retenido'
                   when m.estado = 'liberado' then case when v_dictamen = 'fuera_limite' then 'retenido' else 'liberado' end
                   when v_dictamen = 'fuera_limite' or v_cerca is not null then 'retenido' else 'liberado' end;
  -- Lo que queda retenido tiene dónde encontrarse.
  v_ubic := m.ubicacion;
  if v_estado = 'retenido' and v_ubic is null then
    v_ubic := nullif(btrim(regexp_replace(coalesce(p_datos ->> 'ubicacion', ''), '\s+', ' ', 'g')), '');
    if v_ubic is null then raise exception 'Escriba la ubicación (almacén o pila) del microlote: queda retenido.'; end if;
    if length(v_ubic) not between 2 and 60 then raise exception 'La ubicación (almacén o pila) va de 2 a 60 caracteres.'; end if;
  end if;

  insert into public.resultados_aflatoxina_acopio (id, microlote_id, muestra, ppb, b1_ppb, metodo, laboratorio, codigo_muestra, certificado,
                                                    fecha, destino_id, limite_ppb, limite_b1_ppb, dictamen, cuenta, registrado_por)
  values (coalesce(v_res, gen_random_uuid()), m.id, v_muestra, v_ppb, v_b1, v_metodo, v_lab, v_codigo, v_cert,
          v_fecha, d.id, d.limite_ppb, d.limite_b1_ppb, v_dictamen, false, auth.uid())
  returning * into ra;
  select * into peor from public.acopio_peor_resultado(m.id, v_muestra, d.limite_ppb, d.limite_b1_ppb);
  update public.resultados_aflatoxina_acopio set cuenta = (peor.id = ra.id) where id = ra.id returning * into ra;
  update public.microlotes_acopio
     set aflatoxina_resultado_id = peor.id, aflatoxina_ppb = peor.ppb, aflatoxina_b1_ppb = peor.b1_ppb,
         aflatoxina_limite_ppb = d.limite_ppb, aflatoxina_limite_b1_ppb = d.limite_b1_ppb, aflatoxina_dictamen = peor.dictamen,
         estado = v_estado, ubicacion = v_ubic, muestra = v_muestra, aflatoxina_contramuestra_pct = v_cerca
   where id = m.id;
  insert into public.microlotes_acopio_eventos (microlote_id, evento, estado, detalle, usuario)
  values (m.id, 'laboratorio', v_estado, jsonb_build_object('resultado_id', ra.id, 'muestra', v_muestra, 'ppb', v_ppb, 'b1_ppb', v_b1,
          'limite_ppb', d.limite_ppb, 'limite_b1_ppb', d.limite_b1_ppb, 'destino', d.nombre, 'dictamen', v_dictamen,
          'cuenta', ra.cuenta, 'dictamen_microlote', peor.dictamen, 'metodo', v_metodo, 'laboratorio', v_lab,
          'codigo_muestra', v_codigo, 'certificado', v_cert, 'fecha', v_fecha, 'estado_antes', m.estado,
          'contramuestra', v_contra, 'contramuestra_pct', v_cerca), auth.uid());
  return jsonb_build_object('id', ra.id, 'estado', v_estado, 'dictamen', peor.dictamen, 'dictamen_resultado', v_dictamen,
    'cuenta', ra.cuenta, 'limite_ppb', d.limite_ppb, 'limite_b1_ppb', d.limite_b1_ppb, 'contramuestra_pct', v_cerca,
    'contramuestra', v_contra);
end $$;
revoke all on function public.registrar_aflatoxina_acopio(jsonb) from public, anon;
grant execute on function public.registrar_aflatoxina_acopio(jsonb) to authenticated;

-- Retener a la espera de laboratorio (por ejemplo, ante una sospecha): un liberado vuelve a «pendiente de laboratorio»
-- con una muestra nueva y solo sale con un resultado de ella. Los resultados anteriores quedan guardados.
-- p_ubicacion: dónde está, si el microlote todavía no la tiene (lo que espera laboratorio la necesita).
create or replace function public.retener_microlote_acopio(p_id uuid, p_motivo text, p_ubicacion text default null)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_motivo text;
  v_ubic text;
  m public.microlotes_acopio;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.puede_registrar_recepcion() or public.tiene_perfil('gerencia'),
    'Retienen un microlote recepción (almacén), producción, gerencia o el administrador.');
  v_motivo := public.acopio_motivo(p_motivo, 'Escriba el motivo de la retención (al menos 5 letras).');
  if v_motivo is null then raise exception 'Escriba el motivo de la retención (al menos 5 letras).'; end if;
  select * into m from public.microlotes_acopio where id = p_id for update;
  if m.id is null then raise exception 'El microlote no existe.'; end if;
  if m.estado <> 'liberado' then
    raise exception 'Solo se retiene un microlote liberado (este está %).', replace(m.estado, '_', ' ');
  end if;
  v_ubic := coalesce(m.ubicacion, nullif(btrim(regexp_replace(coalesce(p_ubicacion, ''), '\s+', ' ', 'g')), ''));
  if v_ubic is null then raise exception 'Escriba la ubicación (almacén o pila) del microlote: queda pendiente de laboratorio.'; end if;
  if length(v_ubic) not between 2 and 60 then raise exception 'La ubicación (almacén o pila) va de 2 a 60 caracteres.'; end if;
  if m.muestra >= 99 then raise exception 'El microlote ya tiene 99 muestras.'; end if;
  update public.microlotes_acopio
     set estado = 'pendiente_laboratorio', requiere_laboratorio = true, muestra = m.muestra + 1, ubicacion = v_ubic,
         aflatoxina_resultado_id = null, aflatoxina_ppb = null, aflatoxina_b1_ppb = null, aflatoxina_limite_ppb = null,
         aflatoxina_limite_b1_ppb = null, aflatoxina_dictamen = null, aflatoxina_contramuestra_pct = null
   where id = p_id;
  insert into public.microlotes_acopio_eventos (microlote_id, evento, estado, motivo, detalle, usuario)
  values (p_id, 'retenido', 'pendiente_laboratorio', v_motivo,
          jsonb_build_object('ppb_anterior', m.aflatoxina_ppb, 'resultado_anterior', m.aflatoxina_resultado_id, 'muestra', m.muestra + 1),
          auth.uid());
end $$;
revoke all on function public.retener_microlote_acopio(uuid, text, text) from public, anon;
grant execute on function public.retener_microlote_acopio(uuid, text, text) to authenticated;

-- Decisión de gerencia (o del administrador), siempre con motivo:
--  · liberar: un retenido. Si está fuera de límite manda la acción de su destino: «rechazar» y «otro destino» no se
--    liberan (se rechaza o se cambia de destino); «retener» y «precio distinto» los libera solo el administrador. Uno
--    retenido para contramuestra (dentro del límite) lo liberan gerencia o el administrador, con motivo.
--  · rechazar: un retenido, pendiente de laboratorio o liberado queda rechazado (no se consume ni se liquida).
--  · cambiar_destino: un pendiente de laboratorio, retenido o liberado pasa a otro destino (activo). Con resultado,
--    el peor de la muestra vigente se compara con los límites nuevos: dentro → liberado, fuera → retenido; dentro pero
--    algún resultado de la muestra a menos del margen para contramuestra → retenido para contramuestra.
--  · remuestrear: un retenido vuelve a «pendiente de laboratorio» con una muestra nueva; solo así un resultado nuevo
--    puede dejarlo dentro del límite. Los resultados anteriores quedan guardados.
create or replace function public.decidir_microlote_acopio(p_id uuid, p_decision text, p_motivo text, p_destino uuid default null)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  v_motivo text;
  m public.microlotes_acopio;
  d public.acopio_destinos;
  actual public.acopio_destinos;
  peor record;
  v_estado text;
  v_evento text;
  v_detalle jsonb;
  v_margen numeric;
  v_cerca numeric;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.acopio_decide(), 'Solo gerencia o el administrador deciden sobre un microlote.');
  if p_decision is null or p_decision not in ('liberar', 'rechazar', 'cambiar_destino', 'remuestrear') then
    raise exception 'Elija la decisión: liberar, rechazar, cambiar de destino o tomar otra muestra.';
  end if;
  v_motivo := public.acopio_motivo(p_motivo, 'Escriba el motivo de la decisión (al menos 5 letras).');
  if v_motivo is null then raise exception 'Escriba el motivo de la decisión (al menos 5 letras).'; end if;
  select * into m from public.microlotes_acopio where id = p_id for update;
  if m.id is null then raise exception 'El microlote no existe.'; end if;
  select * into actual from public.acopio_destinos where id = m.destino_id;
  v_detalle := jsonb_build_object('estado_antes', m.estado, 'ppb', m.aflatoxina_ppb, 'b1_ppb', m.aflatoxina_b1_ppb,
                                  'dictamen_antes', m.aflatoxina_dictamen, 'destino_antes', actual.nombre,
                                  'contramuestra_pct_antes', m.aflatoxina_contramuestra_pct);

  if p_decision = 'rechazar' then
    if m.estado not in ('retenido', 'pendiente_laboratorio', 'liberado') then
      raise exception 'El microlote ya está %: no se rechaza.', m.estado;
    end if;
    update public.microlotes_acopio
       set estado = 'rechazado', decision_motivo = v_motivo, decision_por = auth.uid(), decision_en = now()
     where id = p_id;
    v_estado := 'rechazado';
    v_evento := 'rechazado';

  elsif p_decision = 'remuestrear' then
    if m.estado <> 'retenido' then raise exception 'Solo se toma otra muestra de un microlote retenido.'; end if;
    if m.muestra >= 99 then raise exception 'El microlote ya tiene 99 muestras.'; end if;
    update public.microlotes_acopio
       set estado = 'pendiente_laboratorio', requiere_laboratorio = true, muestra = m.muestra + 1,
           aflatoxina_resultado_id = null, aflatoxina_ppb = null, aflatoxina_b1_ppb = null, aflatoxina_limite_ppb = null,
           aflatoxina_limite_b1_ppb = null, aflatoxina_dictamen = null, aflatoxina_contramuestra_pct = null,
           decision_motivo = v_motivo, decision_por = auth.uid(), decision_en = now()
     where id = p_id;
    v_estado := 'pendiente_laboratorio';
    v_evento := 'remuestreo';
    v_detalle := v_detalle || jsonb_build_object('muestra', m.muestra + 1, 'resultado_anterior', m.aflatoxina_resultado_id);

  elsif p_decision = 'liberar' then
    if m.estado <> 'retenido' then raise exception 'Solo se libera un microlote retenido (con su resultado de laboratorio).'; end if;
    if m.aflatoxina_ppb is null then raise exception 'No se libera un microlote sin su resultado de aflatoxina.'; end if;
    if m.aflatoxina_dictamen = 'fuera_limite' then
      if actual.accion = 'rechazar' then
        raise exception 'Con el destino «%», fuera de límite corresponde rechazar: se rechaza o se cambia de destino (no se libera).', actual.nombre;
      elsif actual.accion = 'otro_destino' then
        raise exception 'Con el destino «%», fuera de límite corresponde pasarlo a otro destino: cambie el destino (no se libera).', actual.nombre;
      end if;
      perform public.exigir_permiso(public.acopio_es_admin(),
        'Un microlote fuera de límite lo libera solo el administrador, con motivo (o gerencia cambia el destino, toma otra muestra o lo rechaza).');
    end if;
    update public.microlotes_acopio
       set estado = 'liberado', aflatoxina_contramuestra_pct = null, decision_motivo = v_motivo, decision_por = auth.uid(), decision_en = now()
     where id = p_id;
    v_estado := 'liberado';
    v_evento := 'liberado';
    v_detalle := v_detalle || jsonb_build_object('accion_destino', actual.accion);

  else -- cambiar_destino
    if m.estado not in ('pendiente_laboratorio', 'retenido', 'liberado') then
      raise exception 'Solo se cambia el destino de un microlote pendiente de laboratorio, retenido o liberado.';
    end if;
    select * into d from public.acopio_destinos where id = p_destino and activo;
    if d.id is null then raise exception 'Elija un destino activo.'; end if;
    if d.id = m.destino_id then raise exception 'El microlote ya tiene ese destino.'; end if;
    v_estado := m.estado;
    if m.aflatoxina_ppb is not null then
      select * into peor from public.acopio_peor_resultado(m.id, m.muestra, d.limite_ppb, d.limite_b1_ppb);
      select aflatoxina_margen_contramuestra_pct into v_margen from public.acopio_configuracion where id;
      if peor.dictamen = 'dentro_limite' and exists (
           select 1 from public.resultados_aflatoxina_acopio r
            where r.microlote_id = m.id and r.muestra = m.muestra
              and public.acopio_cerca_limite(r.ppb, r.b1_ppb, d.limite_ppb, d.limite_b1_ppb, v_margen)) then
        v_cerca := v_margen;
      end if;
      v_estado := case when peor.dictamen = 'dentro_limite' and v_cerca is null then 'liberado' else 'retenido' end;
      if v_estado = 'retenido' and m.ubicacion is null then
        raise exception 'Con el destino nuevo queda retenido: primero escriba su ubicación (almacén o pila).';
      end if;
      update public.microlotes_acopio
         set destino_id = d.id, estado = v_estado, aflatoxina_resultado_id = peor.id, aflatoxina_ppb = peor.ppb,
             aflatoxina_b1_ppb = peor.b1_ppb, aflatoxina_limite_ppb = d.limite_ppb, aflatoxina_limite_b1_ppb = d.limite_b1_ppb,
             aflatoxina_dictamen = peor.dictamen, aflatoxina_contramuestra_pct = v_cerca, decision_motivo = v_motivo, decision_por = auth.uid(), decision_en = now()
       where id = p_id;
      v_detalle := v_detalle || jsonb_build_object('dictamen', peor.dictamen, 'contramuestra_pct', v_cerca);
    else
      update public.microlotes_acopio
         set destino_id = d.id, decision_motivo = v_motivo, decision_por = auth.uid(), decision_en = now()
       where id = p_id;
    end if;
    v_evento := 'destino';
    v_detalle := v_detalle || jsonb_build_object('destino', d.nombre, 'limite_ppb', d.limite_ppb, 'limite_b1_ppb', d.limite_b1_ppb);
  end if;

  insert into public.microlotes_acopio_eventos (microlote_id, evento, estado, motivo, detalle, usuario)
  values (p_id, v_evento, v_estado, v_motivo, v_detalle, auth.uid());
  return jsonb_build_object('estado', v_estado, 'dictamen', (select aflatoxina_dictamen from public.microlotes_acopio where id = p_id));
end $$;
revoke all on function public.decidir_microlote_acopio(uuid, text, text, uuid) from public, anon;
grant execute on function public.decidir_microlote_acopio(uuid, text, text, uuid) to authenticated;

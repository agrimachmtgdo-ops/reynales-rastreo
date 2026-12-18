-- Auditoría del módulo de producción (17-dic) · Fase 2, aprobada por Ronald «Aprobado con la A» (17-dic 20:36 La Paz).
--
-- 1. Harina · conteo a ciegas: el formulario de envasado ya no muestra el saldo del silo antes de que se escriba el
--    conteo de sacos (cambio solo de pantalla).
-- 2. Harina · «¿El silo quedó vacío?»: al envasar, quien registró el envasado puede marcar que el silo quedó vacío y
--    el lote del silo se cierra con lo contado. Así sale el kg/h real de las extrusoras y entra al historial de factores
--    (el disparador factor_al_cierre_lote ya existe). Para eso:
--      a. cierre_lote_silo_interno: el cuerpo de registrar_cierre_lote_silo sin la revisión de perfil; nadie lo
--         ejecuta desde afuera.
--      b. registrar_cierre_lote_silo: igual que antes (producción o el administrador), ahora llama al interno.
--      c. cerrar_lote_al_envasar(uid del envasado): solo quien registró ese envasado, en los 15 minutos siguientes,
--         si es el último envasado vigente del silo y el silo es de una línea con producción estimada.
-- 3. Leche · opción A: la salida de soya sigue siendo envasado + mermas anotadas; el cierre del día avisa si el
--    rendimiento queda bajo el de la línea (cambio de pantalla). El rendimiento (98 % en Soya para leche) se edita
--    ahora también en Catálogos › Planta › Líneas con guardar_rendimiento_linea.
-- Reversión: supabase/revertir/20280330000100_produccion_auditoria_f2.sql

-- 2a · Cierre de lote sin la revisión de perfil (solo lo llaman las funciones de esta base) -------------------------
create or replace function public.cierre_lote_silo_interno(p_silo uuid, p_motivo text)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  s public.silos;
  c public.conteos_silo;
  l record;
  r jsonb;
  v_cierre uuid;
  v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
  v_hoy date := (now() at time zone 'America/La_Paz')::date;
  v_lunes date;
  v_saldo numeric;
  v_recibido numeric;
  v_texto text;
  v_lotes jsonb := '[]';
  v_antes jsonb;
begin
  if v_motivo is null or length(v_motivo) < 3 then raise exception 'Escriba el motivo o una nota del cierre de lote.'; end if;
  if length(v_motivo) > 300 then raise exception 'El motivo va hasta 300 letras.'; end if;
  select * into s from public.silos where id = p_silo for update;
  if s.id is null or not s.activo then raise exception 'El silo no existe o está inactivo.'; end if;
  if exists (select 1 from public.cierres_lote_silo where silo_id = s.id and anulado_en is null
              and hasta > now() - interval '1 minute') then
    raise exception 'El cierre de lote de % ya se registró.', s.codigo;
  end if;

  perform 1 from public.lotes_producidos where silo_id = s.id and saldo_kg > 0 for update;
  r := public.resumen_cierre_lote(s.id);
  if (r ->> 'lotes_no_granel')::integer > 0 then
    raise exception 'El silo % tiene lotes en sacos o big bags con saldo: ajústelos en Lotes antes del cierre.', s.codigo;
  end if;
  v_saldo := round((r ->> 'saldo_kg')::numeric, 1);
  v_recibido := round((r ->> 'recibido_kg')::numeric, 1);
  v_lunes := public.lunes_de(v_hoy);
  v_texto := left(format('Cierre de lote %s %s: %s', s.codigo, to_char(v_hoy, 'DD/MM'), v_motivo), 300);

  insert into public.cierres_lote_silo (silo_id, desde, recibido_kg, recepciones, salida_kg, otros_kg, ajustes_kg,
                                        saldo_sistema_kg, diferencia_pct, motivo)
  values (s.id, (r ->> 'desde')::timestamptz, v_recibido, (r ->> 'recepciones')::integer,
          round((r ->> 'salida_kg')::numeric, 1), round((r ->> 'otros_kg')::numeric, 1), round((r ->> 'ajustes_kg')::numeric, 1),
          v_saldo, case when v_recibido > 0 then round(- v_saldo / v_recibido * 100, 2) end, v_motivo)
  returning id into v_cierre;

  -- El conteo de la semana queda como «ajuste aprobado» por el cierre (el silo se contó: está vacío).
  select * into c from public.conteos_silo where semana = v_lunes and silo_id = s.id for update;
  if c.id is null then
    insert into public.conteos_silo (semana, silo_id, kg_sistema, kg_contado, diferencia_pct, estado, nota,
                                     aprobado_por, aprobado_en, motivo)
    values (v_lunes, s.id, v_saldo, 0, case when v_saldo > 0 then -100 end, 'aprobado', 'Cierre de lote (silo vacío)',
            auth.uid(), now(), left('Cierre de lote: ' || v_motivo, 300))
    returning * into c;
  elsif c.estado <> 'aprobado' then
    v_antes := to_jsonb(c);
    update public.conteos_silo
       set kg_sistema = v_saldo, kg_contado = 0, diferencia_pct = case when v_saldo > 0 then -100 end, estado = 'aprobado',
           altura_m = null, solo_anotar = false,
           nota = left(format('Cierre de lote (silo vacío); antes se había medido %s kg', to_char(c.kg_contado, 'FM999G999G990')), 300),
           aprobado_por = auth.uid(), aprobado_en = now(), motivo = left('Cierre de lote: ' || v_motivo, 300), recontar_nota = null
     where id = c.id
    returning * into c;
  else
    c := null;  -- ya tenía un ajuste aprobado esta semana: el cierre va aparte.
  end if;

  for l in select id, saldo_kg from public.lotes_producidos where silo_id = s.id and saldo_kg > 0
            order by fecha_produccion, creado_en loop
    insert into public.movimientos_lote (lote_id, tipo, motivo_tipo, kg, motivo, conteo_silo_id, cierre_lote_id)
    values (l.id, 'ajuste', 'conteo', - l.saldo_kg, v_texto, c.id, v_cierre);
    v_lotes := v_lotes || jsonb_build_object('lote_id', l.id, 'kg', - l.saldo_kg);
  end loop;

  update public.cierres_lote_silo set lotes = v_lotes, conteo_silo_id = c.id, conteo_antes = v_antes where id = v_cierre;
  return jsonb_build_object('cierre_id', v_cierre, 'silo', s.codigo, 'diferencia_kg', - v_saldo,
                            'diferencia_pct', case when v_recibido > 0 then round(- v_saldo / v_recibido * 100, 2) end,
                            'lotes', jsonb_array_length(v_lotes));
end $$;

comment on function public.cierre_lote_silo_interno(uuid, text) is
  'Auditoría producción F2: cuerpo del cierre de lote de silo. Lo llaman registrar_cierre_lote_silo (producción o administrador) y cerrar_lote_al_envasar (quien acaba de envasar). No se ejecuta desde afuera.';
revoke execute on function public.cierre_lote_silo_interno(uuid, text) from public, anon, authenticated;

-- 2b · Cierre de lote desde Producción › Silos: mismo permiso que antes -------------------------------------------
create or replace function public.registrar_cierre_lote_silo(p_silo uuid, p_motivo text)
returns jsonb language plpgsql security definer
set search_path = public as $$
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('produccion')) then
    raise exception 'Solo producción o el administrador registran el cierre de lote.' using errcode = '42501';
  end if;
  return public.cierre_lote_silo_interno(p_silo, p_motivo);
end $$;
revoke execute on function public.registrar_cierre_lote_silo(uuid, text) from public, anon;
grant execute on function public.registrar_cierre_lote_silo(uuid, text) to authenticated;

-- 2c · «El silo quedó vacío» al envasar ---------------------------------------------------------------------------
create or replace function public.cerrar_lote_al_envasar(p_uid uuid)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  e public.envasados_silo;
  s public.silos;
  v_registro text;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador cierran el lote al envasar.' using errcode = '42501';
  end if;
  select * into e from public.envasados_silo where uid = p_uid;
  if e.id is null then raise exception 'El envasado no existe.'; end if;
  if e.anulado_en is not null then raise exception 'Ese envasado está anulado.'; end if;
  if e.registrado_por is distinct from auth.uid() then
    raise exception 'Solo quien registró el envasado marca que el silo quedó vacío.' using errcode = '42501';
  end if;
  if e.registrado_en < now() - interval '15 minutes' then
    raise exception 'Pasaron más de 15 minutos desde el envasado: cierre el lote en Producción › Silos.';
  end if;
  if exists (select 1 from public.envasados_silo where silo_id = e.silo_id and anulado_en is null and id <> e.id
              and registrado_en > e.registrado_en) then
    raise exception 'Hubo otro envasado de ese silo después de este: cierre el lote en Producción › Silos.';
  end if;
  select * into s from public.silos where id = e.silo_id;
  select l.registro_produccion into v_registro from public.lineas_planta l where l.id = s.linea_id;
  if v_registro is distinct from 'estimado' then
    raise exception 'El silo % no es de una línea con producción estimada.', s.codigo;
  end if;
  return public.cierre_lote_silo_interno(e.silo_id,
    format('Silo vacío al envasar %s %s (%s kg contados)', e.unidades,
           case when e.presentacion::text = 'big_bag_1200' then 'big bags' else 'sacos' end,
           replace(to_char(round(e.kg), 'FM999,999,990'), ',', '.')));
end $$;
comment on function public.cerrar_lote_al_envasar(uuid) is
  'Auditoría producción F2: quien acaba de envasar marca que el silo quedó vacío y su lote se cierra con lo contado (kg/h real al historial de factores).';
revoke execute on function public.cerrar_lote_al_envasar(uuid) from public, anon;
grant execute on function public.cerrar_lote_al_envasar(uuid) to authenticated;

-- 3 · Rendimiento de la línea, editable en Catálogos › Planta › Líneas --------------------------------------------
create or replace function public.guardar_rendimiento_linea(p_linea uuid, p_pct numeric)
returns void language plpgsql security definer
set search_path = public as $$
declare
  l public.lineas_planta;
begin
  if not public.puede_editar_planta() then
    raise exception 'Solo producción, gerencia o el administrador cambian el rendimiento de una línea.' using errcode = '42501';
  end if;
  select * into l from public.lineas_planta where id = p_linea for update;
  if l.id is null then raise exception 'La línea no existe.'; end if;
  if p_pct is not null and (p_pct < 1 or p_pct > 100) then raise exception 'El rendimiento va de 1 a 100 %%.'; end if;
  if p_pct is null and coalesce(l.rechazo_pct, 0) > 0 then
    raise exception 'La línea tiene % %% de rechazo: el rendimiento no puede quedar vacío.', l.rechazo_pct;
  end if;
  if coalesce(p_pct, 0) + coalesce(l.rechazo_pct, 0) > 100 then
    raise exception 'Rendimiento más rechazo (% %%) no pueden pasar 100 %%: baje antes el rechazo en Producción › Plan › Materia prima.', l.rechazo_pct;
  end if;
  update public.lineas_planta set rendimiento_plan_pct = round(p_pct, 2) where id = l.id;
end $$;
comment on function public.guardar_rendimiento_linea(uuid, numeric) is
  'Auditoría producción F2: rendimiento de la línea (%). Lo usa el plan y el aviso del cierre del día (envasado ÷ soya que salió).';
revoke execute on function public.guardar_rendimiento_linea(uuid, numeric) from public, anon;
grant execute on function public.guardar_rendimiento_linea(uuid, numeric) to authenticated;

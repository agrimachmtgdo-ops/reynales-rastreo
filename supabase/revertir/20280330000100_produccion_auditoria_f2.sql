-- Reversión de 20280330000100_produccion_auditoria_f2: registrar_cierre_lote_silo vuelve a tener su cuerpo completo
-- y se quitan el cierre de lote al envasar, el cierre interno y el guardado del rendimiento desde Catálogos.
-- Los cierres de lote ya registrados y los rendimientos guardados quedan como están.
drop function if exists public.cerrar_lote_al_envasar(uuid);
drop function if exists public.guardar_rendimiento_linea(uuid, numeric);

create or replace function public.registrar_cierre_lote_silo(p_silo uuid, p_motivo text)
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
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('produccion')) then
    raise exception 'Solo producción o el administrador registran el cierre de lote.' using errcode = '42501';
  end if;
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

revoke execute on function public.registrar_cierre_lote_silo(uuid, text) from public, anon;
grant execute on function public.registrar_cierre_lote_silo(uuid, text) to authenticated;

drop function if exists public.cierre_lote_silo_interno(uuid, text);

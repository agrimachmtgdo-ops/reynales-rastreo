-- Misiones · Entrega M3a: transbordo confiable (revisión de punta a punta del 7 de diciembre de 2026).
-- LOG-1  el camión del tramo 1 ya no se cierra con «Entregué en transbordo»: el chofer marca «Llegué al
--        transbordo» (o se registra sola al acercarse al punto) y el viaje se cierra con la recepción del
--        operador, o de despacho si la empresa no tiene cuenta. El chofer ve el conteo y marca Conforme o No conforme.
-- LOG-2  precinto al llegar: «Intacto», «No coincide», «Roto» o «Sin precinto», con foto, en el transbordo y en la
--        entrega al cliente. Si no está intacto, queda una incidencia.
-- LOG-7  tolerancia del transbordo: en sacos y big bags se compara el NÚMERO de unidades; en granel se exige
--        ticket de balanza con foto y la tolerancia es configurable (1 %). Se avisa con una incidencia, sin bloquear.
-- QA-11  un camión que sigue en fábrica ya no deja la misión en «Programado» si otro ya salió.
-- No cambia ni borra datos existentes. Reversión: supabase/revertir/20270619000100_misiones_m3a.sql
begin;

insert into public.configuracion (clave, valor) values ('transbordo_tolerancia_granel_pct', '1'::jsonb)
  on conflict (clave) do nothing;

alter table public.asignaciones add column if not exists llegada_transbordo timestamptz;
comment on column public.asignaciones.llegada_transbordo is
  'Llegada del camión al punto de transbordo (tramo que no es el último): la marca el chofer o el GPS (M3a, LOG-1).';

alter table public.recepciones_transbordo
  add column if not exists precinto_estado text check (precinto_estado in ('intacto', 'no_coincide', 'roto', 'sin_precinto')),
  add column if not exists precinto_leido text check (precinto_leido is null or length(precinto_leido) <= 60),
  add column if not exists precinto_foto text,
  add column if not exists ticket_balanza text check (ticket_balanza is null or length(ticket_balanza) <= 40),
  add column if not exists ticket_foto text,
  add column if not exists origen text not null default 'operador' check (origen in ('operador', 'despacho')),
  add column if not exists registrado_por uuid default auth.uid(),
  add column if not exists conforme_chofer boolean,
  add column if not exists conforme_nota text check (conforme_nota is null or length(conforme_nota) <= 300),
  add column if not exists conforme_en timestamptz;
comment on column public.recepciones_transbordo.conforme_chofer is
  'El chofer del camión que entregó revisó el conteo: true Conforme, false No conforme (con nota), null sin respuesta.';

alter table public.pruebas_entrega
  add column if not exists precinto_estado text check (precinto_estado in ('intacto', 'no_coincide', 'roto', 'sin_precinto')),
  add column if not exists precinto_leido text check (precinto_leido is null or length(precinto_leido) <= 60),
  add column if not exists precinto_foto text;

-- Precintos colocados en el camión (Almacén y conteo del transbordo).
create or replace function public.precintos_camion(p_asignacion uuid)
returns text[]
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(array_agg(distinct x order by x), '{}')
    from (select p.numero as x from public.precintos p where p.asignacion_id = p_asignacion and p.estado <> 'anulado'
          union all
          select nullif(btrim(a.precinto), '') from public.asignaciones a where a.id = p_asignacion) s
   where x is not null
$$;
revoke all on function public.precintos_camion(uuid) from public, anon, authenticated;

-- Tolerancia del transbordo en granel (configurable, 1 % por defecto).
create or replace function public.tolerancia_transbordo_pct()
returns numeric
language sql
stable
security definer
set search_path = public
as $$
  select coalesce((select (valor #>> '{}')::numeric from public.configuracion where clave = 'transbordo_tolerancia_granel_pct'), 1)
$$;
revoke all on function public.tolerancia_transbordo_pct() from public, anon;
grant execute on function public.tolerancia_transbordo_pct() to authenticated;

-- LOG-2: precinto que no llegó intacto → incidencia (transbordo y entrega al cliente).
create or replace function public.trg_precinto_llegada()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_esperados text[] := public.precintos_camion(new.asignacion_id);
begin
  if tg_op = 'UPDATE' and old.precinto_estado is not distinct from new.precinto_estado then return null; end if;
  if new.precinto_estado in ('no_coincide', 'roto')
     or (new.precinto_estado = 'sin_precinto' and cardinality(v_esperados) > 0) then
    insert into public.eventos (asignacion_id, tipo, origen, detalle)
    values (new.asignacion_id, 'incidencia', 'sistema',
            jsonb_build_object('motivo', case when tg_table_name = 'recepciones_transbordo' then 'precinto_transbordo' else 'precinto_entrega' end,
                               'estado', new.precinto_estado, 'leido', new.precinto_leido, 'esperados', to_jsonb(v_esperados)));
  end if;
  return null;
end $$;
drop trigger if exists recepciones_precinto on public.recepciones_transbordo;
create trigger recepciones_precinto after insert on public.recepciones_transbordo
  for each row execute function public.trg_precinto_llegada();
drop trigger if exists pruebas_precinto on public.pruebas_entrega;
create trigger pruebas_precinto after insert or update of precinto_estado on public.pruebas_entrega
  for each row execute function public.trg_precinto_llegada();

-- LOG-1 y LOG-7: recepción en el transbordo (núcleo común para el operador y para despacho).
create or replace function public.registrar_recepcion_transbordo(p_asignacion uuid, p_datos jsonb, p_operador uuid, p_origen text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  a public.asignaciones;
  d jsonb := coalesce(p_datos, '{}'::jsonb);
  v_pres text := nullif(d ->> 'presentacion', '');
  v_unid integer := nullif(d ->> 'unidades', '')::integer;
  v_kg numeric;
  v_nov text := coalesce(nullif(d ->> 'novedad', ''), 'sin_novedad');
  v_nota text := nullif(btrim(coalesce(d ->> 'nota', '')), '');
  v_fotos text[] := coalesce(array(select jsonb_array_elements_text(
                      case when jsonb_typeof(d -> 'fotos') = 'array' then d -> 'fotos' else '[]'::jsonb end)), '{}');
  v_prec text := nullif(d ->> 'precinto_estado', '');
  v_prec_leido text := nullif(btrim(coalesce(d ->> 'precinto_leido', '')), '');
  v_prec_foto text := nullif(d ->> 'precinto_foto', '');
  v_ticket text := nullif(btrim(coalesce(d ->> 'ticket_balanza', '')), '');
  v_ticket_foto text := nullif(d ->> 'ticket_foto', '');
  v_nombre text := coalesce((select nombre from public.operadores_transbordo where id = p_operador), 'despacho');
  esp jsonb;
  v_esp numeric;
  v_esp_unid integer;
  v_dif numeric;
  v_dif_unid integer;
  v_por_unidad boolean;
  v_tol numeric := public.tolerancia_transbordo_pct();
  v_fuera boolean := false;
begin
  select * into a from public.asignaciones where id = p_asignacion for update;
  if a.id is null then raise exception 'No existe ese camión.'; end if;
  if public.es_ultimo_tramo(a.id) then
    raise exception 'Este camión entrega al cliente, no en un transbordo.';
  end if;
  if exists (select 1 from public.recepciones_transbordo where asignacion_id = a.id) then
    raise exception 'La recepción de este camión ya está registrada. Pida a despacho cualquier corrección.';
  end if;
  if a.etapa in ('programado', 'cancelado') then
    raise exception 'Este camión todavía no inició el viaje (o fue cancelado). Consulte con despacho.';
  end if;
  if v_pres is not null and v_pres not in ('saco_50', 'saco_40', 'big_bag_1200', 'granel', 'mixta') then
    raise exception 'Presentación no válida.';
  end if;
  v_por_unidad := v_pres in ('saco_50', 'saco_40', 'big_bag_1200');
  if v_por_unidad and v_unid is null then
    raise exception 'Escriba cuántos sacos o big bags recibió.';
  end if;
  v_kg := public.kg_de_conteo(v_pres, v_unid, nullif(d ->> 'kg', '')::numeric);
  if v_kg is null or v_kg < 0 then raise exception 'Escriba los kilos que recibió.'; end if;
  if v_nov not in ('sin_novedad', 'faltante', 'dano', 'humedad', 'otra') then raise exception 'Novedad no válida.'; end if;
  if v_nov = 'otra' and length(coalesce(v_nota, '')) < 3 then raise exception 'Describa la novedad.'; end if;
  if cardinality(v_fotos) < 1 then raise exception 'Tome al menos una foto de la carga recibida.'; end if;
  if cardinality(v_fotos) > 4 then raise exception 'Hasta 4 fotos.'; end if;
  -- LOG-2: el precinto se revisa siempre al llegar; la foto es obligatoria salvo que no haya precinto.
  if v_prec is null or v_prec not in ('intacto', 'no_coincide', 'roto', 'sin_precinto') then
    raise exception 'Indique cómo llegó el precinto (intacto, no coincide, roto o sin precinto).';
  end if;
  if v_prec <> 'sin_precinto' and v_prec_foto is null then raise exception 'Tome la foto del precinto.'; end if;
  -- LOG-7: en granel, el peso se respalda con el ticket de balanza y su foto.
  if coalesce(v_pres, 'granel') = 'granel' and (v_ticket is null or length(v_ticket) < 2 or v_ticket_foto is null) then
    raise exception 'En granel, escriba el número del ticket de balanza y tome su foto.';
  end if;
  if not public.fotos_transbordo_validas(a.mision_id, array_remove(v_fotos || v_prec_foto || v_ticket_foto, null)) then
    raise exception 'Fotos no válidas para esta carga.';
  end if;

  esp := public.carga_esperada(a.id);
  v_esp := (esp ->> 'kg')::numeric;
  v_esp_unid := (esp ->> 'unidades')::integer;
  v_dif := case when coalesce(v_esp, 0) > 0 then (v_kg - v_esp) / v_esp * 100 end;
  -- En sacos se compara el número de unidades (cualquier diferencia se avisa); en granel, los kg con la tolerancia.
  if v_por_unidad and v_esp_unid is not null and esp ->> 'presentacion' = v_pres then
    v_dif_unid := v_unid - v_esp_unid;
    v_fuera := v_dif_unid <> 0;
  else
    v_fuera := v_dif is not null and abs(v_dif) > v_tol;
  end if;

  insert into public.recepciones_transbordo (asignacion_id, presentacion, unidades, kg_recibidos, kg_esperados, novedad, nota, fotos,
                                             operador_id, precinto_estado, precinto_leido, precinto_foto, ticket_balanza, ticket_foto,
                                             origen, registrado_por)
  values (a.id, v_pres, v_unid, v_kg, v_esp, v_nov, v_nota, v_fotos,
          p_operador, v_prec, v_prec_leido, v_prec_foto, v_ticket, v_ticket_foto, p_origen, auth.uid());

  -- Aviso, sin bloquear: despacho ve la diferencia en el historial.
  if v_fuera then
    insert into public.eventos (asignacion_id, tipo, origen, detalle)
    values (a.id, 'incidencia', 'sistema',
            jsonb_build_object('motivo', 'diferencia_transbordo', 'operador', v_nombre, 'kg_esperados', v_esp,
                               'kg_recibidos', v_kg, 'diferencia_kg', v_kg - v_esp, 'novedad', v_nov, 'nota', v_nota)
            || case when v_dif_unid is not null then jsonb_build_object('unidades_esperadas', v_esp_unid, 'unidades_recibidas', v_unid,
                                                                        'diferencia_unidades', v_dif_unid) else '{}'::jsonb end);
  end if;

  if a.etapa <> 'entregado' then
    perform public.aplicar_etapa(a.id, 'entregado', 'sistema', now(),
      jsonb_build_object('motivo', 'recibido_en_transbordo', 'operador', v_nombre, 'kg_recibidos', v_kg,
                         'novedad', v_nov, 'nota', v_nota, 'origen_recepcion', p_origen));
  end if;
  perform public.revisar_diferencia_tramo(a.mision_id, (coalesce(a.tramo, 1) + 1)::smallint, a.id);
  return jsonb_build_object('kg_esperados', v_esp, 'kg_recibidos', v_kg, 'diferencia_pct', round(v_dif, 2),
                            'unidades_esperadas', v_esp_unid, 'diferencia_unidades', v_dif_unid, 'fuera_tolerancia', v_fuera);
end $$;
revoke all on function public.registrar_recepcion_transbordo(uuid, jsonb, uuid, text) from public, anon, authenticated;

create or replace function public.operador_registrar_recepcion(p_asignacion uuid, p_datos jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  o public.operadores_transbordo := public.exigir_operador();
  a public.asignaciones;
begin
  select * into a from public.asignaciones where id = p_asignacion;
  if a.id is null or public.operador_tramo_de(a.mision_id) is distinct from (coalesce(a.tramo, 1) + 1)::smallint then
    raise exception 'Este camión no entrega la carga a su empresa.' using errcode = '42501';
  end if;
  return public.registrar_recepcion_transbordo(p_asignacion, p_datos, o.id, 'operador');
end $$;

-- LOG-1: si la empresa del transbordo no tiene cuenta, despacho registra la recepción desde la misión.
create or replace function public.registrar_recepcion_despacho(p_asignacion uuid, p_datos jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.puede_editar() then
    raise exception 'Solo el administrador o logística registran la recepción.' using errcode = '42501';
  end if;
  return public.registrar_recepcion_transbordo(p_asignacion, p_datos, null, 'despacho');
end $$;
revoke all on function public.registrar_recepcion_despacho(uuid, jsonb) from public, anon;
grant execute on function public.registrar_recepcion_despacho(uuid, jsonb) to authenticated;

-- LOG-7: la diferencia entre lo recibido y lo cargado en el transbordo usa la tolerancia del transbordo.
CREATE OR REPLACE FUNCTION public.revisar_diferencia_tramo(p_mision uuid, p_tramo smallint, p_asignacion uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_cargado numeric;
  v_recibido numeric;
  v_faltan int;
begin
  select count(*) filter (where c.id is null), sum(c.kg) into v_faltan, v_cargado
    from public.asignaciones a left join public.conteos_transbordo c on c.asignacion_id = a.id
   where a.mision_id = p_mision and a.tramo = p_tramo and a.etapa <> 'cancelado';
  if v_faltan > 0 or v_cargado is null then return; end if;
  select count(*) filter (where r.id is null), sum(r.kg_recibidos) into v_faltan, v_recibido
    from public.asignaciones a left join public.recepciones_transbordo r on r.asignacion_id = a.id
   where a.mision_id = p_mision and coalesce(a.tramo, 1) = p_tramo - 1 and a.etapa <> 'cancelado';
  if v_faltan > 0 or coalesce(v_recibido, 0) <= 0 then return; end if;
  if abs(v_cargado - v_recibido) / v_recibido * 100 > public.tolerancia_transbordo_pct()
     and not exists (select 1 from public.eventos e join public.asignaciones a on a.id = e.asignacion_id
                      where a.mision_id = p_mision and e.detalle ->> 'motivo' = 'diferencia_carga_transbordo'
                        and (e.detalle ->> 'kg_cargados')::numeric = v_cargado
                        and (e.detalle ->> 'kg_recibidos')::numeric = v_recibido) then
    insert into public.eventos (asignacion_id, tipo, origen, detalle)
    values (p_asignacion, 'incidencia', 'sistema',
            jsonb_build_object('motivo', 'diferencia_carga_transbordo', 'tramo', p_tramo,
                               'kg_recibidos', v_recibido, 'kg_cargados', v_cargado,
                               'diferencia_kg', v_cargado - v_recibido));
  end if;
end $function$;

-- LOG-1: «Llegué al transbordo» (el viaje sigue abierto hasta la recepción).
create or replace function public.chofer_llegue_transbordo(p_asignacion uuid, p_hora_dispositivo timestamptz default null)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  inv public.invitaciones_chofer := public.invitacion_de_sesion(p_asignacion);
  a public.asignaciones;
  v_hora timestamptz := least(coalesce(p_hora_dispositivo, now()), now());
begin
  if inv.id is null then raise exception 'Sin acceso a este viaje' using errcode = '42501'; end if;
  select * into a from public.asignaciones where id = p_asignacion for update;
  if public.es_ultimo_tramo(a.id) then raise exception 'Este viaje termina en el destino, no en un transbordo.'; end if;
  if a.etapa not in ('cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera') then
    raise exception 'Primero inicie el viaje.';
  end if;
  if a.llegada_transbordo is not null then
    return jsonb_build_object('llegada_transbordo', a.llegada_transbordo, 'repetida', true);
  end if;
  v_hora := greatest(v_hora, coalesce(public.inicio_viaje(a.id), v_hora));
  update public.asignaciones set llegada_transbordo = v_hora where id = a.id;
  insert into public.eventos (asignacion_id, tipo, origen, ocurrido_en, hora_dispositivo, detalle, registrado_por)
  values (a.id, 'nota', 'chofer', v_hora, p_hora_dispositivo, jsonb_build_object('motivo', 'llegada_transbordo'), auth.uid());
  return jsonb_build_object('llegada_transbordo', v_hora, 'repetida', false);
end $$;
revoke all on function public.chofer_llegue_transbordo(uuid, timestamptz) from public, anon;
grant execute on function public.chofer_llegue_transbordo(uuid, timestamptz) to authenticated;

-- LOG-1: el chofer revisa lo que contó el operador (hasta 7 días después).
create or replace function public.recepcion_para_chofer(p_asignacion uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  r public.recepciones_transbordo;
begin
  if not (public.telefono_del_viaje(p_asignacion) or (public.invitacion_de_sesion(p_asignacion)).id is not null) then
    raise exception 'Sin acceso a este viaje' using errcode = '42501';
  end if;
  select * into r from public.recepciones_transbordo where asignacion_id = p_asignacion;
  if r.id is null then return null; end if;
  return jsonb_build_object(
    'presentacion', r.presentacion, 'unidades', r.unidades, 'kg_recibidos', r.kg_recibidos, 'kg_esperados', r.kg_esperados,
    'unidades_esperadas', (public.carga_esperada(p_asignacion) ->> 'unidades')::int,
    'novedad', r.novedad, 'nota', r.nota, 'precinto_estado', r.precinto_estado,
    'registrada_en', r.registrada_en, 'recibio', coalesce((select nombre from public.operadores_transbordo where id = r.operador_id), 'Despacho'),
    'conforme', r.conforme_chofer, 'puede_responder', r.conforme_chofer is null and r.registrada_en > now() - interval '7 days');
end $$;
revoke all on function public.recepcion_para_chofer(uuid) from public, anon;
grant execute on function public.recepcion_para_chofer(uuid) to authenticated;

create or replace function public.chofer_conformidad_recepcion(p_asignacion uuid, p_conforme boolean, p_nota text default null)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  r public.recepciones_transbordo;
  v_nota text := nullif(btrim(coalesce(p_nota, '')), '');
begin
  if not (public.telefono_del_viaje(p_asignacion) or (public.invitacion_de_sesion(p_asignacion)).id is not null) then
    raise exception 'Sin acceso a este viaje' using errcode = '42501';
  end if;
  if p_conforme is null then raise exception 'Indique si está conforme.'; end if;
  select * into r from public.recepciones_transbordo where asignacion_id = p_asignacion for update;
  if r.id is null then raise exception 'La recepción de este camión todavía no está registrada.'; end if;
  if r.conforme_chofer is not null then
    return jsonb_build_object('conforme', r.conforme_chofer, 'repetida', true);
  end if;
  if r.registrada_en < now() - interval '7 days' then raise exception 'Pasó el plazo para responder. Avise a despacho.'; end if;
  if not p_conforme and length(coalesce(v_nota, '')) < 5 then raise exception 'Explique por qué no está conforme.'; end if;
  if length(v_nota) > 300 then raise exception 'La nota tiene hasta 300 caracteres.'; end if;
  update public.recepciones_transbordo set conforme_chofer = p_conforme, conforme_nota = v_nota, conforme_en = now() where id = r.id;
  insert into public.eventos (asignacion_id, tipo, origen, detalle, registrado_por)
  values (p_asignacion, (case when p_conforme then 'nota' else 'incidencia' end)::public.tipo_evento, 'chofer',
          jsonb_build_object('motivo', case when p_conforme then 'recepcion_conforme' else 'recepcion_no_conforme' end, 'nota', v_nota),
          auth.uid());
  return jsonb_build_object('conforme', p_conforme, 'repetida', false);
end $$;
revoke all on function public.chofer_conformidad_recepcion(uuid, boolean, text) from public, anon;
grant execute on function public.chofer_conformidad_recepcion(uuid, boolean, text) to authenticated;

-- LOG-1: «Entregado» del chofer solo en el último tramo.
CREATE OR REPLACE FUNCTION public.marcar_etapa_chofer(p_asignacion uuid, p_etapa etapa_envio, p_hora_dispositivo timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  inv public.invitaciones_chofer;
  actual public.etapa_envio;
begin
  inv := public.invitacion_de_sesion(p_asignacion);
  if inv.id is null then
    -- «Entregado» repetido: el código ya se revocó al cerrar, pero es el mismo teléfono y la misma etapa.
    select etapa into actual from public.asignaciones where id = p_asignacion;
    if actual = p_etapa and public.telefono_del_viaje(p_asignacion) then
      return jsonb_build_object('etapa', p_etapa, 'repetida', true);
    end if;
    raise exception 'Sin acceso a este viaje' using errcode = '42501';
  end if;
  if not public.consentimiento_viaje(inv.conductor_id, p_asignacion) then
    raise exception 'Debe aceptar la política de rastreo primero';
  end if;

  select etapa into actual from public.asignaciones where id = p_asignacion;
  if actual = p_etapa then
    return jsonb_build_object('etapa', p_etapa, 'repetida', true);
  end if;

  -- M3a (LOG-1): en el transbordo el viaje se cierra con la recepción (operador o despacho), no con el chofer.
  if p_etapa = 'entregado' and not public.es_ultimo_tramo(p_asignacion) then
    raise exception 'En el transbordo su viaje se cierra cuando el operador recibe la carga. Marque «Llegué al transbordo».';
  end if;

  if not (
       (p_etapa = 'cargado'     and actual = 'programado')
    or (p_etapa = 'en_frontera' and actual in ('cargado', 'en_ruta'))
    or (p_etapa = 'entregado'   and actual in ('cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera'))
  ) then
    raise exception 'No se puede pasar de "%" a "%"', actual, p_etapa;
  end if;

  perform public.aplicar_etapa(p_asignacion, p_etapa, 'chofer', now(),
    case when p_hora_dispositivo is not null
         then jsonb_build_object('hora_dispositivo', p_hora_dispositivo) else '{}'::jsonb end);
  return jsonb_build_object('etapa', p_etapa);
end $function$;

-- LOG-1: llegada automática al transbordo.
CREATE OR REPLACE FUNCTION public.trg_llegada_destino()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare
  a record;
begin
  if new.simulada then return null; end if;
  select x.id, x.etapa, x.llegada_destino, u.punto
    into a
    from public.asignaciones x
    join public.misiones m on m.id = x.mision_id
    join public.ubicaciones u on u.id = m.destino_id
   where x.id = new.asignacion_id;
  if a.id is null or a.etapa in ('programado', 'cancelado') then return null; end if;
  if not public.es_ultimo_tramo(a.id) then
    -- M3a (LOG-1): llegada automática al punto de transbordo (si despacho eligió el punto en el catálogo).
    if exists (select 1 from public.asignaciones x
                 join public.tramos t on t.mision_id = x.mision_id and t.numero = coalesce(x.tramo, 1) + 1
                 join public.ubicaciones u on u.id = t.ubicacion_id and u.punto is not null
                where x.id = a.id and x.llegada_transbordo is null
                  and extensions.st_dwithin(new.punto, u.punto, public.radio_llegada_destino_m()))
       and new.capturado_en >= coalesce(public.inicio_viaje(a.id), '-infinity') then
      update public.asignaciones set llegada_transbordo = new.capturado_en where id = a.id;
      insert into public.eventos (asignacion_id, tipo, origen, ocurrido_en, detalle)
      values (a.id, 'nota', 'sistema', least(new.capturado_en, now()),
              jsonb_build_object('motivo', 'llegada_transbordo', 'automatica', true));
    end if;
    return null;
  end if;
  if a.llegada_destino is not null and a.llegada_destino <= new.capturado_en then return null; end if;
  if not extensions.st_dwithin(new.punto, a.punto, public.radio_llegada_destino_m()) then return null; end if;
  -- Una ubicación de antes de iniciar el viaje (llegada tarde por falta de señal) no cuenta.
  if new.capturado_en < coalesce(public.inicio_viaje(a.id), '-infinity') then return null; end if;
  update public.asignaciones set llegada_destino = new.capturado_en where id = a.id;
  if a.llegada_destino is null then
    insert into public.eventos (asignacion_id, tipo, origen, ocurrido_en, detalle)
    values (a.id, 'nota', 'sistema', least(new.capturado_en, now()),
            jsonb_build_object('motivo', 'llegada_destino', 'automatica', true));
  end if;
  return null;
end $function$;

CREATE OR REPLACE FUNCTION public.resumen_viaje(p_asignacion uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select jsonb_build_object(
    'asignacion_id', a.id,
    'mision_codigo', m.codigo,
    'etapa', a.etapa,
    'tramo', a.tramo,
    'transbordo', sig.id is not null,
    'origen', case when a.tramo > 1 then coalesce(ti.lugar_inicio, 'Punto de transbordo') else o.nombre end,
    'destino', case when sig.id is not null
                    then 'Transbordo: ' || coalesce(sig.lugar_inicio, 'lugar indicado por despacho')
                    else d.nombre || coalesce(' (' || d.ciudad || ')', '') end,
    'destino_pais', case when sig.id is not null then 'BO' else d.pais end,
    'placa', v.placa,
    'conductor', c.nombre,
    'telefono_coordinador', m.telefono_coordinador,
    'requiere_consentimiento', not public.consentimiento_viaje(a.conductor_id, a.id),
    'politica', (select jsonb_build_object('version', p.version, 'texto', p.texto, 'resumen', to_jsonb(p.resumen))
                   from public.politica_vigente() p),
    -- A3: a dónde lleva «Cómo llegar» y dónde avisa «Está llegando» (2 km).
    'llegar', case
      when sig.id is null then jsonb_build_object(
        'lat', extensions.st_y(d.punto::extensions.geometry), 'lon', extensions.st_x(d.punto::extensions.geometry),
        'texto', d.nombre || coalesce(', ' || d.ciudad, ''))
      when ut.id is not null then jsonb_build_object(
        'lat', extensions.st_y(ut.punto::extensions.geometry), 'lon', extensions.st_x(ut.punto::extensions.geometry),
        'texto', ut.nombre || coalesce(', ' || ut.ciudad, ''))
      when sig.lugar_inicio is not null then jsonb_build_object('lat', null, 'lon', null, 'texto', sig.lugar_inicio || ', Bolivia')
    end,
    'llegada_m', 2000,
    -- M3a: el chofer del tramo 1 ya marcó (o el GPS registró) la llegada al transbordo.
    'llegada_transbordo', a.llegada_transbordo
  )
  from public.asignaciones a
  join public.misiones m on m.id = a.mision_id
  join public.ubicaciones o on o.id = m.origen_id
  join public.ubicaciones d on d.id = m.destino_id
  join public.vehiculos v on v.id = a.vehiculo_id
  join public.conductores c on c.id = a.conductor_id
  left join public.tramos ti on ti.mision_id = m.id and ti.numero = a.tramo
  left join public.tramos sig on sig.mision_id = m.id and sig.numero = a.tramo + 1
  left join public.ubicaciones ut on ut.id = sig.ubicacion_id and ut.punto is not null
  where a.id = p_asignacion
$function$;

-- LOG-2: la app muestra al chofer los precintos que debe revisar.
CREATE OR REPLACE FUNCTION public.carga_para_entrega(p_asignacion uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare inv public.invitaciones_chofer := public.invitacion_de_sesion(p_asignacion);
begin
  if inv.id is null then raise exception 'Sin acceso a este viaje' using errcode = '42501'; end if;
  return public.carga_esperada(p_asignacion)
         || jsonb_build_object('mision_id', (select mision_id from public.asignaciones where id = p_asignacion),
                               'ultimo_tramo', public.es_ultimo_tramo(p_asignacion),
                               'precintos', to_jsonb(public.precintos_camion(p_asignacion)),
                               'tolerancia_pct', coalesce((select (valor #>> '{}')::numeric from public.configuracion
                                                            where clave = 'entrega_tolerancia_pct'), 0.5));
end $function$;

CREATE OR REPLACE FUNCTION public.datos_entrega(p_asignacion uuid, p_datos jsonb, p_con_fotos boolean)
 RETURNS pruebas_entrega
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  a public.asignaciones;
  esp jsonb := public.carga_esperada(p_asignacion);
  r public.pruebas_entrega;
  v_kg_unidad numeric;
  v_tol numeric := coalesce((select (valor #>> '{}')::numeric from public.configuracion where clave = 'entrega_tolerancia_pct'), 0.5);
  v_completo boolean;
  f text;
begin
  select * into a from public.asignaciones where id = p_asignacion;
  if coalesce(jsonb_typeof(p_datos), '') <> 'object' then raise exception 'Complete los datos de la entrega.'; end if;
  r.asignacion_id := p_asignacion;
  r.recibido_por := btrim(coalesce(p_datos ->> 'recibido_por', ''));
  if length(r.recibido_por) < 2 then raise exception 'Escriba quién recibió la carga.'; end if;
  if length(r.recibido_por) > 120 then raise exception 'El nombre de quien recibe tiene hasta 120 caracteres.'; end if;

  r.presentacion := esp ->> 'presentacion';
  r.kg_despachados := (esp ->> 'kg')::numeric;
  v_kg_unidad := public.kg_por_unidad(r.presentacion);
  v_completo := coalesce((p_datos ->> 'completo')::boolean, false);
  if v_completo and r.kg_despachados is null then
    raise exception 'No hay peso de salida para este camión: escriba la cantidad recibida.';
  end if;
  if v_completo then
    r.unidades_recibidas := (esp ->> 'unidades')::int;
    r.kg_recibidos := r.kg_despachados;
  elsif v_kg_unidad is not null and coalesce(jsonb_typeof(p_datos -> 'unidades'), '') = 'number' then
    r.unidades_recibidas := (p_datos ->> 'unidades')::numeric;
    if r.unidades_recibidas::numeric <> (p_datos ->> 'unidades')::numeric or r.unidades_recibidas < 0 or r.unidades_recibidas > 5000 then
      raise exception 'Escriba cuántas unidades recibieron (número entero).';
    end if;
    r.kg_recibidos := r.unidades_recibidas * v_kg_unidad;
  elsif coalesce(jsonb_typeof(p_datos -> 'kg'), '') = 'number' then
    r.kg_recibidos := round((p_datos ->> 'kg')::numeric, 1);
    if r.kg_recibidos < 0 or r.kg_recibidos > 60000 then raise exception 'Los kg recibidos deben estar entre 0 y 60.000.'; end if;
  else
    raise exception 'Escriba la cantidad recibida.';
  end if;

  r.novedad := coalesce(nullif(p_datos ->> 'novedad', ''), 'sin_novedad');
  if r.novedad not in ('sin_novedad', 'faltante', 'dano', 'humedad', 'otra') then raise exception 'Novedad no válida.'; end if;
  r.nota := nullif(btrim(coalesce(p_datos ->> 'nota', '')), '');
  if length(r.nota) > 300 then raise exception 'La nota tiene hasta 300 caracteres.'; end if;
  if r.novedad = 'otra' and length(coalesce(r.nota, '')) < 3 then raise exception 'Describa la novedad.'; end if;
  if r.novedad = 'sin_novedad' and r.kg_despachados is not null
     and r.kg_recibidos < r.kg_despachados * (1 - v_tol / 100) then
    raise exception 'Recibieron menos de lo despachado: marque la novedad «Faltante».';
  end if;

  -- M3a (LOG-2): precinto al entregar. Obligatorio para el chofer (con foto, salvo «sin precinto»).
  r.precinto_estado := nullif(p_datos ->> 'precinto_estado', '');
  r.precinto_leido := nullif(btrim(coalesce(p_datos ->> 'precinto_leido', '')), '');
  r.precinto_foto := nullif(p_datos ->> 'precinto_foto', '');
  if r.precinto_estado is not null and r.precinto_estado not in ('intacto', 'no_coincide', 'roto', 'sin_precinto') then
    raise exception 'Estado del precinto no válido.';
  end if;
  if length(r.precinto_leido) > 60 then raise exception 'El número del precinto tiene hasta 60 caracteres.'; end if;
  -- Una versión anterior de la app (sin la pregunta del precinto) puede tener una entrega guardada sin señal: se acepta.
  if p_con_fotos and p_datos ? 'precinto_estado' then
    if r.precinto_estado is null then
      raise exception 'Indique cómo llegó el precinto (intacto, no coincide, roto o sin precinto).';
    end if;
    if r.precinto_estado <> 'sin_precinto' and r.precinto_foto is null then raise exception 'Tome la foto del precinto.'; end if;
  elsif not p_con_fotos and r.precinto_foto is not null then
    raise exception 'Desde el panel, la foto del precinto se sube en Documentos.';
  end if;

  r.foto_guia := nullif(p_datos ->> 'foto_guia', '');
  r.sin_guia := coalesce((p_datos ->> 'sin_guia')::boolean, false);
  r.fotos_novedad := coalesce((select array_agg(x) from jsonb_array_elements_text(
                       case when jsonb_typeof(p_datos -> 'fotos_novedad') = 'array' then p_datos -> 'fotos_novedad' else '[]' end) x), '{}');
  if cardinality(r.fotos_novedad) > 2 then raise exception 'Hasta 2 fotos de la novedad.'; end if;
  if p_con_fotos then
    if r.foto_guia is null and not r.sin_guia then
      raise exception 'Tome la foto de la guía firmada, o indique que no le dieron guía.';
    end if;
    if r.foto_guia is not null and r.sin_guia then r.sin_guia := false; end if;
  elsif r.foto_guia is not null or cardinality(r.fotos_novedad) > 0 then
    raise exception 'Desde el panel, la guía firmada se sube en Documentos.';
  end if;
  foreach f in array array_remove(r.fotos_novedad || r.foto_guia || r.precinto_foto, null) loop
    if f not like a.mision_id::text || '/entrega-%' or f ~ '\.\.' then raise exception 'Fotos no válidas para este camión.'; end if;
  end loop;
  return r;
end $function$;

CREATE OR REPLACE FUNCTION public.registrar_entrega_chofer(p_asignacion uuid, p_datos jsonb, p_hora_dispositivo timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  inv public.invitaciones_chofer;
  actual public.etapa_envio;
  r public.pruebas_entrega;
  v_id uuid;
  v_retraso integer;
begin
  -- Reintento (se perdió la respuesta): la prueba ya está registrada por este teléfono.
  select id into v_id from public.pruebas_entrega
   where asignacion_id = p_asignacion and registrado_por = auth.uid() and auth.uid() is not null;
  if v_id is not null then return jsonb_build_object('id', v_id, 'etapa', 'entregado', 'repetida', true); end if;

  inv := public.invitacion_de_sesion(p_asignacion);
  if inv.id is null then raise exception 'Sin acceso a este viaje' using errcode = '42501'; end if;
  if not public.consentimiento_viaje(inv.conductor_id, p_asignacion) then raise exception 'Debe aceptar la política de rastreo primero'; end if;
  if not public.es_ultimo_tramo(p_asignacion) then
    raise exception 'Este camión entrega en el transbordo: la recepción la confirma el operador.';
  end if;
  select etapa into actual from public.asignaciones where id = p_asignacion for update;
  if actual not in ('cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera') then
    raise exception 'No se puede pasar de "%" a "entregado"', actual;
  end if;
  if exists (select 1 from public.pruebas_entrega where asignacion_id = p_asignacion) then
    raise exception 'La entrega de este camión ya está registrada.';
  end if;

  r := public.datos_entrega(p_asignacion, p_datos, true);
  insert into public.pruebas_entrega (asignacion_id, recibido_por, presentacion, unidades_recibidas, kg_recibidos, kg_despachados,
                                      novedad, nota, foto_guia, sin_guia, fotos_novedad, hora_dispositivo, origen, registrado_por,
                                      precinto_estado, precinto_leido, precinto_foto)
  values (p_asignacion, r.recibido_por, r.presentacion, r.unidades_recibidas, r.kg_recibidos, r.kg_despachados,
          r.novedad, r.nota, r.foto_guia, r.sin_guia, r.fotos_novedad, p_hora_dispositivo, 'chofer', auth.uid(),
          r.precinto_estado, r.precinto_leido, r.precinto_foto)
  returning id into v_id;

  -- M2 (APP-5): entrega guardada sin señal. La app envía hace cuántos segundos la confirmó el chofer
  -- (no depende de que el reloj del teléfono esté en hora); se acepta hasta 3 días.
  v_retraso := case when jsonb_typeof(p_datos -> 'retraso_s') = 'number'
                    then least(greatest((p_datos ->> 'retraso_s')::numeric, 0), 3 * 86400)::integer else 0 end;
  perform public.aplicar_etapa(p_asignacion, 'entregado', 'chofer', now() - make_interval(secs => v_retraso),
    case when p_hora_dispositivo is not null then jsonb_build_object('hora_dispositivo', p_hora_dispositivo) else '{}'::jsonb end
    || jsonb_build_object('prueba_entrega', true)
    || case when v_retraso > 120 then jsonb_build_object('enviada_tarde', true, 'retraso_min', round(v_retraso / 60.0)) else '{}'::jsonb end);
  return jsonb_build_object('id', v_id, 'etapa', 'entregado');
end $function$;

-- LOG-2: despacho anota cómo llegó el precinto (sin foto: la foto la toma el chofer).
CREATE OR REPLACE FUNCTION public.registrar_entrega_despacho(p_asignacion uuid, p_datos jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  a public.asignaciones;
  previa public.pruebas_entrega;
  r public.pruebas_entrega;
  v_id uuid;
begin
  if not public.puede_editar() then
    raise exception 'Solo el administrador o logística registran la entrega.' using errcode = '42501';
  end if;
  select * into a from public.asignaciones where id = p_asignacion for update;
  if a.id is null then raise exception 'No existe ese camión.'; end if;
  if a.etapa <> 'entregado' then raise exception 'Primero marque el camión como entregado.'; end if;
  if not public.es_ultimo_tramo(p_asignacion) then
    raise exception 'Este camión entrega en el transbordo: la recepción la confirma el operador.';
  end if;
  select * into previa from public.pruebas_entrega where asignacion_id = p_asignacion;
  if previa.origen = 'chofer' then raise exception 'El chofer ya registró la prueba de entrega de este camión.'; end if;

  r := public.datos_entrega(p_asignacion, p_datos, false);
  if previa.id is null then
    insert into public.pruebas_entrega (asignacion_id, recibido_por, presentacion, unidades_recibidas, kg_recibidos, kg_despachados,
                                        novedad, nota, origen, registrado_por, precinto_estado, precinto_leido)
    values (p_asignacion, r.recibido_por, r.presentacion, r.unidades_recibidas, r.kg_recibidos, r.kg_despachados,
            r.novedad, r.nota, 'logistica', auth.uid(), r.precinto_estado, r.precinto_leido)
    returning id into v_id;
  else
    update public.pruebas_entrega
       set recibido_por = r.recibido_por, presentacion = r.presentacion, unidades_recibidas = r.unidades_recibidas,
           kg_recibidos = r.kg_recibidos, kg_despachados = r.kg_despachados, novedad = r.novedad, nota = r.nota,
           precinto_estado = r.precinto_estado, precinto_leido = r.precinto_leido, registrado_por = auth.uid()
     where id = previa.id
    returning id into v_id;
  end if;
  return v_id;
end $function$;

CREATE OR REPLACE FUNCTION public.foto_entrega_subida(p_asignacion uuid, p_ruta text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'storage'
AS $function$
declare
  pe public.pruebas_entrega;
  a public.asignaciones;
  v_personal uuid := (select id from public.usuarios where id = auth.uid());
begin
  select * into pe from public.pruebas_entrega where asignacion_id = p_asignacion for update;
  if pe.id is null then raise exception 'Este camión no tiene prueba de entrega.'; end if;
  if not ((pe.registrado_por = auth.uid() and auth.uid() is not null) or public.puede_editar()) then
    raise exception 'Sin acceso a este viaje' using errcode = '42501';
  end if;
  if p_ruta is distinct from pe.foto_guia and p_ruta is distinct from pe.precinto_foto and not (p_ruta = any (pe.fotos_novedad)) then
    raise exception 'Esa foto no es de esta entrega.';
  end if;
  if not exists (select 1 from storage.objects where bucket_id = 'documentos' and name = p_ruta) then
    raise exception 'El archivo no se subió. Intente de nuevo.';
  end if;
  if p_ruta = any (pe.fotos_subidas) then return; end if;
  update public.pruebas_entrega set fotos_subidas = fotos_subidas || p_ruta where id = pe.id;
  if p_ruta = pe.foto_guia and not exists (select 1 from public.documentos where ruta_archivo = p_ruta) then
    select * into a from public.asignaciones where id = p_asignacion;
    insert into public.documentos (mision_id, asignacion_id, tipo, etiqueta, ruta_archivo, nombre_original, subido_por, tipo_mime)
    values (a.mision_id, a.id, 'otro', 'guia_firmada', p_ruta, 'Guía firmada (foto del chofer)', v_personal, 'image/jpeg');
  end if;
end $function$;

CREATE OR REPLACE FUNCTION public.recalcular_etapa_mision(p_mision uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  ultimo smallint := public.ultimo_tramo(p_mision);
  activo smallint;
  movimiento public.etapa_envio;
  hay_programados boolean;
  entregados int;
  total int;
  nueva public.etapa_envio;
begin
  select coalesce(max(tramo) filter (where etapa not in ('programado', 'cancelado')), 1)
    into activo from public.asignaciones where mision_id = p_mision;

  select min(etapa) filter (where etapa not in ('programado', 'entregado', 'cancelado')),
         coalesce(bool_or(etapa = 'programado'), false),
         count(*) filter (where etapa = 'entregado'),
         count(*)
    into movimiento, hay_programados, entregados, total
    from public.asignaciones where mision_id = p_mision and tramo = activo;

  if activo = 1 then
    -- M3a (QA-11): si un camión ya salió, la misión sigue al que está en camino aunque otro siga en fábrica.
    nueva := case
      when movimiento is not null then movimiento
      when hay_programados and entregados > 0 then 'en_ruta'
      when hay_programados then 'programado'
      when entregados > 0 and activo < ultimo then 'en_ruta'   -- en transbordo
      when entregados > 0 then 'entregado'
      when total > 0 then 'cancelado'
      else 'programado'
    end;
  else
    -- Tramos 2 y 3: la carga ya viene en camino, la misión nunca vuelve atrás de «En ruta».
    nueva := case
      when movimiento is not null then greatest(movimiento, 'en_ruta'::public.etapa_envio)
      when hay_programados then 'en_ruta'
      when entregados > 0 and activo = ultimo then 'entregado'
      else 'en_ruta'
    end;
  end if;

  update public.misiones set etapa = nueva where id = p_mision and etapa is distinct from nueva;
end $function$;

revoke all on function public.trg_precinto_llegada() from public, anon, authenticated;
notify pgrst, 'reload schema';
commit;

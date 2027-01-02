-- AN-08.1 · Consistencia y trazabilidad de Calidad de planta (Yacuiba).
-- No cambia ningún registro: todo lo que muestra se deriva de las tablas de siempre. No reclasifica lotes, no completa históricos y no toca permisos.
-- La exigencia nueva antes de despachar queda detrás del control «revision_despacho», que se instala APAGADO: lo enciende Gerencia.
-- Reversión: supabase/revertir/20280904000100_analisis_an081.sql. Prueba: supabase/tests/704_analisis_an081.sql.
begin;
set local lock_timeout = '15s';

insert into public.controles_produccion (clave, nombre, descripcion, fase, hallazgos, activo) values ('revision_despacho', 'Revisión de Calidad antes de despachar',
  'Encendido, un lote sin dictamen vigente, con producción posterior al dictamen o con evidencia insuficiente no se reserva, prepara, carga, cierra ni sale hasta que Calidad lo revise. Apagado: se avisa y no se impide. La liberación original no se cambia en ningún caso.', 3, 'AN-08.1', false);

-- La revisión de una liberación es una decisión más en el registro de dictámenes: no cambia el estado del lote.
alter table public.ana_dictamenes drop constraint ana_dictamenes_decision_check;
alter table public.ana_dictamenes add constraint ana_dictamenes_decision_check check (decision in ('liberado', 'restringido', 'contramuestra', 'reproceso', 'rechazado', 'retenido', 'evaluacion', 'revisado'));

-- ═════ Revisión de la liberación ═════
-- Un análisis anterior al registro de cobertura no dice qué producción cubre. Si es lo último que pasó en el lote, Calidad puede revisarlo y declararlo;
-- si después entró producción, hace falta una muestra nueva.
create function public.ana__cobertura_sin_declarar(p_lote uuid) returns boolean language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select coalesce(bool_and(a.id is not null and not a.parcial and a.version_lote is null
           and not exists (select 1 from public.movimientos_lote m where m.lote_id = p_lote and m.tipo in ('produccion', 'correccion') and m.kg > 0 and m.creado_en > a.creado_en)), false)
    from (select 'laboratorio' as tipo where public.calidad__exige_externo(p_lote) union all select 'planta' where public.calidad__exige_planta(p_lote)) t
    left join lateral (select x.* from public.analisis_lote x where x.lote_id = p_lote and x.tipo = t.tipo and not exists (select 1 from public.analisis_lote c where c.corrige_id = x.id) order by x.creado_en desc limit 1) a on true
   where not coalesce(a.cubre_lote and a.version_lote = public.calidad__version_lote(p_lote), false)
$$;

-- Lo que hoy le falta a un lote liberado y ninguna decisión autorizada resolvió para la producción vigente. Vacío: la liberación se sostiene.
-- «resuelve»: revision = lo decide Calidad por escrito; evidencia = hace falta el análisis, la muestra o el cierre que falta, no una confirmación.
create function public.ana__revision(p_lote uuid) returns table (motivo text, resuelve text, lote_id uuid, lote text) language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare l public.lotes_producidos; o public.lotes_producidos; q record; v_ok text[]; v_coa boolean; v_cob boolean;
begin
  select * into l from public.lotes_producidos where id = p_lote;
  if l.id is null or l.clase <> 'terminado' or l.estado <> 'liberado' then return; end if;
  -- Los sacos heredan la calidad de su lote de silo: también heredan su revisión pendiente.
  for o in select x.* from public.lotes_producidos x where x.id = p_lote or (l.presentacion <> 'granel' and x.estado = 'liberado' and x.clase = 'terminado' and x.id = any (public.origenes_silo_ids(p_lote))) order by (x.id = p_lote) desc, x.codigo loop
    v_ok := coalesce((select array(select jsonb_array_elements_text(d.evidencia -> 'pendientes')) from public.ana_dictamenes d where d.lote_id = o.id and d.fraccion_id is null and d.decision in ('liberado', 'revisado')
                        and d.version_lote = public.calidad__version_lote(o.id) order by d.creado_en desc limit 1), '{}');
    -- Liberado por otra pantalla con su fundamento escrito: la versión del respaldo dice qué producción cubrió esa decisión.
    v_coa := exists (select 1 from public.coa_versiones c where c.lote_id = o.id and c.sustituida_en is null and c.respaldo ->> 'produccion' = public.calidad__version_lote(o.id));
    v_cob := public.ana__cobertura_sin_declarar(o.id);
    for q in select * from public.calidad__requisitos(o.id) r where not r.cumple loop
      resuelve := case when q.exige_motivo or (q.requisito = 'La muestra cubre la producción vigente del lote' and v_cob) then 'revision' else 'evidencia' end;
      if resuelve = 'revision' and (q.requisito = any (v_ok) or (q.exige_motivo and v_coa)) then continue; end if;
      motivo := case when q.requisito = 'La muestra cubre la producción vigente del lote' then case when v_cob then 'El análisis es anterior al registro de cobertura y no dice qué producción cubre' else 'Ninguna muestra cubre la producción vigente del lote' end else q.requisito end;
      lote_id := o.id; lote := o.codigo; return next;
    end loop;
  end loop;
end $$;
create function public.ana__revision_texto(p_lote uuid) returns text language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select string_agg(case when r.lote_id <> p_lote then 'lote de silo ' || r.lote || ': ' else '' end || r.motivo, '; ') from public.ana__revision(p_lote) r
$$;

-- La decisión que liberó el lote, con su fecha y responsable. Histórica: anterior al módulo y sin una decisión posterior sobre la producción vigente.
create function public.ana__liberacion(p_lote uuid) returns jsonb language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select jsonb_build_object('en', c.creado_en, 'usuario', c.registrado_por, 'motivo', c.motivo, 'automatico', c.automatico,
      'historica', c.creado_en < (select instalado_en from public.ana_instalacion) and not exists (select 1 from public.ana_dictamenes d where d.lote_id = p_lote and d.fraccion_id is null and d.decision in ('liberado', 'revisado') and d.version_lote = public.calidad__version_lote(p_lote)),
      'revisada', (select jsonb_build_object('en', d.creado_en, 'usuario', d.registrado_por, 'motivo', d.motivo) from public.ana_dictamenes d where d.lote_id = p_lote and d.decision = 'revisado' and d.version_lote = public.calidad__version_lote(p_lote) order by d.creado_en desc limit 1))
    from public.cambios_estado_lote c where c.lote_id = p_lote and c.estado_nuevo = 'liberado' and coalesce(c.tipo, 'estado') = 'estado' order by c.creado_en desc limit 1
$$;

create function public.ana_revisar_liberacion(p_lote uuid, p_datos jsonb) returns uuid language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare l public.lotes_producidos; v_uid uuid := nullif(p_datos ->> 'uid', '')::uuid; v_motivo text := nullif(btrim(p_datos ->> 'motivo'), ''); v_id uuid; v_falta text;
begin
  perform public.ana__exigir_registro();
  if v_uid is null then raise exception 'Vuelva a abrir el formulario: falta su identificador.'; end if;
  select * into l from public.lotes_producidos where id = p_lote for update;
  if l.id is null or l.clase <> 'terminado' then raise exception 'Elija un lote de producto terminado.'; end if;
  select id into v_id from public.ana_dictamenes where uid = v_uid; if v_id is not null then return v_id; end if;
  if not public.autoriza_calidad() then raise exception 'La liberación la revisa una persona autorizada para Calidad.' using errcode = '42501'; end if;
  perform public.calidad__exigir_ajeno(p_lote, 'dictaminar');
  if l.estado <> 'liberado' then raise exception 'El lote no está liberado: corresponde un dictamen, no una revisión.'; end if;
  if v_motivo is null or length(v_motivo) < 10 then raise exception 'Escriba el fundamento de la revisión (al menos 10 letras).'; end if;
  if p_datos ->> 'version_lote' is distinct from public.calidad__version_lote(p_lote) or p_datos ->> 'evidencia' is distinct from public.ana__huella(p_lote)
    then raise exception 'Cambió la evidencia del lote después de abrir esta pantalla. Revíselo otra vez.'; end if;
  select string_agg(distinct r.lote, ', ') into v_falta from public.ana__revision(p_lote) r where r.lote_id <> p_lote;
  if v_falta is not null then raise exception 'La revisión pendiente es del lote de silo %: revíselo allí y estos sacos quedan al día.', v_falta; end if;
  select string_agg(r.motivo, '; ') into v_falta from public.ana__revision(p_lote) r where r.resuelve = 'evidencia';
  if v_falta is not null then raise exception 'Una revisión no reemplaza la evidencia. Falta: %.', v_falta; end if;
  if not exists (select 1 from public.ana__revision(p_lote)) then raise exception 'La liberación de este lote no tiene nada por revisar.'; end if;
  insert into public.ana_dictamenes (uid, lote_id, decision, motivo, version_lote, kg, saldo_kg, evidencia) values (v_uid, p_lote, 'revisado', left(v_motivo, 280), public.calidad__version_lote(p_lote), l.kg_producidos, l.saldo_kg, public.ana__evidencia(p_lote)) returning id into v_id;
  -- Los sacos que esperaban esta revisión siguen su regla de siempre.
  perform public.sincronizar_sacos_silo(x.id) from public.lotes_producidos x where x.clase = 'terminado' and x.presentacion <> 'granel' and x.estado = 'en_analisis' and p_lote = any (public.origenes_silo_ids(x.id));
  return v_id;
end $$;

-- ═════ Una sola regla antes de despachar ═════
-- General del lote (dictamen vigente y revisión) y, aparte, lo que pide el pedido, que solo afecta a ese pedido.
create function public.ana__despacho_general(p_asignacion uuid, p_nota uuid, p_lote uuid) returns text language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select case when not public.control_activo('revision_despacho') or l.clase <> 'terminado' then null
              when l.estado = 'liberado' then 'revisión requerida de Calidad: ' || public.ana__revision_texto(l.id)
              when public.calidad__excepcion(p_asignacion, p_nota, l.id) is null then 'sin dictamen de liberación vigente (' || case l.estado when 'en_produccion' then 'en producción' when 'en_analisis' then 'en análisis' when 'en_reproceso' then 'en reproceso' else l.estado end || ')' end
    from public.lotes_producidos l where l.id = p_lote
$$;
create function public.ana__despacho_falta(p_asignacion uuid, p_pedido uuid, p_nota uuid, p_lote uuid) returns text language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select nullif(concat_ws('; ', public.ana__despacho_general(p_asignacion, p_nota, p_lote), public.ana__pedido_falta(p_asignacion, p_pedido, p_nota, p_lote)), '')
$$;
-- Lotes ya cargados que no pueden salir por esta regla, para que Portería lo vea antes de intentarlo.
create function public.ana__salida_objeta(p_asignacion uuid, p_nota uuid) returns table (lote_id uuid, lote text, falta text) language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select l.id, l.codigo, f.falta from public.lotes_producidos l
    join (select x.lote_producido_id as id from public.cargas_lote x join public.asignaciones a on a.id = x.asignacion_id where x.asignacion_id = p_asignacion and coalesce(a.tramo, 1) = 1 union select v.lote_id from public.vl_cargas v where v.nota_id = p_nota and not v.devuelta) c on c.id = l.id
    cross join lateral (select public.ana__despacho_general(p_asignacion, p_nota, l.id) as falta) f where f.falta is not null
$$;
create function public.ana__salida_pendientes(p_asignacion uuid) returns text[] language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select coalesce(array_agg('Calidad: lote ' || o.lote || ', ' || o.falta order by o.lote), '{}') from public.ana__salida_objeta(p_asignacion, null) o
$$;
create function public.ana__antes_de_salir(p_asignaciones uuid[], p_notas uuid[]) returns table (asignacion_id uuid, nota_id uuid, lote text, causa text, falta text, admite_excepcion boolean, excepcion jsonb, impide boolean) language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select v.asig, v.nota, o.lote, 'revisión requerida', o.falta, false, null::jsonb, true
    from (select a.id as asig, null::uuid as nota from public.asignaciones a where a.id = any (p_asignaciones[1:200]) and a.salida_porteria is null and a.etapa in ('programado', 'cargado') and coalesce(a.tramo, 1) = 1
          union all select null, n.id from public.vl_notas n where n.id = any (p_notas[1:200]) and n.estado = 'cargada') v
    cross join lateral public.ana__salida_objeta(v.asig, v.nota) o join public.lotes_producidos l on l.id = o.lote_id where l.estado = 'liberado'
$$;

create or replace function public.ana__trg_pedido_apto() returns trigger language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare j jsonb := to_jsonb(new); v_a uuid; v_n uuid; v_p uuid; v_lotes uuid[]; v_libres text; v_falta text; v_doc text;
begin
  case tg_table_name
    when 'exi_reservas' then v_p := (j ->> 'pedido_id')::uuid; v_n := (j ->> 'nota_id')::uuid; v_lotes := array[(j ->> 'lote_id')::uuid];
    when 'alm_apartados' then select x.asignacion_id, x.nota_id into v_a, v_n from public.alm_preparaciones x where x.id = (j ->> 'preparacion_id')::uuid; v_lotes := array[(j ->> 'lote_id')::uuid];
    when 'movimientos_lote' then v_a := (j ->> 'asignacion_id')::uuid; v_n := (j ->> 'nota_venta_id')::uuid; v_lotes := array[(j ->> 'lote_id')::uuid];
    when 'cargas_lote' then v_a := (j ->> 'asignacion_id')::uuid; v_lotes := array_remove(array[(j ->> 'lote_producido_id')::uuid], null);
      if v_lotes = '{}' and exists (select 1 from public.ana__condiciones_de(v_a, null, null, (j ->> 'producto_id')::uuid)) then v_libres := j ->> 'lote'; end if;
    when 'asignaciones' then v_a := new.id; select array_agg(distinct x.lote_producido_id) filter (where x.lote_producido_id is not null),
        string_agg(distinct x.lote, ', ') filter (where x.lote_producido_id is null and exists (select 1 from public.ana__condiciones_de(v_a, null, null, x.producto_id))) into v_lotes, v_libres from public.cargas_lote x where x.asignacion_id = new.id;
    when 'vl_notas' then v_n := new.id; select array_agg(distinct x.lote_id) into v_lotes from public.vl_cargas x where x.nota_id = new.id and not x.devuelta;
      -- Una salida que ya ocurrió se registra como irregular: no se autoriza ni se esconde.
      if exists (select 1 from public.salidas_irregulares where nota_id = new.id) then return new; end if;
  end case;
  if v_a is not null and exists (select 1 from public.asignaciones x where x.id = v_a and x.tramo > 1) then return new; end if;
  -- Primero lo general del lote: rige para cualquier pedido.
  select string_agg('el lote ' || l.codigo || ': ' || q.f, '; ' order by l.codigo) into v_falta from unnest(v_lotes) i join public.lotes_producidos l on l.id = i cross join lateral (select public.ana__despacho_general(v_a, v_n, i) as f) q where q.f is not null;
  if v_falta is not null then raise exception 'No se puede despachar %. Calidad lo resuelve en Producto terminado; mientras tanto elija otro lote.', v_falta; end if;
  select string_agg('el lote ' || l.codigo || ': ' || q.f, '; ' order by l.codigo) into v_falta from unnest(v_lotes) i join public.lotes_producidos l on l.id = i cross join lateral (select public.ana__pedido_falta(v_a, v_p, v_n, i) as f) q where q.f is not null;
  v_falta := concat_ws('; ', v_falta, 'el lote ' || v_libres || ' no está en inventario y no se puede comprobar');
  if v_falta = '' then return new; end if;
  select coalesce((select 'el pedido ' || codigo from public.pedidos where id = coalesce(v_p, public.exi__pedido_de_asignacion(v_a))), (select 'la nota ' || codigo from public.vl_notas where id = v_n), 'este viaje') into v_doc;
  raise exception 'No apto para %: %. Elija otro lote o pida a Calidad el respaldo; el lote sigue disponible para otros pedidos.', v_doc, v_falta;
end $$;

-- ═════ Decisión de ingreso ═════
-- Una sola lectura para Recepción (AN-01) y el expediente (AN-05), por el identificador de la recepción y de su lote. Dice qué se decidió, quién y dónde quedó.
-- Que el lote tenga consumo o saldo no cuenta como aceptación. Si dos decisiones se contradicen, lo dice y muestra ambas.
create function public.ana__ingreso(p_recepcion uuid) returns jsonb language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare r public.recepciones_planta; l public.lotes_producidos; a public.ana_recepciones; c public.cambios_estado_lote; k public.calidad_recepciones; v_mp boolean; v_texto text; v_fuente text; v_en timestamptz; v_por uuid; v_motivo text; v_revisar text; v_ev jsonb := '[]';
begin
  select * into r from public.recepciones_planta where id = p_recepcion; if r.id is null then return null; end if;
  select * into l from public.lotes_producidos where id = r.lote_id;
  select * into a from public.ana_recepciones where recepcion_id = r.id order by creado_en desc limit 1;
  select * into k from public.calidad_recepciones where recepcion_id = r.id order by creado_en desc limit 1;
  -- La última decisión de una persona sobre el lote recibido. Un cambio automático no es una decisión.
  select * into c from public.cambios_estado_lote x where x.lote_id = l.id and coalesce(x.tipo, 'estado') = 'estado' and not x.automatico and x.estado_nuevo in ('liberado', 'retenido', 'rechazado') order by x.creado_en desc limit 1;
  v_mp := r.tipo in ('materia_prima', 'soya');
  if r.decision is not null then v_ev := v_ev || jsonb_build_object('fuente', case when k.id is not null then 'Calidad · recepción' else 'Báscula' end, 'texto', case r.decision when 'aceptada' then 'Aceptado' when 'condicion' then 'Aceptado con condición' else 'Rechazado' end, 'en', coalesce(k.creado_en, r.decision_en, r.creado_en), 'usuario', coalesce(k.registrado_por, r.decision_autoriza, r.salida_por, r.registrado_por), 'motivo', r.decision_motivo); end if;
  if a.id is not null then v_ev := v_ev || jsonb_build_object('fuente', 'Calidad · AN-01', 'texto', case a.decision when 'aceptado' then 'Aceptado' when 'condicion' then 'Aceptado con condición' when 'retenido' then 'Retenido' else 'Rechazado' end, 'en', a.creado_en, 'usuario', a.registrado_por, 'motivo', a.motivo); end if;
  if c.id is not null then v_ev := v_ev || jsonb_build_object('fuente', 'Calidad · estado del lote', 'texto', case c.estado_nuevo when 'liberado' then 'Aceptado' when 'retenido' then 'Retenido' else 'Rechazado' end, 'en', c.creado_en, 'usuario', c.registrado_por, 'motivo', c.motivo); end if;
  if v_mp then
    v_texto := case r.decision when 'aceptada' then 'Aceptado' when 'condicion' then 'Aceptado con condición' when 'rechazada' then 'Rechazado' end;
    if v_texto is null then v_texto := case when a.decision = 'retenido' then 'Retenido' when r.estado = 'en_planta' and r.evalua_calidad then 'Por evaluar' when r.estado = 'en_planta' then 'En Báscula' else 'Sin decisión registrada' end;
    elsif r.decision <> 'rechazada' and a.decision in ('retenido', 'rechazado') and a.creado_en > coalesce(k.creado_en, r.decision_en, r.creado_en) then v_revisar := 'Figura aceptada y una revisión posterior de Calidad dice lo contrario.';
    elsif r.decision <> 'rechazada' and l.estado in ('retenido', 'rechazado') then v_revisar := 'La recepción figura aceptada y su lote está ' || l.estado || '.';
    elsif r.decision = 'rechazada' and l.estado = 'liberado' then v_revisar := 'La recepción figura rechazada y su lote está liberado.'; end if;
  else
    v_texto := case when l.id is null then 'Sin lote' when l.estado = 'retenido' then case when a.decision = 'rechazado' then 'Rechazado' else 'Retenido' end when l.estado = 'rechazado' then 'Rechazado' when l.estado in ('en_analisis', 'en_produccion') then 'Cuarentena'
                    when a.decision = 'condicion' then 'Aceptado con condición' when a.decision = 'aceptado' or c.estado_nuevo = 'liberado' then 'Aceptado' else 'Sin decisión registrada' end;
    if l.estado = 'liberado' and a.decision in ('retenido', 'rechazado') and not (c.estado_nuevo = 'liberado' and c.creado_en > a.creado_en) then v_revisar := 'El lote está liberado y la última revisión de Calidad dice lo contrario.'; end if;
  end if;
  -- La fuente es la evidencia más reciente que dice lo mismo que el resultado.
  select e ->> 'fuente', (e ->> 'en')::timestamptz, (e ->> 'usuario')::uuid, e ->> 'motivo' into v_fuente, v_en, v_por, v_motivo from jsonb_array_elements(v_ev) e where e ->> 'texto' = v_texto order by (v_mp and e ->> 'fuente' = 'Calidad · estado del lote'), e ->> 'en' desc limit 1;
  return jsonb_build_object('recepcion_id', r.id, 'texto', case when v_revisar is not null then 'Revisar origen' else v_texto end, 'registrado', v_texto, 'fuente', v_fuente, 'en', v_en, 'usuario', v_por, 'motivo', v_motivo, 'revisar', v_revisar, 'evidencias', v_ev);
end $$;
create function public.ana_ingresos(p_recepciones uuid[]) returns jsonb language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
begin
  if not public.es_personal() then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  return coalesce((select jsonb_object_agg(i, public.ana__ingreso(i)) from unnest(p_recepciones[1:500]) i), '{}');
end $$;

-- ═════ Origen ═════
-- De dónde viene cada lote que entró. Lo que se produjo en la planta no tiene proveedor ni dictamen de ingreso: tiene turno generador y su control.
create function public.ana__origen(p_lote uuid) returns jsonb language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', o.id, 'codigo', o.codigo, 'clase', o.clase, 'estado', o.estado, 'producto', p.nombre, 'kg', e.kg, 'recepcion_id', r.id, 'fecha', coalesce(r.fecha, case when r.id is null then o.fecha_produccion end), 'guia', r.guia, 'placa', r.placa, 'ticket', coalesce(r.ticket_salida, r.ticket_entrada),
           'recepciones', r.n, 'proveedor', v.nombre, 'decision', r.decision, 'ingreso', case when r.id is not null then public.ana__ingreso(r.id) end,
           'tipo', case when r.id is not null then 'externo' when o.id = any (public.origenes_silo_ids(p_lote)) then 'silo' when o.clase = 'subproducto' then 'subproducto' when o.clase = 'terminado' then 'reproceso' when o.origen = 'inventario_inicial' then 'inventario' else 'sin_vinculo' end,
           'generador', case when r.id is null and o.clase = 'subproducto' then jsonb_build_object('vinculo', t.id is not null, 'linea', t.linea, 'fecha', t.fecha, 'turno', t.turno, 'generado_kg', o.kg_producidos, 'saldo_kg', o.saldo_kg,
               'reutilizado_kg', (select coalesce(-sum(m.kg), 0) from public.movimientos_lote m where m.lote_id = o.id and m.tipo in ('consumo', 'anulacion_consumo')),
               'lotes', (select coalesce(jsonb_agg(jsonb_build_object('id', z.id, 'codigo', z.codigo) order by z.codigo), '[]') from public.lotes_producidos z where z.clase = 'terminado' and (z.turno_id = t.id or z.id in (select y.lote_id from public.eventos_turno y where y.turno_id = t.id and y.tipo in ('llenado', 'envasado') and y.anulado_en is null))),
               'control', (select jsonb_build_object('decision', d.decision, 'nota', d.nota, 'en', d.en, 'usuario', d.por) from public.his_ext_dictamenes d where d.lote_id = o.id order by d.en desc limit 1)) end)
           order by o.clase desc, o.codigo), '[]')
    from public.lotes_entrada_lote(p_lote) e join public.lotes_producidos o on o.id = e.lote_id join public.productos p on p.id = o.producto_id
    left join lateral (select x.*, count(*) over () as n from public.recepciones_planta x where x.lote_id = o.id and x.anulada_en is null order by x.fecha limit 1) r on true left join public.proveedores v on v.id = r.proveedor_id
    left join lateral (select t.id, t.fecha, li.nombre as linea, pl.nombre as turno from public.turnos_planta t join public.lineas_planta li on li.id = t.linea_id left join public.turnos_plantilla pl on pl.id = t.turno_id where t.id = o.turno_id) t on true
$$;

-- Producción del lote por jornada. El consumo de una jornada es de todos los lotes que salieron de ella: se muestra una sola vez y no se reparte ni se suma dos veces.
-- La diferencia es lo que los registros no explican: no se clasifica como merma.
create function public.ana__jornadas(p_lote uuid) returns jsonb language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  with j as materialized (
    select q.clave, q.cierre, q.turno, case when q.cierre is null then array[q.turno] else array(select (y ->> 'turno_id')::uuid from public.cierres_dia_planta d cross join lateral jsonb_array_elements(d.turnos) y where d.id = q.cierre) end as turnos
      from (select distinct coalesce('c' || c.id, 't' || x.turno_id) as clave, c.id as cierre, case when c.id is null then x.turno_id end as turno from public.calidad__turnos_lote(p_lote) x
              left join lateral (select d.id from public.cierres_dia_planta d where d.anulado_en is null and exists (select 1 from jsonb_array_elements(d.turnos) y where y ->> 'turno_id' = x.turno_id::text) limit 1) c on true) q
  ), ids as materialized (
    select j.clave, e.id from j join public.eventos_turno e on e.turno_id = any (j.turnos) union select j.clave, e.id from j join public.eventos_turno e on e.cierre_dia_id = j.cierre
  ), ev as materialized (
    select ids.clave, e.*, d.consumo_fuente from ids join j on j.clave = ids.clave join public.eventos_turno e on e.id = ids.id and e.anulado_en is null left join public.cierres_dia_planta d on d.id = j.cierre
  ), con as (
    select ev.clave, coalesce(p.nombre, string_agg(distinct pl.nombre, ', '), 'Sin producto') as producto, ev.kg, ev.ocurrido_en, ev.registrado_en, ev.registrado_por, k.fundamento,
           case when k.metodo in ('pesado') then 'pesado' when k.metodo in ('sacos', 'big_bags') then 'contado' when k.metodo = 'sin_respaldo' then 'sin_respaldo' when k.metodo = 'estimado' or ev.estimada or ev.asiento_estimado then 'estimado' when ev.cierre_dia_id is not null and ev.consumo_fuente in ('tolva', 'bascula') then 'pesado' when ev.cierre_dia_id is not null and ev.consumo_fuente = 'nivel_silo' then 'estimado' else 'declarado' end as metodo,
           case when k.id is not null then 'Determinación del consumo' when ev.cierre_dia_id is not null then 'Cierre del día' || case ev.consumo_fuente when 'tolva' then ', tolva' when 'bascula' then ', báscula' when 'nivel_silo' then ', nivel del silo' when 'otro' then ', otra fuente' else ', repartido' end when ev.asiento_estimado then 'Asiento por producción estimada' when i.evento_id is not null then 'Incorporación en el turno' else 'Registro del turno' end as fuente,
           coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'codigo', l.codigo, 'kg', -m.kg) order by l.codigo) filter (where l.id is not null), '[]') as lotes
      from ev left join lateral (select * from public.consumo_determinaciones d where d.evento_id = ev.id order by d.registrado_en desc limit 1) k on true left join public.incorporaciones_ingrediente i on i.evento_id = ev.id
      left join public.movimientos_lote m on m.evento_turno_id = ev.id and m.tipo = 'consumo' left join public.lotes_producidos l on l.id = m.lote_id left join public.productos pl on pl.id = l.producto_id left join public.productos p on p.id = ev.producto_id
     where ev.tipo = 'consumo' group by ev.clave, ev.id, p.nombre, ev.kg, ev.ocurrido_en, ev.registrado_en, ev.registrado_por, k.id, k.fundamento, k.metodo, ev.estimada, ev.asiento_estimado, ev.cierre_dia_id, ev.consumo_fuente, i.evento_id
  ), pro as (
    select ev.clave, l.id, l.codigo, p.nombre as producto, sum(ev.kg) as kg, bool_or(ev.estimada or ev.asiento_estimado) as estimado, max(ev.ocurrido_en) as en from ev join public.lotes_producidos l on l.id = ev.lote_id join public.productos p on p.id = l.producto_id where ev.tipo in ('llenado', 'envasado') group by 1, 2, 3, 4
  ), sub as (
    select ev.clave, coalesce(mo.nombre, 'Sin motivo') as motivo, coalesce(ev.destino, mo.destino) as destino, mo.clasificacion, l.id, l.codigo, sum(ev.kg) as kg from ev left join public.motivos_planta mo on mo.id = ev.motivo_id left join public.lotes_producidos l on l.id = ev.lote_id where ev.tipo = 'merma' group by 1, 2, 3, 4, 5, 6
  )
  select coalesce(jsonb_agg(jsonb_build_object('jornada', j.cierre is not null, 'estado', c.estado,
      'turnos', (select coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'nombre', pl.nombre, 'linea', li.nombre, 'fecha', t.fecha, 'estado', t.estado) order by t.fecha, pl.nombre), '[]') from public.turnos_planta t join public.lineas_planta li on li.id = t.linea_id left join public.turnos_plantilla pl on pl.id = t.turno_id
                   where t.id = any (j.turnos)),
      'consumo_kg', (select coalesce(sum(x.kg), 0) from con x where x.clave = j.clave), 'producto_kg', (select coalesce(sum(x.kg), 0) from pro x where x.clave = j.clave), 'subproducto_kg', (select coalesce(sum(x.kg), 0) from sub x where x.clave = j.clave),
      'consumos', (select coalesce(jsonb_agg(to_jsonb(x) - 'clave' order by x.kg desc), '[]') from con x where x.clave = j.clave), 'productos', (select coalesce(jsonb_agg(to_jsonb(x) - 'clave' order by x.codigo), '[]') from pro x where x.clave = j.clave),
      'subproductos', (select coalesce(jsonb_agg(to_jsonb(x) - 'clave' order by x.kg desc), '[]') from sub x where x.clave = j.clave),
      'no_explicada_kg', c.merma_no_explicada_kg,
      -- La fórmula que regía en el turno, no la de hoy. Sin fórmula registrada no se compara.
      'formulas', case when j.turno is not null and exists (select 1 from public.turno_formulas f where f.turno_id = j.turno) then public.turno_periodos_formula(j.turno) else '[]' end)), '[]')
    from j left join public.cierres_dia_planta c on c.id = j.cierre
$$;

-- Envasados del mismo silo cuyos horarios se cruzan. Es una coincidencia para que Producción la aclare: no prueba un duplicado y no anula nada.
-- Las partidas simultáneas de silos distintos son normales y no se listan. «mismos_datos»: además coinciden presentación, unidades y hora.
create function public.ana__envasados_cruce(p_lote uuid) returns jsonb language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  with mio as (
    select e.*, coalesce(e.iniciado_en, e.envasado_en) as desde from public.envasados_silo e where e.anulado_en is null and exists (select 1 from jsonb_array_elements(coalesce(e.detalle -> 'partes', '[]')) p where p_lote::text in (p ->> 'lote_id', p ->> 'origen_id'))
  ), otro as (
    select e.id, e.silo_id, coalesce(e.iniciado_en, e.envasado_en) as desde, e.envasado_en as hasta, e.registrado_en, e.unidades, e.presentacion, e.jefe_id as responsable, 'registrado' as tipo, e.detalle from public.envasados_silo e where e.anulado_en is null
    union all select a.id, a.silo_id, a.iniciado_en, coalesce(a.terminado_en, a.iniciado_en), a.creado_en, a.unidades, a.presentacion, a.creado_por, case when a.terminado_en is null then 'abierto' else 'terminado_sin_registrar' end, null from public.envasados_abiertos a where a.envasado_id is null and a.descartado_en is null)
  select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'otro_id', o.id, 'silo', s.codigo, 'desde', m.desde, 'hasta', m.envasado_en, 'registrado_en', m.registrado_en, 'unidades', m.unidades, 'responsable', (select q.nombre from public.jefes_turno q where q.id = m.jefe_id),
      'otro_desde', o.desde, 'otro_hasta', o.hasta, 'otro_registrado_en', o.registrado_en, 'otro_unidades', o.unidades, 'otro_tipo', o.tipo, 'mismo_responsable', o.responsable is not null and o.responsable in (m.jefe_id, m.registrado_por),
      'solo_registro', not (o.desde < m.envasado_en and o.hasta > m.desde) and o.hasta <> m.envasado_en, 'mismos_datos', o.tipo = 'registrado' and o.unidades = m.unidades and o.presentacion = m.presentacion and o.hasta = m.envasado_en,
      'lotes', (select coalesce(jsonb_agg(distinct l.codigo), '[]') from (select p ->> 'lote_id' as i from jsonb_array_elements(coalesce(m.detalle -> 'partes', '[]')) p union select p ->> 'lote_id' from jsonb_array_elements(coalesce(o.detalle -> 'partes', '[]')) p) y join public.lotes_producidos l on l.id::text = y.i)) order by o.desde), '[]')
    from mio m join otro o on o.silo_id = m.silo_id and o.id <> m.id and ((o.desde < m.envasado_en and o.hasta > m.desde) or (o.tipo = 'registrado' and o.hasta = m.envasado_en) or (o.tipo <> 'registrado' and m.registrado_en between o.desde and o.hasta)) join public.silos s on s.id = m.silo_id
$$;

-- ═════ Despachos ═════
create function public.ana__estado_en(p_lote uuid, p_en timestamptz) returns text language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select coalesce((select c.estado_nuevo from public.cambios_estado_lote c where c.lote_id = p_lote and c.creado_en <= p_en and coalesce(c.tipo, 'estado') = 'estado' order by c.creado_en desc limit 1), 'en_analisis')
$$;
-- Evidencia única de la salida de un camión o de una venta local. La escriben Portería, la venta local y la regularización; AN-05 lee esa misma marca y no guarda otra.
-- Pendiente: «puerta» y «nota» son las que Portería tiene por marcar. «anterior»: el viaje terminó antes de que Portería empezara a marcar salidas, igual que en Salidas por regularizar.
create function public.ana__evidencia_salida(p_asignacion uuid, p_nota uuid) returns table (confirmada_en timestamptz, fuente text, registrada_en timestamptz, registrada_por uuid, numero bigint, expediente text, pendiente text) language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select coalesce(i.salida_efectiva, p.salida_en, q.marca), case when q.marca is null then null when i.id is not null then 'Regularización N.º ' || i.numero else 'Portería' end, coalesce(i.registrada_en, q.marca), coalesce(i.registrada_por, q.por), i.numero, i.estado,
         case when q.marca is not null or i.id is not null then null when q.nota is not null then case when q.cargada then 'nota' end when not q.viaje then null when q.anterior then 'anterior' else 'puerta' end
    from (select a.id as asig, null::uuid as nota, a.salida_porteria as marca, a.salida_porteria_por as por, false as cargada, a.etapa in ('en_ruta', 'en_frontera', 'cruzo_frontera', 'entregado') as viaje,
                 a.etapa = 'entregado' and not coalesce(greatest(coalesce(public.porteria__viaje_desde(a.id), a.fin_carga, a.creado_en), (select max(e.ocurrido_en) from public.eventos e where e.asignacion_id = a.id and e.etapa_nueva = 'entregado')) >= (select min(z.salida_porteria) from public.asignaciones z), false) as anterior
            from public.asignaciones a where a.id = p_asignacion
          union all select null, n.id, n.salida_en, n.salida_por, n.estado = 'cargada', false, false from public.vl_notas n where n.id = p_nota) q
    left join public.salidas_irregulares i on i.asignacion_id = q.asig or i.nota_id = q.nota
    left join lateral (select max(x.salida_en) as salida_en from public.alm_preparaciones x where q.marca is not null and x.estado = 'cerrada' and (x.asignacion_id = q.asig or x.nota_id = q.nota)) p on true
$$;
-- Cada hecho con su hora y su registro: descuento en Kardex, cierre de carga, puerta, viaje y entrega. Ninguno se deduce de otro. Solo el movimiento descuenta existencias.
create function public.ana__despachos(p_lote uuid) returns jsonb language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  with m as (
    select asignacion_id, nota_venta_id, -sum(kg) as kg, -sum(unidades) as unidades, -coalesce(sum(kg) filter (where kg < 0), 0) as cargado_kg, coalesce(sum(kg) filter (where kg > 0), 0) as devuelto_kg, min(creado_en) as primera, max(creado_en) filter (where kg < 0) as ultima, count(*) as movimientos
      from public.movimientos_lote where lote_id = p_lote and (asignacion_id is not null or nota_venta_id is not null) group by 1, 2 having sum(kg) <> 0
  ), d as (
    select coalesce('camion:' || m.asignacion_id, 'nota:' || m.nota_venta_id) as clave, m.*, case when public.solo_clientes_propios() then null else coalesce(c.razon_social, t.nombre, case when n.id is not null then 'Venta ocasional' end) end as cliente, coalesce(v.placa, n.placa) as placa, coalesce(mi.codigo, n.codigo) as documento,
           coalesce(a.fin_carga, n.cargada_en) as cierre_carga, coalesce(a.salida_porteria, n.salida_en) as salida, a.salida_porteria_autorizada as autorizada, s.numero as irregular, s.expediente as irregular_estado, s.confirmada_en as efectiva, s.fuente, s.registrada_en, s.registrada_por, s.pendiente,
           coalesce(a.etapa in ('en_ruta', 'en_frontera', 'cruzo_frontera', 'entregado'), false) as viaje, case when a.id is not null then public.porteria__viaje_desde(a.id) end as viaje_desde, (select min(ev.ocurrido_en) from public.eventos ev where ev.asignacion_id = a.id and ev.etapa_nueva = 'entregado') as entregado
      from m left join public.asignaciones a on a.id = m.asignacion_id left join public.misiones mi on mi.id = a.mision_id left join public.clientes c on c.id = mi.cliente_id left join public.vehiculos v on v.id = a.vehiculo_id
      left join public.vl_notas n on n.id = m.nota_venta_id left join public.terceros t on t.id = n.tercero_id left join lateral public.ana__evidencia_salida(m.asignacion_id, m.nota_venta_id) s on true
  )
  select coalesce(jsonb_agg(to_jsonb(d) || jsonb_build_object('estado_al_cargar', public.ana__estado_en(p_lote, d.primera), 'estado_al_salir', case when d.efectiva is not null then public.ana__estado_en(p_lote, d.efectiva) end,
      'liberado_despues', case when d.efectiva is not null and public.ana__estado_en(p_lote, d.efectiva) <> 'liberado' then (select min(x.creado_en) from public.cambios_estado_lote x where x.lote_id = p_lote and x.estado_nuevo = 'liberado' and x.creado_en > d.efectiva) end) order by d.primera), '[]') from d
$$;

-- ═════ Incidencias ═════
-- Una por lote, hecho y causa, con la clave del registro que la origina. «operativa»: hay algo que contrastar o resolver en planta; «documental»: falta respaldo;
-- «cobertura»: el análisis no cubre lo que hay. Se calculan desde su módulo: al resolverse allí dejan de figurar aquí, y el hecho queda en el historial.
create or replace function public.ana__incidencias(p_lote uuid) returns jsonb language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare l public.lotes_producidos; r jsonb := '[]'; x record; d jsonb; v_t text;
begin
  select * into l from public.lotes_producidos where id = p_lote;
  for d in select * from jsonb_array_elements(public.ana__despachos(p_lote)) loop
    if d ->> 'efectiva' is not null and d ->> 'estado_al_salir' <> 'liberado' then
      r := r || jsonb_build_object('clave', 'salida:' || (d ->> 'clave'), 'categoria', 'operativa', 'titulo', 'Salida anterior al dictamen', 'area', 'Calidad y Gerencia', 'bloque', 3, 'placa', d ->> 'placa', 'kg', (d ->> 'kg')::numeric, 'en', d ->> 'efectiva', 'despues', d ->> 'liberado_despues', 'tipo', 'salida', 'accion', 'Revisar autorización, evidencia y destino. Se conserva el estado que tenía al salir, aunque después se haya liberado o certificado.');
    elsif d ->> 'pendiente' = 'puerta' then
      r := r || jsonb_build_object('clave', 'puerta:' || (d ->> 'clave'), 'categoria', 'operativa', 'titulo', 'Viaje con puerta sin marcar', 'area', 'Portería', 'bloque', 3, 'placa', d ->> 'placa', 'kg', (d ->> 'kg')::numeric, 'en', d ->> 'primera', 'tipo', 'puerta', 'accion', 'Contrastar el registro físico y documentar la hora real en Salidas por regularizar. No cuenta como salida hasta entonces.');
    elsif d ->> 'pendiente' = 'nota' and (d ->> 'primera')::timestamptz < now() - interval '12 hours' then
      r := r || jsonb_build_object('clave', 'nota:' || (d ->> 'clave'), 'categoria', 'operativa', 'titulo', 'Venta local sin salida marcada', 'area', 'Portería', 'bloque', 3, 'placa', d ->> 'placa', 'kg', (d ->> 'kg')::numeric, 'en', d ->> 'primera', 'tipo', 'puerta', 'accion', 'Está descontada de existencias y Portería no registró su salida. Confirmarla con su hora real.');
    elsif d ->> 'pendiente' = 'anterior' then
      r := r || jsonb_build_object('clave', 'puerta:' || (d ->> 'clave'), 'categoria', 'documental', 'titulo', 'Viaje anterior al registro de Portería', 'area', 'Portería', 'bloque', 3, 'placa', d ->> 'placa', 'kg', (d ->> 'kg')::numeric, 'en', d ->> 'primera', 'tipo', 'puerta', 'accion', 'Se entregó antes de que Portería empezara a marcar salidas. No está pendiente de marcar; la hora de salida no consta y no se completa.');
    end if;
  end loop;
  for x in select v.id, v.descripcion, v.abierta_en from public.calidad_desviaciones v left join public.pruebas_rojo_fenol p on p.id = v.prueba_id left join public.calidad_seleccion s on s.id = v.seleccion_id where coalesce(p.lote_id, s.lote_id) = p_lote and v.cerrada_en is null order by v.abierta_en loop
    r := r || jsonb_build_object('clave', 'desviacion:' || x.id, 'categoria', 'operativa', 'titulo', 'Desviación de proceso sin cerrar', 'area', 'Calidad', 'bloque', 2, 'detalle', x.descripcion, 'en', x.abierta_en, 'tipo', 'desviacion', 'id', x.id, 'accion', 'Resolverla en Control en proceso.');
  end loop;
  for d in select * from jsonb_array_elements(public.ana__envasados_cruce(p_lote)) loop
    r := r || jsonb_build_object('clave', 'envasado:' || least(d ->> 'id', d ->> 'otro_id') || ':' || greatest(d ->> 'id', d ->> 'otro_id'), 'categoria', 'operativa', 'titulo', case when (d ->> 'mismos_datos')::boolean then 'Envasados con los mismos datos' else 'Envasados que se cruzan en el silo' end, 'area', 'Producción', 'bloque', 1, 'en', d ->> 'registrado_en', 'tipo', 'envasado', 'cruce', d,
      'accion', case when (d ->> 'mismos_datos')::boolean then 'Comprobar en Envasado si es el mismo registro repetido. Solo Producción lo anula, con su motivo.' else 'Es una coincidencia de horarios, no un duplicado demostrado. Producción aclara en Envasado a qué partida corresponde.' end);
  end loop;
  for x in select p.id, p.creado_en, p.resultado from public.pruebas_rojo_fenol p where p.lote_id = p_lote and (p.turno_id is null or p.equipo_id is null or p.tomada_en is null) and not exists (select 1 from public.pruebas_rojo_fenol c where c.corrige_id = p.id) order by p.creado_en loop
    r := r || jsonb_build_object('clave', 'muestra:' || x.id, 'categoria', 'documental', 'titulo', 'Rojo fenol sin turno, extrusora u hora de toma', 'area', 'Calidad', 'bloque', 2, 'en', x.creado_en, 'detalle', 'Registrada el ' || to_char(x.creado_en at time zone 'America/La_Paz', 'DD/MM/YYYY HH24:MI')
      || coalesce((select ', con el turno ya cerrado (' || to_char(max(t.cerrado_en) at time zone 'America/La_Paz', 'DD/MM/YYYY HH24:MI') || ')' from public.calidad__turnos_lote(p_lote) c join public.turnos_planta t on t.id = c.turno_id where t.cerrado_en is not null having max(t.cerrado_en) < x.creado_en), '') || '. La hora de la toma no consta.', 'tipo', 'muestra', 'accion', 'No se completa ni se deduce. Las pruebas nuevas se anotan en Control en proceso, con su extrusora y su hora.');
  end loop;
  select count(*) as n into x from public.calidad__faltantes_lote(p_lote) f where f.revisado_en is null;
  if x.n > 0 then r := r || jsonb_build_object('clave', 'faltantes', 'categoria', 'cobertura', 'titulo', 'Controles de proceso sin comprobar', 'area', 'Producción y Calidad', 'bloque', 2, 'detalle', x.n || case x.n when 1 then ' tramo sin rojo fenol o sin arranque declarado.' else ' tramos sin rojo fenol o sin arranque declarado.' end, 'tipo', 'faltantes', 'accion', 'Declarar la marcha en el turno y revisar los faltantes en Producto terminado.'); end if;
  select count(*) as n, string_agg(distinct coalesce(a.numero_informe, 'sin número'), ', ') as lista into x from public.analisis_lote a
   where a.lote_id = p_lote and a.tipo = 'laboratorio' and not a.parcial and a.etapa is null and not exists (select 1 from public.analisis_lote c where c.corrige_id = a.id);
  if x.n > 1 and not exists (select 1 from public.ana_resultados z join public.analisis_lote a on a.id = z.analisis_id where a.lote_id = p_lote) then r := r || jsonb_build_object('clave', 'informes', 'categoria', 'documental', 'titulo', case x.n when 2 then 'Dos informes propios vigentes' else x.n || ' informes propios vigentes' end, 'area', 'Calidad', 'bloque', 2, 'detalle', 'Informes: ' || x.lista || '.', 'tipo', 'informes', 'accion', 'Identificar muestra, alcance y evidencia que sustentó el dictamen.'); end if;
  for x in select a.id, a.numero_informe, a.creado_en, public.ana__informe_falta(a.id) as falta from public.analisis_lote a where a.lote_id = p_lote and a.tipo = 'laboratorio' and not exists (select 1 from public.analisis_lote c where c.corrige_id = a.id) order by a.creado_en loop
    if cardinality(x.falta) > 0 then r := r || jsonb_build_object('clave', 'informe:' || x.id, 'categoria', 'documental', 'titulo', 'Informe externo incompleto', 'area', 'Calidad', 'bloque', 2, 'en', x.creado_en, 'detalle', 'Informe ' || coalesce(x.numero_informe, 'sin número') || '. Falta: ' || array_to_string(x.falta, ', ') || '.', 'tipo', 'documental', 'accion', 'Obtener el documento o el dato del laboratorio y registrarlo como corrección. Un resultado adecuado no reemplaza el respaldo.'); end if;
  end loop;
  if l.estado = 'liberado' and public.ana_coa_estado(p_lote) in ('sin_emitir', 'anulado') then r := r || jsonb_build_object('clave', 'certificado', 'categoria', 'documental', 'titulo', 'Certificado sin emitir', 'area', 'Calidad', 'bloque', 2, 'detalle', 'El lote está liberado y su certificado no está emitido.', 'tipo', 'certificado', 'accion', 'Revisarlo en Laboratorio y certificados.'); end if;
  if l.estado = 'liberado' then
    for x in select v.resuelve, v.lote, v.lote_id, string_agg(v.motivo, '; ') as motivos from public.ana__revision(p_lote) v group by 1, 2, 3 order by v.lote_id <> p_lote, v.lote, v.resuelve loop
      r := r || jsonb_build_object('clave', 'revision:' || x.lote_id || ':' || x.resuelve, 'categoria', 'cobertura', 'titulo', case when l.saldo_kg <= 0 then 'Cobertura sin comprobar' when x.resuelve = 'revision' then 'Revisión requerida' else 'Evidencia insuficiente' end, 'area', 'Calidad', 'bloque', 2, 'detalle', case when x.lote_id <> p_lote then 'Lote de silo ' || x.lote || ': ' else '' end || x.motivos || '.', 'tipo', 'revision', 'lote_id', x.lote_id, 'lote', x.lote,
        'accion', case when l.saldo_kg <= 0 then 'El lote está agotado: queda como antecedente. La liberación original no se cambia.' when x.resuelve = 'revision' then 'Calidad la revisa por escrito en Producto terminado antes de un nuevo despacho.' else 'Hace falta la evidencia antes de un nuevo despacho: una confirmación no la reemplaza.' end);
    end loop;
  end if;
  if l.estado in ('en_produccion', 'en_analisis', 'retenido') and l.kg_producidos > 0 then r := r || jsonb_build_object('clave', 'dictamen', 'categoria', 'documental', 'titulo', case when l.estado = 'retenido' then 'Lote retenido' else 'Dictamen pendiente' end, 'area', 'Calidad', 'bloque', 2, 'detalle', case when l.saldo_kg <= 0 then 'El saldo es cero y el pendiente documental sigue abierto.' else 'El lote todavía no tiene un dictamen vigente que lo libere.' end, 'tipo', 'dictamen', 'accion', 'Resolverlo en Producto terminado.'); end if;
  return r;
end $$;
-- Lo que se resolvió en su módulo: sale de las incidencias y queda como antecedente, con quién y cuándo.
create function public.ana__antecedentes(p_lote uuid) returns jsonb language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select coalesce(jsonb_agg(to_jsonb(q) order by q.en), '[]') from (
    select 'Desviación de proceso cerrada' as titulo, v.descripcion as detalle, v.cerrada_en as en, v.cerrada_por as usuario from public.calidad_desviaciones v left join public.pruebas_rojo_fenol p on p.id = v.prueba_id left join public.calidad_seleccion s on s.id = v.seleccion_id where coalesce(p.lote_id, s.lote_id) = p_lote and v.cerrada_en is not null
    union all select 'Control omitido, revisado', f.equipo || coalesce(' · ' || f.nota, ''), f.revisado_en, f.revisado_por from public.calidad__faltantes_lote(p_lote) f where f.revisado_en is not null
    union all select 'Salida regularizada', 'Expediente ' || i.numero || ' · ' || coalesce(i.nota_cierre, i.motivo), i.cerrada_en, i.cerrada_por from public.salidas_irregulares i where i.estado = 'regularizado' and exists (select 1 from public.movimientos_lote m where m.lote_id = p_lote and (m.asignacion_id = i.asignacion_id or m.nota_venta_id = i.nota_id))
    -- Una salida que se confirmó después deja de estar pendiente y conserva qué pasó, a qué hora y con qué registro.
    union all select 'Salida confirmada', concat_ws(' · ', coalesce(d ->> 'placa', 'Sin placa'), d ->> 'documento', replace(trim(to_char((d ->> 'kg')::numeric, 'FM999G999G990')), ',', '.') || ' kg', 'cargada ' || to_char((d ->> 'primera')::timestamptz at time zone 'America/La_Paz', 'DD/MM/YYYY HH24:MI'), 'salió ' || to_char((d ->> 'efectiva')::timestamptz at time zone 'America/La_Paz', 'DD/MM/YYYY HH24:MI'), d ->> 'fuente'), (d ->> 'registrada_en')::timestamptz, (d ->> 'registrada_por')::uuid
      from jsonb_array_elements(public.ana__despachos(p_lote)) d where d ->> 'efectiva' is not null and (d ->> 'irregular' is not null or (d ->> 'viaje_desde')::timestamptz < (d ->> 'registrada_en')::timestamptz - interval '1 minute'
        or ((d ->> 'registrada_en')::timestamptz at time zone 'America/La_Paz')::date > (coalesce(d ->> 'cierre_carga', d ->> 'primera')::timestamptz at time zone 'America/La_Paz')::date)
    union all select 'Liberación revisada', d.motivo, d.creado_en, d.registrado_por from public.ana_dictamenes d where d.lote_id = p_lote and d.decision = 'revisado') q
$$;

-- Qué le falta a un informe externo según la ficha del producto: dato, documento adjunto o parámetro obligatorio. Son cosas distintas.
create function public.ana__informe_falta(p_analisis uuid) returns text[] language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select array_remove(array[case when a.numero_informe is null then 'número de informe' end, case when a.laboratorio is null then 'laboratorio' end, case when cardinality(a.archivos) = 0 then 'documento adjunto' end, case when a.valores = '{}'::jsonb then 'resultados' end], null)
      || coalesce((select array_agg('resultado de ' || p.nombre order by p.orden, p.nombre) from public.lotes_producidos l join public.parametros_analisis p on p.producto_id = public.producto_plantilla(l.producto_id) and p.activo and p.obligatorio and p.momento = 'laboratorio'
                    where l.id = a.lote_id and a.valores <> '{}'::jsonb and a.etapa is null and not (a.valores ? p.id::text or a.valores ? p.nombre)
                      and not exists (select 1 from public.calidad__evaluacion(a.lote_id) e where e.parametro_id = p.id and e.valor is not null)), '{}')
    from public.analisis_lote a where a.id = p_analisis
$$;

-- Una muestra nueva sale de una extrusora que trabajó en ese turno, a una hora en que figura en marcha. Manda lo que declaró Producción; los horómetros siguen en prueba y no cuentan.
-- Sin marcha declarada no se impide la prueba: esa falta ya queda señalada como control sin comprobar.
create function public.ana__fuera_de_marcha(p_turno uuid, p_equipo uuid, p_en timestamptz) returns text language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare m record; v_hora text := to_char(p_en at time zone 'America/La_Paz', 'HH24:MI');
begin
  select * into m from public.calidad__marcha(p_turno, p_equipo);
  if m.sin_trabajo then return 'Producción declaró que esa extrusora no trabajó en el turno. Revise la extrusora o pida corregir la marcha.'; end if;
  if m.arranque is null then return null; end if;
  if p_en < m.arranque and exists (select 1 from public.turno_marcha x where x.turno_id = p_turno and x.equipo_id = p_equipo and x.anulado_en is null) then return 'La muestra de las ' || v_hora || ' es anterior al arranque declarado de la extrusora (' || to_char(m.arranque at time zone 'America/La_Paz', 'HH24:MI') || '). Revise la hora o la marcha.'; end if;
  -- Entre dos tramos de marcha la extrusora estaba parada. Los extremos de la parada se aceptan.
  if p_en > m.arranque and p_en < upper(m.marcha) and not exists (select 1 from unnest(m.marcha) t where p_en between lower(t) and upper(t)) then return 'A las ' || v_hora || ' la extrusora figura parada. Revise la hora de la muestra o la parada declarada.'; end if;
  return null;
end $$;
-- Una muestra real sin marcha declarada se conserva, pero no da por sí sola la conformidad. Cuenta la que tiene turno, extrusora, hora y arranque declarado, o la falta de marcha ya revisada por Calidad.
create function public.ana__rojo_por_revisar(p_lote uuid) returns boolean language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select not exists (select 1 from public.pruebas_rojo_fenol p cross join lateral public.calidad__marcha(p.turno_id, p.equipo_id) m
    where p.lote_id = p_lote and p.tomada_en is not null and not exists (select 1 from public.pruebas_rojo_fenol c where c.corrige_id = p.id)
      and p.creado_en > coalesce((select g.desde from public.lote_agregado_tras_liberar(p_lote) g where g.kg > 0), '-infinity')
      and (m.arranque is not null or exists (select 1 from public.calidad_faltantes f where f.turno_id = p.turno_id and f.equipo_id = p.equipo_id and f.tipo = 'sin_horario' and f.revisado_en is not null)))
$$;

-- ═════ Situación del lote: la misma en Producto terminado, Laboratorio, Historial y despacho ═════
create or replace function public.ana__situacion(p_lote uuid) returns table (situacion text, faltan text[]) language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare l public.lotes_producidos; v_dec text; v_medido boolean;
begin
  select * into l from public.lotes_producidos where id = p_lote; faltan := '{}';
  if l.estado = 'liberado' then
    faltan := coalesce((select array_agg(case when r.lote_id <> p_lote then 'Lote de silo ' || r.lote || ': ' else '' end || r.motivo) from public.ana__revision(p_lote) r), '{}');
    situacion := case when cardinality(faltan) > 0 then 'Revisión requerida' when (public.ana__liberacion(p_lote) ->> 'historica')::boolean then 'Liberado histórico' else 'Liberado vigente' end;
    return next; return;
  end if;
  if l.estado = 'rechazado' then situacion := 'Rechazado'; return next; return; end if;
  if l.estado = 'en_reproceso' then situacion := 'Reproceso'; return next; return; end if;
  faltan := coalesce((select array_agg(q.requisito) from public.calidad__requisitos(p_lote) q where not q.cumple), '{}');
  -- Agotado con obligaciones abiertas: no es existencia por analizar. Si vuelve a tener saldo, deja de cumplirse y regresa solo a la cola.
  if l.saldo_kg <= 0 and l.kg_producidos > 0 then situacion := 'Documental histórico'; return next; return; end if;
  if l.estado = 'retenido' then
    select decision into v_dec from public.ana_dictamenes where lote_id = p_lote and fraccion_id is null order by creado_en desc limit 1;
    situacion := case when exists (select 1 from public.ana_muestras m where m.lote_id = p_lote and m.contramuestra_de is not null and m.archivada_en is null
                        and not exists (select 1 from public.ana_resultados z join public.ana_informes i on i.id = z.informe_id where z.muestra_id = m.id and i.validado_en is not null)) then 'Contramuestra'
                      when v_dec = 'contramuestra' and not exists (select 1 from public.ana_muestras m where m.lote_id = p_lote and m.contramuestra_de is not null and m.archivada_en is null) then 'Contramuestra'
                      when v_dec = 'restringido' then 'Restringido' else 'Retenido' end;
    return next; return;
  end if;
  if exists (select 1 from public.ana_fracciones where lote_id = p_lote and retirada_en is null) then situacion := 'Parcial'; return next; return; end if;
  v_medido := exists (select 1 from public.analisis_lote where lote_id = p_lote) or exists (select 1 from public.ana_muestras m where m.lote_id = p_lote and m.archivada_en is null);
  situacion := case when cardinality(faltan) = 0 or not exists (select 1 from public.calidad__requisitos(p_lote) q where not q.cumple and (not q.exige_motivo or q.requisito like 'Rojo fenol por revisar%')) then 'Por dictaminar' when v_medido then 'Por revisar' else 'Por analizar' end;
  return next;
end $$;

-- ═════ Cambios puntuales en funciones que ya existen ═════
do $parche$
declare r record; d text;
begin
  for r in select * from (values
    ('exi_reservar(jsonb)', 'public.ana__pedido_falta(null, v_pedido, li.nota_id, e.lote_id) is null', 'public.ana__despacho_falta(null, v_pedido, li.nota_id, e.lote_id) is null'),
    ('alm__libres(uuid)', 'if (libre > 0 or propio > 0) and public.ana__pedido_falta(p.asignacion_id, null, p.nota_id, l.id) is not null then situacion := ''No apto para este pedido: '' || public.ana__pedido_falta(p.asignacion_id, null, p.nota_id, l.id); libre := 0;', 'if (libre > 0 or propio > 0) and public.ana__despacho_falta(p.asignacion_id, null, p.nota_id, l.id) is not null then situacion := case when public.ana__despacho_general(p.asignacion_id, p.nota_id, l.id) is not null then ''No se puede despachar: '' else ''No apto para este pedido: '' end || public.ana__despacho_falta(p.asignacion_id, null, p.nota_id, l.id); libre := 0;'),
    ('alm__libres(uuid)', 'case when v_dec.excepcion_id is not null then ''Con excepción de Gerencia'' else e.impedimento end end;', 'case when v_dec.excepcion_id is not null then ''Con excepción de Gerencia'' else e.impedimento end when public.ana__revision_texto(l.id) is not null then ''Revisión requerida de Calidad'' end;'),
    ('exi__salida_pendientes(uuid)', 'select coalesce(array_agg(''Calidad: ''', 'select public.ana__salida_pendientes(p_asignacion) || coalesce(array_agg(''Calidad: '''),
    ('calidad_antes_de_salir(uuid[], uuid[])', 'where o.codigo is not null order by o.codigo;', 'where o.codigo is not null order by o.codigo; return query select * from public.ana__antes_de_salir(p_asignaciones, p_notas);'),
    ('calidad_antes_de_salir(uuid[], uuid[])', 'e.exc, d.impide', 'e.exc, d.impide or public.ana__despacho_general(v.asig, v.nota, o.lote_id) is not null'),
    ('registrar_rojo_fenol(uuid, text, text[], text)', 'if p_resultado is null or p_resultado not in (''adecuado'', ''revisar'', ''crudo'') then', 'if exists (select 1 from public.calidad__turnos_lote(p_lote) t cross join lateral public.calidad__extrusoras(t.turno_id)) then raise exception ''La prueba se anota en Calidad › Control en proceso, con su turno, su extrusora y la hora real de la muestra.''; end if; if p_resultado is null or p_resultado not in (''adecuado'', ''revisar'', ''crudo'') then'),
    ('calidad_registrar_proceso(jsonb)', 'if v_res is null or v_res not in (''adecuado'', ''revisar'', ''crudo'') then', 'if v_desv is null and v_corrige is null and public.ana__fuera_de_marcha(t.id, v_equipo, v_en) is not null then raise exception ''%'', public.ana__fuera_de_marcha(t.id, v_equipo, v_en); end if; if v_res is null or v_res not in (''adecuado'', ''revisar'', ''crudo'') then'),
    ('calidad__requisitos_base(uuid)', 'cumple := exists (select 1 from public.pruebas_rojo_fenol where lote_id = p_lote); exige_motivo := false; return next;', 'cumple := exists (select 1 from public.pruebas_rojo_fenol where lote_id = p_lote); exige_motivo := false; if cumple and public.ana__rojo_por_revisar(p_lote) then requisito := ''Rojo fenol por revisar: la muestra no tiene marcha declarada que la respalde''; cumple := false; exige_motivo := true; end if; return next;'),
    ('sincronizar_sacos_silo(uuid)', 'if not public.sacos_sin_reparos(p_lote) then return null; end if;', 'if not public.sacos_sin_reparos(p_lote) or exists (select 1 from unnest(v_origenes) o cross join lateral public.ana__revision(o) r where r.motivo like ''Rojo fenol por revisar%'') then return null; end if;'),
    ('ana_lotes_terminado()', 'e.situacion, e.faltan, public.calidad__desviaciones_abiertas(l.id) as abiertas,', 'e.situacion, e.faltan, public.calidad__desviaciones_abiertas(l.id) as abiertas, case when e.situacion = ''Documental histórico'' then (select count(*) from jsonb_array_elements(public.ana__incidencias(l.id)) i where i ->> ''categoria'' = ''operativa'') else 0 end as operativas,'),
    ('ana_lotes_terminado()', 'case when l.estado in (''retenido'', ''rechazado'') then 0', 'case when e.situacion = ''Documental histórico'' then 3 when l.estado in (''retenido'', ''rechazado'') then 0'),
    ('ana_lote(uuid)', '''situacion'', (select situacion from public.ana__situacion(p_lote)),', '''situacion'', (select situacion from public.ana__situacion(p_lote)), ''revision'', (select coalesce(jsonb_agg(to_jsonb(r)), ''[]'') from public.ana__revision(p_lote) r), ''liberacion'', public.ana__liberacion(p_lote), ''revision_impide'', public.control_activo(''revision_despacho''),'),
    ('ana_laboratorio()', 'and l.kg_producidos > 0 and public.calidad__exige_externo(l.id)', 'and l.kg_producidos > 0 and l.saldo_kg > 0 and public.calidad__exige_externo(l.id)'),
    ('ana_laboratorio()', 'in (''sin_emitir'', ''anulado'')) or l.estado in (''en_analisis'', ''retenido''))', 'in (''sin_emitir'', ''anulado'')) or (l.estado in (''en_analisis'', ''retenido'') and l.saldo_kg > 0))'),
    ('ana_laboratorio()', '''anteriores'', (select', '''revision'', (select coalesce(jsonb_object_agg(q.id, q.texto), ''{}'') from (select l.id, public.ana__revision_texto(l.id) as texto from public.lotes_producidos l where l.clase = ''terminado'' and l.estado = ''liberado'' and l.saldo_kg > 0 offset 0) q where q.texto is not null), ''anteriores'', (select'),
    ('ana_laboratorio()', '''nota'', a.nota, ''usuario'', a.registrado_por,', '''nota'', a.nota, ''falta'', public.ana__informe_falta(a.id), ''usuario'', a.registrado_por,'),
    ('calidad_lote_ficha(uuid)', 'return jsonb_build_object(''version'', public.calidad__version_lote(p_lote),', 'return jsonb_build_object(''version'', public.calidad__version_lote(p_lote), ''revision'', case when l.estado = ''liberado'' and l.saldo_kg > 0 then public.ana__revision_texto(p_lote) end, ''revision_impide'', public.control_activo(''revision_despacho''),'),
    ('ana_certificado_ver(uuid)', '''evaluacion'', (select', '''revision'', (select coalesce(jsonb_agg(to_jsonb(r)), ''[]'') from public.ana__revision(p_lote) r), ''evaluacion'', (select'),
    ('ana_buscar_lotes(jsonb)', 'when ''retenido'' then l.estado in (''retenido'', ''rechazado'', ''en_reproceso'')', 'when ''retenido'' then l.estado in (''retenido'', ''rechazado'', ''en_reproceso'') when ''revision'' then l.estado = ''liberado'' and l.saldo_kg > 0 and public.ana__revision_texto(l.id) is not null when ''documental'' then l.estado in (''en_produccion'', ''en_analisis'', ''retenido'') and l.saldo_kg <= 0 and l.kg_producidos > 0'),
    ('ana_buscar_lotes(jsonb)', 'to_jsonb(x) || jsonb_build_object(''observaciones'', jsonb_array_length(public.ana__incidencias(x.id)))', 'to_jsonb(x) || (select jsonb_build_object(''observaciones'', count(*), ''operativas'', count(*) filter (where i ->> ''categoria'' = ''operativa'')) from jsonb_array_elements(public.ana__incidencias(x.id)) i)'),
    ('ana_actividad(uuid, integer)', 'union all select r.creado_en, r.registrado_por, ''Revisión de recepción''', 'union all select d.creado_en, d.registrado_por, ''Liberación revisada'', d.motivo, d.lote_id, null, 2, null from public.ana_dictamenes d where d.decision = ''revisado'' and (p_lote is null or d.lote_id = p_lote)
      union all select r.creado_en, r.registrado_por, ''Revisión de recepción'''),
    ('ana_expediente(uuid)', '    ''origen'', (select coalesce(jsonb_agg(jsonb_build_object(''id'', o.id, ''codigo'', o.codigo, ''clase'', o.clase, ''estado'', o.estado, ''producto'', p.nombre, ''kg'', e.kg, ''recepcion_id'', r.id, ''fecha'', r.fecha, ''guia'', r.guia, ''placa'', r.placa, ''ticket'', coalesce(r.ticket_salida, r.ticket_entrada), ''proveedor'', v2.nombre, ''decision'', r.decision) order by o.clase desc, o.codigo), ''[]'')
                 from public.lotes_entrada_lote(p_lote) e join public.lotes_producidos o on o.id = e.lote_id join public.productos p on p.id = o.producto_id left join lateral (select * from public.recepciones_planta x where x.lote_id = o.id and x.anulada_en is null order by x.fecha limit 1) r on true left join public.proveedores v2 on v2.id = r.proveedor_id),
', '    ''origen'', public.ana__origen(p_lote), ''jornadas'', public.ana__jornadas(p_lote), ''antecedentes'', public.ana__antecedentes(p_lote), ''situacion'', (select to_jsonb(s) from public.ana__situacion(p_lote) s),
'),
    ('ana_expediente(uuid)', '(select coalesce(jsonb_agg(to_jsonb(d)), ''[]'') from public.ana__destinos(p_lote) d)', 'public.ana__despachos(p_lote)')
  ) x (f, antes, despues) loop
    d := pg_get_functiondef(('public.' || r.f)::regprocedure);
    -- Aplicada con saltos de Windows o de Unix, compara contra el texto tal como quedó en la base.
    r.antes := replace(r.antes, chr(13), ''); r.despues := replace(r.despues, chr(13), ''); if position(chr(13) || chr(10) in d) > 0 then r.antes := replace(r.antes, chr(10), chr(13) || chr(10)); r.despues := replace(r.despues, chr(10), chr(13) || chr(10)); end if;
    if (length(d) - length(replace(d, r.antes, ''))) / length(r.antes) <> 1 then raise exception 'AN-08.1: la función % no es la esperada.', r.f; end if;
    execute replace(d, r.antes, r.despues);
  end loop;
end $parche$;

-- ═════ Permisos ═════
do $permisos$
declare r record;
begin
  for r in select p.oid::regprocedure as f, p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname in ('ana__cobertura_sin_declarar', 'ana__revision', 'ana__revision_texto', 'ana__liberacion', 'ana_revisar_liberacion', 'ana__despacho_general', 'ana__despacho_falta', 'ana__salida_objeta', 'ana__salida_pendientes', 'ana__antes_de_salir',
      'ana__ingreso', 'ana_ingresos', 'ana__origen', 'ana__jornadas', 'ana__envasados_cruce', 'ana__estado_en', 'ana__despachos', 'ana__antecedentes', 'ana__informe_falta', 'ana__fuera_de_marcha', 'ana__rojo_por_revisar', 'ana__evidencia_salida') loop
    execute format('revoke all on function %s from public, anon, authenticated', r.f);
    if r.proname not like 'ana\_\_%' then execute format('grant execute on function %s to authenticated', r.f); end if;
  end loop;
end $permisos$;
notify pgrst, 'reload schema';
commit;

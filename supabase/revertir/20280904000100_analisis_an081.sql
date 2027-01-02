-- Reversión de 20280904000100_analisis_an081.sql. Los lotes, existencias, movimientos, análisis y certificados no los tocó la migración: quedan como están.
-- Lo único registrado con ella son las revisiones de liberación: se copian a «respaldos» y se retiran, porque la lista de decisiones anterior no las admite.
-- El control «revision_despacho» también se copia y se retira: los despachos vuelven a la regla anterior.
begin;
set local lock_timeout = '15s'; -- Si alguien está usando las tablas, se detiene sin cambiar nada: repítala.
create schema if not exists respaldos;
revoke all on schema respaldos from public, anon, authenticated;
create or replace function pg_temp.respaldar(p_tabla text, p_filtro text default 'true', p_columnas text default '*') returns void language plpgsql as $r$
declare v_copia text := left(p_tabla, 42) || '_' || to_char(clock_timestamp(), 'YYYYMMDDHH24MISSUS'); v_n bigint; v_h numeric; v_n2 bigint; v_h2 numeric;
begin
  execute format('lock table public.%I in access exclusive mode', p_tabla);
  execute format('create table respaldos.%I as select %s from public.%I where %s', v_copia, p_columnas, p_tabla, p_filtro);
  execute format('alter table respaldos.%I enable row level security', v_copia);
  execute format('revoke all on respaldos.%I from public, anon, authenticated', v_copia);
  execute format('select count(*), coalesce(sum(hashtextextended(t::text, 0)), 0) from (select %s from public.%I where %s) t', p_columnas, p_tabla, p_filtro) into v_n, v_h;
  execute format('select count(*), coalesce(sum(hashtextextended(t::text, 0)), 0) from respaldos.%I t', v_copia) into v_n2, v_h2;
  if v_n <> v_n2 or v_h <> v_h2 then raise exception 'La copia de % no coincide con el original: no se cambió nada.', p_tabla; end if;
  execute format('comment on table respaldos.%I is %L', v_copia, format('Reversión 20280904000100 · copia de public.%s · %s filas · condición: %s · %s', p_tabla, v_n, p_filtro, to_char(clock_timestamp() at time zone 'America/La_Paz', 'DD/MM/YYYY HH24:MI')));
end $r$;
do $$ begin
  perform pg_temp.respaldar('ana_dictamenes', 'decision = ''revisado''');
  perform pg_temp.respaldar('controles_produccion', 'clave = ''revision_despacho''');
end $$;

-- Las funciones ampliadas vuelven a su texto anterior.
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
    if position(r.despues in d) = 0 then raise exception 'AN-08.1: la función % cambió después de esta migración: revise antes de revertir.', r.f; end if;
    execute replace(d, r.despues, r.antes);
  end loop;
end $parche$;

create or replace function public.ana__incidencias(p_lote uuid) returns jsonb language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare l public.lotes_producidos; r jsonb := '[]'; x record;
begin
  select * into l from public.lotes_producidos where id = p_lote;
  for x in select * from public.ana__destinos(p_lote) loop
    if x.salida is not null and x.estado_al_salir <> 'liberado' then
      r := r || jsonb_build_object('clave', 'salida:' || x.documento, 'titulo', 'Salida anterior al dictamen', 'area', 'Calidad y Gerencia', 'bloque', 3, 'placa', x.placa, 'kg', x.kg, 'en', x.salida, 'tipo', 'salida', 'accion', 'Revisar autorización, evidencia y destino. Se conserva el estado que tenía al salir.');
    elsif x.salida is null and x.viaje then
      r := r || jsonb_build_object('clave', 'puerta:' || x.documento, 'titulo', 'Viaje con puerta sin marcar', 'area', 'Portería', 'bloque', 3, 'placa', x.placa, 'kg', x.kg, 'en', x.primera, 'tipo', 'puerta', 'accion', 'Contrastar el registro físico y documentar la hora real en Portería.');
    end if;
  end loop;
  for x in select d.id, d.descripcion, d.abierta_en from public.calidad_desviaciones d left join public.pruebas_rojo_fenol p on p.id = d.prueba_id left join public.calidad_seleccion s on s.id = d.seleccion_id where coalesce(p.lote_id, s.lote_id) = p_lote and d.cerrada_en is null order by d.abierta_en loop
    r := r || jsonb_build_object('clave', 'desviacion:' || x.id, 'titulo', 'Desviación de proceso sin cerrar', 'area', 'Calidad', 'bloque', 2, 'detalle', x.descripcion, 'en', x.abierta_en, 'tipo', 'desviacion', 'id', x.id, 'accion', 'Resolverla en Control en proceso.');
  end loop;
  select count(*) as n into x from public.calidad__faltantes_lote(p_lote) f where f.revisado_en is null;
  if x.n > 0 then r := r || jsonb_build_object('clave', 'faltantes', 'titulo', 'Controles de proceso sin comprobar', 'area', 'Producción y Calidad', 'bloque', 2, 'detalle', x.n || case x.n when 1 then ' tramo sin rojo fenol o sin arranque declarado.' else ' tramos sin rojo fenol o sin arranque declarado.' end, 'tipo', 'faltantes', 'accion', 'Declarar la marcha en el turno y revisar los faltantes en Producto terminado.'); end if;
  select count(*) as n, string_agg(distinct coalesce(a.numero_informe, 'sin número'), ', ') as lista, count(*) filter (where a.valores = '{}'::jsonb) as vacios into x from public.analisis_lote a
   where a.lote_id = p_lote and a.tipo = 'laboratorio' and not a.parcial and a.etapa is null and not exists (select 1 from public.analisis_lote c where c.corrige_id = a.id);
  if x.n > 1 and not exists (select 1 from public.ana_resultados z join public.analisis_lote a on a.id = z.analisis_id where a.lote_id = p_lote) then r := r || jsonb_build_object('clave', 'informes', 'titulo', case x.n when 2 then 'Dos informes propios vigentes' else x.n || ' informes propios vigentes' end, 'area', 'Calidad', 'bloque', 2, 'detalle', 'Informes: ' || x.lista || '.', 'tipo', 'informes', 'accion', 'Identificar muestra, alcance y evidencia que sustentó el dictamen.'); end if;
  if x.vacios > 0 then r := r || jsonb_build_object('clave', 'documental', 'titulo', 'Respaldo externo sin resultados', 'area', 'Calidad', 'bloque', 2, 'detalle', 'El informe figura registrado y no contiene resultados.', 'tipo', 'documental', 'accion', 'Vale como respaldo documental, no como análisis.'); end if;
  if l.estado = 'liberado' and public.ana_coa_estado(p_lote) in ('sin_emitir', 'anulado') then r := r || jsonb_build_object('clave', 'certificado', 'titulo', 'Certificado sin emitir', 'area', 'Calidad', 'bloque', 2, 'detalle', 'El lote está liberado y su certificado no está emitido.', 'tipo', 'certificado', 'accion', 'Revisarlo en Laboratorio y certificados.'); end if;
  if l.estado in ('en_produccion', 'en_analisis', 'retenido') and l.kg_producidos > 0 then r := r || jsonb_build_object('clave', 'dictamen', 'titulo', case when l.estado = 'retenido' then 'Lote retenido' else 'Dictamen pendiente' end, 'area', 'Calidad', 'bloque', 2, 'detalle', case when l.saldo_kg <= 0 then 'El saldo es cero y el pendiente documental sigue abierto.' else 'El lote todavía no tiene un dictamen vigente que lo libere.' end, 'tipo', 'dictamen', 'accion', 'Resolverlo en Producto terminado.'); end if;
  return r;
end $$;

create or replace function public.ana__situacion(p_lote uuid) returns table (situacion text, faltan text[]) language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare l public.lotes_producidos; v_dec text; v_medido boolean;
begin
  select * into l from public.lotes_producidos where id = p_lote; faltan := '{}';
  if l.estado = 'liberado' then situacion := 'Liberado'; return next; return; end if;
  if l.estado = 'rechazado' then situacion := 'Rechazado'; return next; return; end if;
  if l.estado = 'en_reproceso' then situacion := 'Reproceso'; return next; return; end if;
  faltan := coalesce((select array_agg(q.requisito) from public.calidad__requisitos(p_lote) q where not q.cumple), '{}');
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
  situacion := case when cardinality(faltan) = 0 or not exists (select 1 from public.calidad__requisitos(p_lote) q where not q.cumple and not q.exige_motivo) then 'Por dictaminar' when v_medido then 'Por revisar' else 'Por analizar' end;
  return next;
end $$;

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
  select string_agg('el lote ' || l.codigo || ': ' || q.f, '; ' order by l.codigo) into v_falta from unnest(v_lotes) i join public.lotes_producidos l on l.id = i cross join lateral (select public.ana__pedido_falta(v_a, v_p, v_n, i) as f) q where q.f is not null;
  v_falta := concat_ws('; ', v_falta, 'el lote ' || v_libres || ' no está en inventario y no se puede comprobar');
  if v_falta = '' then return new; end if;
  select coalesce((select 'el pedido ' || codigo from public.pedidos where id = coalesce(v_p, public.exi__pedido_de_asignacion(v_a))), (select 'la nota ' || codigo from public.vl_notas where id = v_n), 'este viaje') into v_doc;
  raise exception 'No apto para %: %. Elija otro lote o pida a Calidad el respaldo; el lote sigue disponible para otros pedidos.', v_doc, v_falta;
end $$;

delete from public.ana_dictamenes where decision = 'revisado';
alter table public.ana_dictamenes drop constraint ana_dictamenes_decision_check;
alter table public.ana_dictamenes add constraint ana_dictamenes_decision_check check (decision in ('liberado', 'restringido', 'contramuestra', 'reproceso', 'rechazado', 'retenido', 'evaluacion'));
delete from public.controles_produccion where clave = 'revision_despacho';

drop function public.ana__rojo_por_revisar(uuid);
drop function public.ana__fuera_de_marcha(uuid, uuid, timestamptz);
drop function public.ana__informe_falta(uuid);
drop function public.ana__antecedentes(uuid);
drop function public.ana__despachos(uuid);
drop function public.ana__evidencia_salida(uuid, uuid);
drop function public.ana__estado_en(uuid, timestamptz);
drop function public.ana__envasados_cruce(uuid);
drop function public.ana__jornadas(uuid);
drop function public.ana__origen(uuid);
drop function public.ana_ingresos(uuid[]);
drop function public.ana__ingreso(uuid);
drop function public.ana__antes_de_salir(uuid[], uuid[]);
drop function public.ana__salida_pendientes(uuid);
drop function public.ana__salida_objeta(uuid, uuid);
drop function public.ana__despacho_falta(uuid, uuid, uuid, uuid);
drop function public.ana__despacho_general(uuid, uuid, uuid);
drop function public.ana_revisar_liberacion(uuid, jsonb);
drop function public.ana__liberacion(uuid);
drop function public.ana__revision_texto(uuid);
drop function public.ana__revision(uuid);
drop function public.ana__cobertura_sin_declarar(uuid);
notify pgrst, 'reload schema';
commit;

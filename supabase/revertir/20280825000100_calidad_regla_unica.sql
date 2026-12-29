-- Reversión de 20280825000100_calidad_regla_unica: vuelven los dos interruptores, la excepción de siete días y las funciones anteriores.
-- No pierde historial: la migración no creó tablas ni columnas, y esta reversión no toca lotes, cambios de estado, dictámenes, excepciones, eventos ni movimientos.
-- El control conserva su valor: la clave anterior quedó igual al interruptor único. Si está encendido, para apagarlo después de revertir hay que apagar los dos.
-- Ojo: una excepción otorgada en estas 24 horas sigue en su plazo; las anteriores vuelven a valer hasta la fecha que dice cada una.

begin;
do $parche$
declare r record; v text;
begin
  for r in select * from (values
    (1, 'public.calidad_activacion()', $a$and (select d.excepcion_id is null from public.calidad__decide(a.id, null, o.lote_id, o.causa) d)) x$a$, $a$and public.calidad__excepcion(a.id, null, o.lote_id) is null) x$a$),
    (2, 'public.calidad_activacion()', $a$'interruptor_anterior', false$a$, $a$'interruptor_anterior', public.lotes_bloquear_no_liberado()$a$),
    (3, 'public.calidad_activacion()', $a$      || coalesce((select jsonb_agg(jsonb_build_object('ok', false, 'exige', false, 'texto', initcap(a.cargo) || ', ' || u.nombre || ': ' || (w ->> 'texto')) order by a.cargo desc)
                     from public.calidad_autorizados a join public.usuarios u on u.id = a.usuario_id cross join lateral jsonb_array_elements(public.calidad__avisos_persona(u.id)) w
                    where a.cargo is not null and a.retirado_en is null and w ->> 'tipo' <> 'aviso'), '[]')
      || (select case when count(*) = 0 then '[]'::jsonb else jsonb_build_array(jsonb_build_object('ok', false, 'exige', false, 'texto', count(*) || ' jefe(s) de turno sin usuario vinculado en Personal: si también dictaminan, el sistema no puede impedir que liberen su producción.')) end
            from public.jefes_turno j where j.activo and not exists (select 1 from public.trabajadores t where t.jefe_turno_id = j.id and t.usuario_id is not null)));$a$, $a$      || case when public.lotes_bloquear_no_liberado() then jsonb_build_array(jsonb_build_object('ok', false, 'exige', false, 'texto', 'El interruptor anterior de bloqueo de lotes está encendido: ya impide cargar y no admite excepciones en camiones.')) else '[]' end);$a$),
    (4, 'public.registrar_lote_producido(jsonb)', $a$  if v_inicial and exists (select 1 from public.lotes_producidos x where x.producto_id = v_producto and x.fecha_produccion = v_fecha and x.origen = 'produccion' and public.calidad__produjo(x.id, auth.uid()) is not null) then
    raise exception 'Usted trabajó en la producción de ese producto de ese día: no la registre como inventario inicial, que nace liberado. Regístrela como producción y la libera otra persona.' using errcode = '42501';
  end if;
  insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, nave, estado, origen,
$a$, $a$  insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, nave, estado, origen,
$a$),
    (5, 'public.cambiar_estado_lote(uuid, text, text, boolean)', $a$  insert into public.cambios_estado_lote (lote_id, estado_anterior, estado_nuevo, motivo, automatico)
  values (p_lote, v_anterior, p_nuevo, p_motivo, p_automatico);
  update public.lotes_producidos set estado = p_nuevo where id = p_lote;
$a$, $a$  update public.lotes_producidos set estado = p_nuevo where id = p_lote;
  insert into public.cambios_estado_lote (lote_id, estado_anterior, estado_nuevo, motivo, automatico)
  values (p_lote, v_anterior, p_nuevo, p_motivo, p_automatico);
$a$),
    (6, 'public.sincronizar_sacos_silo(uuid)', $a$  if exists (select 1 from unnest(v_origenes) o
              cross join lateral (select c.registrado_por from public.cambios_estado_lote c where c.lote_id = o and c.estado_nuevo = 'liberado' and not c.automatico order by c.creado_en desc limit 1) c
              where public.calidad__produjo(p_lote, c.registrado_por, false) is not null) then return null; end if;
  perform public.cambiar_estado_lote(p_lote, 'liberado',
$a$, $a$  perform public.cambiar_estado_lote(p_lote, 'liberado',
$a$),
    (7, 'public.registrar_rojo_fenol(uuid, text, text[], text)', $a$and ((select kg > 0 from public.lote_agregado_tras_liberar(p_lote)) or public.calidad__produjo(p_lote, auth.uid()) is not null) then$a$, $a$and (select kg > 0 from public.lote_agregado_tras_liberar(p_lote)) then$a$),
    (8, 'public.exi_retencion_decidir(uuid, text, numeric, text)', $a$  if p_decision = 'liberar' then
    perform public.calidad__exigir_ajeno(l.id, 'liberar');
$a$, $a$  if p_decision = 'liberar' then
$a$),
    (9, 'public.his_ext_dictaminar(uuid, uuid, text, text)', $a$then return jsonb_build_object('estado', 'repetido'); end if;
  perform public.calidad__exigir_ajeno(l.id, 'dictaminar');
$a$, $a$then return jsonb_build_object('estado', 'repetido'); end if;
$a$),
    (10, 'public.decidir_lote(uuid, text, text, text)', $a$  elsif p_decision = 'liberar' then
    perform public.calidad__exigir_ajeno(p_lote, 'liberar');
$a$, $a$  elsif p_decision = 'liberar' then
$a$),
    (11, 'public.calidad__excepcion_json(uuid, uuid, uuid)', $a$'vence_en', least(x.vence_en, x.decidida_en + interval '24 hours')$a$, $a$'vence_en', x.vence_en$a$),
    (12, 'public.calidad_excepciones_lista()', $a$x.evidencia, least(x.vence_en, x.decidida_en + interval '24 hours'),$a$, $a$x.evidencia, x.vence_en,$a$),
    (13, 'public.calidad_excepciones_lista()', $a$x.estado = 'otorgada' and least(x.vence_en, x.decidida_en + interval '24 hours') <= now() then$a$, $a$x.estado = 'otorgada' and x.vence_en <= now() then$a$),
    (14, 'public.calidad__excepcion_fija()', $a$  if new.estado = 'otorgada' and old.estado = 'solicitada' and new.vence_en > new.decidida_en + interval '24 hours' then raise exception 'La excepción vale 24 horas como máximo.'; end if;
  return new;$a$, $a$  return new;$a$),
    (15, 'public.calidad_excepcion_decidir(uuid, boolean, jsonb)', $a$rechácela y que la pidan de nuevo.', x.lote, x.causa, coalesce(v_causa, 'está liberado'); end if;
  if public.calidad__sanitario(x.lote_id) is not null then raise exception 'El lote % no admite excepción: falta un requisito sanitario obligatorio (%). La excepción solo cubre la falta de dictamen.', x.lote, public.calidad__sanitario(x.lote_id); end if;
$a$, $a$rechácela y que la pidan de nuevo.', x.lote, x.causa, coalesce(v_causa, 'está liberado'); end if;
$a$),
    (16, 'public.calidad_excepcion_decidir(uuid, boolean, jsonb)', $a$  if v_vence > now() + interval '24 hours' then raise exception 'La excepción vale 24 horas como máximo.'; end if;
  perform public.calidad__exigir_ajeno(x.lote_id, 'excepcion');
$a$, $a$  if v_vence > now() + interval '7 days' then raise exception 'La excepción vale siete días como máximo.'; end if;
$a$),
    (17, 'public.calidad_excepcion_pedir(uuid, uuid, uuid, text)', $a$no admite excepción.', v_cod, v_causa; end if;
  if public.calidad__sanitario(p_lote) is not null then raise exception 'El lote % no admite excepción: falta un requisito sanitario obligatorio (%). La excepción solo cubre la falta de dictamen.', v_cod, public.calidad__sanitario(p_lote); end if;
  if p_nota is not null and not public.exi_calidad_obligatoria() then raise exception 'Con «Calidad obligatoria» apagada la venta local no usa excepciones: lo no liberado no se carga ni sale.'; end if;
$a$, $a$no admite excepción.', v_cod, v_causa; end if;
$a$),
    (18, 'public.calidad_antes_de_salir(uuid[], uuid[])', $a$o.lote_id) as exc) e
    cross join lateral public.calidad__decide(v.asig, v.nota, o.lote_id, o.causa) d
$a$, $a$o.lote_id) as exc) e
$a$),
    (19, 'public.calidad_antes_de_salir(uuid[], uuid[])', $a$d.admite_excepcion, e.exc, d.impide$a$, $a$public.calidad__admite_excepcion(public.calidad__causa(o.lote_id)), e.exc,
         case when v.nota is null and not v_obligatoria then false else not v_obligatoria or coalesce(e.exc ->> 'estado', '') <> 'otorgada' end$a$),
    (20, 'public.calidad_antes_de_salir(uuid[], uuid[])', $a$declare
begin$a$, $a$declare v_obligatoria boolean := public.exi_calidad_obligatoria();
begin$a$),
    (21, 'public.calidad_lotes_por_cargar(uuid, uuid)', $a$ y cross join lateral public.calidad__decide(p_asignacion, p_nota, y.id) d
   where y.causa is not null$a$, $a$ y
   where y.causa is not null$a$),
    (22, 'public.calidad_lotes_por_cargar(uuid, uuid)', $a$d.admite_excepcion, y.exc,
         -- De un lote retenido en parte, lo liberado sí se carga.
         d.impide and not (y.causa = 'retenido en parte' and exists (select 1 from public.exi__lotes(array[y.id]) e where e.retenido_kg < e.saldo_kg)), y.cargado$a$, $a$public.calidad__admite_excepcion(y.causa), y.exc,
         case when y.causa in ('rechazado', 'en reproceso') then true when p_nota is null and not v_obligatoria then false else not v_obligatoria or coalesce(y.exc ->> 'estado', '') <> 'otorgada' end, y.cargado$a$),
    (23, 'public.calidad_lotes_por_cargar(uuid, uuid)', $a$declare
begin$a$, $a$declare v_obligatoria boolean := public.exi_calidad_obligatoria();
begin$a$),
    (24, 'public.vl__lotes_nota(uuid, uuid[])', $a$(select d.excepcion_id is not null as ok from public.calidad__decide(null, p_nota, l.id) d)$a$, $a$(select public.exi_calidad_obligatoria() and public.calidad__excepcion(null, p_nota, l.id) is not null as ok)$a$),
    (25, 'public.calidad__usar_excepcion(uuid, uuid, uuid)', $a$v_id is null$a$, $a$v_id is null or (p_nota is not null and not public.exi_calidad_obligatoria())$a$),
    (26, 'public.exi__trg_salida()', $a$if (select d.impide from public.calidad__decide(new.id, null, r.lote_id, r.causa) d) and j$a$, $a$if public.calidad__excepcion(new.id, null, r.lote_id) is null and public.exi_calidad_obligatoria() and j$a$),
    (27, 'public.exi__trg_salida()', $a$
     cross join lateral public.calidad__decide(null, new.id, o.lote_id, o.causa) d where d.impide;$a$, $a$
     where not (public.exi_calidad_obligatoria() and public.calidad__excepcion(null, new.id, o.lote_id) is not null);$a$),
    (28, 'public.exi__trg_lote_a_mano()', $a$accion, kg, motivo) values (e.lote_id, public.exi__pedido_de_asignacion(new.asignacion_id), 'carga_sobre_retenido', coalesce(new.kg, 0), (select 'Con la excepción ' || x.numero from public.calidad_excepciones x where x.id = d.excepcion_id));$a$, $a$accion, kg) values (e.lote_id, public.exi__pedido_de_asignacion(new.asignacion_id), 'carga_sobre_retenido', coalesce(new.kg, 0));$a$),
    (29, 'public.exi__trg_lote_a_mano()', $a$  select * into d from public.calidad__decide(new.asignacion_id, null, e.lote_id);
  if d.impide then raise$a$, $a$  if public.exi_calidad_obligatoria() then raise$a$),
    (30, 'public.exi__trg_lote_a_mano()', $a$declare e record; d record;$a$, $a$declare e record;$a$),
    (31, 'public.exi__trg_antes_carga()', $a$v_x_calidad > 0 and v_dec.impide;$a$, $a$v_x_calidad > 0 and public.exi_calidad_obligatoria();$a$),
    (32, 'public.exi__trg_antes_carga()', $a$  select * into v_dec from public.calidad__decide(new.asignacion_id, new.nota_venta_id, new.lote_id); v_exc := v_dec.excepcion_id;$a$, $a$  v_exc := public.calidad__excepcion(new.asignacion_id, new.nota_venta_id, new.lote_id);$a$),
    (33, 'public.exi__trg_antes_carga()', $a$v_exc uuid; v_dec record;$a$, $a$v_exc uuid;$a$),
    (34, 'public.cargar_lote_producido(uuid, uuid, numeric)', $a$  if v_problema is not null and v_impide then
    raise exception 'El lote % está % y Calidad no lo liberó: no se puede cargar.', l.codigo, v_problema;$a$, $a$  if v_problema is not null and public.lotes_bloquear_no_liberado() then
    raise exception 'El lote % está % y el bloqueo está activo: no se puede cargar.', l.codigo, v_problema;$a$),
    (35, 'public.cargar_lote_producido(uuid, uuid, numeric)', $a$  -- La parte retenida de un lote liberado se mide en kilos al registrar el movimiento.
  select case when d.causa <> 'retenido en parte' then d.causa end, d.impide into v_problema, v_impide from public.calidad__decide(p_asignacion, null, p_lote) d;
$a$, $a$  v_problema := case
    when l.estado <> 'liberado' and l.vence is not null and l.vence < v_hoy then 'no liberado y vencido'
    when l.estado <> 'liberado' then case l.estado when 'retenido' then 'retenido' when 'en_analisis' then 'en análisis' when 'rechazado' then 'rechazado' when 'en_reproceso' then 'en reproceso' else 'en producción' end
    when l.vence is not null and l.vence < v_hoy then 'vencido'
  end;
$a$),
    (36, 'public.cargar_lote_producido(uuid, uuid, numeric)', $a$  v_problema text;
  v_impide boolean;
$a$, $a$  v_problema text;
$a$),
    (37, 'public.exi__lotes(uuid[])', $a$(select upper(left(q.causa, 1)) || substr(q.causa, 2) from (select public.calidad__causa_de(l.estado, l.vence) as causa) q) as impedimento$a$, $a$case when l.estado = 'retenido' then 'Retenido' when l.estado = 'en_analisis' then 'En análisis'
                when l.estado = 'en_produccion' then 'En producción' when l.estado = 'en_reproceso' then 'En reproceso' when l.estado <> 'liberado' then 'Rechazado'
                when l.vence < public.erp__hoy() then 'Vencido' end as impedimento$a$)
  ) x (n, funcion, antes, despues) order by n loop
    -- En producción algunas funciones tienen fines de línea de Windows: se quitan antes de buscar.
    v := replace(pg_get_functiondef(r.funcion::regprocedure), chr(13), '');
    if (length(v) - length(replace(v, r.antes, ''))) / length(r.antes) <> 1 then raise exception 'Reversión de Calidad, regla única: la función % no es la esperada (parche %): no se cambió nada.', r.funcion, r.n; end if;
    execute replace(v, r.antes, r.despues);
  end loop;
end $parche$;

CREATE OR REPLACE FUNCTION public.exi__salida_pendientes(p_asignacion uuid)
 RETURNS text[]
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select case when public.exi_calidad_obligatoria() then coalesce((select array_agg('Calidad: ' || coalesce('lote ' || o.codigo || ' ', '') || o.causa order by o.codigo) from public.exi__salida_observada(p_asignacion, null) o where public.calidad__excepcion(p_asignacion, null, o.lote_id) is null), '{}') else '{}' end
$function$;
CREATE OR REPLACE FUNCTION public.calidad__excepcion(p_asignacion uuid, p_nota uuid, p_lote uuid)
 RETURNS uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  select x.id from public.calidad_excepciones x
   where x.lote_id = p_lote and x.estado = 'otorgada' and (x.asignacion_id = p_asignacion or x.nota_id = p_nota)
     and (x.usada_en is not null or (x.vence_en > now() and x.causa = public.calidad__causa(p_lote) and public.calidad__admite_excepcion(x.causa)))
   order by x.decidida_en desc limit 1
$function$;
CREATE OR REPLACE FUNCTION public.calidad__causa(p_lote uuid)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  select case when l.estado = 'rechazado' then 'rechazado' when l.estado = 'en_reproceso' then 'en reproceso' when l.vence < public.erp__hoy() then 'vencido'
              when l.estado = 'en_produccion' then 'en producción' when l.estado = 'en_analisis' then 'en análisis' when l.estado = 'retenido' then 'retenido'
              when exists (select 1 from public.exi_retenciones r where r.lote_id = l.id and r.resuelto_kg < r.kg) then 'retenido en parte' end
    from public.lotes_producidos l where l.id = p_lote and l.clase = 'terminado'
$function$;
CREATE OR REPLACE FUNCTION public.fijar_lotes_bloquear_no_liberado(p_valor boolean)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not public.es_administrador() then
    raise exception 'Solo el administrador cambia este ajuste.' using errcode = '42501';
  end if;
  insert into public.configuracion (clave, valor, actualizado_en) values ('lotes_bloquear_no_liberado', to_jsonb(coalesce(p_valor, false)), now())
  on conflict (clave) do update set valor = excluded.valor, actualizado_en = now();
end $function$;
CREATE OR REPLACE FUNCTION public.lotes_bloquear_no_liberado()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select coalesce((select (valor #>> '{}')::boolean from public.configuracion where clave = 'lotes_bloquear_no_liberado'), false)
$function$;
create or replace function public.calidad__decide_excepcion() returns boolean
language sql stable security definer set search_path = public, pg_temp as $$ select public.tiene_perfil('gerencia') or public.es_administrador() $$;
CREATE OR REPLACE FUNCTION public.exi_calidad_obligatoria()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select (select calidad_obligatoria from public.exi_politica) or public.lotes_bloquear_no_liberado()
$function$;
comment on function public.lotes_bloquear_no_liberado() is null;
drop trigger exi_politica_interruptor on public.exi_politica;
drop trigger cargas_lote_exi_a_mano_cambio on public.cargas_lote;
drop function public.calidad_candidatos(), public.calidad__avisos_persona(uuid), public.calidad_mis_lotes(uuid[], text), public.calidad__exigir_ajeno(uuid, text), public.calidad__quien_puede(uuid, text), public.calidad__produjo(uuid, uuid, boolean),
  public.calidad__decide(uuid, uuid, uuid, text), public.calidad__sanitario(uuid), public.calidad__causa_de(text, date), public.calidad__trg_interruptor(), public.requisitos_liberar(uuid);
do $requisitos$
declare r record; v text;
begin
  for r in select * from (values
    (1, 'public.calidad__requisitos(uuid)', 'public.calidad__requisitos_base(p_lote)', 'public.requisitos_liberar_base(p_lote)'),
    (2, 'public.calidad__requisitos(uuid)', $a$  if not exists (select 1 from public.lotes_producidos where id = p_lote and clase = 'aditivo' and origen = 'recepcion') then
$a$, $a$  if not public.es_personal() then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  if not exists (select 1 from public.lotes_producidos where id = p_lote and clase = 'aditivo' and origen = 'recepcion') then
$a$),
    (3, 'public.calidad__requisitos_base(uuid)', $a$  select * into l from public.lotes_producidos where id = p_lote;
$a$, $a$  if not public.es_personal() then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  select * into l from public.lotes_producidos where id = p_lote;
$a$)
  ) x (n, funcion, antes, despues) order by n loop
    v := replace(pg_get_functiondef(r.funcion::regprocedure), chr(13), '');
    if (length(v) - length(replace(v, r.antes, ''))) / length(r.antes) <> 1 then raise exception 'Reversión de Calidad, regla única: la función % no es la esperada (requisitos %): no se cambió nada.', r.funcion, r.n; end if;
    execute replace(v, r.antes, r.despues);
  end loop;
end $requisitos$;
alter function public.calidad__requisitos(uuid) rename to requisitos_liberar;
alter function public.calidad__requisitos_base(uuid) rename to requisitos_liberar_base;
grant execute on function public.requisitos_liberar(uuid) to authenticated;
commit;

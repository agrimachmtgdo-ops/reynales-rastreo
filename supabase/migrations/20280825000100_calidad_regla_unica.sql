-- Cuarta ronda · Calidad: una sola regla para cargar y salir, excepción de 24 horas y nadie libera su propia producción.
--   1. calidad__decide() dice si un lote puede cargarse o salir en un camión o una venta local, y por qué. La usan todos los puntos (docs/CALIDAD-REGLA-UNICA.md).
--   2. Un solo interruptor: exi_politica.calidad_obligatoria. El anterior (lotes_bloquear_no_liberado) queda como lectura del mismo control.
--   3. La excepción de Gerencia vale 24 horas como máximo y solo cubre la falta de dictamen: nunca un requisito sanitario obligatorio sin cumplir.
--   4. Quien produjo o envasó un lote no lo dictamina, no lo libera ni autoriza su excepción, tenga el cargo que tenga. Rige para dictámenes nuevos.
--   5. Antes de designar titular o suplente, la pantalla dice qué perfil falta y si la persona trabaja en producción. No designa a nadie.
-- No enciende ni apaga controles: si los dos interruptores están apagados, siguen apagados; si alguno está encendido, el único queda encendido (vale lo mismo que hoy).
-- No crea tablas ni cambia lotes, cargas, dictámenes, excepciones ni movimientos anteriores.
-- Reversión: supabase/revertir/20280825000100_calidad_regla_unica.sql

-- ───────── Un solo interruptor ─────────

-- Hoy el control rige si cualquiera de los dos está encendido: se conserva ese resultado en el único que queda.
do $unico$
begin
  if public.lotes_bloquear_no_liberado() then
    raise warning 'El interruptor anterior de bloqueo de lotes está encendido: «Calidad obligatoria» queda encendida. Diferencia: ahora un camión puede cargar un lote sin dictamen si Gerencia otorga una excepción; antes no la admitía.';
    update public.exi_politica set calidad_obligatoria = true where not calidad_obligatoria;
  end if;
end $unico$;

create or replace function public.exi_calidad_obligatoria() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select calidad_obligatoria from public.exi_politica), false)
$$;
-- La excepción la autoriza Gerencia: el Gerente General o el perfil de Gerencia. Administrar el sistema no alcanza.
create or replace function public.calidad__decide_excepcion() returns boolean
language sql stable security definer set search_path = public, pg_temp as $$ select public.erp_es_gg() or public.tiene_perfil('gerencia') $$;
create or replace function public.lotes_bloquear_no_liberado() returns boolean
language sql stable security definer set search_path = public as $$
  select public.exi_calidad_obligatoria()
$$;
comment on function public.lotes_bloquear_no_liberado() is 'Nombre anterior: lee «Calidad obligatoria» (exi_politica). No es otro control.';
create or replace function public.fijar_lotes_bloquear_no_liberado(p_valor boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.es_administrador() then
    raise exception 'Solo el administrador cambia este ajuste.' using errcode = '42501';
  end if;
  perform public.exi_politica_guardar(null, coalesce(p_valor, false));
end $$;
-- La clave anterior sigue al control: la pantalla publicada todavía la lee, y una reversión encuentra el mismo valor.
create function public.calidad__trg_interruptor() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  insert into public.configuracion (clave, valor, actualizado_en) values ('lotes_bloquear_no_liberado', to_jsonb(new.calidad_obligatoria), now())
  on conflict (clave) do update set valor = excluded.valor, actualizado_en = now();
  return null;
end $$;
create trigger exi_politica_interruptor after update of calidad_obligatoria on public.exi_politica
  for each row when (old.calidad_obligatoria is distinct from new.calidad_obligatoria) execute function public.calidad__trg_interruptor();

-- ───────── Situación del lote y requisitos sanitarios ─────────

-- Una sola lectura del estado. Rechazado, en reproceso y vencido van primero: no admiten excepción.
create function public.calidad__causa_de(p_estado text, p_vence date) returns text
language sql stable security definer set search_path = public, pg_temp as $$
  select case when p_estado = 'rechazado' then 'rechazado' when p_estado = 'en_reproceso' then 'en reproceso' when p_vence < public.erp__hoy() then 'vencido'
              when p_estado = 'en_produccion' then 'en producción' when p_estado = 'en_analisis' then 'en análisis' when p_estado = 'retenido' then 'retenido' end
$$;
create or replace function public.calidad__causa(p_lote uuid) returns text
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(public.calidad__causa_de(l.estado, l.vence), case when exists (select 1 from public.exi_retenciones r where r.lote_id = l.id and r.resuelto_kg < r.kg) then 'retenido en parte' end)
    from public.lotes_producidos l where l.id = p_lote and l.clase = 'terminado'
$$;

-- Los requisitos para liberar se leen también en la puerta: la cuenta queda por dentro y la consulta de siempre conserva su permiso.
alter function public.requisitos_liberar_base(uuid) rename to calidad__requisitos_base;
alter function public.requisitos_liberar(uuid) rename to calidad__requisitos;
do $requisitos$
declare r record; v text;
begin
  for r in select * from (values
    (1, 'public.calidad__requisitos_base(uuid)', $a$  if not public.es_personal() then raise exception 'Sin permiso.' using errcode = '42501'; end if;
$a$, ''),
    (2, 'public.calidad__requisitos(uuid)', $a$  if not public.es_personal() then raise exception 'Sin permiso.' using errcode = '42501'; end if;
$a$, ''),
    (3, 'public.calidad__requisitos(uuid)', 'public.requisitos_liberar_base(p_lote)', 'public.calidad__requisitos_base(p_lote)')
  ) x (n, funcion, antes, despues) order by n loop
    v := replace(pg_get_functiondef(r.funcion::regprocedure), chr(13), '');
    if (length(v) - length(replace(v, r.antes, ''))) / length(r.antes) <> 1 then raise exception 'Calidad, regla única: la función % no es la esperada (requisitos %): no se cambió nada.', r.funcion, r.n; end if;
    execute replace(v, r.antes, r.despues);
  end loop;
end $requisitos$;
create function public.requisitos_liberar(p_lote uuid) returns table (requisito text, cumple boolean, exige_motivo boolean)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.es_personal() then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  return query select * from public.calidad__requisitos(p_lote);
end $$;

-- Requisitos sanitarios obligatorios sin cumplir: los mismos que exige la liberación (análisis e informes exigidos, valores fuera de límite, rojo fenol, control físico,
-- análisis posterior a un reproceso). No cuentan la clase por tamaño, que es comercial, ni el dictamen del silo de origen, del que se miran sus propios requisitos. Null: ninguno.
-- La inspección del camión y los documentos de carga tienen su propio control y ninguna excepción de Calidad los toca.
create function public.calidad__sanitario(p_lote uuid) returns text
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v text[]; o record; v_causa text; v_de text;
begin
  select coalesce(array_agg(x.requisito), '{}') into v from public.calidad__requisitos(p_lote) x
   where not x.cumple and x.requisito !~ '^(Lotes? de silo de origen|Composición por tamaño)';
  if (select presentacion from public.lotes_producidos where id = p_lote) <> 'granel' then
    for o in select l.id, l.codigo, l.estado, l.vence from public.lotes_producidos l where l.id = any (public.origenes_silo_ids(p_lote)) order by l.codigo loop
      v_causa := public.calidad__causa_de(o.estado, o.vence);
      v_de := case when v_causa is not null and not public.calidad__admite_excepcion(v_causa) then 'está ' || v_causa else public.calidad__sanitario(o.id) end;
      if v_de is not null then v := v || ('lote de origen ' || o.codigo || ': ' || v_de); end if;
    end loop;
  end if;
  return nullif(array_to_string(v, '; '), '');
end $$;

-- ───────── La excepción: 24 horas, solo por falta de dictamen ─────────

-- Se mira la hora real, no la del inicio de la operación: una carga que esperó no usa una excepción ya vencida. La que ya amparó la salida sigue explicándola,
-- también en los camiones que reciben esa carga en el transbordo, mientras el lote siga en la misma situación.
create or replace function public.calidad__excepcion(p_asignacion uuid, p_nota uuid, p_lote uuid) returns uuid
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare x public.calidad_excepciones; v_causa text := public.calidad__causa(p_lote);
begin
  for x in select e.* from public.calidad_excepciones e
            where e.lote_id = p_lote and e.estado = 'otorgada' and (e.asignacion_id = p_asignacion or e.nota_id = p_nota
                  or (e.usada_en is not null and e.causa = v_causa and exists (select 1 from public.asignaciones a join public.asignaciones de on de.mision_id = a.mision_id and coalesce(de.tramo, 1) = 1
                                                                                where a.id = p_asignacion and a.tramo > 1 and de.id = e.asignacion_id)))
            order by e.decidida_en desc loop
    if x.usada_en is not null then return x.id; end if;
    if least(x.vence_en, x.decidida_en + interval '24 hours') > clock_timestamp() and x.causa = v_causa and public.calidad__admite_excepcion(v_causa)
       -- Con el control apagado la venta local sigue como siempre: lo no liberado no se carga ni sale, tampoco con excepción.
       and (x.nota_id is null or public.exi_calidad_obligatoria()) and public.calidad__sanitario(p_lote) is null then return x.id; end if;
  end loop;
  return null;
end $$;

-- ───────── La regla única ─────────

-- p_causa: lo que se observó en la carga cuando no se lee del lote (sin lote de inventario, sin lotes registrados, parte retenida ya cargada).
-- impide: ese lote no se carga ni sale. Rechazado y en reproceso, siempre. Lo demás sin liberar: siempre en la venta local; en el camión, con «Calidad obligatoria» encendida.
-- Una excepción vigente de Gerencia levanta el impedimento solo en ese viaje o nota y ese lote.
create function public.calidad__decide(p_asignacion uuid, p_nota uuid, p_lote uuid, p_causa text default null)
returns table (causa text, admite_excepcion boolean, excepcion_id uuid, impide boolean, motivo text)
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v_san text;
begin
  causa := coalesce(public.calidad__causa(p_lote), p_causa); admite_excepcion := false; impide := false;
  if causa is null then return next; return; end if;
  if public.calidad__admite_excepcion(causa) then
    v_san := public.calidad__sanitario(p_lote); admite_excepcion := v_san is null;
    excepcion_id := public.calidad__excepcion(p_asignacion, p_nota, p_lote);
  end if;
  impide := excepcion_id is null and (p_nota is not null or public.exi_calidad_obligatoria()
    -- En el transbordo la carga ya salió de la planta: el conteo del operador sigue el interruptor.
    or (causa in ('rechazado', 'en reproceso') and not exists (select 1 from public.asignaciones a where a.id = p_asignacion and a.tramo > 1)));
  motivo := case when excepcion_id is not null then 'Va con excepción de Gerencia' when v_san is not null then 'Falta un requisito sanitario obligatorio: ' || v_san
                 when admite_excepcion then 'Falta el dictamen de Calidad' when causa in ('rechazado', 'en reproceso', 'vencido', 'en producción') then 'Está ' || causa || ': no admite excepción'
                 else 'Almacén debe registrar el lote de inventario' end;
  return next;
end $$;

create or replace function public.exi__salida_pendientes(p_asignacion uuid) returns text[]
language sql stable security definer set search_path = public as $$
  select coalesce(array_agg('Calidad: ' || coalesce('lote ' || o.codigo || ' ', '') || o.causa order by o.codigo), '{}')
    from public.exi__salida_observada(p_asignacion, null) o cross join lateral public.calidad__decide(p_asignacion, null, o.lote_id, o.causa) d where d.impide
$$;

-- Corregir a mano el número de un lote cargado pasa por la misma regla que escribirlo.
create trigger cargas_lote_exi_a_mano_cambio before update of lote on public.cargas_lote
  for each row when (new.lote_producido_id is null and new.lote is distinct from old.lote) execute function public.exi__trg_lote_a_mano();

-- ───────── Nadie libera su propia producción ─────────

-- Cómo participó esa persona en la producción o el envasado del lote (y de los lotes de los que salió, si p_con_origen). Null: no participó.
-- Un jefe o trabajador se reconoce por el usuario vinculado en su ficha de Personal. Lo anulado no cuenta; lo recalculado por el sistema, sí.
create function public.calidad__produjo(p_lote uuid, p_usuario uuid, p_con_origen boolean default true) returns text
language sql stable security definer set search_path = public, pg_temp as $$
  with recursive l as (
    select x.id, x.turno_id, x.registrado_por, x.origen, x.lote_origen_id from public.lotes_producidos x where x.id = p_lote and p_usuario is not null
    union
    select x.id, x.turno_id, x.registrado_por, x.origen, x.lote_origen_id from l cross join lateral unnest(public.origenes_silo_ids(l.id)) o join public.lotes_producidos x on x.id = o where p_con_origen
  ), m as (
    select m.registrado_por, m.evento_turno_id, m.envasado_silo_id from l join public.movimientos_lote m on m.lote_id = l.id and m.tipo = 'produccion'
  ), e as (
    select e.turno_id, e.jefe_id, e.registrado_por from m join public.eventos_turno e on e.id = m.evento_turno_id where e.anulado_en is null or e.asiento_estimado
  ), v as (
    select v.jefe_id, v.registrado_por from m join public.envasados_silo v on v.id = m.envasado_silo_id where v.anulado_en is null
  ), t as (
    select t.id, t.jefe_apertura_id, t.jefe_cierre_id from public.turnos_planta t where t.id in (select turno_id from l union select turno_id from e)
  ), w as (select id, jefe_turno_id from public.trabajadores where usuario_id = p_usuario)
  select case
    when exists (select 1 from t join w on w.jefe_turno_id in (t.jefe_apertura_id, t.jefe_cierre_id)) then 'fue jefe del turno que lo produjo'
    when exists (select 1 from (select jefe_id from e union all select jefe_id from v) f join w on w.jefe_turno_id = f.jefe_id) then 'firmó su producción o envasado'
    when exists (select 1 from l where l.registrado_por = p_usuario and l.origen = 'produccion' and l.lote_origen_id is null)
      or exists (select 1 from m where m.registrado_por = p_usuario and m.evento_turno_id is null and m.envasado_silo_id is null)
      or exists (select 1 from e where e.registrado_por = p_usuario) or exists (select 1 from v where v.registrado_por = p_usuario) then 'registró su producción o envasado'
    when exists (select 1 from t join public.turno_personal p on p.turno_id = t.id and p.asistencia <> 'falto' join w on w.id = p.trabajador_id) then 'figura en el personal del turno que lo produjo' end
$$;

-- Quién sí puede, con nombre. p_que: liberar, dictaminar (HIS-EXT) o excepcion.
create function public.calidad__quien_puede(p_lote uuid, p_que text) returns text
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce((select string_agg(q.nombre, ', ' order by q.orden, q.nombre) from (
      select u.nombre || coalesce(' (' || a.cargo || ' de Calidad)', '') as nombre, case a.cargo when 'titular' then 0 when 'suplente' then 1 else 2 end as orden
        from public.usuarios u left join public.calidad_autorizados a on a.usuario_id = u.id and a.retirado_en is null
       where u.activo and u.id is distinct from auth.uid()
         and case p_que when 'excepcion' then 'gerencia' = any (u.perfiles) or exists (select 1 from public.erp_cargos g where g.usuario_id = u.id and g.cargo = 'gerente_general') when 'dictaminar' then a.id is not null else a.cargo is not null end
         and (p_que = 'excepcion' or u.rol = 'administrador' or u.perfiles && array['administrador', 'produccion', 'almacen', 'logistica'])
         and public.calidad__produjo(p_lote, u.id) is null order by 2, 1 limit 4) q),
    case p_que when 'excepcion' then 'otra persona de Gerencia que no haya trabajado en ese lote' when 'dictaminar' then 'otra persona autorizada para Calidad que no haya trabajado en ese lote: la autoriza el administrador'
               else 'otra persona de Producción, Almacén o Logística que no haya trabajado en ese lote' end)
$$;
create function public.calidad__exigir_ajeno(p_lote uuid, p_que text) returns void
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v text := public.calidad__produjo(p_lote, auth.uid());
begin
  if v is null then return; end if;
  raise exception 'Usted % (lote %): nadie % su propia producción. Puede hacerlo %.', v, (select codigo from public.lotes_producidos where id = p_lote),
    case p_que when 'excepcion' then 'autoriza una excepción para' when 'dictaminar' then 'dictamina' else 'libera' end, public.calidad__quien_puede(p_lote, p_que) using errcode = '42501';
end $$;
-- Para avisar en pantalla antes de pulsar: de esos lotes, en cuáles participó quien consulta.
create function public.calidad_mis_lotes(p_lotes uuid[], p_que text default 'liberar') returns table (lote_id uuid, motivo text, quien text)
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if not (public.es_personal() or public.opera_planta()) then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  return query select x.id, x.v, public.calidad__quien_puede(x.id, p_que) from (select u.id, public.calidad__produjo(u.id, auth.uid()) as v from (select distinct unnest(p_lotes[1:300])) u (id)) x where x.v is not null;
end $$;

-- ───────── Antes de designar titular o suplente ─────────

-- Qué le falta a la persona y qué conflicto tendría. Solo informa.
create function public.calidad__avisos_persona(p_usuario uuid) returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  with u as (select u.*, (u.rol = 'administrador' or u.perfiles && array['administrador', 'produccion', 'almacen', 'logistica']) as libera from public.usuarios u where u.id = p_usuario),
  w as (select t.id, t.jefe_turno_id, t.categoria from public.trabajadores t where t.usuario_id = p_usuario),
  lotes as (select count(*) as n from public.lotes_producidos l where l.clase = 'terminado' and l.saldo_kg > 0 and l.estado in ('en_produccion', 'en_analisis', 'retenido') and public.calidad__produjo(l.id, p_usuario) is not null)
  select coalesce(jsonb_agg(jsonb_build_object('tipo', a.tipo, 'texto', a.texto) order by a.orden), '[]') from (
    select 1 as orden, 'falta' as tipo, 'Le falta el perfil de Producción, Almacén o Logística: sin él no puede liberar ni retener lotes.' as texto from u where not coalesce(u.libera, false)
    union all select 2, 'conflicto', 'Está registrado como jefe de turno: no podrá dictaminar los lotes de sus turnos.' from w where w.jefe_turno_id is not null or w.categoria = 'jefe_turno'
    union all select 3, 'conflicto', 'Figuró en el personal de ' || n || ' turno(s) en los últimos 30 días: no podrá dictaminar esos lotes.' from (
      select count(*) as n from public.turno_personal p join w on w.id = p.trabajador_id join public.turnos_planta t on t.id = p.turno_id where p.asistencia <> 'falto' and t.abierto_en > now() - interval '30 days') q where n > 0
    union all select 4, 'conflicto', 'Registró producción o envasado en los últimos 30 días: no podrá dictaminar esos lotes.' from u
      where exists (select 1 from public.eventos_turno e where e.registrado_por = u.id and e.tipo in ('envasado', 'llenado', 'transferencia') and e.anulado_en is null and e.registrado_en > now() - interval '30 days')
         or exists (select 1 from public.envasados_silo v where v.registrado_por = u.id and v.anulado_en is null and v.registrado_en > now() - interval '30 days')
    union all select 5, 'conflicto', 'Hoy hay ' || n || ' lote(s) por dictaminar en los que trabajó: los tendrá que dictaminar otra persona.' from lotes where n > 0
    union all select 6, 'aviso', 'No tiene ficha de Personal con su usuario: si trabaja en un turno, el sistema no podrá reconocerlo.' from u where not exists (select 1 from w)) a
$$;
create function public.calidad_candidatos() returns table (id uuid, nombre text, cargo text, avisos jsonb)
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if not (public.es_administrador() or public.erp_es_gg() or public.tiene_perfil('gerencia')) then return; end if;
  return query select u.id, u.nombre, a.cargo, public.calidad__avisos_persona(u.id)
    from public.usuarios u left join public.calidad_autorizados a on a.usuario_id = u.id and a.retirado_en is null where u.activo order by u.nombre;
end $$;

-- ───────── Permisos ─────────

revoke execute on function public.calidad__trg_interruptor(), public.calidad__causa_de(text, date), public.calidad__requisitos_base(uuid), public.calidad__requisitos(uuid), public.calidad__sanitario(uuid), public.calidad__decide(uuid, uuid, uuid, text),
  public.calidad__produjo(uuid, uuid, boolean), public.calidad__quien_puede(uuid, text), public.calidad__exigir_ajeno(uuid, text), public.calidad__avisos_persona(uuid) from public, anon, authenticated;
revoke execute on function public.requisitos_liberar(uuid), public.calidad_mis_lotes(uuid[], text), public.calidad_candidatos() from public, anon;
grant execute on function public.requisitos_liberar(uuid), public.calidad_mis_lotes(uuid[], text), public.calidad_candidatos() to authenticated;

-- ───────── Funciones existentes ─────────

do $parche$
declare r record; v text;
begin
  for r in select * from (values
    -- Existencias, reservas y venta local leen el estado con las mismas palabras.
    (1, 'public.exi__lotes(uuid[])', $a$case when l.estado = 'retenido' then 'Retenido' when l.estado = 'en_analisis' then 'En análisis'
                when l.estado = 'en_produccion' then 'En producción' when l.estado = 'en_reproceso' then 'En reproceso' when l.estado <> 'liberado' then 'Rechazado'
                when l.vence < public.erp__hoy() then 'Vencido' end as impedimento$a$,
      $a$(select upper(left(q.causa, 1)) || substr(q.causa, 2) from (select public.calidad__causa_de(l.estado, l.vence) as causa) q) as impedimento$a$),
    (2, 'public.cargar_lote_producido(uuid, uuid, numeric)', $a$  v_problema text;
$a$, $a$  v_problema text;
  v_impide boolean;
$a$),
    (3, 'public.cargar_lote_producido(uuid, uuid, numeric)', $a$  v_problema := case
    when l.estado <> 'liberado' and l.vence is not null and l.vence < v_hoy then 'no liberado y vencido'
    when l.estado <> 'liberado' then case l.estado when 'retenido' then 'retenido' when 'en_analisis' then 'en análisis' when 'rechazado' then 'rechazado' when 'en_reproceso' then 'en reproceso' else 'en producción' end
    when l.vence is not null and l.vence < v_hoy then 'vencido'
  end;
$a$, $a$  -- La parte retenida de un lote liberado se mide en kilos al registrar el movimiento.
  select case when d.causa <> 'retenido en parte' then d.causa end, d.impide into v_problema, v_impide from public.calidad__decide(p_asignacion, null, p_lote) d;
$a$),
    (4, 'public.cargar_lote_producido(uuid, uuid, numeric)', $a$  if v_problema is not null and public.lotes_bloquear_no_liberado() then
    raise exception 'El lote % está % y el bloqueo está activo: no se puede cargar.', l.codigo, v_problema;$a$, $a$  if v_problema is not null and v_impide then
    raise exception 'El lote % está % y Calidad no lo liberó: no se puede cargar.', l.codigo, v_problema;$a$),
    (5, 'public.exi__trg_antes_carga()', $a$v_exc uuid;$a$, $a$v_exc uuid; v_dec record;$a$),
    (6, 'public.exi__trg_antes_carga()', $a$  v_exc := public.calidad__excepcion(new.asignacion_id, new.nota_venta_id, new.lote_id);$a$, $a$  select * into v_dec from public.calidad__decide(new.asignacion_id, new.nota_venta_id, new.lote_id); v_exc := v_dec.excepcion_id;$a$),
    (7, 'public.exi__trg_antes_carga()', $a$v_x_calidad > 0 and public.exi_calidad_obligatoria();$a$, $a$v_x_calidad > 0 and v_dec.impide;$a$),
    (8, 'public.exi__trg_lote_a_mano()', $a$declare e record;$a$, $a$declare e record; d record;$a$),
    (9, 'public.exi__trg_lote_a_mano()', $a$  if public.exi_calidad_obligatoria() then raise$a$, $a$  select * into d from public.calidad__decide(new.asignacion_id, null, e.lote_id);
  if d.impide then raise$a$),
    (10, 'public.exi__trg_lote_a_mano()', $a$accion, kg) values (e.lote_id, public.exi__pedido_de_asignacion(new.asignacion_id), 'carga_sobre_retenido', coalesce(new.kg, 0));$a$,
      $a$accion, kg, motivo) values (e.lote_id, public.exi__pedido_de_asignacion(new.asignacion_id), 'carga_sobre_retenido', coalesce(new.kg, 0), (select 'Con la excepción ' || x.numero from public.calidad_excepciones x where x.id = d.excepcion_id));$a$),
    (11, 'public.exi__trg_salida()', $a$
     where not (public.exi_calidad_obligatoria() and public.calidad__excepcion(null, new.id, o.lote_id) is not null);$a$, $a$
     cross join lateral public.calidad__decide(null, new.id, o.lote_id, o.causa) d where d.impide;$a$),
    (12, 'public.exi__trg_salida()', $a$if public.calidad__excepcion(new.id, null, r.lote_id) is null and public.exi_calidad_obligatoria() and j$a$, $a$if (select d.impide from public.calidad__decide(new.id, null, r.lote_id, r.causa) d) and j$a$),
    (13, 'public.calidad__usar_excepcion(uuid, uuid, uuid)', $a$v_id is null or (p_nota is not null and not public.exi_calidad_obligatoria())$a$, $a$v_id is null$a$),
    (14, 'public.vl__lotes_nota(uuid, uuid[])', $a$(select public.exi_calidad_obligatoria() and public.calidad__excepcion(null, p_nota, l.id) is not null as ok)$a$, $a$(select d.excepcion_id is not null as ok from public.calidad__decide(null, p_nota, l.id) d)$a$),
    (15, 'public.calidad_lotes_por_cargar(uuid, uuid)', $a$declare v_obligatoria boolean := public.exi_calidad_obligatoria();
begin$a$, $a$declare
begin$a$),
    (16, 'public.calidad_lotes_por_cargar(uuid, uuid)', $a$public.calidad__admite_excepcion(y.causa), y.exc,
         case when y.causa in ('rechazado', 'en reproceso') then true when p_nota is null and not v_obligatoria then false else not v_obligatoria or coalesce(y.exc ->> 'estado', '') <> 'otorgada' end, y.cargado$a$,
      $a$d.admite_excepcion, y.exc,
         -- De un lote retenido en parte, lo liberado sí se carga.
         d.impide and not (y.causa = 'retenido en parte' and exists (select 1 from public.exi__lotes(array[y.id]) e where e.retenido_kg < e.saldo_kg)), y.cargado$a$),
    (17, 'public.calidad_lotes_por_cargar(uuid, uuid)', $a$ y
   where y.causa is not null$a$, $a$ y cross join lateral public.calidad__decide(p_asignacion, p_nota, y.id) d
   where y.causa is not null$a$),
    (18, 'public.calidad_antes_de_salir(uuid[], uuid[])', $a$declare v_obligatoria boolean := public.exi_calidad_obligatoria();
begin$a$, $a$declare
begin$a$),
    (19, 'public.calidad_antes_de_salir(uuid[], uuid[])', $a$public.calidad__admite_excepcion(public.calidad__causa(o.lote_id)), e.exc,
         case when v.nota is null and not v_obligatoria then false else not v_obligatoria or coalesce(e.exc ->> 'estado', '') <> 'otorgada' end$a$, $a$d.admite_excepcion, e.exc, d.impide$a$),
    (20, 'public.calidad_antes_de_salir(uuid[], uuid[])', $a$o.lote_id) as exc) e
$a$, $a$o.lote_id) as exc) e
    cross join lateral public.calidad__decide(v.asig, v.nota, o.lote_id, o.causa) d
$a$),
    -- Excepción: requisitos sanitarios, 24 horas y nadie autoriza la de su propia producción.
    (21, 'public.calidad_excepcion_pedir(uuid, uuid, uuid, text)', $a$no admite excepción.', v_cod, v_causa; end if;
$a$, $a$no admite excepción.', v_cod, v_causa; end if;
  if public.calidad__sanitario(p_lote) is not null then raise exception 'El lote % no admite excepción: falta un requisito sanitario obligatorio (%). La excepción solo cubre la falta de dictamen.', v_cod, public.calidad__sanitario(p_lote); end if;
  if p_nota is not null and not public.exi_calidad_obligatoria() then raise exception 'Con «Calidad obligatoria» apagada la venta local no usa excepciones: lo no liberado no se carga ni sale.'; end if;
$a$),
    (22, 'public.calidad_excepcion_decidir(uuid, boolean, jsonb)', $a$  if v_vence > now() + interval '7 days' then raise exception 'La excepción vale siete días como máximo.'; end if;
$a$, $a$  if v_vence > now() + interval '24 hours' then raise exception 'La excepción vale 24 horas como máximo.'; end if;
  perform public.calidad__exigir_ajeno(x.lote_id, 'excepcion');
$a$),
    (23, 'public.calidad_excepcion_decidir(uuid, boolean, jsonb)', $a$rechácela y que la pidan de nuevo.', x.lote, x.causa, coalesce(v_causa, 'está liberado'); end if;
$a$, $a$rechácela y que la pidan de nuevo.', x.lote, x.causa, coalesce(v_causa, 'está liberado'); end if;
  if public.calidad__sanitario(x.lote_id) is not null then raise exception 'El lote % no admite excepción: falta un requisito sanitario obligatorio (%). La excepción solo cubre la falta de dictamen.', x.lote, public.calidad__sanitario(x.lote_id); end if;
$a$),
    (24, 'public.calidad__excepcion_fija()', $a$  return new;$a$, $a$  if new.estado = 'otorgada' and old.estado = 'solicitada' and new.vence_en > new.decidida_en + interval '24 hours' then raise exception 'La excepción vale 24 horas como máximo.'; end if;
  return new;$a$),
    (25, 'public.calidad_excepciones_lista()', $a$x.estado = 'otorgada' and x.vence_en <= now() then$a$, $a$x.estado = 'otorgada' and least(x.vence_en, x.decidida_en + interval '24 hours') <= now() then$a$),
    (26, 'public.calidad_excepciones_lista()', $a$x.evidencia, x.vence_en,$a$, $a$x.evidencia, least(x.vence_en, x.decidida_en + interval '24 hours'),$a$),
    (27, 'public.calidad__excepcion_json(uuid, uuid, uuid)', $a$'vence_en', x.vence_en$a$, $a$'vence_en', least(x.vence_en, x.decidida_en + interval '24 hours')$a$),
    -- Todos los caminos que dejan un lote, o una parte, liberado.
    (28, 'public.decidir_lote(uuid, text, text, text)', $a$  elsif p_decision = 'liberar' then
$a$, $a$  elsif p_decision = 'liberar' then
    perform public.calidad__exigir_ajeno(p_lote, 'liberar');
$a$),
    (29, 'public.his_ext_dictaminar(uuid, uuid, text, text)', $a$then return jsonb_build_object('estado', 'repetido'); end if;
$a$, $a$then return jsonb_build_object('estado', 'repetido'); end if;
  perform public.calidad__exigir_ajeno(l.id, 'dictaminar');
$a$),
    (30, 'public.exi_retencion_decidir(uuid, text, numeric, text)', $a$  if p_decision = 'liberar' then
$a$, $a$  if p_decision = 'liberar' then
    perform public.calidad__exigir_ajeno(l.id, 'liberar');
$a$),
    -- La prueba «Adecuado» de quien produjo el lote levanta la retención, pero no lo devuelve a liberado: vuelve a análisis y lo libera otra persona.
    (31, 'public.registrar_rojo_fenol(uuid, text, text[], text)', $a$and (select kg > 0 from public.lote_agregado_tras_liberar(p_lote)) then$a$, $a$and ((select kg > 0 from public.lote_agregado_tras_liberar(p_lote)) or public.calidad__produjo(p_lote, auth.uid()) is not null) then$a$),
    -- Los sacos heredan el dictamen de su silo, salvo que lo haya dado quien los envasó: entonces los libera otra persona.
    (32, 'public.sincronizar_sacos_silo(uuid)', $a$  perform public.cambiar_estado_lote(p_lote, 'liberado',
$a$, $a$  if exists (select 1 from unnest(v_origenes) o
              cross join lateral (select c.registrado_por from public.cambios_estado_lote c where c.lote_id = o and c.estado_nuevo = 'liberado' and not c.automatico order by c.creado_en desc limit 1) c
              where public.calidad__produjo(p_lote, c.registrado_por, false) is not null) then return null; end if;
  perform public.cambiar_estado_lote(p_lote, 'liberado',
$a$),
    -- El cambio se anota antes de aplicarlo: los sacos necesitan saber quién acaba de liberar su silo.
    (33, 'public.cambiar_estado_lote(uuid, text, text, boolean)', $a$  update public.lotes_producidos set estado = p_nuevo where id = p_lote;
  insert into public.cambios_estado_lote (lote_id, estado_anterior, estado_nuevo, motivo, automatico)
  values (p_lote, v_anterior, p_nuevo, p_motivo, p_automatico);
$a$, $a$  insert into public.cambios_estado_lote (lote_id, estado_anterior, estado_nuevo, motivo, automatico)
  values (p_lote, v_anterior, p_nuevo, p_motivo, p_automatico);
  update public.lotes_producidos set estado = p_nuevo where id = p_lote;
$a$),
    -- «Inventario inicial» nace liberado: no sirve para dar de alta la producción propia de ese día.
    (34, 'public.registrar_lote_producido(jsonb)', $a$  insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, nave, estado, origen,
$a$, $a$  if v_inicial and exists (select 1 from public.lotes_producidos x where x.producto_id = v_producto and x.fecha_produccion = v_fecha and x.origen = 'produccion' and public.calidad__produjo(x.id, auth.uid()) is not null) then
    raise exception 'Usted trabajó en la producción de ese producto de ese día: no la registre como inventario inicial, que nace liberado. Regístrela como producción y la libera otra persona.' using errcode = '42501';
  end if;
  insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, nave, estado, origen,
$a$),
    -- Comprobación previa: ya no hay otro interruptor que avisar; sí quién dictaminaría y los jefes que el sistema no puede reconocer.
    (35, 'public.calidad_activacion()', $a$      || case when public.lotes_bloquear_no_liberado() then jsonb_build_array(jsonb_build_object('ok', false, 'exige', false, 'texto', 'El interruptor anterior de bloqueo de lotes está encendido: ya impide cargar y no admite excepciones en camiones.')) else '[]' end);$a$,
      $a$      || coalesce((select jsonb_agg(jsonb_build_object('ok', false, 'exige', false, 'texto', initcap(a.cargo) || ', ' || u.nombre || ': ' || (w ->> 'texto')) order by a.cargo desc)
                     from public.calidad_autorizados a join public.usuarios u on u.id = a.usuario_id cross join lateral jsonb_array_elements(public.calidad__avisos_persona(u.id)) w
                    where a.cargo is not null and a.retirado_en is null and w ->> 'tipo' <> 'aviso'), '[]')
      || (select case when count(*) = 0 then '[]'::jsonb else jsonb_build_array(jsonb_build_object('ok', false, 'exige', false, 'texto', count(*) || ' jefe(s) de turno sin usuario vinculado en Personal: si también dictaminan, el sistema no puede impedir que liberen su producción.')) end
            from public.jefes_turno j where j.activo and not exists (select 1 from public.trabajadores t where t.jefe_turno_id = j.id and t.usuario_id is not null)));$a$),
    (36, 'public.calidad_activacion()', $a$'interruptor_anterior', public.lotes_bloquear_no_liberado()$a$, $a$'interruptor_anterior', false$a$),
    (37, 'public.calidad_activacion()', $a$and public.calidad__excepcion(a.id, null, o.lote_id) is null) x$a$, $a$and (select d.excepcion_id is null from public.calidad__decide(a.id, null, o.lote_id, o.causa) d)) x$a$)
  ) x (n, funcion, antes, despues) order by n loop
    -- En producción algunas funciones tienen fines de línea de Windows: se quitan antes de buscar.
    v := replace(pg_get_functiondef(r.funcion::regprocedure), chr(13), '');
    if (length(v) - length(replace(v, r.antes, ''))) / length(r.antes) <> 1 then raise exception 'Calidad, regla única: la función % no es la esperada (parche %): no se cambió nada.', r.funcion, r.n; end if;
    execute replace(v, r.antes, r.despues);
  end loop;
end $parche$;

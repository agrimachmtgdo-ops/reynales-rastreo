-- Nadie libera su propia producción, tampoco cuando falta vincular un usuario; y el inventario inicial necesita respaldo de Calidad.
-- 1. Si el sistema no puede comprobar que alguien es ajeno al lote, no lo deja liberar, dictaminar ni autorizar una excepción: lo hace otra
--    persona o se completa la ficha. Antes, quien no tenía ficha de Personal pasaba como ajeno.
-- 2. Nadie cambia su propia vinculación ni se retira del personal de un turno ya entregado.
-- 3. Un lote de inventario inicial entra en análisis y lo libera una persona autorizada para Calidad que no sea quien lo registró.
-- No cambia lotes, dictámenes ni fichas existentes.
-- Reversión: supabase/revertir/20280829000200_produccion_propia_sin_vinculo.sql

-- Por qué no se puede comprobar que alguien es ajeno a un lote. Completa la frase «Usted …». Nulo: no hay duda.
create function public.calidad__sin_comprobar(p_lote uuid, p_usuario uuid, p_con_origen boolean default true) returns text
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  with recursive l as (
    select x.id, x.turno_id from public.lotes_producidos x where x.id = p_lote and p_usuario is not null
    union
    select x.id, x.turno_id from l cross join lateral unnest(public.origenes_silo_ids(l.id)) o join public.lotes_producidos x on x.id = o where p_con_origen
  ), m as (
    select m.evento_turno_id, m.envasado_silo_id from l join public.movimientos_lote m on m.lote_id = l.id and m.tipo = 'produccion'
  ), e as (
    select e.turno_id, e.jefe_id from m join public.eventos_turno e on e.id = m.evento_turno_id where e.anulado_en is null or e.asiento_estimado
  ), t as (
    select t.id, t.fecha, t.jefe_apertura_id, t.jefe_cierre_id from public.turnos_planta t where t.id in (select turno_id from l union select turno_id from e)
  ), f as (
    select distinct j.id, j.nombre, w.id as ficha, w.usuario_id from (
      select jefe_apertura_id as id from t union select jefe_cierre_id from t union select jefe_id from e
      union select v.jefe_id from m join public.envasados_silo v on v.id = m.envasado_silo_id where v.anulado_en is null) q
      join public.jefes_turno j on j.id = q.id left join public.trabajadores w on w.jefe_turno_id = j.id
  ), yo as (select * from public.trabajadores where usuario_id = p_usuario),
  vacio as (select min(t.fecha) as fecha from t where not exists (select 1 from public.turno_personal p where p.turno_id = t.id)),
  otros as (select count(*) as n from (select w.id from f join public.trabajadores w on w.id = f.ficha where w.usuario_id is null
                                       union select w.id from t join public.turno_personal p on p.turno_id = t.id and p.asistencia <> 'falto' join public.trabajadores w on w.id = p.trabajador_id where w.usuario_id is null) z)
  select case
    -- El PIN de jefe de una persona que nadie identificó puede ser de cualquiera que no tenga el suyo.
    when exists (select 1 from f where ficha is null) and not exists (select 1 from yo where jefe_turno_id is not null)
      then 'no se puede descartar como quien lo produjo, porque el PIN de jefe de turno «' || (select nombre from f where ficha is null order by nombre limit 1) || '» no está vinculado a una ficha de Personal'
    when not exists (select 1 from yo) and (select n from otros) > 0
      then 'no tiene ficha de Personal con su usuario, y en ese lote trabajaron ' || (select n from otros) || ' persona(s) sin usuario vinculado'
    when not exists (select 1 from yo) and (select fecha from vacio) is not null
      then 'no tiene ficha de Personal con su usuario, y el turno del ' || (select to_char(fecha, 'DD/MM/YYYY') from vacio) || ' no tiene anotado su personal'
    when exists (select 1 from yo where jefe_turno_id is not null or categoria in ('jefe_turno', 'operario') or area = 'planta') and (select fecha from vacio) is not null
      then 'trabaja en planta y el turno del ' || (select to_char(fecha, 'DD/MM/YYYY') from vacio) || ' no tiene anotado su personal' end
$$;

-- Todo lo que impide a una persona dar su visto a un lote: participó, no se puede comprobar que no, o es inventario inicial y no es de Calidad.
create function public.calidad__impedido(p_lote uuid, p_usuario uuid, p_que text default 'liberar', p_con_origen boolean default true) returns text
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select coalesce(public.calidad__produjo(p_lote, p_usuario, p_con_origen), public.calidad__sin_comprobar(p_lote, p_usuario, p_con_origen),
    (select case when l.registrado_por = p_usuario then 'registró ese inventario inicial'
                 when p_que = 'liberar' and not exists (select 1 from public.calidad_autorizados a join public.usuarios u on u.id = a.usuario_id where a.usuario_id = p_usuario and a.retirado_en is null and u.activo)
                 then 'no está autorizado para Calidad, y el inventario inicial necesita su respaldo' end
       from public.lotes_producidos l where l.id = p_lote and l.origen = 'inventario_inicial'))
$$;

create or replace function public.calidad__exigir_ajeno(p_lote uuid, p_que text) returns void
language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare v text := public.calidad__produjo(p_lote, auth.uid()); v_cod text := (select codigo from public.lotes_producidos where id = p_lote);
begin
  if v is not null then
    raise exception 'Usted % (lote %): nadie % su propia producción. Puede hacerlo %.', v, v_cod,
      case p_que when 'excepcion' then 'autoriza una excepción para' when 'dictaminar' then 'dictamina' else 'libera' end, public.calidad__quien_puede(p_lote, p_que) using errcode = '42501';
  end if;
  v := public.calidad__impedido(p_lote, auth.uid(), p_que);
  if v is not null then
    raise exception 'Usted % (lote %). Puede hacerlo %.%', v, v_cod, public.calidad__quien_puede(p_lote, p_que),
      case when public.calidad__sin_comprobar(p_lote, auth.uid()) is not null then ' Para corregirlo, otra persona completa la vinculación en Catálogos › Personal o el personal del turno.' else '' end using errcode = '42501';
  end if;
end $$;

-- Quién no está identificado, para completar las fichas antes de que haga falta.
create function public.calidad__sin_vincular() returns jsonb
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  with q as (
    select 1 as orden, 'Jefe(s) de turno sin ficha o sin usuario: ' as titulo, '. Nadie sin PIN vinculado podrá liberar los lotes de sus turnos si falta la ficha.' as efecto, j.nombre
      from public.jefes_turno j where j.activo and not exists (select 1 from public.trabajadores t where t.jefe_turno_id = j.id and t.usuario_id is not null)
    union all select 2, 'Usuario(s) que liberan o autorizan sin ficha de Personal: ', '. No podrán liberar, dictaminar ni autorizar lotes de turnos hasta que otra persona cree su ficha.', u.nombre
      from public.usuarios u where u.activo and (u.rol = 'administrador' or u.perfiles && array['administrador', 'produccion', 'almacen', 'logistica', 'gerencia']) and not exists (select 1 from public.trabajadores t where t.usuario_id = u.id)
    union all select 3, 'Personal de planta sin usuario: ', '. No entra al sistema; si alguno recibe un usuario, vincúlelo a su ficha.', t.nombre
      from public.trabajadores t where t.activo and t.usuario_id is null and (t.area = 'planta' or t.categoria in ('jefe_turno', 'operario')))
  select coalesce(jsonb_agg(jsonb_build_object('ok', z.orden = 3, 'exige', false, 'texto', z.titulo || z.nombres || z.efecto) order by z.orden), '[]')
    from (select orden, titulo, efecto, string_agg(nombre, ', ' order by nombre) as nombres from q group by 1, 2, 3) z
$$;

-- La vinculación decide quién puede liberar: la de uno la cambia otra persona.
create function public.trg_vinculo_ajeno() returns trigger
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
begin
  if tg_table_name = 'turno_personal' then
    if exists (select 1 from public.trabajadores w where w.id = old.trabajador_id and w.usuario_id = auth.uid()) and old.asistencia <> 'falto'
       and exists (select 1 from public.turnos_planta t where t.id = old.turno_id and t.estado <> 'abierto')
       and not exists (select 1 from public.turno_personal p where p.turno_id = old.turno_id and p.trabajador_id = old.trabajador_id and p.asistencia <> 'falto') then
      raise exception 'Usted figura en el personal de ese turno: si no trabajó en él, lo corrige otra persona.' using errcode = '42501';
    end if;
    return null;
  end if;
  if tg_op = 'DELETE' then
    if old.usuario_id = auth.uid() then raise exception 'Su propia ficha de Personal la retira otra persona.' using errcode = '42501'; end if;
    return old;
  end if;
  if (tg_op = 'INSERT' and new.usuario_id = auth.uid())
     or (tg_op = 'UPDATE' and auth.uid() in (old.usuario_id, new.usuario_id) and (old.usuario_id is distinct from new.usuario_id or old.jefe_turno_id is distinct from new.jefe_turno_id)) then
    raise exception 'La vinculación de su propio usuario o PIN en Personal la hace otra persona: decide qué lotes puede liberar.' using errcode = '42501';
  end if;
  return new;
end $$;
create trigger trabajadores_vinculo_ajeno before insert or update or delete on public.trabajadores for each row execute function public.trg_vinculo_ajeno();
create constraint trigger turno_personal_propio after delete or update on public.turno_personal deferrable initially deferred for each row execute function public.trg_vinculo_ajeno();

do $parche$
declare r record; v text;
begin
  for r in select * from (values
    (1, 'public.calidad__quien_puede(uuid, text)', $a$public.calidad__produjo(p_lote, u.id) is null$a$, $a$public.calidad__impedido(p_lote, u.id, p_que) is null$a$),
    (2, 'public.calidad_mis_lotes(uuid[], text)', $a$public.calidad__produjo(u.id, auth.uid()) as v$a$, $a$public.calidad__impedido(u.id, auth.uid(), p_que) as v$a$),
    (3, 'public.sincronizar_sacos_silo(uuid)', $a$public.calidad__produjo(p_lote, c.registrado_por, false) is not null$a$, $a$public.calidad__impedido(p_lote, c.registrado_por, 'liberar', false) is not null$a$),
    (4, 'public.registrar_rojo_fenol(uuid, text, text[], text)', $a$public.calidad__produjo(p_lote, auth.uid()) is not null$a$, $a$public.calidad__impedido(p_lote, auth.uid()) is not null$a$),
    (5, 'public.calidad__avisos_persona(uuid)', $a$select 6, 'aviso', 'No tiene ficha de Personal con su usuario: si trabaja en un turno, el sistema no podrá reconocerlo.'$a$,
        $a$select 6, 'conflicto', 'No tiene ficha de Personal con su usuario: no podrá dictaminar lotes de turnos hasta que otra persona la cree y la vincule.'$a$),
    (6, 'public.calidad_activacion()', $a$      || (select case when count(*) = 0 then '[]'::jsonb else jsonb_build_array(jsonb_build_object('ok', false, 'exige', false, 'texto', count(*) || ' jefe(s) de turno sin usuario vinculado en Personal: si también dictaminan, el sistema no puede impedir que liberen su producción.')) end
            from public.jefes_turno j where j.activo and not exists (select 1 from public.trabajadores t where t.jefe_turno_id = j.id and t.usuario_id is not null)));$a$, $a$      || public.calidad__sin_vincular());$a$),
    (7, 'public.registrar_lote_producido(jsonb)', $a$no la registre como inventario inicial, que nace liberado. Regístrela como producción$a$, $a$no la registre como inventario inicial. Regístrela como producción$a$),
    (8, 'public.registrar_lote_producido(jsonb)', $a$case when v_inicial then 'liberado' else 'en_produccion' end$a$, $a$case when v_inicial then 'en_analisis' else 'en_produccion' end$a$),
    (10, 'public.calidad__quien_puede(uuid, text)', $a$               else 'otra persona de Producción, Almacén o Logística que no haya trabajado en ese lote' end)$a$, $a$               else case when exists (select 1 from public.lotes_producidos where id = p_lote and origen = 'inventario_inicial') then 'otra persona autorizada para Calidad que no lo haya registrado: la autoriza el administrador'
                         else 'otra persona de Producción, Almacén o Logística que no haya trabajado en ese lote' end end)$a$),
    (9, 'public.registrar_lote_apertura(jsonb)', $a$v_dia, 'granel', 'liberado', 'inventario_inicial'$a$, $a$v_dia, 'granel', 'en_analisis', 'inventario_inicial'$a$)
  ) x (n, funcion, antes, despues) order by n loop
    v := replace(pg_get_functiondef(r.funcion::regprocedure), chr(13), ''); r.antes := replace(r.antes, chr(13), ''); r.despues := replace(r.despues, chr(13), '');
    if (length(v) - length(replace(v, r.antes, ''))) / length(r.antes) <> 1 then raise exception 'No se encontró una sola vez el texto % por cambiar en %.', r.n, r.funcion; end if;
    execute replace(v, r.antes, r.despues);
  end loop;
end $parche$;

revoke all on function public.calidad__sin_comprobar(uuid, uuid, boolean), public.calidad__impedido(uuid, uuid, text, boolean), public.calidad__sin_vincular(), public.trg_vinculo_ajeno() from public, anon, authenticated;

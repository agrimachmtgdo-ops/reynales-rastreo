-- Revisión y aprobación de turnos de harina integral (HISE). Instrucción de Gerencia del 25/12/2026.
--
-- Qué agrega:
--   1. consumo_determinaciones: cómo se conoce cada cantidad consumida (pesada, por sacos, por big bags, estimada o sin
--      respaldo). No cambia kilos.
--   2. turno_revision_avances: avances de la revisión (borrador de HIS-EXT, seguimiento de cada observación, dato sin
--      respaldo). No mueven inventario y no se borran: queda el historial.
--   3. his_ext_declaracion_previa y declarar_his_ext_turno: ver el recálculo y los movimientos exactos, y después declararlos.
--      Usan el mismo registro y la misma constancia de siempre, con los mismos permisos y plazos.
--   4. turno_revision_ver: lectura de todo lo que muestra el formulario.
--   5. his_ext_conciliacion: los turnos que esperan declaración frente a los saldos de HIS-EXT y de soya.
--   6. revision__silos_excedidos: silos que llenó el turno y que en libros superan su capacidad.
--
-- Qué cambia: alertas_rojas_turno_interna, solo en turnos donde HIS-EXT se declara (his_ext_por_registro).
--   · Con HIS-EXT por declarar, las demás alertas (horómetro, OEE) también se muestran; antes quedaban ocultas.
--   · Un consumo marcado «sin respaldo» impide aprobar.
--   · El balance descuenta la pérdida que ya prevé el rendimiento teórico: antes la contaba como diferencia.
--   Los turnos anteriores y las otras líneas conservan esas reglas.
--   · his_ext_disponible_turno: el pendiente de un turno ya no cambia porque otro declare sobre el mismo saldo.
--   · En toda línea de harina con producción estimada, un silo sobre su capacidad exige una justificación escrita para
--     aprobar. No impide registrar ni cerrar, no ajusta existencias y vale igual para regularizar turnos anteriores.
--
-- Qué NO cambia: permisos, plazos, capacidades, rendimientos, horómetros, reparto por hora, extrusión continua, turnos,
-- lotes ni saldos existentes.
-- Reversión: supabase/revertir/20280716000100_revision_turno_hise.sql

-- ───────────── 1 · Cómo se conoce cada cantidad ─────────────
create table public.consumo_determinaciones (
  id bigint generated always as identity primary key,
  evento_id uuid not null references public.eventos_turno (id),
  metodo text not null check (metodo in ('pesado', 'sacos', 'big_bags', 'estimado', 'sin_respaldo')),
  unidades numeric(8,2) check (unidades > 0),
  peso_unidad_kg numeric(8,1) check (peso_unidad_kg > 0),
  fundamento text check (length(btrim(fundamento)) between 3 and 300),
  registrado_por uuid default auth.uid() references public.usuarios (id) on delete set null,
  registrado_en timestamptz not null default clock_timestamp(),
  constraint consumo_determinaciones_unidades check ((metodo in ('sacos', 'big_bags')) = (unidades is not null) and (unidades is null) = (peso_unidad_kg is null)),
  constraint consumo_determinaciones_fundamento check (metodo not in ('estimado', 'sin_respaldo') or length(btrim(coalesce(fundamento, ''))) >= 10)
);
create index consumo_determinaciones_evento on public.consumo_determinaciones (evento_id, id desc);
create index consumo_determinaciones_por on public.consumo_determinaciones (registrado_por);
comment on table public.consumo_determinaciones is 'Cómo se conoce la cantidad de cada consumo de un turno. Vale la última fila; las anteriores son su historial.';

-- ───────────── 2 · Avances de la revisión ─────────────
create table public.turno_revision_avances (
  id uuid primary key,
  turno_id uuid not null references public.turnos_planta (id),
  clave text not null check (length(clave) between 2 and 80),
  estado text not null check (estado in ('borrador', 'en_gestion', 'sin_respaldo', 'justificado', 'declarado')),
  responsable text check (length(btrim(responsable)) between 2 and 80),
  nota text check (length(btrim(nota)) between 3 and 500),
  datos jsonb check (jsonb_typeof(datos) = 'object' and length(datos::text) <= 2000),
  registrado_por uuid default auth.uid() references public.usuarios (id) on delete set null,
  registrado_en timestamptz not null default clock_timestamp(),
  constraint turno_revision_avances_contenido check ((estado = 'borrador' and datos is not null) or (estado = 'en_gestion' and nota is not null)
    or (estado = 'sin_respaldo' and length(btrim(coalesce(nota, ''))) >= 10) or (estado = 'justificado' and length(btrim(coalesce(nota, ''))) >= 20 and datos is not null) or (estado = 'declarado' and datos is not null))
);
create index turno_revision_avances_turno on public.turno_revision_avances (turno_id, clave, registrado_en desc);
create index turno_revision_avances_por on public.turno_revision_avances (registrado_por);
comment on table public.turno_revision_avances is 'Avances de la revisión de un turno. No mueven inventario ni resuelven una observación: eso lo hace el dato que falta.';

alter table public.consumo_determinaciones enable row level security;
alter table public.turno_revision_avances enable row level security;
revoke all on public.consumo_determinaciones, public.turno_revision_avances from anon, authenticated;
grant select on public.consumo_determinaciones, public.turno_revision_avances to authenticated;
create policy consumo_determinaciones_leer on public.consumo_determinaciones for select to authenticated using (public.lee_planta());
create policy turno_revision_avances_leer on public.turno_revision_avances for select to authenticated using (public.lee_planta());

-- Último estado de una observación (sin contar borradores).
create function public.revision__estado(p_turno uuid, p_clave text) returns text
language sql stable security definer set search_path to 'public' as $$
  select estado from public.turno_revision_avances where turno_id = p_turno and clave = p_clave and estado <> 'borrador'
   order by registrado_en desc limit 1
$$;
create function public.consumo__metodo(p_evento uuid) returns text
language sql stable security definer set search_path to 'public' as $$
  select metodo from public.consumo_determinaciones where evento_id = p_evento order by id desc limit 1
$$;

-- Silos que llenó el turno y que en libros tienen más de lo que cabe. La justificación vale mientras el saldo no pase del
-- que tenía al escribirla: si el exceso crece, se revisa de nuevo.
create function public.revision__silos_excedidos(p_turno uuid) returns table (silo text, saldo_kg numeric, capacidad_kg numeric, justificado boolean)
language sql stable security definer set search_path to 'public' as $$
  select s.codigo, q.saldo, s.capacidad_kg,
         coalesce((select (a.datos ->> 'saldo_kg')::numeric from public.turno_revision_avances a
                    where a.turno_id = p_turno and a.clave = 'silo:' || s.codigo and a.estado = 'justificado' order by a.registrado_en desc limit 1) >= q.saldo, false)
    from public.silos s cross join lateral (select public.saldo_silo(s.id) as saldo) q
   where s.id in (select e.silo_id from public.eventos_turno e where e.turno_id = p_turno and e.tipo = 'llenado' and e.anulado_en is null)
     and s.capacidad_kg > 0 and q.saldo > s.capacidad_kg
$$;
-- Justifica quien ya puede devolver o aprobar un turno.
create function public.revision__justifica() returns boolean
language sql stable security definer set search_path to 'public' as $$
  select public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('produccion') or public.tiene_perfil('gerencia')
$$;

create function public.guardar_avance_revision(p_turno uuid, p_id uuid, p_datos jsonb) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare
  t public.turnos_planta;
  v_clave text := btrim(coalesce(p_datos ->> 'clave', ''));
  v_estado text := p_datos ->> 'estado';
  v_nota text := nullif(btrim(coalesce(p_datos ->> 'nota', '')), '');
  v_datos jsonb;
begin
  if not (public.opera_planta() or public.tiene_perfil('gerencia')) then
    raise exception 'Solo planta, producción, gerencia o el administrador guardan avances de la revisión.' using errcode = '42501';
  end if;
  if p_id is null then raise exception 'Falta el identificador del avance. Recargue la página.'; end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if exists (select 1 from public.turno_revision_avances where id = p_id) then return jsonb_build_object('estado', 'repetido'); end if;
  if t.estado = 'aprobado' then raise exception 'El turno ya está aprobado: no admite más avances.'; end if;
  if v_estado is null or v_estado not in ('borrador', 'en_gestion', 'sin_respaldo', 'justificado') then raise exception 'Indique qué avance guarda.'; end if;
  if length(v_clave) not between 2 and 80 then raise exception 'Falta la observación a la que corresponde el avance.'; end if;
  if v_estado = 'sin_respaldo' and v_clave <> 'his_ext' then raise exception 'Solo la cantidad de HIS-EXT se marca aquí como dato sin respaldo.'; end if;
  if v_estado = 'sin_respaldo' and coalesce(length(v_nota), 0) < 10 then raise exception 'Escriba qué se buscó y por qué no hay respaldo (al menos 10 letras).'; end if;
  if v_estado = 'en_gestion' and coalesce(length(v_nota), 0) < 3 then raise exception 'Escriba el avance.'; end if;
  if length(v_nota) > 500 then raise exception 'La nota va hasta 500 letras.'; end if;
  if v_estado = 'borrador' then v_datos := coalesce(p_datos -> 'datos', '{}'); end if;
  if v_estado = 'justificado' then
    if not public.revision__justifica() then raise exception 'Solo producción, gerencia o el administrador justifican un silo sobre su capacidad.' using errcode = '42501'; end if;
    if t.estado <> 'cerrado' then raise exception 'El turno sigue abierto: la justificación se escribe al revisarlo.'; end if;
    select jsonb_build_object('saldo_kg', x.saldo_kg, 'capacidad_kg', x.capacidad_kg) into v_datos from public.revision__silos_excedidos(t.id) x where 'silo:' || x.silo = v_clave;
    if v_datos is null then raise exception 'Ese silo ya no supera su capacidad: no hace falta justificarlo. Recargue la página.'; end if;
    if coalesce(length(v_nota), 0) < 20 then raise exception 'Escriba qué se revisó y por qué el silo figura con más de lo que cabe (al menos 20 letras).'; end if;
  end if;
  insert into public.turno_revision_avances (id, turno_id, clave, estado, responsable, nota, datos)
  values (p_id, t.id, v_clave, v_estado, nullif(left(btrim(coalesce(p_datos ->> 'responsable', '')), 80), ''), v_nota, v_datos);
  return jsonb_build_object('estado', 'ok');
end $$;

-- ───────────── 3 · Método de un consumo ya registrado (no cambia kilos) ─────────────
create function public.consumo__guardar_metodo(p_evento uuid, p_kg numeric, p_datos jsonb) returns void
language plpgsql security definer set search_path to 'public' as $$
declare
  v_metodo text := p_datos ->> 'metodo';
  v_unidades numeric; v_peso numeric;
  v_fund text := nullif(btrim(coalesce(p_datos ->> 'fundamento', '')), '');
  a public.consumo_determinaciones;
begin
  begin
    v_unidades := nullif(p_datos ->> 'unidades', '')::numeric; v_peso := nullif(p_datos ->> 'peso_unidad_kg', '')::numeric;
  exception when data_exception then raise exception 'Hay un dato mal escrito: revise la cantidad y el peso por unidad.';
  end;
  if v_metodo is null or v_metodo not in ('pesado', 'sacos', 'big_bags', 'estimado', 'sin_respaldo') then
    raise exception 'Indique cómo se conoce la cantidad: pesada, por sacos, por big bags o estimada.';
  end if;
  if v_metodo in ('sacos', 'big_bags') then
    if coalesce(v_unidades, 0) <= 0 or coalesce(v_peso, 0) <= 0 then raise exception 'Escriba cuántos % fueron y cuánto pesa cada uno.', case v_metodo when 'sacos' then 'sacos' else 'big bags' end; end if;
    if abs(v_unidades * v_peso - p_kg) > 0.5 then
      raise exception '% × % kg son % kg y el registro dice % kg: revise la cuenta.', replace(trim_scale(v_unidades)::text, '.', ','), replace(trim_scale(v_peso)::text, '.', ','),
        replace(trim_scale(round(v_unidades * v_peso, 1))::text, '.', ','), replace(trim_scale(p_kg)::text, '.', ',');
    end if;
  else
    v_unidades := null; v_peso := null;
  end if;
  if v_metodo in ('estimado', 'sin_respaldo') and coalesce(length(v_fund), 0) < 10 then
    raise exception 'Escriba % (al menos 10 letras).', case v_metodo when 'estimado' then 'en qué se basa la estimación' else 'qué se buscó y por qué no hay respaldo' end;
  end if;
  if length(v_fund) < 3 then raise exception 'El fundamento lleva al menos 3 letras.'; end if;
  select * into a from public.consumo_determinaciones where evento_id = p_evento order by id desc limit 1;
  if a.id is not null and (a.metodo, a.unidades, a.peso_unidad_kg, a.fundamento) is not distinct from (v_metodo, v_unidades, v_peso, v_fund) then return; end if;
  insert into public.consumo_determinaciones (evento_id, metodo, unidades, peso_unidad_kg, fundamento) values (p_evento, v_metodo, v_unidades, v_peso, left(v_fund, 300));
  update public.eventos_turno set estimada = (v_metodo = 'estimado') where id = p_evento and estimada is distinct from (v_metodo = 'estimado');
end $$;

create function public.indicar_metodo_consumo(p_evento uuid, p_datos jsonb) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare
  e public.eventos_turno;
  t public.turnos_planta;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador registran en el turno.' using errcode = '42501';
  end if;
  select * into e from public.eventos_turno where id = p_evento;
  if e.id is null or e.tipo <> 'consumo' then raise exception 'Ese registro no es un consumo.'; end if;
  select * into t from public.turnos_planta where id = e.turno_id for update;
  select * into e from public.eventos_turno where id = p_evento for update;
  if e.anulado_en is not null then raise exception 'Ese registro está anulado.'; end if;
  if e.asiento_estimado then raise exception 'Esta cantidad la calcula el sistema: no lleva método.'; end if;
  if public.turno_rechaza_eventos(t) is not null then raise exception '%', public.turno_rechaza_eventos(t); end if;
  perform public.consumo__guardar_metodo(e.id, e.kg, p_datos);
  return jsonb_build_object('estado', 'ok');
end $$;

-- ───────────── 4 · Turnos que comparten el mismo saldo ─────────────
-- Lo que el turno pudo usar: el saldo de HIS-EXT a su cierre. Lo que otro turno declara después no lo cambia: antes, al agotarse
-- el saldo con la primera declaración, el consumo pendiente del segundo turno desaparecía sin que nadie lo asignara.
-- Las salidas y los ajustes posteriores al cierre no cuentan; las entradas de esos lotes, sí.
create or replace function public.his_ext_disponible_turno(p_turno uuid) returns numeric
language sql stable security definer set search_path to 'public' as $$
  select greatest(0, coalesce((
           select sum(m.kg) from public.turnos_planta t
             join public.lotes_producidos lp on lp.clase = 'subproducto' and lp.estado = 'liberado' and lp.creado_en <= coalesce(t.cerrado_en, 'infinity')
              and lp.silo_id in (select silo_id from public.motivos_planta where destino = 'his_ext' and silo_id is not null and activo)
             join public.movimientos_lote m on m.lote_id = lp.id
             left join public.eventos_turno e on e.id = m.evento_turno_id
            where t.id = p_turno
              and case when e.turno_id = t.id then not e.asiento_estimado
                       else m.creado_en <= coalesce(t.cerrado_en, 'infinity') or m.tipo in ('produccion', 'recepcion', 'inventario_inicial') end), 0)
       -- El asiento se recalcula al insertar el registro, antes de que salga del lote: lo aún no movido no está disponible.
       - coalesce((select sum(greatest(0, e.kg + coalesce((select sum(m.kg) from public.movimientos_lote m where m.evento_turno_id = e.id), 0)))
                     from public.eventos_turno e
                    where e.turno_id = p_turno and e.tipo = 'consumo' and e.clase = 'subproducto' and not e.asiento_estimado and e.anulado_en is null), 0))
$$;
-- Lo que hoy queda para declarar en ese turno: lotes producidos hasta el día en que cerró, aunque se hayan registrado después.
create function public.his_ext__saldo_turno(p_turno uuid) returns numeric
language sql stable security definer set search_path to 'public' as $$
  select coalesce(sum(lp.saldo_kg), 0) from public.lotes_producidos lp cross join (select coalesce(cerrado_en, now()) as corte from public.turnos_planta where id = p_turno) t
   where lp.clase = 'subproducto' and lp.estado = 'liberado' and lp.saldo_kg > 0 and (lp.creado_en <= t.corte or lp.fecha_produccion <= (t.corte at time zone 'America/La_Paz')::date)
     and lp.silo_id in (select silo_id from public.motivos_planta where destino = 'his_ext' and silo_id is not null and activo)
$$;
create or replace function public.turno_his_ext_ver(p_turno uuid) returns jsonb
language plpgsql stable security definer set search_path to 'public' as $$
declare
  t public.turnos_planta;
  e jsonb;
begin
  if not public.lee_planta() then raise exception 'No tiene acceso a Planta.' using errcode = '42501'; end if;
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null or not public.his_ext_por_registro(t.linea_id, t.abierto_en) then return jsonb_build_object('aplica', false); end if;
  e := public.calcular_estimado_turno(t.id);
  return jsonb_build_object('aplica', true,
    'silo', (select s.codigo from public.motivos_planta m join public.silos s on s.id = m.silo_id where m.destino = 'his_ext' and m.activo order by m.silo_id limit 1),
    'saldo_kg', round(public.his_ext__saldo_turno(t.id), 1),
    'registrado_kg', e -> 'his_ext_registro' -> 'registrado_kg',
    'pendiente_kg', e -> 'his_ext_registro' -> 'pendiente_kg',
    'puede', public.opera_planta() and public.turno_rechaza_eventos(t) is null,
    'registros', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'kg', x.kg, 'estimada', x.estimada, 'nota', x.nota, 'registrado_en', x.registrado_en) order by x.registrado_en)
                             from public.eventos_turno x
                            where x.turno_id = t.id and x.tipo = 'consumo' and x.clase = 'subproducto' and x.anulado_en is null and not x.asiento_estimado), '[]'),
    'confirmacion', (select jsonb_build_object('nota', c.nota, 'registrado_en', c.registrado_en, 'registrado_kg', c.registrado_kg)
                       from public.turno_his_ext_confirmaciones c where c.turno_id = t.id and c.anulado_en is null));
end $$;

-- Saldos de los dos silos que toca una declaración, para dejar en el historial los de antes y los de después.
create function public.his_ext__saldos(p_linea uuid) returns jsonb
language sql stable security definer set search_path to 'public' as $$
  select jsonb_build_object('silo_his', (select string_agg(s.codigo, ', ' order by s.codigo) from public.silos s where s.id in (select silo_id from public.motivos_planta where destino = 'his_ext' and activo)),
    'his_kg', (select coalesce(sum(public.saldo_silo(s.id)), 0) from public.silos s where s.id in (select silo_id from public.motivos_planta where destino = 'his_ext' and activo)),
    'silo_soya', s.codigo, 'soya_kg', public.saldo_silo(s.id)) from public.lineas_planta l left join public.silos s on s.id = l.silo_materia_prima_id where l.id = p_linea
$$;
-- Todos los turnos cerrados que esperan declaración, en orden, frente a los saldos de hoy. Solo lee: no reserva ni descuenta.
create function public.his_ext_conciliacion() returns jsonb
language plpgsql stable security definer set search_path to 'public' as $$
declare v_turnos jsonb; v_his numeric; v_soya numeric; v_total numeric; v_tope numeric; v_cod_his text; v_cod_soya text; v_ids uuid[]; v_soyas uuid[];
begin
  if not (public.lee_planta() or public.ve_balance_planta()) then return null; end if;
  select array_agg(s.id), string_agg(s.codigo, ', ' order by s.codigo), coalesce(sum(public.saldo_silo(s.id)), 0) into v_ids, v_cod_his, v_his
    from public.silos s where s.id in (select silo_id from public.motivos_planta where destino = 'his_ext' and activo);
  select coalesce(jsonb_agg(jsonb_build_object('turno_id', q.id, 'fecha', q.fecha, 'turno', q.turno, 'responsable', q.jefe, 'cerrado_en', q.cerrado_en, 'pendiente_kg', q.pend,
           'his_max_kg', least(q.pend, q.disp), 'rechaza', q.rechaza) order by q.abierto_en), '[]'),
         coalesce(sum(q.pend), 0), least(v_his, coalesce(sum(least(q.pend, q.disp)), 0)), array_agg(distinct q.silo) filter (where q.silo is not null)
    into v_turnos, v_total, v_tope, v_soyas
    from (select t.id, t.fecha, t.abierto_en, t.cerrado_en, tp.nombre as turno, j.nombre as jefe, l.silo_materia_prima_id as silo, public.turno_rechaza_eventos(t) as rechaza,
                 (public.calcular_estimado_turno(t.id) -> 'his_ext_registro' ->> 'pendiente_kg')::numeric as pend, public.his_ext__saldo_turno(t.id) as disp
            from public.turnos_planta t join public.lineas_planta l on l.id = t.linea_id
            left join public.turnos_plantilla tp on tp.id = t.turno_id left join public.jefes_turno j on j.id = coalesce(t.jefe_cierre_id, t.jefe_apertura_id)
           where t.estado = 'cerrado' and l.his_ext_registro_desde <= t.abierto_en) q
   where q.pend > 0;
  if v_soyas is null then select array_agg(distinct silo_materia_prima_id) into v_soyas from public.lineas_planta where activo and his_ext_registro_desde is not null and silo_materia_prima_id is not null; end if;
  select string_agg(s.codigo, ', ' order by s.codigo), coalesce(sum(public.saldo_silo(s.id)), 0) into v_cod_soya, v_soya from public.silos s where s.id = any (v_soyas);
  return jsonb_build_object('his', jsonb_build_object('silo', v_cod_his, 'saldo_kg', v_his), 'soya', jsonb_build_object('silo', v_cod_soya, 'saldo_kg', v_soya),
    -- El saldo es contable; el físico es el último conteo, si lo hay.
    'conteo_his', (select jsonb_build_object('kg', c.kg_contado, 'en', c.contado_en) from public.conteos_silo c where c.silo_id = any (v_ids) order by c.contado_en desc limit 1),
    'turnos', v_turnos, 'total_kg', v_total, 'his_max_kg', v_tope,
    'proyeccion', jsonb_build_object('his_min', v_his - v_tope, 'his_max', v_his, 'soya_min', v_soya - v_total, 'soya_max', v_soya - v_total + v_tope, 'suma', v_his + v_soya - v_total),
    'regularizados', (select coalesce(jsonb_agg(x.fila order by x.en desc), '[]') from (
        select a.registrado_en as en, jsonb_build_object('turno_id', t.id, 'fecha', t.fecha, 'turno', tp.nombre, 'por', u.nombre, 'en', a.registrado_en, 'datos', a.datos) as fila
          from public.turno_revision_avances a join public.turnos_planta t on t.id = a.turno_id left join public.turnos_plantilla tp on tp.id = t.turno_id left join public.usuarios u on u.id = a.registrado_por
         where a.estado = 'declarado' order by a.registrado_en desc limit 10) x));
end $$;

-- ───────────── 5 · Declaración de HIS-EXT con vista previa ─────────────
create function public.his_ext__foto(p_turno uuid) returns jsonb
language sql stable security definer set search_path to 'public' as $$
  select jsonb_build_object(
           'produccion_kg', e -> 'total_kg', 'ingredientes_kg', e -> 'aditivos_kg', 'materia_prima_kg', e -> 'materia_prima_kg',
           'his_ext_kg', e -> 'his_ext_registro' -> 'registrado_kg', 'pendiente_kg', e -> 'his_ext_registro' -> 'pendiente_kg', 'soya_kg', e -> 'soya_kg',
           'faltante_kg', coalesce((select sum((detalle -> 0 ->> 'faltante_kg')::numeric) from public.eventos_turno
                                     where turno_id = p_turno and tipo = 'llenado' and asiento_estimado and anulado_en is null), 0))
    from (select public.calcular_estimado_turno(p_turno) as e) x
$$;

-- Hace la declaración y devuelve antes, después y los movimientos netos por lote. La usan la vista previa y el registro.
create function public.his_ext__declarar(p_turno uuid, p_uid uuid, p_datos jsonb) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare
  t public.turnos_planta := public.turno_his_ext_abierto(p_turno);
  v_metodo text := p_datos ->> 'metodo';
  v_kg numeric; v_unidades numeric; v_peso numeric;
  v_fund text := nullif(btrim(coalesce(p_datos ->> 'fundamento', '')), '');
  v_total boolean := coalesce(p_datos ->> 'es_total', '') in ('true', '1');
  v_nota text;
  v_previos uuid[];
  v_antes jsonb;
  v_despues jsonb;
  v_mov jsonb;
  r jsonb := '{}';
  v_igual timestamptz;
  v_hay numeric;
  v_saldos jsonb;
begin
  if p_uid is null then raise exception 'Falta el identificador de la declaración. Recargue la página.'; end if;
  -- Dos turnos comparten el saldo: la segunda declaración espera a la primera y calcula con lo que quedó.
  perform pg_advisory_xact_lock(hashtext('his_ext__declarar'));
  if exists (select 1 from public.eventos_turno where uid = p_uid) then return jsonb_build_object('estado', 'repetido'); end if;
  if exists (select 1 from public.turno_his_ext_confirmaciones where turno_id = t.id and anulado_en is null) then
    if v_metodo = 'no_usado' then return jsonb_build_object('estado', 'repetido'); end if;
    raise exception 'El HIS-EXT de este turno ya está confirmado: para agregar otra cantidad, anule antes la constancia.';
  end if;
  if v_metodo is null or v_metodo not in ('pesado', 'big_bags', 'estimado', 'no_usado') then
    raise exception 'Indique cómo se conoce la cantidad: pesada, por big bags o estimada; o confirme que no se usó.';
  end if;
  v_antes := public.his_ext__foto(t.id);
  v_saldos := public.his_ext__saldos(t.linea_id);
  select coalesce(array_agg(m.id), '{}') into v_previos
    from public.movimientos_lote m join public.eventos_turno e on e.id = m.evento_turno_id where e.turno_id = t.id;

  if v_metodo = 'no_usado' then
    if coalesce(length(v_fund), 0) < 10 and (v_antes ->> 'his_ext_kg')::numeric = 0 then
      raise exception 'Escriba cómo se comprobó que no se usó HIS-EXT (al menos 10 letras; ej. big bags contados, sin movimiento).';
    end if;
    perform public.confirmar_his_ext_turno(t.id, v_fund);
  else
    begin
      v_kg := round(nullif(p_datos ->> 'kg', '')::numeric, 1); v_unidades := nullif(p_datos ->> 'unidades', '')::numeric; v_peso := nullif(p_datos ->> 'peso_unidad_kg', '')::numeric;
    exception when data_exception then raise exception 'Hay un dato mal escrito: revise las cantidades.';
    end;
    if v_metodo = 'big_bags' then
      if coalesce(v_unidades, 0) <= 0 or coalesce(v_peso, 0) <= 0 then raise exception 'Escriba cuántos big bags fueron y cuánto pesa cada uno.'; end if;
      if coalesce(length(v_fund), 0) < 5 then raise exception 'Escriba de dónde sale el peso de cada big bag (ej. tres pesados el lunes).'; end if;
      v_kg := round(v_unidades * v_peso, 1);
    end if;
    if v_kg is null or v_kg <= 0 then raise exception 'Escriba los kilos usados. Si no se usó, elija «No se usó».'; end if;
    v_hay := public.his_ext__saldo_turno(t.id);
    if v_kg > v_hay then
      raise exception 'Quedan % kg de HIS-EXT para este turno y declara % kg: no alcanza. Revise la cantidad o lo que declararon los otros turnos.', public.num_es(v_hay, 'FM999G990.0'), public.num_es(v_kg, 'FM999G990.0');
    end if;
    v_nota := case when v_metodo = 'big_bags' then replace(trim_scale(v_unidades)::text, '.', ',') || ' big bags de ' || replace(trim_scale(v_peso)::text, '.', ',') || ' kg' end;
    v_nota := left(concat_ws(' · ', v_nota, v_fund), 400);
    -- La misma cantidad con el mismo origen dos veces: casi siempre es la misma carga anotada de nuevo.
    select e.registrado_en into v_igual from public.eventos_turno e left join lateral (select * from public.consumo_determinaciones c where c.evento_id = e.id order by c.id desc limit 1) c on true
     where e.turno_id = t.id and e.tipo = 'consumo' and e.clase = 'subproducto' and not e.asiento_estimado and e.anulado_en is null
       and e.kg = v_kg and c.metodo = v_metodo and c.fundamento is not distinct from v_fund limit 1;
    if v_igual is not null then
      raise exception 'Ya hay una declaración igual a las %: misma cantidad, método y origen. Si es otra carga, escriba qué la distingue.', to_char(v_igual at time zone 'America/La_Paz', 'HH24:MI');
    end if;
    r := public.registrar_his_ext_turno(t.id, p_uid, v_kg, v_metodo, nullif(v_nota, ''), v_total);
    if r ->> 'estado' <> 'ok' then return r; end if;
    perform public.consumo__guardar_metodo((r ->> 'evento_id')::uuid, v_kg, p_datos);
  end if;

  v_despues := public.his_ext__foto(t.id);
  insert into public.turno_revision_avances (id, turno_id, clave, estado, nota, datos)
  values (gen_random_uuid(), t.id, 'his_ext', 'declarado', case when length(v_fund) >= 3 then left(v_fund, 500) end,
          jsonb_build_object('metodo', v_metodo, 'kg', coalesce(v_kg, 0), 'es_total', v_total or v_metodo = 'no_usado', 'antes', v_saldos, 'despues', public.his_ext__saldos(t.linea_id)));
  select coalesce(jsonb_agg(jsonb_build_object('silo', q.silo, 'lote', q.lote, 'producto', q.producto, 'kg', q.kg, 'saldo_kg', q.saldo) order by q.silo, q.lote), '[]') into v_mov
    from (select s.codigo as silo, l.codigo as lote, p.nombre as producto, l.saldo_kg as saldo, sum(m.kg) as kg
            from public.movimientos_lote m join public.eventos_turno e on e.id = m.evento_turno_id
            join public.lotes_producidos l on l.id = m.lote_id left join public.silos s on s.id = l.silo_id left join public.productos p on p.id = l.producto_id
           where e.turno_id = t.id and not (m.id = any (v_previos))
           group by 1, 2, 3, 4 having abs(sum(m.kg)) > 0.04) q;
  return jsonb_build_object('estado', 'ok', 'evento_id', r ->> 'evento_id', 'antes', v_antes, 'despues', v_despues, 'movimientos', v_mov,
                            -- Con el turno abierto el cálculo crece con las horas: ahí la huella mira solo los movimientos.
                            'huella', md5(coalesce(v_kg::text, 'no') || case when t.estado = 'abierto' then '' else v_despues::text end || v_mov::text));
end $$;

-- Los movimientos exactos que haría la declaración. No registra nada: lo hecho dentro del bloque se deshace.
create function public.his_ext_declaracion_previa(p_turno uuid, p_datos jsonb) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare r jsonb;
begin
  begin
    r := public.his_ext__declarar(p_turno, gen_random_uuid(), p_datos);
    raise exception 'Vista previa: se deshace.' using errcode = 'RH001';
  exception when sqlstate 'RH001' then null;
  end;
  return r - 'evento_id';
end $$;

-- p_huella es la de la vista previa confirmada: si las existencias o el turno cambiaron entre medio, no registra nada.
create function public.declarar_his_ext_turno(p_turno uuid, p_uid uuid, p_datos jsonb, p_huella text) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare r jsonb;
begin
  r := public.his_ext__declarar(p_turno, p_uid, p_datos);
  if r ->> 'estado' = 'ok' and p_huella is distinct from r ->> 'huella' then
    raise exception 'El turno o las existencias cambiaron después de la vista previa: no se registró nada. Revise los movimientos de nuevo.';
  end if;
  return r;
end $$;

-- ───────────── 6 · Alertas que impiden aprobar ─────────────
create or replace function public.alertas_rojas_turno_interna(p_turno uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  t public.turnos_planta;
  ln public.lineas_planta;
  p record;
  v jsonb := '[]';
  v_tol_min numeric := coalesce(public.control_valor('horometro_dentro_turno', 30), 30);
  v_margen numeric := public.control_valor('aprobar_balance_fuera', 2);
  v_horo text;
  o jsonb;
  v_factores text;
  v_pend numeric := 0;
  v_registro boolean;
  v_sin text;
  v_silos text;
  v_teo numeric; v_adit numeric; v_merma numeric; v_ini numeric; v_fin numeric;
  v_entra numeric; v_sale numeric; v_dif numeric; v_tol numeric;
begin
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null or t.cerrado_en is null then return v; end if;
  select * into ln from public.lineas_planta where id = t.linea_id;
  select * into p from public.periodo_turno_real(t);
  v_registro := public.his_ext_por_registro(t.linea_id, t.abierto_en);

  -- Transición: HIS-EXT que pudo usarse y nadie declaró. Se resuelve registrándolo o confirmando que no se usó.
  if v_registro then
    v_pend := coalesce((public.calcular_estimado_turno(t.id) -> 'his_ext_registro' ->> 'pendiente_kg')::numeric, 0);
    if v_pend > 0 then
      v := v || jsonb_build_object('clave', 'his_ext_por_declarar', 'nivel', 'rojo', 'bloquea', true,
        'texto', case when public.revision__estado(t.id, 'his_ext') = 'sin_respaldo' then 'HIS-EXT sin respaldo: hasta ' else 'HIS-EXT por declarar: hasta ' end
                 || public.num_es(v_pend, 'FM999G990.0') || ' kg'
                 || case when public.his_ext__saldo_turno(t.id) < v_pend then ' de consumo por asignar; quedan ' || public.num_es(public.his_ext__saldo_turno(t.id), 'FM999G990.0') || ' kg de HIS-EXT' else '' end
                 || '. Registre lo que se usó o confirme que no se usó');
    end if;
    -- Una cantidad marcada sin respaldo no se aprueba hasta conocerla.
    select string_agg(q.txt, ', ') into v_sin
      from (select coalesce(pr.nombre, s.nombre, s.codigo) || ' ' || public.num_es(e.kg, 'FM999G990.0') || ' kg' as txt
              from public.eventos_turno e left join public.silos s on s.id = e.silo_id
              left join public.lotes_producidos l on l.id = (e.detalle -> 0 ->> 'lote_id')::uuid left join public.productos pr on pr.id = l.producto_id
             where e.turno_id = t.id and e.tipo = 'consumo' and e.anulado_en is null and not e.asiento_estimado and public.consumo__metodo(e.id) = 'sin_respaldo'
             order by e.registrado_en) q;
    if v_sin is not null then
      v := v || jsonb_build_object('clave', 'consumo_sin_respaldo', 'nivel', 'rojo', 'bloquea', true,
        'texto', 'Cantidad sin respaldo: ' || v_sin || '. Pésela, cuéntela o estímela con su fundamento');
    end if;
  end if;

  -- Un silo de harina con más de lo que cabe: se aprueba con su revisión escrita. No frena registrar ni cerrar.
  if ln.registro_produccion = 'estimado' and not public.linea_usa_ingredientes(t.linea_id, t.abierto_en) then
    select string_agg(x.silo || ' figura con ' || public.num_es(x.saldo_kg, 'FM999G990.0') || ' kg y caben ' || public.num_es(x.capacidad_kg, 'FM999G990.0') || ' kg', '; ' order by x.silo)
      into v_silos from public.revision__silos_excedidos(t.id) x where not x.justificado;
    if v_silos is not null then
      v := v || jsonb_build_object('clave', 'silo_sobre_capacidad', 'nivel', 'rojo', 'bloquea', true,
        'texto', v_silos || '. Revise el silo y escriba la justificación en Producción y existencias');
    end if;
  end if;

  -- Horómetro mayor que la duración (datos imposibles).
  select string_agg(q.nombre || ' ' || public.num_es(h.cierre - h.apertura, 'FM999G990.09') || ' h', ', ' order by q.nombre)
    into v_horo
    from public.lecturas_horometro_turno h join public.equipos_planta q on q.id = h.equipo_id
   where h.turno_id = t.id and (h.cierre - h.apertura) * 60 > p.minutos + v_tol_min;
  if v_horo is not null then
    v := v || jsonb_build_object('clave', 'aprobar_horometro_imposible', 'nivel', 'rojo',
      'bloquea', public.control_activo('aprobar_horometro_imposible'),
      'texto', 'Horómetro mayor que el turno: ' || v_horo || ' en un turno de ' || public.num_es(round(p.minutos / 60, 2), 'FM990.09')
               || ' h (' || round(p.minutos) || ' min, de ' || to_char(p.inicio at time zone 'America/La_Paz', 'HH24:MI')
               || ' a ' || to_char(p.fin at time zone 'America/La_Paz', 'HH24:MI') || ')');
  end if;

  -- OEE con un factor sobre 100 %.
  o := public.oee_turnos_todos(array[t.id]);
  if o is not null then
    select string_agg(x.nombre || ' ' || public.num_es(x.v, 'FM999G990.0') || ' %', ', ') into v_factores
      from (values ('disponibilidad', (o ->> 'disponibilidad_pct')::numeric), ('desempeño', (o ->> 'desempeno_pct')::numeric),
                   ('calidad', (o ->> 'calidad_pct')::numeric)) x(nombre, v)
     where x.v > 100;
    if v_factores is not null then
      v := v || jsonb_build_object('clave', 'aprobar_oee_imposible', 'nivel', 'rojo',
        'bloquea', public.control_activo('aprobar_oee_imposible'),
        'texto', 'OEE imposible: ' || v_factores || ' (no puede pasar de 100 %; revise horómetro, paradas y capacidad)');
    end if;
  end if;

  -- Balance del turno en rojo (las líneas con cierre del día cuadran con el día). Con consumos por declarar todavía no se juzga.
  if v_pend <= 0 and not public.linea_cierre_dia(t.linea_id, t.fecha) and not public.linea_usa_ingredientes(t.linea_id, t.abierto_en) then
    select coalesce(sum(kg) filter (where tipo = 'consumo'), 0),
           coalesce(sum(kg) filter (where (tipo = 'envasado' and ln.registro_produccion is distinct from 'estimado')
                                       or (tipo = 'llenado' and ln.registro_produccion = 'estimado')
                                       or tipo = 'transferencia'
                                       or (tipo = 'merma' and coalesce(destino, '') <> 'reproceso')), 0),
           coalesce(sum(kg) filter (where tipo = 'consumo' and clase = 'aditivo'), 0),
           coalesce(sum(kg) filter (where tipo = 'merma' and coalesce(destino, '') <> 'reproceso'), 0)
      into v_entra, v_sale, v_adit, v_merma
      from public.eventos_turno where turno_id = t.id and anulado_en is null;
    if v_registro then
      -- La pérdida prevista por el rendimiento teórico no es una diferencia; la merma comprobada es parte de ella.
      select rendimiento_teorico_kg_t into v_teo from public.productos where id = ln.producto_id;
      v_ini := public.en_proceso_kg(t.id, 'apertura'); v_fin := public.en_proceso_kg(t.id, 'cierre');
      v_sale := v_sale + greatest(0, (v_entra - v_adit) * (1 - coalesce(v_teo, 1000) / 1000) - v_merma) + coalesce(v_fin - v_ini, 0);
    end if;
    v_tol := coalesce(ln.tolerancia_turno_pct, public.config_numero('turnos_tolerancia_pct', 3));
    if v_entra > 0 then
      v_dif := round((v_entra - v_sale) / v_entra * 100, 2);
      if abs(v_dif) > v_tol + v_margen then
        v := v || jsonb_build_object('clave', 'aprobar_balance_fuera', 'nivel', 'rojo',
          'bloquea', public.control_activo('aprobar_balance_fuera'),
          'texto', 'Balance en rojo: diferencia ' || case when v_dif > 0 then '+' else '' end || public.num_es(v_dif, 'FM999G990.0')
                   || ' % (tolerancia ±' || public.num_es(v_tol, 'FM990.09') || ' %, rojo desde ±' || public.num_es(v_tol + v_margen, 'FM990.09') || ' %)');
      end if;
    end if;
  end if;
  return v;
end $function$;

-- ───────────── 7 · Lectura para el formulario ─────────────
-- Silos que llenó el turno: antes, lo del turno, lo de otros turnos, envasados y ajustes suman exactamente el saldo de hoy.
create function public.revision__silos(p_turno uuid) returns jsonb
language sql stable security definer set search_path to 'public' as $$
  with propios as (
    select e.id, e.silo_id from public.eventos_turno e where e.turno_id = p_turno and e.tipo = 'llenado'
  ), usados as (
    select e.silo_id, sum(e.kg) as kg from public.eventos_turno e where e.turno_id = p_turno and e.tipo = 'llenado' and e.anulado_en is null group by 1
  ), mov as (
    select l.silo_id, m.kg, m.creado_en, coalesce(m.evento_turno_id in (select id from propios), false) as propio,
           case when m.envasado_silo_id is not null or e.tipo = 'envasado' then 'envasado' when e.tipo = 'llenado' then 'llenado' else 'ajuste' end as clase
      from public.movimientos_lote m join public.lotes_producidos l on l.id = m.lote_id left join public.eventos_turno e on e.id = m.evento_turno_id
     where l.silo_id in (select silo_id from usados)
  ), corte as (
    select silo_id, min(creado_en) as en from mov where propio group by 1
  ), suma as (
    select m.silo_id, sum(m.kg) as saldo, sum(m.kg) filter (where m.propio) as propio, sum(m.kg) filter (where not m.propio and m.creado_en < c.en) as antes,
           sum(m.kg) filter (where not m.propio and m.creado_en >= c.en and m.clase = 'llenado') as otros,
           sum(m.kg) filter (where not m.propio and m.creado_en >= c.en and m.clase = 'envasado') as envasado,
           sum(m.kg) filter (where not m.propio and m.creado_en >= c.en and m.clase = 'ajuste') as ajustes
      from mov m join corte c on c.silo_id = m.silo_id group by 1
  )
  select coalesce(jsonb_agg(jsonb_build_object('silo', s.codigo, 'capacidad_kg', s.capacidad_kg, 'antes_kg', coalesce(q.antes, 0), 'turno_kg', coalesce(q.propio, 0),
           'otros_turnos_kg', coalesce(q.otros, 0), 'envasado_kg', coalesce(q.envasado, 0), 'ajustes_kg', coalesce(q.ajustes, 0), 'saldo_kg', q.saldo,
           'turnos', (select coalesce(jsonb_agg(jsonb_build_object('turno_id', x.id, 'fecha', x.fecha, 'nombre', x.nombre, 'kg', x.kg) order by x.abierto_en), '[]')
                        from (select t.id, t.fecha, t.abierto_en, tp.nombre, sum(e.kg) as kg
                                from public.eventos_turno e join public.turnos_planta t on t.id = e.turno_id left join public.turnos_plantilla tp on tp.id = t.turno_id
                                join public.lotes_producidos l on l.id = e.lote_id
                               where e.silo_id = s.id and e.tipo = 'llenado' and e.anulado_en is null
                                 and (l.saldo_kg > 0 or l.id in (select lote_id from public.eventos_turno where turno_id = p_turno and tipo = 'llenado' and anulado_en is null))
                               group by 1, 2, 3, 4) x)) order by s.codigo), '[]')
    from suma q join public.silos s on s.id = q.silo_id
$$;

-- Lotes a granel del turno (compartidos con otros turnos del día) y los envasados que salieron de ellos.
create function public.revision__lotes(p_turno uuid) returns jsonb
language sql stable security definer set search_path to 'public' as $$
  with granel as (
    select e.lote_id, sum(e.kg) as kg from public.eventos_turno e where e.turno_id = p_turno and e.tipo = 'llenado' and e.anulado_en is null and e.lote_id is not null group by 1
  ), env as (
    select (x ->> 'origen_id')::uuid as origen, (x ->> 'lote_id')::uuid as lote_id, sum((x ->> 'kg')::numeric) as kg
      from public.envasados_silo v cross join lateral jsonb_array_elements(coalesce(v.detalle -> 'partes', '[]')) x
     where v.anulado_en is null and x ->> 'origen_id' in (select lote_id::text from granel) group by 1, 2
  )
  select coalesce(jsonb_agg(jsonb_build_object('lote_id', l.id, 'codigo', l.codigo, 'estado', l.estado, 'silo', s.codigo, 'turno_kg', g.kg, 'saldo_kg', l.saldo_kg,
           'total_kg', (select coalesce(sum(kg), 0) from public.eventos_turno where lote_id = l.id and tipo = 'llenado' and anulado_en is null),
           'turnos', (select count(distinct turno_id) from public.eventos_turno where lote_id = l.id and tipo = 'llenado' and anulado_en is null),
           'envasado_kg', (select coalesce(sum(kg), 0) from env where origen = l.id),
           'envasados', (select coalesce(jsonb_agg(jsonb_build_object('lote_id', b.id, 'codigo', b.codigo, 'estado', b.estado, 'kg', x.kg, 'saldo_kg', b.saldo_kg,
                                   'retenido_kg', y.retenido_kg, 'disponible_kg', case when y.impedimento is null then y.disponible_kg else 0 end, 'impedimento', y.impedimento) order by b.codigo), '[]')
                           from env x join public.lotes_producidos b on b.id = x.lote_id left join public.exi__lotes(array[b.id]) y on y.lote_id = b.id where x.origen = l.id)) order by l.codigo), '[]')
    from granel g join public.lotes_producidos l on l.id = g.lote_id left join public.silos s on s.id = l.silo_id
$$;

create function public.turno_revision_ver(p_turno uuid) returns jsonb
language plpgsql stable security definer set search_path to 'public' as $$
declare
  t public.turnos_planta;
  l public.lineas_planta;
  v_registro boolean;
begin
  if not public.lee_planta() then raise exception 'No tiene acceso a Planta.' using errcode = '42501'; end if;
  select * into t from public.turnos_planta where id = p_turno;
  select * into l from public.lineas_planta where id = t.linea_id;
  if t.id is null or l.registro_produccion is distinct from 'estimado' or public.linea_usa_ingredientes(l.id, t.abierto_en) then return jsonb_build_object('aplica', false); end if;
  v_registro := public.his_ext_por_registro(l.id, t.abierto_en);
  return jsonb_build_object('aplica', true,
    'his_ext_por_registro', v_registro,
    'his_ext', public.turno_his_ext_ver(t.id),
    'rechaza', public.turno_rechaza_eventos(t),
    'opera', public.opera_planta(),
    'aprobado', t.estado = 'aprobado',
    'justifica', t.estado = 'cerrado' and public.revision__justifica(),
    'avanza', t.estado <> 'aprobado' and (public.opera_planta() or public.tiene_perfil('gerencia')),
    'proceso', jsonb_build_object('inicial_kg', public.en_proceso_kg(t.id, 'apertura'), 'final_kg', public.en_proceso_kg(t.id, 'cierre')),
    'faltante_kg', (public.his_ext__foto(t.id) ->> 'faltante_kg')::numeric,
    -- El mismo saldo de HIS-EXT puede estar pendiente en varios turnos: se concilian juntos para no contarlo dos veces.
    'conciliacion', case when v_registro then public.his_ext_conciliacion() end,
    'equipos', (select coalesce(jsonb_agg(jsonb_build_object('id', q.id, 'nombre', q.nombre, 'oficial', public.iot_medicion_oficial(q.id, t.abierto_en),
                         'en_pruebas', exists (select 1 from public.iot_devices d where d.equipo_id = q.id and d.activo and d.estado <> 'operativo_validado'),
                         'lectura', exists (select 1 from public.lecturas_horometro_turno h where h.turno_id = t.id and h.equipo_id = q.id)) order by q.nombre), '[]')
                  from public.equipos_planta q where q.linea_id = l.id and coalesce(q.capacidad_kg_h, 0) > 0
                    and (q.activo or exists (select 1 from public.horas_efectivas_turno h where h.turno_id = t.id and h.equipo_id = q.id))),
    'consumos', (select coalesce(jsonb_agg(jsonb_build_object('id', e.id, 'clase', e.clase, 'kg', e.kg, 'silo', s.codigo, 'silo_nombre', s.nombre, 'estimada', e.estimada, 'calculada', e.asiento_estimado,
                          'nota', e.nota, 'registrado_en', e.registrado_en, 'registrado_por', u.nombre,
                          'producto', coalesce((select string_agg(distinct pr.nombre, ' y ') from jsonb_array_elements(e.detalle) d join public.lotes_producidos lp on lp.id = (d ->> 'lote_id')::uuid
                                                  join public.productos pr on pr.id = lp.producto_id), ps.nombre),
                          'lotes', (select coalesce(jsonb_agg(d ->> 'codigo'), '[]') from jsonb_array_elements(e.detalle) d),
                          'metodo', (select jsonb_build_object('metodo', c.metodo, 'unidades', c.unidades, 'peso_unidad_kg', c.peso_unidad_kg, 'fundamento', c.fundamento, 'por', uc.nombre, 'en', c.registrado_en)
                                       from public.consumo_determinaciones c left join public.usuarios uc on uc.id = c.registrado_por where c.evento_id = e.id order by c.id desc limit 1))
                        order by case e.clase when 'materia_prima' then 0 when 'subproducto' then 1 else 2 end, e.registrado_en), '[]')
                   from public.eventos_turno e left join public.silos s on s.id = e.silo_id left join public.productos ps on ps.id = s.producto_id left join public.usuarios u on u.id = e.registrado_por
                  where e.turno_id = t.id and e.tipo = 'consumo' and e.anulado_en is null),
    'silos', public.revision__silos(t.id),
    'lotes', public.revision__lotes(t.id),
    'avances', (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'clave', a.clave, 'estado', a.estado, 'responsable', a.responsable, 'nota', a.nota, 'datos', a.datos, 'por', u.nombre, 'en', a.registrado_en)
                          order by a.registrado_en desc), '[]') from public.turno_revision_avances a left join public.usuarios u on u.id = a.registrado_por where a.turno_id = t.id),
    'constancias', (select coalesce(jsonb_agg(jsonb_build_object('nota', c.nota, 'registrado_kg', c.registrado_kg, 'por', u.nombre, 'en', c.registrado_en, 'anulado_en', c.anulado_en, 'anulado_por', ua.nombre, 'motivo', c.motivo_anulacion)
                          order by c.registrado_en desc), '[]') from public.turno_his_ext_confirmaciones c left join public.usuarios u on u.id = c.registrado_por left join public.usuarios ua on ua.id = c.anulado_por
                    where c.turno_id = t.id));
end $$;

revoke all on function public.his_ext__saldo_turno(uuid), public.his_ext__saldos(uuid), public.revision__estado(uuid, text), public.consumo__metodo(uuid), public.consumo__guardar_metodo(uuid, numeric, jsonb), public.his_ext__foto(uuid),
  public.his_ext__declarar(uuid, uuid, jsonb), public.revision__silos_excedidos(uuid), public.revision__justifica(), public.revision__silos(uuid), public.revision__lotes(uuid) from public, anon, authenticated;
revoke all on function public.guardar_avance_revision(uuid, uuid, jsonb), public.indicar_metodo_consumo(uuid, jsonb), public.his_ext_declaracion_previa(uuid, jsonb),
  public.declarar_his_ext_turno(uuid, uuid, jsonb, text), public.his_ext_conciliacion(), public.turno_revision_ver(uuid) from public, anon;
grant execute on function public.guardar_avance_revision(uuid, uuid, jsonb), public.indicar_metodo_consumo(uuid, jsonb), public.his_ext_declaracion_previa(uuid, jsonb),
  public.declarar_his_ext_turno(uuid, uuid, jsonb, text), public.his_ext_conciliacion(), public.turno_revision_ver(uuid) to authenticated;

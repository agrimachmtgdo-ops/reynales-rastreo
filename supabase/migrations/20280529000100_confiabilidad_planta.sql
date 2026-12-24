-- Confiabilidad de producción, calidad e inventarios (Gerencia, 24-dic). No cambia existencias, turnos, lotes ni controles.
-- 1) Conteo físico con fecha y hora de corte: guarda lo contado al lado del saldo en libros; nunca ajusta.
-- 2) Panel de confiabilidad: solo lectura, con el detalle de cada control y su nivel propuesto. No enciende ningún bloqueo.
-- 3) Un conteo ya no convierte en comprobada la producción anterior (corrige turno_origen_produccion y produccion_calculada_comprobada).
-- Reversión: supabase/revertir/20280529000100_confiabilidad_planta.sql

create table public.conteos_corte (
  id uuid primary key default gen_random_uuid(),
  corte timestamptz not null,
  nota text check (nota is null or length(nota) <= 300),
  estado text not null default 'abierto' check (estado in ('abierto', 'cerrado', 'anulado')),
  creado_por uuid references public.usuarios(id) default auth.uid(),
  creado_en timestamptz not null default now(),
  cerrado_por uuid references public.usuarios(id),
  cerrado_en timestamptz,
  motivo_anulacion text check (motivo_anulacion is null or length(btrim(motivo_anulacion)) between 5 and 300),
  check ((estado = 'abierto') = (cerrado_en is null)),
  check ((estado = 'anulado') = (motivo_anulacion is not null))
);
create unique index conteos_corte_uno_abierto on public.conteos_corte ((true)) where estado = 'abierto';
create table public.conteos_corte_partidas (
  id uuid primary key default gen_random_uuid(),
  corte_id uuid not null references public.conteos_corte(id),
  categoria text not null check (categoria in ('materia_prima', 'ingrediente', 'granel', 'sacos', 'big_bag', 'descarte', 'retenido')),
  silo_id uuid references public.silos(id),
  lote_id uuid references public.lotes_producidos(id),
  ubicacion text check (ubicacion is null or length(ubicacion) <= 80),
  unidades integer check (unidades is null or unidades between 0 and 200000),
  contado_kg numeric not null check (contado_kg between 0 and 50000000),
  metodo text not null check (metodo in ('balanza', 'altura', 'unidades', 'visual')),
  teorico_kg numeric not null,
  responsable text not null check (length(btrim(responsable)) between 3 and 80),
  nota text check (nota is null or length(nota) <= 300),
  registrado_por uuid references public.usuarios(id) default auth.uid(),
  registrado_en timestamptz not null default now(),
  -- Corregir no borra: la partida anterior queda anulada con su fecha y su autor.
  anulada_en timestamptz,
  anulada_por uuid references public.usuarios(id),
  check (num_nonnulls(silo_id, lote_id) = 1)
);
create unique index conteos_corte_partida_silo on public.conteos_corte_partidas (corte_id, silo_id) where silo_id is not null and anulada_en is null;
create unique index conteos_corte_partida_lote on public.conteos_corte_partidas (corte_id, lote_id) where lote_id is not null and anulada_en is null;
create index conteos_corte_partidas_silo on public.conteos_corte_partidas (silo_id);
create index conteos_corte_partidas_lote on public.conteos_corte_partidas (lote_id);
alter table public.conteos_corte enable row level security;
alter table public.conteos_corte_partidas enable row level security;
revoke all on public.conteos_corte, public.conteos_corte_partidas from public, anon, authenticated;

-- Saldo en libros a una hora: la suma de los movimientos registrados hasta entonces.
create function public.saldo_libros_al(p_silo uuid, p_lote uuid, p_corte timestamptz) returns numeric
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select round(coalesce(sum(m.kg), 0), 1) from public.movimientos_lote m join public.lotes_producidos l on l.id = m.lote_id
   where m.creado_en <= p_corte and (l.id = p_lote or l.silo_id = p_silo)
$$;

create function public.conteo_corte_abrir(p_corte timestamptz, p_nota text default null) returns uuid
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare v uuid;
begin
  if not public.ve_balance_planta() then raise exception 'El conteo general lo abre producción, gerencia o el administrador.' using errcode = '42501'; end if;
  if p_corte is null or p_corte > now() then raise exception 'La hora de corte no puede ser futura.'; end if;
  if p_corte < now() - interval '3 days' then raise exception 'El corte puede tener hasta 3 días.'; end if;
  if exists (select 1 from public.conteos_corte where estado = 'abierto') then raise exception 'Ya hay un conteo abierto: ciérrelo o anúlelo antes de abrir otro.'; end if;
  insert into public.conteos_corte (corte, nota) values (p_corte, nullif(btrim(p_nota), '')) returning id into v;
  return v;
end $$;

-- Anota una ubicación. A ciegas: no devuelve el saldo en libros; se compara al cerrar.
create function public.conteo_corte_anotar(p_conteo uuid, p_datos jsonb) returns uuid
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare c public.conteos_corte; s public.silos; l public.lotes_producidos; v uuid; v_kg numeric; v_uni integer; v_silo uuid; v_lote uuid; v_ant uuid;
begin
  if not (public.opera_planta() or public.puede_registrar_lotes()) then
    raise exception 'El conteo lo anotan planta, producción, almacén o el administrador.' using errcode = '42501';
  end if;
  select * into c from public.conteos_corte where id = p_conteo for update;
  if c.id is null then raise exception 'El conteo no existe.'; end if;
  if c.estado <> 'abierto' then raise exception 'El conteo ya no está abierto.'; end if;
  begin
    v_silo := nullif(p_datos ->> 'silo_id', '')::uuid; v_lote := nullif(p_datos ->> 'lote_id', '')::uuid;
    v_uni := nullif(p_datos ->> 'unidades', '')::integer; v_kg := round(nullif(p_datos ->> 'kg', '')::numeric, 1);
  exception when data_exception then raise exception 'Hay un dato mal escrito: revise los números.'; end;
  if num_nonnulls(v_silo, v_lote) <> 1 then raise exception 'Elija el silo o el lote contado.'; end if;
  if length(btrim(coalesce(p_datos ->> 'responsable', ''))) < 3 then raise exception 'Escriba quién hizo el conteo.'; end if;
  if coalesce(p_datos ->> 'metodo', '') not in ('balanza', 'altura', 'unidades', 'visual') then raise exception 'Elija cómo se midió.'; end if;
  if v_silo is not null then
    select * into s from public.silos where id = v_silo and activo;
    if s.id is null then raise exception 'El silo no existe o está inactivo.'; end if;
    if v_kg is null then raise exception 'Escriba los kg contados.'; end if;
    if s.capacidad_kg > 0 and v_kg > s.capacidad_kg * 1.1 then raise exception 'El conteo pasa la capacidad de %. Revíselo.', s.codigo; end if;
  else
    select * into l from public.lotes_producidos where id = v_lote and presentacion <> 'granel';
    if l.id is null then raise exception 'Elija un lote en sacos o big bags; el granel se cuenta por silo.'; end if;
    if v_uni is null then raise exception 'Escriba cuántos sacos o big bags contó.'; end if;
    v_kg := coalesce(v_kg, v_uni * public.kg_por_unidad(l.presentacion));
  end if;
  update public.conteos_corte_partidas set anulada_en = now(), anulada_por = auth.uid()
   where corte_id = c.id and anulada_en is null and (silo_id = v_silo or lote_id = v_lote);
  insert into public.conteos_corte_partidas (corte_id, categoria, silo_id, lote_id, ubicacion, unidades, contado_kg, metodo, teorico_kg, responsable, nota)
  values (c.id,
          case when v_lote is not null then case when l.estado in ('retenido', 'rechazado') then 'retenido' when l.presentacion like 'big_bag%' then 'big_bag' else 'sacos' end
               else coalesce((select case x.clase when 'materia_prima' then 'materia_prima' when 'aditivo' then 'ingrediente'
                                           when 'subproducto' then case when exists (select 1 from public.motivos_planta m where m.silo_id = v_silo and m.destino = 'his_ext') then 'ingrediente' else 'descarte' end
                                           else 'granel' end
                                from public.lotes_producidos x where x.silo_id = v_silo order by x.creado_en desc limit 1), 'granel') end,
          v_silo, v_lote, nullif(btrim(p_datos ->> 'ubicacion'), ''), v_uni, v_kg, p_datos ->> 'metodo',
          public.saldo_libros_al(v_silo, v_lote, c.corte), btrim(p_datos ->> 'responsable'), nullif(btrim(p_datos ->> 'nota'), ''))
  returning id into v;
  return v;
end $$;

create function public.conteo_corte_terminar(p_conteo uuid, p_anular text default null) returns void
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare c public.conteos_corte;
begin
  if not public.ve_balance_planta() then raise exception 'El conteo general lo cierra producción, gerencia o el administrador.' using errcode = '42501'; end if;
  select * into c from public.conteos_corte where id = p_conteo for update;
  if c.id is null or c.estado <> 'abierto' then raise exception 'El conteo no está abierto.'; end if;
  if p_anular is null and not exists (select 1 from public.conteos_corte_partidas where corte_id = c.id and anulada_en is null) then
    raise exception 'Anote al menos una ubicación antes de cerrar.';
  end if;
  if p_anular is not null and length(btrim(p_anular)) < 5 then raise exception 'Escriba el motivo para anular.'; end if;
  -- El saldo en libros se vuelve a tomar al cerrar: sigue siendo el de la hora de corte.
  update public.conteos_corte_partidas p set teorico_kg = public.saldo_libros_al(p.silo_id, p.lote_id, c.corte) where p.corte_id = c.id and p.anulada_en is null;
  update public.conteos_corte set estado = case when p_anular is null then 'cerrado' else 'anulado' end, cerrado_en = now(), cerrado_por = auth.uid(),
         motivo_anulacion = btrim(p_anular) where id = c.id;
end $$;

-- Lo que hay que contar y lo contado. Con el conteo abierto no se muestra el saldo en libros.
create function public.conteo_corte_ver(p_conteo uuid default null) returns jsonb
language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare c public.conteos_corte;
begin
  if not (public.opera_planta() or public.puede_registrar_lotes() or public.ve_balance_planta()) then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  if p_conteo is not null then select * into c from public.conteos_corte where id = p_conteo;
  else select * into c from public.conteos_corte where estado <> 'anulado' order by (estado = 'abierto') desc, corte desc limit 1; end if;
  return jsonb_build_object(
    'conteo', case when c.id is not null then jsonb_build_object('id', c.id, 'corte', c.corte, 'estado', c.estado, 'nota', c.nota, 'cerrado_en', c.cerrado_en) end,
    'anteriores', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'corte', x.corte, 'estado', x.estado) order by x.corte desc), '[]')
                     from (select * from public.conteos_corte order by corte desc limit 12) x),
    'partidas', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'categoria', p.categoria, 'silo_id', p.silo_id, 'lote_id', p.lote_id,
                          'nombre', coalesce(s.codigo, l.codigo), 'producto', coalesce(pr.nombre, sp.nombre), 'ubicacion', p.ubicacion, 'unidades', p.unidades, 'contado_kg', p.contado_kg,
                          'metodo', p.metodo, 'responsable', p.responsable, 'nota', p.nota, 'registrado_en', p.registrado_en,
                          'teorico_kg', case when c.estado = 'cerrado' then p.teorico_kg end,
                          'diferencia_kg', case when c.estado = 'cerrado' then p.contado_kg - p.teorico_kg end) order by p.categoria, coalesce(s.codigo, l.codigo)), '[]')
                   from public.conteos_corte_partidas p left join public.silos s on s.id = p.silo_id left join public.productos sp on sp.id = s.producto_id
                   left join public.lotes_producidos l on l.id = p.lote_id left join public.productos pr on pr.id = l.producto_id
                  where p.corte_id = c.id and p.anulada_en is null),
    'silos', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'nombre', s.codigo, 'detalle', s.nombre) order by s.codigo), '[]') from public.silos s where s.activo),
    'lotes', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'nombre', l.codigo, 'detalle', pr.nombre, 'presentacion', l.presentacion,
                       'estado', l.estado, 'ubicacion', l.nave) order by pr.nombre, l.codigo), '[]')
                from public.lotes_producidos l join public.productos pr on pr.id = l.producto_id
               where l.presentacion <> 'granel' and (l.saldo_kg > 0 or (c.id is not null and public.saldo_libros_al(null, l.id, c.corte) > 0))),
    -- Fuera del conteo: lo cargado ya salió de los libros del lote. Se muestra aparte para no contarlo dos veces.
    'aparte', (select coalesce(jsonb_agg(to_jsonb(z) order by z.situacion, z.mision), '[]') from (
                 select case when a.salida_porteria is null and a.etapa::text = 'programado' then 'cargado' else 'transito' end as situacion, m.codigo as mision, sum(g.kg) as kg
                   from public.cargas_lote g join public.asignaciones a on a.id = g.asignacion_id join public.misiones m on m.id = a.mision_id
                  where a.etapa::text not in ('entregado', 'cancelado') and coalesce(a.tramo, 1) = 1 group by 1, m.codigo) z));
end $$;

-- Un conteo con corte ya cerrado también cuenta como control físico del silo, a la hora del corte. Lo estimado a la vista no.
create or replace function public.controles_fisicos_silo(p_silo uuid)
 returns table(momento timestamp with time zone, tipo text, fisico_kg numeric)
 language sql stable security definer set search_path to 'public', 'pg_temp'
as $function$
  select k.hasta, 'cierre', 0::numeric from public.cierres_lote_silo k where k.silo_id = p_silo and k.anulado_en is null
  union all
  select c.contado_en, 'conteo', c.kg_contado from public.conteos_silo c
   where c.silo_id = p_silo and c.estado in ('ok', 'aprobado')
     and not exists (select 1 from public.cierres_lote_silo k where k.conteo_silo_id = c.id and k.anulado_en is null)
  union all
  select k.corte, 'conteo', p.contado_kg from public.conteos_corte_partidas p join public.conteos_corte k on k.id = p.corte_id
   where p.silo_id = p_silo and p.anulada_en is null and k.estado = 'cerrado' and p.metodo <> 'visual'
$function$;

-- Un conteo comprueba la existencia de ese momento, no la producción anterior. La producción solo pasa a comprobada entre dos
-- controles físicos y con los sacos del período pesados: el peso nominal repite el estimado. Devuelve lo que falta, o nada.
create function public.evidencia_produccion_silo(p_silo uuid, p_desde timestamptz, p_hasta timestamptz) returns text
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select case when p_hasta is null then 'Falta un cierre o conteo del silo'
              when p_desde is null then 'Falta un conteo inicial del silo'
              when exists (select 1 from public.movimientos_lote m join public.lotes_producidos l on l.id = m.lote_id left join public.envasados_silo v on v.id = m.envasado_silo_id
                            where l.silo_id = p_silo and m.tipo = 'consumo' and m.creado_en > p_desde and m.creado_en <= p_hasta
                              and v.anulado_en is null and coalesce(v.peso_origen, 'nominal') <> 'pesado') then 'Sacos con peso nominal, sin pesar' end
$$;

create or replace function public.turno_origen_produccion(p_turno uuid)
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  t public.turnos_planta;
  v_horas jsonb;
  v_silos jsonb;
begin
  if not public.lee_planta() then raise exception 'Sin permiso para ver el turno.' using errcode = '42501'; end if;
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null or not exists (select 1 from public.lineas_planta where id = t.linea_id and registro_produccion = 'estimado') then
    return jsonb_build_object('aplica', false);
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('id', x ->> 'id', 'nombre', x ->> 'nombre', 'horas', x -> 'marcha_h', 'arranque', x -> 'arranque', 'parada', x -> 'parada',
           'categoria', public.categoria_horas(x ->> 'fuente', (x ->> 'arranque')::timestamptz, public.iot_medicion_oficial((x ->> 'id')::uuid, t.abierto_en)),
           'motivo', h.motivo_sin_reloj) order by x ->> 'nombre'), '[]')
    into v_horas
    from jsonb_array_elements(public.horas_equipos_turno(t.id) -> 'equipos') x
    left join public.horas_efectivas_turno h on h.turno_id = t.id and h.equipo_id = (x ->> 'id')::uuid
   where coalesce((x ->> 'capacidad_kg_h')::numeric, 0) > 0;
  -- Lo que el turno sumó a cada silo y si después hubo un cierre en cero o un conteo.
  select coalesce(jsonb_agg(jsonb_build_object('silo', q.codigo, 'kg', q.kg,
           'control', case when c.momento is not null and v.falta is null then jsonb_build_object('tipo', c.tipo, 'fecha', c.momento) end,
           'posterior', case when c.momento is not null then jsonb_build_object('tipo', c.tipo, 'fecha', c.momento) end,
           'falta', case when c.momento is not null then v.falta end) order by q.codigo), '[]')
    into v_silos
    from (select e.silo_id, s.codigo, sum(e.kg) as kg, min(e.registrado_en) as primero, max(e.registrado_en) as ultimo
            from public.eventos_turno e join public.silos s on s.id = e.silo_id
           where e.turno_id = t.id and e.tipo = 'llenado' and e.anulado_en is null group by 1, 2) q
    left join lateral (select x.* from public.controles_fisicos_silo(q.silo_id) x where x.momento > q.ultimo order by x.momento limit 1) c on true
    left join lateral (select max(x.momento) as momento from public.controles_fisicos_silo(q.silo_id) x where x.momento <= q.primero) a on true
    left join lateral (select public.evidencia_produccion_silo(q.silo_id, a.momento, c.momento) as falta) v on true;
  return jsonb_build_object('aplica', true, 'horas', v_horas, 'silos', v_silos,
    'calculada_kg', (select coalesce(sum((x ->> 'kg')::numeric), 0) from jsonb_array_elements(v_silos) x),
    'exige_reloj', public.control_activo('exigir_arranque_parada'),
    'rechazados', (select coalesce(jsonb_agg(jsonb_build_object('fecha', r.creado_en, 'mensaje', r.mensaje, 'horas', r.horas, 'marcha_desde', r.marcha_desde,
                             'jefe', j.nombre, 'usuario', u.nombre) order by r.creado_en), '[]')
                     from public.cierres_rechazados_turno r left join public.jefes_turno j on j.id = r.jefe_id left join public.usuarios u on u.id = r.registrado_por
                    where r.turno_id = t.id));
end $$;

create or replace function public.produccion_calculada_comprobada()
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if not (public.lee_planta() or public.ve_balance_planta()) then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  return (
    with sil as (
      select s.id, s.codigo, s.capacidad_kg, round(public.saldo_silo(s.id), 1) as saldo,
             u.momento as b, u.tipo as b_tipo, coalesce(u.fisico_kg, 0) as b_kg, a.momento as a, coalesce(a.fisico_kg, 0) as a_kg,
             public.evidencia_produccion_silo(s.id, a.momento, u.momento) as falta
        from public.silos s join public.lineas_planta l on l.id = s.linea_id and l.registro_produccion = 'estimado'
        left join lateral (select * from public.controles_fisicos_silo(s.id) c order by c.momento desc limit 1) u on true
        left join lateral (select * from public.controles_fisicos_silo(s.id) c where c.momento < u.momento order by c.momento desc limit 1) a on true
       where s.activo
    ), mov as (
      select l.silo_id, m.creado_en, m.kg,
             case when m.tipo = 'produccion' or (m.tipo = 'anulacion_envasado' and e.tipo = 'llenado') then 'calculada'
                  when m.tipo in ('consumo', 'anulacion_consumo') then 'envasada'
                  when m.tipo in ('ajuste', 'correccion') then 'libros' else 'otras' end as g
        from public.movimientos_lote m join public.lotes_producidos l on l.id = m.lote_id left join public.eventos_turno e on e.id = m.evento_turno_id
       where l.silo_id in (select id from sil)
    ), sumas as (
      select s.id,
             coalesce(sum(m.kg) filter (where g = 'calculada'), 0) as calc_t,
             - coalesce(sum(m.kg) filter (where g = 'envasada'), 0) as env_t,
             coalesce(sum(m.kg) filter (where g = 'calculada' and m.creado_en <= s.b and (s.a is null or m.creado_en > s.a)), 0) as calc_c,
             - coalesce(sum(m.kg) filter (where g = 'envasada' and m.creado_en <= s.b and (s.a is null or m.creado_en > s.a)), 0) as env_c,
             coalesce(sum(m.kg) filter (where g = 'otras' and m.creado_en <= s.b and (s.a is null or m.creado_en > s.a)), 0) as otras_c,
             max(m.creado_en) filter (where g = 'envasada' and m.kg < 0) as ult_env
        from sil s left join mov m on m.silo_id = s.id group by s.id
    )
    select coalesce(jsonb_agg(jsonb_build_object('silo_id', s.id, 'silo', s.codigo, 'capacidad_kg', s.capacidad_kg, 'saldo_kg', s.saldo,
             'exceso_kg', case when s.capacidad_kg > 0 and s.saldo > s.capacidad_kg then round(s.saldo - s.capacidad_kg, 1) end,
             'ultimo_envasado', x.ult_env,
             'sin_comprobar', jsonb_build_object('desde', null, 'calculada_kg', round(x.calc_t - case when s.b is not null and s.falta is null then x.calc_c else 0 end, 1),
                 'envasada_kg', round(x.env_t - case when s.b is not null and s.falta is null then x.env_c else 0 end, 1)),
             'conciliado', z.c, 'comprobado', case when s.falta is null then z.c end) order by s.codigo), '[]')
      from sil s join sumas x on x.id = s.id
      cross join lateral (select case when s.b is not null then jsonb_build_object('desde', s.a, 'hasta', s.b, 'control', s.b_tipo, 'fisico_kg', s.b_kg, 'falta', s.falta,
                 'calculada_kg', round(x.calc_c, 1), 'comprobada_kg', round(x.env_c + s.b_kg - s.a_kg - x.otras_c, 1),
                 'diferencia_kg', round(x.env_c + s.b_kg - s.a_kg - x.otras_c - x.calc_c, 1)) end as c) z);
end $$;

create function public.confiabilidad_planta() returns jsonb
language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare
  v_silos jsonb; v_sacos jsonb; v_controles jsonb; v_prod jsonb; v_teorico numeric; v_contado numeric; v_pend integer;
  v_hoy date := (now() at time zone 'America/La_Paz')::date;
begin
  if not public.ve_balance_planta() then raise exception 'La confiabilidad la ven producción, gerencia y el administrador.' using errcode = '42501'; end if;

  -- Existencias: en libros frente al último conteo. Un cierre en cero prueba que el silo quedó vacío, no lo que entró después.
  select coalesce(jsonb_agg(to_jsonb(q) order by q.silo), '[]') into v_silos from (
    select s.id as silo_id, s.codigo as silo, coalesce(sp.nombre, x.producto) as producto, s.capacidad_kg, round(public.saldo_silo(s.id), 1) as teorico_kg,
           case when s.capacidad_kg > 0 and public.saldo_silo(s.id) > s.capacidad_kg then round(public.saldo_silo(s.id) - s.capacidad_kg, 1) end as exceso_kg,
           u.momento as contado_en, u.tipo as control, u.fisico_kg, u.libros_kg, u.fisico_kg - u.libros_kg as diferencia_kg,
           case when u.libros_kg > 0 then round((u.fisico_kg - u.libros_kg) / u.libros_kg * 100, 1) end as diferencia_pct,
           extract(day from now() - u.momento)::int as dias
      from public.silos s left join public.productos sp on sp.id = s.producto_id
      left join lateral (select string_agg(distinct p.nombre, ', ') as producto from public.lotes_producidos l join public.productos p on p.id = l.producto_id where l.silo_id = s.id and l.saldo_kg > 0) x on true
      left join lateral (
        select * from (
          select k.hasta as momento, 'cierre' as tipo, 0::numeric as fisico_kg, k.saldo_sistema_kg as libros_kg from public.cierres_lote_silo k where k.silo_id = s.id and k.anulado_en is null
          union all select c.contado_en, case when c.estado = 'por_aprobar' then 'conteo por aprobar' else 'conteo' end, c.kg_contado, c.kg_sistema from public.conteos_silo c
                     where c.silo_id = s.id and c.estado <> 'recontar' and not exists (select 1 from public.cierres_lote_silo k where k.conteo_silo_id = c.id)
          union all select k.corte, case p.metodo when 'visual' then 'a la vista' else 'conteo' end, p.contado_kg, p.teorico_kg from public.conteos_corte_partidas p join public.conteos_corte k on k.id = p.corte_id
                     where p.silo_id = s.id and p.anulada_en is null and k.estado = 'cerrado') z order by momento desc limit 1) u on true
     where s.activo) q
   where q.teorico_kg > 0 or q.contado_en is not null;

  select jsonb_build_object('lotes', count(*), 'unidades', coalesce(sum(l.saldo_unidades), 0), 'teorico_kg', coalesce(sum(l.saldo_kg), 0),
                            'lotes_contados', count(u.kg), 'fisico_kg', sum(u.kg), 'contado_en', max(u.corte),
                            'verificado_kg', coalesce(sum(least(u.kg, l.saldo_kg)) filter (where u.corte > now() - interval '7 days'), 0),
                            'diferencia_kg', sum(u.kg - u.libros)) into v_sacos
    from public.lotes_producidos l
    left join lateral (select p.contado_kg as kg, p.teorico_kg as libros, k.corte from public.conteos_corte_partidas p join public.conteos_corte k on k.id = p.corte_id
                        where p.lote_id = l.id and p.anulada_en is null and k.estado = 'cerrado' order by k.corte desc limit 1) u on true
   where l.clase = 'terminado' and l.presentacion <> 'granel' and l.saldo_kg > 0;

  with casos (clave, referencia, detalle, kg, desde, enlace) as (
    select 'existencia_negativa', l.codigo, 'Saldo menor que cero', l.saldo_kg, l.actualizado_en, '/lotes/' || l.id from public.lotes_producidos l where l.saldo_kg < 0
    union all
    select 'silo_sobre_capacidad', x ->> 'silo', 'En libros ' || replace(to_char((x ->> 'teorico_kg')::numeric, 'FM999,999,990'), ',', '.') || ' kg; caben ' || replace(to_char((x ->> 'capacidad_kg')::numeric, 'FM999,999,990'), ',', '.') || ' kg',
           (x ->> 'exceso_kg')::numeric, null::timestamptz, '/produccion/silos/conciliacion' from jsonb_array_elements(v_silos) x where x ->> 'exceso_kg' is not null
    union all
    select 'silo_sin_envasar', s.codigo, 'Lleno en libros desde el ' || to_char(m.ult at time zone 'America/La_Paz', 'DD/MM/YYYY HH24:MI') || ', sin envasado registrado', public.saldo_silo(s.id), m.ult, '/produccion/envasado?silo=' || s.id
      from public.silos s join public.lineas_planta li on li.id = s.linea_id and li.registro_produccion = 'estimado'
      join lateral (select max(m.creado_en) filter (where m.tipo = 'produccion') as ult, max(m.creado_en) filter (where m.tipo = 'consumo') as env
                      from public.movimientos_lote m join public.lotes_producidos l on l.id = m.lote_id where l.silo_id = s.id) m on true
     where s.activo and s.capacidad_kg > 0 and public.saldo_silo(s.id) >= s.capacidad_kg and m.ult < now() - interval '24 hours' and coalesce(m.env, '-infinity') < m.ult
    union all
    select 'sin_conteo', x ->> 'silo', case when x ->> 'control' = 'a la vista' then 'Solo estimado a la vista' else coalesce('Último control hace ' || (x ->> 'dias') || ' días', 'Nunca se contó') end, (x ->> 'teorico_kg')::numeric, (x ->> 'contado_en')::timestamptz, '/produccion/confiabilidad/conteo'
      from jsonb_array_elements(v_silos) x where (x ->> 'teorico_kg')::numeric > 0 and (coalesce((x ->> 'dias')::int, 999) > 7 or x ->> 'control' = 'a la vista')
    union all
    select 'produccion_capacidad', li.nombre || ' · ' || to_char(t.fecha, 'DD/MM/YYYY') || coalesce(' · ' || tp.nombre, ''),
           replace(to_char(g.kg, 'FM999,999,990'), ',', '.') || ' kg en ' || replace(d.h::text, '.', ',') || ' h; la línea hace hasta ' || replace(to_char(li.capacidad_kg_h * d.h, 'FM999,999,990'), ',', '.') || ' kg',
           g.kg - li.capacidad_kg_h * d.h, t.cerrado_en, '/produccion/turnos/' || t.id
      from public.turnos_planta t join public.lineas_planta li on li.id = t.linea_id left join public.turnos_plantilla tp on tp.id = t.turno_id
      join lateral (select sum(e.kg) as kg from public.eventos_turno e where e.turno_id = t.id and e.anulado_en is null and e.tipo in ('envasado', 'llenado')) g on true
      join lateral (select (public.duracion_turno_interna(t.id) ->> 'horas')::numeric as h) d on true
     where t.estado <> 'abierto' and t.fecha >= v_hoy - 30 and li.capacidad_kg_h > 0 and d.h > 0
       and g.kg > li.capacidad_kg_h * d.h * (1 + public.control_valor('turno_capacidad_margen_pct', 10) / 100)
    union all
    select 'horas_incompatibles', li.nombre || ' · ' || to_char(t.fecha, 'DD/MM/YYYY') || coalesce(' · ' || tp.nombre, ''),
           case when h.n = 0 then 'Producción estimada sin horas anotadas' else 'Una extrusora con ' || replace(round(h.max, 2)::text, '.', ',') || ' h en un turno de ' || replace(d.h::text, '.', ',') || ' h' end,
           g.kg, t.cerrado_en, '/produccion/turnos/' || t.id
      from public.turnos_planta t join public.lineas_planta li on li.id = t.linea_id and li.registro_produccion = 'estimado' left join public.turnos_plantilla tp on tp.id = t.turno_id
      join lateral (select sum(e.kg) as kg from public.eventos_turno e where e.turno_id = t.id and e.anulado_en is null and e.tipo = 'llenado') g on true
      join lateral (select (public.duracion_turno_interna(t.id) ->> 'horas')::numeric as h) d on true
      join lateral (select count(*) filter (where e.horas is not null) as n, max(e.horas) as max from public.horas_efectivas_turno e where e.turno_id = t.id) h on true
     where t.estado <> 'abierto' and t.fecha >= v_hoy - 30 and g.kg > 0 and (h.n = 0 or h.max > d.h + 0.5)
    union all
    select 'registro_duplicado', 'Recepción · ticket ' || r.ticket_entrada, count(*) || ' recepciones con el mismo ticket, placa y peso bruto', max(r.neto_kg), min(r.creado_en), '/produccion/recepciones'
      from public.recepciones_planta r where r.anulada_en is null and r.ticket_entrada is not null and r.bruto_kg > 0 group by r.ticket_entrada, r.placa, r.bruto_kg having count(*) > 1
    union all
    select 'registro_duplicado', 'Envasado · ' || s.codigo, 'Dos envasados de ' || a.unidades || ' sacos con menos de 30 minutos de diferencia', a.kg, b.envasado_en, '/produccion/envasado'
      from public.envasados_silo a join public.envasados_silo b on b.silo_id = a.silo_id and b.unidades = a.unidades and b.presentacion = a.presentacion and b.envasado_en between a.envasado_en and a.envasado_en + interval '30 minutes' and (b.envasado_en, b.id) > (a.envasado_en, a.id)
      join public.silos s on s.id = a.silo_id where a.anulado_en is null and b.anulado_en is null
    union all
    select 'registro_duplicado', z.linea || ' · ' || to_char(z.fecha, 'DD/MM/YYYY'), 'Mismo envasado y mismo consumo que el turno anterior', z.env, z.cerrado_en, '/produccion/turnos/' || z.id
      from (select t.id, t.fecha, t.cerrado_en, li.nombre as linea, g.env, g.con,
                   lag(g.env) over (partition by t.linea_id order by t.abierto_en) as env_a, lag(g.con) over (partition by t.linea_id order by t.abierto_en) as con_a
              from public.turnos_planta t join public.lineas_planta li on li.id = t.linea_id and li.registro_produccion = 'pesado'
              join lateral (select sum(e.kg) filter (where e.tipo = 'envasado') as env, sum(e.kg) filter (where e.tipo = 'consumo') as con from public.eventos_turno e where e.turno_id = t.id and e.anulado_en is null) g on true
             where t.fecha >= v_hoy - 30) z where z.env > 0 and z.env = z.env_a and z.con = z.con_a
    union all
    select 'consumo_sin_declarar', (x ->> 'linea') || ' · ' || to_char((x ->> 'fecha')::date, 'DD/MM/YYYY') || coalesce(' · ' || (x ->> 'turno'), ''), 'HIS-EXT por declarar o confirmar' || coalesce('. Responsable: ' || (x ->> 'responsable'), ''),
           (x ->> 'pendiente_kg')::numeric, (x ->> 'cerrado_en')::timestamptz, '/produccion/turnos/' || (x ->> 'turno_id') from jsonb_array_elements(public.his_ext_por_declarar()) x
    union all
    select 'consumo_sin_declarar', li.nombre || ' · ' || to_char(t.fecha, 'DD/MM/YYYY') || coalesce(' · ' || tp.nombre, ''), 'Envasó producto y no tiene consumo de materia prima ni mermas', g.env, t.cerrado_en, '/produccion/turnos/' || t.id
      from public.turnos_planta t join public.lineas_planta li on li.id = t.linea_id left join public.turnos_plantilla tp on tp.id = t.turno_id
      join lateral (select sum(e.kg) filter (where e.tipo = 'envasado') as env, coalesce(sum(e.kg) filter (where e.tipo = 'consumo'), 0) as con from public.eventos_turno e where e.turno_id = t.id and e.anulado_en is null) g on true
     where t.cerrado_en < now() - interval '12 hours' and t.fecha >= v_hoy - 30 and g.env > 0 and g.con = 0
    union all
    select 'envasado_sin_existencia', s.codigo || ' · ' || v.unidades || ' sacos', 'Se envasó más de lo que había en libros; la diferencia entró como ajuste', sum(m.kg), v.envasado_en, '/produccion/envasado'
      from public.movimientos_lote m join public.envasados_silo v on v.id = m.envasado_silo_id and v.anulado_en is null join public.silos s on s.id = v.silo_id
     where m.tipo = 'ajuste' group by v.id, s.codigo, v.unidades, v.envasado_en having sum(m.kg) > 0
    union all
    select 'liberado_sin_respaldo', l.codigo, 'Liberado sin análisis propio ni de su lote de origen', l.saldo_kg, l.creado_en, '/lotes/' || l.id
      from public.lotes_producidos l
     where l.clase = 'terminado' and l.estado = 'liberado' and l.saldo_kg > 0
       and not exists (select 1 from public.analisis_lote a
                        where (a.valores <> '{}'::jsonb or cardinality(a.archivos) > 0)
                          and (a.lote_id = l.id or a.lote_id in (select (p ->> 'origen_id')::uuid from public.envasados_silo v cross join lateral jsonb_array_elements(coalesce(v.detalle -> 'partes', '[]')) p
                                                                  where v.anulado_en is null and p ->> 'lote_id' = l.id::text)))
    union all
    select 'lote_comprometido', l.codigo, 'Recibió producción el ' || to_char(g.desde at time zone 'America/La_Paz', 'DD/MM/YYYY HH24:MI') || ' después de liberado; falta ' || r.falta, g.kg, g.desde, '/lotes/' || l.id
      from public.lotes_producidos l cross join lateral public.lote_agregado_tras_liberar(l.id) g cross join lateral (select public.lote_controles_por_repetir(l.id) as falta) r
     where l.clase = 'terminado' and l.presentacion = 'granel' and l.fecha_produccion >= v_hoy - 60 and g.kg > 0 and r.falta is not null
    union all
    select 'lote_comprometido', x.codigo, 'Sacos que salieron de ' || l.codigo || ' después de esa producción', sum((p ->> 'kg')::numeric), min(v.envasado_en), '/lotes/' || x.id
      from public.lotes_producidos l cross join lateral public.lote_agregado_tras_liberar(l.id) g
      join public.envasados_silo v on v.anulado_en is null and v.envasado_en > g.desde cross join lateral jsonb_array_elements(coalesce(v.detalle -> 'partes', '[]')) p
      join public.lotes_producidos x on x.id = (p ->> 'lote_id')::uuid
     where p ->> 'origen_id' = l.id::text and l.clase = 'terminado' and l.presentacion = 'granel' and l.fecha_produccion >= v_hoy - 60 and g.kg > 0 and public.lote_controles_por_repetir(l.id) is not null
     group by x.id, x.codigo, l.codigo
    union all
    select 'lote_sin_analisis', l.codigo, case l.estado when 'en_produccion' then 'En producción' when 'en_analisis' then 'En análisis' else 'Retenido' end || ', sin análisis registrado', l.saldo_kg, l.creado_en, '/lotes/' || l.id
      from public.lotes_producidos l where l.clase = 'terminado' and l.estado <> 'liberado' and l.saldo_kg > 0 and not exists (select 1 from public.analisis_lote a where a.lote_id = l.id)
    union all
    select 'despacho_sin_autorizacion', m.codigo || ' · ' || l.codigo, 'Se cargó un lote que no está liberado (' || replace(l.estado, '_', ' ') || ')', c.kg, coalesce(a.fin_carga, c.creado_en), '/almacen/' || a.id
      from public.cargas_lote c join public.lotes_producidos l on l.id = c.lote_producido_id and l.estado <> 'liberado' join public.asignaciones a on a.id = c.asignacion_id and a.etapa::text <> 'cancelado' join public.misiones m on m.id = a.mision_id
    union all
    select 'despacho_sin_autorizacion', m.codigo, 'Salió de Portería sin la carga cerrada', null, a.salida_porteria, '/almacen/' || a.id
      from public.asignaciones a join public.misiones m on m.id = a.mision_id where a.salida_porteria is not null and a.fin_carga is null and a.etapa::text <> 'cancelado' and coalesce(a.tramo, 1) = 1
    union all
    select 'diferencia_sin_justificar', s.codigo, 'Conteo con diferencia por aprobar o recontar', c.diferencia_kg, c.contado_en, '/produccion/silos' from public.conteos_silo c join public.silos s on s.id = c.silo_id where c.estado in ('por_aprobar', 'recontar')
    union all
    select 'diferencia_sin_justificar', x ->> 'silo', 'El último conteo difiere del saldo en libros', (x ->> 'diferencia_kg')::numeric, (x ->> 'contado_en')::timestamptz, '/produccion/confiabilidad/conteo'
      from jsonb_array_elements(v_silos) x where x ->> 'control' in ('conteo', 'a la vista') and abs((x ->> 'diferencia_kg')::numeric) > greatest(1, (x ->> 'libros_kg')::numeric * public.tolerancia_conteo_silo((x ->> 'silo_id')::uuid) / 100)
    union all
    select 'turno_pendiente', li.nombre || ' · ' || to_char(t.fecha, 'DD/MM/YYYY') || coalesce(' · ' || tp.nombre, ''), 'Cerrado sin aprobar: sus kilos pueden cambiar', g.kg, t.cerrado_en, '/produccion/turnos/' || t.id
      from public.turnos_planta t join public.lineas_planta li on li.id = t.linea_id left join public.turnos_plantilla tp on tp.id = t.turno_id
      join lateral (select sum(e.kg) as kg from public.eventos_turno e where e.turno_id = t.id and e.anulado_en is null and e.tipo in ('envasado', 'llenado')) g on true where t.estado = 'cerrado'
    union all
    select 'movimiento_sin_respaldo', l.codigo, 'Sacos producidos sin materia prima asociada: el rastro se corta aquí', l.kg_producidos, l.creado_en, '/produccion/trazabilidad?codigo=' || l.codigo
      from public.lotes_producidos l where l.clase = 'terminado' and l.origen = 'produccion' and l.presentacion <> 'granel' and l.kg_producidos > 0 and l.fecha_produccion >= v_hoy - 30
       and not exists (select 1 from public.lotes_entrada_lote(l.id))
    union all
    select 'movimiento_sin_respaldo', m.codigo || ' · ' || c.lote, 'Carga anotada con un lote que no existe en el ERP', c.kg, c.creado_en, '/almacen/' || a.id
      from public.cargas_lote c join public.asignaciones a on a.id = c.asignacion_id join public.misiones m on m.id = a.mision_id
     where c.lote_producido_id is null and a.etapa::text <> 'cancelado' and not exists (select 1 from public.lotes_producidos l where upper(btrim(l.codigo)) = upper(btrim(c.lote)))
  ), catalogo (orden, clave, nombre, nivel, hoy, efecto) as (values
    (1, 'silo_sobre_capacidad', 'Silos sobre su capacidad', 'advertencia', 'avisa', 'Bloquear impediría cerrar el turno: conviene mantener el aviso.'),
    (2, 'lote_comprometido', 'Producción agregada a un lote ya liberado', 'bloqueo', 'vuelve a análisis', 'Desde el 24/12 el lote nuevo vuelve solo a análisis. Los anteriores los decide Calidad.'),
    (3, 'liberado_sin_respaldo', 'Lotes liberados sin análisis', 'bloqueo', 'avisa', 'Como bloqueo, estos lotes no podrían cargarse hasta tener su análisis.'),
    (4, 'despacho_sin_autorizacion', 'Despachos sin liberación o sin carga cerrada', 'bloqueo', case when public.exi_calidad_obligatoria() then 'bloquea' else 'avisa' end, 'Se enciende con «Calidad obligatoria». Frenaría la carga de lotes no liberados.'),
    (5, 'existencia_negativa', 'Existencias negativas', 'bloqueo', 'bloquea', 'La base ya rechaza un saldo menor que cero.'),
    (6, 'consumo_sin_declarar', 'Consumos sin declarar', 'bloqueo', 'bloquea la aprobación', 'El turno se cierra, pero no se aprueba hasta declarar el HIS-EXT. En leche solo avisa.'),
    (7, 'envasado_sin_existencia', 'Envasados sin existencia suficiente', 'bloqueo', case when public.control_activo('envasado_tope_silo') then 'bloquea' else 'avisa' end, 'Encenderlo solo después del conteo físico: con saldos errados frenaría envasados correctos.'),
    (8, 'diferencia_sin_justificar', 'Diferencias de inventario sin justificar', 'advertencia', 'avisa', 'No se convierte en merma: queda abierta hasta explicarla.'),
    (9, 'sin_conteo', 'Ubicaciones sin conteo en 7 días', 'advertencia', 'avisa', 'Sin conteo, el saldo es solo contable.'),
    (10, 'silo_sin_envasar', 'Silos llenos sin envasado registrado', 'advertencia', 'avisa', 'Un envasado que se anota tarde manda la producción nueva a otro silo.'),
    (11, 'produccion_capacidad', 'Producción mayor que la capacidad', 'advertencia', 'avisa', 'Suele ser un turno que junta producción de varios.'),
    (12, 'horas_incompatibles', 'Horas ausentes o incompatibles con el turno', 'bloqueo', case when public.control_activo('horometro_dentro_turno') then 'bloquea el exceso' else 'avisa' end, 'Desde el 16/12 no se cierra sin horas. Quedan los turnos anteriores.'),
    (13, 'registro_duplicado', 'Posibles registros duplicados', 'advertencia', 'avisa', 'Dos registros iguales pueden ser reales: se revisan, no se anulan solos.'),
    (14, 'movimiento_sin_respaldo', 'Movimientos sin respaldo', 'advertencia', 'avisa', 'Cortan la trazabilidad entre la recepción y el cliente.'),
    (15, 'lote_sin_analisis', 'Lotes pendientes de análisis', 'informativo', 'avisa', 'Pendientes normales del trabajo de Calidad.'),
    (16, 'turno_pendiente', 'Turnos por aprobar', 'informativo', 'avisa', 'Sus kilos son provisionales hasta la aprobación.'))
  select jsonb_agg(jsonb_build_object('clave', c.clave, 'nombre', c.nombre, 'nivel', c.nivel, 'hoy', c.hoy, 'efecto', c.efecto,
                                      'casos', coalesce(k.n, 0), 'kg', k.kg, 'detalle', coalesce(k.d, '[]')) order by c.orden)
    into v_controles
    from catalogo c
    left join lateral (select count(*) as n, round(sum(abs(x.kg)), 1) as kg,
                              jsonb_agg(jsonb_build_object('referencia', x.referencia, 'detalle', x.detalle, 'kg', round(x.kg, 1), 'desde', x.desde, 'enlace', x.enlace) order by x.desde desc nulls first, x.referencia) as d
                         from casos x where x.clave = c.clave) k on true;

  select jsonb_build_object('calculada_kg', coalesce(sum((x -> 'sin_comprobar' ->> 'calculada_kg')::numeric), 0) + coalesce(sum((x -> 'comprobado' ->> 'calculada_kg')::numeric), 0),
                            'sin_comprobar_kg', coalesce(sum((x -> 'sin_comprobar' ->> 'calculada_kg')::numeric), 0),
                            'periodo_calculada_kg', sum((x -> 'comprobado' ->> 'calculada_kg')::numeric), 'comprobada_kg', sum((x -> 'comprobado' ->> 'comprobada_kg')::numeric)) into v_prod
    from jsonb_array_elements(public.produccion_calculada_comprobada()) x;

  select coalesce(sum((x ->> 'teorico_kg')::numeric), 0) + (v_sacos ->> 'teorico_kg')::numeric,
         -- Verificado: lo que un conteo de los últimos 7 días encontró y sigue en libros. Un silo cerrado en cero aporta 0.
         coalesce(sum(least((x ->> 'fisico_kg')::numeric, (x ->> 'teorico_kg')::numeric)) filter (where x ->> 'control' = 'conteo' and (x ->> 'dias')::int < 7), 0) + (v_sacos ->> 'verificado_kg')::numeric
    into v_teorico, v_contado from jsonb_array_elements(v_silos) x;
  select sum((x ->> 'casos')::int) into v_pend from jsonb_array_elements(v_controles) x where x ->> 'clave' not in ('lote_sin_analisis');
  return jsonb_build_object('corte', now(), 'silos', v_silos, 'sacos', v_sacos, 'controles', v_controles, 'produccion', v_prod,
    'cobertura', jsonb_build_object('teorico_kg', round(v_teorico, 1), 'verificado_kg', round(v_contado, 1), 'pendientes', v_pend,
      -- Nunca 100 % mientras quede algo sin contar o un control con casos.
      'pct', case when v_teorico > 0 then least(floor(v_contado / v_teorico * 100), case when v_pend > 0 or v_contado < v_teorico then 99 else 100 end) end));
end $$;

revoke all on function public.evidencia_produccion_silo(uuid, timestamptz, timestamptz), public.saldo_libros_al(uuid, uuid, timestamptz), public.conteo_corte_abrir(timestamptz, text), public.conteo_corte_anotar(uuid, jsonb),
  public.conteo_corte_terminar(uuid, text), public.conteo_corte_ver(uuid), public.confiabilidad_planta() from public, anon, authenticated;
grant execute on function public.conteo_corte_abrir(timestamptz, text), public.conteo_corte_anotar(uuid, jsonb), public.conteo_corte_terminar(uuid, text),
  public.conteo_corte_ver(uuid), public.confiabilidad_planta() to authenticated;

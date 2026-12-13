-- Turnos · E1 (plan «Turnos de planta: cierres de soya y harina», 13-dic-2026): CIERRE DEL DÍA.
-- En una línea con registro «por día» (Soya para leche) los turnos registran solo lo envasado, las paradas y las
-- novedades. A la mañana siguiente el jefe de día registra las mermas pesadas del día (descarte, HIS-EXT y reproceso
-- por motivo) y firma con su PIN; la salida de soya = envasado + mermas (sin reproceso) se calcula sola y se descuenta
-- del silo elegido por orden de llegada de los lotes.
-- Para que la lista, la ficha, el balance, el parte diario y el OEE sigan funcionando, lo del día se guarda en cada
-- turno en proporción a lo envasado («Repartido», eventos con cierre_dia_id). Las mermas que van a silo forman UN lote
-- por día (anclado al primer turno). Los turnos de esa línea se aprueban juntos, con el cierre del día.
-- Reversible: revertir/20271208000100_cierre_dia_soya.sql (se detiene si hay cierres vigentes).

-- ---------------------------------------------------------------------------
-- 1 · Línea: consumo y mermas por turno (como hasta hoy) o por día
-- ---------------------------------------------------------------------------
alter table public.lineas_planta
  add column registro_consumo text not null default 'turno' check (registro_consumo in ('turno', 'dia')),
  add column cierre_dia_desde date,
  add constraint lineas_planta_cierre_dia check (registro_consumo = 'turno' or cierre_dia_desde is not null);
comment on column public.lineas_planta.registro_consumo is
  'turno = cada turno registra consumo y mermas; dia = el Cierre del día los registra una vez (desde cierre_dia_desde).';

-- Soya para leche pasa a «por día» desde el primer día que todavía no tiene consumo ni mermas por turno.
update public.lineas_planta l
   set registro_consumo = 'dia',
       cierre_dia_desde = greatest(
         (now() at time zone 'America/La_Paz')::date - 1,
         coalesce((select max(t.fecha) + 1 from public.turnos_planta t
                    where t.linea_id = l.id
                      and exists (select 1 from public.eventos_turno e
                                   where e.turno_id = t.id and e.tipo in ('consumo', 'merma') and e.anulado_en is null)),
                  (now() at time zone 'America/La_Paz')::date - 1))
 where l.codigo = 'leche';

-- ¿Esa fecha de esa línea se cierra por día?
create or replace function public.linea_cierre_dia(p_linea uuid, p_fecha date)
returns boolean language sql stable security definer
set search_path = public as $$
  select exists (select 1 from public.lineas_planta
                  where id = p_linea and registro_consumo = 'dia' and p_fecha >= cierre_dia_desde)
$$;
revoke execute on function public.linea_cierre_dia(uuid, date) from public, anon;
grant execute on function public.linea_cierre_dia(uuid, date) to authenticated;

-- ---------------------------------------------------------------------------
-- 2 · Cierres del día
-- ---------------------------------------------------------------------------
create table public.cierres_dia_planta (
  id              uuid primary key default gen_random_uuid(),
  uid             uuid not null unique,
  linea_id        uuid not null references public.lineas_planta (id),
  fecha           date not null,
  estado          text not null default 'registrado' check (estado in ('registrado', 'aprobado', 'anulado')),
  silo_id         uuid not null references public.silos (id),
  jefe_id         uuid not null references public.jefes_turno (id),
  envasado_kg     numeric(12, 1) not null check (envasado_kg >= 0),
  descarte_kg     numeric(12, 1) not null default 0 check (descarte_kg >= 0),
  his_ext_kg      numeric(12, 1) not null default 0 check (his_ext_kg >= 0),
  reproceso_kg    numeric(12, 1) not null default 0 check (reproceso_kg >= 0),
  salida_kg       numeric(12, 1) not null check (salida_kg > 0),
  mermas          jsonb not null default '[]',   -- [{motivo_id, motivo, destino, kg}]
  turnos          jsonb not null default '[]',   -- [{turno_id, nombre, envasado_kg, parte_pct}]
  lotes           jsonb not null default '[]',   -- consumo por lote del silo: [{lote_id, codigo, kg}]
  novedades       text check (novedades is null or length(btrim(novedades)) between 2 and 500),
  registrado_por  uuid references public.usuarios (id) on delete set null default auth.uid(),
  registrado_en   timestamptz not null default now(),
  aprobado_por    uuid references public.usuarios (id) on delete set null,
  aprobado_en     timestamptz,
  motivo_aprobacion text check (motivo_aprobacion is null or length(btrim(motivo_aprobacion)) between 5 and 300),
  anulado_por     uuid references public.usuarios (id) on delete set null,
  anulado_en      timestamptz,
  motivo_anulacion text check (motivo_anulacion is null or length(btrim(motivo_anulacion)) between 3 and 300),
  constraint cierres_dia_anulado check ((estado = 'anulado') = (anulado_en is not null)),
  constraint cierres_dia_aprobado check ((estado = 'aprobado') = (aprobado_en is not null))
);
create unique index cierres_dia_vigente on public.cierres_dia_planta (linea_id, fecha) where estado <> 'anulado';
create index cierres_dia_fecha_idx on public.cierres_dia_planta (fecha desc);
alter table public.cierres_dia_planta enable row level security;
create policy cierres_dia_leer on public.cierres_dia_planta for select to authenticated using (public.lee_planta());
revoke all on public.cierres_dia_planta from anon;
revoke insert, update, delete on public.cierres_dia_planta from authenticated;

alter table public.eventos_turno add column cierre_dia_id uuid references public.cierres_dia_planta (id);
create index eventos_turno_cierre_dia_idx on public.eventos_turno (cierre_dia_id) where cierre_dia_id is not null;
comment on column public.eventos_turno.cierre_dia_id is
  'Parte del Cierre del día repartida a este turno en proporción a lo envasado («Repartido»).';

-- ---------------------------------------------------------------------------
-- 3 · Reglas sobre los registros del turno
-- ---------------------------------------------------------------------------
create or replace function public.eventos_turno_cierre_dia()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  t public.turnos_planta;
  v_linea text;
begin
  select * into t from public.turnos_planta where id = new.turno_id;
  if not public.linea_cierre_dia(t.linea_id, t.fecha) then
    return new;
  end if;
  if tg_op = 'INSERT' then
    if new.tipo in ('consumo', 'merma') and new.cierre_dia_id is null then
      select nombre into v_linea from public.lineas_planta where id = t.linea_id;
      raise exception 'En «%» la salida de soya y las mermas se registran una vez al día, en el Cierre del día.', v_linea;
    end if;
    if new.tipo = 'envasado' and exists (select 1 from public.cierres_dia_planta
                                          where linea_id = t.linea_id and fecha = t.fecha and estado <> 'anulado') then
      raise exception 'El Cierre del día % ya está registrado: para cambiar lo envasado, anule primero el cierre del día.',
        to_char(t.fecha, 'DD/MM');
    end if;
  elsif new.anulado_en is not null and old.anulado_en is null then
    if old.cierre_dia_id is not null and coalesce(current_setting('planta.anula_cierre_dia', true), '') <> 'si' then
      raise exception 'Este registro es parte del Cierre del día: se corrige anulando el cierre del día.';
    end if;
    if old.tipo = 'envasado' and exists (select 1 from public.cierres_dia_planta
                                          where linea_id = t.linea_id and fecha = t.fecha and estado <> 'anulado') then
      raise exception 'El Cierre del día % ya está registrado: para anular un envasado, anule primero el cierre del día.',
        to_char(t.fecha, 'DD/MM');
    end if;
  end if;
  return new;
end $$;
revoke execute on function public.eventos_turno_cierre_dia() from public, anon, authenticated;
create trigger eventos_turno_cierre_dia before insert or update of anulado_en on public.eventos_turno
  for each row execute function public.eventos_turno_cierre_dia();

-- Reparte p_total en partes proporcionales a p_pesos (redondeo a 0,1 kg; el último se lleva el resto).
create or replace function public.repartir_kg(p_total numeric, p_pesos numeric[])
returns numeric[] language plpgsql immutable
set search_path = public as $$
declare
  v_suma numeric := 0;
  v_out numeric[] := '{}';
  v_acum numeric := 0;
  v_n integer := coalesce(array_length(p_pesos, 1), 0);
  v_parte numeric;
  i integer;
begin
  if v_n = 0 then return v_out; end if;
  for i in 1 .. v_n loop v_suma := v_suma + greatest(coalesce(p_pesos[i], 0), 0); end loop;
  for i in 1 .. v_n loop
    if i = v_n then
      v_parte := round(p_total - v_acum, 1);
    elsif v_suma = 0 then
      v_parte := round(p_total / v_n, 1);
    else
      v_parte := round(p_total * greatest(coalesce(p_pesos[i], 0), 0) / v_suma, 1);
    end if;
    v_out := v_out || v_parte;
    v_acum := v_acum + v_parte;
  end loop;
  return v_out;
end $$;
revoke execute on function public.repartir_kg(numeric, numeric[]) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 4 · Registrar el cierre del día (jefe de día con PIN)
-- ---------------------------------------------------------------------------
create or replace function public.registrar_cierre_dia(p_linea uuid, p_fecha date, p_silo uuid, p_mermas jsonb,
                                                        p_jefe uuid, p_pin text, p_novedades text, p_uid uuid)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  ln public.lineas_planta;
  c public.cierres_dia_planta;
  v_pin jsonb;
  v_turnos uuid[];
  v_env numeric[];
  v_envasado numeric := 0;
  v_silo text;
  v_disp numeric;
  v_merma jsonb;
  v_mermas jsonb := '[]';
  v_motivos uuid[] := '{}';
  mo public.motivos_planta;
  v_kg numeric;
  v_destino text;
  v_descarte numeric := 0; v_his numeric := 0; v_repro numeric := 0;
  v_salida numeric;
  v_partes numeric[];
  v_turnos_json jsonb := '[]';
  v_lotes jsonb := '{}';
  t public.turnos_planta;
  t_ancla public.turnos_planta;
  v_ev uuid;
  v_falta numeric; v_sale numeric; v_detalle jsonb;
  l record;
  lm public.lotes_producidos;
  i integer;
  v_nombre text;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador registran el cierre del día.' using errcode = '42501';
  end if;
  if p_uid is null then raise exception 'Falta el identificador del cierre.'; end if;
  perform pg_advisory_xact_lock(hashtextextended('cierre_dia:' || p_linea::text || ':' || p_fecha::text, 0));
  select * into c from public.cierres_dia_planta where uid = p_uid;
  if c.id is not null then
    return jsonb_build_object('estado', 'repetido', 'cierre_id', c.id);
  end if;

  select * into ln from public.lineas_planta where id = p_linea;
  if ln.id is null then raise exception 'La línea no existe.'; end if;
  if not public.linea_cierre_dia(p_linea, p_fecha) then
    raise exception 'La línea «%» registra el consumo y las mermas en cada turno: no lleva cierre del día.', ln.nombre;
  end if;
  if p_fecha > (now() at time zone 'America/La_Paz')::date then
    raise exception 'No se cierra un día que todavía no empezó.';
  end if;
  if exists (select 1 from public.cierres_dia_planta where linea_id = p_linea and fecha = p_fecha and estado <> 'anulado') then
    raise exception 'El cierre del % ya está registrado.', to_char(p_fecha, 'DD/MM');
  end if;

  -- Turnos del día, en orden de inicio: todos cerrados.
  for t in select * from public.turnos_planta where linea_id = p_linea and fecha = p_fecha
            order by hora_inicio, abierto_en for update loop
    select nombre into v_nombre from public.turnos_plantilla where id = t.turno_id;
    if t.estado = 'abierto' then
      raise exception 'El turno % sigue abierto: ciérrelo antes del cierre del día.', coalesce(v_nombre, '');
    end if;
    if t.correccion_hasta > now() then
      raise exception 'El turno % está en corrección: termine la corrección antes del cierre del día.', coalesce(v_nombre, '');
    end if;
    if t_ancla.id is null then t_ancla := t; end if;
    v_turnos := v_turnos || t.id;
    v_env := v_env || coalesce((select sum(kg) from public.eventos_turno
                                 where turno_id = t.id and tipo = 'envasado' and anulado_en is null), 0);
    v_envasado := v_envasado + v_env[array_length(v_env, 1)];
    v_turnos_json := v_turnos_json || jsonb_build_object('turno_id', t.id, 'nombre', v_nombre,
                                                         'envasado_kg', v_env[array_length(v_env, 1)]);
  end loop;
  if t_ancla.id is null then
    raise exception 'El % no tiene turnos registrados en «%».', to_char(p_fecha, 'DD/MM'), ln.nombre;
  end if;

  -- Mermas del día por motivo.
  if p_mermas is null or jsonb_typeof(p_mermas) <> 'array' then raise exception 'Faltan las mermas del día.'; end if;
  for v_merma in select * from jsonb_array_elements(p_mermas) loop
    begin
      v_kg := round(nullif(v_merma ->> 'kg', '')::numeric, 1);
      select * into mo from public.motivos_planta where id = nullif(v_merma ->> 'motivo_id', '')::uuid;
    exception when data_exception then
      raise exception 'Hay un dato mal escrito en las mermas: revise lo que escribió.';
    end;
    continue when v_kg is null or v_kg = 0;
    if mo.id is null or mo.tipo <> 'merma' or not mo.activo then raise exception 'Elija el motivo de cada merma.'; end if;
    if v_kg < 0 or v_kg > 200000 then raise exception 'Revise los kg de «%».', mo.nombre; end if;
    if mo.id = any (v_motivos) then raise exception 'El motivo «%» está dos veces.', mo.nombre; end if;
    v_motivos := v_motivos || mo.id;
    v_destino := coalesce(mo.destino, 'descarte');
    if v_destino = 'reproceso' then v_repro := v_repro + v_kg;
    elsif v_destino = 'descarte' then v_descarte := v_descarte + v_kg;
    else v_his := v_his + v_kg;  -- his_ext (y el antiguo «partido»): aprovechado
    end if;
    v_mermas := v_mermas || jsonb_build_object('motivo_id', mo.id, 'motivo', mo.nombre, 'destino', v_destino, 'kg', v_kg);
  end loop;
  v_salida := v_envasado + v_descarte + v_his;
  if v_salida <= 0 then raise exception 'No hay nada envasado ni mermas en el día: no hay salida de soya que registrar.'; end if;

  -- Silo de soya: debe alcanzar (se bloquean los lotes antes de sumar).
  select codigo into v_silo from public.silos where id = p_silo and activo;
  if v_silo is null then raise exception 'Elija el silo de soya del que salió la materia prima.'; end if;
  select coalesce(sum(q.saldo_kg), 0) into v_disp
    from (select saldo_kg from public.lotes_producidos
           where silo_id = p_silo and clase = 'materia_prima' and estado = 'liberado' and saldo_kg > 0
           order by id for update) q;
  if v_disp < v_salida then
    raise exception 'El silo % tiene % kg de soya; la salida del día es % kg. Revise el silo o registre la recepción que falta.',
      v_silo, translate(to_char(v_disp, 'FM999,999,990.0'), ',.', '.,'), translate(to_char(v_salida, 'FM999,999,990.0'), ',.', '.,');
  end if;

  -- Firma del jefe de día (un PIN errado cuenta el intento y no registra nada).
  v_pin := public.verificar_pin_jefe(p_jefe, p_pin);
  if v_pin ->> 'estado' <> 'ok' then
    return v_pin;
  end if;

  insert into public.cierres_dia_planta (uid, linea_id, fecha, silo_id, jefe_id, envasado_kg, descarte_kg, his_ext_kg,
                                         reproceso_kg, salida_kg, mermas, turnos, novedades)
  values (p_uid, p_linea, p_fecha, p_silo, p_jefe, v_envasado, v_descarte, v_his, v_repro, v_salida, v_mermas,
          (select jsonb_agg(x || jsonb_build_object('parte_pct',
                   case when v_envasado = 0 then round(100.0 / jsonb_array_length(v_turnos_json), 1)
                        else round((x ->> 'envasado_kg')::numeric * 100 / v_envasado, 1) end))
             from jsonb_array_elements(v_turnos_json) x),
          nullif(btrim(coalesce(p_novedades, '')), ''))
  returning * into c;

  -- Salida de soya repartida por turno, por orden de llegada de los lotes del silo.
  v_partes := public.repartir_kg(v_salida, v_env);
  for i in 1 .. array_length(v_turnos, 1) loop
    continue when v_partes[i] <= 0;
    select * into t from public.turnos_planta where id = v_turnos[i];
    insert into public.eventos_turno (turno_id, uid, tipo, kg, silo_id, clase, nota, cierre_dia_id)
    values (t.id, gen_random_uuid(), 'consumo', v_partes[i], p_silo, 'materia_prima', 'Cierre del día (repartido)', c.id)
    returning id into v_ev;
    v_falta := v_partes[i];
    v_detalle := '[]';
    for l in select id, codigo, saldo_kg from public.lotes_producidos
              where silo_id = p_silo and clase = 'materia_prima' and estado = 'liberado' and saldo_kg > 0
              order by fecha_produccion, creado_en, codigo
              for update loop
      exit when v_falta <= 0;
      v_sale := least(l.saldo_kg, v_falta);
      insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id, motivo)
      values (l.id, 'consumo', -v_sale, v_ev, left('Cierre del día ' || to_char(p_fecha, 'DD/MM/YYYY'), 300));
      v_detalle := v_detalle || jsonb_build_object('lote_id', l.id, 'codigo', l.codigo, 'kg', v_sale, 'saldo', l.saldo_kg - v_sale);
      v_lotes := jsonb_set(v_lotes, array[l.id::text],
                           jsonb_build_object('lote_id', l.id, 'codigo', l.codigo,
                                              'kg', coalesce((v_lotes -> l.id::text ->> 'kg')::numeric, 0) + v_sale));
      v_falta := v_falta - v_sale;
    end loop;
    if v_falta > 0 then
      raise exception 'El silo % ya no tiene saldo suficiente (otro registro lo usó): faltan % kg.', v_silo,
        translate(to_char(v_falta, 'FM999,999,990.0'), ',.', '.,');
    end if;
    update public.eventos_turno set detalle = v_detalle where id = v_ev;
  end loop;
  update public.cierres_dia_planta
     set lotes = coalesce((select jsonb_agg(x order by x ->> 'codigo') from jsonb_each(v_lotes) e(k, x)), '[]')
   where id = c.id;

  -- Mermas repartidas por turno; las que van a silo forman un lote del día (anclado al primer turno).
  for v_merma in select * from jsonb_array_elements(v_mermas) loop
    select * into mo from public.motivos_planta where id = (v_merma ->> 'motivo_id')::uuid;
    v_partes := public.repartir_kg((v_merma ->> 'kg')::numeric, v_env);
    for i in 1 .. array_length(v_turnos, 1) loop
      continue when v_partes[i] <= 0;
      insert into public.eventos_turno (turno_id, uid, tipo, kg, motivo_id, nota, destino, cierre_dia_id)
      values (v_turnos[i], gen_random_uuid(), 'merma', v_partes[i], mo.id, 'Cierre del día (repartido)',
              v_merma ->> 'destino', c.id)
      returning id into v_ev;
      if mo.silo_id is not null and mo.producto_id is not null then
        lm := public.merma_a_silo(t_ancla, mo, v_partes[i], v_ev);
      end if;
    end loop;
  end loop;

  return jsonb_build_object('estado', 'ok', 'cierre_id', c.id, 'salida_kg', v_salida);
end $$;
revoke execute on function public.registrar_cierre_dia(uuid, date, uuid, jsonb, uuid, text, text, uuid) from public, anon;
grant execute on function public.registrar_cierre_dia(uuid, date, uuid, jsonb, uuid, text, text, uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- 5 · Anular el cierre (para corregirlo): producción antes de aprobar; el administrador siempre
-- ---------------------------------------------------------------------------
create or replace function public.anular_cierre_dia(p_cierre uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  c public.cierres_dia_planta;
  e public.eventos_turno;
  l public.lotes_producidos;
  m record;
  v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
  v_admin boolean := public.es_administrador() or public.tiene_perfil('administrador');
begin
  if not (v_admin or public.tiene_perfil('produccion')) then
    raise exception 'Solo producción o el administrador anulan un cierre del día.' using errcode = '42501';
  end if;
  if coalesce(length(v_motivo), 0) < 3 then raise exception 'Escriba por qué se anula el cierre del día.'; end if;
  select * into c from public.cierres_dia_planta where id = p_cierre for update;
  if c.id is null then raise exception 'El cierre del día no existe.'; end if;
  if c.estado = 'anulado' then raise exception 'El cierre del día ya está anulado.'; end if;
  if c.estado = 'aprobado' and not v_admin then
    raise exception 'El cierre del día ya está aprobado: solo el administrador lo anula.' using errcode = '42501';
  end if;

  perform set_config('planta.anula_cierre_dia', 'si', true);
  for e in select * from public.eventos_turno where cierre_dia_id = c.id and anulado_en is null for update loop
    if e.tipo = 'merma' and e.lote_id is not null then
      select * into l from public.lotes_producidos where id = e.lote_id for update;
      if l.saldo_kg < e.kg then
        raise exception 'El lote % ya no tiene lo que entró con el cierre (se cargó o se consumió): no se puede anular. Use un ajuste en Lotes.', l.codigo;
      end if;
      insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id, motivo)
      values (l.id, 'anulacion_envasado', -e.kg, e.id, left('Cierre del día anulado: ' || v_motivo, 300));
      update public.lotes_producidos set kg_producidos = greatest(kg_producidos - e.kg, 0) where id = l.id;
    elsif e.tipo = 'consumo' then
      for m in select lote_id, kg from public.movimientos_lote where evento_turno_id = e.id and tipo = 'consumo' loop
        insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id, motivo)
        values (m.lote_id, 'anulacion_consumo', -m.kg, e.id, left('Cierre del día anulado: ' || v_motivo, 300));
      end loop;
    end if;
    update public.eventos_turno
       set anulado_en = now(), anulado_por = auth.uid(), motivo_anulacion = left('Cierre del día anulado: ' || v_motivo, 300)
     where id = e.id;
  end loop;
  perform set_config('planta.anula_cierre_dia', '', true);

  -- Si el día estaba aprobado, sus turnos vuelven a «Por aprobar».
  if c.estado = 'aprobado' then
    insert into public.turnos_historial (turno_id, accion, motivo)
    select id, 'corregir', left('Cierre del día anulado: ' || v_motivo, 300)
      from public.turnos_planta where linea_id = c.linea_id and fecha = c.fecha and estado = 'aprobado';
    update public.turnos_planta
       set estado = 'cerrado', aprobado_por = null, aprobado_en = null, motivo_aprobacion = null,
           aprobado_fuera_tolerancia = false
     where linea_id = c.linea_id and fecha = c.fecha and estado = 'aprobado';
  end if;
  update public.cierres_dia_planta
     set estado = 'anulado', anulado_en = now(), anulado_por = auth.uid(), motivo_anulacion = left(v_motivo, 300),
         aprobado_en = null
   where id = c.id;
end $$;
revoke execute on function public.anular_cierre_dia(uuid, text) from public, anon;
grant execute on function public.anular_cierre_dia(uuid, text) to authenticated;

-- ---------------------------------------------------------------------------
-- 6 · Aprobar el día (una sola vez; aprueba sus turnos)
-- ---------------------------------------------------------------------------
create or replace function public.aprobar_cierre_dia(p_cierre uuid, p_motivo text default null)
returns void language plpgsql security definer
set search_path = public as $$
declare
  c public.cierres_dia_planta;
  v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
  v_admin boolean := public.es_administrador() or public.tiene_perfil('administrador');
  v_propio boolean;
begin
  if not (v_admin or public.tiene_perfil('produccion')) then
    raise exception 'Solo producción o el administrador aprueban el cierre del día.' using errcode = '42501';
  end if;
  select * into c from public.cierres_dia_planta where id = p_cierre for update;
  if c.id is null then raise exception 'El cierre del día no existe.'; end if;
  if c.estado = 'aprobado' then raise exception 'El cierre del día ya está aprobado.'; end if;
  if c.estado = 'anulado' then raise exception 'El cierre del día está anulado: registre uno nuevo.'; end if;
  if exists (select 1 from public.turnos_planta where linea_id = c.linea_id and fecha = c.fecha
               and (estado = 'abierto' or correccion_hasta > now())) then
    raise exception 'Hay un turno del día abierto o en corrección: termínelo antes de aprobar.';
  end if;
  -- Como en los turnos: quien registró el día (el cierre o alguno de sus turnos) no lo aprueba; el administrador sí, con motivo.
  v_propio := c.registrado_por = auth.uid()
           or exists (select 1 from public.turnos_planta t
                       where t.linea_id = c.linea_id and t.fecha = c.fecha and public.registro_turno(t.id));
  if v_propio and not v_admin then
    raise exception 'Usted registró este día: lo aprueba otra persona de producción o el administrador.' using errcode = '42501';
  end if;
  if v_propio and coalesce(length(v_motivo), 0) < 5 then
    raise exception 'Usted registró este día: escriba el motivo para aprobarlo (queda en el historial).';
  end if;

  update public.cierres_dia_planta
     set estado = 'aprobado', aprobado_por = auth.uid(), aprobado_en = now(),
         motivo_aprobacion = case when v_propio then left(v_motivo, 300) end
   where id = c.id;
  insert into public.turnos_historial (turno_id, accion, motivo)
  select id, case when v_propio then 'aprobado_con_motivo' else 'aprobado' end,
         case when v_propio then left('Aprobación propia (cierre del día): ' || v_motivo, 300) end
    from public.turnos_planta where linea_id = c.linea_id and fecha = c.fecha and estado = 'cerrado';
  update public.turnos_planta
     set estado = 'aprobado', aprobado_por = auth.uid(), aprobado_en = now(), aprobado_fuera_tolerancia = false,
         motivo_aprobacion = case when v_propio then left(v_motivo, 300) end
   where linea_id = c.linea_id and fecha = c.fecha and estado = 'cerrado';
end $$;
revoke execute on function public.aprobar_cierre_dia(uuid, text) from public, anon;
grant execute on function public.aprobar_cierre_dia(uuid, text) to authenticated;

-- ---------------------------------------------------------------------------
-- 7 · aprobar_turno: en una línea por día, el turno se aprueba con el cierre del día
-- (mismo cuerpo que 20271206000100 + la regla nueva).
-- ---------------------------------------------------------------------------
create or replace function public.aprobar_turno(p_turno uuid, p_motivo text default null)
returns void
language plpgsql security definer set search_path = public
as $$
declare
  t public.turnos_planta;
  d jsonb;
  v_fuera boolean;
  v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
  v_propio boolean;
  v_admin boolean := public.es_administrador() or public.tiene_perfil('administrador');
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('produccion')) then
    raise exception 'Solo producción o el administrador aprueban turnos.' using errcode = '42501';
  end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if t.estado = 'abierto' then raise exception 'El turno sigue abierto: ciérrelo primero.'; end if;
  if t.estado = 'aprobado' then raise exception 'El turno ya está aprobado.'; end if;
  -- Turnos · E1: en una línea con cierre del día, los turnos se aprueban juntos con el cierre.
  if public.linea_cierre_dia(t.linea_id, t.fecha) then
    raise exception 'Este turno se aprueba junto con el Cierre del día del %.', to_char(t.fecha, 'DD/MM');
  end if;
  if t.correccion_hasta > now() then
    raise exception 'El turno está en corrección hasta las %: termine la corrección antes de aprobar.',
      to_char(t.correccion_hasta at time zone 'America/La_Paz', 'HH24:MI');
  end if;
  -- T1a: quien registró el turno no lo aprueba, y un turno con «error de datos» no se aprueba.
  -- Turnos · E0: el ADMINISTRADOR sí puede aprobar lo que registró, con motivo (queda en el historial).
  v_propio := public.registro_turno(t.id);
  if v_propio and not v_admin then
    raise exception 'Usted registró este turno: lo aprueba otra persona de producción o el administrador.' using errcode = '42501';
  end if;
  if v_propio and coalesce(length(v_motivo), 0) < 5 then
    raise exception 'Usted registró este turno: escriba el motivo para aprobarlo (queda en el historial).';
  end if;
  if public.calcular_balance_planta(t.linea_id, array[t.id], 'turno') ->> 'semaforo' = 'error_datos' then
    raise exception 'El balance del turno tiene un error de datos (salió más de lo que entró): corríjalo antes de aprobar.';
  end if;
  d := public.diferencia_turno(t.id);
  v_fuera := (d ->> 'fuera')::boolean;
  if v_fuera and coalesce(length(v_motivo), 0) < 5 then
    raise exception 'La diferencia del turno está fuera de la tolerancia (±% %%): escriba el motivo para aprobar.',
      replace(rtrim(rtrim(to_char((d ->> 'tolerancia_pct')::numeric, 'FM990.99'), '0'), '.'), '.', ',');
  end if;
  update public.turnos_planta
     set estado = 'aprobado', aprobado_por = auth.uid(), aprobado_en = now(),
         aprobado_fuera_tolerancia = v_fuera,
         motivo_aprobacion = case when v_fuera or v_propio then left(v_motivo, 300) end
   where id = t.id;
  insert into public.turnos_historial (turno_id, accion, motivo, diferencia_pct)
  values (t.id, case when v_fuera or v_propio then 'aprobado_con_motivo' else 'aprobado' end,
          case when v_fuera or v_propio then left(case when v_propio then 'Aprobación propia: ' else '' end || v_motivo, 300) end,
          (d ->> 'diferencia_pct')::numeric);
end $$;
revoke execute on function public.aprobar_turno(uuid, text) from public, anon;
grant execute on function public.aprobar_turno(uuid, text) to authenticated;

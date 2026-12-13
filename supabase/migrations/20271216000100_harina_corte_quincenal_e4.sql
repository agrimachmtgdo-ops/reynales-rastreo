-- Turnos de planta · E4: corte quincenal de la harina integral y factor de capacidad propuesto.
--
-- Plan v3 aprobado por Ronald (2026-12-12, decisiones 13 a 15) y diseño D4 «Corte quincenal»:
--  * Los días 15 y último de cada mes se miden los silos que toca la línea: sus silos de producto
--    (EX-01..04), el silo de soya de la receta, los silos HIS-EXT y los silos de los que la línea consumió en el período
--    (aditivos). Cada silo se mide con su tabla de altura (E2), en kg, o se marca vacío.
--  * Producción real del período = envasado + (silos de producto al final − al inicio). El inicio es la medida del corte
--    anterior aprobado o, en el primer corte, el saldo del sistema al empezar la quincena.
--  * Producción estimada = llenados de silo de los turnos (E3b) registrados desde el inicio del período hasta la medida.
--  * Factor propuesto = real ÷ (horas de marcha × capacidad nominal). Producción lo aprueba o mantiene el actual; se usa en
--    los turnos que se cierren desde la aprobación (lo ya registrado no cambia).
--  * Fuera de ±0,5 % el silo lleva ajuste con motivo; los ajustes se hacen al aprobar (motivo «conteo», atados al corte).
--  * Aprueba otra persona de producción, o el administrador con motivo si él registró el corte (como el cierre del día).
--  * Solo se registra el corte de la última quincena terminada (el mismo día 15 o último, o después si se atrasó: la medida
--    cubre hasta el momento en que se mide, y el corte siguiente empieza ahí).
--  * Mientras está por aprobar, el corte se puede registrar de nuevo (reemplaza la medida).
--
-- Reversible: revertir/20271216000100_harina_corte_quincenal_e4.sql (se detiene si hay cortes aprobados).

create table public.cortes_quincena (
  id                uuid primary key default gen_random_uuid(),
  linea_id          uuid not null references public.lineas_planta (id) on delete restrict,
  desde             date not null check (extract(day from desde) in (1, 16)),
  hasta             date not null check (hasta >= desde),
  inicio            timestamptz not null,
  medido_en         timestamptz not null default now(),
  horas_extrusora   numeric(10, 2) not null default 0,
  base_kg           numeric(12, 1) not null default 0,
  estimado_kg       numeric(12, 1) not null default 0,
  envasado_kg       numeric(12, 1) not null default 0,
  silos_inicio_kg   numeric(12, 1) not null default 0,
  silos_fin_kg      numeric(12, 1) not null default 0,
  real_kg           numeric(12, 1) not null default 0,
  diferencia_kg     numeric(12, 1) generated always as (real_kg - estimado_kg) stored,
  diferencia_pct    numeric(7, 2),
  factor_actual     numeric(4, 2) not null,
  factor_propuesto  numeric(4, 2) check (factor_propuesto is null or factor_propuesto between 0.50 and 1.50),
  factor_fuera      numeric(6, 3),
  factor_aprobado   numeric(4, 2) check (factor_aprobado is null or factor_aprobado between 0.50 and 1.50),
  silos             jsonb not null default '[]',
  estado            text not null default 'por_aprobar' check (estado in ('por_aprobar', 'aprobado')),
  jefe_id           uuid references public.jefes_turno (id) on delete set null,
  registrado_por    uuid references public.usuarios (id) on delete set null default auth.uid(),
  nota              text check (nota is null or length(nota) <= 300),
  aprobado_por      uuid references public.usuarios (id) on delete set null,
  aprobado_en       timestamptz,
  motivo_aprobacion text check (motivo_aprobacion is null or length(btrim(motivo_aprobacion)) between 3 and 300),
  unique (linea_id, desde),
  constraint cortes_quincena_aprobado check ((estado = 'aprobado') = (aprobado_en is not null))
);
create index cortes_quincena_linea_idx on public.cortes_quincena (linea_id, desde desc);
comment on table public.cortes_quincena is
  'E4: corte quincenal de una línea con producción estimada (harina integral): medida de silos, producción real frente a estimada, ajustes y factor de capacidad. Se escribe solo con registrar_corte_quincena y aprobar_corte_quincena.';
alter table public.cortes_quincena enable row level security;
create policy cortes_quincena_leer on public.cortes_quincena for select to authenticated
  using (public.opera_planta() or public.ve_balance_planta());
revoke all on public.cortes_quincena from anon;
revoke insert, update, delete on public.cortes_quincena from authenticated;

alter table public.movimientos_lote add column corte_quincena_id uuid references public.cortes_quincena (id) on delete restrict;
comment on column public.movimientos_lote.corte_quincena_id is 'E4: ajuste que nace del corte quincenal aprobado.';
create index movimientos_lote_corte_idx on public.movimientos_lote (corte_quincena_id) where corte_quincena_id is not null;

-- ---------------------------------------------------------------------------
-- Ayudas
-- ---------------------------------------------------------------------------
create or replace function public.quincena_de(p_fecha date, out desde date, out hasta date)
language sql immutable as $$
  select case when extract(day from p_fecha) <= 15 then date_trunc('month', p_fecha)::date
              else date_trunc('month', p_fecha)::date + 15 end,
         case when extract(day from p_fecha) <= 15 then date_trunc('month', p_fecha)::date + 14
              else (date_trunc('month', p_fecha) + interval '1 month - 1 day')::date end
$$;

-- Última quincena terminada a una fecha: la que termina ese día o la anterior.
create or replace function public.ultima_quincena(p_hoy date, out desde date, out hasta date)
language sql immutable as $$
  select q.desde, q.hasta from public.quincena_de(
    case when p_hoy = (public.quincena_de(p_hoy)).hasta then p_hoy else (public.quincena_de(p_hoy)).desde - 1 end) q
$$;

-- Saldo del sistema de un silo en un momento (suma de los movimientos de sus lotes hasta ese momento).
create or replace function public.saldo_silo_en(p_silo uuid, p_momento timestamptz)
returns numeric language sql stable security definer
set search_path = public as $$
  select coalesce(sum(m.kg), 0) from public.movimientos_lote m
    join public.lotes_producidos l on l.id = m.lote_id
   where l.silo_id = p_silo and m.creado_en <= p_momento
$$;

-- Cálculo del período: llenados, envasado, silos que toca la línea y su inicio. Interna.
create or replace function public.calcular_corte_quincena(p_linea uuid, p_desde date, p_fin timestamptz)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  l public.lineas_planta;
  v_ant public.cortes_quincena;
  v_inicio timestamptz;
  v_horas numeric;
  v_base numeric;
  v_est numeric;
  v_env numeric;
  v_silos jsonb;
begin
  select * into l from public.lineas_planta where id = p_linea;
  select * into v_ant from public.cortes_quincena
   where linea_id = p_linea and estado = 'aprobado' and desde < p_desde order by desde desc limit 1;
  v_inicio := coalesce(v_ant.medido_en, p_desde::timestamp at time zone 'America/La_Paz');

  select coalesce(sum((e.detalle -> 0 ->> 'marcha_h')::numeric), 0), coalesce(sum((e.detalle -> 0 ->> 'base_kg')::numeric), 0),
         coalesce(sum(e.kg), 0)
    into v_horas, v_base, v_est
    from public.eventos_turno e join public.turnos_planta t on t.id = e.turno_id
   where t.linea_id = p_linea and e.tipo = 'llenado' and e.anulado_en is null
     and e.registrado_en > v_inicio and e.registrado_en <= p_fin;
  select coalesce(sum(e.kg), 0) into v_env
    from public.eventos_turno e join public.turnos_planta t on t.id = e.turno_id
   where t.linea_id = p_linea and e.tipo = 'envasado' and e.anulado_en is null
     and e.registrado_en > v_inicio and e.registrado_en <= p_fin;

  with roles as (
    select s.id, 'producto'::text as rol, 1 as orden from public.silos s where s.linea_id = p_linea and s.activo
    union all select l.silo_materia_prima_id, 'materia_prima', 2 where l.silo_materia_prima_id is not null
    union all select distinct m.silo_id, 'his_ext', 3 from public.motivos_planta m
     where m.destino = 'his_ext' and m.silo_id is not null and m.activo
    union all select distinct e.silo_id, 'insumo', 4
      from public.eventos_turno e join public.turnos_planta t on t.id = e.turno_id
     where t.linea_id = p_linea and e.tipo = 'consumo' and e.anulado_en is null and e.silo_id is not null
       and e.registrado_en > v_inicio and e.registrado_en <= p_fin
  ), unicos as (
    select distinct on (id) id, rol, orden from roles order by id, orden
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'silo_id', s.id, 'codigo', s.codigo, 'nombre', s.nombre, 'producto', p.nombre, 'rol', u.rol,
           'capacidad_kg', s.capacidad_kg,
           'tabla', exists (select 1 from public.silos_tabla_altura t where t.silo_id = s.id),
           'sistema_kg', round(public.saldo_silo(s.id), 1),
           'inicio_kg', case when u.rol = 'producto' then round(coalesce(
              (select (x ->> 'medido_kg')::numeric from jsonb_array_elements(v_ant.silos) x where x ->> 'silo_id' = s.id::text),
              public.saldo_silo_en(s.id, v_inicio)), 1) end)
         order by u.orden, s.codigo), '[]')
    into v_silos
    from unicos u join public.silos s on s.id = u.id
    left join public.productos p on p.id = s.producto_id
   where s.activo;

  return jsonb_build_object(
    'inicio', v_inicio, 'corte_anterior', v_ant.id, 'horas_extrusora', round(v_horas, 2), 'base_kg', round(v_base, 1),
    'estimado_kg', round(v_est, 1), 'envasado_kg', round(v_env, 1), 'factor_actual', l.factor_capacidad,
    'silos', v_silos);
end $$;

-- ---------------------------------------------------------------------------
-- Lectura: quincena por cortar (o la de p_fecha), vista previa del período y el corte si ya existe.
-- ---------------------------------------------------------------------------
create or replace function public.corte_quincena(p_linea uuid, p_fecha date default null)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  l public.lineas_planta;
  v_hoy date := (now() at time zone 'America/La_Paz')::date;
  q record;
  u record;
  c public.cortes_quincena;
  v_calc jsonb;
begin
  if not (public.opera_planta() or public.ve_balance_planta()) then
    raise exception 'El corte quincenal lo ven planta, producción, gerencia y el administrador.' using errcode = '42501';
  end if;
  select * into l from public.lineas_planta where id = p_linea;
  if l.id is null then raise exception 'La línea no existe.'; end if;
  -- Por defecto: la última quincena terminada; si ya está aprobada, la que está en curso (solo vista previa).
  select * into u from public.ultima_quincena(v_hoy);
  if p_fecha is null then
    q := u;
    if exists (select 1 from public.cortes_quincena where linea_id = l.id and desde = u.desde and estado = 'aprobado') then
      select * into q from public.quincena_de(v_hoy);
    end if;
  else
    select * into q from public.quincena_de(p_fecha);
  end if;
  select * into c from public.cortes_quincena where linea_id = l.id and desde = q.desde;
  if c.id is null then
    v_calc := public.calcular_corte_quincena(l.id, q.desde, now());
  end if;
  return jsonb_build_object(
    'linea', jsonb_build_object('id', l.id, 'nombre', l.nombre, 'registro_produccion', l.registro_produccion,
                                'factor', l.factor_capacidad),
    'desde', q.desde, 'hasta', q.hasta,
    'atrasado', q.desde = u.desde and v_hoy > q.hasta + 3,
    'puede_registrar', l.registro_produccion = 'estimado' and q.desde = u.desde
                       and coalesce(c.estado, 'por_aprobar') = 'por_aprobar'
                       and not exists (select 1 from public.cortes_quincena x
                                        where x.linea_id = l.id and x.desde < q.desde and x.estado = 'por_aprobar'),
    'pendiente_anterior', (select to_char(x.desde, 'DD/MM') || ' al ' || to_char(x.hasta, 'DD/MM') from public.cortes_quincena x
                            where x.linea_id = l.id and x.desde < q.desde and x.estado = 'por_aprobar' order by x.desde limit 1),
    'tolerancia_pct', public.tolerancia_conteo_silo(),
    'previo', v_calc,
    'silos_hoy', coalesce(case when c.id is not null then (public.calcular_corte_quincena(l.id, q.desde, now())) -> 'silos' end,
                          v_calc -> 'silos'),
    'corte', case when c.id is not null then to_jsonb(c) || jsonb_build_object(
               'jefe', (select nombre from public.jefes_turno where id = c.jefe_id),
               'registrado_por_nombre', (select nombre from public.usuarios where id = c.registrado_por),
               'aprobado_por_nombre', (select nombre from public.usuarios where id = c.aprobado_por),
               'propio', c.registrado_por = auth.uid()) end,
    'historial', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'desde', x.desde, 'hasta', x.hasta, 'estado', x.estado,
                      'estimado_kg', x.estimado_kg, 'real_kg', x.real_kg, 'diferencia_kg', x.diferencia_kg,
                      'diferencia_pct', x.diferencia_pct, 'factor_actual', x.factor_actual, 'factor_aprobado', x.factor_aprobado)
                    order by x.desde desc)
                   from (select * from public.cortes_quincena where linea_id = l.id order by desde desc limit 6) x), '[]'));
end $$;

-- ---------------------------------------------------------------------------
-- Registrar el corte: p_datos {fecha?, jefe_id, pin, nota?, silos: [{silo_id, kg? | altura_m? | vacio?, motivo?}]}.
-- Hay que medir todos los silos del corte. Fuera de ±0,5 % el silo pide motivo.
-- ---------------------------------------------------------------------------
create or replace function public.registrar_corte_quincena(p_linea uuid, p_datos jsonb)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  l public.lineas_planta;
  c public.cortes_quincena;
  q record;
  u record;
  v_hoy date := (now() at time zone 'America/La_Paz')::date;
  v_fecha date;
  v_jefe uuid;
  v_nota text := nullif(btrim(coalesce(p_datos ->> 'nota', '')), '');
  v_pin jsonb;
  v_calc jsonb;
  s jsonb;
  v_in jsonb;
  v_kg numeric;
  v_altura numeric;
  v_motivo text;
  v_sis numeric;
  v_pct numeric;
  v_ajusta boolean;
  v_filas jsonb := '[]';
  v_fin numeric := 0;
  v_ini numeric := 0;
  v_real numeric;
  v_base numeric;
  v_factor numeric;
  v_prop numeric;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador registran el corte.' using errcode = '42501';
  end if;
  begin
    v_fecha := nullif(p_datos ->> 'fecha', '')::date;
    v_jefe := nullif(p_datos ->> 'jefe_id', '')::uuid;
  exception when data_exception then
    raise exception 'Hay un dato mal escrito (fecha): revise lo que escribió e inténtelo de nuevo.';
  end;
  select * into l from public.lineas_planta where id = p_linea for update;
  if l.id is null then raise exception 'La línea no existe.'; end if;
  if l.registro_produccion is distinct from 'estimado' then
    raise exception 'El corte quincenal es para líneas con producción estimada por horas (como la harina integral).';
  end if;
  select * into u from public.ultima_quincena(v_hoy);
  select * into q from public.quincena_de(coalesce(v_fecha, u.hasta));
  if q.desde > u.desde then
    raise exception 'El corte de la quincena del % al % se registra desde el %.', to_char(q.desde, 'DD/MM'), to_char(q.hasta, 'DD/MM'), to_char(q.hasta, 'DD/MM');
  end if;
  if q.desde < u.desde then
    raise exception 'Solo se registra el corte de la última quincena terminada (del % al %).', to_char(u.desde, 'DD/MM'), to_char(u.hasta, 'DD/MM');
  end if;
  if exists (select 1 from public.cortes_quincena where linea_id = l.id and desde < q.desde and estado = 'por_aprobar') then
    raise exception 'Hay un corte anterior por aprobar: apruébelo antes de registrar este.';
  end if;
  select * into c from public.cortes_quincena where linea_id = l.id and desde = q.desde for update;
  if c.estado = 'aprobado' then raise exception 'El corte de esta quincena ya está aprobado.'; end if;
  if v_nota is not null and length(v_nota) > 300 then raise exception 'La nota va hasta 300 letras.'; end if;
  if v_jefe is null then raise exception 'Elija el jefe de turno que firma la medida.'; end if;
  if jsonb_typeof(p_datos -> 'silos') is distinct from 'array' then raise exception 'Escriba la medida de los silos.'; end if;

  v_pin := public.verificar_pin_jefe(v_jefe, p_datos ->> 'pin');
  if v_pin ->> 'estado' <> 'ok' then
    return v_pin;
  end if;

  v_calc := public.calcular_corte_quincena(l.id, q.desde, now());
  for s in select * from jsonb_array_elements(v_calc -> 'silos') loop
    v_in := null;
    select x into v_in from jsonb_array_elements(p_datos -> 'silos') x where x ->> 'silo_id' = s ->> 'silo_id' limit 1;
    if v_in is null then
      raise exception 'Falta la medida del silo %.', s ->> 'codigo';
    end if;
    begin
      v_kg := round(nullif(v_in ->> 'kg', '')::numeric, 1);
      v_altura := round(nullif(v_in ->> 'altura_m', '')::numeric, 2);
    exception when data_exception then
      raise exception 'La medida del silo % está mal escrita.', s ->> 'codigo';
    end;
    if coalesce((v_in ->> 'vacio')::boolean, false) then
      v_kg := 0; v_altura := null;
    elsif v_altura is not null then
      if v_altura < 0 or v_altura > 60 then raise exception 'La altura va de 0 a 60 m (silo %).', s ->> 'codigo'; end if;
      if not (s ->> 'tabla')::boolean then
        raise exception 'El silo % no tiene tabla de altura: escriba los kg.', s ->> 'codigo';
      end if;
      v_kg := public.kg_por_altura((s ->> 'silo_id')::uuid, v_altura);
      if v_kg is null then
        raise exception 'La altura % m pasa la última fila de la tabla del silo %.', replace(v_altura::text, '.', ','), s ->> 'codigo';
      end if;
    end if;
    if v_kg is null then raise exception 'Falta la medida del silo %.', s ->> 'codigo'; end if;
    if v_kg < 0 or v_kg > 50000000 then raise exception 'Los kg del silo % van de 0 a 50.000.000.', s ->> 'codigo'; end if;
    if (s ->> 'capacidad_kg') is not null and v_kg > (s ->> 'capacidad_kg')::numeric * 1.1 then
      raise exception 'La medida del silo % pasa su capacidad. Revísela.', s ->> 'codigo';
    end if;
    v_sis := (s ->> 'sistema_kg')::numeric;
    v_pct := case when v_sis > 0 then round((v_kg - v_sis) / v_sis * 100, 2) end;
    v_ajusta := v_kg <> v_sis and (v_pct is null or abs(v_pct) > public.tolerancia_conteo_silo());
    v_motivo := nullif(btrim(coalesce(v_in ->> 'motivo', '')), '');
    if v_ajusta and (v_motivo is null or length(v_motivo) < 3) then
      raise exception 'El silo % sale % kg distinto del sistema: escriba el motivo del ajuste.',
        s ->> 'codigo', translate(to_char(v_kg - v_sis, 'FMS999,999,990.0'), ',.', '.,');
    end if;
    if v_motivo is not null and length(v_motivo) > 200 then raise exception 'El motivo del silo % va hasta 200 letras.', s ->> 'codigo'; end if;
    v_filas := v_filas || (s || jsonb_build_object('medido_kg', v_kg, 'altura_m', v_altura,
                 'vacio', coalesce((v_in ->> 'vacio')::boolean, false),
                 'diferencia_kg', round(v_kg - v_sis, 1), 'diferencia_pct', v_pct, 'ajusta', v_ajusta,
                 'motivo', case when v_ajusta then v_motivo end));
    if s ->> 'rol' = 'producto' then
      v_fin := v_fin + v_kg;
      v_ini := v_ini + coalesce((s ->> 'inicio_kg')::numeric, 0);
    end if;
  end loop;

  v_real := round((v_calc ->> 'envasado_kg')::numeric + v_fin - v_ini, 1);
  v_base := (v_calc ->> 'base_kg')::numeric;
  v_factor := case when v_base > 0 and v_real > 0 then v_real / v_base end;
  v_prop := case when v_factor is not null then least(greatest(round(v_factor, 2), 0.50), 1.50) end;

  if c.id is not null then delete from public.cortes_quincena where id = c.id; end if;
  insert into public.cortes_quincena (linea_id, desde, hasta, inicio, horas_extrusora, base_kg, estimado_kg, envasado_kg,
                                      silos_inicio_kg, silos_fin_kg, real_kg, diferencia_pct, factor_actual, factor_propuesto,
                                      factor_fuera, silos, jefe_id, nota)
  values (l.id, q.desde, q.hasta, (v_calc ->> 'inicio')::timestamptz, (v_calc ->> 'horas_extrusora')::numeric, v_base,
          (v_calc ->> 'estimado_kg')::numeric, (v_calc ->> 'envasado_kg')::numeric, v_ini, v_fin, v_real,
          case when (v_calc ->> 'estimado_kg')::numeric > 0
               then round((v_real - (v_calc ->> 'estimado_kg')::numeric) / (v_calc ->> 'estimado_kg')::numeric * 100, 2) end,
          l.factor_capacidad, v_prop,
          case when v_factor is not null and round(v_factor, 2) not between 0.50 and 1.50 then round(v_factor, 3) end,
          v_filas, v_jefe, v_nota)
  returning * into c;

  return jsonb_build_object('estado', 'por_aprobar', 'corte_id', c.id, 'real_kg', c.real_kg, 'estimado_kg', c.estimado_kg,
                            'diferencia_kg', c.diferencia_kg, 'diferencia_pct', c.diferencia_pct,
                            'factor_actual', c.factor_actual, 'factor_propuesto', c.factor_propuesto,
                            'ajustes', (select count(*) from jsonb_array_elements(v_filas) x where (x ->> 'ajusta')::boolean));
end $$;

-- ---------------------------------------------------------------------------
-- Aprobar el corte: hace los ajustes de los silos y, si se pide, cambia el factor de capacidad de la línea.
-- ---------------------------------------------------------------------------
create or replace function public.aprobar_corte_quincena(p_corte uuid, p_usar_factor boolean, p_motivo text default null)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  c public.cortes_quincena;
  ln public.lineas_planta;
  s jsonb;
  lt record;
  v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
  v_admin boolean := public.es_administrador() or public.tiene_perfil('administrador');
  v_propio boolean;
  v_resto numeric;
  v_kg numeric;
  v_texto text;
  v_lote uuid;
  v_silo public.silos;
  v_ajustes jsonb := '[]';
  v_factor numeric;
begin
  if not (v_admin or public.tiene_perfil('produccion')) then
    raise exception 'Solo producción o el administrador aprueban el corte quincenal.' using errcode = '42501';
  end if;
  select * into c from public.cortes_quincena where id = p_corte for update;
  if c.id is null then raise exception 'El corte no existe.'; end if;
  if c.estado = 'aprobado' then raise exception 'El corte ya está aprobado.'; end if;
  v_propio := c.registrado_por = auth.uid();
  if v_propio and not v_admin then
    raise exception 'Usted registró este corte: lo aprueba otra persona de producción o el administrador.' using errcode = '42501';
  end if;
  if v_propio and coalesce(length(v_motivo), 0) < 5 then
    raise exception 'Usted registró este corte: escriba el motivo para aprobarlo (queda en el historial).';
  end if;
  if v_motivo is not null and length(v_motivo) > 300 then raise exception 'El motivo va hasta 300 letras.'; end if;
  if coalesce(p_usar_factor, false) and c.factor_propuesto is null then
    raise exception 'Este corte no tiene factor propuesto (sin horas de marcha o sin producción real): mantenga el actual.';
  end if;
  select * into ln from public.lineas_planta where id = c.linea_id for update;

  for s in select * from jsonb_array_elements(c.silos) loop
    continue when not (s ->> 'ajusta')::boolean;
    select * into v_silo from public.silos where id = (s ->> 'silo_id')::uuid for update;
    v_texto := left(format('Corte quincenal %s al %s · %s: %s', to_char(c.desde, 'DD/MM'), to_char(c.hasta, 'DD/MM'),
                           v_silo.codigo, s ->> 'motivo'), 300);
    v_resto := (s ->> 'diferencia_kg')::numeric;
    if v_resto < 0 then
      for lt in select id, saldo_kg from public.lotes_producidos
                 where silo_id = v_silo.id and saldo_kg > 0
                 order by fecha_produccion desc, creado_en desc for update loop
        exit when v_resto >= 0;
        v_kg := greatest(v_resto, -lt.saldo_kg);
        insert into public.movimientos_lote (lote_id, tipo, motivo_tipo, kg, motivo, corte_quincena_id)
        values (lt.id, 'ajuste', 'conteo', v_kg, v_texto, c.id);
        v_resto := v_resto - v_kg;
      end loop;
      if v_resto < -0.05 then
        raise exception 'Desde la medida salió producto del silo % y ya no alcanza el saldo para el ajuste: registre el corte de nuevo.', v_silo.codigo;
      end if;
    elsif v_resto > 0 then
      select id into v_lote from public.lotes_producidos
       where silo_id = v_silo.id
       order by (saldo_kg > 0) desc, fecha_produccion desc, creado_en desc
       limit 1 for update;
      if v_lote is null and s ->> 'rol' = 'producto' and v_silo.producto_id is not null then
        insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase,
                                             kg_producidos, silo_id)
        values (v_silo.producto_id, public.codigo_lote_planta(v_silo.producto_id, c.hasta), c.hasta, 'granel', 'en_produccion',
                'produccion', 'terminado', 0, v_silo.id)
        returning id into v_lote;
      end if;
      if v_lote is null then
        raise exception 'El silo % no tiene ningún lote donde cargar el sobrante. Registre la entrada como recepción.', v_silo.codigo;
      end if;
      insert into public.movimientos_lote (lote_id, tipo, motivo_tipo, kg, motivo, corte_quincena_id)
      values (v_lote, 'ajuste', 'conteo', v_resto, v_texto, c.id);
    end if;
    v_ajustes := v_ajustes || jsonb_build_object('silo', v_silo.codigo, 'kg', (s ->> 'diferencia_kg')::numeric);
  end loop;

  if coalesce(p_usar_factor, false) then
    v_factor := c.factor_propuesto;
    update public.lineas_planta set factor_capacidad = v_factor where id = ln.id;
  end if;
  update public.cortes_quincena
     set estado = 'aprobado', aprobado_por = auth.uid(), aprobado_en = now(), factor_aprobado = v_factor,
         motivo_aprobacion = case when v_motivo is not null then left(case when v_propio then 'Aprobación propia: ' else '' end || v_motivo, 300) end
   where id = c.id;
  return jsonb_build_object('estado', 'aprobado', 'ajustes', v_ajustes, 'factor', coalesce(v_factor, ln.factor_capacidad),
                            'factor_cambio', v_factor is not null and v_factor <> ln.factor_capacidad);
end $$;

-- ---------------------------------------------------------------------------
-- Permisos
-- ---------------------------------------------------------------------------
revoke execute on function public.calcular_corte_quincena(uuid, date, timestamptz), public.saldo_silo_en(uuid, timestamptz)
  from public, anon, authenticated;
revoke execute on function public.quincena_de(date), public.ultima_quincena(date), public.corte_quincena(uuid, date),
  public.registrar_corte_quincena(uuid, jsonb), public.aprobar_corte_quincena(uuid, boolean, text) from public, anon;
grant execute on function public.quincena_de(date), public.ultima_quincena(date), public.corte_quincena(uuid, date),
  public.registrar_corte_quincena(uuid, jsonb), public.aprobar_corte_quincena(uuid, boolean, text) to authenticated;

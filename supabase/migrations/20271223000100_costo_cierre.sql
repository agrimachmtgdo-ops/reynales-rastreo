-- Etapa 2B · Costo de cierre mensual y precio piso con respaldo (plan etapa-2b-costo-de-cierre-y-piso, 13-dic-2026).
--
-- Decisiones de Ronald: Producción informa, Administración Financiera consolida (carga), Contabilidad concilia
-- (perfil administrador, otra persona) y Gerencia aprueba. El costo y el margen solo los ve quien cumple
-- puede_ver_costo_planta() (administración y gerencia); logística y el vendedor no reciben el dato.
--
-- 1. costos_cierre: un costo por mes, planta (ubicación) y producto, en USD/t, con su desglose y versiones.
--    Un aprobado queda fijo; para corregirlo se carga una versión nueva que, al aprobarse, deja la anterior
--    como «reemplazado». Sin insert/update/delete directo: todo por funciones.
-- 2. Funciones: cargar_costo_cierre, conciliar_costo_cierre, aprobar_costo_cierre, costo_cierre_vigente,
--    piso_frente_costo (aviso de piso bajo el costo) y datos_mes_costo (datos del mes para la carga).
-- 3. Corrección del PR #400: capacidad_medida_lineas() en líneas con registro por estimación
--    (registro_produccion = 'estimado') toma real_kg ÷ horas_extrusora del último corte quincenal aprobado,
--    con la columna nueva «fuente» ('turnos' o 'corte') y las fechas del corte. Las líneas que pesan, igual.
--
-- No carga ningún costo ni cambia precios, turnos o cortes. Reversible: revertir/20271223000100_costo_cierre.sql.

-- ---------------------------------------------------------------------------
-- 1 · Tabla
-- ---------------------------------------------------------------------------
create table public.costos_cierre (
  id                          uuid primary key default gen_random_uuid(),
  mes                         date not null check (extract(day from mes) = 1),
  lugar_id                    uuid not null references public.ubicaciones (id) on delete restrict,
  producto_id                 uuid not null references public.productos (id) on delete restrict,
  version                     integer not null default 1 check (version >= 1),
  moneda                      text not null default 'USD' check (moneda = 'USD'),
  materia_prima               numeric(10, 2) not null default 0 check (materia_prima >= 0),
  energia                     numeric(10, 2) not null default 0 check (energia >= 0),
  mano_obra                   numeric(10, 2) not null default 0 check (mano_obra >= 0),
  envases                     numeric(10, 2) not null default 0 check (envases >= 0),
  mantenimiento_depreciacion  numeric(10, 2) not null default 0 check (mantenimiento_depreciacion >= 0),
  otros                       numeric(10, 2) not null default 0 check (otros >= 0),
  costo_usd_t                 numeric(12, 2) generated always as
                                (materia_prima + energia + mano_obra + envases + mantenimiento_depreciacion + otros) stored,
  toneladas_mes               numeric(12, 3) check (toneladas_mes is null or toneladas_mes >= 0),
  tipo_cambio                 numeric(8, 4) check (tipo_cambio is null or tipo_cambio > 0),
  nota                        text check (nota is null or length(nota) <= 300),
  estado                      text not null default 'borrador'
                                check (estado in ('borrador', 'conciliado', 'aprobado', 'devuelto', 'reemplazado')),
  cargado_por                 uuid references public.usuarios (id) on delete set null,
  cargado_en                  timestamptz not null default now(),
  conciliado_por              uuid references public.usuarios (id) on delete set null,
  conciliado_en               timestamptz,
  aprobado_por                uuid references public.usuarios (id) on delete set null,
  aprobado_en                 timestamptz,
  motivo_aprobacion           text check (motivo_aprobacion is null or length(motivo_aprobacion) <= 300),
  devuelto_por                uuid references public.usuarios (id) on delete set null,
  devuelto_en                 timestamptz,
  comentario_devolucion       text check (comentario_devolucion is null or length(comentario_devolucion) <= 300),
  reemplazado_en              timestamptz,
  unique (mes, lugar_id, producto_id, version),
  constraint costos_cierre_positivo check (costo_usd_t > 0)
);
-- Un solo aprobado vigente y una sola versión en curso por mes, planta y producto.
create unique index costos_cierre_un_aprobado on public.costos_cierre (mes, lugar_id, producto_id) where estado = 'aprobado';
create unique index costos_cierre_uno_en_curso on public.costos_cierre (mes, lugar_id, producto_id)
  where estado in ('borrador', 'conciliado', 'devuelto');
create index costos_cierre_producto_idx on public.costos_cierre (producto_id, lugar_id, mes desc);

comment on table public.costos_cierre is
  'Etapa 2B: costo de cierre mensual por planta y producto (USD/t) con desglose; carga administración, concilia otra persona de administración y aprueba gerencia. Solo lo leen administración y gerencia.';

alter table public.costos_cierre enable row level security;
create policy costos_cierre_leer on public.costos_cierre for select to authenticated using (public.puede_ver_costo_planta());
revoke all on public.costos_cierre from anon;
revoke insert, update, delete, truncate on public.costos_cierre from authenticated;
grant select on public.costos_cierre to authenticated;

-- Perfil administrador (Administración Financiera y Contabilidad).
create or replace function public.es_admin_costo()
returns boolean language sql stable security definer
set search_path = public as $$
  select public.es_administrador() or public.tiene_perfil('administrador')
$$;
revoke execute on function public.es_admin_costo() from public, anon;
grant execute on function public.es_admin_costo() to authenticated;

-- ---------------------------------------------------------------------------
-- 2 · Cargar (Administración Financiera)
-- ---------------------------------------------------------------------------
-- Crea un borrador o corrige el que está en curso (borrador propio o versión devuelta) del mismo mes.
create or replace function public.cargar_costo_cierre(
  p_mes date, p_lugar uuid, p_producto uuid,
  p_materia_prima numeric, p_energia numeric, p_mano_obra numeric, p_envases numeric,
  p_mantenimiento_depreciacion numeric, p_otros numeric,
  p_toneladas numeric, p_tipo_cambio numeric, p_nota text)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_curso public.costos_cierre;
  v_version integer;
  v_id uuid;
  v_total numeric;
begin
  if not public.es_admin_costo() then
    raise exception 'El costo de cierre lo carga administración.' using errcode = '42501';
  end if;
  if p_mes is null or extract(day from p_mes) <> 1 then raise exception 'El mes del costo va con día 1.'; end if;
  if p_lugar is null or not exists (select 1 from public.ubicaciones where id = p_lugar) then raise exception 'Elija la planta.'; end if;
  if p_producto is null or not exists (select 1 from public.productos where id = p_producto) then raise exception 'Elija el producto.'; end if;
  if least(coalesce(p_materia_prima, 0), coalesce(p_energia, 0), coalesce(p_mano_obra, 0), coalesce(p_envases, 0),
           coalesce(p_mantenimiento_depreciacion, 0), coalesce(p_otros, 0)) < 0 then
    raise exception 'Ningún componente del costo puede ser negativo.';
  end if;
  v_total := coalesce(p_materia_prima, 0) + coalesce(p_energia, 0) + coalesce(p_mano_obra, 0) + coalesce(p_envases, 0)
           + coalesce(p_mantenimiento_depreciacion, 0) + coalesce(p_otros, 0);
  if v_total <= 0 then raise exception 'El costo por tonelada debe ser mayor que cero.'; end if;
  if p_toneladas is not null and p_toneladas < 0 then raise exception 'Las toneladas no pueden ser negativas.'; end if;
  if p_tipo_cambio is not null and p_tipo_cambio <= 0 then raise exception 'El tipo de cambio debe ser mayor que cero.'; end if;
  if length(coalesce(p_nota, '')) > 300 then raise exception 'La nota admite hasta 300 caracteres.'; end if;

  perform pg_advisory_xact_lock(hashtext('costo_cierre:' || p_mes || ':' || p_lugar || ':' || p_producto));
  select * into v_curso from public.costos_cierre
   where mes = p_mes and lugar_id = p_lugar and producto_id = p_producto and estado in ('borrador', 'conciliado', 'devuelto')
   for update;
  if v_curso.id is not null then
    if v_curso.estado = 'conciliado' then
      raise exception 'La versión % de este mes ya está conciliada y espera a gerencia; no se puede cambiar.', v_curso.version;
    end if;
    if v_curso.estado = 'borrador' and v_curso.cargado_por is distinct from auth.uid() then
      raise exception 'Hay un borrador de este mes cargado por otra persona; que lo complete o lo corrija ella.';
    end if;
    update public.costos_cierre
       set materia_prima = coalesce(p_materia_prima, 0), energia = coalesce(p_energia, 0), mano_obra = coalesce(p_mano_obra, 0),
           envases = coalesce(p_envases, 0), mantenimiento_depreciacion = coalesce(p_mantenimiento_depreciacion, 0),
           otros = coalesce(p_otros, 0), toneladas_mes = p_toneladas, tipo_cambio = p_tipo_cambio,
           nota = nullif(btrim(coalesce(p_nota, '')), ''), estado = 'borrador',
           cargado_por = auth.uid(), cargado_en = now()
     where id = v_curso.id;
    return v_curso.id;
  end if;

  select coalesce(max(version), 0) + 1 into v_version from public.costos_cierre
   where mes = p_mes and lugar_id = p_lugar and producto_id = p_producto;
  insert into public.costos_cierre (mes, lugar_id, producto_id, version, materia_prima, energia, mano_obra, envases,
                                    mantenimiento_depreciacion, otros, toneladas_mes, tipo_cambio, nota, cargado_por)
  values (p_mes, p_lugar, p_producto, v_version, coalesce(p_materia_prima, 0), coalesce(p_energia, 0), coalesce(p_mano_obra, 0),
          coalesce(p_envases, 0), coalesce(p_mantenimiento_depreciacion, 0), coalesce(p_otros, 0), p_toneladas, p_tipo_cambio,
          nullif(btrim(coalesce(p_nota, '')), ''), auth.uid())
  returning id into v_id;
  return v_id;
end $$;
revoke execute on function public.cargar_costo_cierre(date, uuid, uuid, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, text) from public, anon;
grant execute on function public.cargar_costo_cierre(date, uuid, uuid, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, text) to authenticated;

-- ---------------------------------------------------------------------------
-- 3 · Conciliar (Contabilidad: perfil administrador, otra persona)
-- ---------------------------------------------------------------------------
create or replace function public.conciliar_costo_cierre(p_id uuid, p_ok boolean, p_comentario text)
returns void language plpgsql security definer
set search_path = public as $$
declare c public.costos_cierre;
begin
  if not public.es_admin_costo() then
    raise exception 'El costo de cierre lo concilia administración.' using errcode = '42501';
  end if;
  select * into c from public.costos_cierre where id = p_id for update;
  if c.id is null then raise exception 'El costo no existe.'; end if;
  if c.estado <> 'borrador' then raise exception 'Solo se concilia un costo en borrador (este está %).', c.estado; end if;
  if c.cargado_por = auth.uid() then raise exception 'Concilia otra persona de administración.'; end if;
  if length(coalesce(p_comentario, '')) > 300 then raise exception 'El comentario admite hasta 300 caracteres.'; end if;
  if coalesce(p_ok, false) then
    update public.costos_cierre set estado = 'conciliado', conciliado_por = auth.uid(), conciliado_en = now(),
                                    comentario_devolucion = null
     where id = p_id;
  else
    if length(btrim(coalesce(p_comentario, ''))) < 3 then raise exception 'Escriba por qué lo devuelve.'; end if;
    update public.costos_cierre set estado = 'devuelto', devuelto_por = auth.uid(), devuelto_en = now(),
                                    comentario_devolucion = btrim(p_comentario)
     where id = p_id;
  end if;
end $$;
revoke execute on function public.conciliar_costo_cierre(uuid, boolean, text) from public, anon;
grant execute on function public.conciliar_costo_cierre(uuid, boolean, text) to authenticated;

-- ---------------------------------------------------------------------------
-- 4 · Aprobar (Gerencia; administración solo si no hay gerencia activa, con motivo)
-- ---------------------------------------------------------------------------
create or replace function public.aprobar_costo_cierre(p_id uuid, p_ok boolean, p_comentario text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  c public.costos_cierre;
  v_gerencia boolean := public.tiene_perfil('gerencia');
  v_motivo text := nullif(btrim(coalesce(p_comentario, '')), '');
begin
  if not v_gerencia then
    if not public.es_admin_costo() then
      raise exception 'El costo de cierre lo aprueba gerencia.' using errcode = '42501';
    end if;
    if exists (select 1 from public.usuarios where activo and 'gerencia' = any (perfiles)) then
      raise exception 'El costo de cierre lo aprueba gerencia.' using errcode = '42501';
    end if;
    if length(coalesce(v_motivo, '')) < 3 then
      raise exception 'No hay gerencia activa: anote el motivo para aprobar como administración.';
    end if;
  end if;
  if length(coalesce(p_comentario, '')) > 300 then raise exception 'El comentario admite hasta 300 caracteres.'; end if;
  select * into c from public.costos_cierre where id = p_id for update;
  if c.id is null then raise exception 'El costo no existe.'; end if;
  if c.estado <> 'conciliado' then raise exception 'Solo se aprueba un costo conciliado (este está %).', c.estado; end if;
  perform pg_advisory_xact_lock(hashtext('costo_cierre:' || c.mes || ':' || c.lugar_id || ':' || c.producto_id));
  if coalesce(p_ok, false) then
    update public.costos_cierre set estado = 'reemplazado', reemplazado_en = now()
     where mes = c.mes and lugar_id = c.lugar_id and producto_id = c.producto_id and estado = 'aprobado';
    update public.costos_cierre set estado = 'aprobado', aprobado_por = auth.uid(), aprobado_en = now(),
                                    motivo_aprobacion = v_motivo, comentario_devolucion = null
     where id = p_id;
  else
    if length(coalesce(v_motivo, '')) < 3 then raise exception 'Escriba por qué lo devuelve.'; end if;
    update public.costos_cierre set estado = 'devuelto', devuelto_por = auth.uid(), devuelto_en = now(),
                                    comentario_devolucion = v_motivo
     where id = p_id;
  end if;
end $$;
revoke execute on function public.aprobar_costo_cierre(uuid, boolean, text) from public, anon;
grant execute on function public.aprobar_costo_cierre(uuid, boolean, text) to authenticated;

-- ---------------------------------------------------------------------------
-- 5 · Costo vigente (lo usa el netback) y piso frente al costo (aviso en Precios)
-- ---------------------------------------------------------------------------
-- Último aprobado por mes (desc) del producto (o de su producto base) en la planta; sin planta, en cualquiera.
-- Sin permiso de costo: vacío (no error), para que la página no tenga que distinguir.
create or replace function public.costo_cierre_vigente(p_producto uuid, p_lugar uuid)
returns table (id uuid, mes date, version integer, lugar_id uuid, producto_id uuid, costo_usd_t numeric)
language plpgsql stable security definer set search_path = public
as $$
#variable_conflict use_column
begin
  if not public.puede_ver_costo_planta() then return; end if;
  return query
  select c.id, c.mes, c.version, c.lugar_id, c.producto_id, c.costo_usd_t
    from public.costos_cierre c
   where c.estado = 'aprobado'
     and (p_lugar is null or c.lugar_id = p_lugar)
     and c.producto_id in (p_producto, (select producto_base_id from public.productos where id = p_producto))
   order by (c.producto_id = p_producto) desc, c.mes desc
   limit 1;
end $$;
revoke execute on function public.costo_cierre_vigente(uuid, uuid) from public, anon;
grant execute on function public.costo_cierre_vigente(uuid, uuid) to authenticated;

-- Piso FCA (o EXW) vigente hoy en la planta frente al último costo aprobado de cada producto y planta.
create or replace function public.piso_frente_costo()
returns table (producto_id uuid, producto text, lugar_id uuid, lugar text, mes date, version integer,
               costo_usd_t numeric, incoterm text, precio_lista numeric, piso_usd_t numeric, debajo boolean)
language plpgsql stable security definer set search_path = public
as $$
#variable_conflict use_column
declare v_hoy date := (now() at time zone 'America/La_Paz')::date;
begin
  if not public.puede_ver_costo_planta() then return; end if;
  return query
  with ult as (
    select distinct on (c.producto_id, c.lugar_id) c.*
      from public.costos_cierre c
     where c.estado = 'aprobado'
     order by c.producto_id, c.lugar_id, c.mes desc
  )
  select u.producto_id, p.nombre, u.lugar_id, l.nombre, u.mes, u.version, u.costo_usd_t,
         pr.incoterm, pr.precio_lista, pr.precio_piso,
         pr.precio_piso is not null and pr.precio_piso < u.costo_usd_t
    from ult u
    join public.productos p on p.id = u.producto_id
    join public.ubicaciones l on l.id = u.lugar_id
    left join lateral (
      select r.incoterm, r.precio_lista, r.precio_piso
        from public.precios_referencia r
       where r.producto_id = u.producto_id and r.lugar_id = u.lugar_id and r.incoterm in ('FCA', 'EXW')
         and r.vigente_desde <= v_hoy and (r.vigente_hasta is null or r.vigente_hasta >= v_hoy)
       order by (r.incoterm = 'FCA') desc, r.vigente_desde desc
       limit 1
    ) pr on true
   order by p.nombre, l.nombre;
end $$;
revoke execute on function public.piso_frente_costo() from public, anon;
grant execute on function public.piso_frente_costo() to authenticated;

-- ---------------------------------------------------------------------------
-- 6 · Datos del mes para la pantalla de carga
-- ---------------------------------------------------------------------------
-- Turnos aprobados del mes de las líneas del producto (datos_costo_turnos) y toneladas de los cortes quincenales
-- aprobados del mes. Si falta algo, la pantalla lo muestra como aviso; aquí no se frena nada.
create or replace function public.datos_mes_costo(p_producto uuid, p_lugar uuid, p_mes date)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  v_mes date := date_trunc('month', p_mes)::date;
  v_fin date := (date_trunc('month', p_mes) + interval '1 month')::date;
  v_lineas uuid[];
  v_turnos uuid[];
  v_cortes jsonb;
  v_real numeric;
begin
  if not public.puede_ver_costo_planta() then
    raise exception 'Los datos para el costo los ven administración y gerencia.' using errcode = '42501';
  end if;
  if p_mes is null then raise exception 'Elija el mes.'; end if;
  select array_agg(l.id) into v_lineas from public.lineas_planta l
   where l.producto_id is not null
     and l.producto_id in (p_producto, (select producto_base_id from public.productos where id = p_producto));
  select array_agg(t.id) into v_turnos from public.turnos_planta t
   where t.linea_id = any (coalesce(v_lineas, '{}')) and t.estado = 'aprobado' and t.fecha >= v_mes and t.fecha < v_fin;
  select coalesce(jsonb_agg(jsonb_build_object('linea', l.nombre, 'desde', q.desde, 'hasta', q.hasta, 'real_kg', q.real_kg,
                                               'horas_extrusora', q.horas_extrusora) order by q.desde), '[]'),
         sum(q.real_kg)
    into v_cortes, v_real
    from public.cortes_quincena q join public.lineas_planta l on l.id = q.linea_id
   where q.linea_id = any (coalesce(v_lineas, '{}')) and q.estado = 'aprobado' and q.desde >= v_mes and q.desde < v_fin;
  return public.datos_costo_turnos(coalesce(v_turnos, '{}'))
    || jsonb_build_object(
         'mes', v_mes,
         'lineas', coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'nombre', l.nombre, 'registro_produccion', l.registro_produccion)
                                              order by l.orden, l.nombre)
                               from public.lineas_planta l where l.id = any (coalesce(v_lineas, '{}'))), '[]'),
         'turnos_aprobados', coalesce(array_length(v_turnos, 1), 0),
         'cortes', v_cortes,
         'cortes_kg', v_real);
end $$;
revoke execute on function public.datos_mes_costo(uuid, uuid, date) from public, anon;
grant execute on function public.datos_mes_costo(uuid, uuid, date) to authenticated;

-- ---------------------------------------------------------------------------
-- 7 · Corrección del PR #400: capacidad medida de las líneas estimadas sale del último corte aprobado
-- ---------------------------------------------------------------------------
-- Cambia el tipo de salida (columnas fuente, corte_desde, corte_hasta): hay que quitarla y crearla otra vez.
drop function if exists public.capacidad_medida_lineas();
create function public.capacidad_medida_lineas()
returns table (
  linea_id        uuid,
  linea           text,
  producto_id     uuid,
  turnos          integer,
  kg_producidos   numeric,
  horas_efectivas numeric,
  kg_h_medido     numeric,
  capacidad_kg_h  numeric,
  medida          boolean,
  fuente          text,
  corte_desde     date,
  corte_hasta     date
)
language plpgsql stable security definer set search_path = public
as $$
#variable_conflict use_column
begin
  if not public.lee_planta() then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  return query
  with ult as (
    select x.* from (
      select t.id, t.linea_id, t.cerrado_en,
             coalesce(t.hora_inicio, tp.hora_inicio) as ini, coalesce(t.hora_fin, tp.hora_fin) as fin,
             row_number() over (partition by t.linea_id
                                order by t.fecha desc, coalesce(t.hora_inicio, tp.hora_inicio) desc nulls last, t.abierto_en desc) as n
        from public.turnos_planta t
        left join public.turnos_plantilla tp on tp.id = t.turno_id
       where t.estado = 'aprobado'
    ) x where x.n <= 10
  ),
  por_turno as (
    select u.id, u.linea_id,
           case when u.ini is not null and u.fin is not null
                then extract(epoch from (u.fin - u.ini + case when u.fin <= u.ini then interval '24 hours' else interval '0' end)) / 3600
                else 0 end as h_prog,
           (select coalesce(sum(coalesce(e.minutos,
                     ceil(extract(epoch from (coalesce(e.parada_fin, u.cerrado_en) - e.parada_inicio)) / 60)::integer)), 0)
              from public.eventos_turno e
             where e.turno_id = u.id and e.tipo = 'parada' and e.anulado_en is null) as min_par,
           (select coalesce(sum(e.kg), 0)
              from public.eventos_turno e
             where e.turno_id = u.id and e.tipo in ('envasado', 'transferencia') and e.anulado_en is null) as kg
      from ult u
  ),
  tot as (
    select p.linea_id, count(*)::integer as n, sum(p.kg) as kg,
           sum(p.h_prog) as h_prog, sum(p.min_par) as min_par
      from por_turno p
     group by p.linea_id
  ),
  -- Último corte quincenal aprobado de cada línea (producción real y horas de extrusora de la quincena).
  corte as (
    select distinct on (q.linea_id) q.linea_id, q.desde, q.hasta, q.real_kg, q.horas_extrusora
      from public.cortes_quincena q
     where q.estado = 'aprobado'
     order by q.linea_id, q.desde desc
  )
  select l.id, l.nombre, l.producto_id,
         case when l.registro_produccion = 'estimado' then 0 else coalesce(t.n, 0) end,
         case when l.registro_produccion = 'estimado' then coalesce(c.real_kg, 0) else coalesce(t.kg, 0) end,
         case when l.registro_produccion = 'estimado' then round(coalesce(c.horas_extrusora, 0), 2)
              else round(greatest(coalesce(t.h_prog, 0) - coalesce(t.min_par, 0) / 60.0, 0), 2) end,
         case when l.registro_produccion = 'estimado'
              then case when coalesce(c.horas_extrusora, 0) > 0 then round(c.real_kg / c.horas_extrusora, 1) end
              else case when coalesce(t.h_prog, 0) - coalesce(t.min_par, 0) / 60.0 > 0
                        then round(t.kg / (t.h_prog - t.min_par / 60.0), 1) end end,
         l.capacidad_kg_h,
         case when l.registro_produccion = 'estimado' then coalesce(c.horas_extrusora, 0) > 0 else coalesce(t.n, 0) >= 10 end,
         case when l.registro_produccion = 'estimado' then 'corte' else 'turnos' end,
         case when l.registro_produccion = 'estimado' then c.desde end,
         case when l.registro_produccion = 'estimado' then c.hasta end
    from public.lineas_planta l
    left join tot t on t.linea_id = l.id
    left join corte c on c.linea_id = l.id
   where l.activo
   order by l.orden, l.nombre;
end $$;

comment on function public.capacidad_medida_lineas() is
  'Etapa 3 + 2B: kg/h medidos por línea activa frente a la capacidad cargada. Líneas que pesan: últimos 10 turnos aprobados (envasado + transferencia ÷ horas efectivas). Líneas estimadas: real_kg ÷ horas de extrusora del último corte quincenal aprobado. Sin costos ni personas.';

revoke execute on function public.capacidad_medida_lineas() from public, anon;
grant execute on function public.capacidad_medida_lineas() to authenticated;

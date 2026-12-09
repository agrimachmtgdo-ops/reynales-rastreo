-- =============================================================================
-- Reportes R2b: causa con responsable, OTIF bruto y controlable, y punto de medición
-- (plan R2 aprobado por Ronald el 2026-12-09; diseño Subframe aprobado el 2026-12-09).
--
--  * causas_falla: una causa por envío que no cumplió, con su responsable. Logística la
--    confirma (el sistema la sugiere); las causas ajenas (cliente, aduana, bloqueo, clima)
--    quedan «pendientes» hasta que gerencia valide si salen del OTIF controlable.
--    El OTIF bruto cuenta todo; el controlable deja fuera solo las exclusiones validadas.
--  * pedidos.punto_medicion: dónde se mide la entrega (fábrica, El Alto, frontera, puerto o
--    bodega del cliente). Sin confirmar, el pedido se mide como antes (hito carga/entrega).
--  * reporte_cumplimiento: mide en el punto elegido y devuelve la causa sugerida y la confirmada.
--
-- No cambia datos existentes: tablas y columnas nuevas, funciones nuevas y una función de
-- lectura reemplazada. Reversión: supabase/revertir/20270707000100_reportes_r2b.sql.
-- =============================================================================

-- ---------------------------------------------------------------------------
-- 1. Catálogo de causas (fijo) y su responsable
-- ---------------------------------------------------------------------------
create or replace function public.responsable_causa(p_causa text)
returns text language sql immutable set search_path = public as $$
  select case
    when p_causa like 'transportista\_%' then 'transportista'
    when p_causa in ('fabrica', 'calidad', 'cliente', 'aduana', 'bloqueo', 'clima') then p_causa
  end
$$;
comment on function public.responsable_causa(text) is
  'R2b: responsable de una causa de falla (transportista, fabrica, calidad, cliente, aduana, bloqueo, clima).';

create or replace function public.causa_ajena(p_causa text)
returns boolean language sql immutable set search_path = public as $$
  select p_causa in ('cliente', 'aduana', 'bloqueo', 'clima')
$$;
comment on function public.causa_ajena(text) is
  'R2b: causas ajenas, las únicas que pueden salir del OTIF controlable (con validación de gerencia).';

-- ---------------------------------------------------------------------------
-- 2. Causa confirmada por envío e historial
-- ---------------------------------------------------------------------------
create table public.causas_falla (
  envio_id        uuid primary key references public.programa_envios (id) on delete cascade,
  causa           text not null check (causa in (
                    'transportista_ausencia', 'transportista_atraso', 'transportista_faltante',
                    'fabrica', 'calidad', 'cliente', 'aduana', 'bloqueo', 'clima')),
  transportista_id uuid references public.transportistas (id) on delete set null,
  nota            text check (nota is null or length(nota) <= 1000),
  sugerida        text,
  exclusion       text not null default 'no_aplica'
                    check (exclusion in ('no_aplica', 'pendiente', 'validada', 'rechazada')),
  confirmado_por  uuid references public.usuarios (id) on delete set null,
  confirmado_en   timestamptz not null default now(),
  validado_por    uuid references public.usuarios (id) on delete set null,
  validado_en     timestamptz,
  nota_validacion text check (nota_validacion is null or length(nota_validacion) <= 1000),
  check ((causa like 'transportista\_%') = (transportista_id is not null) or transportista_id is null)
);
comment on table public.causas_falla is
  'R2b: causa con responsable de cada envío que no cumplió el OTIF. exclusion: no_aplica (propia), pendiente/validada/rechazada (ajena; validada = sale del OTIF controlable).';

create table public.causas_falla_historial (
  id         bigint generated always as identity primary key,
  envio_id   uuid not null references public.programa_envios (id) on delete cascade,
  accion     text not null check (accion in ('confirmada', 'validada', 'rechazada', 'reabierta')),
  causa      text,
  exclusion  text,
  nota       text,
  por        uuid references public.usuarios (id) on delete set null,
  en         timestamptz not null default now()
);
create index causas_falla_historial_envio_idx on public.causas_falla_historial (envio_id, en);
comment on table public.causas_falla_historial is 'R2b: quién confirmó, validó, rechazó o reabrió la causa de cada falla, y cuándo.';

-- Solo se leen y escriben por las funciones de abajo (security definer).
alter table public.causas_falla enable row level security;
alter table public.causas_falla_historial enable row level security;
revoke all on public.causas_falla, public.causas_falla_historial from anon, authenticated;

-- ---------------------------------------------------------------------------
-- 3. Punto de medición del pedido
-- ---------------------------------------------------------------------------
alter table public.pedidos
  add column punto_medicion text check (punto_medicion in ('fabrica', 'el_alto', 'frontera', 'puerto', 'bodega')),
  add column punto_medicion_motivo text,
  add column punto_medicion_por uuid references public.usuarios (id) on delete set null,
  add column punto_medicion_en timestamptz;
comment on column public.pedidos.punto_medicion is
  'R2b: dónde se mide la entrega (OTIF). null = sin confirmar: se mide como antes (hito carga/entrega).';

create table public.cambios_punto_medicion (
  id         bigint generated always as identity primary key,
  pedido_id  uuid not null references public.pedidos (id) on delete cascade,
  anterior   text,
  nuevo      text not null,
  motivo     text,
  por        uuid references public.usuarios (id) on delete set null,
  en         timestamptz not null default now()
);
create index cambios_punto_medicion_pedido_idx on public.cambios_punto_medicion (pedido_id, en);
alter table public.cambios_punto_medicion enable row level security;
revoke all on public.cambios_punto_medicion from anon, authenticated;
comment on table public.cambios_punto_medicion is 'R2b: historial del punto de medición de cada pedido.';

-- Punto sugerido según el Incoterm y el tipo de destino (el panel lo muestra y lo propone).
create or replace function public.punto_sugerido(p_incoterm text, p_destino_tipo text)
returns text language sql immutable set search_path = public as $$
  select case
    when upper(coalesce(p_incoterm, '')) = 'EXW' or p_destino_tipo = 'fabrica' then 'fabrica'
    when upper(p_incoterm) in ('FOB', 'FAS', 'CFR', 'CIF') then 'puerto'
    when p_destino_tipo = 'frontera' then 'frontera'
    when upper(p_incoterm) = 'FCA' then 'el_alto'
    else 'bodega'
  end
$$;

-- ---------------------------------------------------------------------------
-- 4. Funciones de escritura
-- ---------------------------------------------------------------------------
create or replace function public.confirmar_causa_falla(
  p_envio uuid, p_causa text, p_transportista uuid default null, p_nota text default null, p_sugerida text default null)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_nota text := nullif(trim(coalesce(p_nota, '')), '');
  v_exclusion text;
begin
  if not (public.es_administrador() or public.tiene_perfil('logistica') or public.tiene_perfil('gerencia')) then
    raise exception 'Solo logística, gerencia o el administrador confirman la causa de una falla.' using errcode = '42501';
  end if;
  if not exists (select 1 from public.programa_envios where id = p_envio) then
    raise exception 'No existe ese envío.';
  end if;
  if public.responsable_causa(p_causa) is null then
    raise exception 'Elija una causa de la lista.';
  end if;
  if p_causa like 'transportista\_%' then
    if p_transportista is null or not exists (select 1 from public.transportistas where id = p_transportista) then
      raise exception 'Elija el transportista responsable.';
    end if;
  elsif p_transportista is not null then
    raise exception 'El transportista solo se indica en las causas del transportista.';
  end if;
  if p_sugerida is not null and p_sugerida <> p_causa and (v_nota is null or length(v_nota) < 5) then
    raise exception 'Escriba una nota: la causa elegida no es la sugerida.';
  end if;
  if length(coalesce(v_nota, '')) > 1000 then raise exception 'La nota es demasiado larga (máximo 1000 letras).'; end if;

  v_exclusion := case when public.causa_ajena(p_causa) then 'pendiente' else 'no_aplica' end;
  insert into public.causas_falla (envio_id, causa, transportista_id, nota, sugerida, exclusion, confirmado_por, confirmado_en)
  values (p_envio, p_causa, p_transportista, v_nota, p_sugerida, v_exclusion, auth.uid(), now())
  on conflict (envio_id) do update set
    causa = excluded.causa, transportista_id = excluded.transportista_id, nota = excluded.nota,
    sugerida = excluded.sugerida, exclusion = excluded.exclusion,
    confirmado_por = excluded.confirmado_por, confirmado_en = excluded.confirmado_en,
    validado_por = null, validado_en = null, nota_validacion = null;
  insert into public.causas_falla_historial (envio_id, accion, causa, exclusion, nota, por)
  values (p_envio, 'confirmada', p_causa, v_exclusion, v_nota, auth.uid());
end $$;
comment on function public.confirmar_causa_falla(uuid, text, uuid, text, text) is
  'R2b: logística confirma o cambia la causa de un envío que no cumplió. Causa ajena = exclusión pendiente de gerencia.';

create or replace function public.validar_exclusion(p_envio uuid, p_validar boolean, p_nota text default null)
returns void language plpgsql security definer
set search_path = public as $$
declare
  cf public.causas_falla;
  v_nota text := nullif(trim(coalesce(p_nota, '')), '');
begin
  if not (public.es_administrador() or public.tiene_perfil('gerencia')) then
    raise exception 'Solo gerencia o el administrador validan las exclusiones del OTIF controlable.' using errcode = '42501';
  end if;
  select * into cf from public.causas_falla where envio_id = p_envio for update;
  if cf.envio_id is null then raise exception 'Ese envío no tiene causa confirmada.'; end if;
  if cf.exclusion <> 'pendiente' then raise exception 'Esa exclusión ya fue resuelta.'; end if;
  if not p_validar and (v_nota is null or length(v_nota) < 5) then
    raise exception 'Escriba por qué la falla es propia.';
  end if;
  if length(coalesce(v_nota, '')) > 1000 then raise exception 'La nota es demasiado larga (máximo 1000 letras).'; end if;
  update public.causas_falla
     set exclusion = case when p_validar then 'validada' else 'rechazada' end,
         validado_por = auth.uid(), validado_en = now(), nota_validacion = v_nota
   where envio_id = p_envio;
  insert into public.causas_falla_historial (envio_id, accion, causa, exclusion, nota, por)
  values (p_envio, case when p_validar then 'validada' else 'rechazada' end, cf.causa,
          case when p_validar then 'validada' else 'rechazada' end, v_nota, auth.uid());
end $$;

create or replace function public.reabrir_exclusion(p_envio uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  cf public.causas_falla;
  v_motivo text := nullif(trim(coalesce(p_motivo, '')), '');
begin
  if not (public.es_administrador() or public.tiene_perfil('gerencia')) then
    raise exception 'Solo gerencia o el administrador reabren una exclusión.' using errcode = '42501';
  end if;
  select * into cf from public.causas_falla where envio_id = p_envio for update;
  if cf.envio_id is null or cf.exclusion not in ('validada', 'rechazada') then
    raise exception 'Solo se reabre una exclusión ya validada o rechazada.';
  end if;
  if v_motivo is null or length(v_motivo) < 5 then raise exception 'Escriba el motivo para reabrirla.'; end if;
  if length(v_motivo) > 1000 then raise exception 'El motivo es demasiado largo (máximo 1000 letras).'; end if;
  update public.causas_falla
     set exclusion = 'pendiente', validado_por = null, validado_en = null, nota_validacion = null
   where envio_id = p_envio;
  insert into public.causas_falla_historial (envio_id, accion, causa, exclusion, nota, por)
  values (p_envio, 'reabierta', cf.causa, 'pendiente', v_motivo, auth.uid());
end $$;

create or replace function public.fijar_punto_medicion(p_pedido uuid, p_punto text, p_motivo text default null)
returns void language plpgsql security definer
set search_path = public as $$
declare
  p public.pedidos;
  v_comercial uuid;
  v_tipo text;
  v_motivo text := nullif(trim(coalesce(p_motivo, '')), '');
begin
  if not public.es_personal() then
    raise exception 'Solo el personal de la fábrica cambia el punto de medición.' using errcode = '42501';
  end if;
  if not (public.es_administrador() or public.tiene_perfil('logistica') or public.tiene_perfil('gerencia')
          or public.tiene_perfil('comercial')) then
    raise exception 'Solo comercial, logística, gerencia o el administrador cambian el punto de medición.' using errcode = '42501';
  end if;
  select * into p from public.pedidos where id = p_pedido for update;
  if p.id is null then raise exception 'No existe ese pedido.'; end if;
  select c.comercial_id into v_comercial from public.clientes c where c.id = p.cliente_id;
  if public.solo_clientes_propios() and v_comercial is not null and v_comercial <> auth.uid() then
    raise exception 'Ese pedido es de un cliente de otro comercial.' using errcode = '42501';
  end if;
  if p_punto is null or p_punto not in ('fabrica', 'el_alto', 'frontera', 'puerto', 'bodega') then
    raise exception 'Elija dónde se mide la entrega.';
  end if;
  if p.punto_medicion is not distinct from p_punto then return; end if;
  select d.tipo::text into v_tipo from public.ubicaciones d where d.id = p.destino_id;
  if (p.punto_medicion is not null or p_punto <> public.punto_sugerido(p.incoterm, v_tipo))
     and (v_motivo is null or length(v_motivo) < 5) then
    raise exception 'Escriba el motivo del cambio del punto de medición.';
  end if;
  if length(coalesce(v_motivo, '')) > 500 then raise exception 'El motivo es demasiado largo (máximo 500 letras).'; end if;
  update public.pedidos
     set punto_medicion = p_punto, punto_medicion_motivo = v_motivo,
         punto_medicion_por = auth.uid(), punto_medicion_en = now(),
         hito = case when p_punto = 'fabrica' then 'carga' else 'entrega' end
   where id = p.id;
  insert into public.cambios_punto_medicion (pedido_id, anterior, nuevo, motivo, por)
  values (p.id, p.punto_medicion, p_punto, v_motivo, auth.uid());
end $$;
comment on function public.fijar_punto_medicion(uuid, text, text) is
  'R2b: fija dónde se mide la entrega del pedido. Pide motivo si cambia uno ya fijado o se aparta del sugerido por el Incoterm.';

-- Historial de la causa de un envío (para la ficha), con el mismo filtro que el reporte.
create or replace function public.historial_causa_falla(p_envio uuid)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  v_comercial uuid;
begin
  if not public.es_personal() then raise exception 'Solo el personal de la fábrica.' using errcode = '42501'; end if;
  select c.comercial_id into v_comercial
    from public.programa_envios e join public.pedidos p on p.id = e.pedido_id join public.clientes c on c.id = p.cliente_id
   where e.id = p_envio;
  if public.solo_clientes_propios() and v_comercial is not null and v_comercial <> auth.uid() then
    return '[]'::jsonb;
  end if;
  return coalesce((select jsonb_agg(jsonb_build_object('accion', h.accion, 'causa', h.causa, 'exclusion', h.exclusion,
      'nota', h.nota, 'por', (select u.nombre from public.usuarios u where u.id = h.por), 'en', h.en) order by h.en)
    from public.causas_falla_historial h where h.envio_id = p_envio), '[]'::jsonb);
end $$;

-- ---------------------------------------------------------------------------
-- 5. reporte_cumplimiento: mide en el punto elegido y trae la causa
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.reporte_cumplimiento(p_desde date, p_hasta date, p_cliente uuid DEFAULT NULL::uuid, p_incoterm text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare
  aj jsonb := public.ajustes_cumplimiento();
  v_tol_dias int := (aj ->> 'tolerancia_dias')::int;
  v_tol_pct numeric := (aj ->> 'tolerancia_pct')::numeric;
  v_tol_min int := coalesce((aj ->> 'tolerancia_min')::int, 60);
  v_hoy date := (now() at time zone 'America/La_Paz')::date;
  v_propios boolean := public.solo_clientes_propios();
  resultado jsonb;
begin
  if not public.es_personal() then
    raise exception 'Solo el personal de la fábrica ve el cumplimiento.' using errcode = '42501';
  end if;
  if p_desde is null or p_hasta is null or p_hasta < p_desde or p_hasta - p_desde > 400 then
    raise exception 'Elija un período válido (hasta 13 meses).';
  end if;

  with
  env as (
    select e.id, e.pedido_id, e.numero, e.toneladas, e.entrega_comprometida, e.estado, e.embarque_fecha,
           p.codigo as pedido_codigo, p.tolerancia_pct as tol_pedido, p.cliente_id, c.razon_social as cliente, p.incoterm, p.hito,
           d.nombre as destino, public.mision_de_envio(e.id) as mision_id,
           -- R2b (decisión 9): punto de medición del pedido. Sin confirmar se mide como antes (hito).
           p.punto_medicion,
           coalesce(p.punto_medicion, case when p.hito = 'carga' then 'fabrica' end) as punto,
           d.tipo::text as destino_tipo,
           c.ventana_desde, c.ventana_hasta, public.zona_de_pais(d.pais) as zona
      from public.programa_envios e
      join public.pedidos p on p.id = e.pedido_id
      join public.clientes c on c.id = p.cliente_id
      left join public.ubicaciones d on d.id = p.destino_id
     where e.estado in ('pendiente', 'en_curso', 'cumplido', 'cancelado')
       and e.entrega_comprometida between p_desde and p_hasta
       and (p_cliente is null or p.cliente_id = p_cliente)
       and (p_incoterm is null or p.incoterm = p_incoterm)
       and (not v_propios or c.comercial_id is null or c.comercial_id = auth.uid())
  ),
  -- R2a (QA-R3, decisión 4): toneladas comprometidas = las vigentes del envío. Si se redujeron por una
  -- causa propia (no la pidió el cliente) después del último cambio del cliente, esa reducción sigue
  -- comprometida, salvo la parte que absorbieron otros envíos del mismo pedido con la misma fecha
  -- comprometida o una anterior (envíos cuyo peso subió por un cambio registrado). Pasar toneladas a un
  -- envío con fecha posterior por una causa propia es falla del envío de origen.
  base as (
    select e.id, e.pedido_id, e.entrega_comprometida, e.estado, e.toneladas as vigente,
      coalesce(
        (select cc.toneladas_nueva from public.cambios_compromiso cc
          where cc.envio_id = e.id and cc.tipo = 'reprogramado' and cc.mueve_compromiso and cc.toneladas_nueva is not null
          order by cc.creado_en desc limit 1),
        (select cc.toneladas_anterior from public.cambios_compromiso cc
          where cc.envio_id = e.id and cc.tipo in ('reprogramado', 'cancelado') and cc.toneladas_anterior is not null
          order by cc.creado_en limit 1),
        e.toneladas) as base
      from public.programa_envios e
     where e.pedido_id in (select pedido_id from env)
  ),
  comp as (
    select en.id,
      b.vigente + greatest(0, b.base - b.vigente - coalesce((
        select sum(greatest(0, o.vigente - o.base)) from base o
         where o.pedido_id = b.pedido_id and o.id <> b.id and o.estado <> 'cancelado'
           and o.entrega_comprometida <= b.entrega_comprometida), 0)) as toneladas_comp,
      (select cc.causa from public.cambios_compromiso cc
        where cc.envio_id = en.id and cc.tipo = 'cancelado' order by cc.creado_en desc limit 1) as causa_cancelacion,
      -- Causa propia más reciente (la que explica una falla).
      (select cc.causa from public.cambios_compromiso cc
        where cc.envio_id = en.id and not cc.mueve_compromiso order by cc.creado_en desc limit 1) as causa_propia
      from env en join base b on b.id = en.id
  ),
  -- Camiones vivos de la misión, con su salida de fábrica (R2a, QA-R12: public.salida_camion) y su primera entrega.
  cam as (
    select a.mision_id, a.id, a.tramo, a.toneladas_cargadas, (select pe.kg_recibidos from public.pruebas_entrega pe where pe.asignacion_id = a.id) as kg_recibidos,
      public.salida_camion(a.id) as salida,
      (select min(ev.ocurrido_en) from public.eventos ev
        where ev.asignacion_id = a.id and ev.tipo = 'cambio_etapa' and ev.etapa_nueva = 'entregado') as entrega,
      a.etapa, a.llegada_destino, a.llegada_transbordo,
      (public.frontera_camion(a.id) ->> 'llegada')::timestamptz as llega_frontera
      from public.asignaciones a
      join env en on en.mision_id = a.mision_id
     where a.etapa <> 'cancelado'
  ),
  mis as (
    select m.id, m.codigo, m.etapa, m.actualizado_en,
           greatest(1, coalesce((select max(t.numero) from public.tramos t where t.mision_id = m.id), 1)) as ultimo_tramo
      from public.misiones m join env en on en.mision_id = m.id
  ),
  real as (
    select en.id,
      -- Hito «carga»: salida del último camión del primer tramo (cuando ya salieron todos).
      case when count(*) filter (where ca.tramo = 1) > 0
                and count(*) filter (where ca.tramo = 1 and ca.salida is null) = 0
           then (max(ca.salida) filter (where ca.tramo = 1) at time zone 'America/La_Paz')::date end as fecha_carga,
      -- Hito «entrega»: entrega del último camión del último tramo (misión entregada).
      case when mi.etapa = 'entregado'
           then (coalesce(max(ca.entrega) filter (where ca.tramo = mi.ultimo_tramo), mi.actualizado_en)
                 at time zone 'America/La_Paz')::date end as fecha_entrega,
      sum(ca.toneladas_cargadas) filter (where ca.tramo = 1) as toneladas_real, case when count(*) filter (where ca.tramo = mi.ultimo_tramo) > 0 and count(*) filter (where ca.tramo = mi.ultimo_tramo and ca.kg_recibidos is null) = 0 then round(sum(ca.kg_recibidos) filter (where ca.tramo = mi.ultimo_tramo) / 1000.0, 2) end as toneladas_recibidas,
      -- OTIF por hora: llegada al destino del último camión del último tramo, o su entrega si fue
      -- antes (R1, QA-R13: una llegada registrada después de la entrega no cuenta).
      case when mi.etapa = 'entregado'
           then max(least(ca.llegada_destino, ca.entrega)) filter (where ca.tramo = mi.ultimo_tramo) end as llegada_hora,
      -- R2b: llegada al transbordo (todos los camiones del tramo 1) y a la frontera (todos los del último tramo).
      case when mi.ultimo_tramo > 1 and count(*) filter (where ca.tramo = 1) > 0
                and count(*) filter (where ca.tramo = 1 and ca.llegada_transbordo is null) = 0
           then (max(ca.llegada_transbordo) filter (where ca.tramo = 1) at time zone 'America/La_Paz')::date end as fecha_transbordo,
      case when count(*) filter (where ca.tramo = mi.ultimo_tramo) > 0
                and count(*) filter (where ca.tramo = mi.ultimo_tramo and ca.llega_frontera is null) = 0
           then (max(ca.llega_frontera) filter (where ca.tramo = mi.ultimo_tramo) at time zone 'America/La_Paz')::date end as fecha_frontera,
      count(*) filter (where ca.tramo = 1) as camiones,
      count(*) filter (where ca.tramo = 1 and ca.toneladas_cargadas is null) as sin_peso
      from env en
      join mis mi on mi.id = en.mision_id
      left join cam ca on ca.mision_id = en.mision_id
     group by en.id, mi.etapa, mi.actualizado_en, mi.ultimo_tramo
  ),
  pu as (
    -- R2b: ¿el punto de medición es el destino del pedido? Solo ahí cuentan la ventana del cliente y lo recibido.
    select en.id, (en.punto is null or en.punto in ('bodega', 'puerto')
                   or (en.punto = 'frontera' and en.destino_tipo = 'frontera')) as en_destino
      from env en
  ),
  medidos as (
    select en.*, co.toneladas_comp, co.causa_cancelacion, co.causa_propia, mi.codigo as mision_codigo, pu.en_destino,
           case en.punto
             when 'fabrica' then r.fecha_carga
             when 'el_alto' then coalesce(r.fecha_transbordo, r.fecha_entrega)
             when 'frontera' then case when pu.en_destino then r.fecha_entrega else coalesce(r.fecha_frontera, r.fecha_entrega) end
             else r.fecha_entrega end as fecha_real,
           case when pu.en_destino and r.toneladas_recibidas is not null then r.toneladas_recibidas else r.toneladas_real end as toneladas_real, (pu.en_destino and r.toneladas_recibidas is not null) as recibido_confirmado, coalesce(r.camiones, 0) as camiones, coalesce(r.sin_peso, 0) as sin_peso,
           r.toneladas_real as toneladas_despachadas, r.toneladas_recibidas,
           r.llegada_hora,
           (pu.en_destino and en.ventana_hasta is not null) as por_hora,
           case when pu.en_destino and en.ventana_hasta is not null
                then (en.entrega_comprometida + en.ventana_hasta) at time zone en.zona end as limite
      from env en
      join pu on pu.id = en.id
      join comp co on co.id = en.id
      left join real r on r.id = en.id
      left join mis mi on mi.id = en.mision_id
  ),
  clasificados as (
    select me.*,
      case
        when me.estado = 'cancelado' and me.causa_cancelacion = 'cliente' then null
        when me.estado = 'cancelado' then 'cancelado'
        -- R1 (QA-R4): el envío se mide cuando está cumplido (todos sus camiones), no cuando
        -- se entrega su primera misión; uno en curso pasa a «vencido» si se vence.
        when me.fecha_real is not null and me.estado = 'cumplido' then 'medido'
        when me.entrega_comprometida + v_tol_dias < v_hoy then 'vencido'
        else null
      end as medicion
      from medidos me
  ),
  resultados as (
    select cl.*,
      case cl.medicion
        when 'medido' then
          case when cl.por_hora and cl.llegada_hora is not null
               then cl.llegada_hora <= cl.limite + make_interval(mins => v_tol_min)
               else cl.fecha_real <= cl.entrega_comprometida + v_tol_dias end
        else false end as a_tiempo,
      case
        when cl.medicion = 'cancelado' then false
        when cl.medicion = 'medido' and cl.camiones > 0 and cl.sin_peso = 0 and cl.toneladas_comp > 0
          then abs(cl.toneladas_real - cl.toneladas_comp) <= cl.toneladas_comp * coalesce(cl.tol_pedido, v_tol_pct) / 100
        else null end as completo,
      case when cl.medicion = 'cancelado' then null
           else greatest(0, coalesce(cl.fecha_real, v_hoy) - cl.entrega_comprometida) end as dias_atraso,
      case when cl.medicion = 'medido' and cl.por_hora and cl.llegada_hora is not null
           then greatest(0, ceil(extract(epoch from cl.llegada_hora - cl.limite) / 60))::int end as minutos_atraso
      from clasificados cl
     where cl.medicion is not null
  ),
  -- R2b: sugerencia de causa con lo que el sistema ya sabe (logística la confirma o la cambia).
  aus as (
    select en.id, count(*) as ausentes,
           (array_agg(a.transportista_id order by a.creado_en))[1] as transportista_id
      from env en
      join public.asignaciones a on a.mision_id = en.mision_id and a.ausencia_causa is not null
     group by en.id
  ),
  sug as (
    select r.id,
      case
        when coalesce(r.causa_cancelacion, r.causa_propia) = 'cliente' then 'cliente'
        when coalesce(r.causa_cancelacion, r.causa_propia) = 'produccion' then 'fabrica'
        when coalesce(r.causa_cancelacion, r.causa_propia) = 'transporte' then 'transportista_ausencia'
        when coalesce(r.causa_cancelacion, r.causa_propia) = 'aduana' then 'aduana'
        when coalesce(r.causa_cancelacion, r.causa_propia) = 'clima_via' then 'bloqueo'
        when coalesce(au.ausentes, 0) > 0 then 'transportista_ausencia'
        when r.completo is false and r.recibido_confirmado and r.toneladas_recibidas < r.toneladas_despachadas
             and abs(r.toneladas_despachadas - r.toneladas_comp) <= r.toneladas_comp * coalesce(r.tol_pedido, v_tol_pct) / 100
          then 'transportista_faltante'
      end as causa,
      case
        when coalesce(r.causa_cancelacion, r.causa_propia) in ('cliente', 'produccion', 'transporte', 'aduana', 'clima_via')
          then 'anotada'
        when coalesce(au.ausentes, 0) > 0 then 'ausencias'
        when r.completo is false and r.recibido_confirmado and r.toneladas_recibidas < r.toneladas_despachadas then 'faltante'
      end as motivo,
      coalesce(au.ausentes, 0) as ausentes,
      case when coalesce(r.causa_cancelacion, r.causa_propia) in ('transporte') or coalesce(au.ausentes, 0) > 0
           then au.transportista_id end as transportista_id
      from resultados r
      left join aus au on au.id = r.id
  )
  select coalesce(jsonb_agg(jsonb_build_object(
      'envio_id', r.id, 'pedido_id', r.pedido_id, 'pedido_codigo', r.pedido_codigo, 'numero', r.numero,
      'cliente_id', r.cliente_id, 'cliente', r.cliente, 'incoterm', r.incoterm, 'destino', r.destino, 'hito', r.hito,
      'comprometida', r.entrega_comprometida, 'fecha_real', r.fecha_real, 'embarque', r.embarque_fecha,
      'medicion', r.medicion, 'a_tiempo', r.a_tiempo, 'completo', r.completo,
      'otif', case when r.a_tiempo is false or r.completo is false then false
                   when r.a_tiempo and r.completo then true end,
      'dias_atraso', r.dias_atraso,
      'toneladas_comprometidas', r.toneladas_comp, 'toneladas_reales', r.toneladas_real, 'recibido_confirmado', r.recibido_confirmado,
      'causa', case when r.medicion = 'cancelado' then r.causa_cancelacion else r.causa_propia end,
      'mision_id', r.mision_id, 'mision_codigo', r.mision_codigo,
      'por_hora', r.por_hora,
      'ventana', case when r.por_hora then to_char(r.ventana_desde, 'HH24:MI') || '–' || to_char(r.ventana_hasta, 'HH24:MI') end,
      'llegada', case when r.por_hora then r.llegada_hora end,
      'limite', r.limite,
      'minutos_atraso', r.minutos_atraso,
      'punto', r.punto, 'punto_confirmado', r.punto_medicion is not null, 'destino_tipo', r.destino_tipo,
      'sugerida', sg.causa, 'sugerida_motivo', sg.motivo, 'sugerida_ausentes', sg.ausentes,
      'sugerida_transportista_id', sg.transportista_id,
      'sugerida_transportista', (select t.razon_social from public.transportistas t where t.id = sg.transportista_id),
      'falla', case when cf.envio_id is not null then jsonb_build_object(
        'causa', cf.causa, 'responsable', public.responsable_causa(cf.causa), 'ajena', public.causa_ajena(cf.causa),
        'transportista_id', cf.transportista_id,
        'transportista', (select t.razon_social from public.transportistas t where t.id = cf.transportista_id),
        'nota', cf.nota, 'exclusion', cf.exclusion,
        'confirmado_en', cf.confirmado_en, 'confirmado_por', (select u.nombre from public.usuarios u where u.id = cf.confirmado_por),
        'validado_en', cf.validado_en, 'validado_por', (select u.nombre from public.usuarios u where u.id = cf.validado_por),
        'nota_validacion', cf.nota_validacion) end
    ) order by r.entrega_comprometida, r.pedido_codigo, r.numero), '[]'::jsonb)
    into resultado
    from resultados r
    left join sug sg on sg.id = r.id
    left join public.causas_falla cf on cf.envio_id = r.id;

  return jsonb_build_object('ajustes', aj, 'hoy', v_hoy, 'solo_propios', v_propios, 'envios', resultado);
end $function$;


-- ---------------------------------------------------------------------------
-- 6. Permisos
-- ---------------------------------------------------------------------------
revoke all on function public.confirmar_causa_falla(uuid, text, uuid, text, text) from public, anon;
revoke all on function public.validar_exclusion(uuid, boolean, text) from public, anon;
revoke all on function public.reabrir_exclusion(uuid, text) from public, anon;
revoke all on function public.fijar_punto_medicion(uuid, text, text) from public, anon;
revoke all on function public.historial_causa_falla(uuid) from public, anon;
revoke all on function public.reporte_cumplimiento(date, date, uuid, text) from public, anon;
grant execute on function public.confirmar_causa_falla(uuid, text, uuid, text, text) to authenticated;
grant execute on function public.validar_exclusion(uuid, boolean, text) to authenticated;
grant execute on function public.reabrir_exclusion(uuid, text) to authenticated;
grant execute on function public.fijar_punto_medicion(uuid, text, text) to authenticated;
grant execute on function public.historial_causa_falla(uuid) to authenticated;
grant execute on function public.reporte_cumplimiento(date, date, uuid, text) to authenticated;

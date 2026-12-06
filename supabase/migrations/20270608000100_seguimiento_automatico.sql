-- Corrección 2 · el seguimiento avanza solo (fallas 3 y 7 de la prueba del 6-dic; diseño
-- «Corrección 2 - el seguimiento avanza solo», aprobado por Ronald el 2026-12-06).
--
-- * Prospecto, en el momento (ya no espera la revisión de las 07:00):
--   - al emitir una cotización de su cliente (o de su chat) → «Cotizado», y se une al cliente si no lo estaba;
--   - al generar el pedido → «Ganado»;
--   - si se cancela el pedido (y no queda otro activo) → vuelve a «Cotizado»;
--   - si la cotización se pierde o se anula y no tiene otra abierta → «Perdido».
-- * Tareas:
--   - «… aceptada por WhatsApp: generar pedido» se cierra sola al generar el pedido;
--   - «Responder consulta …» se cierra sola si la cotización se aprueba o se pierde;
--   - si después se cancela el pedido, NO se reabre: se crea una nueva «Revisar pedido cancelado …».
-- * «Anular» una cotización aprobada: solo administración y gerencia, sin pedido activo, con motivo
--   (prueba, error al cargar, el cliente se retractó u otro con detalle). Pasa a «Perdida»; su número no se reutiliza.
--
-- No borra datos. Reversión: supabase/revertir/20270608000100_seguimiento_automatico.sql
set search_path = public, extensions;

-- ── Motivos de anulación ────────────────────────────────────────────────────────────────────
do $$
declare v text;
begin
  select conname into v from pg_constraint
   where conrelid = 'public.cotizaciones'::regclass and contype = 'c' and pg_get_constraintdef(oid) like '%perdida_motivo%';
  if v is not null then execute format('alter table public.cotizaciones drop constraint %I', v); end if;
end $$;
alter table public.cotizaciones add constraint cotizaciones_perdida_motivo_check
  check (perdida_motivo in ('precio', 'plazo', 'calidad', 'competidor', 'no_compro', 'flete', 'pago', 'vencida', 'otro',
                            'prueba', 'error_carga', 'retracto'));
alter table public.cotizaciones
  add column anulada_en timestamptz,
  add column anulada_por uuid references public.usuarios (id) on delete set null;
comment on column public.cotizaciones.anulada_en is 'Corrección 2: cuándo se anuló estando aprobada (pasa a perdida; el número no se reutiliza).';

-- ── Tipo de tarea automática ────────────────────────────────────────────────────────────────
alter table public.tareas_comerciales drop constraint tareas_comerciales_origen_check;
alter table public.tareas_comerciales add constraint tareas_comerciales_origen_check
  check (origen in ('manual', 'cotizacion', 'whatsapp', 'sistema'));
alter table public.tareas_comerciales
  add column tipo text check (tipo in ('generar_pedido', 'consulta', 'revisar_cancelado')),
  add column cerrada_sola boolean not null default false;
comment on column public.tareas_comerciales.tipo is 'Corrección 2: tareas que el sistema cierra o crea solo.';

create or replace function public.tarea_tipo_por_titulo()
returns trigger language plpgsql
set search_path = public as $$
begin
  if new.tipo is null then
    new.tipo := case
      when new.titulo like '% aceptada por WhatsApp: generar pedido' then 'generar_pedido'
      when new.titulo like 'Responder consulta sobre la proforma %' then 'consulta' end;
  end if;
  return new;
end $$;
create trigger tareas_tipo_por_titulo before insert on public.tareas_comerciales
  for each row execute function public.tarea_tipo_por_titulo();
update public.tareas_comerciales set tipo = case
    when titulo like '% aceptada por WhatsApp: generar pedido' then 'generar_pedido'
    when titulo like 'Responder consulta sobre la proforma %' then 'consulta' end
 where tipo is null and origen = 'whatsapp';

-- Cierra las tareas pendientes de un tipo de esta cotización (lo hizo el sistema).
create or replace function public.tareas_cerrar_solas(p_cotizacion uuid, p_tipos text[], p_resultado text)
returns integer language plpgsql security definer
set search_path = public as $$
declare v integer;
begin
  update public.tareas_comerciales
     set estado = 'hecha', resultado = left(p_resultado, 300), hecha_en = now(), hecha_por = auth.uid(),
         cerrada_sola = true, actualizado_en = now()
   where cotizacion_id = p_cotizacion and estado = 'pendiente' and tipo = any(p_tipos);
  get diagnostics v = row_count;
  return v;
end $$;

-- ── Prospectos de una cotización ────────────────────────────────────────────────────────────
-- Los del cliente, el del chat de la cotización y los de los chats del cliente.
create or replace function public.cotizacion_prospectos(p_cotizacion uuid)
returns setof uuid language sql stable security definer
set search_path = public as $$
  select distinct p.id
    from public.cotizaciones c
    join public.prospectos p
      on p.cliente_id = c.cliente_id
      or (c.conversacion_id is not null and p.conversacion_id = c.conversacion_id)
      or (p.cliente_id is null and p.conversacion_id in (select w.id from public.wa_conversaciones w where w.cliente_id = c.cliente_id))
   where c.id = p_cotizacion
$$;

-- Pasa el prospecto a un estado, con su anotación «(automático)».
create or replace function public.prospecto_mover_solo(p_id uuid, p_estado text, p_cliente uuid, p_detalle text,
                                                       p_motivo text default null, p_nota text default null)
returns void language plpgsql security definer
set search_path = public as $$
declare v public.prospectos;
begin
  select * into v from public.prospectos where id = p_id for update;
  if v.id is null then return; end if;
  if v.estado = p_estado and v.cliente_id is not distinct from coalesce(v.cliente_id, p_cliente) then return; end if;
  update public.prospectos
     set estado = p_estado,
         estado_desde = case when estado = p_estado then estado_desde else now() end,
         cliente_id = coalesce(cliente_id, p_cliente),
         motivo_perdido = case when p_estado = 'perdido' then coalesce(p_motivo, 'otro') end,
         nota_perdido = case when p_estado = 'perdido' then left(p_nota, 300) end,
         movimiento_en = now(), actualizado_en = now()
   where id = p_id;
  insert into public.prospectos_historial (prospecto_id, usuario_id, detalle)
  values (p_id, auth.uid(), left(p_detalle || ' (automático)', 300));
end $$;

-- ── Cotización: emitir, aprobar, perder ─────────────────────────────────────────────────────
create or replace function public.seguimiento_desde_cotizacion()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  v_cod text := coalesce(public.codigo_cotizacion(new.anio, new.numero), 'borrador');
  p uuid;
  v_estado text;
begin
  -- Emitida (recibe número): el prospecto pasa a Cotizado y queda unido al cliente.
  if new.emitida_en is not null and (tg_op = 'INSERT' or old.emitida_en is null) then
    for p, v_estado in select x.id, x.estado from public.prospectos x where x.id in (select public.cotizacion_prospectos(new.id)) loop
      perform public.prospecto_mover_solo(p, case when v_estado in ('cotizado', 'ganado') then v_estado else 'cotizado' end,
        new.cliente_id, 'Cotizado: se emitió ' || v_cod);
    end loop;
  end if;

  if tg_op = 'UPDATE' and new.estado is distinct from old.estado then
    -- Aprobada o perdida: la consulta pendiente ya no hace falta.
    if new.estado in ('aprobada', 'perdida') then
      perform public.tareas_cerrar_solas(new.id, array['consulta'],
        case new.estado when 'aprobada' then 'Cerrada sola: la cotización se aprobó' else 'Cerrada sola: la cotización se perdió' end);
    end if;
    -- Perdida o anulada: el prospecto pasa a Perdido si no tiene otra cotización abierta.
    if new.estado = 'perdida' then
      perform public.tareas_cerrar_solas(new.id, array['generar_pedido'], 'Cerrada sola: la cotización ' || v_cod
        || case when new.anulada_en is not null then ' se anuló' else ' se perdió' end);
      for p in select x from public.cotizacion_prospectos(new.id) x loop
        if (select estado from public.prospectos where id = p) in ('nuevo', 'contactado', 'calificado', 'cotizado')
           and not exists (
             select 1 from public.cotizaciones o
              where o.id <> new.id and o.estado in ('borrador', 'pendiente_aprobacion', 'enviada', 'aprobada')
                and p in (select public.cotizacion_prospectos(o.id))) then
          perform public.prospecto_mover_solo(p, 'perdido', new.cliente_id,
            'Perdido: ' || v_cod || case when new.anulada_en is not null then ' anulada' else ' perdida' end,
            case new.perdida_motivo when 'precio' then 'precio' when 'plazo' then 'plazo' when 'calidad' then 'calidad'
                                    when 'competidor' then 'otro_proveedor' else 'otro' end,
            'Cotización ' || v_cod || coalesce(': ' || new.perdida_detalle, ''));
        end if;
      end loop;
    end if;
  end if;
  return new;
end $$;
create trigger cotizaciones_seguimiento after insert or update of emitida_en, estado on public.cotizaciones
  for each row execute function public.seguimiento_desde_cotizacion();

-- ── Pedido generado: Ganado y la tarea «generar pedido» se cierra ───────────────────────────
create or replace function public.seguimiento_pedido_generado()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  c public.cotizaciones;
  v_ped text;
  p uuid;
begin
  if new.tipo <> 'pedido_generado' then return new; end if;
  select * into c from public.cotizaciones where id = new.cotizacion_id;
  select codigo into v_ped from public.pedidos where id = new.pedido_id;
  perform public.tareas_cerrar_solas(c.id, array['generar_pedido'], 'Cerrada sola: se generó el pedido ' || coalesce(v_ped, ''));
  for p in select x from public.cotizacion_prospectos(c.id) x loop
    if (select estado from public.prospectos where id = p) <> 'ganado' then
      perform public.prospecto_mover_solo(p, 'ganado', c.cliente_id, 'Ganado: se generó el pedido ' || coalesce(v_ped, '')
        || ' de ' || coalesce(public.codigo_cotizacion(c.anio, c.numero), 'la cotización'));
    end if;
  end loop;
  return new;
end $$;
create trigger cotizacion_eventos_seguimiento after insert on public.cotizacion_eventos
  for each row execute function public.seguimiento_pedido_generado();

-- ── Pedido cancelado: el prospecto vuelve a Cotizado y se crea «revisar pedido cancelado» ─────
create or replace function public.seguimiento_pedido_cancelado()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  c public.cotizaciones;
  v_resp uuid;
  p uuid;
begin
  if new.estado <> 'cancelado' or old.estado = 'cancelado' then return new; end if;
  for c in select q.* from public.cotizaciones q
            where q.pedido_id = new.id or q.id in (select l.cotizacion_id from public.cotizacion_lineas l where l.pedido_id = new.id) loop
    v_resp := coalesce(c.comercial_id, (select comercial_id from public.clientes where id = c.cliente_id));
    if v_resp is not null then
      insert into public.tareas_comerciales (titulo, detalle, vence_en, responsable_id, cliente_id, cotizacion_id, origen, tipo)
      values (left('Revisar pedido cancelado ' || new.codigo || ' (' || coalesce(public.codigo_cotizacion(c.anio, c.numero), 'cotización') || ')', 120),
              left('Se canceló el pedido' || coalesce(': ' || new.motivo_cancelacion, '') || '. Decida si se anula la cotización o se genera otro pedido.', 500),
              now(), v_resp, c.cliente_id, c.id, 'sistema', 'revisar_cancelado');
    end if;
    -- Si no queda ningún pedido activo de sus cotizaciones, el prospecto ganado vuelve a Cotizado.
    for p in select x from public.cotizacion_prospectos(c.id) x loop
      if (select estado from public.prospectos where id = p) = 'ganado'
         and not exists (
           select 1 from public.pedidos d
            where d.id <> new.id and d.estado <> 'cancelado'
              and d.id in (select coalesce(l2.pedido_id, q2.pedido_id) from public.cotizaciones q2
                             left join public.cotizacion_lineas l2 on l2.cotizacion_id = q2.id
                            where p in (select public.cotizacion_prospectos(q2.id)))) then
        perform public.prospecto_mover_solo(p, 'cotizado', c.cliente_id, 'Cotizado: se canceló el pedido ' || new.codigo);
      end if;
    end loop;
  end loop;
  return new;
end $$;
create trigger pedidos_seguimiento after update of estado on public.pedidos
  for each row execute function public.seguimiento_pedido_cancelado();

-- ── Anular una cotización aprobada ──────────────────────────────────────────────────────────
-- Pedidos activos (no cancelados) que salieron de esta cotización.
create or replace function public.cotizacion_pedidos_activos(p_cotizacion uuid)
returns table (pedido_id uuid, codigo text) language sql stable security definer
set search_path = public as $$
  select distinct d.id, d.codigo from public.pedidos d
   where d.estado <> 'cancelado'
     and d.id in (select q.pedido_id from public.cotizaciones q where q.id = p_cotizacion
                  union select l.pedido_id from public.cotizacion_lineas l where l.cotizacion_id = p_cotizacion)
$$;

create or replace function public.cotizacion_anular(p_id uuid, p_motivo text, p_detalle text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  c public.cotizaciones;
  v_ped text;
begin
  if not (public.es_administrador() or public.tiene_perfil('gerencia')) then
    raise exception 'Solo administración y gerencia anulan una cotización aprobada.' using errcode = '42501';
  end if;
  select * into c from public.cotizaciones where id = p_id for update;
  if c.id is null then raise exception 'La cotización no existe.'; end if;
  if c.estado <> 'aprobada' then raise exception 'Solo se anula una cotización aprobada.'; end if;
  select string_agg(codigo, ', ') into v_ped from public.cotizacion_pedidos_activos(p_id);
  if v_ped is not null then
    raise exception 'No se puede anular todavía: tiene el pedido % activo. Cancele primero el pedido.', v_ped;
  end if;
  if p_motivo is null or p_motivo not in ('prueba', 'error_carga', 'retracto', 'otro') then
    raise exception 'Elija el motivo: prueba, error al cargar, el cliente se retractó u otro.';
  end if;
  if p_motivo = 'otro' and length(btrim(coalesce(p_detalle, ''))) < 3 then raise exception 'Con «Otro», escriba el detalle.'; end if;
  update public.cotizaciones
     set estado = 'perdida', perdida_motivo = p_motivo, perdida_detalle = nullif(btrim(coalesce(p_detalle, '')), ''),
         anulada_en = now(), anulada_por = auth.uid()
   where id = p_id;
  insert into public.cotizacion_eventos (cotizacion_id, tipo, detalle)
  values (p_id, 'anulada', jsonb_build_object('motivo', p_motivo, 'detalle', nullif(btrim(coalesce(p_detalle, '')), '')));
end $$;

-- ── Permisos ────────────────────────────────────────────────────────────────────────────────
revoke all on function public.tarea_tipo_por_titulo(), public.tareas_cerrar_solas(uuid, text[], text),
  public.cotizacion_prospectos(uuid), public.prospecto_mover_solo(uuid, text, uuid, text, text, text),
  public.seguimiento_desde_cotizacion(), public.seguimiento_pedido_generado(), public.seguimiento_pedido_cancelado(),
  public.cotizacion_pedidos_activos(uuid), public.cotizacion_anular(uuid, text, text) from public, anon;
revoke all on function public.tarea_tipo_por_titulo(), public.tareas_cerrar_solas(uuid, text[], text),
  public.cotizacion_prospectos(uuid), public.prospecto_mover_solo(uuid, text, uuid, text, text, text),
  public.seguimiento_desde_cotizacion(), public.seguimiento_pedido_generado(), public.seguimiento_pedido_cancelado()
  from authenticated;
grant execute on function public.cotizacion_pedidos_activos(uuid), public.cotizacion_anular(uuid, text, text) to authenticated;

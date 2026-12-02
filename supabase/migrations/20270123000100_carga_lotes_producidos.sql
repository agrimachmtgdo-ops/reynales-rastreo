-- =============================================================================
-- Almacén · Fase B3: cargar el camión desde el inventario de lotes (diseño Fase B v3,
-- aprobado por Ronald el 2026-12-01)
--
--  * cargas_lote.lote_producido_id: el lote del camión queda enlazado al lote producido.
--    Los lotes ya cargados antes (escritos a mano) quedan como están.
--  * movimientos_lote: nuevos tipos «carga» (sale del saldo) y «devolucion» (vuelve al saldo
--    si se quita el lote del camión), enlazados a la fila de cargas_lote.
--  * cargar_lote_producido: almacén elige el lote de la lista y la cantidad; el saldo baja solo.
--    No deja cargar más que el saldo. Si el lote no está liberado o ya venció:
--      - modo alerta (por defecto): se carga y queda una alerta en la misión;
--      - modo bloqueo: no se carga.
--  * quitar_lote: si el lote venía del inventario, devuelve la cantidad al saldo.
--  * guardar_lote: no permite corregir a mano un lote enlazado (se quita y se vuelve a cargar).
--  * Interruptor lotes_bloquear_no_liberado (solo administrador), empieza apagado.
--
-- No borra ni modifica datos existentes.
-- Reversión: supabase/revertir/20270123000100_carga_lotes_producidos.sql
-- =============================================================================
set search_path = public, extensions;

alter table public.cargas_lote
  add column lote_producido_id uuid references public.lotes_producidos (id) on delete restrict;
create index cargas_lote_producido_idx on public.cargas_lote (lote_producido_id) where lote_producido_id is not null;
comment on column public.cargas_lote.lote_producido_id is 'Lote del inventario de donde salió (B3). Nulo en los lotes escritos a mano.';

alter table public.movimientos_lote drop constraint movimientos_lote_tipo_check;
alter table public.movimientos_lote add constraint movimientos_lote_tipo_check
  check (tipo in ('produccion', 'inventario_inicial', 'ajuste', 'carga', 'devolucion'));
alter table public.movimientos_lote
  add column asignacion_id uuid references public.asignaciones (id) on delete set null;
comment on column public.movimientos_lote.asignacion_id is 'Camión de la carga o devolución.';

insert into public.configuracion (clave, valor) values ('lotes_bloquear_no_liberado', 'false'::jsonb)
on conflict (clave) do nothing;

create or replace function public.lotes_bloquear_no_liberado()
returns boolean language sql stable security definer
set search_path = public as $$
  select coalesce((select (valor #>> '{}')::boolean from public.configuracion where clave = 'lotes_bloquear_no_liberado'), false)
$$;

create or replace function public.fijar_lotes_bloquear_no_liberado(p_valor boolean)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not public.es_administrador() then
    raise exception 'Solo el administrador cambia este ajuste.' using errcode = '42501';
  end if;
  insert into public.configuracion (clave, valor, actualizado_en) values ('lotes_bloquear_no_liberado', to_jsonb(coalesce(p_valor, false)), now())
  on conflict (clave) do update set valor = excluded.valor, actualizado_en = now();
end $$;

-- ---------------------------------------------------------------------------
-- Cargar un lote del inventario en el camión.
-- p_cantidad: sacos o big bags (enteros); en granel, kg.
-- ---------------------------------------------------------------------------
create or replace function public.cargar_lote_producido(p_asignacion uuid, p_lote uuid, p_cantidad numeric)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  a public.asignaciones;
  l public.lotes_producidos;
  v_hoy date := (now() at time zone 'America/La_Paz')::date;
  v_unid integer;
  v_kg numeric;
  v_id uuid;
  v_problema text;
begin
  if not public.puede_cargar() then
    raise exception 'Solo almacén, logística o el administrador cargan lotes.' using errcode = '42501';
  end if;
  select * into a from public.asignaciones where id = p_asignacion;
  if a.id is null then raise exception 'No existe ese camión.'; end if;
  if coalesce(a.tramo, 1) <> 1 then raise exception 'Los lotes se cargan en el camión que sale de fábrica (tramo 1).'; end if;
  if a.etapa = 'cancelado' then raise exception 'El camión está cancelado.'; end if;
  select * into l from public.lotes_producidos where id = p_lote for update;
  if l.id is null then raise exception 'No existe ese lote.'; end if;
  if p_cantidad is null or p_cantidad <= 0 then raise exception 'Escriba la cantidad que sube al camión.'; end if;

  if l.presentacion = 'granel' then
    v_unid := null;
    v_kg := round(p_cantidad, 1);
    if v_kg > l.saldo_kg then
      raise exception 'Del lote % solo quedan % kg.', l.codigo, to_char(l.saldo_kg, 'FM999G999G990D0');
    end if;
  else
    if p_cantidad <> trunc(p_cantidad) then raise exception 'Los sacos o big bags van en números enteros.'; end if;
    v_unid := p_cantidad::integer;
    if v_unid > coalesce(l.saldo_unidades, 0) then
      raise exception 'Del lote % solo quedan % %.', l.codigo, coalesce(l.saldo_unidades, 0),
        case when l.presentacion = 'big_bag_1200' then 'big bags' else 'sacos' end;
    end if;
    v_kg := v_unid * public.kg_por_unidad(l.presentacion);
  end if;

  v_problema := case
    when l.estado <> 'liberado' and l.vence is not null and l.vence < v_hoy then 'no liberado y vencido'
    when l.estado <> 'liberado' then case l.estado when 'retenido' then 'retenido' when 'en_analisis' then 'en análisis' else 'en producción' end
    when l.vence is not null and l.vence < v_hoy then 'vencido'
  end;
  if v_problema is not null and public.lotes_bloquear_no_liberado() then
    raise exception 'El lote % está % y el bloqueo está activo: no se puede cargar.', l.codigo, v_problema;
  end if;

  -- El mismo lote dos veces en el camión se suma en una sola fila.
  select id into v_id from public.cargas_lote
   where asignacion_id = p_asignacion and lote_producido_id = p_lote;
  if v_id is null then
    insert into public.cargas_lote (asignacion_id, producto_id, lote, fecha_produccion, presentacion, unidades, kg, lote_producido_id)
    values (p_asignacion, l.producto_id, l.codigo, l.fecha_produccion, l.presentacion, v_unid, v_kg, p_lote)
    returning id into v_id;
  else
    perform public.cargar_lote_producido_sumar(v_id, v_unid, v_kg);
  end if;

  insert into public.movimientos_lote (lote_id, tipo, unidades, kg, asignacion_id)
  values (p_lote, 'carga', -v_unid, -v_kg, p_asignacion);

  insert into public.eventos (asignacion_id, tipo, origen, detalle, registrado_por)
  values (p_asignacion, 'nota', 'despacho',
          jsonb_build_object('accion', 'lote_agregado', 'lote', l.codigo, 'presentacion', l.presentacion,
                             'unidades', v_unid, 'kg', v_kg, 'inventario', true),
          auth.uid());
  if v_problema is not null then
    insert into public.eventos (asignacion_id, tipo, origen, detalle, registrado_por)
    values (p_asignacion, 'incidencia', 'sistema',
            jsonb_build_object('motivo', 'lote_no_liberado', 'lote', l.codigo, 'situacion', v_problema),
            auth.uid());
  end if;
  return v_id;
exception when unique_violation then
  raise exception 'Ese número de lote ya está en este camión escrito a mano: quítelo y cárguelo desde el inventario.';
end $$;

-- ---------------------------------------------------------------------------
-- Quitar un lote del camión: si venía del inventario, la cantidad vuelve al saldo.
-- ---------------------------------------------------------------------------
create or replace function public.quitar_lote(p_lote_id uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare l public.cargas_lote;
begin
  if not public.puede_cargar() then
    raise exception 'Solo almacén, logística o el administrador corrigen los lotes.' using errcode = '42501';
  end if;
  delete from public.cargas_lote where id = p_lote_id returning * into l;
  if l.id is null then raise exception 'No existe ese lote.'; end if;
  if l.lote_producido_id is not null then
    perform 1 from public.lotes_producidos where id = l.lote_producido_id for update;
    insert into public.movimientos_lote (lote_id, tipo, unidades, kg, asignacion_id)
    values (l.lote_producido_id, 'devolucion', l.unidades, l.kg, l.asignacion_id);
  end if;
  insert into public.eventos (asignacion_id, tipo, origen, detalle, registrado_por)
  values (l.asignacion_id, 'nota', 'despacho',
          jsonb_build_object('accion', 'lote_quitado', 'lote', l.lote, 'presentacion', l.presentacion,
                             'unidades', l.unidades, 'kg', l.kg, 'inventario', l.lote_producido_id is not null),
          auth.uid());
end $$;

-- Un lote enlazado al inventario no se corrige a mano (cambiaría la cantidad sin mover el saldo).
create or replace function public.trg_carga_lote_enlazada()
returns trigger language plpgsql
set search_path = public as $$
begin
  if old.lote_producido_id is not null and current_setting('reynales.carga_inventario', true) is distinct from 'si'
     and (new.unidades is distinct from old.unidades or new.kg is distinct from old.kg or new.lote is distinct from old.lote
          or new.producto_id is distinct from old.producto_id or new.presentacion is distinct from old.presentacion) then
    raise exception 'Este lote salió del inventario: para cambiar la cantidad quítelo y vuelva a cargarlo.';
  end if;
  return new;
end $$;
create trigger cargas_lote_enlazada before update on public.cargas_lote
  for each row execute function public.trg_carga_lote_enlazada();

-- cargar_lote_producido suma en una fila enlazada: marca la sesión para que el disparador lo permita.
create or replace function public.cargar_lote_producido_sumar(p_id uuid, p_unid integer, p_kg numeric)
returns void language plpgsql security definer
set search_path = public as $$
begin
  perform set_config('reynales.carga_inventario', 'si', true);
  update public.cargas_lote
     set unidades = case when unidades is null then null else unidades + p_unid end, kg = kg + p_kg
   where id = p_id;
  perform set_config('reynales.carga_inventario', '', true);
end $$;


revoke execute on function public.lotes_bloquear_no_liberado(), public.fijar_lotes_bloquear_no_liberado(boolean),
  public.cargar_lote_producido(uuid, uuid, numeric), public.cargar_lote_producido_sumar(uuid, integer, numeric),
  public.trg_carga_lote_enlazada()
  from public, anon;
revoke execute on function public.cargar_lote_producido_sumar(uuid, integer, numeric), public.trg_carga_lote_enlazada() from authenticated;
grant execute on function public.lotes_bloquear_no_liberado(), public.fijar_lotes_bloquear_no_liberado(boolean),
  public.cargar_lote_producido(uuid, uuid, numeric) to authenticated;

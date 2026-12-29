-- Último saco con peso inferior, igual o superior a su nominal (cuarta ronda, regla 4 de Gerencia). Continúa 20280821000200.
--   · igual: queda registrado con su respaldo y sin diferencia que conciliar;
--   · superior: el movimiento lleva el peso real, pero solo si el lote tiene esos kilos. Pesar no crea existencia: si faltan, se declara el
--     peso en el lote, se pide el ajuste y la carga entra cuando lo aprueban;
--   · la diferencia tiene signo: positiva si el bulto pesó menos, negativa si pesó más. Sigue pendiente hasta que gerencia la concilie;
--   · contra errores de tecleo: menos de la décima parte o más de un décimo sobre el nominal pide confirmación expresa, y más del doble se
--     rechaza. No es una tolerancia comercial: confirmado, el peso vale igual y la diferencia se concilia igual.
-- No cambia filas, movimientos ni saldos. Reversión: supabase/revertir/20280826000100_ultimo_saco_igual_o_superior.sql

alter table public.lotes_ultimo_saco
  drop constraint if exists lotes_ultimo_saco_check,
  drop constraint if exists lotes_ultimo_saco_diferencia_kg_check, -- una reversión con bultos más pesados pudo dejarla quitada
  drop constraint if exists lotes_ultimo_saco_origen_check,
  add constraint lotes_ultimo_saco_check check (peso_bulto_kg > 0 and peso_bulto_kg <= kg_unidad * 2),
  add constraint lotes_ultimo_saco_origen_check check (origen in ('envasado', 'carga', 'venta_local', 'lote')),
  add column peso_confirmado boolean not null default false;
comment on column public.lotes_ultimo_saco.peso_confirmado is 'Quien lo registró confirmó expresamente un peso muy distinto del nominal.';
-- Si la migración se revirtió y vuelve, recupera esa marca de lo que la reversión guardó en «respaldos».
do $$
declare r record;
begin
  for r in select c.oid::regclass as de from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'respaldos' and c.relkind = 'r' and c.relname like 'lotes_ultimo_saco_4b_%' loop
    execute format('update public.lotes_ultimo_saco u set peso_confirmado = true from %s x where x.id = u.id and x.peso_confirmado and not u.peso_confirmado', r.de);
  end loop;
end $$;
comment on column public.lotes_ultimo_saco.diferencia_kg is 'Nominal menos real: positiva si el bulto pesó menos, negativa si pesó más, cero si pesó igual.';

create or replace function public.saco__peso(p_datos jsonb, p_kg_unidad numeric) returns numeric
language plpgsql stable security definer set search_path = public as $$
declare v numeric;
begin
  begin v := round(nullif(btrim(p_datos ->> 'kg_ultimo'), '')::numeric, 1);
  exception when data_exception then raise exception 'Revise el peso del último bulto.'; end;
  if v is null then return null; end if;
  if p_kg_unidad is null then raise exception 'El último bulto se declara solo en sacos o big bags.'; end if;
  if v <= 0 or v = 'NaN' then raise exception 'El peso real del último bulto tiene que ser mayor que cero.'; end if;
  if v > p_kg_unidad * 2 then raise exception 'El último bulto no puede pesar más del doble de su nominal (% kg). Revise el peso.', p_kg_unidad::float8; end if;
  if (v > p_kg_unidad * 1.1 or v < p_kg_unidad * 0.1) and coalesce(p_datos ->> 'kg_ultimo_confirmado', '') not in ('true', 'si') then
    raise exception 'El último bulto pesaría % kg y su nominal es % kg. Si la balanza marca eso, confirme el peso; si no, corríjalo.', replace(v::text, '.', ','), p_kg_unidad::float8;
  end if;
  return v;
end $$;

create or replace function public.saco__guardar(p_lote uuid, p_unidades integer, p_peso numeric, p_datos jsonb, p_origen text, p_origen_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare l public.lotes_producidos; v_kgu numeric; v_tipo text := p_datos ->> 'respaldo_tipo'; v_resp text := btrim(coalesce(p_datos ->> 'respaldo', '')); v_igual boolean;
begin
  select * into l from public.lotes_producidos where id = p_lote for update;
  v_kgu := public.kg_por_unidad(l.presentacion);
  v_igual := p_peso = v_kgu;
  if coalesce(v_tipo, '') not in ('ticket', 'foto', 'referencia') or length(v_resp) not between 3 and 150 then
    raise exception 'Indique el respaldo del peso del último bulto: ticket, foto o referencia, con su número o detalle (de 3 a 150 letras).';
  end if;
  if exists (select 1 from public.lotes_ultimo_saco where lote_id = p_lote and presentacion = l.presentacion and anulado_en is null) then
    raise exception 'El lote % ya tiene declarado su último bulto: solo puede haber uno.', l.codigo;
  end if;
  insert into public.lotes_ultimo_saco (lote_id, presentacion, origen, envasado_silo_id, evento_turno_id, asignacion_id, nota_id,
                                        unidades, kg_unidad, peso_bulto_kg, kg_nominal, kg_real, diferencia_kg, respaldo_tipo, respaldo, peso_confirmado,
                                        estado, conciliado_en, conciliacion_nota)
  values (p_lote, l.presentacion, p_origen, case when p_origen = 'envasado' and exists (select 1 from public.envasados_silo where id = p_origen_id) then p_origen_id end,
          case when p_origen = 'envasado' and exists (select 1 from public.eventos_turno where id = p_origen_id) then p_origen_id end,
          case when p_origen = 'carga' then p_origen_id end, case when p_origen = 'venta_local' then p_origen_id end,
          p_unidades, v_kgu, p_peso, p_unidades * v_kgu, p_unidades * v_kgu - (v_kgu - p_peso), v_kgu - p_peso, v_tipo, v_resp,
          p_peso > v_kgu * 1.1 or p_peso < v_kgu * 0.1,
          case when v_igual then 'conciliado' else 'pendiente' end, case when v_igual then now() end, case when v_igual then 'Pesó su nominal: sin diferencia que conciliar.' end);
end $$;

create or replace function public.saco__declarar_carga(p_lote uuid, p_unidades numeric, p_datos jsonb, p_origen text, p_origen_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare l public.lotes_producidos; v numeric; v_ya numeric; v_kgu numeric; v_falta numeric;
begin
  select * into l from public.lotes_producidos where id = p_lote for update;
  if l.id is null then return; end if;
  v_kgu := public.kg_por_unidad(l.presentacion);
  v := public.saco__peso(p_datos, v_kgu);
  select peso_bulto_kg into v_ya from public.lotes_ultimo_saco where lote_id = p_lote and presentacion = l.presentacion and anulado_en is null and salida_mov_id is null;
  if v is not null then
    if p_unidades is distinct from l.saldo_unidades then
      raise exception 'El último bulto sale con todo lo que queda del lote %: quedan %. Cárguelos todos o deje vacío su peso.', l.codigo, coalesce(l.saldo_unidades, 0);
    end if;
    if v_ya is not null and v_ya <> v then raise exception 'El último bulto del lote % ya está declarado en % kg. Si está mal, gerencia lo anula en Lotes › Ajustes.', l.codigo, replace(v_ya::text, '.', ','); end if;
  end if;
  -- Un bulto más pesado que su nominal solo sale con kilos que el lote ya tiene.
  if coalesce(v, v_ya) > v_kgu and p_unidades = l.saldo_unidades then
    v_falta := l.saldo_unidades * v_kgu + (coalesce(v, v_ya) - v_kgu) - l.saldo_kg;
    if v_falta > 0 then
      raise exception 'Con el último bulto de % kg el lote % necesita % kg más de los que tiene. %', replace(coalesce(v, v_ya)::text, '.', ','), l.codigo, replace(v_falta::text, '.', ','),
        case when v_ya is null then 'Declare ese peso en Lotes › Ajustes y pida el ajuste' else 'Pida el ajuste en Lotes › Ajustes' end || ': la carga se registra cuando lo aprueben.';
    end if;
  end if;
  if v is not null and v_ya is null then perform public.saco__guardar(p_lote, l.saldo_unidades, v, p_datos, p_origen, p_origen_id); end if;
end $$;

-- Declarar el peso con el bulto todavía en el lote. No mueve inventario. Repetir la misma declaración devuelve la que ya está.
create function public.saco_declarar(p_lote uuid, p_datos jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare l public.lotes_producidos; v numeric; u public.lotes_ultimo_saco;
begin
  if not public.puede_registrar_lotes() then raise exception 'Solo producción, almacén, logística o el administrador declaran el último bulto.' using errcode = '42501'; end if;
  select * into l from public.lotes_producidos where id = p_lote for update;
  if l.id is null then raise exception 'No existe ese lote.'; end if;
  v := public.saco__peso(p_datos, public.kg_por_unidad(l.presentacion));
  if v is null then raise exception 'Escriba cuánto pesó el último bulto.'; end if;
  if coalesce(l.saldo_unidades, 0) <= 0 then raise exception 'El lote % no tiene bultos en planta.', l.codigo; end if;
  select * into u from public.lotes_ultimo_saco where lote_id = p_lote and presentacion = l.presentacion and anulado_en is null;
  if u.id is not null and u.salida_mov_id is null and u.peso_bulto_kg = v then return u.id; end if;
  perform public.saco__guardar(p_lote, l.saldo_unidades, v, p_datos, 'lote', null);
  return (select id from public.lotes_ultimo_saco where lote_id = p_lote and presentacion = l.presentacion and anulado_en is null);
end $$;

-- Devolución de venta local: cada saco vuelve con su nominal y el último en volver, con lo que resta de la carga, pese más o menos.
create or replace function public.saco__kg_devuelto(p_carga uuid, p_sacos integer, p_ya integer) returns numeric
language sql stable security definer set search_path = public as $$
  select case when c.kg <> c.sacos * li.kg_unidad and exists (select 1 from public.lotes_ultimo_saco u where u.lote_id = c.lote_id and u.salida_nota_id = c.nota_id and u.anulado_en is null)
              then case when p_ya + p_sacos = c.sacos then c.kg - p_ya * li.kg_unidad else p_sacos * li.kg_unidad end
              else c.kg / c.sacos * p_sacos end
    from public.vl_cargas c join public.vl_lineas li on li.id = c.linea_id where c.id = p_carga
$$;

-- Kilos que el lote conserva de más (positivo) o que le faltan (negativo) por el peso del bulto. Nunca más que la diferencia.
create or replace function public.saco__sobrante(p_id uuid) returns numeric
language sql stable security definer set search_path = public as $$
  select case when u.origen = 'envasado' or u.anulado_en is not null then 0
              when u.diferencia_kg >= 0 then greatest(0, least(u.diferencia_kg, x.kg)) else least(0, greatest(u.diferencia_kg, x.kg)) end
    from public.lotes_ultimo_saco u join public.lotes_producidos l on l.id = u.lote_id
   cross join lateral (select l.saldo_kg - (coalesce(l.saldo_unidades, 0) * u.kg_unidad - case when u.salida_mov_id is null then u.diferencia_kg else 0 end) as kg) x
   where u.id = p_id
$$;

create or replace function public.saco_pedir_ajuste(p_id uuid) returns uuid
language plpgsql security definer set search_path = public as $$
declare u public.lotes_ultimo_saco; l public.lotes_producidos; v numeric; v_id uuid;
begin
  if not public.puede_registrar_lotes() then raise exception 'Solo producción, almacén, logística o el administrador piden ajustes de lotes.' using errcode = '42501'; end if;
  perform 1 from public.lotes_producidos where id = (select lote_id from public.lotes_ultimo_saco where id = p_id) for update;
  select * into u from public.lotes_ultimo_saco where id = p_id for update;
  if u.id is null or u.anulado_en is not null then raise exception 'Ese último bulto ya no está declarado.'; end if;
  if u.estado = 'conciliado' then raise exception 'La diferencia de ese bulto ya está conciliada.'; end if;
  if exists (select 1 from public.ajustes_lote_solicitudes where id = u.ajuste_solicitud_id and estado = 'pendiente') then raise exception 'Ya hay un ajuste de ese bulto esperando aprobación.'; end if;
  v := public.saco__sobrante(p_id);
  if v = 0 then raise exception 'Los kilos del lote ya corresponden a ese bulto: no hace falta un ajuste.'; end if;
  select * into l from public.lotes_producidos where id = u.lote_id;
  insert into public.ajustes_lote_solicitudes (lote_id, clase, motivo_tipo, kg, motivo, limite_kg)
  values (l.id, 'ajuste', 'otro', -v, format('Último bulto del lote %s: pesó %s kg de %s. Respaldo: %s %s', l.codigo, replace(u.peso_bulto_kg::text, '.', ','), u.kg_unidad::float8, u.respaldo_tipo, u.respaldo), public.limite_ajuste_lote(l.kg_producidos))
  returning id into v_id;
  update public.lotes_ultimo_saco set ajuste_solicitud_id = v_id where id = p_id;
  return v_id;
end $$;

create or replace function public.saco_conciliar(p_id uuid, p_nota text) returns void
language plpgsql security definer set search_path = public as $$
declare u public.lotes_ultimo_saco; v numeric;
begin
  if not public.aprueba_ajustes_lote() then raise exception 'La diferencia la concilia gerencia o el administrador.' using errcode = '42501'; end if;
  if length(btrim(coalesce(p_nota, ''))) not between 5 and 300 then raise exception 'Escriba con qué se concilió la diferencia (de 5 a 300 letras).'; end if;
  perform 1 from public.lotes_producidos where id = (select lote_id from public.lotes_ultimo_saco where id = p_id) for update;
  select * into u from public.lotes_ultimo_saco where id = p_id for update;
  if u.id is null or u.anulado_en is not null then raise exception 'Ese último bulto ya no está declarado.'; end if;
  if u.estado = 'conciliado' then raise exception 'La diferencia de ese bulto ya está conciliada.'; end if;
  if exists (select 1 from public.ajustes_lote_solicitudes where id = u.ajuste_solicitud_id and estado = 'pendiente') then raise exception 'Primero apruebe o rechace el ajuste pedido por ese bulto.'; end if;
  v := public.saco__sobrante(p_id);
  if v > 0 then raise exception 'El lote conserva % kg que el bulto no pesó: pida el ajuste antes de conciliar.', replace(v::text, '.', ','); end if;
  if v < 0 then raise exception 'Al lote le faltan % kg que el bulto sí pesó: pida el ajuste antes de conciliar.', replace((-v)::text, '.', ','); end if;
  update public.lotes_ultimo_saco set estado = 'conciliado', conciliado_por = auth.uid(), conciliado_en = now(), conciliacion_nota = btrim(p_nota) where id = p_id;
end $$;

revoke all on function public.saco_declarar(uuid, jsonb) from public, anon, authenticated;
grant execute on function public.saco_declarar(uuid, jsonb) to authenticated;
notify pgrst, 'reload schema';

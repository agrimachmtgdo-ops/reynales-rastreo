-- Carga de ventas locales con todos los lotes que hagan falta (Gerencia, 24-dic).
-- 1) vl_carga_lotes: lo que Almacén puede cargar de cada lote para cada nota, sin lo retenido ni lo reservado para otra venta.
-- 2) vl_cargar vuelve a medir al confirmar, con los lotes bloqueados: no repite lote, no carga sin liberación válida, no toma reservas ajenas
--    y no descuenta dos veces la misma nota. La suma debe seguir siendo exactamente la de la nota.
-- Rige solo en la venta local; los camiones siguen con los interruptores de Existencias. No cambia ningún dato.
-- Reversión: supabase/revertir/20280531210000_carga_local_disponible.sql

-- Uso interno. Para una nota, lo propio ya reservado sí se puede cargar.
create function public.vl__lotes_nota(p_nota uuid, p_lotes uuid[])
returns table (lote_id uuid, impedimento text, retenido_kg numeric, reservado_kg numeric, disponible_kg numeric)
language sql stable security definer set search_path = public as $$
  with b as (
    select l.id, l.saldo_kg, coalesce(e.retenido_kg, 0) as ret,
           coalesce(e.impedimento, case when l.estado <> 'liberado' then initcap(replace(l.estado, '_', ' ')) when l.vence < public.erp__hoy() then 'Vencido' end) as imp,
           coalesce((select sum(r.kg - r.consumido_kg - r.liberado_kg) from public.exi_reservas r
                      where r.lote_id = l.id and r.estado = 'activa' and r.nota_id is distinct from p_nota), 0) as otras
      from public.lotes_producidos l left join public.exi__lotes(p_lotes) e on e.lote_id = l.id
     where l.id = any (p_lotes)
  )
  select b.id, b.imp, case when b.imp is null then b.ret else b.saldo_kg end, least(b.otras, b.saldo_kg),
         case when b.imp is null then greatest(b.saldo_kg - b.ret - b.otras, 0) else 0 end
    from b
$$;

-- Lotes con saldo que sirven para cada nota lista de la planta. «cupo» va en sacos enteros, o en kilos si es a granel. Sin montos.
create function public.vl_carga_lotes(p_unidad uuid)
returns table (nota_id uuid, id uuid, codigo text, producto_id uuid, presentacion text, vence date, impedimento text,
               saldo_unidades integer, saldo_kg numeric, retenido_kg numeric, reservado_kg numeric, cupo bigint)
language sql stable security definer set search_path = public as $$
  select n.id, l.id, l.codigo, l.producto_id, l.presentacion, l.vence, d.impedimento, l.saldo_unidades, l.saldo_kg, d.retenido_kg, d.reservado_kg,
         case when l.presentacion = 'granel' then trunc(d.disponible_kg)
              else least(coalesce(l.saldo_unidades, 0), trunc(d.disponible_kg / public.kg_por_unidad(l.presentacion))) end::bigint
    from public.vl_notas n
    cross join lateral (select array_agg(x.id) as ids from public.lotes_producidos x
                         where x.saldo_kg > 0 and exists (select 1 from public.vl_lineas li where li.nota_id = n.id and li.producto_id = x.producto_id and li.presentacion = x.presentacion)) s
    cross join lateral public.vl__lotes_nota(n.id, s.ids) d
    join public.lotes_producidos l on l.id = d.lote_id
   where public.vl_carga() and n.unidad_id = p_unidad and n.estado = 'lista'
   order by n.numero, d.impedimento is not null, l.vence nulls last, l.fecha_produccion, l.codigo
$$;

create or replace function public.vl_cargar(p_nota uuid, p_cargas jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  n public.vl_notas;
  c jsonb;
  v_li public.vl_lineas;
  l public.lotes_producidos;
  v_sacos integer;
  v_falta text;
  v_granel boolean;
  v_kg numeric;
  d record;
begin
  if not public.vl_carga() then raise exception 'La carga la registra almacén o logística.'; end if;
  select * into n from public.vl_notas where id = p_nota for update;
  if not found then raise exception 'La nota no existe.'; end if;
  if n.estado in ('por_cobrar', 'por_aprobar') then raise exception 'La nota todavía no está cobrada (o aprobada): no se carga.'; end if;
  if n.estado in ('cargada', 'salio') then raise exception 'La nota % ya fue cargada: no se descuenta otra vez.', n.codigo; end if;
  if n.estado <> 'lista' then raise exception 'La nota no está esperando carga.'; end if;
  if jsonb_typeof(p_cargas) <> 'array' or jsonb_array_length(p_cargas) = 0 then raise exception 'Indique el lote y los sacos de cada producto.'; end if;
  if exists (select 1 from jsonb_array_elements(p_cargas) x group by x ->> 'linea_id', x ->> 'lote_id' having count(*) > 1) then
    raise exception 'Hay un lote repetido en el mismo producto: junte su cantidad en una sola fila.';
  end if;
  -- Todos los lotes se bloquean en un orden fijo antes de medir: quien llega segundo espera y ve lo que ya cargó el primero.
  perform 1 from public.lotes_producidos where id in (select nullif(x ->> 'lote_id', '')::uuid from jsonb_array_elements(p_cargas) x) order by id for update;
  for c in select * from jsonb_array_elements(p_cargas) loop
    select * into v_li from public.vl_lineas where id = nullif(c ->> 'linea_id', '')::uuid and nota_id = p_nota;
    if not found then raise exception 'Uno de los productos no es de esta nota.'; end if;
    select * into l from public.lotes_producidos where id = nullif(c ->> 'lote_id', '')::uuid for update;
    if not found then raise exception 'Elija el lote.'; end if;
    if l.producto_id <> v_li.producto_id or l.presentacion <> v_li.presentacion then raise exception 'El lote % es de otro producto o presentación.', l.codigo; end if;
    v_sacos := nullif(c ->> 'sacos', '')::integer;
    v_granel := v_li.presentacion = 'granel';
    if v_sacos is null or v_sacos <= 0 then raise exception 'Escriba los sacos contados del lote %.', l.codigo; end if;
    -- Se mide en este momento, no con lo que mostraba la pantalla. Rige siempre en la venta local, aunque los interruptores generales estén apagados.
    v_kg := v_sacos * v_li.kg_unidad;
    select * into d from public.vl__lotes_nota(p_nota, array[l.id]);
    if d.impedimento is not null then
      raise exception 'El lote % no tiene liberación válida (%): no se carga.', l.codigo, lower(d.impedimento);
    end if;
    if v_kg > d.disponible_kg or (not v_granel and v_sacos > coalesce(l.saldo_unidades, 0)) then
      raise exception 'Del lote % hay % para esta nota%.', l.codigo,
        case when v_granel then public.exi__cantidad('granel', d.disponible_kg)
             else least(coalesce(l.saldo_unidades, 0), trunc(d.disponible_kg / v_li.kg_unidad))::bigint || ' sacos disponibles' end,
        coalesce(' (' || nullif(concat_ws(', ', case when d.retenido_kg > 0 then public.exi__cantidad(l.presentacion, d.retenido_kg) || ' retenidos por Calidad' end,
                                                case when d.reservado_kg > 0 then public.exi__cantidad(l.presentacion, d.reservado_kg) || ' reservados para otra venta' end), '') || ')', '');
    end if;
    insert into public.vl_cargas (nota_id, linea_id, lote_id, sacos, kg) values (p_nota, v_li.id, l.id, v_sacos, v_kg);
    insert into public.movimientos_lote (lote_id, tipo, unidades, kg, motivo, nota_venta_id, registrado_por)
    values (l.id, 'carga', case when not v_granel then -v_sacos end, -v_kg, 'Venta local ' || n.codigo, p_nota, auth.uid());
  end loop;
  select string_agg(format('%s: %s de %s sacos', pr.nombre, coalesce(x.cargados, 0), li.sacos), '; ' order by li.orden) into v_falta
    from public.vl_lineas li join public.productos pr on pr.id = li.producto_id
    left join (select linea_id, sum(sacos) cargados from public.vl_cargas where nota_id = p_nota group by linea_id) x on x.linea_id = li.id
   where li.nota_id = p_nota and coalesce(x.cargados, 0) <> li.sacos;
  if v_falta is not null then raise exception 'Los sacos cargados no coinciden con la nota (%).', v_falta; end if;
  update public.vl_notas set estado = 'cargada', cargada_por = auth.uid(), cargada_en = now() where id = p_nota;
end $function$;

revoke all on function public.vl__lotes_nota(uuid, uuid[]), public.vl_carga_lotes(uuid) from public, anon, authenticated;
grant execute on function public.vl_carga_lotes(uuid) to authenticated;

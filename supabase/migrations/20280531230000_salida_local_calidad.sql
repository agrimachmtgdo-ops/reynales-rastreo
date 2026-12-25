-- Portería · Calidad se vuelve a comprobar al dar salida a una venta local (Gerencia, 24-dic).
-- Antes: si un lote ya cargado pasaba a retenido, rechazado, en reproceso o en análisis, la salida solo dejaba un aviso cuando
--    «Calidad obligatoria» estaba apagada.
-- Ahora: en la venta local la salida se impide siempre, estén como estén los interruptores generales, hasta que Calidad lo resuelva.
--    Cuenta el estado de cada lote en el momento de salir; si Calidad está decidiendo a la vez, la salida espera esa decisión.
-- Los camiones siguen igual, con sus interruptores. No cambia cantidades, saldos, movimientos ni notas: solo permite o impide salir.
-- Reversión: supabase/revertir/20280531230000_salida_local_calidad.sql

create or replace function public.exi__trg_salida() returns trigger
language plpgsql security definer set search_path = public as $$
declare r record; j jsonb := to_jsonb(new); v_objeta text;
begin
  if tg_table_name = 'vl_notas' then
    perform 1 from public.lotes_producidos where id in (select c.lote_id from public.vl_cargas c where c.nota_id = new.id and not c.devuelta) order by id for share;
    select string_agg(coalesce(o.codigo, 'sin lote') || ' (' || o.causa || ')', ', ' order by o.codigo) into v_objeta from public.exi__salida_observada(null, new.id) o;
    if v_objeta is not null then
      raise exception 'No puede salir la nota %: Calidad objeta %. Avise a Calidad; la salida se habilita cuando lo resuelva.', new.codigo, v_objeta;
    end if;
    return new;
  end if;
  for r in select * from public.exi__salida_observada(new.id, null) loop
    if public.exi_calidad_obligatoria() and j ->> 'salida_porteria' is not null and coalesce((j ->> 'salida_porteria_autorizada')::boolean, true) then
      if r.lote_id is null then raise exception 'No puede salir: %. Almacén debe registrar el lote de inventario para que Calidad lo verifique.',
        case when r.codigo is null then 'el camión no tiene lotes registrados' else 'el lote ' || r.codigo || ' no está en inventario' end; end if;
      raise exception 'No puede salir: el lote % está % y Calidad no lo liberó. Quítelo de la carga o pida su liberación.', r.codigo, r.causa;
    end if;
    if r.lote_id is not null then
      insert into public.exi_eventos (lote_id, pedido_id, accion, kg, motivo)
      values (r.lote_id, public.exi__pedido_de_asignacion(new.id), 'salida_retenida', r.kg, 'Salió ' || r.causa);
    end if;
  end loop;
  return new;
end $$;

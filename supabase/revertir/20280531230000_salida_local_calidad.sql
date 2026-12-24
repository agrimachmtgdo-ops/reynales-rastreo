-- Revierte 20280531230000: en la venta local, Calidad vuelve a depender de los interruptores generales. No toca notas ni saldos.
create or replace function public.exi__trg_salida() returns trigger
language plpgsql security definer set search_path = public as $$
declare r record; v_local boolean := tg_table_name = 'vl_notas'; j jsonb := to_jsonb(new);
begin
  for r in select * from public.exi__salida_observada(case when not v_local then new.id end, case when v_local then new.id end) loop
    if public.exi_calidad_obligatoria() and (v_local or (j ->> 'salida_porteria' is not null and coalesce((j ->> 'salida_porteria_autorizada')::boolean, true))) then
      if r.lote_id is null then raise exception 'No puede salir: %. Almacén debe registrar el lote de inventario para que Calidad lo verifique.',
        case when r.codigo is null then 'el camión no tiene lotes registrados' else 'el lote ' || r.codigo || ' no está en inventario' end; end if;
      raise exception 'No puede salir: el lote % está % y Calidad no lo liberó. Quítelo de la carga o pida su liberación.', r.codigo, r.causa;
    end if;
    if r.lote_id is not null then
      insert into public.exi_eventos (lote_id, pedido_id, nota_id, accion, kg, motivo)
      values (r.lote_id, case when not v_local then public.exi__pedido_de_asignacion(new.id) end, case when v_local then new.id end, 'salida_retenida', r.kg, 'Salió ' || r.causa);
    end if;
  end loop;
  return new;
end $$;

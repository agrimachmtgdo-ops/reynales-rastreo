-- Vuelve atrás la migración 20280607000100. No toca cierres, lotes ni movimientos. Si ya hay cierres con pesajes
-- individuales o pesajes guardados, NO se revierte: se perdería esa información.
do $$
begin
  if exists (select 1 from public.cierres_dia_planta where captura is not null) or exists (select 1 from public.cierre_pesajes)
     or exists (select 1 from public.cierre_conceptos) or exists (select 1 from public.cierre_pesajes_historial) then
    raise exception 'Ya hay pesajes individuales o cierres registrados con ellos: esta migración no se revierte.';
  end if;
end $$;
drop trigger cierres_dia_suelta_pesajes on public.cierres_dia_planta;
drop function public.trg_cierre_dia_suelta_pesajes();
drop function public.cierre_dia_registrar(uuid, date, uuid, uuid, text, text, uuid, jsonb, jsonb, text);
drop function public.cierre_dia_previsualizar(uuid, date, uuid, uuid, text, text, uuid, jsonb, jsonb);
drop function public.cierre_dia_ejecutar(uuid, date, uuid, uuid, text, text, uuid, jsonb, jsonb);
drop function public.cierre_dia_captura(uuid, date);
create or replace function public.merma_a_silo(t turnos_planta, mo motivos_planta, p_kg numeric, p_evento uuid)
 RETURNS lotes_producidos
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  l public.lotes_producidos;
  v_rechazo text;
  v_silo text;
begin
  select codigo into v_silo from public.silos where id = mo.silo_id and activo for update;
  if v_silo is null then
    raise exception 'El silo de «%» no está activo: revíselo en Catálogos → Planta → Motivos.', mo.nombre;
  end if;
  select public.silo_rechaza_producto(s, p, false) into v_rechazo
    from public.silos s, public.productos p where s.id = mo.silo_id and p.id = mo.producto_id;
  if v_rechazo is not null then raise exception '%', v_rechazo; end if;

  select * into l from public.lotes_producidos
   where turno_id = t.id and producto_id = mo.producto_id and silo_id = mo.silo_id and clase = 'subproducto'
     and motivo_planta_id = mo.id
   order by creado_en desc limit 1
   for update;
  if l.id is null then
    insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase,
                                         kg_producidos, silo_id, turno_id, motivo_planta_id)
    values (mo.producto_id, public.codigo_lote_planta(mo.producto_id, t.fecha), t.fecha, 'granel', 'liberado', 'produccion',
            'subproducto', p_kg, mo.silo_id, t.id, mo.id)
    returning * into l;
  else
    update public.lotes_producidos set kg_producidos = kg_producidos + p_kg where id = l.id returning * into l;
  end if;

  update public.eventos_turno
     set lote_id = l.id, silo_id = mo.silo_id, producto_id = mo.producto_id, clase = 'subproducto',
         detalle = jsonb_build_array(jsonb_build_object('lote_id', l.id, 'codigo', l.codigo, 'kg', p_kg, 'silo', v_silo,
                     'producto', (select nombre from public.productos where id = mo.producto_id)))
   where id = p_evento;
  insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id, motivo)
  values (l.id, 'produccion', p_kg, p_evento, left('Merma ' || mo.nombre || ' · turno ' || t.fecha, 300));
  return l;
end $function$;
drop function public.cierre_concepto_declarar(uuid, date, uuid, text, text, uuid);
drop function public.cierre_pesaje_eliminar(uuid, integer);
drop function public.cierre_dia_pesajes(uuid, date);
drop function public.cierre_concepto_retirar_cero(uuid, date, uuid);
drop function public.cierre_pesaje_guardar(uuid, date, uuid, uuid, integer, jsonb);
drop function public.concepto_de_linea(public.motivos_planta, uuid);
drop function public.cierre_dia_abierto(uuid, date, uuid);
alter table public.cierres_dia_planta drop column captura, drop column variacion_proceso_kg;
drop table public.cierre_pesajes_historial;
drop table public.cierre_conceptos;
drop table public.cierre_pesajes;

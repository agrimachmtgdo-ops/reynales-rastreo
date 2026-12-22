-- Plan Maestro 1.0 · F0-D: integridad de las operaciones. SOLO DIAGNÓSTICO: compara lo que dice cada módulo sobre una
-- misma operación y propone cómo regularizarla. No cambia ningún registro: ninguna función de este archivo escribe.
-- Un caso desaparece solo cuando alguien lo corrige en la pantalla que corresponde.

/** Casos abiertos. `regla` agrupa; `modulo` es quien corrige y `cruce` con qué módulo no coincide. */
create or replace function public.integridad_base()
returns table (regla text, modulo text, cruce text, gravedad text, titulo text, referencia text, detalle text,
               propuesta text, desde date, enlace text)
language sql stable security definer
set search_path = public, pg_temp as $$
  with hoy as (select (now() at time zone 'America/La_Paz')::date as d),
  -- Portería se empezó a usar después que el resto: antes de su primera salida no se exige.
  uso_porteria as (select min(salida_porteria) as desde from public.asignaciones where salida_porteria is not null),
  camion as (
    select a.*, coalesce(v.placa, 'sin placa') as placa, v.peso_bruto_max_kg, m.codigo, m.factura, m.dex, m.envio_id, m.entrega_comprometida,
           m.cliente_id, cl.pais, coalesce(cl.razon_social, 'Sin cliente') as cliente, a.peso_bruto_kg - a.tara_kg as neto,
           (select sum(c.kg) from public.cargas_lote c where c.asignacion_id = a.id) as kg_en_lotes,
           (select min(e.ocurrido_en) from public.eventos e where e.asignacion_id = a.id and e.tipo = 'cambio_etapa' and e.etapa_nueva::text = 'en_ruta') as en_ruta_desde
      from public.asignaciones a
      join public.misiones m on m.id = a.mision_id
      left join public.vehiculos v on v.id = a.vehiculo_id
      left join public.clientes cl on cl.id = m.cliente_id
     where a.etapa <> 'cancelado'
  ),
  salidos as (select c.* from camion c where c.etapa::text in ('en_ruta', 'en_frontera', 'cruzo_frontera', 'entregado')),
  envio as (
    select e.*, p.codigo, p.toneladas as pedido_t, p.entrega_hasta, p.estado::text as pedido_estado, coalesce(cl.razon_social, 'Sin cliente') as cliente,
           coalesce(e.entrega_vigente, e.entrega_comprometida) as entrega,
           (select count(*) from public.asignaciones a join public.misiones m on m.id = a.mision_id
             where m.envio_id = e.id and a.etapa <> 'cancelado' and coalesce(a.tramo, 1) = 1) as camiones,
           (select coalesce(sum(coalesce((a.peso_bruto_kg - a.tara_kg) / 1000.0, a.toneladas_cargadas)), 0) from public.asignaciones a join public.misiones m on m.id = a.mision_id
             where m.envio_id = e.id and a.etapa <> 'cancelado' and a.fin_carga is not null and coalesce(a.tramo, 1) = 1) as cargado_t
      from public.programa_envios e
      join public.pedidos p on p.id = e.pedido_id
      left join public.clientes cl on cl.id = p.cliente_id
     where e.estado::text <> 'cancelado' and p.estado::text <> 'cancelado'
  )
  -- ── Comercial ───────────────────────────────────────────────────────────────────────────
  select 'pedido_sobreprogramado', 'Comercial', 'Despacho', 'media', 'El programa supera lo pedido',
         e.codigo, e.cliente || ': pedido ' || round(e.pedido_t, 1) || ' t, programado ' || round(sum(e.toneladas), 1) || ' t.',
         'Confirmar con el cliente la cantidad y ajustar el pedido o el último envío.', min(e.fecha_carga_planificada), '/pedidos/' || e.pedido_id
    from envio e where e.pedido_t > 0
   group by e.pedido_id, e.codigo, e.cliente, e.pedido_t
  having sum(e.toneladas) > e.pedido_t * (1 + coalesce(public.tolerancia_pedido(e.pedido_id), 0) / 100.0)
  union all
  select 'envio_despues_del_limite', 'Comercial', 'Despacho', 'media', 'Envío programado después de la fecha límite del pedido',
         e.codigo || ' · envío ' || e.numero, e.cliente || ': entrega ' || to_char(e.entrega, 'DD/MM/YYYY') || ', límite del pedido ' || to_char(e.entrega_hasta, 'DD/MM/YYYY') || '.',
         'Acordar la nueva fecha con el cliente y registrarla en el pedido, o adelantar el envío.', e.entrega_hasta, '/pedidos/' || e.pedido_id
    from envio e where e.estado::text <> 'cumplido' and e.pedido_estado <> 'cumplido' and e.entrega > e.entrega_hasta
  union all
  select 'pedido_vencido_con_saldo', 'Comercial', 'Despacho', 'alta', 'Pedido con fecha límite vencida y toneladas sin cargar',
         e.codigo, e.cliente || ': límite ' || to_char(e.entrega_hasta, 'DD/MM/YYYY') || ', cargado ' || round(sum(e.cargado_t), 1) || ' de ' || round(e.pedido_t, 1) || ' t.',
         'Reprogramar el saldo con el cliente o cerrar el pedido con su motivo.', e.entrega_hasta, '/pedidos/' || e.pedido_id
    from envio e, hoy where e.pedido_estado in ('confirmado', 'en_ejecucion') and e.entrega_hasta < hoy.d
   group by e.pedido_id, e.codigo, e.cliente, e.pedido_t, e.entrega_hasta
  having sum(e.cargado_t) < e.pedido_t * (1 - coalesce(public.tolerancia_pedido(e.pedido_id), 0) / 100.0)
  -- ── Compras ─────────────────────────────────────────────────────────────────────────────
  union all
  select 'recepcion_sin_lote_compra', 'Compras', 'Producción', 'alta', 'Materia prima recibida que Compras no tiene en ningún lote',
         coalesce(r.ticket_salida::text, r.placa, 'sin ticket'), coalesce(pr.nombre, 'Producto') || ': ' || replace(to_char(r.neto_kg, 'FM999,999,990'), ',', '.') || ' kg, camión ' || coalesce(r.placa, 'sin placa') || '.',
         'Identificar al productor en Compras para que la recepción entre a su lote.', r.fecha, '/produccion/recepciones/' || r.id
    from public.recepciones_planta r left join public.productos pr on pr.id = r.producto_id
   where r.tipo = 'materia_prima' and r.anulada_en is null and r.estado = 'cerrada'
     and not exists (select 1 from public.erp_lote_camiones c where c.recepcion_id = r.id)
  union all
  select 'soya_sin_precio', 'Compras', 'Finanzas', 'alta', 'Lote de soya recibido y sin precio',
         coalesce('Lote ' || s.numero, 'Lote'), t.nombre || ': ' || replace(to_char(sum(public.erp_kilos_recepcion(r.id)), 'FM999,999,990'), ',', '.') || ' kg a pagar en ' || count(*) || ' camiones, sin deuda reconocida.',
         'Registrar el precio acordado. La deuda nace al aprobarlo.', min(r.fecha), '/erp/soya'
    from public.erp_lotes_soya s join public.terceros t on t.id = s.tercero_id
    join public.erp_lote_camiones c on c.lote_id = s.id join public.recepciones_planta r on r.id = c.recepcion_id
   where s.precio_t is null and s.estado <> 'aprobado' group by s.id, s.numero, t.nombre
  union all
  select 'ticket_repetido', 'Compras', 'Báscula', 'alta', 'Dos recepciones con el mismo ticket, placa y peso bruto',
         'Ticket ' || r.ticket_entrada || ' · ' || coalesce(r.placa, 'sin placa'),
         count(*) || ' recepciones con ' || replace(to_char(r.bruto_kg, 'FM999,999,990'), ',', '.') || ' kg brutos. Netos: ' || string_agg(replace(to_char(r.neto_kg, 'FM999,999,990'), ',', '.'), ' y ' order by r.creado_en) || ' kg.',
         'Comparar con el boleto de balanza. Si es la misma entrega, anular la recepción que sobra con su motivo.', min(r.fecha), '/produccion/recepciones'
    from public.recepciones_planta r
   where r.tipo = 'materia_prima' and r.estado = 'cerrada' and r.anulada_en is null and r.ticket_entrada is not null and r.bruto_kg > 0
   group by r.ticket_entrada, r.placa, r.bruto_kg having count(*) > 1
  -- ── Producción ──────────────────────────────────────────────────────────────────────────
  union all
  select 'turno_sin_aprobar', 'Producción', 'Almacén', 'media', 'Turno cerrado hace más de 48 horas sin aprobar',
         l.nombre || ' · ' || to_char(t.fecha, 'DD/MM/YYYY'), 'Cerrado el ' || to_char(t.cerrado_en at time zone 'America/La_Paz', 'DD/MM/YYYY HH24:MI') || '. Sus kilos pueden cambiar.',
         'Revisar y aprobar el turno, o devolverlo con su observación.', t.fecha, '/produccion/turnos/' || t.id
    from public.turnos_planta t join public.lineas_planta l on l.id = t.linea_id
   where t.estado::text = 'cerrado' and t.cerrado_en < now() - interval '48 hours'
  union all
  select 'saldo_lote_distinto', 'Almacén', 'Producción', 'alta', 'El saldo del lote no es la suma de sus movimientos',
         l.codigo, 'Saldo ' || replace(to_char(l.saldo_kg, 'FM999,999,990'), ',', '.') || ' kg; sus movimientos suman ' || replace(to_char(x.kg, 'FM999,999,990'), ',', '.') || ' kg.',
         'Contar el lote y registrar un ajuste con motivo.', l.fecha_produccion, '/lotes/' || l.id
    from public.lotes_producidos l join lateral (select coalesce(sum(mv.kg), 0) as kg from public.movimientos_lote mv where mv.lote_id = l.id) x on true
   where abs(coalesce(l.saldo_kg, 0) - x.kg) > 1
  -- ── Almacén y báscula ───────────────────────────────────────────────────────────────────
  union all
  select 'cargado_sin_analisis', 'Almacén', 'Producción', 'alta', 'Se cargó un lote que no está liberado por Calidad',
         c.placa || ' · ' || c.codigo, 'Lote ' || l.codigo || ' (' || replace(l.estado::text, '_', ' ') || ') en el camión de ' || c.cliente || '.',
         'Calidad revisa el lote y deja constancia; si no corresponde, corregir el lote declarado en la carga.', coalesce(c.fin_carga::date, c.creado_en::date), '/almacen/' || c.id
    from camion c join public.cargas_lote g on g.asignacion_id = c.id join public.lotes_producidos l on l.id = g.lote_producido_id
   where l.estado::text <> 'liberado'
  union all
  select 'liberado_despues_de_cargar', 'Almacén', 'Producción', 'alta', 'El lote se liberó después de cargarlo',
         c.placa || ' · ' || c.codigo || ' · ' || l.codigo, 'Cargado el ' || to_char(min(g.creado_en) at time zone 'America/La_Paz', 'DD/MM/YYYY HH24:MI') || ' y liberado el ' || to_char(x.liberado at time zone 'America/La_Paz', 'DD/MM/YYYY HH24:MI') || '.',
         'Calidad confirma el resultado del análisis y deja constancia. No cambiar la fecha de liberación.', min(g.creado_en)::date, '/almacen/' || c.id
    from camion c join public.cargas_lote g on g.asignacion_id = c.id join public.lotes_producidos l on l.id = g.lote_producido_id
    join lateral (select min(k.creado_en) as liberado from public.cambios_estado_lote k where k.lote_id = l.id and k.estado_nuevo::text = 'liberado') x on true
   where l.estado::text = 'liberado' and x.liberado > g.creado_en
   group by c.id, c.placa, c.codigo, l.codigo, x.liberado
  union all
  select 'salio_sin_lotes', 'Almacén', 'Despacho', 'alta', 'Camión en viaje o entregado sin lotes registrados',
         c.placa || ' · ' || c.codigo, c.cliente || '. Sin lote no hay trazabilidad del envío.', 'Registrar los lotes con el parte de carga del día.',
         coalesce(c.fin_carga, c.creado_en)::date, '/almacen/' || c.id
    from salidos c where coalesce(c.tramo, 1) = 1 and c.kg_en_lotes is null
  union all
  select 'peso_no_coincide', 'Báscula', 'Almacén', 'media', 'La balanza y los lotes no coinciden',
         c.placa || ' · ' || c.codigo, 'Neto de balanza ' || replace(to_char(c.neto, 'FM999,999,990'), ',', '.') || ' kg; lotes ' || replace(to_char(c.kg_en_lotes, 'FM999,999,990'), ',', '.') || ' kg.',
         'Revisar tara, conteo de sacos y lotes. Guardar la explicación en la ficha.', coalesce(c.fin_carga, c.creado_en)::date, '/almacen/' || c.id
    from camion c where coalesce(c.tramo, 1) = 1 and c.neto > 0 and c.kg_en_lotes > 0
     and abs(c.neto - c.kg_en_lotes) > c.kg_en_lotes * coalesce((select nullif(trim(both '"' from valor::text), '')::numeric from public.configuracion where clave = 'lotes_tolerancia_pct'), 0.5) / 100.0
  union all
  select 'sobrepeso', 'Báscula', 'Despacho', 'alta', 'Peso bruto sobre el máximo del vehículo',
         c.placa || ' · ' || c.codigo, 'Bruto ' || replace(to_char(c.peso_bruto_kg, 'FM999,999,990'), ',', '.') || ' kg; máximo ' || replace(to_char(c.peso_bruto_max_kg, 'FM999,999,990'), ',', '.') || ' kg.',
         'Verificar el máximo registrado del vehículo. Si es correcto, dejar constancia de quién autorizó la salida.', coalesce(c.fin_carga, c.creado_en)::date, '/almacen/' || c.id
    from camion c where c.peso_bruto_kg > c.peso_bruto_max_kg
  union all
  select 'maximo_sin_sustento', 'Despacho', 'Báscula', 'media', 'El peso máximo del vehículo no corresponde a sus ejes',
         v.placa, case when v.configuracion is null then 'Sin configuración de ejes' else 'Configuración ' || v.configuracion || ': referencia ' || replace(to_char(public.peso_bruto_referencia(v.configuracion), 'FM999,999,990'), ',', '.') || ' kg' end
           || case when v.peso_bruto_max_kg is null then '; sin máximo registrado.' else '; máximo registrado ' || replace(to_char(v.peso_bruto_max_kg, 'FM999,999,990'), ',', '.') || ' kg.' end,
         'Confirmar los ejes con los documentos del camión y corregir el máximo en Catálogos.', v.creado_en::date, '/catalogos?pestana=vehiculos'
    from public.vehiculos v
   where exists (select 1 from camion c where c.vehiculo_id = v.id and c.peso_bruto_kg is not null)
     and (v.configuracion is null or v.peso_bruto_max_kg is null or v.peso_bruto_max_kg > public.peso_bruto_referencia(v.configuracion))
  -- ── Portería ────────────────────────────────────────────────────────────────────────────
  union all
  select 'viaje_sin_salida', 'Portería', 'Despacho', 'alta', 'Camión en viaje o entregado sin salida en Portería',
         c.placa || ' · ' || c.codigo, c.cliente || coalesce('. Carga cerrada el ' || to_char(c.fin_carga at time zone 'America/La_Paz', 'DD/MM/YYYY HH24:MI'), '. Sin cierre de carga registrado') || '.',
         'Portería o Logística confirma la hora real de salida y la registra como tardía.', coalesce(c.fin_carga, c.en_ruta_desde, c.creado_en)::date, '/almacen/' || c.id
    from salidos c, uso_porteria u where coalesce(c.tramo, 1) = 1 and c.salida_porteria is null and coalesce(c.en_ruta_desde, c.fin_carga) >= u.desde
  union all
  select 'salio_y_sigue_programado', 'Despacho', 'Portería', 'alta', 'Portería registró la salida y la misión sigue programada',
         c.placa || ' · ' || c.codigo, c.cliente || '. Salió el ' || to_char(c.salida_porteria at time zone 'America/La_Paz', 'DD/MM/YYYY HH24:MI') || '.',
         'Actualizar la etapa del camión con la hora de Portería.', c.salida_porteria::date, '/misiones/' || c.mision_id
    from camion c where c.salida_porteria is not null and c.etapa::text = 'programado'
  -- ── Despacho y rastreo ──────────────────────────────────────────────────────────────────
  union all
  select 'mision_fuera_programa', 'Despacho', 'Comercial', 'media', 'Misión sin envío del programa',
         m.codigo, coalesce(cl.razon_social, 'Sin cliente') || coalesce('. Motivo: ' || m.fuera_programa_motivo, '. Sin motivo registrado') || '.',
         'Vincular la misión a un envío del pedido para que sume a su avance.', m.creado_en::date, '/misiones/' || m.id
    from public.misiones m left join public.clientes cl on cl.id = m.cliente_id
   where m.envio_id is null and m.etapa::text <> 'cancelado'
  union all
  select 'envio_sin_camiones', 'Despacho', 'Comercial', 'alta', 'Envío con fecha de carga vencida y camiones sin asignar',
         e.codigo || ' · envío ' || e.numero, e.cliente || ': carga ' || to_char(e.fecha_carga_planificada, 'DD/MM/YYYY') || ', ' || e.camiones || ' de ' || e.camiones_necesarios || ' camiones.',
         'Asignar los camiones que faltan o reprogramar la fecha con motivo.', e.fecha_carga_planificada, '/programa/' || e.id
    from envio e, hoy where e.estado::text in ('pendiente', 'en_curso') and e.fecha_carga_planificada < hoy.d and e.camiones < e.camiones_necesarios
     and e.cargado_t < e.toneladas * 0.98
  union all
  select 'viaje_sin_rastreo', 'Rastreo', 'Despacho', 'alta', 'Camión en viaje sin noticias en las últimas 12 horas',
         c.placa || ' · ' || c.codigo, c.cliente || '. ' || case when c.ultima_senal is null then 'Nunca vinculó la aplicación.' else 'Última posición ' || to_char(c.ultima_senal at time zone 'America/La_Paz', 'DD/MM/YYYY HH24:MI') || '.' end,
         'Llamar al chofer o al transportista y registrar el contacto. Si ya entregó, cerrar el viaje con su constancia.',
         coalesce(c.ultima_senal, c.en_ruta_desde, c.fin_carga, c.creado_en)::date, '/misiones/' || c.mision_id
    from camion c where c.etapa::text in ('en_ruta', 'en_frontera', 'cruzo_frontera')
     and coalesce(c.ultima_senal, '-infinity') < now() - interval '12 hours'
  union all
  select 'entrega_vencida', 'Despacho', 'Rastreo', 'alta', 'Viaje abierto con la entrega comprometida vencida',
         c.placa || ' · ' || c.codigo, c.cliente || '. Comprometida para el ' || to_char(coalesce(e.entrega, c.entrega_comprometida), 'DD/MM/YYYY') || '.',
         'Confirmar si ya entregó. Si no, registrar la causa y la nueva fecha.', coalesce(e.entrega, c.entrega_comprometida)::date, '/misiones/' || c.mision_id
    from camion c left join envio e on e.id = c.envio_id, hoy
   where c.etapa::text in ('en_ruta', 'en_frontera', 'cruzo_frontera') and coalesce(e.entrega, c.entrega_comprometida)::date < hoy.d
  union all
  select 'entrega_sin_constancia', 'Despacho', 'Finanzas', 'media', 'Entregado sin constancia de recepción',
         c.placa || ' · ' || c.codigo, c.cliente || '. Falta quién recibió y cuánto aceptó.', 'Pedir la guía firmada y registrar la entrega.',
         coalesce(c.llegada_destino, c.fin_carga, c.creado_en)::date, '/misiones/' || c.mision_id
    from camion c where c.etapa = 'entregado' and not exists (select 1 from public.pruebas_entrega p where p.asignacion_id = c.id)
  -- ── Finanzas ────────────────────────────────────────────────────────────────────────────
  union all
  select 'entregado_sin_factura', 'Finanzas', 'Despacho', 'alta', 'Entregado sin factura vinculada',
         c.codigo, c.cliente || ': ' || count(*) || ' camiones entregados.', 'Vincular la factura emitida o emitir la que falta.',
         min(coalesce(c.llegada_destino, c.fin_carga, c.creado_en))::date, '/misiones/' || c.mision_id
    from camion c where c.etapa = 'entregado' and coalesce(c.tramo, 1) = 1 and nullif(btrim(c.factura), '') is null
     and not exists (select 1 from public.erp_factura_camiones f where f.asignacion_id = c.id and f.activa)
     and not exists (select 1 from public.ventas_documentos d join public.ventas_documento_envios x on x.documento_id = d.id
                      where x.envio_id = c.envio_id and d.estado = 'vigente')
   group by c.mision_id, c.codigo, c.cliente
  union all
  select 'factura_sin_registrar', 'Finanzas', 'Despacho', 'media', 'La misión tiene número de factura y Finanzas no la registra',
         c.codigo, c.cliente || ': factura «' || btrim(c.factura) || '» anotada en la misión.', 'Registrar la factura en Ventas con ese número y vincular sus camiones.',
         min(coalesce(c.fin_carga, c.creado_en))::date, '/misiones/' || c.mision_id
    from camion c where nullif(btrim(c.factura), '') is not null and coalesce(c.tramo, 1) = 1 and c.fin_carga is not null
     and not exists (select 1 from public.erp_factura_camiones f where f.asignacion_id = c.id and f.activa)
     and not exists (select 1 from public.ventas_documentos d where d.cliente_id = c.cliente_id and d.estado = 'vigente' and position(btrim(d.numero) in c.factura) > 0)
   group by c.mision_id, c.codigo, c.cliente, c.factura
  union all
  select 'flete_sin_liquidar', 'Finanzas', 'Despacho', 'media', 'Viaje entregado con el flete sin liquidar',
         c.placa || ' · ' || c.codigo, coalesce(t.razon_social, 'Sin transportista') || '.', 'Liquidar el flete en ERP › Fletes.',
         coalesce(c.llegada_destino, c.fin_carga, c.creado_en)::date, '/erp/fletes'
    from camion c left join public.transportistas t on t.id = c.transportista_id
   where c.etapa = 'entregado' and not exists (select 1 from public.erp_flete_viajes v join public.erp_fletes f on f.id = v.liquidacion_id
                                                where v.asignacion_id = c.id and f.estado in ('registrada', 'aprobada'))
  union all
  select 'estiba_sin_liquidar', 'Finanzas', 'Almacén', 'media', 'Carga cerrada con la estiba sin liquidar',
         c.placa || ' · ' || c.codigo,
         case when q.id is null and q2.id is null then 'Sin cuadrilla registrada.' else 'Cuadrilla ' || concat_ws(' y ', q.nombre, q2.nombre) || '.' end,
         case when q.id is null and q2.id is null then 'Registrar la cuadrilla que cargó y liquidar la semana.' else 'Liquidar la semana en ERP › Estiba.' end, c.fin_carga::date, '/almacen/' || c.id
    from camion c left join public.cuadrillas q on q.id = c.cuadrilla_id left join public.cuadrillas q2 on q2.id = c.cuadrilla_relevo_id
   where c.fin_carga is not null and coalesce(c.tramo, 1) = 1
     -- La cuadrilla de planta no cobra; si hubo relevo, basta que una de las dos sea externa.
     and ((q.id is null and q2.id is null) or coalesce(q.tipo, 'planta') <> 'planta' or coalesce(q2.tipo, 'planta') <> 'planta')
     and not exists (select 1 from public.erp_estiba_cargas x join public.erp_estiba e on e.id = x.liquidacion_id where x.asignacion_id = c.id and e.estado in ('registrada', 'aprobada'))
  union all
  select 'pedido_sin_cuenta', 'Finanzas', 'Comercial', 'alta', 'Pedido con camiones cargados y sin cuenta por cobrar',
         p.codigo, coalesce(cl.razon_social, 'Sin cliente') || ': ' || count(*) || ' camiones cargados. '
           || case when k.pedido_id is null then 'El pedido no tiene precio ni condiciones de pago.' else 'Tiene condiciones de pago, pero ninguna cuota.' end,
         'Registrar las condiciones y la factura, o unir el pedido con su saldo inicial.', min(c.fin_carga)::date, '/pedidos/' || p.id
    from camion c join public.programa_envios e on e.id = c.envio_id join public.pedidos p on p.id = e.pedido_id
    left join public.clientes cl on cl.id = p.cliente_id left join public.condiciones_pedido k on k.pedido_id = p.id
   where c.fin_carga is not null and coalesce(c.tramo, 1) = 1 and p.estado::text <> 'cancelado'
     and not exists (select 1 from public.cxc_cuotas q where q.pedido_id = p.id and not q.anulada)
   group by p.id, p.codigo, cl.razon_social, k.pedido_id
  union all
  select 'cuota_vencida', 'Finanzas', 'Comercial', 'alta', 'Cuota vencida sin cobro aplicado completo',
         coalesce(p.codigo, 'Saldo inicial') || ' · cuota ' || k.numero, coalesce(cl.razon_social, 'Sin cliente') || ': ' || k.moneda || ' ' || translate(to_char(k.monto - x.pagado, 'FM999,999,990.00'), ',.', '.,') || ', venció el ' || to_char(k.vence_el, 'DD/MM/YYYY') || '.',
         'Confirmar con el banco si ya pagó. Si no, acordar una fecha con el cliente.', k.vence_el, '/cobranzas'
    from public.cxc_cuotas k left join public.pedidos p on p.id = k.pedido_id left join public.clientes cl on cl.id = k.cliente_id
    cross join lateral (select coalesce(sum(ap.monto), 0) as pagado from public.cxc_aplicaciones ap join public.cxc_abonos b on b.id = ap.abono_id
                         where ap.cuota_id = k.id and b.estado = 'confirmado') x, hoy
   where not k.anulada and k.vence_el < hoy.d and k.monto - x.pagado > 0.01
  union all
  select 'caja_sin_cierre', 'Finanzas', 'Almacén', 'alta', 'Ventas locales cobradas en un día sin cierre de caja',
         u.nombre || ' · ' || to_char(n.dia, 'DD/MM/YYYY'), n.notas || ' notas por Bs ' || translate(to_char(n.total, 'FM999,999,990.00'), ',.', '.,') || '.',
         'Contar la caja y registrar el cierre de ese día.', n.dia, '/erp/ventas-locales/caja'
    from (select v.unidad_id, (v.cobrado_en at time zone 'America/La_Paz')::date as dia, count(*) as notas, sum(v.total) as total
            from public.vl_notas v where v.cobro_id is not null and v.anulada_en is null group by 1, 2) n
    join public.unidades_negocio u on u.id = n.unidad_id, hoy
   where n.dia < hoy.d and not exists (select 1 from public.vl_cierres_caja c where c.unidad_id = n.unidad_id and c.fecha = n.dia)
$$;
revoke all on function public.integridad_base() from public, anon, authenticated;

/** Los casos para la pantalla: administración y gerencia (incluye importes). */
create or replace function public.integridad_operaciones()
returns table (regla text, modulo text, cruce text, gravedad text, titulo text, referencia text, detalle text,
               propuesta text, desde date, enlace text)
language sql stable security definer
set search_path = public, pg_temp as $$
  select b.* from public.integridad_base() b
   where public.es_administrador() or public.tiene_perfil('gerencia')
   order by case b.gravedad when 'alta' then 0 else 1 end, b.modulo, b.regla, b.desde, b.referencia
$$;
revoke all on function public.integridad_operaciones() from public, anon;
grant execute on function public.integridad_operaciones() to authenticated;

-- ── Alertas: una sola por regla de gravedad alta, con la cantidad de casos ──────────────────────
insert into public.alarma_tipos (tipo, nombre, nivel, area, perfiles, cierre, plazo_min, rapida, orden) values
  ('integridad', 'Registros que no coinciden entre módulos', 'resumen', 'administracion', '{gerencia}', 'origen', null, false, 90)
on conflict (tipo) do nothing;

create or replace function public.integridad_alarmas_fuentes()
returns table (tipo text, ref_id text, titulo text, detalle text, quien text, enlace text, desde timestamptz, datos jsonb)
language sql stable security definer
set search_path = public, pg_temp as $$
  select 'integridad', b.regla, b.titulo || ' (' || count(*) || ')',
         left(string_agg(b.referencia, ', ' order by b.desde, b.referencia), 300), b.modulo, '/reportes/integridad?regla=' || b.regla,
         min(b.desde)::timestamp at time zone 'America/La_Paz', jsonb_build_object('casos', count(*))
    from public.integridad_base() b where b.gravedad = 'alta' group by b.regla, b.titulo, b.modulo
$$;
revoke all on function public.integridad_alarmas_fuentes() from public, anon, authenticated;

-- Se conecta al centro de alarmas cambiando un solo punto del texto vigente (no pisa otras fuentes, en cualquier orden).
do $$
declare
  v_def text := pg_get_functiondef('public.alarmas_fuentes(boolean)'::regprocedure);
  c_cierre constant text := 'select d.* from public.despacho_alarmas_fuentes(p_todas) d';
begin
  if position('integridad_alarmas_fuentes' in v_def) > 0 then return; end if;
  if (length(v_def) - length(replace(v_def, c_cierre, ''))) / length(c_cierre) <> 1 then
    raise exception 'alarmas_fuentes no tiene el texto esperado: revise la versión vigente antes de aplicar F0-D.';
  end if;
  -- Entra solo en la pasada completa: estos casos no cambian de un minuto a otro.
  execute replace(v_def, c_cierre, c_cierre || ' union all select ig.* from public.integridad_alarmas_fuentes() ig where p_todas');
end $$;
revoke all on function public.alarmas_fuentes(boolean) from public, anon, authenticated;

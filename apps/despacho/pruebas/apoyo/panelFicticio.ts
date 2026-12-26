/**
 * Datos INVENTADOS para probar el panel gerencial. Ningún nombre, cantidad ni monto sale del ERP ni de la empresa.
 * Las fechas se arman alrededor de `hoy` para que las pruebas no dependan del día en que corren.
 */
const mas = (f: string, d: number) => new Date(Date.parse(`${f}T00:00:00Z`) + d * 86_400_000).toISOString().slice(0, 10);
const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;

export function ficticio(hoy: string) {
  const ahora = `${hoy}T14:00:00Z`, H = id(1), L = id(2);
  const horas = (h: number, fuente: string) => ({ horario_h: h, marcha_h: h - 6, planificada_h: h, parada_min: 95, fuente, disponibilidad_pct: 88, equipos: [] });
  const base = { capacidad_kg_h: 1000, desde: mas(hoy, -6), hasta: hoy, turnos_sin_horas: 0, llenado_oficial_kg: 0, envasado_oficial_kg: 0, envasado_unidades: 0, reproceso_kg: 0, aditivos_kg: 0, dias_con_rendimiento: 0, oee: null, productos: [], por_atender: [] };
  const dia = (d: number, kg: number, campo: 'llenado_kg' | 'envasado_kg') => ({ fecha: mas(hoy, -d), turnos: 1, aprobados: 1, abiertos: 0, provisional: false, envasado_kg: null, envasado_unidades: null, llenado_kg: null, materia_prima_kg: null, soya_kg: null, aditivos_kg: null, his_ext_kg: null, descarte_kg: null, reproceso_kg: null, rendimiento_pct: null, semaforo: null, disponibilidad_pct: null, desempeno_pct: null, calidad_pct: null, oee: null, parada_min: null, [campo]: kg });
  const lineas = [
    { ...base, linea_id: H, linea: 'Harina integral', codigo: 'harina', estimado: true, registro_consumo: 'turno', turnos: 4, aprobados: 3, provisionales: 1, envasado_kg: 6000, llenado_kg: 40000, produccion_kg: 40000, materia_prima_kg: 42000, soya_kg: 30000, aditivos_kg: 8000,
      his_ext_kg: 0, descarte_kg: 0, merma_kg: 0, rendimiento_pct: 91, dias_sin_cierre: 0, horas: horas(48, 'horario'), dias: [dia(3, 10000, 'llenado_kg'), dia(2, 14000, 'llenado_kg'), dia(1, 16000, 'llenado_kg')],
      harina: { factor_en_uso: null, envasado_silo_kg: 6000, envasado_silo_unidades: 120, envasado_real_kg: 6000, cortes: [], silos: [] } },
    { ...base, linea_id: L, linea: 'Soya para leche', codigo: 'leche', estimado: false, registro_consumo: 'dia', turnos: 3, aprobados: 3, provisionales: 0, envasado_kg: 12000, llenado_kg: 0, produccion_kg: 12000, materia_prima_kg: 16000, soya_kg: 16000,
      his_ext_kg: 0, descarte_kg: 900, merma_kg: 0, rendimiento_pct: 75, dias_sin_cierre: 0, horas: horas(24, 'manual'), dias: [dia(2, 6000, 'envasado_kg'), dia(1, 6000, 'envasado_kg')], harina: null },
  ];
  const turno = (n: number, d: number, linea: 'H' | 'L', kg: number, estado = 'aprobado') => ({ id: id(100 + n), fecha: mas(hoy, -d), linea: linea === 'H' ? 'Harina integral' : 'Soya para leche', linea_id: linea === 'H' ? H : L, turno: n % 2 ? 'Mañana' : 'Tarde', codigo: linea === 'H' ? 'harina' : 'leche', estado, estimado: linea === 'H', fuente: 'horario',
    marcha_h: 11, horario_h: 12, parada_min: n === 2 ? 95 : 0, llenado_kg: linea === 'H' ? kg : 0, envasado_kg: linea === 'L' ? kg : 0, disponibilidad_pct: 92, productos: [], aditivos_kg: 0, envasado_unidades: 0 });
  const turnos = [turno(1, 0, 'H', 0, 'abierto'), turno(2, 1, 'H', 16000), turno(3, 1, 'L', 6000), turno(4, 2, 'H', 14000, 'cerrado'), turno(5, 2, 'L', 6000), turno(6, 3, 'H', 10000)];
  // Registros de los turnos: la harina recibe soya, aditivos y HIS-EXT; la leche cierra su balance.
  const ev = (n: number, tipo: string, kg: number, x: object = {}) => ({ turno_id: id(100 + n), tipo, clase: null, destino: null, kg, estimada: false, peso_origen: tipo === 'envasado' ? 'nominal' : null, ...x });
  const consumo = (n: number, soya: number, aditivo: number, his: number) => [ev(n, 'consumo', soya, { clase: 'materia_prima', estimada: true, asiento_estimado: true }), ev(n, 'consumo', aditivo, { clase: 'aditivo' }), ...(his ? [ev(n, 'consumo', his, { clase: 'subproducto', estimada: true, asiento_estimado: true })] : [])];
  const eventos = [...consumo(2, 12000, 3200, 1600), ev(2, 'llenado', 16000, { estimada: true }), ...consumo(4, 10500, 2800, 1400), ev(4, 'llenado', 14000, { estimada: true }), ...consumo(6, 7500, 2000, 1000), ev(6, 'llenado', 10000, { estimada: true }),
    ...[3, 5].flatMap((n) => [ev(n, 'consumo', 8000, { clase: 'materia_prima' }), ev(n, 'envasado', 6000), ev(n, 'merma', 1550, { destino: 'his_ext' }), ev(n, 'merma', 450, { destino: 'descarte' })])];
  const cumplimiento = {
    dias: [{ fecha: mas(hoy, -3), linea_id: H, linea: 'Harina integral', plan_kg: null, real_kg: 10000 }, { fecha: mas(hoy, -2), linea_id: H, linea: 'Harina integral', plan_kg: 20000, real_kg: 14000 }, { fecha: mas(hoy, -1), linea_id: H, linea: 'Harina integral', plan_kg: 20000, real_kg: 16000 },
      { fecha: mas(hoy, -2), linea_id: L, linea: 'Soya para leche', plan_kg: 6000, real_kg: 6000 }, { fecha: mas(hoy, -1), linea_id: L, linea: 'Soya para leche', plan_kg: 6000, real_kg: 6000 }, { fecha: hoy, linea_id: H, linea: 'Harina integral', plan_kg: 20000, real_kg: 0 }],
    turnos: [{ id: id(102), fecha: mas(hoy, -1), linea_id: H, linea: 'Harina integral', turno: 'Tarde', hora_inicio: null, hora_fin: null, estado: 'aprobado', meta_kg: 20000, real_kg: 16000 }], cambios: [],
  };
  const manoObra = { ve_costo: false, turnos: turnos.slice(1).map((t, i) => ({ turno_id: t.id, fecha: t.fecha, estado: t.estado, linea_id: t.linea_id, linea: t.linea, estimado: t.estimado, horario_id: id(9), horario: t.turno, horario_orden: 1, hora_inicio: '07:00', hora_fin: '19:00', turno_h: 12, equipo_id: null, equipo: null,
    jefe: i === 2 ? null : `Jefe de ejemplo ${(i % 2) + 1}`, personas: 4, hh: 48, reemplazos: 0, kg: 1, bolsas: 0, paradas_min: 0, paradas: [], costo: null, costo_completo: null })) };
  const silo = (n: number, saldo: number, control: object | null) => ({ id: id(20 + n), codigo: `SILO-${n}`, nombre: null, producto: 'Harina de ejemplo', capacidad_kg: 10000, capacidad_tipo: 'provisional', saldo_kg: saldo, movimientos: 5, control, conteo_por_aprobar: null,
    balance: { desde: null, inicial_kg: 0, produccion_kg: saldo, recibidas_kg: 0, envasados_kg: 0, realizadas_kg: 0, ajustes_kg: 0, suma_kg: saldo }, turno_pendiente: null, lotes: [{ id: id(30 + n), codigo: `L-${n}`, fecha: mas(hoy, -1), estado: 'liberado', saldo_kg: saldo, sin_control_kg: 0 }], ultimo_ingreso: null, ultimo_envasado: null, detalle: [] });
  const silos = { calculado_en: ahora, corte: null, conteo_abierto: null as string | null, produccion_en_curso: null, silos: [silo(1, 13000, null), silo(2, 4000, { en: `${mas(hoy, -9)}T12:00:00Z`, tipo: 'conteo', comprobado: true, fisico_kg: 3800, libros_kg: 3800, posteriores: 2, tolerancia_pct: 1 })] as unknown[] | null };
  const P1 = id(41), P2 = id(42), P1b = id(43);
  const lote = (n: number, producto_id: string, producto: string, presentacion: string, x: object) => ({ lote_id: id(50 + n), codigo: `LOTE-${n}`, producto_id, producto, presentacion, kg_unidad: 50, nave: null, vence: null, impedimento: null, fisico_kg: 0, retenido_kg: 0, reservado_kg: 0, disponible_kg: 0, en_carga_kg: 0, sin_respaldo_kg: 0, ...x });
  const existencias = [
    lote(1, P1, 'Producto A', 'saco_50', { fisico_kg: 10000, reservado_kg: 2000, disponible_kg: 8000 }), lote(2, P1b, 'Producto A especial', 'saco_50', { fisico_kg: 1000, disponible_kg: 1000 }),
    lote(3, P1, 'Producto A', 'granel', { fisico_kg: 17000, disponible_kg: 17000 }), lote(4, P2, 'Producto B', 'saco_50', { fisico_kg: 5000, retenido_kg: 5000, impedimento: 'Retenido' }),
  ];
  const venta = (n: number, x: object) => ({ tipo: 'pedido', id: id(60 + n), linea_id: null, venta: `PED-${n}`, cliente: `Cliente de ejemplo ${n}`, producto_id: P1, producto: 'Producto A', presentacion: 'saco_50', fecha: mas(hoy, n), prioridad: 'normal', tope_kg: 0, cargado_kg: 0, reservado_kg: 0, por_reservar_kg: 0, disponible_kg: 0, faltante_kg: 0, retenido_kg: 0, puede: true, por_liberar_kg: 0, por_producir_kg: 0, de_otros_kg: 0, ...x });
  const compromisos = [venta(1, { tope_kg: 5000, reservado_kg: 2000, por_reservar_kg: 3000, disponible_kg: 3000 }), venta(2, { tope_kg: 9000, por_reservar_kg: 9000, disponible_kg: 4000, faltante_kg: 5000, por_producir_kg: 5000 })];
  const confiabilidad = {
    corte: ahora, silos: [], sacos: { lotes: 4, unidades: 100, teorico_kg: 16000, lotes_contados: 0, fisico_kg: null, contado_en: null, diferencia_kg: null }, produccion: { calculada_kg: 40000, sin_comprobar_kg: 40000, periodo_calculada_kg: null, comprobada_kg: null },
    cobertura: { teorico_kg: 50000, verificado_kg: 5000, pendientes: 7, pct: 10 },
    controles: [{ clave: 'a', nombre: 'Lotes sin análisis', nivel: 'bloqueo', hoy: '', efecto: 'No se debe vender', casos: 2, kg: 5000, detalle: [] }, { clave: 'b', nombre: 'Turnos sin consumo', nivel: 'advertencia', hoy: '', efecto: 'El rendimiento no es real', casos: 5, kg: null, detalle: [] }, { clave: 'c', nombre: 'Sin casos', nivel: 'informativo', hoy: '', efecto: '', casos: 0, kg: null, detalle: [] }],
  };
  const factura = (n: number, x: object) => ({ id: id(70 + n), clase: 'nota_sin_factura', documento: `NV-${n}`, factura: null, emision: null, sucursal: null, punto_venta: null, autorizacion: null, planta: null, nota_id: null, fecha_pedido: null, fecha_venta: mas(hoy, -1), fecha_despacho: null, fecha_entrega: null, fecha_vencimiento: null, fecha_cobro: null,
    cliente: `Cliente de ejemplo ${n}`, nit: null, moneda: 'BOB', tc: 1, kg: 1000, total: 5000, saldo: 0, estado: 'emitida', acreditado: 0, pedido: null, ...x });
  const facturas = [factura(1, {}), factura(2, { total: 7000, acreditado: 500 }), factura(3, { total: 9999, estado: 'anulada' }), factura(4, { clase: 'exportacion', moneda: 'USD', total: 2000 }), factura(5, { clase: 'nacional', factura: '15', emision: null, total: 4000 })];
  const alarma = (n: number, tipo: string, nivel: string, area: string, titulo: string, x: object = {}) => ({ id: id(200 + n), tipo, ref_id: id(300 + n), nivel, area, titulo, detalle: 'Dato de ejemplo', quien: null, enlace: `/pedidos/${id(400 + n)}`, estado: 'abierta', desde: ahora, creada_en: ahora, tomada_por: null, tomada_en: null, tomada_nombre: null, pospuesta_hasta: null, resuelta_en: null, resuelta_como: null, escalada_en: null, nivel_origen: 'resumen', ...x });
  const alarmas = [
    alarma(1, 'pedido_en_riesgo', 'escalada', 'comercial', 'PED-2 en riesgo de incumplir'), alarma(2, 'pedido_en_riesgo', 'escalada', 'comercial', 'PED-3 en riesgo de incumplir'), alarma(3, 'lote_sin_liberar', 'escalada', 'produccion', 'LOTE-4 sin liberar', { enlace: '/lotes' }),
    alarma(4, 'cxc_anticipado_sin_pago', 'decidir', 'administracion', 'PED-1 despachado sin pago'), alarma(5, 'seguimiento_escalado', 'escalada', 'misiones', 'Camión 0000-AAA sin noticias', { enlace: `/misiones/${id(500)}` }), alarma(6, 'sin_contacto', 'urgente', 'misiones', 'Camión 0000-AAA sin contacto', { enlace: `/misiones/${id(500)}` }),
    alarma(7, 'integridad', 'resumen', 'administracion', 'Un registro no coincide'),
  ];
  const posicion = { tc: 11, hoy, dias: 7, soya: { kg: 30000, lotes: 2 }, flujo: [], hasta: mas(hoy, 7), totales: { BOB: 25000, USD: 0, total_bs: 25000 }, cuentas: [], cheques: [], cobrar: {}, pagar: {} };
  const prevision = { hoy, dias: 30, hasta: mas(hoy, 29), tc: null, paga: true, gg: true, escenarios: {}, inicial: { BOB: 25000, USD: 0 }, caja_chica: 0, sin_apertura: 1, minimos: {}, despues: [], fuera: [],
    flujo: [{ fecha: mas(hoy, 3), vence: mas(hoy, 3), sentido: 'entrada', moneda: 'BOB', monto: 5000, concepto: null, titular: null, clase: 'saldo', origen_tipo: 'x', origen_id: '1', probable: false }, { fecha: mas(hoy, 10), vence: mas(hoy, 10), sentido: 'salida', moneda: 'BOB', monto: 40000, concepto: null, titular: null, clase: 'compromiso', origen_tipo: 'x', origen_id: '2', probable: false }] };
  const plan = { hoy, productos: [{ id: P1, nombre: 'Producto A', producto_base_id: null, activo: true, se_planifica: true, capacidad_kg_dia: 20000, dias_liberacion: 0, stock_seguridad_kg: 0 }, { id: P1b, nombre: 'Producto A especial', producto_base_id: P1, activo: true, se_planifica: false, capacidad_kg_dia: null, dias_liberacion: 0, stock_seguridad_kg: 0 }, { id: P2, nombre: 'Producto B', producto_base_id: null, activo: true, se_planifica: false, capacidad_kg_dia: null, dias_liberacion: 0, stock_seguridad_kg: 0 }],
    lineas: [{ linea_id: H, linea: 'Harina integral', producto_id: P1, materia_prima_id: P2, horas_dia: 24, nominal_kg_dia: 20000, medida_kg_dia: null, rendimiento_plan_pct: 97, rendimiento_min_pct: null, rendimiento_max_pct: null, rechazo_pct: null, rechazo_a_linea_id: null }],
    existencias: [{ producto_id: P1, estado: 'liberado', fecha_produccion: mas(hoy, -1), kg: 28000 }], demanda: [{ producto_id: P1, fecha: mas(hoy, 1), hasta: null, origen: 'pedido', kg: 5000 }, { producto_id: P1, fecha: mas(hoy, 2), hasta: null, origen: 'pedido', kg: 9000 }, { producto_id: P1, fecha: mas(hoy, 9), hasta: null, origen: 'pedido', kg: 60000 }], paradas: [],
    plan: { id: id(90), version: 1, aprobado_en: ahora, aprobado_por: null, nota: null, congelado_hasta: mas(hoy, 2), dias: [0, 1, 2].map((d) => ({ fecha: mas(hoy, d), linea_id: H, producto_id: P1, kg: 3000, congelado: true })) }, materias: [{ producto_id: P2, estado: 'liberado', kg: 40000 }], arribos: [] };
  const soya = [{ numero: 1, producto: 'Soya de ejemplo', camiones: 2, kilos: 19000, precio_t: null, monto: null, moneda: null, pagado: 0 }, { numero: 2, producto: 'Soya de ejemplo', camiones: 1, kilos: 11000, precio_t: null, monto: null, moneda: null, pagado: 0 }];
  const cuentas = [{ id: id(80), clase: 'banco', nombre: 'Banco de ejemplo', ultimos4: null, moneda: 'BOB', activa: true, fondo_fijo: null, custodio_id: null, custodio: null, saldo: 25000, sin_conciliar: 0, saldo_inicial_estado: null, caja_cobros: false, ultimo_arqueo: null }];
  return { hoy, ahora, lineas, turnos, eventos, soya, cumplimiento, manoObra, silos, existencias, compromisos, confiabilidad, facturas, alarmas, posicion, prevision, plan, cuentas, ids: { H, L, P1, P1b, P2 } };
}
export { mas };

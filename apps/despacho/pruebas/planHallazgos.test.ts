// Pruebas de aceptación de la revisión del plan de producción (H1 a H14): cada una afirma el comportamiento
// correcto. Todas fallaban con el plan anterior. Fase 1: H1 a H9, H13 y H14. Fase 2: H10 a H12 (meta del turno estable).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { calcularPlan, capacidadProducto, diaPlanta, toneladasLibres, repartirSinFecha, sumarDias } from '../src/lib/planProduccion.ts';
import { metaTurno } from '../src/lib/turnosLinea.ts';
import { pideMasDeLoLibre, textoLibres, type LibresProducto } from '../src/lib/libres.ts';

const HOY = '2026-12-13';
const P = (o: Record<string, unknown> = {}) => ({ producto_id: 'h', nombre: 'H', capacidadKg: 50_000, diasLiberacion: 1, seguridadKg: 29_000, ...o }) as any;
const sinParadas = new Set<string>();

test('H1 · un pedido grande justo después de los 14 días se anticipa con la capacidad ociosa de los 14 días', () => {
  // 600 t el día 16 con 50 t/día: hacen falta 12 días de producción; los 14 días diarios tienen 700 t ociosas.
  const pl = calcularPlan(P(), { liberadoKg: 29_000, enProcesoKg: 0 }, [{ producto_id: 'h', kg: 600_000, fecha: sumarDias(HOY, 16) }], HOY, sinParadas);
  const enDias = pl.producirKg;
  const sem1 = pl.semanas[0]!.producirKg;
  assert.ok(enDias + sem1 >= 600_000 - 1, `producido antes del día 16 = ${enDias / 1000} t (días) + ${sem1 / 1000} t (semana 1, que no alcanza)`);
});

test('H2 · la vista semanal respeta los días hasta liberar', () => {
  // lib = 3; pedido el primer día del tramo semanal: hay que producirlo a más tardar el día 11 (tramo diario).
  const pl = calcularPlan(P({ diasLiberacion: 3 }), { liberadoKg: 29_000, enProcesoKg: 0 }, [{ producto_id: 'h', kg: 100_000, fecha: sumarDias(HOY, 14) }], HOY, sinParadas);
  assert.equal(pl.semanas[0]!.producirKg, 0, `la semana 1 sugiere ${pl.semanas[0]!.producirKg / 1000} t que se liberan tarde; los 14 días sugieren ${pl.producirKg / 1000} t`);
});

test('H3 · el plan avisa cuando una semana posterior no alcanza (tarde)', () => {
  // 900 t el día 14 con 50 t/día y la semana del día 14 parada: en los días 0 a 13 caben 700 t; con 29 t liberadas faltan 171 t.
  const par = new Set(Array.from({ length: 7 }, (_, i) => sumarDias(HOY, 14 + i)));
  const pl = calcularPlan(P(), { liberadoKg: 29_000, enProcesoKg: 0 }, [{ producto_id: 'h', kg: 900_000, fecha: sumarDias(HOY, 14) }], HOY, par);
  assert.ok(Math.abs(pl.tardeKg - 171_000) < 1, `tardeKg = ${pl.tardeKg}`);
  assert.equal(pl.tardeDesde, sumarDias(HOY, 14));
  // y si alcanza produciendo antes (600 t), no hay atraso: el plan adelanta la producción a los 14 días.
  const ok = calcularPlan(P(), { liberadoKg: 29_000, enProcesoKg: 0 }, [{ producto_id: 'h', kg: 600_000, fecha: sumarDias(HOY, 14) }], HOY, par);
  assert.equal(ok.tardeKg, 0);
});

test('H4 · sin capacidad (null) y una semana entera de paradas no produce NaN', () => {
  const par = new Set(Array.from({ length: 7 }, (_, i) => sumarDias(HOY, 14 + i)));
  const pl = calcularPlan(P({ capacidadKg: null }), { liberadoKg: 0, enProcesoKg: 0 }, [{ producto_id: 'h', kg: 100_000, fecha: sumarDias(HOY, 16) }], HOY, par);
  assert.ok(pl.semanas.every((s) => Number.isFinite(s.producirKg)), JSON.stringify(pl.semanas.map((s) => s.producirKg)));
});

test('H5 · libres a 30 días no promete lo que hace falta para pedidos posteriores al día 30', () => {
  const pl = calcularPlan(P(), { liberadoKg: 0, enProcesoKg: 0 }, [{ producto_id: 'h', kg: 2_500_000, fecha: sumarDias(HOY, 38) }], HOY, sinParadas);
  const l = toneladasLibres(pl, 30);
  assert.equal(l.libresKg, 0, `libres = ${l.libresKg! / 1000} t, pero a capacidad el día 38 faltan ${-pl.aCapacidad![38]!.stockKg / 1000} t`);
});

test('H6 · con un atraso dentro del plazo, avisa y lo libre solo se entrega después de ponerse al día', () => {
  const pl = calcularPlan(P(), { liberadoKg: 0, enProcesoKg: 0 }, [{ producto_id: 'h', kg: 400_000, fecha: sumarDias(HOY, 2) }], HOY, sinParadas);
  const l = toneladasLibres(pl, 30);
  assert.equal(l.conAtraso, true);
  const ultimoNegativo = l.serie.map((d, i) => (d.stockKg < 0 ? i : -1)).filter((i) => i >= 0).pop()!;
  assert.ok(l.libresKg! > 0 && l.libresKg! <= l.serie[29]!.stockKg - l.seguridadKg, `libres = ${l.libresKg! / 1000} t`);
  const desde = l.entregaDesde(l.libresKg!)!;
  assert.ok(desde > l.serie[ultimoNegativo]!.fecha, `entrega ${desde} después del atraso (${l.serie[ultimoNegativo]!.fecha})`);
});

test('H7 · libres a 30 días no cuenta lo en proceso que se libera después del día 30', () => {
  const pl = calcularPlan(P({ diasLiberacion: 30 }), { liberadoKg: 0, enProcesoKg: 200_000 }, [], HOY, sinParadas);
  const l = toneladasLibres(pl, 30);
  assert.equal(l.libresKg, 0, `libres = ${l.libresKg! / 1000} t; stock a capacidad el día 29 = ${l.serie[29]!.stockKg}`);
});

test('H8 · con diasLiberacion > 14 el en proceso se libera el mismo día en el plan y en la serie a capacidad', () => {
  const pl = calcularPlan(P({ diasLiberacion: 20 }), { liberadoKg: 0, enProcesoKg: 100_000 }, [], HOY, sinParadas);
  assert.equal(pl.horizonte[19]!.stockKg < 100_000, pl.aCapacidad![19]!.stockKg < 100_000, 'día 19: ninguno lo cuenta todavía');
  assert.ok(pl.horizonte[19]!.stockKg < 100_000 && pl.aCapacidad![19]!.stockKg < 100_000);
  assert.ok(pl.horizonte[20]!.stockKg >= 100_000 && pl.aCapacidad![20]!.stockKg >= 100_000, 'día 20: los dos lo liberan');
});

test('H9 · envío sin fecha con entrega_hasta vencida cuenta como atrasado', () => {
  const pl = calcularPlan(P(), { liberadoKg: 0, enProcesoKg: 0 }, [{ producto_id: 'h', kg: 100_000, fecha: null, hasta: '2026-12-01' }], HOY, sinParadas);
  assert.equal(pl.atrasadoKg, 100_000, `atrasado = ${pl.atrasadoKg}, sinFecha = ${pl.sinFechaKg} (la tarjeta dice «sin fecha», no «atrasadas»)`);
});

test('H13 · capacidad 0 no significa «sin límite»', () => {
  const pl = calcularPlan(P({ capacidadKg: 0 }), { liberadoKg: 0, enProcesoKg: 0 }, [{ producto_id: 'h', kg: 500_000, fecha: sumarDias(HOY, 2) }], HOY, sinParadas);
  assert.equal(pl.producirKg, 0, `sugiere ${pl.producirKg / 1000} t`);
});

test('H14 · repartirSinFecha: el lunes de hoy cuenta si hoy es lunes', () => {
  assert.equal(repartirSinFecha(10_000, '2026-12-14', null)[0]!.fecha, '2026-12-14');
});

test('capacidad: la menor entre catálogo y líneas, la medida antes que la nominal', () => {
  const l = (nominal: number | null, medida: number | null) => ({ linea_id: 'x', linea: 'L', producto_id: 'p', horas_dia: 24, nominal_kg_dia: nominal, medida_kg_dia: medida });
  assert.deepEqual(capacidadProducto(50_000, [l(33_600, null)]), { kg: 33_600, fuente: 'líneas (nominal)' });
  assert.deepEqual(capacidadProducto(30_000, [l(48_000, null)]), { kg: 30_000, fuente: 'catálogo' });
  assert.deepEqual(capacidadProducto(50_000, [l(33_600, 31_000)]), { kg: 31_000, fuente: 'líneas medidas' });
  assert.deepEqual(capacidadProducto(null, [l(33_600, null), l(10_000, null)]), { kg: 43_600, fuente: 'líneas (nominal)' });
  assert.deepEqual(capacidadProducto(20_000, []), { kg: 20_000, fuente: 'catálogo' });
  assert.deepEqual(capacidadProducto(null, []), { kg: null, fuente: 'sin capacidad cargada' });
  assert.deepEqual(capacidadProducto(0, [l(33_600, null)]), { kg: 0, fuente: 'catálogo' });
});

test('cotizador: avisa si la fecha de despacho llega antes de poder entregar', () => {
  const serie = Array.from({ length: 40 }, (_, i) => ({ fecha: sumarDias(HOY, i), stockKg: i < 10 ? 0 : 200_000 }));
  const l: LibresProducto = { libresKg: 170_000, faltaDesde: null, conAtraso: false, seguridadKg: 30_000, serie, producto_id: 'h', nombre: 'H', sinMedir: false };
  assert.equal(pideMasDeLoLibre(l, 100_000), false);
  assert.equal(pideMasDeLoLibre(l, 100_000, sumarDias(HOY, 5)), true);
  assert.equal(pideMasDeLoLibre(l, 100_000, sumarDias(HOY, 12)), false);
  assert.equal(pideMasDeLoLibre(l, 180_000, sumarDias(HOY, 30)), true);
  assert.match(textoLibres(l, 100_000, sumarDias(HOY, 5)), /no está listo para el despacho del 18\/12/);
  assert.match(textoLibres({ ...l, libresKg: 0, conAtraso: true }, 0), /salen tarde/);
});

test('Prueba de especialistas: si lo libre está topado por la materia prima, pedir más no da fecha de entrega', () => {
  const serie = Array.from({ length: 40 }, (_, i) => ({ fecha: sumarDias(HOY, i), stockKg: 200_000 }));
  const l: LibresProducto = { libresKg: 50_000, faltaDesde: null, conAtraso: false, seguridadKg: 0, serie, producto_id: 'h', nombre: 'H', sinMedir: false, limitaMateriaPrima: true };
  assert.match(textoLibres(l, 80_000), /falta materia prima para esa cantidad/);
  assert.match(textoLibres(l, 80_000, sumarDias(HOY, 20)), /no está listo para el despacho/);
  assert.doesNotMatch(textoLibres(l, 40_000), /falta materia prima/);
  assert.equal(pideMasDeLoLibre(l, 80_000), true);
});


test('H10 · la meta del turno no cambia porque el turno anterior ya registró producción', () => {
  const dem = [{ producto_id: 'h', kg: 100_000, fecha: sumarDias(HOY, 3) }];
  const turnos = [{ hora_inicio: '03:00', hora_fin: '15:00' }, { hora_inicio: '15:00', hora_fin: '03:00' }];
  const antes = calcularPlan(P(), { liberadoKg: 0, enProcesoKg: 0 }, dem, HOY, sinParadas);
  // El turno 1 registró 25 t (lote de hoy, en análisis): el plan de hoy baja, la meta del día no.
  const despues = calcularPlan(P(), { liberadoKg: 0, enProcesoKg: 25_000, enProceso: [{ kg: 25_000, liberaEn: sumarDias(HOY, 1) }], producidoHoyKg: 25_000 },
    dem, HOY, sinParadas);
  assert.equal(despues.dias[0]!.metaKg, antes.dias[0]!.metaKg);
  assert.equal(metaTurno(despues.dias[0]!.metaKg, turnos[1], turnos).kg, metaTurno(antes.dias[0]!.metaKg, turnos[1], turnos).kg);
  assert.equal(despues.dias[0]!.producirKg, antes.dias[0]!.producirKg - 25_000);
});

test('H11 · con capacidad limitada, lo ya producido hoy no suma capacidad extra al día', () => {
  const dem = [{ producto_id: 'h', kg: 600_000, fecha: sumarDias(HOY, 7) }];
  const antes = calcularPlan(P(), { liberadoKg: 0, enProcesoKg: 0 }, dem, HOY, sinParadas);
  const despues = calcularPlan(P(), { liberadoKg: 0, enProcesoKg: 25_000, enProceso: [{ kg: 25_000, liberaEn: sumarDias(HOY, 1) }], producidoHoyKg: 25_000 },
    dem, HOY, sinParadas);
  assert.equal(despues.dias[7]!.stockKg, antes.dias[7]!.stockKg);
  assert.equal(despues.dias[0]!.producirKg, 25_000);
});

test('H12 · el día de planta empieza a las 03:00: el turno que pasa la medianoche conserva su día', () => {
  assert.equal(diaPlanta('2026-12-14T05:00:00Z'), '2026-12-13'); // 01:00 en La Paz
  assert.equal(diaPlanta('2026-12-14T06:59:00Z'), '2026-12-13'); // 02:59
  assert.equal(diaPlanta('2026-12-14T07:00:00Z'), '2026-12-14'); // 03:00
});

test('plan aprobado congelado: el cálculo respeta lo fijo y no lo mueve', () => {
  const dem = [{ producto_id: 'h', kg: 200_000, fecha: sumarDias(HOY, 6) }];
  const fijo = { [HOY]: 10_000, [sumarDias(HOY, 1)]: 0, [sumarDias(HOY, 2)]: 0, [sumarDias(HOY, 3)]: 0 };
  const pl = calcularPlan(P({ fijo }), { liberadoKg: 0, enProcesoKg: 0 }, dem, HOY, sinParadas);
  assert.equal(pl.dias[0]!.producirKg, 10_000);
  assert.ok(pl.dias.slice(1, 4).every((d) => d.producirKg === 0 && d.congelado));
  // Lo que falta (200 + 29 − 10 = 219 t) se produce en los días libres 4 y 5, que no alcanzan (100 t): queda tarde.
  assert.equal(pl.dias[4]!.producirKg + pl.dias[5]!.producirKg, 100_000);
  assert.ok(pl.tardeKg > 0);
});

test('paradas de una línea o por horas bajan la capacidad de ese día', () => {
  const dem = [{ producto_id: 'h', kg: 100_000, fecha: sumarDias(HOY, 3) }];
  const pl = calcularPlan(P({ capacidadPorFecha: { [sumarDias(HOY, 2)]: 20_000 } }), { liberadoKg: 0, enProcesoKg: 0 }, dem, HOY, sinParadas);
  assert.ok(pl.dias[2]!.producirKg <= 20_000);
  assert.equal(pl.tardeKg, 0);
});

test('Prueba de especialistas · lo congelado no pasa la capacidad del día: una parada nueva queda como conflicto', () => {
  const dia2 = sumarDias(HOY, 2);
  const pl = calcularPlan(P({ capacidadKg: 30_000, seguridadKg: 0, fijo: { [dia2]: 30_000 } }), { liberadoKg: 0, enProcesoKg: 0 },
    [{ producto_id: 'h', kg: 60_000, fecha: sumarDias(HOY, 4) }], HOY, new Set([dia2]));
  assert.equal(pl.horizonte[2]!.producirKg, 0, 'nada en el día parado');
  assert.deepEqual(pl.conflictosAprobado, [{ fecha: dia2, aprobadoKg: 30_000, posibleKg: 0 }]);
  assert.equal(pl.aCapacidad![3]!.stockKg, 60_000, 'a capacidad cuenta los días 0 y 1, no lo congelado del día parado');
});

test('Prueba de especialistas · lo que vence después del horizonte se cuenta el último día (plan y libres)', () => {
  const pl = calcularPlan(P({ capacidadKg: 10_000, seguridadKg: 0 }), { liberadoKg: 300_000, enProcesoKg: 0 },
    [{ producto_id: 'h', kg: 800_000, fecha: sumarDias(HOY, 75) }], HOY, sinParadas);
  assert.equal(pl.fueraHorizonteKg, 800_000);
  const l = toneladasLibres(pl, 30);
  assert.ok(l.libresKg! < 300_000, `libres ${l.libresKg! / 1000} t: el pedido del día 75 descuenta`);
  assert.ok(pl.horizonte.some((d) => d.producirKg > 0), 'el plan ya produce para ese pedido');
});

test('Prueba de especialistas · un pedido sin plazo también descuenta lo libre', () => {
  const pl = calcularPlan(P({ capacidadKg: 1_000, seguridadKg: 0 }), { liberadoKg: 500_000, enProcesoKg: 0 },
    [{ producto_id: 'h', kg: 300_000, fecha: null, hasta: null }], HOY, sinParadas);
  const l = toneladasLibres(pl, 30);
  const sin = calcularPlan(P({ capacidadKg: 1_000, seguridadKg: 0 }), { liberadoKg: 500_000, enProcesoKg: 0 }, [], HOY, sinParadas);
  assert.ok(toneladasLibres(sin, 30).libresKg! - l.libresKg! > 200_000, `sin pedido ${toneladasLibres(sin, 30).libresKg! / 1000} t, con pedido ${l.libresKg! / 1000} t`);
});

test('Prueba de especialistas · el texto de libres redondea hacia abajo', () => {
  const serie = Array.from({ length: 40 }, (_, i) => ({ fecha: sumarDias(HOY, i), stockKg: 600 }));
  const l: LibresProducto = { libresKg: 600, faltaDesde: null, conAtraso: false, seguridadKg: 0, serie, producto_id: 'h', nombre: 'H', sinMedir: false };
  assert.match(textoLibres(l, 0), /Libres a 30 días: 0 t/);
});

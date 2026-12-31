import { casosPorContar, casoVinculado } from '../src/lib/conteoSilos.ts';
import test from 'node:test';
import assert from 'node:assert/strict';
import type { LoteExistencia } from '../src/lib/almacenes.ts';
import { disponibilidad, leerKilos, leerParciales, porProducto, renglones, type Panorama } from '../src/lib/almacenesV22.ts';
import { enlaceSilo, filasActa, leerCriterio, opuestas, porProductoContado, razonReconteo, resuelta, textoCasoSilo, type CasoSilo, type FilaJornada, type Jornada } from '../src/lib/inventarioV22.ts';
import { SIN_FILTROS, armarKardex, consultaK, documentoK, filasK, leerPeticionK, periodoDe, rangoK, type DatosKardex, type LineaKardexV22 } from '../src/lib/kardexV22.ts';
import { descargaConSaldos } from '../src/lib/conteoCiego.ts';

const U = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
const lote = (x: Partial<LoteExistencia>): LoteExistencia => ({ lote_id: U(1), codigo: 'L-1', producto_id: U(9), producto: 'Harina', base_id: U(9), base: 'Harina', calibre: null, tipo_material: 'terminado', clase: 'terminado', presentacion: 'saco_50', kg_unidad: 50,
estado: 'liberado', vence: null, fecha_produccion: null,
  silo: null, silo_id: null, nave: 'Nave 1', kg: 970, unidades: 20, lugares: [], parciales_sin_lugar: [{ id: 'p', kg: 20 }], entrega_kg: 0, entrega_unidades: 0, directa_kg: 0, directa_unidades: 0, origen_por_confirmar: false,
  patio_kg: 0, retenido_kg: 0, reservado_kg: 0, disponible_kg: 970, impedimento: null, comprobado: null, ...x } as LoteExistencia);
const pan = (lotes: LoteExistencia[], x: Partial<Panorama> = {}): Panorama => ({ corte: '2026-12-31T12:00:00Z', lotes, ocultos: 0, con_sectores: false, conteo: null, metodos: [], entregas: [], apartados: [], patio: [], ...x });

test('Existencias: cada kilo envasado cae en una sola situación', () => {
  const { dentro } = renglones(pan([lote({ reservado_kg: 100 })])), d = disponibilidad(dentro)!;
  assert.equal(d.libre + d.apartado + d.parciales + d.revision, 970);
  assert.equal(d.apartado, 100);
  assert.equal(porProducto(dentro, { q: '', categoria: '', lugar: '' })[0]!.envasado, 970);
  assert.equal(porProducto(dentro, { q: 'l-1', categoria: '', lugar: '' }).length, 1);
  assert.equal(porProducto(dentro, { q: 'nada', categoria: '', lugar: '' }).length, 0);
});
test('Existencias: lo que está en patio queda fuera del saldo', () => {
  const { dentro, afuera } = renglones(pan([lote({})], { patio: [{ lote_id: U(1), kg: 500 }] }));
  assert.equal(dentro.reduce((t, x) => t + x.kg, 0), 970);
  assert.deepEqual(afuera.map((x) => [x.texto, x.kg]), [['Camión en patio', 500]]);
});
test('Los kilos se leen a la boliviana y lo que no se entiende no se adivina', () => {
  assert.equal(leerKilos('1.250,5'), 1250.5); assert.equal(leerKilos('12,5'), 12.5); assert.equal(leerKilos(''), null); assert.equal(leerKilos('doce'), null); assert.equal(leerKilos('-5'), null);
  assert.deepEqual(leerParciales('20; 18,5'), [20, 18.5]); assert.equal(leerParciales('20; x'), null); assert.deepEqual(leerParciales(''), []);
});

const fila = (x: Partial<FilaJornada>): FilaJornada => ({ id: U(1), producto_id: U(9), producto: 'Harina', lote_id: U(1), codigo: 'L-1', presentacion: 'saco_50', lugar: 'A', sector_id: U(5), silo_id: null, hallazgo: null, contado: true, estado: 'Conforme', resultado: 'abierta', comparable_kg: 100, kg: 100, diferencia_kg: 0, ...x } as unknown as FilaJornada);
test('Inventario: una diferencia opuesta del mismo lote es un traslado por verificar; entre lotes distintos no se compensa', () => {
  const a = fila({ id: U(1), diferencia_kg: -5, estado: 'Revisar origen' }), b = fila({ id: U(2), sector_id: U(6), lugar: 'B', diferencia_kg: 5, estado: 'Revisar origen' });
  assert.equal(opuestas([a, b])?.traslado?.de.id, a.id);
  const c = opuestas([a, { ...b, lote_id: U(3), codigo: 'L-3' }]);
  assert.ok(c); assert.ok(!c.traslado);
  assert.equal(opuestas([a, fila({ id: U(2) })]), null);
});
test('Inventario: HIS-102, A 920 a 915 y B 50 a 55: con parciales mandan los kilos', () => {
  const a = fila({ id: U(1), comparable_kg: 920, kg: 915, diferencia_kg: -5, diferencia_u: 0, libros_parciales: [20], estado: 'Revisar origen' }), b = fila({ id: U(2), sector_id: U(6), lugar: 'B', comparable_kg: 50, kg: 55, diferencia_kg: 5, diferencia_u: 1, estado: 'Revisar origen' });
  assert.deepEqual([opuestas([b, a])?.traslado?.de.id, opuestas([b, a])?.traslado?.a.id], [a.id, b.id]);
  const g = porProductoContado([a, b], 'todo')[0]!;
  assert.deepEqual([g.libros, g.fisico, g.diferencia, g.pendientes], [970, 970, 0, 2]);
  assert.equal(opuestas([{ ...a, libros_parciales: [] }, b])?.traslado, null);
  assert.equal(opuestas([a, { ...b, diferencia_kg: 4 }])?.traslado, null);
});
test('Inventario: el reconteo dice qué criterio se aplicó y no inventa uno', () => {
  assert.match(razonReconteo(fila({ metodo: 'balanza' })), /no hay criterio de reconteo autorizado/);
  assert.match(razonReconteo(fila({ metodo: 'volumetrico', criterio: { pct: 1, kg: null, referencia: 'Acta 1' } })), /siempre se recuenta/);
  assert.match(razonReconteo(fila({ metodo: 'balanza', criterio: { pct: 0.5, kg: 25, referencia: 'Acta 1' } })), /0,5 % o 25 kg · Acta 1/);
  assert.deepEqual([leerCriterio(''), leerCriterio('0,5'), leerCriterio('x')], [null, 0.5, undefined]);
});
test('Inventario: un silo con varios lotes se resuelve en Silos y su resolución queda en el acta', () => {
  const c: CasoSilo = { estado: 'por_aprobar', semana: '2026-12-28', medido_en: '2026-12-31T12:00:00Z', conto: 'Jefe', aprobo: null, aprobado_en: null, motivo: null, contado_kg: 9500, diferencia_kg: -500 };
  const f = fila({ silo_id: U(7), lote_id: null, sector_id: null, varios_lotes: true, diferencia_kg: -500, estado: 'Resolver en Silos' });
  assert.equal(enlaceSilo(f), `/produccion/silos?caso=${f.id}#silo-${U(7)}`); assert.equal(enlaceSilo({ ...f, caso_silo: c }), `/produccion/silos?caso=${f.id}#ajuste-${U(7)}`);
  assert.equal(resuelta(f), false); assert.match(textoCasoSilo(c), /por aprobar/);
  assert.match(textoCasoSilo({ ...c, estado: 'reemplazado' }), /no corresponde a esta diferencia/); assert.match(textoCasoSilo({ ...c, estado: 'otra_operacion' }), /otra operación/);
  const k = (estado: string | null, conteo_id: string | null, silo_id = U(7)) => ({ fila_id: U(1), silo_id, jornada: 'JIF-0001', corte: c.medido_en, estado, conteo_id });
  assert.equal(casosPorContar([k(null, null), k('ok', U(3)), k('aprobado', U(3)), k('reemplazado', null), k('recontar', U(3)), k(null, null, U(8))], U(7)).length, 3);
  assert.equal(casoVinculado([k('reemplazado', null)], U(3)), null); assert.equal(casoVinculado([k('por_aprobar', U(3))], U(3))?.jornada, 'JIF-0001');
  const r = { ...f, estado: 'Resuelto en Silos', caso_silo: { ...c, estado: 'aprobado' as const, aprobo: 'Producción', aprobado_en: '2026-12-31T13:00:00Z', motivo: 'Planilla 12' } };
  assert.equal(resuelta(r), true); assert.equal(opuestas([r, fila({ id: U(2), diferencia_kg: 5 })]), null);
  assert.match(String(filasActa({ filas: [r] } as unknown as Jornada)[0]![10]), /Planilla 12/);
});
test('Inventario: el consolidado suma sin esconder lo pendiente', () => {
  const g = porProductoContado([fila({ diferencia_kg: -5, kg: 95, estado: 'Investigar' }), fila({ id: U(2), presentacion: 'granel' })], 'todo');
  assert.equal(g.length, 1); assert.equal(g[0]!.diferencia, -5); assert.equal(g[0]!.pendientes, 1);
  assert.equal(porProductoContado([fila({ presentacion: 'granel' })], 'envasado').length, 0);
  assert.equal(resuelta(fila({ estado: 'Investigar' })), false);
});

const li = (n: number, x: Partial<LineaKardexV22>): LineaKardexV22 => ({ id: U(n), en: `2026-12-30T1${n}:00:00Z`, registrado: `2026-12-30T1${n}:00:00Z`, tipo: 'carga', motivo_tipo: null, motivo: null, lote_id: U(1), codigo: 'H-1', presentacion: 'granel', sector_id: null, silo_id: U(7), kg: 0, unidades: null, operacion_id: null, operacion: null, metodo: null, op_documento: null,
  por: 'Persona', aprobo: null, asignacion_id: null, nota_id: null, evento_id: null, turno_id: null, estimada: null, envasado_id: null, camion: null, nota: null, silo_env: null, ...x });
const saco = { lote_id: U(2), codigo: 'H-2', presentacion: 'saco_50', silo_id: null, sector_id: U(5) };
const datos: DatosKardex = { producto_id: U(9), producto: 'Harina', desde: '2026-12-30', hasta: '2026-12-31', ocultos: 0, entrega_kg: 0, sectores: { [U(5)]: 'Nave 1 · A' }, silos: { [U(7)]: 'S-1' }, diferencias: [], libros_kg: 9540, movimientos_kg: 9540, acta: null,
  apertura: [{ lote_id: U(1), codigo: 'H-1', presentacion: 'granel', sector_id: null, silo_id: U(7), kg: 6000, unidades: null }, { ...saco, kg: 2240, unidades: 45 }],
  lineas: [li(1, { tipo: 'produccion', kg: 1800 }), li(2, { tipo: 'consumo', kg: -1000, envasado_id: U(8) }), li(3, { ...saco, en: '2026-12-30T12:00:00Z', tipo: 'produccion', kg: 1000, envasado_id: U(8) }), li(4, { ...saco, kg: -500, nota_id: U(6), nota: 'VL-1' })] };

test('Kardex: el envasado va en una línea, con sus dos lados y sin cambio neto', () => {
  const k = armarKardex(datos, SIN_FILTROS);
  assert.deepEqual([k.inicial, k.ingresos, k.egresos, k.final], [8240, 1800, 500, 9540]);
  assert.equal(k.entradas.length, 3);
  assert.deepEqual([k.entradas[1]!.q, k.entradas[1]!.lineas.length, k.entradas[1]!.lotes], [0, 2, 'H-1 → H-2']);
});
test('Kardex: a granel más envasado da el consolidado, y filtrar cambia también el saldo inicial', () => {
  const g = armarKardex(datos, { ...SIN_FILTROS, modo: 1 }), e = armarKardex(datos, { ...SIN_FILTROS, modo: 2 });
  assert.equal(g.final + e.final, 9540); assert.deepEqual([e.inicial, e.ingresos, e.egresos, e.final], [2240, 1000, 500, 2740]);
  assert.equal(armarKardex(datos, { ...SIN_FILTROS, lugar: `sector:${U(5)}` }).final, 2740);
  assert.equal(armarKardex(datos, { ...SIN_FILTROS, lote: 'NO-HAY' }).hay, false);
});
test('Kardex: resaltar no quita movimientos ni cambia el saldo', () => {
  const k = armarKardex(datos, { ...SIN_FILTROS, documento: 'vl-1' });
  assert.equal(k.coincidencias, 1); assert.equal(k.entradas.length, 3); assert.equal(k.final, 9540);
});
test('Kardex: una diferencia con Existencias y un saldo negativo se muestran, no se corrigen', () => {
  assert.equal(armarKardex({ ...datos, diferencias: [{ lote_id: U(1), codigo: 'H-1', presentacion: 'granel', kg: 3 }] }, SIN_FILTROS).diferencia, -3);
  assert.equal(armarKardex({ ...datos, apertura: [] }, { ...SIN_FILTROS, modo: 2 }).negativa, null);
  assert.equal(armarKardex({ ...datos, apertura: [], lineas: datos.lineas.slice(3) }, SIN_FILTROS).negativa?.ref, 'VL-1');
});
test('Kardex: Excel y PDF llevan la apertura, cada línea y los totales de la pantalla', () => {
  const f = filasK(armarKardex(datos, SIN_FILTROS));
  assert.equal(f.length, 5); assert.equal(f[0]![6], 8240); assert.deepEqual(f.at(-1)!.slice(4, 7), [1800, 500, 9540]);
});
test('Kardex: dos registros sin documento común no se juntan aunque coincidan en hora y tipo', () => {
  assert.notEqual(documentoK(li(1, {})).clave, documentoK(li(2, { en: li(1, {}).en })).clave);
});
test('Kardex: la dirección conserva los filtros y no acepta fechas imposibles', () => {
  const hoy = '2026-12-31', q = leerPeticionK({ producto: U(9), desde: '2026-12-01', hasta: '2026-12-20', modo: '2', lote: 'H-2', lugar: `sector:${U(5)}`, de: 'carga' }, hoy);
  assert.deepEqual(leerPeticionK(Object.fromEntries(new URLSearchParams(consultaK(q))), hoy), q);
  assert.equal(leerPeticionK({ hasta: '2027-05-01' }, hoy).hasta, hoy); assert.equal(leerPeticionK({ desde: 'ayer' }, hoy).desde, '2026-12-30'); assert.equal(leerPeticionK({ producto: "x' or 1=1" }, hoy).producto, '');
  assert.deepEqual(rangoK('Esta semana', hoy), ['2026-12-28', hoy]); assert.equal(periodoDe('2026-12-30', hoy, hoy), 'Últimos 2 días'); assert.equal(periodoDe('2026-12-02', hoy, hoy), 'Personalizado');
});
test('Conteo ciego: la descarga del Kardex nuevo también se cierra durante un conteo', () => assert.ok(descargaConSaldos('/lotes/movimientos/producto')));

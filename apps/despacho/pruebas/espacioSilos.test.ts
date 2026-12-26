import { test } from 'node:test';
import assert from 'node:assert/strict';
import { avisoEspacio, libreNeto, programaHarina } from '../src/lib/espacioSilos.ts';
import { conCapacidadComprobada, estadoSilo, resumenSilos, ultimaMedicion, type SiloExistencia } from '../src/lib/existenciasSilos.ts';
import type { Ensayo } from '../src/lib/capacidadSilos.ts';
import type { PlanProducto } from '../src/lib/planProduccion.ts';

const AHORA = '2027-03-10T12:00:00-04:00';
const silo = (codigo: string, kg: number, mas: Partial<SiloExistencia> = {}): SiloExistencia => ({
  id: codigo, codigo, nombre: null, producto: null, capacidad_kg: 20000, capacidad_tipo: 'provisional', saldo_kg: kg, movimientos: 1, control: null, conteo_por_aprobar: null, turno_pendiente: null,
  balance: { desde: null, inicial_kg: 0, produccion_kg: kg, recibidas_kg: 0, envasados_kg: 0, realizadas_kg: 0, ajustes_kg: 0, suma_kg: kg }, lotes: [], ultimo_ingreso: null, ultimo_envasado: null, detalle: [], ...mas });
const ensayo = (silo_id: string, m3: number, mas: Partial<Ensayo> = {}) => ({ id: `${silo_id}${m3}`, silo_id, volumen_util_m3: m3, densidad_kg_m3: 500, anulado_en: null, ...mas }) as Ensayo;
const plan = (dias: [string, number, boolean?][], producidoHoyKg = 0) => ({ producto: { producto_id: 'h' }, producidoHoyKg, dias: dias.map(([fecha, producirKg, parada = false]) => ({ fecha, producirKg, parada })) }) as unknown as PlanProducto;
const productos = [{ id: 'h', base: 'h' }, { id: 'h50', base: 'h' }, { id: 'otro', base: 'otro' }];

test('la libre neta descuenta el exceso: no se programa con la suma de los espacios', () => {
  const r = resumenSilos([silo('A', 1000), silo('B', 0), silo('C', 20000), silo('D', 43000)], AHORA);
  assert.deepEqual([r.libre_estimada_kg, r.por_ubicar_kg, r.libre_neta_kg, r.no_cabe_kg], [39000, 23000, 16000, 0]);
  assert.deepEqual([resumenSilos([silo('A', 20000), silo('B', 22000)], AHORA).libre_neta_kg, resumenSilos([silo('A', 20000), silo('B', 22000)], AHORA).no_cabe_kg], [-2000, 2000], 'con todo lleno, lo que sobra no cabe en ninguno');
  assert.equal(libreNeto({ libre_kg: 39000, exceso_kg: 23000 }), 16000);
});
test('la capacidad comprobada pide tres ensayos; con menos sigue la nominal y se dice provisional', () => {
  const [a, b] = conCapacidadComprobada([silo('A', 18000), silo('B', 18000)], [ensayo('A', 30), ensayo('A', 36), ensayo('A', 34), ensayo('B', 34), ensayo('B', 34)]);
  assert.deepEqual([a!.capacidad_tipo, a!.capacidad_kg, a!.capacidad_nominal_kg, a!.ensayos], ['comprobada', 17000, 20000, 3]);
  assert.deepEqual([b!.capacidad_tipo, b!.capacidad_kg, b!.ensayos], ['provisional', 20000, 2]);
  assert.equal(estadoSilo(a!, [a!, b!], AHORA).exceso_kg, 1000, 'el exceso usa la comprobada');
  assert.deepEqual(resumenSilos([a!, b!], AHORA).sin_medir_capacidad, ['B']);
});
test('declarar vacío no es medir', () => {
  const c = { en: AHORA, tipo: 'cierre' as const, comprobado: false, fisico_kg: 0, libros_kg: 0, posteriores: 0, tolerancia_pct: 5 };
  assert.deepEqual([ultimaMedicion(silo('A', 0, { control: c })), ultimaMedicion(silo('A', 0, { control: { ...c, comprobado: true } })), ultimaMedicion(silo('A', 0))], [null, AHORA, null]);
});
test('el programa usa el plan aprobado, descuenta lo ya producido hoy y suma solo la harina de los silos', () => {
  const aprobado = { dias: [{ fecha: '2027-03-10', linea_id: 'l', producto_id: 'h50', kg: 30000, congelado: true }, { fecha: '2027-03-10', linea_id: 'm', producto_id: 'otro', kg: 9000, congelado: true }, { fecha: '2027-03-12', linea_id: 'l', producto_id: 'h', kg: 5000, congelado: true }] } as never;
  assert.deepEqual(programaHarina({ hoy: '2027-03-10', planes: [plan([['2027-03-10', 1], ['2027-03-11', 7000], ['2027-03-12', 0, true]], 10000)], productos, aprobado }, ['h']),
    [{ fecha: '2027-03-10', kg: 20000 }, { fecha: '2027-03-11', kg: 7000 }, { fecha: '2027-03-12', kg: 0 }]);
  assert.deepEqual(programaHarina({ hoy: '2027-03-10', planes: [plan([['2027-03-10', 1]])], productos, aprobado: null }, ['otro']), []);
});
test('avisa el primer día en que no cabe y cuánto hay que envasar', () => {
  const e = { conteo_abierto: null, silos: 4, libre_kg: 21700, exceso_kg: 950 };
  const p = [{ fecha: '2027-03-10', kg: 12000 }, { fecha: '2027-03-11', kg: 12000 }, { fecha: '2027-03-12', kg: 0 }];
  assert.deepEqual(avisoEspacio(e, p), { neto_kg: 20750, excede: { fecha: '2027-03-11', programado_kg: 24000, envasar_kg: 3250 }, programado_kg: 24000, hasta: '2027-03-11' });
  assert.equal(avisoEspacio(e, [{ fecha: '2027-03-10', kg: 20750 }]).excede, null, 'justo lo que cabe no avisa');
  assert.equal(avisoEspacio({ ...e, libre_kg: 0 }, [{ fecha: '2027-03-10', kg: 1000 }]).excede?.envasar_kg, 1950, 'sin espacio también suma lo que ya sobra');
});

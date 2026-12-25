import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { atrasoHoras, calidadSilo, diferenciaBalance, estadoSilo, grupoCalidad, resumenSilos, sellos, unidadesTeoricas, type SiloExistencia } from '../src/lib/existenciasSilos.ts';
import { permisosDe } from '../src/lib/perfiles.ts';
import { pantallasPara } from '../src/lib/menu.ts';
import { puedeAbrir } from '../src/lib/accesoPantallas.ts';

const AHORA = '2027-03-10T12:00:00-04:00';
const lote = (saldo_kg: number, estado = 'liberado', sin_control_kg = 0) => ({ id: `l${saldo_kg}${estado}`, codigo: `L-${saldo_kg}`, fecha: '2027-03-09', estado, saldo_kg, sin_control_kg });
/** Silo de ejemplo de 20.000 kg con un solo ingreso igual a su saldo. */
function silo(codigo: string, saldo: number | null, mas: Partial<SiloExistencia> = {}): SiloExistencia {
  const kg = saldo ?? 0;
  return {
    id: codigo, codigo, nombre: 'Silo de ejemplo', producto: 'Harina de ejemplo', capacidad_kg: 20000, capacidad_tipo: 'provisional', saldo_kg: saldo, movimientos: 3, control: null, conteo_por_aprobar: null, turno_pendiente: null,
    balance: { desde: null, inicial_kg: 0, produccion_kg: kg, recibidas_kg: 0, envasados_kg: 0, realizadas_kg: 0, ajustes_kg: 0, suma_kg: kg },
    lotes: kg > 0 ? [lote(kg)] : [], ultimo_ingreso: null, ultimo_envasado: null, detalle: [], ...mas,
  };
}
const conteo = (fisico_kg: number, libros_kg: number, mas = {}) => ({ en: '2027-03-09T15:00:00-04:00', tipo: 'conteo' as const, comprobado: true, fisico_kg, libros_kg, posteriores: 0, tolerancia_pct: 5, ...mas });
const vaciado = { en: '2027-03-09T15:00:00-04:00', tipo: 'cierre' as const, comprobado: true, fisico_kg: 0, libros_kg: 0, posteriores: 0, tolerancia_pct: 5 };
const est = (s: SiloExistencia, otros: SiloExistencia[] = []) => estadoSilo(s, [s, ...otros], AHORA);

test('sin lotes con saldo no es «vacío»: solo lo es con un control físico y sin movimientos después', () => {
  assert.equal(est(silo('A', 0)).existencia, 'sin_saldo');
  assert.equal(est(silo('A', 0, { control: vaciado })).existencia, 'vacio_comprobado');
  assert.deepEqual([est(silo('A', 0, { control: { ...vaciado, comprobado: false } })).existencia, est(silo('A', 0, { control: { ...vaciado, comprobado: false } })).confianza.nivel], ['sin_saldo', 'Baja'], 'declarar vacío no es comprobarlo');
  assert.equal(est(silo('A', 0, { control: { ...vaciado, posteriores: 2 } })).existencia, 'sin_saldo');
  assert.equal(est(silo('A', 0, { control: vaciado }), [silo('B', 30000)]).existencia, 'sin_saldo', 'si otro silo pasa su capacidad, la harina puede estar en este');
});

test('sin dato nunca es cero ni vacío', () => {
  const nuevo = est(silo('A', 0, { movimientos: 0 })), roto = est(silo('A', null));
  for (const e of [nuevo, roto]) {
    assert.equal(e.existencia, 'sin_informacion');
    assert.deepEqual([e.libre_kg, e.ocupacion_pct, e.confianza.nivel], [null, null, 'Sin dato']);
  }
  assert.equal(est(silo('A', 5000, { capacidad_kg: null })).libre_kg, null, 'sin capacidad cargada no hay lugar libre');
});

test('existencia comprobada: conteo reciente, que coincide y sin movimientos después', () => {
  const c = (x: object) => est(silo('A', 10000, { control: conteo(10100, 10000, x) })).existencia;
  assert.equal(c({}), 'comprobada');
  assert.equal(c({ posteriores: 1 }), 'estimada', 'después entró o salió harina');
  assert.equal(c({ en: '2027-03-01T15:00:00-04:00' }), 'estimada', 'conteo de hace más de 7 días');
  const mal = est(silo('A', 10000, { control: conteo(8000, 10000) }));
  assert.equal(mal.existencia, 'estimada');
  assert.match(mal.conciliar.join(), /Se contaron 8.000 kg y en libros había 10.000 kg/);
  assert.equal(est(silo('A', 10000, { conteo_por_aprobar: { en: AHORA, contado_kg: 7000, sistema_kg: 10000 } })).conciliar.length, 1);
});

test('capacidad: próximo, alcanzada y exceso', () => {
  assert.deepEqual([17999, 18000, 20000, 20001].map((k) => est(silo('A', k)).capacidad), [null, 'proximo', 'alcanzada', 'exceso']);
  const e = est(silo('A', 40000));
  assert.deepEqual([e.exceso_kg, e.libre_kg, e.ocupacion_pct, unidadesTeoricas(40000, 50), unidadesTeoricas(40000, 1200)], [20000, 0, 200, 800, 33]);
  assert.deepEqual(sellos(e).map((x) => x.texto), ['Existencia estimada', 'Exceso sobre su capacidad', 'Pendiente de conciliación']);
  assert.ok(sellos(e, 'llenado').every((x) => x.icono && x.texto), 'el color va siempre con texto e ícono');
  assert.deepEqual([e.confianza.nivel, est(silo('A', 10000)).confianza.nivel, est(silo('A', 10000, { control: conteo(10000, 10000, { posteriores: 1 }) })).confianza.nivel, est(silo('A', 10000, { control: conteo(10000, 10000) })).confianza.nivel], ['Baja', 'Baja', 'Media', 'Alta']);
});

test('balance: inicial + producción + recibidas − envasados − realizadas ± ajustes = saldo', () => {
  const b = { desde: null, inicial_kg: 1000, produccion_kg: 12000, recibidas_kg: 500, envasados_kg: 4000, realizadas_kg: 300, ajustes_kg: -200, suma_kg: 9000 };
  assert.equal(diferenciaBalance({ balance: b, saldo_kg: 9000 }), 0);
  assert.equal(diferenciaBalance({ balance: b, saldo_kg: 8000 }), 1000);
  assert.equal(diferenciaBalance({ balance: { ...b, envasados_kg: 5000 }, saldo_kg: 9000 }), -1000, 'aunque la suma coincida, las partes también deben cuadrar');
  assert.match(est(silo('A', 8000, { balance: b })).conciliar.join(), /no coinciden: 1.000 kg/);
});

test('resumen: el exceso de un silo no se compensa con el lugar de otro', () => {
  const silos = [silo('A', 1000), silo('B', 0, { control: vaciado }), silo('C', 20000), silo('D', 43000, { lotes: [lote(33000, 'liberado', 20000), lote(10000, 'en_produccion')] })];
  const r = resumenSilos(silos, AHORA);
  assert.equal(r.capacidad_kg, 80000);
  assert.equal(r.registrada_kg, 64000);
  assert.equal(r.por_comprobar_kg, 64000);
  assert.deepEqual(r.libre_confiable, { kg: 0, silos: [] }, 'nada está comprobado mientras haya un exceso sin explicar');
  assert.deepEqual(r.inconsistencias, { kg: 44000, silos: ['A', 'B', 'D'] }, 'el lleno sin exceso no puede tener la harina que sobra');
  assert.equal(r.liberada_kg + r.analisis_kg + r.retenida_kg, r.registrada_kg);
  assert.equal(r.sin_control_kg, 20000);
  assert.deepEqual([r.por_ubicar_kg, r.libre_estimada_kg], [23000, 39000], 'lo que no cabe se informa aparte y ya está dentro de lo registrado');
});

test('resumen: solo suma lugar libre un silo comprobado, y lo que falta leer se nombra', () => {
  const r = resumenSilos([silo('A', 5000, { control: conteo(5000, 5000) }), silo('B', 0, { control: vaciado }), silo('C', 8000), silo('D', null)], AHORA);
  assert.deepEqual(r.libre_confiable, { kg: 35000, silos: ['A', 'B'] });
  assert.equal(r.por_comprobar_kg, 8000);
  assert.deepEqual(r.sin_informacion, ['D']);
});

test('Calidad: liberada, en análisis y retenida son cosas distintas', () => {
  assert.deepEqual(['liberado', 'en_analisis', 'en_produccion', 'retenido', 'rechazado', 'en_reproceso'].map(grupoCalidad), ['liberada', 'analisis', 'analisis', 'retenida', 'retenida', 'retenida']);
  assert.deepEqual(calidadSilo([lote(100), lote(50, 'retenido'), lote(30, 'en_analisis')]), { liberada: 100, analisis: 30, retenida: 50, sin_control: 0 });
});

test('el conteo semanal no pide ni muestra el saldo de la harina antes de contar', () => {
  const ruta = '../src/app/(panel)/produccion/silos/';
  const [pagina, tabla] = ['page.tsx', 'TablaConteo.tsx'].map((f) => readFileSync(new URL(ruta + f, import.meta.url), 'utf8'));
  assert.match(pagina!, /filter\(\(id\) => !aCiegas\.has\(id\)\)/, 'el estimado acumulado tampoco se pide');
  assert.match(tabla!, /ciego \? <small>Se muestra después de contar/);
  assert.match(tabla!, /s\.a_ciegas \? null : semaforoConteo/, 'el semáforo delataría el saldo');
});

test('movimiento cargado tarde', () => {
  assert.equal(atrasoHoras({ en: '2027-03-09T07:00:00Z', registrado_en: '2027-03-09T19:00:00Z' }), 12);
  assert.equal(atrasoHoras({ en: '2027-03-09T07:00:00Z', registrado_en: '2027-03-09T07:30:00Z' }), null);
});

test('permisos: consulta gerencia y el administrador; quien envasa o cuenta no la ve en el menú ni la abre', () => {
  const ruta = '/produccion/silos/existencias';
  const enMenu = (perfiles: string[]) => pantallasPara(permisosDe(perfiles)).some((g) => g.enlaces.some((e) => e.sub?.some((s) => s.href === ruta)));
  for (const p of ['administrador', 'gerencia']) assert.deepEqual([permisosDe([p]).veExistenciasSilos, puedeAbrir(ruta, permisosDe([p])), enMenu([p])], [true, true, true], p);
  for (const p of ['produccion', 'planta', 'almacen', 'logistica', 'comercial', 'tesoreria', 'porteria']) assert.deepEqual([permisosDe([p]).veExistenciasSilos, puedeAbrir(ruta, permisosDe([p])), enMenu([p])], [false, false, false], p);
});

test('la pantalla decide en el servidor y ante un error no muestra saldo', () => {
  const pagina = readFileSync(new URL('../src/app/(panel)/produccion/silos/existencias/page.tsx', import.meta.url), 'utf8');
  assert.ok(!/^'use client'/.test(pagina));
  assert.ok(pagina.indexOf('veExistenciasSilos) redirect') < pagina.indexOf("rpc('existencias_silos_harina'"), 'primero el permiso, después la lectura');
  assert.ok(pagina.indexOf('if (error || !v)') < pagina.indexOf('resumenSilos(silos'), 'con error no se llega a las tarjetas');
});

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { margenPlanta, nombreMes, rangoCorte, sumarCosto, textoPisoBajoCosto } from '../src/lib/costoCierre.ts';
import { textoCapacidad, type CapacidadLinea } from '../src/lib/libres.ts';

test('costo de cierre: suma de los seis componentes', () => {
  assert.equal(sumarCosto({ materia_prima: 310, energia: 20, mano_obra: 30, envases: 15, mantenimiento_depreciacion: 10, otros: 5 }), 390);
  assert.equal(sumarCosto({ materia_prima: 0.1, energia: 0.2 }), 0.3);
  assert.equal(sumarCosto({}), 0);
});

test('margen de planta = netback − costo, por tonelada y por las toneladas de la línea', () => {
  assert.deepEqual(margenPlanta(430, 415, 58), { porTn: 15, total: 870 });
  assert.deepEqual(margenPlanta(400.5, 415, 29), { porTn: -14.5, total: -420.5 });
  assert.deepEqual(margenPlanta(430, 415, 0), { porTn: 15, total: 0 });
});

test('textos del mes, del corte y del aviso de piso', () => {
  assert.equal(nombreMes('2026-12-01'), 'diciembre 2026');
  assert.equal(rangoCorte('2026-12-01', '2026-12-15'), '1–15 dic');
  assert.equal(rangoCorte('2026-11-16', '2026-12-15'), '16 nov–15 dic');
  assert.match(textoPisoBajoCosto({
    producto_id: 'p', producto: 'Harina integral', lugar_id: 'l', lugar: 'Planta Yacuiba', mes: '2026-12-01', version: 1,
    costo_usd_t: 415, incoterm: 'FCA', precio_lista: 430, piso_usd_t: 395, debajo: true,
  }), /^El piso FCA Planta Yacuiba \(USD 395,00\) está por debajo del costo de cierre aprobado de diciembre 2026 \(USD 415,00\)$/);
});

const base: CapacidadLinea = {
  linea_id: 'l', linea: 'Harina integral', producto_id: 'p', turnos: 0, kg_producidos: 80000, horas_efectivas: 35,
  kg_h_medido: 2285.7, capacidad_kg_h: 2500, medida: true,
};

test('capacidad medida: fuente corte en líneas estimadas, turnos en las que pesan', () => {
  assert.equal(textoCapacidad({ ...base, fuente: 'corte', corte_desde: '2026-12-01', corte_hasta: '2026-12-15' }),
    'Capacidad cargada 2.500 kg/h · medida 2.286 kg/h (corte 1–15 dic)');
  assert.equal(textoCapacidad({ ...base, fuente: 'corte', kg_h_medido: null, medida: false, corte_desde: null, corte_hasta: null }),
    'Capacidad cargada 2.500 kg/h · medida — (sin corte quincenal aprobado)');
  assert.equal(textoCapacidad({ ...base, fuente: 'turnos', turnos: 10 }), 'Capacidad cargada 2.500 kg/h · medida 2.286 kg/h (10 turnos)');
  assert.equal(textoCapacidad({ ...base, turnos: 1 }), 'Capacidad cargada 2.500 kg/h · medida 2.286 kg/h (1 turno)');
});

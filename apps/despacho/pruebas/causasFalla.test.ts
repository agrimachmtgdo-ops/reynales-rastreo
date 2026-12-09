// R2b: OTIF bruto y controlable, fallas por responsable, punto sugerido.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  estadoFalla, fallasPorResponsable, ordenPorResolver, puntoEnDuda, puntoSugerido, resumirR2b, textoSugerencia,
  type CamposR2b, type FallaConfirmada,
} from '../src/lib/causasFalla.ts';

const falla = (causa: string, responsable: FallaConfirmada['responsable'], exclusion: FallaConfirmada['exclusion'], ajena = false): FallaConfirmada => ({
  causa, responsable, ajena, exclusion, transportista_id: null, transportista: null, nota: null,
  confirmado_en: '2030-05-01T10:00:00Z', confirmado_por: 'Logística', validado_en: null, validado_por: null, nota_validacion: null,
});

// 24 envíos: 15 OK, 9 fallas (como el diseño aprobado).
const envios: CamposR2b[] = [
  ...Array.from({ length: 15 }, () => ({ otif: true })),
  { otif: false, falla: falla('transportista_atraso', 'transportista', 'no_aplica') },
  { otif: false, falla: falla('fabrica', 'fabrica', 'no_aplica') },
  { otif: false, falla: falla('cliente', 'cliente', 'validada', true) },
  { otif: false, falla: falla('cliente', 'cliente', 'validada', true) },
  { otif: false, falla: falla('bloqueo', 'bloqueo', 'validada', true) },
  { otif: false, falla: falla('bloqueo', 'bloqueo', 'pendiente', true) },
  { otif: false, falla: falla('aduana', 'aduana', 'validada', true) },
  { otif: false, falla: falla('aduana', 'aduana', 'pendiente', true) },
  { otif: false, falla: null, sugerida: 'transportista_ausencia', sugerida_motivo: 'anotada' },
  { otif: null },
];

test('OTIF bruto cuenta todo; el controlable deja fuera solo las exclusiones validadas', () => {
  const r = resumirR2b(envios);
  assert.equal(r.conOtif, 24);
  assert.equal(r.otif, 15);
  assert.equal(r.conOtifControlable, 20);
  assert.equal(r.otifControlable, 15);
  assert.equal(r.excluidas, 4);
  assert.deepEqual(r.excluidasPor, { cliente: 2, bloqueo: 1, aduana: 1 });
  assert.equal(r.fallas, 9);
  assert.equal(r.sinCausa, 1);
  assert.equal(r.pendientes, 2);
});

test('Fallas por responsable: propias, validadas y pendientes; «Sin causa» al final', () => {
  const filas = fallasPorResponsable(envios);
  assert.equal(filas.at(-1)!.clave, 'sin_causa');
  const bloqueo = filas.find((f) => f.clave === 'bloqueo')!;
  assert.deepEqual([bloqueo.total, bloqueo.validadas, bloqueo.pendientes, bloqueo.propias], [2, 1, 1, 0]);
  assert.equal(bloqueo.detalle, '1 validada, 1 por validar');
  assert.equal(filas.find((f) => f.clave === 'transportista')!.detalle, 'atraso en ruta');
  assert.equal(filas.reduce((s, f) => s + f.total, 0), 9);
});

test('Estado y orden: primero sin causa, luego pendientes', () => {
  assert.equal(estadoFalla({ otif: true }), null);
  assert.equal(estadoFalla({ otif: false }), 'sin_causa');
  assert.equal(estadoFalla({ otif: false, falla: falla('cliente', 'cliente', 'rechazada', true) }), 'rechazada');
  const orden = [...envios].filter((e) => e.otif === false).sort((a, b) => ordenPorResolver(a) - ordenPorResolver(b));
  assert.equal(estadoFalla(orden[0]!), 'sin_causa');
  assert.equal(estadoFalla(orden[1]!), 'pendiente');
  assert.match(textoSugerencia(orden[0]!)!, /ausencia.*causa anotada/);
});

test('Punto sugerido igual que en la base; FCA fuera de El Alto queda en duda', () => {
  assert.equal(puntoSugerido('EXW', 'destino'), 'fabrica');
  assert.equal(puntoSugerido('FCA', 'destino'), 'el_alto');
  assert.equal(puntoSugerido('CPT', 'frontera'), 'frontera');
  assert.equal(puntoSugerido('FOB', 'destino'), 'puerto');
  assert.equal(puntoSugerido('DAP', 'destino'), 'bodega');
  assert.equal(puntoEnDuda('FCA', { nombre: 'Bodega Cliente B', ciudad: 'Viacha', tipo: 'destino' }), true);
  assert.equal(puntoEnDuda('FCA', { nombre: 'Almacén', ciudad: 'El Alto', tipo: 'destino' }), false);
  assert.equal(puntoEnDuda('CPT', { nombre: 'Desaguadero', tipo: 'frontera' }), false);
});

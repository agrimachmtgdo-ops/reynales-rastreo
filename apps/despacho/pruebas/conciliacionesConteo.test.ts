import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { avisoTardio, horaEfectiva, leerConciliaciones, porQueNoResuelve, ubicacionesProvisionales, type ConciliacionConteo } from '../src/lib/conciliacionesConteo.ts';

const c = (x: Partial<ConciliacionConteo>) => ({ estado: 'pendiente', ubicacion: 'EJ-01', ...x }) as ConciliacionConteo;

test('la hora efectiva se escribe como tramo, en hora de Bolivia', () => {
  assert.equal(horaEfectiva({ efectiva_desde: '2027-03-02T10:00:00Z', efectiva_hasta: '2027-03-02T18:00:00Z' }), '02/03/2027 06:00 a 14:00');
  assert.equal(horaEfectiva({ efectiva_desde: '2027-03-03T02:00:00Z', efectiva_hasta: '2027-03-03T10:00:00Z' }), '02/03/2027 22:00 a 03/03/2027 06:00');
  assert.equal(horaEfectiva({ efectiva_desde: '2027-03-02T10:00:00Z', efectiva_hasta: '2027-03-02T10:00:00Z' }), '02/03/2027 06:00');
  assert.equal(horaEfectiva({ efectiva_desde: null, efectiva_hasta: null }), '—');
});
test('solo lo pendiente deja un saldo provisional, sin repetir ubicaciones', () => {
  assert.deepEqual(ubicacionesProvisionales([c({ ubicacion: 'EJ-10' }), c({ ubicacion: 'EJ-2' }), c({ ubicacion: 'EJ-2' }), c({ ubicacion: 'EJ-3', estado: 'compensada' })]), ['EJ-2', 'EJ-10']);
});
test('dice por qué no se puede resolver', () => {
  assert.equal(porQueNoResuelve(c({ puede_resolver: true, propio: false })), null);
  assert.match(porQueNoResuelve(c({ puede_resolver: false, propio: true }))!, /persona distinta/);
  assert.match(porQueNoResuelve(c({ puede_resolver: false, propio: false }))!, /gerencia/);
  assert.equal(porQueNoResuelve(c({ estado: 'compensada', puede_resolver: false })), null);
});
test('quien aprobó el ajuste tampoco la resuelve', () => {
  assert.match(porQueNoResuelve(c({ puede_resolver: false, propio: false, aprobo_ajuste: true }))!, /quien confirmó el conteo o aprobó su ajuste/);
});
test('un conteo confirmado sin ajuste lo dice con sus palabras', () => {
  assert.match(avisoTardio(c({ supera_ajuste: true, sentido_contrario: false, acumulado_kg: -4000, ajuste_original_kg: 0 }))!, /se confirmó sin ajuste y después se guardaron −4\.000 kg.*obligatorio/);
});
test('avisa si lo tardío supera el ajuste o va en sentido contrario, con las dos cifras', () => {
  assert.equal(avisoTardio(c({ supera_ajuste: false, sentido_contrario: false, acumulado_kg: -8000, ajuste_original_kg: -10000 })), null);
  assert.match(avisoTardio(c({ supera_ajuste: true, sentido_contrario: false, acumulado_kg: -12000, ajuste_original_kg: -10000 }))!, /−12\.000 kg\) supera el ajuste del conteo \(−10\.000 kg\).*obligatorio/);
  assert.match(avisoTardio(c({ supera_ajuste: true, sentido_contrario: true, acumulado_kg: 12000, ajuste_original_kg: -10000 }))!, /\+12\.000 kg\) supera .* y va en sentido contrario/);
  assert.match(avisoTardio(c({ supera_ajuste: true }))!, /supera el ajuste del conteo o va en sentido contrario/);
});
test('sin la migración aplicada las listas quedan vacías', async () => {
  const falta = { rpc: async () => ({ data: null, error: { code: 'PGRST202' } }) } as unknown as Parameters<typeof leerConciliaciones>[0];
  assert.deepEqual(await leerConciliaciones(falta), { lista: [], posibles: [] });
});
test('las tres horas van en columnas separadas', () => {
  const t = readFileSync(new URL('../src/componentes/ConciliacionesConteo.tsx', import.meta.url), 'utf8');
  for (const h of ['Hora efectiva', 'Hora de registro', 'Hora de corte']) assert.match(t, new RegExp(`<th[^>]*>${h}</th>`));
});

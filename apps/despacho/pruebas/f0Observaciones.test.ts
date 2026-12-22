import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { diaCortoBo, diaFechaBo, fechaBo, fechaHoraBo } from '../src/lib/fechas.ts';
import { esFallaDeLectura, nuevasLecturas, vigilarLecturas } from '../src/lib/lecturas.ts';
import { listaRecordada, olvidarDeOtros, olvidarPorteria, recordarLista, type Almacen } from '../src/lib/porteria.ts';

const APP = join(import.meta.dirname, '../src/app');
const archivos = (dir: string, nombre: string): string[] =>
  readdirSync(dir, { withFileTypes: true }).flatMap((e) => (e.isDirectory() ? archivos(join(dir, e.name), nombre) : e.name === nombre ? [join(dir, e.name)] : []));

test('fechas visibles: DD/MM/AAAA en hora de Bolivia', () => {
  assert.equal(fechaBo('2026-12-22'), '22/12/2026');
  assert.equal(fechaBo('2027-01-01T03:30:00Z'), '31/12/2026');
  assert.equal(fechaHoraBo('2026-12-22T18:05:00Z'), '22/12/2026 14:05');
  assert.equal(fechaHoraBo('2026-12-22T04:00:00Z'), '22/12/2026 00:00');
  assert.equal(diaFechaBo('2026-12-22'), 'martes 22/12/2026');
  assert.equal(diaCortoBo('2026-12-26'), 'Sáb 26/12/2026');
  assert.equal(fechaBo(null), '—');
});

test('una consulta que no se completó es una falla; un «sin permiso» o «no existe» es una respuesta', () => {
  assert.equal(esFallaDeLectura(200, null), false);
  assert.equal(esFallaDeLectura(500, '57014'), true);
  assert.equal(esFallaDeLectura(503, null), true);
  assert.equal(esFallaDeLectura(401, 'PGRST301'), true);
  assert.equal(esFallaDeLectura(400, '42703'), true);
  assert.equal(esFallaDeLectura(403, '42501'), false);
  assert.equal(esFallaDeLectura(404, 'PGRST202'), false);
  assert.equal(esFallaDeLectura(406, 'PGRST116'), false);
});

test('las lecturas fallidas quedan anotadas aunque la pantalla ignore el error', async () => {
  const silencio = console.error; console.error = () => {};
  try {
    const l = nuevasLecturas();
    const responder = (estado: number, cuerpo: unknown) => vigilarLecturas(l, async () => new Response(JSON.stringify(cuerpo), { status: estado }));
    await responder(200, [])('https://x/rest/v1/partidas');
    await responder(403, { code: '42501' })('https://x/rest/v1/partidas');
    assert.equal(l.codigos.length, 0);
    const r = await responder(500, { code: '57014', message: 'canceling statement' })('https://x/rest/v1/rpc/cuotas_cxc');
    assert.equal(l.codigos.length, 1);
    assert.equal((await r.json()).code, '57014'); // la pantalla recibe la misma respuesta
    await assert.rejects(vigilarLecturas(l, async () => { throw new TypeError('fetch failed'); })('https://x/rest/v1/partidas'));
    assert.equal(l.codigos.length, 2);
    await responder(500, {})('https://x/auth/v1/user');
    assert.equal(l.codigos.length, 2);
    assert.equal(l.enCurso, 0);
  } finally { console.error = silencio; }
});

test('toda pantalla del panel, Planta y Transbordo que lee la base muestra el aviso de información incompleta', () => {
  // El tablero y Portería avisan fuente por fuente.
  const propias = ['(panel)/page.tsx'];
  const sin = ['(panel)', 'planta', 'transbordo'].flatMap((d) => archivos(join(APP, d), 'page.tsx'))
    .filter((f) => /await /.test(readFileSync(f, 'utf8')) && !/AvisoLectura|redirect\(/.test(readFileSync(f, 'utf8')))
    .map((f) => f.slice(APP.length + 1)).filter((f) => !propias.includes(f));
  assert.deepEqual(sin, []);
});

test('ninguna descarga entrega un archivo incompleto', () => {
  const sin = archivos(join(APP, '(panel)'), 'route.ts')
    .filter((f) => /\/(exportar|pdf|costo)\/route\.ts$/.test(f) && !readFileSync(f, 'utf8').includes('descarga(generar)'));
  assert.deepEqual(sin, []);
});

function almacen(): Almacen {
  const m = new Map<string, string>();
  return {
    getItem: (k) => m.get(k) ?? null, setItem: (k, v) => void m.set(k, v), removeItem: (k) => void m.delete(k),
    key: (i) => [...m.keys()][i] ?? null, get length() { return m.size; },
  };
}

test('Portería: la última lista guardada solo la ve quien la leyó', () => {
  const a = almacen();
  const leida = '2026-12-22T12:00:00Z';
  const ahora = Date.parse('2026-12-22T13:00:00Z');
  a.setItem('porteria:camiones', '{"leida":"x","filas":[]}'); // formato anterior, sin dueño
  a.setItem('reynales.otro', 'se conserva');
  recordarLista(a, 'ana', 'camiones', leida, [{ titulo: '1234ABC', texto: 'Chofer' }]);
  assert.equal(listaRecordada(a, 'ana', 'camiones', ahora)?.filas.length, 1);
  assert.equal(listaRecordada(a, 'beto', 'camiones', ahora), null);
  assert.equal(listaRecordada(a, '', 'camiones', ahora), null);
  assert.equal(listaRecordada(a, 'ana', 'camiones', ahora + 12 * 3_600_000), null); // venció
  olvidarDeOtros(a, 'beto');
  assert.equal(listaRecordada(a, 'ana', 'camiones', ahora), null);
  assert.equal(a.getItem('porteria:camiones'), null);
  recordarLista(a, 'beto', 'camiones', leida, []);
  olvidarPorteria(a);
  assert.equal(a.length, 1);
  assert.equal(a.getItem('reynales.otro'), 'se conserva');
});

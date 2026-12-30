import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { completas } from '../src/lib/paginar.ts';

const leer = (ruta: string) => readFileSync(new URL(`../src/${ruta}`, import.meta.url), 'utf8');

test('Finanzas 07 · con 1.001 movimientos se lee también el último, que es el del mes que se concilia', async () => {
  const todos = Array.from({ length: 1001 }, (_, i) => i + 1);
  const { data } = await completas<number>(async (d, h) => ({ data: todos.slice(d, Math.min(h + 1, d + 1000)), error: null }));
  assert.equal(data?.length, 1001);
  assert.equal(data?.at(-1), 1001);
});

test('Finanzas 07 · una falla a media lectura no se devuelve como lista completa', async () => {
  const r = await completas<number>(async (d) => (d === 0 ? { data: Array(1000).fill(1), error: null } : { data: null, error: { message: 'corte', code: '57014' } }));
  assert.equal(r.data, null);
  assert.equal(r.error?.code, '57014');
});

test('Finanzas 07 · los movimientos de una cuenta se leen en páginas y sin ellos no se concilia', () => {
  for (const ruta of ['app/(panel)/erp/conciliacion/page.tsx', 'app/(panel)/erp/cuentas/page.tsx']) {
    const texto = leer(ruta);
    assert.match(texto, /completas<Movimiento>\(\(d, h\) => supabase\.rpc\('erp_movimientos_cuenta'/, ruta);
  }
  assert.match(leer('app/(panel)/erp/conciliacion/page.tsx'), /const puede = abierta && yo\.concilia && !eMs;/);
});

test('Finanzas 07 · el estado de cuenta de Cobranzas no se corta ni oculta una lectura fallida', () => {
  const texto = leer('lib/cobranzasServidor.ts');
  assert.doesNotMatch(texto, /\.limit\(/);
  assert.match(texto, /cq\.error \?\? ab\.error \?\? ap\.error \?\? aj\.error \?\? al\.error/);
});

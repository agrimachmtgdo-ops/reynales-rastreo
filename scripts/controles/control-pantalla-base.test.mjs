// Pruebas del control «Pantalla igual a base»: node --test scripts/controles/control-pantalla-base.test.mjs
import { strict as assert } from 'node:assert';
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { camposEnTsx, compararPendientes, revisarAccion, revisarErrores, revisarLimites, revisarManifiesto } from './control-pantalla-base.mjs';

const FORM = `export default function F() {
  return (
    <form>
      <label>Placa<input name="placa" maxLength={12} placeholder="1234ABC" /></label>
      <label>Conductor<input
        onChange={(e) => e.target.value.length > 2}
        name="conductor" minLength={3} maxLength="80" /></label>
      <label>Documento<input name={'documento'} required maxLength={40} /></label>
      <textarea name="nota" maxLength={300} rows={2} />
      <input name="nota" maxLength={500} />
      <input name="largo" maxLength={LIMITE} />
      <input name="opcional" required={false} maxLength={10} />
    </form>
  );
}`;

test('lee los atributos de cada campo', () => {
  assert.deepEqual(camposEnTsx(FORM, 'placa'), [{ linea: 4, elemento: 'input', minLength: null, maxLength: 12, required: false }]);
  assert.deepEqual(camposEnTsx(FORM, 'conductor'), [{ linea: 7, elemento: 'input', minLength: 3, maxLength: 80, required: false }]);
  assert.deepEqual(camposEnTsx(FORM, 'documento')[0], { linea: 8, elemento: 'input', minLength: null, maxLength: 40, required: true });
  assert.deepEqual(camposEnTsx(FORM, 'nota').map((c) => [c.elemento, c.maxLength]), [['textarea', 300], ['input', 500]]);
  assert.equal(camposEnTsx(FORM, 'largo')[0].maxLength, 'no_literal');
  assert.equal(camposEnTsx(FORM, 'opcional')[0].required, false);
  assert.deepEqual(camposEnTsx(FORM, 'no_existe'), []);
});

function repoDePrueba(t) {
  const raiz = mkdtempSync(join(tmpdir(), 'control-pantalla-'));
  t.after(() => rmSync(raiz, { recursive: true, force: true }));
  mkdirSync(join(raiz, 'app'), { recursive: true });
  mkdirSync(join(raiz, 'supabase/migrations'), { recursive: true });
  writeFileSync(join(raiz, 'app/page.tsx'), FORM);
  writeFileSync(join(raiz, 'supabase/migrations/20280101000100_notas.sql'), `create table public.vl_notas (
  placa text check (placa is null or length(btrim(placa)) between 3 and 20),
  conductor text check (conductor is null or length(btrim(conductor)) between 3 and 80));
create table public.erp_cxc_iniciales (documento text not null, nota text);\n`);
  return raiz;
}

test('compara los largos del formulario con los de la base', (t) => {
  const raiz = repoDePrueba(t);
  const limites = {
    'vl_notas.placa': { min: 3, max: 20, acepta_vacio: true },
    'vl_notas.conductor': { min: 3, max: 80, acepta_vacio: true },
    'erp_cxc_iniciales.documento': { min: 1, max: 40, acepta_vacio: false },
    'erp_cxc_iniciales.nota': { min: null, max: 300, acepta_vacio: true },
  };
  const e = (campo, tabla, columna, extra = {}) => ({ archivo: 'app/page.tsx', campo, tabla, columna, ...extra });
  // Correctos: conductor (3..80, opcional), documento (required, 40), nota (1.ª aparición, 300).
  assert.deepEqual(revisarLimites([
    e('conductor', 'vl_notas', 'conductor'), e('documento', 'erp_cxc_iniciales', 'documento'),
    e('nota', 'erp_cxc_iniciales', 'nota', { aparicion: 1 }),
  ], limites, raiz), []);
  // placa: maxLength 12 ≠ 20 y le falta minLength 3 (es opcional: no exige required).
  const p = revisarLimites([e('placa', 'vl_notas', 'placa')], limites, raiz);
  assert.equal(p.length, 2, p.join('\n'));
  assert.match(p[0], /app\/page\.tsx:4 · campo «placa» \(vl_notas\.placa\): maxLength=\{12\} pero la base acepta hasta 20/);
  assert.match(p[1], /falta minLength=\{3\}.*puede quedar vacío/);
  // La 2.ª «nota» tiene 500: falla.
  assert.match(revisarLimites([e('nota', 'erp_cxc_iniciales', 'nota', { aparicion: 2 })], limites, raiz)[0], /maxLength=\{500\} pero la base acepta hasta 300/);
  // Nombre repetido sin «aparicion», columna sin regla, número que no es fijo, campo que no existe.
  assert.match(revisarLimites([e('nota', 'erp_cxc_iniciales', 'nota')], limites, raiz)[0], /aparece 2 veces/);
  assert.match(revisarLimites([e('placa', 'vl_notas', 'no_hay')], limites, raiz)[0], /no tiene regla de largo para vl_notas\.no_hay/);
  assert.match(revisarLimites([e('largo', 'vl_notas', 'placa')], limites, raiz)[0], /número fijo/);
  assert.match(revisarLimites([e('fantasma', 'vl_notas', 'placa')], limites, raiz)[0], /ningún elemento con name="fantasma"/);
  // La base no acepta vacío y el campo no es obligatorio.
  const sinVacio = { 'vl_notas.conductor': { min: 3, max: 80, acepta_vacio: false } };
  assert.match(revisarLimites([e('conductor', 'vl_notas', 'conductor')], sinVacio, raiz)[0], /marque el campo como «required»/);
  // Base con mínimo mayor que el del formulario.
  assert.match(revisarLimites([e('conductor', 'vl_notas', 'conductor')], { 'vl_notas.conductor': { min: 5, max: 80, acepta_vacio: true } }, raiz)[0], /minLength=\{3\} pero la base exige al menos 5/);
});

test('modo sin base: el manifiesto apunta a cosas que existen', (t) => {
  const raiz = repoDePrueba(t);
  assert.deepEqual(revisarManifiesto([{ archivo: 'app/page.tsx', campo: 'placa', tabla: 'vl_notas', columna: 'placa' }], raiz), []);
  const p = revisarManifiesto([
    { archivo: 'app/otra.tsx', campo: 'placa', tabla: 'vl_notas', columna: 'placa' },
    { archivo: 'app/page.tsx', campo: 'placa', tabla: 'vl_notas', columna: 'chofer' },
    { archivo: 'app/page.tsx', campo: 'placa', tabla: 'vl_notas' },
  ], raiz);
  assert.equal(p.length, 3, p.join('\n'));
  assert.match(p[0], /el archivo no existe/);
  assert.match(p[1], /no encuentro la tabla vl_notas con la columna chofer/);
  assert.match(p[2], /Entrada sin «columna»/);
});

test('acción del servidor: marca el error crudo de la base', () => {
  const ts = `'use server';
import { mensajeError } from '@/lib/errores';
export async function a() {
  const { error } = await x();
  if (error) return { ok: false, mensaje: error.message };
}
export async function b() {
  const { error } = await x();
  if (error) {
    return {
      ok: false,
      mensaje: limpio(error?.message),
    };
  }
}
export async function c() {
  try { await x(); } catch (e) { throw new Error(e.message); }
}
export async function d(f) {
  const r = await x();
  if (r.error) redirect(\`/erp?error=\${encodeURIComponent(r.error.message)}\`);
}
export async function e2() {
  const { error } = await x();
  if (error) return \`No se pudo: \${error.message}\`;
}
`;
  assert.deepEqual(revisarAccion(ts).map((h) => h.linea), [5, 12, 17, 21, 25]);
});

test('acción del servidor: no marca lo que está bien', () => {
  const ts = `'use server';
import { mensajeError } from '@/lib/errores';
export async function a() {
  const { error } = await x();
  if (error) return { ok: false, mensaje: mensajeError(error) };
  if (error?.message.includes('TOPE')) return { ok: false, mensaje: 'Pasó el tope.' };
  if (error) return { ok: false, campo: /quedan/.test(error.message) ? 'cantidad' : undefined, mensaje: mensajeError(error, \`Revise: \${'x'}\`) };
  console.error(error.message);
  // return { mensaje: error.message }
  const texto = 'return error.message';
  if (error) return { ok: false, mensaje: error.message }; // control-errores: permitido (texto propio de la función)
  // control-errores: permitido (la función ya devuelve el mensaje en español)
  if (error) return { ok: false, mensaje: error.message };
  const re = /'/; return { ok: true };
  return { ok: true, nota: 'error.message' };
}
`;
  assert.deepEqual(revisarAccion(ts), []);
});

test('solo revisa archivos con «use server»', (t) => {
  const raiz = mkdtempSync(join(tmpdir(), 'control-errores-'));
  t.after(() => rmSync(raiz, { recursive: true, force: true }));
  mkdirSync(join(raiz, 'src/app'), { recursive: true });
  writeFileSync(join(raiz, 'src/app/acciones.ts'), `"use server";\nexport async function a(error) { return error.message; }\n`);
  writeFileSync(join(raiz, 'src/app/cliente.ts'), `export function a(error) { return error.message; }\n`);
  assert.deepEqual(revisarErrores(raiz, 'src'), [{ archivo: 'src/app/acciones.ts', linea: 2, texto: 'export async function a(error) { return error.message; }' }]);
});

test('pendientes: la lista de líneas antiguas solo puede bajar', () => {
  const h = [{ archivo: 'a.ts', linea: 1 }, { archivo: 'a.ts', linea: 2 }, { archivo: 'b.ts', linea: 5 }];
  const igual = compararPendientes(h, { 'a.ts': 2, 'b.ts': 1 });
  assert.equal(igual.nuevos.length, 0);
  const crece = compararPendientes(h, { 'a.ts': 1, 'b.ts': 1 });
  assert.deepEqual(crece.nuevos.map((x) => x.archivo), ['a.ts', 'a.ts']);
  const nuevoArchivo = compararPendientes(h, { 'a.ts': 2 });
  assert.deepEqual(nuevoArchivo.nuevos.map((x) => x.archivo), ['b.ts']);
  const baja = compararPendientes(h, { 'a.ts': 3, 'b.ts': 1, 'c.ts': 2 });
  assert.deepEqual(baja.bajaron.map((x) => x.archivo), ['a.ts', 'c.ts']);
});

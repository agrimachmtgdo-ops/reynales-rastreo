import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { descargaControlada, puedeAbrir } from '../src/lib/accesoPantallas.ts';
import { pantallasPara } from '../src/lib/menu.ts';
import { permisosDe, type Perfil } from '../src/lib/perfiles.ts';

const ID = '00000000-0000-4000-8000-000000000000';
const PERFILES: Perfil[] = ['administrador', 'gerencia', 'tesoreria', 'comercial', 'logistica', 'almacen', 'produccion'];
const TODOS = [...PERFILES, 'planta', 'porteria', 'comercio_exterior'] as Perfil[];
const abren = (ruta: string) => TODOS.filter((p) => puedeAbrir(ruta, permisosDe([p]))).join(' ');

test('pantallas de prioridad alta y media: quién las abre', () => {
  assert.equal(abren('/lotes/ficha'), 'administrador gerencia almacen produccion');
  assert.equal(abren('/misiones/nueva'), 'administrador gerencia logistica');
  assert.equal(abren(`/misiones/${ID}`), 'administrador gerencia comercial logistica almacen produccion');
  assert.equal(abren(`/programa/${ID}`), 'administrador gerencia comercial logistica almacen produccion');
  assert.equal(abren('/reportes/documentos'), 'administrador gerencia comercial logistica almacen produccion');
  assert.equal(abren('/reportes/cartera'), 'administrador gerencia comercial logistica almacen produccion');
  assert.equal(abren('/catalogos'), 'administrador gerencia comercial logistica produccion');
  assert.equal(abren('/catalogos?pestana=conductores'), 'administrador gerencia logistica produccion');
  assert.equal(abren('/catalogos/cuentas-bancarias'), 'administrador');
  assert.equal(abren(`/pedidos/${ID}`), 'administrador gerencia tesoreria comercial logistica almacen produccion');
  assert.equal(abren(`/pedidos/cotizaciones/${ID}/editar`), 'administrador gerencia comercial');
});
test('el cargo del ERP abre lo suyo', () => {
  assert.ok(puedeAbrir('/catalogos/cuentas-bancarias', permisosDe(['tesoreria'], [], 'contadora')));
  assert.ok(puedeAbrir(`/misiones/${ID}`, permisosDe(['almacen'], [], 'despacho')));
  assert.ok(puedeAbrir('/reportes/cartera', permisosDe(['tesoreria'], [], 'jefe_adm_financiero')));
});
test('el menú no ofrece una pantalla que luego se niega', () => {
  for (const cargo of [null, 'gerente_general', 'jefe_adm_financiero', 'auxiliar_adm', 'contadora', 'despacho', 'comercial']) for (const p of PERFILES) {
    const permisos = permisosDe([p], [], cargo);
    const negadas = pantallasPara(permisos).flatMap((g) => g.enlaces.map((e) => e.href)).filter((h) => !puedeAbrir(h, permisos));
    assert.deepEqual(negadas, [], `${p} · ${cargo ?? 'sin cargo'}`);
  }
});

const PANEL = join(import.meta.dirname, '../src/app/(panel)');
const rutas = (dir: string): string[] => readdirSync(dir, { withFileTypes: true })
  .flatMap((e) => (e.isDirectory() ? rutas(join(dir, e.name)) : e.name === 'route.ts' ? [join(dir, e.name)] : []));

test('toda descarga comprueba el perfil: con su regla o por sí misma', () => {
  const sinControl = rutas(PANEL).filter((f) => readFileSync(f, 'utf8').includes('descarga(generar)')).filter((f) => {
    const ruta = f.slice(PANEL.length, -'/route.ts'.length).replace(/\[[^\]]+\]/g, ID);
    return !descargaControlada(ruta) && !/consultarPermisos|status: 403|'42501' \? 403/.test(readFileSync(f, 'utf8'));
  }).map((f) => f.slice(PANEL.length));
  assert.deepEqual(sinControl, []);
});
test('el acceso administrativo autorizado se conserva en todas las pantallas y descargas', () => {
  const todas = readdirSync(PANEL, { recursive: true, encoding: 'utf8' }).filter((f) => /(^|\/)(page\.tsx|route\.ts)$/.test(f))
    .map((f) => `/${f.replace(/\/?(page\.tsx|route\.ts)$/, '').replace(/\[[^\]]+\]/g, ID)}`);
  assert.ok(todas.length > 150);
  for (const p of [permisosDe(['administrador']), permisosDe(['logistica'], [], 'gerente_general')]) assert.deepEqual(todas.filter((r) => !puedeAbrir(r, p)), []);
});
test('la tableta y portería no descargan reportes; el comercial no descarga misiones ni lotes', () => {
  for (const r of ['/reportes/exportar', '/cumplimiento/exportar', '/lotes/exportar', '/produccion/exportar', '/tipo-cambio/exportar']) {
    assert.equal(puedeAbrir(r, permisosDe(['planta' as Perfil])), false, r);
    assert.equal(puedeAbrir(r, permisosDe(['porteria' as Perfil])), false, r);
    assert.equal(puedeAbrir(r, permisosDe(['comercio_exterior'])), false, r);
  }
  assert.equal(abren('/misiones/exportar'), 'administrador gerencia logistica');
  assert.equal(abren('/lotes/resumen/pdf'), 'administrador gerencia almacen produccion');
  assert.equal(abren('/reportes/alarmas/pdf'), 'administrador gerencia');
  assert.equal(abren('/tipo-cambio/exportar'), 'administrador gerencia tesoreria');
});
test('la apertura con HEAD no toca el registro de documentos', () => {
  const t = readFileSync(join(import.meta.dirname, '../src/app/documentos/[id]/route.ts'), 'utf8');
  const cuerpo = t.slice(t.indexOf('export function HEAD'), t.indexOf('/**\n * Abre un documento'));
  assert.ok(cuerpo.includes('status: 200') && !cuerpo.includes('rpc('));
});

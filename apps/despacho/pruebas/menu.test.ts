import test from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { barraPara, buscarEnlaces, gruposBuscador, gruposPara, modulosPara, pantallasPara, ubicacionDe } from '../src/lib/menu.ts';
import * as anterior from '../src/lib/menuAnterior.ts';
import { permisosDe, type Modulo, type Perfil } from '../src/lib/perfiles.ts';

const PERFILES: Perfil[] = ['administrador', 'gerencia', 'logistica', 'comercial', 'produccion', 'almacen', 'tesoreria'];
const CARGOS = [null, 'gerente_general', 'jefe_adm_financiero', 'auxiliar_adm', 'contadora', 'despacho', 'comercial'];
const casos = PERFILES.flatMap((p) => CARGOS.map((c) => ({ nombre: `${p} · ${c ?? 'sin cargo'}`, permisos: permisosDe([p], [], c) })));
const rutas = (g: { enlaces: { href: string }[] }[]) => [...new Set(g.flatMap((x) => x.enlaces.map((e) => e.href)))].sort();
/** Pantallas nuevas de F1 (el resto de las rutas ya existía). */
const NUEVAS = ['/erp/cobros/por-facturar', '/erp/cobros/anticipos', '/erp/cobros/credito', '/erp/tesoreria/cobros', '/erp/informes', '/erp/cargos', '/erp/consolidado', '/erp/apertura', '/erp/documento', '/erp/prevision', '/erp/prestamos', '/erp/cuadre'];

test('diez módulos: Calidad aparte de Almacenes, en el orden aprobado', () => {
  assert.deepEqual(modulosPara(permisosDe(['administrador'], [], 'gerente_general')).map((g) => g.titulo), ['Inicio', 'Comercial y Ventas', 'Planificación', 'Compras y Acopio',
    'Planta y Producción', 'Calidad', 'Almacenes', 'Logística, Despacho y Rastreo', 'Finanzas', 'Informes y Administración']);
});
test('Finanzas: nueve entradas, en el orden aprobado', () => {
  const f = modulosPara(permisosDe(['administrador'], [], 'gerente_general')).find((g) => g.titulo === 'Finanzas')!;
  assert.deepEqual(f.enlaces.map((e) => e.texto), ['Resumen financiero', 'Cuentas por cobrar', 'Cuentas por pagar', 'Tesorería', 'Contabilidad', 'Costos y presupuestos',
    'Informes financieros', 'Aprobaciones', 'Configuración financiera']);
});
const NUEVE = ['Resumen financiero', 'Cuentas por cobrar', 'Cuentas por pagar', 'Tesorería', 'Contabilidad', 'Costos y presupuestos', 'Informes financieros', 'Aprobaciones', 'Configuración financiera'];
const finanzasDe = (p: ReturnType<typeof permisosDe>) => modulosPara(p).find((g) => g.titulo === 'Finanzas')?.enlaces ?? [];
test('Finanzas por perfil: cada entrada que falta responde a un permiso', () => {
  // Las pantallas del ERP piden un cargo asignado. Costos y presupuestos: solo Administrador y Gerencia. Aprobaciones: quien firma (Gerente General y Jefatura administrativa financiera).
  for (const [perfil, cargo, faltan] of [
    ['administrador', 'gerente_general', []], ['gerencia', 'gerente_general', []], ['gerencia', null, NUEVE.filter((e) => e !== 'Costos y presupuestos' && e !== 'Informes financieros')],
    ['tesoreria', 'jefe_adm_financiero', ['Costos y presupuestos']], ['tesoreria', 'contadora', ['Costos y presupuestos', 'Aprobaciones']], ['tesoreria', 'auxiliar_adm', ['Costos y presupuestos', 'Aprobaciones']],
    ['comercial', 'comercial', NUEVE], ['logistica', null, NUEVE], ['produccion', null, NUEVE], ['almacen', null, NUEVE],
  ] as const) {
    const tiene = finanzasDe(permisosDe([perfil], [], cargo)).map((e) => e.texto);
    assert.deepEqual(NUEVE.filter((e) => !tiene.includes(e)), [...faltan], `${perfil} · ${cargo}`);
  }
});
test('F2 y F7: con plantas asignadas quedan solo las pantallas que filtran por planta', () => {
  const p = permisosDe(['tesoreria'], [], null, true);
  const erp = pantallasPara(p).flatMap((g) => g.enlaces.map((e) => e.href)).filter((h) => /^\/(erp|cobranzas|tesoreria|acopio\/cuentas|precios|catalogos\/cuentas)/.test(h));
  assert.deepEqual([...new Set(erp)].sort(), ['/erp/apertura', '/erp/consolidado', '/erp/cuadre', '/erp/prestamos', '/erp/prevision', '/erp/terceros']);
  const g = modulosPara(permisosDe(['administrador'], [], 'gerente_general'));
  for (const [r, e] of [['/erp/apertura', 'Configuración financiera'], ['/erp/documento', 'Configuración financiera'], ['/erp/consolidado', 'Resumen financiero']] as const) assert.equal(ubicacionDe(r, g)?.entrada.texto, e, r);
});
test('nadie pierde una pantalla: todo lo que mostraba el menú anterior sigue en el nuevo', () => {
  for (const { nombre, permisos } of casos) {
    const nuevas = new Set(rutas(gruposBuscador(permisos)));
    const faltan = rutas(anterior.gruposBuscador(permisos)).filter((h) => !nuevas.has(h));
    assert.deepEqual(faltan, [], nombre);
  }
});
test('cada enlace del menú abre una pantalla que existe', () => {
  const base = new URL('../src/app/', import.meta.url).pathname;
  for (const h of new Set(casos.flatMap(({ permisos }) => rutas(pantallasPara(permisos))))) {
    assert.ok(existsSync(`${base}(iot)${h}/page.tsx`) || existsSync(`${base}(panel)${h === '/' ? '' : h}/page.tsx`) || existsSync(`${base}${h.slice(1)}/page.tsx`), h);
  }
  for (const h of NUEVAS) assert.ok(existsSync(`${base}(panel)${h}/page.tsx`), h);
});
test('una pantalla tiene un solo módulo y una sola entrada', () => {
  for (const { nombre, permisos } of casos) {
    const todas = modulosPara(permisos).flatMap((g) => g.enlaces.map((e) => e.href));
    assert.equal(new Set(todas).size, todas.length, nombre);
  }
});
test('las pantallas separadas de Finanzas quedan en el módulo que las opera', () => {
  const g = modulosPara(permisosDe(['administrador'], [], 'gerente_general'));
  const modulo = (r: string) => ubicacionDe(r, g)?.grupo.titulo;
  for (const [r, m] of [['/erp/ventas', 'Comercial y Ventas'], ['/erp/ventas-locales', 'Comercial y Ventas'], ['/erp/compras', 'Compras y Acopio'], ['/erp/compras/abc', 'Compras y Acopio'], ['/erp/soya', 'Compras y Acopio'],
    ['/erp/fletes', 'Logística, Despacho y Rastreo'], ['/erp/estiba', 'Logística, Despacho y Rastreo'], ['/erp/despacho', 'Logística, Despacho y Rastreo'], ['/porteria', 'Logística, Despacho y Rastreo'],
    ['/precios/costo-cierre', 'Finanzas'], ['/acopio/cuentas', 'Finanzas'], ['/acopio/cuentas/abc', 'Finanzas'], ['/erp/cobros', 'Finanzas'], ['/erp', 'Finanzas'], ['/erp/proveedores/abc', 'Finanzas']] as const) assert.equal(modulo(r), m, r);
  assert.equal(ubicacionDe('/erp/proveedores/abc', g)?.entrada.texto, 'Cuentas por pagar');
  assert.equal(ubicacionDe('/erp/tesoreria/cobros', g)?.entrada.texto, 'Tesorería');
  assert.equal(ubicacionDe('/erp/ventas-locales/caja', g)?.entrada.texto, 'Tesorería');
});
test('planta sin ERP: Finanzas muestra solo las cuentas de productores', () => {
  const apagados: Modulo[] = ['erp', 'plan_produccion', 'sensores', 'inteligencia_mercado'];
  const p = permisosDe(['administrador'], apagados, null);
  const f = modulosPara(p).find((g) => g.titulo === 'Finanzas')!;
  assert.ok(f.enlaces.some((e) => e.href === '/acopio/cuentas'));
  assert.ok(!pantallasPara(p).flatMap((g) => g.enlaces).some((e) => e.href.startsWith('/erp')), 'sin rutas del ERP');
  assert.ok(!modulosPara(p).some((g) => g.titulo === 'Planificación'));
});
test('la tableta de planta y Portería conservan su menú propio', () => {
  assert.deepEqual(rutas(gruposPara(permisosDe(['planta'], [], null))), ['/planta', '/planta/envasar-silo']);
  assert.deepEqual(rutas(gruposPara(permisosDe(['porteria'], [], null))), ['/porteria']);
});
test('Comercio Exterior solo ve Expedientes, aunque el módulo esté apagado o le den un cargo', () => {
  for (const p of [permisosDe(['comercio_exterior'], [], null), permisosDe(['comercio_exterior'], ['gestion_documental'], null), permisosDe(['comercio_exterior'], [], 'contadora')]) {
    for (const g of [gruposPara(p), pantallasPara(p)]) assert.deepEqual([...new Set(rutas(g))], ['/expedientes', '/expedientes/corporativos']);
    assert.deepEqual(barraPara(p).map((e) => e.href), ['/expedientes', '/expedientes/corporativos']);
  }
  const p = permisosDe(['comercio_exterior']); const claves = Object.entries(p).filter(([, v]) => v === true).map(([k]) => k);
  assert.deepEqual(claves, ['soloComex'], 'no enciende ningún otro permiso del panel');
  assert.equal(permisosDe(['comercio_exterior', 'comercial']).soloComex, false);
});
test('celular: hasta cuatro accesos, sin repetir y siempre visibles para ese usuario', () => {
  for (const { nombre, permisos } of casos) {
    const b = barraPara(permisos).map((e) => e.href);
    assert.ok(b.length > 0 && b.length <= 4, `${nombre}: ${b.length}`);
    assert.equal(new Set(b).size, b.length, nombre);
    const suyas = new Set(rutas(pantallasPara(permisos)));
    for (const h of b) assert.ok(suyas.has(h), `${nombre}: ${h}`);
  }
});
test('Calidad: el menú la muestra a quien registra lotes y controles, también a Logística', () => {
  const de = (perfil: Perfil) => pantallasPara(permisosDe([perfil], [], null)).flatMap((g) => g.enlaces.map((e) => e.href)).filter((h) => h.startsWith('/calidad/'));
  for (const p of ['logistica', 'almacen', 'produccion'] as const) assert.deepEqual([...new Set(de(p))].sort(), ['/calidad/fichas', '/calidad/historial', '/calidad/laboratorio', '/calidad/proceso', '/calidad/recepcion', '/calidad/terminado'], p);
  for (const p of ['comercial', 'tesoreria'] as const) assert.deepEqual(de(p), [], p);
});
test('Controles de producción: última entrada de Planta y Producción, con el permiso de su pantalla', () => {
  const planta = (p: ReturnType<typeof permisosDe>) => modulosPara(p).find((g) => g.titulo === 'Planta y Producción')?.enlaces ?? [];
  assert.deepEqual(planta(permisosDe(['administrador'])).map((e) => e.texto), ['Operación de turno', 'Turnos', 'Por aprobar', 'Monitoreo', 'Fórmulas e ingredientes',
    'Silos', 'Confiabilidad', 'Envasado', 'Balance', 'Mantenimiento', 'Controles de producción']);
  // La página devuelve a Turnos a quien no opera la planta: si cambia esa regla, el menú debe cambiar con ella.
  assert.match(readFileSync(new URL('../src/app/(panel)/produccion/controles/page.tsx', import.meta.url), 'utf8'), /if \(!permisos\.operaPlanta\) redirect\(/);
  for (const { nombre, permisos } of casos) assert.equal(rutas(gruposBuscador(permisos)).includes('/produccion/controles'), permisos.operaPlanta, nombre);
  const ve = PERFILES.filter((x) => planta(permisosDe([x])).some((e) => e.href === '/produccion/controles'));
  assert.deepEqual(ve, ['administrador', 'produccion']);
  assert.ok(!planta(permisosDe(['administrador'], ['planta'])).some((e) => e.href === '/produccion/controles'), 'sin el módulo de planta no se muestra');
});
test('Controles de producción: se encuentra con Ctrl K y queda marcada solo ella', () => {
  const p = permisosDe(['produccion']);
  for (const q of ['controles', 'configuración', 'producción', 'calidad', 'rojo fenol', 'extrusoras', 'permisos']) assert.ok(buscarEnlaces(gruposBuscador(p), q).some((e) => e.href === '/produccion/controles'), q);
  assert.equal(ubicacionDe('/produccion/controles', modulosPara(p))?.entrada.texto, 'Controles de producción');
  assert.equal(ubicacionDe('/produccion/operacion/controles', modulosPara(p))?.entrada.texto, 'Turnos');
});

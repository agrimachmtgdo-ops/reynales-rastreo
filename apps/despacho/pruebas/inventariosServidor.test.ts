/** Integración de 01.03-A: arma Inventarios y Calidad y su comprobación de acceso como el servidor, con una base inventada. Prueba permisos, conteo a ciegas y fallas parciales por la ruta real, no por un botón. */
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import test from 'node:test';
import { fileURLToPath } from 'node:url';

interface Salida { leidas: string[]; errores: string[]; contenido: string; estado: number; cache: string }
const abrir = (caso: object) => new Promise<Salida>((listo, mal) => {
  const p = spawn(process.execPath, ['--conditions=react-server', '--no-warnings', fileURLToPath(new URL('./abrirInventarios.mjs', import.meta.url))]); let o = '', e = '';
  p.stdout.on('data', (x) => { o += x; }); p.stderr.on('data', (x) => { e += x; }); p.on('close', (c) => (c ? mal(new Error(e)) : listo(JSON.parse(o) as Salida))); p.stdin.end(JSON.stringify(caso));
});
const SALDOS = ['lotes_producidos', 'movimientos_lote', 'exi_existencias', 'exi_compromisos', 'confiabilidad_planta', 'recepciones_planta', 'conteos_silo', 'costos_cierre'], sinSaldos = (s: Salida, que: string) => { assert.deepEqual(s.leidas.filter((x) => SALDOS.includes(x)), [], `${que}: el servidor no lee saldos`); assert.doesNotMatch(s.contenido, /EJ-[A-Z]|"fichas"|"productos"|saldo_kg/, `${que}: no viaja ningún saldo`); };

test('Gerencia recibe la instantánea completa y la comprobación de acceso no lleva datos', async () => {
  const [s, v] = await Promise.all([abrir({}), abrir({ que: 'vigente' })]); assert.deepEqual(s.errores, []);
  for (const x of ['"fichas"', '"insumos"', '"valor"', 'Harina integral de soya extrusada', 'Proveedor de ejemplo', 'EJ-MP1', '"pendientes":[]']) assert.ok(s.contenido.includes(x), `falta ${x}`);
  assert.deepEqual([v.estado, v.contenido, v.cache], [204, '', 'no-store']); assert.deepEqual(v.leidas.filter((x) => SALDOS.includes(x)), []);
});
test('Con otro perfil, fuera del piloto o con el panel apagado, la dirección directa no lee ni devuelve saldos', async () => {
  const casos = [{ perfil: 'comercial', cargo: null }, { perfil: 'produccion', cargo: null }, { perfil: 'almacen', cargo: null }, { perfil: 'produccion', cargo: 'jefe_calidad' }, { fuera: true }, { apagado: true }];
  await Promise.all(casos.map(async (c) => { const [s, v] = await Promise.all([abrir(c), abrir({ ...c, que: 'vigente' })]), que = JSON.stringify(c); sinSaldos(s, que); assert.match(s.errores.join(), /NEXT_REDIRECT/, `${que}: vuelve al inicio de siempre`); assert.equal(v.estado, 403, que); }));
});
test('Con un conteo a ciegas abierto, o sin saber si lo hay, ni Gerencia recibe saldos si también puede contar', async () => {
  await Promise.all([{ conteo: true }, { sinRespuesta: ['existencias_silos_harina'] }].map(async (c) => {
    const [s, v] = await Promise.all([abrir(c), abrir({ ...c, que: 'vigente' })]), que = JSON.stringify(c); assert.doesNotMatch(s.contenido, /EJ-[A-Z]|"fichas"|"productos"/, que); assert.ok(!s.leidas.includes('lotes_producidos') && !s.leidas.includes('movimientos_lote') && !s.leidas.includes('recepciones_planta'), `${que}: no se leen los lotes`); assert.equal(v.estado, 403, `${que}: se retira también lo que estaba congelado`);
  }));
});
test('Una fuente que falla queda sin dato y se nombra; las demás se muestran', async () => {
  const de: [string, string][] = [['exi_compromisos', 'Pedidos'], ['confiabilidad_planta', 'Controles físicos'], ['analisis_lote', 'Calidad'], ['recepciones_planta', 'Recepciones y proveedores'], ['lineas_planta', 'Líneas de producción'], ['costos_cierre', 'Costos'], ['exi_reservas_lista', 'Reservas de insumos']];
  await Promise.all(de.map(async ([fuente, nombre]) => { const s = await abrir({ sinRespuesta: [fuente] }); assert.deepEqual(s.errores, [], fuente); assert.ok(s.contenido.includes('EJ-MP1'), `${fuente}: lo demás se ve`); assert.match(s.contenido, new RegExp(`"pendientes":\\[[^\\]]*"${nombre}"`), `${fuente}: se nombra`); }));
  const sin = await abrir({ sinRespuesta: ['lotes_producidos'] }); assert.deepEqual(sin.errores, []); assert.doesNotMatch(sin.contenido, /"fichas"/, 'sin lotes no hay instantánea: no se muestra un total en cero');
});
test('Terminados lee lo suyo con el mismo permiso y la misma protección del conteo que el Resumen', async () => {
  const caso = { acceso: 'terminados' }, [s, otro, ciego, sin] = await Promise.all([abrir(caso), abrir({ ...caso, perfil: 'comercial', cargo: null }), abrir({ ...caso, conteo: true }), abrir({ ...caso, sinRespuesta: ['exi_compromisos'] })]);
  assert.deepEqual(s.errores, []); assert.ok(s.contenido.includes('"filas"') && s.contenido.includes('Harina integral de soya extrusada')); assert.ok(!s.contenido.includes('EJ-MP1'), 'no viaja materia prima'); assert.ok(!s.leidas.includes('costos_cierre'), 'no lee costos');
  sinSaldos(otro, 'otro perfil'); assert.doesNotMatch(ciego.contenido, /EJ-[A-Z]|"fichas"|"filas"/); assert.ok(!ciego.leidas.includes('lotes_producidos'));
  assert.deepEqual(sin.errores, []); assert.match(sin.contenido, /"validar":true/); assert.match(sin.contenido, /No se pudieron leer los pedidos/, 'sin pedidos nada se da por libre');
});
test('El Excel de Terminados pide el mismo permiso y no entrega nada durante el conteo a ciegas', async () => {
  const caso = { que: 'excel' }, [s, uno, otro, ciego, duda] = await Promise.all([abrir(caso), abrir({ ...caso, con: '?producto=no-existe' }), abrir({ ...caso, perfil: 'comercial', cargo: null }), abrir({ ...caso, conteo: true }), abrir({ ...caso, sinRespuesta: ['existencias_silos_harina'] })]);
  assert.deepEqual([s.estado, s.contenido, s.cache], [200, 'PK', 'no-store']); assert.equal(uno.estado, 404); assert.equal(otro.estado, 403); sinSaldos(otro, 'otro perfil');
  for (const x of [ciego, duda]) { assert.equal(x.estado, 403); assert.doesNotMatch(x.contenido, /\d/); assert.ok(!x.leidas.includes('lotes_producidos') && !x.leidas.includes('movimientos_lote')); }
});
test('Materiales: el mismo permiso y la misma protección del conteo; una lista que su cargo no ve no se lee como vacía', async () => {
  const caso = { acceso: 'materiales' }, PROPIAS = ['ordenes_compra', 'eventos_turno', 'arribos_mp_programados', 'erp_lotes_soya', 'big_bags_subproducto', 'his_ext_conciliacion'], [s, otro, ciego, duda, sinCargo, v] = await Promise.all([abrir(caso), abrir({ ...caso, perfil: 'almacen', cargo: null }), abrir({ ...caso, conteo: true }), abrir({ ...caso, sinRespuesta: ['existencias_silos_harina'] }), abrir({ ...caso, sinTesoreria: true }), abrir({ ...caso, conteo: true, que: 'vigente' })]);
  assert.deepEqual(s.errores, []); for (const x of ['"asuntos"', '"ventanas"', 'EJ-MP1', 'OC-EJ-9']) assert.ok(s.contenido.includes(x), `falta ${x}`); assert.ok(!s.contenido.includes('"clase":"terminado"')); assert.doesNotMatch(s.contenido, /"sinLeer":\[[^\]]*"Órdenes de compra"/);
  sinSaldos(otro, 'otro perfil'); for (const [c, que] of [[ciego, 'conteo a ciegas'], [duda, 'sin saber si hay conteo']] as const) { assert.doesNotMatch(c.contenido, /EJ-[A-Z]|"lotes":\[\{|"asuntos"/, que); assert.deepEqual(c.leidas.filter((x) => [...PROPIAS, 'lotes_producidos', 'movimientos_lote', 'recepciones_planta'].includes(x)), [], que); } assert.equal(v.estado, 403, 'lo que estaba en pantalla se retira');
  assert.ok(!sinCargo.leidas.includes('ordenes_compra')); assert.match(sinCargo.contenido, /"sinLeer":\[[^\]]*"Órdenes de compra"/, 'sin permiso se dice que no se leyó');
});
test('Materiales: cada fuente que falla se nombra y lo demás se ve', async () => {
  const de: [string, string][] = [['turnos_planta', 'Producción por turno'], ['arribos_mp_programados', 'Arribos programados'], ['oc_recepciones', 'Órdenes de compra'], ['recepciones_planta', 'Recepciones'], ['parametros_analisis', 'Resultados de laboratorio'], ['erp_lotes_soya', 'Precios de compra'], ['motivos_planta', 'Conciliación del extraído']];
  await Promise.all(de.map(async ([fuente, nombre]) => { const s = await abrir({ acceso: 'materiales', sinRespuesta: [fuente] }); assert.deepEqual(s.errores, [], fuente); assert.ok(s.contenido.includes('EJ-MP1'), fuente); assert.match(s.contenido, new RegExp(`"sinLeer":\\[[^\\]]*"${nombre}"`), fuente); }));
  const [sinConsumo, sinLotes] = await Promise.all([abrir({ acceso: 'materiales', sinRespuesta: ['movimientos_lote'] }), abrir({ acceso: 'materiales', sinRespuesta: ['lotes_producidos'] })]); assert.match(sinConsumo.contenido, /"sinLeer":\[[^\]]*"Consumos"/); assert.doesNotMatch(sinLotes.contenido, /"asuntos"/, 'sin lotes no se muestra un total en cero');
});

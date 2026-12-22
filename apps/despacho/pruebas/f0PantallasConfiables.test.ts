import fs from 'node:fs';
import path from 'node:path';
import { formatoHora } from '../src/lib/tipos.ts';
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { agruparAlarmas, esperaGerencia, type Alarma } from '../src/lib/alarmas.ts';
import { faltaMigracion, mensajeLectura } from '../src/lib/errores.ts';
import { avisoCobertura, origenFactura } from '../src/lib/erp.ts';
import { paginaEventos } from '../src/lib/eventosMision.ts';
import { anotarFuentes, textoFallas } from '../src/lib/fuentesTablero.ts';
import { todasLasFilas } from '../src/lib/paginar.ts';
import { viajesPorDia } from '../src/lib/pedidos.ts';
import { estadoFuente, seLeyo, textoFuente } from '../src/lib/porteria.ts';
import { conBloqueos } from '../src/lib/desvios.ts';

// Plan Maestro 1.0 · F0-A: pantallas confiables. El código T.. es la prueba del plan que cubre cada caso.

const alarma = (i: number, estado: Alarma['estado'], nivel: Alarma['nivel'], tipo = 'x') => ({ id: String(i), estado, nivel, tipo }) as Alarma;

test('T03 · con 501 alarmas se cuentan las 501 (sin tope de 500 ni de 1.000 por página)', async () => {
  for (const total of [501, 1000, 2350]) {
    const base = Array.from({ length: total }, (_, i) => alarma(i, 'abierta', 'escalada'));
    const { filas, error } = await todasLasFilas<Alarma>((d, h) => Promise.resolve({ data: base.slice(d, h + 1), error: null }));
    assert.equal(error, undefined);
    assert.equal(agruparAlarmas(filas).abiertas.length, total);
    assert.equal(new Set(filas.map((a) => a.id)).size, total);
  }
});

test('T03 · tarjetas, pestaña y lista suman lo mismo; en atención y resumen van aparte', () => {
  const vivas = [
    ...Array.from({ length: 4 }, (_, i) => alarma(i, 'abierta', 'urgente')), ...Array.from({ length: 12 }, (_, i) => alarma(10 + i, 'abierta', 'decidir')),
    ...Array.from({ length: 32 }, (_, i) => alarma(30 + i, 'abierta', 'escalada')), ...Array.from({ length: 10 }, (_, i) => alarma(70 + i, 'abierta', 'escalada', 'whatsapp_escalada')),
    ...Array.from({ length: 13 }, (_, i) => alarma(90 + i, 'abierta', 'resumen')), alarma(200, 'en_atencion', 'urgente'), alarma(201, 'pospuesta', 'decidir'),
  ];
  const g = agruparAlarmas(vivas);
  assert.equal(g.abiertas.length, 58); // los chats de WhatsApp también esperan: antes la cabecera decía 48 y la página 58
  assert.equal(Object.values(g.porNivel).reduce((a, b) => a + b, 0), g.abiertas.length);
  assert.deepEqual([g.porNivel.urgente, g.porNivel.decidir, g.porNivel.escalada, g.enAtencion.length, g.pospuestas.length, g.deResumen.length], [4, 12, 42, 1, 1, 13]);
  assert.equal(esperaGerencia(alarma(1, 'en_atencion', 'urgente')), false);
});

test('una página que falla a mitad de lectura informa el error con su código', async () => {
  const r = await todasLasFilas((d) => Promise.resolve(d === 0 ? { data: Array(1000).fill(1), error: null } : { data: null, error: { message: 'corte', code: '57014' } }));
  assert.match(r.error ?? '', /código E-\w{5}/);
  assert.doesNotMatch(r.error ?? '', /corte/);
  assert.equal(r.codigo, '57014');
});

test('«falta una actualización» solo cuando la base lo dice; un corte o un permiso no', () => {
  assert.equal(faltaMigracion({ code: 'PGRST202' }), true);
  assert.equal(faltaMigracion({ code: '57014' }), false);
  assert.equal(faltaMigracion(null), false);
  assert.match(mensajeLectura('la lista de pedidos', { code: '42P01', message: 'relation "pedidos" does not exist' }), /todavía no está habilitada/);
  // Antes, cualquier error que nombrara la tabla «pedidos» salía como migración sin aplicar.
  assert.match(mensajeLectura('la lista de pedidos', { code: '57014', message: 'canceling statement on pedidos' }), /No se pudo leer la lista de pedidos/);
  assert.match(mensajeLectura('la lista de pedidos', { code: '42501', message: 'permission denied for table pedidos' }), /No tiene permiso/);
});

test('T04 · Portería: «sin cargas» y «consulta fallida» no se confunden', () => {
  assert.equal(estadoFuente(null, 3), 'con_datos');
  assert.equal(estadoFuente(null, 0), 'sin_cargas');
  assert.equal(estadoFuente({ code: '57014' }, 0), 'falla');
  assert.equal(estadoFuente({}, 0), 'falla');
  assert.equal(estadoFuente({ code: 'PGRST202' }, 0), 'no_habilitada');
  assert.deepEqual((['con_datos', 'sin_cargas', 'falla', 'no_habilitada'] as const).map(seLeyo), [true, true, false, false]);
  assert.equal(textoFuente('falla', '08:15'), 'Consulta fallida 08:15');
});

test('T05 · 412 t en 14 días son 16 viajes por día, no 15', () => {
  const dias = [120, 0, 174, 0, 0, 60, 0, 29, 29, 0, 0, 0, 0, 0]; // caso del plan (21, 23, 26, 28 y 29 de diciembre)
  assert.equal(dias.reduce((a, b) => a + b, 0), 412);
  assert.equal(Math.ceil(412 / 29), 15);
  assert.equal(viajesPorDia(dias), 16);
  assert.equal(viajesPorDia([29, 0, 29]), 2);
  assert.equal(viajesPorDia([0.1 + 0.2 + 28.7]), 1); // sin camión de más por redondeo
  assert.equal(viajesPorDia([]), 0);
});

test('T13 · historial paginado: la página siempre existe', () => {
  assert.deepEqual(paginaEventos(undefined, 177), { pagina: 1, paginas: 4, desde: 0, hasta: 49 });
  assert.deepEqual(paginaEventos('4', 177), { pagina: 4, paginas: 4, desde: 150, hasta: 199 });
  assert.equal(paginaEventos('99', 177).pagina, 4);
  assert.equal(paginaEventos('abc', 177).pagina, 1);
  assert.equal(paginaEventos('-3', 0).paginas, 1);
});

test('T15 · Tablero: la fuente que falla se nombra con la hora de su último dato', () => {
  const t0 = '2026-12-22T12:00:00Z'; const t1 = '2026-12-22T12:05:00Z';
  const inicio = anotarFuentes({}, { bloqueos: true, llegada: false }, t0);
  assert.equal(textoFallas(inicio, (x) => x), 'la llegada estimada (sin dato)');
  const luego = anotarFuentes(inicio, { bloqueos: false, llegada: true }, t1);
  assert.equal(textoFallas(luego, (x) => x), `los bloqueos de ruta (último dato ${t0})`);
  assert.equal(textoFallas(anotarFuentes(luego, { bloqueos: true }, t1), (x) => x), null);
});

test('T15 · si falla la lectura de bloqueos, el camión conserva su bloqueo', async () => {
  const base = (r: unknown) => ({ from: () => ({ select: () => ({ not: () => Promise.resolve(r) }) }) }) as never;
  const falla = await conBloqueos(base({ data: null, error: { message: 'corte' } }), [{ id: 'a' }, { id: 'b' }], [{ id: 'a', bloqueo_id: 'B1' }]);
  assert.equal(falla.falla, true);
  assert.deepEqual(falla.filas.map((x) => (x as { bloqueo_id?: string | null }).bloqueo_id), ['B1', null]);
  const bien = await conBloqueos(base({ data: [], error: null }), [{ id: 'a' }], [{ id: 'a', bloqueo_id: 'B1' }]);
  assert.deepEqual([bien.falla, (bien.filas[0] as { bloqueo_id?: string | null }).bloqueo_id], [false, null]);
});

test('una nota de venta local no se rotula «Saldo inicial»', () => {
  assert.equal(origenFactura({ venta_numero: null, tipo: 'venta_local' }), 'Venta local');
  assert.equal(origenFactura({ venta_numero: null, tipo: 'saldo_inicial' }), 'Saldo inicial');
  assert.equal(origenFactura({ venta_numero: 12, tipo: 'exportacion' }), 'V-12');
  assert.equal(origenFactura({ venta_numero: null, tipo: null }), 'Origen por verificar');
});

test('A14 · una cuenta en cero sin apertura ni extracto se avisa como cobertura incompleta', () => {
  const c = (id: string, clase: string, estado: string | null, activa = true) => ({ id, clase, activa, saldo_inicial_estado: estado }) as Parameters<typeof avisoCobertura>[0][number];
  assert.match(avisoCobertura([c('a', 'banco', null)], new Set())!, /1 de 1 cuenta sin saldo inicial aprobado; 1 banco sin conciliar/);
  assert.match(avisoCobertura([c('a', 'banco', 'registrado'), c('b', 'caja', 'aprobado')], new Set(['a']))!, /1 de 2 cuentas sin saldo/);
  assert.match(avisoCobertura([], new Set())!, /todavía no hay cuentas/);
  assert.match(avisoCobertura([c('b', 'caja', 'aprobado')], null)!, /no se pudieron leer las conciliaciones/);
  assert.equal(avisoCobertura([c('a', 'banco', 'aprobado'), c('b', 'caja', 'aprobado'), c('z', 'banco', null, false)], new Set(['a'])), null);
});

test('las fechas visibles llevan día, mes y año de cuatro cifras, en hora de Bolivia', () => {
  assert.equal(formatoHora('2026-12-22T02:11:00Z'), '21/12/2026 22:11');
  const src = path.resolve(import.meta.dirname, '../src');
  const cortas = (fs.readdirSync(src, { recursive: true }) as string[]).filter((f) => /\.tsx?$/.test(f))
    .filter((f) => /dateStyle:|year: '2-digit'/.test(fs.readFileSync(path.join(src, f), 'utf8')));
  assert.deepEqual(cortas, [], 'use fechaBo o fechaHoraBo de lib/fechas');
});

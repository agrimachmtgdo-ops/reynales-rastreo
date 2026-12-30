import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

// «Cotizado frente a lista», la lista de precios y las cotizaciones aprobadas con más filas de las que la base entrega por consulta
// (1.000). Se abren igual que el servidor, con datos ficticios. La fila que importa va al final.
const uuid = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
type Tabla = { tabla: string; si?: string[]; datos: unknown; fallaDesde?: number };
function abrir(pagina: string, parametros: Record<string, string>, tablas: Tabla[], funciones: Record<string, unknown> = {}): { contenido: string; estado: number; texto: string } {
  const r = spawnSync(process.execPath, ['--conditions=react-server', '--no-warnings', fileURLToPath(new URL('./abrirPagina.mjs', import.meta.url))], {
    encoding: 'utf8', timeout: 120_000, maxBuffer: 200_000_000, input: JSON.stringify({ pagina, parametros, tablas, funciones: { perfiles_actuales: ['administrador'], ...funciones } }),
  });
  assert.equal(r.status, 0, r.stderr);
  const s = JSON.parse(r.stdout) as { errores?: string[]; contenido?: string; estado?: number; cuerpo?: string };
  assert.deepEqual(s.errores ?? [], []);
  return { contenido: s.contenido ?? '', estado: s.estado ?? 0, texto: s.cuerpo ? Buffer.from(s.cuerpo, 'base64').toString('utf8') : '' };
}

const COTIZADO = '(panel)/precios/cotizado/page.tsx', EXCEL = '(panel)/precios/cotizado/exportar/route.ts';
const N = 2345;
const cotizaciones = Array.from({ length: N }, (_, i) => ({
  id: uuid(i + 1), estado: i % 2 ? 'enviada' : 'aprobada', incoterm: 'FCA', lugar_id: null, moneda: 'USD', comercial_id: uuid(800_001), emitida_en: '2026-11-10T15:00:00Z',
  lineas: [{ id: uuid(100_000 + i), orden: 1, producto_id: uuid(700_000 + N), presentacion: null, toneladas: 10, tolerancia_pct: 0, precio_base: 100, precio_piso: null, ficha_id: null, pedido_id: null, descuentos: [] }],
}));
// El precio y el producto cotizados son los últimos de más de 2.000.
const precios = Array.from({ length: N }, (_, i) => ({ id: uuid(600_001 + i), producto_id: uuid(700_001 + i), incoterm: 'FCA', lugar_id: null, precio_lista: 125, precio_piso: 90, vigente_desde: '2026-01-01', vigente_hasta: null, nota: null, creado_en: '2026-01-01T12:00:00Z', creado_por: null }));
const productos = Array.from({ length: N }, (_, i) => ({ id: uuid(700_001 + i), nombre: `Producto de prueba ${i + 1}`, presentacion: 'Sacos' }));
const tablas = (falla: Record<string, number> = {}): Tabla[] => [
  { tabla: 'cotizaciones', datos: cotizaciones, fallaDesde: falla.cotizaciones }, { tabla: 'precios_referencia', datos: precios, fallaDesde: falla.precios_referencia },
  { tabla: 'productos', datos: productos, fallaDesde: falla.productos }, { tabla: 'precios_propuestas', datos: [] },
];

test('2.345 cotizaciones del mes, 2.345 precios y 2.345 productos: la pantalla las cuenta todas y compara con la lista', () => {
  const { contenido } = abrir(COTIZADO, { mes: '2026-11' }, tablas());
  assert.ok(contenido.includes(`"${N} · ${(N * 10).toLocaleString('es-BO')} t"`), 'faltan cotizaciones');
  assert.ok(contenido.includes('Todas tenían lista'), 'faltan precios');
  assert.ok(contenido.includes(`Producto de prueba ${N}`), 'faltan productos');
});
test('el archivo trae las mismas', () => {
  const r = abrir(EXCEL, { mes: '2026-11' }, tablas());
  assert.equal(r.estado, 200);
  assert.ok(r.texto.includes(`Producto de prueba ${N} · FCA;${N};${N * 10};125;100;-20;`), r.texto.slice(0, 400));
});
for (const tabla of ['cotizaciones', 'precios_referencia', 'productos']) {
  test(`si falla la tercera página de ${tabla}, se dice y no sale un resumen incompleto`, () => {
    const { contenido } = abrir(COTIZADO, { mes: '2026-11' }, tablas({ [tabla]: 2000 }));
    assert.match(contenido, /No se pudo leer todo lo cotizado/);
    assert.ok(!contenido.includes('Cotizaciones emitidas en'));
    assert.equal(abrir(EXCEL, { mes: '2026-11' }, tablas({ [tabla]: 2000 })).estado, 500);
  });
}
test('lista de precios: el archivo trae los 2.345 y no se entrega si falla una página', () => {
  const r = abrir('(panel)/precios/exportar/route.ts', {}, tablas());
  assert.equal(r.texto.split('\r\n').length, N + 1);
  assert.equal(abrir('(panel)/precios/exportar/route.ts', {}, tablas({ precios_referencia: 2000 })).estado, 500);
  assert.match(abrir('(panel)/precios/page.tsx', {}, tablas({ precios_referencia: 2000 })).contenido, /No se pudo leer la lista de precios/);
});
test('pedido nuevo: ofrece la cotización aprobada 2.100 y no la que ya tiene pedido', () => {
  const aprobadas = Array.from({ length: 2100 }, (_, i) => ({
    id: uuid(i + 1), anio: 2026, numero: i + 1, version: 1, cliente_id: uuid(900_000), incoterm: 'FCA', lugar_id: null, despacho_desde: null, despacho_hasta: null, pedido_id: i < 2099 ? uuid(300_000 + i) : null, lugar: null,
    lineas: [{ orden: 1, toneladas: 10, presentacion: null, pedido_id: i < 2099 ? uuid(300_000 + i) : null, producto: { nombre: 'Harina de prueba' } }],
  }));
  const { contenido } = abrir('(panel)/pedidos/nuevo/page.tsx', {}, [
    { tabla: 'cotizaciones', datos: aprobadas }, { tabla: 'clientes', datos: [{ id: uuid(900_000), razon_social: 'Cliente de prueba', nit_ruc: null, comercial_id: null }] },
    // Los 2.099 pedidos se consultan por grupos: con todos juntos la base no responde y se darían por vigentes sin leerlos.
    { tabla: 'pedidos', si: ['select(id, estado)'], datos: Array.from({ length: 2099 }, (_, i) => ({ id: uuid(300_000 + i), estado: 'confirmado' })) }, { tabla: 'pedidos', datos: [] },
  ]);
  assert.equal(contenido.split('"pedidoEstado"').length - 1, 2, 'una cotización libre, con su línea');
  assert.ok(contenido.includes(`"id":"${uuid(2100)}"`));
});

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { inflateRawSync } from 'node:zlib';
import { fileURLToPath } from 'node:url';
import { puedeAbrir } from '../src/lib/accesoPantallas.ts';
import { diaDeCierre } from '../src/lib/cotizaciones.ts';
import { listaCotizaciones, totalesPorMoneda, type FilaCotizacion } from '../src/lib/cotizacionesLista.ts';
import { exactamenteTodas } from '../src/lib/paginar.ts';
import { permisosDe, type Perfil } from '../src/lib/perfiles.ts';

// T02 · La pantalla y su Excel, abiertos como en el servidor con los mismos datos inventados: mismas filas, orden y totales.
const uuid = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
const dia = (n: number) => new Date(Date.now() + n * 86_400_000).toLocaleDateString('en-CA', { timeZone: 'America/La_Paz' });
const HOY = dia(0);
type Tabla = { tabla: string; si?: string[]; datos: unknown; fallaDesde?: number };
type Valor = string | number;

function correr<T>(pagina: string, parametros: Record<string, string>, tablas: Tabla[], funciones: Record<string, unknown>): T {
  const r = spawnSync(process.execPath, ['--conditions=react-server', '--no-warnings', fileURLToPath(new URL('./abrirPagina.mjs', import.meta.url))], {
    encoding: 'utf8', timeout: 120_000, maxBuffer: 300_000_000,
    input: JSON.stringify({ pagina, parametros, tablas, funciones: { perfiles_actuales: ['administrador'], ...funciones } }),
  });
  assert.equal(r.status, 0, r.stderr);
  return JSON.parse(r.stdout) as T;
}
function pantalla(pagina: string, p: Record<string, string>, tablas: Tabla[], funciones: Record<string, unknown> = {}): string {
  const { errores, contenido } = correr<{ errores: string[]; contenido: string }>(pagina, p, tablas, funciones);
  assert.deepEqual(errores, []);
  return contenido;
}
const bajar = (pagina: string, p: Record<string, string>, tablas: Tabla[], funciones: Record<string, unknown> = {}) =>
  correr<{ estado: number; tipo: string | null; cuerpo: string }>(pagina, p, tablas, funciones);

interface HojaLeida { titulo: string[]; encabezado: string[]; filas: Record<string, Valor>[]; crudas: Valor[][]; xml: string }
/** Abre el .xlsx como lo haría Excel: descomprime cada parte y lee las celdas por su columna. */
function leerLibro(base64: string): HojaLeida[] {
  const b = Buffer.from(base64, 'base64');
  const partes = new Map<string, string>();
  for (let i = 0; b.readUInt32LE(i) === 0x04034b50;) {
    const [largo, nombre] = [b.readUInt32LE(i + 18), b.readUInt16LE(i + 26)];
    partes.set(b.toString('utf8', i + 30, i + 30 + nombre), inflateRawSync(b.subarray(i + 30 + nombre, i + 30 + nombre + largo)).toString('utf8'));
    i += 30 + nombre + largo;
  }
  const texto = (t: string) => t.replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"').replace(/&amp;/g, '&');
  return [...partes].filter(([n]) => n.startsWith('xl/worksheets/')).map(([, xml]) => {
    const filas = new Map<number, Valor[]>();
    for (const [, r, celdas] of xml.matchAll(/<row r="(\d+)">(.*?)<\/row>/gs)) {
      const f: Valor[] = [];
      for (const [, col, t, num] of celdas!.matchAll(/<c r="([A-Z]+)\d+"[^>]*>(?:<is><t[^>]*>(.*?)<\/t><\/is>|<v>([^<]*)<\/v>)<\/c>/gs)) {
        const i = [...col!].reduce((n, l) => n * 26 + l.charCodeAt(0) - 64, 0) - 1;
        f[i] = num !== undefined ? Number(num) : texto(t!);
      }
      filas.set(Number(r), f);
    }
    const titulo = [1, 2, 3].map((n) => String(filas.get(n)?.[0]));
    const encabezado = filas.get(5)!.map(String);
    const crudas = [...filas].filter(([n]) => n > 5).map(([, f]) => f);
    return { titulo, encabezado, crudas, xml, filas: crudas.map((f) => Object.fromEntries(encabezado.map((e, i) => [e, f[i] ?? '']))) };
  });
}
const COTIZACIONES = '(panel)/pedidos/cotizaciones/page.tsx';
const EXCEL_COTIZACIONES = '(panel)/pedidos/cotizaciones/exportar/route.ts';
const PEDIDOS = '(panel)/pedidos/page.tsx';
const EXCEL_PEDIDOS = '(panel)/pedidos/exportar/route.ts';
/** Texto seguido de un elemento de la página: junta los pedazos de «children». */
const pie = (c: string) => { const m = /"children":\["Total de la lista: ",("[^"]*")," · ",("[^"]*")\]/.exec(c); assert.ok(m, 'falta el total de la lista'); return m.slice(1).map((x) => JSON.parse(x!) as string); };
const serie = (f: string) => Date.parse(`${f}T00:00:00Z`) / 86_400_000 + 25_569;
const cts = (n: number) => Math.round(n * 100);

const cotizacion = (n: number, mas: object = {}) => ({
  id: uuid(n), anio: 2026, numero: n, version: 1, estado: 'enviada', moneda: n % 3 === 0 ? 'BOB' : 'USD', toneladas: 10.25, precio_base: n % 3 === 0 ? 2800.1 : 400.35, precio_piso: null, tipo_cambio: n % 3 === 0 ? 7 : null,
  incoterm: 'FCA', validez_dias: 5, vence_el: dia(5), despacho_desde: null, despacho_hasta: dia(30), contacto: null, comercial_id: uuid(n % 2 ? 800_001 : 800_002), pedido_id: null, aprobada_en: null, perdida_motivo: null, perdida_detalle: null, perdida_en: null, emitida_en: '2026-12-01T03:30:00Z',
  actualizado_en: '2026-12-10T12:00:00Z', creado_en: '2026-11-30T12:00:00Z', proximo_seguimiento: null, cliente: { razon_social: `Cliente ${n % 7} de prueba`, pais: 'BO' }, producto: { nombre: 'Harina de prueba' }, lugar: { nombre: 'Planta' },
  lineas: [{ orden: 1, toneladas: 10.25, precio_base: n % 3 === 0 ? 2800.1 : 400.35, precio_piso: null, producto: { nombre: 'Harina de prueba' }, descuentos: [{ tipo: 'pct', valor: 1.5 }] }], ...mas,
});

test('T02 · 2.345 cotizaciones en dos monedas: el Excel trae las mismas filas, en el mismo orden y con los mismos totales que la pantalla', () => {
  const datos = Array.from({ length: 2345 }, (_, i) => cotizacion(i + 1, i % 5 === 0 ? { vence_el: dia(-40) } : {}));
  const funciones = { comerciales: [{ id: uuid(800_001), nombre: 'Comercial Uno' }, { id: uuid(800_002), nombre: 'Comercial Dos' }] };
  for (const filtro of [{}, { ver: 'todas' }, { ver: 'cerradas', q: 'cliente 3' }, { ver: 'todas', comercial: uuid(800_002), q: 'harina' }] as Record<string, string>[]) {
    const tablas = [{ tabla: 'cotizaciones', datos }];
    const c = pantalla(COTIZACIONES, filtro, tablas, funciones);
    const r = bajar(EXCEL_COTIZACIONES, filtro, tablas, funciones);
    assert.equal(r.estado, 200);
    const [hoja, totales] = leerLibro(r.cuerpo) as [HojaLeida, HojaLeida];
    const enPantalla = [...c.matchAll(/"Proforma (\d+\/26)"?/g)].map((m) => m[1]);
    assert.deepEqual(hoja.filas.map((f) => f['Proforma']), enPantalla, 'mismas filas y orden');
    assert.ok(enPantalla.length > (filtro.q === 'cliente 3' ? 50 : 1000));

    // Los totales del archivo son la suma de sus filas, cada moneda aparte, y los que muestra el pie de la pantalla.
    const de = (m: string) => hoja.filas.filter((f) => f['Moneda'] === m);
    const suma = (m: string) => de(m).reduce((t, f) => t + cts(f['Importe'] as number), 0);
    const grupo = totales.filas.filter((f) => f['Grupo'] === 'Total de la lista');
    assert.deepEqual(grupo.map((f) => [f['Moneda'], f['Cotizaciones'], cts(f['Importe'] as number)]), [['USD', de('USD').length, suma('USD')], ['Bs', de('Bs').length, suma('Bs')]]);
    const texto = (n: number) => (n / 100).toLocaleString('es-BO', { maximumFractionDigits: 0 });
    const [tn, importes] = pie(c);
    assert.equal(importes, `USD ${texto(suma('USD'))} · Bs ${texto(suma('Bs'))}`);
    assert.equal(tn, `${Math.round(hoja.filas.reduce((t, f) => t + (f['Toneladas'] as number), 0)).toLocaleString('es-BO')} t`);
    assert.ok(hoja.titulo[2]!.includes(`${enPantalla.length.toLocaleString('es-BO')} cotizaciones`));
    assert.match(hoja.titulo[2]!, /^Emitido el \d{2}\/\d{2}\/\d{4} \d{2}:\d{2} \(hora de Bolivia\)/);
    assert.ok(c.includes(`/pedidos/cotizaciones/exportar${Object.keys(filtro).length ? '?' : ''}`), 'el botón lleva los filtros');
    if (filtro.comercial) assert.equal(hoja.titulo[1], 'Filtros: Estado: Todas · Comercial: Comercial Dos · Búsqueda: «harina»');
  }
});

test('Excel de cotizaciones: fechas de Excel en hora de La Paz, números como números y textos que no se vuelven fórmula', () => {
  const datos = [cotizacion(1, { cliente: { razon_social: '=HYPERLINK("http://ejemplo.invalid")', pais: 'BO' }, contacto: '@contacto', perdida_detalle: '+1+1', vence_el: '2026-12-31', estado: 'aprobada', aprobada_en: '2026-12-01T02:00:00Z' })];
  const { cuerpo } = bajar(EXCEL_COTIZACIONES, { ver: 'todas' }, [{ tabla: 'cotizaciones', datos }]);
  const [h] = leerLibro(cuerpo) as [HojaLeida];
  const f = h.filas[0]!;
  assert.equal(f['Vence el'], serie('2026-12-31'));
  assert.equal(f['Aprobada'], serie('2026-11-30'), '22:00 en Bolivia es todavía el día 30');
  assert.ok(Math.abs((f['Emitida'] as number) - (serie('2026-11-30') + 23.5 / 24)) < 1e-6, 'emitida el 30/11/2026 23:30');
  assert.equal(f['Importe'], 4041.99);
  assert.equal(f['Moneda'], 'USD');
  for (const t of ['=HYPERLINK', '@contacto', '+1+1']) assert.match(h.xml, new RegExp(`t="inlineStr" s="6"><is><t xml:space="preserve">${t.replace(/[+=]/g, '\\$&')}`), t);
  assert.ok(!h.xml.includes('<f>'));
});

const pedido = (n: number, mas: object = {}) => ({
  id: uuid(n), codigo: `PED-${n}`, orden_compra: null, producto: 'Harina de prueba', incoterm: 'FCA', estado: 'en_ejecucion', cerrado_en: null, prioridad: n % 50 === 0 ? 'urgente' : 'normal', prioridad_motivo: null,
  creado_en: '2026-12-01T12:00:00Z', toneladas: 30, tolerancia_pct: 0, entrega_hasta: n % 9 === 0 ? dia(-20) : dia(90), cliente_id: uuid(900_000), cliente: { razon_social: 'Cliente de prueba' }, destino: { nombre: 'Destino de prueba', pais: 'BO' },
  envios: [{ id: uuid(n + 100_000), numero: 1, toneladas: 30, fecha_carga_planificada: dia(80), entrega_vigente: dia(90), estado: 'en_curso', camiones_necesarios: 1 }], ...mas,
});
const TOTAL = 1234;
const tablasPedidos = (): Tabla[] => [
  { tabla: 'pedidos', datos: Array.from({ length: TOTAL }, (_, i) => pedido(i + 1)) },
  // La base simulada rechaza más de 250 identificadores en un «in»: cada grupo devuelve los camiones de sus envíos.
  { tabla: 'asignaciones', si: [uuid(100_001)], datos: [{ etapa: 'entregado', tramo: 1, toneladas_cargadas: 28.5, toneladas_declaradas: null, ticket_balanza: 'T-1', peso_bruto_kg: 1, mision: { envio_id: uuid(100_001) } }] },
  { tabla: 'asignaciones', si: [uuid(100_000 + TOTAL)], datos: [{ etapa: 'en_ruta', tramo: 1, toneladas_cargadas: 29.25, toneladas_declaradas: null, ticket_balanza: 'T-2', peso_bruto_kg: 1, mision: { envio_id: uuid(100_000 + TOTAL) } }] },
  { tabla: 'asignaciones', datos: [] },
  { tabla: 'clientes', datos: { razon_social: 'Cliente de prueba' } },
  ...Array.from({ length: Math.ceil(TOTAL / 200) }, (_, g) => ({ tabla: 'condiciones_pedido', si: [`${uuid(g * 200 + 200 > TOTAL ? TOTAL : g * 200 + 200)}`],
    datos: Array.from({ length: Math.min(200, TOTAL - g * 200) }, (_, i) => ({ pedido_id: uuid(g * 200 + i + 1), precio_t: 100, moneda: (g * 200 + i + 1) % 4 === 0 ? 'BOB' : 'USD' })) })),
];
test('T02 · 1.234 pedidos: el Excel trae las mismas filas, en el mismo orden, y el mismo pie que la pantalla', () => {
  for (const filtro of [{ estado: 'todos' }, { estado: 'riesgo' }, { estado: 'prioridad' }] as Record<string, string>[]) {
    const c = pantalla(PEDIDOS, filtro, tablasPedidos().map((t) => (t.tabla === 'clientes' ? { ...t, datos: [] } : t)));
    // Los precios se prueban aparte: aquí se baja con un perfil que no los ve.
    const r = bajar(EXCEL_PEDIDOS, filtro, tablasPedidos(), { perfiles_actuales: ['logistica'] });
    assert.equal(r.estado, 200);
    const [hoja, totales] = leerLibro(r.cuerpo) as [HojaLeida, HojaLeida];
    const enPantalla = [...c.matchAll(/"className":"sub-celda","children":\["(PED-\d+)"/g)].map((m) => m[1]);
    assert.deepEqual(hoja.filas.map((f) => f['Pedido']), enPantalla, 'mismas filas y orden');
    assert.ok(enPantalla.length >= (filtro.estado === 'todos' ? TOTAL : 20));
    const abiertos = totales.filas[1]!;
    const t = (n: Valor) => `${Number(n).toLocaleString('es-BO', { maximumFractionDigits: 2 })} t`;
    assert.ok(c.includes(`"Pedido ","${t(abiertos['Pedidas (t)']!)}"," · despachado ","${t(abiertos['Despachadas (t)']!)}"," · saldo ","${t(abiertos['Saldo por enviar (t)']!)}"`), 'el pie de la pantalla');
    assert.equal(abiertos['Despachadas (t)'], 57.75);
    assert.equal(cts(hoja.filas.reduce((s, f) => s + (f['Saldo por enviar (t)'] as number), 0)), cts(totales.filas[0]!['Saldo por enviar (t)'] as number));
  }
});

test('Excel de pedidos: con perfil de precios lleva moneda, precio e importe por moneda; sin él, esas columnas no existen', () => {
  // Sin prioridades ni riesgo, el orden es el de lectura: los grupos de 200 identificadores son los simulados.
  const tablas = tablasPedidos().map((t) => (t.tabla === 'pedidos' ? { ...t, datos: Array.from({ length: TOTAL }, (_, i) => pedido(i + 1, { prioridad: 'normal', entrega_hasta: dia(90) })) } : t));
  const [hoja, totales] = leerLibro(bajar(EXCEL_PEDIDOS, { estado: 'todos' }, tablas).cuerpo) as [HojaLeida, HojaLeida];
  const bob = Math.floor(TOTAL / 4);
  assert.deepEqual(totales.crudas.slice(-2), [['USD', TOTAL - bob, (TOTAL - bob) * 30, (TOTAL - bob) * 3000], ['Bs', bob, bob * 30, bob * 3000]]);
  assert.deepEqual([hoja.filas[3]!['Moneda'], hoja.filas[3]!['Precio neto por t'], hoja.filas[3]!['Importe']], ['Bs', 100, 3000]);
  const sin = leerLibro(bajar(EXCEL_PEDIDOS, { estado: 'todos' }, tablas, { perfiles_actuales: ['logistica'] }).cuerpo) as [HojaLeida, HojaLeida];
  assert.ok(!sin[0].encabezado.some((e) => /moneda|precio|importe/i.test(e)));
  assert.ok(!/USD|Importe/.test(sin[1].xml));
});

test('si una página no se puede leer no hay archivo: ni con la lista cortada, ni con el avance o los precios a medias', () => {
  const datos = Array.from({ length: 1500 }, (_, i) => cotizacion(i + 1));
  const malas = [
    bajar(EXCEL_COTIZACIONES, {}, [{ tabla: 'cotizaciones', datos, fallaDesde: 1000 }]),
    bajar(EXCEL_PEDIDOS, {}, tablasPedidos().map((t) => (t.tabla === 'pedidos' ? { ...t, fallaDesde: 1000 } : t))),
    bajar(EXCEL_PEDIDOS, {}, tablasPedidos().map((t) => (t.tabla === 'asignaciones' ? { ...t, fallaDesde: 0 } : t))),
    bajar(EXCEL_PEDIDOS, {}, tablasPedidos().map((t) => (t.tabla === 'condiciones_pedido' ? { ...t, fallaDesde: 0 } : t))),
  ];
  for (const r of malas) {
    assert.equal(r.estado, 500);
    assert.doesNotMatch(r.tipo ?? '', /spreadsheet/);
    assert.match(Buffer.from(r.cuerpo, 'base64').toString('utf8'), /^No se/);
  }
});
test('si la base cuenta otra cantidad que la leída, vuelve a leer una vez y no entrega una lista incompleta', async () => {
  const filas = (n: number) => Array.from({ length: n }, (_, i) => ({ id: String(i) }));
  let lecturas = 0;
  const leer = (n: () => number) => async (d: number, h: number) => { if (d === 0) lecturas++; return { data: filas(n()).slice(d, h + 1), error: null }; };
  const contar = async () => ({ count: 1200, error: null });
  assert.equal((await exactamenteTodas(leer(() => 1200), contar)).filas.length, 1200);
  assert.equal((await exactamenteTodas(leer(() => (lecturas > 2 ? 1200 : 1199)), contar)).filas.length, 1200);
  const corta = await exactamenteTodas(leer(() => 500), contar);
  assert.deepEqual([corta.filas.length, Boolean(corta.error)], [0, true]);
  const repetida = await exactamenteTodas(async () => ({ data: [{ id: 'a' }, { id: 'a' }], error: null }), async () => ({ count: 2, error: null }));
  assert.ok(repetida.error);
});

test('permisos del Excel: los de su pantalla', () => {
  const abren = (ruta: string) => (['administrador', 'gerencia', 'tesoreria', 'comercial', 'logistica', 'almacen', 'produccion', 'planta', 'porteria', 'comercio_exterior'] as Perfil[]).filter((p) => puedeAbrir(ruta, permisosDe([p]))).join(' ');
  assert.equal(abren('/pedidos/cotizaciones/exportar'), 'administrador gerencia comercial');
  assert.equal(abren('/pedidos/exportar'), 'administrador gerencia tesoreria comercial logistica almacen produccion');
  for (const r of ['/pedidos/exportar', '/pedidos/cotizaciones/exportar']) assert.equal(puedeAbrir(r, permisosDe(null)), false, 'sin sesión');
  for (const p of [['logistica'], ['tesoreria'], []]) assert.equal(bajar(EXCEL_COTIZACIONES, {}, [{ tabla: 'cotizaciones', datos: [cotizacion(1)] }], { perfiles_actuales: p }).estado, 403);
  assert.equal(bajar(EXCEL_PEDIDOS, {}, tablasPedidos(), { perfiles_actuales: [] }).estado, 403);
});

// Decisión 9 · Mes de las cerradas.
const cot = (mas: object) => cotizacion(1, mas) as unknown as FilaCotizacion;
test('la vencida cuenta por su validez, no por la última modificación; las demás, por su propia fecha', () => {
  const hoy = '2026-12-29';
  assert.equal(diaDeCierre(cot({ vence_el: '2026-11-30', actualizado_en: '2026-12-20T12:00:00Z' }), hoy), '2026-11-30');
  assert.equal(diaDeCierre(cot({ vence_el: '2026-11-30', actualizado_en: '2026-12-28T12:00:00Z', nota_interna: 'nota nueva' }), hoy), '2026-11-30', 'anotar algo no la cambia de mes');
  assert.equal(diaDeCierre(cot({ vence_el: hoy }), hoy), null, 'vale hasta terminar su último día');
  assert.equal(diaDeCierre(cot({ estado: 'perdida', perdida_motivo: 'vencida', vence_el: '2026-10-31', perdida_en: '2026-12-02T12:00:00Z' }), hoy), '2026-10-31', '«Venció sin respuesta»');
  assert.equal(diaDeCierre(cot({ estado: 'perdida', perdida_motivo: 'precio', vence_el: '2026-10-31', perdida_en: '2026-11-01T03:00:00Z', actualizado_en: '2026-12-20T12:00:00Z' }), hoy), '2026-10-31', 'el 31/10 a las 23:00 de Bolivia');
  assert.equal(diaDeCierre(cot({ estado: 'perdida', perdida_motivo: 'precio', perdida_en: undefined, actualizado_en: '2026-12-20T12:00:00Z' }), hoy), '2026-12-20', 'sin la columna nueva, la única fecha que hay');
  assert.equal(diaDeCierre(cot({ estado: 'aprobada', aprobada_en: '2026-12-01T03:00:00Z', vence_el: '2026-11-15' }), hoy), '2026-11-30');
  assert.equal(diaDeCierre(cot({ estado: 'borrador', vence_el: null }), hoy), null);
});
test('«Aprobadas este mes»: una vencida del mes pasado retocada hoy no entra entre las cerradas del mes', () => {
  const filas = [cot({ estado: 'aprobada', aprobada_en: '2026-12-10T15:00:00Z', toneladas: 30 }), cot({ vence_el: '2026-11-30', actualizado_en: '2026-12-29T12:00:00Z', toneladas: 10 }), cot({ vence_el: '2026-12-15', actualizado_en: '2027-01-03T12:00:00Z', toneladas: 20 })];
  const l = listaCotizaciones(filas, { ver: 'cerradas' }, '2026-12-29');
  assert.deepEqual([l.aprobadasMes, l.tnAprobadasMes, l.tnCerradasMes, l.filas.length], [1, 30, 50, 2]);
  const enero = listaCotizaciones(filas, {}, '2027-01-04');
  assert.equal(enero.tnCerradasMes, 0, 'la que venció en diciembre no pasa a enero');
});
test('los totales nunca suman dos monedas', () => {
  const t = totalesPorMoneda([cot({}), cot({ moneda: 'BOB' })]);
  assert.deepEqual(t.map((x) => [x.moneda, x.cotizaciones]), [['USD', 1], ['BOB', 1]]);
});
test('la lista muestra cuándo se modificó y el vencimiento por separado', () => {
  const c = pantalla(COTIZACIONES, { ver: 'cerradas' }, [{ tabla: 'cotizaciones', datos: [cotizacion(1, { vence_el: '2026-10-31', actualizado_en: '2026-12-10T12:00:00Z' })] }]);
  assert.ok(c.includes('"Venció el ","31/10/2026"') && c.includes('"Modificada ","10/12/2026"'));
  assert.ok(HOY > '2026-10-31');
});

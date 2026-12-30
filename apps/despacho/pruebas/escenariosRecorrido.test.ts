import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import ts from 'typescript';
import * as alarmas from '../src/lib/alarmas.ts';

// Recorridos de la matriz que solo tenían prueba parcial: A01, T03, T13, T20 y A21. Cada pantalla se abre como en el servidor, con datos inventados.
const uuid = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
const hace = (min: number) => new Date(Date.now() - min * 60_000).toISOString();
const HOY = new Date().toLocaleDateString('en-CA', { timeZone: 'America/La_Paz' });
type Tabla = { tabla: string; si?: string[]; datos: unknown };
type Pedido = { parametros?: Record<string, string>; ruta?: { id: string }; tablas?: Tabla[]; funciones?: Record<string, unknown>; menuAnterior?: boolean };

function abrir(pagina: string, { parametros = {}, ruta, tablas = [], funciones = {}, menuAnterior = false }: Pedido): string {
  const r = spawnSync(process.execPath, ['--conditions=react-server', '--no-warnings', fileURLToPath(new URL('./abrirPagina.mjs', import.meta.url))], {
    encoding: 'utf8', timeout: 120_000, maxBuffer: 200_000_000, env: { ...process.env, NEXT_PUBLIC_MENU_ANTERIOR: menuAnterior ? '1' : '' },
    input: JSON.stringify({ pagina, parametros, ruta, tablas, funciones: { perfiles_actuales: ['administrador'], ...funciones } }),
  });
  assert.equal(r.status, 0, r.stderr);
  const { errores, contenido } = JSON.parse(r.stdout) as { errores: string[]; contenido: string };
  assert.deepEqual(errores, []);
  return contenido;
}
const veces = (contenido: string, texto: string) => contenido.split(texto).length - 1;

// A01 ---------------------------------------------------------------------------------------------------------------
const plazos = { BOB: { vencido: 0, periodo: 0, despues: 0, sin_fecha: 0 }, USD: { vencido: 0, periodo: 0, despues: 0, sin_fecha: 0 } };
const GERENTE = {
  erp_yo: { acceso: true, registra: true, paga: true, cargo: 'gerente_general' }, erp_yo_ventas: { ve: true, vende: true, factura: true },
  erp_posicion: { hoy: HOY, dias: 7, hasta: HOY, tc: 6.96, proximo_pago: HOY, dia_pagos: 5, cuentas: [], totales: { BOB: 12_345, USD: 678, total_bs: 17_064 }, cobrar: plazos, pagar: plazos, flujo: [], cheques: [], soya: { lotes: 0, kg: 0 } },
};
test('A01 · gerente sin firmas: el resumen se ve y la bandeja vacía se avisa una sola vez', () => {
  const resumen = abrir('(panel)/erp/posicion/page.tsx', { funciones: GERENTE });
  for (const x of ['Caja y bancos', 'Cuentas por cobrar', 'Cuentas por pagar', '12.345,00', '678,00']) assert.ok(resumen.includes(x), `Falta «${x}» en el resumen`);
  assert.equal(veces(resumen, 'Nada espera su firma'), 1);
  const bandeja = abrir('(panel)/erp/firmas/page.tsx', { funciones: GERENTE });
  assert.equal(veces(bandeja, 'Nada espera su firma'), 1); // antes salía en el encabezado y otra vez en la lista
});
test('A01 · con firmas de otra persona no se dice «bandeja vacía»: se listan', () => {
  const ajena = { clase: 'compra', id: uuid(1), numero: 1, tercero: 'Proveedor de prueba', descripcion: 'Compra', moneda: 'BOB', monto: 10, registrado_por: 'Prueba', registrado_en: hace(60), nivel: 'Jefe adm. financiero', puedo_aprobar: false };
  const c = abrir('(panel)/erp/firmas/page.tsx', { funciones: { ...GERENTE, erp_pendientes: [ajena] } });
  assert.ok(!c.includes('"className":"erp-vacio"'));
  assert.ok(c.includes('Proveedor de prueba') && c.includes('No le corresponde'));
});

// T03 ---------------------------------------------------------------------------------------------------------------
type Alarma = { id: string; tipo: string; nivel: string; estado: string; area: string; titulo: string; detalle: string | null; creada_en: string; desde: string };
/** Ejecuta la campana de la cabecera contra una base que aplica sus filtros, su tope y su cuenta exacta; devuelve lo que dejó en pantalla. */
async function campana(filas: Alarma[]): Promise<string> {
  const { outputText } = ts.transpileModule(readFileSync(new URL('../src/componentes/AvisosAlarmas.tsx', import.meta.url), 'utf8'), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022, jsx: ts.JsxEmit.ReactJSX, esModuleInterop: true } });
  const consulta = (lista: Alarma[]) => {
    let r = [...lista], tope = 1000;
    const q = {
      select: () => q, eq: (c: keyof Alarma, v: string) => { r = r.filter((x) => x[c] === v); return q; }, in: (c: keyof Alarma, v: string[]) => { r = r.filter((x) => v.includes(x[c] as string)); return q; },
      order: (c: keyof Alarma, o?: { ascending: boolean }) => { r.sort((a, b) => String(a[c]).localeCompare(String(b[c])) * (o?.ascending === false ? -1 : 1)); return q; },
      limit: (n: number) => { tope = n; return q; }, then: (listo: (x: unknown) => void) => listo({ data: r.slice(0, tope), count: r.length, error: null }),
    };
    return q;
  };
  const estados: unknown[] = []; const efectos: (() => unknown)[] = []; let i = 0;
  const react = { useState: (v: unknown) => { const k = i++; if (!(k in estados)) estados[k] = v; return [estados[k], (x: unknown) => { estados[k] = x; }]; }, useRef: (v: unknown) => ({ current: v }), useCallback: (f: unknown) => f, useEffect: (f: () => unknown) => { efectos.push(f); } };
  const jsx = (tipo: unknown, props: unknown) => ({ tipo, props });
  const modulos: Record<string, unknown> = { react, 'react/jsx-runtime': { jsx, jsxs: jsx, Fragment: 'f' }, 'next/link': { default: 'a', __esModule: true }, 'next/navigation': { usePathname: () => '/' },
    '@/lib/supabase/client': { crearClienteNavegador: () => ({ from: () => consulta(filas), rpc: async () => ({ data: null }) }) }, './AvisosWhatsApp': { sonar: () => {} }, '@/lib/alarmas': alarmas };
  const m = { exports: {} as { default: () => unknown } };
  const memoria = { getItem: () => null, setItem: () => {} };
  new Function('require', 'module', 'exports', 'window', 'sessionStorage', 'localStorage', 'setInterval', 'clearInterval', outputText)((n: string) => modulos[n], m, m.exports, {}, memoria, memoria, () => 0, () => {});
  m.exports.default(); efectos.forEach((f) => f());
  await new Promise((r) => setTimeout(r, 20));
  i = 0;
  return JSON.stringify(m.exports.default());
}
test('T03 · con 501 alarmas y una urgente reciente, la campana y el detalle dan el mismo número y la urgente a la vista', async () => {
  const alarma = (n: number, o: object = {}): Alarma => ({ id: uuid(n), tipo: 'prueba', nivel: n % 3 ? 'escalada' : 'decidir', estado: 'abierta', area: 'produccion', titulo: `Alarma ${n}`, detalle: null, creada_en: hace(1000 - n), desde: hace(1000 - n), ...o });
  const filas = [...Array.from({ length: 500 }, (_, i) => alarma(i + 1)), alarma(501, { nivel: 'urgente', titulo: 'Urgente recién llegada' }),
    // No esperan a gerencia: no cuentan en ninguna de las dos.
    alarma(502, { estado: 'en_atencion' }), alarma(503, { estado: 'pospuesta' }), alarma(504, { nivel: 'resumen' })];
  const chip = await campana(filas);
  assert.match(chip, /"className":"aviso-chip-n","children":501/);
  assert.match(chip, /Pendientes de gerencia: 501\. Urgente: Urgente recién llegada, y 500 más/);
  const detalle = abrir('(panel)/pendientes/page.tsx', { parametros: { v: 'abiertas' }, tablas: [{ tabla: 'alarmas', si: ['neq(estado,resuelta)'], datos: filas }, { tabla: 'alarmas', datos: [] }] });
  assert.match(detalle, /501 esperan su intervención/);
  assert.ok(detalle.includes('Urgente recién llegada'));
});

// T13 ---------------------------------------------------------------------------------------------------------------
test('T13 · una misión con 130 eventos entre tres camiones: cada uno recupera su historial y su último incidente', () => {
  const M = uuid(1); const camiones = [[uuid(11), 'AAA111', 70], [uuid(12), 'BBB222', 55], [uuid(13), 'CCC333', 5]] as const;
  const eventos = (id: string, placa: string, total: number) => Array.from({ length: total }, (_, i) => ({ id: `${placa}-${i}`, asignacion_id: id, tipo: 'nota', etapa_nueva: null, origen: 'despacho', ocurrido_en: hace(i * 10), hora_dispositivo: null, foto_ruta: null, detalle: { nota: `${placa} nota ${i + 1}.` } }));
  const incidente = (id: string, placa: string) => ({ ...eventos(id, placa, 1)[0]!, id: `${placa}-inc`, tipo: 'incidencia', ocurrido_en: hace(5000), detalle: { motivo: 'otro', nota: `${placa} incidente` } });
  const tablas: Tabla[] = [
    { tabla: 'misiones', datos: { id: M, codigo: 'M-1', etapa: 'en_ruta', cliente: { razon_social: 'Cliente de prueba', pais: 'PE' }, envio: null, origen: { nombre: 'Planta' }, destino: { nombre: 'Destino', pais: 'PE', lat: null, lon: null } } },
    { tabla: 'asignaciones', datos: camiones.map(([id, placa]) => ({ id, tramo: 1, etapa: 'en_ruta', vehiculo: { placa }, conductor: { nombre: `Chofer ${placa}` } })) },
    ...camiones.flatMap(([id, placa, n]): Tabla[] => [
      { tabla: 'eventos', si: [`eq(asignacion_id,${id})`, 'in(tipo'], datos: [incidente(id, placa)] }, { tabla: 'eventos', si: [`eq(asignacion_id,${id})`, 'eq(tipo,cambio_etapa)'], datos: [] },
      { tabla: 'eventos', si: [`eq(asignacion_id,${id})`], datos: eventos(id, placa, n) }]),
    ...['tramos', 'documentos', 'invitaciones_chofer', 'avisos_chofer', 'ubicaciones', 'productos', 'transportistas', 'conductores', 'vehiculos'].map((tabla) => ({ tabla, datos: [] })),
  ];
  const ver = (parametros: Record<string, string>) => abrir('(panel)/misiones/[id]/page.tsx', { ruta: { id: M }, parametros, tablas });
  const notas = (c: string, placa: string) => new Set(c.match(new RegExp(`${placa} nota \\d+\\.`, 'g'))).size;
  const inicio = ver({});
  for (const [id, placa, n] of camiones) {
    assert.equal(notas(inicio, placa), Math.min(6, n), `${placa}: sus últimos eventos, aunque otro camión tenga muchos más`);
    assert.ok(inicio.includes(`"id":"eventos-${id}"`));
    assert.equal(veces(inicio, `eventos=${id}#`) > 0, n > 6, `${placa}: enlace al historial`);
  }
  assert.equal(veces(inicio, '"Última alerta, "'), 3);
  const p1 = ver({ eventos: camiones[1][0] }); const p2 = ver({ eventos: camiones[1][0], pag: '2' });
  assert.deepEqual([notas(p1, 'BBB222'), notas(p1, 'AAA111')], [50, 6]);
  assert.ok(p2.includes('BBB222 nota 55.') && !p2.includes('BBB222 nota 50.'), 'la segunda página trae los 5 más antiguos');
});

// T20 y A21 ---------------------------------------------------------------------------------------------------------
test('T20 y A21 · con operaciones ya registradas, volver al menú anterior conserva documentos, identificadores y saldos', () => {
  const comun = { tercero_id: uuid(1), moneda: 'BOB', fecha: HOY, registrado_por: 'Prueba', registrado_en: hace(30), motivo: null, puedo_aprobar: false };
  const funciones = { ...GERENTE,
    erp_ventas_lista: [{ ...comun, id: uuid(101), numero: 41, tipo: 'nacional', documento: 'contrato', cliente: 'Cliente piloto', toneladas: 10, facturado_t: 4, precio_t: 2500, forma_pago: 'credito', facturacion: 'camion', flete: 'cliente', estado: 'aprobada' }],
    erp_facturas_lista: [{ ...comun, id: uuid(102), numero: 'FAC-42', numero_int: 42, tipo: 'nacional', venta_numero: 41, cliente: 'Cliente piloto', tc: 1, total: 10_000, cobrado: 3500, notas_credito: 0, saldo: 6500, vence: HOY, dias_vencida: 0, estado: 'emitida' }],
    erp_cobros_lista: [{ ...comun, id: uuid(103), numero: 43, tipo: 'cobro', cliente: 'Cliente piloto', recibido: 3500, comision: 0, importe: 3500, aplicado: 3500, disponible: 0, medio: 'transferencia', cuenta: 'Banco', estado: 'confirmado' }],
    erp_compras_lista: [{ ...comun, id: uuid(104), numero: 44, proveedor: 'Proveedor piloto', con_oc: true, forma_pago: 'credito', plazo_dias: 30, con_factura: false, total: 900, estado: 'recibida', pagado: 250, tipo: 'bien', recibido: 900 }],
    erp_cartera: [{ tercero_id: uuid(1), cliente: 'Cliente piloto', moneda: 'BOB', pendiente: 6500, vencido: 0, anticipos: 0 }], erp_saldos: [{ tercero_id: uuid(1), nombre: 'Proveedor piloto', moneda: 'BOB', saldo: 650, bob: 650, usd: 0 }],
  };
  // Textos, importes, enlaces e identificadores de la pantalla, sin los tiempos ni las referencias internas de React.
  const limpio = (c: string) => c.split('\n').filter((l) => !/^:N|^\w+:D/.test(l)).join('\n').replace(/"stack":\[(?:\[[^\]]*\],?)*\]/g, '')
    .match(/"(?:[^"\\]|\\.)*"/g)!.filter((x) => !/^"\$|file:/.test(x)).map((x) => x.replace(/\d{2}:\d{2}/g, '')).sort();
  const casos: [string, Record<string, string>, string[]][] = [
    ['(panel)/erp/ventas/page.tsx', {}, ['Cliente piloto', 'FAC-42', '6.500,00', uuid(101)]], ['(panel)/erp/cobros/page.tsx', { cliente: uuid(1) }, ['FAC-42', '6.500,00', uuid(102)]],
    ['(panel)/erp/tesoreria/cobros/page.tsx', {}, ['Cliente piloto', '3.500,00', uuid(103)]], ['(panel)/erp/compras/page.tsx', {}, ['OC-44', '900,00', '250,00', uuid(104)]],
    ['(panel)/erp/posicion/page.tsx', {}, ['6.500,00', '12.345,00']],
  ];
  for (const [pagina, parametros, datos] of casos) {
    const nuevo = abrir(pagina, { parametros, funciones }); const anterior = abrir(pagina, { parametros, funciones, menuAnterior: true });
    for (const d of datos) assert.ok(anterior.includes(d), `${pagina}: con el menú anterior falta ${d}`);
    assert.deepEqual(limpio(anterior), limpio(nuevo), pagina);
  }
});

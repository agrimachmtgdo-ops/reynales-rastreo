import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

// Abre Portería como el servidor, con datos inventados: el aviso de Calidad (C01, C02) y una planta que no responde (T04, OP-02).
const uuid = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
const hace = (h: number) => new Date(Date.now() - h * 3_600_000).toISOString();
const [LISTO, AVISADO, VIAJANDO, PLANTA_A, PLANTA_B] = [1, 2, 3, 4, 5].map(uuid) as [string, string, string, string, string];

const camion = (asignacion_id: string, placa: string, o = {}) => ({
  asignacion_id, placa, chofer: 'Chofer de prueba', transportista: 'Transporte de prueba', destino: 'Destino', mision: 'M-1',
  presentacion: hace(5), llegada: hace(4), salida: null, salida_autorizada: null, puede_salir: true, faltantes: [], ...o,
});
const aviso = (asignacion_id: string, o = {}) => ({ asignacion_id, calidad: [], carga: hace(2), puerta: null, viaje: null, viaje_sin_puerta: false, ...o });

function abrir(funciones: Record<string, unknown>, parametros: Record<string, string> = {}) {
  const r = spawnSync(process.execPath, ['--conditions=react-server', '--no-warnings', fileURLToPath(new URL('./abrirPagina.mjs', import.meta.url))], {
    encoding: 'utf8', timeout: 60_000, maxBuffer: 20_000_000,
    input: JSON.stringify({
      pagina: 'porteria/page.tsx', parametros, tablas: [],
      funciones: {
        porteria_camiones: [camion(LISTO, 'AAA111'), camion(AVISADO, 'BBB222'), camion(VIAJANDO, 'CCC333')],
        porteria_avisos: [aviso(LISTO), aviso(AVISADO, { calidad: ['lote PRUEBA-1 en análisis'] }), aviso(VIAJANDO, { viaje: hace(1), viaje_sin_puerta: true })],
        porteria_excepciones: [], porteria_irregulares: [], salidas_irregulares_lista: [], vl_plantas_lista: [], ...funciones,
      },
    }),
  });
  assert.equal(r.status, 0, r.stderr);
  const s = JSON.parse(r.stdout) as { errores: string[]; contenido: string };
  assert.deepEqual(s.errores, []);
  /** Color de la fila de cada camión, por placa. */
  const luz = Object.fromEntries([...s.contenido.matchAll(/"className":"pt-fila ([\w-]+)".*?"className":"pt-fila-placa","children":"(\w+)"/g)].map((x) => [x[2], x[1]]));
  return { texto: s.contenido, luz };
}

test('un lote sin liberar se advierte antes de la salida, sin quitar el botón', () => {
  const { texto, luz } = abrir({});
  assert.deepEqual(luz, { AAA111: 'verde', BBB222: 'ambar', CCC333: 'verde' });
  assert.equal(texto.split('"children":"Lote sin liberar por Calidad: consulte antes de dar salida"').length - 1, 1);
  assert.match(texto, /lote PRUEBA-1 en análisis/);
  assert.equal(texto.split('"boton":"Marcar salida"').length - 1, 2, 'los dos camiones sin viaje iniciado conservan su botón');
  assert.match(texto, /El viaje ya inició: no se marca otra salida/);
  assert.match(texto, /Viaje iniciado, puerta sin marcar/);
});

test('si los avisos no se pueden leer, ningún camión sale en verde y se dice por qué', () => {
  const { texto, luz } = abrir({ porteria_avisos: { casos: [{ error: { code: '57014', message: 'corte' } }] } });
  assert.deepEqual(luz, { AAA111: 'ambar', BBB222: 'ambar', CCC333: 'ambar' });
  assert.match(texto, /Consulte a Calidad antes de dar salida/);
});

test('T04 · una planta que falla se nombra y la otra sigue a la vista', () => {
  const nota = { id: uuid(9), codigo: 'NV-PRUEBA', cliente: 'Cliente de prueba', modalidad: 'retiro', estado: 'cargada', placa: 'DDD444', conductor: null, lineas: [], salida_en: null };
  const { texto } = abrir({
    vl_plantas_lista: [{ unidad_id: PLANTA_A, planta: 'Planta Uno', activa: true }, { unidad_id: PLANTA_B, planta: 'Planta Dos', activa: true }],
    vl_carga_dia: { casos: [{ si: { p_unidad: PLANTA_A }, error: { code: '57014', message: 'corte' } }, { si: { p_unidad: PLANTA_B }, datos: [nota] }] },
  });
  assert.match(texto, /No se pudo leer las ventas locales de Planta Uno/);
  assert.match(texto, /Consulta fallida/);
  assert.match(texto, /NV-PRUEBA/);
  assert.match(texto, /BBB222/);
});

test('20.19 · por placa se encuentra el pendiente de hace semanas, aunque se escriba distinto, sin ofrecer otra salida', () => {
  const pendiente = { id: null, numero: null, asignacion_id: uuid(8), nota_id: null, calculada: true, origen: 'viaje_sin_marca', estado: 'abierto', placa: '1234-XYZ', conductor: null, documento_viaje: 'M-8', viaje: hace(24 * 20), salida_efectiva: null, registrada_en: null,
    registro: null, responsable_salida: null, motivo: null, condiciones: [], evidencias: [], responsable: null, plazo: null, fuera_de_plazo: false, dias: 20, documento: null, referencia: null, nota_cierre: null, cerro: null, cerrada_en: null, desde: null, hasta: null, puede_tomar: false, puede_cerrar: false };
  const { texto } = abrir({ porteria_camiones: [], porteria_avisos: [], salidas_irregulares_lista: [pendiente] }, { placa: '1234 xyz' });
  assert.match(texto, /Búsqueda reciente/); assert.match(texto, /sin límite de fecha/); assert.match(texto, /hace 20 días/);
  assert.doesNotMatch(texto, /"boton":"Marcar salida"/);
  assert.doesNotMatch(texto, /id":"pt-pendientes"/, 'no se repite en la lista de abajo');
  assert.doesNotMatch(abrir({ salidas_irregulares_lista: [pendiente] }, { placa: '9999' }).texto, /sin límite de fecha/);
});

import test from 'node:test';
import assert from 'node:assert/strict';
import { cambios, condicionFiscal, estadoRequisito, estadoVinculacion, frase, importe, leerYo, enCampo, numero, operacion, resumir, seccionesDe, SIN_ACCESO, textoVigencia, TIPO_DOCUMENTO, TIPOS_CARGA, TIPOS_CORPORATIVOS, TIPOS_REGLA, modalidadesDe, MODALIDAD, porQue, vigenciaDe } from '../src/lib/gd/textos.ts';
import { modulosPara, ubicacionDe } from '../src/lib/menu.ts';
import { permisosDe, modulosApagadosDe } from '../src/lib/perfiles.ts';

const rutas = (p: ReturnType<typeof permisosDe>) => modulosPara(p).flatMap((g) => g.enlaces.flatMap((e) => [e.href, ...(e.sub ?? []).map((s) => s.href)])).filter((h) => h.startsWith('/expedientes'));

test('los seis estados de vinculación tienen su texto', () => {
  assert.deepEqual(['pendiente', 'provisional', 'observada', 'confirmada', 'rechazada', 'anulada'].map((e) => estadoVinculacion(e).texto),
    ['Pendiente de vinculación', 'Vinculación provisional', 'Vinculación observada', 'Vinculación confirmada', 'Vinculación rechazada', 'Vinculación anulada']);
});
test('solo la factura comprobada y con respaldo se muestra en verde', () => {
  assert.equal(condicionFiscal('confirmada').tono, 'ok');
  for (const e of ['sin_cuf_comprobado', 'por_validar', 'pendiente_de_comprobacion', 'anulada', undefined]) assert.notEqual(condicionFiscal(e).tono, 'ok', String(e));
});
test('importes escritos a mano', () => {
  for (const [t, n] of [['12.345,67', 12345.67], ['12,345.67', 12345.67], ['12345.67', 12345.67], ['12345,6', 12345.6], ['12.345', 12345], ['1.234.567', 1234567], ['0,5', 0.5], ['', null], [' 90 ', 90]] as const) assert.equal(numero(t), n, t);
  for (const t of ['Bs 10', '-5', '1e3', '12..5x', 'abc']) assert.ok(Number.isNaN(numero(t)), t);
  // Tres decimales: ni un tipo de cambio ni un precio menor a uno son miles, y lo guardado vuelve igual al abrirlo para corregir.
  assert.equal(numero('11.915', true), 11.915); assert.equal(numero('0.385'), 0.385); for (const n of [11.915, 0.385, 1.234, 12345.678, 12000, 40.5]) assert.equal(numero(enCampo(n)), n); assert.equal(enCampo(null), '');
  assert.equal(importe(null, 'BOB'), '—'); assert.match(importe(5000, 'BOB'), /^BOB 5.?000,00$/);
});
test('operación con su destino', () => {
  assert.equal(operacion('nacional', 'BO', String), 'Venta nacional'); assert.equal(operacion('exportacion', 'PE', () => 'Perú'), 'Exportación · Perú');
  assert.equal(operacion('exportacion', null, String), 'Exportación · sin destino'); assert.equal(operacion('pendiente', null, String), 'Por clasificar');
});
test('secciones según la persona; sin respuesta de la base, ninguna', () => {
  const s = (x: object) => seccionesDe({ ...SIN_ACCESO, ...x }).map((y) => y.href);
  assert.deepEqual(s({}), []); assert.deepEqual(seccionesDe(leerYo(null)), []);
  assert.deepEqual(s({ almacen: true }), ['/expedientes/movimientos']); assert.deepEqual(s({ ve: true, comex: true }), ['/expedientes', '/expedientes/corporativos']);
  assert.deepEqual(s({ ve: true, ve_todo: true }), ['/expedientes', '/expedientes/corporativos', '/expedientes/movimientos', '/expedientes/ventas', '/expedientes/panel']);
});
test('menú: cada área ve lo suyo y, apagado el módulo, nadie', () => {
  assert.deepEqual(rutas(permisosDe(['comercial'], [], 'comercial')), ['/expedientes', '/expedientes', '/expedientes/corporativos']);
  assert.deepEqual(rutas(permisosDe(['almacen'], [], null)), ['/expedientes/movimientos']);
  for (const c of ['gerente_general', 'contadora']) assert.ok(rutas(permisosDe(['tesoreria'], [], c)).includes('/expedientes/panel'), c);
  for (const p of ['logistica', 'produccion', 'porteria', 'planta'] as const) assert.deepEqual(rutas(permisosDe([p], [], null)), [], p);
  assert.deepEqual(rutas(permisosDe(['administrador'], ['gestion_documental'], 'gerente_general')), []);
  assert.ok(modulosApagadosDe([]).includes('gestion_documental')); assert.ok(!modulosApagadosDe([{ modulo: 'gestion_documental', activo: true }]).includes('gestion_documental'));
  assert.equal(ubicacionDe('/expedientes/abc', modulosPara(permisosDe(['comercial'], [], 'comercial')))?.entrada.texto, 'Expedientes');
});
test('historial legible, sin identificadores ni columnas de control', () => {
  assert.equal(frase({ tipo: 'cambio', tabla: 'gd_expedientes', que: null, campos: ['pais', 'revision', 'actualizado_en'] }), 'Cambió el expediente: destino');
  assert.equal(frase({ tipo: 'alta', tabla: 'gd_versiones', que: 'dex DEX-1', campos: null }), 'Registró un archivo (Declaración de exportación (DEX) DEX-1)');
  assert.deepEqual(cambios({ antes: { pais: 'CO', responsable_id: 'a', revision: 1 }, despues: { pais: 'PE', responsable_id: 'b', revision: 2 } }), [{ campo: 'destino', antes: 'CO', despues: 'PE' }]);
  assert.deepEqual(cambios({ antes: null, despues: { total: 5 } }), []);
});
test('un paso, una línea: la validación explica el cambio que la acompaña', () => {
  const e = (tipo: string, tabla: string, campos: string[] | null, en = 't1', que: string | null = null) => ({ id: 1, en, actor: '', tipo, tabla, que, campos, motivo: null, antes: null, despues: null });
  assert.deepEqual(resumir([e('validacion', 'gd_facturas', null), e('cambio', 'gd_facturas', ['etapa']), e('cambio', 'gd_facturas', ['total'], 't2'), e('cambio', 'gd_vinculos', ['huella']), e('alta', 'gd_documentos', null, 't1', 'factura_sin 1'), e('alta', 'gd_documentos', null, 't1', 'dex 1')]).map((x) => `${x.tipo} ${x.que ?? x.en}`),
    ['validacion t1', 'cambio t2', 'alta dex 1']);
});
test('la vigencia dice con qué fecha se juzgó', () => {
  assert.equal(textoVigencia('salida', '18/06/2026', '18/06/2026', 1), 'Vigencia de los certificados evaluada al 18/06/2026, fecha de la salida física.');
  assert.match(textoVigencia('salida', '18/06/2026', '02/07/2026', 3), /en 3 fechas, del 18\/06\/2026 al 02\/07\/2026/);
  assert.match(textoVigencia('hoy', '22/12/2026', '22/12/2026', 1), /todavía no tiene fecha/); assert.equal(estadoRequisito('futuro').tono, 'error');
});
test('sin fecha no es «no vence»', () => {
  const v = (vigencia: string | null, vigente_desde: string | null, vigente_hasta: string | null) => vigenciaDe({ vigencia, vigente_desde, vigente_hasta }, '2026-12-22', '2027-02-20').texto;
  assert.equal(v('desconocida', null, null), 'Vigencia desconocida'); assert.equal(v('desconocida', null, '2027-12-31'), 'Vigencia desconocida'); assert.equal(estadoRequisito('sin_vigencia').tono, 'error');
  assert.equal(v('sin_vencimiento', '2026-01-01', null), 'Sin vencimiento confirmado'); assert.equal(v('con_vencimiento', '2026-01-01', '2026-12-21'), 'Vencido'); assert.equal(v('con_vencimiento', '2026-01-01', '2026-12-22'), 'Por vencer');
  assert.equal(v('con_vencimiento', '2026-01-01', '2027-12-31'), 'Vigente'); assert.equal(v('con_vencimiento', '2027-01-01', '2027-12-31'), 'Todavía no rige');
});
test('por qué se pide cada documento', () => {
  const p = (origen: string[], x: object = {}) => porQue({ origen, momento: null, exento: null, motivo: null, ...x }, () => 'Perú');
  assert.deepEqual(p(['mercado']), []); assert.deepEqual(p(['erp:internacional']), []); assert.deepEqual(p(['pais:PE']), ['Por el destino Perú.']); assert.deepEqual(p(['cliente + producto:Maní: grano']), ['Por este cliente y el producto Maní: grano.']);
  assert.deepEqual(p(['erp:pais:PE', 'erp:cliente']), ['Regla del ERP por el destino Perú.', 'Lo exige la ficha del cliente.']); assert.match(p(['mercado', 'erp:no_requerido'])[0]!, /solo Gerencia/);
  assert.deepEqual(p(['erp:internacional'], { momento: 'salida_transbordo' }), ['Será obligatorio si hay transbordo.']); assert.deepEqual(p(['mercado'], { exento: 'Muestra' }), ['Gerencia lo eximió: Muestra.']);
  assert.deepEqual(p(['aparte'], { motivo: 'Lo pidió la aduana' }), ['Pedido solo aquí: Lo pidió la aduana.']); for (const m of ['nacional', 'exportacion']) for (const x of modalidadesDe(m)) assert.ok(MODALIDAD[x], x); assert.deepEqual(modalidadesDe('pendiente'), []);
});
test('lo que se puede cargar tiene nombre', () => { for (const t of [...TIPOS_CARGA, ...TIPOS_CORPORATIVOS, ...TIPOS_REGLA]) assert.ok(TIPO_DOCUMENTO[t], t); });

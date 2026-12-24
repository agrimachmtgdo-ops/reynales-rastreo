import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';
import { avanzarPrecio, conCriterio, conPrecio, criterioDe, identificar, INICIAL, precioDe, PRODUCTOS_CAIPJ, type CatalogoCaipj, type PrecioReferencia } from '../src/lib/gd/caipj/referencias.ts';

/** CAIPJ-01. Todo es ficticio. La misma regla se prueba en la base (607). */
const es = (t: string, c: CatalogoCaipj = INICIAL, clase: Parameters<typeof identificar>[1] = 'sin_clasificar') => { const x = identificar(t, clase, c); return `${x.situacion}/${x.codigo}`; };
test('los tres productos, y los nombres que autorizó Gerencia', () => {
  assert.deepEqual(Object.values(PRODUCTOS_CAIPJ).map((x) => x.sigla), ['HIS', 'ACS', 'HES']);
  for (const t of ['Harina integral de soja', 'HARINA INTEGRAL DE SOYA (GLYCINE MAX) 240 BOLSAS DE 50 KG', 'Harina de soya integral extrusada', 'Harina integral extrusada de soya', 'HIS', 'HIS-EXT']) assert.equal(es(t), 'incluido/CAIPJ-HIS', t); for (const t of ['Aceite crudo de soja', 'ACEITE DE SOYA']) assert.equal(es(t), 'incluido/CAIPJ-ACS', t); for (const t of ['Expeller de soja', 'Expeller de soya por prensado mecánico']) assert.equal(es(t), 'incluido/CAIPJ-EXP', t);
});
test('lo dudoso lo valida una persona y lo ajeno queda fuera', () => {
  for (const t of ['Harina de soya', 'Harina integral', 'Aceite refinado de soya', 'Expeller', 'Torta de soya', 'Harina integral de soya fina', 'Aceite crudo', 'Cascarilla de soya']) assert.equal(es(t), 'por_validar/', t); for (const t of ['Soya en grano', 'Maní blancheado', 'Aceite de maní', 'Expeller de maní', 'Harina de maíz', 'Poroto mungo', 'Sésamo', 'Descarte de maní']) assert.equal(es(t), 'excluido/', t);
  assert.equal(es('Harina integral de soya', INICIAL, 'servicio_procesamiento'), 'excluido/'); assert.match(identificar('Soya en grano', 'materia_prima', INICIAL).por, /controles de grano/);
  const suma = (m: Partial<CatalogoCaipj['correspondencias'][number]>): CatalogoCaipj => ({ ...INICIAL, correspondencias: [...INICIAL.correspondencias, { texto: 'HARINA DE SOYA FINA', codigo: '', respaldo: 'Decisión ficticia', autoriza: 'Gerencia', ...m }] }); assert.equal(es('Harina de soja fina', suma({})), 'excluido/'); assert.equal(es('Harina de soja fina', suma({ codigo: 'CAIPJ-HIS' })), 'incluido/CAIPJ-HIS'); assert.equal(es('Harina de soja fina', suma({ codigo: 'CAIPJ-HIS', autoriza: '' })), 'por_validar/');
});
test('precio de referencia: el de ese producto, esa fecha y esa operación', () => {
  assert.deepEqual(INICIAL.precios, []); const P: PrecioReferencia = { estado: 'aprobado', fuente: '', valida: 'Contadora ficticia', codigo: 'CAIPJ-HIS', desde: '2026-06-01', hasta: '2026-06-30', moneda: 'USD', unidad: 'TM', operacion: 'venta_nacional', valor: 500, respaldo: 'Comunicado ficticio', autoriza: 'Gerencia' }; const v = (m: Partial<PrecioReferencia> = {}, dia = '2026-06-20', op?: PrecioReferencia['operacion']) => precioDe({ ...INICIAL, precios: [{ ...P, ...m }] }, 'CAIPJ-HIS', dia, op)?.valor_tm ?? null;
  assert.equal(v(), 500); assert.equal(v({ unidad: 'KG', valor: 0.5 }), 500); for (const m of [{ codigo: 'CAIPJ-ACS' as const }, { respaldo: 'x' }, { estado: 'sustituido' as const }, { hasta: '2026-06-19' }, { hasta: '' }, { operacion: 'exportacion' as const }]) assert.equal(v(m), null, JSON.stringify(m)); assert.equal(v({}, '2026-07-01'), null); assert.equal(v({}, '2026-06-20', 'exportacion'), null);
});
test('ningún precio de referencia está escrito en el programa', () => {
  const raiz = fileURLToPath(new URL('../src/lib/gd/caipj/', import.meta.url)); for (const f of readdirSync(raiz)) assert.doesNotMatch(readFileSync(raiz + f, 'utf8'), /(valor|precio)[a-z_]*\s*[:=]\s*[1-9]\d*(\.\d+)?\b(?!\s*\*)/i, f);
});
test('los seis estados del precio: un paso por vez, con documento y con dos personas distintas', () => {
  const V: PrecioReferencia = { estado: 'verbal', fuente: 'Comunicación verbal ficticia del 1 de junio', valida: '', codigo: 'CAIPJ-HIS', desde: '2026-06-01', hasta: '2026-06-30', moneda: 'USD', unidad: 'TM', operacion: 'venta_nacional', valor: 500, respaldo: 'Esto no es un documento', autoriza: 'Nadie' }; let c = conPrecio(INICIAL, V); const p = () => c.precios[0]!; const hoy = () => precioDe(c, 'CAIPJ-HIS', '2026-06-20')?.estado ?? null;
  assert.deepEqual([p().respaldo, p().autoriza, hoy()], ['', '', 'verbal']); assert.throws(() => conPrecio(INICIAL, { ...V, fuente: '' }), /quién lo comunicó/); assert.throws(() => conPrecio(INICIAL, { ...V, estado: 'aprobado' }), /entra como/); assert.throws(() => avanzarPrecio(c, p(), 'validado', 'Contadora ficticia'), /no puede pasar/); assert.throws(() => avanzarPrecio(c, p(), 'respaldado', ''), /documento/);
  c = avanzarPrecio(c, p(), 'respaldado', 'Nota ficticia 12'); assert.throws(() => avanzarPrecio(c, p(), 'aprobado', 'Gerencia'), /no puede pasar/); c = avanzarPrecio(c, p(), 'validado', 'Contadora ficticia'); assert.throws(() => avanzarPrecio(c, p(), 'aprobado', 'CONTADORA FICTICIA'), /persona distinta/); c = avanzarPrecio(c, p(), 'aprobado', 'Gerencia'); assert.equal(hoy(), 'aprobado'); assert.equal(p().valor, 500); assert.match(p().fuente, /verbal/);
  c = avanzarPrecio(c, p(), 'sustituido', 'Lo reemplaza otra nota'); assert.equal(hoy(), null); assert.equal(conPrecio(c, V).precios.length, 2);
});
test('un archivo editado a mano no convierte en aprobado lo que no lo está', () => {
  const P: PrecioReferencia = { estado: 'aprobado', fuente: 'Dicho por teléfono', valida: 'Contadora', codigo: 'CAIPJ-HIS', desde: '2026-06-01', hasta: '2026-06-30', moneda: 'USD', unidad: 'TM', operacion: 'venta_nacional', valor: 500, respaldo: 'Nota ficticia', autoriza: 'Gerencia' }; const e = (m: Partial<PrecioReferencia>) => precioDe({ ...INICIAL, precios: [{ ...P, ...m }] }, 'CAIPJ-HIS', '2026-06-20')?.estado ?? null;
  assert.deepEqual([e({}), e({ respaldo: '' }), e({ valida: '' }), e({ autoriza: '' }), e({ autoriza: 'contadora' }), e({ respaldo: '', fuente: '' })], ['aprobado', 'verbal', 'respaldado', 'validado', 'validado', null]);
});
test('qué precio se declara: con documento, autorizado y una sola decisión por fecha', () => {
  const K = { codigo: '' as const, precio: 'referencia' as const, desde: '2026-06-01', hasta: '2026-12-31', respaldo: 'Respuesta ficticia', autoriza: 'Gerencia' }; const c = conCriterio(INICIAL, K); assert.equal(criterioDe(c, 'CAIPJ-ACS', '2026-07-01')?.precio, 'referencia'); assert.equal(criterioDe(c, 'CAIPJ-ACS', '2027-01-01'), null); assert.throws(() => conCriterio(c, { ...K, codigo: 'CAIPJ-HIS', precio: 'fiscal' }), /Ya hay una decisión/); assert.throws(() => conCriterio(INICIAL, { ...K, respaldo: '' }), /documento/); assert.throws(() => conCriterio(INICIAL, { ...K, autoriza: '' }), /Gerencia/);
});

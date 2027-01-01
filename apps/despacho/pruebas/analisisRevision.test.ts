import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { balanceJornada, clase, conclusion, efectoFicha, faltaEn, revisionPosible, textoIncidencias, tresDelCertificado, type ParametroFicha } from '../src/lib/analisis.ts';
import { mismaPlaca } from '../src/lib/porteria.ts';

const par = (x: Partial<ParametroFicha>): ParametroFicha => ({ clave: 'h', etapa: 'planta', nombre: 'Humedad', unidad: '%', tipo: 'numero', minimo: null, maximo: null, aceptado: null, exigencia: 'obligatorio', accion: 'retener', frecuencia: 'Por lote', intervalo: null, en_certificado: true, ...x } as ParametroFicha);

test('solo la liberación vigente va en verde', () => {
  assert.equal(clase('Liberado vigente'), 'tag');
  assert.equal(clase('Liberado histórico'), 'tag light'); assert.equal(clase('Revisión requerida'), 'note'); assert.equal(clase('Retenido'), 'tag bad'); assert.equal(clase('Documental histórico'), 'tag light');
});

test('revisar: la decide Calidad en el lote que corresponde y nunca en lugar de la evidencia', () => {
  const m = (lote_id: string, resuelve: 'revision' | 'evidencia') => ({ motivo: 'x', resuelve, lote_id, lote: lote_id.toUpperCase() });
  assert.equal(revisionPosible([], 'a').puede, false);
  assert.equal(revisionPosible([m('a', 'revision')], 'a').puede, true);
  assert.match(revisionPosible([m('a', 'revision'), m('a', 'evidencia')], 'a').porque!, /no la reemplaza/);
  const s = revisionPosible([m('s', 'revision')], 'a'); assert.equal(s.puede, false); assert.equal(s.silo!.lote, 'S');
  assert.equal(revisionPosible([m('a', 'revision'), m('s', 'revision')], 'a').puede, false, 'primero el silo: la base tampoco lo admite');
});

test('cero incidencias operativas se dice junto con lo que falta', () => {
  assert.equal(textoIncidencias([]), 'Sin incidencias abiertas');
  assert.equal(textoIncidencias([{ categoria: 'documental' }, { categoria: 'documental' }, { categoria: 'cobertura' }]), '0 operativas · 2 de documentación · 1 de cobertura');
  assert.equal(textoIncidencias([{ categoria: 'operativa' }]), '1 operativa');
});

test('la jornada se cuadra contra lo registrado, sin restar dos veces', () => {
  assert.equal(balanceJornada({ consumo_kg: 1000, producto_kg: 900, subproducto_kg: 60.5 }), 39.5);
  assert.equal(balanceJornada({ consumo_kg: 1000, producto_kg: 700, subproducto_kg: 300 }), 0);
});

test('resultado, respaldo y aptitud son tres respuestas', () => {
  const r = [{ obligatorio: true, valor: 5, dictamen: 'conforme' }];
  assert.deepEqual(tresDelCertificado(r, [], []), { resultado: 'Conforme', respaldo: 'Completo', aptitud: 'Completo' });
  assert.deepEqual(tresDelCertificado(r, ['El lote no está liberado'], ['documento adjunto']), { resultado: 'Conforme', respaldo: 'Incompleto', aptitud: 'Pendiente' });
  assert.equal(tresDelCertificado([{ obligatorio: true, valor: 5, dictamen: 'sin_limite' }], ['x'], []).resultado, 'Sin límite aprobado');
  assert.equal(tresDelCertificado([{ obligatorio: true, valor: null, dictamen: 'pendiente' }], ['x'], []).resultado, 'Sin resultados');
});

test('un informe sin límites conservados no se llama conforme', () => {
  assert.equal(conclusion([], { a: 1 }), 'Límites no conservados'); assert.equal(conclusion([], {}), 'Documental');
});

test('ficha vigente incompleta: un límite detiene el certificado; una frecuencia, no', () => {
  const e = efectoFicha({ parametros: [par({}), par({ clave: 'p', nombre: 'Proteína' }), par({ clave: 's', nombre: 'Selección', tipo: 'proceso' })], condiciones: [] });
  assert.equal(e.length, 2); assert.match(e[0]!.falta, /Humedad y Proteína: sin límite/); assert.match(e[0]!.efecto, /certificado no se emite/); assert.match(e[1]!.efecto, /No impide/);
  assert.deepEqual(efectoFicha({ parametros: [par({ maximo: 9 })], condiciones: [] }), []);
});

test('la placa se encuentra aunque se escriba con guion, espacio o minúsculas', () => {
  assert.equal(mismaPlaca('1234-XYZ', '1234 xyz'), true); assert.equal(mismaPlaca('1234XYZ', '999'), false); assert.equal(mismaPlaca(null, '1'), false); assert.equal(mismaPlaca('1234XYZ', ' - '), false);
});

test('13: la ruta de AN-05 acepta todos los filtros de Calidad que ofrece la pantalla', () => {
  const pantalla = readFileSync('src/app/(panel)/calidad/an/Historial.tsx', 'utf8'); const ruta = readFileSync('src/app/(panel)/calidad/historial/page.tsx', 'utf8');
  const lista = pantalla.slice(pantalla.indexOf('value={f.calidad}')); const ofrece = [...lista.slice(0, lista.indexOf('</select>')).matchAll(/<option value="(\w+)"/g)].map((m) => m[1]!);
  assert.ok(ofrece.length >= 6); for (const o of ofrece) assert.ok(ruta.includes(`'${o}'`), o);
});

test('rojo fenol sin marcha declarada: punto de proceso pendiente, con fundamento escrito', () => {
  const r = [{ requisito: 'Rojo fenol por revisar: la muestra no tiene marcha declarada que la respalde', cumple: false, exige_motivo: true }];
  assert.equal(faltaEn(r, 'proceso').length, 1); assert.equal(faltaEn(r, 'producto').length, 0);
});

test('una salida confirmada no lleva el color de un pendiente', () => {
  assert.equal(clase('Salida registrada'), 'tag'); assert.equal(clase('Anterior a Portería'), 'tag light'); for (const t of ['Salida sin marcar', 'Puerta sin marcar', 'Salió sin liberar']) assert.equal(clase(t), 'note');
});

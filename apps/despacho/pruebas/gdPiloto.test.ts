import assert from 'node:assert/strict';
import { test } from 'node:test';
import { acordar, aumentos, unirCuf, zonaCuf } from '../src/lib/gd/lectura/ampliada.ts';
import type { Palabra } from '../src/lib/gd/lectura/interpretar.ts';
import { compararCuf, composicion, discrepa, faltan, porcentaje, repetidas, resumenEnTexto, resumir, revisada, type Marca, type Probada } from '../src/lib/gd/lectura/resumen.ts';
import { cufFicticio } from './facturasFicticias.ts';
import fs from 'node:fs';

const K = cufFicticio(74); const pal = (t: string, x: number, y: number, w = t.length * 10): Palabra => ({ t, x, y, w, h: 20 }); const hoja = (...palabras: Palabra[]) => ({ n: 1, ancho: 1600, palabras });
test('segunda lectura: encuentra el lugar del CUF por su rótulo, por su forma, o por los dos', () => {
  const bloque = [pal(K.slice(0, 19), 1200, 100), pal('FC7A927BOlFEFEDSCIA', 1200, 130), pal(K.slice(38), 1200, 160)]; const z = zonaCuf(hoja(pal('NIT', 1000, 40), pal('1000000600', 1200, 40), pal('AUTORIZACIÓN', 1000, 100), ...bloque))!;
  assert.ok(z.x < 1200 && z.x > 1130 && z.y < 100 && z.y > 60 && z.y + z.h > 180 && z.x + z.w > 1390, JSON.stringify(z)); assert.equal(z.letra, 20);
  const sin = zonaCuf(hoja(pal('1000000600', 1200, 40), ...bloque))!; assert.ok(sin.y > 60 && sin.y < 100 && sin.y + sin.h > 180); const solo = zonaCuf(hoja(pal('AUTORIZACION', 1000, 100)))!; assert.ok(solo.x > 1100 && solo.x + solo.w === 1600);
  assert.equal(zonaCuf(hoja(pal('1000000600', 1200, 40), pal('EMPRESA', 10, 40), pal('C-01', 10, 90), pal('AB12', 900, 90))), null); assert.ok(aumentos(20).every((a) => a >= 1 && a <= 6)); assert.equal(new Set(aumentos(20)).size, 3);
});
test('segunda lectura: solo cuenta lo completo, y si dos completas se contradicen no elige', () => {
  const r = [K.slice(0, 19), K.slice(19, 38), K.slice(38)]; assert.equal(unirCuf(r), K); assert.equal(unirCuf(['1074', ...r, 'ABCDEF']), K); assert.equal(unirCuf([r[0]!, r[1]!.slice(1), r[2]!]), ''); assert.equal(unirCuf([r[0]!, r[1]!, r[2]!.slice(0, -1)]), ''); assert.equal(unirCuf([]), '');
  const otro = `${K.slice(0, -1)}${K.endsWith('A') ? 'B' : 'A'}`; assert.deepEqual(acordar([K, '', K]), { cuf: K, contradice: false }); assert.deepEqual(acordar([K, otro]), { cuf: '', contradice: true }); assert.deepEqual(acordar(['', K.slice(0, -1)]), { cuf: '', contradice: false });
});
test('segunda lectura: no recibe ni nombra al QR', () => {
  const f = fs.readFileSync(new URL('../src/lib/gd/lectura/ampliada.ts', import.meta.url), 'utf8').replace(/\/\*[\s\S]*?\*\//g, ''); assert.ok(!/qr/i.test(f));
  const l = fs.readFileSync(new URL('../src/lib/gd/lectura/leer.ts', import.meta.url), 'utf8'); const a = l.slice(l.indexOf('const ampliar ='), l.indexOf('const qrDe =')); assert.ok(a.length > 200 && !/qr|lecturas/i.test(a.replace(/\/\/.*/g, ''))); const u = l.slice(l.indexOf('for (const [n, otras] of ampliadas)'), l.indexOf('datos.cuf = ')); assert.ok(u.length > 100 && !/qr|lecturas/i.test(u));
});

let serie = 1000;
const una = (m: Partial<Probada> = {}, marcas: Record<string, Marca> = {}): Probada => { const n = ++serie; const k = cufFicticio(n); return { formato: 'digital', leida: true, parcial: false, aviso: false, qr_ajeno: false, segundos: 1, qr: k, texto: k, igual: '', resolvio: '', huella: `h${n}`, respaldo: '', ...m, marcas: { cuf: 'bien', total: 'bien', flete: 'no figura', ...marcas } }; };
const exporta = (m: Partial<Probada> = {}, x: Record<string, Marca> = {}) => { const k = cufFicticio(++serie, { sector: 3 }); return una({ qr: k, texto: k, ...m }, x); };
const veces = (n: number, m?: Partial<Probada>, x?: Record<string, Marca>) => Array.from({ length: n }, () => una(m, x)); const muestra = () => [...veces(8), ...Array.from({ length: 5 }, () => exporta({ formato: 'escaneada' })), ...veces(3, { formato: 'escaneada' }), ...veces(4, { formato: 'foto' })];
const texto = (xs: Probada[]) => resumenEnTexto(resumir(xs)!, { cuf: 'CUF', total: 'Total', flete: 'Flete' }, { Navegador: 'x' });
test('definitivo solo con la muestra completa y todo revisado; si no, parcial y dice qué falta', () => {
  const m = muestra(); assert.deepEqual([resumir(m)!.definitivo, resumir(m)!.falta], [true, []]); assert.match(texto(m), /^RESUMEN.*\nDEFINITIVO/); assert.ok(!/PARCIAL/.test(texto(m)));
  m[3]!.marcas.total = 'sin revisar'; const r = resumir(m)!; assert.deepEqual([r.definitivo, r.revisadas, r.pendientes, r.falta], [false, 19, 1, ['terminar de revisar 1']]); assert.match(texto(m), /PARCIAL\. NO ES DEFINITIVO\. Falta: terminar de revisar 1/); assert.ok(!/\nDEFINITIVO/.test(texto(m)));
  m[3]!.marcas.total = 'mal'; assert.equal(resumir(m)!.definitivo, true); assert.equal(resumir(m)!.campos.total!.todas!.bien, 19); // se recalcula con cada cambio
  assert.match(resumir(muestra().slice(1))!.falta.join(), /1 de las 20 facturas/); const sinFotos = muestra().map((x) => (x.formato === 'foto' ? { ...x, formato: 'digital' as const } : x)); assert.deepEqual(resumir(sinFotos)!.falta, ['en la muestra: 3 fotografías']); assert.equal(composicion(sinFotos).find((x) => x.nombre === 'fotografías')!.faltan, 3);
  assert.equal(resumir(veces(4)), null);
});
test('sin revisión humana dice «Sin evaluar», nunca cero ni cien', () => {
  const t = texto(veces(20, {}, { cuf: 'sin revisar', total: 'sin revisar', flete: 'sin revisar' })); for (const x of [/Todos los datos: Sin evaluar/, /mal leídos sin que el programa avisara: Sin evaluar/, /CUF: Sin evaluar/, /Total: Sin evaluar/, /Revisadas: 0\. Pendientes: 20/, /PARCIAL/]) assert.match(t, x); assert.ok(!/100 %|: 0 %/.test(t));
  assert.equal(porcentaje({ bien: 0, evaluadas: 0 }), 'Sin evaluar'); assert.equal(porcentaje({ bien: 2999, evaluadas: 3000 }), '99,9 % (2999 de 3000)'); assert.equal(porcentaje({ bien: 0, evaluadas: 4 }), '0 % (0 de 4)');
});
test('exactitud por campo y por formato; un grupo de una o dos no se muestra solo', () => {
  const m = muestra(); m[0]!.marcas.total = 'mal'; m[9]!.marcas.total = 'mal'; m[9]!.aviso = true; const r = resumir(m)!; assert.deepEqual(r.campos.total!.digitales, { bien: 7, evaluadas: 8, no_figura: 0, sin_revisar: 0 }); assert.deepEqual(r.campos.flete!.todas, { bien: 0, evaluadas: 0, no_figura: 20, sin_revisar: 0 });
  assert.equal(r.errores_sin_aviso, 1); assert.deepEqual(Object.fromEntries(Object.entries(r.por_formato).map(([k, x]) => [k, x.sin_aviso])), { digitales: 1, escaneadas: 0, 'fotografías': 0 }); assert.match(texto(m), /Total: 90 % \(18 de 20\)\n {3}digitales: 87,5 % \(7 de 8\)/);
  const pocas = resumir([...veces(6), ...veces(1, { formato: 'foto' }), ...veces(1, { formato: 'escaneada' })])!; assert.deepEqual(pocas.formatos, { 'digitales y otras': 8 }); assert.deepEqual(Object.keys(pocas.campos.total!), ['todas']);
  assert.match(texto(m), /Flete: ninguna factura lo trae\n/); const f = muestra(); for (const x of f.slice(0, -2)) if (x.formato === 'foto') x.marcas.total = 'no figura'; assert.match(texto(f), /fotografías: menos de 3 evaluadas/);
  assert.deepEqual(resumir([...veces(6), ...veces(4, { texto: '' }), ...veces(1, { texto: cufFicticio(9) })])!.cuf.resto, { 'solo el QR y otras': 5 });
  const t = texto(m) + JSON.stringify(r); for (const x of m) assert.ok(!t.includes(x.qr) && !t.includes(x.qr.slice(-15)) && !t.includes(x.huella)); assert.ok(!t.includes('1000000600'));
});
test('repetidas: mismo archivo, o mismo CUF aunque su final se haya leído mal; se cuentan una vez', () => {
  const a = una(); const b = una({ qr: a.qr, texto: a.texto }); const c = una({ huella: a.huella, qr: '', texto: '' }); const d = una({ qr: '', texto: `${a.qr.slice(0, -1)}${a.qr.endsWith('A') ? 'B' : 'A'}` }); const e = una(); const f = una({ qr: '', texto: '', respaldo: 'n1|2|3' }); const g = una({ qr: '', texto: '', respaldo: 'n1|2|3' }); const h = una({ qr: '', texto: '' });
  assert.deepEqual(repetidas([a, b, c, d, e, f, g, h]), [-1, 0, 0, 0, -1, -1, 5, -1]); const r = resumir([...muestra(), b, a, b])!; assert.deepEqual([r.muestra, r.repetidas], [21, 2]); const m = muestra(); assert.deepEqual([resumir([...m, m[0]!])!.muestra, resumir([...m, m[0]!])!.definitivo], [20, true]);
  assert.deepEqual([resumir([...muestra().slice(1), m[1]!, m[1]!])!.muestra, resumir([...muestra().slice(1), m[1]!, m[1]!])!.repetidas], [20, 1]); assert.equal(resumir([...muestra().slice(0, 19)].map((x, i, y) => (i === 18 ? { ...y[0]! } : x)))!.muestra, 18);
});
test('una discrepancia bloquea hasta que Contabilidad o Gerencia la resuelva', () => {
  const otro = cufFicticio(5); const m = muestra(); m[0] = una({ texto: otro }, { cuf: 'sin revisar' }); assert.ok(discrepa(m[0])); assert.equal(faltan(m[0]), 2); m[0].igual = 'qr'; m[0].marcas.cuf = 'bien'; assert.equal(revisada(m[0]), false); let r = resumir(m)!; assert.equal(r.definitivo, false); assert.ok(r.falta.includes('resolver discrepancias del CUF')); assert.equal(r.cuf.confirmadas_a_mano, 19);
  m[0].resolvio = 'contabilidad'; r = resumir(m)!; assert.deepEqual([revisada(m[0]), r.definitivo, r.cuf.discrepancias, r.cuf.sin_resolver, r.cuf.confirmadas_a_mano], [true, true, 1, 0, 20]); assert.match(texto(m), /Discrepancias: menos de 3\. Sin resolver por Contabilidad o Gerencia: ninguna/); assert.match(texto(m), /leídos iguales por el programa: 19 de 20\n/); assert.ok(!/distintas/.test(texto(m).split('leídos iguales')[1]!));
  // Si la persona ve que el QR no dice lo impreso, también es una discrepancia, aunque el programa haya leído lo mismo dos veces.
  m[1]!.marcas.cuf = 'mal'; assert.equal(revisada(m[1]!), false); m[1]!.igual = 'ninguno'; m[1]!.resolvio = 'gerencia'; assert.equal(revisada(m[1]!), true); assert.equal(discrepa(una({ qr: '' }, { cuf: 'mal' })), false);
});
test('largo del CUF: diez QR completos que una persona halló idénticos al impreso; uno en contra basta para negarlo', () => {
  const regla = (x: Probada[]) => resumir(x)!.cuf.regla_de_15; const corto = (n: number) => { const k = cufFicticio(n).slice(0, -1); return una({ qr: k, texto: '' }); };
  assert.equal(regla(veces(9, { texto: '' })), 'faltan facturas'); assert.equal(regla(Array.from({ length: 10 }, () => una({ texto: '' }))), 'confirmada'); assert.equal(regla([...veces(12), corto(31)]), 'no se cumple'); assert.equal(regla(veces(12, {}, { cuf: 'sin revisar' })), 'faltan facturas');
  assert.equal(regla(veces(12, { qr: '' })), 'faltan facturas'); assert.equal(regla(veces(12, { igual: 'ninguno', resolvio: 'gerencia' }, { cuf: 'mal' })), 'faltan facturas'); const a = una(); assert.equal(regla([...veces(9), a, { ...a }]), 'confirmada'); assert.equal(regla([...veces(8), a, { ...a }]), 'faltan facturas');
  assert.equal(regla([...veces(9), una({ texto: cufFicticio(6), igual: 'qr' })]), 'faltan facturas'); assert.equal(regla([...veces(9), una({ texto: cufFicticio(6), igual: 'qr', resolvio: 'contabilidad' })]), 'confirmada'); assert.match(texto(veces(12)), /no valida ninguna factura/);
});
test('comparación del QR con lo impreso', () => {
  assert.deepEqual([compararCuf(K, K), compararCuf(K, K.slice(0, -1)), compararCuf(K.slice(0, -1), K), compararCuf(K, ''), compararCuf('', K), compararCuf('', ''), compararCuf(K, cufFicticio(75))], ['iguales', 'el texto está recortado', 'el QR está recortado', 'solo el QR', 'solo el texto', 'ninguna lectura', 'distintas']);
});

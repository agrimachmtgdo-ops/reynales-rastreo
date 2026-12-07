// Pruebas del lector: node --experimental-strip-types supabase/functions/tipo-cambio-bcb/lector.test.ts
import { readFileSync } from 'node:fs';
import { strict as assert } from 'node:assert';
import { leerPagina, decodificar } from './lector.ts';

const html = readFileSync(new URL('./prueba/pagina-2026-12-04.html', import.meta.url), 'utf8');
const l = leerPagina(html);
assert.equal(l.valor, 12.07);
assert.equal(l.vigencia, '2026-12-04');
assert.equal(l.corte, '2026-12-03');
assert.equal(l.dias.length, 6);
assert.deepEqual(l.dias[0], { fecha: '2026-06-27', valor: 9.73 });
assert.deepEqual(l.dias.at(-1), { fecha: '2026-12-04', valor: 12.07 });
assert.ok(l.dias.every((d, i, a) => i === 0 || a[i - 1].fecha < d.fecha), 'ordenados por fecha');

// Sin serie: entra solo el valor vigente.
const sinSerie = html.replace(/<div class="tco-daily-card">[\s\S]*<\/div><\/section>/, '</section>');
assert.deepEqual(leerPagina(sinSerie).dias, [{ fecha: '2026-12-04', valor: 12.07 }]);

// La página cambió de formato: error claro, nada inventado.
assert.throws(() => leerPagina('<html><body>Página en mantenimiento</body></html>'), /cambió el formato/);
assert.throws(() => leerPagina(html.replace(/VIGENCIA:[^<]*/, '')), /VIGENCIA/);
// Se contradice consigo misma: no se guarda.
assert.throws(() => leerPagina(html.replace('<td>viernes 4 de diciembre de 2026</td><td>12,07</td>', '<td>viernes 4 de diciembre de 2026</td><td>13,07</td>')), /contradice/);
// Fecha imposible en la serie: se ignora.
assert.equal(leerPagina(html.replace('lunes 29 de junio', 'lunes 31 de junio')).dias.length, 5);
// Página en Windows-1252.
const latin = Uint8Array.from(Buffer.from('<p>Última cotización Bs 12,07/$us VIGENCIA: VIERNES 4 DE DICIEMBRE DE 2026</p>', 'latin1'));
assert.equal(leerPagina(decodificar(latin)).valor, 12.07);
console.log('✔ lector del BCB: todas las pruebas pasaron');

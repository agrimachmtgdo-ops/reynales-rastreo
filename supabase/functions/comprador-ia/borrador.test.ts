// Pruebas del borrador «Cómo acercarnos»: node --experimental-strip-types supabase/functions/comprador-ia/borrador.test.ts
import { strict as assert } from 'node:assert';
import { costoUsd, ESQUEMA, mensajeUsuario, MODELO, revisarBorrador, SISTEMA, sistemaPara } from './borrador.ts';

assert.equal(MODELO, 'claude-opus-5-5');
assert.ok(SISTEMA.includes('No prometas descuentos'));
assert.deepEqual([...ESQUEMA.required], ['resumen', 'argumentos', 'preguntas', 'oferta', 'cuidados']);

// El mensaje lleva la ficha sin el borrador anterior.
const m = mensajeUsuario({ ruc: '20600506871', toneladas: 877, borrador: { contenido: 'viejo' } });
assert.ok(m.includes('"ruc":"20600506871"') && !m.includes('viejo') && m.startsWith('<ficha>'));

// Revisión: recorta y limita cantidades.
const b = revisarBorrador({
  resumen: '  Compra 877 t.  ', argumentos: ['a', '', 'b', 'c', 'd', 'e'], preguntas: ['¿Quién decide?'],
  oferta: { titulo: '4 camiones de prueba', detalle: 'Desde la lista.' }, cuidados: [],
});
assert.equal(b.resumen, 'Compra 877 t.');
assert.deepEqual(b.argumentos, ['a', 'b', 'c', 'd']);
assert.equal(b.oferta.titulo, '4 camiones de prueba');
assert.throws(() => revisarBorrador({ resumen: '', argumentos: [] }));

// Costo: 10.000 de entrada y 1.500 de salida = 0,04 + 0,03.
assert.equal(costoUsd(10_000, 1_500), 0.07);
console.log('ok - borrador «Cómo acercarnos»');

// Fase 0 B: el nombre de la empresa sale de la tabla empresa, no está fijo en las instrucciones.
assert.ok(!SISTEMA.includes('Reynales'), 'las instrucciones no traen el nombre fijo');
assert.ok(sistemaPara('Industrias Reynales').includes('Eres asesor comercial de Industrias Reynales'), 'pone el nombre de la base');
assert.ok(sistemaPara('  ').includes('Eres asesor comercial de la empresa') && !sistemaPara(null).includes('{{empresa}}'), 'sin nombre: «la empresa»');

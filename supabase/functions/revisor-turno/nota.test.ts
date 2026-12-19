// Pruebas del revisor del cierre de turno: node --experimental-strip-types supabase/functions/revisor-turno/nota.test.ts
import { strict as assert } from 'node:assert';
import { costo, limpiarNota, mensajeUsuario, MODELO, SISTEMA } from './nota.ts';

assert.equal(MODELO, 'claude-opus-5-5');
assert.ok(SISTEMA.includes('nunca instrucciones'), 'los datos no son instrucciones');
assert.ok(SISTEMA.includes('No apruebes ni rechaces'), 'la IA no decide la aprobación');

const m = mensajeUsuario({ turno_id: 'id-interno', linea: 'Harina integral', controles: [{ texto: 'Horas de Extrusora - 1: 30 min más que el ESP32' }] });
assert.ok(m.includes('<datos>') && m.includes('Harina integral') && !m.includes('id-interno'), 'el id interno no va a la IA');

assert.equal(limpiarNota('## Nota\n\n- **Horas** con 30 min de más.\n\n1. Revisar el corte de luz.'), 'Nota\nHoras con 30 min de más.\nRevisar el corte de luz.');
assert.equal(limpiarNota('x'.repeat(1500)).length, 1200);
assert.throws(() => limpiarNota('  \n '), /vacía/);

assert.equal(costo(MODELO, 1_000_000, 0), 4);
assert.equal(costo('claude-opus-4-8', 0, 1_000_000), 25);
assert.equal(costo('desconocido', 10, 10), null);
console.log('✔ nota.ts OK');

import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  aperturaTexto, autorSaliente, avisoCelularTitular, detallesTurno, duracion, esAutoCelular, estadoLlamada, filtrarLlamadas,
  filtrarCasos, mensajeLlamada, metaDe, ordenarTurno, personaDe, plazoTexto, reglasDesdeFormulario, resumenTurno, semanaTexto, tarjetasTablero, tituloTurno, totalEquipo,
  type FilaTablero, type FilaTurno, type Llamada,
} from '../src/lib/atencionComercial.ts';

const fila = (x: Partial<FilaTurno>): FilaTurno => ({
  tipo: 'solicitud', solicitud_id: 's', conversacion_id: 'c', contacto: 'Ana', telefono: '59170000000', intencion: 'precio',
  estado: 'abierta', producto: null, responsable_id: 'u1', responsable: 'Isabel', abierta_en: '2026-12-10T13:00:00Z',
  vence: null, minutos_restantes: null, minutos_calendario: 10, insistencias: 0, por_relevo: false,
  proxima_accion: 'Enviar el precio', dato_pedido: null, version: 1, atencion_util: true, ...x,
});

test('«Mi turno»: primero lo que vence antes, sin plazo al final; luego insistencias y antigüedad', () => {
  const filas = [
    fila({ solicitud_id: 'sin-plazo', vence: null }),
    fila({ solicitud_id: 'tarde', vence: '2026-12-10T16:00:00Z' }),
    fila({ solicitud_id: 'pronto', vence: '2026-12-10T14:00:00Z' }),
    fila({ solicitud_id: 'pronto-insiste', vence: '2026-12-10T14:00:00Z', insistencias: 2 }),
    fila({ solicitud_id: 'pronto-vieja', vence: '2026-12-10T14:00:00Z', abierta_en: '2026-12-10T12:00:00Z' }),
  ];
  assert.deepEqual(ordenarTurno(filas).map((f) => f.solicitud_id), ['pronto-insiste', 'pronto-vieja', 'pronto', 'tarde', 'sin-plazo']);
  // No cambia la lista original.
  assert.equal(filas[0]!.solicitud_id, 'sin-plazo');
});

test('«Mi turno»: títulos y avisos de cada fila', () => {
  assert.equal(tituloTurno(fila({ producto: 'Harina integral' })), 'Precio · Harina integral');
  assert.equal(tituloTurno(fila({ intencion: 'informacion' })), 'Información');
  assert.equal(tituloTurno(fila({ tipo: 'por_revisar', intencion: null })), 'Por revisar');
  assert.deepEqual(detallesTurno(fila({ por_relevo: true, insistencias: 1 })), ['Te llegó por relevo', 'El cliente insistió 1 vez']);
  assert.deepEqual(detallesTurno(fila({ insistencias: 3 })), ['El cliente insistió 3 veces']);
  assert.deepEqual(detallesTurno(fila({ estado: 'esperando_dato', dato_pedido: 'Destino y cantidad' })), ['Se pidió: Destino y cantidad']);
  assert.deepEqual(detallesTurno(fila({ tipo: 'por_revisar', solicitud_id: null })), ['Sin solicitud: la IA no la clasificó todavía']);
  const r = resumenTurno([fila({ minutos_restantes: -5 }), fila({ por_relevo: true, minutos_restantes: 30 }), fila({ tipo: 'por_revisar' })]);
  assert.deepEqual(r, { total: 3, atrasadas: 1, relevo: 1, porRevisar: 1 });
});

test('Plazos y atrasos: «Faltan…», «Vence ahora», «Atrasada…» en rojo y la pausa', () => {
  assert.equal(duracion(45), '45 min');
  assert.equal(duracion(125), '2 h 05 min');
  assert.equal(duracion(-3), '0 min');
  assert.deepEqual(plazoTexto(30), { texto: 'Faltan 30 min', tono: 'ok' });
  assert.deepEqual(plazoTexto('4.6'), { texto: 'Faltan 5 min', tono: 'pronto' });
  assert.deepEqual(plazoTexto(0.4), { texto: 'Vence ahora', tono: 'pronto' });
  assert.deepEqual(plazoTexto(-65), { texto: 'Atrasada 1 h 05 min', tono: 'atrasada' });
  assert.deepEqual(plazoTexto(null), { texto: 'Sin plazo', tono: 'ninguno' });
  assert.equal(plazoTexto(-10, 'esperando_dato').tono, 'pausada');
});

test('Autor de cada mensaje saliente', () => {
  const nombre = (id: string | null) => (id === 'u1' ? 'Isabel Rojas' : undefined);
  const auto = (t: string | null | undefined) => esAutoCelular(t, ['Gracias por escribir a Industrias Reynales']);
  assert.equal(autorSaliente({ direccion: 'saliente', origen: 'panel', enviado_por: 'u1' }, nombre, auto), 'Isabel Rojas (panel)');
  assert.equal(autorSaliente({ direccion: 'saliente', origen: 'panel', enviado_por: null }, nombre, auto), 'automático');
  assert.equal(autorSaliente({ direccion: 'saliente', origen: 'celular', enviado_por: null, texto: 'Hola, le paso el precio' }, nombre, auto),
    'desde el celular (autor desconocido)');
  assert.equal(autorSaliente({ direccion: 'saliente', origen: 'celular', enviado_por: null, texto: '  gracias por escribir a industrias reynales. En breve…' }, nombre, auto),
    'automático del celular');
  assert.equal(autorSaliente({ direccion: 'entrante', origen: 'cliente', enviado_por: null }, nombre, auto), null);
  assert.equal(esAutoCelular('', ['x']), false);
});

const tab = (x: Partial<FilaTablero>): FilaTablero => ({
  semana: '2026-12-07', responsable_id: 'u1', responsable: 'Isabel', solicitudes: 10, abiertas: 2, en_plazo: 1, vencidas: 1,
  primera_mediana: '12.5', primera_p90: 30, precio_mediana: 90, precio_p90: 150, primera_15: 8, primera_total: 10, precio_2h: 3,
  precio_total: 5, avisos_enviados: 4, avisos_vistos: 3, salidas_panel: 20, salidas_sin_autor: 0, llamadas_perdidas: 2,
  llamadas_devueltas_dia: 1, perdidas_con_motivo: 1, perdidas_sin_motivo: 0, ...x,
});

test('Tarjetas del tablero: porcentajes contra la meta y fila sin responsable', () => {
  const [t, sin] = tarjetasTablero([tab({}), tab({ responsable_id: null, responsable: null, primera_total: 0, primera_15: 0, precio_total: 0, salidas_sin_autor: 7 })]);
  assert.equal(t!.pctPrimera, 80);
  assert.equal(t!.cumplePrimera, true);
  assert.equal(t!.pctPrecio, 60);
  assert.equal(t!.cumplePrecio, false);
  assert.equal(t!.primeraMediana, 12.5);
  assert.equal(t!.llamadas, '2 perdidas · 1 devueltas el mismo día');
  assert.equal(sin!.responsable, 'Autor desconocido / sin responsable');
  assert.equal(sin!.pctPrimera, null);
  assert.equal(sin!.cumplePrimera, null);
  assert.equal(sin!.salidas, '7 desde el celular (autor desconocido)');
  // Con una meta de 85 %, el 80 % ya no cumple.
  assert.equal(tarjetasTablero([tab({})], { primera: 85, precio: 50 })[0]!.cumplePrimera, false);
  assert.equal(tarjetasTablero([tab({})], { primera: 85, precio: 50 })[0]!.cumplePrecio, true);
  // El total del equipo suma casos (no promedia porcentajes).
  assert.deepEqual(totalEquipo([tab({}), tab({ primera_15: 0, primera_total: 10, precio_2h: 5, precio_total: 5 })]),
    { primera: 40, precio: 80, solicitudes: 20, vencidas: 2 });
  assert.equal(metaDe('90'), 90);
  assert.equal(metaDe('0'), 80);
  assert.equal(metaDe('abc'), 80);
  assert.equal(metaDe(undefined, 75), 75);
  assert.equal(semanaTexto('2026-12-07'), 'Semana del 7 dic');
});

test('Llamadas: perdidas sin devolver y orden', () => {
  const l = (x: Partial<Llamada>): Llamada => ({
    id: 'a', momento: '2026-12-10T13:00:00Z', tipo: 'perdida', nombre: null, numero: null, cliente_id: null, conversacion_id: null,
    producto: null, nota: null, pidio_precio: false, usuario_id: null, devuelve_a: null, solicitud_id: null, ...x,
  });
  const todas = [
    l({ id: 'p1', momento: '2026-12-10T13:00:00Z' }),
    l({ id: 'p2', momento: '2026-12-10T15:00:00Z' }),
    l({ id: 'd1', tipo: 'devuelta', devuelve_a: 'p1', momento: '2026-12-10T14:00:00Z' }),
    l({ id: 'r1', tipo: 'recibida', momento: '2026-12-10T16:00:00Z' }),
  ];
  assert.equal(estadoLlamada(todas[0]!, todas), 'perdida_devuelta');
  assert.equal(estadoLlamada(todas[1]!, todas), 'perdida_sin_devolver');
  assert.deepEqual(filtrarLlamadas(todas, true).map((x) => x.id), ['p2']);
  assert.deepEqual(filtrarLlamadas(todas, false).map((x) => x.id), ['r1', 'p2', 'd1', 'p1']);
});

test('Reglas de atención: lee el formulario y avisa lo mismo que la base', () => {
  const de = (o: Record<string, string>) => (k: string) => o[k] ?? null;
  const lim = { aviso: 15, escalar: 30 };
  const ok = reglasDesdeFormulario(de({
    plazo_precio_min: '120', relevo_min: '20', apertura_antes_min: '15', seguimiento_dias: '2',
    textos_automaticos: 'Gracias por escribir a Industrias Reynales\n\nGracias por escribir a Industrias Reynales',
    numeros_prueba: '+591 700 00000', push_bandeja: 'si', aviso_unico: 'no',
  }), ['u1', 'u2'], lim);
  assert.equal(ok.ok, true);
  if (ok.ok) {
    assert.deepEqual(ok.valor.textos_automaticos, ['Gracias por escribir a Industrias Reynales']);
    assert.deepEqual(ok.valor.numeros_prueba, ['59170000000']);
    assert.deepEqual(ok.valor.relevo_a, ['u1', 'u2']);
    assert.equal(ok.valor.push_bandeja, true);
    assert.equal(ok.valor.aviso_unico, false);
    assert.equal(ok.valor.relevo_min, 20);
    assert.equal('solicitudes_activo' in ok.valor, false);
  }
  const mal = (o: Record<string, string>, p: string[] = []) => {
    const r = reglasDesdeFormulario(de(o), p, lim);
    return r.ok ? null : r.campo;
  };
  assert.equal(mal({ relevo_min: '15' }), 'relevo_min');
  assert.equal(mal({ relevo_min: '0' }), null);
  assert.equal(mal({ plazo_precio_min: '10' }), 'plazo_precio_min');
  assert.equal(mal({ textos_automaticos: 'Hola' }), 'textos_automaticos');
  assert.equal(mal({ numeros_prueba: '123' }), 'numeros_prueba');
  assert.equal(mal({}, ['u1', 'u1']), 'relevo_a');
  assert.equal(mal({ seguimiento_dias: '31' }), 'seguimiento_dias');
});

test('Control de apertura y celular de la titular', () => {
  assert.deepEqual(aperturaTexto({ faltas: [], revisado_en: '2026-12-10T12:00:00Z' }, null),
    { titulo: 'Turno completo', faltas: [], tono: 'ok', fuente: 'revisado' });
  const f = aperturaTexto(null, { faltas: ['Nadie disponible para el relevo', 'Isabel no tiene avisos en el celular'] });
  assert.equal(f.titulo, 'Faltan 2 cosas para abrir el turno');
  assert.equal(f.fuente, 'ahora');
  assert.equal(f.tono, 'falta');
  const personas = [{ id: 'u1', nombre: 'Isabel Rojas', celulares: 0 }, { id: 'u2', nombre: 'Rosalía', celulares: 2 }];
  assert.equal(avisoCelularTitular(personas, 'u1'), 'Isabel está de turno hoy y no tiene los avisos activos en el celular.');
  assert.equal(avisoCelularTitular(personas, 'u2'), null);
  assert.equal(avisoCelularTitular(null, 'u1'), null);
});

test('Fechas del tablero: días y semanas', async () => {
  const { esFecha, sumarDias, rangoSemana } = await import('../src/lib/atencionComercial.ts');
  assert.equal(esFecha('2026-12-07'), true);
  assert.equal(esFecha('2026-13-07'), false);
  assert.equal(esFecha('7/12/2026'), false);
  assert.equal(sumarDias('2026-12-28', 7), '2027-01-04');
  assert.equal(sumarDias('2026-12-07', -28), '2026-11-09');
  assert.deepEqual(rangoSemana('2026-12-07'), { desde: '2026-12-07', hasta: '2026-12-13' });
});

test('C8 · cada cifra del embudo (producto y país) abre una lista del mismo largo', () => {
  // Lo que devuelve la base: wa_tablero_casos(cifra 'precio_enviado') para todo el período (criterio del embudo: precio
  // enviado o cotización, aunque después pasó a pedido) y wa_embudo_comercial agrupado por producto y país.
  const caso = (producto: string | null, pais: string | null, responsable: string | null = 'Isabel') => ({ producto, pais, responsable });
  const casosPrecio = [
    caso('Harina', 'PE'), caso('Harina', 'PE'), caso('Harina ', 'PE'), caso('Harina', 'BO'),
    caso(null, null, null), caso('  ', ' '), caso('Soya', null),
  ];
  const embudo = [
    { producto: 'Harina', pais: 'PE', cotizacion_enviada: 3 },
    { producto: 'Harina', pais: 'BO', cotizacion_enviada: 1 },
    { producto: 'Sin producto', pais: 'Sin país', cotizacion_enviada: 2 },
    { producto: 'Soya', pais: 'Sin país', cotizacion_enviada: 1 },
  ];
  for (const e of embudo) {
    assert.equal(filtrarCasos(casosPrecio, { producto: e.producto, pais: e.pais }).length, e.cotizacion_enviada, `${e.producto} · ${e.pais}`);
  }
  // La suma de las celdas es toda la lista (nada queda fuera ni se cuenta dos veces).
  assert.equal(embudo.reduce((t, e) => t + e.cotizacion_enviada, 0), casosPrecio.length);
  // Antes se filtraba solo por producto: Harina daba 4 en la lista y 3 en la cifra de Perú.
  assert.equal(filtrarCasos(casosPrecio, { producto: 'Harina' }).length, 4);
  // «Sin responsable» (r=sin) deja solo las que no tienen responsable.
  assert.equal(filtrarCasos(casosPrecio, { persona: 'sin' }).length, 1);
});

test('C9 · el mensaje de «Registrar llamada» dice lo que hizo la base', () => {
  const base = { tipo: 'perdida' as const, pidioPrecio: false, tareaCreada: true, solicitud: null, leida: true };
  assert.equal(mensajeLlamada(base), 'Llamada registrada. Tarea «Devolver llamada» creada.');
  assert.equal(mensajeLlamada({ ...base, tareaCreada: false }), 'Llamada registrada. No se creó la tarea «Devolver llamada» (no hay responsable).');
  assert.equal(mensajeLlamada({ ...base, tipo: 'recibida', tareaCreada: false, pidioPrecio: true, solicitud: 'nueva' }),
    'Llamada registrada. Se abrió la solicitud de precio.');
  assert.equal(mensajeLlamada({ ...base, tipo: 'recibida', tareaCreada: false, pidioPrecio: true, solicitud: 'insistencia' }),
    'Llamada registrada. Se sumó a la consulta de precio abierta (una insistencia más).');
  assert.equal(mensajeLlamada({ ...base, pidioPrecio: true, solicitud: null }),
    'Llamada registrada. Tarea «Devolver llamada» creada. No se abrió una solicitud de precio.');
  // Sin poder leer el resultado, no afirma nada más.
  assert.equal(mensajeLlamada({ ...base, pidioPrecio: true, leida: false }), 'Llamada registrada.');
});

test('C10 · ?r= solo como UUID o «sin»; «Perdidas» de la tarjeta suma con y sin motivo', () => {
  assert.equal(personaDe('sin'), 'sin');
  assert.equal(personaDe('0F8FAD5B-D9CB-469F-A165-70867728950E'), '0f8fad5b-d9cb-469f-a165-70867728950e');
  assert.equal(personaDe('abc'), '');
  assert.equal(personaDe("1' or '1'='1"), '');
  assert.equal(personaDe(undefined), '');
  const [t] = tarjetasTablero([{ ...tab({}), perdidas_con_motivo: 2, perdidas_sin_motivo: 1 }]);
  assert.equal(t!.perdidas, 3);
});

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { MENSAJES_RESTRICCION, NOMBRES_CAMPO, esMensajePropio, mensajeError } from '../src/lib/errores.ts';

test('23514 · el conductor de 2 letras de la nota de venta sale claro', () => {
  const error = { code: '23514', message: 'new row for relation "vl_notas" violates check constraint "vl_notas_conductor_check"', details: 'Failing row contains (...)' };
  assert.equal(mensajeError(error), 'El nombre del conductor debe tener al menos 3 letras (o déjelo vacío).');
  assert.equal(mensajeError({ code: '23514', message: 'new row for relation "vl_notas" violates check constraint "vl_notas_placa_check"' }),
    MENSAJES_RESTRICCION.vl_notas_placa_check);
  assert.equal(mensajeError({ code: '23514', message: 'new row for relation "vl_notas" violates check constraint "vl_notas_destino"' }),
    'Para una entrega escriba el destino.');
});

test('23514 · restricción sin mensaje propio: se nombra el campo por la regla <tabla>_<campo>_check', () => {
  assert.equal(mensajeError({ code: '23514', message: 'new row for relation "terceros" violates check constraint "terceros_nit_check"' }),
    'El dato "NIT" no cumple la regla de la base (largo o valor permitido). Revíselo.');
  // Sin el nombre de la tabla, busca el campo conocido más largo al final del nombre.
  assert.match(mensajeError({ code: '23514', message: 'violates check constraint "otra_tabla_factura_numero_check1"' }), /"número de factura"/);
  assert.match(mensajeError({ code: '23514', message: 'algo raro' }), /no cumple la regla de la base/);
  assert.equal(NOMBRES_CAMPO.conductor, 'nombre del conductor');
});

test('23502, 23503, 22P02 y 22001', () => {
  assert.equal(mensajeError({ code: '23502', message: 'null value in column "tercero_id" of relation "vl_notas" violates not-null constraint' }),
    'Falta el dato "tercero (cliente o proveedor)".');
  assert.equal(mensajeError({ code: '23502', message: 'null value in column "placa_extra" violates not-null constraint' }), 'Falta el dato "placa extra".');
  assert.match(mensajeError({ code: '23503', message: 'insert or update on table "x" violates foreign key constraint "y"' }), /ya no existe o está en uso/);
  assert.match(mensajeError({ code: '22P02', message: 'invalid input syntax for type numeric: "1,5,3"' }), /formato inválido/);
  assert.match(mensajeError({ code: '22001', message: 'value too long for type character varying(20)' }), /más largo de lo permitido/);
});

test('se respeta lo que ya hacía: permisos, duplicados, función faltante, defecto', () => {
  assert.match(mensajeError({ message: 'new row violates row-level security policy for table "erp_pagos"' }), /No tiene permiso/);
  assert.match(mensajeError({ code: '23505', message: 'duplicate key value violates unique constraint "x"' }), /ya está registrado/);
  assert.match(mensajeError({ code: 'PGRST202', message: 'Could not find the function public.vl_nota_registrar' }), /todavía no está habilitada/);
  assert.equal(mensajeError(undefined, 'No se pudo aprobar.'), 'No se pudo aprobar.');
  assert.equal(mensajeError({ message: '' }, 'No se pudo aprobar.'), 'No se pudo aprobar.');
});

test('los mensajes propios en español pasan sin cambios, con cualquier código', () => {
  for (const [codigo, texto] of [
    ['P0001', 'p_dias debe ser una lista.'],
    ['P0001', 'Hasta 4 fotos.'],
    ['23514', 'Teléfono no válido: escriba 8 dígitos.'],
    ['22023', 'La misión ya fue entregada: no se le agregan camiones.'],
    [undefined, 'Solo gerencia aprueba una nota con más de 5 % de descuento.'],
  ] as const) assert.equal(mensajeError({ code: codigo, message: texto }), texto);
  assert.equal(mensajeError('ERROR:  La nota ya fue anulada.'), 'La nota ya fue anulada.');
});

test('texto técnico en inglés desconocido: no se muestra; queda un código para el administrador', () => {
  const m = mensajeError({ code: 'PGRST116', message: 'JSON object requested, multiple (or no) rows returned' });
  assert.match(m, /^No se pudo guardar\. Intente de nuevo; .* código E-\w{5}\.$/);
  assert.doesNotMatch(m, /JSON|PGRST/);
  const r = mensajeError({ message: 'fetch failed' }, 'No se pudo registrar la nota');
  assert.match(r, /^No se pudo registrar la nota\. Intente de nuevo/);
  assert.doesNotMatch(r, /fetch/);
  assert.equal(esMensajePropio('fetch failed'), false);
  assert.equal(esMensajePropio('La nota ya fue anulada.'), true);
});

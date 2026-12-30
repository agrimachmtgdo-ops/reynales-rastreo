import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { antiguedad, avisosDe, campoDeHora, horaDeCampo, pasaDelPlazo, salidaDeFormulario, textoObjecion, textoPropio, type ObjecionLote } from '../src/lib/calidadSalidas.ts';
import { puedeAbrir } from '../src/lib/accesoPantallas.ts';
import type { Permisos } from '../src/lib/perfiles.ts';

const uuid = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
const hace = (h: number) => new Date(Date.now() - h * 3_600_000).toISOString();
const objecion = (o: Partial<ObjecionLote> = {}): ObjecionLote => ({ codigo: 'PRUEBA-1', causa: 'en análisis', falta: 'Calidad debe liberarlo', admite_excepcion: true, excepcion: null, impide: false, ...o });

test('la hora del campo es la de Bolivia y una fecha imposible no se corre de día', () => {
  assert.equal(horaDeCampo('2027-01-05T08:30'), '2027-01-05T12:30:00.000Z');
  assert.equal(campoDeHora('2027-01-05T02:30:00Z'), '2027-01-04T22:30');
  for (const v of ['2027-02-31T08:30', '2027-01-05', '', null, '05/01/2027 08:30']) assert.equal(horaDeCampo(v), null);
});

test('el aviso dice qué lote, en qué estado, qué falta y si hay excepción', () => {
  assert.equal(textoObjecion(objecion()), 'Lote PRUEBA-1, en análisis. Calidad debe liberarlo.');
  assert.match(textoObjecion(objecion({ excepcion: { numero: 7, estado: 'otorgada', vence_en: null } })), /Tiene la excepción 7 de Gerencia/);
  assert.match(textoObjecion(objecion({ excepcion: { numero: 7, estado: 'solicitada', vence_en: null } })), /espera la decisión de Gerencia/);
  assert.match(textoObjecion(objecion({ causa: 'rechazado', admite_excepcion: false })), /No admite excepción/);
  assert.deepEqual([null, 0, 1, 6].map(antiguedad), ['', 'de hoy', 'hace 1 día', 'hace 6 días']);
});

test('una excepción vale 24 horas como máximo', () => {
  const ahora = Date.parse('2027-01-05T12:00:00Z');
  assert.equal(pasaDelPlazo('2027-01-06T12:00:00Z', ahora), false);
  assert.equal(pasaDelPlazo('2027-01-06T12:01:00Z', ahora), true);
});

test('avisa antes de pulsar que nadie libera lo suyo, y antes de designar qué falta', () => {
  const p = { lote_id: uuid(1), motivo: 'fue jefe del turno que lo produjo', quien: 'Persona Dos (suplente de Calidad)' };
  assert.equal(textoPropio(p), 'Usted fue jefe del turno que lo produjo: no puede liberarlo. Puede hacerlo Persona Dos (suplente de Calidad).');
  assert.match(textoPropio(p, 'dictaminar'), /no puede dictaminarlo/);
  assert.match(textoPropio(p, 'excepcion'), /no puede otorgar su excepción/);
  const c = [{ id: uuid(2), nombre: 'Persona Dos', cargo: null, avisos: [] }];
  assert.deepEqual(avisosDe(c, uuid(2)), []);
  assert.equal(avisosDe(null, uuid(2)), null, 'sin lectura no se afirma que no hay avisos');
});

test('una sola pantalla enciende el control: Lotes solo lo lee', () => {
  const lee = (r: string) => readFileSync(new URL(`../src/${r}`, import.meta.url), 'utf8');
  for (const r of ['app/(panel)/lotes/page.tsx', 'app/(panel)/lotes/acciones.ts', 'lib/inventarioServidor.ts']) assert.doesNotMatch(lee(r), /lotes_bloquear_no_liberado/, r);
  assert.match(lee('app/(panel)/lotes/page.tsx'), /exi_politica_ver/);
});

test('una salida ocurrida pide hora real, responsable y motivo; la evidencia puede faltar', () => {
  const ahora = Date.parse('2027-01-05T20:00:00Z');
  const base: Record<string, string> = { asignacion: uuid(1), salida_efectiva: '2027-01-05T10:00', responsable: 'Jefe de turno', motivo: 'Salió con la garita vacía' };
  const enviar = (o: Record<string, string>) => salidaDeFormulario((k) => ({ ...base, ...o })[k] || null, ahora);
  assert.deepEqual(enviar({}), { ok: true, datos: { asignacion_id: uuid(1), salida_efectiva: '2027-01-05T14:00:00.000Z', responsable: 'Jefe de turno', motivo: 'Salió con la garita vacía', evidencia: [] } });
  for (const [o, campo] of [[{ salida_efectiva: '' }, 'salida_efectiva'], [{ salida_efectiva: '2027-01-05T18:00' }, 'salida_efectiva'], [{ responsable: '' }, 'responsable'], [{ motivo: 'corto' }, 'motivo']] as const) {
    const r = enviar(o);
    assert.equal(!r.ok && r.campo, campo);
  }
  assert.equal(enviar({ asignacion: 'x' }).ok, false);
  assert.deepEqual(enviar({ anterior: 'si', salida_efectiva: '' }), { ok: true, datos: { asignacion_id: uuid(1), evidencia: [] } }, 'lo ya marcado conserva su hora: solo se abre');
  assert.deepEqual((enviar({ asignacion: '', nota: uuid(2), placa: 'AAA111', conductor: 'Chofer' }) as { datos: object }).datos, {
    nota_id: uuid(2), salida_efectiva: '2027-01-05T14:00:00.000Z', responsable: 'Jefe de turno', motivo: 'Salió con la garita vacía', evidencia: [], placa: 'AAA111', conductor: 'Chofer' });
});

test('quién abre las dos pantallas nuevas', () => {
  const p = (perfiles: string[], usaPorteria: boolean) => ({ perfiles, usaPorteria, esAdmin: false, soloPorteria: false, cargoErp: null }) as unknown as Permisos;
  assert.equal(puedeAbrir('/almacen/salidas', p(['almacen'], true)), true);
  assert.equal(puedeAbrir('/almacen/salidas', p(['comercial'], false)), false);
  assert.equal(puedeAbrir('/existencias/excepciones', p(['almacen'], true)), true);
  assert.equal(puedeAbrir('/existencias/excepciones', p(['comercial'], false)), false);
});

function porteria(funciones: Record<string, unknown>) {
  const camion = { asignacion_id: uuid(1), placa: 'AAA111', chofer: 'Chofer de prueba', transportista: 'Transporte de prueba', destino: 'Destino', mision: 'M-1',
    presentacion: hace(5), llegada: hace(4), salida: null, salida_autorizada: null, puede_salir: false, faltantes: ['Calidad: lote PRUEBA-1 en análisis'] };
  const r = spawnSync(process.execPath, ['--conditions=react-server', '--no-warnings', fileURLToPath(new URL('./abrirPagina.mjs', import.meta.url))], {
    encoding: 'utf8', timeout: 60_000, maxBuffer: 20_000_000,
    input: JSON.stringify({ pagina: 'porteria/page.tsx', parametros: {}, tablas: [], funciones: {
      porteria_camiones: [camion], porteria_avisos: [{ asignacion_id: uuid(1), calidad: ['lote PRUEBA-1 en análisis'], carga: hace(2), puerta: null, viaje: null, viaje_sin_puerta: false }],
      porteria_excepciones: [], porteria_irregulares: [], vl_plantas_lista: [], ...funciones } }),
  });
  assert.equal(r.status, 0, r.stderr);
  const s = JSON.parse(r.stdout) as { errores: string[]; contenido: string };
  assert.deepEqual(s.errores, []);
  return s.contenido;
}

test('Portería dice qué falta y ofrece registrar la salida ya ocurrida', () => {
  const texto = porteria({
    calidad_antes_de_salir: [{ asignacion_id: uuid(1), nota_id: null, lote: 'PRUEBA-1', causa: 'en análisis', falta: 'Calidad debe liberarlo', admite_excepcion: true, excepcion: null, impide: true }],
    salidas_irregulares_lista: [{ id: null, numero: null, asignacion_id: uuid(3), nota_id: null, calculada: true, origen: 'viaje_sin_marca', estado: 'abierto', placa: 'CCC333', conductor: null, documento_viaje: 'M-3', viaje: hace(40),
      salida_efectiva: null, condiciones: ['Viaje iniciado sin marca de Portería'], evidencias: [], dias: 2, desde: hace(42), hasta: hace(1) }],
  });
  assert.match(texto, /No puede salir: falta Calidad/);
  assert.match(texto, /Lote PRUEBA-1, en análisis\. Calidad debe liberarlo\./);
  assert.match(texto, /Ya salió hace rato: registrar con su hora/);
  assert.match(texto, /Salidas por regularizar/);
  assert.match(texto, /CCC333/);
});

test('sin la migración, Portería queda como antes', () => {
  const falta = { casos: [{ error: { code: 'PGRST202', message: 'no existe' } }] };
  const texto = porteria({ calidad_antes_de_salir: falta, salidas_irregulares_lista: falta });
  assert.doesNotMatch(texto, /Salidas por regularizar|registrar con su hora/);
  assert.match(texto, /Lote sin liberar por Calidad: consulte antes de dar salida/);
  assert.match(texto, /Salió igual: registrar/);
});

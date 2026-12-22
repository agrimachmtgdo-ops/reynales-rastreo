import { test } from 'node:test';
import assert from 'node:assert/strict';
import { accionCamion, bloqueosVencidos, estadoCorto, franjaTablero, llegadaCorta, requiereAccion, seccionDe, tonoAccion, type CamionFranja } from '../src/lib/franjaTablero.ts';
import type { AsignacionEnVivo } from '../src/lib/tipos.ts';

const AHORA = Date.parse('2026-12-12T15:00:00Z');
const hace = (min: number) => new Date(AHORA - min * 60_000).toISOString();
const camion = (extra: Partial<AsignacionEnVivo> = {}) => ({
  id: 'a', etapa: 'en_ruta', ultima_senal: hace(2), tel_estado_en: hace(2), detenido_desde: null, emergencia_en: null, emergencia_motivo: null,
  desvio_desde: null, bloqueo_id: null, ...extra,
}) as AsignacionEnVivo;
const UMBRALES = { aviso: 120, alerta: 240 };

test('accionCamion: sin contacto más allá de la alerta roja es «llamar»; entre aviso y alerta, «sin_contacto»; antes, «sin_senal»', () => {
  assert.equal(accionCamion(camion({ ultima_senal: hace(300), tel_estado_en: hace(300) }), AHORA, 30, UMBRALES), 'llamar');
  assert.equal(accionCamion(camion({ ultima_senal: hace(150), tel_estado_en: hace(150) }), AHORA, 30, UMBRALES), 'sin_contacto');
  assert.equal(accionCamion(camion({ ultima_senal: hace(45), tel_estado_en: hace(45) }), AHORA, 30, UMBRALES), 'sin_senal');
  // Umbrales configurados, no fijos: con alerta a 1 h, 75 min ya es «llamar».
  assert.equal(accionCamion(camion({ ultima_senal: hace(75), tel_estado_en: hace(75) }), AHORA, 30, { aviso: 40, alerta: 60 }), 'llamar');
});

test('un camión con bloqueo_id no queda «para llamar» (sus alarmas están en pausa)', () => {
  const enBloqueo = camion({ ultima_senal: hace(600), tel_estado_en: hace(600), bloqueo_id: 'b1' });
  assert.equal(accionCamion(enBloqueo, AHORA, 30, UMBRALES), 'bloqueo');
  assert.equal(requiereAccion('bloqueo'), false);
  assert.equal(estadoCorto(enBloqueo, 'bloqueo', AHORA, UMBRALES), 'Bloqueo informado');
});

test('bloqueos: informado, pendiente de gestión y sin incidencias no se mezclan', () => {
  // Informado: registrado por despacho y dentro del plazo. Nunca en «Sin incidencias».
  const informado = camion({ bloqueo_id: 'b1' });
  assert.equal(seccionDe(accionCamion(informado, AHORA, 30, UMBRALES)), 'bloqueo');
  // Pendiente: el mismo bloqueo pasó el plazo de gestión.
  const vencidos = bloqueosVencidos([{ id: 'b1', inicio: hace(25 * 60) }, { id: 'b2', inicio: hace(60) }], 24, AHORA);
  assert.deepEqual([...vencidos], ['b1']);
  const vencido = accionCamion(informado, AHORA, 30, UMBRALES, vencidos);
  assert.equal(vencido, 'bloqueo_pendiente');
  assert.equal(seccionDe(vencido), 'accion');
  // Pendiente: lo avisó el chofer y nadie lo registró; cuando vence su aviso, vuelve a la clasificación normal.
  const aviso = { demora_motivo: 'bloqueo', demora_desde: hace(30), demora_hasta: hace(-90) } as Partial<AsignacionEnVivo>;
  const avisado = camion(aviso);
  assert.equal(accionCamion(avisado, AHORA, 30, UMBRALES), 'bloqueo_pendiente');
  assert.equal(estadoCorto(avisado, 'bloqueo_pendiente', AHORA), 'Bloqueo sin registrar');
  assert.equal(accionCamion(camion({ ...aviso, demora_hasta: hace(1) }), AHORA, 30, UMBRALES), null);
  assert.equal(accionCamion(camion({ ...aviso, demora_motivo: 'mecanico' }), AHORA, 30, UMBRALES), null);
  // Sin contacto largo gana al aviso de bloqueo: hay que llamar.
  assert.equal(accionCamion(camion({ ...aviso, ultima_senal: hace(300), tel_estado_en: hace(300) }), AHORA, 30, UMBRALES), 'llamar');
  // Sin señal reciente tampoco es «sin incidencias».
  assert.equal(seccionDe('sin_senal'), 'espera');
  assert.equal(seccionDe(accionCamion(camion(), AHORA)), 'sin_incidencias');
});

test('accionCamion: emergencia gana a todo; programado y en orden no piden nada', () => {
  assert.equal(accionCamion(camion({ emergencia_en: hace(1), bloqueo_id: 'b1', ultima_senal: hace(600) }), AHORA), 'emergencia');
  assert.equal(accionCamion(camion({ etapa: 'programado', ultima_senal: null }), AHORA), null);
  assert.equal(accionCamion(camion(), AHORA), null);
  assert.equal(accionCamion(camion({ detenido_desde: hace(42) }), AHORA, 30), 'detenido');
  assert.equal(accionCamion(camion({ desvio_desde: hace(20) }), AHORA, 30), 'desvio');
});

test('estado corto y tono de la fila', () => {
  assert.equal(estadoCorto(camion({ ultima_senal: hace(3 * 24 * 60), tel_estado_en: hace(3 * 24 * 60) }), 'llamar', AHORA, UMBRALES), 'Llamar · 3 días');
  assert.equal(estadoCorto(camion({ detenido_desde: hace(42) }), 'detenido', AHORA), 'Detenido · 42 min');
  assert.equal(estadoCorto(camion(), null, AHORA), null);
  assert.equal(tonoAccion('llamar', 'en_ruta'), 'rojo');
  assert.equal(tonoAccion('detenido', 'en_ruta'), 'oro');
  assert.equal(tonoAccion(null, 'en_ruta'), 'verde');
  assert.equal(tonoAccion(null, 'programado'), 'cafe');
});

const c = (id: string, accion: CamionFranja['accion'], extra: Partial<CamionFranja> = {}): CamionFranja => ({ id, placa: id.toUpperCase(), accion, ...extra });

test('franja: la emergencia gana a «llamar» y los demás pasan a «También»', () => {
  const f = franjaTablero([c('a', 'llamar'), c('b', 'emergencia', { motivo: 'accidente', chofer: 'Juan' }), c('d', 'detenido')], [{ id: 'b1', lugar: 'Caracollo', causa: 'social' }]);
  assert.equal(f?.nivel, 'emergencia');
  assert.deepEqual(f?.ids, ['b']);
  assert.equal(f?.texto, 'Emergencia en B: Accidente · Juan. Atiéndala ya.');
  assert.equal(f?.tambien, 'También: 1 para llamar · 1 por revisar · 1 bloqueo');
});

test('franja «llamar»: texto en una línea con la acción y los conteos de «También»', () => {
  const lista = [c('5999iiy', 'llamar'), c('707ued', 'llamar'), c('6225ttn', 'llamar'), c('2296fya', 'llamar'), c('x', 'sin_contacto'), c('y', 'desvio'), c('z', 'sin_senal'), c('w', 'bloqueo')];
  const f = franjaTablero(lista, [{ id: 'b1', lugar: 'Caracollo', causa: 'social' }], { alertaMin: 240 });
  assert.equal(f?.nivel, 'llamar');
  assert.equal(f?.texto, '4 camiones sin contacto más de 4 h: 5999IIY, 707UED, 6225TTN y 1 más. Llame al chofer.');
  assert.equal(f?.tambien, 'También: 2 por revisar · 1 bloqueo');
  assert.equal(f?.ids.length, 4);
});

test('franja: un bloqueo no cuenta como «llamar» ni como «por revisar»', () => {
  const f = franjaTablero([c('a', 'bloqueo'), c('b', 'sin_senal')], [{ id: 'b1', lugar: 'Caracollo', causa: 'social' }], { camionesEnBloqueo: 1, textoCausa: () => 'Bloqueo social' });
  assert.equal(f?.nivel, 'bloqueo');
  assert.equal(f?.texto, 'Bloqueo en Caracollo · Bloqueo social · 1 camión detenido. Sus alarmas están en pausa.');
  assert.equal(f?.tambien, '');
});

test('franja: sin permiso de alerta roja, «llamar» cuenta como «por revisar»; sin nada, no hay franja', () => {
  const f = franjaTablero([c('a', 'llamar'), c('b', 'detenido')], [], { veLlamar: false });
  assert.equal(f?.nivel, 'atencion');
  assert.equal(f?.texto, '2 camiones por revisar: A y B.');
  assert.equal(f?.tambien, '');
  assert.equal(franjaTablero([c('a', null), c('b', 'sin_senal')], []), null);
});

test('llegada corta para la fila', () => {
  const ahora = Date.parse('2026-12-12T14:00:00Z'); // 10:00 en La Paz
  assert.equal(llegadaCorta('2026-12-12T23:40:00Z', '2026-12-13T01:10:00Z', ahora), 'Llega hoy 19:40–21:10');
  assert.equal(llegadaCorta('2026-12-13T18:30:00Z', '2026-12-13T20:00:00Z', ahora), 'Llega mañana 14:30–16:00');
  assert.equal(llegadaCorta('2026-12-14T15:00:00Z', '2026-12-14T18:00:00Z', ahora), 'Llega 14/12/2026');
  assert.equal(llegadaCorta('2026-12-13T02:40:00Z', '2026-12-13T05:10:00Z', ahora), 'Llega hoy 22:40 – mañana 01:10');
  assert.equal(llegadaCorta('2026-12-14T15:00:00Z', '2026-12-15T18:00:00Z', ahora), 'Llega 14/12/2026–15/12/2026');
});

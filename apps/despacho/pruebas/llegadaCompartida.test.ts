import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  calcularLlegada, detalleLlegada, distanciaKm, estimarLlegada, ETA_FIJA, fronteraPendiente, juntarLlegadas,
  kmRecorridos, llegadaDeCamion, llegadaPorRuta, posicionEnVivo, rangoEta, textoLlegada, type Llegada, type ParametrosEta,
} from '../../../packages/shared/src/llegada.ts';

// C6: copia CONGELADA del cálculo tal como estaba en apps/despacho/src/lib/tipos.ts y en la ficha de la
// misión antes de moverlo a @reynales/shared. Las pruebas comparan antes y después con muchos datos.
const antes = (() => {
  const VELOCIDAD_PROMEDIO_KMH = 45;
  const FACTOR_CARRETERA = 1.25;
  function distanciaKm(a: [number, number], b: [number, number]): number {
    const rad = Math.PI / 180;
    const dLat = (b[0] - a[0]) * rad;
    const dLon = (b[1] - a[1]) * rad;
    const h = Math.sin(dLat / 2) ** 2 + Math.cos(a[0] * rad) * Math.cos(b[0] * rad) * Math.sin(dLon / 2) ** 2;
    return 2 * 6371 * Math.asin(Math.sqrt(h));
  }
  function kmRecorridos(puntos: [number, number][]): number {
    let total = 0;
    for (let i = 1; i < puntos.length; i++) total += distanciaKm(puntos[i - 1]!, puntos[i]!);
    return total;
  }
  function estimarLlegada(posicion: [number, number] | null, destino: [number, number] | null, desde: string | null) {
    if (!posicion || !destino || !desde) return null;
    const kmRestantes = distanciaKm(posicion, destino) * FACTOR_CARRETERA;
    const horas = kmRestantes / VELOCIDAD_PROMEDIO_KMH;
    const base = new Date(desde).getTime();
    return { kmRestantes, llegada: new Date(base + horas * 3600_000).toISOString() };
  }
  function rangoEta(kmRestantes: number, desde: string, p: ParametrosEta, frontera: 'antes' | 'en_frontera' | null) {
    const base = new Date(desde).getTime();
    const hayFrontera = frontera !== null && p.frontera_p50_min !== null && p.frontera_p80_min !== null;
    const extraMin = hayFrontera ? (frontera === 'antes' ? p.frontera_p50_min! : 0) : 0;
    const extraMax = hayFrontera ? p.frontera_p80_min! : 0;
    return {
      desde: new Date(base + (kmRestantes / p.vel_rapida + extraMin / 60) * 3600_000).toISOString(),
      hasta: new Date(base + (kmRestantes / p.vel_lenta + extraMax / 60) * 3600_000).toISOString(),
      conFrontera: frontera === null || hayFrontera,
    };
  }
  function fronteraPendiente(pais: string | null | undefined, etapa: string): 'antes' | 'en_frontera' | null {
    if (!pais || pais === 'BO') return null;
    if (etapa === 'cargado' || etapa === 'en_ruta') return 'antes';
    return etapa === 'en_frontera' ? 'en_frontera' : null;
  }
  function llegadaPorRuta(kmRestantes: number, desde: string | null) {
    if (!desde) return null;
    const horas = kmRestantes / VELOCIDAD_PROMEDIO_KMH;
    return { kmRestantes, llegada: new Date(new Date(desde).getTime() + horas * 3600_000).toISOString() };
  }
  /** La ficha de la misión (misiones/[id]) antes de C6. */
  function ficha(enViaje: boolean, esIntermedio: boolean, posicion: [number, number] | null, destino: [number, number] | null,
    ultimaSenal: string | null, restante: number | null | undefined, pais: string | null, etapa: string, eta: ParametrosEta) {
    const porRuta = enViaje && restante !== null && restante !== undefined;
    const estimacion = porRuta ? llegadaPorRuta(restante!, ultimaSenal)
      : enViaje && !esIntermedio ? estimarLlegada(posicion, destino, ultimaSenal) : null;
    const rango = estimacion && ultimaSenal
      ? rangoEta(estimacion.kmRestantes, ultimaSenal, esIntermedio ? ETA_FIJA : eta, esIntermedio ? null : fronteraPendiente(pais, etapa))
      : null;
    return { porRuta, estimacion, rango };
  }
  return { distanciaKm, kmRecorridos, estimarLlegada, rangoEta, fronteraPendiente, llegadaPorRuta, ficha };
})();

// Datos de prueba deterministas (sin Math.random, para que un fallo se pueda repetir).
let semilla = 20261211;
const azar = () => ((semilla = (semilla * 1103515245 + 12345) % 2 ** 31) / 2 ** 31);
const punto = (): [number, number] => [-22 + azar() * 10 - 5, -66 + azar() * 6 - 3];
const ETAPAS = ['asignado', 'cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera', 'en_destino', 'entregado'];
const PAISES = [null, 'BO', 'PE', 'CL'];
const CON_VIAJES: ParametrosEta = { base: 'viajes', viajes: 7, vel_rapida: 52.4, vel_lenta: 38.1, frontera_viajes: 4, frontera_p50_min: 95, frontera_p80_min: 260 };
const SIN_FRONTERA: ParametrosEta = { ...CON_VIAJES, frontera_viajes: 1, frontera_p50_min: null, frontera_p80_min: null };
const PARAMS = [ETA_FIJA, CON_VIAJES, SIN_FRONTERA];
const AHORA = Date.parse('2026-12-11T15:00:00Z');

test('distancias, km recorridos y estimaciones básicas: mismo resultado que antes', () => {
  for (let i = 0; i < 500; i++) {
    const a = punto(); const b = punto(); const desde = new Date(AHORA - azar() * 86400_000).toISOString();
    assert.equal(distanciaKm(a, b), antes.distanciaKm(a, b));
    const recorrido = Array.from({ length: 1 + Math.floor(azar() * 8) }, punto);
    assert.equal(kmRecorridos(recorrido), antes.kmRecorridos(recorrido));
    assert.deepEqual(estimarLlegada(a, b, desde), antes.estimarLlegada(a, b, desde));
    const km = azar() * 1500;
    assert.deepEqual(llegadaPorRuta(km, desde), antes.llegadaPorRuta(km, desde));
    for (const p of PARAMS) for (const f of ['antes', 'en_frontera', null] as const) {
      assert.deepEqual(rangoEta(km, desde, p, f), antes.rangoEta(km, desde, p, f));
    }
  }
  assert.equal(estimarLlegada(null, [0, 0], '2026-12-11T00:00:00Z'), null);
  assert.equal(llegadaPorRuta(10, null), null);
  for (const pais of PAISES) for (const e of ETAPAS) assert.equal(fronteraPendiente(pais, e), antes.fronteraPendiente(pais, e));
});

test('la ficha de la misión da la misma llegada antes y después (señal reciente, sin bloqueo)', () => {
  let rangos = 0;
  for (let i = 0; i < 3000; i++) {
    const etapa = ETAPAS[Math.floor(azar() * ETAPAS.length)]!;
    const enViaje = ['cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera'].includes(etapa);
    const intermedio = azar() < 0.3;
    const posicion = azar() < 0.9 ? punto() : null;
    const destino = azar() < 0.9 ? punto() : null;
    const ultimaSenal = azar() < 0.95 ? new Date(AHORA - azar() * 29 * 60_000).toISOString() : null;
    const restante = azar() < 0.5 ? azar() * 1200 : azar() < 0.5 ? null : undefined;
    const pais = PAISES[Math.floor(azar() * PAISES.length)]!;
    const eta = PARAMS[Math.floor(azar() * PARAMS.length)]!;
    const viejo = antes.ficha(enViaje, intermedio, posicion, destino, ultimaSenal, enViaje ? restante : null, pais, etapa, eta);
    const nuevo = calcularLlegada({
      etapa, intermedio, posicion, destino, ultimaSenal, restanteKmRuta: enViaje ? restante : null, destinoPais: pais, parametros: eta,
    }, AHORA);
    if (viejo.rango) {
      rangos++;
      assert.equal(nuevo.estado, 'rango');
      if (nuevo.estado !== 'rango') continue;
      assert.equal(nuevo.kmRestantes, viejo.estimacion!.kmRestantes);
      assert.equal(nuevo.porRuta, viejo.porRuta);
      assert.equal(nuevo.desde, viejo.rango.desde);
      assert.equal(nuevo.hasta, viejo.rango.hasta);
      assert.equal(nuevo.conFrontera, viejo.rango.conFrontera);
    } else {
      // Antes no se mostraba la línea; ahora se muestra «Sin estimación».
      assert.equal(nuevo.estado, 'sin_estimacion');
      assert.equal(textoLlegada(nuevo, () => 'x'), 'Sin estimación');
    }
  }
  assert.ok(rangos > 1000, `se compararon ${rangos} rangos`);
});

test('con bloqueo: «en espera por bloqueo» con los mismos km que antes', () => {
  const l = calcularLlegada({
    etapa: 'en_ruta', intermedio: false, posicion: [-17, -63], destino: [-16.5, -68.1],
    ultimaSenal: new Date(AHORA - 5 * 60_000).toISOString(), restanteKmRuta: 320.5, destinoPais: 'BO', bloqueado: true,
  }, AHORA);
  assert.deepEqual(l, { estado: 'bloqueo', kmRestantes: 320.5, porRuta: true });
  assert.equal(textoLlegada(l, () => 'x'), 'en espera por bloqueo');
});

test('sin señal en los últimos 30 minutos o sin datos: «Sin estimación»', () => {
  const base = { etapa: 'en_ruta', intermedio: false, posicion: [-17, -63] as [number, number], destino: [-16.5, -68.1] as [number, number], restanteKmRuta: 300 };
  const vieja = calcularLlegada({ ...base, ultimaSenal: new Date(AHORA - 31 * 60_000).toISOString() }, AHORA);
  assert.deepEqual(vieja, { estado: 'sin_estimacion', motivo: 'sin_senal' });
  assert.equal(calcularLlegada({ ...base, ultimaSenal: new Date(AHORA - 30 * 60_000).toISOString() }, AHORA).estado, 'rango');
  assert.deepEqual(calcularLlegada({ ...base, ultimaSenal: null }, AHORA), { estado: 'sin_estimacion', motivo: 'sin_senal' });
  assert.deepEqual(calcularLlegada({ ...base, ultimaSenal: 'no es fecha' }, AHORA), { estado: 'sin_estimacion', motivo: 'sin_senal' });
  // Tramo hasta el transbordo sin ruta aprobada: el lugar varía, no se estima.
  assert.deepEqual(calcularLlegada({ ...base, intermedio: true, restanteKmRuta: null, ultimaSenal: new Date(AHORA).toISOString() }, AHORA),
    { estado: 'sin_estimacion', motivo: 'sin_datos' });
  assert.deepEqual(calcularLlegada({ ...base, etapa: 'entregado', ultimaSenal: new Date(AHORA).toISOString() }, AHORA),
    { estado: 'sin_estimacion', motivo: 'no_en_viaje' });
  for (const motivo of ['sin_senal', 'sin_datos', 'no_en_viaje'] as const) {
    assert.equal(textoLlegada({ estado: 'sin_estimacion', motivo }, () => 'x'), 'Sin estimación');
    assert.ok(detalleLlegada({ estado: 'sin_estimacion', motivo }).length > 0);
  }
});

test('el texto es el de la ficha: «entre HH:MM y HH:MM» y la frontera sin datos', () => {
  const hora = (iso: string) => iso.slice(11, 16);
  const senal = '2026-12-11T14:50:00.000Z';
  const conFrontera = calcularLlegada({
    etapa: 'en_ruta', intermedio: false, posicion: null, destino: null, ultimaSenal: senal, restanteKmRuta: 110, destinoPais: 'PE', parametros: CON_VIAJES,
  }, AHORA);
  assert.equal(conFrontera.estado, 'rango');
  assert.match(textoLlegada(conFrontera, hora), /^entre \d\d:\d\d y \d\d:\d\d$/);
  assert.match(detalleLlegada(conFrontera), /incluye la espera habitual en frontera \(4 viajes\)/);
  const sinFrontera = calcularLlegada({
    etapa: 'en_ruta', intermedio: false, posicion: null, destino: null, ultimaSenal: senal, restanteKmRuta: 110, destinoPais: 'PE', parametros: SIN_FRONTERA,
  }, AHORA);
  assert.match(textoLlegada(sinFrontera, hora), / \(sin contar la espera en frontera\)$/);
  // Hasta el transbordo: velocidades fijas, sin frontera, aunque el destino final sea Perú.
  const transbordo = calcularLlegada({
    etapa: 'en_ruta', intermedio: true, posicion: null, destino: null, ultimaSenal: senal, restanteKmRuta: 110, destinoPais: 'PE', parametros: CON_VIAJES,
  }, AHORA);
  assert.equal(transbordo.estado === 'rango' && transbordo.parametros, ETA_FIJA);
  assert.match(detalleLlegada(transbordo), /velocidad de referencia/);
});

test('varios camiones de una misión: desde el más temprano hasta el más tardío', () => {
  const r = (desde: string, hasta: string, conFrontera = true): Llegada => ({
    estado: 'rango', kmRestantes: 100, porRuta: true, desde, hasta, conFrontera, parametros: ETA_FIJA, frontera: null,
  });
  const junto = juntarLlegadas([r('2026-12-11T18:00:00Z', '2026-12-11T20:00:00Z'), r('2026-12-11T17:00:00Z', '2026-12-11T19:00:00Z', false), { estado: 'bloqueo', kmRestantes: 5, porRuta: false }]);
  assert.equal(junto.estado === 'rango' && `${junto.desde} ${junto.hasta} ${junto.conFrontera}`, '2026-12-11T17:00:00Z 2026-12-11T20:00:00Z false');
  assert.equal(juntarLlegadas([{ estado: 'bloqueo', kmRestantes: 5, porRuta: false }, { estado: 'sin_estimacion', motivo: 'sin_senal' }]).estado, 'bloqueo');
  assert.deepEqual(juntarLlegadas([]), { estado: 'sin_estimacion', motivo: 'sin_datos' });
});

test('con la fila de la consulta da lo mismo que con los datos sueltos, y lo vivo reemplaza lo cargado', () => {
  const fila = {
    asignacion_id: 'a', mision_id: 'm', etapa: 'en_ruta', tramo: 1, intermedio: false, lat: -17.5, lon: -63.2,
    ultima_senal: new Date(AHORA - 10 * 60_000).toISOString(), bloqueado: false, restante_km: null,
    destino_id: 'd', destino_lat: -16.56, destino_lon: -69.04, destino_pais: 'PE',
  };
  const sueltos = calcularLlegada({
    etapa: 'en_ruta', intermedio: false, posicion: [-17.5, -63.2], destino: [-16.56, -69.04], ultimaSenal: fila.ultima_senal,
    restanteKmRuta: null, destinoPais: 'PE', parametros: CON_VIAJES, bloqueado: false,
  }, AHORA);
  assert.deepEqual(llegadaDeCamion(fila, { d: CON_VIAJES }, AHORA), sueltos);
  assert.equal(llegadaDeCamion(fila, { d: CON_VIAJES }, AHORA, { bloqueado: true }).estado, 'bloqueo');
  assert.equal(llegadaDeCamion(fila, {}, AHORA, { ultima_senal: new Date(AHORA - 3600_000).toISOString() }).estado, 'sin_estimacion');
  const porRuta = llegadaDeCamion(fila, { d: CON_VIAJES }, AHORA, { restante_km: 250 });
  assert.equal(porRuta.estado === 'rango' && porRuta.kmRestantes, 250);
});

test('operador de transbordo: sin coordenadas, estima con la línea recta calculada en la base', () => {
  const fila = {
    asignacion_id: 'a', mision_id: 'm', etapa: 'en_ruta', tramo: 2, intermedio: false, lat: null, lon: null,
    ultima_senal: new Date(AHORA - 10 * 60_000).toISOString(), bloqueado: false, restante_km: null, linea_km: 300,
    destino_id: 'd', destino_lat: -16.56, destino_lon: -69.04, destino_pais: 'PE',
  };
  const l = llegadaDeCamion(fila, { d: CON_VIAJES }, AHORA);
  assert.equal(l.estado, 'rango');
  assert.equal(l.estado === 'rango' && l.kmRestantes, 300);
  assert.equal(l.estado === 'rango' && l.porRuta, false);
  // Sin línea recta ni posición: sin datos. Con ruta medida, la ruta manda.
  assert.deepEqual(llegadaDeCamion({ ...fila, linea_km: null }, {}, AHORA), { estado: 'sin_estimacion', motivo: 'sin_datos' });
  const r = llegadaDeCamion({ ...fila, restante_km: 120 }, {}, AHORA);
  assert.equal(r.estado === 'rango' && r.kmRestantes, 120);
  // Tramo intermedio: la base no manda línea recta y el panel no estima sin ruta.
  assert.equal(llegadaDeCamion({ ...fila, intermedio: true, linea_km: null }, {}, AHORA).estado, 'sin_estimacion');
});

test('app del chofer: la posición propia más reciente mantiene viva la estimación', () => {
  const vieja = new Date(AHORA - 45 * 60_000).toISOString();
  const fila = {
    asignacion_id: 'a', mision_id: 'm', etapa: 'en_ruta', tramo: 1, intermedio: false, lat: -17.5, lon: -63.2,
    ultima_senal: vieja, bloqueado: false, restante_km: 400,
    destino_id: 'd', destino_lat: -16.56, destino_lon: -69.04, destino_pais: 'PE',
  };
  // Con lo del servidor (señal de hace 45 min): «Sin estimación».
  assert.equal(llegadaDeCamion(fila, {}, AHORA).estado, 'sin_estimacion');
  // Con el punto propio de hace 1 min, unos 11 km más adelante: hay rango y los km bajan.
  const propio = { t: AHORA - 60_000, lat: -17.5, lon: -63.3 };
  const vivo = posicionEnVivo(fila, propio);
  assert.equal(vivo.ultima_senal, new Date(propio.t).toISOString());
  assert.ok(vivo.restante_km! < 400 && vivo.restante_km! > 385);
  const l = llegadaDeCamion(fila, {}, AHORA, vivo);
  assert.equal(l.estado, 'rango');
  // Un punto propio más viejo que el del servidor no reemplaza nada.
  assert.deepEqual(posicionEnVivo({ ...fila, ultima_senal: new Date(AHORA).toISOString() }, propio), {});
  assert.deepEqual(posicionEnVivo(fila, null), {});
});

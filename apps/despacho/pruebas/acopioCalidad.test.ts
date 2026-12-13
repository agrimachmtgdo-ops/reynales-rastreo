import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  resumenCalidad,
  cercaDelLimite, codigoMicrolote, cuentaCalibres, dictamenAflatoxina, errorRubro, estadoTrasResultado, kg2Texto, leerDecimal, numeroTexto, redondear2,
  repartirMicrolotes, rubrosDeMuestra, textoContramuestra, textoEstado, type RubroAcopio,
  avisoRubro, decisionesMicrolote, puedeAnularMicrolote, rubrosFueraAceptacion,
} from '../src/lib/acopioCalidad.ts';

test('porcentajes y ppb escritos a mano: coma o punto decimal, sin miles', () => {
  assert.equal(leerDecimal('7,5'), 7.5);
  assert.equal(leerDecimal(' 7.5 % '), 7.5);
  assert.equal(leerDecimal('30.004'), 30.004, 'en un porcentaje el punto es decimal (no de miles)');
  assert.equal(leerDecimal('4,5 ppb'), 4.5);
  assert.equal(leerDecimal(',5'), 0.5);
  assert.equal(leerDecimal(''), null);
  assert.equal(leerDecimal(null), null);
  assert.ok(Number.isNaN(leerDecimal('siete')!));
  assert.ok(Number.isNaN(leerDecimal('1.234,5')!), 'dos separadores no es un porcentaje');
});

test('redondeo a 2 decimales igual que round(x, 2) de la base (desde ,005 se aleja del cero)', () => {
  assert.equal(redondear2(400.555), 400.56, 'en binario 400,555 es 400,55499…: se redondea sobre el texto');
  assert.equal(redondear2(1.005), 1.01);
  assert.equal(redondear2(30.004), 30);
  assert.equal(redondear2(2.675), 2.68);
  assert.equal(redondear2(-1.005), -1.01);
  assert.equal(redondear2(0.1 + 0.2), 0.3);
  assert.equal(numeroTexto(99.4), '99,4');
  assert.equal(numeroTexto(997), '997');
  assert.equal(kg2Texto(596.44), '596,44 kg');
});

const humedad: RubroAcopio = { rubro: 'humedad', nombre: 'Humedad', unidad: '%', minimo: 2, maximo: 30, obligatorio: true, orden: 1 };
const danoMenor: RubroAcopio = { rubro: 'dano_menor', nombre: 'Daño menor', unidad: '%', minimo: 0, maximo: 100, obligatorio: false, orden: 2 };

test('rubros de la muestra: obligatorio, número y rango del catálogo (mismos mensajes que la base)', () => {
  assert.equal(errorRubro(humedad, ''), 'Escriba «Humedad» (es obligatorio).');
  assert.equal(errorRubro(danoMenor, ''), null, 'un rubro opcional puede ir vacío');
  assert.equal(errorRubro(humedad, 'mucha'), '«Humedad» debe ser un número.');
  assert.equal(errorRubro(humedad, '45'), '«Humedad» va de 2 a 30 %.');
  assert.equal(errorRubro(humedad, '30,0004'), null, 'se redondea a 0,001 antes de comparar (30,0004 → 30,000)');
  assert.equal(errorRubro(humedad, '1,9995'), null, '1,9995 → 2,000');
  assert.equal(errorRubro(humedad, '7,5'), null);
  assert.deepEqual(rubrosDeMuestra([{ rubro: 'humedad' }, { rubro: 'aflatoxina' }]).map((r) => r.rubro), ['humedad'],
    'la aflatoxina no va en la muestra: va por microlote');
});

test('distribución por calibre: cada % a 0,01 y la suma 100 % con la tolerancia configurada', () => {
  const f = (...pcts: string[]) => pcts.map((pct, i) => ({ codigo: `C${i + 1}`, pct }));
  assert.equal(cuentaCalibres(f('59,6', '30,004', '10'), 0.5).error, null, '99,6 % está dentro de ± 0,5');
  assert.equal(cuentaCalibres(f('59,6', '30,004', '10'), 0.5).suma, 99.6, '30,004 → 30,00');
  assert.equal(cuentaCalibres(f('60', '39,4'), 0.5).error, 'La distribución por calibre suma 99,4 %: debe sumar 100 % (± 0,5 puntos).');
  assert.equal(cuentaCalibres(f('60', '39,99'), 0).error, 'La distribución por calibre suma 99,99 %: debe sumar 100 %.', 'sin tolerancia: exacto');
  assert.equal(cuentaCalibres(f('60', '39,995'), 0).error, null, '39,995 → 40,00: suma 100');
  assert.equal(cuentaCalibres(f('33,33', '33,33', '33,34'), 0).error, null, 'tres tercios bien escritos suman exacto (sin errores de coma flotante)');
  assert.equal(cuentaCalibres(f('70', '', '30'), 0).error, null, 'un calibre vacío no cuenta');
  assert.equal(cuentaCalibres(f('', ''), 0).error, 'Escriba la distribución por calibre (en % de la muestra).');
  assert.equal(cuentaCalibres(f('101'), 0).error, 'Calibre C1: el porcentaje va de 0 a 100 %.');
  assert.equal(cuentaCalibres(f('x'), 0).error, 'Calibre C1: el porcentaje debe ser un número.');
  assert.equal(cuentaCalibres([], 0).error, null, 'sin calibres en el catálogo no se pide nada');
});

test('microlotes: redondeo a 0,01 kg, uno sin kg lleva lo que queda y la suma no pasa el neto', () => {
  const r = repartirMicrolotes(997, 0, [{ kg: '400,5550' }, { kg: '' }]);
  assert.equal(r.error, null);
  assert.deepEqual(r.kgs, [400.56, 596.44], 'como la base: 400,555 → 400,56 y el otro 997 − 400,56');
  assert.equal(repartirMicrolotes(997, 0, [{ kg: '400,555' }]).error, 'Microlote 1: los kg van de más de 0 a 75.000.',
    'como en la boleta, «400,555» con tres cifras se lee como miles (400.555 kg)');
  assert.equal(r.resto, 0);
  const parte = repartirMicrolotes(498.5, 0, [{ kg: '200' }, { kg: '100,5' }]);
  assert.deepEqual([parte.kgs, parte.resto, parte.error], [[200, 100.5], 198, null], 'parte de la boleta queda sin microlote');
  assert.deepEqual(repartirMicrolotes(498.5, 300.5, [{ kg: '' }]).kgs, [198], 'con microlotes previos solo queda el resto');
  assert.equal(repartirMicrolotes(997, 0, [{ kg: '600' }, { kg: '397,01' }]).error,
    'Los microlotes suman más que lo que queda de la boleta: quedan 997 kg de 997 kg de neto.');
  assert.equal(repartirMicrolotes(997, 0, [{ kg: '997' }, { kg: '' }]).error,
    'Los microlotes suman más que lo que queda de la boleta: quedan 997 kg de 997 kg de neto.', 'el que va sin kg debe llevar algo');
  assert.equal(repartirMicrolotes(997, 997, [{ kg: '' }]).error, 'La boleta ya está dividida en microlotes por todo su neto (997 kg).');
  assert.equal(repartirMicrolotes(997, 0, [{ kg: '' }, { kg: '' }]).error, 'Solo un microlote puede ir sin kg (lleva lo que queda de la boleta).');
  assert.equal(repartirMicrolotes(997, 0, [{ kg: '0' }]).error, 'Microlote 1: los kg van de más de 0 a 75.000.');
  assert.equal(repartirMicrolotes(997, 0, [{ kg: 'mucho' }]).error, 'Microlote 1: los kg deben ser un número.');
  assert.equal(repartirMicrolotes(997, 0, []).error, 'Indique al menos un microlote.');
  assert.deepEqual(repartirMicrolotes(1274.7, 0, [{ kg: '1.000' }, { kg: '' }]).kgs, [1000, 274.7], '«1.000» son mil kg, como en la boleta');
  const tercios = repartirMicrolotes(100, 0, [{ kg: '33,33' }, { kg: '33,33' }, { kg: '' }]);
  assert.deepEqual(tercios.kgs, [33.33, 33.33, 33.34], 'el resto se cuenta en centésimas exactas');
});

test('código del microlote como la base: ML-, boleta con seis cifras o más, y su número', () => {
  assert.equal(codigoMicrolote(2001, 1), 'ML-002001-1');
  assert.equal(codigoMicrolote(12345678, 12), 'ML-12345678-12', 'un número largo no se corta');
});

test('aflatoxina: dictamen contra el límite del destino y estado después del resultado', () => {
  assert.equal(dictamenAflatoxina(4.5, 10), 'dentro_limite');
  assert.equal(dictamenAflatoxina(10, 10), 'dentro_limite', 'igual al límite está dentro');
  assert.equal(dictamenAflatoxina(10.004, 10), 'dentro_limite', 'se redondea a 0,01 ppb como la base');
  assert.equal(dictamenAflatoxina(10.005, 10), 'fuera_limite');
  assert.equal(estadoTrasResultado('pendiente_laboratorio', 4.5, 10), 'liberado');
  assert.equal(estadoTrasResultado('pendiente_laboratorio', 12.3, 10), 'retenido');
  assert.equal(estadoTrasResultado('liberado', 12.3, 10), 'retenido', 'un nuevo análisis sobre el límite retiene');
  assert.equal(estadoTrasResultado('retenido', 3, 10), 'retenido', 'un retenido solo lo saca gerencia');
  assert.equal(textoEstado('pendiente_laboratorio'), 'Pendiente de laboratorio');
});

test('aflatoxina: retener para contramuestra si queda dentro del límite pero a menos del margen', () => {
  assert.equal(cercaDelLimite(8.01, 10, null, null, 20), true, '8,01 > 10 × 0,8');
  assert.equal(cercaDelLimite(8, 10, null, null, 20), false, 'justo en el borde (8 = 10 × 0,8) no cuenta');
  assert.equal(cercaDelLimite(10, 10, null, null, 20), true, 'igual al límite está dentro y cerca');
  assert.equal(cercaDelLimite(10.01, 10, null, null, 20), false, 'fuera de límite no es contramuestra');
  assert.equal(cercaDelLimite(5, 15, 1.7, 2, 20), true, 'B1 a menos de 20 % de su límite (1,7 > 1,6)');
  assert.equal(cercaDelLimite(5, 15, 1.6, 2, 20), false);
  assert.equal(cercaDelLimite(1.7, 15, null, 2, 20), true, 'sin B1 medida se compara el total contra el límite de B1');
  assert.equal(cercaDelLimite(9, 10, null, null, null), false, 'sin margen: apagado');
  assert.equal(cercaDelLimite(9, 10, null, null, 0), false, 'margen 0: apagado');
  assert.equal(cercaDelLimite(8.72, 10, null, null, 12.9), true, 'margen con decimales: 10 × 0,871 = 8,71');
  assert.equal(cercaDelLimite(8.71, 10, null, null, 12.9), false, 'en el borde exacto, sin coma flotante');
  assert.equal(estadoTrasResultado('pendiente_laboratorio', 8.5, 10, null, null, { margenPct: 20 }), 'retenido');
  assert.equal(estadoTrasResultado('pendiente_laboratorio', 8, 10, null, null, { margenPct: 20 }), 'liberado');
  assert.equal(estadoTrasResultado('pendiente_laboratorio', 8.5, 10, null, null, { margenPct: null }), 'liberado', 'margen apagado');
  assert.equal(estadoTrasResultado('liberado', 9, 10, null, null, { margenPct: 20 }), 'liberado', 'un liberado solo se retiene fuera de límite');
  assert.equal(estadoTrasResultado('retenido', 3, 10, null, null, { margenPct: 20, retenidoContramuestra: true }), 'liberado', 'la contramuestra se evalúa como el primero');
  assert.equal(estadoTrasResultado('retenido', 9, 10, null, null, { margenPct: 20, retenidoContramuestra: true }), 'retenido', 'otra vez cerca');
  assert.equal(estadoTrasResultado('retenido', 3, 10, null, null, { margenPct: 20 }), 'retenido', 'fuera de límite: sigue retenido');
  assert.equal(textoContramuestra(20, 'Destino A'), 'Retenido para contramuestra: el resultado quedó a menos de 20 % del límite de Destino A.');
});

test('aflatoxina B1: con límite de B1 también decide; sin B1 medida se compara el total', () => {
  assert.equal(dictamenAflatoxina(8, 10, 1.5, 2), 'dentro_limite');
  assert.equal(dictamenAflatoxina(8, 10, 2.5, 2), 'fuera_limite', 'B1 sobre su límite, aunque el total esté dentro');
  assert.equal(dictamenAflatoxina(8, 10, null, 2), 'fuera_limite', 'sin B1 se toma el total contra el límite de B1');
  assert.equal(dictamenAflatoxina(1.5, 10, null, 2), 'dentro_limite');
  assert.equal(dictamenAflatoxina(8, 10, 9, null), 'dentro_limite', 'sin límite de B1 solo cuenta el total');
  assert.equal(estadoTrasResultado('pendiente_laboratorio', 8, 10, 2.5, 2), 'retenido');
});

test('rubros: tope de alerta y máximo para aceptar (avisan; no impiden guardar)', () => {
  const r: RubroAcopio = { rubro: 'dano', nombre: 'Daño', unidad: '%', minimo: 0, maximo: 100, obligatorio: false, orden: 1, tope_alerta: 8, maximo_aceptar: 20 };
  assert.equal(avisoRubro(r, '5'), null);
  assert.equal(avisoRubro(r, '8'), null, 'igual al tope no avisa');
  assert.equal(avisoRubro(r, '8,5')?.nivel, 'alerta');
  assert.equal(avisoRubro(r, '20,001')?.nivel, 'fuera');
  assert.equal(avisoRubro(r, 'x'), null, 'el error del número lo da errorRubro');
  assert.equal(avisoRubro({ ...r, tope_alerta: null, maximo_aceptar: null }, '90'), null);
  assert.deepEqual(rubrosFueraAceptacion([r, { ...r, rubro: 'hum', maximo_aceptar: null }], { dano: '25', hum: '99' }), ['dano']);
});

test('decisiones de gerencia: la acción del destino manda al liberar un retenido fuera de límite', () => {
  const ret = (accion: string) => ({ estado: 'retenido', dictamen: 'fuera_limite', accion, nombreDestino: 'UE' });
  assert.deepEqual(decisionesMicrolote(ret('rechazar'), true).decisiones, ['cambiar_destino', 'remuestrear', 'rechazar']);
  assert.match(decisionesMicrolote(ret('rechazar'), true).noLibera ?? '', /corresponde rechazar/);
  assert.deepEqual(decisionesMicrolote(ret('otro_destino'), true).decisiones, ['cambiar_destino', 'remuestrear', 'rechazar']);
  assert.deepEqual(decisionesMicrolote(ret('retener'), true).decisiones, ['liberar', 'cambiar_destino', 'remuestrear', 'rechazar'], 'el administrador libera');
  assert.deepEqual(decisionesMicrolote(ret('precio_distinto'), false).decisiones, ['cambiar_destino', 'remuestrear', 'rechazar'], 'gerencia no');
  assert.deepEqual(decisionesMicrolote({ estado: 'pendiente_laboratorio', dictamen: null, accion: 'retener', nombreDestino: 'UE' }, false).decisiones,
    ['cambiar_destino', 'rechazar']);
  assert.deepEqual(decisionesMicrolote({ estado: 'rechazado', dictamen: 'fuera_limite', accion: 'retener', nombreDestino: 'UE' }, true).decisiones, []);
});

test('anular un microlote: solo pendiente o liberado y sin resultados de laboratorio', () => {
  assert.equal(puedeAnularMicrolote('pendiente_laboratorio', 0), true);
  assert.equal(puedeAnularMicrolote('liberado', 0), true);
  assert.equal(puedeAnularMicrolote('liberado', 1), false);
  assert.equal(puedeAnularMicrolote('retenido', 0), false);
  assert.equal(puedeAnularMicrolote('rechazado', 0), false);
});

test('resumen de la calidad para el PDF de la boleta', () => {
  assert.equal(resumenCalidad({
    valores: [{ nombre: 'Humedad', unidad: '%', valor: 8.5 }, { nombre: 'Impurezas', unidad: 'g/kg', valor: 12 }],
    calibres: [{ codigo: '38/42', pct: 40.25 }, { codigo: '40/50', pct: 59.75 }],
  }), 'Humedad 8,5 % · Impurezas 12 g/kg · Calibres: 38/42 40,25 % · 40/50 59,75 %');
  assert.equal(resumenCalidad({ valores: [], calibres: [] }), '');
});

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { cobertura, envioTransporte, necesidadTransporte, resumenTransporte, textoReferencia, type CamionTransporte, type EnvioTransporte } from '../src/lib/necesidadTransporte.ts';
import { resumenDespacho } from '../src/lib/pedidos.ts';
import { aQuienLlamar, situacionSalida } from '../src/lib/porteria.ts';
import type { FilaPrograma } from '../src/lib/programa.ts';

const envio = (o: Partial<EnvioTransporte>): EnvioTransporte => ({
  id: 'e', fecha: '2026-12-21', destino: 'Destino A', cliente: 'Cliente A', producto: 'Harina', transbordo: false,
  pendiente: 29, pendienteTramo2: 0, capacidad: 0, capacidadTramo2: 0, ...o,
});
const fila = (o: Partial<FilaPrograma>) => ({
  envio_id: 'e', estado: 'pendiente', toneladas: 60, fecha_carga: '2026-12-21', entrega_vigente: '2026-12-25', producto: 'Harina', cliente: 'Cliente A', destino: 'Destino A',
  camiones_necesarios: 3, camiones_confirmados: 0, t2_confirmados: 0, ...o,
}) as FilaPrograma;
const camion = (o: Partial<CamionTransporte>): CamionTransporte => ({
  etapa: 'programado', tramo: 1, ausencia_causa: null, toneladas_cargadas: null, toneladas_declaradas: null, vehiculo: null, ...o,
});

test('T05: 412 t en cinco fechas son 15 equivalentes y 16 viajes', () => {
  const g = necesidadTransporte([120, 174, 60, 29, 29].map((pendiente, i) => envio({ pendiente, fecha: `2026-12-2${i + 1}` })));
  assert.deepEqual(g.map((x) => x.viajes), [5, 6, 3, 1, 1]);
  const r = resumenTransporte(g);
  assert.deepEqual([r.pendiente, r.equivalentes, r.viajes, r.faltan], [412, 15, 16, 16]);
});

test('T06: dos envíos de 10 t que no comparten camión son dos viajes; si lo comparten, uno', () => {
  for (const otro of [{ destino: 'Destino B' }, { cliente: 'Cliente B' }, { producto: 'Aceite' }, { transbordo: true }, { fecha: '2026-12-22' }]) {
    assert.equal(resumenTransporte(necesidadTransporte([envio({ pendiente: 10 }), envio({ pendiente: 10, ...otro })])).viajes, 2, JSON.stringify(otro));
  }
  assert.equal(resumenTransporte(necesidadTransporte([envio({ pendiente: 10 }), envio({ pendiente: 10 })])).viajes, 1);
});

test('la capacidad que sobra en un grupo no cubre a otro', () => {
  const g = necesidadTransporte([envio({ pendiente: 10, capacidad: 58 }), envio({ pendiente: 40, destino: 'Destino B' })]);
  assert.deepEqual(g.map((x) => [x.cubierto, x.faltan]), [[10, 0], [0, 2]]);
  assert.deepEqual(cobertura(g, '2026-12-21'), { cubierto: 10, pendiente: 50, pct: 20 });
  assert.equal(cobertura(g, '2026-12-20'), null);
});

test('lo que ya salió no pide camión; el ausente y el cancelado no cubren', () => {
  const e = envioTransporte(fila({ camiones_confirmados: 3 }), [
    camion({ etapa: 'en_ruta', toneladas_cargadas: 28 }), camion({ vehiculo: { capacidad_tn: 25 } }),
    camion({ ausencia_causa: 'no llegó' }), camion({ etapa: 'cancelado' }),
  ]);
  assert.deepEqual([e.pendiente, e.capacidad], [32, 25]);
  assert.equal(necesidadTransporte([e])[0]!.faltan, 1);
  // Confirmados sin placa cuentan con la capacidad de referencia; sin peso, el que salió llevó su parte prevista.
  const s = envioTransporte(fila({ camiones_confirmados: 3 }), [camion({ etapa: 'en_ruta' })]);
  assert.deepEqual([s.pendiente, s.capacidad], [40, 58]);
});

test('T14: con transbordo se piden camiones en los dos tramos y las toneladas comerciales siguen siendo 60', () => {
  const e = envioTransporte(fila({ transbordo: true, camiones_confirmados: 3, t2_confirmados: 1 }), []);
  const g = necesidadTransporte([e]);
  assert.equal(resumenTransporte(g).pendiente, 60);
  assert.deepEqual([g[0]!.viajes, g[0]!.faltan, g[0]!.viajesTramo2, g[0]!.faltanTramo2], [3, 0, 3, 2]);
  // Llegó todo al transbordo: ya no falta nada en fábrica, pero el segundo tramo sigue pendiente.
  const enTransbordo = [20, 20, 20].map((t) => camion({ etapa: 'entregado', toneladas_cargadas: t }));
  const f = necesidadTransporte([envioTransporte(fila({ transbordo: true, t2_confirmados: 0 }), enTransbordo)])[0]!;
  assert.deepEqual([f.pendiente, f.viajes, f.viajesTramo2], [0, 0, 3]);
});

test('T09: Portería dice a quién llamar según lo que falta', () => {
  assert.equal(aQuienLlamar(['Autorización de crédito', 'Diferencia de peso sin resolver']), 'gerencia');
  assert.equal(aQuienLlamar(['Cierre de carga', 'Autorización de crédito']), 'almacén');
  assert.equal(aQuienLlamar([]), 'almacén');
});

test('T14: con un camión cambiado en el primer tramo y transbordo, lo comercial sigue siendo 60 t', () => {
  const t1 = (etapa: string, tn: number) => ({ etapa, tramo: 1, toneladas_cargadas: tn, toneladas_declaradas: null });
  const t2 = (etapa: string, tn: number) => ({ etapa, tramo: 2, toneladas_cargadas: null, toneladas_declaradas: tn });
  // El primer camión se cambió antes de salir: queda cancelado y su carga pasó al reemplazo.
  const fabrica = [t1('cancelado', 20), t1('entregado', 20), t1('entregado', 20), t1('entregado', 20)];
  const enElAlto = resumenDespacho(60, 3, fabrica, 2);
  assert.deepEqual([enElAlto.enviadas, enElAlto.entregadas, enElAlto.enCamino, enElAlto.saldo], [60, 0, 60, 0]);
  const parcial = resumenDespacho(60, 3, [...fabrica, t2('entregado', 28), t2('en_ruta', 32)], 2);
  assert.deepEqual([parcial.enviadas, parcial.entregadas, parcial.enCamino, parcial.saldo], [60, 28, 32, 0]);
  const fin = resumenDespacho(60, 3, [...fabrica, t2('entregado', 28), t2('entregado', 32)], 2);
  assert.deepEqual([fin.enviadas, fin.entregadas, fin.enCamino], [60, 60, 0]);
});

test('una capacidad que no consta se cuenta con la referencia, pero se dice', () => {
  const e = envioTransporte(fila({ camiones_confirmados: 3 }), [camion({ vehiculo: { capacidad_tn: 25 } }), camion({ vehiculo: { capacidad_tn: null } })]);
  assert.deepEqual([e.confirmados, e.sinPlaca, e.estimados, e.capacidad], [3, 1, 1, 83]);
  const g = necesidadTransporte([e])[0]!;
  assert.deepEqual([g.confirmados, g.capacidadFaltante, textoReferencia(g)], [3, 0, '1 sin placa · 1 con capacidad estimada']);
  assert.equal(resumenTransporte([g]).referencia, 2);
  const falta = necesidadTransporte([envioTransporte(fila({ camiones_confirmados: 1 }), [camion({ vehiculo: { capacidad_tn: 25 } })])])[0]!;
  assert.deepEqual([falta.capacidadFaltante, falta.faltan, textoReferencia(falta)], [35, 2, '']);
});

test('Portería distingue salida autorizada, con excepción, pendiente e irregular', () => {
  const c = { salida: null, salida_autorizada: null, puede_salir: true };
  assert.equal(situacionSalida(c, []), 'autorizada');
  assert.equal(situacionSalida(c, ['Crédito']), 'con_excepcion');
  assert.equal(situacionSalida({ ...c, puede_salir: false }, ['Crédito']), 'pendiente');
  assert.equal(situacionSalida({ salida: 'x', salida_autorizada: false, puede_salir: false }, ['Crédito']), 'irregular');
  assert.equal(aQuienLlamar(['Calidad: lote X vencido']), 'Calidad');
});

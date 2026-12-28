import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync, readFileSync, readdirSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import type { Alarma } from '../src/lib/alarmas.ts';
import { totales } from '../src/lib/despachos.ts';
import { asuntos, contarPlazos, deAlarma, filtrarTrabajo, HORIZONTE_PENDIENTES, SIN_LIMITE, ordenarTrabajo, type Pendiente } from '../src/lib/trabajo.ts';
import { mensajeWhatsApp, responder } from '../src/lib/panel/asistente.ts';
import { indicadorCobertura as cobVentas, indicadorDespachos, estadoFactura, graficoVentas, indicadorVentas, numeroArchivo, numerosFactura, tablaFacturas, tablaListadoFacturas, ventasNetas, type DatosComercial } from '../src/lib/panel/comercial.ts';
import { decisiones } from '../src/lib/panel/decisiones.ts';
import { alLimite, capacidadHarina, llenado, ritmoHarina, textoRitmo, tablaCapacidad, textoLlenado } from '../src/lib/panel/capacidad.ts';
import { controles, tablaConfianza } from '../src/lib/panel/confianza.ts';
import { lineaHoy, type DatosHoy } from '../src/lib/panel/hoy.ts';
import { causa, seccionesDesempeno } from '../src/lib/panel/desempeno.ts';
import { indicadorCaja, indicadorCobrar, indicadorHistorico, indicadorMargen, indicadorPagar, indicadorSinPrecio, liquidez, margen, tablaSoya, type DatosFinanzas } from '../src/lib/panel/finanzas.ts';
import { capitulos, capitulosDe, hojas } from '../src/lib/panel/informe.ts';
import { disponibles, escalera, indicadorCobertura, indicadorDisponible, saldosOcultos, seccionesInventario, tablaDesglose, tablaLotes, type DatosInventario } from '../src/lib/panel/inventario.ts';
import { etiqueta, textoPartes, textoValor, type Indicador, type Seccion } from '../src/lib/panel/modelo.ts';
import { cambio, comparacionCorta, leerPeriodo, textoComparacion, tramos } from '../src/lib/panel/periodo.ts';
import { balanceDe, faltantes, formaConsumo, tablaComposicion, tablaDosCifras, tablaRespaldo, tablasBalance, type EventoBalance } from '../src/lib/panel/balance.ts';
import { coberturaPedidos, faltantePorFecha, entregas, planLiberado, tablaCobertura, tablaProximas, tablaPedidos, tablaPlazos, totalCobertura, type PlanPanel } from '../src/lib/panel/cobertura.ts';
import { indicadorDiferencia, indicadorEntradas, indicadorPlan, indicadorProduccion, indicadorRendimiento, indicadorSoya, mermaKg, seccionesProduccion, tablaTurnos, type DatosProduccion } from '../src/lib/panel/produccion.ts';
import { conLecturaUnica, lecturaUnica } from '../src/lib/panel/lecturaUnica.ts';
import { pendientesHisExt } from '../src/lib/hisExtPendientes.ts';
import { enPiloto } from '../src/lib/panel/piloto.ts';
import { riesgos } from '../src/lib/panel/riesgos.ts';
import { MAX_DECISIONES, PARTES_MONITOR, VISTAS, capacidadDe, decisionesDe, secciones, tarjetas, type DatosPanel } from '../src/lib/panel/vistas.ts';
import { ficticio, mas } from './apoyo/panelFicticio.ts';

const leer = (r: string) => readFileSync(new URL(`../src/${r}`, import.meta.url), 'utf8');
const HOY = '2027-03-17';
const f = ficticio(HOY), p = leerPeriodo({ periodo: 'semana' }, HOY);
const produccion = { lineas: f.lineas, previas: [], turnos: f.turnos, cumplimiento: f.cumplimiento, manoObra: f.manoObra.turnos, eventos: f.eventos, proceso: [] } as unknown as DatosProduccion;
const inventario = { silos: f.silos, confiabilidad: f.confiabilidad, existencias: f.existencias, compromisos: f.compromisos, materias: [], bases: new Map([[f.ids.P1b, f.ids.P1]]), nombres: new Map([[f.ids.P1, 'Producto A'], [f.ids.P2, 'Producto B']]), cuenta: true, leido: f.ahora } as unknown as DatosInventario;
const comercial = { facturas: f.facturas, facturasPrevias: [], despachos: { filas: [], t: totales([]), programado: 0 }, despachosPrevios: null, compromisos: f.compromisos, porFacturar: { camiones: 3, kg: 81500, ids: [] }, ciclos: [], oculto: null, hoy: HOY } as unknown as DatosComercial;
const cartera = (saldo: number, vencido = 0) => [{ tercero_id: 'x', nombre: 'Cliente de ejemplo', moneda: 'BOB', saldo, vencido, porVencer: saldo - vencido, sinFecha: 0, anticipo: 0, documentos: 1, proximo: null, origenes: [] }];
const finanzas = { acceso: true, totales: { BOB: 25000, USD: 0 }, tc: 11, cobertura: 'Cobertura incompleta', cobrar: cartera(9400, 1000), pagar: [], soyaSinPrecio: { lotes: 2, kg: 30000 }, porFacturar: 3, prevision: f.prevision, costosAprobados: 0, soya: f.soya, leido: 'ahora' } as unknown as DatosFinanzas;
const lista = ordenarTrabajo((f.alarmas as unknown as Alarma[]).map((a) => deAlarma(a, null)));
const panel: DatosPanel = { hoy: HOY, periodo: p, leido: f.ahora, produccion, inventario, comercial, finanzas, pendientes: { lista, sinLeer: [] }, desempeno: { tiempos: null, turnos: [] }, fuentes: [] };
const conteo = { ...inventario, silos: { ...f.silos, conteo_abierto: 'x', silos: null } } as unknown as DatosInventario;
const kilos = (n: number) => n.toLocaleString('es-BO');
const textos = (ss: Seccion[]) => JSON.stringify(ss).replace(/[0-9a-f]{8}-[0-9a-f-]{27}/g, '');

test('período: semana desde el lunes, quincena calendario y tramos anteriores con los mismos días', () => {
  assert.deepEqual([p.desde, p.hasta, p.fin, p.enCurso], ['2027-03-15', HOY, '2027-03-21', true]);
  assert.deepEqual(p.previo, { desde: '2027-03-08', hasta: '2027-03-10', dias: 3 });
  const q = leerPeriodo({ periodo: 'quincena' }, HOY);
  assert.deepEqual([q.desde, q.fin, q.previo], ['2027-03-16', '2027-03-31', { desde: '2027-03-01', hasta: '2027-03-02', dias: 2 }]);
  assert.deepEqual(leerPeriodo({ periodo: 'quincena' }, '2027-03-05').previo, { desde: '2027-02-16', hasta: '2027-02-20', dias: 5 });
});
test('período: fin de mes, bisiesto, cambio de año, rango invertido, fechas inválidas y futuro', () => {
  const m = leerPeriodo({ periodo: 'mes' }, '2027-03-31');
  assert.deepEqual(m.previo, { desde: '2027-02-01', hasta: '2027-02-28', dias: 28 });
  assert.match(textoComparacion(m), /no tienen los mismos días: 31 contra 28/);
  assert.deepEqual(leerPeriodo({ periodo: 'dia', comparar: 'anio' }, '2028-02-29').previo, { desde: '2027-02-28', hasta: '2027-02-28', dias: 1 });
  assert.deepEqual(leerPeriodo({ periodo: 'mes' }, '2027-01-10').previo, { desde: '2026-12-01', hasta: '2026-12-10', dias: 10 });
  const r = leerPeriodo({ periodo: 'rango', desde: '2027-03-10', hasta: '2027-03-01' }, HOY);
  assert.deepEqual([r.desde, r.hasta, r.previo?.desde, r.enCurso], ['2027-03-01', '2027-03-10', '2027-02-19', false]);
  assert.equal(leerPeriodo({ periodo: 'rango', desde: '2027-02-30', hasta: '2099-01-01' }, HOY).hasta, HOY);
  assert.equal(leerPeriodo({ periodo: 'otro' }, HOY).clave, 'mes');
  assert.equal(leerPeriodo({ periodo: 'mes', comparar: 'no' }, HOY).previo, null);
});
test('comparación: sin registros no hay base y una base de cero no da porcentaje', () => {
  assert.match(cambio(100, null, p)!, /Sin base comparable/);
  assert.match(cambio(100, 0, p)!, /Sin base/);
  assert.match(cambio(110, 100, p)!, /\+10 %/);
  assert.equal(cambio(null, 100, p), undefined);
});

test('producción: la harina es estimada, la leche declarada y lo no aprobado queda por validar', () => {
  const [h, l] = produccion.lineas;
  const ih = indicadorProduccion(h!, undefined, p), il = indicadorProduccion(l!, undefined, p);
  assert.deepEqual([ih.valor, ih.certeza, ih.falta], [40000, 'estimado', 'validacion']);
  assert.deepEqual([il.valor, il.certeza, il.falta], [12000, 'declarado', undefined]);
  assert.equal(indicadorProduccion({ ...h!, turnos: 0, produccion_kg: 0 }, undefined, p).valor, null, 'sin turnos no es cero');
});
test('rendimiento: no se muestra si la línea es estimada o el balance es provisional', () => {
  const [h, l] = produccion.lineas;
  assert.equal(indicadorRendimiento(h!, p).valor, null);
  assert.equal(indicadorRendimiento({ ...l!, dias_sin_cierre: 1 }, p).falta, 'validacion');
  assert.equal(indicadorRendimiento({ ...l!, provisionales: 1 }, p).falta, 'validacion');
  assert.equal(indicadorRendimiento(l!, p).valor, 75);
});
test('entradas: el total incluye aditivos y HIS-EXT, y si falta no lo reemplaza la soya sola', () => {
  const h = produccion.lineas[0]!, e = indicadorEntradas(h, produccion, p), y = indicadorSoya(h, produccion, p);
  assert.deepEqual([e.valor, y.valor], [42000, 30000]);
  assert.match(y.nota!, /71,4 %/);
  const sin = indicadorEntradas({ ...h, materia_prima_kg: 0 }, produccion, p);
  assert.deepEqual([sin.valor, sin.falta], [null, 'validacion']);
  assert.match(sin.nota!, /Solo figura la soya/);
  assert.deepEqual([indicadorEntradas({ ...h, materia_prima_kg: 0, soya_kg: 0 }, produccion, p).valor, textoValor(indicadorSoya({ ...h, soya_kg: 0 }, produccion, p))], [null, 'Pendiente de registro']);
  const his = seccionesProduccion(produccion, p, HOY).flatMap((s) => s.indicadores ?? []).filter((i) => i.id.startsWith('his'));
  assert.ok(his.length === 2 && his.every((i) => i.valor === null));
});
test('balance: cuenta todos los insumos, no llama consumo faltante a la diferencia y dice qué falta', () => {
  const [h, l] = produccion.lineas, evs = f.eventos as unknown as EventoBalance[], ts = (id: string) => produccion.turnos.filter((t) => t.linea_id === id), bh = balanceDe(ts(f.ids.H), evs, true), bl = balanceDe(ts(f.ids.L), evs, false);
  assert.deepEqual([bh.soya, bh.aditivos, bh.hisExt, bh.entra, bh.producto, bh.diferencia], [30000, 8000, 4000, 42000, 40000, 2000]);
  assert.deepEqual([bl.entra, bl.producto, bl.aprovechado, bl.descarte, bl.diferencia], [16000, 12000, 3100, 900, 0]);
  const dif = indicadorDiferencia(h!, produccion, p);
  assert.deepEqual([dif.valor, dif.falta], [2000, 'validacion']);
  const todo = textos(seccionesProduccion(produccion, p, HOY));
  assert.doesNotMatch(todo, /falta anotar consumo|consumo faltante\?|más producidos que consumidos/);
  const q = faltantes(h!, produccion.turnos, evs, []).map((x) => x.que);
  for (const x of ['Consumo estimado con la receta', 'Producto en limpieza, molienda y tolvas', 'Producción sin pesar', 'Turnos sin aprobar']) assert.ok(q.includes(x), x);
  assert.ok(faltantes(l!, produccion.turnos, evs, []).some((x) => x.que === 'Sacos a peso nominal'));
});
test('balance: el total del período es la suma de sus días y de sus turnos', () => {
  for (const l of produccion.lineas) {
    const [, dia, turno] = tablasBalance(l, produccion.turnos, f.eventos as never, []);
    for (const k of [4, 5, 7, 8]) { const v = (r: typeof dia) => r!.filas.reduce((s, x) => s + (x[0]!.t === 'Todo el período' ? 0 : x[k]!.v ?? 0), 0); assert.equal(v(dia), dia!.filas[0]![k]!.v); assert.equal(v(turno), dia!.filas[0]![k]!.v); }
  }
});
test('balance: lo que se envasa desde un silo no se cuenta dos veces, aunque lo haya llenado otro turno; lo que no pasó por silo sí sale', () => {
  const t = [{ id: 'a' }, { id: 'b' }], e = (turno_id: string, tipo: string, kg: number, clase: string | null = null, silo_id: string | null = null): EventoBalance => ({ turno_id, tipo, clase, destino: null, kg, estimada: false, silo_id });
  const b = balanceDe(t, [e('a', 'consumo', 100, 'materia_prima'), e('a', 'llenado', 90), e('a', 'envasado', 50, null, 's'), e('b', 'consumo', 30, 'subproducto'), e('b', 'envasado', 28)], true);
  assert.deepEqual([b.producto, b.directo, b.sale, b.diferencia], [90, 28, 118, 12]);
  const c = balanceDe(t, [e('a', 'consumo', 21000, 'materia_prima'), e('a', 'llenado', 20000), e('b', 'envasado', 18000, null, 's')], true);
  assert.deepEqual([c.directo, c.sale, c.diferencia], [0, 20000, 1000]);
  assert.equal(balanceDe([{ id: 'a' }], [e('a', 'consumo', 10000, 'materia_prima'), e('a', 'envasado', 6000), e('a', 'transferencia', 1000)], false, [{ turno_id: 'a', momento: 'cierre', kg: 3000 }]).diferencia, 0, 'lo que quedó en la línea y lo transferido no son una diferencia');
  assert.equal(balanceDe([{ id: 'c' }], [e('c', 'envasado', 28)], true).diferencia, null, 'sin entradas no hay diferencia');
});
test('balance: un día producido sin entradas anotadas no da una diferencia negativa, y un cuadre exacto se avisa', () => {
  const l = produccion.lineas[1]!, sin = (f.eventos as unknown as EventoBalance[]).filter((e) => !(e.turno_id === produccion.turnos[2]!.id && e.tipo === 'consumo'));
  const i = indicadorDiferencia(l, { ...produccion, eventos: sin }, p);
  assert.equal(i.valor, 0);
  assert.match(i.nota!, new RegExp(`No cuenta ${kilos(8000)} kg`));
  const tres = [1, 2, 3].map((n) => ({ ...produccion.turnos[2]!, id: `z${n}`, fecha: mas(HOY, -n), estado: 'aprobado' })), es = tres.flatMap((t): EventoBalance[] => [{ turno_id: t.id, tipo: 'consumo', clase: 'materia_prima', destino: null, kg: 100, estimada: false }, { turno_id: t.id, tipo: 'envasado', clase: null, destino: null, kg: 100, estimada: false }]);
  assert.ok(faltantes(l, tres, es, []).some((x) => /cuadra exacto/.test(x.que)));
});
test('respaldo: lo estimado no se muestra como pesado ni comprobado, y las dos cifras del ERP se ponen juntas', () => {
  const r = tablaRespaldo(produccion.lineas, produccion.turnos, f.eventos as never, p).filas;
  assert.deepEqual(r.map((x) => x.map((c) => c.v ?? null)), [[null, 40000, 0, null, null], [null, null, 12000, null, null]]);
  assert.equal(r[0]![4]!.t, 'Sin respaldo');
  const corte = (desde: string, hasta: string) => tablaRespaldo([{ ...produccion.lineas[0]!, harina: { ...produccion.lineas[0]!.harina!, cortes: [{ desde, hasta, estado: 'aprobado', real_kg: 580000 }] } } as never], produccion.turnos, [], p).filas[0]![4]!.v ?? null;
  assert.deepEqual([corte(p.desde, p.hasta), corte('2027-02-01', '2027-02-15')], [580000, null], 'un corte de otro período no comprueba este');
  assert.equal(tablaDosCifras(produccion.lineas, produccion.cumplimiento), null, 'si coinciden no hay nada que decir');
  const otra = { ...produccion.cumplimiento!, dias: [...produccion.cumplimiento!.dias, { fecha: HOY, linea_id: f.ids.H, linea: 'Harina integral', plan_kg: null, real_kg: 5000 }] };
  assert.deepEqual(tablaDosCifras(produccion.lineas, otra as never)!.filas[0]!.map((c) => c.v ?? null), [null, 40000, 45000, 5000]);
});
test('merma: HIS-EXT y descarte no se cuentan otra vez', () => {
  assert.equal(mermaKg({ merma_kg: 1000, his_ext_kg: 800, descarte_kg: 200 }), null);
  assert.equal(mermaKg({ merma_kg: 1050, his_ext_kg: 800, descarte_kg: 200 }), 50);
});
test('el envasado de harina va aparte y no suma a la producción', () => {
  const is = seccionesProduccion(produccion, p, HOY).flatMap((s) => s.indicadores ?? []);
  assert.equal(is.find((i) => i.id === 'envasado')!.valor, 6000);
  assert.equal(is.find((i) => i.id === 'produccion-harina')!.valor, 40000);
});
test('plan: cuenta los días cerrados con plan, sin hoy, igual que Cumplimiento del plan', () => {
  const i = indicadorPlan(produccion.cumplimiento, HOY, p);
  assert.equal(Math.round(i.valor! * 10) / 10, 80.8); // (14000 + 16000 + 12000) / 52000
  assert.match(i.nota!, /2 de 3 días/);
  assert.equal(indicadorPlan({ dias: [], turnos: [], cambios: [] }, HOY, p).falta, 'registro');
});
test('turnos: jefe faltante y turno en marcha se dicen; ninguna celda inventa un cero', () => {
  const t = tablaTurnos(produccion);
  assert.equal(t.filas[0]![8]!.t, 'Turno en marcha');
  assert.ok(t.filas.some((x) => x[3]!.t === 'Pendiente de registro'));
  assert.ok(t.filas.every((x) => x[8]!.v !== 0));
});

/** Las mismas ventas, pero la segunda pide justo lo que hay en sacos. */
const justo = { ...inventario, compromisos: inventario.compromisos!.map((c, i) => (i ? { ...c, por_reservar_kg: 4000, faltante_kg: 0, por_producir_kg: 0 } : c)) };
test('disponible: suma variantes en su base, descuenta cada compromiso una vez y deja el granel aparte', () => {
  const a = disponibles(inventario.existencias!, justo.compromisos!, inventario.bases, inventario.nombres).find((x) => x.producto === 'Producto A')!;
  assert.deepEqual([a.liberado, a.comprometido, a.libre, a.granel], [9000, 7000, 2000, 17000]);
  const i = indicadorDisponible(justo);
  assert.deepEqual([i.valor, i.falta], [2000, 'validacion']);
  assert.equal(disponibles(inventario.existencias!, justo.compromisos!, inventario.bases, inventario.nombres).find((x) => x.producto === 'Producto B')!.libre, 0, 'lo retenido no se vende');
});
test('disponible: la cuenta completa cierra y cada kilo está en un solo estado', () => {
  const e = escalera(inventario.existencias!, justo.compromisos!, inventario.bases, inventario.nombres);
  assert.equal(e.total, 33000);
  assert.equal(e.total, e.retenido + e.analisis + e.produccion + e.otros + e.carga + e.reservado + e.sinReserva);
  assert.equal(e.sinReserva - e.granelLiberado - e.asignado, e.libre);
  assert.deepEqual([e.libre, e.granelLibre], [2000, 17000]);
  const co = [{ ...inventario.compromisos![0]!, por_reservar_kg: 20000, disponible_kg: 9000, faltante_kg: 0 }], x = escalera(inventario.existencias!, co, inventario.bases, inventario.nombres);
  assert.deepEqual([x.libre, x.envasar, x.granelLibre], [0, 11000, 6000], 'el granel que ya espera un pedido no queda libre');
  assert.match(indicadorDisponible({ ...inventario, compromisos: co }).nota!, /no tienen pedido/);
});
test('silos: el exceso no se compensa con otro silo y el espacio verificado exige un control', () => {
  const is = seccionesInventario(inventario)[0]!.indicadores!;
  const v = (id: string) => is.find((i) => i.id === id)!;
  assert.equal(v('exceso').valor, 3000);
  assert.equal(v('libre').valor, 3000);
  assert.equal(v('libre').falta, 'validacion', 'capacidad provisional');
  assert.equal(textoValor(v('verificado')), 'Sin respaldo');
});
test('conteo a ciegas: con un conteo abierto no aparece ningún saldo en ninguna vista, tabla, informe ni respuesta', () => {
  const o = saldosOcultos(conteo)!;
  assert.equal(o.falta, 'conteo');
  const d: DatosPanel = { ...panel, produccion: { ...produccion, oculto: o }, inventario: conteo, comercial: { ...comercial, oculto: o }, finanzas: { ...finanzas, soyaSinPrecio: { lotes: 2, kg: null } } };
  // Existencias, y también lo que permite deducirlas: consumo de soya, entradas, HIS-EXT, envasado desde silo y soya recibida.
  const saldos = ['13000', '13.000', '17000', '17.000', '8000', '8.000', '30.000 kg', '42.000 kg', '16.800 kg', '6.000 kg liberados', '19.000 kg', '11.000 kg', '3.100 kg'];
  for (const v of VISTAS.map((x) => x.id)) {
    const t = textos(secciones(v, d));
    for (const s of saldos) assert.ok(!t.includes(s), `${v} muestra ${s}`);
  }
  assert.equal(textoValor(indicadorDisponible(conteo)), 'Oculto por el conteo físico');
  assert.equal(indicadorCobertura(conteo).valor, null);
  assert.equal(cobVentas(d.comercial!).valor, null);
  const libro = JSON.stringify(hojas(capitulos(capitulosDe('todo'), d, []), []));
  for (const s of saldos) assert.ok(!libro.includes(s), `el Excel muestra ${s}`);
  assert.match(responder('¿cuánto stock hay?', secciones('resumen', d), [])!.frases.join(' '), /oculto por el conteo/i);
});
test('conteo a ciegas: si no se puede saber si hay conteo, los saldos tampoco se muestran', () => {
  assert.equal(saldosOcultos({ silos: null, cuenta: false })!.falta, 'lectura');
  assert.equal(indicadorDisponible({ ...inventario, silos: null }).valor, null);
  assert.equal(saldosOcultos({ silos: { ...f.silos, conteo_abierto: 'x' } as never, cuenta: false }), null, 'quien no cuenta sí los ve');
});

test('ventas netas: sin anuladas ni facturas por regularizar, menos notas de crédito y sin sumar monedas', () => {
  assert.deepEqual(ventasNetas(comercial.facturas!), { BOB: 11500, USD: 2000, documentos: 3, porRegularizar: 1 });
  const i = indicadorVentas(comercial, p);
  assert.deepEqual([i.valor, i.falta], [11500, 'validacion']);
  assert.match(i.ademas!, /USD/);
  assert.equal(textoValor(indicadorVentas({ facturas: undefined, facturasPrevias: undefined }, p)), 'Sin acceso');
  assert.equal(textoValor(indicadorVentas({ facturas: [], facturasPrevias: [] }, p)), 'Pendiente de registro');
});
test('despachos sin salidas no es cero y la cobertura usa cada lote una vez', () => {
  assert.equal(indicadorDespachos(comercial, p).valor, null);
  assert.equal(Math.round(cobVentas(comercial).valor!), 64); // (2000 + 3000 + 4000) de 14000
});
const plan = (dias: { fecha: string; kg: number }[], x: Partial<PlanPanel> = {}): PlanPanel => ({ aprobado: { version: 1, congelado_hasta: HOY, dias: dias.map((d) => ({ ...d, linea_id: 'l', producto_id: f.ids.P1, congelado: true })) }, diasLiberacion: new Map([[f.ids.P1, 1]]), producidoHoy: new Map(), bases: inventario.bases, demanda: [], ...x });
test('pedidos: en sacos, por envasar, por liberar, en el plan y sin plan suman lo pedido, sin contar nada dos veces', () => {
  const cs = [{ ...f.compromisos[0]!, por_reservar_kg: 10000, disponible_kg: 3000, faltante_kg: 4000, por_liberar_kg: 1000, por_producir_kg: 3000 }, { ...f.compromisos[1]!, por_reservar_kg: 9000, disponible_kg: 0, faltante_kg: 9000, por_producir_kg: 9000 }] as never[];
  const xs = coberturaPedidos(cs, plan([{ fecha: HOY, kg: 5000 }, { fecha: mas(HOY, -1), kg: 9999 }]), HOY), t = totalCobertura(xs);
  assert.deepEqual(xs.map((x) => [x.pide, x.sacos, x.envasar, x.liberar, x.plan, x.sinPlan]), [[12000, 5000, 3000, 1000, 3000, 0], [9000, 0, 0, 0, 2000, 7000]]);
  assert.equal(t.pide, t.sacos + t.envasar + t.liberar + t.plan + t.sinPlan);
  assert.deepEqual(xs.map((x) => x.nivel), ['alto', 'alto']);
  assert.match(xs[1]!.motivo, /no están en el plan aprobado/);
});
test('pedidos: un plan que se libera después de la entrega llega tarde, y lo producido hoy no se cuenta otra vez', () => {
  const c = [{ ...f.compromisos[1]!, por_reservar_kg: 4000, disponible_kg: 0, faltante_kg: 4000, por_producir_kg: 4000 }] as never[];
  assert.equal(coberturaPedidos(c, plan([{ fecha: HOY, kg: 4000 }]), HOY)[0]!.nivel, 'medio');
  assert.match(coberturaPedidos(c, plan([{ fecha: mas(HOY, 1), kg: 4000 }]), HOY)[0]!.motivo, /liberado recién/);
  assert.deepEqual(planLiberado(plan([{ fecha: HOY, kg: 4000 }], { producidoHoy: new Map([[f.ids.P1, 1500]]) }), HOY).get(f.ids.P1), [{ listo: mas(HOY, 1), kg: 2500 }]);
  const vencido = coberturaPedidos([{ ...f.compromisos[0]!, fecha: mas(HOY, -1) }] as never[], plan([]), HOY)[0]!;
  assert.deepEqual([vencido.nivel, vencido.motivo], ['alto', 'Venció con el producto listo en sacos']);
});
test('pedidos: lo producido hoy de más no le quita kilos al plan de mañana, y a igual fecha va primero el urgente', () => {
  const x = planLiberado(plan([{ fecha: HOY, kg: 20000 }, { fecha: mas(HOY, 1), kg: 20000 }], { producidoHoy: new Map([[f.ids.P1, 30000]]) }), HOY).get(f.ids.P1)!;
  assert.deepEqual(x.map((d) => d.kg), [0, 20000]);
  const c = (venta: string, prioridad: string) => ({ ...f.compromisos[1]!, venta, prioridad, fecha: mas(HOY, 5), por_reservar_kg: 4000, disponible_kg: 0, faltante_kg: 4000, por_producir_kg: 4000 });
  const r = coberturaPedidos([c('A', 'normal'), c('B', 'urgente')] as never[], plan([{ fecha: HOY, kg: 4000 }]), HOY);
  assert.deepEqual(r.map((y) => [y.c.venta, y.plan]), [['B', 4000], ['A', 0]]);
});
test('pedidos: una reserva sobre un lote que Calidad detuvo no figura lista en sacos', () => {
  const c = { ...f.compromisos[0]!, reservado_kg: 5000, por_reservar_kg: 0, disponible_kg: 0 }, x = coberturaPedidos([c] as never[], plan([]), HOY, new Map([[c.id, 5000]]))[0]!;
  assert.deepEqual([x.sacos, x.liberar, x.nivel], [0, 5000, 'alto']);
  assert.match(x.motivo, /detenidos por Calidad/);
});
test('granel: lo vendido a granel no queda libre, y lo rechazado no se suma al liberar', () => {
  const ex = [{ ...inventario.existencias![2]!, fisico_kg: 100000, disponible_kg: 100000 }, { ...inventario.existencias![0]!, fisico_kg: 20000, retenido_kg: 20000, reservado_kg: 0, disponible_kg: 0, impedimento: 'Rechazado' }];
  const co = [{ ...inventario.compromisos![0]!, presentacion: 'granel', por_reservar_kg: 60000, disponible_kg: 60000, faltante_kg: 0 }], e = escalera(ex, co, inventario.bases, inventario.nombres);
  assert.deepEqual([e.granelLibre, e.liberarLibre, e.otros], [40000, 0, 20000]);
  const sinPres = indicadorDisponible({ ...inventario, compromisos: [{ ...inventario.compromisos![0]!, presentacion: null }] });
  assert.match(sinPres.nota!, /sin presentación definida/);
});
test('una lectura fallida no se muestra como cero ni como falta de registro', () => {
  const d: DatosPanel = { ...panel, pendientes: { lista: [], sinLeer: ['las alarmas'] } };
  assert.equal(secciones('resumen', d).flatMap((s) => s.indicadores ?? []).find((i) => i.id === 'no-coinciden')!.falta, 'lectura');
  assert.match(responder('¿Qué debo decidir hoy?', [], [], false)!.frases[0]!, /No se pudieron leer/);
  assert.equal(indicadorVentas({ facturas: [comercial.facturas![4]!], facturasPrevias: [] }, p).valor, null, 'solo facturas por regularizar no son cero ventas');
  assert.equal(indicadorProduccion({ ...produccion.lineas[0]!, produccion_kg: 0 }, undefined, p).valor, null, 'un turno abierto sin kilos no produjo cero');
  assert.equal(tablaTurnos({ ...produccion, manoObra: [], sinJefes: true }).filas[0]![3]!.t, 'No se pudo leer');
  assert.match(indicadorVentas({ facturas: comercial.facturas, facturasPrevias: null }, p).comparacion!, /No se pudo leer/);
  assert.match(leer('lib/panel/panelServidor.ts'), /leerCarteraClientes\(supabase, hoy, true\)[\s\S]*leerCarteraProveedores\(supabase, hoy, true\)/);
});
test('faltante por fecha: acumula lo pedido y solo cuenta el plan ya liberado ese día', () => {
  const d = (dias: number, kg: number) => ({ base: f.ids.P1, producto: 'Producto A', fecha: mas(HOY, dias), kg });
  const x = faltantePorFecha(plan([{ fecha: HOY, kg: 4000 }, { fecha: mas(HOY, 3), kg: 6000 }], { demanda: [d(-2, 5000), d(2, 6000), d(9, 10000)] }), new Map([[f.ids.P1, { sacos: 1000, granel: 500, espera: 1500 }]]), HOY);
  assert.deepEqual(x.map((y) => [y.fecha, y.pide, y.plan, y.falta]), [[HOY, 5000, 0, 2000], [mas(HOY, 2), 11000, 4000, 4000], [mas(HOY, 9), 21000, 10000, 8000]]);
  assert.deepEqual(x.map((y) => [y.hoySacos, y.siEnvasa, y.siLibera]), [[4000, 3500, 2000], [10000, 9500, 8000], [20000, 19500, 18000]], 'cada escenario supone cumplido el anterior');
  assert.deepEqual(x.map((y) => y.cubre), [mas(HOY, 1), mas(HOY, 4), null], 'el primer día en que alcanza, o ninguno');
});
test('pedidos: con el conteo a ciegas solo se ve lo pedido', () => {
  const t = tablaPedidos(coberturaPedidos(f.compromisos as never, plan([]), HOY), true);
  assert.equal(t.columnas.length, 5);
  assert.ok(t.filas.every((x) => x.length === 5));
});
test('soya comprada: recibida, existente y por pagar son cosas distintas; sin precio la deuda se desconoce', () => {
  const t = tablaSoya(finanzas, { ...inventario, materias: [{ nombre: 'Soya de ejemplo', liberadoKg: 5000, enAnalisisKg: 1000 }] } as unknown as DatosInventario);
  assert.deepEqual(t.filas[0]!.map((c) => c.v ?? null), [null, 2, 19000, 6000, 19000, null, null]);
  assert.match(t.filas[0]![6]!.t, /Pendiente de valorización/);
  assert.equal(tablaSoya(finanzas, conteo).filas[0]![3]!.t, 'Oculto por el conteo físico');
});
test('resumen: los bloques van en el orden de Gerencia y las ocho tarjetas dicen unidad, estado, comparación y detalle', () => {
  assert.deepEqual(secciones('resumen', panel).map((s) => s.titulo), ['Operación y compromisos', 'Capacidad de harina', 'Ventas y producción', 'Inventarios y autonomía', 'Liquidez y obligaciones', 'Confiabilidad de los datos', 'Desempeño operativo']);
  assert.deepEqual(tarjetas(panel).map((i) => i.nombre), ['Harina integral', 'Soya para leche', 'Ventas locales', 'Despachos', 'Producto terminado', 'Libre para ventas nuevas', 'Caja y bancos', 'Cartera del ERP']);
  assert.ok(tarjetas(panel).every((i) => i.unidad && i.corte && i.enlace && (i.valor !== null || i.falta)));
  assert.equal(capitulos(['resumen'], panel, decisionesDe(panel))[0]!.secciones[1]!.titulo, 'Decisiones prioritarias');
  assert.equal(comparacionCorta('▲ +10 % contra el tramo comparado', p, false), '▲ +10 % contra el tramo anterior');
  assert.equal(comparacionCorta(undefined, p, true), 'Saldo de hoy, no se compara');
});
// ── Resumen ejecutivo 01.01 ──
const T0 = Date.parse(`${HOY}T14:00:00Z`), hora = (h: number) => new Date(T0 + h * 3_600_000).toISOString();
const turnoHoy = (x: Partial<NonNullable<DatosHoy['turnos']>[number]> = {}) => ({ id: 't', linea_id: f.ids.H, fecha: HOY, estado: 'abierto', turno: 'Mañana', inicio: '07:00', fin: '19:00', abierto_en: hora(-3), cerrado_en: null, jefe: 'Jefe de ejemplo', devuelto: false, tardio: false, ...x });
const planta: DatosHoy = { dia: HOY, ahora: hora(0), resumen: [{ ...f.lineas[0]!, turnos: 1, produccion_kg: 5000, horas: { ...f.lineas[0]!.horas, marcha_h: 2.5, parada_min: 30 } }] as never, turnos: [turnoHoy()], ultimos: new Map([[f.ids.H, hora(-1)]]), plan: new Map([[f.ids.H, 20000]]), marcha: new Map(), enPrueba: new Set([f.ids.H]) };
const H = f.lineas[0]!, L = f.lineas[1]!;
test('01.01 líneas: un turno abierto no prueba la marcha, y cada hecho va por separado', () => {
  const x = lineaHoy(H, planta);
  assert.deepEqual([x.fisico.t, x.turno.t, x.jefe.t], ['Marcha sin confirmar', 'Mañana, abierto', 'Jefe de ejemplo']);
  assert.deepEqual([x.produccion.kg, x.plan.kg, x.avance.pct], [5000, 20000, 25]);
  assert.match(x.ritmo.t, /por fórmula/); assert.match(x.nota, /estimada.*en prueba/i);
  assert.equal(lineaHoy(H, { ...planta, marcha: new Map([[f.ids.H, 'operando' as const]]) }).fisico.t, 'En marcha');
  assert.equal(lineaHoy(H, { ...planta, marcha: new Map([[f.ids.H, 'sin-senal' as const]]) }).fisico.t, 'Marcha sin confirmar', 'sin señal no es detenida');
});
test('01.01 líneas: sin turno, sin plan, sin dato y cero confirmado se dicen distinto', () => {
  const x = lineaHoy(L, { ...planta, turnos: [] });
  assert.deepEqual([x.produccion.kg, x.produccion.t, x.plan.t, x.avance.pct, x.avance.t], [null, 'Sin turno hoy', 'Sin plan aprobado hoy', null, 'Sin avance que medir']);
  const roto = lineaHoy(H, { ...planta, resumen: null, turnos: null, ultimos: null, plan: null });
  assert.ok([roto.produccion, roto.turno, roto.ultimo, roto.plan].every((h) => /no se pudo|sin lectura|lectura/i.test(h.t)), roto.turno.t);
  assert.ok(!/\b0 kg/.test(JSON.stringify([x, roto])), 'lo desconocido no se muestra como cero');
});
test('01.01 líneas: el turno de noche cruza la medianoche y no se da por vencido antes de tiempo', () => {
  const noche = turnoHoy({ fecha: mas(HOY, -1), turno: 'Noche', inicio: '19:00', fin: '07:00', abierto_en: `${mas(HOY, -1)}T23:05:00Z` }), a = (iso: string) => lineaHoy(H, { ...planta, dia: mas(HOY, -1), ahora: iso, turnos: [noche] }).turno.t;
  assert.equal(a(`${HOY}T06:00:00Z`), 'Noche, abierto');
  assert.equal(a(`${HOY}T13:00:00Z`), 'Noche, abierto fuera de su horario');
  assert.match(lineaHoy(H, { ...planta, turnos: [turnoHoy({ devuelto: true })] }).turno.t, /devuelto/);
});
test('01.01 capacidad: el tiempo solo existe si entra más de lo que sale', () => {
  assert.deepEqual([llenado(9000, 2000, 0), llenado(9000, 2000, 1000)].map(textoLlenado), ['4 h 30 min', '9 h 0 min']);
  assert.deepEqual([llenado(9000, 2000, 2000), llenado(9000, 1000, 2000), llenado(0, 2000, 0), llenado(9000, NaN, 0), llenado(9000, -1, 0)].map((x) => x.tipo), ['sin-neto', 'sin-neto', 'sin-espacio', 'revisar', 'revisar']);
  assert.equal(textoLlenado(llenado(9000, 2000, 2000)), 'Sin llenado neto');
});
test('01.01 capacidad: el simulador parte del ritmo con que el ERP estima la harina y lo distingue de la capacidad nominal', () => {
  const l = { capacidad_kg_h: 1600, harina: { factor_en_uso: 0.75 } };
  assert.deepEqual(ritmoHarina(l), { ritmo: 1200, nominal: 1600 });
  assert.equal(textoRitmo(1200, 1600), 'capacidad nominal de 1.600 kg con un factor configurable del 75 %');
  assert.deepEqual([ritmoHarina({ ...l, harina: { factor_en_uso: null } }), textoRitmo(1600, 1600)], [{ ritmo: 1600, nominal: 1600 }, 'la capacidad nominal'], 'sin factor no se inventa uno');
  assert.deepEqual(ritmoHarina({ capacidad_kg_h: null, harina: null }), { ritmo: null, nominal: null });
  const c = capacidadDe({ ...panel, produccion: { ...produccion, lineas: produccion.lineas.map((x) => (x.estimado ? { ...x, capacidad_kg_h: 1600, harina: { ...x.harina!, factor_en_uso: 0.75 } } : x)) } })!;
  assert.match(tablaCapacidad(c).nota!, /Si entran 1\.200 kg por hora, capacidad nominal de 1\.600 kg con un factor configurable del 75 %, y no se envasa nada, ese espacio dura 5 h 0 min/);
});
test('01.01 capacidad: el exceso va aparte y el silo incompatible, retenido o sin capacidad no presta su lugar', () => {
  const c = capacidadDe(panel)!, s = f.silos.silos as Record<string, unknown>[];
  assert.deepEqual([c.libre, c.exceso, c.registrada, c.capacidad, c.sinMedir], [6000, 3000, 17000, 20000, 1], 'los 3.000 kg de más no se restan de los 6.000 libres');
  assert.deepEqual(alLimite(c).map((x) => x.codigo), ['SILO-1']);
  const con = (x: object) => capacidadHarina({ ...inventario, silos: { ...f.silos, silos: [s[0], { ...s[1], id: 'c', codigo: 'SILO-3' }, { ...s[1], ...x }] } } as never)!;
  for (const x of [{ producto: 'Otro producto' }, { capacidad_kg: null }, { lotes: [{ id: 'z', codigo: 'Z', fecha: HOY, estado: 'retenido', saldo_kg: 4000, sin_control_kg: 0 }] }]) { const r = con(x); assert.equal(r.libre, 6000); assert.ok(r.silos[2]!.excluido, JSON.stringify(x)); }
  assert.equal(capacidadDe({ ...panel, inventario: conteo }), null, 'con el conteo abierto no hay capacidad que mostrar');
  assert.match(tablaCapacidad(c).nota!, /no se descuentan de otro/);
});
test('01.01 decisiones: orden por impacto, causa agrupada sin perder registros y verificación del silo lleno', () => {
  const d = decisionesDe(panel), orden = ['seguridad', 'calidad', 'parada', 'comercial', 'economica', 'seguimiento'], n = d.map((x) => orden.indexOf(x.clase));
  assert.deepEqual(n, [...n].sort((a, b) => a - b));
  assert.equal(d.filter((x) => /silo/.test(x.id)).length, 1);
  const camion = d.find((x) => x.id === 'camiones')!;
  assert.equal(camion.casos, 2, 'los dos avisos del camión siguen contados');
  const t = new URL(camion.enlace, 'https://x').searchParams.get('t');
  if (t) assert.equal(filtrarTrabajo(lista, { t }, HOY).length, 2, 'el enlace abre los dos');
  assert.ok(!decisionesDe({ ...panel, inventario: conteo }).some((x) => x.id === 'silos'), 'con el conteo abierto no se dice que un silo está lleno');
});
test('01.01 compromisos: las próximas entregas salen por fecha, y con el conteo abierto sin existencias', () => {
  const pl = { bases: new Map(), dias: [], ultimo: null } as unknown as PlanPanel, xs = coberturaPedidos([...f.compromisos, { ...f.compromisos[0]!, id: 'v', venta: 'PED-0', fecha: mas(HOY, -2) }] as never[], pl, HOY), t = tablaProximas(xs, HOY, false), c = tablaCobertura(xs, HOY);
  assert.deepEqual(t.filas.map((x) => x[2]!.t), ['PED-1', 'PED-2'], 'lo vencido no se cuenta como próximo');
  assert.match(t.nota!, /2 entregas vencen en 72 horas.*1 pedido ya venció/);
  assert.equal(c.filas.reduce((a, x) => a + Number(x[4]!.v), 0), totalCobertura(xs).pide, 'cada kilo pedido está en un solo renglón');
  assert.ok(!tablaProximas(xs, HOY, true).columnas.some((x) => /sacos/i.test(x.t)), 'con el conteo abierto no se dice qué hay');
});
test('01.01 confianza: cada control dice cuántos de cuántos y no hay índice general ni nota de personas', () => {
  const cs = controles(panel), t = JSON.stringify(tablaConfianza(cs));
  assert.ok(cs.every((c) => c.falta && c.enlace && (c.cumple === null || c.de === null || c.cumple <= c.de)));
  assert.match(t, /sin calcular/); assert.doesNotMatch(t, /Jefe de ejemplo/);
  assert.ok(!controles({ ...panel, finanzas: { ...finanzas, acceso: false } as never }).some((c) => c.area === 'Finanzas'));
});
test('01.01 monitor: el servidor no lee ventas, inventarios ni finanzas, y la pantalla no pone nombres ni títulos', () => {
  assert.deepEqual([...PARTES_MONITOR].sort(), ['hoy', 'pendientes', 'produccion']);
  const pag = leer('app/(panel)/inicio/page.tsx'), res = leer('app/(panel)/inicio/Resumen.tsx'), mon = res.slice(res.indexOf('export function DecisionesMonitor'));
  assert.match(pag, /if \(monitor\) \{\s*const m = await leerPanel\(supabase, acceso, p, hoy, PARTES_MONITOR\);/);
  assert.doesNotMatch(mon, /\.(titulo|responsable|magnitud|enlace|consecuencia)\b/);
  assert.match(res, /monitor \? \{ \.\.\.x, jefe: \{ t: 'No se muestra en el monitor' \} \}/);
});
test('01.01 pantalla: ocho tarjetas con método y destino, y solo Yacuiba activa', () => {
  const t = tarjetas({ ...panel, planta });
  assert.equal(t.length, 8); assert.match(t[0]!.ademas!, /^Hoy: 5\.000 kg/);
  assert.ok(t.every((i) => i.certeza && i.enlace));
  assert.match(leer('app/(panel)/inicio/Planta.tsx'), /<option key=\{x\} value=\{x\} disabled>/);
  for (const r of ['Capacidad.tsx', 'Pantalla.tsx', 'Resumen.tsx', 'Planta.tsx']) assert.doesNotMatch(leer(`app/(panel)/inicio/${r}`), /'use server'|fetch\(|\.(insert|update|upsert|delete|rpc)\(|<form/, r);
});
test('finanzas: nada es definitivo con saldos, facturas o precios pendientes', () => {
  assert.deepEqual([indicadorCaja(finanzas).valor, indicadorCaja(finanzas).falta], [25000, 'validacion']);
  assert.equal(indicadorCobrar(finanzas).falta, 'validacion');
  const pagar = indicadorPagar(finanzas);
  assert.deepEqual([pagar.valor, textoValor(pagar)], [null, 'Pendiente de registro'], 'cero con soya sin precio no es cero');
  assert.equal(indicadorPagar({ ...finanzas, soyaSinPrecio: { lotes: 0, kg: 0 } }).valor, 0, 'cero comprobado sí es cero');
  const caida = indicadorPagar({ ...finanzas, soyaSinPrecio: null });
  assert.deepEqual([caida.valor, caida.falta], [null, 'lectura'], 'si no se pudo leer la soya sin precio, el cero no está comprobado');
  assert.deepEqual([indicadorPagar({ ...finanzas, pagar: cartera(500, 0), soyaSinPrecio: null }).falta, indicadorCobrar({ ...finanzas, cobrar: [], porFacturar: null }).falta], ['validacion', 'lectura']);
  assert.equal(textoValor(indicadorMargen(finanzas, p)), 'Información insuficiente');
});
test('finanzas: sin permiso no hay ningún monto en tarjetas, vistas ni informe', () => {
  const sin: DatosFinanzas = { ...finanzas, acceso: false, totales: null, cobrar: null, pagar: null, prevision: null, soyaSinPrecio: null };
  const d: DatosPanel = { ...panel, finanzas: sin, comercial: { ...comercial, facturas: undefined, facturasPrevias: undefined, porFacturar: null, ciclos: undefined } };
  const t = [...tarjetas(d), ...secciones('resumen', d).flatMap((s) => s.indicadores ?? [])].filter((i) => ['ventas-locales', 'ventas', 'caja', 'cobrar', 'pagar', 'margen'].includes(i.id)), ids = new Set(t.map((i) => i.id));
  for (const x of ['ventas-locales', 'ventas', 'caja', 'cobrar', 'margen']) assert.ok(ids.has(x), x);
  assert.ok(t.every((i) => i.valor === null && i.falta === 'acceso'));
  const todo = VISTAS.map((v) => textos(secciones(v.id, d))).join('');
  for (const s of ['25.000', '25000', '11.500', '11500', 'Bs ']) assert.ok(!todo.includes(s), `aparece ${s}`);
});
test('margen: con una sola venta sin costo no hay margen', () => {
  assert.deepEqual(margen([{ neto: 100, costo: 60 }, { neto: 50, costo: null }]), { margen: null, pct: null, sinCosto: 1 });
  assert.deepEqual(margen([{ neto: 100, costo: 60 }]), { margen: 40, pct: 40, sinCosto: 0 });
  assert.equal(margen([]).margen, null);
});
test('liquidez: hoy, 7, 15 y 30 días parten del mismo saldo y no se acumulan entre sí', () => {
  const h = liquidez(finanzas.prevision!, 'BOB');
  assert.deepEqual(h.map((x) => [x.dias, x.inicial, x.final]), [[1, 25000, 25000], [7, 25000, 30000], [15, 25000, -10000], [30, 25000, -10000]]);
});

test('pendientes: los cinco grupos por plazo no se repiten y suman el total', () => {
  const z = (plazo: string | null, vencido = false): Pendiente => ({ ...lista[0]!, clave: `${plazo}${vencido}`, plazo, vencido });
  const l = [...lista, z(HOY), z(mas(HOY, 1)), z(mas(HOY, 7)), z(mas(HOY, 8)), z(null), z(mas(HOY, -1), true), z(HOY, true)], c = contarPlazos(l, HOY);
  assert.equal(c.vencidos + c.hoy + c.semana + c.despues + c.sinPlazo, l.length);
  for (const [k, n] of [['vencidos', c.vencidos], ['hoy', c.hoy], ['semana', c.semana], ['despues', c.despues], ['sinplazo', c.sinPlazo]] as const) assert.equal(filtrarTrabajo(l, { f: k }, HOY).length, n, k);
});
test('pendientes: los filtros se combinan y dos avisos del mismo documento son un asunto', () => {
  assert.equal(filtrarTrabajo(lista, { g: 'gerencia' }, HOY).length, 1);
  assert.equal(filtrarTrabajo(lista, { g: 'sin' }, HOY)[0]!.responsable, 'Calidad, por designar');
  assert.equal(filtrarTrabajo(lista, { t: 'pedido_en_riesgo', f: 'vencidos', r: 'Comercial' }, HOY).length, 2);
  assert.equal(asuntos(lista), lista.length - 1);
});
test('decisiones: primero Calidad, un renglón por asunto y se distingue quién decide', () => {
  const d = decisionesDe(panel);
  assert.equal(d[0]!.id, 'lote_sin_liberar');
  assert.equal(d.filter((x) => x.id === 'pedido_en_riesgo').length, 1);
  assert.match(d.find((x) => x.id === 'pedido_en_riesgo')!.titulo, /^2 pedidos/);
  assert.equal(d.find((x) => x.id === 'cxc_anticipado_sin_pago')!.naturaleza, 'gerencia');
  assert.equal(d.find((x) => x.id === 'camiones')!.naturaleza, 'operativa');
  assert.deepEqual([d.find((x) => x.id === 'camiones')!.destino, d.find((x) => x.id === 'cxc_anticipado_sin_pago')!.destino], ['area', 'gerencia']);
  assert.equal(decisiones([{ ...lista[0]!, mio: true }])[0]!.destino, 'usted');
  assert.ok(d.every((x) => x.responsable && x.plazo && x.consecuencia && x.enlace));
  assert.equal(MAX_DECISIONES, 5);
  assert.deepEqual(decisiones([]), []);
});
test('riesgos: cubren todas las áreas y una regla sin datos no se da por buena', () => {
  const de = (x: Partial<Parameters<typeof riesgos>[0]> = {}) => riesgos({ pendientes: lista, pendientesLeidos: true, inventario, lineas: produccion.lineas, planPct: 60, finanzas, periodo: p, ...x });
  const r = de();
  for (const a of ['Producción', 'Calidad', 'Inventarios', 'Compras', 'Comercial', 'Logística', 'Mantenimiento', 'Finanzas']) assert.ok(r.some((x) => x.area === a), a);
  assert.ok(r.every((x) => x.hecho && x.proyeccion && x.horizonte && x.umbral && x.responsable && x.fuente && x.accion && x.resolucion));
  assert.equal(r.find((x) => x.id === 'liquidez')!.nivel, 'alto');
  assert.equal(de({ pendientes: [], pendientesLeidos: false }).find((x) => x.id === 'calidad')!.nivel, 'sin_dato');
  assert.equal(de({ inventario: conteo }).find((x) => x.id === 'silos-llenos')!.nivel, 'sin_dato');
});

test('desempeño: la causa sale del motivo escrito; sin motivo no se atribuye a nadie y no hay puntajes', () => {
  assert.equal(causa('Se cayó el internet'), 'sistema');
  assert.equal(causa('No hubo turno por feriado'), 'sin_turno');
  assert.equal(causa('Esperando análisis de Calidad'), 'otra_area');
  assert.equal(causa('Error al anotar los sacos'), 'operador');
  assert.equal(causa(null), 'sin_registro');
  assert.equal(causa('revisión'), 'sin_registro');
  const t = textos(seccionesDesempeno({ tiempos: null, turnos: [{ id: '1', fecha: HOY, estado: 'aprobado', linea: 'X', jefe: 'Jefe de ejemplo', registro_tardio: true, cierre_tardio: false, devuelto: false, reabierto: false, motivo: null }] }, p));
  assert.match(t, /Pendiente de registro/);
  assert.doesNotMatch(t, /puntaje|ranking|calificación:/i);
});

test('informe: el Excel lleva las mismas cifras que la pantalla y deja vacío lo que no se conoce', () => {
  const cs = capitulos(capitulosDe('todo'), panel, decisionesDe(panel)), hs = hojas(cs, ['Título']), filas = hs[0]!.filas;
  const deVista = VISTAS.flatMap((v) => secciones(v.id, panel).flatMap((s) => s.indicadores ?? []));
  assert.equal(filas.length, deVista.length);
  deVista.forEach((i: Indicador, n) => assert.equal(filas[n]![3], i.valor === null ? null : Math.round(i.valor * 100) / 100, i.nombre));
  assert.equal(new Set(hs.map((h) => h.nombre.toLowerCase())).size, hs.length, 'hojas con nombre propio');
  assert.ok(hs.every((h) => h.nombre.length <= 31));
  assert.deepEqual(capitulosDe('finanzas'), ['finanzas']);
});
test('asistente: responde por reglas con fuente y corte, avisa lo provisional y no adivina', () => {
  const ss = secciones('resumen', panel), ds = decisionesDe(panel);
  const r = responder('¿Cuánto dinero hay en caja?', ss, ds)!;
  assert.ok(r.frases[0]!.includes(kilos(25000)));
  assert.ok(r.fuentes[0]!.t && r.fuentes[0]!.corte && r.supuestos.length);
  assert.match(responder('margen de ganancia', ss, ds)!.frases[0]!, /información insuficiente/i);
  assert.match(responder('¿Qué debo decidir hoy?', ss, ds)!.frases[0]!, /^1\. /);
  assert.equal(responder('¿quién ganó el partido?', ss, ds), null);
});
test('WhatsApp: a un grupo no van montos ni nombres, y no hay código que envíe', () => {
  const x = { planta: 'Ejemplo', periodo: 'x', contenidos: ['operacion', 'decisiones', 'finanzas'], indicadores: tarjetas(panel), decisiones: decisionesDe(panel) };
  const g = mensajeWhatsApp({ ...x, grupo: true }), i = mensajeWhatsApp({ ...x, grupo: false });
  assert.match(i, /Caja y bancos/);
  assert.doesNotMatch(g, /Bs |USD|PED-|LOTE-|Caja|cobrar|pagar|Margen|disponible/);
});

test('el panel solo lee: ninguna escritura, ningún envío y ningún servicio externo en su código', () => {
  for (const r of ['lib/panel/panelServidor.ts', 'lib/panel/informeServidor.ts', 'app/(panel)/inicio/page.tsx', 'app/(panel)/inicio/Piezas.tsx', 'app/(panel)/inicio/Resumen.tsx', 'app/(panel)/inicio/Capacidad.tsx', 'app/(panel)/inicio/Pantalla.tsx', 'app/(panel)/inicio/Historial.tsx', 'app/(panel)/inicio/excel/route.ts', 'app/(panel)/inicio/pdf/route.ts', 'lib/panel/asistente.ts', 'lib/panel/piloto.ts']) {
    const t = leer(r);
    assert.doesNotMatch(t, /\.(insert|update|upsert|delete)\(|alarmas_refrescar|fetch\(|'use server'|functions\.invoke/, r);
  }
  assert.match(leer('lib/panel/panelServidor.ts'), /\{ panel: true \}/);
  assert.match(leer('app/(panel)/pendientes/Trabajo.tsx'), /panel: enPanel/);
});
test('enlaces: cada «Ver detalle» del panel abre una pantalla que existe', () => {
  const dir = new URL('../src/lib/panel/', import.meta.url), rutas = new Set(readdirSync(dir).flatMap((a) => [...readFileSync(new URL(a, dir), 'utf8').matchAll(/['`](\/[a-z][a-z/-]*[a-z])(?=['?`])/g)].map((m) => m[1]!)));
  assert.ok(rutas.size > 15);
  for (const r of rutas) assert.ok(existsSync(new URL(`../src/app/(panel)${r}/page.tsx`, import.meta.url)), r);
});
test('apagado por defecto: sin la variable no hay entrada en el menú y la pantalla lleva al Inicio de siempre', () => {
  assert.match(leer('lib/panel/panelServidor.ts'), /NEXT_PUBLIC_PANEL_GERENCIAL === '1'/);
  assert.match(leer('app/(panel)/inicio/page.tsx'), /if \(!acceso\) redirect\('\/'\)/);
});
test('menú: el panel se agrega solo prendido, a Gerencia y dentro del piloto; «Mi trabajo de hoy» queda igual', () => {
  const inicio = (prendido: boolean, perfil: string, piloto = true) => JSON.parse(spawnSync(process.execPath, ['--input-type=module', '-e',
    `const m = await import('./src/lib/menu.ts'), p = await import('./src/lib/perfiles.ts'); console.log(JSON.stringify((m.modulosPara({ ...p.permisosDe(['${perfil}']), panelPiloto: ${piloto} }).find((g) => g.titulo === 'Inicio')?.enlaces ?? []).map((e) => e.href)));`],
  { cwd: fileURLToPath(new URL('..', import.meta.url)), env: { ...process.env, NEXT_PUBLIC_PANEL_GERENCIAL: prendido ? '1' : '' }, encoding: 'utf8' }).stdout);
  for (const x of ['administrador', 'gerencia']) { assert.deepEqual(inicio(true, x), ['/inicio', '/pendientes']); assert.deepEqual(inicio(false, x), ['/pendientes']); assert.deepEqual(inicio(true, x, false), ['/pendientes']); }
  assert.deepEqual(inicio(true, 'comercial'), ['/pendientes']);
});

test('si el plan no se pudo leer, no se afirma que algo está fuera del plan', () => {
  const xs = coberturaPedidos(f.compromisos as never, { aprobado: null, diasLiberacion: new Map(), producidoHoy: new Map(), bases: new Map(), demanda: [] }, HOY, undefined, false);
  assert.match(xs.find((x) => x.sinPlan > 0)!.motivo, /no se pudo leer el plan/);
  const fila = tablaPedidos(xs, false).filas.find((x) => x[0]!.t === 'PED-2')!;
  assert.deepEqual([fila[8]!.v, fila[9]!.v], [null, null]);
});

test('clasificación: cada consumo dice cómo se obtuvo y un cierre que iguala la entrada a la salida no comprueba nada', () => {
  const e = (x: Partial<EventoBalance>): EventoBalance => ({ turno_id: 'a', tipo: 'consumo', clase: 'materia_prima', destino: null, kg: 100, estimada: false, ...x });
  assert.deepEqual([e({}), e({ estimada: true }), e({ estimada: true, asiento_estimado: true }), e({ cierre_dia_id: 'c', cierre: null }), e({ cierre_dia_id: 'c', cierre: { consumo_medido_kg: null, consumo_fuente: null } }), e({ cierre_dia_id: 'c', cierre: [{ consumo_medido_kg: 100, consumo_fuente: 'bascula' }] }), e({ cierre_dia_id: 'c', cierre: { consumo_medido_kg: 100, consumo_fuente: 'nivel_silo' } })].map(formaConsumo),
    ['turno', 'aproximado', 'receta', 'repartido', 'repartido', 'pesado', 'turno']);
  const h = produccion.lineas[0]!, i = indicadorEntradas(h, produccion, p);
  assert.deepEqual([i.certeza, i.falta], ['mixto', 'validacion']);
  assert.equal(i.partes!.reduce((a, x) => a + x.valor, 0), i.valor, 'las partes suman la cifra');
  assert.equal(etiqueta(i), 'Mixto · pendiente de validación');
  assert.match(textoPartes(i), new RegExp(`Declarado ${kilos(8000)} kg, anotado por el turno; Estimado ${kilos(34000)} kg`));
  assert.equal(indicadorSoya(h, produccion, p).certeza, 'estimado');
  assert.equal(indicadorSoya(produccion.lineas[1]!, produccion, p).certeza, 'declarado');
  assert.deepEqual([indicadorEntradas(h, { ...produccion, eventos: null }, p).falta, indicadorEntradas(h, { ...produccion, eventos: null }, p).certeza], ['validacion', 'estimado'], 'sin los registros no se da por declarado');
});
test('clasificación: la pantalla, el Excel y el asistente dicen las mismas partes', () => {
  const x = secciones('produccion', panel).flatMap((s) => s.indicadores ?? []).find((i) => i.id === 'entradas-harina')!, fila = hojas(capitulos(['produccion'], panel, []), ['T'])[0]!.filas.find((r) => r[2] === x.nombre)!;
  assert.ok(textoPartes(x).length > 0 && fila.includes(textoPartes(x)));
  assert.deepEqual(tarjetas(panel).slice(0, 2).map((i) => [i.valor, i.certeza]), [[40000, 'estimado'], [12000, 'declarado']], 'harina y leche van en tarjetas distintas y no se suman');
  assert.match(responder('¿Cómo va la producción?', secciones('resumen', panel), [])!.frases.join(' '), /Harina integral: 40\.000 kg \(estimado.*Soya para leche: 12\.000 kg \(declarado/);
});
test('balance: la composición separa entradas por método y salidas por camino, y lo envasado desde silo no se suma', () => {
  const h = produccion.lineas[0]!, t = tablaComposicion(h, produccion.turnos, f.eventos as never, []), v = (r: RegExp) => t.filas.filter((x) => r.test(x[0]!.t)).map((x) => x[1]!.v ?? null);
  assert.equal(v(/^Entra /).reduce<number>((a, b) => a + (b ?? 0), 0), v(/^Total que entró/)[0]);
  assert.equal(v(/^(Sale|Pasa) /).reduce<number>((a, b) => a + (b ?? 0), 0), v(/^Total que salió/)[0]);
  assert.deepEqual([v(/^Total que salió/)[0], v(/^Diferencia/)[0], v(/envasado desde silo/)[0]], [40000, 2000, 6000]);
  assert.match(t.filas.find((x) => x[0]!.t === 'Rendimiento aparente')![3]!.t, /Repite el supuesto[\s\S]*No es un rendimiento industrial comprobado ni sirve para evaluar al personal/);
  assert.doesNotMatch(JSON.stringify(t), /merma real/);
  const l = produccion.lineas[1]!, tabla = tablasBalance(l, produccion.turnos, f.eventos as never, [])[1]!;
  assert.deepEqual([tabla.filas[0]![2]!.v, tabla.filas[0]![2]!.t], [null, 'Nada anotado'], 'un insumo que nadie anotó no es un cero comprobado');
});
test('inventario: el desglose y los lotes suman la existencia, y ningún kilo está en dos estados', () => {
  const t = tablaDesglose(inventario), tot = t.filas.filter((r) => r[0]!.t.startsWith('Total ')), det = t.filas.filter((r) => !r[0]!.t.startsWith('Total ')), col = (rs: typeof t.filas, k: number) => rs.reduce((a, r) => a + (r[k]!.v ?? 0), 0), x = escalera(inventario.existencias!, inventario.compromisos!, inventario.bases, inventario.nombres);
  for (const k of [3, 4, 5, 6, 7, 8]) assert.equal(col(det, k), col(tot, k));
  assert.deepEqual([col(tot, 4), col(tot, 8), col(tot, 10)], [x.total, x.reservado, x.libre]);
  assert.equal(det.find((r) => r[1]!.t === 'especial')?.[0]!.t, 'Producto A', 'la clase se separa del producto');
  for (const r of tablaLotes(inventario).filas) assert.equal(r[4]!.v, r[5]!.v! + r[6]!.v! + r[7]!.v! + r[8]!.v!);
});
test('plazos: el atraso es solo lo que ya debía estar cargado; el contrato vence en su propia fecha', () => {
  const z = { contratoKg: 100000, final: mas(HOY, 30), envios: [-10, -5, 4, 30].map((d) => ({ fecha: mas(HOY, d), kg: 25000 })) };
  assert.deepEqual(entregas(z, 75000, HOY), { cargado: 25000, atrasado: 25000, proxima: mas(HOY, -5), final: mas(HOY, 30) });
  assert.deepEqual(entregas(z, 50000, HOY), { cargado: 50000, atrasado: 0, proxima: mas(HOY, 4), final: mas(HOY, 30) });
  const c = { ...f.compromisos[0]!, fecha: mas(HOY, -6), reservado_kg: 0, por_reservar_kg: 75000, disponible_kg: 0, faltante_kg: 75000, por_liberar_kg: 0, por_producir_kg: 75000 }, pl = plan([], { plazos: new Map([[c.id, z]]) }), x = coberturaPedidos([c] as never[], pl, HOY)[0]!;
  assert.match(x.motivo, /25\.000 kg atrasados de 75\.000 kg/);
  assert.equal(tablaPlazos([x], pl.plazos!).filas[0]![7]!.t, x.entregas!.final.split('-').reverse().join('/'));
  const sinEnvio = coberturaPedidos([{ ...c, por_reservar_kg: 1000 }] as never[], plan([], { plazos: new Map([[c.id, { contratoKg: 1000, final: mas(HOY, -9), envios: [] }]]) }), HOY)[0]!;
  assert.match(sinEnvio.motivo, /sin ningún envío programado. Confirme si ya se entregó por otra vía/);
});
test('facturas: un número anotado o un archivo adjunto no son un documento tributario, y que falten no prueba que no se emitió', () => {
  const c = (id: string, factura: string | null, x: object = {}) => ({ id, mision_id: `v-${id}`, mision: `V-${id}`, cliente: 'Cliente 1', placa: id, factura, salida: '2027-03-10T12:00:00Z', toneladas: 10, ...x }), reg = new Set(['a']);
  const adj = [{ mision_id: 'v-b', asignacion_id: 'b', numero: '73', nombre_original: 'FACTURA COMERCIAL 73.pdf' }, { mision_id: 'v-h', asignacion_id: null, numero: null, nombre_original: 'FACT.69.pdf' }];
  assert.deepEqual([c('a', null), c('b', '73'), c('g', '73'), c('c', null), c('d', '0'), c('e', 'SIN FACTURA'), c('f', null, { salida: null }), c('h', null)].map((x) => estadoFactura(x, reg, adj)), ['registrada', 'adjunta', 'anotada', 'verificar', 'verificar', 'verificar', 'pendiente', 'adjunta'], 'un archivo sin camión vale para todo su viaje');
  const filas = [c('a', null), c('b', '73'), c('g', '74'), c('c', null)] as never;
  assert.deepEqual(tablaFacturas(filas, reg, adj).filas.map((r) => r[1]!.v), [1, 1, 1, 1, 0]);
  assert.match(tablaFacturas(filas, reg, null).nota!, /No se pudieron leer los archivos/);
  assert.deepEqual([numerosFactura('69-72'), numerosFactura('136/26'), numerosFactura('0'), numerosFactura('s/n')], [['69', '72'], ['136/26'], [], []]);
  assert.deepEqual(['FACTURA COMERCIAL 69.pdf', 'FACT.73.pdf', 'Boleta_228_F.74.pdf', 'FACTURA 48 - ENVIO 028.pdf', 'carta.pdf'].map(numeroArchivo), ['69', '73', '74', '48', null]);
  const l = tablaListadoFacturas([c('p', '69'), c('q', '69-72', { cliente: 'Cliente 2' }), c('b', '71')] as never, new Set(), adj).filas;
  assert.deepEqual(l.map((r) => r[7]!.t), ['La 69 figura con 2 clientes', 'La 69 figura con 2 clientes', 'El archivo dice ser la 73']);
});
test('pedidos sin presentación y en big bags: solo es inmediato lo que con seguridad está envasado, y nada se cuenta dos veces', () => {
  const v = (n: number, x: object) => ({ ...f.compromisos[0]!, id: `p${n}`, venta: `P-${n}`, fecha: mas(HOY, n), reservado_kg: 0, disponible_kg: 0, faltante_kg: 0, por_liberar_kg: 0, por_producir_kg: 0, ...x });
  // F05: el pedido sin presentación tomó 9.000 kg de sacos o granel; el de sacos espera 2.000 kg de granel; el de big bags figura entero por producir.
  const cs = [v(1, { presentacion: null, por_reservar_kg: 9000, disponible_kg: 9000 }), v(2, { por_reservar_kg: 5000, disponible_kg: 3000, faltante_kg: 0 }), v(3, { presentacion: 'big_bag_1200', por_reservar_kg: 12000, faltante_kg: 12000, por_producir_kg: 12000 })] as never[];
  const ex = new Map([[f.ids.P1, { sacos: 8000, granel: 12000, espera: 3000, granelListo: 12000, granelEspera: 3000 }]]), xs = coberturaPedidos(cs, plan([{ fecha: HOY, kg: 1000 }]), HOY, undefined, true, ex), t = totalCobertura(xs);
  assert.deepEqual(xs.map((x) => [x.sacos, x.envasar, x.liberar, x.plan, x.sinPlan]), [[0, 9000, 0, 0, 0], [3000, 2000, 0, 0, 0], [0, 1000, 3000, 1000, 7000]]);
  assert.equal(t.pide, t.sacos + t.envasar + t.liberar + t.plan + t.sinPlan);
  assert.ok(xs.reduce((s, x) => s + x.envasar, 0) <= 12000, 'no se reparte más granel del que hay');
  assert.deepEqual([t.sinPresentacion, xs[0]!.sinPresentacion], [1, true]);
  const sinGranel = coberturaPedidos([cs[0]!], plan([]), HOY, undefined, true, new Map([[f.ids.P1, { sacos: 9000, granel: 0, espera: 0, granelListo: 0, granelEspera: 0 }]]))[0]!;
  assert.deepEqual([sinGranel.sacos, sinGranel.envasar], [9000, 0], 'sin granel, lo asignado está en sacos');
  const i = cobVentas({ ...comercial, compromisos: cs, existencias: ex });
  assert.deepEqual([i.falta, /sin presentación|no tiene presentación/.test(i.nota!)], ['validacion', true]);
  const nombres = secciones('comercial', { ...panel, comercial: { ...comercial, plan: plan([]), existencias: ex } }).flatMap((s) => s.indicadores ?? []).map((x) => x.nombre);
  for (const n of ['Disponible inmediatamente', 'Requiere envasado', 'Pendiente de Calidad', 'Producción futura, en el plan', 'Producción futura, sin plan']) assert.ok(nombres.includes(n), n);
});
test('disponible: con un pedido sin presentación queda provisional aunque no haya granel, y el granel de un pedido en big bags no figura libre', () => {
  const sin = { ...inventario.compromisos![0]!, presentacion: null, producto_id: f.ids.P2 }, limpio = { ...inventario, confiabilidad: { ...f.confiabilidad, cobertura: { ...f.confiabilidad.cobertura, pendientes: 0, verificado_kg: 50000 } } } as unknown as DatosInventario;
  assert.deepEqual([indicadorDisponible(limpio).falta, indicadorDisponible({ ...limpio, compromisos: [...f.compromisos, sin] as never }).falta], [undefined, 'validacion']);
  const big = { ...f.compromisos[0]!, presentacion: 'big_bag_1200', reservado_kg: 0, por_reservar_kg: 4000, disponible_kg: 0, faltante_kg: 4000, por_producir_kg: 4000 };
  const e = (co: unknown[]) => escalera(inventario.existencias!, co as never, inventario.bases, inventario.nombres).granelLibre;
  assert.equal(e(f.compromisos) - e([...f.compromisos, big]), 4000);
});
test('rendimiento: si el consumo salió de lo producido, es aparente, queda por validar y nunca evalúa al personal', () => {
  const h = produccion.lineas[0]!, l = produccion.lineas[1]!, i = indicadorRendimiento(h, p, produccion);
  assert.deepEqual([i.nombre, i.certeza, i.falta, Math.round(i.valor!)], ['Rendimiento aparente, harina integral', 'estimado', 'validacion', 95]);
  assert.match(i.nota!, /No es un rendimiento industrial comprobado ni sirve para evaluar al personal/);
  assert.equal(indicadorRendimiento(l, p, produccion).nombre, 'Rendimiento de soya para leche', 'con consumo anotado aparte no es aparente');
  const igualado = { ...produccion, eventos: (f.eventos as { turno_id: string; tipo: string }[]).map((e) => (e.tipo === 'consumo' ? { ...e, estimada: false, asiento_estimado: false, cierre_dia_id: 'c', cierre: { consumo_medido_kg: null, consumo_fuente: null } } : e)) } as unknown as DatosProduccion;
  assert.deepEqual([indicadorRendimiento(l, p, igualado).nombre, indicadorRendimiento(l, p, igualado).falta], ['Rendimiento aparente, soya para leche', 'validacion']);
  assert.match(JSON.stringify(seccionesDesempeno({ tiempos: null, turnos: [] } as never, p)), /el rendimiento es aparente y no evalúa a nadie/);
  assert.doesNotMatch(leer('lib/panel/desempeno.ts').replace(/nota: '[^']*'/g, ''), /rendimiento_pct|indicadorRendimiento/);
  const libro = JSON.stringify(hojas(capitulos(['produccion'], panel, []), ['T']));
  assert.match(libro, /Rendimiento aparente, harina integral/);
  assert.doesNotMatch(libro, /"Rendimiento de harina/);
  const ciego = seccionesProduccion({ ...produccion, oculto: saldosOcultos(conteo) }, p, HOY).flatMap((s) => s.indicadores ?? []);
  assert.ok(!ciego.some((x) => /^rendimiento/.test(x.id)), 'con la producción a la vista, el rendimiento revela el consumo');
});
test('obligaciones: una compra sin precio nunca vale cero, y la cartera del módulo histórico se muestra aparte sin sumarse', () => {
  const s = indicadorSinPrecio(finanzas), g = indicadorPagar(finanzas);
  assert.deepEqual([s.nombre, s.valor], ['Obligaciones pendientes de valorización', 30000]);
  assert.equal(g.valor, null); assert.match(g.nota!, /pendiente de valorización, no una deuda de cero/);
  const viejo = { USD: { saldo: 1500, vencido: 900, porFacturar: 4000 }, BOB: { saldo: 0, vencido: 0, porFacturar: 0 } }, con = { ...finanzas, porFacturar: 0, historico: viejo }, c = indicadorCobrar(con), h = indicadorHistorico(con)!;
  assert.deepEqual([c.valor, c.falta], [9400, 'validacion']); assert.match(c.nota!, /módulo histórico de Cobranzas registra USD 1\.500,00/);
  assert.deepEqual([h.valor, h.falta], [1500, 'validacion']); assert.match(h.nota!, /No se suma/);
  assert.equal(indicadorHistorico(finanzas), null, 'sin acceso no se nombra');
  assert.equal(indicadorHistorico({ ...finanzas, historico: null })!.falta, 'lectura');
  assert.equal(indicadorHistorico({ ...con, acceso: false }), null);
});
test('pendientes: se puede mirar todo, sin límite de fecha, y los avisos cerrados tienen su historial', () => {
  const pag = leer('app/(panel)/inicio/page.tsx'), hist = leer('app/(panel)/inicio/Historial.tsx');
  assert.match(pag, /HORIZONTES = \[HORIZONTE_PENDIENTES, 30, 90, SIN_LIMITE\]/);
  assert.ok(SIN_LIMITE > 365 * 50);
  assert.match(hist, /\.in\('estado', \['resuelta', 'pospuesta'\]\)/); assert.match(hist, /count: 'exact'/); assert.doesNotMatch(hist, /\.gte\(|\.lte\(/, 'desde el primero, sin recortar por fecha');
  assert.doesNotMatch(hist, /\.(insert|update|upsert|delete|rpc)\(/);
});
test('panel apagado: la bandeja de siempre no cambia de texto, de plazos ni de lectura', () => {
  const t = [{ turno_id: 'a', fecha: mas(HOY, -3), linea: 'Harina', turno: null, estado: 'cerrado' as const, responsable: null, cerrado_en: null, pendiente_kg: 10, silo_his: null, silo_soya: null }];
  assert.equal(pendientesHisExt(t)[0]!.vencido, false, 'sin el panel, como antes');
  const s = leer('lib/trabajoServidor.ts');
  assert.match(s, /\$\{panel \? 'sin factura registrada' : 'sin factura'\}/); assert.match(s, /pendientesHisExt\(\(data \?\? \[\]\) as TurnoPorDeclarar\[\], panel \? hoy : undefined\)/); assert.match(s, /abiertas\(\)\.limit\(500\)/); assert.match(s, /if \(p\.vePendientes && !panel\) await supabase\.rpc\('alarmas_refrescar'\)/);
  assert.match(leer('app/(panel)/pendientes/Trabajo.tsx'), /maximo = enPanel \? 1000 : 200/);
  assert.doesNotMatch(leer('app/(panel)/pendientes/page.tsx'), /<Trabajo[^>]*\s(base|horizonte|sinDetalle)=/);
});
test('piloto: hace falta estar en la lista; vacía, mal escrita o sin usuario no entra nadie', () => {
  const a = '00000000-0000-4000-8000-00000000000a', b = '00000000-0000-4000-8000-00000000000b';
  assert.deepEqual([enPiloto(a, a), enPiloto(a.toUpperCase(), ` ${b}, ${a} `), enPiloto(b, a), enPiloto(a, undefined), enPiloto(a, ''), enPiloto(a, '*'), enPiloto(a, a.slice(0, 20)), enPiloto(null, a), enPiloto('', '')], [true, true, false, false, false, false, false, false, false]);
  const s = leer('lib/panel/panelServidor.ts');
  assert.match(s, /if \(!PANEL_GERENCIAL \|\| !permisos\.vePendientes\) return null;[\s\S]{0,120}auth\.getUser\(\)[\s\S]{0,120}enPiloto\(data\.user\?\.id, process\.env\.PANEL_GERENCIAL_PILOTO\)/);
  assert.match(s, /leerPanel\(supabase: Cliente, \{ permisos \}: Acceso,/, 'sin la comprobación del servidor no se puede leer');
  assert.match(leer('lib/panel/informeServidor.ts'), /const acceso = await accesoPanel\(supabase, permisos\);\s+if \(!acceso\) return \{ ok: false/);
  for (const r of ['app/(panel)/inicio/page.tsx', 'app/(panel)/inicio/Vistas.tsx', 'lib/menu.ts']) assert.doesNotMatch(leer(r), /PANEL_GERENCIAL_PILOTO/, 'la lista no sale del servidor');
});
test('lecturas: la misma consulta se pide una vez por página, y cada persona tiene la suya', async () => {
  let n = 0;
  const base = async (u: unknown, o?: RequestInit) => new Response(JSON.stringify({ n: ++n, u: String(u), c: o?.body ?? null })), leerUna = lecturaUnica(base as never);
  const [a, b] = await Promise.all([leerUna('http://x/r', { method: 'POST', body: '{}' }), leerUna('http://x/r', { method: 'POST', body: '{}' })]);
  assert.deepEqual([(await a.json()).n, (await b.json()).n, n], [1, 1, 1]);
  await leerUna('http://x/r', { method: 'POST', body: '{"p":1}' }); await leerUna('http://x/r', { headers: { accept: 'otro' } });
  assert.equal(n, 3);
  const uno = { rest: { fetch: base } }, dos = { rest: { fetch: base } };
  conLecturaUnica(uno); conLecturaUnica(uno); conLecturaUnica(dos);
  assert.notEqual(uno.rest.fetch, dos.rest.fetch);
  await uno.rest.fetch('http://x/r'); await dos.rest.fetch('http://x/r'); await uno.rest.fetch('http://x/r');
  assert.equal(n, 5, 'dos personas, dos lecturas; la repetida no vuelve a la base');
});
test('pendientes: el panel mira los mismos días que la bandeja y contener no es resolver', () => {
  assert.equal(HORIZONTE_PENDIENTES, 7);
  assert.match(leer('lib/trabajoServidor.ts'), /dias = HORIZONTE_PENDIENTES/);
  assert.match(leer('lib/panel/panelServidor.ts'), /leerTrabajo\(supabase, permisos, hoy, \{ panel: true \}\)/);
  const una = (tipo: string) => decisiones([{ ...lista[0]!, tipo, clave: tipo }])[0]!;
  assert.match(una('liberado_sin_inspeccion').contener!, /no dejarlo salir/);
  assert.equal(una('mercado_por_revisar').contener, undefined);
});

test('períodos largos: los tramos cubren todo el año, sin repetir ni saltar un día, y ninguno pasa de 93', () => {
  const ts = tramos({ desde: '2026-01-01', hasta: '2026-12-26' }), largo = (a: string, b: string) => (Date.parse(b) - Date.parse(a)) / 864e5 + 1;
  assert.deepEqual([ts[0]!.p_desde, ts.at(-1)!.p_hasta], ['2026-01-01', '2026-12-26']);
  assert.equal(ts.reduce((s, x) => s + largo(x.p_desde, x.p_hasta), 0), 360);
  assert.ok(ts.every((x) => largo(x.p_desde, x.p_hasta) <= 93));
  ts.slice(1).forEach((x, i) => assert.equal(x.p_desde, mas(ts[i]!.p_hasta, 1)));
  assert.equal(tramos({ desde: HOY, hasta: HOY }).length, 1);
});
test('conteo a ciegas: la bandeja del panel no dibuja el detalle de los avisos, donde puede haber un saldo', () => {
  assert.match(leer('app/(panel)/inicio/page.tsx'), /ciegas = await conteoACiegas\(supabase, permisos\);[\s\S]*<Historial[^>]*sinDetalle=\{ciegas\}[\s\S]*<Trabajo[^>]*sinDetalle=\{ciegas\}/);
  assert.match(leer('app/(panel)/inicio/Historial.tsx'), /a\.detalle && !sinDetalle/);
  assert.match(leer('app/(panel)/pendientes/Trabajo.tsx'), /p\.detalle && !sinDetalle/);
  assert.match(leer('lib/panel/panelServidor.ts'), /silos: error \? null/, 'sin respuesta de la base se supone que cuenta a ciegas');
});
test('plan: de madrugada lo producido se resta del día de planta, y cada producto espera sus propios días de liberación', () => {
  const pl = plan([{ fecha: HOY, kg: 20000 }], { dia: mas(HOY, -1), producidoHoy: new Map([[f.ids.P1, 15000]]), diasLiberacion: new Map([[f.ids.P1, 2]]) });
  assert.deepEqual(planLiberado(pl, HOY).get(f.ids.P1), [{ listo: mas(HOY, 2), kg: 20000 }]);
  assert.match(leer('lib/panel/panelServidor.ts'), /diasLiberacion: new Map\(x\.catalogo\.map/, 'también los productos que nadie planifica');
});
test('HIS-EXT: el turno de un día anterior está fuera de plazo, no «sin plazo»', () => {
  const t = (fecha: string) => ({ turno_id: fecha, fecha, linea: 'Harina', turno: null, estado: 'cerrado' as const, responsable: null, cerrado_en: null, pendiente_kg: 10, silo_his: null, silo_soya: null }), xs = pendientesHisExt([t(mas(HOY, -3)), t(HOY)], HOY), z = contarPlazos(xs, HOY);
  assert.deepEqual([z.vencidos, z.hoy, z.sinPlazo], [1, 1, 0]);
});

test('avisos: un día con ventas solo en dólares no es falta de registro, y los big bags dicen de dónde sale su granel', () => {
  const v = { ...f.facturas[0]!, estado: 'vigente' } as never as Record<string, unknown>, g = graficoVentas({ facturas: [{ ...v, moneda: 'USD' }] as never })!;
  assert.equal(g.puntos[0]!.real, 0); assert.match(g.nota!, /solo en dólares/);
  const c = { ...f.compromisos[0]!, presentacion: 'big_bag_1200', reservado_kg: 0, por_reservar_kg: 1000, disponible_kg: 0, faltante_kg: 1000, por_liberar_kg: 0, por_producir_kg: 1000 }, xs = coberturaPedidos([c] as never[], plan([]), HOY);
  assert.match(tablaPedidos(xs, false).nota!, /big bags, la harina de silo sin pedido figura como «requiere envasado»/); assert.doesNotMatch(tablaPedidos(xs, true).nota!, /big bags/);
});

test('PDF: el pie se mide desde arriba; anclado abajo, algunos largos de página hacían fallar el archivo entero', () => {
  assert.match(leer('lib/pdf/PanelPdf.tsx'), /pie: \{ position: 'absolute', left: 28, right: 28, top: 578,/);
});

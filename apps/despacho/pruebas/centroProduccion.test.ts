import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { diaPlanta } from '../src/lib/planProduccion.ts';
import { cierresDe, capacidadCentro, cursoDe, tablaParadasHoy, ACCESOS, PARTES_ACCESO, casosPanel, conciliaciones, indicadoresBalance, leerAcceso, leerLinea, nominalDe, pesosSuman, recortar, respaldo, seccionesCentro, seccionesTodas, supuestosHoy, tablaAvance, tablaClases, tablaFuentes, tablaMedir, tablaPersonal, tablaPorLote, tablaSubproductos, tarjetasLinea } from '../src/lib/panel/centro.ts';
import { balanceDe } from '../src/lib/panel/balance.ts';
import { capacidadHarina, tablaCapacidad, tablaRitmos } from '../src/lib/panel/capacidad.ts';
import { cierresPendientes, contarCierres, limiteCierreDia, tablaCierres } from '../src/lib/panel/cierres.ts';
import { enCurso } from '../src/lib/panel/enCurso.ts';
import { lineaHoy } from '../src/lib/panel/hoy.ts';
import { conciliar, envasadosDirectos, origenes, produccionRespaldada, tablaConciliacion, tablaLotesSinTurno, tablaOrigenes } from '../src/lib/panel/conciliacion.ts';
import { hojas, capitulos } from '../src/lib/panel/informe.ts';
import { ingredientes, tablaHisExt, tablaMezcla } from '../src/lib/panel/mezcla.ts';
import { minutosNetos, pareto, potencial, tablasParadas, textoHorometro, type Parada } from '../src/lib/panel/paradas.ts';
import { leerPeriodo } from '../src/lib/panel/periodo.ts';
import { enHoras, horasRestantes, lectura, proyectar, ritmoRequerido, type Supuestos } from '../src/lib/panel/proyeccion.ts';
import { saldosOcultos } from '../src/lib/panel/inventario.ts';
import type { Seccion, Tabla } from '../src/lib/panel/modelo.ts';
import { PARTES_MONITOR, type DatosPanel } from '../src/lib/panel/vistas.ts';
import { centroFicticio } from './apoyo/centroFicticio.ts';

const leer = (r: string) => readFileSync(new URL(`../src/${r}`, import.meta.url), 'utf8');
const HOY = '2027-03-17', AHORA = `${HOY}T20:00:00Z`, x = centroFicticio(HOY), { H, L, E1, E2 } = x.ids;
const con = (periodo: Record<string, string>, extra: Partial<DatosPanel> = {}): DatosPanel => { const p = leerPeriodo(periodo, HOY); return { hoy: HOY, periodo: p, leido: AHORA, planta: x.planta(AHORA), produccion: x.produccion(p.desde, p.hasta), centro: x.centro, saldoSilos: { silos: x.f.silos, cuenta: false } as unknown as DatosPanel['saldoSilos'], inventario: null, comercial: null, finanzas: null, pendientes: { lista: [], sinLeer: [] }, desempeno: { tiempos: null, turnos: [] }, fuentes: [], ...extra }; };
const mes = con({ periodo: 'mes' }), dia = con({ periodo: 'dia' });
const deLinea = (d: DatosPanel, id: string) => d.produccion!.lineas.find((l) => l.linea_id === id)!;
const fila = (t: Tabla, primera: string) => t.filas.find((r) => r[0]!.t === primera)!.map((c) => c.t);
const textos = (v: Seccion[] | unknown) => JSON.stringify(v).replace(/[0-9a-f]{8}-[0-9a-f-]{27}/g, '');
const S: Supuestos = { hecho: 5000, meta: 20000, horas: 10, paradas: 0, ritmo: 1000, envasado: 0, espacio: 50000, insumos: null };

test('01.02 conciliación: Tablero más causas da Cumplimiento, al kilo, y cada causa sale de sus registros', () => {
  const [h, l] = conciliaciones(mes);
  for (const c of [h!, l!]) assert.equal(Math.round((c.tablero + c.causas.reduce((s, y) => s + y.kg, 0) + c.residual) * 10), Math.round(c.cumplimiento * 10));
  assert.deepEqual([h!.diferencia, h!.residual, h!.causas.map((c) => [c.clase, c.kg])], [6200, 0, [['sin-turno', 5000], ['directo', 1200]]]);
  assert.deepEqual([l!.diferencia, l!.residual, l!.causas.map((c) => [c.clase, c.kg])], [2500, 0, [['sin-turno', 2500]]]);
  assert.deepEqual([h!.hoy, h!.cerrados], [9000, h!.cumplimiento - 9000]);
});
test('01.02 conciliación: lo que nadie explica queda como residual, y un turno distinto se nombra', () => {
  const pr = mes.produccion!, l = deLinea(mes, H), otra = { ...l, produccion_kg: Number(l.produccion_kg) - 700 };
  assert.equal(conciliar(otra, { ...pr, lotes: x.centro.lotes }, HOY)!.residual, 700);
  assert.match(tablaConciliacion(conciliar(otra, { ...pr, lotes: x.centro.lotes }, HOY)!).filas.find((r) => r[0]!.t === 'Sin explicar')![2]!.t, /hay que revisarlo/);
  const cumplimiento = { ...pr.cumplimiento!, turnos: pr.cumplimiento!.turnos.map((t) => (t.id === x.turnos[3]!.id ? { ...t, real_kg: Number(t.real_kg) - 400 } : t)), dias: pr.cumplimiento!.dias.map((d) => (d.linea_id === H && d.fecha === x.turnos[3]!.fecha ? { ...d, real_kg: Number(d.real_kg) - 400 } : d)) };
  const c = conciliar(l, { ...pr, cumplimiento, lotes: x.centro.lotes }, HOY)!;
  assert.deepEqual([c.residual, c.causas.find((y) => y.clase === 'turno')?.kg], [0, -400]);
  assert.equal(conciliar(l, { ...pr, cumplimiento: null, lotes: [] }, HOY), null, 'sin lecturas no se concilia');
  assert.equal(conciliar(l, { ...pr, eventos: null, lotes: [] }, HOY), null);
});
test('01.02 lotes sin turno: se muestran con su corrección y no se afirma que sobren', () => {
  const t = tablaLotesSinTurno(x.centro.lotes!, mes.produccion!.turnos);
  assert.match(t.nota!, /No se cuentan como producción comprobada del período.*tampoco prueba que esté duplicado/);
  assert.ok(fila(t, 'EJ-002').includes('+300 kg') && fila(t, 'EJ-002').includes('Cuál es la cantidad correcta'));
  assert.ok(fila(t, 'EJ-001').includes('Es anterior al primer turno del período'));
});

test('01.02 balance: las tres cifras van juntas y la diferencia total es la suma de las otras dos', () => {
  const l = deLinea(mes, L), xs = indicadoresBalance(l, mes), v = (t: RegExp) => Number(xs.find((i) => t.test(i.nombre))!.valor);
  assert.deepEqual([v(/total/i), v(/sin entradas/i), v(/completos/i)], [-3000, 3000, 0]);
  assert.equal(v(/total/i), v(/completos/i) - v(/sin entradas/i));
  assert.match(seccionesCentro('leche', mes)[0]!.titulo, /Balance incompleto/);
  assert.match(xs.find((i) => /total/i.test(i.nombre))!.nota ?? '', /no es una pérdida ni un consumo/i);
  // El balance del ERP con los mismos registros: entradas menos salidas.
  const b = balanceDe(mes.produccion!.turnos.filter((t) => t.linea_id === L), x.eventos, false);
  assert.equal(Math.round(b.entra - b.sale), -3000);
});
test('01.02 balance de harina: cuadra en cada día y que cuadre no se da por comprobado', () => {
  const xs = indicadoresBalance(deLinea(mes, H), mes);
  assert.equal(Number(xs.find((i) => /total/i.test(i.nombre))!.valor), 860);
  assert.match(textos(xs), /que cuadre no la comprueba/);
});
test('01.02 leche: las seis clases y los subproductos suman lo mismo que el balance, y una muestra pesada no vuelve pesado al resto', () => {
  const l = deLinea(mes, L), c = tablaClases(l, mes), kg = (t: string) => Number(t.replace(/\./g, '').replace(',', '.').replace(/[^\d.-]/g, '') || 0);
  assert.equal(c.filas.length, 6);
  assert.equal(c.filas.reduce((s, r) => s + kg(r[1]!.t) + kg(r[2]!.t === 'Ninguno' ? '' : r[2]!.t), 0), Number(l.produccion_kg));
  assert.deepEqual(fila(c, 'Clase B').slice(1, 3), ['4.000 kg', '1.000 kg']);
  assert.equal(fila(c, 'Clase A:B')[1], 'Nada anotado');
  assert.equal(Math.round(tablaSubproductos(l, mes).filas.reduce((s, r) => s + kg(r[1]!.t), 0) * 10) / 10, 6000);
});

test('01.02 proyección: el cierre es lo hecho más ritmo por el menor de los tres tiempos', () => {
  const p = proyectar(S, 2000)!;
  assert.deepEqual([p.cierre, p.falta, p.requerido, p.limita, p.efectivas], [15000, 5000, 1500, 'horas', 10]);
  const e = proyectar({ ...S, espacio: 4000 }, 2000)!;
  assert.deepEqual([e.cierre, e.limita, e.llenar], [9000, 'espacio', 4]);
  const i = proyectar({ ...S, espacio: 4000, insumos: 3000 }, 2000)!;
  assert.deepEqual([i.cierre, i.limita], [8000, 'insumos']);
  for (const r of [p, e, i]) assert.equal(r.cierre, S.hecho + S.ritmo * r.efectivas);
});
test('01.02 proyección: envasar a la par de la producción no llena el silo, y envasar más tampoco da un tiempo negativo', () => {
  for (const envasado of [1000, 1600]) { const p = proyectar({ ...S, espacio: 100, envasado }, 2000)!; assert.deepEqual([p.llenar, p.limita, p.cierre], [null, 'horas', 15000]); }
  const lleno = proyectar({ ...S, espacio: 0 }, 2000)!;
  assert.deepEqual([lleno.llenar, lleno.cierre, lleno.limita], [0, 5000, 'espacio']);
  assert.equal(proyectar({ ...S, espacio: 0, envasado: 400 }, 2000)!.cierre, 5000, 'sin espacio no se promete lo que sale envasado');
});
test('01.02 proyección: sin meta no hay faltante, sin horas se dice, y un supuesto imposible no se calcula', () => {
  const s = proyectar({ ...S, meta: null }, 2000)!;
  assert.deepEqual([s.falta, s.requerido, lectura(s, { ...S, meta: null })], [null, null, 'No hay una meta aprobada con la que comparar.']);
  assert.equal(proyectar({ ...S, meta: 0 }, 2000)!.falta, null);
  const h = proyectar({ ...S, horas: 0 }, 2000)!;
  assert.deepEqual([h.requerido, h.cierre, h.limita], [null, 5000, 'nada']);
  assert.match(lectura(h, S), /no quedan horas o ritmo/);
  for (const malo of [{ ritmo: 2001 }, { horas: 25 }, { paradas: 11 }, { envasado: -1 }, { ritmo: NaN }, { espacio: -5 }]) assert.equal(proyectar({ ...S, ...malo }, 2000), null, JSON.stringify(malo));
  assert.equal(ritmoRequerido(100, 300, 2), 0, 'meta cumplida: cero, nunca negativo');
  assert.deepEqual([proyectar({ ...S, hecho: 22000 }, 2000)!.falta, proyectar({ ...S, paradas: 2.5 }, 2000)!.cierre], [0, 12500]);
});
test('01.02 proyección: el espacio desconocido la deja como teórica y no se toma como cero', () => {
  const p = proyectar({ ...S, espacio: null }, 2000)!;
  assert.deepEqual([p.teorica, p.llenar, p.cierre], [true, null, 15000]);
  assert.equal(proyectar({ ...S, insumos: 90000 }, 2000)!.teorica, false);
  assert.equal(enHoras(5.845), '5 h 51 min');
});
test('01.02 día de planta: va de 03:00 a 03:00 y el turno de noche queda en el día en que empezó', () => {
  assert.equal(horasRestantes(HOY, `${HOY}T07:00:00Z`), 24);
  assert.equal(horasRestantes(HOY, '2027-03-18T05:30:00Z'), 1.5);
  assert.equal(horasRestantes(HOY, '2027-03-18T09:00:00Z'), 0);
  assert.equal(diaPlanta('2027-03-18T06:30:00Z'), HOY, '02:30 en Bolivia todavía es el día anterior');
  assert.equal(diaPlanta('2027-03-18T07:00:00Z'), '2027-03-18');
  // El turno de 22:00 a 06:00 se cierra al día siguiente y aun así sus kilos son del día en que abrió.
  const noche = x.turnosHoy(AHORA).find((t) => t.turno === 'Noche')!;
  assert.ok(noche.cerrado_en!.slice(0, 10) > noche.fecha);
  const solo = con({ periodo: 'rango', desde: noche.fecha, hasta: noche.fecha });
  assert.equal(Number(deLinea(solo, H).produccion_kg), 14000);
});

test('01.02 paradas: lo simultáneo cuenta una vez y el rango sale de no saber qué máquina paró', () => {
  const p = (de: number, a: number): Pick<Parada, 'inicio' | 'fin' | 'minutos'> => ({ inicio: new Date(Date.UTC(2027, 2, 17, 8, de)).toISOString(), fin: new Date(Date.UTC(2027, 2, 17, 8, a)).toISOString(), minutos: a - de });
  assert.equal(minutosNetos([p(0, 60), p(30, 45), p(50, 90)]), 90);
  assert.equal(minutosNetos([p(0, 10), p(10, 20)]), 20);
  assert.equal(minutosNetos([p(0, 60), { inicio: null, fin: null, minutos: 15 }]), 75, 'sin hora anotada suma aparte');
  const eq = x.equipos;
  assert.deepEqual(potencial({ equipo_id: E1, nota: null, minutos: 60 }, eq, 1500), { min: 750, max: 750 });
  assert.deepEqual(potencial({ equipo_id: null, nota: null, minutos: 60 }, eq, 1500), { min: 750, max: 1500 });
  assert.deepEqual(potencial({ equipo_id: E1, nota: 'pararon las dos', minutos: 60 }, eq, 1500), { min: 750, max: 1500 });
  assert.equal(potencial({ equipo_id: null, nota: null, minutos: 60 }, [], null), null, 'sin capacidad no se inventan kilos');
});
test('01.02 paradas: Pareto ordenado y acumulado a 100, y lo programado no es pérdida', () => {
  const c = pareto(x.paradas.filter((p) => p.linea_id === H), x.equipos, 1500);
  assert.deepEqual(c.map((y) => y.motivo), ['Corte de energía', 'Falla eléctrica', 'Falla mecánica']);
  assert.equal(Math.round(c.at(-1)!.acumulado), 100);
  const [t] = tablasParadas(deLinea(mes, H), x.paradas, x.equipos);
  assert.match(t!.nota!, /durante 2,6 h, sin contar dos veces lo simultáneo; las causas suman 3,1 h/);
  assert.match(t!.nota!, /no una pérdida comprobada/);
  assert.match(tablasParadas(deLinea(mes, H), null, x.equipos)[0]!.vacio, /No se pudieron leer/);
  assert.doesNotMatch(tablasParadas(deLinea(mes, L), x.paradas, x.equipos)[0]!.nota!, /qué máquina paró/, 'la línea de leche no tiene dos máquinas');
});
test('01.02 horómetros: en prueba y sin instalar no dan horas, eficiencia ni señal', () => {
  assert.equal(textoHorometro(x.equipos[0]!), 'En prueba, sin instalar');
  const ss = seccionesCentro('eficiencia', mes), m = ss.find((s) => s.titulo === 'Máquinas')!.tablas![0]!;
  for (const r of m.filas) assert.deepEqual([r[3]!.t, r[4]!.t], ['Sin medir', 'Sin medir']);
  assert.ok(tablaMedir(mes).filas.every((r) => r[1]!.t === 'Sin base suficiente'));
  assert.match(tarjetasLinea(mes)[0]!.senal, /en prueba, sin instalar/i);
  assert.equal(fila(tablaFuentes(mes), 'Horómetro, Extrusora de ejemplo 1').at(-1), 'No se usa');
});

test('01.02 mezcla: una sola para las dos máquinas, lo no identificado se dice y las partes suman 100', () => {
  const ids = new Set(mes.produccion!.turnos.filter((t) => t.linea_id === H).map((t) => t.id)), xs = ingredientes(x.eventos, ids, x.centro.silos!);
  assert.equal(Math.round(xs.reduce((s, y) => s + y.pct, 0)), 100);
  assert.ok(xs.some((y) => y.nombre === 'Sin identificar, silo ADIC-2'));
  const sin = tablaMezcla(xs, null);
  assert.match(sin.nota!, /No hay una fórmula aprobada/);
  assert.ok(sin.filas.every((r) => r.at(-1)!.t === 'Sin base'));
  assert.match(tablaMezcla(xs, undefined).nota!, /No se pudo leer la fórmula/);
  const formula = { codigo: 'F-EJ', version: 2, desde: HOY, tolerancia: 1, pct: new Map([[x.ids.P.a1, 10]]) };
  assert.match(tablaMezcla(xs, formula).filas.find((r) => r[0]!.t === 'Adición de ejemplo')!.at(-1)!.t, /^\+\d,\d puntos$/);
});
test('01.02 HIS-EXT: el decimal no se redondea a cero y pendiente no es saldo', () => {
  assert.equal(tablaHisExt(5100.3, 5100, true).filas[2]![1]!.t, '0,3 kg');
  assert.equal(tablaHisExt(5100.3, 5100, true).filas[2]![0]!.t, 'Pendiente de declarar');
  assert.equal(tablaHisExt(1000, 1200, true).filas[2]![0]!.t, 'Usado de más sobre lo generado');
  assert.match(tablaHisExt(0, 0, false).vacio, /No se pudieron leer/);
});

test('01.02 filtros: elegir una línea quita filas enteras, no recalcula la otra ni mezcla series', () => {
  for (const [cod, id] of [['harina', H], ['leche', L]] as const) {
    const r = recortar(mes, cod);
    assert.deepEqual(r.produccion!.lineas, mes.produccion!.lineas.filter((l) => l.linea_id === id));
    assert.deepEqual(conciliaciones(r), conciliaciones(mes).filter((c) => c.linea_id === id));
    assert.ok(r.produccion!.turnos.every((t) => t.linea_id === id));
    assert.deepEqual(tarjetasLinea(r)[0], tarjetasLinea(mes).find((t) => t.codigo === cod));
  }
  assert.equal(recortar(mes, null), mes);
  assert.deepEqual([leerLinea('harina'), leerLinea('otra'), leerAcceso('nada'), leerAcceso('costos')], ['harina', null, 'resumen', 'costos']);
});
test('01.02 turno: toma el vigente de cada línea, y su producción sale de sus propios registros', () => {
  const t = recortar(con({ periodo: 'dia' }), null, true), h = deLinea(t, H);
  assert.equal(h.turnos, 1);
  assert.equal(t.produccion!.turnos.find((y) => y.linea_id === H)!.estado, 'abierto');
  assert.equal(Number(h.produccion_kg), 0);
  assert.equal(Number(deLinea(dia, H).produccion_kg), 9000, 'el día conserva lo del turno anterior');
});
test('01.02 avance: día abierto parcial, falta y ritmo necesario salen de la misma meta; sin plan no hay porcentaje', () => {
  const t = tablaAvance(dia), h = fila(t, 'Harina integral');
  assert.deepEqual(h.slice(1, 6), ['20.000 kg', '9.000 kg', '45 %', '11.000 kg', '1.000 kg por hora']);
  assert.match(t.nota!, /el avance es parcial/);
  const sinPlan = tablaAvance({ ...dia, planta: { ...dia.planta!, plan: new Map() } as DatosPanel['planta'] });
  assert.doesNotMatch(textos(sinPlan.filas.map((r) => r[3])), /\d+ %/);
  assert.equal(supuestosHoy({ ...dia, planta: { ...dia.planta!, plan: new Map() } as DatosPanel['planta'] })!.s.meta, null);
});
test('01.02 capacidad: la nominal es la suma de las máquinas, y sin máquinas cargadas la de la línea', () => {
  const l = deLinea(mes, H);
  assert.equal(nominalDe(mes, l), 1500);
  assert.equal(nominalDe({ ...mes, centro: { ...x.centro, equipos: [] } }, { ...l, capacidad_kg_h: 1200 }), 1200);
  assert.equal(nominalDe({ ...mes, centro: { ...x.centro, equipos: [] } }, { ...l, capacidad_kg_h: null }), null);
  assert.deepEqual([supuestosHoy(mes)!.s.ritmo, supuestosHoy(mes)!.nominal], [1200, 1500], 'parte del ritmo con que el ERP estima y deja la nominal como tope');
  assert.equal(fila(tablaAvance(dia), 'Harina integral')[6], '1.200 kg por hora');
  assert.match(textos(seccionesCentro('resumen', mes)), /1\.200 kg por hora, capacidad nominal de 1\.500 kg con un factor configurable del 80 %/);
  assert.equal(capacidadCentro(mes)!.libre, 6000, 'el exceso de un silo no resta espacio al otro');
  assert.equal(supuestosHoy(mes)!.s.espacio, 4200, 'la proyección descuenta lo que el turno abierto ya hizo');
});

test('01.02 personal: cada hecho lleva su denominador, sin puntajes, y los pesos propuestos suman 100', () => {
  const base = { id: 'a', fecha: HOY, estado: 'aprobado', linea: 'Harina integral', jefe: 'Jefe de ejemplo 1', registro_tardio: false, cierre_tardio: false, devuelto: false, reabierto: false, motivo: null };
  const t = tablaPersonal([base, { ...base, id: 'b', registro_tardio: true, motivo: 'Se cortó internet' }, { ...base, id: 'c', registro_tardio: true, devuelto: true, motivo: 'Me olvidé de anotar' }, { ...base, id: 'd', estado: 'abierto' }], new Map());
  assert.deepEqual(t.filas[0]!.map((c) => c.t).slice(2), ['Sin grupo anotado', '3', '2 de 3, 66,7 %', '1 de 3, 33,3 %', '1 de 2 casos']);
  assert.equal(pesosSuman(), 100);
  assert.doesNotMatch(textos(seccionesCentro('personal', mes)), /puntaje|nota final|calificación:/i);
});
test('01.02 costos: sin cierre aprobado queda pendiente, nunca cero', () => {
  const t = textos(seccionesCentro('costos', mes));
  assert.match(t, /Ningún costo aprobado/);
  assert.doesNotMatch(t, /USD 0\b|\b0 USD/);
  assert.match(textos(seccionesCentro('costos', { ...mes, centro: { ...x.centro, costos: null } })), /No se pudo leer o su cargo no ve costos/);
});
test('01.02 fuentes: un dato viejo se marca vencido y conserva su fecha; una lectura caída no es «sin registros»', () => {
  const t = tablaFuentes(mes);
  assert.equal(fila(t, 'Registros de turno, soya para leche').at(-1), 'Vencido');
  assert.equal(fila(t, 'Registros de turno, harina integral').at(-1), 'Vigente');
  const caida = seccionesCentro('leche', { ...mes, produccion: { ...mes.produccion!, eventos: null } });
  assert.match(textos(caida), /No se pudo|no se pudieron/i);
  assert.match(textos(seccionesCentro('resumen', { ...mes, produccion: { error: 'x' } as unknown as DatosPanel['produccion'] })), /No se pudo/);
  assert.ok(respaldo(mes).some((r) => /causas explicadas/.test(r.v)));
});
test('01.02 casos: todos dicen dato, consecuencia, responsable y plazo, y llevan a su evidencia', () => {
  const cs = casosPanel(mes, (a) => `/inicio?vista=produccion&acceso=${a}`);
  assert.ok(cs.length >= 3);
  for (const c of cs) for (const v of [c.titulo, c.dato, c.consecuencia, c.responsable, c.plazo, c.enlace]) assert.ok(v, c.id);
});

test('01.02 conteo a ciegas: ningún acceso, informe ni proyección deja ver ni deducir un saldo', () => {
  const silos = { ...x.f.silos, conteo_abierto: 'x', silos: null }, oculto = saldosOcultos({ silos, cuenta: false } as never)!;
  assert.equal(oculto.falta, 'conteo');
  const d = con({ periodo: 'mes' }, { saldoSilos: { silos, cuenta: false } as unknown as DatosPanel['saldoSilos'] });
  d.produccion = { ...d.produccion!, oculto };
  // Saldos y espacio de silos, consumos, HIS-EXT, causas de la conciliación y lotes.
  const prohibido = ['13.000 kg', '4.000 kg', '6.000 kg usa', '36.530', '35.280', '41.480', '51.060', '18.000 kg', '5.100,6', '6.200', '5.880', '2.450', 'EJ-001', 'EJ-002', '860'];
  for (const a of ACCESOS) { const t = textos(seccionesCentro(a.id, d)); for (const s of prohibido) assert.ok(!new RegExp(`(?<![\\d.])${s.replace(/\./g, '\\.')}`).test(t) || (s === '4.000 kg' && a.id === 'leche'), `${a.id} muestra ${s}`); }
  const libro = JSON.stringify(hojas(capitulos(['produccion'], d, []), []));
  for (const s of ['13.000', '13000', '36.530', '36530', '51.060', 'EJ-001', '5100.6']) assert.ok(!libro.includes(s), `el informe muestra ${s}`);
  assert.equal(supuestosHoy(d)?.s.espacio ?? null, null, 'la proyección no revela el espacio');
  assert.doesNotMatch(textos(casosPanel(d, (a) => a)), /SILO-1|13\.000|6\.200/);
});
test('01.02 vista de planta: el servidor no lee saldos, costos, personal ni conciliación', () => {
  assert.ok(!PARTES_MONITOR.some((p) => ['centro', 'cobertura', 'balance', 'inventario', 'desempeno'].includes(p)));
  const pag = leer('app/(panel)/inicio/page.tsx');
  assert.ok(pag.indexOf('if (monitor)') < pag.indexOf("if (vista === 'produccion') return <Centro"), 'la vista de planta se decide antes que el Centro');
  for (const a of ACCESOS) assert.ok(PARTES_ACCESO[a.id].length > 0);
  assert.match(pag, /vista !== 'produccion' \|\| \(x\.clase !== 'comercial' && x\.clase !== 'economica'\)/, 'la vista de planta no nombra asuntos de dinero ni de clientes');
  assert.ok(!PARTES_ACCESO.costos.includes('inventario'));
});
test('01.02 solo lectura: ninguna pieza nueva escribe, envía ni aprueba; lo simulado lo dice', () => {
  for (const r of ['lib/panel/centro.ts', 'lib/panel/conciliacion.ts', 'lib/panel/proyeccion.ts', 'lib/panel/paradas.ts', 'lib/panel/mezcla.ts', 'app/(panel)/inicio/Produccion.tsx', 'app/(panel)/inicio/Simulacion.tsx', 'app/(panel)/inicio/FiltroPeriodo.tsx']) assert.doesNotMatch(leer(r), /\.(insert|update|upsert|delete)\(|alarmas_refrescar|fetch\(|'use server'|functions\.invoke|sendBeacon/, r);
  assert.match(leer('app/(panel)/inicio/FiltroPeriodo.tsx'), /method="get"|<form(?![^>]*method="post")/i);
  const s = leer('app/(panel)/inicio/Simulacion.tsx');
  assert.match(s, /Es una demostración: no asigna, no avisa a nadie y se borra al recargar/);
  assert.match(s, /no autoriza a producir/);
  assert.equal([...s.matchAll(/localStorage\.setItem\(/g)].length, 1, 'solo se guarda cada cuánto actualizar');
  const codigo = leer('lib/panel/panelServidor.ts');
  assert.match(codigo, /veCostoPlanta/);
});
test('01.02 informe: el Excel y el PDF llevan los nueve accesos con las mismas cifras de la pantalla', () => {
  const todo = seccionesTodas(mes);
  for (const a of ACCESOS) for (const s of seccionesCentro(a.id, mes)) for (const i of s.indicadores ?? []) assert.ok(todo.some((y) => y.indicadores?.some((z) => z.nombre === i.nombre && z.valor === i.valor)), `${a.id}: ${i.nombre}`);
});

test('auditoría 26/12: los cinco orígenes van separados y solo cuenta como producción lo que tiene respaldo', () => {
  const pr = mes.produccion!, o = origenes(deLinea(mes, H), { turnos: pr.turnos, eventos: pr.eventos!, lotes: x.centro.lotes, iniciales: x.centro.iniciales! });
  assert.deepEqual([o.iniciales, o.conTurno, o.sinRespaldo, o.directo.map((d) => d.kg)], [7000, 49000, 5000, [1200]]);
  assert.ok(o.directo[0]!.comprobado, 'aprobado, sin llenado y con entradas propias que lo cubren');
  assert.equal(produccionRespaldada(o), 50200);
  const t = tablaOrigenes([o]), de = (n: string) => t.filas.find((r) => r[1]!.t === n)!;
  assert.deepEqual([de('Existencias iniciales')[3]!.t, de('Producción histórica sin respaldo de turno')[3]!.t], ['No', 'No comprobada']);
  // Nada se resta ni se junta en silencio: las filas llevan los kilos de sus registros.
  assert.equal(origenes(deLinea(mes, H), { turnos: pr.turnos, eventos: pr.eventos!, lotes: null, iniciales: null }).sinRespaldo, null, 'sin lectura no es cero');
});
test('auditoría 26/12: un envasado directo no se da por producción si no está probado o si ya entró a un silo', () => {
  const pr = mes.produccion!, t = x.turnos.find((y) => y.id === x.eventos.find((e) => e.tipo === 'envasado' && e.kg === 1200)!.turno_id)!, suyos = pr.eventos!.filter((e) => e.turno_id === t.id), con = (es: typeof suyos, y = t) => envasadosDirectos([y], es)[0];
  assert.match(con(suyos, { ...t, estado: 'cerrado' })!.falta.join(), /no está aprobado/);
  assert.match(con(suyos.filter((e) => e.tipo !== 'consumo'))!.falta.join(), /no anotó entradas/);
  assert.match(con(suyos.map((e) => (e.tipo === 'consumo' ? { ...e, kg: 1200 } : e)))!.falta.join(), /igual a la salida/);
  assert.equal(con(suyos.map((e) => (e.tipo === 'envasado' ? { ...e, silo_id: x.ids.S.t1 } : e))), undefined, 'los sacos salieron de un silo: es un traslado');
  assert.match(con([...suyos, { ...suyos[0]!, tipo: 'llenado', kg: 1200 }])!.falta.join(), /también llenó un silo/, 'pudo contarse dos veces');
});
test('auditoría 26/12: cada adición se nombra por el lote que se descontó ese día, no por lo que el silo tenga hoy', () => {
  const ids = new Set(mes.produccion!.turnos.filter((t) => t.linea_id === H).map((t) => t.id)), con = ingredientes(x.eventos, ids, x.centro.silos!, x.centro.salidas), sin = ingredientes(x.eventos, ids, x.centro.silos!);
  const b = con.find((y) => y.nombre === 'Segunda adición de ejemplo')!;
  assert.deepEqual([b.lotes, b.silos, b.sinLote, b.porSilo], [['EJ-A2-1', 'EJ-A2-2'], ['ADIC-2'], 0, 0]);
  assert.ok(!con.some((y) => /Sin identificar/.test(y.nombre)));
  assert.equal(Math.round(con.reduce((s, y) => s + y.kg, 0)), Math.round(sin.reduce((s, y) => s + y.kg, 0)), 'nombrar no mueve kilos');
  assert.ok(con.find((y) => y.nombre === 'Adición de ejemplo')!.porSilo > 0, 'sin lote, el nombre sale del silo y se avisa');
  assert.match(tablaMezcla(con, null).nota!, /falta comprobarlo/);
  // Otro producto en el mismo silo: manda el lote. Y si los lotes no suman lo anotado, no se usan.
  const e = x.eventos.find((y) => y.silo_id === x.ids.S.a1)!, otro = (kg: number) => ingredientes([e], new Set([e.turno_id]), x.centro.silos!, new Map([[e.id!, [{ producto_id: 'z', producto: 'Otra', lote: 'EJ-Z', kg }]]]))[0]!;
  assert.deepEqual([otro(Number(e.kg)).nombre, otro(Number(e.kg) - 100).nombre], ['Otra', 'Adición de ejemplo']);
});
test('auditoría 26/12: las paradas del turno activo no se mezclan con las del día', () => {
  const h = lineaHoy(deLinea(mes, H), mes.planta!);
  assert.deepEqual([h.paradasTurno.min, h.paradasTurno.t, h.paradasDia.min], [30, '30 min, y una sigue', 65]);
  assert.match(h.paradas.t, /Turno activo: 30 min.*Día: 65 min/);
  const l = lineaHoy(deLinea(mes, L), mes.planta!);
  assert.deepEqual([l.paradasTurno.t, l.paradasDia.t], ['Ninguna', 'Ninguna']);
  assert.equal(lineaHoy(deLinea(mes, H), { ...mes.planta!, paradas: null }).paradasTurno.min, null, 'sin lectura no se dice que no hubo');
  assert.deepEqual(tablaParadasHoy(mes).filas.filter((r) => r[0]!.t === 'Harina integral').map((r) => r[2]!.t), ['35 min', '30 min', '65 min']);
});
test('auditoría 26/12: cierres vencidos, en plazo y por aprobar son tres cosas, y uno en plazo no es un asunto', () => {
  const xs = cierresDe(mes), dia = (f: string) => xs.find((y) => y.que === 'dia' && y.fecha === f)?.situacion, menos = (n: number) => new Date(Date.parse(HOY) - n * 86_400_000).toISOString().slice(0, 10);
  assert.deepEqual([dia(HOY), dia(menos(1)), dia(menos(2)), dia(menos(4))], ['en-plazo', 'por-aprobar', undefined, 'vencido']);
  assert.equal(limiteCierreDia('2027-03-16'), '2027-03-17T16:00:00.000Z', 'las 12:00 del día siguiente en Bolivia');
  assert.equal(xs.filter((y) => y.que === 'turno' && y.situacion === 'por-aprobar').length, contarCierres(xs).porAprobar - 1);
  assert.ok(casosPanel(mes, () => '#').some((c) => c.id === 'cierres-vencidos' && c.vencido));
  const pr = mes.produccion!, solo = cierresPendientes(pr.lineas, pr.turnos, [], null, AHORA);
  assert.ok(!solo.some((y) => y.que === 'dia'), 'sin leer los cierres del día no se afirma que falten');
  assert.match(tablaCierres(solo, AHORA, false).nota!, /No se pudieron leer/);
  // El plazo de 24 horas para aprobar no está activo: se cuenta la espera y no se marca como vencido.
  assert.match(tablaCierres(xs, AHORA, true).nota!, /todavía no están activas/);
});
test('auditoría 26/12: el turno abierto se estima, descuenta lo ya anotado y baja el espacio proyectado sin tocar los libros', () => {
  const c = cursoDe(mes)!, cap = capacidadCentro(mes)!;
  assert.deepEqual([c.horas, c.kg, cap.libre, cap.proyectado], [1.5, 1800, 6000, 4200]);
  const abierto = mes.planta!.turnos!.find((t) => t.linea_id === H && t.estado === 'abierto')!, con = (kg: number) => enCurso({ ...mes.planta!, anotado: new Map([[abierto.id, kg]]) }, H, 1200)!.kg;
  assert.deepEqual([con(1000), con(5000)], [800, 0], 'lo anotado ya está en los libros: no se cuenta dos veces');
  assert.equal(enCurso({ ...mes.planta!, anotado: null }, H, 1200), null, 'sin saber qué anotó no se estima');
  assert.equal(enCurso({ ...mes.planta!, ahora: `${HOY}T12:00:00Z` }, H, 1200), null, 'antes de empezar no hay nada');
  assert.equal(enCurso({ ...mes.planta!, ahora: '2027-03-18T12:00:00Z' }, H, 1200)!.horas, 7.5, 'pasada la hora de salida no se sigue sumando');
  const s = supuestosHoy(mes)!.s;
  assert.deepEqual([s.hecho, s.sinAnotar], [10800, 1800]);
  const lleno = capacidadHarina(mes.saldoSilos!, { ritmo: 1200, nominal: 1500 }, { ...c, kg: 9000 })!;
  assert.equal(lleno.proyectado, 0); assert.match(tablaCapacidad(lleno).nota!, /3\.000 kg no tendrían lugar/);
});
test('auditoría 26/12: nominal, estimada y comprobada se distinguen, y el factor es configurable', () => {
  const t = tablaRitmos(1700, 2000);
  assert.deepEqual(t.filas.map((r) => r[1]!.t), ['2.000 kg por hora', '1.700 kg por hora', 'Pendiente de medición']);
  assert.match(t.filas[1]![2]!.t, /factor configurable del 85 %. No es un rendimiento medido/);
});

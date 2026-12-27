import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { estadoCalidad, materiales, reposicion, ritmoConsumo, saldos, tablaMateriales, tablaSaldos, tablaTerminados, tablaUbicaciones, totalKg, ubicaciones } from '../src/lib/panel/almacen.ts';
import { alCorte, anotar, abrirConteo, aprobar, brutos, conciliar, dentro, diferencia, discrepan, marcar, neto, practicaNueva, CAUSAS, PREVIOS } from '../src/lib/panel/conteoFisico.ts';
import { ACCESOS_INV, PARTES_INV, asuntosInv, capacidadInv, cierresInv, colaCalidad, cursoInv, dimensiones, horizontes, indicadoresInv, leerAccesoInv, marchaInv, prueba, respuestaCalidad, resumenInv, seccionesInv, seccionesInvTodas, valorizar } from '../src/lib/panel/inventarios.ts';
import { llenado, textoLlenado } from '../src/lib/panel/capacidad.ts';
import { disponibles, escalera } from '../src/lib/panel/inventario.ts';
import type { Seccion } from '../src/lib/panel/modelo.ts';
import { almacenFicticio } from './apoyo/almacenFicticio.ts';

const HOY = '2027-03-10', x = almacenFicticio(HOY), d = x.panel(), inv = x.inventario, a = x.almacen, ir = (v: string) => v;
const tabla = (ss: Seccion[], id: string) => { const t = ss.flatMap((s) => s.tablas ?? []).find((q) => q.id === id); assert.ok(t, `falta la tabla ${id}`); return t; };

test('01.03: el ejemplo del diseño da 5.000 kg libres y ningún kilo está dos veces', () => {
  const e = escalera(inv.existencias!, inv.compromisos!, inv.bases, inv.nombres), sinLiberar = e.retenido + e.analisis + e.produccion + e.otros;
  assert.deepEqual([e.total, sinLiberar, e.granelLiberado, e.carga, e.reservado, e.asignado, e.libre], [90000, 32000, 32000, 1000, 4000, 16000, 5000]);
  assert.equal(e.total - sinLiberar - e.granelLiberado - e.carga - e.reservado - e.asignado, e.libre);
  assert.equal(indicadoresInv(d).map((i) => i.id).join(), 'existencia,cobertura-fisica,terminado,restringido');
  assert.deepEqual(indicadoresInv(d).map((i) => i.valor), [137200, (12000 / 137200) * 100, 89000, 43000], 'la existencia y lo restringido suman todas las categorías; la cobertura, solo lo medido y sin movimientos después');
});
test('01.03: una carga ya descontada, una reserva anulada y un pedido sin producto no cambian lo libre de otros', () => {
  const libre = (ex: object[], co: object[]) => disponibles(ex as never, co as never, inv.bases, inv.nombres)[0]!.libre;
  const cargado = inv.existencias!.map((e) => (e.codigo === 'EJ-S1' ? { ...e, fisico_kg: 19000, en_carga_kg: 0 } : e));
  assert.equal(libre(cargado, inv.compromisos!), 5000, 'lo que el camión ya descontó no se resta otra vez');
  const anulada = inv.existencias!.map((e) => (e.codigo === 'EJ-S1' ? { ...e, reservado_kg: 0, disponible_kg: 19000 } : e));
  assert.equal(libre(anulada, inv.compromisos!), 9000, 'al anular la reserva sus 4.000 kg vuelven');
  assert.equal(libre(inv.existencias!, inv.compromisos!.slice(0, 2)), 5000, 'un pedido sin producto no resta lo que no existe');
  const f = horizontes(inv.compromisos!, HOY, inv);
  assert.deepEqual(f.map((h) => [h.hasta, h.pide, h.liberar, h.producir]), [[7, 14000, 0, 0], [15, 28000, 8000, 0], [30, 48000, 8000, 5000]], 'cada horizonte incluye al anterior');
  for (const h of f) assert.equal(h.sacos + h.envasar + h.liberar + h.producir, h.pide, 'lo que falta y lo que hay explican lo que piden');
});
test('01.03: un pedido vencido entra en todos los horizontes', () => {
  const f = horizontes([{ ...inv.compromisos![0]!, fecha: '2027-03-01' }], HOY, inv);
  assert.deepEqual(f.map((h) => h.pide), [14000, 14000, 14000]);
});
test('01.03: los silos no compensan un exceso con el espacio de otro, y el llenado neto puede no existir', () => {
  const us = ubicaciones(a, inv), s1 = us.find((u) => u.codigo === 'SILO-1')!, s2 = us.find((u) => u.codigo === 'SILO-2')!, c = capacidadInv({ ...d, planta: null })!;
  assert.deepEqual([s1.exceso, s1.libre, s2.exceso, s2.libre], [2000, 0, 0, 10000]);
  assert.deepEqual([c.libre, c.exceso], [18000, 2000]);
  assert.match(textoLlenado(llenado(8000, 2000, 0)), /^4 h( 0 min)?$/);
  assert.match(textoLlenado(llenado(8000, 2000, 2000)), /^Sin llenado neto$/);
});
test('01.03: el turno abierto baja el espacio proyectado sin tocar los libros ni contarse dos veces', () => {
  const curso = cursoInv(d)!, c = capacidadInv(d)!, s = saldos(a, inv, curso)[0]!;
  assert.equal(curso.kg, 5.5 * 750 * 0.8); assert.equal(c.registrada, 44000); assert.equal(c.proyectado, Math.max(0, c.libre - curso.kg));
  assert.deepEqual([s.contable, s.estimado], [44000, 44000 + curso.kg]);
  const anotado = { ...d, planta: { ...d.planta!, anotado: new Map([...d.planta!.anotado!, [d.planta!.turnos!.find((t) => t.estado === 'abierto' && t.linea_id === x.c.ids.H)!.id, 1000]]) } };
  assert.equal(cursoInv(anotado)!.kg, curso.kg - 1000, 'lo que el turno ya anotó está en los libros');
  const sin = marchaInv({ ...d, planta: { ...d.planta!, tramos: new Map() } }); assert.equal(sin.curso, null, 'un turno abierto no prueba que la línea haya corrido'); assert.match(sin.sinBase!.motivo, /arrancaron/);
});
test('01.03: seis saldos separados; lo que nadie contó no se presenta como físico', () => {
  const xs = saldos(a, inv, null), t = tablaSaldos(xs, null), sacos = xs.find((s) => s.grupo === 'Harina de ejemplo en sacos')!, mp = xs.find((s) => s.grupo === 'Materia prima')!;
  assert.deepEqual(['Contable', 'Físico contado', 'Estimado', 'Reservado', 'Pendiente de Calidad', 'Disponible'].filter((c) => !t.columnas.some((y) => y.t === c)), []);
  assert.deepEqual([sacos.contable, sacos.fisico, sacos.reservado, sacos.calidad, sacos.detenido, sacos.disponible], [45000, null, 4000, 14000, 6000, 5000]);
  assert.deepEqual([mp.contable, mp.calidad, mp.disponible], [39000, 9000, 30000]);
  assert.equal(xs[0]!.disponible, null, 'el granel no se despacha: no se ofrece como disponible');
  assert.deepEqual([xs[0]!.fisico!.kg, xs[0]!.fisico!.completo], [11880, false], 'solo vale el silo que se contó y no se movió después');
});
test('01.03: el mapa suma lo mismo que los lotes; lo sin nave y lo virtual se dicen', () => {
  const us = ubicaciones(a, inv);
  assert.equal(totalKg(us), a.lotes!.reduce((s, l) => s + l.kg, 0));
  assert.deepEqual(us.filter((u) => u.sector === 'naves').map((u) => u.codigo), ['Nave 1', 'Nave 2', 'Sin ubicación']);
  assert.equal(us.find((u) => u.codigo === 'HIS-1')!.virtual, true); assert.equal(us.find((u) => u.codigo === 'HIS-1')!.sector, 'otros');
  assert.equal(us.find((u) => u.codigo === 'SOYA-2')!.kg, 0); assert.equal(us.find((u) => u.codigo === 'GALPON-1')!.sector, 'ingredientes');
  assert.match(JSON.stringify(tablaUbicaciones(us).filas), /Nunca se contó/);
});
test('01.03: la autonomía usa solo lo liberado y divide por los días que tienen registro', () => {
  const ms = materiales(a, inv, HOY), soya = ms.find((m) => m.producto === 'Soya de ejemplo')!, seg = ms.find((m) => m.producto === 'Segunda adición de ejemplo')!;
  assert.deepEqual(ritmoConsumo(a.consumos!, x.P.soya, HOY, 30), { diario: 9400, dias: 5 }, 'la anulación resta y no se divide por 30');
  assert.equal(Math.floor(soya.alcanza!), 3); assert.equal(soya.espera, 9000);
  assert.equal(seg.alcanza, null, 'sin consumo no hay autonomía'); assert.equal(seg.detenido, 2000);
  assert.equal(ms.find((m) => m.producto === 'Extraído de ejemplo')!.liberado, 1500, 'el extraído que se vuelve a usar también es material');
  assert.match(JSON.stringify(tablaMateriales(ms, true).filas), /Sin base/);
  assert.equal(ritmoConsumo([], x.P.soya, HOY, 7), null);
  assert.deepEqual(reposicion({ diario: 1000, plazo: 5, seguridad: 2000, disponible: 3000, enCamino: 1000 }), { punto: 7000, pedir: 3000 });
  assert.equal(reposicion({ diario: 1000, plazo: 5, seguridad: 0, disponible: 9000, enCamino: 0 })!.pedir, 0); assert.equal(reposicion({ diario: NaN, plazo: 5, seguridad: 0, disponible: 0, enCamino: 0 }), null);
});
test('01.03: terminados por filtro, con edad y vencimiento, sin suponer fechas', () => {
  const n = (f: never) => tablaTerminados(a, inv, HOY, f).filas.length;
  assert.deepEqual(['todo', 'granel', 'sacos', 'pendiente', 'disponible'].map((f) => n(f as never)), [7, 3, 4, 3, 4]);
  assert.equal(tablaTerminados(a, inv, HOY, 'todo', 'Nave 2').filas.length, 2);
  const t = JSON.stringify(tablaTerminados(a, inv, HOY).filas); assert.match(t, /en 20 días/); assert.match(t, /Sin fecha/); assert.match(t, /Sin ubicación/);
});
test('01.03 Calidad: sin análisis no es en análisis, lo detenido va primero y pasar el tiempo no libera', () => {
  assert.equal(estadoCalidad({ id: 'z', estado: 'en_analisis' }, new Map()), 'sin-analisis'); assert.equal(estadoCalidad({ id: 'z', estado: 'en_analisis' }), 'en-analisis'); assert.equal(estadoCalidad({ id: 'z', estado: 'liberado' }, new Map()), 'liberado');
  const q = colaCalidad(d); assert.equal(q.length, 5); assert.deepEqual(q.slice(0, 2).map((y) => y.l.estado), ['retenido', 'retenido']); assert.equal(q[0]!.l.codigo, 'EJ-S4', 'primero lo que además esperan los pedidos');
  assert.ok(q.every((y) => y.l.estado !== 'liberado')); assert.equal(q.find((y) => y.l.codigo === 'EJ-S3')!.fuera, 1);
  assert.deepEqual(respuestaCalidad(a.calidad!.cambios), { horas: 20, lotes: 3 }); assert.equal(respuestaCalidad([]), null);
  const ss = seccionesInv('calidad', d), b = JSON.stringify(tabla(ss, 'bloqueos').filas);
  assert.match(b, /Solo avisa/); assert.match(b, /Entra liberada/); assert.deepEqual(tabla(ss, 'tardias').filas.map((f) => f[5]!.v), [0, 1200], 'lo anulado se ve, pero no cuenta');
  assert.match(JSON.stringify(tabla(seccionesInv('calidad', { ...d, almacen: { ...a, calidad: { ...a.calidad!, bloquea: null } } }), 'bloqueos').filas), /No se pudo leer/, 'si no se pudo leer no se dice que está apagado');
});
test('01.03 conteo: la medición va a la hora de corte con los movimientos, en los dos sentidos', () => {
  const corte = '2027-03-08T19:00:00Z', movs = [{ id: 'e', en: '2027-03-08T20:00:00Z', kg: 500 }, { id: 's', en: '2027-03-08T20:30:00Z', kg: -200 }, { id: 'e', en: '2027-03-08T20:00:00Z', kg: 500 }, { id: 'fuera', en: '2027-03-08T23:00:00Z', kg: 9000 }];
  assert.deepEqual(alCorte({ en: '2027-03-08T21:00:00Z', kg: 10300 }, corte, movs), { kg: 10000, usados: 2, tardios: [] }, 'medido después: resta lo que entró y suma lo que salió; el repetido cuenta una vez');
  assert.equal(alCorte({ en: '2027-03-08T18:00:00Z', kg: 9000 }, corte, [{ id: 'a', en: '2027-03-08T18:30:00Z', kg: 1000 }]).kg, 10000, 'medido antes: suma lo que entró');
  assert.equal(alCorte({ en: corte, kg: 10 }, corte, movs).kg, 10);
  const tarde = alCorte({ en: corte, kg: 10 }, corte, [{ id: 'r', en: '2027-03-08T18:00:00Z', registrado: '2027-03-09T12:00:00Z', kg: 700 }]);
  assert.deepEqual([tarde.kg, tarde.tardios.length], [10, 1], 'una recepción cargada tarde se señala: ya estaba en lo contado');
});
test('01.03 conteo: falta de lectura no es cero, y sobrantes y faltantes no se tapan', () => {
  assert.deepEqual(diferencia(null, 100), { clase: 'pendiente', kg: null, pct: null }); assert.deepEqual(diferencia(0, 0), { clase: 'coincide', kg: 0, pct: null });
  assert.deepEqual(diferencia(50, 0), { clase: 'especial', kg: 50, pct: null }); assert.equal(diferencia(50, -10).clase, 'especial'); assert.deepEqual(diferencia(0, 100), { clase: 'faltante', kg: -100, pct: -100 });
  assert.deepEqual(brutos([diferencia(1100, 1000), diferencia(900, 1000), diferencia(null, 5)]), { sobrante: 100, faltante: 100, pendientes: 1 });
  assert.equal(neto(1210.5, 2.5), 1208); assert.equal(neto(10, null), null); assert.equal(neto(2, 5), null); assert.equal(neto(25.3, 0.1), 25.2);
  const t = { pct: 2, version: 'prueba' }; assert.equal(dentro(diferencia(1020, 1000), t), 'dentro'); assert.equal(dentro(diferencia(1021, 1000), t), 'fuera'); assert.equal(dentro(diferencia(1000, 1000), null), 'revisar'); assert.equal(dentro(diferencia(null, 1000), t), 'revisar');
});
test('01.03 práctica: preparación completa, dos equipos, sin promediar y con otra persona que aprueba', () => {
  assert.equal(abrirConteo(practicaNueva()).paso, 0); assert.ok(abrirConteo(practicaNueva()).aviso);
  const listo = abrirConteo(PREVIOS.reduce((p, _, i) => marcar(p, i, true), practicaNueva())); assert.equal(listo.paso, 1);
  assert.ok(anotar(listo, { equipo: 'Equipo A', sacos: NaN }).aviso, 'vacío no es cero'); assert.ok(anotar(listo, { equipo: 'Equipo A', sacos: 1.5 }).aviso); assert.equal(anotar(listo, { equipo: 'Equipo A', sacos: 0 }).lecturas.length, 1);
  const uno = anotar(listo, { equipo: 'Equipo A', sacos: 390 }); assert.ok(anotar(uno, { equipo: ' equipo a ', sacos: 390 }).aviso, 'el mismo equipo no cuenta dos veces');
  const mal = anotar(uno, { equipo: 'Equipo B', sacos: 391 }); assert.equal(discrepan(mal), true); assert.equal(conciliar(mal, { causa: CAUSAS[2], preparo: 'Almacenes', respaldo: true }, 400).paso, 2);
  const dos = anotar(uno, { equipo: 'Equipo B', sacos: 390 }), c = (causa: string, respaldo: boolean) => conciliar(dos, { causa, preparo: 'Almacenes', respaldo }, 400);
  assert.equal(c(CAUSAS[2], false).paso, 2, 'sin documento no pasa'); assert.equal(c(CAUSAS[0], true).paso, 2, 'primero se corrige el documento de origen'); assert.equal(c(CAUSAS[3], true).paso, 2);
  const ok = c(CAUSAS[2], true); assert.equal(ok.paso, 3);
  for (const q of ['Equipo A', 'equipo b', 'Almacenes', '']) assert.equal(aprobar(ok, q).paso, 3, `${q || 'nadie'} no puede aprobar`);
  const fin = aprobar(ok, 'Gerencia'); assert.equal(fin.paso, 4); assert.match(aprobar(fin, 'Administración').aviso!, /dos veces/); assert.equal(aprobar(fin, 'Administración').aprobo, 'Gerencia');
});
test('01.03 conteo: la preparación sale de los registros; un camión cargado se separa y uno en ruta no', () => {
  const p = resumenInv(d)!.checklist, de = (que: RegExp) => p.find((q) => que.test(q.que))!;
  assert.match(de(/Camiones/).hoy, /1 viaje/); assert.equal(de(/Ajustes/).hoy, '1 pendiente'); assert.equal(de(/Turnos abiertos/).estado, 'pendiente'); assert.equal(de(/Teléfonos/).estado, 'sin-comprobar');
  const falla = resumenInv({ ...d, almacen: { ...a, conteo: null }, inventario: { ...inv, confiabilidad: null } })!.checklist; assert.ok(falla.filter((q) => /Camiones|Ajustes|Turnos|Cierres|Documentos|repetidos/.test(q.que)).every((q) => q.estado === 'sin-comprobar'), 'si no se pudo leer no se da por listo');
  assert.ok(cierresInv(d)!.some((c) => c.situacion === 'vencido') && cierresInv(d)!.some((c) => c.situacion === 'por-aprobar')); assert.equal(cierresInv({ ...d, planta: null }), null, 'sin lectura no es «ninguno»');
});
test('01.03 trazabilidad: dice cómo se sabe cada vínculo y dónde se corta', () => {
  const ss = seccionesInv('trazabilidad', { ...d, busqueda: { texto: 'EJ-S1', opciones: [], cadena: x.cadena, error: false, personas: [] } }), t = JSON.stringify(ss);
  assert.match(ss[0]!.nota!, /Ningún turno lo respalda/); assert.match(t, /Estimado: entraron y salieron en el mismo turno/); assert.match(t, /Documento de recepción/); assert.match(t, /Ya estaba cuando empezó el ERP/); assert.match(t, /Código escrito a mano/);
  assert.equal(prueba('inventario_inicial', 1), 'Origen desconocido: es anterior al ERP'); assert.equal(tabla(ss, 'ventas-cadena').vacio, 'No se pudieron leer.');
});
test('01.03 valoración: sin costo queda sin valorizar y las monedas no se suman', () => {
  const v = valorizar(a), mp = v.find((y) => y.familia === 'Materia prima')!, pt = v.find((y) => y.familia === 'Producto terminado')!;
  assert.deepEqual([mp.conCosto, mp.valor.get('BOB')], [30000, 60000]); assert.deepEqual([pt.conCosto, pt.valor.size], [0, 0]);
  const con = valorizar({ ...a, valor: { ...a.valor!, productos: [{ producto_id: x.P.harina, usd_t: 400, mes: '2027-02-01' }] } }); assert.equal(con.find((y) => y.familia === 'Producto terminado')!.valor.get('USD'), 35600);
  const ss = seccionesInv('valoracion', d); assert.match(JSON.stringify(tabla(ss, 'valor-pendiente').filas), /Rotación.*Sin base/); assert.equal(ss[0]!.indicadores![0]!.falta, undefined);
  assert.equal(seccionesInv('valoracion', { ...d, almacen: { ...a, valor: null } })[0]!.indicadores![0]!.falta, 'acceso', 'sin permiso de costos no hay cifra');
  assert.equal(tabla(ss, 'antiguedad').filas.length, 4);
});
test('01.03 confianza: casos sobre casos, sin nota general, y un bloqueo no queda tapado', () => {
  const ds = dimensiones(d); assert.equal(ds.reduce((s, y) => s + y.peso, 0), 100); assert.deepEqual(ds.map((y) => y.peso), [25, 25, 15, 15, 10, 10]);
  assert.deepEqual([ds[0]!.conformes, ds[0]!.exigibles], [1, 10]); assert.deepEqual([ds[1]!.conformes, ds[1]!.exigibles], [1, 2]); assert.equal(ds[5]!.conformes, null);
  const ss = seccionesInv('confianza', d); assert.match(ss[0]!.titulo, /bloquea/); assert.match(ss[1]!.titulo, /sin calificación/); assert.doesNotMatch(JSON.stringify(ss), /índice general de|puntaje/i);
  assert.ok(resumenInv(d)!.respaldo.find((y) => y.que === 'Con dictamen aplicable')!.de === null, 'un análisis no acredita un dictamen aplicable');
});
test('01.03 asuntos: por impacto, con responsable, y diciendo si el ERP lo impide', () => {
  const xs = asuntosInv(d, ir), ids = xs.map((y) => y.id);
  assert.equal(ids[0], 'restringido'); assert.deepEqual(xs.map((y) => y.nivel), xs.map((y) => y.nivel).sort(), 'uso y despacho, corte, documentos y ventas, en ese orden'); assert.equal(new Set(ids).size, ids.length); assert.ok(ids.includes('espacio') && ids.includes('cobertura') && ids.includes('cierres') && ids.includes('contar'));
  assert.ok(xs.every((y) => y.responsable && y.control && y.plazo)); assert.match(xs[0]!.control, /Solo avisa/);
});
test('01.03 a ciegas: ningún acceso muestra kilos, lotes, diferencias ni compromisos', () => {
  const c = { ...d, inventario: x.ciego, almacen: null, busqueda: null };
  for (const y of ACCESOS_INV) { const t = JSON.stringify(seccionesInv(y.id, c)); assert.doesNotMatch(t, /\d kg|EJ-|PED-|VIAJE|Cliente de/, `${y.id} deja ver un saldo`); assert.match(t, /conteo/i); }
  // Aunque una lectura llegara por error, la pantalla tampoco la usa.
  const colado = JSON.stringify([...ACCESOS_INV.flatMap((y) => seccionesInv(y.id, { ...c, almacen: a, busqueda: { texto: '', opciones: [], cadena: x.cadena, error: false, personas: [] } })), ...seccionesInvTodas({ ...c, almacen: a })]);
  assert.doesNotMatch(colado, /\d kg|EJ-|PED-|VIAJE|Cliente de/); assert.deepEqual(asuntosInv({ ...c, almacen: a }, ir), []);
  const sinDato = seccionesInv('silos', { ...d, inventario: { ...inv, silos: null } }); assert.equal(sinDato.length, 1); assert.doesNotMatch(JSON.stringify(sinDato), /\d kg/, 'si no se sabe si hay un conteo, tampoco se muestra');
});
test('01.03: el servidor comprueba el conteo antes de leer lotes, y nada de esto escribe', () => {
  const lee = (f: string) => readFileSync(new URL(`../src/${f}`, import.meta.url), 'utf8'), s = lee('lib/panel/panelServidor.ts'), p = lee('app/(panel)/inicio/page.tsx');
  assert.match(s, /saldosOcultos\(\{ silos: await silos\(\), cuenta: puedeContar\(permisos\) \}\) \? null : leerAlmacen/); assert.match(s, /p\.operaPlanta \|\| p\.registraLotes/);
  assert.match(p, /!saldosOcultos\(d\.inventario\) \? await buscarCadena/);
  for (const f of ['lib/panel/inventariosServidor.ts', 'lib/panel/inventarios.ts', 'lib/panel/almacen.ts', 'lib/panel/conteoFisico.ts', 'lib/panel/resumenInv.ts', 'lib/panel/reglasInv.ts', 'app/(panel)/inicio/Inventarios.tsx', 'app/(panel)/inicio/ResumenInv.tsx', 'app/(panel)/inicio/Practica.tsx']) assert.doesNotMatch(lee(f), /\.(insert|update|upsert)\(|\.delete\(\)|'use server'|fetch\(|localStorage|registrar_|_guardar|_abrir|_anotar'|_terminar/, `${f} no debe escribir`);
  assert.deepEqual([...new Set([...lee('lib/panel/inventariosServidor.ts').matchAll(/rpc\('([a-z_]+)'/g)].map((m) => m[1]))].sort(), ['conteo_corte_ver', 'exi_lote', 'exi_politica_ver', 'exi_reservas_lista', 'exi_retenciones_lista', 'trazabilidad_lote'], 'solo funciones de lectura');
});
test('01.03: diez accesos, cada uno lee lo suyo y el informe los lleva sin repetir la búsqueda', () => {
  assert.equal(ACCESOS_INV.length, 10); assert.equal(leerAccesoInv('nada'), 'resumen'); assert.equal(leerAccesoInv('silos'), 'silos');
  assert.ok(!PARTES_INV.compromisos.includes('almacen') && !PARTES_INV.terminados.includes('valor') && PARTES_INV.resumen.includes('valor'), 'desde la revisión 2 el Resumen muestra el valor parcial');
  const ss = seccionesInvTodas(d); assert.ok(!ss.some((s) => /Trazabilidad/.test(s.titulo) && !/Confianza/.test(s.titulo))); assert.equal(new Set(ss.map((s) => s.titulo)).size, ss.length, 'ningún título se repite');
  for (const y of ACCESOS_INV) for (const s of seccionesInv(y.id, d)) for (const t of s.tablas ?? []) for (const f of t.filas) assert.equal(f.length, t.columnas.length, `${y.id}, ${t.id}: una fila no tiene todas sus columnas`);
  assert.doesNotMatch(JSON.stringify(ACCESOS_INV.map((y) => seccionesInv(y.id, d))), /undefined|NaN|\[object/);
});

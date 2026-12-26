import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import type { Alarma } from '../src/lib/alarmas.ts';
import { totales } from '../src/lib/despachos.ts';
import { asuntos, contarPlazos, deAlarma, filtrarTrabajo, ordenarTrabajo, type Pendiente } from '../src/lib/trabajo.ts';
import { mensajeWhatsApp, responder } from '../src/lib/panel/asistente.ts';
import { indicadorCobertura as cobVentas, indicadorDespachos, indicadorVentas, ventasNetas, type DatosComercial } from '../src/lib/panel/comercial.ts';
import { decisiones } from '../src/lib/panel/decisiones.ts';
import { causa, seccionesDesempeno } from '../src/lib/panel/desempeno.ts';
import { indicadorCaja, indicadorCobrar, indicadorMargen, indicadorPagar, liquidez, margen, type DatosFinanzas } from '../src/lib/panel/finanzas.ts';
import { capitulos, capitulosDe, hojas } from '../src/lib/panel/informe.ts';
import { disponibles, indicadorCobertura, indicadorDisponible, saldosOcultos, seccionesInventario, type DatosInventario } from '../src/lib/panel/inventario.ts';
import { textoValor, type Indicador, type Seccion } from '../src/lib/panel/modelo.ts';
import { cambio, leerPeriodo, textoComparacion } from '../src/lib/panel/periodo.ts';
import { indicadorConsumo, indicadorPlan, indicadorProduccion, indicadorRendimiento, mermaKg, seccionesProduccion, tablaTurnos, type DatosProduccion } from '../src/lib/panel/produccion.ts';
import { riesgos } from '../src/lib/panel/riesgos.ts';
import { MAX_DECISIONES, VISTAS, decisionesDe, secciones, tarjetas, type DatosPanel } from '../src/lib/panel/vistas.ts';
import { ficticio, mas } from './apoyo/panelFicticio.ts';

const HOY = '2027-03-17';
const f = ficticio(HOY), p = leerPeriodo({ periodo: 'semana' }, HOY);
const produccion = { lineas: f.lineas, previas: [], turnos: f.turnos, cumplimiento: f.cumplimiento, manoObra: f.manoObra.turnos } as unknown as DatosProduccion;
const inventario = { silos: f.silos, confiabilidad: f.confiabilidad, existencias: f.existencias, compromisos: f.compromisos, materias: [], bases: new Map([[f.ids.P1b, f.ids.P1]]), nombres: new Map([[f.ids.P1, 'Producto A'], [f.ids.P2, 'Producto B']]), cuenta: true, leido: f.ahora } as unknown as DatosInventario;
const comercial = { facturas: f.facturas, facturasPrevias: [], despachos: { filas: [], t: totales([]), programado: 0 }, despachosPrevios: null, compromisos: f.compromisos, porFacturar: 3, ciclos: [], oculto: null, hoy: HOY } as unknown as DatosComercial;
const cartera = (saldo: number, vencido = 0) => [{ tercero_id: 'x', nombre: 'Cliente de ejemplo', moneda: 'BOB', saldo, vencido, porVencer: saldo - vencido, sinFecha: 0, anticipo: 0, documentos: 1, proximo: null, origenes: [] }];
const finanzas = { acceso: true, totales: { BOB: 25000, USD: 0 }, tc: 11, cobertura: 'Cobertura incompleta', cobrar: cartera(9400, 1000), pagar: [], soyaSinPrecio: { lotes: 2, kg: 30000 }, porFacturar: 3, prevision: f.prevision, costosAprobados: 0, leido: 'ahora' } as unknown as DatosFinanzas;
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
test('consumo sin registrar no es cero, y lo que nadie declaró tampoco', () => {
  const c = indicadorConsumo(produccion.lineas[0]!, p);
  assert.deepEqual([c.valor, textoValor(c)], [null, 'Pendiente de registro']);
  const his = seccionesProduccion(produccion, p, HOY).flatMap((s) => s.indicadores ?? []).filter((i) => i.id.startsWith('his'));
  assert.equal(his.length, 2);
  assert.ok(his.every((i) => i.valor === null));
});
test('merma: HIS-EXT y descarte no se cuentan otra vez, y producir más de lo consumido se avisa', () => {
  assert.equal(mermaKg({ merma_kg: 1000, his_ext_kg: 800, descarte_kg: 200 }), null);
  assert.equal(mermaKg({ merma_kg: 1050, his_ext_kg: 800, descarte_kg: 200 }), 50);
  const c = indicadorConsumo({ ...produccion.lineas[0]!, soya_kg: 30000, materia_prima_kg: 32000 }, p);
  assert.deepEqual([c.valor, c.falta], [30000, 'validacion']);
  assert.match(c.nota!, new RegExp(`${kilos(8000)} kg`));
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

test('disponible: suma variantes en su base, descuenta cada compromiso una vez y deja el granel aparte', () => {
  const a = disponibles(inventario.existencias!, inventario.compromisos!, inventario.bases, inventario.nombres).find((x) => x.producto === 'Producto A')!;
  assert.deepEqual([a.liberado, a.comprometido, a.libre, a.granel], [9000, 7000, 2000, 17000]);
  const i = indicadorDisponible(inventario);
  assert.deepEqual([i.valor, i.falta], [2000, 'validacion']);
  assert.equal(disponibles(inventario.existencias!, inventario.compromisos!, inventario.bases, inventario.nombres).find((x) => x.producto === 'Producto B')!.libre, 0, 'lo retenido no se vende');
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
  const d: DatosPanel = { ...panel, inventario: conteo, comercial: { ...comercial, oculto: o } };
  const saldos = ['13000', '13.000', '17000', '17.000', '8000', '8.000'];
  for (const v of VISTAS.map((x) => x.id).filter((x) => x !== 'produccion')) {
    const t = textos(secciones(v, d));
    for (const s of saldos) assert.ok(!t.includes(s), `${v} muestra ${s}`);
  }
  assert.equal(textoValor(indicadorDisponible(conteo)), 'Oculto por el conteo físico');
  assert.equal(indicadorCobertura(conteo).valor, null);
  assert.equal(cobVentas(d.comercial!).valor, null);
  const libro = JSON.stringify(hojas(capitulos(['resumen', 'inventario', 'comercial', 'riesgos'], d, []), []));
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
test('finanzas: nada es definitivo con saldos, facturas o precios pendientes', () => {
  assert.deepEqual([indicadorCaja(finanzas).valor, indicadorCaja(finanzas).falta], [25000, 'validacion']);
  assert.equal(indicadorCobrar(finanzas).falta, 'validacion');
  const pagar = indicadorPagar(finanzas);
  assert.deepEqual([pagar.valor, textoValor(pagar)], [null, 'Pendiente de registro'], 'cero con soya sin precio no es cero');
  assert.equal(indicadorPagar({ ...finanzas, soyaSinPrecio: { lotes: 0, kg: 0 } }).valor, 0, 'cero comprobado sí es cero');
  assert.equal(textoValor(indicadorMargen(finanzas, p)), 'Información insuficiente');
});
test('finanzas: sin permiso no hay ningún monto en tarjetas, vistas ni informe', () => {
  const sin: DatosFinanzas = { ...finanzas, acceso: false, totales: null, cobrar: null, pagar: null, prevision: null, soyaSinPrecio: null };
  const d: DatosPanel = { ...panel, finanzas: sin, comercial: { ...comercial, facturas: undefined, facturasPrevias: undefined, porFacturar: null, ciclos: undefined } };
  const t = tarjetas(d).filter((i) => ['ventas', 'caja', 'cobrar', 'pagar', 'margen'].includes(i.id));
  assert.equal(t.length, 5);
  assert.ok(t.every((i) => i.valor === null && i.falta === 'acceso'));
  const todo = VISTAS.map((v) => textos(secciones(v.id, d))).join('');
  for (const s of ['25.000', '25000', '11.500', '11500', 'Bs ']) assert.ok(!todo.includes(s), `aparece ${s}`);
});
test('margen: con una sola venta sin costo no hay margen', () => {
  assert.deepEqual(margen([{ neto: 100, costo: 60 }, { neto: 50, costo: null }]), { margen: null, pct: null, sinCosto: 1 });
  assert.deepEqual(margen([{ neto: 100, costo: 60 }]), { margen: 40, pct: 40, sinCosto: 0 });
  assert.equal(margen([]).margen, null);
});
test('liquidez: hoy, 7 y 30 días parten del mismo saldo y no se acumulan entre sí', () => {
  const h = liquidez(finanzas.prevision!, 'BOB');
  assert.deepEqual(h.map((x) => [x.dias, x.inicial, x.final]), [[1, 25000, 25000], [7, 25000, 30000], [30, 25000, -10000]]);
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
  assert.equal(d.find((x) => x.id === 'seguimiento_escalado')!.naturaleza, 'operativa');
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
  assert.doesNotMatch(g, /Bs |USD|PED-|LOTE-|Caja|cobrar|pagar|Margen/);
});

const leer = (r: string) => readFileSync(new URL(`../src/${r}`, import.meta.url), 'utf8');
test('el panel solo lee: ninguna escritura, ningún envío y ningún servicio externo en su código', () => {
  for (const r of ['lib/panel/panelServidor.ts', 'lib/panel/informeServidor.ts', 'app/(panel)/inicio/page.tsx', 'app/(panel)/inicio/Piezas.tsx', 'app/(panel)/inicio/excel/route.ts', 'app/(panel)/inicio/pdf/route.ts', 'lib/panel/asistente.ts']) {
    const t = leer(r);
    assert.doesNotMatch(t, /\.(insert|update|upsert|delete)\(|alarmas_refrescar|fetch\(|'use server'|functions\.invoke/, r);
  }
  assert.match(leer('lib/panel/panelServidor.ts'), /refrescar: false/);
  assert.match(leer('app/(panel)/pendientes/Trabajo.tsx'), /refrescar: false/);
});
test('apagado por defecto: sin la variable no hay entrada en el menú y la pantalla lleva al Inicio de siempre', () => {
  assert.match(leer('lib/panel/panelServidor.ts'), /NEXT_PUBLIC_PANEL_GERENCIAL === '1'/);
  assert.match(leer('app/(panel)/inicio/page.tsx'), /if \(!vePanel\(permisos\)\) redirect\('\/'\)/);
});
test('menú: el panel se agrega solo prendido y solo a Gerencia; «Mi trabajo de hoy» queda igual', () => {
  const inicio = (prendido: boolean, perfil: string) => JSON.parse(spawnSync(process.execPath, ['--input-type=module', '-e',
    `const m = await import('./src/lib/menu.ts'), p = await import('./src/lib/perfiles.ts'); console.log(JSON.stringify((m.modulosPara(p.permisosDe(['${perfil}'])).find((g) => g.titulo === 'Inicio')?.enlaces ?? []).map((e) => e.href)));`],
  { cwd: fileURLToPath(new URL('..', import.meta.url)), env: { ...process.env, NEXT_PUBLIC_PANEL_GERENCIAL: prendido ? '1' : '' }, encoding: 'utf8' }).stdout);
  for (const x of ['administrador', 'gerencia']) { assert.deepEqual(inicio(true, x), ['/inicio', '/pendientes']); assert.deepEqual(inicio(false, x), ['/pendientes']); }
  assert.deepEqual(inicio(true, 'comercial'), ['/pendientes']);
});

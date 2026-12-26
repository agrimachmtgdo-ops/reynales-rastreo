/**
 * Panel gerencial · balance de masa por línea, día y turno. Suma lo registrado; no corrige ni completa nada.
 *
 * Lo que entra no es solo soya: a la harina también entran aditivos (expeller de maní, poroto mungo, sésamo y otros autorizados) y
 * HIS-EXT que vuelve. Comparar la producción solo con la soya da un faltante que no existe. Y la diferencia que queda después de contar
 * todo puede ser producto en limpieza, molienda o tolvas, humedad que se pierde o un registro que falta: nunca se la llama consumo faltante.
 */
import { fechaBo } from '../fechas.ts';
import type { Cumplimiento } from '../planAprobado.ts';
import type { ResumenLinea } from '../resumenProduccion.ts';
import { CERTEZA, FALTA, certezaDe, cifra, kgCelda, kgExacto, num, suma, type CeldaTabla, type Certeza, type ParteCifra, type Tabla } from './modelo.ts';
import type { Periodo } from './periodo.ts';
import type { TurnoPanel } from './produccion.ts';

/** Registro vivo (sin anular) de eventos_turno. */
export interface EventoBalance { /** Solo donde hace falta enlazarlo con su movimiento de lote. */ id?: string; turno_id: string; tipo: string; clase: string | null; destino: string | null; kg: number | string | null; estimada: boolean | null; peso_origen?: string | null; /** Silo del que salió lo envasado: si lo tiene, ya se contó al llenarlo. */ silo_id?: string | null;
  /** Lote, producto y motivo de la fila, si se anotaron. */ lote_id?: string | null; producto_id?: string | null; motivo_id?: string | null;
  /** Lo asentó el sistema con la receta. */ asiento_estimado?: boolean | null; /** Consumo que repartió un cierre del día. */ cierre_dia_id?: string | null; cierre?: Cierre | Cierre[] | null }
interface Cierre { consumo_medido_kg: number | string | null; consumo_fuente: string | null }
/** Producto dentro de la línea al abrir o cerrar un turno (en_proceso_turno). */
export interface EnProceso { turno_id: string; momento: 'apertura' | 'cierre'; kg: number | string }

export interface Balance {
  soya: number; aditivos: number; hisExt: number; entra: number;
  /** Parte de lo que entra que nadie pesó ni declaró: sale de la receta. */
  entraEstimado: number;
  producto: number;
  /** Envasado en un turno estimado que no anotó llenado de silo: salió de la línea sin pasar por el silo. */
  directo: number;
  aprovechado: number; descarte: number; /** Lo que pasó a otra línea o depósito. */ transferido: number; sale: number;
  /** Producto dentro de la línea: lo que había al abrir menos lo que quedó al cerrar, donde se anotó. */ proceso: number;
  diferencia: number | null;
}

/**
 * Cómo se obtuvo cada consumo. Un cierre del día sin consumo medido reparte lo que salió más la merma: esa entrada es igual a la salida
 * por construcción, así que no comprueba nada aunque el balance cierre exacto.
 */
const FORMAS = {
  pesado: { certeza: 'medido', como: 'medido en báscula o tolva' }, turno: { certeza: 'declarado', como: 'anotado por el turno' },
  receta: { certeza: 'estimado', como: 'con la receta, a partir de lo producido' }, aproximado: { certeza: 'estimado', como: 'aproximado por el turno' }, repartido: { certeza: 'estimado', como: 'igualado a la salida en el cierre del día' },
} as const satisfies Record<string, { certeza: Certeza; como: string }>;
export type Forma = keyof typeof FORMAS;
export function formaConsumo(e: EventoBalance): Forma {
  if (e.asiento_estimado) return 'receta';
  if (e.estimada) return 'aproximado';
  if (!e.cierre_dia_id) return 'turno';
  const c = Array.isArray(e.cierre) ? e.cierre[0] : e.cierre;
  return c?.consumo_medido_kg == null ? 'repartido' : c.consumo_fuente === 'bascula' || c.consumo_fuente === 'tolva' ? 'pesado' : 'turno';
}
/** Reparto de lo que entró según cómo se obtuvo. `clase` limita a un insumo. */
export function partesConsumo(eventos: EventoBalance[], turnos: Set<string>, clase?: (c: string | null) => boolean): (ParteCifra & { forma: Forma })[] {
  const es = eventos.filter((e) => e.tipo === 'consumo' && turnos.has(e.turno_id) && (!clase || clase(e.clase)));
  return (Object.keys(FORMAS) as Forma[]).map((forma) => ({ forma, ...FORMAS[forma], valor: suma(es.filter((e) => formaConsumo(e) === forma).map((e) => Number(e.kg))) })).filter((x) => x.valor > 0);
}

/** Kilos que entraron «calculados» a partir de lo que salió: con la receta o igualados en el cierre. Con ellos, dividir salida por entrada devuelve el mismo supuesto. */
export const consumoCircular = (eventos: EventoBalance[], turnos: Set<string>): number => suma(partesConsumo(eventos, turnos).filter((x) => x.forma === 'receta' || x.forma === 'repartido').map((x) => x.valor));
export const NO_PRUEBA = 'No es un rendimiento industrial comprobado ni sirve para evaluar al personal.';

const kgDe = (es: EventoBalance[], f: (e: EventoBalance) => boolean) => suma(es.filter(f).map((e) => Number(e.kg)));
/** Balance de un grupo de turnos de una sola línea. `estimado`: el producto se cuenta por llenado de silo, no por sacos. */
export function balanceDe(turnos: Pick<TurnoPanel, 'id'>[], eventos: EventoBalance[], estimado: boolean, enProceso: EnProceso[] = []): Balance {
  const ids = new Set(turnos.map((t) => t.id)), es = eventos.filter((e) => ids.has(e.turno_id)), consumo = es.filter((e) => e.tipo === 'consumo');
  const soya = kgDe(consumo, (e) => e.clase === 'materia_prima'), aditivos = kgDe(consumo, (e) => e.clase === 'aditivo'), entra = kgDe(consumo, () => true);
  const llenado = kgDe(es, (e) => e.tipo === 'llenado'), envasado = kgDe(es, (e) => e.tipo === 'envasado');
  // Lo envasado desde un silo ya se contó al llenarlo, aunque lo haya llenado otro turno. Solo cuenta lo que no pasó por ningún silo.
  const directo = estimado ? kgDe(es, (e) => e.tipo === 'envasado' && !e.silo_id) : 0, producto = estimado ? llenado : envasado;
  const merma = es.filter((e) => e.tipo === 'merma'), aprovechado = kgDe(merma, (e) => ['his_ext', 'partido', 'harina'].includes(e.destino ?? '')), descarte = kgDe(merma, (e) => (e.destino ?? 'descarte') === 'descarte');
  const transferido = kgDe(es, (e) => e.tipo === 'transferencia'), sale = producto + directo + aprovechado + descarte + transferido;
  const proceso = suma(enProceso.filter((x) => ids.has(x.turno_id)).map((x) => (x.momento === 'apertura' ? 1 : -1) * Number(x.kg)));
  return { soya, aditivos, hisExt: Math.max(0, entra - soya - aditivos), entra, entraEstimado: kgDe(consumo, (e) => !!e.estimada), producto, directo, aprovechado, descarte, transferido, sale, proceso, diferencia: entra > 0 ? entra + proceso - sale : null };
}

/**
 * Balance de varios días. La diferencia solo cuenta los días con entradas anotadas: un día producido sin consumo registrado
 * no es una diferencia negativa, es un registro que falta. `sinEntradas` dice cuánto quedó afuera.
 */
export function balancePeriodo(turnos: Pick<TurnoPanel, 'id' | 'fecha'>[], eventos: EventoBalance[], estimado: boolean, enProceso: EnProceso[] = []): Balance & { comparables: number; sinEntradas: number } {
  const dias = [...new Set(turnos.map((t) => t.fecha))].map((f) => balanceDe(turnos.filter((t) => t.fecha === f), eventos, estimado, enProceso)), con = dias.filter((b) => b.diferencia !== null);
  return { ...balanceDe(turnos, eventos, estimado, enProceso), diferencia: con.length ? suma(con.map((b) => b.diferencia)) : null, comparables: con.length, sinEntradas: suma(dias.filter((b) => b.diferencia === null).map((b) => b.sale)) };
}

/** Lo que falta para que el balance de una línea deje de ser provisional. Cada renglón dice qué registro lo resuelve. */
export interface Faltante { que: string; cuanto: string; resuelve: string }
export function faltantes(l: ResumenLinea, turnos: TurnoPanel[], eventos: EventoBalance[], proceso: EnProceso[] | null): Faltante[] {
  const ts = turnos.filter((t) => t.linea_id === l.linea_id), cerrados = ts.filter((t) => t.estado !== 'abierto'), r: Faltante[] = [];
  const n = (k: number, uno: string, varios: string) => `${k} ${k === 1 ? uno : varios}`;
  const conEstimado = cerrados.filter((t) => eventos.some((e) => e.turno_id === t.id && e.tipo === 'consumo' && e.estimada)), total = balanceDe(ts, eventos, l.estimado);
  if (total.entraEstimado > 0) r.push({ que: 'Consumo estimado con la receta', cuanto: `${cifra(total.entraEstimado, 'kg')} en ${n(conEstimado.length, 'turno', 'turnos')}`, resuelve: 'Pesar o declarar lo que realmente entró en cada turno' });
  const sinConsumo = cerrados.filter((t) => { const b = balanceDe([t], eventos, l.estimado); return b.entra === 0 && b.producto + b.directo > 0; });
  if (sinConsumo.length) r.push({ que: 'Turnos con producción y sin entradas', cuanto: `${n(sinConsumo.length, 'turno', 'turnos')}, ${cifra(suma(sinConsumo.map((t) => { const b = balanceDe([t], eventos, l.estimado); return b.producto + b.directo; })), 'kg')} producidos`, resuelve: l.registro_consumo === 'dia' ? 'Hacer el cierre del día' : 'Registrar el consumo del turno' });
  const conProceso = proceso ? cerrados.filter((t) => ['apertura', 'cierre'].some((m) => proceso.some((x) => x.turno_id === t.id && x.momento === m))) : [];
  if (conProceso.length < cerrados.length) r.push({ que: 'Producto en limpieza, molienda y tolvas', cuanto: proceso ? `Sin anotar en ${cerrados.length - conProceso.length} de ${n(cerrados.length, 'turno', 'turnos')}` : 'No se pudo leer', resuelve: 'Anotar al abrir y al cerrar cuánto queda dentro de la línea' });
  const repartido = partesConsumo(eventos, new Set(cerrados.map((t) => t.id))).find((x) => x.forma === 'repartido')?.valor ?? 0;
  if (repartido > 0) r.push({ que: 'Consumo igualado a la salida', cuanto: `${cifra(repartido, 'kg')} que el cierre del día repartió sin medir`, resuelve: 'Medir en báscula o tolva lo que entra cada día' });
  const exactos = [...new Set(cerrados.map((t) => t.fecha))].filter((f) => { const d = balanceDe(cerrados.filter((t) => t.fecha === f), eventos, l.estimado).diferencia; return d !== null && Math.abs(d) < 2; });
  if (!l.estimado && exactos.length >= 3) r.push({ que: 'El balance cuadra exacto', cuanto: `${n(exactos.length, 'día', 'días')} sin diferencia`, resuelve: 'Un cuadre exacto no comprueba nada si la entrada se anotó a partir de la salida: hace falta un peso independiente' });
  if (l.estimado) r.push({ que: 'Producción sin pesar', cuanto: `${cifra(total.producto, 'kg')} salen de horas por capacidad`, resuelve: 'Corte quincenal con conteo físico de los silos' });
  else { const nominal = kgDe(eventos.filter((e) => cerrados.some((t) => t.id === e.turno_id)), (e) => e.tipo === 'envasado' && e.peso_origen !== 'pesado'); if (nominal > 0) r.push({ que: 'Sacos a peso nominal', cuanto: cifra(nominal, 'kg'), resuelve: 'Pesar una muestra de sacos por turno' }); }
  if (total.directo > 0) r.push({ que: 'Envasado directo sin llenado de silo', cuanto: `${cifra(total.directo, 'kg')} que el Tablero no cuenta como producción`, resuelve: 'Decidir cómo se registra lo que no pasa por un silo' });
  if (Number(l.provisionales) > 0) r.push({ que: 'Turnos sin aprobar', cuanto: n(Number(l.provisionales), 'turno', 'turnos'), resuelve: 'Aprobar o devolver el turno' });
  return r;
}

/** Lo que no tiene registro no es cero. */
const oNada = (v: number): CeldaTabla => (v > 0 ? kgCelda(v) : { t: 'Nada anotado', v: null });
/**
 * Cómo se arma el balance: cada entrada con su forma de obtenerse y cada salida por su camino. Con un decimal, para que la cuenta cierre a la vista.
 * Lo envasado desde silo va aparte: ya salió de la línea cuando se llenó el silo.
 */
export function tablaComposicion(l: ResumenLinea, turnos: TurnoPanel[], eventos: EventoBalance[], proceso: EnProceso[] | null): Tabla {
  const ts = turnos.filter((t) => t.linea_id === l.linea_id && t.estado !== 'abierto'), ids = new Set(ts.map((t) => t.id)), b = balancePeriodo(ts, eventos, l.estimado, proceso ?? []);
  const que = (c: Certeza, tono?: 'atencion'): CeldaTabla => ({ t: CERTEZA[c], tono }), filas: CeldaTabla[][] = [];
  const insumos: [string, (c: string | null) => boolean][] = [['soya', (c) => c === 'materia_prima'], ['aditivos', (c) => c === 'aditivo'], ['HIS-EXT que vuelve', (c) => c !== 'materia_prima' && c !== 'aditivo']];
  for (const [nombre, clase] of insumos) for (const x of partesConsumo(eventos, ids, clase)) filas.push([{ t: `Entra ${nombre}` }, kgExacto(x.valor), que(x.certeza, x.certeza === 'estimado' ? 'atencion' : undefined), { t: x.como[0]!.toUpperCase() + x.como.slice(1) }]);
  const total = partesConsumo(eventos, ids);
  filas.push([{ t: 'Total que entró' }, b.entra > 0 ? kgExacto(b.entra) : { t: FALTA.registro, v: null }, que(certezaDe(total)), { t: 'Suma de lo anterior' }]);
  const sale = (t: string, v: number, c: Certeza, como: string) => { if (v > 0) filas.push([{ t }, kgExacto(v), que(c), { t: como }]); };
  if (l.estimado) { sale('Sale a silos', b.producto, 'estimado', 'Horas de marcha por capacidad'); sale('Sale envasado directo, sin pasar por silo', b.directo, 'declarado', 'Sacos a peso nominal'); } else sale('Sale envasado', b.producto, 'declarado', 'Sacos a peso nominal');
  sale('Sale como HIS-EXT, partido o a harina', b.aprovechado, 'declarado', 'Anotado en el turno o en el cierre'); sale('Sale como descarte', b.descarte, 'declarado', 'Anotado en el turno o en el cierre'); sale('Pasa a otra línea o depósito', b.transferido, 'declarado', 'Transferencia anotada');
  filas.push([{ t: 'Total que salió' }, b.sale > 0 ? kgExacto(b.sale) : { t: FALTA.registro, v: null }, que(l.estimado && b.directo + b.aprovechado + b.descarte + b.transferido > 0 ? 'mixto' : l.estimado ? 'estimado' : 'declarado'), { t: 'Suma de las salidas' }]);
  if (b.proceso) filas.push([{ t: 'Cambio de lo que quedó dentro de la línea' }, kgExacto(b.proceso), que('declarado'), { t: 'Apertura menos cierre' }]);
  if (b.entra > 0) {
    filas.push([{ t: 'Diferencia aparente' }, kgExacto(b.entra + b.proceso - b.sale), que('calculado'), { t: 'Entró menos salió. No es merma comprobada' }]);
    if (b.sinEntradas > 0) filas.push([{ t: 'De ella, producido en días sin entrada anotada' }, kgExacto(-b.sinEntradas), que('declarado', 'atencion'), { t: 'Falta el cierre o el consumo de esos días' }], [{ t: 'Resto, en los días que sí la tienen' }, kgExacto(b.diferencia ?? 0), que('calculado'), { t: 'La diferencia que se puede comparar' }]);
    const estimado = total.filter((x) => x.certeza === 'estimado').reduce((s, x) => s + x.valor, 0), circular = consumoCircular(eventos, ids) > 0;
    if (!b.sinEntradas) filas.push([{ t: estimado > 0 ? 'Rendimiento aparente' : 'Rendimiento del período' }, { t: `${((b.sale / b.entra) * 100).toLocaleString('es-BO', { maximumFractionDigits: 2 })} %`, v: Math.round((b.sale / b.entra) * 10000) / 100 }, que('calculado', estimado > 0 ? 'atencion' : undefined), { t: circular ? `Repite el supuesto con que se estimó el consumo. ${NO_PRUEBA}` : estimado > 0 ? `Parte del consumo es aproximado. ${NO_PRUEBA}` : 'Salió sobre lo que entró' }]);
  }
  const deSilo = kgDe(eventos.filter((e) => ids.has(e.turno_id)), (e) => e.tipo === 'envasado' && !!e.silo_id), fuera = l.estimado ? num(l.harina?.envasado_silo_kg) ?? deSilo : 0;
  if (fuera > 0) filas.push([{ t: 'Aparte: envasado desde silo' }, kgExacto(fuera), que('declarado'), { t: 'Es un traslado de silo a saco: no se suma como otra salida' }]);
  return { id: `composicion-${l.codigo ?? l.linea_id}`, titulo: `De qué está hecho el balance, ${l.linea.toLowerCase()}`, columnas: [{ t: 'Concepto' }, { t: 'Kilos', der: true }, { t: 'Tipo de dato' }, { t: 'Cómo se obtuvo' }], filas: ts.length ? filas : [], vacio: 'No hay turnos cerrados en el período.', enlace: { t: 'Abrir balance', href: '/produccion/balance' } };
}

const COLUMNAS = ['Soya', 'Aditivos', 'HIS-EXT que vuelve', 'Entra', 'Producto', 'Otras salidas', 'Sale', 'Diferencia'];
const celdas = (b: Balance): CeldaTabla[] => b.entra === 0 && b.sale === 0 ? COLUMNAS.map(() => ({ t: FALTA.registro, v: null })) : [
  ...(b.entra > 0 ? [oNada(b.soya), oNada(b.aditivos), oNada(b.hisExt), { ...kgCelda(b.entra), t: `${kgCelda(b.entra).t}${b.entraEstimado > 0 ? ', estimado' : ''}` }] : COLUMNAS.slice(0, 4).map(() => ({ t: FALTA.registro, v: null }))),
  oNada(b.producto + b.directo), oNada(b.aprovechado + b.descarte + b.transferido), oNada(b.sale), b.diferencia === null ? { t: FALTA.insuficiente, v: null } : kgCelda(b.diferencia),
];
const NOTA = 'Entra menos sale, con el producto que quedó dentro de la línea donde se anotó. Otras salidas: HIS-EXT, partido, descarte y transferencias. La diferencia puede ser producto en proceso, humedad que se pierde o un registro que falta: no se toma como consumo faltante. Un día sin entradas anotadas no suma a la diferencia.';

export function tablasBalance(l: ResumenLinea, turnos: TurnoPanel[], eventos: EventoBalance[] | null, proceso: EnProceso[] | null): Tabla[] {
  const cod = l.codigo ?? l.linea_id, nombre = l.linea.toLowerCase();
  if (!eventos) return [{ id: `balance-${cod}`, titulo: `Balance de masa, ${nombre}`, columnas: [{ t: 'Período' }], filas: [], vacio: 'No se pudieron leer los registros de los turnos.' }];
  const ts = turnos.filter((t) => t.linea_id === l.linea_id && t.estado !== 'abierto'), dias = [...new Set(ts.map((t) => t.fecha))].sort((a, b) => b.localeCompare(a)), cab = COLUMNAS.map((t) => ({ t, der: true }));
  const fs = faltantes(l, turnos, eventos, proceso);
  return [
    tablaComposicion(l, turnos, eventos, proceso),
    { id: `balance-${cod}`, titulo: `Balance ${fs.length ? 'provisional' : 'de masa'} por día, ${nombre}`, nota: NOTA, columnas: [{ t: 'Día' }, ...cab],
      filas: ts.length ? [[{ t: 'Todo el período' }, ...celdas(balancePeriodo(ts, eventos, l.estimado, proceso ?? []))], ...dias.map((f) => [{ t: fechaBo(f) }, ...celdas(balanceDe(ts.filter((t) => t.fecha === f), eventos, l.estimado, proceso ?? []))])] : [],
      vacio: 'No hay turnos cerrados en el período.', enlace: { t: 'Abrir balance', href: '/produccion/balance' } },
    { id: `balance-turnos-${cod}`, titulo: `Balance por turno, ${nombre}`, nota: l.registro_consumo === 'dia' ? 'El consumo de esta línea se cierra por día: para juzgarlo, mire la tabla por día.' : undefined, plegada: true, columnas: [{ t: 'Turno' }, ...cab],
      filas: [...ts].sort((a, b) => b.fecha.localeCompare(a.fecha) || (a.turno ?? '').localeCompare(b.turno ?? '', 'es')).map((t) => [{ t: `${fechaBo(t.fecha)}, ${t.turno ?? 'sin turno'}` }, ...celdas(balanceDe([t], eventos, l.estimado, proceso ?? []))]), vacio: 'No hay turnos cerrados en el período.' },
    { id: `falta-${cod}`, titulo: `Qué falta para cerrar el balance, ${nombre}`, columnas: [{ t: 'Qué falta' }, { t: 'Cuánto' }, { t: 'Qué lo resuelve' }], filas: fs.map((f) => [{ t: f.que }, { t: f.cuanto }, { t: f.resuelve }]), vacio: 'Nada: el balance está completo.' },
  ];
}

/** Con qué respaldo cuenta cada kilo producido: estimado por horas, declarado a peso nominal, pesado o comprobado con un corte. */
export function tablaRespaldo(lineas: ResumenLinea[], turnos: TurnoPanel[], eventos: EventoBalance[], p: Pick<Periodo, 'desde' | 'hasta'>): Tabla {
  return {
    id: 'respaldo', titulo: 'Producción estimada, pesada y comprobada', nota: 'Comprobada es la que cerró, dentro del período, un corte con conteo físico aprobado. Lo estimado no se vuelve comprobado por aprobar el turno.',
    columnas: [{ t: 'Línea' }, { t: 'Estimada por horas', der: true }, { t: 'Declarada a peso nominal', der: true }, { t: 'Pesada', der: true }, { t: 'Comprobada con conteo', der: true }],
    filas: lineas.map((l) => {
      const ids = new Set(turnos.filter((t) => t.linea_id === l.linea_id).map((t) => t.id)), env = eventos.filter((e) => ids.has(e.turno_id) && e.tipo === 'envasado'), pesada = kgDe(env, (e) => e.peso_origen === 'pesado');
      const cortes = (l.harina?.cortes ?? []).filter((c) => c.estado === 'aprobado' && c.desde >= p.desde && c.hasta <= p.hasta && num(c.real_kg) !== null), real = suma(cortes.map((c) => num(c.real_kg)));
      return [{ t: l.linea }, l.estimado ? kgCelda(num(l.llenado_kg)) : { t: 'No se estima', v: null }, kgCelda(suma(env.map((e) => Number(e.kg))) - pesada), pesada > 0 ? kgCelda(pesada) : { t: 'Ninguna', v: null }, cortes.length ? kgCelda(real) : { t: FALTA.respaldo, v: null }];
    }), vacio: 'No hay líneas.', enlace: { t: 'Abrir cortes', href: '/produccion/balance/corte' },
  };
}

/** El Tablero cuenta turnos; Cumplimiento del plan cuenta lotes. Cuando no coinciden, se muestran las dos cifras y no se elige una en silencio. */
export function tablaDosCifras(lineas: ResumenLinea[], c: Cumplimiento | null): Tabla | null {
  if (!c) return null;
  const filas = lineas.map((l) => ({ l, tablero: num(l.produccion_kg) ?? 0, plan: suma(c.dias.filter((d) => d.linea_id === l.linea_id).map((d) => num(d.real_kg))) })).filter((x) => Math.abs(x.plan - x.tablero) >= 1);
  if (!filas.length) return null;
  return {
    id: 'dos-cifras', titulo: 'Dos cifras de producción en el ERP', nota: 'El Tablero suma lo que anotaron los turnos. Cumplimiento del plan suma los lotes, también los cargados sin turno y lo envasado sin pasar por silo. Este panel usa la del Tablero.',
    columnas: [{ t: 'Línea' }, { t: 'Tablero', der: true }, { t: 'Cumplimiento del plan', der: true }, { t: 'Diferencia', der: true }], filas: filas.map((x) => [{ t: x.l.linea }, kgCelda(x.tablero), kgCelda(x.plan), { ...kgCelda(x.plan - x.tablero), tono: 'atencion' as const }]), vacio: '',
    enlace: { t: 'Abrir cumplimiento', href: '/produccion/cumplimiento' },
  };
}

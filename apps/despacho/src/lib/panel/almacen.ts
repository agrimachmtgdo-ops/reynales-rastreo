/**
 * Panel gerencial · Inventarios y Calidad (01.03): qué hay en cada ubicación, lote por lote. Reúne lo que ya llevan los módulos de lotes, silos, Calidad y conteo; no guarda, no
 * ajusta y no libera nada. Un kilo está en una sola ubicación y en un solo estado. Con un conteo a ciegas el servidor no lee nada de esto para quien cuenta.
 */
import { fechaBo, fechaHoraBo } from '../fechas.ts';
import type { Retencion } from '../existencias.ts';
import { nombrePresentacion } from '../lotes.ts';
import type { CierreRegistrado } from './cierres.ts';
import type { EnCurso } from './enCurso.ts';
import { disponibles, type DatosInventario } from './inventario.ts';
import { cifra, kgCelda, num, suma, type CeldaTabla, type Tabla, type Tono } from './modelo.ts';
import { EVIDENCIA, evidencia, type Control, type Entrada, type EstadoEvidencia, type Evidencia, type MovInv, type Parada } from './reglasInv.ts';

export interface LoteStock { id: string; codigo: string; producto_id: string; producto: string; clase: string; estado: string; origen: string; presentacion: string; kg: number; unidades: number | null; silo_id: string | null; nave: string | null; fecha: string; vence: string | null; creado: string; turno: boolean; deLote: boolean; /** Tipo de material, clase comercial y producto base del catálogo vigente. */ material?: string | null; comercial?: string | null; base_id?: string | null; /** Stock de seguridad del catálogo. Cero es que nadie lo fijó. */ seguridad?: number | null }
export interface Sitio { id: string; codigo: string; nombre: string | null; tipo: string; capacidad: number | null; producto_id: string | null; producto: string | null; /** Es de la línea de harina. */ harina: boolean; /** Recibe HIS-EXT de los turnos: junta lo que está en big bags por la planta, no es un lugar físico. */ virtual: boolean }
export interface Consumo { producto_id: string; /** Categoría del lote que se usó. */ clase?: string; fecha: string; kg: number; /** La receta lo calculó: nadie lo pesó. */ estimado?: boolean; /** Línea que lo usó. */ linea_id?: string | null; turno_id?: string | null; /** Cuándo se anotó. */ en?: string }
export interface AnalisisLote { n: number; ultimo: string | null; fuera: number }
export interface CambioCalidad { lote_id: string; de: string; a: string; en: string; automatico: boolean }
export interface DatosCalidad {
  analisis: Map<string, AnalisisLote>; certificados: Map<string, { numero: string; emitido: string | null }>; cambios: CambioCalidad[]; retenciones: Retencion[] | null;
  /** ¿El ERP impide cargar lo que Calidad no liberó? null: no se pudo leer. */ bloquea: boolean | null; /** Materia prima en espera de laboratorio al recibirla. */ cuarentena: boolean | null;
  /** Análisis de los últimos 30 días, por semana. */ semanas: { desde: string; n: number; fuera: number }[]; /** Kilos que entraron a un lote después de su última liberación, con la reversión de su mismo registro si la hubo. */ tardias: Entrada[]; /** Última entrada vigente de cada lote liberado: para saber si su análisis es posterior. */ entradas?: Map<string, string>;
}
export interface DatosConteo { general: { id: string; corte: string; estado: string }[] | null; semanal: { silo_id: string; semana: string; estado: string; en: string | null; dif_pct: number | null }[] | null; ajustes: number | null; respaldo: boolean | null; cierres: CierreRegistrado[] | null; cierreDesde: Map<string, string | null>; /** Camiones con lote asignado que no salieron, y los que van en camino. */ cargas: { situacion: string; mision: string; kg: number }[] | null }
export interface CostoLote { lote_id: string; precio_t: number; moneda: string; de: string }
export interface DatosValor { /** null: su cargo no ve costos o no se pudo leer. */ lotes: CostoLote[] | null; productos: { producto_id: string; usd_t: number; mes: string }[] | null }
/** Un lote en sacos contado en el último conteo general cerrado. */
export interface MedidaLote { lote_id: string; en: string; kg: number; libros: number | null; metodo: string; fisica: boolean; responsable: string }
/** Quién hizo un conteo de silo y con qué. Sin eso no es una medición. */
export interface ControlSilo { en: string; /** Hora en que se midió, si se anotó aparte de la del registro. */ medido: string | null; responsable: string | null; metodo: string | null; /** Medida aproximada que solo se anota. */ aproximado: boolean }
export interface MovLote { id: string; tipo: string; kg: number; unidades: number | null; en: string; corrige: string | null; /** Asiento de un conteo: es un papel, no producto que se movió. */ conteo: boolean }
export interface RecepcionLote { fecha: string; proveedor: string | null; guia: string | null; neto: number | null; /** La recepción anotó humedad: es un control de entrada, no un dictamen. */ control: boolean; /** Aceptada, con condición o rechazada. null: nadie decidió. */ decision?: string | null }
export interface DecisionLote { estado: string; en: string; quien: string | null; motivo: string | null; automatico: boolean }
export interface LineaUso { id: string; codigo: string | null; nombre: string; producto_id: string | null; materia_id: string | null; /** Silos y galpones que Gerencia o Producción autorizaron para la línea. */ sitios: string[]; rendimiento: number | null }
/** Fórmulas aprobadas y plan vigente. Con las dos se sabe cuánto pide cada insumo por día. */
export interface PlanInsumos { formulas: { linea_id: string | null; producto_id: string | null; partes: { producto_id: string; pct: number }[] }[]; dias: { linea_id: string; producto_id: string; fecha: string; kg: number }[] }
/** El detalle de cada lote con saldo. Cada parte que falla queda en null y se dice. */
export interface DatosDetalle { /** Kilos con reserva activa de lotes que no son producto terminado: el módulo de existencias solo reparte los terminados. null: no se pudo leer. */ reservas?: Map<string, number> | null; kardex: Map<string, MovLote[]> | null; recepciones: Map<string, RecepcionLote[]> | null; decisiones: Map<string, DecisionLote> | null; lineas: LineaUso[] | null; plan: PlanInsumos | null; /** Los productos terminados activos del catálogo, tengan o no saldo. null: no se pudo leer. */ terminados?: { id: string; nombre: string }[] | null }
/** Un turno con lo que produjo su línea: harina a los silos o soya en sacos. */
export interface TurnoAbasto { id: string; fecha: string; linea_id: string; estado: string; turno: string; jefe: string | null; producido: number; lotes: string[] }
export interface LineaAbasto { id: string; nombre: string; producto_id: string | null; materia_id: string | null; /** El consumo se anota con el cierre del día, no turno por turno. */ porDia: boolean; /** Kilos por hora de catálogo y la parte que se estima que rinde. */ nominal: number | null; factor: number | null; rendimiento: number | null; /** Rechazo que pasa a otra línea, en % de lo que entra. */ rechazo: number | null }
export interface OrdenAbasto { id: string; numero: string; proveedor: string; tercero_id: string; categoria: string; fecha: string; espera: string | null; estado: string; aprobada: string | null; moneda?: string; lineas: { texto: string; unidad: string; pedido: number; recibido: number; /** Precio por unidad firmado en la orden. null: su cargo no ve costos. */ precio?: number | null; /** Cada recepción de esta línea, con la recepción de planta que la respalda. */ entregas: { fecha: string; cantidad: number; recepcion: string | null }[]; /** Productos del catálogo de las recepciones de planta enlazadas a esta línea. Es el único vínculo exacto que guarda el ERP. */ productos: string[] }[] }
export interface RecepcionAbasto { id: string; fecha: string; producto_id: string; proveedor_id: string | null; proveedor: string; tercero_id: string | null; /** null: falta la tara. */ neto: number | null; estado: string; decision: string | null; /** Cuándo se decidió. */ decidida: string | null; /** La última decisión de una persona de Calidad sobre su lote, tenga o no saldo. null: ninguna. Sin dato: no se pudo leer. */ dictamen?: { estado: string; en: string } | null; guia: string | null; lote_id: string | null; resultados: { que: string; valor: number }[] }
export interface HisAbasto { producto_id: string; /** Entradas y salidas en libros, con el día de su turno. */ movimientos: { fecha: string; tipo: string; kg: number }[] | null; /** Turnos cerrados que no declararon cuánto usaron. null: no se pudo leer. */ pendiente: { total: number; tope: number; silo: string | null; silo_soya: string | null; soya: number; turnos: { id: string; fecha: string; turno: string; responsable: string | null; kg: number }[] } | null }
/** Entradas y salidas en libros de un material que genera la planta. */
export interface InternoAbasto { producto_id: string; movimientos: { fecha: string; tipo: string; kg: number }[] }
export interface PrecioAbasto { producto_id: string; /** El proveedor de esa compra. */ tercero_id: string | null; precio_t: number; moneda: string; tipo: 'aprobado' | 'referencia'; de: string; revisar: string | null }
/** Lo propio de Materiales y abastecimiento (01.03-B). Cada parte que no se pudo leer queda en null y se nombra. */
export interface DatosAbasto {
  /** Consumos de 90 días, los mismos registros del Resumen pero con más historia. */ usos: Consumo[] | null; turnos: TurnoAbasto[] | null; lineas: LineaAbasto[] | null; arribos: { producto_id: string; fecha: string; kg: number; proveedor: string | null }[] | null; ordenes: OrdenAbasto[] | null; recepciones: RecepcionAbasto[] | null; his: HisAbasto | null; /** null: no se pudo leer. */ internos?: InternoAbasto[] | null;
  /** null: su cargo no ve costos o no se pudieron leer. */ precios: PrecioAbasto[] | null; veCostos: boolean; /** Límites del catálogo para cada material. */ limites: { producto_id: string; nombre: string; unidad: string | null; minimo: number | null; maximo: number | null; retiene: boolean }[] | null; /** Resultados de laboratorio de cada lote. */ resultados: Map<string, { en: string; valores: { que: string; valor: string }[]; fuera: string[] }> | null; bultos: { codigo: string; lote_id: string; kg: number | null; ubicacion: string | null; aptitud: string | null }[] | null;
}
/** Una entrega del cronograma de un pedido, con su fecha vigente. */
export interface CuotaPT { numero: number; kg: number; carga: string | null; entrega: string; /** Lo que ya subió a los camiones de esta entrega. */ cargado: number; /** El ERP la da por cumplida: no debe nada. */ cumplida: boolean; /** Documentos de salida que ya tienen todos sus camiones que no salieron, estén cargados o no. */ documentos: string[] }
export interface PedidoPT { codigo: string; contrato: number; /** Vencimiento contractual. */ final: string; referencia: string | null; destino: string | null; encargado: string | null; /** Sin las canceladas. */ cuotas: CuotaPT[]; /** Documentos que pide su salida de fábrica. null: no se pudo leer. */ exige: string[] | null }
/** El lote del que salieron los sacos. `aceptado` es la aceptación expresa de Calidad: hoy el ERP no la guarda y llega null. */
export interface OrigenPT { id: string; codigo: string; /** Último análisis. */ analisis: string | null; /** Último producto que entró. */ entrada: string | null; aceptado: boolean | null }
export interface ReservaPT { numero: number; pedido: string | null; nota: string | null; venta: string; lote_id: string; lote: string; kg: number; desde: string }
/** Un movimiento de producto terminado, también de los lotes que ya se acabaron: con ellos se arma el saldo de cada día. */
export interface MovPT { lote_id: string; producto_id: string; tipo: string; kg: number; en: string }
/** Un camión con producto terminado: qué subió, si salió y quién lo anotó. Vale para una misión y para una venta local. */
export interface ViajePT { id: string; tipo: 'mision' | 'nota'; codigo: string; enlace: string | null; placa: string | null; pedido: string | null; venta: string | null; etapa: string; /** Almacenes cerró la carga. */ cerrada: boolean; /** null: sigue en planta. */ salida: { en: string | null; por: 'porteria' | 'viaje' | 'venta' } | null; /** Quién marcó la salida. */ marco: string | null; autorizada: boolean | null; /** Kilos que dice el viaje. null: no los dice. */ kgViaje: number | null; /** Lo que se descontó de los lotes por este camión. null: no aplica o no se leyó. */ descontado: number[] | null; /** Documentos que pide su salida. null: no se pudo leer. */ exige: string[] | null; /** Los que ya tiene este camión. */ documentos: string[]; lineas: { lote_id: string | null; lote: string; producto_id: string; presentacion: string; kg: number; unidades: number | null; en: string; quien: string | null }[] }
/** Calidad de un lote que subió a un camión: puede no tener ya saldo. */
export interface LoteViajePT { id: string; estado: string; vence: string | null; /** Último análisis. */ analisis: string | null; /** Último producto que entró. */ entrada: string | null; certificado: boolean; cambios: { de: string; a: string; en: string }[] }
/** Lo propio de Terminados (01.03-C). Cada parte que no se pudo leer queda en null y se nombra. */
export interface DatosTerminados { pedidos: Map<string, PedidoPT> | null; reservas: ReservaPT[] | null; movimientos: MovPT[] | null; /** Camiones con carga en planta y los que salieron hace poco. null: no se pudo leer. */ viajes?: ViajePT[] | null; lotesViaje?: Map<string, LoteViajePT>; /** De qué lotes salió cada lote envasado. null: no se pudo leer. */ origenes: Map<string, OrigenPT[]> | null; /** Kilos facturados por producto. null: no se pudo leer; sin dato: su cargo no ve facturación. */ facturado?: { producto_id: string; fecha: string; kg: number }[] | null }
export interface DatosAlmacen { terminados?: DatosTerminados | null; abasto?: DatosAbasto | null; /** Responsable y método de los conteos de silo recientes, por silo. null: no se pudo leer. */ controles?: Map<string, ControlSilo[]> | null; detalle?: DatosDetalle | null; /** null: no se pudo leer. */ lotes: LoteStock[] | null; sitios: Sitio[]; /** Entradas y salidas de cada silo en los días que vale un conteo. null: no se pudo leer. */ movimientos?: MovInv[] | null; medidas?: MedidaLote[] | null; consumos?: Consumo[] | null; /** Días que la planta declaró parados. null: no se pudo leer. */ paradas?: Parada[] | null; calidad?: DatosCalidad | null; conteo?: DatosConteo | null; valor?: DatosValor | null }

export type Familia = 'materia_prima' | 'aditivo' | 'terminado' | 'subproducto' | 'en_proceso';
export const FAMILIA: Record<Familia, string> = { materia_prima: 'Materia prima', aditivo: 'Ingredientes', terminado: 'Producto terminado', subproducto: 'Subproductos y descarte', en_proceso: 'Producto en proceso' };
export const familia = (l: Pick<LoteStock, 'clase'>): Familia => (l.clase in FAMILIA ? (l.clase as Familia) : 'en_proceso');
/** Lo que decide Calidad. «Sin análisis» no es un estado del lote: es que nadie cargó ninguno. El ERP no tiene una liberación condicionada. */
export type EstadoCalidad = 'sin-analisis' | 'en-analisis' | 'liberado' | 'retenido' | 'rechazado' | 'reproceso';
export const ESTADO_CALIDAD: Record<EstadoCalidad, string> = { 'sin-analisis': 'Sin análisis', 'en-analisis': 'En análisis', liberado: 'Liberado', retenido: 'Retenido', rechazado: 'Rechazado', reproceso: 'En reproceso' };
export function estadoCalidad(l: Pick<LoteStock, 'id' | 'estado'>, analisis?: Map<string, AnalisisLote>): EstadoCalidad {
  switch (l.estado) { case 'liberado': return 'liberado'; case 'retenido': return 'retenido'; case 'rechazado': return 'rechazado'; case 'en_reproceso': return 'reproceso'; default: return analisis && !analisis.get(l.id)?.n ? 'sin-analisis' : 'en-analisis'; }
}
const TONO_CALIDAD: Record<EstadoCalidad, Tono> = { 'sin-analisis': 'atencion', 'en-analisis': 'atencion', liberado: 'bien', retenido: 'alerta', rechazado: 'alerta', reproceso: 'alerta' };
export const celdaCalidad = (e: EstadoCalidad): CeldaTabla => ({ t: ESTADO_CALIDAD[e], tono: TONO_CALIDAD[e] });

export type Sector = 'harina' | 'materia' | 'ingredientes' | 'naves' | 'otros';
export const SECTOR: Record<Sector, string> = { harina: 'Silos de harina', materia: 'Silos de soya', ingredientes: 'Galpones de ingredientes', naves: 'Naves, producto en sacos', otros: 'Subproductos y otros depósitos' };
export interface Ubicacion {
  id: string; codigo: string; nombre: string; sector: Sector; virtual: boolean; capacidad: number | null; kg: number; pct: number | null; libre: number | null; exceso: number; lotes: LoteStock[]; productos: string[]; estados: { estado: EstadoCalidad; kg: number }[];
  /** Último control físico: cuándo, cuánto y hace cuántos días. null: nunca se contó. Es historia: si vale hoy lo dice `evidencia`. */ fisico: { en: string; kg: number; dias: number; que: string } | null;
  evidencia: Evidencia; /** Kilos en libros con una medición vigente. */ cubierto: number; /** En una nave, los lotes que sí se contaron y siguen vigentes, aunque falten otros. */ medidos?: { id: string; kg: number; libros: number; en: string }[];
}
const DIA = 86_400_000;
/** Una nave está comprobada cuando se contó cada uno de sus lotes y ninguno cambió después: contar una parte no acredita el resto. */
function deLotes(ls: LoteStock[], medidas: Map<string, MedidaLote>, leidas: boolean, ahora: string, kardex: Map<string, MovLote[]> | null | undefined): { e: Evidencia; kg: number; medidos?: Ubicacion['medidos'] } {
  const es = ls.map((l) => { const m = medidas.get(l.id), e = evidencia(m ? { en: m.en, kg: m.kg, tipo: m.fisica ? 'conteo' : 'a la vista', libros: m.libros, metodo: m.metodo, responsable: m.responsable } : null, kardex ? (kardex.get(l.id) ?? []).filter((q) => !q.conteo).map((q) => ({ lugar: l.id, en: q.en, kg: q.kg })) : m?.libros != null && Math.abs(m.libros - l.kg) > 0.0005 ? [{ lugar: l.id, en: ahora, kg: l.kg - m.libros }] : [], ahora); return { l, e }; });
  const ok = es.filter((x) => x.e.valida), kg = suma(ok.map((x) => x.l.kg)), nada: Evidencia = { estado: 'nunca', control: null, posteriores: null, ultimo: null, reconciliado: null, valida: false, motivo: null };
  if (!leidas) return { e: { ...nada, estado: 'sin-dato' }, kg: 0 };
  // Contada en parte, el control muestra solo lo que vale: lo vencido o movido no se suma.
  const con = es.filter((x) => (ok.length ? x.e.valida : x.e.control)), peor = con[0]?.e ?? nada, total = suma(con.map((x) => x.e.control!.kg));
  if (!con.length) return { e: nada, kg: 0 };
  const estado: EstadoEvidencia = ok.length === ls.length ? 'medido' : ok.length ? 'parcial' : peor.estado;
  return { e: { ...peor, estado, control: { ...peor.control!, kg: total, libros: suma(con.map((x) => x.e.control!.libros)) }, valida: estado === 'medido' }, kg, medidos: ok.map((x) => ({ id: x.l.id, kg: x.e.control!.kg, libros: x.e.control!.libros ?? x.l.kg, en: x.e.control!.en })) };
}
/** Cada ubicación con lo suyo. Lo que está en sacos se agrupa por nave; sin nave anotada queda «Sin ubicación», no se le inventa una. */
export function ubicaciones(a: DatosAlmacen, inv: Pick<DatosInventario, 'confiabilidad' | 'leido'>): Ubicacion[] {
  const lotes = (a.lotes ?? []).filter((l) => l.kg > 0), control = new Map((inv.confiabilidad?.silos ?? []).map((s) => [s.silo_id, s])), ahora = Date.parse(inv.leido);
  const medidas = new Map((a.medidas ?? []).map((m) => [m.lote_id, m]));
  // El conteo y quien lo hizo se leen de dos lados: se juntan por silo y hora.
  const quien = (id: string, en: string) => { const x = a.controles?.get(id)?.find((q) => Date.parse(q.en) === Date.parse(en)); return { en: x?.medido ?? en, ...(x?.aproximado ? { tipo: 'a la vista' } : {}), responsable: x?.responsable ?? null, metodo: x?.metodo ?? null }; };
  const armar = (id: string, codigo: string, nombre: string, sector: Sector, ls: LoteStock[], x: { capacidad?: number | null; virtual?: boolean } = {}): Ubicacion => {
    const kg = suma(ls.map((l) => l.kg)), cap = x.capacidad ?? null, m = new Map<EstadoCalidad, number>(), c = control.get(id);
    for (const l of ls) { const e = estadoCalidad(l, a.calidad?.analisis); m.set(e, (m.get(e) ?? 0) + l.kg); }
    const fisico = c?.contado_en && num(c.fisico_kg) !== null ? { en: c.contado_en, kg: Number(c.fisico_kg), dias: Math.max(0, Math.floor((ahora - Date.parse(c.contado_en)) / DIA)), que: c.control === 'cierre' ? 'Declarado vacío' : 'Conteo' } : null;
    const prueba = sector === 'naves' ? deLotes(ls, medidas, a.medidas !== undefined && a.medidas !== null, inv.leido, a.detalle?.kardex) : { e: evidencia(fisico && ({ kg: fisico.kg, tipo: c!.control ?? 'conteo', libros: num(c!.libros_kg), ...quien(id, fisico.en) } satisfies Control), a.movimientos ? a.movimientos.filter((q) => q.lugar === id) : null, inv.leido), kg: null };
    return { id, codigo, nombre, sector, virtual: !!x.virtual, capacidad: cap, kg, pct: cap ? (kg / cap) * 100 : null, libre: cap === null ? null : Math.max(0, cap - kg), exceso: cap === null ? 0 : Math.max(0, kg - cap), lotes: [...ls].sort((p, q) => p.fecha.localeCompare(q.fecha) || p.codigo.localeCompare(q.codigo)), productos: [...new Set(ls.map((l) => l.producto))].sort((p, q) => p.localeCompare(q, 'es')), estados: [...m].map(([estado, v]) => ({ estado, kg: v })), fisico, evidencia: prueba.e, cubierto: prueba.kg ?? (prueba.e.valida ? kg : 0), ...('medidos' in prueba && prueba.medidos ? { medidos: prueba.medidos } : {}) };
  };
  const sectorDe = (s: Sitio, ls: LoteStock[]): Sector => (s.harina ? 'harina' : s.virtual ? 'otros' : ls.some((l) => l.clase === 'aditivo') ? 'ingredientes' : ls.some((l) => l.clase === 'subproducto') || /descarte/i.test(s.producto ?? '') ? 'otros' : s.tipo === 'almacen' ? 'ingredientes' : 'materia');
  const enSitio = a.sitios.map((s) => { const ls = lotes.filter((l) => l.silo_id === s.id); return armar(s.id, s.codigo, s.nombre ?? s.codigo, sectorDe(s, ls), ls, { capacidad: s.capacidad, virtual: s.virtual }); });
  const conocidos = new Set(a.sitios.map((s) => s.id)), sueltos = lotes.filter((l) => !l.silo_id || !conocidos.has(l.silo_id)), naves = [...new Set(sueltos.map((l) => l.nave ?? ''))].sort((p, q) => (p ? 0 : 1) - (q ? 0 : 1) || p.localeCompare(q, 'es', { numeric: true }));
  return [...enSitio, ...naves.map((n) => armar(`nave-${n || 'sin'}`, n || 'Sin ubicación', n ? 'Producto en sacos' : 'Lotes sin nave anotada', 'naves', sueltos.filter((l) => (l.nave ?? '') === n)))];
}
export const totalKg = (us: Ubicacion[]) => suma(us.map((u) => u.kg));
/** El último control y si vale hoy. Uno que ya no vale se ve con su fecha, pero no lleva kilos al Excel. */
export function textoEvidencia(u: Pick<Ubicacion, 'evidencia' | 'kg'>): string {
  const { control: c, estado, posteriores: n } = u.evidencia;
  if (!c) return EVIDENCIA[estado];
  const dia = Number.isFinite(Date.parse(c.en)) ? `el ${fechaBo(c.en)}` : 'sin una fecha válida', que = c.tipo === 'cierre' ? `Se declaró vacío ${dia}` : `${EVIDENCIA[estado]}: ${cifra(c.kg, 'kg')} ${dia}`;
  return `${que}${n ? `; después hubo ${n} ${n === 1 ? 'movimiento' : 'movimientos'}` : ''}`;
}
const medido = (u: Ubicacion): CeldaTabla => ({ t: textoEvidencia(u), v: u.evidencia.valida ? Math.round(u.evidencia.control!.kg) : null, tono: u.evidencia.valida ? undefined : 'atencion' });
export function tablaUbicaciones(us: Ubicacion[]): Tabla {
  return {
    id: 'ubicaciones', titulo: 'Qué hay en cada ubicación', nota: 'Un esquema por sectores: el ERP no tiene coordenadas. Una ubicación virtual junta lo que está en big bags por la planta: se cuenta una sola vez, donde esté la bolsa. Un almacén con capacidad cargada en cientos de toneladas es un tope del catálogo, no una medición.',
    columnas: [{ t: 'Ubicación' }, { t: 'Sector' }, { t: 'Producto' }, { t: 'Lotes', der: true }, { t: 'En libros', der: true }, { t: 'Último control físico', der: true }, { t: 'Capacidad nominal', der: true }, { t: 'Espacio en libros', der: true }, { t: 'Sobre su capacidad', der: true }, { t: 'Calidad' }], vacio: 'No se pudieron leer las ubicaciones.', enlace: { t: 'Abrir silos', href: '/produccion/silos' },
    filas: us.map((u) => [{ t: u.codigo }, { t: `${SECTOR[u.sector]}${u.virtual ? ', virtual' : ''}` }, { t: u.productos.join(', ') || 'Sin saldo' }, { t: String(u.lotes.length), v: u.lotes.length }, kgCelda(u.kg), medido(u), u.capacidad === null ? { t: 'Sin cargar', v: null } : kgCelda(u.capacidad), u.libre === null ? { t: 'Sin base', v: null } : kgCelda(u.libre), { ...kgCelda(u.exceso), tono: u.exceso > 0 ? 'alerta' : undefined },
      { t: u.estados.map((e) => `${ESTADO_CALIDAD[e.estado]} ${cifra(e.kg, 'kg')}`).join('. ') || '—', tono: u.estados.some((e) => e.estado !== 'liberado') ? 'atencion' : undefined }]),
  };
}

/** Los seis saldos que pidió separar Gerencia (26/12). Cada columna es otra pregunta: no se suman ni se reemplazan. */
export interface Saldos { grupo: string; contable: number; fisico: { kg: number; de: string; completo: boolean } | null; estimado: number | null; reservado: number | null; calidad: number; detenido: number; disponible: number | null; que: string }
export function saldos(a: DatosAlmacen, inv: DatosInventario, curso: EnCurso | null): Saldos[] {
  const us = ubicaciones(a, inv), r: Saldos[] = [], contar = (xs: Ubicacion[]): Saldos['fisico'] => { const con = xs.filter((u) => u.evidencia.valida), viejo = con.map((u) => u.evidencia.control!.en).sort()[0]; return con.length ? { kg: suma(con.map((u) => u.evidencia.control!.kg)), completo: con.length === xs.filter((u) => u.kg > 0).length, de: `${con.length} de ${xs.length} ${xs.length === 1 ? 'ubicación' : 'ubicaciones'}, desde el ${fechaBo(viejo)}` } : null; };
  const espera = (ls: LoteStock[]) => suma(ls.filter((l) => l.estado === 'en_produccion' || l.estado === 'en_analisis').map((l) => l.kg)), parado = (ls: LoteStock[]) => suma(ls.filter((l) => ['retenido', 'rechazado', 'en_reproceso'].includes(l.estado)).map((l) => l.kg)), libre = (ls: LoteStock[]) => suma(ls.filter((l) => l.estado === 'liberado').map((l) => l.kg));
  const lotes = (a.lotes ?? []).filter((l) => l.kg > 0.05), granel = lotes.filter((l) => l.clase === 'terminado' && l.presentacion === 'granel'), harina = us.filter((u) => u.sector === 'harina');
  if (granel.length || harina.length) { const kg = suma(granel.map((l) => l.kg)), ex = (inv.existencias ?? []).filter((e) => e.presentacion === 'granel'); r.push({ grupo: 'Producto terminado a granel', contable: kg, fisico: contar(harina), estimado: curso ? kg + curso.kg : null, reservado: inv.existencias && suma(ex.map((e) => Number(e.reservado_kg))), calidad: espera(granel), detenido: parado(granel), disponible: null, que: `${cifra(libre(granel), 'kg')} liberados que primero hay que envasar` }); }
  if (inv.existencias && inv.compromisos) for (const d of disponibles(inv.existencias, inv.compromisos, inv.bases, inv.nombres)) {
    const ex = inv.existencias.filter((e) => (inv.bases.get(e.producto_id) ?? e.producto_id) === d.base && e.presentacion !== 'granel'), en = (f: (e: (typeof ex)[number]) => boolean) => suma(ex.filter(f).map((e) => Number(e.retenido_kg))), esp = (e: (typeof ex)[number]) => e.impedimento === 'En análisis' || e.impedimento === 'En producción';
    if (ex.length) r.push({ grupo: `${d.producto} en sacos`, contable: suma(ex.map((e) => Number(e.fisico_kg) - Number(e.en_carga_kg))), fisico: null, estimado: null, reservado: suma(ex.map((e) => Number(e.reservado_kg))), calidad: en(esp), detenido: en((e) => !esp(e)), disponible: d.libre, que: 'Libre para ventas nuevas' });
  }
  for (const [f, sector] of [['materia_prima', 'materia'], ['aditivo', 'ingredientes'], ['subproducto', 'otros']] as const) { const ls = lotes.filter((l) => l.clase === f); if (ls.length) r.push({ grupo: FAMILIA[f], contable: suma(ls.map((l) => l.kg)), fisico: contar(us.filter((u) => u.sector === sector && u.lotes.length)), estimado: null, reservado: null, calidad: espera(ls), detenido: parado(ls), disponible: libre(ls), que: f === 'subproducto' ? 'Liberado' : 'Liberado para la planta' }); }
  return r;
}
export function tablaSaldos(xs: Saldos[], curso: EnCurso | null): Tabla {
  const nada: CeldaTabla = { t: 'No aplica', v: null };
  return {
    id: 'saldos', titulo: 'Seis saldos distintos', nota: `Contable es lo que dicen los libros. Físico, lo que se contó y no se movió después; un vacío declarado no es un conteo. Estimado, los libros más lo que hizo el turno abierto según sus horas de marcha${curso ? ` desde las ${fechaHoraBo(curso.desde).slice(11)}` : ''}. Reservado tiene un lote apartado. Pendiente de Calidad espera un dictamen. Disponible se puede usar hoy. No se suman entre sí.`,
    columnas: [{ t: 'Grupo' }, { t: 'Contable', der: true }, { t: 'Físico contado', der: true }, { t: 'Estimado', der: true }, { t: 'Reservado', der: true }, { t: 'Pendiente de Calidad', der: true }, { t: 'Detenido por Calidad', der: true }, { t: 'Disponible', der: true }, { t: 'Qué es lo disponible' }], vacio: 'No se pudieron leer los saldos.', enlace: { t: 'Abrir existencias', href: '/existencias' },
    filas: xs.map((x) => [{ t: x.grupo }, kgCelda(x.contable), x.fisico ? { t: `${kgCelda(x.fisico.kg).t}, ${x.fisico.de}`, v: Math.round(x.fisico.kg), tono: x.fisico.completo ? undefined : 'atencion' } : { t: 'Sin medición vigente', v: null, tono: 'atencion' }, x.estimado === null ? nada : kgCelda(x.estimado), x.reservado === null ? nada : kgCelda(x.reservado), kgCelda(x.calidad), { ...kgCelda(x.detenido), tono: x.detenido > 0 ? 'alerta' : undefined }, x.disponible === null ? nada : kgCelda(x.disponible), { t: x.que }]),
  };
}

const edad = (f: string, hoy: string) => Math.max(0, Math.round((Date.parse(hoy) - Date.parse(f)) / DIA));
/** Producto terminado, lote por lote, con su edad y su vencimiento. */
export function tablaTerminados(a: DatosAlmacen, inv: DatosInventario, hoy: string): Tabla {
  const sitio = new Map(a.sitios.map((s) => [s.id, s.codigo])), ex = new Map((inv.existencias ?? []).map((e) => [e.lote_id, e])), donde = (l: LoteStock) => (l.silo_id && sitio.get(l.silo_id)) || l.nave || 'Sin ubicación';
  const ls = (a.lotes ?? []).filter((l) => l.clase === 'terminado' && l.kg > 0.05);
  const orden = [...ls].sort((p, q) => (p.vence ?? '9').localeCompare(q.vence ?? '9') || p.fecha.localeCompare(q.fecha) || p.codigo.localeCompare(q.codigo));
  return {
    id: 'terminados', titulo: `Producto terminado, lote por lote: ${ls.length} lotes, ${cifra(suma(ls.map((l) => l.kg)), 'kg')}`, nota: 'Primero lo que vence antes. Sin reserva no quiere decir libre: puede tener un pedido asignado; vea Compromisos. Si el lote no tiene fecha de vencimiento, no se supone.',
    columnas: [{ t: 'Lote' }, { t: 'Producto' }, { t: 'Presentación' }, { t: 'Ubicación' }, { t: 'Sacos', der: true }, { t: 'Kilos', der: true }, { t: 'Calidad' }, { t: 'Sin reserva', der: true }, { t: 'Edad', der: true }, { t: 'Vence' }], vacio: a.lotes ? 'Ningún lote con saldo.' : 'No se pudieron leer los lotes.', enlace: { t: 'Abrir lotes', href: '/lotes' },
    filas: orden.map((l) => { const d = edad(l.fecha, hoy), v = l.vence ? Math.round((Date.parse(l.vence) - Date.parse(hoy)) / DIA) : null, e = ex.get(l.id); return [{ t: l.codigo, enlace: `/lotes/${l.id}` }, { t: l.producto }, { t: nombrePresentacion(l.presentacion) }, { t: donde(l), tono: donde(l) === 'Sin ubicación' ? 'atencion' as const : undefined }, l.presentacion === 'granel' || !l.unidades ? { t: '—', v: null } : { t: l.unidades.toLocaleString('es-BO'), v: l.unidades }, kgCelda(l.kg), celdaCalidad(estadoCalidad(l, a.calidad?.analisis)), e ? kgCelda(e.disponible_kg) : { t: 'Sin dato', v: null }, { t: cifra(d, 'días'), v: d }, l.vence ? { t: `${fechaBo(l.vence)}${v! < 0 ? ', vencido' : v! <= 30 ? `, en ${cifra(v!, 'días')}` : ''}`, tono: v! < 0 ? 'alerta' as const : v! <= 30 ? 'atencion' as const : undefined } : { t: 'Sin fecha' }]; }),
  };
}

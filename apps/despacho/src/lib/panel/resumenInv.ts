/**
 * Panel gerencial · Resumen de Inventarios y Calidad (01.03-A). Una sola instantánea con lo que muestran sus seis detalles, el Excel y el PDF: así ninguna cifra sale de otro universo.
 * Las fórmulas están en reglasInv.ts. Todo en kilos con sus decimales; la pantalla elige kilos o toneladas. No registra, libera, reserva, cuenta ni ajusta.
 * El servidor no la arma para quien cuenta a ciegas ni cuando no se sabe si hay un conteo abierto.
 */
import { fechaBo, fechaHoraBo } from '../fechas.ts';
import type { Compromiso, Existencia } from '../existencias.ts';
import { PRESENTACIONES, nombrePresentacion } from '../lotes.ts';
import { TIPOS_MOVIMIENTO } from '../lotesProducidos.ts';
import { familia, textoEvidencia, ubicaciones, type DatosAlmacen, type LoteStock, type Sector, type Ubicacion } from './almacen.ts';
import { ritmoHarina } from './capacidad.ts';
import type { CierrePendiente } from './cierres.ts';
import { saldosOcultos } from './inventario.ts';
import { kgExacto, num, suma, type Fuente } from './modelo.ts';
export { porValidar } from './repartoPT.ts';
import { claveDe, cuotasPendientes, kgDe, porValidar, repartir } from './repartoPT.ts';
import { EVIDENCIA, PORCION, PRECEDENCIA, VIGENCIA_DIAS, alcance, brechas, cobertura, compraDe, comprometidoPara, contraNominal, cuadre, desfase, diferenciaDe, espacio, espacioFisico, fechasParejas, hasta, limpio, margen, necesidad, pendientesDe, porciones, proyectarInsumo, rangoLibre, ritmoInsumo, valuar, vigente, type Alcance, type Cobertura, type Compra, type Costo, type EstadoEvidencia, type Parte, type Pendientes, type Porcion, type Previsto, type Proyeccion, type Ritmo, type Valuado } from './reglasInv.ts';
import type { DatosPanel } from './vistas.ts';
import type { EnCurso, SinMarcha } from './enCurso.ts';

/** Los dos terminados que Gerencia sigue por separado. El nombre sale de la línea que los produce, no de adivinar por el texto del producto. */
export const NOMBRE_LINEA: Record<string, string> = { harina: 'Harina integral de soya extrusada', leche: 'Soya en grano para leche' };
/** Corte que fijó Gerencia para el inventario físico general. Es una fecha de referencia: esta pantalla no abre el conteo. */
export const CORTE_PREVISTO = '2026-12-28T15:00:00-04:00';

export type Grupo = 'materia_prima' | 'aditivo' | 'subproducto' | 'terminado' | 'otro';
export const GRUPO: Record<Grupo, string> = { materia_prima: 'Materias primas', aditivo: 'Ingredientes', subproducto: 'Subproductos y descartes', terminado: 'Productos terminados', otro: 'Por clasificar' };
const GRUPOS = Object.keys(GRUPO) as Grupo[];
/** La categoría la define el catálogo vigente. Si el lote dice otra cosa, o el catálogo no dice nada, queda por clasificar: no se elige una de las dos (R22). */
export const grupoDe = (l: Pick<LoteStock, 'clase' | 'material'>): Grupo => { const f = familia(l); return f === 'en_proceso' || (l.material !== undefined && l.material !== l.clase) ? 'otro' : f; };

/** Lo que se midió de un grupo de lotes y sigue vigente. Es un solo criterio para el Resumen, la Composición y el Abastecimiento: una medición parcial respalda sus propios kilos y ninguno más. */
export interface Medido { estado: 'sin' | 'parte' | 'todo'; /** Peso medido. null: nada vigente. */ fisico: number | null; /** Lo que decían los libros de eso mismo al medir: la diferencia es solo sobre esto. */ base: number; /** Kilos en libros de hoy con respaldo. */ cubre: number; /** Kilos suyos en un silo medido que también guarda otra cosa: el silo está comprobado, pero ese peso no se reparte. */ junto: number; /** Todos los kilos en libros del grupo. */ kg: number; diferencia: { kg: number; pct: number | null } | null; fecha: string | null; /** Ubicaciones medidas enteras, y de cuántas. */ enteras: number; donde: number }
export interface FilaGrupo { grupo: Grupo; nombre: string; kg: number; pct: number | null; lotes: number; /** Peso contado que sigue vigente. null: no hay. */ fisico: number | null; /** Kilos en libros de lo que se contó: la diferencia es solo sobre esto. */ base: number; diferencia: { kg: number; pct: number | null } | null; calidad: number; metodo: string; fecha: string | null; medido: Medido }
export interface PresentacionVista { presentacion: string; kg: number; lotes: number; /** null: a granel o sin unidades anotadas. */ unidades: number | null; unidad: string; /** Peso nominal de cada bulto. */ nominal: number | null; /** Libros menos unidades por nominal. */ diferencia: number | null }
export interface ClaseVista { clase: string; /** Hay clases en el catálogo y este lote no dice cuál. */ falta: boolean; kg: number; restringido: number; presentaciones: PresentacionVista[] }
export interface ProductoVista { id: string; grupo: Grupo; nombre: string; /** Nombre del catálogo, si se muestra otro. */ catalogo: string | null; kg: number; /** Parte del inventario. */ pct: number | null; restringido: number; porEstado: Partial<Record<Porcion, number>>; /** Liberado sin ningún análisis propio. null: no se leyeron. */ sinAnalisis: number | null; presentaciones: PresentacionVista[]; clases: ClaseVista[]; lotes: string[]; medido: Medido }
export interface MovVista { en: string; que: string; kg: number; corrige: boolean }
/** Todo lo de un lote, para abrirlo desde cualquier parte con el mismo corte. */
export interface FichaLote {
  id: string; codigo: string; producto_id: string; producto: string; grupo: Grupo; clase: string; presentacion: string; unidades: number | null; unidad: string; nominal: number | null; diferencia: number | null; kg: number; donde: string; posicion: string; fecha: string; vence: string | null;
  estado: string; causas: string[]; restringido: number; origen: string; recepciones: { fecha: string; proveedor: string; guia: string | null; neto: number | null; control: boolean }[] | null;
  analisis: string; hayAnalisis: boolean | null; cubre: string; decision: { estado: string; en: string; quien: string; motivo: string | null } | null; ultimaEntrada: string | null;
  fisico: number | null; prueba: string; diferenciaFisica: { kg: number; pct: number | null } | null; movimientos: MovVista[] | null; /** Saldo menos la suma de sus movimientos. */ cuadre: number | null; costo: (Costo & { de: string }) | null; reservado: number | null;
}
/** Aptitud para producir. Lo utilizable según libros no alcanza: hace falta un uso autorizado y un dictamen de ese lote. */
export interface Aptitud { /** false: no se pudo leer algo de lo que hace falta para saberlo. No quiere decir que no haya nada confirmado. */ comprobado: boolean; /** Kilos con uso autorizado y dictamen, sin lo comprometido. */ confirmado: number; porValidar: number; /** Qué falta, con sus kilos. */ motivos: { que: string; kg: number }[] }
/** Cuánto alcanza si los días sin registro tuvieron un consumo como los demás. */
export interface Prudente { diario: number; dias: number; faltante: string | null }
export interface Insumo {
  aptitud: Aptitud; /** Las mismas cuentas solo con lo confirmado para producir. null: todo lo utilizable está confirmado, o no se pudo comprobar. */ firme: ConDias | null; /** null: ningún día quedó sin registro. */ prudente: Prudente | null;
  id: string; nombre: string; grupo: Grupo; /** Líneas para las que está autorizado, según su configuración. */ usos: string[]; /** Líneas que lo consumieron en el período, neto de anulaciones: lo anotado y anulado no es un uso. */ usado: string[]; sitios: string[]; proveedores: string[]; kg: number; restringido: number; /** Prometido a ventas: producir no puede usarlo. null: no se pudo leer y no está descontado. */ comprometido: Comprometido | null; /** Libros menos lo restringido y lo comprometido, cada kilo una vez. */ utilizable: number; medido: Medido;
  ritmo: Ritmo | null; historico: Alcance; /** Las tres fechas al ritmo registrado. */ fechas: Proyeccion | null; plan: Proyeccion | null; /** Por qué no hay autonomía según el plan. */ sinPlan: string | null; seguridad: number | null; /** Cuándo tiene que estar en planta, según el plan o, sin plan, según el ritmo. */ compra: Compra | null; /** Arribos anotados para después de hoy. El ERP no guarda si están confirmados: se muestran y no se cuentan solos. */ programados: { fecha: string; kg: number }[]; /** Kilos programados para hoy o antes que no figuran recibidos. */ atrasado: number;
}
export type Comprometido = ReturnType<typeof comprometidoPara>;
export interface ValorVista { /** false: su cargo no ve costos. */ acceso: boolean; leido: boolean; total: Valuado | null; filas: { producto: string; grupo: string; kg: number; conLote: number; conReferencia: number; pendiente: number; importes: Valuado['importes']; deLote: string; deReferencia: string }[] }
export interface LoteVista { id: string; codigo: string; producto: string; kg: number; estado: string; restringido: boolean; vence: string | null }
export interface PosicionVista {
  id: string; codigo: string; nombre: string; sector: Sector; grupos: Grupo[]; virtual: boolean; sinUbicar: boolean; kg: number; productos: string; evidencia: EstadoEvidencia; prueba: string; motivo: string | null; responsable: string | null; metodo: string | null; posteriores: number | null; /** Kilos en libros con medición vigente. */ cubierto: number; verificada: boolean; fisico: number | null; /** El físico y la diferencia son solo de los lotes contados: el resto sigue sin comprobar. */ enParte: boolean; diferencia: { kg: number; pct: number | null } | null; restringido: number;
  capacidad: number | null; accion: string; lotes: LoteVista[]; enlace: string | null;
}
export interface SiloVista { codigo: string; kg: number | null; nominal: number | null; /** null: nadie la comprobó. */ util: number | null; /** Lugar que de verdad se puede usar. */ utilizable: number | null; libre: number | null; exceso: number; pct: number | null; fisico: number | null; prueba: string; compatible: string | null; restringido: number; accion: string }
/** Lo que un producto no puede confirmar, quién lo resuelve y cuántos kilos explica. */
export interface Limite { que: string; quien: string; /** Kilos que explica. null: no se pudo medir. */ kg: number | null }
/** De dónde sale la fecha de una entrega. Manda el cronograma vigente; el vencimiento contractual vale solo si el pedido no tiene cronograma. */
export type Segun = 'cronograma' | 'sin-fecha' | 'contrato' | 'nota' | 'sin-leer';
export const SEGUN: Record<Segun, string> = { cronograma: 'Cronograma', 'sin-fecha': 'Sin fecha en el cronograma', contrato: 'Sin cronograma: vale el contrato', nota: 'Fecha de la nota de venta', 'sin-leer': 'No se pudo leer el cronograma' };
/** Una entrega de un pedido. Los kilos se reparten sin repetir: reserva con respaldo, listo, por envasar, espera dictamen y por producir suman lo que se debe. */
export interface EntregaVista { /** null: el pedido debe más de lo que dice su cronograma. */ fecha: string | null; /** Número en el cronograma. null: el pedido entero. */ numero: number | null; carga: string | null; segun: Segun; kg: number; reserva: number; /** Reserva sobre un lote que hoy no se puede entregar: está dentro de lo que espera o de lo que hay que producir. */ riesgo: number; listo: number; envasar: number; espera: number; producir: number; lotes: { lote: string; kg: number; que: 'listo' | 'granel' | 'espera' }[] }
export interface PedidoVista {
  id: string; /** Producto base, vacío si el pedido no lo dice, y clase que pide. */ base: string; /** El del catálogo, con su clase exacta. */ producto_id: string | null; clase: string; venta: string; cliente: string | null; producto: string; presentacion: string | null; /** Código de la presentación. */ formato: string | null; /** Primera entrega pendiente. */ fecha: string; vencida: boolean; enlace: string | null; /** Qué falta definir en el pedido. */ porValidar: string[];
  demanda: number; reserva: number; riesgo: number; /** Sacos asignados sin reserva formal. */ asignado: number; /** Vendido a granel y liberado: no hay que envasarlo. */ directo: number; envasar: number; espera: number; producir: number; conLiberado: number;
  entregas: EntregaVista[]; cargado: number; contrato: number | null; /** Vencimiento contractual: referencia aparte de las entregas. */ final: string | null; referencia: string | null; destino: string | null; encargado: string | null; prioridad: string; /** El reparto del módulo de existencias, para decir si difiere. */ modulo: { listo: number; espera: number; producir: number };
}
export interface ClaseVenta { base: string; producto: string; clase: string; sacos: number; restringido: number; reserva: number; asignado: number; sinAsignar: number; /** Por clase; los mínimos y máximos de dos clases no se suman. */ libre: { min: number; max: number }; demanda: number; envasar: number; espera: number; producir: number; primera: string | null }
export interface ProductoVenta { base: string; producto: string; sacos: number; restringido: number; carga: number; reserva: number; asignado: number; condicionado: number; libre: { min: number; max: number }; /** Por qué el libre no se puede confirmar. */ dudas: Limite[]; enRiesgo: number }
export interface Escenario { ventas: number; kg: number; primera: string | null; vencidas: number; proxima: string | null }
export interface HorizonteVenta { dias: number; ventas: number; demanda: number; conLiberado: Escenario; condicionado: Escenario }
export interface Ventas { productos: ProductoVenta[]; clases: ClaseVenta[]; total: Omit<ProductoVenta, 'base' | 'producto' | 'dudas'>; /** Lo que se debe y no tiene fecha. */ sinCalendario: number; granel: { liberado: number; pendiente: number; asignado: number }; pedidos: PedidoVista[]; demanda: number; cubierto: number; brecha: { conLiberado: number; condicionado: number }; incompatible: { conLiberado: number; condicionado: number }; horizontes: HorizonteVenta[]; conLiberado: Escenario; condicionado: Escenario }
export type Paso = 'listo' | 'pendiente' | 'sin-comprobar' | 'no-aplica';
export const PASO: Record<Paso, string> = { listo: 'Listo', pendiente: 'Pendiente', 'sin-comprobar': 'Pendiente de confirmar', 'no-aplica': 'No aplica' };
export interface Comprobacion { quien: string; que: string; hoy: string; estado: Paso; enlace?: string }
export interface Respaldado { que: string; conformes: number | null; de: number | null; nota: string }
export interface AdicionVista { lote: string; id: string; en: string; kg: number; anulada: { en: string; kg: number } | null; vigente: number; que: string }
/** Los libros por tres caminos: lotes, categorías y movimientos. */
export interface Conciliacion { positivos: number; negativos: { lotes: number; kg: number }; /** Total menos categorías. */ categorias: number; /** Total menos ubicaciones. */ ubicaciones: number; /** Total menos movimientos. null: no se leyeron. */ movimientos: number | null; descuadrados: string[]; decimales: number }
export interface VistaInv {
  hoy: string; leido: string; corte: string; /** Segundos entre la primera y la última lectura. */ desfase: number; fuentes: Fuente[]; pendientes: string[];
  total: number; lotes: number; negativos: number | null; conciliacion: Conciliacion; grupos: FilaGrupo[]; productos: ProductoVista[]; fichas: FichaLote[]; insumos: Insumo[] | null; valor: ValorVista | null; aparte: { que: string; hoy: string }[]; posiciones: PosicionVista[]; cobertura: Cobertura; vigencia: number;
  terminado: { total: number; granel: number; envasado: number; liberado: number; pendiente: number; unidades: { presentacion: string; unidades: number; kg: number }[] };
  calidad: { total: number; terminado: number; /** Liberado sin ningún análisis propio. null: no se leyeron. */ sinAnalisis: number | null; matriz: { grupo: Grupo; nombre: string; porEstado: Partial<Record<Porcion, number>>; restringido: number }[]; lotes: (LoteVista & { donde: string; grupo: string; motivos: string[]; analisis: string; amparo: string })[]; bloqueos: { que: string; hoy: string; tono: 'bien' | 'atencion' | 'alerta'; nota: string }[]; adiciones: AdicionVista[] | null };
  silos: { lista: SiloVista[]; contable: number; nominal: number; /** Solo en silos que sirven para esa harina. */ libre: number; positivo: number; exceso: number; neto: number; utilizable: number | null; limite: string[]; curso: EnCurso | null; sinBase: SinMarcha | null; nominalHora: number | null; factor: number | null; maquinas: { nombre: string; nominal: number }[]; provisional: boolean } | null;
  ventas: Ventas | null; pasos: Pendientes | null; previsto: string | null; abierto: string | null; checklist: Comprobacion[]; respaldo: Respaldado[];
}

const DIA = 86_400_000, dentro = (e: string | null) => e === 'En análisis' || e === 'En producción';
const RESTRINGE = (p: Porcion) => p !== 'liberado';

export function calidadDe(l: LoteStock, d: DatosPanel): Parte[] {
  const c = d.almacen?.calidad, an = c?.analisis; return porciones({ estado: l.estado, kg: l.kg, vence: l.vence }, { hoy: d.hoy, conAnalisis: an ? !!an.get(l.id)?.n : null, retenido: suma((c?.retenciones ?? []).filter((r) => r.lote_id === l.id).map((r) => Number(r.pendiente_kg))) });
}
export const restringidoDe = (ps: Parte[]) => suma(ps.filter((p) => RESTRINGE(p.estado)).map((p) => p.kg));

/** Qué hacer con una ubicación, según lo que se sabe de ella. */
function accionDe(u: Ubicacion): string {
  if (!u.kg) return u.evidencia.valida ? 'Nada: se comprobó vacía' : 'Comprobar que esté vacía';
  if (u.codigo === 'Sin ubicación') return 'Anotar en qué nave está cada lote y contarlo';
  if (u.virtual) return 'Contar los big bags donde estén y anotarlos una sola vez';
  if (u.evidencia.valida) return 'Nada: la medición sigue vigente';
  return u.sector === 'naves' ? 'Contar por lote, clase y estado' : u.sector === 'harina' ? 'Medir el nivel y el espacio de descarga' : 'Medir y comparar con las recepciones y las salidas';
}
/** Cada medición vigente con los lotes que respalda. En una nave es por lote; en un silo es de todo el silo, y no se reparte entre productos porque sería inventarlo. */
const medicionesDe = (us: Ubicacion[]) => us.flatMap((u) => (u.medidos ? u.medidos.map((m) => ({ lotes: [m.id], kg: m.kg, libros: m.libros, cubre: u.lotes.find((l) => l.id === m.id)?.kg ?? 0, en: m.en })) : u.evidencia.valida && u.lotes.length ? [{ lotes: u.lotes.map((l) => l.id), kg: u.evidencia.control!.kg, libros: u.evidencia.control!.libros ?? u.kg, cubre: u.kg, en: u.evidencia.control!.en }] : []));
function medidoDe(us: Ubicacion[], suyos: LoteStock[]): Medido {
  const ids = new Set(suyos.map((l) => l.id)), todas = medicionesDe(us), hay = todas.filter((m) => m.lotes.every((x) => ids.has(x))), mixtas = new Set(todas.filter((m) => !m.lotes.every((x) => ids.has(x))).flatMap((m) => m.lotes)), donde = us.filter((u) => u.lotes.some((l) => ids.has(l.id))), kg = limpio(suma(suyos.map((l) => l.kg))), cubre = limpio(suma(hay.map((m) => m.cubre))), base = limpio(suma(hay.map((m) => m.libros))), fisico = hay.length ? limpio(suma(hay.map((m) => m.kg))) : null;
  return { estado: !hay.length ? 'sin' : cubre >= kg ? 'todo' : 'parte', fisico, base, cubre, junto: limpio(suma(suyos.filter((l) => mixtas.has(l.id)).map((l) => l.kg))), kg, diferencia: diferenciaDe(fisico, base), fecha: hay.map((m) => m.en).sort()[0] ?? null, enteras: donde.filter((u) => u.evidencia.valida).length, donde: donde.length };
}
/** La misma frase en las tres vistas. */
export const textoMedido = (m: Medido, kg: (x: number) => string): string => (m.estado === 'sin' ? (m.junto > 0 ? `Silo medido con otro producto: ${kg(m.junto)} sin peso propio` : 'Sin medición vigente') : m.estado === 'todo' ? `Medido: ${kg(m.fisico!)}` : `Medido en parte: ${kg(m.fisico!)}, respalda ${kg(m.cubre)} de ${kg(m.kg)}`);

/** Lo comprobado de la planta, dicho igual en todas partes: lo completo y lo que está solo en parte. */
export const textoCobertura = (v: Pick<VistaInv, 'cobertura' | 'posiciones'>): string => { const parte = v.posiciones.filter((p) => p.kg > 0 && p.enParte).length; return `${v.cobertura.verificadas} de ${v.cobertura.universo} ${v.cobertura.universo === 1 ? 'ubicación completa' : 'ubicaciones completas'}${parte ? ` y ${parte} en parte` : ''}`; };

function posicionesDe(us: Ubicacion[], d: DatosPanel): PosicionVista[] {
  return us.map((u) => {
    const c = u.evidencia.valida ? u.evidencia.control : null, ultimo = u.evidencia.control, m = medidoDe([u], u.lotes), sin = u.codigo === 'Sin ubicación';
    return { id: u.id, codigo: u.codigo, nombre: u.nombre, sector: u.sector, grupos: [...new Set(u.lotes.map(grupoDe))], virtual: u.virtual, sinUbicar: sin, kg: u.kg, productos: u.productos.join(', '), evidencia: u.evidencia.estado, prueba: textoEvidencia(u), motivo: u.evidencia.motivo, responsable: ultimo?.responsable ?? null, metodo: ultimo?.metodo ?? null, posteriores: u.evidencia.posteriores, cubierto: u.cubierto, verificada: u.evidencia.valida, fisico: u.lotes.length ? m.fisico : c ? c.kg : null, enParte: m.estado === 'parte', diferencia: u.lotes.length ? m.diferencia : diferenciaDe(c ? c.kg : null, c?.libros ?? 0), restringido: suma(u.lotes.map((l) => restringidoDe(calidadDe(l, d)))),
      capacidad: u.capacidad, accion: accionDe(u), enlace: u.sector === 'naves' ? null : '/produccion/silos', lotes: u.lotes.map((l): LoteVista => { const ps = calidadDe(l, d); return { id: l.id, codigo: l.codigo, producto: l.producto, kg: l.kg, estado: ps.map((p) => PORCION[p.estado]).join(' y '), restringido: restringidoDe(ps) > 0, vence: l.vence }; }) };
  });
}
function gruposDe(ls: LoteStock[], us: Ubicacion[], d: DatosPanel, total: number): FilaGrupo[] {
  return GRUPOS.flatMap((g): FilaGrupo[] => {
    const suyos = ls.filter((l) => grupoDe(l) === g); if (!suyos.length) return [];
    const kg = suma(suyos.map((l) => l.kg)), m = medidoDe(us, suyos);
    return [{ grupo: g, nombre: GRUPO[g], kg, pct: total > 0 ? (kg / total) * 100 : null, lotes: suyos.length, fisico: m.fisico, base: m.base, diferencia: m.diferencia, calidad: suma(suyos.map((l) => restringidoDe(calidadDe(l, d)))), metodo: m.estado === 'sin' ? (m.junto > 0 ? 'Silo medido con otra categoría' : 'Sin medición vigente') : `${m.estado === 'todo' ? EVIDENCIA.medido : EVIDENCIA.parcial}, ${m.enteras} de ${m.donde} ubicaciones completas`, fecha: m.fecha, medido: m }];
  });
}

/** Los terminados que Gerencia sigue por separado, con el nombre que les dio. */
const propiosDe = (d: DatosPanel) => new Map((d.almacen?.detalle?.lineas ?? []).flatMap((l) => (l.producto_id && l.codigo && NOMBRE_LINEA[l.codigo] ? [[l.producto_id, NOMBRE_LINEA[l.codigo]!] as const] : [])));
const fechaMin = (xs: (string | null)[]) => xs.flatMap((x) => x ?? []).sort()[0] ?? null;
/** Cuenta por entrega, no por contrato: un pedido con varias fechas entra en cada tramo solo con lo que vence ahí. */
const escenario = (ps: PedidoVista[], f: (t: EntregaVista) => number, hoy: string, tope?: string): Escenario => { const xs = ps.flatMap((p) => p.entregas.filter((t) => f(t) > 0.05 && (!tope || (t.fecha !== null && t.fecha <= tope))).map((t) => ({ p, t }))), distintas = (ys: typeof xs) => new Set(ys.map((y) => y.p.id)).size; return { ventas: distintas(xs), kg: suma(xs.map((y) => f(y.t))), primera: fechaMin(xs.map((y) => y.t.fecha)), vencidas: distintas(xs.filter((y) => y.t.fecha !== null && y.t.fecha < hoy)), proxima: fechaMin(xs.map((y) => (y.t.fecha !== null && y.t.fecha >= hoy ? y.t.fecha : null))) }; };
const conLiberado = (t: EntregaVista) => t.espera + t.producir;
/** Qué parte de la reserva de cada pedido está sobre un lote que hoy no se puede entregar. La última reserva es la primera que se queda sin respaldo. */
function reservasEnRiesgo(d: DatosPanel, ex: Existencia[], co: Compromiso[]): Map<string, { kg: number; perdida: number }> {
  const m = new Map<string, { kg: number; perdida: number }>(), rs = d.almacen?.terminados?.reservas ?? [];
  for (const e of ex) { let falta = Number(e.sin_respaldo_kg) || 0; if (falta <= 0) continue;
    for (const r of rs.filter((q) => q.lote_id === e.lote_id).sort((p, q) => q.desde.localeCompare(p.desde))) { const c = co.find((q) => (r.pedido ? q.id === r.pedido : q.id === r.nota && q.producto_id === e.producto_id && q.presentacion === e.presentacion)), kg = Math.min(falta, r.kg); falta -= kg; if (!c || kg <= 0) continue; const k = claveDe(c), x = m.get(k) ?? { kg: 0, perdida: 0 }; m.set(k, { kg: x.kg + kg, perdida: x.perdida + (e.impedimento === 'Rechazado' || e.impedimento === 'Vencido' ? kg : 0) }); } }
  return m;
}
export function ventasDe(d: DatosPanel): Ventas | null {
  const inv = d.inventario, ex = inv?.existencias, co = inv?.compromisos; if (!inv || !ex || !co) return null;
  const propio = propiosDe(d), fichas = d.almacen?.terminados?.pedidos ?? null, cuotasDe = new Map(co.flatMap((c) => { const p = c.tipo === 'pedido' ? fichas?.get(c.id) : undefined; return p?.cuotas.length ? [[claveDe(c), cuotasPendientes(p.cuotas, Number(c.cargado_kg) || 0)] as const] : []; })), riesgo = reservasEnRiesgo(d, ex, co);
  const n = (v: unknown) => Number(v) || 0, base = (id: string) => inv.bases.get(id) ?? id, sacos = ex.filter((e) => e.presentacion !== 'granel'), granel = ex.filter((e) => e.presentacion === 'granel');
  const comercial = new Map((d.almacen?.lotes ?? []).flatMap((l) => (l.comercial ? [[l.producto_id, l.comercial] as const] : [])));
  const claseDeVenta = (id: string, nombre?: string) => { const b = base(id); return ![...inv.bases].some(([x, y]) => y === b && x !== b) ? 'Única' : id === b ? 'Sin clase definida' : comercial.get(id) ?? inv.nombres.get(id) ?? nombre ?? 'Sin nombre'; };
  const reparto = repartir(ex, co, inv.bases, { riesgo: new Map([...riesgo].map(([k, x]) => [k, x.kg])), cuotas: cuotasDe });
  const pedidos = reparto.pedidos.map(({ clave, c, tramos }): PedidoVista => {
    const x = riesgo.get(clave), malo = x && x.kg > 0 ? x.perdida / x.kg : 0, aGranel = c.presentacion === 'granel', f = c.tipo === 'pedido' ? fichas?.get(c.id) ?? null : null;
    // Una reserva sobre un lote detenido no está lista: espera el dictamen o, si el lote ya se descartó, hay que producirla.
    const segun = (t: { numero?: number }): Segun => (c.tipo !== 'pedido' ? 'nota' : !f ? 'sin-leer' : !f.cuotas.length ? 'contrato' : t.numero === undefined ? 'sin-fecha' : 'cronograma');
    const entregas = tramos.map((t): EntregaVista => ({ segun: segun(t), fecha: t.fecha, numero: t.numero ?? null, carga: t.carga ?? null, kg: t.kg, reserva: t.reserva, riesgo: t.riesgo, listo: kgDe(t.listo), envasar: kgDe(t.granel), espera: limpio(kgDe(t.espera) + t.riesgo * (1 - malo)), producir: limpio(t.producir + t.riesgo * malo), lotes: [...t.listo.map((q) => ({ ...q, que: 'listo' as const })), ...t.granel.map((q) => ({ ...q, que: 'granel' as const })), ...t.espera.map((q) => ({ ...q, que: 'espera' as const }))] }));
    const s = (k: 'kg' | 'reserva' | 'riesgo' | 'listo' | 'envasar' | 'espera' | 'producir') => limpio(suma(entregas.map((t) => t[k]))), fecha = fechaMin(entregas.map((t) => t.fecha)) ?? f?.final ?? c.fecha, espera = s('espera'), producir = s('producir');
    return { id: c.linea_id ?? c.id, producto_id: c.producto_id, base: c.producto_id ? base(c.producto_id) : '', clase: c.producto_id ? claseDeVenta(c.producto_id, c.producto) : 'Sin producto definido', venta: c.venta, cliente: c.cliente, producto: c.producto, presentacion: c.presentacion && nombrePresentacion(c.presentacion), formato: c.presentacion, fecha, vencida: fecha < d.hoy, enlace: c.tipo === 'pedido' ? `/pedidos/${c.id}` : null, porValidar: porValidar(c, inv.bases), demanda: s('kg'), reserva: s('reserva') + s('riesgo'), riesgo: s('riesgo'), asignado: aGranel ? 0 : s('listo'), directo: aGranel ? s('listo') : 0, envasar: s('envasar'), espera, producir, conLiberado: espera + producir,
      entregas, cargado: n(c.cargado_kg), contrato: f?.contrato ?? (n(c.tope_kg) || null), final: f?.final ?? null, referencia: f?.referencia ?? null, destino: f?.destino ?? null, encargado: f?.encargado ?? null, prioridad: c.prioridad, modulo: { listo: n(c.disponible_kg), espera: n(c.por_liberar_kg), producir: n(c.por_producir_kg) } };
  }).sort((a, b) => a.fecha.localeCompare(b.fecha) || a.venta.localeCompare(b.venta));
  const armar = (es: typeof sacos, ps: PedidoVista[]): Omit<ProductoVenta, 'base' | 'producto' | 'dudas'> => {
    const s = (k: 'fisico_kg' | 'retenido_kg' | 'reservado_kg' | 'disponible_kg' | 'en_carga_kg' | 'sin_respaldo_kg') => suma(es.map((e) => n(e[k]))), firme = suma(ps.filter((p) => !p.porValidar.length).map((p) => p.asignado)), cond = suma(ps.filter((p) => p.porValidar.length).map((p) => p.asignado)), reserva = s('reservado_kg');
    // Lo que ya está en un camión se descontó del lote: no se vuelve a restar, solo se dice.
    return { sacos: s('fisico_kg') - s('en_carga_kg'), restringido: s('retenido_kg'), carga: s('en_carga_kg'), reserva, asignado: firme, condicionado: cond, libre: rangoLibre({ sacos: s('disponible_kg') + reserva, reservado: reserva, asignado: firme, condicionado: cond }), enRiesgo: s('sin_respaldo_kg') };
  };
  const sinProducto = pedidos.filter((p) => !p.base), productos = [...new Set(sacos.map((e) => base(e.producto_id)))].map((b): ProductoVenta => { const suyos = armar(sacos.filter((e) => base(e.producto_id) === b), pedidos.filter((p) => p.base === b)), y = dudasDe(b, suyos, d, pedidos.filter((p) => p.base === b), sinProducto); return { base: b, producto: propio.get(b) ?? inv.nombres.get(b) ?? sacos.find((e) => base(e.producto_id) === b)!.producto, ...suyos, ...y }; }).sort((a, b) => b.sacos - a.sacos), t = armar(sacos, pedidos);
  // El total es la suma de los productos: lo que sobra de uno no cubre lo que falta de otro.
  const total = { ...t, libre: { min: suma(productos.map((p) => p.libre.min)), max: suma(productos.map((p) => p.libre.max)) } };
  // Lo mismo, clase por clase: una no cubre a otra. Un pedido sin clase queda en su propia fila, no se reparte entre las que hay.
  const clases = [...new Set([...sacos.map((e) => e.producto_id), ...co.filter((c) => c.producto_id && c.presentacion !== 'granel').map((c) => c.producto_id!)])].map((id): ClaseVenta => {
    const es = sacos.filter((e) => e.producto_id === id), ids = new Set(co.filter((c) => c.producto_id === id).map((c) => c.linea_id ?? c.id)), ps = pedidos.filter((p) => ids.has(p.id)), s = (k: 'fisico_kg' | 'retenido_kg' | 'reservado_kg' | 'disponible_kg' | 'en_carga_kg') => suma(es.map((e) => n(e[k]))), b = base(id);
    // Lo más que podrían tomar de esta clase los pedidos sin definir. Los topes de dos clases se disputan los mismos pedidos: no se suman.
    const max = limpio(suma(reparto.sobra.filter((q) => q.producto_id === id && q.presentacion !== 'granel').map((q) => q.libre))), pueden = suma(pedidos.filter((p) => p.base === b && p.porValidar.length && (p.clase === 'Sin clase definida' || p.clase === claseDeVenta(id, es[0]?.producto))).map((p) => p.demanda - p.reserva)), sin = productos.find((p) => p.base === b)?.dudas.some((q) => q.kg === null) ?? false;
    return { base: b, producto: propio.get(b) ?? inv.nombres.get(b) ?? es[0]?.producto ?? 'Sin nombre', clase: claseDeVenta(id, es[0]?.producto), sacos: s('fisico_kg') - s('en_carga_kg'), restringido: s('retenido_kg'), reserva: s('reservado_kg'), asignado: suma(ps.map((p) => p.asignado)), sinAsignar: s('disponible_kg'), libre: { min: sin ? 0 : Math.max(0, limpio(max - pueden)), max }, demanda: suma(ps.map((p) => p.demanda)), envasar: suma(ps.map((p) => p.envasar)), espera: suma(ps.map((p) => p.espera)), producir: suma(ps.map((p) => p.producir)), primera: fechaMin(ps.flatMap((p) => p.entregas.filter((q) => conLiberado(q) > 0.05).map((q) => q.fecha))) };
  }).filter((x) => x.sacos || x.asignado || x.reserva || x.envasar || x.espera || x.producir).sort((a, b) => Number(propio.has(b.base)) - Number(propio.has(a.base)) || a.producto.localeCompare(b.producto, 'es') || a.clase.localeCompare(b.clase, 'es', { numeric: true }));
  const demanda = suma(pedidos.map((p) => p.demanda)), cubierto = suma(pedidos.map((p) => p.reserva - p.riesgo + p.asignado)), x = { demanda, sacos: cubierto, granel: suma(pedidos.map((p) => p.envasar + p.directo)), pendiente: suma(pedidos.map((p) => p.espera)) };
  return { productos, clases, total, granel: { liberado: suma(granel.map((e) => n(e.disponible_kg) + n(e.reservado_kg))), pendiente: suma(granel.filter((e) => dentro(e.impedimento)).map((e) => n(e.retenido_kg))), asignado: x.granel }, pedidos, demanda, cubierto, brecha: brechas(x), incompatible: brechas({ ...x, incompatible: total.condicionado }), conLiberado: escenario(pedidos, conLiberado, d.hoy), condicionado: escenario(pedidos, (t) => t.producir, d.hoy), sinCalendario: suma(pedidos.flatMap((p) => p.entregas.filter((t) => t.fecha === null).map((t) => t.kg))),
    horizontes: HORIZONTES.map((dias) => { const tope = ultimoDia(d.hoy, dias), todas = escenario(pedidos, (t) => t.kg, d.hoy, tope); return { dias, ventas: todas.ventas, demanda: todas.kg, conLiberado: escenario(pedidos, conLiberado, d.hoy, tope), condicionado: escenario(pedidos, (t) => t.producir, d.hoy, tope) }; }) };
}
/** Cada entrega con su pedido, la más próxima primero. */
export const entregasVista = (ve: Ventas): { p: PedidoVista; e: EntregaVista }[] => ve.pedidos.flatMap((p) => p.entregas.map((e) => ({ p, e }))).sort((a, b) => (a.e.fecha ?? '9').localeCompare(b.e.fecha ?? '9') || a.p.venta.localeCompare(b.p.venta));
export const HORIZONTES = [7, 15, 30] as const;
/** N días son hoy y los N − 1 que siguen. */
export const ultimoDia = (hoy: string, dias: number) => hasta(hoy, dias - 1);
const varios = (n: number, uno: string, mas: string) => `${n} ${n === 1 ? uno : mas}`, ADMIN = 'Administración del ERP', enKg = (x: number) => kgExacto(x).t;
/** «PED-1 no dice la clase ni la presentación». Con varios, cuántos son. */
export const queFalta = (ps: PedidoVista[]) => (ps.length === 1 ? `${ps[0]!.venta} no dice ${ps[0]!.porValidar.join(' ni ')}` : `${varios(ps.length, 'pedido', 'pedidos')} sin especificar`);
/** Lo que impide confirmar el libre de un producto, y el libre después de eso. Lo usan igual el Resumen, Terminados y Compromisos. */
function dudasDe(b: string, q: Omit<ProductoVenta, 'base' | 'producto' | 'dudas'>, d: DatosPanel, ps: PedidoVista[], sinProducto: PedidoVista[]): Pick<ProductoVenta, 'dudas' | 'libre'> {
  const bases = d.inventario!.bases, suyos = d.almacen?.lotes?.filter((l) => l.kg > 0 && grupoDe(l) === 'terminado' && l.presentacion !== 'granel' && baseDe(l, bases) === b), dudas: Limite[] = []; let libre = q.libre;
  if (q.condicionado > 0.05) dudas.push({ que: `${queFalta(ps.filter((p) => p.porValidar.length && p.demanda > 0.05))}: puede tomar hasta ${enKg(q.condicionado)}`, quien: 'Comercial', kg: q.condicionado });
  if (suyos) {
    // Las dos lecturas del mismo producto tienen que decir lo mismo. Si no, no se confirma nada: se avisa.
    const deMas = limpio(suma(suyos.map((l) => restringidoDe(calidadDe(l, d)))) - q.restringido), otra = limpio(q.sacos - suma(suyos.map((l) => l.kg)));
    if (Math.abs(otra) > 0.05) { dudas.push({ que: `Los lotes y las existencias comerciales difieren en ${enKg(Math.abs(otra))}`, quien: ADMIN, kg: null }); libre = { min: 0, max: libre.max }; }
    else if (deMas > 0.05) { dudas.push({ que: `${enKg(deMas)} con una restricción de Calidad que las existencias no descuentan`, quien: 'Calidad', kg: null }); libre = { min: Math.max(0, libre.min - deMas), max: libre.max }; }
  }
  if (sinProducto.length && libre.max > 0.05) { dudas.push({ que: `Hay ${varios(sinProducto.length, 'pedido', 'pedidos')} sin producto definido`, quien: 'Comercial', kg: null }); libre = { min: Math.max(0, libre.min - suma(sinProducto.map((x) => x.demanda))), max: libre.max }; }
  return { dudas, libre };
}

function silosDe(d: DatosPanel, us: Ubicacion[], ps: PosicionVista[], m: { curso: EnCurso | null; sinBase: SinMarcha | null }): VistaInv['silos'] {
  const l = d.produccion?.lineas.find((x) => x.estimado), r = ritmoHarina(l), saldos = new Map((d.inventario?.silos?.silos ?? []).map((s) => [s.id, s])), harina = us.filter((u) => u.sector === 'harina');
  if (!harina.length) return null;
  const cuenta = new Map<string, number>(); for (const u of harina) for (const q of u.productos) cuenta.set(q, (cuenta.get(q) ?? 0) + 1);
  const principal = [...cuenta].sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0]))[0]?.[0] ?? null;
  const lista = harina.map((u): SiloVista => {
    const s = saldos.get(u.id), p = ps.find((x) => x.id === u.id)!, comprobada = s?.capacidad_tipo === 'comprobada' ? num(s.capacidad_kg) : null, nominal = num(s?.capacidad_nominal_kg) ?? u.capacidad, e = espacio(u.kg, comprobada ?? nominal), otro = u.productos.find((q) => principal && q !== principal), detenido = suma(u.lotes.flatMap((x) => calidadDe(x, d)).filter((q) => [q.estado, ...q.motivos].some((e) => ['retenido', 'rechazado', 'vencido', 'reproceso'].includes(e))).map((q) => q.kg));
    return { codigo: u.codigo, kg: u.kg, nominal, util: comprobada, utilizable: espacioFisico({ util: comprobada, fisico: p.fisico, compatible: !(otro || detenido > 0) }), libre: e?.libre ?? null, exceso: e?.exceso ?? 0, pct: e?.pct ?? null, fisico: p.fisico, prueba: p.prueba, compatible: !e ? 'Sin capacidad cargada' : otro ? `Guarda ${otro.toLowerCase()}` : detenido > 0 ? 'Tiene harina detenida por Calidad' : null, restringido: p.restringido, accion: e && e.libre <= 0 ? 'No descargar aquí hasta medir el nivel' : p.accion };
  }).sort((a, b) => a.codigo.localeCompare(b.codigo, 'es', { numeric: true })), cuentan = lista.filter((x) => !x.compatible), m3 = margen(lista.map((x) => ({ saldo: x.kg ?? 0, capacidad: x.util ?? x.nominal }))), medidos = lista.filter((x) => x.utilizable !== null);
  return { lista, contable: suma(lista.map((x) => x.kg)), nominal: suma(lista.map((x) => x.util ?? x.nominal)), libre: suma(cuentan.map((x) => x.libre)), positivo: m3.positivo, exceso: m3.exceso, neto: m3.neto, utilizable: medidos.length ? suma(medidos.map((x) => x.utilizable)) : null, limite: lista.filter((x) => x.pct !== null && x.pct >= 99.95).map((x) => x.codigo), ...m, nominalHora: r.nominal, factor: r.ritmo && r.nominal ? r.ritmo / r.nominal : null, maquinas: (d.planta?.maquinas ?? []).filter((x) => x.linea_id === l?.linea_id).map(({ nombre, nominal }) => ({ nombre, nominal })), provisional: lista.some((x) => x.util === null) };
}

function calidad(d: DatosPanel, ls: LoteStock[], us: Ubicacion[]): VistaInv['calidad'] {
  const c = d.almacen?.calidad, donde = new Map(us.flatMap((u) => u.lotes.map((l) => [l.id, u.codigo] as const))), partes = ls.map((l) => ({ l, ps: calidadDe(l, d) })), nombre = new Map(ls.map((l) => [l.id, l]));
  const matriz = GRUPOS.filter((g) => ls.some((l) => grupoDe(l) === g)).map((g) => { const xs = partes.filter((x) => grupoDe(x.l) === g).flatMap((x) => x.ps), porEstado = Object.fromEntries(PRECEDENCIA.map((p) => [p, suma(xs.filter((q) => q.estado === p).map((q) => q.kg))]).filter(([, v]) => Number(v) > 0)) as Partial<Record<Porcion, number>>; return { grupo: g, nombre: GRUPO[g], porEstado, restringido: suma(xs.filter((q) => RESTRINGE(q.estado)).map((q) => q.kg)) }; });
  const lotes = partes.flatMap(({ l, ps }) => ps.filter((p) => RESTRINGE(p.estado)).map((p) => { const a = c?.analisis.get(l.id); return { id: l.id, codigo: l.codigo, producto: l.producto, kg: p.kg, estado: PORCION[p.estado], restringido: true, vence: l.vence, donde: donde.get(l.id) ?? 'Sin ubicación', grupo: GRUPO[grupoDe(l)], motivos: p.motivos.map((m) => PORCION[m]), analisis: !c ? 'No se pudo leer' : a?.ultimo ? `${a.n}, el último del ${fechaBo(a.ultimo)}` : 'Ninguno', amparo: p.kg < l.kg - 0.05 ? 'Una parte del lote' : 'Todo el lote' }; })).sort((a, b) => b.kg - a.kg);
  const b = c?.bloquea, q = c?.cuarentena, sin = { hoy: 'Control sin verificar', tono: 'atencion' as const };
  return {
    total: suma(matriz.map((m) => m.restringido)), terminado: suma(matriz.filter((m) => m.grupo === 'terminado').map((m) => m.restringido)), sinAnalisis: c ? suma(partes.filter((x) => !c.analisis.get(x.l.id)?.n).flatMap((x) => x.ps).filter((q) => q.estado === 'liberado').map((q) => q.kg)) : null, matriz, lotes,
    bloqueos: [
      { que: 'Cargar o usar un lote rechazado o en reproceso', hoy: 'El sistema bloquea', tono: 'bien', nota: 'El ERP no lo permite' },
      { que: 'Cargar a un camión un lote retenido, en análisis o vencido', ...(b == null ? sin : b ? { hoy: 'El sistema bloquea', tono: 'bien' as const } : { hoy: 'Solo avisa', tono: 'alerta' as const }), nota: b === false ? 'El camión se puede cargar igual: hay que separar el producto en planta' : b ? 'Hace falta que Calidad lo libere' : 'No se pudo leer la configuración' },
      { que: 'Usar materia prima o un ingrediente sin análisis', ...(q == null ? sin : q ? { hoy: 'El sistema bloquea', tono: 'bien' as const } : { hoy: 'Permitido por configuración', tono: 'atencion' as const }), nota: q === false ? 'Entra liberada al recibirla. Que el ERP lo permita no es un visto bueno de Calidad' : q ? 'Espera al laboratorio' : 'No se pudo leer la configuración' },
      { que: 'Envasar harina de un silo sin dictamen', hoy: 'Permitido por configuración', tono: 'atencion', nota: 'Los sacos nacen en análisis y Calidad los dictamina aparte' },
    ],
    adiciones: c ? c.tardias.map((t) => { const l = nombre.get(t.lote_id), v = vigente(t); return { lote: l?.codigo ?? 'Lote sin saldo', id: t.lote_id, en: t.en, kg: t.kg, anulada: t.anulada, vigente: v, que: v <= 0 ? 'Se anuló con su mismo registro: no es producto que haya entrado' : 'Calidad revisa si el análisis la cubre' }; }) : null,
  };
}

const dondeDe = (us: Ubicacion[]) => new Map(us.flatMap((u) => u.lotes.map((l) => [l.id, u] as const)));
const bulto = (p: string) => PRESENTACIONES.find((x) => x.id === p);
function presentacionesDe(ls: LoteStock[]): PresentacionVista[] {
  return [...new Set(ls.map((l) => l.presentacion))].map((p): PresentacionVista => {
    const xs = ls.filter((l) => l.presentacion === p), b = bulto(p), kg = suma(xs.map((l) => l.kg)), sin = p === 'granel' || xs.some((l) => l.unidades === null), unidades = sin ? null : suma(xs.map((l) => l.unidades)), q = contraNominal(kg, unidades, b?.kg ?? null);
    return { presentacion: nombrePresentacion(p), kg, lotes: xs.length, unidades, unidad: b?.unidad ?? 'unidades', nominal: b?.kg ?? null, diferencia: q && q.diferencia };
  }).sort((a, b) => b.kg - a.kg);
}
/** La clase comercial es la del catálogo. No se deduce del nombre, del silo ni del pedido, y C-1:C-2 no es C-2:C-1. */
const claseDe = (l: LoteStock, conClases: Set<string>): { clase: string; falta: boolean } => (l.comercial ? { clase: l.comercial, falta: false } : conClases.has(l.base_id ?? l.producto_id) ? { clase: 'Sin clase registrada', falta: true } : { clase: 'Única', falta: false });
const conClasesDe = (ls: LoteStock[], bases: Map<string, string>) => new Set([...ls.flatMap((l) => (l.base_id && l.base_id !== l.producto_id ? [l.base_id] : [])), ...[...bases].flatMap(([id, b]) => (id !== b ? [b] : []))]);
const baseDe = (l: LoteStock, bases: Map<string, string>) => l.base_id ?? bases.get(l.producto_id) ?? l.producto_id;

/** Producto por producto dentro de su categoría. Los dos terminados que sigue Gerencia aparecen siempre, aunque no tengan saldo. */
function productosDe(ls: LoteStock[], us: Ubicacion[], d: DatosPanel, total: number): ProductoVista[] {
  const inv = d.inventario!, an = d.almacen?.calidad?.analisis, conClases = conClasesDe(ls, inv.bases), propio = propiosDe(d);
  const seguidos = Object.values(NOMBRE_LINEA), orden = (p: { id: string }) => { const n = seguidos.indexOf(propio.get(p.id) ?? ''); return n < 0 ? seguidos.length : n; };
  const claves = new Map<string, { id: string; grupo: Grupo; ls: LoteStock[] }>(); for (const [id] of propio) claves.set(`terminado|${id}`, { id, grupo: 'terminado', ls: [] });
  for (const l of ls) { const id = baseDe(l, inv.bases), g = grupoDe(l), k = `${g}|${id}`, x = claves.get(k) ?? { id, grupo: g, ls: [] }; x.ls.push(l); claves.set(k, x); }
  return [...claves.values()].map(({ id, grupo, ls: xs }): ProductoVista => {
    const kg = suma(xs.map((l) => l.kg)), ps = xs.flatMap((l) => calidadDe(l, d)), catalogo = inv.nombres.get(id) ?? xs.find((l) => l.producto_id === id)?.producto ?? xs[0]?.producto ?? 'Sin nombre', nombre = grupo === 'terminado' ? propio.get(id) ?? catalogo : catalogo, cs = new Map<string, { falta: boolean; ls: LoteStock[] }>();
    for (const l of xs) { const c = claseDe(l, conClases), y = cs.get(c.clase) ?? { falta: c.falta, ls: [] }; y.ls.push(l); cs.set(c.clase, y); }
    return { id, grupo, nombre, catalogo: nombre === catalogo ? null : catalogo, kg, pct: total > 0 ? (kg / total) * 100 : null, restringido: restringidoDe(ps), porEstado: Object.fromEntries(PRECEDENCIA.map((p) => [p, suma(ps.filter((q) => q.estado === p).map((q) => q.kg))]).filter(([, v]) => Number(v) > 0)) as Partial<Record<Porcion, number>>, sinAnalisis: an ? suma(xs.filter((l) => !an.get(l.id)?.n).flatMap((l) => calidadDe(l, d)).filter((q) => q.estado === 'liberado').map((q) => q.kg)) : null, presentaciones: presentacionesDe(xs), lotes: xs.map((l) => l.id), medido: medidoDe(us, xs),
      clases: [...cs].map(([clase, y]): ClaseVista => ({ clase, falta: y.falta, kg: suma(y.ls.map((l) => l.kg)), restringido: suma(y.ls.map((l) => restringidoDe(calidadDe(l, d)))), presentaciones: presentacionesDe(y.ls) })).sort((a, b) => a.clase.localeCompare(b.clase, 'es', { numeric: true })) };
  }).sort((a, b) => GRUPOS.indexOf(a.grupo) - GRUPOS.indexOf(b.grupo) || orden(a) - orden(b) || b.kg - a.kg);
}

/** El costo de un lote: el precio aprobado de su propia compra. Un terminado sin eso toma el último costo de cierre aprobado de su producto, solo como referencia: ese cierre no se hizo para este lote. Nunca un precio de venta. */
function costosDe(a: DatosAlmacen): (l: LoteStock) => FichaLote['costo'] {
  const v = a.valor, deLote = new Map((v?.lotes ?? []).map((x) => [x.lote_id, x])), deProducto = new Map((v?.productos ?? []).map((x) => [x.producto_id, x]));
  return (l) => { const c = deLote.get(l.id), p = l.clase === 'terminado' ? deProducto.get(l.producto_id) : undefined; return c ? { precio_t: c.precio_t, moneda: c.moneda, tipo: 'lote', de: c.de } : p ? { precio_t: p.usd_t, moneda: 'USD', tipo: 'referencia', de: `Cierre de costos de ${p.mes.slice(5, 7)}/${p.mes.slice(0, 4)}` } : null; };
}
const ORIGEN: Record<string, string> = { recepcion: 'Llegó de un proveedor', produccion: 'Se produjo en planta', inventario_inicial: 'Ya estaba al empezar el ERP' };
function fichasDe(ls: LoteStock[], us: Ubicacion[], productos: ProductoVista[], d: DatosPanel): FichaLote[] {
  const a = d.almacen!, inv = d.inventario!, x = a.detalle, c = a.calidad, donde = dondeDe(us), conClases = conClasesDe(ls, inv.bases), nombre = new Map(productos.flatMap((p) => p.lotes.map((id) => [id, p.nombre] as const))), costo = costosDe(a), ex = new Map((inv.existencias ?? []).map((e) => [e.lote_id, e]));
  return ls.map((l): FichaLote => {
    const ps = calidadDe(l, d), u = donde.get(l.id), b = bulto(l.presentacion), n = contraNominal(l.kg, l.presentacion === 'granel' ? null : l.unidades, b?.kg ?? null), movs = x?.kardex ? x.kardex.get(l.id) ?? [] : null, an = c?.analisis.get(l.id), dc = x?.decisiones?.get(l.id), rs = x?.recepciones ? x.recepciones.get(l.id) ?? [] : null, m = u?.medidos?.find((q) => q.id === l.id), solo = u?.lotes.length === 1, fisico = m ? m.kg : u?.evidencia.valida && !u.medidos && solo ? u.evidencia.control!.kg : null, libros = m?.libros ?? u?.evidencia.control?.libros ?? l.kg;
    const anulado = new Set((movs ?? []).flatMap((q) => (q.corrige ? [q.corrige] : []))), entradas = (movs ?? []).filter((q) => q.kg > 0 && !q.conteo && !q.corrige && !anulado.has(q.id)).map((q) => q.en).sort();
    return {
      id: l.id, codigo: l.codigo, producto_id: l.producto_id, producto: nombre.get(l.id) ?? l.producto, grupo: grupoDe(l), clase: claseDe(l, conClases).clase, presentacion: nombrePresentacion(l.presentacion), unidades: l.presentacion === 'granel' ? null : l.unidades, unidad: b?.unidad ?? 'unidades', nominal: b?.kg ?? null, diferencia: n && n.diferencia, kg: l.kg, donde: u?.codigo ?? 'Sin ubicación', posicion: u?.id ?? '', fecha: l.fecha, vence: l.vence,
      estado: ps.map((p) => PORCION[p.estado]).join(' y ') || 'Sin saldo', causas: [...new Set(ps.flatMap((p) => (p.motivos.length ? p.motivos : RESTRINGE(p.estado) ? [p.estado] : [])))].map((p) => PORCION[p]), restringido: restringidoDe(ps),
      origen: `${ORIGEN[l.origen] ?? 'Sin origen anotado'}${l.origen === 'produccion' ? (l.turno ? ', con su turno' : l.deLote ? ', envasado desde otro lote' : ', sin turno que lo respalde') : ''}`, recepciones: rs && rs.map((r) => ({ ...r, proveedor: r.proveedor ?? 'Sin dato' })),
      analisis: !c ? 'No se pudieron leer' : an?.ultimo ? `${an.n}, el último del ${fechaBo(an.ultimo)}${an.fuera ? `; ${an.fuera} con valores fuera de límite` : ''}` : 'Ninguno', hayAnalisis: c ? !!an?.n : null, cubre: 'Sin dato: el ERP no guarda qué cantidad cubre un análisis',
      decision: dc ? { estado: dc.estado, en: dc.en, quien: dc.automatico ? 'El sistema, por regla' : dc.quien ?? 'Sin dato', motivo: dc.motivo } : null, ultimaEntrada: entradas.at(-1) ?? null,
      fisico, prueba: u ? textoEvidencia(u) : 'Sin medición', diferenciaFisica: diferenciaDe(fisico, libros), movimientos: movs && [...movs].reverse().map((q) => ({ en: q.en, que: `${TIPOS_MOVIMIENTO[q.tipo] ?? q.tipo}${q.conteo ? ' de conteo' : ''}`, kg: q.kg, corrige: !!q.corrige || anulado.has(q.id) })), cuadre: cuadre(l.kg, movs), costo: costo(l), reservado: ex.has(l.id) ? Number(ex.get(l.id)!.reservado_kg) : l.clase === 'terminado' ? (inv.existencias ? 0 : null) : x?.reservas ? x.reservas.get(l.id) ?? 0 : null,
    };
  });
}

/** Lo prometido de un insumo a una venta. Usarlo en las líneas no es otro uso: eso ya está en su consumo. Falta un dato: null, y no se descuenta nada a medias. */
export function comprometidoDe(id: string, suyos: LoteStock[], d: DatosPanel): Comprometido | null {
  const rs = d.almacen!.detalle?.reservas, cs = d.inventario!.compromisos; if (!rs || !cs) return null;
  return comprometidoPara(suyos.map((l) => ({ libre: l.kg - restringidoDe(calidadDe(l, d)), reserva: rs.get(l.id) ?? 0 })), suma(cs.filter((c) => c.producto_id === id).map((c) => Math.max(0, Number(c.por_reservar_kg)))));
}
/** Qué respalda usar un lote. Un estado «liberado» con el que el lote entró al ERP no es un dictamen. */
export function dictamenDe(l: Pick<LoteStock, 'id'>, d: DatosPanel): { ok: boolean; que: string } {
  const x = d.almacen?.detalle; if (!x?.decisiones || !x.recepciones) return { ok: false, que: 'No se pudo leer el dictamen' };
  const de = x.decisiones.get(l.id), rs = x.recepciones.get(l.id) ?? []; if (de && !de.automatico && de.estado === 'liberado') return { ok: true, que: 'Liberado por Calidad' };
  if (rs.some((r) => r.decision === 'condicion')) return { ok: false, que: 'Aceptado con condición' };
  return rs.length && rs.every((r) => r.decision === 'aceptada') ? { ok: true, que: 'Aceptado al recibir' } : { ok: false, que: rs.length ? 'Recibido sin dictamen' : 'Sin dictamen de Calidad' };
}
export function aptitudDe(suyos: LoteStock[], usos: string[], utilizable: number, comprometido: Comprometido | null, d: DatosPanel): Aptitud {
  const libres = suyos.filter((l) => l.kg > 0).map((l) => ({ kg: limpio(l.kg - restringidoDe(calidadDe(l, d))), r: dictamenDe(l, d) })).filter((x) => x.kg > 0), m = new Map<string, number>();
  for (const x of libres) if (!usos.length || !x.r.ok) { const q = !usos.length ? (x.r.ok ? 'Sin uso autorizado' : `Sin uso autorizado y ${x.r.que.charAt(0).toLowerCase()}${x.r.que.slice(1)}`) : x.r.que; m.set(q, (m.get(q) ?? 0) + x.kg); }
  // Lo prometido se descuenta de lo confirmado: no se sabe de qué lote saldrá.
  const tope = Math.max(0, utilizable), confirmado = !usos.length || !comprometido ? 0 : limpio(Math.min(tope, Math.max(0, suma(libres.filter((x) => x.r.ok).map((x) => x.kg)) - comprometido.total)));
  if (!comprometido && tope > 0 && usos.length) m.set('No se pudo leer lo comprometido', tope);
  const x = d.almacen?.detalle; return { comprobado: !!comprometido && !!x?.lineas && !!x.decisiones && !!x.recepciones, confirmado, porValidar: limpio(tope - confirmado), motivos: [...m].map(([que, kg]) => ({ que, kg: limpio(kg) })) };
}
export function prudenteDe(utilizable: number, ritmo: Ritmo | null, seguridad: number | null, hoy: string): Prudente | null {
  return ritmo && ritmo.inciertos > 0 && ritmo.diario > 0 ? { diario: ritmo.prudente, dias: Math.max(0, utilizable) / ritmo.prudente, faltante: fechasParejas(utilizable, ritmo.prudente, hoy, [], seguridad).faltante } : null;
}
export type ConDias = Pick<Insumo, 'historico' | 'prudente' | 'fechas'>;
/** Hasta dónde llega solo lo confirmado: el mismo consumo y los mismos días, con otro saldo inicial. */
export function firmeDe(a: Aptitud, ritmo: Ritmo | null, seguridad: number | null, hoy: string): ConDias | null {
  return !a.comprobado || a.porValidar <= 0 ? null : { historico: alcance(a.confirmado, ritmo && ritmo.diario, hoy), prudente: prudenteDe(a.confirmado, ritmo, seguridad, hoy), fechas: ritmo && ritmo.diario > 0 ? fechasParejas(a.confirmado, ritmo.diario, hoy, [], seguridad) : null };
}
/** Se consume, tiene kilos en libros y ninguno confirmado alcanza para un día: el riesgo es de hoy, no de cuando se acabe el saldo contable. */
export const sinConfirmar = (m: Pick<Insumo, 'firme'>): boolean => m.firme !== null && diasSeguros(m.firme) === 0;
/** Días completos en el peor de los dos casos. null: no se puede calcular. */
export const diasSeguros = (m: ConDias): number | null => (m.historico.tipo === 'dias' ? Math.floor(Math.min(m.historico.dias, m.prudente?.dias ?? Infinity)) : null);
/** La misma frase en el Resumen y en Materiales: un rango mientras haya días sin registro. */
export function textoDias(m: ConDias): string { const a = diasSeguros(m); if (a === null || m.historico.tipo !== 'dias') return m.historico.tipo === 'sin-consumo' ? 'Sin consumo registrado' : 'Sin base'; const b = Math.floor(m.historico.dias); return a === b ? `${a.toLocaleString('es-BO')} ${a === 1 ? 'día' : 'días'}` : `Entre ${a.toLocaleString('es-BO')} y ${b.toLocaleString('es-BO')} días`; }
export function textoFaltante(m: ConDias): string { const a = m.prudente?.faltante ?? null, b = m.fechas?.faltante ?? null; return m.historico.tipo !== 'dias' ? 'Sin base' : !b ? (a ? `Desde el ${fechaBo(a)}, si hubo consumo sin registrar` : 'No se prevé') : a && a !== b ? `Entre el ${fechaBo(a)} y el ${fechaBo(b)}` : fechaBo(b); }
/** Lo que pide el plan vigente de un insumo, día por día, con las fórmulas aprobadas. Vacío: `sinPlan` dice qué falta. */
export function pedidoDelPlan(d: DatosPanel, id: string, usan: { id: string }[]): { pide: Previsto[]; sinPlan: string | null } {
  const x = d.almacen!.detalle, plan = x?.plan, r = (l: string) => x?.lineas?.find((y) => y.id === l)?.rendimiento ?? null;
  const pide = (plan?.formulas ?? []).flatMap((f) => { const p = f.partes.find((q) => q.producto_id === id), q = f.linea_id ? r(f.linea_id) : null; return p && q ? necesidad(plan!.dias.filter((y) => y.linea_id === f.linea_id && (!f.producto_id || y.producto_id === f.producto_id)), p.pct, q) : []; });
  return { pide, sinPlan: pide.length ? null : !x || plan == null ? 'No se pudieron leer el plan o las fórmulas' : !plan.formulas.length ? 'No hay ninguna fórmula aprobada y vigente' : !plan.formulas.some((f) => usan.some((l) => l.id === f.linea_id)) ? 'No hay fórmula aprobada para su línea' : !plan.dias.length ? 'No hay un plan vigente desde mañana' : 'La fórmula vigente no lo usa o falta el rendimiento de la línea' };
}
/** Autonomía de cada insumo, con lo que pasó y con lo que pide el plan. Cuenta lo liberado que no está prometido a una venta. */
function insumosDe(ls: LoteStock[], us: Ubicacion[], d: DatosPanel): Insumo[] | null {
  const a = d.almacen!, inv = d.inventario!, cs = a.consumos, x = a.detalle; if (!cs) return null;
  const usados = new Set(cs.map((c) => c.producto_id)), xs = ls.filter((l) => { const g = grupoDe(l); return g === 'materia_prima' || g === 'aditivo' || (g === 'subproducto' && usados.has(l.producto_id)); }), donde = dondeDe(us), lineas = x?.lineas ?? [], sitiosDe = (id: string) => new Set(us.filter((u) => u.lotes.some((l) => l.producto_id === id)).map((u) => u.id));
  return [...new Set([...xs.map((l) => l.producto_id), ...cs.filter((c) => c.fecha < d.hoy).map((c) => c.producto_id)])].filter(Boolean).map((id): Insumo => {
    const suyos = xs.filter((l) => l.producto_id === id), kg = suma(suyos.map((l) => l.kg)), restringido = suma(suyos.map((l) => restringidoDe(calidadDe(l, d)))), comprometido = comprometidoDe(id, suyos, d), utilizable = limpio(kg - restringido - (comprometido?.total ?? 0)), mat = inv.materias?.find((m) => m.productoId === id), arribos = [...(mat?.arribos ?? []), ...(mat?.atrasados ?? [])].map((q) => ({ fecha: q.fecha, kg: Number(q.kg) })), ritmo = ritmoInsumo(cs, id, d.hoy, undefined, a.paradas ?? []), sitios = sitiosDe(id), usan = lineas.filter((l) => l.materia_id === id || l.sitios.some((s) => sitios.has(s)));
    const { pide, sinPlan } = pedidoDelPlan(d, id, usan), aptitud = aptitudDe(suyos, usan.map((l) => l.nombre), utilizable, comprometido, d), seguridad = suyos.find((l) => l.seguridad)?.seguridad ?? null;
    const segunPlan = pide.length ? proyectarInsumo({ utilizable, demanda: pide, seguridad, hoy: d.hoy }) : null, fechas = ritmo && ritmo.diario > 0 ? fechasParejas(utilizable, ritmo.diario, d.hoy, [], seguridad) : null;
    return { id, aptitud, firme: firmeDe(aptitud, ritmo, seguridad, d.hoy), prudente: prudenteDe(utilizable, ritmo, seguridad, d.hoy), nombre: inv.nombres.get(id) ?? suyos[0]?.producto ?? 'Sin nombre', grupo: suyos[0] ? grupoDe(suyos[0]) : 'otro', usos: usan.map((l) => l.nombre), usado: lineas.filter((l) => limpio(suma(cs.filter((c) => c.producto_id === id && c.linea_id === l.id && c.fecha < d.hoy).map((c) => c.kg))) > 0).map((l) => l.nombre), sitios: [...new Set(suyos.map((l) => donde.get(l.id)?.codigo ?? 'Sin ubicación'))].sort(), proveedores: [...new Set(suyos.flatMap((l) => (x?.recepciones?.get(l.id) ?? []).flatMap((q) => q.proveedor ?? [])))].sort(), kg, restringido, comprometido, utilizable, medido: medidoDe(us, suyos),
      ritmo, historico: alcance(utilizable, ritmo && ritmo.diario, d.hoy), fechas, plan: segunPlan, sinPlan, seguridad, compra: segunPlan || fechas ? compraDe((segunPlan ?? fechas)!, { hoy: d.hoy, plazo: null, control: 0 }) : null, programados: arribos.filter((q) => q.fecha > d.hoy), atrasado: suma(arribos.filter((q) => q.fecha <= d.hoy).map((q) => q.kg)) };
  }).sort((p, q) => GRUPOS.indexOf(p.grupo) - GRUPOS.indexOf(q.grupo) || (p.historico.tipo === 'dias' ? p.historico.dias : 1e9) - (q.historico.tipo === 'dias' ? q.historico.dias : 1e9));
}

function valorDe(fichas: FichaLote[], productos: ProductoVista[], d: DatosPanel): ValorVista | null {
  const v = d.almacen?.valor; if (v === undefined) return null;
  if (v === null) return { acceso: false, leido: false, total: null, filas: [] };
  if (!v.lotes && !v.productos) return { acceso: true, leido: false, total: null, filas: [] };
  const de = (fs: FichaLote[], t: string) => [...new Set(fs.flatMap((f) => (f.costo?.tipo === t && f.costo.precio_t > 0 ? f.costo.de : [])))].join(', ');
  return { acceso: true, leido: !!v.lotes && !!v.productos, total: valuar(fichas), filas: productos.filter((p) => p.kg > 0).map((p) => { const fs = fichas.filter((f) => p.lotes.includes(f.id)), x = valuar(fs); return { producto: p.nombre, grupo: GRUPO[p.grupo], kg: p.kg, conLote: x.conLote, conReferencia: x.conReferencia, pendiente: x.pendiente, importes: x.importes, deLote: de(fs, 'lote'), deReferencia: de(fs, 'referencia') }; }) };
}

function checklistDe(d: DatosPanel, v: Pick<VistaInv, 'posiciones' | 'pasos' | 'calidad' | 'abierto'>): Comprobacion[] {
  const n = (x: number, uno: string, varios: string) => `${x} ${x === 1 ? uno : varios}`, c = d.almacen?.conteo, controles = d.inventario?.confiabilidad?.controles, casos = (clave: string) => controles?.find((x) => x.clave === clave)?.casos ?? null, p = v.pasos;
  const de = (quien: string, que: string, x: number | null, bien: string, mal: (x: number) => string, enlace?: string): Comprobacion => ({ quien, que, hoy: x === null ? 'No se pudo leer' : x ? mal(x) : bien, estado: x === null ? 'sin-comprobar' : x ? 'pendiente' : 'listo', enlace }), aMano = (quien: string, que: string, hoy: string): Comprobacion => ({ quien, que, hoy, estado: 'sin-comprobar' });
  const sinUbicar = d.almacen?.lotes ? v.posiciones.filter((x) => x.sinUbicar).reduce((s, x) => s + x.lotes.length, 0) : null, vacias = d.almacen?.lotes ? v.posiciones.filter((x) => x.kg <= 0 && !x.verificada).length : null, carga = (s: string) => (c?.cargas ? c.cargas.filter((x) => x.situacion === s).length : null);
  return [
    aMano('Coordinación', 'Zonas, segundo equipo y una sola hora de corte', 'El ERP no lo registra: confírmelo en persona'),
    aMano('Coordinación', 'Hojas sin saldos, numeradas', 'Quien cuenta no ve saldos ni el primer resultado'),
    de('Producción', 'Turnos abiertos', p && p.abiertos, 'Ninguno', (x) => `${n(x, 'abierto', 'abiertos')}: documentar por dónde va y el producto en proceso`, '/produccion/turnos'),
    de('Producción', 'Cierres vencidos', p && p.vencidos, 'Ninguno', (x) => n(x, 'vencido', 'vencidos'), '/produccion/turnos'),
    de('Producción', 'HIS-EXT por declarar', casos('consumo_sin_declarar'), 'Ninguno', (x) => `${n(x, 'turno', 'turnos')} sin declarar: es un registro que falta, no un saldo`, '/produccion/confiabilidad'),
    aMano('Producción', 'Producto en limpieza, molienda y tolvas', 'Solo se sabe si el turno lo anota'),
    de('Almacenes', 'Lotes con su ubicación', sinUbicar, 'Todos', (x) => n(x, 'lote sin ubicación', 'lotes sin ubicación'), '/lotes'),
    de('Almacenes', 'Ubicaciones con saldo cero', vacias, 'Todas comprobadas', (x) => `${n(x, 'ubicación', 'ubicaciones')} por comprobar: ¿están vacías?`, '/produccion/silos'),
    de('Despacho y Portería', 'Camiones cargados que siguen en planta', carga('cargado'), 'Ninguno', (x) => `${n(x, 'viaje', 'viajes')}: ya se descontó de los lotes, sepárelo y no lo cuente`, '/almacen'),
    de('Calidad', 'Producto pendiente o restringido, separado', v.calidad.lotes.length, 'Ninguno', (x) => `${n(x, 'lote', 'lotes')} por separar y contar aparte`, '/lotes'),
    aMano('Administración', 'Teléfonos y equipos sin registros por enviar', 'El ERP no sabe qué equipo tiene datos sin enviar: revise cada uno'),
    de('Administración', 'Posibles registros repetidos', casos('registro_duplicado'), 'Ninguno', (x) => `${n(x, 'caso', 'casos')} por revisar`, '/produccion/confiabilidad'),
    de('Administración', 'Ajustes de lote con respaldo', c?.ajustes ?? null, 'Ninguno pendiente', (x) => n(x, 'pendiente', 'pendientes'), '/lotes'),
    de('Gerencia', 'Documentos de producción por aprobar', p && p.acciones, 'Ninguno', (x) => `${n(x, 'documento', 'documentos')} por aprobar`, '/produccion/turnos'),
    aMano('Gerencia', 'Quién puede ver saldos durante el conteo', 'Este panel solo protege lo suyo: decida cómo se opera el resto'),
  ];
}

function respaldoDe(d: DatosPanel, ls: LoteStock[]): Respaldado[] {
  const c = d.almacen?.calidad, pt = ls.filter((l) => l.clase === 'terminado'), lib = pt.filter((l) => l.estado === 'liberado'), con = (l: LoteStock) => c?.analisis.get(l.id), sinDato = { conformes: null, de: null };
  return [
    { que: 'Con turno o lote de origen', conformes: pt.filter((l) => l.turno || l.deLote).length, de: pt.length, nota: 'Lotes terminados con saldo. Acredita ese vínculo, no la cadena completa' },
    { que: 'Cadena completa comprobada', ...sinDato, nota: 'Se revisa lote por lote en Trazabilidad: el ERP no la certifica' },
    c ? { que: 'Con algún análisis', conformes: lib.filter((l) => con(l)?.n).length, de: lib.length, nota: 'Lotes terminados liberados con saldo. Es historia: no dice que cubra lo de hoy' } : { que: 'Con algún análisis', ...sinDato, nota: 'No se pudieron leer los análisis' },
    c?.entradas ? { que: 'Con análisis posterior a la última entrada', conformes: lib.filter((l) => { const a = con(l)?.ultimo, e = c.entradas!.get(l.id) ?? l.creado; return !!a && Date.parse(a) >= Date.parse(e); }).length, de: lib.length, nota: 'Nadie agregó producto después de analizarlo, según los libros' } : { que: 'Con análisis posterior a la última entrada', ...sinDato, nota: 'No se pudieron leer las entradas' },
    { que: 'Con dictamen aplicable', ...sinDato, nota: 'El ERP no guarda qué cantidad ni qué versión del lote cubre un dictamen: lo confirma Calidad' },
  ];
}

/** null: no se puede mostrar o no se pudieron leer los lotes. */
export function vistaInv(d: DatosPanel, cierres: CierrePendiente[] | null, m: { curso: EnCurso | null; sinBase: SinMarcha | null }): VistaInv | null {
  const inv = d.inventario, a = d.almacen; if (!inv || saldosOcultos(inv) || !a?.lotes) return null;
  // Un saldo negativo es un error por corregir: baja el total, se señala y no se tapa con lo que hay en otro lote.
  const todos = a.lotes.filter((l) => l.kg !== 0), ls = todos.filter((l) => l.kg > 0), malos = todos.filter((l) => l.kg < 0), us = ubicaciones({ ...a, lotes: ls }, inv), posiciones = posicionesDe(us, d), total = limpio(suma(todos.map((l) => l.kg))), pt = ls.filter((l) => grupoDe(l) === 'terminado'), granel = suma(pt.filter((l) => l.presentacion === 'granel').map((l) => l.kg)), c = calidad(d, ls, us), corte = inv.silos?.calculado_en ?? inv.leido, abierto = a.conteo?.general?.find((x) => x.estado === 'abierto')?.corte ?? null;
  const unidades = new Map<string, { unidades: number; kg: number }>(); for (const l of pt) if (l.presentacion !== 'granel') { const x = unidades.get(l.presentacion) ?? { unidades: 0, kg: 0 }; unidades.set(l.presentacion, { unidades: x.unidades + (l.unidades ?? 0), kg: x.kg + l.kg }); }
  const cargas = a.conteo?.cargas, viajes = (s: string) => { const xs = cargas?.filter((x) => x.situacion === s); return !xs ? 'Sin dato' : xs.length ? `${xs.length} ${xs.length === 1 ? 'viaje' : 'viajes'}, ya descontado de los lotes` : 'Ninguno'; };
  const pendientes = [...d.fuentes.filter((f) => f.estado === 'error').map((f) => f.nombre), ...(!inv.confiabilidad ? ['Controles físicos'] : []), ...(a.movimientos === null ? ['Movimientos de silos'] : []), ...(a.medidas === null ? ['Conteo general'] : []), ...(!inv.existencias ? ['Existencias comerciales'] : []), ...(!inv.compromisos ? ['Pedidos'] : []), ...(a.calidad === null ? ['Calidad'] : []), ...(a.detalle && !a.detalle.kardex ? ['Movimientos de cada lote'] : []), ...(a.detalle && !a.detalle.recepciones ? ['Recepciones y proveedores'] : []), ...(a.detalle && !a.detalle.lineas ? ['Líneas de producción'] : []), ...(a.consumos === null ? ['Consumos'] : []), ...(a.detalle && !a.detalle.reservas ? ['Reservas de insumos'] : []), ...(a.valor && (!a.valor.lotes || !a.valor.productos) ? ['Costos'] : []), ...(!cierres ? ['Turnos y cierres'] : [])];
  const productos = productosDe(ls, us, d, total), fichas = fichasDe(todos, us, productos, d), grupos = gruposDe(ls, us, d, total), sinCuadrar = fichas.filter((f) => f.cuadre !== null && f.cuadre !== 0), negativo = suma(malos.map((l) => l.kg));
  const v: VistaInv = {
    hoy: d.hoy, leido: d.leido, corte, desfase: desfase([d.leido, inv.silos?.calculado_en, inv.confiabilidad?.corte]), fuentes: d.fuentes, pendientes: [...new Set(pendientes)], total, lotes: ls.length, negativos: inv.confiabilidad?.controles.find((x) => x.clave === 'existencia_negativa')?.casos ?? null, conciliacion: { positivos: limpio(total - negativo), negativos: { lotes: malos.length, kg: negativo }, categorias: limpio(total - negativo - suma(grupos.map((g) => g.kg))), ubicaciones: limpio(total - negativo - suma(posiciones.map((p) => p.kg))), movimientos: a.detalle?.kardex ? limpio(suma(fichas.map((f) => f.cuadre))) : null, descuadrados: sinCuadrar.map((f) => f.codigo), decimales: ls.filter((l) => l.kg !== Math.round(l.kg)).length },
    grupos, productos, fichas, insumos: insumosDe(ls, us, d), valor: valorDe(fichas, productos, d), posiciones, cobertura: cobertura(us.map((u) => ({ kg: u.kg, cubierto: u.cubierto, verificada: u.evidencia.valida }))), vigencia: VIGENCIA_DIAS,
    aparte: [{ que: 'Cargado en camiones que siguen en planta', hoy: viajes('cargado') }, { que: 'En camino', hoy: viajes('transito') }, { que: 'Producto en limpieza, tolvas, molienda y enfriamiento', hoy: 'Sin registro de saldo' }, { que: 'Envases vacíos', hoy: 'Sin registro de saldo' }, { que: 'Repuestos e insumos', hoy: 'Sin registro de saldo' }],
    terminado: { total: suma(pt.map((l) => l.kg)), granel, envasado: suma(pt.map((l) => l.kg)) - granel, liberado: suma(pt.flatMap((l) => calidadDe(l, d)).filter((p) => p.estado === 'liberado').map((p) => p.kg)), pendiente: c.terminado, unidades: [...unidades].map(([p, x]) => ({ presentacion: nombrePresentacion(p), ...x })) },
    calidad: c, silos: silosDe(d, us, posiciones, m), ventas: ventasDe(d), pasos: cierres && pendientesDe(cierres), previsto: Date.parse(d.leido) < Date.parse(CORTE_PREVISTO) + DIA ? CORTE_PREVISTO : null, abierto, checklist: [], respaldo: respaldoDe(d, ls),
  };
  return { ...v, checklist: checklistDe(d, v) };
}
export const textoCorte = (iso: string) => `${fechaHoraBo(iso)}, hora de Bolivia`;

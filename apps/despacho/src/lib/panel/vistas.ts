/**
 * Panel gerencial · las vistas internas del Inicio. Cada una es una lista de secciones; la pantalla, el Excel, el PDF y el asistente
 * reciben la misma lista. Aquí no hay cuentas nuevas: solo se decide qué va en cada vista.
 */
import type { Tiempos } from '../alarmasTiempos.ts';
import { fechaBo } from '../fechas.ts';
import type { ExistenciasSilos } from '../existenciasSilos.ts';
import { resumenCumplimiento } from '../planAprobado.ts';
import type { Pendiente } from '../trabajo.ts';
import type { ResumenLinea } from '../resumenProduccion.ts';
import { alLimite, capacidadHarina, ritmoHarina, tablaCapacidad, type Capacidad } from './capacidad.ts';
import { graficoVentas, indicadorCobertura as coberturaVentas, indicadorDespachos, indicadorPorFacturar, indicadorVentas, indicadorVentasLocales, seccionesComercial, tablaAvisos, type DatosComercial } from './comercial.ts';
import { seccionesTodas, type DatosCentro, type DatosCobertura } from './centro.ts';
import { controles, tablaConfianza } from './confianza.ts';
import { enCurso } from './enCurso.ts';
import { decisiones, seccionRiesgos, type Magnitud } from './decisiones.ts';
import { seccionesDesempeno, type DatosDesempeno } from './desempeno.ts';
import { indicadorCaja, indicadorCobrar, indicadorHistorico, indicadorMargen, indicadorPagar, indicadorSinPrecio, indicadoresLiquidez, seccionesFinanzas, type DatosFinanzas } from './finanzas.ts';
import { lineaHoy, lineasHoy, tablaHoy, type DatosHoy } from './hoy.ts';
import { indicadorAutonomia, indicadorCobertura, indicadorDisponible, indicadorTerminado, saldosOcultos, seccionesInventario, type DatosInventario } from './inventario.ts';
import type { DatosAlmacen } from './almacen.ts';
import { seccionesInvTodas, type Busqueda } from './inventarios.ts';
import { CLASE_DECISION, DESTINO, cifra, sinCifra, type Decision, type Fuente, type Grafico, type Indicador, type Seccion } from './modelo.ts';
import { textoTramo, type Periodo } from './periodo.ts';
import { graficosPlan, indicadorPlan, indicadorProduccion, type DatosProduccion } from './produccion.ts';
import { riesgos } from './riesgos.ts';

export const VISTAS = [
  { id: 'resumen', texto: 'Resumen ejecutivo', corto: 'Resumen' }, { id: 'produccion', texto: 'Producción', corto: 'Producción' }, { id: 'inventario', texto: 'Inventario y Calidad', corto: 'Inventario y Calidad' }, { id: 'comercial', texto: 'Comercial y Logística', corto: 'Comercial y Logística' },
  { id: 'finanzas', texto: 'Finanzas y rentabilidad', corto: 'Finanzas' }, { id: 'pendientes', texto: 'Pendientes', corto: 'Pendientes' }, { id: 'desempeno', texto: 'Desempeño y confiabilidad', corto: 'Desempeño' }, { id: 'riesgos', texto: 'Riesgos', corto: 'Riesgos' },
] as const;
export type Vista = (typeof VISTAS)[number]['id'];
/** Pantallas de apoyo del Inicio: no son vistas de información. */
export const APOYOS = [{ id: 'informes', texto: 'Informes' }, { id: 'asistente', texto: 'Asistente' }] as const;
export type Apoyo = (typeof APOYOS)[number]['id'];
export const leerVista = (v: string | undefined): Vista | Apoyo => (VISTAS.some((x) => x.id === v) || APOYOS.some((x) => x.id === v) ? (v as Vista) : 'resumen');
export const esVista = (v: string): v is Vista => VISTAS.some((x) => x.id === v);
export const nombreVista = (v: string) => [...VISTAS, ...APOYOS].find((x) => x.id === v)?.texto ?? 'Resumen ejecutivo';

/** `hoy` es el día de planta en curso, con cualquier período. `balance` y `pedidos` son el detalle de Producción y de Comercial: solo se leen en su vista. `centro` y `cobertura` son las lecturas propias del Centro de control de producción (01.02). */
export type Parte = 'centro' | 'cobertura' | 'hoy' | 'produccion' | 'balance' | 'pedidos' | 'inventario' | 'comercial' | 'finanzas' | 'pendientes' | 'desempeno' | ParteAlmacen;
/** Lo propio de Inventarios y Calidad (01.03): `almacen` es la base y cada acceso agrega lo suyo. */
export type ParteAlmacen = 'almacen' | 'consumos' | 'calidad' | 'conteo' | 'valor' | 'detalle' | 'abasto' | 'terminados';
/** Qué se lee en cada vista: no se consulta lo que no se va a mostrar. */
export const PARTES: Record<Vista, Parte[]> = {
  resumen: ['hoy', 'produccion', 'inventario', 'comercial', 'finanzas', 'pendientes', 'desempeno'], produccion: ['hoy', 'produccion', 'balance', 'centro', 'cobertura', 'inventario', 'desempeno'], inventario: ['hoy', 'produccion', 'inventario', 'almacen', 'consumos', 'calidad', 'conteo', 'valor', 'detalle', 'abasto'], comercial: ['comercial', 'pedidos', 'pendientes'], finanzas: ['finanzas', 'inventario'],
  pendientes: ['pendientes'], desempeno: ['desempeno', 'inventario'], riesgos: ['produccion', 'inventario', 'finanzas', 'pendientes'],
};

/** Vista para un monitor compartido: el servidor no lee ventas, inventarios ni finanzas, así que no hay montos ni saldos que ocultar en el navegador. */
export const PARTES_MONITOR: Parte[] = ['hoy', 'produccion', 'pendientes'];

export interface DatosPanel {
  hoy: string; periodo: Periodo; leido: string;
  /** Las líneas en el día de planta; undefined si la vista no lo pide. */ planta?: DatosHoy | null; produccion: DatosProduccion | null; inventario: DatosInventario | null; comercial: DatosComercial | null; finanzas: DatosFinanzas | null;
  pendientes: { lista: Pendiente[]; sinLeer: string[] } | null; desempeno: DatosDesempeno | null; fuentes: Fuente[];
  /** Solo en Producción. */ centro?: DatosCentro | null; cobertura?: DatosCobertura | null; saldoSilos?: { silos: ExistenciasSilos | null; cuenta: boolean };
  /** Solo en Inventario y Calidad. Con un conteo a ciegas no se lee. */ almacen?: DatosAlmacen | null; busqueda?: Busqueda | null;
}
export type { Tiempos };

/** Una línea en su tarjeta: el acumulado del período y, aparte, lo de hoy. Harina y leche nunca se suman. */
function tarjetaLinea(codigo: 'harina' | 'leche', nombre: string, d: DatosPanel): Indicador {
  const p = d.periodo, pr = d.produccion, base = { id: `produccion-${codigo}`, nombre, unidad: 'kg' as const, certeza: codigo === 'harina' ? 'estimado' as const : 'declarado' as const, alcance: 'Producción de la línea', fuente: 'Turnos de planta', corte: textoTramo(p), enlace: '/inicio?vista=produccion' };
  if (!pr || pr.error) return sinCifra(base, 'lectura', 'No se pudo leer la producción.');
  const de = (l: ResumenLinea) => (codigo === 'harina') === l.estimado, l = pr.lineas.find((x) => x.codigo === codigo) ?? pr.lineas.find(de);
  if (!l) return sinCifra(base, 'registro', 'No hay turnos de esta línea en el período.');
  const i = indicadorProduccion(l, pr.previas?.find((x) => x.linea_id === l.linea_id), p), hoy = d.planta ? lineaHoy(l, d.planta).produccion : null;
  return { ...i, id: base.id, nombre, enlace: base.enlace, ...(pr.sinPrevias && p.previo ? { comparacion: 'No se pudo leer el tramo anterior' } : {}), ...(hoy && p.clave !== 'dia' ? { ademas: `Hoy: ${hoy.kg ? hoy.t : hoy.t.toLowerCase()}` } : {}),
    ...(i.valor === null ? { nota: Number(l.turnos) > 0 ? 'Hay turnos sin producción anotada todavía.' : 'No hay turnos registrados en el período.' } : {}) };
}
/** Las ocho tarjetas que fijó Gerencia (01.01), en su orden. */
export function tarjetas(d: DatosPanel): Indicador[] {
  const p = d.periodo, falta = (id: string, nombre: string): Indicador => sinCifra({ id, nombre, unidad: 'casos', certeza: 'calculado', alcance: '', fuente: '', corte: 'Situación actual' }, 'lectura', 'No se pudo leer.');
  return [
    tarjetaLinea('harina', 'Harina integral', d), tarjetaLinea('leche', 'Soya para leche', d),
    d.comercial ? indicadorVentasLocales(d.comercial, p) : falta('ventas-locales', 'Ventas locales'), d.comercial ? indicadorDespachos(d.comercial, p) : falta('despachos', 'Despachos'),
    d.inventario ? indicadorTerminado(d.inventario) : falta('terminado', 'Producto terminado'), d.inventario ? { ...indicadorDisponible(d.inventario), nombre: 'Libre para ventas nuevas' } : falta('disponible', 'Libre para ventas nuevas'),
    ...(d.finanzas ? [indicadorCaja(d.finanzas), { ...indicadorCobrar(d.finanzas), nombre: 'Cartera del ERP' }] : [falta('caja', 'Caja y bancos'), falta('cobrar', 'Cartera del ERP')]),
  ];
}
/** Capacidad de los silos con el ritmo con que el ERP estima la línea de harina. null: no se puede mostrar. */
export function capacidadDe(d: DatosPanel): Capacidad | null {
  const l = d.produccion?.lineas.find((x) => x.estimado), r = ritmoHarina(l);
  return d.inventario ? capacidadHarina(d.inventario, r, enCurso(d.planta, l?.linea_id, r.ritmo)) : null;
}
/** Tamaño de los asuntos que tienen un registro detrás. Con el conteo a ciegas la soya no lleva kilos. */
function magnitudes(d: DatosPanel): Map<string, Magnitud> {
  const m = new Map<string, Magnitud>(), f = d.comercial?.porFacturar, s = d.finanzas?.soyaSinPrecio;
  if (f && f.kg > 0) m.set('por-facturar', { kg: f.kg, texto: `${cifra(f.kg, 'kg')} despachados` });
  if (s?.kg) m.set('soya-sin-precio', { kg: s.kg, texto: `${cifra(s.kg, 'kg')} recibidos` });
  return m;
}
export const MAX_DECISIONES = 5;
export function decisionesDe(d: DatosPanel): Decision[] {
  const c = capacidadDe(d), llenos = alLimite(c);
  return decisiones(d.pendientes?.lista ?? [], { magnitudes: magnitudes(d), silos: llenos.length ? { codigos: llenos.map((x) => x.codigo), exceso: c!.exceso } : undefined });
}

export function secciones(vista: Vista, d: DatosPanel): Seccion[] {
  const p = d.periodo, sin = (titulo: string): Seccion[] => [{ titulo, nota: 'No se pudo leer esta información. Vuelva a cargar la página.' }];
  switch (vista) {
    case 'produccion': return seccionesTodas(d);
    case 'inventario': return seccionesInvTodas(d);
    case 'comercial': return d.comercial ? seccionesComercial(d.comercial, p, d.pendientes?.lista ?? []) : sin('Comercial y Logística');
    case 'finanzas': return d.finanzas ? seccionesFinanzas(d.finanzas, p, d.inventario) : sin('Finanzas y rentabilidad');
    case 'pendientes': return [{ titulo: 'Pendientes', tablas: [tablaPendientes(d.pendientes?.lista ?? [])] }];
    case 'desempeno': return [...(d.desempeno ? seccionesDesempeno(d.desempeno, p) : sin('Desempeño')), ...(d.inventario ? [{ titulo: 'Confiabilidad de los registros', indicadores: [indicadorCobertura(d.inventario)] }] : [])];
    case 'riesgos': return d.inventario && d.finanzas ? [seccionRiesgos(riesgos({ pendientes: d.pendientes?.lista ?? [], pendientesLeidos: !!d.pendientes && !d.pendientes.sinLeer.includes('las alarmas'), inventario: d.inventario, lineas: d.produccion && !d.produccion.error ? d.produccion.lineas : null, sinPlan: !d.produccion?.cumplimiento,
      planPct: d.produccion?.cumplimiento ? resumenCumplimiento(d.produccion.cumplimiento, d.hoy).totalPct : null, finanzas: d.finanzas, periodo: p }))] : sin('Riesgos');
    default: return resumen(d);
  }
}
/** Bloques del resumen, en el orden que fijó Gerencia. Las decisiones van entre el primero y el segundo. */
function resumen(d: DatosPanel): Seccion[] {
  const p = d.periodo, inv = d.inventario, com = d.comercial, fin = d.finanzas, pr = d.produccion;
  const elegir = (ss: Seccion[], ids: string[]) => { const is = ss.flatMap((s) => s.indicadores ?? []); return ids.map((id) => is.find((i) => i.id === id)).filter((i): i is Indicador => !!i); };
  const porAprobar = pr && !pr.error ? pr.lineas.reduce((s, l) => s + (Number(l.provisionales) || 0), 0) : null, turnos = pr?.lineas.reduce((s, l) => s + (Number(l.turnos) || 0), 0) ?? 0;
  const base = { id: 'por-aprobar', nombre: 'Turnos sin aprobar', unidad: 'casos' as const, certeza: 'documentos' as const, alcance: `De ${turnos} turnos del período`, fuente: 'Turnos de planta', corte: textoTramo(p), enlace: '/produccion/turnos?estado=atender' };
  const integridad = d.pendientes && !d.pendientes.sinLeer.includes('las alarmas') ? d.pendientes.lista.filter((x) => x.tipo === 'integridad').length : null, baseI = { id: 'no-coinciden', nombre: 'Registros que no coinciden', unidad: 'casos' as const, certeza: 'documentos' as const, alcance: 'Avisos abiertos entre módulos', fuente: 'Centro de alarmas', corte: 'Situación actual', enlace: '/inicio?vista=pendientes&t=integridad' };
  const cap = capacidadDe(d), oculto = inv ? saldosOcultos(inv) : null;
  return [
    { titulo: 'Operación y compromisos', indicadores: tarjetas(d) },
    ...(d.planta ? [{ titulo: 'Líneas hoy', tablas: [tablaHoy(lineasHoy(pr?.lineas ?? [], d.planta), d.planta.dia)] }] : []),
    { titulo: 'Capacidad de harina', ...(cap ? { tablas: [tablaCapacidad(cap)] } : { nota: oculto?.nota ?? 'No se pudo leer la capacidad de los silos.' }) },
    { titulo: 'Ventas y producción', indicadores: [...(com ? [indicadorVentas(com, p)] : []), ...(fin ? [indicadorMargen(fin, p)] : [])], graficos: [...(com ? [graficoVentas(com)].filter((g): g is Grafico => !!g) : []), ...(pr ? graficosPlan(pr.cumplimiento, pr.lineas) : [])] },
    { titulo: 'Inventarios y autonomía', enlace: { t: 'Abrir Inventario y Calidad', href: '/inicio?vista=inventario' }, indicadores: [...(com ? [coberturaVentas(com)] : []), ...(inv ? [...elegir(seccionesInventario(inv), ['granel', 'libre']), indicadorAutonomia(inv)] : [])] },
    { titulo: 'Liquidez y obligaciones', enlace: { t: 'Abrir Finanzas', href: '/inicio?vista=finanzas' }, indicadores: fin?.acceso ? [...indicadoresLiquidez(fin), indicadorPagar(fin), indicadorSinPrecio(fin), ...[indicadorHistorico(fin)].filter((i): i is Indicador => !!i), ...(com ? [indicadorPorFacturar(com)] : [])] : [], nota: fin && !fin.acceso ? 'Su cargo no ve las finanzas.' : undefined },
    { titulo: 'Confiabilidad de los datos', tablas: [tablaConfianza(controles(d))], indicadores: [...(inv ? [indicadorCobertura(inv)] : []), porAprobar === null ? sinCifra(base, 'lectura', 'No se pudieron leer los turnos.') : { ...base, valor: porAprobar, tono: porAprobar > 0 ? 'atencion' : 'bien' },
      integridad === null ? sinCifra(baseI, 'lectura', 'No se pudieron leer los avisos.') : { ...baseI, valor: integridad, tono: integridad > 0 ? 'atencion' : 'bien' }] },
    { titulo: 'Desempeño operativo', enlace: { t: 'Abrir Desempeño', href: '/inicio?vista=desempeno' }, indicadores: [indicadorPlan(pr?.cumplimiento ?? null, d.hoy, p), ...(d.desempeno ? elegir(seccionesDesempeno(d.desempeno, p), ['a-tiempo', 'tardios', 'corregidos']) : [])] },
  ];
}
function tablaPendientes(lista: Pendiente[]) { return { ...tablaAvisos('pendientes', 'Pendientes de la planta', lista, [...new Set(lista.map((p) => p.modulo))]), nota: undefined, enlace: { t: 'Abrir la bandeja', href: '/pendientes' } }; }

/** Las decisiones como tabla, para el Excel y el PDF. */
export const tablaDecisiones = (ds: Decision[]): Seccion => ({ titulo: 'Decisiones prioritarias', tablas: [{ id: 'decisiones', titulo: 'Decisiones prioritarias', nota: 'Orden: seguridad, Calidad, riesgo de parada, entrega comercial, exposición económica con respaldo y lo demás. Contener ahora es la medida inmediata; el plazo es para resolver.',
  columnas: [{ t: 'Asunto' }, { t: 'Qué se arriesga' }, { t: 'Origen' }, { t: 'A quién le toca' }, { t: 'Responsable' }, { t: 'Plazo para resolver' }, { t: 'Abierto desde' }, { t: 'Si no se resuelve' }, { t: 'Contener ahora' }], vacio: 'No hay decisiones pendientes.',
  filas: ds.map((x) => [{ t: `${x.titulo}${x.magnitud ? `. ${x.magnitud}` : ''}`, enlace: x.enlace }, { t: CLASE_DECISION[x.clase] }, { t: x.area }, { t: DESTINO[x.destino] }, { t: x.responsable }, { t: x.plazo, tono: x.vencido ? 'alerta' as const : undefined }, { t: x.desde ? fechaBo(x.desde) : 'Sin fecha' }, { t: x.consecuencia }, { t: x.contener ?? '—' }]) }] });

/**
 * Panel gerencial · las vistas internas del Inicio. Cada una es una lista de secciones; la pantalla, el Excel, el PDF y el asistente
 * reciben la misma lista. Aquí no hay cuentas nuevas: solo se decide qué va en cada vista.
 */
import type { Tiempos } from '../alarmasTiempos.ts';
import { resumenCumplimiento } from '../planAprobado.ts';
import type { Pendiente } from '../trabajo.ts';
import { graficoVentas, indicadorCobertura as coberturaVentas, indicadorDespachos, indicadorPorFacturar, indicadorVentas, seccionesComercial, tablaAvisos, type DatosComercial } from './comercial.ts';
import { decisiones, seccionRiesgos } from './decisiones.ts';
import { seccionesDesempeno, type DatosDesempeno } from './desempeno.ts';
import { indicadorCaja, indicadorCobrar, indicadorHistorico, indicadorMargen, indicadorPagar, indicadorSinPrecio, indicadoresLiquidez, seccionesFinanzas, type DatosFinanzas } from './finanzas.ts';
import { indicadorAutonomia, indicadorCobertura, indicadorDisponible, seccionesInventario, type DatosInventario } from './inventario.ts';
import { DESTINO, cifra, sinCifra, type Decision, type Fuente, type Grafico, type Indicador, type Seccion } from './modelo.ts';
import { textoTramo, type Periodo } from './periodo.ts';
import { graficosPlan, indicadorPlan, indicadorProduccion, producidoKg, seccionesProduccion, type DatosProduccion } from './produccion.ts';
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

/** `balance` y `pedidos` son el detalle de Producción y de Comercial: solo se leen en su vista. */
export type Parte = 'produccion' | 'balance' | 'pedidos' | 'inventario' | 'comercial' | 'finanzas' | 'pendientes' | 'desempeno';
/** Qué se lee en cada vista: no se consulta lo que no se va a mostrar. */
export const PARTES: Record<Vista, Parte[]> = {
  resumen: ['produccion', 'inventario', 'comercial', 'finanzas', 'pendientes', 'desempeno'], produccion: ['produccion', 'balance'], inventario: ['inventario'], comercial: ['comercial', 'pedidos', 'pendientes'], finanzas: ['finanzas', 'inventario'],
  pendientes: ['pendientes'], desempeno: ['desempeno', 'inventario'], riesgos: ['produccion', 'inventario', 'finanzas', 'pendientes'],
};

export interface DatosPanel {
  hoy: string; periodo: Periodo; leido: string;
  produccion: DatosProduccion | null; inventario: DatosInventario | null; comercial: DatosComercial | null; finanzas: DatosFinanzas | null;
  pendientes: { lista: Pendiente[]; sinLeer: string[] } | null; desempeno: DatosDesempeno | null; fuentes: Fuente[];
}
export type { Tiempos };

/** Producción de la planta en una tarjeta: la línea estimada y las declaradas se escriben juntas, sin sumarse. */
export function tarjetaProduccion(d: DatosProduccion | null, p: Periodo): Indicador {
  const base = { id: 'produccion', nombre: 'Producción', unidad: 'kg' as const, certeza: 'estimado' as const, alcance: 'Todas las líneas', fuente: 'Turnos de planta', corte: textoTramo(p), enlace: '/inicio?vista=produccion' };
  if (!d || d.error) return sinCifra(base, 'lectura', 'No se pudo leer la producción.');
  const con = d.lineas.filter((l) => producidoKg(l) !== null);
  if (!con.length) return sinCifra(base, 'registro', d.lineas.some((l) => Number(l.turnos) > 0) ? 'Hay turnos sin producción anotada todavía.' : 'No hay turnos registrados en el período.');
  const [a, ...resto] = con, x = indicadorProduccion(a!, d.previas?.find((l) => l.linea_id === a!.linea_id), p);
  return { ...x, ...(d.sinPrevias && p.previo ? { comparacion: 'No se pudo leer el tramo anterior' } : {}), id: 'produccion', nombre: 'Producción', alcance: a!.linea, enlace: '/inicio?vista=produccion', falta: con.some((l) => Number(l.provisionales) > 0) ? 'validacion' : undefined,
    ...(new Set(con.map((l) => l.estimado)).size > 1 ? { certeza: 'mixto' as const } : {}), partes: con.map((l) => ({ certeza: l.estimado ? 'estimado' as const : 'declarado' as const, valor: producidoKg(l)!, como: `${l.linea.toLowerCase()}, ${l.estimado ? 'por horas de marcha' : 'en sacos a peso nominal'}` })),
    ademas: `de ${a!.linea.toLowerCase()}${resto.length ? '; aparte, ' : ''}` + resto.map((l) => `${cifra(producidoKg(l)!, 'kg')} de ${l.linea.toLowerCase()}, ${l.estimado ? 'estimados' : 'declarados'}`).join('; '), nota: a!.estimado ? 'La harina se calcula por horas; no es un peso.' : x.nota };
}

export function tarjetas(d: DatosPanel): Indicador[] {
  const p = d.periodo, falta = (id: string, nombre: string): Indicador => sinCifra({ id, nombre, unidad: 'casos', certeza: 'calculado', alcance: '', fuente: '', corte: '' }, 'lectura', 'No se pudo leer.');
  return [
    d.comercial ? indicadorVentas(d.comercial, p) : falta('ventas', 'Ventas netas'), tarjetaProduccion(d.produccion, p), d.inventario ? indicadorDisponible(d.inventario) : falta('disponible', 'Inventario disponible'),
    d.comercial ? indicadorDespachos(d.comercial, p) : falta('despachos', 'Despachos'),
    ...(d.finanzas ? [indicadorCaja(d.finanzas), indicadorCobrar(d.finanzas), indicadorPagar(d.finanzas), indicadorMargen(d.finanzas, p)] : [falta('caja', 'Caja y bancos'), falta('cobrar', 'Cuentas por cobrar'), falta('pagar', 'Cuentas por pagar'), falta('margen', 'Margen bruto')]),
  ];
}
export const MAX_DECISIONES = 5;
export const decisionesDe = (d: DatosPanel): Decision[] => decisiones(d.pendientes?.lista ?? []);

export function secciones(vista: Vista, d: DatosPanel): Seccion[] {
  const p = d.periodo, sin = (titulo: string): Seccion[] => [{ titulo, nota: 'No se pudo leer esta información. Vuelva a cargar la página.' }];
  switch (vista) {
    case 'produccion': return d.produccion && !d.produccion.error ? seccionesProduccion(d.produccion, p, d.hoy) : sin('Producción');
    case 'inventario': return d.inventario ? seccionesInventario(d.inventario) : sin('Inventario y Calidad');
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
  return [
    { titulo: 'Situación de la planta', indicadores: tarjetas(d) },
    { titulo: 'Ventas y producción', graficos: [...(com ? [graficoVentas(com)].filter((g): g is Grafico => !!g) : []), ...(pr ? graficosPlan(pr.cumplimiento, pr.lineas) : [])] },
    { titulo: 'Inventarios y autonomía', enlace: { t: 'Abrir Inventario y Calidad', href: '/inicio?vista=inventario' }, indicadores: [...(com ? [coberturaVentas(com)] : []), ...(inv ? [...elegir(seccionesInventario(inv), ['granel', 'libre']), indicadorAutonomia(inv)] : [])] },
    { titulo: 'Liquidez y obligaciones', enlace: { t: 'Abrir Finanzas', href: '/inicio?vista=finanzas' }, indicadores: fin?.acceso ? [...indicadoresLiquidez(fin), indicadorSinPrecio(fin), ...[indicadorHistorico(fin)].filter((i): i is Indicador => !!i), ...(com ? [indicadorPorFacturar(com)] : [])] : [], nota: fin && !fin.acceso ? 'Su cargo no ve las finanzas.' : undefined },
    { titulo: 'Confiabilidad de los datos', indicadores: [...(inv ? [indicadorCobertura(inv)] : []), porAprobar === null ? sinCifra(base, 'lectura', 'No se pudieron leer los turnos.') : { ...base, valor: porAprobar, tono: porAprobar > 0 ? 'atencion' : 'bien' },
      integridad === null ? sinCifra(baseI, 'lectura', 'No se pudieron leer los avisos.') : { ...baseI, valor: integridad, tono: integridad > 0 ? 'atencion' : 'bien' }] },
    { titulo: 'Desempeño operativo', enlace: { t: 'Abrir Desempeño', href: '/inicio?vista=desempeno' }, indicadores: [indicadorPlan(pr?.cumplimiento ?? null, d.hoy, p), ...(d.desempeno ? elegir(seccionesDesempeno(d.desempeno, p), ['a-tiempo', 'tardios', 'corregidos']) : [])] },
  ];
}
function tablaPendientes(lista: Pendiente[]) { return { ...tablaAvisos('pendientes', 'Pendientes de la planta', lista, [...new Set(lista.map((p) => p.modulo))]), nota: undefined, enlace: { t: 'Abrir la bandeja', href: '/pendientes' } }; }

/** Las decisiones como tabla, para el Excel y el PDF. */
export const tablaDecisiones = (ds: Decision[]): Seccion => ({ titulo: 'Decisiones prioritarias', tablas: [{ id: 'decisiones', titulo: 'Decisiones prioritarias', nota: 'Orden: riesgo de Calidad, impacto, urgencia y fecha. Contener ahora es la medida inmediata; el plazo es para resolver.',
  columnas: [{ t: 'Asunto' }, { t: 'A quién le toca' }, { t: 'Responsable' }, { t: 'Plazo para resolver' }, { t: 'Si no se resuelve' }, { t: 'Contener ahora' }], vacio: 'No hay decisiones pendientes.',
  filas: ds.map((x) => [{ t: x.titulo, enlace: x.enlace }, { t: DESTINO[x.destino] }, { t: x.responsable }, { t: x.plazo, tono: x.vencido ? 'alerta' as const : undefined }, { t: x.consecuencia }, { t: x.contener ?? '—' }]) }] });

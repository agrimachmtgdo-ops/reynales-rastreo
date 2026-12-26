/**
 * Panel gerencial · las vistas internas del Inicio. Cada una es una lista de secciones; la pantalla, el Excel, el PDF y el asistente
 * reciben la misma lista. Aquí no hay cuentas nuevas: solo se decide qué va en cada vista.
 */
import type { Tiempos } from '../alarmasTiempos.ts';
import { resumenCumplimiento } from '../planAprobado.ts';
import type { Pendiente } from '../trabajo.ts';
import { indicadorCobertura as coberturaVentas, indicadorDespachos, indicadorVentas, seccionesComercial, tablaAvisos, type DatosComercial } from './comercial.ts';
import { decisiones, seccionRiesgos } from './decisiones.ts';
import { seccionesDesempeno, type DatosDesempeno } from './desempeno.ts';
import { indicadorCaja, indicadorCobrar, indicadorMargen, indicadorPagar, seccionesFinanzas, type DatosFinanzas } from './finanzas.ts';
import { indicadorCobertura, indicadorDisponible, seccionesInventario, type DatosInventario } from './inventario.ts';
import { cifra, sinCifra, type Decision, type Fuente, type Indicador, type Seccion } from './modelo.ts';
import { textoTramo, type Periodo } from './periodo.ts';
import { graficosPlan, indicadorPlan, indicadorProduccion, producidoKg, seccionesProduccion, type DatosProduccion } from './produccion.ts';
import { riesgos } from './riesgos.ts';

export const VISTAS = [
  { id: 'resumen', texto: 'Resumen ejecutivo' }, { id: 'produccion', texto: 'Producción' }, { id: 'inventario', texto: 'Inventario y Calidad' }, { id: 'comercial', texto: 'Comercial y Logística' },
  { id: 'finanzas', texto: 'Finanzas y rentabilidad' }, { id: 'pendientes', texto: 'Pendientes' }, { id: 'desempeno', texto: 'Desempeño y confiabilidad' }, { id: 'riesgos', texto: 'Riesgos' },
] as const;
export type Vista = (typeof VISTAS)[number]['id'];
/** Pantallas de apoyo del Inicio: no son vistas de información. */
export const APOYOS = [{ id: 'informes', texto: 'Informes' }, { id: 'asistente', texto: 'Asistente' }] as const;
export type Apoyo = (typeof APOYOS)[number]['id'];
export const leerVista = (v: string | undefined): Vista | Apoyo => (VISTAS.some((x) => x.id === v) || APOYOS.some((x) => x.id === v) ? (v as Vista) : 'resumen');
export const esVista = (v: string): v is Vista => VISTAS.some((x) => x.id === v);
export const nombreVista = (v: string) => [...VISTAS, ...APOYOS].find((x) => x.id === v)?.texto ?? 'Resumen ejecutivo';

export type Parte = 'produccion' | 'inventario' | 'comercial' | 'finanzas' | 'pendientes' | 'desempeno';
/** Qué se lee en cada vista: no se consulta lo que no se va a mostrar. */
export const PARTES: Record<Vista, Parte[]> = {
  resumen: ['produccion', 'inventario', 'comercial', 'finanzas', 'pendientes'], produccion: ['produccion'], inventario: ['inventario'], comercial: ['comercial', 'pendientes'], finanzas: ['finanzas'],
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
  if (!con.length) return sinCifra(base, 'registro', 'No hay turnos registrados en el período.');
  const [a, ...resto] = con, x = indicadorProduccion(a!, d.previas?.find((l) => l.linea_id === a!.linea_id), p);
  return { ...x, id: 'produccion', nombre: 'Producción', alcance: a!.linea, enlace: '/inicio?vista=produccion', falta: con.some((l) => Number(l.provisionales) > 0) ? 'validacion' : undefined,
    ademas: resto.map((l) => `y ${cifra(producidoKg(l)!, 'kg')} de ${l.linea.toLowerCase()}, ${l.estimado ? 'estimados' : 'declarados'}`).join('; ') || undefined, nota: a!.estimado ? 'La harina se calcula por horas; no es un peso.' : x.nota };
}

export function tarjetas(d: DatosPanel): Indicador[] {
  const p = d.periodo, falta = (id: string, nombre: string): Indicador => sinCifra({ id, nombre, unidad: 'casos', certeza: 'calculado', alcance: '', fuente: '', corte: '' }, 'lectura', 'No se pudo leer.');
  return [
    d.comercial ? indicadorVentas(d.comercial, p) : falta('ventas', 'Ventas netas'), tarjetaProduccion(d.produccion, p), d.inventario ? indicadorDisponible(d.inventario) : falta('disponible', 'Disponible para la venta'),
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
    case 'finanzas': return d.finanzas ? seccionesFinanzas(d.finanzas, p) : sin('Finanzas y rentabilidad');
    case 'pendientes': return [{ titulo: 'Pendientes', tablas: [tablaPendientes(d.pendientes?.lista ?? [])] }];
    case 'desempeno': return [...(d.desempeno ? seccionesDesempeno(d.desempeno, p) : sin('Desempeño')), ...(d.inventario ? [{ titulo: 'Confiabilidad de los registros', indicadores: [indicadorCobertura(d.inventario)] }] : [])];
    case 'riesgos': return d.inventario && d.finanzas ? [seccionRiesgos(riesgos({ pendientes: d.pendientes?.lista ?? [], pendientesLeidos: !!d.pendientes && !d.pendientes.sinLeer.includes('las alarmas'), inventario: d.inventario, lineas: d.produccion?.lineas ?? null,
      planPct: d.produccion?.cumplimiento ? resumenCumplimiento(d.produccion.cumplimiento, d.hoy).totalPct : null, finanzas: d.finanzas, periodo: p }))] : sin('Riesgos');
    default: return [
      { titulo: 'Situación de la planta', indicadores: tarjetas(d) },
      { titulo: 'Producción contra el plan', indicadores: [indicadorPlan(d.produccion?.cumplimiento ?? null, d.hoy, p), ...(d.comercial ? [coberturaVentas(d.comercial)] : []), ...(d.inventario ? [indicadorCobertura(d.inventario)] : [])], graficos: d.produccion ? graficosPlan(d.produccion.cumplimiento, d.produccion.lineas) : [] },
    ];
  }
}
function tablaPendientes(lista: Pendiente[]) { return { ...tablaAvisos('pendientes', 'Pendientes de la planta', lista, [...new Set(lista.map((p) => p.modulo))]), nota: undefined, enlace: { t: 'Abrir la bandeja', href: '/pendientes' } }; }

/** Las decisiones como tabla, para el Excel y el PDF. */
export const tablaDecisiones = (ds: Decision[]): Seccion => ({ titulo: 'Decisiones prioritarias', tablas: [{ id: 'decisiones', titulo: 'Decisiones prioritarias', nota: 'Orden: riesgo de Calidad, impacto, urgencia y fecha.',
  columnas: [{ t: 'Asunto' }, { t: 'Tipo' }, { t: 'Responsable' }, { t: 'Plazo' }, { t: 'Si no se resuelve' }], vacio: 'No hay decisiones pendientes.',
  filas: ds.map((x) => [{ t: x.titulo, enlace: x.enlace }, { t: x.naturaleza === 'gerencia' ? 'Decide Gerencia' : 'Tarea del área' }, { t: x.responsable }, { t: x.plazo, tono: x.vencido ? 'alerta' as const : undefined }, { t: x.consecuencia }]) }] });

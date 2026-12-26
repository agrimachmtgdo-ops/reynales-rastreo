/**
 * Panel gerencial · decisiones y riesgos. Se arman con los pendientes vivos y los indicadores ya calculados; aquí no se resuelve
 * nada. El orden lo fijó Gerencia: primero lo que pone en riesgo la Calidad, después el impacto, la urgencia y la fecha.
 */
import { fechaBo } from '../fechas.ts';
import type { Pendiente } from '../trabajo.ts';
import type { Decision, Seccion, Tabla } from './modelo.ts';

/** Peso: calidad 0 (sí) o 1; impacto 0 (corta ventas, producción o dinero) a 3 (orden interno). */
type Regla = { calidad?: true; impacto: 0 | 1 | 2 | 3; varios: string; consecuencia: string; /** Lo que se hace ya para que el daño no siga, antes de investigar. No es la solución ni tiene el mismo plazo. */ contener?: string };
const REGLAS: Record<string, Regla> = {
  lote_sin_liberar: { calidad: true, impacto: 0, varios: 'lotes sin liberar', consecuencia: 'Ese producto no se puede vender ni cargar.', contener: 'No cargar ni vender esos lotes hasta la decisión de Calidad.' },
  recepcion_fuera_norma: { calidad: true, impacto: 0, varios: 'recepciones de soya fuera de norma', consecuencia: 'La soya entra al proceso sin una decisión de Calidad.', contener: 'Separar esa soya y no usarla hasta la decisión de Calidad.' },
  recepcion_rechazada: { calidad: true, impacto: 1, varios: 'recepciones rechazadas', consecuencia: 'El camión y su carga esperan una respuesta.' },
  liberado_sin_inspeccion: { calidad: true, impacto: 1, varios: 'camiones liberados sin inspección', consecuencia: 'La carga viaja sin respaldo de inspección.', contener: 'Si el camión sigue en planta, no dejarlo salir. Si ya salió, ubicar la carga y avisar a Calidad.' },
  emergencia_chofer: { impacto: 0, varios: 'emergencias de choferes', consecuencia: 'Hay una persona que pidió ayuda.' },
  silo_harina_sin_contar: { impacto: 0, varios: 'silos sin contar', consecuencia: 'No se sabe cuánta harina hay ni si se puede seguir llenando.' },
  pedido_en_riesgo: { impacto: 0, varios: 'pedidos en riesgo de incumplir', consecuencia: 'La entrega puede no llegar en la fecha acordada.' },
  cxc_anticipado_sin_pago: { impacto: 0, varios: 'ventas anticipadas despachadas sin pago', consecuencia: 'La mercadería salió y el dinero no está confirmado.' },
  cxc_sin_fecha: { impacto: 1, varios: 'cuotas sin fecha de cobro', consecuencia: 'Ese dinero no entra en la liquidez proyectada.' },
  seguimiento_escalado: { impacto: 1, varios: 'camiones sin noticias', consecuencia: 'No se puede confirmar dónde está la carga ni avisar al cliente.' },
  sin_contacto: { impacto: 1, varios: 'camiones sin contacto', consecuencia: 'No se puede confirmar dónde está la carga ni avisar al cliente.' },
  requisito_pedido: { impacto: 1, varios: 'ventas sin contrato o anticipo', consecuencia: 'La venta sigue sin su respaldo.' },
  whatsapp_escalada: { impacto: 1, varios: 'consultas de clientes sin respuesta', consecuencia: 'El cliente puede comprar en otra parte.' },
  recuperacion_comercial: { impacto: 1, varios: 'oportunidades sin seguimiento', consecuencia: 'La oportunidad se enfría.' },
  camion_sin_app: { impacto: 2, varios: 'camiones en viaje sin la aplicación', consecuencia: 'Esos viajes no se pueden seguir.' },
  camion_sin_gps: { impacto: 2, varios: 'aplicaciones sin primera posición', consecuencia: 'Esos viajes no se pueden seguir.' },
  integridad: { impacto: 2, varios: 'registros que no coinciden entre módulos', consecuencia: 'Las cifras de los módulos afectados no cuadran.' },
  estiba_semana_sin_cerrar: { impacto: 2, varios: 'semanas de estiba sin cerrar', consecuencia: 'La cuadrilla no puede cobrar esa semana.' },
  estiba_sin_cuadrilla: { impacto: 2, varios: 'cargas sin cuadrilla de estiba', consecuencia: 'Ese trabajo no entra en la liquidación.' },
  mantenimiento_vencido: { impacto: 1, varios: 'mantenimientos vencidos', consecuencia: 'Aumenta la posibilidad de una parada.' },
  mercado_por_revisar: { impacto: 3, varios: 'análisis de mercado por revisar', consecuencia: 'El análisis no se usa hasta revisarlo.' },
};
const FIJAS: Record<string, Regla> = {
  'soya-sin-precio': { impacto: 0, varios: '', consecuencia: 'La deuda con el productor y el costo de producir no figuran.' },
  'por-facturar': { impacto: 0, varios: '', consecuencia: 'Esa venta no figura en cuentas por cobrar.' },
};
const OTRAS: Regla = { impacto: 2, varios: '', consecuencia: 'Sigue abierto hasta resolverlo en su pantalla.' };
const PESO = { alta: 0, media: 1, baja: 2 } as const;

/** Un renglón por asunto: los avisos del mismo tipo van juntos, con su cantidad. */
export function decisiones(lista: Pendiente[]): Decision[] {
  const grupos = new Map<string, Pendiente[]>();
  for (const p of lista) { const k = p.tipo ?? p.clave; grupos.set(k, [...(grupos.get(k) ?? []), p]); }
  return [...grupos.entries()].map(([k, ps]): Decision => {
    const r = REGLAS[k] ?? FIJAS[k] ?? OTRAS, uno = ps.length === 1, vencidos = ps.filter((p) => p.vencido).length;
    const plazo = ps.map((p) => p.plazo).filter((x): x is string => !!x).sort()[0] ?? null;
    const quienes = [...new Set(ps.map((p) => p.responsable))], enlaces = new Set(ps.map((p) => p.enlace));
    const gerencia = ps.some((p) => p.paraGerencia || p.porDesignar);
    return {
      id: k, titulo: uno || !r.varios ? ps[0]!.titulo : `${ps.length} ${r.varios}`, naturaleza: gerencia ? 'gerencia' : 'operativa', destino: ps.some((p) => p.mio) ? 'usted' : gerencia ? 'gerencia' : 'area', area: ps[0]!.modulo,
      contener: r.contener, responsable: quienes.length === 1 ? quienes[0]! : `${quienes[0]} y ${quienes.length - 1} más`,
      plazo: vencidos ? (vencidos === ps.length ? 'Fuera de plazo' : `${vencidos} fuera de plazo`) : plazo ? fechaBo(plazo) : 'Sin plazo fijado', vencido: vencidos > 0,
      consecuencia: r.consecuencia, enlace: enlaces.size === 1 ? ps[0]!.enlace : `/inicio?vista=pendientes&t=${encodeURIComponent(k)}`, accion: enlaces.size === 1 ? ps[0]!.accion : 'Ver los casos',
      orden: [r.calidad ? 0 : 1, r.impacto, vencidos ? 0 : 1 + Math.min(...ps.map((p) => PESO[p.prioridad])), plazo ?? '9999-12-31'],
    };
  }).sort((a, b) => a.orden[0] - b.orden[0] || a.orden[1] - b.orden[1] || a.orden[2] - b.orden[2] || a.orden[3].localeCompare(b.orden[3]) || a.titulo.localeCompare(b.titulo, 'es'));
}

export type NivelRiesgo = 'alto' | 'medio' | 'sin_casos' | 'sin_dato';
const NIVEL: Record<NivelRiesgo, string> = { alto: 'Alto', medio: 'Medio', sin_casos: 'Sin casos', sin_dato: 'Información insuficiente' };
/** Regla fija y trazable. La proyección es una cuenta con lo registrado, no una predicción estadística. */
export interface Riesgo { id: string; area: string; nivel: NivelRiesgo; hecho: string; proyeccion: string; horizonte: string; umbral: string; responsable: string; fuente: string; accion: string; enlace: string; resolucion: string }

/** Riesgos que salen de los avisos vivos de un tipo. */
export function riesgoDeAvisos(lista: Pendiente[], x: { id: string; area: string; tipos: string[]; uno: string; nombre: string; proyeccion: string; umbral: string; responsable: string; enlace: string; resolucion: string; leido: boolean }): Riesgo {
  const n = lista.filter((p) => p.tipo && x.tipos.includes(p.tipo)), v = n.filter((p) => p.vencido).length;
  const base = { id: x.id, area: x.area, horizonte: 'Ahora', umbral: x.umbral, responsable: n[0]?.responsable ?? x.responsable, fuente: 'Centro de alarmas', accion: 'Resolver cada caso en su pantalla', enlace: x.enlace, resolucion: x.resolucion };
  if (!x.leido) return { ...base, nivel: 'sin_dato', hecho: 'No se pudieron leer los avisos.', proyeccion: 'Información insuficiente' };
  if (!n.length) return { ...base, nivel: 'sin_casos', hecho: `Sin ${x.nombre}.`, proyeccion: 'Nada que proyectar' };
  return { ...base, nivel: v ? 'alto' : 'medio', hecho: `${n.length} ${n.length === 1 ? x.uno : x.nombre}${v ? `, ${v} fuera de plazo` : ''}.`, proyeccion: x.proyeccion };
}

const PESO_RIESGO: Record<NivelRiesgo, number> = { alto: 0, medio: 1, sin_dato: 2, sin_casos: 3 };
export function seccionRiesgos(rs: Riesgo[]): Seccion {
  const filas = [...rs].sort((a, b) => PESO_RIESGO[a.nivel] - PESO_RIESGO[b.nivel] || a.area.localeCompare(b.area, 'es'));
  const tabla: Tabla = {
    id: 'riesgos', titulo: 'Riesgos por área', nota: 'Son reglas fijas sobre datos registrados, no predicciones estadísticas. Una regla sin datos se dice; no se da por buena.',
    columnas: [{ t: 'Nivel' }, { t: 'Área' }, { t: 'Hecho' }, { t: 'Proyección' }, { t: 'Horizonte' }, { t: 'Umbral' }, { t: 'Responsable' }, { t: 'Acción' }, { t: 'Cómo se resuelve' }, { t: 'Fuente' }],
    filas: filas.map((r) => [{ t: NIVEL[r.nivel], tono: r.nivel === 'alto' ? 'alerta' : r.nivel === 'medio' ? 'atencion' : r.nivel === 'sin_casos' ? 'bien' : 'neutro' }, { t: r.area }, { t: r.hecho }, { t: r.proyeccion }, { t: r.horizonte }, { t: r.umbral }, { t: r.responsable }, { t: r.accion, enlace: r.enlace }, { t: r.resolucion }, { t: r.fuente }]),
    vacio: 'No hay reglas de riesgo.',
  };
  return { titulo: 'Riesgos', tablas: [tabla] };
}

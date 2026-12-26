/**
 * Panel gerencial · decisiones y riesgos. Se arman con los pendientes vivos y los indicadores ya calculados; aquí no se resuelve
 * nada. El orden lo fijó Gerencia (01.01): seguridad, Calidad, riesgo de parada, vencimiento comercial, exposición económica con respaldo y lo demás; dentro
 * de cada uno, impacto, urgencia, tamaño y antigüedad.
 */
import { fechaBo } from '../fechas.ts';
import { asuntos, type Pendiente } from '../trabajo.ts';
import { CLASE_DECISION, type ClaseDecision, type Decision, type Seccion, type Tabla } from './modelo.ts';

/** Impacto 0 (corta ventas, producción o dinero) a 3 (orden interno). `causa` junta tipos distintos de aviso que son un mismo problema. */
type Regla = { clase?: ClaseDecision; causa?: string; impacto: 0 | 1 | 2 | 3; varios: string; consecuencia: string; /** Lo que se hace ya para que el daño no siga, antes de investigar. No es la solución ni tiene el mismo plazo. */ contener?: string };
const REGLAS: Record<string, Regla> = {
  lote_sin_liberar: { clase: 'calidad', impacto: 0, varios: 'lotes sin liberar', consecuencia: 'Ese producto no se puede vender ni cargar.', contener: 'No cargar ni vender esos lotes hasta la decisión de Calidad.' },
  recepcion_fuera_norma: { clase: 'calidad', impacto: 0, varios: 'recepciones de soya fuera de norma', consecuencia: 'La soya entra al proceso sin una decisión de Calidad.', contener: 'Separar esa soya y no usarla hasta la decisión de Calidad.' },
  recepcion_rechazada: { clase: 'calidad', impacto: 1, varios: 'recepciones rechazadas', consecuencia: 'El camión y su carga esperan una respuesta.' },
  liberado_sin_inspeccion: { clase: 'calidad', impacto: 1, varios: 'camiones liberados sin inspección', consecuencia: 'La carga viaja sin respaldo de inspección.', contener: 'Si el camión sigue en planta, no dejarlo salir. Si ya salió, ubicar la carga y avisar a Calidad.' },
  emergencia_chofer: { clase: 'seguridad', impacto: 0, varios: 'emergencias de choferes', consecuencia: 'Hay una persona que pidió ayuda.' },
  silo_harina_sin_contar: { clase: 'parada', impacto: 0, varios: 'silos sin contar', consecuencia: 'No se sabe cuánta harina hay ni si se puede seguir llenando.' },
  pedido_en_riesgo: { clase: 'comercial', impacto: 0, varios: 'pedidos en riesgo de incumplir', consecuencia: 'La entrega puede no llegar en la fecha acordada.' },
  cxc_anticipado_sin_pago: { clase: 'economica', impacto: 0, varios: 'ventas anticipadas despachadas sin pago', consecuencia: 'La mercadería salió y el dinero no está confirmado.' },
  cxc_sin_fecha: { clase: 'economica', impacto: 1, varios: 'cuotas sin fecha de cobro', consecuencia: 'Ese dinero no entra en la liquidez proyectada.' },
  seguimiento_escalado: { causa: 'camiones', impacto: 1, varios: 'camiones sin noticias', consecuencia: 'No se puede confirmar dónde está la carga ni avisar al cliente.' },
  sin_contacto: { causa: 'camiones', impacto: 1, varios: 'camiones sin noticias', consecuencia: 'No se puede confirmar dónde está la carga ni avisar al cliente.' },
  requisito_pedido: { clase: 'economica', impacto: 1, varios: 'ventas sin contrato o anticipo', consecuencia: 'La venta sigue sin su respaldo.' },
  whatsapp_escalada: { impacto: 1, varios: 'consultas de clientes sin respuesta', consecuencia: 'El cliente puede comprar en otra parte.' },
  recuperacion_comercial: { impacto: 1, varios: 'oportunidades sin seguimiento', consecuencia: 'La oportunidad se enfría.' },
  camion_sin_app: { impacto: 2, varios: 'camiones en viaje sin la aplicación', consecuencia: 'Esos viajes no se pueden seguir.' },
  camion_sin_gps: { impacto: 2, varios: 'aplicaciones sin primera posición', consecuencia: 'Esos viajes no se pueden seguir.' },
  integridad: { impacto: 2, varios: 'registros que no coinciden entre módulos', consecuencia: 'Las cifras de los módulos afectados no cuadran.' },
  estiba_semana_sin_cerrar: { impacto: 2, varios: 'semanas de estiba sin cerrar', consecuencia: 'La cuadrilla no puede cobrar esa semana.' },
  estiba_sin_cuadrilla: { impacto: 2, varios: 'cargas sin cuadrilla de estiba', consecuencia: 'Ese trabajo no entra en la liquidación.' },
  mantenimiento_vencido: { clase: 'parada', impacto: 1, varios: 'mantenimientos vencidos', consecuencia: 'Aumenta la posibilidad de una parada.' },
  falla_motor: { clase: 'parada', impacto: 0, varios: 'fallas de motor', consecuencia: 'La línea puede parar.' },
  mercado_por_revisar: { impacto: 3, varios: 'análisis de mercado por revisar', consecuencia: 'El análisis no se usa hasta revisarlo.' },
};
const FIJAS: Record<string, Regla> = {
  'soya-sin-precio': { clase: 'economica', impacto: 0, varios: '', consecuencia: 'La deuda con el productor y el costo de producir no figuran.' },
  'por-facturar': { clase: 'economica', impacto: 0, varios: '', consecuencia: 'Esa venta no figura en cuentas por cobrar.' },
};
const OTRAS: Regla = { impacto: 2, varios: '', consecuencia: 'Sigue abierto hasta resolverlo en su pantalla.' };
const PESO = { alta: 0, media: 1, baja: 2 } as const;

const ORDEN: ClaseDecision[] = Object.keys(CLASE_DECISION) as ClaseDecision[];
/** Tamaño de un asunto con respaldo en un registro: los kilos ordenan y el texto se muestra. Sin respaldo no se inventa. */
export interface Magnitud { kg: number; texto: string }
/** Lo que el panel ve y ningún aviso dice: silos en su límite. */
export interface SilosAlLimite { codigos: string[]; exceso: number }

/** Un renglón por asunto: los avisos de una misma causa van juntos, con su cantidad. Ninguno se pierde: el enlace los abre todos. */
export function decisiones(lista: Pendiente[], { magnitudes = new Map(), silos }: { magnitudes?: Map<string, Magnitud>; silos?: SilosAlLimite } = {}): Decision[] {
  const grupos = new Map<string, Pendiente[]>();
  for (const p of lista) { const t = p.tipo ?? p.clave, k = REGLAS[t]?.causa ?? t; grupos.set(k, [...(grupos.get(k) ?? []), p]); }
  const ds = [...grupos.entries()].map(([k, ps]): Decision => {
    const tipos = [...new Set(ps.map((p) => p.tipo ?? p.clave))], r = REGLAS[tipos[0]!] ?? FIJAS[tipos[0]!] ?? OTRAS, uno = ps.length === 1, vencidos = ps.filter((p) => p.vencido).length, clase = r.clase ?? 'seguimiento', m = magnitudes.get(k);
    const plazo = ps.map((p) => p.plazo).filter((x): x is string => !!x).sort()[0] ?? null, desde = ps.map((p) => p.desde).filter((x): x is string => !!x).sort()[0] ?? null;
    const quienes = [...new Set(ps.map((p) => p.responsable))], enlaces = new Set(ps.map((p) => p.enlace)), n = r.causa ? asuntos(ps) : ps.length;
    const gerencia = ps.some((p) => p.paraGerencia || p.porDesignar);
    return {
      id: k, clase, casos: ps.length, desde, magnitud: m?.texto, titulo: uno || !r.varios ? ps[0]!.titulo : n === 1 ? ps[0]!.titulo : `${n} ${r.varios}`, naturaleza: gerencia ? 'gerencia' : 'operativa', destino: ps.some((p) => p.mio) ? 'usted' : gerencia ? 'gerencia' : 'area', area: ps[0]!.modulo,
      contener: r.contener, responsable: quienes.length === 1 ? quienes[0]! : `${quienes[0]} y ${quienes.length - 1} más`,
      plazo: vencidos ? (vencidos === ps.length ? 'Fuera de plazo' : `${vencidos} fuera de plazo`) : plazo ? fechaBo(plazo) : 'Sin plazo fijado', vencido: vencidos > 0,
      consecuencia: r.consecuencia, enlace: enlaces.size === 1 ? ps[0]!.enlace : `/inicio?vista=pendientes&t=${tipos.map(encodeURIComponent).join(',')}`, accion: enlaces.size > 1 ? 'Ver los casos' : ps[0]!.accion === 'Resolver' ? 'Abrir el caso' : ps[0]!.accion,
      orden: [ORDEN.indexOf(clase), r.impacto, vencidos ? 0 : 1 + Math.min(...ps.map((p) => PESO[p.prioridad])), m ? -m.kg : 0, desde ?? plazo ?? '9999-12-31'],
    };
  });
  if (silos?.codigos.length) {
    // El silo lleno y el silo sin contar son el mismo problema: no se sabe si se puede seguir llenando.
    const suyo = ds.find((x) => x.id === 'silo_harina_sin_contar'), base: Decision = suyo ?? { id: 'silos', clase: 'parada', casos: 0, desde: null, titulo: '', naturaleza: 'operativa', destino: 'area', area: 'Planta y Producción', responsable: 'Producción', plazo: 'Sin plazo fijado', vencido: false, consecuencia: '', enlace: '', accion: '', orden: [ORDEN.indexOf('parada'), 0, 1, 0, '9999-12-31'] };
    const d: Decision = { ...base, titulo: 'Verificar la capacidad antes de seguir llenando', magnitud: `${silos.codigos.join(' y ')} al límite en libros${silos.exceso > 0 ? ', con harina de más' : ''}`, consecuencia: `${suyo ? 'Además falta el conteo físico. ' : ''}Si no hay espacio real, la línea para o la harina se derrama.`, contener: 'Confirmar en planta a qué silo se descarga antes de seguir.', enlace: '/produccion/silos/existencias', accion: 'Ver silos' };
    if (suyo) ds[ds.indexOf(suyo)] = d; else ds.push(d);
  }
  const c = (a: Decision['orden'], b: Decision['orden']) => a[0] - b[0] || a[1] - b[1] || a[2] - b[2] || a[3] - b[3] || a[4].localeCompare(b[4]);
  return ds.sort((a, b) => c(a.orden, b.orden) || a.titulo.localeCompare(b.titulo, 'es') || a.id.localeCompare(b.id));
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

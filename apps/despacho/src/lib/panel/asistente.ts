/**
 * Asistente gerencial (PG-04) · respuestas por reglas, dentro del ERP. No usa inteligencia artificial ni envía nada afuera: busca palabras en la
 * pregunta y responde con los mismos indicadores de la pantalla, con su fuente, su corte y lo que falta para que sea definitivo.
 */
import { DESTINO, etiqueta, textoPartes, textoValor, type Decision, type Indicador, type Seccion } from './modelo.ts';

export interface Respuesta { titulo: string; frases: string[]; fuentes: { t: string; corte: string; enlace?: string }[]; supuestos: string[] }
type Tema = { id: string; pregunta: string; claves: RegExp; ids: RegExp };
const llano = (t: string) => t.normalize('NFD').replace(/[̀-ͯ]/g, '').toLowerCase();

export const TEMAS: Tema[] = [
  { id: 'decidir', pregunta: '¿Qué debo decidir hoy?', claves: /decid|priorid|urgent|importante|hacer hoy|pendiente/, ids: /^$/ },
  { id: 'margen', pregunta: '¿Cuál es el margen?', claves: /margen|rentab|ganancia|utilidad|costo/, ids: /^margen$/ },
  { id: 'caja', pregunta: '¿Cuánto dinero hay?', claves: /caja|banco|dinero|efectivo|liquidez|plata/, ids: /^caja$/ },
  { id: 'cobrar', pregunta: '¿Cuánto nos deben?', claves: /cobrar|deben|cartera|deuda de cliente|moros/, ids: /^cobrar(-historico)?$/ },
  { id: 'pagar', pregunta: '¿Cuánto debemos?', claves: /pagar|debemos|proveedor|obligacion/, ids: /^(pagar|sin-precio)$/ },
  { id: 'disponible', pregunta: '¿Cuánto producto se puede vender?', claves: /disponible|stock|existencia|inventario|puedo vender|se puede vender|silo/, ids: /^(disponible|terminado|cobertura)$/ },
  { id: 'produccion', pregunta: '¿Cómo va la producción contra el plan?', claves: /produc|plan|turno|harina|leche/, ids: /^(produccion-.*|plan)$/ },
  { id: 'despachos', pregunta: '¿Cuánto se despachó?', claves: /despach|camion|salida|entreg/, ids: /^(despachos|cobertura-comercial)$/ },
  { id: 'ventas', pregunta: '¿Cuánto se vendió?', claves: /venta|vendi|factur/, ids: /^ventas(-locales)?$/ },
];
/** Texto máximo de la pregunta. */
export const MAX_PREGUNTA = 200;

const frase = (i: Indicador): string => (i.valor === null ? `${i.nombre}: ${textoValor(i).toLowerCase()}. ${i.nota ?? ''}`
  : `${i.nombre}: ${textoValor(i)}${i.ademas ? ` ${i.ademas}` : ''} (${etiqueta(i).toLowerCase()}). ${[textoPartes(i) ? `${textoPartes(i)}.` : '', i.alcance ? `${i.alcance}.` : '', i.meta ? `${i.meta}.` : '', i.nota ?? '', i.comparacion ? `${i.comparacion}.` : ''].filter(Boolean).join(' ')}`).trim();

export function responder(pregunta: string, secciones: Seccion[], decisiones: Decision[], completos = true): Respuesta | null {
  const q = llano(pregunta.slice(0, MAX_PREGUNTA)), tema = TEMAS.find((t) => t.claves.test(q));
  if (!tema) return null;
  if (tema.id === 'decidir') return {
    titulo: tema.pregunta, frases: decisiones.length ? decisiones.slice(0, 5).map((d, i) => `${i + 1}. ${d.titulo}. ${d.destino === 'area' ? `Lo resuelve ${d.responsable}` : DESTINO[d.destino]}. ${d.plazo}. ${d.consecuencia}${d.contener ? ` Contener ahora: ${d.contener}` : ''}`) : [completos ? 'No hay pendientes abiertos.' : 'No se pudieron leer todos los pendientes.'],
    fuentes: decisiones.slice(0, 5).map((d) => ({ t: d.titulo, corte: 'Situación actual', enlace: d.enlace })), supuestos: ['El orden es fijo: seguridad, Calidad, riesgo de parada, entrega comercial, exposición económica y lo demás.', ...(completos ? [] : ['La lista puede estar incompleta: no se pudieron leer todos los pendientes.'])],
  };
  const is = secciones.flatMap((s) => s.indicadores ?? []).filter((i, n, xs) => tema.ids.test(i.id) && xs.findIndex((x) => x.id === i.id) === n);
  if (!is.length) return { titulo: tema.pregunta, frases: ['Información insuficiente: ese dato no está en este período o no se pudo leer.'], fuentes: [], supuestos: [] };
  return { titulo: tema.pregunta, frases: is.map(frase), fuentes: is.filter((i) => i.fuente).map((i) => ({ t: i.fuente, corte: i.corte, enlace: i.enlace })), supuestos: is.some((i) => i.falta || i.certeza === 'estimado' || i.certeza === 'mixto') ? ['Hay cifras estimadas o pendientes de validación: no las use como definitivas.'] : [] };
}

/** Mensaje de WhatsApp en vista previa. No se envía ni se guarda. A un grupo nunca van montos, nombres de personas ni existencias: en el grupo hay quienes cuentan a ciegas. */
export const CONTENIDOS = [{ id: 'operacion', texto: 'Producción y despachos' }, { id: 'decisiones', texto: 'Decisiones prioritarias' }, { id: 'finanzas', texto: 'Finanzas' }] as const;
const FINANZAS = /^(ventas|ventas-locales|caja|cobrar|pagar|margen)$/;
/** Lo único que puede ir a un grupo. Es una lista de lo permitido: un indicador nuevo queda afuera hasta que alguien lo agregue aquí. */
const EN_GRUPO = /^(produccion-(harina|leche)|despachos)$/;
export function mensajeWhatsApp({ planta, periodo, grupo, contenidos, indicadores, decisiones }: { planta: string; periodo: string; grupo: boolean; contenidos: string[]; indicadores: Indicador[]; decisiones: Decision[] }): string {
  const linea = (i: Indicador) => `• ${i.nombre}: ${textoValor(i)}${i.valor !== null ? ` (${etiqueta(i).toLowerCase()})` : ''}`;
  const partes = [`*Resumen de ${planta}*`, periodo];
  if (contenidos.includes('operacion')) partes.push('', ...indicadores.filter((i) => (grupo ? EN_GRUPO.test(i.id) : !FINANZAS.test(i.id))).map(linea));
  if (contenidos.includes('finanzas') && !grupo) partes.push('', ...indicadores.filter((i) => FINANZAS.test(i.id)).map(linea));
  // El título de un aviso puede nombrar a un cliente o a una persona: al grupo solo va el módulo.
  if (contenidos.includes('decisiones')) partes.push('', '*Por decidir*', ...(decisiones.length ? decisiones.slice(0, 5).map((d, i) => `${i + 1}. ${grupo ? `Un asunto de ${d.area}` : d.titulo} (${d.plazo.toLowerCase()})`) : ['Sin asuntos abiertos.']));
  return partes.join('\n');
}

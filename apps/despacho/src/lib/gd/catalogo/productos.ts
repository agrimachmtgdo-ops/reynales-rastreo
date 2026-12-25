/**
 * Qué es cada renglón de una factura. El catálogo del ERP es la fuente principal; aquí, sin conexión, vale lo que Gerencia autorizó en el catálogo del
 * equipo. Un nombre que no está autorizado recibe a lo sumo una sugerencia, que una persona confirma: ninguna clase se da por cierta por parecido.
 */
import { llano } from '../lectura/texto.ts';

export type Clase = 'terminado' | 'materia_prima' | 'subproducto' | 'servicio_procesamiento' | 'servicio_transporte' | 'otro_servicio' | 'sin_clasificar';
export const CLASE: Record<Clase, string> = { terminado: 'Producto terminado', materia_prima: 'Materia prima comercializada', subproducto: 'Subproducto vendido', servicio_procesamiento: 'Servicio de procesamiento', servicio_transporte: 'Servicio de transporte', otro_servicio: 'Otro servicio', sin_clasificar: 'Producto por clasificar' };
/** Un servicio suma ingreso, nunca volumen vendido. */
export const esServicio = (c: Clase): boolean => c.includes('servicio');
export interface Clasificado { producto: string; clase: Clase; desde: string; autoriza: string }
/** El nombre sin lo que no distingue un producto de otro: acentos, puntuación, «soja» por «soya», el nombre científico y la presentación. */
export const denominacion = (t: string): string => llano(t).replace(/\s+/g, ' ').replace(/\bSOJA\b/g, 'SOYA').replace(/GLYCINE MAX|ARACHIS HYPOGAEA|SESAMUM INDICUM|VIGNA RADIATA/g, '').replace(/\b(EN )?\d{1,6} (BOLSAS?|SACOS?|BIG ?BAGS?) DE \d{1,4}([.,]\d{1,3})? ?(KGS?|KILOS?|KILOGRAMOS?)\b( C\/?U)?/g, '').replace(/[^A-Z0-9]+/g, ' ').trim();
const SERVICIO = /^(SERVICIOS?|MAQUILA|FLETES?|TRANSPORTE|PROCESAMIENTO|SELECCION|BLANCHEADO|LIMPIEZA|SECADO|PELADO|DESCASCARADO|MOLIENDA|EXTRUSION|PRENSADO|CLASIFICACION|CALIBRADO|ENVASADO) ?/;
const PROCESO = /\b(MAQUILA|PROCES|SELECCI|LIMPIEZA|SECADO|EXTRUS|PRENSAD|MOLIENDA|BLANCHEAD|DESCASCAR|PELADO|CLASIFIC|CALIBR|ENVASAD)/;
/** clase: la que ya dio la lectura, por la unidad «servicio» o por cómo empieza el nombre. */
export function clasificar(l: { descripcion: string; clase: 'producto' | 'servicio' }, fecha: string, autorizados: Clasificado[]): { clase: Clase; por: 'autorizada' | 'sugerida' | '' } {
  const d = denominacion(l.descripcion); const a = autorizados.find((x) => x.producto === d && x.clase !== 'sin_clasificar' && !!x.autoriza.trim() && x.desde <= fecha); if (a) return { clase: a.clase, por: 'autorizada' };
  if (l.clase !== 'servicio' && !SERVICIO.test(d)) return { clase: 'sin_clasificar', por: '' }; return { clase: /\b(FLETES?|TRANSPORTE|ACARREO)\b/.test(d) ? 'servicio_transporte' : PROCESO.test(d) ? 'servicio_procesamiento' : 'otro_servicio', por: 'sugerida' };
}

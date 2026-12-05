/** Prospectos comerciales (W3a): etapas del embudo, motivos de pérdida y etiquetas. */

export const ETAPAS = [
  { id: 'nuevo', nombre: 'Nuevo', clase: 'oro' },
  { id: 'contactado', nombre: 'Contactado', clase: 'gris' },
  { id: 'calificado', nombre: 'Calificado', clase: 'verde' },
  { id: 'cotizado', nombre: 'Cotizado', clase: 'azul' },
  { id: 'ganado', nombre: 'Ganado', clase: 'verde' },
  { id: 'perdido', nombre: 'Perdido', clase: 'gris' },
] as const;
export type Etapa = (typeof ETAPAS)[number]['id'];
export const nombreEtapa = (e: string) => ETAPAS.find((x) => x.id === e)?.nombre ?? e;
export const claseEtapa = (e: string) => ETAPAS.find((x) => x.id === e)?.clase ?? 'gris';

/** Motivos fijos de pérdida (decisión 2 del plan W3). */
export const MOTIVOS = [
  { id: 'precio', nombre: 'Precio' },
  { id: 'plazo', nombre: 'Plazo de entrega' },
  { id: 'calidad', nombre: 'Calidad o especificación' },
  { id: 'sin_respuesta', nombre: 'Sin respuesta' },
  { id: 'otro_proveedor', nombre: 'Compró a otro' },
  { id: 'otro', nombre: 'Otro' },
] as const;
export const nombreMotivo = (m: string | null) => MOTIVOS.find((x) => x.id === m)?.nombre ?? '';

export const ORIGENES = [
  { id: 'whatsapp', nombre: 'WhatsApp' },
  { id: 'referido', nombre: 'Referido' },
  { id: 'feria', nombre: 'Feria' },
  { id: 'web', nombre: 'Web' },
  { id: 'visita', nombre: 'Visita' },
  { id: 'otro', nombre: 'Otro' },
] as const;
export const nombreOrigen = (o: string) => ORIGENES.find((x) => x.id === o)?.nombre ?? o;

export const TEMPERATURAS = [
  { id: 'caliente', nombre: 'Caliente', clase: 'rojo' },
  { id: 'calificado', nombre: 'Calificado', clase: 'verde' },
  { id: 'por_aclarar', nombre: 'Por aclarar', clase: 'oro' },
] as const;
export const nombreTemperatura = (t: string) => TEMPERATURAS.find((x) => x.id === t)?.nombre ?? t;
export const claseTemperatura = (t: string) => TEMPERATURAS.find((x) => x.id === t)?.clase ?? 'gris';

export const PAISES = ['Bolivia', 'Perú', 'Chile', 'Argentina', 'Brasil', 'Paraguay', 'Otro'];
export const INCOTERMS = ['EXW', 'FCA', 'CPT', 'CIP', 'DAP', 'DPU', 'DDP', 'FAS', 'FOB', 'CFR', 'CIF'];

/** Días sin movimiento a partir de los cuales se avisa (decisión 4 del plan W3). */
export const DIAS_AVISO = 15;
/** Días sin movimiento tras los cuales la revisión diaria lo pasa a perdido «sin respuesta». */
export const DIAS_PERDIDO = 60;

/** Prospectos que siguen abiertos (no cotizados, ganados ni perdidos) pueden quedar «sin movimiento». */
export const esAbierto = (estado: string) => estado === 'nuevo' || estado === 'contactado' || estado === 'calificado';

export const diasDesde = (iso: string, ahora = Date.now()) => Math.max(0, Math.floor((ahora - new Date(iso).getTime()) / 86400000));

export const FILTROS_PROSPECTOS = ['mios', 'sinasignar', 'todos', 'quietos'] as const;
export type FiltroProspectos = (typeof FILTROS_PROSPECTOS)[number];

export interface Prospecto {
  id: string;
  empresa: string | null;
  nit: string | null;
  pais: string | null;
  ciudad: string | null;
  origen: string;
  producto_id: string | null;
  camiones_mes: number | null;
  incoterm: string | null;
  lugar_id: string | null;
  temperatura: string;
  estado: string;
  motivo_perdido: string | null;
  nota_perdido: string | null;
  nota: string | null;
  comercial_id: string | null;
  cliente_id: string | null;
  conversacion_id: string | null;
  estado_desde: string;
  movimiento_en: string;
  creado_en: string;
}
export const COLUMNAS_PROSPECTO =
  'id, empresa, nit, pais, ciudad, origen, producto_id, camiones_mes, incoterm, lugar_id, temperatura, estado, motivo_perdido, nota_perdido, nota, comercial_id, cliente_id, conversacion_id, estado_desde, movimiento_en, creado_en';

export interface ContactoProspecto { id: string; nombre: string; cargo: string | null; telefono: string | null; correo: string | null; principal: boolean }

/** Teléfono en dígitos → «+51 987 654 321» (agrupado de a tres después del código). */
export function telefonoLegible(t: string | null | undefined): string {
  if (!t) return '';
  const d = t.replace(/\D/g, '');
  const cod = d.startsWith('591') ? 3 : d.startsWith('51') || d.startsWith('56') || d.startsWith('54') || d.startsWith('55') ? 2 : 0;
  if (!cod) return `+${d}`;
  const resto = d.slice(cod).replace(/(\d{3})(?=\d)/g, '$1 ');
  return `+${d.slice(0, cod)} ${resto}`;
}

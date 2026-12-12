/** Bandeja de WhatsApp comercial (W2b): textos y formatos compartidos. */

export type TipoContacto = 'cliente' | 'prospecto' | 'proveedor' | 'transportista' | 'interno' | 'otro';
export const TIPOS_CONTACTO: { id: TipoContacto; nombre: string }[] = [
  { id: 'cliente', nombre: 'Cliente' },
  { id: 'prospecto', nombre: 'Prospecto' },
  { id: 'proveedor', nombre: 'Proveedor' },
  { id: 'transportista', nombre: 'Transportista' },
  { id: 'interno', nombre: 'Interno' },
  { id: 'otro', nombre: 'Otro' },
];
export const nombreTipo = (t: string | null) => TIPOS_CONTACTO.find((x) => x.id === t)?.nombre ?? 'Sin clasificar';
/** Sin clasificar, cliente y prospecto cuentan para la meta (igual que wa_cuenta_meta en la base). */
export const cuentaMeta = (t: string | null) => t == null || t === 'cliente' || t === 'prospecto';

export type Filtro = 'sin' | 'mias' | 'sinasignar' | 'todas' | 'archivo';
export const FILTROS: Filtro[] = ['sin', 'mias', 'sinasignar', 'todas', 'archivo'];

/** «+591 633 65043» o «+51 944 532 710»: legible, con el código de país. */
export function telefonoLegible(tel: string | null): string {
  if (!tel) return 'Número oculto';
  if (tel.startsWith('591') && tel.length === 11) return `+591 ${tel.slice(3, 6)} ${tel.slice(6)}`;
  if (tel.startsWith('51') && tel.length === 11) return `+51 ${tel.slice(2, 5)} ${tel.slice(5, 8)} ${tel.slice(8)}`;
  return `+${tel}`;
}
export function paisDe(tel: string | null): string | null {
  if (!tel) return null;
  if (tel.startsWith('591')) return 'Bolivia';
  if (tel.startsWith('51')) return 'Perú';
  if (tel.startsWith('56')) return 'Chile';
  if (tel.startsWith('55')) return 'Brasil';
  if (tel.startsWith('54')) return 'Argentina';
  if (tel.startsWith('595')) return 'Paraguay';
  return null;
}

export function iniciales(nombre: string | null, tel: string | null): string {
  const limpio = (nombre ?? '').replace(/[^\p{L}\s]/gu, ' ').trim();
  if (limpio) {
    const p = limpio.split(/\s+/);
    return ((p[0]?.[0] ?? '') + (p[1]?.[0] ?? '')).toUpperCase();
  }
  return tel ? `+${tel.startsWith('591') ? '591' : tel.slice(0, 2)}` : '?';
}

/** «34 min», «2 h 05 min». */
export function minutosLegibles(min: number): string {
  const m = Math.max(0, Math.floor(min));
  if (m < 60) return `${m} min`;
  return `${Math.floor(m / 60)} h ${String(m % 60).padStart(2, '0')} min`;
}

const ZONA = 'America/La_Paz';
export const horaLaPaz = (iso: string) =>
  new Intl.DateTimeFormat('es-BO', { timeZone: ZONA, hour: '2-digit', minute: '2-digit', hour12: false }).format(new Date(iso));
export const fechaLaPaz = (iso: string) => new Intl.DateTimeFormat('en-CA', { timeZone: ZONA }).format(new Date(iso));
/** Hora si es de hoy; si no, «lun 7» o «7/11». */
export function momentoCorto(iso: string, hoy: string): string {
  const f = fechaLaPaz(iso);
  if (f === hoy) return horaLaPaz(iso);
  const d = new Date(iso);
  const dias = (Date.parse(hoy) - Date.parse(f)) / 86400000;
  if (dias < 7) return new Intl.DateTimeFormat('es-BO', { timeZone: ZONA, weekday: 'short', day: 'numeric' }).format(d);
  return new Intl.DateTimeFormat('es-BO', { timeZone: ZONA, day: 'numeric', month: 'numeric' }).format(d);
}
export function diaLegible(iso: string, hoy: string): string {
  const f = fechaLaPaz(iso);
  if (f === hoy) return 'Hoy';
  const dias = Math.round((Date.parse(hoy) - Date.parse(f)) / 86400000);
  if (dias === 1) return 'Ayer';
  return new Intl.DateTimeFormat('es-BO', { timeZone: ZONA, weekday: 'long', day: 'numeric', month: 'long' }).format(new Date(iso));
}

/** Texto corto de un mensaje para la lista. */
export function resumenMensaje(m: { direccion: string; tipo: string; texto: string | null; nombre_archivo: string | null; estado?: string | null }): string {
  const marca = m.direccion === 'saliente' ? `${m.estado === 'leido' ? '✓✓' : m.estado === 'entregado' ? '✓✓' : m.estado === 'fallido' ? '⚠' : '✓'} Usted: ` : '';
  if (m.texto) return marca + m.texto;
  const adj: Record<string, string> = { image: 'Foto', document: 'Documento', audio: 'Audio', video: 'Video', sticker: 'Sticker', location: 'Ubicación', contacts: 'Contacto' };
  return marca + (m.nombre_archivo ? `Adjunto: ${m.nombre_archivo}` : adj[m.tipo] ?? 'Mensaje');
}

export const ETIQUETA_ADJUNTO: Record<string, string> = {
  image: 'Foto', document: 'Documento', audio: 'Audio', video: 'Video', sticker: 'Sticker',
};
export function tamanoLegible(bytes: number | null): string {
  if (bytes == null) return '';
  if (bytes < 1024 * 1024) return `${Math.max(1, Math.round(bytes / 1024))} KB`;
  return `${(bytes / 1024 / 1024).toFixed(1).replace('.', ',')} MB`;
}

// ── A1: horario con tramos (almuerzo) y análisis 24/7 ───────────────────────────────────────

export type Tramo = [string, string];
/** Tramos de un día: acepta el formato anterior ["08:00","18:00"] y el nuevo [["08:00","12:00"],["14:00","18:00"]]. */
export function tramosDe(dato: unknown): Tramo[] {
  if (!Array.isArray(dato) || dato.length === 0) return [];
  if (typeof dato[0] === 'string') return dato.length >= 2 ? [[String(dato[0]), String(dato[1])]] : [];
  return dato.filter((t): t is Tramo => Array.isArray(t) && t.length >= 2).map((t) => [String(t[0]), String(t[1])]);
}
const horaSimple = (h: string) => h.replace(/^0/, '').replace(/:00$/, '');
/** «Lun a vie 8–12 y 14–18 · sáb 8–12». */
export function horarioTexto(horario: Record<string, unknown> | null | undefined): string {
  const DIAS = ['lun', 'mar', 'mié', 'jue', 'vie', 'sáb', 'dom'];
  const textos = DIAS.map((_, i) => tramosDe(horario?.[String(i + 1)]).map(([a, b]) => `${horaSimple(a)}–${horaSimple(b)}`).join(' y '));
  const partes: string[] = [];
  for (let i = 0; i < 7; i++) {
    if (!textos[i]) continue;
    let j = i;
    while (j + 1 < 7 && textos[j + 1] === textos[i]) j++;
    const dias = j === i ? DIAS[i] : `${DIAS[i]} a ${DIAS[j]}`;
    partes.push(`${dias} ${textos[i]}`);
    i = j;
  }
  const t = partes.join(' · ');
  return t ? t.charAt(0).toUpperCase() + t.slice(1) : 'sin horario cargado';
}

export type Intencion = 'cotizar' | 'pedido' | 'consulta_envio' | 'consulta_pago' | 'reclamo' | 'documentos' | 'informacion' | 'cierre' | 'proveedor' | 'interno' | 'otro';
export const INTENCIONES: { id: Intencion; nombre: string }[] = [
  { id: 'cotizar', nombre: 'Quiere cotizar' },
  { id: 'pedido', nombre: 'Pedido o carga' },
  { id: 'consulta_envio', nombre: 'Consulta su envío' },
  { id: 'consulta_pago', nombre: 'Consulta de pago' },
  { id: 'reclamo', nombre: 'Reclamo' },
  { id: 'documentos', nombre: 'Documentos' },
  { id: 'informacion', nombre: 'Información' },
  { id: 'cierre', nombre: 'Agradece o confirma' },
  { id: 'proveedor', nombre: 'Proveedor' },
  { id: 'interno', nombre: 'Interno' },
  { id: 'otro', nombre: 'Otro' },
];
export const nombreIntencion = (i: string | null) => INTENCIONES.find((x) => x.id === i)?.nombre ?? '—';
export const PRIORIDADES = [
  { id: 'urgente', nombre: 'Urgente' }, { id: 'normal', nombre: 'Normal' }, { id: 'no_requiere', nombre: 'No requiere respuesta' },
] as const;
export const nombrePrioridad = (p: string | null) => PRIORIDADES.find((x) => x.id === p)?.nombre ?? '—';
export const CAMPOS_COTIZAR = [
  { id: 'producto', nombre: 'Producto' }, { id: 'volumen', nombre: 'Volumen' }, { id: 'destino', nombre: 'Destino' },
  { id: 'incoterm', nombre: 'Incoterm' }, { id: 'presentacion', nombre: 'Presentación' },
] as const;

export type Analisis = {
  id: string; conversacion_id: string; hasta_momento: string; mensajes: number; fuera_horario: boolean;
  resumen: string | null; intencion: Intencion | null; prioridad: 'urgente' | 'normal' | 'no_requiere' | null; motivo_prioridad: string | null;
  tipo_sugerido: TipoContacto | null; confianza: number | null; pais: string | null; idioma: string | null;
  datos: Partial<Record<(typeof CAMPOS_COTIZAR)[number]['id'], string>>; accion: string | null; analizado_en: string | null;
  correccion: { prioridad?: string; intencion?: string; tipo?: string; nota?: string } | null;
};
export const COLUMNAS_ANALISIS = 'id, conversacion_id, hasta_momento, mensajes, fuera_horario, resumen, intencion, prioridad, motivo_prioridad, tipo_sugerido, confianza, pais, idioma, datos, accion, analizado_en, correccion';
/** Prioridad que vale: la corregida por una persona, si la hay. */
export const prioridadDe = (a: Analisis | undefined) => (a?.correccion?.prioridad ?? a?.prioridad ?? null) as Analisis['prioridad'];
export const intencionDe = (a: Analisis | undefined) => (a?.correccion?.intencion ?? a?.intencion ?? null) as Intencion | null;

export type EstadoAnalisis = {
  activo: boolean; modelo: string | null; limite_usd: number; solo_sugerir_hasta: string | null; apagado_motivo: string | null;
  gasto_mes: number; analizados_hoy: number; analizados_mes: number; corregidos_mes: number; errores_hoy: number;
  ultimo_error: string | null; puede_configurar: boolean;
  /** Entrega 2: gasto por partes, mensajes que quedaron sin analizar y horario en una frase. */
  gasto_analisis?: number; gasto_audios?: number; sin_analizar?: number; horario_texto?: string | null;
};
/** Entrega 2: conversación cuyo último análisis falló 3 veces (espera «Reintentar»). */
export type AnalisisFallido = { conversacion_id: string; analisis_id: string; mensajes: number; error: string | null };
export type ResumenCerrado = {
  desde: string; hasta: string | null; conversaciones: number; urgentes: number; cotizar: number; envio_pago: number; reclamos: number; no_requiere: number;
};
export const dolares = (n: number) => `US$ ${n.toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;

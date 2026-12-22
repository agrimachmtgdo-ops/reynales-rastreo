/**
 * Atención comercial por WhatsApp (encargo v3.1, PR 2): textos, orden y cifras de «Mi turno», del panel de solicitudes
 * y del tablero de atención. Sin acceso a la base (las funciones de la base son wa_mi_turno, wa_tablero_atencion…).
 */

export type Intencion = 'precio' | 'pedido' | 'informacion';
export type EstadoSolicitud = 'abierta' | 'esperando_dato' | 'precio_enviado' | 'pedido' | 'postergada' | 'perdida' | 'descartada';

/** Una fila de wa_mi_turno(): una solicitud abierta o una conversación «por revisar». */
export type FilaTurno = {
  tipo: 'solicitud' | 'por_revisar';
  solicitud_id: string | null;
  conversacion_id: string | null;
  contacto: string | null;
  telefono: string | null;
  intencion: Intencion | null;
  estado: string;
  producto: string | null;
  responsable_id: string | null;
  responsable: string | null;
  abierta_en: string;
  vence: string | null;
  minutos_restantes: number | string | null;
  minutos_calendario: number | string | null;
  insistencias: number;
  por_relevo: boolean;
  proxima_accion: string;
  dato_pedido: string | null;
  version: number | null;
  atencion_util: boolean;
};

/** Una solicitud tal como la lee el panel de la conversación. */
export type Solicitud = {
  id: string;
  conversacion_id: string | null;
  intencion: Intencion;
  estado: EstadoSolicitud;
  datos: Record<string, string | undefined> | null;
  responsable_id: string | null;
  abierta_en: string;
  primera_respuesta_en: string | null;
  atencion_util_en: string | null;
  vence_respuesta: string;
  vence_precio: string | null;
  minutos_pausados: number | string;
  pausada_desde: string | null;
  dato_pedido: string | null;
  precio_enviado_en: string | null;
  insistencias: number;
  cotizacion_id: string | null;
  motivo_cierre: string | null;
  nota_cierre: string | null;
  fecha_postergada: string | null;
  cerrada_en: string | null;
  origen: 'ia' | 'manual' | 'llamada';
  version: number;
};

export const INTENCION_TEXTO: Record<Intencion, string> = { precio: 'Precio', pedido: 'Pedido', informacion: 'Información' };

export const ESTADO_TEXTO: Record<EstadoSolicitud, string> = {
  abierta: 'Abierta', esperando_dato: 'Esperando un dato', precio_enviado: 'Precio enviado', pedido: 'Pedido',
  postergada: 'Postergada', perdida: 'Perdida', descartada: 'Descartada',
};

/** Motivos de pérdida: los mismos de prospectos.motivo_perdido (la base rechaza otros). */
export const MOTIVOS_PERDIDA = [
  { id: 'precio', nombre: 'Precio' },
  { id: 'plazo', nombre: 'Plazo de entrega' },
  { id: 'calidad', nombre: 'Calidad' },
  { id: 'sin_respuesta', nombre: 'El cliente no respondió' },
  { id: 'otro_proveedor', nombre: 'Compró a otro proveedor' },
  { id: 'otro', nombre: 'Otro (escribir)' },
] as const;

export const estaAbierta = (e: string) => e === 'abierta' || e === 'esperando_dato';

/** «45 min», «2 h 05 min» (minutos enteros, nunca negativos). */
export function duracion(min: number): string {
  const m = Math.max(0, Math.round(min));
  if (m < 60) return `${m} min`;
  return `${Math.floor(m / 60)} h ${String(m % 60).padStart(2, '0')} min`;
}

export type Plazo = { texto: string; tono: 'ok' | 'pronto' | 'atrasada' | 'pausada' | 'ninguno' };

/**
 * Plazo de una fila: «Faltan 12 min», «Atrasada 1 h 05 min» (en rojo) o «Esperando el dato del cliente».
 * Los minutos son de horario de atención (los calcula la base).
 */
export function plazoTexto(minutosRestantes: number | string | null | undefined, estado?: string): Plazo {
  if (estado === 'esperando_dato') return { texto: 'Pausada: esperando el dato del cliente', tono: 'pausada' };
  if (minutosRestantes == null || minutosRestantes === '') return { texto: 'Sin plazo', tono: 'ninguno' };
  const m = Number(minutosRestantes);
  if (!Number.isFinite(m)) return { texto: 'Sin plazo', tono: 'ninguno' };
  if (m <= -1) return { texto: `Atrasada ${duracion(-m)}`, tono: 'atrasada' };
  if (m < 1) return { texto: 'Vence ahora', tono: 'pronto' };
  return { texto: `Faltan ${duracion(m)}`, tono: m <= 5 ? 'pronto' : 'ok' };
}

/** Orden de «Mi turno»: lo que vence antes primero (sin plazo al final), después más insistencias, después lo más antiguo. */
export function compararTurno(a: FilaTurno, b: FilaTurno): number {
  const va = a.vence ? Date.parse(a.vence) : Number.POSITIVE_INFINITY;
  const vb = b.vence ? Date.parse(b.vence) : Number.POSITIVE_INFINITY;
  if (va !== vb) return va - vb;
  if ((b.insistencias ?? 0) !== (a.insistencias ?? 0)) return (b.insistencias ?? 0) - (a.insistencias ?? 0);
  return Date.parse(a.abierta_en) - Date.parse(b.abierta_en);
}

export function ordenarTurno(filas: FilaTurno[]): FilaTurno[] {
  return [...filas].sort(compararTurno);
}

/** Título de una fila de «Mi turno»: «Precio · harina integral», «Por revisar». */
export function tituloTurno(f: FilaTurno): string {
  if (f.tipo === 'por_revisar') return 'Por revisar';
  const base = f.intencion ? INTENCION_TEXTO[f.intencion] : 'Consulta';
  return f.producto ? `${base} · ${f.producto}` : base;
}

/** Líneas de ayuda de una fila (relevo, insistencias, dato pedido). */
export function detallesTurno(f: FilaTurno): string[] {
  const d: string[] = [];
  if (f.por_relevo) d.push('Te llegó por relevo');
  if (f.insistencias > 0) d.push(f.insistencias === 1 ? 'El cliente insistió 1 vez' : `El cliente insistió ${f.insistencias} veces`);
  if (f.estado === 'esperando_dato' && f.dato_pedido) d.push(`Se pidió: ${f.dato_pedido}`);
  if (f.tipo === 'por_revisar') d.push('Sin solicitud: la IA no la clasificó todavía');
  return d;
}

/** Resumen de la cabecera de «Mi turno»: cuántas, cuántas atrasadas y cuántas por relevo. */
export function resumenTurno(filas: FilaTurno[]): { total: number; atrasadas: number; relevo: number; porRevisar: number } {
  return {
    total: filas.length,
    atrasadas: filas.filter((f) => plazoTexto(f.minutos_restantes, f.estado).tono === 'atrasada').length,
    relevo: filas.filter((f) => f.por_relevo).length,
    porRevisar: filas.filter((f) => f.tipo === 'por_revisar').length,
  };
}

/** B3 · Autor de un mensaje saliente: el nombre de quien envió desde el panel, el celular o «automático». */
export function autorSaliente(
  m: { direccion: string; origen: string; enviado_por: string | null; texto?: string | null },
  nombre: (id: string | null) => string | undefined,
  esAutoCelular: (texto: string | null | undefined) => boolean = () => false,
): string | null {
  if (m.direccion !== 'saliente') return null;
  if (m.origen === 'historial') return 'historial';
  if (m.origen === 'panel') return m.enviado_por ? `${nombre(m.enviado_por) ?? 'Equipo'} (panel)` : 'automático';
  if (m.origen === 'celular') return esAutoCelular(m.texto) ? 'automático del celular' : 'desde el celular (autor desconocido)';
  return null;
}

/** Igual que wa_es_auto_celular de la base: el texto empieza con alguna de las frases (sin mayúsculas ni espacios al inicio). */
export function esAutoCelular(texto: string | null | undefined, frases: readonly string[]): boolean {
  const t = (texto ?? '').replace(/^\s+/, '').toLowerCase();
  if (!t) return false;
  return frases.some((f) => f.trim() !== '' && t.startsWith(f.replace(/^\s+/, '').toLowerCase()));
}

/** Plazos de una solicitud para el panel: respuesta y precio, con lo pausado. */
export function plazosSolicitud(s: Solicitud, ahora = Date.now()): string[] {
  const l: string[] = [];
  const hora = (iso: string) => new Intl.DateTimeFormat('es-BO', { timeZone: 'America/La_Paz', day: '2-digit', month: '2-digit', year: 'numeric', hour: '2-digit', minute: '2-digit', hour12: false }).format(new Date(iso));
  if (s.atencion_util_en) l.push(`Atendida ${hora(s.atencion_util_en)}`);
  else l.push(`${Date.parse(s.vence_respuesta) < ahora ? 'Respuesta vencida' : 'Responder antes de las'} ${hora(s.vence_respuesta)}`);
  if (s.intencion === 'precio') {
    if (s.precio_enviado_en) l.push(`Precio enviado ${hora(s.precio_enviado_en)}`);
    else if (s.pausada_desde) l.push('Plazo de precio en pausa');
    else if (s.vence_precio) l.push(`${Date.parse(s.vence_precio) < ahora ? 'Precio vencido' : 'Precio antes de las'} ${hora(s.vence_precio)}`);
  }
  const pausa = Number(s.minutos_pausados ?? 0);
  if (pausa > 0) l.push(`${duracion(pausa)} en pausa`);
  return l;
}

/** Fila de wa_tablero_atencion() (por semana y responsable; responsable nulo = «Autor desconocido / sin responsable»). */
export type FilaTablero = {
  semana: string;
  responsable_id: string | null;
  responsable: string | null;
  solicitudes: number; abiertas: number; en_plazo: number; vencidas: number;
  primera_mediana: number | string | null; primera_p90: number | string | null;
  precio_mediana: number | string | null; precio_p90: number | string | null;
  primera_15: number; primera_total: number; precio_2h: number; precio_total: number;
  avisos_enviados: number; avisos_vistos: number; salidas_panel: number; salidas_sin_autor: number;
  llamadas_perdidas: number; llamadas_devueltas_dia: number; perdidas_con_motivo: number; perdidas_sin_motivo: number;
};

export type Tarjeta = {
  clave: string;
  semana: string;
  responsable_id: string | null;
  responsable: string;
  solicitudes: number;
  abiertas: number;
  vencidas: number;
  /** C10 · perdidas de la semana (con y sin motivo), lo mismo que lista «Perdidas». */
  perdidas: number;
  /** % de primeras respuestas dentro de los 15 min (null sin casos). */
  pctPrimera: number | null;
  /** % de precios enviados dentro de las 2 h (null sin casos). */
  pctPrecio: number | null;
  cumplePrimera: boolean | null;
  cumplePrecio: boolean | null;
  primeraMediana: number | null;
  precioMediana: number | null;
  avisos: string;
  salidas: string;
  llamadas: string;
};

export const pct = (parte: number, total: number): number | null => (total > 0 ? Math.round((parte / total) * 100) : null);
const num = (v: number | string | null | undefined): number | null => (v == null || v === '' ? null : Number(v));

/** Tarjetas del tablero: una por responsable y semana, con el % contra las metas (80 % por defecto). */
export function tarjetasTablero(filas: FilaTablero[], metas: { primera: number; precio: number } = { primera: 80, precio: 80 }): Tarjeta[] {
  return filas.map((f) => {
    const pctPrimera = pct(Number(f.primera_15), Number(f.primera_total));
    const pctPrecio = pct(Number(f.precio_2h), Number(f.precio_total));
    return {
      clave: `${f.semana}-${f.responsable_id ?? 'sin'}`,
      semana: f.semana,
      responsable_id: f.responsable_id,
      responsable: f.responsable ?? 'Autor desconocido / sin responsable',
      solicitudes: Number(f.solicitudes),
      abiertas: Number(f.abiertas),
      vencidas: Number(f.vencidas),
      perdidas: Number(f.perdidas_con_motivo ?? 0) + Number(f.perdidas_sin_motivo ?? 0),
      pctPrimera,
      pctPrecio,
      cumplePrimera: pctPrimera == null ? null : pctPrimera >= metas.primera,
      cumplePrecio: pctPrecio == null ? null : pctPrecio >= metas.precio,
      primeraMediana: num(f.primera_mediana),
      precioMediana: num(f.precio_mediana),
      avisos: `${Number(f.avisos_enviados)} avisos · ${Number(f.avisos_vistos)} vistos`,
      salidas: f.responsable_id ? `${Number(f.salidas_panel)} desde el panel` : `${Number(f.salidas_sin_autor)} desde el celular (autor desconocido)`,
      llamadas: `${Number(f.llamadas_perdidas)} perdidas · ${Number(f.llamadas_devueltas_dia)} devueltas el mismo día`,
    };
  });
}

/** Totales del equipo para una semana (o todas): suma de las filas, sin promediar porcentajes. */
export function totalEquipo(filas: FilaTablero[]): { primera: number | null; precio: number | null; solicitudes: number; vencidas: number } {
  const s = (k: keyof FilaTablero) => filas.reduce((t, f) => t + Number(f[k] ?? 0), 0);
  return {
    primera: pct(s('primera_15'), s('primera_total')),
    precio: pct(s('precio_2h'), s('precio_total')),
    solicitudes: s('solicitudes'),
    vencidas: s('vencidas'),
  };
}

/** Meta leída de la dirección (?meta15=80): entero entre 1 y 100, o 80. */
export function metaDe(v: string | undefined | null, omision = 80): number {
  const n = Number(v);
  return Number.isInteger(n) && n >= 1 && n <= 100 ? n : omision;
}

/** «Semana del 7 dic» (la base da el lunes en AAAA-MM-DD). */
export function semanaTexto(lunes: string): string {
  const [a, m, d] = lunes.split('-').map(Number);
  const meses = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'sep', 'oct', 'nov', 'dic'];
  return a && m && d ? `Semana del ${d} ${meses[m - 1]}` : lunes;
}

/** Cifras que abren su lista de casos (wa_tablero_casos p_cifra). */
export const CIFRAS = [
  { id: 'todas', nombre: 'Todas' },
  { id: 'abiertas', nombre: 'Abiertas' },
  { id: 'vencidas', nombre: 'Vencidas' },
  { id: 'primera_fuera', nombre: 'Primera respuesta fuera de 15 min' },
  { id: 'precio_fuera', nombre: 'Precio fuera de 2 h' },
  { id: 'precio_enviado', nombre: 'Precio enviado' },
  { id: 'pedido', nombre: 'Pedido' },
  { id: 'perdidas', nombre: 'Perdidas' },
  { id: 'postergadas', nombre: 'Postergadas' },
] as const;
export type Cifra = (typeof CIFRAS)[number]['id'];
export const esCifra = (v: unknown): v is Cifra => CIFRAS.some((c) => c.id === v);

/**
 * C9 · Mensaje de «Registrar llamada» según lo que devolvió la base: «tarea creada» solo si se creó la tarea
 * «Devolver llamada» (sin responsable no se crea), y «se sumó a la consulta abierta» cuando el pedido de precio fue una
 * insistencia en la solicitud que ya estaba abierta. Si no se pudo leer el resultado, no se afirma nada más.
 */
export function mensajeLlamada(r: {
  tipo: 'recibida' | 'perdida'; pidioPrecio: boolean; tareaCreada: boolean; solicitud: 'nueva' | 'insistencia' | null; leida: boolean;
}): string {
  if (!r.leida) return 'Llamada registrada.';
  const partes = ['Llamada registrada.'];
  if (r.tipo === 'perdida') {
    partes.push(r.tareaCreada ? 'Tarea «Devolver llamada» creada.' : 'No se creó la tarea «Devolver llamada» (no hay responsable).');
  }
  if (r.pidioPrecio) {
    if (r.solicitud === 'nueva') partes.push('Se abrió la solicitud de precio.');
    else if (r.solicitud === 'insistencia') partes.push('Se sumó a la consulta de precio abierta (una insistencia más).');
    else partes.push('No se abrió una solicitud de precio.');
  }
  return partes.join(' ');
}

/** Producto y país del embudo: la misma regla que wa_embudo_comercial (sin espacios; vacío = «Sin producto» / «Sin país»). */
export const productoEmbudo = (p: string | null | undefined) => (p ?? '').trim() || 'Sin producto';
export const paisEmbudo = (p: string | null | undefined) => (p ?? '').trim() || 'Sin país';

/**
 * C8 · Filtros de la lista que abre una cifra: persona («sin» = sin responsable), producto y país del embudo. La base
 * ya aplica el criterio de la cifra (wa_tablero_casos, el mismo que wa_embudo_comercial); aquí se agrupa igual que la
 * cifra, para que la lista tenga el mismo largo que el número que se tocó.
 */
export function filtrarCasos<T extends { responsable: string | null; producto: string | null; pais?: string | null }>(
  casos: T[], f: { persona?: string | null; producto?: string | null; pais?: string | null },
): T[] {
  return casos
    .filter((c) => f.persona !== 'sin' || !c.responsable)
    .filter((c) => !f.producto || productoEmbudo(c.producto) === f.producto)
    .filter((c) => !f.pais || paisEmbudo(c.pais) === f.pais);
}

/** C10 · `?r=` de la dirección: un UUID o «sin»; cualquier otra cosa se ignora (no se consulta con ella). */
export function personaDe(v: string | null | undefined): string {
  if (v === 'sin') return 'sin';
  return v && /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(v) ? v.toLowerCase() : '';
}

/** Resultados del rescate (wa_rescate_registrar). */
export const RESULTADOS_RESCATE = [
  { id: 'recuperada', nombre: 'Recuperada (se volvió a escribir o llamar)' },
  { id: 'ya_atendida', nombre: 'Ya estaba atendida por otro medio' },
  { id: 'perdida', nombre: 'Perdida' },
  { id: 'no_corresponde', nombre: 'No corresponde' },
] as const;

/** Una llamada de llamadas_comerciales. */
export type Llamada = {
  id: string;
  momento: string;
  tipo: 'recibida' | 'perdida' | 'devuelta';
  nombre: string | null;
  numero: string | null;
  cliente_id: string | null;
  conversacion_id: string | null;
  producto: string | null;
  nota: string | null;
  pidio_precio: boolean;
  usuario_id: string | null;
  devuelve_a: string | null;
  solicitud_id: string | null;
};

export type EstadoLlamada = 'perdida_sin_devolver' | 'perdida_devuelta' | 'recibida' | 'devuelta';

/** Estado de cada llamada: una perdida está «devuelta» si alguna llamada la devuelve. */
export function estadoLlamada(l: Pick<Llamada, 'id' | 'tipo'>, todas: Pick<Llamada, 'devuelve_a'>[]): EstadoLlamada {
  if (l.tipo === 'recibida') return 'recibida';
  if (l.tipo === 'devuelta') return 'devuelta';
  return todas.some((x) => x.devuelve_a === l.id) ? 'perdida_devuelta' : 'perdida_sin_devolver';
}

export const ESTADO_LLAMADA_TEXTO: Record<EstadoLlamada, string> = {
  perdida_sin_devolver: 'Perdida · sin devolver',
  perdida_devuelta: 'Perdida · devuelta',
  recibida: 'Atendida',
  devuelta: 'Devolución',
};

/** Filtro de la página Llamadas: «perdidas sin devolver» o todas, de la más reciente a la más antigua. */
export function filtrarLlamadas<T extends Llamada>(llamadas: T[], soloSinDevolver: boolean): T[] {
  const lista = soloSinDevolver ? llamadas.filter((l) => estadoLlamada(l, llamadas) === 'perdida_sin_devolver') : llamadas;
  return [...lista].sort((a, b) => Date.parse(b.momento) - Date.parse(a.momento));
}

/** Quien llamó: nombre, cliente o número legible. */
export function quienLlamo(l: Pick<Llamada, 'nombre' | 'numero'>, cliente?: string | null): string {
  return l.nombre || cliente || (l.numero ? `+${l.numero}` : 'Sin nombre');
}

/** Reglas de atención que guarda wa_guardar_reglas_atencion (lo que devuelve wa_reglas_atencion, sin el control de hoy). */
export type ReglasAtencion = {
  plazo_precio_min: number;
  textos_automaticos: string[];
  push_bandeja: boolean;
  numeros_prueba: string[];
  atencion_util: boolean;
  relevo_min: number;
  relevo_a: string[];
  solicitudes_activo: boolean;
  apertura_control: boolean;
  apertura_antes_min: number;
  seguimiento_dias: number;
  aviso_unico: boolean;
};

export const CLAVES_SI_NO = ['push_bandeja', 'atencion_util', 'solicitudes_activo', 'apertura_control', 'aviso_unico'] as const;

/** Una lista escrita en un cuadro de texto: una por línea, sin vacías ni repetidas. */
export function lineas(texto: string | null | undefined): string[] {
  return [...new Set((texto ?? '').split(/\r?\n/).map((x) => x.trim()).filter(Boolean))];
}

/**
 * Lee el formulario de «Atención comercial» (Reglas de atención) y arma el objeto para wa_guardar_reglas_atencion.
 * Revisa lo mismo que la base para avisar antes (la base vuelve a revisarlo todo).
 */
export function reglasDesdeFormulario(
  leer: (k: string) => string | null,
  personas: string[],
  limites: { aviso: number; escalar: number },
): { ok: true; valor: Partial<ReglasAtencion> } | { ok: false; mensaje: string; campo: string } {
  const entero = (k: string) => {
    const v = leer(k);
    if (v == null || v.trim() === '') return null;
    const n = Number(v.replace(',', '.'));
    return Number.isInteger(n) ? n : Number.NaN;
  };
  const valor: Partial<ReglasAtencion> = {};
  const plazo = entero('plazo_precio_min');
  if (plazo != null) {
    if (!(plazo >= 15 && plazo <= 1440)) return { ok: false, mensaje: 'El plazo de precio va de 15 a 1.440 minutos.', campo: 'plazo_precio_min' };
    valor.plazo_precio_min = plazo;
  }
  const relevo = entero('relevo_min');
  if (relevo != null) {
    if (Number.isNaN(relevo) || (relevo !== 0 && (relevo <= limites.aviso || relevo >= limites.escalar))) {
      return { ok: false, mensaje: `El relevo va después del aviso (${limites.aviso} min) y antes de la escalada (${limites.escalar} min), o 0 para apagarlo.`, campo: 'relevo_min' };
    }
    valor.relevo_min = relevo;
  }
  const antes = entero('apertura_antes_min');
  if (antes != null) {
    if (!(antes >= 0 && antes <= 120)) return { ok: false, mensaje: 'La revisión de apertura va de 0 a 120 minutos antes.', campo: 'apertura_antes_min' };
    valor.apertura_antes_min = antes;
  }
  const dias = entero('seguimiento_dias');
  if (dias != null) {
    if (!(dias >= 0 && dias <= 30)) return { ok: false, mensaje: 'El seguimiento va de 0 (apagado) a 30 días hábiles.', campo: 'seguimiento_dias' };
    valor.seguimiento_dias = dias;
  }
  const textos = lineas(leer('textos_automaticos'));
  if (textos.length > 20) return { ok: false, mensaje: 'Hasta 20 textos automáticos.', campo: 'textos_automaticos' };
  if (textos.some((t) => t.length < 15)) {
    return { ok: false, mensaje: 'Cada texto automático debe tener al menos 15 letras (para no confundirlo con una respuesta).', campo: 'textos_automaticos' };
  }
  valor.textos_automaticos = textos.map((t) => t.slice(0, 200));
  const numeros = lineas(leer('numeros_prueba')).map((n) => n.replace(/\D/g, ''));
  if (numeros.length > 20) return { ok: false, mensaje: 'Hasta 20 números de prueba.', campo: 'numeros_prueba' };
  if (numeros.some((n) => !/^[0-9]{8,15}$/.test(n))) {
    return { ok: false, mensaje: 'Cada número de prueba debe tener entre 8 y 15 dígitos, con el código del país.', campo: 'numeros_prueba' };
  }
  valor.numeros_prueba = [...new Set(numeros)];
  const relevoA = personas.filter(Boolean);
  if (relevoA.length > 5) return { ok: false, mensaje: 'La lista de relevo admite hasta 5 personas.', campo: 'relevo_a' };
  if (new Set(relevoA).size !== relevoA.length) return { ok: false, mensaje: 'Hay una persona repetida en el relevo.', campo: 'relevo_a' };
  valor.relevo_a = relevoA;
  for (const k of CLAVES_SI_NO) {
    const v = leer(k);
    if (v === 'si' || v === 'no') valor[k] = v === 'si';
  }
  return { ok: true, valor };
}

/** Control de apertura de hoy para la pantalla: el guardado (wa_controles_apertura) o, si todavía no corrió, el de ahora. */
export function aperturaTexto(
  hoy: { faltas: string[] | null; revisado_en: string | null; alarma_abierta?: boolean } | null | undefined,
  ahora: { faltas: string[] | null } | null | undefined,
): { titulo: string; faltas: string[]; tono: 'ok' | 'falta'; fuente: 'revisado' | 'ahora' } {
  const base = hoy ?? ahora;
  const faltas = (base?.faltas ?? []).filter(Boolean);
  return {
    titulo: faltas.length === 0 ? 'Turno completo' : faltas.length === 1 ? 'Falta 1 cosa para abrir el turno' : `Faltan ${faltas.length} cosas para abrir el turno`,
    faltas,
    tono: faltas.length === 0 ? 'ok' : 'falta',
    fuente: hoy ? 'revisado' : 'ahora',
  };
}

/** Aviso si la responsable de turno no tiene los avisos en el celular. */
export function avisoCelularTitular(
  personas: { id: string; nombre: string; celulares: number }[] | null | undefined,
  titular: string | null | undefined,
): string | null {
  if (!titular || !personas) return null;
  const p = personas.find((x) => x.id === titular);
  if (!p) return null;
  return p.celulares > 0 ? null : `${p.nombre.split(' ')[0]} está de turno hoy y no tiene los avisos activos en el celular.`;
}

/** AAAA-MM-DD válida. */
export const esFecha = (v: unknown): v is string => typeof v === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(v) && !Number.isNaN(Date.parse(`${v}T12:00:00Z`));

/** Suma días a una fecha AAAA-MM-DD (sin husos: mediodía UTC). */
export function sumarDias(fecha: string, dias: number): string {
  const d = new Date(`${fecha}T12:00:00Z`);
  d.setUTCDate(d.getUTCDate() + dias);
  return d.toISOString().slice(0, 10);
}

/** Lunes a domingo de una semana (la base da el lunes). */
export const rangoSemana = (lunes: string) => ({ desde: lunes, hasta: sumarDias(lunes, 6) });

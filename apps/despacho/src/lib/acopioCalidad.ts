/**
 * Fase 1 · B · Acopio de maní: calidad de la muestra, microlotes y aflatoxina. Lógica pura, sin base de datos, para
 * la vista previa de los formularios. Usa las mismas reglas que la base (registrar_calidad_acopio,
 * crear_microlotes_acopio, registrar_aflatoxina_acopio), que vuelve a revisar todo, redondea lo que se guarda y decide.
 * Las cuentas se hacen en enteros (centésimas o milésimas) para no tener errores de coma flotante.
 */
import { correr } from './acopio.ts';
import { leerKg } from './pesos.ts';

// ---------------------------------------------------------------------------
// Números
// ---------------------------------------------------------------------------

/**
 * Porcentaje, ppb o valor de un rubro escrito a mano: coma o punto decimal («7,5» = «7.5»), sin separador de miles,
 * con o sin «%» o «ppb» al final. null si está vacío y NaN si no es un número.
 */
export function leerDecimal(texto: string | null | undefined): number | null {
  const t = (texto ?? '').trim().replace(/\s*(%|ppb)$/i, '').replace(/\s+/g, '');
  if (t === '') return null;
  if (!/^-?(\d+([.,]\d*)?|[.,]\d+)$/.test(t)) return NaN;
  return Number(t.replace(',', '.'));
}

/** Número entero de unidades de 10^-decimales, redondeado como round(x, decimales) de la base (desde ,5 se aleja del cero). */
export function aUnidades(n: number, decimales: number): number {
  return Math.sign(n) * Math.round(correr(Math.abs(n), decimales));
}

/** Redondeo a 2 decimales igual que round(x, 2) de la base: 400,555 → 400,56; 30,004 → 30,00; −1,005 → −1,01. */
export function redondear2(n: number): number {
  if (!Number.isFinite(n)) return n;
  return aUnidades(n, 2) / 100;
}

/** «12,5» (sin ceros de más, como trim_scale de la base) para los mensajes. */
export function numeroTexto(n: number): string {
  return String(Number(n.toFixed(6))).replace('.', ',');
}

/** «1.234,56 kg» (con dos decimales: los microlotes se guardan en centésimas de kg). */
export const kg2Texto = (n: number | null | undefined) =>
  n == null || !Number.isFinite(Number(n)) ? '—' : `${Number(n).toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 2 })} kg`;

/** «4,5 ppb». */
export const ppbTexto = (n: number | null | undefined) =>
  n == null || !Number.isFinite(Number(n)) ? '—' : `${Number(n).toLocaleString('es-BO', { maximumFractionDigits: 2 })} ppb`;

// ---------------------------------------------------------------------------
// Muestra: rubros y distribución por calibre
// ---------------------------------------------------------------------------

export type RubroAcopio = {
  rubro: string; nombre: string; unidad: string; minimo: number; maximo: number; obligatorio: boolean; orden: number;
  /** Del catálogo: sobre el tope de alerta solo se avisa; sobre el máximo para aceptar el análisis queda «fuera de aceptación». */
  tope_alerta?: number | null; maximo_aceptar?: number | null;
};

/** La aflatoxina no va en la muestra: se registra por microlote, con su resultado de laboratorio. */
export const rubrosDeMuestra = <T extends { rubro: string }>(rubros: T[]) => rubros.filter((r) => r.rubro !== 'aflatoxina');

/** Error de un rubro de la muestra (o null), con los mismos mensajes que la base. El valor se redondea a 0,001. */
export function errorRubro(r: RubroAcopio, texto: string | null | undefined): string | null {
  const v = leerDecimal(texto);
  if (v === null) return r.obligatorio ? `Escriba «${r.nombre}» (es obligatorio).` : null;
  if (Number.isNaN(v)) return `«${r.nombre}» debe ser un número.`;
  const mil = aUnidades(v, 3);
  if (mil < aUnidades(r.minimo, 3) || mil > aUnidades(r.maximo, 3)) {
    return `«${r.nombre}» va de ${numeroTexto(r.minimo)} a ${numeroTexto(r.maximo)} ${r.unidad}.`;
  }
  return null;
}

/**
 * Aviso de un rubro válido contra el catálogo, como la base (valor redondeado a 0,001): sobre el máximo para aceptar
 * (el análisis queda fuera de aceptación y los microlotes de la boleta esperan laboratorio) o sobre el tope de alerta
 * (solo avisa). null si no hay nada que avisar o el valor no es válido.
 */
export function avisoRubro(r: RubroAcopio, texto: string | null | undefined): { nivel: 'fuera' | 'alerta'; texto: string } | null {
  const v = leerDecimal(texto);
  if (v === null || Number.isNaN(v) || errorRubro(r, texto)) return null;
  const mil = aUnidades(v, 3);
  if (r.maximo_aceptar != null && mil > aUnidades(r.maximo_aceptar, 3)) {
    return { nivel: 'fuera', texto: `Sobre el máximo para aceptar (${numeroTexto(r.maximo_aceptar)} ${r.unidad}): los microlotes nuevos de la boleta esperan laboratorio.` };
  }
  if (r.tope_alerta != null && mil > aUnidades(r.tope_alerta, 3)) {
    return { nivel: 'alerta', texto: `Sobre el tope de alerta (${numeroTexto(r.tope_alerta)} ${r.unidad}).` };
  }
  return null;
}

/** Rubros de la muestra sobre su máximo para aceptar (como rubros_fuera de la base). */
export function rubrosFueraAceptacion(rubros: RubroAcopio[], valores: Record<string, string>): string[] {
  return rubros.filter((r) => avisoRubro(r, valores[r.rubro])?.nivel === 'fuera').map((r) => r.rubro);
}

export type CalibreFila = { codigo: string; pct: string };
export type CuentaCalibres = { suma: number; usados: number; error: string | null };

/**
 * Distribución por calibre en % de la muestra, como la base: cada porcentaje se redondea a 0,01 y va de 0 a 100; los
 * vacíos no cuentan; la suma debe ser 100 % con la tolerancia configurada (en puntos; 0 = exacto). Sin calibres en el
 * catálogo no se pide nada.
 */
export function cuentaCalibres(filas: CalibreFila[], tolerancia: number): CuentaCalibres {
  let centesimas = 0;
  let usados = 0;
  for (const f of filas) {
    const v = leerDecimal(f.pct);
    if (v === null) continue;
    if (Number.isNaN(v)) return { suma: centesimas / 100, usados, error: `Calibre ${f.codigo}: el porcentaje debe ser un número.` };
    const c = aUnidades(v, 2);
    if (c < 0 || c > 10000) return { suma: centesimas / 100, usados, error: `Calibre ${f.codigo}: el porcentaje va de 0 a 100 %.` };
    centesimas += c;
    usados += 1;
  }
  const suma = centesimas / 100;
  if (filas.length === 0) return { suma, usados, error: null };
  if (usados === 0) return { suma, usados, error: 'Escriba la distribución por calibre (en % de la muestra).' };
  if (Math.abs(centesimas - 10000) > aUnidades(tolerancia, 2)) {
    return {
      suma, usados,
      error: `La distribución por calibre suma ${numeroTexto(suma)} %: debe sumar 100 %${tolerancia > 0 ? ` (± ${numeroTexto(tolerancia)} puntos)` : ''}.`,
    };
  }
  return { suma, usados, error: null };
}

// ---------------------------------------------------------------------------
// Microlotes
// ---------------------------------------------------------------------------

export type ParteTexto = { kg: string };
export type Reparto = { kgs: number[]; disponible: number; resto: number; error: string | null };

/**
 * Microlotes de una boleta, como la base (crear_microlotes_acopio): cada kg escrito se redondea a 0,01 kg (desde ,005
 * hacia arriba); a lo sumo uno va vacío y lleva lo que queda; la suma no pasa el neto de la boleta menos los
 * microlotes que ya tiene (sin anular). Cuentas en centésimas de kg. Los kg se leen como en la boleta («1.200» son
 * 1.200 kg; «400,56» son 400,56 kg).
 */
export function repartirMicrolotes(netoKg: number, yaKg: number, partes: ParteTexto[]): Reparto {
  const disponibleC = aUnidades(netoKg, 2) - aUnidades(yaKg, 2);
  const disponible = disponibleC / 100;
  const kgsC: (number | null)[] = [];
  let sumaC = 0;
  let blancos = 0;
  const salida = (error: string | null, resto = disponibleC - sumaC): Reparto => ({
    kgs: kgsC.map((c) => (c ?? 0) / 100), disponible, resto: resto / 100, error,
  });
  if (partes.length === 0) return salida('Indique al menos un microlote.');
  if (partes.length > 50) return salida('Se arman hasta 50 microlotes a la vez.');
  for (const [i, p] of partes.entries()) {
    const k = i + 1;
    const v = p.kg.trim() === '' ? null : leerKg(p.kg);
    if (v === null) {
      blancos += 1;
      if (blancos > 1) return salida('Solo un microlote puede ir sin kg (lleva lo que queda de la boleta).');
      kgsC.push(null);
      continue;
    }
    if (Number.isNaN(v)) return salida(`Microlote ${k}: los kg deben ser un número.`);
    const c = aUnidades(v, 2);
    if (c <= 0 || c > 7_500_000) return salida(`Microlote ${k}: los kg van de más de 0 a 75.000.`);
    kgsC.push(c);
    sumaC += c;
  }
  if (disponibleC <= 0) return salida(`La boleta ya está dividida en microlotes por todo su neto (${numeroTexto(netoKg)} kg).`);
  if (sumaC > disponibleC || (blancos === 1 && sumaC >= disponibleC)) {
    return salida(`Los microlotes suman más que lo que queda de la boleta: quedan ${numeroTexto(disponible)} kg de ${numeroTexto(netoKg)} kg de neto.`);
  }
  const resto = disponibleC - sumaC;
  const i = kgsC.indexOf(null);
  if (i >= 0) kgsC[i] = resto;
  return salida(null, i >= 0 ? 0 : resto);
}

/** Código del microlote, igual que la base: ML- + número de boleta con al menos seis cifras + - + n.º en la boleta. */
export const codigoMicrolote = (numeroBoleta: number, n: number) => `ML-${String(numeroBoleta).padStart(6, '0')}-${n}`;

export type EstadoMicrolote = 'pendiente_laboratorio' | 'liberado' | 'retenido' | 'rechazado' | 'anulado';
export const ESTADOS_MICROLOTE: Record<EstadoMicrolote, { texto: string; clase: string }> = {
  pendiente_laboratorio: { texto: 'Pendiente de laboratorio', clase: 'oro' },
  liberado: { texto: 'Liberado', clase: '' },
  retenido: { texto: 'Retenido', clase: 'rojo' },
  rechazado: { texto: 'Rechazado', clase: 'rojo' },
  anulado: { texto: 'Anulado', clase: 'gris' },
};
export const textoEstado = (e: string) => ESTADOS_MICROLOTE[e as EstadoMicrolote]?.texto ?? e;
export const claseEstado = (e: string) => ESTADOS_MICROLOTE[e as EstadoMicrolote]?.clase ?? 'gris';

// ---------------------------------------------------------------------------
// Aflatoxina
// ---------------------------------------------------------------------------

export type AccionFueraLimite = 'retener' | 'rechazar' | 'otro_destino' | 'precio_distinto';
export const ACCIONES_FUERA_LIMITE: Record<AccionFueraLimite, string> = {
  retener: 'Retener (lo libera solo el administrador)',
  rechazar: 'Rechazar el microlote',
  otro_destino: 'Pasarlo a otro destino',
  precio_distinto: 'Pagar otro precio (lo libera solo el administrador)',
};

/**
 * Dictamen como la base (acopio_dictamen): fuera si las aflatoxinas totales pasan el límite del destino o si la B1
 * pasa el suyo. Sin B1 y con límite de B1, se compara el total (la B1 es parte del total). Redondeo a 0,01 ppb.
 */
export function dictamenAflatoxina(ppb: number, limitePpb: number, b1: number | null = null, limiteB1: number | null = null): 'dentro_limite' | 'fuera_limite' {
  if (aUnidades(ppb, 2) > aUnidades(limitePpb, 2)) return 'fuera_limite';
  if (limiteB1 != null && aUnidades(b1 ?? ppb, 2) > aUnidades(limiteB1, 2)) return 'fuera_limite';
  return 'dentro_limite';
}

/**
 * ¿Dentro del límite pero a menos de `margenPct` % de él? Como acopio_cerca_limite en la base: total > límite ×
 * (1 − X/100), o B1 (el total si no llegó la B1) > límite de B1 × (1 − X/100) si el destino tiene límite de B1.
 * Margen vacío o 0 = apagado. Se cuenta en centésimas (como la base), sin errores de coma flotante.
 */
export function cercaDelLimite(ppb: number, limitePpb: number, b1: number | null, limiteB1: number | null, margenPct: number | null | undefined): boolean {
  if (!margenPct || margenPct <= 0) return false;
  if (dictamenAflatoxina(ppb, limitePpb, b1, limiteB1) !== 'dentro_limite') return false;
  // ppb (centésimas) × 10000 contra límite (centésimas) × (10000 − X en centésimas): enteros, sin coma flotante.
  const umbral = (limite: number) => aUnidades(limite, 2) * (10000 - aUnidades(margenPct, 2));
  if (aUnidades(ppb, 2) * 10000 > umbral(limitePpb)) return true;
  return limiteB1 != null && aUnidades(b1 ?? ppb, 2) * 10000 > umbral(limiteB1);
}

/** Opciones del margen para contramuestra al registrar un resultado. */
export type Contramuestra = {
  /** Margen de la configuración (%); vacío o 0 = no se retiene para contramuestra. */
  margenPct?: number | null;
  /** El microlote está retenido para contramuestra: este resultado es la contramuestra. */
  retenidoContramuestra?: boolean;
};

/**
 * Estado del microlote después de registrar un resultado, como la base (manda el peor resultado de la muestra):
 * un retenido sigue retenido (un resultado nuevo no lo mejora: gerencia decide u ordena otra muestra), salvo uno
 * retenido para contramuestra, cuyo resultado siguiente se evalúa como el primero; un liberado queda retenido si este
 * resultado está fuera del límite; uno que espera laboratorio queda liberado o retenido (fuera del límite, o dentro
 * pero a menos del margen para contramuestra).
 */
export function estadoTrasResultado(estado: string, ppb: number, limitePpb: number, b1: number | null = null, limiteB1: number | null = null,
  contramuestra: Contramuestra = {}): EstadoMicrolote {
  const esContramuestra = estado === 'retenido' && contramuestra.retenidoContramuestra === true;
  if (estado === 'retenido' && !esContramuestra) return 'retenido';
  if (dictamenAflatoxina(ppb, limitePpb, b1, limiteB1) === 'fuera_limite') return 'retenido';
  if (estado !== 'liberado' && cercaDelLimite(ppb, limitePpb, b1, limiteB1, contramuestra.margenPct)) return 'retenido';
  return 'liberado';
}

/** Por qué está retenido un microlote dentro del límite: «Retenido para contramuestra: …». */
export const textoContramuestra = (margenPct: number, destino: string | null | undefined) =>
  `Retenido para contramuestra: el resultado quedó a menos de ${numeroTexto(margenPct)} % del límite de ${destino || 'su destino'}.`;

export type Decision = 'liberar' | 'cambiar_destino' | 'remuestrear' | 'rechazar';
export const DECISIONES: Record<Decision, string> = {
  liberar: 'Liberar', cambiar_destino: 'Cambiar de destino', remuestrear: 'Tomar otra muestra', rechazar: 'Rechazar',
};

/**
 * Decisiones posibles sobre un microlote, como decidir_microlote_acopio: liberar solo un retenido y, fuera de límite,
 * según la acción de su destino («rechazar» u «otro destino»: no se libera; «retener» o «precio distinto»: solo el
 * administrador); otra muestra solo de un retenido; cambiar de destino un pendiente, retenido o liberado; rechazar
 * un pendiente, retenido o liberado. Devuelve también por qué no se puede liberar (para mostrarlo).
 */
export function decisionesMicrolote(m: { estado: string; dictamen: string | null; accion: string | null; nombreDestino: string | null }, esAdmin: boolean):
  { decisiones: Decision[]; noLibera: string | null } {
  const vivo = ['pendiente_laboratorio', 'retenido', 'liberado'].includes(m.estado);
  if (!vivo) return { decisiones: [], noLibera: null };
  let noLibera: string | null = null;
  if (m.estado === 'retenido' && m.dictamen === 'fuera_limite') {
    const d = m.nombreDestino ?? 'su destino';
    if (m.accion === 'rechazar') noLibera = `Con el destino «${d}», fuera de límite corresponde rechazar: se rechaza o se cambia de destino.`;
    else if (m.accion === 'otro_destino') noLibera = `Con el destino «${d}», fuera de límite corresponde pasarlo a otro destino.`;
    else if (!esAdmin) noLibera = 'Fuera de límite lo libera solo el administrador, con motivo.';
  }
  const decisiones: Decision[] = [];
  if (m.estado === 'retenido' && !noLibera) decisiones.push('liberar');
  decisiones.push('cambiar_destino');
  if (m.estado === 'retenido') decisiones.push('remuestrear');
  decisiones.push('rechazar');
  return { decisiones, noLibera };
}

/** Como anular_microlote_acopio: solo un pendiente de laboratorio o un liberado sin ningún resultado de laboratorio. */
export const puedeAnularMicrolote = (estado: string, resultados: number) =>
  (estado === 'pendiente_laboratorio' || estado === 'liberado') && resultados === 0;

/** Una línea con la calidad de una muestra, para el PDF de la boleta: «Humedad 8,5 % · Calibres: 38/42 40 % · 40/50 60 %». */
export function resumenCalidad(a: { valores: { nombre: string; unidad: string; valor: number }[]; calibres: { codigo: string; pct: number }[] }): string {
  const partes = a.valores.map((v) => `${v.nombre} ${numeroTexto(v.valor)}${v.unidad === '%' ? ' %' : ` ${v.unidad}`}`);
  if (a.calibres.length) partes.push(`Calibres: ${a.calibres.map((c) => `${c.codigo} ${numeroTexto(c.pct)} %`).join(' · ')}`);
  return partes.join(' · ');
}

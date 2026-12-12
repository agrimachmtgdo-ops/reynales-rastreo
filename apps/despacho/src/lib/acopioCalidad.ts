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

export type RubroAcopio = { rubro: string; nombre: string; unidad: string; minimo: number; maximo: number; obligatorio: boolean; orden: number };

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
  retener: 'Retener hasta que gerencia decida',
  rechazar: 'Rechazar el microlote',
  otro_destino: 'Pasarlo a otro destino',
  precio_distinto: 'Pagar otro precio',
};

/** Dictamen como la base: el resultado (redondeado a 0,01 ppb) dentro del límite del destino o fuera. */
export function dictamenAflatoxina(ppb: number, limitePpb: number): 'dentro_limite' | 'fuera_limite' {
  return aUnidades(ppb, 2) <= aUnidades(limitePpb, 2) ? 'dentro_limite' : 'fuera_limite';
}

/**
 * Estado del microlote después de registrar un resultado, como la base: un retenido sigue retenido (lo saca gerencia);
 * si no, dentro del límite queda liberado y fuera, retenido.
 */
export function estadoTrasResultado(estado: string, ppb: number, limitePpb: number): EstadoMicrolote {
  if (estado === 'retenido') return 'retenido';
  return dictamenAflatoxina(ppb, limitePpb) === 'dentro_limite' ? 'liberado' : 'retenido';
}

/** Una línea con la calidad de una muestra, para el PDF de la boleta: «Humedad 8,5 % · Calibres: 38/42 40 % · 40/50 60 %». */
export function resumenCalidad(a: { valores: { nombre: string; unidad: string; valor: number }[]; calibres: { codigo: string; pct: number }[] }): string {
  const partes = a.valores.map((v) => `${v.nombre} ${numeroTexto(v.valor)}${v.unidad === '%' ? ' %' : ` ${v.unidad}`}`);
  if (a.calibres.length) partes.push(`Calibres: ${a.calibres.map((c) => `${c.codigo} ${numeroTexto(c.pct)} %`).join(' · ')}`);
  return partes.join(' · ');
}

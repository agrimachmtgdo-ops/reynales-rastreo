/**
 * F3 · Control de facturación (A24): ventas nacionales, exportaciones y notas sin factura, cada una con su total, y la comparación
 * con el registro de facturas emitidas. Los datos salen de erp_facturacion; la comparación no se guarda.
 */
import type { Moneda } from './erp.ts';
import { centavos, deCentavos, leerCentavos } from './centavos.ts';

export type ClaseFactura = 'nacional' | 'exportacion' | 'nota_con_factura' | 'nota_sin_factura';
export const CLASES_FACTURA: Record<ClaseFactura, string> = {
  nacional: 'Venta nacional', exportacion: 'Exportación', nota_con_factura: 'Nota local con factura', nota_sin_factura: 'Nota local sin factura',
};
/** Un documento con cada fecha de su recorrido por separado. `emision` es la de la factura: null si no hay factura o si falta comprobarla. */
export interface FilaFactura {
  id: string; clase: ClaseFactura; documento: string; factura: string | null; emision: string | null;
  sucursal: number | null; punto_venta: number | null; autorizacion: string | null; planta: string | null; nota_id: string | null;
  fecha_pedido: string | null; fecha_venta: string; fecha_despacho: string | null; fecha_entrega: string | null; fecha_vencimiento: string | null; fecha_cobro: string | null;
  cliente: string; nit: string | null; moneda: Moneda; tc: number; kg: number | null; total: number; saldo: number | null; estado: 'emitida' | 'anulada'; acreditado: number; pedido: string | null;
}
/** Tiene número de factura y nadie comprobó su fecha de emisión: no suma en un informe hasta regularizarla. */
export const porRegularizar = (f: FilaFactura) => f.factura !== null && !f.emision && f.estado === 'emitida';

export interface TotalClase { clase: ClaseFactura; moneda: Moneda; documentos: number; kg: number; total: number; acreditado: number }

/** Totales por clase y moneda, sumados en centavos. Las anuladas y las pendientes de regularización no suman; bolivianos y dólares no se mezclan. */
export function totalesFacturacion(filas: FilaFactura[]): TotalClase[] {
  const r = new Map<string, TotalClase>();
  for (const f of filas) {
    if (f.estado === 'anulada' || porRegularizar(f)) continue;
    const k = `${f.clase}|${f.moneda}`;
    const t = r.get(k) ?? { clase: f.clase, moneda: f.moneda, documentos: 0, kg: 0, total: 0, acreditado: 0 };
    t.documentos += 1; t.kg += Number(f.kg ?? 0); t.total += centavos(f.total); t.acreditado += centavos(f.acreditado);
    r.set(k, t);
  }
  const orden = Object.keys(CLASES_FACTURA);
  return [...r.values()].map((t) => ({ ...t, total: deCentavos(t.total), acreditado: deCentavos(t.acreditado) }))
    .sort((a, b) => orden.indexOf(a.clase) - orden.indexOf(b.clase) || a.moneda.localeCompare(b.moneda));
}
/** «F-001 » y «f-1» son el mismo número: sin espacios, mayúsculas ni ceros a la izquierda. El número solo no identifica a la factura. */
export const claveFactura = (t: string) => t.toLowerCase().replace(/\s+/g, '').replace(/(^|[^0-9])0+(?=\d)/g, '$1');
const claveNit = (t: string) => t.replace(/[^0-9a-z]/gi, '').toLowerCase().replace(/^0+(?=\d)/, '');
export const identificacion = (f: Pick<FilaFactura, 'sucursal' | 'punto_venta' | 'autorizacion'>) =>
  [f.sucursal !== null ? `Sucursal ${f.sucursal}` : null, f.punto_venta !== null ? `punto de venta ${f.punto_venta}` : null, f.autorizacion ? `autorización ${f.autorizacion.length > 14 ? `…${f.autorizacion.slice(-10)}` : f.autorizacion}` : null].filter(Boolean).join(' · ') || null;

// Registro de facturas emitidas --------------------------------------------------------------------------------------
export interface LineaRegistro {
  linea: number; numero: string; centavos: number; moneda: Moneda | null; nit: string | null; fecha: string | null;
  sucursal: number | null; punto_venta: number | null; autorizacion: string | null; anulada: boolean | null;
}
type Campo = 'numero' | 'importe' | 'moneda' | 'nit' | 'fecha' | 'sucursal' | 'punto_venta' | 'autorizacion' | 'estado';
const ENCABEZADOS: [Campo, RegExp][] = [
  ['autorizacion', /autoriza|^cuf$/], ['punto_venta', /punto/], ['sucursal', /sucursal/], ['fecha', /fecha/], ['nit', /\bnit\b|^ci\b|documento del cliente/], ['moneda', /moneda/], ['estado', /^estado/],
  ['importe', /^importe( total)?|^total|^monto/], ['numero', /factura|^n(u|ú)mero|^nro/],
];
const monedaDe = (t: string): Moneda | null => (/usd|\$us|us\$|d(o|ó)lar/i.test(t) ? 'USD' : /\bbs\b|bob|boliviano/i.test(t) ? 'BOB' : null);
const entero = (t: string) => (/^\d{1,4}$/.test(t) ? Number(t) : null);
function fechaDe(t: string): string | null {
  const m = /^(\d{1,2})[/.-](\d{1,2})[/.-](\d{4})(?:\s.*)?$/.exec(t) ?? null;
  const iso = m ? `${m[3]}-${m[2]!.padStart(2, '0')}-${m[1]!.padStart(2, '0')}` : (/^(\d{4}-\d{2}-\d{2})/.exec(t)?.[1] ?? null);
  return iso && !Number.isNaN(Date.parse(iso)) && new Date(iso).toISOString().startsWith(iso) ? iso : null;
}

/**
 * Lista copiada del registro de facturas. Con encabezados se reconocen las columnas por su nombre (número, importe, moneda, NIT, fecha,
 * sucursal, punto de venta, autorización y estado); sin ellos, las dos primeras son número e importe. Lo que no se entiende se avisa.
 */
export function leerRegistro(texto: string): { lineas: LineaRegistro[]; errores: string[] } {
  const lineas: LineaRegistro[] = []; const errores: string[] = [];
  const renglones = texto.split(/\r?\n/).map((t, i) => ({ t, linea: i + 1 })).filter((x) => x.t.trim());
  const partir = (l: string) => (l.includes('\t') ? l.split('\t') : l.includes(';') ? l.split(';') : l.trim().split(/\s{2,}/)).map((x) => x.trim());
  let campos: (Campo | null)[] = ['numero', 'importe'];
  if (renglones.length > 0) {
    const vistos = new Set<Campo>();
    const c = partir(renglones[0]!.t).map((h) => {
      const k = ENCABEZADOS.find(([campo, re]) => !vistos.has(campo) && re.test(h.toLowerCase()))?.[0] ?? null;
      if (k) vistos.add(k);
      return k;
    });
    if (vistos.has('numero') && vistos.has('importe')) { campos = c; renglones.shift(); }
    else if (!/\d/.test(renglones[0]!.t)) { errores.push('Los encabezados no dicen cuál columna es el número de factura y cuál el importe.'); return { lineas, errores }; }
  }
  for (const { t, linea } of renglones) {
    const v = partir(t); const de = (k: Campo) => { const i = campos.indexOf(k); return i >= 0 ? (v[i] ?? '') : ''; };
    const numero = de('numero'); const c = leerCentavos(de('importe'));
    if (!numero) { errores.push(`Línea ${linea}: falta el número.`); continue; }
    if (c === null) { errores.push(`Línea ${linea}: falta el importe o no se entiende.`); continue; }
    const fecha = fechaDe(de('fecha'));
    if (de('fecha') && !fecha) errores.push(`Línea ${linea}: la fecha no se entiende; se comparó sin ella.`);
    const estado = de('estado');
    lineas.push({ linea, numero, centavos: c, moneda: monedaDe(de('moneda')) ?? monedaDe(de('importe')), nit: claveNit(de('nit')) || null, fecha,
      sucursal: entero(de('sucursal')), punto_venta: entero(de('punto_venta')), autorizacion: de('autorizacion').toLowerCase() || null, anulada: estado ? /anulad|^a$/i.test(estado) : null });
  }
  return { lineas, errores };
}

// Comparación --------------------------------------------------------------------------------------------------------
export type TipoDiferencia = 'solo_erp' | 'solo_registro' | 'fuera_periodo' | 'duplicada_erp' | 'duplicada_registro' | 'anulada_erp' | 'anulada_registro' | 'anulada_sin_registro' | 'importe' | 'moneda' | 'identificacion' | 'fecha' | 'ambigua';
export const TIPOS_DIFERENCIA: Record<TipoDiferencia, string> = {
  solo_erp: 'Está en el ERP y no en el registro', solo_registro: 'Está en el registro y no en el ERP', fuera_periodo: 'El registro la fecha fuera del período elegido', duplicada_erp: 'Duplicada en el ERP', duplicada_registro: 'Duplicada en el registro',
  anulada_erp: 'Anulada en el ERP y vigente en el registro', anulada_registro: 'Anulada en el registro y vigente en el ERP', anulada_sin_registro: 'Anulada en el ERP; no está en el registro',
  importe: 'Importe distinto', moneda: 'Moneda distinta', identificacion: 'Identificación distinta', fecha: 'Fecha de emisión distinta', ambigua: 'Coincidencia ambigua: revisar a mano',
};
/** Un renglón para revisar. Puede tener varias diferencias; `opciones` lista los documentos del ERP entre los que no se puede elegir. */
export interface Diferencia { tipos: TipoDiferencia[]; numero: string; detalle: string | null; fila: FilaFactura | null; linea: LineaRegistro | null; opciones: FilaFactura[] }
export interface Comparacion { coinciden: number; anuladas: number; sinMoneda: number; diferencias: Diferencia[] }

const distinto = <T,>(a: T | null, b: T | null) => a !== null && b !== null && a !== b;
const nitDe = (f: FilaFactura) => (f.nit ? claveNit(f.nit) || null : null);
const autDe = (f: FilaFactura) => f.autorizacion?.toLowerCase() ?? null;
/** Los datos que ambos lados tienen los hacen documentos distintos, aunque el número sea igual. */
const incompatibles = (f: FilaFactura, l: LineaRegistro) => distinto(autDe(f), l.autorizacion) || distinto(f.sucursal, l.sucursal) || distinto(f.punto_venta, l.punto_venta);
const vigencia = (l: LineaRegistro) => l.anulada === true;

function diferenciasDe(f: FilaFactura, l: LineaRegistro): TipoDiferencia[] {
  const t: TipoDiferencia[] = [];
  if (f.estado === 'anulada' && !vigencia(l)) t.push('anulada_erp');
  if (f.estado === 'emitida' && vigencia(l)) t.push('anulada_registro');
  if (distinto<string>(f.moneda, l.moneda)) t.push('moneda');
  if (centavos(f.total) !== l.centavos) t.push('importe');
  if (distinto(nitDe(f), l.nit) || distinto(f.sucursal, l.sucursal) || distinto(f.punto_venta, l.punto_venta) || claveFactura(f.factura!) !== claveFactura(l.numero)) t.push('identificacion');
  // Sin fecha anotada en la nota no hay nada que contradecir.
  if (distinto(f.emision, l.fecha)) t.push('fecha');
  return t;
}
/** Mismos datos en todo lo que se conoce: el mismo documento cargado dos veces. */
const repetidos = <T,>(xs: T[], clave: (x: T) => string) => {
  const unicos = new Map<string, T>(); const sobran: T[] = [];
  for (const x of xs) { const k = clave(x); if (unicos.has(k)) sobran.push(x); else unicos.set(k, x); }
  return { unicos: [...unicos.values()], sobran };
};

/**
 * Compara documento por documento. Primero por código de autorización; después por número junto con sucursal, punto de venta, NIT, moneda,
 * importe, fecha y estado. Si varios documentos encajan igual, no elige: los deja como ambiguos. Ninguna factura se descarta en silencio.
 * Las notas sin factura no entran: no deberían estar en el registro.
 */
export function compararFacturas(filas: FilaFactura[], registro: LineaRegistro[], periodo?: { desde: string; hasta: string }): Comparacion {
  const r: Comparacion = { coinciden: 0, anuladas: 0, sinMoneda: registro.filter((l) => !l.moneda).length, diferencias: [] };
  const anotar = (tipos: TipoDiferencia[], fila: FilaFactura | null, linea: LineaRegistro | null, detalle: string | null = null, opciones: FilaFactura[] = []) =>
    r.diferencias.push({ tipos, numero: linea?.numero ?? fila!.factura!, detalle, fila, linea, opciones });
  const cerrar = (f: FilaFactura, l: LineaRegistro) => {
    const t = diferenciasDe(f, l);
    // El mismo número en dólares y en bolivianos no es el mismo importe: sin la moneda de la línea no se da por bueno.
    if (f.moneda === 'USD' && !l.moneda) anotar(['ambigua', ...t.filter((x) => x !== 'importe')], f, l, 'La factura es en dólares y la línea no dice la moneda');
    else if (t.length > 0) anotar(t, f, l); else { r.coinciden += 1; if (f.estado === 'anulada') r.anuladas += 1; }
  };

  // 1. Repetidas en cada fuente. Una anulada y su reemplazo con el mismo número no son repetidas.
  const conNumero = filas.filter((f) => f.factura);
  const e = repetidos(conNumero, (f) => (f.estado === 'anulada' ? f.id : autDe(f) ? `a|${autDe(f)}` : [claveFactura(f.factura!), f.sucursal, f.punto_venta, nitDe(f), f.moneda, centavos(f.total), f.emision, f.clase === 'exportacion'].join('|')));
  const g = repetidos(registro, (l) => (l.autorizacion ? `a|${l.autorizacion}` : [claveFactura(l.numero), l.sucursal, l.punto_venta, l.nit, l.moneda, l.centavos, l.fecha, l.anulada].join('|')));
  for (const f of e.sobran) anotar(['duplicada_erp'], f, null);
  for (const l of g.sobran) anotar(['duplicada_registro'], null, l);

  // 2. Por autorización.
  const libresE = new Set(e.unicos); const libresL = new Set(g.unicos);
  const unir = (f: FilaFactura, l: LineaRegistro) => { libresE.delete(f); libresL.delete(l); cerrar(f, l); };
  for (const l of g.unicos) {
    if (!l.autorizacion) continue;
    const c = e.unicos.filter((f) => libresE.has(f) && autDe(f) === l.autorizacion);
    const f = c.find((x) => (x.estado === 'anulada') === vigencia(l)) ?? c[0];
    if (f) unir(f, l);
  }

  // 3. Por número, con todo lo que se sepa de cada una.
  for (const k of new Set([...g.unicos.filter((l) => libresL.has(l)).map((l) => claveFactura(l.numero)), ...e.unicos.map((f) => claveFactura(f.factura!))])) {
    const deE = () => [...libresE].filter((f) => claveFactura(f.factura!) === k); const deL = () => [...libresL].filter((l) => claveFactura(l.numero) === k);
    // De lo más exigente a lo menos: solo se une lo que encaja con uno y nada más que uno.
    const pasos: ((f: FilaFactura, l: LineaRegistro) => boolean)[] = [
      (f, l) => diferenciasDe(f, l).length === 0,
      (f, l) => diferenciasDe(f, l).every((t) => t === 'fecha'),
      (f, l) => l.nit !== null && nitDe(f) === l.nit && (f.estado === 'anulada') === vigencia(l),
    ];
    for (const encaja of pasos) {
      const pares = deL().flatMap((l) => deE().filter((f) => !incompatibles(f, l) && encaja(f, l)).map((f) => [f, l] as const));
      for (const [f, l] of pares) if (pares.filter((p) => p[0] === f).length === 1 && pares.filter((p) => p[1] === l).length === 1) unir(f, l);
      if (pares.some((p) => libresL.has(p[1]))) break; // Hay empate: no se decide con menos datos.
    }
    for (const l of deL()) {
      if (!libresL.has(l)) continue;
      const c = deE().filter((f) => !incompatibles(f, l)); const rivales = deL().filter((x) => x !== l && c.some((f) => !incompatibles(f, x)));
      if (c.length === 0) continue;
      const t = c.length === 1 && rivales.length === 0 ? diferenciasDe(c[0]!, l) : null;
      // Un solo candidato, pero con otro cliente y otro importe, puede ser otra factura con el mismo número.
      if (t && !(t.includes('identificacion') && (t.includes('importe') || t.includes('moneda')))) unir(c[0]!, l);
      else anotar(['ambigua'], null, l, t ? 'Mismo número, con otro cliente y otro importe' : `${c.length} ${c.length === 1 ? 'documento' : 'documentos'} del ERP y ${rivales.length + 1} ${rivales.length ? 'líneas' : 'línea'} del registro con el mismo número`, c);
    }
    const enDuda = new Set(r.diferencias.filter((d) => d.tipos[0] === 'ambigua').flatMap((d) => d.opciones));
    for (const d of r.diferencias) if (d.tipos[0] === 'ambigua' && d.linea) libresL.delete(d.linea);
    for (const f of enDuda) libresE.delete(f);
  }

  // 4. Lo que quedó de un solo lado.
  for (const l of libresL) anotar([periodo && l.fecha && (l.fecha < periodo.desde || l.fecha > periodo.hasta) ? 'fuera_periodo' : 'solo_registro'], null, l);
  for (const f of libresE) anotar([f.estado === 'anulada' ? 'anulada_sin_registro' : 'solo_erp'], f, null);
  return r;
}

// Períodos reportados ------------------------------------------------------------------------------------------------
export interface VersionReporte { version: number; en: string; quien: string | null; motivo: string | null; filas: FilaFactura[] }
export interface PeriodoReportado { desde: string; hasta: string; version: number; en: string; quien: string | null; cambio: boolean }
export interface CambioReporte { que: 'entra' | 'sale' | 'cambia'; fila: FilaFactura; detalle: { campo: string; antes: string; ahora: string }[] }
export interface DiferenciaTotal { clase: ClaseFactura; moneda: Moneda; antes: number; ahora: number; diferencia: number }

const CAMPOS_REPORTE: [string, (f: FilaFactura, dinero: (v: number, m: Moneda) => string, dia: (f: string) => string) => string][] = [
  ['Clase', (f) => CLASES_FACTURA[f.clase]], ['Factura', (f) => f.factura ?? 'sin factura'], ['Emisión', (f, _d, dia) => (f.emision ? dia(f.emision) : f.factura ? 'por regularizar' : '—')],
  ['Identificación', (f) => [f.sucursal !== null ? `sucursal ${f.sucursal}` : null, f.punto_venta !== null ? `punto de venta ${f.punto_venta}` : null, f.autorizacion].filter(Boolean).join(' · ') || '—'],
  ['NIT o CI', (f) => f.nit ?? '—'], ['Total', (f, dinero) => dinero(Number(f.total), f.moneda)], ['Notas de crédito', (f, dinero) => dinero(Number(f.acreditado), f.moneda)], ['Estado', (f) => (f.estado === 'anulada' ? 'Anulada' : 'Vigente')],
];
/** Qué cambió entre lo informado y otra versión (o lo que hoy dice el sistema). El saldo y los cobros no son una corrección del informe. */
export function compararVersiones(antes: FilaFactura[], ahora: FilaFactura[], dinero: (v: number, m: Moneda) => string, dia: (f: string) => string): { cambios: CambioReporte[]; totales: DiferenciaTotal[] } {
  const a = new Map(antes.map((f) => [f.id, f])); const b = new Map(ahora.map((f) => [f.id, f]));
  const cambios: CambioReporte[] = [
    ...ahora.filter((f) => !a.has(f.id)).map((fila) => ({ que: 'entra' as const, fila, detalle: [] })),
    ...antes.filter((f) => !b.has(f.id)).map((fila) => ({ que: 'sale' as const, fila, detalle: [] })),
    ...ahora.flatMap((fila) => {
      const v = a.get(fila.id);
      const detalle = v ? CAMPOS_REPORTE.map(([campo, leer]) => ({ campo, antes: leer(v, dinero, dia), ahora: leer(fila, dinero, dia) })).filter((x) => x.antes !== x.ahora) : [];
      return detalle.length > 0 ? [{ que: 'cambia' as const, fila, detalle }] : [];
    }),
  ];
  const ta = totalesFacturacion(antes); const tb = totalesFacturacion(ahora);
  const claves = [...new Set([...ta, ...tb].map((t) => `${t.clase}|${t.moneda}`))];
  const totales = claves.map((k) => {
    const [clase, moneda] = k.split('|') as [ClaseFactura, Moneda];
    const de = (l: TotalClase[]) => l.find((t) => t.clase === clase && t.moneda === moneda)?.total ?? 0;
    return { clase, moneda, antes: de(ta), ahora: de(tb), diferencia: deCentavos(centavos(de(tb)) - centavos(de(ta))) };
  }).filter((t) => t.diferencia !== 0);
  return { cambios, totales };
}

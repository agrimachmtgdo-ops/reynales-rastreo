/**
 * El Excel de verificación de la prueba local: qué se leyó de cada factura, qué cuentas dan y qué no. Todo queda en el equipo. No valida ninguna factura:
 * eso es de la base y de Contabilidad. El CUF es el que identifica: un número repetido con otro CUF es otra factura.
 */
import { leerCuf } from './cuf.ts';
import { cambioCuadra, cambioImplicito, importeEsperado, totalEsperado, type DatosLeidos } from './interpretar.ts';
import { decimalesDe } from './texto.ts';
import type { Celda, Hoja } from './libro.ts';
import { compararCuf, discrepa, raizCuf, resuelta, type Probada } from './resumen.ts';

/** Lo leído de un archivo, con lo que marcó la persona. */
export interface Documento extends Probada { n: number; archivo: string; datos: DatosLeidos | null; paginas: string; motivos: string[] }
export const esAnulacion = (x: Documento): boolean => x.datos?.documento === 'anulacion';
/** Su CUF: el del QR si se descifra; si no, el impreso. */
export const cufDe = (x: Pick<Probada, 'qr' | 'texto'>): string => (leerCuf(x.qr) ? x.qr : leerCuf(x.texto) ? x.texto : '');
const igualNumero = (a: Documento, b: Documento) => !!a.datos?.numero && a.datos.numero === b.datos?.numero && a.datos.emisor_nit === b.datos.emisor_nit;

/** repite: la factura que ya estaba. anulaciones: sus respaldos, unidos por el CUF. mismoNumero: otras con ese número y otro CUF. */
export interface Relacion { repite: Documento | null; anulaciones: Documento[]; mismoNumero: Documento[]; quiza: Documento[] }
export function relacionar(xs: Documento[]): Map<Documento, Relacion> {
  const r = new Map<Documento, Relacion>(); const raiz = new Map(xs.map((x) => [x, raizCuf(x)])); const facturas = xs.filter((x) => x.leida && !esAnulacion(x));
  for (const [i, x] of xs.entries()) {
    const k = raiz.get(x)!; const anula = esAnulacion(x); const antes = xs.slice(0, i).filter((y) => esAnulacion(y) === anula); const repite = antes.find((y) => (!!x.huella && y.huella === x.huella) || (!!k && raiz.get(y) === k)) ?? null;
    r.set(x, { repite, anulaciones: anula || !k ? [] : xs.filter((y) => esAnulacion(y) && raiz.get(y) === k), mismoNumero: anula ? [] : facturas.filter((y) => y !== x && igualNumero(x, y) && !!k && !!raiz.get(y) && raiz.get(y) !== k), quiza: k ? [] : facturas.filter((y) => y !== x && igualNumero(x, y)) });
  }
  return r;
}
/** De qué factura es un respaldo de anulación. Solo el CUF la vincula: por el número se sugiere, porque se repite entre sucursales. */
export function facturaAnulada(a: Documento, xs: Documento[]): { factura: Documento | null; posibles: Documento[]; texto: string } {
  const k = raizCuf(a); const fs = xs.filter((x) => x.leida && !esAnulacion(x)); const factura = k ? (fs.find((x) => raizCuf(x) === k) ?? null) : null; const posibles = k ? [] : fs.filter((x) => igualNumero(a, x)); const cuales = (ys: Documento[]) => ys.map((y) => `la factura ${y.n}`).join(' o ');
  return { factura, posibles, texto: factura ? `Vinculada por el CUF con la factura ${factura.n}` : k ? 'Sin su factura: el CUF no es el de ninguna de las que se leyeron' : posibles.length ? `Por revisar: no se leyó el CUF. Por el número podría ser ${cuales(posibles)}` : 'Por revisar: no se leyó el CUF ni hay una factura con ese número' };
}
/** ¿Se cuenta como venta? Una anulada, una repetida y un respaldo de anulación, nunca. */
export function venta(x: Documento, r: Relacion): string {
  if (!x.leida || !x.datos) return 'Por revisar: no se pudo leer'; if (r.repite) return `Repetida: es la factura ${r.repite.n}`; if (r.anulaciones.length) return `Anulada: respaldo en el documento ${r.anulaciones.map((a) => a.n).join(', ')}`; if (x.datos.anulada) return 'Anulada: lo dice la factura, falta su respaldo';
  if (!cufDe(x)) return 'Por revisar: sin CUF'; return discrepa(x) && !resuelta(x) ? 'Por revisar: discrepancia del CUF' : 'Sí, sin confirmar ante el SIN';
}
export const mercadoDe = (x: Documento): string => { const s = leerCuf(cufDe(x))?.sector; return s === 3 ? 'Exportación' : s === 1 ? 'Nacional' : x.datos?.exportacion ? 'Exportación, según su título' : 'Otra clase o sin CUF'; };

export interface Control { control: string; esperado: Celda; leido: Celda; diferencia: number | null; resultado: string; detalle: string }
const redondo = (n: number) => Math.round(n * 1e5) / 1e5;
export function controlar(x: Documento, r: Relacion): Control[] {
  const d = x.datos; if (!d) return [{ control: 'Lectura del archivo', esperado: 'Leído', leido: 'No se pudo leer', diferencia: null, resultado: 'No cumple', detalle: '' }];
  const cs: Control[] = []; const pone = (control: string, resultado: string, detalle = '', esperado: Celda = null, leido: Celda = null, diferencia: number | null = null) => { cs.push({ control, esperado, leido, diferencia, resultado, detalle }); };
  const cuenta = (control: string, esperado: number | null, leido: number | null, falta: string, redondeo = 0) => { if (esperado === null || leido === null) return pone(control, 'No se puede comprobar', falta, esperado, leido); const dif = Math.round((leido - esperado) * 100) / 100; pone(control, dif === 0 ? 'Cumple' : Math.abs(dif) <= redondeo ? 'Redondeo' : 'No cumple', '', esperado, leido, dif); };
  const c = compararCuf(x.qr, x.texto); const k = leerCuf(cufDe(x)); const iguales = (nombre: string, a: string, b: string) => pone(nombre, !a || !b ? 'No se puede comprobar' : a === b ? 'Cumple' : 'No cumple', '', a, b);
  pone('CUF: QR igual al impreso', c === 'iguales' ? 'Cumple' : discrepa(x) ? (resuelta(x) ? 'Distintos, resuelto' : 'Distintos: bloqueada') : 'Falta comparar con el original', discrepa(x) && resuelta(x) ? `El impreso es ${{ qr: 'el del QR', texto: 'el leído del papel', ninguno: 'ninguno de los dos', '': '' }[x.igual]}. Lo resolvió ${x.resolvio}.` : c === 'iguales' ? '' : c, x.qr, x.texto);
  pone('CUF completo', !k ? 'No cumple' : k.completo ? 'Cumple' : 'No cumple', k ? `Final de ${k.control.length} caracteres` : 'No se descifra', 15, k ? k.control.length : null);
  iguales('NIT del emisor: CUF y factura', k?.nit ?? '', d.emisor_nit); iguales('Número: CUF y factura', k?.numero ?? '', d.numero ? String(Number(d.numero)) : ''); iguales('Fecha: CUF y factura', k?.fecha ?? '', d.fecha_emision);
  pone('CUF no repetido', r.repite ? 'Repetida' : k ? 'Cumple' : 'No se puede comprobar', r.repite ? `Mismo CUF o mismo archivo que la factura ${r.repite.n}` : '');
  if (r.mismoNumero.length) pone('Número repetido con otro CUF', 'Permitido', `Es otra factura: ${r.mismoNumero.map((y) => `la ${y.n}, sucursal ${leerCuf(cufDe(y))?.sucursal ?? '?'}`).join('; ')}. Esta es de la sucursal ${k?.sucursal ?? '?'}.`);
  if (r.quiza.length) pone('Número repetido sin CUF', 'Por revisar', `Mismo número que ${r.quiza.map((y) => `la ${y.n}`).join(', ')}: sin el CUF no se sabe si es la misma.`);
  pone('Renglones de productos', d.lineas.length ? 'Cumple' : 'No cumple', d.lineas.length ? '' : 'No se leyó ninguno', null, d.lineas.length);
  d.lineas.forEach((l, i) => cuenta(`Renglón ${i + 1}: cantidad × precio − descuento`, importeEsperado(l), l.importe === null ? null : Math.round(l.importe * 100) / 100, 'Falta la cantidad, el precio o el importe', 0.01));
  if (d.exportacion) {
    const renglones = d.lineas.length && d.lineas.every((l) => l.importe !== null) ? Math.round(d.lineas.reduce((s, l) => s + l.importe!, 0) * 100) / 100 : null; cuenta('Suma de renglones = mercadería', renglones, d.mercaderia, 'Faltan renglones o el total del detalle', 0.01 * Math.max(1, d.lineas.length));
    const previo = Math.round(((d.mercaderia ?? 0) + (d.flete_nacional ?? 0) + (d.flete_internacional ?? 0)) * 100) / 100; pone('Otros gastos no repite el subtotal', d.otros_gastos !== null && d.otros_gastos >= previo && previo > 0 ? 'No cumple' : 'Cumple', '', `menor que ${previo}`, d.otros_gastos);
    pone('Moneda de origen', d.moneda ? 'Cumple' : 'No cumple', d.moneda ? '' : 'No se identificó', null, d.moneda_impresa || d.moneda);
  }
  cuenta('Renglones + gastos − descuento = total', d.lineas.length ? totalEsperado(d) : null, d.total, 'Faltan renglones o el total', 0.01 * Math.max(1, d.lineas.length));
  if (d.moneda !== 'BOB') {
    const i = cambioImplicito(d); if (i === null || d.tipo_cambio === null) pone('Tipo de cambio impreso = implícito', 'No se puede comprobar', i === null ? 'Falta uno de los dos totales' : 'No se leyó el tipo de cambio', i === null ? null : redondo(i), d.tipo_cambio);
    else { const exacto = Math.abs(d.total! * d.tipo_cambio - d.total_bob!) <= 0.0101; pone('Tipo de cambio impreso = implícito', exacto ? 'Cumple' : cambioCuadra(d.tipo_cambio, d.total!, d.total_bob!, decimalesDe(d.tipo_cambio_impreso)) ? 'Redondeo' : 'No cumple', exacto ? '' : 'El implícito es el total en bolivianos dividido entre el total en divisa. No se corrige el impreso.', redondo(i), d.tipo_cambio, redondo(d.tipo_cambio - i)); }
  }
  return cs;
}

const AVISO = 'PRIVADO: lleva datos fiscales. Queda en este equipo; no se envía ni se comparte sin autorización de Gerencia.'; const SI_NO: Record<string, string> = { bien: 'Bien', mal: 'Mal', 'no figura': 'No figura', 'sin revisar': 'Sin revisar' };
/** nombres: los campos que revisa la persona, con su nombre en pantalla. */
export function hojasDeVerificacion(xs: Documento[], nombres: Record<string, string>, cuando: string): Hoja[] {
  const rel = relacionar(xs); const facturas = xs.filter((x) => !esAnulacion(x)); const anulaciones = xs.filter(esAnulacion); const id = (x: Documento) => [x.n, x.datos?.numero ?? '', cufDe(x)]; const nota = `${AVISO} Guardado: ${cuando.replace(/\.$/, '')}`;
  const controles = facturas.flatMap((x) => controlar(x, rel.get(x)!).map((c) => ({ x, c }))); const mal = (c: Control) => /^(No cumple|Distintos: |Repetida|Redondeo|Falta|Por revisar|No se puede)/.test(c.resultado);
  const observaciones: Celda[][] = [];
  for (const x of xs) {
    const pone = (tipo: string, t: string) => { observaciones.push([...id(x), x.archivo, tipo, t]); }; const r = rel.get(x)!; if (x.paginas) pone('Páginas', x.paginas); for (const m of x.motivos) pone('Lectura', m);
    if (esAnulacion(x)) { const a = facturaAnulada(x, xs); pone('Anulación', `${a.texto}. No es una venta.`); if (a.factura && !igualNumero(a.factura, x)) pone('Anulación', 'El CUF es el de esa factura, pero el número o el NIT que se leyeron no: compárelos.'); }
    if (r.anulaciones.length) pone('Anulación', `Tiene un respaldo de anulación en el documento ${r.anulaciones.map((a) => a.n).join(', ')}: no cuenta como venta.`);
    for (const g of x.datos?.gastos ?? []) pone('De dónde salió', `«${g.rotulo}» ${g.valor.toLocaleString('es-BO', { minimumFractionDigits: 2 })}: ${{ flete_nacional: 'flete nacional', flete_internacional: 'flete internacional', otros_gastos: 'otros gastos', subtotal: 'subtotal, no es un gasto' }[g.campo] ?? `${g.campo}, no se sumó`}`);
  }
  return [
    { nombre: 'Facturas', nota, columnas: [['N°', 'e', 6], ['Número', 't', 10], ['CUF', 't', 64], ['Archivo', 't', 28], ['Mercado', 't', 14], ['¿Cuenta como venta?', 'r', 34], ['Sucursal', 'e', 9], ['Punto de venta', 'e', 9], ['Fecha', 'f', 12], ['NIT del emisor', 't', 14], ['Comprador', 't', 32], ['NIT del comprador', 't', 16], ['Moneda de origen', 't', 10], ['Moneda impresa', 't', 22], ['Mercadería', 'n', 14], ['Flete nacional', 'n', 13], ['Flete internacional', 'n', 13], ['Otros gastos', 'n', 13], ['Descuento', 'n', 12], ['Total en moneda de origen', 'n', 16], ['Tipo de cambio impreso', 'n', 11], ['Tipo de cambio implícito', 'n', 11], ['Total en bolivianos', 'n', 16], ['Incoterm', 't', 9], ['Renglones', 'e', 10], ['CUF comparado', 't', 18], ...Object.values(nombres).map((n): Hoja['columnas'][number] => [`Revisión: ${n}`, 'r', 13])],
      filas: facturas.map((x) => { const d = x.datos; const k = leerCuf(cufDe(x)); const i = d && d.moneda !== 'BOB' ? cambioImplicito(d) : null; return [...id(x), x.archivo, mercadoDe(x), venta(x, rel.get(x)!), k?.sucursal, k?.puntoVenta, d?.fecha_emision, d?.emisor_nit, d?.comprador, d?.comprador_nit, d?.moneda, d?.moneda_impresa, d?.mercaderia, d?.flete_nacional, d?.flete_internacional, d?.otros_gastos, d?.descuento, d?.total, d?.tipo_cambio, i === null ? null : redondo(i), d?.total_bob, d?.incoterm, d?.lineas.length, compararCuf(x.qr, x.texto), ...Object.keys(nombres).map((c) => (d ? SI_NO[x.marcas[c] ?? 'sin revisar'] : ''))]; }) },
    { nombre: 'Productos', nota, columnas: [['N°', 'e', 6], ['Número', 't', 10], ['CUF', 't', 64], ['Renglón', 'e', 8], ['Clase', 't', 10], ['Código', 't', 16], ['Descripción', 'a', 48], ['Cantidad', 'n', 14], ['Unidad', 't', 20], ['Precio unitario', 'n', 14], ['Descuento', 'n', 12], ['Importe', 'n', 16], ['Importe calculado', 'n', 16], ['Diferencia', 'n', 12], ['Moneda', 't', 9]],
      filas: facturas.flatMap((x) => (x.datos?.lineas ?? []).map((l, i) => { const e = importeEsperado(l); return [...id(x), i + 1, l.clase, l.codigo, l.descripcion, l.cantidad, l.unidad, l.precio, l.descuento, l.importe, e, e === null || l.importe === null ? null : Math.round((l.importe - e) * 100) / 100, x.datos!.moneda]; })) },
    { nombre: 'Controles', nota, columnas: [['N°', 'e', 6], ['Número', 't', 10], ['CUF', 't', 64], ['Control', 't', 42], ['Resultado', 'r', 26], ['Esperado', 't', 20], ['Leído', 't', 20], ['Diferencia', 'n', 13], ['Detalle', 'a', 60]], filas: controles.map(({ x, c }) => [...id(x), c.control, c.resultado, c.esperado, c.leido, c.diferencia, c.detalle]) },
    { nombre: 'Diferencias', nota, columnas: [['N°', 'e', 6], ['Número', 't', 10], ['CUF', 't', 64], ['Qué no concuerda', 't', 42], ['Resultado', 'r', 26], ['Esperado', 't', 20], ['Leído', 't', 20], ['Diferencia', 'n', 13], ['Detalle', 'a', 60]],
      filas: [...controles.filter(({ c }) => mal(c)).map(({ x, c }) => [...id(x), c.control, c.resultado, c.esperado, c.leido, c.diferencia, c.detalle]), ...facturas.flatMap((x) => Object.entries(nombres).filter(([k]) => x.marcas[k] === 'mal').map(([k, n]): Celda[] => { const v = x.datos?.[k as keyof DatosLeidos]; return [...id(x), n, 'Mal leído, según la persona', '', typeof v === 'number' || typeof v === 'string' ? v : '', null, '']; }))].sort((a, b) => Number(a[0]) - Number(b[0])) },
    { nombre: 'Observaciones', nota, columnas: [['N°', 'e', 6], ['Número', 't', 10], ['CUF', 't', 64], ['Archivo', 't', 28], ['Tipo', 't', 16], ['Observación', 'a', 100]], filas: observaciones },
    { nombre: 'Anulaciones', nota: `${nota}. Los respaldos de anulación no son ventas.`, columnas: [['N°', 'e', 6], ['Número', 't', 10], ['CUF', 't', 64], ['Archivo', 't', 28], ['Vinculación', 'r', 60], ['Factura', 'e', 9], ['NIT del emisor', 't', 14], ['Fecha de anulación', 'f', 13], ['Motivo', 'a', 40]], filas: anulaciones.map((x) => { const a = facturaAnulada(x, xs); return [...id(x), x.archivo, a.texto, a.factura?.n, x.datos!.emisor_nit, x.datos!.fecha_anulacion, x.datos!.motivo_anulacion]; }) },
  ];
}

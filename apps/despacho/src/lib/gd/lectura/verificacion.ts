/**
 * El Excel de verificación de la prueba local: qué se leyó de cada factura, qué cuentas dan y qué no. Todo queda en el equipo. No valida ninguna factura:
 * eso es de la base y de Contabilidad. El CUF es el que identifica: un número repetido con otro CUF es otra factura.
 */
import { leerCuf } from './cuf.ts';
import { cambioCuadra, cambioImplicito, importeEsperado, totalEsperado, type DatosLeidos } from './interpretar.ts';
import { decimalesDe } from './texto.ts';
import type { Celda, Hoja } from './libro.ts';
import { compararCuf, cufFirme, discrepa, enlaceCuf, raizCuf, resuelta, type Marca, type Probada, type Respaldos } from './resumen.ts';

/** Lo leído de un archivo, con lo que marcó la persona. */
export interface Documento extends Probada { n: number; archivo: string; datos: DatosLeidos | null; paginas: string; motivos: string[]; /** Lo que se marca solo al conciliar: toneladas e Incoterm. */ aparte?: Record<string, Marca>; /** En un respaldo de anulación sin CUF: la factura que eligió una persona, y quién fue. */ vinculo?: { cuf: string; quien: string } }
export const esAnulacion = (x: Documento): boolean => x.datos?.documento === 'anulacion';
/** Su CUF: el del QR si se descifra; si no, el impreso. */
export const cufDe = (x: Pick<Probada, 'qr' | 'texto'>): string => (leerCuf(x.qr) ? x.qr : leerCuf(x.texto) ? x.texto : '');
const otroLargo = (x: Documento) => !leerCuf(cufDe(x))?.habitual;
const igualNumero = (a: Documento, b: Documento) => !!a.datos?.numero && a.datos.numero === b.datos?.numero && a.datos.emisor_nit === b.datos.emisor_nit;

/**
 * repite: el documento que ya estaba, por el mismo archivo o el mismo CUF completo. parecidas: con el mismo comienzo del CUF, pero sin prueba de que sean la
 * misma. anulaciones: respaldos con el CUF completo e idéntico. posibles: respaldos que quizá sean suyos. mismoNumero: otras facturas con ese número y
 * otro CUF. quiza: con ese número, cuando falta un CUF.
 */
export interface Relacion { repite: Documento | null; parecidas: Documento[]; anulaciones: Documento[]; posibles: Documento[]; mismoNumero: Documento[]; quiza: Documento[] }
export function relacionar(xs: Documento[]): Map<Documento, Relacion> {
  const r = new Map<Documento, Relacion>(); const raiz = new Map(xs.map((x) => [x, raizCuf(x)])); const facturas = xs.filter((x) => x.leida && !esAnulacion(x)); const respaldos = xs.filter(esAnulacion).map((a) => ({ a, v: facturaAnulada(a, xs) }));
  for (const [i, x] of xs.entries()) {
    const k = raiz.get(x)!; const anula = esAnulacion(x); const repite = xs.slice(0, i).find((y) => esAnulacion(y) === anula && ((!!x.huella && y.huella === x.huella) || enlaceCuf(x, y) === 'identico')) ?? null; const otras = anula ? [] : facturas.filter((y) => y !== x);
    r.set(x, { repite, parecidas: otras.filter((y) => enlaceCuf(x, y) === 'posible'), anulaciones: anula ? [] : respaldos.filter(({ a }) => enlaceCuf(a, x) === 'identico').map(({ a }) => a), posibles: anula ? [] : respaldos.filter(({ v }) => v.posibles.includes(x)).map(({ a }) => a),
      mismoNumero: otras.filter((y) => igualNumero(x, y) && !!k && !!raiz.get(y) && enlaceCuf(x, y) === 'distinto'), quiza: otras.filter((y) => igualNumero(x, y) && (!k || !raiz.get(y)) && enlaceCuf(x, y) === 'distinto') });
  }
  return r;
}
/**
 * De qué factura es un respaldo de anulación. Es una vinculación entre documentos y pide el CUF completo e idéntico. Con el mismo comienzo y otro final, con
 * un CUF incompleto o sin CUF, solo se sugiere y lo revisa una persona. Con el mismo número y otro CUF no hay relación. Nada de esto dice que el SIN haya
 * anulado la factura: eso se confirma aparte.
 */
export function facturaAnulada(a: Documento, xs: Documento[]): { factura: Documento | null; posibles: Documento[]; texto: string } {
  const fs = xs.filter((x) => x.leida && !esAnulacion(x)); const cuales = (ys: Documento[]) => ys.map((y) => `la factura ${y.n}`).join(' o '); const factura = fs.find((x) => enlaceCuf(a, x) === 'identico') ?? null; if (factura) return { factura, posibles: [], texto: `Vinculada con la factura ${factura.n}: CUF completo e idéntico` };
  const parecidas = fs.filter((x) => enlaceCuf(a, x) === 'posible');
  if (parecidas.length) return { factura: null, posibles: parecidas, texto: `Posible coincidencia con ${cuales(parecidas)}, pendiente de revisión: ${discrepa(a) ? 'el QR y el CUF impreso de este respaldo no dicen lo mismo' : otroLargo(a) ? 'el CUF de este respaldo puede estar recortado' : parecidas.every((x) => !cufFirme(x) || otroLargo(x)) ? 'el CUF de la factura puede estar recortado o tiene una discrepancia sin resolver' : 'el CUF empieza igual y termina distinto'}` };
  if (raizCuf(a)) return { factura: null, posibles: [], texto: 'Sin su factura: el CUF no es el de ninguna de las que se leyeron' };
  const posibles = fs.filter((x) => igualNumero(a, x)); return { factura: null, posibles, texto: posibles.length ? `Posible coincidencia con ${cuales(posibles)}, pendiente de revisión: ${a.qr || a.texto ? 'el CUF no se descifra' : 'no se leyó el CUF'} y solo coincide el número` : 'Pendiente de revisión: no se leyó un CUF completo ni hay una factura con ese número' };
}
/** Los respaldos distintos y cómo quedaron, para el resumen. */
export function respaldos(xs: Documento[]): Respaldos {
  const rel = relacionar(xs); const as = xs.filter((x) => esAnulacion(x) && !rel.get(x)!.repite); const unidas = as.filter((x) => facturaAnulada(x, xs).factura).length; return { hay: as.length, unidas, por_revisar: as.length - unidas };
}
const docs = (ys: Documento[]) => `${ys.length === 1 ? 'el documento' : 'los documentos'} ${ys.map((y) => y.n).join(', ')}`;
/**
 * ¿Se cuenta como venta? La que ya está, no. La que tiene su respaldo de anulación con el CUF completo e idéntico se aparta hasta confirmarla ante el SIN. Una
 * coincidencia parcial no la aparta: se cuenta, con el aviso.
 */
export function venta(x: Documento, r: Relacion): string {
  if (!x.leida || !x.datos) return 'Por revisar: no se pudo leer'; if (r.repite) return `Repetida: es la factura ${r.repite.n}`; if (r.anulaciones.length) return `Apartada: respaldo de anulación en ${docs(r.anulaciones)}, sin confirmar ante el SIN`; if (x.datos.anulada) return 'Apartada: la factura dice «anulada». Falta su respaldo y confirmarlo ante el SIN';
  if (!cufDe(x)) return 'Por revisar: sin CUF'; if (discrepa(x) && !resuelta(x)) return 'Por revisar: discrepancia del CUF'; return 'Sí, sin confirmar ante el SIN';
}
/** Lo que una persona tiene que mirar aunque la factura se cuente. */
export function pendientes(r: Relacion): string[] {
  return [...(r.posibles.length ? [`Posible anulación en ${docs(r.posibles)}: está por revisar y no la quita de las ventas.`] : []), ...(r.parecidas.length && !r.repite ? [`Su CUF empieza igual que el de ${docs(r.parecidas)} y no se comprobó que sea idéntico: puede ser la misma factura. Compárelas.`] : [])];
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
  pone('CUF completo', !k ? 'No cumple' : k.habitual || cufFirme(x) ? 'Cumple' : 'Por revisar', !k ? 'No se descifra' : `Final de ${k.control.length} caracteres${k.habitual ? '' : `, y lo habitual son 15. ${cufFirme(x) ? 'El QR y lo impreso son idénticos' : 'Puede estar recortado: compárelo con el original'}`}`, 15, k ? k.control.length : null);
  iguales('NIT del emisor: CUF y factura', k?.nit ?? '', d.emisor_nit); iguales('Número: CUF y factura', k?.numero ?? '', d.numero ? String(Number(d.numero)) : ''); iguales('Fecha: CUF y factura', k?.fecha ?? '', d.fecha_emision);
  pone('CUF no repetido', r.repite ? 'Repetida' : k ? 'Cumple' : 'No se puede comprobar', r.repite ? `Mismo CUF completo o mismo archivo que la factura ${r.repite.n}` : '');
  if (r.parecidas.length && !r.repite) pone('CUF parecido al de otra', 'Por revisar', `Empieza igual que el de ${docs(r.parecidas)}, pero no son idénticos o alguno está incompleto.`); if (r.posibles.length) pone('Posible anulación', 'Por revisar', `Ver ${docs(r.posibles)}. No la quita de las ventas.`);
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

/** El respaldo es un documento de la empresa: que la factura esté anulada lo dice el SIN, y esta prueba no lo consulta. */
const SIN_SIN = 'Por revisar: no comprobada';
const anulacionDe = (x: Documento, r: Relacion): [string, string] => [r.anulaciones.length ? `Vinculada con ${docs(r.anulaciones)}` : r.posibles.length ? `Por revisar: posible, en ${docs(r.posibles)}` : x.datos?.anulada ? 'Falta: la factura dice «anulada»' : '', r.anulaciones.length || r.posibles.length || x.datos?.anulada ? SIN_SIN : ''];
const AVISO = 'PRIVADO: lleva datos fiscales. Queda en este equipo; no se envía ni se comparte sin autorización de Gerencia.'; const SI_NO: Record<string, string> = { bien: 'Bien', mal: 'Mal', 'no figura': 'No figura', 'sin revisar': 'Sin revisar' };
/** nombres: los campos que revisa la persona, con su nombre en pantalla. */
export function hojasDeVerificacion(xs: Documento[], nombres: Record<string, string>, cuando: string): Hoja[] {
  const rel = relacionar(xs); const facturas = xs.filter((x) => !esAnulacion(x)); const anulaciones = xs.filter(esAnulacion); const id = (x: Documento) => [x.n, x.datos?.numero ?? '', cufDe(x)]; const nota = `${AVISO} Guardado: ${cuando.replace(/\.$/, '')}`;
  const controles = facturas.flatMap((x) => controlar(x, rel.get(x)!).map((c) => ({ x, c }))); const mal = (c: Control) => /^(No cumple|Distintos: |Repetida|Redondeo|Falta|Por revisar|No se puede)/.test(c.resultado);
  const observaciones: Celda[][] = [];
  for (const x of xs) {
    const pone = (tipo: string, t: string) => { observaciones.push([...id(x), x.archivo, tipo, t]); }; const r = rel.get(x)!; if (x.paginas) pone('Páginas', x.paginas); for (const m of x.motivos) pone('Lectura', m);
    if (esAnulacion(x)) { const a = facturaAnulada(x, xs); pone('Anulación', `${a.texto}. No es una venta.`); if (a.factura && !igualNumero(a.factura, x)) pone('Anulación', 'El CUF es el de esa factura, pero el número o el NIT que se leyeron no: compárelos.'); }
    if (r.anulaciones.length) pone('Anulación', `Tiene su respaldo de anulación en ${docs(r.anulaciones)}, con el CUF completo e idéntico. Se aparta de las ventas; falta confirmar la anulación ante el SIN.`); for (const t of pendientes(r)) pone('Por revisar', t);
    for (const g of x.datos?.gastos ?? []) pone('De dónde salió', `«${g.rotulo}» ${g.valor.toLocaleString('es-BO', { minimumFractionDigits: 2 })}: ${{ flete_nacional: 'flete nacional', flete_internacional: 'flete internacional', otros_gastos: 'otros gastos', subtotal: 'subtotal, no es un gasto' }[g.campo] ?? `${g.campo}, no se sumó`}`);
  }
  return [
    { nombre: 'Facturas', nota, columnas: [['N°', 'e', 6], ['Número', 't', 10], ['CUF', 't', 64], ['Archivo', 't', 28], ['Mercado', 't', 14], ['¿Cuenta como venta?', 'r', 34], ['Respaldo de anulación', 'r', 34], ['Anulación ante el SIN', 'r', 16], ['Sucursal', 'e', 9], ['Punto de venta', 'e', 9], ['Fecha', 'f', 12], ['NIT del emisor', 't', 14], ['Comprador', 't', 32], ['NIT del comprador', 't', 16], ['Moneda de origen', 't', 10], ['Moneda impresa', 't', 22], ['Mercadería', 'n', 14], ['Flete nacional', 'n', 13], ['Flete internacional', 'n', 13], ['Otros gastos', 'n', 13], ['Descuento', 'n', 12], ['Total en moneda de origen', 'n', 16], ['Tipo de cambio impreso', 'n', 11], ['Tipo de cambio implícito', 'n', 11], ['Total en bolivianos', 'n', 16], ['Incoterm', 't', 9], ['Renglones', 'e', 10], ['CUF comparado', 't', 18], ...Object.values(nombres).map((n): Hoja['columnas'][number] => [`Revisión: ${n}`, 'r', 13])],
      filas: facturas.map((x) => { const d = x.datos; const k = leerCuf(cufDe(x)); const i = d && d.moneda !== 'BOB' ? cambioImplicito(d) : null; return [...id(x), x.archivo, mercadoDe(x), venta(x, rel.get(x)!), ...anulacionDe(x, rel.get(x)!), k?.sucursal, k?.puntoVenta, d?.fecha_emision, d?.emisor_nit, d?.comprador, d?.comprador_nit, d?.moneda, d?.moneda_impresa, d?.mercaderia, d?.flete_nacional, d?.flete_internacional, d?.otros_gastos, d?.descuento, d?.total, d?.tipo_cambio, i === null ? null : redondo(i), d?.total_bob, d?.incoterm, d?.lineas.length, compararCuf(x.qr, x.texto), ...Object.keys(nombres).map((c) => (d ? SI_NO[x.marcas[c] ?? 'sin revisar'] : ''))]; }) },
    { nombre: 'Productos', nota, columnas: [['N°', 'e', 6], ['Número', 't', 10], ['CUF', 't', 64], ['Renglón', 'e', 8], ['Clase', 't', 10], ['Código', 't', 16], ['Descripción', 'a', 48], ['Cantidad', 'n', 14], ['Unidad', 't', 20], ['Precio unitario', 'n', 14], ['Descuento', 'n', 12], ['Importe', 'n', 16], ['Importe calculado', 'n', 16], ['Diferencia', 'n', 12], ['Moneda', 't', 9]],
      filas: facturas.flatMap((x) => (x.datos?.lineas ?? []).map((l, i) => { const e = importeEsperado(l); return [...id(x), i + 1, l.clase, l.codigo, l.descripcion, l.cantidad, l.unidad, l.precio, l.descuento, l.importe, e, e === null || l.importe === null ? null : Math.round((l.importe - e) * 100) / 100, x.datos!.moneda]; })) },
    { nombre: 'Controles', nota, columnas: [['N°', 'e', 6], ['Número', 't', 10], ['CUF', 't', 64], ['Control', 't', 42], ['Resultado', 'r', 26], ['Esperado', 't', 20], ['Leído', 't', 20], ['Diferencia', 'n', 13], ['Detalle', 'a', 60]], filas: controles.map(({ x, c }) => [...id(x), c.control, c.resultado, c.esperado, c.leido, c.diferencia, c.detalle]) },
    { nombre: 'Diferencias', nota, columnas: [['N°', 'e', 6], ['Número', 't', 10], ['CUF', 't', 64], ['Qué no concuerda', 't', 42], ['Resultado', 'r', 26], ['Esperado', 't', 20], ['Leído', 't', 20], ['Diferencia', 'n', 13], ['Detalle', 'a', 60]],
      filas: [...controles.filter(({ c }) => mal(c)).map(({ x, c }) => [...id(x), c.control, c.resultado, c.esperado, c.leido, c.diferencia, c.detalle]), ...facturas.flatMap((x) => Object.entries(nombres).filter(([k]) => x.marcas[k] === 'mal').map(([k, n]): Celda[] => { const v = x.datos?.[k as keyof DatosLeidos]; return [...id(x), n, 'Mal leído, según la persona', '', typeof v === 'number' || typeof v === 'string' ? v : '', null, '']; }))].sort((a, b) => Number(a[0]) - Number(b[0])) },
    { nombre: 'Observaciones', nota, columnas: [['N°', 'e', 6], ['Número', 't', 10], ['CUF', 't', 64], ['Archivo', 't', 28], ['Tipo', 't', 16], ['Observación', 'a', 100]], filas: observaciones },
    { nombre: 'Anulaciones', nota: `${nota}. Los respaldos de anulación no son ventas.`, columnas: [['N°', 'e', 6], ['Número', 't', 10], ['CUF', 't', 64], ['Archivo', 't', 28], ['Vinculación documental', 'r', 60], ['Factura', 'e', 9], ['Posibles facturas', 't', 12], ['Confirmación ante el SIN', 'r', 18], ['NIT del emisor', 't', 14], ['Fecha de anulación', 'f', 13], ['Motivo', 'a', 40]], filas: anulaciones.map((x) => { const a = facturaAnulada(x, xs); return [...id(x), x.archivo, a.texto, a.factura?.n, a.posibles.map((y) => y.n).join(', '), SIN_SIN, x.datos!.emisor_nit, x.datos!.fecha_anulacion, x.datos!.motivo_anulacion]; }) },
  ];
}

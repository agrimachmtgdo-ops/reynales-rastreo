import { fechaBo } from './fechas.ts';
import { leerFecha, leerNumero, normalizar, type Celda } from './importarPedidos.ts';

/**
 * F2 · Apertura financiera. Las reglas y las comparaciones con el sistema viven en la base
 * (20280430000100_f2_apertura_consolidacion.sql); aquí se arma la plantilla de Excel y se la vuelve a leer.
 */

export type Moneda = 'BOB' | 'USD';
export type Rubro = 'caja' | 'bancos' | 'por_conciliar' | 'cheques' | 'por_cobrar' | 'anticipos_clientes' | 'por_pagar' | 'anticipos_proveedores';
export type EstadoApertura = 'borrador' | 'presentada' | 'validada' | 'anulada' | 'revertida';
export type Situacion = 'nuevo' | 'en_sistema' | 'diferencia' | 'parecido' | 'registrado' | 'retirado' | 'informativo';

export const ESTADOS_APERTURA: Record<EstadoApertura, string> = {
  borrador: 'En preparación', presentada: 'Por aprobar', validada: 'Aprobada', anulada: 'Anulada', revertida: 'Revertida',
};
export const SITUACIONES: Record<Situacion, string> = {
  nuevo: 'Se registrará', en_sistema: 'Ya está en el sistema', diferencia: 'Distinto en el sistema', parecido: 'Posible repetido', registrado: 'Registrado', retirado: 'Retirado al revertir', informativo: 'Explica el extracto',
};

type Campo = 'cuenta' | 'nit' | 'nombre' | 'documento' | 'banco' | 'fecha' | 'vence' | 'moneda' | 'sistema' | 'importe' | 'extracto' | 'fuente' | 'responsable' | 'nota';
type Columna = [campo: Campo, titulo: string, ancho: number];

const FINAL: Columna[] = [['fuente', 'Documento de respaldo', 28], ['responsable', 'Responsable', 22], ['nota', 'Nota', 26]];
const TERCERO: Columna[] = [['nit', 'NIT o CI', 16], ['nombre', 'Nombre', 34], ['documento', 'Número de documento', 22]];
const SISTEMA: Columna = ['sistema', 'Saldo en el sistema', 19];

/** Una hoja por concepto. El orden de las columnas se puede cambiar: se reconocen por su título. */
export const HOJAS: { rubro: Rubro; hoja: string; ayuda: string; columnas: Columna[] }[] = [
  { rubro: 'caja', hoja: 'Cajas', ayuda: 'Efectivo contado en cada caja al cierre del día de corte. Respaldo: arqueo firmado.',
    columnas: [['cuenta', 'Caja', 30], ['moneda', 'Moneda', 10], SISTEMA, ['importe', 'Efectivo contado', 18], ...FINAL] },
  { rubro: 'bancos', hoja: 'Bancos', ayuda: 'Saldo en libros y saldo del extracto. Si son distintos, la diferencia se detalla en «Por conciliar».',
    columnas: [['cuenta', 'Banco', 30], ['moneda', 'Moneda', 10], SISTEMA, ['importe', 'Saldo en libros', 18], ['extracto', 'Saldo del extracto', 18], ...FINAL] },
  { rubro: 'por_conciliar', hoja: 'Por conciliar', ayuda: 'Lo que está en libros y todavía no en el extracto: positivo si suma (depósito en tránsito), negativo si resta (cheque girado sin cobrar).',
    columnas: [['cuenta', 'Banco', 30], ['documento', 'Número de documento', 22], ['fecha', 'Fecha del documento', 19], ['moneda', 'Moneda', 10], ['importe', 'Importe (+ o −)', 18], ...FINAL] },
  { rubro: 'cheques', hoja: 'Cheques por acreditar', ayuda: 'Cheques recibidos que el banco todavía no acreditó. La fecha de cobro puede ser posterior al corte. No los sume en Bancos ni los reste de lo que debe el cliente.',
    columnas: [...TERCERO.slice(0, 2), ['documento', 'Número de cheque', 18], ['banco', 'Banco del cheque', 22], ['cuenta', 'Banco donde se deposita', 28], ['fecha', 'Recibido el', 13], ['vence', 'Fecha de cobro', 14], ['moneda', 'Moneda', 10], SISTEMA, ['importe', 'Importe', 16], ...FINAL] },
  { rubro: 'por_cobrar', hoja: 'Por cobrar', ayuda: 'Una fila por factura o nota, con lo que falta cobrar. El vencimiento puede ser posterior al corte. No reste los anticipos: van en su hoja.',
    columnas: [...TERCERO, ['fecha', 'Fecha de emisión', 17], ['vence', 'Vencimiento', 13], ['moneda', 'Moneda', 10], SISTEMA, ['importe', 'Falta cobrar', 16], ...FINAL] },
  { rubro: 'anticipos_clientes', hoja: 'Anticipos de clientes', ayuda: 'Dinero recibido de clientes que todavía no se aplicó a ninguna factura.',
    columnas: [...TERCERO, ['fecha', 'Fecha del recibo', 17], ['moneda', 'Moneda', 10], SISTEMA, ['importe', 'Falta aplicar', 16], ...FINAL] },
  { rubro: 'por_pagar', hoja: 'Por pagar', ayuda: 'Una fila por factura o liquidación, con lo que falta pagar. El vencimiento puede ser posterior al corte. No reste los anticipos: van en su hoja.',
    columnas: [...TERCERO, ['fecha', 'Fecha de emisión', 17], ['vence', 'Vencimiento', 13], ['moneda', 'Moneda', 10], SISTEMA, ['importe', 'Falta pagar', 16], ...FINAL] },
  { rubro: 'anticipos_proveedores', hoja: 'Anticipos a proveedores', ayuda: 'Dinero entregado a proveedores que todavía no se aplicó a ningún documento.',
    columnas: [...TERCERO, ['fecha', 'Fecha del recibo', 17], ['moneda', 'Moneda', 10], SISTEMA, ['importe', 'Falta aplicar', 16], ...FINAL] },
];
export const NOMBRE_RUBRO = Object.fromEntries(HOJAS.map((h) => [h.rubro, h.hoja])) as Record<Rubro, string>;

export type FilaSistema = {
  rubro: string; moneda: Moneda; cuenta: string | null; nit: string | null; nombre: string | null; documento: string; fecha: string | null; vence: string | null; banco: string | null; saldo: number | null;
};
type HojaXlsx = { nombre: string; titulo: string[]; encabezado: string[]; filas: (string | number | null)[][]; anchos: number[]; texto: number[] };

/** Plantilla con lo que el sistema ya tiene al corte. Contabilidad completa el importe según el documento y agrega lo que falte. */
export function plantilla(sistema: FilaSistema[], { planta, corte }: { planta: string; corte: string }): HojaXlsx[] {
  const instrucciones: HojaXlsx = {
    nombre: 'Instrucciones', titulo: [`Apertura financiera · ${planta}`, `Saldos al ${fechaBo(corte)}`], encabezado: ['Paso', 'Qué hacer'], anchos: [8, 110], texto: [],
    filas: [
      [1, 'Cada hoja es un concepto. Las filas que ya aparecen son lo que el sistema tiene hoy; «Saldo en el sistema» es solo una referencia y no se importa.'],
      [2, 'Complete el importe según el documento, el documento de respaldo y el responsable. Una fila sin importe no se importa ni se toma como cero: queda pendiente. Escriba 0 solo si comprobó que el saldo es cero.'],
      [3, 'Agregue debajo los documentos que faltan, uno por fila. No escriba totales.'],
      [4, `Fechas: DD/MM/AAAA. La fecha de emisión, recibo o recepción debe ser hasta el ${fechaBo(corte)} (el corte). El vencimiento y la fecha de cobro de un cheque sí pueden ser posteriores: cargue también lo que vence después. Moneda: BOB o USD. No convierta importes de una moneda a otra.`],
      [5, 'El cliente o proveedor debe estar registrado en Terceros. Se reconoce por su NIT o CI; si lo deja vacío, por el nombre exacto.'],
      [6, 'Un mismo tercero puede estar en «Por cobrar» y en «Por pagar»: no se restan entre sí.'],
      [7, 'Al cargar el archivo se revisa todo antes de guardar. Puede cargarlo las veces que necesite: una fila repetida no se duplica y una corregida reemplaza a la anterior.'],
      [8, 'Nada cambia en los saldos hasta que el Gerente General apruebe la apertura.'],
      ...HOJAS.map((h) => ['', `${h.hoja}: ${h.ayuda}`] as [string, string]),
    ],
  };
  return [instrucciones, ...HOJAS.map(({ rubro, hoja, ayuda, columnas }) => ({
    nombre: hoja, titulo: [`${hoja} · ${planta} · al ${fechaBo(corte)}`, ayuda], encabezado: columnas.map((c) => c[1]), anchos: columnas.map((c) => c[2]),
    texto: columnas.flatMap(([c], i) => (['nit', 'documento', 'fecha', 'vence', 'cuenta'].includes(c) ? [i] : [])),
    filas: sistema.filter((f) => f.rubro === rubro).map((f) => columnas.map(([c]) => (
      c === 'sistema' ? (f.saldo === null ? 'Sin saldo inicial' : Number(f.saldo)) : c === 'fecha' ? (f.fecha ? fechaBo(f.fecha) : null) : c === 'vence' ? (f.vence ? fechaBo(f.vence) : null)
        : c === 'cuenta' ? f.cuenta : c === 'nit' ? f.nit : c === 'nombre' ? f.nombre : c === 'documento' ? f.documento : c === 'banco' ? f.banco : c === 'moneda' ? f.moneda : null))),
  }))];
}

export type FilaLeida = {
  hoja: string; fila: number; rubro: Rubro; moneda: string; cuenta: string | null; nit: string | null; nombre: string | null; documento: string | null; banco: string | null;
  fecha: string | null; vence: string | null; importe: number | null; extracto: number | null; fuente: string | null; responsable: string | null; nota: string | null;
};
export type Lectura = { filas: FilaLeida[]; errores: { hoja: string; fila: number; mensaje: string }[]; sinImporte: number };

const MONEDA: Record<string, Moneda> = { bob: 'BOB', bs: 'BOB', bolivianos: 'BOB', usd: 'USD', us: 'USD', dolares: 'USD' };

/** Lee el libro completo. Un dato que no se entiende se informa con su hoja y fila: nunca se adivina ni se salta en silencio. */
export function leerPlantilla(libro: { sheet: string; data: Celda[][] }[]): Lectura {
  const r: Lectura = { filas: [], errores: [], sinImporte: 0 };
  let reconocidas = 0;
  for (const { sheet, data } of libro) {
    const h = HOJAS.find((x) => normalizar(x.hoja) === normalizar(sheet));
    if (!h) continue;
    const cab = data.findIndex((f) => f.some((c) => normalizar(c) === 'moneda'));
    if (cab < 0) { r.errores.push({ hoja: h.hoja, fila: 1, mensaje: 'No se encontró la fila de títulos.' }); continue; }
    reconocidas++;
    const donde = new Map<Campo, number>();
    for (const [campo, titulo] of h.columnas) {
      const busca = (x: string) => data[cab]!.findIndex((c) => normalizar(c) === normalizar(x));
      const i = campo === 'fecha' && busca(titulo) < 0 ? busca('Fecha') : busca(titulo); // «Fecha»: título de la primera versión.
      if (i >= 0) donde.set(campo, i);
      else if (campo !== 'sistema' && campo !== 'nota') r.errores.push({ hoja: h.hoja, fila: cab + 1, mensaje: `Falta la columna «${titulo}».` });
    }
    data.slice(cab + 1).forEach((f, k) => {
      const fila = cab + 2 + k;
      const v = (c: Campo): Celda => { const i = donde.get(c); return i === undefined ? null : f[i]; };
      const t = (c: Campo) => { const x = v(c); const s = x instanceof Date ? leerFecha(x) ?? '' : String(x ?? '').trim(); return s || null; };
      if (!f.some((x) => String(x ?? '').trim() !== '')) return;
      if (t('importe') === null && t('extracto') === null) { r.sinImporte++; return; }
      const mal = (mensaje: string) => r.errores.push({ hoja: h.hoja, fila, mensaje });
      const fecha = (c: Campo) => { const x = leerFecha(v(c)); if (t(c) !== null && !x) mal(`No se entiende la fecha «${t(c)}». Use DD/MM/AAAA.`); return x; };
      const cifra = (c: Campo) => {
        const x = v(c);
        if (typeof x === 'string' && !/^[\s$Bbs.]*[-−(]?\s*[\d.,]+\s*\)?$/.test(x)) { if (x.trim()) mal(`No se entiende el importe «${x.trim()}».`); return null; }
        const n = leerNumero(typeof x === 'string' ? x.replace('−', '-').replace(/^[^\d(-]*/, '') : x);
        if (t(c) !== null && n === null) mal(`No se entiende el importe «${t(c)}».`);
        return n === null ? null : typeof x === 'string' && x.includes('(') ? -Math.abs(n) : n;
      };
      const moneda = MONEDA[normalizar(v('moneda')).replace(/[^a-z]/g, '')];
      if (!moneda) mal(t('moneda') ? `No se entiende la moneda «${t('moneda')}». Use BOB o USD.` : 'Falta la moneda.');
      r.filas.push({
        hoja: h.hoja, fila, rubro: h.rubro, moneda: moneda ?? '', cuenta: t('cuenta'), nit: t('nit'), nombre: t('nombre'), documento: t('documento'), banco: t('banco'),
        fecha: fecha('fecha'), vence: fecha('vence'), importe: cifra('importe'), extracto: cifra('extracto'), fuente: t('fuente'), responsable: t('responsable'), nota: t('nota'),
      });
    });
  }
  if (!reconocidas && !r.errores.length) r.errores.push({ hoja: '', fila: 0, mensaje: 'El archivo no es la plantilla de apertura: descárguela de esta pantalla.' });
  return r;
}

export type DocApertura = {
  id: string; rubro: Rubro; moneda: Moneda; titular_id: string; titular: string; documento: string; fecha: string; vence: string | null; importe: number; sistema: number; por_registrar: number;
  situacion: Situacion; parecido_a: string | null; fuente: string; responsable: string; nota: string | null; extracto: number | null; banco: string | null; distinto: boolean;
};
export type LineaCuadro = {
  rubro: Rubro; moneda: Moneda; sistema: number; por_registrar: number; documentado: number; diferencia: number; documentos: number; explicacion: string | null; responsable: string | null;
};
export type Faltante = { rubro: Rubro; moneda: Moneda; titular: string; documento: string | null; fecha: string; saldo: number };
export type EventoApertura = { en: string; quien: string | null; accion: string; detalle: string | null; antes: string | null; despues: string | null };
export type AperturaVista = {
  id: string; numero: number; unidad_id: string; unidad: string; empresa: string | null; corte: string; estado: EstadoApertura; motivo: string | null;
  preparada_por: string | null; presentada_por: string | null; presentada_en: string | null; validada_por: string | null; validada_en: string | null;
  edita: boolean; puedo_validar: boolean; puedo_revertir: boolean;
  cuadro: LineaCuadro[]; docs: DocApertura[]; faltan: Faltante[]; impide: string[]; usados: string[]; eventos: EventoApertura[];
};
export const EVENTOS: Record<string, string> = {
  creada: 'Apertura creada', corte: 'Fecha de corte cambiada', carga: 'Documentos cargados', documento_corregido: 'Documento corregido', documento_quitado: 'Documento quitado',
  documento_distinto: 'Confirmado como otro documento', diferencia: 'Diferencia explicada', presentada: 'Presentada a Gerencia', devuelta: 'Devuelta por Gerencia', validada: 'Aprobada por Gerencia', anulada: 'Anulada', revertida: 'Revertida',
};
const ORDEN = HOJAS.map((h) => h.rubro);
export const ordenRubro = (a: { rubro: Rubro; moneda: string }, b: { rubro: Rubro; moneda: string }) => ORDEN.indexOf(a.rubro) - ORDEN.indexOf(b.rubro) || a.moneda.localeCompare(b.moneda);
export type ResultadoCarga = { filas: { n: number; estado: 'nueva' | 'igual' | 'cambia' | 'error'; mensaje: string | null }[]; nuevas: number; cambian: number; iguales: number; errores: number };

/**
 * Fase 1 · A · Acopio de maní (Planta Monteagudo): lectura de la planilla de productores y cuentas de la boleta
 * de acopio. Lógica pura, sin base de datos: la base vuelve a revisar todo (acopio_revisar_productores,
 * registrar_boleta_acopio) y es la que decide.
 */
import { leerKg } from './pesos.ts';

// ---------------------------------------------------------------------------
// Planilla de productores (CSV)
// ---------------------------------------------------------------------------

/** Campos que la base acepta de cada productor. */
export type CampoProductor = 'codigo' | 'nombre' | 'documento' | 'zona' | 'municipio' | 'telefono';
export type FilaProductor = Partial<Record<CampoProductor, string>>;

/** Nombres de columna que se reconocen (en minúsculas, sin tildes ni signos). */
const SINONIMOS: Record<CampoProductor, string[]> = {
  codigo: ['codigo', 'cod', 'codigo productor', 'codigo proveedor'],
  nombre: ['nombre', 'nombres', 'productor', 'nombre completo', 'nombre del productor', 'nombre y apellido', 'nombres y apellidos', 'razon social'],
  documento: ['ci', 'c i', 'nit', 'ci nit', 'ci o nit', 'carnet', 'carnet de identidad', 'cedula', 'cedula de identidad', 'documento', 'nro documento', 'n documento', 'numero de documento', 'ci nit productor'],
  zona: ['comunidad', 'zona', 'comunidad o zona', 'comunidad zona', 'localidad'],
  municipio: ['municipio'],
  telefono: ['telefono', 'celular', 'cel', 'telf', 'tel', 'telefono celular', 'nro celular', 'numero de celular', 'whatsapp'],
};

/** Encabezado comparable: minúsculas, sin tildes, solo letras y números separados por un espacio. */
export function normalizarEncabezado(t: string): string {
  return t.normalize('NFD').replace(/[̀-ͯ]/g, '').toLowerCase().replace(/[^a-z0-9]+/g, ' ').trim();
}

/** Campo al que corresponde un encabezado (o null si la columna no se usa). */
export function campoDe(encabezado: string): CampoProductor | null {
  const n = normalizarEncabezado(encabezado);
  for (const [campo, nombres] of Object.entries(SINONIMOS) as [CampoProductor, string[]][]) {
    if (nombres.includes(n)) return campo;
  }
  return null;
}

/** Separador de la planilla: el que más aparece en la primera línea fuera de comillas (Excel en español usa «;»). */
export function separadorDe(primeraLinea: string): string {
  const cuenta: Record<string, number> = { ';': 0, ',': 0, '\t': 0 };
  let comillas = false;
  for (const c of primeraLinea) {
    if (c === '"') comillas = !comillas;
    else if (!comillas && c in cuenta) cuenta[c] = (cuenta[c] ?? 0) + 1;
  }
  const [mejor] = Object.entries(cuenta).sort((a, b) => b[1] - a[1]);
  return mejor && mejor[1] > 0 ? mejor[0] : ';';
}

/**
 * Lee un CSV (con o sin comillas, saltos de línea de Windows y la marca BOM de Excel) y devuelve sus filas.
 * Las filas vacías se saltan.
 */
export function leerCsv(texto: string): string[][] {
  const t = texto.replace(/^﻿/, '');
  const sep = separadorDe(t.split(/\r?\n/, 1)[0] ?? '');
  const filas: string[][] = [];
  let fila: string[] = [];
  let celda = '';
  let comillas = false;
  const cerrarFila = () => {
    fila.push(celda);
    if (fila.some((x) => x.trim() !== '')) filas.push(fila);
    fila = [];
    celda = '';
  };
  for (let i = 0; i < t.length; i++) {
    const c = t[i];
    if (comillas) {
      if (c === '"' && t[i + 1] === '"') { celda += '"'; i++; }
      else if (c === '"') comillas = false;
      else celda += c;
    } else if (c === '"') comillas = true;
    else if (c === sep) { fila.push(celda); celda = ''; }
    else if (c === '\n') cerrarFila();
    else if (c !== '\r') celda += c;
  }
  if (celda !== '' || fila.length > 0) cerrarFila();
  return filas;
}

export const MAX_FILAS_PRODUCTORES = 3000;

export type PlanillaProductores =
  | { ok: true; filas: FilaProductor[]; columnas: CampoProductor[]; ignoradas: string[] }
  | { ok: false; mensaje: string };

/**
 * Planilla de productores → filas para la base. La primera fila son los encabezados; se reconocen nombre, CI o NIT,
 * comunidad o zona, municipio, teléfono o celular y código (opcional). Las demás columnas se ignoran.
 */
export function leerPlanillaProductores(texto: string): PlanillaProductores {
  const filas = leerCsv(texto);
  if (filas.length === 0) return { ok: false, mensaje: 'El archivo está vacío.' };
  const encabezados = filas[0] ?? [];
  const campos = encabezados.map(campoDe);
  const columnas = [...new Set(campos.filter((c): c is CampoProductor => c !== null))];
  const ignoradas = encabezados.filter((e, k) => campos[k] === null && e.trim() !== '').map((e) => e.trim());
  const repetida = columnas.find((c) => campos.filter((x) => x === c).length > 1);
  if (repetida) return { ok: false, mensaje: `La columna de ${NOMBRE_CAMPO[repetida]} está dos veces. Deje solo una.` };
  if (!columnas.includes('nombre') || !columnas.includes('documento')) {
    return { ok: false, mensaje: 'La primera fila debe tener los encabezados, con al menos «Nombre» y «CI o NIT» (también se leen «Comunidad», «Municipio», «Teléfono» y «Código»).' };
  }
  const datos = filas.slice(1);
  if (datos.length === 0) return { ok: false, mensaje: 'La planilla solo tiene los encabezados: no hay productores.' };
  if (datos.length > MAX_FILAS_PRODUCTORES) {
    return { ok: false, mensaje: `La planilla tiene ${datos.length.toLocaleString('es-BO')} productores; cargue hasta ${MAX_FILAS_PRODUCTORES.toLocaleString('es-BO')} por vez.` };
  }
  return {
    ok: true,
    columnas,
    ignoradas,
    filas: datos.map((f) => {
      const r: FilaProductor = {};
      campos.forEach((c, k) => {
        const v = (f[k] ?? '').replace(/\s+/g, ' ').trim();
        if (c && v) r[c] = v;
      });
      return r;
    }),
  };
}

export const NOMBRE_CAMPO: Record<CampoProductor, string> = {
  codigo: 'Código', nombre: 'Nombre', documento: 'CI o NIT', zona: 'Comunidad', municipio: 'Municipio', telefono: 'Teléfono',
};

/** Estado de cada fila según la revisión de la base. */
export type EstadoFila = 'nuevo' | 'existe' | 'repetido' | 'error' | 'creado';
export const TEXTO_ESTADO: Record<EstadoFila, string> = {
  nuevo: 'Nuevo', existe: 'Ya registrado', repetido: 'Repetido en la planilla', error: 'Con error', creado: 'Creado',
};

// ---------------------------------------------------------------------------
// Boleta de acopio
// ---------------------------------------------------------------------------

export type PesadaTexto = { bruto: string; sacos: string };
export type PesadaAcopio = { bruto_kg: number; sacos: number };
export const BRUTO_MAX_BOLETA = 75000;

/** Sacos escritos a mano («120» o «1.200»); null si está vacío y NaN si no es un entero. */
export function leerEntero(texto: string | null | undefined): number | null {
  const t = (texto ?? '').trim().replace(/\s+/g, '');
  if (t === '') return null;
  const n = /^\d{1,3}(\.\d{3})+$/.test(t) ? Number(t.replace(/\./g, '')) : /^\d+$/.test(t) ? Number(t) : NaN;
  return Number.isInteger(n) ? n : NaN;
}

/** Peso de un saco vacío («0,15» o «0.15» kg); null si está vacío y NaN si no es un número. */
export function leerTaraSaco(texto: string | null | undefined): number | null {
  const t = (texto ?? '').trim().replace(/\s*kg$/i, '');
  if (t === '') return null;
  const n = Number(t.replace(',', '.'));
  return Number.isFinite(n) ? n : NaN;
}

export type CuentaBoleta = { pesadas: PesadaAcopio[]; sacos: number; bruto: number; tara: number; neto: number; error: string | null };
export const SACOS_MAX_BOLETA = 100000;

/**
 * n × 10^decimales, corriendo la coma sobre el texto decimal del número y no sobre su binario: 1,45 × 10 da 14,5
 * exacto (en binario daría 14,4999…). Solo para pesos positivos.
 */
export function correr(n: number, decimales: number): number {
  const t = String(n);
  return t.includes('e') ? n * 10 ** decimales : Number(`${t}e${decimales}`);
}

/**
 * Redondeo a 0,1 kg igual que round(x, 1) de la base para pesos positivos: hacia arriba desde ,05
 * (100,25 → 100,3; 1,45 → 1,5). La base es la que redondea lo que se guarda; esto es solo para la vista previa.
 */
export function redondearKg(n: number): number {
  if (!Number.isFinite(n)) return n;
  return (Math.sign(n) * Math.round(correr(Math.abs(n), 1))) / 10;
}

/**
 * Cuentas de la boleta, igual que la base (registrar_boleta_acopio): cada pesada lleva su peso (con sacos) y cuántos
 * sacos; cada peso se redondea a 0,1 kg; tara = sacos × peso de un saco vacío (redondeado a 0,001 kg), redondeada a
 * 0,1 kg; neto = bruto − tara. Las cuentas se hacen en décimas de kg enteras, sin errores de coma flotante.
 * pesadas lleva los pesos tal como se escribieron (sin redondear): se envían así y la base redondea.
 * Las filas con todo vacío se saltan. Con taraSaco null solo se revisan las pesadas (la base pone la tara).
 */
export function cuentaBoleta(filas: PesadaTexto[], taraSaco: number | null, revisarTara = true): CuentaBoleta {
  const pesadas: PesadaAcopio[] = [];
  let error: string | null = null;
  let brutoDecimas = 0;
  const usadas = filas.filter((x) => x.bruto.trim() !== '' || x.sacos.trim() !== '');
  usadas.forEach((x, i) => {
    const k = i + 1;
    const b = leerKg(x.bruto);
    const s = leerEntero(x.sacos);
    const decimas = b == null || !Number.isFinite(b) || b <= 0 ? null : Math.round(correr(b, 1));
    if (!error && (decimas == null || decimas <= 0 || decimas > BRUTO_MAX_BOLETA * 10)) error = `Pesada ${k}: escriba el peso (mayor que 0 y hasta 75.000 kg).`;
    else if (!error && (s == null || !Number.isInteger(s) || s < 1 || s > 10000)) error = `Pesada ${k}: escriba cuántos sacos se pesaron (entero, de 1 a 10.000).`;
    if (b != null && decimas != null && s != null && Number.isInteger(s)) {
      pesadas.push({ bruto_kg: b, sacos: s });
      brutoDecimas += decimas;
    }
  });
  if (!error && usadas.length === 0) error = 'Escriba al menos una pesada.';
  if (!error && usadas.length > 200) error = 'Una boleta lleva hasta 200 pesadas.';
  const bruto = brutoDecimas / 10;
  const sacos = pesadas.reduce((a, p) => a + p.sacos, 0);
  if (!error && bruto > BRUTO_MAX_BOLETA) error = 'La suma de las pesadas pasa de 75.000 kg: registre otra boleta.';
  if (!error && sacos > SACOS_MAX_BOLETA) error = `Una boleta lleva hasta 100.000 sacos (esta suma ${sacos.toLocaleString('es-BO')}): registre otra boleta.`;
  const escrita = taraSaco != null && Number.isFinite(taraSaco);
  const conTara = escrita && taraSaco >= 0 && taraSaco <= 5;
  if (revisarTara) {
    if (!error && !escrita) error = 'Escriba el peso de un saco vacío.';
    else if (!error && !conTara) error = 'El peso de un saco vacío va de 0 a 5 kg.';
  }
  // Tara en décimas: sacos × peso del saco en milésimas, redondeado hacia arriba desde ,05.
  const taraDecimas = conTara ? Math.floor((sacos * Math.round(correr(taraSaco!, 3)) + 50) / 100) : 0;
  const tara = taraDecimas / 10;
  if (!error && conTara && taraDecimas >= brutoDecimas) error = `La tara de los sacos (${kgTexto(tara)}) no puede ser igual o mayor que el peso bruto (${kgTexto(bruto)}).`;
  return { pesadas, sacos, bruto, tara, neto: (brutoDecimas - taraDecimas) / 10, error };
}

/** El peso de un saco vacío de la boleta difiere del de la configuración al registrarla (lo cambió administrador o gerencia). */
export const taraDistinta = (b: { tara_saco_kg: number; tara_saco_config_kg: number }) =>
  Math.round(correr(b.tara_saco_kg, 3)) !== Math.round(correr(b.tara_saco_config_kg, 3));

/** «1.274,7 kg». */
export const kgTexto = (n: number | null | undefined) =>
  n == null || !Number.isFinite(Number(n)) ? '—' : `${Number(n).toLocaleString('es-BO', { minimumFractionDigits: 1, maximumFractionDigits: 1 })} kg`;

/** Número de boleta para mostrar e imprimir: «N.º 001001» (seis cifras, como los talonarios). */
export const numeroBoleta = (n: number) => `N.º ${String(n).padStart(6, '0')}`;

/** «2027-10-06» → «06/10/2027». */
export const fechaBoleta = (iso: string) => {
  const [a, m, d] = iso.slice(0, 10).split('-');
  return `${d}/${m}/${a}`;
};

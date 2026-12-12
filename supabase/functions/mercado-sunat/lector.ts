// Lector de los archivos semanales de la SUNAT (Aduanet, «Bases de datos de régimen definitivo»).
// Sin dependencias: se usa en la función de Supabase (Deno) y en las pruebas (Node).
//
//   ma<DDDDMMAA>.zip → ma<...>.DBF  una fila por serie de cada declaración de importación
//   mb<DDDDMMAA>.zip → mb<...>.DBF  una fila por ítem (proveedor, marca, Incoterm)
//
// El DBF descomprimido pesa ~300 MB: se lee en flujo, registro por registro, sin juntarlo
// en memoria (con todo en memoria la función pasa su límite).

export const BASE_ADUANET = 'http://www.aduanet.gob.pe/aduanas/informae/';
export const PAGINA_BASES = BASE_ADUANET + 'presentacion_bases_web.htm';

export type Semana = { semana: string; ma: string; mb: string; orden: string };

/** Semanas publicadas en la página de bases (de la más antigua a la más reciente). */
export function semanasPublicadas(html: string, maximo = 8): Semana[] {
  const vistas = new Set<string>();
  for (const m of html.matchAll(/\bma(\d{8})\.zip/gi)) vistas.add(m[1]);
  const semanas = [...vistas].map((s) => ({ semana: s, ma: `ma${s}.zip`, mb: `mb${s}.zip`, orden: ordenSemana(s) }));
  semanas.sort((a, b) => a.orden.localeCompare(b.orden));
  return semanas.slice(-maximo);
}

/** «23291126» = del 23 al 29 de noviembre de 2026 → clave de orden «261129». */
export function ordenSemana(s: string): string {
  return s.slice(6, 8) + s.slice(4, 6) + s.slice(2, 4);
}

// ---------------------------------------------------------------------------
// ZIP: solo lo necesario para ubicar el único archivo comprimido.
// ---------------------------------------------------------------------------
export type EntradaZip = { nombre: string; metodo: number; crc: number; comprimido: number; tamano: number; local: number; indice: number };

/** Lee el índice central desde la cola del ZIP (últimos bytes) y devuelve su primera entrada. */
export function entradaZip(cola: Uint8Array, largoTotal: number): EntradaZip {
  const dv = new DataView(cola.buffer, cola.byteOffset, cola.byteLength);
  let e = -1;
  for (let i = cola.length - 22; i >= 0; i--) if (dv.getUint32(i, true) === 0x06054b50) { e = i; break; }
  if (e < 0) throw new Error('El archivo no parece un ZIP (sin índice).');
  const inicioCola = largoTotal - cola.length;
  const cd = dv.getUint32(e + 16, true) - inicioCola;
  if (cd < 0 || dv.getUint32(cd, true) !== 0x02014b50) throw new Error('Índice del ZIP fuera de la parte leída.');
  const largoNombre = dv.getUint16(cd + 28, true);
  return {
    metodo: dv.getUint16(cd + 10, true),
    crc: dv.getUint32(cd + 16, true),
    comprimido: dv.getUint32(cd + 20, true),
    tamano: dv.getUint32(cd + 24, true),
    local: dv.getUint32(cd + 42, true),
    nombre: latin1(cola.subarray(cd + 46, cd + 46 + largoNombre)),
    indice: cd + inicioCola, // dónde empieza el índice central dentro del ZIP
  };
}

/** Dónde empiezan los datos comprimidos, a partir de los 30 bytes del encabezado local. */
export function inicioDatos(encabezadoLocal: Uint8Array, local: number): number {
  const dv = new DataView(encabezadoLocal.buffer, encabezadoLocal.byteOffset, encabezadoLocal.byteLength);
  if (dv.getUint32(0, true) !== 0x04034b50) throw new Error('Encabezado local del ZIP inválido.');
  return local + 30 + dv.getUint16(26, true) + dv.getUint16(28, true);
}

// ---------------------------------------------------------------------------
// DBF en flujo.
// ---------------------------------------------------------------------------
export type Campo = { nombre: string; off: number; len: number };

export class LectorDbf {
  campos: Campo[] = [];
  registros = 0; // según el encabezado
  leidos = 0;
  largo = 0;
  private enc: Uint8Array | null = new Uint8Array(0);
  private resto = new Uint8Array(0);
  private nResto = 0;
  private fin = false;

  private alRegistro: (b: Uint8Array, p: number) => void;

  constructor(alRegistro: (b: Uint8Array, p: number) => void) {
    this.alRegistro = alRegistro;
  }

  get terminado() { return this.fin; }

  /** Pasa un trozo del DBF descomprimido. */
  agregar(trozo: Uint8Array) {
    if (this.fin) return;
    let ch = trozo;
    if (this.enc) {
      const nb = new Uint8Array(this.enc.length + ch.length);
      nb.set(this.enc); nb.set(ch, this.enc.length); this.enc = nb;
      if (this.enc.length < 32) return;
      const dv = new DataView(this.enc.buffer, this.enc.byteOffset, this.enc.byteLength);
      const largoEnc = dv.getUint16(8, true);
      if (this.enc.length < largoEnc) return;
      this.registros = dv.getUint32(4, true);
      this.largo = dv.getUint16(10, true);
      let off = 1; // byte 0 de cada registro = marca de borrado
      for (let p = 32; p + 32 <= largoEnc && this.enc[p] !== 0x0d; p += 32) {
        const len = this.enc[p + 16];
        this.campos.push({ nombre: latin1(this.enc.subarray(p, p + 11)).replace(/\0.*$/, ''), off, len });
        off += len;
      }
      this.resto = new Uint8Array(this.largo);
      ch = this.enc.slice(largoEnc);
      this.enc = null;
    }
    const L = this.largo;
    let p = 0;
    if (this.nResto) {
      const falta = L - this.nResto;
      if (ch.length < falta) { this.resto.set(ch, this.nResto); this.nResto += ch.length; return; }
      this.resto.set(ch.subarray(0, falta), this.nResto);
      this.nResto = 0;
      p = falta;
      this.uno(this.resto, 0);
    }
    for (; !this.fin && p + L <= ch.length; p += L) this.uno(ch, p);
    if (!this.fin && p < ch.length) { this.resto.set(ch.subarray(p), 0); this.nResto = ch.length - p; }
  }

  private uno(b: Uint8Array, p: number) {
    if (b[p] === 0x1a || this.leidos >= this.registros) { this.fin = true; return; }
    this.leidos++;
    if (b[p] === 0x2a) return; // registro borrado
    this.alRegistro(b, p);
  }

  campo(nombre: string): Campo {
    const c = this.campos.find((x) => x.nombre === nombre);
    if (!c) throw new Error(`El archivo no trae el campo ${nombre}: la SUNAT cambió el formato.`);
    return c;
  }

  /** Todos los campos de un registro como texto sin espacios. */
  fila(b: Uint8Array, p: number): Record<string, string> {
    const f: Record<string, string> = {};
    for (const c of this.campos) f[c.nombre] = latin1(b.subarray(p + c.off, p + c.off + c.len)).trim();
    return f;
  }
}

/** Texto de un campo sin crear objetos (para filtrar rápido). */
export function texto(b: Uint8Array, p: number, c: Campo): string {
  let s = '';
  for (let i = p + c.off, f = i + c.len; i < f; i++) s += String.fromCharCode(b[i]);
  return s.trim();
}

export function latin1(b: Uint8Array): string {
  let s = '';
  for (let i = 0; i < b.length; i++) s += String.fromCharCode(b[i]);
  return s;
}

// ---------------------------------------------------------------------------
// De campos de la SUNAT a filas de la base.
// ---------------------------------------------------------------------------
/**
 * Subpartida a 10 dígitos. La SUNAT guarda PART_NANDI como número: las de los capítulos 01–09 vienen sin el
 * cero inicial («713319000» = 0713.31.90.00, poroto mungo). Sin esto, esas partidas nunca coincidían.
 */
export function partida(v: string | undefined): string {
  const s = (v ?? '').trim();
  return /^\d{1,10}$/.test(s) ? s.padStart(10, '0') : s;
}

export function fecha(v: string | undefined): string | null {
  const s = (v ?? '').trim();
  if (!/^\d{8}$/.test(s) || s === '00000000') return null;
  const iso = `${s.slice(0, 4)}-${s.slice(4, 6)}-${s.slice(6, 8)}`;
  const d = new Date(iso + 'T00:00:00Z');
  return Number.isNaN(d.getTime()) || d.getUTCFullYear() < 1990 ? null : iso;
}

export function numero(v: string | undefined): number | null {
  const s = (v ?? '').trim();
  if (s === '') return null;
  const n = Number(s);
  return Number.isFinite(n) ? n : null;
}

const vacio = (v: string | undefined) => {
  const s = (v ?? '').trim();
  return s === '' ? null : s;
};

export function filaImportacion(f: Record<string, string>) {
  return {
    aduana: f.CODI_ADUAN,
    anio: f.ANO_PRESE,
    numero: f.NUME_CORRE,
    serie: Number(f.NUME_SERIE) || 0,
    fecha_numeracion: fecha(f.FECH_INGSI),
    fecha_llegada: fecha(f.FECH_LLEGA),
    fecha_embarque: fecha(f.FECH_EMBAR),
    importador_ruc: vacio(f.LIBR_TRIBU),
    importador: vacio(f.DNOMBRE),
    pais_origen: vacio(f.PAIS_ORIGE),
    pais_adquisicion: vacio(f.PAIS_ADQUI),
    puerto_embarque: vacio(f.PUER_EMBAR),
    via_transporte: vacio(f.VIA_TRANSP),
    subpartida: partida(f.PART_NANDI),
    desc_comercial: vacio(f.DESC_COMER),
    desc_material: vacio(f.DESC_MATCO),
    desc_uso: vacio(f.DESC_USOAP),
    desc_forma: vacio(f.DESC_FOPRE),
    desc_otros: vacio(f.DESC_OTROS),
    fob_usd: numero(f.FOB_DOLPOL),
    flete_usd: numero(f.FLE_DOLAR),
    seguro_usd: numero(f.SEG_DOLAR),
    peso_neto_kg: numero(f.PESO_NETO),
    peso_bruto_kg: numero(f.PESO_BRUTO),
    cantidad: numero(f.QUNICOM),
    unidad: vacio(f.TUNICOM),
    bultos: numero(f.CANT_BULTO),
  };
}

export function filaItem(f: Record<string, string>) {
  return {
    aduana: f.CODI_ADUAN,
    anio: f.ANO_PRESE,
    numero: f.NUME_CORRE,
    sec_proveedor: Number(f.NUME_SECUP) || 0,
    sec_factura: Number(f.NUME_SECUF) || 0,
    item: f.NUME_ITEM || '0',
    fecha_numeracion: fecha(f.FECH_INGSI),
    proveedor_codigo: vacio(f.CODI_PROVE),
    proveedor: vacio(f.NOMB_PROVE),
    subpartida: partida(f.PART_NANDI),
    fob_item_usd: numero(f.VFOB_ITEM),
    nombre_comercial: vacio(f.NOMB_COMER),
    marca: vacio(f.MARC_COMER),
    modelo: vacio(f.MODE_MERCD),
    cantidad: numero(f.CANT_MERCD),
    unidad: vacio(f.UNID_MERCD),
    caracteristicas: vacio(f.CARA_TIPO),
    pais_origen: vacio(f.PAIS_ORIGE),
    estado: vacio(f.ESTA_MERCD),
    fob_unitario_usd: numero(f.VFOB_UNITA),
    incoterm: vacio(f.TERM_TRANS),
    lugar_entrega: vacio(f.LUGA_TRANS),
  };
}

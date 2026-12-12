/**
 * Fase 0 B · Datos de la empresa dueña de esta base (tabla «empresa», una sola fila). Funciones puras: se prueban con
 * `node --test` y las usan el servidor y el navegador. El nombre de la empresa nunca se escribe en el código.
 */

/** Lo que se ve antes de iniciar sesión (función pública empresa_publica). logo_url ya es la dirección para mostrarlo. */
export type EmpresaPublica = { nombre_corto: string; razon_social: string; logo_url: string | null };

/**
 * Lo que devuelve empresaPublica(): los datos y si son de RESPALDO (la base no respondió a tiempo o falta la
 * migración). Con respaldo no se guardan copias fijas de documentos (proforma, contrato): saldrían con «Panel» o sin logo.
 */
export type EmpresaLeida = EmpresaPublica & { respaldo: boolean };

/** La fila completa (solo con sesión). */
export type Empresa = EmpresaPublica & {
  nit: string | null;
  direccion: string | null;
  ciudad: string | null;
  pais: string | null;
  telefono: string | null;
  correo: string | null;
  sitio_web: string | null;
  tipo: 'planta' | 'comercial';
  color_primario: string | null;
  color_secundario: string | null;
};

/** Logo que viene con el sitio (apps/despacho/public/logo.png). */
export const LOGO_SITIO = '/logo.png';
/** Almacenamiento público del logo subido desde Configuración → Datos de la empresa. */
export const BUCKET_LOGO = 'empresa';
/** Colores de la barra del celular si la empresa no define los suyos. */
export const COLOR_PRIMARIO_DEFECTO = '#5A371B';

const texto = (v: unknown): string | null => (typeof v === 'string' && v.trim() ? v.trim() : null);

/**
 * Respaldo si la base todavía no tiene la tabla (migración sin aplicar) o no responde: variables de entorno
 * opcionales del sitio y, si no hay, un nombre neutro. En la base actual no se usa: la migración llena la fila.
 */
export function respaldoEmpresa(env: { nombre?: string; razonSocial?: string; logo?: string; supabaseUrl?: string } = {}): EmpresaPublica {
  const nombre = texto(env.nombre) ?? 'Panel';
  return { nombre_corto: nombre, razon_social: texto(env.razonSocial) ?? nombre, logo_url: urlLogo(texto(env.logo), env.supabaseUrl) };
}

/** Datos públicos ordenados; lo que falte sale del respaldo. supabaseUrl arma la dirección del logo subido. */
export function normalizarEmpresaPublica(x: unknown, respaldo: EmpresaPublica, supabaseUrl?: string): EmpresaPublica {
  const o = (x && typeof x === 'object' ? x : {}) as Record<string, unknown>;
  const nombre = texto(o.nombre_corto) ?? respaldo.nombre_corto;
  return {
    nombre_corto: nombre,
    razon_social: texto(o.razon_social) ?? (texto(o.nombre_corto) ? nombre : respaldo.razon_social),
    logo_url: urlLogo(texto(o.logo_url), supabaseUrl) ?? (o.nombre_corto ? null : respaldo.logo_url),
  };
}

/** Fila completa ordenada (con sesión). */
export function normalizarEmpresa(x: unknown, respaldo: EmpresaPublica, supabaseUrl?: string): Empresa {
  const o = (x && typeof x === 'object' ? x : {}) as Record<string, unknown>;
  return {
    ...normalizarEmpresaPublica(o, respaldo, supabaseUrl),
    nit: texto(o.nit), direccion: texto(o.direccion), ciudad: texto(o.ciudad), pais: texto(o.pais),
    telefono: texto(o.telefono), correo: texto(o.correo), sitio_web: texto(o.sitio_web),
    tipo: o.tipo === 'comercial' ? 'comercial' : 'planta',
    color_primario: colorSeguro(texto(o.color_primario)), color_secundario: colorSeguro(texto(o.color_secundario)),
  };
}

/** Nombre de un logo subido al almacenamiento «empresa» (lo único que se guarda en la base, además de /logo.png). */
export const NOMBRE_LOGO = /^logo-[A-Za-z0-9_-]+\.(png|jpg|jpeg)$/;

/**
 * Dirección del logo a partir de lo guardado en la base: «/logo.png» (el del sitio) o el nombre del archivo subido
 * (logo-….png/jpg), que se arma con la dirección de Supabase de ESTA base. Cualquier otra cosa (otra dirección,
 * javascript:, data:, carpetas) no se muestra: el logo nunca apunta a otro sitio.
 */
export function urlLogo(valor: string | null | undefined, supabaseUrl: string | null | undefined): string | null {
  if (!valor) return null;
  if (valor === LOGO_SITIO) return LOGO_SITIO;
  if (!NOMBRE_LOGO.test(valor)) return null;
  const base = (supabaseUrl ?? '').trim().replace(/\/+$/, '');
  if (!/^https:\/\/[A-Za-z0-9.-]+(:\d+)?$/.test(base) && !/^http:\/\/(localhost|127\.0\.0\.1)(:\d+)?$/.test(base)) return null;
  return `${base}/storage/v1/object/public/${BUCKET_LOGO}/${valor}`;
}

/**
 * Para guardar una copia fija (proforma, contrato) los datos tienen que ser los de la base y, si hay logo, tiene que
 * haberse podido incrustar. Si no, devuelve el motivo: la copia no se guarda y el usuario ve «Vuelva a intentarlo».
 */
export function motivoSinCopiaFija(e: Pick<EmpresaLeida, 'respaldo' | 'logo_url'>, logoIncrustado: string | null): string | null {
  if (e.respaldo) return 'No se pudieron leer los datos de la empresa (nombre y logo).';
  if (e.logo_url && !logoIncrustado) return 'No se pudo cargar el logo de la empresa.';
  return null;
}

export function colorSeguro(c: string | null | undefined): string | null {
  return c && /^#[0-9A-Fa-f]{6}$/.test(c) ? c : null;
}

/** «Turnos · <nombre corto>», el formato de los títulos de pestaña. */
export function tituloPagina(e: Pick<EmpresaPublica, 'nombre_corto'>, pagina: string): string {
  return `${pagina} · ${e.nombre_corto}`;
}

const EXTENSION: Record<string, string> = { 'image/png': 'png', 'image/jpeg': 'jpg' };
/** Tamaño máximo del logo (igual que el almacenamiento «empresa»). */
export const LOGO_MAX_BYTES = 2 * 1024 * 1024;

/**
 * Revisa el archivo del logo antes de subirlo y le da un nombre nuevo (logo-<marca de tiempo>.png), así el navegador
 * no muestra el anterior guardado en caché. Devuelve el mensaje de error en español si no sirve.
 */
export function archivoLogo(tipo: string, bytes: number, ahora = Date.now()): { ok: true; nombre: string } | { ok: false; mensaje: string } {
  const ext = EXTENSION[tipo];
  if (!ext) return { ok: false, mensaje: 'El logo debe ser una imagen PNG o JPG.' };
  if (bytes <= 0) return { ok: false, mensaje: 'Elija el archivo del logo.' };
  if (bytes > LOGO_MAX_BYTES) return { ok: false, mensaje: 'El logo pesa más de 2 MB: guárdelo más liviano y vuelva a subirlo.' };
  return { ok: true, nombre: `logo-${ahora.toString(36)}.${ext}` };
}

/** Datos del formulario Configuración → Datos de la empresa, tal como los recibe guardar_empresa. */
export const CAMPOS_EMPRESA = ['razon_social', 'nombre_corto', 'nit', 'direccion', 'ciudad', 'pais', 'telefono', 'correo',
  'sitio_web', 'tipo', 'color_primario', 'color_secundario'] as const;

export function datosFormularioEmpresa(f: { get(nombre: string): unknown }): Record<string, string> {
  const datos: Record<string, string> = {};
  for (const c of CAMPOS_EMPRESA) {
    const v = f.get(c);
    if (typeof v === 'string') datos[c] = v.trim();
  }
  // Los colores son opcionales: una casilla «sin color» manda el campo vacío.
  for (const c of ['color_primario', 'color_secundario'] as const) if (f.get(`${c}_quitar`) === 'on') datos[c] = '';
  return datos;
}

/** Datos que la empresa comparte con el exportador de Configuración comercial (guardar_empresa los copia allá). */
export const CAMPOS_COMPARTIDOS_EXPORTADOR: [keyof Empresa & string, string][] = [
  ['razon_social', 'razón social'], ['nit', 'NIT'], ['direccion', 'dirección'], ['ciudad', 'ciudad'], ['pais', 'país'],
  ['telefono', 'teléfono'], ['correo', 'correo'],
];

/** Nombres de los datos compartidos que hoy son distintos entre la empresa y el exportador (vacío = iguales). */
export function diferenciasConExportador(e: Pick<Empresa, 'razon_social' | 'nit' | 'direccion' | 'ciudad' | 'pais' | 'telefono' | 'correo'>,
  exportador: Record<string, unknown> | null | undefined): string[] {
  if (!exportador) return [];
  const igual = (a: unknown, b: unknown) => (typeof a === 'string' ? a.trim() : '').toLowerCase() === (typeof b === 'string' ? b.trim() : '').toLowerCase();
  return CAMPOS_COMPARTIDOS_EXPORTADOR.filter(([k]) => !igual((e as Record<string, unknown>)[k], exportador[k])).map(([, nombre]) => nombre);
}

/**
 * Fase 0 B · Datos de la empresa dueña de esta base (tabla «empresa», una sola fila). Funciones puras: se prueban con
 * `node --test` y las usan el servidor y el navegador. El nombre de la empresa nunca se escribe en el código.
 */

/** Lo que se ve antes de iniciar sesión (función pública empresa_publica). */
export type EmpresaPublica = { nombre_corto: string; razon_social: string; logo_url: string | null };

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
export function respaldoEmpresa(env: { nombre?: string; razonSocial?: string; logo?: string } = {}): EmpresaPublica {
  const nombre = texto(env.nombre) ?? 'Panel';
  return { nombre_corto: nombre, razon_social: texto(env.razonSocial) ?? nombre, logo_url: texto(env.logo) };
}

/** Datos públicos ordenados; lo que falte sale del respaldo. */
export function normalizarEmpresaPublica(x: unknown, respaldo: EmpresaPublica): EmpresaPublica {
  const o = (x && typeof x === 'object' ? x : {}) as Record<string, unknown>;
  const nombre = texto(o.nombre_corto) ?? respaldo.nombre_corto;
  return {
    nombre_corto: nombre,
    razon_social: texto(o.razon_social) ?? (texto(o.nombre_corto) ? nombre : respaldo.razon_social),
    logo_url: logoSeguro(texto(o.logo_url)) ?? (o.nombre_corto ? null : respaldo.logo_url),
  };
}

/** Fila completa ordenada (con sesión). */
export function normalizarEmpresa(x: unknown, respaldo: EmpresaPublica): Empresa {
  const o = (x && typeof x === 'object' ? x : {}) as Record<string, unknown>;
  return {
    ...normalizarEmpresaPublica(o, respaldo),
    nit: texto(o.nit), direccion: texto(o.direccion), ciudad: texto(o.ciudad), pais: texto(o.pais),
    telefono: texto(o.telefono), correo: texto(o.correo), sitio_web: texto(o.sitio_web),
    tipo: o.tipo === 'comercial' ? 'comercial' : 'planta',
    color_primario: colorSeguro(texto(o.color_primario)), color_secundario: colorSeguro(texto(o.color_secundario)),
  };
}

/** Solo direcciones https o archivos del propio sitio («/logo.png»): nada de javascript: ni data:. */
export function logoSeguro(url: string | null | undefined): string | null {
  if (!url) return null;
  return /^https:\/\/\S+$/.test(url) || /^\/[A-Za-z0-9._-][A-Za-z0-9._/-]*$/.test(url) ? url : null;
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

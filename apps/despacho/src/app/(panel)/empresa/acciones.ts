'use server';
import { revalidatePath, updateTag } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import { ETIQUETA_EMPRESA } from '@/lib/empresa';
import { LOGO_SITIO, NOMBRE_LOGO, datosFormularioEmpresa } from '@/lib/empresaDatos';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { mensajeError } from '@/lib/errores';

/** Campo del formulario al que apunta cada mensaje de la base (para marcarlo en rojo). */
const CAMPO_DEL_ERROR: [RegExp, string][] = [
  [/razón social/i, 'razon_social'], [/nombre corto/i, 'nombre_corto'], [/NIT/, 'nit'], [/correo/i, 'correo'],
  [/teléfono/i, 'telefono'], [/sitio web/i, 'sitio_web'], [/dirección/i, 'direccion'], [/ciudad/i, 'ciudad'], [/país/i, 'pais'],
];

/** Los datos cambian títulos, PDFs y mensajes de todo el panel: se renuevan al instante. */
function renovar() {
  updateTag(ETIQUETA_EMPRESA);
  revalidatePath('/', 'layout');
}

async function guardar(datos: Record<string, string | null>): Promise<Resultado | null> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('guardar_empresa', { p_datos: datos });
  if (!error) return null;
  if (/guardar_empresa|schema cache|does not exist/i.test(error.message)) {
    return { ok: false, mensaje: 'Esta función todavía no está habilitada. Avise al administrador del sistema.' };
  }
  const campo = CAMPO_DEL_ERROR.find(([re]) => re.test(error.message))?.[1];
  return { ok: false, mensaje: mensajeError(error), ...(campo ? { campo, errorCampo: error.message } : {}) }; // control-errores: permitido (detalle bajo el campo; el mensaje general ya pasa por mensajeError)
}

/** Configuración → Datos de la empresa (solo el administrador; la base vuelve a revisar el permiso). */
export async function guardarDatosEmpresa(_: Resultado | null, f: FormData): Promise<Resultado> {
  const r = await guardar(datosFormularioEmpresa(f));
  if (r) return r;
  renovar();
  return {
    ok: true,
    mensaje: 'Datos de la empresa guardados. Ya salen en las pantallas, los PDF y los mensajes; la razón social, el NIT, la dirección, '
      + 'la ciudad, el país, el teléfono y el correo también quedaron en los datos del exportador (proformas y contratos nuevos).',
  };
}

/**
 * Después de subir el archivo al almacenamiento «empresa», lo deja como logo. En la base se guarda solo el nombre del
 * archivo (logo-….png); la dirección la arma la app con la dirección de Supabase de esta base (empresaDatos.urlLogo).
 */
export async function fijarLogoEmpresa(nombre: string): Promise<{ ok: boolean; mensaje: string }> {
  if (!NOMBRE_LOGO.test(nombre)) return { ok: false, mensaje: 'El archivo del logo no es válido.' };
  const r = await guardar({ logo_url: nombre });
  if (r) return { ok: false, mensaje: r.mensaje };
  renovar();
  return { ok: true, mensaje: 'Logo cambiado.' };
}

/** Vuelve al logo que viene con el sitio. */
export async function usarLogoDelSitio(): Promise<{ ok: boolean; mensaje: string }> {
  const r = await guardar({ logo_url: LOGO_SITIO });
  if (r) return { ok: false, mensaje: r.mensaje };
  renovar();
  return { ok: true, mensaje: 'Se usa otra vez el logo del sitio.' };
}

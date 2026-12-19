'use server';
import { revalidatePath } from 'next/cache';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { mensajeError } from '@/lib/errores';

const MIGRACION = 'Falta aplicar en Supabase la migración de personal (20280324000100_personal_equipos_turno.sql).';

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
};
/** «4.500», «4500,50» o «4500.5» → número. */
function numero(f: FormData, k: string): number | null {
  const t = texto(f, k);
  if (t === null) return null;
  return Number(/,\d{1,2}$/.test(t) ? t.replace(/\./g, '').replace(',', '.') : t.replace(/,/g, ''));
}
function mensaje(error: { code?: string; message: string }) {
  if (error.code === 'PGRST202' || error.code === '42883' || error.code === '42P01') return MIGRACION;
  return mensajeError(error);
}

/** Crea o corrige un trabajador del catálogo Personal. */
export async function guardarTrabajador(id: string | null, _: Resultado | null, f: FormData): Promise<Resultado> {
  const nombre = texto(f, 'nombre');
  if (!nombre || nombre.length < 2) return { ok: false, mensaje: 'Escriba el nombre del trabajador.', campo: 'nombre', errorCampo: 'Dato obligatorio.' };
  const categoria = texto(f, 'categoria') ?? 'operario';
  const linea = texto(f, 'linea_id');
  if (categoria === 'jefe_turno' && !linea) {
    return { ok: false, mensaje: 'Un jefe de turno necesita su línea.', campo: 'linea_id', errorCampo: 'Elija la línea.' };
  }
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('guardar_trabajador', {
    p_id: id, p_nombre: nombre, p_documento: texto(f, 'documento'), p_telefono: texto(f, 'telefono'),
    p_area: texto(f, 'area') ?? 'planta', p_linea: linea, p_puesto: texto(f, 'puesto'), p_categoria: categoria,
    p_contrato: texto(f, 'contrato') ?? 'planta', p_fecha_ingreso: texto(f, 'fecha_ingreso'),
    p_activo: id ? f.get('activo') === 'on' : true,
    p_usuario: texto(f, 'usuario_id'), p_jefe_turno: texto(f, 'jefe_turno_id'), p_notas: texto(f, 'notas'),
  });
  if (error) return { ok: false, mensaje: mensaje(error) };
  revalidatePath('/catalogos/personal');
  if (id) redirect('/catalogos/personal?guardado=1');
  return { ok: true, mensaje: 'Trabajador agregado.' };
}

/** Crea o corrige un equipo de turno (jefe y operadores; la lista marcada reemplaza la anterior). */
export async function guardarEquipoTurno(id: string | null, _: Resultado | null, f: FormData): Promise<Resultado> {
  const nombre = texto(f, 'nombre');
  if (!nombre || nombre.length < 2) return { ok: false, mensaje: 'Escriba el nombre del equipo (por ejemplo «Equipo A»).', campo: 'nombre', errorCampo: 'Dato obligatorio.' };
  const linea = texto(f, 'linea_id');
  if (!linea) return { ok: false, mensaje: 'Elija la línea del equipo.', campo: 'linea_id', errorCampo: 'Dato obligatorio.' };
  const jefe = texto(f, 'jefe_id');
  if (!jefe) return { ok: false, mensaje: 'Elija el jefe de turno del equipo.', campo: 'jefe_id', errorCampo: 'Dato obligatorio.' };
  const integrantes = f.getAll('integrantes').filter((x): x is string => typeof x === 'string' && x !== '');
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('guardar_equipo_turno', {
    p_id: id, p_linea: linea, p_nombre: nombre, p_jefe: jefe, p_integrantes: integrantes,
    p_activo: id ? f.get('activo') === 'on' : true,
  });
  if (error) return { ok: false, mensaje: mensaje(error) };
  revalidatePath('/catalogos/personal');
  if (id) redirect('/catalogos/personal?seccion=equipos&guardado=1');
  return { ok: true, mensaje: 'Equipo de turno agregado.' };
}

/** Agrega o corrige el costo mensual de una categoría desde una fecha (solo administrador y gerencia). */
export async function guardarCostoHora(_: Resultado | null, f: FormData): Promise<Resultado> {
  const categoria = texto(f, 'categoria');
  const desde = texto(f, 'vigente_desde');
  const costo = numero(f, 'costo_mensual');
  const horas = numero(f, 'horas_mes');
  if (!categoria) return { ok: false, mensaje: 'Elija la categoría.', campo: 'categoria', errorCampo: 'Dato obligatorio.' };
  if (!desde) return { ok: false, mensaje: 'Indique desde qué fecha vale el costo.', campo: 'vigente_desde', errorCampo: 'Dato obligatorio.' };
  if (costo === null || !Number.isFinite(costo) || costo <= 0) {
    return { ok: false, mensaje: 'Escriba el costo mensual en Bs (mayor que cero).', campo: 'costo_mensual', errorCampo: 'Monto no válido.' };
  }
  if (horas === null || !Number.isFinite(horas) || horas < 40 || horas > 400) {
    return { ok: false, mensaje: 'Las horas del mes van de 40 a 400.', campo: 'horas_mes', errorCampo: 'De 40 a 400.' };
  }
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('guardar_costo_hora', {
    p_categoria: categoria, p_vigente_desde: desde, p_costo_mensual: costo, p_horas_mes: horas, p_nota: texto(f, 'nota'),
  });
  if (error) return { ok: false, mensaje: mensaje(error) };
  revalidatePath('/catalogos/personal');
  return { ok: true, mensaje: `Costo guardado: Bs ${(Math.round((costo / horas) * 100) / 100).toLocaleString('es-BO', { minimumFractionDigits: 2 })} por hora desde el ${desde.split('-').reverse().join('/')}.` };
}

'use server';
import { revalidatePath } from 'next/cache';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import type { SeccionPlanta } from './secciones';

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
};
/** «1.500», «1500,5» o «1500.5» → número; vacío → null. */
function numero(f: FormData, k: string): number | null {
  const t = texto(f, k);
  if (t === null) return null;
  const n = Number(/,\d{1,2}$/.test(t) ? t.replace(/\./g, '').replace(',', '.') : t.replace(/,/g, ''));
  return Number.isFinite(n) ? n : NaN;
}
const casilla = (f: FormData, k: string) => f.get(k) === 'on';
/** «Soya para leche» → «soya_para_leche» (código interno de la línea). */
const codigoDe = (nombre: string) =>
  nombre.normalize('NFD').replace(/[̀-ͯ]/g, '').toLowerCase().replace(/[^a-z]+/g, '_').replace(/^_+|_+$/g, '').slice(0, 30) || 'linea';

type Error = { mensaje: string; campo?: string };
type Armado = { tabla: string; datos: Record<string, unknown> } | Error;

/** Arma los datos de cada catálogo desde el formulario (y valida lo que el usuario ve primero). */
function armar(seccion: SeccionPlanta, nuevo: boolean, f: FormData): Armado {
  const activo = nuevo ? {} : { activo: casilla(f, 'activo') };
  const nombre = texto(f, 'nombre');
  if (!nombre) return { mensaje: 'Escriba el nombre.', campo: 'nombre' };
  switch (seccion) {
    case 'productores': {
      const codigo = texto(f, 'codigo')?.toUpperCase().replace(/\s+/g, '-') ?? null;
      if (!codigo || !/^[A-Z0-9][A-Z0-9-]{0,19}$/.test(codigo)) return { mensaje: 'El código lleva letras, números o guiones (hasta 20). Ej. P-001.', campo: 'codigo' };
      const telefono = texto(f, 'telefono');
      if (telefono && !/^\+?[0-9 ]{6,20}$/.test(telefono)) return { mensaje: 'El teléfono lleva solo números (y + al inicio).', campo: 'telefono' };
      return { tabla: 'productores', datos: { codigo, nombre, documento: texto(f, 'documento'), zona: texto(f, 'zona'), telefono, ...activo } };
    }
    case 'lineas':
      return { tabla: 'lineas_planta', datos: { nombre, orden: numero(f, 'orden') ?? 0, ...(nuevo ? { codigo: codigoDe(nombre) } : activo) } };
    case 'etapas': {
      const orden = numero(f, 'orden');
      if (orden === null || !Number.isInteger(orden) || orden < 1 || orden > 50) return { mensaje: 'El orden va de 1 a 50.', campo: 'orden' };
      const tol = numero(f, 'tolerancia_pct');
      if (tol !== null && (Number.isNaN(tol) || tol < 0 || tol > 20)) return { mensaje: 'La tolerancia va de 0 a 20 %.', campo: 'tolerancia_pct' };
      return {
        tabla: 'etapas_planta',
        datos: { orden, nombre, medicion: texto(f, 'medicion') ?? 'estimado', tolerancia_pct: tol, ...(nuevo ? { linea_id: texto(f, 'linea_id') } : activo) },
      };
    }
    case 'equipos': {
      const linea = texto(f, 'linea_id');
      if (!linea) return { mensaje: 'Elija la línea.', campo: 'linea_id' };
      const cap = numero(f, 'capacidad_kg_h');
      if (cap !== null && (Number.isNaN(cap) || cap < 1)) return { mensaje: 'La capacidad debe ser mayor que cero.', campo: 'capacidad_kg_h' };
      return {
        tabla: 'equipos_planta',
        datos: { linea_id: linea, etapa_id: texto(f, 'etapa_id'), nombre, capacidad_kg_h: cap, medidor_energia: casilla(f, 'medidor_energia'), ...activo },
      };
    }
    case 'silos': {
      const codigo = texto(f, 'codigo')?.toUpperCase().replace(/\s+/g, '-') ?? null;
      if (!codigo || !/^[A-Z0-9][A-Z0-9-]{0,19}$/.test(codigo)) return { mensaje: 'El código lleva letras, números o guiones (hasta 20). Ej. S-01.', campo: 'codigo' };
      const t = numero(f, 'capacidad_t');
      if (t !== null && (Number.isNaN(t) || t <= 0)) return { mensaje: 'La capacidad debe ser mayor que cero.', campo: 'capacidad_t' };
      return {
        tabla: 'silos',
        datos: {
          codigo, nombre, tipo: texto(f, 'tipo') ?? 'silo', capacidad_kg: t === null ? null : Math.round(t * 1000),
          producto_id: texto(f, 'producto_id'), admite_alergeno: casilla(f, 'admite_alergeno'), ...activo,
        },
      };
    }
    case 'motivos': {
      const tipo = texto(f, 'tipo') === 'parada' ? 'parada' : 'merma';
      return { tabla: 'motivos_planta', datos: { tipo, nombre, destino: tipo === 'merma' ? texto(f, 'destino') : null, orden: numero(f, 'orden') ?? 0, ...activo } };
    }
    case 'turnos': {
      const inicio = texto(f, 'hora_inicio');
      const fin = texto(f, 'hora_fin');
      if (!inicio) return { mensaje: 'Escriba la hora de inicio.', campo: 'hora_inicio' };
      if (!fin) return { mensaje: 'Escriba la hora de fin.', campo: 'hora_fin' };
      if (inicio === fin) return { mensaje: 'El turno empieza y termina a la misma hora.', campo: 'hora_fin' };
      return { tabla: 'turnos_plantilla', datos: { nombre, hora_inicio: inicio, hora_fin: fin, orden: numero(f, 'orden') ?? 0, ...activo } };
    }
  }
}

function mensaje(error: { code?: string; message: string }) {
  if (error.code === 'PGRST202' || error.code === '42883' || error.code === '42P01') {
    return 'Falta aplicar en Supabase la migración de catálogos de planta (20270301000100_planta_catalogos.sql).';
  }
  if (error.code === '42501') return 'Solo el administrador, gerencia o producción editan los catálogos de planta.';
  if (error.code === '23505') return 'Ya existe un registro con ese código o nombre.';
  if (error.code === '23514') return 'Algún dato está fuera de lo permitido. Revise códigos, números y horas.';
  return error.message;
}

/** Agrega (id null) o corrige un registro de un catálogo de planta. */
export async function guardarPlanta(seccion: SeccionPlanta, id: string | null, _: Resultado | null, f: FormData): Promise<Resultado> {
  const armado = armar(seccion, id === null, f);
  if ('mensaje' in armado) return { ok: false, mensaje: armado.mensaje, campo: armado.campo, errorCampo: armado.campo ? 'Revise este dato.' : undefined };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('guardar_catalogo_planta', { p_tabla: armado.tabla, p_id: id, p_datos: armado.datos });
  if (error) return { ok: false, mensaje: mensaje(error) };
  revalidatePath('/catalogos/planta');
  const volver = seccion === 'etapas' ? 'lineas' : seccion;
  if (id) redirect(`/catalogos/planta?seccion=${volver}&guardado=1`);
  return { ok: true, mensaje: 'Agregado.' };
}

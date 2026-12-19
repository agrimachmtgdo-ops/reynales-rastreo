'use server';
import { revalidatePath } from 'next/cache';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { esRubroFijo, NOMBRE_RUBRO, type Rubro } from '@/lib/recepciones';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import type { SeccionPlanta } from './secciones';
import { leerTablaAltura } from '@/lib/conteoSilos';
import { mensajeError } from '@/lib/errores';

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
    case 'proveedores': return { mensaje: 'Los proveedores se guardan con sus tipos.' };
    case 'jefes': return { mensaje: 'Los jefes de turno se guardan con su PIN.' };
    case 'tipos': {
      const recepcion = texto(f, 'recepcion');
      if (!recepcion || !['materia_prima', 'aditivo', 'otro'].includes(recepcion)) return { mensaje: 'Elija qué recepción usa este tipo.', campo: 'recepcion' };
      return { tabla: 'tipos_proveedor', datos: { nombre, recepcion, orden: numero(f, 'orden') ?? 0, ...activo } };
    }
    case 'lineas':
      return { tabla: 'lineas_planta', datos: { nombre, orden: numero(f, 'orden') ?? 0, producto_id: texto(f, 'producto_id'), ...(nuevo ? { codigo: codigoDe(nombre) } : activo) } };
    case 'etapas': {
      const orden = numero(f, 'orden');
      if (orden === null || !Number.isInteger(orden) || orden < 1 || orden > 50) return { mensaje: 'El orden va de 1 a 50.', campo: 'orden' };
      return {
        tabla: 'etapas_planta',
        datos: {
          orden, nombre, medicion: texto(f, 'medicion') ?? 'estimado',
          // T1a: dónde se mide la humedad que usa el balance en base seca.
          humedad_entrada: casilla(f, 'humedad_entrada'), humedad_salida: casilla(f, 'humedad_salida'),
          ...(nuevo ? { linea_id: texto(f, 'linea_id') } : activo),
        },
      };
    }
    case 'equipos': {
      const linea = texto(f, 'linea_id');
      if (!linea) return { mensaje: 'Elija la línea.', campo: 'linea_id' };
      const cap = numero(f, 'capacidad_kg_h');
      if (cap !== null && (Number.isNaN(cap) || cap < 1)) return { mensaje: 'La capacidad debe ser mayor que cero.', campo: 'capacidad_kg_h' };
      // Harina · energía por potencia: la potencia (kW) es obligatoria al crear; los equipos viejos la completan al editar.
      const kw = numero(f, 'potencia_kw');
      if (kw === null && nuevo) return { mensaje: 'Escriba la potencia del equipo en kW (está en su placa).', campo: 'potencia_kw' };
      if (kw !== null && (Number.isNaN(kw) || kw <= 0 || kw > 5000)) return { mensaje: 'La potencia va de 0,1 a 5.000 kW.', campo: 'potencia_kw' };
      return {
        tabla: 'equipos_planta',
        datos: { linea_id: linea, etapa_id: texto(f, 'etapa_id'), nombre, capacidad_kg_h: cap, potencia_kw: kw, horometro: casilla(f, 'horometro'),
          medidor_energia: casilla(f, 'medidor_energia'), ...activo },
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
          producto_id: texto(f, 'producto_id'), ...(f.has('linea_id') ? { linea_id: texto(f, 'linea_id') } : {}), ...activo,
        },
      };
    }
    case 'motivos': {
      const tipo = texto(f, 'tipo') === 'parada' ? 'parada' : 'merma';
      if (tipo === 'merma' && !texto(f, 'destino')) return { mensaje: 'Elija el grupo de la merma: Descarte, Aprovechado o Reproceso.', campo: 'destino' };
      const destino = tipo === 'merma' ? texto(f, 'destino') : null;
      const aSilo = destino === 'his_ext' || destino === 'partido' || destino === 'harina' || destino === 'descarte';
      const silo_id = aSilo ? texto(f, 'silo_id') : null;
      const producto_id = aSilo ? texto(f, 'producto_id') : null;
      if ((destino === 'his_ext' || destino === 'partido') && (!silo_id || !producto_id)) {
        return { mensaje: 'Lo aprovechado entra a un silo: elija el silo y el subproducto del lote.', campo: silo_id ? 'producto_id' : 'silo_id' };
      }
      if (!!silo_id !== !!producto_id) return { mensaje: 'Elija el silo y el subproducto juntos, o ninguno.', campo: 'silo_id' };
      // Producción v2 P3: la categoría y el tipo habitual ordenan el reporte de paradas (solo en motivos de parada).
      const categoria = tipo === 'parada' ? texto(f, 'categoria') : null;
      const parada_tipo = tipo === 'parada' ? texto(f, 'parada_tipo') : null;
      if (tipo === 'parada' && !['mecanica', 'electrica', 'operacion', 'materiales', 'limpieza', 'externa'].includes(categoria ?? '')) {
        return { mensaje: 'Elija la categoría de la parada: Mecánica, Eléctrica, Operación, Materiales, Limpieza o Externa.', campo: 'categoria' };
      }
      if (tipo === 'parada' && !['planificada', 'no_planificada', 'externa'].includes(parada_tipo ?? '')) {
        return { mensaje: 'Elija el tipo habitual de la parada.', campo: 'parada_tipo' };
      }
      return { tabla: 'motivos_planta', datos: { tipo, nombre, destino, silo_id, producto_id, categoria, parada_tipo, orden: numero(f, 'orden') ?? 0, ...activo } };
    }
    case 'turnos': {
      const inicio = texto(f, 'hora_inicio');
      const fin = texto(f, 'hora_fin');
      if (!inicio) return { mensaje: 'Escriba la hora de inicio.', campo: 'hora_inicio' };
      if (!fin) return { mensaje: 'Escriba la hora de fin.', campo: 'hora_fin' };
      if (inicio === fin) return { mensaje: 'El turno empieza y termina a la misma hora.', campo: 'hora_fin' };
      // Turnos por línea: vacío = turno general (lo usan las líneas sin turnos propios).
      return { tabla: 'turnos_plantilla', datos: { nombre, linea_id: texto(f, 'linea_id'), hora_inicio: inicio, hora_fin: fin, orden: numero(f, 'orden') ?? 0, ...activo } };
    }
  }
}

function mensaje(error: { code?: string; message: string }, seccion?: SeccionPlanta) {
  if (error.code === 'PGRST202' || error.code === '42883' || error.code === '42P01') {
    return 'Falta aplicar en Supabase la migración de catálogos de planta (20270301000100_planta_catalogos.sql).';
  }
  if (error.code === '42501') return 'Solo el administrador, gerencia o producción editan los catálogos de planta.';
  if (error.code === '23505') return seccion === 'turnos' ? 'Esa línea ya tiene un turno con ese nombre.' : 'Ya existe un registro con ese código o nombre.';
  if (error.code === 'P0001') return error.message;
  if (error.code === '23514') return 'Algún dato está fuera de lo permitido. Revise códigos, números y horas.';
  return mensajeError(error);
}

/** Agrega (id null) o corrige un registro de un catálogo de planta. */
export async function guardarPlanta(seccion: SeccionPlanta, id: string | null, _: Resultado | null, f: FormData): Promise<Resultado> {
  const armado = armar(seccion, id === null, f);
  if ('mensaje' in armado) return { ok: false, mensaje: armado.mensaje, campo: armado.campo, errorCampo: armado.campo ? 'Revise este dato.' : undefined };
  const supabase = await crearClienteServidor();
  // Turnos por línea: si cambia el horario de un turno ya usado, se avisa que los registrados conservan el suyo.
  const antes = seccion === 'turnos' && id
    ? (await supabase.from('turnos_plantilla').select('hora_inicio, hora_fin').eq('id', id).maybeSingle()).data as { hora_inicio: string; hora_fin: string } | null
    : null;
  let { error } = await supabase.rpc('guardar_catalogo_planta', { p_tabla: armado.tabla, p_id: id, p_datos: armado.datos });
  // Compatibilidad: la base de antes de la recepción configurable solo admite «soya» como recepción de materia prima.
  if (error?.code === '23514' && armado.tabla === 'tipos_proveedor' && armado.datos.recepcion === 'materia_prima') {
    ({ error } = await supabase.rpc('guardar_catalogo_planta', { p_tabla: armado.tabla, p_id: id, p_datos: { ...armado.datos, recepcion: 'soya' } }));
  }
  if (error) return { ok: false, mensaje: mensaje(error, seccion) };
  revalidatePath('/catalogos/planta');
  const volver = seccion === 'etapas' ? 'lineas' : seccion === 'tipos' ? 'proveedores' : seccion;
  let guardado = '1';
  if (antes && (antes.hora_inicio.slice(0, 5) !== String(armado.datos.hora_inicio).slice(0, 5) || antes.hora_fin.slice(0, 5) !== String(armado.datos.hora_fin).slice(0, 5))) {
    const { count } = await supabase.from('turnos_planta').select('id', { count: 'exact', head: true }).eq('turno_id', id!);
    if (count) guardado = 'horario';
  }
  if (id) redirect(`/catalogos/planta?seccion=${volver}&guardado=${guardado}`);
  return { ok: true, mensaje: 'Agregado.' };
}

/** Agrega (id null) o corrige un proveedor con sus tipos (uno o más). */
export async function guardarProveedor(id: string | null, _: Resultado | null, f: FormData): Promise<Resultado> {
  const falta = (campo: string, m: string): Resultado => ({ ok: false, mensaje: m, campo, errorCampo: 'Revise este dato.' });
  const nombre = texto(f, 'nombre');
  if (!nombre || nombre.length < 2) return falta('nombre', 'Escriba el nombre o razón social.');
  const codigo = texto(f, 'codigo')?.toUpperCase().replace(/\s+/g, '-') ?? null;
  if (!codigo || !/^[A-Z0-9][A-Z0-9-]{0,19}$/.test(codigo)) return falta('codigo', 'El código lleva letras, números o guiones (hasta 20). Ej. PR-001.');
  const telefono = texto(f, 'telefono');
  if (telefono && !/^\+?[0-9 ]{6,20}$/.test(telefono)) return falta('telefono', 'El teléfono lleva solo números (y + al inicio).');
  const correo = texto(f, 'correo');
  if (correo && !/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(correo)) return falta('correo', 'Revise el correo (ej. ventas@empresa.bo).');
  const tipos = f.getAll('tipos').filter((x): x is string => typeof x === 'string' && x !== '');
  if (tipos.length === 0) return { ok: false, mensaje: 'Marque al menos un tipo: qué entrega el proveedor.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('guardar_proveedor', {
    p_id: id,
    // Fase 1 · A · el municipio va solo si el formulario lo trae (acopio prendido); sin él, la base no lo toca.
    p_datos: { codigo, nombre, documento: texto(f, 'documento'), zona: texto(f, 'zona'), telefono, correo,
      ...(f.has('municipio') ? { municipio: texto(f, 'municipio') } : {}), ...(id ? { activo: casilla(f, 'activo') } : {}) },
    p_tipos: tipos,
  });
  if (error) {
    if (error.code === 'PGRST202' || error.code === '42883') return { ok: false, mensaje: 'Falta aplicar en Supabase la migración de proveedores (20270311000100_proveedores_planta.sql).' };
    return { ok: false, mensaje: mensaje(error) };
  }
  revalidatePath('/catalogos/planta');
  if (id) redirect('/catalogos/planta?seccion=proveedores&guardado=1');
  return { ok: true, mensaje: 'Proveedor agregado.' };
}

/** Agrega (id null) o corrige un jefe de turno. El PIN es obligatorio al crear; vacío al editar = no cambia. */
export async function guardarJefeTurno(id: string | null, _: Resultado | null, f: FormData): Promise<Resultado> {
  const nombre = texto(f, 'nombre');
  if (!nombre || nombre.length < 2) return { ok: false, mensaje: 'Escriba el nombre del jefe de turno.', campo: 'nombre', errorCampo: 'Dato obligatorio.' };
  const pin = texto(f, 'pin');
  if (!id && !pin) return { ok: false, mensaje: 'Escriba el PIN del jefe de turno.', campo: 'pin', errorCampo: 'De 4 a 8 números.' };
  if (pin && !/^[0-9]{4,8}$/.test(pin)) return { ok: false, mensaje: 'El PIN lleva de 4 a 8 números.', campo: 'pin', errorCampo: 'De 4 a 8 números.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('guardar_jefe_turno', { p_id: id, p_nombre: nombre, p_pin: pin, p_activo: id ? casilla(f, 'activo') : true });
  if (error) {
    if (error.code === 'PGRST202' || error.code === '42883') return { ok: false, mensaje: 'Falta aplicar en Supabase la migración de turnos (20270312000100_turnos_planta.sql).' };
    if (error.code === '23505') return { ok: false, mensaje: 'Ya hay un jefe de turno con ese nombre.', campo: 'nombre', errorCampo: 'Nombre repetido.' };
    return { ok: false, mensaje: mensaje(error) };
  }
  revalidatePath('/catalogos/planta');
  if (id) redirect('/catalogos/planta?seccion=jefes&guardado=1');
  return { ok: true, mensaje: 'Jefe de turno agregado. Ya puede firmar los turnos con su PIN.' };
}

/** Tolerancias del balance (turno, día y semana, T1a) y fin de la observación de una línea. */
export async function guardarBalanceLinea(lineaId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const tols: Record<string, number> = {};
  for (const campo of ['tolerancia_turno_pct', 'tolerancia_dia_pct', 'tolerancia_balance_pct']) {
    const v = numero(f, campo);
    if (v === null || Number.isNaN(v) || v < 0.1 || v > 10) {
      return { ok: false, mensaje: 'Cada tolerancia va de 0,1 a 10 %.', campo, errorCampo: 'De 0,1 a 10.' };
    }
    tols[campo] = v;
  }
  const hasta = texto(f, 'observacion_hasta');
  if (hasta && !/^\d{4}-\d{2}-\d{2}$/.test(hasta)) return { ok: false, mensaje: 'Revise la fecha.', campo: 'observacion_hasta' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('guardar_balance_linea', {
    p_linea: lineaId, p_tol_turno: tols.tolerancia_turno_pct, p_tol_dia: tols.tolerancia_dia_pct,
    p_tol_semana: tols.tolerancia_balance_pct, p_observacion_hasta: hasta,
  });
  if (error) return { ok: false, mensaje: mensaje(error) };
  revalidatePath('/catalogos/planta');
  return { ok: true, mensaje: 'Balance guardado.' };
}

/** Rendimiento teórico de un producto en kg por tonelada de soya (T1b): base del «% del teórico» del balance. */
export async function guardarTeorico(productoId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const crudo = String(f.get('kg_t') ?? '').trim();
  const v = Number(/^\d{1,3}(\.\d{3})+(,\d+)?$/.test(crudo) ? crudo.replace(/\./g, '').replace(',', '.') : crudo.replace(',', '.'));
  if (!crudo || !Number.isFinite(v) || v < 100 || v > 1500) return { ok: false, mensaje: 'Escriba de 100 a 1.500 kg por tonelada.', campo: 'kg_t', errorCampo: 'De 100 a 1.500.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('guardar_teorico_producto', { p_producto: productoId, p_kg_t: v });
  if (error) return { ok: false, mensaje: mensaje(error) };
  revalidatePath('/catalogos/planta');
  return { ok: true, mensaje: 'Teórico guardado.' };
}

/** Tabla de descuentos, topes de alerta y líneas que usan una materia prima o aditivo (R1). */
export async function guardarDescuentos(productoId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  let datos: { humedad_tope: number | null; impurezas_tope: number | null; humedad: { desde: number; pct: number }[]; impurezas: { desde: number; pct: number }[]; lineas: string[];
    castigos?: { rubro: string; tramos: { desde: number; relacion: number }[]; maximo: number | null; obligatorio: boolean }[] };
  try {
    datos = JSON.parse(texto(f, 'datos') ?? '');
  } catch {
    return { ok: false, mensaje: 'No se pudieron leer los rangos. Recargue la página.' };
  }
  // Tabla de castigos (soya): la base revisa todo; aquí solo lo que se puede avisar claro antes de enviar.
  for (const c of datos.castigos ?? []) {
    // Rubros propios del producto (por ejemplo, aflatoxina en ppb): su rango lo revisa la base con el de la muestra.
    if (!esRubroFijo(c.rubro)) continue;
    const nombre = NOMBRE_RUBRO[c.rubro as Rubro]?.toLowerCase() ?? c.rubro;
    for (const [k, t] of c.tramos.entries()) {
      if (!Number.isFinite(t.desde) || t.desde < 0 || t.desde > 100) return { ok: false, mensaje: `Revise la tolerancia o el tramo ${k + 1} de ${nombre} (0 a 100 %).` };
      if (!Number.isFinite(t.relacion) || t.relacion < 0 || t.relacion > 10) return { ok: false, mensaje: `Revise la relación del tramo ${k + 1} de ${nombre} (0 a 10 por punto).` };
      if (k > 0 && t.desde <= c.tramos[k - 1]!.desde) return { ok: false, mensaje: `Los tramos de ${nombre} deben ir de menor a mayor.` };
    }
    if (c.maximo != null && (c.maximo > 100 || c.maximo <= c.tramos[0]!.desde)) return { ok: false, mensaje: `El máximo de ${nombre} debe ser mayor que su tolerancia y hasta 100 %.` };
  }
  if (datos.castigos?.length && !['humedad', 'impurezas'].every((r) => datos.castigos!.some((c) => c.rubro === r))) {
    return { ok: false, mensaje: 'Escriba la tolerancia de humedad y de impurezas.' };
  }
  for (const [factor, nombre, max] of [['humedad', 'humedad', 30], ['impurezas', 'impurezas', 20]] as const) {
    const rangos = datos[factor] ?? [];
    for (const [k, r] of rangos.entries()) {
      if (!Number.isFinite(r.desde) || r.desde < 0 || r.desde > max) return { ok: false, mensaje: `Revise el «desde» del rango ${k + 1} de ${nombre} (0 a ${max} %).` };
      if (!Number.isFinite(r.pct) || r.pct < 0 || r.pct > 100) return { ok: false, mensaje: `Revise el descuento del rango ${k + 1} de ${nombre} (0 a 100 %).` };
      if (k > 0 && r.desde <= rangos[k - 1]!.desde) return { ok: false, mensaje: `Los rangos de ${nombre} deben ir de menor a mayor y sin repetirse.` };
    }
  }
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('guardar_descuentos_recepcion', { p_producto: productoId, p_datos: datos });
  if (error) {
    if (error.code === 'PGRST202' || error.code === '42883') return { ok: false, mensaje: 'Falta aplicar en Supabase la migración de tipos de producto en la recepción (20270328000100_tipos_recepcion.sql).' };
    return { ok: false, mensaje: mensaje(error) };
  }
  revalidatePath('/catalogos/planta/materias');
  revalidatePath('/produccion/recepciones/nueva');
  redirect('/catalogos/planta/materias?guardado=1');
}

/**
 * Fase 0 · D · Rubros de la muestra, clases o calibres y báscula de plataforma de una materia prima o aditivo.
 * La base revisa todo (guardar_rubros_recepcion); aquí solo lo que se puede avisar claro antes de enviar.
 */
export async function guardarRubros(productoId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  let datos: { rubros: { rubro: string; nombre: string; minimo: number | null; maximo: number | null; maximo_aceptar?: number | null }[]; clases: { codigo: string }[]; plataforma: boolean };
  try {
    datos = JSON.parse(texto(f, 'datos') ?? '');
  } catch {
    return { ok: false, mensaje: 'No se pudieron leer los rubros. Recargue la página.' };
  }
  if (!datos.rubros?.length) return { ok: false, mensaje: 'Defina al menos un rubro de la muestra (por ejemplo, humedad).' };
  for (const r of datos.rubros) {
    if (!r.rubro) return { ok: false, mensaje: `«${r.nombre}»: el nombre debe empezar con una letra.` };
    if (r.minimo == null || r.maximo == null) return { ok: false, mensaje: `«${r.nombre}»: escriba el mínimo y el máximo.` };
    if (r.maximo_aceptar != null && (r.maximo_aceptar < r.minimo || r.maximo_aceptar > r.maximo)) {
      return { ok: false, mensaje: `«${r.nombre}»: el máximo para aceptar debe estar entre el mínimo y el máximo.` };
    }
  }
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('guardar_rubros_recepcion', { p_producto: productoId, p_datos: datos });
  if (error) {
    if (error.code === 'PGRST202' || error.code === '42883') return { ok: false, mensaje: 'Falta aplicar en Supabase la migración de la recepción configurable (20271003000100_recepcion_configurable.sql).' };
    return { ok: false, mensaje: mensaje(error) };
  }
  revalidatePath('/catalogos/planta/materias');
  revalidatePath('/produccion/recepciones/nueva');
  redirect('/catalogos/planta/materias?guardado=1');
}

/** Ajustes de la recepción en dos pesadas: tolerancia de la tara y bases del descuento comercial (RC1). */
export async function guardarAjustesRecepcion(_: Resultado | null, f: FormData): Promise<Resultado> {
  const tol = numero(f, 'tolerancia');
  const hb = numero(f, 'humedad_base');
  const ib = numero(f, 'impurezas_base');
  if (tol === null || !Number.isFinite(tol) || tol < 1 || tol > 50) return { ok: false, mensaje: 'La tolerancia de la tara va de 1 a 50 %.', campo: 'tolerancia', errorCampo: 'Revise este dato.' };
  if (hb === null || !Number.isFinite(hb) || hb < 5 || hb > 30) return { ok: false, mensaje: 'La humedad base va de 5 a 30 %.', campo: 'humedad_base', errorCampo: 'Revise este dato.' };
  if (ib === null || !Number.isFinite(ib) || ib < 0 || ib > 20) return { ok: false, mensaje: 'Las impurezas base van de 0 a 20 %.', campo: 'impurezas_base', errorCampo: 'Revise este dato.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('guardar_ajustes_recepcion', { p_tolerancia: tol, p_humedad_base: hb, p_impurezas_base: ib });
  if (error) {
    if (error.code === 'PGRST202' || error.code === '42883') return { ok: false, mensaje: 'Los ajustes de la recepción no están disponibles en este momento. Avise al administrador del sistema.' };
    return { ok: false, mensaje: mensaje(error) };
  }
  revalidatePath('/catalogos/planta/materias');
  revalidatePath('/produccion/recepciones/nueva');
  return { ok: true, mensaje: 'Ajustes guardados. Las entradas nuevas ya los usan.' };
}

/** T2c: capacidad de envasado de la línea (kg/h) para el desempeño del OEE. Vacío = sin capacidad. */
export async function guardarCapacidadLinea(lineaId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  // «1.200» = 1200 (punto de miles), «850,5» = 850,5.
  const t = String(f.get('capacidad_kg_h') ?? '').trim().replace(/\s/g, '');
  const n = !t ? null : Number(/^\d{1,3}(\.\d{3})+(,\d+)?$/.test(t) ? t.replace(/\./g, '').replace(',', '.') : t.replace(',', '.'));
  if (n !== null && (Number.isNaN(n) || n < 1 || n > 1_000_000)) return { ok: false, mensaje: 'La capacidad va de 1 a 1.000.000 kg/h.', campo: 'capacidad_kg_h', errorCampo: 'De 1 a 1.000.000.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('guardar_capacidad_linea', { p_linea: lineaId, p_kg_h: n });
  if (error) {
    if (error.code === 'PGRST202' || error.code === '42883') return { ok: false, mensaje: 'Falta aplicar en Supabase la migración de paradas y OEE (20270429000100_paradas_oee_t2c.sql).' };
    return { ok: false, mensaje: mensaje(error) };
  }
  revalidatePath('/catalogos/planta');
  return { ok: true, mensaje: 'Capacidad guardada.' };
}

/**
 * Auditoría de producción · Fase 2 (17-dic): rendimiento de la línea (%), el que usa el plan y el que el cierre del día
 * compara con lo envasado ÷ la soya que salió (98 % en Soya para leche). Vacío = sin rendimiento.
 */
export async function guardarRendimientoLinea(lineaId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const n = numero(f, 'rendimiento_pct');
  if (n !== null && (Number.isNaN(n) || n < 1 || n > 100)) return { ok: false, mensaje: 'El rendimiento va de 1 a 100 %.', campo: 'rendimiento_pct', errorCampo: 'De 1 a 100.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('guardar_rendimiento_linea', { p_linea: lineaId, p_pct: n });
  if (error) {
    if (error.code === 'PGRST202' || error.code === '42883') return { ok: false, mensaje: 'Falta aplicar en Supabase la migración de la auditoría de producción, fase 2 (20280330000100_produccion_auditoria_f2.sql).' };
    return { ok: false, mensaje: mensaje(error), campo: 'rendimiento_pct' };
  }
  revalidatePath('/catalogos/planta');
  revalidatePath('/produccion');
  revalidatePath('/produccion/turnos/cierre');
  return { ok: true, mensaje: n === null ? 'Rendimiento quitado: el cierre del día ya no avisa.' : `Rendimiento guardado: ${n.toLocaleString('es-BO')} %.` };
}

/** E2: tabla de equivalencia altura → kg de un silo (reemplaza la anterior; vacía = quitar la tabla). */
export async function guardarTablaAltura(siloId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const leida = leerTablaAltura(texto(f, 'tabla') ?? '');
  if ('error' in leida) return { ok: false, mensaje: leida.error, campo: 'tabla', errorCampo: 'Revise la tabla.' };
  if (leida.filas.length === 1) return { ok: false, mensaje: 'La tabla necesita al menos 2 filas.', campo: 'tabla' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('guardar_tabla_altura_silo', { p_silo: siloId, p_filas: leida.filas });
  if (error) {
    const falta = error.code === 'PGRST202' || error.code === '42883';
    return { ok: false, mensaje: falta ? 'Falta aplicar en Supabase la migración de medida por altura (20271209000100_silos_altura_cierre_lote.sql).' : mensaje(error), campo: 'tabla' };
  }
  revalidatePath('/catalogos/planta');
  revalidatePath('/produccion/silos');
  return { ok: true, mensaje: leida.filas.length ? `Tabla guardada: ${leida.filas.length} filas.` : 'Tabla quitada: el silo se mide en kg.' };
}

/** E3a: cómo se registra la producción de la línea (pesada o estimada por horas), factor de ajuste y receta de aditivos. */
export async function guardarEstimadoLinea(lineaId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const registro = texto(f, 'registro_produccion');
  if (registro !== 'pesado' && registro !== 'estimado') return { ok: false, mensaje: 'Elija cómo se registra la producción.', campo: 'registro_produccion' };
  const factor = numero(f, 'factor_capacidad');
  if (factor === null || Number.isNaN(factor) || factor < 0.3 || factor > 1.5) return { ok: false, mensaje: 'El factor de ajuste va de 0,30 a 1,50.', campo: 'factor_capacidad', errorCampo: 'De 0,30 a 1,50.' };
  const aditivos = numero(f, 'aditivos_receta_pct');
  if (aditivos !== null && (Number.isNaN(aditivos) || aditivos < 0 || aditivos > 50)) return { ok: false, mensaje: 'La proporción de aditivos va de 0 a 50 %.', campo: 'aditivos_receta_pct', errorCampo: 'De 0 a 50.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('guardar_estimado_linea', { p_linea: lineaId, p_registro: registro, p_factor: factor, p_aditivos_pct: aditivos });
  if (error) {
    if (error.code === 'PGRST202' || error.code === '42883') return { ok: false, mensaje: 'Falta aplicar en Supabase la migración de la harina estimada (20271211000100_harina_estimado_e3a.sql).' };
    return { ok: false, mensaje: mensaje(error) };
  }
  // E3b: silo de soya de la receta.
  if (f.has('silo_materia_prima_id')) {
    const { error: e2 } = await supabase.rpc('guardar_silo_receta', { p_linea: lineaId, p_silo: texto(f, 'silo_materia_prima_id') });
    if (e2) return { ok: false, mensaje: mensaje(e2), campo: 'silo_materia_prima_id' };
  }
  // Turnos · E3 (M2): silo o almacén de donde bajan los aditivos por receta.
  if (f.has('silo_aditivos_id')) {
    const { error: e3 } = await supabase.rpc('guardar_silo_aditivos', { p_linea: lineaId, p_silo: texto(f, 'silo_aditivos_id') });
    if (e3) {
      if (e3.code === 'PGRST202' || e3.code === '42883') return { ok: false, mensaje: 'Falta aplicar en Supabase la migración de Turnos E3 (20271224000100_turnos_e3_entradas.sql).' };
      return { ok: false, mensaje: mensaje(e3), campo: 'silo_aditivos_id' };
    }
  }
  revalidatePath('/catalogos/planta');
  revalidatePath('/produccion/turnos');
  return { ok: true, mensaje: 'Estimación de la línea guardada.' };
}

/** Harina · energía por potencia: kWh de placa del mes (potencia × horas de marcha) frente a la factura → factor de carga propuesto. */
export async function calcularFactorCarga(_: Resultado | null, f: FormData): Promise<Resultado> {
  const mes = texto(f, 'mes');
  if (!mes || !/^\d{4}-\d{2}$/.test(mes)) return { ok: false, mensaje: 'Elija el mes de la factura.', campo: 'mes' };
  const factura = numero(f, 'kwh_factura');
  if (factura === null || Number.isNaN(factura) || factura <= 0) return { ok: false, mensaje: 'Escriba los kWh de la factura.', campo: 'kwh_factura' };
  const [a, m] = mes.split('-').map(Number) as [number, number];
  const hasta = new Date(Date.UTC(a, m, 0)).toISOString().slice(0, 10);
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('energia_periodo', { p_desde: `${mes}-01`, p_hasta: hasta });
  if (error) {
    if (error.code === 'PGRST202' || error.code === '42883') return { ok: false, mensaje: 'Falta aplicar en Supabase la migración 20271226000100_harina_horometro_envasado.sql.' };
    return { ok: false, mensaje: mensaje(error) };
  }
  const r = data as { turnos: number; kwh_placa: number | null; factor_actual: number };
  const placa = Number(r.kwh_placa ?? 0);
  if (!placa) return { ok: false, mensaje: `En ${mes} no hay turnos cerrados con equipos que tengan potencia: no se puede proponer el factor.` };
  const propuesto = Math.round((factura / placa) * 100) / 100;
  const n = (x: number, d = 0) => x.toLocaleString('es-BO', { minimumFractionDigits: d, maximumFractionDigits: d });
  return { ok: true, mensaje: `${r.turnos} turnos · calculado a plena carga ${n(placa)} kWh · factura ${n(factura)} kWh → factor propuesto ${n(propuesto, 2)} (hoy ${n(Number(r.factor_actual), 2)}). Escríbalo abajo y guarde para usarlo.` };
}

export async function guardarFactorCarga(_: Resultado | null, f: FormData): Promise<Resultado> {
  const factor = numero(f, 'factor_carga');
  if (factor === null || Number.isNaN(factor) || factor < 0.1 || factor > 2) return { ok: false, mensaje: 'El factor de carga va de 0,10 a 2,00.', campo: 'factor_carga', errorCampo: 'De 0,10 a 2,00.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fijar_factor_carga', { p_factor: factor });
  if (error) {
    if (error.code === 'PGRST202' || error.code === '42883') return { ok: false, mensaje: 'Falta aplicar en Supabase la migración 20271226000100_harina_horometro_envasado.sql.' };
    return { ok: false, mensaje: mensaje(error) };
  }
  revalidatePath('/catalogos/planta');
  return { ok: true, mensaje: 'Factor de carga guardado. Se aplica a la energía de todos los turnos.' };
}

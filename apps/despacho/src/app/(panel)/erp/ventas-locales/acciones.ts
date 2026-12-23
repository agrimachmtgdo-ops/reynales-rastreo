'use server';
import { revalidatePath } from 'next/cache';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { leerMonto } from '@/lib/erp';
import { lineasDeFormulario, numeroFactura } from '@/lib/ventaLocal';
import { mensajeError } from '@/lib/errores';

/**
 * Venta local · VL2 · acciones. Las reglas viven en la base (20280328000100_venta_local_vl1.sql): aquí solo se arman los
 * datos y se vuelve a la pantalla con el resultado.
 */

const RUTA = '/erp/ventas-locales';
const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
};
const uuid = (v: string | null) => (v && /^[0-9a-f-]{36}$/i.test(v) ? v : null);

/** Solo rutas de venta local; se conserva «?id=uuid» (ficha) o «?planta=uuid» (caja, precios). */
function destino(f: FormData) {
  const v = texto(f, 'volver');
  if (v && /^\/erp\/ventas-locales(\/precios|\/caja|\/carga)?(\?(id|planta)=[0-9a-f-]{36}(&fecha=\d{4}-\d{2}-\d{2})?)?$/i.test(v)) return v;
  return RUTA;
}
/** Con un error se vuelve al formulario enviado (Borrador.tsx recupera lo escrito). */
function destinoError(f: FormData) {
  const v = texto(f, 'volver_error');
  return v && /^\/erp\/ventas-locales(\/[\w-]+)*(\?[\w-]+=[\w.-]*(&[\w-]+=[\w.-]*)*)?$/.test(v) ? v : null;
}

function volver(f: FormData, ok: boolean, mensaje: string, ruta?: string): never {
  const d = (!ok && destinoError(f)) || ruta || destino(f);
  revalidatePath('/erp', 'layout');
  redirect(`${d}${d.includes('?') ? '&' : '?'}${ok ? 'ok' : 'error'}=${encodeURIComponent(mensaje)}${ok ? '' : `&intento=${Date.now().toString(36)}`}`);
}

function mensaje(error: { code?: string; message: string }) {
  if (error.code === 'PGRST202' || error.code === '42883' || error.code === '42P01') {
    return 'Esta función todavía no está habilitada. Avise al administrador del sistema.';
  }
  return mensajeError(error);
}

async function llamar(f: FormData, rpc: string, args: Record<string, unknown>, ok: string, ruta?: (data: unknown) => string) {
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc(rpc, args);
  if (error) volver(f, false, mensaje(error));
  volver(f, true, ok, ruta?.(data));
}

export async function registrarNota(f: FormData) {
  const lineas = lineasDeFormulario((k) => texto(f, k));
  if (!lineas.ok) volver(f, false, lineas.error);
  const ocasional = texto(f, 'cliente_tipo') === 'ocasional';
  const credito = texto(f, 'forma_pago') === 'credito';
  const entrega = texto(f, 'modalidad') === 'entrega';
  const p: Record<string, unknown> = {
    unidad_id: uuid(texto(f, 'unidad')),
    clave: uuid(texto(f, 'clave')), // un reintento del mismo formulario no crea otra nota
    modalidad: entrega ? 'entrega' : 'retiro',
    destino: entrega ? texto(f, 'destino') : null,
    fecha_entrega: texto(f, 'fecha_entrega'),
    flete_bs: entrega ? leerMonto(texto(f, 'flete_bs')) : null,
    placa: texto(f, 'placa'),
    conductor: texto(f, 'conductor'),
    forma_pago: credito ? 'credito' : 'contado',
    plazo_dias: credito ? Number(texto(f, 'plazo_dias') ?? 30) : 0,
    factura_numero: numeroFactura(texto(f, 'factura_numero')),
    nota: texto(f, 'nota'),
    lineas: lineas.ok ? lineas.lineas : [],
  };
  if (ocasional) {
    p.ocasional = {
      nombre: texto(f, 'oc_nombre'), documento: texto(f, 'oc_documento'), tipo_documento: texto(f, 'oc_tipo_documento'),
      telefono: texto(f, 'oc_telefono'),
    };
  } else {
    p.tercero_id = uuid(texto(f, 'tercero'));
  }
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('vl_nota_registrar', { p });
  if (error) volver(f, false, mensaje(error));
  const id = String(data);
  const { data: n } = await supabase.from('vl_notas').select('codigo, estado').eq('id', id).maybeSingle();
  const codigo = n?.codigo ?? 'La nota';
  const siguiente = n?.estado === 'por_aprobar' ? `${credito ? 'crédito pendiente de autorización de gerencia' : 'espera la aprobación de gerencia'}. No se carga hasta entonces.`
    : n?.estado === 'por_cobrar' ? 'al contado, pasa a la contadora para el cobro.' : `${credito ? 'crédito autorizado, ' : ''}lista para cargar.`;
  volver(f, true, `${codigo} registrada: ${siguiente}`, `${RUTA}?id=${id}`);
}

export async function decidirNota(f: FormData) {
  const id = uuid(texto(f, 'id'));
  const aprobar = texto(f, 'decision') === 'aprobar';
  await llamar(f, 'vl_nota_decidir', { p_id: id, p_aprobar: aprobar, p_motivo: texto(f, 'motivo') },
    aprobar ? 'Nota aprobada.' : 'Nota rechazada.');
}

export async function anularNota(f: FormData) {
  await llamar(f, 'vl_nota_anular', { p_id: uuid(texto(f, 'id')), p_motivo: texto(f, 'motivo') }, 'Nota anulada.');
}

/** F3 · El número de factura llega después del cobro: se anota sin tocar la venta ni el cobro. */
export async function vincularFactura(f: FormData) {
  await llamar(f, 'vl_factura_vincular', { p_nota: uuid(texto(f, 'id')), p_numero: texto(f, 'numero'), p_fecha: texto(f, 'fecha'), p_motivo: texto(f, 'motivo'),
    p_identidad: { sucursal: texto(f, 'sucursal'), punto_venta: texto(f, 'punto_venta'), autorizacion: texto(f, 'autorizacion') } }, 'Factura anotada en la nota.');
}

export async function fijarPrecio(f: FormData) {
  await llamar(f, 'vl_precio_fijar', {
    p_unidad: uuid(texto(f, 'unidad')), p_producto: uuid(texto(f, 'producto')), p_precio: leerMonto(texto(f, 'precio')),
    p_desde: texto(f, 'desde'),
  }, 'Precio guardado.');
}

export async function guardarPlanta(f: FormData) {
  const p: Record<string, unknown> = { activa: texto(f, 'activa') === 'si' };
  const prefijo = texto(f, 'prefijo');
  if (prefijo) p.prefijo = prefijo;
  const siguiente = texto(f, 'siguiente');
  if (siguiente) {
    const n = leerMonto(siguiente);
    if (n === null || n < 1 || !Number.isInteger(n)) volver(f, false, 'El siguiente número debe ser un entero mayor a cero.');
    p.siguiente = n;
  }
  p.caja_id = uuid(texto(f, 'caja'));
  await llamar(f, 'vl_planta_guardar', { p_unidad: uuid(texto(f, 'unidad')), p }, 'Planta guardada.');
}

export async function cobrarNota(f: FormData) {
  const medio = texto(f, 'medio') ?? 'efectivo';
  await llamar(f, 'vl_cobrar', {
    p_nota: uuid(texto(f, 'id')),
    p: { medio, cuenta_id: medio === 'efectivo' ? null : uuid(texto(f, 'cuenta')), referencia: medio === 'efectivo' ? null : texto(f, 'referencia') },
  }, `${texto(f, 'codigo') ?? 'La nota'} cobrada: queda lista para cargar.`);
}

export async function cerrarCaja(f: FormData) {
  await llamar(f, 'vl_caja_cerrar', {
    p_unidad: uuid(texto(f, 'unidad')), p_fecha: texto(f, 'fecha'), p_contado: leerMonto(texto(f, 'contado')), p_motivo: texto(f, 'motivo'),
  }, 'Caja del día cerrada.');
}

/** Carga en almacén: por cada producto, hasta dos lotes con sus sacos contados (lote_<línea>_<n>, sacos_<línea>_<n>). */
export async function cargarNota(f: FormData) {
  const cargas: { linea_id: string; lote_id: string; sacos: number }[] = [];
  for (const linea of f.getAll('linea').map(String)) {
    if (!uuid(linea)) continue;
    for (const k of [0, 1]) {
      const lote = uuid(texto(f, `lote_${linea}_${k}`));
      const sacos = leerMonto(texto(f, `sacos_${linea}_${k}`));
      if (!lote && sacos === null) continue;
      if (!lote) volver(f, false, 'Elija el lote de cada producto.');
      if (sacos === null || sacos <= 0 || !Number.isInteger(sacos)) volver(f, false, 'Escriba los sacos contados de cada lote (número entero).');
      cargas.push({ linea_id: linea, lote_id: lote!, sacos: sacos! });
    }
  }
  if (cargas.length === 0) volver(f, false, 'Indique el lote y los sacos de cada producto.');
  await llamar(f, 'vl_cargar', { p_nota: uuid(texto(f, 'id')), p_cargas: cargas },
    `${texto(f, 'codigo') ?? 'La nota'} cargada: portería ya puede dejarla salir.`);
}

/** Devolución después de la salida: sacos por lote que vuelven; la aprueba gerencia (nota de crédito y vuelta al lote). */
export async function registrarDevolucion(f: FormData) {
  const cargas: { carga_id: string; sacos: number }[] = [];
  for (const carga of f.getAll('carga').map(String)) {
    if (!uuid(carga)) continue;
    const sacos = leerMonto(texto(f, `dev_${carga}`));
    if (sacos === null || sacos === 0) continue;
    if (sacos < 0 || !Number.isInteger(sacos)) volver(f, false, 'Los sacos que vuelven deben ser un número entero.');
    cargas.push({ carga_id: carga, sacos });
  }
  if (cargas.length === 0) volver(f, false, 'Escriba cuántos sacos vuelven de al menos un lote.');
  await llamar(f, 'vl_devolucion_registrar', { p_nota: uuid(texto(f, 'id')), p: { cargas, motivo: texto(f, 'motivo') } },
    'Devolución registrada: espera la aprobación de gerencia.');
}

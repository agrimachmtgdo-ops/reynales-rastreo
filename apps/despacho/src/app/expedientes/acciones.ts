'use server';
import { revalidatePath } from 'next/cache';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { mensajeError } from '@/lib/errores';
import { DEPOSITO_GD, revisarArchivo, rutaNueva } from '@/lib/gd/archivo';
import { numero, tramoDe, type Requisito } from '@/lib/gd/textos';
import type { ResultadoFormulario as R } from '@/componentes/errorCampo';

/** Acciones de los expedientes. Cada una llama a una función de la base, que vuelve a comprobar el permiso. */
const t = (d: FormData, k: string) => String(d.get(k) ?? '').trim();
const nulo = (d: FormData, k: string) => t(d, k) || null;
const mal = (mensaje: string, campo?: string): R => ({ ok: false, mensaje, campo });
const productosDe = (d: FormData) => [...new Set(d.getAll('productos').map(String).filter(Boolean))].sort();

async function llamar(funcion: string, datos: Record<string, unknown>, listo: string, expediente?: string): Promise<R> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc(funcion, datos);
  if (error) return mal(mensajeError(error));
  revalidatePath(expediente ? `/expedientes/${expediente}` : '/expedientes', expediente ? 'page' : 'layout');
  return { ok: true, mensaje: listo };
}

export async function abrirExpediente(_: R | null, d: FormData): Promise<R> {
  const mercado = t(d, 'mercado');
  if (!mercado) return mal('Elija el tipo de operación.', 'mercado');
  if (mercado === 'exportacion' && !t(d, 'pais')) return mal('Elija el país de destino.', 'pais');
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('gd_expediente_abrir', {
    p: { clave: t(d, 'clave'), titulo: t(d, 'titulo'), unidad_id: nulo(d, 'unidad_id'), mercado, pais: nulo(d, 'pais'), cliente_id: nulo(d, 'cliente_id'), responsable_id: nulo(d, 'responsable_id'), productos: productosDe(d), modalidad: nulo(d, 'modalidad') },
  });
  if (error) return mal(mensajeError(error));
  redirect(`/expedientes/${data as string}`);
}
export async function cambiarExpediente(_: R | null, d: FormData): Promise<R> {
  const id = t(d, 'id'); const revision = Number(t(d, 'revision')); const motivo = t(d, 'motivo');
  const p: Record<string, unknown> = {};
  for (const k of ['titulo', 'mercado', 'estado']) if (d.has(k) && t(d, k) !== t(d, `${k}_antes`)) p[k] = t(d, k);
  for (const k of ['cliente_id', 'responsable_id']) if (d.has(k) && t(d, k) !== t(d, `${k}_antes`)) p[k] = nulo(d, k);
  const mercado = t(d, 'mercado') || t(d, 'mercado_antes'); const o: Record<string, unknown> = {};
  if (d.has('pais') && t(d, 'pais') !== t(d, 'pais_antes') && mercado === 'exportacion') o.pais = nulo(d, 'pais');
  if (d.has('modalidad') && (t(d, 'modalidad') !== t(d, 'modalidad_antes') || (p.mercado && t(d, 'modalidad')))) o.modalidad = nulo(d, 'modalidad');
  if (d.has('productos') && productosDe(d).join() !== t(d, 'productos_antes')) o.productos = productosDe(d);
  const operacion = Object.keys(o).length > 0;
  if (!Object.keys(p).length && !operacion) return mal('No cambió ningún dato.');
  const supabase = await crearClienteServidor();
  let nueva = revision;
  if (Object.keys(p).length) {
    const { data, error } = await supabase.rpc('gd_expediente_cambiar', { p_id: id, p_revision: revision, p, p_motivo: motivo });
    if (error) return mal(mensajeError(error));
    nueva = data as number;
  }
  if (operacion) {
    const { error } = await supabase.rpc('gd_expediente_operacion', { p_id: id, p_revision: nueva, p: o, p_motivo: motivo });
    if (error) return mal(`${Object.keys(p).length ? 'Los demás datos se guardaron, pero no el destino, el producto ni la modalidad. ' : ''}${mensajeError(error)}`);
  }
  revalidatePath(`/expedientes/${id}`);
  return { ok: true, mensaje: 'Guardado.' };
}

export type Vigencia = { vigencia: string; desde: string; hasta: string; motivoVigencia: string };
/** Registra el documento. Si se confirma que no vence, la base exige que lo diga Contabilidad o Gerencia: si no puede, queda «desconocida» y se avisa. */
export async function crearDocumento(p: { expediente: string | null; tipo: string; numero: string; fecha: string } & Vigencia): Promise<{ id?: string; error?: string; aviso?: string }> {
  const supabase = await crearClienteServidor(); const con = p.vigencia === 'con';
  if (con && !(p.desde && p.hasta)) return { error: 'Escriba desde y hasta cuándo rige, o elija «No lo sé todavía».' };
  const { data, error } = await supabase.rpc('gd_documento_crear', {
    p: { expediente_id: p.expediente, tipo: p.tipo, numero: p.numero || null, fecha: p.fecha || null, vigente_desde: (con && p.desde) || null, vigente_hasta: (con && p.hasta) || null },
  });
  if (error) return { error: mensajeError(error) };
  if (p.vigencia !== 'sin') return { id: data as string };
  const v = await supabase.rpc('gd_documento_vigencia', { p_id: data, p: { vigente_desde: p.desde || null, sin_vencimiento: true }, p_motivo: p.motivoVigencia });
  return { id: data as string, aviso: v.error ? `La vigencia quedó desconocida: ${mensajeError(v.error)}` : undefined };
}
export async function completarVigencia(_: R | null, d: FormData): Promise<R> {
  const sin = t(d, 'vigencia') === 'sin';
  return llamar('gd_documento_vigencia', { p_id: t(d, 'id'), p: { vigente_desde: nulo(d, 'vigente_desde'), vigente_hasta: sin ? null : nulo(d, 'vigente_hasta'), sin_vencimiento: sin }, p_motivo: nulo(d, 'motivo_vigencia') }, 'Vigencia guardada.', nulo(d, 'expediente') ?? undefined);
}
/** Ruta opaca donde el navegador deja el archivo. La base comprueba, al subir, que la persona pueda cargar en ese documento. */
export async function pedirRuta(documento: string, mime: string): Promise<{ ruta?: string; error?: string }> {
  try { return { ruta: rutaNueva(documento, mime) }; } catch { return { error: 'Solo se admiten PDF, fotos (JPG, PNG, WebP), XML y Excel (.xlsx).' }; }
}
/** Lee del depósito lo que se guardó, comprueba qué es y lo registra como versión. Lo que diga el navegador no cuenta. */
export async function registrarVersion(p: { documento: string; ruta: string; mime: string; nombre: string; variante: string; motivo: string; expediente: string | null }): Promise<R> {
  if (!p.ruta.startsWith(`${p.documento}/`)) return mal('El archivo no corresponde a ese documento.');
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.storage.from(DEPOSITO_GD).download(p.ruta);
  if (error || !data) return mal('No se pudo leer el archivo subido. Vuelva a cargarlo.');
  const r = revisarArchivo(new Uint8Array(await data.arrayBuffer()), p.mime);
  if (!r.ok) return mal(r.mensaje);
  const { data: v, error: e } = await supabase.rpc('gd_version_registrar', {
    p_documento: p.documento, p_ruta: p.ruta, p_sha256: r.sha256, p_bytes: r.bytes, p_mime: r.mime, p_variante: p.variante, p_nombre: p.nombre.slice(0, 200), p_motivo: p.motivo || null,
  });
  if (e) return mal(mensajeError(e));
  revalidatePath(p.expediente ? `/expedientes/${p.expediente}` : '/expedientes/corporativos');
  return { ok: true, mensaje: (v as { repetida?: boolean } | null)?.repetida ? 'Ese archivo ya estaba guardado: no se duplicó.' : 'Archivo guardado.' };
}
export const anularDocumento = async (_: R | null, d: FormData) => llamar('gd_documento_anular', { p_id: t(d, 'id'), p_motivo: t(d, 'motivo') }, 'Documento anulado. Se conserva en el historial.', nulo(d, 'expediente') ?? undefined);

export async function ajustarRequisito(_: R | null, d: FormData): Promise<R> {
  const p: Record<string, unknown> = {};
  for (const k of ['responsable_id', 'vence', 'no_aplica']) if (d.has(k) && t(d, k) !== t(d, `${k}_antes`)) p[k] = nulo(d, k);
  if (!Object.keys(p).length) return mal('No cambió ningún dato.');
  return llamar('gd_requisito_ajustar', { p_id: t(d, 'id'), p }, 'Guardado.', t(d, 'expediente'));
}
export const agregarRequisito = async (_: R | null, d: FormData) => llamar('gd_requisito_agregar', { p_expediente: t(d, 'expediente'), p_tipo: t(d, 'tipo'), p_obligatorio: t(d, 'pide') === 'obligatorio', p_motivo: t(d, 'motivo') }, 'Documento pedido.', t(d, 'expediente'));
export async function guardarRegla(_: R | null, d: FormData): Promise<R> {
  const pide = t(d, 'pide');
  return llamar('gd_requisito_regla', { p: { mercado: t(d, 'mercado'), pais: t(d, 'mercado') === 'exportacion' ? nulo(d, 'pais') : null, cliente_id: nulo(d, 'cliente_id'), producto_id: nulo(d, 'producto_id'), modalidad: nulo(d, 'modalidad'), tipo: t(d, 'tipo'), area: t(d, 'area'),
    obligatorio: pide === 'obligatorio', exime: pide === 'exime', activo: pide !== 'no', motivo: nulo(d, 'motivo') } }, 'Regla guardada. Vale para los expedientes nuevos.');
}
export type Pedido = Pick<Requisito, 'tipo' | 'area' | 'obligatorio' | 'momento' | 'origen' | 'exento'>;
/** Qué documentos pediría una operación con las reglas guardadas. */
export async function simularRequisitos(p: Record<string, string>): Promise<{ filas?: Pedido[]; error?: string }> {
  const { data, error } = await (await crearClienteServidor()).rpc('gd_requisitos_simular', { p });
  return error ? { error: mensajeError(error) } : { filas: data as Pedido[] };
}

export const asignarComercioExterior = async (_: R | null, d: FormData) => llamar('gd_comercio_exterior_asignar', { p_usuario: t(d, 'usuario'), p_asignado: t(d, 'asignado') === 'si' }, 'Guardado.');
export async function registrarEnsayo(_: R | null, d: FormData): Promise<R> {
  return llamar('gd_respaldo_registrar', { p_ensayado_en: nulo(d, 'fecha'), p_archivos: Number(t(d, 'archivos')) || 0, p_responsable: t(d, 'responsable'), p_evidencia: t(d, 'evidencia') }, 'Ensayo registrado. El depósito ya recibe originales.');
}

const IMPORTES = ['total', 'mercaderia', 'flete_nacional', 'flete_internacional', 'otros_gastos', 'descuento', 'tipo_cambio'];
function leerFactura(d: FormData): { p?: Record<string, unknown>; error?: R } {
  const p: Record<string, unknown> = {};
  for (const k of ['cuf', 'numero', 'fecha_emision', 'moneda', 'comprador', 'comprador_nit', 'emisor_nit']) if (d.has(k)) p[k] = nulo(d, k);
  for (const k of IMPORTES) if (d.has(k)) { const n = numero(t(d, k), k === 'tipo_cambio'); if (Number.isNaN(n)) return { error: mal('Escriba el importe solo con números.', k) }; p[k] = n; }
  return { p };
}
export async function registrarFactura(_: R | null, d: FormData): Promise<R> {
  const { p, error: e } = leerFactura(d);
  if (e) return e;
  const supabase = await crearClienteServidor(); const expediente = t(d, 'expediente');
  const { data, error } = await supabase.rpc('gd_factura_registrar', { p: { ...p, expediente_id: expediente } });
  if (error) return mal(mensajeError(error));
  revalidatePath(`/expedientes/${expediente}`);
  const r = data as { repetida: boolean; visible: boolean; provisional?: boolean; mensaje?: string; expediente_id?: string };
  if (r.repetida) return { ok: false, mensaje: r.mensaje ?? (r.expediente_id === expediente ? 'Esa factura ya está en este expediente (mismo NIT y CUF).' : 'Esa factura ya está registrada en otro expediente (mismo NIT y CUF).') };
  return { ok: true, mensaje: r.provisional ? 'Quedó como provisional: el CUF no se pudo comprobar. Revise las observaciones.' : 'Factura registrada. Cargue el archivo. Antes de validarla, Contabilidad debe comparar el CUF con el original, porque se escribió a mano.' };
}
/** Un renglón como lo escribe la persona: todo texto. Aquí se vuelve número; la base repite las cuentas. */
export interface LineaTexto { clase: string; codigo: string; descripcion: string; producto_id: string; unidad: string; cantidad: string; kg_unidad: string; precio: string; descuento: string; importe: string }
function leerLineas(d: FormData): { lineas?: Record<string, unknown>[]; error?: R } {
  let xs: LineaTexto[]; try { xs = JSON.parse(t(d, 'lineas') || '[]'); } catch { return { error: mal('No se pudo leer el detalle.') }; }
  const lineas: Record<string, unknown>[] = [];
  for (const [i, x] of xs.entries()) {
    const n = Object.fromEntries((['cantidad', 'kg_unidad', 'precio', 'descuento', 'importe'] as const).map((k) => [k, numero(x[k])]));
    if (!x.descripcion?.trim() || Object.values(n).some((v) => Number.isNaN(v)) || n.cantidad === null || n.precio === null || n.importe === null) return { error: mal(`Renglón ${i + 1}: complete la descripción, la cantidad, el precio y el importe.`) };
    lineas.push({ clase: x.clase, codigo: x.codigo, descripcion: x.descripcion, producto_id: x.producto_id || null, unidad: x.unidad, ...n });
  }
  return { lineas };
}
const extrasDetalle = (d: FormData) => { const n = numero(t(d, 'total_bob')); return Number.isNaN(n) ? null : { total_bob: n, incoterm: nulo(d, 'incoterm') }; };
export async function guardarDetalle(_: R | null, d: FormData): Promise<R> {
  const { lineas, error } = leerLineas(d); if (error) return error;
  const extra = extrasDetalle(d); if (!extra) return mal('Escriba el importe solo con números.', 'total_bob');
  const { data, error: e } = await (await crearClienteServidor()).rpc('gd_factura_detalle', { p_id: t(d, 'id'), p_revision: Number(t(d, 'revision')), p: { ...extra, lineas }, p_motivo: nulo(d, 'motivo') });
  if (e) return mal(mensajeError(e));
  revalidatePath(`/expedientes/${t(d, 'expediente')}`);
  const n = (data as { faltas: unknown[] }).faltas.length;
  return { ok: true, mensaje: n ? 'Detalle guardado. Revise lo que falta, en la misma factura.' : 'Detalle guardado: cantidades, precios y totales cuadran.' };
}

export interface Comparacion { estado: string; cuf: string | null; qr?: string; texto?: string; otro?: string; lectura?: { nit: string; numero: string; fecha: string; sector: number }; mercado?: string; mercado_expediente: string; repetida?: { visible: boolean; id?: string; numero?: string; expediente_id?: string; codigo?: string; /** El CUF está completo y es el mismo hasta el último carácter. */ identica?: boolean } }
export type Sugerencia = { producto_id: string | null; clase: string; kg_unidad: number | null } | null;
/** Lo leído en el equipo de la persona, comparado por la base. No guarda nada. */
export async function comprobarLectura(expediente: string, lecturas: unknown[], lineas: { codigo: string; descripcion: string; unidad: string }[]): Promise<{ comparacion?: Comparacion; sugerencias?: Sugerencia[]; error?: string }> {
  const s = await crearClienteServidor();
  const [c, g] = await Promise.all([s.rpc('gd_factura_comprobar', { p_expediente: expediente, p_lecturas: lecturas }), s.rpc('gd_factura_sugerir', { p_lineas: lineas })]);
  return c.error ? { error: mensajeError(c.error) } : { comparacion: c.data as Comparacion, sugerencias: (g.data ?? []) as Sugerencia[] };
}
export interface FilaComparada { fila?: number; factura_id?: string; numero?: string; situacion: 'conciliada' | 'redondeo' | 'por_revisar'; hallazgos: string[]; estado?: string; importe_sin?: number; importe_aqui?: number; diferencia?: number; fecha_sin?: string; fecha_cuf?: string; fecha_aqui?: string; numero_sin?: string; numero_cuf?: string; numero_aqui?: string }
export interface HojaSin { desde: string | null; hasta: string | null; cuentas: { conciliadas: number; redondeo: number; por_revisar: number; del_reporte: number }; filas: FilaComparada[] }
/** Compara el reporte de ventas del SIN con las facturas registradas. La base no guarda nada ni lo toma como evidencia. */
export async function compararSin(emisor: string, mes: string, parte: string, filas: unknown[]): Promise<{ hojas?: HojaSin[]; error?: string }> {
  const tramo = tramoDe(mes, parte); if (!tramo) return { error: 'Elija el mes.' };
  const { data, error } = await (await crearClienteServidor()).rpc('gd_sin_comparar', { p_emisor: emisor, p_desde: tramo.desde, p_hasta: tramo.hasta, p_filas: filas });
  return error ? { error: mensajeError(error) } : { hojas: (data as { hojas: HojaSin[] }).hojas };
}
export async function registrarLeida(d: FormData): Promise<R & { documento?: string }> {
  const { p, error } = leerFactura(d); if (error) return error;
  const { lineas, error: malas } = leerLineas(d); if (malas) return malas;
  const extra = extrasDetalle(d); if (!extra) return mal('Escriba el importe solo con números.', 'total_bob');
  const expediente = t(d, 'expediente'); let lecturas: unknown; let archivo: unknown;
  try { lecturas = JSON.parse(t(d, 'lecturas')); archivo = JSON.parse(t(d, 'archivo_leido')); } catch { return mal('Vuelva a leer el archivo.'); }
  const supabase = await crearClienteServidor();
  const { data, error: e } = await supabase.rpc('gd_factura_registrar_leida', { p: { ...p, expediente_id: expediente }, p_lecturas: lecturas, p_archivo: archivo });
  if (e) return mal(mensajeError(e));
  const r = data as { id: string | null; documento_id?: string; repetida: boolean; provisional?: boolean; mensaje?: string; expediente_id?: string; revision?: number; parcial?: boolean; por_contrastar?: boolean };
  if (r.repetida) return mal(r.mensaje ?? (r.expediente_id === expediente ? 'Esa factura ya está en este expediente (mismo NIT y CUF). No se registró otra vez.' : 'Esa factura ya está registrada en otro expediente (mismo NIT y CUF). No se registró otra vez.'));
  let falta = '';
  if (lineas!.length) { const x = await supabase.rpc('gd_factura_detalle', { p_id: r.id, p_revision: r.revision, p: { ...extra, lineas } }); if (x.error) falta = ` El detalle de productos no se guardó: ${mensajeError(x.error)}`; }
  revalidatePath(`/expedientes/${expediente}`);
  return { ok: true, documento: r.documento_id, mensaje: (r.provisional ? 'Quedó como provisional: su identidad no está comprobada. Revise las observaciones.' : r.por_contrastar ? 'Factura registrada. Antes de validarla, Contabilidad debe comparar el CUF con el original.' : 'Factura registrada: el QR y el texto dicen el mismo CUF.') + (r.parcial ? ' La lectura fue parcial: faltan páginas por comparar.' : '') + falta };
}
export async function rectificarFactura(_: R | null, d: FormData): Promise<R> {
  const { p, error } = leerFactura(d);
  if (error) return error;
  for (const k of Object.keys(p!)) if (String(p![k] ?? '') === t(d, `${k}_antes`)) delete p![k];
  if (!Object.keys(p!).length) return mal('No cambió ningún dato.');
  return llamar('gd_factura_rectificar', { p_id: t(d, 'id'), p_revision: Number(t(d, 'revision')), p, p_motivo: t(d, 'motivo') }, 'Factura corregida. Hay que validarla de nuevo.', t(d, 'expediente'));
}
export const validarFactura = async (_: R | null, d: FormData) => llamar('gd_factura_validar', { p_id: t(d, 'id'), p_revision: Number(t(d, 'revision')) }, 'Factura validada.', t(d, 'expediente'));
export const estadoSin = async (_: R | null, d: FormData) => llamar('gd_factura_estado_sin',
  { p_id: t(d, 'id'), p_revision: Number(t(d, 'revision')), p_estado: t(d, 'estado'), p_motivo: t(d, 'motivo'), p_evidencia: nulo(d, 'evidencia'), p_sustituta: nulo(d, 'sustituta') }, 'Estado ante el SIN registrado.', t(d, 'expediente'));

export async function enlazar(_: R | null, d: FormData): Promise<R> {
  if (!t(d, 'destino')) return mal('Elija qué enlazar.', 'destino');
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('gd_vincular', { p_expediente: t(d, 'expediente'), p_tipo: t(d, 'tipo'), p_destino: t(d, 'destino'), p_factura: nulo(d, 'factura') });
  if (error) return mal(mensajeError(error));
  revalidatePath(`/expedientes/${t(d, 'expediente')}`);
  const r = data as { vinculado: boolean; inconsistencias?: string[]; pendientes?: string[]; estado?: string };
  if (!r.vinculado) return mal(`No se enlazó: ${(r.inconsistencias ?? []).join(' ')}`);
  return { ok: true, mensaje: r.estado ? `Asociación provisional. ${(r.pendientes ?? []).join(' ') || 'Contabilidad debe confirmarla.'}` : 'Enlazado.' };
}
export async function confirmarVinculo(_: R | null, d: FormData): Promise<R> {
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('gd_vinculo_confirmar', { p_id: t(d, 'id'), p_comprobacion: nulo(d, 'comprobacion') });
  if (error) return mal(mensajeError(error));
  revalidatePath(`/expedientes/${t(d, 'expediente')}`);
  const r = data as { estado: string; pendientes: string[] };
  return r.estado === 'confirmada' ? { ok: true, mensaje: 'Vinculación confirmada.' } : mal(`Todavía no se puede confirmar. ${r.pendientes.join(' ')}`);
}
export const rechazarVinculo = async (_: R | null, d: FormData) => llamar('gd_vinculo_rechazar', { p_id: t(d, 'id'), p_motivo: t(d, 'motivo') }, 'Vinculación rechazada.', t(d, 'expediente'));
export const desvincular = async (_: R | null, d: FormData) => llamar('gd_desvincular', { p_id: t(d, 'id'), p_motivo: t(d, 'motivo') }, 'Enlace quitado. Queda en el historial.', t(d, 'expediente'));

export const crearObservacion = async (_: R | null, d: FormData) => llamar('gd_observacion_crear', {
  p: { expediente_id: t(d, 'expediente'), documento_id: nulo(d, 'documento_id'), gravedad: t(d, 'gravedad'), detalle: t(d, 'detalle'), responsable_id: nulo(d, 'responsable_id'), vence: nulo(d, 'vence') },
}, 'Observación registrada.', t(d, 'expediente'));
export const asignarObservacion = async (_: R | null, d: FormData) => llamar('gd_observacion_asignar', { p_id: t(d, 'id'), p_responsable: nulo(d, 'responsable_id'), p_vence: nulo(d, 'vence') }, 'Asignada.', t(d, 'expediente'));
export const resolverObservacion = async (_: R | null, d: FormData) => llamar('gd_observacion_resolver', { p_id: t(d, 'id'), p_estado: t(d, 'estado'), p_resolucion: t(d, 'resolucion') }, 'Observación cerrada.', t(d, 'expediente'));
export const observarMovimiento = async (_: R | null, d: FormData) => llamar('gd_almacen_observar', { p_expediente: t(d, 'expediente'), p_detalle: t(d, 'detalle') }, 'Diferencia enviada al responsable del expediente.');
export async function avisosVistos(): Promise<void> {
  await (await crearClienteServidor()).rpc('gd_avisos_vistos', { p_ids: null });
  revalidatePath('/expedientes');
}

/** Propone una equivalencia, una clase, un rango o una tolerancia. No rige hasta que Gerencia lo aprueba. */
export async function proponerParametro(_: R | null, d: FormData): Promise<R> {
  const n = Object.fromEntries(['valor', 'minimo', 'maximo'].map((k) => [k, numero(t(d, k))])); for (const [k, v] of Object.entries(n)) if (Number.isNaN(v)) return mal('Escriba la cifra solo con números.', k);
  return llamar('gd_parametro_proponer', { p: { tipo: t(d, 'tipo'), texto: nulo(d, 'texto'), producto_id: nulo(d, 'producto_id'), clase: nulo(d, 'clase'), mercado: nulo(d, 'mercado'), moneda: nulo(d, 'moneda'), ...n, desde: nulo(d, 'desde'), respaldo: t(d, 'respaldo') } }, 'Propuesto. Rige cuando la Gerencia lo apruebe.');
}
export async function decidirParametro(_: R | null, d: FormData): Promise<R> {
  const estado = t(d, 'estado'); return llamar('gd_parametro_decidir', { p_id: t(d, 'id'), p_estado: estado, p_motivo: nulo(d, 'motivo'), p_hasta: nulo(d, 'hasta') }, estado === 'aprobado' ? 'Aprobado.' : estado === 'rechazado' ? 'Rechazado.' : 'Retirado.');
}
/** Pide que un renglón mal emitido valga otros kilos en los informes internos. La factura no se toca. */
export async function pedirCorreccion(_: R | null, d: FormData): Promise<R> {
  const kg = numero(t(d, 'kg')); if (kg === null || Number.isNaN(kg)) return mal('Escriba los kilos correctos de todo el renglón.', 'kg');
  return llamar('gd_correccion_pedir', { p: { linea_id: t(d, 'linea'), kg, producto_id: nulo(d, 'producto_id'), motivo: t(d, 'motivo'), respaldo: t(d, 'respaldo'), respaldo_id: nulo(d, 'respaldo_id') } }, 'Corrección solicitada. Falta que Contabilidad la revise y Gerencia la autorice.', t(d, 'expediente'));
}
export async function pasoCorreccion(_: R | null, d: FormData): Promise<R> {
  return llamar('gd_correccion_paso', { p_id: t(d, 'id'), p_revision: Number(t(d, 'revision')), p_estado: t(d, 'estado'), p_nota: nulo(d, 'nota'), p_documento: nulo(d, 'documento') }, 'Guardado.', t(d, 'expediente'));
}
export async function anotarKilos(_: R | null, d: FormData): Promise<R> {
  const kg = numero(t(d, 'kg')); if (Number.isNaN(kg)) return mal('Escriba los kilos solo con números.', 'kg'); return llamar('gd_documento_kilos', { p_id: t(d, 'id'), p_kg: kg }, 'Guardado.', t(d, 'expediente'));
}

/** CAIPJ-01: a qué producto del informe corresponde un producto del ERP o un nombre de factura. */
export async function proponerCorrespondencia(_: R | null, d: FormData): Promise<R> {
  return llamar('caipj_correspondencia_proponer', { p: { producto_id: nulo(d, 'producto_id'), texto: nulo(d, 'texto'), codigo: nulo(d, 'codigo'), respaldo: t(d, 'respaldo') } }, 'Propuesta. Rige cuando la Gerencia la apruebe.');
}
export async function proponerPrecio(_: R | null, d: FormData): Promise<R> {
  const valor = numero(t(d, 'valor')); if (!valor || Number.isNaN(valor)) return mal('Escriba el precio solo con números.', 'valor');
  return llamar('caipj_precio_proponer', { p: { codigo: t(d, 'codigo'), desde: t(d, 'desde'), hasta: t(d, 'hasta'), moneda: t(d, 'moneda'), unidad: t(d, 'unidad'), operacion: t(d, 'operacion'), valor, estado: t(d, 'estado'), fuente: nulo(d, 'fuente'), respaldo: nulo(d, 'respaldo') } }, 'Registrado. Sirve para borradores hasta que la Gerencia lo apruebe.');
}
export async function pasoPrecio(_: R | null, d: FormData): Promise<R> {
  const e = t(d, 'estado'); return llamar('caipj_precio_paso', { p_id: t(d, 'id'), p_estado: e, p_texto: nulo(d, 'texto'), p_documento: null, p_hasta: nulo(d, 'hasta') }, e === 'respaldado' ? 'Respaldo registrado. Falta que lo valide Contabilidad.' : e === 'validado' ? 'Validado. Falta que lo apruebe la Gerencia.' : e === 'aprobado' ? 'Aprobado.' : 'Sustituido.');
}
export async function proponerCriterio(_: R | null, d: FormData): Promise<R> {
  return llamar('caipj_criterio_proponer', { p: { codigo: nulo(d, 'codigo'), precio: t(d, 'precio'), desde: t(d, 'desde'), hasta: t(d, 'hasta'), respaldo: t(d, 'respaldo') } }, 'Propuesto. Rige cuando la Gerencia lo apruebe.');
}
/** Saldo declarado o conteo físico. Ninguno de los dos mueve el inventario del ERP. */
export async function registrarExistencia(_: R | null, d: FormData): Promise<R> {
  const tm = numero(t(d, 'tm')); if (tm === null || Number.isNaN(tm) || tm < 0) return mal('Escriba las toneladas solo con números. Si no hay, escriba 0.', 'tm'); const cuenta = t(d, 'que') === 'conteo'; const p = { codigo: t(d, 'codigo'), unidad_id: t(d, 'unidad_id'), gestion: Number(t(d, 'gestion')), tm, fecha: t(d, 'fecha'), respaldo: t(d, 'respaldo'), contado_por: nulo(d, 'contado_por') };
  return llamar(cuenta ? 'caipj_existencia_contar' : 'caipj_existencia_declarar', { p }, cuenta ? 'Conteo registrado.' : 'Saldo declarado registrado. No abre la gestión.');
}
export async function conciliarExistencia(_: R | null, d: FormData): Promise<R> {
  const de = (k: string) => d.getAll(k).map((x) => String(x).trim()); const [fechas, conceptos, sentidos, tms, respaldos] = ['m_fecha', 'm_concepto', 'm_sentido', 'm_tm', 'm_respaldo'].map(de) as [string[], string[], string[], string[], string[]]; const filas = fechas.map((fecha, i) => ({ fecha, concepto: conceptos[i]!, tm: tms[i]!, sentido: sentidos[i], respaldo: respaldos[i]! })).filter((m) => m.fecha || m.concepto || m.tm || m.respaldo); const movimientos: { fecha: string; concepto: string; tm: number; respaldo: string }[] = [];
  for (const m of filas) { const n = numero(m.tm); if (!n || Number.isNaN(n) || n < 0 || !m.fecha) return mal('Cada movimiento lleva fecha, concepto, toneladas y respaldo.'); movimientos.push({ fecha: m.fecha, concepto: m.concepto, tm: m.sentido === 'salida' ? -n : n, respaldo: m.respaldo }); }
  return llamar('caipj_existencia_conciliar', { p_id: t(d, 'id'), p_movimientos: movimientos, p_sin_movimientos: d.get('sin_movimientos') === 'si', p_explicacion: nulo(d, 'explicacion') }, 'Saldo conciliado.');
}
export async function decidirCaipj(_: R | null, d: FormData): Promise<R> {
  const estado = t(d, 'estado'); return llamar('caipj_decidir', { p_que: t(d, 'que'), p_id: t(d, 'id'), p_estado: estado, p_motivo: nulo(d, 'motivo'), p_hasta: nulo(d, 'hasta') }, estado === 'aprobado' ? 'Aprobado.' : estado === 'rechazado' ? 'Rechazado.' : 'Retirado.');
}

'use server';
import { revalidatePath } from 'next/cache';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { mensajeError as traducirError } from '@/lib/errores';
import { MENSAJE_TELEFONO, normalizarTelefono } from '@/lib/tipos';
import { revisarNumeros } from '@/lib/numeros';

export interface Resultado {
  ok: boolean;
  mensaje: string;
  /** Campo con error, para mostrar el mensaje junto a él. */
  campo?: string;
  errorCampo?: string;
}

// Campo de teléfono de cada tabla (se guarda siempre con código de país).
const CAMPO_TELEFONO: Partial<Record<Tabla, string>> = {
  clientes: 'whatsapp',
  transportistas: 'telefono',
  conductores: 'telefono',
};

/** Normaliza el teléfono de la fila; devuelve un error junto al campo si no tiene código de país. */
function revisarTelefono(tabla: Tabla, fila: Record<string, unknown>): Resultado | null {
  const campo = CAMPO_TELEFONO[tabla];
  const valor = campo ? fila[campo] : null;
  if (!campo || typeof valor !== 'string') return null;
  const normal = normalizarTelefono(valor);
  if (!normal) {
    return { ok: false, mensaje: `Revise el teléfono: «${valor}» no tiene código de país.`, campo, errorCampo: MENSAJE_TELEFONO };
  }
  fila[campo] = normal;
  return null;
}

type Tabla = 'clientes' | 'transportistas' | 'conductores' | 'vehiculos' | 'ubicaciones' | 'productos';

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
};
const numero = (f: FormData, k: string) => {
  const v = texto(f, k);
  return v === null ? null : Number(v.replace(',', '.'));
};

/**
 * Une el código de país que muestra el formulario («+591») con el número escrito («71234567»).
 * Si el número ya trae «+», «00» o el código, se deja como está; la normalización lo revisa después.
 */
function conPrefijo(numero: string | null, prefijo: string | null): string | null {
  if (!numero) return null;
  const n = numero.trim();
  if (!prefijo || n.startsWith('+') || n.startsWith('00')) return n;
  const codigo = prefijo.replace(/\D/g, '');
  const digitos = n.replace(/\D/g, '').replace(/^0+/, '');
  if (!digitos) return null;
  return digitos.startsWith(codigo) && digitos.length > codigo.length + 6 ? `+${digitos}` : `+${codigo}${digitos}`;
}

// ---- Lectura de cada formulario (la misma para crear y editar) ----
const DATOS: Record<Tabla, (f: FormData) => Record<string, unknown>> = {
  clientes: (f) => ({
    razon_social: texto(f, 'razon_social'),
    nit_ruc: texto(f, 'nit_ruc'),
    pais: texto(f, 'pais') ?? 'BO',
    // Corrección 1: al editar no vienen (son los del contacto principal); solo al crear el cliente.
    ...(f.has('whatsapp') ? { contacto: texto(f, 'contacto'), whatsapp: conPrefijo(texto(f, 'whatsapp'), texto(f, 'whatsapp_prefijo')) } : {}),
    correo: texto(f, 'correo'),
    // Solo viene en el formulario del administrador; si no viene, no se toca.
    ...(f.has('comercial_id') ? { comercial_id: texto(f, 'comercial_id') } : {}),
    // Ventana de recepción (entrega 6): solo viene si la base ya tiene las columnas.
    // Dirección (V1b, para la proforma): solo viene si la base ya tiene la columna.
    ...(f.has('direccion') ? { direccion: texto(f, 'direccion') } : {}),
    // Ficha con ciudad (2026-12-12): solo viene si la base ya tiene la columna.
    ...(f.has('ciudad') ? { ciudad: texto(f, 'ciudad') } : {}),
    ...(f.has('ventana_desde') ? { ventana_desde: texto(f, 'ventana_desde'), ventana_hasta: texto(f, 'ventana_hasta') } : {}),
    // Días de recepción (Nuevo pedido · paso 3): solo vienen si la base ya tiene la columna.
    ...(f.has('dias_recepcion_enviado')
      ? { dias_recepcion: [...new Set(f.getAll('dias_recepcion').map(Number))].filter((d) => Number.isInteger(d) && d >= 1 && d <= 7).sort() }
      : {}),
  }),
  transportistas: (f) => ({
    razon_social: texto(f, 'razon_social'),
    nit: texto(f, 'nit'),
    contacto: texto(f, 'contacto'),
    telefono: conPrefijo(texto(f, 'telefono'), texto(f, 'telefono_prefijo')),
    clausula_rastreo_aceptada_en: texto(f, 'clausula_rastreo_aceptada_en'),
  }),
  conductores: (f) => ({
    transportista_id: texto(f, 'transportista_id'),
    nombre: texto(f, 'nombre'),
    ci: texto(f, 'ci'),
    telefono: conPrefijo(texto(f, 'telefono'), texto(f, 'telefono_prefijo')),
    licencia: texto(f, 'licencia'),
  }),
  vehiculos: (f) => ({
    transportista_id: texto(f, 'transportista_id'),
    placa: texto(f, 'placa')?.toUpperCase().replace(/\s+/g, ''),
    marca: texto(f, 'marca'),
    capacidad_tn: numero(f, 'capacidad_tn'),
    tipo: texto(f, 'tipo'),
    color: texto(f, 'color'),
    modelo: texto(f, 'modelo'),
    configuracion: texto(f, 'configuracion'),
    peso_bruto_max_kg: ((t) => (t === null || Number.isNaN(t) ? null : Math.round(t > 100 ? t : t * 1000)))(numero(f, 'peso_bruto_max_t')),
  }),
  ubicaciones: (f) => ({
    nombre: texto(f, 'nombre'),
    ciudad: texto(f, 'ciudad'),
    pais: texto(f, 'pais') ?? 'BO',
    tipo: texto(f, 'tipo'),
    lat: numero(f, 'lat'),
    lon: numero(f, 'lon'),
    radio_m: numero(f, 'radio_m') ?? 500,
  }),
  productos: (f) => ({
    nombre: texto(f, 'nombre'),
    codigo: texto(f, 'codigo')?.toUpperCase() ?? null,
    // «Otra» (o ninguna pastilla elegida) toma el texto escrito a mano.
    presentacion: [null, '__otra'].includes(texto(f, 'presentacion') ?? null) ? texto(f, 'presentacion_otra') : texto(f, 'presentacion'),
    partida_arancelaria: texto(f, 'partida_arancelaria'),
    ...(f.has('nombre_documentos') ? { nombre_documentos: texto(f, 'nombre_documentos') } : {}),
    vida_util_dias: numero(f, 'vida_util_dias'),
    prefijo_lote: texto(f, 'prefijo_lote')?.toUpperCase().replace(/[^A-Z]/g, '') || null,
    // Casillas: sin marcar no llegan en el formulario, así que se guarda false explícito.
    control_rojo_fenol: f.get('control_rojo_fenol') === 'on',
    intervalo_rojo_fenol_min: numero(f, 'intervalo_rojo_fenol_min') ?? 120,
    control_fisico: f.get('control_fisico') === 'on',
    ...(f.has('producto_base_id') ? { producto_base_id: texto(f, 'producto_base_id') } : {}),
    // Control de producción (migración 20270301000100_planta_catalogos).
    ...(f.has('tipo_material') ? { tipo_material: texto(f, 'tipo_material') ?? 'terminado' } : {}),
    // Plan de producción: el formulario pide toneladas; se guarda en kg.
    ...(f.has('plan_campos') ? {
      se_planifica: f.get('se_planifica') === 'on',
      capacidad_kg_dia: kgDeToneladas(numero(f, 'capacidad_t_dia')),
      dias_liberacion: numero(f, 'dias_liberacion') ?? 0,
      stock_seguridad_kg: kgDeToneladas(numero(f, 'stock_seguridad_t')) ?? 0,
    } : {}),
  }),
};

/** «145» t → 145000 kg; vacío → null. */
function kgDeToneladas(t: number | null): number | null {
  return t == null || Number.isNaN(t) ? null : Math.round(t * 1000 * 10) / 10;
}

const ETIQUETA: Record<Tabla, string> = {
  clientes: 'Cliente',
  transportistas: 'Transportista',
  conductores: 'Chofer',
  vehiculos: 'Vehículo',
  ubicaciones: 'Ubicación',
  productos: 'Producto',
};

// Campo que identifica a cada registro, para avisar de duplicados.
const CAMPO_NOMBRE: Partial<Record<Tabla, string>> = {
  clientes: 'razon_social',
  transportistas: 'razon_social',
  conductores: 'nombre',
  ubicaciones: 'nombre',
  productos: 'nombre',
};

function mensajeError(error: { code?: string; message: string }): string {
  if (error.code === '23505') return 'Ya existe un registro con ese dato (por ejemplo, la misma placa o el mismo código).';
  if (error.code === '23514' && error.message.includes('partida_arancelaria')) return 'La partida arancelaria solo lleva números y puntos, por ejemplo 1101.00.00.';
  if (error.code === '23514' && error.message.startsWith('Teléfono no válido')) return error.message;
  if (error.code === '23514' && error.message.includes('clientes_ventana_valida')) return 'La ventana de recepción lleva las dos horas y la de inicio debe ser antes que la de cierre.';
  if (error.code === '23514' && error.message.includes('clientes_dias_recepcion_validos')) return 'Marque al menos un día en que el cliente recibe.';
  if (error.code === '23514') return 'Algún dato no tiene el formato correcto (revise placa, coordenadas o radio).';
  if (error.code === '42501') return 'Su usuario no tiene permiso para modificar catálogos.';
  return traducirError(error);
}

async function hayDuplicado(tabla: Tabla, fila: Record<string, unknown>, exceptoId?: string) {
  const campo = CAMPO_NOMBRE[tabla];
  const valor = campo ? fila[campo] : null;
  if (!campo || typeof valor !== 'string') return false;
  const supabase = await crearClienteServidor();
  let consulta = supabase.from(tabla).select('id').ilike(campo, valor).limit(1);
  if (exceptoId) consulta = consulta.neq('id', exceptoId);
  const { data } = await consulta;
  return (data ?? []).length > 0;
}

async function crear(tabla: Tabla, f: FormData): Promise<Resultado> {
  const fila = DATOS[tabla](f);
  const errorNumero = revisarNumeros(fila, { permitirNegativos: ['lat', 'lon'] });
  if (errorNumero) return errorNumero;
  const errorTelefono = revisarTelefono(tabla, fila);
  if (errorTelefono) return errorTelefono;
  if (await hayDuplicado(tabla, fila)) {
    return { ok: false, mensaje: `Ya existe un registro llamado "${String(fila[CAMPO_NOMBRE[tabla]!])}". Use "Editar" en la lista.` };
  }
  const supabase = await crearClienteServidor();
  const { error } = await supabase.from(tabla).insert(fila);
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/catalogos');
  return { ok: true, mensaje: `${ETIQUETA[tabla]} guardado.` };
}

async function actualizar(tabla: Tabla, id: string, f: FormData): Promise<Resultado> {
  const fila = DATOS[tabla](f);
  const errorNumero = revisarNumeros(fila, { permitirNegativos: ['lat', 'lon'] });
  if (errorNumero) return errorNumero;
  const errorTelefono = revisarTelefono(tabla, fila);
  if (errorTelefono) return errorTelefono;
  if (await hayDuplicado(tabla, fila, id)) {
    return { ok: false, mensaje: `Ya existe otro registro llamado "${String(fila[CAMPO_NOMBRE[tabla]!])}".` };
  }
  const supabase = await crearClienteServidor();
  const { error } = await supabase.from(tabla).update(fila).eq('id', id);
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/catalogos');
  redirect(`/catalogos?pestana=${tabla}&guardado=1`);
}

export async function crearCliente(_: Resultado | null, f: FormData) { return crear('clientes', f); }
export async function crearTransportista(_: Resultado | null, f: FormData) { return crear('transportistas', f); }
export async function crearConductor(_: Resultado | null, f: FormData) { return crear('conductores', f); }
export async function crearVehiculo(_: Resultado | null, f: FormData) { return crear('vehiculos', f); }
export async function crearUbicacion(_: Resultado | null, f: FormData) { return crear('ubicaciones', f); }
export async function crearProducto(_: Resultado | null, f: FormData) { return crear('productos', f); }

export async function actualizarRegistro(tabla: Tabla, id: string, _: Resultado | null, f: FormData) {
  return actualizar(tabla, id, f);
}

/** Activa o desactiva un chofer, una ubicación o un producto (no se borran, para conservar el historial). */
export async function alternarActivo(tabla: 'conductores' | 'ubicaciones' | 'productos', id: string, activo: boolean): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.from(tabla).update({ activo }).eq('id', id);
  // Se devuelve el mensaje (no se lanza): en producción Next oculta el texto de los errores lanzados.
  if (error) return { ok: false, mensaje: `No se pudo ${activo ? 'activar' : 'desactivar'}: ${mensajeError(error)}` };
  revalidatePath('/catalogos');
  return { ok: true, mensaje: activo ? 'Activado.' : 'Desactivado.' };
}

/**
 * ADMINISTRADOR: habilita como operador de transbordo una cuenta ya creada en Supabase
 * (Authentication → Add user, con «Auto Confirm User»).
 */
export async function registrarOperador(_: Resultado | null, f: FormData): Promise<Resultado> {
  const correo = texto(f, 'correo');
  const nombre = texto(f, 'nombre');
  const transportista = texto(f, 'transportista_id');
  if (!correo) return { ok: false, mensaje: 'Escriba el correo de la cuenta.', campo: 'correo', errorCampo: 'Dato obligatorio.' };
  if (!nombre) return { ok: false, mensaje: 'Escriba el nombre del operador.', campo: 'nombre', errorCampo: 'Dato obligatorio.' };
  if (!transportista) return { ok: false, mensaje: 'Elija la empresa.', campo: 'transportista_id', errorCampo: 'Dato obligatorio.' };
  const telefonoTexto = texto(f, 'telefono');
  const telefono = telefonoTexto ? normalizarTelefono(telefonoTexto) : null;
  if (telefonoTexto && !telefono) return { ok: false, mensaje: 'Revise el teléfono.', campo: 'telefono', errorCampo: MENSAJE_TELEFONO };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('registrar_operador', {
    p_correo: correo, p_nombre: nombre, p_transportista: transportista, p_telefono: telefono,
  });
  if (error) return { ok: false, mensaje: traducirError(error) };
  revalidatePath('/catalogos');
  return { ok: true, mensaje: `Listo: ${nombre} ya puede entrar con su correo y contraseña. Verá la sección «Transbordo» en el celular.` };
}

/** ADMINISTRADOR: activa o desactiva un operador (no se borra, para conservar el historial). */
export async function alternarOperador(id: string, activo: boolean): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.from('operadores_transbordo').update({ activo }).eq('id', id);
  if (error) return { ok: false, mensaje: `No se pudo ${activo ? 'activar' : 'desactivar'} el operador: ${mensajeError(error)}` };
  revalidatePath('/catalogos');
  return { ok: true, mensaje: activo ? 'Operador activado.' : 'Operador desactivado.' };
}

/** Documentos que exige un cliente: «exige», «no_requerido» o vacío (regla general). Solo se guardan los cambios. */
export async function guardarRequisitosCliente(clienteId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const { CLAVES_REQUISITO } = await import('@/lib/documentos');
  const supabase = await crearClienteServidor();
  const { data: actuales, error: errorLeer } = await supabase.from('requisitos_documentos')
    .select('documento, requerido').eq('alcance', 'cliente').eq('cliente_id', clienteId);
  if (errorLeer) return { ok: false, mensaje: traducirError(errorLeer, 'No se pudieron leer los documentos del cliente.') };
  const antes = new Map((actuales ?? []).map((r) => [r.documento as string, r.requerido ? 'exige' : 'no_requerido']));
  let cambios = 0;
  for (const clave of CLAVES_REQUISITO) {
    const v = f.get(`req_${clave}`);
    const nuevo = v === 'exige' || v === 'no_requerido' ? v : null;
    if ((antes.get(clave) ?? null) === nuevo) continue;
    const { error } = await supabase.rpc('fijar_requisito_cliente', { p_cliente: clienteId, p_documento: clave, p_estado: nuevo });
    if (error) return { ok: false, mensaje: traducirError(error) };
    cambios++;
  }
  revalidatePath('/catalogos');
  return { ok: true, mensaje: cambios ? `Documentos del cliente guardados (${cambios} ${cambios === 1 ? 'cambio' : 'cambios'}).` : 'No había cambios.' };
}

/** ADMINISTRADOR: agrega o reactiva una regla general (todos, fuera de Bolivia o un país). */
export async function guardarRequisitoGeneral(_: Resultado | null, f: FormData): Promise<Resultado> {
  const documento = String(f.get('documento') ?? '');
  const alcance = String(f.get('alcance') ?? '');
  const pais = String(f.get('pais') ?? '') || null;
  if (!documento) return { ok: false, mensaje: 'Elija el documento.', campo: 'documento', errorCampo: 'Dato obligatorio.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('guardar_requisito_general', { p_documento: documento, p_alcance: alcance, p_pais: pais, p_activo: true });
  if (error) return { ok: false, mensaje: traducirError(error) };
  revalidatePath('/catalogos');
  return { ok: true, mensaje: 'Regla guardada.' };
}

/** ADMINISTRADOR: activa o desactiva una regla general. */
export async function alternarRequisitoGeneral(documento: string, alcance: string, pais: string | null, activo: boolean): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('guardar_requisito_general', { p_documento: documento, p_alcance: alcance, p_pais: pais, p_activo: activo });
  if (error) return { ok: false, mensaje: `No se pudo cambiar la regla: ${mensajeError(error)}` };
  revalidatePath('/catalogos');
  return { ok: true, mensaje: activo ? 'Regla activada.' : 'Regla desactivada.' };
}

// Solo se abren enlaces de Google Maps (evita que el servidor visite direcciones arbitrarias).
const HOSTS_MAPA = new Set(['maps.app.goo.gl', 'goo.gl', 'maps.google.com', 'www.google.com', 'google.com', 'www.google.com.bo', 'maps.google.com.bo']);

/**
 * Abre un enlace corto de Google Maps (maps.app.goo.gl/…) y devuelve la dirección completa,
 * que sí trae las coordenadas. Solo para personal con sesión.
 */
export async function resolverEnlaceMapa(enlace: string): Promise<{ ok: boolean; url?: string; mensaje?: string }> {
  const supabase = await crearClienteServidor();
  const { data: { user } } = await supabase.auth.getUser();
  if (!user) return { ok: false, mensaje: 'Sesión vencida: vuelva a entrar.' };
  let actual: URL;
  try {
    actual = new URL(enlace.trim());
  } catch {
    return { ok: false, mensaje: 'No es un enlace válido.' };
  }
  for (let salto = 0; salto < 5; salto++) {
    if (actual.protocol !== 'https:' || !HOSTS_MAPA.has(actual.hostname)) {
      return { ok: false, mensaje: 'Solo se aceptan enlaces de Google Maps.' };
    }
    if (!['maps.app.goo.gl', 'goo.gl'].includes(actual.hostname)) return { ok: true, url: actual.toString() };
    try {
      const r = await fetch(actual, { redirect: 'manual', signal: AbortSignal.timeout(6000) });
      const destino = r.headers.get('location');
      if (!destino) break;
      actual = new URL(destino, actual);
    } catch {
      return { ok: false, mensaje: 'No se pudo abrir el enlace. Pruebe con el enlace completo.' };
    }
  }
  return { ok: true, url: actual.toString() };
}

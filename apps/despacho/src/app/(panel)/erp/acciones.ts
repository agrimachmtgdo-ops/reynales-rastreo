'use server';
import { revalidatePath } from 'next/cache';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { leerMonto } from '@/lib/erp';

/**
 * ERP · Fase 1 · acciones. Las reglas (quién registra, aprueba y paga; el libro de deudas) viven en la base:
 * 20280302000100_erp_fase1_compras_deudas.sql. Aquí solo se arman los datos y se vuelve a la pantalla con el resultado.
 */

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
};
const uuid = (v: string | null) => (v && /^[0-9a-f-]{36}$/i.test(v) ? v : null);

function mensaje(error: { code?: string; message: string }) {
  if (error.code === 'PGRST202' || error.code === '42883' || error.code === '42P01') {
    return 'Falta aplicar en Supabase la migración del ERP fase 1 (20280302000100_erp_fase1_compras_deudas.sql).';
  }
  return error.message;
}

function destino(f: FormData) {
  const v = texto(f, 'volver');
  return v && v.startsWith('/erp') && !v.startsWith('//') ? v.split('?')[0] : '/erp';
}

function volver(f: FormData, r: { ok: boolean; texto: string }, ruta?: string): never {
  const d = ruta ?? destino(f);
  revalidatePath('/erp', 'layout');
  redirect(`${d}?${r.ok ? 'ok' : 'error'}=${encodeURIComponent(r.texto)}`);
}

async function llamar(f: FormData, nombre: string, args: Record<string, unknown>, ok: string, ruta?: (data: unknown) => string) {
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc(nombre, args);
  if (error) volver(f, { ok: false, texto: mensaje(error) });
  volver(f, { ok: true, texto: ok }, ruta?.(data));
}

// Cargos y avisos ----------------------------------------------------------------------------------------------
export async function asignarCargo(f: FormData) {
  await llamar(f, 'erp_cargo_asignar', { p_usuario: uuid(texto(f, 'usuario')), p_cargo: texto(f, 'cargo') }, 'Cargo guardado.');
}

export async function avisoVisto(f: FormData) {
  await llamar(f, 'erp_aviso_visto', { p_id: uuid(texto(f, 'id')) }, 'Aviso marcado como visto.');
}

// Terceros -----------------------------------------------------------------------------------------------------
export async function guardarTercero(f: FormData) {
  const id = uuid(texto(f, 'id'));
  const datos = {
    nombre: texto(f, 'nombre'), tipo_persona: texto(f, 'tipo_persona'), pais: texto(f, 'pais'),
    tipo_documento: texto(f, 'tipo_documento'), documento: texto(f, 'documento'),
    condicion_tributaria: texto(f, 'condicion_tributaria'), pago_medio: texto(f, 'pago_medio'), pago_moneda: texto(f, 'pago_moneda'),
    telefono: texto(f, 'telefono'), correo: texto(f, 'correo'), direccion: texto(f, 'direccion'), ciudad: texto(f, 'ciudad'),
    roles: f.getAll('roles').filter((r): r is string => typeof r === 'string'),
    confirmar: texto(f, 'confirmar') === 'si',
  };
  await llamar(f, 'erp_tercero_guardar', { p_id: id, p: datos }, id ? 'Datos del tercero guardados.' : 'Tercero registrado.',
    (data) => `/erp/terceros/${String(data)}`);
}

export async function registrarCuenta(f: FormData) {
  await llamar(f, 'erp_cuenta_registrar', {
    p_tercero: uuid(texto(f, 'tercero')), p_banco: texto(f, 'banco'), p_numero: texto(f, 'numero'),
    p_titular: texto(f, 'titular'), p_moneda: texto(f, 'moneda'),
  }, 'Cuenta bancaria registrada. El Gerente General recibe el aviso.');
}

// Firmas (aprobar o rechazar) ------------------------------------------------------------------------------------
const DECIDIR: Record<string, { fn: string; arg: string }> = {
  soya_precio: { fn: 'erp_soya_decidir_precio', arg: 'p_lote' },
  soya_ajuste: { fn: 'erp_soya_ajuste_decidir', arg: 'p_ajuste' },
  compra: { fn: 'erp_compra_decidir', arg: 'p_id' },
  flete: { fn: 'erp_flete_decidir', arg: 'p_id' },
  estiba: { fn: 'erp_estiba_decidir', arg: 'p_id' },
  pago: { fn: 'erp_pago_decidir', arg: 'p_id' },
};

export async function decidir(f: FormData) {
  const d = DECIDIR[texto(f, 'clase') ?? ''];
  const id = uuid(texto(f, 'id'));
  if (!d || !id) volver(f, { ok: false, texto: 'No se reconoce lo que quiere aprobar.' });
  const aprobar = texto(f, 'decision') === 'aprobar';
  await llamar(f, d.fn, { [d.arg]: id, p_aprobar: aprobar, p_motivo: texto(f, 'motivo') }, aprobar ? 'Aprobado.' : 'Rechazado.');
}

// Soya -------------------------------------------------------------------------------------------------------------
export async function proponerPrecio(f: FormData) {
  await llamar(f, 'erp_soya_proponer_precio', {
    p_lote: uuid(texto(f, 'lote')), p_moneda: texto(f, 'moneda'), p_precio_t: leerMonto(texto(f, 'precio')),
    p_rau: texto(f, 'rau') === 'si', p_compra: uuid(texto(f, 'compra')), p_nota: texto(f, 'nota'),
  }, 'Precio registrado. El lote ya no recibe camiones; espera la aprobación del Gerente General.');
}

export async function registrarAjuste(f: FormData) {
  await llamar(f, 'erp_soya_ajuste_registrar', {
    p_lote: uuid(texto(f, 'lote')), p_tipo: texto(f, 'tipo'), p_valor: leerMonto(texto(f, 'valor')), p_motivo: texto(f, 'motivo'),
  }, 'Ajuste registrado. Espera la aprobación del Gerente General.');
}

// Compras ----------------------------------------------------------------------------------------------------------
export async function registrarCompra(f: FormData) {
  const lineas = [];
  for (let i = 0; i < 8; i++) {
    const descripcion = texto(f, `desc_${i}`);
    if (!descripcion) continue;
    if (leerMonto(texto(f, `cant_${i}`)) === null || leerMonto(texto(f, `precio_${i}`)) === null) {
      volver(f, { ok: false, texto: `Complete la cantidad y el precio de «${descripcion}».` });
    }
    lineas.push({ descripcion, cantidad: leerMonto(texto(f, `cant_${i}`)), unidad: texto(f, `unid_${i}`), precio: leerMonto(texto(f, `precio_${i}`)) });
  }
  const datos = {
    tercero_id: uuid(texto(f, 'tercero')), fecha: texto(f, 'fecha'), area: texto(f, 'area'), solicitante: texto(f, 'solicitante'),
    con_oc: texto(f, 'con_oc') === 'si', moneda: texto(f, 'moneda'), forma_pago: texto(f, 'forma_pago'),
    plazo_dias: texto(f, 'plazo_dias'), con_factura: texto(f, 'con_factura') === 'si', factura_numero: texto(f, 'factura_numero'),
    nota: texto(f, 'nota'), lineas,
  };
  await llamar(f, 'erp_compra_registrar', { p: datos }, 'Compra registrada. Espera su aprobación.');
}

export async function recibirCompra(f: FormData) {
  await llamar(f, 'erp_compra_recibir', { p_id: uuid(texto(f, 'id')), p_factura_numero: texto(f, 'factura_numero') },
    'Recepción confirmada: la compra ya es deuda con el proveedor.');
}

export async function anularCompra(f: FormData) {
  await llamar(f, 'erp_compra_anular', { p_id: uuid(texto(f, 'id')), p_motivo: texto(f, 'motivo') }, 'Compra anulada.');
}

// Fletes y estiba ------------------------------------------------------------------------------------------------
export async function liquidarFletes(f: FormData) {
  const viajes = f.getAll('viaje').map((v) => uuid(String(v))).filter(Boolean);
  await llamar(f, 'erp_flete_liquidar', { p_modalidad: texto(f, 'modalidad'), p_asignaciones: viajes, p_nota: texto(f, 'nota') },
    'Liquidación registrada. Espera su aprobación.');
}

export async function liquidarEstiba(f: FormData) {
  const cargas = f.getAll('carga').map((v) => String(v).split('|'))
    .map(([a, c]) => ({ asignacion_id: uuid(a ?? null), cuadrilla_id: uuid(c ?? null) }))
    .filter((x) => x.asignacion_id && x.cuadrilla_id);
  await llamar(f, 'erp_estiba_liquidar', { p_modalidad: texto(f, 'modalidad'), p_cargas: cargas, p_nota: texto(f, 'nota') },
    'Liquidación de estiba registrada. Espera su aprobación.');
}

// Anticipos y pagos ----------------------------------------------------------------------------------------------
export async function registrarPago(f: FormData) {
  const [origenTipo, origenId] = (texto(f, 'origen') ?? '').split('|');
  const datos = {
    tipo: texto(f, 'tipo'), tercero_id: uuid(texto(f, 'tercero')), beneficiario_id: uuid(texto(f, 'beneficiario')),
    moneda: texto(f, 'moneda'), monto: leerMonto(texto(f, 'monto')), medio: texto(f, 'medio'), fecha: texto(f, 'fecha'),
    origen_tipo: origenId ? origenTipo : null, origen_id: uuid(origenId ?? null), nota: texto(f, 'nota'),
  };
  await llamar(f, 'erp_pago_registrar', { p: datos }, 'Registrado. Espera su aprobación.');
}

export async function marcarPagado(f: FormData) {
  await llamar(f, 'erp_pago_pagado', { p_id: uuid(texto(f, 'id')), p_referencia: texto(f, 'referencia') },
    'Pago hecho: ya se descontó de la deuda.');
}

export async function anularPago(f: FormData) {
  await llamar(f, 'erp_pago_anular', { p_id: uuid(texto(f, 'id')), p_motivo: texto(f, 'motivo') }, 'Anulado.');
}

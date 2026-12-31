'use server';
import { revalidatePath } from 'next/cache';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { leerKg } from '@/lib/pesos';
import {
  armarRubros, errorRubro, esMateriaPrima, esRubroFijo, leerSacos, limitesRecepcion, rubrosPorOmision, totalPesadas,
  type Pesada, type RubroRecepcion, type TipoRecepcion,
} from '@/lib/recepciones';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { mensajeError } from '@/lib/errores';
import { errorHoraBoleta, errorPlaca, horaBoleta } from '@/lib/boletaRecepcion';

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
};
const decimal = (f: FormData, k: string) => {
  const t = texto(f, k);
  return t === null ? null : Number(t.replace(',', '.'));
};
const malo = (n: number | null) => n === null || !Number.isFinite(n);

/** Mensaje claro para el operador: nunca detalles técnicos de la base de datos. */
function mensaje(error: { code?: string; message: string }) {
  if (error.code === 'PGRST202' || error.code === '42883' || error.code === '42P01' || error.code === '42703') {
    return 'La recepción no está disponible en este momento. Avise al administrador del sistema.';
  }
  if (error.code === '23505') return error.message.startsWith('Ya existe') ? error.message : 'Ese número de lote ya existe. Deje el número vacío para que el sistema lo asigne.';
  return mensajeError(error);
}

/**
 * 1ª pesada: el camión llega lleno. Queda «En planta» esperando la tara (todavía sin lote).
 * Fase 0 · D: entrega chica en báscula de plataforma (una o varias pesadas, con sacos): se registra y se cierra en
 * un solo paso. Los rubros de la muestra son los del producto (los de siempre si no tiene lista propia).
 */
export async function registrarEntrada(_: Resultado | null, f: FormData): Promise<Resultado> {
  const tipo: TipoRecepcion = texto(f, 'tipo') === 'aditivo' ? 'aditivo' : 'materia_prima';
  const mp = esMateriaPrima(tipo);
  const plataforma = texto(f, 'pesaje') === 'plataforma';
  const bruto = leerKg(texto(f, 'bruto_kg') ?? '');
  // Báscula solo pesa y deja la muestra y la decisión para Calidad: es la única evaluación de ese camión.
  const paraCalidad = mp && !plataforma && texto(f, 'evalua_calidad') === '1';
  const falta = (campo: string, m: string): Resultado => ({ ok: false, mensaje: m, campo, errorCampo: 'Revise este dato.' });
  if (!texto(f, 'producto_id')) return falta('producto_id', 'Elija el tipo de producto.');
  if (!texto(f, 'proveedor_id')) return falta('proveedor_id', 'Elija el proveedor.');
  const ep = errorPlaca(texto(f, 'placa') ?? '', texto(f, 'guia') ?? '', texto(f, 'ticket') ?? '');
  if (ep) return falta('placa', ep);
  let pesadas: Pesada[] = [];
  if (!plataforma) {
    if (!texto(f, 'guia')) return falta('guia', 'Escriba el número de guía.');
    if (!texto(f, 'placa')) return falta('placa', 'Escriba la placa del camión.');
    const lim = limitesRecepcion(tipo);
    if (malo(bruto) || bruto! < lim.brutoMin || bruto! > lim.brutoMax) return falta('bruto_kg', `El peso bruto va de ${lim.brutoMin.toLocaleString('es-BO')} a ${lim.brutoMax.toLocaleString('es-BO')} kg.`);
    if (!texto(f, 'ticket')) return falta('ticket', 'Escriba el número de ticket de la balanza.');
    const eh = errorHoraBoleta(horaBoleta(texto(f, 'fecha_entrada'), texto(f, 'hora_entrada')), 'entrada');
    if (eh) return falta('hora_entrada', eh);
  } else {
    try {
      const crudo = JSON.parse(texto(f, 'pesadas') ?? '[]') as { bruto?: string; tara?: string; sacos?: string }[];
      pesadas = crudo.map((x) => ({ bruto: x.bruto?.trim() ? leerKg(x.bruto) : null, tara: x.tara?.trim() ? leerKg(x.tara) : null,
        sacos: leerSacos(x.sacos) }));
    } catch {
      return { ok: false, mensaje: 'No se pudieron leer las pesadas. Recargue la página.' };
    }
    const tot = totalPesadas(pesadas);
    if (tot.error) return falta('pesada_0', tot.error);
  }
  // «1.000» son mil sacos, en el total y en cada pesada (punto de miles); con decimales no vale.
  const sacos = leerSacos(texto(f, 'sacos'));
  if (sacos !== null && (!Number.isInteger(sacos) || sacos < 1 || sacos > 100000)) return falta('sacos', 'El número de sacos se cuenta entero (sin decimales), de 1 a 100.000.');

  // Muestra: rubros del producto elegido (la pantalla manda su lista; la base vuelve a revisar todo).
  let rubros: RubroRecepcion[];
  try {
    rubros = armarRubros(JSON.parse(texto(f, 'rubros') ?? '[]') as Partial<RubroRecepcion>[], tipo);
  } catch {
    rubros = rubrosPorOmision(tipo);
  }
  const fijos: Record<string, number | null> = {};
  const calidad: Record<string, number> = {};
  for (const r of paraCalidad ? [] : rubros) {
    const campo = esRubroFijo(r.rubro) ? `${r.rubro}_pct` : `calidad_${r.rubro}`;
    const v = decimal(f, campo);
    const e = errorRubro(r, v);
    if (e) return falta(campo, e);
    if (esRubroFijo(r.rubro)) fijos[campo] = v;
    else if (v !== null) calidad[r.rubro] = v;
  }
  const olor = texto(f, 'olor');
  const insectos = texto(f, 'insectos_vivos');
  // Ninguna respuesta se da por hecha: «normal» y «sin insectos» los dice quien tomó la muestra.
  if (mp && !paraCalidad && !['normal', 'moho', 'otro'].includes(olor ?? '')) return falta('olor', 'Responda cómo es el olor de la muestra.');
  if (mp && !paraCalidad && !['true', 'false'].includes(insectos ?? '')) return falta('insectos_vivos', 'Responda si hay insectos vivos.');
  // C2 · Materia prima: la decisión se toma antes de descargar. Rechazado: no se pide silo.
  const decision = mp && !paraCalidad ? (['aceptar', 'condicion', 'rechazar'] as const).find((d) => d === texto(f, 'decision')) ?? null : null;
  if (mp && !paraCalidad && !decision) return falta('decision', plataforma ? 'Elija qué hacer con la entrega: aceptar, aceptar con condición o rechazar.' : 'Elija qué hacer con el camión: aceptar, aceptar con condición o rechazar.');
  if (decision === 'condicion' || decision === 'rechazar') {
    if (!texto(f, 'autoriza')) return falta('autoriza', 'Elija quién autoriza.');
    const m = texto(f, 'motivo');
    if (!m || m.length < 5) return { ok: false, mensaje: 'Escriba el motivo o el acuerdo con el proveedor.', campo: 'motivo', errorCampo: 'Mínimo 5 letras.' };
  }
  if (decision !== 'rechazar' && !texto(f, 'silo_id')) return falta('silo_id', 'Elija el silo de destino.');

  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('registrar_entrada_recepcion', {
    p_datos: {
      // Materia prima: el tipo no se manda (la base nueva lo saca del producto; la anterior usaba «soya» por omisión),
      // así este panel funciona con la base antes y después de la migración 20271003000100.
      uid: texto(f, 'uid'), ...(mp ? {} : { tipo }), proveedor_id: texto(f, 'proveedor_id'), producto_id: texto(f, 'producto_id'),
      guia: texto(f, 'guia'), placa: texto(f, 'placa'), chofer: texto(f, 'chofer'), ticket: texto(f, 'ticket'),
      ...fijos, silo_id: decision === 'rechazar' ? null : texto(f, 'silo_id'), observaciones: texto(f, 'observaciones'),
      ...(plataforma
        ? { pesaje: 'plataforma', pesadas: pesadas.map((p) => ({ bruto_kg: p.bruto, tara_kg: p.tara, sacos: p.sacos })),
            confirmar_alertas: f.get('confirmar_alertas') === 'on' }
        : { bruto_kg: bruto, controles: true, entrada_en: horaBoleta(texto(f, 'fecha_entrada'), texto(f, 'hora_entrada')) }),
      ...(sacos !== null ? { sacos } : {}),
      ...(texto(f, 'clase_id') ? { clase_id: texto(f, 'clase_id') } : {}),
      ...(Object.keys(calidad).length ? { calidad } : {}),
      ...(decision ? { decision, autoriza: decision === 'aceptar' ? null : texto(f, 'autoriza'), motivo: decision === 'aceptar' ? null : texto(f, 'motivo') } : {}),
      ...(paraCalidad ? { evalua_calidad: true } : mp ? { olor, insectos_vivos: insectos === 'true' } : {}),
    },
  });
  if (error) return { ok: false, mensaje: mensaje(error) };
  revalidatePath('/produccion/recepciones');
  // Rechazado en la entrada (no descarga) o entrega en plataforma (ya cerrada): se abre su ficha.
  if (decision === 'rechazar' || plataforma) redirect(`/produccion/recepciones/${data}${plataforma && decision !== 'rechazar' ? '?nueva=1' : ''}`);
  redirect(`/produccion/recepciones?entrada=${data}`);
}

/** 2ª pesada: tara y ticket de salida. Si hay alertas, el operador las confirma. Crea el lote con el neto. */
export async function registrarSalida(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  // C2 · Si la decisión ya se tomó en la entrada, la salida no la manda (la base usa la registrada).
  const tomada = f.get('decision_tomada') === '1';
  const decision = tomada ? 'aceptar' : (['aceptar', 'condicion', 'rechazar'] as const).find((d) => d === texto(f, 'decision')) ?? 'aceptar';
  const rechaza = decision === 'rechazar';
  const taraTxt = texto(f, 'tara_kg');
  const tara = taraTxt ? leerKg(taraTxt) : null;
  if (!rechaza && (malo(tara) || tara! <= 0)) return { ok: false, mensaje: 'Escriba la tara (camión vacío).', campo: 'tara_kg', errorCampo: 'Revise este dato.' };
  if (rechaza && taraTxt && (malo(tara) || tara! <= 0)) return { ok: false, mensaje: 'Revise la tara o déjela vacía.', campo: 'tara_kg', errorCampo: 'Revise este dato.' };
  if (!rechaza && !texto(f, 'ticket')) return { ok: false, mensaje: 'Escriba el número de ticket de la balanza.', campo: 'ticket', errorCampo: 'Dato obligatorio.' };
  if (!tomada && decision !== 'aceptar') {
    if (!texto(f, 'autoriza')) return { ok: false, mensaje: 'Elija quién autoriza.', campo: 'autoriza', errorCampo: 'Dato obligatorio.' };
    const m = texto(f, 'motivo');
    if (!m || m.length < 5) return { ok: false, mensaje: 'Escriba el motivo o el acuerdo con el proveedor.', campo: 'motivo', errorCampo: 'Mínimo 5 letras.' };
  }
  const salida = horaBoleta(texto(f, 'fecha_salida'), texto(f, 'hora_salida'));
  const foto = texto(f, 'foto_boleta');
  if (!rechaza || texto(f, 'hora_salida')) {
    const eh = errorHoraBoleta(salida, 'salida');
    if (eh) return { ok: false, mensaje: eh, campo: 'hora_salida', errorCampo: 'Revise este dato.' };
  }
  if (!rechaza && !foto && f.get('foto_despues') !== 'on') return { ok: false, mensaje: 'Suba la foto de la boleta o marque «La subo después».' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('registrar_salida_recepcion', {
    p_id: id, p_datos: { controles: true, salida_en: salida, foto_boleta: foto, foto_despues: f.get('foto_despues') === 'on', tara_kg: tara, ticket: texto(f, 'ticket'), confirmar_alertas: f.get('confirmar_alertas') === 'on',
      ...(tomada ? {} : { decision, autoriza: decision === 'aceptar' ? null : texto(f, 'autoriza'), motivo: decision === 'aceptar' ? null : texto(f, 'motivo') }) },
  });
  if (error) return { ok: false, mensaje: mensaje(error) };
  revalidatePath('/produccion/recepciones');
  redirect(`/produccion/recepciones/${id}?nueva=1`);
}

/** Sube desde la ficha la foto de la boleta que quedó pendiente al cerrar. */
export async function guardarFotoBoleta(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const ruta = texto(f, 'foto_boleta');
  if (!ruta) return { ok: false, mensaje: 'Elija la foto y espere a que diga «Foto lista».' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('guardar_foto_boleta', { p_id: id, p_ruta: ruta });
  if (error) return { ok: false, mensaje: mensaje(error) };
  revalidatePath('/produccion/recepciones');
  revalidatePath(`/produccion/recepciones/${id}`);
  return { ok: true, mensaje: 'Foto de la boleta guardada.' };
}

/** C2 · Cambia la decisión de un camión en planta. Solo quien puede autorizar, con motivo; queda en el historial. */
export async function cambiarDecision(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const decision = (['aceptar', 'condicion', 'rechazar'] as const).find((d) => d === texto(f, 'decision'));
  if (!decision) return { ok: false, mensaje: 'Elija la nueva decisión.', campo: 'decision', errorCampo: 'Dato obligatorio.' };
  const m = texto(f, 'motivo');
  if (!m || m.length < 5) return { ok: false, mensaje: 'Escriba por qué cambia la decisión (mínimo 5 letras).', campo: 'motivo', errorCampo: 'Mínimo 5 letras.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('cambiar_decision_recepcion', { p_id: id, p_decision: decision, p_motivo: m });
  if (error) return { ok: false, mensaje: mensaje(error) };
  revalidatePath('/produccion/recepciones');
  redirect(decision === 'rechazar' || texto(f, 'volver') === 'ficha' ? `/produccion/recepciones/${id}` : `/produccion/recepciones/${id}/salida`);
}

/** Anula una recepción con motivo: el lote queda en 0. */
export async function anularRecepcion(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const motivo = texto(f, 'motivo');
  if (!motivo || motivo.length < 3) return { ok: false, mensaje: 'Escriba el motivo de la anulación.', campo: 'motivo', errorCampo: 'Dato obligatorio.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('anular_recepcion', { p_id: id, p_motivo: motivo });
  if (error) return { ok: false, mensaje: mensaje(error) };
  revalidatePath('/produccion/recepciones');
  revalidatePath(`/produccion/recepciones/${id}`);
  return { ok: true, mensaje: f.get('en_planta') === '1' ? 'Entrada anulada: el camión ya no figura en planta.' : 'Recepción anulada: el lote quedó en 0.' };
}

/** Rechaza un aditivo en cuarentena (no apto): el lote queda «Rechazado» y no se puede usar. */
export async function rechazarAditivo(recepcionId: string, loteId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const motivo = texto(f, 'motivo');
  if (!motivo || motivo.length < 5) return { ok: false, mensaje: 'Escriba por qué se rechaza el aditivo.', campo: 'motivo', errorCampo: 'Mínimo 5 letras.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('rechazar_aditivo', { p_lote: loteId, p_motivo: motivo });
  if (error) return { ok: false, mensaje: mensaje(error) };
  revalidatePath('/produccion/recepciones');
  revalidatePath(`/produccion/recepciones/${recepcionId}`);
  return { ok: true, mensaje: 'Aditivo rechazado: su saldo quedó en 0. Devuélvalo al proveedor y deje constancia.' };
}

/** Lote de apertura: inventario físico de soya o aditivo que ya estaba en planta al arrancar. */
export async function registrarLoteApertura(_: Resultado | null, f: FormData): Promise<Resultado> {
  const cantidad = leerKg(texto(f, 'kg') ?? '');
  if (!texto(f, 'producto_id')) return { ok: false, mensaje: 'Elija el producto.', campo: 'producto_id', errorCampo: 'Dato obligatorio.' };
  if (!texto(f, 'silo_id')) return { ok: false, mensaje: 'Elija el silo o almacén.', campo: 'silo_id', errorCampo: 'Dato obligatorio.' };
  if (malo(cantidad) || cantidad! <= 0) return { ok: false, mensaje: 'Escriba los kilos contados.', campo: 'kg', errorCampo: 'Revise este dato.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('registrar_lote_apertura', {
    p_datos: { producto_id: texto(f, 'producto_id'), silo_id: texto(f, 'silo_id'), kg: cantidad, fecha: texto(f, 'fecha'),
      codigo: texto(f, 'codigo'), observaciones: texto(f, 'observaciones') },
  });
  if (error) return { ok: false, mensaje: mensaje(error) };
  revalidatePath('/produccion/materia-prima');
  revalidatePath('/produccion/recepciones');
  return { ok: true, mensaje: `Lote de apertura registrado con ${cantidad!.toLocaleString('es-BO')} kg, en análisis: se usa cuando una persona autorizada para Calidad lo libere.` };
}

// Compras del ERP que llegan a planta (20280329000100) ------------------------------------------------------------
/**
 * Producción confirma lo que llegó de una compra (todo o una parte). La base decide permisos, que no se reciba de más y
 * el aviso a la contadora si llega incompleto. Sin montos: solo cantidades por renglón (campos «llega_<renglón>»).
 */
export async function recibirCompraProduccion(f: FormData) {
  const id = texto(f, 'id');
  const volver = (r: { ok: boolean; texto: string }, panel = false): never => {
    revalidatePath('/produccion/recepciones');
    revalidatePath('/erp', 'layout');
    const base = `/produccion/recepciones?vista=${r.ok ? 'recibidas' : 'compras'}`;
    const conPanel = panel && id && /^[0-9a-f-]{36}$/i.test(id) ? `${base}&compra=${id}` : base;
    redirect(`${conPanel}&${r.ok ? 'ok' : 'error'}=${encodeURIComponent(r.texto)}`);
  };
  if (!id || !/^[0-9a-f-]{36}$/i.test(id)) volver({ ok: false, texto: 'Elija la compra que llegó.' });
  const lineas: { linea_id: string; cantidad: number }[] = [];
  for (const [k, v] of f.entries()) {
    if (!k.startsWith('llega_') || typeof v !== 'string') continue;
    const linea = k.slice('llega_'.length);
    if (!/^[0-9a-f-]{36}$/i.test(linea)) continue;
    const n = v.trim() === '' ? 0 : Number(v.replace(/\s/g, '').replace(',', '.'));
    if (!Number.isFinite(n) || n < 0) volver({ ok: false, texto: 'Revise las cantidades: escriba solo números (cero si no llegó).' }, true);
    lineas.push({ linea_id: linea, cantidad: n });
  }
  const foto = texto(f, 'foto_ruta');
  if (foto && !/^recepciones\/[\w.-]+$/.test(foto)) volver({ ok: false, texto: 'El archivo de la boleta no es válido. Vuelva a subirlo.' }, true);
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('erp_compra_recibir', {
    p_id: id, p_lineas: lineas, p_factura_numero: texto(f, 'factura_numero'), p_foto_ruta: foto, p_nota: texto(f, 'nota'),
  });
  if (error) volver({ ok: false, texto: mensaje(error) }, true);
  // Producción no lee la tabla de compras (tiene montos): el estado lo da la misma función del panel.
  const { data: compra } = await supabase.rpc('erp_compra_para_recibir', { p_id: id });
  volver({
    ok: true,
    texto: (compra as { estado?: string } | null)?.estado === 'parcial'
      ? 'Llegada anotada. Faltan renglones: la compra queda Parcial y se avisó a la contadora.'
      : 'Llegada confirmada: la compra está completa.',
  });
}

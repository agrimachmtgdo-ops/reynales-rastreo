'use client';
import { lugarCorto, lugarCumple, opcionParaLugar, type OpcionLugar } from '@/lib/lugarPedido';
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { useState, useTransition, type FormEvent } from 'react';
import { Req } from './Obligatorio';
import { useConfirmar } from './Confirmar';
import { guardarCotizacion, type DatosCotizacion, type LineaGuardar } from '@/app/(panel)/pedidos/cotizaciones/acciones';
import { INCOTERMS, plural, TONELADAS_POR_CAMION } from '@/lib/pedidos';
import { etiquetaProducto } from '@/lib/productos';
import { pideMasDeLoLibre, textoLibres, type LibresProducto } from '@/lib/libres';
import type { TerminosPago as TerminosPagoId } from '@/lib/comercial';
import { ANTICIPO_DESDE, ANTICIPO_VENCE, calendarioCobro, CANALES_SEGUIMIENTO, condicionesPago, dinero, LC_PLAZO, seguimientoSugerido, DOCUMENTOS_MODO, fechaCorta as fechaIso, MEDIOS_PAGO_COMERCIAL, opcionesSaldoVence, partesPago, pideDocumentosModo, SALDO_DESDE, saldoVence, SEGUROS, TERMINOS_PAGO, textoSaldoDesde } from '@/lib/comercial';
import { esReglaMaritima, SEGURO_CIF, SEGURO_CIP, seguroFijo } from '@/lib/incoterms';
import { useEmpresa } from '@/componentes/EmpresaContexto';
import { ayudaIncoterm, direccionSinCiudad, MENSAJE_SIN_TC, precioNeto, revisarPiso, sumarDiasHabiles, hoyLaPaz, type Descuento, type LineaCotizacion } from '@/lib/cotizaciones';

export interface ProductoCotizable { id: string; nombre: string; codigo: string | null; presentacion: string | null; partida_arancelaria: string | null; ficha: string | null }
export interface PrecioReferencia { precio_lista: number | null; precio_piso: number | null; incoterm: string | null; lugar_id?: string | null; vigente_hasta?: string | null }
interface Opcion { id: string; nombre: string }
interface ClienteCotizable extends Opcion { contacto?: string | null; direccion?: string | null }
/** F8 · Contacto de la lista del cliente; solo quien puede aprobar recibe el botón «Acepto». */
export interface ContactoCotizable { id: string; cliente_id: string; nombre: string; cargo: string | null; puede_aprobar: boolean | null }
/** F8 · Opción del contacto escrito antes (no está en la lista del cliente). */
const ESCRITO = 'escrito';
/** Campos de la sección Pago: van juntos en «Antes de emitir». */
const CAMPOS_PAGO = ['terminos_pago', 'anticipo_pct', 'anticipo_vence', 'anticipo_plazo_dias', 'anticipo_desde', 'anticipo_fecha', 'saldo_vence', 'saldo_dias',
  'saldo_desde', 'saldo_fecha', 'documentos_modo', 'lc_plazo', 'lc_dias', 'lc_banco_emisor', 'lc_banco_confirmador', 'lc_apertura_hasta', 'medio_pago'];
interface ErrorForm { campo: string; mensaje: string }

const FRECUENTES = ['CPT', 'FCA', 'FOB'];
/** En estos Incoterms se entrega en planta: el lugar se propone solo. */
const EN_PLANTA = ['EXW', 'FCA'];
const num = (v: string) => {
  const t = v.trim();
  if (!t) return null;
  const n = Number(t.includes(',') ? t.replace(/\./g, '').replace(',', '.') : t);
  return Number.isFinite(n) ? n : null;
};
/** Fecha y hora de La Paz (UTC−4, sin horario de verano) para un campo datetime-local, y de vuelta. */
const aLocal = (iso: string) => new Date(new Date(iso).getTime() - 4 * 3600 * 1000).toISOString().slice(0, 16);
const deLocal = (local: string) => new Date(`${local}:00-04:00`).toISOString();
const aTexto = (n: number | null | undefined) => (n == null ? '' : String(n).replace('.', ','));
const fechaCorta = (f: string) => new Date(`${f}T12:00:00Z`).toLocaleDateString('es-BO', { day: '2-digit', month: '2-digit', year: 'numeric', timeZone: 'UTC' });
const kgEnvase = (envase: string | null | undefined) => {
  const m = envase?.match(/(\d+(?:[.,]\d+)?)\s*kg/i);
  return m ? Number(m[1]!.replace(',', '.')) : null;
};

type Campos = 'cliente_id' | 'contacto' | 'incoterm' | 'lugar_id' | 'puerto_embarque_id' | 'frontera_salida_id' | 'lugar_carga_id' | 'embarques_parciales' | 'embarques_parciales_detalle' | 'despacho_desde'
  | 'despacho_hasta' | 'moneda' | 'terminos_pago' | 'anticipo_pct' | 'saldo_dias' | 'saldo_desde' | 'saldo_vence' | 'saldo_fecha' | 'documentos_modo'
  | 'anticipo_vence' | 'anticipo_plazo_dias' | 'anticipo_desde' | 'anticipo_fecha' | 'anticipo_medio' | 'saldo_medio' | 'medio_pago' | 'seguro'
  | 'recargo_pct_semana' | 'recargo_tope_pct' | 'validez_dias' | 'proximo_seguimiento' | 'nota_interna'
  | 'contacto_id' | 'lc_plazo' | 'lc_dias' | 'lc_banco_emisor' | 'lc_banco_confirmador' | 'lc_apertura_hasta' | 'seguimiento_responsable' | 'seguimiento_canal';

interface LineaForm {
  clave: number;
  producto_id: string;
  presentacion: string;
  toneladas: string;
  tolerancia_pct: string;
  precio_base: string;
  descuentos: { concepto: string; tipo: 'monto_t' | 'pct'; valor: string }[];
}
let siguienteClave = 1;
const lineaVacia = (): LineaForm => ({ clave: siguienteClave++, producto_id: '', presentacion: '', toneladas: '', tolerancia_pct: '', precio_base: '', descuentos: [] });

/**
 * Cotización (= proforma), diseño «Nueva cotización - v3 varios productos»: cliente, entrega, una tabla de productos
 * (cada uno con toneladas, tolerancia, precio, descuentos y piso) y pago. Al aprobarla, cada producto genera su pedido.
 */
export default function FormularioCotizacion({
  id, inicial, lineasIniciales = [], numeroAnterior, clientes, productos, lugares, precios, tipoCambio, validez, recargo, siguienteNumero, feriados, conversacion = null,
  contactos = [], equipo = [], usuarioActual = null, libres = {},
  lugarPedidoInicial = null, mantenidoPara = null, mantenidoPor = null, puertoInicial = null, fronteraInicial = null, cargaInicial = null, parcialesInicial = null, reglaMantenidaPara = null, reglaMantenidaPor = null,
}: {
  id: string | null;
  /** Corrección 3: lugar que pidió el cliente y la decisión «Mantener» ya guardada. */
  lugarPedidoInicial?: string | null;
  /** I1 · puerto de embarque ya guardado (FAS, FOB, CFR y CIF). */
  puertoInicial?: string | null;
  /** O4 · Frontera de salida de Bolivia (opcional). */
  fronteraInicial?: string | null;
  /** I6 · lugar de carga ya guardado. */
  cargaInicial?: string | null;
  /** I7 · embarques parciales ya guardados. */
  parcialesInicial?: { permitidos: boolean | null; detalle: string | null } | null;
  /** I4 · decisión «Mantener» una regla marítima con carga en el interior, ya guardada. */
  reglaMantenidaPara?: string | null;
  reglaMantenidaPor?: string | null;
  mantenidoPara?: string | null;
  mantenidoPor?: string | null;
  inicial?: Partial<DatosCotizacion>;
  lineasIniciales?: LineaCotizacion[];
  /** «138/26» si es una nueva versión de una proforma ya numerada. */
  numeroAnterior?: string | null;
  clientes: ClienteCotizable[];
  productos: ProductoCotizable[];
  lugares: (Opcion & { tipo?: string | null; pais?: string | null })[];
  precios: Record<string, PrecioReferencia>;
  tipoCambio: number | null;
  validez: number;
  recargo: { pct_semana: number; tope_pct: number };
  siguienteNumero: string;
  feriados: string[];
  /** Corrección 1: la conversación de WhatsApp de la que sale («Cotizar con estos datos»). */
  conversacion?: string | null;
  /** F8 · Contactos de los clientes (se elige de la lista). */
  contactos?: ContactoCotizable[];
  /** Etapa 3 · Toneladas libres a 30 días por producto (solo los que se planifican). Solo informa: no bloquea. */
  libres?: Record<string, LibresProducto>;
  /** F7 · Equipo para el responsable del seguimiento y el usuario que llena el formulario. */
  equipo?: Opcion[];
  usuarioActual?: string | null;
}) {
  const router = useRouter();
  const incotermInicial = inicial?.incoterm ?? 'FCA';
  // F8 · Contacto: el guardado; si no, el de la lista con el mismo nombre; si no, el escrito antes.
  const contactosDe = (cliente: string) => contactos.filter((k) => k.cliente_id === cliente);
  const contactoPorNombre = (cliente: string, nombre: string | null | undefined) => {
    const t = (nombre ?? '').trim().toLowerCase();
    const hallados = t ? contactosDe(cliente).filter((k) => k.nombre.toLowerCase() === t || k.nombre.toLowerCase().startsWith(`${t} `)) : [];
    return hallados.length === 1 ? hallados[0]!.id : '';
  };
  const contactoInicial = inicial?.cliente_id
    ? (inicial.contacto_id && contactos.some((k) => k.id === inicial.contacto_id) ? inicial.contacto_id : contactoPorNombre(inicial.cliente_id, inicial.contacto))
      || (inicial.contacto?.trim() ? ESCRITO : '')
    : '';
  // F7 · Sin fecha de seguimiento se sugiere el siguiente día hábil a las 10:00, por WhatsApp, a cargo del comercial; queda «Sugerido» hasta confirmarlo.
  const comercialInicial = (inicial as { comercial_id?: string | null } | undefined)?.comercial_id ?? null;
  const [sugerido, setSugerido] = useState(!inicial?.proximo_seguimiento);
  const [d, setD] = useState<Record<Campos, string>>({
    cliente_id: inicial?.cliente_id ?? '',
    contacto: inicial?.contacto ?? '',
    incoterm: incotermInicial,
    // I6 · En EXW y FCA el lugar sigue a la planta de carga elegida (ya no se propone una planta fija).
    lugar_id: inicial?.lugar_id ?? '',
    puerto_embarque_id: puertoInicial ?? '',
    frontera_salida_id: fronteraInicial ?? '',
    lugar_carga_id: cargaInicial ?? '',
    embarques_parciales: parcialesInicial?.permitidos ? 'si' : 'no',
    embarques_parciales_detalle: parcialesInicial?.detalle ?? '',
    despacho_desde: inicial?.despacho_desde ?? '',
    despacho_hasta: inicial?.despacho_hasta ?? '',
    moneda: inicial?.moneda ?? 'USD',
    terminos_pago: inicial?.terminos_pago ?? 'anticipado',
    anticipo_pct: aTexto(inicial?.anticipo_pct),
    saldo_dias: inicial?.saldo_dias != null ? String(inicial.saldo_dias) : '',
    saldo_desde: inicial?.saldo_desde ?? '',
    anticipo_vence: inicial?.anticipo_vence ?? '',
    anticipo_plazo_dias: inicial?.anticipo_plazo_dias != null ? String(inicial.anticipo_plazo_dias) : '',
    anticipo_desde: inicial?.anticipo_desde ?? 'firma_contrato',
    anticipo_fecha: inicial?.anticipo_fecha ?? '',
    anticipo_medio: inicial?.anticipo_medio ?? '',
    saldo_medio: inicial?.saldo_medio ?? '',
    // F1 · Datos anteriores (sin saldo_vence) se leen por los días: 0 → antes de cargar; más de 0 → a días.
    saldo_vence: inicial?.terminos_pago ? saldoVence({ terminos_pago: inicial.terminos_pago, saldo_dias: inicial.saldo_dias, saldo_vence: inicial.saldo_vence }) ?? '' : '',
    saldo_fecha: inicial?.saldo_fecha ?? '',
    documentos_modo: inicial?.documentos_modo ?? '',
    medio_pago: inicial?.medio_pago ?? 'transferencia',
    seguro: inicial?.seguro ?? 'comprador',
    recargo_pct_semana: aTexto(inicial?.recargo_pct_semana ?? recargo.pct_semana),
    recargo_tope_pct: aTexto(inicial?.recargo_tope_pct ?? recargo.tope_pct),
    validez_dias: String(inicial?.validez_dias ?? validez),
    proximo_seguimiento: inicial?.proximo_seguimiento ? aLocal(inicial.proximo_seguimiento) : seguimientoSugerido(hoyLaPaz(), feriados),
    nota_interna: inicial?.nota_interna ?? '',
    contacto_id: contactoInicial,
    lc_plazo: inicial?.lc_plazo ?? '',
    lc_dias: inicial?.lc_dias != null ? String(inicial.lc_dias) : '',
    lc_banco_emisor: inicial?.lc_banco_emisor ?? '',
    lc_banco_confirmador: inicial?.lc_banco_confirmador ?? '',
    lc_apertura_hasta: inicial?.lc_apertura_hasta ?? '',
    seguimiento_responsable: inicial?.seguimiento_responsable ?? comercialInicial ?? usuarioActual ?? '',
    seguimiento_canal: inicial?.seguimiento_canal ?? 'whatsapp',
  });
  const [lineas, setLineas] = useState<LineaForm[]>(() => lineasIniciales.length
    ? lineasIniciales.map((l) => ({
      clave: siguienteClave++, producto_id: l.producto_id, presentacion: l.presentacion ?? '', toneladas: aTexto(l.toneladas),
      tolerancia_pct: aTexto(l.tolerancia_pct), precio_base: aTexto(l.precio_base),
      descuentos: l.descuentos.map((x) => ({ concepto: x.concepto, tipo: x.tipo, valor: aTexto(x.valor) })),
    }))
    : [lineaVacia()]);
  const [errores, setErrores] = useState<ErrorForm[]>([]);
  const [mensaje, setMensaje] = useState<string | null>(null);
  const [pendiente, iniciar] = useTransition();
  const empresa = useEmpresa();
  const [lugarPedido, setLugarPedido] = useState(lugarPedidoInicial ?? '');
  // «Mantener»: vale para el Incoterm y lugar en que se decidió; si se cambian, el aviso vuelve.
  const [mantener, setMantener] = useState<{ para: string; quien: string | null } | null>(mantenidoPara ? { para: mantenidoPara, quien: mantenidoPor } : null);
  // I4 · «Mantener» una regla marítima con carga en el interior: vale para la regla y el lugar de carga en que se decidió.
  const [reglaMantener, setReglaMantener] = useState<{ para: string; quien: string | null } | null>(reglaMantenidaPara ? { para: reglaMantenidaPara, quien: reglaMantenidaPor } : null);
  const cambiar = (k: Campos, v: string) => setD((x) => {
    const n = { ...x, [k]: v };
    // F4 · La carta de crédito es a la vez forma y medio de pago; al dejarla vuelve la transferencia.
    if (k === 'terminos_pago' && v === 'carta_credito') n.medio_pago = 'carta_credito';
    if (k === 'terminos_pago' && v !== 'carta_credito' && x.terminos_pago === 'carta_credito' && n.medio_pago === 'carta_credito') n.medio_pago = 'transferencia';
    // F1 · Con crédito solo valen «a días» y «fecha fija»: si la opción elegida ya no vale, se vacía.
    if (k === 'terminos_pago' && n.saldo_vence && !opcionesSaldoVence(v).some((o) => o.id === n.saldo_vence)) n.saldo_vence = '';
    return n;
  });
  const cambiarLinea = (i: number, cambio: Partial<LineaForm>) => setLineas((ls) => ls.map((l, j) => (j === i ? { ...l, ...cambio } : l)));
  // F8 · Al elegir el cliente se propone el contacto que puede aprobar (o el primero de su lista).
  const elegirCliente = (v: string) => {
    const lista = contactosDe(v);
    const k = lista.find((x) => x.puede_aprobar) ?? lista[0];
    setD((x) => ({ ...x, cliente_id: v, contacto_id: k?.id ?? '', contacto: k?.nombre ?? '' }));
  };
  const elegirContacto = (v: string) => setD((x) => ({
    ...x, contacto_id: v, contacto: v === ESCRITO ? x.contacto : contactos.find((k) => k.id === v)?.nombre ?? '',
  }));
  // F7 · Cambiar fecha, responsable o canal confirma el seguimiento.
  const cambiarSeguimiento = (k: Campos, v: string) => { setSugerido(false); cambiar(k, v); };
  const esPlanta = (id: string) => !!id && lugares.find((l) => l.id === id)?.tipo === 'fabrica';
  // EXW y FCA: el lugar de entrega es la planta de carga (si se carga en una planta); al dejar esas reglas, se vacía.
  const elegirIncoterm = (v: string) => setD((x) => {
    const planta = esPlanta(x.lugar_carga_id) ? x.lugar_carga_id : '';
    return {
      ...x, incoterm: v,
      // I3 · CIF y CIP: seguro del vendedor; al dejarlas se propone «por cuenta del comprador».
      seguro: seguroFijo(v) ?? (seguroFijo(x.incoterm) ? 'comprador' : x.seguro),
      lugar_id: EN_PLANTA.includes(v) && planta && !x.lugar_id ? planta : !EN_PLANTA.includes(v) && planta && x.lugar_id === planta ? '' : x.lugar_id,
    };
  });
  const elegirCarga = (v: string) => setD((x) => ({
    ...x, lugar_carga_id: v,
    lugar_id: EN_PLANTA.includes(x.incoterm) && esPlanta(v) && (!x.lugar_id || x.lugar_id === x.lugar_carga_id) ? v : x.lugar_id,
  }));
  const plantas = lugares.filter((l) => l.tipo === 'fabrica');
  const fronteras = lugares.filter((l) => l.tipo === 'frontera');
  const otrosOrigenes = lugares.filter((l) => l.tipo !== 'fabrica' && (l.pais ?? '').toUpperCase() === 'BO');
  const lugar = lugares.find((l) => l.id === d.lugar_id);
  const maritima = esReglaMaritima(d.incoterm);
  const paraRegla = `${d.incoterm}|${d.lugar_carga_id}`;
  // Todo lugar de carga está en Bolivia (sin puertos): con una regla marítima la carga se entrega antes del puerto.
  const avisoRegla = maritima && !!d.lugar_carga_id;
  const reglaMantenida = avisoRegla && reglaMantener?.para === paraRegla;
  const actualPara = `${d.incoterm}|${d.lugar_id}`;
  const lugarDistinto = !!lugar && !lugarCumple(lugarPedido, lugar.nombre);
  const mantenido = lugarDistinto && mantener?.para === actualPara;
  const opcionLugar = lugarDistinto ? opcionParaLugar(lugarPedido, lineas.find((l) => l.producto_id)?.producto_id, precios, lugares) : null;
  const cambiarA = (o: OpcionLugar) => {
    setD((x) => ({ ...x, incoterm: o.incoterm, lugar_id: o.lugar_id }));
    // Precio de lista del nuevo Incoterm y lugar en cada producto que lo tenga.
    setLineas((ls) => ls.map((l) => {
      const r = l.producto_id ? precios[`${l.producto_id}|${o.incoterm}|${o.lugar_id}`] : undefined;
      return r?.precio_lista != null ? { ...l, precio_base: aTexto(r.precio_lista) } : l;
    }));
    setMantener(null);
  };
  const moneda = d.moneda === 'BOB' ? 'BOB' : 'USD';

  // Cálculo por línea.
  const calc = lineas.map((l) => {
    const producto = productos.find((p) => p.id === l.producto_id);
    const ref = l.producto_id ? precios[`${l.producto_id}|${d.incoterm}|${d.lugar_id}`] : undefined;
    // Lugares donde este producto sí tiene lista en el Incoterm elegido (para avisar si se eligió otro).
    const otrosLugares = l.producto_id ? Object.entries(precios).filter(([k]) => k.startsWith(`${l.producto_id}|${d.incoterm}|`) && k !== `${l.producto_id}|${d.incoterm}|${d.lugar_id}`)
      .map(([, r]) => lugares.find((x) => x.id === r.lugar_id)?.nombre).filter(Boolean) as string[] : [];
    const ton = num(l.toneladas) ?? 0;
    const base = num(l.precio_base) ?? 0;
    const desc: Descuento[] = l.descuentos.map((x) => ({ concepto: x.concepto, tipo: x.tipo, valor: num(x.valor) ?? 0 })).filter((x) => x.valor > 0);
    const neto = precioNeto(base, desc);
    const piso = ref?.precio_piso != null ? Number(ref.precio_piso) : null;
    const envase = l.presentacion || producto?.presentacion || null;
    const kg = kgEnvase(envase);
    // C1 · El piso está en USD: en Bs se compara el neto pasado a USD con el tipo de cambio (el que se congela al emitir).
    const piso_ = base > 0 ? revisarPiso(neto, piso, moneda, tipoCambio) : null;
    return {
      producto, ref, otrosLugares, ton, base, desc, neto, piso, envase, revision: piso_,
      subtotal: Math.round(neto * ton * 100) / 100,
      bajoPiso: !!piso_?.bajo,
      camiones: ton > 0 ? Math.max(1, Math.ceil(ton / (TONELADAS_POR_CAMION * 1.05))) : 0,
      sacos: kg ? Math.round((ton * 1000) / kg) : null,
    };
  });
  const totalTon = calc.reduce((t, x) => t + x.ton, 0);
  const total = Math.round(calc.reduce((t, x) => t + x.subtotal, 0) * 100) / 100;
  const camionesTotal = calc.reduce((t, x) => t + x.camiones, 0);
  const bajoPiso = calc.some((x) => x.bajoPiso);
  // En Bs sin tipo de cambio no se puede comparar con el piso: no se emite (la base de datos lo exige igual).
  const faltaTc = moneda === 'BOB' && !(tipoCambio && tipoCambio > 0);
  const sinPrecio = calc.filter((x) => x.producto && x.piso == null).length;
  const conPrecio = calc.some((x) => x.producto && x.base > 0);
  const venceHabil = sumarDiasHabiles(hoyLaPaz(), Number(d.validez_dias) || validez, new Set(feriados));
  // La validez no pasa del último día de despacho (la base de datos la corta igual al emitir).
  const vence = d.despacho_hasta && d.despacho_hasta < venceHabil ? d.despacho_hasta : venceHabil;
  const venceCortada = vence !== venceHabil;
  const unidad = moneda === 'USD' ? 'USD' : 'Bs';

  function validar(): ErrorForm[] {
    const e: ErrorForm[] = [];
    if (!d.cliente_id) e.push({ campo: 'cliente_id', mensaje: 'Elija el cliente.' });
    lineas.forEach((l, i) => {
      const n = lineas.length > 1 ? `Producto ${i + 1}: ` : '';
      const c = calc[i]!;
      if (!l.producto_id) e.push({ campo: `producto-${i}`, mensaje: `${n}elija el producto.` });
      if (!(c.ton > 0)) e.push({ campo: `toneladas-${i}`, mensaje: `${n}anote las toneladas.` });
      if (!(c.base > 0)) e.push({ campo: `precio-${i}`, mensaje: `${n}anote el precio base por tonelada.` });
      if (c.base > 0 && c.neto <= 0) e.push({ campo: `precio-${i}`, mensaje: `${n}los descuentos dejan el precio en cero o menos.` });
      l.descuentos.forEach((x, k) => {
        if ((x.concepto.trim() || x.valor.trim()) && (x.concepto.trim().length < 2 || !((num(x.valor) ?? 0) > 0))) {
          e.push({ campo: `descuento-${i}-${k}`, mensaje: `${n}descuento ${k + 1}: complete el concepto y el valor.` });
        }
      });
    });
    if (!d.lugar_carga_id) e.push({ campo: 'lugar_carga_id', mensaje: 'Elija el lugar de carga (la planta o el lugar donde se carga).' });
    if (!d.lugar_id) e.push({ campo: 'lugar_id', mensaje: maritima ? 'Elija el puerto de destino.' : 'Elija el lugar de entrega.' });
    if (maritima && !d.puerto_embarque_id) e.push({ campo: 'puerto_embarque_id', mensaje: `En ${d.incoterm} elija el puerto de embarque (por ejemplo, Arica).` });
    if (!d.despacho_hasta) e.push({ campo: 'despacho_hasta', mensaje: 'Anote hasta qué fecha se despacha.' });
    if (d.despacho_desde && d.despacho_hasta && d.despacho_desde > d.despacho_hasta) e.push({ campo: 'despacho_desde', mensaje: '«Desde» no puede ser posterior a «Hasta».' });
    const hoy = hoyLaPaz();
    if (d.despacho_desde && d.despacho_desde < hoy) e.push({ campo: 'despacho_desde', mensaje: 'El despacho no puede empezar antes de hoy (la proforma se emite con fecha de hoy o posterior).' });
    if (d.despacho_hasta && d.despacho_hasta < hoy) e.push({ campo: 'despacho_hasta', mensaje: 'El despacho no puede terminar antes de hoy.' });
    if (d.terminos_pago === 'anticipo_y_saldo') {
      const a = num(d.anticipo_pct);
      if (a == null || a <= 0 || a >= 100) e.push({ campo: 'anticipo_pct', mensaje: 'El anticipo va entre 1 % y 99 %.' });
      // F3 · El anticipo dice hasta cuándo se paga.
      if (!d.anticipo_vence) e.push({ campo: 'anticipo_vence', mensaje: 'Elija cuándo se paga el anticipo.' });
      if (d.anticipo_vence === 'dias_desde') {
        const n = num(d.anticipo_plazo_dias);
        if (n == null || !Number.isInteger(n) || n < 1 || n > 90) e.push({ campo: 'anticipo_plazo_dias', mensaje: 'Anote en cuántos días hábiles se paga el anticipo (1 a 90).' });
        if (!d.anticipo_desde) e.push({ campo: 'anticipo_desde', mensaje: 'Elija desde cuándo corre el plazo del anticipo.' });
      }
      if (d.anticipo_vence === 'fecha') {
        if (!d.anticipo_fecha) e.push({ campo: 'anticipo_fecha', mensaje: 'Anote la fecha en que se paga el anticipo.' });
        else if (d.anticipo_fecha < hoy) e.push({ campo: 'anticipo_fecha', mensaje: 'La fecha del anticipo no puede ser anterior a hoy.' });
      }
    }
    // F1 · ¿Cuándo paga el saldo?
    if (d.terminos_pago === 'anticipo_y_saldo' || d.terminos_pago === 'credito') {
      if (!d.saldo_vence) e.push({ campo: 'saldo_vence', mensaje: 'Elija cuándo se paga el saldo.' });
      if (d.saldo_vence === 'dias_desde') {
        const dias = num(d.saldo_dias);
        if (dias == null || dias < 1 || dias > 365 || !Number.isInteger(dias)) e.push({ campo: 'saldo_dias', mensaje: 'Anote en cuántos días se paga el saldo (1 a 365).' });
        if (!d.saldo_desde) e.push({ campo: 'saldo_desde', mensaje: 'Elija desde cuándo corren los días del saldo.' });
      }
      if (d.saldo_vence === 'fecha') {
        if (!d.saldo_fecha) e.push({ campo: 'saldo_fecha', mensaje: 'Anote la fecha en que se paga el saldo.' });
        else if (d.saldo_fecha < hoy) e.push({ campo: 'saldo_fecha', mensaje: 'La fecha del saldo no puede ser anterior a hoy.' });
      }
    }
    // F4 · Carta de crédito: a la vista o a días, banco emisor y fecha límite para abrirla.
    if (d.terminos_pago === 'carta_credito') {
      if (!d.lc_plazo) e.push({ campo: 'lc_plazo', mensaje: 'Elija si la carta de crédito es a la vista o a días.' });
      if (d.lc_plazo === 'dias') {
        const n = num(d.lc_dias);
        if (n == null || !Number.isInteger(n) || n < 1 || n > 360) e.push({ campo: 'lc_dias', mensaje: 'Anote a cuántos días es la carta de crédito (1 a 360).' });
      }
      if (d.lc_banco_emisor.trim().length < 2) e.push({ campo: 'lc_banco_emisor', mensaje: 'Anote el banco emisor de la carta de crédito.' });
      if (d.lc_banco_confirmador.trim() && d.lc_banco_confirmador.trim().length < 2) e.push({ campo: 'lc_banco_confirmador', mensaje: 'Revise el banco confirmador o déjelo vacío.' });
      if (!d.lc_apertura_hasta) e.push({ campo: 'lc_apertura_hasta', mensaje: 'Anote hasta qué fecha el comprador abre la carta de crédito.' });
      else if (d.lc_apertura_hasta < hoy) e.push({ campo: 'lc_apertura_hasta', mensaje: 'La fecha para abrir la carta de crédito no puede ser anterior a hoy.' });
    }
    const vd = num(d.validez_dias);
    if (vd == null || !Number.isInteger(vd) || vd < 1 || vd > 30) e.push({ campo: 'validez_dias', mensaje: 'Anote la validez en días hábiles (1 a 30).' });
    // F7 · Con fecha de seguimiento, quién lo hace y por dónde.
    if (d.proximo_seguimiento && !sugerido) {
      if (!d.seguimiento_responsable) e.push({ campo: 'seguimiento_responsable', mensaje: 'Elija quién hace el seguimiento.' });
      if (!d.seguimiento_canal) e.push({ campo: 'seguimiento_canal', mensaje: 'Elija el canal del seguimiento.' });
    }
    // F2 · Contra documentos: hay que decir cómo llegan los documentos.
    if ((d.terminos_pago === 'contra_documentos' || (d.terminos_pago === 'anticipo_y_saldo' && d.saldo_vence === 'contra_documentos')) && !d.documentos_modo) e.push({ campo: 'documentos_modo', mensaje: 'Elija cómo recibe el cliente los documentos.' });
    return e;
  }

  // F8 · «Antes de emitir»: la lista se calcula en vivo; los errores junto a cada campo aparecen al intentar guardar o emitir.
  const erroresVivos = validar();
  const contactoElegido = contactos.find((k) => k.id === d.contacto_id && k.cliente_id === d.cliente_id);
  // Nacida de un chat: quien escribió pasa a la lista del cliente al guardar.
  const contactoListo = !!contactoElegido || (!!conversacion && d.contacto_id === ESCRITO && !!d.contacto.trim());
  const pagoErr = erroresVivos.find((x) => CAMPOS_PAGO.includes(x.campo));
  const validezErr = erroresVivos.find((x) => x.campo === 'validez_dias');
  const seguimientoErr = erroresVivos.find((x) => x.campo.startsWith('seguimiento'));
  const listaEmitir = [
    { clave: 'pago', titulo: 'Datos de pago para la proforma y el contrato', ok: !pagoErr, falta: pagoErr?.mensaje, ir: pagoErr?.campo ?? 'terminos_pago', donde: 'Ir a Pago' },
    { clave: 'contacto', titulo: 'Contacto del cliente', ok: contactoListo, falta: 'Elija el contacto de la lista del cliente.', ir: 'contacto_id', donde: 'Ir a Cliente' },
    { clave: 'validez', titulo: 'Fecha de validez', ok: !validezErr, falta: validezErr?.mensaje, ir: 'validez_dias', donde: 'Ir a Validez' },
    { clave: 'seguimiento', titulo: 'Próximo seguimiento', ok: !sugerido && !seguimientoErr, falta: sugerido ? 'Confirme el seguimiento sugerido o cámbielo.' : seguimientoErr?.mensaje,
      ir: seguimientoErr?.campo ?? 'proximo_seguimiento', donde: 'Ir a Seguimiento' },
  ];
  const otrosErrores = erroresVivos.filter((x) => !CAMPOS_PAGO.includes(x.campo) && x.campo !== 'validez_dias' && !x.campo.startsWith('seguimiento'));
  const listos = listaEmitir.filter((x) => x.ok).length;
  const faltanEmitir = listaEmitir.length - listos + otrosErrores.length + (faltaTc ? 1 : 0);
  const irA = (campo: string) => { const el = document.getElementById(campo); el?.scrollIntoView({ block: 'center' }); el?.focus(); };

  const { pedir, dialogo } = useConfirmar();
  async function enviar(emitir: boolean) {
    setMensaje(null);
    const e = validar();
    if (emitir && faltaTc) e.push({ campo: 'moneda', mensaje: MENSAJE_SIN_TC });
    if (emitir && !contactoListo) e.push({ campo: 'contacto_id', mensaje: 'Elija el contacto de la lista del cliente.' });
    if (emitir && sugerido) e.push({ campo: 'proximo_seguimiento', mensaje: 'Confirme el seguimiento sugerido o cámbielo.' });
    setErrores(e);
    if (e.length) { setTimeout(() => irA(e[0]!.campo), 0); return; }
    // F1 · «Desde cuándo» ya es obligatorio con «a días» (antes era un aviso al emitir).
    const conSaldo = d.terminos_pago === 'anticipo_y_saldo' || d.terminos_pago === 'credito';
    const vence = conSaldo ? d.saldo_vence : '';
    // D1 · Avisos antes de emitir (no bloquean): la dirección del cliente sin ciudad deja incompleta la proforma.
    const clienteElegido = clientes.find((x) => x.id === d.cliente_id);
    if (emitir && clienteElegido && clienteElegido.direccion !== undefined && direccionSinCiudad(clienteElegido.direccion) && !(await pedir({
      titulo: '¿Emitir con la dirección del cliente incompleta?',
      texto: `La proforma muestra la dirección del importador${clienteElegido.direccion ? ` («${clienteElegido.direccion}»)` : ''} y no trae la ciudad. Puede completarla en Catálogos → Clientes y volver a emitir.`,
      accion: 'Emitir igual',
    })).ok) return;
    if (emitir && !(await pedir(bajoPiso
      ? { titulo: '¿Enviar la cotización a gerencia?', texto: 'Hay un producto con precio neto bajo el piso: la cotización pasa a gerencia para su autorización (si usted es administrador o gerencia, se guarda y la emite desde la ficha anotando el motivo).', accion: 'Sí, enviar a gerencia' }
      : { titulo: '¿Emitir la cotización?', texto: 'Recibe su número y los datos quedan fijos (para cambiarlos se crea otra versión).', accion: 'Sí, emitir' })).ok) return;
    const datos: DatosCotizacion = {
      cliente_id: d.cliente_id, contacto: d.contacto.trim() || null, incoterm: d.incoterm, lugar_id: d.lugar_id,
      despacho_desde: d.despacho_desde || null, despacho_hasta: d.despacho_hasta, moneda, terminos_pago: d.terminos_pago,
      ...(d.terminos_pago === 'anticipo_y_saldo'
        ? {
          anticipo_vence: d.anticipo_vence || null,
          anticipo_plazo_dias: d.anticipo_vence === 'dias_desde' ? num(d.anticipo_plazo_dias) : null,
          anticipo_desde: d.anticipo_vence === 'dias_desde' ? d.anticipo_desde || null : null,
          anticipo_fecha: d.anticipo_vence === 'fecha' ? d.anticipo_fecha || null : null,
          anticipo_medio: d.anticipo_medio || null, saldo_medio: d.saldo_medio || null,
        }
        : { anticipo_vence: null }),
      anticipo_pct: num(d.anticipo_pct),
      saldo_dias: vence === 'antes_embarque' ? 0 : vence === 'dias_desde' ? num(d.saldo_dias) : null,
      saldo_vence: vence || null, saldo_desde: vence === 'dias_desde' ? d.saldo_desde || null : null, saldo_fecha: vence === 'fecha' ? d.saldo_fecha || null : null,
      documentos_modo: pideDocumentosModo(d.terminos_pago) ? d.documentos_modo || null : null, medio_pago: d.terminos_pago === 'carta_credito' ? 'carta_credito' : d.medio_pago, seguro: seguroFijo(d.incoterm) ?? d.seguro,
      recargo_pct_semana: num(d.recargo_pct_semana), recargo_tope_pct: num(d.recargo_tope_pct), validez_dias: num(d.validez_dias),
      // F7 · Un seguimiento sugerido que no se confirmó no se guarda (queda como hoy: sin fecha).
      proximo_seguimiento: d.proximo_seguimiento && !sugerido ? deLocal(d.proximo_seguimiento) : null, nota_interna: d.nota_interna.trim() || null,
      seguimiento_canal: d.proximo_seguimiento && !sugerido ? d.seguimiento_canal || null : null,
      seguimiento_responsable: d.proximo_seguimiento && !sugerido ? d.seguimiento_responsable || null : null,
      // F8 · Contacto elegido de la lista (el escrito antes se conserva por su nombre).
      contacto_id: d.contacto_id && d.contacto_id !== ESCRITO ? d.contacto_id : null,
      // F4 · Datos de la carta de crédito (con otros términos se vacían).
      ...(d.terminos_pago === 'carta_credito'
        ? { lc_plazo: d.lc_plazo || null, lc_dias: d.lc_plazo === 'dias' ? num(d.lc_dias) : null, lc_banco_emisor: d.lc_banco_emisor.trim() || null,
          lc_banco_confirmador: d.lc_banco_confirmador.trim() || null, lc_apertura_hasta: d.lc_apertura_hasta || null }
        : { lc_plazo: null }),
    };
    const filas: LineaGuardar[] = lineas.map((l, i) => ({
      producto_id: l.producto_id, presentacion: l.presentacion.trim() || null, toneladas: calc[i]!.ton,
      tolerancia_pct: num(l.tolerancia_pct), precio_base: calc[i]!.base, descuentos: calc[i]!.desc,
    }));
    iniciar(async () => {
      const r = await guardarCotizacion(id, datos, filas, emitir, conversacion,
        { pedido: lugarPedido.trim() || null, mantener: mantenido },
        { mantener: reglaMantenida },
        { puerto_embarque_id: maritima ? d.puerto_embarque_id || null : null, lugar_carga_id: d.lugar_carga_id,
          embarques_parciales: d.embarques_parciales === 'si', embarques_parciales_detalle: d.embarques_parciales_detalle.trim() || null },
        { saldo_desde: vence === 'dias_desde' ? d.saldo_desde || null : null },
        { frontera_salida_id: d.frontera_salida_id || null });
      if (r.ok) router.push(`/pedidos/cotizaciones/${r.id}`);
      else {
        setMensaje(r.mensaje);
        if (r.id && !id) router.replace(`/pedidos/cotizaciones/${r.id}/editar`);
      }
    });
  }
  const alEnviar = (ev: FormEvent<HTMLFormElement>) => { ev.preventDefault(); void enviar(false); };
  const err = (campo: string) => errores.find((x) => x.campo === campo)?.mensaje;
  const aviso = (campo: string) => (err(campo) ? <span className="error-campo" id={`error-${campo}`}>{err(campo)}</span> : null);
  const inv = (campo: string) => ({ 'aria-invalid': err(campo) ? true : undefined, 'aria-describedby': err(campo) ? `error-${campo}` : undefined });
  const p = (campo: Campos) => ({ id: campo, name: campo, value: d[campo], ...inv(campo) });
  const carga = lugares.find((l) => l.id === d.lugar_carga_id);
  const puerto = maritima ? lugares.find((l) => l.id === d.puerto_embarque_id) : undefined;
  const ayuda = ayudaIncoterm(d.incoterm, {
    lugar: lugar?.nombre ?? '', puertoEmbarque: puerto ? lugarCorto(puerto.nombre) : null, carga: carga ? (carga.tipo === 'fabrica' ? `la planta ${lugarCorto(carga.nombre)}` : lugarCorto(carga.nombre)) : 'el lugar de carga', lugarEsPlanta: lugar?.tipo === 'fabrica',
  }, empresa.nombre_corto);
  const cifra = (n: number) => n.toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
  // F5 · Datos del texto de pago y del calendario de cobro, tal como se guardarían.
  const venceSaldo = d.saldo_vence;
  const datosPago = {
    terminos_pago: d.terminos_pago as TerminosPagoId, anticipo_pct: num(d.anticipo_pct), medio_pago: d.terminos_pago === 'carta_credito' ? 'carta_credito' : d.medio_pago,
    saldo_dias: venceSaldo === 'antes_embarque' ? 0 : venceSaldo === 'dias_desde' ? num(d.saldo_dias) : null,
    saldo_vence: (venceSaldo || null) as never, saldo_desde: (d.saldo_desde || null) as never, saldo_fecha: d.saldo_fecha || null,
    documentos_modo: (d.documentos_modo || null) as never,
    anticipo_vence: (d.anticipo_vence || null) as never, anticipo_plazo_dias: num(d.anticipo_plazo_dias),
    anticipo_desde: (d.anticipo_desde || null) as never, anticipo_fecha: d.anticipo_fecha || null,
    anticipo_medio: d.anticipo_medio || null, saldo_medio: d.saldo_medio || null,
    lc_plazo: (d.lc_plazo || null) as never, lc_dias: num(d.lc_dias), lc_banco_emisor: d.lc_banco_emisor || null,
    lc_banco_confirmador: d.lc_banco_confirmador || null, lc_apertura_hasta: d.lc_apertura_hasta || null,
  };
  const calendario = calendarioCobro(datosPago, { total, maritima });

  return (
    <form onSubmit={alEnviar} noValidate className="formulario-pedido formulario-cotizacion">
      {dialogo}
      <div className="campos-pedido">
        {mensaje && <div role="alert" className="mensaje-error">{mensaje}</div>}

        <fieldset className="seccion-pedido">
          <legend><span className="paso-cotizacion" aria-hidden="true">1</span><span><strong>Cliente</strong></span></legend>
          <div className="rejilla rejilla-cot-1">
            <label>Cliente <Req />
              <select aria-required="true" {...p('cliente_id')} onChange={(e) => elegirCliente(e.target.value)} disabled={!!numeroAnterior}>
                <option value="">Seleccione el cliente…</option>
                {clientes.map((c) => <option key={c.id} value={c.id}>{c.nombre}</option>)}
              </select>
              {aviso('cliente_id') ?? (numeroAnterior && <span className="ayuda-campo">Una nueva versión mantiene el cliente.</span>)}
            </label>
            <label>Contacto <Req />
              <select aria-required="true" {...p('contacto_id')} disabled={!d.cliente_id} onChange={(e) => elegirContacto(e.target.value)}>
                <option value="">{!d.cliente_id ? 'Elija primero el cliente' : contactosDe(d.cliente_id).length ? 'Elija el contacto…' : 'El cliente no tiene contactos'}</option>
                {contactosDe(d.cliente_id).map((k) => (
                  <option key={k.id} value={k.id}>{k.nombre}{k.cargo ? ` · ${k.cargo}` : ''}{k.puede_aprobar ? ' · puede aprobar' : ''}</option>
                ))}
                {d.contacto_id === ESCRITO && <option value={ESCRITO}>{d.contacto.trim()} (escrito antes, no está en la lista)</option>}
              </select>
              {aviso('contacto_id') ?? (
                !d.cliente_id ? <span className="ayuda-campo">Se elige de los contactos del cliente</span>
                : contactoElegido && !contactoElegido.puede_aprobar ? <span className="ayuda-campo texto-alerta">{contactoElegido.nombre} no puede aprobar: no recibe el botón «Acepto». Márquelo en Catálogos → Clientes si corresponde.</span>
                : contactoElegido ? <span className="ayuda-campo ayuda-verde">Recibe la proforma con el botón «Acepto»</span>
                : d.contacto_id === ESCRITO && conversacion ? <span className="ayuda-campo">Quien escribió por WhatsApp: pasa a la lista del cliente al guardar</span>
                : <span className="ayuda-campo">¿No está? Agréguelo en Catálogos → Clientes</span>)}
            </label>
          </div>
        </fieldset>

        <fieldset className="seccion-pedido">
          <legend><span className="paso-cotizacion" aria-hidden="true">2</span><span><strong>Entrega</strong></span></legend>
          <div className="rejilla rejilla-cot-entrega">
            <div className="campo-incoterm">
              <span className="etiqueta-campo">Incoterm 2020</span>
              <div className="segmento-incoterm" role="radiogroup" aria-label="Incoterm">
                {FRECUENTES.map((i) => (
                  <button key={i} type="button" role="radio" aria-checked={d.incoterm === i} className={d.incoterm === i ? 'activo' : undefined} onClick={() => elegirIncoterm(i)}>{i}</button>
                ))}
                <select aria-label="Otro Incoterm" value={FRECUENTES.includes(d.incoterm) ? '' : d.incoterm} onChange={(e) => e.target.value && elegirIncoterm(e.target.value)}>
                  <option value="">Otro…</option>
                  {INCOTERMS.filter((i) => !FRECUENTES.includes(i)).map((i) => <option key={i} value={i}>{i}</option>)}
                </select>
              </div>
            </div>
            <label>Lugar de carga <Req />
              <select aria-required="true" {...p('lugar_carga_id')} onChange={(e) => elegirCarga(e.target.value)}>
                <option value="">Seleccione…</option>
                {plantas.length > 0 && <optgroup label="Plantas">{plantas.map((l) => <option key={l.id} value={l.id}>{l.nombre}</option>)}</optgroup>}
                {otrosOrigenes.length > 0 && <optgroup label="Otros lugares en Bolivia">{otrosOrigenes.map((l) => <option key={l.id} value={l.id}>{l.nombre}</option>)}</optgroup>}
              </select>
              {aviso('lugar_carga_id') ?? <span className="ayuda-campo">Va a la proforma y al contrato. Si no está, créelo en Catálogos → Ubicaciones.</span>}
            </label>
            <label>{maritima ? 'Puerto de destino' : 'Lugar de entrega'} <Req />
              <select aria-required="true" {...p('lugar_id')} onChange={(e) => cambiar('lugar_id', e.target.value)}>
                <option value="">Seleccione…</option>
                {lugares.map((l) => <option key={l.id} value={l.id}>{l.nombre}</option>)}
              </select>
              {aviso('lugar_id') ?? (EN_PLANTA.includes(d.incoterm) && esPlanta(d.lugar_id) && d.lugar_id === d.lugar_carga_id && <span className="ayuda-campo ayuda-verde">En {d.incoterm} se toma la planta de carga · puede cambiarlo</span>)}
            </label>
            {maritima && (
              <label>Puerto de embarque <Req />
                <select aria-required="true" {...p('puerto_embarque_id')} onChange={(e) => cambiar('puerto_embarque_id', e.target.value)}>
                  <option value="">Seleccione…</option>
                  {lugares.map((l) => <option key={l.id} value={l.id}>{l.nombre}</option>)}
                </select>
                {aviso('puerto_embarque_id') ?? <span className="ayuda-campo">Donde la mercadería sube al buque. Si no está, créelo en Catálogos → Ubicaciones.</span>}
              </label>
            )}
            {fronteras.length > 0 && (
              <label>Frontera de salida
                <select {...p('frontera_salida_id')} onChange={(e) => cambiar('frontera_salida_id', e.target.value)}>
                  <option value="">Sin indicar</option>
                  {fronteras.map((l) => <option key={l.id} value={l.id}>{l.nombre}</option>)}
                </select>
                <span className="ayuda-campo">Opcional · por dónde sale de Bolivia; pasa al pedido</span>
              </label>
            )}
            <label>Despacho desde
              <input {...p('despacho_desde')} type="date" onChange={(e) => cambiar('despacho_desde', e.target.value)} />
              {aviso('despacho_desde')}
            </label>
            <label>Hasta <Req />
              <input aria-required="true" {...p('despacho_hasta')} type="date" onChange={(e) => cambiar('despacho_hasta', e.target.value)} />
              {aviso('despacho_hasta')}
            </label>
            <label>Embarques parciales
              <select {...p('embarques_parciales')} onChange={(e) => cambiar('embarques_parciales', e.target.value)}>
                <option value="no">No permitidos</option>
                <option value="si">Permitidos</option>
              </select>
            </label>
            <label>Detalle de los embarques
              <input {...p('embarques_parciales_detalle')} maxLength={80} placeholder="Ej. un solo contenedor" onChange={(e) => cambiar('embarques_parciales_detalle', e.target.value)} />
              <span className="ayuda-campo">Opcional · sale en la proforma</span>
            </label>
          </div>
          <label className="campo-lugar-pedido">Lugar que pidió el cliente
            <input value={lugarPedido} maxLength={120} placeholder="Ej. Perú, Puno, El Alto" onChange={(e) => setLugarPedido(e.target.value)} />
            <span className="ayuda-campo">{lugarPedidoInicial ? 'Tomado del chat de WhatsApp · puede corregirlo' : 'Opcional: si lo anota, se avisa cuando el lugar cotizado sea otro'}</span>
          </label>
          {lugarDistinto && !mantenido && (
            <div className="aviso-lugar" role="status">
              <strong>El cliente pidió entrega en {lugarPedido.trim()}</strong>
              <span>
                Se cotiza {d.incoterm} {lugarCorto(lugar!.nombre)}.{' '}
                {EN_PLANTA.includes(d.incoterm) ? `Con ${d.incoterm} el cliente recoge ahí y paga el flete hasta ${lugarPedido.trim()}.` : `El tramo hasta ${lugarPedido.trim()} queda a cargo del cliente.`}
                {opcionLugar && ` El precio de lista ${opcionLugar.incoterm} ${lugarCorto(opcionLugar.nombre)} es ${opcionLugar.precio != null ? `USD ${cifra(opcionLugar.precio)}/t` : 'sin precio cargado'}.`}
              </span>
              <span className="ayuda-campo">No bloquea, pero queda «por revisar» hasta que elija una opción.</span>
              <div className="aviso-lugar-botones">
                {opcionLugar
                  ? <button type="button" className="boton boton-chico" onClick={() => cambiarA(opcionLugar)}>Cambiar a {opcionLugar.incoterm} {lugarCorto(opcionLugar.nombre)}</button>
                  : <button type="button" className="boton boton-chico" onClick={() => document.getElementById('lugar_id')?.focus()}>Cambiar el lugar</button>}
                <button type="button" className="boton secundario boton-chico" onClick={() => setMantener({ para: actualPara, quien: null })}>Mantener {d.incoterm}</button>
              </div>
            </div>
          )}
          {mantenido && (
            <div className="aviso-lugar decidido">
              <span>Decidido: {d.incoterm} {lugarCorto(lugar!.nombre)} aunque pidió {lugarPedido.trim()}{mantener?.quien ? ` · ${mantener.quien}` : ' · se guarda al guardar la cotización'}</span>
              <button type="button" className="enlace-boton" onClick={() => setMantener(null)}>Cambiar</button>
            </div>
          )}
          {avisoRegla && !reglaMantenida && (
            <div className="aviso-lugar" role="status">
              <strong>{d.incoterm} es una regla para carga que se entrega en el puerto</strong>
              <span>La ICC recomienda CPT o CIP cuando la carga se entrega antes del puerto, por ejemplo en camión o contenedor.</span>
              <span className="ayuda-campo">No bloquea: elija una opción.</span>
              <div className="aviso-lugar-botones">
                <button type="button" className="boton boton-chico" onClick={() => elegirIncoterm('CPT')}>Cambiar a CPT</button>
                <button type="button" className="boton secundario boton-chico" onClick={() => setReglaMantener({ para: paraRegla, quien: null })}>Mantener</button>
              </div>
            </div>
          )}
          {reglaMantenida && (
            <div className="aviso-lugar decidido">
              <span>Decidido: mantener {d.incoterm} con carga en {carga ? lugarCorto(carga.nombre) : 'el interior'}{reglaMantener?.quien ? ` · ${reglaMantener.quien}` : ' · se guarda al guardar la cotización'}</span>
              <button type="button" className="enlace-boton" onClick={() => setReglaMantener(null)}>Cambiar</button>
            </div>
          )}
          {ayuda && <p className="aviso-incoterm">{ayuda}</p>}
        </fieldset>

        <fieldset className="seccion-pedido">
          <legend className="leyenda-con-nota">
            <span className="paso-cotizacion" aria-hidden="true">3</span><span><strong>Productos y precios</strong></span>
            <span className="moneda-cot">
              <span className="rotulo-moneda-cot">Moneda</span>
              <select aria-label="Moneda" {...p('moneda')} onChange={(e) => cambiar('moneda', e.target.value)}><option value="USD">USD</option><option value="BOB">Bs</option></select>
              <small className="referencia-precio">{tipoCambio ? `T/C ${tipoCambio.toLocaleString('es-BO', { minimumFractionDigits: 2 })} Bs (se congela al emitir)` : 'Sin tipo de cambio cargado'}</small>
            </span>
          </legend>
          <div className="tabla-lineas-cot">
            <div className="cabeza-lineas-cot" aria-hidden="true">
              <span>N.º</span><span>Producto</span><span>Cantidad<small>t</small></span><span>Tolerancia<small>± %</small></span>
              <span>Precio base<small>{unidad}/t</small></span><span>Neto<small>{unidad}/t</small></span><span>Subtotal<small>{unidad}</small></span>
            </div>
            {lineas.map((l, i) => {
              const c = calc[i]!;
              const n = lineas.length > 1 ? ` del producto ${i + 1}` : '';
              return (
                <div className="linea-cot" key={l.clave}>
                  <div className="fila-linea-cot">
                  <span className="numero-linea-cot" aria-hidden="true">{i + 1}</span>
                  <select id={`producto-${i}`} aria-label={`Producto${n}`} value={l.producto_id} {...inv(`producto-${i}`)}
                    onChange={(e) => {
                      const r = precios[`${e.target.value}|${d.incoterm}|${d.lugar_id}`];
                      cambiarLinea(i, { producto_id: e.target.value, presentacion: '', ...(r?.precio_lista && !l.precio_base ? { precio_base: aTexto(r.precio_lista) } : {}) });
                    }}>
                    <option value="">Elija el producto…</option>
                    {productos.map((x) => <option key={x.id} value={x.id}>{etiquetaProducto(x)}</option>)}
                  </select>
                    <input id={`toneladas-${i}`} aria-label={`Toneladas${n}`} inputMode="decimal" placeholder="t" value={l.toneladas} {...inv(`toneladas-${i}`)}
                      onChange={(e) => cambiarLinea(i, { toneladas: e.target.value })} />
                    <input aria-label={`Tolerancia${n} (± %)`} inputMode="decimal" placeholder="± %" value={l.tolerancia_pct}
                      onChange={(e) => cambiarLinea(i, { tolerancia_pct: e.target.value })} />
                    <input id={`precio-${i}`} aria-label={`Precio base por tonelada${n}`} inputMode="decimal" placeholder={`${unidad} /t`} value={l.precio_base} {...inv(`precio-${i}`)}
                      onChange={(e) => cambiarLinea(i, { precio_base: e.target.value })} />
                    <strong className="cifra-linea-cot">{c.neto > 0 ? cifra(c.neto) : '—'}</strong>
                    <strong className="cifra-linea-cot">{c.subtotal > 0 ? cifra(c.subtotal) : '—'}</strong>
                  </div>
                  {aviso(`producto-${i}`)}
                    <span className="dato-linea-cot">
                      {c.producto ? (
                        <>
                          {c.producto.partida_arancelaria ? `NANDINA ${c.producto.partida_arancelaria}` : 'Sin NANDINA'}
                          {' · '}{c.producto.ficha ? `ficha v${c.producto.ficha}` : <span className="texto-alerta">sin ficha técnica</span>}
                          {c.camiones > 0 && ` · ${plural(c.camiones, 'camión', 'camiones')}`}{c.sacos ? ` · ${c.sacos.toLocaleString('es-BO')} sacos` : ''}
                        </>
                      ) : 'Al elegirlo se ven NANDINA, ficha técnica y el precio de lista'}
                    </span>
                  {(() => {
                    // Etapa 3: lo libre del producto (las presentaciones suman a su base) frente a lo que pide la cotización.
                    const lib = libres[l.producto_id];
                    if (!lib) return null;
                    const pideKg = calc.reduce((t, x, j) => t + (libres[lineas[j]!.producto_id]?.producto_id === lib.producto_id ? x.ton * 1000 : 0), 0);
                    return (
                      <>
                        <span className="libres-cot">{textoLibres(lib, pideKg, d.despacho_hasta || null)}{lib.sinMedir && <span className="etiqueta-sin-medir">capacidad sin medir</span>}</span>
                        {pideMasDeLoLibre(lib, pideKg, d.despacho_hasta || null) && <p className="aviso-libres" role="status">Pide más de lo libre a 30 días o no llega para la fecha de despacho; la gerencia decide.</p>}
                      </>
                    );
                  })()}
                  {aviso(`toneladas-${i}`)}{aviso(`precio-${i}`)}
                  {l.descuentos.map((x, k) => (
                    <div className="fila-descuento" key={k} id={`descuento-${i}-${k}`}>
                      <input aria-label={`Concepto del descuento ${k + 1}${n}`} value={x.concepto} maxLength={120} placeholder="Ej. Humedad sobre 12 % (pactado con el cliente)"
                        onChange={(e) => cambiarLinea(i, { descuentos: l.descuentos.map((y, j) => (j === k ? { ...y, concepto: e.target.value } : y)) })} />
                      <input aria-label={`Valor del descuento ${k + 1}${n}`} value={x.valor} inputMode="decimal" placeholder="5"
                        onChange={(e) => cambiarLinea(i, { descuentos: l.descuentos.map((y, j) => (j === k ? { ...y, valor: e.target.value } : y)) })} />
                      <select aria-label={`Tipo del descuento ${k + 1}${n}`} value={x.tipo}
                        onChange={(e) => cambiarLinea(i, { descuentos: l.descuentos.map((y, j) => (j === k ? { ...y, tipo: e.target.value as 'monto_t' | 'pct' } : y)) })}>
                        <option value="monto_t">{unidad} /t</option><option value="pct">%</option>
                      </select>
                      <span className="efecto-descuento">
                        {(num(x.valor) ?? 0) > 0 && c.ton > 0 ? `− ${dinero((x.tipo === 'pct' ? (c.base * (num(x.valor) ?? 0)) / 100 : num(x.valor) ?? 0) * c.ton, moneda)}` : ''}
                      </span>
                      <button type="button" className="boton-quitar" aria-label={`Quitar descuento ${k + 1}${n}`}
                        onClick={() => cambiarLinea(i, { descuentos: l.descuentos.filter((_, j) => j !== k) })}>×</button>
                    </div>
                  ))}
                  <div className="pie-linea-cot">
                    {l.descuentos.length < 6 && (
                      <button type="button" className="boton-enlace" onClick={() => cambiarLinea(i, { descuentos: [...l.descuentos, { concepto: '', tipo: 'monto_t', valor: '' }] })}>
                        + Descuento de esta línea
                      </button>
                    )}
                    {!c.producto && <span className="ayuda-linea-cot">Precio de lista y piso: al elegir el producto</span>}
                    {c.producto && (c.piso == null
                      ? <span className="texto-alerta">
                        Sin precio de lista para {d.incoterm}{lugar ? ` en ${lugar.nombre}` : ''}
                        {c.otrosLugares.length > 0 && ` (hay en ${c.otrosLugares.join(', ')})`} · <Link href="/precios">Ver Precios</Link>
                      </span>
                      : moneda === 'USD' || !c.revision
                        ? <span className={c.bajoPiso ? 'texto-error' : 'texto-ok'}>
                          Lista USD {c.ref?.precio_lista != null ? Number(c.ref.precio_lista).toLocaleString('es-BO') : '—'} · piso USD {c.piso.toLocaleString('es-BO')}{c.revision ? ` · ${c.bajoPiso ? 'bajo el piso' : 'sobre el piso'}` : ''}
                        </span>
                        : c.revision.faltaTc
                          ? <span className="texto-alerta">Piso USD {c.piso.toLocaleString('es-BO')}: falta el tipo de cambio para comparar el precio en Bs</span>
                          : <span className={c.bajoPiso ? 'texto-error' : 'texto-ok'}>
                            Neto {c.revision.texto} · {c.bajoPiso ? 'bajo el piso' : 'sobre el piso'}
                          </span>)}
                    {lineas.length > 1 && <button type="button" className="boton-enlace texto-error" onClick={() => setLineas((ls) => ls.filter((_, j) => j !== i))}>Quitar</button>}
                  </div>
                </div>
              );
            })}
            <div className="pie-tabla-lineas-cot">
              {lineas.length < 20 && <button type="button" className="boton-agregar-linea" onClick={() => setLineas((ls) => [...ls, lineaVacia()])}>+ Agregar producto</button>}
              <span>{plural(lineas.length, 'producto', 'productos')} · {totalTon.toLocaleString('es-BO')} t{camionesTotal ? ` · ${plural(camionesTotal, 'camión', 'camiones')}` : ''}</span>
              <strong className={total > 0 ? undefined : 'vacio'}>Total {total > 0 ? dinero(total, moneda, 2) : '—'}</strong>
            </div>
          </div>
        </fieldset>

        <fieldset className="seccion-pedido">
          <legend><span className="paso-cotizacion" aria-hidden="true">4</span><span><strong>Pago, validez y seguimiento</strong></span></legend>
          {/* F4 · Forma de pago en tarjetas (diseño v6). */}
          <div className="grupo-tarjetas-pago">
            <span className="etiqueta-campo" id="et-terminos">¿Cómo paga el cliente? <Req /></span>
            <div className="tarjetas-pago" role="radiogroup" aria-labelledby="et-terminos" id="terminos_pago" tabIndex={-1}>
              {TERMINOS_PAGO.map((t) => (
                <label key={t.id} className={d.terminos_pago === t.id ? 'tarjeta-pago activa' : 'tarjeta-pago'}>
                  <input type="radio" name="terminos_pago" value={t.id} checked={d.terminos_pago === t.id} onChange={() => cambiar('terminos_pago', t.id)} />
                  <strong>{t.tarjeta}</strong>
                  <small>{t.ayuda}</small>
                </label>
              ))}
            </div>
          </div>
          <div className="rejilla rejilla-cot-pago">
            {d.terminos_pago !== 'carta_credito' && (
              <label>Medio de pago <Req />
                <select aria-required="true" {...p('medio_pago')} onChange={(e) => cambiar('medio_pago', e.target.value)}>
                  {MEDIOS_PAGO_COMERCIAL.filter((m) => m.id !== 'carta_credito' || d.medio_pago === 'carta_credito').map((m) => <option key={m.id} value={m.id}>{m.nombre}</option>)}
                </select>
                {d.medio_pago === 'carta_credito' && <span className="ayuda-campo texto-alerta">La carta de crédito ahora es una forma de pago: elija la tarjeta «Carta de crédito» para anotar sus datos.</span>}
              </label>
            )}
          </div>
          {d.terminos_pago === 'carta_credito' && (
            <div className="rejilla rejilla-cot-pago">
              <div className="campo-ancho grupo-segmento">
                <span className="etiqueta-campo" id="et-lc-plazo">¿A la vista o a días? <Req /></span>
                <div className="segmento-opciones" role="radiogroup" aria-labelledby="et-lc-plazo" aria-required="true" id="lc_plazo" tabIndex={-1}>
                  {LC_PLAZO.map((o) => (
                    <label key={o.id}>
                      <input type="radio" name="lc_plazo" value={o.id} checked={d.lc_plazo === o.id} onChange={() => cambiar('lc_plazo', o.id)} />
                      <span>{o.nombre}</span>
                    </label>
                  ))}
                </div>
                {aviso('lc_plazo')}
              </div>
              {d.lc_plazo === 'dias' && (
                <label>Días desde la presentación de documentos <Req />
                  <input aria-required="true" {...p('lc_dias')} inputMode="numeric" placeholder="Ej. 60" onChange={(e) => cambiar('lc_dias', e.target.value)} />
                  {aviso('lc_dias')}
                </label>
              )}
              <label>Banco emisor <Req />
                <input aria-required="true" {...p('lc_banco_emisor')} maxLength={120} placeholder="Banco del comprador" onChange={(e) => cambiar('lc_banco_emisor', e.target.value)} />
                {aviso('lc_banco_emisor')}
              </label>
              <label>Banco confirmador
                <input {...p('lc_banco_confirmador')} maxLength={120} placeholder="Opcional" onChange={(e) => cambiar('lc_banco_confirmador', e.target.value)} />
                {aviso('lc_banco_confirmador') ?? <span className="ayuda-campo">Opcional · el banco que garantiza el pago en Bolivia</span>}
              </label>
              <label>Abrir la carta hasta el <Req />
                <input aria-required="true" type="date" min={hoyLaPaz()} {...p('lc_apertura_hasta')} onChange={(e) => cambiar('lc_apertura_hasta', e.target.value)} />
                {aviso('lc_apertura_hasta') ?? <span className="ayuda-campo">Fecha límite para que el comprador abra la carta</span>}
              </label>
            </div>
          )}
          {(d.terminos_pago === 'anticipo_y_saldo' || d.terminos_pago === 'credito') && (
            <div className="rejilla rejilla-cot-pago">
              {d.terminos_pago === 'anticipo_y_saldo' && (
                <label>Anticipo (%) <Req />
                  <input aria-required="true" {...p('anticipo_pct')} inputMode="decimal" placeholder="Ej. 30" onChange={(e) => cambiar('anticipo_pct', e.target.value)} />
                  {aviso('anticipo_pct')}
                  {total > 0 && (num(d.anticipo_pct) ?? 0) > 0 && (num(d.anticipo_pct) ?? 0) < 100 && (() => {
                    const partes = partesPago(total, num(d.anticipo_pct));
                    return <span className="ayuda-campo">Anticipo {dinero(partes.anticipo, moneda, 2)} · saldo {dinero(partes.saldo, moneda, 2)}</span>;
                  })()}
                </label>
              )}
              <div className="campo-ancho grupo-segmento">
                <span className="etiqueta-campo" id="et-saldo-vence">¿Cuándo paga el saldo? <Req /></span>
                <div className="segmento-opciones" role="radiogroup" aria-labelledby="et-saldo-vence" aria-required="true" id="saldo_vence" tabIndex={-1}>
                  {opcionesSaldoVence(d.terminos_pago).map((o) => (
                    <label key={o.id}>
                      <input type="radio" name="saldo_vence" value={o.id} checked={d.saldo_vence === o.id} onChange={() => cambiar('saldo_vence', o.id)} />
                      <span>{o.nombre}</span>
                    </label>
                  ))}
                </div>
                {aviso('saldo_vence')}
              </div>
              {d.saldo_vence === 'dias_desde' && (
                <>
                  <label>{d.terminos_pago === 'credito' ? 'Plazo del crédito (días)' : 'Saldo a (días)'} <Req />
                    <input aria-required="true" {...p('saldo_dias')} inputMode="numeric" placeholder="Ej. 30" onChange={(e) => cambiar('saldo_dias', e.target.value)} />
                    {aviso('saldo_dias')}
                  </label>
                  <label>Días desde <Req />
                    <select aria-required="true" {...p('saldo_desde')} onChange={(e) => cambiar('saldo_desde', e.target.value)}>
                      <option value="">Elija…</option>
                      {SALDO_DESDE.map((x) => <option key={x.id} value={x.id}>{x.nombre}</option>)}
                    </select>
                    {aviso('saldo_desde')}
                    {d.saldo_desde && num(d.saldo_dias) ? <span className="ayuda-campo">Sale en la proforma: «{d.terminos_pago === 'credito' ? `A ${num(d.saldo_dias)} días` : `Saldo a ${num(d.saldo_dias)} días`} {textoSaldoDesde(d.saldo_desde, maritima)}»</span> : null}
                  </label>
                </>
              )}
              {d.saldo_vence === 'fecha' && (
                <label>{d.terminos_pago === 'credito' ? 'Paga hasta el' : 'Saldo el'} <Req />
                  <input aria-required="true" type="date" min={hoyLaPaz()} {...p('saldo_fecha')} onChange={(e) => cambiar('saldo_fecha', e.target.value)} />
                  {aviso('saldo_fecha')}
                  {d.saldo_fecha && <span className="ayuda-campo">Sale en la proforma: «{d.terminos_pago === 'credito' ? 'Hasta el' : 'Saldo el'} {fechaIso(d.saldo_fecha)}»</span>}
                </label>
              )}
              {d.saldo_vence === 'antes_embarque' && <p className="ayuda-campo campo-ancho">Sale en la proforma: «Saldo antes de cada embarque».</p>}
              {d.saldo_vence === 'contra_documentos' && <p className="ayuda-campo campo-ancho">Sale en la proforma: «Saldo contra documentos». El cliente paga al recibir los documentos de embarque.</p>}
            </div>
          )}
          {d.terminos_pago === 'anticipo_y_saldo' && (
            <div className="rejilla rejilla-cot-pago">
              <div className="campo-ancho grupo-segmento">
                <span className="etiqueta-campo" id="et-anticipo-vence">¿Hasta cuándo paga el anticipo? <Req /></span>
                <div className="segmento-opciones" role="radiogroup" aria-labelledby="et-anticipo-vence" aria-required="true" id="anticipo_vence" tabIndex={-1}>
                  {ANTICIPO_VENCE.map((o) => (
                    <label key={o.id}>
                      <input type="radio" name="anticipo_vence" value={o.id} checked={d.anticipo_vence === o.id} onChange={() => cambiar('anticipo_vence', o.id)} />
                      <span>{o.nombre}</span>
                    </label>
                  ))}
                </div>
                {aviso('anticipo_vence')}
              </div>
              {d.anticipo_vence === 'dias_desde' && (
                <>
                  <label>Plazo (días hábiles) <Req />
                    <input aria-required="true" {...p('anticipo_plazo_dias')} inputMode="numeric" placeholder="Ej. 5" onChange={(e) => cambiar('anticipo_plazo_dias', e.target.value)} />
                    {aviso('anticipo_plazo_dias')}
                  </label>
                  <label>Contados desde <Req />
                    <select aria-required="true" {...p('anticipo_desde')} onChange={(e) => cambiar('anticipo_desde', e.target.value)}>
                      {ANTICIPO_DESDE.map((x) => <option key={x.id} value={x.id}>{x.nombre}</option>)}
                    </select>
                    {aviso('anticipo_desde')}
                  </label>
                </>
              )}
              {d.anticipo_vence === 'fecha' && (
                <label>Anticipo hasta el <Req />
                  <input aria-required="true" type="date" min={hoyLaPaz()} {...p('anticipo_fecha')} onChange={(e) => cambiar('anticipo_fecha', e.target.value)} />
                  {aviso('anticipo_fecha')}
                </label>
              )}
              <label>Medio del anticipo
                <select {...p('anticipo_medio')} onChange={(e) => cambiar('anticipo_medio', e.target.value)}>
                  <option value="">Igual al medio de pago</option>
                  {MEDIOS_PAGO_COMERCIAL.map((m) => <option key={m.id} value={m.id}>{m.nombre}</option>)}
                </select>
              </label>
              <label>Medio del saldo
                <select {...p('saldo_medio')} onChange={(e) => cambiar('saldo_medio', e.target.value)}>
                  <option value="">Igual al medio de pago</option>
                  {MEDIOS_PAGO_COMERCIAL.map((m) => <option key={m.id} value={m.id}>{m.nombre}</option>)}
                </select>
              </label>
            </div>
          )}
          {pideDocumentosModo(d.terminos_pago) && (
            <div className="rejilla rejilla-cot-pago">
              <label>Cómo recibe los documentos{d.terminos_pago === 'contra_documentos' ? <> <Req /></> : null}
                <select aria-required={d.terminos_pago === 'contra_documentos'} {...p('documentos_modo')} onChange={(e) => cambiar('documentos_modo', e.target.value)}>
                  <option value="">{d.terminos_pago === 'contra_documentos' ? 'Elija…' : 'Sin indicar'}</option>
                  {DOCUMENTOS_MODO.map((m) => <option key={m.id} value={m.id}>{m.nombre}</option>)}
                </select>
                {aviso('documentos_modo')}
                <span className="ayuda-campo">Los documentos son los de la regla {d.incoterm}; aquí se dice cómo llegan al cliente.</span>
              </label>
            </div>
          )}
          {(() => {
            // F5 · El mismo texto que saldrá en la proforma, el contrato y el WhatsApp.
            const pago = condicionesPago(datosPago, { total, moneda, maritima });
            return (
              <div className="asi-sale-pago" aria-live="polite">
                <strong>Así sale en la proforma y en el contrato</strong>
                {pago.partes.map((x) => <p key={x.titulo}><span>{x.titulo}</span> {x.texto}</p>)}
              </div>
            );
          })()}
          <div className="rejilla rejilla-cot-seguro">
            <label>Seguro
              <select {...p('seguro')} value={seguroFijo(d.incoterm) ?? d.seguro} disabled={!!seguroFijo(d.incoterm)} onChange={(e) => cambiar('seguro', e.target.value)}>
                {SEGUROS.map((s) => <option key={s.id} value={s.id}>{s.nombre}</option>)}
              </select>
              {seguroFijo(d.incoterm)
                ? <span className="ayuda-campo">En {d.incoterm} es obligación del vendedor: {d.incoterm.toUpperCase() === 'CIF' ? SEGURO_CIF : SEGURO_CIP}.</span>
                : (d.incoterm === 'CFR' || d.incoterm === 'FOB') && <span className="ayuda-campo">La proforma agrega: el vendedor asume el riesgo hasta que la mercadería queda a bordo en el puerto de embarque.</span>}
            </label>
            <div className="campo-recargo">
              <span className="etiqueta-campo">Recargo por retraso en el recojo</span>
              <span className="recargo-dos">
                <span className="campo-unidad"><input aria-label="Recargo por semana (%)" {...p('recargo_pct_semana')} inputMode="decimal" onChange={(e) => cambiar('recargo_pct_semana', e.target.value)} /><span aria-hidden="true">% por semana</span></span>
                <span className="campo-unidad"><input aria-label="Tope del recargo (%)" {...p('recargo_tope_pct')} inputMode="decimal" onChange={(e) => cambiar('recargo_tope_pct', e.target.value)} /><span aria-hidden="true">% tope</span></span>
              </span>
              <span className="ayuda-campo">Va al contrato. Valor por defecto de Configuración.</span>
            </div>
          </div>
          {/* Diseño v6 · Validez y seguimiento en dos tarjetas, lado a lado. */}
          <div className="pie-cotizacion">
            <div className="tarjeta-pie">
              <strong className="titulo-pie">Validez de la oferta</strong>
              <div className="vence-caja" aria-live="polite">
                <span>Si se emite hoy, vence el</span>
                <strong>{fechaCorta(vence)}</strong>
                {venceCortada && <small>Se corta al último día de despacho.</small>}
              </div>
              <label>Días hábiles <Req />
                <input aria-required="true" {...p('validez_dias')} inputMode="numeric" onChange={(e) => cambiar('validez_dias', e.target.value)} />
                {aviso('validez_dias')}
              </label>
            </div>
            <div className="tarjeta-pie">
              <div className="cabeza-seguimiento">
                <strong className="titulo-pie">Próximo seguimiento</strong>
                {sugerido && d.proximo_seguimiento && (
                  <>
                    <span className="insignia-sugerido">Sugerido al enviar</span>
                    <button type="button" className="boton secundario boton-chico" onClick={() => setSugerido(false)}>Confirmar</button>
                  </>
                )}
              </div>
              <div className="rejilla rejilla-cot-seguimiento">
                <label>Fecha y hora
                  <input {...p('proximo_seguimiento')} type="datetime-local" onChange={(e) => cambiarSeguimiento('proximo_seguimiento', e.target.value)} />
                  {aviso('proximo_seguimiento') ?? (sugerido && d.proximo_seguimiento
                    ? <span className="ayuda-campo">Siguiente día hábil a las 10:00. Confírmelo o cámbielo antes de emitir.</span>
                    : <span className="ayuda-campo">Crea la tarea en «Mis tareas» del responsable</span>)}
                </label>
                {d.proximo_seguimiento && (
                  <>
                    <label>Responsable
                      <select {...p('seguimiento_responsable')} onChange={(e) => cambiarSeguimiento('seguimiento_responsable', e.target.value)}>
                        <option value="">Elija…</option>
                        {equipo.map((m) => <option key={m.id} value={m.id}>{m.nombre}</option>)}
                        {d.seguimiento_responsable && !equipo.some((m) => m.id === d.seguimiento_responsable) && <option value={d.seguimiento_responsable}>Comercial asignado</option>}
                      </select>
                      {aviso('seguimiento_responsable')}
                    </label>
                    <label>Canal
                      <select {...p('seguimiento_canal')} onChange={(e) => cambiarSeguimiento('seguimiento_canal', e.target.value)}>
                        <option value="">Elija…</option>
                        {CANALES_SEGUIMIENTO.map((c) => <option key={c.id} value={c.id}>{c.nombre}</option>)}
                      </select>
                      {aviso('seguimiento_canal')}
                    </label>
                  </>
                )}
              </div>
              <div className="rejilla rejilla-cot-nota">
                <label>Nota interna (no sale en la proforma)
                  <input {...p('nota_interna')} maxLength={500} placeholder="Ej. llamar a Juana para confirmar el periodo" onChange={(e) => cambiar('nota_interna', e.target.value)} />
                </label>
              </div>
            </div>
          </div>
        </fieldset>
      </div>

      <aside className="lateral-pedido" aria-label="Resumen de la oferta">
        <div className="tarjeta-resumen-pedido resumen-cotizacion">
          <div className="cabeza-total" aria-live="polite">
            <span>Total de la oferta</span>
            <strong>{total > 0 ? dinero(total, moneda, 2) : `${unidad} —`}</strong>
            <small>{total > 0
              ? `${plural(lineas.length, 'producto', 'productos')} · ${totalTon.toLocaleString('es-BO')} t${moneda === 'USD' && tipoCambio ? ` · ${dinero(total * tipoCambio, 'BOB')} (referencia)` : ''}`
              : 'Elija el cliente y al menos un producto con toneladas y precio'}</small>
          </div>
          <dl className="desglose-precio">
            {calc.map((c, i) => (
              <div key={lineas[i]!.clave}><dt>{c.producto ? `${c.producto.nombre} · ${c.ton.toLocaleString('es-BO')} t` : `Producto ${i + 1} · sin elegir`}</dt>
                <dd>{c.subtotal > 0 ? dinero(c.subtotal, moneda, 2) : '—'}</dd></div>
            ))}
            <div className="linea-piso linea-neto"><dt>Frente a la lista</dt>
              <dd className={bajoPiso ? 'bajo-piso' : faltaTc || sinPrecio || !conPrecio ? 'sin-precio' : 'sobre-piso'}>
                {!conPrecio && !sinPrecio ? 'Se revisa al poner el precio'
                  : faltaTc ? 'Falta el tipo de cambio para comparar con el piso (en USD)'
                  : bajoPiso ? 'Un producto bajo el piso: espera a gerencia'
                  : sinPrecio ? `${plural(sinPrecio, 'producto', 'productos')} sin precio de lista`
                  : 'Sobre el piso, no requiere aprobación'}
              </dd></div>
          </dl>
          {/* F8 · Calendario de cobro: cada parte con su monto y cuándo vence. */}
          <div className="calendario-cobro" aria-live="polite">
            <strong>Calendario de cobro</strong>
            <ol>
              {calendario.map((x) => (
                <li key={x.titulo} className={x.cuando.startsWith('falta') ? 'falta' : undefined}>
                  <span>{x.titulo}</span>
                  <strong>{total > 0 ? dinero(x.monto, moneda, 2) : '—'}</strong>
                  <small>{x.cuando}</small>
                </li>
              ))}
            </ol>
            <p className="vence-oferta"><span>Oferta válida hasta</span><strong>{fechaCorta(vence)}</strong></p>
          </div>
          {/* F8 · Antes de emitir: qué falta, con enlace a cada campo. */}
          <div className={faltanEmitir ? 'antes-emitir con-faltas' : 'antes-emitir'} aria-live="polite">
            <div className="cabeza-antes-emitir">
              <strong>Antes de emitir</strong>
              <span className="insignia-listos">{listos} de {listaEmitir.length} listos</span>
            </div>
            <div className="barra-listos" aria-hidden="true"><span style={{ width: `${(listos / listaEmitir.length) * 100}%` }} /></div>
            <ul>
              {listaEmitir.map((x) => (
                <li key={x.clave} className={x.ok ? 'listo' : 'falta'}>
                  <span className="icono-listo" aria-hidden="true">{x.ok ? '✓' : '✕'}</span>
                  <span>
                    <span className="titulo-listo">{x.titulo}<span className="sr-only">{x.ok ? ': listo' : ': falta'}</span></span>
                    {!x.ok && <button type="button" className="enlace-boton" title={x.falta ?? undefined} aria-label={`${x.falta ? `${x.falta} ` : ''}${x.donde}`} onClick={() => irA(x.ir)}>{x.donde}</button>}
                  </span>
                </li>
              ))}
            </ul>
            {otrosErrores.length > 0 && (
              <p className="otros-faltan">
                Y {otrosErrores.length === 1 ? '1 dato más' : `${otrosErrores.length} datos más`} en Cliente, Entrega o Productos.{' '}
                <button type="button" className="enlace-boton" title={otrosErrores[0]!.mensaje} onClick={() => irA(otrosErrores[0]!.campo)}>Ir al primero</button>
              </p>
            )}
            {faltaTc && <p className="otros-faltan">{MENSAJE_SIN_TC}</p>}
            {/* Avisos que no bloquean (antes en «Se adjuntan a la proforma»). */}
            {calc.some((c) => c.producto && !c.producto.ficha) && (
              <p className="avisos-no-bloquean">
                <span aria-hidden="true">⚠</span>
                <span>Aviso que no bloquea: {calc.filter((c) => c.producto && !c.producto.ficha).map((c) => c.producto!.nombre).join(', ')} sin ficha técnica (la proforma sale sin ella).</span>
              </p>
            )}
          </div>
          <div className="acciones-resumen acciones-cotizacion">
            <button type="button" className="boton" disabled={pendiente || faltanEmitir > 0} onClick={() => void enviar(true)}>
              {pendiente ? 'Guardando…' : faltanEmitir > 0 ? `Faltan ${faltanEmitir} ${faltanEmitir === 1 ? 'dato' : 'datos'} para emitir`
                : bajoPiso ? 'Enviar a gerencia' : `Emitir${numeroAnterior ? ` ${numeroAnterior} v.nueva` : ` como ${siguienteNumero}`}`}
            </button>
            <button type="submit" className="boton secundario" disabled={pendiente}>Guardar borrador</button>
            <Link href={id ? `/pedidos/cotizaciones/${id}` : '/pedidos/cotizaciones'} className="boton-cancelar">Cancelar</Link>
          </div>
          <p className="nota-resumen">Al emitir, los datos quedan fijos. Para cambiarlos se crea otra versión.</p>
        </div>
      </aside>
    </form>
  );
}

import { avisoSinAcceso } from '@/componentes/AccesoPantalla';
import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import FormularioAccion from '@/componentes/FormularioAccion';
import SubirDocumentoComercial from '@/componentes/SubirDocumentoComercial';
import { BotonEnviarCabecera } from '@/componentes/destinatarioWa';
import { lugarCumple } from '@/lib/lugarPedido';
import AnularCotizacion from '@/componentes/AnularCotizacion';
import EnviarProformaWhatsApp, { type ContactoWhatsApp } from '@/componentes/EnviarProformaWhatsApp';
import EnviarContratoWhatsApp from '@/componentes/EnviarContratoWhatsApp';
import FotoContratoPapel, { type FotoRecibida } from '@/componentes/FotoContratoPapel';
import GuardarCopiaContrato from '@/componentes/GuardarCopiaContrato';
import { Req } from '@/componentes/Obligatorio';
import { crearClienteServidor } from '@/lib/supabase/server';
import { cargarLibres } from '@/lib/libresServidor';
import { pideMasDeLoLibre, textoLibres } from '@/lib/libres';
import { tipoCambioParaEmitir } from '@/lib/cotizacionesServidor';
import { consultarPermisos } from '@/lib/permisosServidor';
import { nombreUbicacion, nombresComerciales } from '@/lib/pedidosServidor';
import { formatoHora } from '@/lib/tipos';
import { formatoFecha, formatoToneladas, sumarDias } from '@/lib/pedidos';
import { dinero, nombreMedio, nombreSeguro, nombreTipoDocumento, tamanoArchivo, textoPago, TIPO_PROFORMA_EMITIDA, TIPOS_DOCUMENTO_COMERCIAL, type DocumentoComercial } from '@/lib/comercial';
import { nombreArchivoProforma } from '@/lib/proformaArchivo';
import NetbackCotizacion, { type FilaNetback } from '@/componentes/NetbackCotizacion';
import { elegirTarifa, fleteUsdPorTn, netoUsd, type TarifaFlete } from '@/lib/netback';
import { esReglaMaritima } from '@/lib/incoterms';
import { TONELADAS_POR_CAMION } from '@/lib/pedidos';
import {
  avisosCotizacion, codigoCotizacion, direccionConCiudad, validezCortada, ESTADOS_COTIZACION, estadoVisible, hoyLaPaz, MENSAJE_SIN_TC, MOTIVOS_PERDIDA, nombreMotivoPerdida, revisarPiso, type Cotizacion, type RequisitosPedido,
} from '@/lib/cotizaciones';
import { cargarCotizacionImpresa, cargarLineasCotizacion } from '@/lib/cotizacionesImpresion';
import { contenidoProforma, detalleMensajeProforma } from '@/lib/proformaContenido';
import { huellaCorta, nombreArchivoContrato, type Contrato, type EventoContrato } from '@/lib/contrato';
import { asegurarContrato, contratoVigente } from '@/lib/pdf/contratoServidor';
import {
  anularContrato, anularCotizacion, aprobarCotizacion, autorizarCotizacion, confirmarFotoContrato, emitirCotizacion, enviarContratoWhatsApp, enviarProformaWhatsApp,
  firmarContrato, generarContrato, generarPedidoCotizacion, guardarCopiaContrato, nuevaVersionCotizacion, perderCotizacion, registrarAnticipo, registrarDocumentoCotizacion,
} from '../acciones';
import { NombreEmpresa } from '@/componentes/EmpresaContexto';
import { empresaPublica } from '@/lib/empresa';

export const dynamic = 'force-dynamic';

const TIPOS_CONSTANCIA = TIPOS_DOCUMENTO_COMERCIAL.filter((t) => ['aceptacion', 'proforma', 'contrato', 'anticipo', 'orden_compra', 'otro'].includes(t.id));
const diaLaPaz = (iso: string) => new Date(iso).toLocaleDateString('en-CA', { timeZone: 'America/La_Paz' });
const horaLaPaz = (iso: string) => new Date(iso).toLocaleTimeString('es-BO', { timeZone: 'America/La_Paz', hour: '2-digit', minute: '2-digit', hour12: false });
const ESTADO_MENSAJE: Record<string, string> = { enviado: '✓ Enviada', entregado: '✓✓ Entregada', leido: '✓✓ Leída', fallido: 'No se entregó' };
const RESULTADO_RESPUESTA: Record<string, string> = {
  aprobada: 'Pulsó «Acepto la proforma» → aprobada',
  vencida: 'Pulsó «Acepto» después de la validez: no se aprobó',
  no_vigente: 'Pulsó «Acepto» en una versión que ya no está vigente',
  ya_aprobada: 'Pulsó «Acepto» (ya estaba aprobada)',
  no_contacto: 'Respondió desde un número que no es contacto del cliente: no se aprobó',
  consulta: 'Pulsó «Tengo una consulta»',
};
interface EnvioWhatsApp {
  id: string; contacto_nombre: string; telefono: string; modo: 'interactivo' | 'plantilla'; enviado_en: string; enviado_por: string | null;
  estado: string | null; error: string | null; respuesta: string | null; respondido_en: string | null; resultado: string | null;
  auto_estado: string | null; tarea_id: string | null; conversacion_id: string;
}
const NOMBRE_PENDIENTE = { contrato: 'el contrato firmado', anticipo: 'el anticipo (comprobante con monto y fecha)' } as const;
/** W5a · hitos del contrato para la ficha (el PDF guardado no se muestra como hito). */
const HITO_CONTRATO: Record<string, (d: Record<string, unknown>, empresa: string) => { titulo: string; detalle?: string; aviso?: boolean }> = {
  generado: () => ({ titulo: 'Contrato generado', detalle: 'Contenido congelado con su huella' }),
  firmado_reynales: (d, empresa) => ({ titulo: `Firmado por ${empresa}${d.modo === 'automatica' ? ' (automático)' : ''}`, detalle: `${d.firmante ?? ''}${d.cargo ? `, ${d.cargo}` : ''} · ${d.modo === 'automatica' ? 'precio de lista o mayor, sin PIN' : 'con PIN'}` }),
  pin_fallido: (d) => ({ titulo: 'PIN incorrecto', detalle: `${d.firmante ?? ''}${d.bloqueado ? ` · firma bloqueada ${typeof d.espera === 'string' ? d.espera : '15 minutos'}` : ''}`, aviso: true }),
  anulado: (d) => ({ titulo: 'Contrato anulado', detalle: String(d.motivo ?? ''), aviso: true }),
  // W5b · firma del cliente
  enviado: (d) => ({ titulo: `Enlace de firma enviado a ${d.contacto ?? 'el cliente'}`, detalle: `+${d.telefono ?? ''} · ${d.modo === 'plantilla' ? 'plantilla de Meta' : 'mensaje con PDF y botón'}` }),
  abierto: (d) => ({ titulo: `${d.contacto ?? 'El cliente'} abrió el enlace` }),
  firmado_cliente: (d) => ({ titulo: `Firmado por el cliente desde su celular`, detalle: `${d.nombre ?? ''}${d.cargo ? `, ${d.cargo}` : ''} · +${d.telefono ?? ''}` }),
  foto_confirmada: (d) => ({ titulo: 'Firmado por el cliente en papel', detalle: `Foto recibida de +${d.telefono ?? ''} · ${d.qr ? 'QR leído y correcto' : 'revisada a ojo (sin QR leído)'}` }),
  copia_enviada: (d) => ({ titulo: 'Copia final enviada por WhatsApp', detalle: `${d.contacto ?? ''} · +${d.telefono ?? ''}` }),
};
interface EnlaceFicha {
  id: string; contacto_nombre: string; telefono: string; modo: string; enviado_en: string; vence_en: string; abierto_en: string | null;
  firmado_en: string | null; anulado_en: string | null; copia_estado: string | null; copia_error: string | null; estado_mensaje: string | null; enviado_por: string | null;
}
interface FirmanteActual { id: string; rol: 'titular' | 'suplente'; nombre: string; cargo: string; activo: boolean; tiene_firma: boolean; tiene_pin: boolean; pin_seis?: boolean; usuario_id: string }

/** Ficha de una cotización: datos fijos, precio neto, documentos, versiones y las acciones de su estado. */
export default async function PaginaCotizacion({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const sinAcceso = await avisoSinAcceso(`/pedidos/cotizaciones/${id}`);
  if (sinAcceso) return sinAcceso;
  if (!/^[0-9a-f-]{36}$/i.test(id)) notFound();
  const nombreEmpresa = (await empresaPublica()).nombre_corto;
  const supabase = await crearClienteServidor();
  const [{ data }, lineasCargadas, { data: docs }, { data: permisos }, comerciales, libres] = await Promise.all([
    supabase.from('cotizaciones').select('*, cliente:clientes(*), producto:productos(nombre, partida_arancelaria), lugar:ubicaciones!cotizaciones_lugar_id_fkey(nombre, pais)').eq('id', id).maybeSingle(),
    cargarLineasCotizacion(supabase, id),
    supabase.from('documentos_comerciales').select('id, tipo, descripcion, sha256, bytes, mime, subido_en, subido_por, anulado_en, motivo_anulacion')
      .eq('cotizacion_id', id).order('subido_en', { ascending: false }),
    consultarPermisos(supabase),
    nombresComerciales(),
    cargarLibres(supabase),
  ]);
  const c = data as (Cotizacion & { cliente: { razon_social: string; direccion?: string | null; ciudad?: string | null; pais?: string | null } | null; producto: { nombre: string; partida_arancelaria: string | null } | null; lugar: { nombre: string } | null }) | null;
  if (!c) notFound();
  const { data: versiones } = c.numero != null
    ? await supabase.from('cotizaciones').select('id, version, estado, emitida_en, creado_en').eq('anio', c.anio!).eq('numero', c.numero).order('version')
    : { data: [] };

  const hoy = hoyLaPaz();
  // E11 · El enlace de firma vence a los 7 días o al terminar el plazo de despacho, lo que ocurra primero.
  const venceEnlace = formatoFecha([sumarDias(hoy, 7), c.despacho_hasta].filter(Boolean).sort()[0]!);
  const e = estadoVisible(c, hoy);
  const pago = textoPago({ ...c, maritima: esReglaMaritima(c.incoterm) });
  // O4 · Frontera de salida (se lee aparte: sin la migración la ficha sigue igual).
  const frontera = await nombreUbicacion(supabase, c.frontera_salida_id);
  const codigo = codigoCotizacion(c, false);
  const vigentes = ((docs ?? []) as DocumentoComercial[]).filter((d) => !d.anulado_en);
  // W4a · la copia fija del PDF va en su propia tarjeta; la lista de documentos queda para lo que se sube a mano.
  const pdfFijo = vigentes.find((d) => d.tipo === TIPO_PROFORMA_EMITIDA) ?? null;
  const documentos = vigentes.filter((d) => d.tipo !== TIPO_PROFORMA_EMITIDA);
  const emitida = !!c.emitida_en && !['borrador', 'pendiente_aprobacion'].includes(c.estado);
  // W4b · proforma por WhatsApp: contactos, historial de envíos y si esta persona puede enviar.
  const [{ data: contactosWa }, { data: enviosWa }, { data: puedeWa }] = emitida
    ? await Promise.all([
      supabase.rpc('cotizacion_contactos_whatsapp', { p_cotizacion: id }),
      supabase.rpc('cotizacion_envios_whatsapp', { p_cotizacion: id }),
      supabase.rpc('wa_puede_enviar'),
    ])
    : [{ data: [] }, { data: [] }, { data: false }];
  // E2 · facultades de cada contacto (sin la migración no se leen y no se filtra nada).
  const { data: facultades, error: errFacultades } = emitida
    ? await supabase.from('clientes_contactos').select('id, puede_aprobar, puede_firmar').eq('cliente_id', c.cliente_id)
    : { data: [], error: null };
  const conFacultades = !errFacultades;
  const facultadDe = new Map(((facultades ?? []) as { id: string; puede_aprobar: boolean; puede_firmar: boolean }[]).map((f) => [f.id, f]));
  const contactos = ((contactosWa ?? []) as ContactoWhatsApp[]).map((k) => (conFacultades
    ? { ...k, puede_aprobar: facultadDe.get(k.contacto_id)?.puede_aprobar ?? false, puede_firmar: facultadDe.get(k.contacto_id)?.puede_firmar ?? false }
    : k));
  // E2 · el enlace de firma solo va a quien puede firmar por el cliente.
  const firmantesCliente = conFacultades ? contactos.filter((k) => k.puede_firmar) : contactos;
  // Corrección 1: viene marcada quien pidió la cotización (la principal no se marca sola).
  const pidio = contactos.find((k) => k.pidio) ?? null;
  const envios = (enviosWa ?? []) as EnvioWhatsApp[];
  const aprobadoPorWa = c.aprobacion_tipo === 'whatsapp' ? envios.find((x) => x.resultado === 'aprobada') ?? null : null;
  const puede = permisos.cargaPedidos; // la base de datos confirma que sea el comercial del cliente o el administrador
  const tieneConstancia = documentos.some((d) => ['aceptacion', 'proforma', 'contrato'].includes(d.tipo));
  const tieneSiguiente = (versiones ?? []).some((v: { version: number }) => v.version > c.version);

  // A · Piso de cada producto: el fijado al emitir o, en borrador, el vigente hoy en su Incoterm y lugar (para pedir el motivo antes de emitir).
  // C1 · También en Bs: el piso (USD) se compara con el neto pasado a USD con el tipo de cambio de la cotización
  // (el congelado al emitir o, en borrador, el del día, que es el que se congelará).
  // En borrador se usa el mismo criterio que la base al emitir (fila de tipos_cambio hasta hoy; sin ella, null).
  const tc = e === 'borrador' ? await tipoCambioParaEmitir(supabase, hoy)
    : c.tipo_cambio != null ? Number(c.tipo_cambio) : null;
  const pisos = e === 'borrador'
    ? await Promise.all(lineasCargadas.map(async (l) => {
      const { data: vigente } = await supabase.rpc('precio_vigente', { p_producto: l.producto_id, p_incoterm: c.incoterm, p_lugar: c.lugar_id, p_fecha: hoy }).maybeSingle();
      let pv = (vigente as { precio_piso: number | null } | null)?.precio_piso;
      // Fase 1 · sin precio en el lugar exacto, el habitual del Incoterm (igual que la base al emitir).
      if (pv == null) {
        const { data: habitual } = await supabase.rpc('precio_vigente', { p_producto: l.producto_id, p_incoterm: c.incoterm, p_fecha: hoy }).maybeSingle();
        pv = (habitual as { precio_piso: number | null } | null)?.precio_piso;
      }
      return pv != null ? Number(pv) : null;
    }))
    : lineasCargadas.map((l) => l.precio_piso);
  const lineas = lineasCargadas.map((l, i) => {
    const piso = pisos[i] ?? null;
    const revision = revisarPiso(l.neto, piso, c.moneda, tc);
    return { ...l, nombre: l.producto?.nombre ?? 'Producto', piso, revision, bajoPiso: revision.bajo };
  });
  const varios = lineas.length > 1;
  const primera = lineas[0];
  const ton = lineas.reduce((s, l) => s + l.toneladas, 0);
  const total = lineas.reduce((s, l) => s + l.subtotal, 0);
  const bajo = lineas.filter((l) => l.bajoPiso);
  // Etapa 3 · Toneladas libres a 30 días por producto (solo mientras la línea no generó su pedido: después ya
  // cuenta en el Programa). Lo que pide la cotización se suma por producto base. Solo avisa.
  const pideKgBase = new Map<string, number>();
  const muestraLibres = ['borrador', 'pendiente_aprobacion', 'enviada', 'aprobada'].includes(e);
  for (const l of lineas) {
    const lib = libres[l.producto_id];
    if (lib && !l.pedido_id) pideKgBase.set(lib.producto_id, (pideKgBase.get(lib.producto_id) ?? 0) + l.toneladas * 1000);
  }
  const bajoPiso = bajo.length > 0;
  // Fase 1 · también pasan a gerencia las líneas sin precio piso y toda exportación (cliente fuera de Bolivia).
  const sinPiso = lineas.filter((l) => l.piso == null);
  const exportacion = (c.cliente?.pais ?? 'BO').trim().toUpperCase() !== 'BO';
  const motivosGerencia = [
    ...(sinPiso.length > 0 ? [`${varios ? sinPiso.map((l) => l.nombre).join(', ') : 'el producto'} no ${sinPiso.length === 1 ? 'tiene' : 'tienen'} precio piso cargado`] : []),
    ...(exportacion ? ['es una exportación'] : []),
  ];
  const textoBajo = bajo.map((l) => `${varios ? `${l.nombre}: ` : ''}${l.revision.texto ?? ''}`).join(' · ');
  // En Bs sin tipo de cambio no se compara con el piso: no se deja emitir (la base de datos lo exige igual).
  const faltaTc = e === 'borrador' && lineas.some((l) => l.revision.faltaTc);
  // Piso en la moneda de la cotización (en Bs, al tipo de cambio de la cotización).
  const enMoneda = (usd: number) => (c.moneda === 'BOB' && tc ? usd * tc : usd);
  const pedidos = lineas.filter((l) => l.pedido_id);
  // Corrección 2: una cotización aprobada con pedido activo no se anula (primero se cancela el pedido).
  const pedidosActivos = e === 'aprobada' && permisos.autorizaPrecios
    ? (((await supabase.rpc('cotizacion_pedidos_activos', { p_cotizacion: id })).data ?? []) as { pedido_id: string; codigo: string }[])
    : [];
  // O5 · Netback para gerencia: solo quien ve costos (puede_ver_costos), y solo informativo.
  const netback = permisos.veCostos ? await datosNetback() : null;
  async function datosNetback() {
    const cc = c!;
    const maritima = esReglaMaritima(cc.incoterm);
    const destinoId = maritima ? cc.puerto_embarque_id ?? null : cc.lugar_id;
    const carga = cc.lugar_carga_id ?? null;
    const fecha = cc.emitida_en ? diaLaPaz(cc.emitida_en) : hoy;
    const tcNb = tc ?? await tipoCambioParaEmitir(supabase, hoy);
    const [{ data: destinoU }, { data: tarifasData }] = await Promise.all([
      destinoId ? supabase.from('ubicaciones').select('nombre').eq('id', destinoId).maybeSingle() : Promise.resolve({ data: null }),
      destinoId && destinoId !== carga
        ? supabase.from('tarifas_ruta').select('tarifa, tarifa_tipo, moneda, origen_id, transportista_id, vigente_desde, tipo:tipos_tarifa(kg_por_unidad)')
          .eq('hasta_id', destinoId).lte('vigente_desde', fecha).or(`vigente_hasta.is.null,vigente_hasta.gte.${fecha}`)
        : Promise.resolve({ data: [] }),
    ]);
    const tarifas: TarifaFlete[] = ((tarifasData ?? []) as unknown as (Omit<TarifaFlete, 'kg_por_unidad'> & { tipo: { kg_por_unidad: number | null } | null })[])
      .map((t) => ({ ...t, tarifa: Number(t.tarifa), kg_por_unidad: t.tipo?.kg_por_unidad != null ? Number(t.tipo.kg_por_unidad) : null }));
    const destinoNombre = (destinoU as { nombre: string } | null)?.nombre ?? (maritima ? 'el puerto de embarque' : 'el lugar de entrega');
    let flete: number | null = null;
    let fleteTexto: string;
    if (!destinoId) fleteTexto = 'Sin puerto de embarque: anote el flete a mano';
    else if (destinoId === carga) { flete = 0; fleteTexto = 'Se entrega en el lugar de carga: sin flete'; }
    else {
      const t = elegirTarifa(tarifas, carga);
      flete = t ? fleteUsdPorTn(t, tcNb, TONELADAS_POR_CAMION) : null;
      fleteTexto = !t ? `Sin tarifa vigente hasta ${destinoNombre} en Catálogos → Tarifas: anótelo a mano`
        : flete == null ? 'La tarifa está en Bs y no hay tipo de cambio: anótelo a mano'
        : `Tarifa de ${Number(t.tarifa).toLocaleString('es-BO')} ${t.moneda === 'USD' ? 'USD' : 'Bs'} por ${t.kg_por_unidad == null ? `viaje (entre ${TONELADAS_POR_CAMION} t)` : t.tarifa_tipo}${t.moneda === 'BOB' && tcNb ? ` a T/C ${tcNb.toLocaleString('es-BO', { minimumFractionDigits: 2 })}` : ''}`;
    }
    // Piso de la planta: precio de referencia FCA (o EXW) en el lugar de carga, vigente a la fecha.
    const pisoPlanta = async (producto: string) => {
      if (!carga) return null;
      for (const regla of ['FCA', 'EXW']) {
        const { data: v } = await supabase.rpc('precio_vigente', { p_producto: producto, p_incoterm: regla, p_lugar: carga, p_fecha: fecha }).maybeSingle();
        const piso = (v as { precio_piso: number | null } | null)?.precio_piso;
        if (piso != null) return Number(piso);
      }
      return null;
    };
    // Etapa 2B · Costo de cierre aprobado en la planta de carga: solo administración y gerencia (puede_ver_costo_planta).
    // A logística no se le pide: tampoco lo recibe del servidor (la función devuelve vacío sin permiso).
    const costoCierre = async (producto: string) => {
      const { data: v } = await supabase.rpc('costo_cierre_vigente', { p_producto: producto, p_lugar: carga }).maybeSingle();
      const x = v as { mes: string; version: number; costo_usd_t: number } | null;
      return x ? { mes: x.mes, costo: Number(x.costo_usd_t) } : null;
    };
    const filas: FilaNetback[] = await Promise.all(lineas.map(async (l) => ({
      producto_id: l.producto_id, nombre: l.nombre, netoUsd: netoUsd(Number(l.neto), c!.moneda, tcNb), pisoPlanta: await pisoPlanta(l.producto_id),
      toneladas: l.toneladas,
      ...(permisos.veCostoPlanta ? { costoCierre: await costoCierre(l.producto_id) } : {}),
    })));
    return { filas, flete, fleteTexto, maritima, destino: destinoNombre };
  }
  // D3 + E9 · Vista previa del mensaje de WhatsApp con el detalle de la proforma.
  const impresaWa = emitida && puedeWa === true && e === 'enviada' ? await cargarCotizacionImpresa(id) : null;
  const entregaWa = impresaWa ? detalleMensajeProforma(contenidoProforma(impresaWa)).join('\n') : '';
  const { data: quien } = c.autorizada_por ? await supabase.from('usuarios').select('nombre').eq('id', c.autorizada_por).maybeSingle() : { data: null };
  const autorizadoPor = (quien as { nombre: string | null } | null)?.nombre ?? null;
  const origen = c.autorizacion_origen ?? null;
  // B · Fechas
  const despachoAntes = e === 'borrador' && ((c.despacho_desde != null && c.despacho_desde < hoy) || c.despacho_hasta < hoy);
  // C · Requisitos del pedido
  const { data: req } = e === 'aprobada' && !c.pedido_id ? await supabase.rpc('cotizacion_requisitos_pedido', { p_id: id }) : { data: null };
  const requisitos = req as RequisitosPedido | null;
  // E6 · comprobantes de anticipo con su monto y fecha (sin la migración no se leen).
  const { data: anticiposDatos, error: errAnticipos } = requisitos?.anticipo_exigido
    ? await supabase.from('documentos_comerciales').select('id, descripcion, subido_en, anticipo_monto, anticipo_fecha')
      .eq('cotizacion_id', id).eq('tipo', 'anticipo').is('anulado_en', null).order('subido_en')
    : { data: [], error: null };
  const anticipos = errAnticipos ? [] : (anticiposDatos ?? []) as { id: string; descripcion: string | null; subido_en: string; anticipo_monto: number | null; anticipo_fecha: string | null }[];
  const pendientes = requisitos?.pendientes ?? [];
  // W5a · contrato: si la proforma está aprobada y todavía no hay, se genera al abrir la ficha (lo hace quien puede).
  let contrato: Contrato | null = ['aprobada', 'perdida'].includes(e) || c.pedido_id ? await contratoVigente(id) : null;
  let errorContratoAuto: string | null = null;
  if (!contrato && e === 'aprobada' && puede) {
    const r = await asegurarContrato(id);
    if (r.ok) contrato = r.contrato;
    else errorContratoAuto = r.mensaje;
  }
  const [{ data: eventosContrato }, { data: firmantes }, { data: usuarioActual }] = contrato
    ? await Promise.all([
      supabase.from('contrato_eventos').select('id, tipo, detalle, en').eq('contrato_id', contrato.id).neq('tipo', 'pdf').order('en'),
      // E13: «*» trae pin_seis cuando la migración está aplicada (la tabla no guarda secretos).
      supabase.from('firmantes_empresa').select('*'),
      supabase.auth.getUser(),
    ])
    : [{ data: [] }, { data: [] }, { data: { user: null } }];
  // W5b · enlaces de firma enviados al cliente y fotos de respaldo en papel.
  const [{ data: enlacesData }, { data: fotosData }] = contrato && contrato.estado !== 'generado' && contrato.estado !== 'anulado'
    ? await Promise.all([
      supabase.rpc('contrato_enlaces_ficha', { p_contrato: contrato.id }),
      contrato.estado === 'firmado_reynales' ? supabase.rpc('contrato_fotos_recibidas', { p_contrato: contrato.id }) : Promise.resolve({ data: [] }),
    ])
    : [{ data: [] }, { data: [] }];
  const enlaces = (enlacesData ?? []) as EnlaceFicha[];
  const fotosPapel = (fotosData ?? []) as FotoRecibida[];
  const enlaceVigente = enlaces.find((x) => !x.anulado_en && !x.firmado_en && Date.parse(x.vence_en) > Date.now()) ?? null;
  const enlaceFirmado = enlaces.find((x) => x.firmado_en) ?? null;
  const esperaCliente = contrato?.estado === 'firmado_reynales';
  const hitosContrato = (eventosContrato ?? []) as EventoContrato[];
  const yoFirmante = ((firmantes ?? []) as FirmanteActual[]).find((f) => f.usuario_id === usuarioActual?.user?.id && f.activo) ?? null;
  const firmaReynalesPendiente = contrato?.estado === 'generado';
  // D · Avisos de datos incompletos (antes de enviar)
  const avisos = ['borrador', 'pendiente_aprobacion', 'enviada', 'aprobada'].includes(e)
    ? avisosCotizacion({ ...c, direccionCliente: c.cliente ? direccionConCiudad(c.cliente.direccion, c.cliente.ciudad) : null }, lineas.map((l) => ({ producto_id: l.producto_id, nombre: l.nombre, tolerancia_pct: l.tolerancia_pct, tieneFicha: !!l.ficha })))
    : [];
  // Corrección 3: lugar distinto al que pidió el cliente, sin decidir → «por revisar» (no bloquea).
  const lugarCot = (c as { lugar?: { nombre: string; pais?: string | null } | null }).lugar;
  if (['borrador', 'pendiente_aprobacion'].includes(e) && c.lugar_pedido && lugarCot
      && !lugarCumple(c.lugar_pedido, `${lugarCot.nombre}${lugarCot.pais ? ` · ${lugarCot.pais}` : ''}`)
      && c.lugar_mantenido_para !== `${c.incoterm}|${c.lugar_id ?? ''}`) {
    avisos.push({ id: 'lugar', texto: `El cliente pidió entrega en ${c.lugar_pedido} y se cotiza ${c.incoterm} ${lugarCot.nombre}: en Editar elija «Cambiar» o «Mantener»` });
  }
  const nombres = lineas.map((l) => l.nombre).join(', ');

  return (
    <>
    <AvisoLectura />
    <div className="pagina-cotizacion">
      <div className="cabecera-pagina">
        <div>
          <p className="migas"><Link href="/pedidos">Pedidos</Link> › <Link href="/pedidos/cotizaciones">Cotizaciones</Link></p>
          <h1>{codigo ? `Proforma ${codigo}` : 'Cotización en borrador'}{c.version > 1 && <span className="version-cot"> v{c.version}</span>}
            {' '}<span className={`etiqueta cot-${e}`}>{ESTADOS_COTIZACION[e]}</span></h1>
          <p className="ayuda">{c.cliente?.razon_social} · {nombres} · {formatoToneladas(ton)}{c.contacto ? ` · Contacto: ${c.contacto}` : ''}</p>
        </div>
        <div className="botones">
          {e === 'borrador' && puede && <Link className="boton secundario" href={`/pedidos/cotizaciones/${id}/editar`}>Editar borrador</Link>}
          {emitida
            ? <a className="boton secundario" href={`/pedidos/cotizaciones/${id}/pdf?descargar`}>Descargar PDF</a>
            : <Link className="boton secundario" href={`/pedidos/cotizaciones/${id}/proforma`}>Vista previa de la proforma</Link>}
          {contrato
            ? <a className="boton secundario" href={`/pedidos/cotizaciones/${id}/contrato/pdf`} target="_blank" rel="noopener noreferrer">Ver contrato</a>
            : ['enviada', 'aprobada'].includes(e) && <Link className="boton secundario" href={`/pedidos/cotizaciones/${id}/contrato`}>Vista previa del contrato</Link>}
          {e === 'enviada' && puedeWa === true && contactos.length > 0 && (
            <BotonEnviarCabecera clave="proforma" formulario="form-enviar-proforma" ancla="enviar-whatsapp"
              inicial={pidio ? { id: pidio.contacto_id, nombre: pidio.nombre } : null} />
          )}
          {pedidos.length === 1 && <Link className="boton" href={`/pedidos/${pedidos[0]!.pedido_id}`}>Ver pedido</Link>}
          {pedidos.length > 1 && <a className="boton" href="#productos">Ver los {pedidos.length} pedidos</a>}
        </div>
      </div>

      {e === 'reemplazada' && (
        <p className="aviso-cotizacion">Esta versión fue reemplazada. {(versiones ?? []).length > 0 && <Link href={`/pedidos/cotizaciones/${(versiones as { id: string }[]).at(-1)!.id}`}>Ver la versión vigente</Link>}</p>
      )}
      {e === 'pendiente_aprobacion' && (
        <p className="aviso-cotizacion">
          {bajoPiso && <>{bajo.length === 1 && !varios ? 'El precio neto queda' : bajo.length === 1 ? 'Un producto queda' : `${bajo.length} productos quedan`} bajo el piso: {textoBajo}. </>}
          {motivosGerencia.length > 0 && <>Pasa a gerencia porque {motivosGerencia.join(' y ')}. </>}
          Gerencia o el administrador deben autorizarla antes de enviarla al cliente.
        </p>
      )}
      {c.nota_autorizacion && !c.autorizada_en && <p className="aviso-cotizacion">Devuelta por gerencia: {c.nota_autorizacion}</p>}
      {avisos.length > 0 && (
        <div className="avisos-datos-cot">
          <strong>{avisos.length === 1 ? '1 dato por revisar' : `${avisos.length} datos por revisar`} antes de enviar al cliente</strong>
          <div className="chips-avisos-cot">
            {avisos.map((a) => a.producto_id
              ? <Link key={a.id} href={`/pedidos/cotizaciones/fichas?producto=${a.producto_id}`}>{a.texto}</Link>
              : a.id === 'comercial'
                ? <Link key={a.id} href={`/catalogos?pestana=clientes`}>{a.texto}</Link>
                : e === 'borrador' ? <Link key={a.id} href={`/pedidos/cotizaciones/${id}/editar`}>{a.texto}</Link> : <span key={a.id}>{a.texto}</span>)}
          </div>
          <small>Son avisos: no impiden emitir.</small>
        </div>
      )}

      <div className="rejilla-cotizacion">
        <div className="columna-cotizacion">
          <section className="tarjeta seccion-comercial">
            <div className="cifras-comercial">
              {varios
                ? <div><span>Productos</span><strong>{lineas.length}</strong><small>{lineas.length} pedidos al generar, uno por producto</small></div>
                : <div><span>Precio neto</span><strong>{dinero(primera?.neto ?? 0, c.moneda, 2)}</strong><small>Por tonelada{primera?.descuentos.length ? ` · base ${dinero(primera.precio_base, c.moneda, 2)}` : ''}</small></div>}
              <div><span>Total de la oferta</span><strong>{dinero(total, c.moneda)}</strong>
                <small>{c.moneda === 'USD' && c.tipo_cambio ? `${dinero(total * Number(c.tipo_cambio), 'BOB')} a ${Number(c.tipo_cambio).toLocaleString('es-BO', { minimumFractionDigits: 2 })}` : formatoToneladas(ton)}</small></div>
              <div><span>Forma de pago</span><strong>{pago.principal}</strong><small>{pago.detalle ?? nombreMedio(c.medio_pago)}</small></div>
              {varios
                ? <div><span>Cantidad</span><strong>{formatoToneladas(ton)}</strong><small>Tolerancia por producto</small></div>
                : (() => {
                  const tol = primera?.tolerancia_pct ?? null;
                  return <div><span>Tolerancia</span><strong>{tol != null ? `± ${tol.toLocaleString('es-BO')} %` : 'Sin indicar'}</strong>
                    <small>{tol != null ? `${formatoToneladas(ton * (1 - tol / 100))} a ${formatoToneladas(ton * (1 + tol / 100))}` : 'Cantidad exacta'}</small></div>;
                })()}
            </div>
            <ol className="linea-fechas-cot">
              <li className={c.emitida_en ? 'hecho' : undefined}><span>Emitida</span><strong>{c.emitida_en ? formatoFecha(diaLaPaz(c.emitida_en)) : 'Sin emitir'}</strong></li>
              <li className={c.vence_el ? 'hecho' : undefined}><span>Válida hasta</span><strong>{c.vence_el ? formatoFecha(c.vence_el) : `${c.validez_dias} ${c.validez_dias === 1 ? 'día hábil' : 'días hábiles'}`}</strong>
                {!c.vence_el ? <small>sin pasar el fin del despacho</small> : validezCortada(c) && <small>fin del plazo de despacho</small>}</li>
              <li className={c.aprobada_en ? 'hecho' : undefined}><span>Aprobada por el cliente</span><strong>{c.aprobada_en ? formatoHora(c.aprobada_en) : '—'}</strong>
                {c.aprobada_en && c.aprobada_registrada_en && diaLaPaz(c.aprobada_registrada_en) !== diaLaPaz(c.aprobada_en) && <small>registrada el {formatoHora(c.aprobada_registrada_en)}</small>}</li>
              <li><span>Despacho</span><strong>{c.despacho_desde ? `${formatoFecha(c.despacho_desde)} al ${formatoFecha(c.despacho_hasta)}` : `hasta el ${formatoFecha(c.despacho_hasta)}`}</strong></li>
            </ol>
            {bajo.map((l) => (
              <div key={l.id} className="piso-cot">
                <div><span>{varios ? `${l.nombre} · piso` : 'Piso'} {c.emitida_en ? 'vigente al emitir' : 'vigente hoy'}</span><strong>{dinero(enMoneda(l.piso!), c.moneda, 2)} /t{c.moneda === 'BOB' && ` (${dinero(l.piso!, 'USD', 2)})`}</strong></div>
                <div className="diferencia-piso"><span>Diferencia</span><strong>− {dinero(enMoneda(l.piso!) - l.neto, c.moneda, 2)} /t ({((l.piso! - (l.revision.netoUsd ?? l.neto)) / l.piso! * 100).toLocaleString('es-BO', { maximumFractionDigits: 1 })} %)</strong>
                  <small>− {dinero((enMoneda(l.piso!) - l.neto) * l.toneladas, c.moneda, 2)} en {formatoToneladas(l.toneladas)}</small></div>
                <small className="solo-pantalla">Solo en pantalla: el cliente no ve el piso.</small>
              </div>
            ))}
            {bajoPiso && c.autorizada_en && (
              <div className="registro-piso-cot">
                <strong>{origen === 'emision' ? 'Emitida bajo el piso' : origen === 'registro_posterior' ? 'Emitida bajo el piso (registro posterior)' : 'Precio bajo el piso autorizado'}
                  {autorizadoPor ? ` por ${autorizadoPor}` : ''} el {formatoHora(c.autorizada_en)}</strong>
                {c.nota_autorizacion && <span>{origen === 'registro_posterior' ? c.nota_autorizacion : `Motivo: «${c.nota_autorizacion}».`}</span>}
              </div>
            )}
            <div className="tabla-desplazable" id="productos">
              <table className="tabla-productos-cot">
                <thead>
                  <tr><th>Producto</th><th className="numero">Toneladas</th><th className="numero">Tolerancia</th><th className="numero">Base</th><th>Descuentos</th>
                    <th className="numero">Neto /t</th><th className="numero">Subtotal</th>{c.moneda === 'USD' && <th className="numero">Piso</th>}{pedidos.length > 0 && <th>Pedido</th>}</tr>
                </thead>
                <tbody>
                  {lineas.map((l) => (
                    <tr key={l.id} className={l.bajoPiso ? 'bajo-piso' : undefined}>
                      <td><strong>{l.nombre}</strong>
                        <small>{[l.presentacion ?? l.producto?.presentacion, l.producto?.partida_arancelaria && `NANDINA ${l.producto.partida_arancelaria}`, l.ficha ? `Ficha ${l.ficha.codigo} v${l.ficha.version}` : 'Sin ficha técnica'].filter(Boolean).join(' · ')}</small>
                        {(() => {
                          const lib = libres[l.producto_id];
                          if (!lib || l.pedido_id || !muestraLibres) return null;
                          const pideKg = pideKgBase.get(lib.producto_id) ?? 0;
                          return (
                            <>
                              <span className="libres-cot">{textoLibres(lib, pideKg)}{lib.sinMedir && <span className="etiqueta-sin-medir">capacidad sin medir</span>}</span>
                              {pideMasDeLoLibre(lib, pideKg) && <p className="aviso-libres" role="status">Pide más de lo libre a 30 días; la gerencia decide.</p>}
                            </>
                          );
                        })()}</td>
                      <td className="numero">{formatoToneladas(l.toneladas)}</td>
                      <td className="numero">{l.tolerancia_pct != null && l.tolerancia_pct > 0 ? `± ${l.tolerancia_pct.toLocaleString('es-BO')} %` : 'Exacta'}</td>
                      <td className="numero">{dinero(l.precio_base, c.moneda, 2)}</td>
                      <td>{l.descuentos.length ? l.descuentos.map((x) => `${x.concepto} − ${x.tipo === 'pct' ? `${x.valor.toLocaleString('es-BO')} %` : dinero(x.valor, c.moneda, 2)}`).join(' · ') : '—'}</td>
                      <td className="numero"><strong>{dinero(l.neto, c.moneda, 2)}</strong></td>
                      <td className="numero">{dinero(l.subtotal, c.moneda)}</td>
                      {c.moneda === 'USD' && <td className="numero">{l.piso != null ? dinero(l.piso, 'USD', 2) : <small>Sin lista</small>}</td>}
                      {pedidos.length > 0 && <td>{l.pedido_id ? <Link href={`/pedidos/${l.pedido_id}`}>Ver pedido</Link> : '—'}</td>}
                    </tr>
                  ))}
                </tbody>
                {varios && (
                  <tfoot>
                    <tr><th>Total</th><th className="numero">{formatoToneladas(ton)}</th><th colSpan={4}></th><th className="numero">{dinero(total, c.moneda)}</th>
                      {c.moneda === 'USD' && <th></th>}{pedidos.length > 0 && <th></th>}</tr>
                  </tfoot>
                )}
              </table>
            </div>
            <dl className="lista-datos datos-comercial">
              <div><dt>Entrega</dt><dd>{c.incoterm} {c.lugar?.nombre} · {c.despacho_desde ? `${formatoFecha(c.despacho_desde)} al ` : 'hasta el '}{formatoFecha(c.despacho_hasta)}</dd></div>
              {frontera && <div><dt>Frontera de salida</dt><dd>{frontera}</dd></div>}
              <div><dt>Medio de pago</dt><dd>{nombreMedio(c.medio_pago)}</dd></div>
              <div><dt>Seguro</dt><dd>{nombreSeguro(c.seguro)}</dd></div>
              <div><dt>Recargo por retraso</dt><dd>{c.recargo_pct_semana != null ? `${Number(c.recargo_pct_semana).toLocaleString('es-BO')} % por semana, tope ${Number(c.recargo_tope_pct ?? 0).toLocaleString('es-BO')} %` : '—'}</dd></div>
              <div><dt>Validez</dt><dd>{c.vence_el ? `Vence el ${formatoFecha(c.vence_el)}${validezCortada(c) ? ' (fin del plazo de despacho)' : ''}` : `${c.validez_dias} ${c.validez_dias === 1 ? 'día hábil' : 'días hábiles'} desde que se emita`}</dd></div>
              <div><dt>Comercial</dt><dd>{c.comercial_id ? comerciales.get(c.comercial_id) ?? '—' : '—'}</dd></div>
              {c.proximo_seguimiento && <div><dt>Próximo seguimiento</dt><dd>{formatoHora(c.proximo_seguimiento)}</dd></div>}
              {c.nota_interna && <div><dt>Nota interna</dt><dd>{c.nota_interna}</dd></div>}
              {c.emitida_en && <div><dt>Emitida</dt><dd>{formatoHora(c.emitida_en)}</dd></div>}
              {c.aprobada_en && <div><dt>Aprobada por el cliente</dt><dd>{formatoHora(c.aprobada_en)} · {c.aprobacion_tipo === 'telefono' ? `por teléfono: ${c.aprobacion_nota}` : c.aprobacion_tipo === 'whatsapp' ? 'por WhatsApp (botón «Acepto»)' : 'con constancia'}
                {c.aprobada_registrada_en && diaLaPaz(c.aprobada_registrada_en) !== diaLaPaz(c.aprobada_en) ? ` · registrada el ${formatoHora(c.aprobada_registrada_en)}` : ''}</dd></div>}
              {c.perdida_motivo && <div><dt>{c.anulada_en ? 'Anulada' : 'Perdida'}</dt><dd>{nombreMotivoPerdida(c.perdida_motivo)}{c.anulada_en ? ` · ${formatoHora(c.anulada_en)}` : ''}{c.perdida_detalle ? ` · ${c.perdida_detalle}` : ''}</dd></div>}
            </dl>
          </section>

          {netback && <NetbackCotizacion {...netback} />}

          {emitida && (
            <section className="tarjeta proforma-pdf" id="proforma-pdf">
              <div className="cabecera-comercial">
                <div>
                  <h2>Proforma en PDF</h2>
                  <p className="ayuda">Copia fija · {pdfFijo ? `generada al emitir, ${formatoHora(pdfFijo.subido_en)}` : 'se genera al emitir'}</p>
                </div>
                <Link className="enlace-imprimir-pdf" href={`/pedidos/cotizaciones/${id}/proforma`}>Vista para imprimir</Link>
              </div>
              {pdfFijo ? (
                <div className="archivo-pdf">
                  <span className="icono-pdf-proforma" aria-hidden="true">PDF</span>
                  <div className="datos-archivo-pdf">
                    <strong>{nombreArchivoProforma(c)}</strong>
                    <small>{tamanoArchivo(pdfFijo.bytes)} · {1 + new Set(lineas.filter((l) => l.ficha).map((l) => l.ficha!.id)).size} {lineas.some((l) => l.ficha) ? 'hojas' : 'hoja'} · <span className="huella" title={`SHA-256 ${pdfFijo.sha256}`}>Huella {pdfFijo.sha256.slice(0, 12)}…</span></small>
                    <small>Hoja 1: proforma{lineas.filter((l) => l.ficha).length > 0 ? ` · ${[...new Map(lineas.filter((l) => l.ficha).map((l) => [l.ficha!.id, l.ficha!])).values()].map((f, i) => `Hoja ${i + 2}: ficha técnica ${f.codigo} v${f.version}`).join(' · ')}` : ''}</small>
                  </div>
                  <div className="acciones-archivo-pdf">
                    <a className="boton secundario boton-chico" href={`/pedidos/cotizaciones/${id}/pdf`} target="_blank" rel="noopener noreferrer">Ver</a>
                    <a className="boton secundario boton-chico" href={`/pedidos/cotizaciones/${id}/pdf?descargar`}>Descargar</a>
                  </div>
                </div>
              ) : (
                <div className="archivo-pdf sin-copia">
                  <p className="ayuda">Todavía no tiene la copia fija (se emitió antes de esta función o no se pudo guardar).{puede ? ' Al abrirla se genera y queda guardada.' : ' La guarda el comercial del cliente o el administrador al abrirla.'}</p>
                  <a className="boton secundario boton-chico" href={`/pedidos/cotizaciones/${id}/pdf`} target="_blank" rel="noopener noreferrer">{puede ? 'Generar PDF' : 'Ver PDF'}</a>
                </div>
              )}
              <small className="ayuda">Es la versión que se envía al cliente: no cambia aunque después se editen fichas o datos de la empresa.{c.version > 1 ? ' Cada versión tiene su propio PDF.' : ''}</small>
            </section>
          )}

          {(contrato || e === 'aprobada') && (
            <section className="tarjeta proforma-pdf contrato-w5" id="contrato">
              <div className="cabecera-comercial">
                <div>
                  <h2>Contrato{contrato ? ` ${contrato.numero}` : ''}</h2>
                  <p className="ayuda">{contrato
                    ? `Copia fija · generado ${formatoHora(contrato.generado_en)}${contrato.contenido.plantilla ? ` · plantilla v${contrato.contenido.plantilla}${contrato.contenido.plantilla_borrador ? ' (borrador)' : ''}` : ''}`
                    : 'Se genera al aprobarse la proforma'}</p>
                </div>
                {contrato && (
                  <span className={`etiqueta ${contrato.estado === 'generado' ? 'contrato-espera' : 'contrato-firmado'}`}>
                    {contrato.estado === 'generado' ? `Falta la firma de ${nombreEmpresa}` : contrato.estado === 'firmado_reynales' ? 'Esperando firma del cliente' : 'Firmado por ambas partes'}
                  </span>
                )}
              </div>
              {contrato ? (
                <>
                  <div className="archivo-pdf">
                    <span className="icono-pdf-proforma" aria-hidden="true">QR</span>
                    <div className="datos-archivo-pdf">
                      <strong>{nombreArchivoContrato(contrato.numero)}</strong>
                      <small>1 hoja + hoja de constancia · <span className="huella" title={`SHA-256 ${contrato.huella}`}>Huella {huellaCorta(contrato.huella)}</span></small>
                      <small>Verificable con el QR en <a href={`/v/${contrato.codigo}`} target="_blank" rel="noopener noreferrer">/v/{contrato.codigo}</a> (página pública, sin precios)</small>
                    </div>
                    <div className="acciones-archivo-pdf">
                      <a className="boton secundario boton-chico" href={`/pedidos/cotizaciones/${id}/contrato/pdf`} target="_blank" rel="noopener noreferrer">Ver</a>
                      <a className="boton secundario boton-chico" href={`/pedidos/cotizaciones/${id}/contrato/pdf?descargar`}>Descargar</a>
                    </div>
                  </div>
                  <ol className="linea-contrato">
                    {hitosContrato.map((h) => {
                      const x: { titulo: string; detalle?: string; aviso?: boolean } = (HITO_CONTRATO[h.tipo] ?? (() => ({ titulo: h.tipo })))(h.detalle ?? {}, nombreEmpresa);
                      return (
                        <li key={h.id} className={x.aviso ? 'aviso' : 'hecho'}>
                          <strong>{x.titulo}</strong>
                          <small>{formatoHora(h.en)}{x.detalle ? ` · ${x.detalle}` : ''}</small>
                        </li>
                      );
                    })}
                    {firmaReynalesPendiente && (
                      <li className="pendiente"><strong>Firma de <NombreEmpresa /> pendiente</strong><small>El titular o el suplente firman con su PIN (la proforma no está toda a precio de lista).</small></li>
                    )}
                    {firmaReynalesPendiente && (
                      <li className="siguiente"><strong>Firma del cliente</strong><small>Se envía por WhatsApp cuando firme <NombreEmpresa />.</small></li>
                    )}
                    {esperaCliente && (
                      <li className="pendiente"><strong>{enlaceVigente ? `Esperando la firma de ${enlaceVigente.contacto_nombre}` : 'Falta enviar el contrato al cliente'}</strong>
                        <small>{enlaceVigente
                          ? `${enlaceVigente.abierto_en ? `Abrió el enlace ${formatoHora(enlaceVigente.abierto_en)}` : 'Todavía no abrió el enlace'} · vence ${formatoHora(enlaceVigente.vence_en)}`
                          : 'Envíelo por WhatsApp desde «Enviar para firmar». También puede firmarlo en papel y mandar la foto.'}</small></li>
                    )}
                    {contrato.estado === 'firmado' && enlaceFirmado && enlaceFirmado.copia_estado !== 'enviada' && (
                      <li className={enlaceFirmado.copia_estado === 'fallida' ? 'aviso' : 'pendiente'}>
                        <strong>{enlaceFirmado.copia_estado === 'fallida' ? 'La copia final no se pudo enviar' : 'Enviando la copia final por WhatsApp…'}</strong>
                        <small>{enlaceFirmado.copia_estado === 'fallida'
                          ? `${enlaceFirmado.copia_error ?? 'Error de WhatsApp'}. Descárguela arriba y envíela a mano (quedó una tarea).`
                          : `A ${enlaceFirmado.contacto_nombre} · se reintenta sola cada minuto`}</small></li>
                    )}
                  </ol>
                  {contrato.contenido.plantilla_borrador && <p className="nota-estimado">Las cláusulas son de la plantilla en borrador, pendiente de la revisión del abogado: <NombreEmpresa /> no firma solo y este contrato no se envía al cliente. Publique la plantilla, anule este contrato y genere uno nuevo.</p>}
                  {puede && !(contrato.pdf_ruta && contrato.pdf_estado === contrato.estado) && <GuardarCopiaContrato guardar={guardarCopiaContrato.bind(null, id)} />}
                </>
              ) : (
                <div className="archivo-pdf sin-copia">
                  <p className="ayuda">{errorContratoAuto ?? (puede ? 'Todavía no se generó.' : 'Lo genera el comercial del cliente o el administrador.')}</p>
                  {puede && <FormularioAccion accion={generarContrato.bind(null, id)} boton="Generar contrato" claseBoton="boton secundario boton-chico">{null}</FormularioAccion>}
                </div>
              )}
            </section>
          )}

          {envios.length > 0 && (
            <section className="tarjeta envios-wa-proforma" id="whatsapp">
              <div className="cabecera-comercial">
                <h2>Proforma por WhatsApp</h2>
                <Link className="enlace-imprimir-pdf" href={`/comercial/whatsapp?c=${envios[0]!.conversacion_id}`}>Abrir conversación →</Link>
              </div>
              <ol className="linea-envios-wa">
                {envios.map((x) => (
                  <li key={x.id}>
                    <div className="hito-envio-wa">
                      <time>{formatoHora(x.enviado_en)}</time>
                      <div>
                        <strong>Enviada a {x.contacto_nombre} · +{x.telefono}</strong>
                        <small>{x.enviado_por ? `Por ${x.enviado_por} · ` : ''}{x.modo === 'interactivo' ? 'mensaje con PDF y botones (ventana de 24 h abierta, sin costo)' : 'plantilla «proforma_reynales» (fuera de las 24 h)'}</small>
                        <small className={`estado-envio-wa ${x.estado ?? ''}`}>{ESTADO_MENSAJE[x.estado ?? ''] ?? 'Enviando…'}{x.estado === 'fallido' && x.error ? `: ${x.error}` : ''}</small>
                      </div>
                    </div>
                    {x.resultado && (
                      <div className={`hito-envio-wa respuesta ${x.resultado}`}>
                        <time>{formatoHora(x.respondido_en!)}</time>
                        <div>
                          <strong>{RESULTADO_RESPUESTA[x.resultado] ?? x.resultado}</strong>
                          <small>
                            {x.auto_estado === 'enviada' ? 'Respuesta automática enviada. ' : x.auto_estado === 'fallida' ? 'La respuesta automática no se pudo enviar: respóndale desde la bandeja. ' : x.auto_estado ? 'Respuesta automática en cola. ' : ''}
                            {x.tarea_id ? <>Tarea creada en <Link href="/comercial/tareas">Mis tareas</Link>.</> : ''}
                          </small>
                        </div>
                      </div>
                    )}
                  </li>
                ))}
              </ol>
            </section>
          )}

          <section className="tarjeta bloque-documentos" id="documentos">
            <div className="cabecera-comercial">
              <h2>Documentos</h2>
              {puede && ['borrador', 'pendiente_aprobacion', 'enviada', 'vencida', 'aprobada'].includes(e) && (
                <SubirDocumentoComercial pedido={id} carpeta={`cotizaciones/${id}`} tipos={TIPOS_CONSTANCIA} registrar={registrarDocumentoCotizacion} />
              )}
            </div>
            {lineas.filter((l) => l.ficha).length > 0 && (
              <p className="ayuda">Anexos de la proforma: {lineas.filter((l) => l.ficha).map((l) => `ficha ${l.ficha!.codigo} v${l.ficha!.version}${varios ? ` (${l.nombre})` : ''}`).join(', ')}.</p>
            )}
            {lineas.some((l) => !l.ficha) && <p className="ayuda">{varios ? `${lineas.filter((l) => !l.ficha).map((l) => l.nombre).join(', ')} sin ficha técnica: sale sin ese anexo.` : 'El producto no tiene ficha técnica: la proforma sale sin anexo.'}</p>}
            {e === 'aprobada' && contrato?.estado !== 'firmado' && !documentos.some((d) => d.tipo === 'contrato') && (
              <p className="ayuda">Falta el contrato firmado por el cliente: envíelo por WhatsApp para que firme desde su celular, o súbalo aquí como «Contrato» si lo firmó en papel.</p>
            )}
            {documentos.length === 0 && <p className="ayuda">Sin documentos. Suba aquí la constancia del cliente: proforma firmada, correo o captura de WhatsApp.</p>}
            <ul className="lista-documentos-comerciales">
              {documentos.map((d) => (
                <li key={d.id}>
                  <a href={`/pedidos/documento/${d.id}`} target="_blank" rel="noopener noreferrer">
                    <strong>{nombreTipoDocumento(d.tipo)}{d.descripcion ? ` · ${d.descripcion}` : ''}</strong>
                    <small>{d.mime === 'application/pdf' ? 'PDF' : 'Foto'} · {tamanoArchivo(d.bytes)} · {formatoHora(d.subido_en)}</small>
                    <small className="huella" title={`SHA-256 ${d.sha256}`}>Huella {d.sha256.slice(0, 12)}…</small>
                  </a>
                </li>
              ))}
            </ul>
          </section>
        </div>

        <aside className="columna-acciones-cot">
          {e === 'enviada' && puedeWa === true && (
            <section className="tarjeta acciones-cot enviar-wa-proforma" id="enviar-whatsapp">
              <h2>Enviar proforma por WhatsApp</h2>
              <EnviarProformaWhatsApp accion={enviarProformaWhatsApp.bind(null, id)} contactos={firmantesCliente} cliente={c.cliente?.razon_social ?? 'el cliente'}
                codigo={codigoCotizacion(c) ?? ''} resumen={`${dinero(total, c.moneda, 2)}, válida hasta el ${formatoFecha(c.vence_el)}`} entrega={entregaWa}
                archivo={nombreArchivoProforma(c)} hojas={1 + new Set(lineas.filter((l) => l.ficha).map((l) => l.ficha!.id)).size} />
            </section>
          )}
          {e === 'enviada' && puedeWa !== true && emitida && (
            <section className="tarjeta acciones-cot"><h2>Enviar por WhatsApp</h2><p className="ayuda">El envío desde el panel está en modo de prueba: por ahora solo envía el administrador.</p></section>
          )}
          {aprobadoPorWa && (
            <section className="tarjeta acciones-cot aprobo-wa">
              <div className="cabecera-comercial"><h2>El cliente aprobó</h2><span className="chip-whatsapp">Por WhatsApp</span></div>
              <div className="caja-aprobo-wa">
                <strong>{formatoHora(aprobadoPorWa.respondido_en!)} · {aprobadoPorWa.contacto_nombre} (+{aprobadoPorWa.telefono})</strong>
                <small>Pulsó «Acepto la proforma» en el mensaje enviado el {formatoHora(aprobadoPorWa.enviado_en)}. Registrada sola por el sistema; queda como constancia igual que un documento.</small>
              </div>
            </section>
          )}
          {contrato && esperaCliente && puede && (
            <section className="tarjeta acciones-cot enviar-wa-proforma" id="enviar-contrato">
              <h2>{enlaceVigente ? 'Contrato enviado para firmar' : 'Enviar el contrato para firmar'}</h2>
              {enlaceVigente && (
                <div className="caja-enlace-contrato">
                  <strong>{enlaceVigente.contacto_nombre} · +{enlaceVigente.telefono}</strong>
                  <small>Enviado {formatoHora(enlaceVigente.enviado_en)}{enlaceVigente.enviado_por ? ` por ${enlaceVigente.enviado_por}` : ''} · {ESTADO_MENSAJE[enlaceVigente.estado_mensaje ?? ''] ?? 'Enviando…'}</small>
                  <small>{enlaceVigente.abierto_en ? `Abrió el enlace ${formatoHora(enlaceVigente.abierto_en)}` : 'Todavía no lo abrió'} · vence {formatoHora(enlaceVigente.vence_en)}</small>
                </div>
              )}
              {puedeWa === true && conFacultades && contactos.length > 0 && firmantesCliente.length === 0
                ? <p className="ayuda">Ningún contacto de {c.cliente?.razon_social ?? 'el cliente'} está marcado «Puede firmar». Márquelo en <a href="/catalogos?pestana=clientes">Catálogos → Clientes</a>: el enlace del contrato solo se envía a quien puede firmar por el cliente.</p>
                : puedeWa === true
                ? (enlaceVigente
                  ? <details className="reenviar-contrato"><summary>Reenviar o enviar a otra persona</summary>
                    <EnviarContratoWhatsApp accion={enviarContratoWhatsApp.bind(null, id)} contactos={firmantesCliente} cliente={c.cliente?.razon_social ?? 'el cliente'}
                      numero={contrato.numero} archivo={nombreArchivoContrato(contrato.numero)} vence={venceEnlace} reenvio /></details>
                  : <EnviarContratoWhatsApp accion={enviarContratoWhatsApp.bind(null, id)} contactos={firmantesCliente} cliente={c.cliente?.razon_social ?? 'el cliente'}
                    numero={contrato.numero} archivo={nombreArchivoContrato(contrato.numero)} vence={venceEnlace} reenvio={false} />)
                : <p className="ayuda">El envío por WhatsApp desde el panel está en modo de prueba: por ahora solo envía el administrador.</p>}
            </section>
          )}
          {contrato && esperaCliente && puede && fotosPapel.length > 0 && (
            <section className="tarjeta acciones-cot respaldo-papel" id="foto-contrato">
              <h2>Respaldo: foto del contrato en papel</h2>
              <p className="ayuda">El cliente mandó {fotosPapel.length === 1 ? 'una foto' : `${fotosPapel.length} archivos`} por WhatsApp después del envío. Si es el contrato firmado, confírmelo: el sistema lee el QR para comprobar que es este contrato ({contrato.numero}).</p>
              <FotoContratoPapel fotos={fotosPapel} codigo={contrato.codigo} accion={confirmarFotoContrato.bind(null, id)} />
            </section>
          )}
          {puede && e === 'borrador' && (
            <section className="tarjeta acciones-cot">
              <h2>Emitir</h2>
              <p className="ayuda">Recibe su número, congela el tipo de cambio del día y empieza a correr la validez, que no pasa del último día de despacho.</p>
              {despachoAntes && (
                <p className="error-fechas-cot">El despacho {c.despacho_desde != null && c.despacho_desde < hoy ? `empieza el ${formatoFecha(c.despacho_desde)}` : `termina el ${formatoFecha(c.despacho_hasta)}`}, antes de hoy: no se puede emitir. <Link href={`/pedidos/cotizaciones/${id}/editar`}>Corrija las fechas</Link>.</p>
              )}
              {faltaTc ? (
                <p className="error-fechas-cot" role="alert">{MENSAJE_SIN_TC} <Link href="/tipo-cambio">Ver Tipo de cambio</Link>.</p>
              ) : bajoPiso && permisos.autorizaPrecios ? (
                <FormularioAccion accion={emitirCotizacion.bind(null, id)} boton="Emitir bajo el piso" claseBoton="boton boton-oro"
                  confirmar="Queda registrado que la emitió bajo el piso, con su nombre y el motivo. ¿Emitir?">
                  <p className="aviso-piso-emitir">{varios ? 'Bajo el piso' : 'El precio neto está bajo el piso'}: {textoBajo}.</p>
                  <label>Motivo<Req /><input name="motivo" required minLength={5} maxLength={300} placeholder="Ej. cliente nuevo, volumen, competencia…" /></label>
                </FormularioAccion>
              ) : (
                <>
                  {bajoPiso && <p className="ayuda">{varios ? `${bajo.map((l) => l.nombre).join(', ')} ${bajo.length === 1 ? 'queda' : 'quedan'}` : 'El precio queda'} bajo el piso: al emitir pasa a gerencia para su autorización.</p>}
                  {!permisos.autorizaPrecios && motivosGerencia.length > 0 && <p className="ayuda">Al emitir pasa a gerencia para su autorización: {motivosGerencia.join(' y ')}.</p>}
                  <FormularioAccion accion={emitirCotizacion.bind(null, id)} boton="Emitir proforma" confirmar="Al emitir, los datos quedan fijos. ¿Emitir?">{null}</FormularioAccion>
                </>
              )}
            </section>
          )}
          {e === 'pendiente_aprobacion' && permisos.autorizaPrecios && (
            <section className="tarjeta acciones-cot">
              <h2>Autorizar precio</h2>
              <FormularioAccion accion={autorizarCotizacion.bind(null, id, true)} boton="Autorizar y emitir">
                <label>Nota (opcional)<input name="nota" maxLength={300} placeholder="Ej. cliente de volumen; se acepta por esta vez" /></label>
              </FormularioAccion>
              <details className="ayuda-plegable">
                <summary>Devolver al comercial</summary>
                <FormularioAccion accion={autorizarCotizacion.bind(null, id, false)} boton="Devolver" claseBoton="boton secundario">
                  <label>Motivo<Req /><input name="nota" required maxLength={300} placeholder="Ej. subir a USD 380" /></label>
                </FormularioAccion>
              </details>
            </section>
          )}
          {e === 'pendiente_aprobacion' && !permisos.autorizaPrecios && (
            <section className="tarjeta acciones-cot"><h2>Espera a gerencia</h2><p className="ayuda">Gerencia o el administrador deben autorizar el precio. Mientras tanto no tiene número.</p></section>
          )}
          {puede && (e === 'enviada' || e === 'vencida') && (
            <section className="tarjeta acciones-cot">
              <h2>El cliente aprobó</h2>
              <p className="ayuda">{e === 'vencida' ? `Venció el ${formatoFecha(c.vence_el)}: si el cliente aprobó a tiempo, regístrelo con la fecha real.` : `Vence el ${formatoFecha(c.vence_el)}.`} Para aprobarla hace falta una constancia.</p>
              <FormularioAccion accion={aprobarCotizacion.bind(null, id)} boton="Marcar aprobada">
                <fieldset className="opciones-constancia">
                  <legend>Constancia<Req /></legend>
                  <label className="opcion-radio"><input type="radio" name="tipo" value="documento" defaultChecked={tieneConstancia} required />
                    Documento subido {tieneConstancia ? '(ya está en Documentos)' : '(súbalo primero en Documentos)'}</label>
                  <label className="opcion-radio"><input type="radio" name="tipo" value="telefono" defaultChecked={!tieneConstancia} />Aprobó por teléfono{exportacion && !tieneConstancia ? ' (en exportación, suba antes la captura del mensaje en Documentos)' : ''}</label>
                </fieldset>
                <div className="fecha-aprobacion-cot">
                  <label>Fecha en que aprobó<Req />
                    <input type="date" name="fecha" required defaultValue={e === 'vencida' ? '' : hoy} min={c.emitida_en ? diaLaPaz(c.emitida_en) : undefined} max={c.vence_el && c.vence_el < hoy ? c.vence_el : hoy} />
                  </label>
                  <label>Hora<input type="time" name="hora" defaultValue={horaLaPaz(new Date().toISOString())} /></label>
                </div>
                <small className="ayuda">La del correo, la firma o la llamada, no la de hoy. Entre la emisión ({c.emitida_en ? formatoFecha(diaLaPaz(c.emitida_en)) : '—'}) y la validez ({formatoFecha(c.vence_el)}). Si no es la fecha de hoy, hace falta la constancia subida en Documentos{tieneConstancia ? ' (ya está)' : ''}.</small>
                <label>Quién aprobó y por qué medio
                  <input name="nota" maxLength={300} placeholder="Ej. Juana Quispe por teléfono" />
                </label>
              </FormularioAccion>
            </section>
          )}
          {firmaReynalesPendiente && (
            yoFirmante ? (
              <section className="tarjeta acciones-cot firmar-representante">
                <h2>Firmar como representante</h2>
                <p className="ayuda">Firma por <NombreEmpresa />: {yoFirmante.nombre}, {yoFirmante.cargo} ({yoFirmante.rol}).</p>
                {!yoFirmante.tiene_firma || !yoFirmante.tiene_pin ? (
                  <p className="clave-aviso">Antes de firmar, {!yoFirmante.tiene_firma ? 'cargue la imagen de su firma' : ''}{!yoFirmante.tiene_firma && !yoFirmante.tiene_pin ? ' y ' : ''}{!yoFirmante.tiene_pin ? 'defina su PIN' : ''} en <Link href="/pedidos/cotizaciones/firmantes">Firmantes</Link>.</p>
                ) : yoFirmante.pin_seis === false ? (
                  <p className="clave-aviso">Su PIN es de 4 números: antes de firmar, cámbielo por uno de 6 en <Link href="/pedidos/cotizaciones/firmantes">Firmantes</Link> (use el de 4 como PIN actual).</p>
                ) : (
                  <FormularioAccion accion={firmarContrato.bind(null, id)} boton="Firmar con PIN" clase="fila-pin-firma">
                    <label>PIN<Req />
                      <input name="pin" type="password" inputMode="numeric" pattern="[0-9]{6}" maxLength={6} minLength={6} autoComplete="off" required placeholder="• • • • • •" />
                    </label>
                  </FormularioAccion>
                )}
                <small className="ayuda">PIN de 6 números · 3 intentos y se bloquea 15 minutos; si se repite, 1 hora y después 24 horas.</small>
              </section>
            ) : (
              <section className="tarjeta acciones-cot">
                <h2>Falta la firma de <NombreEmpresa /></h2>
                <p className="ayuda">La proforma no está toda a precio de lista: la firma el titular o el suplente con su PIN, desde esta ficha.</p>
              </section>
            )
          )}
          {contrato && permisos.esAdmin && contrato.estado !== 'firmado' && (
            <details className="tarjeta acciones-cot ayuda-plegable">
              <summary>Anular el contrato</summary>
              <p className="ayuda">Úselo si el contrato salió con un dato equivocado: se anula esta copia y al abrir la ficha se genera otra con los datos actuales.</p>
              <FormularioAccion accion={anularContrato.bind(null, id)} boton="Anular contrato" claseBoton="boton secundario" confirmar="El contrato queda anulado (su página de verificación lo dirá). ¿Continuar?">
                <label>Motivo<Req /><input name="motivo" required minLength={5} maxLength={200} placeholder="Ej. faltaba la dirección del cliente" /></label>
              </FormularioAccion>
            </details>
          )}
          {puede && e === 'aprobada' && !c.pedido_id && (
            <section className="tarjeta acciones-cot acciones-destacadas">
              <h2>{varios ? `Generar ${lineas.length} pedidos` : 'Generar el pedido'}</h2>
              <ul className="requisitos-pedido-cot">
                <li className="cumple"><span>✓ Aprobada por el cliente</span><small>{c.aprobada_en ? formatoHora(c.aprobada_en) : ''}</small></li>
                <li className={requisitos?.hay_contrato ? 'cumple' : 'falta'}><span>{requisitos?.hay_contrato ? '✓' : '✗'} Contrato firmado por ambas partes</span>
                  {!requisitos?.hay_contrato && <a href={esperaCliente ? '#enviar-contrato' : '#documentos'}>{esperaCliente ? 'Enviar para firmar' : 'Subir'}</a>}</li>
                {requisitos?.anticipo_exigido && (
                  <li className={requisitos.hay_anticipo ? 'cumple' : 'falta'}><span>{requisitos.hay_anticipo ? '✓' : '✗'} Comprobante del anticipo{requisitos.anticipo_pct != null ? ` (${Number(requisitos.anticipo_pct).toLocaleString('es-BO')} %)` : ''}</span>
                    {!requisitos.hay_anticipo && <a href="#documentos">Subir</a>}
                    {requisitos.anticipo_requerido != null && (
                      <small>Recibido {dinero(Number(requisitos.anticipo_recibido ?? 0), c.moneda, 2)} de {dinero(Number(requisitos.anticipo_requerido), c.moneda, 2)}</small>
                    )}</li>
                )}
                {requisitos?.exportacion === false && requisitos.modo === 'aviso' && (
                  <li className="cumple"><small>Pedido nacional: los requisitos solo avisan.</small></li>
                )}
              </ul>
              {anticipos.length > 0 && (
                <div className="anticipos-cot">
                  <ul className="lista-anticipos-cot">
                    {anticipos.map((a) => (
                      <li key={a.id}><span>{a.descripcion ?? 'Comprobante de anticipo'} · subido {formatoFecha(diaLaPaz(a.subido_en))}</span>
                        <strong>{a.anticipo_monto != null ? `${dinero(Number(a.anticipo_monto), c.moneda, 2)} · pagado el ${formatoFecha(a.anticipo_fecha!)}` : 'Sin monto: no cuenta todavía'}</strong></li>
                    ))}
                  </ul>
                  <details open={anticipos.some((a) => a.anticipo_monto == null)}>
                    <summary>Anotar monto y fecha del anticipo</summary>
                    <p className="mensaje-aviso">Es lo que informa Comercial con el comprobante: no es un cobro confirmado. El cobro lo registra y lo confirma Tesorería.</p>
                    <FormularioAccion accion={registrarAnticipo.bind(null, id)} boton="Guardar anticipo" clase="pros-form-linea">
                      <label>Comprobante<Req /><select name="documento" required defaultValue={anticipos.find((a) => a.anticipo_monto == null)?.id ?? anticipos[0]!.id}>
                        {anticipos.map((a) => <option key={a.id} value={a.id}>{a.descripcion ?? 'Comprobante'} · {formatoFecha(diaLaPaz(a.subido_en))}</option>)}
                      </select></label>
                      <label>Monto ({c.moneda === 'USD' ? 'US$' : 'Bs'})<Req /><input name="monto" inputMode="decimal" required autoComplete="off" /></label>
                      <label>Fecha de pago<Req /><input name="fecha" type="date" required max={hoy} /></label>
                    </FormularioAccion>
                  </details>
                </div>
              )}
              {pendientes.length > 0 && requisitos?.modo === 'bloqueo' ? (
                <div className="bloqueo-pedido-cot">
                  <p>No se genera hasta subir {pendientes.map((x) => NOMBRE_PENDIENTE[x]).join(' y ')} en Documentos (tipo «Contrato»{pendientes.includes('anticipo') ? ' y «Comprobante de anticipo»' : ''}).</p>
                  <button type="button" className="boton" disabled>Generar pedido · bloqueado</button>
                </div>
              ) : (
                <>
                  {pendientes.length > 0
                    ? <p className="aviso-pedido-cot">Falta {pendientes.map((x) => NOMBRE_PENDIENTE[x]).join(' y ')}. Puede generar el pedido igual; queda anotado quién lo generó con requisitos pendientes.</p>
                    : <p className="ayuda">{varios
                      ? `Crea ${lineas.length} pedidos, uno por producto, cada uno con sus toneladas, tolerancia y precio neto; los documentos quedan en el primero.`
                      : 'Crea el pedido con el cliente, producto, toneladas, entrega y precio neto de esta proforma, y le pasa los documentos.'}</p>}
                  <FormularioAccion accion={generarPedidoCotizacion.bind(null, id)} boton={`+ Generar ${varios ? `${lineas.length} pedidos` : 'pedido'}${pendientes.length > 0 ? ' igual' : ''}`}
                    confirmar={pendientes.length > 0 ? `Falta ${pendientes.map((x) => NOMBRE_PENDIENTE[x]).join(' y ')}. ¿Generar ${varios ? 'los pedidos' : 'el pedido'} igual?` : varios ? `Se crean ${lineas.length} pedidos, uno por producto. ¿Continuar?` : 'Se crea el pedido con estos datos. ¿Continuar?'}>{null}</FormularioAccion>
                </>
              )}
            </section>
          )}
          {puede && ['enviada', 'vencida', 'perdida'].includes(e) && !tieneSiguiente && (
            <section className="tarjeta acciones-cot">
              <h2>Nueva versión</h2>
              <p className="ayuda">Copia esta proforma como borrador con el mismo número{e === 'vencida' ? ', para reactivarla con la fecha y el tipo de cambio de hoy' : ''}. Al emitirla, esta queda reemplazada.</p>
              <FormularioAccion accion={nuevaVersionCotizacion.bind(null, id)} boton={`Crear versión ${c.version + 1}`} claseBoton="boton secundario">{null}</FormularioAccion>
            </section>
          )}
          {puede && ['borrador', 'pendiente_aprobacion', 'enviada', 'vencida'].includes(e) && (
            <details className="tarjeta acciones-cot ayuda-plegable">
              <summary>Marcar perdida</summary>
              <FormularioAccion accion={perderCotizacion.bind(null, id)} boton="Marcar perdida" claseBoton="boton peligro">
                <label>Motivo<Req />
                  <select name="motivo" required defaultValue={e === 'vencida' ? 'vencida' : ''}>
                    <option value="">Elija…</option>
                    {MOTIVOS_PERDIDA.map((m) => <option key={m.id} value={m.id}>{m.nombre}</option>)}
                  </select>
                </label>
                <label>Detalle<input name="detalle" maxLength={300} placeholder="Ej. competidor a USD 415" /></label>
              </FormularioAccion>
            </details>
          )}
          {e === 'aprobada' && permisos.autorizaPrecios && (
            <details className="tarjeta acciones-cot ayuda-plegable anular-cot">
              <summary>Anular cotización aprobada</summary>
              <p className="ayuda">Solo administración y gerencia. Para pruebas, errores de carga o si el cliente se retractó.</p>
              <AnularCotizacion accion={anularCotizacion.bind(null, id)} codigo={codigo ?? 'la cotización'} pedidosActivos={pedidosActivos} />
            </details>
          )}
          {(versiones ?? []).length > 1 && (
            <section className="tarjeta acciones-cot">
              <h2>Versiones</h2>
              <ul className="lista-versiones">
                {(versiones as { id: string; version: number; estado: Cotizacion['estado']; emitida_en: string | null; creado_en: string }[]).map((v) => (
                  <li key={v.id} className={v.id === id ? 'actual' : undefined}>
                    <Link href={`/pedidos/cotizaciones/${v.id}`}>v{v.version}</Link>
                    <span className={`etiqueta cot-${estadoVisible({ estado: v.estado, vence_el: v.id === id ? c.vence_el : null }, hoy)}`}>{ESTADOS_COTIZACION[v.estado]}</span>
                    <small>{formatoHora(v.emitida_en ?? v.creado_en)}</small>
                  </li>
                ))}
              </ul>
            </section>
          )}
        </aside>
      </div>
    </div>
    </>
  );
}

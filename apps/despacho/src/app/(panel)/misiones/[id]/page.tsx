import { avisoSinAcceso } from '@/componentes/AccesoPantalla';
import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import ChipPagoPedido, { AVISO_ANTICIPADO, leerPagosPedidos } from '@/componentes/ChipPagoPedido';
import { textoCausa, textoHoras } from '@/lib/bloqueos';
import { consultarPermisos } from '@/lib/permisosServidor';
import BarraEtapasCamion from '@/componentes/BarraEtapasCamion';
import { cargarEtapasCamion } from '@/lib/etapasCamionServidor';
import { registrarLlegadaFabrica, regularizarCamion } from '../../almacen/acciones';
import { cargarTiposTarifa, montoPorCamion, nombreTipoTarifa, TIPOS_BASE, unidadesPorTonelada } from '@/lib/tarifas';
import { notFound } from 'next/navigation';
import { ETAPAS, ETIQUETA_ETAPA, esInternacional, type Etapa } from '@reynales/shared';
import { crearClienteServidor } from '@/lib/supabase/server';
import { cargarCatalogosCamion } from '@/lib/catalogos';
import { SELECT_ASIGNACION_EN_VIVO } from '@/lib/consultas';
import { datosOError } from '@/lib/errores';
import {
  duracion, enlaceWhatsApp, enTransbordo, formatoHora, minutosSinSenal, textoEmergencia, TOLERANCIA_PESO,
  textoTelefono, diagnosticoTelefono, demoraActiva, textoDemora, type AsignacionEnVivo,
} from '@/lib/tipos';
import { calcularLlegada, detalleLlegada, distanciaKm, ETA_FIJA, FACTOR_CARRETERA, kmRecorridos, textoLlegada, type ParametrosEta } from '@reynales/shared';
import CamposCamion from '@/componentes/CamposCamion';
import CargaCamion from '@/componentes/CargaCamion';
import { cargarDisponibles } from '@/lib/inventarioServidor';
import { hoyBolivia } from '@/lib/reportes';
import InspeccionCamion from '@/componentes/InspeccionCamion';
import PruebaEntrega from '@/componentes/PruebaEntrega';
import ResponsableNovedad from '@/componentes/ResponsableNovedad';
import { cargarNovedadesMision } from '@/lib/novedadesServidor';
import { cargarPruebas } from '@/lib/entregaServidor';
import { cargarTransbordo } from '@/lib/transbordoServidor';
import { ConteoTransbordo, RecepcionTransbordo } from '@/componentes/TransbordoCamion';
import { NOVEDAD, textoCantidad, type Novedad } from '@/lib/entrega';
import { cargarInspecciones } from '@/lib/inspeccionServidor';
import { cantidadLote, nombrePresentacion, TOLERANCIA_LOTES_PCT, type LoteCamion } from '@/lib/lotes';
import SelectorProducto from '@/componentes/SelectorProducto';
import { cargarProductos } from '@/lib/productosServidor';
import { formatoBs, formatoUsd, textoTarifa } from '@/lib/costos';
import FormularioAccion from '@/componentes/FormularioAccion';
import { Req } from '@/componentes/Obligatorio';
import { formatoFecha as fechaDia, plural } from '@/lib/pedidos';
import IrACamion from '@/componentes/IrACamion';
import ExcepcionesCamion from '@/componentes/ExcepcionesCamion';
import SeguimientoCamion from '@/componentes/SeguimientoCamion';
import { aplicacionVerificada, type ContactoCamion, type ExcepcionCamion, type SeguimientoCamion as DatosSeguimiento } from '@/lib/seguimiento';
import AvisosChofer, { type AvisoChofer } from '@/componentes/AvisosChofer';
import InvitacionChofer from '@/componentes/InvitacionChofer';
import MapaMision from '@/componentes/MapaMision';
import { KM_FUERA_DE_RUTA, type RutaMision, type TramoRecorrido } from '@/lib/mapa-google';
import RefrescoEnVivo from '@/componentes/RefrescoEnVivo';
import BotonImprimir from '@/componentes/BotonImprimir';
import { empresaPublica } from '@/lib/empresa';
import { AVISO_SIN_PEDIDO } from '@/lib/exportaciones';
import BarraEtapas from '@/componentes/BarraEtapas';
import EnlaceCliente from '@/componentes/EnlaceCliente';
import SubirDocumento from '@/componentes/SubirDocumento';
import ListaDocumentos from '@/componentes/ListaDocumentos';
import IndicadorDocumentos from '@/componentes/IndicadorDocumentos';
import ExpedienteEnvio, { ResumenExpediente } from '@/componentes/ExpedienteEnvio';
import { CLAVES_DESPACHO, claveDe, documentosFaltantes, nombreDocumento, TIPO_DOCUMENTO, type DocumentoVigente, type ItemExpediente } from '@/lib/documentos';
import {
  agregarCamion, agregarTransbordo, anularEnlaceSeguimiento, generarPinEnlace, atenderEmergencia, cambiarEtapaManual, crearEnlaceSeguimiento, crearInvitacion,
  editarMision, editarTramo, fijarAjusteCosto, fijarCostoViaje, fijarToneladasDeclaradas, registrarDocumentoDespacho, registrarLlegadaDestino, registrarPasoFrontera,
  registrarRecepcionDespacho, cambiarCamion,
} from '../acciones';
import CambiarCamion from '@/componentes/CambiarCamion';
import FormularioRecepcion from '@/componentes/FormularioRecepcion';

import { EVENTOS_POR_CAMION, paginaEventos, TIPOS_ALERTA } from '@/lib/eventosMision';

const cifraEs = (v: unknown) => Math.round(Number(v)).toLocaleString('es-BO');
export const dynamic = 'force-dynamic';
/** Etapas en las que el camión está viajando (M3a: recepción en el transbordo). */
const EN_VIAJE: Etapa[] = ['cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera'];

interface Tramo {
  id: string;
  numero: number;
  lugar_inicio: string | null;
  ubicacion_id?: string | null;
  transportista_id: string | null;
  transportista: { razon_social: string } | null;
}

interface Evento {
  id: string;
  asignacion_id: string;
  tipo: string;
  etapa_nueva: Etapa | null;
  origen: string;
  ocurrido_en: string;
  hora_dispositivo: string | null;
  detalle: Record<string, unknown>;
  foto_ruta?: string | null;
}

/** ISO → «AAAA-MM-DDTHH:MM» en hora de Bolivia, para un campo datetime-local. */
const aFechaHoraBolivia = (iso: string | null) => (iso ? new Date(Date.parse(iso) - 4 * 3_600_000).toISOString().slice(0, 16) : '');

const nombreEtapa = (etapa: unknown) => (typeof etapa === 'string' ? ETIQUETA_ETAPA[etapa as Etapa] ?? etapa : '');

/** Convierte un evento en una frase que despacho entienda sin conocer el sistema. */
function describirEvento(e: Evento, chofer: string, entregaEnTransbordo = false): string {
  const d = e.detalle ?? {};
  const antes = d.etapa_anterior ? ` (antes: ${nombreEtapa(d.etapa_anterior)})` : '';
  if (e.tipo === 'incidencia' && d.motivo === 'diferencia_peso_transbordo') {
    const fab = Number(d.fabrica);
    const dec = d.declaradas === null || d.declaradas === undefined ? null : Number(d.declaradas);
    return dec === null
      ? `Alerta: el tramo ${String(d.tramo)} salió sin toneladas declaradas (en fábrica se pesaron ${fab} TN). Anótelas en cada camión del tramo.`
      : `Alerta: el tramo ${String(d.tramo)} salió con ${dec} TN declaradas y en fábrica se pesaron ${fab} TN (diferencia de ${(Math.abs(dec - fab) / fab * 100).toFixed(1)} %, más del 0,5 % permitido).`;
  }
  if (e.tipo === 'incidencia' && d.motivo === 'sin_documentos_transbordo') {
    const faltan = Array.isArray(d.faltan) ? (d.faltan as string[]).map((t) => TIPO_DOCUMENTO[t] ?? t).join(' y ') : 'documentos';
    return `Alerta: el camión salió hacia la frontera sin ${faltan}. Pida al operador del transbordo que los suba.`;
  }
  if (e.tipo === 'incidencia' && d.motivo === 'sin_documentos_carga') {
    const faltan = Array.isArray(d.faltan) ? (d.faltan as string[]).map((t) => TIPO_DOCUMENTO[t] ?? t).join(' y ') : 'documentos';
    return `Alerta: el camión salió de fábrica sin ${faltan} en el sistema. Súbalos en «Documentos».`;
  }
  if (e.tipo === 'nota' && d.motivo === 'camion_registrado_por_operador') {
    return `${String(d.operador ?? 'El operador')} (transbordo) registró este camión: ${String(d.toneladas)} TN declaradas, precinto ${String(d.precinto)}. Ya tiene código para la app.`;
  }
  if (e.tipo === 'nota' && d.motivo === 'documento_operador') {
    return `${String(d.operador ?? 'El operador')} (transbordo) subió el ${TIPO_DOCUMENTO[String(d.documento)] ?? String(d.documento)} N.º ${String(d.numero ?? '')}.`;
  }
  if (e.tipo === 'cambio_etapa' && e.etapa_nueva && d.motivo === 'recibido_en_transbordo') {
    const kg = d.kg_recibidos != null ? ` (${Math.round(Number(d.kg_recibidos)).toLocaleString('es-BO')} kg contados)` : '';
    if (d.origen_recepcion === 'despacho') return `Despacho registró la recepción en el transbordo${kg}: «Entregado en transbordo»${d.nota ? `. Nota: ${String(d.nota)}` : ''}.`;
    return `${String(d.operador ?? 'El operador')} (transbordo) confirmó que recibió la carga${kg}: «Entregado en transbordo»${d.nota ? `. Nota: ${String(d.nota)}` : ''}.`;
  }
  if (e.tipo === 'incidencia' && d.motivo === 'diferencia_transbordo' && d.diferencia_unidades != null) {
    const dif = Number(d.diferencia_unidades);
    return `Alerta: en el transbordo se contaron ${String(d.unidades_recibidas)} de ${String(d.unidades_esperadas)} unidades que salieron (${dif > 0 ? 'sobran' : 'faltan'} ${Math.abs(dif)}). Registró ${String(d.operador ?? 'el operador')}${d.nota ? `: ${String(d.nota)}` : ''}.`;
  }
  if (e.tipo === 'incidencia' && (d.motivo === 'precinto_transbordo' || d.motivo === 'precinto_entrega')) {
    const donde = d.motivo === 'precinto_transbordo' ? 'en el transbordo' : 'en la entrega al cliente';
    const estado = ({ no_coincide: 'no coincide con el colocado', roto: 'llegó roto o abierto', sin_precinto: 'no tenía precinto' } as Record<string, string>)[String(d.estado)] ?? String(d.estado);
    const esperados = Array.isArray(d.esperados) && d.esperados.length ? ` (se colocó ${(d.esperados as string[]).join(', ')})` : '';
    return `Alerta: ${donde} el precinto ${estado}${d.leido ? `: se lee «${String(d.leido)}»` : ''}${esperados}. Revise la carga.`;
  }
  if (e.tipo === 'nota' && d.motivo === 'bloqueo') {
    return `Despacho registró al camión como detenido en el bloqueo de ${String(d.lugar ?? '')} (${textoCausa(String(d.causa ?? ''))}): alarmas en pausa.`;
  }
  if (e.tipo === 'nota' && d.motivo === 'bloqueo_fin') {
    return `El camión salió del bloqueo de ${String(d.lugar ?? '')} después de ${textoHoras(Number(d.horas ?? 0))} detenido${d.nota ? ` (${String(d.nota)})` : ''}. Sus alarmas vuelven a funcionar.`;
  }
  if (e.tipo === 'nota' && d.motivo === 'cambio_chofer') {
    return `Despacho cambió el chofer (${String(d.choferes ?? '')}). Motivo: ${String(d.nota ?? '')}.`;
  }
  if (e.tipo === 'nota' && d.motivo === 'cambio_camion') {
    return `Despacho pasó la carga del camión ${String(d.placa_antes ?? '')} al ${String(d.placa_nueva ?? '')} (${String(d.choferes ?? '')}), precinto nuevo ${String(d.precinto_nuevo ?? '—')}. Motivo: ${String(d.nota ?? '')}.`;
  }
  if (e.tipo === 'nota' && d.motivo === 'llegada_transbordo') {
    return d.automatica ? 'El sistema detectó que el camión llegó al punto de transbordo.' : `${chofer} marcó «Llegué al transbordo» desde la app.`;
  }
  if (d.motivo === 'recepcion_conforme') return `${chofer} revisó el conteo del transbordo y marcó «Conforme».`;
  if (d.motivo === 'recepcion_no_conforme') return `Alerta: ${chofer} marcó «No conforme» con el conteo del transbordo: ${String(d.nota ?? '')}`;
  if (e.tipo === 'incidencia' && d.motivo === 'diferencia_transbordo') {
    const kgT = (v: unknown) => `${Math.round(Number(v)).toLocaleString('es-BO')} kg`;
    return `Alerta: en el transbordo se recibieron ${kgT(d.kg_recibidos)} de ${kgT(d.kg_esperados)} que salieron (${Number(d.diferencia_kg) > 0 ? '+' : ''}${kgT(d.diferencia_kg)}). Registró ${String(d.operador ?? 'el operador')}${d.nota ? `: ${String(d.nota)}` : ''}.`;
  }
  if (e.tipo === 'incidencia' && d.motivo === 'diferencia_carga_transbordo') {
    const kgT = (v: unknown) => `${Math.round(Number(v)).toLocaleString('es-BO')} kg`;
    return `Alerta: en el transbordo se cargaron ${kgT(d.kg_cargados)} en los camiones del tramo ${String(d.tramo)} y se habían recibido ${kgT(d.kg_recibidos)} (${Number(d.diferencia_kg) > 0 ? '+' : ''}${kgT(d.diferencia_kg)}). Revise los conteos con el operador.`;
  }
  if (e.tipo === 'nota' && d.motivo === 'llegada_destino') {
    return d.automatica
      ? 'El sistema detectó que el camión llegó a 2 km del destino.'
      : `Despacho anotó la llegada a destino${d.anterior ? ' (corrigió la detectada)' : ''}.`;
  }
  if (e.tipo === 'nota' && d.motivo === 'conteo_transbordo') {
    return `${String(d.operador ?? 'El operador')} (transbordo) contó la carga de este camión: ${Math.round(Number(d.kg)).toLocaleString('es-BO')} kg${d.unidades != null ? ` (${String(d.unidades)} unidades)` : ''}, precinto ${String(d.precinto ?? '—')}.`;
  }
  if (e.tipo === 'cambio_etapa' && e.etapa_nueva) {
    const etapa = entregaEnTransbordo && e.etapa_nueva === 'entregado' ? '«Entregado en transbordo»' : `«${nombreEtapa(e.etapa_nueva)}»`;
    if (e.origen === 'chofer') return `${chofer} marcó ${etapa} desde la app${antes}.`;
    if (e.origen === 'despacho') return `Despacho cambió la etapa a ${etapa}${antes}${d.nota ? `. Nota: ${String(d.nota)}` : ''}.`;
    if (d.motivo === 'salio_de_origen') return `El sistema detectó que el camión salió de fábrica: ${etapa}${antes}.`;
    if (d.motivo === 'cruce_sin_parada') return `El sistema detectó que el camión cruzó la frontera por ${String(d.frontera)} sin detenerse en la frontera${antes}.`;
    if (d.frontera) return `El sistema detectó ${etapa} en ${String(d.frontera)}${antes}.`;
    return `El sistema cambió la etapa a ${etapa}${antes}.`;
  }
  if (e.tipo === 'incidencia' && d.motivo === 'inicio_lejos_de_origen') {
    return `Alerta: al iniciar el viaje el teléfono estaba a ${String(d.km)} km de ${String(d.origen ?? 'la fábrica')}. Revise que el chofer esté en el camión y que el punto de la fábrica sea correcto.`;
  }
  if (e.tipo === 'incidencia' && d.motivo === 'desvio_ruta') {
    const km = d.km != null ? ` a ${Number(d.km).toLocaleString('es-BO')} km` : ' a más de 200 km';
    const base = d.base === 'ruta' ? `de la ruta aprobada${d.ruta ? ` «${String(d.ruta)}»` : ''}` : 'del recorrido habitual de los viajes anteriores';
    return `Alerta de desvío: el camión salió del corredor de ${String(d.corredor_km ?? 10)} km y está${km} ${base}. Llame al chofer para confirmar.`;
  }
  if (e.tipo === 'nota' && d.motivo === 'volvio_a_ruta') {
    return `El camión volvió a su ruta (estaba fuera desde ${formatoHora(typeof d.desde === 'string' ? d.desde : null)}).`;
  }
  if (e.tipo === 'incidencia' && d.motivo === 'demora_chofer') {
    const pausa = d.pausa === 'pausa' || d.pausa === 'renovada'
      ? ` La alerta de detenido queda en pausa hasta ${formatoHora(typeof d.pausa_hasta === 'string' ? d.pausa_hasta : null)}${d.pausa === 'renovada' ? ' (renovada; no se puede renovar otra vez)' : ''}.`
      : d.pausa === 'limite' ? ' Ya había renovado la pausa en esta parada: la alerta de detenido sigue activa.'
        : d.pausa === 'tarde' ? ' El aviso llegó con atraso (sin señal): no pausó la alerta.' : '';
    return `${chofer} avisó una demora desde la app: ${textoDemora(typeof d.causa === 'string' ? d.causa : null)}${d.nota ? ` («${String(d.nota)}»)` : ''}.${pausa}`;
  }
  if (e.tipo === 'incidencia' && d.motivo === 'detencion_larga') {
    return `Alerta: el camión lleva ${duracion(Number(d.minutos))} parado en el mismo lugar, fuera de una ubicación conocida (desde ${formatoHora(typeof d.desde === 'string' ? d.desde : null)}).`;
  }
  if (e.tipo === 'nota' && d.motivo === 'aduana') {
    const partes = [d.canal ? `canal ${String(d.canal)}` : null, typeof d.levante === 'string' ? `levante ${formatoHora(d.levante)}` : null,
      typeof d.salida === 'string' ? `salida ${formatoHora(d.salida)}` : null].filter(Boolean);
    return `Despacho registró la aduana en ${String(d.frontera ?? 'la frontera')}${partes.length ? `: ${partes.join(', ')}` : ''}.`;
  }
  if (e.tipo === 'incidencia' && d.motivo === 'canal_rojo') {
    return `Alerta: canal rojo en ${String(d.frontera ?? 'la frontera')} (revisión física de la carga). Puede demorar el cruce.`;
  }
  if (e.tipo === 'incidencia' && d.motivo === 'ubicacion_simulada') {
    return `Alerta: el teléfono envió ${String(d.cantidad ?? 'algunas')} ubicaciones simuladas (posible GPS falso). Se descartaron.`;
  }
  if (e.tipo === 'emergencia') {
    const donde = typeof d.lat === 'number' && typeof d.lon === 'number' ? ` Ubicación: ${d.lat.toFixed(5)}, ${d.lon.toFixed(5)}.` : ' Sin ubicación.';
    return `EMERGENCIA reportada por ${chofer} desde la app: ${textoEmergencia(d.motivo as string)}.${donde}`;
  }
  if (e.tipo === 'nota' && d.motivo === 'activacion') return `${chofer} activó el código en su teléfono (terminado en …${String(d.dispositivo ?? '')}).`;
  if (e.tipo === 'nota' && d.motivo === 'reactivacion') return `${chofer} volvió a activar el código en el mismo teléfono (por ejemplo, reinstaló la app).`;
  if (e.tipo === 'incidencia' && d.motivo === 'salto_ubicacion') {
    return `Alerta: el teléfono envió ${String(d.cantidad ?? 'algunas')} ubicaciones imposibles (saltos de más de 150 km/h). No se usaron para el mapa ni las etapas.`;
  }
  if (e.tipo === 'nota' && typeof d.accion === 'string' && d.accion.startsWith('lote_')) {
    const que = d.accion === 'lote_agregado' ? 'agregó' : d.accion === 'lote_corregido' ? 'corrigió' : 'quitó';
    const cantidad = cantidadLote({ presentacion: String(d.presentacion) as LoteCamion['presentacion'], unidades: d.unidades == null ? null : Number(d.unidades), kg: Number(d.kg) });
    const desde = d.inventario === true ? (d.accion === 'lote_quitado' ? ' (volvió al inventario)' : ' del inventario') : '';
    return `Despacho ${que} el lote ${String(d.lote)}${desde} (${nombrePresentacion(String(d.presentacion))}): ${cantidad}.`;
  }
  if (d.accion === 'inspeccion_aprobado') {
    return `Almacén aprobó la inspección del camión${d.carga_anterior ? ` (carga anterior: ${String(d.carga_anterior)})` : ''}. Puede cargar.`;
  }
  if (d.accion === 'inspeccion_rechazado') {
    const falla = Array.isArray(d.falla) && d.falla.length ? ` No cumple: ${(d.falla as string[]).join(', ')}.` : '';
    return `Almacén RECHAZÓ el camión: ${String(d.motivo_rechazo ?? '')}.${falla}`;
  }
  if (d.accion === 'carga_cerrada') {
    const varios = Array.isArray(d.precintos) && d.precintos.length > 1;
    return `Almacén cerró la carga con ${varios ? 'los precintos' : 'el precinto'} ${String(d.precinto)}${d.muestra ? ` y la muestra testigo ${String(d.muestra)}` : ''}.`;
  }
  if (d.accion === 'precinto_corregido') {
    const quitados = Array.isArray(d.quitados) && d.quitados.length ? ` Quedaron anulados: ${(d.quitados as string[]).join(', ')}.` : '';
    return `Se corrigió el cierre: precintos ${String(d.precinto_anterior ?? '—')} → ${String(d.precinto)}.${quitados}`;
  }
  if (d.accion === 'precinto_anulado') return `Almacén anuló el precinto ${String(d.precinto)}: ${String(d.nota ?? '')}. Su número ya no se puede usar.`;
  if (d.accion === 'identidad_verificada') return 'Almacén comprobó en puerta: la placa y el chofer coinciden con los asignados.';
  if (e.tipo === 'incidencia' && d.motivo === 'identidad_no_coincide') {
    return `Alerta: en puerta, la placa o el chofer no coinciden con los asignados: ${String(d.nota ?? '')}.`;
  }
  if (e.tipo === 'incidencia' && d.motivo === 'precinto_fuera_talonario') {
    const lista = Array.isArray(d.precintos) ? (d.precintos as string[]).join(', ') : '';
    return `Alerta: el precinto ${lista} no está en ningún talonario registrado.`;
  }
  if (e.tipo === 'incidencia' && d.motivo === 'sin_muestra_testigo') return 'Alerta: la carga se cerró sin muestra testigo.';
  if (e.tipo === 'incidencia' && d.motivo === 'sin_cuadrilla') return 'Alerta: la carga se cerró sin elegir la cuadrilla de estiba.';
  if (d.accion === 'relevo_cuadrilla') {
    return `Almacén anotó el relevo de cuadrilla: ${String(d.primera ?? '—')} cargó ${Number(d.sacos_primera ?? 0).toLocaleString('es-BO')} sacos y continuó ${String(d.cuadrilla)} (jefe ${String(d.jefe ?? '—')}).`;
  }
  if (d.accion === 'relevo_quitado') return `Almacén quitó el relevo de cuadrilla (${String(d.cuadrilla ?? '—')}).`;
  if (d.accion === 'cuadrilla_asignada') {
    return `Almacén anotó la cuadrilla de estiba: ${String(d.cuadrilla)} (jefe ${String(d.jefe ?? '—')})${d.anterior ? `, antes ${String(d.anterior)}` : ''}.`;
  }
  if (d.accion === 'sacos_contados') {
    const rotos = Number(d.rotos ?? 0) > 0 ? ` (${String(d.rotos)} rotos repuestos del lote ${String(d.lote_repuesto ?? '—')})` : '';
    return `Almacén contó ${cifraEs(d.contados)} sacos o big bags cargados${rotos}.`;
  }
  if (e.tipo === 'incidencia' && d.motivo === 'sacos_diferencia') {
    return `Alerta: se contaron ${cifraEs(d.contados)} sacos, pero los lotes del camión suman ${cifraEs(d.lotes)}.`;
  }
  if (e.tipo === 'incidencia' && d.motivo === 'tara_anomala') {
    const pct = Number(d.diferencia_pct);
    return `Alerta: la tara (${cifraEs(d.tara_kg)} kg) está ${String(Math.abs(pct)).replace('.', ',')} % ${pct > 0 ? 'por encima' : 'por debajo'} de la habitual de este camión (${cifraEs(d.habitual_kg)} kg, ${String(d.viajes)} viajes). Revise si lleva algo más o si cambió el semirremolque.`;
  }
  if (e.tipo === 'incidencia' && d.motivo === 'sobrepeso') {
    return `Alerta: el peso bruto (${cifraEs(d.bruto_kg)} kg) pasa el máximo del vehículo (${cifraEs(d.maximo_kg)} kg) por ${cifraEs(d.exceso_kg)} kg${d.dentro_tolerancia ? ', dentro de la tolerancia legal del 3 %' : ', fuera de la tolerancia legal del 3 %'}.`;
  }
  if (e.tipo === 'incidencia' && d.motivo === 'liberado_por_excepcion') {
    return `El administrador liberó el camión por excepción (sin inspección o sin carga cerrada): ${String(d.nota ?? '')}.`;
  }
  if (e.tipo === 'incidencia' && d.motivo === 'lote_no_liberado') {
    return `Alerta: se cargó el lote ${String(d.lote)} que está ${String(d.situacion ?? 'sin liberar')} (modo alerta).`;
  }
  if (e.tipo === 'incidencia' && d.motivo === 'salio_sin_inspeccion') {
    const faltan = Array.isArray(d.faltan) ? (d.faltan as string[]) : [];
    const que = faltan.includes('inspeccion') && faltan.includes('precinto') ? 'inspección aprobada ni carga cerrada con precinto'
      : faltan.includes('inspeccion') ? 'inspección aprobada' : 'carga cerrada con precinto';
    return `Alerta: el camión salió de fábrica sin ${que}.`;
  }
  if (d.accion === 'prueba_entrega') {
    const quien = d.origen_prueba === 'chofer' ? chofer : 'Logística';
    const cant = textoCantidad((d.presentacion as string | null) ?? null, (d.unidades as number | null) ?? null, Number(d.kg_recibidos));
    const nov = d.novedad && d.novedad !== 'sin_novedad' ? ` Novedad: ${NOVEDAD[d.novedad as Novedad] ?? String(d.novedad)}${d.nota ? ` (${String(d.nota)})` : ''}.` : '';
    return `${quien} ${d.corregida ? 'corrigió' : 'registró'} la prueba de entrega: recibió ${String(d.recibido_por)}, ${cant}.${nov}${d.sin_guia ? ' Sin guía firmada.' : ''}`;
  }
  if (e.tipo === 'incidencia' && d.motivo === 'entrega_con_novedad') {
    const falta = d.faltante_kg != null ? ` Faltan ${Number(d.faltante_kg).toLocaleString('es-BO')} kg.` : '';
    const nov = d.novedad && d.novedad !== 'sin_novedad' ? ` Novedad: ${NOVEDAD[d.novedad as Novedad] ?? String(d.novedad)}.` : '';
    return `Alerta: entrega con novedad.${falta}${nov}`;
  }
  if (e.tipo === 'nota') return `Nota${e.origen === 'despacho' ? ' de despacho' : ''}: ${String(d.nota ?? '')}`;
  const resto = Object.entries(d).map(([k, v]) => `${k}: ${String(v)}`).join(' · ');
  return `${e.tipo}${resto ? ` (${resto})` : ''}`;
}

export default async function PaginaDetalleMision({ params, searchParams }: {
  params: Promise<{ id: string }>; searchParams: Promise<{ transbordo?: string; camion?: string; eventos?: string; pag?: string }>;
}) {
  const { id } = await params;
  const sinAcceso = await avisoSinAcceso(`/misiones/${id}`);
  if (sinAcceso) return sinAcceso;
  const { transbordo: abrirTransbordo, camion: camionEnlace, eventos: verEventos, pag } = await searchParams;
  const supabase = await crearClienteServidor();

  const consultaMision = await supabase
    .from('misiones')
    .select(`id, codigo, etapa, factura, guia, dex, tipo_carga, producto_id, tonelaje_objetivo, telefono_coordinador, notas, entrega_comprometida, envio_id, destino_id,
             cliente:clientes(razon_social, pais, whatsapp), envio:programa_envios(estado, numero, camiones_necesarios, toneladas, pedido_id),
             origen:ubicaciones!misiones_origen_id_fkey(nombre),
             destino:ubicaciones!misiones_destino_id_fkey(nombre, pais, lat, lon)`)
    .eq('id', id)
    .maybeSingle();
  // Si la consulta falla (corte, permiso), se muestra la pantalla de error, no «la misión no existe».
  const mision = datosOError(consultaMision, 'la misión');
  if (!mision) notFound();

  const [consultaAsig, catalogos, consultaEnlace, consultaTramos, productos, consultaUbicaciones] = await Promise.all([
    supabase.from('asignaciones').select(SELECT_ASIGNACION_EN_VIVO).eq('mision_id', id).order('creado_en'),
    cargarCatalogosCamion(),
    supabase.from('enlaces_seguimiento').select('token, creado_en, visitas, ultima_visita, pin_creado_en')
      .eq('mision_id', id).eq('estado', 'activo').order('creado_en', { ascending: false }).limit(1).maybeSingle(),
    supabase.from('tramos').select('id, numero, lugar_inicio, ubicacion_id, transportista_id, transportista:transportistas(razon_social)')
      .eq('mision_id', id).order('numero'),
    cargarProductos(),
    // Puntos del catálogo para el transbordo («Cómo llegar» y aviso a 2 km en la app del chofer).
    supabase.from('ubicaciones').select('id, nombre, ciudad').eq('activo', true).not('punto', 'is', null).order('nombre'),
  ]);
  const asigData = datosOError(consultaAsig, 'los camiones de la misión');
  const enlaceData = datosOError(consultaEnlace, 'el enlace del cliente');
  const tramosData = datosOError(consultaTramos, 'los tramos');
  const ubicacionesData = datosOError(consultaUbicaciones, 'las ubicaciones');
  const ubicaciones = (ubicacionesData ?? []) as { id: string; nombre: string; ciudad: string | null }[];
  const documentosData = datosOError(await supabase.from('documentos')
    .select('id, tipo, etiqueta, numero, nombre_original, ruta_archivo, asignacion_id, tipo_mime, creado_en, operador:operadores_transbordo(nombre)')
    .eq('mision_id', id).is('reemplazado_por', null).order('creado_en', { ascending: false }), 'los documentos');
  const tramos = (tramosData ?? []) as unknown as Tramo[];
  const ultimoTramo = Math.max(1, ...tramos.map((t) => t.numero));
  const enlaceCliente = (enlaceData ?? null) as { token: string; creado_en: string; visitas: number; ultima_visita: string | null; pin_creado_en?: string | null } | null;
  const asignaciones = (asigData ?? []) as unknown as AsignacionEnVivo[];
  const ids = asignaciones.map((a) => a.id);
  // Barra de etapas de cada camión (del pedido al transportista a la entrega); vacía si la migración aún no está.
  const etapasDe = await cargarEtapasCamion(supabase, ids);
  const tramoDe = (asigId: string) => asignaciones.find((a) => a.id === asigId)?.tramo ?? 1;
  // Un camión de un tramo intermedio «entrega» en el transbordo, no en el destino.
  const intermedio = (asigId: string) => tramoDe(asigId) < ultimoTramo;
  const transbordoEnCurso = enTransbordo(asignaciones, ultimoTramo);

  // Invitación más reciente (no anulada) de cada camión, para mostrarla al recargar la página.
  const invitacionesData = ids.length
    ? datosOError(await supabase.from('invitaciones_chofer').select('asignacion_id, codigo, vence_en, usado_en, creado_en')
        .in('asignacion_id', ids).eq('revocada', false).order('creado_en', { ascending: false }), 'las invitaciones')
    : [];
  const invitacionDe = (asigId: string) =>
    ((invitacionesData ?? []) as { asignacion_id: string; codigo: string; vence_en: string; usado_en: string | null }[])
      .find((i) => i.asignacion_id === asigId) ?? null;

  // Eventos de cada camión por separado: los últimos, el total, su última alerta y todos sus cambios de etapa (para el PDF).
  const eventosDe = (asigId: string, conTotal = false) => supabase.from('eventos')
    .select('id, asignacion_id, tipo, etapa_nueva, origen, ocurrido_en, hora_dispositivo, detalle, foto_ruta', conTotal ? { count: 'exact' } : undefined)
    .eq('asignacion_id', asigId).order('ocurrido_en', { ascending: false }).order('creado_en', { ascending: false }).order('id');
  const eventosCamion = await Promise.all(ids.map(async (asigId) => {
    const [ultimos, alerta, etapas] = await Promise.all([
      eventosDe(asigId, true).limit(EVENTOS_POR_CAMION),
      eventosDe(asigId).in('tipo', TIPOS_ALERTA).limit(1),
      eventosDe(asigId).eq('tipo', 'cambio_etapa').limit(200),
    ]);
    const que = 'el historial de eventos';
    const lista = datosOError(ultimos, que) as Evento[];
    return {
      asignacion_id: asigId, ultimos: lista, total: ultimos.count ?? lista.length,
      alerta: ((datosOError(alerta, que) as Evento[])[0]) ?? null, etapas: datosOError(etapas, que) as Evento[],
    };
  }));
  // Historial completo de un camión, por páginas (enlace «Ver los N eventos»).
  const delHistorial = eventosCamion.find((x) => x.asignacion_id === verEventos);
  const pagHistorial = delHistorial ? paginaEventos(pag, delHistorial.total) : null;
  const historial = delHistorial && pagHistorial ? {
    asignacion: delHistorial.asignacion_id, ...pagHistorial,
    eventos: datosOError(await eventosDe(delHistorial.asignacion_id).range(pagHistorial.desde, pagHistorial.hasta), 'el historial de eventos') as Evento[],
  } : null;
  const eventos = [...eventosCamion.flatMap((x) => x.ultimos), ...(historial?.eventos ?? [])];
  // Avisos de despacho a la app del chofer (entrega A4), también camión por camión.
  const avisos = (await Promise.all(ids.map(async (asigId) => datosOError(
    await supabase.from('avisos_chofer').select('id, asignacion_id, texto, origen, creado_en, recibido_en, entendido_en')
      .eq('asignacion_id', asigId).order('creado_en', { ascending: false }).limit(50), 'los avisos al chofer') as AvisoChofer[]))).flat();
  // Fotos de los avisos de demora (solo las que ya llegaron y no vencieron), firmadas por 30 min.
  const rutasDemora = eventos.filter((e) => e.foto_ruta && e.detalle?.foto_subida === true && !e.detalle?.foto_borrada_en).map((e) => e.foto_ruta!);
  const fotoDemora = new Map<string, string>();
  if (rutasDemora.length) {
    const { data: firmadas } = await supabase.storage.from('documentos').createSignedUrls(rutasDemora, 60 * 30);
    for (const f of firmadas ?? []) if (f.path && f.signedUrl) fotoDemora.set(f.path, f.signedUrl);
  }

  // Carga de los camiones del tramo 1: balanza y lotes. Solo administrador y logística los editan.
  const idsFabrica = asignaciones.filter((a) => (a.tramo ?? 1) === 1).map((a) => a.id);
  const [{ data: lotesData }, { data: balanzaData }, { data: permisos }, { data: tolData }, etaRes] = await Promise.all([
    idsFabrica.length
      ? supabase.from('cargas_lote').select('id, asignacion_id, producto_id, lote, fecha_produccion, presentacion, unidades, kg, lote_producido_id, producto:productos(nombre)')
          .in('asignacion_id', idsFabrica).order('creado_en')
      : Promise.resolve({ data: [] }),
    idsFabrica.length
      ? supabase.from('asignaciones').select('id, ticket_balanza, peso_bruto_kg, tara_kg').in('id', idsFabrica)
      : Promise.resolve({ data: [] }),
    consultarPermisos(supabase),
    supabase.from('configuracion').select('valor').eq('clave', 'lotes_tolerancia_pct').maybeSingle(),
    // Entrega 6: velocidad real y espera en frontera hacia este destino (fijas si falta la migración).
    supabase.rpc('parametros_eta', { p_destino: mision.destino_id }),
  ]);
  const eta: ParametrosEta = (!etaRes.error && (etaRes.data as ParametrosEta | null)) || ETA_FIJA;
  const lotesDe = (asigId: string) => ((lotesData ?? []) as unknown as LoteCamion[]).filter((l) => l.asignacion_id === asigId);
  const balanzaDe = (asigId: string) =>
    ((balanzaData ?? []) as { id: string; ticket_balanza: string | null; peso_bruto_kg: number | null; tara_kg: number | null }[])
      .find((b) => b.id === asigId) ?? { ticket_balanza: null, peso_bruto_kg: null, tara_kg: null };
  const editaCarga = permisos.registraCarga;
  const { inspecciones, cierres, obligatoria } = await cargarInspecciones(supabase, idsFabrica);
  // B3: lotes con saldo del producto de la misión, para cargar desde el inventario.
  const enFabrica = asignaciones.find((a) => (a.tramo ?? 1) === 1 && a.etapa === 'programado');
  const inventario = editaCarga && enFabrica
    ? { ...(await cargarDisponibles(supabase, mision.producto_id ?? null, enFabrica.id)), hoy: hoyBolivia() }
    : undefined;
  // Prueba de entrega de los camiones del último tramo (null si la base aún no la tiene).
  const idsFinales = asignaciones.filter((a) => !intermedio(a.id) && a.etapa === 'entregado').map((a) => a.id);
  // Conteo en el transbordo: recepción (tramos intermedios) y conteo con lotes (tramos 2 y 3).
  const idsTransbordo = ultimoTramo > 1 ? asignaciones.filter((a) => a.etapa !== 'cancelado').map((a) => a.id) : [];
  const [pruebas, { data: tolEntregaData }, transbordo, { data: tolTransbordoData }, novedades] = await Promise.all([
    cargarPruebas(supabase, idsFinales),
    supabase.from('configuracion').select('valor').eq('clave', 'entrega_tolerancia_pct').maybeSingle(),
    cargarTransbordo(supabase, idsTransbordo),
    supabase.from('configuracion').select('valor').eq('clave', 'transbordo_tolerancia_granel_pct').maybeSingle(),
    // R3a: quién responde por cada novedad de entrega o de transbordo.
    cargarNovedadesMision(supabase, id, asignaciones.filter((a) => a.etapa === 'entregado').map((a) => a.id)),
  ]);
  // M3a (LOG-1): llegada del camión al transbordo (la marca el chofer o el GPS). Sin la migración, no se muestra.
  const idsIntermedios = asignaciones.filter((a) => intermedio(a.id) && a.etapa !== 'cancelado').map((a) => a.id);
  const { data: llegTransData } = idsIntermedios.length
    ? await supabase.from('asignaciones').select('id, llegada_transbordo').in('id', idsIntermedios)
    : { data: [] };
  const llegadaTransbordo = new Map(((llegTransData ?? []) as { id: string; llegada_transbordo: string | null }[]).map((x) => [x.id, x.llegada_transbordo]));
  // M3c: bloqueo de ruta en el que está detenido cada camión. Sin la migración, no se muestra.
  const { data: bloqData } = ids.length
    ? await supabase.from('asignaciones').select('id, bloqueo:bloqueos ( id, lugar, causa, inicio )').in('id', ids).not('bloqueo_id', 'is', null)
    : { data: [] };
  const bloqueoDe = new Map(((bloqData ?? []) as unknown as { id: string; bloqueo: { lugar: string; causa: string; inicio: string } | null }[])
    .filter((x) => x.bloqueo).map((x) => [x.id, x.bloqueo!]));
  // F0-B: situación, responsable y contactos de los camiones en viaje. Sin la migración, la sección no se muestra.
  const conSeguimiento = asignaciones.some((a) => EN_VIAJE.includes(a.etapa));
  const vacio = Promise.resolve({ data: [] as unknown[] });
  const conExcepciones = conSeguimiento || asignaciones.some((a) => a.etapa === 'programado');
  const [{ data: segData }, { data: contData }, { data: respData }, { data: ajustesSeg }, { data: excData, error: errorExc }] = await Promise.all([
    conSeguimiento ? supabase.rpc('seguimiento_camiones', { p_mision: id }) : vacio,
    conSeguimiento ? supabase.rpc('seguimiento_contactos_mision', { p_mision: id }) : vacio,
    conSeguimiento && permisos.editaOperacion ? supabase.rpc('seguimiento_responsables') : vacio,
    supabase.from('configuracion').select('clave, valor').in('clave', ['seguimiento_verificar_h', 'seguimiento_app_antes']),
    conExcepciones ? supabase.rpc('seguimiento_excepciones_mision', { p_mision: id }) : Promise.resolve({ data: [] as unknown[], error: null }),
  ]);
  const seguimientoDe = new Map(((segData ?? []) as DatosSeguimiento[]).map((s) => [s.asignacion_id, s]));
  const contactosCamion = (contData ?? []) as ContactoCamion[];
  const responsables = (respData ?? []) as { id: string; nombre: string }[];
  const ajusteSeg = new Map(((ajustesSeg ?? []) as { clave: string; valor: unknown }[]).map((x) => [x.clave, x.valor]));
  const horasVerificacion = Number(ajusteSeg.get('seguimiento_verificar_h')) || 2;
  const excepciones = (excData ?? []) as ExcepcionCamion[];
  const verificaAppAntes = !errorExc && ajusteSeg.get('seguimiento_app_antes') === true;
  // Llegada a destino (entrega 3 de la ola 2). Si la base aún no la tiene, no se muestra.
  const { data: llegadasData, error: errorLlegadas } = ids.length
    ? await supabase.from('asignaciones').select('id, llegada_destino').in('id', ids)
    : { data: [], error: null };
  const llegadaDestino = new Map(((llegadasData ?? []) as { id: string; llegada_destino: string | null }[]).map((x) => [x.id, x.llegada_destino]));
  const conLlegadaDestino = !errorLlegadas;
  // Aduana por paso de frontera (entrega 5 de la ola 2). Si la base aún no la tiene, no se muestra.
  type Paso = { asignacion_id: string; frontera_id: string; canal: string | null; numero_declaracion: string | null; agente: string | null;
    llegada_en: string | null; canal_en: string | null; levante_en: string | null; salida_en: string | null; notas: string | null; frontera: { nombre: string } | null };
  const [{ data: pasosData, error: errorPasos }, { data: fronterasData }] = await Promise.all([
    ids.length
      ? supabase.from('pasos_frontera').select('asignacion_id, frontera_id, canal, numero_declaracion, agente, llegada_en, canal_en, levante_en, salida_en, notas, frontera:ubicaciones(nombre)').in('asignacion_id', ids).order('creado_en')
      : Promise.resolve({ data: [], error: null }),
    supabase.from('ubicaciones').select('id, nombre').eq('tipo', 'frontera').eq('activo', true).order('nombre'),
  ]);
  const conAduana = !errorPasos;
  const pasosDe = (asigId: string) => ((pasosData ?? []) as unknown as Paso[]).filter((p) => p.asignacion_id === asigId);
  const fronteras = (fronterasData ?? []) as { id: string; nombre: string }[];
  const cruzaFrontera = (a: AsignacionEnVivo) =>
    a.etapa !== 'programado' && a.etapa !== 'cancelado' && (pasosDe(a.id).length > 0 || (esInternacional(m.destino?.pais) && !intermedio(a.id)));
  const toleranciaEntrega = Number((tolEntregaData as { valor: unknown } | null)?.valor ?? 0.5) || 0.5;
  const toleranciaTransbordo = tolTransbordoData ? Number((tolTransbordoData as { valor: unknown }).valor) || toleranciaEntrega : toleranciaEntrega;
  // Reportes R6: tarifa de la solicitud y ajuste del costo del flete (solo administrador y logística; tolerante sin la migración).
  type CostoCamion = { tarifa: number | null; tarifa_tipo: string | null; moneda: 'BOB' | 'USD' | null; estado: string | null };
  type AjusteCamion = { asignacion_id: string; monto: number; moneda: 'BOB' | 'USD'; motivo: string };
  type DirectoCamion = { asignacion_id: string; tarifa: number; tarifa_tipo: string; moneda: 'BOB' | 'USD' };
  const [{ data: solicitudesData }, { data: ajustesData, error: errorAjustes }, { data: tcData }, { data: directosData, error: errorDirectos }] = permisos.editaOperacion && ids.length
    ? await Promise.all([
        supabase.from('asignaciones').select('id, solicitud:solicitudes_camiones(tarifa, tarifa_tipo, moneda, estado)').in('id', ids),
        supabase.from('costos_ajuste').select('asignacion_id, monto, moneda, motivo').in('asignacion_id', ids),
        supabase.rpc('tipo_cambio_usd'),
        // R7a: costo directo del camión (si la migración aún no está, no se muestra).
        supabase.from('costos_viaje').select('asignacion_id, tarifa, tarifa_tipo, moneda').in('asignacion_id', ids),
      ])
    : [{ data: [] }, { data: [], error: { message: 'sin permiso' } }, { data: null }, { data: [], error: { message: 'sin permiso' } }];
  const tiposTarifa = permisos.editaOperacion && ids.length ? await cargarTiposTarifa(supabase) : TIPOS_BASE;
  const conCostos = permisos.editaOperacion && !errorAjustes;
  const conCostoDirecto = conCostos && !errorDirectos;
  const tipoCambio = Number(tcData ?? 6.96) || 6.96;
  const directoDe = (asigId: string) => ((directosData ?? []) as DirectoCamion[]).find((x) => x.asignacion_id === asigId) ?? null;
  const solicitudDe = (asigId: string) => {
    const fila = ((solicitudesData ?? []) as unknown as { id: string; solicitud: CostoCamion | CostoCamion[] | null }[]).find((x) => x.id === asigId);
    const s = Array.isArray(fila?.solicitud) ? fila.solicitud[0] ?? null : fila?.solicitud ?? null;
    return s && s.estado === 'confirmado' && s.tarifa !== null ? s : null;
  };
  /** Tarifa que vale para el camión: el costo directo manda sobre la solicitud. */
  const tarifaDe = (asigId: string): (CostoCamion & { origen: 'directo' | 'solicitud' }) | null => {
    const d = directoDe(asigId);
    if (d) return { tarifa: Number(d.tarifa), tarifa_tipo: d.tarifa_tipo, moneda: d.moneda, estado: 'confirmado', origen: 'directo' };
    const s = solicitudDe(asigId);
    return s ? { ...s, origen: 'solicitud' } : null;
  };
  const ajusteDe = (asigId: string) => ((ajustesData ?? []) as AjusteCamion[]).find((x) => x.asignacion_id === asigId) ?? null;
  /** Monto de la tarifa en su moneda (null si falta el peso en una tarifa por tonelada). */
  const montoTarifa = (a: AsignacionEnVivo) => {
    const t = tarifaDe(a.id);
    if (!t || t.tarifa === null) return null;
    const tn = a.toneladas_cargadas ?? a.toneladas_declaradas ?? null;
    return montoPorCamion(Number(t.tarifa), t.tarifa_tipo, tn == null ? null : Number(tn), tiposTarifa);
  };
  const enBs = (monto: number, moneda: string | null) => monto * (moneda === 'USD' ? tipoCambio : 1);
  const enUsd = (monto: number, moneda: string | null) => (moneda === 'USD' ? monto : monto / tipoCambio);
  // Lo que salió con cada camión: lotes (una sola presentación) o balanza; en tramos 2 y 3, lo declarado.
  const salidaDe = (a: AsignacionEnVivo): { presentacion: string | null; unidades: number | null; kg: number | null } => {
    if ((a.tramo ?? 1) > 1) {
      const conteo = transbordo?.conteos.get(a.id);
      if (conteo) return { presentacion: conteo.presentacion, unidades: conteo.unidades, kg: Number(conteo.kg) };
      return { presentacion: null, unidades: null, kg: a.toneladas_declaradas != null ? Number(a.toneladas_declaradas) * 1000 : null };
    }
    const lotes = lotesDe(a.id);
    const presentaciones = [...new Set(lotes.map((l) => l.presentacion))];
    if (lotes.length && presentaciones.length === 1) {
      return {
        presentacion: presentaciones[0] as string, kg: lotes.reduce((t, l) => t + Number(l.kg), 0),
        unidades: presentaciones[0] === 'granel' ? null : lotes.reduce((t, l) => t + (l.unidades ?? 0), 0),
      };
    }
    if (lotes.length) return { presentacion: null, unidades: null, kg: lotes.reduce((t, l) => t + Number(l.kg), 0) };
    return { presentacion: null, unidades: null, kg: a.toneladas_cargadas != null ? Number(a.toneladas_cargadas) * 1000 : null };
  };
  const toleranciaLotes = Number((tolData as { valor: unknown } | null)?.valor ?? TOLERANCIA_LOTES_PCT) || TOLERANCIA_LOTES_PCT;

  // Recorrido completo (simplificado) de cada camión con señal: una línea por camión.
  const conSenal = asignaciones.filter((a) => a.ultima_senal);
  const recorridos = await Promise.all(
    conSenal.map(async (a) => {
      const { data } = await supabase.rpc('recorrido_simplificado', { p_asignacion: a.id, p_tolerancia_m: 25 });
      return ((data ?? []) as { lat: number; lon: number }[]).map((p) => [p.lat, p.lon] as [number, number]);
    }),
  );
  const recorridoDe = (asigId: string) => recorridos[conSenal.findIndex((a) => a.id === asigId)] ?? [];
  // Para el mapa: el mismo recorrido en tramos (sobre la ruta aprobada, GPS o sin señal punteado).
  // Si la función aún no existe en la base, queda null y el mapa usa la línea de siempre.
  const tramosMapa = await Promise.all(
    conSenal.map(async (a) => {
      const { data, error } = await supabase.rpc('recorrido_por_tramos', { p_asignacion: a.id, p_tolerancia_m: 25 });
      return error ? null : ((data ?? []) as TramoRecorrido[]);
    }),
  );

  // M2: ruta aprobada de cada camión y su avance (vacío si aún no se aplicó la migración o no hay ruta).
  const { data: rutaMisionData } = await supabase.rpc('ruta_mision', { p_mision: id });
  const rutaMision = (rutaMisionData ?? { rutas: [], avance: [] }) as RutaMision;
  const avanceDe = (asigId: string) => rutaMision.avance.find((x) => x.asignacion_id === asigId);
  const rutaPorId = (rutaId: string | null | undefined) => rutaMision.rutas.find((r) => r.id === rutaId);

  // Primera vez que algún camión alcanzó cada etapa (para la barra de avance).
  const { data: hitosData } = ids.length
    ? await supabase.from('eventos').select('asignacion_id, etapa_nueva, ocurrido_en')
        .in('asignacion_id', ids).eq('tipo', 'cambio_etapa').order('ocurrido_en', { ascending: true }).limit(500)
    : { data: [] };
  const horasEtapa: Partial<Record<Etapa, string>> = {};
  for (const h of (hitosData ?? []) as { asignacion_id: string; etapa_nueva: Etapa | null; ocurrido_en: string }[]) {
    if (h.etapa_nueva === 'entregado' && intermedio(h.asignacion_id)) continue; // la entrega en transbordo no es un hito
    if (h.etapa_nueva && !horasEtapa[h.etapa_nueva]) horasEtapa[h.etapa_nueva] = h.ocurrido_en;
  }

  const m = mision as unknown as {
    codigo: string; etapa: Etapa; factura: string | null; guia: string | null; dex: string | null;
    tipo_carga: string | null; producto_id: string | null; tonelaje_objetivo: number | null; telefono_coordinador: string | null; notas: string | null;
    entrega_comprometida: string | null; envio_id: string | null;
    envio: { estado: string; numero: number; camiones_necesarios: number | null; toneladas: number; pedido_id: string } | null;
    cliente: { razon_social: string; pais: string; whatsapp: string | null } | null; origen: { nombre: string } | null; destino: { nombre: string; pais: string; lat: number; lon: number } | null;
  };
  const puntoDestino: [number, number] | null = m.destino ? [m.destino.lat, m.destino.lon] : null;
  const placaDe = (asigId: string) => asignaciones.find((a) => a.id === asigId)?.vehiculo?.placa ?? '';
  const choferDe = (asigId: string) => asignaciones.find((a) => a.id === asigId)?.conductor?.nombre ?? 'El chofer';

  const documentos: DocumentoVigente[] = ((documentosData ?? []) as unknown as {
    id: string; tipo: string; etiqueta: string | null; numero: string | null; nombre_original: string | null; ruta_archivo: string;
    asignacion_id: string | null; tipo_mime: string | null; creado_en: string; operador: { nombre: string } | null;
  }[]).map((d) => ({
    id: d.id, tipo: d.tipo, etiqueta: d.etiqueta, numero: d.numero, nombre: d.nombre_original, ruta: d.ruta_archivo, asignacion_id: d.asignacion_id,
    placa: d.asignacion_id ? placaDe(d.asignacion_id) || null : null, tipo_mime: d.tipo_mime, creado_en: d.creado_en,
    subido_por: d.operador ? `${d.operador.nombre} (transbordo)` : null,
  }));
  const filaEvento = (e: Evento, soloPdf = false) => (
    <tr
      key={e.id}
      className={[
        e.tipo === 'emergencia' || e.tipo === 'incidencia' ? 'evento-alerta' : '',
        // El PDF puede llegar al cliente: no lleva alertas internas, activaciones ni emergencias.
        e.tipo === 'cambio_etapa' ? '' : 'no-imprimir',
        soloPdf ? 'solo-pdf' : '',
      ].filter(Boolean).join(' ') || undefined}
    >
      <td style={{ whiteSpace: 'nowrap' }}>{formatoHora(e.ocurrido_en)}</td>
      <td>
        {describirEvento(e, choferDe(e.asignacion_id), intermedio(e.asignacion_id))}
        {e.foto_ruta && fotoDemora.get(e.foto_ruta) && (
          <> <a href={fotoDemora.get(e.foto_ruta)} target="_blank" rel="noreferrer">Ver foto</a></>
        )}
        {e.foto_ruta && e.detalle?.foto_borrada_en != null && (
          <span className="ayuda" style={{ display: 'block', margin: 0 }}>La foto se borró al cumplir el plazo de conservación.</span>
        )}
        {e.detalle?.hora_ajustada === true && e.hora_dispositivo && (
          <span className="ayuda" style={{ display: 'block', margin: 0 }}>
            Hora informada por el teléfono: {formatoHora(e.hora_dispositivo)} (anterior al paso previo; se ordenó después de él).
          </span>
        )}
      </td>
    </tr>
  );
  // Expediente según los requisitos del destino y del cliente (null si la base aún no lo tiene).
  const { data: expedienteData, error: errorExpediente } = await supabase.rpc('expediente_mision', { p_mision: id });
  const expediente = errorExpediente ? null : ((expedienteData ?? []) as ItemExpediente[]);
  const faltanDelCamion = (asigId: string): string[] => expediente
    ? expediente.filter((e) => e.momento === 'salida_transbordo' && e.asignacion_id === asigId && !e.tiene).map((e) => e.documento)
    : documentosFaltantes(documentos, asigId);
  // Últimas aperturas de documentos de esta misión (quién y cuándo).
  const { data: accesosData } = await supabase.from('descargas_documentos')
    .select('id, descargado_en, usuario_id, operador:operadores_transbordo(nombre), documento:documentos!inner(tipo, etiqueta, numero, mision_id)')
    .eq('documento.mision_id', id).not('usuario_id', 'is', null)
    .order('descargado_en', { ascending: false }).limit(20);
  const accesos = (accesosData ?? []) as unknown as {
    id: string; descargado_en: string; usuario_id: string | null; operador: { nombre: string } | null;
    documento: { tipo: string; etiqueta: string | null; numero: string | null };
  }[];
  const idsPersonal = [...new Set(accesos.filter((a) => !a.operador && a.usuario_id).map((a) => a.usuario_id!))];
  // Solo el administrador ve los nombres del personal; los demás ven «Personal de <empresa>».
  const { data: personalData } = idsPersonal.length
    ? await supabase.from('usuarios').select('id, nombre').in('id', idsPersonal)
    : { data: [] };
  const personalGenerico = `Personal de ${(await empresaPublica()).nombre_corto}`;
  const nombrePersonal = (uid: string | null) =>
    ((personalData ?? []) as { id: string; nombre: string | null }[]).find((u) => u.id === uid)?.nombre || personalGenerico;

  const tnFabrica = asignaciones
    .filter((a) => (a.tramo ?? 1) === 1 && a.etapa !== 'cancelado')
    .reduce((t, a) => t + (a.toneladas_cargadas ?? 0), 0);
  /** Pesado de verdad: con ticket o peso bruto. Sin eso, toneladas_cargadas es lo previsto al armar la misión. */
  const pesadoEnFabrica = (asigId: string) => { const b = balanzaDe(asigId); return Boolean(b.ticket_balanza || b.peso_bruto_kg); };
  const fabricaActivos = asignaciones.filter((a) => (a.tramo ?? 1) === 1 && a.etapa !== 'cancelado');
  const tnPesadas = fabricaActivos.filter((a) => pesadoEnFabrica(a.id)).reduce((t, a) => t + (a.toneladas_cargadas ?? 0), 0);
  const camionesPesados = fabricaActivos.filter((a) => pesadoEnFabrica(a.id)).length;
  const puedeAgregarTransbordo = permisos.editaOperacion && ultimoTramo < 3 && m.etapa !== 'entregado' && m.etapa !== 'cancelado'
    && !asignaciones.some((a) => (a.tramo ?? 1) === ultimoTramo && a.etapa === 'entregado');
  // Un envío del Programa aún abierto admite más camiones aunque los primeros ya hayan entregado (la base lo valida).
  const envioAbierto = !!m.envio && m.envio.estado !== 'cumplido' && m.envio.estado !== 'cancelado' && m.etapa !== 'cancelado';
  const sugerirTransbordo = puedeAgregarTransbordo && ultimoTramo === 1 && m.destino?.pais === 'PE';
  // Regla 3 (control de despacho): un envío completo no recibe otro camión sin elegir dónde va.
  const necesariosEnvio = m.envio ? (m.envio.camiones_necesarios ?? Math.max(1, Math.ceil(Number(m.envio.toneladas) / 29))) : 0;
  const envioCompleto = !!m.envio && envioAbierto && fabricaActivos.length >= necesariosEnvio;
  const { data: conCupoData } = envioCompleto && m.envio_id && permisos.editaOperacion
    ? await supabase.rpc('envios_con_cupo', { p_envio: m.envio_id })
    : { data: [] };
  const enviosConCupo = (conCupoData ?? []) as { envio_id: string; numero: number; toneladas: number; fecha_carga: string | null; entrega: string; necesarios: number; asignados: number; mision_id: string | null }[];

  // Cobro del pedido sin montos (Cobranzas K3): semáforo y aviso de anticipado sin pago; no bloquea.
  const pagoPedido = m.envio?.pedido_id ? (await leerPagosPedidos(supabase, [m.envio.pedido_id])).get(m.envio.pedido_id) : undefined;

  const tarjetaCamion = (a: AsignacionEnVivo, i: number, lista: AsignacionEnVivo[]) => {
    const min = minutosSinSenal(a.ultima_senal);
    const cerrada = a.etapa === 'entregado' || a.etapa === 'cancelado';
    return (
      <article key={a.id} className={`camion-tramo etapa-${a.etapa}${a.emergencia_en ? ' emergencia' : ''}`}>
        <div className="cabeza-camion">
          <div className="identidad-camion">
            {lista.length > 1 && <span className="numero-camion">Camión {i + 1} de {lista.length}</span>}
            <h4 className="titulo-camion">
              <span className="placa-camion">{a.vehiculo?.placa}</span>
              <span className="chofer-camion">{a.conductor?.nombre}</span>
            </h4>
          </div>
          <span className={`etiqueta ${a.etapa}`}>{a.etapa === 'entregado' && intermedio(a.id) ? 'Entregado en transbordo' : ETIQUETA_ETAPA[a.etapa]}</span>
        </div>
        {etapasDe.get(a.id) && a.etapa !== 'cancelado' && (
          <BarraEtapasCamion resumen={etapasDe.get(a.id)!} fichaAlmacen={`/almacen/${a.id}`}
            marcarLlegada={permisos.marcaLlegada && (a.tramo ?? 1) === 1 ? registrarLlegadaFabrica.bind(null, a.id) : null}
            regularizar={permisos.registraCarga && (a.tramo ?? 1) === 1 ? regularizarCamion.bind(null, a.id) : null} />
        )}
        {(() => {
          const inv = invitacionDe(a.id);
          const vencida = inv && !inv.usado_en && new Date(inv.vence_en).getTime() < Date.now();
          return (
            <ul className="datos-camion">
              <li>{a.ultima_senal ? <>Señal: <strong>{formatoHora(a.ultima_senal)}</strong>{min !== null && ` (hace ${min} min)`} · {a.ultima_velocidad_kmh ?? 0} km/h</> : <>Señal: <strong>sin señal aún</strong></>}</li>
              {a.etapa !== 'programado' && <li>Teléfono: {textoTelefono(a)}</li>}
              {bloqueoDe.get(a.id) && (() => {
                const b = bloqueoDe.get(a.id)!;
                return (
                  <li className="alerta">
                    Detenido en el <Link href="/misiones/bloqueos">bloqueo de {b.lugar}</Link> ({textoCausa(b.causa)}, desde {formatoHora(b.inicio)}).
                    Alarmas en pausa y llegada estimada en espera hasta que se levante.
                  </li>
                );
              })()}
              {demoraActiva(a) && (
                <li className="alerta">Demora avisada por el chofer: <strong>{textoDemora(a.demora_motivo)}</strong>. La alerta de detenido está en pausa hasta {formatoHora(a.demora_hasta ?? null)}.</li>
              )}
              {a.etapa !== 'programado' && a.etapa !== 'entregado' && a.etapa !== 'cancelado' && min !== null && min > 30 && (() => {
                const d = diagnosticoTelefono(a);
                return d && <li className={d.grave ? 'alerta' : undefined}>{d.texto}</li>;
              })()}
              {(a.tramo ?? 1) > 1
                ? <li>{a.toneladas_declaradas != null ? <><strong>{a.toneladas_declaradas} TN</strong> declaradas</> : 'TN declaradas sin registrar'}</li>
                : pesadoEnFabrica(a.id)
                  ? <li className="peso-ok">Balanza <strong>{a.toneladas_cargadas ?? '—'} TN</strong>{balanzaDe(a.id).ticket_balanza ? ` · ticket ${balanzaDe(a.id).ticket_balanza}` : ''}</li>
                  : a.toneladas_cargadas != null
                    ? <li className="peso-previsto">Previsto <strong>{a.toneladas_cargadas} TN</strong> · sin pesar</li>
                    : <li className="peso-sin">Sin pesar</li>}
              {a.precinto && <li>Precinto <strong>{a.precinto}</strong></li>}
              {conLlegadaDestino && !intermedio(a.id) && llegadaDestino.get(a.id) && (
                <li>Llegó a destino: <strong>{formatoHora(llegadaDestino.get(a.id)!)}</strong></li>
              )}
              {!cerrada && (
                <li className={inv?.usado_en ? 'app-ok' : 'app-pendiente'}>
                  App del chofer:{' '}
                  {inv?.usado_en ? <strong>activada</strong>
                    : inv && !vencida ? <>código <strong className="codigo-corto">{inv.codigo}</strong> sin activar</>
                    : <strong>{vencida ? 'código vencido' : 'sin código'}</strong>}
                </li>
              )}
              {a.conductor?.telefono && (
                <li className="no-imprimir contacto-chofer">
                  <a href={`tel:${a.conductor.telefono.replace(/[^0-9+]/g, '')}`}>Llamar al chofer</a>
                  {enlaceWhatsApp(a.conductor.telefono) && <a href={enlaceWhatsApp(a.conductor.telefono)!} target="_blank" rel="noreferrer">WhatsApp</a>}
                </li>
              )}
            </ul>
          );
        })()}
        {seguimientoDe.get(a.id) && (
          <>
          {camionEnlace === a.id && <IrACamion id={a.id} />}
          <SeguimientoCamion
            datos={seguimientoDe.get(a.id)!}
            contactos={contactosCamion.filter((c) => c.asignacion_id === a.id)}
            excepciones={excepciones.filter((e) => e.asignacion_id === a.id)}
            responsables={responsables}
            misionId={id}
            horasVerificacion={horasVerificacion}
            puedeEditar={permisos.editaOperacion}
            esAdmin={permisos.esAdmin}
          />
          </>
        )}
        {verificaAppAntes && a.etapa === 'programado' && (a.tramo ?? 1) === 1 && (
          <section className={`seguimiento-camion${aplicacionVerificada(a.ultima_senal, a.tel_estado_en ?? null) ? '' : ' atender'}`} aria-label="Aplicación antes de la salida">
            {camionEnlace === a.id && <IrACamion id={a.id} />}
            <div className="seguimiento-cabecera" id={`seguimiento-${a.id}`}>
              <h4>Aplicación antes de la salida</h4>
              <span className={`seguimiento-estado ${aplicacionVerificada(a.ultima_senal, a.tel_estado_en ?? null) ? 'en_linea' : 'sin_app'}`}>
                {aplicacionVerificada(a.ultima_senal, a.tel_estado_en ?? null) ? 'Verificada' : 'Sin verificar'}
              </span>
            </div>
            {!aplicacionVerificada(a.ultima_senal, a.tel_estado_en ?? null) && (
              <p className="ayuda">El teléfono no se comunicó en las últimas 24 horas. Pida al chofer que abra la aplicación; si no puede usarla, pida seguimiento manual.</p>
            )}
            <ExcepcionesCamion asignacionId={a.id} misionId={id} excepciones={excepciones.filter((e) => e.asignacion_id === a.id)} puedePedir={permisos.editaOperacion} enViaje={false} />
          </section>
        )}
        <AvisosChofer
          asignacionId={a.id}
          misionId={id}
          avisos={avisos.filter((x) => x.asignacion_id === a.id)}
          puedeEnviar={permisos.editaOperacion}
          abierto={!cerrada && a.etapa !== 'programado'}
          telefono={a.conductor?.telefono ?? null}
        />
        {(a.tramo ?? 1) === 1 && !pesadoEnFabrica(a.id) && a.etapa !== 'programado' && a.etapa !== 'cancelado' && (
          <div className="alerta-sin-peso" role="alert">
            <strong>Salió sin ticket de balanza.</strong>{' '}
            {a.toneladas_cargadas != null ? `Las ${a.toneladas_cargadas} t son las previstas, no las pesadas. ` : ''}
            Registre el ticket y el peso para que el saldo y el cumplimiento sean exactos.
            {editaCarga && <div><a className="boton boton-chico" href={`#carga-${a.id}`}>Registrar balanza</a></div>}
          </div>
        )}
        {(a.tramo ?? 1) === 1 && a.etapa !== 'cancelado' && cierres.find((c) => c.id === a.id) && (
          <InspeccionCamion
            cierre={cierres.find((c) => c.id === a.id)!}
            misionId={id}
            inspecciones={inspecciones.filter((i) => i.asignacion_id === a.id)}
            puedeCargar={editaCarga}
            esAdmin={permisos.esAdmin}
            obligatoria={obligatoria}
          />
        )}
        {(a.tramo ?? 1) === 1 && a.etapa !== 'cancelado' && (
          <CargaCamion
            camion={{ ...a, ...balanzaDe(a.id), id: a.id }}
            misionId={id}
            lotes={lotesDe(a.id)}
            productos={productos}
            productoMision={m.producto_id}
            puedeEditar={editaCarga}
            tolerancia={toleranciaLotes}
            inventario={a.etapa === 'programado' ? inventario : undefined}
          />
        )}
        {pruebas && a.etapa === 'entregado' && !intermedio(a.id) && (() => {
          const salida = salidaDe(a);
          return (
            <PruebaEntrega
              prueba={pruebas.find((p) => p.asignacion_id === a.id) ?? null}
              asignacionId={a.id}
              misionId={id}
              puedeEditar={permisos.editaOperacion}
              presentacion={salida.presentacion}
              unidadesSalida={salida.unidades}
              kgSalida={salida.kg}
              tolerancia={toleranciaEntrega}
            />
          );
        })()}
        {transbordo && (a.tramo ?? 1) > 1 && a.etapa !== 'cancelado' && (
          <ConteoTransbordo conteo={transbordo.conteos.get(a.id) ?? null} lotes={transbordo.lotes.get(a.id) ?? []} />
        )}
        {transbordo && intermedio(a.id) && a.etapa === 'entregado' && (
          <RecepcionTransbordo recepcion={transbordo.recepciones.get(a.id) ?? null} tolerancia={toleranciaTransbordo} />
        )}
        {(novedades.get(a.id) ?? []).map(({ n, historial }) => (
          <ResponsableNovedad key={n.origen} n={n} historial={historial} puedeEditar={permisos.veCostos} conMision />
        ))}
        {intermedio(a.id) && EN_VIAJE.includes(a.etapa) && llegadaTransbordo.get(a.id) && (
          <p className="ayuda">Llegó al transbordo: <strong>{formatoHora(llegadaTransbordo.get(a.id)!)}</strong>. El viaje se cierra con la recepción.</p>
        )}
        {transbordo && intermedio(a.id) && EN_VIAJE.includes(a.etapa) && llegadaTransbordo.has(a.id) && permisos.editaOperacion && (
          <details className="agregar no-imprimir">
            <summary>Registrar la recepción en el transbordo</summary>
            <p className="ayuda">Úselo si la empresa del transbordo no tiene cuenta de operador. Cierra el viaje de este camión.</p>
            <FormularioRecepcion asignacionId={a.id} misionId={id} esperado={salidaDe(a)}
              tolerancia={toleranciaTransbordo} registrar={registrarRecepcionDespacho} />
          </details>
        )}
        {(a.tramo ?? 1) > 1 && (expediente || esInternacional(m.destino?.pais)) && a.etapa !== 'cancelado' && faltanDelCamion(a.id).length > 0 && (
          <p className="alerta">Falta {faltanDelCamion(a.id).map((t) => TIPO_DOCUMENTO[t] ?? t).join(' y ')} de este camión.</p>
        )}
        {(() => {
          const recorrido = recorridoDe(a.id);
          const km = kmRecorridos(recorrido);
          const enViaje = ['cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera'].includes(a.etapa);
          const posicion: [number, number] | null = a.ultima_lat !== null && a.ultima_lon !== null ? [a.ultima_lat, a.ultima_lon] : null;
          // Un tramo intermedio termina en el transbordo (lugar variable): sin estimación al destino final.
          // M2: con ruta aprobada, lo que falta se mide sobre la ruta (también hasta el transbordo).
          // C6: el cálculo es el compartido (@reynales/shared), el mismo del tablero, la lista, el transbordo y la app.
          const av = avanceDe(a.id);
          const ruta = rutaPorId(av?.ruta_id);
          const llegada = calcularLlegada({
            etapa: a.etapa, intermedio: intermedio(a.id), posicion, destino: puntoDestino, ultimaSenal: a.ultima_senal,
            restanteKmRuta: enViaje ? av?.restante_km : null, destinoPais: m.destino?.pais, parametros: eta,
            bloqueado: !!bloqueoDe.get(a.id),
          });
          // Los km que faltan se muestran aparte del estado de la estimación: sin señal reciente la hora dice
          // «Sin estimación», pero los km hasta la última posición conocida siguen siendo útiles (como antes de C6).
          const rutaKm = enViaje && av?.restante_km !== null && av?.restante_km !== undefined ? av.restante_km : null;
          const conKm: { kmRestantes: number; porRuta: boolean } | null =
            rutaKm !== null ? { kmRestantes: rutaKm, porRuta: true }
            : enViaje && !intermedio(a.id) && posicion && puntoDestino
              ? { kmRestantes: distanciaKm(posicion, puntoDestino) * FACTOR_CARRETERA, porRuta: false }
              : null;
          const fueraDeRuta = enViaje && (av?.fuera_ruta_km ?? 0) > KM_FUERA_DE_RUTA ? av!.fuera_ruta_km! : null;
          if (recorrido.length < 2 && !enViaje && !ruta) return null;
          return (
            <div className="datos-viaje">
              {recorrido.length > 1 && <span>Recorrido: <strong>{Math.round(km)} km</strong></span>}
              {ruta && (
                <span title={ruta.tipo === 'encadenada'
                  ? `Unión de ${ruta.partes?.length ?? 2} rutas aprobadas, ${Math.round(ruta.distancia_km)} km`
                  : ruta.tipo === 'aproximada'
                    ? `Ruta aprobada de ${Math.round(ruta.distancia_km)} km; su origen o destino está a menos de 30 km del de esta misión`
                    : `Ruta aprobada de ${Math.round(ruta.distancia_km)} km`}>
                  Ruta: <strong>{ruta.nombre}</strong>
                  {ruta.tipo === 'encadenada' && <> (unida)</>}
                  {ruta.tipo === 'aproximada' && <> (aproximada)</>}
                </span>
              )}
              {ruta && av?.avance_pct !== null && av?.avance_pct !== undefined && (
                <span className="avance-ruta">
                  Avance: <strong>{av.avance_pct} %</strong>
                  <progress max={100} value={av.avance_pct} aria-label={`Avance ${av.avance_pct} %`} />
                </span>
              )}
              {fueraDeRuta !== null && (
                <span className="fuera-ruta">A {fueraDeRuta.toLocaleString('es-BO', { maximumFractionDigits: 1 })} km de la ruta aprobada</span>
              )}
              {conKm && (
                <span>{conKm.porRuta ? (intermedio(a.id) ? 'Faltan al transbordo: ' : 'Faltan por la ruta: ') : 'Faltan aprox.: '}<strong>{Math.round(conKm.kmRestantes)} km</strong></span>
              )}
              {enViaje && (
                <span className={llegada.estado === 'bloqueo' ? 'alerta' : undefined} title={detalleLlegada(llegada)}>
                  Llegada estimada: <strong>{textoLlegada(llegada, formatoHora)}</strong>
                  {llegada.estado === 'bloqueo' && ' (se recalcula cuando el camión vuelva a moverse)'}
                </span>
              )}
            </div>
          );
        })()}
        {a.emergencia_en && (
          <div className="aviso-emergencia no-imprimir" role="alert">
            <strong>EMERGENCIA: {textoEmergencia(a.emergencia_motivo)}</strong> · reportada {formatoHora(a.emergencia_en)}
            <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap', margin: '8px 0' }}>
              {a.conductor?.telefono && (
                <a className="boton" href={`tel:${a.conductor.telefono.replace(/[^0-9+]/g, '')}`}>Llamar al chofer</a>
              )}
              {enlaceWhatsApp(a.conductor?.telefono) && (
                <a className="boton secundario" href={enlaceWhatsApp(a.conductor?.telefono)!} target="_blank" rel="noreferrer">WhatsApp</a>
              )}
              {a.ultima_lat !== null && a.ultima_lon !== null && (
                <a className="boton secundario" href={`https://www.google.com/maps?q=${a.ultima_lat},${a.ultima_lon}`} target="_blank" rel="noreferrer">
                  Abrir ubicación en Google Maps
                </a>
              )}
            </div>
            <FormularioAccion accion={atenderEmergencia.bind(null, a.id, id)} boton="Marcar como atendida" claseBoton="boton secundario">
              <label>¿Qué se hizo? (obligatorio)<input name="nota" required placeholder="Ej. se llamó al chofer, está bien; se envió mecánico" /></label>
            </FormularioAccion>
          </div>
        )}
        {(a.tramo ?? 1) > 1 && a.etapa !== 'cancelado' && permisos.editaOperacion && (
          <details className="agregar no-imprimir">
            <summary>Toneladas declaradas de este camión</summary>
            <FormularioAccion accion={fijarToneladasDeclaradas.bind(null, a.id, id)} boton="Guardar toneladas" claseBoton="boton secundario">
              <label>Toneladas declaradas en el transbordo<input name="toneladas_declaradas" inputMode="decimal" defaultValue={a.toneladas_declaradas ?? ''} /></label>
            </FormularioAccion>
          </details>
        )}
        {conAduana && cruzaFrontera(a) && (() => {
          const pasos = pasosDe(a.id);
          const puedeAduana = permisos.editaOperacion;
          const ultimo = pasos[pasos.length - 1];
          const hito = (titulo: string, valor: string | null) => (
            <li className={valor ? 'hecho' : ''}><span className="hito-titulo">{titulo}</span><span className="hito-valor">{valor ? formatoHora(valor) : 'Pendiente'}</span></li>
          );
          return (
            <section className="aduana-camion" aria-label="Aduana y frontera">
              <div className="aduana-cabecera">
                <h4>Aduana y frontera</h4>
                {ultimo?.canal
                  ? <span className={`canal canal-${ultimo.canal}`}>Canal {ultimo.canal}</span>
                  : <span className="canal canal-pendiente">Sin registrar</span>}
              </div>
              {pasos.length === 0 ? (
                <p className="ayuda" style={{ margin: '4px 0 0' }}>Todavía no hay datos de aduana para este camión.</p>
              ) : pasos.map((p) => (
                <div key={p.frontera_id} className="aduana-paso">
                  <div className="aduana-paso-titulo">
                    <strong>{p.frontera?.nombre ?? 'Frontera'}</strong>
                    {p.numero_declaracion && <span> · Declaración {p.numero_declaracion}</span>}
                    {p.agente && <span> · Agente: {p.agente}</span>}
                  </div>
                  <ol className="aduana-hitos">
                    {hito('Llegada', p.llegada_en)}
                    {hito('Canal', p.canal_en)}
                    {hito('Levante', p.levante_en)}
                    {hito('Salida', p.salida_en)}
                  </ol>
                  {p.notas && <p className="detalle" style={{ margin: '6px 0 0' }}>{p.notas}</p>}
                </div>
              ))}
              {puedeAduana && (
                <details className="aduana-registro no-imprimir" open={pasos.length === 0 && (a.etapa === 'en_frontera')}>
                  <summary className="boton dorado">{pasos.length ? 'Completar o corregir la aduana' : 'Registrar la aduana'}</summary>
                  <FormularioAccion accion={registrarPasoFrontera.bind(null, a.id, id)} boton="Guardar aduana">
                    <p className="ayuda">Anote lo que informa el agente de aduana. Un campo en blanco no borra lo ya registrado. Si no anota la llegada o la salida, se toman del recorrido del camión.</p>
                    <div className="aduana-grilla">
                      <label>Paso de frontera
                        <select name="frontera" required defaultValue={pasos[0]?.frontera_id ?? fronteras.find((f) => f.nombre.toLowerCase().includes(m.destino?.pais === 'CL' ? 'tambo' : 'desaguadero'))?.id ?? ''}>
                          <option value="" disabled>Elija…</option>
                          {fronteras.map((f) => <option key={f.id} value={f.id}>{f.nombre}</option>)}
                        </select>
                      </label>
                      <fieldset className="aduana-canales">
                        <legend>Canal asignado</legend>
                        {(['verde', 'amarillo', 'rojo'] as const).map((c) => (
                          <label key={c} className={`opcion-canal canal-${c}`}>
                            <input type="radio" name="canal" value={c} defaultChecked={ultimo?.canal === c} />
                            {c.charAt(0).toUpperCase() + c.slice(1)}
                          </label>
                        ))}
                      </fieldset>
                      <label>N.º de declaración (DIM/DUA)<input name="numero" maxLength={60} placeholder="Ej.: 2026-211-C-1234" /></label>
                      <label>Agente de aduana<input name="agente" maxLength={120} placeholder="Nombre de la agencia" /></label>
                    </div>
                    <fieldset className="aduana-horas">
                      <legend>Horas (hora de Bolivia)</legend>
                      <label>1. Llegada a frontera<input type="datetime-local" name="llegada" defaultValue={aFechaHoraBolivia(pasos[0]?.llegada_en ?? null)} /></label>
                      <label>2. Asignación de canal<input type="datetime-local" name="canal_en" defaultValue={aFechaHoraBolivia(pasos[0]?.canal_en ?? null)} /></label>
                      <label>3. Levante<input type="datetime-local" name="levante" defaultValue={aFechaHoraBolivia(pasos[0]?.levante_en ?? null)} /></label>
                      <label>4. Salida / cruce<input type="datetime-local" name="salida" defaultValue={aFechaHoraBolivia(pasos[0]?.salida_en ?? null)} /></label>
                    </fieldset>
                    <label>Notas<textarea name="notas" maxLength={500} rows={2} placeholder="Ej.: aforo físico por revisión de etiquetas" defaultValue={pasos[0]?.notas ?? ''} /></label>
                  </FormularioAccion>
                </details>
              )}
            </section>
          );
        })()}
        {conCostos && a.etapa !== 'cancelado' && (() => {
          const t = tarifaDe(a.id);
          const d = directoDe(a.id);
          const sol = solicitudDe(a.id);
          const aj = ajusteDe(a.id);
          const base = montoTarifa(a);
          const totalBs = base === null && !aj ? null : (base === null ? 0 : enBs(base, t?.moneda ?? null)) + (aj ? enBs(Number(aj.monto), aj.moneda) : 0);
          const totalUsd = base === null && !aj ? null : (base === null ? 0 : enUsd(base, t?.moneda ?? null)) + (aj ? enUsd(Number(aj.monto), aj.moneda) : 0);
          const faltaPeso = !!t && unidadesPorTonelada(t.tarifa_tipo, tiposTarifa) !== null && (a.toneladas_cargadas ?? a.toneladas_declaradas) == null;
          return (
            <details className="agregar no-imprimir costo-camion" open={conCostoDirecto && !t && a.etapa !== 'programado'}>
              <summary>
                Costo del flete: {totalBs === null ? 'sin costo' : `${formatoBs(totalBs, 2)} · ${formatoUsd(totalUsd, 2)}`}{aj ? ' (con ajuste)' : ''}
              </summary>
              <p className="ayuda">
                {t
                  ? <>Tarifa {t.origen === 'directo' ? 'anotada en este camión' : 'de la solicitud'}: {textoTarifa({ tarifa: Number(t.tarifa), tarifa_tipo: t.tarifa_tipo, moneda: t.moneda }, tiposTarifa)}{faltaPeso ? ' (falta el peso para calcularla)' : ''}.</>
                  : 'Este camión no tiene tarifa: anótela abajo.'}
                {t?.origen === 'directo' && sol ? ` Reemplaza la tarifa de la solicitud (${textoTarifa({ tarifa: Number(sol.tarifa), tarifa_tipo: sol.tarifa_tipo, moneda: sol.moneda }, tiposTarifa)}).` : ''}
                {' '}Lo ven administración, logística y gerencia. Se paga en bolivianos; los $us son referencia a {tipoCambio.toLocaleString('es-BO')} Bs por dólar (tipo de cambio de hoy).
              </p>
              {conCostoDirecto && (
                <>
                  <h4 className="costo-titulo">Costo del viaje</h4>
                  <FormularioAccion accion={fijarCostoViaje.bind(null, a.id, id)} boton="Guardar costo del viaje" claseBoton="boton secundario">
                    <div className="rejilla">
                      <label>Tarifa<input name="tarifa" inputMode="decimal" defaultValue={d ? String(d.tarifa) : ''} placeholder="Ej. 3500 o 20" /></label>
                      <label>Se paga
                        <select name="tarifa_tipo" defaultValue={d?.tarifa_tipo ?? 'viaje'}>
                          {tiposTarifa.filter((x) => x.activo || x.clave === d?.tarifa_tipo).map((x) => (
                            <option key={x.clave} value={x.clave}>Por {nombreTipoTarifa(x.clave, tiposTarifa)}</option>
                          ))}
                        </select>
                      </label>
                      <label>Moneda
                        <select name="moneda" defaultValue={d?.moneda ?? 'BOB'}>
                          <option value="BOB">Bolivianos</option>
                        </select>
                      </label>
                    </div>
                    <p className="ayuda">Para un camión sin solicitud (por ejemplo, el del transbordo) o con otro precio. Si lo anota, manda sobre la tarifa de la solicitud. Deje la tarifa vacía y guarde para quitarlo.</p>
                  </FormularioAccion>
                </>
              )}
              <h4 className="costo-titulo">Ajuste</h4>
              <FormularioAccion accion={fijarAjusteCosto.bind(null, a.id, id)} boton="Guardar ajuste" claseBoton="boton secundario">
                <div className="rejilla">
                  <label>Monto del ajuste<input name="monto" inputMode="decimal" defaultValue={aj ? String(aj.monto) : ''} placeholder="Ej. 350 o -200" /></label>
                  <label>Moneda
                    <select name="moneda" defaultValue={aj?.moneda ?? 'BOB'}>
                      <option value="BOB">Bolivianos</option>
                    </select>
                  </label>
                  <label>Motivo<input name="motivo" maxLength={200} defaultValue={aj?.motivo ?? ''} placeholder="Ej. estadía de 1 día en frontera" /></label>
                </div>
                <p className="ayuda">Estadía pagada, flete extra o descuento (monto negativo). Se suma a la tarifa. Deje el monto vacío y guarde para quitarlo.</p>
              </FormularioAccion>
            </details>
          );
        })()}
        {conLlegadaDestino && !intermedio(a.id) && a.etapa !== 'programado' && a.etapa !== 'cancelado' && permisos.editaOperacion && (
          <details className="agregar no-imprimir">
            <summary>{llegadaDestino.get(a.id) ? 'Corregir la llegada a destino' : 'Anotar la llegada a destino'}</summary>
            <p className="ayuda">Se anota sola cuando el camión llega a 2 km del destino. Anótela a mano si llegó sin señal.</p>
            <FormularioAccion accion={registrarLlegadaDestino.bind(null, a.id, id)} boton="Guardar llegada" claseBoton="boton secundario">
              <label>Fecha y hora de llegada (Bolivia)<input type="datetime-local" name="momento" required defaultValue={aFechaHoraBolivia(llegadaDestino.get(a.id) ?? null)} /></label>
            </FormularioAccion>
          </details>
        )}
        {!cerrada && permisos.editaOperacion && (
          <div className="acciones-camion no-imprimir">
            <details className="agregar" open={!invitacionDe(a.id) && a.etapa === 'programado'}>
              <summary>Acceso del chofer (código y QR)</summary>
              <InvitacionChofer
                nombreChofer={a.conductor?.nombre ?? ''}
                telefonoChofer={a.conductor?.telefono ?? null}
                codigoMision={m.codigo}
                generar={crearInvitacion.bind(null, a.id)}
                vigente={invitacionDe(a.id)}
              />
            </details>
            {a.conductor_id && a.vehiculo_id && a.transportista_id && (
              <details className="agregar">
                <summary>Cambiar chofer o pasar la carga a otro camión</summary>
                <FormularioAccion accion={cambiarCamion.bind(null, a.id, id)} boton="Guardar el cambio" claseBoton="boton secundario">
                  <CambiarCamion catalogos={catalogos} transportistaActual={a.transportista_id} conductorActual={a.conductor_id}
                    vehiculoActual={a.vehiculo_id} cargaCerrada={a.etapa !== 'programado'} />
                </FormularioAccion>
              </details>
            )}
            <details className="agregar">
              <summary>Cambiar etapa a mano</summary>
              <FormularioAccion accion={cambiarEtapaManual.bind(null, a.id, id)} boton="Cambiar etapa" claseBoton="boton secundario" confirmarCierre>
                <div className="rejilla">
                  <label>
                    Nueva etapa
                    <select name="etapa" defaultValue={a.etapa}>
                      {ETAPAS.map((e) => <option key={e} value={e}>{ETIQUETA_ETAPA[e]}</option>)}
                    </select>
                  </label>
                  <label>Nota (obligatoria para Entregado o Cancelado; para sacar de fábrica a mano, al menos 10 letras)<input name="nota" placeholder="Ej. chofer avisó por teléfono" /></label>
                </div>
              </FormularioAccion>
            </details>
          </div>
        )}
      </article>
    );
  };

  return (
    <>
      <AvisoLectura />
      <p className="migas no-imprimir"><Link href="/misiones">Misiones</Link> › {m.codigo}</p>
      <section className="tarjeta">
        <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
          <div>
            <h1 style={{ margin: 0 }}>Misión {m.codigo}</h1>
            <span className="no-imprimir">
              {expediente
                ? <a href="#documentos" className="enlace-sin-linea"><ResumenExpediente items={expediente} /></a>
                : <IndicadorDocumentos claves={documentos.map((d) => claveDe(d.tipo, d.etiqueta))} pais={m.destino?.pais} />}
            </span>
          </div>
          <div style={{ display: 'flex', gap: 12, alignItems: 'center', flexWrap: 'wrap' }}>
            <span className="no-imprimir"><RefrescoEnVivo misionId={id} /></span>
            <BotonImprimir />
            {puedeAgregarTransbordo && (
              <a className="boton secundario no-imprimir" href={`/misiones/${id}?transbordo=1#agregar-transbordo`}>+ Agregar transbordo</a>
            )}
            <span className={`etiqueta ${m.etapa}`}>{transbordoEnCurso ? 'En transbordo' : ETIQUETA_ETAPA[m.etapa]}</span>
          </div>
        </div>
        <p>
          <strong>{m.cliente?.razon_social}</strong> <ChipPagoPedido pago={pagoPedido} /> · {m.origen?.nombre} → {m.destino?.nombre} ({m.destino?.pais})
          <br />
          Factura {m.factura ?? '—'} · Guía {m.guia ?? '—'} · DEX {m.dex ?? '—'} · {m.tipo_carga ?? ''}{' '}
          {m.tonelaje_objetivo ? `· ${m.tonelaje_objetivo} TN objetivo` : ''}
        </p>
        {pagoPedido?.anticipadoSinPago && m.etapa !== 'entregado' && m.etapa !== 'cancelado' && <p className="aviso-anticipado" role="note">{AVISO_ANTICIPADO}</p>}
        {(m.cliente?.pais ?? 'BO') !== 'BO' && !m.envio?.pedido_id && !['entregado', 'cancelado'].includes(m.etapa) && (
          <p className="aviso-anticipado" role="note"><strong>{AVISO_SIN_PEDIDO}</strong> Si corresponde a un pedido, cree la misión desde el Programa de envíos.</p>
        )}
        {sugerirTransbordo && (
          <div className="aviso-transbordo no-imprimir" role="note">
            <div>
              <strong>Destino en Perú: ¿la carga pasa a otro camión en El Alto?</strong>
              <span>Registre el transbordo antes de que el camión de fábrica llegue a El Alto. Al salir de fábrica basta con la empresa del tramo 2; los camiones se agregan después.</span>
            </div>
            <a className="boton secundario" href={`/misiones/${id}?transbordo=1#agregar-transbordo`}>Agregar transbordo</a>
          </div>
        )}
        {m.telefono_coordinador && <p style={{ fontSize: 14 }}>Coordinador: {m.telefono_coordinador}</p>}
        {m.entrega_comprometida && <p style={{ fontSize: 14 }}>Entrega comprometida: {formatoHora(m.entrega_comprometida)}</p>}
        {m.notas && <p style={{ fontSize: 14 }}>Notas: {m.notas}</p>}
        {permisos.editaOperacion && (
        <details className="agregar no-imprimir" style={{ marginBottom: 12 }}>
          <summary>Editar datos de la misión</summary>
          <FormularioAccion accion={editarMision.bind(null, id)} boton="Guardar cambios">
            <div className="rejilla">
              <label>N.º de factura<input name="factura" defaultValue={m.factura ?? ''} /></label>
              <label>N.º de guía<input name="guia" defaultValue={m.guia ?? ''} /></label>
              <label>N.º de DEX<input name="dex" defaultValue={m.dex ?? ''} /></label>
              <SelectorProducto productos={productos} actualId={m.producto_id} textoAnterior={m.tipo_carga} />
              <label>Tonelaje objetivo (TN)<input name="tonelaje_objetivo" inputMode="decimal" defaultValue={m.tonelaje_objetivo ?? ''} /></label>
              <label>WhatsApp del coordinador<input name="telefono_coordinador" defaultValue={m.telefono_coordinador ?? ''} placeholder="+591…" /></label>
              <label>Entrega comprometida (hora de Bolivia)<input name="entrega_comprometida" type="datetime-local" defaultValue={aFechaHoraBolivia(m.entrega_comprometida)} /></label>
            </div>
            <label>Notas<textarea name="notas" rows={2} defaultValue={m.notas ?? ''} /></label>
          </FormularioAccion>
        </details>
        )}
        <BarraEtapas etapa={m.etapa} destinoPais={m.destino?.pais} horas={horasEtapa} />
        <MapaMision asignaciones={asignaciones} recorridos={recorridos} tramos={tramosMapa} rutas={rutaMision.rutas} avance={rutaMision.avance} />
      </section>


      <section className="tarjeta recorrido-carga" id="recorrido">
        <div className="cabeza-recorrido">
          <h2 style={{ margin: 0 }}>Recorrido de la carga</h2>
          <span className="ayuda">
            {ultimoTramo === 1
              ? 'Un solo tramo: el mismo camión lleva la carga hasta el destino.'
              : `${ultimoTramo} tramos · ${ultimoTramo - 1 === 1 ? '1 transbordo' : `${ultimoTramo - 1} transbordos`}`}
          </span>
        </div>
        <ol className="arbol-tramos">
          {Array.from({ length: ultimoTramo }, (_, i) => i + 1).map((n) => {
            const delTramo = asignaciones.filter((a) => (a.tramo ?? 1) === n);
            const activos = delTramo.filter((a) => a.etapa !== 'cancelado');
            const tramo = tramos.find((t) => t.numero === n) ?? null;
            const siguiente = tramos.find((t) => t.numero === n + 1) ?? null;
            const declaradas = activos.reduce((t, a) => t + (a.toneladas_declaradas ?? 0), 0);
            const diferencia = n > 1 && tnFabrica > 0 && declaradas > 0 ? Math.abs(declaradas - tnFabrica) / tnFabrica : null;
            const esUltimo = n === ultimoTramo;
            const desde = n === 1 ? m.origen?.nombre : tramo?.lugar_inicio || 'punto de transbordo';
            const hasta = esUltimo
              ? `${m.destino?.nombre} (${m.destino?.pais})`
              : `Transbordo${siguiente?.lugar_inicio ? ` en ${siguiente.lugar_inicio}` : ''}`;
            const terminados = activos.filter((a) => a.etapa === 'entregado').length;
            const enCamino = activos.some((a) => a.etapa !== 'programado' && a.etapa !== 'entregado');
            const estado = activos.length === 0
              ? { clase: 'programado', texto: 'Sin camiones' }
              : terminados === activos.length
                ? { clase: 'entregado', texto: esUltimo ? 'Entregado' : 'Carga entregada en el transbordo' }
                : enCamino || terminados > 0
                  ? { clase: 'en_ruta', texto: 'En camino' }
                  : { clase: 'programado', texto: 'Programado' };
            const abierto = m.etapa !== 'entregado' && m.etapa !== 'cancelado';
            return (
              <li key={n} className={`nodo-tramo estado-${estado.clase}`}>
                <span className="numero-tramo" aria-hidden="true">{n}</span>
                <div className="cuerpo-tramo">
                  <div className="cabeza-tramo">
                    <div>
                      <h3>Tramo {n} <span className="ruta-tramo">{desde} → {hasta}</span></h3>
                      <p className="meta-tramo">
                        {n > 1 && <>Empresa: <strong>{tramo?.transportista?.razon_social ?? 'sin definir'}</strong> · </>}
                        {activos.length === 0 ? 'sin camiones aún' : `${activos.length} ${activos.length === 1 ? 'camión' : 'camiones'}`}
                        {' · '}
                        {n === 1
                          ? camionesPesados === fabricaActivos.length && camionesPesados > 0
                            ? <>Pesado en fábrica: <strong>{tnPesadas.toLocaleString('es-BO')} TN</strong></>
                            : <>Pesado en fábrica: <strong>{tnPesadas.toLocaleString('es-BO')} TN</strong>{' '}
                                <span className="previsto-tramo">({camionesPesados} de {fabricaActivos.length} camiones; previsto {tnFabrica.toLocaleString('es-BO')} TN)</span></>
                          : <>Declarado: <strong>{declaradas.toLocaleString('es-BO')} de {tnFabrica.toLocaleString('es-BO')} TN</strong></>}
                      </p>
                    </div>
                    <span className={`etiqueta ${estado.clase}`}>{estado.texto}</span>
                  </div>
                  {diferencia !== null && diferencia > TOLERANCIA_PESO && (
                    <p className="alerta" role="alert">
                      La diferencia con lo pesado en fábrica es de {(diferencia * 100).toFixed(1)} %; el máximo permitido es 0,5 %. Revise las toneladas declaradas.
                    </p>
                  )}
                  <div className="camiones-tramo">
                    {delTramo.map(tarjetaCamion)}
                  </div>
                  {permisos.editaOperacion && (abierto || (n === 1 && ultimoTramo === 1 && envioAbierto)) && (
                    <div className="acciones-tramo no-imprimir">
                      <details className="agregar panel-nuevo" open={delTramo.length === 0 && n === 1}>
                        <summary>
                          <span className="si-cerrado">+ Agregar {delTramo.length === 0 ? 'un camión' : 'otro camión'} a este tramo</span>
                          <span className="si-abierto">
                            <strong>Nuevo camión · Tramo {n}</strong>
                            <span>{desde} → {hasta}</span>
                          </span>
                        </summary>
                        {n === 1 && envioCompleto && (
                          <div className="aviso-envio-completo" role="note">
                            <strong>El envío {m.envio!.numero} ya tiene sus {plural(necesariosEnvio, 'camión', 'camiones')}.</strong>
                            {enviosConCupo.length > 0 ? (
                              <>
                                <span>¿En qué envío va este camión? Estos envíos del mismo pedido tienen cupo:</span>
                                <ul>
                                  {enviosConCupo.map((o) => (
                                    <li key={o.envio_id}>
                                      <Link href={o.mision_id ? `/misiones/${o.mision_id}` : `/programa/${o.envio_id}`}>
                                        Envío {o.numero} · {Number(o.toneladas).toLocaleString('es-BO')} t · carga {fechaDia(o.fecha_carga ?? o.entrega)}
                                      </Link>
                                      {' '}<span className="sub-dato">{o.asignados} de {o.necesarios} camiones{o.mision_id ? '' : ' · sin misión aún'}</span>
                                    </li>
                                  ))}
                                </ul>
                              </>
                            ) : (
                              <span>No hay otro envío del pedido con cupo. Si el camión es del saldo, divida el envío o cree uno nuevo en el Programa.</span>
                            )}
                            <span>Si de verdad va en este envío, escriba la causa abajo: el envío pasará a {plural(fabricaActivos.length + 1, 'camión', 'camiones')}.</span>
                          </div>
                        )}
                        <FormularioAccion accion={agregarCamion.bind(null, id, n)} boton={n === 1 && envioCompleto ? 'Agregar igual con la causa' : 'Agregar camión'} cancelar>
                          <CamposCamion catalogos={catalogos} transportistaInicial={n > 1 ? tramo?.transportista_id : undefined} declaradas={n > 1} />
                          {n === 1 && envioCompleto && (
                            <>
                              <input type="hidden" name="envio_completo" value="1" />
                              <label>Causa del camión de más <Req />
                                <input name="causa_extra" required minLength={5} maxLength={300} placeholder="Por ejemplo: el cliente pidió 29 t más" />
                              </label>
                            </>
                          )}
                        </FormularioAccion>
                      </details>
                      {n > 1 && tramo && abierto && (
                        <details className="agregar panel-nuevo">
                          <summary>
                            <span className="si-cerrado">Cambiar empresa o lugar del transbordo</span>
                            <span className="si-abierto"><strong>Transbordo del tramo {n}</strong><span>Empresa y lugar</span></span>
                          </summary>
                          <FormularioAccion accion={editarTramo.bind(null, id, tramo.id)} boton="Guardar cambios" cancelar>
                            <div className="rejilla">
                              <label>
                                Empresa del tramo
                                <select name="transportista_tramo" defaultValue={tramo.transportista_id ?? ''}>
                                  <option value="">Sin definir</option>
                                  {catalogos.transportistas.map((t) => <option key={t.id} value={t.id}>{t.nombre}</option>)}
                                </select>
                              </label>
                              <label>Lugar del transbordo<input name="lugar_tramo" defaultValue={tramo.lugar_inicio ?? ''} /></label>
                              <label>
                                Punto en el mapa (opcional)
                                <select name="ubicacion_tramo" defaultValue={tramo.ubicacion_id ?? ''}>
                                  <option value="">Sin punto: el chofer busca el texto</option>
                                  {ubicaciones.map((u) => <option key={u.id} value={u.id}>{u.nombre}{u.ciudad ? ` (${u.ciudad})` : ''}</option>)}
                                </select>
                                <span className="ayuda-campo">Con un punto del catálogo, la app del chofer del tramo anterior muestra «Cómo llegar al transbordo» y avisa a 2 km.</span>
                              </label>
                            </div>
                          </FormularioAccion>
                        </details>
                      )}
                    </div>
                  )}
                  {!esUltimo && (
                    <p className="paso-transbordo">
                      <span aria-hidden="true">⇅</span> Transbordo{siguiente?.lugar_inicio ? ` en ${siguiente.lugar_inicio}` : ''}: la carga pasa a los camiones del tramo {n + 1}
                    </p>
                  )}
                </div>
              </li>
            );
          })}
          {puedeAgregarTransbordo && (
            <li className="nodo-tramo nodo-nuevo no-imprimir" id="agregar-transbordo">
              <span className="numero-tramo" aria-hidden="true">+</span>
              <div className="cuerpo-tramo">
                <details className="agregar" open={abrirTransbordo === '1'}>
                  <summary>{ultimoTramo === 1 ? 'Agregar transbordo' : 'Agregar otro transbordo'} (tramo {ultimoTramo + 1})</summary>
                  <p className="ayuda">
                    La carga pasa a otro camión en el camino. Los camiones del tramo {ultimoTramo} terminarán con «Entregado en transbordo».
                    Basta con la empresa; los camiones del nuevo tramo se agregan cuando los conozca.
                  </p>
                  <FormularioAccion accion={agregarTransbordo.bind(null, id, ultimoTramo + 1)} boton="Agregar transbordo">
                    <div className="rejilla">
                      <label>
                        Empresa que hará el tramo {ultimoTramo + 1}
                        <select name="transportista_tramo" required defaultValue="">
                          <option value="" disabled>Seleccione…</option>
                          {catalogos.transportistas.map((t) => <option key={t.id} value={t.id}>{t.nombre}</option>)}
                        </select>
                      </label>
                      <label>Lugar aproximado del transbordo<input name="lugar_tramo" placeholder="Ej. El Alto, zona Senkata" /></label>
                    </div>
                  </FormularioAccion>
                </details>
              </div>
            </li>
          )}
        </ol>
      </section>

      {m.etapa !== 'cancelado' && permisos.editaOperacion && (
        <section className="tarjeta no-imprimir">
          <h2>Seguimiento para el cliente</h2>
          <EnlaceCliente
            codigoMision={m.codigo}
            nombreCliente={m.cliente?.razon_social ?? null}
            whatsappCliente={m.cliente?.whatsapp ?? null}
            vigente={enlaceCliente}
            generar={crearEnlaceSeguimiento.bind(null, id)}
            anular={anularEnlaceSeguimiento.bind(null, id)}
            generarPin={generarPinEnlace.bind(null, id)}
          />
        </section>
      )}

      <section className="tarjeta no-imprimir" id="documentos">
        <h2>Documentos</h2>
        {expediente && <ExpedienteEnvio items={expediente} />}
        <ListaDocumentos documentos={documentos} />
        {m.etapa !== 'cancelado' && permisos.editaOperacion && (
          <details className="agregar" style={{ marginTop: 12 }}>
            <summary>+ Subir documento</summary>
            <SubirDocumento
              misionId={id}
              tipos={CLAVES_DESPACHO}
              camiones={asignaciones.filter((a) => a.etapa !== 'cancelado').map((a) => ({ id: a.id, placa: a.vehiculo?.placa ?? '' }))}
              reemplazables={documentos.map((d) => ({ id: d.id, texto: `${nombreDocumento(d.tipo, d.etiqueta)}${d.numero ? ` ${d.numero}` : ''} · ${d.placa ?? 'toda la carga'}` }))}
              registrar={registrarDocumentoDespacho.bind(null, id)}
            />
          </details>
        )}
        {accesos.length > 0 && (
          <details className="agregar" style={{ marginTop: 12 }}>
            <summary>Quién abrió los documentos ({accesos.length === 20 ? 'últimos 20' : accesos.length})</summary>
            <ul className="lista-accesos">
              {accesos.map((a) => (
                <li key={a.id}>
                  {formatoHora(a.descargado_en)} · {a.operador ? `${a.operador.nombre} (transbordo)` : nombrePersonal(a.usuario_id)} abrió{' '}
                  {nombreDocumento(a.documento.tipo, a.documento.etiqueta)}{a.documento.numero ? ` N.º ${a.documento.numero}` : ''}
                </li>
              ))}
            </ul>
          </details>
        )}
      </section>

      <section className="tarjeta" id="eventos">
        <h2>Eventos por camión</h2>
        {ids.length > 1 && <p className="ayuda no-imprimir">Cada camión muestra sus últimos {EVENTOS_POR_CAMION} eventos y su última alerta, sin que uno tape a otro.</p>}
        {eventosCamion.map((x) => {
          const a = asignaciones.find((y) => y.id === x.asignacion_id)!;
          const verTodo = historial?.asignacion === x.asignacion_id ? historial : null;
          const cargadas = new Set(x.ultimos.map((e) => e.id));
          // En el PDF van todos los cambios de etapa del camión, aunque no estén entre los últimos en pantalla.
          const soloPdf = verTodo ? [] : x.etapas.filter((e) => !cargadas.has(e.id));
          return (
            <div key={x.asignacion_id} id={`eventos-${x.asignacion_id}`} className="eventos-camion">
              <div className="eventos-camion-cabeza">
                <h3>{placaDe(x.asignacion_id) || 'Sin placa'}{(a.tramo ?? 1) > 1 ? ` · tramo ${a.tramo}` : ''} <span className="ayuda">· {plural(x.total, 'evento', 'eventos')}</span></h3>
                {x.total > x.ultimos.length && !verTodo && (
                  <Link className="no-imprimir" href={`/misiones/${id}?eventos=${x.asignacion_id}#eventos-${x.asignacion_id}`}>Ver los {x.total} eventos</Link>
                )}
                {verTodo && <Link className="no-imprimir" href={`/misiones/${id}#eventos-${x.asignacion_id}`}>Ver solo los últimos</Link>}
              </div>
              {x.alerta && !cargadas.has(x.alerta.id) && !verTodo && (
                <p className="aviso-alerta no-imprimir">Última alerta, {formatoHora(x.alerta.ocurrido_en)}: {describirEvento(x.alerta, choferDe(x.asignacion_id), intermedio(x.asignacion_id))}</p>
              )}
              {x.total === 0 ? <p>Sin eventos todavía.</p> : (
                <div className="tabla-desplazable"><table>
                  <thead><tr><th>Hora</th><th>Qué pasó</th></tr></thead>
                  <tbody>
                    {(verTodo ? verTodo.eventos : x.ultimos).map((e) => filaEvento(e))}
                    {soloPdf.map((e) => filaEvento(e, true))}
                  </tbody>
                </table></div>
              )}
              {verTodo && verTodo.paginas > 1 && (
                <nav className="paginas-eventos no-imprimir" aria-label={`Páginas de eventos de ${placaDe(x.asignacion_id)}`}>
                  {verTodo.pagina > 1 && <Link href={`/misiones/${id}?eventos=${x.asignacion_id}&pag=${verTodo.pagina - 1}#eventos-${x.asignacion_id}`}>Más nuevos</Link>}
                  <span>Página {verTodo.pagina} de {verTodo.paginas}</span>
                  {verTodo.pagina < verTodo.paginas && <Link href={`/misiones/${id}?eventos=${x.asignacion_id}&pag=${verTodo.pagina + 1}#eventos-${x.asignacion_id}`}>Más antiguos</Link>}
                </nav>
              )}
            </div>
          );
        })}
        {ids.length === 0 && <p>Sin eventos todavía.</p>}
      </section>
    </>
  );
}

import { avisoSinAcceso } from '@/componentes/AccesoPantalla';
import AvisoLectura from '@/componentes/AvisoLectura';
import { diaCortoBo } from '@/lib/fechas';
import { nombrePais } from '@/lib/paises';
import { consultarPermisos } from '@/lib/permisosServidor';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { empresaPublica } from '@/lib/empresa';
import BotonCopiar from '@/componentes/BotonCopiar';
import CamposRespuesta from '@/componentes/CamposRespuesta';
import CamposPedirCamiones, { type TarifaAnterior, type TarifaReferencia, type VaHasta } from '@/componentes/CamposPedirCamiones';
import { cargarTiposTarifa, nombreTipoTarifa, TIPOS_BASE } from '@/lib/tarifas';
import FormularioAccion from '@/componentes/FormularioAccion';
import { Req } from '@/componentes/Obligatorio';
import { enlaceWhatsApp } from '@/lib/tipos';
import { ESTADO_ENVIO, formatoFecha, formatoToneladas, plural, resumenDespacho } from '@/lib/pedidos';
import { tramosPlaneados } from '@/lib/tramosPlaneados';
import {
  camionesCubiertos, ESTADO_SOLICITUD, fechaCarga, nombreSemaforoTramo2, semaforoTramo2, fechaHoraBolivia, formatoCosto, formatoTarifa, horaBolivia, NOMBRE_SEMAFORO, semaforo,
  textoWhatsApp, valorFechaHora, type FilaPrograma, type Solicitud,
} from '@/lib/programa';
import {
  agregarCamion, anularSolicitud, cerrarConPesoPrevisto, crearMisionEnvio, dividirEnvio, guardarRequerimiento, pasarSolicitudAEnvio, pedirCamiones, registrarAusencia,
  registrarEmbarque, registrarLlegada, responderSolicitud, unirCamionSolicitud,
} from '../acciones';
import { CAUSAS_DIVIDIR, camionesSinTarifa, divisionEnvio, estadoPorCamion } from '@/lib/controlDespacho';

export const dynamic = 'force-dynamic';

interface Camion {
  id: string; etapa: string; solicitud_id: string | null; llegada_fabrica: string | null; ausencia_causa: string | null;
  transportista_id: string; toneladas_cargadas: number | null; toneladas_declaradas: number | null; tramo: number;
  ticket_balanza: string | null; peso_bruto_kg: number | null; fin_carga: string | null;
  vehiculo: { placa: string } | null; conductor: { nombre: string; telefono: string | null } | null;
}
interface Opcion { id: string; transportista_id: string; nombre: string }


const ETAPA_CAMION: Record<string, string> = {
  programado: 'Programado', cargado: 'Cargado', en_ruta: 'En ruta', en_frontera: 'En frontera',
  cruzo_frontera: 'Cruzó frontera', entregado: 'Entregado', cancelado: 'Anulado',
};

/** Un envío del programa: requerimiento de camiones, pedidos por transportista, misión y camiones. */
export default async function PaginaEnvio({ params }: { params: Promise<{ envio: string }> }) {
  const { envio } = await params;
  const sinAcceso = await avisoSinAcceso(`/programa/${envio}`);
  if (sinAcceso) return sinAcceso;
  const supabase = await crearClienteServidor();
  const empresa = await empresaPublica();
  const [{ data: filas }, { data: dias }, { data: permisos }] = await Promise.all([
    supabase.rpc('resumen_programa', { p_desde: null, p_hasta: null, p_envio: envio }),
    supabase.rpc('dias_anticipacion_camiones'),
    consultarPermisos(supabase),
  ]);
  const f = ((filas ?? []) as FilaPrograma[])[0];
  if (!f) notFound();
  const hoy = new Date().toLocaleDateString('en-CA', { timeZone: 'America/La_Paz' });
  const luz = semaforo(f, hoy, Number(dias ?? 4));
  const luz2 = semaforoTramo2(f, hoy);
  const cubiertos = camionesCubiertos(f);
  const esLogistica = permisos.editaOperacion;
  const abierto = f.estado === 'pendiente' || f.estado === 'en_curso';
  const gestiona = esLogistica && abierto;

  const [{ data: sol }, { data: trans }, { data: cond }, { data: veh }, { data: fab }, { data: cam }] = await Promise.all([
    esLogistica
      ? supabase.from('solicitudes_camiones').select('*, hasta:ubicaciones(nombre), transportista:transportistas(razon_social, telefono, contacto)').eq('envio_id', envio).order('tramo').order('creado_en')
      : Promise.resolve({ data: [] }),
    gestiona ? supabase.from('transportistas').select('id, razon_social').order('razon_social') : Promise.resolve({ data: [] }),
    gestiona ? supabase.from('conductores').select('id, transportista_id, nombre').eq('activo', true).order('nombre') : Promise.resolve({ data: [] }),
    gestiona ? supabase.from('vehiculos').select('id, transportista_id, placa').order('placa') : Promise.resolve({ data: [] }),
    gestiona && !f.mision_id ? supabase.from('ubicaciones').select('id, nombre').eq('tipo', 'fabrica').order('nombre') : Promise.resolve({ data: [] }),
    f.mision_id
      ? supabase.from('asignaciones')
        .select('id, etapa, tramo, solicitud_id, llegada_fabrica, ausencia_causa, transportista_id, toneladas_cargadas, toneladas_declaradas, ticket_balanza, peso_bruto_kg, fin_carga, vehiculo:vehiculos(placa), conductor:conductores(nombre, telefono)')
        .eq('mision_id', f.mision_id).order('tramo').order('creado_en')
      : Promise.resolve({ data: [] }),
  ]);
  // Cierre con peso previsto (Entrega 1): quién, cuándo y por qué.
  const { data: cierreData } = f.estado === 'en_curso' || f.estado === 'cumplido'
    ? await supabase.from('programa_envios').select('cierre_previsto_en, cierre_previsto_causa, por:usuarios!programa_envios_cierre_previsto_por_fkey(nombre)').eq('id', envio).maybeSingle()
    : { data: null };
  const cierre = cierreData as unknown as { cierre_previsto_en: string | null; cierre_previsto_causa: string | null; por: { nombre: string } | null } | null;
  const cierraConPrevisto = permisos.esAdmin || permisos.perfiles.includes('gerencia');
  const { data: tramosData } = f.mision_id
    ? await supabase.from('tramos').select('numero, lugar_inicio, transportista:transportistas(razon_social)').eq('mision_id', f.mision_id).gt('numero', 1).order('numero')
    : { data: [] };
  // Origen de la misión (si ya existe), destino del pedido, tipo de cambio y últimas tarifas por transportista.
  const [{ data: misionData }, { data: pedidoData }, { data: tc }, { data: previas }, { data: puntosData }, tipos, { data: tarifarioData }, { data: alertaData }] = await Promise.all([
    f.mision_id ? supabase.from('misiones').select('origen_id, origen:ubicaciones!misiones_origen_id_fkey(nombre)').eq('id', f.mision_id).maybeSingle() : Promise.resolve({ data: null }),
    gestiona ? supabase.from('pedidos').select('destino_id').eq('id', f.pedido_id).maybeSingle() : Promise.resolve({ data: null }),
    gestiona ? supabase.rpc('tipo_cambio_usd') : Promise.resolve({ data: null }),
    gestiona
      ? supabase.from('solicitudes_camiones')
        .select('transportista_id, tarifa, tarifa_tipo, moneda, creado_en, envio:programa_envios(pedido:pedidos(destino_id))')
        .not('tarifa', 'is', null).neq('estado', 'anulado').order('creado_en', { ascending: false }).limit(300)
      : Promise.resolve({ data: [] }),
    // Puntos de transbordo posibles: lugares de Bolivia del catálogo que no son fábrica.
    gestiona ? supabase.from('ubicaciones').select('id, nombre').neq('tipo', 'fabrica').eq('pais', 'BO').order('nombre') : Promise.resolve({ data: [] }),
    esLogistica ? cargarTiposTarifa(supabase) : Promise.resolve(TIPOS_BASE),
    // Tarifario vigente (si la migración aún no está, no hay referencias).
    gestiona
      ? supabase.from('tarifas_ruta').select('transportista_id, origen_id, hasta_id, tarifa, tarifa_tipo, moneda, vigente_desde')
        .lte('vigente_desde', hoy).or(`vigente_hasta.is.null,vigente_hasta.gte.${hoy}`)
      : Promise.resolve({ data: [] }),
    gestiona ? supabase.from('configuracion').select('valor').eq('clave', 'tarifa_alerta_pct').maybeSingle() : Promise.resolve({ data: null }),
  ]);
  const tarifario = ((tarifarioData ?? []) as TarifaReferencia[]).map((r) => ({ ...r, tarifa: Number(r.tarifa) }));
  const alertaPct = Number((alertaData as { valor: unknown } | null)?.valor ?? 10);
  const destinoId = (pedidoData as { destino_id: string } | null)?.destino_id ?? null;
  const anteriores: Record<string, TarifaAnterior> = {};
  for (const p of (previas ?? []) as unknown as {
    transportista_id: string; tarifa: number; tarifa_tipo: string; moneda: string; creado_en: string;
    envio: { pedido: { destino_id: string } | null } | null;
  }[]) {
    const mismoDestino = !!destinoId && p.envio?.pedido?.destino_id === destinoId;
    const ya = anteriores[p.transportista_id];
    // La lista viene de la más nueva a la más vieja: gana la primera al mismo destino; si no hay, la más nueva.
    if (ya && (ya.mismoDestino || !mismoDestino)) continue;
    anteriores[p.transportista_id] = {
      tarifa: Number(p.tarifa), tarifa_tipo: p.tarifa_tipo, moneda: p.moneda, mismoDestino,
      fecha: new Date(p.creado_en).toLocaleDateString('es-BO', { timeZone: 'America/La_Paz', day: '2-digit', month: '2-digit', year: 'numeric' }),
    };
  }
  const tipoCambio = Number(tc) > 0 ? Number(tc) : null;
  const tramosTransbordo = (tramosData ?? []) as unknown as { numero: number; lugar_inicio: string | null; transportista: { razon_social: string } | null }[];
  const solicitudes = (sol ?? []) as unknown as Solicitud[];
  const transportistas = (trans ?? []) as { id: string; razon_social: string }[];
  const conductores = (cond ?? []) as Opcion[];
  const vehiculos = ((veh ?? []) as { id: string; transportista_id: string; placa: string }[]).map((v) => ({ ...v, nombre: v.placa }));
  const fabricas = (fab ?? []) as { id: string; nombre: string }[];
  // I6 · Fábrica de origen que se propone: la planta de carga de la cotización del pedido (si es una planta).
  const { data: cargaData } = gestiona && !f.mision_id && fabricas.length > 1
    ? await supabase.from('pedidos').select('lugar_carga_id').eq('id', f.pedido_id).maybeSingle()
    : { data: null };
  const cargaPedido = (cargaData as { lugar_carga_id: string | null } | null)?.lugar_carga_id ?? null;
  const fabricaPropuesta = cargaPedido && fabricas.some((u) => u.id === cargaPedido) ? cargaPedido : '';
  const camionesTodos = (cam ?? []) as unknown as Camion[];
  const origenMision = (misionData as unknown as { origen: { nombre: string } | null } | null)?.origen?.nombre ?? null;
  const origenId = (misionData as { origen_id: string } | null)?.origen_id ?? (fabricas.length === 1 ? fabricas[0]!.id : null);
  const origen = origenMision ?? (fabricas.length === 1 ? fabricas[0]!.nombre : null);
  // Pedidos vivos por tramo y punto de transbordo del envío (todos los del tramo 1 van al mismo lugar).
  const vivas = solicitudes.filter((s) => s.estado === 'pedido' || s.estado === 'confirmado');
  const vivas1 = vivas.filter((s) => s.tramo !== 2);
  const vivas2 = vivas.filter((s) => s.tramo === 2);
  const conTransbordo = vivas1.find((s) => s.hasta_id);
  const transbordoNombre = conTransbordo?.hasta?.nombre ?? null;
  const abiertas1 = vivas1.map((s) => s.transportista_id);
  const abiertas2 = vivas2.map((s) => s.transportista_id);
  const puntos = (puntosData ?? []) as { id: string; nombre: string }[];
  const elAlto = puntos.find((x) => /el alto/i.test(x.nombre));
  const vaHasta: VaHasta = {
    puntos: puntos.filter((x) => x.nombre !== f.destino),
    defecto: vivas1.length > 0 ? (conTransbordo?.hasta_id ?? '') : f.destino_pais === 'PE' ? (elAlto?.id ?? '') : '',
    fijo: vivas1.length > 0,
    ayuda: vivas1.length > 0
      ? (transbordoNombre
        ? `Fijado: los otros camiones de este envío van hasta ${transbordoNombre} (transbordo). Todos los del tramo 1 van al mismo lugar.`
        : `Fijado: los otros camiones de este envío van directo a ${f.destino}. Una misión tiene un solo lugar de transbordo: para usar transbordo, anule antes esos pedidos.`)
      : f.destino_pais === 'PE'
        ? 'Envío a Perú: lo común es el transbordo en El Alto. Elija «Destino final» si el camión va directo.'
        : null,
  };
  const confirmados1 = vivas1.reduce((t, s) => t + (s.estado === 'confirmado' ? s.camiones_confirmados ?? 0 : 0), 0);
  const pedidos2 = vivas2.reduce((t, s) => t + s.camiones_pedidos, 0);
  const sinPedir2 = Math.max(0, (confirmados1 || f.camiones_necesarios) - pedidos2);
  const faltan = Math.max(0, f.camiones_necesarios - cubiertos);
  const sinPedir = Math.max(0, f.camiones_necesarios - f.camiones_pedidos);
  const necesarios = Math.max(1, f.camiones_necesarios);

  // Toneladas: programadas, enviadas (salieron de fábrica), entregadas y saldo por despachar.
  const tramos = await tramosPlaneados(supabase, [f.envio_id]);
  const { programadas, porCamion, enviadas, entregadas, enCamino, saldo, camionesSaldo, sinPeso, estimados, camionesSalidos, tnPesadas, tnEstimadas } =
    resumenDespacho(Number(f.toneladas), f.camiones_necesarios, camionesTodos, tramos.get(f.envio_id) ?? (f.transbordo ? 2 : 1));
  const rutaPedido = { origen: origen ?? 'Fábrica', destinoFinal: `${f.destino} (${nombrePais(f.destino_pais)})`, incoterm: f.incoterm, carga: formatoFecha(fechaCarga(f)), toneladasTexto: `≈ ${formatoToneladas(porCamion)} por camión` };
  const pct = (t: number) => (programadas > 0 ? Math.min(100, (t / programadas) * 100) : 0);
  const pctEntregadas = pct(entregadas);
  const pctEnCamino = Math.min(100 - pctEntregadas, pct(enCamino));

  const pedidosEspera = Math.max(0, f.camiones_pedidos - f.camiones_confirmados);
  const ausentesSinReemplazo = Math.max(0, f.camiones_confirmados - cubiertos);
  const segmentos = Array.from({ length: necesarios }, (_, i) =>
    i < f.camiones_asignados ? 'placa' : i < cubiertos ? 'confirmado' : i < cubiertos + pedidosEspera ? 'pedido' : 'falta');
  const enEspera = solicitudes.filter((s) => s.estado === 'pedido').length;
  // Control de despacho (reglas 3, 6 y 9).
  const vivosTramo1 = camionesTodos.filter((c) => c.tramo === 1 && c.etapa !== 'cancelado').length;
  const envioLleno = abierto && !!f.mision_id && vivosTramo1 >= f.camiones_necesarios;
  const { data: conCupoData } = gestiona && envioLleno
    ? await supabase.rpc('envios_con_cupo', { p_envio: envio })
    : { data: [] };
  const enviosConCupo = (conCupoData ?? []) as { envio_id: string; numero: number; toneladas: number; fecha_carga: string | null; entrega: string; necesarios: number; asignados: number; mision_id: string | null }[];
  const porCamionEstado = estadoPorCamion(camionesTodos);
  const division = divisionEnvio(camionesTodos, f.camiones_necesarios, fechaCarga(f), hoy);
  const sinTarifa = esLogistica ? camionesSinTarifa(camionesTodos) : [];
  const chipPedidos = faltan === 0
    ? { clase: 'chip-bien', texto: 'Completo' }
    : enEspera > 0 ? { clase: 'chip-dorado', texto: `${enEspera} en espera` } : { clase: 'chip-alerta', texto: `Faltan ${faltan}` };

  return (
    <>
    <AvisoLectura />
    <div className="pagina-envio">
      <div className="cabecera-pagina">
        <div>
          <p className="migas"><Link href="/programa">Programa</Link> › {f.pedido_codigo} · envío {f.numero}</p>
          <h1>
            {f.pedido_codigo} · envío {f.numero} <span className={`etiqueta envio-${f.estado}`}>{ESTADO_ENVIO[f.estado] ?? f.estado}</span>
          </h1>
          <p className="ayuda">{f.cliente} · {f.producto}{f.orden_compra ? ` · OC ${f.orden_compra}` : ''}</p>
        </div>
        <div className="botones">
          <Link className="enlace-plantilla" href={`/pedidos/${f.pedido_id}`}>
            <Icono d="M9 5H7a2 2 0 0 0-2 2v12a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2V7a2 2 0 0 0-2-2h-2M9 5a2 2 0 0 0 2 2h2a2 2 0 0 0 2-2M9 5a2 2 0 0 1 2-2h2a2 2 0 0 1 2 2M9 12h6M9 16h6" />Ver el pedido
          </Link>
          <span className={`chip-semaforo grande luz-${luz}`}>
            {(luz === 'rojo' || luz === 'parcial') && <Icono d="M10.3 3.9 1.8 18a2 2 0 0 0 1.7 3h17a2 2 0 0 0 1.7-3L13.7 3.9a2 2 0 0 0-3.4 0zM12 9v4M12 17h.01" />}
            {NOMBRE_SEMAFORO[luz]}
          </span>
        </div>
      </div>

      <dl className="franja-envio">
        <div><dt>Carga en fábrica</dt><dd>{fechaCorta(fechaCarga(f))}{f.presentacion ? ` · ${horaBolivia(f.presentacion)}` : ''}</dd>
          {!f.fecha_carga && <dd className="sub-dato">Sin fecha de carga: se usa la de entrega</dd>}</div>
        <div><dt>Entrega vigente</dt><dd>{fechaCorta(f.entrega_vigente)}</dd>
          {f.entrega_comprometida && f.entrega_comprometida !== f.entrega_vigente && <dd className="sub-dato">Comprometida {formatoFecha(f.entrega_comprometida)}</dd>}</div>
        <div className="ancho"><dt>Entrega</dt><dd><span className="incoterm">{f.incoterm}</span> {f.destino} ({nombrePais(f.destino_pais)})</dd></div>
        <div><dt>Toneladas</dt><dd>{formatoToneladas(Number(f.toneladas))}</dd></div>
        <div><dt>Costo del flete</dt><dd className={f.costo && Object.keys(f.costo).length ? undefined : 'sin-dato'}>{f.costo && Object.keys(f.costo).length ? formatoCosto(f.costo) : 'Sin tarifa'}</dd></div>
        {f.incoterm === 'FOB' && <div><dt>Embarque (puerto)</dt><dd>{formatoFecha(f.embarque_fecha)}</dd></div>}
        <div><dt>Misión</dt><dd>{f.mision_id ? <Link href={`/misiones/${f.mision_id}`}>{f.mision_codigo}</Link> : <span className="sin-dato">Aún no creada</span>}</dd></div>
      </dl>

      <div className="columnas-envio">
        <div className="pasos-envio">
          {gestiona && (
            <section className="tarjeta tarjeta-paso">
              <CabezaPaso icono="M9 5H7a2 2 0 0 0-2 2v12a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2V7a2 2 0 0 0-2-2h-2M9 5a2 2 0 0 0 2 2h2a2 2 0 0 0 2-2M9 5a2 2 0 0 1 2-2h2a2 2 0 0 1 2 2"
                numero={1} titulo="Requerimiento" detalle="Cuántos camiones hacen falta y a qué hora se presentan" chip={f.presentacion ? { clase: 'chip-bien', texto: 'Listo' } : null} />
              <FormularioAccion accion={guardarRequerimiento.bind(null, envio)} boton="Guardar" claseBoton="boton secundario" clase="form-requerimiento">
                <label>Camiones necesarios
                  <input name="camiones" type="number" min={1} max={60} inputMode="numeric" defaultValue={f.camiones_necesarios} />
                </label>
                <label>Presentación en fábrica
                  <input name="presentacion" type="datetime-local" defaultValue={valorFechaHora(f.presentacion) || `${fechaCarga(f)}T07:00`} />
                </label>
              </FormularioAccion>
              <p className="ayuda-campo">Estimado con 29 t por camión. La hora es de Bolivia y cada pedido a un transportista puede cambiarla.</p>
            </section>
          )}

          {esLogistica && (
            <section className="tarjeta tarjeta-paso" id="pedidos">
              <CabezaPaso tono="oro" numero={2} icono="M1 3h15v13H1zM16 8h4l3 3v5h-7zM5.5 21a2.5 2.5 0 1 0 0-5 2.5 2.5 0 0 0 0 5zM18.5 21a2.5 2.5 0 1 0 0-5 2.5 2.5 0 0 0 0 5z"
                titulo="Pedidos a transportistas"
                detalle={solicitudes.length === 0
                  ? 'Pida camiones y registre la respuesta de cada transportista'
                  : [enEspera > 0 && `${plural(enEspera, 'pedido esperando', 'pedidos esperando')} respuesta`, sinPedir > 0 && `faltan ${plural(sinPedir, 'camión', 'camiones')} por pedir`].filter(Boolean).join(' · ') || 'Todos los camiones pedidos'}
                chip={chipPedidos} />
              {solicitudes.map((s) => {
                const propios = camionesTodos.filter((c) => c.solicitud_id === s.id);
                const t2 = s.tramo === 2;
                const vivos = propios.filter((c) => c.etapa !== 'cancelado');
                const libres = s.estado === 'confirmado' ? (s.camiones_confirmados ?? 0) - vivos.length : 0;
                const mensaje = textoWhatsApp(f, s, origen, transbordoNombre, tipos, empresa.nombre_corto);
                const wa = enlaceWhatsApp(s.transportista?.telefono, mensaje);
                const nombre = s.transportista?.razon_social ?? 'Transportista';
                const formulario = (
                  <FormularioAccion accion={responderSolicitud.bind(null, s.id, envio)} boton={s.estado === 'pedido' ? 'Registrar respuesta' : 'Guardar corrección'} clase="form-respuesta">
                    <CamposRespuesta
                      pedidos={s.camiones_pedidos}
                      confirmados={s.camiones_confirmados}
                      actual={{ tarifa: s.tarifa == null ? null : Number(s.tarifa), tarifa_tipo: s.tarifa_tipo, moneda: s.moneda }}
                      pedida={s.respondido_en && s.tarifa_pedida != null
                        ? { tarifa: Number(s.tarifa_pedida), tarifa_tipo: s.tarifa_tipo_pedida ?? s.tarifa_tipo, moneda: s.moneda_pedida ?? s.moneda }
                        : null}
                      tipos={tipos}
                      toneladasPorCamion={porCamion}
                      tipoCambio={tipoCambio}
                      nota={s.nota_respuesta ?? null}
                    />
                  </FormularioAccion>
                );
                const anular = vivos.length === 0 && (
                  <FormularioAccion accion={anularSolicitud.bind(null, s.id, envio)} boton="Anular este pedido" claseBoton="enlace-boton" clase="form-anular"
                    confirmar={`¿Anular el pedido de ${plural(s.camiones_pedidos, 'camión', 'camiones')} a ${nombre}? Avísele también por WhatsApp.`}><span /></FormularioAccion>
                );
                return (
                  <article key={s.id} className={`solicitud solicitud-${s.estado}`}>
                    <header className="cabeza-solicitud">
                      <span className="inicial-cliente tono-3" aria-hidden="true">{iniciales(nombre)}</span>
                      <div className="nombre-solicitud">
                        <h3>{nombre}</h3>
                        <span className="sub-dato">
                          {s.transportista?.contacto && s.transportista.contacto !== nombre ? `${s.transportista.contacto} · ` : ''}
                          {s.transportista?.telefono
                            ? <a href={`tel:${s.transportista.telefono.replace(/[^0-9+]/g, '')}`}>{s.transportista.telefono}</a>
                            : 'Sin teléfono'}
                          {' · '}pedido {fechaHoraBolivia(s.creado_en)}
                        </span>
                      </div>
                      <span className={`etiqueta solicitud-${s.estado}`}>{ESTADO_SOLICITUD[s.estado]}</span>
                    </header>
                    {(s.tramo === 2 || s.hasta || transbordoNombre) && (
                      <p className="tramo-solicitud">
                        {s.tramo === 2
                          ? <><strong>Tramo 2</strong> · {transbordoNombre ?? 'transbordo'} → {f.destino}</>
                          : <><strong>Tramo 1</strong> · {origen ?? 'Fábrica'} → {s.hasta ? `${s.hasta.nombre} (transbordo)` : f.destino}</>}
                      </p>
                    )}
                    <dl className="datos-solicitud">
                      <div><dt>Pedidos</dt><dd>{plural(s.camiones_pedidos, 'camión', 'camiones')}</dd></div>
                      <div><dt>Confirmados</dt><dd className={s.camiones_confirmados == null ? 'sin-dato' : undefined}>{s.camiones_confirmados != null ? s.camiones_confirmados : 'Sin respuesta'}</dd></div>
                      <div><dt>{s.respondido_en ? 'Tarifa acordada' : 'Tarifa pedida'}</dt><dd>{formatoTarifa(s, tipos)}</dd></div>
                      {s.respondido_en && s.tarifa_pedida != null
                        && (Number(s.tarifa_pedida) !== Number(s.tarifa) || s.tarifa_tipo_pedida !== s.tarifa_tipo || s.moneda_pedida !== s.moneda) && (
                        <div><dt>Se pidió</dt><dd>{formatoTarifa({ tarifa: s.tarifa_pedida, tarifa_tipo: s.tarifa_tipo_pedida ?? s.tarifa_tipo, moneda: (s.moneda_pedida ?? s.moneda) as 'BOB' | 'USD' }, tipos)}</dd></div>
                      )}
                      <div><dt>{t2 ? 'Presentación' : 'Presentación en fábrica'}</dt><dd>{s.presentacion ? fechaHoraBolivia(s.presentacion) : t2 ? 'A coordinar' : fechaHoraBolivia(f.presentacion)}</dd></div>
                    </dl>
                    {(s.nota || s.nota_respuesta) && (
                      <div className="notas-solicitud">
                        {s.nota && <p><strong>Nota del pedido:</strong> {s.nota}</p>}
                        {s.nota_respuesta && <p><strong>Nota de la respuesta:</strong> {s.nota_respuesta}</p>}
                      </div>
                    )}

                    {gestiona && s.estado === 'pedido' && (
                      <>
                        <div className="paso-solicitud">
                          <div className="cabeza-paso-solicitud">
                            <span className="numero-paso">1</span>
                            <h4>Envíe el pedido por WhatsApp</h4>
                            <BotonCopiar texto={mensaje} etiqueta="Copiar" clase="boton secundario boton-chico" />
                            {wa && <a className="boton boton-whatsapp boton-chico" target="_blank" rel="noreferrer" href={wa}>Abrir WhatsApp</a>}
                          </div>
                          <pre className="mensaje-whatsapp">{mensaje}</pre>
                          {!wa && <span className="ayuda-campo">Sin teléfono con código de país: copie el mensaje.</span>}
                        </div>
                        <div className="paso-solicitud">
                          <div className="cabeza-paso-solicitud">
                            <span className="numero-paso">2</span>
                            <h4>Registre la respuesta del transportista</h4>
                          </div>
                          {formulario}
                          {anular}
                        </div>
                      </>
                    )}
                    {gestiona && (s.estado === 'confirmado' || s.estado === 'rechazado') && (
                      <details className="agregar corregir-respuesta"><summary>Corregir la respuesta</summary>{formulario}{anular}</details>
                    )}
                    {gestiona && !t2 && envioLleno && vivos.length === 0 && (s.estado === 'pedido' || s.estado === 'confirmado') && enviosConCupo.length > 0 && (
                      <details className="agregar corregir-respuesta">
                        <summary>Pasar este pedido a otro envío</summary>
                        <FormularioAccion accion={pasarSolicitudAEnvio.bind(null, s.id, envio)} boton="Pasar al envío elegido" claseBoton="boton secundario">
                          <label>Envío con cupo <Req />
                            <select name="envio_destino" required defaultValue={enviosConCupo.length === 1 ? enviosConCupo[0]!.envio_id : ''}>
                              <option value="">Seleccione…</option>
                              {enviosConCupo.map((o) => (
                                <option key={o.envio_id} value={o.envio_id}>
                                  Envío {o.numero} · {formatoToneladas(Number(o.toneladas))} · carga {formatoFecha(o.fecha_carga ?? o.entrega)} · {o.asignados} de {o.necesarios} camiones
                                </option>
                              ))}
                            </select>
                          </label>
                          <p className="ayuda-campo">Este envío ya está completo: el pedido a {nombre} y su tarifa pasan al envío elegido.</p>
                        </FormularioAccion>
                      </details>
                    )}

                    {(propios.length > 0 || (gestiona && s.estado === 'confirmado')) && (
                      <div className="camiones-solicitud">
                        <h4>Camiones ({vivos.length} de {s.camiones_confirmados ?? 0})</h4>
                        {propios.length > 0 && (
                          <div className="tabla-desplazable"><table className="tabla-tarjetas">
                            <thead><tr><th>Placa</th><th>Chofer</th><th>Estado</th><th>{t2 ? 'Sale de' : 'Llegada a fábrica'}</th><th>{t2 ? 'Toneladas declaradas' : 'Peso de balanza'}</th>{gestiona && <th><span className="solo-lector">Acciones</span></th>}</tr></thead>
                            <tbody>{propios.map((c) => (
                              <tr key={c.id} className={c.etapa === 'cancelado' ? 'inactivo' : undefined}>
                                <td>{c.vehiculo?.placa}</td>
                                <td data-etiqueta="Chofer">{c.conductor?.nombre}</td>
                                <td data-etiqueta="Estado">
                                  <span className={`etiqueta ${c.etapa}`}>{c.ausencia_causa ? 'No se presentó' : ETAPA_CAMION[c.etapa] ?? c.etapa}</span>
                                  {c.ausencia_causa && <div className="ayuda-campo">{c.ausencia_causa}</div>}
                                </td>
                                <td data-etiqueta={t2 ? 'Sale de' : 'Llegada a fábrica'}>{t2 ? transbordoNombre ?? 'Transbordo' : c.llegada_fabrica ? fechaHoraBolivia(c.llegada_fabrica) : '—'}</td>
                                <td data-etiqueta={t2 ? 'Toneladas declaradas' : 'Peso de balanza'}>
                                  {t2 ? (c.toneladas_declaradas != null ? formatoToneladas(Number(c.toneladas_declaradas)) : 'Se anotan en el transbordo') : c.etapa === 'cancelado' ? '—' : (
                                    <>
                                      {c.toneladas_cargadas != null
                                        ? <strong>{formatoToneladas(Number(c.toneladas_cargadas))}</strong>
                                        : c.etapa !== 'programado' && <span className="etiqueta sin-peso">Salió sin peso</span>}
                                      {esLogistica && f.mision_id && (
                                        <Link className="enlace-secundario enlace-balanza" href={`/misiones/${f.mision_id}#carga-${c.id}`}>
                                          {c.toneladas_cargadas != null ? 'Ver o corregir balanza' : 'Registrar balanza'}
                                        </Link>
                                      )}
                                    </>
                                  )}
                                </td>
                                {gestiona && (
                                  <td>
                                    {!t2 && c.etapa === 'programado' && !c.llegada_fabrica && (
                                      <div className="acciones-camion">
                                        <FormularioAccion accion={registrarLlegada.bind(null, c.id, envio)} boton="Llegó a fábrica" claseBoton="boton secundario"
                                          confirmar={`¿Registrar que el camión ${c.vehiculo?.placa ?? ''} llegó a fábrica ahora? La hora no se puede cambiar después.`}><span /></FormularioAccion>
                                        <details>
                                          <summary>No se presentó</summary>
                                          <FormularioAccion accion={registrarAusencia.bind(null, c.id, envio)} boton="Registrar ausencia" claseBoton="boton peligro">
                                            <label>Causa <Req /><input name="causa" required maxLength={300} placeholder="No avisó, avería, otro viaje…" /></label>
                                          </FormularioAccion>
                                        </details>
                                      </div>
                                    )}
                                  </td>
                                )}
                              </tr>
                            ))}</tbody>
                          </table></div>
                        )}
                        {gestiona && s.estado === 'confirmado' && libres > 0 && f.mision_id && (
                          <FormularioAccion accion={agregarCamion.bind(null, s.id, envio)} boton="Agregar camión" claseBoton="boton secundario">
                            <div className="rejilla">
                              <label>Camión (placa) <Req />
                                <select name="vehiculo_id" required defaultValue="">
                                  <option value="">Seleccione…</option>
                                  {vehiculos.filter((v) => v.transportista_id === s.transportista_id).map((v) => <option key={v.id} value={v.id}>{v.nombre}</option>)}
                                </select>
                              </label>
                              <label>Chofer <Req />
                                <select name="conductor_id" required defaultValue="">
                                  <option value="">Seleccione…</option>
                                  {conductores.filter((c) => c.transportista_id === s.transportista_id).map((c) => <option key={c.id} value={c.id}>{c.nombre}</option>)}
                                </select>
                              </label>
                            </div>
                            <label className="casilla"><input type="checkbox" name="asignar_igual" /> Asignar igual si ya está en otro viaje</label>
                            {envioLleno && !t2 && (
                              <>
                                <p className="aviso-envio-completo">
                                  <strong>El envío ya tiene sus {plural(f.camiones_necesarios, 'camión', 'camiones')}.</strong>
                                  {enviosConCupo.length > 0
                                    ? <> Si el camión es del saldo, cárguelo en el envío {enviosConCupo.map((o) => o.numero).join(' o ')}.</>
                                    : null}
                                  {' '}Para sumarlo aquí, escriba la causa: el envío pasará a {plural(vivosTramo1 + 1, 'camión', 'camiones')}.
                                </p>
                                <input type="hidden" name="envio_completo" value="1" />
                                <label>Causa del camión de más <Req />
                                  <input name="causa_extra" required minLength={5} maxLength={300} placeholder="Por ejemplo: el cliente pidió 29 t más" />
                                </label>
                              </>
                            )}
                            <p className="ayuda-campo">Faltan {plural(libres, 'camión', 'camiones')} de este transportista. ¿No aparece la placa o el chofer? Regístrelo en <Link href="/catalogos">Catálogos</Link>.</p>
                          </FormularioAccion>
                        )}
                        {gestiona && s.estado === 'confirmado' && libres > 0 && !f.mision_id && (
                          <FormularioAccion accion={crearMisionEnvio.bind(null, envio, f.pedido_id)} boton="Crear misión" claseBoton="boton secundario">
                            <p className="ayuda-campo" style={{ marginTop: 0 }}>Para cargar placas y choferes, primero cree la misión del envío (una sola por envío).</p>
                            {fabricas.length > 1 && (
                              <label>Fábrica de origen <Req />
                                <select name="origen_id" required defaultValue={fabricaPropuesta}>
                                  <option value="">Seleccione…</option>
                                  {fabricas.map((u) => <option key={u.id} value={u.id}>{u.nombre}</option>)}
                                </select>
                              </label>
                            )}
                          </FormularioAccion>
                        )}
                      </div>
                    )}
                  </article>
                );
              })}

              {sinTarifa.length > 0 && (
                <div className="camiones-sin-tarifa" id="sin-tarifa">
                  <h3><span className="etiqueta sin-peso">Sin tarifa</span> {plural(sinTarifa.length, 'camión no está unido', 'camiones no están unidos')} a un pedido al transportista</h3>
                  <p className="ayuda-campo">Se agregaron desde la misión sin un pedido confirmado: no suman al costo del flete. Únalos al pedido de su transportista.</p>
                  <ul>
                    {sinTarifa.map((c) => {
                      const opciones = solicitudes.filter((x) => x.estado === 'confirmado' && x.transportista_id === c.transportista_id && (x.tramo ?? 1) === c.tramo);
                      return (
                        <li key={c.id}>
                          <strong>{c.vehiculo?.placa ?? 'Camión'}</strong> · {c.conductor?.nombre ?? 'sin chofer'} · tramo {c.tramo}
                          {gestiona && opciones.length > 0 ? (
                            <FormularioAccion accion={unirCamionSolicitud.bind(null, c.id, envio)} boton="Unir a su pedido" claseBoton="boton secundario boton-chico" clase="form-unir">
                              <select name="solicitud_id" required defaultValue={opciones.length === 1 ? opciones[0]!.id : ''} aria-label="Pedido del transportista">
                                <option value="">Seleccione el pedido…</option>
                                {opciones.map((x) => <option key={x.id} value={x.id}>{x.transportista?.razon_social ?? 'Transportista'} · {formatoTarifa(x, tipos)}</option>)}
                              </select>
                            </FormularioAccion>
                          ) : (
                            <span className="ayuda-campo"> · Registre abajo el pedido a su transportista con la tarifa acordada y luego únalo aquí.</span>
                          )}
                        </li>
                      );
                    })}
                  </ul>
                </div>
              )}

              {gestiona && (
                <details id="pedir" className="pedir-camiones" open={solicitudes.length === 0 || faltan > 0}>
                  <summary>
                    <Icono d="M12 8v8M8 12h8M12 22a10 10 0 1 0 0-20 10 10 0 0 0 0 20z" />
                    <span className="texto-pedir">
                      <strong>{vivas1.length > 0 ? 'Pedir camiones a otro transportista' : 'Pedir camiones a un transportista'}</strong>
                      <small>{sinPedir > 0 ? `Faltan ${plural(sinPedir, 'camión', 'camiones')} por pedir para cubrir ${formatoToneladas(Number(f.toneladas))}` : 'Ya se pidieron todos los camiones necesarios'}</small>
                    </span>
                  </summary>
                  <FormularioAccion accion={pedirCamiones.bind(null, envio)} boton="Registrar pedido" clase="form-pedir">
                    <CamposPedirCamiones
                      ruta={rutaPedido}
                      vaHasta={vaHasta}
                      transportistas={transportistas}
                      abiertas={abiertas1}
                      camionesSugeridos={Math.max(1, sinPedir || faltan)}
                      presentacionEnvio={fechaHoraBolivia(f.presentacion)}
                      toneladasPorCamion={porCamion}
                      tipoCambio={tipoCambio}
                      anteriores={anteriores}
                      tipos={tipos}
                      tarifario={tarifario}
                      lugares={{ origenId, destinoId }}
                      alertaPct={alertaPct}
                    />
                  </FormularioAccion>
                </details>
              )}

              {gestiona && transbordoNombre && (
                <details id="pedir-tramo2" className="pedir-camiones" open={vivas2.length === 0 || sinPedir2 > 0}>
                  <summary>
                    <Icono d="M12 8v8M8 12h8M12 22a10 10 0 1 0 0-20 10 10 0 0 0 0 20z" />
                    <span className="texto-pedir">
                      <strong>Pedir camiones para el tramo 2: {transbordoNombre} → {f.destino}</strong>
                      <small>{sinPedir2 > 0 ? `Faltan ${plural(sinPedir2, 'camión', 'camiones')} por pedir` : 'Ya se pidieron todos los camiones del tramo 2'}</small>
                    </span>
                  </summary>
                  <FormularioAccion accion={pedirCamiones.bind(null, envio)} boton="Registrar pedido del tramo 2" clase="form-pedir">
                    <CamposPedirCamiones
                      tramo={2}
                      transbordo={transbordoNombre}
                      ruta={rutaPedido}
                      transportistas={transportistas}
                      abiertas={abiertas2}
                      camionesSugeridos={Math.max(1, sinPedir2)}
                      presentacionEnvio={fechaHoraBolivia(f.presentacion)}
                      toneladasPorCamion={porCamion}
                      tipoCambio={tipoCambio}
                      anteriores={anteriores}
                      tipos={tipos}
                      tarifario={tarifario}
                      lugares={{ origenId: conTransbordo?.hasta_id ?? null, destinoId }}
                      alertaPct={alertaPct}
                    />
                  </FormularioAccion>
                </details>
              )}
            </section>
          )}

          {gestiona && division.sugerir && (
            <section className="tarjeta tarjeta-paso aviso-dividir" id="dividir">
              <CabezaPaso tono="oro" icono="M16 3h5v5M8 3H3v5M21 3l-7 7M3 3l7 7M12 22v-8"
                titulo="Dividir envío"
                detalle={`La carga era el ${formatoFecha(fechaCarga(f))}: cargó ${division.cargados} de ${f.camiones_necesarios} camiones. El saldo pasa a un envío nuevo.`}
                chip={{ clase: 'chip-alerta', texto: `Faltan ${division.faltan}` }} />
              <FormularioAccion accion={dividirEnvio.bind(null, envio, f.pedido_id)} boton="Dividir envío" claseBoton="boton"
                confirmar={`¿Dividir el envío ${f.numero}? Queda con los ${division.cargados} camiones cargados y el saldo pasa a un envío nuevo del pedido.`}>
                <div className="rejilla">
                  <label>Carga del envío nuevo <Req />
                    <input name="carga" type="date" required min={hoy} defaultValue={hoy} />
                  </label>
                  <label>Entrega del envío nuevo <Req />
                    <input name="entrega" type="date" required min={hoy} defaultValue={f.entrega_vigente >= hoy ? f.entrega_vigente : ''} />
                  </label>
                  <label>Causa <Req />
                    <select name="causa" required defaultValue="">
                      <option value="">Seleccione…</option>
                      {CAUSAS_DIVIDIR.map((c) => <option key={c.valor} value={c.valor}>{c.texto}</option>)}
                    </select>
                  </label>
                </div>
                <label>Nota (obligatoria si es del cliente, «Otra» o si pasa la fecha límite)
                  <input name="nota" maxLength={300} placeholder="Quién lo pidió o qué pasó" />
                </label>
                <p className="ayuda-campo">El envío {f.numero} queda con el peso de sus camiones cargados y se cierra cuando lleguen. Los camiones del saldo se piden en el envío nuevo.</p>
              </FormularioAccion>
            </section>
          )}

          {gestiona && (
            <section className="tarjeta tarjeta-paso">
              <CabezaPaso tono="cafe" numero={3} icono="M3 11l19-9-9 19-2-8-8-2z" titulo="Misión del envío"
                detalle="Agrupa los camiones confirmados para seguirlos en el tablero"
                chip={f.mision_id ? { clase: 'chip-bien', texto: f.mision_codigo ?? 'Creada' } : { clase: 'chip-neutro', texto: 'Pendiente' }} />
              {f.mision_id ? (
                <p>
                  El envío se despacha con la misión <Link href={`/misiones/${f.mision_id}`}>{f.mision_codigo}</Link>.
                  Allí están el seguimiento, la invitación para cada chofer y los documentos.
                </p>
              ) : null}
              {f.mision_id && (
                tramosTransbordo.length > 0 ? (
                  <div className="estado-transbordo">
                    <strong>Con transbordo</strong>
                    <ul>{tramosTransbordo.map((t) => (
                      <li key={t.numero}>Tramo {t.numero}: {t.transportista?.razon_social ?? 'empresa por definir'}{t.lugar_inicio ? ` · desde ${t.lugar_inicio}` : ''}</li>
                    ))}</ul>
                    <Link className="enlace-secundario" href={`/misiones/${f.mision_id}`}>Ver o agregar camiones del transbordo</Link>
                  </div>
                ) : (
                  <div className={f.destino_pais === 'PE' ? 'aviso-transbordo' : 'estado-transbordo'}>
                    <div>
                      <strong>{f.destino_pais === 'PE' ? '¿La carga pasa a otro camión en El Alto?' : 'Sin transbordo'}</strong>
                      <span>Si la carga cambia de camión en el camino, registre el transbordo con la empresa del tramo 2 antes de que el camión llegue.</span>
                    </div>
                    <Link className="boton secundario" href={`/misiones/${f.mision_id}?transbordo=1#agregar-transbordo`}>Agregar transbordo</Link>
                  </div>
                )
              )}
              {!f.mision_id && (
                <FormularioAccion accion={crearMisionEnvio.bind(null, envio, f.pedido_id)} boton="Crear misión">
                  <p className="ayuda" style={{ marginTop: 0 }}>Toma el cliente, destino, producto, toneladas y fecha comprometida del envío. Se crea una sola misión por envío.</p>
                  {fabricas.length > 1 && (
                    <label>Fábrica de origen <Req />
                      <select name="origen_id" required defaultValue={fabricaPropuesta}>
                        <option value="">Seleccione…</option>
                        {fabricas.map((u) => <option key={u.id} value={u.id}>{u.nombre}</option>)}
                      </select>
                    </label>
                  )}
                </FormularioAccion>
              )}
            </section>
          )}

          {esLogistica && f.incoterm === 'FOB' && f.estado !== 'cancelado' && (
            <section className="tarjeta tarjeta-paso">
              <h2>Embarque en el puerto (FOB)</h2>
              <FormularioAccion accion={registrarEmbarque.bind(null, envio)} boton="Guardar fecha de embarque" claseBoton="boton secundario">
                <label>Fecha de embarque que informó el agente de carga
                  <input name="embarque" type="date" defaultValue={f.embarque_fecha ?? ''} style={{ maxWidth: 220 }} />
                </label>
              </FormularioAccion>
            </section>
          )}
        </div>

        <aside className="avance-envio">
          <section className="tarjeta tarjeta-avance avance-camiones-fijo">
            <div className="bloque-oscuro">
            <div className="cabeza-avance">
              <h2>Avance de camiones</h2>
              <span className={faltan === 0 ? 'texto-bien' : pedidosEspera > 0 ? 'texto-dorado' : 'texto-alerta'}>
                {faltan === 0 ? 'Completo' : pedidosEspera > 0 ? `${pedidosEspera} pedido${pedidosEspera === 1 ? '' : 's'} · faltan ${faltan}` : `Faltan ${faltan}`}
              </span>
            </div>
            <p className="cifra-avance"><strong>{cubiertos}</strong> de {f.camiones_necesarios} confirmados</p>
            {porCamionEstado.length > 0 && (
              <p className="estado-por-camion" aria-label="Estado de los camiones">
                {porCamionEstado.map((p) => <span key={p.etapa} className={`etiqueta ${p.etapa}`}>{p.texto}</span>)}
              </p>
            )}
            {ausentesSinReemplazo > 0 && (
              <p className="texto-alerta">{ausentesSinReemplazo === 1 ? '1 camión no se presentó y no tiene reemplazo.' : `${ausentesSinReemplazo} camiones no se presentaron y no tienen reemplazo.`}</p>
            )}
            {luz2 && <p><span className={`chip-semaforo luz-${luz2}`}>{nombreSemaforoTramo2(luz2, f)}</span></p>}
            <div className="segmentos-camiones" role="img"
              aria-label={`${cubiertos} de ${f.camiones_necesarios} camiones confirmados, ${f.camiones_asignados} con placa y chofer`}>
              {segmentos.map((t, i) => <span key={i} className={`seg-${t}`} />)}
            </div>
            </div>
            <ul className="leyenda-segmentos">
              <li><span className="seg-placa" aria-hidden="true" />Con placa</li>
              <li><span className="seg-confirmado" aria-hidden="true" />Confirmado</li>
              <li><span className="seg-pedido" aria-hidden="true" />Pedido</li>
              <li><span className="seg-falta" aria-hidden="true" />Falta</li>
            </ul>
            {abierto && faltan > 0 && (
              gestiona
                ? sinPedir > 0
                  ? <a className="boton boton-ancho" href="#pedir">
                      <Icono d="M1 3h15v13H1zM16 8h4l3 3v5h-7zM5.5 21a2.5 2.5 0 1 0 0-5 2.5 2.5 0 0 0 0 5zM18.5 21a2.5 2.5 0 1 0 0-5 2.5 2.5 0 0 0 0 5z" />
                      Pedir {plural(sinPedir, 'camión', 'camiones')}{f.camiones_pedidos > 0 ? ' más' : ''}
                    </a>
                  : <p className="ayuda-campo">Ya se pidieron todos: registre la respuesta de cada transportista.</p>
                : <p className="ayuda-campo">Logística está gestionando los camiones que faltan.</p>
            )}
          </section>

          <section className="tarjeta tarjeta-avance">
            <div className="cabeza-avance"><h2>Toneladas</h2></div>
            <div className="barra-avance barra-toneladas" role="img"
              aria-label={`${formatoToneladas(entregadas)} entregadas, ${formatoToneladas(enCamino)} en camino y ${formatoToneladas(saldo)} por despachar de ${formatoToneladas(programadas)}`}>
              <span className="barra-entregadas" style={{ width: `${pctEntregadas}%` }} />
              <span className="barra-en-camino" style={{ left: `${pctEntregadas}%`, width: `${pctEnCamino}%` }} />
            </div>
            <dl className="filas-toneladas">
              <div><dt>Programadas</dt><dd>{formatoToneladas(programadas)}</dd></div>
              <div><dt>Enviadas</dt><dd>{formatoToneladas(enviadas)}{camionesSalidos > 0 && (
                <small>{estimados > 0
                  ? `${formatoToneladas(tnPesadas)} pesadas · ${formatoToneladas(tnEstimadas)} previstas`
                  : plural(camionesSalidos, 'camión salió', 'camiones salieron')}</small>
              )}</dd></div>
              <div><dt>Entregadas</dt><dd>{formatoToneladas(entregadas)}{enCamino > 0 && <small>{formatoToneladas(enCamino)} en camino</small>}</dd></div>
              <div className={saldo > 0 ? 'saldo-envio' : 'saldo-envio completo'}>
                <dt>Saldo por despachar</dt>
                <dd>{formatoToneladas(saldo)}<small>{saldo > 0 ? `≈ ${plural(camionesSaldo, 'camión', 'camiones')} más` : 'Todo despachado'}</small></dd>
              </div>
            </dl>
            {estimados > 0 && (
              <p className="nota-estimado">
                {sinPeso > 0
                  ? <>{sinPeso === 1 ? '1 camión no tiene' : `${sinPeso} camiones no tienen`} peso: se {sinPeso === 1 ? `estima en ${formatoToneladas(porCamion)}` : `estiman en ${formatoToneladas(porCamion)} cada uno`}. </>
                  : <>{estimados === 1 ? '1 camión salió' : `${estimados} camiones salieron`} con el peso previsto, sin ticket de balanza. </>}
                Registre el peso de balanza en la misión: el envío no se da por cumplido hasta tenerlo.
              </p>
            )}
            {cierre?.cierre_previsto_en && (
              <p className="nota-estimado">
                Cerrado con el peso previsto{cierre.por ? ` por ${cierre.por.nombre}` : ''} el {fechaHoraBolivia(cierre.cierre_previsto_en)}. Causa: {cierre.cierre_previsto_causa}
              </p>
            )}
            {f.estado === 'en_curso' && f.mision_etapa === 'entregado' && estimados > 0 && !cierre?.cierre_previsto_en && cierraConPrevisto && (
              <FormularioAccion accion={cerrarConPesoPrevisto.bind(null, envio, f.pedido_id)} boton="Cerrar con peso previsto" claseBoton="boton secundario"
                confirmar="¿Cerrar el envío con el peso previsto? Quedará registrado con su nombre y la causa.">
                <label>Causa (obligatoria)
                  <input name="causa" required minLength={3} maxLength={300} placeholder="Por ejemplo: la balanza no funcionó ese día" />
                </label>
              </FormularioAccion>
            )}
          </section>
          {!esLogistica && <p className="ayuda">Logística pide y asigna los camiones. Aquí ve el avance y el costo total del flete.</p>}
        </aside>
      </div>
    </div>
    </>
  );
}

/** «Lun 30/11/2026» */
function fechaCorta(f: string) {
  return diaCortoBo(f.slice(0, 10));
}
function iniciales(nombre: string) {
  const p = nombre.trim().split(/\s+/).filter((x) => /^[\p{L}\d]/u.test(x));
  return ((p[0]?.[0] ?? '') + (p[1]?.[0] ?? '')).toUpperCase() || '?';
}
function Icono({ d }: { d: string }) {
  return (
    <svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false">
      <path d={d} />
    </svg>
  );
}
function CabezaPaso({ icono, titulo, detalle, chip, tono = 'verde', numero }: {
  icono: string; titulo: string; detalle: string; chip: { clase: string; texto: string } | null; tono?: 'verde' | 'oro' | 'cafe'; numero?: number;
}) {
  return (
    <header className="cabeza-paso">
      {numero
        ? <span className={`icono-paso numero-paso-envio icono-${tono}`} aria-hidden="true">{numero}</span>
        : <span className={`icono-paso icono-${tono}`}><Icono d={icono} /></span>}
      <div>
        {numero && <span className="sobre-titulo">Paso {numero}</span>}
        <h2>{titulo}</h2>
        <p>{detalle}</p>
      </div>
      {chip && <span className={`chip-paso ${chip.clase}`}>{chip.texto}</span>}
    </header>
  );
}

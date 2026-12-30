import { avisoSinAcceso, EnlacePantalla } from '@/componentes/AccesoPantalla';
import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import FormularioAccion from '@/componentes/FormularioAccion';
import EditorPrograma from '@/componentes/EditorPrograma';
import { Req } from '@/componentes/Obligatorio';
import { formatoHora } from '@/lib/tipos';
import {
  CAUSAS, COLUMNAS_DESPACHO, ESTADO_ENVIO, MOTIVOS_CIERRE, nombreEstadoPedido, formatoFecha, formatoToneladas, NOMBRE_HITO, NOMBRE_PRIORIDAD, nombreCausa, plural, PRIORIDADES, resumenDespacho, sumarDias, TOPE_URGENTES, type Prioridad,
  toneladasVivas, type CamionDespacho, type EnvioPedido,
} from '@/lib/pedidos';
import { nombreUbicacion, nombresComerciales } from '@/lib/pedidosServidor';
import { tramosPlaneados, ventaLocalReconocida } from '@/lib/tramosPlaneados';
import { calcularPedido } from '@/lib/cartera';
import { ajustarPedido, anotarOrdenCompra, cambiarFechaCarga, cambiarPrioridad, cancelarEnvio, cancelarPedido, cerrarPedido, confirmarPedido, fijarPresentacion, fijarPuntoMedicion, reprogramarEnvio, vincularCotizacion } from '../acciones';
import { esPunto, nombrePunto, PUNTOS, puntoSugerido } from '@/lib/causasFalla';
import { esPresentacion, NOMBRE_PRESENTACION, PRESENTACIONES, type Presentacion } from '@/lib/nuevoPedido';
import { codigoCotizacion } from '@/lib/cotizaciones';
import { consultarPermisos } from '@/lib/permisosServidor';
import ChipPrioridad from '@/componentes/ChipPrioridad';
import ChipFaltaCarga from '@/componentes/ChipFaltaCarga';
import { leerFaltaCarga, textoFaltaCarga } from '@/lib/documentosCarga';
import SeccionComercialPedido from '@/componentes/SeccionComercialPedido';
import PagosPedido from '@/componentes/PagosPedido';
import CreditoPedido from '@/componentes/CreditoPedido';
import RegularizacionPedido from './RegularizacionPedido';
import SituacionPedido from './SituacionPedido';
import VinculosDelPedido from './VinculosDelPedido';
import { leerVinculos } from '@/lib/pedidoVinculado';
import ReaperturaPedido, { type Reaperturas } from './ReaperturaPedido';

export const dynamic = 'force-dynamic';

interface Cambio {
  id: string; tipo: string; fecha_anterior: string | null; fecha_nueva: string | null;
  toneladas_anterior: number | null; toneladas_nueva: number | null; causa: string; nota: string | null;
  mueve_compromiso: boolean; creado_en: string; envio: { numero: number; pedido_id: string } | null;
}

interface CambioPedido {
  id: string; tipo: 'ajuste' | 'cierre'; toneladas_anterior: number | null; toneladas_nueva: number | null;
  desde_anterior: string | null; desde_nueva: string | null; hasta_anterior: string | null; hasta_nueva: string | null;
  causa: string; nota: string | null; saldo_toneladas: number | null; usuario_nombre: string | null; creado_en: string;
}

/** Causas que puede elegir el usuario: «Pedido del cliente» solo el administrador o el comercial del cliente. */
const opcionesCausa = (conCliente: boolean) => CAUSAS.filter((c) => conCliente || c.id !== 'cliente')
  .map((c) => <option key={c.id} value={c.id}>{c.nombre}</option>);

export default async function PaginaPedido({ params, searchParams }: { params: Promise<{ id: string }>; searchParams: Promise<{ cambiar?: string; aviso?: string }> }) {
  const { id } = await params;
  const sinAcceso = await avisoSinAcceso(`/pedidos/${id}`);
  if (sinAcceso) return sinAcceso;
  const { cambiar, aviso } = await searchParams;
  const supabase = await crearClienteServidor();
  const [{ data: p }, { data: cambiosData }, comerciales, { data: prioridadesData }, { data: urgentesData }, { data: cambiosPedidoData }, { data: permisos }] = await Promise.all([
    supabase.from('pedidos')
      .select('*, cliente:clientes(razon_social, nit_ruc), destino:ubicaciones!pedidos_destino_id_fkey(nombre, ciudad, pais, tipo), lugar_incoterm:ubicaciones!pedidos_lugar_incoterm_id_fkey(nombre, ciudad, pais), envios:programa_envios(id, numero, toneladas, fecha_carga_planificada, entrega_comprometida, entrega_vigente, estado, camiones_necesarios)')
      .eq('id', id).maybeSingle(),
    supabase.from('cambios_compromiso')
      .select('id, tipo, fecha_anterior, fecha_nueva, toneladas_anterior, toneladas_nueva, causa, nota, mueve_compromiso, creado_en, envio:programa_envios!inner(numero, pedido_id)')
      .eq('envio.pedido_id', id)
      .order('creado_en', { ascending: false }),
    nombresComerciales(),
    // Historial de prioridad (si la migración aún no está aplicada, la consulta falla y queda vacío).
    supabase.from('cambios_prioridad').select('id, anterior, nueva, motivo, usuario_nombre, creado_en').eq('pedido_id', id).order('creado_en', { ascending: false }),
    supabase.from('pedidos').select('id').eq('prioridad', 'urgente').in('estado', ['borrador', 'confirmado', 'en_ejecucion']),
    supabase.from('cambios_pedido').select('id, tipo, toneladas_anterior, toneladas_nueva, desde_anterior, desde_nueva, hasta_anterior, hasta_nueva, causa, nota, saldo_toneladas, usuario_nombre, creado_en')
      .eq('pedido_id', id).order('creado_en', { ascending: false }),
    consultarPermisos(supabase),
  ]);
  if (!p) notFound();
  const historialPrioridad = (prioridadesData ?? []) as { id: string; anterior: string; nueva: string; motivo: string | null; usuario_nombre: string | null; creado_en: string }[];
  const otrosUrgentes = ((urgentesData ?? []) as { id: string }[]).filter((x) => x.id !== id).length;
  const conPrioridad = typeof p.prioridad === 'string';
  const ultimoCambio = historialPrioridad[0];
  const textoUltimoCambio = ultimoCambio
    ? `Último cambio: ${nombreCorto(ultimoCambio.anterior)} → ${nombreCorto(ultimoCambio.nueva)} · ${ultimoCambio.usuario_nombre ?? 'sin nombre'} · ${formatoHora(ultimoCambio.creado_en)}`
    : 'Sin cambios de prioridad desde que se creó el pedido.';
  const [{ data: puede }, { data: programa }, { data: reaperturas }, { data: vinculos }] = await Promise.all([
    supabase.rpc('puede_editar_pedidos', { p_cliente: p.cliente_id }),
    supabase.rpc('puede_programar', { p_cliente: p.cliente_id }),
    // Una base sin 20280821000100 no la tiene: queda vacío y no se ofrece reabrir.
    supabase.rpc('pedido_reaperturas', { p_pedido: id }),
    // Ni una sin 20280827000200: no se ofrece crear uno a partir del cancelado.
    supabase.rpc('pedido_vinculos', { p_pedido: id }),
  ]);
  const todos = [...((p.envios ?? []) as EnvioPedido[])].sort((a, b) => a.numero - b.numero);
  const planificados = todos.filter((e) => e.estado === 'planificado');
  const cambios = (cambiosData ?? []) as unknown as Cambio[];
  const abierto = p.estado === 'confirmado' || p.estado === 'en_ejecucion';
  const puedeCambiarPrioridad = !!programa && (p.estado === 'borrador' || abierto);
  const editable = !!puede;
  const cambiosPedido = (cambiosPedidoData ?? []) as CambioPedido[];
  const esGerencia = permisos.perfiles.includes('gerencia');
  const hayEntregado = todos.some((e) => e.estado === 'cumplido');
  const hayEnCurso = todos.some((e) => e.estado === 'en_curso');
  const puedeCerrar = abierto && (editable || esGerencia);
  const programable = !!programa && (p.estado === 'borrador' || abierto);
  // Los planificados se editan en el editor; la tabla muestra los demás (o todos, si no puede programar).
  const envios = programable ? todos.filter((e) => e.estado !== 'planificado') : todos;
  const confirmadas = toneladasVivas(todos.filter((e) => e.estado !== 'planificado'));
  const hoy = new Date().toLocaleDateString('en-CA', { timeZone: 'America/La_Paz' });
  // Tolerancia del pedido (copiada del contrato o la cotización); sin dato, 3 %.
  const tolerancia = p.tolerancia_pct != null ? Number(p.tolerancia_pct) : 3;
  // O4 · Frontera de salida que viene de la cotización.
  const frontera = await nombreUbicacion(supabase, p.frontera_salida_id);
  // B4: el pedido debe coincidir con lo cotizado (dentro de la tolerancia). Logística no ve cotizaciones: queda vacío.
  const { data: lineaCot } = p.origen === 'cotizacion' || p.cotizacion_id
    ? await supabase.from('cotizacion_lineas').select('toneladas, cotizacion:cotizaciones(id, numero, anio)').eq('pedido_id', id).maybeSingle()
    : { data: null };
  const cotizado = lineaCot ? Number((lineaCot as { toneladas: number }).toneladas) : null;
  const cotLeida = (lineaCot as unknown as { cotizacion: { id: string; numero: number | null; anio: number | null } | null } | null)?.cotizacion ?? null;
  const cotizacion = cotLeida ? { id: cotLeida.id, numero: codigoCotizacion({ ...cotLeida, version: 1 }, false) } : null;
  // Pedido cargado a mano con una cotización aprobada del mismo cliente: se puede vincular (sin duplicar).
  const { data: vinculables } = editable && !p.cotizacion_id && p.estado !== 'cancelado'
    ? await supabase.rpc('cotizaciones_para_vincular', { p_pedido: id })
    : { data: null };
  const paraVincular = (vinculables ?? []) as { id: string; codigo: string; toneladas: number | null; incoterm: string; despacho_desde: string | null; despacho_hasta: string | null }[];
  const presentacionEditable = editable && (p.estado === 'borrador' || abierto) && !p.cerrado_en;
  const distintoCotizado = cotizado != null && Math.abs(Number(p.toneladas) - cotizado) > cotizado * (tolerancia / 100);
  const ultima = todos.filter((e) => e.estado !== 'cancelado').map((e) => e.entrega_vigente).sort().at(-1);
  const cambiables = !!programa && abierto && envios.some((e) => e.estado === 'pendiente' || e.estado === 'en_curso');
  // Lo despachado por envío (camiones de todos los tramos de la misión de cada envío).
  const idsEnvio = todos.filter((e) => e.estado !== 'planificado' && e.estado !== 'cancelado').map((e) => e.id);
  const { data: camData } = idsEnvio.length
    ? await supabase.from('asignaciones').select(`${COLUMNAS_DESPACHO}, mision:misiones!inner(envio_id)`).in('mision.envio_id', idsEnvio)
    : { data: [] };
  const camionesPorEnvio = new Map<string, CamionDespacho[]>();
  for (const c of (camData ?? []) as unknown as (CamionDespacho & { mision: { envio_id: string } | null })[]) {
    const k = c.mision?.envio_id;
    if (k) camionesPorEnvio.set(k, [...(camionesPorEnvio.get(k) ?? []), c]);
  }
  const [tramos, locales] = await Promise.all([tramosPlaneados(supabase, idsEnvio), ventaLocalReconocida(supabase, [id])]);
  const ventaLocal = locales.get(id) ?? 0;
  const despacho = new Map(todos.map((e) => [e.id, resumenDespacho(Number(e.toneladas), e.camiones_necesarios, camionesPorEnvio.get(e.id) ?? [], tramos.get(e.id) ?? 1)]));
  const vivos = todos.filter((e) => e.estado !== 'planificado' && e.estado !== 'cancelado');
  const pedidas = Number(p.toneladas);
  const enviadas = vivos.reduce((t, e) => t + (despacho.get(e.id)?.enviadas ?? 0), ventaLocal);
  const entregadas = vivos.reduce((t, e) => t + (despacho.get(e.id)?.entregadas ?? 0), ventaLocal);
  const estimados = vivos.reduce((t, e) => t + (despacho.get(e.id)?.estimados ?? 0), 0);
  const saldoPedido = Math.max(0, pedidas - enviadas);
  const sinProgramar = Math.max(0, pedidas - confirmadas - ventaLocal);
  const pctDe = (t: number) => (pedidas > 0 ? Math.min(100, (t / pedidas) * 100) : 0);
  // Riesgo del pedido con las mismas reglas que la lista de Pedidos y Reportes → Cartera.
  const { riesgos } = calcularPedido({
    id: p.id, codigo: p.codigo, orden_compra: p.orden_compra, estado: p.estado, incoterm: p.incoterm,
    toneladas: pedidas, tolerancia_pct: p.tolerancia_pct ?? null, entrega_hasta: p.entrega_hasta, cliente_id: p.cliente_id, cliente: p.cliente?.razon_social ?? '',
    producto: p.producto, destino: p.destino?.nombre ?? '',
    envios: todos.map((e) => ({
      id: e.id, numero: e.numero, toneladas: Number(e.toneladas), fecha_carga_planificada: e.fecha_carga_planificada,
      entrega_vigente: e.entrega_vigente, estado: e.estado, camiones_necesarios: e.camiones_necesarios ?? null,
      camiones: camionesPorEnvio.get(e.id) ?? [], tramos: tramos.get(e.id) ?? 1,
    })),
    venta_local: ventaLocal,
  }, hoy);
  const sugerir = [hoy, p.entrega_desde, ultima && sumarDias(ultima, 1)].filter(Boolean).sort().at(-1) as string;
  const plazoVencido = abierto && p.entrega_hasta < hoy && saldoPedido > 0;
  const faltaCarga = p.estado === 'borrador' || abierto ? (await leerFaltaCarga(supabase, [id])).get(id) ?? [] : [];

  return (
    <>
      <AvisoLectura />
      <p className="migas"><Link href="/pedidos">Pedidos</Link> › {p.codigo}</p>
      <section className="tarjeta">
        <div className="cabecera-seccion">
          <h1 style={{ margin: 0 }}>{p.codigo} <span className={`etiqueta pedido-${p.estado}`}>{nombreEstadoPedido(p.estado, p.cerrado_en)}</span> <ChipPrioridad prioridad={p.prioridad} titulo={p.prioridad_motivo} /> <ChipFaltaCarga faltan={faltaCarga} /></h1>
          {editable && p.estado === 'borrador' && (
            <div className="botones">
              <Link className="boton secundario" href={`/pedidos/${id}/editar`}>Editar</Link>
            </div>
          )}
        </div>
        <div className="cifras-toneladas cifras-pedido">
          <div><span>Pedidas</span><strong>{formatoToneladas(pedidas)}</strong><small>{p.entrega_desde ? `Del ${formatoFecha(p.entrega_desde)} al ${formatoFecha(p.entrega_hasta)}` : `Hasta el ${formatoFecha(p.entrega_hasta)}`}</small></div>
          <div><span>Programadas</span><strong>{formatoToneladas(confirmadas)}</strong><small>{sinProgramar > 0 ? `Falta programar ${formatoToneladas(sinProgramar)}` : (vivos.length === 1 ? '1 envío confirmado' : `${plural(vivos.length, 'envío', 'envíos')} confirmados`)}</small></div>
          <div><span>Enviadas</span><strong>{formatoToneladas(enviadas)}</strong><small>{formatoToneladas(entregadas)} entregadas{ventaLocal > 0 ? ` (${formatoToneladas(ventaLocal)} por venta local)` : ''}</small></div>
          <div className={saldoPedido > 0 ? 'cifra-saldo' : 'cifra-saldo completo'}><span>Saldo por despachar</span><strong>{formatoToneladas(saldoPedido)}</strong><small>{saldoPedido > 0 ? 'Falta salir de fábrica' : 'Todo despachado'}</small></div>
        </div>
        <div className="barra-avance barra-toneladas" role="img"
          aria-label={`${formatoToneladas(entregadas)} entregadas y ${formatoToneladas(Math.max(0, enviadas - entregadas))} en camino de ${formatoToneladas(pedidas)} pedidas`}>
          <span className="barra-entregadas" style={{ width: `${pctDe(entregadas)}%` }} />
          <span className="barra-en-camino" style={{ left: `${pctDe(entregadas)}%`, width: `${Math.min(100 - pctDe(entregadas), pctDe(Math.max(0, enviadas - entregadas)))}%` }} />
        </div>
        <SituacionPedido pedido={id} />
        {faltaCarga.length > 0 && (
          <div className="aviso-cotizado" role="status">
            Antes de cargar falta {textoFaltaCarga(faltaCarga)}. Puede producir y programar camiones.{' '}
            {cotizacion ? <Link href={`/pedidos/cotizaciones/${cotizacion.id}`}>Completarlo en la proforma</Link>
              : p.cotizacion_id ? 'Lo completa el comercial en la proforma.' : 'Suba los documentos en este pedido o vincúlelo con su proforma.'}
          </div>
        )}
        {plazoVencido && (
          <div className="mensaje-error aviso-plazo-vencido" role="status">
            <strong>El plazo venció el {formatoFecha(p.entrega_hasta)} y faltan {formatoToneladas(saldoPedido)} por despachar.</strong>
            <p>Decida qué hacer con el saldo:
              {editable && <> <a href="#ajustar-pedido">ajustar el plazo</a>,</>}
              {puedeCerrar && hayEntregado && <> <a href="#cerrar-pedido">cerrar con lo entregado</a></>}
              {!editable && !(puedeCerrar && hayEntregado) && ' avise al comercial del cliente'}.
            </p>
          </div>
        )}
        {distintoCotizado && p.estado !== 'cancelado' && (
          <div className="aviso-cotizado" role="status">
            El pedido es de {formatoToneladas(Number(p.toneladas))} y la cotización{cotizacion?.numero ? ` ${cotizacion.numero}` : ''} dice {formatoToneladas(cotizado ?? 0)} (tolerancia ± {tolerancia.toLocaleString('es-BO')} %).
            {cotizacion && <> <Link href={`/pedidos/cotizaciones/${cotizacion.id}`}>Ver la cotización</Link>.</>} Si el cliente cambió la cantidad, déjelo anotado al ajustar el pedido.
          </div>
        )}
        {abierto && riesgos.length > 0 && (
          <div className="mensaje-error aviso-riesgo-pedido" role="status">
            <strong>Pedido en riesgo</strong>
            <ul>{riesgos.map((r) => <li key={r}>{r}</li>)}</ul>
          </div>
        )}
        <ul className="leyenda-avance">
          <li><span className="muestra muestra-entregadas" aria-hidden="true" />Entregadas</li>
          <li><span className="muestra muestra-en-camino" aria-hidden="true" />En camino</li>
          <li><span className="muestra muestra-faltan" aria-hidden="true" />Por despachar</li>
        </ul>
        {estimados > 0 && (
          <p className="nota-estimado">{estimados === 1 ? '1 camión salió' : `${estimados} camiones salieron`} sin ticket de balanza: lo enviado es estimado hasta que se registre el peso.</p>
        )}

        <div className="grupos-datos">
          <div>
            <h2 className="titulo-grupo">Cliente y producto</h2>
            <dl className="lista-datos">
              <div><dt>Cliente</dt><dd>{p.cliente?.razon_social}</dd></div>
              {p.cliente?.nit_ruc && <div><dt>NIT / RUC</dt><dd>{p.cliente.nit_ruc}</dd></div>}
              <div><dt>Orden de compra</dt><dd>{p.orden_compra ?? '—'}
                {editable && abierto && (!p.orden_compra || p.orden_compra.startsWith('Prof.')) && (
                  <details className="anotar-oc">
                    <summary>{p.orden_compra ? 'Cambiar por la del cliente' : 'Anotar'}</summary>
                    <FormularioAccion accion={anotarOrdenCompra.bind(null, id)} boton="Guardar">
                      <label>Orden de compra del cliente <Req /><input name="orden_compra" required maxLength={60} autoComplete="off" placeholder="Ej. OC-4512" /></label>
                    </FormularioAccion>
                  </details>
                )}
              </dd></div>
              <div><dt>Producto</dt><dd>{p.producto}</dd></div>
              <div><dt>Presentación</dt><dd>{esPresentacion(p.presentacion) ? NOMBRE_PRESENTACION[p.presentacion as Presentacion] : 'Sin anotar'}
                {presentacionEditable && (
                  <details className="anotar-oc">
                    <summary>{p.presentacion ? 'Cambiar' : 'Anotar'}</summary>
                    <FormularioAccion accion={fijarPresentacion.bind(null, id)} boton="Guardar">
                      <label>Presentación <Req />
                        <select name="presentacion" required defaultValue={p.presentacion ?? ''}>
                          <option value="">Seleccione…</option>
                          {PRESENTACIONES.map((x) => <option key={x} value={x}>{NOMBRE_PRESENTACION[x]}</option>)}
                        </select>
                      </label>
                    </FormularioAccion>
                  </details>
                )}
              </dd></div>
              <div><dt>Cotización</dt><dd>{cotizacion
                ? <Link href={`/pedidos/cotizaciones/${cotizacion.id}`}>{cotizacion.numero ? `Ver ${cotizacion.numero}` : 'Ver la cotización'}</Link>
                : p.cotizacion_id ? 'Vinculada' : 'Sin cotización'}
                {paraVincular.length > 0 && (
                  <details className="anotar-oc">
                    <summary>Vincular a su cotización</summary>
                    <FormularioAccion accion={vincularCotizacion.bind(null, id)} boton="Vincular">
                      <label>Cotización aprobada del cliente <Req />
                        <select name="cotizacion" required defaultValue={paraVincular.length === 1 ? paraVincular[0]!.id : ''}>
                          {paraVincular.length > 1 && <option value="">Seleccione…</option>}
                          {paraVincular.map((c) => (
                            <option key={c.id} value={c.id}>
                              {c.codigo} · {formatoToneladas(Number(c.toneladas ?? 0))} · {c.incoterm}{c.despacho_hasta ? ` · despacho hasta ${formatoFecha(c.despacho_hasta)}` : ''}
                            </option>
                          ))}
                        </select>
                      </label>
                      <label>Nota (opcional)<input name="nota" maxLength={300} placeholder="Ej. el pedido se cargó antes de la proforma" /></label>
                      <small>No crea otro pedido: une este pedido con la cotización, copia precio y condiciones si aún no tiene, y cierra la tarea «generar pedido».</small>
                    </FormularioAccion>
                  </details>
                )}
              </dd></div>
              <div><dt>Comercial</dt><dd>{(p.comercial_id && comerciales.get(p.comercial_id)) ?? 'Sin asignar'}</dd></div>
            </dl>
          </div>
          <div>
            <h2 className="titulo-grupo">Entrega</h2>
            <dl className="lista-datos">
              <div><dt>Incoterm</dt><dd>{p.incoterm}</dd></div>
              <div><dt>{p.lugar_incoterm ? 'Destino del camión (puerto de embarque)' : 'Destino'}</dt><dd>{p.destino?.nombre}{p.destino?.ciudad && p.destino.ciudad !== p.destino.nombre ? ` (${p.destino.ciudad})` : ''} · {p.destino?.pais}</dd></div>
              {p.lugar_incoterm && (
                <div><dt>Lugar Incoterm</dt><dd>{p.incoterm} {p.lugar_incoterm.nombre}{p.lugar_incoterm.ciudad && p.lugar_incoterm.ciudad !== p.lugar_incoterm.nombre ? ` (${p.lugar_incoterm.ciudad})` : ''} · {p.lugar_incoterm.pais}</dd></div>
              )}
              {frontera && <div><dt>Frontera de salida</dt><dd>{frontera}</dd></div>}
              <div><dt>Tolerancia</dt><dd>± {tolerancia.toLocaleString('es-BO')} % {p.tolerancia_pct != null ? '(del contrato o la cotización)' : '(general: el contrato no indica otra)'}</dd></div>
              <div><dt>Plazo del cliente</dt><dd>{p.entrega_desde ? `Del ${formatoFecha(p.entrega_desde)} al ${formatoFecha(p.entrega_hasta)}` : `Hasta el ${formatoFecha(p.entrega_hasta)}`}</dd></div>
              {'punto_medicion' in p ? (() => {
                const sugerido = puntoSugerido(p.incoterm, p.destino?.tipo);
                const actual = esPunto(p.punto_medicion) ? p.punto_medicion : null;
                const puedePunto = (permisos.esAdmin || permisos.editaOperacion || esGerencia || permisos.esComercial) && p.estado !== 'cancelado';
                return (
                  <div id="punto-medicion"><dt>Dónde se mide la entrega</dt><dd>
                    {actual ? nombrePunto(actual) : `${nombrePunto(sugerido)} (sugerido por ${p.incoterm}; sin confirmar)`}
                    {actual && p.punto_medicion_motivo && <span className="ayuda-campo" style={{ display: 'block' }}>Motivo: {p.punto_medicion_motivo}</span>}
                    <span className="ayuda-campo" style={{ display: 'block' }}>El OTIF de este pedido se mide al llegar a este punto.{actual ? '' : ' Mientras no se confirme, se mide como antes: ' + (p.hito === 'carga' ? 'la carga en fábrica.' : 'la llegada al destino.')}</span>
                    {puedePunto && (
                      <details className="anotar-oc">
                        <summary>{actual ? 'Cambiar' : 'Confirmar'}</summary>
                        <FormularioAccion accion={fijarPuntoMedicion.bind(null, id)} boton="Guardar">
                          <fieldset className="r2b-puntos" aria-label="Punto de medición">
                            {PUNTOS.map((x) => (
                              <label key={x.id}><input type="radio" name="punto" value={x.id} defaultChecked={x.id === (actual ?? sugerido)} required />{x.nombre}</label>
                            ))}
                          </fieldset>
                          <p className="ayuda-campo">Sugerido por {p.incoterm}: {nombrePunto(sugerido)}. Si elige otro punto o cambia uno ya confirmado, escriba el motivo; queda en el historial del pedido.</p>
                          <input type="hidden" name="sugerido" value={sugerido} />
                          <input type="hidden" name="actual" value={actual ?? ''} />
                          <label>Motivo<input name="motivo" maxLength={500} autoComplete="off" placeholder="Ej. el contrato mide la entrega en El Alto" /></label>
                        </FormularioAccion>
                      </details>
                    )}
                  </dd></div>
                );
              })() : (
                <div><dt>Cumple a tiempo</dt><dd>{p.hito === 'carga' ? 'Si carga en fábrica' : p.hito === 'entrega' ? 'Si llega al destino' : `Se mide ${NOMBRE_HITO[p.hito] ?? p.hito}`} en la fecha comprometida</dd></div>
              )}
            </dl>
          </div>
        </div>
        <p className="meta-registro">
          {p.origen === 'excel' ? 'Importado de Excel' : 'Cargado a mano'} el {formatoHora(p.creado_en)}
          {p.confirmado_en && ` · Confirmado el ${formatoHora(p.confirmado_en)}`}
        </p>
        {p.notas && <p><strong>Notas:</strong> {p.notas}</p>}
        {p.estado === 'cancelado' && p.motivo_cancelacion && <div className="mensaje-error">Cancelado: {p.motivo_cancelacion}</div>}
        <VinculosDelPedido id={id} cancelado={p.estado === 'cancelado'} datos={leerVinculos(vinculos)} />
        {p.cerrado_en && (
          <div className="aviso-cerrado" role="status">
            Cerrado con lo entregado el {formatoHora(p.cerrado_en)} · {nombreCausa(p.cierre_motivo ?? '')}{p.cierre_nota ? ` · ${p.cierre_nota}` : ''}
          </div>
        )}

        {editable && p.estado === 'borrador' && (
          <div className="aviso-confirmar">
            <p>Este pedido está en <strong>borrador</strong>. Confírmelo cuando la orden del cliente esté aceptada ({formatoToneladas(Number(p.toneladas))}, hasta el {formatoFecha(p.entrega_hasta)}). El programa de envíos se puede armar antes o después.</p>
            <FormularioAccion accion={confirmarPedido.bind(null, id)} boton="Confirmar pedido">
              <label>Orden de compra del cliente
                <input name="orden_compra" maxLength={60} autoComplete="off" placeholder="Ej. OC-4512"
                  defaultValue={p.orden_compra && !p.orden_compra.startsWith('Prof.') ? p.orden_compra : ''} />
                <small>Escriba el número que figura en la orden del cliente. Si aún no la tiene, déjelo vacío: después podrá anotarla aquí mismo, junto a «Orden de compra».</small>
              </label>
            </FormularioAccion>
          </div>
        )}
      </section>

      <SeccionComercialPedido pedido={id} cliente={p.cliente_id} toneladas={pedidas} editable={editable} cancelado={p.estado === 'cancelado'} />
      {p.estado === 'borrador' && <CreditoPedido pedido={id} cliente={p.cliente_id} />}
      <PagosPedido pedido={id} cliente={p.cliente_id} />
      <RegularizacionPedido pedido={id} codigo={p.codigo} vigente={!p.cerrado_en && ['confirmado', 'en_ejecucion', 'cumplido'].includes(p.estado)} />

      {conPrioridad && (
        <section className="tarjeta tarjeta-prioridad" id="prioridad" aria-labelledby="titulo-prioridad">
          <p className="antetitulo-prioridad">Ficha del pedido · {p.codigo}</p>
          <h2 id="titulo-prioridad">Prioridad de despacho</h2>
          <p className="ayuda subtitulo-prioridad">
            {puedeCambiarPrioridad
              ? 'También se elige al crear el pedido. Puede cambiarse mientras queden camiones por salir.'
              : 'Urgente y alta van primero en Programa y en la cola de carga de Almacén.'}
          </p>
          {aviso === 'prioridad' && (
            <div className="mensaje-error" role="alert">El pedido se guardó, pero no su prioridad. Vuelva a anotarla aquí.</div>
          )}
          {puedeCambiarPrioridad ? (
            <FormularioAccion accion={cambiarPrioridad.bind(null, id)} boton="Guardar prioridad" clase="form-prioridad">
              <fieldset className="opciones-prioridad">
                <legend className="solo-lector">Prioridad de despacho</legend>
                {PRIORIDADES.map((x) => (
                  <label key={x} className={`opcion-prioridad prioridad-${x}`}>
                    <input type="radio" name="prioridad" value={x} defaultChecked={p.prioridad === x} required />
                    <strong>{x === 'alta' ? 'Alta' : NOMBRE_PRIORIDAD[x]}</strong>
                    <small>{DETALLE_PRIORIDAD[x]}</small>
                  </label>
                ))}
              </fieldset>
              <label className="campo-motivo-prioridad">Motivo (obligatorio para Alta y Urgente)
                <input name="motivo" maxLength={300} defaultValue={p.prioridad_motivo ?? ''} placeholder="Ej. fecha límite cercana y el cliente necesita el producto para su planta" />
              </label>
              {otrosUrgentes >= TOPE_URGENTES && p.prioridad !== 'urgente' && (
                <p className="aviso-urgentes" role="note">Ya hay {plural(otrosUrgentes, 'pedido urgente', 'pedidos urgentes')} abiertos. Si todo es urgente, nada lo es: marque «Urgente» solo si no puede esperar.</p>
              )}
              <p className="ultimo-cambio-prioridad">{textoUltimoCambio}</p>
            </FormularioAccion>
          ) : (
            <div className="prioridad-solo-lectura">
              <ChipPrioridad prioridad={p.prioridad} mostrarNormal />
              {p.prioridad !== 'normal' && p.prioridad_motivo && <span>{p.prioridad_motivo}</span>}
              <small>{textoUltimoCambio}</small>
            </div>
          )}
          {historialPrioridad.length > 1 && (
            <details className="historial-prioridad">
              <summary>Ver historial ({historialPrioridad.length} cambios)</summary>
              <ul>
                {historialPrioridad.map((h) => (
                  <li key={h.id}>
                    <span>{formatoHora(h.creado_en)}</span>
                    <span>{nombreCorto(h.anterior)} → <strong>{nombreCorto(h.nueva)}</strong></span>
                    <span>{h.motivo ?? ''}</span>
                    <span>{h.usuario_nombre ?? ''}</span>
                  </li>
                ))}
              </ul>
            </details>
          )}
        </section>
      )}

      <section className="tarjeta">
        <h2>Programa de envíos</h2>
        <p className="ayuda" style={{ marginTop: 0 }}>Cada envío es un lote de varios camiones que se entrega en una fecha.</p>
        <details className="ayuda-plegable">
          <summary>¿Qué significan las fechas?</summary>
          <ul>
            <li><strong>Carga:</strong> día en que los camiones cargan en fábrica.</li>
            <li><strong>Entrega:</strong> fecha con la que se trabaja hoy (vigente).</li>
            <li><strong>Comprometida:</strong> la fecha prometida al cliente al confirmar el programa. Solo cambia si el cliente lo pide; si se ve distinta de la entrega, el envío está atrasado o adelantado.</li>
            <li>Los envíos <strong>planificados</strong> se cambian libremente; los confirmados, con «Cambiar» y su causa.</li>
          </ul>
        </details>
        {programable && (
          <EditorPrograma
            pedido={id}
            toneladasPedido={Number(p.toneladas)}
            toneladasConfirmadas={confirmadas}
            numeroInicial={(todos.filter((e) => e.estado !== 'planificado').map((e) => e.numero).sort((a, b) => b - a).at(0) ?? 0) + 1}
            planificados={planificados.map((e) => ({ toneladas: Number(e.toneladas), entrega: e.entrega_vigente, carga: e.fecha_carga_planificada }))}
            sugerirDesde={sugerir}
            pedidoConfirmado={abierto}
            version={p.actualizado_en ?? null}
            tolerancia={tolerancia / 100}
            cliente={p.cliente?.razon_social ?? undefined}
            entregaHasta={p.entrega_hasta ?? null}
          />
        )}
        {!programable && todos.length === 0 && <p>Todavía no hay envíos programados.</p>}
        {envios.length > 0 && <h3>{programable ? `Envíos confirmados (${plural(envios.length, 'envío', 'envíos')})` : 'Envíos'}</h3>}
        {envios.length > 0 && <div className="tabla-desplazable">
          <table className="tabla-tarjetas">
            <thead><tr><th>Envío</th><th className="numero">Toneladas</th><th>Carga</th><th>Entrega</th><th>Estado</th><th>Despachado</th><th><span className="solo-lector">Acciones</span></th></tr></thead>
            <tbody>{envios.map((e) => {
              const movido = !!e.entrega_comprometida && e.entrega_vigente !== e.entrega_comprometida;
              const cargaPasada = e.estado === 'pendiente' && !!e.fecha_carga_planificada && e.fecha_carga_planificada < hoy;
              return (
                <tr key={e.id} className={[e.estado === 'cancelado' ? 'inactivo' : '', cambiar === e.id ? 'fila-elegida' : ''].join(' ').trim() || undefined}>
                  <td><strong className="etiqueta-envio">Envío {e.numero}</strong></td>
                  <td data-etiqueta="Toneladas" className="numero">{formatoToneladas(Number(e.toneladas))}</td>
                  <td data-etiqueta="Carga en fábrica">
                    {formatoFecha(e.fecha_carga_planificada)}
                    {cargaPasada && (cambiables
                      ? <Link className="etiqueta carga-pasada" href={`/pedidos/${id}?cambiar=${e.id}#cambiar-${e.id}`}>Carga pasada: corregir</Link>
                      : <span className="etiqueta carga-pasada">Carga pasada</span>)}
                  </td>
                  <td data-etiqueta="Entrega">
                    {formatoFecha(e.entrega_vigente)}
                    {(e.estado === 'pendiente' || e.estado === 'en_curso' || e.estado === 'planificado') && (() => {
                      const d = Math.round((Date.parse(`${e.entrega_vigente}T12:00:00Z`) - Date.parse(`${hoy}T12:00:00Z`)) / 86400000);
                      return <span className={`sub-dato${d < 0 ? ' plazo-vencido' : d <= 3 ? ' plazo-cerca' : ''}`}>{d < 0 ? `vencida hace ${-d} ${-d === 1 ? 'día' : 'días'}` : d === 0 ? 'hoy' : d === 1 ? 'mañana' : `en ${d} días`}</span>;
                    })()}
                    {movido && <span className="etiqueta reprogramado" title="La fecha de entrega es distinta de la comprometida">{e.entrega_vigente > e.entrega_comprometida! ? 'Atrasado' : 'Adelantado'}</span>}
                    {movido && <span className="sub-dato">Comprometida: {formatoFecha(e.entrega_comprometida)}</span>}
                  </td>
                  <td data-etiqueta="Estado"><span className={`etiqueta envio-${e.estado}`}>{ESTADO_ENVIO[e.estado] ?? e.estado}</span></td>
                  <td data-etiqueta="Despachado">{(() => {
                    const d = despacho.get(e.id);
                    if (!d || e.estado === 'planificado' || e.estado === 'cancelado') return '—';
                    const pctE = d.programadas > 0 ? Math.min(100, (d.enviadas / d.programadas) * 100) : 0;
                    return (
                      <div className="despachado-envio">
                        <span>{formatoToneladas(d.enviadas)} de {formatoToneladas(d.programadas)}</span>
                        <span className="mini-barra" aria-hidden="true"><span style={{ width: `${pctE}%` }} /></span>
                        {d.saldo > 0 && d.enviadas > 0 && <span className="sub-dato">Saldo {formatoToneladas(d.saldo)}</span>}
                      </div>
                    );
                  })()}</td>
                  <td className="acciones-fila-envio">
                    {e.estado !== 'planificado' && e.estado !== 'cancelado' && <EnlacePantalla soloEnlace className="boton secundario boton-chico" href={`/programa/${e.id}`}>Ver camiones</EnlacePantalla>}
                    {cambiables && (e.estado === 'pendiente' || e.estado === 'en_curso') && (
                      cambiar === e.id
                        ? <Link className="boton boton-chico" href={`/pedidos/${id}`} scroll={false}>Cerrar</Link>
                        : <Link className="boton secundario boton-chico" href={`/pedidos/${id}?cambiar=${e.id}#cambiar-${e.id}`}>Cambiar</Link>
                    )}
                  </td>
                </tr>
              );
            })}</tbody>
          </table>
        </div>}

        {cambiables && envios.some((e) => e.id === cambiar && (e.estado === 'pendiente' || e.estado === 'en_curso')) && (
          <div className="acciones-envio panel-cambio">
            {envios.filter((e) => e.id === cambiar && (e.estado === 'pendiente' || e.estado === 'en_curso')).map((e) => (
              <div key={e.id} id={`cambiar-${e.id}`}>
                <div className="cabecera-cambio">
                  <h3>Cambiar el envío {e.numero} <span className="sub-dato">{formatoToneladas(Number(e.toneladas))} · entrega {formatoFecha(e.entrega_vigente)}</span></h3>
                  <Link className="boton-cancelar" href={`/pedidos/${id}`} scroll={false}>Cerrar</Link>
                </div>
                <div className="rejilla-acciones">
                  <div>
                    <h4>Reprogramar</h4>
                    <FormularioAccion accion={reprogramarEnvio.bind(null, e.id, id)} boton="Guardar cambio">
                      <div className="rejilla">
                        <label>Nueva fecha de entrega <Req /><input type="date" name="fecha" required defaultValue={e.entrega_vigente} /></label>
                        <label>Toneladas <Req /><input name="toneladas" inputMode="decimal" required defaultValue={String(e.toneladas).replace('.', ',')} /></label>
                        <label>Causa <Req /><select name="causa" required defaultValue=""><option value="" disabled>Seleccione…</option>{opcionesCausa(editable)}</select></label>
                      </div>
                      <label>Nota<input name="nota" maxLength={500} placeholder="Con «Pedido del cliente»: quién lo pidió y cómo (ej. correo de Juan Pérez del 05/12)" /></label>
                      <label className="casilla">
                        <input type="checkbox" name="fuera_plazo" value="si" />
                        Confirmo la fecha aunque quede después de la fecha límite del pedido ({formatoFecha(p.entrega_hasta)})
                      </label>
                      <p className="ayuda">Solo «Pedido del cliente» cambia la fecha comprometida; la registran el administrador o el comercial del cliente, con nota. Las demás causas cuentan como atraso propio.</p>
                    </FormularioAccion>
                  </div>
                  {e.estado === 'pendiente' && (
                    <div>
                      <h4>Corregir fecha de carga</h4>
                      <FormularioAccion accion={cambiarFechaCarga.bind(null, e.id, id)} boton="Guardar fecha de carga" claseBoton="boton secundario">
                        <label>Nueva fecha de carga <Req />
                          <input type="date" name="carga" required max={e.entrega_vigente} defaultValue={e.fecha_carga_planificada ?? ''} />
                        </label>
                        <label>Causa <Req /><select name="causa" required defaultValue=""><option value="" disabled>Seleccione…</option>{opcionesCausa(editable)}</select></label>
                        <label>Nota<input name="nota" maxLength={500} placeholder="Ej. error al escribir la fecha" /></label>
                        <p className="ayuda">Mueve el día de carga en fábrica y el aviso de camiones. La fecha de entrega comprometida no cambia.</p>
                      </FormularioAccion>
                    </div>
                  )}
                  <div>
                    <h4>Cancelar este envío</h4>
                    <FormularioAccion accion={cancelarEnvio.bind(null, e.id, id)} boton="Cancelar envío" claseBoton="boton peligro"
                      confirmar={`¿Cancelar el envío ${e.numero} (${formatoToneladas(Number(e.toneladas))}, entrega ${formatoFecha(e.entrega_vigente)})? Se anulan sus pedidos de camiones y su misión sin camiones. No se puede deshacer.`}>
                      <label>Causa <Req /><select name="causa" required defaultValue=""><option value="" disabled>Seleccione…</option>{opcionesCausa(editable)}</select></label>
                      <label>Nota<input name="nota" maxLength={500} /></label>
                    </FormularioAccion>
                  </div>
                </div>
              </div>
            ))}
          </div>
        )}
      </section>

      <section className="tarjeta">
        <h2>Historial de cambios</h2>
        {cambiosPedido.length > 0 && (
          <>
            <h3>Del pedido</h3>
            <div className="tabla-desplazable"><table className="tabla-tarjetas">
              <thead><tr><th>Fecha y hora</th><th>Cambio</th><th>Causa</th><th>Quién</th><th>Nota</th></tr></thead>
              <tbody>{cambiosPedido.map((c) => (
                <tr key={c.id}>
                  <td style={{ whiteSpace: 'nowrap' }}>{formatoHora(c.creado_en)}</td>
                  <td data-etiqueta="Cambio">{describirCambioPedido(c)}</td>
                  <td data-etiqueta="Causa">{nombreCausa(c.causa)}</td>
                  <td data-etiqueta="Quién">{c.usuario_nombre ?? ''}</td>
                  <td data-etiqueta="Nota">{c.nota ?? ''}</td>
                </tr>
              ))}</tbody>
            </table></div>
            <h3>De los envíos</h3>
          </>
        )}
        {cambios.length === 0
          ? <p className="ayuda">Sin cambios desde que se confirmó.</p>
          : (
            <div className="tabla-desplazable"><table>
              <thead><tr><th>Fecha y hora</th><th>Envío</th><th>Cambio</th><th>Causa</th><th>¿Mueve el compromiso?</th><th>Nota</th></tr></thead>
              <tbody>{cambios.map((c) => (
                <tr key={c.id}>
                  <td style={{ whiteSpace: 'nowrap' }}>{formatoHora(c.creado_en)}</td>
                  <td>{c.envio?.numero}</td>
                  <td>{c.tipo === 'cancelado' ? 'Cancelado' : c.tipo === 'carga' ? `Carga ${formatoFecha(c.fecha_anterior)} → ${formatoFecha(c.fecha_nueva)}` : describirCambio(c)}</td>
                  <td>{nombreCausa(c.causa)}</td>
                  <td>{c.mueve_compromiso ? 'Sí (pedido del cliente)' : 'No'}</td>
                  <td>{c.nota ?? ''}</td>
                </tr>
              ))}</tbody>
            </table></div>
          )}
      </section>

      <ReaperturaPedido id={id} codigo={p.codigo} cerrado={p.estado === 'cumplido' || (!!p.cerrado_en && p.estado !== 'cancelado')} datos={reaperturas as Reaperturas | null} />

      {(editable || puedeCerrar) && (p.estado === 'borrador' || abierto) && (
        <section className="tarjeta seccion-cerrar-pedido" aria-labelledby="titulo-cambiar-pedido">
          <h2 id="titulo-cambiar-pedido">Ajustar, cerrar o cancelar el pedido</h2>
          {editable && abierto && (
            <details className="agregar" id="ajustar-pedido" open={plazoVencido}>
              <summary>Ajustar toneladas o plazo</summary>
              <p className="ayuda">Para cuando el cliente cambia la cantidad o la fecha límite. El valor anterior queda en el historial.</p>
              <FormularioAccion accion={ajustarPedido.bind(null, id)} boton="Guardar ajuste">
                <div className="rejilla">
                  <label>Toneladas pedidas <Req /><input name="toneladas" inputMode="decimal" required defaultValue={String(p.toneladas).replace('.', ',')} /></label>
                  <label>Entregar desde<input type="date" name="entrega_desde" defaultValue={p.entrega_desde ?? ''} /></label>
                  <label>Fecha límite <Req /><input type="date" name="entrega_hasta" required min={hoy < p.entrega_hasta ? hoy : undefined} defaultValue={p.entrega_hasta} /></label>
                  <label>Causa <Req /><select name="causa" required defaultValue=""><option value="" disabled>Seleccione…</option>{opcionesCausa(true)}</select></label>
                </div>
                <label>Nota<input name="nota" maxLength={500} placeholder="Quién lo pidió y cómo (ej. correo de Juan Pérez del 05/12)" /></label>
                <p className="ayuda">No puede bajar de lo ya programado ({formatoToneladas(confirmadas)}): cancele antes los envíos que sobran.</p>
              </FormularioAccion>
            </details>
          )}
          {puedeCerrar && (
            <details className="agregar" id="cerrar-pedido" open={plazoVencido && hayEntregado && !editable}>
              <summary>Cerrar con lo entregado</summary>
              {!hayEntregado ? (
                <p className="ayuda">Todavía no se entregó ningún envío. Si el cliente ya no quiere el pedido, cancélelo.</p>
              ) : hayEnCurso ? (
                <p className="ayuda">Hay camiones en camino: espere a que se entreguen para cerrar el pedido.</p>
              ) : (
                <>
                  <p className="ayuda">El pedido queda cerrado con {formatoToneladas(enviadas)} despachadas. Los envíos que no salieron se cancelan y el saldo de {formatoToneladas(saldoPedido)} no se despacha.</p>
                  <FormularioAccion accion={cerrarPedido.bind(null, id)} boton="Cerrar pedido" claseBoton="boton peligro"
                    confirmar={`Se cerrará ${p.codigo} con lo entregado y se cancelarán sus envíos pendientes. ${reaperturas ? 'Después, solo gerencia o el administrador puede reabrirlo, con motivo.' : 'No se puede deshacer.'} ¿Continuar?`}>
                    <label>Motivo <Req /><select name="motivo" required defaultValue=""><option value="" disabled>Seleccione…</option>
                      {MOTIVOS_CIERRE.map((m) => <option key={m.id} value={m.id}>{m.nombre}</option>)}</select></label>
                    <label>Nota<input name="nota" maxLength={500} placeholder="Ej. el cliente confirmó por correo que no necesita el saldo" /></label>
                  </FormularioAccion>
                </>
              )}
            </details>
          )}
          {editable && (p.estado === 'borrador' || p.estado === 'confirmado') && (
            <details className="agregar">
              <summary>Cancelar el pedido completo</summary>
              <p className="ayuda">Se cancelan el pedido y sus envíos pendientes. No se puede deshacer. Si solo cambia un envío, use «Cambiar» en ese envío.</p>
              <FormularioAccion accion={cancelarPedido.bind(null, id)} boton="Cancelar pedido" claseBoton="boton peligro"
                confirmar={`Se cancelará ${p.codigo} y sus envíos pendientes. No se puede deshacer. ¿Continuar?`}>
                <label>Motivo <Req /><input name="motivo" required maxLength={500} /></label>
              </FormularioAccion>
            </details>
          )}
        </section>
      )}
    </>
  );
}

/** Detalle de cada nivel en las opciones de la ficha (diseño «Prioridad del pedido - v1»). */
const DETALLE_PRIORIDAD: Record<Prioridad, string> = {
  normal: 'Orden por fecha de carga y llegada',
  alta: 'Pasa adelante de los normales del día',
  urgente: 'Primero en fábrica: Programa y Almacén lo ponen arriba',
};
const nombreCorto = (x: string) => (x === 'alta' ? 'Alta' : NOMBRE_PRIORIDAD[x as Prioridad] ?? x);

function describirCambio(c: Cambio): string {
  const partes: string[] = [];
  if (c.fecha_anterior !== c.fecha_nueva) partes.push(`Entrega ${formatoFecha(c.fecha_anterior)} → ${formatoFecha(c.fecha_nueva)}`);
  if (c.toneladas_anterior != null && c.toneladas_nueva != null && Number(c.toneladas_anterior) !== Number(c.toneladas_nueva)) {
    partes.push(`${formatoToneladas(Number(c.toneladas_anterior))} → ${formatoToneladas(Number(c.toneladas_nueva))}`);
  }
  return partes.join(' · ') || 'Reprogramado';
}

function describirCambioPedido(c: CambioPedido): string {
  if (c.tipo === 'cierre') return `Cerrado con lo entregado · saldo no despachado ${formatoToneladas(Number(c.saldo_toneladas ?? 0))}`;
  const partes: string[] = [];
  if (Number(c.toneladas_anterior) !== Number(c.toneladas_nueva)) {
    partes.push(`${formatoToneladas(Number(c.toneladas_anterior))} → ${formatoToneladas(Number(c.toneladas_nueva))}`);
  }
  if (c.hasta_anterior !== c.hasta_nueva) partes.push(`Fecha límite ${formatoFecha(c.hasta_anterior)} → ${formatoFecha(c.hasta_nueva)}`);
  if (c.desde_anterior !== c.desde_nueva) partes.push(`Desde ${formatoFecha(c.desde_anterior)} → ${formatoFecha(c.desde_nueva)}`);
  return partes.join(' · ') || 'Ajuste';
}

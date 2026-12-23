import AvisoLectura from '@/componentes/AvisoLectura';
import { diaCortoBo } from '@/lib/fechas';
import { mensajeLectura } from '@/lib/errores';
import { todasLasFilas } from '@/lib/paginar';
import { nombrePais } from '@/lib/paises';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import FiltrosAutomaticos from '@/componentes/FiltrosAutomaticos';
import ChipPrioridad from '@/componentes/ChipPrioridad';
import ChipFaltaCarga from '@/componentes/ChipFaltaCarga';
import { leerFaltaCarga } from '@/lib/documentosCarga';
import PestanasPedidos from '@/componentes/PestanasPedidos';
import { COLUMNAS_DESPACHO, formatoFecha, nombreEstadoPedido, inicialesCliente, tono, formatoToneladas, plural, porPrioridad, TONELADAS_POR_CAMION, type CamionDespacho } from '@/lib/pedidos';
import { tramosPlaneados, ventaLocalReconocida } from '@/lib/tramosPlaneados';
import { calcularPedido, type CalculoPedido } from '@/lib/cartera';

import { permisosPedidos } from '@/lib/pedidosServidor';

export const dynamic = 'force-dynamic';

interface FilaPedido {
  prioridad?: string | null; prioridad_motivo?: string | null;
  id: string; codigo: string; orden_compra: string | null; producto: string; incoterm: string; estado: string; cerrado_en?: string | null; creado_en: string;
  toneladas: number; tolerancia_pct?: number | null; entrega_hasta: string;
  cliente: { razon_social: string } | null;
  destino: { nombre: string; pais: string } | null;
  cliente_id: string;
  envios: { id: string; numero: number; toneladas: number; fecha_carga_planificada: string | null; entrega_vigente: string; estado: string; camiones_necesarios: number | null }[];
}

const hoy = () => new Date().toLocaleDateString('en-CA', { timeZone: 'America/La_Paz' });
/** Días entre hoy y una fecha (AAAA-MM-DD); negativo si ya pasó. */
const diasHasta = (fecha: string, desde: string) => Math.round((Date.parse(`${fecha}T12:00:00Z`) - Date.parse(`${desde}T12:00:00Z`)) / 86400000);
const ESTADOS_FILTRO: [string, string][] = [['', 'Abiertos'], ['riesgo', 'En riesgo'], ['prioridad', 'Prioritarios'], ['borrador', 'Borradores'], ['cumplido', 'Cumplidos'], ['todos', 'Todos']];
const ABIERTOS = ['borrador', 'confirmado', 'en_ejecucion'];
const mayuscula = (t: string) => t.charAt(0).toUpperCase() + t.slice(1);
/** Día de la semana de una fecha AAAA-MM-DD («Viernes»). */
const diaSemana = (f: string) => mayuscula(new Date(`${f}T12:00:00Z`).toLocaleDateString('es-BO', { weekday: 'long', timeZone: 'UTC' }));
/** «Jue 03/12/2026» para la tarjeta de próxima carga. */
const fechaCorta = (f: string) => diaCortoBo(f);
/** Toneladas sin decimales para las tarjetas («931 t»). */
const redondo = (t: number) => formatoToneladas(Math.round(t));
const textoPlazo = (d: number) => d < 0 ? `vencida hace ${-d} ${-d === 1 ? 'día' : 'días'}` : d === 0 ? 'vence hoy' : d === 1 ? 'mañana' : `en ${d} días`;

/** Pedidos de clientes: avance real (lo que salió de fábrica y lo entregado), saldo por enviar y riesgo. */
export default async function PaginaPedidos({ searchParams }: { searchParams: Promise<{ estado?: string; cliente?: string; q?: string }> }) {
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  // Los indicadores cuentan siempre los pedidos abiertos del cliente y la búsqueda elegidos; el estado solo filtra la lista.
  // Al pedir «Todos» o un estado cerrado se leen también los cerrados.
  const verRiesgo = sp.estado === 'riesgo';
  const verPrioridad = sp.estado === 'prioridad';
  const soloAbiertos = !sp.estado || verRiesgo || verPrioridad || ABIERTOS.includes(sp.estado);
  const q = sp.q?.trim();
  const patron = q?.replace(/[%,()*]/g, '');
  const leerPedidos = (d: number, h: number) => {
    let consulta = supabase.from('pedidos')
      .select('id, codigo, orden_compra, producto, incoterm, estado, cerrado_en, prioridad, prioridad_motivo, creado_en, toneladas, tolerancia_pct, entrega_hasta, cliente_id, cliente:clientes(razon_social), destino:ubicaciones!pedidos_destino_id_fkey(nombre, pais), envios:programa_envios(id, numero, toneladas, fecha_carga_planificada, entrega_vigente, estado, camiones_necesarios)')
      .order('creado_en', { ascending: false }).order('id').range(d, h);
    if (soloAbiertos) consulta = consulta.in('estado', ABIERTOS);
    if (sp.cliente) consulta = consulta.eq('cliente_id', sp.cliente);
    if (patron) consulta = consulta.or(`codigo.ilike.%${patron}%,orden_compra.ilike.%${patron}%,producto.ilike.%${patron}%`);
    return consulta;
  };

  const [{ filas: leidas, error, codigo }, { data: clientes }, { puedeCargar, vePrecios }] = await Promise.all([
    todasLasFilas(leerPedidos),
    supabase.from('clientes').select('id, razon_social').order('razon_social'),
    permisosPedidos(),
  ]);
  if (error) {
    return (
      <>
      <AvisoLectura />
      <section className="tarjeta"><h1>Pedidos</h1>
        <div className="mensaje-error">{mensajeLectura('la lista de pedidos', { code: codigo, message: error })}</div>
      </section>
      </>
    );
  }
  const filas = leidas as unknown as FilaPedido[];
  const fechaHoy = hoy();

  // Camiones de todos los tramos de cada envío: lo que salió de fábrica y lo entregado al cliente.
  const idsEnvio = filas.flatMap((p) => p.envios.filter((e) => e.estado !== 'planificado' && e.estado !== 'cancelado').map((e) => e.id));
  const camionesPorEnvio = new Map<string, CamionDespacho[]>();
  // Si falla, el avance mostraría 0 t sin aviso: se avisa arriba de la lista.
  let errorAvance = false;
  for (let i = 0; i < idsEnvio.length; i += 200) {
    const { filas: cam, error: errCam } = await todasLasFilas((d, h) => supabase.from('asignaciones')
      .select(`${COLUMNAS_DESPACHO}, mision:misiones!inner(envio_id)`).in('mision.envio_id', idsEnvio.slice(i, i + 200)).order('id').range(d, h));
    if (errCam) errorAvance = true;
    for (const c of cam as unknown as (CamionDespacho & { mision: { envio_id: string } | null })[]) {
      const k = c.mision?.envio_id;
      if (!k) continue;
      const { mision: _m, ...camion } = c;
      camionesPorEnvio.set(k, [...(camionesPorEnvio.get(k) ?? []), camion]);
    }
  }
  // El mismo criterio que la ficha, la cartera y el programa: con transbordo, el tramo 1 no es entrega.
  const [tramos, locales] = await Promise.all([tramosPlaneados(supabase, idsEnvio), ventaLocalReconocida(supabase, filas.map((p) => p.id))]);
  const calculos = new Map<string, CalculoPedido>(filas.map((p) => [p.id, calcularPedido({
    id: p.id, codigo: p.codigo, orden_compra: p.orden_compra, estado: p.estado, incoterm: p.incoterm,
    toneladas: Number(p.toneladas), tolerancia_pct: p.tolerancia_pct ?? null, entrega_hasta: p.entrega_hasta, cliente_id: p.cliente_id,
    cliente: p.cliente?.razon_social ?? '', producto: p.producto, destino: p.destino?.nombre ?? '',
    envios: p.envios.map((e) => ({ ...e, toneladas: Number(e.toneladas), camiones: camionesPorEnvio.get(e.id) ?? [], tramos: tramos.get(e.id) ?? 1 })),
    venta_local: locales.get(p.id),
  }, fechaHoy)]));
  const calc = (p: FilaPedido) => calculos.get(p.id)!;
  const faltaCarga = await leerFaltaCarga(supabase, filas.filter((p) => ABIERTOS.includes(p.estado) || p.estado === 'borrador').map((p) => p.id));
  const enRiesgo = (p: FilaPedido) => p.estado !== 'borrador' && calc(p).enRiesgo;
  // Los abiertos por prioridad (urgente, alta, normal); dentro de cada una, en riesgo primero; luego como vienen.
  const prioridadAbierta = (p: FilaPedido) => (ABIERTOS.includes(p.estado) ? p.prioridad : 'normal');
  const enLista = (p: FilaPedido) => (verRiesgo ? enRiesgo(p) : verPrioridad ? ['urgente', 'alta'].includes(p.prioridad ?? '')
    : !sp.estado || sp.estado === 'todos' || p.estado === sp.estado);
  const pedidos = filas.filter(enLista)
    .map((p, i) => ({ p, i }))
    .sort(porPrioridad((x) => prioridadAbierta(x.p), (x, y) => Number(enRiesgo(y.p)) - Number(enRiesgo(x.p)) || x.i - y.i))
    .map((x) => x.p);

  const hayFiltros = !!(sp.estado || sp.cliente || q);
  const abiertos = filas.filter((p) => ABIERTOS.includes(p.estado));
  const suma = (f: (c: CalculoPedido) => number) => abiertos.reduce((t, p) => t + f(calc(p)), 0);
  const tnPedidas = suma((c) => c.pedidas);
  const tnSinProgramar = suma((c) => c.sinProgramar);
  const tnEnviadas = suma((c) => c.enviadas);
  const tnEntregadas = suma((c) => c.entregadas);
  const tnSaldo = suma((c) => c.saldo);
  const estimadosTotal = suma((c) => c.estimados);
  const nRiesgo = abiertos.filter(enRiesgo).length;
  const pctDespachado = tnPedidas > 0 ? Math.round((tnEnviadas / tnPedidas) * 100) : 0;

  // Próxima carga en fábrica (desde hoy) entre los pedidos abiertos: envíos ese día y toneladas que faltan.
  const cargas = abiertos.flatMap((p) => calc(p).envios)
    .filter((e) => e.abierto && e.saldo > 0 && e.camionesSalidos < e.camionesNecesarios && !!e.envio.fecha_carga_planificada && e.envio.fecha_carga_planificada >= fechaHoy);
  const proximaCarga = cargas.map((e) => e.envio.fecha_carga_planificada!).sort().at(0) ?? null;
  const cargasEseDia = proximaCarga ? cargas.filter((e) => e.envio.fecha_carga_planificada === proximaCarga) : [];
  const tnEseDia = cargasEseDia.reduce((t, e) => t + e.saldo, 0);
  const nClientes = new Set(abiertos.map((p) => p.cliente?.razon_social)).size;
  const nProductos = new Set(abiertos.map((p) => p.producto)).size;
  const camionesSaldo = Math.ceil(tnSaldo / TONELADAS_POR_CAMION - 0.03);
  const estadoActual = sp.estado ?? '';
  /** Enlace a otro estado conservando la búsqueda y el cliente. */
  const enlaceEstado = (estado: string) => {
    const u = new URLSearchParams();
    if (q) u.set('q', q);
    if (estado) u.set('estado', estado);
    if (sp.cliente) u.set('cliente', sp.cliente);
    const t = u.toString();
    return t ? `/pedidos?${t}` : '/pedidos';
  };

  return (
    <>
    <AvisoLectura />
    <div className="pagina-pedidos">
      <div className="cabecera-pagina">
        <div>
          <h1>Pedidos</h1>
          <p className="ayuda">Lo que pidió cada cliente, cuánto ya salió de fábrica y el saldo por enviar.</p>
        </div>
        {puedeCargar && (
          <div className="botones">
            <a className="enlace-plantilla" href="/plantilla-pedidos.xlsx" download>
              <Icono d="M14 3H6a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V9zM14 3v6h6M9 13h6M9 17h6" />Plantilla Excel
            </a>
            <Link className="boton secundario" href="/pedidos/importar">
              <Icono d="M12 15V3M7 8l5-5 5 5M5 21h14" />Importar desde Excel
            </Link>
            <Link className="boton" href="/pedidos/nuevo"><Icono d="M12 5v14M5 12h14" />Nuevo pedido</Link>
          </div>
        )}
      </div>

      {vePrecios && <PestanasPedidos activa="pedidos" />}

      {errorAvance && (
        <div className="mensaje-error" role="alert">No se pudo leer lo despachado: el avance y el saldo de esta lista pueden salir en cero. Actualice la página en un momento.</div>
      )}

      <div className="cifras-pedidos" role="status">
        <div className="cifra-pedido">
          <span className="cifra-titulo">Pedidos abiertos</span>
          <strong>{abiertos.length}</strong>
          <span className="cifra-detalle">{abiertos.length ? `${plural(nClientes, 'cliente', 'clientes')} · ${plural(nProductos, 'producto', 'productos')}` : 'Ninguno por entregar'}</span>
        </div>
        <div className={`cifra-pedido${tnSinProgramar > 0 ? ' cifra-atencion' : ''}`}>
          <span className="cifra-titulo">Toneladas pedidas</span>
          <strong>{redondo(tnPedidas)}</strong>
          <span className="cifra-detalle">{tnPedidas <= 0 ? 'En los pedidos abiertos' : tnSinProgramar > 0 ? `Falta programar ${formatoToneladas(tnSinProgramar)}` : 'Todo programado en envíos'}</span>
        </div>
        <div className="cifra-pedido cifra-bien">
          <span className="cifra-titulo">Despachado</span>
          <strong>{redondo(tnEnviadas)} · {pctDespachado} %</strong>
          <span className="cifra-detalle">
            {redondo(tnEntregadas)} entregadas · {redondo(Math.max(0, tnEnviadas - tnEntregadas))} en camino{estimadosTotal > 0 ? ' (con peso estimado)' : ''}
          </span>
        </div>
        <div className="cifra-pedido cifra-dorada cifra-saldo-pedidos">
          <span className="cifra-titulo">Saldo por enviar</span>
          <strong>{redondo(tnSaldo)}</strong>
          <span className="cifra-detalle">
            {tnSaldo > 0 ? `Unos ${plural(camionesSaldo, 'camión', 'camiones')}` : 'Todo despachado'}
            {nRiesgo > 0 && <> · <Link href={enlaceEstado('riesgo')} className="enlace-riesgo">{plural(nRiesgo, 'pedido en riesgo', 'pedidos en riesgo')}</Link></>}
          </span>
        </div>
        <div className="cifra-pedido">
          <span className="cifra-titulo">Próxima carga</span>
          <strong>{proximaCarga ? fechaCorta(proximaCarga) : '—'}</strong>
          <span className="cifra-detalle">{proximaCarga ? `${plural(cargasEseDia.length, 'envío', 'envíos')} · ${formatoToneladas(tnEseDia)}` : 'Sin cargas pendientes'}</span>
        </div>
      </div>

      <section className="tarjeta tarjeta-tabla-pedidos">
        <FiltrosAutomaticos className="filtros-pedidos">
          <label className="buscador-pedidos">
            <span className="solo-lector">Buscar</span>
            <Icono d="M11 19a8 8 0 1 0 0-16 8 8 0 0 0 0 16zM21 21l-4.3-4.3" />
            <input name="q" type="search" defaultValue={q ?? ''} placeholder="Buscar por código, orden de compra o producto" />
          </label>
          {estadoActual && <input type="hidden" name="estado" value={estadoActual} />}
          <nav className="segmento-estado" aria-label="Estado de los pedidos">
            {ESTADOS_FILTRO.map(([valor, nombre]) => (
              <Link key={valor} href={enlaceEstado(valor)} className={[estadoActual === valor ? 'activo' : '', valor === 'riesgo' && nRiesgo > 0 ? 'con-riesgo' : ''].join(' ').trim() || undefined}
                aria-current={estadoActual === valor ? 'true' : undefined}>
                {nombre}{valor === 'riesgo' && nRiesgo > 0 ? ` · ${nRiesgo}` : ''}
              </Link>
            ))}
          </nav>
          <label className="filtro-cliente">
            <span className="solo-lector">Cliente</span>
            <select name="cliente" defaultValue={sp.cliente ?? ''} data-auto="">
              <option value="">Todos los clientes</option>
              {(clientes ?? []).map((c) => <option key={c.id} value={c.id}>{c.razon_social}</option>)}
            </select>
          </label>
          {hayFiltros && <Link href="/pedidos" className="enlace-cancelar">Limpiar</Link>}
        </FiltrosAutomaticos>

        {pedidos.length === 0 && (
          <p className="vacio-pedidos">
            {verRiesgo ? 'Ningún pedido abierto está en riesgo.'
              : verPrioridad ? 'Ningún pedido abierto tiene prioridad alta o urgente.'
              : hayFiltros ? 'Ningún pedido coincide con los filtros.'
              : puedeCargar ? 'Todavía no hay pedidos. Cree el primero con «Nuevo pedido» o importe su planilla con «Importar desde Excel».'
              : 'Todavía no hay pedidos.'}
          </p>
        )}
        {pedidos.length > 0 && (
          <div className="tabla-desplazable">
            <table className="tabla-pedidos tabla-tarjetas">
              <thead><tr><th>Pedido y cliente</th><th>Producto</th><th>Destino</th><th>Avance del pedido</th><th>Saldo por enviar</th><th>Fecha límite</th><th className="celda-estado">Estado</th></tr></thead>
              <tbody>{pedidos.map((p) => {
                const c = calc(p);
                const pedido = c.pedidas;
                const pct = pedido > 0 ? Math.min(100, Math.round((c.enviadas / pedido) * 100)) : 0;
                const pctEntregado = pedido > 0 ? Math.min(100, (c.entregadas / pedido) * 100) : 0;
                const pctCamino = pedido > 0 ? Math.min(100 - pctEntregado, (c.enCamino / pedido) * 100) : 0;
                const abierto = ABIERTOS.includes(p.estado);
                const riesgo = enRiesgo(p);
                const plazo = p.entrega_hasta ? diasHasta(p.entrega_hasta, fechaHoy) : null;
                const nombre = p.cliente?.razon_social ?? '';
                const camionesSalidos = c.envios.reduce((t, e) => t + e.camionesSalidos, 0);
                const detalleAvance = !abierto ? `${formatoToneladas(c.entregadas)} entregadas`
                  : c.enviadas > 0 ? [c.entregadas > 0 && `${formatoToneladas(c.entregadas)} entregadas`, c.enCamino > 0.005 && `${formatoToneladas(c.enCamino)} en camino`]
                    .filter(Boolean).join(' · ') + ` · ${plural(camionesSalidos, 'camión salió', 'camiones salieron')}`
                  : c.proximaCarga ? `Sin salidas · 1.ª carga ${fechaCorta(c.proximaCarga).toLowerCase()}`
                  : c.programadas > 0 ? 'Sin salidas · sin fecha de carga' : 'Sin envíos programados';
                return (
                  <tr key={p.id} className={riesgo ? 'fila-riesgo' : undefined}>
                    <td>
                      <Link className="celda-cliente" href={`/pedidos/${p.id}`}>
                        <span className={`inicial-cliente tono-${tono(nombre)}`} aria-hidden="true">{inicialesCliente(nombre)}</span>
                        <span>
                          <strong>{nombre}</strong>{abierto && <> <ChipPrioridad prioridad={p.prioridad} titulo={p.prioridad_motivo} /></>}
                          <span className="sub-celda">{p.codigo}{p.orden_compra ? ` · OC ${p.orden_compra}` : ''}</span>
                          <ChipFaltaCarga faltan={faltaCarga.get(p.id)} />
                        </span>
                      </Link>
                    </td>
                    <td data-etiqueta="Producto">
                      <span>{p.producto}<span className="sub-celda">{formatoToneladas(pedido)} pedidas</span></span>
                    </td>
                    <td data-etiqueta="Destino">
                      <span className="celda-destino">
                        <span className="incoterm" title="Incoterm">{p.incoterm}</span>
                        <span>{p.destino?.nombre ?? '—'}{p.destino?.pais && <span className="sub-celda">{nombrePais(p.destino.pais)}</span>}</span>
                      </span>
                    </td>
                    <td data-etiqueta="Avance">
                      <span className="celda-avance-pedido">
                        <span className="cifras-programado">
                          <strong>{formatoToneladas(c.enviadas).replace(' t', '')} de {formatoToneladas(pedido)} despachadas</strong>
                          <span className={pct > 0 ? 'pct-ok' : 'pct-cero'}>{pct} %</span>
                        </span>
                        <span className="barra-avance-pedido" role="img"
                          aria-label={`${formatoToneladas(c.entregadas)} entregadas y ${formatoToneladas(c.enCamino)} en camino de ${formatoToneladas(pedido)}`}>
                          <span className="parte entregado" style={{ width: `${pctEntregado}%` }} />
                          <span className="parte en-camino" style={{ width: `${pctCamino}%` }} />
                        </span>
                        <span className="sub-celda">{detalleAvance}{c.estimados > 0 ? ' · peso estimado' : ''}</span>
                      </span>
                    </td>
                    <td data-etiqueta="Saldo por enviar">
                      <span className={`celda-saldo${riesgo ? ' en-riesgo' : ''}`}>
                        <strong>{formatoToneladas(c.saldo)}</strong>
                        {riesgo
                          ? <span className="sub-celda motivo-riesgo" title={c.riesgos.join('\n')}>{c.riesgos[0]}{c.riesgos.length > 1 ? ` (+${c.riesgos.length - 1})` : ''}</span>
                          : abierto && c.saldo > 0 ? <span className="sub-celda">≈ {plural(Math.ceil(c.saldo / TONELADAS_POR_CAMION - 0.03), 'camión', 'camiones')}</span>
                          : c.saldo <= 0 ? <span className="sub-celda">Todo despachado</span> : null}
                      </span>
                    </td>
                    <td data-etiqueta="Fecha límite">
                      <span className="celda-fecha">
                        {formatoFecha(p.entrega_hasta)}
                        {abierto && plazo !== null && <span className={`sub-celda${plazo < 0 ? ' plazo-vencido' : plazo <= 7 ? ' plazo-cerca' : ''}`}>{mayuscula(textoPlazo(plazo))}</span>}
                      </span>
                    </td>
                    <td data-etiqueta="Estado" className="celda-estado"><span className={`etiqueta pedido-${p.estado}`}>{nombreEstadoPedido(p.estado, p.cerrado_en)}</span></td>
                  </tr>
                );
              })}</tbody>
            </table>
          </div>
        )}
        {pedidos.length > 0 && (
          <div className="pie-tabla-pedidos">
            <span className="leyenda-pedidos">
              <span>Mostrando {plural(pedidos.length, 'pedido', 'pedidos')}{pedidos.length === 200 ? ' (los 200 más nuevos)' : ''}</span>
              <span><i className="muestra entregado" aria-hidden="true" />Entregado</span>
              <span><i className="muestra en-camino" aria-hidden="true" />En camino</span>
              <span><i className="muestra por-enviar" aria-hidden="true" />Por enviar</span>
            </span>
            {abiertos.length > 0 && <strong>Pedido {formatoToneladas(tnPedidas)} · despachado {formatoToneladas(tnEnviadas)} · saldo {formatoToneladas(tnSaldo)}</strong>}
          </div>
        )}
      </section>
    </div>
    </>
  );
}

/** Ícono de trazo (24×24) que acompaña a un texto; no se lee en voz alta. */
function Icono({ d }: { d: string }) {
  return (
    <svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false">
      <path d={d} />
    </svg>
  );
}

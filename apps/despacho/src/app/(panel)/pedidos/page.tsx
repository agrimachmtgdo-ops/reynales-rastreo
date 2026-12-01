import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import FiltrosAutomaticos from '@/componentes/FiltrosAutomaticos';
import { ESTADO_PEDIDO, formatoFecha, formatoToneladas, plural, proximaEntrega, TONELADAS_POR_CAMION, toneladasVivas } from '@/lib/pedidos';

import { permisosPedidos } from '@/lib/pedidosServidor';

export const dynamic = 'force-dynamic';

interface FilaPedido {
  id: string; codigo: string; orden_compra: string | null; producto: string; incoterm: string; estado: string; creado_en: string;
  toneladas: number; entrega_hasta: string;
  cliente: { razon_social: string } | null;
  destino: { nombre: string; pais: string } | null;
  envios: { toneladas: number; entrega_vigente: string; entrega_comprometida: string | null; estado: string }[];
}

const hoy = () => new Date().toLocaleDateString('en-CA', { timeZone: 'America/La_Paz' });
const NOMBRE_PAIS: Record<string, string> = { BO: 'Bolivia', PE: 'Perú', CL: 'Chile' };
/** Días entre hoy y una fecha (AAAA-MM-DD); negativo si ya pasó. */
const diasHasta = (fecha: string, desde: string) => Math.round((Date.parse(`${fecha}T12:00:00Z`) - Date.parse(`${desde}T12:00:00Z`)) / 86400000);
const ESTADOS_FILTRO: [string, string][] = [['', 'Abiertos'], ['borrador', 'Borradores'], ['cumplido', 'Cumplidos'], ['todos', 'Todos']];
const mayuscula = (t: string) => t.charAt(0).toUpperCase() + t.slice(1);
/** Día de la semana de una fecha AAAA-MM-DD («Viernes»). */
const diaSemana = (f: string) => mayuscula(new Date(`${f}T12:00:00Z`).toLocaleDateString('es-BO', { weekday: 'long', timeZone: 'UTC' }));
/** «Vie 4 dic» para la tarjeta de próxima entrega. */
const fechaCorta = (f: string) => {
  const d = new Date(`${f}T12:00:00Z`);
  const dia = d.toLocaleDateString('es-BO', { weekday: 'short', timeZone: 'UTC' }).replace('.', '');
  const mes = d.toLocaleDateString('es-BO', { month: 'short', timeZone: 'UTC' }).replace('.', '');
  return `${mayuscula(dia)} ${d.getUTCDate()} ${mes}`;
};
/** Dos letras del cliente para el círculo («Molinos Rosa Blanca» → MR). */
const inicialesCliente = (n: string) => {
  const p = n.split(/\s+/).filter((x) => /\p{L}/u.test(x) && !/^(s\.?a\.?c?\.?|s\.?r\.?l\.?|ltda\.?)$/i.test(x));
  return ((p[0]?.[0] ?? '') + (p[1]?.[0] ?? p[0]?.[1] ?? '')).toUpperCase() || '?';
};
/** Color fijo por cliente (cuatro tonos de la marca). */
const tono = (n: string) => [...n].reduce((s, c) => s + c.charCodeAt(0), 0) % 4;
const textoPlazo = (d: number) => d < 0 ? `vencida hace ${-d} ${-d === 1 ? 'día' : 'días'}` : d === 0 ? 'vence hoy' : d === 1 ? 'mañana' : `en ${d} días`;

/** Pedidos de clientes con su programa de envíos. */
export default async function PaginaPedidos({ searchParams }: { searchParams: Promise<{ estado?: string; cliente?: string; q?: string }> }) {
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  let consulta = supabase.from('pedidos')
    .select('id, codigo, orden_compra, producto, incoterm, estado, creado_en, toneladas, entrega_hasta, cliente:clientes(razon_social), destino:ubicaciones(nombre, pais), envios:programa_envios(toneladas, entrega_vigente, entrega_comprometida, estado)')
    .order('creado_en', { ascending: false })
    .limit(200);
  // Por defecto se ven los abiertos; «Todos» incluye cumplidos y cancelados.
  if (sp.estado && sp.estado !== 'todos') consulta = consulta.eq('estado', sp.estado);
  else if (!sp.estado) consulta = consulta.in('estado', ['borrador', 'confirmado', 'en_ejecucion']);
  if (sp.cliente) consulta = consulta.eq('cliente_id', sp.cliente);
  const q = sp.q?.trim();
  const patron = q?.replace(/[%,()*]/g, '');
  if (patron) consulta = consulta.or(`codigo.ilike.%${patron}%,orden_compra.ilike.%${patron}%,producto.ilike.%${patron}%`);

  const [{ data, error }, { data: clientes }, { puedeCargar }] = await Promise.all([
    consulta,
    supabase.from('clientes').select('id, razon_social').order('razon_social'),
    permisosPedidos(),
  ]);
  if (error) {
    return (
      <section className="tarjeta"><h1>Pedidos</h1>
        <div className="mensaje-error">No se pudo cargar la lista: {error.message.includes('pedidos') ? 'falta aplicar la migración de pedidos en Supabase.' : error.message}</div>
      </section>
    );
  }
  const pedidos = (data ?? []) as unknown as FilaPedido[];
  const fechaHoy = hoy();
  const hayFiltros = !!(sp.estado || sp.cliente || q);
  const abiertos = pedidos.filter((p) => ['borrador', 'confirmado', 'en_ejecucion'].includes(p.estado));
  const tnPedidas = abiertos.reduce((t, p) => t + Number(p.toneladas), 0);
  const tnSinProgramar = abiertos.reduce((t, p) => t + Math.max(0, Number(p.toneladas) - toneladasVivas(p.envios)), 0);
  const vencidos = abiertos.filter((p) => { const x = proximaEntrega(p.envios); return (x && x < fechaHoy) || p.entrega_hasta < fechaHoy; }).length;

  // Próxima entrega entre los pedidos abiertos y cuántos envíos caen ese día.
  const proximas = abiertos.map((p) => proximaEntrega(p.envios)).filter((x): x is string => !!x && x >= fechaHoy).sort();
  const proximaGeneral = proximas[0] ?? null;
  const enviosEseDia = proximaGeneral
    ? abiertos.reduce((n, p) => n + p.envios.filter((e) => e.entrega_vigente === proximaGeneral && ['planificado', 'pendiente', 'en_curso'].includes(e.estado)).length, 0)
    : 0;
  const nClientes = new Set(abiertos.map((p) => p.cliente?.razon_social)).size;
  const nProductos = new Set(abiertos.map((p) => p.producto)).size;
  const camiones = Math.ceil(tnPedidas / TONELADAS_POR_CAMION);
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
    <div className="pagina-pedidos">
      <div className="cabecera-pagina">
        <div>
          <h1>Pedidos</h1>
          <p className="ayuda">Lo que pidió cada cliente y cuánto ya está en el programa de envíos.</p>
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

      <div className="cifras-pedidos" role="status">
        <div className="cifra-pedido">
          <span className="cifra-titulo">Pedidos abiertos</span>
          <strong>{abiertos.length}</strong>
          <span className="cifra-detalle">{abiertos.length ? `${plural(nClientes, 'cliente', 'clientes')} · ${plural(nProductos, 'producto', 'productos')}` : 'Ninguno por entregar'}</span>
        </div>
        <div className="cifra-pedido">
          <span className="cifra-titulo">Toneladas pedidas</span>
          <strong>{formatoToneladas(tnPedidas)}</strong>
          <span className="cifra-detalle">{tnPedidas > 0 ? `Unos ${plural(camiones, 'camión', 'camiones')} de ${TONELADAS_POR_CAMION} t` : 'En los pedidos abiertos'}</span>
        </div>
        <div className={`cifra-pedido ${tnSinProgramar > 0 ? 'cifra-atencion' : 'cifra-bien'}`}>
          <span className="cifra-titulo">Sin programar</span>
          <strong>{formatoToneladas(tnSinProgramar)}</strong>
          <span className="cifra-detalle">{tnSinProgramar > 0 ? 'Falta repartir en envíos' : 'Todo lo pedido ya tiene envío'}</span>
        </div>
        <div className={`cifra-pedido ${vencidos > 0 ? 'cifra-alerta' : 'cifra-dorada'}`}>
          <span className="cifra-titulo">Próxima entrega</span>
          <strong>{proximaGeneral ? fechaCorta(proximaGeneral) : '—'}</strong>
          <span className="cifra-detalle">
            {vencidos > 0 ? `${plural(vencidos, 'pedido', 'pedidos')} con fecha vencida`
              : proximaGeneral ? `${plural(enviosEseDia, 'envío', 'envíos')} ese día` : 'Sin envíos programados'}
          </span>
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
              <Link key={valor} href={enlaceEstado(valor)} className={estadoActual === valor ? 'activo' : undefined} aria-current={estadoActual === valor ? 'true' : undefined}>{nombre}</Link>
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
            {hayFiltros ? 'Ningún pedido coincide con los filtros.'
              : puedeCargar ? 'Todavía no hay pedidos. Cree el primero con «Nuevo pedido» o importe su planilla con «Importar desde Excel».'
              : 'Todavía no hay pedidos.'}
          </p>
        )}
        {pedidos.length > 0 && (
          <div className="tabla-desplazable">
            <table className="tabla-pedidos tabla-tarjetas">
              <thead><tr><th>Pedido y cliente</th><th>Producto</th><th>Destino</th><th>Programado</th><th>Fecha límite</th><th>Próx. entrega</th><th className="celda-estado">Estado</th></tr></thead>
              <tbody>{pedidos.map((p) => {
                const proxima = proximaEntrega(p.envios);
                const programado = toneladasVivas(p.envios);
                const pedido = Number(p.toneladas);
                const pct = pedido > 0 ? Math.round((programado / pedido) * 100) : 0;
                const abierto = ['borrador', 'confirmado', 'en_ejecucion'].includes(p.estado);
                const falta = abierto && pct < 97;
                const atrasado = !!proxima && proxima < fechaHoy;
                const plazo = diasHasta(p.entrega_hasta, fechaHoy);
                const nombre = p.cliente?.razon_social ?? '';
                return (
                  <tr key={p.id}>
                    <td>
                      <Link className="celda-cliente" href={`/pedidos/${p.id}`}>
                        <span className={`inicial-cliente tono-${tono(nombre)}`} aria-hidden="true">{inicialesCliente(nombre)}</span>
                        <span>
                          <strong>{nombre}</strong>
                          <span className="sub-celda">{p.codigo}{p.orden_compra ? ` · OC ${p.orden_compra}` : ''}</span>
                        </span>
                      </Link>
                    </td>
                    <td data-etiqueta="Producto">
                      <span>{p.producto}<span className="sub-celda">{formatoToneladas(pedido)} pedidas</span></span>
                    </td>
                    <td data-etiqueta="Destino">
                      <span className="celda-destino">
                        <span className="incoterm" title="Incoterm">{p.incoterm}</span>
                        <span>{p.destino?.nombre ?? '—'}{p.destino?.pais && <span className="sub-celda">{NOMBRE_PAIS[p.destino.pais] ?? p.destino.pais}</span>}</span>
                      </span>
                    </td>
                    <td data-etiqueta="Programado">
                      <span className="celda-programado">
                        <span className="cifras-programado">
                          <strong>{formatoToneladas(programado).replace(' t', '')} de {formatoToneladas(pedido)}</strong>
                          <span className={falta ? 'pct-falta' : 'pct-ok'}>{pct} %</span>
                        </span>
                        <span className={`barra-programado${falta ? ' falta' : ''}`} aria-hidden="true"><span style={{ width: `${Math.min(100, pct)}%` }} /></span>
                        {falta && <span className="sub-celda plazo-cerca">Falta programar</span>}
                      </span>
                    </td>
                    <td data-etiqueta="Fecha límite">
                      <span className="celda-fecha">
                        {formatoFecha(p.entrega_hasta)}
                        {abierto && <span className={`sub-celda${plazo < 0 ? ' plazo-vencido' : plazo <= 7 ? ' plazo-cerca' : ''}`}>{mayuscula(textoPlazo(plazo))}</span>}
                      </span>
                    </td>
                    <td data-etiqueta="Próx. entrega">
                      {proxima ? (
                        <span className="celda-fecha">
                          {formatoFecha(proxima)}
                          <span className={`sub-celda${atrasado ? ' plazo-vencido' : ''}`}>{atrasado ? 'Vencida' : diaSemana(proxima)}</span>
                        </span>
                      ) : <span className="ayuda-campo">{abierto ? 'Sin envíos' : '—'}</span>}
                    </td>
                    <td data-etiqueta="Estado" className="celda-estado"><span className={`etiqueta pedido-${p.estado}`}>{ESTADO_PEDIDO[p.estado] ?? p.estado}</span></td>
                  </tr>
                );
              })}</tbody>
            </table>
          </div>
        )}
        {pedidos.length > 0 && (
          <div className="pie-tabla-pedidos">
            <span>Mostrando {plural(pedidos.length, 'pedido', 'pedidos')}{pedidos.length === 200 ? ' (los 200 más nuevos)' : ''}</span>
            {abiertos.length > 0 && <strong>Abiertos: {formatoToneladas(tnPedidas)} · programado {formatoToneladas(tnPedidas - tnSinProgramar)}</strong>}
          </div>
        )}
      </section>
    </div>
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

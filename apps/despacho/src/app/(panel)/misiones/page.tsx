import { cargarProductos } from '@/lib/productosServidor';
import Link from 'next/link';
import {
  ETAPAS, ETAPAS_EN_VIAJE, ETIQUETA_ETAPA, detalleLlegada, juntarLlegadas, llegadaDeCamion, textoLlegada, type DatosLlegadaConsulta, type Llegada,
} from '@reynales/shared';
import { crearClienteServidor } from '@/lib/supabase/server';
import { buscarMisiones, misionesActivas, POR_PAGINA, VISTAS_MISIONES, type FiltrosMisiones } from '@/lib/misiones';
import { enTransbordo, formatoHora, haceCuanto } from '@/lib/tipos';
import FiltrosAutomaticos from '@/componentes/FiltrosAutomaticos';
import { consultarPermisos } from '@/lib/permisosServidor';
import { claveDe, estadoDocumentos } from '@/lib/documentos';
import { formatoToneladas, inicialesCliente, plural, tono } from '@/lib/pedidos';

export const dynamic = 'force-dynamic';

const NOMBRE_PAIS: Record<string, string> = { BO: 'Bolivia', PE: 'Perú', CL: 'Chile' };
const ZONA = 'America/La_Paz';
/** Día local (AAAA-MM-DD) de una fecha con hora. */
const diaLocal = (f: string) => new Date(f).toLocaleDateString('en-CA', { timeZone: ZONA });
const mayuscula = (t: string) => t.charAt(0).toUpperCase() + t.slice(1);
/** «Sáb 5 dic» */
const fechaCorta = (dia: string) => {
  const d = new Date(`${dia}T12:00:00Z`);
  const sem = d.toLocaleDateString('es-BO', { weekday: 'short', timeZone: 'UTC' }).replace('.', '');
  const mes = d.toLocaleDateString('es-BO', { month: 'short', timeZone: 'UTC' }).replace('.', '');
  return `${mayuscula(sem)} ${d.getUTCDate()} ${mes}`;
};
const diasEntre = (a: string, b: string) => Math.round((Date.parse(`${b}T12:00:00Z`) - Date.parse(`${a}T12:00:00Z`)) / 86400000);
const textoDias = (d: number) => (d === 0 ? 'hoy' : d === 1 ? 'mañana' : `en ${d} días`);

type Docs = { tipo: string; etiqueta: string | null; reemplazado_por: string | null }[];
/** Documentos obligatorios que faltan (factura; DEX si sale de Bolivia). */
const faltanDocs = (docs: Docs | null | undefined, pais: string | undefined) =>
  estadoDocumentos((docs ?? []).filter((d) => !d.reemplazado_por).map((d) => claveDe(d.tipo, d.etiqueta)), pais)
    .filter((e) => e.obligatorio && !e.tiene).map((e) => e.nombre);

export default async function PaginaMisiones({ searchParams }: { searchParams: Promise<FiltrosMisiones> }) {
  const filtros = await searchParams;
  const pagina = Math.max(1, Math.floor(Number(filtros.pagina) || 1));
  const [{ filas: misiones, total, error }, productos, activas, { data: permisos }] = await Promise.all([
    buscarMisiones(filtros, POR_PAGINA, (pagina - 1) * POR_PAGINA),
    cargarProductos(),
    misionesActivas(),
    consultarPermisos(),
  ]);
  const paginas = Math.max(1, Math.ceil(total / POR_PAGINA));
  if (error) return <div className="mensaje-error">{error}</div>;

  const hoy = new Date().toLocaleDateString('en-CA', { timeZone: ZONA });
  const vista = filtros.vista === 'entregadas' || filtros.vista === 'todas' ? filtros.vista : '';
  const hayFiltros = !!(filtros.q || filtros.etapa || filtros.desde || filtros.hasta || filtros.producto || vista);
  const soloFiltros = Object.entries(filtros).filter(([k, v]) => k !== 'pagina' && typeof v === 'string' && v !== '') as [string, string][];
  const parametros = new URLSearchParams(soloFiltros).toString();
  const enlacePagina = (n: number) => `/misiones?${new URLSearchParams([...soloFiltros, ['pagina', String(n)]]).toString()}`;
  /** Cambia de segmento conservando búsqueda, producto y fechas (la etapa se quita porque manda sobre el segmento). */
  const enlaceVista = (v: string) => {
    const u = new URLSearchParams(soloFiltros.filter(([k]) => k !== 'vista' && k !== 'etapa'));
    if (v) u.set('vista', v);
    const t = u.toString();
    return t ? `/misiones?${t}` : '/misiones';
  };

  // Cifras de arriba: siempre sobre todas las misiones abiertas, sin importar los filtros.
  const porSalir = activas.filter((m) => m.etapa === 'programado' || m.etapa === 'cargado').length;
  const enCamino = activas.filter((m) => ['en_ruta', 'en_frontera', 'cruzo_frontera'].includes(m.etapa)).length;
  const conDocsPendientes = activas.filter((m) => faltanDocs(m.documentos, m.destino?.pais).length > 0).length;
  const atrasadas = activas.filter((m) => m.entrega_comprometida && diaLocal(m.entrega_comprometida) < hoy).length;
  const ultimaSenal = (m: (typeof misiones)[number]) =>
    m.asignaciones.filter((a) => a.etapa !== 'cancelado').map((a) => a.ultima_senal).filter((t): t is string => !!t).sort().at(-1) ?? null;
  // C6: llegada estimada de los camiones en viaje de esta página, en una sola consulta (mismo cálculo que la ficha).
  const enViajePagina = misiones.filter((m) => m.asignaciones.some((a) => (ETAPAS_EN_VIAJE as readonly string[]).includes(a.etapa))).map((m) => m.id);
  let datosLlegada: DatosLlegadaConsulta | null = null;
  if (enViajePagina.length > 0) {
    const supabase = await crearClienteServidor();
    const { data } = await supabase.rpc('llegada_estimada_datos', { p_misiones: enViajePagina, p_con_ruta: true });
    datosLlegada = (data as DatosLlegadaConsulta | null) ?? null;
  }
  const ahora = Date.now();
  /** Llegada de los camiones en viaje del tramo activo; sin datos de la consulta, «Sin estimación». */
  const llegadaMision = (camiones: { id: string; etapa: string }[]): Llegada | null => {
    const enViaje = camiones.filter((a) => (ETAPAS_EN_VIAJE as readonly string[]).includes(a.etapa));
    if (enViaje.length === 0) return null;
    return juntarLlegadas(enViaje.map((a) => {
      const c = datosLlegada?.camiones.find((x) => x.asignacion_id === a.id);
      return c ? llegadaDeCamion(c, datosLlegada?.eta, ahora) : { estado: 'sin_estimacion', motivo: 'sin_datos' } as const;
    }));
  };
  const atrasadasPagina = misiones.filter((m) => m.etapa !== 'entregado' && m.etapa !== 'cancelado' && m.entrega_comprometida && diaLocal(m.entrega_comprometida) < hoy).length;

  return (
    <div className="pagina-misiones">
      <div className="cabecera-pagina">
        <div>
          <h1>Misiones</h1>
          <p className="ayuda">Cada viaje de camiones desde fábrica hasta la entrega al cliente.</p>
        </div>
        <div className="botones">
          <a className="enlace-plantilla" href={`/misiones/exportar${parametros ? `?${parametros}` : ''}`}>
            <Icono d="M12 3v12M7 10l5 5 5-5M5 21h14" />Exportar a Excel
          </a>
          <Link className="enlace-plantilla" href="/reportes/despachos">
            <Icono d="M3 7h11v9H3zM14 10h4l3 3v3h-7" />Ver despachos de planta
          </Link>
          {permisos.editaOperacion && (
            <Link className="boton secundario" href="/misiones/nueva" title="Viaje fuera del Programa (los de un pedido se crean desde Programa de envíos)">
              <Icono d="M12 5v14M5 12h14" />Misión fuera del Programa
            </Link>
          )}
        </div>
      </div>

      <div className="cifras-pedidos" role="status">
        <div className="cifra-pedido">
          <span className="cifra-titulo">Por salir de fábrica</span>
          <strong>{porSalir}</strong>
          <span className="cifra-detalle">Programadas o cargadas</span>
        </div>
        <div className={`cifra-pedido ${enCamino > 0 ? 'cifra-bien' : ''}`}>
          <span className="cifra-titulo">En camino</span>
          <strong>{enCamino}</strong>
          <span className="cifra-detalle">En ruta o en frontera</span>
        </div>
        <div className={`cifra-pedido ${conDocsPendientes > 0 ? 'cifra-atencion' : ''}`}>
          <span className="cifra-titulo">Documentos pendientes</span>
          <strong>{conDocsPendientes}</strong>
          <span className="cifra-detalle">{conDocsPendientes > 0 ? 'Falta factura o DEX' : 'Todo en orden'}</span>
        </div>
        <div className={`cifra-pedido ${atrasadas > 0 ? 'cifra-alerta' : ''}`}>
          <span className="cifra-titulo">Atrasadas</span>
          <strong>{atrasadas}</strong>
          <span className="cifra-detalle">{atrasadas > 0 ? 'Pasó la entrega comprometida' : 'Ninguna fuera de plazo'}</span>
        </div>
      </div>

      <section className="tarjeta tarjeta-tabla-pedidos">
        <FiltrosAutomaticos className="filtros-pedidos filtros-mision">
          <label className="buscador-pedidos">
            <span className="solo-lector">Buscar</span>
            <Icono d="M11 19a8 8 0 1 0 0-16 8 8 0 0 0 0 16zM21 21l-4.3-4.3" />
            <input name="q" type="search" defaultValue={filtros.q ?? ''} placeholder="Código, placa, cliente, factura…" title="Busca por código, placa, cliente, factura, guía o DEX" />
          </label>
          {vista && <input type="hidden" name="vista" value={vista} />}
          <nav className="segmento-estado" aria-label="Misiones a mostrar">
            {VISTAS_MISIONES.map(([valor, nombre]) => {
              const activo = !filtros.etapa && vista === valor;
              return <Link key={valor} href={enlaceVista(valor)} className={activo ? 'activo' : undefined} aria-current={activo ? 'true' : undefined}>{nombre}</Link>;
            })}
          </nav>
          <label className="filtro-cliente">
            <span className="solo-lector">Etapa</span>
            <select name="etapa" defaultValue={filtros.etapa ?? ''}>
              <option value="">Etapa: todas</option>
              {ETAPAS.map((e) => <option key={e} value={e}>{ETIQUETA_ETAPA[e]}</option>)}
            </select>
          </label>
          <label className="filtro-cliente">
            <span className="solo-lector">Producto</span>
            <select name="producto" defaultValue={filtros.producto ?? ''} data-auto="">
              <option value="">Producto: todos</option>
              {productos.map((p) => <option key={p.id} value={p.id}>{p.nombre}{p.activo ? '' : ' (inactivo)'}</option>)}
            </select>
          </label>
          <span className="fechas-mision">
            <label><span className="solo-lector">Creada desde</span><input type="date" name="desde" defaultValue={filtros.desde ?? ''} aria-label="Creada desde" /></label>
            <span aria-hidden="true">–</span>
            <label><span className="solo-lector">Creada hasta</span><input type="date" name="hasta" defaultValue={filtros.hasta ?? ''} aria-label="Creada hasta" /></label>
          </span>
          {hayFiltros && <Link href="/misiones" className="enlace-cancelar">Limpiar</Link>}
          <input type="hidden" name="pagina" defaultValue="" />
        </FiltrosAutomaticos>

        {misiones.length === 0 && (
          <p className="vacio-pedidos">
            {filtros.q || filtros.etapa || filtros.desde || filtros.hasta || filtros.producto
              ? 'Ninguna misión coincide con la búsqueda.'
              : vista === 'entregadas' ? 'Todavía no hay misiones entregadas.'
              : vista === 'todas' ? 'Aún no hay misiones. Cree la primera con «Nueva misión».'
              : 'No hay misiones en curso. Cree una con «Nueva misión» o vea las entregadas.'}
          </p>
        )}
        {misiones.length > 0 && (
          <div className="tabla-desplazable">
            <table className="tabla-pedidos tabla-tarjetas lista-misiones">
              <thead>
                <tr><th>Misión</th><th>Cliente y destino</th><th>Entrega</th><th>Camiones y carga</th><th>Documentos</th><th className="celda-estado">Etapa</th></tr>
              </thead>
              <tbody>
                {misiones.map((m) => {
                  // QA-10: con transbordo se muestran los camiones del tramo que va en camino; el peso sigue siendo el de fábrica.
                  const vivos = m.asignaciones.filter((a) => a.etapa !== 'cancelado');
                  const tramoActivo = Math.max(1, ...vivos.filter((a) => a.etapa !== 'programado').map((a) => a.tramo ?? 1));
                  const fabrica = vivos.filter((a) => (a.tramo ?? 1) === 1);
                  const camiones = vivos.filter((a) => (a.tramo ?? 1) === tramoActivo);
                  const entregados = camiones.filter((a) => a.etapa === 'entregado').length;
                  const conPeso = fabrica.filter((a) => a.toneladas_cargadas != null);
                  const cargadas = conPeso.reduce((t, a) => t + Number(a.toneladas_cargadas), 0);
                  const sinPeso = fabrica.filter((a) => a.toneladas_cargadas == null && a.etapa !== 'programado').length;
                  const abierta = m.etapa !== 'entregado' && m.etapa !== 'cancelado';
                  const dia = m.entrega_comprometida ? diaLocal(m.entrega_comprometida) : null;
                  const atrasada = abierta && !!dia && dia < hoy;
                  const ultima = ultimaSenal(m);
                  const faltan = faltanDocs(m.documentos, m.destino?.pais);
                  const etiquetaEtapa = enTransbordo(m.asignaciones, Math.max(1, ...m.tramos.map((t) => t.numero))) ? 'En transbordo' : ETIQUETA_ETAPA[m.etapa];
                  const nombre = m.cliente?.razon_social ?? '—';
                  const producto = m.producto?.nombre ?? m.tipo_carga ?? m.envio?.pedido?.producto;
                  const placas = camiones.map((a) => a.vehiculo?.placa).filter(Boolean);
                  const llegada = abierta ? llegadaMision(camiones) : null;
                  return (
                    <tr key={m.id}>
                      <td>
                        <Link className="codigo-mision" href={`/misiones/${m.id}`}>{m.codigo}</Link>
                        {m.envio?.pedido
                          ? <span className="sub-celda"><Link href={`/programa/${m.envio.id}`}>{m.envio.pedido.codigo} · envío {m.envio.numero}</Link></span>
                          : <span className="chip-mision m-dorado" title="Creada a mano, sin envío del Programa: no cuenta en el saldo del pedido">Fuera de programa</span>}
                        <span className="sub-celda">Creada {formatoHora(m.creado_en)}</span>
                      </td>
                      <td data-etiqueta="Cliente y destino">
                        <span className="celda-cliente">
                          <span className={`inicial-cliente tono-${tono(nombre)}`} aria-hidden="true">{inicialesCliente(nombre)}</span>
                          <span>
                            <strong>{nombre}</strong>
                            <span className="sub-celda">
                              {m.destino?.nombre ?? '—'}{m.destino?.pais ? `, ${NOMBRE_PAIS[m.destino.pais] ?? m.destino.pais}` : ''}{producto ? ` · ${producto}` : ''}
                            </span>
                          </span>
                        </span>
                      </td>
                      <td data-etiqueta="Entrega">
                        {dia ? (
                          <span className="celda-fecha">
                            <strong className={atrasada ? 'texto-atrasado' : undefined}>{fechaCorta(dia)}</strong>
                            {atrasada ? <span className="chip-mision m-rojo">Atrasada</span>
                              : abierta ? <span className="sub-celda">{textoDias(diasEntre(hoy, dia))}</span>
                              : <span className="sub-celda">{formatoHora(m.entrega_comprometida)}</span>}
                          </span>
                        ) : <span className="sub-celda">Sin fecha</span>}
                        {llegada && (
                          <span className="sub-celda" title={detalleLlegada(llegada)}>
                            Llegada estimada: <strong>{textoLlegada(llegada, formatoHora)}</strong>
                          </span>
                        )}
                      </td>
                      <td data-etiqueta="Camiones y carga">
                        {camiones.length === 0 ? <span className="sub-celda">Sin camión</span> : (
                          <>
                            <strong className="dato-principal">
                              {entregados > 0 ? `${entregados} de ${camiones.length} ${camiones.length === 1 ? 'entregado' : 'entregados'}` : plural(camiones.length, 'camión', 'camiones')}
                              {tramoActivo > 1 ? ` (tramo ${tramoActivo})` : ''}
                              {conPeso.length > 0 ? ` · ${formatoToneladas(cargadas)}` : ''}
                            </strong>
                            <span className="sub-celda" title={camiones.map((a) => `${a.vehiculo?.placa ?? ''} · ${a.conductor?.nombre ?? ''}`).join('\n')}>
                              {camiones.length === 1
                                ? [camiones[0]?.vehiculo?.placa, camiones[0]?.conductor?.nombre].filter(Boolean).join(' · ')
                                : placas.length > 2 ? `${placas.slice(0, 2).join(', ')} y ${placas.length - 2} más` : placas.join(', ')}
                            </span>
                            {conPeso.length === 0 && <span className="sub-celda">{m.tonelaje_objetivo ? `Previsto ${formatoToneladas(Number(m.tonelaje_objetivo))}` : 'Sin peso registrado'}</span>}
                            {sinPeso > 0 && <span className="chip-mision m-rojo">{sinPeso === 1 ? '1 sin peso' : `${sinPeso} sin peso`}</span>}
                          </>
                        )}
                      </td>
                      <td data-etiqueta="Documentos">
                        {faltan.length === 0
                          ? <span className="chip-mision m-verde" title="Documentos obligatorios completos">✓ Completos</span>
                          : <span className="chip-mision m-dorado" title={`Faltan: ${faltan.join(' y ')}`}>Falta: {faltan.join(' y ')}</span>}
                        <span className="sub-celda">{m.factura ? `Factura ${m.factura}` : 'Sin factura'}</span>
                      </td>
                      <td data-etiqueta="Etapa" className="celda-estado">
                        <span className={`etiqueta ${m.etapa}`}>{etiquetaEtapa}</span>
                        {abierta && (
                          <span className="sub-celda" title={formatoHora(ultima)}>
                            {m.etapa === 'programado' && !ultima ? 'Sin señal aún' : `Señal ${ultima ? haceCuanto(ultima) : 'nunca'}`}
                          </span>
                        )}
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        )}
        {misiones.length > 0 && (
          <div className="pie-tabla-pedidos">
            <span role="status">
              Mostrando {(pagina - 1) * POR_PAGINA + 1}–{(pagina - 1) * POR_PAGINA + misiones.length} de {plural(total, 'misión', 'misiones')}
              {atrasadasPagina > 0 ? ` · ${plural(atrasadasPagina, 'atrasada', 'atrasadas')}` : ''}
            </span>
            {paginas > 1 && (
              <nav className="paginas-mision" aria-label="Páginas de misiones">
                {pagina > 1 ? <Link className="boton secundario" href={enlacePagina(pagina - 1)}>Anterior</Link> : <span className="boton secundario deshabilitado" aria-disabled="true">Anterior</span>}
                <strong>Página {pagina} de {paginas}</strong>
                {pagina < paginas ? <Link className="boton secundario" href={enlacePagina(pagina + 1)}>Siguiente</Link> : <span className="boton secundario deshabilitado" aria-disabled="true">Siguiente</span>}
              </nav>
            )}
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

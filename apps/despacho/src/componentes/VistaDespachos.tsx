import Link from 'next/link';
import {
  camiones, AGRUPACIONES, ESTADOS, FILAS_DETALLE, agrupar, atajos, camionesFaltantes, consultaFiltros, diaMes, entero, horaMin, nombreEstado, nombrePais,
  t1, t2, textoFiltros, textoPresentacion, type FilaDespacho, type FiltrosDespacho, type Totales,
} from '@/lib/despachos';
import type { OpcionesDespacho } from '@/lib/despachosServidor';
import FiltrosDespachos from '@/componentes/FiltrosDespachos';

const RUTA = '/reportes/despachos';

/** Contenido de «Despachos de planta» (diseño Subframe «Despachos de planta - v1» escritorio y celular). */
export default function VistaDespachos({ f, filas, t, programado, opciones, error, autor, hoy, nav }: {
  f: FiltrosDespacho; filas: FilaDespacho[]; t: Totales; programado: number; opciones: OpcionesDespacho; error?: string; autor: string; hoy: string; nav: React.ReactNode;
}) {
  const q = consultaFiltros(f);
  const enlace = (c: Parameters<typeof consultaFiltros>[1]) => `${RUTA}?${consultaFiltros(f, c)}`;
  const nombreProductos = f.productos.length
    ? f.productos.map((id) => opciones.productos.find((x) => x.id === id)?.nombre ?? '—').join(', ').toLowerCase()
    : 'todos los productos';
  const revisar = filas.filter((x) => x.revisar.length);
  const avance = programado > 0 ? t.toneladas / programado : null;
  const faltan = camionesFaltantes(t.toneladas, programado);
  const grupos = agrupar(filas, f.agrupar);
  const maximo = Math.max(1, ...grupos.map((g) => g.toneladas));
  const visibles = f.todos ? filas : filas.slice(0, FILAS_DETALLE);
  const filtrosTexto = textoFiltros(f, opciones);
  const listaAtajos = atajos(hoy).map((a) => ({ id: a.id, texto: a.texto, activo: a.desde === f.desde && a.hasta === f.hasta, href: enlace({ desde: a.desde, hasta: a.hasta }) }));
  const emitido = new Intl.DateTimeFormat('es-BO', { timeZone: 'America/La_Paz', dateStyle: 'short', timeStyle: 'short' }).format(new Date());

  return (
    <div className="pagina-despachos">
      {nav}
      <div className="dp-impresion solo-imprimir">
        {/* eslint-disable-next-line @next/next/no-img-element */}
        <img src="/logo.png" alt="Industrias Reynales" />
        <p>{filtrosTexto}<br />Emitido {emitido} por {autor}</p>
      </div>
      <FiltrosDespachos key={q} ruta={RUTA} desde={f.desde} hasta={f.hasta} hoy={hoy}
        productos={opciones.productos} clientes={opciones.clientes} destinos={opciones.destinos} transportistas={opciones.transportistas}
        paises={opciones.paises.map((x) => ({ id: x, nombre: nombrePais(x) }))}
        elegidos={{ productos: f.productos, clientes: f.clientes, destinos: f.destinos, pais: f.pais, transportista: f.transportista, presentacion: f.presentacion, estado: f.estado }}
        atajos={listaAtajos} agrupar={f.agrupar === 'producto' ? null : f.agrupar} estados={ESTADOS} />
      {error && <p className="mensaje-error tarjeta">No se pudieron leer los despachos: {error}</p>}

      {revisar.length > 0 && (
        <section className="dp-revisar" aria-label="Para revisar">
          <strong>Para revisar · {revisar.reduce((s, x) => s + x.revisar.length, 0)}</strong>
          <ul>
            {revisar.slice(0, 6).map((x) => (
              <li key={x.id}>{x.mision} ({x.placa ?? 'sin placa'}) {x.revisar.join(' y ')} · <Link href={`/misiones/${x.mision_id}`}>Ver camión</Link></li>
            ))}
            {revisar.length > 6 && <li>y {revisar.length - 6} camiones más (marcados en rojo en el detalle).</li>}
          </ul>
        </section>
      )}

      <section className="rr-cifras dp-cifras" aria-label="Cifras del período">
        <article className="rr-cifra rr-cifra-verde">
          <h3>Despachado · {nombreProductos}</h3>
          <p className="rr-cifra-valor">{t1(t.toneladas)}<small>t</small></p>
          <p className="rr-cifra-pie">
            {t.previstas > 0
              ? `${t1(t.pesadas)} t pesadas en balanza + ${t1(t.previstas)} t previstas (${camiones(t.sinTicket)} sin ticket)`
              : t.camiones ? 'Todo pesado en balanza' : 'Sin despachos en estas fechas'}
          </p>
        </article>
        <article className="rr-cifra cumple">
          <h3>Contra lo programado</h3>
          <p className="rr-cifra-valor">{avance == null ? '—' : `${Math.round(avance * 100)} %`}</p>
          <p className="rr-cifra-pie">
            {programado > 0
              ? `${t1(t.toneladas)} de ${t1(programado)} t programadas en estos días${faltan ? ` · ${faltan === 1 ? 'faltó' : 'faltaron'} ${camiones(faltan)}` : ''}`
              : 'Sin envíos programados con carga en estas fechas'}
          </p>
        </article>
        <article className="rr-cifra cumple">
          <h3>Camiones despachados</h3>
          <p className="rr-cifra-valor">{t.camiones}</p>
          <p className="rr-cifra-pie">{t.porDestino.slice(0, 3).map((d) => `${d.camiones} a ${d.destino}${d.transbordo ? ` (${d.transbordo} con transbordo)` : ''}`).join(' · ') || '—'}</p>
        </article>
        <article className="rr-cifra informativo">
          <h3>Clientes y destinos</h3>
          <p className="rr-cifra-valor dp-cifra-texto">{t.clientes} cliente{t.clientes === 1 ? '' : 's'}</p>
          <p className="rr-cifra-pie">{t.destinos} destino{t.destinos === 1 ? '' : 's'}{t.porPais.map((x) => ` · ${x.pais} ${t1(x.toneladas)} t`).join('')}</p>
        </article>
      </section>
      {t.fuera.length > 0 && (
        <p className="dp-nota-fuera">
          Fuera del filtro y sin sumar: {t.fuera.map((x) => `${t1(x.toneladas)} t de ${x.producto.toLowerCase()} que viajaron en ${x.misiones.length === 1 ? `el camión ${x.misiones[0]}` : `${x.misiones.length} camiones`}`).join('; ')}.
        </p>
      )}

      <section className="rr-tarjeta dp-resumen">
        <div className="rr-tarjeta-cabeza">
          <div>
            <h2>Resumen por {AGRUPACIONES.find((g) => g.id === f.agrupar)!.texto.toLowerCase()}</h2>
            <p>Cada camión se cuenta una vez; si lleva dos productos, sus toneladas se reparten.</p>
          </div>
          <nav className="rr-segmento no-imprimir" aria-label="Agrupar por">
            {AGRUPACIONES.map((g) => (
              <Link key={g.id} href={enlace({ agrupar: g.id })} className={g.id === f.agrupar ? 'activo' : undefined} aria-current={g.id === f.agrupar ? 'true' : undefined}>{g.texto}</Link>
            ))}
          </nav>
        </div>
        {grupos.length === 0 ? <p className="rr-sin-datos">No hay despachos con estos filtros.</p> : (
          <ul className="dp-grupos">
            {grupos.map((g) => (
              <li key={g.clave}>
                <div className="dp-grupo-fila">
                  <strong>{g.nombre}</strong>
                  <span className="rr-barra" aria-hidden="true"><span style={{ width: `${(100 * g.toneladas) / maximo}%` }} /></span>
                  <strong className="dp-num">{t1(g.toneladas)} t</strong>
                </div>
                <small>{camiones(g.camiones)} · {g.clientes} cliente{g.clientes === 1 ? '' : 's'} · sacos: {entero(g.sacos)} · granel: {t1(g.granelT)} t</small>
              </li>
            ))}
          </ul>
        )}
        {f.agrupar === 'producto' && t.fuera.map((x) => (
          <div key={x.producto_id ?? x.producto} className="dp-fuera">
            <span>Fuera del filtro, no suma: {x.producto.toLowerCase()} · ({t1(x.toneladas)} t){x.sacos ? ` · (${entero(x.sacos)} sacos)` : ''} en {x.misiones.length === 1 ? `el camión ${x.misiones[0]}` : `${x.misiones.length} camiones`}{x.junto.length ? ` (viajó junto con ${x.junto.join(', ')})` : ''}</span>
            {x.producto_id && <Link className="no-imprimir" href={enlace({ productos: [...f.productos, x.producto_id] })}>Agregar al filtro</Link>}
          </div>
        ))}
      </section>

      <section className="rr-tarjeta dp-detalle">
        <div className="rr-tarjeta-cabeza">
          <div>
            <h2>Detalle por camión</h2>
            <p>{camiones(filas.length)} con los filtros elegidos · del más reciente al más antiguo · el Excel trae además bruto, tara, ticket, chofer, precinto, factura, guía y DEX</p>
          </div>
        </div>
        {filas.length === 0 ? <p className="rr-sin-datos">No hay camiones que hayan salido de planta con estos filtros.</p> : (
          <>
            <div className="tabla-desplazable dp-tabla-caja">
              <table className="dp-tabla">
                <thead>
                  <tr><th>Salida</th><th>Misión · pedido</th><th>Cliente · destino</th><th>Producto · lote</th><th className="numero">Sacos</th><th className="numero">Neto (t)</th><th>Placa · transportista</th><th>Estado</th></tr>
                </thead>
                <tbody>
                  {visibles.map((x) => <FilasCamion key={x.id} x={x} f={f} enlace={enlace} />)}
                </tbody>
                <tfoot>
                  {filas.length > visibles.length && (
                    <tr className="dp-mostrando no-imprimir"><td colSpan={8}><Link href={enlace({ todos: true })}>Mostrando {visibles.length} de {filas.length} camiones · Ver los {filas.length}</Link></td></tr>
                  )}
                  <tr className="dp-total">
                    <td colSpan={4}>Total · {camiones(filas.length)} · {nombreProductos}</td>
                    <td className="numero">{entero(t.sacos)}</td><td className="numero">{t2(t.toneladas)}</td><td colSpan={2} />
                  </tr>
                </tfoot>
              </table>
            </div>
            <ul className="dp-tarjetas" aria-label="Camiones">
              {visibles.map((x) => <TarjetaCamion key={x.id} x={x} f={f} enlace={enlace} />)}
              {filas.length > visibles.length && <li className="dp-mostrando-cel"><Link href={enlace({ todos: true })}>Mostrando {visibles.length} de {filas.length} camiones · Ver los {filas.length}</Link></li>}
              <li className="dp-total-cel">Total · {filas.length} camiones · {entero(t.sacos)} sacos · <strong>{t2(t.toneladas)} t</strong></li>
            </ul>
          </>
        )}
      </section>
    </div>
  );
}

type Enlace = (c: Parameters<typeof consultaFiltros>[1]) => string;

function Estado({ x }: { x: FilaDespacho }) {
  if (x.diasFrontera != null && x.diasFrontera > 2) return <span className="dp-estado alerta">En frontera · {Math.floor(x.diasFrontera)} días</span>;
  return <span className={`dp-estado e-${x.estado}`}>{nombreEstado(x.estado)}</span>;
}

const destinoTexto = (x: FilaDespacho) => [
  `${x.destino}${x.pais ? ` (${nombrePais(x.pais)})` : ''}`, x.incoterm,
  x.transbordo ? `transbordo${x.sigueEn.length ? ` → ${x.sigueEn.join(', ')}` : ''}` : null,
].filter(Boolean).join(' · ');

/** Una fila por camión y, si lleva más de un producto, una línea más por producto (la que no está en el filtro, en gris). */
function FilasCamion({ x, f, enlace }: { x: FilaDespacho; f: FiltrosDespacho; enlace: Enlace }) {
  const [primera, ...resto] = [...x.lineas.filter((l) => l.suma), ...x.lineas.filter((l) => !l.suma)];
  return (
    <>
      <tr className={`dp-camion${x.revisar.length ? ' dp-revisar-fila' : ''}${resto.length ? ' con-lineas' : ''}`}>
        <td><strong>{diaMes(x.salida)}</strong><small>{horaMin(x.salida)}</small></td>
        <td><Link href={`/misiones/${x.mision_id}`} className="dp-mision">{x.mision}</Link><small>{[x.pedido, x.orden_compra ? `OC ${x.orden_compra}` : null].filter(Boolean).join(' · ') || '—'}</small></td>
        <td>{x.cliente}<small>{destinoTexto(x)}</small></td>
        <LineaCeldas l={primera!} f={f} enlace={enlace} x={x} />
        <td>{x.placa ?? '—'}<small>{x.transportista ?? '—'}</small></td>
        <td><Estado x={x} /></td>
      </tr>
      {resto.map((l, i) => (
        <tr key={i} className={`dp-linea${l.suma ? '' : ' fuera'}${i === resto.length - 1 ? ' ultima' : ''}`}>
          <td /><td /><td>{l.suma ? <small>Mismo camión</small> : <small>Mismo camión · fuera del filtro</small>}</td>
          <LineaCeldas l={l} f={f} enlace={enlace} x={x} />
          <td /><td />
        </tr>
      ))}
    </>
  );
}

function LineaCeldas({ l, x, f, enlace }: { l: FilaDespacho['lineas'][number]; x: FilaDespacho; f: FiltrosDespacho; enlace: Enlace }) {
  const sacos = textoPresentacion(l.presentacion) === 'sacos' && l.unidades != null ? entero(l.unidades) : '—';
  if (!l.suma) {
    return (
      <>
        <td className="dp-gris">{l.producto}{textoPresentacion(l.presentacion) && ` · ${textoPresentacion(l.presentacion)}`}
          <small>{l.lote ? `Lote ${l.lote} · ` : ''}no suma al total{l.producto_id && <> · <Link className="no-imprimir" href={enlace({ productos: [...f.productos, l.producto_id] })}>Agregar al filtro</Link></>}</small>
        </td>
        <td className="numero dp-gris">{sacos === '—' ? '—' : `(${sacos})`}</td>
        <td className="numero dp-gris">({t2(l.toneladas)})</td>
      </>
    );
  }
  return (
    <>
      <td>{l.producto}{textoPresentacion(l.presentacion) && ` · ${textoPresentacion(l.presentacion)}`}<small>{l.lote ? `Lote ${l.lote}` : 'Sin lote registrado'}</small></td>
      <td className="numero">{sacos}</td>
      <td className="numero"><strong>{t2(l.toneladas)}</strong>{!x.pesado && <span className="dp-previsto">Sin ticket · previsto</span>}</td>
    </>
  );
}

/** En el celular, cada camión es una tarjeta (diseño «Despachos de planta - v1 celular»). */
function TarjetaCamion({ x, f, enlace }: { x: FilaDespacho; f: FiltrosDespacho; enlace: Enlace }) {
  const lineas = [...x.lineas.filter((l) => l.suma), ...x.lineas.filter((l) => !l.suma)];
  return (
    <li className={`dp-tarjeta${x.revisar.length ? ' dp-revisar-fila' : ''}`}>
      <div className="dp-tarjeta-cabeza">
        <Link href={`/misiones/${x.mision_id}`} className="dp-mision">{x.mision} · {diaMes(x.salida)} {horaMin(x.salida)}</Link>
        <Estado x={x} />
      </div>
      <p className="dp-tarjeta-cliente">{x.cliente} → {x.destino}{x.pais ? ` (${nombrePais(x.pais)})` : ''}</p>
      {lineas.map((l, i) => (
        <div key={i} className={`dp-tarjeta-linea${l.suma ? '' : ' dp-gris'}`}>
          <div>
            <span>{l.producto}</span>
            <small>{[l.lote ? `Lote ${l.lote}` : null, l.unidades != null && textoPresentacion(l.presentacion) === 'sacos' ? `${entero(l.unidades)} sacos` : null, l.suma ? null : 'no suma al total'].filter(Boolean).join(' · ')}
              {!l.suma && l.producto_id && <> · <Link href={enlace({ productos: [...f.productos, l.producto_id] })}>Agregar al filtro</Link></>}</small>
          </div>
          <div className="dp-tarjeta-t">
            <strong>{l.suma ? `${t2(l.toneladas)} t` : `(${t2(l.toneladas)} t)`}</strong>
            {l.suma && !x.pesado && <span className="dp-previsto">Previsto</span>}
          </div>
        </div>
      ))}
      <small className="dp-tarjeta-pie">{[x.placa, x.transportista, x.transbordo ? 'transbordo' : null].filter(Boolean).join(' · ')}</small>
    </li>
  );
}

import Link from 'next/link';
import FiltrosAutomaticos from '@/componentes/FiltrosAutomaticos';
import FormularioAccion from '@/componentes/FormularioAccion';
import FormularioPrecio from '@/componentes/FormularioPrecio';
import AvisoTipoCambio from '@/componentes/AvisoTipoCambio';
import { formatoTc, type EstadoTipoCambio } from '@/lib/tipoCambio';
import { formatoFecha, INCOTERMS } from '@/lib/pedidos';
import AvisoPrecios from '@/componentes/AvisoPrecios';
import AvisoMercado from '@/componentes/AvisoMercado';
import type { EstadoMercado } from '@/lib/mercado';
import {
  avisosPrecio, cambioPct, celdaPrecio, columnasIncoterm, DIAS_AVISO, diaMes, estaVigente, margen, montoUsd,
  type Celda, type PrecioRef, type PropuestaPrecio,
} from '@/lib/precios';
import { cerrarPrecioReferencia, guardarPrecioReferencia, quitarPrecioReferencia } from '../pedidos/cotizaciones/acciones';
import { proponerPrecio, retirarPropuesta } from './acciones';
import PestanasPrecios from './PestanasPrecios';
import RespuestaPropuesta from './RespuestaPropuesta';

const FILTROS = [['', 'Todos'], ['vigentes', 'Vigentes'], ['vencer', 'Por vencer'], ['sin', 'Sin precio'], ['aprobar', 'Por aprobar']] as const;
const ESTADO_PROPUESTA = { pendiente: 'Por aprobar', aprobada: 'Aprobada', devuelta: 'Devuelta', retirada: 'Retirada' } as const;
/** «04/12 · 02:40» en hora de La Paz. */
const momento = (t: string) => {
  const f = new Date(new Date(t).getTime() - 4 * 3600 * 1000).toISOString(); // La Paz: UTC−4 todo el año
  return `${f.slice(8, 10)}/${f.slice(5, 7)} · ${f.slice(11, 16)}`;
};
const pct = (n: number | null) => (n == null ? '—' : `${n > 0 ? '+' : n < 0 ? '−' : ''}${Math.abs(n).toLocaleString('es-BO', { maximumFractionDigits: 1 })} %`);
export type Producto = { id: string; nombre: string; presentacion: string | null };

/** Pantalla del módulo Precios con los datos ya leídos (la página los trae de Supabase). */
export default function VistaPrecios({ productos, precios, propuestas = [], nombres, tc, mercado = null, edita, propone = false, esAdmin, hoy, sp }: {
  productos: Producto[];
  precios: PrecioRef[];
  /** Propuestas del comercial: todas para quien fija precios; las propias para el comercial. */
  propuestas?: PropuestaPrecio[];
  /** Nombre de quien cargó cada precio, por id de usuario. */
  nombres: Record<string, string>;
  tc: EstadoTipoCambio | null;
  /** Estado de la lectura semanal de la SUNAT (Mercado M1); aviso solo para quien fija precios. */
  mercado?: EstadoMercado | null;
  edita: boolean;
  esAdmin: boolean;
  /** El comercial propone precios (no los carga directo). */
  propone?: boolean;
  veCostos: boolean;
  hoy: string;
  sp: Record<string, string | undefined>;
}) {
  const columnas = columnasIncoterm(precios);
  const quien = new Map(Object.entries(nombres));
  const celdas = new Map<string, Celda>();
  for (const p of productos) {
    for (const i of columnas) celdas.set(`${p.id}|${i}`, celdaPrecio(precios.filter((x) => x.producto_id === p.id && x.incoterm === i), hoy));
  }
  const celdasDe = (p: Producto) => columnas.map((i) => celdas.get(`${p.id}|${i}`)!);
  const tieneVigente = (p: Producto) => celdasDe(p).some((c) => c.estado === 'vigente' || c.estado === 'vence');
  const conVigente = productos.filter(tieneVigente).length;
  const porVencer = [...celdas.values()].filter((c) => c.estado === 'vence').length;
  const sinPrecio = productos.length - conVigente;
  // Una sola propuesta pendiente por producto e Incoterm (índice único en la base).
  const pendientes = propuestas.filter((x) => x.estado === 'pendiente' && productos.some((p) => p.id === x.producto_id));
  const pendienteDe = new Map(pendientes.map((x) => [`${x.producto_id}|${x.incoterm}`, x]));
  const nombreProducto = new Map(productos.map((p) => [p.id, p.nombre]));
  const avisos = avisosPrecio(precios.filter((x) => nombreProducto.has(x.producto_id)), hoy)
    .filter((a) => !pendienteDe.has(`${a.producto_id}|${a.incoterm}`) || edita);

  const ver = FILTROS.some(([v]) => v === sp.ver) ? sp.ver ?? '' : '';
  const q = (sp.q ?? '').trim().toLowerCase();
  const filas = productos.filter((p) => {
    if (q && !`${p.nombre} ${p.presentacion ?? ''}`.toLowerCase().includes(q)) return false;
    if (ver === 'vigentes') return tieneVigente(p);
    if (ver === 'vencer') return celdasDe(p).some((c) => c.estado === 'vence');
    if (ver === 'sin') return !tieneVigente(p);
    if (ver === 'aprobar') return pendientes.some((x) => x.producto_id === p.id);
    return true;
  });

  const enlace = (cambios: Record<string, string | null>) => {
    const u = new URLSearchParams();
    const base: Record<string, string | undefined> = { q: sp.q, ver, p: sp.p, i: sp.i, nuevo: sp.nuevo };
    for (const [k, v] of Object.entries({ ...base, ...cambios })) if (v) u.set(k, v);
    const t = u.toString();
    return t ? `/precios?${t}` : '/precios';
  };

  const elegido = productos.find((p) => p.id === sp.p) ?? null;
  const incotermElegido = elegido && sp.i && columnas.includes(sp.i) ? sp.i : null;
  const celdaElegida = elegido && incotermElegido ? celdas.get(`${elegido.id}|${incotermElegido}`)! : null;
  const propuestaElegida = elegido && incotermElegido ? pendienteDe.get(`${elegido.id}|${incotermElegido}`) ?? null : null;
  const vigenteElegido = celdaElegida && (celdaElegida.estado === 'vigente' || celdaElegida.estado === 'vence') ? celdaElegida.precio : null;
  // Historial de la celda: precios cargados y propuestas que no llegaron a la lista (devueltas o retiradas).
  const historial = !elegido || !incotermElegido || !celdaElegida ? [] : [
    ...celdaElegida.historial.map((x) => ({ fecha: x.vigente_desde, precio: x, propuesta: null })),
    ...propuestas.filter((x) => x.producto_id === elegido.id && x.incoterm === incotermElegido && (x.estado === 'devuelta' || x.estado === 'retirada'))
      .map((x) => ({ fecha: x.propuesto_en.slice(0, 10), precio: null, propuesta: x })),
  ].sort((a, b) => b.fecha.localeCompare(a.fecha));
  const filtrosVisibles = FILTROS.filter(([v]) => v !== 'aprobar' || pendientes.length > 0);

  return (
    <div className="pagina-pedidos pagina-precios">
      <div className="cabecera-pagina">
        <div>
          <h1>Precios</h1>
          <p className="ayuda">Precio de lista y piso por producto e Incoterm, en USD por tonelada. La cotización toma el precio vigente el día que se emite.</p>
        </div>
        <div className="botones">
          <a className="boton secundario" href="/precios/exportar">Excel</a>
          {(edita || propone) && <Link className="boton" href={`${enlace({ p: null, i: null, nuevo: '1' })}#panel-precio`}>{edita ? '+ Cargar precio' : '+ Proponer precio'}</Link>}
        </div>
      </div>
      <PestanasPrecios activa={ver === 'aprobar' ? 'aprobar' : 'lista'} porAprobar={pendientes.length} edita={edita} />

      <div className="cifras-pedidos cifras-precios" role="status">
        {pendientes.length > 0 && (
          <div className="cifra-pedido cifra-bien">
            <span className="cifra-titulo">{edita ? 'Por aprobar' : 'Sus propuestas pendientes'}</span>
            <strong>{pendientes.length}</strong>
            <span className="cifra-detalle">{edita ? <Link href={enlace({ ver: 'aprobar' })}>Cambios propuestos esperan respuesta</Link> : 'Esperan a administración o gerencia'}</span>
          </div>
        )}
        <div className="cifra-pedido">
          <span className="cifra-titulo">Productos con precio vigente</span>
          <strong>{conVigente} de {productos.length}</strong>
          <span className="cifra-detalle">En al menos un Incoterm</span>
        </div>
        <div className={`cifra-pedido${porVencer > 0 ? ' cifra-dorada' : ''}`}>
          <span className="cifra-titulo">Vencen en {DIAS_AVISO} días</span>
          <strong>{porVencer}</strong>
          <span className="cifra-detalle">{porVencer > 0 ? <Link href={enlace({ ver: 'vencer' })}>Ver cuáles</Link> : 'Ninguno por vencer'}</span>
        </div>
        <div className={`cifra-pedido${sinPrecio > 0 ? ' cifra-alerta' : ' cifra-bien'}`}>
          <span className="cifra-titulo">Sin precio</span>
          <strong>{sinPrecio}</strong>
          <span className="cifra-detalle">{sinPrecio > 0 ? 'La cotización no muestra lista ni piso' : 'Todos tienen precio'}</span>
        </div>
        <div className={`cifra-pedido${tc?.alerta ? ' cifra-dorada' : ''}`}>
          <span className="cifra-titulo">Tipo de cambio{tc && !tc.tiene_hoy && tc.fecha_valor ? ` del ${formatoFecha(tc.fecha_valor)}` : ' de hoy'}</span>
          <strong>{tc?.valor_hoy ? `${formatoTc(tc.valor_hoy)} Bs` : '—'}</strong>
          <span className="cifra-detalle"><Link href="/tipo-cambio">{tc?.tiene_hoy ? (tc.fuente_hoy === 'manual' ? 'Cargado a mano · ver historial' : 'Oficial BCB · ver historial') : 'Falta el de hoy · ver'}</Link></span>
        </div>
      </div>

      <AvisoTipoCambio estado={tc} esAdmin={esAdmin} />
      {(edita || esAdmin) && <AvisoMercado estado={mercado} />}
      {(edita || propone) && <AvisoPrecios avisos={avisos} nombres={nombreProducto} accion={edita ? 'Cargar precio' : 'Proponer precio'} />}

      <div className="cuerpo-precios">
        <section className="tarjeta tarjeta-tabla-pedidos">
          <FiltrosAutomaticos className="filtros-pedidos">
            <label className="buscador-pedidos">
              <span className="solo-lector">Buscar</span>
              <svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" strokeWidth="1.8" aria-hidden="true"><path d="M11 19a8 8 0 1 0 0-16 8 8 0 0 0 0 16zM21 21l-4.3-4.3" /></svg>
              <input name="q" type="search" defaultValue={sp.q ?? ''} placeholder="Buscar producto…" />
            </label>
            {ver && <input type="hidden" name="ver" value={ver} />}
            <nav className="segmento-estado" aria-label="Estado de los precios">
              {filtrosVisibles.map(([v, nombre]) => (
                <Link key={v} href={enlace({ ver: v || null })} className={`${ver === v ? 'activo' : ''}${v === 'aprobar' ? ' filtro-por-aprobar' : ''}`.trim() || undefined}
                  aria-current={ver === v ? 'true' : undefined}>{v === 'aprobar' ? `${nombre} · ${pendientes.length}` : nombre}</Link>
              ))}
            </nav>
          </FiltrosAutomaticos>

          {filas.length === 0 ? (
            <p className="vacio-pedidos">{productos.length === 0 ? 'No hay productos terminados activos en Catálogos.' : ver === 'aprobar' ? 'No hay propuestas por aprobar.' : 'Ningún producto coincide con los filtros.'}</p>
          ) : (
            <div className="tabla-desplazable">
              <table className="tabla-precios">
                <thead>
                  <tr><th>Producto</th>{columnas.map((i) => <th key={i}>{i} · USD/t</th>)}</tr>
                </thead>
                <tbody>
                  {filas.map((p) => {
                    const sinNada = !tieneVigente(p);
                    return (
                      <tr key={p.id} className={sinNada ? 'fila-sin-precio' : undefined}>
                        <th scope="row">
                          <strong>{p.nombre}</strong>
                          <span className="sub-celda">{sinNada ? 'Sin precio vigente' : p.presentacion ?? ''}</span>
                        </th>
                        {columnas.map((i) => {
                          const c = celdas.get(`${p.id}|${i}`)!;
                          const activa = elegido?.id === p.id && incotermElegido === i;
                          const prop = pendienteDe.get(`${p.id}|${i}`);
                          return (
                            <td key={i}>
                              <Link href={`${enlace({ p: p.id, i, nuevo: null })}#panel-precio`} scroll={false}
                                className={`celda-precio celda-precio-${c.estado}${activa ? ' activa' : ''}`} aria-current={activa ? 'true' : undefined}>
                                {c.estado === 'sin' ? (
                                  <>
                                    <span className="celda-precio-monto">Sin precio</span>
                                    <span className="celda-precio-estado">{edita ? '+ Cargar' : propone ? '+ Proponer' : 'Consultar a gerencia'}</span>
                                  </>
                                ) : (
                                  <>
                                    <span className="celda-precio-monto">Lista {montoUsd(c.precio!.precio_lista)} · Piso {montoUsd(c.precio!.precio_piso)}</span>
                                    <span className="celda-precio-estado">
                                      {c.estado === 'vence' ? `Vence ${diaMes(c.precio!.vigente_hasta!)}`
                                        : c.estado === 'proximo' ? `Rige desde ${diaMes(c.precio!.vigente_desde)}`
                                          : `Vigente desde ${diaMes(c.precio!.vigente_desde)}`}
                                    </span>
                                  </>
                                )}
                                {prop && <span className="chip-propuesta">Propuesta {montoUsd(prop.precio_lista ?? prop.precio_piso)} · por aprobar</span>}
                              </Link>
                            </td>
                          );
                        })}
                      </tr>
                    );
                  })}
                </tbody>
              </table>
            </div>
          )}
          <p className="ayuda pie-precios">
            Haga clic en una celda para ver su historial{edita ? ' o cargar un precio nuevo' : propone ? ' o proponer un precio nuevo' : ''}.
            {!edita && (propone ? ' Su propuesta rige cuando administración o gerencia la aprueban.' : ' Solo administración y gerencia cambian los precios.')}
          </p>
        </section>

        <aside className="tarjeta panel-precio" id="panel-precio" aria-label="Detalle del precio">
          {celdaElegida && elegido && incotermElegido ? (
            <>
              <div className="panel-precio-titulo">
                <span className="sub-celda">{incotermElegido}</span>
                <h2>{elegido.nombre}</h2>
                <Link className="boton-enlace" href={enlace({ p: null, i: null })} scroll={false}>Cerrar</Link>
              </div>
              {celdaElegida.estado === 'vigente' || celdaElegida.estado === 'vence' ? (
                <div className={`precio-vigente${celdaElegida.estado === 'vence' ? ' por-vencer' : ''}`}>
                  <span>Precio vigente desde {formatoFecha(celdaElegida.precio!.vigente_desde)}{celdaElegida.precio!.vigente_hasta ? ` hasta ${formatoFecha(celdaElegida.precio!.vigente_hasta)}` : ''}</span>
                  <strong>USD {montoUsd(celdaElegida.precio!.precio_lista)} /t</strong>
                  <span>Piso USD {montoUsd(celdaElegida.precio!.precio_piso)} /t{margen(celdaElegida.precio) != null && ` · margen para negociar USD ${montoUsd(margen(celdaElegida.precio))} /t`}</span>
                </div>
              ) : (
                <div className="precio-vigente sin-precio">
                  <span>{celdaElegida.estado === 'proximo' ? `Sin precio hoy; rige uno desde ${formatoFecha(celdaElegida.precio!.vigente_desde)}.` : 'Sin precio vigente.'}</span>
                  <span>La cotización de este producto en {incotermElegido} no muestra lista ni piso.</span>
                </div>
              )}

              {propuestaElegida && (
                <div className="propuesta-precio">
                  <div className="propuesta-precio-titulo">
                    <h3>{edita ? 'Propuesta por aprobar' : 'Su propuesta espera respuesta'}</h3>
                    <span className="sub-celda">{momento(propuestaElegida.propuesto_en)}</span>
                  </div>
                  {edita && <p className="sub-celda">Propone {(propuestaElegida.propuesto_por && quien.get(propuestaElegida.propuesto_por)) || 'el comercial'} (comercial)</p>}
                  <table className="tabla-propuesta">
                    <thead><tr><th scope="col"><span className="solo-lector">Precio</span></th><th scope="col">Actual</th><th scope="col">Propuesto</th><th scope="col">Cambio</th></tr></thead>
                    <tbody>
                      {([['Lista', 'precio_lista'], ['Piso', 'precio_piso']] as const).map(([nombre, k]) => {
                        const c = cambioPct(vigenteElegido?.[k], propuestaElegida[k]);
                        return (
                          <tr key={k}>
                            <th scope="row">{nombre}</th>
                            <td>{montoUsd(vigenteElegido?.[k])}</td>
                            <td><strong>{montoUsd(propuestaElegida[k])}</strong></td>
                            <td className={c == null ? undefined : c < 0 ? 'cambio-baja' : 'cambio-sube'}>{pct(c)}</td>
                          </tr>
                        );
                      })}
                    </tbody>
                  </table>
                  <p className="sub-celda">
                    Rige desde {formatoFecha(propuestaElegida.vigente_desde)} · {propuestaElegida.vigente_hasta ? `hasta ${formatoFecha(propuestaElegida.vigente_hasta)}` : 'sin fecha de fin'}
                  </p>
                  <p className="propuesta-motivo">Motivo: «{propuestaElegida.motivo}»</p>
                  {edita ? <RespuestaPropuesta key={propuestaElegida.id} id={propuestaElegida.id} /> : (
                    <FormularioAccion accion={retirarPropuesta.bind(null, propuestaElegida.id)} boton="Retirar propuesta" claseBoton="boton secundario boton-chico"
                      confirmar="¿Retirar esta propuesta? Puede enviar otra después.">{null}</FormularioAccion>
                  )}
                </div>
              )}

              {propone && !propuestaElegida && (
                <div className="panel-precio-bloque">
                  <h3>Proponer precio</h3>
                  <p className="ayuda">Administración o gerencia lo aprueban o lo devuelven con un comentario. Mientras tanto rige el precio actual.</p>
                  <FormularioPrecio key={`${elegido.id}|${incotermElegido}|prop`} accion={proponerPrecio} hoy={hoy} boton="Enviar propuesta" propuesta
                    fijo={{ producto: elegido.id, incoterm: incotermElegido }}
                    actual={vigenteElegido ? { lista: vigenteElegido.precio_lista, piso: vigenteElegido.precio_piso } : null} />
                </div>
              )}

              {edita && (
                <div className="panel-precio-bloque">
                  <h3>{propuestaElegida ? 'O cargar otro precio' : 'Nuevo precio'}</h3>
                  <FormularioPrecio key={`${elegido.id}|${incotermElegido}|${celdaElegida.historial[0]?.id ?? ''}`} accion={guardarPrecioReferencia} hoy={hoy}
                    fijo={{ producto: elegido.id, incoterm: incotermElegido }}
                    actual={celdaElegida.estado === 'vigente' || celdaElegida.estado === 'vence' ? { lista: celdaElegida.precio!.precio_lista, piso: celdaElegida.precio!.precio_piso } : null} />
                </div>
              )}

              <div className="panel-precio-bloque">
                <h3>Historial</h3>
                {historial.length === 0 ? <p className="sub-celda">Todavía no se cargó ningún precio.</p> : (
                  <ul className="historial-precios">
                    {historial.map(({ precio: x, propuesta: pr }) => {
                      if (pr) {
                        return (
                          <li key={pr.id} className="pasado">
                            <div>
                              <strong>Propuesta {diaMes(pr.propuesto_en.slice(0, 10))} · Lista {montoUsd(pr.precio_lista)} · Piso {montoUsd(pr.precio_piso)}</strong>
                              <span className="sub-celda">
                                {[(pr.propuesto_por && quien.get(pr.propuesto_por)) || 'Comercial', pr.estado === 'devuelta' ? `Devuelta${pr.comentario ? `: «${pr.comentario}»` : ''}` : 'La retiró quien la hizo'].join(' · ')}
                              </span>
                            </div>
                            <span className={`chip-precio chip-propuesta-${pr.estado}`}>{ESTADO_PROPUESTA[pr.estado]}</span>
                          </li>
                        );
                      }
                      if (!x) return null;
                      const estado = x.vigente_desde > hoy ? 'proximo' : estaVigente(x, hoy) ? 'vigente' : 'vencido';
                      return (
                        <li key={x.id} className={estado === 'vencido' ? 'pasado' : undefined}>
                          <div>
                            <strong>{formatoFecha(x.vigente_desde)} · Lista {montoUsd(x.precio_lista)} · Piso {montoUsd(x.precio_piso)}</strong>
                            <span className="sub-celda">{[x.creado_por ? quien.get(x.creado_por) || 'Usuario' : null, x.nota].filter(Boolean).join(' · ') || 'Sin motivo anotado'}</span>
                            {edita && estado !== 'vencido' && (
                              <div className="acciones-precio">
                                <details className="cerrar-precio">
                                  <summary>{x.vigente_hasta ? 'Cambiar fecha de fin' : 'Poner fecha de fin'}</summary>
                                  <FormularioAccion accion={cerrarPrecioReferencia.bind(null, x.id)} boton="Guardar" claseBoton="boton secundario boton-chico" clase="form-precio-ref">
                                    <input name="hasta" type="date" aria-label="Vigente hasta" defaultValue={x.vigente_hasta ?? ''} min={x.vigente_desde} />
                                  </FormularioAccion>
                                </details>
                                {estado === 'proximo' && (
                                  <FormularioAccion accion={quitarPrecioReferencia.bind(null, x.id)} boton="Quitar" claseBoton="boton-enlace" confirmar="¿Quitar este precio que todavía no rige?">{null}</FormularioAccion>
                                )}
                              </div>
                            )}
                          </div>
                          <span className={`chip-precio chip-precio-${estado}`}>
                            {estado === 'vigente' ? 'Vigente' : estado === 'proximo' ? 'Próximo' : x.vigente_hasta ? `hasta ${diaMes(x.vigente_hasta)}` : 'Vencido'}
                          </span>
                        </li>
                      );
                    })}
                  </ul>
                )}
              </div>
            </>
          ) : (edita || propone) && sp.nuevo ? (
            <>
              <div className="panel-precio-titulo"><h2>{edita ? 'Cargar precio' : 'Proponer precio'}</h2></div>
              <p className="ayuda">
                {edita ? 'Elija el producto y el Incoterm. Si ya había un precio abierto, se cierra solo el día antes del nuevo.'
                  : 'Elija el producto y el Incoterm. Administración o gerencia la aprueban o la devuelven con un comentario.'}
              </p>
              <FormularioPrecio accion={edita ? guardarPrecioReferencia : proponerPrecio} hoy={hoy} productos={productos.map((p) => ({ id: p.id, nombre: p.nombre }))}
                incoterms={[...INCOTERMS]} boton={edita ? 'Guardar precio' : 'Enviar propuesta'} propuesta={!edita} />
            </>
          ) : (
            <div className="panel-precio-vacio">
              <h2>Detalle del precio</h2>
              <p className="ayuda">Haga clic en una celda de la tabla para ver el precio vigente, el margen para negociar y su historial{edita ? ', o para cargar un precio nuevo' : propone ? ', o para proponer un precio nuevo' : ''}.</p>
            </div>
          )}
        </aside>
      </div>
    </div>
  );
}

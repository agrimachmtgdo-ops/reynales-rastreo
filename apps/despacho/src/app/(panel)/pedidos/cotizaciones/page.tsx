import AvisoLectura from '@/componentes/AvisoLectura';
import { fechaBo, fechaHoraBo } from '@/lib/fechas';
import { mensajeLectura } from '@/lib/errores';
import { nombrePais } from '@/lib/paises';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import FiltrosAutomaticos from '@/componentes/FiltrosAutomaticos';
import FormularioAccion from '@/componentes/FormularioAccion';
import PestanasPedidos from '@/componentes/PestanasPedidos';
import { consultarPermisos } from '@/lib/permisosServidor';
import { nombresComerciales } from '@/lib/pedidosServidor';
import { formatoFecha, formatoToneladas, inicialesCliente, plural, tono } from '@/lib/pedidos';
import { dinero } from '@/lib/comercial';
import { codigoCotizacion, ESTADOS_COTIZACION, hoyLaPaz, nombreMotivoPerdida, revisarPiso, textoPisoLista } from '@/lib/cotizaciones';
import { FILTROS_COTIZACION, leerCotizaciones, listaCotizaciones, netoCotizacion, netoLinea, textoPorMoneda, valorCotizacion } from '@/lib/cotizacionesLista';
import { generarPedidoCotizacion } from './acciones';

export const dynamic = 'force-dynamic';

const dias = (a: string, b: string) => Math.round((Date.parse(`${b}T12:00:00Z`) - Date.parse(`${a}T12:00:00Z`)) / 86400000);
const haceCuanto = (iso: string) => {
  const min = Math.round((Date.now() - Date.parse(iso)) / 60000);
  if (min < 60) return `hace ${Math.max(1, min)} min`;
  if (min < 60 * 24) return `hace ${Math.round(min / 60)} h`;
  return `hace ${plural(Math.round(min / 1440), 'día', 'días')}`;
};
const horaCorta = (iso: string) => fechaHoraBo(iso);

/** Cotizaciones (= proformas): de la oferta al cliente hasta el pedido. Solo administración, gerencia y el comercial del cliente. */
export default async function PaginaCotizaciones({ searchParams }: { searchParams: Promise<{ ver?: string; q?: string; comercial?: string }> }) {
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const [{ filas: todas, error, codigo }, { data: permisos }, comerciales] = await Promise.all([
    leerCotizaciones(supabase),
    consultarPermisos(supabase),
    nombresComerciales(),
  ]);
  if (!permisos.vePrecios) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Cotizaciones</h1><p>Las cotizaciones solo las ven administración, gerencia y comercial.</p><Link href="/pedidos">Volver a pedidos</Link></section></>;
  }
  if (error) {
    return (
      <>
      <AvisoLectura />
      <div className="pagina-pedidos">
        <PestanasPedidos activa="cotizaciones" />
        <section className="tarjeta"><h1>Cotizaciones</h1>
          <div className="mensaje-error">{mensajeLectura('las cotizaciones', { code: codigo, message: error })}</div>
        </section>
      </div>
      </>
    );
  }
  const hoy = hoyLaPaz();
  const ver = sp.ver ?? '';
  const l = listaCotizaciones(todas, sp, hoy);
  const { filas, abiertas, enviadas, estado, borradores, esperanGerencia, venceHoy, nSemana } = l;
  const porResponder = enviadas.length + esperanGerencia;
  const tasa = l.tnCerradasMes > 0 ? Math.round((l.tnAprobadasMes / l.tnCerradasMes) * 100) : null;

  const enlace = (v: string) => {
    const u = new URLSearchParams();
    if (sp.q) u.set('q', sp.q);
    if (v) u.set('ver', v);
    if (sp.comercial) u.set('comercial', sp.comercial);
    const t = u.toString();
    return t ? `/pedidos/cotizaciones?${t}` : '/pedidos/cotizaciones';
  };
  const excel = enlace(ver).replace('/cotizaciones', '/cotizaciones/exportar');
  const idsComerciales = [...new Set(todas.map((c) => c.comercial_id).filter(Boolean))] as string[];

  return (
    <>
    <AvisoLectura />
    <div className="pagina-pedidos pagina-cotizaciones">
      <div className="cabecera-pagina">
        <div>
          <h1>Cotizaciones</h1>
          <p className="ayuda">Ofertas a clientes, de la cotización a la proforma aprobada y al pedido.</p>
        </div>
        <div className="botones">
          <a className="boton secundario" href={excel}>Excel</a>
          {permisos.esAdmin && <Link className="boton secundario" href="/pedidos/cotizaciones/configuracion">Configuración</Link>}
          {permisos.cargaPedidos && <Link className="boton" href="/pedidos/cotizaciones/nueva">+ Nueva cotización</Link>}
        </div>
      </div>
      <PestanasPedidos activa="cotizaciones" abiertas={abiertas.length} />

      <div className="cifras-pedidos cifras-cotizaciones" role="status">
        <div className="cifra-pedido">
          <span className="cifra-titulo">Abiertas</span>
          <strong>{abiertas.length}</strong>
          <span className="cifra-detalle">{plural(borradores, 'borrador', 'borradores')} · {plural(enviadas.length, 'enviada al cliente', 'enviadas al cliente')}</span>
        </div>
        <div className="cifra-pedido">
          <span className="cifra-titulo">Toneladas ofertadas</span>
          <strong>{formatoToneladas(Math.round(l.tnAbiertas))}</strong>
          <span className="cifra-detalle">{textoPorMoneda(l.importeAbiertas)} en cotizaciones abiertas</span>
        </div>
        <div className={`cifra-pedido${porResponder > 0 ? ' cifra-dorada' : ''}`}>
          <span className="cifra-titulo">Por responder</span>
          <strong>{porResponder}</strong>
          <span className="cifra-detalle">{[venceHoy > 0 && `${venceHoy} vence${venceHoy > 1 ? 'n' : ''} hoy`, esperanGerencia > 0 && `${plural(esperanGerencia, 'espera', 'esperan')} aprobación de gerencia`].filter(Boolean).join(' · ') || 'Al día'}</span>
        </div>
        <div className="cifra-pedido cifra-bien">
          <span className="cifra-titulo">Aprobadas este mes</span>
          <strong>{l.aprobadasMes}{tasa != null ? ` · ${tasa} %` : ''}</strong>
          <span className="cifra-detalle">{l.tnCerradasMes > 0 ? `${formatoToneladas(Math.round(l.tnAprobadasMes))} aprobadas de ${formatoToneladas(Math.round(l.tnCerradasMes))} cerradas` : 'Ninguna cerrada todavía'}</span>
        </div>
      </div>

      <section className="tarjeta tarjeta-tabla-pedidos">
        <FiltrosAutomaticos className="filtros-pedidos">
          <label className="buscador-pedidos">
            <span className="solo-lector">Buscar</span>
            <svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" strokeWidth="1.8" aria-hidden="true"><path d="M11 19a8 8 0 1 0 0-16 8 8 0 0 0 0 16zM21 21l-4.3-4.3" /></svg>
            <input name="q" type="search" defaultValue={sp.q ?? ''} placeholder="Buscar por número, cliente o producto" />
          </label>
          {ver && <input type="hidden" name="ver" value={ver} />}
          <nav className="segmento-estado" aria-label="Estado de las cotizaciones">
            {FILTROS_COTIZACION.map(([v, nombre]) => (
              <Link key={v} href={enlace(v)} className={[ver === v ? 'activo' : '', v === 'semana' && nSemana > 0 ? 'con-riesgo' : ''].join(' ').trim() || undefined}
                aria-current={ver === v ? 'true' : undefined}>
                {nombre}{v === 'semana' && nSemana > 0 ? ` · ${nSemana}` : ''}
              </Link>
            ))}
          </nav>
          {idsComerciales.length > 1 && (
            <label className="filtro-cliente">
              <span className="solo-lector">Comercial</span>
              <select name="comercial" defaultValue={sp.comercial ?? ''} data-auto="">
                <option value="">Todos los comerciales</option>
                {idsComerciales.map((id) => <option key={id} value={id}>{comerciales.get(id) ?? 'Sin nombre'}</option>)}
              </select>
            </label>
          )}
        </FiltrosAutomaticos>

        {filas.length === 0 ? (
          <p className="vacio-pedidos">
            {todas.length === 0
              ? (permisos.cargaPedidos ? 'Todavía no hay cotizaciones. Cree la primera con «Nueva cotización».' : 'Todavía no hay cotizaciones.')
              : 'Ninguna cotización coincide con los filtros.'}
          </p>
        ) : (
          <div className="tabla-desplazable">
            <table className="tabla-pedidos tabla-tarjetas tabla-cotizaciones">
              <thead><tr><th>Cotización y cliente</th><th>Producto y entrega</th><th>Precio</th><th>Validez y seguimiento</th><th>Comercial</th><th className="celda-estado">Estado</th></tr></thead>
              <tbody>{filas.map((c) => {
                const e = estado(c);
                const nombre = c.cliente?.razon_social ?? '';
                const codigo = codigoCotizacion(c, false);
                const n = netoCotizacion(c);
                const varios = c.lineas.length > 1;
                // C1 · Misma regla que el formulario, la ficha y la base: en Bs se compara en USD con el tipo de cambio de la cotización.
                const lineaBajo = c.lineas.find((x) => x.precio_piso != null
                  && revisarPiso(netoLinea(x), Number(x.precio_piso), c.moneda, c.tipo_cambio != null ? Number(c.tipo_cambio) : null).bajo);
                const bajoPiso = !!lineaBajo;
                const pisoUsd = Number(lineaBajo?.precio_piso ?? c.precio_piso);
                const pisoBajo = textoPisoLista(pisoUsd, c.moneda, c.tipo_cambio != null ? Number(c.tipo_cambio) : null);
                const plazo = c.vence_el ? dias(hoy, c.vence_el) : null;
                const cerrada = e === 'perdida' || e === 'vencida';
                const venceYa = e === 'enviada' && plazo != null && plazo <= 0;
                return (
                  <tr key={c.id} className={[venceYa ? 'fila-riesgo' : '', cerrada ? 'fila-apagada' : ''].join(' ').trim() || undefined}>
                    <td>
                      <Link className="celda-cliente" href={`/pedidos/cotizaciones/${c.id}`}>
                        <span className={`inicial-cliente tono-${tono(nombre)}`} aria-hidden="true">{inicialesCliente(nombre)}</span>
                        <span>
                          <strong>{nombre}</strong>
                          <span className="sub-celda">
                            {codigo ? `Proforma ${codigo}${c.version > 1 ? ` · v${c.version}` : ''}` : e === 'borrador' ? 'Borrador sin número' : 'N.º al emitir'}
                            {c.cliente?.pais ? ` · ${nombrePais(c.cliente.pais)}` : ''}
                          </span>
                        </span>
                      </Link>
                    </td>
                    <td data-etiqueta="Producto y entrega">
                      <span>{c.producto?.nombre ?? '—'}{varios ? ` +${c.lineas.length - 1}` : ''} · {formatoToneladas(Number(c.toneladas))}
                        <span className="celda-destino sub-celda"><span className="incoterm">{c.incoterm}</span>
                          <span>{c.lugar?.nombre ?? '—'} · {c.despacho_desde ? `${formatoFecha(c.despacho_desde)} al ` : 'hasta '}{formatoFecha(c.despacho_hasta)}</span>
                        </span>
                      </span>
                    </td>
                    <td data-etiqueta="Precio">
                      <span className={bajoPiso ? 'precio-bajo-piso' : undefined}>
                        <strong>{varios ? dinero(valorCotizacion(c), c.moneda) : `${dinero(n, c.moneda)} /t`}</strong>
                        <span className="sub-celda">{bajoPiso ? `Bajo el piso (${pisoBajo})${e !== 'pendiente_aprobacion' && c.autorizada_en ? ' · autorizado' : ''}`
                          : varios ? `${c.lineas.length} productos` : c.lineas[0]?.descuentos.length ? 'Neto con descuentos' : dinero(valorCotizacion(c), c.moneda)}</span>
                      </span>
                    </td>
                    <td data-etiqueta="Validez y seguimiento">
                      {e === 'aprobada' ? (
                        <span className="texto-aprobada"><strong>Aprobada el {fechaBo(c.aprobada_en)}</strong>
                          <span className="sub-celda">{c.pedido_id ? 'Pedido generado' : c.aprobacion_tipo === 'telefono' ? 'Aprobó por teléfono' : c.aprobacion_tipo === 'whatsapp' ? 'Aprobó por WhatsApp' : 'Con constancia'}</span></span>
                      ) : e === 'perdida' ? (
                        <span>Motivo: {nombreMotivoPerdida(c.perdida_motivo)?.toLowerCase() ?? '—'}
                          {c.perdida_detalle && <span className="sub-celda">{c.perdida_detalle}</span>}</span>
                      ) : e === 'vencida' ? (
                        <span>Venció el {formatoFecha(c.vence_el)}<span className="sub-celda">Cree una nueva versión para reactivarla</span></span>
                      ) : e === 'enviada' && plazo != null ? (
                        <span className={plazo <= 0 ? 'texto-vence' : undefined}>
                          <strong>{plazo === 0 ? 'Vence hoy' : plazo === 1 ? 'Vence mañana' : `Vence el ${formatoFecha(c.vence_el)}`}</strong>
                          <span className="sub-celda">{c.proximo_seguimiento ? `Seguimiento ${horaCorta(c.proximo_seguimiento)}` : c.contacto ? `Contacto: ${c.contacto}` : 'Sin seguimiento anotado'}</span>
                        </span>
                      ) : (
                        <span>Sin enviar<span className="sub-celda">{e === 'pendiente_aprobacion' ? `Válida ${plural(c.validez_dias, 'día hábil', 'días hábiles')} al emitir` : `Creada ${haceCuanto(c.creado_en)}`}</span></span>
                      )}
                    </td>
                    <td data-etiqueta="Comercial"><span>{c.comercial_id ? comerciales.get(c.comercial_id) ?? '—' : '—'}
                      <span className="sub-celda" title="Última modificación. No cambia el mes en que cuenta la cotización.">Modificada {fechaBo(c.actualizado_en)}</span></span></td>
                    <td data-etiqueta="Estado" className="celda-estado">
                      {e === 'aprobada' && !c.pedido_id && permisos.cargaPedidos ? (
                        <FormularioAccion accion={generarPedidoCotizacion.bind(null, c.id)} boton="+ Generar pedido" claseBoton="boton boton-chico"
                          confirmar="Se crea el pedido con los datos y el precio de esta cotización. ¿Continuar?">{null}</FormularioAccion>
                      ) : e === 'aprobada' && c.pedido_id ? (
                        <Link className="etiqueta cot-aprobada" href={`/pedidos/${c.pedido_id}`}>Ver pedido</Link>
                      ) : <span className={`etiqueta cot-${e}`}>{ESTADOS_COTIZACION[e]}</span>}
                    </td>
                  </tr>
                );
              })}</tbody>
            </table>
          </div>
        )}
        {filas.length > 0 && (
          <div className="pie-tabla-pedidos">
            <span>Mostrando {plural(filas.length, 'cotización', 'cotizaciones')} · Solo ve el precio: administración, gerencia y el comercial del cliente</span>
            <strong>Total de la lista: {formatoToneladas(Math.round(l.tnFilas))} · {textoPorMoneda(l.importeFilas)}</strong>
          </div>
        )}
      </section>
    </div>
    </>
  );
}

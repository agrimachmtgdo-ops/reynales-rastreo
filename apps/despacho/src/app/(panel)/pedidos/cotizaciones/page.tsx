import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import FiltrosAutomaticos from '@/componentes/FiltrosAutomaticos';
import FormularioAccion from '@/componentes/FormularioAccion';
import PestanasPedidos from '@/componentes/PestanasPedidos';
import { consultarPermisos } from '@/lib/permisosServidor';
import { nombresComerciales } from '@/lib/pedidosServidor';
import { formatoFecha, formatoToneladas, inicialesCliente, plural, tono } from '@/lib/pedidos';
import { dinero } from '@/lib/comercial';
import { codigoCotizacion, ESTADOS_COTIZACION, estadoVisible, hoyLaPaz, nombreMotivoPerdida, precioNeto, revisarPiso, type Cotizacion, type EstadoCotizacion } from '@/lib/cotizaciones';
import { generarPedidoCotizacion } from './acciones';

export const dynamic = 'force-dynamic';

type Fila = Cotizacion & {
  cliente: { razon_social: string; pais: string | null } | null;
  producto: { nombre: string } | null;
  lugar: { nombre: string } | null;
  lineas: { orden: number; toneladas: number; precio_base: number; precio_piso: number | null; producto: { nombre: string } | null; descuentos: { tipo: 'monto_t' | 'pct'; valor: number }[] }[];
};

const NOMBRE_PAIS: Record<string, string> = { BO: 'Bolivia', PE: 'Perú', CL: 'Chile', AR: 'Argentina', BR: 'Brasil', PY: 'Paraguay' };
const FILTROS: [string, string][] = [['', 'Abiertas'], ['semana', 'Vencen esta semana'], ['aprobadas', 'Aprobadas'], ['cerradas', 'Perdidas y vencidas'], ['todas', 'Todas']];
const ABIERTAS: EstadoCotizacion[] = ['borrador', 'pendiente_aprobacion', 'enviada'];
const dias = (a: string, b: string) => Math.round((Date.parse(`${b}T12:00:00Z`) - Date.parse(`${a}T12:00:00Z`)) / 86400000);
const sumarDias = (f: string, n: number) => new Date(Date.parse(`${f}T12:00:00Z`) + n * 86400000).toISOString().slice(0, 10);
const haceCuanto = (iso: string) => {
  const min = Math.round((Date.now() - Date.parse(iso)) / 60000);
  if (min < 60) return `hace ${Math.max(1, min)} min`;
  if (min < 60 * 24) return `hace ${Math.round(min / 60)} h`;
  return `hace ${plural(Math.round(min / 1440), 'día', 'días')}`;
};
const horaCorta = (iso: string) => new Intl.DateTimeFormat('es-BO', { day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit', timeZone: 'America/La_Paz' }).format(new Date(iso));

/** Cotizaciones (= proformas): de la oferta al cliente hasta el pedido. Solo administración, gerencia y el comercial del cliente. */
export default async function PaginaCotizaciones({ searchParams }: { searchParams: Promise<{ ver?: string; q?: string; comercial?: string }> }) {
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const [{ data, error }, { data: permisos }, comerciales] = await Promise.all([
    supabase.from('cotizaciones')
      .select('*, cliente:clientes(razon_social, pais), producto:productos(nombre), lugar:ubicaciones(nombre), lineas:cotizacion_lineas!cotizacion_lineas_cotizacion_id_fkey(orden, toneladas, precio_base, precio_piso, producto:productos(nombre), descuentos:cotizacion_descuentos(tipo, valor))')
      .neq('estado', 'reemplazada').order('creado_en', { ascending: false }).limit(300),
    consultarPermisos(supabase),
    nombresComerciales(),
  ]);
  if (!permisos.vePrecios) {
    return <section className="tarjeta"><h1>Cotizaciones</h1><p>Las cotizaciones solo las ven administración, gerencia y comercial.</p><Link href="/pedidos">Volver a pedidos</Link></section>;
  }
  if (error) {
    return (
      <div className="pagina-pedidos">
        <PestanasPedidos activa="cotizaciones" />
        <section className="tarjeta"><h1>Cotizaciones</h1>
          <div className="mensaje-error">{error.message.includes('cotizaciones') ? 'Falta aplicar en Supabase la migración de cotizaciones (V1a).' : error.message}</div>
        </section>
      </div>
    );
  }
  const hoy = hoyLaPaz();
  const finSemana = sumarDias(hoy, 7);
  const todas = ((data ?? []) as unknown as Fila[]).map((c) => ({ ...c, lineas: [...(c.lineas ?? [])].sort((a, b) => a.orden - b.orden) }));
  const estado = (c: Fila) => estadoVisible(c, hoy);
  const netoLinea = (l: Fila['lineas'][number]) => precioNeto(Number(l.precio_base), l.descuentos.map((d) => ({ ...d, valor: Number(d.valor) })));
  const neto = (c: Fila) => (c.lineas[0] ? netoLinea(c.lineas[0]) : Number(c.precio_base));
  const valor = (c: Fila) => (c.lineas.length ? c.lineas.reduce((s, l) => s + netoLinea(l) * Number(l.toneladas), 0) : neto(c) * Number(c.toneladas));
  const nombresProductos = (c: Fila) => c.lineas.map((l) => l.producto?.nombre ?? '').join(' ');
  const abiertas = todas.filter((c) => ABIERTAS.includes(estado(c)));

  const ver = sp.ver ?? '';
  const q = sp.q?.trim().toLowerCase() ?? '';
  const filas = todas
    .filter((c) => ver === 'todas' ? true
      : ver === 'semana' ? estado(c) === 'enviada' && !!c.vence_el && c.vence_el <= finSemana
      : ver === 'aprobadas' ? estado(c) === 'aprobada'
      : ver === 'cerradas' ? ['perdida', 'vencida'].includes(estado(c))
      : ABIERTAS.includes(estado(c)))
    .filter((c) => !sp.comercial || c.comercial_id === sp.comercial)
    .filter((c) => !q || [codigoCotizacion(c), c.cliente?.razon_social, c.producto?.nombre, nombresProductos(c), c.contacto].some((t) => t?.toLowerCase().includes(q)));

  // Tarjetas
  const borradores = abiertas.filter((c) => estado(c) === 'borrador').length;
  const enviadas = abiertas.filter((c) => estado(c) === 'enviada');
  const tnAbiertas = abiertas.reduce((t, c) => t + Number(c.toneladas), 0);
  const usdAbiertas = abiertas.filter((c) => c.moneda === 'USD').reduce((t, c) => t + valor(c), 0);
  const venceHoy = enviadas.filter((c) => c.vence_el === hoy).length;
  const esperanGerencia = abiertas.filter((c) => estado(c) === 'pendiente_aprobacion').length;
  const porResponder = enviadas.length + esperanGerencia;
  const mes = hoy.slice(0, 7);
  const cerradasMes = todas.filter((c) => (c.aprobada_en ?? (estado(c) === 'perdida' || estado(c) === 'vencida' ? c.actualizado_en : null))?.slice(0, 7) === mes);
  const aprobadasMes = cerradasMes.filter((c) => c.estado === 'aprobada');
  const tnAprobadasMes = aprobadasMes.reduce((t, c) => t + Number(c.toneladas), 0);
  const tnCerradasMes = cerradasMes.reduce((t, c) => t + Number(c.toneladas), 0);
  const tasa = tnCerradasMes > 0 ? Math.round((tnAprobadasMes / tnCerradasMes) * 100) : null;
  const nSemana = todas.filter((c) => estado(c) === 'enviada' && !!c.vence_el && c.vence_el <= finSemana).length;

  const enlace = (v: string) => {
    const u = new URLSearchParams();
    if (sp.q) u.set('q', sp.q);
    if (v) u.set('ver', v);
    if (sp.comercial) u.set('comercial', sp.comercial);
    const t = u.toString();
    return t ? `/pedidos/cotizaciones?${t}` : '/pedidos/cotizaciones';
  };
  const idsComerciales = [...new Set(todas.map((c) => c.comercial_id).filter(Boolean))] as string[];

  return (
    <div className="pagina-pedidos pagina-cotizaciones">
      <div className="cabecera-pagina">
        <div>
          <h1>Cotizaciones</h1>
          <p className="ayuda">Ofertas a clientes, de la cotización a la proforma aprobada y al pedido.</p>
        </div>
        <div className="botones">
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
          <strong>{formatoToneladas(Math.round(tnAbiertas))}</strong>
          <span className="cifra-detalle">{dinero(usdAbiertas, 'USD')} en cotizaciones abiertas</span>
        </div>
        <div className={`cifra-pedido${porResponder > 0 ? ' cifra-dorada' : ''}`}>
          <span className="cifra-titulo">Por responder</span>
          <strong>{porResponder}</strong>
          <span className="cifra-detalle">{[venceHoy > 0 && `${venceHoy} vence${venceHoy > 1 ? 'n' : ''} hoy`, esperanGerencia > 0 && `${plural(esperanGerencia, 'espera', 'esperan')} aprobación de gerencia`].filter(Boolean).join(' · ') || 'Al día'}</span>
        </div>
        <div className="cifra-pedido cifra-bien">
          <span className="cifra-titulo">Aprobadas este mes</span>
          <strong>{aprobadasMes.length}{tasa != null ? ` · ${tasa} %` : ''}</strong>
          <span className="cifra-detalle">{tnCerradasMes > 0 ? `${formatoToneladas(Math.round(tnAprobadasMes))} aprobadas de ${formatoToneladas(Math.round(tnCerradasMes))} cerradas` : 'Ninguna cerrada todavía'}</span>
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
            {FILTROS.map(([v, nombre]) => (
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
                const n = neto(c);
                const varios = c.lineas.length > 1;
                // C1 · Misma regla que el formulario, la ficha y la base: en Bs se compara en USD con el tipo de cambio de la cotización.
                const lineaBajo = c.lineas.find((l) => l.precio_piso != null
                  && revisarPiso(netoLinea(l), Number(l.precio_piso), c.moneda, c.tipo_cambio != null ? Number(c.tipo_cambio) : null).bajo);
                const bajoPiso = !!lineaBajo;
                const pisoUsd = Number(lineaBajo?.precio_piso ?? c.precio_piso);
                const pisoBajo = c.moneda === 'BOB' && c.tipo_cambio
                  ? `Bs ${(pisoUsd * Number(c.tipo_cambio)).toLocaleString('es-BO', { maximumFractionDigits: 0 })}, USD ${pisoUsd.toLocaleString('es-BO')}`
                  : pisoUsd.toLocaleString('es-BO');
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
                            {c.cliente?.pais ? ` · ${NOMBRE_PAIS[c.cliente.pais] ?? c.cliente.pais}` : ''}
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
                        <strong>{varios ? dinero(valor(c), c.moneda) : `${dinero(n, c.moneda)} /t`}</strong>
                        <span className="sub-celda">{bajoPiso ? `Bajo el piso (${pisoBajo})${e !== 'pendiente_aprobacion' && c.autorizada_en ? ' · autorizado' : ''}`
                          : varios ? `${c.lineas.length} productos` : c.lineas[0]?.descuentos.length ? 'Neto con descuentos' : dinero(valor(c), c.moneda)}</span>
                      </span>
                    </td>
                    <td data-etiqueta="Validez y seguimiento">
                      {e === 'aprobada' ? (
                        <span className="texto-aprobada"><strong>Aprobada el {formatoFecha(c.aprobada_en?.slice(0, 10) ?? '')}</strong>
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
                    <td data-etiqueta="Comercial">{c.comercial_id ? comerciales.get(c.comercial_id) ?? '—' : '—'}</td>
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
            {abiertas.length > 0 && <strong>Abiertas {formatoToneladas(Math.round(tnAbiertas))} · {dinero(usdAbiertas, 'USD')}</strong>}
          </div>
        )}
      </section>
    </div>
  );
}

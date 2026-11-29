import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { cargarCartera } from '@/lib/carteraServidor';
import {
  calcularPedido, carteraPor, cargasVencidas, DIAS_RIESGO, proximasCargas, resumirCartera, type CalculoPedido, type GrupoCartera,
} from '@/lib/cartera';
import { ESTADO_PEDIDO, formatoFecha } from '@/lib/pedidos';
import { hoyBolivia } from '@/lib/reportes';
import NavReportes from '@/componentes/NavReportes';
import BotonImprimir from '@/componentes/BotonImprimir';
import FiltrosAutomaticos from '@/componentes/FiltrosAutomaticos';
import { consultarPermisos } from '@/lib/permisosServidor';

export const dynamic = 'force-dynamic';

const tn = (n: number) => `${n.toLocaleString('es-BO', { maximumFractionDigits: 1 })} t`;
const uuid = (v: unknown) => (typeof v === 'string' && /^[0-9a-f-]{36}$/i.test(v) ? v : undefined);
const diaSemana = (f: string) => new Date(`${f}T12:00:00Z`).toLocaleDateString('es-BO', { weekday: 'long', day: 'numeric', month: 'long', timeZone: 'UTC' });

function Cifra({ titulo, valor, detalle, alerta }: { titulo: string; valor: string; detalle?: string; alerta?: boolean }) {
  return (
    <div className={alerta ? 'cifra cifra-alerta' : 'cifra'}>
      <span className="cifra-titulo">{titulo}</span>
      <span className="cifra-valor">{valor}</span>
      {detalle && <span className="cifra-detalle">{detalle}</span>}
    </div>
  );
}

/** Barra de avance: entregado (verde), en camino (dorado) y saldo (gris). */
function Avance({ pedidas, entregadas, enviadas }: { pedidas: number; entregadas: number; enviadas: number }) {
  if (pedidas <= 0) return null;
  const pe = Math.min(100, (entregadas / pedidas) * 100);
  const pc = Math.min(100 - pe, ((enviadas - entregadas) / pedidas) * 100);
  return (
    <span className="avance-cartera" role="img" aria-label={`${Math.round((enviadas / pedidas) * 100)} % despachado`}>
      <span className="parte entregado" style={{ width: `${pe}%` }} />
      <span className="parte en-camino" style={{ width: `${Math.max(0, pc)}%` }} />
    </span>
  );
}

function TablaGrupo({ titulo, columna, grupos }: { titulo: string; columna: string; grupos: GrupoCartera[] }) {
  return (
    <div>
      <h2>{titulo}</h2>
      <div className="tabla-desplazable"><table className="tabla-tarjetas">
        <thead><tr>
          <th>{columna}</th><th className="numero">Pedidos</th><th className="numero">Pedido</th><th className="numero">Despachado</th>
          <th className="numero">Entregado</th><th className="numero">Saldo</th><th className="numero">Sin programar</th><th className="numero">Atrasados</th>
        </tr></thead>
        <tbody>{grupos.map((g) => (
          <tr key={g.clave}>
            <td>{g.nombre}<Avance pedidas={g.pedidas} entregadas={g.entregadas} enviadas={g.enviadas} /></td>
            <td data-etiqueta="Pedidos" className="numero">{g.pedidos}</td>
            <td data-etiqueta="Pedido" className="numero">{tn(g.pedidas)}</td>
            <td data-etiqueta="Despachado" className="numero">{tn(g.enviadas)}</td>
            <td data-etiqueta="Entregado" className="numero">{tn(g.entregadas)}</td>
            <td data-etiqueta="Saldo" className="numero"><strong>{tn(g.saldo)}</strong></td>
            <td data-etiqueta="Sin programar" className={`numero${g.sinProgramar > 0 ? ' docs-faltan' : ''}`}>{g.sinProgramar > 0 ? tn(g.sinProgramar) : '—'}</td>
            <td data-etiqueta="Atrasados" className={`numero${g.atrasados > 0 ? ' docs-faltan' : ''}`}>{g.atrasados || '—'}</td>
          </tr>
        ))}</tbody>
      </table></div>
    </div>
  );
}

/** Cartera de pedidos: lo pedido, despachado, entregado y pendiente por cliente y producto. */
export default async function PaginaCartera({ searchParams }: { searchParams: Promise<Record<string, string | string[] | undefined>> }) {
  const sp = await searchParams;
  const filtro = { cliente: uuid(sp.cliente), producto: uuid(sp.producto) };
  const supabase = await crearClienteServidor();
  const [{ pedidos: datos, borradores, error }, { data: clientes }, { data: productos }, { data: permisos }] = await Promise.all([
    cargarCartera(filtro),
    supabase.from('clientes').select('id, razon_social').order('razon_social'),
    supabase.from('productos').select('id, nombre').order('nombre'),
    consultarPermisos(supabase),
  ]);
  const hoy = hoyBolivia();
  const pedidos = datos.map((p) => calcularPedido(p, hoy)).sort((a, b) => Number(b.atrasado) - Number(a.atrasado) || b.saldo - a.saldo);
  const r = resumirCartera(pedidos);
  const atrasados = pedidos.filter((p) => p.atrasado);
  const riesgo = pedidos.flatMap((p) => p.envios).filter((e) => e.enRiesgo).sort((a, b) => a.envio.entrega_vigente.localeCompare(b.envio.entrega_vigente));
  const noSalieron = cargasVencidas(pedidos, hoy);
  const dias = proximasCargas(pedidos, hoy);
  const sinProgramar = pedidos.filter((p) => p.sinProgramar > 0);
  const hayFiltros = !!(filtro.cliente || filtro.producto);
  const q = new URLSearchParams();
  if (filtro.cliente) q.set('cliente', filtro.cliente);
  if (filtro.producto) q.set('producto', filtro.producto);

  return (
    <>
      <NavReportes activa="cartera" esComercial={permisos.soloClientesPropios} veCostos={permisos.veCostos} />
      <section className="tarjeta">
        <div className="titulo-reporte">
          <div>
            <h1 style={{ margin: 0 }}>Cartera de pedidos</h1>
            <p className="ayuda" style={{ margin: '4px 0 0' }}>
              Pedidos confirmados y en ejecución al {formatoFecha(hoy)}: cuánto pidió cada cliente, cuánto salió de fábrica y cuánto falta.
              {permisos.soloClientesPropios && ' Ve solo los clientes a su cargo.'}
            </p>
          </div>
          <div className="acciones-reporte no-imprimir">
            <a className="boton secundario" href={`/reportes/cartera/exportar?${q.toString()}`}>Exportar a Excel (CSV)</a>
            <BotonImprimir />
          </div>
        </div>

        <FiltrosAutomaticos className="filtros-reporte no-imprimir">
          <label>Cliente
            <select name="cliente" defaultValue={filtro.cliente ?? ''}>
              <option value="">Todos</option>
              {(clientes ?? []).map((c) => <option key={c.id} value={c.id}>{c.razon_social}</option>)}
            </select>
          </label>
          <label>Producto
            <select name="producto" defaultValue={filtro.producto ?? ''}>
              <option value="">Todos</option>
              {(productos ?? []).map((p) => <option key={p.id} value={p.id}>{p.nombre}</option>)}
            </select>
          </label>
          <div className="acciones-filtro">
            <button className="boton">Aplicar</button>
            {hayFiltros && <Link href="/reportes/cartera" className="enlace-cancelar">Quitar filtros</Link>}
          </div>
        </FiltrosAutomaticos>

        {error ? <p className="mensaje-error">No se pudo armar la cartera: {error}</p> : (
          <div className="cifras">
            <Cifra titulo="Pedidos abiertos" valor={String(r.pedidos)} detalle={borradores ? `más ${borradores} en borrador (no se cuentan)` : undefined} />
            <Cifra titulo="Pedido" valor={tn(r.pedidas)} />
            <Cifra titulo="Despachado" valor={tn(r.enviadas)} detalle={`${tn(r.entregadas)} entregadas · ${tn(r.enCamino)} en camino`} />
            <Cifra titulo="Saldo por despachar" valor={tn(r.saldo)} />
            <Cifra titulo="Sin programar" valor={tn(r.sinProgramar)} detalle="pedido que aún no tiene envío" alerta={r.sinProgramar > 0} />
            <Cifra titulo="Pedidos atrasados" valor={String(r.atrasados)} detalle="fecha vencida con saldo" alerta={r.atrasados > 0} />
            <Cifra titulo="En riesgo" valor={String(r.enRiesgo)} detalle={`vencen en ${DIAS_RIESGO} días y no salió ningún camión`} alerta={r.enRiesgo > 0} />
          </div>
        )}
      </section>

      {!error && pedidos.length === 0 && (
        <section className="tarjeta"><p>No hay pedidos confirmados ni en ejecución{hayFiltros ? ' con estos filtros' : ''}.</p></section>
      )}

      {pedidos.length > 0 && (
        <>
          {(atrasados.length > 0 || riesgo.length > 0 || noSalieron.length > 0 || sinProgramar.length > 0) && (
            <section className="tarjeta">
              <h2 style={{ marginTop: 0 }}>Requieren atención</h2>
              {atrasados.length > 0 && (
                <>
                  <h3>Atrasados ({atrasados.length})</h3>
                  <div className="tabla-desplazable"><table className="tabla-tarjetas">
                    <thead><tr><th>Pedido</th><th>Cliente</th><th>Producto</th><th>Envíos atrasados</th><th>Venció</th><th className="numero">Saldo</th></tr></thead>
                    <tbody>{atrasados.map((p) => {
                      const peor = p.envios.filter((e) => e.atrasado).sort((a, b) => b.diasAtraso - a.diasAtraso)[0];
                      return (
                        <tr key={p.pedido.id}>
                          <td><Link href={`/pedidos/${p.pedido.id}`}>{p.pedido.codigo}</Link></td>
                          <td data-etiqueta="Cliente">{p.pedido.cliente}</td>
                          <td data-etiqueta="Producto">{p.pedido.producto}</td>
                          <td data-etiqueta="Envíos atrasados">{p.enviosAtrasados ? `${p.enviosAtrasados} de ${p.envios.length}` : 'Fecha límite del pedido vencida'}</td>
                          <td data-etiqueta="Venció" className="docs-faltan">
                            {peor ? `${formatoFecha(peor.envio.entrega_vigente)} (hace ${peor.diasAtraso} ${peor.diasAtraso === 1 ? 'día' : 'días'})` : formatoFecha(p.pedido.entrega_hasta)}
                          </td>
                          <td data-etiqueta="Saldo" className="numero"><strong>{tn(p.saldo)}</strong></td>
                        </tr>
                      );
                    })}</tbody>
                  </table></div>
                </>
              )}
              {riesgo.length > 0 && (
                <>
                  <h3>En riesgo: vencen en {DIAS_RIESGO} días y no salió ningún camión ({riesgo.length})</h3>
                  <div className="tabla-desplazable"><table className="tabla-tarjetas">
                    <thead><tr><th>Envío</th><th>Cliente</th><th>Vence</th><th>Carga planificada</th><th className="numero">Toneladas</th><th className="numero">Camiones</th></tr></thead>
                    <tbody>{riesgo.map((e) => (
                      <tr key={e.envio.id}>
                        <td><Link href={`/programa/${e.envio.id}`}>{e.pedido.codigo} · envío {e.envio.numero}</Link></td>
                        <td data-etiqueta="Cliente">{e.pedido.cliente}</td>
                        <td data-etiqueta="Vence">{formatoFecha(e.envio.entrega_vigente)}</td>
                        <td data-etiqueta="Carga planificada">{formatoFecha(e.envio.fecha_carga_planificada)}</td>
                        <td data-etiqueta="Toneladas" className="numero">{tn(e.saldo)}</td>
                        <td data-etiqueta="Camiones" className="numero">{e.camionesNecesarios}</td>
                      </tr>
                    ))}</tbody>
                  </table></div>
                </>
              )}
              {noSalieron.length > 0 && (
                <>
                  <h3>Debían cargar y les faltan camiones ({noSalieron.length})</h3>
                  <ul className="lista-simple">
                    {noSalieron.map((e) => (
                      <li key={e.envio.id}>
                        <Link href={`/programa/${e.envio.id}`}>{e.pedido.codigo} · envío {e.envio.numero}</Link> · {e.pedido.cliente} ·
                        carga planificada {formatoFecha(e.envio.fecha_carga_planificada)} · salieron {e.camionesSalidos} de {e.camionesNecesarios} camiones · faltan {tn(e.saldo)}
                      </li>
                    ))}
                  </ul>
                </>
              )}
              {sinProgramar.length > 0 && (
                <>
                  <h3>Con toneladas sin programar ({sinProgramar.length})</h3>
                  <ul className="lista-simple">
                    {sinProgramar.map((p) => (
                      <li key={p.pedido.id}>
                        <Link href={`/pedidos/${p.pedido.id}`}>{p.pedido.codigo}</Link> · {p.pedido.cliente} · faltan {tn(p.sinProgramar)} de {tn(p.pedidas)}
                        {p.pedido.entrega_hasta && <> · fecha límite {formatoFecha(p.pedido.entrega_hasta)}</>}
                      </li>
                    ))}
                  </ul>
                </>
              )}
            </section>
          )}

          <section className="tarjeta">
            <h2 style={{ marginTop: 0 }}>Próximas 2 semanas en fábrica</h2>
            <p className="ayuda">Envíos con carga planificada desde hoy, con lo que falta despachar y los camiones que faltan salir.</p>
            {dias.length === 0 ? <p>No hay cargas planificadas en los próximos 14 días.</p> : (
              <div className="dias-carga">
                {dias.map((d) => (
                  <div key={d.fecha} className="dia-carga">
                    <h3>{diaSemana(d.fecha)} <span className="ayuda-campo" style={{ display: 'inline' }}>· {tn(d.toneladas)} · {d.camiones} {d.camiones === 1 ? 'camión' : 'camiones'}</span></h3>
                    <ul className="lista-simple">
                      {d.envios.map((e) => (
                        <li key={e.envio.id}>
                          <Link href={`/programa/${e.envio.id}`}>{e.pedido.codigo} · envío {e.envio.numero}</Link> · {e.pedido.cliente} · {e.pedido.producto} ·
                          {' '}{tn(e.saldo)}{e.camionesSalidos > 0 && ` (ya salieron ${e.camionesSalidos})`}
                        </li>
                      ))}
                    </ul>
                  </div>
                ))}
              </div>
            )}
          </section>

          <section className="tarjeta grupos-cartera">
            <TablaGrupo titulo="Por cliente" columna="Cliente" grupos={carteraPor(pedidos, 'cliente')} />
            <TablaGrupo titulo="Por producto" columna="Producto" grupos={carteraPor(pedidos, 'producto')} />
          </section>

          <section className="tarjeta">
            <h2 style={{ marginTop: 0 }}>Detalle por pedido ({pedidos.length})</h2>
            <p className="ayuda leyenda-cartera">
              <span className="muestra entregado" /> entregado <span className="muestra en-camino" /> en camino <span className="muestra saldo" /> saldo.
              Un camión sin peso de balanza se estima con las toneladas del envío.
            </p>
            <TablaPedidos pedidos={pedidos} />
          </section>
        </>
      )}
    </>
  );
}

function TablaPedidos({ pedidos }: { pedidos: CalculoPedido[] }) {
  return (
    <div className="tabla-desplazable"><table className="tabla-tarjetas">
      <thead><tr>
        <th>Pedido</th><th>Cliente</th><th>Producto</th><th>Estado</th><th className="numero">Pedido</th><th className="numero">Despachado</th>
        <th className="numero">Entregado</th><th className="numero">Saldo</th><th>Próxima entrega</th><th>Fecha límite</th>
      </tr></thead>
      <tbody>{pedidos.map((p) => (
        <tr key={p.pedido.id}>
          <td>
            <Link href={`/pedidos/${p.pedido.id}`}>{p.pedido.codigo}</Link>
            {p.pedido.orden_compra && <span className="ayuda-campo">OC {p.pedido.orden_compra}</span>}
            <Avance pedidas={p.pedidas} entregadas={p.entregadas} enviadas={p.enviadas} />
          </td>
          <td data-etiqueta="Cliente">{p.pedido.cliente}</td>
          <td data-etiqueta="Producto">{p.pedido.producto}</td>
          <td data-etiqueta="Estado">
            {p.atrasado ? <span className="etiqueta sin-peso">Atrasado</span> : ESTADO_PEDIDO[p.pedido.estado] ?? p.pedido.estado}
          </td>
          <td data-etiqueta="Pedido" className="numero">{tn(p.pedidas)}</td>
          <td data-etiqueta="Despachado" className="numero">{tn(p.enviadas)} <span className="ayuda-campo" style={{ display: 'inline' }}>({Math.round(p.avance * 100)} %)</span></td>
          <td data-etiqueta="Entregado" className="numero">{tn(p.entregadas)}</td>
          <td data-etiqueta="Saldo" className="numero"><strong>{tn(p.saldo)}</strong></td>
          <td data-etiqueta="Próxima entrega">{formatoFecha(p.proxima)}</td>
          <td data-etiqueta="Fecha límite">{formatoFecha(p.pedido.entrega_hasta)}</td>
        </tr>
      ))}</tbody>
    </table></div>
  );
}

import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { formatoBs } from '@/lib/costos';
import {
  detalleEvento, liquidacion, mesesAtras, NOMBRE_ESTADO_EVENTO, NOMBRE_EVENTO, nombreMes, reglasSinMonto, reglaVigente,
  textoRegla, textoUmbral, TIPOS_EVENTO, TIPOS_REGLA, type EstadoEvento,
} from '@/lib/liquidacion';
import { hoyBolivia } from '@/lib/reportes';
import NavReportes from '@/componentes/NavReportes';
import BotonImprimir from '@/componentes/BotonImprimir';
import FiltrosAutomaticos from '@/componentes/FiltrosAutomaticos';
import RevisarEvento from '@/componentes/RevisarEvento';
import { cargarEventos, leerFiltrosEventos, parametrosEventos } from './datos';

export const dynamic = 'force-dynamic';

const fecha = (iso: string) => new Date(iso).toLocaleString('es-BO', { timeZone: 'America/La_Paz', day: '2-digit', month: '2-digit', year: 'numeric', hour: '2-digit', minute: '2-digit' });
const bs = (n: number) => formatoBs(n, 0);

/** Reportes R3b: eventos de transportistas del mes y liquidación sugerida para la reunión mensual. */
export default async function PaginaEventos({ searchParams }: { searchParams: Promise<Record<string, string | string[] | undefined>> }) {
  const f = leerFiltrosEventos(await searchParams);
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, { data: transportistas }] = await Promise.all([
    consultarPermisos(supabase),
    supabase.from('transportistas').select('id, razon_social').order('razon_social'),
  ]);
  if (!permisos.veCostos) notFound();
  const { datos, error } = await cargarEventos(f.desde, f.hasta);
  const filas = datos ? liquidacion(datos).filter((x) => !f.transportista || x.transportista_id === f.transportista) : [];
  const eventos = (datos?.eventos ?? []).filter((e) =>
    (!f.transportista || e.transportista_id === f.transportista) && (!f.tipo || e.tipo === f.tipo) && (!f.estado || e.estado === f.estado));
  const sinMonto = datos ? reglasSinMonto(datos.reglas) : [];
  const porRevisar = filas.reduce((s, x) => s + x.porRevisar, 0);
  const total = filas.reduce((s, x) => ({ p: s.p + x.penalidad, i: s.i + x.incentivo, n: s.n + x.neto }), { p: 0, i: 0, n: 0 });
  const base = { mes: f.mes, transportista: f.transportista, tipo: f.tipo, estado: f.estado };
  const titulo = `${nombreMes(f.mes)}${f.parcial ? ' · parcial' : ''}`;

  return (
    <>
      <AvisoLectura />
      <NavReportes activa="transportistas" esComercial={permisos.soloClientesPropios} veCostos={permisos.veCostos}
        titulo="Eventos y liquidación"
        descripcion={<>{titulo}. El sistema detecta los eventos; logística, gerencia o el administrador los confirman o justifican. La liquidación es una propuesta para la reunión mensual: el pago se hace fuera del sistema.</>}
        acciones={<>
          {datos && <a className="boton secundario" href={`/reportes/transportistas/eventos/exportar?${parametrosEventos(base)}`}>Excel</a>}
          <BotonImprimir principal texto="Imprimir" />
        </>} />

      <nav className="pestanas no-imprimir" aria-label="Vista">
        <Link href="/reportes/transportistas">Puntaje</Link>
        <Link href="/reportes/transportistas/eventos" className="activa" aria-current="page">Eventos y liquidación{porRevisar > 0 ? ` · ${porRevisar} por revisar` : ''}</Link>
        <Link href="/reportes/transportistas?pestana=costos">Costo por ruta</Link>
      </nav>

      <section className="tarjeta">
        <FiltrosAutomaticos className="filtros-reporte no-imprimir">
          <label>Mes
            <select name="mes" defaultValue={f.mes}>
              {mesesAtras(hoyBolivia().slice(0, 7), 13).map((m, k) => <option key={m} value={m}>{nombreMes(m)}{k === 0 ? ' · parcial' : ''}</option>)}
            </select>
          </label>
          <label>Transportistas
            <select name="transportista" defaultValue={f.transportista ?? ''}>
              <option value="">Todos</option>
              {(transportistas ?? []).map((x) => <option key={x.id} value={x.id}>{x.razon_social}</option>)}
            </select>
          </label>
          <label>Tipo de evento
            <select name="tipo" defaultValue={f.tipo ?? ''}>
              <option value="">Todos</option>
              {TIPOS_EVENTO.map((t) => <option key={t} value={t}>{NOMBRE_EVENTO[t]}</option>)}
            </select>
          </label>
          <label>Estado
            <select name="estado" defaultValue={f.estado ?? ''}>
              <option value="">Todos</option>
              {(['por_revisar', 'confirmado', 'justificado'] as EstadoEvento[]).map((e) => <option key={e} value={e}>{NOMBRE_ESTADO_EVENTO[e]}</option>)}
            </select>
          </label>
          <div className="acciones-filtro"><button className="boton">Aplicar</button></div>
        </FiltrosAutomaticos>
        {error && <p className="mensaje-error">{error}</p>}
      </section>

      {datos && sinMonto.length > 0 && (
        <p className="mensaje-aviso">
          Sin monto todavía: {sinMonto.map((t) => NOMBRE_EVENTO[t].toLowerCase()).join(', ')}. Esos eventos se cuentan y se muestran «Bs —» hasta que el administrador fije el monto
          {permisos.esAdmin ? <> en <Link href="/reportes/transportistas/reglas">Reglas de incentivos y penalidades</Link></> : ''}.
        </p>
      )}

      {datos && (
        <section className="tarjeta">
          <div className="titulo-reporte">
            <div>
              <h2 style={{ margin: 0 }}>Liquidación sugerida · {titulo}</h2>
              <p className="ayuda" style={{ margin: '4px 0 0' }}>Penalidad = eventos que cuentan (confirmados y por revisar). Incentivo = mes sin eventos que cuenten y con el mínimo de viajes. Neto = incentivo − penalidad.</p>
            </div>
            {porRevisar > 0 && <span className="etiqueta-estado pendiente">{porRevisar} por revisar · ya cuentan</span>}
          </div>
          {filas.length === 0 ? <p>No hubo viajes ni eventos en el mes.</p> : (
            <div className="tabla-desplazable"><table className="tabla-tarjetas tabla-totales">
              <thead><tr><th>Transportista</th><th className="numero">Viajes</th><th className="numero">Eventos que cuentan</th><th className="numero">Penalidad</th><th className="numero">Incentivo</th><th className="numero">Neto sugerido</th><th className="numero">Por revisar</th></tr></thead>
              <tbody>
                {filas.map((x) => (
                  <tr key={x.transportista_id}>
                    <td data-etiqueta="Transportista"><Link href={`/reportes/transportistas/${x.transportista_id}`}><strong>{x.transportista}</strong></Link></td>
                    <td data-etiqueta="Viajes" className="numero">{x.viajes}</td>
                    <td data-etiqueta="Eventos que cuentan" className="numero">{x.cuentan}{x.sinMonto > 0 && <span className="sub-celda">{x.sinMonto} sin monto</span>}</td>
                    <td data-etiqueta="Penalidad" className="numero">{x.penalidad > 0 ? `− ${bs(x.penalidad)}` : x.cuentan > 0 ? 'Bs —' : '—'}</td>
                    <td data-etiqueta="Incentivo" className="numero">{x.incentivo > 0 ? `+ ${bs(x.incentivo)}` : x.incentivoSinMonto ? 'Gana · Bs —' : '—'}</td>
                    <td data-etiqueta="Neto sugerido" className={`numero${x.neto < 0 ? ' valor-rojo' : x.neto > 0 ? ' valor-verde' : ''}`}><strong>{x.neto === 0 ? 'Bs 0' : `${x.neto > 0 ? '+' : '−'} ${bs(Math.abs(x.neto))}`}</strong></td>
                    <td data-etiqueta="Por revisar" className="numero">{x.porRevisar > 0 ? <Link href={`/reportes/transportistas/eventos?${parametrosEventos({ mes: f.mes, transportista: x.transportista_id, estado: 'por_revisar' })}`}>{x.porRevisar}</Link> : '—'}</td>
                  </tr>
                ))}
              </tbody>
              {filas.length > 1 && (
                <tfoot><tr><th>Total</th><th className="numero">{filas.reduce((s, x) => s + x.viajes, 0)}</th><th className="numero">{filas.reduce((s, x) => s + x.cuentan, 0)}</th>
                  <th className="numero">{total.p > 0 ? `− ${bs(total.p)}` : '—'}</th><th className="numero">{total.i > 0 ? `+ ${bs(total.i)}` : '—'}</th>
                  <th className="numero">{total.n === 0 ? 'Bs 0' : `${total.n > 0 ? '+' : '−'} ${bs(Math.abs(total.n))}`}</th><th className="numero">{porRevisar || '—'}</th></tr></tfoot>
              )}
            </table></div>
          )}
        </section>
      )}

      {datos && (
        <div className="rejilla-evaluacion">
          <section className="tarjeta">
            <h2 style={{ marginTop: 0 }}>Eventos del mes · {eventos.length}</h2>
            {eventos.length === 0 ? <p>No hay eventos con estos filtros.</p> : (
              <div className="tabla-desplazable"><table className="tabla-tarjetas">
                <thead><tr><th>Fecha</th><th>Evento</th><th>Transportista · camión</th><th className="numero">Monto</th><th>Estado</th></tr></thead>
                <tbody>
                  {eventos.map((e) => (
                    <tr key={e.clave} className={e.estado === 'justificado' ? 'fila-gris' : undefined}>
                      <td data-etiqueta="Fecha">{fecha(e.fecha)}</td>
                      <td data-etiqueta="Evento"><strong>{NOMBRE_EVENTO[e.tipo]}</strong><span className="sub-celda">{detalleEvento(e)}</span></td>
                      <td data-etiqueta="Transportista · camión">{e.transportista}<span className="sub-celda"><Link href={`/misiones/${e.mision_id}`}>{e.mision_codigo}</Link> · {e.placa ?? '—'} · tramo {e.tramo}</span></td>
                      <td data-etiqueta="Monto" className="numero">{e.monto === null ? 'Bs —' : bs(e.monto)}</td>
                      <td data-etiqueta="Estado"><RevisarEvento e={e} puedeEditar={permisos.veCostos} /></td>
                    </tr>
                  ))}
                </tbody>
              </table></div>
            )}
          </section>

          <section className="tarjeta">
            <div className="titulo-reporte">
              <h2 style={{ margin: 0 }}>Reglas vigentes</h2>
              {permisos.esAdmin && <Link className="boton secundario boton-chico no-imprimir" href="/reportes/transportistas/reglas">Editar (admin.)</Link>}
            </div>
            <ul className="lista-reglas">
              {TIPOS_REGLA.map((t) => {
                const r = reglaVigente(datos.reglas, t);
                const u = textoUmbral(r, t, datos.tolerancia_pct);
                return (
                  <li key={t}><strong>{NOMBRE_EVENTO[t]}</strong>{u ? ` (${u})` : ''}: <span className={!r || r.modo === 'sin_monto' ? 'texto-alerta' : undefined}>{textoRegla(r, bs)}</span></li>
                );
              })}
            </ul>
            <p className="ayuda" style={{ marginBottom: 0 }}>
              Cada evento usa la regla vigente en su fecha. El faltante se valoriza al precio del pedido (en dólares, al tipo de cambio del pedido o el del día).
              Un retraso en tránsito descuenta las horas detenido en un bloqueo registrado. Justificar pide motivo y nota; un evento justificado no cuenta y se puede reabrir.
            </p>
          </section>
        </div>
      )}
    </>
  );
}

import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { mensajeLectura } from '@/lib/errores';
import { bs, cifra, lunesDe, textoSemana } from '@/lib/estiba';
import { AGRUPAR_COSTOS, agruparCostos, type AgruparCosto, type CostoEstiba } from '@/lib/estibaLocal';
import { mesVecino, nombreMes, periodoMes } from '@/lib/tendencia';

/** Reportes › Estiba › Costo del trabajo: por venta, cliente, producto, cuadrilla, trabajo y origen; y su evolución por semana y por mes. */
export default async function Costo({ mes, hoy, por }: { mes: string; hoy: string; por: AgruparCosto }) {
  // La evolución mira doce meses; lo demás, el mes elegido.
  const evolucion = por === 'semana' || por === 'mes';
  const { desde: inicio, hasta } = periodoMes(mes, hoy);
  const desde = evolucion ? `${mesVecino(mes, por === 'mes' ? -11 : -2)}-01` : inicio;
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('estiba_costos', { p_desde: desde, p_hasta: hasta });
  if (error) return <section className="tarjeta"><p className="mensaje-error">{mensajeLectura('el costo de la estiba', error)}</p></section>;
  const filas = (data ?? []) as CostoEstiba[];
  const grupos = agruparCostos(filas, por, lunesDe);
  const [t] = agruparCostos(filas.map((f) => ({ ...f, concepto: 'Total' })), 'concepto', lunesDe);
  const local = agruparCostos(filas, 'origen', lunesDe).find((g) => g.clave === 'venta_local');
  const nombre = (g: { clave: string; nombre: string }) => (por === 'mes' ? nombreMes(g.clave) : por === 'semana' ? textoSemana(g.clave) : g.nombre);
  return (
    <section className="tarjeta">
      <h2 style={{ marginTop: 0 }}>Costo del trabajo{evolucion ? '' : ` · ${nombreMes(mes)}`}</h2>
      <div className="cifras">
        <div className="cifra"><span className="cifra-titulo">Costo de estiba</span><span className="cifra-valor">{bs(t?.importe ?? 0)}</span><span className="cifra-detalle">{cifra(t?.sacos ?? 0)} sacos cargados</span></div>
        <div className="cifra"><span className="cifra-titulo">Por saco</span><span className="cifra-valor">{bs(t?.porSaco)}</span><span className="cifra-detalle">con todos los trabajos</span></div>
        <div className="cifra"><span className="cifra-titulo">Por tonelada</span><span className="cifra-valor">{bs(t?.porTonelada)}</span><span className="cifra-detalle">{cifra((t?.kg ?? 0) / 1000, 1)} t</span></div>
        <div className="cifra"><span className="cifra-titulo">Ventas locales</span><span className="cifra-valor">{bs(local?.importe ?? 0)}</span><span className="cifra-detalle">{cifra(local?.sacos ?? 0)} sacos</span></div>
      </div>
      <nav className="pestanas no-imprimir" aria-label="Agrupar el costo">
        {AGRUPAR_COSTOS.map((a) => <Link key={a.id} href={`/reportes/estiba?vista=costo&mes=${mes}&por=${a.id}`} className={a.id === por ? 'activa' : undefined} aria-current={a.id === por ? 'page' : undefined}>{a.nombre}</Link>)}
      </nav>
      {grupos.length === 0 ? <p className="nota-estimado">Ningún trabajo de estiba en el período.</p> : (
        <div className="tabla-desplazable"><table className="tabla-tarjetas">
          <thead><tr><th>{AGRUPAR_COSTOS.find((a) => a.id === por)!.nombre}</th><th className="numero">Sacos</th><th className="numero">Toneladas</th><th className="numero">Costo</th><th className="numero">Por saco</th><th className="numero">Por tonelada</th></tr></thead>
          <tbody>{grupos.map((g) => (
            <tr key={g.clave}>
              <td>{g.enlace ? <Link href={g.enlace}>{nombre(g)}</Link> : nombre(g)}{g.detalle ? <span className="detalle-celda">{g.detalle}</span> : null}{g.sinTarifa ? <span className="detalle-celda texto-alerta">Incompleto: falta una tarifa</span> : null}</td>
              <td data-etiqueta="Sacos" className="numero">{g.sacos ? cifra(g.sacos) : '—'}</td>
              <td data-etiqueta="Toneladas" className="numero">{g.kg ? cifra(g.kg / 1000, 2) : '—'}</td>
              <td data-etiqueta="Costo" className="numero"><strong>{bs(g.importe)}</strong></td>
              <td data-etiqueta="Por saco" className="numero">{bs(g.porSaco)}</td>
              <td data-etiqueta="Por tonelada" className="numero">{bs(g.porTonelada)}</td>
            </tr>
          ))}</tbody>
        </table></div>
      )}
      <p className="ayuda-campo">Es el costo del trabajo en la fecha en que se hizo, esté pagado o no. No crea asientos ni cambia el margen de la venta. {evolucion ? '' : 'Lo que salió de caja está en «Pagos».'}</p>
    </section>
  );
}

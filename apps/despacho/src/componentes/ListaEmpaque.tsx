import { fechaCorta, textoProducto, totalesEmpaque, type HojaEmpaque } from '@/lib/empaque';

const cifra = (n: number) => Math.round(n).toLocaleString('es-BO');

/** Hoja de la lista de empaque de un camión. Sirve para el panel (con todo) y para el cliente (sin datos internos). */
export default function ListaEmpaque({ h, zona = 'America/La_Paz' }: { h: HojaEmpaque; zona?: string }) {
  const t = totalesEmpaque(h);
  const salida = h.salida
    ? new Date(h.salida).toLocaleString('es-BO', { timeZone: zona, day: '2-digit', month: '2-digit', year: 'numeric', hour: '2-digit', minute: '2-digit' })
    : '—';
  const datos: [string, string | null | undefined][] = [
    ['Cliente', h.cliente], ['Destino', h.destino], ['Factura', h.factura], ['Placa', h.placa],
    ['Chofer', h.chofer], ['Ticket de balanza', h.ticket], ['Carga cerrada', salida],
  ];
  return (
    <article className="hoja-empaque">
      <header className="cabeza-empaque">
        <h2>Lista de empaque</h2>
        {(h.mision || h.total) && (
          <p>{[h.mision, h.total ? `Camión ${h.numero} de ${h.total}` : null].filter(Boolean).join(' · ')}</p>
        )}
      </header>
      <dl className="datos-empaque">
        {datos.filter(([, v]) => v != null && v !== '').map(([k, v]) => <div key={k}><dt>{k}</dt><dd>{v}</dd></div>)}
      </dl>
      {h.lotes.length === 0 ? <p className="nota-estimado">Este camión no tiene lotes registrados.</p> : (
        <div className="tabla-desplazable">
          <table className="tabla-empaque">
            <thead><tr><th>Lote y producto</th><th>Vence</th><th className="cifra-tabla">Sacos</th><th className="cifra-tabla">kg</th></tr></thead>
            <tbody>
              {h.lotes.map((l, i) => (
                <tr key={`${l.lote}-${i}`}>
                  <td><strong>{l.lote}</strong><span className="producto-empaque">{textoProducto(l)}</span></td>
                  <td>{fechaCorta(l.vence)}</td>
                  <td className="cifra-tabla">{l.presentacion === 'granel' ? '—' : cifra(Number(l.unidades ?? 0))}</td>
                  <td className="cifra-tabla">{cifra(Number(l.kg))}</td>
                </tr>
              ))}
            </tbody>
            <tfoot>
              <tr><th colSpan={2}>Total de los lotes</th><td className="cifra-tabla">{t.unidades ? cifra(t.unidades) : '—'}</td><td className="cifra-tabla">{cifra(t.kg)}</td></tr>
              {h.neto_kg != null && <tr><th colSpan={3}>Neto según balanza</th><td className="cifra-tabla"><strong>{cifra(h.neto_kg)}</strong></td></tr>}
            </tfoot>
          </table>
        </div>
      )}
      <dl className="datos-empaque pie-empaque">
        {h.sacos != null && <div><dt>Sacos contados al cargar</dt><dd>{cifra(h.sacos)}</dd></div>}
        <div><dt>{h.precintos.length === 1 ? 'Precinto' : 'Precintos'}</dt><dd><strong>{h.precintos.join(', ') || '—'}</strong></dd></div>
        {h.muestra && <div><dt>Muestra testigo</dt><dd>{h.muestra}</dd></div>}
      </dl>
    </article>
  );
}

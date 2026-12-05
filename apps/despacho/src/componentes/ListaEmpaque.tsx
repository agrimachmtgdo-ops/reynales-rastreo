import { fechaCorta, textoProducto, totalesEmpaque, type HojaEmpaque } from '@/lib/empaque';

const cifra = (n: number) => Math.round(n).toLocaleString('es-BO');

/**
 * Hoja de la lista de empaque de un camión, con formato de documento (rediseño v2): logotipo, datos del
 * cliente y del transporte, lotes con totales, peso, precintos y, en el panel, líneas de firma.
 * Sirve para el panel (con todo) y para el cliente (sin datos internos).
 */
export default function ListaEmpaque({ h, zona = 'America/La_Paz', firmas = false }: { h: HojaEmpaque; zona?: string; firmas?: boolean }) {
  const t = totalesEmpaque(h);
  const fecha = (iso: string) => new Date(iso).toLocaleString('es-BO', { timeZone: zona, day: '2-digit', month: '2-digit', year: 'numeric', hour: '2-digit', minute: '2-digit' });
  const salida = h.salida ? fecha(h.salida) : null;
  const cliente = [h.destino, h.factura ? `Factura ${h.factura}` : null].filter(Boolean) as string[];
  const transporte = [h.chofer ? `Chofer: ${h.chofer}` : null, salida ? `Carga cerrada: ${salida}` : 'Carga sin cerrar'].filter(Boolean) as string[];
  return (
    <article className="hoja-empaque">
      <header className="cabeza-empaque">
        {/* eslint-disable-next-line @next/next/no-img-element */}
        <img className="logo-empaque" src="/logo.png" alt="Industrias Reynales" />
        <div>
          <h2>Lista de empaque</h2>
          {(h.mision || h.placa) && (
            <p className="ref-empaque">{[h.mision ? `Misión ${h.mision}` : null, h.placa ? `Camión ${h.placa}` : null].filter(Boolean).join(' · ')}</p>
          )}
          {h.total ? <p>Camión {h.numero} de {h.total}</p> : null}
        </div>
      </header>

      <div className="bandas-empaque">
        <section className="banda-empaque banda-cliente" aria-label="Cliente y destino">
          <span className="titulo-banda">Cliente y destino</span>
          <strong>{h.cliente ?? h.destino ?? '—'}</strong>
          {(h.cliente ? cliente : cliente.slice(1)).map((x) => <span key={x}>{x}</span>)}
        </section>
        <section className="banda-empaque banda-transporte" aria-label="Transporte">
          <span className="titulo-banda">Transporte</span>
          <strong>{h.placa ?? 'Sin placa'}</strong>
          {transporte.map((x) => <span key={x}>{x}</span>)}
        </section>
      </div>

      {h.lotes.length === 0 ? <p className="nota-estimado">Este camión no tiene lotes registrados.</p> : (
        <div className="tabla-desplazable">
          <table className="tabla-empaque">
            <thead><tr><th>Lote</th><th>Producto</th><th>Vence</th><th className="cifra-tabla">Sacos</th><th className="cifra-tabla">Kg</th></tr></thead>
            <tbody>
              {h.lotes.map((l, i) => (
                <tr key={`${l.lote}-${i}`}>
                  <td><strong>{l.lote}</strong></td>
                  <td>{textoProducto(l)}</td>
                  <td>{fechaCorta(l.vence)}</td>
                  <td className="cifra-tabla">{l.presentacion === 'granel' ? '—' : cifra(Number(l.unidades ?? 0))}</td>
                  <td className="cifra-tabla">{cifra(Number(l.kg))}</td>
                </tr>
              ))}
            </tbody>
            <tfoot>
              <tr><th colSpan={3}>Total cargado</th><td className="cifra-tabla">{t.unidades ? cifra(t.unidades) : '—'}</td><td className="cifra-tabla">{cifra(t.kg)}</td></tr>
            </tfoot>
          </table>
        </div>
      )}

      <div className="cifras-empaque">
        <div>
          <span>Neto en balanza{h.ticket ? ` (ticket ${h.ticket})` : ''}</span>
          <strong>{h.neto_kg != null ? `${cifra(h.neto_kg)} kg` : '—'}</strong>
        </div>
        {h.sacos != null && (
          <div>
            <span>Sacos contados al cargar</span>
            <strong>{cifra(h.sacos)}</strong>
            {h.muestra && <small>Muestra testigo {h.muestra}</small>}
          </div>
        )}
        <div>
          <span>{h.precintos.length === 1 ? 'Precinto' : 'Precintos'}</span>
          {h.precintos.length
            ? <ul className="chips-precintos">{h.precintos.map((p) => <li key={p}>{p}</li>)}</ul>
            : <strong>—</strong>}
        </div>
      </div>

      {firmas && (
        <div className="firmas-empaque" aria-label="Firmas">
          <div><span>Entregó · Almacén</span></div>
          <div><span>Recibió · Chofer</span>{h.chofer && <small>{h.chofer}</small>}</div>
          <div><span>Recibió · Cliente</span><small>Nombre y fecha</small></div>
        </div>
      )}
      <footer className="pie-hoja-empaque"><span>Industrias Reynales · Bolivia</span>{h.total ? <span>Camión {h.numero} de {h.total}</span> : null}</footer>
    </article>
  );
}

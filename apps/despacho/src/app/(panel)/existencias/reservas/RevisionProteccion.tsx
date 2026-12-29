import Link from 'next/link';
import { cantidad, type RevisionProteccion as Revision } from '@/lib/existencias';

/** Qué pasaría al proteger las reservas. Solo lee; la ven gerencia y el administrador. */
export default function RevisionProteccion({ r }: { r: Revision }) {
  const limpio = r.lotes.length + r.cargas.length + r.pedidos.length + r.cerradas === 0;
  return (
    <details className="erp-seccion" open={!limpio && !r.protegido}>
      <summary><strong>{r.protegido ? 'Revisión de las reservas protegidas' : 'Qué pasaría al proteger las reservas'}</strong></summary>
      <section className="erp-cifras" aria-label="Resumen de la revisión">
        <div className="erp-cifra"><span>Reservas vigentes</span><strong>{r.reservas.n.toLocaleString('es-BO')}</strong></div>
        <div className={`erp-cifra${r.lotes.length ? ' alerta' : ''}`}><span>Lotes sobreasignados</span><strong>{r.lotes.length}</strong></div>
        <div className={`erp-cifra${r.cargas.length ? ' alerta' : ''}`}><span>Cargas que chocarían</span><strong>{r.cargas.length}</strong></div>
        <div className={`erp-cifra${r.pedidos.length ? ' alerta' : ''}`}><span>Pedidos con reserva de más</span><strong>{r.pedidos.length}</strong></div>
      </section>
      {limpio ? <p className="erp-aviso ok">{r.protegido ? 'No hay choques.' : 'No hay choques: se puede encender sin frenar ninguna carga en curso.'}</p> : (
        <ul className="erp-lista-simple">
          {r.lotes.map((x) => <li key={x.lote_id}><span>Lote <Link href={`/lotes/${x.lote_id}`}>{x.lote}</Link>: reservado {cantidad(x.presentacion, x.reservado_kg)}, en planta hay {cantidad(x.presentacion, x.respaldo_kg)}</span><span className="ayuda">Libere {cantidad(x.presentacion, x.falta_kg)}</span></li>)}
          {r.cargas.map((x) => <li key={`${x.mision_id}-${x.placa}`}><span>Camión {x.placa ?? 'sin placa'} · <Link href={`/misiones/${x.mision_id}`}>{x.pedido ?? x.mision}</Link>: le falta cargar {cantidad(x.presentacion, x.por_cargar_kg)} y puede tomar {cantidad(x.presentacion, x.libre_kg)}</span><span className="ayuda">{cantidad(x.presentacion, x.de_otros_kg)} son de otras ventas</span></li>)}
          {r.pedidos.map((x) => <li key={x.pedido_id}><span>Pedido <Link href={`/pedidos/${x.pedido_id}`}>{x.pedido}</Link>: entre cargado y reservado pasa su máximo ({cantidad(x.presentacion, x.tope_kg)})</span><span className="ayuda">Sobran {cantidad(x.presentacion, x.exceso_kg)}</span></li>)}
          {r.cerradas > 0 ? <li><span>{r.cerradas === 1 ? 'Una reserva es de una venta cerrada' : `${r.cerradas} reservas son de ventas cerradas`}</span><span className="ayuda">Libérelas</span></li> : null}
        </ul>
      )}
    </details>
  );
}

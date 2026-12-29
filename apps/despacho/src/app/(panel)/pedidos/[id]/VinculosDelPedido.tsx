import Link from 'next/link';
import { detalleVinculo, type VinculosPedido } from '@/lib/pedidoVinculado';

/** Un pedido cancelado no se reabre: se crea uno nuevo a partir de él y el vínculo se ve en los dos. */
export default function VinculosDelPedido({ id, cancelado, datos }: { id: string; cancelado: boolean; datos: VinculosPedido | null }) {
  if (!datos || (!datos.anterior && datos.nuevos.length === 0 && !(cancelado && datos.puede))) return null;
  return (
    <div className="aviso-cotizado" id="pedido-vinculado">
      {datos.anterior && <p style={{ margin: '2px 0' }}>Reemplaza a <Link href={`/pedidos/${datos.anterior.id}`}>{datos.anterior.codigo}</Link>, cancelado. {detalleVinculo(datos.anterior)}</p>}
      {datos.nuevos.map((n) => (
        <p key={n.id} style={{ margin: '2px 0' }}>{n.estado === 'cancelado' ? 'Tuvo como reemplazo a' : 'Reemplazado por'} <Link href={`/pedidos/${n.id}`}>{n.codigo}</Link>{n.estado === 'cancelado' ? ', también cancelado' : ''}. {detalleVinculo(n)}</p>
      ))}
      {cancelado && datos.puede && (
        <div className="cabecera-seccion" style={{ margin: '2px 0' }}>
          <span>Un pedido cancelado no se reabre. Si el cliente retoma la compra, cree uno nuevo con estos datos.</span>
          <Link className="boton secundario" href={`/pedidos/nuevo?desde=${id}`}>Crear pedido nuevo a partir de este</Link>
        </div>
      )}
    </div>
  );
}

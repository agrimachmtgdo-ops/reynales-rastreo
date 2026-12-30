import FormularioAccion from '@/componentes/FormularioAccion';
import { Req } from '@/componentes/Obligatorio';
import { formatoHora } from '@/lib/tipos';
import { reabrirPedido } from '../acciones';

export interface Reaperturas {
  puede: boolean;
  historial: { id: string; clase: 'reapertura' | 'aviso'; motivo: string; usuario: string | null; creado_en: string }[];
}

/** Un pedido cerrado no se reabre solo: lo hace gerencia o el administrador, con motivo. Aquí quedan las reaperturas y los avisos. */
export default function ReaperturaPedido({ id, codigo, cerrado, datos }: { id: string; codigo: string; cerrado: boolean; datos: Reaperturas | null }) {
  if (!datos || (datos.historial.length === 0 && !(cerrado && datos.puede))) return null;
  const pendiente = cerrado && datos.historial[0]?.clase === 'aviso';
  return (
    <section className="tarjeta" id="reabrir-pedido" aria-labelledby="titulo-reabrir-pedido">
      <h2 id="titulo-reabrir-pedido">Reapertura del pedido</h2>
      {pendiente && <p className="aviso-cotizado" role="status">Un cambio en sus cargas dejó lo despachado por debajo de lo pedido. El pedido sigue cerrado: si falta despachar, reábralo.</p>}
      {datos.historial.length > 0 && (
        <ul>{datos.historial.map((h) => (
          <li key={h.id}>{h.clase === 'aviso' ? 'Aviso' : `Reabierto por ${h.usuario ?? 'usuario dado de baja'}`} · {formatoHora(h.creado_en)} · {h.motivo}</li>
        ))}</ul>
      )}
      {cerrado && (datos.puede ? (
        <details className="agregar">
          <summary>Reabrir el pedido</summary>
          <p className="ayuda">Vuelve a admitir envíos, cargas y reservas. No recupera los envíos cancelados ni las reservas liberadas: esas se reabren aparte, en Reservas.</p>
          <FormularioAccion accion={reabrirPedido.bind(null, id)} boton="Reabrir pedido" confirmar={{ titulo: `¿Reabrir ${codigo}?`, texto: 'Queda anotado quién lo reabrió, cuándo y por qué, junto con el cierre anterior.', accion: 'Sí, reabrir' }}>
            <label>Motivo <Req /><textarea name="motivo" required minLength={10} maxLength={500} rows={2} placeholder="Ej. el cliente pidió completar el saldo" /></label>
          </FormularioAccion>
        </details>
      ) : pendiente ? <p className="ayuda">Lo reabre gerencia o el administrador.</p> : null)}
    </section>
  );
}

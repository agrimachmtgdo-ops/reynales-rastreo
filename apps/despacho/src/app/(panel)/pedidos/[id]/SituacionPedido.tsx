import { crearClienteServidor } from '@/lib/supabase/server';
import { situaciones, type Situacion } from '@/lib/regularizacion';

/** Pedido, entrega, facturación y cobro: cuatro situaciones que se cierran por separado. Sin la migración no muestra nada. */
export default async function SituacionPedido({ pedido }: { pedido: string }) {
  const supabase = await crearClienteServidor();
  const { data } = await supabase.rpc('pedido_situacion', { p_pedido: pedido });
  if (!data) return null;
  return (
    <dl className="reg-situacion">
      {situaciones(data as Situacion).map((s) => <div key={s.clave} className={s.tono}><dt>{s.nombre}</dt><dd>{s.texto}</dd></div>)}
    </dl>
  );
}

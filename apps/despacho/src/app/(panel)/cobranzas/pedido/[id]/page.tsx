import Link from 'next/link';
import { notFound } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { leerCuotas } from '@/lib/cobranzasServidor';
import EditorCuotas, { type FilaInicial } from './EditorCuotas';

export const dynamic = 'force-dynamic';

/** Cobranzas R2 (diseño «Cobranzas - R2 cuotas del pedido»): dividir o corregir las cuotas de un pedido. */
export default async function PaginaCuotasPedido({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  const volver = `/pedidos/${id}`;
  if (!permisos.gestionaCobranzas) {
    return <section className="tarjeta"><h1>Cuotas del pedido</h1><p>Las cuotas las cambian tesorería, gerencia y el administrador.</p><Link href={volver}>Volver al pedido</Link></section>;
  }
  const [{ data: ped }, { data: cond }, { data: cq, error }] = await Promise.all([
    supabase.from('pedidos').select('id, codigo, toneladas, estado, cliente_id, cerrado_en, clientes(razon_social)').eq('id', id).maybeSingle(),
    supabase.from('condiciones_pedido').select('precio_t, moneda, terminos_pago').eq('pedido_id', id).maybeSingle(),
    supabase.rpc('cuotas_cxc', { p_cliente: null, p_pedido: id }),
  ]);
  if (!ped) notFound();
  if (error) return <section className="tarjeta"><h1>Cuotas del pedido</h1><div className="mensaje-error">Falta aplicar en Supabase la migración de Cobranzas.</div></section>;
  const p = ped as unknown as { id: string; codigo: string; toneladas: number; estado: string; cliente_id: string; cerrado_en: string | null; clientes: { razon_social: string } | null };
  const c = cond as { precio_t: number; moneda: 'USD' | 'BOB'; terminos_pago: string } | null;
  const cuotas = leerCuotas(cq).filter((q) => q.origen === 'pedido');
  const ids = cuotas.map((q) => q.id);
  const { data: aj } = ids.length
    ? await supabase.from('cxc_ajustes').select('cuota_id, tipo, monto, estado').in('cuota_id', ids).in('estado', ['aprobado', 'propuesto'])
    : { data: [] };
  const ajustesPorNumero = new Map<number, number>();
  for (const j of (aj ?? []) as { cuota_id: string; tipo: string; monto: number }[]) {
    const q = cuotas.find((x) => x.id === j.cuota_id);
    if (q) ajustesPorNumero.set(q.numero, (ajustesPorNumero.get(q.numero) ?? 0) + (j.tipo === 'debito' ? 1 : -1) * Number(j.monto));
  }
  const filas: FilaInicial[] = cuotas.map((q) => ({
    numero: q.numero, toneladas: q.toneladas, monto: q.monto, termino: q.termino, vence_regla: q.vence_regla, vence_dias: q.vence_dias,
    vence_hecho: q.vence_hecho, vence_el: q.vence_el, nota: q.nota, pagado: q.pagado, factura: q.factura_numero,
  }));
  return (
    <div className="pagina-pedidos pagina-cobranzas">
      <div className="cabecera-pagina cob-cabecera">
        <div>
          <p className="migas">Pedidos · {p.codigo} · {p.clientes?.razon_social ?? ''} · {Number(p.toneladas).toLocaleString('es-BO')} t</p>
          <h1>Cuotas de cobro del pedido</h1>
          <p className="ayuda">Divida o corrija cómo y cuándo paga. Las cuotas deben sumar lo que vale el pedido; una diferencia real va como ajuste que aprueba gerencia.</p>
        </div>
        <div className="botones"><Link className="boton secundario" href={volver}>Volver al pedido</Link></div>
      </div>
      {!c ? (
        <section className="tarjeta"><div className="mensaje-error">Este pedido no tiene precio cargado: el comercial debe cargar las condiciones comerciales antes de anotar cuotas.</div></section>
      ) : !cuotas.length ? (
        <section className="tarjeta"><p>El pedido aún no tiene cuotas. Genérelas desde la tarjeta «Pagos» del pedido o desde el aviso de Cobranzas.</p><Link href={volver}>Volver al pedido</Link></section>
      ) : (
        <EditorCuotas pedido={p.id} moneda={c.moneda} valorPedido={Math.round(Number(p.toneladas) * Number(c.precio_t) * 100) / 100}
          precio={Number(c.precio_t)} toneladas={Number(p.toneladas)} cerrado={!!p.cerrado_en}
          ajustes={Object.fromEntries(ajustesPorNumero)} filas={filas} volver={volver} />
      )}
    </div>
  );
}

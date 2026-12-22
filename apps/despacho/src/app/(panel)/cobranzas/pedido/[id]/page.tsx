import { mensajeLectura } from '@/lib/errores';
import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { leerCuotas } from '@/lib/cobranzasServidor';
import EditorCuotas, { type FilaInicial } from './EditorCuotas';
import FormularioAccion from '@/componentes/FormularioAccion';
import { cifra, monto, TERMINOS, type CuotaCxc } from '@/lib/cobranzas';
import { formatoFecha } from '@/lib/pedidos';
import { hoyLaPaz } from '@/lib/cotizaciones';
import { armarCuotasConSaldo } from '../../acciones';

/** Término de la cuota del resto según los términos de pago del pedido. */
const TERMINO_DE: Record<string, string> = { anticipado: 'anticipado', anticipo_y_saldo: 'saldo', credito: 'credito', contra_documentos: 'contra_documentos' };

export const dynamic = 'force-dynamic';

/** Cobranzas R2 (diseño «Cobranzas - R2 cuotas del pedido»): dividir o corregir las cuotas de un pedido. */
export default async function PaginaCuotasPedido({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  const volver = `/pedidos/${id}`;
  if (!permisos.gestionaCobranzas) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Cuotas del pedido</h1><p>Las cuotas las cambian tesorería, gerencia y el administrador.</p><Link href={volver}>Volver al pedido</Link></section></>;
  }
  const [{ data: ped }, { data: cond }, { data: cq, error }] = await Promise.all([
    supabase.from('pedidos').select('id, codigo, toneladas, estado, cliente_id, cerrado_en, clientes(razon_social)').eq('id', id).maybeSingle(),
    supabase.from('condiciones_pedido').select('precio_t, moneda, terminos_pago').eq('pedido_id', id).maybeSingle(),
    supabase.rpc('cuotas_cxc', { p_cliente: null, p_pedido: id }),
  ]);
  if (!ped) notFound();
  if (error) return <><AvisoLectura /><section className="tarjeta"><h1>Cuotas del pedido</h1><div className="mensaje-error">{mensajeLectura('esta información', error)}</div></section></>;
  const p = ped as unknown as { id: string; codigo: string; toneladas: number; estado: string; cliente_id: string; cerrado_en: string | null; clientes: { razon_social: string } | null };
  const c = cond as { precio_t: number; moneda: 'USD' | 'BOB'; terminos_pago: string } | null;
  const cuotas = leerCuotas(cq).filter((q) => q.origen === 'pedido');
  const ids = cuotas.map((q) => q.id);
  const { data: aj } = ids.length
    ? await supabase.from('cxc_ajustes').select('cuota_id, tipo, monto, estado').in('cuota_id', ids).in('estado', ['aprobado', 'propuesto']).is('documento_id', null)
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
    <>
    <AvisoLectura />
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
        <SinCuotas pedido={p.id} cliente={p.cliente_id} moneda={c.moneda} precio={Number(c.precio_t)} toneladas={Number(p.toneladas)}
          terminos={c.terminos_pago} volver={volver} supabase={supabase} />
      ) : (
        <EditorCuotas pedido={p.id} moneda={c.moneda} valorPedido={Math.round(Number(p.toneladas) * Number(c.precio_t) * 100) / 100}
          precio={Number(c.precio_t)} toneladas={Number(p.toneladas)} cerrado={!!p.cerrado_en}
          ajustes={Object.fromEntries(ajustesPorNumero)} filas={filas} volver={volver} />
      )}
    </div>
    </>
  );
}

/**
 * K1 · Pedido sin cuotas con una factura de antes del sistema que cubre solo una parte (caso Cari, PED-V9PR3W):
 * la factura pasa a ser la cuota 2 y el resto la cuota 1; si el resto ya se pagó antes del sistema, queda pagado.
 */
async function SinCuotas({ pedido, cliente, moneda, precio, toneladas, terminos, volver, supabase }: {
  pedido: string; cliente: string; moneda: 'USD' | 'BOB'; precio: number; toneladas: number; terminos: string; volver: string;
  supabase: Awaited<ReturnType<typeof crearClienteServidor>>;
}) {
  const { data } = await supabase.rpc('cuotas_cxc', { p_cliente: cliente, p_pedido: null });
  const valor = Math.round(toneladas * precio * 100) / 100;
  const sueltos = leerCuotas(data).filter((q: CuotaCxc) => q.origen === 'saldo_inicial' && (!q.pedido_id || q.pedido_id === pedido) && q.moneda === moneda);
  const parciales = sueltos.filter((q) => q.monto < valor - 0.01);
  if (!parciales.length) {
    return (
      <section className="tarjeta">
        <p>El pedido aún no tiene cuotas. Genérelas desde la tarjeta «Pagos» del pedido o desde el aviso de Cobranzas.</p>
        {sueltos.length > 0 && <p className="ayuda">La factura de antes del sistema de este cliente vale lo mismo o más que el pedido: úsela con «Unir saldo inicial».</p>}
        <Link href={volver}>Volver al pedido</Link>
      </section>
    );
  }
  const hoy = hoyLaPaz();
  return (
    <section className="tarjeta cob-armar" aria-labelledby="titulo-armar">
      <h2 id="titulo-armar">Armar las cuotas con la factura de antes del sistema</h2>
      <p className="ayuda">
        El pedido vale {monto(valor, moneda)} ({toneladas.toLocaleString('es-BO')} t × {cifra(precio)}). La factura cubre solo una parte:
        queda como <strong>cuota 2</strong> con su vencimiento y sus pagos, y el resto pasa a la <strong>cuota 1</strong>. Así la deuda no se cuenta dos veces.
      </p>
      <FormularioAccion accion={armarCuotasConSaldo.bind(null, pedido)} boton="Armar las 2 cuotas" claseBoton="boton"
        confirmar="Se crean las 2 cuotas del pedido y la factura de antes del sistema queda unida a la cuota 2. ¿Continuar?">
        <fieldset className="cob-armar-paso">
          <legend>1 · Factura de antes del sistema (cuota 2)</legend>
          {parciales.map((q, i) => (
            <label key={q.id} className="cob-opcion">
              <input type="radio" name="saldo_id" value={q.id} defaultChecked={i === 0} required />
              <span>
                <strong>Factura {q.factura_numero} · {monto(q.monto, q.moneda)}</strong>
                <small>{[`${(q.monto / precio).toLocaleString('es-BO', { maximumFractionDigits: 3 })} t a ${cifra(precio)}`, TERMINOS[q.termino] ?? q.termino,
                  q.vence_el ? `vence ${formatoFecha(q.vence_el)}` : 'sin vencimiento', `resto del pedido: ${monto(valor - q.monto, moneda)}`].join(' · ')}</small>
              </span>
            </label>
          ))}
        </fieldset>
        <fieldset className="cob-armar-paso">
          <legend>2 · El resto del pedido (cuota 1)</legend>
          <div className="rejilla rejilla-3">
            <label>Término
              <select name="termino" defaultValue={TERMINO_DE[terminos] ?? 'otro'}>
                {Object.entries(TERMINOS).map(([k, v]) => <option key={k} value={k}>{v}</option>)}
              </select>
            </label>
            <label>N.º de factura<input name="factura_numero" maxLength={40} placeholder="Si ya se facturó (ej. 68)" /></label>
            <label>Fecha de la factura<input type="date" name="factura_fecha" max={hoy} /></label>
            <label>Vence el<input type="date" name="vence_el" /></label>
          </div>
          <label className="cob-check">
            <input type="checkbox" name="pagado_antes" value="si" />
            <span>El resto ya se pagó antes del sistema (queda como pagado y confirmado)</span>
          </label>
          <div className="rejilla rejilla-3">
            <label>Fecha del pago<input type="date" name="fecha_pago" max={hoy} /></label>
            <label className="span-2">De dónde sale el pago (si ya se pagó)<input name="referencia" maxLength={300} placeholder="Ej. factura 68, pagada el 10-dic según extracto Towerbank" /></label>
          </div>
          <p className="ayuda">Si marca «ya se pagó», escriba la fecha y de dónde sale (factura, extracto). Si no, la cuota 1 queda por cobrar.</p>
        </fieldset>
      </FormularioAccion>
    </section>
  );
}

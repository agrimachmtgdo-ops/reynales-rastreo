import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { ESTADOS, FORMAS_PAGO, leerYo, num } from '@/lib/erp';
import PestanasErp, { FaltaMigracion, Resultado, SinAcceso } from '../Pestanas';
import { Decidir } from '../Controles';
import SelectTercero from '../SelectTercero';
import { anularCompra, recibirCompra, registrarCompra } from '../acciones';

export const dynamic = 'force-dynamic';

type Compra = {
  id: string; numero: number; fecha: string; proveedor: string; area: string | null; solicitante: string | null; con_oc: boolean;
  moneda: 'BOB' | 'USD'; forma_pago: string; plazo_dias: number | null; con_factura: boolean; factura_numero: string | null;
  total: number; estado: string; registrado_por: string; motivo: string | null; pagado: number; puedo_aprobar: boolean;
};

const FILTROS = [['', 'Todas'], ['registrada', 'Por aprobar'], ['aprobada', 'Por recibir'], ['recibida', 'Recibidas'], ['anulada', 'Anuladas']] as const;

/** ERP › Compras de insumos y servicios: orden de compra cuando corresponde, firma en dos niveles y la deuda nace al recibir. */
export default async function PaginaCompras({ searchParams }: { searchParams: Promise<{ ok?: string; error?: string; estado?: string }> }) {
  const { ok, error, estado } = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: yoCrudo, error: eYo } = await supabase.rpc('erp_yo');
  if (eYo) return <FaltaMigracion titulo="Compras" />;
  const yo = leerYo(yoCrudo);
  if (!yo.acceso) return <SinAcceso titulo="Compras" />;
  const [{ data }, { data: ters }] = await Promise.all([
    supabase.rpc('erp_compras_lista', { p_estado: estado || null }),
    yo.registra ? supabase.rpc('erp_terceros', { p_buscar: null }) : Promise.resolve({ data: [] }),
  ]);
  const compras = (data ?? []) as Compra[];
  const hoy = new Date().toLocaleDateString('en-CA', { timeZone: 'America/La_Paz' });

  return (
    <div className="pagina-pedidos pagina-tesoreria">
      <div className="cabecera-pagina teso-cabecera">
        <div>
          <p className="teso-antetitulo">ERP · Compras</p>
          <h1>Insumos y servicios</h1>
          <p className="ayuda">Hasta Bs 20.000 aprueba el Jefe administrativo financiero; desde Bs 20.000, el Gerente General. Nadie aprueba lo que registró.
            La deuda con el proveedor nace cuando se confirma la recepción.</p>
        </div>
      </div>
      <PestanasErp activa="compras" />
      <Resultado ok={ok} error={error} />

      <div className="teso-filtros">
        <div className="segmento-estado">
          {FILTROS.map(([k, v]) => (
            <Link key={k} href={k ? `/erp/compras?estado=${k}` : '/erp/compras'} aria-current={(estado ?? '') === k ? 'page' : undefined}>{v}</Link>
          ))}
        </div>
      </div>

      <section className="tarjeta teso-tabla-tarjeta">
        {compras.length === 0 ? <p className="ayuda" style={{ padding: '16px 20px' }}>No hay compras con ese filtro.</p> : (
          <div className="tabla-desplazable">
            <table className="teso-tabla">
              <thead><tr><th>N°</th><th>Fecha</th><th>Proveedor</th><th>Condición</th><th className="num">Total</th><th className="num">Pagado</th><th>Estado</th><th></th></tr></thead>
              <tbody>
                {compras.map((c) => (
                  <tr key={c.id}>
                    <td><Link href={`/erp/compras/${c.id}`}><strong>{c.con_oc ? 'OC' : 'C'}-{c.numero}</strong></Link></td>
                    <td>{fechaCorta(c.fecha)}</td>
                    <td>{c.proveedor}<br /><span className="ayuda">{[c.area, c.solicitante].filter(Boolean).join(' · ') || `Registró ${c.registrado_por}`}</span></td>
                    <td>{FORMAS_PAGO[c.forma_pago] ?? c.forma_pago}{c.plazo_dias ? ` ${c.plazo_dias} días` : ''} · {c.con_factura ? `Factura${c.factura_numero ? ` ${c.factura_numero}` : ''}` : 'Sin factura'}</td>
                    <td className="num">{monto(num(c.total), c.moneda)}</td>
                    <td className="num">{num(c.pagado) > 0 ? monto(num(c.pagado), c.moneda) : '—'}</td>
                    <td><span className="teso-chip">{ESTADOS[c.estado] ?? c.estado}</span>{c.motivo ? <><br /><span className="ayuda">{c.motivo}</span></> : null}</td>
                    <td>
                      {c.estado === 'registrada' && c.puedo_aprobar && <Decidir clase="compra" id={c.id} volver="/erp/compras" />}
                      {c.estado === 'aprobada' && yo.registra && (
                        <form action={recibirCompra} className="erp-decidir">
                          <input type="hidden" name="id" value={c.id} /><input type="hidden" name="volver" value="/erp/compras" />
                          {c.con_factura && <input name="factura_numero" placeholder="N° de factura" defaultValue={c.factura_numero ?? ''} aria-label="Número de factura" maxLength={40} />}
                          <button className="boton boton-chico">Recibido</button>
                        </form>
                      )}
                      {num(c.pagado) === 0 && ((c.estado === 'registrada' && yo.registra) || (['aprobada', 'recibida'].includes(c.estado) && yo.paga)) && (
                        <form action={anularCompra} className="erp-decidir">
                          <input type="hidden" name="id" value={c.id} /><input type="hidden" name="volver" value="/erp/compras" />
                          <input name="motivo" placeholder="Motivo" required aria-label="Motivo de la anulación" maxLength={300} />
                          <button className="boton boton-chico peligro">Anular</button>
                        </form>
                      )}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </section>

      {yo.registra && (
        <section className="tarjeta">
          <h2>Registrar compra</h2>
          <form action={registrarCompra} className="formulario-pedido">
            <input type="hidden" name="volver" value="/erp/compras" />
            <fieldset><legend>Proveedor y condiciones</legend>
              <div className="rejilla">
                <SelectTercero terceros={(ters ?? []) as never[]} etiqueta="Proveedor" rol="proveedor" />
                <label>Fecha<input type="date" name="fecha" defaultValue={hoy} required /></label>
                <label>Área<input name="area" maxLength={80} /></label>
                <label>Solicitante<input name="solicitante" maxLength={80} /></label>
                <label>Moneda<select name="moneda"><option value="BOB">Bolivianos</option><option value="USD">Dólares</option></select></label>
                <label>Forma de pago<select name="forma_pago">{Object.entries(FORMAS_PAGO).map(([k, v]) => <option key={k} value={k}>{v}</option>)}</select></label>
                <label>Plazo (días, si es crédito)<input name="plazo_dias" type="number" min={0} max={365} /></label>
                <label>N° de factura (si ya la tiene)<input name="factura_numero" maxLength={40} /></label>
              </div>
              <div className="erp-checks">
                <label><input type="checkbox" name="con_oc" value="si" /> Con orden de compra</label>
                <label><input type="checkbox" name="con_factura" value="si" /> Con factura</label>
              </div>
            </fieldset>
            <fieldset><legend>Detalle</legend>
              <table className="teso-tabla erp-lineas">
                <thead><tr><th>Descripción</th><th>Cantidad</th><th>Unidad</th><th>Precio unitario</th></tr></thead>
                <tbody>
                  {Array.from({ length: 5 }, (_, i) => (
                    <tr key={i}>
                      <td><input name={`desc_${i}`} required={i === 0} maxLength={200} aria-label={`Descripción ${i + 1}`} /></td>
                      <td><input name={`cant_${i}`} inputMode="decimal" aria-label={`Cantidad ${i + 1}`} /></td>
                      <td><input name={`unid_${i}`} maxLength={20} aria-label={`Unidad ${i + 1}`} /></td>
                      <td><input name={`precio_${i}`} inputMode="decimal" aria-label={`Precio ${i + 1}`} /></td>
                    </tr>
                  ))}
                </tbody>
              </table>
              <label>Nota<input name="nota" maxLength={500} /></label>
            </fieldset>
            <button className="boton">Registrar compra</button>
          </form>
        </section>
      )}
    </div>
  );
}

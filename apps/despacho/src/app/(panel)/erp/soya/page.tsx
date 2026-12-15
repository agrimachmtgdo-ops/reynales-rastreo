import { crearClienteServidor } from '@/lib/supabase/server';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { ESTADOS, kilos, leerYo, num } from '@/lib/erp';
import PestanasErp, { FaltaMigracion, Resultado, SinAcceso } from '../Pestanas';
import { Decidir } from '../Controles';
import { proponerPrecio, registrarAjuste } from '../acciones';

export const dynamic = 'force-dynamic';

type Lote = {
  id: string; numero: number; tercero_id: string; proveedor: string; producto: string; estado: string; camiones: number; kilos: number;
  desde: string | null; hasta: string | null; moneda: 'BOB' | 'USD' | null; precio_t: number | null; monto: number | null;
  ajustes_pendientes: number; pagado: number; rau_copia: boolean; nota: string | null; precio_registrado_por: string | null;
  rechazo_motivo: string | null; puedo_aprobar: boolean;
};
type Camion = { recepcion_id: string; fecha: string; placa: string | null; guia: string | null; ticket: string | null; neto_kg: number; descuento_kg: number; kilos: number };
type Ajuste = { id: string; tipo: string; valor: number; monto: number; motivo: string; estado: string; registrado_por: string; registrado_en: string; rechazo_motivo: string | null; puedo_aprobar: boolean };

/** ERP › Soya por lote: los camiones cerrados en báscula entran solos; el precio se negocia por lote y lo aprueba el Gerente General. */
export default async function PaginaSoya({ searchParams }: { searchParams: Promise<{ ok?: string; error?: string; lote?: string }> }) {
  const { ok, error, lote: abierto } = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: yoCrudo, error: eYo } = await supabase.rpc('erp_yo');
  if (eYo) return <FaltaMigracion titulo="Soya por lote" />;
  const yo = leerYo(yoCrudo);
  if (!yo.acceso) return <SinAcceso titulo="Soya por lote" />;
  await supabase.rpc('erp_soya_sincronizar');
  const { data } = await supabase.rpc('erp_soya_lotes');
  const lotes = (data ?? []) as Lote[];
  const sel = lotes.find((l) => l.id === abierto);
  const [camiones, ajustes] = sel
    ? await Promise.all([supabase.rpc('erp_soya_lote_camiones', { p_lote: sel.id }), supabase.rpc('erp_soya_lote_ajustes', { p_lote: sel.id })])
    : [{ data: [] }, { data: [] }];

  return (
    <div className="pagina-pedidos pagina-tesoreria">
      <div className="cabecera-pagina teso-cabecera">
        <div>
          <p className="teso-antetitulo">ERP · Compras</p>
          <h1>Soya por lote</h1>
          <p className="ayuda">Cada camión de soya cerrado en báscula entra solo al lote abierto de su proveedor. Al registrar el precio, el lote se cierra;
            los camiones siguientes abren un lote nuevo. La deuda nace cuando el Gerente General aprueba el precio.</p>
        </div>
      </div>
      <PestanasErp activa="soya" />
      <Resultado ok={ok} error={error} />

      <section className="tarjeta teso-tabla-tarjeta">
        {lotes.length === 0 ? <p className="ayuda" style={{ padding: '16px 20px' }}>Todavía no hay soya recibida.</p> : (
          <div className="tabla-desplazable">
            <table className="teso-tabla">
              <thead><tr><th>Lote</th><th>Proveedor</th><th>Producto</th><th className="num">Camiones</th><th className="num">Kilos</th><th>Precio por tonelada</th><th className="num">Monto</th><th className="num">Pagado</th><th>Estado</th></tr></thead>
              <tbody>
                {lotes.map((l) => (
                  <tr key={l.id} aria-current={l.id === abierto ? 'true' : undefined}>
                    <td><a href={`/erp/soya?lote=${l.id}`}><strong>L-{l.numero}</strong></a></td>
                    <td>{l.proveedor}</td>
                    <td>{l.producto}</td>
                    <td className="num">{l.camiones}</td>
                    <td className="num">{kilos(num(l.kilos))}</td>
                    <td>{l.precio_t && l.moneda ? monto(num(l.precio_t), l.moneda) : '—'}</td>
                    <td className="num">{l.monto && l.moneda ? monto(num(l.monto), l.moneda) : '—'}</td>
                    <td className="num">{l.moneda && num(l.pagado) > 0 ? monto(num(l.pagado), l.moneda) : '—'}</td>
                    <td><span className="teso-chip">{ESTADOS[l.estado] ?? l.estado}</span>{l.ajustes_pendientes > 0 && <span className="teso-chip">Ajuste por aprobar</span>}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </section>

      {sel && (
        <section className="tarjeta">
          <h2>Lote L-{sel.numero} · {sel.proveedor} · {sel.producto}</h2>
          <p className="ayuda">{sel.camiones} camiones del {fechaCorta(sel.desde)} al {fechaCorta(sel.hasta)} · {kilos(num(sel.kilos))}
            {sel.rau_copia ? ' · Copia del RAU recibida' : ''}{sel.nota ? ` · ${sel.nota}` : ''}</p>
          {sel.rechazo_motivo && <div className="mensaje-error">Precio rechazado: {sel.rechazo_motivo}</div>}

          {sel.estado === 'en_precio' && (
            <div>
              <p>Precio propuesto por {sel.precio_registrado_por}: {sel.moneda && monto(num(sel.precio_t), sel.moneda)} por tonelada = <strong>{sel.moneda && monto(num(sel.monto), sel.moneda)}</strong>.</p>
              {sel.puedo_aprobar ? <Decidir clase="soya_precio" id={sel.id} volver="/erp/soya" /> : <p className="ayuda">Lo aprueba el Gerente General.</p>}
            </div>
          )}

          {(sel.estado === 'abierto') && yo.registra && (
            <form action={proponerPrecio} className="formulario-pedido">
              <input type="hidden" name="lote" value={sel.id} /><input type="hidden" name="volver" value="/erp/soya" />
              <fieldset><legend>Precio negociado del lote</legend>
                <div className="rejilla">
                  <label>Moneda<select name="moneda"><option value="BOB">Bolivianos</option><option value="USD">Dólares</option></select></label>
                  <label>Precio por tonelada<input name="precio" required inputMode="decimal" /></label>
                  <label>Nota<input name="nota" maxLength={300} /></label>
                </div>
                <label className="erp-check-suelto"><input type="checkbox" name="rau" value="si" /> Tengo la copia del RAU del productor</label>
                <p className="ayuda">Al registrar el precio el lote deja de recibir camiones. Sin factura: respaldan la boleta de pesaje y el RAU.</p>
                <button className="boton">Registrar precio</button>
              </fieldset>
            </form>
          )}

          {sel.estado === 'aprobado' && yo.registra && (
            <form action={registrarAjuste} className="formulario-pedido">
              <input type="hidden" name="lote" value={sel.id} /><input type="hidden" name="volver" value="/erp/soya" />
              <fieldset><legend>Ajuste del lote (lo aprueba el Gerente General)</legend>
                <div className="rejilla">
                  <label>Qué cambia<select name="tipo"><option value="precio">Nuevo precio por tonelada</option><option value="kilos">Kilos (+ o −)</option></select></label>
                  <label>Valor<input name="valor" required inputMode="decimal" /></label>
                  <label>Motivo<input name="motivo" required maxLength={300} /></label>
                </div>
                <button className="boton secundario">Registrar ajuste</button>
              </fieldset>
            </form>
          )}

          {((ajustes.data ?? []) as Ajuste[]).length > 0 && (
            <>
              <h3>Ajustes</h3>
              <ul className="erp-lista">
                {((ajustes.data ?? []) as Ajuste[]).map((a) => (
                  <li key={a.id}>
                    <span>{fechaCorta(a.registrado_en)} · {a.tipo === 'precio' ? `Precio ${num(a.valor)} por t` : `Kilos ${num(a.valor) > 0 ? '+' : ''}${num(a.valor)}`}
                      {' '}= {sel.moneda && monto(num(a.monto), sel.moneda)} · {a.motivo} · <span className="teso-chip">{ESTADOS[a.estado] ?? a.estado}</span>
                      {a.rechazo_motivo ? ` · ${a.rechazo_motivo}` : ''}</span>
                    {a.estado === 'propuesto' && a.puedo_aprobar && <Decidir clase="soya_ajuste" id={a.id} volver="/erp/soya" />}
                  </li>
                ))}
              </ul>
            </>
          )}

          <h3>Camiones</h3>
          <div className="tabla-desplazable">
            <table className="teso-tabla">
              <thead><tr><th>Fecha</th><th>Placa</th><th>Guía</th><th>Boleta</th><th className="num">Neto</th><th className="num">Descuento</th><th className="num">Kilos a pagar</th></tr></thead>
              <tbody>
                {((camiones.data ?? []) as Camion[]).map((c) => (
                  <tr key={c.recepcion_id}>
                    <td>{fechaCorta(c.fecha)}</td><td>{c.placa ?? '—'}</td><td>{c.guia ?? '—'}</td><td>{c.ticket ?? '—'}</td>
                    <td className="num">{kilos(num(c.neto_kg))}</td><td className="num">{kilos(num(c.descuento_kg))}</td><td className="num">{kilos(num(c.kilos))}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </section>
      )}
    </div>
  );
}

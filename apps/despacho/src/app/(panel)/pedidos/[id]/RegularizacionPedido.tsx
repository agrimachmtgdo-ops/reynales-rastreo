import FormularioAccion from '@/componentes/FormularioAccion';
import ArchivoErp from '@/app/(panel)/erp/ArchivoErp';
import { esFuncionFaltante, mensajeLectura } from '@/lib/errores';
import { crearClienteServidor } from '@/lib/supabase/server';
import { formatoFecha } from '@/lib/pedidos';
import { formatoHora } from '@/lib/tipos';
import { codigoRegularizacion, efectos, ESTADO_REGULARIZACION, type VistaRegularizacion } from '@/lib/regularizacion';
import { anularRegularizacion, decidirRegularizacion, proponerRegularizacion } from '../acciones';

const kg = (n: number) => `${Number(n).toLocaleString('es-BO')} kg`;

/** Reconoce hechos anteriores al sistema (entrega, venta local, cobro, factura) sin repetirlos. Administración propone, Gerencia General decide. */
export default async function RegularizacionPedido({ pedido, codigo, vigente }: { pedido: string; codigo: string; vigente: boolean }) {
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('reg_pedido_ver', { p_pedido: pedido });
  if (error) {
    if (esFuncionFaltante(error) || error.code === '42501') return null;
    return <section className="tarjeta"><h2>Regularización histórica</h2><p className="mensaje-error">{mensajeLectura('la regularización del pedido', error)}</p></section>;
  }
  const v = data as VistaRegularizacion | null;
  if (!v || (!vigente && v.historial.length === 0)) return null;
  const viva = v.historial.find((r) => r.estado === 'propuesta' || r.estado === 'aplicada');
  const despachados = v.envios.filter((e) => e.camiones > 0);
  return (
    <section className="tarjeta" id="regularizacion" aria-labelledby="titulo-reg">
      <h2 id="titulo-reg">Regularización histórica</h2>
      {v.historial.map((r) => (
        <article key={r.id} className="reg-ficha">
          <div className="reg-cabeza"><strong>{codigoRegularizacion(r.numero)}</strong><span className={`reg-estado ${r.estado}`}>{ESTADO_REGULARIZACION[r.estado]}</span></div>
          <p>{r.motivo}</p>
          <ul>{efectos(r).map((t) => <li key={t}>{t}</li>)}</ul>
          {r.diferencia_motivo && <p className="ayuda">Sobre la diferencia: {r.diferencia_motivo}</p>}
          <p className="ayuda">
            Respaldo: {r.respaldo}{r.archivo && <> · <a href={`/pedidos/${pedido}/regularizacion/${r.id}`} target="_blank" rel="noopener noreferrer">Ver archivo</a></>}
            {r.entrega_fecha && ` · Entrega del ${formatoFecha(r.entrega_fecha)}`}{r.cobro_fecha && ` · Cobro del ${formatoFecha(r.cobro_fecha)}, ${r.cobro_cuenta}${r.cobro_operacion ? `, operación ${r.cobro_operacion}` : ''}`}
          </p>
          <p className="ayuda">
            Propuso {r.propuso ?? '—'} el {formatoHora(r.propuesto_en)}
            {r.decidido_en && ` · ${r.estado === 'rechazada' ? 'Rechazó' : 'Aplicó'} ${r.decidio ?? '—'} el ${formatoHora(r.decidido_en)}${r.decision_nota ? `: ${r.decision_nota}` : ''}`}
            {r.anulado_en && ` · Anuló ${r.anulo ?? '—'} el ${formatoHora(r.anulado_en)}: ${r.anulado_motivo}`}
          </p>
          {r.estado === 'propuesta' && !v.puede_decidir && <p className="aviso-cotizado">Falta que Gerencia General la aplique o la rechace. Mientras tanto, nada cambia en el pedido.</p>}
          {r.estado === 'propuesta' && v.puede_decidir && (
            <div className="botones">
              <FormularioAccion accion={decidirRegularizacion.bind(null, pedido, r.id, true)} boton="Aplicar regularización"
                confirmar={{ titulo: `¿Aplicar ${codigoRegularizacion(r.numero)} al pedido ${codigo}?`, texto: `${efectos(r).join(' ')} Se puede anular después.`, accion: 'Aplicar' }}><span hidden /></FormularioAccion>
              <FormularioAccion accion={decidirRegularizacion.bind(null, pedido, r.id, false)} boton="Rechazar" claseBoton="boton secundario"
                confirmar={{ titulo: `¿Rechazar ${codigoRegularizacion(r.numero)}?`, texto: 'El pedido queda como está.', accion: 'Rechazar', motivo: { minimo: 5, maximo: 300 } }}><span hidden /></FormularioAccion>
            </div>
          )}
          {r.estado === 'aplicada' && v.puede_decidir && vigente && (
            <details className="reg-anular"><summary>Anular esta regularización</summary>
              <FormularioAccion accion={anularRegularizacion.bind(null, pedido, r.id)} boton="Anular regularización" claseBoton="boton secundario">
                <label>Motivo<input name="motivo" required minLength={5} maxLength={300} autoComplete="off" /></label>
                <p className="ayuda">El pedido vuelve a como estaba y el cobro reconocido se anula. El historial se conserva.</p>
              </FormularioAccion>
            </details>
          )}
        </article>
      ))}
      {!viva && vigente && (
        <details className="reg-nueva">
          <summary>Reconocer hechos anteriores al sistema</summary>
          <p className="ayuda">Solo para lo que ya ocurrió y tiene respaldo. No crea camiones, ventas ni facturas, y no mueve existencias ni bancos. Gerencia General lo aplica.</p>
          <FormularioAccion accion={proponerRegularizacion.bind(null, pedido)} boton="Enviar a Gerencia" clase="reg-formulario">
            {despachados.length > 0 && (
              <fieldset>
                <legend>Entrega</legend>
                <label className="casilla"><input type="checkbox" name="entrega" value="si" /> El cliente ya recibió {despachados.map((e) => `el envío ${e.numero} (${e.camiones} ${e.camiones === 1 ? 'camión' : 'camiones'}, ${kg(e.kg)})`).join(' y ')}</label>
                <label>Fecha de la última entrega<input type="date" name="entrega_fecha" /></label>
              </fieldset>
            )}
            {v.notas.length > 0 && (
              <fieldset>
                <legend>Venta local que cubre el pedido</legend>
                {v.notas.map((n) => <label key={n.id} className="casilla"><input type="checkbox" name="nota" value={n.id} /> {n.codigo} · {formatoFecha(n.fecha)} · {kg(n.kg)}</label>)}
              </fieldset>
            )}
            {v.cuotas.some((c) => c.saldo > 0) && (
              <fieldset>
                <legend>Cobro anterior</legend>
                <p className="ayuda">Debe hoy: {v.cuotas.map((c) => `${c.moneda === 'USD' ? 'USD' : 'Bs'} ${Number(c.saldo).toLocaleString('es-BO', { minimumFractionDigits: 2 })}`).join(' y ')}.</p>
                <label>Importe cobrado<input name="cobro_monto" inputMode="decimal" autoComplete="off" /></label>
                <label>Moneda<select name="cobro_moneda" defaultValue="">
                  <option value="">Elija</option>{v.cuotas.map((c) => <option key={c.moneda} value={c.moneda}>{c.moneda === 'USD' ? 'Dólares (USD)' : 'Bolivianos (Bs)'}</option>)}</select></label>
                <label>Fecha del depósito<input type="date" name="cobro_fecha" /></label>
                <label>Banco y cuenta que lo recibió<input name="cobro_cuenta" maxLength={80} autoComplete="off" /></label>
                <label>N.º de operación<input name="cobro_operacion" maxLength={40} autoComplete="off" /></label>
              </fieldset>
            )}
            {despachados.length > 0 && (
              <fieldset>
                <legend>Factura emitida antes del sistema</legend>
                <label>Número<input name="factura_numero" maxLength={40} autoComplete="off" /></label>
                <label>Fecha<input type="date" name="factura_fecha" /></label>
              </fieldset>
            )}
            <fieldset>
              <legend>Respaldo</legend>
              <label>Motivo<textarea name="motivo" required minLength={10} maxLength={500} rows={2} /></label>
              <label>Documentos que lo prueban<input name="respaldo" required minLength={5} maxLength={300} placeholder="Ej. guías, acta de recepción, extracto" autoComplete="off" /></label>
              <label>Explicación si los kilos no coinciden<input name="diferencia_motivo" maxLength={300} autoComplete="off" /></label>
              <ArchivoErp carpeta="regularizaciones" nombre="archivo" etiqueta="Foto o PDF del respaldo" ayuda="Obligatorio si reconoce un cobro." />
            </fieldset>
          </FormularioAccion>
        </details>
      )}
    </section>
  );
}

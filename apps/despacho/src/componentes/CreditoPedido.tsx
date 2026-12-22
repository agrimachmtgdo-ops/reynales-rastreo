import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { esFuncionFaltante, mensajeLectura } from '@/lib/errores';
import { monto } from '@/lib/cobranzas';
import { leerControl } from '@/lib/creditoCobranza';
import FormularioAccion from '@/componentes/FormularioAccion';
import { resolverCredito, solicitarCredito } from '@/app/(panel)/cobranzas/gestion/acciones';

/**
 * ERP E4b · Límite de crédito en la ficha de un pedido en borrador (diseño «Ventas - E4 gestión de cobranza y límite de crédito»).
 * Si pasa el límite, se puede guardar pero no confirmar hasta que gerencia lo apruebe o se cambie a anticipado.
 */
export default async function CreditoPedido({ pedido, cliente }: { pedido: string; cliente: string }) {
  const supabase = await crearClienteServidor();
  const [{ data: ve, error: eVe }, { data, error }, { data: permisos }] = await Promise.all([
    supabase.rpc('ve_cobranzas', { p_cliente: cliente }),
    supabase.rpc('control_credito_pedido', { p_pedido: pedido }),
    consultarPermisos(supabase),
  ]);
  // Un corte no es «cabe en el límite»: se dice que no se pudo revisar.
  const falla = [eVe, error].find((e) => e && !esFuncionFaltante(e) && e.code !== '42501');
  if (falla) return <section className="tarjeta credito-pedido credito-pasa"><h2>Límite de crédito</h2><p className="mensaje-error">{mensajeLectura('el límite de crédito', falla)} No confirme el pedido a crédito hasta revisarlo.</p></section>;
  if (!ve || error) return null;
  const c = leerControl(data);
  if (!c || !c.aplica || !c.moneda) return null;
  const m = c.moneda;
  const sol = c.aprobacion?.estado === 'solicitada' ? c.aprobacion : null;
  return (
    <section className={`tarjeta credito-pedido${c.pasa && !c.aprobado ? ' credito-pasa' : ''}`} aria-labelledby="titulo-credito">
      <h2 id="titulo-credito">Límite de crédito · {m === 'USD' ? 'USD' : 'Bs'}</h2>
      <dl className="credito-cuentas">
        <div><dt>Límite autorizado</dt><dd>{c.limite == null ? 'Sin límite' : monto(c.limite, m)}</dd></div>
        <div><dt>− Deuda (facturado sin pagar)</dt><dd>{monto(c.deuda ?? 0, m)}</dd></div>
        <div><dt>− Pedidos a crédito sin facturar</dt><dd>{monto(c.por_facturar ?? 0, m)}</dd></div>
        <div className="credito-libre"><dt>Crédito libre</dt><dd>{c.libre == null ? '—' : monto(c.libre, m)}</dd></div>
        <div><dt>Este pedido a crédito</dt><dd>{monto(c.monto_pedido ?? 0, m)}</dd></div>
      </dl>
      {!c.pasa && <p className="mensaje-ok">Cabe en el límite: se puede confirmar.</p>}
      {c.pasa && c.aprobado && <p className="mensaje-ok">Pasa el límite, pero gerencia lo aprobó: se puede confirmar.</p>}
      {c.pasa && !c.aprobado && (
        <div className="credito-aviso" role="status">
          <strong>{c.sin_limite ? `El cliente no tiene límite de crédito en ${m === 'USD' ? 'USD' : 'Bs'}.` : `Pasa el límite en ${monto(c.exceso ?? 0, m)}.`}</strong>{' '}
          Se puede guardar, pero no se confirma hasta que gerencia lo apruebe o se cambie a anticipado.
        </div>
      )}
      {c.pasa && !c.aprobado && c.aprobacion?.estado === 'rechazada' && (
        <p className="mensaje-error">Gerencia rechazó la solicitud anterior{c.aprobacion.nota ? `: ${c.aprobacion.nota}` : ''}.</p>
      )}
      {c.pasa && !c.aprobado && sol && (
        <p className="ayuda">Solicitud enviada a gerencia: «{sol.motivo}». Esperando respuesta.</p>
      )}
      {c.pasa && !c.aprobado && sol && permisos.apruebaCobranzas && (
        <div className="botones">
          <FormularioAccion accion={resolverCredito.bind(null, sol.id, true)} boton="Aprobar crédito" claseBoton="boton boton-chico"
            confirmar={`¿Aprobar este pedido a crédito? Pasa el límite del cliente${c.sin_limite ? '' : ` en ${monto(c.exceso ?? 0, m)}`}; deuda actual ${monto(c.deuda ?? 0, m)}.`}>
            <input type="hidden" name="nota" value="" />
          </FormularioAccion>
          <FormularioAccion accion={resolverCredito.bind(null, sol.id, false)} boton="Rechazar" claseBoton="boton boton-chico secundario" campoMotivo="nota"
            confirmar={{ titulo: '¿Rechazar el crédito de este pedido?', texto: 'El pedido sigue en borrador; puede cambiarse a anticipado.', accion: 'Sí, rechazar', motivo: { etiqueta: 'Motivo', minimo: 5 } }}>
            <span />
          </FormularioAccion>
        </div>
      )}
      {c.pasa && !c.aprobado && !sol && (
        <details className="ven-plegable">
          <summary>Pedir aprobación a gerencia</summary>
          <FormularioAccion accion={solicitarCredito.bind(null, pedido)} boton="Enviar solicitud" clase="ven-form">
            <label>¿Por qué conviene darle crédito? (al menos 10 letras)<textarea name="motivo" rows={2} maxLength={500} required /></label>
          </FormularioAccion>
        </details>
      )}
      <p className="ayuda">Cliente sin límite cargado = solo anticipado o con aprobación de gerencia. Solo lo confirmado en banco descuenta la deuda.</p>
    </section>
  );
}

import { mensajeLectura } from '@/lib/errores';
import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { crearClienteServidor, hayLecturasFallidas } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyLaPaz } from '@/lib/cotizaciones';
import { formatoFecha } from '@/lib/pedidos';
import { cifra, monto, type Moneda } from '@/lib/cobranzas';
import {
  antiguedadPorCliente, estadoGestion, leerAntiguedad, leerCredito, MEDIOS_GESTION, TIPOS_GESTION, totalesAntiguedad, TRAMOS,
  type AntiguedadCliente, type Gestion,
} from '@/lib/creditoCobranza';
import FormularioAccion from '@/componentes/FormularioAccion';
import { cerrarGestion, guardarLimite, registrarGestion, resolverCredito } from './acciones';

export const dynamic = 'force-dynamic';

interface PorAprobar {
  id: string; pedido_id: string; codigo: string; cliente_id: string; cliente: string; moneda: Moneda; monto_pedido: number;
  limite: number | null; deuda: number; por_facturar: number; exceso: number; motivo: string | null; solicitado_en: string; terminos_pago: string | null;
}

const fechaValida = (v: string | undefined) => (v && /^\d{4}-\d{2}-\d{2}$/.test(v) ? v : null);
const NOMBRE_MEDIO = Object.fromEntries(MEDIOS_GESTION.map((m) => [m.id, m.nombre])) as Record<string, string>;

/** ERP E4b (diseño «Ventas - E4 gestión de cobranza y límite de crédito»): antigüedad, seguimiento y límite de crédito. */
export default async function PaginaGestionCobranza({ searchParams }: { searchParams: Promise<Record<string, string | undefined>> }) {
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.veCobranzas) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Gestión de cobranza</h1><p>La ven administración, gerencia, tesorería y comercial (de sus clientes).</p><Link href="/">Volver al tablero</Link></section></>;
  }
  const hoy = hoyLaPaz();
  const fecha = fechaValida(sp.fecha) && sp.fecha! <= hoy ? sp.fecha! : hoy;
  const [{ data: cli }, { data: ant, error }, { data: pa }, { data: com }] = await Promise.all([
    supabase.from('clientes').select('id, razon_social, comercial_id').order('razon_social'),
    supabase.rpc('cxc_antiguedad', { p_fecha: fecha, p_cliente: null }),
    supabase.rpc('creditos_por_aprobar'),
    supabase.rpc('comerciales'),
  ]);
  if (error) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Gestión de cobranza</h1><div className="mensaje-error">{mensajeLectura('esta información', error)}</div></section></>;
  }
  const clientes = (cli ?? []) as { id: string; razon_social: string; comercial_id: string | null }[];
  const cliente = sp.cliente && clientes.some((c) => c.id === sp.cliente) ? clientes.find((c) => c.id === sp.cliente)! : null;
  const comerciales = new Map(((com ?? []) as { id: string; nombre: string }[]).map((c) => [c.id, c.nombre]));
  const filas = antiguedadPorCliente(leerAntiguedad(ant)).filter((a) => !cliente || a.cliente_id === cliente.id);
  const porAprobar = ((pa ?? []) as PorAprobar[]).filter((x) => !cliente || x.cliente_id === cliente.id);
  const url = (extra: Record<string, string | null>) => {
    const q = new URLSearchParams();
    const todo = { cliente: cliente?.id ?? null, fecha: fecha === hoy ? null : fecha, ...extra };
    for (const [k, v] of Object.entries(todo)) if (v) q.set(k, v);
    const s = q.toString();
    return `/cobranzas/gestion${s ? `?${s}` : ''}`;
  };

  // Datos del cliente elegido: crédito y gestiones.
  const [{ data: cr }, { data: ge }] = cliente
    ? await Promise.all([
        supabase.rpc('credito_cliente', { p_cliente: cliente.id }),
        supabase.from('cxc_gestiones').select('*').eq('cliente_id', cliente.id).order('fecha', { ascending: false }).order('registrado_en', { ascending: false }).limit(50),
      ])
    : await Promise.all([
        Promise.resolve({ data: null }),
        supabase.from('cxc_gestiones').select('*').eq('estado', 'abierta').order('fecha', { ascending: false }).limit(100),
      ]);
  const credito = leerCredito(cr);
  if (cliente && !credito.some((c) => c.moneda === 'USD')) credito.unshift({ moneda: 'USD', limite: null, nota: null, actualizado_en: null, deuda: 0, por_facturar: 0, libre: null });
  const gestiones = ((ge ?? []) as Gestion[]).map((g) => ({ ...g, promesa_monto: g.promesa_monto == null ? null : Number(g.promesa_monto) }));
  const atrasadas = cliente ? [] : gestiones.filter((g) => ['rojo', 'ambar'].includes(estadoGestion(g, hoy).tono) && estadoGestion(g, hoy).texto !== 'Abierta');
  const nombreCliente = new Map(clientes.map((c) => [c.id, c.razon_social]));
  const puedeAnotar = permisos.gestionaCobranzas || permisos.esComercial;

  return (
    <>
    <AvisoLectura />
    <div className="pagina-pedidos pagina-cobranzas pagina-ventas">
      <div className="cabecera-pagina cob-cabecera">
        <div>
          <p className="migas">Cobranzas · Gestión{cliente ? ` · ${cliente.razon_social}` : ''}</p>
          <h1>{cliente ? '¿Cuánto debe, desde cuándo y qué hacemos?' : 'Gestión de cobranza'}</h1>
          <p className="ayuda">Antigüedad de la deuda, límite de crédito y seguimiento. Un mensaje del cliente nunca confirma un pago: solo el banco.</p>
        </div>
        <div className="botones">
          {cliente && <Link className="boton secundario" href={`/cobranzas?cliente=${cliente.id}`}>Estado de cuenta</Link>}
          <Link className="boton secundario" href="/cobranzas">Volver a Cobranzas</Link>
        </div>
      </div>
      <p className="mensaje-aviso" role="status">Este límite lo revisa la confirmación del pedido. La salida del camión y la venta local revisan el de Cuentas por cobrar, Crédito.</p>

      <form className="ven-filtros" method="get" action="/cobranzas/gestion">
        <label>Cliente
          <select name="cliente" defaultValue={cliente?.id ?? ''}>
            <option value="">Todos los clientes</option>
            {clientes.map((c) => <option key={c.id} value={c.id}>{c.razon_social}</option>)}
          </select>
        </label>
        <label>Antigüedad al<input type="date" name="fecha" defaultValue={fecha} max={hoy} /></label>
        <button className="boton secundario" type="submit">Ver</button>
      </form>

      {porAprobar.length > 0 && (
        <section className="tarjeta ven-por-aprobar" aria-labelledby="titulo-credito-pend">
          <h2 id="titulo-credito-pend">Pedidos a crédito por aprobar ({porAprobar.length})</h2>
          {!permisos.apruebaCobranzas && <p className="ayuda">Los aprueba gerencia.</p>}
          <ul>
            {porAprobar.map((x) => (
              <li key={x.id}>
                <div>
                  <strong><Link href={`/pedidos/${x.pedido_id}`}>{x.codigo}</Link> · {x.cliente} · {monto(Number(x.monto_pedido), x.moneda)} a crédito</strong>
                  <small>{x.limite == null ? 'Sin límite' : `Límite ${monto(Number(x.limite), x.moneda)}`} · deuda {monto(Number(x.deuda), x.moneda)} · sin facturar {monto(Number(x.por_facturar), x.moneda)} · pasa en {monto(Number(x.exceso), x.moneda)}</small>
                  {x.motivo && <small>«{x.motivo}»</small>}
                </div>
                {permisos.apruebaCobranzas && (
                  <div className="botones">
                    <FormularioAccion accion={resolverCredito.bind(null, x.id, true)} boton="Aprobar" claseBoton="boton boton-chico"
                      confirmar={`¿Aprobar ${x.codigo} a crédito? Pasa el límite de ${x.cliente} en ${monto(Number(x.exceso), x.moneda)}.`}>
                      <input type="hidden" name="nota" value="" />
                    </FormularioAccion>
                    <FormularioAccion accion={resolverCredito.bind(null, x.id, false)} boton="Rechazar" claseBoton="boton boton-chico secundario" campoMotivo="nota"
                      confirmar={{ titulo: `¿Rechazar el crédito de ${x.codigo}?`, texto: 'El pedido sigue en borrador; puede cambiarse a anticipado.', accion: 'Sí, rechazar', motivo: { etiqueta: 'Motivo', minimo: 5 } }}>
                      <span />
                    </FormularioAccion>
                  </div>
                )}
              </li>
            ))}
          </ul>
        </section>
      )}

      {cliente ? (
        filas.length ? filas.map((a) => <TarjetaAntiguedad key={a.moneda} a={a} fecha={fecha} />) : (
          <section className="tarjeta"><h2>Antigüedad al {formatoFecha(fecha)}</h2><p className="ayuda">No debe nada exigible a esa fecha.</p></section>
        )
      ) : (
        <section className="tarjeta">
          <h2>Antigüedad de la deuda al {formatoFecha(fecha)}</h2>
          <p className="ayuda">Solo lo exigible (facturado, anticipos y saldos iniciales) y lo confirmado en banco a esa fecha. Separado por moneda.</p>
          {!filas.length ? <p className="ayuda">Nadie debe nada exigible a esa fecha.</p> : (
            <div className="tabla-envoltorio">
              <table className="tabla ven-tabla gc-antiguedad">
                <thead><tr><th>Cliente</th><th>Mon.</th>{TRAMOS.map((t) => <th key={t.id} className="num">{t.nombre}</th>)}<th className="num">Total</th></tr></thead>
                <tbody>
                  {filas.map((a) => (
                    <tr key={`${a.cliente_id}-${a.moneda}`}>
                      <td><Link href={url({ cliente: a.cliente_id })}>{a.cliente}</Link></td><td>{a.moneda === 'USD' ? 'USD' : 'Bs'}</td>
                      {TRAMOS.map((t) => <td key={t.id} className={`num${t.alerta && a.tramos[t.id] > 0 ? ' gc-vencido' : ''}`}>{a.tramos[t.id] ? cifra(a.tramos[t.id], 0) : '—'}</td>)}
                      <td className="num"><strong>{cifra(a.total, 0)}</strong></td>
                    </tr>
                  ))}
                  {totalesAntiguedad(filas).map((a) => (
                    <tr key={`t-${a.moneda}`} className="gc-total">
                      <td>Total</td><td>{a.moneda === 'USD' ? 'USD' : 'Bs'}</td>
                      {TRAMOS.map((t) => <td key={t.id} className="num">{a.tramos[t.id] ? cifra(a.tramos[t.id], 0) : '—'}</td>)}
                      <td className="num">{cifra(a.total, 0)}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
        </section>
      )}

      {!cliente && (
        <section className="tarjeta">
          <h2>Promesas y acciones atrasadas ({atrasadas.length})</h2>
          {!atrasadas.length ? <p className="ayuda">{hayLecturasFallidas() ? 'No se pudo comprobar.' : 'No hay promesas vencidas ni acciones atrasadas.'}</p> : (
            <ul className="gc-lista">
              {atrasadas.map((g) => <FilaGestion key={g.id} g={g} hoy={hoy} cliente={nombreCliente.get(g.cliente_id)} puede={puedeAnotar} />)}
            </ul>
          )}
        </section>
      )}

      {cliente && (
        <div className="gc-rejilla">
          <section className="tarjeta">
            <h2>Seguimiento de cobranza</h2>
            <p className="ayuda">Responsable: {cliente.comercial_id ? comerciales.get(cliente.comercial_id) ?? 'comercial del cliente' : 'sin comercial (administración y gerencia)'}</p>
            {puedeAnotar && (
              <details className="ven-plegable">
                <summary>+ Anotar gestión</summary>
                <FormularioAccion accion={registrarGestion.bind(null, cliente.id)} boton="Guardar gestión" clase="ven-form">
                  <div className="ven-form-fila">
                    <label>Tipo<select name="tipo" defaultValue="contacto"><option value="contacto">Contacto</option><option value="promesa">Promesa de pago</option><option value="disputa">Disputa o reclamo</option></select></label>
                    <label>Medio<select name="medio" defaultValue="llamada">{MEDIOS_GESTION.map((m) => <option key={m.id} value={m.id}>{m.nombre}</option>)}</select></label>
                    <label>Fecha<input type="date" name="fecha" defaultValue={hoy} max={hoy} /></label>
                  </div>
                  <label>¿Qué pasó?<textarea name="detalle" rows={2} maxLength={500} required /></label>
                  <fieldset className="ven-elegir">
                    <legend>Solo si es promesa de pago</legend>
                    <div className="ven-form-fila">
                      <label>Monto<input name="promesa_monto" inputMode="decimal" /></label>
                      <label>Moneda<select name="promesa_moneda" defaultValue="USD"><option value="USD">USD</option><option value="BOB">Bs</option></select></label>
                      <label>Paga el<input type="date" name="promesa_fecha" min={hoy} /></label>
                    </div>
                  </fieldset>
                  <div className="ven-form-fila">
                    <label>Próxima acción (opcional)<input name="proxima_accion" maxLength={200} placeholder="Ej. llamar al jefe de compras" /></label>
                    <label>Para el<input type="date" name="proxima_fecha" /></label>
                  </div>
                </FormularioAccion>
              </details>
            )}
            {!gestiones.length ? <p className="ayuda">Aún no hay gestiones anotadas.</p> : (
              <ul className="gc-lista">
                {gestiones.map((g) => <FilaGestion key={g.id} g={g} hoy={hoy} puede={puedeAnotar} />)}
              </ul>
            )}
          </section>
          <div className="gc-lateral">
            {credito.map((c) => (
              <section className="tarjeta" key={c.moneda}>
                <h2>Límite de crédito · {c.moneda === 'USD' ? 'USD' : 'Bs'}</h2>
                <p className="ayuda">Lo fija gerencia por cliente y moneda.</p>
                <dl className="credito-cuentas">
                  <div><dt>Límite autorizado</dt><dd>{c.limite == null ? 'Sin límite' : monto(c.limite, c.moneda)}</dd></div>
                  <div><dt>− Deuda (facturado sin pagar)</dt><dd>{monto(c.deuda, c.moneda)}</dd></div>
                  <div><dt>− Pedidos a crédito sin facturar</dt><dd>{monto(c.por_facturar, c.moneda)}</dd></div>
                  <div className="credito-libre"><dt>Crédito libre</dt><dd className={c.libre != null && c.libre < 0 ? 'gc-negativo' : undefined}>{c.libre == null ? '—' : monto(c.libre, c.moneda)}</dd></div>
                </dl>
                {c.nota && <p className="ayuda">{c.nota}</p>}
                {permisos.apruebaCobranzas && (
                  <details className="ven-plegable">
                    <summary>{c.limite == null ? 'Fijar límite' : 'Cambiar límite'}</summary>
                    <FormularioAccion accion={guardarLimite.bind(null, cliente.id, c.moneda)} boton="Guardar límite" clase="ven-form">
                      <label>Límite ({c.moneda === 'USD' ? 'US$' : 'Bs'}; vacío = sin crédito)<input name="limite" inputMode="decimal" defaultValue={c.limite == null ? '' : cifra(c.limite)} /></label>
                      <label>Nota (opcional)<input name="nota" maxLength={300} defaultValue={c.nota ?? ''} /></label>
                    </FormularioAccion>
                  </details>
                )}
                <p className="ayuda">Cliente sin límite cargado = solo anticipado o con aprobación de gerencia.</p>
              </section>
            ))}
            {permisos.apruebaCobranzas && !credito.some((c) => c.moneda === 'BOB') && (
              <section className="tarjeta">
                <h2>Límite en bolivianos</h2>
                <FormularioAccion accion={guardarLimite.bind(null, cliente.id, 'BOB')} boton="Fijar límite en Bs" clase="ven-form">
                  <label>Límite (Bs)<input name="limite" inputMode="decimal" required /></label>
                  <label>Nota (opcional)<input name="nota" maxLength={300} /></label>
                </FormularioAccion>
              </section>
            )}
          </div>
        </div>
      )}
    </div>
    </>
  );
}

function TarjetaAntiguedad({ a, fecha }: { a: AntiguedadCliente; fecha: string }) {
  return (
    <section className="tarjeta">
      <h2>Antigüedad de lo que debe · {a.moneda === 'USD' ? 'USD' : 'Bs'} · al {formatoFecha(fecha)}</h2>
      <div className="gc-tramos">
        {TRAMOS.map((t) => (
          <div key={t.id} className={`gc-tramo${t.alerta && a.tramos[t.id] > 0 ? ' gc-tramo-alerta' : ''}`}>
            <span>{t.nombre}</span><strong>{cifra(a.tramos[t.id], 0)}</strong>
          </div>
        ))}
      </div>
      <p className="ayuda">Total {monto(a.total, a.moneda)} · vencido {monto(a.vencido, a.moneda)}. Se puede ver a cualquier fecha pasada; las cuotas sin fecha de vencimiento van en «Sin fecha».</p>
    </section>
  );
}

function FilaGestion({ g, hoy, cliente, puede }: { g: Gestion; hoy: string; cliente?: string; puede: boolean }) {
  const e = estadoGestion(g, hoy);
  return (
    <li className={`gc-gestion gc-${g.tipo}`}>
      <span className={`ven-estado ven-${g.tipo === 'disputa' ? 'rojo' : g.tipo === 'promesa' ? 'ambar' : 'gris'}`}>{TIPOS_GESTION[g.tipo]}</span>
      <div>
        <strong>{g.tipo === 'promesa' && g.promesa_monto != null && g.promesa_moneda ? `Paga ${monto(g.promesa_monto, g.promesa_moneda)} el ${formatoFecha(g.promesa_fecha ?? '')}` : g.detalle}</strong>
        <small>{cliente ? `${cliente} · ` : ''}{formatoFecha(g.fecha)} · {NOMBRE_MEDIO[g.medio] ?? g.medio}{g.tipo === 'promesa' ? ` · «${g.detalle}»` : ''}{g.cierre_nota ? ` · ${g.cierre_nota}` : ''}</small>
        {g.proxima_accion && g.estado === 'abierta' && <small>Próxima acción: {g.proxima_accion}{g.proxima_fecha ? ` (${formatoFecha(g.proxima_fecha)})` : ''}</small>}
      </div>
      <div className="gc-gestion-estado">
        <span className={`ven-estado ven-${e.tono}`}>{e.texto}</span>
        {puede && g.estado === 'abierta' && (
          <div className="botones">
            {g.tipo === 'promesa' ? (
              <>
                <FormularioAccion accion={cerrarGestion.bind(null, g.id, 'cumplida')} boton="Cumplió" claseBoton="boton boton-chico secundario"
                  confirmar="¿Marcar la promesa como cumplida? Recuerde: el pago solo descuenta la deuda cuando Tesorería lo confirma en el banco.">
                  <input type="hidden" name="nota" value="" />
                </FormularioAccion>
                <FormularioAccion accion={cerrarGestion.bind(null, g.id, 'incumplida')} boton="No cumplió" claseBoton="boton boton-chico secundario"
                  confirmar="¿Marcar la promesa como incumplida?">
                  <input type="hidden" name="nota" value="" />
                </FormularioAccion>
              </>
            ) : (
              <FormularioAccion accion={cerrarGestion.bind(null, g.id, 'cerrada')} boton="Cerrar" claseBoton="boton boton-chico secundario"
                confirmar={g.tipo === 'disputa' ? '¿Cerrar la disputa? Anote cómo se resolvió.' : '¿Cerrar esta gestión?'}>
                <input type="hidden" name="nota" value="" />
              </FormularioAccion>
            )}
          </div>
        )}
      </div>
    </li>
  );
}

import { mensajeLectura } from '@/lib/errores';
import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyLaPaz } from '@/lib/cotizaciones';
import FormularioAccion from '@/componentes/FormularioAccion';
import { ESTADO_OPERACION, fechaCorta, monto, type Moneda } from '@/lib/tesoreria';
import { ESTADO_GASTO_CAJA, TIPO_DOC, leerCajas, leerGastosCaja, leerRendicionesCaja } from '@/lib/fondos';
import PestanasTesoreria from '../Pestanas';
import FormGasto, { AdjuntarFoto, type OpcionConcepto } from '../fondos/FormGasto';
import {
  anularGastoCaja, aprobarRendicionCaja, devolverRendicionCaja, enviarRendicionCaja, guardarConfigCajaChica, observarGastoCaja,
} from '../fondos/acciones';

export const dynamic = 'force-dynamic';

interface Banco { id: string; banco: string; moneda: Moneda; ultimos4: string | null }

const estadoLibro = (e: string | null) => (e ? (ESTADO_OPERACION as Record<string, string>)[e] ?? e : null);
const ESTADO_RENDICION = { en_revision: 'En revisión', aprobada: 'Aprobada', devuelta: 'Devuelta' } as const;

/** ERP · E6b · Caja chica de fondo fijo (diseño «E6 caja chica de fondo fijo»). */
export default async function PaginaCajaChica({ searchParams }: { searchParams: Promise<{ caja?: string }> }) {
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.gestionaTesoreria) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Tesorería</h1><p>Tesorería la ven administración, gerencia y tesorería.</p><Link href="/">Volver al tablero</Link></section></>;
  }
  const configura = permisos.configuraTesoreria;
  const hoy = hoyLaPaz();
  const { caja: cajaParam } = await searchParams;
  const [res, cen, con, bancos, pend] = await Promise.all([
    supabase.rpc('cajas_chicas_resumen'),
    supabase.from('centros_costo').select('id, codigo, nombre').eq('activo', true).order('orden'),
    supabase.from('conceptos_financieros').select('id, codigo, nombre, pide_centro').eq('tipo', 'egreso').eq('activo', true).is('clave_sistema', null).order('orden'),
    supabase.from('cuentas_bancarias').select('id, banco, moneda, ultimos4').eq('activa', true).eq('clase', 'banco').order('banco'),
    supabase.from('tesoreria_operaciones').select('id', { count: 'exact', head: true }).in('estado', ['por_aprobar', 'por_revisar']),
  ]);
  if (res.error) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Caja chica</h1><div className="mensaje-error">{mensajeLectura('esta información', res.error)}</div></section></>;
  }
  const cajas = leerCajas(res.data);
  const caja = cajas.find((c) => c.caja_id === cajaParam) ?? cajas[0] ?? null;
  const centros = (cen.data ?? []) as { id: string; codigo: string; nombre: string }[];
  const conceptos = (con.data ?? []) as OpcionConcepto[];
  const pestanas = <PestanasTesoreria activa="caja-chica" conteos={{ revisar: pend.count ?? 0, 'caja-chica': cajas.filter((c) => c.rendicion_id).length }} />;

  if (!caja) {
    return (
      <>
      <AvisoLectura />
      <div className="pagina-pedidos pagina-tesoreria">
        <div className="cabecera-pagina teso-cabecera"><div><p className="teso-antetitulo">Gestión · Tesorería · Caja chica</p><h1>Caja chica de fondo fijo</h1></div></div>
        {pestanas}
        <section className="tarjeta">
          <h2>Todavía no hay cajas chicas</h2>
          <p>Una caja chica es una caja con <strong>fondo fijo</strong> (por ejemplo Bs 3.000 por planta). Créela o edítela en <Link href="/tesoreria">Tesorería → Cuentas y cajas</Link> y escriba su fondo fijo; luego cárguele el efectivo con una transferencia desde el banco.</p>
        </section>
      </div>
      </>
    );
  }

  const [gas, ren] = await Promise.all([
    supabase.rpc('caja_chica_gastos_lista', { p_caja: caja.caja_id }),
    supabase.rpc('caja_chica_rendiciones_lista', { p_caja: caja.caja_id }),
  ]);
  const gastos = leerGastosCaja(gas.data);
  const rendiciones = leerRendicionesCaja(ren.data);
  const pendientes = gastos.filter((g) => g.estado === 'registrado' || g.estado === 'observado');
  const conComprobante = pendientes.filter((g) => g.estado === 'registrado' && !g.rendicion);
  const enRevision = pendientes.filter((g) => g.rendicion && g.rendicion === caja.rendicion_numero);
  const observados = pendientes.filter((g) => g.estado === 'observado');
  const bancosMoneda = ((bancos.data ?? []) as Banco[]).filter((b) => b.moneda === caja.moneda);
  const m = caja.moneda;

  return (
    <>
    <AvisoLectura />
    <div className="pagina-pedidos pagina-tesoreria">
      <div className="cabecera-pagina teso-cabecera">
        <div>
          <p className="teso-antetitulo">Gestión · Tesorería · Caja chica</p>
          <h1>Caja chica de {caja.caja} · fondo fijo {monto(caja.fondo_fijo, m)}</h1>
          <p className="ayuda">Cada gasto se registra una sola vez, con comprobante. La rendición semanal repone lo gastado con una transferencia del banco: el fondo vuelve a {monto(caja.fondo_fijo, m)}.</p>
        </div>
        {cajas.length > 1 && (
          <nav className="botones" aria-label="Cajas chicas">
            {cajas.map((c) => <Link key={c.caja_id} href={`/tesoreria/caja-chica?caja=${c.caja_id}`} className={`boton ${c.caja_id === caja.caja_id ? '' : 'secundario'}`} aria-current={c.caja_id === caja.caja_id ? 'page' : undefined}>{c.caja}</Link>)}
          </nav>
        )}
      </div>
      {pestanas}

      <section className="cxp-tarjetas" aria-label="Resumen de la caja chica">
        <div className="tarjeta cxp-cifra"><span className="ayuda">Efectivo en caja (previsto)</span><strong>{monto(caja.efectivo_previsto, m)}</strong><span className="ayuda">{caja.custodio ? `Custodio: ${caja.custodio}` : 'Sin custodio asignado'}{caja.ultimo_arqueo ? ` · último arqueo ${fechaCorta(caja.ultimo_arqueo)}` : ' · sin arqueos'}</span></div>
        <div className="tarjeta cxp-cifra"><span className="ayuda">Gastado sin reponer</span><strong>{monto(caja.gastado + (caja.rendicion_total ?? 0), m)}</strong><span className="ayuda">{caja.gastos} con comprobante{caja.rendicion_total ? ` + ${monto(caja.rendicion_total, m)} en revisión` : ''}</span></div>
        <div className="tarjeta cxp-cifra cxp-cifra-oro"><span className="ayuda">Tope por gasto</span><strong>{monto(caja.tope_gasto, 'BOB')}</strong><span className="ayuda">Más que eso va por Por pagar</span></div>
        <div className={`tarjeta cxp-cifra${caja.dias_atraso ? ' cxp-cifra-rojo' : ''}`}>
          <span className="ayuda">Rendición</span>
          <strong>{caja.vence ? (caja.dias_atraso ? `Atrasada ${caja.dias_atraso} día${caja.dias_atraso === 1 ? '' : 's'}` : `Vence ${fechaCorta(caja.vence)}`) : 'Al día'}</strong>
          <span className="ayuda">Cada {caja.dias_rendicion} días desde el primer gasto sin rendir</span>
        </div>
      </section>

      <div className="cxp-registrar">
        <div className="cxp-principal">
          <section className="tarjeta teso-tabla-tarjeta" aria-labelledby="titulo-gastos">
            <div className="teso-tabla-cabeza">
              <h2 id="titulo-gastos">Gastos sin rendir · {pendientes.length}</h2>
              <span className="ayuda">Salen de la caja al registrarse; la rendición los confirma</span>
            </div>
            <ul className="anticipo-lista">
              {pendientes.map((g) => (
                <li key={g.id} className={g.estado === 'observado' ? 'anticipo-atrasado' : undefined}>
                  <div className="anticipo-cabeza">
                    <div>
                      <strong>{fechaCorta(g.fecha)} · {g.descripcion}</strong>{g.rendicion && <> <span className="teso-chip">En {g.rendicion}</span></>}
                      <p className={g.estado === 'observado' ? 'cxp-vencido' : 'ayuda'}>
                        {g.concepto}{g.centro ? ` · ${g.centro}` : ''} · {TIPO_DOC[g.tipo_doc]}
                        {g.estado === 'observado' ? ` · Observado: ${g.observacion ?? 'falta comprobante'} · no entra en la reposición hasta corregirlo` : g.foto_ruta ? ' · foto adjunta' : ''}
                      </p>
                      <p className="ayuda">{g.registrado_por ? `registró ${g.registrado_por}` : ''}{g.libro_numero ? ` · libro ${g.libro_numero} ${estadoLibro(g.libro_estado) ?? ''}` : ''}</p>
                    </div>
                    <div className="anticipo-cifras"><strong>{monto(g.monto, m)}</strong></div>
                  </div>
                  {!g.rendicion && (
                    <div className="botones">
                      {g.estado === 'observado' && <AdjuntarFoto modo="caja" hoy={hoy} gasto={{ id: g.id, fecha: g.fecha, comprobante: g.descripcion, tipo_doc: g.tipo_doc, concepto_id: g.concepto_id, centro_id: g.centro_id, monto: g.monto }} />}
                      {g.estado === 'registrado' && (
                        <FormularioAccion accion={observarGastoCaja.bind(null, g.id)} boton="Observar" claseBoton="boton secundario" clase="teso-form-linea"
                          confirmar={{ titulo: '¿Observar este gasto?', texto: 'Espera y no entra a la reposición hasta corregirlo.', accion: 'Sí, observar', motivo: { etiqueta: 'Qué hay que corregir (al menos 10 letras)', minimo: 10 } }}><span /></FormularioAccion>
                      )}
                      <FormularioAccion accion={anularGastoCaja.bind(null, g.id)} boton="Anular" claseBoton="boton secundario" clase="teso-form-linea"
                        confirmar={{ titulo: '¿Anular este gasto?', texto: 'Vuelve el efectivo a la caja en el libro (se corrige solo).', accion: 'Sí, anular', peligro: true, motivo: { etiqueta: 'Motivo (al menos 10 letras)', minimo: 10 } }}><span /></FormularioAccion>
                    </div>
                  )}
                </li>
              ))}
              {!pendientes.length && <li className="ayuda">No hay gastos sin rendir en esta caja.</li>}
            </ul>
            <details className="teso-reclasificar">
              <summary>Registrar gasto</summary>
              <FormGasto modo="caja" destinoId={caja.caja_id} moneda={m} conceptos={conceptos} centros={centros} hoy={hoy} tope={caja.tope_gasto} />
            </details>
          </section>

          <details className="tarjeta teso-tabla-tarjeta">
            <summary>Rendiciones anteriores · {rendiciones.length}</summary>
            <ul className="cxp-lista">
              {rendiciones.map((r) => (
                <li key={r.id}>
                  <div><strong>{r.numero} · {ESTADO_RENDICION[r.estado]}</strong>
                    <p className="ayuda">{r.gastos} gastos del {fechaCorta(r.desde)} al {fechaCorta(r.hasta)} · {r.banco}{r.enviado_por ? ` · envió ${r.enviado_por}` : ''}{r.revisado_por ? ` · revisó ${r.revisado_por}` : ''}{r.motivo ? ` · ${r.motivo}` : ''}{r.libro_numero ? ` · reposición ${r.libro_numero} ${estadoLibro(r.libro_estado) ?? ''}` : ''}</p></div>
                  <span>{monto(r.total, m)}</span>
                </li>
              ))}
              {!rendiciones.length && <li className="ayuda">Todavía no hay rendiciones.</li>}
            </ul>
          </details>
        </div>

        <aside className="cxp-lateral" aria-label="Rendir y reponer">
          <section className="tarjeta teso-panel">
            <h2>Rendir y reponer</h2>
            {caja.rendicion_id ? (
              <>
                <div className="fondo-cuadre">
                  <span>{caja.rendicion_numero} · {enRevision.length} gastos</span><strong>{monto(caja.rendicion_total ?? 0, m)}</strong>
                  <span className="ayuda">Al aprobarla, los gastos quedan confirmados y entra la transferencia banco → caja «Por revisar».</span>
                </div>
                {caja.rendicion_puedo_revisar ? (
                  <div className="botones">
                    <FormularioAccion accion={aprobarRendicionCaja.bind(null, caja.rendicion_id)} boton="Aprobar y reponer" clase="teso-form-linea"
                      confirmar={`Se confirmarán ${enRevision.length} gastos y se repondrán ${monto(caja.rendicion_total ?? 0, m)} desde el banco. ¿Revisó cada comprobante?`}><span /></FormularioAccion>
                    <FormularioAccion accion={devolverRendicionCaja.bind(null, caja.rendicion_id)} boton="Devolver" claseBoton="boton secundario" clase="teso-form-linea"
                      confirmar={{ titulo: `¿Devolver ${caja.rendicion_numero}?`, texto: 'Los gastos quedan libres para corregirlos y rendirlos de nuevo.', accion: 'Sí, devolver', motivo: { etiqueta: 'Qué hay que corregir (al menos 10 letras)', minimo: 10 } }}><span /></FormularioAccion>
                  </div>
                ) : <p className="ayuda">La revisa otra persona: no quien la envió ni quien registró sus gastos.</p>}
              </>
            ) : (
              <>
                <div className="fondo-cuadre">
                  <span>Gastos con comprobante</span><strong>{monto(caja.gastado, m)}</strong>
                  <span className={observados.length ? 'cxp-vencido' : 'ayuda'}>Observados (esperan): {monto(caja.observados, m)}</span>
                  <span>Reponer ahora: <strong>{monto(caja.gastado, m)}</strong></span>
                </div>
                {conComprobante.length ? (
                  <FormularioAccion accion={enviarRendicionCaja.bind(null, caja.caja_id)} boton="Enviar rendición a revisión" clase="teso-form">
                    <label>La reposición sale de
                      <select name="banco_id" required defaultValue={bancosMoneda[0]?.id ?? ''}>
                        <option value="" disabled>Elija el banco…</option>
                        {bancosMoneda.map((b) => <option key={b.id} value={b.id}>{b.banco}{b.ultimos4 ? ` ••••${b.ultimos4}` : ''}</option>)}
                      </select></label>
                    <p className="ayuda">Es un pase entre cuentas propias (transferencia): no es un segundo gasto. Los gastos ya se contaron uno por uno.</p>
                  </FormularioAccion>
                ) : <p className="ayuda">No hay gastos con comprobante para rendir.</p>}
              </>
            )}
          </section>
          {configura && (
            <details className="tarjeta teso-panel">
              <summary>Tope por gasto y plazo de rendición</summary>
              <FormularioAccion accion={guardarConfigCajaChica} boton="Guardar" clase="teso-form">
                <label>Tope por gasto (Bs)<input name="tope" inputMode="decimal" defaultValue={caja.tope_gasto.toLocaleString('es-BO')} required /></label>
                <label>Rendir cada (días)<input name="dias" type="number" min={1} max={31} defaultValue={caja.dias_rendicion} required /></label>
              </FormularioAccion>
            </details>
          )}
        </aside>
      </div>
    </div>
    </>
  );
}

import Link from 'next/link';
import FormularioAccion from '@/componentes/FormularioAccion';
import { Req } from '@/componentes/Obligatorio';
import { formatoHora } from '@/lib/tipos';
import { kg1, ORIGEN, pasoSiguiente, RESPALDOS, type UltimoSaco } from '@/lib/ultimoSaco';
import DeclararUltimo, { type LoteConBultos } from './DeclararUltimo';
import { anularUltimoSaco, conciliarUltimoSaco, pedirAjusteUltimoSaco } from '../acciones';

/** Últimos bultos con su peso real: nominal, real y diferencia, con su respaldo. Conciliar no mueve inventario. */
export default function UltimosBultos({ lista, concilia, pide, lotes = [] }: { lista: UltimoSaco[]; concilia: boolean; pide: boolean; lotes?: LoteConBultos[] }) {
  if (lista.length === 0 && lotes.length === 0) return null;
  const pendientes = lista.filter((u) => u.estado === 'pendiente');
  return (
    <section className="tarjeta" id="ultimos-bultos" aria-labelledby="titulo-ultimos-bultos">
      <h2 id="titulo-ultimos-bultos">Últimos bultos por conciliar ({pendientes.length})</h2>
      <p className="detalle">Bultos que cerraron su lote con un peso distinto del nominal. Conciliar deja constancia de la diferencia; si al lote le sobran o le faltan kilos, se pide un ajuste y se aprueba arriba.</p>
      {lotes.length > 0 && <DeclararUltimo lotes={lotes} />}
      {pendientes.length === 0 && <p className="ayuda">No hay diferencias pendientes.</p>}
      <div className="lista-solicitudes-ajuste">{pendientes.map((u) => {
        const paso = pasoSiguiente(u);
        const sobra = Number(u.sobrante_kg);
        return (
          <article key={u.id} className="solicitud-ajuste pendiente">
            <div className="solicitud-cabeza">
              <div>
                <p className="solicitud-tipo">{ORIGEN[u.origen]}</p>
                <h3><Link href={`/lotes/${u.lote_id}`}>{u.lote}</Link> · {u.producto}</h3>
                <p className="detalle">{RESPALDOS.find((r) => r.id === u.respaldo_tipo)?.nombre}: {u.respaldo} · {u.registrado_por ?? '—'} · {formatoHora(u.registrado_en)}</p>
                <p className="detalle">{u.en_lote ? 'El bulto sigue en el lote.' : `Salió: ${u.salida ?? 'ajuste del lote'}.`}{u.ajuste === 'rechazada' ? ` El ajuste pedido se rechazó${u.ajuste_nota ? `: «${u.ajuste_nota}»` : ''}.` : ''}</p>
              </div>
              <strong className={`solicitud-kg ${Number(u.diferencia_kg) > 0 ? 'texto-rojo' : 'texto-verde'}`}>{Number(u.diferencia_kg) > 0 ? '−' : '+'}{kg1(Math.abs(u.diferencia_kg))}</strong>
            </div>
            <div className="kx-cifras solicitud-cifras">
              <div className="kx-cifra"><span>Unidades</span><strong>{u.unidades.toLocaleString('es-BO')}</strong><small>de {kg1(u.kg_unidad)}</small></div>
              <div className="kx-cifra"><span>Nominal</span><strong>{kg1(u.kg_nominal)}</strong></div>
              <div className="kx-cifra"><span>Real</span><strong>{kg1(u.kg_real)}</strong><small>el último pesó {kg1(u.peso_bulto_kg)}</small></div>
              <div className="kx-cifra"><span>{sobra < 0 ? 'Falta en el lote' : 'Sobra en el lote'}</span><strong>{kg1(Math.abs(sobra))}</strong></div>
            </div>
            <div className="solicitud-acciones no-imprimir">
              {paso === 'aprobar' ? <span className="detalle">Hay un ajuste pedido que espera aprobación.</span>
                : paso === 'ajustar' ? (pide ? (
                  <FormularioAccion accion={pedirAjusteUltimoSaco.bind(null, u.id)} boton={`Pedir ajuste de ${sobra > 0 ? '−' : '+'}${kg1(Math.abs(sobra))}`} clase="form-aprobar-ajuste"><span hidden /></FormularioAccion>
                ) : <span className="detalle">Almacén, producción o logística piden el ajuste de {sobra > 0 ? 'lo que sobra' : 'lo que falta'}.</span>)
                  : concilia ? (
                    <details className="agregar agregar-boton">
                      <summary>Conciliar…</summary>
                      <FormularioAccion accion={conciliarUltimoSaco.bind(null, u.id)} boton="Conciliar" cancelar clase="form-ajuste">
                        <label><span>¿Con qué se concilió? <Req /></span><textarea name="nota" required minLength={5} maxLength={300} rows={2} placeholder="Ej. coincide con el ticket de balanza" /></label>
                      </FormularioAccion>
                    </details>
                  ) : <span className="detalle">La concilia gerencia o el administrador.</span>}
              {concilia && u.en_lote && u.origen !== 'envasado' && (u.ajuste === null || u.ajuste === 'rechazada') && (
                <details className="agregar agregar-boton">
                  <summary>Anular la declaración…</summary>
                  <FormularioAccion accion={anularUltimoSaco.bind(null, u.id)} boton="Anular" cancelar clase="form-ajuste">
                    <label><span>¿Por qué se anula? <Req /></span><textarea name="motivo" required minLength={10} maxLength={300} rows={2} /></label>
                  </FormularioAccion>
                </details>
              )}
            </div>
          </article>
        );
      })}</div>
      {lista.length > pendientes.length && (
        <details className="agregar">
          <summary>Conciliados ({lista.length - pendientes.length})</summary>
          <ul>{lista.filter((u) => u.estado === 'conciliado').map((u) => (
            <li key={u.id}><Link href={`/lotes/${u.lote_id}`}>{u.lote}</Link>: nominal {kg1(u.kg_nominal)}, real {kg1(u.kg_real)} · {u.conciliado_por ?? '—'} · {u.conciliado_en ? formatoHora(u.conciliado_en) : ''} · «{u.conciliacion_nota}»{u.ajuste === 'aprobada' ? ' · con ajuste aprobado' : ''}</li>
          ))}</ul>
        </details>
      )}
    </section>
  );
}

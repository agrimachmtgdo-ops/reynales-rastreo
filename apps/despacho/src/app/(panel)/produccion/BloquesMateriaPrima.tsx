import FormularioAccion from '@/componentes/FormularioAccion';
import { celdaT, fechaCorta, nombreDia, sumarDias, type LineaPlan } from '@/lib/planProduccion';
import type { ArriboMP, ClasesProducto, ResumenMP } from '@/lib/planMateriaPrima';
import { agregarArribo, cerrarArribo, guardarMateriaPrimaLinea } from './acciones';

const t = (kg: number) => `${Math.round(kg / 1000).toLocaleString('es-BO')} t`;
const pct = (x: number) => `${x.toLocaleString('es-BO', { maximumFractionDigits: 1 })} %`;

/** Fase 3: cuántos días alcanza la materia prima con el plan, arribos programados y materia prima de cada línea. */
export function BloqueMateriaPrima({ hoy, mp, arribos, catalogo, lineas, editaPlan }: {
  hoy: string; mp: ResumenMP; arribos: ArriboMP[]; catalogo: { id: string; nombre: string; activo: boolean }[]; lineas: LineaPlan[]; editaPlan: boolean;
}) {
  const nombre = (id: string) => catalogo.find((p) => p.id === id)?.nombre ?? 'Producto';
  const opciones = catalogo.filter((p) => p.activo).sort((a, b) => a.nombre.localeCompare(b.nombre));
  const dias14 = Array.from({ length: 14 }, (_, i) => sumarDias(hoy, i));
  return (
    <div className="paradas-plan" id="materia-prima">
      <div className="titulo-paradas">
        <strong>Materia prima con el plan</strong>
        <span>
          Cada línea consume su materia prima según el rendimiento (lo sugerido ÷ rendimiento). Cuenta lo liberado hoy, lo que está en
          análisis desde mañana y los arribos programados en su fecha. El rechazo de una línea suma a la materia prima de la línea que lo aprovecha.
        </span>
      </div>

      {mp.materias.length === 0 && (
        <p className="sin-paradas">Ninguna línea tiene materia prima cargada todavía: el plan no puede decir cuántos días alcanza. Cárguela abajo, en «Materia prima de cada línea».</p>
      )}
      {mp.lineasSinMP.length > 0 && mp.materias.length > 0 && (
        <p className="nota-roja">Sin materia prima cargada (no se controla): {mp.lineasSinMP.join(', ')}.</p>
      )}
      {mp.rechazoSinDestino.length > 0 && (
        <p className="nota-roja">El rechazo de {mp.rechazoSinDestino.join(', ')} va a una línea sin materia prima cargada: no se cuenta como entrada.</p>
      )}
      {mp.topeCompartido.length > 0 && (
        <p className="nota-semanas">La materia prima de {mp.topeCompartido.join(', ')} la usa también otro producto: lo libre de uno baja lo libre del otro.</p>
      )}

      {mp.materias.map((m) => (
        <div key={m.productoId} className="proyeccion-plan">
          <div className="cabeza-proyeccion">
            <div>
              <h2>{m.nombre}</h2>
              <p>
                {m.faltaDesde
                  ? `Alcanza ${m.diasCobertura === 0 ? 'menos de un día' : `${m.diasCobertura} ${m.diasCobertura === 1 ? 'día' : 'días'}`}: falta desde el ${fechaCorta(m.faltaDesde)} (hasta ${t(m.faltaKg)}). Programe un arribo o baje el plan.`
                  : `Alcanza todo el horizonte del plan (${m.dias.length} días).`}
                {` · Liberada ${t(m.liberadoKg)}`}{m.enAnalisisKg > 0 ? ` · ${t(m.enAnalisisKg)} en análisis (cuenta desde mañana)` : ''}
                {` · Consumo 14 días ${t(m.consumo14Kg)} · Líneas: ${m.lineas.join(', ') || '—'}`}
                {m.atrasados.length > 0 ? ` · ${m.atrasados.length} ${m.atrasados.length === 1 ? 'arribo atrasado no se cuenta' : 'arribos atrasados no se cuentan'}` : ''}
              </p>
            </div>
          </div>
          <div className="desliza-plan">
            <table className="tabla-plan">
              <thead>
                <tr>
                  <th scope="col">Toneladas</th>
                  {dias14.map((f, i) => <th key={f} scope="col" className={i === 0 ? 'dia-hoy' : undefined}><span>{nombreDia(f)}</span>{f.slice(8, 10)}</th>)}
                </tr>
              </thead>
              <tbody>
                <tr>
                  <th scope="row"><strong>Entra</strong><small>Arribos, en análisis y rechazo de otra línea</small></th>
                  {m.dias.slice(0, 14).map((d) => {
                    const kg = d.entradaKg + d.rechazoKg;
                    return <td key={d.fecha}><span className={kg > 0.5 ? 'celda-pp libera' : 'celda-pp vacia'}>{kg > 0.5 ? celdaT(kg) : '–'}</span></td>;
                  })}
                </tr>
                <tr>
                  <th scope="row"><strong>Consume</strong><small>Con lo sugerido</small></th>
                  {m.dias.slice(0, 14).map((d) => <td key={d.fecha}><span className={d.consumoKg > 0.5 ? 'celda-pp producir' : 'celda-pp vacia'}>{d.consumoKg > 0.5 ? celdaT(d.consumoKg) : '–'}</span></td>)}
                </tr>
                <tr>
                  <th scope="row"><strong>Queda</strong><small>Al cierre del día</small></th>
                  {m.dias.slice(0, 14).map((d) => <td key={d.fecha}><span className={`celda-pp ${d.stockKg < -0.5 ? 'falta' : 'cubierto'}`}>{celdaT(d.stockKg)}</span></td>)}
                </tr>
              </tbody>
            </table>
          </div>
        </div>
      ))}

      <strong>Arribos programados</strong>
      <ul className="lista-paradas">
        {arribos.length === 0 && <li className="sin-paradas">Sin arribos programados.</li>}
        {arribos.map((a) => (
          <li key={a.id}>
            <span className={a.fecha < hoy ? 'nota-roja' : undefined}>
              {nombreDia(a.fecha)} {fechaCorta(a.fecha)} · {nombre(a.producto_id)} · {t(a.kg)}
              {a.proveedor ? ` · ${a.proveedor}` : ''}{a.nota ? ` · ${a.nota}` : ''}{a.fecha < hoy ? ' · atrasado, no se cuenta' : ''}
              {a.creado_por ? ` · cargó ${a.creado_por}` : ''}
            </span>
            {editaPlan && (
              <>
                <FormularioAccion accion={cerrarArribo.bind(null, a.id, 'recibido')} boton="Recibido" claseBoton="boton-claro-plan">
                  <></>
                </FormularioAccion>
                <FormularioAccion accion={cerrarArribo.bind(null, a.id, 'cancelado')} boton="×" claseBoton="quitar-parada" confirmar={`¿Cancelar el arribo del ${fechaCorta(a.fecha)}?`}>
                  <></>
                </FormularioAccion>
              </>
            )}
          </li>
        ))}
      </ul>
      {editaPlan && (
        <details className="marcar-parada no-imprimir">
          <summary className="boton-claro-plan">+ Programar arribo</summary>
          <FormularioAccion accion={agregarArribo} boton="Guardar arribo" cancelar>
            <label>Materia prima
              <select name="producto_id" required defaultValue={mp.materias[0]?.productoId ?? ''}>
                <option value="" disabled>Elija…</option>
                {opciones.map((p) => <option key={p.id} value={p.id}>{p.nombre}</option>)}
              </select>
            </label>
            <label>Llega el<input type="date" name="fecha" min={hoy} required /></label>
            <label>Toneladas<input name="toneladas" inputMode="decimal" placeholder="Ej. 30" required /></label>
            <label>Proveedor (opcional)<input name="proveedor" maxLength={80} /></label>
            <label>Nota (opcional)<input name="nota" maxLength={300} /></label>
          </FormularioAccion>
        </details>
      )}

      <strong>Materia prima de cada línea</strong>
      <ul className="lista-paradas">
        {mp.lineas.map((l) => (
          <li key={l.lineaId}>
            <span>
              {l.linea} · {l.materiaPrima ?? 'sin materia prima cargada'}
              {l.rendimientoPct != null ? ` · rendimiento ${pct(l.rendimientoPct)}${l.fuenteRendimiento === 'rango' ? ' (medio del rango)' : ''}` : ' · sin rendimiento (se cuenta 100 %)'}
              {l.rechazoPct ? ` · rechazo ${pct(l.rechazoPct)} a ${l.rechazoALinea ?? 'otra línea'}` : ''}
            </span>
          </li>
        ))}
      </ul>
      {editaPlan && lineas.map((l) => (
        <details key={l.linea_id} className="marcar-parada no-imprimir">
          <summary className="boton-claro-plan">Cambiar materia prima de {l.linea}</summary>
          <FormularioAccion accion={guardarMateriaPrimaLinea.bind(null, l.linea_id)} boton="Guardar" cancelar>
            <label>Materia prima
              <select name="materia_prima_id" defaultValue={l.materia_prima_id ?? ''}>
                <option value="">Sin materia prima</option>
                {opciones.map((p) => <option key={p.id} value={p.id}>{p.nombre}</option>)}
              </select>
            </label>
            <label>Rendimiento para planificar (%, vacío = medio del rango {l.rendimiento_min_pct != null && l.rendimiento_max_pct != null ? `${l.rendimiento_min_pct}–${l.rendimiento_max_pct}` : 'de la línea'})
              <input name="rendimiento_pct" inputMode="decimal" defaultValue={l.rendimiento_plan_pct != null ? String(l.rendimiento_plan_pct) : ''} />
            </label>
            <label>Rechazo aprovechable (% de lo que entra)<input name="rechazo_pct" inputMode="decimal" defaultValue={l.rechazo_pct != null ? String(l.rechazo_pct) : ''} /></label>
            <label>El rechazo va a
              <select name="rechazo_a_linea_id" defaultValue={l.rechazo_a_linea_id ?? ''}>
                <option value="">Ninguna línea</option>
                {lineas.filter((x) => x.linea_id !== l.linea_id).map((x) => <option key={x.linea_id} value={x.linea_id}>{x.linea}</option>)}
              </select>
            </label>
          </FormularioAccion>
        </details>
      ))}
    </div>
  );
}

/** Fase 3: plan por clase (C-1, C-2…): lo sugerido repartido según cómo salió el grano en 60 días, contra stock y pedidos. */
export function BloqueClases({ clases }: { clases: ClasesProducto[] }) {
  if (clases.length === 0) return null;
  return (
    <div className="paradas-plan" id="clases">
      <div className="titulo-paradas">
        <strong>Plan por clase · próximos 14 días</strong>
        <span>Lo sugerido del producto se reparte entre sus clases según cómo salió el grano en los últimos 60 días. Negativo: esa clase no alcanza aunque el producto sí.</span>
      </div>
      {clases.map((c) => (
        <div key={c.productoId} className="proyeccion-plan">
          <div className="cabeza-proyeccion">
            <div>
              <h2>{c.nombre}</h2>
              <p>
                Producir sugerido {t(c.producirKg)}
                {c.pedidosSinClaseKg > 0 ? ` · ${t(c.pedidosSinClaseKg)} de pedidos sin clase, repartidos entre las clases en el saldo` : ''}
                {c.sinHistorial ? ' · Sin producción por clase en 60 días: no se puede repartir lo sugerido.' : ''}
              </p>
            </div>
          </div>
          <div className="desliza-plan">
            <table className="tabla-plan tabla-semanas">
              <thead>
                <tr><th scope="col">Clase</th><th scope="col">Liberado</th><th scope="col">En proceso</th><th scope="col">Sale del grano</th><th scope="col">Esperado</th><th scope="col">Pedidos</th><th scope="col">Sin clase</th><th scope="col">Saldo</th></tr>
              </thead>
              <tbody>
                {c.clases.map((k) => (
                  <tr key={k.productoId}>
                    <th scope="row"><strong>{k.nombre}</strong></th>
                    <td>{celdaT(k.liberadoKg)}</td>
                    <td>{celdaT(k.enProcesoKg, true)}</td>
                    <td>{k.participacion == null ? '—' : pct(k.participacion * 100)}</td>
                    <td>{celdaT(k.esperadoKg, true)}</td>
                    <td>{celdaT(k.pedidosKg, true)}</td>
                    <td>{celdaT(k.pedidosBaseKg, true)}</td>
                    <td><span className={`celda-pp ${k.saldoKg < -0.5 ? 'falta' : 'cubierto'}`}>{celdaT(k.saldoKg)}</span></td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </div>
      ))}
    </div>
  );
}

import AvisoLectura from '@/componentes/AvisoLectura';
import { detalleError } from '@/lib/errores';
import Link from 'next/link';
import BotonImprimir from '@/componentes/BotonImprimir';
import FormularioAccion from '@/componentes/FormularioAccion';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { diaPlanta, fechaCorta, nombreDia, sumarDias } from '@/lib/planProduccion';
import { resumenCumplimiento, type Cumplimiento } from '@/lib/planAprobado';
import { cambiarDiaPlan } from '../acciones';

export const dynamic = 'force-dynamic';

const t = (kg: number | null | undefined) => (kg == null ? '–' : `${(Number(kg) / 1000).toLocaleString('es-BO', { maximumFractionDigits: 1 })} t`);
const pctTexto = (p: number | null) => (p == null ? '–' : `${Math.round(p)} %`);
const clasePct = (p: number | null) => (p == null ? 'celda-pp vacia' : p >= 95 ? 'celda-pp cubierto' : p >= 80 ? 'celda-pp bajo' : 'celda-pp falta');

/** Plan de producción · Fase 2: plan aprobado contra lo producido, por día y línea y por turno, y cambios del plan. */
export default async function PaginaCumplimiento({ searchParams }: { searchParams: Promise<{ desde?: string; hasta?: string }> }) {
  const sp = await searchParams;
  const hoy = diaPlanta();
  const valida = (f?: string) => (/^\d{4}-\d{2}-\d{2}$/.test(f ?? '') ? f! : null);
  const hasta = valida(sp.hasta) ?? hoy;
  const desde = valida(sp.desde) ?? sumarDias(hasta, -13);
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, { data, error }, { data: lineas }] = await Promise.all([
    consultarPermisos(supabase),
    supabase.rpc('cumplimiento_plan', { p_desde: desde, p_hasta: hasta }),
    supabase.from('lineas_planta').select('id, nombre').eq('activo', true).order('orden'),
  ]);
  const c = (data ?? { dias: [], turnos: [], cambios: [] }) as Cumplimiento;
  const r = resumenCumplimiento(c, hoy);

  return (
    <>
    <AvisoLectura />
    <section className="rp-pagina">
      <div className="rp-cabecera rp-cabecera-fila">
        <div>
          <p className="rp-migas no-imprimir"><Link href="/produccion">Plan de producción</Link> › <span>Cumplimiento</span></p>
          <h1>Cumplimiento del plan</h1>
          <p className="rp-bajada">
            Plan aprobado y producción original por turno y día del {fechaCorta(desde)} al {fechaCorta(hasta)}.
            Hoy cuenta hasta ahora: el día de planta empieza a las 03:00.
          </p>
        </div>
        <form className="rp-acciones no-imprimir" action="/produccion/cumplimiento">
          <label><span className="solo-lector">Desde</span><input type="date" name="desde" defaultValue={desde} /></label>
          <label><span className="solo-lector">Hasta</span><input type="date" name="hasta" defaultValue={hasta} /></label>
          <button className="boton secundario boton-chico">Ver</button>
          <BotonImprimir texto="Imprimir" />
        </form>
      </div>

      {error && <p className="mensaje-error" role="alert">{detalleError(error)}</p>}

      {!error && r.lineas.length === 0 && (
        <p className="vacio-plan">No hay plan aprobado ni producción registrada en estas fechas. El plan se aprueba en Plan de producción.</p>
      )}

      {r.lineas.length > 0 && (
        <div className="proyeccion-plan">
          <div className="cabeza-proyeccion">
            <div>
              <h2>Por día y línea</h2>
              <p>
                Plan {t(r.totalPlanKg)} · producido {t(r.totalRealKg)} · cumplimiento {pctTexto(r.totalPct)} (días cerrados, sin hoy).
                La producción incluye días sin plan. El porcentaje solo considera días y líneas con meta positiva. Verde 95 % o más, amarillo 80 a 95 %, rojo menos de 80 %.
              </p>
            </div>
          </div>
          <div className="desliza-plan">
            <table className="tabla-plan">
              <thead>
                <tr>
                  <th scope="col">Línea</th>
                  {r.fechas.map((f) => <th key={f} scope="col" className={f === hoy ? 'dia-hoy' : undefined}><span>{nombreDia(f)}</span>{f.slice(8, 10)}</th>)}
                  <th scope="col">Total</th>
                </tr>
              </thead>
              <tbody>
                {r.lineas.map((l) => (
                  <tr key={l.linea_id}>
                    <th scope="row"><strong>{l.linea}</strong><small>producido / plan</small></th>
                    {r.fechas.map((f) => {
                      const d = l.dias[f];
                      return (
                        <td key={f}>
                          {d ? <><span className={clasePct(d.pct)}>{pctTexto(d.pct)}</span><small>{t(d.real_kg)} / {t(d.plan_kg)}</small></> : <span className="celda-pp vacia">–</span>}
                        </td>
                      );
                    })}
                    <td><span className={clasePct(l.pct)}>{pctTexto(l.pct)}</span><small>{t(l.realKg)} / {t(l.planKg)}</small></td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
          {r.semanas.length > 1 && (
            <p className="nota-parametros">
              Por semana: {r.semanas.map((s) => `del ${fechaCorta(s.desde)}, producido ${t(s.realKg)}, plan ${t(s.planKg)} (${pctTexto(s.pct)})`).join(' · ')}.
            </p>
          )}
        </div>
      )}

      {c.turnos.length > 0 && (
        <div className="proyeccion-plan">
          <div className="cabeza-proyeccion">
            <div>
              <h2>Por turno</h2>
              <p>La meta del turno es la del día de su línea repartida por las horas del turno.</p>
            </div>
          </div>
          <div className="desliza-plan">
            <table className="tabla-plan">
              <thead><tr><th scope="col">Día</th><th scope="col">Línea</th><th scope="col">Turno</th><th scope="col">Estado</th><th scope="col">Meta</th><th scope="col">Producido</th><th scope="col">Cumple</th></tr></thead>
              <tbody>
                {c.turnos.map((x) => {
                  const p = x.meta_kg != null && Number(x.meta_kg) > 0 ? (Number(x.real_kg) / Number(x.meta_kg)) * 100 : null;
                  return (
                    <tr key={x.id}>
                      <td>{nombreDia(x.fecha)} {fechaCorta(x.fecha)}</td>
                      <td>{x.linea}</td>
                      <td>{x.turno ?? `${x.hora_inicio?.slice(0, 5) ?? ''}–${x.hora_fin?.slice(0, 5) ?? ''}`}</td>
                      <td>{x.estado}</td>
                      <td>{t(x.meta_kg)}</td>
                      <td>{t(x.real_kg)}</td>
                      <td><span className={clasePct(p)}>{pctTexto(p)}</span></td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        </div>
      )}

      <div className="paradas-plan">
        <div className="titulo-paradas">
          <strong>Cambios al plan aprobado</strong>
          <span>Cada cambio de un día ya aprobado queda aquí con quién, cuándo y por qué.</span>
        </div>
        <ul className="lista-paradas">
          {c.cambios.length === 0 && <li className="sin-paradas">Sin cambios en estas fechas.</li>}
          {c.cambios.map((x, i) => (
            <li key={i}>
              <span>
                {fechaCorta(x.fecha)} · {x.linea}: {t(x.kg_antes)} → {t(x.kg_despues)} · {x.motivo}
                {x.por ? ` · ${x.por}` : ''} · {fechaCorta(String(x.en).slice(0, 10))}
              </span>
            </li>
          ))}
        </ul>
        {permisos.editaPlanta && (
          <details className="marcar-parada no-imprimir">
            <summary className="boton-claro-plan">Cambiar un día del plan aprobado</summary>
            <FormularioAccion accion={cambiarDiaPlan} boton="Guardar cambio" cancelar>
              <label>Día<input type="date" name="fecha" min={hoy} required /></label>
              <label>Línea
                <select name="linea_id" required defaultValue="">
                  <option value="" disabled>Elija la línea</option>
                  {(lineas ?? []).map((l: { id: string; nombre: string }) => <option key={l.id} value={l.id}>{l.nombre}</option>)}
                </select>
              </label>
              <label>Toneladas a producir ese día<input name="toneladas" inputMode="decimal" placeholder="Ej. 30" required /></label>
              <label>Motivo<input name="motivo" maxLength={300} placeholder="Ej. Falta soya, cambio de pedido" required /></label>
            </FormularioAccion>
          </details>
        )}
      </div>
    </section>
    </>
  );
}

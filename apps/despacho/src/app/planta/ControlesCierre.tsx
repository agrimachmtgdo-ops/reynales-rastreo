import Link from 'next/link';
import { hhTexto } from '@/lib/personalTurno';
import { kgTexto } from '@/lib/turnos';
import FormularioAccion from '@/componentes/FormularioAccion';
import { guardarMotivoRevisor } from './acciones';

export interface Controles {
  inicio: string; fin: string; tope_sin_tardio: string; tardio: boolean; registra_envasado: boolean;
  tramos: { desde: string; hasta: string; pasado: boolean; en_curso: boolean; bolsas: number; kg: number; parada_min: number }[];
  items: { clave: string; ok: boolean; bloquea: boolean; texto: string; detalle: string }[];
  bloqueos: string[];
}

const hora = (iso: string) => new Date(iso).toLocaleTimeString('es-BO', { hour: '2-digit', minute: '2-digit', hour12: false, timeZone: 'America/La_Paz' });

/**
 * J2b (diseño «Jefe de turno J2 - cerrar turno con controles»): hasta qué hora se cierra sin «cierre tardío», cifras de
 * envasado y horas-hombre, envasado en tramos de 2 h y la lista «Antes de cerrar» (lo que bloquea va en rojo con su enlace).
 */
export default function ControlesCierre({ turnoId, c, envasadoKg, bolsas, hh }: {
  turnoId: string; c: Controles; envasadoKg: number; bolsas: number; hh: number;
}) {
  const t = envasadoKg / 1000;
  const enlace = (clave: string) => clave === 'equipo' ? `/planta/${turnoId}#equipo` : clave === 'paradas_sensor' ? `/planta/${turnoId}/registrar?tipo=parada` : clave === 'borrador_mermas' ? '#borrador' : clave === 'his_ext_entrega' ? '#his-ext' : clave === 'horas_maximas' || clave === 'paradas_incompletas' ? `/planta/${turnoId}` : null;
  return (
    <section className="tarjeta jt-controles" aria-labelledby="jt-controles-titulo">
      <p className={c.tardio ? 'jt-tope tardio' : 'jt-tope'}>
        {c.tardio
          ? <>Fin {hora(c.fin)} · ya pasó la hora límite ({hora(c.tope_sin_tardio)}): se puede cerrar, pero queda marcado <strong>«cierre tardío»</strong>.</>
          : <>Fin {hora(c.fin)} · puede cerrar hasta las {hora(c.tope_sin_tardio)} sin quedar como «cierre tardío».</>}
      </p>
      {c.registra_envasado && (
        <div className="jt-cifras">
          <div><small>Envasado</small><b>{bolsas ? `${bolsas.toLocaleString('es-BO')} bolsas` : kgTexto(envasadoKg)}</b><small>{(t).toLocaleString('es-BO', { maximumFractionDigits: 1 })} t</small></div>
          <div><small>Horas-hombre</small><b>{hhTexto(hh)}</b><small>{t > 0 && hh > 0 ? `${(hh / t).toLocaleString('es-BO', { maximumFractionDigits: 1 })} HH por t` : '—'}</small></div>
        </div>
      )}
      {c.registra_envasado && c.tramos.length > 0 && (
        <div className="jt-tramos-caja">
          <h2 id="jt-controles-titulo">Envasado registrado cada 2 horas</h2>
          <ol className="jt-tramos">
            {c.tramos.map((x) => {
              const vacio = x.pasado && x.bolsas === 0 && x.kg === 0;
              return (
                <li key={x.desde} className={vacio ? 'vacio' : x.parada_min > 0 ? 'parada' : x.pasado || x.en_curso ? 'ok' : undefined}>
                  <b>{x.desde}–{x.hasta}</b>
                  <span>{x.bolsas ? x.bolsas.toLocaleString('es-BO') : x.kg ? kgTexto(x.kg) : x.pasado ? '0' : '—'}{x.parada_min > 0 ? ` · parada ${x.parada_min} min` : ''}</span>
                </li>
              );
            })}
          </ol>
          <small className="ayuda">Si pasan 2 h 30 min sin registro con la línea en marcha, producción recibe un aviso.</small>
        </div>
      )}
      <h2>Antes de cerrar</h2>
      <ul className="jt-lista">
        {c.items.map((i) => {
          const mal = !i.ok && i.bloquea, avisa = !i.ok && !i.bloquea;
          const href = enlace(i.clave);
          // IA1: una diferencia de horas con el ESP32 que pasa el margen se justifica aquí mismo.
          const pideMotivo = mal && i.clave.startsWith('revisor_horas_');
          return (
            <li key={i.clave} className={`jt-fila${mal ? ' falto' : ''}`}>
              <div className="jt-fila-cabeza">
                <span aria-hidden="true" className={mal ? 'jt-marca rojo-texto' : 'jt-marca'}>{i.ok ? '✓' : avisa ? '!' : '✕'}</span>
                <span><b>{i.texto}</b><small>{i.detalle}</small></span>
                {(mal || (avisa && ['his_ext_entrega', 'horas_maximas', 'paradas_incompletas'].includes(i.clave))) && href && <Link href={href} className="boton secundario boton-chico">{i.clave === 'equipo' ? 'Anotar equipo' : i.clave === 'borrador_mermas' ? 'Anotar borrador' : i.clave === 'his_ext_entrega' ? 'Declarar' : i.clave === 'horas_maximas' ? 'Revisar paradas' : i.clave === 'paradas_incompletas' ? 'Completar parada' : 'Poner motivo'}</Link>}
              </div>
              {pideMotivo && (
                <FormularioAccion accion={guardarMotivoRevisor.bind(null, turnoId, i.clave)} boton="Guardar motivo" claseBoton="boton secundario boton-chico" clase="jt-motivo-revisor">
                  <label>Motivo de la diferencia
                    <input name="motivo" autoComplete="off" minLength={5} maxLength={300} required placeholder="Por ejemplo: la extrusora siguió en vacío al final" />
                  </label>
                </FormularioAccion>
              )}
            </li>
          );
        })}
      </ul>
      {c.bloqueos.length > 0 && <p role="alert" className="mensaje-error">Falta: {c.bloqueos.join('; ').toLowerCase()}. El turno no se puede cerrar hasta corregirlo.</p>}
    </section>
  );
}

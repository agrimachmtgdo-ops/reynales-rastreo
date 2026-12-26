'use client';
import Link from 'next/link';
import FormularioAccion from '@/componentes/FormularioAccion';
import { fechaHoraBo } from '@/lib/fechas';
import { NIVELES, agruparControles, destinoDe, resuelto, type ControlesOp, type Pestana } from '@/lib/operacionTurno';
import { descartarCola, justificarControl } from '../accionesOperacion';
import { Etiqueta, Seccion } from './comun';

/** Lo que falta del turno, en tres niveles. Cada línea lleva al lugar donde se resuelve. */
export default function Verificacion({ turno, c, veFicha, ir }: { turno: { id: string; linea_id: string; fecha: string }; c: ControlesOp; veFicha: boolean; ir?: (p: Pestana, seccion: string) => void }) {
  const rige = { A: true, B: c.impide_cierre, C: c.impide_aprobacion };
  return (
    <Seccion id="ot-verificar" titulo="Verificación del turno">
      {agruparControles(c.items).map((g) => (
        <div key={g.nivel} className={`ot-nivel n${g.nivel}`}>
          <div className="ot-nivel-cabeza"><h3>{NIVELES[g.nivel].titulo}</h3><Etiqueta clase={!g.faltan ? 'verde' : g.nivel === 'A' ? 'ambar' : 'rojo'}>{g.faltan ? `${g.faltan} por resolver` : 'Sin pendientes'}</Etiqueta>
            {!rige[g.nivel] && <Etiqueta clase="gris">Solo avisa: Gerencia todavía no lo activó</Etiqueta>}</div>
          <p className="ayuda">{NIVELES[g.nivel].ayuda}</p>
          <ul className="ot-controles">{g.items.map((x) => {
            const d = resuelto(x) ? null : destinoDe(x, turno, veFicha);
            return (
              <li key={x.clave} className={resuelto(x) ? 'ok' : 'falta'}>
                <span className="ot-marca" aria-hidden="true">{resuelto(x) ? '✓' : '!'}</span>
                <div><b>{x.titulo}</b><span className="solo-lector">{resuelto(x) ? ' (resuelto)' : ' (pendiente)'}</span><span>{x.texto}</span>
                  {x.justificacion && <small>Justificado por {x.justificacion.por ?? 'sin nombre'} el {fechaHoraBo(x.justificacion.en)}: {x.justificacion.motivo}</small>}
                  {!resuelto(x) && x.justificable && c.puede_justificar && (
                    <details><summary>Justificar</summary><FormularioAccion accion={justificarControl.bind(null, turno.id, x.clave)} boton="Guardar justificación" claseBoton="boton secundario" cancelar>
                      <label>Qué pasó y cómo se comprobó *<textarea name="motivo" rows={2} required minLength={10} maxLength={500} /></label></FormularioAccion></details>)}
                  {x.clave === 'sin_sincronizar' && c.colas.map((k) => (
                    <div key={k.dispositivo} className="ot-cola"><small>Equipo {k.dispositivo.slice(0, 4).toUpperCase()}: {k.pendientes} {k.pendientes === 1 ? 'registro' : 'registros'}, avisó {fechaHoraBo(k.informado_en)} con la cuenta {k.por ?? 'sin nombre'}</small>
                      {c.puede_descartar && <details><summary>Dejar de esperarlo</summary><FormularioAccion accion={descartarCola.bind(null, turno.id, k.dispositivo)} boton="No esperar ese equipo" claseBoton="boton peligro" cancelar>
                        <label>Por qué no se recuperan *<input name="motivo" required minLength={10} maxLength={300} autoComplete="off" /></label></FormularioAccion></details>}</div>))}
                </div>
                {d && ('href' in d ? <Link href={d.href} className="boton secundario">Resolver</Link> : ir && <button type="button" className="boton secundario" onClick={() => ir(d.pestana, d.seccion)}>Resolver</button>)}
              </li>);
          })}</ul>
        </div>))}
    </Seccion>
  );
}

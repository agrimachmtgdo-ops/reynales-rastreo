'use client';
import { useEffect, useMemo, useRef, useState } from 'react';
import {
  ASISTENCIA, ROL, filasDeEquipo, hhTexto, horasDe, paraEnviar, resumenPersonal,
  type Asistencia, type FilaPersonal, type OpcionesPersonal,
} from '@/lib/personalTurno';

interface Horario { id: string; hora_inicio: string; hora_fin: string }

/**
 * J2a (diseño «Jefe de turno J2 - abrir turno con equipo»): 1. su equipo (precargado), 2. ¿quiénes están hoy?
 * (todos presentes el turno completo; se tocan solo las excepciones), reemplazos y apoyo, y las horas-hombre previstas.
 * Envía equipo_id y personal (JSON) dentro del formulario que la contiene.
 * horarios: los turnos que se pueden elegir en el mismo formulario (radio turno_id); fijo: el horario ya conocido.
 */
export default function CamposPersonal({ opciones, horarios, fijo, iniciales, equipoInicial }: {
  opciones: OpcionesPersonal;
  horarios?: Horario[];
  fijo?: { hora_inicio: string; hora_fin: string };
  iniciales?: FilaPersonal[];
  equipoInicial?: string | null;
}) {
  const ref = useRef<HTMLFieldSetElement>(null);
  const equipoPorDefecto = equipoInicial ?? opciones.mi_equipo ?? (opciones.equipos.length === 1 ? opciones.equipos[0]!.id : '');
  const [equipo, setEquipo] = useState<string>(equipoPorDefecto ?? '');
  const [filas, setFilas] = useState<FilaPersonal[]>(() => {
    if (iniciales?.length) return iniciales;
    const e = opciones.equipos.find((x) => x.id === equipoPorDefecto);
    return e ? filasDeEquipo(e) : [];
  });
  const [abierta, setAbierta] = useState<string | null>(null);
  const [turnoId, setTurnoId] = useState<string | null>(null);

  // El horario sale del turno elegido en el mismo formulario.
  useEffect(() => {
    if (fijo || !horarios) return;
    const form = ref.current?.closest('form');
    if (!form) return;
    const leer = () => setTurnoId((form.querySelector('input[name="turno_id"]:checked') as HTMLInputElement | null)?.value ?? null);
    leer();
    form.addEventListener('change', leer);
    return () => form.removeEventListener('change', leer);
  }, [fijo, horarios]);
  const horario = fijo ?? horarios?.find((h) => h.id === turnoId) ?? null;
  const ini = horario?.hora_inicio.slice(0, 5) ?? null;
  const fin = horario?.hora_fin.slice(0, 5) ?? null;

  const resumen = useMemo(() => (ini && fin ? resumenPersonal(filas, ini, fin) : null), [filas, ini, fin]);

  const cambiarEquipo = (id: string) => {
    setEquipo(id);
    const e = opciones.equipos.find((x) => x.id === id);
    setFilas(e ? filasDeEquipo(e) : []);
    setAbierta(null);
  };
  const actualizar = (trabajador: string, cambio: Partial<FilaPersonal>) =>
    setFilas((fs) => fs.map((f) => (f.trabajador === trabajador ? { ...f, ...cambio } : f)));
  const quitar = (trabajador: string) =>
    setFilas((fs) => fs.filter((f) => f.trabajador !== trabajador).map((f) => (f.reemplaza_a === trabajador ? { ...f, reemplaza_a: null } : f)));

  const [nuevo, setNuevo] = useState('');
  const disponibles = opciones.personal.filter((p) => !filas.some((f) => f.trabajador === p.id));
  const faltaron = filas.filter((f) => f.asistencia === 'falto');
  const agregar = () => {
    const p = opciones.personal.find((x) => x.id === nuevo);
    if (!p) return;
    const reemplaza = faltaron.find((x) => !filas.some((f) => f.reemplaza_a === x.trabajador));
    setFilas((fs) => [...fs, {
      trabajador: p.id, nombre: p.nombre, puesto: p.puesto, asistencia: 'presente',
      rol: reemplaza ? 'reemplazo' : 'apoyo', reemplaza_a: reemplaza?.trabajador ?? null,
    }]);
    setNuevo('');
  };

  const estado = (f: FilaPersonal) => {
    if (!ini || !fin) return ASISTENCIA[f.asistencia];
    const h = horasDe(f, ini, fin);
    const extra = f.asistencia === 'tarde' ? `: ${f.hora ?? '—'}` : f.asistencia === 'salio_antes' ? `: ${f.hora ?? '—'}` : '';
    return typeof h === 'number' ? `${ASISTENCIA[f.asistencia]}${extra} · ${h.toLocaleString('es-BO')} h` : `${ASISTENCIA[f.asistencia]} · falta dato`;
  };

  return (
    <fieldset className="tn4-grupo tn4-ancho jt-personal" ref={ref}>
      <legend>Equipo y horas del turno</legend>
      <input type="hidden" name="equipo_id" value={equipo} />
      <input type="hidden" name="personal" value={JSON.stringify(paraEnviar(filas))} />

      <div className="jt-paso">
        <strong>1. Su equipo</strong>
        {opciones.equipos.length === 0
          ? <p className="ayuda">Esta línea no tiene equipos. Producción los arma en Catálogos → Planta → Personal; mientras tanto agregue a las personas abajo.</p>
          : (
            <select value={equipo} onChange={(e) => cambiarEquipo(e.target.value)} aria-label="Equipo de turno">
              <option value="">— Sin equipo —</option>
              {opciones.equipos.map((e) => (
                <option key={e.id} value={e.id}>{e.nombre} · {e.jefe.nombre}{e.id === opciones.mi_equipo ? ' (su equipo)' : ''}</option>
              ))}
            </select>
          )}
      </div>

      <div className="jt-paso">
        <strong>2. ¿Quiénes están hoy?</strong>
        <small className="ayuda">Todos cuentan el turno completo{ini && fin ? ` (${ini} a ${fin})` : ''}. Toque a una persona solo si algo cambió.</small>
        <ul className="jt-lista">
          {filas.map((f) => {
            const aviso = f.asistencia !== 'presente';
            return (
              <li key={f.trabajador} className={`jt-fila${aviso ? (f.asistencia === 'falto' ? ' falto' : ' aviso') : ''}`}>
                <button type="button" className="jt-fila-cabeza" aria-expanded={abierta === f.trabajador}
                  onClick={() => setAbierta(abierta === f.trabajador ? null : f.trabajador)}>
                  <span><b>{f.nombre}</b>
                    <small>{f.rol === 'reemplazo'
                      ? `Reemplazo de ${filas.find((x) => x.trabajador === f.reemplaza_a)?.nombre ?? '—'}`
                      : [ROL[f.rol], f.puesto, f.trabajador === opciones.mi_trabajador ? 'usted' : null].filter(Boolean).join(' · ')}</small>
                  </span>
                  <em>{estado(f)}</em>
                </button>
                {abierta === f.trabajador && (
                  <div className="jt-fila-detalle">
                    <div className="jt-chips" role="radiogroup" aria-label={`Asistencia de ${f.nombre}`}>
                      {(Object.keys(ASISTENCIA) as Asistencia[]).map((a) => (
                        <label key={a} className={f.asistencia === a ? 'activo' : undefined}>
                          <input type="radio" name={`asis_${f.trabajador}`} checked={f.asistencia === a}
                            onChange={() => actualizar(f.trabajador, { asistencia: a })} />{ASISTENCIA[a]}
                        </label>
                      ))}
                    </div>
                    {(f.asistencia === 'tarde' || f.asistencia === 'salio_antes') && (
                      <label>{f.asistencia === 'tarde' ? 'Hora en que llegó' : 'Hora en que salió'}
                        <input type="time" value={f.hora ?? ''} onChange={(e) => actualizar(f.trabajador, { hora: e.target.value || null })} />
                      </label>
                    )}
                    {f.asistencia === 'extra' && (
                      <label>Total de horas trabajadas
                        <input inputMode="decimal" value={f.horas ?? ''} placeholder="Ej. 10"
                          onChange={(e) => actualizar(f.trabajador, { horas: e.target.value === '' ? null : Number(e.target.value.replace(',', '.')) })} />
                      </label>
                    )}
                    {f.rol === 'reemplazo' && (
                      <label>Reemplaza a
                        <select value={f.reemplaza_a ?? ''} onChange={(e) => actualizar(f.trabajador, { reemplaza_a: e.target.value || null })}>
                          <option value="">— Elija —</option>
                          {faltaron.map((x) => <option key={x.trabajador} value={x.trabajador}>{x.nombre}</option>)}
                        </select>
                      </label>
                    )}
                    {(f.rol === 'reemplazo' || f.rol === 'apoyo') && (
                      <div className="jt-acciones">
                        <button type="button" className="boton secundario boton-chico"
                          onClick={() => actualizar(f.trabajador, f.rol === 'apoyo' ? { rol: 'reemplazo', reemplaza_a: faltaron[0]?.trabajador ?? null } : { rol: 'apoyo', reemplaza_a: null })}>
                          {f.rol === 'apoyo' ? 'Es reemplazo' : 'Es apoyo (no reemplaza)'}
                        </button>
                        <button type="button" className="boton secundario boton-chico" onClick={() => quitar(f.trabajador)}>Quitar</button>
                      </div>
                    )}
                  </div>
                )}
              </li>
            );
          })}
          {filas.length === 0 && <li className="ayuda">Elija el equipo o agregue a las personas.</li>}
        </ul>
        <div className="jt-agregar">
          <select value={nuevo} onChange={(e) => setNuevo(e.target.value)} aria-label="Agregar reemplazo o apoyo">
            <option value="">+ Agregar reemplazo o apoyo…</option>
            {disponibles.map((p) => <option key={p.id} value={p.id}>{p.nombre}{p.equipo ? ` · ${p.equipo}` : ''}{p.puesto ? ` · ${p.puesto}` : ''}</option>)}
          </select>
          <button type="button" className="boton secundario boton-chico" disabled={!nuevo} onClick={agregar}>Agregar</button>
        </div>
      </div>

      <div className="jt-resumen" aria-live="polite">
        <span><small>Horas-hombre previstas</small>
          <b>{resumen ? `${hhTexto(resumen.hh)} · ${resumen.personas} ${resumen.personas === 1 ? 'persona' : 'personas'}` : 'Elija el turno'}</b></span>
        {resumen && (resumen.faltas + resumen.reemplazos + resumen.atrasos > 0) && (
          <small>{[
            resumen.faltas ? `${resumen.faltas} ${resumen.faltas === 1 ? 'falta' : 'faltas'}` : null,
            resumen.reemplazos ? `${resumen.reemplazos} ${resumen.reemplazos === 1 ? 'reemplazo' : 'reemplazos'}` : null,
            resumen.atrasos ? `${resumen.atrasos} con otro horario` : null,
          ].filter(Boolean).join(' · ')}</small>
        )}
      </div>
      {resumen && resumen.errores.length > 0 && (
        <ul className="jt-errores">{resumen.errores.map((e) => <li key={e}>{e}</li>)}</ul>
      )}
    </fieldset>
  );
}

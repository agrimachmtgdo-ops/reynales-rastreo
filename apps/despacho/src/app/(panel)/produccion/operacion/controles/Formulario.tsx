'use client';
import { useState } from 'react';
import FormularioAccion from '@/componentes/FormularioAccion';
import { PLANTILLAS_CONTROL } from '@/lib/operacionTurno';
import { guardarControl, retirarControl } from '@/app/planta/accionesOperacion';

export interface ControlLista {
  id: string; linea_id: string; linea: string; equipo_id: string | null; equipo: string | null; nombre: string; unidad: string; instrumento: string; procedimiento: string; frecuencia_min: number | null; minimo: number | null; maximo: number | null;
  energia: boolean; vigente_desde: string; vigente_hasta: string | null; creado_por: string | null; motivo_retiro: string | null;
}
type Opcion = { id: string; nombre: string };
const t = (n: number | null | undefined) => (n == null ? '' : String(n).replace('.', ','));

function Campos({ lineas, equipos, c, base }: { lineas: Opcion[]; equipos: (Opcion & { linea_id: string })[]; c?: ControlLista; base?: { nombre: string; unidad: string; energia?: boolean } }) {
  const [linea, setLinea] = useState(c?.linea_id ?? (lineas.length === 1 ? lineas[0]!.id : ''));
  return (
    <div className="ot-campos">
      {c ? <input type="hidden" name="linea_id" value={c.linea_id} /> : <label>Línea *<select name="linea_id" required value={linea} onChange={(e) => setLinea(e.target.value)}><option value="">Elija la línea</option>{lineas.map((l) => <option key={l.id} value={l.id}>{l.nombre}</option>)}</select></label>}
      <label>Máquina<select name="equipo_id" defaultValue={c?.equipo_id ?? ''}><option value="">Toda la línea</option>{equipos.filter((e) => e.linea_id === linea).map((e) => <option key={e.id} value={e.id}>{e.nombre}</option>)}</select></label>
      <label>Parámetro *<input name="nombre" required minLength={2} maxLength={80} defaultValue={c?.nombre ?? base?.nombre} autoComplete="off" /></label>
      <label>Unidad *<input name="unidad" required maxLength={20} defaultValue={c?.unidad ?? base?.unidad} autoComplete="off" /></label>
      <label>Instrumento *<input name="instrumento" required minLength={2} maxLength={120} defaultValue={c?.instrumento} placeholder="Con qué se mide" autoComplete="off" /></label>
      <label>Documento que lo autoriza *<input name="procedimiento" required minLength={3} maxLength={200} defaultValue={c?.procedimiento} placeholder="Procedimiento o acta" autoComplete="off" /></label>
      <label>Mínimo aprobado<input name="minimo" inputMode="decimal" defaultValue={t(c?.minimo)} placeholder="Por aprobar" autoComplete="off" /></label>
      <label>Máximo aprobado<input name="maximo" inputMode="decimal" defaultValue={t(c?.maximo)} placeholder="Por aprobar" autoComplete="off" /></label>
      <label>Cada cuántos minutos<input name="frecuencia_min" inputMode="numeric" defaultValue={t(c?.frecuencia_min)} placeholder="Por aprobar" autoComplete="off" /></label>
      <fieldset className="ot-opciones ot-ancho"><legend className="solo-lector">Medidor</legend><label><input type="checkbox" name="energia" value="si" defaultChecked={c?.energia ?? base?.energia} /> Es la lectura de un medidor de energía instalado</label></fieldset>
    </div>
  );
}

/** Alta con las plantillas previstas. Ninguna trae límites ni frecuencia: los escribe quien los aprueba. */
export function NuevoControl({ lineas, equipos }: { lineas: Opcion[]; equipos: (Opcion & { linea_id: string })[] }) {
  const [base, setBase] = useState<(typeof PLANTILLAS_CONTROL)[number] | null>(null);
  const [abierto, setAbierto] = useState(false);
  return (<>
    <p className="ayuda">Previstos por Gerencia, por configurar. Elija uno para empezar; los límites y la frecuencia los aprueban Producción y Calidad.</p>
    <div className="ot-botones">{PLANTILLAS_CONTROL.map((p) => <button key={p.nombre} type="button" className="boton secundario" aria-pressed={base === p} onClick={() => { setBase(p); setAbierto(true); }}>{p.nombre}</button>)}
      <button type="button" className="boton secundario" onClick={() => { setBase(null); setAbierto(true); }}>Otro</button></div>
    {abierto && <FormularioAccion key={base?.nombre ?? 'otro'} accion={guardarControl.bind(null, null)} boton="Guardar el control" clase="ot-form"><Campos lineas={lineas} equipos={equipos} base={base ?? undefined} /></FormularioAccion>}
  </>);
}
export function EditarControl({ c, lineas, equipos }: { c: ControlLista; lineas: Opcion[]; equipos: (Opcion & { linea_id: string })[] }) {
  return (
    <div className="ot-enlaces">
      <details><summary>Cambiar</summary><FormularioAccion accion={guardarControl.bind(null, c.id)} boton="Guardar versión nueva" clase="ot-form"><p className="ayuda">Se cierra la versión actual y empieza una nueva. Las lecturas ya tomadas conservan los límites con que se midieron.</p><Campos lineas={lineas} equipos={equipos} c={c} /></FormularioAccion></details>
      <details><summary>Retirar</summary><FormularioAccion accion={retirarControl.bind(null, c.id)} boton="Retirar el control" claseBoton="boton peligro" clase="ot-form"><label>Motivo *<input name="motivo" required minLength={5} maxLength={300} autoComplete="off" /></label></FormularioAccion></details>
    </div>
  );
}

'use client';
import { useEffect, useRef, useState } from 'react';
import FormularioAccion from '@/componentes/FormularioAccion';
import type { ResultadoFormulario } from '@/componentes/errorCampo';
import { ESTADO_CONTEO, metodosConteo, sacosAPesar, type OpcionConteo } from '@/lib/confiabilidad';

type Accion = (previo: ResultadoFormulario | null, datos: FormData) => Promise<ResultadoFormulario>;
const HALLAZGO: OpcionConteo = { valor: 'hallazgo:otro', nombre: 'Otro', detalle: '', tipo: 'hallazgo', lote: false, estados: false, nominal: null, corregir: false };
const entero = (t: string) => (/^\d+$/.test(t.trim()) ? Number(t) : 0);

/** Anota lo contado. Pide solo los datos de lo que se eligió: silo, sacos, big bag o producto sin registro. */
export default function AnotarConteo({ accion, opciones, reconteo = false, ahora }: { accion: Accion; opciones: OpcionConteo[]; reconteo?: boolean; ahora: string }) {
  const caja = useRef<HTMLDivElement>(null);
  const [ubicado, setUbicado] = useState(''), [metodo, setMetodo] = useState(''), [responsable, setResponsable] = useState('');
  const [sanos, setSanos] = useState(''), [rotos, setRotos] = useState(''), [tabla, setTabla] = useState(''), [, repintar] = useState(0);
  const o = ubicado === HALLAZGO.valor ? HALLAZGO : opciones.find((x) => x.valor === ubicado) ?? null;
  const metodos = o ? metodosConteo(o, reconteo) : [];
  const unoPorUno = o?.tipo === 'big_bag' && metodo === 'balanza' && !reconteo;
  // Al guardar, el formulario se limpia. Queda quién cuenta y, con big bags, la ubicación: se anotan muchos seguidos.
  const sigue = useRef(false);
  useEffect(() => { sigue.current = unoPorUno; }, [unoPorUno]);
  useEffect(() => {
    const e = caja.current;
    const limpiar = () => { if (!sigue.current) { setUbicado(''); setMetodo(''); } setSanos(''); setRotos(''); setTabla(''); setTimeout(() => repintar((x) => x + 1)); };
    e?.addEventListener('reset', limpiar);
    return () => e?.removeEventListener('reset', limpiar);
  }, []);
  const grupo = (titulo: string, lista: OpcionConteo[]) => lista.length > 0 && <optgroup label={titulo}>{lista.map((x) => <option key={x.valor} value={x.valor}>{[x.nombre, x.detalle].filter(Boolean).join(' · ')}</option>)}</optgroup>;
  const nuevos = opciones.filter((x) => !x.corregir), pesar = sacosAPesar(entero(sanos) + entero(rotos));
  return (<div ref={caja}>
    <FormularioAccion accion={accion} boton={reconteo ? 'Anotar reconteo' : unoPorUno ? 'Anotar big bag' : 'Anotar'} clase="cf-conteo-form">
      <label>Qué se contó *<select name="ubicado" required value={ubicado} onChange={(e) => { setUbicado(e.target.value); setMetodo(''); }}><option value="" disabled>Elija</option>
        {grupo('Silos', nuevos.filter((x) => x.tipo === 'silo'))}{grupo('Sacos', nuevos.filter((x) => x.tipo === 'sacos'))}{grupo('Big bags', nuevos.filter((x) => x.tipo === 'big_bag'))}{grupo('Sin registro', nuevos.filter((x) => x.tipo === 'hallazgo'))}
        {grupo('Corregir lo ya anotado', opciones.filter((x) => x.corregir))}
        {!reconteo && <optgroup label="No está en la lista"><option value={HALLAZGO.valor}>Otro lote o producto sin registro</option></optgroup>}</select></label>
      {o && !reconteo && o.tipo === 'hallazgo' && <label>Código del lote o qué se halló *<input name="hallazgo" required minLength={3} maxLength={120} autoComplete="off" /></label>}
      {o && <label>Cómo se midió *<select name="metodo" required value={metodo} onChange={(e) => setMetodo(e.target.value)}><option value="" disabled>Elija</option>{metodos.map(([x, t]) => <option key={x} value={x}>{t}</option>)}</select></label>}
      {o && metodo && (<>
        {o.tipo === 'sacos' && (<>
          <label>Sacos sanos *<input name="sanos" required inputMode="numeric" autoComplete="off" value={sanos} onChange={(e) => setSanos(e.target.value)} /></label>
          <label>Sacos rotos *<input name="rotos" required inputMode="numeric" autoComplete="off" value={rotos} onChange={(e) => setRotos(e.target.value)} /></label>
          {metodo === 'balanza' && <label>Peso neto de todos (kg) *<input name="peso_real_kg" required inputMode="decimal" autoComplete="off" /></label>}
          {metodo === 'muestra' && (<>
            <label>Peso del saco vacío (kg) *<input name="saco_vacio_kg" required inputMode="decimal" autoComplete="off" placeholder="Ej. 0,12" /></label>
            <fieldset className="cf-muestras"><legend>{pesar > 0 ? `Peso de cada saco (${pesar}), con su envase` : 'Escriba primero cuántos sacos hay'}</legend>
              {Array.from({ length: pesar }, (_, i) => <label key={i}>Saco {i + 1}<input name={`muestra_${i}`} required inputMode="decimal" autoComplete="off" /></label>)}</fieldset></>)}
          {!reconteo && <><label>De esos, retenidos<input name="retenidos" inputMode="numeric" autoComplete="off" placeholder="0" /></label><label>De esos, reservados<input name="reservados" inputMode="numeric" autoComplete="off" placeholder="0" /></label></>}</>)}
        {o.tipo === 'silo' && metodo === 'altura' && (<>
          <label>Altura medida (m) *<input name="altura_m" required inputMode="decimal" autoComplete="off" placeholder="Ej. 3,20" /></label>
          <label>Tabla de calibración<input name="tabla_calibracion" maxLength={80} autoComplete="off" placeholder="Código y fecha" value={tabla} onChange={(e) => setTabla(e.target.value)} /></label>
          {tabla.trim() && <><label>Volumen según la tabla (m³) *<input name="volumen_m3" required inputMode="decimal" autoComplete="off" /></label>
            <label>Densidad (kg/m³) *<input name="densidad_kg_m3" required inputMode="decimal" autoComplete="off" /></label>
            <label>Origen de la densidad *<select name="densidad_fuente" required defaultValue=""><option value="" disabled>Elija</option><option value="medida">Medida en planta</option><option value="referencia">De referencia</option></select></label></>}</>)}
        {o.tipo === 'silo' && o.estados && metodo !== 'vacio' ? (
          <fieldset className="cf-muestras"><legend>Kg por estado de Calidad (hay más de uno)</legend>{Object.entries(ESTADO_CONTEO).map(([e, t]) => <label key={e}>{t}<input name={`estado_${e}`} inputMode="decimal" autoComplete="off" /></label>)}</fieldset>
        ) : ((o.tipo === 'silo' && metodo !== 'vacio' && !(metodo === 'altura' && tabla.trim())) || o.tipo === 'hallazgo' || (o.tipo === 'big_bag' && (metodo === 'visual' || (reconteo && metodo === 'balanza')))) && (
          <label>{metodo === 'balanza' ? 'Kg netos pesados *' : 'Kg estimados *'}<input name="kg" required inputMode="decimal" autoComplete="off" placeholder="Ej. 12.500" /></label>)}
        {o.tipo === 'big_bag' && o.lote && (metodo === 'unidades' || (reconteo && metodo === 'balanza')) && <label>Cuántos big bags hay *<input name="unidades" required inputMode="numeric" autoComplete="off" /></label>}
        {o.tipo === 'big_bag' && metodo === 'vacio' && <input type="hidden" name={o.lote ? 'unidades' : 'kg'} value="0" />}
        {unoPorUno && (<>
          <label>Etiqueta *<input name="etiqueta" required maxLength={40} autoComplete="off" /></label>
          <label>Peso bruto (kg) *<input name="bruto_kg" required inputMode="decimal" autoComplete="off" /></label>
          <label>Tara (kg) *<input name="tara_kg" required inputMode="decimal" autoComplete="off" /></label>
          <label>Estado de Calidad *<select name="estado_calidad" required defaultValue=""><option value="" disabled>Elija</option>{Object.entries(ESTADO_CONTEO).map(([e, t]) => <option key={e} value={e}>{t}</option>)}</select></label>
          <label>Reservado<select name="reservado" defaultValue=""><option value="">No</option><option value="si">Sí</option></select></label></>)}
        <label>Lugar{unoPorUno ? ' *' : ''}<input name="ubicacion" required={unoPorUno} maxLength={80} placeholder="Ej. Nave 1, estiba 3" /></label>
        <label>Quién contó *<input name="responsable" required minLength={3} maxLength={80} value={responsable} onChange={(e) => setResponsable(e.target.value)} /></label>
        {reconteo && <label>Hora del reconteo *<input type="datetime-local" name="contado_en" required defaultValue={ahora} max={ahora} /></label>}
        <label>Nota<input name="nota" maxLength={300} /></label></>)}
      {o?.tipo === 'silo' && metodo === 'altura' && !tabla.trim() && <p className="mz-gris cf-ancho">Sin tabla de calibración el resultado queda como estimado.</p>}
      {o?.tipo === 'sacos' && metodo === 'unidades' && <p className="mz-gris cf-ancho">Sin pesar, los kg salen del peso nominal y quedan como estimados.</p>}
    </FormularioAccion></div>);
}

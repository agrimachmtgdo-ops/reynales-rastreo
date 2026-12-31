'use client';
import { useState } from 'react';
import { NOMBRE_RESOLUCION } from '@/lib/calidadOperativa';
import { cerrarDesviacion, seguirDesviacion, vincularMuestras } from '../acciones';
import { useAvisoSalida, useBorrador } from '../borrador';
import { Adjuntos, AvisoBorrador, MensajeEnvio, Req, subirACalidad, useEnvio } from '../piezas';

const VACIO = { avisado: '', accion: '', sin: '' };

/** A quién se avisó, qué se hizo y con qué respaldo. Se puede anotar más de una vez. */
export function FormularioSeguimiento({ id, usuario, lote }: { id: string; usuario: string; lote: string | null }) {
  const { datos: d, cambiar, limpiar, sucio, recuperado } = useBorrador(`${usuario}:seguimiento:${id}`, VACIO);
  const salida = useAvisoSalida(sucio);
  const { estado, ocupado, enviar, error } = useEnvio();
  const [fotos, setFotos] = useState<File[]>([]);
  const guardar = () => {
    if (d.avisado.trim().length < 2) return error('Escriba a quién se avisó.');
    if (d.accion.trim().length < 5) return error('Escriba la acción tomada.');
    if (!fotos.length && d.sin.trim().length < 5) return error('Adjunte la evidencia o escriba por qué no la hay.');
    void enviar(async (avance) => seguirDesviacion(id, { avisado_a: d.avisado.trim(), accion: d.accion.trim(), evidencias: lote ? await subirACalidad(lote, 'desv', fotos, avance) : [], sin_evidencia: fotos.length ? null : d.sin.trim() }), () => { limpiar(); setFotos([]); });
  };
  return (
    <div className="cal-form">
      {salida}
      <AvisoBorrador recuperado={recuperado} descartar={limpiar} />
      <div className="cal-campos">
        <label><span className="etiqueta-campo">Persona avisada<Req /></span><input value={d.avisado} maxLength={80} disabled={ocupado} onChange={(e) => cambiar({ avisado: e.target.value })} placeholder="Nombre y función" /></label>
        <label><span className="etiqueta-campo">Acción tomada<Req /></span><input value={d.accion} maxLength={300} disabled={ocupado} onChange={(e) => cambiar({ accion: e.target.value })} placeholder="Ej. se subió la temperatura y se apartó el producto" /></label>
      </div>
      {lote && <Adjuntos titulo="Evidencia" archivos={fotos} cambiar={setFotos} maximo={4} pdf ocupado={ocupado} />}
      {!fotos.length && <label><span className="etiqueta-campo">{lote ? 'Si no hay evidencia, ¿por qué?' : 'Por qué no hay evidencia adjunta'}<Req /></span><input value={d.sin} maxLength={200} disabled={ocupado} onChange={(e) => cambiar({ sin: e.target.value })} />
        {!lote && <span className="ayuda-campo">La evidencia se adjunta cuando la muestra tiene lote.</span>}</label>}
      <MensajeEnvio estado={estado} />
      <div className="cal-pie"><button type="button" className="boton" disabled={ocupado} onClick={guardar}>{ocupado ? 'Guardando…' : 'Guardar seguimiento'}</button></div>
    </div>
  );
}

/** Cierre de Calidad: pide fundamento y no borra la prueba observada. */
export function FormularioCierre({ id }: { id: string }) {
  const { estado, ocupado, enviar, error } = useEnvio();
  const [resolucion, setResolucion] = useState('');
  const [motivo, setMotivo] = useState('');
  const salida = useAvisoSalida(motivo.trim() !== '' && estado?.tipo !== 'ok');
  const guardar = () => {
    if (!resolucion) return error('Elija cómo se cierra la desviación.');
    if (motivo.trim().length < 5) return error('Escriba el fundamento del cierre.');
    void enviar(() => cerrarDesviacion(id, resolucion, motivo.trim()));
  };
  return (
    <div className="cal-form">
      {salida}
      <div className="cal-campos">
        <label><span className="etiqueta-campo">Resolución<Req /></span><select value={resolucion} disabled={ocupado} onChange={(e) => setResolucion(e.target.value)}><option value="">— Elija —</option>{Object.entries(NOMBRE_RESOLUCION).map(([k, v]) => <option key={k} value={k}>{v}</option>)}</select></label>
        <label><span className="etiqueta-campo">Fundamento<Req /></span><input value={motivo} maxLength={300} disabled={ocupado} onChange={(e) => setMotivo(e.target.value)} /></label>
      </div>
      <MensajeEnvio estado={estado} />
      <div className="cal-pie"><button type="button" className="boton" disabled={ocupado} onClick={guardar}>{ocupado ? 'Guardando…' : 'Cerrar desviación'}</button></div>
    </div>
  );
}

/** Une al lote las muestras de sus turnos que se tomaron antes de que existiera. */
export function VincularMuestras({ lote, muestras }: { lote: string; muestras: { id: string; texto: string }[] }) {
  const { estado, ocupado, enviar, error } = useEnvio();
  const [elegidas, setElegidas] = useState<string[]>([]);
  if (!muestras.length) return <MensajeEnvio estado={estado} />;
  return (
    <div className="cal-form">
      <p className="mensaje-aviso">Hay {muestras.length === 1 ? 'una muestra' : `${muestras.length} muestras`} de sus turnos sin lote. Marque las que corresponden a este lote.</p>
      <div className="cal-opciones">{muestras.map((m) => <label key={m.id} className="cal-opcion"><input type="checkbox" checked={elegidas.includes(m.id)} disabled={ocupado} onChange={(e) => setElegidas((x) => (e.target.checked ? [...x, m.id] : x.filter((y) => y !== m.id)))} /><span>{m.texto}</span></label>)}</div>
      <MensajeEnvio estado={estado} />
      <div className="cal-pie"><button type="button" className="boton secundario" disabled={ocupado} onClick={() => (elegidas.length ? void enviar(() => vincularMuestras(lote, elegidas), () => setElegidas([])) : error('Marque al menos una muestra.'))}>Vincular a este lote</button></div>
    </div>
  );
}

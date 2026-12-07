'use client';
import { useRef, useState } from 'react';
import FormularioAccion from '@/componentes/FormularioAccion';
import { responder } from './acciones';

export type RespuestaRapida = { id: string; titulo: string; texto: string };
export type PrecioLista = { id: string; etiqueta: string; texto: string };

/**
 * «Responder al cliente» con respuestas rápidas (un clic, se puede editar antes de enviar) y el
 * precio de lista vigente (se inserta desde la lista, nunca escrito a mano).
 */
export default function Redactor({ conversacion, respuestas, precios, nombreContacto, yo }: {
  conversacion: string; respuestas: RespuestaRapida[]; precios: PrecioLista[]; nombreContacto: string; yo: string;
}) {
  const caja = useRef<HTMLTextAreaElement>(null);
  const [verPrecios, setVerPrecios] = useState(false);
  const insertar = (texto: string) => {
    const t = caja.current;
    if (!t) return;
    const inicio = t.selectionStart ?? t.value.length;
    const fin = t.selectionEnd ?? t.value.length;
    const antes = t.value.slice(0, inicio);
    const separador = antes && !/\s$/.test(antes) ? ' ' : '';
    t.value = antes + separador + texto + t.value.slice(fin);
    const pos = (antes + separador + texto).length;
    t.focus();
    t.setSelectionRange(pos, pos);
  };
  const llenar = (texto: string) => texto.replace(/\{nombre\}/g, nombreContacto || '').replace(/\{yo\}/g, yo || '').replace(/\s{2,}/g, ' ').replace(/ ,/g, ',');

  return (
    <>
      {(respuestas.length > 0 || precios.length > 0) && (
        <div className="wa-rapidas" role="group" aria-label="Respuestas rápidas">
          <span className="wa-rapidas-titulo">Respuestas rápidas:</span>
          {respuestas.map((r) => (
            <button key={r.id} type="button" className="wa-chip-rapida" title={llenar(r.texto)} onClick={() => insertar(llenar(r.texto))}>{r.titulo}</button>
          ))}
          {precios.length > 0 && (
            <button type="button" className="wa-chip-rapida precio" aria-expanded={verPrecios} onClick={() => setVerPrecios((v) => !v)}>+ Precio de lista</button>
          )}
        </div>
      )}
      {verPrecios && (
        <ul className="wa-lista-precios">
          {precios.map((p) => (
            <li key={p.id}><button type="button" onClick={() => { insertar(p.texto); setVerPrecios(false); }}>{p.etiqueta}</button></li>
          ))}
        </ul>
      )}
      <FormularioAccion accion={responder} boton="Enviar al cliente" clase="wa-form-responder">
        <input type="hidden" name="conversacion" value={conversacion} />
        <textarea ref={caja} name="texto" rows={3} maxLength={4096} placeholder="Escriba la respuesta al cliente…" aria-label="Respuesta al cliente" />
      </FormularioAccion>
    </>
  );
}

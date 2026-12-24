'use client';
import { useState } from 'react';
import FormularioAccion from '@/componentes/FormularioAccion';
import EstibajeCarga from '@/componentes/EstibajeCarga';
import { estibajeNuevo, revisarEstibaje, type Estibaje, type GrupoCarga, type OpcionesEstiba } from '@/lib/estibaLocal';
import { identificarEstibaje } from '../acciones';

/** Quién cargó una venta local que quedó sin anotar o, si ya está completa, un trabajo adicional hecho después. */
export default function Identificar({ nota, grupos, opciones, anterior }: {
  nota: string; /** Sacos por identificar. Vacío: solo trabajos adicionales. */ grupos: GrupoCarga[]; opciones: OpcionesEstiba; /** Carga de un día anterior: pide respaldo. */ anterior: boolean;
}) {
  const [valor, poner] = useState<Estibaje>(estibajeNuevo);
  const falta = grupos.length > 0;
  const r = revisarEstibaje(valor, grupos, opciones, falta);
  const error = r.error ?? (anterior && valor.observaciones.trim().length < 5 ? 'Escriba en observaciones quién lo confirmó o qué lo respalda.' : null);
  return (
    <FormularioAccion accion={identificarEstibaje.bind(null, nota)} boton="Registrar estibaje" cancelar botonApagado={error !== null}>
      <EstibajeCarga valor={valor} poner={poner} revision={r} grupos={grupos} opciones={opciones} titulo={falta ? 'Quién hizo la carga' : 'Trabajo adicional'} soloTrabajos={!falta}
        ayudaObservaciones={anterior ? 'Quién lo confirmó o qué lo respalda. Diga también si ya se pagó.' : undefined} />
      <input type="hidden" name="estibaje" value={JSON.stringify(r.datos)} />
      {error ? <p className="ayuda-campo">{error}</p> : null}
    </FormularioAccion>
  );
}

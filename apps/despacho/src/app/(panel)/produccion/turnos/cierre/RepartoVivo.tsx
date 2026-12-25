'use client';
import { useEffect, useState } from 'react';
import { leerKg } from '@/lib/pesos';
import { cantidadTexto, repartoDia, type UnidadBorrador } from '@/lib/borradorMermas';

interface TurnoReparto { turno_id: string; nombre: string; envasado_kg: number; guardado_en: string | null; cantidades: Record<string, number> }
interface MotivoReparto { nombre: string; unidad: UnidadBorrador; reproceso: boolean }

const kg = (n: number) => `${n.toLocaleString('es-BO', { maximumFractionDigits: 1 })} kg`;

/**
 * J3 (diseño «Jefe de turno J3 - cierre del día con quién pesó y reparto por borrador»): mientras se escriben los kg
 * pesados del día, muestra cómo se reparten entre los turnos según el borrador de cada jefe (o por lo envasado si
 * algún turno no lo dejó). Misma regla que registrar_cierre_dia en la base.
 */
export default function RepartoVivo({ formId, turnos, motivos, pesos: fijos }: { formId: string; turnos: TurnoReparto[]; motivos: Record<string, MotivoReparto>; pesos?: { motivo_id: string; kg: number }[] }) {
  const [escritos, setPesos] = useState<{ motivo_id: string; kg: number }[]>([]);
  useEffect(() => {
    const form = document.getElementById(formId) as HTMLFormElement | null;
    if (!form) return;
    const leer = () => {
      const lista: { motivo_id: string; kg: number }[] = [];
      for (const el of Array.from(form.querySelectorAll<HTMLInputElement>('input[name^="merma_"]'))) {
        const v = leerKg(el.value);
        if (v != null && !Number.isNaN(v) && v > 0) lista.push({ motivo_id: el.name.slice(6), kg: Math.round(v * 10) / 10 });
      }
      setPesos(lista);
    };
    leer();
    const alLimpiar = () => setTimeout(leer);
    form.addEventListener('input', leer);
    form.addEventListener('reset', alLimpiar);
    return () => { form.removeEventListener('input', leer); form.removeEventListener('reset', alLimpiar); };
  }, [formId]);

  const pesos = fijos ?? escritos; // con pesajes guardados no hay casillas que leer
  const r = repartoDia(turnos, pesos.map((p) => ({ ...p, reproceso: motivos[p.motivo_id]?.reproceso ?? false })));
  const sinBorrador = turnos.filter((t) => !t.guardado_en).map((t) => t.nombre);
  return (
    <section className="cd-tarjeta jb-reparto" aria-live="polite">
      <h2>Reparto entre los turnos <small>· {r.completo ? 'por el borrador de cada jefe' : 'por lo envasado'}</small></h2>
      {sinBorrador.length > 0 && (
        <p className="mensaje-aviso">Sin borrador de mermas: {sinBorrador.join(', ')}. Mientras falte, el peso del día se reparte por lo envasado de cada turno.</p>
      )}
      {r.filas.length === 0 ? <p className="ayuda">{fijos ? 'Agregue pesajes' : 'Escriba los kg pesados de cada motivo'}: aquí verá cuánto le toca a cada turno.</p> : (
        <div className="jb-tabla-envoltura">
          <table className="jb-tabla">
            <thead><tr><th>Motivo</th>{turnos.map((t) => <th key={t.turno_id}>{t.nombre}</th>)}</tr></thead>
            <tbody>
              {r.filas.map((f) => {
                const m = motivos[f.motivo_id];
                return (
                  <tr key={f.motivo_id}>
                    <th>{m?.nombre ?? 'Motivo'}{f.por === 'envasado' && r.completo ? <small> · sin borrador, por envasado</small> : null}</th>
                    {f.kg.map((k, i) => (
                      <td key={turnos[i]!.turno_id}>{kg(k)}{f.cantidades[i] != null && m ? <small>{cantidadTexto(f.cantidades[i]!, m.unidad)}</small> : null}</td>
                    ))}
                  </tr>
                );
              })}
              <tr className="jb-total"><th>Merma del turno</th>{r.mermaTurno.map((k, i) => <td key={turnos[i]!.turno_id}>{kg(k)}</td>)}</tr>
            </tbody>
          </table>
        </div>
      )}
    </section>
  );
}

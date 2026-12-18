'use client';
import { useEffect, useRef, useState } from 'react';
import { leerKg } from '@/lib/pesos';
import { avisoRendimiento } from '@/lib/cierreDia';

interface Props {
  /** id del formulario del cierre (el resumen va en la columna lateral, fuera del formulario). */
  formId: string;
  envasadoKg: number;
  /** Fase 2 (opción A): rendimiento de la línea (%); avisa si el día queda por debajo. */
  planPct?: number | null;
  /** motivo_id → grupo del cierre. */
  grupos: Record<string, 'descarte' | 'his_ext' | 'reproceso'>;
}

const kg = (n: number) => `${n.toLocaleString('es-BO', { maximumFractionDigits: 1 })} kg`;
const pct = (p: number, t: number) => (t > 0 ? `${(Math.round((p * 1000) / t) / 10).toLocaleString('es-BO')} %` : '—');

/** Resumen del día que se recalcula mientras el jefe escribe las mermas (salida = envasado + descarte + HIS-EXT). */
export default function ResumenVivo({ formId, envasadoKg, planPct, grupos }: Props) {
  const raiz = useRef<HTMLDivElement>(null);
  const [suma, setSuma] = useState({ descarte: 0, his_ext: 0, reproceso: 0 });
  useEffect(() => {
    const form = document.getElementById(formId) as HTMLFormElement | null;
    if (!form) return;
    const calcular = () => {
      const s = { descarte: 0, his_ext: 0, reproceso: 0 };
      for (const el of Array.from(form.querySelectorAll<HTMLInputElement>('input[name^="merma_"]'))) {
        const v = leerKg(el.value);
        const g = grupos[el.name.slice(6)];
        if (g && v != null && !Number.isNaN(v) && v > 0) s[g] += v;
      }
      setSuma(s);
    };
    calcular();
    const alLimpiar = () => setTimeout(calcular);
    form.addEventListener('input', calcular);
    form.addEventListener('reset', alLimpiar);
    return () => { form.removeEventListener('input', calcular); form.removeEventListener('reset', alLimpiar); };
  }, [formId, grupos]);
  const salida = envasadoKg + suma.descarte + suma.his_ext;
  const aviso = avisoRendimiento(envasadoKg, salida, planPct);
  const anchoEnv = salida > 0 ? (envasadoKg * 100) / salida : 100;
  const anchoHis = salida > 0 ? (suma.his_ext * 100) / salida : 0;
  return (
    <div ref={raiz} className="cd-resumen" aria-live="polite">
      <h2>Resumen del día</h2>
      <dl>
        <div><dt>Envasado (turnos del día)</dt><dd>{kg(envasadoKg)}</dd></div>
        <div><dt>+ Descarte</dt><dd className="rojo">{kg(suma.descarte)}</dd></div>
        <div><dt>+ HIS-EXT</dt><dd className="oro">{kg(suma.his_ext)}</dd></div>
        <div className="cd-total"><dt>= Salida de soya</dt><dd>{kg(salida)}</dd></div>
      </dl>
      {suma.reproceso > 0 && <p className="cd-nota">Reproceso {kg(suma.reproceso)}: vuelve a la línea, no suma a la salida.</p>}
      <div className="cd-barra" aria-hidden="true">
        <span className="env" style={{ width: `${anchoEnv}%` }} /><span className="his" style={{ width: `${anchoHis}%` }} /><span className="des" />
      </div>
      <p className="cd-nota">Envasado {pct(envasadoKg, salida)} · HIS-EXT {pct(suma.his_ext, salida)} · Descarte {pct(suma.descarte, salida)}</p>
      {aviso && (
        <p className="mensaje-aviso cd-aviso-rendimiento">
          Rendimiento del día {aviso.pct.toLocaleString('es-BO')} %, por debajo del {aviso.plan.toLocaleString('es-BO')} % de la línea
          ({kg(aviso.faltaKg)} menos de lo esperado). Revise las mermas antes de firmar.
        </p>
      )}
    </div>
  );
}

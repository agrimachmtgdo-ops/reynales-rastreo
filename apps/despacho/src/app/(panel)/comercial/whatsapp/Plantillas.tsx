'use client';
import { useMemo, useState } from 'react';
import FormularioAccion from '@/componentes/FormularioAccion';
import { enviarPlantilla, type Plantilla } from './acciones';

const cuerpoDe = (p: Plantilla | undefined) => p?.components?.find((c) => c.type?.toUpperCase() === 'BODY')?.text ?? '';
const CATEGORIA: Record<string, string> = { MARKETING: 'promoción', UTILITY: 'servicio', AUTHENTICATION: 'código' };

/** Elegir una plantilla aprobada por Meta, completar sus datos y ver cómo queda antes de enviar. */
export default function SelectorPlantilla({ conversacion, plantillas, nombreCliente }: { conversacion: string; plantillas: Plantilla[]; nombreCliente: string }) {
  const [clave, setClave] = useState('');
  const [valores, setValores] = useState<string[]>([]);
  const elegida = plantillas.find((p) => `${p.name}|${p.language}` === clave);
  const cuerpo = cuerpoDe(elegida);
  const n = useMemo(() => new Set([...cuerpo.matchAll(/\{\{(\d+)\}\}/g)].map((m) => m[1])).size, [cuerpo]);
  const vista = cuerpo.replace(/\{\{(\d+)\}\}/g, (_, i) => valores[Number(i) - 1] || `[dato ${i}]`);

  if (plantillas.length === 0) {
    return <p className="wa-ayuda">No hay plantillas aprobadas por Meta todavía. Se crean y aprueban en 360dialog; apenas estén aprobadas aparecen aquí.</p>;
  }
  return (
    <FormularioAccion accion={enviarPlantilla} boton="Enviar plantilla" clase="wa-form-plantilla">
      <input type="hidden" name="conversacion" value={conversacion} />
      <label>
        Plantilla aprobada
        <select name="plantilla" value={clave} onChange={(e) => { setClave(e.target.value); setValores([]); }}>
          <option value="" disabled>Elegir…</option>
          {plantillas.map((p) => (
            <option key={`${p.name}|${p.language}`} value={`${p.name}|${p.language}`}>
              {p.name.replace(/_/g, ' ')} · {p.language}{CATEGORIA[p.category] ? ` · ${CATEGORIA[p.category]}` : ''}
            </option>
          ))}
        </select>
      </label>
      {Array.from({ length: n }, (_, i) => (
        <label key={i}>
          Dato {i + 1}
          <input name={`p${i + 1}`} value={valores[i] ?? ''} maxLength={1000}
            placeholder={i === 0 ? nombreCliente : undefined}
            onChange={(e) => setValores((v) => { const c = [...v]; c[i] = e.target.value; return c; })} />
        </label>
      ))}
      {elegida && <div className="wa-vista-plantilla"><small>Así le llega al cliente:</small><p>{vista}</p></div>}
      {elegida?.category === 'MARKETING' && <p className="wa-ayuda">Es de promoción: Meta la cobra más cara que una de servicio.</p>}
    </FormularioAccion>
  );
}

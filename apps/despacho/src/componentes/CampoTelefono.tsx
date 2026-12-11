'use client';
import { useEffect, useRef, useState } from 'react';

/** Código de país del teléfono según el país. */
export const PREFIJO_PAIS: Record<string, string> = { BO: '+591', PE: '+51', CL: '+56' };
const EJEMPLO: Record<string, string> = { '+591': '71234567', '+51': '987654321', '+56': '912345678', '+57': '3001234567' };

/** Separa un número guardado en código de país y resto («+59171234567» → «+591», «71234567»). */
export function separarTelefono(numero: string | undefined, prefijoPorDefecto = '+591'): { prefijo: string; resto: string } {
  const n = (numero ?? '').trim();
  const conocido = Object.values(PREFIJO_PAIS).sort((a, b) => b.length - a.length).find((p) => n.startsWith(p));
  if (conocido) return { prefijo: conocido, resto: n.slice(conocido.length) };
  return { prefijo: prefijoPorDefecto, resto: n };
}

/**
 * Teléfono con el código de país a la vista. Envía el número en `name` y el código en `name_prefijo`;
 * el servidor los une antes de normalizar. Si se escribe un número completo con «+», se respeta.
 * Con `prefijo` el código lo decide el formulario (por ejemplo, el país del cliente); sin él, se elige aquí.
 */
export default function CampoTelefono({ name, valor, prefijo: prefijoExterno, ayudaId, etiqueta }: {
  name: string;
  valor?: string;
  prefijo?: string;
  ayudaId?: string;
  etiqueta: string;
}) {
  const inicial = separarTelefono(valor, prefijoExterno);
  const [propio, setPropio] = useState(inicial.prefijo);
  const prefijo = prefijoExterno ?? propio;
  const campo = useRef<HTMLInputElement>(null);

  useEffect(() => {
    const formulario = campo.current?.form;
    if (!formulario) return;
    const limpiar = () => setPropio(inicial.prefijo);
    formulario.addEventListener('reset', limpiar);
    return () => formulario.removeEventListener('reset', limpiar);
  }, [inicial.prefijo]);

  return (
    <>
      <span className="campo-prefijo">
        {prefijoExterno ? (
          <span className="prefijo" aria-hidden="true">{prefijo}</span>
        ) : (
          <select className="prefijo" value={propio} onChange={(e) => setPropio(e.target.value)} aria-label="Código de país">
            <option value="+591">+591</option><option value="+51">+51</option><option value="+56">+56</option>
          </select>
        )}
        <input ref={campo} name={name} inputMode="tel" autoComplete="off" placeholder={EJEMPLO[prefijo] ?? 'Número sin el código'}
          defaultValue={inicial.resto} aria-describedby={ayudaId} aria-label={`${etiqueta} (código ${prefijo})`} />
      </span>
      <input type="hidden" name={`${name}_prefijo`} value={prefijo} />
    </>
  );
}

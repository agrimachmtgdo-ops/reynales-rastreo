'use client';
import { useEffect, useRef, useState } from 'react';
import { normalizarTelefonoContacto, telefonoConCodigo } from '@/lib/telefonoContacto';
import { telefonoTieneChat } from '@/app/(panel)/catalogos/contactos';
import { nombrePais, prefijoTelefonoPais } from '@/lib/paises';

/**
 * Corrección 1 · teléfono del contacto: muestra cómo se guardará («+591 73355232») o el error
 * (Perú sin +51, número incompleto) mientras se escribe, y si ese número ya tiene conversación de WhatsApp.
 */
export default function CampoTelefonoContacto({ pais }: { pais?: string | null }) {
  // Cliente de otro país (no Bolivia ni Perú): la ayuda pide su código, por ejemplo +57 para Colombia.
  const prefijoOtro = pais && pais !== 'BO' && pais !== 'PE' ? prefijoTelefonoPais(pais) : '';
  const [valor, setValor] = useState('');
  const [chat, setChat] = useState<{ digitos: string; tiene: boolean } | null>(null);
  const campo = useRef<HTMLInputElement>(null);
  useEffect(() => {
    const formulario = campo.current?.form;
    if (!formulario) return;
    const limpiar = () => { setValor(''); setChat(null); };
    formulario.addEventListener('reset', limpiar);
    return () => formulario.removeEventListener('reset', limpiar);
  }, []);
  const r = normalizarTelefonoContacto(valor);
  const revisar = async () => {
    if (r.ok !== true || chat?.digitos === r.digitos) return;
    const tiene = await telefonoTieneChat(r.digitos).catch(() => false);
    setChat({ digitos: r.digitos, tiene });
  };
  return (
    <label>Teléfono o WhatsApp
      <input ref={campo} name="telefono" inputMode="tel" maxLength={25} placeholder={prefijoOtro ? `${prefijoOtro} y el número` : '71234567 o +51 955 120 044'} value={valor}
        aria-invalid={r.ok === false ? true : undefined} aria-describedby="ayuda-tel-contacto"
        onChange={(e) => setValor(e.target.value)} onBlur={revisar} />
      <span id="ayuda-tel-contacto" className={r.ok === false ? 'error-campo' : r.ok ? 'ayuda-campo texto-ok' : 'ayuda-campo'}>
        {r.ok === true
          ? `✓ Se guardará como ${telefonoConCodigo(r.digitos)}${chat?.digitos === r.digitos && chat.tiene ? ' · ya tiene conversación de WhatsApp' : ''}`
          : r.ok === false ? r.mensaje : prefijoOtro ? `Escriba el número con ${prefijoOtro} (${nombrePais(pais)}). 8 dígitos sin código → +591.` : '8 dígitos → se agrega +591 solo. Para Perú escriba +51.'}
      </span>
    </label>
  );
}

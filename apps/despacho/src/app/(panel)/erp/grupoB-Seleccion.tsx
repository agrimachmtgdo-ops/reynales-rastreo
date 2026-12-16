'use client';
import { useEffect, useRef, useState } from 'react';

/** Casilla «marcar todos» para la cabecera de una tabla: marca o desmarca las casillas `nombre` del mismo formulario. */
export function MarcarTodos({ nombre, etiqueta = 'Marcar todos' }: { nombre: string; etiqueta?: string }) {
  const ref = useRef<HTMLInputElement>(null);
  useEffect(() => {
    const el = ref.current;
    const form = el?.closest('form');
    if (!el || !form) return;
    const sincronizar = () => {
      const cajas = [...form.querySelectorAll<HTMLInputElement>(`input[type="checkbox"][name="${nombre}"]`)];
      const marcadas = cajas.filter((c) => c.checked).length;
      el.checked = cajas.length > 0 && marcadas === cajas.length;
      el.indeterminate = marcadas > 0 && marcadas < cajas.length;
    };
    sincronizar();
    form.addEventListener('change', sincronizar);
    return () => form.removeEventListener('change', sincronizar);
  }, [nombre]);
  return (
    <input ref={ref} type="checkbox" aria-label={etiqueta} title={etiqueta}
      onChange={(e) => {
        const form = e.currentTarget.closest('form');
        if (!form) return;
        form.querySelectorAll<HTMLInputElement>(`input[type="checkbox"][name="${nombre}"]`).forEach((c) => { c.checked = e.currentTarget.checked; });
        form.dispatchEvent(new Event('change', { bubbles: true }));
      }} />
  );
}

/**
 * Barra fija de selección: cuenta las casillas `nombre` marcadas en el formulario y suma su `data-monto`.
 * Solo aparece cuando hay algo marcado; dentro van los campos y el botón de enviar.
 */
export function BarraSeleccion({ nombre, singular, plural, children }: { nombre: string; singular: string; plural: string; children: React.ReactNode }) {
  const ref = useRef<HTMLDivElement>(null);
  const [cuenta, setCuenta] = useState(0);
  const [total, setTotal] = useState(0);
  useEffect(() => {
    const form = ref.current?.closest('form');
    if (!form) return;
    const leer = () => {
      const marcadas = [...form.querySelectorAll<HTMLInputElement>(`input[type="checkbox"][name="${nombre}"]:checked`)];
      setCuenta(marcadas.length);
      setTotal(marcadas.reduce((s, c) => s + (Number(c.dataset.monto) || 0), 0));
    };
    leer();
    form.addEventListener('change', leer);
    return () => form.removeEventListener('change', leer);
  }, [nombre]);
  return (
    <div ref={ref} className="erp-barra-seleccion" hidden={cuenta === 0} style={cuenta === 0 ? { display: 'none' } : undefined}>
      <span><strong>{cuenta}</strong> {cuenta === 1 ? singular : plural} · Bs {total.toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}</span>
      <div className="erp-barra-campos" style={{ display: 'flex', gap: 8, alignItems: 'center', flexWrap: 'wrap' }}>{children}</div>
    </div>
  );
}

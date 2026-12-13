'use client';
import Link from 'next/link';
import { startTransition, useActionState, useCallback, useEffect, useId, useRef, useState, type FormEvent } from 'react';

import { useErrorCampo, validarObligatorios, type ResultadoFormulario as Resultado } from './errorCampo';
import { inicialesCliente, tono } from '@/lib/pedidos';

/** Qué muestra el resumen lateral: se lee del formulario mientras se escribe. */
export interface ConfigResumen {
  /** Campo con el nombre grande (razón social, nombre, placa…). */
  nombre: string;
  /** Texto cuando el nombre está vacío («Nuevo cliente»). */
  sinNombre: string;
  /** Campos que van bajo el nombre, separados por «·». */
  sub?: string[];
  filas: { etiqueta: string; campo: string; vacio?: string; sufijo?: string; telefono?: boolean; resaltar?: boolean }[];
  /** Lista «Antes de guardar»: listo cuando todos sus campos tienen valor. */
  control: { texto: string; campos: string[]; opcional?: boolean }[];
  /** Texto visible por valor de un campo (radios cuyo valor es un código, p. ej. moneda «BOB» → «Bs»). */
  textos?: Record<string, Record<string, string>>;
  /** Dato grande bajo el nombre (p. ej. «•••• 1831» de una cuenta bancaria). */
  destacado?: { campo: string; prefijo?: string; vacio?: string };
  /** Clase extra del resumen (variante visual). */
  clase?: string;
}

type Valores = Record<string, string>;

/** Valor visible de un campo: texto de la opción en listas, valor marcado en radios, «sí» en casillas. */
function leerCampo(f: HTMLFormElement, n: string): string {
  const c = f.elements.namedItem(n);
  if (!c) return '';
  if (c instanceof RadioNodeList) {
    const marcado = Array.from(c).find((e) => (e as HTMLInputElement).checked) as HTMLInputElement | undefined;
    if (!marcado) return '';
    if (marcado.value === '__otra') return (f.elements.namedItem(`${n}_otra`) as HTMLInputElement | null)?.value.trim() ?? '';
    return marcado.value;
  }
  if (c instanceof HTMLSelectElement) return c.value ? (c.selectedOptions[0]?.text ?? '') : '';
  if (c instanceof HTMLInputElement && c.type === 'checkbox') return c.checked ? 'sí' : '';
  return (c as HTMLInputElement).value.trim();
}
const fechaCorta = (d: string) => (/^\d{4}-\d{2}-\d{2}$/.test(d) ? d.split('-').reverse().join('/') : d);

export default function FormularioCatalogo({
  accion,
  boton,
  cancelar,
  secciones = false,
  lateral,
  despues,
  children,
}: {
  accion: (previo: Resultado | null, datos: FormData) => Promise<Resultado>;
  boton: string;
  /** Enlace para salir sin guardar (formulario de edición). */
  cancelar?: string;
  /**
   * Diseño por secciones: los hijos traen sus propios fieldset (sin rejilla común) y el pie lleva
   * «Dato obligatorio», Cancelar y Guardar alineados. Cancelar sin enlace limpia y cierra el panel.
   */
  secciones?: boolean;
  /** Vista propia: tarjetas numeradas a la izquierda y resumen fijo con Guardar/Cancelar a la derecha. */
  lateral?: ConfigResumen;
  /** Contenido debajo del formulario en la columna izquierda (fuera del form, p. ej. documentos del cliente). */
  despues?: React.ReactNode;
  children: React.ReactNode;
}) {
  const [estado, enviar, pendiente] = useActionState(accion, null);
  const formulario = useRef<HTMLFormElement>(null);

  useEffect(() => {
    if (estado?.ok) formulario.current?.reset();
  }, [estado]);
  useErrorCampo(formulario, estado);

  // onSubmit en lugar de action=: React no vacía los campos si el guardado falla.
  function alEnviar(e: FormEvent<HTMLFormElement>) {
    e.preventDefault();
    if (!validarObligatorios(e.currentTarget)) return;
    const datos = new FormData(e.currentTarget);
    startTransition(() => enviar(datos));
  }

  const idForm = useId();
  const [valores, setValores] = useState<Valores>({});
  const campos = lateral ? [lateral.nombre, ...(lateral.sub ?? []), ...(lateral.destacado ? [lateral.destacado.campo] : []), ...lateral.filas.flatMap((x) => (x.telefono ? [x.campo, `${x.campo}_prefijo`] : [x.campo])), ...lateral.control.flatMap((x) => x.campos)] : [];
  const clave = campos.join('|');
  const textos = lateral?.textos;
  const leer = useCallback(() => {
    requestAnimationFrame(() => {
      const f = formulario.current;
      if (!f) return;
      setValores(Object.fromEntries(clave.split('|').filter(Boolean).map((n) => {
        const v = leerCampo(f, n);
        return [n, textos?.[n]?.[v] ?? v];
      })));
    });
  }, [clave, textos]);
  useEffect(() => { if (lateral) leer(); }, [lateral, leer, estado]);

  const mensaje = estado && <div role="status" className={estado.ok ? 'mensaje-ok' : 'mensaje-error'}>{estado.mensaje}</div>;

  if (lateral) {
    const nombre = valores[lateral.nombre] || '';
    const sub = (lateral.sub ?? []).map((n) => valores[n]).filter(Boolean).join(' · ');
    const valor = (x: ConfigResumen['filas'][number]) => {
      let t = valores[x.campo] ?? '';
      if (!t) return '';
      if (x.telefono) {
        const num = t.replace(/\s+/g, '');
        if (!num.startsWith('+')) t = `${valores[`${x.campo}_prefijo`] ?? ''} ${num.replace(/(\d{3})(?=\d{3,})/g, '$1 ')}`.trim();
      }
      return `${fechaCorta(t)}${x.sufijo ?? ''}`;
    };
    return (
      <div className="formulario-pedido formulario-catalogo-v2">
        <div className="campos-pedido">
          <form id={idForm} ref={formulario} onSubmit={alEnviar} noValidate onInput={leer} onChange={leer} onClick={leer}>
            {mensaje}
            <div className="form-secciones secciones-numeradas">{children}</div>
          </form>
          {despues}
        </div>
        <aside className={`lateral-pedido resumen-catalogo${lateral.clase ? ` ${lateral.clase}` : ''}`} aria-label="Resumen">
          <div className="tarjeta-resumen-pedido">
            <div className="cabeza-resumen" aria-live="polite">
              <span>Resumen</span>
              <div className="persona-resumen">
                <span className={`inicial-cliente tono-${tono(nombre || lateral.sinNombre)}`} aria-hidden="true">{nombre ? inicialesCliente(nombre) : '+'}</span>
                <span><strong>{nombre || lateral.sinNombre}</strong>{sub && <small>{sub}</small>}</span>
              </div>
              {lateral.destacado && (
                <p className="destacado-resumen">
                  {valores[lateral.destacado.campo] ? `${lateral.destacado.prefijo ?? ''}${valores[lateral.destacado.campo]}` : (lateral.destacado.vacio ?? '—')}
                </p>
              )}
            </div>
            <dl className="datos-resumen">
              {lateral.filas.map((x) => {
                const t = valor(x);
                return (
                  <div key={x.etiqueta}>
                    <dt>{x.etiqueta}</dt>
                    <dd className={t ? (x.resaltar ? 'resaltado' : undefined) : 'vacio'}>{t || x.vacio || '—'}</dd>
                  </div>
                );
              })}
            </dl>
            {lateral.control.length > 0 && (
              <div className="control-resumen">
                <span className="titulo-control">Antes de guardar</span>
                <ul>
                  {lateral.control.map((x) => {
                    const listo = x.campos.every((n) => valores[n]);
                    return <li key={x.texto} className={listo ? 'listo' : x.opcional ? 'opcional' : undefined}>{x.texto}{!listo && x.opcional && <span className="opcional"> (recomendado)</span>}</li>;
                  })}
                </ul>
              </div>
            )}
            <div className="acciones-resumen">
              <button className="boton" form={idForm} disabled={pendiente}>
                <svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"><path d="M5 12l5 5L20 7" /></svg>
                {pendiente ? 'Guardando…' : boton}
              </button>
              {cancelar && <Link href={cancelar} className="boton-cancelar">Cancelar</Link>}
              <p className="nota-obligatorio"><span className="obligatorio" aria-hidden="true">*</span> Dato obligatorio</p>
            </div>
          </div>
        </aside>
      </div>
    );
  }

  if (secciones) {
    return (
      <form ref={formulario} onSubmit={alEnviar} noValidate>
        {mensaje}
        <div className="form-secciones">{children}</div>
        <div className="pie-form pie-catalogo">
          <p className="nota-obligatorio"><span className="obligatorio" aria-hidden="true">*</span> Dato obligatorio</p>
          {cancelar ? (
            <Link href={cancelar} className="boton-cancelar">Cancelar</Link>
          ) : (
            <button type="button" className="boton-cancelar" disabled={pendiente}
              onClick={(e) => { formulario.current?.reset(); e.currentTarget.closest('details')?.removeAttribute('open'); }}>
              Cancelar
            </button>
          )}
          <button className="boton" disabled={pendiente}>{pendiente ? 'Guardando…' : boton}</button>
        </div>
      </form>
    );
  }

  return (
    <form ref={formulario} onSubmit={alEnviar} noValidate style={{ marginBottom: 16 }}>
      {mensaje}
      <div className="rejilla">{children}</div>
      <button className="boton" disabled={pendiente}>{pendiente ? 'Guardando…' : boton}</button>
      {cancelar && <Link href={cancelar} className="enlace-cancelar">Cancelar</Link>}
    </form>
  );
}

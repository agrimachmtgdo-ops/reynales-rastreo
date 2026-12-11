'use client';
import { startTransition, useActionState, useCallback, useEffect, useRef, useState, type FormEvent } from 'react';
import { useConfirmar } from './Confirmar';
import { esIrreversible, partirPregunta, verboAccion, type OpcionesConfirmar } from '@/lib/confirmacion';

import { useErrorCampo, validarObligatorios, type ResultadoFormulario as Resultado } from './errorCampo';

const ETAPAS_FINALES: Record<string, string> = { entregado: 'ENTREGADO', cancelado: 'CANCELADO' };

/**
 * Formulario genérico conectado a una acción de servidor, con mensaje de resultado.
 * Se envía con onSubmit (no con action=) para que React no vacíe los campos si hay un error:
 * solo se limpian cuando la acción termina bien.
 */
export default function FormularioAccion({
  accion,
  boton,
  children,
  claseBoton = 'boton',
  confirmarCierre = false,
  clase,
  cancelar = false,
  confirmar,
  id,
  botonApagado = false,
  campoMotivo = 'motivo',
  accionConfirmar,
}: {
  accion: (previo: Resultado | null, datos: FormData) => Promise<Resultado>;
  boton: string;
  children: React.ReactNode;
  claseBoton?: string;
  /** Pide confirmación y una nota obligatoria si la nueva etapa es Entregado o Cancelado. */
  confirmarCierre?: boolean;
  /** Clase del formulario (por ejemplo, un campo y su botón en una sola línea). */
  clase?: string;
  /** Muestra «Cancelar», que limpia el formulario y cierra el panel plegable que lo contiene. */
  cancelar?: boolean;
  /**
   * Pregunta antes de enviar con el diálogo compartido (C4). Un texto («Se anulará X. No se puede deshacer.
   * ¿Anular?») se parte en pregunta y consecuencia; o se pasan las opciones completas, incluido un motivo
   * obligatorio (que se envía en el campo `motivo`, o en `campoMotivo`).
   */
  confirmar?: string | OpcionesConfirmar;
  /** Texto del botón del diálogo cuando el botón no es un verbo («Descartada» → «Sí, marcar como descartada»). */
  accionConfirmar?: string;
  /** Nombre del campo donde va el motivo escrito en el diálogo (por defecto «motivo»). */
  campoMotivo?: string;
  /** id del formulario (un botón fuera de él puede enviarlo con form=). */
  id?: string;
  /** El botón queda apagado (por ejemplo, hasta elegir a quién enviar). */
  botonApagado?: boolean;
}) {
  // Si la acción falla sin responder (sin señal, servidor caído o error inesperado), se muestra
  // un mensaje en el formulario en lugar de la pantalla de error, y los datos escritos se conservan.
  const accionSegura = useCallback(async (previo: Resultado | null, datos: FormData): Promise<Resultado> => {
    try {
      return await accion(previo, datos);
    } catch (err) {
      // redirect() de Next se lanza como error: hay que dejarlo pasar.
      if (err && typeof err === 'object' && 'digest' in err && String((err as { digest: unknown }).digest).startsWith('NEXT_REDIRECT')) throw err;
      const sinSenal = typeof navigator !== 'undefined' && !navigator.onLine;
      return {
        ok: false,
        mensaje: sinSenal
          ? 'Sin conexión: no se guardó. Sus datos siguen en el formulario; vuelva a intentar cuando tenga señal.'
          : 'No se pudo guardar por un error inesperado. Sus datos siguen en el formulario; intente de nuevo.',
      };
    }
  }, [accion]);
  const [estado, enviar, pendiente] = useActionState(accionSegura, null);
  const formulario = useRef<HTMLFormElement>(null);
  const { pedir, dialogo } = useConfirmar();
  const [aviso, setAviso] = useState<string | null>(null);

  useEffect(() => {
    if (!estado?.ok) return;
    formulario.current?.reset();
    // Con «Cancelar» el formulario vive en un panel plegable: se cierra solo tras mostrar el «guardado».
    if (!cancelar) return;
    const panel = formulario.current?.closest('details');
    const t = window.setTimeout(() => panel?.removeAttribute('open'), 1500);
    return () => window.clearTimeout(t);
  }, [estado, cancelar]);
  useErrorCampo(formulario, estado);

  async function alEnviar(e: FormEvent<HTMLFormElement>) {
    e.preventDefault();
    const form = e.currentTarget;
    setAviso(null);
    if (!validarObligatorios(form)) return;
    const datos = new FormData(form);
    if (confirmar) {
      const opciones: OpcionesConfirmar = typeof confirmar === 'string'
        ? (() => {
          const { titulo, texto } = partirPregunta(confirmar, boton);
          return { titulo, texto: texto ?? undefined, accion: accionConfirmar ?? verboAccion(boton), peligro: esIrreversible(confirmar, claseBoton) };
        })()
        : confirmar;
      const r = await pedir(opciones);
      if (!r.ok) return;
      if (r.motivo != null) datos.set(campoMotivo, r.motivo);
    }
    if (confirmarCierre) {
      const final = ETAPAS_FINALES[String(datos.get('etapa') ?? '')];
      if (final) {
        const nota = String(datos.get('nota') ?? '').trim();
        if (!nota) {
          setAviso(`Para marcar ${final} a mano escriba una nota que explique el motivo (ej. "chofer confirmó por teléfono").`);
          (form.elements.namedItem('nota') as HTMLInputElement | null)?.focus();
          return;
        }
        const r = await pedir(final === 'ENTREGADO'
          ? { titulo: '¿Marcar el viaje como ENTREGADO?', texto: 'La app del chofer dejará de enviar ubicación. Esto no se puede deshacer.', accion: 'Sí, marcar entregado', peligro: true }
          : { titulo: '¿Cancelar este viaje?', texto: 'La app del chofer dejará de enviar ubicación. Esto no se puede deshacer.', accion: 'Sí, cancelar el viaje', peligro: true });
        if (!r.ok) return;
      }
    }
    startTransition(() => enviar(datos));
  }

  return (
    <form ref={formulario} id={id} onSubmit={alEnviar} noValidate className={clase}>
      {estado && <div role="status" className={estado.ok ? 'mensaje-ok' : 'mensaje-error'}>{estado.mensaje}</div>}
      {aviso && <div role="alert" className="mensaje-error">{aviso}</div>}
      {children}
      {cancelar ? (
        <div className="pie-form">
          <button type="button" className="boton-cancelar" disabled={pendiente}
            onClick={(e) => { formulario.current?.reset(); e.currentTarget.closest('details')?.removeAttribute('open'); }}>
            Cancelar
          </button>
          <button className={claseBoton} disabled={pendiente || botonApagado}>{pendiente ? 'Guardando…' : boton}</button>
        </div>
      ) : (
        <button className={claseBoton} disabled={pendiente || botonApagado}>{pendiente ? 'Procesando…' : boton}</button>
      )}
      {dialogo}
    </form>
  );
}

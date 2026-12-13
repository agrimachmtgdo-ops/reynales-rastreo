'use client';
import Link from 'next/link';
import { startTransition, useActionState, useRef, useState, type FormEvent } from 'react';
import { useErrorCampo, type ResultadoFormulario as Resultado } from './errorCampo';
import { avisoRubro, cuentaCalibres, errorRubro, numeroTexto, type RubroAcopio } from '@/lib/acopioCalidad';

const Req = () => <><span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span></>;

/**
 * Fase 1 · B · Muestra de calidad de una boleta (o de un microlote) en la tableta de recepción: un campo por rubro del
 * catálogo del producto (Materias primas → «Editar muestra») y la distribución por calibre en % de la muestra, con la
 * suma a la vista. Avisa antes de guardar con las mismas reglas que la base, que vuelve a revisar y redondea.
 */
export default function FormularioCalidadAcopio({ accion, uid, boletaId, microloteId, volver, rubros, clases, tolerancia, previos }: {
  accion: (previo: Resultado | null, datos: FormData) => Promise<Resultado>;
  uid: string; boletaId: string; microloteId: string | null; volver: string;
  rubros: RubroAcopio[]; clases: { id: string; codigo: string; nombre: string | null }[]; tolerancia: number;
  /** Valores del análisis vigente, para corregirlo (el nuevo lo reemplaza). */
  previos: { valores: Record<string, string>; calibres: Record<string, string> } | null;
}) {
  const [estado, enviar, pendiente] = useActionState(accion, null);
  const formulario = useRef<HTMLFormElement>(null);
  useErrorCampo(formulario, estado);
  const [valores, setValores] = useState<Record<string, string>>(previos?.valores ?? {});
  const [calibres, setCalibres] = useState<Record<string, string>>(previos?.calibres ?? {});

  const errores = rubros.map((r) => [r, errorRubro(r, valores[r.rubro])] as const);
  const filasCalibre = clases.map((c) => ({ codigo: c.codigo, pct: calibres[c.id] ?? '' }));
  const cuenta = cuentaCalibres(filasCalibre, tolerancia);
  const escritoCalibres = filasCalibre.some((x) => x.pct.trim() !== '');
  const primerError = errores.find(([, e]) => e)?.[1] ?? cuenta.error;
  const algo = Object.values(valores).some((x) => x.trim() !== '') || escritoCalibres;

  function alEnviar(e: FormEvent<HTMLFormElement>) {
    e.preventDefault();
    if (primerError) return;
    const datos = new FormData(e.currentTarget);
    startTransition(() => enviar(datos));
  }

  return (
    <form ref={formulario} onSubmit={alEnviar} noValidate className="rp-form">
      <input type="hidden" name="uid" value={uid} />
      <input type="hidden" name="boleta_id" value={boletaId} />
      {microloteId && <input type="hidden" name="microlote_id" value={microloteId} />}
      <input type="hidden" name="valores" value={JSON.stringify(valores)} />
      <input type="hidden" name="calibres" value={JSON.stringify(clases.map((c) => ({ clase_id: c.id, pct: calibres[c.id] ?? '' })))} />
      <div className="rp-columna">
        {estado && !estado.ok && <div role="alert" className="mensaje-error">{estado.mensaje}</div>}

        <fieldset className="rp-tarjeta rp-seccion">
          <legend className="rp-seccion-titulo"><strong>1 · Resultados de la muestra</strong>
            <small>Los rubros son los del producto en Catálogos → Planta → Materias primas («Editar muestra»). La aflatoxina se registra en cada microlote.</small></legend>
          {rubros.length === 0 && <p className="rp-ayuda">El producto no tiene rubros de muestra.</p>}
          <div className="ac-rubros">
            {errores.map(([r, error]) => (
              <label key={r.rubro} className="rp-campo">
                <span>{r.nombre} ({r.unidad}) {r.obligatorio && <Req />}</span>
                <input name={`valor_${r.rubro}`} inputMode="decimal" autoComplete="off" value={valores[r.rubro] ?? ''}
                  placeholder={`${numeroTexto(r.minimo)} a ${numeroTexto(r.maximo)}`}
                  aria-invalid={!!error && (valores[r.rubro] ?? '').trim() !== '' ? true : undefined}
                  onChange={(e) => setValores({ ...valores, [r.rubro]: e.target.value })} />
                {error && (valores[r.rubro] ?? '').trim() !== '' && <small className="rp-ayuda rojo">{error}</small>}
                {!error && (() => {
                  const aviso = avisoRubro(r, valores[r.rubro]);
                  return aviso && <small className={`rp-ayuda ${aviso.nivel === 'fuera' ? 'rojo' : 'oro'}`} role="status">{aviso.texto}</small>;
                })()}
              </label>
            ))}
          </div>
        </fieldset>

        {clases.length > 0 && (
          <fieldset className="rp-tarjeta rp-seccion">
            <legend className="rp-seccion-titulo"><strong>2 · Distribución por calibre <Req /></strong>
              <small>En % de la muestra. La suma debe dar 100 %{tolerancia > 0 ? ` (± ${numeroTexto(tolerancia)} puntos)` : ''}.</small></legend>
            <div className="ac-rubros">
              {clases.map((c) => (
                <label key={c.id} className="rp-campo">
                  <span>{c.codigo}{c.nombre ? ` · ${c.nombre}` : ''} (%)</span>
                  <input name={`calibre_${c.id}`} inputMode="decimal" autoComplete="off" value={calibres[c.id] ?? ''} placeholder="0"
                    onChange={(e) => setCalibres({ ...calibres, [c.id]: e.target.value })} />
                </label>
              ))}
            </div>
            <p className={`rp-ayuda ${cuenta.error && escritoCalibres ? 'rojo' : 'verde'}`} role="status">
              {cuenta.error && escritoCalibres ? cuenta.error : `Suma: ${numeroTexto(cuenta.suma)} %`}</p>
          </fieldset>
        )}

        <fieldset className="rp-tarjeta rp-seccion">
          <label className="rp-campo rp-crece"><span>Observaciones</span>
            <input name="observaciones" maxLength={300} placeholder="Opcional (por ejemplo, peso de la muestra)" /></label>
        </fieldset>
      </div>

      <aside className="rp-lateral">
        <div className="rp-resumen">
          <div className="rp-resumen-cabeza">
            <small>{microloteId ? 'Calidad del microlote' : 'Calidad de la boleta'}</small>
            <strong>{previos ? 'Corrección' : 'Muestra nueva'}</strong>
            <span>{previos ? 'Reemplaza al análisis vigente, que queda guardado.' : 'Con quién y cuándo queda registrado.'}</span>
          </div>
          {primerError && algo && <div className="rp-faltan" role="status"><strong>Para guardar falta:</strong><small>{primerError}</small></div>}
          <div className="rp-resumen-botones">
            <button className="boton" disabled={pendiente || !!primerError}>{pendiente ? 'Guardando…' : 'Guardar calidad'}</button>
            <Link href={volver} className="boton-cancelar">Cancelar</Link>
          </div>
        </div>
      </aside>
    </form>
  );
}

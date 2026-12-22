import FormularioAccion from '@/componentes/FormularioAccion';
import { Req } from '@/componentes/Obligatorio';
import { pedirExcepcion, resolverExcepcion } from '@/app/(panel)/misiones/acciones';
import { estadoExcepcion, HORAS_EXCEPCION, TIPO_EXCEPCION, type ExcepcionCamion } from '@/lib/seguimiento';
import { fechaHoraBolivia } from '@/lib/programa';

/**
 * Excepciones al seguimiento por aplicación (F0-B): sin cobertura o seguimiento manual, con motivo y vencimiento.
 * Las pide logística y las autoriza gerencia; mientras no se autorizan, los avisos siguen.
 */
export default function ExcepcionesCamion({
  asignacionId, misionId, excepciones, puedePedir, enViaje,
}: {
  asignacionId: string;
  misionId: string;
  excepciones: ExcepcionCamion[];
  puedePedir: boolean;
  /** Antes de la salida solo se puede pedir seguimiento manual. */
  enViaje: boolean;
}) {
  const ahora = Date.now();
  const viva = excepciones.find((e) => (e.estado === 'pedida' || e.estado === 'autorizada') && Date.parse(e.vence_en) > ahora);
  const autoriza = viva?.puede_autorizar === true;
  const tipos = enViaje ? (['sin_cobertura', 'manual'] as const) : (['manual'] as const);
  return (
    <div className="seguimiento-excepciones">
      {excepciones.length > 0 && (
        <ul className="seguimiento-contactos">
          {excepciones.map((e) => (
            <li key={e.id} className={e === viva ? undefined : 'anulado'}>
              <p><strong>{TIPO_EXCEPCION[e.tipo]} · {estadoExcepcion(e, ahora)}</strong> · hasta {fechaHoraBolivia(e.vence_en)}</p>
              <p>{e.motivo}</p>
              <p className="ayuda">
                {[`pidió ${e.pidio ?? 'un usuario'} ${fechaHoraBolivia(e.pedida_en)}`,
                  e.resuelta_en && e.resolvio ? `resolvió ${e.resolvio} ${fechaHoraBolivia(e.resuelta_en)}` : null, e.respuesta].filter(Boolean).join(' · ')}
              </p>
            </li>
          ))}
        </ul>
      )}
      {viva && (autoriza || puedePedir) && (
        <div className="seguimiento-acciones no-imprimir">
          {viva.estado === 'pedida' && autoriza && (
            <>
              <FormularioAccion accion={resolverExcepcion.bind(null, viva.id, misionId, 'autorizada')} boton="Autorizar" claseBoton="boton boton-chico"
                confirmar={`¿Autorizar «${TIPO_EXCEPCION[viva.tipo]}» hasta ${fechaHoraBolivia(viva.vence_en)}?`} accionConfirmar="Sí, autorizar">{null}</FormularioAccion>
              <FormularioAccion accion={resolverExcepcion.bind(null, viva.id, misionId, 'rechazada')} boton="Rechazar" claseBoton="boton secundario boton-chico"
                confirmar={{ titulo: '¿Rechazar la excepción?', texto: 'El camión sigue con los avisos normales.', accion: 'Sí, rechazar', motivo: { etiqueta: '¿Por qué se rechaza?', minimo: 10 } }}>{null}</FormularioAccion>
            </>
          )}
          <FormularioAccion accion={resolverExcepcion.bind(null, viva.id, misionId, 'retirada')} boton="Retirar excepción" claseBoton="boton-texto"
            confirmar="El camión vuelve a los avisos por aplicación. ¿Retirar la excepción?" accionConfirmar="Sí, retirar">{null}</FormularioAccion>
        </div>
      )}
      {!viva && puedePedir && tipos.map((tipo) => (
        <details className="agregar no-imprimir" key={tipo}>
          <summary>{tipo === 'manual' ? 'Pedir seguimiento manual' : 'Pedir excepción por falta de cobertura'}</summary>
          <p className="ayuda">
            {tipo === 'manual'
              ? 'Úselo si el chofer no puede usar la aplicación. Gerencia lo autoriza; el camión se comprueba por teléfono.'
              : 'Úselo si el tramo no tiene señal. Gerencia lo autoriza; al vencer vuelven los avisos.'}
          </p>
          <FormularioAccion accion={pedirExcepcion.bind(null, asignacionId, misionId, tipo)} boton="Pedir autorización" cancelar>
            <label>Motivo<Req /><input name="motivo" required minLength={10} maxLength={300} placeholder={tipo === 'manual' ? 'Ej. El teléfono del chofer no es Android' : 'Ej. Tramo Entre Ríos sin antenas'} /></label>
            <label>Vale por<Req />
              <select name="horas" defaultValue={String(HORAS_EXCEPCION[tipo][1])}>
                {HORAS_EXCEPCION[tipo].map((h) => <option key={h} value={h}>{h} horas</option>)}
              </select>
            </label>
          </FormularioAccion>
        </details>
      ))}
    </div>
  );
}

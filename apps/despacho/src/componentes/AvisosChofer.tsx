import FormularioAccion from '@/componentes/FormularioAccion';
import { enviarAvisoChofer } from '@/app/(panel)/misiones/acciones';
import { formatoHora } from '@/lib/tipos';

export interface AvisoChofer {
  id: string;
  asignacion_id: string;
  texto: string;
  origen: 'despacho' | 'sistema';
  creado_en: string;
  recibido_en: string | null;
  entendido_en: string | null;
}

/** Minutos sin «Entendido» para pedir que se llame al chofer. */
export const MINUTOS_SIN_ENTENDIDO = 15;

export const AVISOS_RAPIDOS = ['Llame a despacho', 'Cambió el punto de transbordo', 'Espere en el lugar'];

function estado(av: AvisoChofer, ahora: number) {
  if (av.entendido_en) return { texto: `Entendido ${formatoHora(av.entendido_en)}`, clase: 'aviso-ok' };
  const min = Math.floor((ahora - Date.parse(av.creado_en)) / 60000);
  if (min >= MINUTOS_SIN_ENTENDIDO) return { texto: `Sin «Entendido» hace ${min} min: llame al chofer`, clase: 'aviso-alerta' };
  return av.recibido_en
    ? { texto: `Llegó al teléfono ${formatoHora(av.recibido_en)}`, clase: 'aviso-espera' }
    : { texto: 'Enviado, todavía no llega al teléfono', clase: 'aviso-espera' };
}

/** Avisos de despacho a un camión: los últimos con su estado y el formulario para enviar uno nuevo. */
export default function AvisosChofer({
  asignacionId, misionId, avisos, puedeEnviar, abierto, telefono,
}: {
  asignacionId: string;
  misionId: string;
  avisos: AvisoChofer[];
  puedeEnviar: boolean;
  abierto: boolean;
  telefono: string | null;
}) {
  if (!abierto && avisos.length === 0) return null;
  const ahora = Date.now();
  const sinLeer = avisos.some((av) => estado(av, ahora).clase === 'aviso-alerta');
  return (
    <details className={`avisos-chofer no-imprimir${avisos.length === 0 ? ' vacio' : ''}`} open={sinLeer || undefined}>
      <summary>
        Avisos al chofer{avisos.length > 0 ? ` (${avisos.length})` : ''}
        {sinLeer
          ? <span className="aviso-alerta"> · sin «Entendido»</span>
          : <span className="detalle-avisos">
              {avisos.length === 0 ? '· ninguno enviado' : `· último ${formatoHora(avisos[0]?.creado_en ?? null)}`}
              {abierto && puedeEnviar ? ' · toque para enviar uno' : ''}
            </span>}
      </summary>
      {avisos.length > 0 && (
        <ul className="lista-avisos">
          {avisos.slice(0, 5).map((av) => {
            const e = estado(av, ahora);
            return (
              <li key={av.id}>
                <span className="detalle">{formatoHora(av.creado_en)}{av.origen === 'sistema' ? ' · automático' : ''}</span>{' '}
                «{av.texto}» <span className={e.clase}>{e.texto}</span>
                {e.clase === 'aviso-alerta' && telefono && (
                  <> · <a href={`tel:${telefono.replace(/[^0-9+]/g, '')}`}>Llamar</a></>
                )}
              </li>
            );
          })}
        </ul>
      )}
      {abierto && puedeEnviar && (
        <FormularioAccion accion={enviarAvisoChofer.bind(null, asignacionId, misionId)} boton="Enviar aviso" claseBoton="boton boton-chico">
          <label>
            Aviso rápido
            <select name="aviso_rapido" defaultValue="">
              <option value="">— Escribir uno propio —</option>
              {AVISOS_RAPIDOS.map((t) => <option key={t} value={t}>{t}</option>)}
            </select>
          </label>
          <label>
            O escriba el aviso (hasta 200 caracteres)
            <textarea name="aviso" maxLength={200} rows={2} placeholder="Ej.: Descargue en el almacén 2, puerta lateral." />
          </label>
          <span className="ayuda-campo">El chofer lo lee con el camión detenido y toca «Entendido». Si no lo hace en {MINUTOS_SIN_ENTENDIDO} min, aquí se marca en rojo.</span>
        </FormularioAccion>
      )}
    </details>
  );
}

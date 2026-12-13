import Link from 'next/link';
import { detallesTurno, ordenarTurno, plazoTexto, resumenTurno, tituloTurno, type FilaTurno } from '@/lib/atencionComercial';
import RegistrarLlamada from './RegistrarLlamada';

/**
 * B1 · «Mi turno», arriba de la bandeja (wa_mi_turno): las solicitudes abiertas de la usuaria por vencimiento, las
 * «por revisar» y el aviso «Te llegó por relevo». Gerencia ve todas, con filtro por persona y «Sin responsable».
 */
export default function MiTurno({
  filas, verTodo, persona, equipo, error,
}: {
  filas: FilaTurno[];
  verTodo: boolean;
  /** Filtro de gerencia: '' (todas), 'sin' (sin responsable) o el id de una persona. */
  persona: string;
  equipo: { id: string; nombre: string }[];
  error?: string | null;
}) {
  if (error) return null;
  const lista = ordenarTurno(persona === 'sin' ? filas.filter((f) => !f.responsable_id) : filas);
  const r = resumenTurno(lista);
  const primeras = lista.slice(0, 6);
  const resto = lista.slice(6);
  return (
    <section className="ac-turno" aria-label="Mi turno">
      <header className="ac-turno-cab">
        <h2>{verTodo ? 'Turno del equipo' : 'Mi turno'}</h2>
        <span className="ac-turno-resumen">
          {r.total === 0 ? 'Nada pendiente' : [`${r.total} abierta${r.total === 1 ? '' : 's'}`,
            r.atrasadas ? `${r.atrasadas} atrasada${r.atrasadas === 1 ? '' : 's'}` : null,
            r.relevo ? `${r.relevo} por relevo` : null,
            r.porRevisar ? `${r.porRevisar} por revisar` : null].filter(Boolean).join(' · ')}
        </span>
        {verTodo && (
          <form className="ac-turno-filtro" action="/comercial/whatsapp">
            <label>
              <span className="sr-only">Persona</span>
              <select name="turno" defaultValue={persona}>
                <option value="">Todas las personas</option>
                <option value="sin">Sin responsable</option>
                {equipo.map((m) => <option key={m.id} value={m.id}>{m.nombre}</option>)}
              </select>
            </label>
            <button className="boton secundario">Ver</button>
          </form>
        )}
      </header>
      {lista.length === 0 ? (
        <p className="wa-ayuda">{verTodo ? 'No hay solicitudes abiertas con este filtro.' : 'No tiene solicitudes abiertas. Las nuevas aparecen aquí cuando un cliente pide precio, pedido o información.'}</p>
      ) : (
        <ul className="ac-turno-lista">
          {primeras.map((f) => <FilaMiTurno key={f.solicitud_id ?? `r-${f.conversacion_id}`} f={f} verTodo={verTodo} />)}
        </ul>
      )}
      {resto.length > 0 && (
        <details className="ac-turno-mas">
          <summary>Ver {resto.length} más</summary>
          <ul className="ac-turno-lista">
            {resto.map((f) => <FilaMiTurno key={f.solicitud_id ?? `r-${f.conversacion_id}`} f={f} verTodo={verTodo} />)}
          </ul>
        </details>
      )}
      <RegistrarLlamada />
    </section>
  );
}

function FilaMiTurno({ f, verTodo }: { f: FilaTurno; verTodo: boolean }) {
  const plazo = plazoTexto(f.minutos_restantes, f.estado);
  const href = f.conversacion_id ? `/comercial/whatsapp?c=${f.conversacion_id}` : '/comercial/llamadas';
  const detalles = detallesTurno(f);
  return (
    <li>
      <Link href={href} className={`ac-turno-fila ${plazo.tono}${f.tipo === 'por_revisar' ? ' revisar' : ''}`}>
        <span className="ac-turno-principal">
          <strong>{f.contacto ?? 'Contacto'}</strong>
          <small>{tituloTurno(f)}{verTodo ? ` · ${f.responsable ?? 'sin responsable'}` : ''}</small>
        </span>
        <span className={`ac-plazo ${plazo.tono}`}>{plazo.texto}</span>
        <span className="ac-turno-accion">{f.proxima_accion}</span>
        {detalles.length > 0 && <span className="ac-turno-detalles">{detalles.map((d) => <em key={d} className={d === 'Te llegó por relevo' ? 'relevo' : undefined}>{d}</em>)}</span>}
      </Link>
    </li>
  );
}

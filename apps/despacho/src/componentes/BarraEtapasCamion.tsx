import Link from 'next/link';
import FormularioAccion from './FormularioAccion';
import { duracion, numeroActual, type AccionEtapa, type EstadoEtapa, type ResumenEtapas } from '@/lib/etapasCamion';
import type { ResultadoFormulario as Resultado } from './errorCampo';

const ZONA = 'America/La_Paz';
const dia = (iso: string) => new Date(iso).toLocaleDateString('en-CA', { timeZone: ZONA });
/** «19:27» si es de hoy; «16/12 19:27» si no. */
function cuando(iso: string | null): string {
  if (!iso) return '';
  const hora = new Date(iso).toLocaleTimeString('es-BO', { timeZone: ZONA, hour: '2-digit', minute: '2-digit', hour12: false });
  const d = dia(iso);
  return d === dia(new Date().toISOString()) ? hora : `${d.slice(8)}/${d.slice(5, 7)} ${hora}`;
}

const MARCA: Record<EstadoEtapa, string> = { hecha: '✓', actual: '', atascada: '!', saltada: '!', omitida: '–', pendiente: '' };
const LECTOR: Record<EstadoEtapa, string> = {
  hecha: 'cumplido', actual: 'paso actual', atascada: 'paso actual, fuera de plazo', saltada: 'no se registró',
  omitida: 'no aplica', pendiente: 'pendiente',
};
const ANCLA: Record<Exclude<AccionEtapa, null | 'llegada'>, { texto: string; ancla: string }> = {
  inspeccion: { texto: 'Inspeccionar', ancla: '#paso-inspeccion' },
  carga: { texto: 'Cargar lotes y cuadrilla', ancla: '#paso-lotes' },
  cierre: { texto: 'Registrar balanza y cerrar', ancla: '#paso-cierre' },
};

/**
 * Barra de etapas del camión (9 pasos en el tramo 1, 5 en el tramo 2), con la línea del paso actual y su botón.
 * Verde cumplido, dorado paso actual, rojo atascado o no registrado, gris pendiente; rayado = registrado después.
 */
export default function BarraEtapasCamion({
  resumen,
  fichaAlmacen,
  marcarLlegada,
}: {
  resumen: ResumenEtapas;
  /** Ruta de la ficha del camión en Almacén para los botones («» si ya estamos en ella). */
  fichaAlmacen: string;
  /** Acción para «Marcar llegada» (null si la persona no puede marcarla). */
  marcarLlegada: ((previo: Resultado | null, datos: FormData) => Promise<Resultado>) | null;
}) {
  const { pasos, actual, saltados } = resumen;
  const n = numeroActual(resumen);
  return (
    <div className="etapas-camion">
      <p className="etapas-camion-compacta" aria-hidden="true">
        {actual ? <>Paso {n} de {pasos.length} · <strong>{actual.texto}</strong></> : <>Paso {pasos.length} de {pasos.length} · <strong>{pasos.at(-1)?.texto}</strong></>}
      </p>
      <ol className="etapas-camion-barra" aria-label="Etapas del camión">
        {pasos.map((p, i) => (
          <li key={p.id} className={`${p.estado}${p.tardio ? ' tardio' : ''}`} aria-current={p.estado === 'actual' || p.estado === 'atascada' ? 'step' : undefined}
            title={[p.texto, p.hora && cuando(p.hora), p.quien && `por ${p.quien}`, p.tardio && 'registrado después'].filter(Boolean).join(' · ')}>
            <span className="marca" aria-hidden="true">{MARCA[p.estado] || i + 1}</span>
            <span className="nombre">{p.texto}</span>
            {p.estado === 'hecha' && p.hora && <span className="hora">{cuando(p.hora)}</span>}
            {(p.nota || p.tardio) && <span className="nota">{p.nota ?? 'registrado después'}</span>}
            <span className="visualmente-oculto"> ({LECTOR[p.estado]}{p.tardio ? ', registrado después' : ''})</span>
          </li>
        ))}
      </ol>
      {saltados.length > 0 && (
        <p className="etapas-camion-aviso" role="status">
          <strong>No se registró:</strong> {saltados.join(', ')}. El camión siguió sin estos pasos: registre los datos que faltan.
        </p>
      )}
      {actual && (
        <div className={`etapas-camion-actual${actual.atascado ? ' atascado' : ''}`}>
          <p>
            <strong>{actual.atascado ? 'Atascado' : 'Paso actual'}: {actual.texto}</strong>
            {actual.desde && <> · {actual.atascado ? 'esperado desde' : 'desde'} {cuando(actual.desde)} (hace {duracion(Date.parse(actual.desde), Date.now())})</>}
            {actual.falta && <><br />{actual.falta}</>}
          </p>
          {actual.accion === 'llegada' && marcarLlegada && (
            <FormularioAccion accion={marcarLlegada} boton="Marcar llegada" clase="form-llego no-imprimir"><span hidden /></FormularioAccion>
          )}
          {actual.accion && actual.accion !== 'llegada' && (
            <Link className="boton no-imprimir" href={`${fichaAlmacen}${ANCLA[actual.accion].ancla}`}>{ANCLA[actual.accion].texto}</Link>
          )}
        </div>
      )}
    </div>
  );
}

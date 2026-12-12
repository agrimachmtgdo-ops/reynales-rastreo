'use client';
import Link from 'next/link';
import { useEffect, useState } from 'react';
import { consultarPlazo } from '@/app/(panel)/pedidos/acciones';
import { diaCorto, nivelPlazo, textoDiasRecepcion, type Plazo } from '@/lib/nuevoPedido';

/**
 * Plazo del pedido (paso 3): hasta cuándo puede llegar (días en que recibe el cliente, domingos y feriados
 * del país del destino), cuántos días de viaje tiene la ruta y cuál es el último día en que la planta carga.
 * Solo avisa: no impide guardar.
 */
export default function AvisoPlazo({ cliente, destino, fechaLimite }: { cliente: string | null; destino: string; fechaLimite: string }) {
  const [plazo, setPlazo] = useState<Plazo | null>(null);
  const [cargando, setCargando] = useState(false);

  useEffect(() => {
    if (!destino || !fechaLimite) { setPlazo(null); return; }
    let vigente = true;
    setCargando(true);
    const t = setTimeout(() => {
      consultarPlazo(cliente, destino, fechaLimite)
        .then((p) => { if (vigente) setPlazo(p); })
        .catch(() => { if (vigente) setPlazo(null); })
        .finally(() => { if (vigente) setCargando(false); });
    }, 300);
    return () => { vigente = false; clearTimeout(t); };
  }, [cliente, destino, fechaLimite]);

  if (!destino || !fechaLimite) return null;
  if (!plazo) return cargando ? <div className="aviso-plazo cargando" aria-busy="true">Calculando el plazo…</div> : null;

  const nivel = nivelPlazo(plazo);
  const feriados = plazo.feriados.filter((f) => f.fecha <= (plazo.llegada ?? plazo.fecha_limite));
  return (
    <div className={`aviso-plazo plazo-${nivel}`} role="status" aria-live="polite">
      {plazo.limite_no_recibe && plazo.llegada && (
        <p>El {diaCorto(plazo.fecha_limite)} es {plazo.limite_no_recibe.startsWith('feriado') ? plazo.limite_no_recibe : plazo.limite_no_recibe === 'domingo' ? 'domingo' : 'un día en que el cliente no recibe'}: debe llegar a más tardar el <strong>{diaCorto(plazo.llegada)}</strong>.</p>
      )}
      {!plazo.llegada && <p>En los 14 días antes de la fecha límite el cliente no tiene un día en que reciba. Revise sus días de recepción.</p>}
      {plazo.llegada && nivel !== 'sin_ruta' && plazo.ultimo_dia_carga && (
        <p>
          {nivel === 'no_alcanza'
            ? <>Ya no alcanza: para llegar el {diaCorto(plazo.llegada)} había que cargar a más tardar el <strong>{diaCorto(plazo.ultimo_dia_carga)}</strong> ({plazo.dias_transito} {plazo.dias_transito === 1 ? 'día' : 'días'} de viaje).</>
            : <>Último día de carga: <strong>{diaCorto(plazo.ultimo_dia_carga)}</strong> ({plazo.dias_transito} {plazo.dias_transito === 1 ? 'día' : 'días'} de viaje). Quedan <strong>{plazo.dias_carga} {plazo.dias_carga === 1 ? 'día' : 'días'} de carga</strong> desde hoy.</>}
        </p>
      )}
      {nivel === 'sin_ruta' && (
        <p>No hay una ruta aprobada hasta este destino: no se calcula el último día de carga. <Link href="/catalogos?pestana=rutas" target="_blank">Catálogos → Rutas</Link></p>
      )}
      {plazo.transito_estimado && (
        <p className="nota-plazo">Los días de viaje salen de las horas de manejo de Google ({plazo.ruta}). Anote los días reales en <Link href="/catalogos?pestana=rutas" target="_blank">Catálogos → Rutas</Link>.</p>
      )}
      {feriados.length > 0 && (
        <p className="nota-plazo">Feriados en el camino: {feriados.map((f) => `${diaCorto(f.fecha)} ${f.nombre} (${f.pais === 'BO' ? 'Bolivia' : f.pais === 'PE' ? 'Perú' : f.pais})`).join(' · ')}.</p>
      )}
      <p className="nota-plazo">La planta carga de lunes a sábado (sin feriados de Bolivia). El cliente recibe {textoDiasRecepcion(plazo.dias_recepcion)}.</p>
    </div>
  );
}

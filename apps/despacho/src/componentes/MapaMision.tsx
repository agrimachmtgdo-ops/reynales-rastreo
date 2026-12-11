'use client';
import dynamic from 'next/dynamic';
import { useMemo } from 'react';
import { conPosicionesVivas } from '@/lib/enVivo';
import { usePosicionesVivas } from '@/lib/usePosicionesVivas';
import type { AsignacionEnVivo } from '@/lib/tipos';
import { CLAVE_MAPA_GOOGLE, type AvanceCamion, type RutaDeMision, type TramoRecorrido } from '@/lib/mapa-google';

const MapaFlota = dynamic(() => import('./MapaFlota'), { ssr: false, loading: () => <p>Cargando mapa…</p> });
const MapaMisionGoogle = dynamic(() => import('./MapaMisionGoogle'), { ssr: false, loading: () => <p>Cargando mapa…</p> });

export default function MapaMision(props: {
  asignaciones: AsignacionEnVivo[];
  recorridos: [number, number][][];
  /** El mismo recorrido en tramos (null si la base aún no lo da). Solo el mapa de Google lo usa. */
  tramos?: (TramoRecorrido[] | null)[];
  /** Ruta aprobada de la misión (M2); vacío si no hay. */
  rutas?: RutaDeMision[];
  avance?: AvanceCamion[];
}) {
  // Posiciones que llegan por tiempo real después de cargar la página: mueven el camión sin recargarla.
  const vivas = usePosicionesVivas();
  const conVivas = useMemo(() => conPosicionesVivas(props.asignaciones, vivas), [props.asignaciones, vivas]);
  // Con clave de Google, mapa de Google con la ruta aprobada (las rutas de Google
  // no pueden mostrarse sobre otro mapa). Sin clave, el mapa de siempre sin la ruta.
  if (CLAVE_MAPA_GOOGLE) {
    return (
      <MapaMisionGoogle
        clave={CLAVE_MAPA_GOOGLE}
        asignaciones={props.asignaciones}
        vivas={vivas}
        recorridos={props.recorridos}
        tramos={props.tramos}
        rutas={props.rutas ?? []}
        avance={props.avance ?? []}
      />
    );
  }
  return (
    <div className="mapa-mision" style={{ height: 380, borderRadius: 10, overflow: 'hidden', border: '1px solid var(--borde)' }}>
      <MapaFlota asignaciones={conVivas} recorridos={props.recorridos} />
    </div>
  );
}

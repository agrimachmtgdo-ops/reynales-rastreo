'use client';
import { useEffect, useRef } from 'react';
import L, { type Map as LeafletMap } from 'leaflet';
import { MapContainer, CircleMarker, Popup, Polyline, Tooltip, useMap } from 'react-leaflet';
import CapaBase from './CapaBase';
import { ETIQUETA_ETAPA, MARCA } from '@reynales/shared';
import { estaDetenido, formatoHora, haceCuanto, MINUTOS_DETENIDO, textoEmergencia, type AsignacionEnVivo } from '@/lib/tipos';
import { agrupar, colorCamion, COLORES_RECORRIDO, LEYENDA_FLOTA, leyendaPresente, MORADO_DETENIDO } from '@/lib/colores-flota';

// Centro inicial: entre Monteagudo y Desaguadero.
const CENTRO: [number, number] = [-17.6, -66.5];
export { MORADO_DETENIDO };
const color = colorCamion;

/** Vuela al camión solo cuando cambia la selección (no en cada actualización de posición). */
function Enfocar({ seleccion, lat, lon, enfoque }: { seleccion: string | null | undefined; lat: number | null; lon: number | null; enfoque?: number }) {
  const mapa = useMap();
  useEffect(() => {
    // El mapa pudo estar oculto (vista «Lista» del celular): se recalcula su tamaño antes de volar.
    mapa.invalidateSize();
    if (seleccion && lat !== null && lon !== null) mapa.flyTo([lat, lon], Math.max(mapa.getZoom(), 13), { duration: 0.8 });
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [mapa, seleccion, enfoque]);
  return null;
}

/** Muestra a todos los camiones con posición. */
function encuadrar(mapa: LeafletMap, puntos: [number, number][]) {
  mapa.invalidateSize(); // el contenedor pudo cambiar de tamaño al cargar la página
  if (puntos.length === 1) mapa.setView(puntos[0]!, 13);
  else if (puntos.length > 1) mapa.fitBounds(puntos, { padding: [40, 40], maxZoom: 13 });
}

/**
 * Encuadra a todos los camiones la primera vez que hay datos y el mapa tiene tamaño. Si el mapa estaba oculto
 * (vista «Lista» del tablero en el celular), espera a que se vea y recalcula su tamaño.
 */
function Encuadrar({ puntos }: { puntos: [number, number][] }) {
  const mapa = useMap();
  const clave = puntos.length > 0;
  const hecho = useRef(false);
  const ultimos = useRef(puntos);
  ultimos.current = puntos;
  useEffect(() => {
    if (!clave) return;
    const contenedor = mapa.getContainer();
    const intentar = () => {
      if (contenedor.offsetWidth === 0) return;
      mapa.invalidateSize();
      if (hecho.current) return;
      hecho.current = true;
      encuadrar(mapa, ultimos.current);
    };
    const t = setTimeout(intentar, 150);
    const observador = new ResizeObserver(intentar);
    observador.observe(contenedor);
    return () => { clearTimeout(t); observador.disconnect(); };
    // Solo al pasar de "sin datos" a "con datos", para no mover el mapa en cada actualización.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [mapa, clave]);
  return null;
}

/** Botón «Ver todos» dentro del mapa. */
function BotonVerTodos({ puntos }: { puntos: [number, number][] }) {
  const mapa = useMap();
  const ref = useRef<HTMLButtonElement>(null);
  useEffect(() => {
    if (ref.current) L.DomEvent.disableClickPropagation(ref.current);
  }, []);
  if (puntos.length === 0) return null;
  return (
    <button ref={ref} type="button" className="ver-todos-mapa" onClick={() => encuadrar(mapa, puntos)}>
      Ver todos
    </button>
  );
}

function Leyenda({ plegable, asignaciones, minDetenido, conAlertas }: { plegable?: boolean; asignaciones: AsignacionEnVivo[]; minDetenido: number; conAlertas: boolean }) {
  if (plegable) {
    // Tablero (revisión 12-dic-2026): plegable y solo con los estados que hay en el mapa.
    return (
      <details className="tv-leyenda">
        <summary>Leyenda</summary>
        <ul>
          {leyendaPresente(asignaciones, minDetenido).map((i) => <li key={i.e}><span className="tv-leyenda-punto" style={{ background: i.c }} aria-hidden="true" />{i.t}</li>)}
          {conAlertas && <li><span className="tv-leyenda-signo" aria-hidden="true">!</span>Requiere acción</li>}
        </ul>
      </details>
    );
  }
  const items = LEYENDA_FLOTA;
  return (
    <div className="leyenda" aria-label="Leyenda del mapa">
      {items.map((i) => (
        <span key={i.t}><span className="punto" style={{ background: i.c }} />{i.t}</span>
      ))}
    </div>
  );
}

function DetalleCamion({ a, minDetenido }: { a: AsignacionEnVivo; minDetenido: number }) {
  return (
    <>
      <strong>{a.vehiculo?.placa}</strong> · {ETIQUETA_ETAPA[a.etapa]}
      {estaDetenido(a, Date.now(), minDetenido) && (
        <><br /><strong style={{ color: MORADO_DETENIDO }}>Detenido: sin moverse {haceCuanto(a.detenido_desde ?? null).replace('hace ', 'desde hace ')}</strong></>
      )}
      {a.emergencia_en && <><br /><strong style={{ color: MARCA.rojo }}>EMERGENCIA: {textoEmergencia(a.emergencia_motivo)}</strong></>}
      <br />
      {a.mision?.codigo} → {a.mision?.destino?.nombre}
      <br />
      {a.ultima_velocidad_kmh ?? 0} km/h · {formatoHora(a.ultima_senal)}
    </>
  );
}

export default function MapaFlota({
  asignaciones,
  seleccion,
  alSeleccionar,
  recorridos,
  minDetenido = MINUTOS_DETENIDO,
  alertas,
  enfoque,
  leyendaPlegable = false,
}: {
  asignaciones: AsignacionEnVivo[];
  seleccion?: string | null;
  alSeleccionar?: (id: string) => void;
  /** Una línea por camión (detalle de misión). */
  recorridos?: [number, number][][];
  /** Minutos sin moverse para marcar «Detenido». */
  minDetenido?: number;
  /** Camiones que requieren acción: su etiqueta lleva «!» además del color. */
  alertas?: Set<string>;
  /** Sube con «Ver en el mapa» (tablero en el celular): vuelve a centrar el camión. */
  enfoque?: number;
  /** Leyenda plegable y solo con los estados presentes (tablero). */
  leyendaPlegable?: boolean;
}) {
  const conPosicion = asignaciones.filter((a) => a.ultima_lat !== null && a.ultima_lon !== null);
  const elegida = conPosicion.find((a) => a.id === seleccion);
  const punto: [number, number] | null = elegida ? [elegida.ultima_lat!, elegida.ultima_lon!] : null;
  const puntos = conPosicion.map((a) => [a.ultima_lat!, a.ultima_lon!] as [number, number]);
  const grupos = agrupar(conPosicion);

  return (
    // Alto: el del contenedor (antes minHeight 400 dentro de un área de 380 px, y el mapa se cortaba). Mínimo 320.
    <div style={{ position: 'relative', height: '100%', minHeight: 320 }}>
      <MapContainer center={CENTRO} zoom={6} style={{ height: '100%', width: '100%', minHeight: 320 }}>
        <CapaBase />
        {(recorridos ?? []).map((r, i) =>
          r.length > 1 ? (
            <Polyline key={i} positions={r} pathOptions={{ color: COLORES_RECORRIDO[i % COLORES_RECORRIDO.length], weight: 3, opacity: 0.85 }} />
          ) : null,
        )}
        {grupos.map((g) => {
          const ids = g.camiones.map((a) => a.id);
          const elegido = seleccion ? ids.includes(seleccion) : false;
          const enEmergencia = g.camiones.find((a) => a.emergencia_en);
          const principal = enEmergencia ?? g.camiones.find((a) => a.id === seleccion) ?? g.camiones[0]!;
          const varios = g.camiones.length > 1;
          const conAlerta = g.camiones.some((a) => alertas?.has(a.id));
          // Con varios camiones juntos, cada clic pasa al siguiente de la lista.
          const alTocar = () => {
            if (!alSeleccionar) return;
            const i = seleccion ? ids.indexOf(seleccion) : -1;
            alSeleccionar(ids[(i + 1) % ids.length]!);
          };
          return (
            <CircleMarker
              key={ids.join('-')}
              center={g.centro}
              radius={(elegido ? 11 : 8) + (varios ? 3 : 0)}
              pathOptions={{
                color: MARCA.cafe,
                weight: elegido ? 3 : 2,
                fillColor: color(principal, minDetenido),
                fillOpacity: 0.9,
              }}
              eventHandlers={{ click: alTocar }}
            >
              <Tooltip permanent direction="right" offset={[10, 0]} className={`placa-mapa${conAlerta ? ' con-alerta' : ''}`}>
                {conAlerta && '! '}
                {g.camiones.map((a) => a.vehiculo?.placa ?? '—').join(' · ')}
                {varios && ` (${g.camiones.length} juntos)`}
              </Tooltip>
              <Popup>
                {g.camiones.map((a, i) => (
                  <div key={a.id} style={{ marginTop: i ? 8 : 0 }}>
                    <DetalleCamion a={a} minDetenido={minDetenido} />
                  </div>
                ))}
              </Popup>
            </CircleMarker>
          );
        })}
        <Encuadrar puntos={puntos} />
        <BotonVerTodos puntos={puntos} />
        <Enfocar seleccion={seleccion} lat={punto ? punto[0] : null} lon={punto ? punto[1] : null} enfoque={enfoque} />
      </MapContainer>
      <Leyenda plegable={leyendaPlegable} asignaciones={conPosicion} minDetenido={minDetenido} conAlertas={(alertas?.size ?? 0) > 0} />
    </div>
  );
}

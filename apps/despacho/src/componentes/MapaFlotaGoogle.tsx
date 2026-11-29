'use client';
// Tablero en vivo con Google Maps: camiones en tiempo real y la ruta aprobada de cada uno.
//
// Las rutas calculadas con Google solo pueden mostrarse sobre un mapa de Google
// (condiciones de Google Maps Platform, Routes API, secc. 19.2). Misma interfaz que MapaFlota.
import { useEffect, useMemo, useRef } from 'react';
import { APIProvider, Map, useMap } from '@vis.gl/react-google-maps';
import { MARCA } from '@reynales/shared';
import { MINUTOS_DETENIDO, type AsignacionEnVivo } from '@/lib/tipos';
import { agrupar, colorCamion, LEYENDA_FLOTA } from '@/lib/colores-flota';
import { detalleCamion } from '@/lib/detalle-camion';
import type { AvanceCamion, RutaDeMision } from '@/lib/mapa-google';

const CENTRO = { lat: -17.6, lng: -66.5 };
const VERDE_RUTA = MARCA.verde;

interface Props {
  asignaciones: AsignacionEnVivo[];
  seleccion?: string | null;
  alSeleccionar?: (id: string) => void;
  /** Recorrido GPS del camión elegido, [lat, lon]. */
  recorridos?: [number, number][][];
  minDetenido?: number;
  rutas: RutaDeMision[];
  avance: AvanceCamion[];
}

const aGoogle = (c: [number, number][] | null) => (c ?? []).map(([lon, lat]) => ({ lat, lng: lon }));

/** Encuadra todos los camiones (y, si no hay, las rutas). */
function encuadrar(mapa: google.maps.Map, puntos: google.maps.LatLngLiteral[]) {
  if (puntos.length === 0) return;
  if (puntos.length === 1) {
    mapa.setCenter(puntos[0]!);
    mapa.setZoom(11);
    return;
  }
  const limites = new google.maps.LatLngBounds();
  puntos.forEach((p) => limites.extend(p));
  mapa.fitBounds(limites, 50);
}

function Capas({ asignaciones, seleccion, alSeleccionar, recorridos, minDetenido = MINUTOS_DETENIDO, rutas, avance }: Props) {
  const mapa = useMap();
  const info = useRef<google.maps.InfoWindow | null>(null);
  /** Camiones (ids) cuyo globo está abierto: se actualiza con cada posición nueva. */
  const abiertos = useRef<string[]>([]);
  const encuadrado = useRef(false);

  const avanceDe = useMemo(() => {
    const m = new globalThis.Map(avance.map((x) => [x.asignacion_id, x]));
    return (id: string) => m.get(id);
  }, [avance]);
  const rutaDe = useMemo(() => {
    const m = new globalThis.Map(rutas.map((r) => [r.id, r]));
    return (id: string | null | undefined) => (id ? m.get(id) : undefined);
  }, [rutas]);

  // Rutas: todas tenues; la del camión elegido, destacada (borde café y centro dorado).
  const rutaElegida = seleccion ? avanceDe(seleccion)?.ruta_id ?? null : null;
  useEffect(() => {
    if (!mapa) return;
    const objetos: google.maps.Polyline[] = [];
    const visibles = new Set(asignaciones.map((a) => avanceDe(a.id)?.ruta_id).filter(Boolean));
    for (const r of rutas) {
      if (!visibles.has(r.id)) continue;
      const camino = aGoogle(r.coordenadas);
      if (camino.length < 2) continue;
      if (r.id === rutaElegida) {
        objetos.push(new google.maps.Polyline({ map: mapa, path: camino, strokeColor: MARCA.cafe, strokeWeight: 8, strokeOpacity: 0.5, zIndex: 2, clickable: false }));
        objetos.push(new google.maps.Polyline({
          map: mapa, path: camino, strokeColor: MARCA.dorado, strokeWeight: 4, zIndex: 3, clickable: false,
          strokeOpacity: r.trazado_vencido ? 0 : 0.95,
          icons: r.trazado_vencido ? [{ icon: { path: 'M 0,-1 0,1', strokeOpacity: 1, strokeColor: MARCA.dorado, scale: 3 }, offset: '0', repeat: '14px' }] : undefined,
        }));
      } else {
        objetos.push(new google.maps.Polyline({ map: mapa, path: camino, strokeColor: VERDE_RUTA, strokeWeight: 3, strokeOpacity: 0.45, zIndex: 1, clickable: false }));
      }
    }
    for (const r of recorridos ?? []) {
      if (r.length < 2) continue;
      objetos.push(new google.maps.Polyline({
        map: mapa, path: r.map(([lat, lng]) => ({ lat, lng })), strokeColor: MARCA.cafe, strokeWeight: 3, strokeOpacity: 0.85, zIndex: 4, clickable: false,
      }));
    }
    return () => objetos.forEach((o) => o.setMap(null));
  }, [mapa, rutas, recorridos, rutaElegida, asignaciones, avanceDe]);

  // Camiones (se rehacen con cada posición nueva; son pocos).
  useEffect(() => {
    if (!mapa) return;
    if (!info.current) {
      info.current = new google.maps.InfoWindow();
      info.current.addListener('closeclick', () => { abiertos.current = []; });
    }
    const globo = info.current;
    const marcadores: google.maps.Marker[] = [];
    const grupos = agrupar(asignaciones);
    for (const g of grupos) {
      const ids = g.camiones.map((a) => a.id);
      const elegido = seleccion ? ids.includes(seleccion) : false;
      const principal = g.camiones.find((a) => a.emergencia_en) ?? g.camiones.find((a) => a.id === seleccion) ?? g.camiones[0]!;
      const varios = g.camiones.length > 1;
      const posicion = { lat: g.centro[0], lng: g.centro[1] };
      const marcador = new google.maps.Marker({
        map: mapa,
        position: posicion,
        title: g.camiones.map((a) => a.vehiculo?.placa ?? '—').join(' · '),
        zIndex: principal.emergencia_en ? 8 : elegido ? 7 : 5,
        icon: {
          path: google.maps.SymbolPath.CIRCLE,
          scale: (elegido ? 11 : 8) + (varios ? 3 : 0),
          strokeColor: MARCA.cafe,
          strokeWeight: elegido ? 3 : 2,
          fillColor: colorCamion(principal, minDetenido),
          fillOpacity: 0.92,
          labelOrigin: new google.maps.Point(0, -2.4),
        },
        label: {
          text: g.camiones.map((a) => a.vehiculo?.placa ?? '—').join(' · ') + (varios ? ` (${g.camiones.length})` : ''),
          className: 'etiqueta-mapa-google', color: MARCA.cafe, fontSize: '12px', fontWeight: '600',
        },
      });
      marcador.addListener('click', () => {
        // Con varios camiones juntos, cada clic pasa al siguiente de la lista.
        if (alSeleccionar) {
          const i = seleccion ? ids.indexOf(seleccion) : -1;
          alSeleccionar(ids[(i + 1) % ids.length]!);
        }
        abiertos.current = ids;
        globo.setContent(detalleCamion(g.camiones, minDetenido, avanceDe, rutaDe));
        globo.setPosition(posicion);
        globo.open({ map: mapa });
      });
      // Globo abierto: se actualiza con los datos nuevos sin cerrarse.
      if (abiertos.current.length && abiertos.current.some((id) => ids.includes(id))) {
        globo.setContent(detalleCamion(g.camiones, minDetenido, avanceDe, rutaDe));
        globo.setPosition(posicion);
      }
      marcadores.push(marcador);
    }
    return () => marcadores.forEach((m) => m.setMap(null));
  }, [mapa, asignaciones, seleccion, alSeleccionar, minDetenido, avanceDe, rutaDe]);

  // Primer encuadre, cuando ya hay datos.
  useEffect(() => {
    if (!mapa || encuadrado.current) return;
    const puntos = asignaciones
      .filter((a) => a.ultima_lat !== null && a.ultima_lon !== null)
      .map((a) => ({ lat: a.ultima_lat!, lng: a.ultima_lon! }));
    if (puntos.length === 0) return;
    encuadrado.current = true;
    encuadrar(mapa, puntos);
  }, [mapa, asignaciones]);

  // Al elegir un camión en la lista, el mapa va hacia él (solo cuando cambia la selección).
  useEffect(() => {
    if (!mapa || !seleccion) return;
    const a = asignaciones.find((x) => x.id === seleccion);
    if (!a || a.ultima_lat === null || a.ultima_lon === null) return;
    mapa.panTo({ lat: a.ultima_lat, lng: a.ultima_lon });
    if ((mapa.getZoom() ?? 6) < 9) mapa.setZoom(9);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [mapa, seleccion]);

  return null;
}

/** Botón «Ver todos» sobre el mapa. */
function BotonVerTodos({ asignaciones }: { asignaciones: AsignacionEnVivo[] }) {
  const mapa = useMap();
  const puntos = asignaciones
    .filter((a) => a.ultima_lat !== null && a.ultima_lon !== null)
    .map((a) => ({ lat: a.ultima_lat!, lng: a.ultima_lon! }));
  if (!mapa || puntos.length === 0) return null;
  return (
    <button type="button" className="ver-todos-mapa" onClick={() => encuadrar(mapa, puntos)}>
      Ver todos
    </button>
  );
}

export default function MapaFlotaGoogle(props: Props & { clave: string }) {
  const { clave, ...resto } = props;
  return (
    <div className="mapa-flota-google">
      <APIProvider apiKey={clave} language="es" region="BO">
        <Map
          defaultCenter={CENTRO}
          defaultZoom={6}
          gestureHandling="greedy"
          streetViewControl={false}
          mapTypeControl
          fullscreenControl={false}
          // Alto fijo por CSS: con «height: 100%» en un contenedor sin alto, el mapa de Google queda en 0 px.
          className="mapa-google"
        >
          <Capas {...resto} />
        </Map>
        <BotonVerTodos asignaciones={resto.asignaciones} />
      </APIProvider>
      <div className="leyenda" aria-label="Leyenda del mapa">
        {resto.rutas.length > 0 && (
          <>
            <span><span className="linea-leyenda elegida" />Ruta del camión elegido</span>
            <span><span className="linea-leyenda aprobada" />Rutas aprobadas</span>
          </>
        )}
        {LEYENDA_FLOTA.map((i) => (
          <span key={i.t}><span className="punto" style={{ background: i.c }} />{i.t}</span>
        ))}
      </div>
    </div>
  );
}

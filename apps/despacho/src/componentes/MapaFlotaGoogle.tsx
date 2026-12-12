'use client';
// Tablero en vivo con Google Maps: camiones en tiempo real y la ruta aprobada de cada uno.
//
// Las rutas calculadas con Google solo pueden mostrarse sobre un mapa de Google
// (condiciones de Google Maps Platform, Routes API, secc. 19.2). Misma interfaz que MapaFlota.
import { useEffect, useMemo, useRef, useState } from 'react';
import { APIProvider, Map, useMap } from '@vis.gl/react-google-maps';
import { MARCA } from '@reynales/shared';
import { estaDetenido, haceCuanto, MINUTOS_DETENIDO, type AsignacionEnVivo } from '@/lib/tipos';
import { agrupar, colorCamion, leyendaPresente } from '@/lib/colores-flota';
import { deslizar, puntoAnterior, rumbo } from '@/lib/movimiento';
import { detalleCamion } from '@/lib/detalle-camion';
import type { AvanceCamion, EstelaCamion, RutaDeMision, TramoRecorrido } from '@/lib/mapa-google';
import { dibujarTramos } from '@/lib/dibujo-recorrido';

const CENTRO = { lat: -17.6, lng: -66.5 };
// Rutas en azul (como Google Maps) con borde blanco: se distinguen del verde del mapa.
const AZUL_RUTA = '#1a73e8';
const AZUL_ELEGIDA = '#0b57d0';

interface Props {
  asignaciones: AsignacionEnVivo[];
  seleccion?: string | null;
  alSeleccionar?: (id: string) => void;
  /** Recorrido GPS del camión elegido, [lat, lon]. */
  recorridos?: [number, number][][];
  /** El recorrido del elegido en tramos (sobre la ruta, GPS, sin señal punteado); si viene, reemplaza a «recorridos». */
  tramosElegido?: TramoRecorrido[] | null;
  minDetenido?: number;
  rutas: RutaDeMision[];
  avance: AvanceCamion[];
  /** Recorrido de las últimas 2 h de cada camión en curso (M3). */
  estelas?: EstelaCamion[];
  /** Hora actual (se renueva cada minuto) para la frescura de la señal. */
  ahora?: number;
  /** Camiones que requieren acción: su marca lleva «!» además del color (no solo color). */
  alertas?: Set<string>;
  /** Sube cuando se pide «Ver en el mapa»: vuelve a centrar el camión elegido aunque no cambie la selección. */
  enfoque?: number;
}

/** Desde esta velocidad se muestra la flecha de dirección en vez del círculo. */
const KMH_EN_MARCHA = 5;

interface MarcadorVivo {
  marcador: google.maps.Marker;
  cancelar: () => void;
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

function Capas({ asignaciones, seleccion, alSeleccionar, recorridos, tramosElegido, minDetenido = MINUTOS_DETENIDO, rutas, avance, estelas = [], ahora, alertas, enfoque }: Props) {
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

  // Rutas en azul con borde blanco; la del camión elegido, más gruesa y oscura.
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
        objetos.push(new google.maps.Polyline({ map: mapa, path: camino, strokeColor: '#ffffff', strokeWeight: 10, strokeOpacity: 0.9, zIndex: 2, clickable: false }));
        objetos.push(new google.maps.Polyline({
          map: mapa, path: camino, strokeColor: AZUL_ELEGIDA, strokeWeight: 6, zIndex: 3, clickable: false,
          strokeOpacity: r.trazado_vencido ? 0 : 1,
          icons: r.trazado_vencido ? [{ icon: { path: 'M 0,-1 0,1', strokeOpacity: 1, strokeColor: AZUL_ELEGIDA, scale: 3 }, offset: '0', repeat: '14px' }] : undefined,
        }));
      } else {
        objetos.push(new google.maps.Polyline({ map: mapa, path: camino, strokeColor: '#ffffff', strokeWeight: 8, strokeOpacity: 0.85, zIndex: 1, clickable: false }));
        objetos.push(new google.maps.Polyline({ map: mapa, path: camino, strokeColor: AZUL_RUTA, strokeWeight: 5, strokeOpacity: 0.9, zIndex: 1, clickable: false }));
      }
    }
    if (tramosElegido && tramosElegido.length > 0) {
      objetos.push(...dibujarTramos(mapa, tramosElegido, { color: MARCA.cafe, peso: 3, opacidad: 0.85, zIndex: 4 }));
    } else {
      for (const r of recorridos ?? []) {
        if (r.length < 2) continue;
        objetos.push(new google.maps.Polyline({
          map: mapa, path: r.map(([lat, lng]) => ({ lat, lng })), strokeColor: MARCA.cafe, strokeWeight: 3, strokeOpacity: 0.85, zIndex: 4, clickable: false,
        }));
      }
    }
    return () => objetos.forEach((o) => o.setMap(null));
  }, [mapa, rutas, recorridos, tramosElegido, rutaElegida, asignaciones, avanceDe]);

  // Estela de las últimas 2 h de cada camión visible (la del elegido ya se ve como recorrido completo).
  const estelaDe = useMemo(() => {
    const m = new globalThis.Map(estelas.map((e) => [e.asignacion_id, e.puntos]));
    return (id: string) => m.get(id) ?? [];
  }, [estelas]);
  const tramosDe = useMemo(() => {
    const m = new globalThis.Map(estelas.map((e) => [e.asignacion_id, e.tramos]));
    return (id: string) => m.get(id);
  }, [estelas]);
  useEffect(() => {
    if (!mapa) return;
    const lineas: google.maps.Polyline[] = [];
    for (const a of asignaciones) {
      if (a.id === seleccion && ((recorridos?.length ?? 0) > 0 || (tramosElegido?.length ?? 0) > 0)) continue;
      // Con tramos: sobre la ruta donde iba por ella y punteado donde no hubo señal; se une a la posición actual.
      const tramos = tramosDe(a.id);
      if (tramos && tramos.length > 0) {
        const ultimo = tramos[tramos.length - 1]!;
        const conActual: TramoRecorrido[] = a.ultima_lat !== null && a.ultima_lon !== null
          ? [...tramos.slice(0, -1), { ...ultimo, puntos: [...ultimo.puntos, [a.ultima_lat, a.ultima_lon]] }]
          : tramos;
        lineas.push(...dibujarTramos(mapa, conActual, { color: MARCA.cafe, peso: 2.5, opacidad: 0.55, zIndex: 4 }));
        continue;
      }
      const camino = estelaDe(a.id).map(([lat, lng]) => ({ lat, lng }));
      if (a.ultima_lat !== null && a.ultima_lon !== null) camino.push({ lat: a.ultima_lat, lng: a.ultima_lon });
      if (camino.length < 2) continue;
      lineas.push(new google.maps.Polyline({
        map: mapa, path: camino, strokeColor: MARCA.cafe, strokeWeight: 2.5, strokeOpacity: 0.55, zIndex: 4, clickable: false,
      }));
    }
    return () => lineas.forEach((l) => l.setMap(null));
  }, [mapa, asignaciones, estelaDe, tramosDe, seleccion, recorridos, tramosElegido]);

  // Dirección de marcha de cada camión: se recuerda la posición anterior para calcularla.
  const previas = useRef(new globalThis.Map<string, [number, number]>());
  const rumbos = useRef(new globalThis.Map<string, number>());

  // Camiones: los marcadores se conservan y se deslizan a la posición nueva (sin saltos).
  const vivos = useRef(new globalThis.Map<string, MarcadorVivo>());
  const datosClic = useRef(new globalThis.Map<string, { ids: string[]; camiones: AsignacionEnVivo[]; posicion: google.maps.LatLngLiteral }>());
  const ultimos = useRef({ seleccion, alSeleccionar, minDetenido, avanceDe, rutaDe });
  ultimos.current = { seleccion, alSeleccionar, minDetenido, avanceDe, rutaDe };
  useEffect(() => {
    if (!mapa) return;
    if (!info.current) {
      info.current = new google.maps.InfoWindow();
      info.current.addListener('closeclick', () => { abiertos.current = []; });
    }
    const globo = info.current;
    const momento = ahora ?? Date.now();

    // Rumbo: desde la posición anterior (o el último punto de la estela) hasta la actual.
    for (const a of asignaciones) {
      if (a.ultima_lat === null || a.ultima_lon === null) continue;
      const actual: [number, number] = [a.ultima_lat, a.ultima_lon];
      const desde = puntoAnterior([...estelaDe(a.id), ...(previas.current.has(a.id) ? [previas.current.get(a.id)!] : [])], actual);
      if (desde) {
        rumbos.current.set(a.id, rumbo(desde, actual));
        previas.current.set(a.id, actual);
      } else if (!previas.current.has(a.id)) {
        previas.current.set(a.id, actual);
      }
    }

    const presentes = new Set<string>();
    for (const g of agrupar(asignaciones)) {
      const ids = g.camiones.map((a) => a.id);
      const clave = [...ids].sort().join('|');
      presentes.add(clave);
      const elegido = seleccion ? ids.includes(seleccion) : false;
      const principal = g.camiones.find((a) => a.emergencia_en) ?? g.camiones.find((a) => a.id === seleccion) ?? g.camiones[0]!;
      const varios = g.camiones.length > 1;
      const posicion = { lat: g.centro[0], lng: g.centro[1] };
      const giro = rumbos.current.get(principal.id);
      const enMarcha = !varios && giro !== undefined && (principal.ultima_velocidad_kmh ?? 0) >= KMH_EN_MARCHA
        && !estaDetenido(principal, momento, minDetenido) && !principal.emergencia_en;
      const color = colorCamion(principal, minDetenido);
      const icono: google.maps.Symbol = enMarcha
        ? {
            path: google.maps.SymbolPath.FORWARD_CLOSED_ARROW, rotation: giro, scale: elegido ? 7 : 5.5,
            strokeColor: MARCA.cafe, strokeWeight: elegido ? 2.5 : 1.5, fillColor: color, fillOpacity: 0.95,
            labelOrigin: new google.maps.Point(0, -3.6),
          }
        : {
            path: google.maps.SymbolPath.CIRCLE, scale: (elegido ? 11 : 8) + (varios ? 3 : 0),
            strokeColor: MARCA.cafe, strokeWeight: elegido ? 3 : 2, fillColor: color, fillOpacity: 0.92,
            labelOrigin: new google.maps.Point(0, -2.4),
          };
      const placas = g.camiones.map((a) => a.vehiculo?.placa ?? '—').join(' · ');
      const conAlerta = g.camiones.some((a) => alertas?.has(a.id));
      const opciones: google.maps.MarkerOptions = {
        title: `${conAlerta ? 'Requiere acción: ' : ''}${placas} · posición de ${haceCuanto(principal.ultima_senal, momento)}`,
        zIndex: principal.emergencia_en ? 8 : elegido ? 7 : 5,
        icon: icono,
        label: { text: (conAlerta ? '! ' : '') + placas + (varios ? ` (${g.camiones.length})` : ''), className: `etiqueta-mapa-google${conAlerta ? ' con-alerta' : ''}`, color: MARCA.cafe, fontSize: '12px', fontWeight: '600' },
      };
      datosClic.current.set(clave, { ids, camiones: g.camiones, posicion });

      let vivo = vivos.current.get(clave);
      if (vivo) {
        vivo.marcador.setOptions(opciones);
        vivo.cancelar();
        vivo.cancelar = deslizar(vivo.marcador, posicion);
      } else {
        const marcador = new google.maps.Marker({ ...opciones, map: mapa, position: posicion });
        marcador.addListener('click', () => {
          const d = datosClic.current.get(clave);
          if (!d) return;
          const u = ultimos.current;
          // Con varios camiones juntos, cada clic pasa al siguiente de la lista.
          if (u.alSeleccionar) {
            const i = u.seleccion ? d.ids.indexOf(u.seleccion) : -1;
            u.alSeleccionar(d.ids[(i + 1) % d.ids.length]!);
          }
          abiertos.current = d.ids;
          globo.setContent(detalleCamion(d.camiones, u.minDetenido, u.avanceDe, u.rutaDe));
          globo.setPosition(d.posicion);
          globo.open({ map: mapa });
        });
        vivo = { marcador, cancelar: () => undefined };
        vivos.current.set(clave, vivo);
      }
      // Globo abierto: se actualiza con los datos nuevos sin cerrarse.
      if (abiertos.current.length && abiertos.current.some((id) => ids.includes(id))) {
        globo.setContent(detalleCamion(g.camiones, minDetenido, avanceDe, rutaDe));
        globo.setPosition(posicion);
      }
    }
    // Quita los marcadores de camiones que ya no están (o que cambiaron de grupo).
    for (const [clave, vivo] of vivos.current) {
      if (presentes.has(clave)) continue;
      vivo.cancelar();
      vivo.marcador.setMap(null);
      vivos.current.delete(clave);
      datosClic.current.delete(clave);
    }
  }, [mapa, asignaciones, seleccion, minDetenido, avanceDe, rutaDe, estelaDe, ahora, alertas]);

  // Al desmontar el mapa, se quitan todos los marcadores.
  useEffect(() => () => {
    vivos.current.forEach((v) => { v.cancelar(); v.marcador.setMap(null); });
    vivos.current.clear();
  }, []);

  // Primer encuadre, cuando ya hay datos.
  useEffect(() => {
    if (!mapa || encuadrado.current) return;
    const puntos = asignaciones
      .filter((a) => a.ultima_lat !== null && a.ultima_lon !== null)
      .map((a) => ({ lat: a.ultima_lat!, lng: a.ultima_lon! }));
    if (puntos.length === 0) return;
    // Mapa oculto (vista «Lista» del tablero en el celular): se encuadra cuando se vea.
    const div = mapa.getDiv();
    if (div.offsetWidth > 0) {
      encuadrado.current = true;
      encuadrar(mapa, puntos);
      return;
    }
    const observador = new ResizeObserver(() => {
      if (div.offsetWidth === 0 || encuadrado.current) return;
      encuadrado.current = true;
      encuadrar(mapa, puntos);
      observador.disconnect();
    });
    observador.observe(div);
    return () => observador.disconnect();
  }, [mapa, asignaciones]);

  // Al elegir un camión en la lista, el mapa va hacia él (solo cuando cambia la selección).
  useEffect(() => {
    if (!mapa || !seleccion) return;
    const a = asignaciones.find((x) => x.id === seleccion);
    if (!a || a.ultima_lat === null || a.ultima_lon === null) return;
    mapa.panTo({ lat: a.ultima_lat, lng: a.ultima_lon });
    if ((mapa.getZoom() ?? 6) < 9) mapa.setZoom(9);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [mapa, seleccion, enfoque]);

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
  // En el celular, «cooperative»: un dedo desplaza la página y dos mueven el mapa (el mapa no atrapa el dedo).
  const [celular, setCelular] = useState(false);
  useEffect(() => {
    const m = window.matchMedia('(max-width: 767px)');
    setCelular(m.matches);
    const cambio = () => setCelular(m.matches);
    m.addEventListener('change', cambio);
    return () => m.removeEventListener('change', cambio);
  }, []);
  const estados = leyendaPresente(resto.asignaciones, resto.minDetenido ?? MINUTOS_DETENIDO, resto.ahora);
  const hayHueco = (resto.estelas ?? []).some((e) => e.tramos?.some((t) => t.tipo === 'hueco')) || !!resto.tramosElegido?.some((t) => t.tipo === 'hueco');
  return (
    <div className="mapa-flota-google">
      <APIProvider apiKey={clave} language="es" region="BO">
        <Map
          defaultCenter={CENTRO}
          defaultZoom={6}
          gestureHandling={celular ? 'cooperative' : 'greedy'}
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
      {/* Revisión 12-dic-2026: leyenda plegable, solo con lo que hay en el mapa ahora. */}
      <details className="tv-leyenda">
        <summary>Leyenda</summary>
        <ul>
          {estados.map((i) => <li key={i.e}><span className="tv-leyenda-punto" style={{ background: i.c }} aria-hidden="true" />{i.t}</li>)}
          {(resto.alertas?.size ?? 0) > 0 && <li><span className="tv-leyenda-signo" aria-hidden="true">!</span>Requiere acción</li>}
          {resto.rutas.length > 0 && <li><span className="tv-leyenda-linea ruta" aria-hidden="true" />Ruta aprobada (la del elegido, más gruesa)</li>}
          {(resto.estelas ?? []).length > 0 && <li><span className="tv-leyenda-linea estela" aria-hidden="true" />Últimas 2 h</li>}
          {hayHueco && <li><span className="tv-leyenda-linea hueco" aria-hidden="true" />Sin señal</li>}
          <li><span className="tv-leyenda-signo" aria-hidden="true">➤</span>En marcha (dirección)</li>
        </ul>
      </details>
    </div>
  );
}

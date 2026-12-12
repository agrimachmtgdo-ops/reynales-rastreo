'use client';
import dynamic from 'next/dynamic';
import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { CLAVE_MAPA_GOOGLE } from '@/lib/mapa-google';
import {
  coordenadasDeTexto, distanciaAlPais, esEnlaceCorto, geocercasQueSeCruzan, paisDelPunto,
  RADIO_POR_TIPO, TOLERANCIA_FRONTERA_M, type UbicacionCercana,
} from '@/lib/ubicacion-avisos';
import { resolverEnlaceMapa } from '@/app/(panel)/catalogos/acciones';
import type { LugarElegido } from './BuscadorLugar';
import SelectorPais from './SelectorPais';
import { nombrePais, PAISES_DESTINO } from '@/lib/paises';
import type { DestinoMapa } from './MapaSelectorGoogle';

const cargando = () => <p style={{ padding: 12 }}>Cargando mapa…</p>;
const MapaSelector = dynamic(() => import('./MapaSelector'), { ssr: false, loading: cargando });
// Con clave de Google: mapa de Google con vista satélite y sugerencias en Ciudad. Sin clave, el mapa de siempre.
const MapaSelectorGoogle = dynamic(() => import('./MapaSelectorGoogle'), { ssr: false, loading: cargando });
const CampoCiudadGoogle = dynamic(() => import('./CampoCiudadGoogle'), { ssr: false });

const aNumero = (v: string) => {
  const n = Number(v.replace(',', '.'));
  return v.trim() !== '' && Number.isFinite(n) ? n : null;
};
const km = (m: number) => (m >= 10_000 ? `${Math.round(m / 1000)} km` : m >= 1000 ? `${(m / 1000).toFixed(1).replace('.', ',')} km` : `${Math.round(m)} m`);
const RADIOS_RAPIDOS = [800, 1500, 2000, 3000];
const metros = (m: number) => `${m.toLocaleString('es-BO')} m`;

/**
 * Formulario completo de una ubicación en dos columnas: a la izquierda los datos en tres pasos
 * (buscar el lugar, marcar el punto, revisar el radio) y a la derecha el mapa, siempre visible.
 * En el celular el mapa va primero. Ocupa todo el ancho de la rejilla del formulario.
 */
export default function SelectorUbicacion({
  nombre: nombreInicial = '',
  ciudad: ciudadInicial = '',
  pais: paisInicial = 'BO',
  tipo: tipoInicial = 'destino',
  tipos,
  lat: latInicial = '',
  lon: lonInicial = '',
  radio: radioInicial,
  otras = [],
}: {
  nombre?: string;
  ciudad?: string;
  pais?: string;
  tipo?: string;
  /** Tipos de ubicación: valor → texto. */
  tipos: Record<string, string>;
  lat?: string;
  lon?: string;
  /** Radio guardado (al editar). Si falta, se sugiere según el tipo. */
  radio?: string;
  /** Las demás ubicaciones, para verlas en el mapa y avisar si se cruzan. */
  otras?: UbicacionCercana[];
}) {
  const esNueva = radioInicial === undefined;
  const sugerido = (t: string) => String(RADIO_POR_TIPO[t] ?? RADIO_POR_TIPO.destino);
  const [pais, setPais] = useState(paisInicial);
  const [tipo, setTipo] = useState(tipoInicial);
  const [lat, setLat] = useState(latInicial);
  const [lon, setLon] = useState(lonInicial);
  const [radio, setRadio] = useState(radioInicial ?? sugerido(tipoInicial));
  const radioTocado = useRef(!esNueva);
  const [enlace, setEnlace] = useState('');
  const [aviso, setAviso] = useState<{ tipo: 'ok' | 'error'; texto: string } | null>(null);
  const [buscando, setBuscando] = useState(false);
  const [destino, setDestino] = useState<DestinoMapa | null>(null);
  const ref = useRef<HTMLDivElement>(null);
  const campoNombre = useRef<HTMLInputElement>(null);

  // Si el formulario se limpia después de guardar, volver a los valores iniciales.
  useEffect(() => {
    const formulario = ref.current?.closest('form');
    if (!formulario) return;
    const limpiar = () => {
      setPais(paisInicial); setTipo(tipoInicial);
      setLat(latInicial); setLon(lonInicial); setEnlace(''); setAviso(null); setDestino(null);
      radioTocado.current = !esNueva;
      setRadio(radioInicial ?? sugerido(tipoInicial));
    };
    formulario.addEventListener('reset', limpiar);
    return () => formulario.removeEventListener('reset', limpiar);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [paisInicial, tipoInicial, latInicial, lonInicial, radioInicial, esNueva]);

  function cambiarTipo(t: string) {
    setTipo(t);
    if (!radioTocado.current) setRadio(sugerido(t));
  }

  const elegir = useCallback((a: number, b: number) => { setLat(a.toFixed(6)); setLon(b.toFixed(6)); }, []);

  // Al elegir una sugerencia en Ciudad: el mapa va al lugar, se ajusta el país y, si es una empresa
  // o un lugar concreto, se propone como nombre.
  const alElegirLugar = useCallback((l: LugarElegido) => {
    if (l.pais && /^[A-Z]{2}$/.test(l.pais)) setPais(l.pais);
    if (!l.esCiudad && campoNombre.current && !campoNombre.current.value.trim()) campoNombre.current.value = l.nombre;
    setDestino({ nombre: l.nombre, centro: l.centro, vista: l.vista });
    setAviso({ tipo: 'ok', texto: `El mapa está en «${l.nombre}». Ahora haga clic en el punto exacto (portón o patio).` });
  }, []);

  async function usarEnlace() {
    const texto = enlace.trim();
    if (!texto) return;
    setAviso(null);
    let punto = coordenadasDeTexto(texto);
    if (!punto && esEnlaceCorto(texto)) {
      setBuscando(true);
      const r = await resolverEnlaceMapa(texto).catch(() => null);
      setBuscando(false);
      if (r?.ok && r.url) punto = coordenadasDeTexto(r.url);
      else if (r?.mensaje) { setAviso({ tipo: 'error', texto: r.mensaje }); return; }
    }
    if (!punto) {
      setAviso({ tipo: 'error', texto: 'El enlace no trae coordenadas. En Google Maps mantenga presionado el lugar exacto y copie las coordenadas o el enlace que aparece.' });
      return;
    }
    elegir(punto[0], punto[1]);
    setAviso({ tipo: 'ok', texto: 'Coordenadas tomadas del enlace. Revise en el mapa que sea el lugar correcto.' });
  }

  function usarMiUbicacion() {
    if (!('geolocation' in navigator)) {
      setAviso({ tipo: 'error', texto: 'Este navegador no puede dar la ubicación.' });
      return;
    }
    setAviso(null);
    setBuscando(true);
    navigator.geolocation.getCurrentPosition(
      (p) => {
        setBuscando(false);
        elegir(p.coords.latitude, p.coords.longitude);
        const precision = Math.round(p.coords.accuracy);
        setAviso(precision > 100
          ? { tipo: 'error', texto: `Ubicación tomada, pero poco precisa (±${km(precision)}). Si puede, salga al aire libre y repita, o ajuste el punto en el mapa.` }
          : { tipo: 'ok', texto: `Ubicación tomada (±${precision} m).` });
      },
      (e) => {
        setBuscando(false);
        setAviso({ tipo: 'error', texto: e.code === e.PERMISSION_DENIED ? 'Permita el acceso a la ubicación en el navegador y vuelva a intentar.' : 'No se pudo obtener la ubicación. Intente de nuevo.' });
      },
      { enableHighAccuracy: true, timeout: 15_000, maximumAge: 0 },
    );
  }

  const la = aNumero(lat);
  const lo = aNumero(lon);
  const punto: [number, number] | null = useMemo(
    () => (la !== null && lo !== null && Math.abs(la) <= 90 && Math.abs(lo) <= 180 ? [la, lo] : null),
    [la, lo],
  );
  const radioM = aNumero(radio) ?? RADIO_POR_TIPO.destino!;

  // Avisos (no impiden guardar).
  const fueraDelPais = useMemo(() => {
    if (!punto) return null;
    const d = distanciaAlPais(punto[0], punto[1], pais);
    if (d === null || d <= TOLERANCIA_FRONTERA_M) return null;
    const otro = paisDelPunto(punto[0], punto[1]);
    return `El punto está a ${km(d)} de ${nombrePais(pais)}${otro ? `: parece estar en ${nombrePais(otro)}` : ''}. Revise el país o las coordenadas.`;
  }, [punto, pais]);
  const cruces = useMemo(() => (punto ? geocercasQueSeCruzan(punto, radioM, otras) : []), [punto, radioM, otras]);
  const todoBien = punto && !fueraDelPais && cruces.length === 0;

  const ciudadPlaceholder = 'Escriba para buscar: Desaguadero, El Alto…';

  return (
    <div className="ubic-diseno" ref={ref}>
      <div className="ubic-datos">
        <section className="ubic-paso">
          <h4><span className="ubic-num">1</span> Busque el lugar</h4>
          <div className="ubic-campos">
            <label className="ubic-ancho">Ciudad o lugar
              {CLAVE_MAPA_GOOGLE ? (
                <CampoCiudadGoogle clave={CLAVE_MAPA_GOOGLE} name="ciudad" valorInicial={ciudadInicial} placeholder={ciudadPlaceholder} alElegirLugar={alElegirLugar} pais={pais} />
              ) : (
                <input name="ciudad" defaultValue={ciudadInicial} />
              )}
            </label>
            <label className="ubic-ancho">Nombre <span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span>
              <input ref={campoNombre} name="nombre" required defaultValue={nombreInicial} placeholder="Ej.: Almacén Desaguadero" />
            </label>
            <label>País
              <SelectorPais valor={pais} alCambiar={setPais} />
            </label>
            <label>Tipo <span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span>
              <select name="tipo" required value={tipo} onChange={(e) => cambiarTipo(e.target.value)}>
                {Object.entries(tipos).map(([k, t]) => <option key={k} value={k}>{t}</option>)}
              </select>
            </label>
            {!PAISES_DESTINO.includes(pais) && (
              <p className="ayuda ubic-ancho">
                Lugar en {nombrePais(pais)}: sirve como destino final del barco en cotizaciones y pedidos (por ejemplo, CIF Buenaventura).
                Los camiones entregan en el puerto o la frontera (ej. Arica).
              </p>
            )}
          </div>
        </section>

        <section className="ubic-paso">
          <h4><span className="ubic-num">2</span> Marque el punto exacto</h4>
          <p className="ayuda">Haga clic en el mapa sobre el portón o el patio. También puede pegar un enlace de Google Maps o usar su ubicación.</p>
          <div className="ubicacion-atajos">
            <label className="ubicacion-enlace"><span className="solo-lector">Enlace o coordenadas de Google Maps</span>
              <input
                value={enlace}
                onChange={(e) => setEnlace(e.target.value)}
                onKeyDown={(e) => { if (e.key === 'Enter') { e.preventDefault(); void usarEnlace(); } }}
                placeholder="Pegue un enlace o la ubicación de WhatsApp"
                inputMode="url"
              />
            </label>
            <button type="button" className="boton secundario" onClick={() => void usarEnlace()} disabled={buscando || !enlace.trim()}>Usar enlace</button>
            <button type="button" className="boton secundario" onClick={usarMiUbicacion} disabled={buscando}>Mi ubicación</button>
          </div>
          <div className="ubic-coordenadas">
            <label>Latitud <span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span>
              <input name="lat" required inputMode="decimal" placeholder="-16.5050" value={lat} onChange={(e) => setLat(e.target.value)} />
            </label>
            <label>Longitud <span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span>
              <input name="lon" required inputMode="decimal" placeholder="-68.1900" value={lon} onChange={(e) => setLon(e.target.value)} />
            </label>
          </div>
        </section>

        <section className="ubic-paso">
          <h4><span className="ubic-num">3</span> Revise el radio de llegada</h4>
          <div className="ubic-radio">
            <label><span className="solo-lector">Radio de geocerca en metros</span>
              <input name="radio_m" inputMode="numeric" value={radio} onChange={(e) => { radioTocado.current = true; setRadio(e.target.value); }} aria-describedby="ayuda-radio" />
            </label>
            <span className="ubic-unidad">metros</span>
            <div className="ubic-chips" role="group" aria-label="Radios frecuentes">
              {RADIOS_RAPIDOS.map((m) => (
                <button key={m} type="button" className={radioM === m ? 'chip activo' : 'chip'} aria-pressed={radioM === m}
                  onClick={() => { radioTocado.current = true; setRadio(String(m)); }}>
                  {metros(m)}
                </button>
              ))}
            </div>
          </div>
          <p className="ayuda" id="ayuda-radio">El camión marca llegada al entrar en este círculo. Sugerido: fábrica 800 m, frontera 1.500 m, punto de ruta 2.000 m, destino 3.000 m.</p>
        </section>

        <div aria-live="polite">
          {buscando && <p className="tarjeta-aviso info">Buscando la ubicación…</p>}
          {aviso && <p className={aviso.tipo === 'ok' ? 'tarjeta-aviso ok' : 'tarjeta-aviso alerta'}>{aviso.texto}</p>}
          {fueraDelPais && <p className="tarjeta-aviso alerta" role="alert">{fueraDelPais}</p>}
          {cruces.length > 0 && (
            <p className="tarjeta-aviso alerta" role="alert">
              La geocerca se cruza con {cruces.map((c) => `«${c.nombre}» (a ${km(c.distancia)})`).join(', ')}. Un camión podría marcar llegada en el lugar equivocado: reduzca el radio o revise si ya existe.
            </p>
          )}
          {todoBien && !aviso && (
            <p className="tarjeta-aviso ok">Punto marcado en {nombrePais(pais)}, con geocerca de {metros(radioM)}. Sin cruces con otras ubicaciones.</p>
          )}
        </div>
      </div>

      <div className="ubic-mapa">
        <div className="ubic-mapa-marco">
          {CLAVE_MAPA_GOOGLE ? (
            <MapaSelectorGoogle clave={CLAVE_MAPA_GOOGLE} punto={punto} radio={radioM} alElegir={elegir} otras={otras} destino={destino} />
          ) : (
            <MapaSelector punto={punto} radio={radioM} alElegir={elegir} otras={otras} />
          )}
        </div>
        <p className="ubic-leyenda">
          <span className="punto-leyenda verde" /> Geocerca de esta ubicación
          <span className="punto-leyenda cafe" /> Ubicaciones ya registradas
        </p>
      </div>
    </div>
  );
}

'use client';
import dynamic from 'next/dynamic';
import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { CLAVE_MAPA_GOOGLE } from '@/lib/mapa-google';
import {
  coordenadasDeTexto, distanciaAlPais, esEnlaceCorto, geocercasQueSeCruzan, NOMBRE_PAIS, paisDelPunto,
  RADIO_POR_TIPO, TOLERANCIA_FRONTERA_M, type UbicacionCercana,
} from '@/lib/ubicacion-avisos';
import { resolverEnlaceMapa } from '@/app/(panel)/catalogos/acciones';

const cargando = () => <p style={{ padding: 12 }}>Cargando mapa…</p>;
const MapaSelector = dynamic(() => import('./MapaSelector'), { ssr: false, loading: cargando });
// Con clave de Google: mapa de Google con vista satélite. Sin clave, el mapa de siempre.
const MapaSelectorGoogle = dynamic(() => import('./MapaSelectorGoogle'), { ssr: false, loading: cargando });

const aNumero = (v: string) => {
  const n = Number(v.replace(',', '.'));
  return v.trim() !== '' && Number.isFinite(n) ? n : null;
};
const km = (m: number) => (m >= 10_000 ? `${Math.round(m / 1000)} km` : m >= 1000 ? `${(m / 1000).toFixed(1).replace('.', ',')} km` : `${Math.round(m)} m`);

/**
 * Campos de latitud, longitud y radio, con un mapa: un clic en el mapa llena las coordenadas
 * y el círculo muestra la geocerca. También acepta un enlace de Google Maps o la ubicación del
 * celular, sugiere el radio según el tipo y avisa si el punto no cuadra con el país o si su
 * geocerca se cruza con otra ubicación. Ocupa todo el ancho de la rejilla del formulario.
 */
export default function SelectorUbicacion({
  lat: latInicial = '',
  lon: lonInicial = '',
  radio: radioInicial,
  otras = [],
}: {
  lat?: string;
  lon?: string;
  /** Radio guardado (al editar). Si falta, se sugiere según el tipo. */
  radio?: string;
  /** Las demás ubicaciones, para verlas en el mapa y avisar si se cruzan. */
  otras?: UbicacionCercana[];
}) {
  const esNueva = radioInicial === undefined;
  const [lat, setLat] = useState(latInicial);
  const [lon, setLon] = useState(lonInicial);
  const [radio, setRadio] = useState(radioInicial ?? String(RADIO_POR_TIPO.destino));
  const radioTocado = useRef(!esNueva);
  const [pais, setPais] = useState('BO');
  const [enlace, setEnlace] = useState('');
  const [aviso, setAviso] = useState<{ tipo: 'ok' | 'error'; texto: string } | null>(null);
  const [buscando, setBuscando] = useState(false);
  // Texto del campo Ciudad: se busca en el mapa mientras se escribe.
  const [consultaCiudad, setConsultaCiudad] = useState<string | undefined>(undefined);
  const buscoDesdeCiudad = useRef(false);
  const ref = useRef<HTMLInputElement>(null);

  // Lee el tipo y el país del resto del formulario: el tipo sugiere el radio y el país se usa en el aviso.
  useEffect(() => {
    const formulario = ref.current?.form;
    if (!formulario) return;
    const leer = (e?: Event) => {
      const tipo = (formulario.elements.namedItem('tipo') as HTMLSelectElement | null)?.value;
      const p = (formulario.elements.namedItem('pais') as HTMLSelectElement | null)?.value;
      if (p) setPais(p);
      const cambioTipo = !e || (e.target as HTMLElement | null)?.getAttribute('name') === 'tipo';
      if (cambioTipo && tipo && RADIO_POR_TIPO[tipo] && !radioTocado.current) setRadio(String(RADIO_POR_TIPO[tipo]));
    };
    leer();
    formulario.addEventListener('change', leer);
    // Si el formulario se limpia después de guardar, volver a los valores iniciales.
    const limpiar = () => {
      setLat(latInicial); setLon(lonInicial); setEnlace(''); setAviso(null); setConsultaCiudad('');
      radioTocado.current = !esNueva;
      setRadio(radioInicial ?? String(RADIO_POR_TIPO.destino));
      setTimeout(() => leer(), 0);
    };
    formulario.addEventListener('reset', limpiar);
    // Al escribir en Ciudad, el buscador del mapa sugiere lugares con ese texto.
    const alEscribir = (e: Event) => {
      const campo = e.target as HTMLInputElement | null;
      if (campo?.getAttribute('name') !== 'ciudad') return;
      buscoDesdeCiudad.current = true;
      setConsultaCiudad(campo.value);
    };
    formulario.addEventListener('input', alEscribir);
    return () => {
      formulario.removeEventListener('change', leer);
      formulario.removeEventListener('reset', limpiar);
      formulario.removeEventListener('input', alEscribir);
    };
  }, [latInicial, lonInicial, radioInicial, esNueva]);

  const elegir = useCallback((a: number, b: number) => { setLat(a.toFixed(6)); setLon(b.toFixed(6)); }, []);

  // Al elegir un lugar en el buscador del mapa: completa ciudad (si está vacía) y país (si es BO, PE o CL).
  const alElegirLugar = useCallback(({ ciudad, pais: p }: { ciudad: string | null; pais: string | null }) => {
    const formulario = ref.current?.form;
    if (!formulario) return;
    const campoCiudad = formulario.elements.namedItem('ciudad') as HTMLInputElement | null;
    // Si se buscó escribiendo en Ciudad, se reemplaza lo escrito por la ciudad elegida.
    if (campoCiudad && ciudad && (buscoDesdeCiudad.current || !campoCiudad.value.trim())) campoCiudad.value = ciudad;
    buscoDesdeCiudad.current = false;
    const campoPais = formulario.elements.namedItem('pais') as HTMLSelectElement | null;
    if (campoPais && p && ['BO', 'PE', 'CL'].includes(p) && campoPais.value !== p) {
      campoPais.value = p;
      campoPais.dispatchEvent(new Event('change', { bubbles: true }));
    }
    setAviso({ tipo: 'ok', texto: 'El mapa está en el lugar buscado. Haga clic en el punto exacto (portón o patio) para fijar las coordenadas.' });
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
    return `El punto está a ${km(d)} de ${NOMBRE_PAIS[pais] ?? pais}${otro ? `: parece estar en ${NOMBRE_PAIS[otro]}` : ''}. Revise el país o las coordenadas.`;
  }, [punto, pais]);
  const cruces = useMemo(() => (punto ? geocercasQueSeCruzan(punto, radioM, otras) : []), [punto, radioM, otras]);

  return (
    <div style={{ gridColumn: '1 / -1' }}>
      <div className="ubicacion-atajos">
        <label className="ubicacion-enlace">Enlace o coordenadas de Google Maps
          <input
            value={enlace}
            onChange={(e) => setEnlace(e.target.value)}
            onKeyDown={(e) => { if (e.key === 'Enter') { e.preventDefault(); void usarEnlace(); } }}
            placeholder="Pegue aquí el enlace o la ubicación compartida por WhatsApp"
            inputMode="url"
          />
        </label>
        <button type="button" className="boton secundario" onClick={() => void usarEnlace()} disabled={buscando || !enlace.trim()}>Usar enlace</button>
        <button type="button" className="boton secundario" onClick={usarMiUbicacion} disabled={buscando}>Usar mi ubicación</button>
      </div>
      {buscando && <p className="ayuda" role="status">Buscando la ubicación…</p>}
      {aviso && <p className={aviso.tipo === 'ok' ? 'aviso-ubicacion ok' : 'aviso-ubicacion'} role="status">{aviso.texto}</p>}
      <div className="rejilla">
        <label>Latitud <span className="obligatorio">*</span>
          <input ref={ref} name="lat" required inputMode="decimal" placeholder="Ej.: -16.5050" value={lat} onChange={(e) => setLat(e.target.value)} />
        </label>
        <label>Longitud <span className="obligatorio">*</span>
          <input name="lon" required inputMode="decimal" placeholder="Ej.: -68.1900" value={lon} onChange={(e) => setLon(e.target.value)} />
        </label>
        <label>Radio de geocerca (m)
          <input name="radio_m" inputMode="numeric" value={radio} onChange={(e) => { radioTocado.current = true; setRadio(e.target.value); }} />
        </label>
      </div>
      <p className="ayuda">
        Haga clic en el mapa sobre el lugar exacto para llenar latitud y longitud. El círculo verde es la geocerca; los círculos cafés son las ubicaciones ya registradas.
        {esNueva && ' El radio se sugiere según el tipo (fábrica 800 m, frontera 1.500 m, destino 3.000 m, punto de ruta 2.000 m) y se puede cambiar.'}
      </p>
      {fueraDelPais && <p className="aviso-ubicacion" role="alert">{fueraDelPais}</p>}
      {cruces.length > 0 && (
        <p className="aviso-ubicacion" role="alert">
          La geocerca se cruza con {cruces.map((c) => `«${c.nombre}» (a ${km(c.distancia)})`).join(', ')}. Un camión podría marcar llegada en el lugar equivocado: reduzca el radio o revise si ya existe.
        </p>
      )}
      <div style={{ height: 360, borderRadius: 10, overflow: 'hidden', border: '1px solid var(--borde)', marginBottom: 12 }}>
        {CLAVE_MAPA_GOOGLE ? (
          <MapaSelectorGoogle clave={CLAVE_MAPA_GOOGLE} punto={punto} radio={radioM} alElegir={elegir} otras={otras} alElegirLugar={alElegirLugar} consulta={consultaCiudad} />
        ) : (
          <MapaSelector punto={punto} radio={radioM} alElegir={elegir} otras={otras} />
        )}
      </div>
    </div>
  );
}

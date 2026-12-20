'use client';
import { createContext, useContext, useEffect, useState } from 'react';
import Link from 'next/link';
import { usePathname } from 'next/navigation';
import { estadoVivo, fechaHoraLaPaz, horaLaPaz, reloj, type Vista } from '@/lib/centroControl';
import type { FilaEnVivo } from './leer';

/**
 * Piezas en vivo del Centro de control. Un solo reloj por pantalla (RelojIot) da la hora; cada pieza cuenta lo que pasó
 * desde que recibió su lectura en este navegador (no usa la hora del servidor, así un reloj del celular adelantado no
 * marca «Sin conexión» por error). Si pasan más de 45 s sin envío del ESP32, el conteo se detiene.
 */
const Ahora = createContext(0);

export function RelojIot({ leidoMs, children }: { leidoMs: number; children: React.ReactNode }) {
  const [ahora, setAhora] = useState(leidoMs);
  useEffect(() => {
    setAhora(Date.now());
    const id = setInterval(() => setAhora(Date.now()), 1000);
    return () => clearInterval(id);
  }, []);
  return <Ahora.Provider value={ahora}>{children}</Ahora.Provider>;
}

function useTranscurrido(leidoMs: number): number {
  const ahora = useContext(Ahora);
  // La base va junto con la lectura que la creó: con una lectura nueva, hasta que el efecto corra, el tiempo
  // transcurrido es 0 (antes se usaba el de la lectura anterior y por un instante podía marcar «Sin conexión»).
  const [marca, setMarca] = useState<{ leido: number; base: number } | null>(null);
  useEffect(() => { setMarca({ leido: leidoMs, base: Date.now() }); }, [leidoMs]);
  return !marca || marca.leido !== leidoMs ? 0 : Math.max(0, (ahora - marca.base) / 1000);
}

function useEstado(fila: FilaEnVivo, leidoMs: number) {
  return estadoVivo(fila, useTranscurrido(leidoMs));
}

const SIMBOLO: Record<Vista['clave'], string> = { operando: '●', detenida: '■', falla: '▲', 'sin-senal': '⊘', 'sin-datos': '○' };

/** Etiqueta de estado con figura y palabra (el color nunca va solo). */
export function ChipEstado({ fila, leidoMs }: { fila: FilaEnVivo; leidoMs: number }) {
  const { vista } = useEstado(fila, leidoMs);
  const texto = vista.clave === 'falla' ? 'Detenida · falla' : vista.texto;
  return <span className={`iot-chip iot-chip-${vista.clave}`} role="status">{SIMBOLO[vista.clave]} {texto}</span>;
}

/** «Desde 06:12 · 03:52:10 sin parar · dato hace 6 s» y sus variantes. */
export function DesdeVivo({ fila, leidoMs }: { fila: FilaEnVivo; leidoMs: number }) {
  const { vista, conectado, enEstadoS, edadS } = useEstado(fila, leidoMs);
  const desde = horaLaPaz(fila.estado_desde).slice(0, 5);
  if (vista.clave === 'sin-datos') return <>Esperando la primera lectura del ESP32</>;
  if (!conectado) return <>Último envío hace <b className="iot-n">{reloj(edadS)}</b> · el reloj se detuvo hasta que vuelva la conexión</>;
  const como = vista.clave === 'operando' ? 'sin parar' : vista.clave === 'falla' ? 'detenida por falla' : 'detenida';
  const tras = fila.trasCorte ? ' (tras corte de señal)' : '';
  return <>Desde {desde}{tras} · <b className="iot-n">{reloj(enEstadoS)}</b> {como} · dato hace {edadS} s</>;
}

/** Horas de marcha de hoy, hh:mm:ss en vivo. */
export function MarchaHoy({ fila, leidoMs }: { fila: FilaEnVivo; leidoMs: number }) {
  const { marchaHoyS } = useEstado(fila, leidoMs);
  return <>{reloj(marchaHoyS)}</>;
}

/** «10:04:06 · hace 6 s». */
export function UltimaLectura({ fila, leidoMs }: { fila: FilaEnVivo; leidoMs: number }) {
  const { edadS } = useEstado(fila, leidoMs);
  return <>{horaLaPaz(fila.captured_at)}{edadS != null ? ` · hace ${edadS < 60 ? `${edadS} s` : reloj(edadS)}` : ''}</>;
}

/** Cabecera: conexión con los ESP32 según el dato más reciente. */
export function ConexionCabecera({ filas, leidoMs }: { filas: FilaEnVivo[]; leidoMs: number }) {
  const t = useTranscurrido(leidoMs);
  const edades = filas.map((f) => f.edad_s).filter((e): e is number => e != null);
  if (edades.length === 0) return <span className="iot-con iot-con-no">○ Sin lecturas todavía</span>;
  const edad = Math.round(Math.min(...edades) + t);
  return edad <= 45
    ? <span className="iot-con iot-con-si">● Conectado · última lectura hace {edad} s</span>
    : <span className="iot-con iot-con-no">⊘ Sin conexión · último envío hace {reloj(edad)}</span>;
}

export function FechaHora() {
  return <>{fechaHoraLaPaz(useContext(Ahora))}</>;
}

type Aviso = { clave: 'falla' | 'sin-senal'; nombre: string; desde: string };

function useAvisos(filas: { nombre: string; fila: FilaEnVivo | null }[], leidoMs: number): Aviso[] {
  const t = useTranscurrido(leidoMs);
  return filas.flatMap(({ nombre, fila }): Aviso[] => {
    if (!fila) return [];
    const { vista } = estadoVivo(fila, t);
    if (vista.clave === 'falla') return [{ clave: 'falla' as const, nombre, desde: horaLaPaz(fila.estado_desde).slice(0, 5) }];
    if (vista.clave === 'sin-senal') return [{ clave: 'sin-senal' as const, nombre, desde: horaLaPaz(fila.received_at).slice(0, 5) }];
    return [];
  });
}

/** Franja de alarmas de E1: falla de motor (entrada GPIO33) y equipo sin conexión. */
export function FranjaAlarmas({ filas, leidoMs }: { filas: { nombre: string; fila: FilaEnVivo | null }[]; leidoMs: number }) {
  const avisos = useAvisos(filas, leidoMs);
  if (avisos.length === 0) return null;
  const fallas = avisos.filter((a) => a.clave === 'falla');
  const primera = fallas[0] ?? avisos[0]!;
  return (
    <div role="status" className={`iot-franja ${fallas.length ? 'iot-franja-alta' : 'iot-franja-sin'}`}>
      {fallas.length ? (
        <span className="iot-franja-titulo"><span className="iot-tri" aria-label="Prioridad alta">1</span><b>{fallas.length === 1 ? '1 alarma alta' : `${fallas.length} alarmas altas`}</b></span>
      ) : (
        <span className="iot-franja-titulo"><span aria-hidden="true">⊘</span><b>Sin conexión</b></span>
      )}
      <span>{primera.nombre} · {primera.clave === 'falla' ? 'Falla de motor' : 'sin envíos del ESP32'} · desde {primera.desde}</span>
      {avisos.length > 1 && <span className="iot-franja-mas">y {avisos.length - 1} aviso{avisos.length > 2 ? 's' : ''} más</span>}
    </div>
  );
}

export function CuentaAlarmas({ filas, leidoMs }: { filas: { nombre: string; fila: FilaEnVivo | null }[]; leidoMs: number }) {
  const n = useAvisos(filas, leidoMs).length;
  return n > 0 ? <span className="iot-insignia" aria-label={`${n} avisos activos`}>{n}</span> : null;
}

/** Enlace de la barra lateral o de la barra inferior, marcado si es la pantalla actual. */
export function EnlaceIot({ href, exacto = false, children, className = '' }: { href: string; exacto?: boolean; children: React.ReactNode; className?: string }) {
  const ruta = usePathname();
  const activo = exacto ? ruta === href : ruta === href || ruta.startsWith(`${href}/`);
  return (
    <Link href={href} className={`${className} ${activo ? 'on' : ''}`.trim()} aria-current={activo ? 'page' : undefined}>
      {children}
    </Link>
  );
}

import { numero, PLACAS } from '@/lib/centroControl';
import type { Extrusora } from './leer';

/** Etiqueta gris de la entrega que trae el dato (E1 a E4) o punteada para un sensor que falta. */
export function Tag({ e, falta }: { e?: string; falta?: string }) {
  if (falta) return <span className="iot-tag iot-tag-falta">{falta}</span>;
  return <span className="iot-tag">{e}</span>;
}

/** Un dato grande. Sin valor muestra «— sin dato» y en qué entrega llega: nunca un número inventado. */
export function Dato({ titulo, e, valor, unidad, sub, grande = true, falta, decimales = 0 }: {
  titulo: string; e: string; valor: number | null | undefined; unidad: string; sub?: string; grande?: boolean; falta?: string; decimales?: number;
}) {
  return (
    <div className="iot-dato">
      <div className="iot-lb">{titulo}<Tag e={e} />{falta && <Tag falta={falta} />}</div>
      {valor == null || !Number.isFinite(valor) ? (
        <>
          <div className={`iot-n iot-vacio ${grande ? 'iot-g' : 'iot-m'}`}>— sin dato</div>
          <div className="iot-s">llega con {e}</div>
        </>
      ) : (
        <>
          <div className={`iot-n ${grande ? 'iot-g' : 'iot-m'}`}>{numero(valor, decimales)}<span className="iot-u">{unidad}</span></div>
          {sub && <div className="iot-s">{sub}</div>}
        </>
      )}
    </div>
  );
}

/** Recuadro de una parte del diseño que todavía no tiene datos: dice qué entrega la trae y qué mostrará. */
export function Pendiente({ titulo, e, children }: { titulo: string; e: string; children: React.ReactNode }) {
  return (
    <section className="iot-p iot-pendiente" aria-label={titulo}>
      <div className="iot-lb">{titulo}<Tag e={e} /></div>
      <p className="iot-s">Pendiente {e}. {children}</p>
    </section>
  );
}

/** «EXT-001 · motor WEG W22 110 kW · 216 A». */
export function placaTexto(x: Extrusora): string {
  const p = PLACAS[x.n];
  const codigo = x.fila?.dispositivo ?? p?.codigo ?? '';
  const kw = x.potencia_kw != null ? `${numero(x.potencia_kw)} kW` : '';
  return [codigo, `motor ${p?.motor ?? ''} ${kw}`.replace(/\s+/g, ' ').trim(), p ? `${p.corrienteNominalA} A` : ''].filter((t) => t && t !== 'motor').join(' · ');
}

/** Carga del motor en % de la corriente nominal de placa, si ya hay corriente (E2). */
export function cargaPct(x: Extrusora): number | null {
  const i = x.fila?.corriente_a;
  const inom = PLACAS[x.n]?.corrienteNominalA;
  return i != null && inom ? (i / inom) * 100 : null;
}

/** Pantalla del menú que todavía no tiene datos: dice qué entrega la trae y qué tendrá. */
export function PantallaPendiente({ titulo, e, que, hoy }: { titulo: string; e: string; que: string; hoy: React.ReactNode }) {
  return (
    <>
      <div className="iot-titular"><h1>{titulo}</h1><Tag e={e} /></div>
      <section className="iot-p iot-aviso" aria-label={`${titulo}: pendiente ${e}`}>
        <div className="iot-aviso-titulo">Esta pantalla llega con {e}</div>
        <p>{que}</p>
        <p className="iot-s">{hoy}</p>
      </section>
    </>
  );
}

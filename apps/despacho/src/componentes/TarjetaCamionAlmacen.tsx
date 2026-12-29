import ChipPagoPedido, { AVISO_ANTICIPADO, type PagoPedido } from './ChipPagoPedido';
import Link from 'next/link';
import ChipPrioridad from './ChipPrioridad';
import { TEXTO_ESTADO_CARGA, type CierreCarga, type EstadoCarga } from '@/lib/inspeccion';
import { compararLotesBalanza, formatoKg } from '@/lib/lotes';
import { horaBo } from '@/lib/patio';
import RelojEspera from './RelojEspera';
import { AVISO_CALIDAD, textoLotes, type AvisosCamion } from '@/lib/porteria';

export interface CamionFabrica {
  id: string;
  mision_id: string;
  kg_lotes: number | null;
  toneladas_cargadas: number | null;
  ticket_balanza: string | null;
  peso_bruto_kg: number | null;
  mision: { codigo: string; cliente: { razon_social: string } | null; destino: { nombre: string } | null } | null;
  vehiculo: { placa: string } | null;
  conductor: { nombre: string } | null;
  transportista: { razon_social: string } | null;
}

export type Paso = { texto: string; estado: 'hecho' | 'actual' | 'pendiente' | 'error' | 'omitido'; detalle?: string };

/**
 * Los cuatro pasos de la carga en fábrica y el siguiente que toca.
 * `aprobada`: hay una inspección aprobada (si no se pasa, se deduce del estado). Un camión liberado
 * por el administrador sin inspección aprobada muestra la inspección como «omitida», aunque ya esté cerrado.
 */
export function pasosCarga(c: CamionFabrica, estado: EstadoCarga, cierre: CierreCarga | undefined, aprobada?: boolean): { pasos: Paso[]; siguiente: string } {
  const liberado = Boolean(cierre?.liberado_en);
  const inspeccion = aprobada ?? (estado === 'cargando' || (estado === 'cerrada' && !liberado));
  const omitida = !inspeccion && liberado;
  const lotes = Number(c.kg_lotes ?? 0) > 0;
  const balanza = Boolean(c.ticket_balanza || c.peso_bruto_kg);
  const precinto = Boolean(cierre?.fin_carga);
  const hechos = [inspeccion || omitida, lotes, balanza, precinto];
  const textos = ['Inspección', 'Lotes', 'Balanza', 'Precinto'];
  const detalles = [
    inspeccion ? 'Aprobada' : omitida ? 'Liberado' : estado === 'rechazado' ? 'Rechazada' : undefined,
    lotes ? formatoKg(Number(c.kg_lotes)) : undefined,
    balanza ? (c.ticket_balanza ? `Ticket ${c.ticket_balanza}` : 'Pesado') : undefined,
    precinto ? cierre?.precinto ?? 'Cerrado' : undefined,
  ];
  const primero = hechos.findIndex((h) => !h);
  const pasos: Paso[] = textos.map((texto, i) => ({
    texto,
    detalle: detalles[i],
    estado: i === 0 && omitida ? 'omitido'
      : hechos[i] ? 'hecho'
      : i === 0 && estado === 'rechazado' ? 'error'
      : i === primero ? 'actual' : 'pendiente',
  }));
  const siguiente = estado === 'cerrada' ? 'Listo: el chofer ya puede iniciar el viaje'
    : estado === 'rechazado' ? 'Limpiar el camión e inspeccionar de nuevo'
    : !inspeccion && !omitida ? 'Inspeccionar el camión'
    : !lotes ? 'Registrar los lotes cargados'
    : !balanza ? 'Registrar el peso de balanza'
    : 'Cerrar la carga con el precinto';
  return { pasos, siguiente };
}

export const mismoNombre = (a?: string | null, b?: string | null) => !!a && !!b && a.trim().toLowerCase() === b.trim().toLowerCase();

/** Llegada a fábrica del camión y umbrales del semáforo (minutos). */
export interface EsperaCamion { hora: string; registrada: boolean; amarilla: number; roja: number }

/** Lo que se carga y los documentos de salida que faltan (A2). */
export interface CargaCamion { producto: string | null; sacos: number | null; faltanDocs: string[]; tolerancia: number }

/** Tarjeta de un camión en fábrica: estado, tiempo en planta, los cuatro pasos de la carga y el siguiente paso. */
export default function TarjetaCamionAlmacen({ camion: c, estado, cierre, aprobada, espera, carga, prioridad, pago, avisos }: { avisos?: AvisosCamion; camion: CamionFabrica; estado: EstadoCarga; cierre?: CierreCarga; aprobada?: boolean; espera?: EsperaCamion; carga?: CargaCamion; prioridad?: { prioridad: string | null; motivo: string | null }; pago?: PagoPedido }) {
  const { pasos, siguiente } = pasosCarga(c, estado, cierre, aprobada);
  const chofer = c.conductor?.nombre;
  const transportista = c.transportista?.razon_social;
  const pesado = Boolean(c.ticket_balanza || c.peso_bruto_kg);
  const dif = carga && pesado ? compararLotesBalanza(c.kg_lotes, c.toneladas_cargadas, carga.tolerancia) : null;
  const pendientes = estado === 'cerrada' ? [] : pasos.filter((p) => p.estado !== 'hecho' && p.estado !== 'omitido').map((p) => p.texto.toLowerCase());
  const falta = [
    pendientes.length ? pendientes.join(', ') : null,
    carga?.faltanDocs.length ? `documentos: ${carga.faltanDocs.join(', ').toLowerCase()}` : null,
  ].filter(Boolean);
  return (
    <li className={`estado-${estado}`}>
      <Link href={`/almacen/${c.id}`} aria-label={`${c.vehiculo?.placa ?? 'Camión'}: ${TEXTO_ESTADO_CARGA[estado]}. Siguiente paso: ${siguiente}`}>
        <span className="almacen-fila1">
          <span className="placa-tabla placa-almacen">{c.vehiculo?.placa ?? 'Sin placa'}</span>
          <span className={`etiqueta carga-${estado}`}>{TEXTO_ESTADO_CARGA[estado]}</span>
          {espera && (
            <span className="espera-camion" title={espera.registrada ? undefined : 'Nadie marcó la llegada: se cuenta desde la primera inspección o el inicio de carga.'}>
              <RelojEspera desde={espera.hora} amarilla={espera.amarilla} roja={espera.roja} />
              <small>en planta desde {horaBo(espera.hora)}{espera.registrada ? '' : ' (aprox.)'}{cierre?.inicio_carga ? ` · carga desde ${horaBo(cierre.inicio_carga)}` : ''}</small>
            </span>
          )}
        </span>
        <span className="detalle">
          <strong>{c.mision?.cliente?.razon_social ?? 'Sin cliente'}</strong> → {c.mision?.destino?.nombre ?? '—'} · {c.mision?.codigo}
          {prioridad && <> <ChipPrioridad prioridad={prioridad.prioridad} titulo={prioridad.motivo} /></>}
          {pago && pago.semaforo !== 'sin_cuotas' && <> <ChipPagoPedido pago={pago} /></>}
          {carga?.producto && <> · {carga.producto}</>}
        </span>
        <span className="detalle">
          {mismoNombre(chofer, transportista)
            ? <>Chofer y transportista: {chofer}</>
            : <>Chofer: {chofer ?? 'sin asignar'}{transportista && <> · Transportista: {transportista}</>}</>}
        </span>
        {pago?.anticipadoSinPago && <span className="aviso-anticipado" role="note">{AVISO_ANTICIPADO}</span>}
        {cierre?.identidad_coincide === false && (
          <span className="falta-salir">En puerta: no coinciden la placa o el chofer{cierre.identidad_nota ? ` (${cierre.identidad_nota})` : ''}</span>
        )}
        <ol className="pasos-carga" aria-hidden="true">
          {pasos.map((p) => <li key={p.texto} className={p.estado}><span className="punto-paso" />{p.texto}</li>)}
        </ol>
        <span className="detalle cifras-carga">
          {c.kg_lotes != null && Number(c.kg_lotes) > 0 && <>Lotes {formatoKg(Number(c.kg_lotes))}{carga?.sacos ? ` (${carga.sacos.toLocaleString('es-BO')} sacos)` : ''}</>}
          {c.toneladas_cargadas != null && (
            <>{c.kg_lotes ? ' · ' : ''}{pesado ? 'Balanza' : 'Previsto'} {Number(c.toneladas_cargadas).toLocaleString('es-BO')} t{pesado && c.ticket_balanza ? ` (ticket ${c.ticket_balanza})` : ''}</>
          )}
          {cierre?.precinto && <> · Precinto {cierre.precinto}</>}
          {dif && (
            <> · <span className={`diferencia-peso ${dif.fuera ? 'fuera' : ''}`}>
              diferencia {dif.difKg > 0 ? '+' : dif.difKg < 0 ? '−' : ''}{formatoKg(Math.abs(Math.round(dif.difKg)))} ({dif.pct.toLocaleString('es-BO', { maximumFractionDigits: 1 })} %){dif.fuera ? ' fuera de tolerancia' : ''}
            </span></>
          )}
        </span>
        {falta.length > 0 && (
          <span className={`falta-salir ${estado === 'cerrada' ? 'solo-docs' : ''}`}>
            {estado === 'cerrada'
              ? `Aviso: falta subir ${carga!.faltanDocs.join(', ').toLowerCase()}`
              : `Falta para salir: ${falta.join(' · ')}`}
          </span>
        )}
        {avisos && avisos.calidad.length > 0 && <span className="falta-salir solo-docs" role="note"><strong>{AVISO_CALIDAD}</strong>: {textoLotes(avisos.calidad)}</span>}
        {avisos?.puerta && <span className="falta-salir solo-docs" role="note">Portería marcó su salida {horaBo(avisos.puerta)}, pero el viaje sigue sin iniciar: revise el cierre de la carga.</span>}
        <span className={`siguiente-paso ${estado === 'cerrada' ? 'listo' : ''}`}>
          {estado === 'cerrada' ? '' : 'Siguiente: '}{siguiente}
          {estado !== 'cerrada' && <span aria-hidden="true"> →</span>}
        </span>
      </Link>
    </li>
  );
}

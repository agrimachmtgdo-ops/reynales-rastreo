import { mensajeLectura } from '@/lib/errores';
import PestanasCarga from '@/componentes/PestanasCarga';
import AvisoLectura from '@/componentes/AvisoLectura';
import { redirect } from 'next/navigation';
import Link from 'next/link';
import { consultarPermisos } from '@/lib/permisosServidor';
import { crearClienteServidor } from '@/lib/supabase/server';
import { num } from '@/lib/erp';
import type { LineaCarga, LoteCarga } from '@/lib/cargaLocal';
import { textoLabores, type EstibaNota, type OpcionesEstiba } from '@/lib/estibaLocal';
import { leerYoVl, MODALIDADES, unidadVenta } from '@/lib/ventaLocal';
import { ComoFunciona, Encabezado, Resultado, SinAcceso } from '../../Pestanas';
import { Chip } from '../../Controles';
import { leerUltimosSacos } from '@/lib/ultimoSacoServidor';
import { plantaYacuiba } from '../../../almacen/v22/PaginaCarga';
import FormularioCarga from './FormularioCarga';
import AvisoContado from '@/componentes/AvisoContado';
import AvisoLotes from '@/componentes/AvisoLotes';
import { leerContadoRechazados } from '@/lib/contadoImpagoServidor';
import { comoObjecion } from '@/lib/calidadSalidas';
import { lotesObjetados, objecionesAntesDeSalir } from '@/lib/calidadSalidasServidor';
import '../ventaLocal.css';

export const dynamic = 'force-dynamic';

const RUTA = '/erp/ventas-locales/carga';

type Planta = { unidad_id: string; planta: string; activa: boolean };
type NotaCarga = {
  id: string; codigo: string; cliente: string; modalidad: string; destino: string | null; forma_pago: string; pagada: boolean; estado: string;
  placa: string | null; conductor: string | null; lineas: LineaCarga[] | null; cargas: { linea_id: string; lote: string; sacos: number }[]; salida_en: string | null;
};

const ESTADO_CARGA: Record<string, { texto: string; tono: 'ok' | 'espera' | 'error' | 'neutral' }> = {
  lista: { texto: 'Lista para cargar', tono: 'ok' },
  por_cobrar: { texto: 'Esperando cobro: no cargar', tono: 'error' },
  cargada: { texto: 'Cargada: espera salida', tono: 'espera' },
  salio: { texto: 'Salió', tono: 'neutral' },
};

/** Venta local › Carga del día (VL4, diseño Subframe 03): almacén carga cada nota cobrada eligiendo el lote; sin montos. */
export default async function PaginaCargaVentaLocal({ searchParams }: { searchParams: Promise<{ ok?: string; error?: string; planta?: string }> }) {
  const { ok, error, planta: elegida } = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: yoCrudo, error: eYo } = await supabase.rpc('vl_yo');
  if (eYo) {
    return (
      <>
      <AvisoLectura />
      <section className="tarjeta">
        <h1>Carga de ventas locales</h1>
        <div className="mensaje-error">{mensajeLectura('las ventas locales', eYo)}</div>
      </section>
      </>
    );
  }
  const yo = leerYoVl(yoCrudo);
  if (!yo.carga && !yo.ve && !yo.porteria) return <><AvisoLectura /><SinAcceso titulo="Carga de ventas locales" /></>;
  const { data: pData } = await supabase.rpc('vl_plantas_lista');
  const plantas = ((pData ?? []) as Planta[]).filter((p) => p.activa);
  const yacuiba = plantaYacuiba(plantas), planta = plantas.find((p) => p.unidad_id === elegida) ?? yacuiba ?? plantas[0];
  // Yacuiba usa Preparación y carga V2.2; otra planta conserva esta pantalla.
  if (planta && planta === yacuiba && !ok && !error) { const { data: permisos } = await consultarPermisos(supabase); if (permisos.registraCarga || permisos.veBalance) redirect('/almacen?ver=local'); }
  if (!planta) {
    return (
      <>
      <AvisoLectura />
        <PestanasCarga activa="local" />
        <Encabezado titulo="Carga de ventas locales" />
        <section className="erp-tarjeta"><p className="erp-vacio">Ninguna planta está habilitada para venta local.</p></section>
      </>
    );
  }
  const { data: nData } = await supabase.rpc('vl_carga_dia', { p_unidad: planta.unidad_id });
  const notas = (nData ?? []) as NotaCarga[];
  const listas = notas.filter((n) => n.estado === 'lista').length;
  // Lo disponible de cada lote para cada nota, sin lo retenido ni lo reservado para otra venta.
  const { data: lData, error: eLotes } = listas > 0 && yo.carga ? await supabase.rpc('vl_carga_lotes', { p_unidad: planta.unidad_id }) : { data: [], error: null };
  const lotes = (lData ?? []) as LoteCarga[];
  // Estibaje: cuadrillas y trabajos para anotar quién carga, y quién cargó lo ya registrado. Sin montos para almacén.
  const [{ data: oData, error: eOpciones }, { data: enData }, ultimos] = await Promise.all([
    listas > 0 && yo.carga ? supabase.rpc('estiba_opciones') : Promise.resolve({ data: null, error: null }),
    notas.some((n) => n.cargas.length > 0) ? supabase.rpc('vl_estiba_notas', { p_unidad: planta.unidad_id }) : Promise.resolve({ data: [] }),
    listas > 0 && yo.carga ? leerUltimosSacos(supabase) : Promise.resolve(null),
  ]);
  const opciones = oData as OpcionesEstiba | null;
  const estibajes = new Map(((enData ?? []) as EstibaNota[]).map((x) => [x.nota_id, x]));
  const volver = `${RUTA}?planta=${planta.unidad_id}`;
  // Qué objeta Calidad: de los lotes que servirían a cada nota lista, y de lo ya cargado antes de su salida.
  const [porCargar, antesDeSalir, contado] = await Promise.all([
    yo.carga ? Promise.all(notas.filter((n) => n.estado === 'lista').slice(0, 40).map(async (n) => [n.id, (await lotesObjetados(supabase, { nota: n.id })) ?? []] as const)).then((x) => new Map(x)) : null,
    notas.some((n) => n.estado === 'cargada') ? objecionesAntesDeSalir(supabase, [], notas.filter((n) => n.estado === 'cargada').map((n) => n.id)) : null,
    notas.length ? leerContadoRechazados(supabase) : [],
  ]);
  const rechazada = new Map(contado.map((c) => [c.id, c]));

  return (
    <>
      <AvisoLectura />
      <PestanasCarga activa="local" />
      <Encabezado titulo="Carga de ventas locales" ayuda={`${planta.planta} · ${listas} ${listas === 1 ? 'nota lista' : 'notas listas'} para cargar`}>
        <Link className="boton secundario" href="/porteria">Portería</Link>
      </Encabezado>
      <ComoFunciona>
        <p>Solo se carga una nota cobrada (o a crédito aprobado). Si su cobro se rechaza, deja de cargarse y de salir hasta que se vuelva a cobrar completa o Gerencia la autorice. Almacén elige los lotes de cada producto con «Agregar lote» y escribe los sacos contados: la suma debe ser exactamente la de la nota. El descarte de soya se vende a granel: se escriben los kilos de la balanza.</p>
        <p>«Sugerir distribución» propone primero los lotes que vencen antes. Es una propuesta: Almacén corrige lo que haga falta y confirma que coincide con lo que contó en el camión.</p>
        <p>No se carga un lote sin liberar, retenido, rechazado, en reproceso o vencido, ni lo reservado para otra venta. Al registrar, el sistema vuelve a revisar la existencia y recién entonces descuenta cada lote.</p>
        <p>En «Estibaje de la carga» se anota quién cargó: cuadrilla externa, personal de planta, personal del comprador, máquina o varios. Solo la cuadrilla externa genera pago, por saco, con la tarifa de siempre. No cambia la nota ni la deuda del cliente.</p>
        <p>Después, portería registra la salida con la placa y el conductor. Esta pantalla no muestra montos.</p>
      </ComoFunciona>
      <Resultado ok={ok} error={error} />

      {plantas.length > 1 && (
        <div className="erp-filtros">
          <div className="segmento-estado">
            {plantas.map((p) => (
              <Link key={p.unidad_id} href={`${RUTA}?planta=${p.unidad_id}`} aria-current={p.unidad_id === planta.unidad_id ? 'page' : undefined}>{p.planta}</Link>
            ))}
          </div>
        </div>
      )}

      {notas.length === 0 && <section className="erp-tarjeta"><p className="erp-vacio">No hay ventas locales para cargar hoy.</p></section>}

      {notas.map((n) => {
        const e = rechazada.get(n.id)?.bloqueada ? { texto: 'Cobro rechazado: no cargar', tono: 'error' as const } : ESTADO_CARGA[n.estado] ?? { texto: n.estado, tono: 'neutral' as const };
        return (
          <section key={n.id} className="erp-tarjeta vl-carga">
            <div className="erp-tarjeta-cabeza">
              <h2>{n.codigo} · {n.cliente}</h2>
              <Chip tono={e.tono}>{e.texto}</Chip>
            </div>
            <p className="ayuda">{MODALIDADES[n.modalidad] ?? n.modalidad}{n.destino ? ` · ${n.destino}` : ''}{n.forma_pago === 'credito' ? ' · a crédito' : ''}
              {n.placa || n.conductor ? ` · ${[n.placa, n.conductor].filter(Boolean).join(' · ')}` : ''}
              {n.salida_en ? ` · salió ${new Date(n.salida_en).toLocaleTimeString('es-BO', { timeZone: 'America/La_Paz', hour: '2-digit', minute: '2-digit' })}` : ''}</p>
            <AvisoContado venta={n.estado === 'salio' ? undefined : rechazada.get(n.id)}>{yo.ve && <p><Link href={`/erp/ventas-locales?id=${n.id}`}>Abrir la nota</Link></p>}</AvisoContado>
            <AvisoLotes titulo="Lotes de estos productos que Calidad no liberó" objeciones={porCargar?.get(n.id) ?? []} excepcion={`/existencias/excepciones?nota=${n.id}`} />
            <AvisoLotes titulo="Cargada con lotes que Calidad objeta: Portería no la deja salir sin excepción" objeciones={(antesDeSalir?.get(n.id) ?? []).map(comoObjecion)} excepcion={`/existencias/excepciones?nota=${n.id}`} />
            {n.estado === 'lista' && rechazada.get(n.id)?.bloqueada ? null : n.estado === 'lista' && yo.carga && eLotes ? (
              <div className="mensaje-error">{mensajeLectura('la existencia disponible de los lotes', eLotes)} Sin ella no se registra la carga.</div>
            ) : n.estado === 'lista' && yo.carga && (eOpciones || !opciones) ? (
              <div className="mensaje-error">{mensajeLectura('las cuadrillas y los trabajos de estiba', eOpciones)} Sin ellas no se registra la carga.</div>
            ) : n.estado === 'lista' && yo.carga ? (
              <FormularioCarga id={n.id} codigo={n.codigo} volver={volver} lineas={n.lineas ?? []} lotes={lotes.filter((x) => x.nota_id === n.id)} opciones={opciones!} ultimos={ultimos} />
            ) : (
              <ul className="erp-lista-simple">
                {(n.lineas ?? []).map((l) => {
                  const cargado = n.cargas.filter((c) => c.linea_id === l.linea_id);
                  return (
                    <li key={l.linea_id}>
                      <span>{l.producto} · {num(l.sacos).toLocaleString('es-BO')} {unidadVenta(l.presentacion)}</span>
                      <span className="ayuda">{cargado.length ? cargado.map((c) => `lote ${c.lote}: ${num(c.sacos).toLocaleString('es-BO')}`).join(' · ') : n.estado === 'por_cobrar' ? 'No cargar hasta que la contadora cobre' : '—'}</span>
                    </li>
                  );
                })}
                {n.cargas.length > 0 && estibajes.has(n.id) ? (
                  <li>
                    <span>Estibaje{estibajes.get(n.id)!.labores ? `: ${textoLabores(estibajes.get(n.id)!.labores)}` : ''}</span>
                    {estibajes.get(n.id)!.faltan ? <Link href="/almacen/estiba?vista=trabajos#por-identificar">Falta identificar quién cargó</Link> : null}
                  </li>
                ) : null}
              </ul>
            )}
          </section>
        );
      })}
    </>
  );
}

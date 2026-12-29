import Link from 'next/link';
import AvisoLectura from '@/componentes/AvisoLectura';
import { crearClienteServidor } from '@/lib/supabase/server';
import { mensajeError } from '@/lib/errores';
import { fechaHoraBo } from '@/lib/fechas';
import { ESTADOS, ESTADOS_COBRO } from '@/lib/erp';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { NOMBRE_CLASE, type Operacion } from '@/lib/ficha';
import { Encabezado, FaltaMigracion, Resultado, SinAcceso } from '../Pestanas';
import { Chip, tonoEstado } from '../Controles';
import Imprimir from '../Imprimir';
import Respaldo from './Respaldo';
import RechazoCobro from './RechazoCobro';
import type { FichaObligacion } from '@/lib/recorridoCompras';
import type { RechazoCobro as Rechazo } from '@/lib/cobroRechazado';

export const dynamic = 'force-dynamic';

type Moneda = 'BOB' | 'USD';
type Rastro = Operacion & {
  tercero_id: string; tercero: string; saldo: number | null;
  pasos: { en: string; que: string; quien: string | null; nota: string | null }[];
  lazos: { tipo: string; id: string; documento: string | null; relacion: string; fecha: string; moneda: Moneda; monto: number; vigente: boolean }[];
};
const ORIGINAL: Record<string, (id: string) => string> = { compra: (id) => `/erp/compras/${id}`, soya: (id) => `/erp/soya?lote=${id}`, flete: () => '/erp/fletes', estiba: () => '/erp/estiba' };

/** ERP › Recorrido de un documento (F2): de dónde viene, qué lo pagó o a qué se aplicó y quién hizo cada paso. */
export default async function PaginaDocumento({ searchParams }: { searchParams: Promise<{ tipo?: string; id?: string; ok?: string; error?: string }> }) {
  const { tipo = '', id = '', ok, error: aviso } = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: yoCrudo, error: eYo } = await supabase.rpc('fin_yo');
  if (eYo) return <><AvisoLectura /><FaltaMigracion error={eYo} titulo="Documento" /></>;
  const yo = yoCrudo as { ve: boolean; registra: boolean; restringido: boolean };
  if (!yo.ve) return <><AvisoLectura /><SinAcceso titulo="Documento" /></>;
  const { data, error } = /^[0-9a-f-]{36}$/i.test(id) ? await supabase.rpc('fin_rastro', { p_tipo: tipo, p_id: id }) : { data: null, error: { message: 'Ese documento no existe.' } };
  if (error) return <><AvisoLectura /><Encabezado titulo="Documento" /><p className="erp-aviso error" role="alert">{mensajeError(error)}</p></>;
  const d = data as Rastro;
  // F4: sin su migración, o para quien no ve compras, la ficha queda como antes.
  const { data: obligacion } = ORIGINAL[d.tipo] && !yo.restringido ? await supabase.rpc('erp_compras_obligacion', { p_tipo: tipo, p_id: id }) : { data: null };
  // Decisión 7: sin su migración, la ficha del cobro queda como antes.
  const { data: rechazo } = d.tipo === 'cobro' && ['confirmado', 'rechazado'].includes(d.estado) ? await supabase.rpc('erp_cobro_rechazo_ver', { p_id: id }) : { data: null };
  const cifra = (n: number | null) => (n === null || !d.moneda ? '—' : monto(Number(n), d.moneda));
  const estado = (d.tipo === 'cobro' ? ESTADOS_COBRO[d.estado] : ESTADOS[d.estado]) ?? d.estado.charAt(0).toUpperCase() + d.estado.slice(1);
  return (
    <>
      <AvisoLectura />
      <Encabezado titulo={d.documento.startsWith(NOMBRE_CLASE[d.clase]) ? d.documento : `${NOMBRE_CLASE[d.clase]} ${d.documento}`} ayuda={<><Link href={`/erp/terceros/${d.tercero_id}`}>{d.tercero}</Link>{d.detalle ? ` · ${d.detalle}` : ''}</>}>
        {d.archivo && !yo.restringido ? <a className="boton secundario erp-boton-link" href={`/erp/documento/archivo?tipo=${d.tipo}&id=${d.id}`} target="_blank" rel="noreferrer">Ver comprobante</a> : null}
        {ORIGINAL[d.tipo] && !yo.restringido ? <Link className="boton secundario erp-boton-link" href={ORIGINAL[d.tipo]!(d.id)}>Abrir registro</Link> : null}
        <Imprimir />
      </Encabezado>
      <Resultado ok={ok} error={aviso} />
      <section className="erp-cifras" aria-label="Datos del documento">
        <div className="erp-cifra"><span>Importe</span><strong>{cifra(d.importe)}</strong></div>
        <div className="erp-cifra"><span>Saldo</span><strong>{cifra(d.saldo)}</strong></div>
        <div className="erp-cifra"><span>Fecha</span><strong>{fechaCorta(d.fecha)}</strong><small>{d.vence ? `Vence el ${fechaCorta(d.vence)}` : 'Sin vencimiento'}</small></div>
        <div className="erp-cifra"><span>Planta</span><strong>{d.unidad ?? <Chip tono="espera">Sin planta</Chip>}</strong></div>
        <div className="erp-cifra"><span>Estado</span><strong><Chip tono={tonoEstado(d.estado)}>{estado}</Chip></strong></div>
      </section>
      {obligacion ? <Respaldo o={obligacion as FichaObligacion} registra={yo.registra} /> : null}
      {rechazo ? <RechazoCobro id={d.id} documento={d.documento} r={rechazo as Rechazo} /> : null}
      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza"><h2>Documentos relacionados</h2></div>
        {d.lazos.length === 0 ? <p className="erp-vacio">Todavía no tiene cobros, pagos ni aplicaciones.</p> : (
          <div className="erp-tabla-envoltura"><table className="erp-tabla">
            <thead><tr><th>Fecha</th><th>Relación</th><th>Documento</th><th className="num">Importe</th><th>Estado</th></tr></thead>
            <tbody>{d.lazos.map((l, i) => <tr key={i}><td>{fechaCorta(l.fecha)}</td><td>{l.relacion}</td><td><Link href={`/erp/documento?tipo=${l.tipo}&id=${l.id}`}>{l.documento ?? 'Ver'}</Link></td><td className="num">{cifra(l.monto)}</td>
              <td>{l.vigente ? <Chip tono="ok">Vigente</Chip> : <Chip>Sin efecto</Chip>}</td></tr>)}</tbody>
          </table></div>
        )}
      </section>
      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza"><h2>Recorrido</h2></div>
        <div className="erp-tabla-envoltura"><table className="erp-tabla erp-tabla-ajusta">
          <thead><tr><th>Fecha y hora</th><th>Paso</th><th>Usuario</th><th>Nota</th></tr></thead>
          <tbody>{d.pasos.map((p, i) => <tr key={i}><td>{fechaHoraBo(p.en)}</td><td>{p.que}</td><td>{p.quien ?? '—'}</td><td>{p.nota}</td></tr>)}</tbody>
        </table></div>
      </section>
    </>
  );
}

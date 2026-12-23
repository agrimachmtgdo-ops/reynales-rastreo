import Link from 'next/link';
import AvisoLectura from '@/componentes/AvisoLectura';
import { crearClienteServidor } from '@/lib/supabase/server';
import { hoyLaPaz, num, type Moneda } from '@/lib/erp';
import { nombreMes } from '@/lib/erpCierre';
import { fechaHoraBo } from '@/lib/fechas';
import { monto } from '@/lib/tesoreria';
import { mesValido, sumarMeses, uso, type FilaPresupuesto, type Opciones } from '@/lib/costoLote';
import { ComoFunciona, Encabezado, FaltaMigracion, Resultado, SinAcceso } from '../Pestanas';
import { Chip, type Tono } from '../Controles';
import Confirmar from '../Confirmar';
import BotonEnviar from '../Envio';
import { decidirPresupuesto, proponerPresupuesto } from '../acciones';

export const dynamic = 'force-dynamic';

type Propuesto = { id: string; numero: number; centro: string; moneda: Moneda; monto: number; nota: string | null; por: string | null; mio: boolean; vigente: number | null };
type Pasado = { numero: number; centro: string; moneda: Moneda; monto: number; estado: string; motivo: string | null; por: string | null; decidido_por: string | null; decidido_en: string | null };
type Vista = { mes: string; gg: boolean; filas: FilaPresupuesto[]; propuestos: Propuesto[]; historial: Pasado[] };

const TITULO = 'Presupuesto por centro';
const ESTADOS: Record<string, [string, Tono]> = { aprobado: ['Vigente', 'ok'], rechazado: ['Rechazado', 'error'], reemplazado: ['Reemplazado', 'neutral'] };

/** Finanzas › Presupuesto (F8): cuánto tiene cada centro en el mes, cuánto está comprometido, cuánto se ejecutó y cuánto queda. */
export default async function PaginaPresupuesto({ searchParams }: { searchParams: Promise<{ ok?: string; error?: string; mes?: string }> }) {
  const q = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: yoCrudo, error: eYo } = await supabase.rpc('fin_yo');
  if (eYo) return <><AvisoLectura /><FaltaMigracion error={eYo} titulo={TITULO} /></>;
  if (!(yoCrudo as { ve: boolean }).ve) return <><AvisoLectura /><SinAcceso titulo={TITULO} /></>;
  const mes = mesValido(q.mes, hoyLaPaz());
  const volver = `/erp/presupuesto?mes=${mes}`;
  const [vR, oR] = await Promise.all([supabase.rpc('cos_presupuesto_ver', { p_mes: mes }), supabase.rpc('cos_opciones', { p_mes: mes })]);
  const falla = vR.error ?? oR.error;
  if (falla) return <><AvisoLectura /><FaltaMigracion error={falla} titulo={TITULO} /></>;
  const v = vR.data as Vista;
  const op = oR.data as Opciones;
  const excedidos = v.filas.filter((f) => f.disponible !== null && num(f.disponible) < 0).length;

  return (
    <>
      <AvisoLectura />
      <Encabezado titulo={TITULO} ayuda={`${nombreMes(mes)}. Bolivianos y dólares por separado.`}>
        <nav className="erp-vistas" aria-label="Mes">
          <Link href={`/erp/presupuesto?mes=${sumarMeses(mes, -1)}`}>← {nombreMes(sumarMeses(mes, -1))}</Link>
          <Link href={`/erp/presupuesto?mes=${sumarMeses(mes, 1)}`}>{nombreMes(sumarMeses(mes, 1))} →</Link>
        </nav>
        <form action={proponerPresupuesto}><input type="hidden" name="volver" value={volver} /><input type="hidden" name="mes" value={mes} />
          <Confirmar texto="Proponer presupuesto" claseBoton="boton" titulo={`Presupuesto de ${nombreMes(mes)}`} detalle="Lo aprueba el Gerente General. Si el centro ya tiene uno, el nuevo lo reemplaza." confirmar="Proponer">
            <label className="erp-campo">Centro de costo<select name="centro" required defaultValue=""><option value="" disabled>Elija…</option>{op.centros.map((c) => <option key={c.id} value={c.id}>{c.nombre}</option>)}</select></label>
            <label className="erp-campo">Moneda<select name="moneda" defaultValue="BOB"><option value="BOB">Bolivianos</option><option value="USD">Dólares</option></select></label>
            <label className="erp-campo">Importe del mes<input name="monto" required inputMode="decimal" placeholder="0,00" /></label>
            <label className="erp-campo">Nota <span className="erp-obligatorio">opcional</span><input name="nota" maxLength={300} /></label>
          </Confirmar></form>
      </Encabezado>
      <ComoFunciona>
        <p>Una compra aprobada compromete el presupuesto del mes en que se hizo. Al recibirla, lo recibido pasa de comprometido a ejecutado: la suma no cambia.</p>
        <p>También son ejecución los gastos cargados sin compra, como la planilla o la luz. Una estimación se ve aparte y no consume presupuesto.</p>
        <p>Pasarse del presupuesto no detiene ninguna compra: se avisa aquí.</p>
      </ComoFunciona>
      <Resultado ok={q.ok} error={q.error} />
      {excedidos > 0 ? <p className="mensaje-aviso" role="status">{excedidos === 1 ? 'Un centro superó' : `${excedidos} centros superaron`} su presupuesto del mes.</p> : null}
      {v.propuestos.length > 0 ? (
        <section className="erp-tarjeta erp-tarjeta-tabla">
          <div className="erp-tarjeta-cabeza"><h2>Por aprobar</h2></div>
          <div className="erp-tabla-envoltura"><table className="erp-tabla">
            <thead><tr><th>Centro</th><th className="num">Vigente</th><th className="num">Propuesto</th><th className="num"><span className="sr-only">Acciones</span></th></tr></thead>
            <tbody>{v.propuestos.map((b) => (
              <tr key={b.id}><td><strong>{b.centro}</strong><span className="erp-secundario">{[b.nota, b.por].filter(Boolean).join(' · ')}</span></td><td className="num">{b.vigente === null ? '—' : monto(num(b.vigente), b.moneda)}</td><td className="num"><strong>{monto(num(b.monto), b.moneda)}</strong></td>
                <td>{v.gg && !b.mio ? <div className="erp-decidir">
                  <form action={decidirPresupuesto}><input type="hidden" name="id" value={b.id} /><input type="hidden" name="volver" value={volver} /><BotonEnviar texto="Aprobar" className="boton boton-chico" name="decision" value="aprobar" /></form>
                  <form action={decidirPresupuesto}><input type="hidden" name="id" value={b.id} /><input type="hidden" name="volver" value={volver} /><input type="hidden" name="decision" value="rechazar" /><Confirmar texto="Rechazar" titulo="Rechazar presupuesto" confirmar="Rechazar" peligro motivo /></form>
                </div> : <span className="erp-secundario">Espera al Gerente General</span>}</td></tr>
            ))}</tbody>
          </table></div>
        </section>
      ) : null}
      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza"><h2>Ejecución del mes</h2></div>
        {v.filas.length === 0 ? <p className="erp-vacio">Este mes no tiene presupuestos, compras ni gastos cargados.</p> : (
          <div className="erp-tabla-envoltura"><table className="erp-tabla">
            <thead><tr><th>Centro</th><th className="num">Presupuesto</th><th className="num">Comprometido</th><th className="num">Ejecutado</th><th className="num">Disponible</th><th className="num">Uso</th></tr></thead>
            <tbody>{v.filas.map((f) => {
              const p = uso(f);
              return (
                <tr key={`${f.centro_id}${f.moneda}`}><td><strong>{f.centro}</strong><span className="erp-secundario">{[num(f.tramite) > 0 ? `${monto(num(f.tramite), f.moneda)} en compras por aprobar` : null, num(f.estimado) > 0 ? `${monto(num(f.estimado), f.moneda)} estimado` : null].filter(Boolean).join(' · ')}</span></td>
                  <td className="num">{f.presupuesto === null ? 'Sin presupuesto' : monto(num(f.presupuesto), f.moneda)}</td><td className="num">{num(f.comprometido) ? monto(num(f.comprometido), f.moneda) : '—'}</td><td className="num">{num(f.ejecutado) ? monto(num(f.ejecutado), f.moneda) : '—'}</td>
                  <td className={`num${f.disponible !== null && num(f.disponible) < 0 ? ' erp-vencido' : ''}`}>{f.disponible === null ? '—' : <strong>{monto(num(f.disponible), f.moneda)}</strong>}</td><td className="num">{p === null ? '—' : <Chip tono={p > 100 ? 'error' : p >= 90 ? 'espera' : 'neutral'}>{p} %</Chip>}</td></tr>
              );
            })}</tbody>
          </table></div>
        )}
      </section>
      {v.historial.length > 0 ? (
        <section className="erp-tarjeta erp-tarjeta-tabla">
          <div className="erp-tarjeta-cabeza"><h2>Decisiones del mes</h2></div>
          <div className="erp-tabla-envoltura"><table className="erp-tabla">
            <thead><tr><th>Centro</th><th className="num">Importe</th><th>Decidió</th><th>Estado</th></tr></thead>
            <tbody>{v.historial.map((h) => <tr key={h.numero}><td><strong>{h.centro}</strong><span className="erp-secundario">{[h.motivo, h.por].filter(Boolean).join(' · ')}</span></td><td className="num">{monto(num(h.monto), h.moneda)}</td><td>{h.decidido_por}<span className="erp-secundario">{h.decidido_en ? fechaHoraBo(h.decidido_en) : null}</span></td><td><Chip tono={ESTADOS[h.estado]?.[1]}>{ESTADOS[h.estado]?.[0] ?? h.estado}</Chip></td></tr>)}</tbody>
          </table></div>
        </section>
      ) : null}
    </>
  );
}

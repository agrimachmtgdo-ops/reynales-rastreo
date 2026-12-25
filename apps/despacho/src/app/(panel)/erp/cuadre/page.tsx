import Link from 'next/link';
import AvisoLectura from '@/componentes/AvisoLectura';
import { crearClienteServidor } from '@/lib/supabase/server';
import { hoyLaPaz, num } from '@/lib/erp';
import { fechaCorta, monto } from '@/lib/tesoreria';
import type { Moneda } from '@/lib/prevision';
import { ComoFunciona, Encabezado, FaltaMigracion, Resultado, SinAcceso } from '../Pestanas';
import { Chip } from '../Controles';
import CampoFecha from '../CampoFecha';

export const dynamic = 'force-dynamic';

type Fila = {
  cuenta_id: string; unidad: string | null; nombre: string; clase: 'banco' | 'caja'; moneda: Moneda; inicial: number; entradas: number; salidas: number; final: number; movimientos: number; sin_evidencia: number;
  importe_sin_evidencia: number; conciliada_hasta: string | null; ultimo_arqueo: string | null; diferencia_arqueo: number | null; con_apertura: boolean;
};
const TITULO = 'Cuadre de cuentas';
const FECHA = /^\d{4}-\d{2}-\d{2}$/;

/** Tesorería › Cuadre de cuentas (F7): saldo inicial, entradas, salidas y final de cada cuenta, frente a su extracto o su arqueo. Solo lectura. */
export default async function PaginaCuadre({ searchParams }: { searchParams: Promise<{ desde?: string; hasta?: string }> }) {
  const q = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: yoCrudo, error: eYo } = await supabase.rpc('fin_yo');
  if (eYo) return <><AvisoLectura /><FaltaMigracion error={eYo} titulo={TITULO} /></>;
  const yo = yoCrudo as { ve: boolean; restringido: boolean };
  if (!yo.ve) return <><AvisoLectura /><SinAcceso titulo={TITULO} /></>;
  const hoy = hoyLaPaz();
  const hasta = q.hasta && FECHA.test(q.hasta) && q.hasta <= hoy ? q.hasta : hoy;
  const desde = q.desde && FECHA.test(q.desde) && q.desde <= hasta ? q.desde : `${hasta.slice(0, 8)}01`;
  const { data, error } = await supabase.rpc('tes_cuadre', { p_desde: desde, p_hasta: hasta, p_unidad: null });
  if (error) return <><AvisoLectura /><FaltaMigracion error={error} titulo={TITULO} /></>;
  const filas = (data ?? []) as Fila[];
  const total = (m: Moneda, k: 'inicial' | 'entradas' | 'salidas' | 'final' | 'importe_sin_evidencia') => Math.round(filas.filter((f) => f.moneda === m).reduce((a, f) => a + num(f[k]), 0) * 100) / 100;

  return (
    <>
      <AvisoLectura />
      <Encabezado titulo={TITULO} ayuda={`Del ${fechaCorta(desde)} al ${fechaCorta(hasta)}.`}>
        <form className="erp-filtros" action="/erp/cuadre">
          <CampoFecha key={`d${desde}`} nombre="desde" etiqueta="Desde" valor={desde} max={hoy} /><CampoFecha key={`h${hasta}`} nombre="hasta" etiqueta="Hasta" valor={hasta} max={hoy} />
          <button className="boton secundario">Ver</button>
        </form>
      </Encabezado>
      <ComoFunciona>
        <p>El saldo final es el inicial más las entradas menos las salidas del período. Cada movimiento de un banco queda respaldado al marcarlo en su conciliación; el de una caja, con un arqueo posterior.</p>
        <p>Los traspasos entre cuentas figuran en las dos: suman en una y restan en la otra.</p>
      </ComoFunciona>
      <Resultado />
      {(['BOB', 'USD'] as Moneda[]).map((m) => {
        const suyas = filas.filter((f) => f.moneda === m);
        if (!suyas.length) return null;
        return (
          <section key={m} className="erp-tarjeta erp-tarjeta-tabla">
            <div className="erp-tarjeta-cabeza"><h2>{m === 'USD' ? 'Dólares' : 'Bolivianos'}</h2></div>
            <div className="erp-tabla-envoltura"><table className="erp-tabla">
              <thead><tr><th>Cuenta</th><th className="num">Inicial</th><th className="num">Entradas</th><th className="num">Salidas</th><th className="num">Final</th><th className="num">Sin respaldo</th><th>Última comprobación</th></tr></thead>
              <tbody>{suyas.map((f) => (
                <tr key={f.cuenta_id}>
                  <td>{yo.restringido ? <strong>{f.nombre}</strong> : <Link href={`/erp/cuentas?cuenta=${f.cuenta_id}`}><strong>{f.nombre}</strong></Link>}<span className="erp-secundario">{f.unidad ?? 'Sin planta'}</span>{f.con_apertura ? null : <Chip tono="espera">Sin saldo inicial aprobado</Chip>}</td>
                  <td className="num">{monto(num(f.inicial), m)}</td><td className="num">{monto(num(f.entradas), m)}</td><td className="num">{monto(num(f.salidas), m)}</td>
                  <td className={`num${num(f.final) < 0 ? ' erp-vencido' : ''}`}><strong>{monto(num(f.final), m)}</strong></td>
                  <td className="num">{f.sin_evidencia > 0 ? <>{monto(num(f.importe_sin_evidencia), m)}<span className="erp-secundario">{f.sin_evidencia} de {f.movimientos}</span></> : '—'}</td>
                  <td>{f.clase === 'banco' ? (f.conciliada_hasta ? `Conciliada hasta el ${fechaCorta(f.conciliada_hasta)}` : 'Sin conciliar') : f.ultimo_arqueo ? <>Arqueo del {fechaCorta(f.ultimo_arqueo)}{num(f.diferencia_arqueo) !== 0 ? <span className="erp-secundario">Diferencia: {monto(num(f.diferencia_arqueo), m)}</span> : null}</> : 'Sin arqueo'}</td>
                </tr>
              ))}</tbody>
              <tfoot><tr><td>Total</td><td className="num">{monto(total(m, 'inicial'), m)}</td><td className="num">{monto(total(m, 'entradas'), m)}</td><td className="num">{monto(total(m, 'salidas'), m)}</td><td className="num">{monto(total(m, 'final'), m)}</td><td className="num">{monto(total(m, 'importe_sin_evidencia'), m)}</td><td /></tr></tfoot>
            </table></div>
          </section>
        );
      })}
      {filas.length === 0 ? <section className="erp-tarjeta"><p>No hay cuentas de la empresa registradas.</p></section> : null}
    </>
  );
}

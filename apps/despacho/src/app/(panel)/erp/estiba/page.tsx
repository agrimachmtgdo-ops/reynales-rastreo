import { crearClienteServidor } from '@/lib/supabase/server';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { ESTADOS, leerYo, num } from '@/lib/erp';
import PestanasErp, { FaltaMigracion, Resultado, SinAcceso } from '../Pestanas';
import { Decidir } from '../Controles';
import { liquidarEstiba } from '../acciones';

export const dynamic = 'force-dynamic';

type Pendiente = { asignacion_id: string; cuadrilla_id: string; tercero_id: string | null; cuadrilla: string; fecha: string; mision: string; placa: string | null; monto_bs: number };
type Liq = { id: string; numero: number; cuadrilla: string; modalidad: string; cargas: number; total: number; estado: string; registrado_por: string; registrado_en: string; motivo: string | null; puedo_aprobar: boolean };

/** ERP › Estiba: se liquida el día de la carga o acumulado; la aprueba el Jefe administrativo financiero o el Gerente General. */
export default async function PaginaEstiba({ searchParams }: { searchParams: Promise<{ ok?: string; error?: string }> }) {
  const { ok, error } = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: yoCrudo, error: eYo } = await supabase.rpc('erp_yo');
  if (eYo) return <FaltaMigracion titulo="Estiba" />;
  const yo = leerYo(yoCrudo);
  if (!yo.registra) return <SinAcceso titulo="Estiba" />;
  const [pend, lista] = await Promise.all([supabase.rpc('erp_estiba_pendientes'), supabase.rpc('erp_estiba_lista')]);
  const pendientes = (pend.data ?? []) as Pendiente[];
  const liqs = (lista.data ?? []) as Liq[];
  const porCuadrilla = new Map<string, Pendiente[]>();
  for (const p of pendientes) porCuadrilla.set(p.cuadrilla_id, [...(porCuadrilla.get(p.cuadrilla_id) ?? []), p]);

  return (
    <div className="pagina-pedidos pagina-tesoreria">
      <div className="cabecera-pagina teso-cabecera">
        <div>
          <p className="teso-antetitulo">ERP · Compras</p>
          <h1>Estiba</h1>
          <p className="ayuda">Cargas de las cuadrillas sin liquidar. Se liquida el día de la carga o acumulado; la aprueba el Jefe administrativo financiero
            o el Gerente General, sin importar el monto. Los anticipos se registran en «Anticipos y pagos».</p>
        </div>
      </div>
      <PestanasErp activa="estiba" />
      <Resultado ok={ok} error={error} />

      <section className="tarjeta">
        <h2>Cargas sin liquidar</h2>
        {pendientes.length === 0 ? <p className="ayuda">No hay cargas por liquidar.</p> : [...porCuadrilla.entries()].map(([clave, cargas]) => (
          <form key={clave} action={liquidarEstiba} className="formulario-pedido">
            <input type="hidden" name="volver" value="/erp/estiba" />
            <fieldset><legend>{cargas[0]?.cuadrilla}{cargas[0]?.tercero_id ? '' : ' (no está ligada a un tercero)'}</legend>
              <div className="tabla-desplazable">
                <table className="teso-tabla">
                  <thead><tr><th></th><th>Día</th><th>Misión</th><th>Placa</th><th className="num">Monto</th></tr></thead>
                  <tbody>
                    {cargas.map((c) => (
                      <tr key={`${c.asignacion_id}|${c.cuadrilla_id}`}>
                        <td><input type="checkbox" name="carga" value={`${c.asignacion_id}|${c.cuadrilla_id}`} aria-label={`Liquidar ${c.mision}`} /></td>
                        <td>{fechaCorta(c.fecha)}</td><td>{c.mision}</td><td>{c.placa ?? '—'}</td><td className="num">{monto(num(c.monto_bs), 'BOB')}</td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
              <div className="erp-decidir">
                <select name="modalidad" aria-label="Modalidad"><option value="dia">Del día</option><option value="acumulada">Acumulada</option></select>
                <input name="nota" placeholder="Nota" maxLength={500} aria-label="Nota" />
                <button className="boton boton-chico">Liquidar marcadas</button>
              </div>
            </fieldset>
          </form>
        ))}
      </section>

      <section className="tarjeta teso-tabla-tarjeta">
        <h2 style={{ padding: '16px 20px 0' }}>Liquidaciones</h2>
        {liqs.length === 0 ? <p className="ayuda" style={{ padding: '16px 20px' }}>Todavía no hay liquidaciones.</p> : (
          <div className="tabla-desplazable">
            <table className="teso-tabla">
              <thead><tr><th>N°</th><th>Cuadrilla</th><th>Modalidad</th><th className="num">Cargas</th><th className="num">Total</th><th>Registró</th><th>Estado</th><th></th></tr></thead>
              <tbody>
                {liqs.map((l) => (
                  <tr key={l.id}>
                    <td>E-{l.numero}</td><td>{l.cuadrilla}</td><td>{l.modalidad === 'dia' ? 'Del día' : 'Acumulada'}</td>
                    <td className="num">{l.cargas}</td><td className="num">{monto(num(l.total), 'BOB')}</td>
                    <td>{l.registrado_por}<br /><span className="ayuda">{fechaCorta(l.registrado_en)}</span></td>
                    <td><span className="teso-chip">{ESTADOS[l.estado] ?? l.estado}</span>{l.motivo ? <><br /><span className="ayuda">{l.motivo}</span></> : null}</td>
                    <td>{l.estado === 'registrada' && l.puedo_aprobar && <Decidir clase="estiba" id={l.id} volver="/erp/estiba" />}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </section>
    </div>
  );
}

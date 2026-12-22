import AvisoLectura from '@/componentes/AvisoLectura';
import { crearClienteServidor } from '@/lib/supabase/server';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { ESTADOS, leerYo, num } from '@/lib/erp';
import { ComoFunciona, Encabezado, FaltaMigracion, Resultado, SinAcceso } from '../Pestanas';
import { Chip, Decidir, tonoEstado } from '../Controles';
import { BarraSeleccion, MarcarTodos } from '../grupoB-Seleccion';
import { liquidarEstiba } from '../acciones';
import BotonEnviar from '../Envio';

export const dynamic = 'force-dynamic';

/** Campos claros sobre la barra oscura de selección. */

type Pendiente = { asignacion_id: string; cuadrilla_id: string; tercero_id: string | null; cuadrilla: string; fecha: string; mision: string; placa: string | null; monto_bs: number };
type Liq = { id: string; numero: number; cuadrilla: string; modalidad: string; cargas: number; total: number; estado: string; registrado_por: string; registrado_en: string; motivo: string | null; puedo_aprobar: boolean };

/** ERP › Estiba: se liquida el día de la carga o acumulado; la aprueba el Jefe administrativo financiero o el Gerente General. */
export default async function PaginaEstiba({ searchParams }: { searchParams: Promise<{ ok?: string; error?: string }> }) {
  const { ok, error } = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: yoCrudo, error: eYo } = await supabase.rpc('erp_yo');
  if (eYo) return <><AvisoLectura /><FaltaMigracion error={eYo} titulo="Estiba" /></>;
  const yo = leerYo(yoCrudo);
  if (!yo.registra) return <><AvisoLectura /><SinAcceso titulo="Estiba" /></>;
  const [pend, lista] = await Promise.all([supabase.rpc('erp_estiba_pendientes'), supabase.rpc('erp_estiba_lista')]);
  const pendientes = (pend.data ?? []) as Pendiente[];
  const liqs = (lista.data ?? []) as Liq[];
  const porCuadrilla = new Map<string, Pendiente[]>();
  for (const p of pendientes) porCuadrilla.set(p.cuadrilla_id, [...(porCuadrilla.get(p.cuadrilla_id) ?? []), p]);

  return (
    <>
      <AvisoLectura />
      <Encabezado titulo="Liquidación de estiba" ayuda="Marque las cargas de una cuadrilla y liquídelas del día o acumuladas." />
      <ComoFunciona>
        <p>Se liquida el día de la carga o acumulado. La aprueba el Jefe administrativo financiero o el Gerente General, sin importar el monto.</p>
        <p>Los anticipos se registran en «Pagos y anticipos».</p>
      </ComoFunciona>
      <Resultado ok={ok} error={error} />

      {pendientes.length === 0 ? (
        <section className="erp-tarjeta"><h2 style={{ fontSize: 16, margin: 0 }}>Cargas sin liquidar</h2><p className="erp-vacio">No hay cargas por liquidar.</p></section>
      ) : [...porCuadrilla.entries()].map(([clave, cargas]) => {
        const total = cargas.reduce((s, c) => s + num(c.monto_bs), 0);
        const nombre = cargas[0]?.cuadrilla ?? 'Cuadrilla';
        return (
          <form key={clave} action={liquidarEstiba} className="erp-tarjeta erp-tarjeta-tabla">
            <input type="hidden" name="volver" value="/erp/estiba" />
            <div className="erp-tarjeta-cabeza">
              <h2>{nombre}</h2>
              <span className="ayuda">
                {cargas.length} {cargas.length === 1 ? 'carga' : 'cargas'} sin liquidar · {monto(total, 'BOB')}
                {cargas[0]?.tercero_id ? null : <> · <Chip tono="espera">No está ligada a un tercero</Chip></>}
              </span>
            </div>
            <div className="erp-tabla-envoltura">
              <table className="erp-tabla">
                <thead><tr><th style={{ width: 40 }}><MarcarTodos nombre="carga" etiqueta={`Marcar todas las cargas de ${nombre}`} /></th><th>Día</th><th>Misión</th><th>Placa</th><th className="num">Monto</th></tr></thead>
                <tbody>
                  {cargas.map((c) => (
                    <tr key={`${c.asignacion_id}|${c.cuadrilla_id}`}>
                      <td><input type="checkbox" name="carga" value={`${c.asignacion_id}|${c.cuadrilla_id}`} data-monto={num(c.monto_bs)} aria-label={`Liquidar ${c.mision}`} /></td>
                      <td>{fechaCorta(c.fecha)}</td><td>{c.mision}</td><td>{c.placa ?? '—'}</td><td className="num">{monto(num(c.monto_bs), 'BOB')}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
            <BarraSeleccion nombre="carga" singular="carga marcada" plural="cargas marcadas">
              <select name="modalidad" aria-label="Modalidad" className="erp-campo-c erp-campo-barra"><option value="dia">Del día</option><option value="acumulada">Acumulada</option></select>
              <input name="nota" placeholder="Nota (opcional)" maxLength={500} aria-label="Nota" className="erp-campo-c erp-campo-barra" />
              <BotonEnviar texto="Liquidar" className="boton boton-chico" />
            </BarraSeleccion>
          </form>
        );
      })}

      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza"><h2>Liquidaciones</h2></div>
        {liqs.length === 0 ? <p className="erp-vacio">Todavía no hay liquidaciones.</p> : (
          <div className="erp-tabla-envoltura">
            <table className="erp-tabla">
              <thead><tr><th>N°</th><th>Cuadrilla</th><th>Modalidad</th><th className="num">Cargas</th><th className="num">Total</th><th>Registró</th><th>Estado</th><th></th></tr></thead>
              <tbody>
                {liqs.map((l) => (
                  <tr key={l.id}>
                    <td><strong>E-{l.numero}</strong></td><td>{l.cuadrilla}</td><td>{l.modalidad === 'dia' ? 'Del día' : 'Acumulada'}</td>
                    <td className="num">{l.cargas}</td><td className="num">{monto(num(l.total), 'BOB')}</td>
                    <td>{l.registrado_por}<span className="erp-secundario">{fechaCorta(l.registrado_en)}</span></td>
                    <td><Chip tono={tonoEstado(l.estado)}>{ESTADOS[l.estado] ?? l.estado}</Chip>{l.motivo ? <span className="erp-secundario">{l.motivo}</span> : null}</td>
                    <td><div className="erp-acciones-fila">{l.estado === 'registrada' && l.puedo_aprobar && <Decidir clase="estiba" id={l.id} volver="/erp/estiba" que={`la liquidación E-${l.numero}`} />}</div></td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </section>
    </>
  );
}

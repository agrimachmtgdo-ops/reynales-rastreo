import AvisoLectura from '@/componentes/AvisoLectura';
import { crearClienteServidor } from '@/lib/supabase/server';
import { CARGOS, leerYo } from '@/lib/erp';
import { Encabezado, FaltaMigracion, Resultado, SinAcceso } from '../Pestanas';
import { asignarCargo, fijarPlantasUsuario } from '../acciones';

export const dynamic = 'force-dynamic';

/** Usuarios y permisos › Cargos del ERP: quién registra, quién aprueba y quién paga. Antes estaba al pie de «Deudas y saldos». */
export default async function PaginaCargos({ searchParams }: { searchParams: Promise<{ ok?: string; error?: string }> }) {
  const { ok, error } = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: yoCrudo, error: eYo } = await supabase.rpc('erp_yo');
  if (eYo) return <><AvisoLectura /><FaltaMigracion error={eYo} titulo="Cargos del ERP" /></>;
  const yo = leerYo(yoCrudo);
  if (!yo.acceso) return <><AvisoLectura /><SinAcceso titulo="Cargos del ERP" /></>;
  const { data } = yo.asigna_cargos ? await supabase.rpc('erp_cargos_lista') : { data: [] };
  const usuarios = ((data ?? []) as { usuario_id: string; nombre: string; activo: boolean; cargo: string | null }[]).filter((u) => u.activo);
  // F2: plantas que cada usuario ve en Finanzas. Donde la base todavía no lo tiene, la columna no aparece.
  const [{ data: un, error: eUn }, { data: pl, error: ePl }] = yo.asigna_cargos
    ? await Promise.all([supabase.rpc('fin_unidades'), supabase.rpc('fin_usuario_unidades_lista')]) : [{ data: [], error: null }, { data: [], error: null }];
  const unidades = eUn || ePl ? [] : ((un ?? []) as { id: string; nombre: string }[]);
  const deUsuario = new Map(((pl ?? []) as { usuario_id: string; unidades: string[] }[]).map((x) => [x.usuario_id, x.unidades]));
  const vacantes = Object.entries(CARGOS).filter(([k]) => !usuarios.some((u) => u.cargo === k)).map(([, t]) => t);
  return (
    <>
      <AvisoLectura />
      <Encabezado titulo="Cargos del ERP" ayuda="Deciden quién registra, quién aprueba y quién paga. Solo el Gerente General los asigna." />
      <Resultado ok={ok} error={error} />
      {!yo.asigna_cargos ? <section className="erp-tarjeta"><p>Los cargos los asigna el Gerente General.</p></section> : (
        <>
          {vacantes.length > 0 && <p className="mensaje-aviso" role="status">Sin titular: {vacantes.join(', ')}. Sus tareas no pasan a otra persona hasta que Gerencia la designe.</p>}
          <section className="erp-tarjeta erp-tarjeta-tabla">
            <div className="erp-tabla-envoltura">
              <table className="erp-tabla">
                <thead><tr><th>Usuario</th><th>Cargo</th>{unidades.length > 1 ? <th>Plantas en Finanzas</th> : null}</tr></thead>
                <tbody>
                  {usuarios.map((u) => (
                    <tr key={u.usuario_id}>
                      <td>{u.nombre}</td>
                      <td>
                        <form action={asignarCargo} className="erp-decidir">
                          <input type="hidden" name="usuario" value={u.usuario_id} /><input type="hidden" name="volver" value="/erp/cargos" />
                          <select name="cargo" defaultValue={u.cargo ?? ''} aria-label={`Cargo de ${u.nombre}`} className="erp-campo-c" style={{ minWidth: 220, width: 'auto' }}>
                            <option value="">Sin cargo</option>
                            {Object.entries(CARGOS).map(([k, t]) => <option key={k} value={k}>{t}</option>)}
                          </select>
                          <button className="boton boton-chico secundario">Guardar</button>
                        </form>
                      </td>
                      {unidades.length > 1 ? (
                        <td>
                          <form action={fijarPlantasUsuario} className="erp-decidir">
                            <input type="hidden" name="usuario" value={u.usuario_id} /><input type="hidden" name="volver" value="/erp/cargos" />
                            {unidades.map((x) => (
                              <label key={x.id}><input type="checkbox" name="unidad" value={x.id} defaultChecked={deUsuario.get(u.usuario_id)?.includes(x.id) ?? false} /> {x.nombre}</label>
                            ))}
                            <button className="boton boton-chico secundario">Guardar</button>
                          </form>
                          {deUsuario.has(u.usuario_id) ? null : <span className="erp-secundario">Sin marcar: ve todas</span>}
                        </td>
                      ) : null}
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          </section>
        </>
      )}
    </>
  );
}

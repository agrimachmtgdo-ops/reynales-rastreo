import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { CARGOS, ROLES_TERCERO, kilos, leerYo, num } from '@/lib/erp';
import { ComoFunciona, Encabezado, FaltaMigracion, Resultado, SinAcceso } from './Pestanas';
import { Chip } from './Controles';
import { asignarCargo, avisoVisto } from './acciones';

export const dynamic = 'force-dynamic';

type Saldo = {
  tercero_id: string; nombre: string; roles: string[]; saldo_bob: number; saldo_usd: number;
  soya_kg_sin_precio: number; soya_lotes_sin_precio: number; ultimo_movimiento: string | null;
};

/** ERP › Deudas: cuánto se debe a cada proveedor, incluida la soya recibida sin precio. */
export default async function PaginaDeudas({ searchParams }: { searchParams: Promise<{ ok?: string; error?: string; q?: string }> }) {
  const { ok, error, q } = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: yoCrudo, error: eYo } = await supabase.rpc('erp_yo');
  if (eYo) return <><AvisoLectura /><FaltaMigracion error={eYo} titulo="Deudas" /></>;
  const yo = leerYo(yoCrudo);
  if (!yo.acceso) return <><AvisoLectura /><SinAcceso titulo="Deudas" /></>;
  await supabase.rpc('erp_soya_sincronizar');
  const [saldos, avisos, cargos, sinTercero] = await Promise.all([
    supabase.rpc('erp_saldos'),
    yo.cargo === 'gerente_general' ? supabase.rpc('erp_avisos_pendientes') : Promise.resolve({ data: [] }),
    yo.asigna_cargos ? supabase.rpc('erp_cargos_lista') : Promise.resolve({ data: [] }),
    supabase.rpc('erp_soya_sin_tercero'),
  ]);
  const filtro = (q ?? '').trim().toLowerCase();
  const filas = ((saldos.data ?? []) as Saldo[]).filter((s) => !filtro || s.nombre.toLowerCase().includes(filtro));
  const total = (m: 'saldo_bob' | 'saldo_usd') => filas.reduce((a, s) => a + Math.max(num(s[m]), 0), 0);
  const aFavor = (m: 'saldo_bob' | 'saldo_usd') => filas.reduce((a, s) => a + Math.min(num(s[m]), 0), 0);
  const kgSinPrecio = filas.reduce((a, s) => a + num(s.soya_kg_sin_precio), 0);
  const avisosLista = (avisos.data ?? []) as { id: string; texto: string; creado_en: string }[];
  const cargosLista = (cargos.data ?? []) as { usuario_id: string; nombre: string; activo: boolean; cargo: string | null }[];
  const sinT = (sinTercero.data ?? []) as { proveedor: string; camiones: number; kilos: number }[];

  const conDeuda = filas.filter((s) => num(s.saldo_bob) > 0 || num(s.saldo_usd) > 0).length;

  return (
    <>
      <AvisoLectura />
      <Encabezado titulo="Deudas y saldos" ayuda="Cuánto se debe a cada tercero: soya, compras, fletes y estiba, menos anticipos y pagos.">
        <Link href="/erp/pagos?nuevo=1" className="boton erp-boton-link">Registrar pago</Link>
      </Encabezado>
      <ComoFunciona>
        <p>Es un solo libro por tercero. La deuda nace al recibir la compra, al aprobar el precio de un lote de soya o la liquidación de fletes y estiba, y baja cuando un pago se marca como pagado.</p>
        <p>La soya recibida que aún no tiene precio aprobado se muestra en kilos. Un saldo «a favor» es un anticipo entregado que todavía no se aplicó.</p>
      </ComoFunciona>
      <Resultado ok={ok} error={error} />

      {avisosLista.length > 0 && (
        <section className="erp-aviso espera" aria-label="Avisos de cuentas bancarias">
          <strong>Cambios de cuenta bancaria</strong>
          <ul className="erp-lista-simple">
            {avisosLista.map((a) => (
              <li key={a.id}>
                <span>{fechaCorta(a.creado_en)} · {a.texto}</span>
                <form action={avisoVisto}><input type="hidden" name="id" value={a.id} /><input type="hidden" name="volver" value="/erp" />
                  <button className="boton boton-chico secundario">Visto</button></form>
              </li>
            ))}
          </ul>
        </section>
      )}

      <section className="erp-cifras" aria-label="Totales">
        <div className="erp-cifra"><span>Se debe en bolivianos</span><strong>{monto(total('saldo_bob'), 'BOB')}</strong>
          <small>Anticipos a favor {monto(-aFavor('saldo_bob'), 'BOB')}</small></div>
        <div className="erp-cifra"><span>Se debe en dólares</span><strong>{monto(total('saldo_usd'), 'USD')}</strong>
          <small>Anticipos a favor {monto(-aFavor('saldo_usd'), 'USD')}</small></div>
        <div className="erp-cifra"><span>Soya recibida sin precio</span><strong>{kilos(kgSinPrecio)}</strong>
          <small><Link href="/erp/soya">Ver lotes</Link></small></div>
        <div className="erp-cifra"><span>Terceros con deuda</span><strong>{conDeuda}</strong>
          <small>de {filas.length} en el libro</small></div>
      </section>

      {sinT.length > 0 && (
        <div className="erp-aviso error" role="alert">
          Hay camiones de soya cerrados en báscula cuyo proveedor no está ligado a un tercero, y no entran a ningún lote:{' '}
          {sinT.map((s) => `${s.proveedor} (${s.camiones} camiones, ${kilos(num(s.kilos))})`).join('; ')}.
        </div>
      )}

      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza">
          <h2>Saldos por tercero</h2>
          <form action="/erp" className="erp-buscar" role="search">
            <input type="search" name="q" defaultValue={q ?? ''} placeholder="Buscar tercero" aria-label="Buscar tercero" />
          </form>
        </div>
        {filas.length === 0 ? <p className="erp-vacio">{filtro ? 'Ningún tercero coincide con la búsqueda.' : 'Todavía no hay deudas ni soya recibida en el libro.'}</p> : (
          <div className="erp-tabla-envoltura">
            <table className="erp-tabla">
              <thead><tr><th>Tercero</th><th>Papel</th><th className="num">Soya sin precio</th><th className="num">Saldo Bs</th><th className="num">Saldo $us</th><th>Último movimiento</th></tr></thead>
              <tbody>
                {filas.map((s) => (
                  <tr key={s.tercero_id}>
                    <td><Link href={`/erp/terceros/${s.tercero_id}`}><strong>{s.nombre}</strong></Link></td>
                    <td>{s.roles.map((r) => <Chip key={r}>{ROLES_TERCERO[r] ?? r}</Chip>)}</td>
                    <td className="num">{num(s.soya_kg_sin_precio) > 0 ? <>{kilos(num(s.soya_kg_sin_precio))}<span className="erp-secundario">{s.soya_lotes_sin_precio} lote/s</span></> : '—'}</td>
                    <td className="num">{num(s.saldo_bob) !== 0 ? <SaldoCelda n={num(s.saldo_bob)} moneda="BOB" /> : '—'}</td>
                    <td className="num">{num(s.saldo_usd) !== 0 ? <SaldoCelda n={num(s.saldo_usd)} moneda="USD" /> : '—'}</td>
                    <td>{fechaCorta(s.ultimo_movimiento)}</td>
                  </tr>
                ))}
              </tbody>
              <tfoot>
                <tr>
                  <td colSpan={2}>{filas.length} {filas.length === 1 ? 'tercero' : 'terceros'} · {conDeuda} con deuda</td>
                  <td className="num">{kgSinPrecio > 0 ? kilos(kgSinPrecio) : '—'}</td>
                  <td className="num">{monto(filas.reduce((a, f) => a + num(f.saldo_bob), 0), 'BOB')}</td>
                  <td className="num">{monto(filas.reduce((a, f) => a + num(f.saldo_usd), 0), 'USD')}</td>
                  <td></td>
                </tr>
              </tfoot>
            </table>
          </div>
        )}
      </section>

      {yo.asigna_cargos && (
        <section className="erp-tarjeta erp-tarjeta-tabla">
          <div className="erp-tarjeta-cabeza">
            <div>
              <h2>Cargos en el ERP</h2>
              <p className="ayuda" style={{ margin: '4px 0 0' }}>Deciden quién registra, quién aprueba y quién paga. Solo el Gerente General los asigna.</p>
            </div>
          </div>
          <div className="erp-tabla-envoltura">
            <table className="erp-tabla">
              <thead><tr><th>Usuario</th><th>Cargo</th></tr></thead>
              <tbody>
                {cargosLista.filter((u) => u.activo).map((u) => (
                  <tr key={u.usuario_id}>
                    <td>{u.nombre}</td>
                    <td>
                      <form action={asignarCargo} className="erp-decidir">
                        <input type="hidden" name="usuario" value={u.usuario_id} /><input type="hidden" name="volver" value="/erp" />
                        <select name="cargo" defaultValue={u.cargo ?? ''} aria-label={`Cargo de ${u.nombre}`} className="erp-campo-c" style={{ minWidth: 220, width: 'auto' }}>
                          <option value="">Sin cargo</option>
                          {Object.entries(CARGOS).map(([k, t]) => <option key={k} value={k}>{t}</option>)}
                        </select>
                        <button className="boton boton-chico secundario">Guardar</button>
                      </form>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </section>
      )}
    </>
  );
}

function SaldoCelda({ n, moneda }: { n: number; moneda: 'BOB' | 'USD' }) {
  return n > 0 ? <strong>{monto(n, moneda)}</strong> : <Chip tono="ok">A favor {monto(-n, moneda)}</Chip>;
}

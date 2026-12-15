import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { CARGOS, ROLES_TERCERO, kilos, leerYo, num } from '@/lib/erp';
import PestanasErp, { FaltaMigracion, Resultado, SinAcceso } from './Pestanas';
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
  if (eYo) return <FaltaMigracion titulo="Deudas" />;
  const yo = leerYo(yoCrudo);
  if (!yo.acceso) return <SinAcceso titulo="Deudas" />;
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

  return (
    <div className="pagina-pedidos pagina-tesoreria">
      <div className="cabecera-pagina teso-cabecera">
        <div>
          <p className="teso-antetitulo">ERP · Compras y deudas</p>
          <h1>Cuánto se debe a cada proveedor</h1>
          <p className="ayuda">Un solo libro: soya, compras, fletes y estiba, menos anticipos y pagos. La soya sin precio se muestra en kilos.</p>
        </div>
      </div>
      <PestanasErp activa="deudas" />
      <Resultado ok={ok} error={error} />

      {avisosLista.length > 0 && (
        <section className="tarjeta">
          <h2>Avisos de cuentas bancarias</h2>
          <ul className="erp-lista">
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

      <section className="cxp-tarjetas" aria-label="Totales">
        <div className="tarjeta cxp-cifra"><span className="ayuda">Se debe en bolivianos</span><strong>{monto(total('saldo_bob'), 'BOB')}</strong>
          <span className="ayuda">Anticipos a favor {monto(-aFavor('saldo_bob'), 'BOB')}</span></div>
        <div className="tarjeta cxp-cifra"><span className="ayuda">Se debe en dólares</span><strong>{monto(total('saldo_usd'), 'USD')}</strong>
          <span className="ayuda">Anticipos a favor {monto(-aFavor('saldo_usd'), 'USD')}</span></div>
        <div className="tarjeta cxp-cifra"><span className="ayuda">Soya recibida sin precio</span><strong>{kilos(kgSinPrecio)}</strong>
          <span className="ayuda"><Link href="/erp/soya">Ver lotes</Link></span></div>
      </section>

      {sinT.length > 0 && (
        <div className="mensaje-error">
          Hay camiones de soya cerrados en báscula cuyo proveedor no está ligado a un tercero, y no entran a ningún lote:{' '}
          {sinT.map((s) => `${s.proveedor} (${s.camiones} camiones, ${kilos(num(s.kilos))})`).join('; ')}.
        </div>
      )}

      <div className="teso-filtros">
        <form action="/erp" className="teso-buscar">
          <input type="search" name="q" defaultValue={q ?? ''} placeholder="Buscar tercero" aria-label="Buscar tercero" />
        </form>
      </div>

      <section className="tarjeta teso-tabla-tarjeta">
        {filas.length === 0 ? <p className="ayuda" style={{ padding: '16px 20px' }}>Todavía no hay deudas ni soya recibida en el libro.</p> : (
          <div className="tabla-desplazable">
            <table className="teso-tabla">
              <thead><tr><th>Tercero</th><th>Papel</th><th className="num">Soya sin precio</th><th className="num">Saldo Bs</th><th className="num">Saldo $us</th><th>Último movimiento</th></tr></thead>
              <tbody>
                {filas.map((s) => (
                  <tr key={s.tercero_id}>
                    <td><Link href={`/erp/terceros/${s.tercero_id}`}><strong>{s.nombre}</strong></Link></td>
                    <td>{s.roles.map((r) => <span key={r} className="teso-chip">{ROLES_TERCERO[r] ?? r}</span>)}</td>
                    <td className="num">{num(s.soya_kg_sin_precio) > 0 ? `${kilos(num(s.soya_kg_sin_precio))} (${s.soya_lotes_sin_precio} lote/s)` : '—'}</td>
                    <td className="num">{num(s.saldo_bob) !== 0 ? <SaldoCelda n={num(s.saldo_bob)} moneda="BOB" /> : '—'}</td>
                    <td className="num">{num(s.saldo_usd) !== 0 ? <SaldoCelda n={num(s.saldo_usd)} moneda="USD" /> : '—'}</td>
                    <td>{fechaCorta(s.ultimo_movimiento)}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </section>

      {yo.asigna_cargos && (
        <section className="tarjeta">
          <h2>Cargos en el ERP</h2>
          <p className="ayuda">Deciden quién registra, quién aprueba y quién paga. Solo el Gerente General los asigna.</p>
          <div className="tabla-desplazable">
            <table className="teso-tabla">
              <thead><tr><th>Usuario</th><th>Cargo</th></tr></thead>
              <tbody>
                {cargosLista.filter((u) => u.activo).map((u) => (
                  <tr key={u.usuario_id}>
                    <td>{u.nombre}</td>
                    <td>
                      <form action={asignarCargo} className="erp-decidir">
                        <input type="hidden" name="usuario" value={u.usuario_id} /><input type="hidden" name="volver" value="/erp" />
                        <select name="cargo" defaultValue={u.cargo ?? ''} aria-label={`Cargo de ${u.nombre}`}>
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
    </div>
  );
}

function SaldoCelda({ n, moneda }: { n: number; moneda: 'BOB' | 'USD' }) {
  return n > 0 ? <strong>{monto(n, moneda)}</strong> : <span className="ayuda">A favor {monto(-n, moneda)}</span>;
}

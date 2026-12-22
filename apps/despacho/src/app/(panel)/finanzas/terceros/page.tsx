import { mensajeLectura } from '@/lib/errores';
import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyLaPaz } from '@/lib/cotizaciones';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { ROLES, diasAtraso, filtrarSaldos, leerSaldos, totalesPorMoneda, type Moneda } from '@/lib/finanzas';
import PestanasFinanzas from '../Pestanas';

export const dynamic = 'force-dynamic';

type Busqueda = Promise<{ rol?: string; moneda?: string; q?: string; ver?: string }>;

/** Finanzas › Terceros (F1): una fila por tercero y moneda, con lo que nos debe, lo que le debemos y lo vencido. */
export default async function PaginaTerceros({ searchParams }: { searchParams: Busqueda }) {
  const { rol: rolCrudo, moneda: monedaCruda, q, ver } = await searchParams;
  const rol = rolCrudo && rolCrudo in ROLES ? rolCrudo : undefined;
  const moneda: Moneda | undefined = monedaCruda === 'USD' || monedaCruda === 'BOB' ? monedaCruda : undefined;
  const vista = ver === 'cobrar' || ver === 'pagar' || ver === 'vencido' ? ver : 'todos';
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.gestionaTesoreria) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Terceros</h1><p>Los saldos de terceros los ven administración, gerencia y tesorería.</p><Link href="/">Volver al tablero</Link></section></>;
  }
  const { data, error } = await supabase.rpc('fin_terceros_saldos', { p_rol: rol ?? null, p_moneda: moneda ?? null });
  if (error) return <><AvisoLectura /><section className="tarjeta"><h1>Terceros</h1><div className="mensaje-error">{mensajeLectura('esta información', error)}</div></section></>;
  const todos = filtrarSaldos(leerSaldos(data), q);
  const cuenta = {
    todos: todos.length,
    cobrar: todos.filter((s) => s.nos_deben > 0).length,
    pagar: todos.filter((s) => s.les_debemos > 0).length,
    vencido: todos.filter((s) => s.vencido_cobrar > 0 || s.vencido_pagar > 0).length,
  };
  const filas = todos.filter((s) => (vista === 'cobrar' ? s.nos_deben > 0 : vista === 'pagar' ? s.les_debemos > 0 : vista === 'vencido' ? s.vencido_cobrar > 0 || s.vencido_pagar > 0 : true));
  const totales = totalesPorMoneda(filas);
  const hoy = hoyLaPaz();
  const enlace = (cambio: Record<string, string | undefined>) => {
    const p = new URLSearchParams();
    const v = { rol, moneda, q, ver: vista === 'todos' ? undefined : vista, ...cambio };
    for (const [k, val] of Object.entries(v)) if (val) p.set(k, val);
    const s = p.toString();
    return `/finanzas/terceros${s ? `?${s}` : ''}`;
  };
  const VISTAS = [
    { clave: 'todos', texto: 'Con saldo' }, { clave: 'cobrar', texto: 'Nos deben' },
    { clave: 'pagar', texto: 'Les debemos' }, { clave: 'vencido', texto: 'Con vencidos' },
  ] as const;

  return (
    <>
    <AvisoLectura />
    <div className="pagina-pedidos pagina-tesoreria">
      <div className="cabecera-pagina teso-cabecera">
        <div>
          <p className="teso-antetitulo">Finanzas · Terceros</p>
          <h1>A quién debemos y quién nos debe</h1>
          <p className="ayuda">Clientes, proveedores, productores, transportistas y cuadrillas en una sola lista. Abra un tercero para ver su estado de cuenta.</p>
        </div>
      </div>
      <PestanasFinanzas activa="terceros" />

      <section className="cxp-tarjetas" aria-label="Totales">
        {totales.map((t) => (
          <div key={t.moneda} className="tarjeta cxp-cifra">
            <span className="ayuda">{t.moneda === 'USD' ? 'Dólares' : 'Bolivianos'}</span>
            <strong>{monto(t.neto, t.moneda)}</strong>
            <span className="ayuda">Nos deben {monto(t.nosDeben, t.moneda)} · debemos {monto(t.lesDebemos, t.moneda)}</span>
          </div>
        ))}
      </section>

      <div className="teso-filtros">
        <nav className="segmento-estado" aria-label="Qué mostrar">
          {VISTAS.map((v) => (
            <Link key={v.clave} href={enlace({ ver: v.clave === 'todos' ? undefined : v.clave })} aria-current={vista === v.clave ? 'page' : undefined} className={vista === v.clave ? 'activo' : undefined}>{v.texto} <small>{cuenta[v.clave]}</small></Link>
          ))}
        </nav>
        <nav className="segmento-estado" aria-label="Papel">
          <Link href={enlace({ rol: undefined })} aria-current={!rol ? 'page' : undefined} className={!rol ? 'activo' : undefined}>Todos</Link>
          {Object.entries(ROLES).map(([r, t]) => (
            <Link key={r} href={enlace({ rol: r })} aria-current={rol === r ? 'page' : undefined} className={rol === r ? 'activo' : undefined}>{t}</Link>
          ))}
        </nav>
        <nav className="segmento-estado" aria-label="Moneda">
          <Link href={enlace({ moneda: undefined })} className={!moneda ? 'activo' : undefined}>Bs y USD</Link>
          <Link href={enlace({ moneda: 'BOB' })} className={moneda === 'BOB' ? 'activo' : undefined}>Bs</Link>
          <Link href={enlace({ moneda: 'USD' })} className={moneda === 'USD' ? 'activo' : undefined}>USD</Link>
        </nav>
        <form action="/finanzas/terceros" className="teso-buscar">
          {rol && <input type="hidden" name="rol" value={rol} />}
          {moneda && <input type="hidden" name="moneda" value={moneda} />}
          {vista !== 'todos' && <input type="hidden" name="ver" value={vista} />}
          <input type="search" name="q" defaultValue={q ?? ''} placeholder="Buscar por nombre o NIT / CI" aria-label="Buscar tercero" />
        </form>
      </div>

      <section className="tarjeta teso-tabla-tarjeta">
        {filas.length === 0 ? <p className="ayuda" style={{ padding: '16px 20px' }}>No hay terceros con saldo abierto{q ? ' que coincidan con la búsqueda' : ''}.</p> : (
          <div className="tabla-desplazable">
            <table className="teso-tabla">
              <thead><tr><th>Tercero</th><th>Papel</th><th className="num">Nos debe</th><th className="num">Le debemos</th><th className="num">Neto</th><th className="num">Vencido</th><th>Próximo vence</th></tr></thead>
              <tbody>
                {filas.map((s) => {
                  const vencido = s.vencido_cobrar + s.vencido_pagar;
                  return (
                    <tr key={`${s.tercero_id}-${s.moneda}`}>
                      <td><Link href={`/finanzas/terceros/${s.tercero_id}`}><strong>{s.nombre}</strong></Link>{s.documento && <div className="ayuda">{s.documento}</div>}</td>
                      <td>{s.roles.map((r) => <span key={r} className="teso-chip">{ROLES[r] ?? r}</span>)}</td>
                      <td className="num">{s.nos_deben ? monto(s.nos_deben, s.moneda) : '—'}</td>
                      <td className="num">{s.les_debemos ? monto(s.les_debemos, s.moneda) : '—'}</td>
                      <td className="num"><strong>{monto(s.neto, s.moneda)}</strong></td>
                      <td className={`num${vencido > 0 ? ' cxp-vencido' : ''}`}>{vencido > 0 ? monto(vencido, s.moneda) : '—'}</td>
                      <td>{s.proximo_vence ? `${fechaCorta(s.proximo_vence)}${diasAtraso(s.proximo_vence, hoy) > 0 ? ` (${diasAtraso(s.proximo_vence, hoy)} d de atraso)` : ''}` : '—'}</td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        )}
      </section>
    </div>
    </>
  );
}

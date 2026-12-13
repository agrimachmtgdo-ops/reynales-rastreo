import Link from 'next/link';
import { decideAcopio, veCuentasAcopio } from '@/lib/perfiles';
import { fechaCorta } from '@/lib/acopioLiquidacion';
import { centavosTexto, textoPlazoPago } from '@/lib/acopioPagos';
import { hoyBolivia } from '@/lib/reportes';
import { formatoHora } from '@/lib/tipos';
import { faltaMigracion, leerPlazosPactados, leerReglasPago, leerSaldosProductores, type SaldoProductor } from '@/lib/acopioPagosServidor';
import { leerTableroAcopio } from '@/lib/acopioReportesServidor';
import { CerrarPlazoPactado, FormularioPlazo, FormularioPlazoPactado, FormularioReglasPagos } from '@/componentes/AccionesPagosAcopio';
import { cerrarPlazoPactado, guardarPlazo, guardarPlazoPactado, guardarReglasPagos } from '../accionesPagos';
import { CabeceraAcopio, contextoAcopio, leerConfiguracion, SinAcopio, SinCuentas } from '../comun';
import { Tablero } from '../tablero';

export const dynamic = 'force-dynamic';

/**
 * Fase 1 · D · Pagos a productores: saldo de cada productor por moneda (por pagar de sus liquidaciones aprobadas menos
 * los anticipos y pagos sin aplicar). Las ven administrador, gerencia, producción y tesorería; registran pagos tesorería
 * o el administrador; anulan gerencia o el administrador. La app registra pagos: no mueve dinero.
 */
export default async function PaginaCuentas({ searchParams }: { searchParams: Promise<{ q?: string; ver?: string; buscar?: string }> }) {
  const sp = await searchParams;
  const { supabase, permisos, activo } = await contextoAcopio();
  const ve = veCuentasAcopio(permisos);
  if (!activo) return <SinAcopio activo={activo} ve={ve} />;
  const cabecera = (
    <CabeceraAcopio titulo="Pagos a productores" seccion="cuentas" permisos={permisos}
      bajada="Lo que se debe a cada productor por sus liquidaciones aprobadas, los anticipos y pagos registrados y su estado de cuenta. La app registra los pagos: no mueve dinero." />
  );
  if (!ve) return <section className="rp-pagina">{cabecera}<div className="mensaje-error" role="alert">Las cuentas de productores las ven tesorería, producción, gerencia y el administrador.</div></section>;
  const decide = decideAcopio(permisos);
  const [{ filas, error }, reglas, tablero, plazosPactados, productores] = await Promise.all([
    leerSaldosProductores(supabase), decide ? leerReglasPago(supabase) : Promise.resolve(undefined),
    // Fase 1 · E · La parte de pagos del tablero (saldo por moneda, vencidas y que vencen esta semana): la ve tesorería,
    // que no entra a la página de boletas.
    leerTableroAcopio(supabase),
    // Plazos de pago pactados con productores (null: la base todavía no los tiene).
    leerPlazosPactados(supabase),
    // Los productores del acopio, para pactar un plazo (solo gerencia o el administrador).
    decide
      ? leerConfiguracion(supabase).then((c) => (c?.tipo_proveedor_id
        ? supabase.from('proveedores').select('id, codigo, nombre, proveedores_tipos!inner(tipo_id)')
          .eq('proveedores_tipos.tipo_id', c.tipo_proveedor_id).order('nombre').limit(5000)
          .then(({ data }) => (data ?? []) as { id: string; codigo: string; nombre: string }[])
        : [] as { id: string; codigo: string; nombre: string }[]))
      : Promise.resolve([] as { id: string; codigo: string; nombre: string }[]),
  ]);
  const hoy = hoyBolivia();
  if (faltaMigracion(error)) return <section className="rp-pagina">{cabecera}<SinCuentas /></section>;
  // Un productor por fila, con sus monedas.
  const porProductor = new Map<string, SaldoProductor[]>();
  for (const f of filas) porProductor.set(f.proveedor_id, [...(porProductor.get(f.proveedor_id) ?? []), f]);
  const q = (sp.q ?? '').trim().toLowerCase();
  const todos = sp.ver === 'todos';
  const lista = [...porProductor.entries()]
    .map(([id, monedas]) => ({ id, productor: monedas[0]?.productor ?? null, monedas }))
    .filter((p) => todos || p.monedas.some((m) => m.saldo !== 0 || m.abiertas > 0 || m.conAvisos > 0))
    .filter((p) => !q || (p.productor?.nombre ?? '').toLowerCase().includes(q) || (p.productor?.codigo ?? '').toLowerCase().includes(q))
    .sort((a, b) => (a.productor?.nombre ?? '').localeCompare(b.productor?.nombre ?? '', 'es'));
  const total = (moneda: 'USD' | 'BOB', k: 'porPagar' | 'aFavor') => filas.filter((f) => f.moneda === moneda).reduce((s, f) => s + f[k], 0);
  const vencidas = filas.reduce((s, f) => s + f.vencidas, 0);
  const conAvisos = filas.reduce((s, f) => s + f.conAvisos, 0);
  const pagadasConAviso = filas.reduce((s, f) => s + f.pagadasConAviso, 0);
  // Buscar un productor que todavía no tiene movimientos (para registrarle un anticipo antes de liquidar).
  const buscar = (sp.buscar ?? '').trim().slice(0, 60);
  const patron = buscar.replace(/[%,()*"\\:]/g, ' ').trim();
  const encontrados = patron.length >= 2
    ? ((await supabase.from('proveedores').select('id, codigo, nombre').eq('activo', true)
      .or(`nombre.ilike.%${patron}%,codigo.ilike.%${patron}%`).order('nombre').limit(20)).data ?? []) as { id: string; codigo: string; nombre: string }[]
    : [];
  return (
    <section className="rp-pagina">
      {cabecera}
      {error && <div className="mensaje-error" role="alert">No se pudieron leer los saldos. Vuelva a intentarlo.</div>}
      <Tablero t={tablero?.pagos ? { pagos: tablero.pagos } : null} />
      <div className="rp-cifras">
        <div><small>Por pagar</small><strong>{centavosTexto(total('USD', 'porPagar'), 'USD')}</strong><span>{centavosTexto(total('BOB', 'porPagar'), 'BOB')}</span></div>
        <div><small>Anticipos y pagos sin aplicar</small><strong>{centavosTexto(total('USD', 'aFavor'), 'USD')}</strong><span>{centavosTexto(total('BOB', 'aFavor'), 'BOB')}</span></div>
        <div><small>Liquidaciones vencidas</small><strong className={vencidas > 0 ? 'rojo' : undefined}>{vencidas}</strong><span>con saldo y pasada la fecha</span></div>
        <div><small>Con avisos sin resolver</small><strong className={conAvisos > 0 ? 'rojo' : undefined}>{conAvisos}</strong>
          <span>{pagadasConAviso > 0 ? `${pagadasConAviso} ya pagada(s) con aviso; las demás no se pagan hasta resolverlos` : 'no se pagan hasta resolverlos'}</span></div>
      </div>
      <form className="rp-filtros" action="/acopio/cuentas">
        <div className="rp-filtros-derecha">
          <label className="rp-buscar"><span className="solo-lector">Buscar</span>
            <input name="q" defaultValue={sp.q ?? ''} placeholder="Productor o código" /></label>
          <label><span className="solo-lector">Ver</span>
            <select name="ver" defaultValue={todos ? 'todos' : 'saldo'}>
              <option value="saldo">Con saldo o liquidaciones abiertas</option>
              <option value="todos">Todos con movimientos</option>
            </select></label>
          <button className="boton secundario boton-chico">Ver</button>
        </div>
      </form>
      <div className="tabla-desplazable">
        <table className="tabla-importar">
          <thead><tr><th>Productor</th><th>Moneda</th><th className="numero">Por pagar</th><th className="numero">A favor de la empresa</th><th className="numero">Saldo</th><th>Liquidaciones abiertas</th><th>Último movimiento</th></tr></thead>
          <tbody>
            {lista.length === 0 && <tr><td colSpan={7}>No hay productores con este filtro.</td></tr>}
            {lista.flatMap((p) => p.monedas.map((m, i) => (
              <tr key={`${p.id}-${m.moneda}`}>
                {i === 0 && <td rowSpan={p.monedas.length}><Link href={`/acopio/cuentas/${p.id}`}>{p.productor ? `${p.productor.nombre} (${p.productor.codigo})` : '—'}</Link></td>}
                <td>{m.moneda === 'USD' ? 'USD' : 'Bs'}</td>
                <td className="numero">{centavosTexto(m.porPagar, m.moneda)}</td>
                <td className="numero">{centavosTexto(m.aFavor, m.moneda)}</td>
                <td className="numero"><strong>{centavosTexto(m.saldo, m.moneda)}</strong></td>
                <td>{m.abiertas}{m.vencidas > 0 && <span className="rp-pildora rojo"> {m.vencidas} vencida(s)</span>}{m.conAvisos > 0 && <span className="rp-pildora rojo"> {m.conAvisos} con avisos{m.pagadasConAviso > 0 ? ` (${m.pagadasConAviso} pagada(s))` : ''}</span>}</td>
                <td>{m.ultimo ? fechaCorta(m.ultimo) : '—'}</td>
              </tr>
            )))}
          </tbody>
        </table>
      </div>
      <small className="rp-ayuda">Saldo positivo: la empresa debe al productor. Negativo: anticipos o pagos de más que quedan a favor de la empresa (se aplican a las próximas liquidaciones).</small>

      <form className="rp-tarjeta rp-seccion" action="/acopio/cuentas">
        <div className="rp-seccion-titulo"><strong>Otro productor</strong>
          <small>Para ver la cuenta de un productor sin movimientos o registrarle un anticipo antes de liquidar.</small></div>
        <div className="rp-fila">
          <label className="rp-campo rp-crece"><span>Nombre o código</span>
            <input name="buscar" defaultValue={buscar} minLength={2} placeholder="Ej. PM-0001" /></label>
          <button className="boton secundario">Buscar</button>
        </div>
        {buscar.length >= 2 && (encontrados.length === 0 ? <p className="rp-ayuda">No hay productores activos con «{buscar}».</p> : (
          <ul>{encontrados.map((p) => <li key={p.id}><Link href={`/acopio/cuentas/${p.id}`}>{p.nombre} ({p.codigo})</Link></li>)}</ul>
        ))}
      </form>
      {decide && reglas !== undefined && <FormularioPlazo accion={guardarPlazo} plazo={reglas.plazo} />}
      {plazosPactados && (
        <div className="rp-tarjeta rp-seccion">
          <div className="rp-seccion-titulo"><strong>Plazos de pago pactados con productores</strong>
            <small>Al contado o a crédito, según lo negociado con cada productor: reemplazan al plazo general para sus liquidaciones con fecha dentro de la vigencia. Cada liquidación guarda su plazo al prepararla o recalcularla; las aprobadas no cambian.</small></div>
          <div className="tabla-desplazable">
            <table className="tabla-importar">
              <thead><tr><th>Productor</th><th>Plazo</th><th>Desde</th><th>Hasta</th><th>Motivo</th><th>Cargó</th>{decide && <th />}</tr></thead>
              <tbody>
                {plazosPactados.length === 0 && <tr><td colSpan={decide ? 7 : 6}>No hay plazos pactados: todos los productores usan el plazo general.</td></tr>}
                {plazosPactados.map((p) => (
                  <tr key={p.id}>
                    <td>{p.productor}{p.codigo ? ` (${p.codigo})` : ''}</td>
                    <td>{textoPlazoPago(p.plazo_dias)}</td>
                    <td>{fechaCorta(p.vigente_desde)}</td>
                    <td>{p.vigente_hasta ? fechaCorta(p.vigente_hasta) : 'Abierto'}</td>
                    <td>{p.motivo}</td>
                    <td>{p.creadoPor} · {formatoHora(p.creadoEn)}</td>
                    {decide && <td>{(!p.vigente_hasta || p.vigente_hasta >= hoy) && <CerrarPlazoPactado accion={cerrarPlazoPactado} id={p.id} desde={p.vigente_desde} />}</td>}
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </div>
      )}
      {decide && plazosPactados && <FormularioPlazoPactado accion={guardarPlazoPactado} productores={productores} hoy={hoy} />}
      {decide && reglas !== undefined && <FormularioReglasPagos accion={guardarReglasPagos} toleranciaPct={reglas.toleranciaPct} atrasDias={reglas.atrasDias} />}
    </section>
  );
}

import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { completasRpc } from '@/lib/paginar';
import { crearClienteServidor } from '@/lib/supabase/server';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { estadoPago, DIAS_SEMANA, ESTADOS_CAJA, MEDIOS, hoyLaPaz, leerYo, leerYoCaja, num } from '@/lib/erp';
import { ComoFunciona, Encabezado, FaltaMigracion, Resultado, SinAcceso } from '../Pestanas';
import { Chip, tonoEstado } from '../Controles';
import Confirmar from '../Confirmar';
import CifraViva from '../CifraViva';
import BotonEnviar from '../Envio';
import { BotonesResumen, Fila, NotaFirma, PaginaFormulario, Seccion } from '../Formulario';
import { crearPropuesta, firmarPropuesta, fijarDiaPagos, guardarPropuesta, presentarPropuesta } from '../acciones';

export const dynamic = 'force-dynamic';

type Propuesta = {
  id: string; numero: number; fecha_pago: string; estado: string; nota: string | null; registrado_por: string | null; pagos: number;
  por_firmar: number; por_pagar: number; pagados: number; total_bob: number; total_usd: number; me_toca: number;
};
type Pago = {
  id: string; numero: number; tipo: string; tercero: string; beneficiario: string; fecha: string; moneda: 'BOB' | 'USD'; monto: number;
  medio: string; estado: string; registrado_por: string; aprobado_por: string | null; nota: string | null;
};
type Extra = { id: string; urgente: boolean; propuesta_id: string | null };

const totales = (pp: Pago[]) => {
  const bob = pp.filter((p) => p.moneda === 'BOB').reduce((s, p) => s + num(p.monto), 0);
  const usd = pp.filter((p) => p.moneda === 'USD').reduce((s, p) => s + num(p.monto), 0);
  return [bob ? monto(bob, 'BOB') : null, usd ? monto(usd, 'USD') : null].filter(Boolean).join(' · ') || monto(0, 'BOB');
};

/** ERP › Propuesta de pagos: la lista de pagos del día fijo, que se presenta y se firma de una vez. */
export default async function PaginaPropuestas({ searchParams }: { searchParams: Promise<{ ok?: string; error?: string; id?: string; nuevo?: string }> }) {
  const { ok, error, id, nuevo } = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: yoCrudo, error: eYo } = await supabase.rpc('erp_yo_caja');
  if (eYo) return <><AvisoLectura /><FaltaMigracion error={eYo} titulo="Propuesta de pagos" /></>;
  const yo = leerYoCaja(yoCrudo);
  const { data: yoBase } = await supabase.rpc('erp_yo');
  if (!leerYo(yoBase).registra) return <><AvisoLectura /><SinAcceso titulo="Propuesta de pagos" /></>;
  const dia = yo.dia_pagos ? DIAS_SEMANA[String(yo.dia_pagos)] : null;

  if (nuevo === '1' && yo.registra) {
    // Siguiente día fijo de pagos (o mañana si no hay día fijo).
    const base = new Date(`${hoyLaPaz()}T12:00:00`);
    const iso = (base.getDay() + 6) % 7 + 1;
    const suma = yo.dia_pagos ? ((yo.dia_pagos - iso + 7) % 7) : 1;
    base.setDate(base.getDate() + suma);
    const sugerida = base.toISOString().slice(0, 10);
    return (
      <>
      <AvisoLectura />
      <PaginaFormulario volver="/erp/propuestas" origen="Propuesta de pagos" titulo="Nueva propuesta de pagos" action={crearPropuesta}
        ayuda="Elija el día de pagos. Después agrega los pagos registrados que entran en la propuesta."
        resumen={<>
          <h2>Día de pagos</h2>
          <Fila k="Día fijo" v={dia ?? 'Cualquier día'} />
          <Fila k="Estado al crear" v="Armando" />
          <NotaFirma>Cada pago se firma con sus reglas: hasta Bs 20.000 el Jefe adm. financiero; desde Bs 20.000, el Gerente General.</NotaFirma>
          <BotonesResumen texto="Crear propuesta" volver="/erp/propuestas" />
        </>}>
        <input type="hidden" name="volver" value="/erp/propuestas" />
        <Seccion n={1} titulo="Fecha">
          <div className="erp-rejilla">
            <label className="erp-campo">Día de pago<input type="date" name="fecha" defaultValue={sugerida} required /></label>
            <label className="erp-campo ancho">Nota <span className="erp-obligatorio">opcional</span><textarea name="nota" maxLength={300} rows={2} /></label>
          </div>
        </Seccion>
      </PaginaFormulario>
      </>
    );
  }

  const [{ data: lista }, { data: pagosCrudos }, { data: extraCrudo }] = await Promise.all([
    supabase.rpc('erp_propuestas_lista'),
    id ? completasRpc(supabase, 'erp_pagos_lista', { p_estado: null }) : Promise.resolve({ data: [] }),
    id ? completasRpc(supabase, 'erp_pagos_fase3', {}, { orden: [] }) : Promise.resolve({ data: [] }),
  ]);
  const propuestas = (lista ?? []) as Propuesta[];
  const prop = id ? propuestas.find((p) => p.id === id) : undefined;

  if (prop) {
    const extra = new Map(((extraCrudo ?? []) as Extra[]).map((x) => [x.id, x]));
    const pagos = (pagosCrudos ?? []) as Pago[];
    const dentro = pagos.filter((p) => extra.get(p.id)?.propuesta_id === prop.id);
    const libres = pagos.filter((p) => p.estado === 'registrado' && !extra.get(p.id)?.urgente && !extra.get(p.id)?.propuesta_id);
    const armando = prop.estado === 'armando';
    return (
      <>
      <AvisoLectura />
        <Encabezado titulo={`Propuesta ${prop.numero} · ${fechaCorta(prop.fecha_pago)}`}
          ayuda={armando ? 'Marque los pagos que entran y guarde. Al presentarla ya no se cambia.' : `${prop.por_firmar} por firmar · ${prop.por_pagar} por pagar · ${prop.pagados} pagados.`}>
          <Link href="/erp/propuestas" className="boton secundario erp-boton-link">Volver</Link>
          {!armando && prop.me_toca > 0 && (
            <form action={firmarPropuesta}>
              <input type="hidden" name="id" value={prop.id} /><input type="hidden" name="volver" value="/erp/propuestas" />
              <Confirmar texto={`Firmar ${prop.me_toca} ${prop.me_toca === 1 ? 'pago' : 'pagos'}`} claseBoton="boton" titulo={`Firmar la propuesta ${prop.numero}`}
                detalle="Se aprueban todos los pagos de esta propuesta que le corresponde firmar. Un pago que no quiera aprobar, recházelo antes en Por aprobar." confirmar="Firmar" />
            </form>
          )}
        </Encabezado>
        <Resultado ok={ok} error={error} />
        <section className="erp-cifras" aria-label="Totales">
          <div className="erp-cifra"><span>Total de la propuesta</span><strong>{totales(dentro.filter((p) => !['rechazado', 'anulado'].includes(p.estado)))}</strong>
            <small>{dentro.length} {dentro.length === 1 ? 'pago' : 'pagos'}</small></div>
          <div className="erp-cifra"><span>Estado</span><strong><Chip tono={armando ? 'neutral' : 'espera'}>{ESTADOS_CAJA[prop.estado]}</Chip></strong>
            <small>Armó {prop.registrado_por ?? '—'}</small></div>
        </section>
        {armando && yo.registra ? (
          <form action={guardarPropuesta}>
            <input type="hidden" name="id" value={prop.id} /><input type="hidden" name="volver" value="/erp/propuestas" />
            <section className="erp-tarjeta erp-tarjeta-tabla">
              <div className="erp-tarjeta-cabeza">
                <h2>Pagos registrados</h2>
                <div className="erp-acciones-fila">
                  <span className="ayuda" aria-live="polite">Marcados: <strong><CifraViva modo="marcados" campo="pagos" contar formato="numero" /></strong>
                    {' · '}<strong><CifraViva modo="marcados" campo="pagos" soloMoneda="BOB" /></strong>
                    {' · '}<strong><CifraViva modo="marcados" campo="pagos" soloMoneda="USD" /></strong></span>
                  <BotonEnviar texto="Guardar selección" className="boton boton-chico secundario" />
                </div>
              </div>
              {dentro.length + libres.length === 0 ? <p className="erp-vacio">No hay pagos registrados esperando propuesta. Regístrelos en <Link href="/erp/pagos">Pagos y anticipos</Link>.</p> : (
                <div className="erp-tabla-envoltura">
                  <table className="erp-tabla">
                    <thead><tr><th><span className="sr-only">Incluir</span></th><th>N°</th><th>A quién</th><th>Medio</th><th className="num">Monto</th><th>Registró</th></tr></thead>
                    <tbody>
                      {[...dentro, ...libres].map((p) => (
                        <tr key={p.id}>
                          <td><label className="erp-casilla"><input type="checkbox" name="pagos" value={p.id} defaultChecked={dentro.includes(p)} data-monto={num(p.monto)} data-moneda={p.moneda} aria-label={`Incluir ${p.numero}`} /></label></td>
                          <td><strong>{p.tipo === 'anticipo' ? 'A' : 'P'}-{p.numero}</strong></td>
                          <td>{p.tercero}{p.nota ? <span className="erp-secundario">{p.nota}</span> : null}</td>
                          <td>{MEDIOS[p.medio] ?? p.medio}</td>
                          <td className="num"><strong>{monto(num(p.monto), p.moneda)}</strong></td>
                          <td>{p.registrado_por}</td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                </div>
              )}
            </section>
          </form>
        ) : (
          <section className="erp-tarjeta erp-tarjeta-tabla">
            <div className="erp-tarjeta-cabeza"><h2>Pagos de la propuesta</h2></div>
            {dentro.length === 0 ? <p className="erp-vacio">La propuesta no tiene pagos.</p> : (
              <div className="erp-tabla-envoltura">
                <table className="erp-tabla">
                  <thead><tr><th>N°</th><th>A quién</th><th>Medio</th><th className="num">Monto</th><th>Estado</th></tr></thead>
                  <tbody>
                    {dentro.map((p) => (
                      <tr key={p.id}>
                        <td><strong>{p.tipo === 'anticipo' ? 'A' : 'P'}-{p.numero}</strong></td>
                        <td>{p.tercero}</td>
                        <td>{MEDIOS[p.medio] ?? p.medio}</td>
                        <td className="num"><strong>{monto(num(p.monto), p.moneda)}</strong></td>
                        <td><Chip tono={tonoEstado(p.estado)}>{estadoPago(p.estado)}</Chip>{p.aprobado_por ? <span className="erp-secundario">Firmó {p.aprobado_por}</span> : null}</td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )}
            <p className="ayuda" style={{ padding: '0 16px 16px' }}>Los pagos aprobados se hacen en <Link href="/erp/pagos?estado=aprobado">Pagos y anticipos</Link>, eligiendo la cuenta de salida.</p>
          </section>
        )}
        {armando && yo.registra && dentro.length > 0 && (
          <form action={presentarPropuesta} style={{ marginTop: 16 }}>
            <input type="hidden" name="id" value={prop.id} /><input type="hidden" name="volver" value="/erp/propuestas" />
            <Confirmar texto="Presentar para firma" claseBoton="boton" titulo={`Presentar la propuesta ${prop.numero}`}
              detalle={`${dentro.length} ${dentro.length === 1 ? 'pago' : 'pagos'} por ${totales(dentro)}. Después ya no se cambia; un pago que no puede esperar va como urgente.`} confirmar="Presentar" />
          </form>
        )}
      </>
    );
  }

  return (
    <>
      <AvisoLectura />
      <Encabezado titulo="Propuesta de pagos" ayuda={dia ? `Día fijo de pagos: ${dia.toLowerCase()}.` : 'Todavía no hay un día fijo de pagos.'}>
        {yo.registra && <Link href="/erp/propuestas?nuevo=1" className="boton erp-boton-link">Nueva propuesta</Link>}
      </Encabezado>
      <ComoFunciona>
        <p>Cada semana se arma una propuesta con los pagos registrados para el día fijo. Se presenta y cada firmante aprueba de una vez lo que le corresponde: hasta Bs 20.000 el Jefe administrativo financiero; desde Bs 20.000, el Gerente General. Nadie aprueba lo que registró.</p>
        <p>Un pago que no puede esperar se marca como urgente en Pagos y anticipos, con su motivo, y lleva las mismas firmas. Si la cuenta del proveedor cambia después de firmar, la firma se anula.</p>
      </ComoFunciona>
      <Resultado ok={ok} error={error} />
      {yo.gg && (
        <form action={fijarDiaPagos} className="erp-filtros" style={{ alignItems: 'center', gap: 8 }}>
          <input type="hidden" name="volver" value="/erp/propuestas" />
          <label className="erp-campo" style={{ flexDirection: 'row', alignItems: 'center', gap: 8 }}>Día fijo de pagos
            <select name="dia" defaultValue={yo.dia_pagos ? String(yo.dia_pagos) : ''}>
              <option value="">Cualquier día</option>
              {Object.entries(DIAS_SEMANA).map(([k, v]) => <option key={k} value={k}>{v}</option>)}
            </select>
          </label>
          <button className="boton boton-chico secundario">Guardar día</button>
        </form>
      )}
      <section className="erp-tarjeta erp-tarjeta-tabla">
        {propuestas.length === 0 ? <p className="erp-vacio">Todavía no hay propuestas de pago.</p> : (
          <div className="erp-tabla-envoltura">
            <table className="erp-tabla">
              <thead><tr><th>N°</th><th>Día de pago</th><th>Pagos</th><th className="num">Total</th><th>Estado</th><th className="num"><span className="sr-only">Abrir</span></th></tr></thead>
              <tbody>
                {propuestas.map((p) => (
                  <tr key={p.id}>
                    <td><strong>{p.numero}</strong></td>
                    <td>{fechaCorta(p.fecha_pago)}{p.nota ? <span className="erp-secundario">{p.nota}</span> : null}</td>
                    <td>{p.pagos}<span className="erp-secundario">{p.por_firmar} por firmar · {p.por_pagar} por pagar · {p.pagados} pagados</span></td>
                    <td className="num"><strong>{[num(p.total_bob) ? monto(num(p.total_bob), 'BOB') : null, num(p.total_usd) ? monto(num(p.total_usd), 'USD') : null].filter(Boolean).join(' · ') || '—'}</strong></td>
                    <td><Chip tono={p.estado === 'armando' ? 'neutral' : p.por_firmar > 0 ? 'espera' : 'ok'}>{ESTADOS_CAJA[p.estado]}</Chip>
                      {p.me_toca > 0 ? <span className="erp-secundario">{p.me_toca} esperan su firma</span> : null}</td>
                    <td><div className="erp-acciones-fila"><Link href={`/erp/propuestas?id=${p.id}`} className="boton boton-chico secundario erp-boton-link">{p.me_toca > 0 ? 'Firmar' : 'Abrir'}</Link></div></td>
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

import AvisoLectura from '@/componentes/AvisoLectura';
import { detalleError } from '@/lib/errores';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { datosCuentaPago } from '@/lib/cuentasPagoServidor';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyBolivia } from '@/lib/reportes';
import { anticiposVigentes, bs, estadoAnticipo, estadoDe, lunesDe, sumarDias, TEXTO_MEDIO, textoSemana, type DisponibleAnticipo, type TipoCuadrilla } from '@/lib/estiba';
import { cargarLiquidacionCuadrilla } from '@/lib/estibaServidor';
import FormularioPagoEstiba from '@/componentes/FormularioPagoEstiba';
import { registrarAnticipoEstiba } from '../../acciones';

export const dynamic = 'force-dynamic';

interface Cuadrilla { id: string; nombre: string; jefe: string; tipo: TipoCuadrilla; activa: boolean }
const valida = (f: unknown) => (typeof f === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(f) && !Number.isNaN(Date.parse(f)) ? f : null);
const uuid = (x: unknown) => (typeof x === 'string' && /^[0-9a-f-]{36}$/i.test(x) ? x : null);

/**
 * P4 · Registrar un anticipo a una cuadrilla externa: cualquier día de la semana en curso (o de una semana
 * anterior todavía abierta), con recibo ANT; se descuenta en la liquidación de esa semana.
 * v5: lo disponible sale de la base (M5) y un anticipo grande queda por aprobar (C3); la foto firmada se sube después (I1).
 */
export default async function PaginaAnticipoEstiba({ searchParams }: { searchParams: Promise<Record<string, string | string[] | undefined>> }) {
  const sp = await searchParams;
  const hoy = hoyBolivia();
  const semana = lunesDe(valida(sp.semana) ?? hoy);
  const idCuadrilla = uuid(sp.cuadrilla);
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.manejaDineroEstiba) notFound();
  if (semana > hoy) notFound();
  const volver = `/almacen/estiba?semana=${semana}`;
  const encabezado = (
    <nav className="migas-ficha" aria-label="Ruta"><Link href="/almacen">Almacén</Link><span aria-hidden="true">›</span>
      <Link href={volver}>Estiba</Link><span aria-hidden="true">›</span><span>Anticipo</span></nav>
  );

  if (!idCuadrilla) {
    const { data } = await supabase.from('cuadrillas').select('id, nombre, jefe, tipo, activa').eq('tipo', 'externa').eq('activa', true).order('nombre');
    const lista = (data ?? []) as Cuadrilla[];
    return (
      <>
      <AvisoLectura />
      <section className="pagina-almacen pagina-pago-estiba">{encabezado}
        <h1>Registrar anticipo · semana del {textoSemana(semana)}</h1>
        <p className="detalle">Elija la cuadrilla. El anticipo se descuenta en la liquidación de esta semana.</p>
        {lista.length === 0 ? <p className="nota-estimado">No hay cuadrillas externas activas.</p> : (
          <ul className="lista-cuadrillas-anticipo">
            {lista.map((c) => (
              <li key={c.id}><Link className="boton secundario" href={`/almacen/estiba/anticipo?semana=${semana}&cuadrilla=${c.id}`}>{c.nombre}<small>Jefe: {c.jefe}</small></Link></li>
            ))}
          </ul>
        )}
      </section>
      </>
    );
  }

  const [{ data: cData }, { error, fila }, { data: dispData, error: dispError }, { data: ciData }] = await Promise.all([
    supabase.from('cuadrillas').select('id, nombre, jefe, tipo, activa').eq('id', idCuadrilla).maybeSingle(),
    cargarLiquidacionCuadrilla(supabase, semana, idCuadrilla),
    supabase.rpc('disponible_anticipo_estiba', { p_semana: semana, p_cuadrilla: idCuadrilla }),
    supabase.from('anticipos_estiba').select('recibio_ci').eq('cuadrilla_id', idCuadrilla).is('anulado_en', null)
      .order('creado_en', { ascending: false }).limit(1),
  ]);
  const c = cData as Cuadrilla | null;
  if (!c) notFound();
  if (error || dispError) return <><AvisoLectura /><section className="pagina-almacen">{encabezado}<p className="mensaje-error">No se pudo cargar la semana: {error ?? detalleError(dispError)}</p></section></>;
  const titulo = <h1>Anticipo a {c.nombre} · semana del {textoSemana(semana)}</h1>;
  if (c.tipo === 'planta') {
    return <><AvisoLectura /><section className="pagina-almacen pagina-pago-estiba">{encabezado}{titulo}<p className="clave-aviso">La cuadrilla de planta no cobra estiba: no recibe anticipos.</p></section></>;
  }
  if (fila && estadoDe(fila) !== 'abierta') {
    return (
      <>
      <AvisoLectura />
      <section className="pagina-almacen pagina-pago-estiba">{encabezado}{titulo}
        <p className="clave-aviso">La semana ya está cerrada para {c.nombre}: un anticipo nuevo va en la semana en curso.</p>
        <p><Link className="boton secundario" href={`/almacen/estiba/anticipo?cuadrilla=${c.id}`}>Anticipo en la semana actual</Link></p>
      </section>
      </>
    );
  }

  const disp = dispData as DisponibleAnticipo;
  const anticipos = anticiposVigentes(fila?.anticipos);
  const ciSugerido = (ciData?.[0] as { recibio_ci: string } | undefined)?.recibio_ci ?? null;
  const pagoCuenta = await datosCuentaPago(supabase, hoy);
  return (
    <>
    <AvisoLectura />
    <section className="pagina-almacen pagina-pago-estiba">
      {encabezado}
      <div className="tarjeta-pago-estiba">
        <header className="cabeza-pago-estiba">
          <span className="paso-pago">Anticipo</span>
          {titulo}
          <p className="detalle">Se descuenta en la liquidación de esta semana. Si pasa el 80 % de lo acumulado, el sistema avisa y pide confirmar;
            si pasa {bs(disp.aprobar_desde, 0)} o la mitad de lo acumulado, lo aprueba otra persona de gerencia o el administrador.</p>
        </header>
        <div className="cuerpo-pago-estiba">
          <FormularioPagoEstiba semana={semana} cuadrilla={c.id} total={0} jefe={c.jefe} ciSugerido={ciSugerido} hoy={hoy} fechaMax={sumarDias(semana, 6)}
            destino="/almacen/estiba/anticipo/recibo?id={id}" registrar={registrarAnticipoEstiba.bind(null, c.id)} anticipo={disp}
            cuentasPago={pagoCuenta.cuentasPago} inicioLibro={pagoCuenta.inicioLibro} />
          <aside className="resumen-pago-estiba" aria-label="Resumen de la semana">
            <span className="titulo-resumen">Semana del {textoSemana(semana)}</span>
            <dl>
              <div><dt>Acumulado · {fila?.camiones ?? 0} {(fila?.camiones ?? 0) === 1 ? 'camión' : 'camiones'}</dt><dd>{bs(disp.acumulado)}</dd></div>
              <div><dt>Tope de anticipos (80 %)</dt><dd>{bs(disp.tope)}</dd></div>
              <div><dt>Anticipos ya dados</dt><dd className={disp.anticipos ? 'texto-descuento' : undefined}>{disp.anticipos ? `− ${bs(disp.anticipos)}` : bs(0)}</dd></div>
              {disp.por_aprobar > 0 && <div><dt>Por aprobar</dt><dd className="texto-descuento">− {bs(disp.por_aprobar)}</dd></div>}
              <div className="total-resumen"><dt>Disponible</dt><dd>{bs(disp.disponible)}</dd></div>
            </dl>
            <p className="ayuda-campo">El acumulado ya incluye descuentos, extras y el saldo en contra de semanas anteriores.</p>
            {anticipos.length > 0 && (
              <div className="pasos-quien">
                <strong>Anticipos de esta semana</strong>
                {anticipos.map((a) => (
                  <span key={a.id}><Link href={`/almacen/estiba/anticipo/recibo?id=${a.id}`}>{a.numero}</Link> · {a.fecha.split('-').reverse().join('/')} · {bs(Number(a.monto))} · {TEXTO_MEDIO[a.medio]}{a.supera_tope ? ' · sobre el tope' : ''}
                    {estadoAnticipo(a) === 'por_aprobar' ? ' · por aprobar' : estadoAnticipo(a) === 'por_firmar' ? ' · por firmar' : ''}</span>
                ))}
              </div>
            )}
          </aside>
        </div>
      </div>
    </section>
    </>
  );
}

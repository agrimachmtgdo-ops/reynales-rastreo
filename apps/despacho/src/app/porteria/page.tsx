import { crearClienteServidor } from '@/lib/supabase/server';
import FormularioAccion from '@/componentes/FormularioAccion';
import { marcarEntrada, marcarSalida } from './acciones';

export const dynamic = 'force-dynamic';

type CamionPorteria = {
  asignacion_id: string; placa: string; chofer: string | null; transportista: string | null; destino: string | null; mision: string | null;
  presentacion: string | null; llegada: string | null; salida: string | null; salida_autorizada: boolean | null;
  puede_salir: boolean; faltantes: string[];
};

const ZONA = 'America/La_Paz';
const dia = (iso: string) => new Date(iso).toLocaleDateString('en-CA', { timeZone: ZONA });
function cuando(iso: string | null): string {
  if (!iso) return '—';
  const hora = new Date(iso).toLocaleTimeString('es-BO', { timeZone: ZONA, hour: '2-digit', minute: '2-digit', hour12: false });
  const d = dia(iso);
  return d === dia(new Date().toISOString()) ? hora : `${d.slice(8)}/${d.slice(5, 7)} ${hora}`;
}

/** Pantalla del guardia: buscar la placa, ver si puede salir y marcar entrada o salida. */
export default async function PaginaPorteria({ searchParams }: { searchParams: Promise<{ placa?: string }> }) {
  const { placa: placaBuscada } = await searchParams;
  const placa = (placaBuscada ?? '').slice(0, 20).trim();
  const supabase = await crearClienteServidor();
  const [hoy, buscados] = await Promise.all([
    supabase.rpc('porteria_camiones', { p_placa: null }),
    placa ? supabase.rpc('porteria_camiones', { p_placa: placa }) : Promise.resolve({ data: null, error: null }),
  ]);
  const error = hoy.error ?? buscados.error;
  const camiones = (hoy.data ?? []) as CamionPorteria[];
  const encontrados = (buscados.data ?? []) as CamionPorteria[];
  const porEntrar = camiones.filter((c) => !c.llegada && !c.salida);
  const enPlanta = camiones.filter((c) => c.llegada && !c.salida);
  const salieron = camiones.filter((c) => c.salida);

  return (
    <section className="pt-porteria">
      <header className="pt-cabecera">
        <h1>Portería</h1>
        <p>Busque la placa. En verde el camión puede salir; en rojo falta algo y hay que llamar a almacén.</p>
      </header>

      <form className="pt-buscar" action="/porteria" method="get" role="search">
        <label htmlFor="pt-placa" className="visualmente-oculto">Placa</label>
        <input id="pt-placa" name="placa" defaultValue={placa} placeholder="Placa, por ejemplo 6273PFK" autoComplete="off"
          autoCapitalize="characters" inputMode="text" maxLength={20} />
        <button className="boton" type="submit">Buscar</button>
      </form>

      {error && <p className="alerta" role="alert">No se pudo leer la lista: {error.message}</p>}

      {placa && (
        <section aria-labelledby="pt-resultado">
          <h2 id="pt-resultado" className="visualmente-oculto">Resultado de la búsqueda</h2>
          {encontrados.length === 0
            ? <p className="pt-vacio">No hay ningún camión con la placa «{placa}» en los últimos 3 días. Llame a logística antes de dejarlo entrar o salir.</p>
            : encontrados.map((c) => <Tarjeta key={c.asignacion_id} c={c} />)}
        </section>
      )}

      <section aria-labelledby="pt-hoy" className="pt-hoy">
        <h2 id="pt-hoy">Camiones de hoy</h2>
        {camiones.length === 0 && <p className="pt-vacio">No hay camiones programados para hoy.</p>}
        {enPlanta.length > 0 && <h3>En planta ({enPlanta.length})</h3>}
        {enPlanta.map((c) => <Fila key={c.asignacion_id} c={c} />)}
        {porEntrar.length > 0 && <h3>Por entrar ({porEntrar.length})</h3>}
        {porEntrar.map((c) => <Fila key={c.asignacion_id} c={c} />)}
        {salieron.length > 0 && <h3>Salieron hoy ({salieron.length})</h3>}
        {salieron.map((c) => <Fila key={c.asignacion_id} c={c} />)}
      </section>
    </section>
  );
}

function Acciones({ c }: { c: CamionPorteria }) {
  if (c.salida) return null;
  return (
    <div className="pt-acciones">
      {!c.llegada && (
        <FormularioAccion accion={marcarEntrada.bind(null, c.asignacion_id)} boton="Marcar entrada" claseBoton="boton secundario"><span hidden /></FormularioAccion>
      )}
      {c.puede_salir ? (
        <FormularioAccion accion={marcarSalida.bind(null, c.asignacion_id)} boton="Marcar salida"><span hidden /></FormularioAccion>
      ) : c.llegada ? (
        <FormularioAccion accion={marcarSalida.bind(null, c.asignacion_id)} boton="Salió igual: registrar" claseBoton="boton peligro"
          confirmar={{
            titulo: `¿El camión ${c.placa} salió sin autorización?`,
            texto: `Falta: ${c.faltantes.join(', ')}. Se registra la salida y se avisa de inmediato a gerencia, logística y almacén.`,
            accion: 'Sí, registrar la salida', peligro: true,
            motivo: { etiqueta: 'Qué pasó (al menos 10 letras)', minimo: 10 },
          }}>
          <span hidden />
        </FormularioAccion>
      ) : null}
    </div>
  );
}

/** Resultado de la búsqueda: semáforo grande. */
function Tarjeta({ c }: { c: CamionPorteria }) {
  const estado = c.salida ? (c.salida_autorizada ? 'salio' : 'salio-rojo') : c.puede_salir ? 'verde' : 'rojo';
  return (
    <article className={`pt-tarjeta ${estado}`}>
      <p className="pt-placa"><small>BOLIVIA</small>{c.placa}</p>
      <p className="pt-datos">{c.chofer ?? 'Sin chofer'} · {c.transportista ?? 'Sin transportista'}<br />→ {c.destino ?? '—'} · {c.mision}</p>
      <div className="pt-semaforo" role="status">
        {c.salida
          ? <strong>{c.salida_autorizada ? 'YA SALIÓ' : 'SALIÓ SIN AUTORIZACIÓN'} · {cuando(c.salida)}</strong>
          : c.puede_salir
            ? <strong>PUEDE SALIR</strong>
            : <><strong>NO PUEDE SALIR</strong><span>Falta: {c.faltantes.join(', ')}. Llame a almacén.</span></>}
      </div>
      <p className="pt-horas">Presentación {cuando(c.presentacion)} · Entrada {cuando(c.llegada)}</p>
      <Acciones c={c} />
    </article>
  );
}

/** Fila de «Camiones de hoy». */
function Fila({ c }: { c: CamionPorteria }) {
  const estado = c.salida ? (c.salida_autorizada ? 'salio' : 'salio-rojo') : !c.llegada ? 'gris' : c.puede_salir ? 'verde' : 'rojo';
  const texto = c.salida
    ? `${c.salida_autorizada ? 'Salió' : 'Salió sin autorización'} ${cuando(c.salida)}`
    : !c.llegada ? `Presentación ${cuando(c.presentacion)}` : c.puede_salir ? 'Puede salir' : `No puede salir: falta ${c.faltantes.join(', ').toLowerCase()}`;
  return (
    <div className={`pt-fila ${estado}`}>
      <span className="pt-luz" aria-hidden="true" />
      <div className="pt-fila-datos">
        <strong className="pt-fila-placa">{c.placa}</strong>
        <span>{c.chofer ?? 'Sin chofer'} · {c.transportista ?? '—'}</span>
        <span className="pt-fila-estado">{texto}</span>
      </div>
      <Acciones c={c} />
    </div>
  );
}

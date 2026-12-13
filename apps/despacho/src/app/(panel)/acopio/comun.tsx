import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisosYModulos } from '@/lib/permisosServidor';
import { moduloActivo, veAcopio, veCuentasAcopio, veLiquidacionAcopio, type Permisos } from '@/lib/perfiles';
import { claseEstado, numeroTexto, textoEstado } from '@/lib/acopioCalidad';
import { claseEstadoLiquidacion, textoEstadoLiquidacion } from '@/lib/acopioLiquidacion';
import type { Analisis } from '@/lib/acopioServidor';
import { formatoHora } from '@/lib/tipos';

type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;
export type Seccion = 'boletas' | 'calidad' | 'microlotes' | 'liquidaciones' | 'cuentas' | 'reportes' | 'precios' | 'productores' | 'configuracion';

/** Datos de la configuración del acopio (una fila). Sin la fila o sin poder leerla: null. */
export type ConfiguracionAcopio = {
  tipo_proveedor_id: string | null; producto_id: string | null; tara_saco_kg: number | null; siguiente_numero: number;
  tipo: { nombre: string } | null; producto: { nombre: string } | null;
};

/**
 * Fase 1 · A · Lo que toda página del acopio necesita: el cliente, los permisos y si el módulo está prendido.
 * Con el módulo apagado (Yacuiba) la página no muestra nada más; la base igual rechaza todo.
 */
export async function contextoAcopio(): Promise<{ supabase: Cliente; permisos: Permisos; activo: boolean; ve: boolean }> {
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisosYModulos(supabase);
  return { supabase, permisos, activo: moduloActivo(permisos, 'acopio'), ve: veAcopio(permisos) };
}

export async function leerConfiguracion(supabase: Cliente): Promise<ConfiguracionAcopio | null> {
  const { data } = await supabase.from('acopio_configuracion')
    .select('tipo_proveedor_id, producto_id, tara_saco_kg, siguiente_numero, tipo:tipos_proveedor(nombre), producto:productos(nombre)')
    .maybeSingle();
  if (!data) return null;
  const c = data as unknown as ConfiguracionAcopio;
  return { ...c, tara_saco_kg: c.tara_saco_kg == null ? null : Number(c.tara_saco_kg), siguiente_numero: Number(c.siguiente_numero) };
}

/** Fase 1 · B · Opciones de la calidad del acopio. */
export type ConfiguracionCalidad = {
  aflatoxina_obligatoria: boolean; calibres_tolerancia_pct: number;
  /** Retener para contramuestra si el resultado queda a menos de este % del límite (null o 0 = no). */
  aflatoxina_margen_contramuestra_pct: number | null;
  /** false si la base todavía no tiene el margen para contramuestra (20271210000100): no se muestra el campo. */
  margen_disponible: boolean;
};

/**
 * Fase 1 · B · Configuración de la calidad (aflatoxina obligatoria y tolerancia de la suma de calibres). null si no se
 * puede leer, por ejemplo si el panel se publica antes de aplicar la migración de la Parte B: las pantallas de calidad
 * y microlotes no se muestran (y la base igual se niega).
 */
export async function leerConfiguracionCalidad(supabase: Cliente): Promise<ConfiguracionCalidad | null> {
  const { data, error } = await supabase.from('acopio_configuracion').select('aflatoxina_obligatoria, calibres_tolerancia_pct').maybeSingle();
  if (error || !data) return null;
  const c = data as { aflatoxina_obligatoria: boolean; calibres_tolerancia_pct: number | string };
  // El margen para contramuestra se lee aparte: si la base todavía no lo tiene, lo demás sigue funcionando.
  const { data: margen, error: errorMargen } = await supabase.from('acopio_configuracion').select('aflatoxina_margen_contramuestra_pct').maybeSingle();
  const m = (margen as { aflatoxina_margen_contramuestra_pct: number | string | null } | null)?.aflatoxina_margen_contramuestra_pct;
  return {
    aflatoxina_obligatoria: c.aflatoxina_obligatoria === true, calibres_tolerancia_pct: Number(c.calibres_tolerancia_pct),
    aflatoxina_margen_contramuestra_pct: errorMargen || m == null ? null : Number(m), margen_disponible: !errorMargen && !!margen,
  };
}

/** Fase 1 · B · Aviso cuando la base todavía no tiene la calidad ni los microlotes del acopio. */
export function SinCalidad() {
  return <div className="mensaje-error" role="alert">La calidad y los microlotes del acopio no están disponibles en esta base. Avise al administrador del sistema.</div>;
}

const SECCIONES: [Seccion, string, string][] = [
  ['boletas', 'Boletas', '/acopio'],
  ['calidad', 'Calidad', '/acopio/calidad'],
  ['microlotes', 'Microlotes', '/acopio/microlotes'],
  ['liquidaciones', 'Liquidaciones', '/acopio/liquidaciones'],
  ['cuentas', 'Pagos a productores', '/acopio/cuentas'],
  ['reportes', 'Reportes', '/acopio/reportes'],
  ['precios', 'Precios y reglas', '/acopio/precios'],
  ['productores', 'Productores', '/acopio/productores'],
  ['configuracion', 'Configuración', '/acopio/configuracion'],
];

/** Encabezado de las páginas del acopio, con las pestañas que el usuario puede abrir. */
export function CabeceraAcopio({ titulo, bajada, seccion, permisos, acciones }: {
  titulo: string; bajada: string; seccion: Seccion; permisos?: Permisos; acciones?: React.ReactNode;
}) {
  // Fase 1 · C · Precios y liquidaciones: administrador, gerencia o producción (almacén no ve precios).
  // Fase 1 · D · Pagos a productores: además tesorería, que no ve las otras secciones del acopio.
  const pestanas = SECCIONES.filter(([s]) => (s !== 'configuracion' || permisos?.esAdmin)
    && ((s !== 'liquidaciones' && s !== 'precios') || (permisos && veLiquidacionAcopio(permisos)))
    && (s === 'cuentas' ? !!permisos && veCuentasAcopio(permisos)
      // Fase 1 · E · Reportes: quien ve algún reporte (tesorería, solo saldos y pagos).
      : s === 'reportes' ? !!permisos && (veAcopio(permisos) || veCuentasAcopio(permisos))
      : !!permisos && veAcopio(permisos)));
  const raiz = !permisos || veAcopio(permisos);
  return (
    <>
      <div className="rp-cabecera rp-cabecera-fila">
        <div>
          <p className="rp-migas">{raiz ? <Link href="/acopio">Acopio de maní</Link> : <span>Acopio de maní</span>} › <span>{titulo}</span></p>
          <h1>{titulo}</h1>
          <p className="rp-bajada">{bajada}</p>
        </div>
        {acciones && <div className="rp-acciones">{acciones}</div>}
      </div>
      {permisos && (
        <nav className="rp-segmentos" aria-label="Secciones del acopio">
          {pestanas.map(([s, t, href]) => (
            <Link key={s} href={href} className={s === seccion ? 'activo' : undefined} aria-current={s === seccion ? 'page' : undefined}>{t}</Link>
          ))}
        </nav>
      )}
    </>
  );
}

/** Pantalla cuando el módulo está apagado o el usuario no tiene acceso. */
export function SinAcopio({ activo, ve }: { activo: boolean; ve: boolean }) {
  return (
    <section className="rp-pagina">
      <CabeceraAcopio titulo="Acopio de maní" bajada="Boletas de acopio y productores de maní." seccion="boletas" />
      <div className="mensaje-error" role="alert">
        {!activo
          ? 'El acopio no está activo en esta base. Si la planta acopia maní, el administrador lo prende en la configuración de módulos.'
          : !ve ? 'El acopio lo usan almacén, producción, gerencia y el administrador.' : 'El acopio no está disponible.'}
      </div>
    </section>
  );
}

/** Fase 1 · B · Estado de un microlote como píldora. */
export function EstadoMicrolote({ estado }: { estado: string }) {
  return <span className={`rp-pildora ${claseEstado(estado)}`}>{textoEstado(estado)}</span>;
}

/** Fase 1 · B · Resultados de un análisis de calidad (rubros y calibres) con quién y cuándo. */
export function VistaCalidad({ analisis }: { analisis: Analisis }) {
  return (
    <div className="rp-columna">
      {analisis.fuera_aceptacion && (
        <p className="rp-ayuda rojo" role="note">Pasa el máximo para aceptar en: {analisis.valores.filter((v) => analisis.rubros_fuera.includes(v.rubro)).map((v) => v.nombre).join(', ') || analisis.rubros_fuera.join(', ')}.
          {' '}Los microlotes de la boleta creados con esta calidad esperan laboratorio.</p>
      )}
      {analisis.valores.length > 0 && (
        <div className="tabla-desplazable">
          <table className="tabla-importar">
            <thead><tr><th>Rubro</th><th className="numero">Resultado</th></tr></thead>
            <tbody>{analisis.valores.map((v) => <tr key={v.rubro}><td>{v.nombre}</td><td className="numero">{numeroTexto(v.valor)} {v.unidad}</td></tr>)}</tbody>
          </table>
        </div>
      )}
      {analisis.calibres.length > 0 && (
        <div className="tabla-desplazable">
          <table className="tabla-importar">
            <thead><tr><th>Calibre</th><th className="numero">% de la muestra</th></tr></thead>
            <tbody>{analisis.calibres.map((c) => <tr key={c.clase_id}><td>{c.codigo}</td><td className="numero">{numeroTexto(c.pct)} %</td></tr>)}</tbody>
          </table>
        </div>
      )}
      <small className="rp-ayuda">Registró {analisis.registradoPor} · {formatoHora(analisis.registradoEn)}{analisis.observaciones ? ` · ${analisis.observaciones}` : ''}</small>
    </div>
  );
}

/** Fase 1 · C · Aviso cuando la base todavía no tiene los precios ni las liquidaciones del acopio. */
export function SinLiquidacion() {
  return <div className="mensaje-error" role="alert">Los precios y las liquidaciones del acopio no están disponibles en esta base. Avise al administrador del sistema.</div>;
}

/** Fase 1 · C · Estado de una liquidación como píldora. */
export function EstadoLiquidacion({ estado }: { estado: string }) {
  return <span className={`rp-pildora ${claseEstadoLiquidacion(estado)}`}>{textoEstadoLiquidacion(estado)}</span>;
}

/** Fase 1 · D · Aviso cuando la base todavía no tiene las cuentas por pagar a productores. */
export function SinCuentas() {
  return <div className="mensaje-error" role="alert">Las cuentas de productores no están disponibles en esta base. Avise al administrador del sistema.</div>;
}

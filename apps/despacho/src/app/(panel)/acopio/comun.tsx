import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisosYModulos } from '@/lib/permisosServidor';
import { moduloActivo, type Permisos } from '@/lib/perfiles';

type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;
export type Seccion = 'boletas' | 'productores' | 'configuracion';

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
  const ve = permisos.esAdmin || permisos.perfiles.some((p) => ['gerencia', 'almacen', 'produccion'].includes(p));
  return { supabase, permisos, activo: moduloActivo(permisos, 'acopio'), ve };
}

export async function leerConfiguracion(supabase: Cliente): Promise<ConfiguracionAcopio | null> {
  const { data } = await supabase.from('acopio_configuracion')
    .select('tipo_proveedor_id, producto_id, tara_saco_kg, siguiente_numero, tipo:tipos_proveedor(nombre), producto:productos(nombre)')
    .maybeSingle();
  if (!data) return null;
  const c = data as unknown as ConfiguracionAcopio;
  return { ...c, tara_saco_kg: c.tara_saco_kg == null ? null : Number(c.tara_saco_kg), siguiente_numero: Number(c.siguiente_numero) };
}

const SECCIONES: [Seccion, string, string][] = [
  ['boletas', 'Boletas', '/acopio'],
  ['productores', 'Productores', '/acopio/productores'],
  ['configuracion', 'Configuración', '/acopio/configuracion'],
];

/** Encabezado de las páginas del acopio, con las pestañas que el usuario puede abrir. */
export function CabeceraAcopio({ titulo, bajada, seccion, permisos, acciones }: {
  titulo: string; bajada: string; seccion: Seccion; permisos?: Permisos; acciones?: React.ReactNode;
}) {
  const pestanas = SECCIONES.filter(([s]) => s !== 'configuracion' || permisos?.esAdmin);
  return (
    <>
      <div className="rp-cabecera rp-cabecera-fila">
        <div>
          <p className="rp-migas"><Link href="/acopio">Acopio de maní</Link> › <span>{titulo}</span></p>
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

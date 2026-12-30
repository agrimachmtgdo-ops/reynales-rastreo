import AvisoLectura from '@/componentes/AvisoLectura';
import { completas } from '@/lib/paginar';
import { randomUUID } from 'node:crypto';
import Link from 'next/link';
import { hoyBolivia } from '@/lib/reportes';
import { numeroBoleta } from '@/lib/acopio';
import { cambiaTaraAcopio } from '@/lib/perfiles';
import FormularioBoletaAcopio from '@/componentes/FormularioBoletaAcopio';
import { registrarBoleta } from '../acciones';
import { CabeceraAcopio, contextoAcopio, leerConfiguracion, SinAcopio } from '../comun';

export const dynamic = 'force-dynamic';

/** Fase 1 · A · Nueva boleta de acopio, pensada para la tableta de recepción (como la recepción de soya en sacos). */
export default async function PaginaNuevaBoleta() {
  const { supabase, permisos, activo, ve } = await contextoAcopio();
  if (!activo || !ve) return <><AvisoLectura /><SinAcopio activo={activo} ve={ve} /></>;
  const cabecera = (
    <CabeceraAcopio titulo="Nueva boleta de acopio" seccion="boletas"
      bajada="Elija al productor, escriba cada pesada de la báscula de plataforma con sus sacos y revise el neto. Al guardar, la boleta recibe su número y queda lista para imprimir." />
  );
  if (!permisos.registraRecepciones) {
    return <><AvisoLectura /><section className="rp-pagina">{cabecera}<div className="mensaje-error">Las boletas de acopio las registran almacén, producción o el administrador.</div></section></>;
  }
  const config = await leerConfiguracion(supabase);
  if (!config?.tipo_proveedor_id || !config.producto_id || config.tara_saco_kg == null) {
    return (
      <>
      <AvisoLectura />
      <section className="rp-pagina">{cabecera}
        <div className="mensaje-error">Falta configurar el acopio (tipo de proveedor de los productores, producto y peso de un saco vacío).
          {permisos.esAdmin ? <> Hágalo en <Link href="/acopio/configuracion">Configuración</Link>.</> : ' Pídaselo al administrador.'}</div>
      </section>
      </>
    );
  }
  const hoy = hoyBolivia();
  const [{ data: provs, error }, { data: productos }] = await Promise.all([
    completas((d, h) => supabase.from('proveedores').select('id, codigo, nombre, documento, zona, municipio, proveedores_tipos!inner(tipo_id)')
      .eq('activo', true).eq('proveedores_tipos.tipo_id', config.tipo_proveedor_id).order('nombre').order('id').range(d, h)),
    supabase.from('productos').select('id, nombre').eq('tipo_material', 'materia_prima').eq('activo', true).order('nombre'),
  ]);
  if (error) {
    return <><AvisoLectura /><section className="rp-pagina">{cabecera}<div className="mensaje-error">No se pudieron leer los productores. Vuelva a intentarlo.</div></section></>;
  }
  const productores = ((provs ?? []) as { id: string; codigo: string; nombre: string; documento: string | null; zona: string | null; municipio: string | null }[])
    .map(({ id, codigo, nombre, documento, zona, municipio }) => ({ id, codigo, nombre, documento, zona, municipio }));
  return (
    <>
    <AvisoLectura />
    <section className="rp-pagina">
      {cabecera}
      {productores.length === 0 ? (
        <div className="mensaje-error">No hay productores de «{config.tipo?.nombre ?? 'maní'}». Cárguelos en <Link href="/acopio/productores">Productores</Link> o márquelos con ese tipo en Catálogos → Planta → Proveedores.</div>
      ) : (
        <FormularioBoletaAcopio
          accion={registrarBoleta}
          uid={randomUUID()}
          hoy={hoy}
          productores={productores}
          productos={(productos ?? []) as { id: string; nombre: string }[]}
          productoId={config.producto_id}
          taraSaco={config.tara_saco_kg}
          cambiaTara={cambiaTaraAcopio(permisos)}
          siguiente={numeroBoleta(config.siguiente_numero)}
        />
      )}
    </section>
    </>
  );
}

import Link from 'next/link';
import ConfiguracionAcopio from '@/componentes/ConfiguracionAcopio';
import { ConfiguracionCalidadAcopio, DestinoAflatoxina } from '@/componentes/ConfiguracionCalidadAcopio';
import { ACCIONES_FUERA_LIMITE, numeroTexto, ppbTexto, type AccionFueraLimite } from '@/lib/acopioCalidad';
import { leerCambiosCalidad, leerDestinos, leerMuestraProducto } from '@/lib/acopioServidor';
import { formatoHora } from '@/lib/tipos';
import { guardarConfiguracion } from '../acciones';
import { guardarConfiguracionCalidad, guardarDestino } from '../accionesCalidad';
import { CabeceraAcopio, contextoAcopio, leerConfiguracion, leerConfiguracionCalidad, SinAcopio, SinCalidad } from '../comun';

export const dynamic = 'force-dynamic';

/**
 * Fase 1 · A · Configuración del acopio de esta base (solo el administrador).
 * Fase 1 · B · Más la calidad: aflatoxina obligatoria, tolerancia de calibres y destinos con su límite de aflatoxina.
 */
export default async function PaginaConfiguracionAcopio() {
  const { supabase, permisos, activo, ve } = await contextoAcopio();
  if (!activo || !ve) return <SinAcopio activo={activo} ve={ve} />;
  const cabecera = (
    <CabeceraAcopio titulo="Configuración del acopio" seccion="configuracion" permisos={permisos}
      bajada="Tipo de proveedor de los productores, producto que se acopia, peso de un saco vacío y numeración de las boletas." />
  );
  if (!permisos.esAdmin) {
    return <section className="rp-pagina">{cabecera}<div className="mensaje-error">La configuración del acopio la cambia el administrador.</div></section>;
  }
  const [config, { data: tipos }, { data: productos }, { data: ultima }] = await Promise.all([
    leerConfiguracion(supabase),
    supabase.from('tipos_proveedor').select('id, nombre').eq('recepcion', 'materia_prima').eq('activo', true).order('nombre'),
    supabase.from('productos').select('id, nombre').eq('tipo_material', 'materia_prima').eq('activo', true).order('nombre'),
    supabase.from('boletas_acopio').select('numero').order('numero', { ascending: false }).limit(1).maybeSingle(),
  ]);
  if (!config) {
    return <section className="rp-pagina">{cabecera}<div className="mensaje-error">No se pudo leer la configuración del acopio. Vuelva a intentarlo.</div></section>;
  }
  return (
    <section className="rp-pagina">
      {cabecera}
      <ConfiguracionAcopio
        accion={guardarConfiguracion}
        tipos={(tipos ?? []) as { id: string; nombre: string }[]}
        productos={(productos ?? []) as { id: string; nombre: string }[]}
        valores={config}
        minimo={((ultima as { numero: number } | null)?.numero ?? 0) + 1}
      />
      <CalidadConfiguracion supabase={supabase} productoId={config.producto_id} />
    </section>
  );
}

/** Fase 1 · B · Configuración de la calidad; sin la Parte B en la base, solo el aviso. */
async function CalidadConfiguracion({ supabase, productoId }: { supabase: Awaited<ReturnType<typeof contextoAcopio>>['supabase']; productoId: string | null }) {
  const calidad = await leerConfiguracionCalidad(supabase);
  if (!calidad) return <SinCalidad />;
  const [destinos, muestra, cambios] = await Promise.all([leerDestinos(supabase), productoId ? leerMuestraProducto(supabase, productoId) : null,
    leerCambiosCalidad(supabase)]);
  return (
    <>
      <ConfiguracionCalidadAcopio accion={guardarConfiguracionCalidad} valores={calidad} />

      <div className="rp-tarjeta rp-seccion">
        <div className="rp-seccion-titulo"><strong>Destinos y límites de aflatoxina</strong>
          <small>Cada microlote va a un destino; su resultado de aflatoxina se compara con el límite de ese destino. No hay límites por omisión: cárguelos según los clientes y la norma de cada mercado.</small></div>
        {destinos.length === 0 && <p className="rp-ayuda">Todavía no hay destinos: con la aflatoxina obligatoria, sin al menos uno no se pueden crear microlotes.</p>}
        {destinos.map((d) => (
          <div key={d.id} className="rp-fila">
            <span className="rp-crece"><strong>{d.nombre}</strong> · límite {ppbTexto(d.limite_ppb)}{d.limite_b1_ppb != null ? ` (B1 ${ppbTexto(d.limite_b1_ppb)})` : ''} · fuera de límite: {(ACCIONES_FUERA_LIMITE[d.accion as AccionFueraLimite] ?? d.accion).toLowerCase()}
              {!d.activo && <span className="rp-pildora gris"> Inactivo</span>}</span>
            <DestinoAflatoxina accion={guardarDestino} destino={d} />
          </div>
        ))}
        <DestinoAflatoxina accion={guardarDestino} destino={null} />
      </div>

      <div className="rp-tarjeta rp-seccion">
        <div className="rp-seccion-titulo"><strong>Rubros de la muestra y calibres</strong>
          <small>Son los del producto que se acopia en el catálogo de la planta (los mismos de la recepción de materia prima). Se cambian en <Link href="/catalogos/planta/materias">Catálogos → Planta → Materias primas</Link>.</small></div>
        {!muestra ? <p className="rp-ayuda">Elija primero el producto que se acopia.</p> : (
          <>
            <p className="rp-ayuda">Rubros: {muestra.rubros.length ? muestra.rubros.map((r) => `${r.nombre} (${numeroTexto(r.minimo)} a ${numeroTexto(r.maximo)} ${r.unidad}${r.obligatorio ? ', obligatorio' : ''}${r.tope_alerta != null ? `, alerta sobre ${numeroTexto(r.tope_alerta)}` : ''}${r.maximo_aceptar != null ? `, acepta hasta ${numeroTexto(r.maximo_aceptar)}` : ''})`).join(' · ') : 'ninguno'}.</p>
            <p className="rp-ayuda">Calibres: {muestra.clases.length ? muestra.clases.map((c) => c.codigo).join(' · ') : 'ninguno (la muestra no pide distribución por calibre)'}.</p>
          </>
        )}
      </div>

      {cambios.length > 0 && (
        <div className="rp-tarjeta rp-seccion">
          <div className="rp-seccion-titulo"><strong>Últimos cambios</strong><small>De la calidad y de los destinos, con su motivo.</small></div>
          <div className="tabla-desplazable">
            <table className="tabla-importar">
              <thead><tr><th>Cuándo</th><th>Qué</th><th>Quién</th><th>Motivo</th></tr></thead>
              <tbody>
                {cambios.map((c) => (
                  <tr key={c.id}>
                    <td>{formatoHora(c.en)}</td>
                    <td>{textoCambio(c)}</td>
                    <td>{c.usuario}</td>
                    <td>{c.motivo ?? '—'}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </div>
      )}
    </>
  );
}

/** Una línea legible para un cambio de la historia de la calidad. */
function textoCambio(c: { tipo: string; antes: Record<string, unknown> | null; despues: Record<string, unknown> }): string {
  if (c.tipo === 'configuracion') {
    const partes: string[] = [];
    if (c.antes?.aflatoxina_obligatoria !== c.despues.aflatoxina_obligatoria) {
      partes.push(c.despues.aflatoxina_obligatoria ? 'Aflatoxina obligatoria' : 'Aflatoxina sin obligación');
    }
    if (c.antes?.calibres_tolerancia_pct !== c.despues.calibres_tolerancia_pct) {
      partes.push(`Tolerancia de calibres ${numeroTexto(Number(c.antes?.calibres_tolerancia_pct ?? 0))} → ${numeroTexto(Number(c.despues.calibres_tolerancia_pct ?? 0))}`);
    }
    if ('aflatoxina_margen_contramuestra_pct' in c.despues
      && (c.antes?.aflatoxina_margen_contramuestra_pct ?? null) !== c.despues.aflatoxina_margen_contramuestra_pct) {
      const margen = (v: unknown) => (v == null || Number(v) === 0 ? 'no' : `${numeroTexto(Number(v))} %`);
      partes.push(`Retener para contramuestra ${margen(c.antes?.aflatoxina_margen_contramuestra_pct)} → ${margen(c.despues.aflatoxina_margen_contramuestra_pct)}`);
    }
    return partes.join(' · ') || 'Configuración';
  }
  return `${c.antes ? 'Destino cambiado' : 'Destino nuevo'}: ${String(c.despues.nombre ?? '')}`;
}

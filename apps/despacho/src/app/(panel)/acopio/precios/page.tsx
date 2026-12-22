import AvisoLectura from '@/componentes/AvisoLectura';
import { decideAcopio, veLiquidacionAcopio } from '@/lib/perfiles';
import { hoyBolivia } from '@/lib/reportes';
import { formatoHora } from '@/lib/tipos';
import { fechaCorta, precioTexto, precioVigente } from '@/lib/acopioLiquidacion';
import { leerCambiosLiquidacion, leerConfiguracionLiquidacion, leerPrecios } from '@/lib/acopioLiquidacionServidor';
import {
  CerrarPrecio, FormularioCalibre, FormularioDescuento, FormularioPrecio, FormularioReglas,
} from '@/componentes/AccionesLiquidacion';
import { cerrarPrecio, guardarCalibreLiquidacion, guardarDescuento, guardarPrecio, guardarReglasLiquidacion } from '../accionesLiquidacion';
import { CabeceraAcopio, contextoAcopio, SinAcopio, SinLiquidacion } from '../comun';

export const dynamic = 'force-dynamic';

const TIPOS: Record<string, string> = { reglas: 'Reglas', descuento: 'Descuento', calibre: 'Límite de calibre', precio: 'Precio', precio_pactado: 'Precio pactado de boleta' };
const resumen = (v: Record<string, unknown> | null) => (v ? Object.entries(v).filter(([, x]) => x !== null && typeof x !== 'object')
  .map(([k, x]) => `${k.replace(/_/g, ' ')}: ${String(x)}`).join(' · ') : '—');

/**
 * Fase 1 · C · Precios de compra por calibre (con vigencia) y reglas de la liquidación: reclasificación del calibre,
 * descuentos por calidad y si un pendiente de laboratorio se puede liquidar. Ven producción, gerencia y el
 * administrador; cambian gerencia o el administrador, con motivo. Nada viene cargado: lo pone el dueño.
 */
export default async function PaginaPrecios() {
  const { supabase, permisos, activo, ve } = await contextoAcopio();
  if (!activo || !ve) return <><AvisoLectura /><SinAcopio activo={activo} ve={ve} /></>;
  const cabecera = (
    <CabeceraAcopio titulo="Precios y reglas" seccion="precios" permisos={permisos}
      bajada="Precio por kg de cada calibre con su vigencia, y las reglas con las que se calculan las liquidaciones. Un cambio no toca las liquidaciones aprobadas." />
  );
  if (!veLiquidacionAcopio(permisos)) {
    return <><AvisoLectura /><section className="rp-pagina">{cabecera}<div className="mensaje-error" role="alert">Los precios de compra los ven producción, gerencia y el administrador.</div></section></>;
  }
  const config = await leerConfiguracionLiquidacion(supabase);
  if (!config) return <><AvisoLectura /><section className="rp-pagina">{cabecera}<SinLiquidacion /></section></>;
  if (!config.productoId) {
    return <><AvisoLectura /><section className="rp-pagina">{cabecera}<div className="mensaje-error" role="alert">Falta elegir el producto que se acopia en Acopio → Configuración.</div></section></>;
  }
  const puede = decideAcopio(permisos);
  const hoy = hoyBolivia();
  const [precios, cambios] = await Promise.all([leerPrecios(supabase, config.productoId), leerCambiosLiquidacion(supabase)]);
  const calibres = config.clases.length > 0 ? config.clases : [{ id: null as string | null, codigo: 'Sin calibre' }];
  return (
    <>
    <AvisoLectura />
    <section className="rp-pagina">
      {cabecera}
      {!puede && <p className="rp-ayuda">Solo lectura: los precios y las reglas los cambian gerencia o el administrador.</p>}

      <div className="rp-tarjeta rp-seccion">
        <div className="rp-seccion-titulo"><strong>Precios vigentes hoy ({fechaCorta(hoy)})</strong></div>
        <div className="tabla-desplazable">
          <table className="tabla-importar">
            <thead><tr><th>Calibre</th><th className="numero">Precio por kg</th><th>Vigencia</th></tr></thead>
            <tbody>
              {calibres.map((k) => {
                const p = precioVigente(precios, k.id, hoy);
                return (
                  <tr key={k.id ?? 'sin'}>
                    <td>{k.codigo}</td>
                    <td className="numero">{p ? precioTexto(p.precio_kg, p.moneda) : <span className="rojo">Sin precio</span>}</td>
                    <td>{p ? `Desde ${fechaCorta(p.vigente_desde)}${p.vigente_hasta ? ` hasta ${fechaCorta(p.vigente_hasta)}` : ''}` : '—'}</td>
                  </tr>
                );
              })}
            </tbody>
          </table>
        </div>
      </div>

      {puede && <FormularioPrecio accion={guardarPrecio} clases={config.clases} precios={precios} hoy={hoy} />}

      <div className="rp-tarjeta rp-seccion">
        <div className="rp-seccion-titulo"><strong>Historia de precios</strong><small>Un precio no se borra: se cierra con fecha y motivo.</small></div>
        <div className="tabla-desplazable">
          <table className="tabla-importar">
            <thead><tr><th>Calibre</th><th className="numero">Precio por kg</th><th>Desde</th><th>Hasta</th><th>Motivo</th><th>Cargó</th>{puede && <th />}</tr></thead>
            <tbody>
              {precios.length === 0 && <tr><td colSpan={puede ? 7 : 6}>Todavía no hay precios cargados.</td></tr>}
              {precios.map((p) => (
                <tr key={p.id}>
                  <td>{p.clase ?? '—'}</td>
                  <td className="numero">{precioTexto(p.precio_kg, p.moneda)}</td>
                  <td>{fechaCorta(p.vigente_desde)}</td>
                  <td>{p.vigente_hasta ? fechaCorta(p.vigente_hasta) : 'Abierto'}</td>
                  <td>{p.motivo}</td>
                  <td>{p.creadoPor} · {formatoHora(p.creadoEn)}</td>
                  {puede && <td>{(!p.vigente_hasta || p.vigente_hasta >= hoy) && <CerrarPrecio accion={cerrarPrecio} id={p.id} desde={p.vigente_desde} />}</td>}
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      </div>

      <FormularioReglas accion={guardarReglasLiquidacion} reglas={config.reglas} moneda={config.moneda} rubros={config.rubros} puede={puede}
        maxDias={config.tipoCambioMaxDias} />

      {config.reglas.metodo === 'conteo' && config.clases.length > 0 && (
        <div className="rp-tarjeta rp-seccion">
          <div className="rp-seccion-titulo"><strong>Límites por calibre</strong>
            <small>Máximo de granos por onza de cada calibre (más la tolerancia). Si la muestra lo pasa, el microlote se paga al primer calibre que lo cumple; si no cumple ninguno, al peor. Exento: se paga como se declaró (por ejemplo, Partido).</small></div>
          {config.reglas.calibres.filter((c) => c.activo !== false).map((c) => <FormularioCalibre key={c.clase_id} accion={guardarCalibreLiquidacion} calibre={c} puede={puede} />)}
        </div>
      )}

      <div className="rp-seccion-titulo"><strong>Descuentos por calidad</strong>
        <small>Se aplican a todos los kg del microlote cuando el valor de su muestra pasa el umbral, después de reclasificar el calibre.</small></div>
      {config.reglas.descuentos.map((d) => <FormularioDescuento key={d.regla} accion={guardarDescuento} descuento={d} rubros={config.rubros} puede={puede} />)}

      <div className="rp-tarjeta rp-seccion">
        <div className="rp-seccion-titulo"><strong>Cambios recientes</strong></div>
        <div className="tabla-desplazable">
          <table className="tabla-importar">
            <thead><tr><th>Cuándo</th><th>Qué</th><th>Antes</th><th>Después</th><th>Motivo</th><th>Quién</th></tr></thead>
            <tbody>
              {cambios.length === 0 && <tr><td colSpan={6}>Sin cambios todavía.</td></tr>}
              {cambios.map((c) => (
                <tr key={c.id}>
                  <td>{formatoHora(c.en)}</td><td>{TIPOS[c.tipo] ?? c.tipo}{c.referencia ? ` · ${c.referencia}` : ''}</td>
                  <td>{resumen(c.antes)}</td><td>{resumen(c.despues)}</td><td>{c.motivo}</td><td>{c.usuario}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      </div>
    </section>
    </>
  );
}

import { detalleError } from '@/lib/errores';
import Link from 'next/link';
import FormularioAccion from '@/componentes/FormularioAccion';
import { crearClienteServidor } from '@/lib/supabase/server';
import { nombreEmpresa } from '@/lib/compradores';
import { unirImportador } from './accionesMercado';
import { libresDeTexto } from '@/lib/libresServidor';
import { textoLibres, type LibresProducto } from '@/lib/libres';
import { TONELADAS_POR_CAMION } from '@/lib/pedidos';

/** Etapa 3 · Lo libre a 30 días del producto de la solicitud (solo kg y fechas; la fecha, para un camión). */
function LineaLibres({ libres }: { libres: LibresProducto | null }) {
  if (!libres) return null;
  return (
    <p className="libres-cot">
      {textoLibres(libres, TONELADAS_POR_CAMION * 1000)}
      {libres.sinMedir && <span className="etiqueta-sin-medir">capacidad sin medir</span>}
      <span className="wa-ayuda">({libres.nombre}; fecha para 1 camión de {TONELADAS_POR_CAMION} t)</span>
    </p>
  );
}

type Exportador = { puesto?: number; exportador: string; toneladas: number; participacion?: number | null; fob_t: number | null; propia?: boolean; ultima?: string };
type Precio = { incoterm: string; lugar: string | null; lista: number | null; minimo: number | null; principal: boolean };
type Contexto = {
  disponible: boolean;
  motivo?: string;
  producto?: string;
  subpartida?: string;
  subpartida_nombre?: string;
  mercado?: {
    desde: string; hasta: string; semana_leida: string; toneladas: number; importadores: number; toneladas_comparables: number;
    fob_promedio: number | null; fob_minimo: number | null; fob_maximo: number | null;
    atipicas?: number; otras_aduanas_t?: number | null; otras_aduanas_pct?: number | null;
    exportadores: Exportador[]; propia: Exportador | null;
  };
  precios?: Precio[];
  ruc?: string | null;
  comprador?: {
    ruc: string; origen: 'cliente' | 'prospecto'; importador: string | null; toneladas: number; ultima_compra: string | null;
    exportadores: Exportador[]; propia_t: number; propia_pct: number | null; atipicas?: number;
  } | null;
  sugeridos?: { ruc: string; importador: string; toneladas: number; ultima: string }[];
  es_cliente?: boolean;
};

const t = (x: number | null | undefined) => (x == null ? '—' : Math.round(Number(x)).toLocaleString('es-BO'));
const pct = (x: number | null | undefined) => (x == null ? '—' : `${Math.round(Number(x))} %`);
const ddmm = (f: string | null | undefined) => (f ? `${f.slice(8, 10)}/${f.slice(5, 7)}/${f.slice(0, 4)}` : '—');
/** «1 declaración con FOB fuera de rango no entra…» / «N declaraciones … no entran…» (más de 30 % de la mediana). */
const avisoAtipicas = (n: number | undefined) => (!n ? null
  : n === 1 ? '1 declaración con FOB fuera de rango no entra en el promedio.'
    : `${n} declaraciones con FOB fuera de rango no entran en el promedio.`);

/** Una sola línea de lectura: lista frente al promedio y margen hasta el mínimo. */
function lectura(p: Precio | undefined, promedio: number | null | undefined): string | null {
  if (!p?.lista) return null;
  const partes = [`Lista ${t(p.lista)}${promedio != null ? ` vs. promedio ${t(promedio)}` : ''}`];
  if (p.minimo != null) partes.push(`margen hasta el mínimo USD ${t(p.lista - p.minimo)}/t`);
  return `${partes.join('; ')}.`;
}

/**
 * Panel «Mercado» de una conversación de WhatsApp (Etapa 1): qué se importa de ese producto en el Perú, a qué
 * precio y de qué exportador, y cuánto le compra este importador a cada uno. Solo lectura, sin costos.
 * Se carga aparte (Suspense) para no frenar la bandeja.
 */
export default async function PanelMercado({ conversacion }: { conversacion: string }) {
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('mercado_contexto_conversacion', { p_conversacion: conversacion });
  if (error) {
    // Sin permiso de mercado o sin la migración: el panel no se muestra (no estorba la atención).
    if (error.code === '42501' || error.message.includes('Could not find') || error.message.includes('does not exist')) return null;
    return <div className="wa-caja"><h3>Mercado</h3><p className="wa-ayuda">No se pudo leer el mercado: {detalleError(error)}</p></div>;
  }
  const k = data as Contexto | null;
  if (!k) return null;
  const libres = await libresDeTexto(k.producto, supabase);
  if (!k.disponible) {
    return (
      <div className="wa-caja wa-mercado">
        <h3>Mercado</h3>
        <p className="wa-ayuda">{k.motivo ?? 'Sin datos de mercado para esta consulta.'}</p>
        <LineaLibres libres={libres} />
      </div>
    );
  }
  const m = k.mercado!;
  const principal = (k.precios ?? []).find((p) => p.principal) ?? k.precios?.[0];
  const linea = lectura(principal, m.fob_promedio);
  const propiaEnTop = m.exportadores.some((e) => e.propia);

  return (
    <div className="wa-caja wa-mercado">
      <h3>Mercado · {k.subpartida_nombre}</h3>
      <p className="wa-ayuda">SUNAT, frontera de Desaguadero, del {ddmm(m.desde)} al {ddmm(m.hasta)} · semana leída del {ddmm(m.semana_leida)}.</p>
      {linea && <p className="wa-mercado-lectura">{linea}</p>}
      <LineaLibres libres={libres} />

      {/* v4: cifras del mercado en filas «dato · valor» con la aclaración debajo (antes, una tabla que se cortaba). */}
      <dl className="wa4-mercado-cifras">
        <div><dt>Importado</dt><dd>{t(m.toneladas)} t</dd><small>{m.importadores} importadores</small></div>
        <div><dt>FOB frontera</dt><dd>{t(m.fob_promedio)} USD/t</dd><small>rango {t(m.fob_minimo)}–{t(m.fob_maximo)} · {t(m.toneladas_comparables)} t comparables</small></div>
        {principal && (
          <div><dt>Lista / mínimo</dt><dd>{t(principal.lista)} / {t(principal.minimo)}</dd><small>{principal.incoterm} {principal.lugar ?? ''}</small></div>
        )}
      </dl>

      {m.exportadores.length > 0 && (
        <table className="wa-mercado-tabla wa4-mercado-tabla">
          <colgroup><col /><col className="n-t" /><col className="n-p" /><col className="n-f" /></colgroup>
          <thead><tr><th>Exportador</th><th>t</th><th>%</th><th>FOB</th></tr></thead>
          <tbody>
            {m.exportadores.map((e) => (
              <tr key={e.exportador} className={e.propia ? 'wa-mercado-propia' : undefined}>
                <th scope="row" title={e.exportador}><span className="puesto">{e.puesto}.</span> {e.exportador}</th><td>{t(e.toneladas)}</td><td>{pct(e.participacion)}</td><td>{e.fob_t != null ? t(e.fob_t) : '*'}</td>
              </tr>
            ))}
            {m.propia && !propiaEnTop && (
              <tr className="wa-mercado-propia">
                <th scope="row" title={m.propia.exportador}><span className="puesto">{m.propia.puesto}.</span> {m.propia.exportador}</th><td>{t(m.propia.toneladas)}</td><td>{pct(m.propia.participacion)}</td><td>{t(m.propia.fob_t)}</td>
              </tr>
            )}
          </tbody>
        </table>
      )}
      {avisoAtipicas(m.atipicas) && <p className="wa-ayuda">{avisoAtipicas(m.atipicas)}</p>}
      {(m.otras_aduanas_pct ?? 0) > 20 && <p className="wa-ayuda">Además entraron {t(m.otras_aduanas_t)} t por otras aduanas.</p>}
      {!m.propia && <p className="wa-ayuda">Nuestra marca no aparece en estos 30 días.</p>}
      <p className="wa-ayuda">* Entregado lejos de la frontera: sin FOB comparable.</p>

      {k.comprador ? (
        <>
          <h4>Este comprador · 9 semanas, todas las aduanas</h4>
          <p><strong>{nombreEmpresa(k.comprador.importador)}</strong> <span className="wa-ayuda">RUC {k.comprador.ruc} · {k.comprador.origen === 'cliente' ? 'del cliente' : 'del prospecto'}</span></p>
          {k.comprador.toneladas > 0 ? (
            <>
              <p>{t(k.comprador.toneladas)} t · última compra {ddmm(k.comprador.ultima_compra)} · nuestra parte {pct(k.comprador.propia_pct ?? 0)}</p>
              <table className="wa-mercado-tabla wa4-mercado-tabla">
                <colgroup><col /><col className="n-t" /><col className="n-f" /><col className="n-d" /></colgroup>
                <thead><tr><th>Exportador</th><th>t</th><th>FOB</th><th>Última</th></tr></thead>
                <tbody>
                  {k.comprador.exportadores.map((e) => (
                    <tr key={e.exportador} className={e.propia ? 'wa-mercado-propia' : undefined}>
                      <th scope="row" title={e.exportador}>{e.exportador}</th><td>{t(e.toneladas)}</td><td>{e.fob_t != null ? t(e.fob_t) : '*'}</td><td>{ddmm(e.ultima)}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
              {avisoAtipicas(k.comprador.atipicas) && <p className="wa-ayuda">{avisoAtipicas(k.comprador.atipicas)}</p>}
              {k.comprador.exportadores.some((e) => e.fob_t == null) && (
                <p className="wa-ayuda">* Sin FOB comparable con frontera (otra aduana o entregado lejos).</p>
              )}
            </>
          ) : <p className="wa-ayuda">No importó este producto en 9 semanas.</p>}
          <p><Link href={`/comercial/compradores/${k.comprador.ruc}?sub=${k.subpartida}`}>Ver su ficha de comprador</Link></p>
        </>
      ) : k.es_cliente ? (
        <p className="wa-ayuda">El cliente no tiene RUC en su ficha: anótelo en Catálogos → Clientes para ver qué importa.</p>
      ) : (
        <>
          <h4>Sin RUC: pida la razón social o el RUC</h4>
          {(k.sugeridos ?? []).length > 0 ? (
            <>
              <p className="wa-ayuda">Importadores con nombre parecido. Confirme solo si está seguro: nada se une solo.</p>
              <ul className="wa-mercado-sugeridos">
                {k.sugeridos!.map((s) => (
                  <li key={s.ruc}>
                    <span><strong>{nombreEmpresa(s.importador)}</strong> <span className="wa-ayuda">RUC {s.ruc} · {t(s.toneladas)} t · {ddmm(s.ultima)}</span></span>
                    <FormularioAccion accion={unirImportador.bind(null, conversacion, s.ruc)} boton="Es este importador" claseBoton="boton secundario"
                      confirmar={`Se anotará el RUC ${s.ruc} (${nombreEmpresa(s.importador)}) en el prospecto de esta conversación. ¿Es este importador?`}>
                      <span />
                    </FormularioAccion>
                  </li>
                ))}
              </ul>
            </>
          ) : <p className="wa-ayuda">No hay importadores con nombre parecido al del perfil.</p>}
        </>
      )}
    </div>
  );
}

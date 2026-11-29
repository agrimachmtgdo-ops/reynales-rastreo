import Link from 'next/link';
import { notFound } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { cargarTiempos } from '@/lib/tiemposEsperasServidor';
import { agrupar, esperasLargas, MEDIDAS, resumirTiempos, type GrupoTiempos } from '@/lib/tiemposEsperas';
import { formatoHoras, formatoPct, leerFiltros } from '@/lib/reportes';
import { formatoFecha } from '@/lib/pedidos';
import { formatoHora } from '@/lib/tipos';
import { MINIMO_REPRESENTATIVO } from '@/lib/metas';
import NavReportes from '@/componentes/NavReportes';
import BotonImprimir from '@/componentes/BotonImprimir';
import FiltrosAutomaticos from '@/componentes/FiltrosAutomaticos';
import Definicion from '@/componentes/Definicion';
import { consultarPermisos } from '@/lib/permisosServidor';

export const dynamic = 'force-dynamic';

function Cifra({ titulo, valor, detalle, definicion, alerta }: { titulo: string; valor: string; detalle?: string; definicion?: string; alerta?: boolean }) {
  return (
    <div className={alerta ? 'cifra cifra-alerta' : 'cifra'}>
      <span className="cifra-titulo">{titulo}{definicion && <> <Definicion texto={definicion} /></>}</span>
      <span className="cifra-valor">{valor}</span>
      {detalle && <span className="cifra-detalle">{detalle}</span>}
    </div>
  );
}

function TablaGrupos({ titulo, grupos, columnas, canales }: { titulo: string; grupos: GrupoTiempos[]; columnas: (typeof MEDIDAS)[number]['clave'][]; canales?: boolean }) {
  if (grupos.length === 0) return null;
  const nombre = (c: string) => MEDIDAS.find((m) => m.clave === c)!.nombre;
  return (
    <section className="tarjeta">
      <h2>{titulo}</h2>
      <p className="ayuda">Mediana y, entre paréntesis, el peor 10 %. Una celda vacía significa que no hay datos de ese paso.</p>
      <div className="tabla-desplazable">
        <table className="tabla-tarjetas">
          <thead><tr><th>{titulo.includes('cliente') ? 'Cliente' : titulo.includes('frontera') ? 'Paso' : 'Transportista'}</th><th>Camiones</th>{columnas.map((c) => <th key={c}>{nombre(c)}</th>)}{canales && <th>Canal (verde · amarillo · rojo)</th>}</tr></thead>
          <tbody>
            {grupos.map((g) => (
              <tr key={g.id}>
                <td data-etiqueta="Nombre"><strong>{g.nombre}</strong></td>
                <td data-etiqueta="Camiones">{g.camiones}</td>
                {columnas.map((c) => {
                  const e = g.medidas[c];
                  return (
                    <td key={c} data-etiqueta={nombre(c)}>
                      {e.n === 0 ? '—' : <>{formatoHoras(e.mediana)}{e.n > 1 && <span className="detalle"> ({formatoHoras(e.peor10)})</span>}</>}
                    </td>
                  );
                })}
                {canales && (
                  <td data-etiqueta="Canal">
                    {g.canales.verde + g.canales.amarillo + g.canales.rojo === 0 ? '—' : `${g.canales.verde} · ${g.canales.amarillo} · ${g.canales.rojo}`}
                  </td>
                )}
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </section>
  );
}

/** Tiempos y esperas: cuánto tarda cada paso, de la llegada a fábrica a la entrega. */
export default async function PaginaTiempos({ searchParams }: { searchParams: Promise<Record<string, string | string[] | undefined>> }) {
  const filtros = leerFiltros(await searchParams);
  const supabase = await crearClienteServidor();
  const [datos, { data: permisos }] = await Promise.all([cargarTiempos(filtros.desde, filtros.hasta), consultarPermisos(supabase)]);
  // Plan de la ola 2: lo usan logística y gerencia.
  if (permisos.soloClientesPropios) notFound();
  const r = resumirTiempos(datos.camiones);
  const largas = esperasLargas(datos.camiones);
  const m = r.medidas;

  return (
    <>
      <NavReportes activa="tiempos" esComercial={false} veCostos={permisos.veCostos} />
      <section className="tarjeta">
        <div className="titulo-reporte">
          <div>
            <h1 style={{ margin: 0 }}>Tiempos y esperas</h1>
            <p className="ayuda" style={{ margin: '4px 0 0' }}>
              Misiones que salieron de fábrica entre el {formatoFecha(filtros.desde)} y el {formatoFecha(filtros.hasta)}. Solo se registran las horas; no se calculan estadías.
            </p>
          </div>
          <div className="acciones-reporte no-imprimir"><BotonImprimir /></div>
        </div>
        <FiltrosAutomaticos className="filtros-reporte no-imprimir">
          <label>Desde<input type="date" name="desde" defaultValue={filtros.desde} /></label>
          <label>Hasta<input type="date" name="hasta" defaultValue={filtros.hasta} /></label>
          <div className="acciones-filtro"><button className="boton">Aplicar</button></div>
        </FiltrosAutomaticos>

        {datos.error ? <p className="mensaje-error">No se pudo armar el reporte: {datos.error}</p> : (
          <>
            <div className="cifras">
              <Cifra titulo="Espera en fábrica" valor={formatoHoras(m.esperaFabrica.mediana)} detalle={`mediana · peor 10 %: ${formatoHoras(m.esperaFabrica.peor10)} · ${m.esperaFabrica.n} camiones`}
                definicion="Desde que el camión llega a fábrica hasta que se aprueba su inspección y empieza la carga." />
              <Cifra titulo="Carga" valor={formatoHoras(m.carga.mediana)} detalle={`mediana · peor 10 %: ${formatoHoras(m.carga.peor10)}`}
                definicion="Desde el inicio de carga hasta que almacén cierra la carga con el precinto." />
              <Cifra titulo="Cierre → salida" valor={formatoHoras(m.despacho.mediana)} detalle={`mediana · peor 10 %: ${formatoHoras(m.despacho.peor10)}`}
                definicion="Desde el cierre de carga hasta que el camión sale de fábrica (documentos, balanza, despacho)." />
              <Cifra titulo="Frontera" valor={formatoHoras(m.frontera.mediana)} detalle={`mediana · peor 10 %: ${formatoHoras(m.frontera.peor10)} · ${m.frontera.n} cruces`}
                definicion="Desde que el camión llega al paso de frontera hasta que cruza." />
              <Cifra titulo="Hasta el levante" valor={formatoHoras(m.aduana.mediana)} detalle={`mediana · peor 10 %: ${formatoHoras(m.aduana.peor10)} · ${m.aduana.n} con levante`}
                definicion="Desde que el camión llega al paso de frontera hasta el levante de aduana que anota logística." />
              <Cifra titulo="Viaje hasta destino" valor={formatoHoras(m.viaje.mediana)} detalle={`mediana · peor 10 %: ${formatoHoras(m.viaje.peor10)}`}
                definicion="Desde la salida del camión que lleva la carga al cliente hasta su llegada a 2 km del destino." />
              <Cifra titulo="Espera en destino" valor={formatoHoras(m.esperaDestino.mediana)} detalle={`mediana · peor 10 %: ${formatoHoras(m.esperaDestino.peor10)} · ${m.esperaDestino.n} entregas`}
                definicion="Desde la llegada a 2 km del destino hasta que se marca la entrega: incluye la espera y la descarga en el cliente." />
              <Cifra titulo="Llegadas detectadas" valor={r.entregados ? formatoPct(r.conLlegada / r.entregados) : '—'} detalle={`${r.conLlegada} de ${r.entregados} entregas con llegada a destino`}
                alerta={r.entregados > 0 && r.conLlegada < r.entregados}
                definicion="Entregas cuyo camión registró su llegada a 2 km del destino (automática por ubicación o anotada por logística). Sin llegada no se puede medir la espera en destino." />
              <Cifra titulo="Llegadas a fábrica anotadas" valor={r.deFabrica ? formatoPct((r.deFabrica - r.sinLlegadaFabrica) / r.deFabrica) : '—'} detalle={`${r.deFabrica - r.sinLlegadaFabrica} de ${r.deFabrica} salidas`}
                alerta={r.sinLlegadaFabrica > 0} definicion="Camiones que salieron de fábrica con su llegada anotada en el programa. Sin llegada no se puede medir la espera en fábrica." />
            </div>
            {!datos.migracion && <p className="clave-aviso">La llegada automática a destino todavía no está activa en la base: falta aplicar la migración de esta entrega.</p>}
            {r.camiones > 0 && r.camiones < MINIMO_REPRESENTATIVO && (
              <p className="clave-aviso">Pocos datos todavía ({r.camiones} camiones): las medianas pueden cambiar mucho con cada viaje.</p>
            )}
          </>
        )}
      </section>

      {!datos.error && r.camiones === 0 && <section className="tarjeta"><p>No hay camiones que hayan salido de fábrica en este período.</p></section>}
      {!datos.error && r.camiones > 0 && (
        <>
          <TablaGrupos titulo="Por transportista" grupos={agrupar(datos.camiones, 'transportista')} columnas={['esperaFabrica', 'carga', 'frontera', 'aduana', 'viaje', 'esperaDestino']} />
          <TablaGrupos titulo="Por paso de frontera" grupos={agrupar(datos.camiones, 'frontera')} columnas={['frontera', 'aduana']} canales />
          <TablaGrupos titulo="Por cliente (espera en destino)" grupos={agrupar(datos.camiones, 'cliente')} columnas={['viaje', 'esperaDestino']} />
          {largas.length > 0 && (
            <section className="tarjeta">
              <h2>Esperas más largas</h2>
              <div className="tabla-desplazable">
                <table className="tabla-tarjetas">
                  <thead><tr><th>Dónde</th><th>Horas</th><th>Misión</th><th>Camión</th><th>Desde</th></tr></thead>
                  <tbody>
                    {largas.map((l, i) => (
                      <tr key={i}>
                        <td data-etiqueta="Dónde">{l.donde === 'fábrica' ? 'Fábrica' : `Destino (${l.camion.cliente})`}</td>
                        <td data-etiqueta="Horas"><strong>{formatoHoras(l.horas)}</strong></td>
                        <td data-etiqueta="Misión"><Link href={`/misiones/${l.camion.mision_id}`}>{l.camion.mision}</Link></td>
                        <td data-etiqueta="Camión">{l.camion.placa}<div className="detalle">{l.camion.transportista}</div></td>
                        <td data-etiqueta="Desde">{formatoHora(l.donde === 'fábrica' ? l.camion.llegada_fabrica : l.camion.llegada_destino)}</td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            </section>
          )}
        </>
      )}
    </>
  );
}

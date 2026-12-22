import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { crearClienteServidor, hayLecturasFallidas } from '@/lib/supabase/server';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { CLASES_FIRMA, leerYo, num } from '@/lib/erp';
import { ComoFunciona, Encabezado, FaltaMigracion, Resultado, SinAcceso } from '../Pestanas';
import { Chip, Decidir } from '../Controles';

export const dynamic = 'force-dynamic';

type Pendiente = { clase: string; id: string; numero: number | string; tercero: string; descripcion: string; moneda: 'BOB' | 'USD'; monto: number; registrado_por: string | null; registrado_en: string; nivel: string; puedo_aprobar: boolean };

const ENLACE: Record<string, string> = {
  soya_precio: '/erp/soya', soya_ajuste: '/erp/soya', compra: '/erp/compras', flete: '/erp/fletes', estiba: '/erp/estiba', pago: '/erp/pagos',
  venta: '/erp/ventas', cobro: '/erp/cobros', nota_credito: '/erp/cobros',
  saldo_inicial: '/erp/cuentas', cambio: '/erp/cuentas', rendicion: '/erp/caja-chica', arqueo: '/erp/caja-chica',
  ajuste_cierre: '/erp/cierre', cxc_inicial: '/erp/cobros', nota_venta: '/erp/ventas-locales', devolucion_vl: '/erp/ventas-locales',
};

/** Avisos que no se aprueban aquí: llevan a su pantalla (20280329000100). */
const AVISOS: Record<string, { enlace: (id: string) => string; boton: string }> = {
  compra_parcial: { enlace: (id) => `/erp/compras/${id}`, boton: 'Revisar' },
  conciliacion: { enlace: () => '/erp/conciliacion?vista=por_firmar', boton: 'Revisar y firmar' },
  conciliacion_devuelta: { enlace: (id) => `/erp/conciliacion?id=${id}`, boton: 'Corregir' },
};

/** ERP › Por aprobar: todo lo que espera firma, primero lo que le toca a quien mira. */
export default async function PaginaFirmas({ searchParams }: { searchParams: Promise<{ ok?: string; error?: string }> }) {
  const { ok, error } = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: yoCrudo, error: eYo } = await supabase.rpc('erp_yo');
  if (eYo) return <><AvisoLectura /><FaltaMigracion error={eYo} titulo="Por aprobar" /></>;
  const yo = leerYo(yoCrudo);
  if (!yo.acceso) return <><AvisoLectura /><SinAcceso titulo="Por aprobar" /></>;
  // Fase 2 (ventas, cobros y notas de crédito): si su migración aún no está, la bandeja muestra solo lo de la fase 1.
  // Fase 3 (caja y bancos): saldos iniciales, cambios de dólares, rendiciones de caja chica y arqueos. Los pagos se firman
  // en la propuesta semanal, salvo los urgentes.
  // Fase 4: ajustes de cierre (corrigen un mes cerrado) y aviso de posibles duplicados. Sin su migración no aparecen.
  const [{ data }, { data: ventas }, { data: caja }, { data: f3, error: eF3 }, { data: cierre }, { data: dups }] = await Promise.all([
    supabase.rpc('erp_pendientes'), supabase.rpc('erp_pendientes_ventas'), supabase.rpc('erp_pendientes_caja'), supabase.rpc('erp_pagos_fase3'),
    supabase.rpc('erp_pendientes_cierre'), supabase.rpc('erp_posibles_duplicados'),
  ]);
  // Venta local (VL1): notas con descuento mayor al permitido o crédito fuera del límite, y devoluciones. Sin su migración no aparecen.
  const { data: vl } = await supabase.rpc('vl_por_aprobar');
  const ventaLocal: Pendiente[] = ((vl ?? []) as { clase: string; id: string; codigo: string; cliente: string; detalle: string; monto: number;
    registrado_por: string | null; registrado_en: string; puedo_aprobar: boolean }[]).map((x) => ({
    clase: x.clase === 'nota' ? 'nota_venta' : 'devolucion_vl', id: x.id, numero: x.codigo, tercero: x.cliente,
    descripcion: x.detalle, moneda: 'BOB', monto: x.monto, registrado_por: x.registrado_por, registrado_en: x.registrado_en,
    nivel: 'Gerencia', puedo_aprobar: x.puedo_aprobar,
  }));
  const parecidos = new Map(((dups ?? []) as { clase: string; id: string; parecido: string }[]).map((d) => [`${d.clase}-${d.id}`, d.parecido]));
  const firmables = new Set(((f3 ?? []) as { id: string; firmable: boolean }[]).filter((x) => x.firmable).map((x) => x.id));
  const filas = [...((data ?? []) as Pendiente[]), ...((ventas ?? []) as Pendiente[]), ...((caja ?? []) as Pendiente[]), ...((cierre ?? []) as Pendiente[]), ...ventaLocal]
    .sort((a, b) => Number(b.puedo_aprobar) - Number(a.puedo_aprobar) || a.registrado_en.localeCompare(b.registrado_en));
  const incompleta = hayLecturasFallidas();
  const nada = incompleta ? 'No se pudo comprobar todo lo que espera firma.' : 'Nada espera su firma.';
  const mias = filas.filter((f) => f.puedo_aprobar).length;

  const ajenas = filas.length - mias;

  return (
    <>
      <AvisoLectura />
      <Encabezado titulo="Por aprobar"
        ayuda={mias > 0 ? `${mias} ${mias === 1 ? 'espera' : 'esperan'} su firma${ajenas > 0 ? `; ${ajenas} ${ajenas === 1 ? 'espera' : 'esperan'} la de otra persona` : ''}.` : nada} />
      <ComoFunciona>
        <p>Nadie aprueba lo que registró. Hasta Bs 20.000 aprueba el Jefe administrativo financiero; desde Bs 20.000, el Gerente General. Lo que registra el Gerente General lo aprueba el Jefe administrativo financiero.</p>
        <p>«Posible duplicado» marca lo que tiene el mismo tercero, monto y número que otro registro: revíselo antes de aprobar. Un ajuste de cierre corrige un mes ya cerrado y lo aprueba el Gerente General.</p>
        <p>Una compra que llegó incompleta avisa a la contadora: espere lo que falta o cierre el saldo en el detalle de la compra. Las conciliaciones cerradas esperan la firma del Gerente General; si las devuelve, la contadora ve el motivo.</p>
        <p>Un cobro se confirma cuando el dinero llegó a la cuenta; un cheque, cuando se acreditó. Los pagos se firman en la propuesta semanal, salvo los urgentes. Al rechazar se pide el motivo, que verá quien lo registró.</p>
      </ComoFunciona>
      <Resultado ok={ok} error={error} />
      <section className="erp-tarjeta erp-tarjeta-tabla">
        {filas.length === 0 ? <p className="erp-vacio">{nada}</p> : (
          <div className="erp-tabla-envoltura">
            <table className="erp-tabla">
              <thead><tr><th>Qué</th><th>Tercero</th><th>Detalle</th><th className="num">Monto</th><th>Registró</th><th>Aprueba</th><th className="num"><span className="sr-only">Decidir</span></th></tr></thead>
              <tbody>
                {filas.map((f) => {
                  const que = `${CLASES_FIRMA[f.clase] ?? f.clase}${f.numero ? ` ${f.numero}` : ''}`;
                  const parecido = parecidos.get(`${f.clase}-${f.id}`);
                  return (
                    <tr key={`${f.clase}-${f.id}`}>
                      <td><Link href={AVISOS[f.clase]?.enlace(f.id) ?? ENLACE[f.clase] ?? '/erp'}><strong>{que}</strong></Link></td>
                      <td>{f.tercero}</td>
                      <td>{f.descripcion}{parecido ? <span className="erp-secundario"><Chip tono="error">Posible duplicado</Chip> Se parece a {parecido}</span> : null}</td>
                      <td className="num"><strong>{monto(num(f.monto), f.moneda)}</strong></td>
                      <td>{f.registrado_por ?? '—'}<span className="erp-secundario">{fechaCorta(f.registrado_en)}</span></td>
                      <td>{f.puedo_aprobar ? <Chip tono="espera">Usted · {f.nivel}</Chip> : <Chip>{f.nivel}</Chip>}</td>
                      <td>
                        <div className="erp-acciones-fila">
                          {f.puedo_aprobar && AVISOS[f.clase]
                            ? <Link href={AVISOS[f.clase]!.enlace(f.id)} className="boton boton-chico erp-boton-link">{AVISOS[f.clase]!.boton}</Link>
                            : f.puedo_aprobar && f.clase === 'pago' && !eF3 && !firmables.has(f.id)
                            ? <Link href="/erp/propuestas" className="ayuda">Se firma en la propuesta</Link>
                            : f.puedo_aprobar && f.clase === 'rendicion'
                            ? <Link href="/erp/caja-chica" className="boton boton-chico erp-boton-link">Revisar y reponer</Link>
                            : f.puedo_aprobar
                            ? <Decidir clase={f.clase} id={f.id} volver="/erp/firmas" textoAprobar={f.clase === 'cobro' ? 'Confirmar' : undefined} que={que.toLowerCase()} />
                            : <span className="ayuda">No le corresponde</span>}
                        </div>
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        )}
      </section>
    </>
  );
}

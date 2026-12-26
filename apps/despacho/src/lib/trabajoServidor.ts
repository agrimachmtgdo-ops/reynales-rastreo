import 'server-only';
import type { crearClienteServidor } from '@/lib/supabase/server';
import { CAMPOS_ALARMA, type Alarma } from '@/lib/alarmas';
import { enlaceAprobacion, leerAprobaciones } from '@/lib/aprobacionesServidor';
import { leerCarteraProveedores } from '@/lib/carterasServidor';
import type { FacturaAbierta } from '@/lib/carteras';
import { CLASES_FIRMA, kilos, num } from '@/lib/erp';
import { veFinanzasErp } from '@/lib/menu';
import type { Permisos } from '@/lib/perfiles';
import { pendientesHisExt, type TurnoPorDeclarar } from '@/lib/hisExtPendientes';
import { completas } from '@/lib/paginar';
import { COLUMNAS_TAREA, type Tarea } from '@/lib/tareas';
import { monto } from '@/lib/tesoreria';
import { HORIZONTE_PENDIENTES, deAlarma, diaLaPaz, ordenarTrabajo, responsable, sumarDias, type Pendiente } from '@/lib/trabajo';

type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;

/** Lee los pendientes que la base deja ver a este usuario. Cada fuente que falla se nombra en «sinLeer»; las demás se muestran. */
/**
 * `panel`: la lectura del Panel gerencial. No escribe nada al abrir (las alarmas igual se revisan solas cada minuto), no corta la lista y nombra dos avisos con
 * más precisión. Sin él, la bandeja de Pendientes queda exactamente como estaba. `dias` es hasta dónde mira los vencimientos.
 */
export async function leerTrabajo(supabase: Cliente, p: Permisos, hoy: string, { panel = false, dias = HORIZONTE_PENDIENTES }: { panel?: boolean; dias?: number } = {}): Promise<{ lista: Pendiente[]; sinLeer: string[] }> {
  const sinLeer: string[] = [];
  const { data: sesion } = await supabase.auth.getUser();
  const yo = sesion.user?.id ?? null;
  const finanzas = veFinanzasErp(p) && !p.modulosApagados.includes('erp');
  const comercial = p.perfiles.includes('comercial');
  // Las alarmas nacen y se cierran solas; al abrir se refrescan igual que en el centro de alarmas.
  if (p.vePendientes && !panel) await supabase.rpc('alarmas_refrescar');

  const alarmas = async (): Promise<Pendiente[]> => {
    const abiertas = () => supabase.from('alarmas').select(CAMPOS_ALARMA).in('estado', ['abierta', 'en_atencion']).order('desde').order('id');
    const { data, error } = panel ? await completas((x, y) => abiertas().range(x, y)) : await abiertas().limit(500);
    if (error) sinLeer.push('las alarmas');
    return ((data ?? []) as Alarma[]).map((a) => deAlarma(a, yo));
  };
  const tareas = async (): Promise<Pendiente[]> => {
    if (!comercial || !yo) return [];
    const { data, error } = await supabase.from('tareas_comerciales').select(COLUMNAS_TAREA).eq('responsable_id', yo).eq('estado', 'pendiente')
      .lt('vence_en', `${sumarDias(hoy, dias + 1)}T04:00:00Z`).order('vence_en').limit(panel ? 1000 : 100);
    if (error) sinLeer.push('las tareas');
    return ((data ?? []) as Tarea[]).map((t) => {
      const plazo = diaLaPaz(t.vence_en);
      const vencido = Date.parse(t.vence_en) < Date.now();
      return { clave: `tarea-${t.id}`, titulo: t.titulo, detalle: t.detalle, modulo: 'Comercial y Ventas', responsable: 'Usted', porDesignar: false, plazo, vencido,
        prioridad: vencido ? 'alta' : plazo === hoy ? 'media' : 'baja', accion: 'Abrir tarea', enlace: '/comercial/tareas', mio: true };
    });
  };
  const firmas = async (): Promise<Pendiente[]> => {
    if (!finanzas) return [];
    return (await leerAprobaciones(supabase)).map((a) => ({
      clave: `firma-${a.clase}-${a.id}`, titulo: `${CLASES_FIRMA[a.clase] ?? a.clase}${a.numero ? ` ${a.numero}` : ''} espera firma`,
      detalle: [a.tercero, num(a.monto) > 0 ? monto(num(a.monto), a.moneda) : null].filter(Boolean).join(' · '), modulo: 'Finanzas',
      responsable: a.puedo_aprobar ? 'Usted' : a.nivel, porDesignar: false, plazo: null, vencido: false, prioridad: a.puedo_aprobar ? 'alta' : 'media',
      accion: a.puedo_aprobar ? 'Revisar y firmar' : 'Ver', enlace: a.puedo_aprobar ? '/erp/firmas' : enlaceAprobacion(a), mio: a.puedo_aprobar, paraGerencia: a.puedo_aprobar || /gerencia/i.test(a.nivel ?? ''),
    }));
  };
  /** Facturas y compras que vencieron o vencen en 7 días, y lo que falta para que la deuda exista. */
  const vencimientos = async (): Promise<Pendiente[]> => {
    if (!finanzas) return [];
    const [facturas, porFacturar, prov] = await Promise.all([
      supabase.rpc('erp_facturas_lista', { p_tercero: null, p_abiertas: true }), supabase.rpc('erp_camiones_por_facturar'), leerCarteraProveedores(supabase, hoy),
    ]);
    if (facturas.error) sinLeer.push('las facturas por cobrar');
    const limite = sumarDias(hoy, dias);
    const cobrar: Pendiente[] = ((facturas.data ?? []) as (FacturaAbierta & { id: string; numero: string })[])
      .filter((f) => num(f.saldo) > 0 && f.vence && f.vence <= limite && f.estado !== 'anulada').map((f) => ({
        clave: `cobrar-${f.id}`, titulo: `Factura ${f.numero} por cobrar`, detalle: `${f.cliente} · ${monto(num(f.saldo), f.moneda)}`, modulo: 'Finanzas',
        ...responsable('Administración financiera'), plazo: f.vence, vencido: f.vence! < hoy, prioridad: f.vence! < hoy ? 'alta' : 'media', accion: 'Ver cliente', enlace: `/erp/cobros?cliente=${f.tercero_id}`, mio: false,
      }));
    const pagar: Pendiente[] = prov.documentos.filter((d) => d.saldo > 0 && d.vence && d.vence <= limite).map((d) => ({
      clave: `pagar-${d.id}`, titulo: `${d.titulo} por pagar`, detalle: `${prov.filas.find((f) => f.tercero_id === d.tercero_id)?.nombre ?? 'Proveedor'} · ${monto(d.saldo, d.moneda)}`, modulo: 'Finanzas',
      ...responsable('Administración financiera'), plazo: d.vence, vencido: d.vence! < hoy, prioridad: d.vence! < hoy ? 'alta' : 'media', accion: 'Ver proveedor', enlace: `/erp/proveedores/${d.tercero_id}`, mio: false,
    }));
    const kg = prov.saldos.reduce((a, s) => a + num(s.soya_kg_sin_precio), 0);
    const lotes = prov.saldos.reduce((a, s) => a + num(s.soya_lotes_sin_precio), 0);
    const camiones = ((porFacturar.data ?? []) as unknown[]).length;
    return [
      ...cobrar, ...pagar,
      ...(lotes > 0 ? [{ clave: 'soya-sin-precio', titulo: `${lotes} ${lotes === 1 ? 'lote' : 'lotes'} de soya sin precio`, detalle: kilos(kg), modulo: 'Compras y Acopio', ...responsable('Compras'),
        plazo: null, vencido: false, prioridad: 'media' as const, accion: 'Ver lotes', enlace: '/erp/soya', mio: false }] : []),
      ...(camiones > 0 ? [{ clave: 'por-facturar', titulo: `${camiones} ${camiones === 1 ? 'camión' : 'camiones'} ${panel ? 'sin factura registrada' : 'sin factura'}`, detalle: null, modulo: 'Comercial y Ventas', ...responsable('Comercial'),
        plazo: null, vencido: false, prioridad: 'media' as const, accion: 'Facturar', enlace: '/erp/cobros/por-facturar', mio: false }] : []),
    ];
  };
  /** Turnos de harina con HIS-EXT por declarar: quién responde, de qué día y hasta cuánto. */
  const hisExt = async (): Promise<Pendiente[]> => {
    if (!p.operaPlanta && !p.veBalance) return [];
    const { data, error } = await supabase.rpc('his_ext_por_declarar');
    if (error) { sinLeer.push('las declaraciones de HIS-EXT'); return []; }
    return pendientesHisExt((data ?? []) as TurnoPorDeclarar[], panel ? hoy : undefined);
  };
  const partes = await Promise.all([alarmas(), tareas(), firmas(), vencimientos(), hisExt()]);
  return { lista: ordenarTrabajo(partes.flat()), sinLeer };
}

/** Panel gerencial · reglas de riesgo de todas las áreas (PG-04). Cada una dice su umbral, su horizonte y de dónde sale. */
import { fechaBo } from '../fechas.ts';
import { resumenSilos } from '../existenciasSilos.ts';
import type { ResumenLinea } from '../resumenProduccion.ts';
import type { Pendiente } from '../trabajo.ts';
import { riesgoDeAvisos, type Riesgo } from './decisiones.ts';
import { liquidez, type DatosFinanzas } from './finanzas.ts';
import { indicadorCobertura, saldosOcultos, type DatosInventario } from './inventario.ts';
import { cifra } from './modelo.ts';
import type { Periodo } from './periodo.ts';

export interface DatosRiesgos { pendientes: Pendiente[]; pendientesLeidos: boolean; inventario: DatosInventario; lineas: ResumenLinea[] | null; planPct: number | null; /** El plan no se pudo leer. */ sinPlan?: boolean; finanzas: DatosFinanzas; periodo: Periodo }

export function riesgos(d: DatosRiesgos): Riesgo[] {
  const r: Riesgo[] = [], o = saldosOcultos(d.inventario), leido = d.pendientesLeidos;
  const silo = { id: 'silos-llenos', area: 'Producción', umbral: 'Menos de 3 días de producción libres', responsable: 'Producción', fuente: 'Silos y turnos', accion: 'Envasar o detener el llenado', enlace: '/produccion/silos/existencias', resolucion: 'Con el conteo físico de los silos' };
  const harina = d.lineas?.find((l) => l.estimado && Number(l.produccion_kg) > 0);
  if (o || !harina) r.push({ ...silo, nivel: 'sin_dato', hecho: o ? o.nota : !d.lineas ? 'No se pudo leer la producción.' : 'No hay producción de harina en el período.', proyeccion: 'Información insuficiente', horizonte: '3 días' });
  else {
    const s = resumenSilos(d.inventario.silos!.silos!, d.inventario.silos!.calculado_en), dias = harina.dias.filter((x) => Number(x.llenado_kg) > 0).length, ritmo = dias ? Number(harina.produccion_kg) / dias : 0;
    const libre = s.capacidad_kg - s.registrada_kg, quedan = ritmo > 0 ? libre / ritmo : null;
    if (!s.capacidad_kg || quedan === null) r.push({ ...silo, nivel: 'sin_dato', hecho: 'Falta la capacidad de los silos o el ritmo de producción.', proyeccion: 'Información insuficiente', horizonte: '3 días' });
    else r.push({ ...silo, nivel: s.por_ubicar_kg > 0 || quedan < 1 ? 'alto' : quedan < 3 ? 'medio' : 'sin_casos', horizonte: '3 días',
      hecho: s.por_ubicar_kg > 0 ? `En libros hay ${cifra(s.por_ubicar_kg, 'kg')} que no caben en su silo.` : `Quedan ${cifra(Math.max(0, libre), 'kg')} libres en libros.`,
      proyeccion: libre <= 0 ? 'En libros ya no queda espacio.' : quedan < 1 ? `Al ritmo de ${cifra(ritmo, 'kg')} por día trabajado, no alcanza para un día más.` : `Al ritmo de ${cifra(ritmo, 'kg')} por día trabajado, espacio para ${cifra(Math.floor(quedan), 'días')}.` });
  }
  r.push({ id: 'plan', area: 'Producción', umbral: 'Menos de 80 % del plan', responsable: 'Producción', fuente: 'Plan aprobado y turnos', accion: 'Revisar el cumplimiento', enlace: '/produccion/cumplimiento', resolucion: 'Al recuperar el plan o cambiarlo con motivo', horizonte: 'Período elegido',
    nivel: d.planPct === null ? 'sin_dato' : d.planPct < 80 ? 'alto' : d.planPct < 95 ? 'medio' : 'sin_casos', hecho: d.sinPlan ? 'No se pudo leer el plan.' : d.planPct === null ? 'No hay días cerrados con plan aprobado.' : `Se cumplió ${cifra(d.planPct, '%')} del plan.`, proyeccion: d.planPct === null ? 'Información insuficiente' : d.planPct < 95 ? 'Si el ritmo sigue, el plan no se alcanza.' : 'Nada que proyectar' });
  const cob = indicadorCobertura(d.inventario);
  r.push({ id: 'sin-comprobar', area: 'Inventarios', umbral: 'Menos de 60 % contado en 7 días', responsable: 'Producción y Almacén', fuente: 'Confiabilidad de inventarios', accion: 'Hacer el conteo físico', enlace: '/produccion/confiabilidad', resolucion: 'Con el conteo cerrado y sus diferencias aprobadas', horizonte: 'Ahora',
    nivel: cob.valor === null ? 'sin_dato' : cob.valor < 60 ? 'alto' : cob.valor < 95 ? 'medio' : 'sin_casos', hecho: cob.valor === null ? cob.nota! : `${cifra(cob.valor, '%')} de las existencias está comprobado.`, proyeccion: cob.valor === null ? 'Información insuficiente' : cob.valor < 95 ? 'Los saldos y lo disponible pueden no ser reales.' : 'Nada que proyectar' });
  const ms = o ? null : d.inventario.materias, corta = ms?.filter((m) => m.faltaDesde).sort((a, b) => a.faltaDesde!.localeCompare(b.faltaDesde!)) ?? [], tarde = ms?.flatMap((m) => m.atrasados) ?? [];
  const sinPlan = !!ms && ms.every((m) => m.consumo14Kg <= 0);
  r.push({ id: 'materia-prima', area: 'Compras', umbral: 'Falta dentro de 14 días', responsable: 'Compras, por designar', fuente: 'Plan de producción', accion: 'Programar un arribo', enlace: '/produccion', resolucion: 'Con un arribo programado que cubra la falta', horizonte: '14 días',
    nivel: !ms || sinPlan ? 'sin_dato' : corta.length ? 'alto' : tarde.length ? 'medio' : 'sin_casos', hecho: !ms ? (o?.nota ?? 'No se pudo leer el plan.') : tarde.length ? `${tarde.length} ${tarde.length === 1 ? 'arribo atrasado' : 'arribos atrasados'}.` : ms.length ? `${ms.length} ${ms.length === 1 ? 'materia prima' : 'materias primas'} en el plan.` : 'El plan no tiene materias primas asignadas.',
    proyeccion: !ms || sinPlan ? 'Información insuficiente' : corta.length ? corta.map((m) => `${m.nombre}: falta desde el ${fechaBo(m.faltaDesde)}`).join('. ') : 'Alcanza para el plan' });
  const f = d.finanzas;
  if (f.acceso) {
    const s = f.soyaSinPrecio;
    r.push({ id: 'soya-sin-precio', area: 'Compras', umbral: 'Un lote sin precio', responsable: 'Compras, por designar', fuente: 'Soya por lote', accion: 'Registrar el precio', enlace: '/erp/soya', resolucion: 'Con el precio aprobado de cada lote', horizonte: 'Ahora', nivel: !s ? 'sin_dato' : s.lotes ? 'alto' : 'sin_casos',
      hecho: !s ? 'No se pudo leer.' : s.lotes ? `${s.lotes} ${s.lotes === 1 ? 'lote' : 'lotes'} de soya sin precio, pendientes de valorización${s.kg === null ? '' : ` (${cifra(s.kg, 'kg')})`}.` : 'Todos los lotes tienen precio.', proyeccion: s?.lotes ? 'La deuda y el costo están incompletos: no valen cero.' : s ? 'Nada que proyectar' : 'Información insuficiente' });
    const h = f.prevision ? (['BOB', 'USD'] as const).flatMap((m) => liquidez(f.prevision!, m).map((x) => ({ ...x, m }))) : [], baja = h.find((x) => x.final < 0), parcial = !!f.prevision && f.prevision.sin_apertura > 0;
    r.push({ id: 'liquidez', area: 'Finanzas', umbral: 'Saldo proyectado bajo cero', responsable: 'Administración financiera', fuente: 'Previsión de efectivo', accion: 'Ver la previsión', enlace: '/erp/prevision', resolucion: 'Con cobros o pagos reprogramados', horizonte: '30 días', nivel: !f.prevision ? 'sin_dato' : baja ? 'alto' : parcial ? 'sin_dato' : 'sin_casos',
      hecho: !f.prevision ? 'No se pudo leer.' : parcial ? `${f.prevision.sin_apertura} ${f.prevision.sin_apertura === 1 ? 'cuenta' : 'cuentas'} sin saldo inicial aprobado.` : 'Las cuentas tienen su saldo inicial.', proyeccion: baja ? `Queda en ${cifra(baja.final, baja.m)} al ${fechaBo(baja.hasta)}.` : parcial || !f.prevision ? 'Información insuficiente' : 'No baja de cero' });
  }
  const av = (x: Omit<Parameters<typeof riesgoDeAvisos>[1], 'leido'>) => r.push(riesgoDeAvisos(d.pendientes, { ...x, leido }));
  av({ id: 'calidad', area: 'Calidad', tipos: ['lote_sin_liberar', 'recepcion_fuera_norma', 'recepcion_rechazada', 'liberado_sin_inspeccion'], uno: 'aviso de Calidad abierto', nombre: 'avisos de Calidad abiertos', proyeccion: 'Ese producto no se puede vender hasta decidirlo.', umbral: '24 horas sin liberar', responsable: 'Calidad, por designar', enlace: '/inicio?vista=pendientes&m=Calidad+y+Almacenes', resolucion: 'Con la decisión de Calidad registrada' });
  av({ id: 'pedidos', area: 'Comercial', tipos: ['pedido_en_riesgo'], uno: 'pedido en riesgo', nombre: 'pedidos en riesgo', proyeccion: 'La entrega puede no llegar en su fecha.', umbral: 'Fecha cercana sin camión o sin producto', responsable: 'Comercial', enlace: '/pedidos', resolucion: 'Con el envío programado y su producto asignado' });
  av({ id: 'consultas', area: 'Comercial', tipos: ['whatsapp_escalada', 'recuperacion_comercial'], uno: 'consulta u oportunidad sin atender', nombre: 'consultas u oportunidades sin atender', proyeccion: 'El cliente puede comprar en otra parte.', umbral: '30 minutos laborales sin respuesta', responsable: 'Comercial', enlace: '/comercial/atencion', resolucion: 'Con la respuesta o el cierre de la oportunidad' });
  av({ id: 'camiones', area: 'Logística', tipos: ['sin_contacto', 'seguimiento_escalado', 'emergencia_chofer', 'bloqueo_largo'], uno: 'aviso de camión sin noticias', nombre: 'avisos de camiones sin noticias', proyeccion: 'No se puede confirmar la llegada.', umbral: 'Sin contacto fuera del tiempo previsto', responsable: 'Despacho', enlace: '/', resolucion: 'Con el camión ubicado o su entrega registrada' });
  av({ id: 'mantenimiento', area: 'Mantenimiento', tipos: ['falla_motor', 'mantenimiento_vencido', 'mantenimiento_proximo'], uno: 'aviso de mantenimiento abierto', nombre: 'avisos de mantenimiento abiertos', proyeccion: 'Aumenta la posibilidad de una parada.', umbral: 'Mantenimiento vencido o falta 10 %', responsable: 'Producción', enlace: '/pendientes?v=abiertas&area=produccion', resolucion: 'Con el mantenimiento registrado' });
  av({ id: 'cobros', area: 'Finanzas', tipos: ['cxc_anticipado_sin_pago', 'cxc_sin_fecha', 'cxc_vence_pronto'], uno: 'cobro sin respaldo o sin fecha', nombre: 'cobros sin respaldo o sin fecha', proyeccion: 'Ese dinero puede no entrar cuando se espera.', umbral: 'Anticipado sin pago o cuota sin fecha', responsable: 'Administración financiera', enlace: '/erp/cobros', resolucion: 'Con el pago confirmado o la fecha acordada' });
  return r;
}

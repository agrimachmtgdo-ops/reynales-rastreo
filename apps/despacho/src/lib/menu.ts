/**
 * Menú del ERP por módulos (F1, arquitectura aprobada como base de diseño el 2026-12-22; diseño Subframe «F1 · 01 a 12»).
 * Diez módulos: Inicio, Comercial y Ventas, Planificación, Compras y Acopio, Planta y Producción, Calidad, Almacenes,
 * Logística, Despacho y Rastreo, Finanzas e Informes y Administración.
 *
 * Reglas:
 * - Cada entrada se muestra según el perfil, el cargo del ERP y los módulos encendidos en la planta. No amplía permisos:
 *   ocultar o mostrar un enlace NO es seguridad; cada página y la base siguen protegiendo los datos.
 * - Las rutas no cambian. Las pantallas que salen del primer nivel quedan como secciones («sub») de su entrada y en Ctrl K.
 * - Reversión: NEXT_PUBLIC_MENU_ANTERIOR=1 devuelve el menú anterior (lib/menuAnterior.ts), sin tocar datos.
 */
import { veAcopio, veCuentasAcopio, veLiquidacionAcopio, type Modulo, type Perfil, type Permisos } from './perfiles.ts';
import * as anterior from './menuAnterior.ts';
import { apruebaErp, coincide, despachoErp, registraTercerosCliente, tiene, todo, veFinanzasErp, veVentaLocal, type Enlace, type Grupo, type SubEnlace } from './menuAnterior.ts';
import { veSimulacionSilos } from './rebalse.ts';

export type { Enlace, Grupo, NombreIcono, Resultado, SubEnlace } from './menuAnterior.ts';
export { agregarReciente, buscarEnlaces, esNuevo, mismoEnlace, normalizar, registraTercerosCliente, veFinanzasErp, veVentaLocal } from './menuAnterior.ts';

/** Con la variable en 1 el panel usa el menú anterior (mecanismo de reversión de F1). */
export const MENU_ANTERIOR = process.env.NEXT_PUBLIC_MENU_ANTERIOR === '1';

/** Panel gerencial en el Inicio. Apagado por defecto: sin la variable en 1 el menú y la entrada son los de siempre (y esa es la reversión). */
const PANEL_GERENCIAL = process.env.NEXT_PUBLIC_PANEL_GERENCIAL === '1';

type Ver = (p: Permisos) => boolean;
type DefSub = SubEnlace & { ver: Ver; modulo?: Modulo };
type Def = Omit<Enlace, 'sub'> & {
  /** Quién ve la pantalla principal de la entrada. Si no la ve, la entrada abre su primera sección visible. */
  ver: Ver; modulo?: Modulo; sub?: DefSub[];
  /** Nombre de la entrada cuando solo se ve esa sección (p. ej. «Cuentas de productores» en la planta sin ERP). */
  textoSi?: Record<string, string>;
};
type DefGrupo = { titulo: string; icono: Enlace['icono']; aparte?: boolean; enlaces: Def[] };

const comercial: Ver = (p) => p.vePrecios;
const operaDespacho: Ver = (p) => todo(p) || tiene(p, 'logistica');
const siempre: Ver = () => true;
/** Almacenes: Producción, Almacén, Gerencia y el administrador. */
const deAlmacen: Ver = (p) => todo(p) || tiene(p, 'produccion', 'almacen');
/** Calidad: quienes registran lotes y controles, también Logística. Es el mismo acceso de accesoPantallas. */
const deCalidad: Ver = (p) => deAlmacen(p) || tiene(p, 'logistica');
/** Gestión documental: quien vende, quien lleva la contabilidad y la Gerencia. Almacén tiene su propia entrada, sin facturas. */
const todosLosExpedientes: Ver = (p) => p.esAdmin || ['gerente_general', 'jefe_adm_financiero', 'contadora'].includes(p.cargoErp ?? '');
const expedientes: Ver = (p) => todosLosExpedientes(p) || tiene(p, 'comercial');

export const FINANZAS = 'Finanzas';

/** Pantallas de F2 que filtran por planta: también las usa quien tiene plantas asignadas. */
const veFinanzasPlanta = (p: Permisos) => veFinanzasErp(p) || p.finRestringido;

const DEFINICION: DefGrupo[] = [
  { titulo: 'Inicio', icono: 'pendientes', enlaces: [
    ...(PANEL_GERENCIAL ? [{ href: '/inicio', texto: 'Panel gerencial', corto: 'Panel', icono: 'reportes', claves: 'centro de control resumen ejecutivo gerencia indicadores', ver: (p) => p.vePendientes && p.panelPiloto === true } satisfies Def] : []),
    { href: '/pendientes', texto: 'Mi trabajo de hoy', corto: 'Mi trabajo', icono: 'pendientes', claves: 'pendientes alarmas avisos inicio', ver: siempre },
  ] },
  { titulo: 'Comercial y Ventas', icono: 'precios', enlaces: [
    { href: '/comercial/atencion', modulo: 'whatsapp', texto: 'Atención', icono: 'atencion', claves: 'llamadas rescate clientes', ver: comercial },
    { href: '/comercial/whatsapp', modulo: 'whatsapp', texto: 'WhatsApp', icono: 'whatsapp', claves: 'mensajes chat', ver: comercial },
    { href: '/comercial/prospectos', modulo: 'comercial', texto: 'Prospectos', icono: 'prospectos', claves: 'clientes nuevos', ver: comercial },
    { href: '/comercial/compradores', modulo: 'inteligencia_mercado', texto: 'Compradores', icono: 'compradores', claves: 'mercado importadores', ver: comercial },
    { href: '/pedidos/cotizaciones', modulo: 'comercial', texto: 'Cotizaciones', corto: 'Cotizar', icono: 'cotizaciones', claves: 'proforma presupuesto', ver: comercial },
    { href: '/pedidos', texto: 'Pedidos', icono: 'pedidos', claves: 'ordenes clientes proforma', ver: (p) => todo(p) || tiene(p, 'comercial', 'tesoreria') },
    { href: '/erp/ventas', modulo: 'erp', texto: 'Ventas y facturación', corto: 'Ventas', icono: 'deudas', claves: 'facturas exportacion clientes', ver: (p) => veFinanzasErp(p) || tiene(p, 'comercial'),
      sub: [
        { href: '/erp/ventas', texto: 'Ventas y facturas', ver: (p) => veFinanzasErp(p) || tiene(p, 'comercial') },
        { href: '/erp/ventas/ciclo', modulo: 'erp', texto: 'Pedidos hasta el cobro', claves: 'trazabilidad despacho factura cobro compromiso deuda', ver: (p) => veFinanzasErp(p) || tiene(p, 'comercial') },
        { href: '/erp/ventas/facturacion', modulo: 'erp', texto: 'Control de facturación', claves: 'nacional exportacion notas sin factura registro', ver: veFinanzasErp },
        { href: '/erp/ventas/conciliacion', modulo: 'erp', texto: 'Conciliación de peso', claves: 'sacos kilos real nominal inventario estibaje comprobante ajuste nota de credito', ver: (p) => veFinanzasErp(p) || veVentaLocal(p) },
      ] },
    { href: '/erp/ventas-locales', modulo: 'erp', texto: 'Ventas locales', corto: 'Locales', icono: 'precios', claves: 'nota de venta mostrador sacos bolivianos', ver: veVentaLocal,
      sub: [
        { href: '/erp/ventas-locales', texto: 'Notas de venta', ver: veVentaLocal },
        // El vendedor registra a su cliente antes de la nota; quien lleva las finanzas lo hace en Configuración financiera.
        { href: '/erp/terceros', texto: 'Registrar clientes', modulo: 'erp', claves: 'clientes terceros nit ci cliente nuevo', ver: (p) => registraTercerosCliente(p) && !veFinanzasErp(p) },
      ] },
    { href: '/expedientes', modulo: 'gestion_documental', texto: 'Expedientes', icono: 'parte', claves: 'documentos factura cuf dex certificado origen fitosanitario exportacion nacional', ver: expedientes,
      sub: [
        { href: '/expedientes', modulo: 'gestion_documental', texto: 'Bandeja', ver: expedientes },
        { href: '/expedientes/corporativos', modulo: 'gestion_documental', texto: 'Certificados de la empresa', claves: 'vigencia vencimiento origen fitosanitario', ver: expedientes },
        { href: '/expedientes/movimientos', modulo: 'gestion_documental', texto: 'Movimientos físicos', claves: 'carga salida camion', ver: todosLosExpedientes },
        { href: '/expedientes/ventas', modulo: 'gestion_documental', texto: 'Ventas facturadas', claves: 'nacional exportacion utilizacion caipj facturado kilos', ver: todosLosExpedientes },
        { href: '/expedientes/panel', modulo: 'gestion_documental', texto: 'Panel de control', claves: 'gerencia faltantes responsables requisitos', ver: todosLosExpedientes },
      ] },
    { href: '/precios', modulo: 'comercial', texto: 'Precios', icono: 'precios', claves: 'lista de precios', ver: comercial,
      sub: [
        { href: '/precios', texto: 'Precios de venta', ver: comercial },
        { href: '/erp/ventas-locales/precios', modulo: 'erp', texto: 'Precios de venta local', claves: 'saco mostrador', ver: veVentaLocal },
      ] },
    { href: '/comercial/tareas', modulo: 'comercial', texto: 'Mis tareas', corto: 'Tareas', icono: 'tareas', claves: 'seguimiento', ver: comercial },
  ] },
  { titulo: 'Planificación', icono: 'programa', enlaces: [
    { href: '/produccion', modulo: 'plan_produccion', texto: 'Plan de producción', corto: 'Plan', icono: 'produccion', claves: 'programa planta', ver: (p) => todo(p) || tiene(p, 'produccion') },
    { href: '/produccion/cumplimiento', modulo: 'plan_produccion', texto: 'Cumplimiento del plan', corto: 'Cumplimiento', icono: 'graficaProduccion', claves: 'avance plan', ver: (p) => todo(p) || tiene(p, 'produccion') },
    { href: '/existencias/compromisos', modulo: 'plan_produccion', texto: 'Compromisos por fecha', corto: 'Compromisos', icono: 'pedidos', claves: 'reservar demanda faltante pedidos por cargar', ver: (p) => todo(p) || tiene(p, 'produccion', 'almacen', 'comercial') },
  ] },
  { titulo: 'Compras y Acopio', icono: 'recepciones', enlaces: [
    { href: '/erp/compras', modulo: 'erp', texto: 'Compras y órdenes', corto: 'Compras', icono: 'pedidos', claves: 'insumos proveedores orden de compra bolsas servicios', ver: veFinanzasErp },
    { href: '/erp/soya', modulo: 'erp', texto: 'Soya por lote', corto: 'Soya', icono: 'recepciones', claves: 'productores grano lote precio', ver: veFinanzasErp },
    { href: '/erp/compras/recorrido', modulo: 'erp', texto: 'Compras hasta el pago', corto: 'Recorrido', icono: 'deudas', claves: 'obligaciones factura proveedor anticipo saldo trazabilidad', ver: veFinanzasErp },
    { href: '/erp/compras/documentos', modulo: 'erp', texto: 'Documentos de proveedores', corto: 'Documentos', icono: 'deudas', claves: 'factura cuf liquidacion recibo retencion respaldo distribuir', ver: veFinanzasErp },
    { href: '/erp/compras/regularizacion', modulo: 'erp', texto: 'Regularización de pagos', corto: 'Regularizar', icono: 'tareas', claves: 'documentos pendientes excepcion anticipo rendicion plazo', ver: veFinanzasErp,
      sub: [
        { href: '/erp/compras/regularizacion', modulo: 'erp', texto: 'Por regularizar', ver: veFinanzasErp },
        { href: '/erp/compras/politica', modulo: 'erp', texto: 'Política documental', claves: 'matriz requisitos documentos niveles', ver: veFinanzasErp },
      ] },
    { href: '/acopio', modulo: 'acopio', texto: 'Acopio de maní', corto: 'Acopio', icono: 'acopio', claves: 'boletas productores', ver: veAcopio },
    { href: '/acopio/productores', modulo: 'acopio', texto: 'Productores', icono: 'usuarios', claves: 'proveedores mani', ver: veAcopio },
    { href: '/acopio/precios', modulo: 'acopio', texto: 'Precios de acopio', corto: 'Precios', icono: 'precios', claves: 'calibre campaña', ver: veLiquidacionAcopio },
    { href: '/acopio/liquidaciones', modulo: 'acopio', texto: 'Liquidaciones de acopio', corto: 'Liquidar', icono: 'deudas', claves: 'productores mani', ver: veLiquidacionAcopio },
  ] },
  { titulo: 'Planta y Producción', icono: 'mantenimiento', enlaces: [
    { href: '/planta', modulo: 'planta', texto: 'Operación de turno', corto: 'Operación', icono: 'turnos', claves: 'linea operadores registrar', ver: (p) => p.operaPlanta },
    { href: '/produccion/turnos', modulo: 'planta', texto: 'Turnos', icono: 'turnos', claves: 'linea operadores', ver: (p) => todo(p) || tiene(p, 'produccion'),
      sub: [
        { href: '/produccion/turnos', texto: 'Turnos', ver: siempre },
        { href: '/produccion/parte', texto: 'Parte diario', claves: 'informe diario', ver: (p) => p.veBalance },
        { href: '/produccion/operacion', texto: 'Operación en curso', claves: 'marcha extrusoras relevo continuidad ratificar supervision', ver: (p) => p.veBalance },
        { href: '/produccion/operacion/controles', texto: 'Controles técnicos', claves: 'temperatura corriente humedad energia limites frecuencia', ver: (p) => p.veBalance },
      ] },
    { href: '/produccion/por-aprobar', modulo: 'planta', texto: 'Por aprobar', corto: 'Aprobar', icono: 'firmas', claves: 'bandeja aprobacion cierres lotes en analisis atrasados', ver: (p) => p.veBalance || p.apruebaTurnos },
    { href: '/produccion/centro-control', modulo: 'sensores', texto: 'Monitoreo', corto: 'En vivo', icono: 'graficaProduccion', claves: 'centro de control extrusoras iot en vivo motores', ver: (p) => p.veBalance || p.operaPlanta },
    { href: '/produccion/mezcla', modulo: 'planta', texto: 'Fórmulas e ingredientes', corto: 'Fórmulas', icono: 'balance', claves: 'receta mezcla extrusora aditivos his-ext big bag rendimiento soya', ver: (p) => p.veBalance || p.operaPlanta },
    { href: '/produccion/silos', modulo: 'planta', texto: 'Silos', icono: 'silos', claves: 'conteo existencias stock', ver: (p) => p.veBalance,
      sub: [
        { href: '/produccion/silos', texto: 'Conteo', ver: (p) => p.veBalance },
        { href: '/produccion/silos/existencias', texto: 'Existencias de harina', claves: 'saldo ocupacion capacidad libre envasado gerencia', ver: (p) => p.veExistenciasSilos },
        { href: '/produccion/silos/conciliacion', texto: 'Conciliación', claves: 'diferencia fisico teorico', ver: (p) => p.veBalance },
        { href: '/produccion/silos/simulacion', texto: 'Simulación de llenado', claves: 'rebalse extrusoras transportador reparto harina gerencia', ver: veSimulacionSilos },
        { href: '/produccion/silos/capacidad', texto: 'Capacidad medida', claves: 'ensayo densidad volumen altura calibracion dimensiones', ver: (p) => p.veBalance },
      ] },
    { href: '/produccion/confiabilidad', modulo: 'planta', texto: 'Confiabilidad', icono: 'balance', claves: 'inventario fisico teorico conteo corte controles diferencias capacidad', ver: (p) => p.veBalance,
      sub: [
        { href: '/produccion/confiabilidad', texto: 'Panel', ver: (p) => p.veBalance },
        { href: '/produccion/confiabilidad/conteo', texto: 'Conteo físico', claves: 'corte inventario general sacos silos', ver: (p) => p.veBalance },
      ] },
    { href: '/produccion/envasado', modulo: 'planta', texto: 'Envasado', icono: 'envasado', claves: 'embolsado silo sacos', ver: (p) => p.operaPlanta },
    { href: '/produccion/balance', modulo: 'planta', texto: 'Balance', icono: 'balance', claves: 'balance oficial merma rendimiento', ver: todo },
    { href: '/produccion/mantenimiento', modulo: 'planta', texto: 'Mantenimiento', icono: 'mantenimiento', claves: 'maquinas equipos', ver: (p) => p.veBalance },
    // Quién enciende cada control lo decide la pantalla: aquí rige el mismo permiso con que se abre.
    { href: '/produccion/controles', modulo: 'planta', texto: 'Controles de producción', corto: 'Controles', icono: 'ajustes', claves: 'controles configuracion produccion calidad rojo fenol extrusoras permisos', ver: (p) => p.operaPlanta },
  ] },
  { titulo: 'Calidad', icono: 'firmas', enlaces: [
    { href: '/calidad/recepcion', modulo: 'planta', texto: 'Calidad de planta', corto: 'Calidad', icono: 'firmas', claves: 'rojo fenol muestra analisis certificado coa liberar retener desviacion', ver: deCalidad,
      sub: [
        { href: '/calidad/recepcion', texto: 'Recepción', claves: 'camion muestra olor insectos', ver: deCalidad },
        { href: '/calidad/proceso', texto: 'Control en proceso', claves: 'rojo fenol extrusora seleccion', ver: deCalidad },
        { href: '/calidad/terminado', texto: 'Producto terminado', claves: 'analisis informe dictamen', ver: deCalidad },
        { href: '/calidad/laboratorio', texto: 'Laboratorio y certificados', claves: 'muestra envio informe coa certificado', ver: deCalidad },
        { href: '/calidad/historial', texto: 'Historial y trazabilidad', claves: 'coa correcciones expediente origen destino', ver: deCalidad },
        { href: '/calidad/fichas', texto: 'Fichas técnicas', claves: 'parametros limites metodo version plantilla', ver: deCalidad },
      ] },
    { href: '/acopio/calidad', modulo: 'acopio', texto: 'Calidad de acopio', corto: 'Calidad', icono: 'firmas', claves: 'humedad aflatoxina mani', ver: veAcopio },
  ] },
  { titulo: 'Almacenes', icono: 'almacen', enlaces: [
    { href: '/produccion/recepciones', modulo: 'planta', texto: 'Recepción y báscula', corto: 'Recepción', icono: 'recepciones', claves: 'pesaje soya materia prima entrada', ver: (p) => todo(p) || tiene(p, 'almacen', 'produccion') },
    { href: '/acopio/microlotes', modulo: 'acopio', texto: 'Microlotes', icono: 'lotes', claves: 'mani liberar retener', ver: veAcopio },
    { href: '/almacen/existencias', texto: 'Existencias', icono: 'lotes', claves: 'inventario stock saldo granel envasado nave sector silo disponible', ver: deAlmacen,
      sub: [
        { href: '/almacen/existencias', texto: 'Por producto', ver: deAlmacen },
        { href: '/almacen/existencias/corte', texto: 'A una fecha', claves: 'existencias corte historico', ver: deAlmacen },
        { href: '/lotes', texto: 'Lista de lotes', claves: 'lotes y existencias inventario producto terminado', ver: deAlmacen },
        { href: '/existencias', texto: 'Por estado', claves: 'existencias y reservas disponible reservado retenido en carga devolucion', ver: deAlmacen },
        { href: '/existencias/reservas', texto: 'Reservas', ver: deAlmacen },
        { href: '/existencias/regularizar', texto: 'Por regularizar', claves: 'sin reserva faltante por producir por liberar', ver: deAlmacen },
        { href: '/existencias/vinculos', texto: 'Vínculos por revisar', claves: 'sin lote', ver: deAlmacen },
        { href: '/existencias/excepciones', texto: 'Excepciones de Calidad', claves: 'gerencia autorizacion lote sin liberar', ver: (p) => todo(p) || tiene(p, 'produccion', 'almacen', 'logistica') },
        { href: '/produccion/trazabilidad', modulo: 'planta', texto: 'Trazabilidad', claves: 'rastreo lote origen', ver: deAlmacen },
      ] },
    { href: '/almacen/movimientos', texto: 'Operaciones internas', corto: 'Operaciones', icono: 'tareas', claves: 'movimientos ingreso transferencia traslado embodegamiento recibir devolucion reenvasado salida especial nave sector', ver: deAlmacen,
      sub: [
        { href: '/almacen/movimientos', enPagina: true, texto: 'Operaciones internas', ver: deAlmacen },
        { href: '/almacen/sectores', texto: 'Naves y sectores', claves: 'ubicaciones registrar sector', ver: deAlmacen },
      ] },
    { href: '/almacen', modulo: 'despacho', texto: 'Preparación y carga', corto: 'Carga', icono: 'almacen', claves: 'almacen salida inspeccion precinto balanza', ver: deAlmacen,
      textoSi: { '/expedientes/movimientos': 'Movimientos de expedientes' },
      sub: [
        { href: '/almacen', modulo: 'despacho', enPagina: true, texto: 'Exportación', claves: 'camiones mision contenedor', ver: deAlmacen },
        { href: '/almacen/camiones', modulo: 'despacho', texto: 'Camiones en fábrica', claves: 'llegada patio espera inspeccion semaforo bloqueo salieron hoy', ver: deAlmacen },
        { href: '/erp/ventas-locales/carga', modulo: 'erp', enPagina: true, texto: 'Ventas locales', claves: 'carga local nota de venta sacos lote retiro mostrador', ver: deAlmacen },
        { href: '/expedientes/movimientos', modulo: 'gestion_documental', texto: 'Movimientos de expedientes', claves: 'carga salida diferencia', ver: (p) => tiene(p, 'almacen') && !todosLosExpedientes(p) },
      ] },
    { href: '/almacen/inventario', texto: 'Inventario físico', corto: 'Inventario', icono: 'balance', claves: 'conteo ciego diferencias reconteo jornada acta conciliacion', ver: deAlmacen,
      sub: [
        { href: '/almacen/inventario', enPagina: true, texto: 'Inventario físico', ver: deAlmacen },
        { href: '/almacen/inventario/corte', texto: 'Conteo de corte', claves: 'corte quincenal semanal', ver: deAlmacen },
      ] },
    { href: '/lotes/movimientos', texto: 'Kardex', icono: 'parte', claves: 'movimientos entradas salidas saldo inicial final historial', ver: deAlmacen,
      sub: [
        { href: '/lotes/movimientos', enPagina: true, texto: 'Kardex', ver: deAlmacen },
        { href: '/lotes/movimientos/general', texto: 'Kardex general', claves: 'todos los lotes ajustes usuario referencia', ver: deAlmacen },
        { href: '/lotes/resumen', enPagina: true, texto: 'Resumen por producto', ver: deAlmacen },
        { href: '/lotes/ajustes', enPagina: true, texto: 'Ajustes por aprobar', claves: 'solicitud correccion', ver: deAlmacen },
      ] },
  ] },
  { titulo: 'Logística, Despacho y Rastreo', icono: 'misiones', enlaces: [
    { href: '/programa', modulo: 'despacho', texto: 'Programa de envíos', corto: 'Programa', icono: 'programa', claves: 'envios calendario', ver: operaDespacho },
    { href: '/misiones', modulo: 'despacho', texto: 'Misiones', icono: 'misiones', claves: 'viajes camiones choferes ruta', ver: operaDespacho },
    { href: '/', texto: 'Seguimiento en vivo', corto: 'Seguimiento', icono: 'tablero', claves: 'tablero camiones mapa rastreo', ver: operaDespacho },
    { href: '/misiones/bloqueos', modulo: 'despacho', texto: 'Bloqueos de ruta', corto: 'Bloqueos', icono: 'bloqueos', claves: 'carretera paro', ver: operaDespacho },
    { href: '/erp/despacho', modulo: 'erp', texto: 'Autorización de salida', corto: 'Salida', icono: 'firmas', claves: 'control de despacho camion limite credito', ver: (p) => veFinanzasErp(p) || despachoErp(p) },
    { href: '/erp/despacho/exportaciones', modulo: 'erp', texto: 'Control de exportaciones', corto: 'Exportaciones', icono: 'reportes', claves: 'exportacion contrato anticipo pedido proforma autorizacion excepciones historial', ver: (p) => todo(p) || veFinanzasErp(p) || despachoErp(p) },
    { href: '/porteria', modulo: 'despacho', texto: 'Portería', icono: 'almacen', claves: 'guardia puerta entrada salida placa', ver: (p) => todo(p) || tiene(p, 'almacen', 'produccion', 'logistica') },
    { href: '/almacen/salidas', modulo: 'despacho', texto: 'Salidas por regularizar', corto: 'Regularizar', icono: 'firmas', claves: 'salida irregular sin autorizacion porteria evidencia pendiente', ver: (p) => todo(p) || tiene(p, 'almacen', 'produccion', 'logistica') },
    { href: '/erp/fletes', modulo: 'erp', texto: 'Liquidación de fletes', corto: 'Fletes', icono: 'fletes', claves: 'transporte camiones choferes liquidar', ver: (p) => veFinanzasErp(p) || despachoErp(p) },
    { href: '/almacen/estiba', modulo: 'despacho', texto: 'Estiba semanal', corto: 'Estiba', icono: 'estiba', claves: 'estibadores carguio cuadrilla', ver: operaDespacho },
    { href: '/erp/estiba', modulo: 'erp', texto: 'Liquidación de estiba', corto: 'Liq. estiba', icono: 'estiba', claves: 'estibadores carguio liquidar', ver: veFinanzasErp },
  ] },
  { titulo: FINANZAS, icono: 'cuentas', aparte: true, enlaces: [
    { href: '/erp/posicion', modulo: 'erp', texto: 'Resumen financiero', corto: 'Resumen', icono: 'tablero', claves: 'posicion diaria flujo de caja liquidez', ver: veFinanzasErp, textoSi: { '/erp/consolidado': 'Resumen financiero' },
      sub: [
        { href: '/erp/posicion', modulo: 'erp', texto: 'Posición diaria', ver: veFinanzasErp },
        { href: '/erp/consolidado', modulo: 'erp', texto: 'Consolidado por planta', claves: 'saldos planta corte conciliacion', ver: veFinanzasPlanta },
      ] },
    { href: '/erp/cobros', modulo: 'erp', texto: 'Cuentas por cobrar', corto: 'Por cobrar', icono: 'cobranzas', claves: 'cartera clientes saldo vencido cobranzas', ver: veFinanzasErp,
      textoSi: { '/cobranzas': 'Cobranzas' },
      sub: [
        { href: '/erp/cobros', texto: 'Cartera por cliente', ver: veFinanzasErp, modulo: 'erp' },
        { href: '/erp/cobros/por-facturar', texto: 'Por facturar', claves: 'entregado sin factura', ver: veFinanzasErp, modulo: 'erp' },
        { href: '/erp/cobros/anticipos', texto: 'Anticipos', claves: 'a favor del cliente sin aplicar', ver: veFinanzasErp, modulo: 'erp' },
        { href: '/erp/cobros/credito', texto: 'Crédito', claves: 'limite plazo clientes', ver: veFinanzasErp, modulo: 'erp' },
        // Módulo anterior: queda en consulta. Tesorería y Comercial conservan el acceso que ya tenían.
        { href: '/cobranzas', texto: 'Histórico', claves: 'cobranzas anterior cuotas deudas clientes', ver: (p) => p.veCobranzas },
      ] },
    { href: '/erp', modulo: 'erp', texto: 'Cuentas por pagar', corto: 'Por pagar', icono: 'deudas', claves: 'cartera proveedores deudas saldos vencidos', ver: veFinanzasErp,
      textoSi: { '/acopio/cuentas': 'Cuentas de productores' },
      sub: [
        { href: '/erp', texto: 'Cartera por proveedor', ver: veFinanzasErp, modulo: 'erp' },
        { href: '/acopio/cuentas', texto: 'Productores de maní', claves: 'pagos a productores anticipos liquidaciones', ver: veCuentasAcopio, modulo: 'acopio' },
      ] },
    { href: '/erp/cuentas', modulo: 'erp', texto: 'Tesorería', icono: 'cuentas', claves: 'caja bancos', ver: veFinanzasErp, subEnLateral: true,
      sub: [
        { href: '/erp/cuentas', modulo: 'erp', texto: 'Cuentas y cajas', claves: 'bancos movimientos saldos iniciales traspaso', ver: veFinanzasErp },
        { href: '/erp/prevision', modulo: 'erp', texto: 'Previsión de efectivo', claves: 'flujo de caja programacion 13 semanas compromisos saldo minimo', ver: veFinanzasPlanta },
        { href: '/erp/tesoreria/cobros', modulo: 'erp', texto: 'Cobros', claves: 'registrar cobro abono anticipo de cliente cheques', ver: veFinanzasErp },
        { href: '/erp/pagos', modulo: 'erp', texto: 'Pagos y anticipos', claves: 'registrar pago transferencias pagar proveedor', ver: veFinanzasErp },
        { href: '/erp/propuestas', modulo: 'erp', texto: 'Propuesta de pagos', claves: 'dia de pago', ver: veFinanzasErp },
        { href: '/erp/ventas-locales/caja', modulo: 'erp', texto: 'Caja de ventas locales', claves: 'cobrar nota contado efectivo qr arqueo cierre del dia', ver: veFinanzasErp },
        { href: '/erp/caja-chica', modulo: 'erp', texto: 'Caja chica', claves: 'gastos rendicion arqueo reposicion', ver: veFinanzasErp },
        { href: '/erp/conciliacion', modulo: 'erp', texto: 'Conciliación bancaria', claves: 'extracto', ver: veFinanzasErp },
        { href: '/erp/prestamos', modulo: 'erp', texto: 'Préstamos', claves: 'credito banco cuotas capital interes desembolso', ver: veFinanzasPlanta },
        { href: '/erp/cuadre', modulo: 'erp', texto: 'Cuadre de cuentas', claves: 'saldo inicial final evidencia extracto arqueo', ver: veFinanzasPlanta },
      ] },
    { href: '/erp/cierre', modulo: 'erp', texto: 'Contabilidad', icono: 'parte', claves: 'cierre mensual mes paquete firmas', ver: veFinanzasErp },
    { href: '/precios/costo-cierre', modulo: 'erp', texto: 'Costos y presupuestos', corto: 'Costos', icono: 'balance', claves: 'costo de cierre parcial', ver: (p) => p.veCostoPlanta },
    { href: '/erp/informes', modulo: 'erp', texto: 'Informes financieros', corto: 'Informes', icono: 'informeProduccion', claves: 'reportes cartera costos viajes', ver: (p) => veFinanzasErp(p) || p.veCostoPlanta },
    { href: '/erp/firmas', modulo: 'erp', texto: 'Aprobaciones', corto: 'Aprobar', icono: 'firmas', claves: 'por aprobar firmas autorizar', ver: apruebaErp },
    { href: '/erp/terceros', modulo: 'erp', texto: 'Configuración financiera', corto: 'Config.', icono: 'ajustes', claves: 'terceros', ver: veFinanzasErp,
      textoSi: { '/tipo-cambio': 'Tipo de cambio' },
      sub: [
        { href: '/erp/terceros', texto: 'Terceros', claves: 'clientes proveedores transportistas productores nit ficha estado de cuenta', ver: veFinanzasPlanta, modulo: 'erp' },
        { href: '/erp/apertura', texto: 'Apertura financiera', claves: 'saldos iniciales corte acta plantilla excel importar', ver: veFinanzasPlanta, modulo: 'erp' },
        { href: '/catalogos/cuentas-bancarias', texto: 'Cuentas bancarias', claves: 'bancos para cobrar', ver: veFinanzasErp },
        { href: '/tipo-cambio', texto: 'Tipo de cambio', claves: 'dolar cotizacion oficial', ver: (p) => todo(p) || tiene(p, 'tesoreria') },
      ] },
  ] },
  { titulo: 'Informes y Administración', icono: 'reportes', enlaces: [
    { href: '/reportes', texto: 'Reportes generales', corto: 'Reportes', icono: 'reportes', claves: 'indicadores cumplimiento', ver: siempre,
      sub: [
        { href: '/reportes', texto: 'Reportes', ver: siempre },
        { href: '/produccion/tablero', modulo: 'planta', texto: 'Tablero de producción', claves: 'indicadores rendimiento', ver: todo },
        { href: '/produccion/reportes', modulo: 'planta', texto: 'Reportes de producción', claves: 'informes', ver: todo },
      ] },
    { href: '/catalogos', texto: 'Catálogos', icono: 'catalogos', claves: 'productos clientes camiones choferes', ver: (p) => todo(p) || tiene(p, 'logistica', 'produccion'),
      sub: [
        { href: '/catalogos', texto: 'Catálogos', ver: siempre },
        { href: '/ajustes-tablero', texto: 'Avisos de camiones', claves: 'ajustes del tablero detenido sin contacto', ver: (p) => p.esAdmin || tiene(p, 'logistica') },
        { href: '/empresa', texto: 'Datos de la empresa', claves: 'logo nit', ver: (p) => p.esAdmin },
      ] },
    { href: '/catalogos/personal', texto: 'Personal', icono: 'usuarios', claves: 'trabajadores operadores', ver: (p) => todo(p) || tiene(p, 'produccion') },
    { href: '/usuarios', texto: 'Usuarios y permisos', corto: 'Usuarios', icono: 'usuarios', claves: 'perfiles accesos cargos', ver: (p) => p.esAdmin,
      sub: [
        { href: '/usuarios', texto: 'Usuarios', ver: (p) => p.esAdmin },
        { href: '/erp/cargos', modulo: 'erp', texto: 'Cargos del ERP', claves: 'gerente contadora quien aprueba', ver: (p) => p.cargoErp === 'gerente_general' || p.esAdmin },
      ] },
    { href: '/catalogos/alarmas', modulo: 'alarmas', texto: 'Alarmas', icono: 'pendientes', claves: 'plazos avisos configurar', ver: operaDespacho },
  ] },
];

const encendido = (p: Permisos, modulo?: Modulo) => !modulo || !(p.modulosApagados ?? []).includes(modulo);

/** La entrada tal como la ve el usuario, o null. Sin su pantalla principal, abre la primera sección que sí ve. */
function entradaPara(d: Def, p: Permisos): Enlace | null {
  const { ver, modulo, sub: defs, textoSi, ...base } = d;
  const principal = encendido(p, modulo) && ver(p);
  const sub = (defs ?? [])
    .filter((s) => s.ver(p) && encendido(p, s.modulo))
    // Una sección de una entrada que no se ve solo queda si tiene su propia regla (no hereda la de la entrada).
    .filter((s) => principal || (s.ver !== siempre && (s.href !== d.href || s.ver === veFinanzasPlanta)))
    .map(({ ver: _v, modulo: _m, ...s }) => s);
  if (!principal && sub.length === 0) return null;
  const e: Enlace = principal ? { ...base } : { ...base, href: sub[0]!.href, texto: (sub.length === 1 && textoSi?.[sub[0]!.href]) || base.texto };
  if (sub.length > 1) e.sub = sub; else delete e.subEnLateral;
  return e;
}

const PORTERIA: Grupo[] = [{ titulo: 'Logística, Despacho y Rastreo', enlaces: [{ href: '/porteria', texto: 'Portería', icono: 'almacen' }] }];
const TABLETA: Grupo[] = [{ titulo: 'Planta y Producción', enlaces: [{ href: '/planta', texto: 'Turnos', icono: 'turnos' }, { href: '/planta/envasar-silo', texto: 'Envasado', icono: 'envasado' }] }];

/** Comercio Exterior: solo Expedientes. Con el módulo apagado queda la entrada, y su pantalla lo explica. */
const COMEX: Grupo[] = [{ titulo: 'Comercio Exterior', enlaces: [{ href: '/expedientes', texto: 'Expedientes', icono: 'parte' }, { href: '/expedientes/corporativos', texto: 'Certificados de la empresa', corto: 'Certificados', icono: 'parte' }] }];

/** Módulos y entradas que ve el usuario en su planta. */
export function modulosPara(p: Permisos): Grupo[] {
  if (p.soloPlanta) return TABLETA;
  if (p.soloPorteria) return PORTERIA;
  if (p.soloComex) return COMEX;
  return DEFINICION
    .map(({ titulo, icono, aparte, enlaces }) => ({ titulo, icono, aparte, enlaces: enlaces.map((e) => entradaPara(e, p)).filter((e): e is Enlace => !!e) }))
    .filter((g) => g.enlaces.length > 0)
    // El perfil comercial consulta la cobranza anterior de sus clientes: no es una entrada de Finanzas, queda en Ctrl K.
    .filter((g) => !(g.titulo === FINANZAS && soloHistorico(p, g)));
}
const soloHistorico = (p: Permisos, g: Grupo) => !tiene(p, 'tesoreria') && g.enlaces.every((e) => e.href === '/cobranzas');

/** Grupos para el buscador Ctrl K: cada pantalla, también las secciones de cada entrada. */
export function pantallasPara(p: Permisos): Grupo[] {
  if (p.soloPlanta || p.soloPorteria || p.soloComex) return modulosPara(p);
  return DEFINICION
    .map((g) => ({
      titulo: g.titulo,
      enlaces: g.enlaces.map((d) => entradaPara(d, p)).filter((e): e is Enlace => !!e).flatMap((e) => [
        e, ...(e.sub ?? []).filter((s) => s.href !== e.href).map((s) => ({ href: s.href, texto: s.texto, icono: e.icono, claves: `${s.claves ?? ''} ${e.texto}`.trim() })),
      ]),
    }))
    .filter((g) => g.enlaces.length > 0);
}

/** Rutas anteriores que hoy pertenecen a otra entrada. */
const ALIAS: [RegExp, string][] = [
  [/^\/cumplimiento(\/|$)/, '/reportes'],
  [/^\/produccion\/materia-prima(\/|$)/, '/produccion/recepciones'],
  [/^\/comercial\/(llamadas|rescate)(\/|$)/, '/comercial/atencion'],
  [/^\/erp\/resumen(\/|$)/, '/erp/posicion'],
  [/^\/finanzas(\/|$)/, '/erp/terceros'],
  [/^\/erp\/documento(\/|$)/, '/erp/terceros'],
  [/^\/tesoreria(\/|$)/, '/erp/cuentas'],
];

/** Entrada y sección que corresponden a la ruta: gana la ruta más larga que la contiene. */
export function ubicacionDe(ruta: string, grupos: Grupo[]): { grupo: Grupo; entrada: Enlace; seccion: string } | null {
  const buscar = (r: string) => {
    let mejor: { grupo: Grupo; entrada: Enlace; seccion: string } | null = null;
    for (const grupo of grupos) for (const entrada of grupo.enlaces) {
      for (const href of [entrada.href, ...(entrada.sub ?? []).map((s) => s.href)]) {
        if (coincide(r, href) && (!mejor || href.length > mejor.seccion.length)) mejor = { grupo, entrada, seccion: href };
      }
    }
    return mejor;
  };
  const alias = ALIAS.find(([re]) => re.test(ruta));
  return (alias && buscar(alias[1])) || buscar(ruta);
}

/** Accesos fijos del celular por cargo y, sin cargo, por perfil principal (hoja «Accesos en celular» de la arquitectura). */
const BARRA_CARGO: Record<string, string[]> = {
  gerente_general: ['/pendientes', '/erp/firmas', '/erp/posicion', '/'],
  jefe_adm_financiero: ['/pendientes', '/erp/cobros', '/erp', '/erp/cuentas'],
  auxiliar_adm: ['/pendientes', '/erp/cobros', '/erp', '/erp/cuentas'],
  contadora: ['/pendientes', '/erp/cobros', '/erp', '/erp/cuentas'],
};
const BARRA_PERFIL: [Perfil, string[]][] = [
  ['administrador', ['/pendientes', '/erp/firmas', '/erp/posicion', '/']],
  ['logistica', ['/programa', '/misiones', '/', '/erp/despacho']],
  ['gerencia', ['/pendientes', '/pedidos', '/', '/reportes']],
  ['comercial', ['/comercial/whatsapp', '/pedidos', '/pedidos/cotizaciones', '/comercial/tareas']],
  ['produccion', ['/produccion/turnos', '/produccion/recepciones', '/almacen/existencias', '/produccion/envasado']],
  ['almacen', ['/almacen', '/produccion/recepciones', '/almacen/existencias', '/produccion/silos']],
  ['tesoreria', ['/pendientes', '/pedidos', '/cobranzas', '/tipo-cambio']],
];
/** Lo que ocupa el lugar de un acceso que esa planta o ese usuario no tiene. */
const RELEVO = ['/pendientes', '/acopio/cuentas', '/acopio/liquidaciones', '/pedidos', '/reportes'];

function barraErp(p: Permisos): Enlace[] {
  const todos = pantallasPara(p).flatMap((g) => g.enlaces);
  if (p.soloPlanta || p.soloPorteria || p.soloComex) return todos;
  const deseadas = (p.cargoErp && BARRA_CARGO[p.cargoErp]) || BARRA_PERFIL.find(([x]) => p.perfiles.includes(x))?.[1] || ['/pendientes', '/reportes'];
  const hallar = (h: string) => todos.find((e) => e.href === h);
  const fijos = deseadas.map(hallar).filter((e): e is Enlace => !!e);
  for (const h of RELEVO) {
    if (fijos.length >= Math.min(4, deseadas.length)) break;
    const e = hallar(h);
    if (e && !fijos.some((f) => f.href === h)) fijos.push(e);
  }
  return fijos;
}

// Funciones que usan los componentes: deciden entre el menú de F1 y el anterior ------------------------------------------

export const gruposPara = (p: Permisos): Grupo[] => (MENU_ANTERIOR ? anterior.gruposPara(p) : modulosPara(p));
export const gruposBuscador = (p: Permisos): Grupo[] => (MENU_ANTERIOR ? anterior.gruposBuscador(p) : pantallasPara(p));
export const barraPara = (p: Permisos): Enlace[] => (MENU_ANTERIOR ? anterior.barraPara(p) : barraErp(p));
export const erpGruposPara = anterior.erpGruposPara;
export const plegadosPorDefecto = (grupos: Grupo[]): string[] => (MENU_ANTERIOR ? anterior.plegadosPorDefecto(grupos)
  : grupos.reduce((n, g) => n + (g.aparte ? 1 : g.enlaces.length), 0) <= 12 ? [] : grupos.filter((g) => !g.aparte && g.enlaces.length > 1).map((g) => g.titulo));

/** La entrada activa (en la lista de entradas o de pantallas que se le pase). */
export function activoDe(ruta: string, enlaces: Enlace[]): string | null {
  if (MENU_ANTERIOR) return anterior.activoDe(ruta, enlaces);
  return ubicacionDe(ruta, [{ titulo: '', enlaces }])?.entrada.href ?? null;
}

/** El acceso de la barra que corresponde a la ruta, o null si la página está en «Más». */
export function activoEnBarra(ruta: string, p: Permisos, fijos: Enlace[]): string | null {
  if (MENU_ANTERIOR) return anterior.activoEnBarra(ruta, p, fijos);
  const u = ubicacionDe(ruta, modulosPara(p));
  if (!u) return null;
  return fijos.find((e) => e.href === u.seccion)?.href ?? fijos.find((e) => e.href === u.entrada.href)?.href ?? null;
}

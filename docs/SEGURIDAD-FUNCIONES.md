# Seguridad de las funciones de la base (revisión del 11-dic-2026)

Migración: `supabase/migrations/20270727000100_seguridad_funciones.sql`
Reversión: `supabase/revertir/20270727000100_seguridad_funciones.sql`
Prueba: `supabase/tests/294_seguridad_funciones.sql` (y `294_pre_permisos_produccion.sql`, que reproduce los permisos de producción en la base local)

## Por qué

La app del chofer entra con **inicio de sesión anónimo**: cualquiera puede conseguir una sesión con el rol `authenticated`.
Por eso toda función `SECURITY DEFINER` que ese rol puede ejecutar tiene que revisar por dentro quién llama.

En Supabase, toda función nueva del esquema `public` queda ejecutable por `anon` y `authenticated` con un permiso
explícito (privilegio por defecto). Varias migraciones solo hicieron `revoke ... from public`, que en Supabase **no**
quita ese permiso. La base de prueba local no tenía ese privilegio por defecto y por eso las pruebas no lo veían.

## Cómo se revisó

1. Lista real de producción (solo lectura): 513 funciones `SECURITY DEFINER` ejecutables por `authenticated`
   (522 contando 9 disparadores, que no se pueden llamar directamente) y 14 ejecutables por `anon`.
2. En una base local con todas las migraciones, cada una de las 513 se llamó con una **sesión anónima**
   (`is_anonymous = true`) y datos reales de prueba. Resultado: 299 rechazaron con 42501, 55 con un mensaje de permiso
   («Solo …», «No tiene acceso…») y 159 respondieron. Se leyó el código de esas 159.
3. Para cada función sin validación se buscó quién la llama: el panel, la app del chofer, las funciones Edge,
   otras funciones de la base (y si esas corren como dueño o como quien llama), políticas, vistas y restricciones.

Criterio aplicado (el de la revisión):
- **Solo se usa por dentro** → se quita EXECUTE a `public`, `anon` y `authenticated`. Las funciones que las llaman
  son `SECURITY DEFINER` y corren como dueño, así que siguen funcionando.
- **La llama el panel** → se añade al inicio la validación de rol (errcode 42501).
- **Lectura de un ajuste o un permiso del propio usuario**, que además usan flujos del chofer, del operador de transbordo
  o del cliente → se deja igual (ver la tabla 3).

## 1 · Sin EXECUTE para la API (solo se usan por dentro)

| Función | Qué exponía o hacía | Quién la usa |
|---|---|---|
| `wa_unir_por_contacto(uuid)` | **Escribía** en `wa_conversaciones` (unía chats a un cliente) | cliente_contacto_guardar, prospecto_contactos_al_cliente |
| `tarea_a_cotizacion(uuid, timestamptz)` | **Escribía** en `cotizaciones` (próximo seguimiento) | tarea_guardar, tarea_hecha, tarea_posponer, tarea_cancelar |
| `tarea_titulo_cotizacion(cotizaciones)` | Nombre de cualquier cliente | tarea_desde_cotizacion |
| `tarea_responsable_valido(uuid)` | Si un usuario es comercial activo | tarea_guardar |
| `mision_de_envio(uuid)` | Id de la misión de un envío | 14 funciones de Programa |
| `transbordo_de_envio(uuid)` | Lugar de transbordo de un envío | pedir_camiones, resumen_programa… |
| `ultimo_tramo_envio(uuid)` | Tramos de un envío | seguimiento_pedido_publico |
| `saldo_silo(uuid)` | **Kilos en un silo** | conteo_silos, registrar_conteo_silo |
| `descuento_tabla(uuid, text, numeric)` | Tabla de descuentos de recepción | registrar_recepcion, registrar_salida_recepcion |
| `grado_recepcion(uuid, jsonb)` | Tabla de castigos de recepción | problemas_recepcion, registrar_salida_recepcion, alarmas |
| `horas_bloqueo(uuid)` | Horas de bloqueo de un camión | eventos_transportistas |
| `inspeccion_aprobada(uuid)` | Resultado de inspección | cerrar_carga y disparadores |
| `estiba_cerrada(date, uuid)`, `estiba_pagada(date, uuid)` | Estado de pago de una cuadrilla | funciones de estiba |
| `pago_estiba_json(date, uuid)`, `pagos_anulados_estiba(date, uuid)` | (ya filtraban por costos) | liquidacion_estiba |
| `rojo_fenol_pendiente(uuid)` | Estado de un lote | registrar_rojo_fenol, requisitos_liberar |
| `contrato_a_precio_lista(uuid)` | Si una cotización va a precio de lista | emitir_contrato |
| `total_cotizacion(uuid)`, `precio_neto_cotizacion(uuid)` | (ya filtraban por precio; nadie las usa) | — |
| `producto_plantilla(uuid)` | Producto base | funciones de calidad y COA |
| `tolerancia_pedido(uuid)` | Tolerancia de un pedido | funciones de pedidos y programa |
| `sumar_dias_habiles`, `es_dia_carga`, `unidades_por_tonelada`, `tipo_tarifa_valido`, `responsable_sugerido_novedad` | Cálculos | funciones de cotización, plazo, costos y novedades |
| `wa_horario_texto`, `wa_fuera_horario_texto`, `wa_ausente`, `wa_responsable_actual`, `wa_suplente` | Horario y ausencias del equipo de WhatsApp | funciones de la bandeja |
| `config_numero(text, numeric)` | **Cualquier ajuste numérico** de configuracion | diferencia_turno, turnos_plazo_registro |
| `tolerancia_entrega_pct()`, `ajustes_cumplimiento()`, `alarmas_en_silencio(timestamptz)` | Ajustes | reportes, operador, alarmas |

## 2 · Con validación de rol (las llama el panel)

| Función | Validación nueva | Pantalla |
|---|---|---|
| `config_comercial(text)` | `es_personal()` (igual que la política de la tabla `configuracion`) | Cotizaciones, firmantes, fichas, COA |
| `tara_habitual_placa(text, uuid)` | `lee_planta()` | Producción → Recepciones → salida |
| `cotizacion_pedidos_activos(uuid)` | personal que puede ver los precios de esa cotización | Ficha de la cotización |
| `siguiente_numero_proforma()` | `es_personal()` | Cotizaciones → configuración |
| `sugerir_codigo_muestra()` | `es_personal()` | Almacén → ficha del camión |
| `dias_anticipacion_camiones()` | `es_personal()` | Programa |
| `wa_avisos_estado()` | `es_personal()` (devolvía ids del equipo y la configuración de avisos) | WhatsApp → Reglas |

Las llamadas internas sin sesión de la API (tareas programadas, service_role, SQL Editor) no se bloquean
(`es_llamada_interna()`).

Política `contrato_reglas_leer`: de `true` a `es_personal()`.

## 3 · Se dejan igual (y por qué)

- **Permisos del propio usuario** (`es_personal`, `puede_*`, `tiene_perfil`, `ve_*`, `*_propio`, `wa_puede_*`, `mi_viaje`,
  `mi_operador`…): responden sobre quien llama; las usan las políticas.
- **Ya filtran por rol** y devuelven vacío o nulo a quien no tiene permiso (`cuotas_cxc`, `rutas_para_mapa`,
  `politicas_panel`, `imagen_firma_*`, `tara_habitual`, `wa_equipo`…).
- **Ajustes de sí/no o valores públicos** que también usan flujos del chofer, del operador de transbordo o del cliente
  (validarlos rompería esos flujos): `cierre_fotos_obligatorias`, `inspeccion_obligatoria`, `estiba_cuadrilla_obligatoria`,
  `lotes_bloquear_no_liberado`, `alarmas_fuera_oficina`, `tolerancia_transbordo_pct` (pantalla del operador),
  `turnos_plazo_registro` (la usa una función que corre como quien llama), `parametros_eta` (promedios de viaje; la usan el
  chofer al salir y el enlace del cliente), `tipo_cambio_usd` y `tipo_cambio_del_dia` (dato público del BCB),
  `lugar_precio_habitual` (id de un lugar), `wa_turno_de` (ids del turno de WhatsApp; la usan disparadores de la bandeja),
  `alarmas_vapid_publica` (clave pública por diseño).
- **Del chofer** (validan el código de invitación o la sesión del teléfono): `activar_invitacion`, `estado_activacion`,
  `chofer_puede_subir_entrega`.

## 4 · Las 14 funciones que puede ejecutar `anon`

| Función | Valida | Decisión |
|---|---|---|
| `seguimiento_publico`, `seguimiento_pedido_publico`, `seguimiento_eta_publico` | Enlace de 32 caracteres, activo y vigente | Se mantiene |
| `seguimiento_documentos_resumen` | Enlace válido (`enlace_cliente_valido`) | Se mantiene |
| `seguimiento_documentos_publico` | Enlace válido + PIN (5 intentos, bloqueo 15 min) | Se mantiene |
| `pase_documento_vigente` | Ruta exacta con pase de 2 min y enlace activo | Se mantiene |
| `contrato_por_enlace`, `contrato_pdf_por_enlace`, `firmar_contrato_cliente` | Enlace de 32 caracteres no anulado y vigente | Se mantiene |
| `verificar_contrato` | Código de verificación del contrato (QR) | Se mantiene (pública por diseño) |
| `enlace_app_chofer` | — (enlace de instalación de la app) | Se mantiene (pública por diseño) |
| `empresa_publica` (Fase 0 B) | — (solo nombre corto, razón social y logo de la empresa) | Pública por diseño |
| `resumen_programa` | Ya exigía `es_personal()` | **Se quita a anon** |
| `generar_pin_enlace` | Ya exigía `puede_editar()` | **Se quita a anon** |
| `tipos_cambio_anotar` | Es un disparador (no se puede llamar) | **Se quita a anon y authenticated** |

## Cómo aplicar y revertir

- Aplicar: SQL Editor → pegar `20270727000100_seguridad_funciones.sql` → Run. No toca datos.
- Revertir: pegar `supabase/revertir/20270727000100_seguridad_funciones.sql` → Run. Vuelve exactamente a como estaba
  (incluido lo inseguro).
- Comprobar después de aplicar (debe dar 11 filas, todas públicas por enlace o código):
  `select proname from pg_proc where pronamespace = 'public'::regnamespace and prosecdef and has_function_privilege('anon', oid, 'execute');`

## Corrección 20270728000100 (wa_avisos_estado)
Al aplicar 20270727000100 en producción, `wa_avisos_estado()` quedó sin el control de personal: su cuerpo
estaba guardado con saltos de línea de Windows (`\r\n`) y el reemplazo solo buscaba `\n`. La migración
`20270728000100_seguridad_wa_avisos.sql` acepta ambos saltos y se detiene con error si no logra agregar el control.
- Aplicar: SQL Editor → pegar el archivo → Run.
- Comprobar: `select position('exigir_permiso' in pg_get_functiondef('public.wa_avisos_estado()'::regprocedure)) > 0;` debe dar `true`.
- Revertir: `supabase/revertir/20270728000100_seguridad_wa_avisos.sql`.

## Pruebas de guardia (Fase 0 · A, 12-dic-2026)
Corren en el CI en cada PR; si algo no cumple, el PR queda en rojo y el mensaje dice qué objeto es.

- **Base de datos** — `supabase/tests/900_guardia_seguridad.sql`, al final de `run-local.sh`, dos veces: en la base de
  prueba y en una base armada desde cero con los permisos que Supabase da por defecto (EXECUTE explícito a `anon` y
  `authenticated` en toda función nueva, como en producción). Reglas: RLS en toda tabla de `public`; `search_path` fijo en
  toda `SECURITY DEFINER`; ninguna `SECURITY DEFINER` ejecutable por `anon` fuera de la lista permitida (hoy 12, las de la
  tabla 4 más `contrato_codigo_verificar` de E3); ninguna función que cambie datos ejecutable por `anon`; ninguna vista sin
  `security_invoker`, vista materializada ni tabla foránea de `public` legible por `anon` o `authenticated`; ninguna política
  `using (true)` / `with check (true)` en `public` ni en `storage` para `anon`, `authenticated` o todos. «Sin sesión» no es
  solo `anon`: `supabase/config.toml` permite sesiones anónimas, así que `authenticated` lo obtiene cualquiera sin cuenta.
  Para agregar una excepción: súmela a la lista del archivo **con su motivo**. Una excepción que ya no hace falta también
  hace fallar la prueba.
- **Secretos en el código** — `scripts/guardia-secretos.mjs` revisa todo lo que sigue git (claves de Supabase, incluidos
  los tokens personales `sbp_…`, Anthropic, OpenAI, Google, GitHub, Meta `EAA…`, 360dialog en la cabecera `D360-API-KEY`,
  OpenRouteService, claves privadas, contraseñas en direcciones de base de datos o asignadas a `SUPABASE_DB_PASSWORD`, y
  valores asignados a los secretos del proyecto, también en JSON o en minúscula). Dice cuántos archivos revisó y falla si
  no revisó ninguno. La clave pública `sb_publishable_…` no es secreta y se acepta.
- **Funciones del servidor** — cada función tiene su lógica en `manejador.ts` (sin Deno ni npm) y su prueba en
  `manejador.test.ts`, que comprueba el control de acceso: sin la clave de tarea o la sesión que corresponde, responde
  401/403 sin leer la base ni llamar a servicios externos.
- **Al publicar** `alarmas-push`, `calcular-ruta`, `retencion-fotos`, `whatsapp-enviar`, `whatsapp-media` o
  `whatsapp-webhook` hay que subir **`index.ts` y `manejador.ts`** (y en `whatsapp-enviar`, también
  **`plantillaProforma.ts`**): `index.ts` solo tiene 3 líneas e importa `manejador.ts`; sin él la función no arranca. Vale
  igual con la CLI (`supabase functions deploy <función>` sube la carpeta completa) que con el **conector de Supabase**
  (Claude): ahí cada archivo se envía por separado, así que hay que incluir los dos (o los tres) en la misma publicación.
  `manejador.test.ts` y la carpeta `supabase/functions/_pruebas/` no se suben (son solo pruebas).

### Quién puede llamar a cada función del servidor (en producción todas tienen `verify_jwt = false`: cada una revisa quién llama)
| Función | Acepta | Sin sesión ni clave |
|---|---|---|
| alarmas-push, retencion-fotos, whatsapp-media | Solo pg_cron con `x-clave-tarea` (Vault) | 401 |
| tipo-cambio-bcb | pg_cron con `x-clave-tarea` o administrador con sesión | 401 |
| mercado-sunat, mercado-analisis, wa-analizar | pg_cron con `x-clave-tarea`, clave de servicio o administrador con sesión | 401 |
| calcular-ruta | Sesión de administración o logística; modo «renovar» solo con `x-clave-tarea` | 401 / 403 |
| comprador-ia | Sesión válida (la función la revisa; en producción está con `verify_jwt = false`) + `puede_ver_mercado` | 401 |
| whatsapp-enviar | Panel con sesión + `wa_puede_enviar` y `wa_exigir`; tareas con `x-clave-tarea`; **`contrato_codigo` es pública por diseño** (página /f/ del cliente: la base valida el enlace y limita los pedidos) | 401 / 403 |
| whatsapp-webhook | Cabecera `x-clave-webhook` (360dialog, mínimo 24 caracteres) o firma `x-hub-signature-256` de Meta | 401 |

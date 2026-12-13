# WhatsApp comercial: conexión del número (W1)

Plan aprobado: https://claude.ai/artifact/JLCkikgHEzc9harCe3wzkY

El número comercial actual sigue funcionando en el celular (modo **coexistencia**) y, además,
cada mensaje llega al sistema. Desde ese momento se mide cuánto se tarda en responder, aunque se
conteste desde el celular. La bandeja del panel llega en W2.

## Qué se instala

| Pieza | Dónde |
| --- | --- |
| Tablas `wa_conversaciones`, `wa_mensajes`, `wa_tiempos`, `wa_eventos` | migración `20270217000100_whatsapp_conexion.sql` |
| Horario laboral y alertas | `configuracion`: `whatsapp_horario`, `whatsapp_alerta_min` (15), `whatsapp_escalar_min` (30) |
| Función que recibe los avisos | `supabase/functions/whatsapp-webhook` |
| Reversión | `supabase/revertir/20270217000100_whatsapp_conexion.sql` (se detiene si ya hay conversaciones) |

Quién ve las conversaciones: administración y gerencia, todas; cada comercial, las de sus
clientes, las asignadas a él y los números nuevos sin asignar. Logística y almacén, ninguna.

## Pasos de conexión (una sola vez)

1. **Requisitos.** Portafolio de Meta Business de Industrias Reynales creado (la verificación
   puede estar en curso). App WhatsApp Business del celular comercial actualizada y con al menos
   7 días de uso.
2. **Secreto del webhook.** En Supabase → Edge Functions → Secrets, crear
   `WHATSAPP_WEBHOOK_CLAVE` con una clave larga al azar (32 caracteres o más).
3. **Publicar la función** `whatsapp-webhook` (sin verificación JWT). Su dirección es
   `<direccion-del-proyecto>/functions/v1/whatsapp-webhook`, donde `<direccion-del-proyecto>` es la
   dirección de la base en la que se conecta WhatsApp (`https://<referencia>.supabase.co`). Se ve en
   Supabase → Project Settings → API → Project URL, o en el SQL Editor con
   `select public.url_proyecto();`. Cada base tiene la suya: no copie la de otra base.
4. **Cuenta 360dialog.** Registrarse en 360dialog (plan Regular) y elegir conectar un número
   existente de la app WhatsApp Business (**coexistencia**). Se escanea un código QR con el celular
   comercial y se acepta compartir el historial de chats (hasta 6 meses).
5. **Clave de 360dialog.** En el panel de 360dialog, generar la API key del número. Guardarla en
   Supabase como secreto `D360_API_KEY` (se usa desde W2 para responder desde el panel).
6. **Registrar el webhook** con la dirección del paso 3 y la cabecera propia
   `x-clave-webhook: <la clave del paso 2>`:

   ```
   POST https://waba-v2.360dialog.io/v1/configs/webhook
   D360-API-KEY: <clave del paso 5>
   {"url": "<direccion-del-proyecto>/functions/v1/whatsapp-webhook",
    "headers": {"x-clave-webhook": "<clave del paso 2>"}}
   ```
7. **Probar.** Escribir al número comercial desde otro celular y responder desde el celular
   comercial. En el SQL Editor:

   ```sql
   select telefono, nombre_perfil, pendiente_desde, ultimo_saliente_en from wa_conversaciones order by actualizado_en desc limit 5;
   select * from wa_resumen_tiempos((now() at time zone 'America/La_Paz')::date - 7, (now() at time zone 'America/La_Paz')::date);
   select recibido_en, error from wa_eventos order by id desc limit 5;
   ```

## Qué se mide

- `wa_tiempos`: una fila cada vez que un cliente esperó respuesta, con minutos de reloj y minutos
  dentro del horario laboral (lunes a viernes 8:00–18:00, sábado 8:00–12:00, sin feriados).
- `wa_resumen_tiempos(desde, hasta)`: respuestas, mediana y percentil 90 en minutos laborales,
  porcentaje dentro de la meta de 15 min, conversaciones sin respuesta y la espera más antigua.
- Una reacción del cliente (👍) no cuenta como mensaje que espera respuesta.
- El historial importado se guarda pero no cuenta en los tiempos. Desde W1.1, todo lo que llega en
  el campo `history` (incluidos los adjuntos que llegan como `messages` o `message_echoes`) es
  historial, y las conversaciones que solo tienen historial quedan `archivada` (el comercial no las ve
  como «sin asignar»).
- Ediciones y borrados (W1.1) se aplican al mensaje original (`editado_en`, `texto_original`,
  `borrado_en`) y no abren espera.

## Adjuntos (W1.1)

- Cada adjunto entra con `media_estado = 'pendiente'`. La función `whatsapp-media` (pg_cron
  `wa-adjuntos-5-min`) los baja con el secreto `D360_API_KEY` al almacenamiento privado `whatsapp`
  (`<conversación>/<mensaje>.<ext>`). Meta los guarda solo 7 días: después quedan `no_disponible`.
- Revisar la cola:

  ```sql
  select media_estado, count(*) from wa_mensajes where media_id is not null group by 1;
  select momento, tipo, media_error from wa_mensajes where media_estado = 'fallido' order by momento desc limit 10;
  ```

## Reglas de atención (W2a)

Plan de entregas W2: https://claude.ai/artifact/UHGbDg9R4Lgou3UThHF7RL. Migración
`20270422000100_whatsapp_w2a.sql` (reversión en `supabase/revertir/`). Sin pantallas: la bandeja
llega en W2b.

| Regla | Dónde |
| --- | --- |
| Turno por día (responsable y respaldo): Isabel lun/mié/vie, Rosalia mar/jue/sáb | `wa_turnos`, `wa_guardar_turno` |
| Cambio de turno por un día | `wa_turno_cambios`, `wa_guardar_cambio_turno` |
| Botón «Ausente»: lo nuevo y las alertas pasan al respaldo | `wa_ausencias`, `wa_marcar_ausente` |
| Número nuevo (o archivado que vuelve) va a quien está de turno; el de un cliente, a su comercial | disparador `wa_conversacion_antes` |
| Historial de asignaciones (automática, cliente, tomar, pasar) | `wa_asignaciones` |
| Tipo de contacto; proveedor, interno y otro no cuentan ni avisan | `wa_conversaciones.tipo_contacto` |
| Notas internas (nunca se envían) | `wa_notas`, `wa_agregar_nota` |
| Aviso a los 15 min a quien atiende; escalada a los 45 min a Rosalia, o a Ronald si es de ella, si ella está de turno o ausente | `wa_alertas`, `wa_revisar_alertas` (pg_cron `wa-alertas-1-min`) |
| Respuesta útil: ni el mensaje fuera de horario ni solo frases de espera | `wa_es_util`, `wa_tiempos.util_en`; frases en `configuracion.whatsapp_frases_espera` |

Revisar:

```sql
select dia, responsable, respaldo from wa_turnos order by dia;
select nivel, destinatario, creado_en, resuelta_en from wa_alertas order by id desc limit 10;
select * from wa_resumen_tiempos((now() at time zone 'America/La_Paz')::date - 7, (now() at time zone 'America/La_Paz')::date);
```

## Si algo falla

- `wa_eventos` guarda una copia de cada aviso por 30 días; si no se pudo procesar, la columna
  `error` dice por qué. El proveedor reintenta y los mensajes no se duplican.
- Si la función responde 401, la cabecera `x-clave-webhook` no coincide con el secreto.
- En coexistencia, la app del celular debe abrirse al menos cada 13 días y WhatsApp Web queda
  desvinculado.

## Bandeja en el panel (W2b)

- **Dónde:** Comercial → WhatsApp (`/comercial/whatsapp`). La ven administración, gerencia y comercial.
- **Lista:** primero lo que espera respuesta (cronómetro en minutos de horario laboral: oro desde 15, rojo desde 45),
  después lo más reciente. Filtros Sin responder, Mías, Sin asignar, Todas y Archivo (historial); buscador por nombre,
  número o cliente. Proveedores, internos y «otro» aparecen apagados y no cuentan para la meta.
- **Conversación:** mensajes y notas internas en orden; los adjuntos se abren con un enlace temporal (60 s) del
  almacenamiento privado `whatsapp`. Acciones: Tomar conversación, Pasar a, tipo de contacto, unir a un cliente y
  nota interna. **Responder desde el panel llega en W2c**: hasta entonces se responde desde el celular de la oficina.
- **Turno y avisos:** la cabecera muestra quién está de turno y su respaldo, y el botón «Ausente». Los avisos 15/45
  salen como franja en todo el panel, con un sonido y, si se permite, notificación del navegador (solo con el panel abierto).
- **Migración `20270424000100_whatsapp_w2b`** (solo funciones de lectura, sin tablas): `wa_equipo()`,
  `wa_estado_bandeja()`, `wa_esperas()` y `wa_ultimos_mensajes(ids)`. Reversión en `supabase/revertir/`.

## Responder desde el panel (W2c)

- **Función `whatsapp-enviar`** (360dialog, `POST https://waba-v2.360dialog.io/messages`, cabecera `D360-API-KEY`).
  Acciones: `texto` (ventana de 24 h abierta), `plantilla` (aprobada por Meta, con datos `{{1}}…`), `plantillas`
  (lista de aprobadas, `GET /message_templates`) y `fuera_horario` (pg_cron cada minuto, cabecera `x-clave-tarea`).
  En coexistencia lo enviado aparece también en la app WhatsApp Business del celular de la oficina.
- **Modo de envío** (`whatsapp_envio_modo`): `prueba` al aplicar (solo administración), `activo` (equipo) o `apagado`.
  Lo cambia administración en la bandeja → Configurar.
- **Mensaje fuera de horario** (`whatsapp_fuera_horario_activo`, apagado al aplicar): una vez cada 12 h por
  conversación, solo en los 30 min después del mensaje del cliente; no cuenta como respuesta. Al encenderlo, apagar
  ese mismo día el mensaje de ausencia de la app WhatsApp Business.
- Lo enviado se guarda con `wa_registrar_envio` (origen `panel`, quién lo envió, plantilla). El estado llega por el
  webhook; si WhatsApp no lo entrega, la burbuja dice por qué y ofrece «Reintentar».
- **Migración `20270425000100_whatsapp_w2c`**; reversión en `supabase/revertir/` (no borra mensajes enviados).

## Celular, Reglas de atención, respuestas rápidas y prospecto (W2d)

- **Reglas de atención** (`/comercial/whatsapp/reglas`): horario por día, responsable y respaldo de turno, minutos de
  aviso y escalada, a quién se escala, texto y encendido del mensaje fuera de horario, cambios de turno por un día,
  tipos de contacto, plantillas de Meta con su estado (aprobada, en revisión, rechazada) y respuestas rápidas.
  Cambian administración y gerencia (`wa_guardar_reglas`, `wa_guardar_turno`, `wa_guardar_respuesta`); el resto lo ve.
- **Respuestas rápidas** (`wa_respuestas_rapidas`): se insertan con un clic al responder y se pueden editar antes de
  enviar; `{nombre}` y `{yo}` se reemplazan. «+ Precio de lista» inserta el precio vigente de Precios (por producto,
  Incoterm y lugar), nunca escrito a mano.
- **Prospecto rápido** (`wa_prospectos`, `wa_guardar_prospecto`): empresa, país, camiones al mes, producto,
  temperatura (caliente, calificado, por aclarar) y nota. Guardarlo marca la conversación como prospecto si no tiene
  cliente. W3 (prospectos) lo amplía.
- **Celular:** cabecera corta con «Abierto · turno», franja con la conversación que más espera, sin indicadores;
  conversación a pantalla completa con «Mía» y franja verde «Respondida a las…» al responder.
- La función `whatsapp-enviar` deja ver todas las plantillas (con su estado) a quien atiende, aunque el envío siga en prueba.
- **Migración `20270427000100_whatsapp_w2d`**; reversión en `supabase/revertir/` (se detiene si ya hay prospectos guardados).

## Prospectos y «Cotizar» (W3a)

Plan W3 aprobado por Ronald el 2026-12-04 con las 6 decisiones recomendadas; diseño «W3 - prospectos lista» y
«W3 - ficha del prospecto» (lienzo «WhatsApp comercial» en Subframe).

- **Tablas:** `prospectos` (empresa, NIT, país, ciudad, origen, producto, camiones al mes, Incoterm, lugar,
  temperatura, etapa, motivo de pérdida, responsable, cliente y conversación), `prospectos_contactos` (uno principal) y
  `prospectos_historial`. Nadie escribe directo: todo pasa por las funciones `prospecto_*`.
- **Quién ve:** administración y gerencia todos; el comercial los suyos y los sin asignar (igual que WhatsApp).
  Administración y gerencia cambian el responsable (`prospecto_asignar`); el comercial toma los sin asignar (`prospecto_tomar`).
- **Etapas:** nuevo → contactado → calificado → cotizado → ganado; perdido con motivo fijo (precio, plazo de entrega,
  calidad o especificación, sin respuesta, compró a otro, otro) y nota. Se puede reabrir; queda en el historial.
- **«Cotizar»** (`prospecto_cotizar`): crea el cliente con empresa, NIT, país (Bolivia, Perú o Chile) y contacto
  principal, o usa el que ya tiene ese NIT; une sus conversaciones de WhatsApp (por la conversación y por el teléfono
  de sus contactos) y abre `/pedidos/cotizaciones/nueva?prospecto=…` con cliente, contacto, Incoterm, lugar, producto
  y volumen (camiones × 29 t) puestos. El comercial de un cliente lo sigue asignando el administrador.
- **Revisión diaria** (`prospectos_revisar`, cron `prospectos-revisar-diario` a las 07:00 La Paz): cotizado → ganado
  con el primer pedido del cliente; 15 días sin movimiento se marcan en rojo; a los 60 días pasan solos a «perdido:
  sin respuesta» (cuenta también el último mensaje de su conversación).
- **Duplicados:** la ficha avisa (no bloquea) si hay un cliente o prospecto con el mismo NIT, nombre o teléfono.
- El **prospecto rápido** de WhatsApp ahora escribe en `prospectos`; los de `wa_prospectos` se copiaron (esa tabla
  queda sin uso, no se borra).
- **Migración `20270430000100_prospectos_w3a`**; reversión en `supabase/revertir/` (se detiene si hay prospectos
  nuevos; los clientes creados con «Cotizar» se quedan). Prueba `supabase/tests/210_prospectos_w3a.sql`.

## Contactos del cliente y «Clasificar conversaciones» (W3b)

Diseño «W3 - clasificar conversaciones» (lienzo «WhatsApp comercial» en Subframe), plan W3 aprobado el 2026-12-04.

- **Contactos del cliente** (`clientes_contactos`): varias personas por cliente, una principal; un número es contacto
  de un solo cliente. Se ven y editan al editar un cliente en Catálogos → Clientes (`cliente_contacto_guardar`,
  `cliente_contacto_quitar`; administración, gerencia, logística y el comercial del cliente). Al aplicar la migración
  se copian el contacto y WhatsApp que ya tenía cada cliente; al «Cotizar» un prospecto, sus contactos pasan al cliente.
- **Unión automática:** si escribe un número que es contacto de un cliente (completo o guardado sin código de país),
  la conversación se une sola a ese cliente y va a su comercial (`wa_conversacion_a_contacto`,
  `wa_conversaciones.unida_por_contacto_en`). Al agregar un contacto se unen también las conversaciones que ya existían.
- **Clasificar** (`/comercial/whatsapp/clasificar`, botón «Clasificar» en la bandeja): muestra una conversación sin
  tipo con sus 3 últimos mensajes y las opciones Prospecto (crea la ficha), Cliente (elige el cliente; el número queda
  como su contacto), Proveedor o transportista, Interno y Otro; teclas 1 a 5 en computadora; «Archivar» y «Saltar».
  Incluye las conversaciones del historial importado. El comercial ve solo las suyas y las sin asignar que no están
  en el archivo; administración y gerencia ven todas.
- **Archivar en bloque** (`wa_inactivas`, `wa_archivar_inactivas`): solo administración y gerencia, con confirmación;
  conversaciones sin mensajes hace más de 6 meses y sin mensaje pendiente. No se borra nada y vuelven solas a la
  bandeja si escriben de nuevo.
- **Migración `20270503000100_whatsapp_w3b`**; reversión en `supabase/revertir/` (se detiene si hay contactos cargados por
  el equipo; las uniones y archivos se quedan). Prueba `supabase/tests/213_whatsapp_w3b.sql`.

## Tareas de seguimiento (W3c)

Diseño «W3 - mis tareas» (lienzo «WhatsApp comercial» en Subframe), plan W3 aprobado el 2026-12-04.

- **Mis tareas** (`/comercial/tareas`, menú Comercial): grupos Vencidas, Hoy (las hechas tachadas con su resultado; la
  que toca «ahora» en dorado) y Próximas. «Hecha…» abre el panel «¿Qué pasó?»: resultado y siguiente paso con fecha
  (atajos Mañana, En 3 días, Próxima semana o «Sin siguiente»). «Posponer 1 h» mueve la tarea y vuelve a avisar.
- **Quién ve:** cada comercial sus tareas; administración y gerencia todas, con selector de persona y la tarjeta
  «Equipo hoy» (hechas de hoy y vencidas por persona, `tareas_equipo_hoy`). El comercial solo se asigna tareas a sí mismo.
- **Prospectos:** la ficha tiene «Próximo paso» (tareas pendientes y «+ Agregar tarea»); la lista muestra la primera
  tarea pendiente en la columna «Próximo paso». Crear, cerrar o cancelar una tarea queda en el historial del prospecto
  y cuenta como movimiento (reinicia los 15/60 días).
- **Cotizaciones:** la fecha «próximo seguimiento» crea la tarea de su comercial («Seguimiento cotización 138/26 ·
  cliente»); si la fecha cambia, la tarea se mueve; se cancela si se borra la fecha o la cotización queda aprobada,
  perdida o reemplazada (la versión nueva trae su propia tarea). Al cerrar o posponer la tarea, la cotización toma la
  nueva fecha. Al aplicar la migración se crean las tareas de las cotizaciones abiertas que ya tenían fecha.
- **Aviso en el panel** (`AvisosTareas`, cada minuto): «Ahora, 15:00: … · Abrir · Posponer 1 h» para las tareas que
  vencieron en las últimas 12 horas; suena una vez (`tarea_avisada`) y sale como notificación del navegador si se
  permitió. Solo con el panel abierto (decisión 5): no hay avisos al celular.
- **Migración `20270505000100_tareas_w3c`** (tabla `tareas_comerciales`, funciones `tarea_*`, disparador
  `tareas_desde_cotizacion`); reversión en `supabase/revertir/` (se detiene si hay tareas del equipo; la fecha de cada
  cotización se queda). Prueba `supabase/tests/215_tareas_w3c.sql`.

## PDF de la proforma (W4a)

- Al **emitir** una cotización (o cuando gerencia la **autoriza**), el panel arma en el servidor el PDF de la proforma
  en formato Reynales, con la **ficha técnica** de cada producto como hoja anexa, y lo guarda como **copia fija** en
  el almacenamiento privado «comercial» (`cotizaciones/<id>/Proforma-NNN-AA[-vN]-….pdf`).
- Queda registrado en `documentos_comerciales` con el tipo `proforma_emitida` (función `registrar_proforma_emitida`):
  una sola copia vigente por cotización; cada versión nueva tiene la suya. **No cuenta como constancia** de aprobación
  del cliente (esa sigue siendo la proforma firmada, el correo o la captura) y nadie puede subir ese tipo a mano.
- La ficha de la cotización muestra **Descargar PDF** arriba y la tarjeta **Proforma en PDF** (Ver / Descargar, tamaño,
  huella SHA-256 y qué hoja es cada cosa). La vista imprimible sigue disponible como «Vista para imprimir».
- Si una cotización emitida no tiene copia (emitida antes de W4a, o falló al guardar), **Generar PDF** la crea y la
  guarda. Quien ve precios pero no sube documentos del cliente (gerencia) recibe el PDF sin guardarlo.
- Solo el **administrador** anula la copia fija (por ejemplo, para regenerarla tras corregir datos de la empresa).
- Librería: `@react-pdf/renderer` (Node, sin navegador); código en `apps/despacho/src/lib/pdf/`.
- Migración `20270508000100_proforma_pdf_w4a.sql`, reversión en `supabase/revertir/`, prueba `218_proforma_pdf_w4a.sql`.
  La reversión se detiene si ya hay PDF registrados.

## Proforma por WhatsApp con «Acepto» y «Consulta» (W4b)

- En la ficha de una cotización **enviada** y vigente aparece **Enviar por WhatsApp**: se elige un **contacto del
  cliente** (Catálogos → Clientes; el principal primero) y se ve lo que recibirá.
- Envía la función `whatsapp-enviar` (acción `proforma`): toma el PDF fijo de W4a con un enlace firmado y manda
  - **dentro de 24 h** del último mensaje del contacto: mensaje interactivo con el PDF, el texto (E9: saludo con total y validez,
    y una línea por dato: productos y toneladas, Incoterm y lugar, puerto de embarque y plazo de despacho) y dos botones
    «Acepto la proforma» / «Tengo una consulta» (sin costo);
  - **fuera de 24 h**: la plantilla de utilidad **`proforma_reynales`** (nombre en `configuracion.whatsapp_plantilla_proforma`).
- Puede enviar quien ve el precio (administración, gerencia, comercial del cliente) y respeta el modo de prueba.
- Cada envío queda en `cotizacion_envios_wa` y en el historial «Proforma por WhatsApp» de la ficha (entregada, leída).
- Cuando el cliente pulsa un botón, el disparador `wa_proforma_respuesta` (sobre `wa_mensajes`) decide. Desde E8 reconoce la respuesta
  por el identificador del botón (`wa_mensajes.boton_id`: id `acepto`/`consulta` del botón interactivo o payload de la plantilla)
  y usa el texto del botón solo como respaldo:
  | Respuesta | Resultado |
  |---|---|
  | «Acepto» dentro de la validez, desde un contacto del cliente | Cotización **aprobada** (tipo `whatsapp`), respuesta automática de agradecimiento y tarea «generar pedido» |
  | «Acepto» después de la validez o en una versión reemplazada | No se aprueba; respuesta automática y tarea para hoy |
  | «Tengo una consulta» | Tarea «Responder consulta»; la conversación queda pendiente (cuenta el tiempo) |
  | Desde un número que no es contacto del cliente | No se aprueba; solo tarea de aviso |
  Vale la primera respuesta a cada envío, salvo que «Acepto la proforma» después de «Tengo una consulta» sí se procesa (E7); una consulta repetida no crea otra tarea. Las tareas van al comercial de la cotización o del cliente (o a quien envió).
- Las respuestas automáticas las manda el cron **`wa-proforma-1-min`** (acción `proforma_respuestas`).
- Migración `20270509000100_proforma_whatsapp_w4b.sql`, reversión en `supabase/revertir/`, prueba `219_proforma_whatsapp_w4b.sql`.

### Plantilla para Meta: `proforma_reynales`

Crearla en 360dialog (WhatsApp Manager) con categoría **Utilidad**, idioma **Español**:

- Encabezado: **Documento** (el PDF lo pone el panel en cada envío).
- Cuerpo:
  `Estimado(a) {{1}}: le enviamos la proforma N.º {{2}} de Industrias Reynales por {{3}}, válida hasta el {{4}}. Detalle: {{5}}. Si está de acuerdo, pulse «Acepto la proforma». Si tiene dudas, pulse «Tengo una consulta».`
  (E9: `{{5}}` = productos y toneladas, Incoterm y lugar, puerto de embarque y plazo de despacho, en una línea. Una plantilla con solo
  `{{1}}`–`{{4}}` sigue funcionando, sin el detalle.)
- Pie: `Industrias Reynales`
- Botones de respuesta rápida: **Acepto la proforma** y **Tengo una consulta** (con ese texto exacto).

Mientras Meta no la apruebe, solo se puede enviar a contactos que escribieron en las últimas 24 h.

E8: antes de enviar con plantilla, `whatsapp-enviar` revisa que tenga el **PDF como encabezado** y los **dos botones de respuesta
rápida** («Acepto…» y «…consulta»). Si falta algo, avisa y **no envía**. Al enviar, pone el payload `acepto`/`consulta` en cada botón.

## W5a · Contrato con huella, QR y firma de Reynales

- Al aprobarse la proforma (en el panel o con «Acepto» por WhatsApp), el contrato se genera al abrir la ficha: el contenido
  queda congelado en `contratos.contenido` y la base calcula su huella SHA-256. El PDF (contrato + hoja de constancia) se
  dibuja desde ese contenido con las firmas que tenga; la huella no cambia al firmar.
- Firma de Reynales: automática si todas las líneas están a precio de lista o mayor (regla en Cotizaciones → Firmantes);
  si no, el titular o el suplente firman en la ficha con su PIN de 6 números (E13; 3 intentos y bloqueo creciente: 15 minutos, luego 1 hora y después 24 horas; un PIN antiguo de 4 números debe cambiarse antes de firmar).
- Firmantes: el administrador elige titular y suplente (usuarios del panel); cada uno dibuja o sube su firma y pone su PIN.
  La imagen y el PIN están en `firmantes_secretos`, sin acceso directo.
- Verificación pública: `/v/<código>` (QR del PDF) muestra número, partes, huella y estado de las firmas, sin precios.
- Datos del cliente que faltan (dirección, NIT/RUC) crean la tarea «Completar datos del cliente para el contrato».
- La cláusula «Firma» se agrega si la plantilla no trae una: el abogado debe revisarla antes de W5b (firma del cliente).

## W5b · Firma del cliente desde el celular

Cuando el contrato está **firmado por Reynales**, la ficha de la cotización muestra «Enviar el contrato para firmar».
El comercial elige el contacto del cliente (solo contactos con WhatsApp de Catálogos → Clientes) y el sistema envía:

- Dentro de las 24 h: el PDF del contrato con el botón **Revisar y firmar** (sin costo).
- Fuera de las 24 h: la plantilla `contrato_reynales` (abajo).

El botón abre `/f/<enlace>`, una página pública sin sesión, en 3 pasos: 1 revisar el contrato (o abrir el PDF), 2 firmar con el dedo,
3 confirmar. El enlace es **personal y de un solo uso**, vence a los **7 días** y deja de servir si se envía otro (reenviar). Se guardan la
imagen de la firma, el nombre y cargo del contacto registrado, su número, la IP y el navegador; todo sale en la hoja de constancia.

Al firmar, el contrato pasa a **Firmado por ambas partes** (cumple el requisito para generar el pedido) y la **copia final** se envía sola
por WhatsApp en menos de un minuto (tarea `wa-contrato-copia-1-min`). Si falla 3 veces, queda «no se pudo enviar» en la ficha y el
comercial recibe la tarea «Enviar la copia firmada del contrato».

**Respaldo en papel:** si el cliente imprime, firma y manda la foto por WhatsApp, la ficha muestra la tarjeta
«Respaldo: foto del contrato en papel». El panel lee el QR de la foto: si es de este contrato dice «QR correcto»; si no se puede leer,
el comercial compara número y huella a ojo. Al confirmar, el contrato queda firmado (modo papel) y también se envía la copia final.

### Plantillas para Meta (categoría **Utilidad**, idioma **Español**)

`contrato_reynales` (envío del enlace fuera de las 24 h):

- Encabezado: **Documento** (el PDF lo pone el panel).
- Cuerpo:
  `Estimado(a) {{1}}: le enviamos el contrato N.º {{2}} de Industrias Reynales, ya firmado por nuestra parte. Para firmarlo desde su celular, abra este enlace personal de un solo uso: {{3}} (vence el {{4}}).`
- Pie: `Industrias Reynales`

`contrato_copia_reynales` (copia final fuera de las 24 h):

- Encabezado: **Documento**.
- Cuerpo:
  `Estimado(a) {{1}}: le enviamos la copia del contrato N.º {{2}} firmado por ambas partes, con su hoja de constancia. Gracias por su confianza.`
- Pie: `Industrias Reynales`

Los nombres se cambian en la tabla `configuracion` (`whatsapp_plantilla_contrato` y `whatsapp_plantilla_contrato_copia`).

### E3 · Identidad al firmar (código por WhatsApp)

Antes de firmar en `/f/<enlace>`, el cliente pide un **código de 6 dígitos** que llega por WhatsApp al mismo número del enlace.
- El código vence a los **10 minutos** y admite **3 intentos**.
- Se puede pedir uno nuevo cada 60 s, con un máximo de 5 por enlace.
- El cliente escribe además su **nombre completo** y su **n.º de documento**, y marca «Declaro que tengo facultad para obligar a <empresa>».

Todo queda en `contrato_firmas_cliente` y en la hoja de constancia. El código se guarda cifrado. En la conversación del panel solo
aparece «🔒 Código para firmar el contrato… (oculto)»: nadie de Reynales lo ve.

Dentro de las 24 h el código va como texto. Fuera de ellas va con la plantilla `codigo_firma_reynales`, que se crea en 360dialog así:
- categoría **Autenticación**, idioma **Español**;
- cuerpo estándar de Meta con el código;
- botón **Copiar código**.

El nombre de la plantilla se cambia en `configuracion` → `whatsapp_plantilla_codigo_firma`. Hay que volver a publicar la función
`whatsapp-enviar` (acción `contrato_codigo`).

## P1 · Solo lo que de verdad espera respuesta

Revisión del 5-dic-2026 (14 «Escalada a Rosalia», de las que solo 2 eran pendientes reales). Migración
`20270528000100_whatsapp_p1`, prueba `238_whatsapp_p1.sql`, reversión en `supabase/revertir/`.

- **Cierre corto del cliente:** «ya», «gracias», «a usted», «sisi», 👍… (hasta 4 palabras, sin «?») que llega hasta
  60 min después de nuestra respuesta no abre espera. La lista está en `configuracion` → `whatsapp_frases_cierre`.
- **No requiere respuesta:** botón en la conversación. Pide un motivo (cerró, llamada, otro número, otro con texto),
  quita la espera, cierra las alertas y deja una nota interna; queda en `wa_sin_respuesta`.
- **Sin clasificar:** recibe el aviso de los 15 min, pero no escala ni sube al centro de alarmas. En «Sin responder»
  se clasifica con un toque (Cliente, Prospecto, Proveedor, Interno).
- **Fuera de horario:** lo que llegó sin minutos laborales sale en «Pausadas hasta lun 8:00» (gris), con la franja
  «no corre el tiempo». `wa_proxima_apertura()` da la hora.
- **Escalada real:** la etiqueta sale de `wa_alertas` («Escalada a Ronald · sáb 10:51»), vía `wa_esperas()`.
- **Sin responsable:** cada minuto, lo que espera sin responsable pasa a quien está de turno.
- **Respuestas automáticas** (proforma aceptada, copia del contrato): cierran la espera, pero no cuentan como respuesta
  del equipo. Hay que publicar `whatsapp-enviar` (verify_jwt false) después de aplicar la migración.

## A1 · Análisis 24/7 con IA y horario con almuerzo (2026-12-06)

Plan A1–A3 aprobado por Ronald el 2026-12-05 (las 7 decisiones como se recomendó). La IA **lee y clasifica**; nunca responde al cliente.

- **Horario con tramos**: `whatsapp_horario` acepta varios tramos por día (`{"1": [["08:00","12:00"],["14:00","18:00"]]}`); el formato anterior sigue valiendo. Cargado: lunes a viernes 8–12 y 14–18, sábado 8–12. El almuerzo, la noche y el domingo no cuentan espera ni mandan avisos (`minutos_laborales`, `wa_en_horario`, `wa_proxima_apertura`, `wa_periodo_cerrado`).
- **Análisis** (`wa_analisis`): cada ráfaga de mensajes entrantes (sin mensajes nuevos por 20 s) se manda a la función `wa-analizar` (cron `wa-analizar-1-min`, Claude Opus 5.5, esfuerzo bajo). Guarda resumen, intención, si requiere respuesta, tipo sugerido, confianza, país, idioma y datos para cotizar.
- **Urgente** (regla fija en la base, `wa_analisis_motivo_urgente`): prospecto nuevo que quiere cotizar o comprar, reclamo, o cliente con pedido activo que pregunta por su envío o su pago.
- **Quita la espera sola** solo si es un cierre («gracias», «ok») con confianza ≥ 0,85. «¿Algo está mal? Corregir» la devuelve a pendientes y deja la corrección para medir la calidad.
- **Tipo de contacto**: solo se sugiere hasta el 2-ene-2027; después se pone solo (prospecto, proveedor u otro) con confianza ≥ 0,9. «Cliente» siempre lo confirma una persona.
- **Gasto**: precios por millón de tokens en `configuracion.whatsapp_analisis` (US$ 4 entrada, US$ 20 salida); al llegar al límite del mes (US$ 50) se apaga solo. Interruptor y límite en Reglas de atención (administración y gerencia).
- Usa el secreto `ANTHROPIC_API_KEY` que ya existe para el análisis de mercado.
- Orden de publicación: aplicar `20270530000100_whatsapp_a1.sql` (SQL Editor) → publicar la función `wa-analizar` (verify_jwt false) → fusionar → Netlify → encender en Reglas de atención.
- Reversión: `supabase/revertir/20270530000100_whatsapp_a1.sql`.

## A1b · El análisis lee fotos, PDF y audios (2026-12-06)

- Fotos (JPEG, PNG, WebP, GIF hasta 5 MB) y PDF (hasta 10 MB) nuevos van a Claude junto con los mensajes (máx. 4 por análisis). Lo que leyó queda en `wa_mensajes.media_lectura` («Leído por el análisis» en la conversación) y después va como texto, sin volver a mandar el archivo.
- Audios: la función `wa-analizar` los transcribe con OpenAI `gpt-4o-mini-transcribe` (español) si existe el secreto `OPENAI_API_KEY` (Ronald lo crea en platform.openai.com, con crédito prepago y recarga automática apagada). La transcripción queda en `wa_mensajes.transcripcion`. Sin la clave, el audio sigue «sin escuchar».
- La ráfaga espera a que bajen sus adjuntos (hasta 10 min). La descarga pasa a cada minuto (`wa-adjuntos-1-min`).
- Reglas de atención: el interruptor del análisis ahora es «Encendido / Apagado» con opciones claras.
- Migración `20270601000100_whatsapp_a1b.sql`; reversión en `supabase/revertir/`.

## A1c · Solo se analizan clientes, prospectos y contactos nuevos (2026-12-06)

- `wa_analisis_candidatas` solo toma conversaciones con `tipo_contacto` **cliente**, **prospecto** o **sin clasificar** (así llega un cliente nuevo).
- Compañeros de trabajo (**interno**), **proveedor** y **otro** no se analizan: ni texto, ni fotos, ni PDF, ni audios, y no generan gasto.
- Para excluir a alguien: Comercial → WhatsApp → Clasificar → «Interno».
- Migración `20270602000100_whatsapp_a1c` (solo esa función), prueba 243, reversión en `supabase/revertir/`.

## A2 · Aviso urgente al celular (2026-12-06)

Migración `20270604000100_whatsapp_a2` (prueba `245`, reversión en `supabase/revertir/`). No cambia funciones de Supabase: usa `alarmas-push` (E3).

- **Qué es urgente:** conversación de cliente, prospecto o sin clasificar, pendiente de respuesta, cuyo último análisis (o la corrección del equipo) dice «urgente» y cubre la espera actual. Crea una alarma `whatsapp_urgente` en Pendientes; se cierra sola al responder o al corregir a «No es urgente». La misma espera no vuelve a abrirla.
- **Quién recibe:** en horario, quien tiene asignada la conversación (o gerencia si nadie); a los 30 min laborales, también gerencia (nivel «Escalada»). Almuerzo, noche, domingo y feriados: solo gerencia/administración, con una repetición a los 30 min.
- **Para no molestar:** un aviso por conversación y nivel, al menos 15 min entre avisos de WhatsApp al mismo celular (configuración `whatsapp_avisos`).
- **En la conversación:** «Responder ahora», «Lo veo …» (calla hasta la apertura; en horario, 1 h) y «No es urgente».
- **Reglas de atención → Avisos urgentes al celular:** activar avisos en este celular (ahora también comercial), aviso de prueba, celulares del equipo y cifras de 7 días.

## A3 (reducido) · Resumen de la mañana y «Cotizar con estos datos»

Alcance elegido por Ronald el 2026-12-06, después del informe «¿el A3 duplica lo que ya existe?». La emisión, el envío por WhatsApp y el contrato siguen como en W4 y W5.

- **Resumen de la mañana** (`/comercial/whatsapp/resumen`): lo que llegó desde el último cierre de un día anterior hasta la apertura del día (lunes: desde el sábado 12:00). Cifras (urgentes, quieren cotizar con toneladas pedidas, envío o pago, no requieren respuesta), orden sugerido para atender (urgentes → cotizar con datos completos → cotizar con faltantes → envío/pago → el resto), pendiente por persona y costo del análisis. Se puede ver un día anterior. Gerencia y administración ven todo; comercial, lo suyo y lo sin asignar. No usa IA: se arma con los análisis de A1 (`wa_resumen_manana`).
- **Aviso 7:30** (cron `wa-resumen-730`, lunes a sábado): un solo aviso por mañana a los celulares de gerencia, solo si hay urgentes sin responder o pedidos de cotización (`wa_resumen_avisar`, alarma `whatsapp_resumen`, ya resuelta para que no quede en Pendientes).
- **«Cotizar con estos datos»** (en «Datos para cotizar» de la conversación y en el resumen): abre la «Nueva cotización» de siempre llenada con lo que la IA leyó: producto por nombre, cantidad (camiones × 29 t), presentación, Incoterm (CPT si es Perú y no lo dijo) y lugar habitual, precio de lista vigente. Avisa qué falta y si el lugar que pidió el cliente no es el del Incoterm. Si la conversación es de un prospecto, crea el cliente como «Cotizar» del prospecto.

## Entrega 1 «Avisos confiables» (2026-12-07)

Migración `20270620000100_whatsapp_avisos_confiables` (reversión en `supabase/revertir/`, prueba `261`).

- **Quién recibe fuera de horario** (Reglas de atención → Avisos): lista con casillas (`whatsapp_avisos.reciben`, al inicio solo Ronald). La misma lista recibe el resumen de las 7:30 y las alarmas de la IA. Antes iba a todo gerencia/administración y, por `alarmas_suena_a`, a un administrador no le llegaba.
- **Una sola escalada**: `whatsapp_escalar_min` (30) para bandeja y celular. A los N min pasa a la suplente del día (pareja de turno), a los 2·N a «Después pasa a» (`whatsapp_escalar_a`, Ronald). `wa_alertas.nivel` suma `gerencia`.
- **Urgente ampliado**: cliente con misión o envío programado en los últimos 15 días que pregunta por su envío; cliente que menciona chofer, camión, descarga o frontera.
- **IA**: alarma al 80 % del límite (una por mes), alarma urgente al apagarse por el límite, reencendido automático el día 1 (solo si lo apagó el límite), alarma con 3 fallos seguidos de análisis o de audios (`wa_ia_vigilar`, dentro de `alarmas_encolar_push`).
- **Audios**: `wa-analizar` usa `gpt-transcribe` (respaldo `gpt-4o-mini-transcribe`, que se apaga el 26-feb-2027).
- **Centro de alarmas**: `alarmas-1-min` y `alarmas-resumen-5-min` llaman a `alarmas_sincronizar_cron`, que toma un candado para no correr a la vez.

## Entrega 2 «limpieza» (2026-12-08)

- **Horario único:** el mensaje fuera de horario ya no se escribe a mano. `wa_fuera_horario_texto()` lo arma con
  `whatsapp_horario` y `wa_guardar_reglas` lo guarda en `whatsapp_fuera_horario` cada vez que se guarda el horario
  (el parámetro `p_fuera_texto` se ignora). La IA recibe el mismo horario en los datos (`horario_atencion`); las
  instrucciones de `wa-analizar` ya no tienen horas fijas. Tarea manual: pegar el texto en el mensaje de ausencia de
  la app (botón «Copiar texto» en Reglas de atención).
- **Ningún mensaje sin analizar:** `wa_analisis_candidatas` solo da por analizado lo hecho o en curso. Tras 3 fallos
  la ráfaga no se reintenta sola; queda en `wa_analisis_fallidos()` («Sin analizar» en la bandeja) hasta
  «Reintentar» (`wa_analisis_reintentar`, pone `intentos = 0`) o hasta que el contacto escribe de nuevo, y entonces
  esos mensajes van como nuevos. `wa_analisis_tomar` toma un candado (`pg_try_advisory_xact_lock`).
- **No comerciales sin espera:** el disparador `wa_conversacion_no_comercial` cierra la espera al marcar interno,
  proveedor, transportista u otro (queda en `wa_sin_respuesta` con motivo `no_comercial`) y evita que sus mensajes
  nuevos la abran.
- **Gasto real:** `wa_ia_precio(modelo)` / `wa_ia_costo` cobran al precio del modelo que respondió (se puede corregir
  con `whatsapp_analisis.precios`). Los audios guardan `transcripcion_costo_usd` (OpenAI, por minuto) y
  `wa_analisis_gasto_mes()` suma ambos, así que el límite del mes cuenta los dos.
- La app WhatsApp Business del celular debe abrirse al menos cada **13 días**.

## Atención comercial · PR 1 · Base de datos, funciones y avisos (encargo v3.1, 2026-12-12)

Migración `20271006000100_whatsapp_atencion_comercial` (reversión en `supabase/revertir/`, pruebas `425a`, `425`–`428`).
Reglamento: «Propuesta 3.0» e «Informe Comercial v3.1». No envía mensajes ni cambia la configuración real, salvo
`whatsapp_escalar_min`, que pasa de 60 a 30 (aprobado por Ronald; la reversión lo devuelve).

- **A0 · Minutos de atención:** `wa_sumar_minutos_laborales(desde, minutos)`. Lo que entra fuera de horario empieza a
  contar al abrir el siguiente turno.
- **A1 · El automático del celular no es respuesta:** clave `whatsapp_textos_automaticos` (comienzos de texto) y
  `wa_es_auto_celular`. El mensaje se guarda, pero no cierra la espera ni crea `wa_tiempos`. Los automáticos del
  panel (fuera de horario) tampoco cuentan (`wa_es_automatico`).
- **A1 · Corrección única:** los `wa_tiempos` que terminaron en el automático pasan a `wa_aut_respaldo_tiempos`, y las
  conversaciones cuyo último saliente de los últimos 7 días fue el automático vuelven a esperar desde el primer
  mensaje del cliente posterior a la última respuesta humana (`wa_aut_respaldo_conversaciones`). Al aplicarla, la
  migración imprime cuántas fueron.
- **A1b · Atención útil:** un saludo o «un momento» registra la primera respuesta, pero la espera y el aviso siguen.
  Interruptor `whatsapp_atencion_util`.
- **A2 · Solicitudes** (`wa_solicitudes` e historial): una por consulta de precio, pedido o información, sin
  duplicados. Las abre el análisis de la IA, una llamada o una persona («Nueva solicitud»). La de precio trae su
  tarea «Enviar precio» y su plazo de 2 h de atención (`whatsapp_plazo_precio_min`). Solo «Pedir un dato» pausa el
  plazo; se reanuda con el saldo cuando el cliente responde. La proforma enviada por WhatsApp la deja en «precio
  enviado»; si el proveedor la rechaza después, se reabre y aparece la tarea «Reenviar la proforma». Ningún cierre
  pasa sin motivo. Con una solicitud abierta no se archiva. Interruptor `whatsapp_solicitudes_activo`.
- **A3 · Relevo único al minuto 20** (`whatsapp_relevo_min`, `whatsapp_relevo_a`): pasa a la primera de la lista que
  esté activa, no ausente y con avisos en el celular; una sola vez por espera; el plazo conserva la hora inicial.
  Sin nadie disponible, la escalada va a «Después pasa a» al minuto 20. La escalada normal es al minuto 30 y solo a
  «Después pasa a».
- **A4 · Avisos al celular** (`whatsapp_push_bandeja`): aviso, relevo y precio vencido suenan solo en el celular de
  la destinataria (el precio vencido, también en el de «Después pasa a»).
- **A5:** un número real que escribe a una conversación unida al cliente de prueba deja una alarma para
  administración (lista `whatsapp_numeros_prueba`).
- **A6 · Llamadas** (`llamada_registrar`, `llamada_devuelta`): la perdida crea «Devolver llamada»; la que pide precio
  abre una solicitud.
- **A7 · Rescate** (`wa_rescate_consultas`, `wa_rescate_registrar`): consultas antiguas sin respuesta humana; solo
  lectura y registro del resultado.
- **A8 · Tablero** (`wa_tablero_atencion`, `wa_tablero_casos`, `wa_embudo_comercial`): lo enviado desde el celular
  figura como «Autor desconocido» y nunca suma a una persona.
- **A9 · A10:** `wa_guardar_reglas_atencion` / `wa_reglas_atencion` (la firma de `wa_guardar_reglas` no cambia) y
  `wa_mi_turno` (incluye las conversaciones «por revisar» sin solicitud).
- **A11 · Control de apertura** (`whatsapp_apertura_control`, `whatsapp_apertura_antes_min`): una revisión por día
  (titular, relevo disponible, avisos en el celular); si falta algo, alarma al celular de «Después pasa a». **Mientras
  la lista de relevo esté vacía (así queda al aplicar), la alarma saldrá cada día.**
- **A12 · Seguimiento al cotizar** (`cotizacion_seguimiento_dias`, 2): la cotización emitida sin fecha de seguimiento
  recibe el inicio del 2.º día hábil y la tarea de siempre.
- **A13 · Un solo aviso por nivel y destinatario** (`whatsapp_aviso_unico`, tabla `wa_avisos_enviados`).
- **Orden de salida:** fusionar y aplicar la migración juntas → probar con un número interno → supervisar un turno →
  dar por activo. Si algo falla en el piloto, se apaga la clave afectada.

## Atención comercial · PR 2 · Pantallas (encargo v3.1, 2026-12-13)

Sin migraciones: usa las funciones del PR 1 (20271006000100). Si esa migración no está aplicada, las partes nuevas no se muestran o avisan «Falta aplicar…»; la bandeja sigue igual.

- **B1 · «Mi turno»** (`whatsapp/MiTurno.tsx`, `wa_mi_turno`): arriba de la bandeja, sin conversación abierta. Solicitudes abiertas por vencimiento (sin plazo al final), luego insistencias y antigüedad; «por revisar»; «Te llegó por relevo»; el plazo («Faltan 12 min», «Atrasada 1 h 05 min» en rojo, «Pausada»), y la próxima acción. Administración y gerencia ven el turno del equipo con filtro por persona y «Sin responsable» (`?turno=`). Tocar una fila abre la conversación (si nació de una llamada sin WhatsApp, abre Llamadas). Se oculta si `whatsapp_solicitudes_activo` está apagado.
- **B2 · Panel «Solicitudes»** (`whatsapp/PanelSolicitudes.tsx`): encima de los mensajes en conversaciones de cliente o prospecto. Abiertas y cerradas, estado y plazos. Si otra persona la atiende: «La atiende X» y «Tomarla» (`wa_solicitud_pasar` con la versión). Botones: Precio enviado (elige la cotización del cliente), Cotizar (la acción de siempre), Pedir dato, Postergar (fecha y motivo), Perdida (motivo de la lista y texto), Pasar a suplente, Otro cierre (pedido o descartada) y Nueva solicitud.
- **B3 · Autor de cada saliente** (`autorSaliente`): «Nombre (panel)», «desde el celular (autor desconocido)», «automático» o «automático del celular» (textos automáticos de Reglas).
- **B4 · Registrar llamada** (`whatsapp/RegistrarLlamada.tsx`, `llamada_registrar`): en la conversación (columna Contacto), en la ficha del prospecto, en «Mi turno» y en Comercial → Llamadas. Atendida o perdida; «Pidió precio» abre la solicitud. Página **Comercial → Llamadas** con el filtro «Perdidas sin devolver» y el botón «Devuelta» (`llamada_devuelta`, cierra la tarea).
- **B5 · Comercial → Atención** (`/comercial/atencion`): tarjetas por responsable y semana, metas en la pantalla (por defecto 80 % de respuestas en 15 min y 80 % de precios en 2 h; `?meta15=&meta2h=`), total del equipo (suma casos, no promedia), embudo por producto y país, y cada cifra abre su lista (`wa_tablero_casos`). Muestra la fecha de corte y el horario aplicado.
- **B6 · Comercial → Rescate** (`/comercial/rescate`): filtros de fecha, producto y «sin resultado anotado»; abrir la conversación y registrar el resultado (`wa_rescate_registrar`). Sin botón de envío.
- **B7 · Reglas de atención** (`reglas/TarjetaAtencion.tsx`, `wa_guardar_reglas_atencion`): plazo de precio, textos automáticos, avisos de la bandeja al celular, números de prueba, respuesta útil, minutos y personas de relevo (hasta 5, en orden), solicitudes, control de apertura y sus minutos, días de seguimiento y aviso único. Resultado del control de apertura de hoy («Turno completo» o la lista de faltas; si todavía no corrió, cómo está ahora) y celulares por persona, con aviso si la titular de turno no tiene avisos.
- **B8 · Celular:** botones a todo el ancho y sin desplazamiento horizontal en «Mi turno», el panel de solicitudes y «Registrar llamada» (revisado a 390 px).
- **Menú:** un solo enlace nuevo, «Atención» (Comercial); Llamadas y Rescate son pestañas suyas y también están en «Más» de la bandeja. Comercial pasa de 14 a 15 enlaces, así que en la computadora el grupo Finanzas empieza plegado.
- Lógica pura en `src/lib/atencionComercial.ts`; pruebas en `pruebas/atencionComercial.test.ts` (orden y textos de «Mi turno», plazos y atrasos, tarjetas del tablero, llamadas, reglas y apertura).

## Atención comercial · Antes del primer turno

- **Lista de relevo:** mientras `whatsapp_relevo_a` esté vacía (así quedó al aplicar el PR 1), **toda espera sin
  atención útil escala a «Después pasa a» (gerencia) al minuto 20**, porque no hay nadie a quien pasar el relevo.
  Antes del primer turno supervisado hay que cargar la lista en Reglas de atención (hasta 5 personas, en orden) o
  poner `whatsapp_relevo_min` en 0 (relevo apagado) hasta ese turno.
- **Avisos del celular:** el control de apertura de cada día avisa a «Después pasa a» si la titular de turno no tiene
  los avisos del celular activos (o si falta el relevo disponible). Reglas de atención muestra el resultado del día y
  los celulares por persona: conviene que cada vendedora active los avisos antes de empezar.

## Atención comercial · Correcciones C1–C10 (2026-12-13)

Migración `20271011000100_atencion_correcciones` (reversión en `supabase/revertir/`, prueba `429`). Se pidió como
20271202000100, pero ese número ya lo usa una rama abierta de acopio. No cambia la configuración real.

- **C1 · Urgentes atascados:** `wa_urgentes_encolar` ya no elige un urgente que la bandeja ya avisó a esa persona en
  ese nivel (con `whatsapp_aviso_unico`); así no tapa los demás urgentes del mismo celular.
- **C2 · Escalada muda:** `alarmas_encolar_push` deja fuera `whatsapp_escalada` solo si `whatsapp_aviso_unico` **y**
  `whatsapp_push_bandeja` están encendidos. Con la bandeja apagada, la escalada vuelve al aviso general (gerencia).
- **C3 · Tipo de contacto:** `wa_analisis_guardar` decide si abre la solicitud con el tipo que ese mismo análisis
  acaba de poner (proveedor, interno u otro → no abre).
- **C4 · Envío fallido:** `wa_solicitud_envio_fallido` solo reabre solicitudes en «precio enviado» (perdida,
  postergada o descartada quedan como están, con la nota en el historial). Al reabrir limpia el motivo de cierre,
  calcula un plazo nuevo desde ese momento y resuelve la alerta de precio anterior; el índice `wa_alertas_precio`
  ahora cuenta solo alertas sin resolver, para que la reabierta pueda tener una alerta nueva.
- **C5 · Número real en el cliente de prueba (A5):** la alarma `whatsapp_numero_real_prueba` suena solo en el celular
  de administración.
- **C6 · Permiso:** `wa_solicitud_exigir` es interna (sin acceso para usuarios del panel).
- **C7:** esta sección y la anterior.
- **C8 · Embudo:** «Precio enviado» cuenta y lista con el mismo criterio: la solicitud llegó a esa etapa (tiene precio
  enviado o cotización), aunque después pasó a pedido o perdida. `wa_tablero_casos` usa ese criterio y devuelve también
  el país, y la lista que abre una cifra del embudo filtra por producto **y** país con la misma regla que la cifra
  (vacío = «Sin producto» / «Sin país»). Prueba 429 y `pruebas/atencionComercial.test.ts`.
- **C9 · Registrar llamada:** el mensaje dice lo que pasó en la base: «tarea creada», «se sumó a la consulta abierta»
  o solo «registrada».
- **C10 · Detalles:** «Perdidas» muestra su número en el tablero; `?r=` se valida antes de consultar; un mensaje
  automático ya no dice «Automático» dos veces; con una conversación abierta no se consulta «Mi turno».

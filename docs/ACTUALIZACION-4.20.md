# Actualización de ChatHub a Chatwoot 4.20.2

## Alcance integrado

Los PR de esta línea, sobre la 4.19.1:

- **#420, #421, #422** — correcciones, Centro de Ayuda y configuración rápida de WhatsApp de upstream 4.20.
- **#423** — Rails 8.0 y Ruby 3.4.13.
- **#425** — `scout_apm` 5.8.0 (la 5.3.3 no compila en Ruby 3.4.13).
- **#424, #426** — Copilot fase 1: barra de preguntas en la lista de conversaciones. Sigue el plan de la cuenta (función de plan «herramientas de IA para agentes») y sus excepciones.
- **#427** — orden por último mensaje en la lista de conversaciones, para todas las cuentas.
- **#428** — guardar una cuenta en Super Admin conserva los flags ocultos.
- **#429** — webhooks de artículos del Centro de Ayuda para todas las cuentas.
- **#430** — encuesta CSAT con el idioma de la cuenta y unidades de espera localizadas.

## Criterio sobre flags

Un flag nuevo solo existe si la función diferencia un plan de otro (va en `Plan::FEATURES` y admite excepciones por cuenta). Las mejoras generales no llevan flag. Por eso se quitaron `last_message_sort` y `help_center_article_webhooks`; el bit 16 de `feature_flags_ext_1` queda reservado en `Featurable`.

## No adoptado de upstream

- Idioma croata, catálogos de idiomas distintos de es/en y el script de sincronización GHSA.
- Refactor de verificación de identidad (parte 1 de 5): se traerá con la serie completa.
- La migración de Copilot que borra ajustes: se conserva la copia idempotente a `copilot_workflows`, los originales y el alias anterior.
- Llamadas de WhatsApp, Shopify y voz.

## Migraciones

| Versión | Uso |
|---|---|
| `20261119073144` | Embeddings de respuestas de Captain en la fila. |
| `20261124175230`, `20261124175232`, `20261124175258` | Columna `last_message_at` de conversaciones e índices de orden. |
| `20261125062602`, `20261125100456` | Índices de eventos de reporte y de mensajes. |

`last_message_at` se rellena para las conversaciones existentes con el job `Migration::BackfillConversationLastMessageAtJob`. Los flags nuevos con `enabled: true` no llegan solos a cuentas existentes: se aplican con la sincronización de planes.

Antes y después de desplegar, comparar `bundle exec rails db:migrate:status` con `schema_migrations`.

## Copilot: retirada del motor antiguo (PR24)

Tras la serie #433–#436, el motor por turnos es el único punto de entrada. Su catálogo de herramientas vive en
`Captain::Copilot::ToolCatalog`; se retiran `ChatService`, `ResponseJob`, el validador de propuestas del motor anterior,
su herramienta `propose_action` y el prompt que solo ese motor utilizaba. Se conservan las sugerencias, los permisos,
el ledger, los asistentes internos, las propuestas legacy con su TTL de 24 horas y su historial, modelos, eventos y tablas.

Este paso no requiere migraciones ni purga: basta un despliegue normal de web y workers. Antes de desplegar, volver a
comprobar que no hay `Captain::Copilot::ResponseJob` en cola, retry ni scheduled, y que no corre ninguna imagen anterior
a `a33437e53a`. La evidencia de drenaje comunicada para este corte corresponde a esa imagen y debe renovarse al desplegar.
Los cinco jobs antiguos conocidos en la DeadSet no se ejecutan automáticamente; reintentarlos después de retirar la clase
fallará por clase inexistente. No reintentarlos ni eliminarlos como parte de este cambio.

Un rollback debe usar una imagen compatible con los runs y las tablas legacy actuales; no implica borrar historial,
restaurar preferencias completas ni volver automáticamente a una imagen anterior a la serie.

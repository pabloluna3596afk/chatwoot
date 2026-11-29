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
- Reemplazo de Copilot por flujos y su migración que borra ajustes: se adopta por fases (nuestro Copilot tiene cobro con reserva y reembolso).
- Llamadas de WhatsApp, Shopify y voz.

## Migraciones

| Versión | Uso |
|---|---|
| `20261119073144` | Embeddings de respuestas de Captain en la fila. |
| `20261124175230`, `20261124175232`, `20261124175258` | Columna `last_message_at` de conversaciones e índices de orden. |
| `20261125062602`, `20261125100456` | Índices de eventos de reporte y de mensajes. |

`last_message_at` se rellena para las conversaciones existentes con el job `Migration::BackfillConversationLastMessageAtJob`. Los flags nuevos con `enabled: true` no llegan solos a cuentas existentes: se aplican con la sincronización de planes.

Antes y después de desplegar, comparar `bundle exec rails db:migrate:status` con `schema_migrations`.

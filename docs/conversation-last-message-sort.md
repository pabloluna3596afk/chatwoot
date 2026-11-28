# Orden por último mensaje en ChatHub

La lista permite ordenar por el último mensaje público, de más reciente a más antiguo o a la inversa. Las notas privadas y los eventos de sistema no cambian esa posición. Las conversaciones sin mensajes públicos aparecen al final en ambas direcciones; los empates se resuelven por el identificador visible. Última actividad sigue siendo el orden predeterminado. El timestamp mostrado en la tarjeta no cambia.

## Despliegue en el VPS

1. Ejecutar las seis migraciones incluidas antes de servir el nuevo código. Los índices se construyen concurrentemente. Comprobar que son válidos; una construcción interrumpida puede dejar un índice inválido que debe eliminarse antes de reintentar. La migración de Captain también elimina el índice L2 sin uso y cambia el almacenamiento de embeddings a PLAIN; puede requerir reintento si vence su límite de bloqueo de cinco segundos.
2. Desplegar los escritores nuevos en todos los procesos web y workers. El flag `last_message_sort` está **encendido por defecto** y forma parte de `Plans::AccountFeatureSync::BASE_FLAGS`. No depende de Cloud ni de un plan de pago. Sincronizar las cuentas existentes y encolar la reconciliación histórica desde el contenedor Rails de producción:

   ```sh
   bundle exec rails runner 'Account.find_each { |account| account.enable_features!(:last_message_sort); Migration::BackfillConversationLastMessageAtJob.perform_later(account) }'
   ```

   Este comando se ejecuta en producción únicamente durante el despliegue, con las migraciones ya aplicadas. No se ejecuta automáticamente durante una migración. Los workers deben consumir `async_database_migration`, incluida en `config/sidekiq.yml`. Mientras termina el backfill, las conversaciones históricas aún no reconciliadas aparecen al final.

3. Cada job procesa hasta 100 conversaciones y programa su continuación con el último ID procesado y el límite superior inicial. El log de finalización identifica la cuenta y ese límite. Repetir el comando es seguro y conserva respuestas más recientes que lleguen durante la reconciliación. Para reanudar un rango de una cuenta:

   ```ruby
   account = Account.find(account_id)
   Migration::BackfillConversationLastMessageAtJob.perform_later(account, after_id, through_id)
   ```

   Los límites son IDs internos de conversaciones: inferior exclusivo, superior inclusivo. El siguiente rango empieza en el límite superior completado.

4. Verificar conversaciones importadas, antiguas, recientes y con solo notas privadas:

   ```ruby
   conversation = account.conversations.find(conversation_id)
   [conversation.last_message_at, conversation.messages.where(account_id: account.id).chat.maximum(:created_at)]
   ```

   Revisar ambos órdenes en listas, filtros y conversaciones de empresas. Añadir una nota privada conserva la posición; una respuesta pública la actualiza. Vigilar I/O y latencia de escritura durante el backfill y comprobar los índices con consultas representativas del VPS.

## Recuperación

Los órdenes de última actividad siguen disponibles. En una incidencia se puede desactivar temporalmente `last_message_sort` por cuenta; la sincronización de planes vuelve a habilitarlo por ser una función base. Los escritores mantienen el timestamp aunque el flag esté desactivado. Si se revierte el código a una versión sin el escritor, repetir el backfill después de restaurarlo. No revertir las migraciones para ocultar la opción.

Adaptado de upstream `088b043a18` y `2ad5fa2830` para los planes, el orden compartido y el despliegue propio de ChatHub.

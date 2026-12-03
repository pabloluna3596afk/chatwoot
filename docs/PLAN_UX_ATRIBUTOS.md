# Formulario de atributos: revisión UX

Solicitud aprobada en conversación, 2026-12-02. Continuación del trabajo en
`wt-copilot-attrs-3`, rama `feat/copilot-atributos-producto`.

## Objetivo

Crear y editar atributos con un panel lateral derecho de la app, campos cortos
en dos columnas y opciones progresivas. Explicar el dato mediante selectores,
sin pedir al usuario que interprete «unidad fija» o «unidad de atributo».

## Pasos y criterios de aceptación

1. [x] Inspeccionar formularios, contratos y componentes compartidos. Aplicar
   las skills `ui-ux-pro-max` y `ui-styling`, priorizando el sistema visual de
   ChatHub sobre recomendaciones genéricas. Revisar `docs/TESTING.md`.
2. [x] Reutilizar `SidePanel`: ancho suficiente para dos columnas, pantalla
   completa en móvil, encabezado y pie fijos, cierre y teclado existentes.
3. [x] Unificar los campos de creación y edición para conservar el mismo orden:
   nombre/aplicar a, tipo/categoría, configuración del tipo y descripción.
   No permitir cambiar el tipo/modelo de un atributo existente.
4. [x] Sustituir casillas de configuración por interruptores compartidos:
   distintivo, consultas en Copilot, valor calculado y validación regex.
5. [x] Separar significado del dato y permiso de Copilot. Moneda: selector de
   código y nombre; número: cantidad, peso, distancia, duración u otra medida,
   con selector de unidad. Porcentaje: `%`, sin preguntar unidad. Preservar
   unidades existentes y referencias avanzadas sin conversiones de valores.
6. [x] Mostrar el icono real de Copilot junto a su interruptor, ejemplo breve
   y aclaración de que activarlo no ejecuta cálculos ni consume créditos.
7. [x] Plegar clave técnica y regex en opciones avanzadas. Mantener mensajes de
   validación y errores API en el formulario; no perder valores al fallar.
8. [x] Actualizar solo el catálogo fuente inglés. Verificar con fallback inglés
   cuando no exista traducción; traducciones de producto por Crowdin.
9. [x] Ejecutar ESLint y comprobaciones relevantes; probar la app real con datos
   demo en Rails 3143 / Vite 3053: alta, edición, persistencia, moneda/medida,
   cambio de tipo, referencias, teclado, móvil, oscuro y ausencia de overflow.
10. [x] Guardar capturas reales y resultados en este documento. Entregar preview
    para aprobación visual del usuario antes de cualquier PR.

## Límites y decisiones

- Sin cambios de backend, schema, migraciones, cobros ni permisos de Captain.
- Mantener el contrato `analytics_unit` / `analytics_unit_attribute_id`.
- Los selectores describen los valores; no convierten monedas o medidas.
- El tipo `number` admite cantidad sin unidad. Moneda exige unidad al habilitar
  consultas en Copilot, según la validación actual del servidor.
- Referencias avanzadas: otro atributo escalar elegible del mismo modelo/cuenta.
- Commit local al finalizar, por la solicitud posterior de dejar Git limpio. Sin push, PR ni despliegue.
- Rama existente: 9 commits propios, 31 commits detrás de `origin/develop` al
  comenzar. Se continúa la tarea reanudada en su worktree; la integración con
  `develop` queda pendiente antes del PR, sin alterar aquí historial existente.

## Evidencia y resultados

Implementado con Composition API y componentes compartidos. Creación y edición
usan `AttributeForm.vue`; se mantienen los contratos públicos de AddAttribute y
EditAttribute para el selector de variables y la lista de atributos.

- Vitest: **36 pruebas correctas en 5 archivos** (atributos y VariablePicker).
  Log: `tmp/attrs-ux-final-vitest-confirmed.log`. Comando:
  `pnpm exec vitest run --config vitest.local.config.ts app/javascript/dashboard/routes/dashboard/settings/attributes/specs app/javascript/dashboard/components-next/variable-picker/specs/VariablePicker.spec.js --reporter=dot --maxWorkers=1 --minWorkers=1`.
- Se adaptaron las pruebas existentes al formulario compartido y a interruptores;
  no se creó una suite paralela del formulario anterior.
- Navegador real: Chrome con Rails `http://localhost:3143` y Vite 3053,
  cuenta y registros **DEMO** aislados. La primera comprobación guardó y
  recuperó peso/lb mediante HTTP 200 y conservó lb al desactivar Copilot.
- Móvil 390 x 844: ancho y scrollWidth de 390 px; pie termina en 844 px,
  sin desbordamiento horizontal. Fondo oscuro revisado; se corrigió el color
  de la etiqueta de categoría.
- Se corrigió el salto del selector de tipo causado por validar el nombre
  inicialmente vacío al perder foco; alta con un clic en Tipo comprobada.
- Registro de corrección: `docs/BUGS.md`, B-NEW-331.
- Catálogo fuente: solo inglés, por las reglas del repositorio. Los textos
  nuevos aparecen como fallback inglés en la cuenta española; traducción
  mediante Crowdin pendiente. Los nombres de monedas usan el idioma activo.
- No se ejecutaron RSpec/RuboCop: no hay cambios Ruby ni de backend.

La aprobación visual del usuario sigue pendiente y es requisito para cualquier PR.


## Cierre de verificación

- ESLint: salida 0, **0 errores**. Quedan avisos de claves i18n dinámicas,
  formato de plantillas y v-if en raíz; no se presentan como lint sin avisos.
  Log: `tmp/attrs-ux-final-eslint.log`.
- Navegador final: **salida 0**, `tmp/attrs-ux-final-browser.json` y
  `tmp/attrs-ux-final-browser.log`. Sin errores JavaScript de página.
- Se comprobaron con Rails real: alta de peso/lb, edición conservando unidad
  con Copilot desactivado, alta monetaria USD, cambio a referencia de otro
  atributo, persistencia y recuperación de la referencia (ID entero, unidad
  fija null). Registros de comprobación identificados como DEMO.
- Teclado: Espacio activa/desactiva el interruptor, Tab mantiene el recorrido
  en el panel modal (el navegador también permite llegar a sus propios controles),
  Escape cierra y devuelve el foco al botón de edición.
- Porcentaje muestra % sin pedir unidad; selección múltiple no ofrece consultas
  en Copilot. La categoría en oscuro usa `rgb(237, 238, 240)`.
- El caso de error API se simuló interceptando **una** respuesta PATCH con 422;
  el formulario mantuvo sus datos y mostró el error. El resto del guardado se
  verificó contra el servidor real.
- `git diff --check`: correcto antes del commit.

### Capturas locales reales (datos DEMO)

- [Creación y medidas](../tmp/attrs-ux-weight-desktop.png).
- [Edición de peso](../tmp/attrs-ux-final-edit-weight-desktop.png).
- [Móvil oscuro, 390 px](../tmp/attrs-ux-final-edit-mobile-dark.png).
- [Moneda USD](../tmp/attrs-ux-final-currency-desktop.png).
- [Referencia recuperada](../tmp/attrs-ux-final-reference-desktop.png).
- [Error API simulado](../tmp/attrs-ux-final-api-error.png).
- [Porcentaje](../tmp/attrs-ux-final-percent-desktop.png).

Las capturas y logs son evidencia local en `tmp/`, excluida de Git. Preview:
`http://localhost:3143/app/accounts/1/settings/custom-attributes/list`.
La cuenta de demo está identificada como tal. No se ha solicitado ni obtenido
aprobación visual del resultado para crear un PR; no se crea ningún PR.

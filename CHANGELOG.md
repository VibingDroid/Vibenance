# Changelog

Todas las novedades notables de Vibenance se documentan en este archivo.

## [1.0.19-beta.1] - 2027-01-02

### Fixed
- **Filtros en pantalla de Evolución:** el filtro por cuentas ahora se aplica correctamente en **Patrimonio Neto**, **Saldo** (incluyendo pasivos y tras recarga pull-to-refresh), **Flujo** y **Categorías**. El selector de filtros usa copia temporal hasta pulsar *Aplicar filtros*, añade scroll en cuentas y muestra chips activos eliminables con un toque.

## [1.0.18] - 2027-01-02

### Added
- **Previsiones recurrentes (Firefly III Recurrences):** nueva sección *Previsiones* en el menú lateral con cálculo local de ocurrencias (incluyendo reglas inactivas `active: false` para no duplicar importaciones), conciliación automática 1-a-1 contra movimientos reales del mes, filtros por tipo/estado, CRUD completo y creación rápida desde cualquier movimiento.
- **Revalorización y devaluación de activos (reconciliaciones):** nueva acción *Ajustar valor / Revalorizar* en cuentas de activo con cálculo en vivo y registro automático como `reconciliation` en Firefly III.
- **Asistente de estimación oficial y tasa anual:** panel desplegable con **Valor Tasado provincial del MIVAU** (`VDP006_01.csv`, Nacional + 52 provincias), **IPV del INE por CCAA** (General / Nueva / Segunda mano) y **tasa anual compuesta (%)** con presets para depreciación de vehículos u otros activos.

### Changed
- **Proyección mensual y Libre real en Inicio:** el *Libre real* y la proyección de cierre de mes combinan ahora presupuesto restante de gastos, ingresos/gastos recurrentes y facturas pendientes sin doble cómputo, añadiendo la tarjeta *Previsión del mes*.

## [1.0.18-beta.6] - 2027-01-02

### Added
- **Estimación de activos por Provincia (MIVAU) y Tasa anual (%):** el asistente de revalorización/devaluación incorpora ahora el CSV oficial de valor tasado en €/m² por provincia del Ministerio de Vivienda (`VDP006_01.csv`, Nacional + 52 provincias) junto al IPV del INE por CCAA, además de un modo de **tasa anual compuesta (%)** con accesos rápidos para depreciación de vehículos u otros activos.

## [1.0.18-beta.5] - 2027-01-02

### Added
- **Revalorización y devaluación de activos (reconciliaciones):** nueva acción *Ajustar valor / Revalorizar* en cuentas de activo (en el menú de Cuentas y en la barra superior de movimientos de cuenta) que calcula automáticamente la diferencia en vivo y registra la transacción `reconciliation` en Firefly III.
- **Asistente de estimación por IPV del INE (España):** panel desplegable dentro del ajuste de valor que consulta la API oficial del INE (Nacional + 19 CCAA/ciudades, General / Vivienda nueva / Segunda mano), detecta la última fecha de valoración de la cuenta y sugiere el valor actualizado con trazabilidad completa en las notas.

## [1.0.18-beta.4] - 2027-01-02

### Changed
- **Proyección mensual con presupuesto de gastos + previsión:** la proyección de cierre de mes en Inicio integra ahora el presupuesto restante de gastos junto con ingresos/gastos recurrentes y facturas pendientes (`max(presupuesto restante, comprometido pendiente)` para evitar doble cómputo), mostrando además el chip *Presupuesto rest.* en *Previsión del mes*.

## [1.0.18-beta.3] - 2027-01-02

### Added
- **Previsiones recurrentes (Firefly III Recurrences) en modo solo lectura + matching:** nueva sección *Previsiones* en el menú lateral con cálculo local de ocurrencias (incluyendo reglas inactivas `active: false` para no duplicar importaciones), conciliación automática 1-a-1 contra movimientos reales del mes (gastos, ingresos y traspasos), filtros por tipo/estado y CRUD completo (sin `/trigger`).
- **Crear previsión desde un movimiento:** acceso directo en la ficha de detalle del movimiento y en el menú contextual de pulsación larga en *Movimientos*.
- **Proyección del mes y Libre real en Inicio:** el *Libre real* (conservador) descuenta gastos recurrentes pendientes deduplicados de facturas, el pulso mensual muestra la proyección de neto y saldo estimado a fin de mes, y se añade la tarjeta compacta *Previsión del mes*.

## [1.0.17] - 2027-01-02

### Added
- **Pulso del mes y Libre real en Inicio:** la tarjeta principal muestra ahora el saldo **Libre real** (descontando huchas activas y facturas pendientes del mes), el balance neto del mes con tasa de ahorro (%) y el ritmo diario con proyección de gasto a fin de mes.
- **Resumen instantáneo en Búsqueda:** nueva barra resumen sobre los resultados de búsqueda con contador de movimientos, total de ingresos, total de gastos y balance neto en tiempo real.

### Changed
- **Logotipos bancarios en Inicio:** la lista *Tus cuentas* en Inicio utiliza ahora `BankLogoBadge` con detección por IBAN y nombre, unificando el diseño con Cuentas y Evolución.

### Fixed
- **Búsqueda y recategorización:** corregido el signo de los traspasos (sin `-` de gasto), el filtro de movimientos *Sin categoría* (`category_is:""`) y la recategorización rápida para conservar factura, etiquetas y sincronizar el presupuesto correspondiente.

## [1.0.16] - 2026-12-29

### Added
- **Integración completa de Facturas (Bills) con Presupuestos:**
  - Asistente *Auto-presupuestar* renovado con 3 estrategias (*Mensualizado prorrateado*, *Este mes* e *Histórico*) que combina gasto variable y facturas activas sin doble cómputo, e incorpora filtro *Solo gastos recurrentes* por defecto (`≥ 2/3`, `≥ 4/6` o `≥ 7/12` meses con gasto significativo o con factura activa) para excluir gastos puntuales.
  - Tramo visual de **gasto comprometido en facturas** y saldo **Libre real** en la barra global, en cada tarjeta de presupuesto y en el detalle (`BudgetOptionsSheet`), con acceso directo a cada factura asociada.
  - Sugerencias de 1 toque (*Mensual* / *Este mes*) desde facturas asociadas al crear o editar un presupuesto.
  - Sincronización directa de presupuesto desde *Estadísticas por grupo* o desde la tarjeta resumen de un grupo en Facturas.
- **Filtro y estadísticas por grupo en Facturas:** chips de filtro rápido por grupo y tarjeta desplegable *Estadísticas por grupo* con reparto visual y métricas (*Mensual*, *Este mes* y *Anual*).
- **Reglas automáticas y creación desde movimientos:** edición, activación/pausa, modo estricto y borrado de reglas vinculadas desde el detalle de cada factura; creación directa de factura precargada desde un movimiento.

### Changed
- **Navegación y detalle de movimientos:** *Facturas* pasa a la barra inferior y *Presupuestos* al menú lateral; retirado el banner grande del Recap en Inicio; indicador de factura en la lista de movimientos, presupuesto más discreto, título ajustado y enlace directo al detalle de la factura en la ficha de movimiento.

### Fixed
- **Estabilidad y precisión en Facturas:** corregida la detección de facturas pendientes fuera del mes (anuales/trimestrales), vaciado fiable de fechas opcionales (`end_date` / `extension_date`), guardado del selector manual de factura y corrección del cuelgue en la gráfica de pagos por diferencias IEEE-754 sub-ULP en movimientos divididos (splits).

## [1.0.15] - 2026-12-29

### Added
- **Facturas y suscripciones (Bills) de Firefly III:** nueva sección en el menú lateral con diseño Material 3 Tonal, selector de mes, tarjeta resumen (*Pagado*, *Pendiente*, barra de progreso y coste mensual/anual equivalente), búsqueda rápida, filtros de estado (*Todas*, *Pendientes*, *Pagadas*, *Otras*), vista agrupada o en lista y caché offline.
- **Gestión completa (CRUD) y reglas automáticas:** nuevo diálogo `BillAddEditDialog` compatible con Firefly III 6.7+ (importe fijo o rango mínimo–máximo, frecuencia, salto de ciclos, fechas de inicio/fin/renovación, grupos con chips, notas y pausa rápida), creación opcional de regla automática al crear una factura y gestión/ejecución retroactiva de reglas vinculadas desde el detalle.
- **Detalle renovado, resumen en Inicio y vinculación en movimientos:** ficha `BillDetails` rediseñada con gráfica de evolución de pagos, tarjeta compacta *Facturas del mes* en Inicio y acceso directo para consultar o cambiar la factura vinculada desde el detalle de cada movimiento.

## [1.0.14] - 2026-12-27

### Fixed
- **Creación y edición de Huchas (Piggy Banks):** corregido el error de validación al guardar huchas contra Firefly III 6.3+ enviando `transaction_currency_id`/`transaction_currency_code` (resueltos desde la primera cuenta seleccionada), `accounts.*.account_id`, `target_amount` (`0.00` cuando no hay meta), validación `target_date > start_date`, cadenas vacías en `PUT` para notas/grupo y detalle completo del mapa `errors` en el diálogo de error.

## [1.0.13] - 2026-12-27

### Added
- **Gestión completa de Huchas (Piggy Banks):** nuevo diálogo Material 3 Tonal (`PiggyAddEditDialog`) para crear y editar huchas con nombre, importe objetivo, saldo inicial, selección múltiple de cuentas de activo, fechas de inicio y objetivo, grupos con chips rápidos, notas y estado activa/inactiva.
- **Historial y acciones rápidas en Huchas:** lista de eventos recientes (aportes/retiros e indicador de vínculo a movimientos) bajo la gráfica, menú contextual (*Añadir/retirar*, *Editar*, *Eliminar* con confirmación), filtro para mostrar huchas inactivas, paginación completa y caché offline.
- **Resumen en Inicio y saldo disponible en Cuentas:** nueva tarjeta compacta *Huchas de ahorro* en Inicio con las 3 principales huchas activas y barra de progreso; en Cuentas de activo se muestra el saldo `Disp.` descontando lo reservado en huchas activas.

### Fixed
- **Integración de Huchas en el menú lateral:** corregido el registro de acciones (`PageActions` → `NavPageElements`), botón de *Importes disponibles* y FAB de creación.

## [1.0.12] - 2026-12-27

### Changed
- **Sistema de diseño VibingDroid × Material 3 Tonal:** paleta HCT unificada (seed `#4374F8`) en modo oscuro (`#111318` → `#33353A`) y claro (`#F9F9FF` → `#E2E2E9`), tarjetas tonales redondeadas (`20px`) sin bordes duros, barra de navegación inferior con píldora `secondaryContainer`, FAB squircle (`16px`), botones pill (`StadiumBorder`), botones segmentados conectados, bottom sheets y diálogos con radios `28px` y snackbars flotantes.
- **Transiciones predictivas en ambos temas:** `PredictiveBackPageTransitionsBuilder` activo tanto en modo claro como en modo oscuro.

## [1.0.11] - 2026-12-26

### Changed
- **Pantalla de configuración reorganizada:** nuevo diseño con tarjetas agrupadas en cinco secciones claras (*Apariencia y visualización*, *Privacidad y seguridad*, *Servidor y servicios*, *Notificaciones* y *Aplicación*), iconos con insignias semánticas, indicadores de estado y tarjeta de versión *by VibingDroid*.
- **Clasificador IA en pantalla dedicada:** la configuración de URL, API Key (con botón mostrar/ocultar), prueba de conexión con aviso visual y notificaciones de revisión pasa a una subpantalla propia para despejar los ajustes principales.
- **Accesos y controles mejorados:** nuevo interruptor de *Ocultar importes* en *Privacidad y seguridad*, acceso directo a *Importación bancaria*, entrada explícita para *Registros de depuración* y etiquetas legibles de idioma.
- **Notificaciones push:** subpantalla adaptada al mismo estilo de tarjetas agrupadas por *Tipos de aviso* y *Estado y diagnóstico*.

## [1.0.10] - 2026-12-23

### Changed
- **Sincronización categoría–presupuesto en movimientos:** al cambiar la categoría de un gasto (tanto en la ficha de consulta como en el formulario de edición), se actualiza automáticamente el presupuesto coincidente si existe.
- **Presupuesto en solo lectura:** el campo de presupuesto pasa a mostrarse únicamente de forma informativa (no editable) en la ficha de consulta, en los desgloses y en el formulario de edición.

## [1.0.9] - 2026-12-18

### Changed
- **Visibilidad estacional del Recap:** el botón de la barra superior y la tarjeta banner en Inicio se muestran únicamente del 15 de diciembre al 15 de enero de cada año (apuntando al año recién cerrado en enero), manteniendo el acceso permanente en el menú lateral.
- **Identidad visual del Recap:** nuevos degradados y acentos alineados con la paleta oficial del logo de Vibenance (cian `#00CED8`, azul `#4374F8` y violeta `#8C38FF`) en la tarjeta banner, las 9 slides y sus ilustraciones SVG.

## [1.0.8] - 2026-12-18

### Added
- **Recap financiero anual en formato Stories:** nuevo resumen interactivo del año accesible desde Inicio y el menú lateral con balance anual, mes de mayor ahorro, racha en positivo, mes de menor y mayor gasto, podio de categorías, día de la semana con más compras, comercio habitual, mayor gasto individual, días a 0 € y perfil financiero.
- **Compartir tarjetas y selector de año:** exportación directa de cualquier tarjeta del Recap como imagen PNG mediante la hoja de compartir del sistema, soporte para cambiar de año y respeto al modo ocultar importes.

## [1.0.7] - 2026-11-25

### Added
- **Avisos de revisión manual en Clasificador IA:** notificaciones push dedicadas cuando haya movimientos con revisión manual pendiente en el clasificador, acceso directo a la pestaña *Pendientes* al pulsar el aviso y control independiente en Ajustes.

## [1.0.6] - 2026-11-01

### Changed
- **Ajustes y estabilidad:** refinamiento de la configuración de notificaciones y optimizaciones generales de la interfaz.

## [1.0.5] - 2026-11-01

### Changed
- **Notificaciones push:** eliminación de la visualización y copia manual del token FCM en los ajustes para simplificar la interfaz y evitar exposición innecesaria de identificadores internos.

## [1.0.4] - 2026-10-31

### Fixed
- **Insignias y logos bancarios:** corrección de renderizado SVG con estilos inline en Trade Republic, ING, CaixaBank, Revolut, N26 y Wise.
- **Trade Republic:** actualización al color corporativo oficial negro (`#000000`) y logo blanco, con detección por palabras clave ampliada.
- **Modo oscuro:** contraste y visibilidad optimizados en `BankLogoBadge` para insignias sobre fondos oscuros mediante borde adaptativo sutil.

## [1.0.3] - 2026-10-31

### Added
- Logotipos oficiales SVG de bancos descargados de Brandfetch e integrados en cuentas, pantalla de inicio y evolución (patrimonio y saldo).

## [1.0.2] - 2026-10-30

### Nuevas características
- **Insignias y colores corporativos de bancos:** soporte para más de 20 bancos y neobancos que operan en España (BBVA, Santander, CaixaBank, ING, Sabadell, Bankinter, Revolut, Openbank, N26, MyInvestor, Trade Republic, etc.) con sus colores oficiales y siglas.
- **Detección inteligente de entidad:** identificación prioritaria por los 4 dígitos de entidad del código IBAN español (`ESxxEEEE...`), con fallback automático por palabras clave en el nombre de la cuenta cuando el IBAN no esté presente o sea extranjero.
- **Exportación CSV unificada:** la columna "Entidad" en la exportación de transacciones reutiliza la misma lógica de detección que las insignias visuales.

## [1.0.1] - 2026-10-30

### Correcciones
- **Icono adaptativo con degradado:** el icono de la app en Android 8+ ahora muestra correctamente el degradado oficial de marca (`#00CED8` → `#4374F8` → `#8C38FF`) en lugar de un fondo oscuro sólido.
- **Capturas de Play Store actualizadas:** se reemplazaron las capturas heredadas de Waterfly III por capturas reales de Vibance (Movimientos, Análisis y Evolución).
- **Feature Graphic renovado:** nuevo banner 1024×500 con isotipo, tipografía Outfit, mockups de las pantallas reales y paleta de marca sobre fondo Material 3.
- **Pipeline de publicación automática en Google Play:** el workflow de GitHub Actions ahora sube el `.aab` directamente a Google Play Store (canal detectado automáticamente).

## [1.0.0] - 2026-10-29

### Lanzamiento inicial 1.0.0 (Google Play & GitHub Releases)
- Primera versión estable **1.0.0** (`1.0.0+1`) de **Vibance** (`com.vibingdroid.vibance`), cliente móvil moderno en Material 3 para Firefly III.
- **Soporte para Google Play Store:** nuevo flavor `play` para Android App Bundle (`.aab`) sin permisos de autoinstalación de paquetes (`REQUEST_INSTALL_PACKAGES`), manteniendo el actualizador in-app exclusivamente en las compilaciones directas (`stable` y `beta`).
- **Pantalla de Evolución financiera:** gráficos interactivos (`SfCartesianChart`) de Patrimonio Neto (activos menos pasivos con saldo en vivo del día actual), Saldo, Ingresos/Gastos y Categorías con selección por toque y desglose por cuentas.
- **Clasificador IA de transacciones:** integración opcional con servicio externo de categorización inteligente, vista de trabajos en curso y edición directa de transacciones.
- **Panel de Importación bancaria y Notificaciones Push (FCM):** consulta de estado, historial de ejecuciones, disparo manual y avisos push automáticos al finalizar importaciones.
- **Transacciones divididas (Splits) y filtros avanzados:** soporte completo para splits, filtro por rango de importes y exportación de movimientos a CSV.
- **Nuevo sistema de diseño:** paleta renovada con degradado de marca (`#00CED8` → `#4374F8` → `#8C38FF`), iconos adaptativos y desbloqueo biométrico con desenfoque.

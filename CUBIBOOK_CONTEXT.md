# CUBIBOOK_CONTEXT.md — Contexto Integral de Arquitectura, Historias de Usuario y Diseño

## 1. Descripción General del Proyecto

**CubiBook** es el sistema web universitario para la gestión y reserva de cubículos de estudio y asignación automática de casilleros obligatorios en biblioteca.

### Stack Tecnológico
- **Frontend:** React 18, Vite, JavaScript (ESModules), React Router v6, Tailwind CSS, Lucide Icons.
- **Backend y Base de Datos:** Supabase (PostgreSQL, Auth, Row Level Security - RLS, funciones RPC `SECURITY DEFINER`, triggers transaccionales, `pg_cron`).
- **Zona Horaria Oficial:** `America/El_Salvador` (UTC-6).
- **Pruebas:** Vitest + React Testing Library (`npx vitest run`).

---

## 2. Identidad Visual y Paleta Institucional

| Elemento | Color Hex | Uso Principal |
| :--- | :--- | :--- |
| **Azul oscuro estructural** | `#070B75` | Sidebars (estudiante y admin), encabezados principales, títulos e iconos estructurales. |
| **Azul principal / acento** | `#1C22CF` | Botones primarios, estados activos, enlaces, badges interactivos y anillos de foco (`focus:ring`). |
| **Hover primario** | `#161BB0` | Estado hover de botones y acciones primarias. |
| **Fondo principal** | `#F7F8FC` | Fondo general de páginas y contenedores principales. |
| **Fondo secundario** | `#EEF1F8` | Bloques de filtros, paneles secundarios, cabeceras de tabla y controles segmentados. |
| **Tarjetas y modales** | `#FFFFFF` | Superficies de tarjetas, tablas y diálogos modales. |
| **Bordes** | `#D9DEEA` / `#E2E6F0` | Bordes de inputs, selects (`.cbk-select`), tarjetas y divisores. |
| **Texto principal / secundario** | `#1F2937` / `#6B7280` | Jerarquía tipográfica de alta legibilidad. |
| **Estados semánticos** | `#16A34A` / `#D97706` / `#DC2626` / `#2563EB` | Éxito/Disponible, Advertencia/Mantenimiento, Error/Fuera de servicio, Información/En progreso. |

---

## 3. Reglas Críticas de Arquitectura y Base de Datos

1. **Verificación de Rol Administrador Canónica:**
   - La función canónica en PostgreSQL es `public.is_admin()` (definida en `supabase_auth_setup.sql` y `supabase_roles_migration.sql`).
2. **Disponibilidad en Tiempo Real por Intervalo (`[start, end)`):**
   - La ocupación de cubículos (HU041) y casilleros (HU044/HU045) se evalúa dinámicamente por solapamiento temporal `requested_start < existing_end AND requested_end > existing_start` con semántica `[start, end)`.
   - Los estados físicos persistentes de casilleros (`public.lockers.status`) son **únicamente** `available`, `maintenance`, `out_of_service`. El estado `assigned` es siempre un estado visual/temporal calculado desde `public.reservation_lockers`.
3. **Mantenimiento Programado de Casilleros (HU045):**
   - Existen físicamente **30 casilleros** (`C01`–`C30`, matriz 5 filas × 6 columnas).
   - Cada estudiante incluido en una reserva requiere **1 casillero obligatorio** durante el mismo horario (`cantidad_estudiantes = casilleros asignados`).
   - Si un mantenimiento de casillero se programa a futuro (`start_at > NOW()`), **no** cambia `public.lockers.status` a `'maintenance'` de inmediato; solo bloquea y reasigna reservas cuyo intervalo se solape con `[start_at, COALESCE(expected_end_at, 'infinity'))`.
   - En la reasignación automática, el sistema busca y bloquea primero un casillero de reemplazo válido (`FOR UPDATE`) **antes** de liberar la asignación anterior. Si no hay reemplazo, conserva la reserva intacta y emite la alerta `ATENCIÓN ADMINISTRATIVA REQUERIDA`.
4. **Inmutabilidad y Auditoría (HU016 / HU043):**
   - No se realiza `DELETE` físico sobre registros históricos de auditoría (`public.activity_logs`), sanciones (`public.user_reservation_restrictions`), incidencias (`public.cubicle_incidents`) ni mantenimientos de casilleros (`public.locker_maintenance`).

---

## 4. Mapa de Historias de Usuario Implementadas (HU001–HU046 Cierre Final Verificado)

- **HU001 – HU004:** Autenticación institucional (`CODIGO@ugb.edu.sv`), roles (`student`, `admin`) verificados contra `public.user_roles` con validación estricta de coincidencia con la opción seleccionada en `LoginPage` (la opción `Estudiante` admite únicamente cuentas con rol real `student` y la opción `Administrador` únicamente cuentas con rol real `admin`; cualquier incompatibilidad o rol no resuelto invalida de inmediato la sesión con `supabase.auth.signOut()` sin redirecciones prematuras), separación estricta de experiencia (`student → /dashboard` en `MainLayout`, `admin → /admin` en `AdminLayout`), catálogo de cubículos y flujo de reserva.
- **HU005 – HU008:** Panel administrativo de cubículos (CRUD), gestión de reservas, vista *Mis Reservas* e *Historial de Uso*.
- **HU009 & HU011:** Centro de notificaciones y recordatorios automáticos (`24h` y `1h` vía `pg_cron`).
- **HU012 & HU015:** Prevención de solapamientos y estado visual en tiempo real de cubículos.
- **HU014:** Calendario interactivo de reservas (estudiante y administrador).
- **HU016 & HU043:** Registro inmutable de actividad y auditoría administrativa (`public.get_admin_audit_logs`).
- **HU017:** Perfil de usuario diferenciado por rol (`/perfil` para estudiante y `/admin/perfil` con `variant="admin"` exclusivamente administrativo/personal sin estadísticas ni acciones estudiantiles).
- **HU018 – HU022:** Código único de validación (`CBK-XXXX` con alfabeto sin caracteres ambiguos `ABCDEFGHJKLMNPQRSTUVWXYZ23456789` y compatibilidad histórica para códigos antiguos), comprobante PDF, validación de acceso, Check-in / Check-out y detección automática de No-Show.
- **HU023 & HU042:** Sistema de sanciones (automática al alcanzar el umbral de No-Show con `type = 'no_show'` y `source = 'automatic'`, y sanciones manuales administrativas sin `no_show`).
- **HU024 – HU026 & HU040:** Reglas configurables del sistema (`public.system_settings`): límite de reservas activas, duración permitida (30–120 min), anticipación (30 min–30 días), umbral y días de sanción No-Show, ventana de lista de espera, y **horario operativo integral de biblioteca y feriados** (`library_operating_hours`: Lunes a viernes `07:00–20:00`, Sábados `08:00–14:00`, Domingos cerrado y catálogo de feriados/cierres de jornada completa en `America/El_Salvador`, respaldado por `supabase_hu040_horarios_operativos_biblioteca.sql`, validado en frontend + triggers PostgreSQL sobre `public.reservas` y `public.reservation_waitlist`, `check_cubicle_realtime_availability`, `get_available_lockers_count`, `BookingPage`, `ReservationsCalendar`, `HomePage`, `CubiclesPage`, `AdminSettingsPage` y `CubiBook AI`, conservando reservas existentes e informando al administrador las afectadas al cambiar horarios).
- **HU027 & HU028:** Lista de espera FIFO con ventana de reclamo y cubículos favoritos por estudiante.
- **HU029 & HU030:** Catálogo de recursos/equipamiento y filtrado multi-recurso con checkboxes reales de base de datos.
- **HU031 & HU032:** Estadísticas avanzadas de ocupación y exportación de reportes en PDF y CSV.
- **HU033 – HU035:** Mantenimiento programado de cubículos, bloqueos administrativos de horario e historial integral por cubículo en modal interactivo (`public.get_admin_cubicle_history`).
- **HU036:** Expediente integral del estudiante para administradores (`public.get_admin_student_record`).
- **HU037:** Cancelación de reservas con catálogo controlado de motivos (estudiante y administrador) y nota obligatoria para `"other"`.
- **HU039:** Reporte y gestión administrativa de incidencias con flujo controlado de estados (`open → in_progress | resolved → closed`).
- **HU041:** Disponibilidad en tiempo real para reservas, mantenimiento y bloqueos.
- **HU044:** Asignación obligatoria de casilleros (`C01`–`C30`) vinculados a reservas.
- **HU045:** Mantenimiento, estado operativo, historial y reasignación automática de casilleros.
- **HU046 (Fase 1 – Infraestructura y conexión con Gemini):**
  - **Edge Function:** `supabase/functions/cubibook-ai/index.ts` (entorno Deno). Lee `GEMINI_API_KEY` exclusivamente con `Deno.env.get('GEMINI_API_KEY')` y establece como modelo predeterminado **`gemini-3.5-flash-lite`** (verificado exitosamente en pruebas reales contra `https://generativelanguage.googleapis.com/v1beta/models/gemini-3.5-flash-lite:generateContent`, mientras que `gemini-flash-latest` presentó HTTP 504 timeout y `gemini-2.5-flash` / `gemini-2.5-flash-lite` no estuvieron disponibles para la cuenta). Permite sobrescribir opcionalmente vía `GEMINI_MODEL`.
  - **Configuración mínima compatible, timeouts y diagnóstico:** Envía únicamente parámetros compatibles (`temperature: 0.4`, `maxOutputTokens: 400`, sin enviar `thinkingBudget: 0` para garantizar compatibilidad total con `gemini-3.5-flash-lite`), mantiene las instrucciones de identidad de CubiBook AI (`systemInstruction`), establece timeout de **45 segundos** (`GEMINI_TIMEOUT_MS = 45000`) en la Edge Function y **60 segundos** (`AI_DEFAULT_TIMEOUT_MS = 60000`) en el frontend, e incluye registros de diagnóstico estructurados y seguros (`logSafeDiagnostic`: `request_start`, `session_validation`, `role_verification`, `gemini_call_start`, `gemini_call_response`, `gemini_call_error`, `request_end`) sin exponer secretos, JWT, encabezados ni mensajes privados.
  - **Seguridad:** Valida sesión real con `supabaseUserClient.auth.getUser()` usando `SUPABASE_ANON_KEY` + header `Authorization` del usuario (sin `service_role`), verifica rol real `student` en `public.user_roles`, bloquea intentos de inyectar `systemInstruction` desde el cliente, no envía datos personales del estudiante a Gemini y aplica limitación de tasa por usuario.
  - **Servicio Frontend:** `src/services/aiService.js` (`AI_DEFAULT_MODEL = 'gemini-3.5-flash-lite'`, `sendCubiBookAiMessage`, `verifyCubiBookAiConnection`, `validateAiPromptMessage`, `sanitizeAiOutputText`), que invoca `supabase.functions.invoke('cubibook-ai', { body: { message } })` y devuelve el mensaje controlado `"El asistente inteligente no está disponible temporalmente. Puedes seguir utilizando CubiBook normalmente."` ante cualquier indisponibilidad del proveedor.
- **HU046 (Fase 2 – Interfaz del asistente inteligente CubiBook AI):**
  - **Integración Exclusiva en Panel Estudiantil:** Montado una sola vez dentro de `src/layouts/MainLayout.jsx` (`<CubiBookAI />`). Verifica sesión activa y rol real `student` desde `AuthContext`; nunca aparece en Login, Registro, Panel Administrativo (`AdminLayout`), `/admin/perfil` ni sesiones no autenticadas.
  - **Arquitectura Modular (`src/components/ai/`):**
    - `CubiBookAI.jsx`: Controlador de estado en memoria (apertura, minimización, cierre, nueva conversación con confirmación, bloqueo de envíos simultáneos, descarte de respuestas obsoletas por generación/usuario y limpieza total al cerrar sesión o cambiar de cuenta).
    - `AIChatButton.jsx`: Botón flotante inferior derecho (`z-30` para no cubrir modales `z-40`/`z-50`), icono Lucide `Bot`/`Sparkles`, texto `"CubiBook AI"`, tooltip `"Abrir asistente inteligente"` e indicador de conversación activa minimizada.
    - `AIChatWindow.jsx`: Ventana flotante institucional (`#070B75` / `#1C22CF` / `#F7F8FC` / `#D9DEEA`), responsive (`sm:w-[400px]` en escritorio y adaptable sin desbordamiento en móvil), contador `0/500`, envío con `Enter`, salto de línea con `Shift + Enter`, aviso de privacidad, barra de error con botón manual **`Reintentar`** y desplazamiento automático.
    - `AIMessage.jsx`: Burbujas diferenciadas para estudiante y asistente con hora de envío y renderizador seguro de Markdown ligero (`renderSafeMarkdownBlocks` / `renderSafeInlineMarkdown`: negritas `**texto**`, listas `-` / `1.`, código en línea `` `código` `` y párrafos) a elementos React puros, sin `dangerouslySetInnerHTML` ni ejecución de HTML/XSS.
    - `AITypingIndicator.jsx`: Indicador `"CubiBook AI está escribiendo..."` durante solicitudes pendientes.
    - `AIQuickActions.jsx`: Mensaje institucional de bienvenida y 4 consultas rápidas (`¿Cómo realizo una reserva?`, `¿Cómo consulto la disponibilidad?`, `¿Cómo funcionan los casilleros?`, `¿Cuáles son las normas de CubiBook?`) conectadas a `sendCubiBookAiMessage`.
  - **Contexto Conversacional Limitado:** Envía un máximo de **6 mensajes previos** (`AI_MAX_HISTORY_MESSAGES = 6`, `AI_MAX_HISTORY_TOTAL_CHARS = 3600`) de la conversación actual en memoria, validando roles permitidos (`user` / `assistant`) y bloqueando cualquier intento de inyectar rol `system` (`forbidden_system_override`) tanto en `aiService.js` como en `supabase/functions/cubibook-ai/index.ts`, sin almacenar conversaciones en PostgreSQL ni en `localStorage`.
- **HU046 (Fase 3 – Disponibilidad inteligente y conexión con datos reales):**
  - **Personalidad y Estilo Conversacional Mejorados (`CUBIBOOK_AI_SYSTEM_INSTRUCTION`):** Se presenta únicamente al iniciar conversación o cuando se pregunta su identidad; elimina frases repetitivas como `"En esta fase inicial"`, responde de forma concisa y profesional, aprovecha el contexto conversacional y pregunta únicamente por los datos faltantes.
  - **Interpretación de Lenguaje Natural y Zona Horaria (`America/El_Salvador`):** Interpreta expresiones relativas y específicas (`hoy`, `mañana`, `pasado mañana`, `este viernes`, `el próximo lunes`, `YYYY-MM-DD`, `DD/MM/YYYY`, `15 de diciembre`), horarios (`a las dos de la tarde`, `de 8 a 10 de la mañana`, `durante dos horas`, `mejor a las tres`), cantidad de estudiantes (`somos cuatro`, `para seis estudiantes`) y equipamiento (`con proyector`) usando reloj confiable en zona horaria `America/El_Salvador` (UTC-6).
  - **Contexto Conversacional Estructurado (`createInitialAvailabilityContext`, `parseAndMergeAvailabilityIntent`):** Mantiene en memoria `{ date, startTime, endTime, durationMinutes, studentCount, requestedResources }`, permite modificar un campo individual (ej. horario o tamaño de grupo) conservando el resto, y se limpia completamente al iniciar nueva conversación, cerrar sesión o cambiar de usuario.
  - **Disponibilidad Real de Solo Lectura (`executeRealAvailabilityCheck`):** Reutiliza sin duplicar lógica ni usar `service_role` los servicios y RPCs autorizados existentes: `check_cubicle_realtime_availability` (HU041: estado físico, capacidad, mantenimientos HU033, bloqueos administrativos HU034, solapamientos HU012 y casilleros HU044), `get_available_lockers_count` (HU044/HU045), `get_reservation_duration_policy` y `get_reservation_advance_policy` (HU040/HU025/HU026), `get_my_reservation_restriction` (HU023/HU042), `get_my_active_reservation_limit` (HU024) y catálogo real de cubículos y recursos activos (`public.cubiculos`, `public.resources` - HU029/HU030).
  - **Tarjetas Estructuradas (`src/components/ai/AICubicleCard.jsx`):** Presenta los cubículos disponibles con datos comprobados del sistema (nombre, código, capacidad, horario, grupo, casilleros verificados, ubicación real y equipamiento) junto con la aclaración discreta `"La disponibilidad puede cambiar hasta que confirmes tu reserva."`.
  - **Seguridad y Guardas Anti-Inyección (`detectSecurityOrPolicyViolation`):** Lista cerrada de operaciones de solo lectura; bloquea SQL arbitrario, prompt injection, intentos de crear/modificar/cancelar reservas o asignar casilleros desde la IA, y protege estrictamente la privacidad impidiendo consultar datos de otros estudiantes o enviar información personal/sanciones a Gemini.
- **HU046 (Fases 4 y 5 – Recomendaciones, corrección contextual y reserva asistida):**
  - **Contexto:** `selectedCubicleId` y `sizePreference` se suman al contexto estructurado; consultas de casilleros, recomendación, filtro de recursos y "¿puedes hacer la reserva?" reutilizan fecha/hora/grupo vigentes y solo piden los campos realmente faltantes. Cada consulta vuelve a ejecutar las RPC reales (nunca reutiliza resultados previos como garantía).
  - **Intenciones (lista cerrada en `AI_ALLOWED_INTENTS`):** `check_availability`, `check_lockers`, `recommend_cubicle`, `filter_resources`, `prepare_booking`, `general_guidance`, `identity`, `unsupported_write`, `rejected_injection`. La Edge Function devuelve `extraction.intent` solo como pista; el cliente valida y decide.
  - **Casilleros:** `executeRealLockersCheck` usa la RPC existente `get_available_lockers_count` e informa requeridos/disponibles/suficiencia; un error se informa como "no fue posible verificar".
  - **Recomendación determinista (`sortAndRankRecommendedCubicles`):** solo sobre cubículos ya verificados; orden por recursos coincidentes, luego ajuste de capacidad (menor holgura; `larger` invierte), luego equipamiento y código. "Recomendado" solo se marca con justificación real.
  - **Tarjetas (`AICubicleCard`):** fecha, horario, capacidad, grupo, casilleros requeridos/disponibles, ubicación normalizada (`normalizeCubicleLocation`: "Biblioteca Central · Piso 1 · Ala Este"), equipamiento, distintivo y botón **Continuar con la reserva**.
  - **Reserva asistida:** ruta real `/reservar/:cubiculoId?fecha&horaInicio&horaFin&cantidadEstudiantes` (formulario existente `BookingPage`, sin segundo formulario). `CubiBookAI.handleContinueBooking` minimiza el chat, conserva la conversación y navega. `BookingPage` valida los query params (`sanitizeAssistedBookingParams`), descarta los inválidos y muestra aviso; la reserva solo se crea con "Confirmar Reserva" y pasa por todas las validaciones originales (HU012/023/024/025/026/033/034/040/041/042/044/045).
  - **Sin SQL nuevo ni cambios de RLS.** Edge Function: instrucción 8 de sistema y extracción de intención ampliada (requiere `npx supabase functions deploy cubibook-ai` manual).
- **HU046 (Fase 6 – Auditoría final, endurecimiento y cierre técnico):**
  - **Validación estricta de rol y secretos:** `cubibook-ai/index.ts` exige explícitamente rol `student` / `estudiante` (rechazando con `403 forbidden_role` cuentas `admin` o cualquier rol no estudiantil), lee `GEMINI_API_KEY` únicamente desde Supabase Secrets (`Deno.env.get`) y nunca utiliza `service_role`.
  - **Identificación de resultados parciales:** Cuando el catálogo de cubículos compatibles supera `AI_MAX_CUBICLE_CHECKS_PER_QUERY` (25), `executeRealAvailabilityCheck` marca `partialResults: true` e incluye una aclaración explícita indicando que se evaluaron los primeros 25 espacios compatibles (sin presentar resultados truncados como exhaustivos).
  - **Limitación conocida de Rate Limiting:** El limitador de 10 solicitudes / 60s por usuario (`userRateLimitStore`) opera en memoria por isolate de Edge Runtime (no compartido entre múltiples instancias concurrentes de Deno Deploy).
  - **Alineación de suite HU016 + HU043 (`adminService.test.js`):** El simulador `createPostgresActivityLogsEngine` simula también el contrato de `public.get_admin_audit_logs` para evitar que entornos con `.env` real intercepten un `42501` de red antes del fallback de tabla.
  - **Baseline final verificado:** **32 archivos de prueba aprobados / 904 pruebas aprobadas / 0 fallos** + `npm run build` exitoso.

---

## 5. Estándar UX de Controles de Formulario (`src/constants/formCatalogs.js`)

- **Select / Dropdown (`.cbk-select`):** Listas cerradas de opciones con opción inicial neutra (`"Seleccione una opción"`), etiqueta `<label htmlFor>`, `id`, `name` y preservación estricta de valores internos de backend:
  - Cantidad de estudiantes en reserva: generada dinámicamente según `1..cubiculo.capacidad`.
  - Tipos, prioridades y estados de incidencia (HU039).
  - Motivos de cancelación de estudiante y administrador (HU037).
  - Tipos de mantenimiento de casillero (`maintenance_type` en HU045) y filtros de estado (`Todos`, `Disponibles`, `Asignados`, `Mantenimiento`, `Fuera de servicio`).
  - Tipos de sanciones manuales (`misuse`, `repeated_cancellation`, `policy_violation`, `damage`, `administrative` — excluyendo `no_show`).
  - Selects dependientes `Edificio → Piso` en catálogo de cubículos, CRUD administrativo y dashboard de ocupación.
- **Radio Buttons / Segmented Control (`role="radiogroup"`):** Alternancia de 2 o 3 opciones simples (modo `Estudiante / Administrador` en Login y Registro, vista `Tabla / Calendario`, vista de casilleros `Completa / Matriz 5×6 / Tabla`, estado de recurso `Activo / Inactivo`).
- **Checkboxes (`role="checkbox"`):** Selección múltiple de recursos/equipamiento reales de base de datos (HU029/HU030) y selección de cubículos en bloqueos de horario (HU034).
- **Combobox / Filtro de búsqueda + Select:** Selección de estudiante al aplicar sanción manual cuando existen múltiples estudiantes registrados.
- **Inputs Nativos y Textareas:** Conservados para fechas (`type="date"`), horas (`type="time"`), fecha-hora (`type="datetime-local"`), búsquedas, títulos, código único de validación (`CBK-XXXX`) y notas/descripciones detalladas.

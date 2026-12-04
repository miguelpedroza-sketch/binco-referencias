# BINCO Referencias 2.0 · Reporte de cambios

Fecha: 4 de diciembre de 2026 · Rama de trabajo: `v2` (la versión publicada en `main` no se modificó).

## 1. Diagnóstico de la versión 1 (verificado en el código y en Supabase)

| # | Hallazgo | Estado en 2.0 |
|---|---|---|
| 1 | El aviso de teléfonos repetidos solo revisaba los expedientes que el usuario podía ver (un asesor no veía los de otros asesores). | **Corregido**: la revisión la hace la base de datos sobre todos los expedientes. |
| 2 | No revisaba duplicados dentro del mismo expediente. | **Corregido**: semáforo rojo. |
| 3 | El campo de teléfono se quedaba con los primeros 10 dígitos: "+52 81…" se guardaba con un número equivocado. | **Corregido**: normalización (52, 521, 0052, 01, 044, 045). |
| 4 | Doble clic en "Guardar" o "Enviar" podía crear duplicados. | **Corregido**: las acciones se bloquean mientras se guardan. |
| 5 | La captura se perdía si se cerraba la página. | **Corregido**: recuperación automática en el mismo equipo. |
| 6 | El aviso de "cliente ya existe" dependía de lo que el usuario podía ver. | **Corregido** por el detector (el teléfono del cliente se revisa contra todo BINCO). |
| 7 | Permisos sobrantes `TRUNCATE`, `TRIGGER` y `REFERENCES` para usuarios con sesión. | **Corregido** en la migración. |
| 8 | La bandeja no filtraba por folio, estatus ni validador. | **Corregido**. |
| 9 | Todos los usuarios ven el correo de los demás. | Pendiente (bajo impacto). |
| 10 | Dos copias del código (prototipo de claude.ai y versión real). | 2.0 solo se aplica a la versión real. |

## 2. Archivos

| Archivo | Cambio |
|---|---|
| `migracion_001_detector_telefonos.sql` | **Nuevo.** Migración de base de datos (ver sección 3). |
| `prueba_migracion_001_revertida.sql` | **Nuevo.** Prueba en producción que se deshace sola. |
| `pruebas_locales_detector.py` | **Nuevo.** 15 pruebas automáticas en PostgreSQL, incluida la de concurrencia. |
| `index.html` | Detector en la captura, revisión antes de enviar, panel de alertas, bandeja y recuperación de captura. |
| `schema.sql`, `config.js` | Sin cambios. |
| `README.md`, `CAMBIOS_2.0.md` | Documentación. |

## 3. Cambios en Supabase (migración 001)

La migración **no borra ni modifica datos existentes** y se puede ejecutar más de una vez sin efectos adicionales.

| Objeto | Para qué | Impacto |
|---|---|---|
| `normalizar_telefono()` | Una sola regla de comparación. | Ninguno |
| Columna calculada `telefono_norm` + índice en `clientes` y `referencias` | Búsqueda rápida del número normalizado. | Se agrega; no dispara triggers ni cambia `data`. |
| `alertas_telefono`, `alertas_revision` | Historial de alertas y revisiones. | Tablas nuevas; solo se pueden agregar registros. |
| `consultas_telefono` | Registro de cada búsqueda (teléfono enmascarado `••••••1234`). | Solo lo ve el administrador. |
| `buscar_coincidencias_telefono()` | Revisa **todos** los expedientes y devuelve folio, cliente, asesor, tipo, estatus, fecha y si el usuario puede abrir el expediente. | No abre el acceso a expedientes ajenos. |
| Triggers `t_tel_*` | Detectan al **guardar**, con bloqueo por número (`pg_advisory_xact_lock`) para capturas simultáneas. | Crean alertas en los dos expedientes involucrados. |
| `revisar_alerta_telefono()`, `justificar_telefono_proceso()` | Justificación (asesor) y revisión (validación o admin). | El asesor solo puede justificar en sus propios expedientes. |
| `faltantes_proceso()` + trigger `t_completitud` | Impide pasar a "Pendiente de validación" con datos obligatorios incompletos. | Solo al enviar (borrador o aclaración → pendiente). |
| `revoke truncate, trigger, references` | Quita permisos sobrantes. | La aplicación no los usa. |

**Semáforo:**
- **Rojo**: el número se repite en el mismo expediente.
- **Naranja**: aparece en el expediente de otro cliente.
- **Amarillo**: expediente anterior del mismo cliente con otro nombre, o expediente cancelado.
- **Verde**: sin coincidencias.

Una renovación que repite las mismas referencias con el mismo nombre **no** genera alerta.

## 4. Pruebas realizadas (resultados reales)

**PostgreSQL local con el esquema real: 15 de 15.** Además de los 10 escenarios, incluye:
- Normalización de 8 formatos.
- Concurrencia real con dos conexiones: la segunda esperó al bloqueo y detectó la coincidencia.
- Historial de revisiones que no se puede editar.
- Renovación sin alerta falsa.
- Permisos de validación.

**Producción, dentro de una transacción que se deshace: 16 de 16 verificaciones.**
- P1, P2, P3, P4 (búsqueda, alerta y aviso al otro expediente), P5, P6, P7, P8 (5 controles de acceso), P9 (bloqueo instalado) y P10.
- Después se comprobó que no quedó nada: ni tablas nuevas, ni usuarios de prueba, y los datos reales intactos.
- Único efecto: la secuencia de folios avanzó (el siguiente será VAL-26-0008).

**Interfaz (navegador simulado, con servidor simulado): 11 de 11.**
- Semáforo verde, rojo y naranja.
- Formato +52.
- Justificación obligatoria antes de enviar.
- Información incompleta.
- Recuperación de captura.
- Doble clic.
- Pestaña y revisión de validación.
- Filtro por folio.

**Regresión: 4 de 4.** Llamadas y validación, finalizar, cancelar y reactivar, formato y exportación.

**Pendiente de verificar con usuarios reales después de publicar:** inicio de sesión de los tres perfiles y una captura real en la página publicada.

## 5. Respaldo

Antes de la migración se creó el esquema `respaldo` en Supabase, con copia exacta de cada tabla (`*_20261204`, con RLS activo y sin acceso desde la API):
- 3 usuarios
- 1 cliente
- 1 proceso
- 4 referencias
- 1 intento
- 7 registros de bitácora
- 18 registros de auditoría

## 6. Cómo publicar

1. En Supabase → SQL Editor, ejecutar `migracion_001_detector_telefonos.sql` (requiere autorización).
2. En GitHub, unir la rama `v2` con `main` (Pull request → Merge).
3. Esperar unos minutos a que se actualice GitHub Pages. Los usuarios verán el aviso "Hay una versión nueva".

**Para regresar a la versión anterior:** volver a publicar el `index.html` del commit `1b53fa2`. La migración es compatible con la versión 1. La única diferencia es que la base de datos ya no deja enviar un expediente con datos obligatorios incompletos.

## 7. Versión 2.1 (4 de diciembre de 2026)

- **Búsqueda en la bandeja (2.0.1):** al escribir folio, nombre o teléfono se muestran los resultados de todas las pestañas. Se agregó la pestaña "Todos".
- **Renovación por otro asesor (migración 002, función `iniciar_renovacion`):**
  - Si el teléfono del cliente ya existe en un expediente de otro asesor, la alerta ofrece **"Solicitar renovación de este cliente"**.
  - Se crea un proceso nuevo a nombre del asesor dentro del **mismo** expediente, con las referencias copiadas como pendientes.
  - El asesor **no** ve la validación anterior: ni respuestas, ni llamadas, ni observaciones.
  - Exige que el teléfono del cliente coincida, no duplica si se pide dos veces y queda en la bitácora.
- **Transferir expediente (administrador):** cambia el asesor responsable de los procesos de un cliente, opcionalmente también de los concluidos, con motivo en el historial.
  - El asesor anterior deja de ver los procesos, pero sigue viendo el nombre y el teléfono del cliente porque fue quien lo registró.
- **Pruebas:**
  - Base de datos: 12 de 12 (`pruebas_locales_renovacion.py`).
  - Interfaz: 5 de 5.
  - Regresión: 11 + 4 + 3 sin fallas.

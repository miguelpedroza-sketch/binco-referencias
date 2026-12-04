# BINCO Referencias · Guía de instalación

Sistema de captura, validación telefónica e historial de referencias de clientes.
Funciona con **usuario y contraseña propios**: los asesores y la persona de validación
no necesitan cuenta de Claude ni de GitHub.

| Pieza | Qué guarda | Dónde |
|---|---|---|
| `index.html` | Las pantallas (sin datos de clientes) | GitHub Pages |
| `config.js` | La dirección de la base y su llave pública | GitHub Pages |
| `schema.sql` | Tablas, permisos y reglas | Se ejecuta una vez en Supabase |
| Datos de clientes, referencias y llamadas | | **Solo en Supabase** |

> **Independiente del Reto BINCO.** Usa un proyecto de Supabase nuevo y un repositorio
> de GitHub nuevo. No reutilices el repositorio, las llaves ni los usuarios del Reto.

---

## 1. Crear el proyecto en Supabase (10 min)

1. Entra a <https://supabase.com> → **Sign in** → puedes entrar con tu cuenta de GitHub.
2. **New project**:
   - Name: `binco-referencias`
   - Database Password: genera una y guárdala en un lugar seguro (no se usa en la app).
   - Region: la más cercana disponible (por ejemplo, *East US*).
3. Espera a que el proyecto termine de crearse.

## 2. Crear las tablas y los permisos (2 min)

1. Menú izquierdo → **SQL Editor** → **New query**.
2. Abre `schema.sql`, copia **todo** el contenido, pégalo y pulsa **Run**.
3. Debe decir *Success. No rows returned*.

## 3. Configurar el acceso (3 min)

1. **Authentication → Sign In / Providers**: deja activo **Email** y **desactiva
   “Allow new users to sign up”**. Así nadie puede registrarse solo; solo entra quien tú des de alta.
2. **Authentication → URL Configuration → Site URL**: pon la dirección de GitHub Pages
   (paso 6). Se usa para el correo de “Olvidé mi contraseña”.

## 4. Dar de alta a las personas

Para cada asesor, validador o supervisor:

1. **Authentication → Users → Add user → Create new user**.
2. Escribe su correo y una contraseña temporal, y marca **Auto Confirm User**.
3. Entrégale su contraseña temporal; al entrar puede cambiarla en **Cambiar contraseña**.

Cada usuario nuevo aparece en la aplicación en **Administración de usuarios → Solicitudes de acceso**,
donde le asignas su perfil.

**Tu usuario de administrador (solo la primera vez):** después de crearte en *Add user*,
ve a **SQL Editor** y ejecuta, con tu correo:

```sql
update public.usuarios set rol = 'admin', nombre = 'Miguel Pedroza'
where email = 'TU_CORREO@bincomx.com';
```

## 5. Conectar la aplicación con la base

1. Supabase → **Project Settings → API** (o el botón **Connect**).
2. Copia **Project URL** y la llave **anon / public**.
3. Pégalas en `config.js`:

```js
window.BINCO_CONFIG = {
  supabaseUrl: 'https://abcdefghijkl.supabase.co',
  supabaseAnonKey: 'eyJhbGciOi...',
  minutosInactividad: 30
};
```

La llave *anon* está hecha para estar en el navegador: los permisos los impone la base de datos.
**Nunca** pongas la llave *service_role*.

## 6. Publicar en GitHub Pages

1. En GitHub: **New repository** → nombre `binco-referencias` (uno nuevo, distinto al del Reto).
2. Sube `index.html` y `config.js` a la raíz (y también `schema.sql` y este README).
3. **Settings → Pages → Build and deployment → Deploy from a branch → `main` / `(root)` → Save**.
4. En uno o dos minutos aparece la dirección, por ejemplo `https://TU_USUARIO.github.io/binco-referencias/`.
5. Pon esa dirección en Supabase, como en el paso 3.2.

En el plan gratuito de GitHub, Pages publica desde repositorios públicos. Eso es seguro aquí
porque el repositorio solo tiene pantallas y la llave pública, **nunca datos de clientes**. Si
prefieres el repositorio privado, revisa el plan de GitHub que lo permite.

## 7. Prueba antes de operar

Con un usuario de prueba de cada perfil:

- [ ] El asesor crea un expediente y lo envía a validación.
- [ ] Otro asesor **no** ve ese expediente.
- [ ] Validación lo ve en la bandeja, registra llamadas y finaliza.
- [ ] El asesor ve los resultados sin poder modificarlos.
- [ ] **Descargar formato de referencias** genera el PDF para el expediente físico.
- [ ] Exportar a Excel desde Reportes.
- [ ] “Olvidé mi contraseña” llega al correo.

## Qué protege la base de datos

Estas reglas viven en `schema.sql` y se cumplen aunque alguien intente saltarse la aplicación:

| Regla | Cómo |
|---|---|
| Cada asesor solo ve sus expedientes | Permisos por renglón (RLS) |
| Validación no ve borradores ni cambia la captura del asesor | RLS + reglas del servidor |
| Una llamada registrada no se modifica | Regla del servidor |
| Bitácora y auditoría solo aceptan registros nuevos | Regla del servidor |
| Nada se borra | Sin permiso de borrado en ninguna tabla |
| Folios consecutivos sin choques | Secuencias de la base |
| Nadie cambia su propio perfil | Regla del servidor |
| Quien no inicia sesión no ve nada | Sin permisos para visitantes |
| Sesión se cierra por inactividad | `minutosInactividad` en `config.js` |

La tabla `auditoria` guarda, sin que la aplicación intervenga, una copia de cada alta y cambio con el antes y el después.

## Mantenimiento y avisos

- **Proyecto en pausa:** en el plan gratuito, Supabase pausa proyectos que pasan alrededor de una
  semana sin actividad. Con uso diario no ocurre; si pasa, se reactiva desde el panel.
- **Respaldos:** exporta a Excel desde **Reportes** cada semana. Para respaldos automáticos
  diarios, revisa los planes de pago de Supabase y su precio actual.
- **Correos de recuperación:** el envío de correos incluido en Supabase tiene un límite bajo por hora.
  Si alguien no recibe el correo, el administrador puede asignarle una contraseña nueva en
  *Authentication → Users*.
- **Datos personales:** el sistema guarda nombres y teléfonos de terceros. Verifica con el área legal
  el aviso de privacidad y el tiempo de conservación conforme a la LFPDPPP.
- **Desactivar a alguien que deja la empresa:** en la aplicación, *Administración de usuarios → Editar →
  Usuario activo*. Para bloquear también el inicio de sesión: Supabase → *Authentication → Users → Ban user*.
- **Corregir el texto de una pregunta:** *Administración de usuarios → Catálogo de preguntas*. Las llamadas
  anteriores conservan el texto con el que se registraron.

## Actualizar la aplicación

Sustituye `index.html` en el repositorio. Los datos no se tocan. Si una versión nueva trae cambios en
`schema.sql`, vuelve a ejecutarlo completo en el SQL Editor: está hecho para correr varias veces sin
perder información.

---

## Versión 2.0 · Detector de teléfonos duplicados

Ver `CAMBIOS_2.0.md` para el reporte completo. Para instalarla sobre un proyecto existente:

1. Supabase → SQL Editor → ejecutar `migracion_001_detector_telefonos.sql` (no borra datos; se puede repetir).
2. Opcional: ejecutar `prueba_migracion_001_revertida.sql` junto con la migración para comprobarla sin guardar nada (termina con un error a propósito que muestra los resultados y deshace todo).
3. Publicar `index.html` de la versión 2.0.

// =====================================================================
// BINCO Referencias · datos de conexión
// Cópialos de Supabase → Project Settings → API (o "Connect").
//
// - supabaseUrl: "Project URL", por ejemplo https://abcdefghijkl.supabase.co
// - supabaseAnonKey: la llave "anon" / "public". Está hecha para usarse en
//   el navegador: lo que cada usuario puede ver o cambiar lo deciden las
//   reglas de la base de datos (schema.sql), no esta llave.
//
// NUNCA pongas aquí la llave "service_role" ni la contraseña de la base.
// =====================================================================
window.BINCO_CONFIG = {
  supabaseUrl: 'https://ntgrhxlwrgiyszqkyosp.supabase.co',
  supabaseAnonKey: 'sb_publishable_jNjLH0iLPsbC2Soq7-ZBOQ_7wO1tHBa',
  // Cierra la sesión sola después de estos minutos sin actividad.
  minutosInactividad: 30,
  // Cambiar a true solo cuando las plantillas de correo de Supabase incluyan {{ .Token }}
  // (requiere configurar SMTP propio). Activa el acceso con código de 6 dígitos.
  codigosPorCorreo: false
};
